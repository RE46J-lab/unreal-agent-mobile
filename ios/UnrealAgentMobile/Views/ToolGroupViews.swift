//
//  ToolGroupViews.swift
//  UnrealAgentMobile
//

import SwiftUI

/// まとまりを開いているかどうか（6.2）。
///
/// まとまりの ID ごとに持つ。初めは、どれも畳んでおく。
nonisolated struct ToolGroupOpenState: Equatable, Sendable {
    /// 開いているまとまりの ID。
    private(set) var openIDs: Set<String> = []

    init() {}

    /// まとまりが開いているか（6.2）。
    func isOpen(_ groupID: String) -> Bool {
        openIDs.contains(groupID)
    }

    /// まとまりの開閉を入れ替える（6.2）。
    mutating func toggle(_ groupID: String) {
        if openIDs.contains(groupID) {
            openIDs.remove(groupID)
        } else {
            openIDs.insert(groupID)
        }
    }
}

/// 詳細のシートの宛先（6.3、6.4）。
///
/// `GET /sessions/{id}/tools/{part}/{n}` に渡す、部品の ID と、その中の位置。
nonisolated struct ToolDetailTarget: Identifiable, Equatable, Sendable {
    var partID: String
    var index: Int

    /// 宛先を見分ける ID。
    var id: String {
        "\(partID).\(index)"
    }

    init(partID: String, index: Int) {
        self.partID = partID
        self.index = index
    }

    /// 2段目の呼び出しから作る（6.3）。
    init(call: ToolGroupCall) {
        self.init(partID: call.partID, index: call.index)
    }
}

/// まとまりの1段目の文言（6.3）。
nonisolated struct ToolGroupHeader: Equatable, Sendable {
    /// 状態。
    var state: ToolGroupState
    /// 「ツール実行 <数>件」。
    var title: String
    /// 動いている呼び出しのうち、最後の1件（6.3）。
    var runningCall: ToolGroupCall?
    /// 状態の語（6.3）。
    var word: String?

    init(group: ToolGroup) {
        self.state = group.state
        self.title = "ツール実行 \(group.count)件"
        self.runningCall = group.lastRunningCall
        self.word = group.state.word
    }
}

/// まとまりの1段目の印と色（6.3）。
nonisolated enum ToolGroupStyle {
    /// 状態の印。
    static func symbol(for state: ToolGroupState) -> String {
        switch state {
        case .running:
            return "arrow.triangle.2.circlepath"
        case .approval:
            return "hand.raised"
        case .completed:
            return "checkmark"
        case .failed:
            return "xmark"
        case .canceled:
            return "minus.circle"
        case .unknown:
            return "circle.dashed"
        }
    }

    /// 印と状態の語の色。
    static func color(for state: ToolGroupState) -> Color {
        switch state {
        case .running:
            return .accentColor
        case .approval:
            return .orange
        case .completed:
            return .green
        case .failed:
            return .red
        case .canceled:
            return .secondary
        case .unknown:
            return .secondary
        }
    }
}

/// 履歴のまとまり1つ（6.3）。
///
/// 1段目を押すと開閉し、開いた2段目の行を押すと詳細のシートを出す。
/// 押下は呼び出し側（`ChatView`）の合図にする。
struct ToolGroupView: View {
    let group: ToolGroup
    /// 開いているか。
    let isOpen: Bool
    /// 1段目を押した。
    var onToggle: () -> Void
    /// 2段目の行を押した。
    var onOpenDetail: (ToolDetailTarget) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ToolGroupHeaderRow(group: group, onTap: onToggle)
            if isOpen {
                ForEach(group.calls) { call in
                    ToolGroupCallRow(call: call) {
                        onOpenDetail(ToolDetailTarget(call: call))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// まとまりの1段目（6.3）。
struct ToolGroupHeaderRow: View {
    let group: ToolGroup
    var onTap: () -> Void

    private var header: ToolGroupHeader {
        ToolGroupHeader(group: group)
    }

    var body: some View {
        Button(action: onTap) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: ToolGroupStyle.symbol(for: header.state))
                    .font(.caption2)
                    .foregroundStyle(ToolGroupStyle.color(for: header.state))
                Text(header.title)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                if let call = header.runningCall {
                    Text(call.name)
                        .font(.caption)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .layoutPriority(1)
                    if !call.target.isEmpty {
                        Text(call.target)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                Spacer(minLength: 4)
                if let word = header.word {
                    Text(word)
                        .font(.caption2)
                        .foregroundStyle(ToolGroupStyle.color(for: header.state))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// まとまりの2段目。呼び出し1件を1行で出す（6.3）。
struct ToolGroupCallRow: View {
    let call: ToolGroupCall
    var onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: ToolCallStyle.symbol(for: call.status))
                    .font(.caption2)
                    .foregroundStyle(ToolCallStyle.color(for: call.status))
                Text(call.name)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .layoutPriority(1)
                if !call.target.isEmpty {
                    Text(call.target)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 4)
                Text(ToolCallStyle.label(for: call.status))
                    .font(.caption2)
                    .foregroundStyle(ToolCallStyle.color(for: call.status))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
