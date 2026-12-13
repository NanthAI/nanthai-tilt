import Foundation
import Security

// No iCloud synchronisation, backup transfer or user-defaults fallback.
struct Vault {
    let service: String
    var memoryOnly = false
    private var scratch: Data?
    init(_ role: String, memoryOnly: Bool = false) {
        service = "tech.nanthai.tilt." + role
        self.memoryOnly = memoryOnly
    }
    private var query: [String: Any] {
        var q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecAttrAccount as String: "paired-v1",
        ]
        #if os(macOS)
            // The traditional login keychain works with a locally signed Mac build.
            q[kSecUseDataProtectionKeychain as String] = false
        #endif
        return q
    }
    func read() throws -> [Invitation] {
        var data = scratch
        if !memoryOnly {
            var q = query
            q[kSecReturnData as String] = true
            var value: CFTypeRef?
            let status = SecItemCopyMatching(q as CFDictionary, &value)
            if status == errSecItemNotFound { return [] }
            guard status == errSecSuccess, let found = value as? Data else { throw TiltError.storage }
            data = found
        }
        guard let data else { return [] }
        let records = try JSONDecoder().decode([Invitation].self, from: data)
        guard records.allSatisfy({ $0.key.count == 32 && $0.port > 1023 }) else { throw TiltError.storage }
        return records
    }
    mutating func write(_ records: [Invitation]) throws {
        let bytes = try JSONEncoder().encode(records)
        if memoryOnly {
            scratch = bytes
            return
        }
        if records.isEmpty {
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw TiltError.storage }
            return
        }
        let attrs = [kSecValueData as String: bytes]
        var status = SecItemUpdate(query as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound {
            var q = query
            q[kSecValueData as String] = bytes
            #if os(iOS)
                q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            #endif
            status = SecItemAdd(q as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw TiltError.storage }
    }
}
