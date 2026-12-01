//
//  ToolGroupViewTests.swift
//  UnrealAgentMobileTests
//

import Testing
@testable import UnrealAgentMobile

/// まとまりの1段目と2段目、開閉、詳細の宛先（6.3、6.4、8.2 の Y7）。
///
/// 画面は使わない。画面が使う値と関数だけを確かめる。
private func call(
    _ partID: String,
    _ index: Int,
    _ name: String,
    _ target: String,
    _ status: String
) -> ToolGroupCall {
    ToolGroupCall(partID: partID, index: index, name: name, target: target, status: status)
}

private func group(
    _ calls: [ToolGroupCall],
    id: String = "g.t1.0",
    partIDs: [String] = ["t1.0"]
) -> ToolGroup {
    ToolGroup(id: id, partIDs: partIDs, calls: calls)
}

private func messagePart(_ id: String) -> Part {
    Part(
        id: id,
        kind: .message,
        payload: .message(MessagePart(role: "agent", text: "本文"))
    )
}

private func toolsPart(_ id: String, _ calls: [(String, String, String)]) -> Part {
    Part(
        id: id,
        kind: .tools,
        payload: .tools(
            ToolsPart(
                calls: calls.map { ToolCall(name: $0.0, target: $0.1, status: $0.2) }
            )
        )
    )
}

@Suite("ToolGroupViewTests")
struct ToolGroupViewTests {

    // MARK: - Y7 1段目

    @Test("Y7 1段目は、件数と、動いている最後の呼び出しの名前と対象を出す")
    func y7HeaderShowsCountAndLastRunningCall() {
        let group = group(
            [
                call("t1.0", 0, "Bash", "go test ./...", "completed"),
                call("t1.0", 1, "Read", "Part.swift", "ready"),
                call("t1.1", 0, "Write", "a.swift", "canceling"),
                call("t1.1", 1, "Bash", "ls", "completed"),
            ],
            partIDs: ["t1.0", "t1.1"]
        )

        let header = ToolGroupHeader(group: group)
        #expect(header.title == "ツール実行 4件")
        #expect(header.state == .running)
        #expect(header.word == nil)
        #expect(header.runningCall == call("t1.1", 0, "Write", "a.swift", "canceling"))
        #expect(ToolGroupStyle.symbol(for: header.state) == "arrow.triangle.2.circlepath")
    }

    @Test("Y7 1段目は、失敗があれば件数を出す")
    func y7HeaderShowsFailureCount() {
        let header = ToolGroupHeader(group: group(
            [
                call("t1.0", 0, "Bash", "a", "failed"),
                call("t1.0", 1, "Bash", "b", "completed"),
                call("t1.1", 0, "Bash", "c", "failed"),
            ],
            partIDs: ["t1.0", "t1.1"]
        ))

        #expect(header.title == "ツール実行 3件")
        #expect(header.state == .failed(count: 2))
        #expect(header.word == "2件失敗")
        #expect(header.runningCall == nil)
        #expect(ToolGroupStyle.symbol(for: header.state) == "xmark")
    }

    @Test("Y7 1段目は、approval だけなら承認待ちを出す")
    func y7HeaderShowsApprovalOnly() {
        let header = ToolGroupHeader(group: group(
            [
                call("t1.0", 0, "Bash", "go test", "completed"),
                call("t1.1", 0, "Bash", "go test", "approval"),
            ],
            partIDs: ["t1.0", "t1.1"]
        ))

        #expect(header.state == .approval)
        #expect(header.word == "承認待ち")
        #expect(header.runningCall == call("t1.1", 0, "Bash", "go test", "approval"))
        #expect(ToolGroupStyle.symbol(for: header.state) == "hand.raised")
    }

    @Test("Y7 1段目は、全部終わっていれば完了・取消を出す")
    func y7HeaderShowsCompletedAndCanceled() {
        let completed = ToolGroupHeader(group: group([
            call("t1.0", 0, "Bash", "a", "completed"),
        ]))
        #expect(completed.state == .completed)
        #expect(completed.word == nil)
        #expect(ToolGroupStyle.symbol(for: completed.state) == "checkmark")

        let canceled = ToolGroupHeader(group: group([
            call("t1.0", 0, "Bash", "a", "canceled"),
        ]))
        #expect(canceled.state == .canceled)
        #expect(canceled.word == "取消")
        #expect(ToolGroupStyle.symbol(for: canceled.state) == "minus.circle")
    }

    @Test("Y7 1段目は、知らない状態を動いているものとも終わったものとも数えない")
    func y7HeaderShowsUnknownState() {
        let header = ToolGroupHeader(group: group([
            call("t1.0", 0, "Bash", "a", "completed"),
            call("t1.0", 1, "Bash", "b", "paused"),
        ]))

        #expect(header.state == .unknown)
        #expect(header.word == nil)
        #expect(header.runningCall == nil)
        #expect(ToolGroupStyle.symbol(for: header.state) == "circle.dashed")
    }

    // MARK: - Y7 2段目

    @Test("Y7 2段目の行は、呼び出しの名前・対象・状態の語を持つ")
    @MainActor
    func y7CallRowsShowNameTargetAndLabel() async {
        let calls = [
            call("t1.0", 0, "Bash", "go test ./...", "approval"),
            call("t1.0", 1, "Read", "Part.swift", "completed"),
            call("t1.1", 0, "Write", "", "failed"),
        ]

        #expect(calls.map(\.name) == ["Bash", "Read", "Write"])
        #expect(calls.map(\.target) == ["go test ./...", "Part.swift", ""])
        #expect(calls.map { ToolCallStyle.label(for: $0.status) } == ["承認待ち", "完了", "失敗"])
        #expect(calls.map { ToolCallStyle.symbol(for: $0.status) } == [
            "hand.raised",
            "checkmark.circle.fill",
            "xmark.octagon.fill",
        ])
    }

    // MARK: - Y7 開閉

    @Test("Y7 開閉は、まとまりの ID ごとに持つ")
    func y7OpenStateIsPerGroupID() {
        var open = ToolGroupOpenState()
        #expect(!open.isOpen("g.t1.0"))
        #expect(!open.isOpen("g.t2.0"))

        open.toggle("g.t1.0")
        #expect(open.isOpen("g.t1.0"))
        #expect(!open.isOpen("g.t2.0"))

        open.toggle("g.t2.0")
        #expect(open.isOpen("g.t1.0"))
        #expect(open.isOpen("g.t2.0"))

        open.toggle("g.t1.0")
        #expect(!open.isOpen("g.t1.0"))
        #expect(open.isOpen("g.t2.0"))
    }

    // MARK: - Y7 詳細の宛先

    @Test("Y7 2段目の行は、詳細のシートの宛先（部品の ID と位置）を出す")
    func y7CallRowEmitsDetailTarget() {
        let calls = [
            call("t1.0", 0, "Bash", "a", "completed"),
            call("t1.0", 1, "Read", "b", "completed"),
            call("t1.1", 0, "Write", "c", "completed"),
        ]

        let targets = calls.map { ToolDetailTarget(call: $0) }
        #expect(targets.map(\.partID) == ["t1.0", "t1.0", "t1.1"])
        #expect(targets.map(\.index) == [0, 1, 0])
        #expect(targets.map(\.id) == ["t1.0.0", "t1.0.1", "t1.1.0"])
        #expect(Set(targets.map(\.id)).count == 3)

        let last = ToolDetailTarget(call: call("t1.1", 2, "Bash", "x", "failed"))
        #expect(last == ToolDetailTarget(partID: "t1.1", index: 2))
    }

    // MARK: - Y7 読んでいた位置

    @Test("Y7 開閉しても、行の ID は変わらない（読んでいた位置が動かない）")
    func y7TogglingDoesNotChangeRowIDs() {
        let history = [
            messagePart("m1.0"),
            toolsPart("t2.0", [("Bash", "go test", "completed"), ("Read", "a.swift", "completed")]),
            toolsPart("t2.1", [("Write", "b.swift", "completed")]),
            messagePart("m3.0"),
        ]
        let rows = ToolGroups.rows(from: history)
        let ids = rows.map(\.id)
        #expect(ids == ["m1.0", "g.t2.0", "m3.0"])

        var open = ToolGroupOpenState()
        open.toggle("g.t2.0")
        #expect(open.isOpen("g.t2.0"))
        // 開いても、行の並びと ID はそのまま（6.2）。
        #expect(ToolGroups.rows(from: history).map(\.id) == ids)
        #expect(ToolGroups.rowID(containingPartID: "t2.1", in: rows) == "g.t2.0")

        open.toggle("g.t2.0")
        #expect(!open.isOpen("g.t2.0"))
        #expect(ToolGroups.rows(from: history).map(\.id) == ids)
    }
}
