import SwiftUI

/// Icons named by meaning. Pipeline's own drawings live in Assets.xcassets/Line, with four from Phosphor (MIT, see Resources/Phosphor-LICENSE.txt); everything else is an SF Symbol.
enum AppIcon: CaseIterable {
    // Sections
    case today
    case pipeline
    case discover
    case insights
    case toolkit
    case settings

    // Toolkit and settings
    case resume
    case prep
    case contacts
    case compareOffers
    case integrations
    case notifications
    case appearance
    case lock
    case security
    case cloudSync
    case profile
    case faceID
    case touchID
    case apiKey
    case aiModel
    case cpu
    case spend
    case billing
    case lightMode
    case darkMode
    case systemAppearance
    case textSize

    // Actions
    case add
    case newApplication
    case remove
    case search
    case sortFilter
    case funnel
    case more
    case ai
    case tailor
    case edit
    case archive
    case delete
    case copy
    case close
    case check
    case refresh
    case send
    case save
    case link
    case openExternal
    case next
    case compare
    case download
    case upload
    case export
    case start
    case stop
    case view
    case favorite
    case addContact

    // Navigation
    case forward
    case back
    case expand
    case ascending
    case descending

    // Content
    case list
    case tasks
    case table
    case breakdown
    case article
    case note
    case email
    case call
    case conversation
    case message
    case voice
    case handle
    case company
    case location
    case website
    case salary
    case time
    case history
    case scheduled
    case pending
    case goal
    case focus
    case priority
    case followUp
    case offer
    case referral
    case inbox
    case learn
    case practice
    case box
    case code
    case tip
    case quick

    // AI jobs
    case readJob
    case writeJob
    case webResearch
    case standIn

    // Status
    case success
    case failure
    case info
    case help
    case warning

    /// The SF Symbol to show, or nil for one of Pipeline's own drawings.
    private var symbol: String? {
        switch self {
        case .integrations: "powerplug"
        case .appearance: "circle.lefthalf.filled"
        case .lock: "lock"
        case .security: "checkmark.shield"
        case .cloudSync: "cloud"
        case .profile: "person"
        case .faceID: "faceid"
        case .touchID: "touchid"
        case .apiKey: "key"
        case .aiModel: "brain"
        case .cpu: "cpu"
        case .spend: "dollarsign.circle"
        case .billing: "doc.plaintext"
        case .lightMode: "sun.max"
        case .darkMode: "moon"
        case .systemAppearance: "desktopcomputer"
        case .textSize: "textformat.size"
        case .add: "plus"
        case .remove: "minus"
        case .search: "magnifyingglass"
        case .sortFilter: "slider.horizontal.3"
        case .funnel: "line.3.horizontal.decrease"
        case .more: "ellipsis"
        case .tailor: "wand.and.stars"
        case .edit: "pencil"
        case .archive: "archivebox"
        case .delete: "trash"
        case .copy: "doc.on.doc"
        case .close: "xmark"
        case .check: "checkmark"
        case .refresh: "arrow.clockwise"
        case .send: "paperplane"
        case .link: "link"
        case .openExternal: "arrow.up.right"
        case .next: "arrow.right"
        case .compare: "arrow.left.arrow.right"
        case .download: "square.and.arrow.down"
        case .upload: "square.and.arrow.up"
        case .export: "square.and.arrow.up"
        case .start: "play"
        case .stop: "stop"
        case .view: "eye"
        case .favorite: "star"
        case .addContact: "person.badge.plus"
        case .forward: "chevron.right"
        case .back: "chevron.left"
        case .expand: "chevron.down"
        case .ascending: "arrow.up"
        case .descending: "arrow.down"
        case .list: "list.bullet"
        case .tasks: "checklist"
        case .table: "tablecells"
        case .breakdown: "chart.pie"
        case .article: "doc.text"
        case .note: "note.text"
        case .email: "envelope"
        case .call: "phone"
        case .conversation: "bubble.left.and.bubble.right"
        case .message: "text.bubble"
        case .voice: "mic"
        case .handle: "at"
        case .company: "building.2"
        case .website: "globe"
        case .time: "clock"
        case .history: "clock.arrow.circlepath"
        case .pending: "hourglass"
        case .goal: "target"
        case .focus: "scope"
        case .priority: "flag"
        case .offer: "checkmark.seal"
        case .inbox: "tray"
        case .learn: "book"
        case .practice: "hammer"
        case .box: "shippingbox"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .tip: "lightbulb"
        case .quick: "bolt"
        case .success: "checkmark.circle"
        case .failure: "xmark.circle"
        case .info: "info.circle"
        case .help: "questionmark.circle"
        case .warning: "exclamationmark.triangle"
        case .today, .pipeline, .discover, .insights, .toolkit, .settings, .newApplication, .save, .ai, .resume, .prep, .contacts, .compareOffers, .scheduled, .followUp, .referral, .notifications, .location, .salary,
             .readJob, .writeJob, .webResearch, .standIn: nil
        }
    }

    /// For menus and labels, which size the image themselves.
    func image(bold: Bool = false) -> Image {
        if let symbol { return Image(systemName: symbol) }
        return Image("Line/\(self)\(bold ? "-bold" : "")").renderingMode(.template)
    }

    fileprivate var isSymbol: Bool { symbol != nil }
}

/// An icon at a design size, heavier at 17pt and under and when it marks the current section.
struct Icon: View {
    let icon: AppIcon
    let designSize: CGFloat
    var filled = false
    @ScaledMetric private var size: CGFloat

    init(_ icon: AppIcon, size: CGFloat = 22, filled: Bool = false) {
        self.icon = icon
        self.designSize = size
        self.filled = filled
        _size = ScaledMetric(wrappedValue: size, relativeTo: .body)
    }

    private var isBold: Bool { filled || designSize <= 17 }

    var body: some View {
        glyph
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var glyph: some View {
        if icon.isSymbol {
            icon.image().font(.system(size: size * 0.8, weight: isBold ? .semibold : .regular))
        } else {
            icon.image(bold: isBold).resizable().scaledToFit()
        }
    }
}
