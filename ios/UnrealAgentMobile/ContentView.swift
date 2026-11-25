//
//  ContentView.swift
//  UnrealAgentMobile
//

import SwiftUI

/// 根の画面。接続先が保存されていれば一覧から、なければ接続先の入力から始める（仕様書 4章）。
struct ContentView: View {
    @State private var bridgeURL: URL?
    @State private var isShowingConnect = false

    init() {
        _bridgeURL = State(initialValue: BridgeSettings().savedURL)
    }

    var body: some View {
        NavigationStack {
            root
                .navigationDestination(isPresented: $isShowingConnect) {
                    ConnectView(initialText: bridgeURL?.absoluteString ?? "") { url in
                        bridgeURL = url
                        isShowingConnect = false
                    }
                }
        }
    }

    @ViewBuilder
    private var root: some View {
        if let bridgeURL {
            SessionListView(
                client: BridgeClient(baseURL: bridgeURL),
                onOpenConnect: {
                    isShowingConnect = true
                }
            )
            .id(bridgeURL)
        } else {
            ConnectView { url in
                bridgeURL = url
            }
        }
    }
}

#Preview {
    ContentView()
}
