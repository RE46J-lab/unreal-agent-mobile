//
//  Part.swift
//  UnrealAgentMobile
//

import Foundation

/// 部品の種類（段階2の仕様書の 8.1）。
nonisolated enum PartKind: String, Sendable {
    case message
    case tools
    case status
    case approval
    case draft
    /// ブリッジが将来足した、知らない種類。
    case unknown
}

/// `message` の中身（段階2の仕様書の 8.3）。
nonisolated struct MessagePart: Equatable, Sendable {
    /// `you`、`agent`、`peer`、`host`、`error`。
    var role: String
    var text: String
    var at: Date?
    var clipped: Bool = false
    var unsafeLinks: Bool = false
    var code: String?
    var peerId: String?
    var peerKind: String?

    init(
        role: String,
        text: String,
        at: Date? = nil,
        clipped: Bool = false,
        unsafeLinks: Bool = false,
        code: String? = nil,
        peerId: String? = nil,
        peerKind: String? = nil
    ) {
        self.role = role
        self.text = text
        self.at = at
        self.clipped = clipped
        self.unsafeLinks = unsafeLinks
        self.code = code
        self.peerId = peerId
        self.peerKind = peerKind
    }
}

/// ツールの呼び出し1件（段階2の仕様書の 8.4）。
nonisolated struct ToolCall: Equatable, Sendable {
    var name: String
    var target: String
    var status: String
}

/// `tools` の中身（段階2の仕様書の 8.4）。
nonisolated struct ToolsPart: Equatable, Sendable {
    var calls: [ToolCall]
}

/// 選ばれているモデル（段階2の仕様書の 8.5）。
nonisolated struct ModelInfo: Equatable, Sendable {
    var provider: String?
    var model: String?
    var name: String?
    var effort: String?
}

/// `status` の中身（段階2の仕様書の 8.5）。
nonisolated struct StatusPart: Equatable, Sendable {
    var connected: Bool = false
    var running: Bool = false
    var busy: Bool = false
    var failure: String?
    var model: ModelInfo?
    var permissionMode: String?
    var olderHistory: Bool = false
}

/// `approval` の中身（段階2の仕様書の 8.6）。
nonisolated struct ApprovalPart: Equatable, Sendable {
    var operation: String
    var tool: String
    var scope: String
    var deadline: String?
    /// 警告の文（段階5の仕様書の 8.1）。省かれたら nil。表示は 10.1。
    var caution: String?
}

/// `draft` の中身（段階2の仕様書の 8.7）。
nonisolated struct DraftPart: Equatable, Sendable {
    var text: String
}

/// 部品の中身。知らない種類は `fallback` だけを持つ。
nonisolated enum PartPayload: Equatable, Sendable {
    case message(MessagePart)
    case tools(ToolsPart)
    case status(StatusPart)
    case approval(ApprovalPart)
    case draft(DraftPart)
    case unknown
}

/// 部品1つ（仕様書 11.1）。
nonisolated struct Part: Identifiable, Equatable, Sendable {
    var id: String
    var kind: PartKind
    var payload: PartPayload
    /// 知らない種類のときに、代わりに出す文字（段階2の仕様書の 9.5）。
    var fallback: String?

    init(id: String, kind: PartKind, payload: PartPayload, fallback: String? = nil) {
        self.id = id
        self.kind = kind
        self.payload = payload
        self.fallback = fallback
    }

    /// 履歴の部品か（11.1）。`message`、`tools`、知らない種類が履歴。
    var isHistory: Bool {
        switch kind {
        case .message, .tools, .unknown:
            return true
        case .status, .approval, .draft:
            return false
        }
    }
}

/// 部品として読めなかったときのエラー。
nonisolated enum PartDecodingError: Error, Equatable, Sendable {
    case invalidJSON
    case invalidPart
}

extension Part {
    /// JSON のオブジェクト1つを部品として読む（15.3 の A1、A2）。
    ///
    /// `id` と `kind` は必ず要る。型の合わない項目は、その項目だけを既定値にして、
    /// 部品は落とさない。知らない `kind` は `.unknown` にして、`fallback` だけを持つ。
    nonisolated static func decode(from data: Data) throws -> Part {
        let json: Any
        do {
            json = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw PartDecodingError.invalidJSON
        }
        guard let fields = PartFields.dictionary(json),
              let id = PartFields.string(fields["id"]),
              let kind = PartFields.string(fields["kind"])
        else {
            throw PartDecodingError.invalidPart
        }
        switch PartKind(rawValue: kind) {
        case .message:
            return Part(id: id, kind: .message, payload: .message(PartFields.message(fields)))
        case .tools:
            return Part(id: id, kind: .tools, payload: .tools(PartFields.tools(fields)))
        case .status:
            return Part(id: id, kind: .status, payload: .status(PartFields.status(fields)))
        case .approval:
            return Part(id: id, kind: .approval, payload: .approval(PartFields.approval(fields)))
        case .draft:
            return Part(id: id, kind: .draft, payload: .draft(PartFields.draft(fields)))
        case .unknown, nil:
            return Part(
                id: id,
                kind: .unknown,
                payload: .unknown,
                fallback: PartFields.string(fields["fallback"])
            )
        }
    }
}

/// 部品の JSON の項目を、型を確かめながら読む（段階2の仕様書の 8章、15.3 の A1）。
///
/// 値が空の項目は、省かれたものとして nil にする（段階2の仕様書の 8章）。
private nonisolated enum PartFields {
    static func string(_ value: Any?) -> String? {
        guard let text = value as? String, !text.isEmpty else { return nil }
        return text
    }

    static func bool(_ value: Any?) -> Bool? {
        if let flag = value as? Bool { return flag }
        guard let number = value as? NSNumber else { return nil }
        return number.boolValue
    }

    static func dictionary(_ value: Any?) -> [String: Any]? {
        value as? [String: Any]
    }

    /// RFC 3339（UTC、秒まで。段階2の仕様書の 8.3）を読む。端数の秒も受ける。
    static func date(_ value: Any?) -> Date? {
        guard let text = string(value) else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text)
    }

    static func message(_ fields: [String: Any]) -> MessagePart {
        MessagePart(
            role: string(fields["role"]) ?? "",
            text: string(fields["text"]) ?? "",
            at: date(fields["at"]),
            clipped: bool(fields["clipped"]) ?? false,
            unsafeLinks: bool(fields["unsafeLinks"]) ?? false,
            code: string(fields["code"]),
            peerId: string(fields["peerId"]),
            peerKind: string(fields["peerKind"])
        )
    }

    static func tools(_ fields: [String: Any]) -> ToolsPart {
        let calls = (fields["calls"] as? [Any]) ?? []
        return ToolsPart(
            calls: calls.compactMap { value in
                guard let call = dictionary(value) else { return nil }
                return ToolCall(
                    name: string(call["name"]) ?? "",
                    target: string(call["target"]) ?? "",
                    status: string(call["status"]) ?? ""
                )
            }
        )
    }

    static func model(_ value: Any?) -> ModelInfo? {
        guard let fields = dictionary(value) else { return nil }
        return ModelInfo(
            provider: string(fields["provider"]),
            model: string(fields["model"]),
            name: string(fields["name"]),
            effort: string(fields["effort"])
        )
    }

    static func status(_ fields: [String: Any]) -> StatusPart {
        StatusPart(
            connected: bool(fields["connected"]) ?? false,
            running: bool(fields["running"]) ?? false,
            busy: bool(fields["busy"]) ?? false,
            failure: string(fields["failure"]),
            model: model(fields["model"]),
            permissionMode: string(fields["permissionMode"]),
            olderHistory: bool(fields["olderHistory"]) ?? false
        )
    }

    static func approval(_ fields: [String: Any]) -> ApprovalPart {
        ApprovalPart(
            operation: string(fields["operation"]) ?? "",
            tool: string(fields["tool"]) ?? "",
            scope: string(fields["scope"]) ?? "",
            deadline: string(fields["deadline"]),
            caution: string(fields["caution"])
        )
    }

    static func draft(_ fields: [String: Any]) -> DraftPart {
        DraftPart(text: string(fields["text"]) ?? "")
    }
}

/// `reset` の `data`（段階2の仕様書の 9.2）。
nonisolated struct ResetPayload: Decodable, Equatable, Sendable {
    var scope: String
}

/// `remove` の `data`（段階2の仕様書の 9.2）。
nonisolated struct RemovePayload: Decodable, Equatable, Sendable {
    var id: String
}
