//
//  ChatStatusViews.swift
//  UnrealAgentMobile
//

import SwiftUI

/// 上部の副題。`status` の部品から作る（仕様書 7.4）。
///
/// 権限モード、モデル、動きの順に並べ、` · ` でつなぐ。
struct ChatStatusSummaryView: View {
    let status: StatusPart?

    var body: some View {
        if let status {
            let items = segments(for: status)
            HStack(alignment: .center, spacing: 3) {
                if !items.isEmpty {
                    join(items)
                }
                if status.busy {
                    if !items.isEmpty {
                        Text(" · ")
                    }
                    ProgressView()
                        .controlSize(.mini)
                    Text("作業中")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
    }

    private func segments(for status: StatusPart) -> [Text] {
        var items: [Text] = []
        if let mode = permissionModeLabel(status.permissionMode) {
            let text = Text(mode)
            items.append(
                status.permissionMode == "full_access" ? text.foregroundStyle(Color.orange) : text
            )
        }
        if let model = modelLabel(status.model) {
            items.append(Text(model))
        }
        return items
    }

    private func join(_ items: [Text]) -> Text {
        var result = Text("")
        for (index, item) in items.enumerated() {
            if index > 0 {
                result = result + Text(" · ")
            }
            result = result + item
        }
        return result
    }

    private func permissionModeLabel(_ mode: String?) -> String? {
        switch mode {
        case "read_only":
            return "Read Only"
        case "ask":
            return "Ask"
        case "full_access":
            return "Full Access"
        default:
            return nil
        }
    }

    private func modelLabel(_ model: ModelInfo?) -> String? {
        guard let model else {
            return nil
        }
        let candidates = [model.name, model.model].compactMap { $0 }.filter { !$0.isEmpty }
        guard let name = candidates.first else {
            return nil
        }
        if let effort = model.effort, !effort.isEmpty {
            return "\(name) · \(effort)"
        }
        return name
    }
}

/// 帯。必要なときだけ出す（仕様書 7.2、7.4、12.4）。
struct ChatStatusBannerView: View {
    let status: StatusPart?
    let connection: ChatSession.Connection
    let onRetry: () -> Void

    var body: some View {
        let rows = bands
        if !rows.isEmpty {
            VStack(spacing: 6) {
                ForEach(rows) { band in
                    bandRow(band)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
    }

    private struct Band: Identifiable {
        enum Style {
            case information
            case warning
        }

        let id: Int
        let text: String
        let style: Style
        let showsRetry: Bool
    }

    /// 上から、ブリッジとの接続（12.4）、Host との接続、停止、失敗（7.4）。
    private var bands: [Band] {
        var result: [Band] = []
        switch connection {
        case .connected:
            break
        case .reconnecting:
            result.append(
                Band(
                    id: result.count,
                    text: "ブリッジにつなぎ直しています",
                    style: .information,
                    showsRetry: false
                )
            )
        case .stopped(let message):
            result.append(
                Band(id: result.count, text: message, style: .warning, showsRetry: true)
            )
        }
        if let status {
            if !status.connected {
                result.append(
                    Band(
                        id: result.count,
                        text: "PC の Host とつながっていません",
                        style: .warning,
                        showsRetry: false
                    )
                )
            }
            if !status.running {
                result.append(
                    Band(id: result.count, text: "停止しています", style: .warning, showsRetry: false)
                )
            }
            if let failure = status.failure, !failure.isEmpty {
                result.append(
                    Band(id: result.count, text: failure, style: .warning, showsRetry: false)
                )
            }
        }
        return result
    }

    private func bandRow(_ band: Band) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(
                systemName: band.style == .warning
                    ? "exclamationmark.triangle.fill"
                    : "arrow.triangle.2.circlepath"
            )
            .font(.caption2)
            Text(band.text)
                .font(.caption)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            if band.showsRetry {
                Button("もう一度", action: onRetry)
                    .font(.caption)
                    .buttonStyle(.bordered)
            }
        }
        .foregroundStyle(color(for: band.style))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(color(for: band.style).opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }

    private func color(for style: Band.Style) -> Color {
        style == .warning ? .orange : .secondary
    }
}
