import Foundation
import Testing
@testable import Apollo

struct AlwaysAllowedTests {
    @Test func parsesExemptAndTotalEventNames() {
        #expect(UsageEventHelpers.isExemptEventName("exempt_twoMinute_02") == true)
        #expect(UsageEventHelpers.isExemptEventName("twoMinute_02") == false)
        #expect(UsageEventHelpers.parseMinutes(from: "exempt_twoMinute_14") == 14)
        #expect(UsageEventHelpers.parseMinutes(from: "exempt_twoMinute_118") == 118)
        #expect(UsageEventHelpers.parseMinutes(from: "twoMinute_24") == 24)
    }

    @Test func subtractsExemptMinutesPerWindowAndClampsAtZero() {
        let now = Date()
        let items = [
            // Window 10-12: 20m total, 8m Apple Music -> 12m countable
            LogItem(id: "1", timestamp: now, day: "2026-12-31", segmentKey: "twoHourSegment_10_12", event: "twoMinute_20", minutesUsed: 20, synced: true, isExempt: false),
            LogItem(id: "2", timestamp: now, day: "2026-12-31", segmentKey: "twoHourSegment_10_12", event: "exempt_twoMinute_08", minutesUsed: 8, synced: true, isExempt: true),
            // Window 12-14: 6m total, 8m exempt (due to step jitter) -> clamped to 0m countable
            LogItem(id: "3", timestamp: now, day: "2026-12-31", segmentKey: "twoHourSegment_12_14", event: "twoMinute_06", minutesUsed: 6, synced: true, isExempt: false),
            LogItem(id: "4", timestamp: now, day: "2026-12-31", segmentKey: "twoHourSegment_12_14", event: "exempt_twoMinute_08", minutesUsed: 8, synced: true, isExempt: true),
            // Window 14-16: 10m total, 0m exempt -> 10m countable
            LogItem(id: "5", timestamp: now, day: "2026-12-31", segmentKey: "twoHourSegment_14_16", event: "twoMinute_10", minutesUsed: 10, synced: false, isExempt: false),
        ]

        #expect(UsageEventHelpers.totalMinutes(forDay: "2026-12-31", in: items) == 22)
        #expect(UsageEventHelpers.totalExemptMinutes(forDay: "2026-12-31", in: items) == 16)
    }

    @Test func buildCountablePayloadsUsesFullHistoryWhenLateExemptEventArrives() {
        let earlier = Date(timeIntervalSince1970: 1798740000)
        let later = Date(timeIntervalSince1970: 1798740120)

        // Earlier sync already recorded total = 16m in 10-12
        let history = [
            LogItem(id: "t1", timestamp: earlier, day: "2026-12-31", segmentKey: "twoHourSegment_10_12", event: "twoMinute_16", minutesUsed: 16, synced: true, isExempt: false),
            LogItem(id: "e1", timestamp: later, day: "2026-12-31", segmentKey: "twoHourSegment_10_12", event: "exempt_twoMinute_10", minutesUsed: 10, synced: false, isExempt: true),
        ]

        // Only the new exempt event is pending upload in this batch
        let pending = [
            SpoolEventFile(id: "e1", timestamp: "2026-12-31T18:02:00Z", day: "2026-12-31", segmentKey: "twoHourSegment_10_12", event: "exempt_twoMinute_10", minutesUsed: 10, isExempt: true),
        ]

        let payloads = UsageEventHelpers.buildCountablePayloads(
            forTouchedEvents: pending,
            history: history,
            isoFormatter: { _ in "2026-12-31T18:02:00Z" }
        )

        #expect(payloads.count == 1)
        #expect(payloads[0].segmentKey == "twoHourSegment_10_12")
        #expect(payloads[0].minutesUsed == 6)
        #expect(payloads[0].mode == "set")
    }

    @Test func hashesParentPinDeterministically() {
        let h1 = AlwaysAllowedStore.hashPin("1234")
        let h2 = AlwaysAllowedStore.hashPin(" 1234 ")
        let h3 = AlwaysAllowedStore.hashPin("4321")
        #expect(h1.count == 64)
        #expect(h1 == h2)
        #expect(h1 != h3)
    }

    @Test func formatsAndSummarizesDailyWindowsCleanly() {
        #expect(UsageWindowFormatter.parseSegmentLabel("twoHourSegment_00_02").label == "12 AM – 2 AM")
        #expect(UsageWindowFormatter.parseSegmentLabel("twoHourSegment_14_16").label == "2 PM – 4 PM")

        let now = Date()
        let items = [
            LogItem(id: "1", timestamp: now, day: "2027-01-01", segmentKey: "twoHourSegment_08_10", event: "twoMinute_14", minutesUsed: 14, synced: true, isExempt: false),
            LogItem(id: "2", timestamp: now, day: "2027-01-01", segmentKey: "twoHourSegment_08_10", event: "exempt_twoMinute_06", minutesUsed: 6, synced: true, isExempt: true),
            LogItem(id: "3", timestamp: now, day: "2027-01-01", segmentKey: "twoHourSegment_10_12", event: "twoMinute_04", minutesUsed: 4, synced: false, isExempt: false),
        ]

        let summaries = UsageWindowFormatter.summarizeDay("2027-01-01", in: items)
        #expect(summaries.count == 2)
        // Newest window first
        #expect(summaries[0].label == "10 AM – 12 PM")
        #expect(summaries[0].countableMinutes == 4)
        #expect(summaries[0].allSynced == false)

        #expect(summaries[1].label == "8 AM – 10 AM")
        #expect(summaries[1].countableMinutes == 8)
        #expect(summaries[1].exemptMinutes == 6)
        #expect(summaries[1].allSynced == true)
    }
}
