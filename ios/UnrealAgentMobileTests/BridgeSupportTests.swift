//
//  BridgeSupportTests.swift
//  UnrealAgentMobileTests
//

import Foundation
import Testing
@testable import UnrealAgentMobile

/// 接続先の検査と保存、エラーの文言、一覧の読み取り（15.4 の C1・C2・C8）。
struct BridgeSupportTests {

    // MARK: - 接続先の入力（5章、C8）

    @Test(
        "C8 受け付ける接続先は URL になり、末尾の / は除かれる",
        arguments: [
            ("http://127.0.0.1:8787", "http://127.0.0.1:8787"),
            ("https://example.com", "https://example.com"),
            ("https://example.com/", "https://example.com"),
            ("http://localhost:8787", "http://localhost:8787"),
        ]
    )
    func c8AcceptsBridgeURLs(text: String, expected: String) {
        #expect(BridgeSettings.validate(text)?.absoluteString == expected)
    }

    @Test(
        "C8 形の合わない接続先は nil になる",
        arguments: [
            "ftp://example.com",
            "http://",
            "http://host/path",
            "http://host/a?x=1",
            "http://host#f",
            "",
            "//host",
            "host:8787",
        ]
    )
    func c8RejectsMalformedBridgeURLs(text: String) {
        #expect(BridgeSettings.validate(text) == nil)
    }

    @Test("接続先を UserDefaults に保存し、読み出し、消せる")
    func storesBridgeURL() throws {
        let suiteName = "io.github.re46j.UnrealAgentMobileTests.bridge.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = BridgeSettings(defaults: defaults)

        #expect(settings.savedURL == nil)

        settings.save(try #require(BridgeSettings.validate("https://example.com/")))
        #expect(defaults.string(forKey: BridgeSettings.storageKey) == "https://example.com")
        #expect(settings.savedURL?.absoluteString == "https://example.com")

        settings.save(try #require(URL(string: "http://localhost:8787/")))
        #expect(defaults.string(forKey: BridgeSettings.storageKey) == "http://localhost:8787")

        settings.clear()
        #expect(settings.savedURL == nil)
        #expect(defaults.string(forKey: BridgeSettings.storageKey) == nil)
    }

    // MARK: - エラーの文言（9.3、C2）

    @Test("C2 ブリッジの JSON のエラー本文は、その message を文言にする")
    func c2UsesBridgeMessage() {
        let body = Data(#"{"error":"not_found","message":"この経路はありません"}"#.utf8)
        let error = BridgeError.from(status: 404, body: body)

        #expect(error == .bridge(status: 404, code: "not_found", message: "この経路はありません"))
        #expect(error.message == "この経路はありません")
        #expect(error.statusCode == 404)
        #expect(error.isNotOpen == false)
    }

    @Test("C2 not_open の本文は isNotOpen になる")
    func c2RecognizesNotOpen() {
        let body = Data(#"{"error":"not_open","message":"先にセッションを開いてください"}"#.utf8)
        let error = BridgeError.from(status: 409, body: body)

        #expect(error.isNotOpen)
        #expect(error.message == "先にセッションを開いてください")
        #expect(error.statusCode == 409)
    }

    @Test("C2 JSON でない応答は「応答を読めませんでした」の文言になる")
    func c2FallbackMessageForUnreadableBody() {
        let error = BridgeError.from(status: 502, body: Data("<html>bad gateway</html>".utf8))

        #expect(error == .http(status: 502))
        #expect(error.message == "ブリッジの応答を読めませんでした。PC とアプリの版を確かめてください")
        #expect(error.statusCode == 502)

        #expect(BridgeError.decoding.message == "ブリッジの応答を読めませんでした。PC とアプリの版を確かめてください")
        #expect(BridgeError.decoding.statusCode == nil)
    }

    @Test("C2 通信できないときは「つながりません」の文言になる")
    func c2TransportMessage() {
        #expect(BridgeError.transport.message == "ブリッジにつながりません。接続先と、PC でブリッジが動いているかを確かめてください")
        #expect(BridgeError.transport.statusCode == nil)
    }

    @Test("C2 エラー形でない本文は、状態コードだけを残す")
    func c2KeepsStatusCodeOnly() {
        #expect(BridgeError.from(status: 405, body: Data(#"{"error":"method_not_allowed"}"#.utf8)) == .http(status: 405))
        #expect(BridgeError.from(status: 500, body: Data()) == .http(status: 500))
        #expect(BridgeError.from(status: 200, body: Data("not json".utf8)) == .decoding)
    }

    // MARK: - 一覧の読み取り（段階1の仕様書の 6.1、9.2、C1）

    @Test("C1 一覧は届いた順のまま読め、知らない項目は無視される")
    func readsSessionsInReceivedOrder() throws {
        let json = """
        {
          "sessions": [
            {
              "id": "r-second.default",
              "name": "second",
              "workspace": "/Users/me/b",
              "instance": "work",
              "updatedAt": "2026-11-15T03:21:45Z",
              "extra": {"ignored": true}
            },
            {
              "id": "r-first.default",
              "name": "first",
              "workspace": "/Users/me/a",
              "instance": "default",
              "updatedAt": "2026-11-15T03:20:00Z"
            },
            {
              "id": "r-third.default",
              "name": "third",
              "workspace": "/Users/me/c",
              "instance": "default",
              "updatedAt": "2026-11-15T03:19:00Z"
            }
          ],
          "total": 3
        }
        """
        let response = try JSONDecoder().decode(SessionsResponse.self, from: Data(json.utf8))

        #expect(response.sessions.map(\.id) == ["r-second.default", "r-first.default", "r-third.default"])
        #expect(response.sessions[0].name == "second")
        #expect(response.sessions[0].workspace == "/Users/me/b")
        #expect(response.sessions[0].instance == "work")
        #expect(response.sessions[0].updatedAt == utc(2026, 11, 15, 3, 21, 45))
        #expect(response.sessions[1].instance == "default")
        #expect(response.sessions[2].name == "third")
    }

    @Test("9.2 updatedAt が読めない1件は、時刻を nil にして一覧に残す")
    func keepsSessionWithUnreadableTimestamp() throws {
        let json = """
        {
          "sessions": [
            {"id": "a.default", "name": "a", "workspace": "/a", "instance": "default",
             "updatedAt": "2026/11/15 03:21:45"},
            {"id": "b.default", "name": "b", "workspace": "/b", "instance": "default",
             "updatedAt": "2026-11-15T03:21:45Z"}
          ]
        }
        """
        let response = try JSONDecoder().decode(SessionsResponse.self, from: Data(json.utf8))

        #expect(response.sessions.count == 2)
        #expect(response.sessions[0].id == "a.default")
        #expect(response.sessions[0].updatedAt == nil)
        #expect(response.sessions[1].updatedAt == utc(2026, 11, 15, 3, 21, 45))
    }

    @Test("6.1 instance がなければ default になり、updatedAt がなければ nil になる")
    func defaultsMissingFields() throws {
        let json = """
        {"sessions": [{"id": "a.default", "name": "a", "workspace": "/a"}]}
        """
        let response = try JSONDecoder().decode(SessionsResponse.self, from: Data(json.utf8))

        #expect(response.sessions.count == 1)
        #expect(response.sessions[0].instance == "default")
        #expect(response.sessions[0].updatedAt == nil)
        #expect(response.sessions[0].name == "a")
    }

    @Test("6.1 空の一覧も読める")
    func readsEmptySessionList() throws {
        let response = try JSONDecoder().decode(SessionsResponse.self, from: Data(#"{"sessions":[]}"#.utf8))

        #expect(response.sessions.isEmpty)
    }

    /// UTC の時刻を組み立てる（期待値を固定するため、読み取りの実装を使わない）。
    private func utc(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int, _ second: Int) -> Date {
        var components = DateComponents()
        components.calendar = Calendar(identifier: .gregorian)
        components.timeZone = TimeZone(secondsFromGMT: 0)
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        components.second = second
        return components.date!
    }
}
