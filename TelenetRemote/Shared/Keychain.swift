import Foundation
import Security

/// Kleine wrapper rond de iOS Keychain. Items komen in de keychain-groep van de App Group,
/// zodat ook de widgets en Siri-opdrachten (die in een aparte extensie draaien) erbij kunnen.
enum Keychain {
    private static let service = "be.telenetremote.app"

    static func set(_ value: String?, for key: String) {
        // Zonder toegangsgroep verwijdert dit het item in alle groepen waar we bij kunnen,
        // ook een oude kopie uit versie 1.0 (die nog niet in de gedeelde groep stond).
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(query as CFDictionary)
        guard let value, let data = value.data(using: .utf8) else { return }
        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        var shared = attributes
        shared[kSecAttrAccessGroup as String] = AppGroup.keychainGroup
        if SecItemAdd(shared as CFDictionary, nil) != errSecSuccess {
            // Bv. in de simulator zonder ondertekening: dan maar zonder gedeelde groep.
            SecItemAdd(attributes as CFDictionary, nil)
        }
    }

    static func get(_ key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Zet een item uit versie 1.0 over naar de gedeelde groep.
    static func migrate(_ key: String) {
        if let value = get(key) { set(value, for: key) }
    }
}
