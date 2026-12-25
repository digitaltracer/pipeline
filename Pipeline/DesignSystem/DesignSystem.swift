import SwiftUI
import PipelineKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// "Ink & Signal" tokens. Values come from plans/redesign/boards/pipeline.css.
enum DesignSystem {
    /// Picks the Mac density step on macOS and the phone value elsewhere.
    static func dense<T>(_ phone: T, mac: T) -> T {
        #if os(macOS)
        mac
        #else
        phone
        #endif
    }

    enum Colors {
        private static var light: LightThemePalette { LightThemeStyle.current.palette }
        private static var dark: DarkThemePalette { DarkThemeStyle.current.palette }

        // Surfaces come from the selected theme style; everything else is fixed per appearance.
        static let ground = Color.adaptive(light: { light.contentBackground.color }, dark: { dark.contentBackground.color })
        static let surface = Color.adaptive(light: { light.surface.color }, dark: { dark.surface.color })
        static let inset = Color.adaptive(light: { light.surfaceElevated.color }, dark: { dark.surfaceElevated.color })
        static let sidebar = Color.adaptive(light: { light.sidebarBackground.color }, dark: { dark.sidebarBackground.color })

        static let ink = Color.adaptive(light: 0x0E1116, dark: 0xF3F4F6)
        static let ink2 = Color.adaptive(light: 0x474E5C, dark: 0xB7BDC9)
        static let ink3 = Color.adaptive(light: 0x5F6672, dark: 0x9299A8)
        static let onInk = Color.adaptive(light: 0xFFFFFF, dark: 0x0B0C0F)

        static let line = Color.adaptive(light: 0x0E1116, lightAlpha: 0.09, dark: 0xFFFFFF, darkAlpha: 0.10)
        static let line2 = Color.adaptive(light: 0x0E1116, lightAlpha: 0.18, dark: 0xFFFFFF, darkAlpha: 0.22)
        static let glass = Color.adaptive(light: 0xFFFFFF, lightAlpha: 0.78, dark: 0x1C1E24, darkAlpha: 0.74)
        /// The current tab's pill in the dock.
        static let pill = Color.adaptive(light: 0x0E1116, lightAlpha: 0.08, dark: 0xFFFFFF, darkAlpha: 0.14)
        /// The selected tab, lifted off its inset track.
        static let raised = Color.adaptive(light: { Color(hex: 0xFFFFFF) }, dark: { Color(hex: 0xFFFFFF, alpha: 0.15) })
        /// Under the pointer, and behind the button of an open menu.
        static let hover = Color.adaptive(light: 0x0E1116, lightAlpha: 0.06, dark: 0xFFFFFF, darkAlpha: 0.08)
        /// Menus, over a blur.
        static let menu = Color.adaptive(light: 0xFCFCFE, lightAlpha: 0.86, dark: 0x28292F, darkAlpha: 0.82)

        static let warning = Stage.interview.text
        static let destructive = Stage.reject.text
        static let shadow = Color.adaptive(light: 0x0E1116, lightAlpha: 0.16, dark: 0x000000, darkAlpha: 0.6)
        static let shadowNear = Color.adaptive(light: 0x0E1116, lightAlpha: 0.04, dark: 0x000000, darkAlpha: 0.4)
    }

    /// The five application stages: the only colour in the interface.
    enum Stage: Int, CaseIterable, Identifiable {
        case saved, applied, interview, offer, reject

        var id: Int { rawValue }

        init?(_ status: ApplicationStatus) {
            switch status {
            case .saved: self = .saved
            case .applied: self = .applied
            case .interviewing: self = .interview
            case .offered: self = .offer
            case .rejected: self = .reject
            case .archived, .custom: return nil
            }
        }

        var title: String {
            switch self {
            case .saved: "Saved"
            case .applied: "Applied"
            case .interview: "Interviewing"
            case .offer: "Offered"
            case .reject: "Rejected"
            }
        }

        /// Bars, dots and rails.
        var fill: Color {
            switch self {
            case .saved: Color(hex: 0x94A3B8)
            case .applied: Color(hex: 0x3B82F6)
            case .interview: Color(hex: 0xF59E0B)
            case .offer: Color(hex: 0x22C55E)
            case .reject: Color(hex: 0xEF4444)
            }
        }

        /// Text-safe variant for labels on ground and surface.
        var text: Color {
            switch self {
            case .saved: Color.adaptive(light: 0x5B6779, dark: 0xA9B4C6)
            case .applied: Color.adaptive(light: 0x2459D6, dark: 0x8AB1FF)
            case .interview: Color.adaptive(light: 0xA64B08, dark: 0xFBBF24)
            case .offer: Color.adaptive(light: 0x177A3B, dark: 0x4ADE80)
            case .reject: Color.adaptive(light: 0xC92A2A, dark: 0xFF8A8A)
            }
        }
    }

    enum Radius {
        static let card: CGFloat = dense(22, mac: 18)
        static let control: CGFloat = dense(14, mac: 9)
        static let field: CGFloat = dense(12, mac: 9)
        static let small: CGFloat = dense(10, mac: 8)
        static let pill: CGFloat = 999
    }

    enum Spacing {
        static let xs: CGFloat = 4
        static let sm: CGFloat = 8
        static let ms: CGFloat = 12
        static let md: CGFloat = 16
        static let ml: CGFloat = 20
        static let lg: CGFloat = 24
        static let xl: CGFloat = 32
        /// Content margin on iPhone, which the dock also sits on.
        static let margin: CGFloat = 20
    }

    /// The type scale; Mac sizes are one density step down.
    enum TextStyle {
        case largeTitle, title, headline, body, footnote, caption, section

        var size: CGFloat {
            switch self {
            case .largeTitle: 34
            case .title: dense(24, mac: 22)
            case .headline: dense(17, mac: 15)
            case .body: dense(15, mac: 13.5)
            case .footnote: dense(13, mac: 12)
            case .caption: dense(12, mac: 11.5)
            case .section: 13
            }
        }

        var lineHeight: CGFloat {
            switch self {
            case .largeTitle: 38
            case .title: dense(30, mac: 28)
            case .headline: dense(22, mac: 20)
            case .body: dense(20, mac: 18)
            case .footnote: dense(18, mac: 16)
            case .caption: dense(16, mac: 15)
            case .section: 18
            }
        }

        var weight: Font.Weight {
            switch self {
            case .largeTitle: .bold
            case .title, .headline, .section: .semibold
            case .body, .footnote: .regular
            case .caption: .medium
            }
        }

        /// Letter spacing in em.
        var tracking: CGFloat {
            switch self {
            case .largeTitle: -0.025
            case .title: -0.02
            case .headline: -0.01
            default: 0
            }
        }

        var dynamicTypeAnchor: Font.TextStyle {
            switch self {
            case .largeTitle: .largeTitle
            case .title: .title2
            case .headline: .headline
            case .body: .subheadline
            case .footnote, .section: .footnote
            case .caption: .caption
            }
        }
    }

    enum Motion {
        /// cubic-bezier(.2, .8, .2, 1), the design's one easing curve.
        static func ease(_ duration: Double = 0.5) -> Animation {
            .timingCurve(0.2, 0.8, 0.2, 1, duration: duration)
        }

        /// The design's animation, or a short cross-fade when Reduce Motion is on.
        static func standard(_ duration: Double = 0.5, reduceMotion: Bool) -> Animation {
            reduceMotion ? .easeInOut(duration: 0.2) : ease(duration)
        }
    }
}

// MARK: - Type

private struct TypographyModifier: ViewModifier {
    let style: DesignSystem.TextStyle
    @ScaledMetric private var size: CGFloat

    init(style: DesignSystem.TextStyle) {
        self.style = style
        _size = ScaledMetric(wrappedValue: style.size, relativeTo: style.dynamicTypeAnchor)
    }

    func body(content: Content) -> some View {
        let scale = size / style.size
        content
            .font(.system(size: size, weight: style.weight))
            .tracking(style.tracking * size)
            .lineSpacing(max(0, (style.lineHeight - style.size * 1.2) * scale))
    }
}

extension View {
    /// Sets a step of the type scale, scaled with Dynamic Type. Colour stays with the caller.
    func typography(_ style: DesignSystem.TextStyle) -> some View {
        modifier(TypographyModifier(style: style))
    }
}

// MARK: - Colour helpers

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: alpha
        )
    }

    static func adaptive(light: UInt32, lightAlpha: Double = 1, dark: UInt32, darkAlpha: Double = 1) -> Color {
        adaptive(light: { Color(hex: light, alpha: lightAlpha) }, dark: { Color(hex: dark, alpha: darkAlpha) })
    }

    /// Resolved at draw time, so it follows dark mode and the selected theme style.
    static func adaptive(light: @escaping @Sendable () -> Color, dark: @escaping @Sendable () -> Color) -> Color {
        #if os(macOS)
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return NSColor(isDark ? dark() : light())
        })
        #else
        Color(uiColor: UIColor { traits in
            UIColor(traits.userInterfaceStyle == .dark ? dark() : light())
        })
        #endif
    }
}
