//
//  ContentView.swift
//  UnrealAgentMobile
//

import Combine
import Foundation
import SwiftUI

/// 端末のトークンが使えなくなったときの合図と、ペアリングの画面に出す文言（仕様書 11.4）。
nonisolated enum PairingNotice {
    /// 401 `unauthorized` を受けた合図。`object` に `message` を入れて送る。
    static let name = Notification.Name("UnrealAgentMobile.deviceTokenRejected")

    /// ペアリングの画面に出す文言（仕様書 11.4）。
    static let message = "この iPhone はペアリングされていないか、PC で無効にされました。もう一度ペアリングしてください"
}

/// 根の画面。URL とトークンの両方があれば一覧（`MainView`）から、なければ
/// ペアリングの画面から始める（仕様書 11.1、11.4、段階8の 6.1）。
struct ContentView: View {
    private let settings: BridgeSettings
    private let tokenStore: DeviceTokenStore

    /// 一覧に使う URL。ペアリングの画面を出すときは nil。
    @State private var bridgeURL: URL?
    /// 一覧に使うトークン。使えなくなったら nil にして、ペアリングの画面に戻す（仕様書 11.4）。
    @State private var token: String?
    /// ペアリングの画面に入れておく URL。トークンが消えても残す（仕様書 11.4）。
    @State private var savedURL: URL?
    /// ペアリングの画面に出す文言。401 `unauthorized` の後だけ入る（仕様書 11.4）。
    @State private var notice: String?
    /// 一覧の右上の「接続先」で、ペアリングの画面を開いている（仕様書 11.1）。
    @State private var isShowingConnect = false

    init(
        settings: BridgeSettings = BridgeSettings(),
        tokenStore: DeviceTokenStore = KeychainDeviceToken()
    ) {
        self.settings = settings
        self.tokenStore = tokenStore
        let savedURL = settings.savedURL
        let isPaired = Self.isPaired(settings: settings, tokenStore: tokenStore)
        _bridgeURL = State(initialValue: isPaired ? savedURL : nil)
        _token = State(initialValue: isPaired ? tokenStore.load() : nil)
        _savedURL = State(initialValue: savedURL)
    }

    /// 起動の決まり（仕様書 14.3 の W7）。URL とトークンの両方があれば、一覧から始める。
    /// どちらか欠けたら、ペアリングの画面から始める。端末の ID は要らない。
    static func isPaired(settings: BridgeSettings, tokenStore: DeviceTokenStore) -> Bool {
        settings.savedURL != nil && tokenStore.load() != nil
    }

    var body: some View {
        NavigationStack {
            root
                .navigationDestination(isPresented: $isShowingConnect) {
                    connectView { url in
                        isShowingConnect = false
                        paired(url)
                    }
                }
        }
        .onReceive(NotificationCenter.default.publisher(for: PairingNotice.name)) { notification in
            // トークンは送った側が消している。URL と端末の ID は残す（仕様書 11.4）。
            bridgeURL = nil
            token = nil
            savedURL = settings.savedURL
            notice = notification.object as? String ?? PairingNotice.message
            isShowingConnect = false
        }
    }

    @ViewBuilder
    private var root: some View {
        if let bridgeURL, let token {
            MainView(
                client: BridgeClient(baseURL: bridgeURL, token: token),
                tokenStore: tokenStore,
                onOpenConnect: {
                    isShowingConnect = true
                }
            )
            // URL かトークンが変わったら、根を作り直す。右上の「接続先」から同じ URL で
            // ペアリングし直すと、トークンだけが変わる（仕様書 11.1）。
            .id("\(bridgeURL.absoluteString)#\(token)")
        } else {
            connectView { url in
                paired(url)
            }
        }
    }

    /// ペアリングの画面（仕様書 11.1）。URL は入れておき、コードは空から始める。
    private func connectView(_ onConnected: @escaping (URL) -> Void) -> some View {
        ConnectView(
            initialText: savedURL?.absoluteString ?? "",
            notice: notice,
            settings: settings,
            tokenStore: tokenStore,
            onConnected: onConnected
        )
    }

    /// ペアリングできた。保存されたトークンで、一覧に移る（仕様書 11.1）。
    private func paired(_ url: URL) {
        savedURL = url
        bridgeURL = url
        token = tokenStore.load()
        notice = nil
    }
}

#Preview {
    ContentView()
}
