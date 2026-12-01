import SwiftUI

/// Phosphor icons (MIT, see Resources/Phosphor-LICENSE.txt) named by meaning; raw values are Phosphor names.
enum AppIcon: String, CaseIterable {
    // Sections
    case today = "calendar-blank"
    case pipeline = "kanban"
    case discover = "binoculars"
    case insights = "chart-line-up"
    case toolkit = "toolbox"
    case settings = "gear-six"

    // Toolkit and settings
    case resume = "file-text"
    case prep = "graduation-cap"
    case contacts = "users"
    case compareOffers = "scales"
    case integrations = "plugs"
    case notifications = "bell"
    case appearance = "circle-half"
    case lock = "lock"
    case security = "shield-check"
    case cloudSync = "cloud"
    case profile = "user"
    case faceID = "scan-smiley"
    case touchID = "fingerprint"
    case apiKey = "key"
    case aiModel = "robot"
    case cpu = "cpu"
    case spend = "coins"
    case billing = "receipt"
    case lightMode = "sun"
    case darkMode = "moon"
    case systemAppearance = "monitor"
    case textSize = "text-aa"

    // Actions
    case add = "plus"
    case remove = "minus"
    case search = "magnifying-glass"
    case sortFilter = "sliders-horizontal"
    case funnel = "funnel-simple"
    case more = "dots-three"
    case ai = "sparkle"
    case tailor = "magic-wand"
    case edit = "pencil-simple"
    case archive = "archive"
    case delete = "trash"
    case copy = "copy"
    case close = "x"
    case check = "check"
    case refresh = "arrows-clockwise"
    case send = "paper-plane-tilt"
    case save = "bookmark-simple"
    case link = "link"
    case openExternal = "arrow-up-right"
    case next = "arrow-right"
    case compare = "arrows-left-right"
    case download = "download-simple"
    case upload = "upload-simple"
    case export = "export"
    case start = "play"
    case stop = "stop"
    case view = "eye"
    case favorite = "star"
    case addContact = "user-plus"

    // Navigation
    case forward = "caret-right"
    case back = "caret-left"
    case expand = "caret-down"

    // Content
    case list = "list-bullets"
    case tasks = "list-checks"
    case table = "table"
    case breakdown = "chart-pie-slice"
    case article = "article"
    case note = "note"
    case email = "envelope-simple"
    case call = "phone"
    case conversation = "chats-circle"
    case message = "chat-text"
    case voice = "microphone"
    case handle = "at"
    case company = "buildings"
    case location = "map-pin"
    case website = "globe-simple"
    case salary = "currency-dollar"
    case time = "clock"
    case history = "clock-counter-clockwise"
    case scheduled = "calendar-check"
    case pending = "hourglass"
    case goal = "target"
    case focus = "crosshair"
    case priority = "flag"
    case offer = "seal-check"
    case referral = "handshake"
    case inbox = "tray"
    case learn = "book-open"
    case practice = "hammer"
    case box = "package"
    case code = "code"
    case tip = "lightbulb"
    case quick = "lightning"

    // Status
    case success = "check-circle"
    case failure = "x-circle"
    case info = "info"
    case help = "question"
    case warning = "warning"

    enum Weight {
        case regular, bold, fill
    }

    func image(_ weight: Weight = .regular) -> Image {
        let name: String
        switch weight {
        case .regular: name = rawValue
        case .bold: name = "\(rawValue)-bold"
        case .fill: name = "\(rawValue)-fill"
        }
        return Image("Phosphor/\(name)").renderingMode(.template)
    }
}

/// A Phosphor glyph at a design size: bold at 16pt and under, fill when it marks the current section.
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

    var body: some View {
        icon.image(filled ? .fill : (designSize <= 17 ? .bold : .regular))
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
