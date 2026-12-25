import Foundation
#if canImport(SwiftUI)
import SwiftUI
#endif

/// The surfaces a light theme style sets; ink, lines and stage colours are fixed per appearance.
public struct LightThemePalette: Sendable {
    public let sidebarBackground: RGB
    public let contentBackground: RGB
    public let surface: RGB
    /// The inset role: one step darker than ground.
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

public extension LightThemePalette {
    static let classic = LightThemePalette(
        sidebarBackground: RGB(0.957, 0.961, 0.969),
        contentBackground: RGB(0.957, 0.961, 0.969),
        surface: RGB(1.000, 1.000, 1.000),
        surfaceElevated: RGB(0.925, 0.933, 0.949)
    )

    static let arcticWhite = LightThemePalette(
        sidebarBackground: RGB(0.976, 0.976, 0.982),
        contentBackground: RGB(1.0, 1.0, 1.0),
        surface: RGB(1.0, 1.0, 1.0),
        surfaceElevated: RGB(0.972, 0.972, 0.972)
    )

    static let warmPaper = LightThemePalette(
        sidebarBackground: RGB(0.992, 0.981, 0.961),
        contentBackground: RGB(0.984, 0.971, 0.945),
        surface: RGB(1.0, 0.994, 0.982),
        surfaceElevated: RGB(0.956, 0.944, 0.919)
    )

    static let slate = LightThemePalette(
        sidebarBackground: RGB(0.925, 0.935, 0.951),
        contentBackground: RGB(0.895, 0.910, 0.935),
        surface: RGB(0.965, 0.973, 0.985),
        surfaceElevated: RGB(0.870, 0.885, 0.909)
    )
}
