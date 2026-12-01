//
//  ToolDetailTests.swift
//  UnrealAgentMobileTests
//

import Foundation
import Testing
@testable import UnrealAgentMobile

/// ツールの実行の詳細（仕様書 5.3、6.4、6.5、8.2 の Y4〜Y6）。
///
/// 通信は `URLProtocol` を差し替えた `URLSession` で確かめる。ブリッジも Host も使わない。
/// スタブの応答は順に1つずつ決めるので、直列に流す。
@Suite("ToolDetailTests", .serialized)
struct ToolDetailTests {
    private let baseURL = URL(string: "http://bridge.test")!
    private let sessionID = "r-0123456789abcdef.default"
    private let partID = "t1.0"

    private static let stubSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ToolDetailStubURLProtocol.self]
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        return URLSession(configuration: configuration)
    }()

    private func makeClient(token: String? = nil) -> BridgeClient {
        BridgeClient(baseURL: baseURL, session: Self.stubSession, token: token)
    }

    @MainActor
    private func makeModel(
        token: String? = nil,
        tokenStore: DeviceTokenStore = RecordingTokenStore()
    ) -> ToolDetailModel {
        ToolDetailModel(
            client: makeClient(token: token),
            sessionID: sessionID,
            partID: partID,
            index: 2,
            tokenStore: tokenStore
        )
    }

    private func stub(status: Int = 200, body: String) -> ToolDetailStubURLProtocol.Stub {
        ToolDetailStubURLProtocol.Stub(
            status: status,
            headers: ["Content-Type": "application/json"],
            body: Data(body.utf8)
        )
    }

    // MARK: - Y4（5.3、6.4）

    @Test("Y4 詳細の応答が読める")
    func y4ReadsDetail() throws {
        let json = """
        {
          "name": "Bash",
          "target": "go test ./...",
          "status": "completed",
          "blocks": [
            {"title": "コマンド", "kind": "text", "text": "go test ./...", "truncated": false},
            {"title": "差分", "kind": "diff", "text": "-old\\n+new", "truncated": true}
          ]
        }
        """
        let detail = try ToolDetail.decode(from: Data(json.utf8))

        #expect(detail.name == "Bash")
        #expect(detail.target == "go test ./...")
        #expect(detail.status == "completed")
        #expect(detail.reason == nil)
        #expect(detail.blocks.count == 2)
        #expect(detail.blocks[0] == ToolBlock(
            title: "コマンド",
            kind: .text,
            text: "go test ./...",
            truncated: false
        ))
        #expect(detail.blocks[1].kind == .diff)
        #expect(detail.blocks[1].text == "-old\n+new")
        #expect(detail.blocks[1].truncated)
    }

    @Test("Y4 項目の型が違っても、その項目だけ既定値になる")
    func y4DefaultsMismatchedFields() throws {
        let json = """
        {"name": 42, "target": false, "status": ["completed"], "reason": 7,
         "blocks": [
           {"title": 1, "kind": 2, "text": "本文", "truncated": "yes"},
           {"title": "題", "kind": "future", "text": "知らない種類", "truncated": true},
           {"title": "落とす", "kind": "text", "text": 3},
           {"kind": "text"}
         ]}
        """
        let detail = try ToolDetail.decode(from: Data(json.utf8))

        #expect(detail.name == "")
        #expect(detail.target == "")
        #expect(detail.status == "")
        #expect(detail.reason == nil)
        // `text` が読めない要素は落とす（6.4）。
        #expect(detail.blocks.count == 2)
        #expect(detail.blocks[0] == ToolBlock(title: "", kind: .text, text: "本文", truncated: false))
        // 知らない `kind` は `text` として残る（Y4）。
        #expect(detail.blocks[1] == ToolBlock(title: "題", kind: .text, text: "知らない種類", truncated: true))

        // `blocks` が配列でなければ空になる（5.3）。
        let withoutBlocks = try ToolDetail.decode(from: Data(#"{"name":"Bash","blocks":"none"}"#.utf8))
        #expect(withoutBlocks.blocks.isEmpty)
    }

    @Test("Y4 全体が読めない応答は、読めない誤りになる")
    func y4RejectsUnreadableBody() {
        #expect(throws: BridgeError.decoding) {
            try ToolDetail.decode(from: Data("not json".utf8))
        }
        #expect(throws: BridgeError.decoding) {
            try ToolDetail.decode(from: Data(#"[]"#.utf8))
        }
    }

    @Test("Y4 blocks が空なら「出力なし」を出す状態になる")
    @MainActor
    func y4LoadsDetailWithoutBlocks() async throws {
        ToolDetailStubURLProtocol.reset([
            stub(body: #"{"name":"Bash","status":"completed","blocks":[]}"#),
        ])
        let model = makeModel()

        await model.load()

        guard case .loaded(let detail) = model.phase else {
            Issue.record("読めなかった")
            return
        }
        #expect(detail.name == "Bash")
        #expect(detail.blocks.isEmpty)
    }

    // MARK: - Y5（6.4）

    @Test("Y5 開いたら読み込み中になり、読めたら詳細になる")
    @MainActor
    func y5LoadsDetail() async throws {
        let json = #"{"name":"Bash","target":"go test ./...","status":"completed","blocks":[{"title":"出力","kind":"text","text":"ok","truncated":false}]}"#
        ToolDetailStubURLProtocol.reset([stub(body: json)])
        let model = makeModel()
        // 開いた時点は「読み込み中」。
        #expect(model.phase == .loading)

        await model.load()

        #expect(model.phase == .loaded(try ToolDetail.decode(from: Data(json.utf8))))
        let received = try #require(ToolDetailStubURLProtocol.received().first)
        #expect(received.request.httpMethod == "GET")
        #expect(received.request.url?.path == "/sessions/\(sessionID)/tools/\(partID)/2")
    }

    @Test("Y5 失敗したら、9.3 の文言を出す")
    @MainActor
    func y5ShowsFailureMessage() async throws {
        ToolDetailStubURLProtocol.reset([
            stub(status: 500, body: #"{"error":"internal","message":"ツールの詳細を読めませんでした"}"#),
        ])
        let model = makeModel()

        await model.load()

        #expect(model.phase == .failed("ツールの詳細を読めませんでした"))
    }

    @Test("Y5 読み直すのは「もう一度」だけで、押すと読み直す")
    @MainActor
    func y5RetriesOnlyWhenAsked() async throws {
        ToolDetailStubURLProtocol.reset([
            stub(status: 500, body: #"{"error":"internal","message":"失敗しました"}"#),
            stub(body: #"{"name":"Bash","status":"completed","blocks":[]}"#),
        ])
        let model = makeModel()
        await model.load()
        #expect(model.phase == .failed("失敗しました"))

        // 開いている間に、自動では読み直さない（6.4）。
        try await Task.sleep(for: .milliseconds(100))
        #expect(ToolDetailStubURLProtocol.received().count == 1)

        await model.retry()

        #expect(model.phase == .loaded(ToolDetail(name: "Bash", status: "completed")))
        #expect(ToolDetailStubURLProtocol.received().count == 2)
    }

    @Test("Y5 401 ならトークンを消し、ペアリングの画面に戻る合図を出す")
    @MainActor
    func y5RecoversFromUnauthorized() async throws {
        ToolDetailStubURLProtocol.reset([
            stub(
                status: 401,
                body: #"{"error":"unauthorized","message":"この端末はペアリングされていません"}"#
            ),
        ])
        let tokenStore = RecordingTokenStore(value: "device-token")
        await PairingNoticeGate.shared.acquire()
        defer { Task { await PairingNoticeGate.shared.release() } }
        let notices = PairingNoticeRecorder()
        defer { notices.stop() }
        let model = makeModel(token: "device-token", tokenStore: tokenStore)

        await model.load()

        #expect(tokenStore.deletes == 1)
        #expect(notices.messages == [PairingNotice.message])
        // 失敗の文言は出さない（11.4）。画面はペアリングの画面に戻る。
        if case .failed(let message) = model.phase {
            Issue.record("401 で失敗の文言を出した: \(message)")
        }
        #expect(model.phase == .loading)
    }

    // MARK: - Y6（6.5）

    @Test("Y6 toolDetail の URL は、id と part をパスの1区切りとしてエスケープする")
    func y6EscapesIDsAsPathSegments() async throws {
        ToolDetailStubURLProtocol.reset([stub(body: #"{"name":"Bash","status":"completed","blocks":[]}"#)])

        _ = try await makeClient().toolDetail(id: "a/b?c#d e", part: "t/1?x#y", index: 3)

        let received = try #require(ToolDetailStubURLProtocol.received().first)
        let url = try #require(received.request.url)
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(components.percentEncodedPath
            == "/sessions/a%2Fb%3Fc%23d%20e/tools/t%2F1%3Fx%23y/3")
        #expect(components.query == nil)
        #expect(components.fragment == nil)
        #expect(received.request.httpMethod == "GET")
    }

    @Test("Y6 toolDetail に Authorization が付く")
    func y6AddsAuthorization() async throws {
        ToolDetailStubURLProtocol.reset([stub(body: #"{"name":"Bash","status":"completed","blocks":[]}"#)])

        _ = try await makeClient(token: "detail-token")
            .toolDetail(id: sessionID, part: partID, index: 0)

        let received = try #require(ToolDetailStubURLProtocol.received().first)
        #expect(received.request.value(forHTTPHeaderField: "Authorization") == "Bearer detail-token")
    }

    @Test("Y6 2xx でなければ BridgeError になる")
    func y6ThrowsForNotOKResponse() async throws {
        ToolDetailStubURLProtocol.reset([
            stub(status: 404, body: #"{"error":"not_found","message":"ツールの詳細がありません"}"#),
        ])

        do {
            _ = try await makeClient().toolDetail(id: sessionID, part: partID, index: 0)
            Issue.record("エラーにならなかった")
        } catch let error as BridgeError {
            #expect(error == .bridge(status: 404, code: "not_found", message: "ツールの詳細がありません"))
        } catch {
            Issue.record("BridgeError でない: \(error)")
        }
    }

    // MARK: - 土台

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

/// 決めた応答を、決めた順に返す `URLProtocol`（15.1）。
final class ToolDetailStubURLProtocol: URLProtocol {
    /// スタブが返す応答。
    struct Stub {
        var status: Int = 200
        var headers: [String: String] = [:]
        var body: Data = Data()
    }

    /// 受け取ったリクエスト。
    struct Received {
        var request: URLRequest
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var stubs: [Stub] = []
    nonisolated(unsafe) private static var receivedRequests: [Received] = []

    /// 次の呼び出しから返す応答を、順に決める。控えたリクエストは捨てる。
    static func reset(_ stubs: [Stub]) {
        lock.lock()
        defer { lock.unlock() }
        Self.stubs = stubs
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
        Self.lock.lock()
        Self.receivedRequests.append(Received(request: request))
        let stub = Self.stubs.isEmpty ? Stub() : Self.stubs.removeFirst()
        Self.lock.unlock()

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
}
