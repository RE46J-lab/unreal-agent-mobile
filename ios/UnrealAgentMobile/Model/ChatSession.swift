//
//  ChatSession.swift
//  UnrealAgentMobile
//

import Foundation
import Observation

/// チャット画面の状態。開く、つなぐ、つなぎ直す（仕様書 7章、12章）。
@MainActor
@Observable
final class ChatSession {
    enum Phase: Equatable {
        /// `open` の応答を待っている（7.1）。
        case opening
        /// 開いた。ストリームにつないでいる。
        case ready
        /// `open` に失敗した。文言を出す（7.1 の4）。
        case failed(String)
    }

    /// ブリッジとの接続の状態（12.4）。
    enum Connection: Equatable {
        case connected
        case reconnecting
        case stopped(String)
    }

    let id: String
    let name: String
    private(set) var phase: Phase = .opening
    private(set) var connection: Connection = .connected
    private(set) var store = PartStore()
    private(set) var isLoadingOlder = false
    private(set) var olderError: String?

    private let client: BridgeClient
    private let reconnectDelay: Duration

    /// いまのストリームの Task。二重に持たない（7.1）。
    private var streamTask: Task<Void, Never>?
    /// ストリームの世代。古い Task からの状態の更新を捨てる。
    private var streamGeneration = 0
    /// `open` の世代。古い `open` の応答を捨てる。
    private var openGeneration = 0
    /// 部品を捨てた世代。`loadOlder` の遅れた応答を捨てる。
    private var lifecycleGeneration = 0
    /// アプリが前面にいるか（12.1、12.2）。
    private var isForeground = true
    /// `close` の後か。遅れて届いた応答で、ストリームを始め直さない。
    private var isClosed = false

    init(
        client: BridgeClient,
        id: String,
        name: String,
        reconnectDelay: Duration = .seconds(2)
    ) {
        self.client = client
        self.id = id
        self.name = name
        self.reconnectDelay = reconnectDelay
    }

    /// 開いて、つなぐ（7.1）。
    func open() async {
        isClosed = false
        openGeneration += 1
        let generation = openGeneration
        // いまのストリームがあれば止める（何度呼ばれても二重に持たない）。
        stopStream()
        phase = .opening

        do {
            try await client.open(id: id)
        } catch is CancellationError {
            return
        } catch {
            guard generation == openGeneration else { return }
            // 失敗を1つに出す。つなぎ直しは動いていないので、帯は消す（7.1、12.3、12.4）。
            connection = .connected
            phase = .failed(message(for: error))
            return
        }
        guard generation == openGeneration else { return }

        phase = .ready
        connection = .connected
        if isForeground, !isClosed {
            // ストリームは別の Task で始め、`open()` はすぐ返る（7.1）。
            startStream()
        }
    }

    /// 古い履歴を読む（7.6）。
    func loadOlder() async {
        guard !isLoadingOlder,
              store.status?.olderHistory == true,
              let before = oldestHistoryID
        else {
            return
        }
        let generation = lifecycleGeneration
        isLoadingOlder = true
        olderError = nil
        defer { isLoadingOlder = false }

        do {
            let page = try await client.history(id: id, before: before)
            guard generation == lifecycleGeneration, !isClosed else { return }
            store.insertOlderHistory(page.parts)
        } catch {
            guard generation == lifecycleGeneration, !isClosed else { return }
            olderError = message(for: error)
        }
    }

    /// アプリが前面に戻った（12.1）。覚えた ID で、すぐにつなぎ直す。
    func didBecomeActive() {
        isForeground = true
        guard phase == .ready, !isClosed else { return }
        startStream()
    }

    /// アプリが後ろに回った。ストリームを切る（12.2）。
    ///
    /// 部品と、覚えたイベントの ID はそのまま残す。
    func didEnterBackground() {
        isForeground = false
        stopStream()
    }

    /// チャット画面を離れた。ストリームを切り、部品を捨てる（7.5）。
    func close() {
        isClosed = true
        openGeneration += 1
        lifecycleGeneration += 1
        stopStream()
        store.resetAll()
        store.forgetLastEventID()
    }

    // MARK: - ストリーム（10章、12章）

    /// ストリームを別の Task で始める。すでにあれば止める（7.1）。
    private func startStream() {
        streamTask?.cancel()
        streamGeneration += 1
        let generation = streamGeneration
        streamTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.runStream(generation: generation)
        }
    }

    /// いまのストリームを止める。取り消しは失敗として扱わない（12.1）。
    private func stopStream() {
        streamGeneration += 1
        streamTask?.cancel()
        streamTask = nil
    }

    /// つないで、終わったら待って、つなぎ直す（12.1）。
    private func runStream(generation: Int) async {
        while generation == streamGeneration, !Task.isCancelled, isForeground, !isClosed {
            let lastEventID = store.lastEventID
            do {
                try await client.stream(id: id, lastEventID: lastEventID).run { [weak self] event in
                    await self?.receive(event, generation: generation)
                }
                guard generation == streamGeneration, !Task.isCancelled else { return }
                // 普通に終わった。待ってから、覚えた ID でつなぎ直す（12.1）。
                connection = .reconnecting
            } catch {
                guard generation == streamGeneration, !Task.isCancelled else { return }
                guard handle(error) else { return }
            }

            do {
                try await Task.sleep(for: reconnectDelay)
            } catch {
                return
            }
        }
    }

    /// 接続の失敗を、12.3 の規則で扱う。つなぎ直すなら真。
    private func handle(_ error: Error) -> Bool {
        guard let bridgeError = error as? BridgeError else {
            // 分類できない失敗は、通信できないものとして扱う（12.3）。
            connection = .reconnecting
            return true
        }
        if bridgeError.isNotOpen {
            // 開いた記録が消えている。`open` をやり直す（12.3）。
            connection = .reconnecting
            reopen()
            return false
        }
        if let status = bridgeError.statusCode, (400..<500).contains(status) {
            // ほかの 4xx。つなぎ直しをやめる（12.3、C7）。
            connection = .stopped(bridgeError.message)
            return false
        }
        // 5xx、通信できない、応答を読めない。待ってからつなぎ直す（12.3）。
        connection = .reconnecting
        return true
    }

    /// `open` をやり直す。いまのストリーム Task の外で動かす。
    private func reopen() {
        let generation = openGeneration
        Task { @MainActor [weak self] in
            guard let self, !self.isClosed, generation == self.openGeneration else { return }
            await self.open()
        }
    }

    /// イベントを1つ、部品に適用する（10.3）。
    private func receive(_ event: SSEEvent, generation: Int) {
        guard generation == streamGeneration, !Task.isCancelled, !isClosed else { return }
        // イベントが届いた。接続できている（10.1）。
        connection = .connected
        switch store.apply(event) {
        case .applied, .ignored:
            break
        case .reconnect:
            // `data` が読めない。接続を切り、覚えた ID を捨てて、つなぎ直す（10.3、A10）。
            store.forgetLastEventID()
            connection = .reconnecting
            startStream()
        }
    }

    // MARK: - 古い履歴（7.6）

    /// `before` に使う、先頭の履歴の部品の ID（7.6）。
    ///
    /// 履歴の部品とは、持っている `message` と `tools` のうち、最も前にあるもの。
    private var oldestHistoryID: String? {
        for part in store.history {
            switch part.kind {
            case .message, .tools:
                return part.id
            case .status, .approval, .draft, .unknown:
                continue
            }
        }
        return nil
    }

    /// 表示する文言（9.3）。
    private func message(for error: Error) -> String {
        (error as? BridgeError)?.message ?? BridgeError.decoding.message
    }
}
