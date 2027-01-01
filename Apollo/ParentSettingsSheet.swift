import FamilyControls
import SwiftUI
import UIKit

/// Parent-PIN-protected settings sheet consolidating all administrative controls
/// (Monitoring, Screen Time authorization, Always-Allowed apps, Server Pairing, PIN, and Debug Log).
struct ParentSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var logStore: LogStore
    @ObservedObject private var config = ApolloConfig.shared
    @ObservedObject private var alwaysAllowed = AlwaysAllowedStore.shared

    let onStateChanged: () -> Void

    @State private var unlocked: Bool = false
    @State private var pinAttempt: String = ""
    @State private var pinError: String? = nil

    @State private var authStatus: AuthorizationStatus = ScreenTimeAuthorization.authorizationStatus
    @State private var monitoringEnabled: Bool = DeviceActivityScheduler.isMonitoringEnabled
    @State private var activeScheduleCount: Int = DeviceActivityScheduler.activeActivityCount
    @State private var isRequestingAuth = false
    @State private var statusBanner: String? = nil

    @State private var draftSelection: FamilyActivitySelection = AlwaysAllowedStore.shared.selection
    @State private var showingAppPicker = false

    @State private var newPin: String = ""
    @State private var showingServerSetup = false

    var body: some View {
        NavigationStack {
            Group {
                if alwaysAllowed.hasParentPin && !unlocked {
                    pinGateView
                } else {
                    settingsListView
                }
            }
            .navigationTitle("Parent Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                refreshLocalState()
                draftSelection = alwaysAllowed.selection
                unlocked = !alwaysAllowed.hasParentPin
            }
            .sheet(isPresented: $showingServerSetup) {
                ServerSetupView()
                    .environmentObject(logStore)
            }
        }
    }

    private var pinGateView: some View {
        Form {
            Section {
                SecureField("Parent PIN", text: $pinAttempt)
                    .keyboardType(.numberPad)
                Button("Unlock Parent Settings") {
                    if alwaysAllowed.verifyParentPin(pinAttempt) {
                        unlocked = true
                        pinAttempt = ""
                        pinError = nil
                    } else {
                        pinError = "Incorrect PIN."
                    }
                }
                .disabled(pinAttempt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } header: {
                Text("Parent PIN Required")
            } footer: {
                if let pinError {
                    Text(pinError).foregroundStyle(.red)
                } else {
                    Text("Enter your Apollo Parent PIN to change monitoring, server pairing, or Always-Allowed apps.")
                }
            }
        }
    }

    private var settingsListView: some View {
        Form {
            if let statusBanner {
                Section {
                    Text(statusBanner)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            // Monitoring & Screen Time Auth
            Section("Monitoring & Permissions") {
                HStack {
                    Label("Screen Time", systemImage: authStatus == .approved ? "checkmark.seal.fill" : "hand.raised")
                    Spacer()
                    Text(authStatusText)
                        .foregroundStyle(authStatus == .approved ? .green : .orange)
                }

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
                        refreshLocalState()
                        onStateChanged()
                        isRequestingAuth = false
                    }
                } label: {
                    if isRequestingAuth {
                        ProgressView()
                    } else {
                        Label("Request Screen Time Authorization", systemImage: "hand.raised")
                    }
                }

                HStack {
                    Label("24h Monitoring", systemImage: monitoringEnabled ? "clock.badge.checkmark" : "clock.badge.xmark")
                    Spacer()
                    Text(monitoringEnabled ? "Active (\(activeScheduleCount) windows)" : "Stopped")
                        .foregroundStyle(monitoringEnabled ? .green : .orange)
                }

                Button(role: monitoringEnabled ? .destructive : nil) {
                    if monitoringEnabled {
                        DeviceActivityScheduler.stopFullDayMonitoring()
                        statusBanner = "Stopped monitoring."
                    } else {
                        do {
                            try DeviceActivityScheduler.startFullDayMonitoring(
                                exemptSelection: alwaysAllowed.selection
                            )
                            statusBanner = "Started 24-hour monitoring (12 two-hour windows)."
                        } catch {
                            statusBanner = "Failed to start monitoring: \(error.localizedDescription)"
                        }
                    }
                    refreshLocalState()
                    onStateChanged()
                } label: {
                    Label(
                        monitoringEnabled ? "Stop Monitoring" : "Start 24h Monitoring",
                        systemImage: monitoringEnabled ? "stop.circle" : "play.circle"
                    )
                }
            }

            // Always-Allowed Apps
            Section {
                HStack {
                    Label("Always Allowed", systemImage: "app.badge.checkmark")
                    Spacer()
                    Text(alwaysAllowed.summaryText)
                        .foregroundStyle(.secondary)
                }

                Button {
                    showingAppPicker = true
                } label: {
                    Label("Choose Always-Allowed Apps", systemImage: "music.note.list")
                }

                if alwaysAllowed.hasExemptions {
                    Button(role: .destructive) {
                        let empty = FamilyActivitySelection()
                        draftSelection = empty
                        applyAlwaysAllowed(empty)
                    } label: {
                        Label("Clear Always-Allowed Apps", systemImage: "trash")
                    }
                }
            } header: {
                Text("Always-Allowed Apps")
            } footer: {
                Text("Select individual apps (like Apple Music) so they stay accessible when locked and don't count toward daily screen time.")
            }

            // Server Pairing
            Section("ApolloWeb Connection") {
                HStack {
                    Label("Status", systemImage: config.isConfiguredForSync ? "icloud.and.arrow.up" : "icloud.slash")
                    Spacer()
                    if let deviceId = config.deviceId, config.isConfiguredForSync {
                        Text("Connected (#\(deviceId))")
                            .foregroundStyle(.green)
                    } else if config.isConfiguredForSync {
                        Text("Connected")
                            .foregroundStyle(.green)
                    } else {
                        Text("Not Paired")
                            .foregroundStyle(.orange)
                    }
                }

                Button {
                    showingServerSetup = true
                } label: {
                    Label("Server & Token Setup", systemImage: "key")
                }
            }

            // Parent PIN
            Section {
                SecureField("New PIN (4+ digits)", text: $newPin)
                    .keyboardType(.numberPad)
                Button(alwaysAllowed.hasParentPin ? "Update Parent PIN" : "Set Parent PIN") {
                    let trimmed = newPin.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard trimmed.count >= 4 else {
                        statusBanner = "PIN must be at least 4 characters."
                        return
                    }
                    alwaysAllowed.setParentPin(trimmed)
                    newPin = ""
                    statusBanner = "Parent PIN saved."
                }
                .disabled(newPin.trimmingCharacters(in: .whitespacesAndNewlines).count < 4)

                if alwaysAllowed.hasParentPin {
                    Button("Remove Parent PIN", role: .destructive) {
                        alwaysAllowed.clearParentPin()
                        statusBanner = "Parent PIN removed."
                    }
                }
            } header: {
                Text("Parent PIN")
            } footer: {
                Text("Protects Parent Settings so kids cannot turn off monitoring, edit Always-Allowed apps, or unpair this iPad.")
            }

            // Diagnostics
            Section("Diagnostics") {
                NavigationLink {
                    RawEventLogView()
                        .environmentObject(logStore)
                } label: {
                    HStack {
                        Label("Raw Threshold Log", systemImage: "list.bullet.rectangle")
                        Spacer()
                        Text("\(logStore.items.count)")
                            .foregroundStyle(.secondary)
                    }
                }

                Button(role: .destructive) {
                    logStore.clearHistory()
                    statusBanner = "Cleared local history cache."
                } label: {
                    Label("Clear Local History", systemImage: "trash")
                }
            }
        }
        .familyActivityPicker(isPresented: $showingAppPicker, selection: $draftSelection)
        .onChange(of: showingAppPicker) { _, isPresented in
            if !isPresented {
                applyAlwaysAllowed(draftSelection)
            }
        }
    }

    private func applyAlwaysAllowed(_ selection: FamilyActivitySelection) {
        alwaysAllowed.saveSelection(selection)
        ShieldController.shared.reapplyShieldIfActive()

        if DeviceActivityScheduler.isMonitoringEnabled {
            do {
                try DeviceActivityScheduler.startFullDayMonitoring(exemptSelection: selection)
                statusBanner = "Saved (\(alwaysAllowed.summaryText)) and updated 24h monitoring."
            } catch {
                statusBanner = "Saved (\(alwaysAllowed.summaryText)), but failed to restart monitoring: \(error.localizedDescription)"
            }
        } else {
            statusBanner = "Saved (\(alwaysAllowed.summaryText))."
        }

        refreshLocalState()
        onStateChanged()
    }

    private func refreshLocalState() {
        authStatus = ScreenTimeAuthorization.authorizationStatus
        activeScheduleCount = DeviceActivityScheduler.activeActivityCount
        monitoringEnabled = DeviceActivityScheduler.isMonitoringEnabled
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

private struct RawEventLogView: View {
    @EnvironmentObject var logStore: LogStore

    var body: some View {
        List {
            if logStore.items.isEmpty {
                Text("No threshold events recorded yet.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(logStore.items) { item in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text("\(UsageWindowFormatter.parseSegmentLabel(item.segmentKey).label) · \(item.minutesUsed)m")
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
                            Text("\(item.day) · \(item.event) · \(item.timestamp.formatted(date: .omitted, time: .standard))")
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
        .navigationTitle("Raw Threshold Log")
    }
}
