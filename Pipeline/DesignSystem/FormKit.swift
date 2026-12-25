import SwiftUI

private typealias DS = DesignSystem

// MARK: - Sheet frame

/// The one thing a sheet is for: its filled button.
struct SheetAction {
    let title: String
    var isEnabled = true
    var isBusy = false
    let run: () -> Void
}

/// A smaller action beside a sheet's title, such as Copy or Refresh.
struct SheetTool: Identifiable {
    let title: String
    let icon: AppIcon
    var isEnabled = true
    let run: () -> Void
    var id: String { title }
}

extension View {
    /// Every sheet's frame. Mac: a title row with a close button, and a footer when there is something to save.
    /// iPhone: a navigation bar, with the button across the bottom.
    func sheetFrame(
        _ title: String,
        detail: String? = nil,
        dismissTitle: String? = nil,
        note: String? = nil,
        tools: [SheetTool] = [],
        action: SheetAction? = nil,
        onDismiss: (() -> Void)? = nil
    ) -> some View {
        modifier(SheetFrame(
            title: title, detail: detail, dismissTitle: dismissTitle ?? (action == nil ? "Done" : "Cancel"),
            note: note, tools: tools, action: action, onDismiss: onDismiss
        ))
    }
}

private struct SheetFrame: ViewModifier {
    let title: String
    let detail: String?
    let dismissTitle: String
    let note: String?
    let tools: [SheetTool]
    let action: SheetAction?
    let onDismiss: (() -> Void)?
    @Environment(\.dismiss) private var dismiss

    private func close() {
        if let onDismiss { onDismiss() } else { dismiss() }
    }

    #if os(macOS)
    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: DS.Spacing.sm) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).typography(.title).foregroundStyle(DS.Colors.ink).lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                    if let detail {
                        Text(detail).typography(.footnote).foregroundStyle(DS.Colors.ink2)
                    }
                }
                Spacer(minLength: DS.Spacing.md)
                ForEach(tools) { tool in
                    Button(action: tool.run) {
                        HStack(spacing: 6) {
                            Icon(tool.icon, size: 14)
                            Text(tool.title)
                        }
                    }
                    .buttonStyle(.quiet)
                    .fixedSize()
                    .disabled(!tool.isEnabled)
                }
                IconButton(icon: .close, label: "Close", flat: true, action: close)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.leading, FormMetrics.margin)
            .padding(.trailing, 16)
            .padding(.top, 18)
            .padding(.bottom, 12)

            content.frame(maxWidth: .infinity, maxHeight: .infinity)

            if let action {
                Hairline()
                HStack(spacing: DS.Spacing.sm) {
                    if let note { noteText(note).multilineTextAlignment(.leading) }
                    Spacer(minLength: DS.Spacing.sm)
                    Button(dismissTitle, action: close).buttonStyle(.ghost)
                    button(for: action).fixedSize()
                }
                .padding(.horizontal, FormMetrics.margin)
                .padding(.vertical, 14)
            }
        }
        .background(DS.Colors.ground)
    }
    #else
    func body(content: Content) -> some View {
        NavigationStack {
            content
                .background(DS.Colors.ground.ignoresSafeArea())
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if let action {
                        VStack(spacing: 10) {
                            if let note { noteText(note).multilineTextAlignment(.center) }
                            button(for: action).controlSize(.large)
                        }
                        .padding(.horizontal, FormMetrics.margin)
                        .padding(.top, DS.Spacing.sm)
                        .padding(.bottom, DS.Spacing.sm)
                        .background(DS.Colors.ground)
                    }
                }
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(dismissTitle, action: close).foregroundStyle(DS.Colors.ink2)
                    }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        ForEach(tools) { tool in
                            Button(action: tool.run) { Label { Text(tool.title) } icon: { tool.icon.image() } }
                                .disabled(!tool.isEnabled)
                        }
                    }
                }
        }
    }
    #endif

    private func noteText(_ note: String) -> some View {
        Text(note).typography(.caption).foregroundStyle(DS.Colors.ink3).fixedSize(horizontal: false, vertical: true)
    }

    private func button(for action: SheetAction) -> some View {
        Button(action: action.run) {
            HStack(spacing: DS.Spacing.sm) {
                if action.isBusy { ProgressView().controlSize(.small).tint(DS.Colors.onInk) }
                Text(action.title)
            }
            .frame(minWidth: DS.dense(nil, mac: 96), maxWidth: DS.dense(.infinity, mac: nil))
        }
        .buttonStyle(.ink)
        .disabled(!action.isEnabled || action.isBusy)
        .keyboardShortcut(.defaultAction)
    }
}

// MARK: - Cards and rows

enum FormMetrics {
    static let margin: CGFloat = DesignSystem.dense(DesignSystem.Spacing.margin, mac: 24)
    static let labelWidth: CGFloat = DesignSystem.dense(104, mac: 120)
    static let rowHeight: CGFloat = DesignSystem.dense(52, mac: 38)
    static let rowInset: CGFloat = DesignSystem.dense(16, mac: 14)
}

/// A sheet's scrolling column of cards.
struct FormPage<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.dense(20, mac: 18)) { content }
                .padding(.horizontal, FormMetrics.margin)
                .padding(.top, DS.dense(DS.Spacing.sm, mac: 4))
                .padding(.bottom, DS.Spacing.lg)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollBounceBehavior(.basedOnSize)
        #if os(iOS)
        .scrollDismissesKeyboard(.interactively)
        #endif
    }
}

/// White rows under a small heading, with an optional line of help below.
struct FormCard<Content: View>: View {
    var title: String?
    var note: String?
    @ViewBuilder let content: Content

    init(_ title: String? = nil, note: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.note = note
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            if let title {
                Text(title).typography(.section).foregroundStyle(DS.Colors.ink2).padding(.horizontal, 4)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(alignment: .leading, spacing: 0) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .appCard(cornerRadius: DS.Radius.card, shadow: true)
                .overlayPreferenceValue(WritingKey.self) { isWriting in
                    RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
                        .strokeBorder(DS.Colors.ink, lineWidth: 1.5)
                        .opacity(isWriting ? 1 : 0)
                        .allowsHitTesting(false)
                }
            if let note {
                Text(note).typography(.caption).foregroundStyle(DS.Colors.ink3)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
            }
        }
    }
}

/// A label with any control at the trailing edge.
struct FormRow<Control: View>: View {
    let label: String
    var detail: String?
    @ViewBuilder let control: Control

    init(_ label: String, detail: String? = nil, @ViewBuilder control: () -> Control) {
        self.label = label
        self.detail = detail
        self.control = control()
    }

    var body: some View {
        HStack(spacing: DS.Spacing.ms) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label).typography(.footnote).foregroundStyle(DS.Colors.ink2)
                if let detail { Text(detail).typography(.caption).foregroundStyle(DS.Colors.ink3) }
            }
            Spacer(minLength: DS.Spacing.sm)
            control
        }
        .formRowFrame()
    }
}

extension View {
    /// One row of a form card.
    func formRowFrame() -> some View {
        padding(.horizontal, FormMetrics.rowInset)
            .padding(.vertical, DS.dense(6, mac: 5))
            .frame(maxWidth: .infinity, minHeight: FormMetrics.rowHeight, alignment: .leading)
    }
}

/// A label on the left and its text field on the right.
struct FormField: View {
    enum Kind { case text, name, email, phone, url, number }

    let label: String
    let prompt: String
    @Binding var text: String
    var kind: Kind = .text
    var identifier: String?

    var body: some View {
        HStack(spacing: DS.Spacing.ms) {
            Text(label)
                .typography(.footnote)
                .foregroundStyle(DS.Colors.ink2)
                .frame(width: FormMetrics.labelWidth, alignment: .leading)
            FormTextInput(label: label, prompt: prompt, text: $text, kind: kind)
                .accessibilityIdentifier(identifier ?? label)
        }
        .formRowFrame()
    }
}

/// The bare field used inside form rows.
struct FormTextInput: View {
    let label: String
    let prompt: String
    @Binding var text: String
    var kind: FormField.Kind = .text

    var body: some View {
        // Verbatim, so an example link isn't styled as a link.
        TextField("", text: $text, prompt: Text(verbatim: prompt).foregroundColor(DS.Colors.ink3))
            .textFieldStyle(.plain)
            .typography(.body)
            .fontWeight(text.isEmpty ? .regular : .semibold)
            .foregroundStyle(DS.Colors.ink)
            .accessibilityLabel(label)
            .autocorrectionDisabled(kind != .text)
            #if os(iOS)
            .keyboardType(keyboard)
            .textInputAutocapitalization(kind == .text ? .sentences : (kind == .name ? .words : .never))
            #endif
    }

    #if os(iOS)
    private var keyboard: UIKeyboardType {
        switch kind {
        case .text, .name: .default
        case .email: .emailAddress
        case .phone: .phonePad
        case .url: .URL
        case .number: .numberPad
        }
    }
    #endif
}

/// Two number fields in one row, "min to max".
struct FormRangeField: View {
    let label: String
    @Binding var low: String
    @Binding var high: String

    var body: some View {
        HStack(spacing: DS.Spacing.ms) {
            Text(label).typography(.footnote).foregroundStyle(DS.Colors.ink2)
                .frame(width: FormMetrics.labelWidth, alignment: .leading)
            FormTextInput(label: "\(label), minimum", prompt: "Min", text: $low, kind: .number)
            Text("to").typography(.footnote).foregroundStyle(DS.Colors.ink3)
            FormTextInput(label: "\(label), maximum", prompt: "Max", text: $high, kind: .number)
        }
        .formRowFrame()
    }
}

/// A label over a growing text area, with an optional small action beside the label.
struct FormTextArea: View {
    var label: String?
    let prompt: String
    @Binding var text: String
    var lines: ClosedRange<Int> = 3...8
    var tool: SheetTool?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if label != nil || tool != nil {
                HStack {
                    if let label { Text(label).typography(.footnote).foregroundStyle(DS.Colors.ink2) }
                    Spacer(minLength: 0)
                    if let tool {
                        Button(action: tool.run) {
                            Icon(tool.icon, size: 14).foregroundStyle(DS.Colors.ink2).frame(width: 28, height: 20).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!tool.isEnabled)
                        .opacity(tool.isEnabled ? 1 : 0.4)
                        .help(tool.title)
                        .accessibilityLabel(tool.title)
                    }
                }
            }
            FormTextEntry(label: label ?? prompt, prompt: prompt, text: $text, lines: lines)
        }
        .padding(.vertical, DS.dense(8, mac: 6))
        .formRowFrame()
    }
}

/// True while a text area inside a card has the cursor; the card then draws an outline.
private struct WritingKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

/// The app's one multi-line input: no box of its own, a hint until something is typed, and it grows with the text.
struct FormTextEntry: View {
    let label: String
    let prompt: String
    @Binding var text: String
    var lines: ClosedRange<Int> = 3...8
    @FocusState private var isFocused: Bool

    var body: some View {
        entry
            .typography(.body)
            .foregroundStyle(DS.Colors.ink)
            .focused($isFocused)
            .accessibilityLabel(label)
            .preference(key: WritingKey.self, value: isFocused)
    }

    #if os(macOS)
    // A vertical TextField ends editing on Return here, so this is an editor sized by its own text.
    private var entry: some View {
        Text(verbatim: text + " ")
            .lineLimit(lines)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .fixedSize(horizontal: false, vertical: true)
            .opacity(0)
            .accessibilityHidden(true)
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text(verbatim: prompt).foregroundStyle(DS.Colors.ink3).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .overlay {
                TextEditor(text: $text)
                    .scrollContentBackground(.hidden)
                    .scrollIndicators(.never)
                    .padding(.horizontal, -5)
            }
    }
    #else
    private var entry: some View {
        TextField("", text: $text, prompt: Text(verbatim: prompt).foregroundColor(DS.Colors.ink3), axis: .vertical)
            .textFieldStyle(.plain)
            .lineLimit(lines)
    }
    #endif
}

/// The same input filling a sheet, for text that is long from the start.
struct FormTextPage: View {
    let label: String
    let prompt: String
    @Binding var text: String
    @FocusState private var isFocused: Bool

    var body: some View {
        TextEditor(text: $text)
            .typography(.body)
            .foregroundStyle(DS.Colors.ink)
            .scrollContentBackground(.hidden)
            .scrollIndicators(.never)
            .focused($isFocused)
            .accessibilityLabel(label)
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text(verbatim: prompt)
                        .typography(.body)
                        .foregroundStyle(DS.Colors.ink3)
                        .padding(.leading, 5)
                        .padding(.top, DS.dense(8, mac: 0))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .padding(DS.Spacing.ms)
            .appCard(cornerRadius: DS.Radius.card, shadow: true)
            .overlay {
                RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
                    .strokeBorder(DS.Colors.ink, lineWidth: 1.5)
                    .opacity(isFocused ? 1 : 0)
                    .allowsHitTesting(false)
            }
    }
}

/// A label with its choice in a chip that opens a menu; extra items go under the choices.
struct FormMenu<Value: Hashable, Extra: View>: View {
    let label: String
    @Binding var selection: Value
    let options: [(value: Value, title: String)]
    @ViewBuilder let extra: Extra

    private var current: String { options.first { $0.value == selection }?.title ?? "Choose" }

    var body: some View {
        FormRow(label) {
            ChipMenu(title: current, accessibilityLabel: "\(label): \(current)") {
                Picker(label, selection: $selection) {
                    ForEach(options.indices, id: \.self) { Text(options[$0].title).tag(options[$0].value) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                extra
            }
        }
    }
}

extension FormMenu where Extra == EmptyView {
    init(label: String, selection: Binding<Value>, options: [(value: Value, title: String)]) {
        self.init(label: label, selection: selection, options: options) { EmptyView() }
    }
}

/// A label with an ink switch.
struct FormToggle: View {
    let label: String
    var detail: String?
    @Binding var isOn: Bool

    var body: some View {
        FormRow(label, detail: detail) {
            Toggle(isOn: $isOn) { EmptyView() }.toggleStyle(.inkSwitch).fixedSize().accessibilityLabel(label)
        }
    }
}
