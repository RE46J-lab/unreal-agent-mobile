//
//  SessionPagerView.swift
//  UnrealAgentMobile
//

import SwiftUI
import UIKit

/// 一覧・チャット・オーケストレーションの3ページの入れ物（仕様書 6.1）。
///
/// `ChatSession` と `OrchestrationModel` を1つずつ持ち、ページを移っても生かす。
/// チャットの開く・閉じる・コマンドの一覧・前面と後ろの扱いも、ここが受け持つ。
/// どのページが見えているかは、切り替えの選択の値で決める（6.1）。
struct SessionPagerView: View {
    let client: BridgeClient
    let tokenStore: DeviceTokenStore
    let sessionID: String
    let sessionName: String
    /// 一覧の右上の「接続先」ボタンで呼ぶ（段階6のまま）。
    let onOpenConnect: () -> Void
    /// 一覧で1件を選んだときに呼ぶ（6.1）。呼び出し元がセッションを選び直す。
    let onSelect: (_ id: String, _ name: String) -> Void

    @Environment(\.scenePhase) private var scenePhase
    @State private var session: ChatSession
    @State private var model: OrchestrationModel
    /// 見えているページ（6.1）。切り替えと `TabView` が共有する。
    @Binding private var selection: Page

    /// 3ページ（6.1）。並びは 一覧 → チャット → オーケストレーション。
    enum Page: Hashable {
        case list
        case chat
        case orchestration
    }

    init(
        client: BridgeClient,
        tokenStore: DeviceTokenStore = KeychainDeviceToken(),
        sessionID: String,
        sessionName: String,
        selection: Binding<Page>,
        onOpenConnect: @escaping () -> Void,
        onSelect: @escaping (_ id: String, _ name: String) -> Void
    ) {
        self.client = client
        self.tokenStore = tokenStore
        self.sessionID = sessionID
        self.sessionName = sessionName
        self.onOpenConnect = onOpenConnect
        self.onSelect = onSelect
        _session = State(initialValue: ChatSession(client: client, id: sessionID, name: sessionName))
        _model = State(initialValue: OrchestrationModel(client: client, sessionID: sessionID))
        _selection = selection
    }

    var body: some View {
        VStack(spacing: 0) {
            // 一覧のページでは、切り替えも「一覧」のボタンも出さない（6.1）。
            if selection != .list {
                topBar
            }

            TabView(selection: $selection) {
                SessionListView(
                    client: client,
                    tokenStore: tokenStore,
                    onOpenConnect: onOpenConnect,
                    onSelect: onSelect
                )
                .tag(Page.list)
                ChatView(session: session)
                    .tag(Page.chat)
                OrchestrationView(
                    agents: model.agents,
                    notice: model.notice,
                    showsRetry: model.showsRetry,
                    onRetry: {
                        model.retry()
                    }
                )
                .tag(Page.orchestration)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
        }
        .task {
            await session.open()
        }
        .task {
            await session.loadCommands()
        }
        .task {
            updateModel()
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                session.didBecomeActive()
            case .background:
                session.didEnterBackground()
            default:
                break
            }
            updateModel()
        }
        .onChange(of: selection) { _, page in
            switch page {
            case .list, .orchestration:
                // 一覧とオーケストレーションへ移るときは、キーボードを閉じる（6.1）。
                closeKeyboard()
            case .chat:
                break
            }
            updateModel()
        }
        .onChange(of: session.phase) { _, _ in
            updateModel()
        }
        .onDisappear {
            session.close()
            model.close()
        }
    }

    /// チャットとオーケストレーションの上に出す帯（6.1）。
    ///
    /// 左の「一覧」で一覧のページへ移る。切り替えの `Picker` は、この2ページの間だけで使う。
    private var topBar: some View {
        HStack(spacing: 12) {
            Button("一覧") {
                selection = .list
            }
            Picker("ページ", selection: $selection) {
                Text("チャット").tag(Page.chat)
                Text("オーケストレーション").tag(Page.orchestration)
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    /// 選択・前面・チャットの状態を、受信の仕組みに渡す（6.1、6.3）。
    ///
    /// オーケストレーションは見えていないので切る。チャットや一覧のページでは true にしない。
    private func updateModel() {
        model.update(
            isVisible: selection == .orchestration,
            isForeground: scenePhase == .active,
            chatPhase: session.phase
        )
    }

    /// キーボードを閉じる（6.1）。
    private func closeKeyboard() {
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder),
            to: nil,
            from: nil,
            for: nil
        )
    }
}
