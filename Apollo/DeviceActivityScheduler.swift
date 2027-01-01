import DeviceActivity
import FamilyControls
import Foundation

enum ApolloActivityNames {
    static let legacyFullDay = DeviceActivityName("apollo.fullDay")

    static let twoHourSegments: [DeviceActivityName] = (0..<12).map { segment in
        let startHour = segment * 2
        return DeviceActivityName(String(format: "twoHourSegment_%02d_%02d", startHour, startHour + 2))
    }

    static var allKnown: [DeviceActivityName] {
        [legacyFullDay] + twoHourSegments
    }
}

enum DeviceActivityScheduler {
    /// Ground-truth count of active `DeviceActivityName` schedules currently registered with iOS.
    static var activeActivityCount: Int {
        DeviceActivityCenter().activities.count
    }

    /// Ground-truth check against iOS `DeviceActivityCenter` rather than a local flag.
    static var isMonitoringEnabled: Bool {
        let active = Set(DeviceActivityCenter().activities)
        return ApolloActivityNames.twoHourSegments.contains(where: { active.contains($0) })
    }

    /// Starts 12 repeating two-hour schedules covering the full 24-hour day,
    /// firing cumulative thresholds every 2 minutes (2..118 min) per window for total usage,
    /// plus parallel `exempt_twoMinute_*` thresholds scoped to Always-Allowed apps when configured.
    static func startFullDayMonitoring(exemptSelection: FamilyActivitySelection? = nil) throws {
        let center = DeviceActivityCenter()

        // Clear any stale schedules before re-registering
        center.stopMonitoring(ApolloActivityNames.allKnown)

        let hasExemptions: Bool
        if let exemptSelection {
            hasExemptions =
                !exemptSelection.applicationTokens.isEmpty
                || !exemptSelection.categoryTokens.isEmpty
                || !exemptSelection.webDomainTokens.isEmpty
        } else {
            hasExemptions = false
        }

        for segment in 0..<12 {
            let startHour = segment * 2
            let activityName = ApolloActivityNames.twoHourSegments[segment]

            let schedule = DeviceActivitySchedule(
                intervalStart: DateComponents(hour: startHour, minute: 0, second: 0),
                intervalEnd: DateComponents(hour: startHour + 1, minute: 59, second: 59),
                repeats: true
            )

            // 59 total-usage events (2, 4, 6, ..., 118 minutes) — skips 0 so idle windows don't fire,
            // and normalizes hour/minute components for thresholds >= 60 minutes.
            var eventsToMonitor: [DeviceActivityEvent.Name: DeviceActivityEvent] = [:]
            for step in 1..<60 {
                let offsetMinutes = step * 2
                let threshold = DateComponents(hour: offsetMinutes / 60, minute: offsetMinutes % 60)

                let totalEventName = DeviceActivityEvent.Name(String(format: "twoMinute_%02d", offsetMinutes))
                eventsToMonitor[totalEventName] = DeviceActivityEvent(threshold: threshold)

                if hasExemptions, let exemptSelection {
                    let exemptEventName = DeviceActivityEvent.Name(
                        String(format: "exempt_twoMinute_%02d", offsetMinutes)
                    )
                    eventsToMonitor[exemptEventName] = DeviceActivityEvent(
                        applications: exemptSelection.applicationTokens,
                        categories: exemptSelection.categoryTokens,
                        webDomains: exemptSelection.webDomainTokens,
                        threshold: threshold
                    )
                }
            }

            try center.startMonitoring(activityName, during: schedule, events: eventsToMonitor)
        }
    }

    static func stopFullDayMonitoring() {
        DeviceActivityCenter().stopMonitoring(ApolloActivityNames.allKnown)
    }
}
