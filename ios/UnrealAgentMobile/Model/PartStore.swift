//
//  PartStore.swift
//  UnrealAgentMobile
//

import Foundation

/// イベントを適用した結果（仕様書 10.3）。
nonisolated enum PartStoreOutcome: Equatable, Sendable {
    /// 適用した。接続はそのまま。
    case applied
    /// 何もしなかった。
    case ignored
    /// `data` が読めない。接続を切り、覚えたイベントの ID を捨てて、つなぎ直す（A10）。
    case reconnect
}

/// 部品の並びと、覚えたイベントの ID（仕様書 11章、10.4）。
///
/// 通信にも画面にも依存しない。
nonisolated struct PartStore: Equatable, Sendable {
    /// 履歴の部品。届いた順（11.2）。
    private(set) var history: [Part] = []
    /// いまの状態の部品。`status`、`approval`、`draft` の順（11.2）。
    private(set) var live: [Part] = []
    /// 覚えたイベントの ID。次の接続の `Last-Event-ID` に使う（10.4）。
    private(set) var lastEventID: String?

    init() {}

    /// `status` の中身（1つだけ持つ）。
    var status: StatusPart? {
        for part in live {
            if case .status(let status) = part.payload {
                return status
            }
        }
        return nil
    }

    /// `draft` の中身（0か1）。
    var draft: DraftPart? {
        for part in live {
            if case .draft(let draft) = part.payload {
                return draft
            }
        }
        return nil
    }

    /// `approval` の並び。Host が返した順のまま。
    var approvals: [ApprovalPart] {
        live.compactMap { part in
            if case .approval(let approval) = part.payload {
                return approval
            }
            return nil
        }
    }

    /// イベントを1つ適用する（11.2、10.3）。
    mutating func apply(_ event: SSEEvent) -> PartStoreOutcome {
        switch event.event {
        case "reset":
            guard let payload = Self.payload(ResetPayload.self, from: event.data) else {
                return discardAndReconnect()
            }
            switch payload.scope {
            case "all":
                resetAll()
            case "live":
                resetLive()
            default:
                return .ignored
            }
        case "add":
            guard let part = try? Part.decode(from: event.data) else {
                return discardAndReconnect()
            }
            add(part)
        case "replace":
            guard let part = try? Part.decode(from: event.data) else {
                return discardAndReconnect()
            }
            replace(part)
        case "remove":
            guard let payload = Self.payload(RemovePayload.self, from: event.data) else {
                return discardAndReconnect()
            }
            remove(id: payload.id)
        default:
            // 知らない名前は捨てる（10.3）。
            return .ignored
        }
        // ID は、扱い終えてから覚える（10.4、A7）。
        if let id = event.id {
            lastEventID = id
        }
        return .applied
    }

    /// 古い履歴を、並びのまま先頭に足す（11.3）。
    ///
    /// 同じ ID を持っていれば足さずに、持っているほうをその場で置き換える。
    /// `status` など、いまの状態の部品はここでは足さない（A9）。
    mutating func insertOlderHistory(_ parts: [Part]) {
        var insertion = 0
        for part in parts {
            guard part.isHistory else { continue }
            if let slot = slot(of: part.id) {
                put(part, at: slot)
            } else {
                history.insert(part, at: insertion)
                insertion += 1
            }
        }
    }

    /// すべての部品を捨てる（`reset` の `all`）。
    mutating func resetAll() {
        history.removeAll()
        live.removeAll()
    }

    /// いまの状態の部品だけを捨てる（`reset` の `live`）。
    mutating func resetLive() {
        live.removeAll()
    }

    /// 覚えたイベントの ID を捨てる（A10）。
    mutating func forgetLastEventID() {
        lastEventID = nil
    }

    /// 部品の居場所。履歴と、いまの状態の2つがある（11.2）。
    private enum Slot: Equatable {
        case history(Int)
        case live(Int)
    }

    /// その ID の部品を持っていれば、その居場所。
    private func slot(of id: String) -> Slot? {
        if let index = history.firstIndex(where: { $0.id == id }) {
            return .history(index)
        }
        if let index = live.firstIndex(where: { $0.id == id }) {
            return .live(index)
        }
        return nil
    }

    /// その居場所の部品を置き換える。並びの位置は変えない（A5）。
    private mutating func put(_ part: Part, at slot: Slot) {
        switch slot {
        case .history(let index):
            history[index] = part
        case .live(let index):
            live[index] = part
        }
    }

    /// その居場所の部品を消す。
    private mutating func discard(at slot: Slot) {
        switch slot {
        case .history(let index):
            history.remove(at: index)
        case .live(let index):
            live.remove(at: index)
        }
    }

    /// `add`。持っていればその場で置き換え、持っていなければ末尾に足す（11.2、A5）。
    private mutating func add(_ part: Part) {
        if let slot = slot(of: part.id) {
            put(part, at: slot)
            return
        }
        if part.isHistory {
            history.append(part)
        } else {
            live.append(part)
        }
    }

    /// `replace`。持っている ID だけをその場で置き換える（A6）。
    private mutating func replace(_ part: Part) {
        if let slot = slot(of: part.id) {
            put(part, at: slot)
        }
    }

    /// `remove`。持っている ID だけを消す（A6）。
    private mutating func remove(id: String) {
        if let slot = slot(of: id) {
            discard(at: slot)
        }
    }

    /// 読めない `data`。接続を切り、覚えた ID を捨てて、全体の同期からやり直す（A10）。
    private mutating func discardAndReconnect() -> PartStoreOutcome {
        lastEventID = nil
        return .reconnect
    }

    /// `reset` と `remove` の `data` を読む（段階2の仕様書の 9.2）。
    private static func payload<T: Decodable>(_ type: T.Type, from data: Data) -> T? {
        try? JSONDecoder().decode(type, from: data)
    }
}
