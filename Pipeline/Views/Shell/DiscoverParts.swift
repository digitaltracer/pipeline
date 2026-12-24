import SwiftUI
import PipelineKit

private typealias DS = DesignSystem

/// Adzuna's terms: "Jobs by Adzuna" at least 116 by 23 points, linking to Adzuna.
struct AdzunaBadge: View {
    var body: some View {
        Link(destination: AdzunaSearchSource.homeURL) {
            Text("Jobs by Adzuna")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(DS.Colors.ink2)
                .lineLimit(1)
                .padding(.horizontal, 6)
                .frame(minWidth: 116, minHeight: 24)
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(DS.Colors.line2, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .fixedSize()
        .interactiveHandCursor()
        .accessibilityLabel("Jobs by Adzuna")
    }
}

/// Naming and linking a posting's source, which feeds such as Remotive and Remote OK require.
enum DiscoverSource {
    static func via(_ job: DiscoveredJob) -> (label: String, url: URL)? {
        if job.boardKey == AdzunaSearchSource.pseudoBoardKey {
            return URL(string: job.url).map { ("via Adzuna", $0) }
        }
        if job.origin != .board, let name = job.sourceName {
            return URL(string: job.attributionURL ?? job.url).map { ("via \(name)", $0) }
        }
        if let provider = job.provider {
            return URL(string: job.url).map { ("via \(provider.displayName)", $0) }
        }
        return URL(string: job.url).map { ("Open posting", $0) }
    }

    static func meta(_ job: DiscoveredJob, company: String, posted: Bool = false) -> String {
        let when = (job.postedAt ?? job.firstSeenAt).formatted(.relative(presentation: .named))
        return [company, job.locationText, posted ? "posted \(when)" : when]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    static func icon(_ eligibility: DiscoveryEligibility) -> AppIcon {
        switch eligibility {
        case .pass: .offer
        case .unknown: .help
        case .fail: .failure
        }
    }

    /// What the eligibility check looked at, in one line.
    static func explanation(_ eligibility: DiscoveryEligibility) -> String {
        switch eligibility {
        case .pass: "Checked against where you can work, your work modes and whether you need sponsorship."
        case .unknown: "The posting doesn't say enough to be sure. Check where it hires and whether it sponsors."
        case .fail: "The location or work mode doesn't fit where you can work."
        }
    }
}

/// "via Greenhouse ↗", underlined, opening the posting at its source.
struct DiscoverViaLink: View {
    let job: DiscoveredJob

    var body: some View {
        if let via = DiscoverSource.via(job) {
            Link(destination: via.url) {
                HStack(spacing: 4) {
                    Text(via.label).underline()
                    Icon(.openExternal, size: 12)
                }
                .foregroundStyle(DS.Colors.ink2)
            }
            .interactiveHandCursor()
            .accessibilityLabel("\(via.label), open the posting")
        }
    }
}

struct DiscoverEligibility: View {
    let eligibility: DiscoveryEligibility

    var body: some View {
        HStack(spacing: 5) {
            Icon(DiscoverSource.icon(eligibility), size: 14)
            Text(eligibility.displayName).lineLimit(1)
        }
        .foregroundStyle(DS.Colors.ink2)
        .accessibilityElement(children: .combine)
    }
}

/// iPhone posting card: title, ring, excerpt, Save and Dismiss, eligibility and source.
struct DiscoverPostingCard: View {
    let job: DiscoveredJob
    let companyName: String
    let onSave: () -> Void
    let onDismiss: () -> Void

    private var excerpt: String {
        String(job.descriptionText.prefix(400))
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: DS.Spacing.ms) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(job.title.isEmpty ? "Untitled posting" : job.title)
                        .typography(.headline)
                        .foregroundStyle(DS.Colors.ink)
                        .lineLimit(2)
                    Text(DiscoverSource.meta(job, company: companyName))
                        .typography(.footnote)
                        .foregroundStyle(DS.Colors.ink2)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                MatchRing(score: job.localScore)
                    .accessibilityLabel("Score \(job.localScore)")
            }
            if !excerpt.isEmpty {
                Text(excerpt)
                    .typography(.footnote)
                    .foregroundStyle(DS.Colors.ink)
                    .lineLimit(3)
            }
            HStack(spacing: DS.Spacing.sm) {
                Button("Save", action: onSave).buttonStyle(.quiet)
                Button("Dismiss", action: onDismiss).buttonStyle(.ghost)
                Spacer(minLength: DS.Spacing.sm)
                DiscoverEligibility(eligibility: job.eligibility).typography(.caption)
            }
            .controlSize(.small)
            DiscoverViaLink(job: job).typography(.caption)
        }
        .padding(DS.Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .appCard(shadow: true)
    }
}

/// Mac list row: title and meta, eligibility, ring; inset when selected or hovered.
struct DiscoverPostingRow: View {
    let job: DiscoveredJob
    let companyName: String
    let isSelected: Bool
    let onSelect: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(job.title.isEmpty ? "Untitled posting" : job.title)
                        .typography(.body).fontWeight(.semibold).foregroundStyle(DS.Colors.ink).lineLimit(1)
                    Text(DiscoverSource.meta(job, company: companyName))
                        .typography(.footnote).foregroundStyle(DS.Colors.ink2).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                DiscoverEligibility(eligibility: job.eligibility)
                    .typography(.footnote)
                    .frame(width: 150, alignment: .leading)
                MatchRing(score: job.localScore)
                    .accessibilityLabel("Score \(job.localScore)")
            }
            .padding(.horizontal, DS.Spacing.ms)
            .frame(height: 62)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isSelected || isHovering ? DS.Colors.inset : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Mac panel for the selected posting.
struct DiscoverPostingPanel: View {
    let job: DiscoveredJob
    let companyName: String
    let onSave: () -> Void
    let onDismiss: () -> Void
    let onOpen: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.ml) {
            VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                Text(job.title.isEmpty ? "Untitled posting" : job.title)
                    .font(.system(size: 20, weight: .semibold))
                    .tracking(-0.4)
                    .foregroundStyle(DS.Colors.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(DiscoverSource.meta(job, company: companyName, posted: true))
                    .typography(.footnote).foregroundStyle(DS.Colors.ink2)
            }
            HStack(spacing: 18) {
                MatchRing(score: job.localScore, size: .large)
                    .accessibilityLabel("Score \(job.localScore)")
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 7) {
                        Icon(DiscoverSource.icon(job.eligibility))
                        Text(job.eligibility.displayName)
                    }
                    .typography(.headline)
                    .foregroundStyle(DS.Colors.ink)
                    Text(DiscoverSource.explanation(job.eligibility))
                        .typography(.footnote)
                        .foregroundStyle(DS.Colors.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Hairline()
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Spacing.sm) {
                    ApplicationSubheading("From the posting")
                    Text(job.descriptionText.isEmpty ? "The posting has no description." : job.descriptionText)
                        .font(.system(size: 15))
                        .lineSpacing(4)
                        .foregroundStyle(DS.Colors.ink)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    if let pay = job.compensationText, !pay.isEmpty {
                        Text(pay).typography(.footnote).foregroundStyle(DS.Colors.ink2)
                    }
                    DiscoverViaLink(job: job).typography(.footnote).padding(.top, DS.Spacing.xs)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: DS.Spacing.ms) {
                Text("Save adds it to Pipeline as a saved application. Dismiss removes it from this list.")
                    .typography(.footnote).foregroundStyle(DS.Colors.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: DS.Spacing.sm) {
                    Button(action: onSave) {
                        HStack(spacing: 6) {
                            Icon(.save, size: 14)
                            Text("Save")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.ink)
                    Button("Dismiss", action: onDismiss).buttonStyle(.quiet)
                    Button(action: onOpen) {
                        HStack(spacing: 6) {
                            Text("Open posting")
                            Icon(.openExternal, size: 14)
                        }
                    }
                    .buttonStyle(.quiet)
                }
            }
            .padding(.top, 14)
            .overlay(alignment: .top) { Hairline() }
        }
        .padding(EdgeInsets(top: 29, leading: 24, bottom: 20, trailing: 24))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Empty state in the page's language: title, one line, an optional action.
struct DiscoverEmptyState: View {
    let title: String
    let message: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.sm) {
            Icon(.discover, size: 28).foregroundStyle(DS.Colors.ink3)
            Text(title).typography(.headline).foregroundStyle(DS.Colors.ink)
            Text(message)
                .typography(.footnote)
                .foregroundStyle(DS.Colors.ink2)
                .fixedSize(horizontal: false, vertical: true)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.ink)
                    .controlSize(.small)
                    .padding(.top, DS.Spacing.xs)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, DS.Spacing.lg)
    }
}
