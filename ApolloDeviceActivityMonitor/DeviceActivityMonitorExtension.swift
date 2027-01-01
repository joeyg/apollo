//
//  DeviceActivityMonitorExtension.swift
//  ApolloDeviceActivityMonitor
//
//  Created by Joe Gasiorek on 9/15/25.
//

import DeviceActivity
import Foundation

private struct SpoolEventPayload: Codable {
    let id: String
    let timestamp: String
    let day: String
    let segmentKey: String
    let event: String
    let minutesUsed: Int
    let isExempt: Bool?
}

// Make sure your class name matches NSExtensionPrincipalClass in Info.plist.
class DeviceActivityMonitorExtension: DeviceActivityMonitor {
    private static let appGroupIdentifier = "group.com.github.joeyg.apollo"
    private static let spoolDirectoryName = "apollo_events"

    private static let isoFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static func localDayString(for date: Date) -> String {
        let calendar = Calendar.current
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        let year = comps.year ?? 1970
        let month = comps.month ?? 1
        let day = comps.day ?? 1
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    private static func isExemptEventName(_ eventName: String) -> Bool {
        eventName.hasPrefix("exempt_")
    }

    /// Parses cumulative minutes from threshold event names such as
    /// "twoMinute_24", "exempt_twoMinute_24", or "minute_01_15".
    private static func parseMinutes(from eventName: String) -> Int {
        let normalized = eventName.hasPrefix("exempt_")
            ? String(eventName.dropFirst("exempt_".count))
            : eventName

        if normalized.hasPrefix("twoMinute_"),
           let value = Int(normalized.dropFirst("twoMinute_".count)) {
            return max(0, value)
        }
        if normalized.hasPrefix("minute_") {
            let parts = normalized.split(separator: "_")
            if parts.count == 3, let hours = Int(parts[1]), let minutes = Int(parts[2]) {
                return max(0, hours * 60 + minutes)
            }
        }
        let digits = normalized.filter(\.isNumber)
        return max(0, Int(digits) ?? 0)
    }

    /// Writes each threshold event as an atomic JSON file inside the App Group container
    /// to avoid cross-process UserDefaults races and unbounded loss caps.
    private func writeSpoolEvent(event: DeviceActivityEvent.Name, activity: DeviceActivityName) {
        guard let containerURL = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: Self.appGroupIdentifier
        ) else {
            return
        }

        let spoolDir = containerURL.appendingPathComponent(Self.spoolDirectoryName, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: spoolDir, withIntermediateDirectories: true)
            let now = Date()
            let id = UUID().uuidString
            let payload = SpoolEventPayload(
                id: id,
                timestamp: Self.isoFormatter.string(from: now),
                day: Self.localDayString(for: now),
                segmentKey: activity.rawValue,
                event: event.rawValue,
                minutesUsed: Self.parseMinutes(from: event.rawValue),
                isExempt: Self.isExemptEventName(event.rawValue)
            )
            let data = try JSONEncoder().encode(payload)
            let epochMs = Int64(now.timeIntervalSince1970 * 1000)
            let fileURL = spoolDir.appendingPathComponent("\(epochMs)-\(id).json")
            try data.write(to: fileURL, options: .atomic)
        } catch {
            // Extension has strict memory/CPU limits; fail silently if disk write errors
        }
    }

    override func intervalDidStart(for activity: DeviceActivityName) {
        super.intervalDidStart(for: activity)
    }

    override func intervalDidEnd(for activity: DeviceActivityName) {
        super.intervalDidEnd(for: activity)
    }

    override func eventDidReachThreshold(_ event: DeviceActivityEvent.Name, activity: DeviceActivityName) {
        super.eventDidReachThreshold(event, activity: activity)
        writeSpoolEvent(event: event, activity: activity)
    }

    override func intervalWillStartWarning(for activity: DeviceActivityName) {
        super.intervalWillStartWarning(for: activity)
    }

    override func intervalWillEndWarning(for activity: DeviceActivityName) {
        super.intervalWillEndWarning(for: activity)
    }

    override func eventWillReachThresholdWarning(_ event: DeviceActivityEvent.Name, activity: DeviceActivityName) {
        super.eventWillReachThresholdWarning(event, activity: activity)
    }
}
