//
//  DeviceToken.swift
//  UnrealAgentMobile
//

import Foundation
import Security

/// 端末のトークンの保存先（仕様書 11.2）。テストでは差し替える。
nonisolated protocol DeviceTokenStore: Sendable {
    /// 保存されているトークン。なければ nil。
    func load() -> String?

    /// トークンを保存する。あれば置き換える。
    func save(_ value: String)

    /// トークンを消す。なくてもエラーにしない。
    func delete()
}

/// キーチェーンの汎用パスワードの項目1つにトークンを置く（仕様書 11.2）。
///
/// 読めるのは端末を一度ロック解除した後だけで、この端末に限る。
/// iCloud のキーチェーンにも、ほかの端末のバックアップにも移らない。
nonisolated struct KeychainDeviceToken: DeviceTokenStore {
    /// 項目のアカウント名。
    private static let account = "bridge"

    /// 既定のサービス名。バンドル ID に `.deviceToken` を付けたもの。
    static var defaultService: String {
        (Bundle.main.bundleIdentifier ?? "") + ".deviceToken"
    }

    /// 項目のサービス名。
    let service: String

    init(service: String = KeychainDeviceToken.defaultService) {
        self.service = service
    }

    /// 保存されているトークン。なければ nil。
    func load() -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data
        else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    /// トークンを保存する。あれば置き換え、なければ追加する。
    func save(_ value: String) {
        let data = Data(value.utf8)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]

        let status = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
        guard status == errSecItemNotFound else {
            return
        }

        var item = baseQuery
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        _ = SecItemAdd(item as CFDictionary, nil)
    }

    /// トークンを消す。なくてもエラーにしない。
    func delete() {
        _ = SecItemDelete(baseQuery as CFDictionary)
    }

    /// 項目を指す問い合わせ（クラス、サービス、アカウント）。
    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: Self.account,
        ]
    }
}
