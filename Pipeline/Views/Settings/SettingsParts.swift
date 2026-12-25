import SwiftUI
import PipelineKit

private typealias DS = DesignSystem

/// The settings panes: the Toolkit list on iPhone, the rail of the Settings window on Mac.
enum SettingsPane: String, CaseIterable, Identifiable, Hashable {
    case aiProvider, searchProfile, notifications, integrations, claude, appearance, privacy, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .aiProvider: "AI providers"
        case .searchProfile: "Search profile"
        case .notifications: "Notifications"
        case .integrations: "Integrations"
        case .claude: "Claude"
        case .appearance: "Appearance"
        case .privacy: "Privacy and sync"
        case .about: "About"
        }
    }

    var icon: AppIcon {
        switch self {
        case .aiProvider: .ai
        case .searchProfile: .goal
        case .notifications: .notifications
        case .integrations: .integrations
        case .claude: .conversation
        case .appearance: .appearance
        case .privacy: .lock
        case .about: .info
        }
    }

    /// iPhone folds About into Privacy and sync.
    static let phonePanes: [SettingsPane] = [.aiProvider, .searchProfile, .integrations, .claude, .notifications, .appearance, .privacy]
    static let macPanes: [SettingsPane] = [.aiProvider, .searchProfile, .notifications, .integrations, .claude, .appearance, .privacy, .about]
}

/// Which pane the Mac Settings window shows; set before opening the window.
@MainActor @Observable
final class SettingsRouter {
    static let shared = SettingsRouter()
    var pane: SettingsPane = .aiProvider
}

private struct SettingsSheetRootKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// The pane is the first screen of a sheet, so its leading button closes the sheet.
    var settingsSheetRoot: Bool {
        get { self[SettingsSheetRootKey.self] }
        set { self[SettingsSheetRootKey.self] = newValue }
    }
}

// MARK: - Page

/// One settings pane: on iPhone a back button, "Settings" and the title over ground; on Mac the title and its line over surface.
struct SettingsPage<Content: View>: View {
    let title: String
    var subtitle: String?
    /// The page this one was opened from, when that isn't Settings itself.
    var parent = "Settings"
    /// Goes back to `parent` where there is no navigation stack to pop.
    var onBack: (() -> Void)?
    var accessory: AnyView?
    @ViewBuilder let content: Content
    @Environment(\.dismiss) private var dismiss
    @Environment(\.settingsSheetRoot) private var isSheetRoot

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.dense(22, mac: 20)) {
                header
                content
            }
            .padding(.horizontal, DS.dense(DS.Spacing.margin, mac: 28))
            .padding(.top, DS.dense(DS.Spacing.sm, mac: 24))
            .padding(.bottom, DS.Spacing.lg)
            .frame(maxWidth: DS.dense(CGFloat.infinity, mac: 760), alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollDismissesKeyboard(.interactively)
        #if os(iOS)
        .background(DS.Colors.ground.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        #else
        .background(DS.Colors.surface)
        #endif
    }

    @ViewBuilder
    private var header: some View {
        #if os(iOS)
        VStack(alignment: .leading, spacing: 18) {
            IconButton(icon: isSheetRoot && parent == "Settings" ? .close : .back, label: isSheetRoot && parent == "Settings" ? "Close" : "Back") { dismiss() }
            VStack(alignment: .leading, spacing: 4) {
                Text(parent).typography(.caption).foregroundStyle(DS.Colors.ink3)
                HStack {
                    Text(title)
                        .typography(.title)
                        .foregroundStyle(DS.Colors.ink)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    accessory
                }
                if let subtitle {
                    Text(subtitle).typography(.footnote).foregroundStyle(DS.Colors.ink2)
                }
            }
        }
        #else
        VStack(alignment: .leading, spacing: DS.Spacing.xs) {
            if let onBack {
                Button(action: onBack) {
                    HStack(spacing: 4) {
                        Icon(.back, size: 11)
                        Text(parent)
                    }
                    .typography(.footnote)
                    .foregroundStyle(DS.Colors.ink2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .interactiveHandCursor()
                .accessibilityLabel("Back to \(parent)")
            }
            HStack(alignment: .firstTextBaseline, spacing: DS.Spacing.sm) {
                Text(title)
                    .typography(.title)
                    .foregroundStyle(DS.Colors.ink)
                    .accessibilityAddTraits(.isHeader)
                if let subtitle {
                    Text(subtitle).typography(.caption).foregroundStyle(DS.Colors.ink2)
                }
                Spacer(minLength: 0)
                accessory
            }
        }
        #endif
    }
}

// MARK: - Sections and rows

/// A heading, a card of rows and an optional footnote.
struct SettingsSection<Content: View, Trailing: View>: View {
    let title: String?
    var footer: String?
    @ViewBuilder let trailing: Trailing
    @ViewBuilder let content: Content

    init(_ title: String?, footer: String? = nil, @ViewBuilder trailing: () -> Trailing, @ViewBuilder content: () -> Content) {
        self.title = title
        self.footer = footer
        self.trailing = trailing()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            if let title {
                HStack {
                    Text(title)
                        .typography(.section)
                        .foregroundStyle(DS.Colors.ink3)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: DS.Spacing.sm)
                    trailing
                }
                .padding(.horizontal, 4)
            }
            VStack(spacing: 0) { content }
                .appCard(cornerRadius: DS.Radius.card, shadow: true)
            if let footer {
                SettingsFootnote(footer)
            }
        }
    }
}

extension SettingsSection where Trailing == EmptyView {
    init(_ title: String?, footer: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title, footer: footer, trailing: { EmptyView() }, content: content)
    }
}

struct SettingsFootnote: View {
    let text: String
    var tone: ApplicationStateLine.Tone = .neutral

    init(_ text: String, tone: ApplicationStateLine.Tone = .neutral) {
        self.text = text
        self.tone = tone
    }

    var body: some View {
        Text(text)
            .typography(.caption)
            .foregroundStyle(tone == .failure ? DS.Colors.destructive : (tone == .warning ? DS.Colors.warning : DS.Colors.ink3))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One row of a settings card: 10 by 16 padding, 54pt tall on iPhone.
struct SettingsRow<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: DS.Spacing.ms) { content }
            .padding(.vertical, DS.dense(10, mac: 8))
            .padding(.horizontal, DS.dense(DS.Spacing.md, mac: 14))
            .frame(maxWidth: .infinity, minHeight: DS.dense(54, mac: 40), alignment: .leading)
    }
}

/// Title with an optional second line, filling the row's leading side.
struct SettingsLabel: View {
    let title: String
    var subtitle: String?
    var dimmed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).typography(.body).foregroundStyle(dimmed ? DS.Colors.ink3 : DS.Colors.ink)
            if let subtitle {
                Text(subtitle).typography(.footnote).foregroundStyle(DS.Colors.ink2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SettingsToggleRow: View {
    let title: String
    var subtitle: String?
    @Binding var isOn: Bool

    var body: some View {
        SettingsRow {
            Toggle(isOn: $isOn) { SettingsLabel(title: title, subtitle: subtitle) }
                .toggleStyle(.inkSwitch)
        }
    }
}

struct SettingsValueRow: View {
    let title: String
    var subtitle: String?
    let value: String

    var body: some View {
        SettingsRow {
            SettingsLabel(title: title, subtitle: subtitle)
            Text(value).typography(.footnote).foregroundStyle(DS.Colors.ink2).multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A row that acts: opens a screen (chevron), a link (arrow) or does something destructive (red).
struct SettingsActionRow: View {
    enum Kind { case push, external, destructive, plain }

    let title: String
    var subtitle: String?
    var value: String?
    var kind: Kind = .push
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            SettingsRow {
                if kind == .destructive {
                    Text(title).typography(.body).fontWeight(.semibold).foregroundStyle(DS.Colors.destructive)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    SettingsLabel(title: title, subtitle: subtitle)
                }
                if let value {
                    Text(value).typography(.footnote).foregroundStyle(DS.Colors.ink2).monospacedDigit()
                }
                switch kind {
                case .push: Icon(.forward, size: 16).foregroundStyle(DS.Colors.ink3)
                case .external: Icon(.openExternal, size: 16).foregroundStyle(DS.Colors.ink3)
                case .destructive, .plain: EmptyView()
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A caption over the control it labels, as in "Preferred base pay, a year".
struct SettingsFieldBlock<Content: View>: View {
    let label: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: DS.dense(10, mac: 8)) {
            Text(label).typography(.caption).foregroundStyle(DS.Colors.ink3)
            content
        }
        .padding(.vertical, DS.dense(14, mac: 10))
        .padding(.horizontal, DS.dense(DS.Spacing.md, mac: 14))
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A done or failed line under a control.
struct SettingsStatusLine: View {
    let text: String
    var failed = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: DS.Spacing.sm) {
            Icon(failed ? .failure : .success, size: 16)
            Text(text).frame(maxWidth: .infinity, alignment: .leading)
        }
        .typography(.footnote)
        .foregroundStyle(failed ? DS.Colors.destructive : DS.Colors.ink2)
    }
}

/// Removable chips with an Add chip that opens an inline field.
struct SettingsTokenField: View {
    @Binding var items: [String]
    var addLabel = "Add"
    var prompt = "Type and press return"
    @State private var isAdding = false
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            WrappingHStack(spacing: DS.Spacing.sm) {
                ForEach(items, id: \.self) { item in
                    Button { items.removeAll { $0 == item } } label: {
                        HStack(spacing: 6) {
                            Text(item)
                            Icon(.close, size: 12)
                        }
                    }
                    .buttonStyle(ChipButtonStyle(isOn: false))
                    .accessibilityLabel("Remove \(item)")
                }
                Button { isAdding = true; focused = true } label: {
                    HStack(spacing: 6) {
                        Icon(.add, size: 12)
                        Text(addLabel)
                    }
                }
                .buttonStyle(AddChipStyle())
            }
            if isAdding {
                TextField("", text: $draft, prompt: Text(prompt).foregroundColor(DS.Colors.ink3))
                    .textFieldStyle(.plain)
                    .typography(.body)
                    .focused($focused)
                    .autocorrectionDisabled()
                    .padding(.horizontal, DS.Spacing.ms)
                    .frame(minHeight: DS.dense(40, mac: 28))
                    .background(DS.Colors.inset, in: RoundedRectangle(cornerRadius: DS.Radius.field, style: .continuous))
                    .onSubmit(commit)
                    .onChange(of: focused) { _, isFocused in if !isFocused { commit(); isAdding = false } }
            }
        }
    }

    private func commit() {
        let parts = draft.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        for part in parts where !items.contains(where: { $0.caseInsensitiveCompare(part) == .orderedSame }) {
            items.append(part)
        }
        draft = ""
    }
}

/// The outlined Add chip.
private struct AddChipStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: DS.dense(13, mac: 12.5), weight: .semibold))
            .foregroundStyle(DS.Colors.ink)
            .padding(.horizontal, DS.dense(13, mac: 10))
            .frame(minHeight: DS.dense(34, mac: 28))
            .overlay(Capsule().strokeBorder(DS.Colors.line2, lineWidth: 1))
            .opacity(configuration.isPressed ? 0.7 : 1)
            #if os(iOS)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
            #endif
    }
}

/// A number in an inset capsule with − and + on each side.
struct SettingsStepper: View {
    @Binding var value: Int
    let range: ClosedRange<Int>
    let label: String

    var body: some View {
        HStack(spacing: 0) {
            stepButton(.remove, "Fewer") { value = max(range.lowerBound, value - 1) }
                .disabled(value <= range.lowerBound)
            Text("\(value)").typography(.headline).monospacedDigit().foregroundStyle(DS.Colors.ink).frame(minWidth: 28)
            stepButton(.add, "More") { value = min(range.upperBound, value + 1) }
                .disabled(value >= range.upperBound)
        }
        .padding(.horizontal, 4)
        .background(DS.Colors.inset, in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue("\(value)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: value = min(range.upperBound, value + 1)
            case .decrement: value = max(range.lowerBound, value - 1)
            @unknown default: break
            }
        }
    }

    private func stepButton(_ icon: AppIcon, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Icon(icon, size: DS.dense(18, mac: 13)).foregroundStyle(DS.Colors.ink)
                .frame(width: DS.dense(44, mac: 26), height: DS.dense(40, mac: 24))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
