//
//  OrchestrationAgentsTests.swift
//  UnrealAgentMobileTests
//

import Foundation
import XCTest
@testable import UnrealAgentMobile

/// オーケストレーションの読み取り・反映・並び・経過（6.2、6.3、8.2 の Y1〜Y4）。
///
/// 通信も画面も使わない。時刻は決まった値にする。
final class OrchestrationAgentsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func decode(_ json: String) throws -> OrchestrationUpdate {
        try OrchestrationUpdate.decode(from: Data(json.utf8))
    }

    private func state(_ update: OrchestrationUpdate) -> OrchestrationAgents {
        OrchestrationAgents().applying(update)
    }

    private func date(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)
    }

    // MARK: - Y1 読み取り

    func testY1ReadsFullUpdate() throws {
        let update = try decode(#"""
        {"agents": [
          {"id": "main", "depth": 0, "label": "メイン", "status": "waiting",
           "model": {"provider": "claude-code", "model": "opus", "effort": "high"},
           "startedAt": "2026-11-30T02:30:00Z", "activity": "子 1件 作業中"},
          {"id": "child-0123", "depth": 1, "label": "調査をまとめる", "status": "running",
           "model": {"provider": "openai-codex", "model": "gpt-6.1-sol", "effort": "max"},
           "startedAt": "2026-11-30T03:00:00Z", "lastActivityAt": "2026-11-30T03:11:40Z",
           "activity": "grep \"Panel\" harness/viewer",
           "operations": [
             {"name": "grep", "target": "\"Panel\" harness/viewer", "status": "ready"},
             {"name": "read", "target": "harness/viewer/panel.go", "status": "completed"}
           ]},
          {"id": "child-fedc", "depth": 1, "label": "テストを直す", "status": "done",
           "startedAt": "2026-11-30T02:40:00Z", "endedAt": "2026-11-30T02:48:00Z",
           "finish": {"summary": "直した", "changedFiles": ["a.go"], "tests": ["go test"], "blockers": []}}
        ], "order": ["main", "child-0123", "child-fedc"], "loaded": true, "hidden": 2}
        """#)

        XCTAssertEqual(update.order, ["main", "child-0123", "child-fedc"])
        XCTAssertTrue(update.loaded)
        XCTAssertEqual(update.hidden, 2)
        XCTAssertEqual(update.agents.map(\.id), ["main", "child-0123", "child-fedc"])

        let main = update.agents[0]
        XCTAssertEqual(main.depth, 0)
        XCTAssertEqual(main.label, "メイン")
        XCTAssertEqual(main.status, "waiting")
        XCTAssertEqual(main.model?.provider, "claude-code")
        XCTAssertEqual(main.model?.model, "opus")
        XCTAssertNil(main.model?.name)
        XCTAssertEqual(main.model?.effort, "high")
        XCTAssertEqual(main.startedAt, date("2026-11-30T02:30:00Z"))
        XCTAssertNil(main.endedAt)
        XCTAssertNil(main.lastActivityAt)
        XCTAssertEqual(main.activity, "子 1件 作業中")
        XCTAssertEqual(main.operations, [])
        XCTAssertNil(main.finish)

        let child = update.agents[1]
        XCTAssertEqual(child.depth, 1)
        XCTAssertEqual(child.label, "調査をまとめる")
        XCTAssertEqual(child.status, "running")
        XCTAssertEqual(child.model?.provider, "openai-codex")
        XCTAssertEqual(child.model?.model, "gpt-6.1-sol")
        XCTAssertEqual(child.model?.effort, "max")
        XCTAssertEqual(child.startedAt, date("2026-11-30T03:00:00Z"))
        XCTAssertNil(child.endedAt)
        XCTAssertEqual(child.lastActivityAt, date("2026-11-30T03:11:40Z"))
        XCTAssertEqual(child.activity, "grep \"Panel\" harness/viewer")
        XCTAssertEqual(child.operations, [
            OrchestrationOperation(name: "grep", target: "\"Panel\" harness/viewer", status: "ready"),
            OrchestrationOperation(name: "read", target: "harness/viewer/panel.go", status: "completed"),
        ])
        XCTAssertNil(child.finish)

        let finished = update.agents[2]
        XCTAssertEqual(finished.status, "done")
        XCTAssertEqual(finished.startedAt, date("2026-11-30T02:40:00Z"))
        XCTAssertEqual(finished.endedAt, date("2026-11-30T02:48:00Z"))
        XCTAssertEqual(finished.finish, OrchestrationFinish(
            summary: "直した",
            changedFiles: ["a.go"],
            tests: ["go test"],
            blockers: []
        ))
    }

    func testY1MissingFieldsUseDefaults() throws {
        let update = try decode(#"{"agents": [{"id": "child-1"}], "order": ["child-1"]}"#)

        XCTAssertFalse(update.loaded)
        XCTAssertEqual(update.hidden, 0)
        let agent = try XCTUnwrap(update.agents.first)
        XCTAssertEqual(agent.id, "child-1")
        XCTAssertEqual(agent.depth, 0)
        XCTAssertEqual(agent.label, "")
        XCTAssertEqual(agent.status, "unknown")
        XCTAssertNil(agent.model)
        XCTAssertNil(agent.startedAt)
        XCTAssertNil(agent.endedAt)
        XCTAssertNil(agent.lastActivityAt)
        XCTAssertNil(agent.activity)
        XCTAssertEqual(agent.operations, [])
        XCTAssertNil(agent.finish)
    }

    func testY1WrongTypesUseDefaults() throws {
        let update = try decode(#"""
        {"agents": [
          {"id": "child-1", "depth": "1", "label": 3, "status": false,
           "model": {"provider": 7, "model": "gpt", "effort": null},
           "startedAt": 12, "endedAt": "not a date", "lastActivityAt": "",
           "activity": 4, "operations": "none",
           "finish": {"summary": 1, "changedFiles": "a.go", "tests": [], "blockers": null}}
        ], "order": ["child-1"], "loaded": "yes", "hidden": "3"}
        """#)

        XCTAssertFalse(update.loaded)
        XCTAssertEqual(update.hidden, 0)
        let agent = try XCTUnwrap(update.agents.first)
        XCTAssertEqual(agent.depth, 0)
        XCTAssertEqual(agent.label, "")
        XCTAssertEqual(agent.status, "unknown")
        XCTAssertEqual(agent.model?.model, "gpt")
        XCTAssertNil(agent.model?.provider)
        XCTAssertNil(agent.model?.name)
        XCTAssertNil(agent.model?.effort)
        XCTAssertNil(agent.startedAt)
        XCTAssertNil(agent.endedAt)
        XCTAssertNil(agent.lastActivityAt)
        XCTAssertNil(agent.activity)
        XCTAssertEqual(agent.operations, [])
        XCTAssertEqual(agent.finish, OrchestrationFinish())
    }

    func testY1UnknownStatusStaysAsItsText() throws {
        let update = try decode(#"{"agents": [{"id": "child-1", "status": "paused"}], "order": ["child-1"]}"#)
        let agent = try XCTUnwrap(update.agents.first)
        XCTAssertEqual(agent.status, "paused")
        XCTAssertEqual(agent.statusWord, "paused")
        XCTAssertFalse(agent.isFinished)
    }

    func testY1DropsAgentsWithoutID() throws {
        let update = try decode(#"""
        {"agents": [
          {"id": "child-1", "status": "running"},
          {"label": "id がない"},
          {"id": "", "status": "done"}
        ], "order": ["child-1"]}
        """#)

        XCTAssertEqual(update.agents.map(\.id), ["child-1"])
    }

    func testY1UnreadableUpdateThrows() {
        let unreadable = [
            #"{"order": []}"#,
            #"{"agents": []}"#,
            #"{"agents": {}, "order": []}"#,
            #"{"agents": [], "order": "main"}"#,
            #"{"agents": [], "order": ["main", 3]}"#,
            "not json",
        ]
        for json in unreadable {
            XCTAssertThrowsError(try decode(json)) { error in
                XCTAssertEqual(error as? OrchestrationUpdateDecodingError, .invalidUpdate)
            }
        }
    }

    // MARK: - Y2 反映

    func testY2ReplacesChangedAgentsOnly() throws {
        let before = state(try decode(#"""
        {"agents": [
          {"id": "main", "status": "waiting", "label": "メイン"},
          {"id": "child-a", "depth": 1, "status": "running", "label": "A"},
          {"id": "child-b", "depth": 1, "status": "running", "label": "B"}
        ], "order": ["main", "child-a", "child-b"], "loaded": true, "hidden": 2}
        """#))
        let after = before.applying(try decode(#"""
        {"agents": [{"id": "child-b", "depth": 1, "status": "done", "label": "B2"}],
         "order": ["main", "child-a", "child-b"], "loaded": false, "hidden": 0}
        """#))

        // 変わったものだけが置き換わる。
        XCTAssertEqual(after.agents["main"], before.agents["main"])
        XCTAssertEqual(after.agents["child-a"], before.agents["child-a"])
        XCTAssertEqual(after.agents["child-b"]?.label, "B2")
        XCTAssertEqual(after.agents["child-b"]?.status, "done")
        XCTAssertEqual(after.order, ["main", "child-a", "child-b"])
        XCTAssertFalse(after.loaded)
        XCTAssertEqual(after.hidden, 0)

        // 1回の更新は1つの値。元の値は途中で変わらない。
        XCTAssertEqual(before.agents["child-b"]?.status, "running")
        XCTAssertTrue(before.loaded)
        XCTAssertEqual(before.hidden, 2)
    }

    func testY2DropsAgentsOutsideOrder() throws {
        let before = state(try decode(#"""
        {"agents": [
          {"id": "main", "status": "waiting"},
          {"id": "child-a", "depth": 1, "status": "running"},
          {"id": "child-b", "depth": 1, "status": "running"},
          {"id": "child-c", "depth": 1, "status": "done"}
        ], "order": ["main", "child-a", "child-b", "child-c"], "loaded": true, "hidden": 0}
        """#))
        let after = before.applying(try decode(#"{"agents": [], "order": ["main", "child-a"]}"#))

        XCTAssertEqual(Set(after.agents.keys), ["main", "child-a"])
        XCTAssertEqual(after.order, ["main", "child-a"])
        XCTAssertNil(after.agents["child-b"])
        XCTAssertNil(after.agents["child-c"])
    }

    func testY2FullUpdateAfterReconnectFillsEverything() throws {
        let before = state(try decode(#"""
        {"agents": [
          {"id": "main", "status": "waiting", "label": "メイン"},
          {"id": "child-a", "depth": 1, "status": "running", "label": "A"},
          {"id": "child-b", "depth": 1, "status": "running", "label": "B"}
        ], "order": ["main", "child-a", "child-b"], "loaded": true, "hidden": 1}
        """#))
        let after = before.applying(try decode(#"""
        {"agents": [
          {"id": "main", "status": "running", "label": "メイン2"},
          {"id": "child-a", "depth": 1, "status": "running", "label": "A2"},
          {"id": "child-c", "depth": 1, "status": "done", "label": "C"}
        ], "order": ["main", "child-a", "child-c"], "loaded": true, "hidden": 3}
        """#))

        XCTAssertEqual(Set(after.agents.keys), ["main", "child-a", "child-c"])
        XCTAssertEqual(after.agents["main"]?.label, "メイン2")
        XCTAssertEqual(after.agents["child-a"]?.label, "A2")
        XCTAssertEqual(after.agents["child-c"]?.label, "C")
        XCTAssertEqual(after.order, ["main", "child-a", "child-c"])
        XCTAssertTrue(after.loaded)
        XCTAssertEqual(after.hidden, 3)
    }

    // MARK: - Y3 並びと分け方

    func testY3SeparatesRunningAndFinishedInOrder() throws {
        let agents = state(try decode(#"""
        {"agents": [
          {"id": "main", "status": "waiting"},
          {"id": "child-run", "depth": 1, "status": "running"},
          {"id": "child-wait", "depth": 1, "status": "waiting"},
          {"id": "child-done", "depth": 1, "status": "done"},
          {"id": "child-unknown", "depth": 1, "status": "paused"},
          {"id": "child-failed", "depth": 1, "status": "failed"},
          {"id": "child-canceled", "depth": 1, "status": "canceled"},
          {"id": "child-ended", "depth": 1, "status": "ended"}
        ], "order": ["main", "child-run", "child-wait", "child-done", "child-unknown",
                     "child-failed", "child-canceled", "child-ended"]}
        """#))
        let layout = agents.layout

        XCTAssertEqual(layout.main?.id, "main")
        XCTAssertEqual(layout.running.map(\.id), ["child-run", "child-wait", "child-unknown"])
        XCTAssertEqual(layout.finished.map(\.id), ["child-done", "child-failed", "child-canceled", "child-ended"])
        XCTAssertEqual(layout.finishedFailures, 1)
    }

    func testY3IndentsMovingChildrenByDepth() throws {
        let agents = state(try decode(#"""
        {"agents": [
          {"id": "main", "status": "waiting"},
          {"id": "child-1", "depth": 1, "status": "running"},
          {"id": "child-2", "depth": 2, "status": "running"},
          {"id": "child-3", "depth": 3, "status": "running"},
          {"id": "child-4", "depth": 4, "status": "running"},
          {"id": "child-done", "depth": 3, "status": "done"}
        ], "order": ["main", "child-1", "child-2", "child-3", "child-4", "child-done"]}
        """#))
        let layout = agents.layout

        XCTAssertEqual(layout.main?.indent, 0)
        XCTAssertEqual(layout.running.map(\.indent), [0, 1, 2, 3])
        XCTAssertEqual(layout.finished.map(\.indent), [0])
    }

    func testY3CountsFailedFinishedChildren() throws {
        let agents = state(try decode(#"""
        {"agents": [
          {"id": "main", "status": "waiting"},
          {"id": "child-1", "depth": 1, "status": "failed"},
          {"id": "child-2", "depth": 1, "status": "failed"},
          {"id": "child-3", "depth": 1, "status": "done"},
          {"id": "child-4", "depth": 1, "status": "canceled"},
          {"id": "child-5", "depth": 1, "status": "ended"}
        ], "order": ["main", "child-1", "child-2", "child-3", "child-4", "child-5"]}
        """#))
        let layout = agents.layout

        XCTAssertEqual(layout.finished.count, 5)
        XCTAssertEqual(layout.finishedFailures, 2)
    }

    func testY3FinishedGroupIsEmptyWithoutFinishedChildren() throws {
        let agents = state(try decode(#"""
        {"agents": [
          {"id": "main", "status": "running"},
          {"id": "child-1", "depth": 1, "status": "running"}
        ], "order": ["main", "child-1"]}
        """#))
        let layout = agents.layout

        XCTAssertEqual(layout.running.map(\.id), ["child-1"])
        XCTAssertEqual(layout.finished, [])
        XCTAssertEqual(layout.finishedFailures, 0)
    }

    // MARK: - Y4 経過と「動きなし」

    func testY4ElapsedRunsFromStartToNow() {
        let child = OrchestrationAgent(
            id: "child-1",
            depth: 1,
            status: "running",
            startedAt: now.addingTimeInterval(-12 * 60 - 30)
        )
        XCTAssertEqual(child.elapsedText(now: now), "12分")

        let main = OrchestrationAgent(
            id: "main",
            status: "failed",
            startedAt: now.addingTimeInterval(-5 * 60)
        )
        XCTAssertEqual(main.elapsedText(now: now), "5分")
    }

    func testY4ElapsedStopsAtEndedAt() {
        let startedAt = now.addingTimeInterval(-20 * 60)
        let child = OrchestrationAgent(
            id: "child-1",
            depth: 1,
            status: "done",
            startedAt: startedAt,
            endedAt: startedAt.addingTimeInterval(8 * 60)
        )
        XCTAssertEqual(child.elapsedText(now: now), "8分")
    }

    func testY4ElapsedNegativeIsZero() {
        let future = OrchestrationAgent(
            id: "child-1",
            depth: 1,
            status: "running",
            startedAt: now.addingTimeInterval(5 * 60)
        )
        XCTAssertEqual(future.elapsedText(now: now), "0分")

        let endedBeforeStart = OrchestrationAgent(
            id: "child-2",
            depth: 1,
            status: "done",
            startedAt: now,
            endedAt: now.addingTimeInterval(-60)
        )
        XCTAssertEqual(endedBeforeStart.elapsedText(now: now), "0分")
    }

    func testY4ElapsedOmittedWithoutStartOrEnd() {
        let running = OrchestrationAgent(id: "child-1", depth: 1, status: "running")
        XCTAssertNil(running.elapsedText(now: now))

        let done = OrchestrationAgent(
            id: "child-2",
            depth: 1,
            status: "done",
            startedAt: now.addingTimeInterval(-60)
        )
        XCTAssertNil(done.elapsedText(now: now))
    }

    func testY4IdleAfterFiveMinutes() {
        let fiveMinutes = OrchestrationAgent(
            id: "child-1",
            depth: 1,
            status: "running",
            lastActivityAt: now.addingTimeInterval(-5 * 60),
            activity: "grep Panel"
        )
        XCTAssertEqual(fiveMinutes.activityText(now: now), "動きなし 5分")

        let eightMinutes = OrchestrationAgent(
            id: "child-2",
            depth: 1,
            status: "running",
            lastActivityAt: now.addingTimeInterval(-8 * 60),
            activity: "grep Panel"
        )
        XCTAssertEqual(eightMinutes.activityText(now: now), "動きなし 8分")

        let fourMinutes = OrchestrationAgent(
            id: "child-3",
            depth: 1,
            status: "running",
            lastActivityAt: now.addingTimeInterval(-4 * 60 - 59),
            activity: "grep Panel"
        )
        XCTAssertEqual(fourMinutes.activityText(now: now), "grep Panel")

        let waiting = OrchestrationAgent(
            id: "child-4",
            depth: 1,
            status: "waiting",
            lastActivityAt: now.addingTimeInterval(-10 * 60),
            activity: "順番待ち"
        )
        XCTAssertEqual(waiting.activityText(now: now), "順番待ち")

        let noActivity = OrchestrationAgent(
            id: "child-5",
            depth: 1,
            status: "running",
            lastActivityAt: now.addingTimeInterval(-5 * 60)
        )
        XCTAssertEqual(noActivity.activityText(now: now), "動きなし 5分")

        let negative = OrchestrationAgent(
            id: "child-6",
            depth: 1,
            status: "running",
            lastActivityAt: now.addingTimeInterval(60),
            activity: "grep Panel"
        )
        XCTAssertEqual(negative.activityText(now: now), "grep Panel")

        let nothing = OrchestrationAgent(id: "child-7", depth: 1, status: "running")
        XCTAssertNil(nothing.activityText(now: now))
    }

    func testY4CardTextHoldsStatusElapsedAndActivity() {
        let agent = OrchestrationAgent(
            id: "child-1",
            depth: 1,
            status: "running",
            startedAt: now.addingTimeInterval(-10 * 60),
            lastActivityAt: now.addingTimeInterval(-6 * 60),
            activity: "grep Panel"
        )
        XCTAssertEqual(agent.cardText(now: now), OrchestrationCardText(
            status: "作業中",
            elapsed: "10分",
            activity: "動きなし 6分"
        ))
    }

    func testY4StatusWords() {
        let words = [
            "running": "作業中",
            "waiting": "待機中",
            "canceling": "取消中",
            "done": "完了",
            "failed": "失敗",
            "canceled": "取消",
            "ended": "終了",
            "stopped": "停止",
            "unknown": "不明",
            "paused": "paused",
        ]
        for (status, word) in words {
            XCTAssertEqual(OrchestrationAgent(id: "test", status: status).statusWord, word)
        }
    }
}
