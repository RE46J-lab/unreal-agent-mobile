//
//  PairingSettingsTests.swift
//  UnrealAgentMobileTests
//

import Foundation
import Testing
@testable import UnrealAgentMobile

/// 受け付ける URL の形と、端末の ID の保存（仕様書 11.1、11.5、14.3 の W6）。
struct PairingSettingsTests {

    // MARK: - 受け付ける URL の形（11.5）

    @Test(
        "W6 https はどのホストも受け付け、末尾の / は除かれる",
        arguments: [
            ("https://machine.tailnet.ts.net", "https://machine.tailnet.ts.net"),
            ("https://machine.tailnet.ts.net/", "https://machine.tailnet.ts.net"),
            ("https://example.com", "https://example.com"),
            ("https://example.com/", "https://example.com"),
        ]
    )
    func w6AcceptsAnyHostOverHTTPS(text: String, expected: String) {
        #expect(BridgeSettings.validate(text)?.absoluteString == expected)
    }

    @Test(
        "W6 http は 127.0.0.1 と localhost だけを受け付ける",
        arguments: [
            ("http://127.0.0.1:8787", "http://127.0.0.1:8787"),
            ("http://127.0.0.1:8787/", "http://127.0.0.1:8787"),
            ("http://localhost:8787", "http://localhost:8787"),
            ("http://localhost:8787/", "http://localhost:8787"),
        ]
    )
    func w6AcceptsLocalHTTP(text: String, expected: String) {
        #expect(BridgeSettings.validate(text)?.absoluteString == expected)
    }

    @Test(
        "W6 http はローカル以外のホストを受け付けない",
        arguments: [
            "http://192.168.1.5:8787",
            "http://example.com",
            "http://machine.tailnet.ts.net",
        ]
    )
    func w6RejectsRemoteHTTP(text: String) {
        #expect(BridgeSettings.validate(text) == nil)
    }

    @Test(
        "W6 パス、クエリ、# は受け付けない",
        arguments: [
            "https://machine.tailnet.ts.net/path",
            "https://machine.tailnet.ts.net/?x=1",
            "https://machine.tailnet.ts.net#f",
            "http://127.0.0.1:8787/sessions",
        ]
    )
    func w6RejectsPathQueryAndFragment(text: String) {
        #expect(BridgeSettings.validate(text) == nil)
    }

    // MARK: - 端末の ID の保存（11.1）

    @Test("W6 端末の ID を保存し、読み出せる")
    func w6StoresDeviceID() throws {
        let suiteName = "io.github.re46j.UnrealAgentMobileTests.pairing.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = BridgeSettings(defaults: defaults)

        #expect(settings.savedDeviceID == nil)

        settings.saveDeviceID("3f9a1c2e")
        #expect(defaults.string(forKey: BridgeSettings.deviceIDKey) == "3f9a1c2e")
        #expect(settings.savedDeviceID == "3f9a1c2e")

        settings.saveDeviceID("a1b2c3d4")
        #expect(settings.savedDeviceID == "a1b2c3d4")
    }

    @Test("W6 clear は接続先だけを消し、端末の ID は残す")
    func w6ClearKeepsDeviceID() throws {
        let suiteName = "io.github.re46j.UnrealAgentMobileTests.pairing.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = BridgeSettings(defaults: defaults)

        settings.save(try #require(BridgeSettings.validate("https://example.com/")))
        settings.saveDeviceID("3f9a1c2e")

        settings.clear()

        #expect(settings.savedURL == nil)
        #expect(settings.savedDeviceID == "3f9a1c2e")
    }
}
