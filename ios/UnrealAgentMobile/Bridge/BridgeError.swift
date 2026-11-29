//
//  BridgeError.swift
//  UnrealAgentMobile
//

import Foundation

/// ブリッジとの通信の失敗の分類と、表示の文言（仕様書 9.3）。
nonisolated enum BridgeError: Error, Equatable, Sendable {
    /// ブリッジが JSON のエラーを返した（段階1の仕様書の 4.3）。
    case bridge(status: Int, code: String, message: String)
    /// 状態コードが 2xx でなく、本文が JSON のエラー形でもない。
    case http(status: Int)
    /// 応答が読めない（JSON でない、項目が足りない）。
    case decoding
    /// 通信できない（接続を拒まれた、宛先が見つからない、待ち時間を超えた）。
    case transport

    /// 画面に出す文言（9.3）。
    var message: String {
        switch self {
        case .bridge(_, _, let message):
            return message
        case .http, .decoding:
            return "ブリッジの応答を読めませんでした。PC とアプリの版を確かめてください"
        case .transport:
            return "ブリッジにつながりません。接続先と、PC でブリッジが動いているかを確かめてください"
        }
    }

    /// 応答の状態コード。通信できなかったときは nil。
    var statusCode: Int? {
        switch self {
        case .bridge(let status, _, _):
            return status
        case .http(let status):
            return status
        case .decoding, .transport:
            return nil
        }
    }

    /// ストリームが `not_open` を返したか（12.3）。
    var isNotOpen: Bool {
        if case .bridge(_, "not_open", _) = self {
            return true
        }
        return false
    }

    /// 401 `unauthorized` か（仕様書 11.4）。
    var isUnauthorized: Bool {
        if case .bridge(401, "unauthorized", _) = self {
            return true
        }
        return false
    }

    /// 応答の状態コードと本文から、失敗の種類を決める（9.3）。
    ///
    /// 本文が段階1の仕様書の 4.3 のエラー形なら、その `message` を残す。
    /// 2xx なのに読めない応答は、`http` ではなく `.decoding` にする。
    static func from(status: Int, body: Data) -> BridgeError {
        if let payload = try? JSONDecoder().decode(ErrorPayload.self, from: body) {
            return .bridge(status: status, code: payload.error, message: payload.message)
        }
        if (200..<300).contains(status) {
            return .decoding
        }
        return .http(status: status)
    }

    /// 段階1の仕様書の 4.3 の本文。
    private struct ErrorPayload: Decodable {
        var error: String
        var message: String
    }
}
