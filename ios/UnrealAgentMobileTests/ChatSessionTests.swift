//
//  ChatSessionTests.swift
//  UnrealAgentMobileTests
//

import Foundation
import Testing
@testable import UnrealAgentMobile

/// チャット画面の状態。開く、つなぐ、つなぎ直す（仕様書 7章、12章、15.4 の C4〜C7）。
///
/// 通信は `URLProtocol` を差し替えた `URLSession` で確かめる（15.1）。
/// ブリッジも Host も使わない。スタブの応答は順に1つずつ決めるので、直列に流す。
@Suite("ChatSessionTests", .serialized)
struct ChatSessionTests {
    private let baseURL = URL(string: "http://bridge.test")!
    private let sessionID = "r-0123456789abcdef.default"

    private static let stubSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ChatSessionStubURLProtocol.self]
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        return URLSession(configuration: configuration)
    }()

    @MainActor
    private func makeSession(reconnectDelay: Duration = .milliseconds(50)) -> ChatSession {
        ChatSession(
            client: BridgeClient(baseURL: baseURL, session: Self.stubSession),
            id: sessionID,
            name: "テスト",
            reconnectDelay: reconnectDelay
        )
    }

    // MARK: - C4

    @Test("C4 ストリームが not_open を返すと、open を呼んでからつなぎ直す")
    @MainActor
    func c4ReopensWhenStreamIsNotOpen() async throws {
        ChatSessionStubURLProtocol.reset([
            stubOpen(),
            stubError(status: 409, error: "not_open", message: "先にセッションを開いてください"),
            stubOpen(),
            stubStream(sse("add", messageJSON(id: "m1.0"), id: "5f2c9a1e0b7d4c33-1"), holdsOpen: true),
        ])
        let session = makeSession()
        defer { session.close() }

        await session.open()
        let reopened = await waitUntil { ChatSessionStubURLProtocol.received().count >= 4 }
        #expect(reopened, "open のやり直しと、つなぎ直しの要求が届かなかった")

        let received = ChatSessionStubURLProtocol.received()
        guard received.count >= 4 else { return }
        #expect(received.compactMap(\.request.httpMethod) == ["POST", "GET", "POST", "GET"])
        #expect(received.map(\.request.url?.path) == [
            "/sessions/\(sessionID)/open",
            "/sessions/\(sessionID)/stream",
            "/sessions/\(sessionID)/open",
            "/sessions/\(sessionID)/stream",
        ])
        // 開いた記録が消えているので、ID はまだ覚えていない。
        #expect(received[1].request.value(forHTTPHeaderField: "Last-Event-ID") == nil)
        #expect(received[3].request.value(forHTTPHeaderField: "Last-Event-ID") == nil)
        #expect(session.phase == .ready)
        #expect(session.connection == .connected)
    }

    @Test("12.3 not_open の後の open が失敗すると、phase が failed になり、接続の帯を消す")
    @MainActor
    func notOpenReopenFailureStopsConnectionBanner() async throws {
        ChatSessionStubURLProtocol.reset([
            stubOpen(),
            stubError(status: 409, error: "not_open", message: "先にセッションを開いてください"),
            stubError(status: 500, error: "open_failed", message: "セッションを開けませんでした"),
        ])
        let session = makeSession()
        defer { session.close() }

        await session.open()
        let failed = await waitUntil {
            session.phase == .failed("セッションを開けませんでした")
        }
        #expect(failed, "open のやり直しが失敗し、phase が failed にならなかった")
        // つなぎ直しはもう動いていない。帯は消す（12.3、12.4）。
        #expect(session.connection == .connected)
    }

    // MARK: - C5

    @Test("C5 ストリームが普通に終わると、待ってから Last-Event-ID 付きでつなぎ直す")
    @MainActor
    func c5ReconnectsAfterStreamEnds() async throws {
        let lastEventID = "5f2c9a1e0b7d4c33-7"
        ChatSessionStubURLProtocol.reset([
            stubOpen(),
            stubStream(sse("add", messageJSON(id: "m1.0"), id: lastEventID)),
            stubStream("", holdsOpen: true),
        ])
        let session = makeSession(reconnectDelay: .milliseconds(200))
        defer { session.close() }

        await session.open()
        let reconnected = await waitUntil { ChatSessionStubURLProtocol.received().count >= 3 }
        #expect(reconnected, "ストリームが終わった後、つなぎ直さなかった")

        let received = ChatSessionStubURLProtocol.received()
        guard received.count >= 3 else { return }
        #expect(received.compactMap(\.request.httpMethod) == ["POST", "GET", "GET"])
        #expect(received[1].request.value(forHTTPHeaderField: "Last-Event-ID") == nil)
        #expect(received[2].request.value(forHTTPHeaderField: "Last-Event-ID") == lastEventID)
        #expect(session.store.lastEventID == lastEventID)
        // 待ってから、つなぎ直す（12.1）。
        let waited = received[2].at.timeIntervalSince(received[1].at)
        #expect(waited >= 0.15, "待たずにつなぎ直した: \(waited) 秒")
    }

    // MARK: - C6

    @Test("C6 後ろに回すと切れ、前面に戻すと覚えた ID で、すぐつなぎ直す")
    @MainActor
    func c6StopsInBackgroundAndReconnectsOnActive() async throws {
        let lastEventID = "5f2c9a1e0b7d4c33-8"
        ChatSessionStubURLProtocol.reset([
            stubOpen(),
            stubStream(sse("add", messageJSON(id: "m1.0"), id: lastEventID), holdsOpen: true),
            stubStream("", holdsOpen: true),
        ])
        let session = makeSession(reconnectDelay: .seconds(5))
        defer { session.close() }

        await session.open()
        let connected = await waitUntil {
            ChatSessionStubURLProtocol.received().count >= 2 && session.store.lastEventID == lastEventID
        }
        #expect(connected, "最初のストリームにつながらなかった")
        #expect(session.connection == .connected)

        session.didEnterBackground()
        let stopped = await waitUntil { ChatSessionStubURLProtocol.stopped() >= 1 }
        #expect(stopped, "後ろに回っても、ストリームが切れなかった")
        // 部品と、覚えた ID は残す（12.2）。
        #expect(session.store.lastEventID == lastEventID)
        #expect(session.store.history.map(\.id) == ["m1.0"])

        // つなぎ直しの待ち（5秒）より前に、要求が増えない。
        try await Task.sleep(for: .milliseconds(100))
        #expect(ChatSessionStubURLProtocol.received().count == 2)

        session.didBecomeActive()
        let reconnected = await waitUntil { ChatSessionStubURLProtocol.received().count >= 3 }
        #expect(reconnected, "前面に戻っても、つなぎ直さなかった")
        let received = ChatSessionStubURLProtocol.received()
        guard received.count >= 3 else { return }
        #expect(received[2].request.value(forHTTPHeaderField: "Last-Event-ID") == lastEventID)
    }

    // MARK: - C7

    @Test("C7 ほかの 4xx では、つなぎ直しをやめて文言を出す")
    @MainActor
    func c7StopsOnOtherClientError() async throws {
        ChatSessionStubURLProtocol.reset([
            stubOpen(),
            stubError(status: 404, error: "not_found", message: "このセッションはありません"),
        ])
        let session = makeSession(reconnectDelay: .milliseconds(30))
        defer { session.close() }

        await session.open()
        let stopped = await waitUntil {
            session.connection == .stopped("このセッションはありません")
        }
        #expect(stopped, "つなぎ直しをやめなかった")
        #expect(session.phase == .ready)

        // 短い待ち時間の後も、要求が増えない（12.3）。
        try await Task.sleep(for: .milliseconds(200))
        #expect(ChatSessionStubURLProtocol.received().count == 2)
        #expect(session.connection == .stopped("このセッションはありません"))
    }

    // MARK: - 開く・イベントの扱い

    @Test("7.1 open に失敗すると、phase が failed になり、ストリームを始めない")
    @MainActor
    func openFailureShowsMessageAndDoesNotStream() async throws {
        ChatSessionStubURLProtocol.reset([
            stubError(status: 500, error: "open_failed", message: "セッションを開けませんでした"),
        ])
        let session = makeSession()
        defer { session.close() }

        await session.open()
        #expect(session.phase == .failed("セッションを開けませんでした"))

        try await Task.sleep(for: .milliseconds(100))
        #expect(ChatSessionStubURLProtocol.received().count == 1)
        #expect(ChatSessionStubURLProtocol.received().allSatisfy { $0.request.httpMethod == "POST" })
    }

    @Test("10.3 読めない data のイベントで、接続を切り、ID を捨てて、つなぎ直す")
    @MainActor
    func unreadableEventForgetsIDAndReconnects() async throws {
        let body = sse("add", messageJSON(id: "m1.0"), id: "5f2c9a1e0b7d4c33-9")
            + sse("replace", "{not json")
        ChatSessionStubURLProtocol.reset([
            stubOpen(),
            stubStream(body, holdsOpen: true),
            stubStream("", holdsOpen: true),
        ])
        let session = makeSession(reconnectDelay: .seconds(5))
        defer { session.close() }

        await session.open()
        let reconnected = await waitUntil { ChatSessionStubURLProtocol.received().count >= 3 }
        #expect(reconnected, "読めないイベントの後、つなぎ直さなかった")

        let received = ChatSessionStubURLProtocol.received()
        guard received.count >= 3 else { return }
        #expect(received.compactMap(\.request.httpMethod) == ["POST", "GET", "GET"])
        // 覚えていた ID を捨て、全体の同期からやり直す（A10）。
        #expect(session.store.lastEventID == nil)
        #expect(received[2].request.value(forHTTPHeaderField: "Last-Event-ID") == nil)
        #expect(ChatSessionStubURLProtocol.stopped() >= 1)
    }

    // MARK: - 古い履歴（7.6）

    @Test("7.6 古い履歴を、先頭の履歴の ID を before にして読み、先頭に足す")
    @MainActor
    func loadOlderInsertsHistoryAtTheFront() async throws {
        let history = """
        {"parts": [{"id": "m0.0", "kind": "message", "role": "you", "text": "もっと前"}], "more": false}
        """
        ChatSessionStubURLProtocol.reset([
            stubOpen(),
            stubStream(statusSSE(olderHistory: true) + sse("add", messageJSON(id: "m1.0")), holdsOpen: true),
            ChatSessionStubURLProtocol.Stub(body: Data(history.utf8)),
        ])
        let session = makeSession()
        defer { session.close() }

        await session.open()
        let loaded = await waitUntil { session.store.history.map(\.id) == ["m1.0"] }
        #expect(loaded, "履歴の部品が届かなかった")
        #expect(session.store.status?.olderHistory == true)

        await session.loadOlder()

        #expect(session.store.history.map(\.id) == ["m0.0", "m1.0"])
        #expect(session.isLoadingOlder == false)
        #expect(session.olderError == nil)
        let received = ChatSessionStubURLProtocol.received()
        let historyRequest = try #require(received.last)
        let url = try #require(historyRequest.request.url)
        #expect(url.path == "/sessions/\(sessionID)/history")
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(components.queryItems == [URLQueryItem(name: "before", value: "m1.0")])
    }

    @Test("7.6 古い履歴を読めないときは、olderError に文言を出す")
    @MainActor
    func loadOlderShowsError() async throws {
        ChatSessionStubURLProtocol.reset([
            stubOpen(),
            stubStream(statusSSE(olderHistory: true) + sse("add", messageJSON(id: "m1.0")), holdsOpen: true),
            stubError(status: 500, error: "history_failed", message: "履歴を読めませんでした"),
        ])
        let session = makeSession()
        defer { session.close() }

        await session.open()
        let loaded = await waitUntil { session.store.history.map(\.id) == ["m1.0"] }
        #expect(loaded, "履歴の部品が届かなかった")

        await session.loadOlder()

        #expect(session.olderError == "履歴を読めませんでした")
        #expect(session.isLoadingOlder == false)
        #expect(session.store.history.map(\.id) == ["m1.0"])
    }

    @Test("7.6 olderHistory が偽なら、古い履歴を読まない")
    @MainActor
    func loadOlderDoesNothingWithoutOlderHistory() async throws {
        ChatSessionStubURLProtocol.reset([
            stubOpen(),
            stubStream(statusSSE(olderHistory: false) + sse("add", messageJSON(id: "m1.0")), holdsOpen: true),
        ])
        let session = makeSession()
        defer { session.close() }

        await session.open()
        let loaded = await waitUntil { session.store.history.map(\.id) == ["m1.0"] }
        #expect(loaded, "履歴の部品が届かなかった")

        await session.loadOlder()

        #expect(ChatSessionStubURLProtocol.received().count == 2)
        #expect(session.isLoadingOlder == false)
        #expect(session.olderError == nil)
    }

    // MARK: - 土台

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

    private func messageJSON(id: String, role: String = "you", text: String = "こんにちは") -> String {
        #"{"id":"\#(id)","kind":"message","role":"\#(role)","text":"\#(text)"}"#
    }

    private func statusSSE(olderHistory: Bool) -> String {
        sse(
            "add",
            #"{"id":"status","kind":"status","connected":true,"running":true,"olderHistory":\#(olderHistory)}"#
        )
    }

    /// イベント1つ分の SSE の本文（10.2）。
    private func sse(_ event: String, _ json: String, id: String? = nil) -> String {
        var lines = ["event: \(event)", "data: \(json)"]
        if let id {
            lines.append("id: \(id)")
        }
        return lines.joined(separator: "\n") + "\n\n"
    }

    private func stubOpen() -> ChatSessionStubURLProtocol.Stub {
        ChatSessionStubURLProtocol.Stub(status: 200)
    }

    private func stubStream(_ body: String, holdsOpen: Bool = false) -> ChatSessionStubURLProtocol.Stub {
        ChatSessionStubURLProtocol.Stub(
            status: 200,
            headers: ["Content-Type": "text/event-stream"],
            body: Data(body.utf8),
            holdsOpen: holdsOpen
        )
    }

    private func stubError(status: Int, error: String, message: String) -> ChatSessionStubURLProtocol.Stub {
        ChatSessionStubURLProtocol.Stub(
            status: status,
            headers: ["Content-Type": "application/json"],
            body: Data(#"{"error":"\#(error)","message":"\#(message)"}"#.utf8)
        )
    }
}

/// 決めた応答を、決めた順に返す `URLProtocol`（15.1）。
///
/// `holdsOpen` の応答は、`urlProtocolDidFinishLoading` を呼ばずに接続を開いたままにする。
/// ストリームが切られたことは、`stopped()` で確かめる。
final class ChatSessionStubURLProtocol: URLProtocol {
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
