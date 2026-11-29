//
//  PartRowViews.swift
//  UnrealAgentMobile
//

import SwiftUI

/// 部品1つを表示する（仕様書 7.3）。
///
/// `you` と `agent` の `message` だけ、長押しで「コピー」「共有」を出す（12.6）。
struct PartRowView: View {
    let part: Part
    /// 長押しのメニューを出す部品か（12.6）。
    var canExport = false
    var onCopy: (() -> Void)?
    var onShare: (() -> Void)?

    var body: some View {
        if canExport {
            row
                .contextMenu {
                    Button("コピー") {
                        onCopy?()
                    }
                    Button("共有") {
                        onShare?()
                    }
                }
        } else {
            row
        }
    }

    /// 中身（7.3）。長押しを付けても、表示は変えない。
    @ViewBuilder
    private var row: some View {
        switch part.payload {
        case .message(let message):
            MessagePartRow(message: message)
        case .tools(let tools):
            ToolsPartRow(tools: tools)
        case .approval(let approval):
            ApprovalPartRow(approval: approval)
        case .draft(let draft):
            DraftPartRow(draft: draft)
        case .status:
            EmptyView()
        case .unknown:
            UnknownPartRow(fallback: part.fallback)
        }
    }
}

/// `message`（7.3）。役ごとに形を変える。
struct MessagePartRow: View {
    let message: MessagePart

    var body: some View {
        switch message.role {
        case "you":
            youRow
        case "peer":
            peerRow
        case "host":
            hostRow
        case "error":
            errorRow
        default:
            agentRow
        }
    }

    /// 右寄せの吹き出し。本文はそのまま文字で出す（7.3）。
    private var youRow: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 40)
            VStack(alignment: .trailing, spacing: 4) {
                Text(message.text)
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(
                        Color.accentColor.opacity(0.15),
                        in: RoundedRectangle(cornerRadius: 14)
                    )
                if message.clipped {
                    clippedNote
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    /// 左寄せ、画面の幅いっぱい。本文は Markdown で出す（7.3、8章）。
    private var agentRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            MarkdownBlocksView(markdown: message.text, unsafeLinks: message.unsafeLinks)
            if message.clipped {
                clippedNote
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// `agent` と同じ形で、上に送り主を小さく出す（7.3）。
    private var peerRow: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let sender = senderLabel {
                Text(sender)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            MarkdownBlocksView(markdown: message.text, unsafeLinks: message.unsafeLinks)
            if message.clipped {
                clippedNote
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 中央に小さく、薄い色で（7.3）。
    private var hostRow: some View {
        VStack(spacing: 2) {
            Text(message.text)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if message.clipped {
                clippedNote
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }

    /// 枠付きの警告の色で。`code` があれば本文の下に小さく出す（7.3）。
    private var errorRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(message.text)
                .font(.callout)
                .foregroundStyle(.red)
                .multilineTextAlignment(.leading)
            if let code = message.code, !code.isEmpty {
                Text(code)
                    .font(.caption2)
                    .monospaced()
                    .foregroundStyle(.secondary)
            }
            if message.clipped {
                clippedNote
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.red.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.red.opacity(0.4), lineWidth: 1)
        )
    }

    private var senderLabel: String? {
        let parts = [message.peerKind, message.peerId]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
        if parts.isEmpty {
            return nil
        }
        return parts.joined(separator: " · ")
    }

    private var clippedNote: some View {
        Text("表示を省略しました。全文は PC の履歴に残っています")
            .font(.caption2)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.leading)
    }
}

/// `tools`。呼び出し1件を1行で出す（7.3）。
struct ToolsPartRow: View {
    let tools: ToolsPart

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(tools.calls.enumerated()), id: \.offset) { _, call in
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
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// `tools` の状態の印と文言（7.3）。
enum ToolCallStyle {
    static func label(for status: String) -> String {
        switch status {
        case "awaiting":
            return "待機中"
        case "ready":
            return "実行中"
        case "canceling":
            return "取消中"
        case "completed":
            return "完了"
        case "failed":
            return "失敗"
        case "canceled":
            return "取消"
        default:
            return status
        }
    }

    static func symbol(for status: String) -> String {
        switch status {
        case "awaiting":
            return "clock"
        case "ready":
            return "arrow.triangle.2.circlepath"
        case "canceling":
            return "stop.circle"
        case "completed":
            return "checkmark.circle.fill"
        case "failed":
            return "xmark.octagon.fill"
        case "canceled":
            return "minus.circle"
        default:
            return "circle.dashed"
        }
    }

    static func color(for status: String) -> Color {
        switch status {
        case "ready":
            return .accentColor
        case "canceling":
            return .orange
        case "completed":
            return .green
        case "failed":
            return .red
        default:
            return .secondary
        }
    }
}

/// `approval`。カードで出す（仕様書 10.1）。
///
/// 「許可」と「拒否」を、許可を先に並べる。`caution` があれば、ボタンの上に警告の色で出す。
/// 決定を送っている間は、2つのボタンを押せない。カードは、ストリームで消えるまで出し続ける。
struct ApprovalPartRow: View {
    let approval: ApprovalPart
    /// この操作の決定を送っている（10.1）。
    var isDeciding = false
    /// 「許可」なら真、「拒否」なら偽（10.1）。
    var onDecide: (Bool) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "hand.raised.fill")
                    .font(.caption)
                Text(approval.tool)
                    .font(.subheadline.weight(.semibold))
            }
            if !approval.scope.isEmpty {
                Text("対象: \(approval.scope)")
                    .font(.callout)
                    .multilineTextAlignment(.leading)
            }
            if let deadline = approval.deadline, !deadline.isEmpty {
                Text("期限: \(deadline)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let caution = stage5ApprovalCaution(approval.caution) {
                Text(caution)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.leading)
            }
            HStack(spacing: 8) {
                Button("許可") {
                    onDecide(true)
                }
                .buttonStyle(.borderedProminent)
                .disabled(isDeciding)
                Button("拒否") {
                    onDecide(false)
                }
                .buttonStyle(.bordered)
                .disabled(isDeciding)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color.orange.opacity(0.35), lineWidth: 1)
        )
    }
}

/// 承認カードに出す警告の文（仕様書 10.1）。
///
/// `caution` があればそのまま返し、なければ nil。ツールの名前では出し分けない（8.1）。
nonisolated func stage5ApprovalCaution(_ caution: String?) -> String? {
    guard let caution, !caution.isEmpty else {
        return nil
    }
    return caution
}

/// `draft`。`agent` と同じ形で薄い色。末尾に「作成中」の印（7.3）。
struct DraftPartRow: View {
    let draft: DraftPart

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            MarkdownBlocksView(markdown: draft.text)
                .foregroundStyle(.secondary)
            HStack(spacing: 4) {
                ProgressView()
                    .controlSize(.mini)
                Text("作成中")
                    .font(.caption2)
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 知らない種類の部品（7.3）。`fallback` があれば host と同じ形で出し、なければ出さない。
struct UnknownPartRow: View {
    let fallback: String?

    var body: some View {
        if let fallback, !fallback.isEmpty {
            Text(fallback)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, alignment: .center)
        }
    }
}
