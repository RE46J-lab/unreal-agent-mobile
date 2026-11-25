//
//  ConnectView.swift
//  UnrealAgentMobile
//

import SwiftUI

/// 接続先の入力（仕様書 5章）。
struct ConnectView: View {
    /// 一覧を取れたときに呼ぶ。呼び出し側で一覧へ移る。
    let onConnected: (URL) -> Void

    @State private var text: String
    @State private var errorMessage: String?
    @State private var isConnecting = false

    init(initialText: String = "", onConnected: @escaping (URL) -> Void) {
        _text = State(initialValue: initialText)
        self.onConnected = onConnected
    }

    var body: some View {
        Form {
            Section {
                TextField("http://127.0.0.1:8787", text: $text)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit {
                        connect()
                    }
            } footer: {
                Text("ブリッジの URL を入れてください")
            }

            if let errorMessage {
                Section {
                    Text(errorMessage)
                        .foregroundStyle(.red)
                }
            }

            Section {
                Button {
                    connect()
                } label: {
                    HStack {
                        Text("接続")
                        if isConnecting {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(isConnecting)
            }
        }
        .navigationTitle("接続先")
    }

    /// 形を確かめ、`GET /sessions` を呼び、成功したら保存して一覧へ移る（5章）。
    private func connect() {
        guard !isConnecting else {
            return
        }
        errorMessage = nil
        guard let url = BridgeSettings.validate(text) else {
            errorMessage = "URL の形が正しくありません"
            return
        }
        isConnecting = true
        Task {
            do {
                _ = try await BridgeClient(baseURL: url).sessions()
            } catch {
                errorMessage = (error as? BridgeError)?.message ?? BridgeError.decoding.message
                isConnecting = false
                return
            }
            isConnecting = false
            BridgeSettings().save(url)
            onConnected(url)
        }
    }
}
