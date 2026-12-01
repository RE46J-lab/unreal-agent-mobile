//
//  SessionListView.swift
//  UnrealAgentMobile
//

import Foundation
import Observation
import SwiftUI

/// セッションの一覧（仕様書 6章）。
///
/// 1件を選ぶと、画面を積まずに `onSelect` で呼び出し元に知らせる（6.1）。
struct SessionListView: View {
    let client: BridgeClient
    /// 右上の「接続先」ボタンで呼ぶ。
    let onOpenConnect: () -> Void
    /// 1件を選んだときに呼ぶ（6.1）。ID と名前を知らせる。
    let onSelect: (_ id: String, _ name: String) -> Void

    @State private var model: SessionListModel
    @Environment(\.scenePhase) private var scenePhase

    init(
        client: BridgeClient,
        tokenStore: DeviceTokenStore = KeychainDeviceToken(),
        onOpenConnect: @escaping () -> Void,
        onSelect: @escaping (_ id: String, _ name: String) -> Void
    ) {
        self.client = client
        self.onOpenConnect = onOpenConnect
        self.onSelect = onSelect
        _model = State(initialValue: SessionListModel(client: client, tokenStore: tokenStore))
    }

    var body: some View {
        List {
            content
        }
        .listStyle(.plain)
        .navigationTitle("セッション")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("接続先") {
                    onOpenConnect()
                }
            }
        }
        .refreshable {
            await model.load()
        }
        .task {
            await model.load()
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else {
                return
            }
            Task {
                await model.load()
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if case .failed(let message) = model.phase {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    Text(message)
                    Button("もう一度") {
                        Task {
                            await model.load()
                        }
                    }
                }
            }
        } else if model.sessions.isEmpty {
            if case .loading = model.phase {
                HStack {
                    Spacer()
                    ProgressView()
                    Spacer()
                }
            } else {
                Text("セッションがありません。PC で unreal を起動して作ってください")
                    .foregroundStyle(.secondary)
            }
        } else {
            Section {
                ForEach(model.sessions) { session in
                    Button {
                        onSelect(session.id, session.name)
                    } label: {
                        SessionRow(session: session)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Text(session.workspace)
                    }
                }
            }
        }
    }
}

/// 一覧の1件（仕様書 6章）。
private struct SessionRow: View {
    let session: SessionSummary

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(session.name)
                    .lineLimit(1)
                Text(workspaceText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if let updatedAt = session.updatedAt {
                Text(RelativeTime.text(for: updatedAt))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    /// `workspace` の最後の部分。`instance` が `default` でなければ後ろに付ける（6章）。
    private var workspaceText: String {
        let last = session.workspace
            .split(separator: "/", omittingEmptySubsequences: true)
            .last
            .map(String.init)
        let base = last ?? session.workspace
        if session.instance == "default" {
            return base
        }
        return "\(base)（\(session.instance)）"
    }
}

/// セッション一覧の画面の状態（仕様書 6章）。
@MainActor
@Observable
final class SessionListModel {
    enum Phase: Equatable {
        /// 一覧を読んでいる。
        case loading
        /// 一覧を読めた。
        case loaded
        /// 読めなかった。9.3 の文言を持つ。
        case failed(String)
    }

    /// ブリッジから届いた順のまま持つ（3.4）。並べ替えない。
    private(set) var sessions: [SessionSummary] = []
    private(set) var phase: Phase = .loading
    private(set) var isLoading = false

    private let client: BridgeClient
    private let tokenStore: DeviceTokenStore

    init(client: BridgeClient, tokenStore: DeviceTokenStore = KeychainDeviceToken()) {
        self.client = client
        self.tokenStore = tokenStore
    }

    /// `GET /sessions` を呼ぶ（仕様書 6章）。
    func load() async {
        guard !isLoading else {
            return
        }
        isLoading = true
        if sessions.isEmpty {
            phase = .loading
        }
        defer { isLoading = false }

        do {
            sessions = try await client.sessions()
            phase = .loaded
        } catch {
            if Task.isCancelled {
                return
            }
            if (error as? BridgeError)?.isUnauthorized == true {
                // トークンが使えなくなった。消して、ペアリングの画面に戻す（仕様書 11.4）。
                tokenStore.delete()
                NotificationCenter.default.post(name: PairingNotice.name, object: PairingNotice.message)
            }
            phase = .failed((error as? BridgeError)?.message ?? BridgeError.decoding.message)
        }
    }
}
