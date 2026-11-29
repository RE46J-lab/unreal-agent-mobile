//
//  BridgeSettings.swift
//  UnrealAgentMobile
//

import Foundation

/// 接続先の URL の検査と保存、端末の ID の保存（仕様書 5章、11.1、11.5）。
nonisolated struct BridgeSettings {
    /// `UserDefaults` の項目名。
    static let storageKey = "bridgeURL"
    /// 端末の ID の `UserDefaults` の項目名（仕様書 11.1）。
    static let deviceIDKey = "bridgeDeviceID"

    var defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// 保存されている接続先。なければ nil。
    var savedURL: URL? {
        guard let text = defaults.string(forKey: Self.storageKey) else {
            return nil
        }
        return Self.validate(text)
    }

    /// 保存されている端末の ID。なければ nil（仕様書 11.1）。
    var savedDeviceID: String? {
        defaults.string(forKey: Self.deviceIDKey)
    }

    /// 接続先を保存する。末尾の `/` は除いた形で保存する（5章）。
    func save(_ url: URL) {
        defaults.set(Self.removingTrailingSlash(url).absoluteString, forKey: Self.storageKey)
    }

    /// 端末の ID を保存する（仕様書 11.1）。
    func saveDeviceID(_ id: String) {
        defaults.set(id, forKey: Self.deviceIDKey)
    }

    /// 保存を消す。端末の ID は残す（仕様書 11.4）。
    func clear() {
        defaults.removeObject(forKey: Self.storageKey)
    }

    /// 入力された文字列を、受け付ける形なら URL にして返す（5章、11.5、15.4 の C8）。
    static func validate(_ text: String) -> URL? {
        guard let components = URLComponents(string: text),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty,
              accepts(scheme: scheme, host: host),
              components.query == nil,
              components.fragment == nil,
              components.percentEncodedPath.isEmpty || components.percentEncodedPath == "/",
              let url = components.url
        else {
            return nil
        }
        return removingTrailingSlash(url)
    }

    /// `https` はどのホストも、`http` は `127.0.0.1` と `localhost` だけを受け付ける（仕様書 11.5）。
    private static func accepts(scheme: String, host: String) -> Bool {
        scheme == "https" || host == "127.0.0.1" || host == "localhost"
    }

    /// 末尾の `/` を除く（5章）。受け付ける形なので、取れるのは1つだけ。
    private static func removingTrailingSlash(_ url: URL) -> URL {
        let text = url.absoluteString
        guard text.hasSuffix("/"), text.count > 1 else {
            return url
        }
        return URL(string: String(text.dropLast())) ?? url
    }
}
