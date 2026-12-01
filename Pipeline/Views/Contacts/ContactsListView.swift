import SwiftUI
import PipelineKit

private typealias DS = DesignSystem

/// Contacts grouped into people on live applications and everyone else. iPhone draws the whole page; Mac draws rows for its list column.
struct ContactsListView: View {
    let rows: [ContactRow]
    @Binding var selectedContact: Contact?
    @Binding var searchText: String
    var onAddContact: () -> Void
    @Environment(\.dismiss) private var dismiss

    private var liveRows: [ContactRow] { rows.filter { ContactsFormat.isLive($0.contact) } }
    private var otherRows: [ContactRow] { rows.filter { !ContactsFormat.isLive($0.contact) } }

    var body: some View {
        #if os(iOS)
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Spacing.lg) {
                header
                InsetField(icon: .search, prompt: "Search name, company or role", text: $searchText)
                    .accessibilityLabel("Search contacts")
                content
            }
            .padding(.horizontal, DS.Spacing.margin)
            .padding(.top, DS.Spacing.sm)
            .padding(.bottom, DS.Spacing.lg)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(DS.Colors.ground.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(item: $selectedContact) { contact in
            ContactDetailView(contact: contact)
        }
        #else
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                content
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
        }
        #endif
    }

    #if os(iOS)
    private var header: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                IconButton(icon: .back, label: "Back") { dismiss() }
                Spacer()
                IconButton(icon: .addContact, label: "Add contact", action: onAddContact)
                    .accessibilityIdentifier("add-contact")
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(ContactsFormat.countLine(total: rows.count, live: liveRows.count))
                    .typography(.caption)
                    .foregroundStyle(DS.Colors.ink3)
                Text("Contacts")
                    .typography(.largeTitle)
                    .foregroundStyle(DS.Colors.ink)
                    .accessibilityAddTraits(.isHeader)
            }
        }
    }
    #endif

    @ViewBuilder
    private var content: some View {
        if rows.isEmpty {
            emptyState
        } else {
            if !liveRows.isEmpty {
                ContactsGroup(title: "On live applications", rows: liveRows, selectedContact: $selectedContact)
            }
            if !otherRows.isEmpty {
                ContactsGroup(title: liveRows.isEmpty ? "Everyone" : "Everyone else", rows: otherRows, selectedContact: $selectedContact)
            }
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            if searchText.isEmpty {
                Text("No contacts yet").typography(.headline).foregroundStyle(DS.Colors.ink)
                Text("Add recruiters, interviewers and referrers to keep conversations attached to your applications.")
                    .typography(.body)
                    .foregroundStyle(DS.Colors.ink2)
                Button("Add contact", action: onAddContact)
                    .buttonStyle(.ink)
                    .controlSize(.small)
                    .padding(.top, 4)
            } else {
                Text("No contacts match \u{201C}\(searchText)\u{201D}").typography(.headline).foregroundStyle(DS.Colors.ink)
                Text("Try a name, company or role.").typography(.body).foregroundStyle(DS.Colors.ink2)
            }
        }
        .padding(DS.dense(DS.Spacing.xs, mac: 12))
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

enum ContactsFormat {
    /// On an application that is still open: not rejected and not archived.
    static func isLive(_ contact: Contact) -> Bool {
        contact.linkedApplications.contains { $0.status != .rejected && $0.status != .archived }
    }

    static func countLine(total: Int, live: Int) -> String {
        let people = total == 1 ? "1 person" : "\(total) people"
        return live == 0 ? people : "\(people) · \(live) on live applications"
    }

    static func roleLine(_ row: ContactRow) -> String {
        let role = [row.relationship, row.title].compactMap { $0?.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
        return [role, row.displayCompanyName.isEmpty ? nil : row.displayCompanyName].compactMap { $0 }.joined(separator: " · ")
    }

    static func applications(_ count: Int) -> String {
        count == 1 ? "1 application" : "\(count) applications"
    }
}

/// Initials on an inset circle.
struct ContactInitials: View {
    let initials: String
    var side: CGFloat = DS.dense(44, mac: 32)

    var body: some View {
        Text(initials)
            .font(.system(size: side * 0.36, weight: .semibold))
            .foregroundStyle(DS.Colors.ink)
            .frame(width: side, height: side)
            .background(DS.Colors.inset, in: Circle())
            .accessibilityHidden(true)
    }
}

private struct ContactsGroup: View {
    let title: String
    let rows: [ContactRow]
    @Binding var selectedContact: Contact?

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            Text(title)
                .typography(.section)
                .foregroundStyle(DS.Colors.ink3)
                .padding(.horizontal, DS.dense(4, mac: 12))
                .padding(.top, DS.dense(0, mac: 8))
                .accessibilityAddTraits(.isHeader)
            #if os(iOS)
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    if index > 0 { Hairline() }
                    Button { selectedContact = row.contact } label: { ContactListRow(row: row, isSelected: false) }
                        .buttonStyle(.plain)
                }
            }
            .appCard(cornerRadius: DS.Radius.card, shadow: true)
            #else
            ForEach(rows) { row in
                Button { selectedContact = row.contact } label: {
                    ContactListRow(row: row, isSelected: selectedContact?.id == row.contact.id)
                }
                .buttonStyle(.plain)
            }
            #endif
        }
    }
}

private struct ContactListRow: View {
    let row: ContactRow
    let isSelected: Bool
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: DS.Spacing.ms) {
            ContactInitials(initials: row.initials)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.fullName).typography(.headline).foregroundStyle(DS.Colors.ink).lineLimit(1)
                let role = ContactsFormat.roleLine(row)
                if !role.isEmpty {
                    Text(role).typography(.footnote).foregroundStyle(DS.Colors.ink2).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if row.linkedCount > 0 {
                Text(ContactsFormat.applications(row.linkedCount)).typography(.footnote).foregroundStyle(DS.Colors.ink2).monospacedDigit()
            }
        }
        .padding(.vertical, DS.dense(14, mac: 0))
        .padding(.horizontal, DS.dense(DS.Spacing.md, mac: DS.Spacing.ms))
        .frame(minHeight: DS.dense(44, mac: 52))
        .background {
            #if os(macOS)
            if isSelected || isHovering {
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(DS.Colors.inset)
            }
            #endif
        }
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}
