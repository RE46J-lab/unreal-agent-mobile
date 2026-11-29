//
//  Stage5ApprovalViewTests.swift
//  UnrealAgentMobileTests
//

import Testing
@testable import UnrealAgentMobile

/// 承認カードの `caution`（仕様書 10.1、13.3 の G3）。
///
/// UI のテストは作らない（段階3の仕様書の 15.1）。カードが使う関数だけを確かめる。
@Suite("Stage5ApprovalViewTests")
struct Stage5ApprovalViewTests {
    @Test("G3 caution があれば、そのままの文字列を返す")
    func cautionIsShownAsIs() {
        let caution = "あなたの権限で、ファイル、ネットワーク、ログイン情報を使って動きます。OS の隔離はありません"
        #expect(stage5ApprovalCaution(caution) == caution)
    }

    @Test("G3 caution がなければ nil を返す")
    func noCautionShowsNothing() {
        #expect(stage5ApprovalCaution(nil) == nil)
        #expect(stage5ApprovalCaution("") == nil)
    }
}
