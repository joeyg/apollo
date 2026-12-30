//
//  ContentView.swift
//  Apollo
//
//  Created by Joe Gasiorek on 9/15/25.
//

import SwiftUI
import FamilyControls
import UIKit

struct ContentView: View {
    @EnvironmentObject var logStore: LogStore
    @Environment(\.scenePhase) private var scenePhase

    @State private var isRequestingAuth = false
    @State private var authStatus: AuthorizationStatus = AuthorizationCenter.shared.authorizationStatus
    @State private var authMode: ScreenTimeAuthMode = ApolloConfig.shared.authMode
    @State private var monitoringEnabled: Bool = DeviceActivityScheduler.isMonitoringEnabled
    @State private var statusBanner: String? = nil
    @State private var showingSetupSheet = false

    var body: some View {
        NavigationSplitView {
            List {
                Section("Status") {
                    HStack {
                        Label("Screen Time", systemImage: authStatusIcon)
                        Spacer()
                        Text(authStatusText)
                            .foregroundStyle(.secondary)
                    }

                    HStack {
                        Label("Monitoring", systemImage: monitoringEnabled ? "clock.badge.checkmark" : "clock.badge.xmark")
                        Spacer()
                        Text(monitoringEnabled ? "Active (24h repeating)" : "Stopped")
                            .foregroundStyle(monitoringEnabled ? .green : .secondary)
                    }

                    HStack {
                        Label("ApolloWeb Sync", systemImage: ApolloConfig.shared.isConfiguredForSync ? "icloud.and.arrow.up" : "icloud.slash")
                        Spacer()
                        if let deviceId = ApolloConfig.shared.deviceId, ApolloConfig.shared.isConfiguredForSync {
                            Text("Device #\(deviceId)")
                                .foregroundStyle(.green)
                        } else if ApolloConfig.shared.isConfiguredForSync {
                            Text("Connected")
                                .foregroundStyle(.green)
                        } else {
                            Text("Not paired")
                                .foregroundStyle(.orange)
                        }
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
                    Picker("Auth Mode", selection: $authMode) {
                        ForEach(ScreenTimeAuthMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .onChange(of: authMode) { _, newValue in
                        ApolloConfig.shared.authMode = newValue
                    }

                    Button {
                        isRequestingAuth = true
                        statusBanner = nil
                        Task {
                            do {
                                try await ScreenTimeAuthorization.requestAuthorization(for: authMode)
                                statusBanner = "Screen Time authorization updated."
                            } catch {
                                statusBanner = "Authorization failed: \(error.localizedDescription)"
                            }
                            authStatus = ScreenTimeAuthorization.authorizationStatus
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
                            monitoringEnabled = false
                            statusBanner = "Stopped monitoring."
                        } else {
                            do {
                                try DeviceActivityScheduler.startFullDayMonitoring()
                                monitoringEnabled = true
                                statusBanner = "Started repeating 24-hour monitoring."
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
                                        Text("\(item.segmentKey) — \(item.minutesUsed)m")
                                            .font(.subheadline.weight(.medium))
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
                authStatus = ScreenTimeAuthorization.authorizationStatus
                logStore.startAutoRefresh()
            }
            .onChange(of: scenePhase) { _, newPhase in
                switch newPhase {
                case .active:
                    authStatus = ScreenTimeAuthorization.authorizationStatus
                    logStore.startAutoRefresh()
                default:
                    logStore.stopAutoRefresh()
                }
            }
            .refreshable {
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
        } detail: {
            Text("Select an activity event")
                .foregroundStyle(.secondary)
        }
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
}

private struct ServerSetupView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var logStore: LogStore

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
                    TextField("https://your-apollo-web.vercel.app", text: $baseURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }

                Section("Auto-Register & Pair Device") {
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
                            Text("Register Device & Mint Token")
                        }
                    }
                    .disabled(isWorking || baseURL.trimmingCharacters(in: .whitespaces).isEmpty || pairingKey.isEmpty || deviceName.trimmingCharacters(in: .whitespaces).isEmpty)
                }

                Section("Or Enter Existing Device Token") {
                    TextField("Device ID (optional with apl_ token)", text: $manualDeviceId)
                        .keyboardType(.numberPad)
                    SecureField("Device Token (apl_...)", text: $manualToken)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Button("Save Manual Credentials") {
                        saveManualCredentials()
                    }
                    .disabled(baseURL.trimmingCharacters(in: .whitespaces).isEmpty || manualToken.trimmingCharacters(in: .whitespaces).isEmpty)
                }

                if ApolloConfig.shared.isConfiguredForSync {
                    Section {
                        Button("Unpair This Device", role: .destructive) {
                            ApolloConfig.shared.clearPairing()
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
        ApolloConfig.shared.baseURLString = baseURL
        guard let url = ApolloConfig.shared.baseURL else {
            feedbackMessage = "Enter a valid http(s) server URL."
            isError = true
            return
        }

        isWorking = true
        feedbackMessage = nil
        isError = false
        defer { isWorking = false }

        do {
            let platformId = ApolloConfig.shared.stablePlatformDeviceId()
            let result = try await ApolloAPIClient.shared.registerDevice(
                baseURL: url,
                pairingKey: pairingKey.trimmingCharacters(in: .whitespacesAndNewlines),
                name: deviceName.trimmingCharacters(in: .whitespacesAndNewlines),
                kind: deviceKind,
                platformDeviceId: platformId,
                model: UIDevice.current.model,
                systemVersion: UIDevice.current.systemVersion
            )

            ApolloConfig.shared.deviceId = result.deviceId
            ApolloConfig.shared.deviceName = deviceName
            ApolloConfig.shared.deviceToken = result.deviceToken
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
        ApolloConfig.shared.baseURLString = baseURL
        guard ApolloConfig.shared.baseURL != nil else {
            feedbackMessage = "Enter a valid http(s) server URL."
            isError = true
            return
        }
        ApolloConfig.shared.deviceId = Int(manualDeviceId.trimmingCharacters(in: .whitespacesAndNewlines))
        ApolloConfig.shared.deviceName = deviceName
        ApolloConfig.shared.deviceToken = manualToken
        manualToken = ""
        feedbackMessage = "Saved server URL and device token."
        isError = false
    }
}

#Preview {
    ContentView()
        .environmentObject(LogStore.shared)
}
