//
//  PairingFlowTests.swift
//  UnrealAgentMobileTests
//

import Foundation
import Testing
@testable import UnrealAgentMobile

/// ペアリングの画面、起動の決まり、401 の戻り方（仕様書 11.1、11.2、11.4、14.3 の W3、W4、W5、W7）。
///
/// 通信は `URLProtocol` を差し替えた `URLSession` で確かめる。ブリッジも Host も使わない。
/// 保存先はテスト専用の `UserDefaults` と、メモリ上のトークンの置き場を使う。
/// 本物のキーチェーンと標準の `UserDefaults` は触らない。
/// スタブの応答は1つを共有するので、直列に流す。
@Suite("PairingFlowTests", .serialized)
struct PairingFlowTests {
    private let baseURL = URL(string: "http://bridge.test")!
    private let sessionID = "r-0123456789abcdef.default"
    /// 401 `unauthorized` の応答（仕様書 11.4）。
    private let unauthorizedBody = Data(#"{"error":"unauthorized","message":"トークンが正しくありません"}"#.utf8)

    /// 応答を1つ共有するスタブを使う `URLSession`。
    private static let singleSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PairingFlowStubURLProtocol.self]
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        return URLSession(configuration: configuration)
    }()

    /// 決めた順に応答を返すスタブを使う `URLSession`（ストリームの応答を分ける）。
    private static let sequenceSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PairingFlowChatStubURLProtocol.self]
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        return URLSession(configuration: configuration)
    }()

    // MARK: - 土台

    /// メモリ上に置く、差し替え用のトークンの保存先（仕様書 11.2）。本物のキーチェーンは触らない。
    private final class MemoryDeviceToken: DeviceTokenStore, @unchecked Sendable {
        private let lock = NSLock()
        private var value: String?

        init(_ value: String? = nil) {
            self.value = value
        }

        func load() -> String? {
            lock.lock()
            defer { lock.unlock() }
            return value
        }

        func save(_ value: String) {
            lock.lock()
            defer { lock.unlock() }
            self.value = value
        }

        func delete() {
            lock.lock()
            defer { lock.unlock() }
            value = nil
        }
    }

    /// ペアリングの画面に戻す合図を控える（仕様書 11.4）。控えた文言を順に持つ。
    private final class PairingNoticeRecorder: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [String] = []
        private var observer: NSObjectProtocol?

        init() {
            observer = NotificationCenter.default.addObserver(
                forName: PairingNotice.name,
                object: nil,
                queue: nil
            ) { [weak self] notification in
                self?.append((notification.object as? String) ?? "")
            }
        }

        /// 届いた文言。
        var messages: [String] {
            lock.lock()
            defer { lock.unlock() }
            return values
        }

        func stop() {
            if let observer {
                NotificationCenter.default.removeObserver(observer)
            }
            observer = nil
        }

        private func append(_ message: String) {
            lock.lock()
            defer { lock.unlock() }
            values.append(message)
        }
    }

    /// テスト専用の `UserDefaults`。標準の `UserDefaults` は触らない。
    private func makeDefaults() throws -> (defaults: UserDefaults, suiteName: String) {
        let suiteName = "io.github.re46j.UnrealAgentMobileTests.pairingflow.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        return (defaults, suiteName)
    }

    /// トークンを持つ `BridgeClient`（仕様書 11.3）。401 の戻り方は、このトークンが消えるかで見る。
    private func makeClient(session: URLSession) -> BridgeClient {
        BridgeClient(baseURL: baseURL, session: session, token: "old-token")
    }

    /// 条件が満たされるまで、最大数秒ポーリングする（15.1）。時間に頼りすぎない。
    @MainActor
    private func waitUntil(
        timeout: Duration = .seconds(3),
        _ condition: () -> Bool
    ) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while clock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }

    // MARK: - W3

    @Test("W3 ペアリングに成功すると、URL、端末の ID、トークンが保存され、一覧へ移る")
    @MainActor
    func w3PairingSavesAndMovesToList() async throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = BridgeSettings(defaults: defaults)
        let store = MemoryDeviceToken("old-token")
        var paired: URL?

        PairingFlowStubURLProtocol.respond(
            body: Data(#"{"token":"new-token","device":{"id":"3f9a1c2e","name":"iPhone"}}"#.utf8)
        )
        let model = PairingModel(
            settings: settings,
            tokenStore: store,
            session: Self.singleSession
        ) { url in
            paired = url
        }

        await model.pair(urlText: "http://127.0.0.1:8787/", code: "7KQ2-M9XD", name: "iPhone")

        #expect(model.message == nil)
        #expect(settings.savedURL?.absoluteString == "http://127.0.0.1:8787")
        #expect(settings.savedDeviceID == "3f9a1c2e")
        #expect(store.load() == "new-token")
        #expect(paired?.absoluteString == "http://127.0.0.1:8787")

        // 送り先は `POST /pair`（仕様書 7.1）。
        let received = try #require(PairingFlowStubURLProtocol.received().first)
        #expect(received.request.httpMethod == "POST")
        #expect(received.request.url?.path == "/pair")
    }

    @Test("W3 ペアリングに失敗すると、何も保存されず、前のトークンが残る")
    @MainActor
    func w3PairingFailureSavesNothing() async throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = BridgeSettings(defaults: defaults)
        let store = MemoryDeviceToken("old-token")
        var paired: URL?

        PairingFlowStubURLProtocol.respond(failure: .cannotConnectToHost)
        let model = PairingModel(
            settings: settings,
            tokenStore: store,
            session: Self.singleSession
        ) { url in
            paired = url
        }

        await model.pair(urlText: "http://127.0.0.1:8787", code: "7KQ2-M9XD", name: "iPhone")

        #expect(model.message == "ブリッジにつながりません。接続先と、PC でブリッジが動いているかを確かめてください")
        #expect(settings.savedURL == nil)
        #expect(settings.savedDeviceID == nil)
        #expect(store.load() == "old-token")
        #expect(paired == nil)
    }

    // MARK: - W4

    @Test("W4 一覧の呼び出しが 401 unauthorized を返すと、トークンを消してペアリングの画面に戻る")
    @MainActor
    func w4ListUnauthorizedReturnsToPairing() async throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = BridgeSettings(defaults: defaults)
        settings.save(try #require(BridgeSettings.validate("http://127.0.0.1:8787")))
        settings.saveDeviceID("3f9a1c2e")
        let store = MemoryDeviceToken("old-token")
        await PairingNoticeGate.shared.acquire()
        defer { Task { await PairingNoticeGate.shared.release() } }
        let notices = PairingNoticeRecorder()
        defer { notices.stop() }

        #expect(ContentView.isPaired(settings: settings, tokenStore: store))

        PairingFlowStubURLProtocol.respond(status: 401, body: unauthorizedBody)
        let model = SessionListModel(
            client: makeClient(session: Self.singleSession),
            tokenStore: store
        )
        await model.load()

        #expect(store.load() == nil)
        #expect(notices.messages == [PairingNotice.message])
        // URL と端末の ID は残す（仕様書 11.4）。トークンだけ消えたので、ペアリングの画面に戻る（W7）。
        #expect(settings.savedURL?.absoluteString == "http://127.0.0.1:8787")
        #expect(settings.savedDeviceID == "3f9a1c2e")
        #expect(ContentView.isPaired(settings: settings, tokenStore: store) == false)
    }

    @Test("W4 open が 401 unauthorized を返すと、トークンを消してストリームを始めない")
    @MainActor
    func w4OpenUnauthorizedDoesNotStartStream() async throws {
        let store = MemoryDeviceToken("old-token")
        await PairingNoticeGate.shared.acquire()
        defer { Task { await PairingNoticeGate.shared.release() } }
        let notices = PairingNoticeRecorder()
        defer { notices.stop() }

        PairingFlowStubURLProtocol.respond(status: 401, body: unauthorizedBody)
        let session = ChatSession(
            client: makeClient(session: Self.singleSession),
            id: sessionID,
            name: "テスト",
            tokenStore: store
        )
        defer { session.close() }

        await session.open()

        #expect(store.load() == nil)
        #expect(notices.messages == [PairingNotice.message])
        #expect(session.phase == .failed(PairingNotice.message))
        // ストリームは始めない（仕様書 11.4）。要求は open だけ。
        #expect(PairingFlowStubURLProtocol.received().count == 1)
    }

    @Test("W4 送信が 401 unauthorized を返すと、トークンを消して送り直せる状態にしない")
    @MainActor
    func w4InputUnauthorizedForgetsToken() async throws {
        let store = MemoryDeviceToken("old-token")
        await PairingNoticeGate.shared.acquire()
        defer { Task { await PairingNoticeGate.shared.release() } }
        let notices = PairingNoticeRecorder()
        defer { notices.stop() }

        PairingFlowStubURLProtocol.respond(status: 401, body: unauthorizedBody)
        let session = ChatSession(
            client: makeClient(session: Self.singleSession),
            id: sessionID,
            name: "テスト",
            tokenStore: store
        )
        defer { session.close() }
        session.inputText = "こんにちは"

        await session.send()

        #expect(store.load() == nil)
        #expect(notices.messages == [PairingNotice.message])
        #expect(session.sendState == .idle)
    }

    @Test("W4 ストリームが 401 unauthorized を返すと、トークンを消してつなぎ直さない")
    @MainActor
    func w4StreamUnauthorizedDoesNotReconnect() async throws {
        let store = MemoryDeviceToken("old-token")
        await PairingNoticeGate.shared.acquire()
        defer { Task { await PairingNoticeGate.shared.release() } }
        let notices = PairingNoticeRecorder()
        defer { notices.stop() }

        PairingFlowChatStubURLProtocol.reset([
            PairingFlowChatStubURLProtocol.Stub(status: 200),
            PairingFlowChatStubURLProtocol.Stub(
                status: 401,
                headers: ["Content-Type": "application/json"],
                body: unauthorizedBody
            ),
        ])
        let session = ChatSession(
            client: makeClient(session: Self.sequenceSession),
            id: sessionID,
            name: "テスト",
            reconnectDelay: .milliseconds(50),
            tokenStore: store
        )
        defer { session.close() }

        await session.open()
        let stopped = await waitUntil { session.connection == .stopped(PairingNotice.message) }
        #expect(stopped, "401 でストリームが止まらなかった")

        #expect(store.load() == nil)
        #expect(notices.messages == [PairingNotice.message])

        // つなぎ直さない（仕様書 11.4）。待っても、要求は open と stream の2つだけ。
        try await Task.sleep(for: .milliseconds(300))
        #expect(PairingFlowChatStubURLProtocol.received().count == 2)
    }

    // MARK: - W5

    @Test("W5 トークンが保存されているときだけ「ペアリング済み（ID …）」と出す")
    @MainActor
    func w5ShowsPairedDeviceIDOnlyWithToken() throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = BridgeSettings(defaults: defaults)
        let store = MemoryDeviceToken()
        let model = PairingModel(
            settings: settings,
            tokenStore: store,
            onPaired: { _ in }
        )

        #expect(pairingStatusText(deviceID: model.savedDeviceID) == nil)

        // 端末の ID だけあっても出さない（トークンがない）。
        settings.saveDeviceID("3f9a1c2e")
        #expect(pairingStatusText(deviceID: model.savedDeviceID) == nil)

        // トークンもあると出す。
        store.save("saved-token")
        #expect(pairingStatusText(deviceID: model.savedDeviceID) == "ペアリング済み（ID 3f9a1c2e）")

        // トークンだけ消えても（仕様書 11.4）、ID は残すが、出さない。
        store.delete()
        #expect(pairingStatusText(deviceID: model.savedDeviceID) == nil)
        #expect(settings.savedDeviceID == "3f9a1c2e")
    }

    @Test("W5 401 pair_failed では、トークンは消えず、文言が出るだけ")
    @MainActor
    func w5PairFailedKeepsToken() async throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = BridgeSettings(defaults: defaults)
        let store = MemoryDeviceToken("old-token")
        var paired: URL?

        PairingFlowStubURLProtocol.respond(
            status: 401,
            body: Data(#"{"error":"pair_failed","message":"コードが正しくありません"}"#.utf8)
        )
        let model = PairingModel(
            settings: settings,
            tokenStore: store,
            session: Self.singleSession
        ) { url in
            paired = url
        }

        await model.pair(urlText: "http://127.0.0.1:8787", code: "AAAA-AAAA", name: "iPhone")

        #expect(model.message == "コードが正しくありません")
        #expect(store.load() == "old-token")
        #expect(settings.savedURL == nil)
        #expect(settings.savedDeviceID == nil)
        #expect(paired == nil)
    }

    // MARK: - W7

    @Test("W7 URL とトークンの両方があれば一覧から始まる")
    @MainActor
    func w7StartsInListOnlyWhenURLAndTokenAreStored() throws {
        let (defaults, suiteName) = try makeDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = BridgeSettings(defaults: defaults)
        let store = MemoryDeviceToken()

        // どちらもない。
        #expect(ContentView.isPaired(settings: settings, tokenStore: store) == false)

        // URL だけある。
        settings.save(try #require(BridgeSettings.validate("https://machine.tailnet.ts.net")))
        #expect(ContentView.isPaired(settings: settings, tokenStore: store) == false)

        // URL とトークンがある。端末の ID がなくても一覧から始まる（仕様書 12章の「段階3の4章」）。
        store.save("saved-token")
        #expect(ContentView.isPaired(settings: settings, tokenStore: store))

        // 端末の ID があっても、トークンがなければ一覧から始めない。
        settings.saveDeviceID("3f9a1c2e")
        store.delete()
        #expect(ContentView.isPaired(settings: settings, tokenStore: store) == false)

        // URL と端末の ID は残る（仕様書 11.4）。
        #expect(settings.savedURL != nil)
        #expect(settings.savedDeviceID == "3f9a1c2e")
    }
}

/// 決めた応答を返す `URLProtocol`（15.1）。
///
/// このスイートは直列に流すので、応答は順に1つずつ決める。
final class PairingFlowStubURLProtocol: URLProtocol {
    /// スタブが返す応答。
    struct Stub {
        var status: Int = 200
        var headers: [String: String] = [:]
        var body: Data = Data()
        /// 通信できないことを表す。あれば応答を返さず、このエラーで失敗する。
        var failure: URLError.Code?
    }

    /// 受け取ったリクエストと、その本文。
    struct Received {
        var request: URLRequest
        var body: Data
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var stub = Stub()
    nonisolated(unsafe) private static var receivedRequests: [Received] = []

    /// 次の呼び出しに返す応答を決める。控えたリクエストは捨てる。
    static func respond(
        status: Int = 200,
        headers: [String: String] = [:],
        body: Data = Data(),
        failure: URLError.Code? = nil
    ) {
        lock.lock()
        defer { lock.unlock() }
        stub = Stub(status: status, headers: headers, body: body, failure: failure)
        receivedRequests = []
    }

    static func received() -> [Received] {
        lock.lock()
        defer { lock.unlock() }
        return receivedRequests
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        let body = Self.body(of: request)
        Self.lock.lock()
        Self.receivedRequests.append(Received(request: request, body: body))
        let stub = Self.stub
        Self.lock.unlock()

        if let failure = stub.failure {
            client?.urlProtocol(self, didFailWithError: URLError(failure))
            return
        }
        guard let url = request.url,
              let response = HTTPURLResponse(
                  url: url,
                  statusCode: stub.status,
                  httpVersion: "HTTP/1.1",
                  headerFields: stub.headers
              )
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if !stub.body.isEmpty {
            client?.urlProtocol(self, didLoad: stub.body)
        }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    /// 送られた本文。`URLSession` は本文をストリームで渡すことがある。
    private static func body(of request: URLRequest) -> Data {
        if let body = request.httpBody {
            return body
        }
        guard let stream = request.httpBodyStream else {
            return Data()
        }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1024)
        while stream.hasBytesAvailable {
            let read = buffer.withUnsafeMutableBytes { raw in
                stream.read(raw.bindMemory(to: UInt8.self).baseAddress!, maxLength: raw.count)
            }
            if read <= 0 {
                break
            }
            data.append(contentsOf: buffer[0..<read])
        }
        return data
    }
}

/// 決めた応答を、決めた順に返す `URLProtocol`（15.1）。
///
/// `holdsOpen` の応答は、`urlProtocolDidFinishLoading` を呼ばずに接続を開いたままにする。
/// ストリームが切られたことは、`stopped()` で確かめる。
final class PairingFlowChatStubURLProtocol: URLProtocol {
    /// スタブが返す応答。
    struct Stub {
        var status: Int = 200
        var headers: [String: String] = [:]
        var body: Data = Data()
        /// 通信できないことを表す。あれば応答を返さず、このエラーで失敗する。
        var failure: URLError.Code?
        /// 応答を送った後も、接続を開いたままにする。
        var holdsOpen: Bool = false
    }

    /// 受け取ったリクエストと、その本文、届いた時刻。
    struct Received {
        var request: URLRequest
        var body: Data
        var at: Date
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var stubs: [Stub] = []
    nonisolated(unsafe) private static var receivedRequests: [Received] = []
    nonisolated(unsafe) private static var stoppedCount = 0
    nonisolated(unsafe) private static var heldProtocols: Set<ObjectIdentifier> = []

    /// 次の呼び出しから返す応答を、順に決める。控えたリクエストは捨てる。
    static func reset(_ stubs: [Stub]) {
        lock.lock()
        defer { lock.unlock() }
        Self.stubs = stubs
        receivedRequests = []
        stoppedCount = 0
        heldProtocols = []
    }

    static func received() -> [Received] {
        lock.lock()
        defer { lock.unlock() }
        return receivedRequests
    }

    /// 接続を切られた回数。
    static func stopped() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return stoppedCount
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        let body = Self.body(of: request)
        Self.lock.lock()
        Self.receivedRequests.append(Received(request: request, body: body, at: Date()))
        let stub: Stub
        if Self.stubs.isEmpty {
            // 決めていない要求は、開いたままにする。つなぎ直しの繰り返しを作らない。
            stub = Stub(headers: ["Content-Type": "text/event-stream"], holdsOpen: true)
        } else {
            stub = Self.stubs.removeFirst()
        }
        if stub.holdsOpen {
            Self.heldProtocols.insert(ObjectIdentifier(self))
        }
        Self.lock.unlock()

        if let failure = stub.failure {
            client?.urlProtocol(self, didFailWithError: URLError(failure))
            return
        }
        guard let url = request.url,
              let response = HTTPURLResponse(
                  url: url,
                  statusCode: stub.status,
                  httpVersion: "HTTP/1.1",
                  headerFields: stub.headers
              )
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if !stub.body.isEmpty {
            client?.urlProtocol(self, didLoad: stub.body)
        }
        if !stub.holdsOpen {
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {
        Self.lock.lock()
        // 応答を送り終えた接続でも `stopLoading` は呼ばれる。開いたままの接続だけを数える。
        if Self.heldProtocols.remove(ObjectIdentifier(self)) != nil {
            Self.stoppedCount += 1
        }
        Self.lock.unlock()
    }

    /// 送られた本文。`URLSession` は本文をストリームで渡すことがある。
    private static func body(of request: URLRequest) -> Data {
        if let body = request.httpBody {
            return body
        }
        guard let stream = request.httpBodyStream else {
            return Data()
        }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1024)
        while stream.hasBytesAvailable {
            let read = buffer.withUnsafeMutableBytes { raw in
                stream.read(raw.bindMemory(to: UInt8.self).baseAddress!, maxLength: raw.count)
            }
            if read <= 0 {
                break
            }
            data.append(contentsOf: buffer[0..<read])
        }
        return data
    }
}
