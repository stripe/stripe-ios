//
//  BackendSessionStore.swift
//  CryptoOnramp Example
//
//  Created by Michael Liberatore on 11/30/26.
//

import Foundation
import Security

/// Stores the backend session in the Keychain for returning-user Link sign-in.
enum BackendSessionStore {
    private static let keychainItem: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword,
        kSecAttrService: "CryptoOnrampExample",
        kSecAttrAccount: "backendSession",
    ]

    static func load() -> BackendSession? {
        var query = keychainItem
        query[kSecReturnData] = true

        var result: CFTypeRef?

        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else {
            return nil
        }

        return try? JSONDecoder().decode(BackendSession.self, from: data)
    }

    static func save(_ session: BackendSession) {
        guard let data = try? JSONEncoder().encode(session) else { return }

        var item = keychainItem
        item[kSecValueData] = data
        item[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        
        if SecItemAdd(item as CFDictionary, nil) == errSecDuplicateItem {
            SecItemUpdate(keychainItem as CFDictionary, [kSecValueData: data] as CFDictionary)
        }
    }

    static func remove() {
        SecItemDelete(keychainItem as CFDictionary)
    }
}
