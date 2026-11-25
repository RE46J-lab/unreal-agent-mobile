//
//  BridgeClientTests.swift
//  UnrealAgentMobileTests
//

import Foundation
import Testing
@testable import UnrealAgentMobile

/// ブリッジの呼び出しとストリームの接続（仕様書 9.1、10.1、15.4 の C1〜C3）。
///
/// 通信は `URLProtocol` を差し替えた `URLSession` で確かめる（15.1）。
/// ブリッジも Host も使わない。スタブの応答は1つを共有するので、直列に流す。
@Suite("BridgeClientTests", .serialized)
struct BridgeClientTests {
    private let baseURL = URL(string: "http://bridge.test")!

    /// スタブを使う `URLSession`。応答はテストごとに `BridgeClientStubURLProtocol.respond` で決める。
    private static let stubSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [BridgeClientStubURLProtocol.self]
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        return URLSession(configuration: configuration)
    }()

    private func makeClient() -> BridgeClient {
        BridgeClient(baseURL: baseURL, session: Self.stubSession)
    }

    // MARK: - 一覧（C1）

    @Test("C1 一覧は、届いた順のまま読める")
    func c1ReadsSessionsInReceivedOrder() async throws {
        let json = """
        {"sessions": [
          {"id": "r-second.default", "name": "second", "workspace": "/Users/me/b",
           "instance": "work", "updatedAt": "2026-11-15T03:21:45Z", "extra": true},
          {"id": "r-first.default", "name": "first", "workspace": "/Users/me/a"},
          {"id": "r-third.default", "name": "third", "workspace": "/Users/me/c",
           "instance": "default", "updatedAt": "2026-11-15T03:19:00Z"}
        ]}
        """
        BridgeClientStubURLProtocol.respond(body: Data(json.utf8))

        let sessions = try await makeClient().sessions()

        #expect(sessions.map(\.id) == ["r-second.default", "r-first.default", "r-third.default"])
        #expect(sessions.map(\.name) == ["second", "first", "third"])
        #expect(sessions[0].instance == "work")
        #expect(sessions[1].instance == "default")
        #expect(sessions[1].updatedAt == nil)

        let received = try #require(BridgeClientStubURLProtocol.received().first)
        #expect(received.request.httpMethod == "GET")
        #expect(received.request.url?.absoluteString == "http://bridge.test/sessions")
    }

    // MARK: - エラーの文言（C2、9.3）

    @Test("C2 ブリッジのエラーの本文は、その message を文言にする")
    func c2UsesBridgeMessage() async throws {
        BridgeClientStubURLProtocol.respond(
            status: 404,
            body: Data(#"{"error":"not_found","message":"この経路はありません"}"#.utf8)
        )

        do {
            _ = try await makeClient().sessions()
            Issue.record("エラーにならなかった")
        } catch let error as BridgeError {
            #expect(error == .bridge(status: 404, code: "not_found", message: "この経路はありません"))
            #expect(error.message == "この経路はありません")
            #expect(error.statusCode == 404)
        } catch {
            Issue.record("BridgeError でない: \(error)")
        }
    }

    @Test("C2 JSON でない応答は「ブリッジの応答を読めませんでした」の文言になる")
    func c2UsesFallbackMessageForNonJSONResponse() async throws {
        BridgeClientStubURLProtocol.respond(status: 502, body: Data("<html>bad gateway</html>".utf8))

        do {
            _ = try await makeClient().sessions()
            Issue.record("エラーにならなかった")
        } catch let error as BridgeError {
            #expect(error == .http(status: 502))
            #expect(error.message == "ブリッジの応答を読めませんでした。PC とアプリの版を確かめてください")
        } catch {
            Issue.record("BridgeError でない: \(error)")
        }
    }

    @Test("C2 項目が足りない応答も「ブリッジの応答を読めませんでした」の文言になる")
    func c2UsesFallbackMessageForIncompleteResponse() async throws {
        BridgeClientStubURLProtocol.respond(status: 200, body: Data(#"{"sessions":[{"id":"a.default"}]}"#.utf8))

        do {
            _ = try await makeClient().sessions()
            Issue.record("読めてしまった")
        } catch let error as BridgeError {
            #expect(error == .decoding)
            #expect(error.message == "ブリッジの応答を読めませんでした。PC とアプリの版を確かめてください")
        } catch {
            Issue.record("BridgeError でない: \(error)")
        }
    }

    @Test("C2 通信できないときは「ブリッジにつながりません」の文言になる")
    func c2UsesTransportMessage() async throws {
        BridgeClientStubURLProtocol.respond(failure: .cannotConnectToHost)

        do {
            _ = try await makeClient().sessions()
            Issue.record("エラーにならなかった")
        } catch let error as BridgeError {
            #expect(error == .transport)
            #expect(error.message == "ブリッジにつながりません。接続先と、PC でブリッジが動いているかを確かめてください")
        } catch {
            Issue.record("BridgeError でない: \(error)")
        }
    }

    // MARK: - ストリームのヘッダー（C3、10.4）

    @Test("C3 覚えた ID があれば、ストリームに Last-Event-ID が付く")
    func c3SendsRememberedLastEventID() async throws {
        BridgeClientStubURLProtocol.respond(headers: ["Content-Type": "text/event-stream"])

        try await makeClient()
            .stream(id: "r-0123456789abcdef.default", lastEventID: "5f2c9a1e0b7d4c33-42")
            .run { _ in }

        let received = try #require(BridgeClientStubURLProtocol.received().first)
        #expect(received.request.value(forHTTPHeaderField: "Last-Event-ID") == "5f2c9a1e0b7d4c33-42")
        #expect(received.request.httpMethod == "GET")
        #expect(received.request.url?.absoluteString
            == "http://bridge.test/sessions/r-0123456789abcdef.default/stream")
    }

    @Test("C3 覚えた ID がなければ、Last-Event-ID は付かない")
    func c3OmitsLastEventIDWhenNotRemembered() async throws {
        BridgeClientStubURLProtocol.respond(headers: ["Content-Type": "text/event-stream"])

        try await makeClient()
            .stream(id: "r-0123456789abcdef.default", lastEventID: nil)
            .run { _ in }

        let received = try #require(BridgeClientStubURLProtocol.received().first)
        #expect(received.request.value(forHTTPHeaderField: "Last-Event-ID") == nil)
        #expect(received.request.allHTTPHeaderFields?.keys.contains("Last-Event-ID") != true)
    }

    // MARK: - ストリームの受信（10.1）

    @Test("10.1 200 の応答では、イベントを届いた順に渡し、確定していないイベントは捨てる")
    func deliversEventsInOrder() async throws {
        let body = [
            "event: reset",
            "data: {\"scope\":\"all\"}",
            "id: 5f2c9a1e0b7d4c33-1",
            "",
            "event: add",
            "data: {\"id\":\"m1.0\",\"kind\":\"message\",\"role\":\"agent\",\"text\":\"こんにちは\"}",
            "",
            ": keepalive",
            "",
            "event: add",
            "data: {\"id\":\"m2.0\",\"kind\":\"message\",\"role\":\"you\",\"text\":\"はい\"}",
            "id: 5f2c9a1e0b7d4c33-2",
            "",
            // 空の行がないまま接続が終わるイベント。捨てられる（P7、10.2）。
            "event: add",
            "data: {\"id\":\"m3.0\"}",
            "",
        ].joined(separator: "\n")
        BridgeClientStubURLProtocol.respond(headers: ["Content-Type": "text/event-stream"], body: Data(body.utf8))
        let recorder = BridgeClientRecorder()

        try await makeClient()
            .stream(id: "r-0123456789abcdef.default", lastEventID: nil)
            .run { event in await recorder.append(event) }

        let events = await recorder.events
        #expect(events.count == 3)
        #expect(events.map(\.event) == ["reset", "add", "add"])
        #expect(events.map(\.id) == ["5f2c9a1e0b7d4c33-1", nil, "5f2c9a1e0b7d4c33-2"])
        #expect(events[0].data == Data(#"{"scope":"all"}"#.utf8))
        #expect(events[1].data == Data(#"{"id":"m1.0","kind":"message","role":"agent","text":"こんにちは"}"#.utf8))
        #expect(events[2].data == Data(#"{"id":"m2.0","kind":"message","role":"you","text":"はい"}"#.utf8))
    }

    @Test("10.1 200 以外の応答は、本文を読んで BridgeError にする")
    func throwsBridgeErrorForNotOKResponse() async throws {
        BridgeClientStubURLProtocol.respond(
            status: 409,
            body: Data(#"{"error":"not_open","message":"先にセッションを開いてください"}"#.utf8)
        )
        let recorder = BridgeClientRecorder()

        do {
            try await makeClient()
                .stream(id: "r-0123456789abcdef.default", lastEventID: nil)
                .run { event in await recorder.append(event) }
            Issue.record("エラーにならなかった")
        } catch let error as BridgeError {
            #expect(error == .bridge(status: 409, code: "not_open", message: "先にセッションを開いてください"))
            #expect(error.isNotOpen)
        } catch {
            Issue.record("BridgeError でない: \(error)")
        }
        let events = await recorder.events
        #expect(events.isEmpty)
    }

    @Test("10.1 200 以外で JSON でない本文は、状態コードだけの BridgeError になる")
    func throwsHTTPErrorForNotOKResponseWithNonJSONBody() async throws {
        BridgeClientStubURLProtocol.respond(status: 500, body: Data("upstream failed".utf8))

        do {
            try await makeClient()
                .stream(id: "r-0123456789abcdef.default", lastEventID: nil)
                .run { _ in }
            Issue.record("エラーにならなかった")
        } catch let error as BridgeError {
            #expect(error == .http(status: 500))
            #expect(error.message == "ブリッジの応答を読めませんでした。PC とアプリの版を確かめてください")
        } catch {
            Issue.record("BridgeError でない: \(error)")
        }
    }

    // MARK: - 履歴と open（9.1、段階2の仕様書の 10.2）

    @Test("9.1 履歴は parts と more を読み、before を問い合わせに付ける")
    func readsHistoryPage() async throws {
        let json = """
        {"parts": [
          {"id": "m3.0", "kind": "message", "role": "you", "text": "前の会話"},
          {"id": "t2.0", "kind": "tools",
           "calls": [{"name": "Bash", "target": "go test", "status": "completed"}]}
        ], "more": true}
        """
        BridgeClientStubURLProtocol.respond(body: Data(json.utf8))

        let page = try await makeClient().history(id: "r-a.default", before: "m4.0")

        #expect(page.parts.map(\.id) == ["m3.0", "t2.0"])
        #expect(page.parts[0].payload == .message(MessagePart(role: "you", text: "前の会話")))
        #expect(page.parts[1].payload == .tools(ToolsPart(calls: [
            ToolCall(name: "Bash", target: "go test", status: "completed"),
        ])))
        #expect(page.more)

        let received = try #require(BridgeClientStubURLProtocol.received().first)
        let url = try #require(received.request.url)
        #expect(url.path == "/sessions/r-a.default/history")
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(components.queryItems == [URLQueryItem(name: "before", value: "m4.0")])
    }

    @Test("9.2 履歴の応答に more がないときは、読めない応答として扱う")
    func rejectsHistoryWithoutMore() async throws {
        BridgeClientStubURLProtocol.respond(body: Data(#"{"parts":[]}"#.utf8))

        do {
            _ = try await makeClient().history(id: "r-a.default", before: "m1.0")
            Issue.record("読めてしまった")
        } catch let error as BridgeError {
            #expect(error == .decoding)
        } catch {
            Issue.record("BridgeError でない: \(error)")
        }
    }

    @Test("9.1 open は本文を送らず、応答の本文を読まない")
    func postsOpenWithEmptyBody() async throws {
        // 状態コードだけを見るので、本文が JSON でなくても成功になる。
        BridgeClientStubURLProtocol.respond(status: 200, body: Data("<html>ok</html>".utf8))

        try await makeClient().open(id: "r-a.default")

        let received = try #require(BridgeClientStubURLProtocol.received().first)
        #expect(received.request.httpMethod == "POST")
        #expect(received.request.url?.absoluteString == "http://bridge.test/sessions/r-a.default/open")
        #expect(received.body.isEmpty)
    }

    @Test("9.1 {id} は、URL のパスの1区切りとしてエスケープする")
    func escapesSessionIDAsOnePathSegment() async throws {
        BridgeClientStubURLProtocol.respond(status: 200)

        try await makeClient().open(id: "a/b?c#d e")

        let received = try #require(BridgeClientStubURLProtocol.received().first)
        let url = try #require(received.request.url)
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(components.percentEncodedPath == "/sessions/a%2Fb%3Fc%23d%20e/open")
        #expect(components.query == nil)
        #expect(components.fragment == nil)
    }
}

/// `onEvent` に渡されたイベントを、呼ばれた順に控える。
private actor BridgeClientRecorder {
    private(set) var events: [SSEEvent] = []

    func append(_ event: SSEEvent) {
        events.append(event)
    }
}

/// 決めた応答を返す `URLProtocol`（15.1）。
///
/// このスイートは直列に流すので、応答は順に1つずつ決める。
final class BridgeClientStubURLProtocol: URLProtocol {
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
