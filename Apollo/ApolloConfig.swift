import Combine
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
    case child = "child"
    case individual = "individual"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .child: return "Child (Family Sharing)"
        case .individual: return "Individual (This Device)"
        }
    }
}

/// Manages server endpoint configuration and Keychain-backed credentials.
@MainActor
final class ApolloConfig: ObservableObject {
    static let shared = ApolloConfig()

    static let defaultServerURL = "https://www.screentime.dad"
    static let appGroupIdentifier = "group.com.github.joeyg.apollo"
    static let spoolDirectoryName = "apollo_events"

    private let keychainService = "com.github.joeyg.apollo"
    private let tokenAccount = "device_token"
    private let platformIdAccount = "platform_device_id"

    private let baseURLKey = "ApolloServerBaseURL"
    private let deviceIdKey = "ApolloDeviceId"
    private let deviceNameKey = "ApolloDeviceName"
    private let authModeKey = "ApolloScreenTimeAuthMode"

    @Published var baseURLString: String {
        didSet {
            let trimmed = baseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
            UserDefaults.standard.set(trimmed, forKey: baseURLKey)
        }
    }

    @Published var deviceId: Int? {
        didSet {
            if let deviceId, deviceId > 0 {
                UserDefaults.standard.set(deviceId, forKey: deviceIdKey)
            } else {
                UserDefaults.standard.removeObject(forKey: deviceIdKey)
            }
        }
    }

    @Published var deviceName: String {
        didSet {
            let trimmed = deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
            UserDefaults.standard.set(trimmed, forKey: deviceNameKey)
        }
    }

    @Published var authMode: ScreenTimeAuthMode {
        didSet {
            UserDefaults.standard.set(authMode.rawValue, forKey: authModeKey)
        }
    }

    @Published private(set) var hasDeviceToken: Bool = false

    private init() {
        let storedURL = UserDefaults.standard.string(forKey: baseURLKey)?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.baseURLString = (storedURL?.isEmpty == false) ? storedURL! : Self.defaultServerURL

        let storedId = UserDefaults.standard.integer(forKey: deviceIdKey)
        self.deviceId = storedId > 0 ? storedId : nil

        self.deviceName = UserDefaults.standard.string(forKey: deviceNameKey) ?? ""

        if let raw = UserDefaults.standard.string(forKey: authModeKey),
           let mode = ScreenTimeAuthMode(rawValue: raw) {
            self.authMode = mode
        } else {
            self.authMode = .child
        }

        self.hasDeviceToken = readKeychain(account: tokenAccount) != nil
    }

    var baseURL: URL? {
        let trimmed = baseURLString.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard !trimmed.isEmpty,
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              (scheme == "https" || scheme == "http"),
              url.host != nil else {
            return nil
        }
        return url
    }

    var deviceToken: String? {
        get { readKeychain(account: tokenAccount) }
        set {
            if let newValue, !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                saveKeychain(newValue.trimmingCharacters(in: .whitespacesAndNewlines), account: tokenAccount)
                hasDeviceToken = true
            } else {
                deleteKeychain(account: tokenAccount)
                hasDeviceToken = false
            }
        }
    }

    var isConfiguredForSync: Bool {
        baseURL != nil && hasDeviceToken
    }

    /// Stable per-device identifier persisted in Keychain so it survives app reinstalls.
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
