//
//  Stage5ApprovalTests.swift
//  UnrealAgentMobileTests
//

import Foundation
import Testing
@testable import UnrealAgentMobile

/// 承認カードの「許可」「拒否」の送信（段階5の仕様書の 5.1、10.1、13.3 の G1、G2）。
///
/// 通信は `URLProtocol` を差し替えた `URLSession` で確かめる。ブリッジも Host も使わない。
/// スタブの応答は順に1つずつ決めるので、直列に流す。
@Suite("Stage5ApprovalTests", .serialized)
struct Stage5ApprovalTests {
    private let baseURL = URL(string: "http://bridge.test")!
    private let sessionID = "r-0123456789abcdef.default"
    private let operation = "op-1"

    private static let stubSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Stage5ApprovalStubURLProtocol.self]
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        return URLSession(configuration: configuration)
    }()

    // MARK: - G1

    @Test("G1 承認は操作をパスの1区切りにして allow を送り、notice を読む")
    func g1SendsTheOperationAndAllow() async throws {
        Stage5ApprovalStubURLProtocol.reset([
            stage5NoticeStub(level: "info", text: "許可しました"),
            stage5NoticeStub(level: "info", text: "拒否しました"),
        ])
        let client = BridgeClient(baseURL: baseURL, session: Self.stubSession)

        let allowed = try await client.decide(id: sessionID, operation: operation, allow: true)
        #expect(allowed == .notice(NoticeReply(level: .info, text: "許可しました")))

        let denied = try await client.decide(id: sessionID, operation: "tool/2", allow: false)
        #expect(denied == .notice(NoticeReply(level: .info, text: "拒否しました")))

        let received = Stage5ApprovalStubURLProtocol.received()
        #expect(received.count == 2)
        #expect(received.compactMap(\.request.httpMethod) == ["POST", "POST"])
        #expect(received.compactMap(\.request.url?.path) == [
            "/sessions/\(sessionID)/approvals/\(operation)",
            "/sessions/\(sessionID)/approvals/tool/2",
        ])
        #expect(received.map { $0.request.value(forHTTPHeaderField: "Content-Type") }
            == ["application/json", "application/json"])

        let bodies = try received.map(stage5AllowBody)
        #expect(bodies.map(\.allow) == [true, false])

        // `{operation}` はパスの1区切りとしてエスケープする（5.1）。
        let escaped = try #require(received.last?.request.url)
        let components = try #require(URLComponents(url: escaped, resolvingAgainstBaseURL: false))
        #expect(components.percentEncodedPath == "/sessions/\(sessionID)/approvals/tool%2F2")
    }

    // MARK: - G2

    @Test("G2 送っている間は decidingOperations に入り、終わると外れる")
    @MainActor
    func g2KeepsTheOperationWhileSending() async throws {
        Stage5ApprovalStubURLProtocol.reset([
            stage5HeldNoticeStub(level: "info", text: "許可しました"),
        ])
        let session = stage5MakeSession()
        defer { session.close() }

        let deciding = Task { await session.decide(operation: operation, allow: true) }
        let started = await stage5WaitUntil {
            session.decidingOperations == [operation]
                && Stage5ApprovalStubURLProtocol.received().count == 1
        }
        #expect(started, "decidingOperations に入らなかった")

        // 送っている間は、同じ操作をもう送らない（10.1）。
        await session.decide(operation: operation, allow: true)
        #expect(Stage5ApprovalStubURLProtocol.received().count == 1)
        #expect(session.decidingOperations == [operation])

        Stage5ApprovalStubURLProtocol.release()
        await deciding.value
        // 終わったら必ず外す（10.1）。
        #expect(session.decidingOperations.isEmpty)
        // 応答の notice を出す（10.1）。
        #expect(session.notice?.level == .info)
        #expect(session.notice?.text == "許可しました")
    }

    @Test("G2 通信できないときは警告を出し、ボタンを押せる状態に戻す")
    @MainActor
    func g2TransportFailureRestoresTheButtons() async throws {
        Stage5ApprovalStubURLProtocol.reset([stage5FailureStub(.cannotConnectToHost)])
        let session = stage5MakeSession()
        defer { session.close() }

        await session.decide(operation: operation, allow: false)

        // ボタンを押せる状態に戻り（10.1）、9.3 の文言を警告で出す。
        #expect(session.decidingOperations.isEmpty)
        #expect(session.notice == ChatSession.Notice(
            level: .warning,
            text: "ブリッジにつながりません。接続先と、PC でブリッジが動いているかを確かめてください"
        ))

        // ボタンは押せる状態に戻っている。同じ操作をもう一度押してよい（10.1）。
        Stage5ApprovalStubURLProtocol.reset([stage5NoticeStub(level: "info", text: "拒否しました")])
        await session.decide(operation: operation, allow: false)
        #expect(session.decidingOperations.isEmpty)
        #expect(session.notice?.level == .info)
        #expect(session.notice?.text == "拒否しました")

        let received = Stage5ApprovalStubURLProtocol.received()
        #expect(received.count == 1)
        #expect(received[0].request.httpMethod == "POST")
        #expect(received[0].request.url?.path == "/sessions/\(sessionID)/approvals/\(operation)")
        let bodies = try received.map(stage5AllowBody)
        #expect(bodies.map(\.allow) == [false])
    }

    // MARK: - 土台

    @MainActor
    private func stage5MakeSession() -> ChatSession {
        ChatSession(
            client: BridgeClient(baseURL: baseURL, session: Self.stubSession),
            id: sessionID,
            name: "テスト",
            reconnectDelay: .seconds(60)
        )
    }

    private func stage5NoticeStub(level: String, text: String) -> Stage5ApprovalStubURLProtocol.Stub {
        stage5JSONStub(#"{"kind":"notice","level":"\#(level)","text":"\#(text)"}"#)
    }

    /// 応答を `release()` まで返さないスタブ。送信を待たせたまま、ほかの操作を確かめる。
    private func stage5HeldNoticeStub(level: String, text: String) -> Stage5ApprovalStubURLProtocol.Stub {
        Stage5ApprovalStubURLProtocol.Stub(
            body: Data(#"{"kind":"notice","level":"\#(level)","text":"\#(text)"}"#.utf8),
            holds: true
        )
    }

    private func stage5JSONStub(_ json: String) -> Stage5ApprovalStubURLProtocol.Stub {
        Stage5ApprovalStubURLProtocol.Stub(body: Data(json.utf8))
    }

    private func stage5FailureStub(_ code: URLError.Code) -> Stage5ApprovalStubURLProtocol.Stub {
        Stage5ApprovalStubURLProtocol.Stub(failure: code)
    }

    private func stage5AllowBody(_ received: Stage5ApprovalStubURLProtocol.Received) throws -> Stage5ApprovalBody {
        try JSONDecoder().decode(Stage5ApprovalBody.self, from: received.body)
    }

    /// 条件が満たされるまで、最大数秒ポーリングする。時間に頼りすぎない。
    @MainActor
    private func stage5WaitUntil(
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
}

/// `POST /sessions/{id}/approvals/{operation}` の本文（段階5の仕様書の 5.1）。
private struct Stage5ApprovalBody: Decodable {
    var allow: Bool
}

/// 決めた応答を、決めた順に返す `URLProtocol`。
///
/// `holds` の応答は `release()` まで返さない。送信を待たせたまま、ほかの操作を確かめられる。
final class Stage5ApprovalStubURLProtocol: URLProtocol {
    /// スタブが返す応答。
    struct Stub {
        var status: Int = 200
        var headers: [String: String] = ["Content-Type": "application/json"]
        var body: Data = Data()
        /// 通信できないことを表す。あれば応答を返さず、このエラーで失敗する。
        var failure: URLError.Code?
        /// 応答を `release()` まで返さない。
        var holds = false
    }

    /// 受け取ったリクエストと、その本文。
    struct Received {
        var request: URLRequest
        var body: Data
    }

    private struct Held {
        var urlProtocol: Stage5ApprovalStubURLProtocol
        var stub: Stub
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var stubs: [Stub] = []
    nonisolated(unsafe) private static var receivedRequests: [Received] = []
    nonisolated(unsafe) private static var held: [Held] = []

    /// 次の呼び出しに返す応答を決める。控えたリクエストは捨てる。
    static func reset(_ stubs: [Stub] = []) {
        lock.lock()
        let pending = held
        held = []
        Self.stubs = stubs
        receivedRequests = []
        lock.unlock()
        for item in pending {
            item.urlProtocol.finish(item.stub)
        }
    }

    static func received() -> [Received] {
        lock.lock()
        defer { lock.unlock() }
        return receivedRequests
    }

    /// 保留していた応答を返す。
    static func release() {
        lock.lock()
        let pending = held
        held = []
        lock.unlock()
        for item in pending {
            item.urlProtocol.finish(item.stub)
        }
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
        let stub = Self.stubs.isEmpty
            ? Stub(
                status: 500,
                body: Data(#"{"error":"unexpected","message":"決めていない要求です"}"#.utf8)
            )
            : Self.stubs.removeFirst()
        if stub.holds {
            Self.held.append(Held(urlProtocol: self, stub: stub))
        }
        Self.lock.unlock()

        guard !stub.holds else { return }
        respond(with: stub)
    }

    override func stopLoading() {
        Self.lock.lock()
        Self.held.removeAll { $0.urlProtocol === self }
        Self.lock.unlock()
    }

    /// 応答を返す。保留していた接続にも使う。
    private func finish(_ stub: Stub) {
        respond(with: stub)
    }

    private func respond(with stub: Stub) {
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
