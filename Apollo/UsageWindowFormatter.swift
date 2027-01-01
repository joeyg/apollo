import Foundation

struct DailyWindowSummary: Identifiable, Equatable {
    let segmentKey: String
    let label: String
    let startHour: Int
    let countableMinutes: Int
    let exemptMinutes: Int
    let latestTimestamp: Date
    let allSynced: Bool

    var id: String { segmentKey }
}

enum UsageWindowFormatter {
    static func formatDuration(_ minutes: Int) -> String {
        let safe = max(0, minutes)
        let h = safe / 60
        let m = safe % 60
        if h == 0 { return "\(m)m" }
        if m == 0 { return "\(h)h" }
        return "\(h)h \(m)m"
    }

    static func formatHour12(_ hour24: Int) -> String {
        let normalized = ((hour24 % 24) + 24) % 24
        if normalized == 0 { return "12 AM" }
        if normalized == 12 { return "12 PM" }
        if normalized < 12 { return "\(normalized) AM" }
        return "\(normalized - 12) PM"
    }

    /// Parses keys like `twoHourSegment_08_10` into `(startHour: 8, label: "8 AM – 10 AM")`.
    static func parseSegmentLabel(_ segmentKey: String) -> (startHour: Int, label: String) {
        if segmentKey.hasPrefix("twoHourSegment_") {
            let parts = segmentKey.split(separator: "_")
            if parts.count == 3, let start = Int(parts[1]), let end = Int(parts[2]) {
                return (start, "\(formatHour12(start)) – \(formatHour12(end))")
            }
        }
        return (99, segmentKey)
    }

    /// Collapses raw 2-minute threshold `LogItem`s for a single day into clean per-window summaries.
    static func summarizeDay(_ day: String, in items: [LogItem]) -> [DailyWindowSummary] {
        struct Acc {
            var maxTotal = 0
            var maxExempt = 0
            var latest = Date.distantPast
            var allSynced = true
        }

        var map: [String: Acc] = [:]
        for item in items where item.day == day {
            var acc = map[item.segmentKey] ?? Acc()
            if item.isExemptEvent {
                acc.maxExempt = max(acc.maxExempt, item.minutesUsed)
            } else {
                acc.maxTotal = max(acc.maxTotal, item.minutesUsed)
            }
            if item.timestamp > acc.latest {
                acc.latest = item.timestamp
            }
            if !item.synced {
                acc.allSynced = false
            }
            map[item.segmentKey] = acc
        }

        return map.map { key, acc in
            let parsed = parseSegmentLabel(key)
            return DailyWindowSummary(
                segmentKey: key,
                label: parsed.label,
                startHour: parsed.startHour,
                countableMinutes: max(0, acc.maxTotal - acc.maxExempt),
                exemptMinutes: acc.maxExempt,
                latestTimestamp: acc.latest,
                allSynced: acc.allSynced
            )
        }.sorted {
            if $0.startHour != $1.startHour { return $0.startHour > $1.startHour }
            return $0.segmentKey > $1.segmentKey
        }
    }
}
