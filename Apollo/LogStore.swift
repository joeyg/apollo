import Foundation
import UIKit
import Combine

struct LogItem: Identifiable, Equatable, Codable {
    let id: String
    let timestamp: Date
    let day: String
    let segmentKey: String
    let event: String
    let minutesUsed: Int
    var synced: Bool
    var isExempt: Bool?

    init(
        id: String,
        timestamp: Date,
        day: String,
        segmentKey: String,
        event: String,
        minutesUsed: Int,
        synced: Bool,
        isExempt: Bool? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.day = day
        self.segmentKey = segmentKey
        self.event = event
        self.minutesUsed = minutesUsed
        self.synced = synced
        self.isExempt = isExempt
    }

    var isExemptEvent: Bool {
        isExempt ?? UsageEventHelpers.isExemptEventName(event)
    }
}

struct SpoolEventFile: Codable, Equatable {
    let id: String
    let timestamp: String
    let day: String
    let segmentKey: String
    let event: String
    let minutesUsed: Int
    let isExempt: Bool?

    init(
        id: String,
        timestamp: String,
        day: String,
        segmentKey: String,
        event: String,
        minutesUsed: Int,
        isExempt: Bool? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.day = day
        self.segmentKey = segmentKey
        self.event = event
        self.minutesUsed = minutesUsed
        self.isExempt = isExempt
    }

    var isExemptEvent: Bool {
        isExempt ?? UsageEventHelpers.isExemptEventName(event)
    }
}

enum UsageEventHelpers {
    static func isExemptEventName(_ eventName: String) -> Bool {
        eventName.hasPrefix("exempt_")
    }

    /// Parses cumulative minutes from threshold event names such as
    /// "twoMinute_24", "exempt_twoMinute_24", or "minute_01_15".
    static func parseMinutes(from eventName: String) -> Int {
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

    /// Collapses multiple threshold events within the same `(day, segmentKey)`, subtracting
    /// any exempt-app minutes from total minutes in that window (`max(0, total - exempt)`).
    static func collapseSpoolEvents(_ events: [SpoolEventFile]) -> [UsageEventPayload] {
        struct WindowAcc {
            var day: String
            var segmentKey: String
            var latestTimestamp: String
            var maxTotal: Int
            var maxExempt: Int
            var hasExempt: Bool
        }

        var grouped: [String: WindowAcc] = [:]
        for file in events {
            let key = "\(file.day)::\(file.segmentKey)"
            var acc = grouped[key] ?? WindowAcc(
                day: file.day,
                segmentKey: file.segmentKey,
                latestTimestamp: file.timestamp,
                maxTotal: 0,
                maxExempt: 0,
                hasExempt: false
            )
            if file.timestamp > acc.latestTimestamp {
                acc.latestTimestamp = file.timestamp
            }
            if file.isExemptEvent {
                acc.maxExempt = max(acc.maxExempt, file.minutesUsed)
                acc.hasExempt = true
            } else {
                acc.maxTotal = max(acc.maxTotal, file.minutesUsed)
            }
            grouped[key] = acc
        }

        return grouped.values.map { acc in
            let netMinutes = max(0, acc.maxTotal - acc.maxExempt)
            return UsageEventPayload(
                day: acc.day,
                timestamp: acc.latestTimestamp,
                segmentKey: acc.segmentKey,
                minutesUsed: netMinutes,
                mode: acc.hasExempt ? "set" : "max"
            )
        }.sorted {
            if $0.day != $1.day { return $0.day < $1.day }
            return $0.segmentKey < $1.segmentKey
        }
    }

    /// Builds exact `mode: "set"` payloads for each touched `(day, segmentKey)` using the full
    /// persisted history so late-arriving exempt thresholds accurately subtract from earlier totals.
    static func buildCountablePayloads(
        forTouchedEvents pending: [SpoolEventFile],
        history: [LogItem],
        isoFormatter: (Date) -> String
    ) -> [UsageEventPayload] {
        var latestTsByKey: [String: String] = [:]
        var touchedMeta: [String: (day: String, segmentKey: String)] = [:]

        for file in pending {
            let key = "\(file.day)::\(file.segmentKey)"
            touchedMeta[key] = (file.day, file.segmentKey)
            if let existing = latestTsByKey[key] {
                if file.timestamp > existing {
                    latestTsByKey[key] = file.timestamp
                }
            } else {
                latestTsByKey[key] = file.timestamp
            }
        }

        var maxTotalByKey: [String: Int] = [:]
        var maxExemptByKey: [String: Int] = [:]
        var latestDateByKey: [String: Date] = [:]

        for item in history {
            let key = "\(item.day)::\(item.segmentKey)"
            guard touchedMeta[key] != nil else { continue }
            if item.isExemptEvent {
                maxExemptByKey[key] = max(maxExemptByKey[key] ?? 0, item.minutesUsed)
            } else {
                maxTotalByKey[key] = max(maxTotalByKey[key] ?? 0, item.minutesUsed)
            }
            if let prev = latestDateByKey[key] {
                if item.timestamp > prev { latestDateByKey[key] = item.timestamp }
            } else {
                latestDateByKey[key] = item.timestamp
            }
        }

        // Also incorporate pending files directly in case history was capped or cleared
        for file in pending {
            let key = "\(file.day)::\(file.segmentKey)"
            if file.isExemptEvent {
                maxExemptByKey[key] = max(maxExemptByKey[key] ?? 0, file.minutesUsed)
            } else {
                maxTotalByKey[key] = max(maxTotalByKey[key] ?? 0, file.minutesUsed)
            }
        }

        return touchedMeta.map { key, meta in
            let total = maxTotalByKey[key] ?? 0
            let exempt = maxExemptByKey[key] ?? 0
            let countable = max(0, total - exempt)
            let ts = latestTsByKey[key] ?? isoFormatter(latestDateByKey[key] ?? Date())
            return UsageEventPayload(
                day: meta.day,
                timestamp: ts,
                segmentKey: meta.segmentKey,
                minutesUsed: countable,
                mode: "set"
            )
        }.sorted {
            if $0.day != $1.day { return $0.day < $1.day }
            return $0.segmentKey < $1.segmentKey
        }
    }

    /// Sums net countable minutes (`max(0, maxTotal - maxExempt)`) per `segmentKey` for a given `day`.
    static func totalMinutes(forDay day: String, in items: [LogItem]) -> Int {
        var maxTotalBySegment: [String: Int] = [:]
        var maxExemptBySegment: [String: Int] = [:]
        for item in items where item.day == day {
            if item.isExemptEvent {
                maxExemptBySegment[item.segmentKey] = max(
                    maxExemptBySegment[item.segmentKey] ?? 0,
                    item.minutesUsed
                )
            } else {
                maxTotalBySegment[item.segmentKey] = max(
                    maxTotalBySegment[item.segmentKey] ?? 0,
                    item.minutesUsed
                )
            }
        }
        let segments = Set(maxTotalBySegment.keys).union(maxExemptBySegment.keys)
        let sum = segments.reduce(0) { acc, seg in
            let total = maxTotalBySegment[seg] ?? 0
            let exempt = maxExemptBySegment[seg] ?? 0
            return acc + max(0, total - exempt)
        }
        return min(1440, sum)
    }

    /// Sums exempt (Always-Allowed) minutes per `segmentKey` for a given `day`.
    static func totalExemptMinutes(forDay day: String, in items: [LogItem]) -> Int {
        var maxExemptBySegment: [String: Int] = [:]
        for item in items where item.day == day && item.isExemptEvent {
            maxExemptBySegment[item.segmentKey] = max(
                maxExemptBySegment[item.segmentKey] ?? 0,
                item.minutesUsed
            )
        }
        return min(1440, maxExemptBySegment.values.reduce(0, +))
    }

    static func localDayString(for date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 1970, comps.month ?? 1, comps.day ?? 1)
    }
}

@MainActor
final class LogStore: ObservableObject {
    static let shared = LogStore()

    private let appGroupIdentifier = ApolloConfig.appGroupIdentifier
    private let spoolDirectoryName = ApolloConfig.spoolDirectoryName
    private let legacyEventLogsKey = "DeviceActivityEventLogs"
    private let legacyConsolidatedLogsKey = "ConsolidatedDeviceActivityEventLogs"
    private let historyFileName = "apollo_history.json"
    private let lastSyncDateKey = "ApolloLastSyncDate"
    private let maxHistoryItems = 500
    private let uploadChunkSize = 200

    private static let isoWithFractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let isoBasic = ISO8601DateFormatter()

    @Published private(set) var items: [LogItem] = []
    @Published private(set) var pendingCount: Int = 0
    @Published private(set) var todayMinutes: Int = 0
    @Published private(set) var todayExemptMinutes: Int = 0
    @Published private(set) var isSyncing: Bool = false
    @Published private(set) var lastSyncDate: Date? = nil
    @Published private(set) var lastSyncError: String? = nil
    @Published private(set) var currentPolicy: DevicePolicy? = ShieldController.shared.currentPolicy

    var isDeviceLocked: Bool {
        ShieldController.shared.isShieldActive
    }

    private var refreshTask: Task<Void, Never>? = nil

    init() {
        if let savedTs = UserDefaults.standard.object(forKey: lastSyncDateKey) as? Date {
            self.lastSyncDate = savedTs
        }
        load()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleWillEnterForeground),
            name: UIScene.willEnterForegroundNotification,
            object: nil
        )
    }

    @objc private func handleWillEnterForeground() {
        load()
        Task {
            await syncPendingEvents()
        }
    }

    private func containerURL() -> URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier)
    }

    private func spoolDirectoryURL() -> URL? {
        containerURL()?.appendingPathComponent(spoolDirectoryName, isDirectory: true)
    }

    private func historyFileURL() -> URL? {
        containerURL()?.appendingPathComponent(historyFileName)
    }

    /// Reads pending atomic spool files from the App Group container, migrates any legacy
    /// UserDefaults logs into the spool, and refreshes the displayed history.
    func load() {
        migrateLegacyUserDefaultsToSpool()

        let pendingFiles = readPendingSpoolFiles()
        pendingCount = pendingFiles.count

        var history = readHistory()
        let existingIds = Set(history.map(\.id))

        for (_, payload) in pendingFiles {
            if !existingIds.contains(payload.id),
               let date = Self.parseISO(payload.timestamp) {
                history.append(
                    LogItem(
                        id: payload.id,
                        timestamp: date,
                        day: payload.day,
                        segmentKey: payload.segmentKey,
                        event: payload.event,
                        minutesUsed: payload.minutesUsed,
                        synced: false,
                        isExempt: payload.isExemptEvent
                    )
                )
            }
        }

        history.sort(by: { $0.timestamp > $1.timestamp })
        if history.count > maxHistoryItems {
            history = Array(history.prefix(maxHistoryItems))
        }

        saveHistory(history)
        self.items = history
        let today = UsageEventHelpers.localDayString(for: Date())
        self.todayMinutes = UsageEventHelpers.totalMinutes(forDay: today, in: history)
        self.todayExemptMinutes = UsageEventHelpers.totalExemptMinutes(forDay: today, in: history)
    }

    /// Fetches the latest lock/unlock policy from ApolloWeb and applies it via `ShieldController`.
    @discardableResult
    func refreshPolicy() async -> Bool {
        guard let baseURL = ApolloConfig.shared.baseURL,
              let deviceToken = ApolloConfig.shared.deviceToken else {
            ShieldController.shared.recheckCachedPolicy()
            currentPolicy = ShieldController.shared.currentPolicy
            return false
        }

        do {
            let response = try await ApolloAPIClient.shared.fetchDevicePolicy(
                baseURL: baseURL,
                deviceToken: deviceToken,
                deviceId: ApolloConfig.shared.deviceId
            )
            if ApolloConfig.shared.deviceId == nil {
                ApolloConfig.shared.deviceId = response.deviceId
            }
            ShieldController.shared.apply(policy: response.policy)
            currentPolicy = response.policy
            return true
        } catch {
            ShieldController.shared.recheckCachedPolicy()
            currentPolicy = ShieldController.shared.currentPolicy
            return false
        }
    }

    /// Uploads a stored APNs device token if one was received before pairing completed.
    func uploadPendingApnsTokenIfNeeded() async {
        guard let apnsToken = UserDefaults.standard.string(forKey: "ApolloPendingApnsToken"),
              !apnsToken.isEmpty,
              let baseURL = ApolloConfig.shared.baseURL,
              let deviceToken = ApolloConfig.shared.deviceToken else {
            return
        }

        do {
            try await ApolloAPIClient.shared.registerApnsToken(
                baseURL: baseURL,
                deviceToken: deviceToken,
                deviceId: ApolloConfig.shared.deviceId,
                apnsDeviceToken: apnsToken
            )
        } catch {
            // Non-fatal; will retry on next launch/sync
        }
    }

    /// Uploads all pending App Group spool events to ApolloWeb in chunked collapsed batches,
    /// deleting only the specific spool files whose upload succeeded.
    @discardableResult
    func syncPendingEvents() async -> Bool {
        guard !isSyncing else { return false }

        load()
        let pendingFiles = readPendingSpoolFiles()
        pendingCount = pendingFiles.count

        guard let baseURL = ApolloConfig.shared.baseURL,
              let deviceToken = ApolloConfig.shared.deviceToken else {
            ShieldController.shared.recheckCachedPolicy()
            currentPolicy = ShieldController.shared.currentPolicy
            if !pendingFiles.isEmpty {
                lastSyncError = "Pair this device with ApolloWeb to enable syncing."
                return false
            }
            return true
        }

        if pendingFiles.isEmpty {
            lastSyncError = nil
            await uploadPendingApnsTokenIfNeeded()
            _ = await refreshPolicy()
            return true
        }

        isSyncing = true
        lastSyncError = nil
        defer { isSyncing = false }

        let batch = UsageEventHelpers.buildCountablePayloads(
            forTouchedEvents: pendingFiles.map(\.1),
            history: self.items,
            isoFormatter: { Self.isoWithFractional.string(from: $0) }
        )
        guard !batch.isEmpty else {
            _ = await refreshPolicy()
            return true
        }

        do {
            var latestPolicy: DevicePolicy? = nil
            for start in stride(from: 0, to: batch.count, by: uploadChunkSize) {
                let end = min(start + uploadChunkSize, batch.count)
                let slice = Array(batch[start..<end])
                let result = try await ApolloAPIClient.shared.uploadUsageEvents(
                    baseURL: baseURL,
                    deviceToken: deviceToken,
                    deviceId: ApolloConfig.shared.deviceId,
                    events: slice
                )
                if ApolloConfig.shared.deviceId == nil {
                    ApolloConfig.shared.deviceId = result.deviceId
                }
                if let policy = result.policy {
                    latestPolicy = policy
                }
            }

            if let latestPolicy {
                ShieldController.shared.apply(policy: latestPolicy)
                currentPolicy = latestPolicy
            }

            await uploadPendingApnsTokenIfNeeded()

            // Only delete the exact files we just uploaded — any new files written
            // concurrently by the extension remain untouched for the next sync.
            let uploadedIds = Set(pendingFiles.map { $0.1.id })
            for (fileURL, _) in pendingFiles {
                try? FileManager.default.removeItem(at: fileURL)
            }

            let now = Date()
            lastSyncDate = now
            UserDefaults.standard.set(now, forKey: lastSyncDateKey)

            var history = readHistory()
            for index in history.indices where uploadedIds.contains(history[index].id) {
                history[index].synced = true
            }
            saveHistory(history)
            self.items = history
            self.pendingCount = readPendingSpoolFiles().count
            let today = UsageEventHelpers.localDayString(for: Date())
            self.todayMinutes = UsageEventHelpers.totalMinutes(forDay: today, in: history)
            self.todayExemptMinutes = UsageEventHelpers.totalExemptMinutes(forDay: today, in: history)
            return true
        } catch {
            lastSyncError = error.localizedDescription
            return false
        }
    }

    func startAutoRefresh(every seconds: UInt64 = 60) {
        stopAutoRefresh()
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.load()
                await self?.syncPendingEvents()
                do {
                    try await Task.sleep(nanoseconds: seconds * 1_000_000_000)
                } catch {
                    break
                }
            }
        }
    }

    func stopAutoRefresh() {
        refreshTask?.cancel()
        refreshTask = nil
    }

    func clearHistory() {
        if let historyURL = historyFileURL() {
            try? FileManager.default.removeItem(at: historyURL)
        }
        if let defaults = UserDefaults(suiteName: appGroupIdentifier) {
            defaults.removeObject(forKey: legacyEventLogsKey)
            defaults.removeObject(forKey: legacyConsolidatedLogsKey)
        }
        self.items = []
        self.todayMinutes = 0
        self.todayExemptMinutes = 0
        load()
    }

    // MARK: - Spool & History Persistence

    private func readPendingSpoolFiles() -> [(URL, SpoolEventFile)] {
        guard let spoolDir = spoolDirectoryURL(),
              let urls = try? FileManager.default.contentsOfDirectory(
                at: spoolDir,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
              ) else {
            return []
        }

        let decoder = JSONDecoder()
        var results: [(URL, SpoolEventFile)] = []
        for url in urls where url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url),
                  let decoded = try? decoder.decode(SpoolEventFile.self, from: data) else {
                continue
            }
            results.append((url, decoded))
        }
        return results
    }

    private func readHistory() -> [LogItem] {
        guard let url = historyFileURL(),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([LogItem].self, from: data) else {
            return []
        }
        return decoded
    }

    private func saveHistory(_ history: [LogItem]) {
        guard let url = historyFileURL(),
              let data = try? JSONEncoder().encode(history) else {
            return
        }
        try? data.write(to: url, options: .atomic)
    }

    /// One-time migration for any events previously written to App Group UserDefaults.
    private func migrateLegacyUserDefaultsToSpool() {
        guard let defaults = UserDefaults(suiteName: appGroupIdentifier),
              let spoolDir = spoolDirectoryURL() else {
            return
        }

        let legacyLines = (defaults.array(forKey: legacyEventLogsKey) as? [String]) ?? []
        guard !legacyLines.isEmpty else { return }

        try? FileManager.default.createDirectory(at: spoolDir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()

        for line in legacyLines {
            let parts = line.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count == 3,
                  let date = Self.parseISO(String(parts[0])) else {
                continue
            }
            let eventName = String(parts[1])
            let activityName = String(parts[2])
            let id = UUID().uuidString
            let payload = SpoolEventFile(
                id: id,
                timestamp: Self.isoWithFractional.string(from: date),
                day: UsageEventHelpers.localDayString(for: date),
                segmentKey: activityName,
                event: eventName,
                minutesUsed: UsageEventHelpers.parseMinutes(from: eventName)
            )
            if let data = try? encoder.encode(payload) {
                let epochMs = Int64(date.timeIntervalSince1970 * 1000)
                let fileURL = spoolDir.appendingPathComponent("\(epochMs)-\(id).json")
                try? data.write(to: fileURL, options: .atomic)
            }
        }

        defaults.removeObject(forKey: legacyEventLogsKey)
    }

    private static func parseISO(_ value: String) -> Date? {
        isoWithFractional.date(from: value) ?? isoBasic.date(from: value)
    }
}
