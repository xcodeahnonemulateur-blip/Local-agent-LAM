import Foundation
import Security

struct BridgeKeychain {
    private let service = "fr.saraya.desktop-bridge.v1"
    private func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service, kSecAttrAccount as String: account]
    }
    func load<T: Decodable>(_ type: T.Type, account: String) throws -> T? {
        var q = query(account); q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw keychainError(status) }
        return try JSONDecoder().decode(T.self, from: data)
    }
    func save<T: Encodable>(_ value: T, account: String) throws {
        let data = try SarayaProtocol.encode(value)
        let q = query(account)
        let attributes: [String: Any] = [kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var status = SecItemUpdate(q as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(q.merging(attributes, uniquingKeysWith: { _, right in right }) as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw keychainError(status) }
    }
    func deviceID() throws -> String {
        if let id = try load(String.self, account: "device-id") { return id }
        let id = UUID().uuidString.lowercased(); try save(id, account: "device-id"); return id
    }
    private func keychainError(_ status: OSStatus) -> NSError {
        NSError(domain: NSOSStatusErrorDomain, code: Int(status), userInfo: [NSLocalizedDescriptionKey:
            (SecCopyErrorMessageString(status, nil) as String?) ?? "Le trousseau sécurisé est indisponible."])
    }
}
