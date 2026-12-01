//
//  OrchestrationView.swift
//  UnrealAgentMobile
//

import SwiftUI

/// オーケストレーションの画面（仕様書 6.2）。
///
/// 上から、メインのカード、動いている子のカード、「終わった子」のまとまりの順に出す。
/// 並びは `agents.layout` の `order` のまま。カードを押すと、操作と終了報告をその場で開く。
struct OrchestrationView: View {
    /// 並び・状態の語・経過・動きなしは、ここから取る（6.2）。
    let agents: OrchestrationAgents
    /// 出す文言（6.3）。nil なら出さない。
    let notice: String?
    /// 「もう一度」を出すか（6.3）。
    let showsRetry: Bool
    /// 「もう一度」を押したときに呼ぶ（6.3）。
    let onRetry: () -> Void

    /// 開いているカードの ID（6.2）。開閉は画面が持つ。
    @State private var openCards: Set<String> = []
    /// 「終わった子」のまとまりを開いているか（6.2）。はじめは畳んでおく。
    @State private var showsFinished = false

    /// 字下げの1段の幅（6.2）。
    private static let indentWidth: CGFloat = 16

    var body: some View {
        // 経過は1分ごとに更新する（6.2）。仕組みは画面の中に閉じる。
        TimelineView(.everyMinute) { context in
            content(now: context.date)
        }
    }

    /// 本体。上から、通知、メイン、動いている子、終わった子のまとまり（6.2）。
    private func content(now: Date) -> some View {
        let layout = agents.layout
        return ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 12) {
                noticeBanner
                if let main = layout.main {
                    cardRow(main, now: now)
                }
                children(layout, now: now)
                if agents.hidden >= 1 {
                    Text("ほか \(agents.hidden)件は表示していません")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }

    /// 通知の帯（6.3）。`notice` がなければ出さない。
    @ViewBuilder
    private var noticeBanner: some View {
        if let notice, !notice.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption2)
                Text(notice)
                    .font(.caption)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if showsRetry {
                    Button("もう一度", action: onRetry)
                        .font(.caption)
                        .buttonStyle(.bordered)
                }
            }
            .foregroundStyle(.orange)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    /// メインの下（6.2）。読み込み中と子なしの文言もここに出す。
    @ViewBuilder
    private func children(_ layout: OrchestrationLayout, now: Date) -> some View {
        if !agents.loaded {
            placeholder("子エージェントを読み込んでいます")
        } else if layout.running.isEmpty && layout.finished.isEmpty {
            placeholder("子エージェントはいません")
        } else {
            ForEach(layout.running) { card in
                cardRow(card, now: now)
            }
            if !layout.finished.isEmpty {
                finishedGroup(layout, now: now)
            }
        }
    }

    /// 読み込み中と子なしの文言（6.2）。
    private func placeholder(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.vertical, 12)
    }

    /// 「終わった子」のまとまり（6.2）。畳んでおき、押すとカードを並べる。
    @ViewBuilder
    private func finishedGroup(_ layout: OrchestrationLayout, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                showsFinished.toggle()
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: showsFinished ? "chevron.down" : "chevron.right")
                        .font(.caption2)
                    Text(finishedTitle(layout))
                        .font(.callout)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showsFinished {
                ForEach(layout.finished) { card in
                    cardRow(card, now: now)
                }
            }
        }
    }

    /// 「終わった子 N件（失敗 M件）」（6.2）。失敗がなければ、かっこを省く。
    private func finishedTitle(_ layout: OrchestrationLayout) -> String {
        let title = "終わった子 \(layout.finished.count)件"
        if layout.finishedFailures > 0 {
            return title + "（失敗 \(layout.finishedFailures)件）"
        }
        return title
    }

    /// カード1枚（6.2）。
    ///
    /// 題、状態の語、経過、モデル、いまの作業を出す。押すと、その場で開いて
    /// 操作の一覧と終了報告を出す。どちらもないカードは押せない。
    private func cardRow(_ card: OrchestrationCard, now: Date) -> some View {
        let agent = card.agent
        // 状態の語・経過・動きなしの文は、`OrchestrationAgent` の値をそのまま使う（6.2）。
        let text = agent.cardText(now: now)
        let isOpen = openCards.contains(card.id)
        let canOpen = !agent.operations.isEmpty || agent.finish != nil

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(agent.label)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(text.status)
                    .font(.caption)
                    .foregroundStyle(agent.status == "failed" ? Color.red : Color.secondary)
                    .lineLimit(1)
                if let elapsed = text.elapsed {
                    Text(elapsed)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            if let model = modelText(agent.model) {
                Text(model)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if let activity = text.activity {
                Text(activity)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            if isOpen {
                Divider()
                if !agent.operations.isEmpty {
                    operationRows(agent.operations)
                }
                if let finish = agent.finish {
                    finishReport(finish)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .padding(.leading, CGFloat(card.indent) * Self.indentWidth)
        .contentShape(Rectangle())
        .onTapGesture {
            guard canOpen else {
                return
            }
            if isOpen {
                openCards.remove(card.id)
            } else {
                openCards.insert(card.id)
            }
        }
    }

    /// モデルの名前か ID と、あれば推論の深さ（6.2）。
    private func modelText(_ model: ModelInfo?) -> String? {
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

    /// 操作の一覧（6.2）。`tools` の行と同じ形にする。
    private func operationRows(_ operations: [OrchestrationOperation]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(operations.enumerated()), id: \.offset) { _, operation in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: ToolCallStyle.symbol(for: operation.status))
                        .font(.caption2)
                        .foregroundStyle(ToolCallStyle.color(for: operation.status))
                    Text(operation.name)
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                        .layoutPriority(1)
                    if !operation.target.isEmpty {
                        Text(operation.target)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 4)
                    Text(ToolCallStyle.label(for: operation.status))
                        .font(.caption2)
                        .foregroundStyle(ToolCallStyle.color(for: operation.status))
                }
            }
        }
    }

    /// 終了報告（6.2）。要約、変更したファイル、テスト、支障。
    private func finishReport(_ finish: OrchestrationFinish) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if !finish.summary.isEmpty {
                reportSection("要約") {
                    Text(finish.summary)
                        .font(.caption)
                        .multilineTextAlignment(.leading)
                }
            }
            if !finish.changedFiles.isEmpty {
                reportSection("変更したファイル") {
                    ForEach(Array(finish.changedFiles.enumerated()), id: \.offset) { _, file in
                        Text("・\(file)")
                            .font(.system(.caption, design: .monospaced))
                            .multilineTextAlignment(.leading)
                    }
                }
            }
            if !finish.tests.isEmpty {
                reportSection("テスト") {
                    ForEach(Array(finish.tests.enumerated()), id: \.offset) { _, test in
                        Text("・\(test)")
                            .font(.caption)
                            .multilineTextAlignment(.leading)
                    }
                }
            }
            if !finish.blockers.isEmpty {
                reportSection("支障") {
                    ForEach(Array(finish.blockers.enumerated()), id: \.offset) { _, blocker in
                        Text("・\(blocker)")
                            .font(.caption)
                            .multilineTextAlignment(.leading)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 終了報告の1項目（6.2）。
    private func reportSection<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            content()
        }
    }
}
