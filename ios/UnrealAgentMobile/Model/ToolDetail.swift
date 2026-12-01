//
//  ToolDetail.swift
//  UnrealAgentMobile
//

import Foundation
import Observation

/// ツールの呼び出し1件の詳細（仕様書 5.3、6.4）。
///
/// `GET /sessions/{id}/tools/{part}/{n}` の応答。項目の型が合わないときは、
/// その項目だけを既定値にする（6.4）。
nonisolated struct ToolDetail: Equatable, Sendable {
    /// 呼び出しの名前（128バイトまで）。
    var name: String
    /// 安全に伏せた対象。利用者の操作では空。空なら省かれる（5.3）。
    var target: String
    /// 5.1 の状態。`awaiting`、`ready`、`canceling`、`completed`、`failed`、
    /// `canceled`、`approval`。知らない値もありうる。
    var status: String
    /// `status` が `failed` のときだけ。空なら省かれる（5.3）。
    var reason: String?
    /// 表示するブロック。1つもなければ空の配列（5.3）。
    var blocks: [ToolBlock]

    init(
        name: String = "",
        target: String = "",
        status: String = "",
        reason: String? = nil,
        blocks: [ToolBlock] = []
    ) {
        self.name = name
        self.target = target
        self.status = status
        self.reason = reason
        self.blocks = blocks
    }
}

/// 詳細のブロック1つ（仕様書 5.3）。
nonisolated struct ToolBlock: Equatable, Sendable {
    /// 表示の題。なければ空（6.4）。
    var title: String
    /// `text` か `diff`。知らない種類は `.text` として扱う（5.3、6.4）。
    var kind: ToolBlockKind
    /// 本文。
    var text: String
    /// 省略があるか。
    var truncated: Bool

    init(title: String = "", kind: ToolBlockKind = .text, text: String, truncated: Bool = false) {
        self.title = title
        self.kind = kind
        self.text = text
        self.truncated = truncated
    }
}

/// ブロックの種類（仕様書 5.3）。知らない種類は `.text` にする（6.4）。
nonisolated enum ToolBlockKind: String, Equatable, Sendable {
    case text
    case diff
}

extension ToolDetail {
    /// JSON のオブジェクト1つを、詳細として読む（6.4）。
    ///
    /// 項目の型が合わなければ、その項目だけを既定値にする。`blocks` の要素で
    /// `text` が読めないものは落とす。全体が読めなければ読めない誤りにする。
    nonisolated static func decode(from data: Data) throws -> ToolDetail {
        let json: Any
        do {
            json = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw BridgeError.decoding
        }
        guard let fields = json as? [String: Any] else {
            throw BridgeError.decoding
        }
        return ToolDetail(
            name: string(fields["name"]) ?? "",
            target: string(fields["target"]) ?? "",
            status: string(fields["status"]) ?? "",
            reason: string(fields["reason"]),
            blocks: blocks(fields["blocks"])
        )
    }

    /// 文字列として読む。型が違えば nil。
    nonisolated private static func string(_ value: Any?) -> String? {
        value as? String
    }

    /// 真偽として読む。型が違えば nil。
    nonisolated private static func bool(_ value: Any?) -> Bool? {
        if let flag = value as? Bool { return flag }
        guard let number = value as? NSNumber else { return nil }
        return number.boolValue
    }

    /// ブロックの配列として読む。`text` が読めない要素は落とす（6.4）。
    nonisolated private static func blocks(_ value: Any?) -> [ToolBlock] {
        guard let values = value as? [Any] else {
            return []
        }
        return values.compactMap { value in
            guard let fields = value as? [String: Any],
                  let text = string(fields["text"])
            else {
                return nil
            }
            return ToolBlock(
                title: string(fields["title"]) ?? "",
                kind: string(fields["kind"]).flatMap(ToolBlockKind.init(rawValue:)) ?? .text,
                text: text,
                truncated: bool(fields["truncated"]) ?? false
            )
        }
    }
}

/// 詳細の読み込みの状態（仕様書 6.4）。
///
/// 画面と切り離して、`URLProtocol` を差し替えた通信で確かめる。
@MainActor
@Observable
final class ToolDetailModel {
    /// 読み込みの状態（6.4）。「読み込み中」「読めた」「失敗（文言）」の3つ。
    enum Phase: Equatable {
        /// 読んでいる。待っている間は印を出す（6.4）。
        case loading
        /// 読めた。
        case loaded(ToolDetail)
        /// 読めなかった。画面に出す文言（段階3の9.3）。
        case failed(String)
    }

    /// いまの状態（6.4）。
    private(set) var phase: Phase = .loading

    private let client: BridgeClient
    private let sessionID: String
    private let partID: String
    /// 部品の中の位置（0から）。
    private let index: Int
    /// トークンの保存先（段階6の11.4）。401 を受けたら消す。
    private let tokenStore: DeviceTokenStore

    init(
        client: BridgeClient,
        sessionID: String,
        partID: String,
        index: Int,
        tokenStore: DeviceTokenStore = KeychainDeviceToken()
    ) {
        self.client = client
        self.sessionID = sessionID
        self.partID = partID
        self.index = index
        self.tokenStore = tokenStore
    }

    /// 開いたときに読む（6.4）。
    func load() async {
        phase = .loading
        do {
            phase = .loaded(try await client.toolDetail(id: sessionID, part: partID, index: index))
        } catch {
            if recoverIfUnauthorized(error) {
                // ペアリングの画面に戻る。失敗の文言は出さない（11.4）。
                return
            }
            phase = .failed(message(for: error))
        }
    }

    /// 「もう一度」を押したときに読み直す（6.4）。
    ///
    /// 読み直すのはこの合図だけで、開いている間に自動では読まない（6.4）。
    func retry() async {
        await load()
    }

    /// 401 `unauthorized` なら、11.4 の戻り方をして真を返す。
    ///
    /// キーチェーンのトークンを消し、ペアリングの画面に戻す合図を出す。
    /// URL と端末の ID は残す。呼び出し側は、真なら失敗の文言を出さない。
    private func recoverIfUnauthorized(_ error: Error) -> Bool {
        guard (error as? BridgeError)?.isUnauthorized == true else {
            return false
        }
        tokenStore.delete()
        NotificationCenter.default.post(name: PairingNotice.name, object: PairingNotice.message)
        return true
    }

    /// 表示する文言（段階3の9.3）。
    private func message(for error: Error) -> String {
        (error as? BridgeError)?.message ?? BridgeError.decoding.message
    }
}
