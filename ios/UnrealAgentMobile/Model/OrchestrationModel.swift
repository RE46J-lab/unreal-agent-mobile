//
//  OrchestrationModel.swift
//  UnrealAgentMobile
//

import Foundation
import Observation

/// オーケストレーションのページの受信（仕様書 6.3）。
///
/// ページが見えていて、アプリが前面にあり、チャットが開けている間だけ、
/// `GET /sessions/{id}/orchestration` のストリームにつなぐ。どれかが外れたら切る。
/// 切っても、届いた中身は残す。
@MainActor
@Observable
final class OrchestrationModel {
    /// つなぎ直すときに出す文言（6.3）。
    static let reconnectingNotice = "ブリッジにつなぎ直しています"
    /// 404 のときに出す文言（6.3）。
    static let unsupportedNotice = "接続先のブリッジは、この画面に対応していません"
    /// チャットを開けていないときに出す文言（6.3）。
    static let chatNotOpenNotice = "セッションを開けていません。チャットの画面で確かめてください"

    /// 届いた中身（6.3）。切っても残す。
    private(set) var agents = OrchestrationAgents()
    /// 画面に出す文言（6.3）。出さないときは nil。
    private(set) var notice: String?
    /// 「もう一度」を出すか（6.3）。
    private(set) var showsRetry = false

    private let client: BridgeClient
    private let sessionID: String
    /// トークンの保存先（6.3、段階6の11.4）。401 を受けたら消す。
    private let tokenStore: DeviceTokenStore
    /// つなぎ直すまでの待ち（6.3）。
    private let reconnectDelay: Duration

    /// いまのストリームの Task。二重に持たない（段階3の7.1）。
    private var streamTask: Task<Void, Never>?
    /// ストリームの世代。古い Task からの状態の更新を捨てる。
    private var streamGeneration = 0

    /// ページが見えているか（6.3）。
    private var isVisible = false
    /// アプリが前面にいるか（6.3）。
    private var isForeground = false
    /// チャットの状態（6.3）。
    private var chatPhase: ChatSession.Phase = .opening
    /// つなぎ直さずに止めたか（401、404、ほかの 4xx）。`update` では戻さない。
    private var isStopped = false

    init(
        client: BridgeClient,
        sessionID: String,
        tokenStore: DeviceTokenStore = KeychainDeviceToken(),
        reconnectDelay: Duration = .seconds(2)
    ) {
        self.client = client
        self.sessionID = sessionID
        self.tokenStore = tokenStore
        self.reconnectDelay = reconnectDelay
    }

    // MARK: - 画面からの合図（6.3）

    /// ページ、前面、チャットの状態を受け取る（6.3）。
    ///
    /// 3つとも満たす間だけつなぐ。1つでも外れたら切る。何度呼ばれてもよい。
    func update(isVisible: Bool, isForeground: Bool, chatPhase: ChatSession.Phase) {
        self.isVisible = isVisible
        self.isForeground = isForeground
        self.chatPhase = chatPhase

        if case .failed = chatPhase {
            // チャットを開けていない。文言を出し、つながない（6.3）。
            stopStream()
            notice = Self.chatNotOpenNotice
            showsRetry = false
            return
        }
        if notice == Self.chatNotOpenNotice {
            // チャットが開けた。この文言は消す。
            notice = nil
        }
        guard shouldConnect else {
            stopStream()
            return
        }
        // すでにつないでいる、または、つなぎ直さずに止めている（6.3）。
        guard !isStopped, streamTask == nil else {
            return
        }
        startStream()
    }

    /// 「もう一度」を押したとき（6.3）。
    func retry() {
        isStopped = false
        notice = nil
        showsRetry = false
        guard shouldConnect else {
            return
        }
        startStream()
    }

    /// ページを離れるとき（6.3）。接続を止める。
    func close() {
        stopStream()
    }

    // MARK: - ストリーム（6.3）

    /// つなぐ条件（6.3）。ページが見えていて、前面で、チャットが開けている。
    private var shouldConnect: Bool {
        isVisible && isForeground && chatPhase == .ready
    }

    /// ストリームを別の Task で始める。すでにあれば止める。
    private func startStream() {
        streamTask?.cancel()
        streamGeneration += 1
        let generation = streamGeneration
        streamTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.runStream(generation: generation)
        }
    }

    /// 待ってから、ストリームを始める（6.3）。
    ///
    /// つないでいるストリームは止める。待つ間に条件が外れたら、つながない。
    private func startStream(after delay: Duration) {
        stopStream()
        let generation = streamGeneration
        streamTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            guard let self, generation == self.streamGeneration, self.shouldConnect else {
                return
            }
            self.startStream()
        }
    }

    /// いまのストリームを止める。取り消しは失敗として扱わない。
    private func stopStream() {
        streamGeneration += 1
        streamTask?.cancel()
        streamTask = nil
    }

    /// つないで、終わったら待って、つなぎ直す（6.3）。
    private func runStream(generation: Int) async {
        while generation == streamGeneration, !Task.isCancelled, shouldConnect {
            do {
                try await client.orchestrationStream(id: sessionID).run { [weak self] event in
                    await self?.receive(event, generation: generation)
                }
                guard generation == streamGeneration, !Task.isCancelled else { return }
                // 普通に終わった。待ってから、つなぎ直す（6.3）。
                showReconnecting()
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
        // 終わった。次に `update` が来たとき、もう一度つなげるようにする。
        if generation == streamGeneration {
            streamTask = nil
        }
    }

    /// 接続の失敗を、6.3 の表のとおりに扱う。つなぎ直すなら真。
    private func handle(_ error: Error) -> Bool {
        guard let bridgeError = error as? BridgeError else {
            // 分類できない失敗は、通信できないものとして扱う（6.3）。
            showReconnecting()
            return true
        }
        if bridgeError.isUnauthorized {
            // トークンが使えなくなった。ほかの 4xx より先に扱い、つなぎ直さない（11.4）。
            tokenStore.delete()
            stopStream()
            NotificationCenter.default.post(name: PairingNotice.name, object: PairingNotice.message)
            notice = nil
            showsRetry = false
            return false
        }
        if bridgeError.isNotOpen {
            // 開き直すのは、チャットの側（段階3の12.3）。何も出さずに待って、つなぎ直す。
            notice = nil
            showsRetry = false
            return true
        }
        if bridgeError.statusCode == 404 {
            // この版のブリッジに、この画面がない。つなぎ直さない（6.3）。
            notice = Self.unsupportedNotice
            showsRetry = true
            isStopped = true
            return false
        }
        if let status = bridgeError.statusCode, (400..<500).contains(status) {
            // ほかの 4xx。届いた文言を出して、つなぎ直さない（6.3）。
            notice = bridgeError.message
            showsRetry = true
            isStopped = true
            return false
        }
        // 5xx、通信できない、応答を読めない。待ってからつなぎ直す（6.3）。
        showReconnecting()
        return true
    }

    /// イベントを1つ反映する（6.3）。
    private func receive(_ event: SSEEvent, generation: Int) {
        guard generation == streamGeneration, !Task.isCancelled, shouldConnect else {
            return
        }
        guard let update = try? OrchestrationUpdate.decode(from: event.data) else {
            // 読めない `update`。接続を切り、待ってからつなぎ直す（6.3）。
            showReconnecting()
            startStream(after: reconnectDelay)
            return
        }
        // 1回の更新にまとめて置き換える（6.3）。
        agents = agents.applying(update)
        // 届いた。つなぎ直しの文言は消す。
        notice = nil
        showsRetry = false
    }

    /// 「ブリッジにつなぎ直しています」を出す（6.3）。
    private func showReconnecting() {
        notice = Self.reconnectingNotice
        showsRetry = false
    }
}
