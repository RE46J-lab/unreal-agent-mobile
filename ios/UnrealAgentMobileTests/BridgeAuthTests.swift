//
//  BridgeAuthTests.swift
//  UnrealAgentMobileTests
//

import Foundation
import Testing
@testable import UnrealAgentMobile

/// トークンの付与と `POST /pair`（仕様書 11.3、11.4、7章、14.3 の W1、W2）。
///
/// 通信は `URLProtocol` を差し替えた `URLSession` で確かめる。ブリッジも Host も使わない。
/// スタブの応答は1つを共有するので、直列に流す。
@Suite("BridgeAuthTests", .serialized)
struct BridgeAuthTests {
    private let baseURL = URL(string: "http://bridge.test")!
    private let sessionID = "r-0123456789abcdef.default"

    /// スタブを使う `URLSession`。応答はテストごとに `BridgeAuthStubURLProtocol.respond` で決める。
    private static let stubSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [BridgeAuthStubURLProtocol.self]
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        return URLSession(configuration: configuration)
    }()

    private func makeClient(token: String?) -> BridgeClient {
        BridgeClient(baseURL: baseURL, session: Self.stubSession, token: token)
    }

    /// 直近に受け取った要求の `Authorization`。
    private func receivedAuthorization() -> String? {
        BridgeAuthStubURLProtocol.received().last?.request
            .value(forHTTPHeaderField: "Authorization")
    }

    // MARK: - W1

    @Test("W1 トークンがあると、段階3〜5のすべての呼び出しに Authorization が付く")
    func w1AddsAuthorizationToEveryCall() async throws {
        let token = "w1-test-token-3f9a1c2e"
        let authorization = "Bearer \(token)"

        BridgeAuthStubURLProtocol.respond(body: Data(#"{"sessions":[]}"#.utf8))
        _ = try await makeClient(token: token).sessions()
        #expect(receivedAuthorization() == authorization)

        BridgeAuthStubURLProtocol.respond(status: 200)
        try await makeClient(token: token).open(id: sessionID)
        #expect(receivedAuthorization() == authorization)

        BridgeAuthStubURLProtocol.respond(body: Data(#"{"parts":[],"more":false}"#.utf8))
        _ = try await makeClient(token: token).history(id: sessionID, before: "m1.0")
        #expect(receivedAuthorization() == authorization)

        BridgeAuthStubURLProtocol.respond(body: Data(#"{"commands":[]}"#.utf8))
        _ = try await makeClient(token: token).commands()
        #expect(receivedAuthorization() == authorization)

        BridgeAuthStubURLProtocol.respond(body: Data(#"{"kind":"sent"}"#.utf8))
        _ = try await makeClient(token: token)
            .input(id: sessionID, inputID: "u1", text: "こんにちは")
        #expect(receivedAuthorization() == authorization)

        BridgeAuthStubURLProtocol.respond(body: Data(#"{"kind":"sent"}"#.utf8))
        _ = try await makeClient(token: token).pick(id: sessionID, picker: "p1", choice: 2)
        #expect(receivedAuthorization() == authorization)

        BridgeAuthStubURLProtocol.respond(body: Data(#"{"kind":"sent"}"#.utf8))
        _ = try await makeClient(token: token).pickBack(id: sessionID, picker: "p1")
        #expect(receivedAuthorization() == authorization)

        BridgeAuthStubURLProtocol.respond(body: Data(#"{"kind":"sent"}"#.utf8))
        _ = try await makeClient(token: token)
            .decide(id: sessionID, operation: "op-1", allow: true)
        #expect(receivedAuthorization() == authorization)

        BridgeAuthStubURLProtocol.respond(body: Data(#"{"text":"ok"}"#.utf8))
        _ = try await makeClient(token: token).export(id: sessionID, part: "m1.0")
        #expect(receivedAuthorization() == authorization)

        // ストリームはつながず、組み立てた要求のヘッダーだけを見る（14.3 の W1）。
        let stream = makeClient(token: token)
            .stream(id: sessionID, lastEventID: "5f2c9a1e0b7d4c33-42")
        #expect(stream.request.value(forHTTPHeaderField: "Authorization") == authorization)
        // 覚えた ID は、これまでどおり付く（10.4）。
        #expect(stream.request.value(forHTTPHeaderField: "Last-Event-ID") == "5f2c9a1e0b7d4c33-42")
    }

    @Test("W1 トークンがなければ、Authorization は付かない")
    func w1OmitsAuthorizationWithoutToken() async throws {
        BridgeAuthStubURLProtocol.respond(body: Data(#"{"sessions":[]}"#.utf8))

        _ = try await makeClient(token: nil).sessions()
        let request = try #require(BridgeAuthStubURLProtocol.received().last?.request)
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(request.allHTTPHeaderFields?.keys.contains("Authorization") != true)

        let stream = makeClient(token: nil).stream(id: sessionID, lastEventID: nil)
        #expect(stream.request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(stream.request.allHTTPHeaderFields?.keys.contains("Authorization") != true)
    }

    // MARK: - W2

    @Test("W2 pair の本文に code と name が入り、Authorization は付かない")
    func w2PostsCodeAndNameWithoutAuthorization() async throws {
        let json = #"{"token":"w2-test-token","device":{"id":"3f9a1c2e","name":"iPhone"}}"#
        BridgeAuthStubURLProtocol.respond(body: Data(json.utf8))

        // トークンを持つクライアントでも、pair には Authorization を付けない（11.3）。
        let reply = try await makeClient(token: "w2-held-token")
            .pair(code: "7KQ2-M9XD", name: "iPhone")

        #expect(reply.token == "w2-test-token")
        #expect(reply.device == PairDevice(id: "3f9a1c2e", name: "iPhone"))

        let received = try #require(BridgeAuthStubURLProtocol.received().first)
        #expect(received.request.httpMethod == "POST")
        #expect(received.request.url?.path == "/pair")
        #expect(received.request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(received.request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(received.request.allHTTPHeaderFields?.keys.contains("Authorization") != true)

        let body = try JSONDecoder().decode(PairBody.self, from: received.body)
        #expect(body.code == "7KQ2-M9XD")
        #expect(body.name == "iPhone")
    }

    /// `POST /pair` の本文（仕様書 7.1）。項目名だけを確かめる。
    private struct PairBody: Decodable {
        var code: String
        var name: String
    }
}

/// 決めた応答を返す `URLProtocol`（15.1）。
///
/// このスイートは直列に流すので、応答は順に1つずつ決める。
final class BridgeAuthStubURLProtocol: URLProtocol {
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
