//
//  MarkdownBlocks.swift
//  UnrealAgentMobile
//

import Foundation

/// 表の1つ分（仕様書 8.2）。
nonisolated struct MarkdownTable: Equatable, Sendable {
    var header: [AttributedString]
    var rows: [[AttributedString]]
}

/// 本文を分けたブロック1つ（仕様書 8.1、8.2）。
nonisolated struct MarkdownBlock: Identifiable, Equatable, Sendable {
    nonisolated enum Kind: Equatable, Sendable {
        case paragraph(AttributedString)
        case heading(level: Int, text: AttributedString)
        /// 箇条書きか番号付きの1項目。`depth` は 1 から。
        case listItem(depth: Int, ordered: Bool, number: Int?, text: AttributedString)
        case codeBlock(language: String?, code: String)
        case table(MarkdownTable)
        case quote([MarkdownBlock])
        case thematicBreak
        case image(alt: String, url: String?)
        case html(String)
    }

    var id: Int
    var kind: Kind
}

/// 本文をブロックの並びにする（仕様書 8章）。通信にも画面にも依存しない。
nonisolated enum MarkdownBlocks {

    static func blocks(from markdown: String, unsafeLinks: Bool) -> [MarkdownBlock] {
        guard markdown.contains(where: { !$0.isWhitespace }) else { return [] }

        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .full,
            failurePolicy: .returnPartiallyParsedIfPossible
        )
        // 解析が失敗したら、本文をそのまま文字で出す（8.1 の4）。
        guard let parsed = try? AttributedString(markdown: markdown, options: options) else {
            return numbered([MarkdownBlock(id: 0, kind: .paragraph(AttributedString(markdown)))])
        }

        return numbered(grouped(pieces(from: parsed, unsafeLinks: unsafeLinks), depth: 0))
    }

    // MARK: - 文字の並びを、区切り（presentationIntent）ごとに分ける

    /// 文字の並び1つ分（`presentationIntent` の run）。
    ///
    /// `kinds` と `identities` は、構成要素を**外側から内側へ**並べたもの。
    /// 構成要素がない並びは、HTML の塊（`blockHTML`）として扱う。
    private struct Piece {
        var text: AttributedString
        var kinds: [PresentationIntent.Kind]
        var identities: [Int]
        var imageURL: URL?

        var outerKind: PresentationIntent.Kind? { kinds.first }
        var outerIdentity: Int? { identities.first }

        /// 外側の入れ物を1段降りる。
        var stripped: Piece {
            var piece = self
            if !piece.kinds.isEmpty { piece.kinds.removeFirst() }
            if !piece.identities.isEmpty { piece.identities.removeFirst() }
            return piece
        }
    }

    private static func pieces(from parsed: AttributedString, unsafeLinks: Bool) -> [Piece] {
        parsed.runs.map { run in
            let imageURL = run.imageURL
            var text = AttributedString(parsed[run.range])
            // 画像は読み込まず、代わりの文字だけを残す（8.2）。
            if imageURL != nil { text.imageURL = nil }
            // `unsafeLinks` のときは、本文の中の URL を押せないようにする（7.3、M3）。
            if unsafeLinks { text.link = nil }
            let components = run.presentationIntent?.components.reversed() ?? []
            return Piece(
                text: text,
                kinds: components.map(\.kind),
                identities: components.map(\.identity),
                imageURL: imageURL
            )
        }
    }

    /// 同じ外側の構成要素が続く並びを、1つのまとまりにする。
    private static func splitByOuterComponent(_ pieces: [Piece]) -> [[Piece]] {
        var groups: [[Piece]] = []
        var current: [Piece] = []
        var currentIdentity: Int?
        for piece in pieces {
            if !current.isEmpty, piece.outerIdentity == currentIdentity {
                current.append(piece)
            } else {
                if !current.isEmpty { groups.append(current) }
                current = [piece]
                currentIdentity = piece.outerIdentity
            }
        }
        if !current.isEmpty { groups.append(current) }
        return groups
    }

    /// 段ごとのブロックを作る。`depth` は、いま入れ子になっている並びの数（箇条書きの深さ）。
    private static func grouped(_ pieces: [Piece], depth: Int) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        for group in splitByOuterComponent(pieces) {
            guard let outer = group.first?.outerKind else {
                // 構成要素のない並びは HTML の塊。そのまま文字で出す（8.2）。
                let text = group.map { String($0.text.characters) }.joined()
                blocks.append(MarkdownBlock(id: 0, kind: .html(trimmingTrailingNewlines(text))))
                continue
            }
            let inner = group.map(\.stripped)

            switch outer {
            case .paragraph:
                blocks += paragraphBlocks(group)

            case .header(let level):
                blocks.append(MarkdownBlock(id: 0, kind: .heading(level: level, text: joinedText(group))))

            case .codeBlock(let language):
                let code = group.map { String($0.text.characters) }.joined()
                blocks.append(MarkdownBlock(
                    id: 0,
                    kind: .codeBlock(language: language, code: trimmingTrailingNewlines(code))
                ))

            case .thematicBreak:
                // 本文に残る `⸻` は捨てる（8.2）。
                blocks.append(MarkdownBlock(id: 0, kind: .thematicBreak))

            case .blockQuote:
                blocks.append(MarkdownBlock(id: 0, kind: .quote(grouped(inner, depth: depth))))

            case .unorderedList, .orderedList:
                let ordered: Bool
                if case .orderedList = outer { ordered = true } else { ordered = false }
                blocks += listItemBlocks(
                    splitByOuterComponent(inner),
                    ordered: ordered,
                    depth: depth + 1
                )

            case .listItem:
                // 並びの外に単独で現れることはないが、来たら中身をそのまま並べる。
                blocks += grouped(inner, depth: depth)

            case .table(let columns):
                blocks.append(MarkdownBlock(id: 0, kind: .table(table(from: group, columns: columns))))

            case .tableHeaderRow, .tableRow, .tableCell:
                // 表の外に単独で現れることはない。読めた文字を段落として残す。
                blocks += paragraphBlocks(group)

            @unknown default:
                blocks += paragraphBlocks(group)
            }
        }
        return blocks
    }

    /// 段落1つ分。画像だけの段落は、画像のブロックにする（8.2）。
    private static func paragraphBlocks(_ group: [Piece]) -> [MarkdownBlock] {
        let images = group.filter { $0.imageURL != nil }
        let hasText = group.contains {
            $0.imageURL == nil && $0.text.characters.contains(where: { !$0.isWhitespace })
        }
        if !images.isEmpty, !hasText {
            return images.map { piece in
                var alt = String(piece.text.characters)
                // 代わりの文字がない画像は、置換文字（U+FFFC）1つになる。
                if alt == "\u{FFFC}" { alt = "" }
                return MarkdownBlock(id: 0, kind: .image(alt: alt, url: piece.imageURL?.absoluteString))
            }
        }
        return [MarkdownBlock(id: 0, kind: .paragraph(joinedText(group)))]
    }

    /// 箇条書き・番号付きの並びの項目。深さと番号を付ける（8.2）。
    private static func listItemBlocks(_ items: [[Piece]], ordered: Bool, depth: Int) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        for item in items {
            guard let outer = item.first?.outerKind, case .listItem(let ordinal) = outer else {
                blocks += grouped(item.map(\.stripped), depth: depth)
                continue
            }
            let content = grouped(item.map(\.stripped), depth: depth)
            for (offset, block) in content.enumerated() {
                if offset == 0, case .paragraph(let text) = block.kind {
                    blocks.append(MarkdownBlock(
                        id: 0,
                        kind: .listItem(
                            depth: depth,
                            ordered: ordered,
                            number: ordered ? ordinal : nil,
                            text: text
                        )
                    ))
                } else {
                    // 項目の中のコードブロックなどは、その形のまま並べる。
                    blocks.append(block)
                }
            }
        }
        return blocks
    }

    /// 表1つ分。セルを `columnIndex` で、行を `tableRow` で組み直す（8.2）。
    private static func table(from group: [Piece], columns: [PresentationIntent.TableColumn]) -> MarkdownTable {
        var header: [AttributedString] = []
        var rows: [[AttributedString]] = []
        var columnCount = columns.count

        for rowGroup in splitByOuterComponent(group.map(\.stripped)) {
            guard let row = rowGroup.first?.outerKind else { continue }
            var cells: [Int: AttributedString] = [:]
            for cellGroup in splitByOuterComponent(rowGroup.map(\.stripped)) {
                guard let cell = cellGroup.first?.outerKind, case .tableCell(let column) = cell else { continue }
                cells[column] = joinedText(cellGroup)
                columnCount = max(columnCount, column + 1)
            }
            let rowCells = (0..<columnCount).map { cells[$0] ?? AttributedString() }
            switch row {
            case .tableHeaderRow:
                if header.isEmpty { header = rowCells } else { rows.append(rowCells) }
            default:
                rows.append(rowCells)
            }
        }
        return MarkdownTable(header: header, rows: rows)
    }

    // MARK: - 小さな道具

    private static func joinedText(_ pieces: [Piece]) -> AttributedString {
        var text = AttributedString()
        for piece in pieces { text += piece.text }
        return text
    }

    /// コードブロックと HTML の本文の末尾に付く改行を落とす（表示だけの都合）。
    private static func trimmingTrailingNewlines(_ text: String) -> String {
        var trimmed = text
        while let last = trimmed.last, last == "\n" || last == "\r" {
            trimmed.removeLast()
        }
        return trimmed
    }

    /// 入れ子のブロックにも、本文の順で 0 から番号を振る。
    private static func numbered(_ blocks: [MarkdownBlock]) -> [MarkdownBlock] {
        var next = 0
        func walk(_ list: [MarkdownBlock]) -> [MarkdownBlock] {
            list.map { block in
                var numbered = block
                numbered.id = next
                next += 1
                if case .quote(let children) = block.kind {
                    numbered.kind = .quote(walk(children))
                }
                return numbered
            }
        }
        return walk(blocks)
    }
}
