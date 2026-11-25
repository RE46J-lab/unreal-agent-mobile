//
//  SSEParserTests.swift
//  UnrealAgentMobileTests
//

import Foundation
import Testing
@testable import UnrealAgentMobile

@Suite("SSEParserTests")
struct SSEParserTests {

    /// バイト列を渡し切ってから `finish()` まで呼び、確定したイベントを返す。
    private func parseChunks(_ chunks: [[UInt8]]) -> [SSEEvent] {
        var parser = SSEParser()
        var events: [SSEEvent] = []
        for chunk in chunks {
            events += parser.append(chunk)
        }
        parser.finish()
        return events
    }

    private func bytes(_ text: String) -> [UInt8] {
        Array(text.utf8)
    }

    /// P1: `event`、`data`、`id` の行と空の行から、イベントが1つできる。
    @Test func p1_eventWithDataAndID() {
        let events = parseChunks([
            bytes("event: add\ndata: {\"id\":\"m1.0\"}\nid: 5f2c9a1e0b7d4c33-42\n\n"),
        ])
        #expect(events == [
            SSEEvent(
                event: "add",
                data: Data("{\"id\":\"m1.0\"}".utf8),
                id: "5f2c9a1e0b7d4c33-42"
            ),
        ])
    }

    /// P2: `data` が複数行なら、改行（0x0A）でつながる。
    @Test func p2_multipleDataLinesJoinWithNewline() {
        let events = parseChunks([
            bytes("event: add\ndata: first\ndata: second\ndata: third\n\n"),
        ])
        #expect(events == [
            SSEEvent(event: "add", data: Data("first\nsecond\nthird".utf8), id: nil),
        ])
    }

    /// P3: コメント行（`: keepalive`）は、イベントにならない。
    @Test func p3_commentLinesAreNotEvents() {
        var parser = SSEParser()
        #expect(parser.append(bytes(": keepalive\n\n")).isEmpty)

        let events = parser.append(bytes(": keepalive\nevent: add\ndata: kept\n\n:keepalive\n\n"))
        #expect(events == [
            SSEEvent(event: "add", data: Data("kept".utf8), id: nil),
        ])
    }

    /// P4: LF、CRLF、CR のどの改行でも、同じイベントになる。
    @Test func p4_lineEndingsLFCRLFAndCRGiveSameEvents() {
        let expected = [
            SSEEvent(event: "add", data: Data("one".utf8), id: "7"),
            SSEEvent(event: "replace", data: Data("two\nthree".utf8), id: nil),
        ]
        for newline in ["\n", "\r\n", "\r"] {
            let text = [
                "event: add", "data: one", "id: 7", "",
                "event: replace", "data: two", "data: three", "",
            ].joined(separator: newline) + newline
            #expect(parseChunks([bytes(text)]) == expected, "改行: \(newline.debugDescription)")
        }
    }

    /// P5: バイト列をどこで区切って渡しても、同じイベントになる。
    /// UTF-8 の文字の途中と、CRLF の間を含む。
    @Test func p5_anyByteSplitGivesSameEvents() {
        let text = "event: add\r\ndata: こんにちは\r\nid: 42\r\n\r\n"
            + "event: replace\r\ndata: 二行目\r\ndata: 三行目\r\n\r\n"
        let expected = [
            SSEEvent(event: "add", data: Data("こんにちは".utf8), id: "42"),
            SSEEvent(event: "replace", data: Data("二行目\n三行目".utf8), id: nil),
        ]
        let all = bytes(text)

        #expect(parseChunks([all]) == expected)

        // 1か所で区切る場合を、すべての位置で確かめる。
        for split in 1..<all.count {
            let chunks = [Array(all[0..<split]), Array(all[split...])]
            #expect(parseChunks(chunks) == expected, "区切りの位置: \(split)")
        }

        // 決まった大きさで区切り続ける場合と、1バイトずつ渡す場合。
        for size in [1, 2, 3, 5, 7] {
            var chunks: [[UInt8]] = []
            var start = 0
            while start < all.count {
                let end = min(start + size, all.count)
                chunks.append(Array(all[start..<end]))
                start = end
            }
            #expect(parseChunks(chunks) == expected, "チャンクの大きさ: \(size)")
        }
    }

    /// P6: `data` のないイベント、`retry`、知らない項目は捨てられる。
    @Test func p6_eventsWithoutDataAndUnknownFieldsAreDropped() {
        let text = [
            "event: add", "id: 9", "data: kept", "",
            "event: ping", "",
            "retry: 3000", "",
            "foo: bar", "",
            "retry: 3000", "foo: bar", "event: replace", "data: second", "",
            "data: no-event", "",
        ].joined(separator: "\n") + "\n"

        let events = parseChunks([bytes(text)])
        #expect(events == [
            SSEEvent(event: "add", data: Data("kept".utf8), id: "9"),
            SSEEvent(event: "replace", data: Data("second".utf8), id: nil),
            SSEEvent(event: nil, data: Data("no-event".utf8), id: nil),
        ])
    }

    /// P7: 接続の終わりに確定していないイベントは、捨てられる。
    @Test func p7_unfinishedEventIsDroppedAtFinish() {
        var parser = SSEParser()
        let beforeFinish = parser.append(
            bytes("event: add\ndata: first\n\nevent: add\ndata: second\n")
        )
        #expect(beforeFinish == [
            SSEEvent(event: "add", data: Data("first".utf8), id: nil),
        ])

        parser.finish()

        // 捨てた `data: second` が、あとから届いた空行で確定しない。
        #expect(parser.append(bytes("\n")).isEmpty)

        // `finish()` の後も、新しいイベントは読める。
        let afterFinish = parser.append(bytes("data: next\n\n"))
        #expect(afterFinish == [
            SSEEvent(data: Data("next".utf8)),
        ])
    }
}
