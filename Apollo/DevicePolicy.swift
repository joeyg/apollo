import Combine
import Foundation
import ManagedSettings

extension ManagedSettingsStore.Name {
    static let apolloLock = Self("apollo.lock")
}

struct DevicePolicy: Codable, Equatable, Sendable {
    let locked: Bool
    let reason: String
    let message: String?
    let lockedUntil: String?
    let todayMinutes: Int?
    let todayLimitMinutes: Int?
    let remainingMinutes: Int?
    let autoEnforce: Bool?

    private static let isoWithFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let isoBasic = ISO8601DateFormatter()

    static func parseISO(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        return isoWithFractional.date(from: raw) ?? isoBasic.date(from: raw)
    }

    /// Returns whether the device should currently be shielded, auto-expiring offline if `lockedUntil` has passed.
    func isEffectivelyLocked(at now: Date = Date()) -> Bool {
        guard locked else { return false }
        if let until = Self.parseISO(lockedUntil), until <= now {
            return false
        }
        return true
    }
}

struct PolicyResponse: Decodable, Sendable {
    let deviceId: Int
    let policy: DevicePolicy
}

protocol ShieldStoreProtocol: AnyObject {
    func applyShield(exemptApplications: Set<ApplicationToken>, exemptWebDomains: Set<WebDomainToken>)
    func clearAllShields()
}

final class ManagedSettingsShieldStore: ShieldStoreProtocol {
    private let store = ManagedSettingsStore(named: .apolloLock)

    func applyShield(
        exemptApplications: Set<ApplicationToken>,
        exemptWebDomains: Set<WebDomainToken>
    ) {
        store.shield.applicationCategories = .all(except: exemptApplications)
        store.shield.webDomainCategories = .all(except: exemptWebDomains)
    }

    func clearAllShields() {
        store.shield.applicationCategories = nil
        store.shield.webDomainCategories = nil
        store.clearAllSettings()
    }
}

@MainActor
final class ShieldController: ObservableObject {
    static let shared = ShieldController()

    private let store: ShieldStoreProtocol
    private let defaults: UserDefaults?
    private let exemptionsProvider: () -> (Set<ApplicationToken>, Set<WebDomainToken>)
    private let cachedPolicyKey = "ApolloCachedDevicePolicy"

    @Published private(set) var currentPolicy: DevicePolicy?
    @Published private(set) var isShieldActive: Bool = false

    init(
        store: ShieldStoreProtocol = ManagedSettingsShieldStore(),
        defaults: UserDefaults? = UserDefaults(suiteName: ApolloConfig.appGroupIdentifier),
        exemptionsProvider: (() -> (Set<ApplicationToken>, Set<WebDomainToken>))? = nil
    ) {
        self.store = store
        self.defaults = defaults
        self.exemptionsProvider = exemptionsProvider ?? {
            (
                AlwaysAllowedStore.shared.exemptApplicationTokens,
                AlwaysAllowedStore.shared.exemptWebDomainTokens
            )
        }
        if let data = defaults?.data(forKey: cachedPolicyKey),
           let decoded = try? JSONDecoder().decode(DevicePolicy.self, from: data) {
            self.currentPolicy = decoded
            self.isShieldActive = decoded.isEffectivelyLocked()
        }
    }

    /// Applies the given policy idempotently to `ManagedSettingsStore` (honoring Always-Allowed exemptions)
    /// and persists it in App Group storage.
    func apply(policy: DevicePolicy, now: Date = Date()) {
        currentPolicy = policy
        if let data = try? JSONEncoder().encode(policy) {
            defaults?.set(data, forKey: cachedPolicyKey)
        }

        let shouldLock = policy.isEffectivelyLocked(at: now)
        if shouldLock && !isShieldActive {
            let (apps, webs) = exemptionsProvider()
            store.applyShield(exemptApplications: apps, exemptWebDomains: webs)
            isShieldActive = true
        } else if !shouldLock && isShieldActive {
            store.clearAllShields()
            isShieldActive = false
        }
    }

    /// Immediately updates the active shield's exclusion list if the parent modifies Always-Allowed apps
    /// while the device is already locked.
    func reapplyShieldIfActive() {
        guard isShieldActive else { return }
        let (apps, webs) = exemptionsProvider()
        store.applyShield(exemptApplications: apps, exemptWebDomains: webs)
    }

    /// Re-evaluates the cached policy offline (for example, auto-unlocking once `lockedUntil` passes).
    func recheckCachedPolicy(now: Date = Date()) {
        guard let policy = currentPolicy else { return }
        apply(policy: policy, now: now)
    }
}
