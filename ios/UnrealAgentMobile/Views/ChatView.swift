//
//  ChatView.swift
//  UnrealAgentMobile
//

import SwiftUI

/// チャットの画面（仕様書 7章、11章、12章）。
struct ChatView: View {
    /// 開く・閉じるは入れ物（`SessionPagerView`）が扱う（仕様書 6.1）。ここでは受け取るだけ。
    let session: ChatSession
    /// 本体の、いちばん上に見えている部品の id（7.6 で読んでいる位置を戻すのに使う）。
    @State private var topVisibleID: String?
    /// 末尾を見ているか（7.2）。
    @State private var isFollowingBottom = true
    /// 古い履歴を足した後に戻す位置（7.6）。
    @State private var restoreTargetID: String?
    /// 下から出している画面（11.3、12.2、12.3、12.4）。nil なら閉じている。
    @State private var bottomSheet: BottomSheet?
    /// 共有する中身（12.4）。`share` は開いたら閉じるので、ここに写してから出す。
    @State private var shareContent: ShareReply?
    /// まとまりを開いているか（6.2）。まとまりの ID ごとに持つ。初めはすべて畳む。
    @State private var openGroups = ToolGroupOpenState()
    /// 詳細のシートに出す宛先（6.3、6.4）。nil なら閉じている。
    @State private var toolDetail: ToolDetailTarget?

    private static let bottomID = "chat.bottom"
    private static let olderHistoryID = "chat.olderHistory"
    private static let draftID = "chat.draft"

    /// 下から出す画面（11.3 の一覧、12.2 のシート、12.3 のピッカー、12.4 の共有）。
    private enum BottomSheet: String, Identifiable {
        case commands
        case reply
        case picker
        case share

        var id: String {
            rawValue
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            noticeBanner
            ChatStatusBannerView(
                status: session.store.status,
                connection: session.connection,
                onRetry: retryOpen
            )
            openStateRow
                .padding(.horizontal, 16)
            content
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            CommandComposerView(
                session: session,
                onOpenCommands: {
                    bottomSheet = .commands
                }
            )
        }
        .sheet(item: $bottomSheet) { kind in
            sheetContent(kind)
        }
        .onChange(of: session.sheet) { _, reply in
            follow(reply != nil, kind: .reply)
        }
        .onChange(of: session.picker) { _, reply in
            follow(reply != nil, kind: .picker)
        }
        .onChange(of: session.share) { _, reply in
            presentShare(reply)
        }
        .onChange(of: bottomSheet) { previous, current in
            guard let previous, previous != current else {
                return
            }
            closeSheet(previous)
            if current == nil {
                showPendingReply()
            }
        }
    }

    /// 上部の題と副題（7.2、7.4）。
    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(session.name)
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

    /// 上部の通知の帯（12.1）。
    @ViewBuilder
    private var noticeBanner: some View {
        if let notice = session.notice {
            NoticeBannerView(
                notice: notice,
                onDismiss: {
                    session.dismissNotice()
                },
                onRetry: {
                    Task {
                        await session.send(line: "/retry")
                    }
                }
            )
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
    }

    /// 本体。履歴の部品、`draft`、`approval` の順（7.2）。
    private var content: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 12) {
                    olderHistoryRow
                        .id(Self.olderHistoryID)
                    ForEach(ToolGroups.rows(from: session.store.history)) { row in
                        switch row {
                        case .part(let part):
                            PartRowView(
                                part: part,
                                canExport: session.canExport(part),
                                onCopy: {
                                    copyPart(part)
                                },
                                onShare: {
                                    sharePart(part)
                                }
                            )
                        case .group(let group):
                            ToolGroupView(
                                group: group,
                                isOpen: openGroups.isOpen(group.id),
                                onToggle: {
                                    openGroups.toggle(group.id)
                                },
                                onOpenDetail: { target in
                                    toolDetail = target
                                }
                            )
                        }
                    }
                    if let draft = session.store.draft {
                        DraftPartRow(draft: draft)
                            .id(Self.draftID)
                    }
                    ForEach(session.store.approvals, id: \.operation) { approval in
                        ApprovalPartRow(
                            approval: approval,
                            isDeciding: session.decidingOperations.contains(approval.operation),
                            onDecide: { allow in
                                Task {
                                    await session.decide(operation: approval.operation, allow: allow)
                                }
                            }
                        )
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
            .sheet(item: $toolDetail) { target in
                ToolDetailView(session: session, target: target)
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
            proxy.scrollTo(restoredRowID(for: target), anchor: .top)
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

    /// 古い履歴を足した後に戻す行の ID（6.2）。
    ///
    /// 戻す先のまとまりが前に伸びて ID が変わったときは、もとの最初の部品を含む
    /// まとまりに戻す。まとまりの ID は `g.` を除くと最初の部品の ID。
    private func restoredRowID(for rowID: String) -> String {
        let partID = rowID.hasPrefix("g.") ? String(rowID.dropFirst(2)) : rowID
        let rows = ToolGroups.rows(from: session.store.history)
        return ToolGroups.rowID(containingPartID: partID, in: rows) ?? rowID
    }

    private func retryOpen() {
        Task {
            await session.open()
        }
    }

    // MARK: - 下から出す画面（11.3、12.2、12.3、12.4）

    @ViewBuilder
    private func sheetContent(_ kind: BottomSheet) -> some View {
        switch kind {
        case .commands:
            CommandListSheetView(
                commands: session.commands,
                isLoading: session.isLoadingCommands,
                onSelect: { name in
                    bottomSheet = nil
                    // 入力欄の文は変えない（11.3）。
                    Task {
                        await session.send(line: name)
                    }
                },
                onClose: {
                    bottomSheet = nil
                }
            )
        case .reply:
            if let sheet = session.sheet {
                ReplySheetView(sheet: sheet) {
                    bottomSheet = nil
                }
            }
        case .picker:
            if let picker = session.picker {
                PickerSheetView(
                    picker: picker,
                    isPicking: session.isPicking,
                    onSelect: { option in
                        Task {
                            await session.select(option: option)
                        }
                    },
                    onBack: {
                        Task {
                            await session.pickBack()
                        }
                    },
                    onClose: {
                        // 閉じるだけ。ブリッジには何も送らない（12.3）。
                        bottomSheet = nil
                    }
                )
            }
        case .share:
            if let shareContent {
                ActivityShareView(title: shareContent.title, text: shareContent.text) {
                    bottomSheet = nil
                }
            }
        }
    }

    /// `sheet` と `picker` が届いたかを見て、下から出す（12.2、12.3）。
    private func follow(_ isPresent: Bool, kind: BottomSheet) {
        if isPresent {
            bottomSheet = kind
        } else if bottomSheet == kind {
            // 応答で中身が消えた。画面も閉じる。
            bottomSheet = nil
        }
    }

    /// 共有の画面を出す（12.4）。開いたら `dismissShare()`。
    private func presentShare(_ reply: ShareReply?) {
        guard let reply else {
            return
        }
        shareContent = reply
        session.dismissShare()
        if bottomSheet != .share {
            bottomSheet = .share
        }
    }

    /// 閉じた画面の後始末。
    private func closeSheet(_ kind: BottomSheet) {
        switch kind {
        case .commands:
            break
        case .reply:
            session.dismissSheet()
        case .picker:
            session.dismissPicker()
        case .share:
            shareContent = nil
        }
    }

    /// 閉じた後に、まだ出していない応答があれば出す。
    private func showPendingReply() {
        if session.picker != nil {
            bottomSheet = .picker
        } else if session.sheet != nil {
            bottomSheet = .reply
        }
    }

    // MARK: - 長押し（12.6）

    /// 長押しのメニューの「コピー」。クリップボードと通知はセッションが扱う（12.5）。
    private func copyPart(_ part: Part) {
        Task {
            await session.copyPart(part.id)
        }
    }

    /// 長押しのメニューの「共有」（12.6）。
    private func sharePart(_ part: Part) {
        Task {
            await session.sharePart(part.id)
        }
    }
}
