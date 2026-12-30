//
//  ApolloTests.swift
//  ApolloTests
//
//  Created by Joe Gasiorek on 9/15/25.
//

import Foundation
import Testing
@testable import Apollo

struct ApolloTests {
    @Test func parsesTwoMinuteThresholdNames() {
        #expect(UsageEventHelpers.parseMinutes(from: "twoMinute_02") == 2)
        #expect(UsageEventHelpers.parseMinutes(from: "twoMinute_24") == 24)
        #expect(UsageEventHelpers.parseMinutes(from: "twoMinute_118") == 118)
        #expect(UsageEventHelpers.parseMinutes(from: "minute_01_15") == 75)
    }

    @Test func collapsesMultipleThresholdsPerSegmentToMax() {
        let events = [
            SpoolEventFile(id: "1", timestamp: "2026-12-30T18:02:00Z", day: "2026-12-30", segmentKey: "twoHourSegment_10_12", event: "twoMinute_02", minutesUsed: 2),
            SpoolEventFile(id: "2", timestamp: "2026-12-30T18:10:00Z", day: "2026-12-30", segmentKey: "twoHourSegment_10_12", event: "twoMinute_10", minutesUsed: 10),
            SpoolEventFile(id: "3", timestamp: "2026-12-30T18:06:00Z", day: "2026-12-30", segmentKey: "twoHourSegment_10_12", event: "twoMinute_06", minutesUsed: 6),
            SpoolEventFile(id: "4", timestamp: "2026-12-30T20:04:00Z", day: "2026-12-30", segmentKey: "twoHourSegment_12_14", event: "twoMinute_04", minutesUsed: 4),
        ]

        let collapsed = UsageEventHelpers.collapseSpoolEvents(events)
        #expect(collapsed.count == 2)
        #expect(collapsed[0].segmentKey == "twoHourSegment_10_12")
        #expect(collapsed[0].minutesUsed == 10)
        #expect(collapsed[1].segmentKey == "twoHourSegment_12_14")
        #expect(collapsed[1].minutesUsed == 4)
    }

    @Test func sumsDailyTotalFromMaxPerSegment() {
        let now = Date()
        let items = [
            LogItem(id: "1", timestamp: now, day: "2026-12-30", segmentKey: "twoHourSegment_10_12", event: "twoMinute_04", minutesUsed: 4, synced: true),
            LogItem(id: "2", timestamp: now, day: "2026-12-30", segmentKey: "twoHourSegment_10_12", event: "twoMinute_12", minutesUsed: 12, synced: false),
            LogItem(id: "3", timestamp: now, day: "2026-12-30", segmentKey: "twoHourSegment_14_16", event: "twoMinute_20", minutesUsed: 20, synced: false),
            LogItem(id: "4", timestamp: now, day: "2026-12-29", segmentKey: "twoHourSegment_14_16", event: "twoMinute_30", minutesUsed: 30, synced: true),
        ]

        #expect(UsageEventHelpers.totalMinutes(forDay: "2026-12-30", in: items) == 32)
        #expect(UsageEventHelpers.totalMinutes(forDay: "2026-12-29", in: items) == 30)
    }
}
