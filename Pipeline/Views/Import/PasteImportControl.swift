import SwiftUI
import PipelineKit

#if os(macOS)
import AppKit
#endif

private typealias DS = DesignSystem

/// Opens the review screen for an import on the clipboard; published only while the window can take it.
struct PasteImportAction {
    let perform: () -> Void
}

private struct PasteImportActionKey: FocusedValueKey {
    typealias Value = PasteImportAction
}

extension FocusedValues {
    var pasteImportAction: PasteImportAction? {
        get { self[PasteImportActionKey.self] }
        set { self[PasteImportActionKey.self] = newValue }
    }
}

#if os(macOS)
/// Edit > Paste Import (⇧⌘V).
struct PasteImportCommand: View {
    @FocusedValue(\.pasteImportAction) private var action

    var body: some View {
        Button("Paste Import") { action?.perform() }
            .keyboardShortcut("v", modifiers: [.command, .shift])
            .disabled(action == nil)
    }
}

enum PasteImport {
    @MainActor
    static func openClipboard() {
        let text = NSPasteboard.general.string(forType: .string) ?? ""
        ImportReviewPresenter.shared.open(.text(text, origin: .paste))
    }
}
#endif

#if os(iOS)
/// The system paste button, which reads the clipboard without asking for permission.
struct PasteImportButton: View {
    var body: some View {
        PasteButton(payloadType: String.self) { strings in
            let text = strings.joined(separator: "\n")
            Task { @MainActor in
                ImportReviewPresenter.shared.open(.text(text, origin: .paste))
            }
        }
        .labelStyle(.titleAndIcon)
        .buttonBorderShape(.capsule)
        .tint(DS.Colors.ink)
        .accessibilityIdentifier("paste-import")
    }
}

/// Add Application's way in for an import an assistant wrote.
struct PasteImportRow: View {
    var body: some View {
        HStack(spacing: DS.Spacing.ms) {
            VStack(alignment: .leading, spacing: 2) {
                Text("From an assistant")
                    .typography(.body)
                    .fontWeight(.semibold)
                    .foregroundStyle(DS.Colors.ink)
                Text("Copied a Pipeline import from Claude, Gemini or ChatGPT? Paste it to review the changes.")
                    .typography(.footnote)
                    .foregroundStyle(DS.Colors.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: DS.Spacing.sm)
            PasteImportButton()
                .controlSize(.small)
        }
        .padding(DS.Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard(cornerRadius: DS.Radius.card)
    }
}
#endif
