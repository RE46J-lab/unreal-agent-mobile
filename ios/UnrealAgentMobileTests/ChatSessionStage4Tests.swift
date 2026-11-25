//
//  ChatSessionStage4Tests.swift
//  UnrealAgentMobileTests
//

import Foundation
import Testing
import UIKit
@testable import UnrealAgentMobile

/// チャット画面の送信と、応答の部品（仕様書 11章、12章、14.3 の R2〜R9）。
///
/// 通信は `URLProtocol` を差し替えた `URLSession` で確かめる。ブリッジも Host も使わない。
/// スタブの応答は順に1つずつ決めるので、直列に流す。
@Suite("ChatSessionStage4Tests", .serialized)
struct ChatSessionStage4Tests {
    private let baseURL = URL(string: "http://bridge.test")!
    private let sessionID = "r-0123456789abcdef.default"

    private static let stubSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Stage4StubURLProtocol.self]
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        return URLSession(configuration: configuration)
    }()

    @MainActor
    private func makeSession(noticeLifetime: TimeInterval = 8) -> ChatSession {
        ChatSession(
            client: BridgeClient(baseURL: baseURL, session: Self.stubSession),
            id: sessionID,
            name: "テスト",
            reconnectDelay: .seconds(60),
            noticeLifetime: noticeLifetime
        )
    }

    // MARK: - 送信（11.2、R2）

    @Test("R2 送信は毎回新しい ID を作り、入力欄の文と一緒に送る")
    @MainActor
    func r2SendUsesAFreshIDForEachLine() async throws {
        Stage4StubURLProtocol.reset([sentStub(), sentStub()])
        let session = makeSession()
        defer { session.close() }

        session.inputText = "こんにちは"
        await session.send()
        // 応答が届いたら入力欄を空にする（11.2）。
        #expect(session.inputText == "")
        #expect(session.sendState == .idle)

        session.inputText = "おはよう"
        await session.send()

        let received = Stage4StubURLProtocol.received()
        #expect(received.count == 2)
        #expect(received.compactMap(\.request.httpMethod) == ["POST", "POST"])
        #expect(received.map(\.request.url?.path) == [
            "/sessions/\(sessionID)/input",
            "/sessions/\(sessionID)/input",
        ])
        let bodies = try received.map(inputBody)
        #expect(bodies.map(\.text) == ["こんにちは", "おはよう"])
        #expect(bodies[0].id != bodies[1].id)
        #expect(UUID(uuidString: bodies[0].id) != nil)
        #expect(UUID(uuidString: bodies[1].id) != nil)
        // `sent` は何も出さない（11.2）。
        #expect(session.notice == nil)
        #expect(session.sheet == nil)
        #expect(session.share == nil)
        #expect(session.picker == nil)
    }

    @Test("11.2 応答を待つ間は送信中で、その間はもう送らない")
    @MainActor
    func sendWaitsInSendingState() async throws {
        Stage4StubURLProtocol.reset([heldStub(sentJSON)])
        let session = makeSession()
        defer { session.close() }

        session.inputText = "こんにちは"
        let sending = Task { await session.send() }
        let started = await waitUntil {
            session.sendState == .sending && Stage4StubURLProtocol.received().count == 1
        }
        #expect(started, "送信中にならなかった")

        // 送信中は、送信ボタンを押せない（11.2）。
        session.inputText = "もう一通"
        await session.send()
        #expect(Stage4StubURLProtocol.received().count == 1)

        Stage4StubURLProtocol.release()
        await sending.value
        #expect(session.sendState == .idle)
        #expect(Stage4StubURLProtocol.received().count == 1)
    }

    @Test("11.2 空、または空白だけの文は送らない")
    @MainActor
    func emptyInputIsNotSent() async throws {
        Stage4StubURLProtocol.reset([sentStub()])
        let session = makeSession()
        defer { session.close() }

        await session.send()
        session.inputText = "   \n"
        await session.send()

        #expect(Stage4StubURLProtocol.received().isEmpty)
        #expect(session.sendState == .idle)
    }

    // MARK: - 届かなかったとき（11.4、R3）

    @Test("R3 応答が届かないと文を残して失敗にし、もう一度送ると同じ ID と文で送る")
    @MainActor
    func r3RetryUsesTheSameIDAndText() async throws {
        Stage4StubURLProtocol.reset([failureStub(.cannotConnectToHost), sentStub()])
        let session = makeSession()
        defer { session.close() }

        session.inputText = "送れない文"
        await session.send()

        guard case .failed(let pending) = session.sendState else {
            Issue.record("送信の失敗にならなかった: \(session.sendState)")
            return
        }
        #expect(pending.text == "送れない文")
        #expect(UUID(uuidString: pending.id) != nil)
        // 入力欄の文は残す（11.4）。
        #expect(session.inputText == "送れない文")

        await session.sendAgain()
        #expect(session.sendState == .idle)
        #expect(session.inputText == "")

        let received = Stage4StubURLProtocol.received()
        #expect(received.count == 2)
        let bodies = try received.map(inputBody)
        #expect(bodies[0].id == pending.id)
        #expect(bodies[1].id == pending.id)
        #expect(bodies[0].text == "送れない文")
        #expect(bodies[1].text == "送れない文")
    }

    @Test("11.4 文を書き換えて送ると、新しい ID になる")
    @MainActor
    func rewrittenTextUsesANewID() async throws {
        Stage4StubURLProtocol.reset([failureStub(.timedOut), sentStub()])
        let session = makeSession()
        defer { session.close() }

        session.inputText = "もとの文"
        await session.send()
        session.inputText = "書き換えた文"
        await session.send()

        let bodies = try Stage4StubURLProtocol.received().map(inputBody)
        #expect(bodies.count == 2)
        #expect(bodies[0].id != bodies[1].id)
        #expect(bodies[1].text == "書き換えた文")
    }

    // MARK: - コマンドの一覧（11.3、R4）

    @Test("R4 送信を待っている間もコマンドの一覧を読め、選んだコマンドを送れる")
    @MainActor
    func r4CommandsWorkWhileSending() async throws {
        Stage4StubURLProtocol.reset([
            heldStub(sentJSON),
            jsonStub(#"{"commands":[{"name":"/model","description":"モデルを選ぶ"}]}"#),
            sentStub(),
        ])
        let session = makeSession()
        defer { session.close() }

        session.inputText = "こんにちは"
        let sending = Task { await session.send() }
        let started = await waitUntil {
            session.sendState == .sending && Stage4StubURLProtocol.received().count == 1
        }
        #expect(started, "送信中にならなかった")

        // 送信を待っている間も、一覧を開ける（11.3）。
        await session.loadCommands()
        #expect(session.isLoadingCommands == false)
        #expect(session.commands == [CommandEntry(name: "/model", description: "モデルを選ぶ")])

        // 選んだコマンドは、その名前を行として送る（11.3）。入力欄の文は変えない。
        await session.send(line: "/model")
        #expect(session.inputText == "")

        let received = Stage4StubURLProtocol.received()
        #expect(received.count == 3)
        #expect(received[1].request.httpMethod == "GET")
        #expect(received[1].request.url?.path == "/commands")
        let line = try inputBody(received[2])
        #expect(line.text == "/model")
        #expect(UUID(uuidString: line.id) != nil)
        #expect(line.id != (try inputBody(received[0])).id)

        Stage4StubURLProtocol.release()
        await sending.value
        #expect(session.sendState == .idle)
    }

    @Test("11.3 コマンドの一覧が読めないときは、読めていた一覧を残す")
    @MainActor
    func commandsSurviveAFailedRead() async throws {
        Stage4StubURLProtocol.reset([
            jsonStub(#"{"commands":[{"name":"/stop","description":"止める"}]}"#),
        ])
        let session = makeSession()
        defer { session.close() }

        await session.loadCommands()
        #expect(session.commands == [CommandEntry(name: "/stop", description: "止める")])

        Stage4StubURLProtocol.reset([failureStub(.cannotConnectToHost)])
        await session.loadCommands()
        #expect(session.commands == [CommandEntry(name: "/stop", description: "止める")])
        #expect(session.isLoadingCommands == false)
    }

    // MARK: - ピッカー（12.3、R5、R6）

    @Test("R5 ピッカーの選択は ID と位置を送り、戻るは back を送る")
    @MainActor
    func r5PickerSendsTheChoiceAndBack() async throws {
        Stage4StubURLProtocol.reset([
            pickerStub(picker: "p1", options: ["モデル A", "モデル B"], back: true),
            sentStub(),
            pickerStub(picker: "p2", options: ["モデル C"], back: true),
            sentStub(),
        ])
        let session = makeSession()
        defer { session.close() }

        session.inputText = "/model"
        await session.send()
        #expect(session.picker == PickerReply(
            picker: "p1",
            title: "モデル",
            options: ["モデル A", "モデル B"],
            selection: 0,
            back: true
        ))

        await session.select(option: 1)
        // `sent` なら画面を閉じる（12.3）。
        #expect(session.picker == nil)
        #expect(session.isPicking == false)

        session.inputText = "/model"
        await session.send()
        #expect(session.picker?.picker == "p2")

        await session.pickBack()
        #expect(session.picker == nil)

        let received = Stage4StubURLProtocol.received()
        #expect(received.count == 4)
        #expect(received.map(\.request.url?.path) == [
            "/sessions/\(sessionID)/input",
            "/sessions/\(sessionID)/pick",
            "/sessions/\(sessionID)/input",
            "/sessions/\(sessionID)/pick",
        ])
        let choice = try pickBody(received[1])
        #expect(choice.picker == "p1")
        #expect(choice.choice == 1)
        #expect(choice.back == nil)
        let back = try pickBody(received[3])
        #expect(back.picker == "p2")
        #expect(back.choice == nil)
        #expect(back.back == true)
    }

    @Test("12.3 pick の応答がピッカーなら中身を置き換え、待つ間は isPicking で押せない")
    @MainActor
    func pickReplyReplacesThePicker() async throws {
        Stage4StubURLProtocol.reset([
            pickerStub(picker: "p1", options: ["接続先"], back: false),
            heldStub(pickerJSON(picker: "p2", options: ["モデル A", "モデル B"], back: false)),
        ])
        let session = makeSession()
        defer { session.close() }

        session.inputText = "/model"
        await session.send()
        #expect(session.picker?.picker == "p1")

        let picking = Task { await session.select(option: 0) }
        let started = await waitUntil {
            session.isPicking && Stage4StubURLProtocol.received().count == 2
        }
        #expect(started, "isPicking にならなかった")

        // 送信中は、ほかの選択肢を押せない（12.3）。
        await session.select(option: 1)
        #expect(Stage4StubURLProtocol.received().count == 2)

        Stage4StubURLProtocol.release()
        await picking.value
        #expect(session.isPicking == false)
        // 同じ画面の中身を置き換える（12.3）。
        #expect(session.picker == PickerReply(
            picker: "p2",
            title: "モデル",
            options: ["モデル A", "モデル B"],
            selection: 0,
            back: false
        ))
    }

    @Test("12.3 ピッカーを閉じても、ブリッジには何も送らない")
    @MainActor
    func dismissPickerSendsNothing() async throws {
        Stage4StubURLProtocol.reset([pickerStub(picker: "p1", options: ["モデル A"], back: false)])
        let session = makeSession()
        defer { session.close() }

        session.inputText = "/model"
        await session.send()
        #expect(session.picker != nil)

        session.dismissPicker()
        #expect(session.picker == nil)
        #expect(Stage4StubURLProtocol.received().count == 1)
    }

    @Test("R6 409 picker_changed でピッカーを閉じ、警告を出す")
    @MainActor
    func r6PickerChangedClosesThePicker() async throws {
        Stage4StubURLProtocol.reset([
            pickerStub(picker: "p1", options: ["モデル A"], back: false),
            errorStub(
                status: 409,
                error: "picker_changed",
                message: "選択肢が変わりました。コマンドを開き直してください"
            ),
        ])
        let session = makeSession()
        defer { session.close() }

        session.inputText = "/model"
        await session.send()
        #expect(session.picker != nil)

        await session.select(option: 0)
        #expect(session.picker == nil)
        #expect(session.isPicking == false)
        #expect(session.notice == ChatSession.Notice(
            level: .warning,
            text: "選択肢が変わりました。コマンドを開き直してください"
        ))
    }

    // MARK: - 通知（12.1、R7）

    @Test("R7 info の通知は時間で消える")
    @MainActor
    func r7InfoNoticeGoesAwayWithTime() async throws {
        Stage4StubURLProtocol.reset([noticeStub(level: "info", text: "コピーしました")])
        // 待ち時間を短くして、時間で消えることを確かめる。
        let session = makeSession(noticeLifetime: 0.2)
        defer { session.close() }

        session.inputText = "こんにちは"
        await session.send()
        #expect(session.notice?.level == .info)
        #expect(session.notice?.text == "コピーしました")
        #expect(session.notice?.deadline != nil)

        let gone = await waitUntil { session.notice == nil }
        #expect(gone, "info の通知が時間で消えなかった")
    }

    @Test("12.1 info の deadline は、出してから8秒後になる")
    @MainActor
    func infoDeadlineIsEightSeconds() async throws {
        Stage4StubURLProtocol.reset([noticeStub(level: "info", text: "コピーしました")])
        let session = makeSession()
        defer { session.close() }

        let before = Date()
        session.inputText = "こんにちは"
        await session.send()

        let deadline = try #require(session.notice?.deadline)
        #expect(deadline.timeIntervalSince(before) >= 7.5)
        #expect(deadline.timeIntervalSince(before) <= 8.5)
    }

    @Test("R7 warning と error は時間では消えず、閉じるまで残る")
    @MainActor
    func r7WarningAndErrorStay() async throws {
        Stage4StubURLProtocol.reset([
            noticeStub(level: "warning", text: "つながりません"),
            noticeStub(level: "error", text: "送れませんでした"),
        ])
        // info の待ち時間を短くしても、warning と error は消えない。
        let session = makeSession(noticeLifetime: 0.05)
        defer { session.close() }

        session.inputText = "こんにちは"
        await session.send()
        #expect(session.notice?.level == .warning)
        #expect(session.notice?.text == "つながりません")
        #expect(session.notice?.deadline == nil)
        try await Task.sleep(for: .milliseconds(200))
        #expect(session.notice?.level == .warning)
        #expect(session.notice?.text == "つながりません")

        session.inputText = "もう一度"
        await session.send()
        #expect(session.notice?.level == .error)
        try await Task.sleep(for: .milliseconds(200))
        #expect(session.notice?.level == .error)
        #expect(session.notice?.text == "送れませんでした")

        session.dismissNotice()
        #expect(session.notice == nil)
    }

    @Test("R7 retry の通知から、/retry を行として送る")
    @MainActor
    func r7RetrySendsTheRetryLine() async throws {
        Stage4StubURLProtocol.reset([
            noticeStub(level: "warning", text: "送れたか分かりません", retry: true),
            sentStub(),
        ])
        let session = makeSession()
        defer { session.close() }

        session.inputText = "こんにちは"
        await session.send()
        #expect(session.notice?.retry == true)
        let first = try inputBody(try #require(Stage4StubURLProtocol.received().first))

        // 「/retry で送り直す」を押した（12.1）。
        session.inputText = "下書き"
        await session.send(line: "/retry")

        let received = Stage4StubURLProtocol.received()
        #expect(received.count == 2)
        let retry = try inputBody(received[1])
        #expect(retry.text == "/retry")
        #expect(retry.id != first.id)
        #expect(UUID(uuidString: retry.id) != nil)
        // 入力欄の文は変えない（11.3）。
        #expect(session.inputText == "下書き")
        // 次の操作で、前の通知は消える（12.1）。
        #expect(session.notice == nil)
    }

    // MARK: - シートと共有（12.2、12.4）

    @Test("12.2 sheet を保持し、閉じてもブリッジには何も送らない")
    @MainActor
    func sheetIsHeldAndDismissed() async throws {
        Stage4StubURLProtocol.reset([
            jsonStub(#"{"kind":"sheet","title":"ヘルプ","text":"コマンドの一覧です"}"#),
        ])
        let session = makeSession()
        defer { session.close() }

        session.inputText = "/help"
        await session.send()
        #expect(session.sheet == SheetReply(title: "ヘルプ", text: "コマンドの一覧です"))

        session.dismissSheet()
        #expect(session.sheet == nil)
        #expect(Stage4StubURLProtocol.received().count == 1)
    }

    @Test("12.4 share を保持し、閉じてもブリッジには何も送らない")
    @MainActor
    func shareIsHeldAndDismissed() async throws {
        Stage4StubURLProtocol.reset([
            jsonStub(#"{"kind":"share","title":"会話","text":"共有する本文"}"#),
        ])
        let session = makeSession()
        defer { session.close() }

        session.inputText = "/export"
        await session.send()
        #expect(session.share == ShareReply(title: "会話", text: "共有する本文"))

        session.dismissShare()
        #expect(session.share == nil)
        #expect(Stage4StubURLProtocol.received().count == 1)
    }

    // MARK: - 長押し（12.6、R8）

    @Test("R8 長押しのメニューは you と agent の message にだけ出す")
    @MainActor
    func r8CanExportOnlyMessagesOfYouAndAgent() async throws {
        let session = makeSession()
        defer { session.close() }

        #expect(session.canExport(Part(
            id: "m1.0",
            kind: .message,
            payload: .message(MessagePart(role: "you", text: "こんにちは"))
        )))
        #expect(session.canExport(Part(
            id: "m2.0",
            kind: .message,
            payload: .message(MessagePart(role: "agent", text: "はい"))
        )))
        for role in ["peer", "host", "error"] {
            #expect(!session.canExport(Part(
                id: "m3.0",
                kind: .message,
                payload: .message(MessagePart(role: role, text: "…"))
            )))
        }
        #expect(!session.canExport(Part(id: "t1.0", kind: .tools, payload: .tools(ToolsPart(calls: [])))))
        #expect(!session.canExport(Part(id: "status", kind: .status, payload: .status(StatusPart()))))
    }

    @Test("R8 長押しのコピーと共有は、部品の ID で export を読む")
    @MainActor
    func r8LongPressReadsTheExport() async throws {
        Stage4StubURLProtocol.reset([
            jsonStub(#"{"text":"長押しの本文"}"#),
            jsonStub(#"{"text":"共有する本文"}"#),
        ])
        UIPasteboard.general.string = "もとの内容"
        let session = makeSession()
        defer { session.close() }

        await session.copyPart("m1.0")

        let copied = Stage4StubURLProtocol.received()
        #expect(copied.count == 1)
        #expect(copied[0].request.httpMethod == "GET")
        #expect(copied[0].request.url?.path == "/sessions/\(sessionID)/export")
        let url = try #require(copied[0].request.url)
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(components.queryItems == [URLQueryItem(name: "part", value: "m1.0")])
        #expect(UIPasteboard.general.string == "長押しの本文")
        #expect(session.notice?.level == .info)
        #expect(session.notice?.text == "クリップボードに 6 文字コピーしました")

        await session.sharePart("m2.0")

        let shared = Stage4StubURLProtocol.received()
        #expect(shared.count == 2)
        #expect(shared[1].request.httpMethod == "GET")
        #expect(shared[1].request.url?.path == "/sessions/\(sessionID)/export")
        #expect(session.share?.text == "共有する本文")
    }

    @Test("12.6 409 not_exportable なら、ブリッジの文言を警告で出す")
    @MainActor
    func notExportableShowsAWarning() async throws {
        Stage4StubURLProtocol.reset([
            errorStub(
                status: 409,
                error: "not_exportable",
                message: "この発言は共有もコピーもできません"
            ),
        ])
        UIPasteboard.general.string = "もとの内容"
        let session = makeSession()
        defer { session.close() }

        await session.copyPart("s1.0")

        #expect(session.notice == ChatSession.Notice(level: .warning, text: "この発言は共有もコピーもできません"))
        // 読めなかったので、クリップボードは変えない（12.6）。
        #expect(UIPasteboard.general.string == "もとの内容")
    }

    // MARK: - コピー（12.5、R9）

    @Test("R9 clipboard の応答で、本文をクリップボードに入れる")
    @MainActor
    func r9ClipboardReplyCopiesTheText() async throws {
        Stage4StubURLProtocol.reset([jsonStub(#"{"kind":"clipboard","text":"コピーする本文"}"#)])
        UIPasteboard.general.string = "もとの内容"
        let session = makeSession()
        defer { session.close() }

        session.inputText = "/copy"
        await session.send()

        #expect(UIPasteboard.general.string == "コピーする本文")
        #expect(session.notice?.level == .info)
        #expect(session.notice?.text == "クリップボードに 7 文字コピーしました")
        #expect(session.notice?.deadline != nil)
    }

    // MARK: - 土台

    private var sentJSON: String {
        #"{"kind":"sent"}"#
    }

    private func sentStub() -> Stage4StubURLProtocol.Stub {
        jsonStub(sentJSON)
    }

    private func jsonStub(_ json: String) -> Stage4StubURLProtocol.Stub {
        Stage4StubURLProtocol.Stub(body: Data(json.utf8))
    }

    /// 応答を `release()` まで返さないスタブ。送信を待たせたまま、ほかの操作を確かめる。
    private func heldStub(_ json: String) -> Stage4StubURLProtocol.Stub {
        Stage4StubURLProtocol.Stub(body: Data(json.utf8), holds: true)
    }

    private func errorStub(status: Int, error: String, message: String) -> Stage4StubURLProtocol.Stub {
        Stage4StubURLProtocol.Stub(
            status: status,
            body: Data(#"{"error":"\#(error)","message":"\#(message)"}"#.utf8)
        )
    }

    private func failureStub(_ code: URLError.Code) -> Stage4StubURLProtocol.Stub {
        Stage4StubURLProtocol.Stub(failure: code)
    }

    private func noticeStub(level: String, text: String, retry: Bool = false) -> Stage4StubURLProtocol.Stub {
        jsonStub(#"{"kind":"notice","level":"\#(level)","text":"\#(text)","retry":\#(retry)}"#)
    }

    private func pickerStub(picker: String, options: [String], back: Bool) -> Stage4StubURLProtocol.Stub {
        jsonStub(pickerJSON(picker: picker, options: options, back: back))
    }

    private func pickerJSON(picker: String, options: [String], back: Bool) -> String {
        let list = options.map { #""\#($0)""# }.joined(separator: ",")
        return #"{"kind":"picker","picker":"\#(picker)","title":"モデル","options":[\#(list)],"selection":0,"back":\#(back)}"#
    }

    private func inputBody(_ received: Stage4StubURLProtocol.Received) throws -> InputBody {
        try JSONDecoder().decode(InputBody.self, from: received.body)
    }

    private func pickBody(_ received: Stage4StubURLProtocol.Received) throws -> PickBody {
        try JSONDecoder().decode(PickBody.self, from: received.body)
    }

    /// 条件が満たされるまで、最大数秒ポーリングする。時間に頼りすぎない。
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
}

/// `POST /sessions/{id}/input` の本文（11.1）。
private struct InputBody: Decodable {
    var id: String
    var text: String
}

/// `POST /sessions/{id}/pick` の本文（12.3）。
private struct PickBody: Decodable {
    var picker: String
    var choice: Int?
    var back: Bool?
}

/// 決めた応答を、決めた順に返す `URLProtocol`。
///
/// `holds` の応答は `release()` まで返さない。送信を待たせたまま、ほかの操作を確かめられる。
final class Stage4StubURLProtocol: URLProtocol {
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
        var urlProtocol: Stage4StubURLProtocol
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
