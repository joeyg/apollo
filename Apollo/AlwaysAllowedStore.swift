import Combine
import CryptoKit
import FamilyControls
import Foundation
import ManagedSettings
import Security

/// Persists the parent-chosen Always-Allowed apps (`FamilyActivitySelection`) in the App Group
/// and protects editing behind an optional SHA-256 Parent PIN stored in Keychain.
@MainActor
final class AlwaysAllowedStore: ObservableObject {
    static let shared = AlwaysAllowedStore()

    private let defaults: UserDefaults?
    private let selectionKey = "ApolloAlwaysAllowedSelection"
    private let pinKeychainService = "com.github.joeyg.Apollo.config"
    private let pinKeychainAccount = "parentPinHash"

    @Published var selection: FamilyActivitySelection
    @Published private(set) var hasParentPin: Bool

    init(defaults: UserDefaults? = UserDefaults(suiteName: ApolloConfig.appGroupIdentifier)) {
        self.defaults = defaults
        if let data = defaults?.data(forKey: selectionKey),
           let decoded = try? JSONDecoder().decode(FamilyActivitySelection.self, from: data) {
            self.selection = decoded
        } else {
            self.selection = FamilyActivitySelection()
        }
        self.hasParentPin = Self.readPinHash(service: pinKeychainService, account: pinKeychainAccount) != nil
    }

    var exemptApplicationTokens: Set<ApplicationToken> {
        selection.applicationTokens
    }

    var exemptCategoryTokens: Set<ActivityCategoryToken> {
        selection.categoryTokens
    }

    var exemptWebDomainTokens: Set<WebDomainToken> {
        selection.webDomainTokens
    }

    var hasExemptions: Bool {
        !selection.applicationTokens.isEmpty
            || !selection.categoryTokens.isEmpty
            || !selection.webDomainTokens.isEmpty
    }

    var summaryText: String {
        let apps = selection.applicationTokens.count
        let cats = selection.categoryTokens.count
        let webs = selection.webDomainTokens.count
        var parts: [String] = []
        if apps > 0 { parts.append("\(apps) \(apps == 1 ? "app" : "apps")") }
        if webs > 0 { parts.append("\(webs) \(webs == 1 ? "site" : "sites")") }
        if cats > 0 { parts.append("\(cats) \(cats == 1 ? "category" : "categories")") }
        return parts.isEmpty ? "None" : parts.joined(separator: ", ")
    }

    func saveSelection(_ newSelection: FamilyActivitySelection) {
        self.selection = newSelection
        if let data = try? JSONEncoder().encode(newSelection) {
            defaults?.set(data, forKey: selectionKey)
        }
    }

    nonisolated static func hashPin(_ pin: String) -> String {
        let digest = SHA256.hash(data: Data(pin.trimmingCharacters(in: .whitespacesAndNewlines).utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    func setParentPin(_ pin: String) {
        let hashed = Self.hashPin(pin)
        Self.writePinHash(hashed, service: pinKeychainService, account: pinKeychainAccount)
        hasParentPin = true
    }

    func clearParentPin() {
        Self.deletePinHash(service: pinKeychainService, account: pinKeychainAccount)
        hasParentPin = false
    }

    func verifyParentPin(_ pin: String) -> Bool {
        guard let stored = Self.readPinHash(service: pinKeychainService, account: pinKeychainAccount) else {
            return true
        }
        return Self.hashPin(pin) == stored
    }

    private static func readPinHash(service: String, account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess,
              let data = item as? Data,
              let value = String(data: data, encoding: .utf8),
              !value.isEmpty else {
            return nil
        }
        return value
    }

    private static func writePinHash(_ value: String, service: String, account: String) {
        let encoded = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: encoded,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = encoded
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(addQuery as CFDictionary, nil)
        }
    }

    private static func deletePinHash(service: String, account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}
