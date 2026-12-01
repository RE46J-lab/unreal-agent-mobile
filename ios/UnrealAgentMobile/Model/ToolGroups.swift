//
//  ToolGroups.swift
//  UnrealAgentMobile
//

/// まとまり1つの中の、呼び出し1件（6.2、6.4）。
///
/// 詳細のシートは、`partID` と `index` で `GET /sessions/{id}/tools/{part}/{n}` を呼ぶ（6.4）。
nonisolated struct ToolGroupCall: Identifiable, Equatable, Sendable {
    /// 部品の ID（例: `t12.0`）。
    var partID: String
    /// その部品の `calls` の中の位置（0から）。
    var index: Int
    /// 名前。
    var name: String
    /// 対象。空なら省かれたもの。
    var target: String
    /// 状態。知らない値もそのまま持つ（5.1）。
    var status: String

    /// 呼び出しを見分ける ID。部品の ID と位置で決まる。
    var id: String {
        "\(partID).\(index)"
    }

    /// 動いている状態か（6.3 の1段目）。
    var isRunning: Bool {
        switch status {
        case "awaiting", "ready", "canceling", "approval":
            return true
        default:
            return false
        }
    }

    /// 終わった状態か（6.3 の1段目）。知らない状態は終わったものとして数えない。
    var isFinished: Bool {
        switch status {
        case "completed", "failed", "canceled":
            return true
        default:
            return false
        }
    }
}

/// まとまりの1段目の状態（6.3 の1段目）。
///
/// 印の SF Symbol と色は画面が決める。ここでは種類と、印の後ろに出す語だけを持つ。
nonisolated enum ToolGroupState: Equatable, Sendable {
    /// 動いている呼び出しがあり、その中に `approval` 以外がある。印は「実行中」のもの。
    case running
    /// 動いている呼び出しが `approval` だけ。印は「承認待ち」のもの。
    case approval
    /// 全部終わっていて、失敗がない。
    case completed
    /// 全部終わっていて、`failed` が `count` 件ある。
    case failed(count: Int)
    /// 全部終わっていて、`canceled` だけ。
    case canceled
    /// 知らない状態が残っている。動いているものとも、終わったものとも数えない（印は既定のもの）。
    case unknown

    /// 1段目に出す語（6.3）。印は enum から決める。
    ///
    /// 動いているものは、最後の呼び出しの名前と対象を出すので語を持たない。
    /// `failed` の ✗ と `completed` の ✓ は印なので、語には含めない。
    /// 知らない状態と、印だけで足りる完了のときも nil。
    var word: String? {
        switch self {
        case .running:
            return nil
        case .approval:
            return "承認待ち"
        case .completed:
            return nil
        case .failed(let count):
            return "\(count)件失敗"
        case .canceled:
            return "取消"
        case .unknown:
            return nil
        }
    }
}

/// 続く `tools` の部品をまとめたもの（6.2）。
nonisolated struct ToolGroup: Identifiable, Equatable, Sendable {
    /// まとまりの ID。最初の部品の ID に `g.` を付けたもの（6.2）。
    var id: String
    /// このまとまりに入った `tools` の部品の ID。並びの順。
    var partIDs: [String]
    /// 呼び出し。部品の順、その中の順（6.2）。
    var calls: [ToolGroupCall]

    /// 呼び出しの数の合計（6.2）。
    var count: Int {
        calls.count
    }

    /// 失敗した呼び出しの数（6.3 の1段目）。
    var failedCount: Int {
        calls.filter { $0.status == "failed" }.count
    }

    /// 動いている呼び出しのうち、最後の1件（6.3 の1段目）。なければ nil。
    var lastRunningCall: ToolGroupCall? {
        calls.last { $0.isRunning }
    }

    /// 1段目の状態（6.3 の1段目）。
    var state: ToolGroupState {
        let running = calls.filter { $0.isRunning }
        if !running.isEmpty {
            // 動いているものが `approval` だけなら「承認待ち」（6.3 の1段目）。
            return running.contains { $0.status != "approval" } ? .running : .approval
        }
        // 知らない状態は、終わったものとして数えない（6.3 の1段目）。
        guard calls.allSatisfy({ $0.isFinished }) else {
            return .unknown
        }
        let failed = failedCount
        if failed > 0 {
            return .failed(count: failed)
        }
        // canceled だけなら「取消」。完了が混じれば完了（印は ✓）（6.3 の1段目）。
        if !calls.isEmpty && calls.allSatisfy({ $0.status == "canceled" }) {
            return .canceled
        }
        return .completed
    }
}

/// 履歴の行1つ（6.2）。`tools` 以外の部品1つか、まとまり1つ。
nonisolated enum ToolGroupRow: Identifiable, Equatable, Sendable {
    /// `tools` 以外の部品1つ。
    case part(Part)
    /// 続く `tools` の部品のまとまり。
    case group(ToolGroup)

    /// 行を見分ける ID。部品はその部品の ID、まとまりはまとまりの ID（6.2）。
    var id: String {
        switch self {
        case .part(let part):
            return part.id
        case .group(let group):
            return group.id
        }
    }
}

/// `PartStore.history` の並びを、行の並びに直す（6.2）。
///
/// 画面にも通信にも依存しない。
nonisolated enum ToolGroups {
    /// 履歴の部品の並びを、行の並びに直す（6.2）。
    ///
    /// 続く `tools` の部品を1つのまとまりにし、`tools` 以外のすべての部品で区切る。
    static func rows(from history: [Part]) -> [ToolGroupRow] {
        var rows: [ToolGroupRow] = []
        var pending: [Part] = []

        func closeGroup() {
            guard !pending.isEmpty else {
                return
            }
            rows.append(.group(group(from: pending)))
            pending.removeAll()
        }

        for part in history {
            if part.kind == .tools {
                pending.append(part)
            } else {
                closeGroup()
                rows.append(.part(part))
            }
        }
        closeGroup()
        return rows
    }

    /// 部品の ID から、その部品を含む行の ID を返す（6.2 の戻す先）。
    ///
    /// `tools` 以外の部品はその部品の ID、まとまりはまとまりの ID を返す。
    /// どの行にも含まれないときは nil。
    static func rowID(containingPartID partID: String, in rows: [ToolGroupRow]) -> String? {
        for row in rows {
            switch row {
            case .part(let part):
                if part.id == partID {
                    return part.id
                }
            case .group(let group):
                if group.partIDs.contains(partID) {
                    return group.id
                }
            }
        }
        return nil
    }

    /// `tools` の部品の並びから、まとまり1つを作る（6.2）。
    private static func group(from parts: [Part]) -> ToolGroup {
        var calls: [ToolGroupCall] = []
        for part in parts {
            guard case .tools(let tools) = part.payload else {
                continue
            }
            for (index, call) in tools.calls.enumerated() {
                calls.append(
                    ToolGroupCall(
                        partID: part.id,
                        index: index,
                        name: call.name,
                        target: call.target,
                        status: call.status
                    )
                )
            }
        }
        return ToolGroup(id: "g." + (parts.first?.id ?? ""), partIDs: parts.map(\.id), calls: calls)
    }
}
