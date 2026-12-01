//
//  PairingNoticeGate.swift
//  UnrealAgentMobileTests
//

import Foundation

/// ペアリングの画面に戻る合図（`PairingNotice`）を控えるテストを、1つずつ流す。
///
/// 合図はアプリ全体で1つの `NotificationCenter.default` に流れる。スイートは
/// 互いに並んで流れるので、控えているテストがほかのスイートの合図も拾わないよう、
/// 合図を出すテストどうしで、この門を通る（仕様書 11.4、段階8の 8.2 の Y5）。
actor PairingNoticeGate {
    static let shared = PairingNoticeGate()

    private var held = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    /// 前のテストが終わるまで待ち、合図を控える権利を得る。
    func acquire() async {
        if !held {
            held = true
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }

    /// 権利を返す。待っているテストがあれば、その1つに渡す。
    func release() {
        if waiting.isEmpty {
            held = false
            return
        }
        waiting.removeFirst().resume()
    }
}
