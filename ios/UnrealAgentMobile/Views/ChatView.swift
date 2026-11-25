//
//  ChatView.swift
//  UnrealAgentMobile
//

import SwiftUI

/// チャットの画面（読むだけ。仕様書 7章）。
struct ChatView: View {
    let client: BridgeClient
    let sessionID: String
    let sessionName: String

    @Environment(\.scenePhase) private var scenePhase
    @State private var session: ChatSession
    /// 本体の、いちばん上に見えている部品の id（7.6 で読んでいる位置を戻すのに使う）。
    @State private var topVisibleID: String?
    /// 末尾を見ているか（7.2）。
    @State private var isFollowingBottom = true
    /// 古い履歴を足した後に戻す位置（7.6）。
    @State private var restoreTargetID: String?

    private static let bottomID = "chat.bottom"
    private static let olderHistoryID = "chat.olderHistory"
    private static let draftID = "chat.draft"

    init(client: BridgeClient, sessionID: String, sessionName: String) {
        self.client = client
        self.sessionID = sessionID
        self.sessionName = sessionName
        _session = State(initialValue: ChatSession(client: client, id: sessionID, name: sessionName))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            ChatStatusBannerView(
                status: session.store.status,
                connection: session.connection,
                onRetry: retryOpen
            )
            openStateRow
                .padding(.horizontal, 16)
            content
        }
        .task {
            await session.open()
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
        }
        .onDisappear {
            session.close()
        }
    }

    /// 上部の題と副題（7.2、7.4）。
    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(sessionName)
                .font(.headline)
                .lineLimit(1)
                .truncationMode(.tail)
            ChatStatusSummaryView(status: session.store.status)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 8)
    }

    /// 本体。履歴の部品、`draft`、`approval` の順（7.2）。
    private var content: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 12) {
                    olderHistoryRow
                        .id(Self.olderHistoryID)
                    ForEach(session.store.history) { part in
                        PartRowView(part: part)
                    }
                    if let draft = session.store.draft {
                        DraftPartRow(draft: draft)
                            .id(Self.draftID)
                    }
                    ForEach(session.store.approvals, id: \.operation) { approval in
                        ApprovalPartRow(approval: approval)
                            .id("approval.\(approval.operation)")
                    }
                    bottomMarker
                }
                .scrollTargetLayout()
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .scrollPosition(id: $topVisibleID)
            .defaultScrollAnchor(.bottom)
            .onChange(of: contentSignature) { _, _ in
                followContentChange(proxy: proxy)
            }
        }
    }

    /// 開く前と、開くのに失敗したときの表示（7.1）。
    @ViewBuilder
    private var openStateRow: some View {
        switch session.phase {
        case .opening:
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("開いています")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.vertical, 4)
        case .failed(let message):
            VStack(alignment: .leading, spacing: 8) {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.leading)
                Button("もう一度", action: retryOpen)
                    .buttonStyle(.bordered)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.red.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color.red.opacity(0.4), lineWidth: 1)
            )
        case .ready:
            EmptyView()
        }
    }

    /// 古い履歴を読むボタン（7.6）。
    @ViewBuilder
    private var olderHistoryRow: some View {
        if session.store.status?.olderHistory == true {
            VStack(spacing: 6) {
                Button(action: loadOlderHistory) {
                    HStack(spacing: 6) {
                        if session.isLoadingOlder {
                            ProgressView()
                                .controlSize(.mini)
                        }
                        Text("前の会話を読み込む")
                    }
                    .font(.callout)
                }
                .buttonStyle(.bordered)
                .disabled(session.isLoadingOlder)

                if let olderError = session.olderError {
                    Text(olderError)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    /// 末尾の目印。見えている間は末尾を追う（7.2）。
    private var bottomMarker: some View {
        Color.clear
            .frame(height: 1)
            .id(Self.bottomID)
            .onAppear {
                isFollowingBottom = true
            }
            .onDisappear {
                isFollowingBottom = false
            }
    }

    /// 中身が変わったかを比べるための文字列（7.2）。
    private var contentSignature: String {
        let store = session.store
        let draftCount = store.draft.map { String($0.text.count) } ?? "-"
        let approvals = store.approvals.map(\.operation).joined(separator: ",")
        let olderHistory = store.status?.olderHistory == true ? "older" : "-"
        let olderError = session.olderError ?? "-"
        let loading = session.isLoadingOlder ? "loading" : "-"
        return [
            phaseKey(session.phase),
            String(store.history.count),
            store.history.last?.id ?? "-",
            draftCount,
            approvals,
            olderHistory,
            olderError,
            loading,
        ].joined(separator: "|")
    }

    private func phaseKey(_ phase: ChatSession.Phase) -> String {
        switch phase {
        case .opening:
            return "opening"
        case .ready:
            return "ready"
        case .failed:
            return "failed"
        }
    }

    /// 中身が変わったときのスクロール（7.2、7.6）。
    private func followContentChange(proxy: ScrollViewProxy) {
        if let target = restoreTargetID {
            // 古い履歴を足した。読んでいた部品を同じ位置に置き直す（7.6）。
            restoreTargetID = nil
            proxy.scrollTo(target, anchor: .top)
            return
        }
        guard isFollowingBottom else {
            return
        }
        proxy.scrollTo(Self.bottomID, anchor: .bottom)
    }

    /// 古い履歴を読む（7.6）。
    private func loadOlderHistory() {
        guard !session.isLoadingOlder else {
            return
        }
        restoreTargetID = anchorIDForOlderHistory()
        Task {
            await session.loadOlder()
            // 履歴が増えなかったときに、戻す位置を残さない。
            try? await Task.sleep(for: .milliseconds(500))
            restoreTargetID = nil
        }
    }

    private func anchorIDForOlderHistory() -> String? {
        if let topVisibleID, topVisibleID != Self.bottomID {
            return topVisibleID
        }
        return session.store.history.first?.id
    }

    private func retryOpen() {
        Task {
            await session.open()
        }
    }
}
