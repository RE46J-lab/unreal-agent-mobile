//
//  PartStoreTests.swift
//  UnrealAgentMobileTests
//

import Foundation
import Testing
@testable import UnrealAgentMobile

/// 部品の JSON（段階2の仕様書の 8章）を、テストから作る。
private func messageJSON(id: String, text: String, role: String = "you") -> String {
    #"{"id":"\#(id)","kind":"message","role":"\#(role)","text":"\#(text)"}"#
}

private func toolsJSON(id: String) -> String {
    #"{"id":"\#(id)","kind":"tools","calls":[{"name":"Bash","target":"go test","status":"completed"}]}"#
}

private func statusJSON(connected: Bool) -> String {
    #"{"id":"status","kind":"status","connected":\#(connected),"running":true}"#
}

private func approvalJSON(id: String, operation: String) -> String {
    #"{"id":"\#(id)","kind":"approval","operation":"\#(operation)","tool":"Bash","scope":"go test"}"#
}

private func draftJSON(text: String) -> String {
    #"{"id":"draft","kind":"draft","text":"\#(text)"}"#
}

/// イベント1つ（段階2の仕様書の 9.2）。
private func event(_ name: String, _ json: String, id: String? = nil) -> SSEEvent {
    SSEEvent(event: name, data: Data(json.utf8), id: id)
}

/// UTC の時刻。`at` の期待を作る（段階2の仕様書の 8.3）。
private func utcDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int, _ second: Int) -> Date? {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
    return calendar.date(
        from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
    )
}

/// 5つの種類をひととおり持つ `PartStore`。`reset` のテストの土台（A3、A4、A6）。
private func loadedStore() -> PartStore {
    var store = PartStore()
    _ = store.apply(event("add", messageJSON(id: "m2.0", text: "こんにちは", role: "agent")))
    _ = store.apply(event("add", toolsJSON(id: "t2.1")))
    _ = store.apply(event("add", statusJSON(connected: true)))
    _ = store.apply(event("add", approvalJSON(id: "a.op1", operation: "op1")))
    _ = store.apply(event("add", draftJSON(text: "途中")))
    return store
}

@Suite("PartStoreTests")
struct PartStoreTests {

    /// A1: 5つの種類が、段階2の仕様書の8章の項目どおりに読める。
    /// 省かれた項目があっても読み、知らない項目は無視し、型の違う項目では部品を落とさない。
    @Test func a1_readsTheFiveKinds() throws {
        // message（8.3）。すべての項目と、知らない項目。
        let message = try Part.decode(from: Data(
            #"""
            {"id":"m12.0","kind":"message","role":"agent","text":"こんにちは","at":"2026-11-16T03:21:45Z",
             "clipped":true,"unsafeLinks":true,"code":"E_BUSY","peerId":"p1","peerKind":"host",
             "seq":12,"detail":{"a":[1,2]}}
            """#.utf8
        ))
        #expect(message.id == "m12.0")
        #expect(message.kind == .message)
        #expect(message.fallback == nil)
        #expect(message.payload == .message(MessagePart(
            role: "agent",
            text: "こんにちは",
            at: utcDate(2026, 11, 16, 3, 21, 45),
            clipped: true,
            unsafeLinks: true,
            code: "E_BUSY",
            peerId: "p1",
            peerKind: "host"
        )))

        // 省かれた項目、型の違う項目。部品は落とさない。
        let sparse = try Part.decode(from: Data(
            #"{"id":"m12.1","kind":"message","role":"you","text":"hi","at":"今日","clipped":"yes","code":7}"#.utf8
        ))
        #expect(sparse.payload == .message(MessagePart(role: "you", text: "hi")))

        // 秒の端数が付いた `at` も読む。
        let fractional = try Part.decode(from: Data(
            #"{"id":"m12.2","kind":"message","role":"you","text":"hi","at":"2026-11-16T03:21:45.250Z"}"#.utf8
        ))
        guard case .message(let fractionalMessage) = fractional.payload else {
            Issue.record("message として読めない")
            return
        }
        #expect(fractionalMessage.at != nil)

        // tools（8.4）。
        let tools = try Part.decode(from: Data(
            #"""
            {"id":"t12.0","kind":"tools","calls":[{"name":"Bash","target":"go test","status":"completed"},
             {"name":"Read","target":"a.swift","status":"ready","output":"x"}]}
            """#.utf8
        ))
        #expect(tools.kind == .tools)
        #expect(tools.payload == .tools(ToolsPart(calls: [
            ToolCall(name: "Bash", target: "go test", status: "completed"),
            ToolCall(name: "Read", target: "a.swift", status: "ready"),
        ])))

        // status（8.5）。`model` はオブジェクト。
        let status = try Part.decode(from: Data(
            #"""
            {"id":"status","kind":"status","connected":true,"running":false,"busy":true,
             "failure":"止まった","model":{"provider":"anthropic","model":"claude-sonnet-4","name":"Sonnet","effort":"high"},
             "permissionMode":"ask","olderHistory":true}
            """#.utf8
        ))
        #expect(status.payload == .status(StatusPart(
            connected: true,
            running: false,
            busy: true,
            failure: "止まった",
            model: ModelInfo(
                provider: "anthropic",
                model: "claude-sonnet-4",
                name: "Sonnet",
                effort: "high"
            ),
            permissionMode: "ask",
            olderHistory: true
        )))

        // 省かれた status。`model` がオブジェクトでなければ持たない。
        let sparseStatus = try Part.decode(from: Data(#"{"id":"status","kind":"status","model":"x"}"#.utf8))
        #expect(sparseStatus.payload == .status(StatusPart()))

        // status は、いまの状態の部品。
        #expect(status.isHistory == false)

        // approval（8.6）。`deadline` は文字列。
        let approval = try Part.decode(from: Data(
            #"{"id":"a.op1","kind":"approval","operation":"op1","tool":"Bash","scope":"go test","deadline":"2026-11-16T04:00:00Z"}"#.utf8
        ))
        #expect(approval.payload == .approval(ApprovalPart(
            operation: "op1",
            tool: "Bash",
            scope: "go test",
            deadline: "2026-11-16T04:00:00Z"
        )))

        // draft（8.7）。
        let draft = try Part.decode(from: Data(#"{"id":"draft","kind":"draft","text":"途中まで"}"#.utf8))
        #expect(draft.payload == .draft(DraftPart(text: "途中まで")))
        #expect(draft.isHistory == false)

        // 部品として読めないものは、Error にする。
        #expect(throws: PartDecodingError.invalidJSON) {
            _ = try Part.decode(from: Data(#"{"id":"m1.0","kind":"#.utf8))
        }
        #expect(throws: PartDecodingError.invalidPart) {
            _ = try Part.decode(from: Data(#"{"kind":"message","text":"hi"}"#.utf8))
        }
        #expect(throws: PartDecodingError.invalidPart) {
            _ = try Part.decode(from: Data(#"{"id":"m1.0","text":"hi"}"#.utf8))
        }
        #expect(throws: PartDecodingError.invalidPart) {
            _ = try Part.decode(from: Data(#"["m1.0"]"#.utf8))
        }
    }

    /// A2: 知らない種類は、`fallback` があれば残す。なければ持たない。
    @Test func a2_unknownKindKeepsOnlyTheFallback() throws {
        let withFallback = try Part.decode(from: Data(
            #"{"id":"x.1","kind":"widget","fallback":"ウィジェット","text":"使わない"}"#.utf8
        ))
        #expect(withFallback.id == "x.1")
        #expect(withFallback.kind == .unknown)
        #expect(withFallback.payload == .unknown)
        #expect(withFallback.fallback == "ウィジェット")
        // 知らない種類は、履歴として扱う（11.1）。
        #expect(withFallback.isHistory)

        let withoutFallback = try Part.decode(from: Data(#"{"id":"x.2","kind":"widget"}"#.utf8))
        #expect(withoutFallback.kind == .unknown)
        #expect(withoutFallback.payload == .unknown)
        #expect(withoutFallback.fallback == nil)

        // 知らない種類も、部品としては届き、`add` で履歴に足せる。
        var store = PartStore()
        let outcome = store.apply(event("add", #"{"id":"x.3","kind":"widget","fallback":"ウィジェット"}"#))
        #expect(outcome == .applied)
        #expect(store.history.map(\.id) == ["x.3"])
        #expect(store.history.first?.fallback == "ウィジェット")
    }

    /// A3: `reset`（`all`）で、すべて消える。
    @Test func a3_resetAllClearsEverything() {
        var store = loadedStore()
        #expect(store.history.count == 2)
        #expect(store.live.count == 3)

        let outcome = store.apply(event("reset", #"{"scope":"all"}"#, id: "epoch-9"))
        #expect(outcome == .applied)
        #expect(store.history.isEmpty)
        #expect(store.live.isEmpty)
        #expect(store.status == nil)
        #expect(store.approvals.isEmpty)
        #expect(store.draft == nil)
        // `reset` もイベントなので、扱い終えたら ID を覚える。
        #expect(store.lastEventID == "epoch-9")
    }

    /// A4: `reset`（`live`）で、いまの状態の部品だけが消える。
    @Test func a4_resetLiveClearsOnlyTheLiveParts() {
        var store = loadedStore()

        let outcome = store.apply(event("reset", #"{"scope":"live"}"#, id: "epoch-9"))
        #expect(outcome == .applied)
        #expect(store.history.map(\.id) == ["m2.0", "t2.1"])
        #expect(store.live.isEmpty)
        #expect(store.status == nil)
        #expect(store.approvals.isEmpty)
        #expect(store.draft == nil)
        #expect(store.lastEventID == "epoch-9")

        // 続きの同期のとおり、いまの状態の部品がもう一度届けば、また並ぶ。
        _ = store.apply(event("add", statusJSON(connected: false)))
        _ = store.apply(event("add", draftJSON(text: "また")))
        #expect(store.history.map(\.id) == ["m2.0", "t2.1"])
        #expect(store.live.map(\.id) == ["status", "draft"])
        #expect(store.status == StatusPart(connected: false, running: true))
    }

    /// A5: 持っている ID の `add` は、その場で置き換わる。並びの位置が変わらない。
    @Test func a5_addOfAKnownIDReplacesInPlace() {
        var store = PartStore()
        _ = store.apply(event("add", messageJSON(id: "m1.0", text: "1")))
        _ = store.apply(event("add", toolsJSON(id: "t1.1")))
        _ = store.apply(event("add", messageJSON(id: "m3.0", text: "3")))
        #expect(store.history.map(\.id) == ["m1.0", "t1.1", "m3.0"])

        let outcome = store.apply(event("add", messageJSON(id: "m1.0", text: "置き換え")))
        #expect(outcome == .applied)
        #expect(store.history.map(\.id) == ["m1.0", "t1.1", "m3.0"])
        #expect(store.history.count == 3)
        #expect(store.history.first?.payload == .message(MessagePart(role: "you", text: "置き換え")))

        // いまの状態の部品も同じ。並びの位置は変わらない。
        var live = PartStore()
        _ = live.apply(event("add", statusJSON(connected: true)))
        _ = live.apply(event("add", approvalJSON(id: "a.1", operation: "1")))
        _ = live.apply(event("add", approvalJSON(id: "a.2", operation: "2")))
        #expect(live.live.map(\.id) == ["status", "a.1", "a.2"])

        _ = live.apply(event("add", approvalJSON(id: "a.1", operation: "1 をやり直し")))
        #expect(live.live.map(\.id) == ["status", "a.1", "a.2"])
        #expect(live.approvals.map(\.operation) == ["1 をやり直し", "2"])
    }

    /// A6: 持っていない ID の `replace` と `remove` は、無視される。
    @Test func a6_replaceAndRemoveOfAnUnknownIDAreIgnored() {
        var store = loadedStore()
        let before = store

        let replaced = store.apply(event("replace", messageJSON(id: "m9.9", text: "ない")))
        #expect(replaced == .applied)
        #expect(store == before)

        let removed = store.apply(event("remove", #"{"id":"m9.9"}"#))
        #expect(removed == .applied)
        #expect(store == before)

        let removedLive = store.apply(event("remove", #"{"id":"a.9"}"#))
        #expect(removedLive == .applied)
        #expect(store == before)

        // 持っている ID なら、置き換わる。並びの位置は変わらない。
        _ = store.apply(event("replace", messageJSON(id: "m2.0", text: "置き換え")))
        #expect(store.history.map(\.id) == ["m2.0", "t2.1"])
        #expect(store.history.first?.payload == .message(MessagePart(role: "you", text: "置き換え")))

        // 持っている ID なら、消える。
        _ = store.apply(event("remove", #"{"id":"a.op1"}"#))
        #expect(store.live.map(\.id) == ["status", "draft"])
        #expect(store.approvals.isEmpty)
    }

    /// A7: イベントの ID は、`id` の行があるイベントを扱い終えた後にだけ変わる。
    @Test func a7_eventIDChangesOnlyAfterTheEventIsHandled() {
        var store = PartStore()
        #expect(store.lastEventID == nil)

        // `id` の行がないイベントでは、覚えない。
        _ = store.apply(event("add", messageJSON(id: "m1.0", text: "1")))
        #expect(store.lastEventID == nil)

        // 扱い終えたら、覚える。
        _ = store.apply(event("add", toolsJSON(id: "t1.1"), id: "epoch-1-7"))
        #expect(store.lastEventID == "epoch-1-7")

        // 扱ったが何も変わらないイベントでも、覚える。
        _ = store.apply(event("replace", messageJSON(id: "m9.9", text: "ない"), id: "epoch-1-8"))
        #expect(store.lastEventID == "epoch-1-8")

        // 知らない名前は捨てる。ID も変えない。
        let ignored = store.apply(event("blur", messageJSON(id: "m1.0", text: "1"), id: "epoch-1-9"))
        #expect(ignored == .ignored)
        #expect(store.lastEventID == "epoch-1-8")

        // 名前のないイベントも、捨てる。
        _ = store.apply(SSEEvent(data: Data(messageJSON(id: "m1.0", text: "1").utf8), id: "epoch-1-10"))
        #expect(store.lastEventID == "epoch-1-8")

        // 読めない data は扱えない。その ID は覚えない（A10）。
        let reconnect = store.apply(event("add", #"{"id":"m2.0","kind":"#, id: "epoch-1-11"))
        #expect(reconnect == .reconnect)
        #expect(store.lastEventID == nil)

        // 扱えたイベントでだけ、次に進む。
        var fresh = PartStore()
        _ = fresh.apply(event("add", messageJSON(id: "m1.0", text: "1"), id: "epoch-2-1"))
        _ = fresh.apply(event("remove", #"{"id":"m9.9"}"#, id: "epoch-2-2"))
        #expect(fresh.lastEventID == "epoch-2-2")
        #expect(fresh.history.map(\.id) == ["m1.0"])
    }

    /// A8: まとまりの途中で切れ、同じまとまりがもう一度届いても、
    /// 結果が1回だけ届いた場合と同じになる。
    @Test func a8_cutGroupAppliedTwiceEqualsAppliedOnce() {
        // 全体の同期（9.4）のまとまり。
        let group = [
            event("reset", #"{"scope":"all"}"#),
            event("add", messageJSON(id: "m1.0", text: "1")),
            event("add", toolsJSON(id: "t1.1")),
            event("add", messageJSON(id: "m3.0", text: "3", role: "agent")),
            event("add", statusJSON(connected: true)),
            event("add", draftJSON(text: "途中"), id: "epoch-3-7"),
        ]

        // 1回だけ届いた場合。
        var once = loadedStore()
        for item in group {
            _ = once.apply(item)
        }

        // 途中で切れ（前から4つで切れる）、つなぎ直して同じまとまりがもう一度届いた場合。
        var twice = loadedStore()
        for item in group.prefix(4) {
            _ = twice.apply(item)
        }
        // 途中で切れた時点では、1回だけ届いた結果と違う（確かめていることが空でない）。
        #expect(twice != once)
        for item in group {
            _ = twice.apply(item)
        }

        #expect(twice == once)
        #expect(twice.history.map(\.id) == once.history.map(\.id))
        #expect(twice.live.map(\.id) == ["status", "draft"])
        #expect(twice.lastEventID == "epoch-3-7")

        // 続きの同期（`reset` は `live`）のまとまりでも同じ。
        let liveGroup = [
            event("reset", #"{"scope":"live"}"#),
            event("add", statusJSON(connected: false)),
            event("add", approvalJSON(id: "a.1", operation: "1")),
            event("add", approvalJSON(id: "a.2", operation: "2")),
            event("add", draftJSON(text: "再び"), id: "epoch-4-9"),
        ]
        var liveOnce = loadedStore()
        for item in liveGroup {
            _ = liveOnce.apply(item)
        }
        var liveTwice = loadedStore()
        for item in liveGroup.prefix(3) {
            _ = liveTwice.apply(item)
        }
        #expect(liveTwice != liveOnce)
        for item in liveGroup {
            _ = liveTwice.apply(item)
        }
        #expect(liveTwice == liveOnce)
        #expect(liveTwice.history.map(\.id) == ["m2.0", "t2.1"])
        #expect(liveTwice.approvals.map(\.operation) == ["1", "2"])
        #expect(liveTwice.lastEventID == "epoch-4-9")
    }

    /// A9: 古い履歴が、並びのまま先頭に足される。同じ ID は2つにならない。
    @Test func a9_insertOlderHistoryPrependsInOrder() {
        var store = PartStore()
        _ = store.apply(event("add", messageJSON(id: "m5.0", text: "5", role: "agent")))
        _ = store.apply(event("add", toolsJSON(id: "t5.1")))
        _ = store.apply(event("add", statusJSON(connected: true)))

        let older = [
            Part(id: "m1.0", kind: .message, payload: .message(MessagePart(role: "you", text: "1"))),
            Part(id: "m3.0", kind: .message, payload: .message(MessagePart(role: "you", text: "3"))),
            // いまの状態の部品は、ここでは足さない。
            Part(id: "status", kind: .status, payload: .status(StatusPart())),
            Part(id: "draft", kind: .draft, payload: .draft(DraftPart(text: "古い"))),
        ]
        store.insertOlderHistory(older)

        #expect(store.history.map(\.id) == ["m1.0", "m3.0", "m5.0", "t5.1"])
        #expect(store.live.map(\.id) == ["status"])
        #expect(store.status == StatusPart(connected: true, running: true))
        #expect(store.draft == nil)

        // 同じ ID を持っていれば、足さずに、持っているほうをその場で置き換える。
        store.insertOlderHistory([
            Part(id: "m5.0", kind: .message, payload: .message(MessagePart(role: "agent", text: "五"))),
            Part(id: "m0.0", kind: .message, payload: .message(MessagePart(role: "you", text: "0"))),
        ])
        #expect(store.history.map(\.id) == ["m0.0", "m1.0", "m3.0", "m5.0", "t5.1"])
        #expect(store.history[3].payload == .message(MessagePart(role: "agent", text: "五")))
        #expect(store.history.count == 5)

        // 同じ ID が2つ入っていても、増えない。
        store.insertOlderHistory([
            Part(id: "t5.1", kind: .tools, payload: .tools(ToolsPart(calls: []))),
            Part(id: "t5.1", kind: .tools, payload: .tools(ToolsPart(calls: []))),
        ])
        #expect(store.history.map(\.id) == ["m0.0", "m1.0", "m3.0", "m5.0", "t5.1"])
    }

    /// A10: `data` が読めないイベントで、つなぎ直しの指示になり、覚えた ID が捨てられる。
    @Test func a10_unreadableDataAsksForAReconnectAndForgetsTheID() {
        var store = PartStore()
        _ = store.apply(event("add", messageJSON(id: "m1.0", text: "1"), id: "epoch-5-1"))
        #expect(store.lastEventID == "epoch-5-1")

        // JSON として読めない。
        let notJSON = store.apply(event("add", #"{"id":"m2.0","kind":"#, id: "epoch-5-2"))
        #expect(notJSON == .reconnect)
        #expect(store.lastEventID == nil)

        // 部品として読めない（`id` がない）。
        _ = store.apply(event("add", messageJSON(id: "m1.0", text: "1"), id: "epoch-5-3"))
        let notPart = store.apply(event("add", #"{"kind":"message","text":"hi"}"#, id: "epoch-5-4"))
        #expect(notPart == .reconnect)
        #expect(store.lastEventID == nil)

        // `remove` の data が読めない。
        _ = store.apply(event("add", messageJSON(id: "m1.0", text: "1"), id: "epoch-5-5"))
        let notRemove = store.apply(event("remove", #"{"scope":"all"}"#, id: "epoch-5-6"))
        #expect(notRemove == .reconnect)
        #expect(store.lastEventID == nil)

        // `reset` の data が読めない。
        _ = store.apply(event("add", messageJSON(id: "m1.0", text: "1"), id: "epoch-5-7"))
        let notReset = store.apply(event("reset", #"{}"#, id: "epoch-5-8"))
        #expect(notReset == .reconnect)
        #expect(store.lastEventID == nil)

        // 覚えた ID を捨てるだけ。部品は、つなぎ直したあとの全体の同期で作り直す。
        #expect(store.history.map(\.id) == ["m1.0"])
    }
}
