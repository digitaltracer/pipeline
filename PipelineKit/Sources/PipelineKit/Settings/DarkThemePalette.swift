import Foundation
#if canImport(SwiftUI)
import SwiftUI
#endif

/// The surfaces a dark theme style sets; ink, lines and stage colours are fixed per appearance.
public struct DarkThemePalette: Sendable {
    public let sidebarBackground: RGB
    public let contentBackground: RGB
    public let surface: RGB
    /// The inset role: one step lighter than surface.
    public let surfaceElevated: RGB

    public struct RGB: Sendable, Hashable {
        public let red: Double
        public let green: Double
        public let blue: Double

        public init(_ red: Double, _ green: Double, _ blue: Double) {
            self.red = red
            self.green = green
            self.blue = blue
        }

        #if canImport(SwiftUI)
        public var color: Color {
            Color(red: red, green: green, blue: blue)
        }
        #endif
    }

    public init(sidebarBackground: RGB, contentBackground: RGB, surface: RGB, surfaceElevated: RGB) {
        self.sidebarBackground = sidebarBackground
        self.contentBackground = contentBackground
        self.surface = surface
        self.surfaceElevated = surfaceElevated
    }
}

public extension DarkThemePalette {
    static let coolBlue = DarkThemePalette(
        sidebarBackground: RGB(0.043, 0.047, 0.059),
        contentBackground: RGB(0.043, 0.047, 0.059),
        surface: RGB(0.082, 0.090, 0.110),
        surfaceElevated: RGB(0.118, 0.129, 0.157)
    )

    static let warmNeutral = DarkThemePalette(
        sidebarBackground: RGB(0.087, 0.081, 0.072),
        contentBackground: RGB(0.11, 0.103, 0.092),
        surface: RGB(0.152, 0.142, 0.128),
        surfaceElevated: RGB(0.217, 0.203, 0.183)
    )

    static let deepOcean = DarkThemePalette(
        sidebarBackground: RGB(0.026, 0.043, 0.09),
        contentBackground: RGB(0.04, 0.06, 0.12),
        surface: RGB(0.06, 0.09, 0.17),
        surfaceElevated: RGB(0.086, 0.129, 0.243)
    )

    static let trueDark = DarkThemePalette(
        sidebarBackground: RGB(0.008, 0.008, 0.012),
        contentBackground: RGB(0.02, 0.02, 0.025),
        surface: RGB(0.060, 0.060, 0.070),
        surfaceElevated: RGB(0.086, 0.086, 0.100)
    )
}
