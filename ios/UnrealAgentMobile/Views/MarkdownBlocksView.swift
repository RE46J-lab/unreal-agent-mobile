//
//  MarkdownBlocksView.swift
//  UnrealAgentMobile
//

import SwiftUI

/// 本文をブロックごとに描く（仕様書 8章）。
///
/// 解析は `MarkdownBlocks` に任せ、ここでは受け取ったブロックを描くだけにする。
struct MarkdownBlocksView: View {
    let markdown: String
    /// 真なら、本文の中の URL を押せなくする（7.3。解析の側でリンクを外す）。
    var unsafeLinks = false

    var body: some View {
        let blocks = MarkdownBlocks.blocks(from: markdown, unsafeLinks: unsafeLinks)
        VStack(alignment: .leading, spacing: 8) {
            if blocks.isEmpty {
                // 解析できなかった本文は、そのまま文字で出す（8.1 の4）。
                if !markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(markdown)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                ForEach(blocks) { block in
                    MarkdownBlockView(block: block)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// ブロック1つを描く（仕様書 8.2）。
struct MarkdownBlockView: View {
    let block: MarkdownBlock

    var body: some View {
        switch block.kind {
        case .paragraph(let text):
            Text(text)
                .frame(maxWidth: .infinity, alignment: .leading)

        case .heading(let level, let text):
            Text(text)
                .font(Self.headingFont(level: level))
                .frame(maxWidth: .infinity, alignment: .leading)

        case .listItem(let depth, let ordered, let number, let text):
            MarkdownListItemView(depth: depth, ordered: ordered, number: number, text: text)

        case .codeBlock(_, let code):
            MarkdownCodeBlockView(code: code)

        case .table(let table):
            MarkdownTableView(table: table)

        case .quote(let blocks):
            MarkdownQuoteView(blocks: blocks)

        case .thematicBreak:
            Rectangle()
                .fill(Color.secondary.opacity(0.3))
                .frame(height: 1)
                .padding(.vertical, 4)

        case .image(let alt, let url):
            let text = Self.imageText(alt: alt, url: url)
            if !text.isEmpty {
                Text(text)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

        case .html(let html):
            Text(html)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// 見出しは太字で、段に応じて大きくする（8.2）。
    private static func headingFont(level: Int) -> Font {
        switch level {
        case 1:
            return .title.bold()
        case 2:
            return .title2.bold()
        case 3:
            return .title3.bold()
        case 4:
            return .headline.bold()
        case 5:
            return .subheadline.bold()
        default:
            return .footnote.bold()
        }
    }

    /// 画像は読み込まず、代わりの文字（なければ URL）を出す（8.2）。
    private static func imageText(alt: String, url: String?) -> String {
        if !alt.isEmpty {
            return alt
        }
        return url ?? ""
    }
}

/// 箇条書きか番号付きの1項目（8.2）。深さで字下げする。
private struct MarkdownListItemView: View {
    let depth: Int
    let ordered: Bool
    let number: Int?
    let text: AttributedString

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(marker)
                .font(.body.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 14, alignment: .trailing)
            Text(text)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, CGFloat(max(depth - 1, 0)) * 14)
    }

    private var marker: String {
        if ordered {
            return "\(number ?? 1)."
        }
        return depth.isMultiple(of: 2) ? "◦" : "•"
    }
}

/// コードブロックは等幅で、折り返さずに横へスクロールする（8.2）。
private struct MarkdownCodeBlockView: View {
    let code: String

    var body: some View {
        ScrollView(.horizontal, showsIndicators: true) {
            Text(code)
                .font(.system(.callout, design: .monospaced))
                .fixedSize(horizontal: true, vertical: false)
                .padding(10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// 表は格子に並べ、横へスクロールする（8.2）。
private struct MarkdownTableView: View {
    let table: MarkdownTable

    var body: some View {
        let columns = columnCount
        ScrollView(.horizontal, showsIndicators: true) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                if !table.header.isEmpty {
                    GridRow {
                        cells(table.header, columns: columns, isHeader: true)
                    }
                }
                ForEach(Array(table.rows.enumerated()), id: \.offset) { _, row in
                    GridRow {
                        cells(row, columns: columns, isHeader: false)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var columnCount: Int {
        max(table.header.count, table.rows.map(\.count).max() ?? 0)
    }

    @ViewBuilder
    private func cells(_ row: [AttributedString], columns: Int, isHeader: Bool) -> some View {
        ForEach(Array(0..<columns), id: \.self) { index in
            Text(index < row.count ? row[index] : AttributedString())
                .font(.subheadline)
                .fontWeight(isHeader ? .bold : .regular)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .overlay(Rectangle().strokeBorder(Color.secondary.opacity(0.3), lineWidth: 0.5))
        }
    }
}

/// 引用は左に縦の線を引く（8.2）。
private struct MarkdownQuoteView: View {
    let blocks: [MarkdownBlock]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(blocks) { block in
                MarkdownBlockView(block: block)
            }
        }
        .padding(.leading, 12)
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(Color.secondary.opacity(0.35))
                .frame(width: 3)
        }
    }
}
