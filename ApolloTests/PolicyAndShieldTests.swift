import Foundation
import Testing
@testable import Apollo

private final class MockShieldStore: ShieldStoreProtocol {
    var applyCount = 0
    var clearCount = 0
    var shielded = false

    func applyAllCategoriesShield() {
        applyCount += 1
        shielded = true
    }

    func clearAllShields() {
        clearCount += 1
        shielded = false
    }
}

struct PolicyAndShieldTests {
    @Test func decodesDevicePolicyFromPolicyAndUsageResponses() throws {
        let policyJSON = """
        {
          "deviceId": 12,
          "policy": {
            "locked": true,
            "reason": "manual_lock",
            "message": "Dinner time",
            "lockedUntil": "2027-01-01T08:00:00.000Z",
            "todayMinutes": 45,
            "todayLimitMinutes": 60,
            "remainingMinutes": 15,
            "autoEnforce": false
          }
        }
        """.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(PolicyResponse.self, from: policyJSON)
        #expect(decoded.deviceId == 12)
        #expect(decoded.policy.locked == true)
        #expect(decoded.policy.reason == "manual_lock")
        #expect(decoded.policy.message == "Dinner time")
        #expect(decoded.policy.autoEnforce == false)

        let uploadJSON = """
        {
          "deviceId": 12,
          "accepted": 3,
          "policy": {
            "locked": false,
            "reason": "none",
            "message": null,
            "lockedUntil": null,
            "todayMinutes": 10,
            "todayLimitMinutes": 60,
            "remainingMinutes": 50,
            "autoEnforce": false
          }
        }
        """.data(using: .utf8)!

        let uploadResult = try JSONDecoder().decode(UsageUploadResult.self, from: uploadJSON)
        #expect(uploadResult.accepted == 3)
        #expect(uploadResult.policy?.locked == false)
    }

    @Test func evaluatesOfflineLockedUntilExpiration() {
        let before = DevicePolicy.parseISO("2026-12-31T20:00:00Z")!
        let after = DevicePolicy.parseISO("2027-01-01T08:01:00Z")!

        let timedLock = DevicePolicy(
            locked: true,
            reason: "manual_lock",
            message: "Bedtime",
            lockedUntil: "2027-01-01T08:00:00.000Z",
            todayMinutes: 20,
            todayLimitMinutes: 60,
            remainingMinutes: 40,
            autoEnforce: false
        )

        #expect(timedLock.isEffectivelyLocked(at: before) == true)
        #expect(timedLock.isEffectivelyLocked(at: after) == false)

        let indefiniteLock = DevicePolicy(
            locked: true,
            reason: "manual_lock",
            message: "Paused",
            lockedUntil: nil,
            todayMinutes: 20,
            todayLimitMinutes: 60,
            remainingMinutes: 40,
            autoEnforce: false
        )
        #expect(indefiniteLock.isEffectivelyLocked(at: after) == true)
    }

    @MainActor
    @Test func shieldControllerAppliesAndClearsIdempotently() {
        let mockStore = MockShieldStore()
        let suiteName = "PolicyAndShieldTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let controller = ShieldController(store: mockStore, defaults: defaults)
        let now = DevicePolicy.parseISO("2026-12-31T20:00:00Z")!

        let lockedPolicy = DevicePolicy(
            locked: true,
            reason: "manual_lock",
            message: "Homework",
            lockedUntil: "2027-01-01T08:00:00.000Z",
            todayMinutes: 0,
            todayLimitMinutes: 60,
            remainingMinutes: 60,
            autoEnforce: false
        )

        controller.apply(policy: lockedPolicy, now: now)
        #expect(controller.isShieldActive == true)
        #expect(mockStore.shielded == true)
        #expect(mockStore.applyCount == 1)

        // Repeated apply is idempotent
        controller.apply(policy: lockedPolicy, now: now)
        #expect(mockStore.applyCount == 1)

        // Auto-clears offline once lockedUntil passes
        let afterMidnight = DevicePolicy.parseISO("2027-01-01T08:05:00Z")!
        controller.recheckCachedPolicy(now: afterMidnight)
        #expect(controller.isShieldActive == false)
        #expect(mockStore.shielded == false)
        #expect(mockStore.clearCount == 1)
    }
}
