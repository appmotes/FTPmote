import Foundation
import Security

/// Adgangskoderne ligger i login-nøgleringen, ikke i Connections.json.
/// Kontoen er forbindelsens UUID, så et navneskift ikke taber koden.
///
/// Bemærk: appen signeres ad-hoc, og signaturen skifter ved hvert build. macOS
/// spørger derfor om lov første gang en ny kopi læser en gemt kode. Svar
/// "Tillad altid".
enum Keychain {
    private static let service = "dk.ftpmote.FTPmote"

    static func set(_ password: String, for account: String) {
        guard !password.isEmpty else {
            remove(account)
            return
        }
        var query = baseQuery(account)
        let attributes: [String: Any] = [kSecValueData as String: Data(password.utf8)]

        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            query[kSecValueData as String] = Data(password.utf8)
            query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            SecItemAdd(query as CFDictionary, nil)
        }
    }

    static func password(for account: String) -> String? {
        var query = baseQuery(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    static func hasPassword(for account: String) -> Bool {
        var query = baseQuery(account)
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    static func remove(_ account: String) {
        SecItemDelete(baseQuery(account) as CFDictionary)
    }

    private static func baseQuery(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }
}
