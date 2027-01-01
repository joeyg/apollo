//
//  ContentView.swift
//  Apollo
//
//  Created by Joe Gasiorek on 9/15/25.
//

import FamilyControls
import Foundation
import SwiftUI
import UIKit

struct ContentView: View {
    @EnvironmentObject var logStore: LogStore
    @ObservedObject private var config = ApolloConfig.shared
    @ObservedObject private var alwaysAllowed = AlwaysAllowedStore.shared
    @Environment(\.scenePhase) private var scenePhase

    @State private var authStatus: AuthorizationStatus = AuthorizationCenter.shared.authorizationStatus
    @State private var activeScheduleCount: Int = DeviceActivityScheduler.activeActivityCount
    @State private var monitoringEnabled: Bool = DeviceActivityScheduler.isMonitoringEnabled
    @State private var syncFeedback: String? = nil
    @State private var showingParentSettings = false

    private var todayKey: String {
        UsageEventHelpers.localDayString(for: Date())
    }

    private var todayWindows: [DailyWindowSummary] {
        UsageWindowFormatter.summarizeDay(todayKey, in: logStore.items)
    }

    private var displayedTodayMinutes: Int {
        max(logStore.todayMinutes, logStore.currentPolicy?.todayMinutes ?? 0)
    }

    private var dailyLimitMinutes: Int? {
        logStore.currentPolicy?.todayLimitMinutes
    }

    private var remainingMinutes: Int? {
        guard let limit = dailyLimitMinutes else { return nil }
        return max(0, limit - displayedTodayMinutes)
    }

    private var progressFraction: Double {
        guard let limit = dailyLimitMinutes else { return 0 }
        if limit == 0 {
            return displayedTodayMinutes > 0 ? 1.0 : 0.0
        }
        return min(1.0, Double(displayedTodayMinutes) / Double(limit))
    }

    private var ringColor: Color {
        if logStore.isDeviceLocked { return .red }
        guard let limit = dailyLimitMinutes else { return .accentColor }
        if limit == 0 { return displayedTodayMinutes > 0 ? .red : .green }
        let ratio = Double(displayedTodayMinutes) / Double(limit)
        if ratio >= 1.0 { return .red }
        if ratio >= 0.8 { return .orange }
        return .green
    }

    private var needsAttentionMessage: String? {
        if authStatus != .approved {
            return "Screen Time permission is required before Apollo can track usage."
        }
        if !config.isConfiguredForSync {
            return "This device isn't paired with screentime.dad yet."
        }
        if !monitoringEnabled {
            return "24-hour monitoring is currently stopped."
        }
        return nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    heroCard

                    if let attention = needsAttentionMessage {
                        attentionBanner(attention)
                    } else {
                        compactHealthStrip
                    }

                    todayActivityCard
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                .frame(maxWidth: 680)
                .frame(maxWidth: .infinity)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Apollo")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showingParentSettings = true
                    } label: {
                        Label(
                            "Parent Settings",
                            systemImage: alwaysAllowed.hasParentPin ? "lock.circle" : "gearshape"
                        )
                    }
                }
            }
            .refreshable {
                refreshSystemState()
                logStore.load()
                await logStore.syncPendingEvents()
            }
            .task {
                refreshSystemState()
                logStore.startAutoRefresh()
            }
            .onChange(of: scenePhase) { _, newPhase in
                switch newPhase {
                case .active:
                    refreshSystemState()
                    logStore.startAutoRefresh()
                case .background:
                    logStore.stopAutoRefresh()
                    BackgroundTaskManager.shared.scheduleAppRefresh()
                default:
                    logStore.stopAutoRefresh()
                }
            }
            .sheet(isPresented: $showingParentSettings) {
                ParentSettingsSheet {
                    refreshSystemState()
                }
                .environmentObject(logStore)
            }
        }
    }

    // MARK: - Hero Card

    private var heroCard: some View {
        VStack(spacing: 20) {
            // Top pill row: Lock state + Device name
            HStack {
                HStack(spacing: 6) {
                    Circle()
                        .fill(logStore.isDeviceLocked ? Color.red : Color.green)
                        .frame(width: 8, height: 8)
                    Text(
                        logStore.isDeviceLocked
                            ? (logStore.currentPolicy?.message ?? "Screen Time Paused")
                            : "Active"
                    )
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(logStore.isDeviceLocked ? .red : .green)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    (logStore.isDeviceLocked ? Color.red : Color.green).opacity(0.12),
                    in: Capsule()
                )

                Spacer()

                if let deviceId = config.deviceId, config.isConfiguredForSync {
                    Text(config.deviceName.isEmpty ? "Device #\(deviceId)" : config.deviceName)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            // Progress Ring + Headline Duration
            ZStack {
                Circle()
                    .stroke(Color(.tertiarySystemFill), lineWidth: 16)

                if dailyLimitMinutes != nil || logStore.isDeviceLocked {
                    Circle()
                        .trim(from: 0, to: logStore.isDeviceLocked ? 1.0 : progressFraction)
                        .stroke(
                            ringColor.gradient,
                            style: StrokeStyle(lineWidth: 16, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .animation(.easeOut(duration: 0.4), value: progressFraction)
                } else {
                    Circle()
                        .trim(from: 0, to: 0.75)
                        .stroke(
                            Color.accentColor.opacity(0.35),
                            style: StrokeStyle(lineWidth: 16, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                }

                VStack(spacing: 4) {
                    Text(UsageWindowFormatter.formatDuration(displayedTodayMinutes))
                        .font(.system(size: 40, weight: .bold, design: .rounded))
                        .contentTransition(.numericText())

                    if let limit = dailyLimitMinutes {
                        Text("of \(UsageWindowFormatter.formatDuration(limit)) today")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("used today")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    if let remaining = remainingMinutes, !logStore.isDeviceLocked {
                        Text(
                            remaining > 0
                                ? "\(UsageWindowFormatter.formatDuration(remaining)) left"
                                : "Daily limit reached"
                        )
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(remaining > 0 ? Color.secondary : Color.red)
                        .padding(.top, 2)
                    } else if logStore.isDeviceLocked,
                              let until = DevicePolicy.parseISO(logStore.currentPolicy?.lockedUntil) {
                        Text("Resumes \(until.formatted(date: .omitted, time: .shortened))")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.red)
                            .padding(.top, 2)
                    }
                }
            }
            .frame(width: 210, height: 210)
            .padding(.vertical, 4)

            // Exempt & Sync chips
            VStack(spacing: 12) {
                if logStore.todayExemptMinutes > 0 || alwaysAllowed.hasExemptions {
                    HStack(spacing: 6) {
                        Image(systemName: "music.note")
                            .font(.caption)
                            .foregroundStyle(.green)
                        if logStore.todayExemptMinutes > 0 {
                            Text(
                                "\(UsageWindowFormatter.formatDuration(logStore.todayExemptMinutes)) exempt today (\(alwaysAllowed.summaryText))"
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        } else {
                            Text("Always allowed: \(alwaysAllowed.summaryText)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color(.secondarySystemGroupedBackground), in: Capsule())
                }

                HStack(spacing: 12) {
                    Button {
                        Task {
                            syncFeedback = nil
                            let ok = await logStore.syncPendingEvents()
                            refreshSystemState()
                            syncFeedback = ok
                                ? "Synced just now"
                                : (logStore.lastSyncError ?? "Sync failed")
                        }
                    } label: {
                        HStack(spacing: 6) {
                            if logStore.isSyncing {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Image(systemName: "arrow.triangle.2.circlepath")
                            }
                            Text(logStore.isSyncing ? "Syncing…" : "Sync Now")
                                .font(.subheadline.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                    }
                    .buttonStyle(.borderedProminent)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .disabled(logStore.isSyncing)
                }

                HStack(spacing: 6) {
                    if let syncError = logStore.lastSyncError {
                        Label(syncError, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.red)
                    } else if let syncFeedback {
                        Text(syncFeedback)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if let lastSync = logStore.lastSyncDate {
                        Text("Last synced \(lastSync.formatted(date: .omitted, time: .shortened))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if logStore.pendingCount > 0 {
                        Text("· \(logStore.pendingCount) queued")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
            }
        }
        .padding(22)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    // MARK: - Attention Banner / Compact Health Strip

    private func attentionBanner(_ message: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.title3)
                .foregroundStyle(.orange)

            VStack(alignment: .leading, spacing: 2) {
                Text("Setup Attention Needed")
                    .font(.subheadline.weight(.semibold))
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button("Fix") {
                showingParentSettings = true
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(16)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.orange.opacity(0.3), lineWidth: 1)
        )
    }

    private var compactHealthStrip: some View {
        HStack(spacing: 16) {
            healthBadge(icon: "checkmark.seal.fill", label: "Screen Time", color: .green)
            healthBadge(
                icon: "clock.badge.checkmark",
                label: "\(activeScheduleCount) Windows",
                color: .green
            )
            healthBadge(icon: "icloud.and.arrow.up", label: "Connected", color: .blue)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .padding(.horizontal, 16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func healthBadge(icon: String, label: String, color: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(color)
            Text(label)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Today's Activity Breakdown

    private var todayActivityCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Today's Time Blocks")
                    .font(.headline)
                Spacer()
                Text("This iPad")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if todayWindows.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "clock")
                        .font(.title2)
                        .foregroundStyle(.tertiary)
                    Text("No screen time recorded yet today")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 20)
            } else {
                VStack(spacing: 10) {
                    ForEach(todayWindows) { window in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(window.label)
                                    .font(.subheadline.weight(.medium))
                                HStack(spacing: 6) {
                                    Text("Updated \(window.latestTimestamp.formatted(date: .omitted, time: .shortened))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    if window.exemptMinutes > 0 {
                                        Text("· \(UsageWindowFormatter.formatDuration(window.exemptMinutes)) exempt")
                                            .font(.caption)
                                            .foregroundStyle(.green)
                                    }
                                }
                            }

                            Spacer()

                            HStack(spacing: 6) {
                                Text(UsageWindowFormatter.formatDuration(window.countableMinutes))
                                    .font(.subheadline.weight(.semibold))
                                Image(systemName: window.allSynced ? "checkmark.circle.fill" : "clock.fill")
                                    .font(.caption)
                                    .foregroundStyle(window.allSynced ? .green : .orange)
                            }
                        }
                        .padding(.vertical, 6)

                        if window.id != todayWindows.last?.id {
                            Divider()
                        }
                    }
                }
            }
        }
        .padding(18)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func refreshSystemState() {
        authStatus = ScreenTimeAuthorization.authorizationStatus
        activeScheduleCount = DeviceActivityScheduler.activeActivityCount
        monitoringEnabled = DeviceActivityScheduler.isMonitoringEnabled
    }
}

struct ServerSetupView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var logStore: LogStore
    @ObservedObject private var config = ApolloConfig.shared

    @State private var baseURL: String = ApolloConfig.shared.baseURLString
    @State private var deviceName: String = ApolloConfig.shared.deviceName.isEmpty
        ? UIDevice.current.name
        : ApolloConfig.shared.deviceName
    @State private var deviceKind: ApolloDeviceKind = .detected
    @State private var pairingKey: String = ""

    @State private var manualDeviceId: String = ApolloConfig.shared.deviceId.map(String.init) ?? ""
    @State private var manualToken: String = ""

    @State private var isWorking = false
    @State private var feedbackMessage: String? = nil
    @State private var isError = false

    var body: some View {
        NavigationStack {
            Form {
                Section("ApolloWeb Server") {
                    TextField(ApolloConfig.defaultServerURL, text: $baseURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                Section {
                    TextField("Device ID (optional with apl_ token)", text: $manualDeviceId)
                        .keyboardType(.numberPad)
                    SecureField("Device Token (apl_...)", text: $manualToken)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Button("Save Device Token") {
                        saveManualCredentials()
                    }
                    .disabled(baseURL.trimmingCharacters(in: .whitespaces).isEmpty || manualToken.trimmingCharacters(in: .whitespaces).isEmpty)
                } header: {
                    Text("Recommended: Pair with Device Token")
                } footer: {
                    Text("Add this iPad in screentime.dad → Profiles & Devices → + Add Device, then paste the apl_... token here.")
                }

                Section {
                    TextField("Device Name", text: $deviceName)
                    Picker("Device Type", selection: $deviceKind) {
                        ForEach(ApolloDeviceKind.allCases) { kind in
                            Text(kind.rawValue).tag(kind)
                        }
                    }
                    SecureField("Pairing Key (DEVICE_API_KEY)", text: $pairingKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Button {
                        Task { await registerAndPair() }
                    } label: {
                        if isWorking {
                            ProgressView()
                        } else {
                            Text("Auto-Register & Mint Token")
                        }
                    }
                    .disabled(isWorking || baseURL.trimmingCharacters(in: .whitespaces).isEmpty || pairingKey.isEmpty || deviceName.trimmingCharacters(in: .whitespaces).isEmpty)
                } header: {
                    Text("Or Auto-Register with Pairing Key")
                }

                if config.isConfiguredForSync {
                    Section {
                        Button("Unpair This Device", role: .destructive) {
                            config.clearPairing()
                            feedbackMessage = "Cleared stored pairing credentials."
                            isError = false
                        }
                    }
                }

                if let feedbackMessage {
                    Section {
                        Text(feedbackMessage)
                            .foregroundStyle(isError ? .red : .green)
                            .font(.footnote)
                    }
                }
            }
            .navigationTitle("Server Setup")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func registerAndPair() async {
        config.baseURLString = baseURL
        guard let url = config.baseURL else {
            feedbackMessage = "Enter a valid http(s) server URL."
            isError = true
            return
        }

        isWorking = true
        feedbackMessage = nil
        isError = false
        defer { isWorking = false }

        do {
            let platformId = config.stablePlatformDeviceId()
            let result = try await ApolloAPIClient.shared.registerDevice(
                baseURL: url,
                pairingKey: pairingKey.trimmingCharacters(in: .whitespacesAndNewlines),
                name: deviceName.trimmingCharacters(in: .whitespacesAndNewlines),
                kind: deviceKind,
                platformDeviceId: platformId,
                model: UIDevice.current.model,
                systemVersion: UIDevice.current.systemVersion
            )

            config.deviceId = result.deviceId
            config.deviceName = deviceName
            config.deviceToken = result.deviceToken
            pairingKey = ""
            manualDeviceId = String(result.deviceId)
            feedbackMessage = "Paired as Device #\(result.deviceId)."
            isError = false

            await logStore.syncPendingEvents()
        } catch {
            feedbackMessage = error.localizedDescription
            isError = true
        }
    }

    private func saveManualCredentials() {
        config.baseURLString = baseURL
        guard config.baseURL != nil else {
            feedbackMessage = "Enter a valid http(s) server URL."
            isError = true
            return
        }
        config.deviceId = Int(manualDeviceId.trimmingCharacters(in: .whitespacesAndNewlines))
        config.deviceName = deviceName
        config.deviceToken = manualToken
        manualToken = ""
        feedbackMessage = "Saved server URL and device token."
        isError = false

        Task {
            await logStore.syncPendingEvents()
        }
    }
}

#Preview {
    ContentView()
        .environmentObject(LogStore.shared)
}
