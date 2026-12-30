import Foundation
import Security
import UIKit

enum ApolloDeviceKind: String, CaseIterable, Identifiable {
    case iPad = "iPad"
    case iPhone = "iPhone"

    var id: String { rawValue }

    @MainActor
    static var detected: ApolloDeviceKind {
        UIDevice.current.userInterfaceIdiom == .pad ? .iPad : .iPhone
    }
}

enum ScreenTimeAuthMode: String, CaseIterable, Identifiable {
    case individual = "individual"
    case child = "child"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .individual: return "Individual (This Device)"
        case .child: return "Child (Family Sharing)"
        }
    }
}

/// Manages server endpoint configuration and Keychain-backed credentials.
final class ApolloConfig: @unchecked Sendable {
    static let shared = ApolloConfig()

    static let appGroupIdentifier = "group.com.github.joeyg.apollo"
    static let spoolDirectoryName = "apollo_events"

    private let keychainService = "com.github.joeyg.apollo"
    private let tokenAccount = "device_token"
    private let platformIdAccount = "platform_device_id"

    private let baseURLKey = "ApolloServerBaseURL"
    private let deviceIdKey = "ApolloDeviceId"
    private let deviceNameKey = "ApolloDeviceName"
    private let authModeKey = "ApolloScreenTimeAuthMode"

    private init() {}

    var baseURLString: String {
        get { UserDefaults.standard.string(forKey: baseURLKey) ?? "" }
        set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: baseURLKey) }
    }

    var baseURL: URL? {
        let trimmed = baseURLString.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard !trimmed.isEmpty, let url = URL(string: trimmed), url.scheme != nil, url.host != nil else {
            return nil
        }
        return url
    }

    var deviceId: Int? {
        get {
            let value = UserDefaults.standard.integer(forKey: deviceIdKey)
            return value > 0 ? value : nil
        }
        set {
            if let newValue, newValue > 0 {
                UserDefaults.standard.set(newValue, forKey: deviceIdKey)
            } else {
                UserDefaults.standard.removeObject(forKey: deviceIdKey)
            }
        }
    }

    var deviceName: String {
        get { UserDefaults.standard.string(forKey: deviceNameKey) ?? "" }
        set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: deviceNameKey) }
    }

    var authMode: ScreenTimeAuthMode {
        get {
            guard let raw = UserDefaults.standard.string(forKey: authModeKey),
                  let mode = ScreenTimeAuthMode(rawValue: raw) else {
                return .individual
            }
            return mode
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: authModeKey)
        }
    }

    var deviceToken: String? {
        get { readKeychain(account: tokenAccount) }
        set {
            if let newValue, !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                saveKeychain(newValue.trimmingCharacters(in: .whitespacesAndNewlines), account: tokenAccount)
            } else {
                deleteKeychain(account: tokenAccount)
            }
        }
    }

    var isConfiguredForSync: Bool {
        baseURL != nil && deviceToken != nil
    }

    /// Stable per-device identifier persisted in Keychain so it survives app reinstalls.
    @MainActor
    func stablePlatformDeviceId() -> String {
        if let existing = readKeychain(account: platformIdAccount), !existing.isEmpty {
            return existing
        }
        let generated = UIDevice.current.identifierForVendor?.uuidString ?? UUID().uuidString
        saveKeychain(generated, account: platformIdAccount)
        return generated
    }

    func clearPairing() {
        deviceId = nil
        deviceToken = nil
    }

    // MARK: - Keychain Helpers

    private func saveKeychain(_ value: String, account: String) {
        guard let data = value.data(using: .utf8) else { return }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account,
        ]

        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]

        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var newItem = query
            newItem[kSecValueData as String] = data
            newItem[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            SecItemAdd(newItem as CFDictionary, nil)
        }
    }

    private func readKeychain(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    private func deleteKeychain(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}
