//
//  CommandList.swift
//  UnrealAgentMobile
//

import Foundation

/// コマンドの一覧の1件（仕様書 11.3）。
nonisolated struct CommandEntry: Decodable, Equatable, Sendable {
    /// 選ぶと、この名前を行として `input` で送る（11.3）。
    var name: String
    /// 一覧に添える説明。
    var description: String

    init(name: String, description: String = "") {
        self.name = name
        self.description = description
    }

    private enum CodingKeys: String, CodingKey {
        case name
        case description
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        // 説明がないコマンドも、名前だけで一覧に残す（11.3）。
        description = try container.decodeIfPresent(String.self, forKey: .description) ?? ""
    }
}

/// `GET /commands` の応答（仕様書 11.3）。
nonisolated struct CommandList: Decodable, Equatable, Sendable {
    var commands: [CommandEntry]

    init(commands: [CommandEntry]) {
        self.commands = commands
    }
}
