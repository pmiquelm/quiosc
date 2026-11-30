import FamilyControls
import SwiftUI
import UserNotifications

struct LimitsView: View {
    @EnvironmentObject private var limits: LimitsController
    @State private var showPicker = false

    var body: some View {
        Form {
            if limits.accessRevoked {
                Section {
                    Label("Screen Time access was turned off in Settings. The shield is not running.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
            }

            accessSection
            appsSection
            budgetSection
            notificationSection
            limitSection
            pauseSection
            honestySection
            debugSection
        }
        .navigationTitle("Limits")
        .familyActivityPicker(isPresented: $showPicker, selection: $limits.selection)
        .onChange(of: showPicker) { _, isShown in
            if !isShown { limits.selectionDidChange() }
        }
        .alert(
            "Limits",
            isPresented: Binding(get: { limits.errorMessage != nil }, set: { if !$0 { limits.errorMessage = nil } }),
            actions: { Button("OK", role: .cancel) {} },
            message: { Text(limits.errorMessage ?? "") }
        )
        .onAppear { limits.reload() }
    }

    // MARK: Sections

    private var accessSection: some View {
        Section("Screen Time access") {
            LabeledContent("Status", value: authorizationText)
            if !limits.isAuthorized {
                Button("Allow Screen Time access") {
                    Task { await limits.requestAuthorization() }
                }
            }
        }
    }

    private var appsSection: some View {
        Section {
            Button(limits.hasSelection ? "Change apps" : "Choose apps") { showPicker = true }
                .disabled(!limits.isAuthorized)
            ForEach(Array(limits.selection.applicationTokens), id: \.self) { token in
                Label(token)
            }
            ForEach(Array(limits.selection.categoryTokens), id: \.self) { token in
                Label(token)
            }
        } header: {
            Text("Apps")
        } footer: {
            Text("Pick Instagram, X, and any others.")
        }
    }

    private var budgetSection: some View {
        Section {
            Picker("Budget", selection: Binding(get: { limits.settings.mode }, set: { limits.setMode($0) })) {
                Text("One shared budget").tag(BudgetMode.shared)
                Text("Per app").tag(BudgetMode.perApp)
            }
            Stepper(
                "\(limits.currentMinutes) minutes a day",
                value: Binding(get: { limits.currentMinutes }, set: { limits.setMinutes($0) }),
                in: MinutePolicy.range,
                step: MinutePolicy.step
            )
        } header: {
            Text("Daily budget")
        } footer: {
            switch limits.settings.mode {
            case .shared:
                Text("The minutes add up across every picked app. When they run out, all of them are shielded.")
            case .perApp:
                Text("Each picked app has its own minutes, and only that app is shielded when its own time runs out. Apps that have not reached their limit stay open.")
            }
        }
    }

    private var notificationSection: some View {
        Section {
            LabeledContent("Notifications", value: notificationText)
            if limits.notificationStatus == .notDetermined {
                Button("Allow notifications") {
                    Task { await limits.requestNotificationPermission() }
                }
            }
            Toggle("Notify at 25%, 50% and 75%", isOn: Binding(
                get: { limits.settings.milestoneNotifications },
                set: { limits.setMilestoneNotifications($0) }
            ))
        } footer: {
            Text("Quiosc tells you when a quarter, half and three quarters of today’s budget are used. When a shield appears, it posts “Today’s papers are ready”. Tap it to open Today. Without notifications, open Quiosc from the Home Screen.")
        }
    }

    private var limitSection: some View {
        Section {
            Toggle("Shield the picked apps", isOn: Binding(
                get: { limits.settings.featureEnabled },
                set: { on in
                    if on { Task { await limits.turnOn() } } else { limits.turnOff() }
                }
            ))
            .disabled(!limits.isAuthorized || !limits.hasSelection)
        } footer: {
            Text("This is Quiosc’s own budget. It cannot see or replace the limits in Settings › Screen Time. Turn those off for the same apps, or set Quiosc a few minutes lower so its shield comes first.")
        }
    }

    private var pauseSection: some View {
        Section {
            Button("Unlock for 15 minutes (2 per day). The shield comes back after.") {
                limits.beginPause()
            }
            .disabled(!limits.canPause)
            LabeledContent("Pauses left today", value: "\(limits.pausesLeftToday)")
            if let until = limits.settings.pauseUntil, until > Date() {
                LabeledContent("Paused until") {
                    Text(until, style: .time)
                }
            }
        } header: {
            Text("Pause")
        } footer: {
            Text("A pause does not reset today’s budget.")
        }
    }

    private var honestySection: some View {
        Section("What this cannot do") {
            Text("Websites are not blocked: instagram.com in Safari still opens.")
            Text("You can turn this off in Settings › Screen Time › Apps with Screen Time Access, or by deleting Quiosc.")
            Text("iOS cannot open Quiosc by itself when the time runs out. Tap the notification or the shield button.")
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }

    private var debugSection: some View {
        Section {
            Button("Force shield now") { limits.debugShield() }
                .disabled(!limits.hasSelection)
            Button("Clear shield", role: .destructive) { limits.debugClear() }
            Text("Stays up until you tap clear, turn the limit off, or the next daily reset if monitoring is running.")
                .font(.footnote)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 4) {
                Text("If a shield gets stuck:").bold()
                Text("1. Turn the limit off above.")
                Text("2. Tap Clear shield.")
                Text("3. Settings › Screen Time › Apps with Screen Time Access: revoke Quiosc.")
            }
            .font(.footnote)

            LabeledContent("Authorization", value: authorizationText)
            LabeledContent("Feature on", value: limits.settings.featureEnabled ? "yes" : "no")
            LabeledContent("Shield latched", value: limits.settings.shieldsLatched ? "yes" : "no")
            LabeledContent("Pauses left", value: "\(limits.pausesLeftToday)")
            LabeledContent("Last handoff") {
                if let at = limits.settings.lastHandoffAt {
                    Text(at, format: .dateTime.hour().minute().second())
                } else {
                    Text("never")
                }
            }

            ForEach(Array(limits.events.enumerated()), id: \.offset) { _, event in
                VStack(alignment: .leading) {
                    Text(event.message).font(.footnote)
                    Text(event.at, format: .dateTime.month().day().hour().minute().second())
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Debug")
        }
    }

    // MARK: Text

    private var authorizationText: String {
        switch limits.authorization {
        case .approved: "Allowed"
        case .approvedWithDataAccess: "Allowed"
        case .denied: "Denied"
        case .notDetermined: "Not asked yet"
        @unknown default: "Unknown"
        }
    }

    private var notificationText: String {
        switch limits.notificationStatus {
        case .authorized, .provisional, .ephemeral: "Allowed"
        case .denied: "Denied"
        case .notDetermined: "Not asked yet"
        @unknown default: "Unknown"
        }
    }
}
