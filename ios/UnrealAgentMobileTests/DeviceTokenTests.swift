//
//  DeviceTokenTests.swift
//  UnrealAgentMobileTests
//

import Foundation
import Testing
@testable import UnrealAgentMobile

/// キーチェーンへのトークンの保存、置き換え、読み出し、削除（仕様書 14.3 の W8）。
///
/// シミュレーターの本物のキーチェーンを使う。ほかのテストやアプリの項目に触れないよう、
/// テスト専用のサービス名を使い、終わりに消す。
@Suite("DeviceTokenTests")
struct DeviceTokenTests {
    /// テスト専用のサービス名。実行ごとに変える。
    private func makeService() -> String {
        "UnrealAgentMobileTests.deviceToken." + UUID().uuidString
    }

    @Test("W8 保存したトークンを読み出せ、保存し直すと置き換わる")
    func w8SavesReplacesAndLoads() {
        let store = KeychainDeviceToken(service: makeService())
        defer { store.delete() }

        store.save("first-token")
        #expect(store.load() == "first-token")

        store.save("second-token")
        #expect(store.load() == "second-token")
    }

    @Test("W8 ないときは nil で、なくても削除できる")
    func w8LoadsNilAndDeletesMissing() {
        let store = KeychainDeviceToken(service: makeService())
        defer { store.delete() }

        #expect(store.load() == nil)

        store.delete()
        #expect(store.load() == nil)
    }

    @Test("W8 削除すると読み出せない")
    func w8DeletesSavedToken() {
        let store = KeychainDeviceToken(service: makeService())
        defer { store.delete() }

        store.save("token-to-delete")
        #expect(store.load() == "token-to-delete")

        store.delete()
        #expect(store.load() == nil)
    }
}
