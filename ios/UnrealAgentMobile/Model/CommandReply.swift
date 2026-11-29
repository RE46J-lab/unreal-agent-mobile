//
//  CommandReply.swift
//  UnrealAgentMobile
//

import Foundation

/// 通知の段階（仕様書 4.5）。
nonisolated enum NoticeLevel: String, Equatable, Sendable {
    case info
    case warning
    case error
}

/// `notice` の中身（仕様書 4.5、12.1）。
nonisolated struct NoticeReply: Equatable, Sendable {
    var level: NoticeLevel
    var text: String
    /// 真なら「/retry で送り直す」を出す（12.1）。
    var retry: Bool

    init(level: NoticeLevel, text: String, retry: Bool = false) {
        self.level = level
        self.text = text
        self.retry = retry
    }
}

/// `picker` の中身（仕様書 4.5、6.2、12.3）。
nonisolated struct PickerReply: Equatable, Sendable {
    /// `pick` に付ける ID。
    var picker: String
    var title: String
    /// ないときは省かれる（4.5）。
    var hint: String?
    /// 題と補足の下、選択肢の上に出す文（段階5の仕様書の 6.3、10.2）。ないときは省かれる。
    var detail: String?
    /// 表示文。ブリッジが作る。空のこともある（4.5、6.2）。
    var options: [String]
    /// 選ばれている選択肢（0から。4.5、6.2）。
    var selection: Int
    /// 真なら左上に「戻る」を出す（12.3）。
    var back: Bool

    init(
        picker: String,
        title: String,
        hint: String? = nil,
        detail: String? = nil,
        options: [String] = [],
        selection: Int = 0,
        back: Bool = false
    ) {
        self.picker = picker
        self.title = title
        self.hint = hint
        self.detail = detail
        self.options = options
        self.selection = selection
        self.back = back
    }
}

/// `sheet` の中身（仕様書 4.5、12.2）。
nonisolated struct SheetReply: Equatable, Sendable {
    var title: String
    var text: String

    init(title: String, text: String) {
        self.title = title
        self.text = text
    }
}

/// `share` の中身（仕様書 4.5、12.4）。
nonisolated struct ShareReply: Equatable, Sendable {
    var title: String
    var text: String

    init(title: String, text: String) {
        self.title = title
        self.text = text
    }
}

/// `clipboard` の中身（仕様書 4.5、12.5）。
nonisolated struct ClipboardReply: Equatable, Sendable {
    var text: String

    init(text: String) {
        self.text = text
    }
}

/// `POST /sessions/{id}/input` と `POST /sessions/{id}/pick` の応答。どれか1つの部品（仕様書 4.5）。
nonisolated enum CommandReply: Equatable, Sendable {
    /// 送れた。何も出さない（11.2）。
    case sent
    case notice(NoticeReply)
    case picker(PickerReply)
    case sheet(SheetReply)
    case share(ShareReply)
    case clipboard(ClipboardReply)
    /// ピッカーを閉じる合図。中身はない（段階5の仕様書の 10.3）。
    case done
    /// 知らない `kind`。`fallback` があれば表示する（段階2の仕様書の 9.5）。
    case unknown(fallback: String?)
}

/// 応答として読めなかったときのエラー。
nonisolated enum CommandReplyDecodingError: Error, Equatable, Sendable {
    case invalidJSON
    case invalidReply
}

extension CommandReply {
    /// JSON のオブジェクト1つを、応答の部品として読む（仕様書 4.5）。
    ///
    /// `kind` は必ず要る。型の合わない項目は、その項目だけを既定値にして、応答は落とさない。
    /// 知らない `kind` は `.unknown` にして、`fallback` だけを持つ（段階2の仕様書の 9.5）。
    nonisolated static func decode(from data: Data) throws -> CommandReply {
        let json: Any
        do {
            json = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw CommandReplyDecodingError.invalidJSON
        }
        guard let fields = json as? [String: Any],
              let kind = CommandReplyFields.string(fields["kind"])
        else {
            throw CommandReplyDecodingError.invalidReply
        }
        switch kind {
        case "sent":
            return .sent
        case "notice":
            return .notice(CommandReplyFields.notice(fields))
        case "picker":
            return .picker(CommandReplyFields.picker(fields))
        case "sheet":
            return .sheet(CommandReplyFields.sheet(fields))
        case "share":
            return .share(CommandReplyFields.share(fields))
        case "clipboard":
            return .clipboard(CommandReplyFields.clipboard(fields))
        case "done":
            return .done
        default:
            return .unknown(fallback: CommandReplyFields.string(fields["fallback"]))
        }
    }
}

/// 応答の JSON の項目を、型を確かめながら読む（仕様書 4.5）。
///
/// 値が空の項目は、省かれたものとして nil にする。
private nonisolated enum CommandReplyFields {
    static func string(_ value: Any?) -> String? {
        guard let text = value as? String, !text.isEmpty else { return nil }
        return text
    }

    static func strings(_ value: Any?) -> [String] {
        guard let values = value as? [Any] else { return [] }
        return values.compactMap { string($0) }
    }

    static func int(_ value: Any?) -> Int? {
        if let number = value as? Int { return number }
        guard let number = value as? NSNumber else { return nil }
        return number.intValue
    }

    static func bool(_ value: Any?) -> Bool? {
        if let flag = value as? Bool { return flag }
        guard let number = value as? NSNumber else { return nil }
        return number.boolValue
    }

    static func notice(_ fields: [String: Any]) -> NoticeReply {
        NoticeReply(
            level: NoticeLevel(rawValue: string(fields["level"]) ?? "") ?? .info,
            text: string(fields["text"]) ?? "",
            retry: bool(fields["retry"]) ?? false
        )
    }

    static func picker(_ fields: [String: Any]) -> PickerReply {
        PickerReply(
            picker: string(fields["picker"]) ?? "",
            title: string(fields["title"]) ?? "",
            hint: string(fields["hint"]),
            detail: string(fields["detail"]),
            options: strings(fields["options"]),
            selection: int(fields["selection"]) ?? 0,
            back: bool(fields["back"]) ?? false
        )
    }

    static func sheet(_ fields: [String: Any]) -> SheetReply {
        SheetReply(
            title: string(fields["title"]) ?? "",
            text: string(fields["text"]) ?? ""
        )
    }

    static func share(_ fields: [String: Any]) -> ShareReply {
        ShareReply(
            title: string(fields["title"]) ?? "",
            text: string(fields["text"]) ?? ""
        )
    }

    static func clipboard(_ fields: [String: Any]) -> ClipboardReply {
        ClipboardReply(text: string(fields["text"]) ?? "")
    }
}
