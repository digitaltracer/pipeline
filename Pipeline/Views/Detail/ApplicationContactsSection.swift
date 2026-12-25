import SwiftUI
import PipelineKit

struct ApplicationContactsSection: View {
    let application: JobApplication
    var onManageContacts: () -> Void
    var onSelectContact: ((Contact) -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Contacts")
                    .typography(.headline)
                    .foregroundStyle(DesignSystem.Colors.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Manage") { onManageContacts() }
                    .buttonStyle(.plain)
                    .typography(.footnote)
                    .foregroundStyle(DesignSystem.Colors.ink2)
                    .frame(minHeight: 32)
                    .interactiveHandCursor()
            }

            VStack(spacing: 0) {
                ForEach(application.sortedContactLinks) { link in
                    if let contact = link.contact {
                        Button {
                            onSelectContact?(contact)
                        } label: {
                            CardRow {
                                Text(contact.initials)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(DesignSystem.Colors.ink)
                                    .frame(width: 44, height: 44)
                                    .background(DesignSystem.Colors.inset, in: Circle())
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 8) {
                                        Text(contact.fullName)
                                            .typography(.body)
                                            .fontWeight(.semibold)
                                            .foregroundStyle(DesignSystem.Colors.ink)
                                        if link.isPrimary {
                                            Text("Primary")
                                                .font(.system(size: 12, weight: .medium))
                                                .foregroundStyle(DesignSystem.Colors.ink2)
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 2)
                                                .background(DesignSystem.Colors.inset, in: Capsule())
                                        }
                                    }
                                    Text(link.role.displayName)
                                        .typography(.footnote)
                                        .foregroundStyle(DesignSystem.Colors.ink2)
                                    if let email = contact.email, !email.isEmpty {
                                        Text(email)
                                            .typography(.footnote)
                                            .foregroundStyle(DesignSystem.Colors.ink2)
                                            .lineLimit(1)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                if onSelectContact != nil {
                                    Icon(.forward, size: 16).foregroundStyle(DesignSystem.Colors.ink3)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .interactiveHandCursor()
                        Hairline()
                    }
                }
                Button {
                    onManageContacts()
                } label: {
                    CardRow {
                        Icon(.addContact)
                            .foregroundStyle(DesignSystem.Colors.ink)
                            .frame(width: 44, height: 44)
                            .background(DesignSystem.Colors.inset, in: Circle())
                        Text(application.sortedContactLinks.isEmpty ? "Link a contact" : "Link or add a contact")
                            .typography(.body)
                            .fontWeight(.semibold)
                            .foregroundStyle(DesignSystem.Colors.ink)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .interactiveHandCursor()
            }
            .appCard(cornerRadius: DesignSystem.Radius.card, shadow: true)
        }
    }
}
