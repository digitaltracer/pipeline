import SwiftUI
import SwiftData
import PipelineKit

struct ManageApplicationContactsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @Query(sort: \Contact.fullName) private var contacts: [Contact]

    let application: JobApplication
    @State private var showingCreateContact = false
    @State private var saveErrorMessage: String?
    @State private var linkToUnlink: ApplicationContactLink?
    @State private var contactToEdit: Contact?

    private let viewModel = ApplicationDetailViewModel()

    var body: some View {
        linkedContacts
        .sheet(isPresented: $showingCreateContact) {
            ContactEditorView(defaultCompanyName: application.companyName) { contact in
                do {
                    try viewModel.linkContact(
                        contact,
                        to: application,
                        role: .recruiter,
                        markPrimary: application.primaryContactLink == nil,
                        context: modelContext
                    )
                } catch {
                    saveErrorMessage = error.localizedDescription
                }
            }
        }
        .sheet(item: $contactToEdit) { contact in
            ContactEditorView(contactToEdit: contact)
        }
        .alert("Unable to Update Contacts", isPresented: Binding(
            get: { saveErrorMessage != nil },
            set: { if !$0 { saveErrorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(saveErrorMessage ?? "An unknown error occurred.")
        }
        .confirmationDialog(
            "Unlink contact",
            isPresented: Binding(
                get: { linkToUnlink != nil },
                set: { if !$0 { linkToUnlink = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Unlink", role: .destructive) {
                if let link = linkToUnlink {
                    unlink(link)
                    linkToUnlink = nil
                }
            }
            Button("Cancel", role: .cancel) {
                linkToUnlink = nil
            }
        } message: {
            Text("This contact will be removed from this application. You can re-link them later.")
        }
    }

    private var linkedContacts: some View {
        FormPage {
            if application.sortedContactLinks.isEmpty {
                emptyState
            } else {
                ForEach(application.sortedContactLinks) { link in
                    linkedContactCard(link)
                }
                HStack(spacing: DesignSystem.Spacing.sm) {
                    Button("Create contact") { showingCreateContact = true }
                        .buttonStyle(.quiet)
                    if !availableContacts.isEmpty {
                        ChipMenu(title: "Link existing contact") {
                            ForEach(availableContacts) { contact in
                                Button(contact.fullName) { linkContact(contact) }
                            }
                        }
                    }
                }
            }
        }
        .sheetFrame("Manage contacts", detail: "Recruiters, interviewers and referrals on this application.")
        #if os(macOS)
        .frame(width: 620, height: 560)
        #endif
    }

    // MARK: - Empty State

    private var emptyState: some View {
        VStack(spacing: 12) {
            Icon(.addContact, size: 36)
                .foregroundColor(DesignSystem.Colors.ink2.opacity(0.4))

            Text("No contacts linked")
                .typography(.headline)
                .foregroundStyle(DesignSystem.Colors.ink2)

            Text("Add recruiters, hiring managers, or referrals to keep track of who you're talking to.")
                .typography(.body)
                .foregroundColor(DesignSystem.Colors.ink2.opacity(0.8))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)

            HStack(spacing: 12) {
                Button {
                    showingCreateContact = true
                } label: {
                    AppLabel("Create contact", icon: .add)
                        .typography(.body).fontWeight(.medium)
                }
                .buttonStyle(.ink)

                if !availableContacts.isEmpty {
                    Menu {
                        ForEach(availableContacts) { contact in
                            Button(contact.fullName) {
                                linkContact(contact)
                            }
                        }
                    } label: {
                        AppLabel("Link existing", icon: .link)
                            .typography(.body).fontWeight(.medium)
                    }
                    .menuStyle(.button)
                    .buttonStyle(.quiet)
                    .menuIndicator(.hidden)
                    .fixedSize()
                }
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, DesignSystem.Spacing.xl)
        .appCard()
    }

    // MARK: - Linked Contact Card

    @ViewBuilder
    private func linkedContactCard(_ link: ApplicationContactLink) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // ── Profile Header ──
            HStack(spacing: 14) {
                Circle()
                    .fill(link.role.color.opacity(0.14))
                    .frame(width: 48, height: 48)
                    .overlay {
                        Text(link.contact?.initials ?? "?")
                            .font(.system(size: 17, weight: .semibold, design: .rounded))
                            .foregroundColor(link.role.color)
                    }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(link.contact?.fullName ?? "Unknown contact")
                            .typography(.body)
                            .fontWeight(.semibold)
                            .foregroundColor(.primary)

                        if link.isPrimary {
                            Text("Primary")
                                .typography(.caption)
                                .fontWeight(.medium)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(DesignSystem.Colors.ink.opacity(0.12))
                                .foregroundColor(DesignSystem.Colors.ink)
                                .clipShape(Capsule())
                        }
                    }

                    HStack(spacing: 6) {
                        if let title = link.contact?.title, !title.isEmpty {
                            Text(title)
                                .typography(.caption)
                                .foregroundStyle(DesignSystem.Colors.ink2)
                        }

                        if let title = link.contact?.title, !title.isEmpty,
                           let company = link.contact?.companyName, !company.isEmpty {
                            Text("·")
                                .typography(.caption)
                                .foregroundColor(DesignSystem.Colors.ink2.opacity(0.5))
                        }

                        if let company = link.contact?.companyName, !company.isEmpty {
                            Text(company)
                                .typography(.caption)
                                .foregroundStyle(DesignSystem.Colors.ink2)
                        }
                    }
                }

                Spacer()

                // Role badge
                HStack(spacing: 5) {
                    Image(systemName: link.role.icon)
                        .font(.system(size: 10, weight: .semibold))
                    Text(link.role.displayName)
                        .typography(.caption)
                        .fontWeight(.medium)
                }
                .foregroundColor(link.role.color)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(link.role.color.opacity(0.1))
                .clipShape(Capsule())
            }
            .padding(DesignSystem.Spacing.md)

            // ── Detail Grid ──
            LazyVGrid(
                columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())],
                spacing: 10
            ) {
                DetailInfoCard(
                    label: "Email",
                    value: link.contact?.email ?? "—",
                    icon: "envelope",
                    iconColor: DesignSystem.Colors.ink
                )
                DetailInfoCard(
                    label: "Phone",
                    value: link.contact?.phone ?? "—",
                    icon: "phone",
                    iconColor: DesignSystem.Colors.ink
                )
                DetailInfoCard(
                    label: "LinkedIn",
                    value: link.contact?.linkedInURL != nil ? "Profile" : "—",
                    icon: "link",
                    iconColor: DesignSystem.Colors.ink
                )
            }
            .padding(.horizontal, DesignSystem.Spacing.md)
            .padding(.bottom, 12)

            Divider()

            // ── Actions Row ──
            HStack(spacing: DesignSystem.Spacing.md) {
                // Role picker
                HStack(spacing: 6) {
                    Image(systemName: link.role.icon)
                        .typography(.caption)
                        .foregroundColor(link.role.color)

                    Picker("Role", selection: Binding(
                        get: { link.role },
                        set: { newRole in updateRole(newRole, for: link) }
                    )) {
                        ForEach(ContactRole.allCases) { role in
                            Label(role.displayName, systemImage: role.icon).tag(role)
                        }
                    }
                    .labelsHidden()
                    #if os(macOS)
                    .pickerStyle(.menu)
                    #endif
                    .fixedSize()
                }

                Spacer()

                // Primary toggle
                Button {
                    updatePrimaryState(!link.isPrimary, for: link)
                } label: {
                    Image(systemName: link.isPrimary ? "star.fill" : "star")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(link.isPrimary ? DesignSystem.Colors.warning : DesignSystem.Colors.ink2)
                        .frame(width: 28, height: 28)
                        .background(DesignSystem.Colors.inset)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .interactiveHandCursor()
                .help(link.isPrimary ? "Remove primary status" : "Set as primary contact")

                // Edit
                Button {
                    contactToEdit = link.contact
                } label: {
                    Icon(.edit, size: 13)
                        .foregroundStyle(DesignSystem.Colors.ink2)
                        .frame(width: 28, height: 28)
                        .background(DesignSystem.Colors.inset)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .interactiveHandCursor()
                .help("Edit contact details")

                // Unlink
                Button {
                    linkToUnlink = link
                } label: {
                    Icon(.link, size: 13)
                        .foregroundColor(DesignSystem.Colors.destructive.opacity(0.8))
                        .frame(width: 28, height: 28)
                        .background(DesignSystem.Colors.inset)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .interactiveHandCursor()
                .help("Unlink from this application")
            }
            .padding(.horizontal, DesignSystem.Spacing.md)
            .padding(.vertical, 10)
        }
        .appCard(cornerRadius: 14, shadow: false)
    }

    // MARK: - Helpers

    private var availableContacts: [Contact] {
        contacts.filter { contact in
            !(application.contactLinks ?? []).contains(where: { $0.contact?.id == contact.id })
        }
    }

    private func linkContact(_ contact: Contact) {
        do {
            try viewModel.linkContact(
                contact,
                to: application,
                role: .recruiter,
                markPrimary: application.primaryContactLink == nil,
                context: modelContext
            )
        } catch {
            saveErrorMessage = error.localizedDescription
        }
    }

    private func updateRole(_ role: ContactRole, for link: ApplicationContactLink) {
        do {
            try viewModel.updateContactLink(link, role: role, isPrimary: link.isPrimary, in: application, context: modelContext)
        } catch {
            saveErrorMessage = error.localizedDescription
        }
    }

    private func updatePrimaryState(_ isPrimary: Bool, for link: ApplicationContactLink) {
        do {
            try viewModel.updateContactLink(link, role: link.role, isPrimary: isPrimary, in: application, context: modelContext)
        } catch {
            saveErrorMessage = error.localizedDescription
        }
    }

    private func unlink(_ link: ApplicationContactLink) {
        do {
            try viewModel.unlinkContact(link, from: application, context: modelContext)
        } catch {
            saveErrorMessage = error.localizedDescription
        }
    }
}
