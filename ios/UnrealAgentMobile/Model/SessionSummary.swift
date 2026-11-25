//
//  SessionSummary.swift
//  UnrealAgentMobile
//

import Foundation

/// 一覧の1件（段階1の仕様書の 6.1）。
nonisolated struct SessionSummary: Identifiable, Equatable, Sendable, Decodable {
    var id: String
    var name: String
    var workspace: String
    var instance: String
    /// RFC 3339。読めないときは nil にして、時刻を出さずに一覧に残す（9.2）。
    var updatedAt: Date?

    init(
        id: String,
        name: String,
        workspace: String,
        instance: String = "default",
        updatedAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.workspace = workspace
        self.instance = instance
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case workspace
        case instance
        case updatedAt
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        workspace = try container.decode(String.self, forKey: .workspace)
        // 項目がないときの既定（段階1の仕様書の 6.1）。
        instance = try container.decodeIfPresent(String.self, forKey: .instance) ?? "default"
        // 読めない 1件も、時刻を出さずに一覧に残す（9.2）。
        updatedAt = Self.date(from: try container.decodeIfPresent(String.self, forKey: .updatedAt))
    }

    /// RFC 3339（UTC、秒まで）の文字列を読む（9.2）。
    private static func date(from text: String?) -> Date? {
        guard let text else {
            return nil
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: text) {
            return date
        }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text)
    }
}

/// `GET /sessions` の応答（段階1の仕様書の 6.1）。
nonisolated struct SessionsResponse: Decodable, Equatable, Sendable {
    var sessions: [SessionSummary]
}
