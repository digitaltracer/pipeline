import SwiftUI
import PipelineKit
#if os(macOS)
import ServiceManagement
#endif

private typealias DS = DesignSystem

/// Search profile: what match scores and Discover measure a job against, where Discover looks, and the pay analytics currency.
struct SearchProfileSettingsView: View {
    @Bindable var viewModel: SettingsViewModel

    var body: some View {
        SettingsPage(title: "Search profile", subtitle: "What match scores and Discover measure a job against.") {
            PayAndPlaceSection(viewModel: viewModel)
            WhatToLookForSection(viewModel: viewModel)
            WhereToLookSection(viewModel: viewModel)
            #if os(macOS)
            SettingsSection("Background checks", footer: DiscoveryBackgroundChecksControl.footnote) {
                DiscoveryBackgroundChecksControl()
            }
            #endif
            SettingsSection("Pay analytics", footer: "Pay analytics convert every figure into this currency using saved exchange rates.") {
                SettingsRow {
                    SettingsLabel(title: "Convert pay to")
                    CurrencyMenu(selection: $viewModel.analyticsBaseCurrency, label: "Convert pay to")
                }
            }
        }
    }
}

private struct CurrencyMenu: View {
    @Binding var selection: Currency
    let label: String

    var body: some View {
        ChipMenu(title: "\(selection.rawValue) \(selection.symbol)", accessibilityLabel: "\(label): \(selection.rawValue)") {
            Picker(label, selection: $selection) {
                ForEach(Currency.allCases) { currency in
                    Text("\(currency.displayName) (\(currency.symbol))").tag(currency)
                }
            }
        }
    }
}

// MARK: - Pay and place

private struct PayAndPlaceSection: View {
    @Bindable var viewModel: SettingsViewModel

    private var locations: Binding<[String]> {
        Binding(
            get: { DiscoverySearchProfile.parseList(viewModel.jobMatchPreferredLocationsText) },
            set: { viewModel.jobMatchPreferredLocationsText = $0.joined(separator: ", ") }
        )
    }

    var body: some View {
        SettingsSection("Pay and place", footer: "Match scores use these for pay and location. Expected pay set on one application overrides this range.") {
            SettingsRow {
                SettingsLabel(title: "Currency")
                CurrencyMenu(selection: $viewModel.jobMatchPreferredCurrency, label: "Currency")
            }
            Hairline()
            SettingsFieldBlock(label: "Preferred base pay, a year") {
                HStack(spacing: 10) {
                    PayField(label: "From", text: $viewModel.jobMatchPreferredSalaryMinText)
                    PayField(label: "To", text: $viewModel.jobMatchPreferredSalaryMaxText)
                }
            }
            Hairline()
            SettingsFieldBlock(label: "Work modes you allow") {
                WrappingHStack(spacing: DS.Spacing.sm) {
                    ForEach(JobMatchWorkMode.allCases) { mode in
                        let isOn = viewModel.isJobMatchWorkModeAllowed(mode)
                        Chip(title: mode.displayName, isOn: isOn) {
                            viewModel.setJobMatchWorkMode(mode, allowed: !isOn)
                        }
                    }
                }
            }
            Hairline()
            SettingsFieldBlock(label: "Preferred locations") {
                SettingsTokenField(items: locations, prompt: "City, region or Remote")
            }
        }
    }
}

private struct PayField: View {
    let label: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: DS.Spacing.sm) {
            Text(label).typography(.footnote).foregroundStyle(DS.Colors.ink3)
            TextField(label, text: $text, prompt: Text(verbatim: "—").foregroundColor(DS.Colors.ink3))
                .labelsHidden()
                .textFieldStyle(.plain)
                .multilineTextAlignment(.trailing)
                .typography(.headline)
                .monospacedDigit()
                .foregroundStyle(DS.Colors.ink)
                #if os(iOS)
                .keyboardType(.numberPad)
                #endif
                .accessibilityLabel("Preferred base pay \(label.lowercased())")
        }
        .padding(.horizontal, DS.Spacing.ms)
        .frame(minHeight: DS.dense(50, mac: 32))
        .background(DS.Colors.inset, in: RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous))
    }
}

// MARK: - What to look for

private struct WhatToLookForSection: View {
    @Bindable var viewModel: SettingsViewModel
    @State private var maxAgeText = ""

    private var profile: DiscoverySearchProfile { viewModel.discoverySearchProfile }

    private func list(_ keyPath: WritableKeyPath<DiscoverySearchProfile, [String]>) -> Binding<[String]> {
        Binding(
            get: { viewModel.discoverySearchProfile[keyPath: keyPath] },
            set: { value in viewModel.updateDiscoverySearchProfile { $0[keyPath: keyPath] = value } }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            SettingsSection("What to look for", footer: "Discover filters and ranks postings with this profile. Locations and work modes come from Pay and place. Work authorisation and sponsorship are only set here.") {
                DiscoveryProfileDraftControl(viewModel: viewModel, onApplied: {})
            } content: {
                SettingsFieldBlock(label: "Target titles") { SettingsTokenField(items: list(\.targetTitles), prompt: "iOS Engineer, Mobile Developer") }
                Hairline()
                SettingsFieldBlock(label: "Excluded title words") { SettingsTokenField(items: list(\.excludedTitleTerms), prompt: "Staff, Contract") }
                Hairline()
                seniorityRow
                Hairline()
                SettingsFieldBlock(label: "Must-have skills") { SettingsTokenField(items: list(\.mustHaveSkills), prompt: "Swift, SwiftUI") }
                Hairline()
                SettingsFieldBlock(label: "Nice-to-have skills") { SettingsTokenField(items: list(\.niceToHaveSkills)) }
                Hairline()
                SettingsFieldBlock(label: "Countries you can work in") { SettingsTokenField(items: list(\.workAuthorizationCountries), prompt: "India") }
                Hairline()
                SettingsFieldBlock(label: "Needs visa sponsorship") {
                    SegmentedControl(selection: sponsorship, options: [(0, "Not set"), (1, "Yes"), (2, "No")])
                }
                Hairline()
                maxAgeRow
            }
            DiscoveryProfileDraftHint(viewModel: viewModel)
        }
        .onAppear { maxAgeText = profile.maxPostingAgeDays.map(String.init) ?? "" }
    }

    private var seniorityRow: some View {
        SettingsRow {
            SettingsLabel(title: "Seniority")
            ChipMenu(title: profile.seniority?.title ?? "Any", accessibilityLabel: "Seniority: \(profile.seniority?.title ?? "Any")") {
                Picker("Seniority", selection: Binding(
                    get: { viewModel.discoverySearchProfile.seniority },
                    set: { value in viewModel.updateDiscoverySearchProfile { $0.seniority = value } }
                )) {
                    Text("Any").tag(SeniorityBand?.none)
                    ForEach(SeniorityBand.allCases) { band in
                        Text(band.title).tag(SeniorityBand?.some(band))
                    }
                }
            }
        }
    }

    private var sponsorship: Binding<Int> {
        Binding(
            get: {
                switch viewModel.discoverySearchProfile.requiresSponsorship {
                case .none: 0
                case .some(true): 1
                case .some(false): 2
                }
            },
            set: { value in
                viewModel.updateDiscoverySearchProfile { $0.requiresSponsorship = value == 0 ? nil : value == 1 }
            }
        )
    }

    private var maxAgeRow: some View {
        SettingsRow {
            SettingsLabel(title: "Maximum posting age", subtitle: "Leave empty for any age")
            HStack(spacing: 6) {
                TextField("Days", text: Binding(
                    get: { maxAgeText },
                    set: { newValue in
                        maxAgeText = newValue.filter(\.isNumber)
                        let days = Int(maxAgeText).flatMap { $0 > 0 ? $0 : nil }
                        viewModel.updateDiscoverySearchProfile { $0.maxPostingAgeDays = days }
                    }
                ), prompt: Text("Any").foregroundColor(DS.Colors.ink3))
                .labelsHidden()
                .textFieldStyle(.plain)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: 44)
                #if os(iOS)
                .keyboardType(.numberPad)
                #endif
                .accessibilityLabel("Maximum posting age in days")
                Text("days").typography(.footnote).foregroundStyle(DS.Colors.ink3)
            }
            .typography(.body)
            .padding(.horizontal, DS.Spacing.ms)
            .frame(minHeight: DS.dense(36, mac: 26))
            .background(DS.Colors.inset, in: RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous))
        }
    }
}

// MARK: - Where to look

private struct WhereToLookSection: View {
    static let feedsNote = "Remote job feeds search by your first target title. Postings link back to Remotive and Remote OK, which provide them; Remotive shows jobs 24 hours after they're posted, and each feed is checked at most every 6 hours. Hacker News reads this month's \u{201C}Who is hiring?\u{201D} thread once a day."

    @Bindable var viewModel: SettingsViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            SettingsSection("Where to look") {
                SettingsToggleRow(title: "Remotive", subtitle: "Remote jobs", isOn: $viewModel.discoveryRemotiveEnabled)
                Hairline()
                SettingsToggleRow(title: "Remote OK", subtitle: "Remote jobs", isOn: $viewModel.discoveryRemoteOKEnabled)
                Hairline()
                SettingsToggleRow(title: "Hacker News", subtitle: "\u{201C}Who is hiring?\u{201D} threads", isOn: $viewModel.discoveryHackerNewsEnabled)
                Hairline()
                AdzunaRows(viewModel: viewModel)
            }
            SettingsFootnote(Self.feedsNote)
            SettingsFootnote("Adzuna searches your first three target titles in your first preferred location. Its key stays in this device's Keychain and does not sync. Free access is for personal use; other uses need Adzuna's permission. Adzuna postings are labelled \u{201C}\(AdzunaSearchSource.attributionText)\u{201D}.")
            Link(destination: AdzunaSearchSource.signUpURL) {
                Text("Get a free key").typography(.caption).underline().foregroundStyle(DS.Colors.ink)
            }
            .padding(.horizontal, 4)
            #if os(iOS)
            SettingsFootnote("Checking for new jobs in the background is set up on the Mac.")
            #endif
        }
    }
}

private struct AdzunaRows: View {
    @Bindable var viewModel: SettingsViewModel
    @State private var appID = ""
    @State private var appKey = ""
    @State private var errorMessage: String?

    var body: some View {
        SettingsToggleRow(title: "Adzuna", subtitle: "Job search with your own free key", isOn: $viewModel.discoveryAdzunaEnabled)
        Hairline()
        SettingsRow {
            SettingsLabel(title: "Adzuna country")
            ChipMenu(title: countryName, accessibilityLabel: "Adzuna country: \(countryName)") {
                Picker("Adzuna country", selection: $viewModel.discoveryAdzunaCountry) {
                    ForEach(AdzunaSearchSource.supportedCountries) { country in
                        Text(country.name).tag(country.code)
                    }
                }
            }
        }
        Hairline()
        if viewModel.hasAdzunaCredentials {
            SettingsValueRow(title: "Adzuna app ID", value: "Saved")
            Hairline()
            SettingsRow {
                SettingsLabel(title: "Adzuna app key", subtitle: "Saved in Keychain")
                Button("Remove key", role: .destructive, action: remove)
                    .buttonStyle(.quiet)
                    .controlSize(.small)
                    .foregroundStyle(DS.Colors.destructive)
            }
        } else {
            SettingsFieldBlock(label: "Adzuna app ID and key") {
                InsetField(prompt: "App ID", text: $appID)
                    .autocorrectionDisabled()
                    .accessibilityLabel("Adzuna app ID")
                HStack(spacing: DS.Spacing.sm) {
                    SecureField("", text: $appKey, prompt: Text("App key").foregroundColor(DS.Colors.ink3))
                        .textFieldStyle(.plain)
                        .typography(.body)
                        .padding(.horizontal, DS.Spacing.ms)
                        .frame(minHeight: DS.dense(44, mac: 32))
                        .background(DS.Colors.inset, in: RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous))
                        .accessibilityLabel("Adzuna app key")
                    Button("Save key", action: save)
                        .buttonStyle(.ink)
                        .controlSize(.small)
                        .disabled(appID.trimmingCharacters(in: .whitespaces).isEmpty || appKey.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                Text("No key saved. Adzuna is skipped until you add one.").typography(.caption).foregroundStyle(DS.Colors.ink3)
            }
        }
        if let errorMessage {
            SettingsStatusLine(text: errorMessage, failed: true)
                .padding(.horizontal, DS.Spacing.md)
                .padding(.bottom, DS.Spacing.ms)
        }
    }

    private var countryName: String {
        AdzunaSearchSource.supportedCountries.first { $0.code == viewModel.discoveryAdzunaCountry }?.name ?? viewModel.discoveryAdzunaCountry
    }

    private func save() {
        do {
            try viewModel.saveAdzunaCredentials(appID: appID, appKey: appKey)
            appID = ""
            appKey = ""
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func remove() {
        do {
            try viewModel.clearAdzunaCredentials()
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

#if os(macOS)
/// Registers the discovery LaunchAgent with SMAppService; the switch shows the real service state, not the stored choice.
struct DiscoveryBackgroundChecksControl: View {
    static let footnote = "While you're logged in, even with Pipeline closed, macOS checks your watched boards, free job feeds and job alerts about every 12 hours. Adzuna and AI company suggestions only run in the app."

    @State private var status: SMAppService.Status = .notRegistered
    @State private var errorMessage: String?

    private var service: SMAppService {
        SMAppService.agent(plistName: DiscoveryBackgroundAgent.plistName)
    }

    private var isOn: Bool {
        status == .enabled || status == .requiresApproval
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsRow {
                Toggle(isOn: Binding(get: { isOn }, set: setEnabled)) {
                    SettingsLabel(title: "Check for new jobs in the background", subtitle: statusText)
                }
                .toggleStyle(.inkSwitch)
                if status == .requiresApproval {
                    Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
                        .buttonStyle(.quiet)
                        .controlSize(.small)
                }
            }
            if status == .requiresApproval || status == .notFound {
                ApplicationStateLine(text: statusText, tone: .warning).padding(.horizontal, 14).padding(.bottom, 10)
            }
            if let errorMessage {
                SettingsStatusLine(text: errorMessage, failed: true).padding(.horizontal, 14).padding(.bottom, 10)
            }
        }
        .onAppear(perform: refreshStatus)
    }

    private var statusText: String {
        switch status {
        case .enabled: "On. Pipeline checks about every 12 hours while you're logged in."
        case .requiresApproval: "Waiting for your approval in System Settings > General > Login Items."
        case .notFound: "macOS can't find the background item in this copy of Pipeline. Move Pipeline to Applications and try again."
        case .notRegistered: "Off."
        @unknown default: "Unknown state."
        }
    }

    private func setEnabled(_ enabled: Bool) {
        do {
            if enabled {
                try service.register()
            } else {
                try service.unregister()
            }
            UserDefaults.standard.set(enabled, forKey: Constants.UserDefaultsKeys.discoveryBackgroundChecksEnabled)
            errorMessage = nil
        } catch {
            errorMessage = Self.message(for: error, enabling: enabled)
        }
        refreshStatus()
    }

    private func refreshStatus() {
        status = service.status
    }

    private static func message(for error: Error, enabling: Bool) -> String {
        let action = enabling ? "turn on" : "turn off"
        if (error as NSError).code == kSMErrorInvalidSignature {
            return "Couldn't \(action) background checks: macOS only runs background items from a signed copy of Pipeline."
        }
        return "Couldn't \(action) background checks: \(error.localizedDescription)"
    }
}
#endif
