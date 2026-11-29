//
//  ChatSession.swift
//  UnrealAgentMobile
//

import Foundation
import Observation
import UIKit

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

    /// 送信1回分（11.1）。応答が届かなかったとき、同じ `id` と文で送り直す（11.4）。
    struct PendingInput: Equatable {
        /// 送信ごとの UUID（11.1）。
        var id: String
        /// 送った行。
        var text: String

        init(id: String, text: String) {
            self.id = id
            self.text = text
        }
    }

    /// 送信の状態（11.2、11.4）。
    enum SendState: Equatable {
        /// 送信していない。
        case idle
        /// 応答を待っている。送信ボタンは押せない（11.2）。
        case sending
        /// 応答が届かなかった。同じ `id` と文で送り直せる（11.4）。
        case failed(PendingInput)
    }

    /// 上部の帯に出す通知（12.1）。
    struct Notice: Equatable {
        var level: NoticeLevel
        var text: String
        /// 真なら「/retry で送り直す」を出す（12.1）。
        var retry: Bool
        /// 消す時刻。`info` は出してから8秒（12.1）。
        var deadline: Date?

        init(level: NoticeLevel, text: String, retry: Bool = false, deadline: Date? = nil) {
            self.level = level
            self.text = text
            self.retry = retry
            self.deadline = deadline
        }
    }

    let id: String
    let name: String
    private(set) var phase: Phase = .opening
    private(set) var connection: Connection = .connected
    private(set) var store = PartStore()
    private(set) var isLoadingOlder = false
    private(set) var olderError: String?

    /// 入力欄の文。送れたら空にする（11.2）。
    var inputText = ""
    /// 送信の状態（11.2、11.4）。
    private(set) var sendState: SendState = .idle
    /// 上部の帯に出す通知（12.1）。
    private(set) var notice: Notice?
    /// 下から出すシート（12.2）。
    private(set) var sheet: SheetReply?
    /// 共有画面に渡す部品（12.4）。
    private(set) var share: ShareReply?
    /// 開いているピッカー（12.3）。nil なら閉じている。
    private(set) var picker: PickerReply?
    /// `pick` の応答を待っている（12.3）。
    private(set) var isPicking = false
    /// 承認を送っている操作の ID（段階5の仕様書の 10.1）。送っている間は、そのカードのボタンを押せない。
    private(set) var decidingOperations: Set<String> = []
    /// `GET /commands` の一覧（11.3）。
    private(set) var commands: [CommandEntry] = []
    /// 一覧を読んでいる（11.3）。
    private(set) var isLoadingCommands = false

    private let client: BridgeClient
    /// トークンの保存先（仕様書 11.4）。401 を受けたら消す。
    private let tokenStore: DeviceTokenStore
    private let reconnectDelay: Duration
    /// `info` の通知を消すまでの秒数（12.1）。
    private let noticeLifetime: TimeInterval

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
    /// `info` の通知を消す Task（12.1）。
    private var noticeTask: Task<Void, Never>?

    init(
        client: BridgeClient,
        id: String,
        name: String,
        reconnectDelay: Duration = .seconds(2),
        noticeLifetime: TimeInterval = 8,
        tokenStore: DeviceTokenStore = KeychainDeviceToken()
    ) {
        self.client = client
        self.id = id
        self.name = name
        self.reconnectDelay = reconnectDelay
        self.noticeLifetime = noticeLifetime
        self.tokenStore = tokenStore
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
            if recoverIfUnauthorized(error) {
                // ペアリングの画面に戻る（11.4）。
                phase = .failed(PairingNotice.message)
                return
            }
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
            if recoverIfUnauthorized(error) {
                return
            }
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

    // MARK: - 送信（11.2、11.3、11.4）

    /// 入力欄の文を、新しい UUID で送る（11.2）。
    ///
    /// 送信中は送らない。送った時点で入力欄を空にし、応答が届いたら部品を扱う。
    func send() async {
        // 送信中は、送信ボタンを押せない（11.2）。
        guard sendState != .sending else { return }
        let text = inputText
        // 空の文は送らない。入力欄の文は、そのまま送る（11.2）。
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        await submit(PendingInput(id: UUID().uuidString, text: text))
    }

    /// 応答が届かなかった送信を、同じ `id` と文で送り直す（11.4）。
    func sendAgain() async {
        guard case .failed(let pending) = sendState else { return }
        await submit(pending)
    }

    /// 入力欄の文ではない行を、新しい UUID で送る（11.3、12.1）。
    ///
    /// コマンドの一覧から選んだ名前と、通知の「/retry で送り直す」に使う。
    /// 入力欄の文は変えない（11.3）。
    func send(line: String) async {
        // 次の操作で、前の通知は消える（12.1）。
        dismissNotice()
        do {
            let reply = try await client.input(id: id, inputID: UUID().uuidString, text: line)
            handle(reply)
        } catch {
            if recoverIfUnauthorized(error) {
                return
            }
            // コマンドの応答も届かないことがある。文言を通知する（9.3、12.1）。
            showNotice(level: .warning, text: message(for: error))
        }
    }

    /// 決めた ID と文で送り、応答を扱う（11.2、11.4）。
    private func submit(_ pending: PendingInput) async {
        // 次の操作で、前の通知は消える（12.1）。
        dismissNotice()
        // 送った時点の内容を消す（11.2）。送信中に書き換えた文は消さない。
        if inputText == pending.text {
            inputText = ""
        }
        sendState = .sending
        do {
            let reply = try await client.input(id: id, inputID: pending.id, text: pending.text)
            sendState = .idle
            handle(reply)
        } catch {
            if recoverIfUnauthorized(error) {
                // 送り直せる状態にはしない。ペアリングの画面に戻る（11.4）。
                sendState = .idle
                return
            }
            // 届かなかった。入力欄の文は残し、同じ ID と文で送り直せるようにする（11.4）。
            if inputText.isEmpty {
                inputText = pending.text
            }
            sendState = .failed(pending)
        }
    }

    // MARK: - コマンドの一覧（11.3）

    /// コマンドの一覧を読む。チャット画面を開いたときに読む（11.3）。
    func loadCommands() async {
        guard !isLoadingCommands else { return }
        isLoadingCommands = true
        defer { isLoadingCommands = false }
        do {
            commands = try await client.commands()
        } catch {
            // 一覧が読めなくても、入力も送信も続けられる。読めた一覧はそのまま残す（11.3）。
            // 401 なら、ペアリングの画面に戻す（11.4）。
            recoverIfUnauthorized(error)
        }
    }

    // MARK: - 応答の部品（12章）

    /// 通知を閉じる（12.1）。
    func dismissNotice() {
        noticeTask?.cancel()
        noticeTask = nil
        notice = nil
    }

    /// シートを閉じる（12.2）。
    func dismissSheet() {
        sheet = nil
    }

    /// 共有画面を閉じる（12.4）。
    func dismissShare() {
        share = nil
    }

    /// `text` をクリップボードに入れ、通知を出す（12.5）。
    func copyToClipboard(_ text: String) {
        UIPasteboard.general.string = text
        showNotice(level: .info, text: "クリップボードに \(text.count) 文字コピーしました")
    }

    /// 長押しのメニューから「コピー」を選んだ（12.6）。
    ///
    /// `GET /sessions/{id}/export?part=<部品の ID>` を読み、届いた本文をクリップボードに入れる（12.5）。
    /// 409 `not_exportable` なら `message` を通知する（warning）。
    func copyPart(_ partID: String) async {
        dismissNotice()
        do {
            copyToClipboard(try await client.export(id: id, part: partID))
        } catch {
            showExportFailure(error)
        }
    }

    /// 長押しのメニューから「共有」を選んだ（12.6）。
    ///
    /// `GET /sessions/{id}/export?part=<部品の ID>` を読み、届いた本文で共有画面を開く（12.4）。
    /// 409 `not_exportable` なら `message` を通知する（warning）。
    func sharePart(_ partID: String) async {
        dismissNotice()
        do {
            let text = try await client.export(id: id, part: partID)
            share = ShareReply(title: name, text: text)
        } catch {
            showExportFailure(error)
        }
    }

    // MARK: - ピッカー（12.3）

    /// 選択肢を選ぶ。`pick` を送る（12.3）。
    func select(option: Int) async {
        guard let picker, !isPicking else { return }
        isPicking = true
        defer { isPicking = false }
        dismissNotice()
        do {
            handle(pickReply: try await client.pick(id: id, picker: picker.picker, choice: option))
        } catch {
            handlePickFailure(error)
        }
    }

    /// 「戻る」を押した。`pick` に `back` を付けて送る（12.3）。
    func pickBack() async {
        guard let picker, !isPicking else { return }
        isPicking = true
        defer { isPicking = false }
        dismissNotice()
        do {
            handle(pickReply: try await client.pickBack(id: id, picker: picker.picker))
        } catch {
            handlePickFailure(error)
        }
    }

    /// ピッカーを閉じる。ブリッジには何も送らない（12.3）。
    func dismissPicker() {
        picker = nil
    }

    /// `pick` の応答を扱う（12.3）。
    ///
    /// `picker` なら同じ画面の中身を置き換える。それ以外なら画面を閉じてから部品を扱う。
    func handle(pickReply: CommandReply) {
        // 先に閉じる。ピッカーの応答なら、下の `handle` が同じ画面に置き直す（12.3）。
        picker = nil
        handle(pickReply)
    }

    // MARK: - 承認（段階5の仕様書の 10.1）

    /// 承認カードの「許可」「拒否」を送る（段階5の仕様書の 5.1、10.1）。
    ///
    /// `allow` が真なら許可、偽なら拒否。送っている間は、その操作を `decidingOperations` に入れ、
    /// 同じ操作を二重に送らない（10.1）。カードは、ストリームの `remove` が消すまで出し続ける（10.1）。
    func decide(operation: String, allow: Bool) async {
        // 送っている間は、そのカードのボタンを押せない（10.1）。
        guard !decidingOperations.contains(operation) else { return }
        decidingOperations.insert(operation)
        defer { decidingOperations.remove(operation) }
        // 次の操作で、前の通知は消える（12.1）。
        dismissNotice()
        do {
            handle(try await client.decide(id: id, operation: operation, allow: allow))
        } catch {
            if recoverIfUnauthorized(error) {
                return
            }
            // 失敗したら、ボタンを押せる状態に戻し、9.3 の文言を出す（10.1）。
            showNotice(level: .warning, text: message(for: error))
        }
    }

    // MARK: - 応答の部品を扱う（4.5）

    /// 応答の部品1つを扱う（4.5）。
    private func handle(_ reply: CommandReply) {
        switch reply {
        case .sent:
            // 送れた。何も出さない（11.2）。
            break
        case .notice(let notice):
            showNotice(level: notice.level, text: notice.text, retry: notice.retry)
        case .picker(let picker):
            self.picker = picker
        case .sheet(let sheet):
            self.sheet = sheet
        case .share(let share):
            self.share = share
        case .clipboard(let clipboard):
            copyToClipboard(clipboard.text)
        case .done:
            // ピッカーを閉じる合図。中身はない（段階5の仕様書の 10.3）。
            // ピッカーの応答なら、上の `handle(pickReply:)` が先に閉じている（12.3）。通知は出さない。
            break
        case .unknown(let fallback):
            // 知らない種類は、代わりに出す文があれば出す（段階2の仕様書の 9.5）。
            guard let fallback, !fallback.isEmpty else { return }
            showNotice(level: .info, text: fallback)
        }
    }

    /// 通知を出す（12.1）。`info` は時間で消し、`warning` と `error` は残す。
    private func showNotice(level: NoticeLevel, text: String, retry: Bool = false) {
        dismissNotice()
        // 消す時刻を持つのは `info` だけ（12.1）。
        notice = Notice(
            level: level,
            text: text,
            retry: retry,
            deadline: level == .info ? Date().addingTimeInterval(noticeLifetime) : nil
        )
        guard level == .info else { return }
        let lifetime = noticeLifetime
        noticeTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .seconds(lifetime))
            } catch {
                // 別の通知に置き換わった（12.1）。
                return
            }
            self?.dismissNotice()
        }
    }

    /// 409 `picker_changed` か（12.3）。
    private func isPickerChanged(_ error: Error) -> Bool {
        guard let bridgeError = error as? BridgeError else { return false }
        if case .bridge(let status, let code, _) = bridgeError {
            return status == 409 && code == "picker_changed"
        }
        return false
    }

    /// `pick` の失敗を扱う（12.3）。409 `picker_changed` なら画面を閉じて通知する。
    private func handlePickFailure(_ error: Error) {
        if recoverIfUnauthorized(error) {
            return
        }
        if isPickerChanged(error) {
            picker = nil
        }
        showNotice(level: .warning, text: message(for: error))
    }

    /// 長押しの読み込みの失敗を扱う（12.6）。409 `not_exportable` はその `message` を出す。
    private func showExportFailure(_ error: Error) {
        if recoverIfUnauthorized(error) {
            return
        }
        showNotice(level: .warning, text: message(for: error))
    }

    // MARK: - トークンが使えなくなったとき（仕様書 11.4）

    /// 401 `unauthorized` なら、11.4 の戻り方をして真を返す。
    ///
    /// キーチェーンのトークンを消し、ストリームのつなぎ直しをやめ、ペアリングの画面に戻す合図を出す。
    /// URL と端末の ID は残す。呼び出し側は、真なら 9.3 の文言を出さない。
    @discardableResult
    private func recoverIfUnauthorized(_ error: Error) -> Bool {
        guard (error as? BridgeError)?.isUnauthorized == true else {
            return false
        }
        tokenStore.delete()
        // つなぎ直さない（11.4）。画面は、ペアリングの画面に戻る。
        isClosed = true
        stopStream()
        NotificationCenter.default.post(name: PairingNotice.name, object: PairingNotice.message)
        return true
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
        if bridgeError.isUnauthorized {
            // トークンが使えなくなった。ほかの 4xx より先に扱い、つなぎ直さない（11.4）。
            recoverIfUnauthorized(error)
            connection = .stopped(PairingNotice.message)
            return false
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

    // MARK: - 長押し（12.6）

    /// 長押しのメニューを出す部品か（12.6）。`you` と `agent` の `message` だけ。
    func canExport(_ part: Part) -> Bool {
        guard case .message(let message) = part.payload else { return false }
        return message.role == "you" || message.role == "agent"
    }
}
