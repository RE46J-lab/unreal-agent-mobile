//
//  SSEParser.swift
//  UnrealAgentMobile
//

import Foundation

/// イベント1つ（仕様書 10.2 の `event`、`data`、`id`）。
nonisolated struct SSEEvent: Equatable, Sendable {
    /// `event` の行の値。行がなければ nil。
    var event: String?
    /// `data` の行を改行（0x0A）でつないだもの。UTF-8 のバイト列のまま持つ。
    var data: Data
    /// `id` の行の値。行がなければ nil。
    var id: String?

    init(event: String? = nil, data: Data = Data(), id: String? = nil) {
        self.event = event
        self.data = data
        self.id = id
    }
}

/// バイト列から SSE のイベントを作る（仕様書 10.2、15.2 の P1〜P7）。
///
/// 行の区切りは自分で行う。`AsyncBytes` の `lines` は空の行を飛ばすため使わない。
/// 通信にも画面にも依存しない。
nonisolated struct SSEParser: Sendable {
    private static let lineFeed: UInt8 = 0x0A
    private static let carriageReturn: UInt8 = 0x0D
    private static let colon: UInt8 = 0x3A
    private static let space: UInt8 = 0x20

    private var buffer: [UInt8] = []
    private var eventName: String?
    private var dataLines: [String] = []
    private var eventID: String?
    /// 直前のバイトが CR だったか。CRLF が `append` の区切りをまたぐとき、
    /// 続く LF を同じ1つの改行として扱うために持つ。
    private var pendingCarriageReturn = false

    init() {}

    /// 届いたバイト列を渡す。確定したイベントを順に返す。
    mutating func append<S: Sequence>(_ bytes: S) -> [SSEEvent] where S.Element == UInt8 {
        buffer.append(contentsOf: bytes)

        var events: [SSEEvent] = []
        var lineStart = 0
        var index = 0

        // 前回の末尾が CR なら、届いた先頭の LF は同じ改行の後半。読み飛ばす。
        if pendingCarriageReturn, buffer.first == Self.lineFeed {
            pendingCarriageReturn = false
            lineStart = 1
            index = 1
        }

        while index < buffer.count {
            let byte = buffer[index]
            if byte == Self.lineFeed {
                consumeLine(Array(buffer[lineStart..<index]), into: &events)
                index += 1
                lineStart = index
                pendingCarriageReturn = false
            } else if byte == Self.carriageReturn {
                consumeLine(Array(buffer[lineStart..<index]), into: &events)
                index += 1
                if index < buffer.count, buffer[index] == Self.lineFeed {
                    // CRLF は1つの改行。続く LF は読み飛ばす。
                    index += 1
                    pendingCarriageReturn = false
                } else {
                    pendingCarriageReturn = true
                }
                lineStart = index
            } else {
                pendingCarriageReturn = false
                index += 1
            }
        }

        if lineStart > 0 {
            buffer.removeFirst(lineStart)
        }
        return events
    }

    /// 接続の終わり。確定していないイベントは捨てる（P7）。
    mutating func finish() {
        buffer.removeAll()
        pendingCarriageReturn = false
        eventName = nil
        dataLines.removeAll()
        eventID = nil
    }

    /// 改行を含まない1行を読む。空の行なら、たまっている項目からイベントを確定する。
    private mutating func consumeLine(_ line: [UInt8], into events: inout [SSEEvent]) {
        if line.isEmpty {
            if !dataLines.isEmpty {
                let data = Data(dataLines.joined(separator: "\n").utf8)
                events.append(SSEEvent(event: eventName, data: data, id: eventID))
            }
            eventName = nil
            dataLines.removeAll(keepingCapacity: true)
            eventID = nil
            return
        }

        // `:` で始まる行はコメント。
        if line.first == Self.colon {
            return
        }

        let field: ArraySlice<UInt8>
        let value: ArraySlice<UInt8>
        if let colonIndex = line.firstIndex(of: Self.colon) {
            field = line[line.startIndex..<colonIndex]
            var valueStart = colonIndex + 1
            // 最初の `:` の直後の空白1つだけを除く。
            if valueStart < line.endIndex, line[valueStart] == Self.space {
                valueStart += 1
            }
            value = line[valueStart..<line.endIndex]
        } else {
            // `:` のない行は、項目名だけがあり、値は空。
            field = line[...]
            value = line[line.endIndex...]
        }

        switch String(decoding: field, as: UTF8.self) {
        case "event":
            eventName = String(decoding: value, as: UTF8.self)
        case "data":
            dataLines.append(String(decoding: value, as: UTF8.self))
        case "id":
            eventID = String(decoding: value, as: UTF8.self)
        default:
            // `retry` と知らない項目は捨てる。
            break
        }
    }
}
