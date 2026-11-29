//
//  ConnectView.swift
//  UnrealAgentMobile
//

import Observation
import SwiftUI

/// ペアリング済みの表示（仕様書 11.1）。端末の ID がなければ nil。
///
/// `mobile revoke` で、どの端末かを見分けるために出す。
nonisolated func pairingStatusText(deviceID: String?) -> String? {
    guard let deviceID else {
        return nil
    }
    return "ペアリング済み（ID \(deviceID)）"
}

/// ペアリングの画面（仕様書 11.1、11.2）。
struct ConnectView: View {
    /// 401 `unauthorized` の後に出す文言（仕様書 11.4）。
    private let notice: String?

    @State private var model: PairingModel
    @State private var text: String
    @State private var code = ""
    @State private var name = "iPhone"

    init(
        initialText: String = "",
        notice: String? = nil,
        settings: BridgeSettings = BridgeSettings(),
        tokenStore: DeviceTokenStore = KeychainDeviceToken(),
        onConnected: @escaping (URL) -> Void
    ) {
        _text = State(initialValue: initialText)
        _model = State(
            initialValue: PairingModel(settings: settings, tokenStore: tokenStore, onPaired: onConnected)
        )
        self.notice = notice
    }

    var body: some View {
        Form {
            Section {
                TextField("https://<マシン名>.<tailnet名>.ts.net", text: $text)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("XXXX-XXXX", text: $code)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                TextField("端末の名前", text: $name)
            } footer: {
                Text(
                    "PC で unreal-agent mobile pair を実行すると、コードが出ます。"
                        + "接続先は、tailscale serve status に出る https の URL です。"
                        + "シミュレーターでは http://127.0.0.1:8787 です"
                )
            }

            if let status = pairingStatusText(deviceID: model.savedDeviceID) {
                Section {
                    Text(status)
                        .foregroundStyle(.secondary)
                }
            }

            if let message = model.message ?? notice {
                Section {
                    Text(message)
                        .foregroundStyle(.red)
                }
            }

            Section {
                Button {
                    Task {
                        await model.pair(urlText: text, code: code, name: name)
                    }
                } label: {
                    HStack {
                        Text("ペアリング")
                        if model.isSubmitting {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(model.isSubmitting)
            }
        }
        .navigationTitle("ペアリング")
    }
}

/// ペアリングの画面の状態と、`POST /pair` の送信（仕様書 11.1、11.2）。
@MainActor
@Observable
final class PairingModel {
    /// 画面に出す文言。失敗したときだけ入る（仕様書 11.1）。
    private(set) var message: String?
    /// `POST /pair` を送っている。送っている間は、ボタンを押せない（仕様書 11.1）。
    private(set) var isSubmitting = false

    private let settings: BridgeSettings
    private let tokenStore: DeviceTokenStore
    /// 送信に使う `URLSession`。テストでは差し替える。
    private let session: URLSession
    /// ペアリングできたときに呼ぶ。呼び出し側で一覧へ移る（仕様書 11.1）。
    private let onPaired: (URL) -> Void

    init(
        settings: BridgeSettings = BridgeSettings(),
        tokenStore: DeviceTokenStore = KeychainDeviceToken(),
        session: URLSession = .shared,
        onPaired: @escaping (URL) -> Void
    ) {
        self.settings = settings
        self.tokenStore = tokenStore
        self.session = session
        self.onPaired = onPaired
    }

    /// ペアリング済みの端末の ID（仕様書 11.1）。トークンが保存されているときだけ返す。
    ///
    /// トークンが使えなくなっても ID は残す（仕様書 11.4）が、「ペアリング済み」とは出さない。
    var savedDeviceID: String? {
        guard tokenStore.load() != nil else {
            return nil
        }
        return settings.savedDeviceID
    }

    /// URL の形を確かめてから `POST /pair` を送る（仕様書 11.1、11.5）。
    ///
    /// 成功したら URL と端末の ID を `UserDefaults` に、トークンをキーチェーンに保存して（11.2）、
    /// 一覧へ移る。前のトークンがあれば置き換える。失敗したら何も保存しない（前のトークンも残す）。
    func pair(urlText: String, code: String, name: String) async {
        guard !isSubmitting else {
            return
        }
        message = nil
        guard let url = BridgeSettings.validate(urlText) else {
            message = "URL の形が正しくありません。Tailscale の https の URL を入れてください"
            return
        }
        isSubmitting = true
        defer { isSubmitting = false }

        let reply: PairReply
        do {
            reply = try await BridgeClient(baseURL: url, session: session).pair(code: code, name: name)
        } catch {
            // 何も保存しない。前のトークンも、そのまま残す（仕様書 11.1、11.4）。
            message = (error as? BridgeError)?.message ?? BridgeError.decoding.message
            return
        }
        settings.save(url)
        settings.saveDeviceID(reply.device.id)
        tokenStore.save(reply.token)
        onPaired(url)
    }
}
