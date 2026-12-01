//
//  ToolDetailView.swift
//  UnrealAgentMobile
//

import SwiftUI

/// ツールの呼び出し1件の詳細のシート（仕様書 6.4）。
///
/// 開いたら1回だけ読み、読み直しは「もう一度」のボタンだけで行う（6.4）。
struct ToolDetailView: View {
    let session: ChatSession
    let target: ToolDetailTarget

    @State private var model: ToolDetailModel

    init(session: ChatSession, target: ToolDetailTarget) {
        self.session = session
        self.target = target
        _model = State(
            initialValue: ToolDetailModel(
                client: session.client,
                sessionID: session.id,
                partID: target.partID,
                index: target.index
            )
        )
    }

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 12) {
                phaseContent
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .task {
            await model.load()
        }
    }

    /// 読み込み中、失敗、読めた、の3つ（6.4）。
    @ViewBuilder
    private var phaseContent: some View {
        switch model.phase {
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 8)
        case .failed(let message):
            Text(message)
                .font(.callout)
                .foregroundStyle(.red)
                .multilineTextAlignment(.leading)
            Button("もう一度") {
                Task {
                    await model.retry()
                }
            }
            .buttonStyle(.bordered)
        case .loaded(let detail):
            loadedContent(detail)
        }
    }

    /// 題、状態の語、理由、ブロック（6.4）。
    private func loadedContent(_ detail: ToolDetail) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(detail.name)
                    .font(.headline)
                if !detail.target.isEmpty {
                    Text(detail.target)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Text(ToolCallStyle.label(for: detail.status))
                    .font(.caption)
                    .foregroundStyle(ToolCallStyle.color(for: detail.status))
            }
            if let reason = detail.reason, !reason.isEmpty {
                Text(reason)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.leading)
            }
            if detail.blocks.isEmpty {
                Text("出力なし")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(detail.blocks.enumerated()), id: \.offset) { _, block in
                    blockView(block)
                }
            }
        }
    }

    /// ブロック1つ。題、本文の順（6.4）。
    private func blockView(_ block: ToolBlock) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if !block.title.isEmpty {
                Text(block.title)
                    .font(.caption.weight(.semibold))
            }
            switch block.kind {
            case .diff:
                diffBody(block.text)
            case .text:
                textBody(block.text)
            }
            if block.truncated {
                Text("一部を省略しました")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 本文。等幅で、折り返さず、横にスクロールする（6.4）。
    private func textBody(_ text: String) -> some View {
        ScrollView(.horizontal) {
            Text(text)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    /// `diff` の本文。`-` の行と `+` の行の色を分ける（6.4）。
    private func diffBody(_ text: String) -> some View {
        ScrollView(.horizontal) {
            diffText(text)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    private func diffText(_ text: String) -> Text {
        let lines = text.components(separatedBy: "\n")
        return lines.enumerated().reduce(Text("")) { result, item in
            let (index, line) = item
            let end = index == lines.count - 1 ? "" : "\n"
            return result + Text(line + end).foregroundStyle(diffColor(line))
        }
    }

    private func diffColor(_ line: String) -> Color {
        if line.hasPrefix("-") {
            return .red
        }
        if line.hasPrefix("+") {
            return .green
        }
        return .primary
    }
}
