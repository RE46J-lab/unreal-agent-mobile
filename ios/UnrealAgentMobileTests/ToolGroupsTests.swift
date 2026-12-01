//
//  ToolGroupsTests.swift
//  UnrealAgentMobileTests
//

import Testing
@testable import UnrealAgentMobile

/// 会話の部品を、まとまりの行に直す（6.2、6.3 の1段目、8.2 の Y1〜Y3）。
///
/// 通信も画面も使わない。
private func messagePart(_ id: String, role: String = "agent") -> Part {
    Part(
        id: id,
        kind: .message,
        payload: .message(MessagePart(role: role, text: "本文"))
    )
}

private func unknownPart(_ id: String) -> Part {
    Part(id: id, kind: .unknown, payload: .unknown, fallback: "知らない部品")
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

/// まとまりだけの履歴から、そのまとまりを返す。
private func groupOf(_ parts: [Part]) -> ToolGroup? {
    let rows = ToolGroups.rows(from: parts)
    guard rows.count == 1, case .group(let group) = rows[0] else {
        return nil
    }
    return group
}

/// 行の並びの、その位置のまとまりを返す。
private func group(at index: Int, in rows: [ToolGroupRow]) -> ToolGroup? {
    guard rows.indices.contains(index), case .group(let group) = rows[index] else {
        return nil
    }
    return group
}

@Suite("ToolGroupsTests")
struct ToolGroupsTests {

    // MARK: - Y1 まとまりと区切り

    @Test("Y1 続く tools の部品は1つのまとまりになり、tools 以外の部品で区切られる")
    func y1GroupsConsecutiveToolsAndSplitsOnOtherParts() throws {
        let history = [
            toolsPart("t1.0", [("Bash", "go test ./...", "completed"), ("Read", "Part.swift", "completed")]),
            toolsPart("t1.1", [("Write", "ToolGroups.swift", "completed")]),
            messagePart("m2.0"),
            toolsPart("t3.0", [("Bash", "make build", "completed")]),
            messagePart("m4.0", role: "host"),
            toolsPart("t5.0", [("Bash", "ls", "completed")]),
            messagePart("m6.0", role: "peer"),
            toolsPart("t7.0", [("Bash", "pwd", "completed")]),
            messagePart("m8.0", role: "error"),
            toolsPart("t9.0", [("Bash", "whoami", "completed")]),
            unknownPart("u10.0"),
            toolsPart("t11.0", [("Bash", "date", "completed")]),
            messagePart("m12.0", role: "you"),
            toolsPart("t13.0", [("Bash", "id", "completed")]),
            messagePart("m14.0"),
        ]

        let rows = ToolGroups.rows(from: history)

        #expect(rows.map(\.id) == [
            "g.t1.0", "m2.0", "g.t3.0", "m4.0", "g.t5.0", "m6.0",
            "g.t7.0", "m8.0", "g.t9.0", "u10.0", "g.t11.0", "m12.0", "g.t13.0", "m14.0",
        ])
        #expect(rows.allSatisfy { row in
            switch row {
            case .part(let part):
                return part.kind != .tools
            case .group:
                return true
            }
        })

        let first = try #require(group(at: 0, in: rows))
        #expect(first.id == "g.t1.0")
        #expect(first.partIDs == ["t1.0", "t1.1"])
        #expect(first.calls.map(\.partID) == ["t1.0", "t1.0", "t1.1"])
        #expect(first.calls.map(\.index) == [0, 1, 0])
        #expect(first.calls.map(\.name) == ["Bash", "Read", "Write"])
        #expect(first.calls.map(\.target) == ["go test ./...", "Part.swift", "ToolGroups.swift"])
        #expect(first.calls.map(\.status) == ["completed", "completed", "completed"])
        #expect(first.count == 3)
    }

    @Test("Y1 履歴が空なら行も空")
    func y1EmptyHistoryHasNoRows() {
        #expect(ToolGroups.rows(from: []).isEmpty)
    }

    @Test("Y1 まとまりの ID は最初の部品から決まり、後ろに増えても変わらない")
    func y1GroupIDDoesNotChangeWhenGrowingAtEnd() throws {
        let before = [
            messagePart("m1.0"),
            toolsPart("t2.0", [("Bash", "go test", "ready")]),
        ]
        let after = before + [
            toolsPart("t2.1", [("Read", "a.swift", "completed")]),
            toolsPart("t2.2", [("Write", "b.swift", "completed")]),
        ]

        #expect(ToolGroups.rows(from: before).map(\.id) == ["m1.0", "g.t2.0"])
        #expect(ToolGroups.rows(from: after).map(\.id) == ["m1.0", "g.t2.0"])

        let group = try #require(group(at: 1, in: ToolGroups.rows(from: after)))
        #expect(group.calls.count == 3)
        #expect(group.calls.map(\.partID) == ["t2.0", "t2.1", "t2.2"])
    }

    // MARK: - Y2 件数と1段目の状態

    @Test("Y2 件数は呼び出しの合計で、全部終わっていれば完了")
    func y2CountsCallsAndReportsCompleted() throws {
        let group = try #require(groupOf([
            toolsPart("t1.0", [("Bash", "go test", "completed"), ("Read", "Part.swift", "completed")]),
            toolsPart("t1.1", [("Write", "a.swift", "completed")]),
        ]))

        #expect(group.count == 3)
        #expect(group.failedCount == 0)
        #expect(group.state == .completed)
        #expect(group.state.word == nil)
        #expect(group.lastRunningCall == nil)
    }

    @Test("Y2 failed があれば、失敗の件数を出す")
    func y2ReportsFailureCount() throws {
        let group = try #require(groupOf([
            toolsPart("t1.0", [("Bash", "a", "failed"), ("Bash", "b", "completed")]),
            toolsPart("t1.1", [("Bash", "c", "failed")]),
        ]))

        #expect(group.count == 3)
        #expect(group.failedCount == 2)
        #expect(group.state == .failed(count: 2))
        #expect(group.state.word == "2件失敗")
        #expect(group.lastRunningCall == nil)
    }

    @Test("Y2 canceled だけなら取消、完了が混じれば完了")
    func y2ReportsCanceledOnly() throws {
        let canceled = try #require(groupOf([
            toolsPart("t1.0", [("Bash", "a", "canceled")]),
            toolsPart("t1.1", [("Bash", "b", "canceled")]),
        ]))
        #expect(canceled.state == .canceled)
        #expect(canceled.state.word == "取消")

        let mixed = try #require(groupOf([
            toolsPart("t1.0", [("Bash", "a", "canceled"), ("Bash", "b", "completed")]),
        ]))
        #expect(mixed.state == .completed)
    }

    @Test("Y2 動いている呼び出しがあれば、そのうち最後の1件を返す")
    func y2ReportsLastRunningCall() throws {
        let group = try #require(groupOf([
            toolsPart("t1.0", [("Bash", "go test", "awaiting"), ("Read", "Part.swift", "ready")]),
            toolsPart("t1.1", [("Write", "a.swift", "canceling")]),
            toolsPart("t1.2", [("Bash", "ls", "completed")]),
        ]))

        #expect(group.state == .running)
        #expect(group.state.word == nil)
        let last = try #require(group.lastRunningCall)
        #expect(last.partID == "t1.1")
        #expect(last.index == 0)
        #expect(last.name == "Write")
        #expect(last.target == "a.swift")
        #expect(last.status == "canceling")
    }

    @Test("Y2 動いているものが approval だけなら、承認待ち")
    func y2ReportsApprovalOnly() throws {
        let group = try #require(groupOf([
            toolsPart("t1.0", [("Bash", "go test", "completed")]),
            toolsPart("t1.1", [("Bash", "go test", "approval")]),
        ]))

        #expect(group.state == .approval)
        #expect(group.state.word == "承認待ち")
        #expect(group.lastRunningCall?.status == "approval")
        #expect(group.lastRunningCall?.partID == "t1.1")
    }

    @Test("Y2 approval のほかにも動いている呼び出しがあれば、実行中")
    func y2ApprovalWithAnotherRunningCallIsRunning() throws {
        let group = try #require(groupOf([
            toolsPart("t1.0", [("Bash", "go test", "approval"), ("Bash", "go test ./...", "ready")]),
        ]))

        #expect(group.state == .running)
        #expect(group.state.word == nil)
        #expect(group.lastRunningCall?.status == "ready")
        #expect(group.lastRunningCall?.index == 1)
    }

    @Test("Y2 知らない状態は、動いているものとも、終わったものとも数えない")
    func y2UnknownStatusIsNeitherRunningNorFinished() throws {
        let mixed = try #require(groupOf([
            toolsPart("t1.0", [("Bash", "a", "completed"), ("Bash", "b", "paused")]),
        ]))
        #expect(mixed.state == .unknown)
        #expect(mixed.state.word == nil)
        #expect(mixed.lastRunningCall == nil)
        #expect(mixed.failedCount == 0)

        let withFailure = try #require(groupOf([
            toolsPart("t1.0", [("Bash", "a", "failed"), ("Bash", "b", "paused")]),
        ]))
        #expect(withFailure.state == .unknown)
        #expect(withFailure.state.word == nil)
        #expect(withFailure.failedCount == 1)

        let withRunning = try #require(groupOf([
            toolsPart("t1.0", [("Bash", "a", "paused"), ("Bash", "b", "ready")]),
        ]))
        #expect(withRunning.state == .running)
        #expect(withRunning.lastRunningCall?.status == "ready")
    }

    @Test("Y2 呼び出しの状態が変わると、まとまりの状態も変わる")
    func y2GroupStateFollowsCallStatus() throws {
        var history = [
            toolsPart("t1.0", [("Bash", "go test", "ready"), ("Read", "a.swift", "completed")]),
        ]
        let running = try #require(groupOf(history))
        #expect(running.state == .running)

        history[0] = toolsPart("t1.0", [("Bash", "go test", "completed"), ("Read", "a.swift", "completed")])
        let completed = try #require(groupOf(history))
        #expect(completed.state == .completed)

        history[0] = toolsPart("t1.0", [("Bash", "go test", "failed"), ("Read", "a.swift", "completed")])
        let failed = try #require(groupOf(history))
        #expect(failed.state == .failed(count: 1))
        #expect(failed.state.word == "1件失敗")
    }

    // MARK: - Y3 古い履歴を足したときの戻す先

    @Test("Y3 まとまりが前に伸びても、もとの最初の部品を含む行が見つかる")
    func y3FindsRowContainingOriginalFirstPart() throws {
        var store = PartStore()
        store.insertOlderHistory([
            toolsPart("t12.0", [("Bash", "go test ./...", "completed")]),
            toolsPart("t12.1", [("Read", "ToolGroups.swift", "completed")]),
            messagePart("m13.0"),
        ])
        let before = ToolGroups.rows(from: store.history)
        #expect(before.map(\.id) == ["g.t12.0", "m13.0"])
        let anchor = try #require(group(at: 0, in: before))
        #expect(anchor.id == "g.t12.0")

        // 古い履歴を足す。まとまりが前に伸びて、ID が `g.t12.0` から変わる（6.2）。
        store.insertOlderHistory([
            toolsPart("t10.0", [("Bash", "git status", "completed")]),
            toolsPart("t11.0", [("Bash", "git log", "completed")]),
        ])
        let after = ToolGroups.rows(from: store.history)

        #expect(after.map(\.id) == ["g.t10.0", "m13.0"])
        // もとの最初の部品 `t12.0` を含む、新しいまとまりを返す。
        #expect(ToolGroups.rowID(containingPartID: "t12.0", in: after) == "g.t10.0")
        let stretched = try #require(group(at: 0, in: after))
        #expect(stretched.id == "g.t10.0")
        #expect(stretched.partIDs == ["t10.0", "t11.0", "t12.0", "t12.1"])
        #expect(stretched.calls.count == 4)

        // tools 以外の部品は、その部品の ID のまま（6.2）。
        #expect(ToolGroups.rowID(containingPartID: "m13.0", in: after) == "m13.0")
        #expect(ToolGroups.rowID(containingPartID: "t99.0", in: after) == nil)
    }

    @Test("Y3 まとまりが前に伸びないときは、ID も戻す先も変わらない")
    func y3GroupIDStaysWhenOlderPartsDoNotJoin() throws {
        var store = PartStore()
        store.insertOlderHistory([
            messagePart("m9.0"),
            toolsPart("t12.0", [("Bash", "go test", "completed")]),
            messagePart("m13.0"),
        ])
        #expect(ToolGroups.rows(from: store.history).map(\.id) == ["m9.0", "g.t12.0", "m13.0"])

        store.insertOlderHistory([messagePart("m8.0")])
        let after = ToolGroups.rows(from: store.history)

        #expect(after.map(\.id) == ["m8.0", "m9.0", "g.t12.0", "m13.0"])
        #expect(ToolGroups.rowID(containingPartID: "t12.0", in: after) == "g.t12.0")
    }
}
