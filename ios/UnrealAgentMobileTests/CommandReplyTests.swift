//
//  CommandReplyTests.swift
//  UnrealAgentMobileTests
//

import Foundation
import Testing
@testable import UnrealAgentMobile

/// 4.5 の応答の部品の読み取り（仕様書 4.5、14.3 の R1）。
///
/// 通信は使わない。JSON の本文だけを読む。
@Suite("CommandReplyTests")
struct CommandReplyTests {
    private func decode(_ json: String) throws -> CommandReply {
        try CommandReply.decode(from: Data(json.utf8))
    }

    @Test func sent() throws {
        #expect(try decode(#"{"kind":"sent"}"#) == .sent)
    }

    @Test func notice() throws {
        let reply = try decode(#"{"kind":"notice","level":"warning","text":"送れませんでした","retry":true}"#)
        #expect(reply == .notice(NoticeReply(level: .warning, text: "送れませんでした", retry: true)))
    }

    @Test func noticeWithoutRetry() throws {
        let reply = try decode(#"{"kind":"notice","level":"info","text":"停止を要求しました"}"#)
        #expect(reply == .notice(NoticeReply(level: .info, text: "停止を要求しました")))
    }

    @Test func picker() throws {
        let reply = try decode("""
        {"kind":"picker","picker":"9c41f0a2b3d4e5f6","title":"接続先","hint":"2つあります",
         "options":["Codex","Claude"],"selection":1,"back":false}
        """)
        #expect(reply == .picker(PickerReply(
            picker: "9c41f0a2b3d4e5f6",
            title: "接続先",
            hint: "2つあります",
            options: ["Codex", "Claude"],
            selection: 1,
            back: false
        )))
    }

    @Test func pickerWithoutHint() throws {
        let reply = try decode(#"{"kind":"picker","picker":"abc","title":"止める","options":[],"selection":0,"back":true}"#)
        #expect(reply == .picker(PickerReply(picker: "abc", title: "止める", options: [], selection: 0, back: true)))
    }

    @Test func sheet() throws {
        let reply = try decode(#"{"kind":"sheet","title":"ログイン","text":"1行目\n2行目"}"#)
        #expect(reply == .sheet(SheetReply(title: "ログイン", text: "1行目\n2行目")))
    }

    @Test func share() throws {
        let reply = try decode(#"{"kind":"share","title":"最新の応答","text":"本文"}"#)
        #expect(reply == .share(ShareReply(title: "最新の応答", text: "本文")))
    }

    @Test func clipboard() throws {
        let reply = try decode(#"{"kind":"clipboard","text":"本文"}"#)
        #expect(reply == .clipboard(ClipboardReply(text: "本文")))
    }

    @Test func unknownKindKeepsFallback() throws {
        let reply = try decode(#"{"kind":"progress","fallback":"進んでいます"}"#)
        #expect(reply == .unknown(fallback: "進んでいます"))
    }

    @Test func unknownKindWithoutFallback() throws {
        let reply = try decode(#"{"kind":"progress"}"#)
        #expect(reply == .unknown(fallback: nil))
    }

    @Test func invalidJSON() {
        #expect(throws: CommandReplyDecodingError.invalidJSON) {
            try CommandReply.decode(from: Data("not json".utf8))
        }
    }

    @Test func missingKind() {
        #expect(throws: CommandReplyDecodingError.invalidReply) {
            try CommandReply.decode(from: Data(#"{"text":"本文"}"#.utf8))
        }
    }
}
