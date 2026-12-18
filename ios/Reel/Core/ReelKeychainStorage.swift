import Foundation
import Security
import Supabase

struct ReelKeychainStorage: AuthLocalStorage {
    let service: String

    func retrieve(key: String) throws -> Data? {
        var query = query(for: key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status != errSecItemNotFound else { return nil }
        try check(status)
        guard let data = result as? Data else { throw ReelBackendError.sessionStorage }
        return data
    }

    func store(key: String, value: Data) throws {
        let query = query(for: key)
        var item = query
        item[kSecValueData as String] = value
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecDuplicateItem {
            try check(SecItemUpdate(query as CFDictionary, [kSecValueData as String: value] as CFDictionary))
        } else {
            try check(status)
        }
    }

    func remove(key: String) throws {
        let status = SecItemDelete(query(for: key) as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }

    private func query(for key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: key]
    }

    private func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
}
