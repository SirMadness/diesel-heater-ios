import Foundation
import Security

/// Keeps relay pairings in the Keychain, since each holds an encryption key.
public enum PairingVault {
    public enum Slot: String, Sendable {
        /// This phone is at the heater and shares it.
        case sharing
        /// This phone monitors a heater remotely.
        case remote
    }

    private static let service = "DieselHeater.RelayPairing"

    private static func query(_ slot: Slot) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: slot.rawValue]
    }

    @discardableResult
    public static func save(_ pairing: RelayPairing, in slot: Slot) -> Bool {
        guard let data = try? JSONEncoder().encode(pairing) else { return false }
        SecItemDelete(query(slot) as CFDictionary)
        var attributes = query(slot)
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
    }

    public static func load(_ slot: Slot) -> RelayPairing? {
        var search = query(slot)
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(search as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data
        else { return nil }
        return try? JSONDecoder().decode(RelayPairing.self, from: data)
    }

    public static func delete(_ slot: Slot) {
        SecItemDelete(query(slot) as CFDictionary)
    }
}
