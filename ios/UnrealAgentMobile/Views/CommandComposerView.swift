//
//  CommandComposerView.swift
//  UnrealAgentMobile
//

import SwiftUI

/// 入力欄と送信ボタン（仕様書 11.2、11.3、11.4）。
///
/// 応答が届かなかったときは、入力欄の文を残したまま「送れたか分かりません」を出す。
/// 停止のボタンは置かない（11.5）。
struct CommandComposerView: View {
    @Bindable var session: ChatSession
    /// 左のボタンでコマンドの一覧を出す（11.3）。
    let onOpenCommands: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if isSending {
                sendingRow
            }
            if case .failed = session.sendState {
                failedRow
            }
            HStack(spacing: 8) {
                commandsButton
                TextField("入力", text: $session.inputText)
                    .textFieldStyle(.roundedBorder)
                sendButton
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar, ignoresSafeAreaEdges: .bottom)
    }

    /// コマンドの一覧を開くボタン。送信中でも一覧は開ける（11.3）。
    private var commandsButton: some View {
        Button(action: onOpenCommands) {
            Image(systemName: "list.bullet")
                .frame(width: 22, height: 22)
        }
        .buttonStyle(.bordered)
        .accessibilityLabel("コマンドの一覧")
    }

    /// 送っている間の「送信中」。入力欄の上に出す（11.2）。
    private var sendingRow: some View {
        HStack(spacing: 6) {
            ProgressView()
                .controlSize(.mini)
            Text("送信中")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// 送信ボタン。送信中は押せなくする（11.2）。
    ///
    /// 入力欄は送信中でも編集できる（14.3 の R4）。
    private var sendButton: some View {
        Button(action: send) {
            Text("送信")
        }
        .buttonStyle(.borderedProminent)
        .disabled(isSending)
    }

    /// 応答が届かなかったとき（11.4）。「もう一度送る」は同じ `id` と文で送り直す。
    private var failedRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption2)
            Text("送れたか分かりません")
                .font(.caption)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("もう一度送る") {
                Task {
                    await session.sendAgain()
                }
            }
            .font(.caption)
            .buttonStyle(.bordered)
        }
        .foregroundStyle(.orange)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }

    private var isSending: Bool {
        session.sendState == .sending
    }

    private func send() {
        guard !isSending else {
            return
        }
        Task {
            await session.send()
        }
    }
}

/// コマンドの一覧（仕様書 11.3）。
///
/// `name` と `description` を並べる。選ぶとその名前を行として送る。入力欄の文は変えない。
struct CommandListSheetView: View {
    let commands: [CommandEntry]
    /// 一覧を読んでいる（11.3）。
    let isLoading: Bool
    let onSelect: (String) -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("コマンド")
                    .font(.headline)
                Spacer(minLength: 8)
                Button("閉じる", action: onClose)
                    .font(.callout)
            }
            if isLoading {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("読み込み中")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            if commands.isEmpty {
                if !isLoading {
                    Text("コマンドはありません")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(commands.enumerated()), id: \.offset) { _, entry in
                            Button {
                                onSelect(entry.name)
                            } label: {
                                row(entry)
                            }
                            .buttonStyle(.plain)
                            Divider()
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func row(_ entry: CommandEntry) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(entry.name)
                .font(.system(.callout, design: .monospaced).weight(.medium))
                .multilineTextAlignment(.leading)
            if !entry.description.isEmpty {
                Text(entry.description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }
}
