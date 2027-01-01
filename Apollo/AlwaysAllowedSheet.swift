import FamilyControls
import SwiftUI

struct AlwaysAllowedSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = AlwaysAllowedStore.shared

    let onApplied: () -> Void

    @State private var unlocked: Bool = false
    @State private var pinAttempt: String = ""
    @State private var pinError: String? = nil

    @State private var draftSelection: FamilyActivitySelection = AlwaysAllowedStore.shared.selection
    @State private var showingPicker = false
    @State private var newPin: String = ""
    @State private var statusMessage: String? = nil

    var body: some View {
        NavigationStack {
            Group {
                if store.hasParentPin && !unlocked {
                    pinGateView
                } else {
                    editorView
                }
            }
            .navigationTitle("Always-Allowed Apps")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                draftSelection = store.selection
                unlocked = !store.hasParentPin
            }
        }
    }

    private var pinGateView: some View {
        Form {
            Section {
                SecureField("Parent PIN", text: $pinAttempt)
                    .keyboardType(.numberPad)
                Button("Unlock") {
                    if store.verifyParentPin(pinAttempt) {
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
                    Text("Enter your Apollo Parent PIN to edit Always-Allowed apps.")
                }
            }
        }
    }

    private var editorView: some View {
        Form {
            Section {
                HStack {
                    Text("Currently Allowed")
                    Spacer()
                    Text(store.summaryText)
                        .foregroundStyle(.secondary)
                }

                Button {
                    showingPicker = true
                } label: {
                    Label("Choose Always-Allowed Apps", systemImage: "app.badge.checkmark")
                }

                if store.hasExemptions {
                    Button(role: .destructive) {
                        let empty = FamilyActivitySelection()
                        draftSelection = empty
                        applySelection(empty)
                    } label: {
                        Label("Clear Always-Allowed Apps", systemImage: "trash")
                    }
                }
            } header: {
                Text("Exempt From Limits & Lock")
            } footer: {
                Text(
                    "Select individual apps (like Apple Music or Phone) — not entire categories — so they stay accessible when locked and their usage is excluded from daily screen time totals."
                )
            }

            Section {
                SecureField("New PIN (4+ digits)", text: $newPin)
                    .keyboardType(.numberPad)
                Button(store.hasParentPin ? "Update Parent PIN" : "Set Parent PIN") {
                    let trimmed = newPin.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard trimmed.count >= 4 else {
                        statusMessage = "PIN must be at least 4 characters."
                        return
                    }
                    store.setParentPin(trimmed)
                    newPin = ""
                    statusMessage = "Parent PIN saved."
                }
                .disabled(newPin.trimmingCharacters(in: .whitespacesAndNewlines).count < 4)

                if store.hasParentPin {
                    Button("Remove Parent PIN", role: .destructive) {
                        store.clearParentPin()
                        statusMessage = "Parent PIN removed."
                    }
                }
            } header: {
                Text("Optional Parent PIN")
            } footer: {
                Text("Prevents kids from adding games to their Always-Allowed list.")
            }

            if let statusMessage {
                Section {
                    Text(statusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .familyActivityPicker(isPresented: $showingPicker, selection: $draftSelection)
        .onChange(of: showingPicker) { _, isPresented in
            if !isPresented {
                applySelection(draftSelection)
            }
        }
    }

    private func applySelection(_ selection: FamilyActivitySelection) {
        store.saveSelection(selection)
        ShieldController.shared.reapplyShieldIfActive()

        if DeviceActivityScheduler.isMonitoringEnabled {
            do {
                try DeviceActivityScheduler.startFullDayMonitoring(exemptSelection: selection)
                statusMessage = "Saved (\(store.summaryText)) and updated 24h monitoring."
            } catch {
                statusMessage = "Saved (\(store.summaryText)), but failed to restart monitoring: \(error.localizedDescription)"
            }
        } else {
            statusMessage = "Saved (\(store.summaryText))."
        }

        onApplied()
    }
}
