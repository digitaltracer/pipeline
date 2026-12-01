import SwiftUI
import SwiftData
import UserNotifications
import PipelineKit

private typealias DS = DesignSystem

/// Notifications: permission, reminder timing, the weekly digest and the morning apply-queue reminder.
struct NotificationSettingsView: View {
    @Bindable var viewModel: SettingsViewModel
    @Query private var applications: [JobApplication]
    @State private var permissionStatus: UNAuthorizationStatus = .notDetermined
    @State private var showPermissionDeniedAlert = false

    var body: some View {
        SettingsPage(title: "Notifications", subtitle: DS.dense(String?.none, mac: "Reminders, the weekly digest and the apply queue")) {
            permissionSection
            if viewModel.notificationsEnabled {
                RemindersSection(viewModel: viewModel)
                DigestSection(viewModel: viewModel)
                ApplyQueueSection(viewModel: viewModel)
            }
        }
        .task { await refreshPermissionStatusAndSyncIfNeeded() }
        .onChange(of: viewModel.notificationsEnabled) { _, isEnabled in
            Task { await handleNotificationsEnabledChange(isEnabled) }
        }
        .onChange(of: viewModel.reminderTiming) { _, timing in
            guard viewModel.notificationsEnabled else { return }
            Task { await syncNotificationPreferences(reminderTiming: timing) }
        }
        .onChange(of: viewModel.weeklyDigestNotificationsEnabled) { _, _ in Task { await syncWeeklyDigestReminder() } }
        .onChange(of: viewModel.weeklyDigestWeekday) { _, _ in Task { await syncWeeklyDigestReminder() } }
        .onChange(of: viewModel.weeklyDigestHour) { _, _ in Task { await syncWeeklyDigestReminder() } }
        .onChange(of: viewModel.weeklyDigestMinute) { _, _ in Task { await syncWeeklyDigestReminder() } }
        .alert("Notifications are off", isPresented: $showPermissionDeniedAlert) {
            Button("Open System Settings") {
                Task { @MainActor in NotificationService.shared.openNotificationSettings() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Allow notifications for Pipeline in system settings to receive follow-up and task reminders.")
        }
    }

    private var permissionSection: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            VStack(spacing: 0) {
                SettingsToggleRow(title: "Allow notifications", subtitle: permissionText, isOn: $viewModel.notificationsEnabled)
                if permissionStatus == .denied {
                    Hairline()
                    SettingsActionRow(title: "Open System Settings", kind: .external) {
                        Task { await permissionAction() }
                    }
                }
            }
            .appCard(cornerRadius: DS.Radius.card, shadow: true)
            SettingsFootnote("Reminders for the follow-up dates and task due dates you set on applications.")
        }
    }

    private var permissionText: String {
        let place = DS.dense("iOS settings", mac: "System Settings")
        switch permissionStatus {
        case .authorized, .provisional, .ephemeral: return "Allowed in \(place)"
        case .denied: return "Turned off in \(place)"
        case .notDetermined: return "Not asked yet"
        @unknown default: return "Permission unknown"
        }
    }

    @MainActor
    private func permissionAction() async {
        if permissionStatus == .denied {
            NotificationService.shared.openNotificationSettings()
            return
        }
        let updatedStatus = await NotificationService.shared.authorizationStatusAfterPromptIfNeeded()
        permissionStatus = updatedStatus
        if NotificationService.shared.isPermissionGranted(updatedStatus) {
            await syncNotificationPreferences(reminderTiming: viewModel.reminderTiming)
        } else {
            showPermissionDeniedAlert = true
        }
    }

    @MainActor
    private func refreshPermissionStatusAndSyncIfNeeded() async {
        permissionStatus = await NotificationService.shared.checkPermissionStatus()
        guard viewModel.notificationsEnabled else { return }
        await syncNotificationPreferences(reminderTiming: viewModel.reminderTiming)
    }

    @MainActor
    private func handleNotificationsEnabledChange(_ isEnabled: Bool) async {
        if isEnabled {
            let updatedStatus = await NotificationService.shared.authorizationStatusAfterPromptIfNeeded()
            permissionStatus = updatedStatus
            guard NotificationService.shared.isPermissionGranted(updatedStatus) else {
                viewModel.notificationsEnabled = false
                NotificationService.shared.removeAllNotifications()
                showPermissionDeniedAlert = true
                return
            }
            await syncNotificationPreferences(reminderTiming: viewModel.reminderTiming)
        } else {
            NotificationService.shared.removeAllNotifications()
            permissionStatus = await NotificationService.shared.checkPermissionStatus()
        }
    }

    @MainActor
    private func syncNotificationPreferences(reminderTiming: ReminderTiming) async {
        await NotificationService.shared.syncReminderState(for: applications, notificationsEnabled: true, timing: reminderTiming)
        await syncWeeklyDigestReminder()
    }

    @MainActor
    private func syncWeeklyDigestReminder() async {
        await NotificationService.shared.syncWeeklyDigestReminder(
            schedule: viewModel.weeklyDigestSchedule,
            notificationsEnabled: viewModel.notificationsEnabled,
            digestNotificationsEnabled: viewModel.weeklyDigestNotificationsEnabled
        )
    }
}

private struct RemindersSection: View {
    @Bindable var viewModel: SettingsViewModel

    var body: some View {
        SettingsSection("Reminders", footer: "Morning-of reminders arrive at \(SettingsTime.text(hour: 9, minute: 0)) on the due date.") {
            VStack(alignment: .leading, spacing: DS.Spacing.ms) {
                SegmentedControl(selection: $viewModel.reminderTiming, options: [
                    (ReminderTiming.dayBefore, "Day before"),
                    (ReminderTiming.morningOf, "Morning of"),
                    (ReminderTiming.both, "Both")
                ])
                Text(preview).typography(.footnote).foregroundStyle(DS.Colors.ink2).fixedSize(horizontal: false, vertical: true)
            }
            .padding(DS.dense(DS.Spacing.md, mac: 14))
        }
    }

    private var preview: String {
        switch viewModel.reminderTiming {
        case .dayBefore: "You get a reminder one day before each follow-up date and task deadline."
        case .morningOf: "You get a reminder on the morning each follow-up date or task is due."
        case .both: "You get a reminder the day before, and again on the morning it is due."
        }
    }
}

private struct DigestSection: View {
    @Bindable var viewModel: SettingsViewModel

    var body: some View {
        SettingsSection("Weekly digest") {
            SettingsToggleRow(title: "Send a weekly digest", isOn: $viewModel.weeklyDigestNotificationsEnabled)
            if viewModel.weeklyDigestNotificationsEnabled {
                Hairline()
                SettingsRow {
                    SettingsLabel(title: "Day")
                    ChipMenu(title: weekdayName(viewModel.weeklyDigestWeekday), accessibilityLabel: "Day: \(weekdayName(viewModel.weeklyDigestWeekday))") {
                        Picker("Day", selection: $viewModel.weeklyDigestWeekday) {
                            ForEach(1...7, id: \.self) { day in Text(weekdayName(day)).tag(day) }
                        }
                    }
                }
                Hairline()
                SettingsRow {
                    SettingsLabel(title: "Time")
                    SettingsTimePicker(label: "Digest time", hour: $viewModel.weeklyDigestHour, minute: $viewModel.weeklyDigestMinute)
                }
            }
        }
    }

    private func weekdayName(_ weekday: Int) -> String {
        let symbols = Calendar.current.weekdaySymbols
        return symbols.indices.contains(weekday - 1) ? symbols[weekday - 1] : symbols[0]
    }
}

private struct ApplyQueueSection: View {
    @Bindable var viewModel: SettingsViewModel

    var body: some View {
        SettingsSection("Apply queue") {
            SettingsRow {
                SettingsLabel(title: "Daily target", subtitle: "Recommended: 3 to 5 jobs a day")
                SettingsStepper(value: $viewModel.applyQueueDailyTarget, range: 1...12, label: "Daily target")
            }
            Hairline()
            SettingsRow {
                SettingsLabel(title: "Morning reminder")
                SettingsTimePicker(label: "Morning reminder", hour: $viewModel.applyQueueNotificationHour, minute: $viewModel.applyQueueNotificationMinute)
            }
        }
    }
}

enum SettingsTime {
    static func date(hour: Int, minute: Int) -> Date {
        Calendar.current.date(from: DateComponents(hour: hour, minute: minute)) ?? Date()
    }

    static func text(hour: Int, minute: Int) -> String {
        date(hour: hour, minute: minute).formatted(date: .omitted, time: .shortened)
    }
}

/// A compact time picker bound to an hour and minute pair.
struct SettingsTimePicker: View {
    let label: String
    @Binding var hour: Int
    @Binding var minute: Int

    var body: some View {
        DatePicker(label, selection: Binding(
            get: { SettingsTime.date(hour: hour, minute: minute) },
            set: { newValue in
                hour = Calendar.current.component(.hour, from: newValue)
                minute = Calendar.current.component(.minute, from: newValue)
            }
        ), displayedComponents: .hourAndMinute)
        .labelsHidden()
        #if os(macOS)
        .datePickerStyle(.field)
        #endif
        .tint(DS.Colors.ink)
    }
}
