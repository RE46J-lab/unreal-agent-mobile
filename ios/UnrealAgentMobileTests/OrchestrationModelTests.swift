//
//  OrchestrationModelTests.swift
//  UnrealAgentMobileTests
//

import Foundation
import Testing
@testable import UnrealAgentMobile

/// オーケストレーションのページの受信（仕様書 6.3、8.2 の Y5〜Y7）。
///
/// 通信は `URLProtocol` を差し替えた `URLSession` で確かめる。
/// ブリッジも Host も使わない。スタブの応答は順に1つずつ決めるので、直列に流す。
@Suite("OrchestrationModelTests", .serialized)
struct OrchestrationModelTests {
    private let baseURL = URL(string: "http://bridge.test")!
    private let sessionID = "r-0123456789abcdef.default"

    private static let stubSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [OrchestrationStubURLProtocol.self]
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        return URLSession(configuration: configuration)
    }()

    @MainActor
    private func makeModel(
        sessionID: String? = nil,
        token: String? = nil,
        tokenStore: DeviceTokenStore = RecordingTokenStore(),
        reconnectDelay: Duration = .milliseconds(50)
    ) -> OrchestrationModel {
        OrchestrationModel(
            client: makeClient(token: token),
            sessionID: sessionID ?? self.sessionID,
            tokenStore: tokenStore,
            reconnectDelay: reconnectDelay
        )
    }

    private func makeClient(token: String? = nil) -> BridgeClient {
        BridgeClient(baseURL: baseURL, session: Self.stubSession, token: token)
    }

    // MARK: - Y5

    @Test("Y5 ページ、前面、チャットが開けている間だけつなぐ。外れると切れ、中身は残る")
    @MainActor
    func y5ConnectsOnlyWhileAllThreeHold() async throws {
        OrchestrationStubURLProtocol.reset([
            stubStream(sse("update", updateJSON()), holdsOpen: true),
            stubStream("", holdsOpen: true),
            stubStream("", holdsOpen: true),
        ])
        let model = makeModel()
        defer { model.close() }

        model.update(isVisible: true, isForeground: true, chatPhase: .ready)
        let connected = await waitUntil { OrchestrationStubURLProtocol.received().count == 1 }
        #expect(connected, "3つとも満たすのにつながらなかった")
        let received = OrchestrationStubURLProtocol.received()
        #expect(received.first?.request.httpMethod == nil || received.first?.request.httpMethod == "GET")
        #expect(received.first?.request.url?.path == "/sessions/\(sessionID)/orchestration")
        // 覚えた ID は付けない（6.3）。
        #expect(received.first?.request.value(forHTTPHeaderField: "Last-Event-ID") == nil)
        let applied = await waitUntil { model.agents.order == ["main"] && model.notice == nil }
        #expect(applied, "update を反映しなかった")
        #expect(model.agents.agents["main"]?.status == "waiting")

        // ページが見えなくなると切れる。届いた中身は残す。
        model.update(isVisible: false, isForeground: true, chatPhase: .ready)
        let stoppedForPage = await waitUntil { OrchestrationStubURLProtocol.stopped() >= 1 }
        #expect(stoppedForPage, "ページが見えなくなっても、切れなかった")
        #expect(model.agents.order == ["main"])
        try await Task.sleep(for: .milliseconds(150))
        #expect(OrchestrationStubURLProtocol.received().count == 1)

        // 見えると、つなぐ。
        model.update(isVisible: true, isForeground: true, chatPhase: .ready)
        let visibleAgain = await waitUntil { OrchestrationStubURLProtocol.received().count == 2 }
        #expect(visibleAgain, "ページに戻っても、つながなかった")

        // 後ろに回ると切れる。
        model.update(isVisible: true, isForeground: false, chatPhase: .ready)
        let stoppedInBackground = await waitUntil { OrchestrationStubURLProtocol.stopped() >= 2 }
        #expect(stoppedInBackground, "後ろに回っても、切れなかった")
        try await Task.sleep(for: .milliseconds(150))
        #expect(OrchestrationStubURLProtocol.received().count == 2)

        // 前面に戻ると、つなぐ。
        model.update(isVisible: true, isForeground: true, chatPhase: .ready)
        let activeAgain = await waitUntil { OrchestrationStubURLProtocol.received().count == 3 }
        #expect(activeAgain, "前面に戻っても、つながなかった")

        // チャットが開けていない（`ready` でない）間は、切れている。
        model.update(isVisible: true, isForeground: true, chatPhase: .opening)
        let stoppedForChat = await waitUntil { OrchestrationStubURLProtocol.stopped() >= 3 }
        #expect(stoppedForChat, "チャットが ready でなくなっても、切れなかった")
        try await Task.sleep(for: .milliseconds(150))
        #expect(OrchestrationStubURLProtocol.received().count == 3)
        #expect(model.agents.order == ["main"])
    }

    @Test("Y5 チャットを開けていないときは、つながずに文言を出す")
    @MainActor
    func y5ShowsTheChatFailureWithoutConnecting() async throws {
        OrchestrationStubURLProtocol.reset([])
        let model = makeModel()
        defer { model.close() }

        model.update(isVisible: true, isForeground: true, chatPhase: .failed("セッションを開けませんでした"))
        #expect(model.notice == "セッションを開けていません。チャットの画面で確かめてください")
        #expect(model.showsRetry == false)
        try await Task.sleep(for: .milliseconds(150))
        #expect(OrchestrationStubURLProtocol.received().isEmpty)

        // チャットが開けたら、つなぐ。
        OrchestrationStubURLProtocol.reset([stubStream("", holdsOpen: true)])
        model.update(isVisible: true, isForeground: true, chatPhase: .ready)
        let connected = await waitUntil { OrchestrationStubURLProtocol.received().count == 1 }
        #expect(connected, "チャットが開けても、つながなかった")
        #expect(model.notice == nil)
    }

    // MARK: - Y6

    @Test("Y6 普通に終わると、文言を出し、待ってからつなぎ直す")
    @MainActor
    func y6ReconnectsAfterTheStreamEnds() async throws {
        OrchestrationStubURLProtocol.reset([
            stubStream(sse("update", updateJSON())),
            stubStream(sse("update", updateJSON()), holdsOpen: true),
        ])
        let model = makeModel(reconnectDelay: .milliseconds(200))
        defer { model.close() }

        model.update(isVisible: true, isForeground: true, chatPhase: .ready)
        let noticed = await waitUntil { model.notice == "ブリッジにつなぎ直しています" }
        #expect(noticed, "普通に終わったのに、つなぎ直しの文言を出さなかった")
        #expect(model.showsRetry == false)

        let reconnected = await waitUntil { OrchestrationStubURLProtocol.received().count >= 2 }
        #expect(reconnected, "つなぎ直さなかった")
        let received = OrchestrationStubURLProtocol.received()
        guard received.count >= 2 else { return }
        let waited = received[1].at.timeIntervalSince(received[0].at)
        #expect(waited >= 0.15, "待たずにつなぎ直した: \(waited) 秒")

        // つながって `update` が届くと、文言は消える。
        let cleared = await waitUntil { model.notice == nil && model.agents.order == ["main"] }
        #expect(cleared, "つながっても、つなぎ直しの文言が消えなかった")
    }

    @Test("Y6 通信できないと、文言を出してつなぎ直す")
    @MainActor
    func y6ReconnectsWhenTransportFails() async throws {
        OrchestrationStubURLProtocol.reset([
            OrchestrationStubURLProtocol.Stub(failure: .cannotConnectToHost),
            stubStream(sse("update", updateJSON()), holdsOpen: true),
        ])
        let model = makeModel(reconnectDelay: .milliseconds(100))
        defer { model.close() }

        model.update(isVisible: true, isForeground: true, chatPhase: .ready)
        let noticed = await waitUntil { model.notice == "ブリッジにつなぎ直しています" }
        #expect(noticed, "通信できないときに、つなぎ直しの文言を出さなかった")
        #expect(model.showsRetry == false)

        let reconnected = await waitUntil { OrchestrationStubURLProtocol.received().count >= 2 }
        #expect(reconnected, "つなぎ直さなかった")
    }

    @Test("Y6 5xx では、文言を出してつなぎ直す")
    @MainActor
    func y6ReconnectsOnServerError() async throws {
        OrchestrationStubURLProtocol.reset([
            stubError(status: 500, error: "internal", message: "サーバーで問題が起きました"),
            stubStream(sse("update", updateJSON()), holdsOpen: true),
        ])
        let model = makeModel(reconnectDelay: .milliseconds(100))
        defer { model.close() }

        model.update(isVisible: true, isForeground: true, chatPhase: .ready)
        let noticed = await waitUntil { model.notice == "ブリッジにつなぎ直しています" }
        #expect(noticed, "5xx で、つなぎ直しの文言を出さなかった")
        #expect(model.showsRetry == false)

        let reconnected = await waitUntil { OrchestrationStubURLProtocol.received().count >= 2 }
        #expect(reconnected, "つなぎ直さなかった")
    }

    @Test("Y6 update が読めないと、文言を出し、待ってからつなぎ直す")
    @MainActor
    func y6ReconnectsWhenTheUpdateIsUnreadable() async throws {
        OrchestrationStubURLProtocol.reset([
            stubStream(sse("update", #"{"agents":"main","order":["main"]}"#), holdsOpen: true),
            stubStream(sse("update", updateJSON()), holdsOpen: true),
        ])
        let model = makeModel(reconnectDelay: .milliseconds(200))
        defer { model.close() }

        model.update(isVisible: true, isForeground: true, chatPhase: .ready)
        let noticed = await waitUntil { model.notice == "ブリッジにつなぎ直しています" }
        #expect(noticed, "読めない update で、つなぎ直しの文言を出さなかった")
        #expect(model.agents.order.isEmpty)

        let reconnected = await waitUntil { OrchestrationStubURLProtocol.received().count >= 2 }
        #expect(reconnected, "つなぎ直さなかった")
        let received = OrchestrationStubURLProtocol.received()
        guard received.count >= 2 else { return }
        let waited = received[1].at.timeIntervalSince(received[0].at)
        #expect(waited >= 0.15, "待たずにつなぎ直した: \(waited) 秒")
    }

    @Test("Y6 409 not_open では、何も出さずにつなぎ直す")
    @MainActor
    func y6ReconnectsQuietlyWhenNotOpen() async throws {
        OrchestrationStubURLProtocol.reset([
            stubError(status: 409, error: "not_open", message: "先にセッションを開いてください"),
            stubStream(sse("update", updateJSON()), holdsOpen: true),
        ])
        let model = makeModel(reconnectDelay: .milliseconds(100))
        defer { model.close() }

        model.update(isVisible: true, isForeground: true, chatPhase: .ready)
        let reconnected = await waitUntil { OrchestrationStubURLProtocol.received().count >= 2 }
        #expect(reconnected, "not_open の後、つなぎ直さなかった")
        #expect(model.notice == nil)
        #expect(model.showsRetry == false)
    }

    @Test("Y6 401 unauthorized では、トークンを消してペアリングの画面に戻り、つなぎ直さない")
    @MainActor
    func y6ReturnsToPairingOnUnauthorized() async throws {
        let tokenStore = RecordingTokenStore(value: "stored-token")
        await PairingNoticeGate.shared.acquire()
        defer { Task { await PairingNoticeGate.shared.release() } }
        let notices = PairingNoticeRecorder()
        defer { notices.stop() }
        OrchestrationStubURLProtocol.reset([
            stubError(status: 401, error: "unauthorized", message: "この iPhone はペアリングされていません"),
        ])
        let model = makeModel(tokenStore: tokenStore, reconnectDelay: .milliseconds(50))
        defer { model.close() }

        model.update(isVisible: true, isForeground: true, chatPhase: .ready)
        let returned = await waitUntil { notices.messages == [PairingNotice.message] }
        #expect(returned, "ペアリングの画面に戻さなかった")
        #expect(tokenStore.deletes == 1)
        #expect(model.showsRetry == false)

        try await Task.sleep(for: .milliseconds(200))
        #expect(OrchestrationStubURLProtocol.received().count == 1)
    }

    @Test("Y6 404 では、対応していない文言と「もう一度」を出し、つなぎ直さない")
    @MainActor
    func y6ShowsRetryOnNotFound() async throws {
        OrchestrationStubURLProtocol.reset([
            stubError(status: 404, error: "not_found", message: "この経路はありません"),
        ])
        let model = makeModel(reconnectDelay: .milliseconds(50))
        defer { model.close() }

        model.update(isVisible: true, isForeground: true, chatPhase: .ready)
        let shown = await waitUntil { model.notice == "接続先のブリッジは、この画面に対応していません" }
        #expect(shown, "404 で、対応していない旨を出さなかった")
        #expect(model.showsRetry)

        // つなぎ直さない。
        try await Task.sleep(for: .milliseconds(200))
        #expect(OrchestrationStubURLProtocol.received().count == 1)

        // `update` が来ても、つながない。
        model.update(isVisible: true, isForeground: true, chatPhase: .ready)
        try await Task.sleep(for: .milliseconds(100))
        #expect(OrchestrationStubURLProtocol.received().count == 1)

        // 「もう一度」で、つなぎ直す。
        OrchestrationStubURLProtocol.reset([stubStream("", holdsOpen: true)])
        model.retry()
        let reconnected = await waitUntil { OrchestrationStubURLProtocol.received().count == 1 }
        #expect(reconnected, "「もう一度」で、つながなかった")
        #expect(model.notice == nil)
        #expect(model.showsRetry == false)
    }

    @Test("Y6 ほかの 4xx では、届いた文言と「もう一度」を出し、つなぎ直さない")
    @MainActor
    func y6ShowsTheMessageOnOtherClientError() async throws {
        OrchestrationStubURLProtocol.reset([
            stubError(status: 403, error: "forbidden", message: "この画面は使えません"),
        ])
        let model = makeModel(reconnectDelay: .milliseconds(50))
        defer { model.close() }

        model.update(isVisible: true, isForeground: true, chatPhase: .ready)
        let shown = await waitUntil { model.notice == "この画面は使えません" }
        #expect(shown, "届いた文言を出さなかった")
        #expect(model.showsRetry)

        try await Task.sleep(for: .milliseconds(200))
        #expect(OrchestrationStubURLProtocol.received().count == 1)
    }

    // MARK: - Y7

    @Test("Y7 {id} がパスの1区切りとしてエスケープされ、Authorization が付く")
    @MainActor
    func y7EscapesTheIDAndAddsAuthorization() async throws {
        let id = "r-0a/1 b.default"
        let client = makeClient(token: "y7-token")

        // 組み立てた要求で確かめる。
        let stream = client.orchestrationStream(id: id)
        let url = try #require(stream.request.url)
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let segments = components.percentEncodedPath
            .split(separator: "/", omittingEmptySubsequences: true)
            .map(String.init)
        #expect(segments == ["sessions", "r-0a%2F1%20b.default", "orchestration"])
        #expect(stream.request.value(forHTTPHeaderField: "Last-Event-ID") == nil)
        let authorization = try #require(stream.request.value(forHTTPHeaderField: "Authorization"))
        #expect(authorization.hasSuffix("y7-token"))
        // 既存のストリームと同じ付け方（11.3）。
        #expect(
            authorization
                == client.stream(id: sessionID, lastEventID: nil).request
                .value(forHTTPHeaderField: "Authorization")
        )

        // つないだときも、同じ URL とヘッダーで届く。
        OrchestrationStubURLProtocol.reset([stubStream("", holdsOpen: true)])
        let model = makeModel(sessionID: id, token: "y7-token")
        defer { model.close() }
        model.update(isVisible: true, isForeground: true, chatPhase: .ready)
        let connected = await waitUntil { OrchestrationStubURLProtocol.received().count == 1 }
        #expect(connected, "オーケストレーションのストリームにつながらなかった")
        let received = try #require(OrchestrationStubURLProtocol.received().first)
        let connectedURL = try #require(received.request.url)
        let connectedComponents = try #require(
            URLComponents(url: connectedURL, resolvingAgainstBaseURL: false)
        )
        #expect(connectedComponents.percentEncodedPath == "/sessions/r-0a%2F1%20b.default/orchestration")
        #expect(received.request.value(forHTTPHeaderField: "Authorization") == authorization)
        #expect(model.notice == nil)
    }

    // MARK: - close

    @Test("6.3 ページを離れるとき（close）は、接続を止め、中身は残す")
    @MainActor
    func closeStopsTheStreamAndKeepsTheAgents() async throws {
        OrchestrationStubURLProtocol.reset([stubStream(sse("update", updateJSON()), holdsOpen: true)])
        let model = makeModel()
        model.update(isVisible: true, isForeground: true, chatPhase: .ready)
        let applied = await waitUntil { model.agents.order == ["main"] }
        #expect(applied, "update が届かなかった")

        model.close()
        let stopped = await waitUntil { OrchestrationStubURLProtocol.stopped() >= 1 }
        #expect(stopped, "close しても、切れなかった")
        #expect(model.agents.order == ["main"])
        try await Task.sleep(for: .milliseconds(150))
        #expect(OrchestrationStubURLProtocol.received().count == 1)
    }

    // MARK: - 土台

    /// 条件が満たされるまで、最大数秒ポーリングする（15.1）。時間に頼りすぎない。
    @MainActor
    private func waitUntil(timeout: Duration = .seconds(3), _ condition: () -> Bool) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while clock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }

    private func updateJSON(id: String = "main", status: String = "waiting") -> String {
        #"{"agents":[{"id":"\#(id)","depth":0,"label":"メイン","status":"\#(status)"}],"order":["\#(id)"],"loaded":true,"hidden":0}"#
    }

    /// イベント1つ分の SSE の本文（4.2）。
    private func sse(_ event: String, _ json: String, id: String? = nil) -> String {
        var lines = ["event: \(event)", "data: \(json)"]
        if let id {
            lines.append("id: \(id)")
        }
        return lines.joined(separator: "\n") + "\n\n"
    }

    private func stubStream(_ body: String, holdsOpen: Bool = false) -> OrchestrationStubURLProtocol.Stub {
        OrchestrationStubURLProtocol.Stub(
            headers: ["Content-Type": "text/event-stream"],
            body: Data(body.utf8),
            holdsOpen: holdsOpen
        )
    }

    private func stubError(status: Int, error: String, message: String) -> OrchestrationStubURLProtocol.Stub {
        OrchestrationStubURLProtocol.Stub(
            status: status,
            headers: ["Content-Type": "application/json"],
            body: Data(#"{"error":"\#(error)","message":"\#(message)"}"#.utf8)
        )
    }

    /// トークンの保存先。キーチェーンは使わない。消された回数を控える。
    private final class RecordingTokenStore: DeviceTokenStore, @unchecked Sendable {
        private let lock = NSLock()
        private var value: String?
        private var deleteCount = 0

        init(value: String? = nil) {
            self.value = value
        }

        func load() -> String? {
            lock.lock()
            defer { lock.unlock() }
            return value
        }

        func save(_ newValue: String) {
            lock.lock()
            defer { lock.unlock() }
            value = newValue
        }

        func delete() {
            lock.lock()
            defer { lock.unlock() }
            value = nil
            deleteCount += 1
        }

        /// 消された回数。
        var deletes: Int {
            lock.lock()
            defer { lock.unlock() }
            return deleteCount
        }
    }

    /// ペアリングの画面に戻す合図を控える（段階6の11.4）。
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
}

/// 決めた応答を、決めた順に返す `URLProtocol`。
///
/// `holdsOpen` の応答は、`urlProtocolDidFinishLoading` を呼ばずに接続を開いたままにする。
/// ストリームが切られたことは、`stopped()` で確かめる。
final class OrchestrationStubURLProtocol: URLProtocol {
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

    /// 受け取ったリクエストと、届いた時刻。
    struct Received {
        var request: URLRequest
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
        Self.lock.lock()
        Self.receivedRequests.append(Received(request: request, at: Date()))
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
}
