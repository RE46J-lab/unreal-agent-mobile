//
//  SessionPagerView.swift
//  UnrealAgentMobile
//

import SwiftUI
import UIKit

/// チャットとオーケストレーションの2ページの入れ物（仕様書 6.1）。
///
/// `ChatSession` と `OrchestrationModel` を1つずつ持ち、ページを移っても生かす。
/// チャットの開く・閉じる・コマンドの一覧・前面と後ろの扱いも、ここが受け持つ。
/// どちらのページが見えているかは、切り替えの選択の値で決める（6.1）。
struct SessionPagerView: View {
    let client: BridgeClient
    let sessionID: String
    let sessionName: String

    @Environment(\.scenePhase) private var scenePhase
    @State private var session: ChatSession
    @State private var model: OrchestrationModel
    /// 見えているページ（6.1）。切り替えと `TabView` が共有する。
    @State private var selection: Page = .chat

    /// 2ページ（6.1）。
    private enum Page: Hashable {
        case chat
        case orchestration
    }

    init(client: BridgeClient, sessionID: String, sessionName: String) {
        self.client = client
        self.sessionID = sessionID
        self.sessionName = sessionName
        _session = State(initialValue: ChatSession(client: client, id: sessionID, name: sessionName))
        _model = State(initialValue: OrchestrationModel(client: client, sessionID: sessionID))
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("ページ", selection: $selection) {
                Text("チャット").tag(Page.chat)
                Text("オーケストレーション").tag(Page.orchestration)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)

            TabView(selection: $selection) {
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
            if page == .orchestration {
                // オーケストレーションへ移るときは、キーボードを閉じる（6.1）。
                closeKeyboard()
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

    /// 選択・前面・チャットの状態を、受信の仕組みに渡す（6.1、6.3）。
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
