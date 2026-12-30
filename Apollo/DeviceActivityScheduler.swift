import Foundation
import DeviceActivity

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
    private static let monitoringActiveKey = "ApolloMonitoringActive"

    static var isMonitoringEnabled: Bool {
        UserDefaults.standard.bool(forKey: monitoringActiveKey)
    }

    /// Starts 12 repeating two-hour schedules covering the full 24-hour day,
    /// firing cumulative thresholds every 2 minutes (2..118 min) per window.
    static func startFullDayMonitoring() throws {
        let center = DeviceActivityCenter()

        // Clear any stale schedules before re-registering
        center.stopMonitoring(ApolloActivityNames.allKnown)

        for segment in 0..<12 {
            let startHour = segment * 2
            let activityName = ApolloActivityNames.twoHourSegments[segment]

            let schedule = DeviceActivitySchedule(
                intervalStart: DateComponents(hour: startHour, minute: 0, second: 0),
                intervalEnd: DateComponents(hour: startHour + 1, minute: 59, second: 59),
                repeats: true
            )

            // 59 events (2, 4, 6, ..., 118 minutes) — skips 0 so idle windows don't fire
            var eventsToMonitor: [DeviceActivityEvent.Name: DeviceActivityEvent] = [:]
            for step in 1..<60 {
                let offsetMinutes = step * 2
                let eventName = DeviceActivityEvent.Name(String(format: "twoMinute_%02d", offsetMinutes))
                let event = DeviceActivityEvent(threshold: DateComponents(minute: offsetMinutes))
                eventsToMonitor[eventName] = event
            }

            try center.startMonitoring(activityName, during: schedule, events: eventsToMonitor)
        }

        UserDefaults.standard.set(true, forKey: monitoringActiveKey)
    }

    static func stopFullDayMonitoring() {
        DeviceActivityCenter().stopMonitoring(ApolloActivityNames.allKnown)
        UserDefaults.standard.set(false, forKey: monitoringActiveKey)
    }
}
