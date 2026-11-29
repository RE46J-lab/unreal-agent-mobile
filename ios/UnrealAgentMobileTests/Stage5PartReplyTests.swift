//
//  Stage5PartReplyTests.swift
//  UnrealAgentMobileTests
//

import Foundation
import Testing
@testable import UnrealAgentMobile

/// 段階5の部品と応答（仕様書 8.1、10.2、10.3、13.3 の G4、G5）。
///
/// G4 は JSON の本文だけを読む。G5 は `URLProtocol` を差し替えた `URLSession` で確かめる。
/// スタブの応答は順に1つずつ決めるので、直列に流す。
@Suite("Stage5PartReplyTests", .serialized)
struct Stage5PartReplyTests {
    private let baseURL = URL(string: "http://bridge.test")!
    private let sessionID = "r-0123456789abcdef.default"

    private static let stubSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Stage5StubURLProtocol.self]
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        return URLSession(configuration: configuration)
    }()

    /// スタブの `URLSession` を使うチャット画面。ストリームはつながない。
    @MainActor
    private func stage5MakeSession() -> ChatSession {
        ChatSession(
            client: BridgeClient(baseURL: baseURL, session: Self.stubSession),
            id: sessionID,
            name: "テスト",
            reconnectDelay: .seconds(60)
        )
    }

    // MARK: - G4 ピッカーの detail（10.2）

    @Test("G4 ピッカーの detail が読め、改行はそのまま残り、省かれたら nil になる")
    func g4PickerDetail() throws {
        // 改行を含む本文を、デコードで加工せずに読む（10.2）。
        let detail = "・PC 上で、承認なしにコマンドやファイル変更が実行されます。\n"
            + "・この設定は、このセッションだけのものではありません。\n\n"
            + "・切り替えた時点の承認待ちは、すべて拒否されます。\n"
        let withDetail = try CommandReply.decode(from: Data(
            #"{"kind":"picker","picker":"p-full","title":"Full Access にしますか？","hint":"戻れます","detail":"・PC 上で、承認なしにコマンドやファイル変更が実行されます。\n・この設定は、このセッションだけのものではありません。\n\n・切り替えた時点の承認待ちは、すべて拒否されます。\n","options":["Full Access にする","やめる"],"selection":1,"back":true}"#.utf8
        ))
        guard case .picker(let picked) = withDetail else {
            Issue.record("ピッカーとして読めなかった: \(withDetail)")
            return
        }
        #expect(picked.detail == detail)
        // 行末の改行も落とさない（10.2）。
        #expect(picked.detail?.hasSuffix("\n") == true)
        // ほかの項目は、これまでどおり読める（4.5、6.2）。
        #expect(picked.picker == "p-full")
        #expect(picked.title == "Full Access にしますか？")
        #expect(picked.hint == "戻れます")
        #expect(picked.options == ["Full Access にする", "やめる"])
        #expect(picked.selection == 1)
        #expect(picked.back == true)

        // 省かれたら nil。画面には出さない（10.2）。
        let withoutDetail = try CommandReply.decode(from: Data(
            #"{"kind":"picker","picker":"p-permission","title":"権限 · Ask · 書き込みと実行の前に確認","hint":"権限を選んでください","options":["Read Only · 読むだけ","Ask · 書き込みと実行の前に確認","Full Access · 確認なし。OS の隔離ではありません"],"selection":1,"back":false}"#.utf8
        ))
        guard case .picker(let plain) = withoutDetail else {
            Issue.record("ピッカーとして読めなかった: \(withoutDetail)")
            return
        }
        #expect(plain.detail == nil)
        #expect(plain.hint == "権限を選んでください")
        #expect(plain.options.count == 3)
        #expect(plain.selection == 1)
    }

    // MARK: - G5 done（10.3、11章）

    @Test("G5 done の応答で、ピッカーが閉じ、通知が出ない")
    @MainActor
    func g5DoneClosesThePicker() async throws {
        // `kind` が `done` なら、中身を持たない `.done` として読む（10.3、11章）。
        #expect(try CommandReply.decode(from: Data(#"{"kind":"done"}"#.utf8)) == .done)

        Stage5StubURLProtocol.reset([
            stage5JSONStub(stage5PermissionPickerJSON()),
            stage5JSONStub(#"{"kind":"done"}"#),
        ])
        let session = stage5MakeSession()
        defer { session.close() }

        // ピッカーを開く。
        session.inputText = "/permissions"
        await session.send()
        #expect(session.picker?.picker == "p-permission")
        #expect(session.notice == nil)

        // 開いたまま、選択肢を選ぶ。応答は `done`。
        await session.select(option: 1)

        // ピッカーが閉じ、通知は出さない（10.3）。
        #expect(session.picker == nil)
        #expect(session.notice == nil)
        #expect(session.isPicking == false)

        // 選んだ位置は、ピッカーの ID と一緒に送る（12.3）。
        let received = Stage5StubURLProtocol.received()
        #expect(received.count == 2)
        #expect(received.map(\.request.url?.path) == [
            "/sessions/\(sessionID)/input",
            "/sessions/\(sessionID)/pick",
        ])
        let choice = try JSONDecoder().decode(Stage5PickBody.self, from: received[1].body)
        #expect(choice.picker == "p-permission")
        #expect(choice.choice == 1)
        #expect(choice.back == nil)
    }

    // MARK: - 土台

    /// 6.1 のピッカーの応答。`detail` はない。
    private func stage5PermissionPickerJSON() -> String {
        #"{"kind":"picker","picker":"p-permission","title":"権限 · Ask · 書き込みと実行の前に確認","hint":"権限を選んでください","options":["Read Only · 読むだけ","Ask · 書き込みと実行の前に確認","Full Access · 確認なし。OS の隔離ではありません"],"selection":1,"back":false}"#
    }

    private func stage5JSONStub(_ json: String) -> Stage5StubURLProtocol.Stub {
        Stage5StubURLProtocol.Stub(body: Data(json.utf8))
    }
}

/// `POST /sessions/{id}/pick` の本文（12.3）。
private struct Stage5PickBody: Decodable {
    var picker: String
    var choice: Int?
    var back: Bool?
}

/// 決めた応答を、決めた順に返す `URLProtocol`。
final class Stage5StubURLProtocol: URLProtocol {
    /// スタブが返す応答。
    struct Stub {
        var status: Int = 200
        var body: Data
    }

    /// 受け取ったリクエストと、その本文。
    struct Received {
        var request: URLRequest
        var body: Data
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var stubs: [Stub] = []
    nonisolated(unsafe) private static var receivedRequests: [Received] = []

    /// 次の呼び出しに返す応答を決める。控えたリクエストは捨てる。
    static func reset(_ stubs: [Stub] = []) {
        lock.lock()
        Self.stubs = stubs
        receivedRequests = []
        lock.unlock()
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
        let stub = Self.stubs.isEmpty
            ? Stub(
                status: 500,
                body: Data(#"{"error":"unexpected","message":"決めていない要求です"}"#.utf8)
            )
            : Self.stubs.removeFirst()
        Self.lock.unlock()

        guard let url = request.url,
              let response = HTTPURLResponse(
                  url: url,
                  statusCode: stub.status,
                  httpVersion: "HTTP/1.1",
                  headerFields: ["Content-Type": "application/json"]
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
