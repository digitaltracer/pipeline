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
        FormPage {
            identityCard
            reachCard
            notesCard
        }
        .sheetFrame(
            isEditing ? "Edit contact" : "New contact",
            note: "Only the name is required.",
            action: SheetAction(title: isEditing ? "Save changes" : "Save contact", isEnabled: isFormValid, run: saveContact)
        )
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
        FormCard {
            FormField(label: "Full name", prompt: "Their name", text: $fullName, kind: .name)
            Hairline()
            FormField(label: "Role or title", prompt: "Their job title", text: $title, kind: .name)
            Hairline()
            FormField(label: "Company", prompt: "Where they work", text: $companyName, kind: .name)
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
            .padding(.vertical, 6)
            .formRowFrame()
        }
    }

    private var reachCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            FormCard {
                FormField(label: "Email", prompt: "name@company.com", text: $email, kind: .email)
                Hairline()
                FormField(label: "Phone", prompt: "With country code", text: $phone, kind: .phone)
                Hairline()
                FormField(label: "LinkedIn URL", prompt: "linkedin.com/in/…", text: $linkedInURL, kind: .url)
            }
            if let emailValidationMessage {
                ApplicationStateLine(text: emailValidationMessage, tone: .warning).padding(.horizontal, 4)
            }
        }
    }

    private var notesCard: some View {
        FormCard {
            FormTextArea(label: "Notes", prompt: "How you met and what they said", text: $notes, lines: 5...12)
        }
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
