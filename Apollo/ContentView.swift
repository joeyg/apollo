//
//  ContentView.swift
//  Apollo
//
//  Created by Joe Gasiorek on 9/15/25.
//

import Foundation
import SwiftUI
import FamilyControls
import UIKit

struct ContentView: View {
    @EnvironmentObject var logStore: LogStore
    @ObservedObject private var config = ApolloConfig.shared
    @ObservedObject private var alwaysAllowed = AlwaysAllowedStore.shared
    @Environment(\.scenePhase) private var scenePhase

    @State private var isRequestingAuth = false
    @State private var authStatus: AuthorizationStatus = AuthorizationCenter.shared.authorizationStatus
    @State private var activeScheduleCount: Int = DeviceActivityScheduler.activeActivityCount
    @State private var monitoringEnabled: Bool = DeviceActivityScheduler.isMonitoringEnabled
    @State private var statusBanner: String? = nil
    @State private var showingSetupSheet = false
    @State private var showingAlwaysAllowedSheet = false

    var body: some View {
        NavigationSplitView {
            List {
                Section("Status") {
                    HStack {
                        Label("Screen Time", systemImage: authStatusIcon)
                        Spacer()
                        Text(authStatusText)
                            .foregroundStyle(authStatus == .approved ? .green : .secondary)
                    }

                    HStack {
                        Label("Monitoring", systemImage: monitoringEnabled ? "clock.badge.checkmark" : "clock.badge.xmark")
                        Spacer()
                        Text(monitoringEnabled ? "Active (\(activeScheduleCount) windows)" : "Stopped")
                            .foregroundStyle(monitoringEnabled ? .green : .secondary)
                    }

                    HStack {
                        Label("ApolloWeb Sync", systemImage: config.isConfiguredForSync ? "icloud.and.arrow.up" : "icloud.slash")
                        Spacer()
                        if let deviceId = config.deviceId, config.isConfiguredForSync {
                            Text("Device #\(deviceId)")
                                .foregroundStyle(.green)
                        } else if config.isConfiguredForSync {
                            Text("Connected")
                                .foregroundStyle(.green)
                        } else {
                            Text("Not paired")
                                .foregroundStyle(.orange)
                        }
                    }

                    HStack {
                        Label("Recorded Today", systemImage: "hourglass")
                        Spacer()
                        Text(Self.formatDuration(logStore.todayMinutes))
                            .foregroundStyle(.secondary)
                    }

                    if logStore.todayExemptMinutes > 0 {
                        HStack {
                            Label("Exempt Today", systemImage: "music.note")
                            Spacer()
                            Text(Self.formatDuration(logStore.todayExemptMinutes))
                                .foregroundStyle(.secondary)
                        }
                    }

                    HStack {
                        Label("Always Allowed", systemImage: "app.badge.checkmark")
                        Spacer()
                        Text(alwaysAllowed.summaryText)
                            .foregroundStyle(.secondary)
                    }

                    HStack {
                        Label("Device Lock", systemImage: logStore.isDeviceLocked ? "lock.fill" : "lock.open")
                        Spacer()
                        Text(logStore.isDeviceLocked ? (logStore.currentPolicy?.message ?? "Locked") : "Unlocked")
                            .foregroundStyle(logStore.isDeviceLocked ? .red : .green)
                    }

                    HStack {
                        Label("Queued Events", systemImage: "tray.full")
                        Spacer()
                        if logStore.isSyncing {
                            ProgressView()
                        } else {
                            Text("\(logStore.pendingCount)")
                                .foregroundStyle(logStore.pendingCount > 0 ? .orange : .secondary)
                        }
                    }

                    if let lastSync = logStore.lastSyncDate {
                        HStack {
                            Label("Last Sync", systemImage: "arrow.triangle.2.circlepath")
                            Spacer()
                            Text(lastSync, format: Date.FormatStyle(date: .abbreviated, time: .shortened))
                                .foregroundStyle(.secondary)
                        }
                    }

                    if let syncError = logStore.lastSyncError {
                        Text(syncError)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }

                    if let banner = statusBanner {
                        Text(banner)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Controls") {
                    Picker("Auth Mode", selection: $config.authMode) {
                        ForEach(ScreenTimeAuthMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }

                    Button {
                        isRequestingAuth = true
                        statusBanner = nil
                        Task {
                            do {
                                try await ScreenTimeAuthorization.requestAuthorization(for: config.authMode)
                                statusBanner = "Screen Time authorization approved."
                            } catch {
                                statusBanner = "Authorization failed: \(error.localizedDescription)"
                            }
                            refreshSystemState()
                            isRequestingAuth = false
                        }
                    } label: {
                        if isRequestingAuth {
                            ProgressView()
                        } else {
                            Label("Request Screen Time Authorization", systemImage: "hand.raised")
                        }
                    }

                    Button {
                        if monitoringEnabled {
                            DeviceActivityScheduler.stopFullDayMonitoring()
                            refreshSystemState()
                            statusBanner = "Stopped monitoring."
                        } else {
                            do {
                                try DeviceActivityScheduler.startFullDayMonitoring(
                                    exemptSelection: alwaysAllowed.selection
                                )
                                refreshSystemState()
                                statusBanner = "Started repeating 24-hour monitoring (12 two-hour windows)."
                            } catch {
                                statusBanner = "Failed to start monitoring: \(error.localizedDescription)"
                            }
                        }
                    } label: {
                        Label(
                            monitoringEnabled ? "Stop Monitoring" : "Start 24h Monitoring",
                            systemImage: monitoringEnabled ? "stop.circle" : "play.circle"
                        )
                    }

                    Button {
                        showingAlwaysAllowedSheet = true
                    } label: {
                        Label("Always-Allowed Apps", systemImage: "app.badge.checkmark")
                    }

                    Button {
                        Task {
                            let ok = await logStore.syncPendingEvents()
                            statusBanner = ok ? "Sync complete." : (logStore.lastSyncError ?? "Sync failed.")
                        }
                    } label: {
                        Label("Sync Now", systemImage: "arrow.up.circle")
                    }
                    .disabled(logStore.isSyncing)
                }

                Section("Recent Activity (\(logStore.items.count))") {
                    if logStore.items.isEmpty {
                        Text("No activity thresholds recorded yet.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(logStore.items) { item in
                            NavigationLink {
                                VStack(alignment: .leading, spacing: 10) {
                                    Text("Event: \(item.event)")
                                        .font(.headline)
                                    Text("Segment: \(item.segmentKey)")
                                        .font(.subheadline)
                                    Text("Day: \(item.day)")
                                        .font(.subheadline)
                                    Text("Minutes Used (window): \(item.minutesUsed)")
                                        .font(.subheadline)
                                    Text("Synced: \(item.synced ? "Yes" : "Pending")")
                                        .font(.subheadline)
                                        .foregroundStyle(item.synced ? .green : .orange)
                                    Text(item.timestamp, format: Date.FormatStyle(date: .numeric, time: .standard))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                }
                                .padding()
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text("\(item.segmentKey) — \(item.minutesUsed)m")
                                                .font(.subheadline.weight(.medium))
                                            if item.isExemptEvent {
                                                Text("Exempt")
                                                    .font(.caption2.weight(.semibold))
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 2)
                                                    .background(Color.green.opacity(0.15))
                                                    .foregroundStyle(.green)
                                                    .clipShape(Capsule())
                                            }
                                        }
                                        Text(item.timestamp, format: Date.FormatStyle(date: .abbreviated, time: .standard))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: item.synced ? "checkmark.circle.fill" : "clock.fill")
                                        .foregroundStyle(item.synced ? .green : .orange)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Apollo")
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
            .refreshable {
                refreshSystemState()
                logStore.load()
                await logStore.syncPendingEvents()
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showingSetupSheet = true
                    } label: {
                        Label("Server Setup", systemImage: "gear")
                    }
                }
                ToolbarItem(placement: .destructiveAction) {
                    Button(role: .destructive) {
                        logStore.clearHistory()
                    } label: {
                        Label("Clear History", systemImage: "trash")
                    }
                }
            }
            .sheet(isPresented: $showingSetupSheet) {
                ServerSetupView()
                    .environmentObject(logStore)
            }
            .sheet(isPresented: $showingAlwaysAllowedSheet) {
                AlwaysAllowedSheet {
                    refreshSystemState()
                }
            }
        } detail: {
            Text("Select an activity event")
                .foregroundStyle(.secondary)
        }
    }

    private func refreshSystemState() {
        authStatus = ScreenTimeAuthorization.authorizationStatus
        activeScheduleCount = DeviceActivityScheduler.activeActivityCount
        monitoringEnabled = DeviceActivityScheduler.isMonitoringEnabled
    }

    private var authStatusIcon: String {
        switch authStatus {
        case .approved: return "checkmark.seal.fill"
        case .denied: return "xmark.seal.fill"
        default: return "hand.raised"
        }
    }

    private var authStatusText: String {
        switch authStatus {
        case .approved: return "Approved"
        case .denied: return "Denied"
        case .notDetermined: return "Not Requested"
        @unknown default: return "Unknown"
        }
    }

    private static func formatDuration(_ minutes: Int) -> String {
        let safe = max(0, minutes)
        let h = safe / 60
        let m = safe % 60
        if h == 0 { return "\(m)m" }
        if m == 0 { return "\(h)h" }
        return "\(h)h \(m)m"
    }
}

private struct ServerSetupView: View {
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
                    Text("Add this iPad in screentime.dad → Profiles & Devices → Add Device & Mint Token, then paste the apl_... token here.")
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
