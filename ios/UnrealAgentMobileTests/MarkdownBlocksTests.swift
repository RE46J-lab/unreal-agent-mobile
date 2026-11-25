//
//  MarkdownBlocksTests.swift
//  UnrealAgentMobileTests
//

import Foundation
import Testing
@testable import UnrealAgentMobile

/// 本文をブロックに分ける（仕様書 8章、15.5 の M1〜M4）。
struct MarkdownBlocksTests {

    // MARK: - M1

    @Test func M1_splitsDocumentIntoBlocks() {
        let document = """
        Intro paragraph.

        # Heading 1
        ## Heading 2
        ### Heading 3
        #### Heading 4
        ##### Heading 5
        ###### Heading 6

        - bullet one
        - bullet two
          - nested bullet
            1. deep ordered one
            2. deep ordered two

        1. ordered one
        2. ordered two

        ```swift
        let x = 1
        print(x)
        ```

        | Name | Value |
        | --- | --- |
        | a | 1 |
        | b | 2 |

        > quoted line

        ---

        Tail paragraph.
        """

        let blocks = MarkdownBlocks.blocks(from: document, unsafeLinks: false)

        #expect(summarize(blocks) == [
            "paragraph:Intro paragraph.",
            "heading(1):Heading 1",
            "heading(2):Heading 2",
            "heading(3):Heading 3",
            "heading(4):Heading 4",
            "heading(5):Heading 5",
            "heading(6):Heading 6",
            "listItem(1,bullet,-):bullet one",
            "listItem(1,bullet,-):bullet two",
            "listItem(2,bullet,-):nested bullet",
            "listItem(3,ordered,1):deep ordered one",
            "listItem(3,ordered,2):deep ordered two",
            "listItem(1,ordered,1):ordered one",
            "listItem(1,ordered,2):ordered two",
            "codeBlock(swift):let x = 1\nprint(x)",
            "table[Name|Value][a|1][b|2]",
            "quote{paragraph:quoted line}",
            "thematicBreak",
            "paragraph:Tail paragraph.",
        ])

        // 画面が `ForEach` で並べられるように、入れ子を含めて ID が重ならない。
        let ids = allIDs(blocks)
        #expect(ids.count == Set(ids).count)
    }

    // MARK: - M2

    @Test func M2_keepsInlineAttributesInParagraph() throws {
        let markdown = "Plain **bold** then *italic* then `code` then [link](https://example.com/x) then ~~gone~~."

        let blocks = MarkdownBlocks.blocks(from: markdown, unsafeLinks: false)
        #expect(blocks.count == 1)

        let block = try #require(blocks.first)
        guard case .paragraph(let text) = block.kind else {
            Issue.record("段落になっていない: \(block.kind)")
            return
        }

        // 記号は消え、文字だけが残る。
        #expect(String(text.characters) == "Plain bold then italic then code then link then gone.")

        let runs = inlineRuns(text)

        let bold = try #require(runs.first(where: { $0.text == "bold" }))
        #expect(bold.intent?.contains(.stronglyEmphasized) == true)

        let italic = try #require(runs.first(where: { $0.text == "italic" }))
        #expect(italic.intent?.contains(.emphasized) == true)

        let code = try #require(runs.first(where: { $0.text == "code" }))
        #expect(code.intent?.contains(.code) == true)

        let link = try #require(runs.first(where: { $0.text == "link" }))
        #expect(link.link == URL(string: "https://example.com/x"))

        let struck = try #require(runs.first(where: { $0.text == "gone" }))
        #expect(struck.intent?.contains(.strikethrough) == true)
    }

    // MARK: - M3

    @Test func M3_unsafeLinksDropsLinkAttributes() throws {
        let markdown = "**bold** [link](https://example.com/md) and https://example.com/bare"

        let unsafe = MarkdownBlocks.blocks(from: markdown, unsafeLinks: true)
        // 押せる URL が1つも残らない（Markdown のリンクも、本文の中の裸の URL も）。
        #expect(links(in: unsafe).isEmpty)
        // 文字は失われない。
        #expect(summarize(unsafe) == ["paragraph:bold link and https://example.com/bare"])

        let block = try #require(unsafe.first)
        guard case .paragraph(let text) = block.kind else {
            Issue.record("段落になっていない: \(block.kind)")
            return
        }
        // 太字は残る。
        #expect(inlineRuns(text).contains(where: { $0.text == "bold" && $0.intent?.contains(.stronglyEmphasized) == true }))

        // 比べるため、`unsafeLinks` でないときは2つとも残る。
        let safe = MarkdownBlocks.blocks(from: markdown, unsafeLinks: false)
        #expect(links(in: safe).count == 2)
    }

    // MARK: - M4

    @Test func M4_partialMarkdownDoesNotFail() {
        // 閉じていないコードブロック（`draft` の途中）。
        let unclosedCode = """
        Some text before.

        ```swift
        let y = 2
        """
        #expect(summarize(MarkdownBlocks.blocks(from: unclosedCode, unsafeLinks: false)) == [
            "paragraph:Some text before.",
            "codeBlock(swift):let y = 2",
        ])

        // 本体の行がない表。
        #expect(summarize(MarkdownBlocks.blocks(from: "| a | b |\n| --- | --- |\n", unsafeLinks: false)) == [
            "table[a|b]",
        ])

        // 閉じていない強調。
        let unclosedBold = MarkdownBlocks.blocks(from: "**unclosed bold", unsafeLinks: false)
        #expect(unclosedBold.count == 1)
        if case .paragraph(let text) = unclosedBold.first?.kind {
            #expect(String(text.characters).contains("unclosed bold"))
        } else {
            Issue.record("段落になっていない: \(String(describing: unclosedBold.first?.kind))")
        }

        // 空の本文。
        #expect(MarkdownBlocks.blocks(from: "", unsafeLinks: false).isEmpty)
        #expect(MarkdownBlocks.blocks(from: "   \n\n", unsafeLinks: false).isEmpty)
    }
}

// MARK: - 確かめるための道具

/// ブロックの並びを、目で読める1行ずつにする。
private func summarize(_ blocks: [MarkdownBlock]) -> [String] {
    blocks.map { block in
        switch block.kind {
        case .paragraph(let text):
            return "paragraph:\(plain(text))"
        case .heading(let level, let text):
            return "heading(\(level)):\(plain(text))"
        case .listItem(let depth, let ordered, let number, let text):
            let marker = ordered ? String(number ?? -1) : "-"
            return "listItem(\(depth),\(ordered ? "ordered" : "bullet"),\(marker)):\(plain(text))"
        case .codeBlock(let language, let code):
            return "codeBlock(\(language ?? "-")):\(code)"
        case .table(let table):
            let header = table.header.map(plain).joined(separator: "|")
            let rows = table.rows.map { $0.map(plain).joined(separator: "|") }
            return "table[\(header)]" + rows.map { "[\($0)]" }.joined()
        case .quote(let children):
            return "quote{" + summarize(children).joined(separator: " / ") + "}"
        case .thematicBreak:
            return "thematicBreak"
        case .image(let alt, let url):
            return "image(\(alt)|\(url ?? "-"))"
        case .html(let html):
            return "html:\(html)"
        }
    }
}

private func plain(_ text: AttributedString) -> String {
    String(text.characters)
}

private struct InlineRun {
    var text: String
    var intent: InlinePresentationIntent?
    var link: URL?
}

private func inlineRuns(_ text: AttributedString) -> [InlineRun] {
    text.runs.map { run in
        InlineRun(
            text: String(text[run.range].characters),
            intent: run.inlinePresentationIntent,
            link: run.link
        )
    }
}

private func links(in blocks: [MarkdownBlock]) -> [URL] {
    blocks.flatMap { block -> [URL] in
        switch block.kind {
        case .paragraph(let text):
            return links(in: text)
        case .heading(_, let text):
            return links(in: text)
        case .listItem(_, _, _, let text):
            return links(in: text)
        case .table(let table):
            return (table.header + table.rows.flatMap { $0 }).flatMap { links(in: $0) }
        case .quote(let children):
            return links(in: children)
        case .codeBlock, .thematicBreak, .image, .html:
            return []
        }
    }
}

private func links(in text: AttributedString) -> [URL] {
    text.runs.compactMap { $0.link }
}

private func allIDs(_ blocks: [MarkdownBlock]) -> [Int] {
    blocks.flatMap { block -> [Int] in
        if case .quote(let children) = block.kind {
            return [block.id] + allIDs(children)
        }
        return [block.id]
    }
}
