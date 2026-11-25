//
//  BridgeSettings.swift
//  UnrealAgentMobile
//

import Foundation

/// 接続先の URL の検査と保存（仕様書 5章）。
nonisolated struct BridgeSettings {
    /// `UserDefaults` の項目名。
    static let storageKey = "bridgeURL"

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

    /// 接続先を保存する。末尾の `/` は除いた形で保存する（5章）。
    func save(_ url: URL) {
        defaults.set(Self.removingTrailingSlash(url).absoluteString, forKey: Self.storageKey)
    }

    /// 保存を消す。
    func clear() {
        defaults.removeObject(forKey: Self.storageKey)
    }

    /// 入力された文字列を、受け付ける形なら URL にして返す（5章、15.4 の C8）。
    static func validate(_ text: String) -> URL? {
        guard let components = URLComponents(string: text),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty,
              components.query == nil,
              components.fragment == nil,
              components.percentEncodedPath.isEmpty || components.percentEncodedPath == "/",
              let url = components.url
        else {
            return nil
        }
        return removingTrailingSlash(url)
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
