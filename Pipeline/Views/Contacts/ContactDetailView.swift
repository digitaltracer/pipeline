import SwiftUI
import SwiftData
import PipelineKit

private typealias DS = DesignSystem

/// One person: who they are, how to reach them, the applications they're on and the activity with them.
struct ContactDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Bindable var contact: Contact
    var onClose: (() -> Void)? = nil
    var onSelectApplication: ((JobApplication) -> Void)? = nil

    @State private var showingEditor = false
    @State private var showingDeleteAlert = false
    @State private var actionErrorMessage: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.dense(24, mac: 20)) {
                topBar
                ContactIdentity(contact: contact)
                ContactQuickActions(contact: contact)
                ContactFacts(contact: contact)
                if let notes = contact.notes, !notes.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Notes").typography(.headline).foregroundStyle(DS.Colors.ink)
                        Text(notes).typography(.body).foregroundStyle(DS.Colors.ink).textSelection(.enabled)
                    }
                }
                ContactLinkedApplications(contact: contact, onSelect: onSelectApplication)
                ContactActivity(contact: contact)
            }
            .padding(.horizontal, DS.dense(DS.Spacing.margin, mac: 24))
            .padding(.top, DS.dense(DS.Spacing.sm, mac: 16))
            .padding(.bottom, DS.Spacing.lg)
        }
        .background(DS.dense(DS.Colors.ground, mac: DS.Colors.surface).ignoresSafeArea())
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        #endif
        .sheet(isPresented: $showingEditor) {
            ContactEditorView(contactToEdit: contact)
        }
        .alert("Delete contact?", isPresented: $showingDeleteAlert) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive, action: deleteContact)
        } message: {
            Text("This removes the contact and unlinks it from every application. Activity entries keep their notes but lose the person.")
        }
        .alert("Couldn't do that", isPresented: Binding(
            get: { actionErrorMessage != nil },
            set: { if !$0 { actionErrorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(actionErrorMessage ?? "")
        }
    }

    private var topBar: some View {
        HStack {
            #if os(iOS)
            IconButton(icon: .back, label: "Back") { dismiss() }
            #endif
            Spacer()
            moreMenu
            if let onClose {
                IconButton(icon: .close, label: "Close", flat: true, action: onClose)
            }
        }
    }

    private var moreMenu: some View {
        Menu {
            Button { showingEditor = true } label: { Label { Text("Edit contact") } icon: { AppIcon.edit.image() } }
            Button(role: .destructive) { showingDeleteAlert = true } label: { Label { Text("Delete contact") } icon: { AppIcon.delete.image() } }
        } label: {
            Icon(.more, size: DS.dense(22, mac: 17))
                .foregroundStyle(DS.Colors.ink)
                .frame(width: DS.dense(44, mac: 30), height: DS.dense(44, mac: 30))
                #if os(iOS)
                .background(DS.Colors.glass, in: Circle())
                .overlay(Circle().stroke(DS.Colors.line, lineWidth: 1))
                #endif
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("More actions")
        .accessibilityIdentifier("contact-more")
    }

    private func deleteContact() {
        modelContext.delete(contact)
        do {
            try modelContext.save()
            if let onClose { onClose() } else { dismiss() }
        } catch {
            modelContext.rollback()
            actionErrorMessage = error.localizedDescription
        }
    }
}

private struct ContactIdentity: View {
    let contact: Contact

    var body: some View {
        HStack(spacing: DS.Spacing.md) {
            ContactInitials(initials: contact.initials, side: DS.dense(56, mac: 46))
            VStack(alignment: .leading, spacing: 2) {
                Text(contact.fullName)
                    .typography(.title)
                    .foregroundStyle(DS.Colors.ink)
                    .accessibilityAddTraits(.isHeader)
                let line = [contact.relationship ?? contact.title, contact.companyName]
                    .compactMap { $0?.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                    .joined(separator: " · ")
                if !line.isEmpty {
                    Text(line).typography(.footnote).foregroundStyle(DS.Colors.ink2)
                }
            }
        }
    }
}

private struct ContactQuickActions: View {
    let contact: Contact
    @Environment(\.openURL) private var openURL

    private var emailURL: URL? { nonEmpty(contact.email).flatMap { URL(string: "mailto:\($0)") } }
    private var phoneURL: URL? {
        nonEmpty(contact.phone).flatMap { URL(string: "tel:\($0.filter { $0.isNumber || $0 == "+" })") }
    }
    private var linkedInURL: URL? { nonEmpty(contact.linkedInURL).flatMap { URL(string: URLHelpers.normalize($0)) } }

    var body: some View {
        if emailURL != nil || phoneURL != nil || linkedInURL != nil {
            HStack(spacing: DS.Spacing.sm) {
                if let emailURL { action(.email, "Email") { openURL(emailURL) } }
                if let phoneURL { action(.call, "Call") { openURL(phoneURL) } }
                if let linkedInURL { action(.link, "LinkedIn") { openURL(linkedInURL) } }
            }
            .frame(maxWidth: DS.dense(CGFloat.infinity, mac: 420), alignment: .leading)
        }
    }

    private func action(_ icon: AppIcon, _ title: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            HStack(spacing: 8) {
                Icon(icon, size: 16)
                Text(title)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.quiet)
        .controlSize(DS.dense(ControlSize.large, mac: .regular))
    }

    private func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }
}

/// The filled-in facts: email and LinkedIn on a line each, the rest in pairs.
private struct ContactFacts: View {
    let contact: Contact

    private func value(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    var body: some View {
        let paired = [("Phone", contact.phone), ("Company", contact.companyName), ("Role", contact.title), ("Relationship", contact.relationship)]
            .compactMap { label, raw in value(raw).map { (label, $0) } }
        VStack(spacing: 0) {
            if let email = value(contact.email) { fact("Email", email) }
            ForEach(Array(stride(from: 0, to: paired.count, by: 2)), id: \.self) { index in
                HStack(alignment: .top, spacing: DS.dense(20, mac: 24)) {
                    fact(paired[index].0, paired[index].1)
                    if index + 1 < paired.count {
                        fact(paired[index + 1].0, paired[index + 1].1)
                    } else {
                        Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                    }
                }
            }
            if let linkedIn = value(contact.linkedInURL) { fact("LinkedIn", linkedIn) }
        }
    }

    private func fact(_ label: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).typography(.caption).foregroundStyle(DS.Colors.ink3)
            Text(verbatim: text)
                .typography(.body)
                .fontWeight(.medium)
                .foregroundStyle(DS.Colors.ink)
                .textSelection(.enabled)
                .lineLimit(2)
        }
        .padding(.vertical, DS.dense(12, mac: 9))
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { Hairline() }
        .accessibilityElement(children: .combine)
    }
}

private struct ContactLinkedApplications: View {
    let contact: Contact
    let onSelect: ((JobApplication) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            heading("Linked applications", detail: ContactsFormat.applications(contact.linkedApplications.count))
            if contact.linkedApplications.isEmpty {
                Text("Not on any application yet. Link people from an application's People tab.")
                    .typography(.footnote)
                    .foregroundStyle(DS.Colors.ink2)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(contact.linkedApplications.enumerated()), id: \.element.id) { index, application in
                        if index > 0 { Hairline() }
                        Button { onSelect?(application) } label: {
                            PipelineRow(application: application, score: nil)
                        }
                        .buttonStyle(.plain)
                        .disabled(onSelect == nil)
                    }
                }
                .appCard(cornerRadius: DS.Radius.card, shadow: true)
            }
        }
    }
}

private struct ContactActivity: View {
    let contact: Contact

    var body: some View {
        ApplicationTimelineView(
            activities: contact.sortedActivities,
            emptyTitle: "No activity yet",
            emptyDescription: "Interviews, emails and calls with this person show up here.",
            title: "Activity with \(contact.fullName.split(separator: " ").first.map(String.init) ?? contact.fullName)"
        )
    }
}

private func heading(_ title: String, detail: String) -> some View {
    HStack(alignment: .firstTextBaseline) {
        Text(title).typography(.headline).foregroundStyle(DS.Colors.ink).accessibilityAddTraits(.isHeader)
        Spacer(minLength: DS.Spacing.sm)
        Text(detail).typography(.footnote).foregroundStyle(DS.Colors.ink2)
    }
}
