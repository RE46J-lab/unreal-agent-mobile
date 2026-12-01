//
//  MainView.swift
//  UnrealAgentMobile
//

import SwiftUI

/// ペアリング済みの根の画面（仕様書 6.1）。
///
/// 選んだセッション（ID と名前）を持つ。選んでいない間は一覧だけを出し、ページ送りはしない。
/// 1件を選ぶと、そのセッションの3ページ（一覧・チャット・オーケストレーション）を出す。
/// 選んだセッションは保存しない。
struct MainView: View {
    let client: BridgeClient
    let tokenStore: DeviceTokenStore
    /// 一覧の右上の「接続先」ボタンで呼ぶ（段階6のまま）。
    let onOpenConnect: () -> Void

    /// 選んだセッション（6.1）。nil なら一覧だけを出す。
    @State private var selected: SelectedSession?
    /// 選んだセッションの、見えているページ（6.1）。選ぶとチャットから始める。
    @State private var page: SessionPagerView.Page = .chat

    /// 選んだセッション（6.1）。ID と名前だけを持つ。
    private struct SelectedSession {
        let id: String
        let name: String
    }

    var body: some View {
        if let selected {
            SessionPagerView(
                client: client,
                tokenStore: tokenStore,
                sessionID: selected.id,
                sessionName: selected.name,
                selection: $page,
                onOpenConnect: onOpenConnect,
                onSelect: { id, name in
                    select(id: id, name: name)
                }
            )
            // ほかのセッションを選んだら、作り直す（6.1）。
            // 前のものは、`SessionPagerView` の `onDisappear` が閉じる。
            .id(selected.id)
        } else {
            SessionListView(
                client: client,
                tokenStore: tokenStore,
                onOpenConnect: onOpenConnect,
                onSelect: { id, name in
                    select(id: id, name: name)
                }
            )
        }
    }

    /// 一覧で1件を選んだ（6.1）。
    ///
    /// 同じセッションなら、チャットのページへ移るだけ。ほかのセッションなら、
    /// チャットのページから始まる新しい3ページに作り直す。
    private func select(id: String, name: String) {
        if selected?.id == id {
            page = .chat
            return
        }
        page = .chat
        selected = SelectedSession(id: id, name: name)
    }
}
