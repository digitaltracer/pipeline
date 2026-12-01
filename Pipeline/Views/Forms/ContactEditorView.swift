import SwiftUI
import SwiftData
import PipelineKit

private typealias DS = DesignSystem

struct ContactEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    let contactToEdit: Contact?
    var defaultCompanyName: String? = nil
    var onSave: ((Contact) -> Void)? = nil

    @State private var fullName: String
    @State private var email: String
    @State private var phone: String
    @State private var companyName: String
    @State private var title: String
    @State private var relationship: String
    @State private var linkedInURL: String
    @State private var notes: String
    @State private var saveErrorMessage: String?
    @State private var relationshipIsOther = false

    init(
        contactToEdit: Contact? = nil,
        defaultCompanyName: String? = nil,
        onSave: ((Contact) -> Void)? = nil
    ) {
        self.contactToEdit = contactToEdit
        self.defaultCompanyName = defaultCompanyName
        self.onSave = onSave
        _fullName = State(initialValue: contactToEdit?.fullName ?? "")
        _email = State(initialValue: contactToEdit?.email ?? "")
        _phone = State(initialValue: contactToEdit?.phone ?? "")
        _companyName = State(initialValue: contactToEdit?.companyName ?? defaultCompanyName ?? "")
        _title = State(initialValue: contactToEdit?.title ?? "")
        _relationship = State(initialValue: contactToEdit?.relationship ?? "")
        _linkedInURL = State(initialValue: contactToEdit?.linkedInURL ?? "")
        _notes = State(initialValue: contactToEdit?.notes ?? "")
    }

    private var isEditing: Bool { contactToEdit != nil }

    private var normalizedName: String {
        fullName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var normalizedTitle: String {
        title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var normalizedEmail: String {
        email.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var normalizedCompanyName: String {
        companyName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var normalizedRelationship: String {
        relationship.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var normalizedLinkedInURL: String {
        linkedInURL.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var emailValidationMessage: String? {
        guard !normalizedEmail.isEmpty else { return nil }
        return Self.looksLikeValidEmail(normalizedEmail) ? nil : "Enter a valid email address"
    }

    private var isFormValid: Bool {
        !normalizedName.isEmpty && emailValidationMessage == nil
    }

    private var initials: String {
        let words = normalizedName
            .split(whereSeparator: \.isWhitespace)
            .prefix(2)
            .compactMap { $0.first.map(String.init) }
        let joined = words.joined().uppercased()
        if !joined.isEmpty { return joined }
        if let first = normalizedName.first { return String(first).uppercased() }
        return "?"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: DS.dense(14, mac: 12)) {
                    identityCard
                    reachCard
                    notesCard
                }
                .padding(.horizontal, DS.dense(DS.Spacing.margin, mac: 24))
                .padding(.top, DS.Spacing.sm)
                .padding(.bottom, DS.Spacing.lg)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(DS.Colors.ground.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) { footer }
            .navigationTitle(isEditing ? "Edit contact" : "New contact")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 520, idealWidth: 560, minHeight: 620)
        #endif
        .alert("Couldn't save the contact", isPresented: Binding(
            get: { saveErrorMessage != nil },
            set: { if !$0 { saveErrorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(saveErrorMessage ?? "")
        }
    }

    private var identityCard: some View {
        VStack(spacing: 0) {
            ContactLabeledField(label: "Full name", prompt: "Their name", text: $fullName)
            Hairline()
            ContactLabeledField(label: "Role or title", prompt: "Their job title", text: $title)
            Hairline()
            ContactLabeledField(label: "Company", prompt: "Where they work", text: $companyName)
            Hairline()
            VStack(alignment: .leading, spacing: 10) {
                Text("Relationship").typography(.footnote).foregroundStyle(DS.Colors.ink2)
                WrappingHStack(spacing: DS.Spacing.sm) {
                    ForEach(Self.relationships, id: \.self) { option in
                        Chip(title: option, isOn: relationshipChoice == option) { chooseRelationship(option) }
                    }
                }
                if relationshipChoice == "Other" {
                    InsetField(prompt: "Describe the relationship", text: $relationship)
                        .accessibilityLabel("Relationship")
                }
            }
            .padding(.horizontal, DS.dense(DS.Spacing.md, mac: 14))
            .padding(.vertical, DS.dense(14, mac: 10))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .appCard(cornerRadius: DS.Radius.card, shadow: true)
    }

    private var reachCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(spacing: 0) {
                ContactLabeledField(label: "Email", prompt: "name@company.com", text: $email, kind: .email)
                Hairline()
                ContactLabeledField(label: "Phone", prompt: "With country code", text: $phone, kind: .phone)
                Hairline()
                ContactLabeledField(label: "LinkedIn URL", prompt: "linkedin.com/in/…", text: $linkedInURL, kind: .url)
            }
            .appCard(cornerRadius: DS.Radius.card, shadow: true)
            if let emailValidationMessage {
                ApplicationStateLine(text: emailValidationMessage, tone: .warning).padding(.horizontal, 4)
            }
        }
    }

    private var notesCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Notes").typography(.footnote).foregroundStyle(DS.Colors.ink2)
            TextField("", text: $notes, prompt: Text("How you met and what they said").foregroundColor(DS.Colors.ink3), axis: .vertical)
                .textFieldStyle(.plain)
                .typography(.body)
                .foregroundStyle(DS.Colors.ink)
                .lineLimit(6...12)
                .accessibilityLabel("Notes")
        }
        .padding(.horizontal, DS.dense(DS.Spacing.md, mac: 14))
        .padding(.vertical, DS.dense(14, mac: 10))
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard(cornerRadius: DS.Radius.card, shadow: true)
    }

    private var footer: some View {
        VStack(spacing: 10) {
            Text(normalizedName.isEmpty ? "Only the name is required." : (isEditing ? "Changes save to this contact." : "Only the name is required."))
                .typography(.caption)
                .foregroundStyle(DS.Colors.ink3)
            Button(action: saveContact) {
                Text(isEditing ? "Save changes" : "Save contact").frame(maxWidth: DS.dense(CGFloat.infinity, mac: 200))
            }
                .buttonStyle(.ink)
                .controlSize(DS.dense(ControlSize.large, mac: .regular))
                .disabled(!isFormValid)
                .keyboardShortcut(.defaultAction)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, DS.dense(DS.Spacing.margin, mac: 24))
        .padding(.top, DS.Spacing.sm)
        .padding(.bottom, DS.dense(DS.Spacing.sm, mac: 18))
        .background(DS.Colors.ground)
    }

    static let relationships = ["Recruiter", "Hiring manager", "Interviewer", "Referrer", "Other"]

    private var relationshipChoice: String? {
        if relationshipIsOther { return "Other" }
        let trimmed = normalizedRelationship
        guard !trimmed.isEmpty else { return nil }
        return Self.relationships.first { $0.caseInsensitiveCompare(trimmed) == .orderedSame } ?? "Other"
    }

    private func chooseRelationship(_ option: String) {
        if option == "Other" {
            relationshipIsOther = true
            if Self.relationships.contains(where: { $0.caseInsensitiveCompare(normalizedRelationship) == .orderedSame }) {
                relationship = ""
            }
        } else {
            relationshipIsOther = false
            relationship = relationshipChoice == option ? "" : option
        }
    }

    private func saveContact() {
        guard !normalizedName.isEmpty else {
            saveErrorMessage = "Name is required."
            return
        }

        guard emailValidationMessage == nil else {
            saveErrorMessage = "Please enter a valid email address or leave the field empty."
            return
        }

        let normalizedPhone = phone.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)

        let contact: Contact
        if let contactToEdit {
            contact = contactToEdit
        } else {
            contact = Contact(fullName: normalizedName)
            modelContext.insert(contact)
        }

        contact.fullName = normalizedName
        contact.email = normalizedEmail.isEmpty ? nil : normalizedEmail
        contact.phone = normalizedPhone.isEmpty ? nil : normalizedPhone
        contact.companyName = normalizedCompanyName.isEmpty ? nil : normalizedCompanyName
        contact.title = normalizedTitle.isEmpty ? nil : normalizedTitle
        contact.relationship = normalizedRelationship.isEmpty ? nil : normalizedRelationship
        contact.linkedInURL = normalizedLinkedInURL.isEmpty ? nil : URLHelpers.normalize(normalizedLinkedInURL)
        contact.notes = normalizedNotes.isEmpty ? nil : normalizedNotes
        contact.updateTimestamp()

        do {
            try modelContext.save()
            onSave?(contact)
            dismiss()
        } catch {
            modelContext.rollback()
            saveErrorMessage = error.localizedDescription
        }
    }

    private static func looksLikeValidEmail(_ value: String) -> Bool {
        let pattern = #"^[A-Z0-9._%+\-]+@[A-Z0-9.\-]+\.[A-Z]{2,}$"#
        return value.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }
}

/// A label on the left and its field on the right, as on the contact form board.
private struct ContactLabeledField: View {
    enum Kind { case text, email, phone, url }

    let label: String
    let prompt: String
    @Binding var text: String
    var kind: Kind = .text

    var body: some View {
        HStack(spacing: DS.Spacing.ms) {
            Text(label)
                .typography(.footnote)
                .foregroundStyle(DS.Colors.ink2)
                .frame(width: DS.dense(96, mac: 92), alignment: .leading)
            TextField("", text: $text, prompt: Text(verbatim: prompt).foregroundColor(DS.Colors.ink3))
                .textFieldStyle(.plain)
                .typography(.body)
                .fontWeight(text.isEmpty ? .regular : .semibold)
                .foregroundStyle(DS.Colors.ink)
                .accessibilityLabel(label)
                #if os(iOS)
                .keyboardType(kind == .email ? .emailAddress : kind == .phone ? .phonePad : kind == .url ? .URL : .default)
                .textInputAutocapitalization(kind == .text ? .words : .never)
                #endif
                .autocorrectionDisabled(kind != .text)
        }
        .padding(.horizontal, DS.dense(DS.Spacing.md, mac: 14))
        .frame(maxWidth: .infinity, minHeight: DS.dense(52, mac: 38), alignment: .leading)
    }
}
