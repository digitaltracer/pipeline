import SwiftUI
import PipelineKit

private typealias DS = DesignSystem

/// Appearance: system, light or dark, and the style each mode uses.
struct AppearanceSettingsView: View {
    @Bindable var viewModel: SettingsViewModel

    var body: some View {
        SettingsPage(title: "Appearance", subtitle: DS.dense(String?.none, mac: "Theme and the style for each mode")) {
            VStack(alignment: .leading, spacing: DS.Spacing.sm) {
                SectionHeading(title: "Theme")
                HStack(alignment: .top, spacing: DS.dense(14, mac: 12)) {
                    ForEach([AppearanceMode.system, .light, .dark]) { mode in
                        ModeTile(mode: mode, light: viewModel.lightThemeStyle.palette, dark: viewModel.darkThemeStyle.palette, isOn: viewModel.appearanceMode == mode) {
                            viewModel.appearanceMode = mode
                        }
                    }
                }
                .frame(maxWidth: DS.dense(CGFloat.infinity, mac: 420))
                SettingsFootnote("System follows your \(DS.dense("iPhone", mac: "Mac")) and switches when it does.")
            }
            VStack(alignment: .leading, spacing: DS.Spacing.sm) {
                SectionHeading(title: "Light style", detail: viewModel.lightThemeStyle.description)
                StyleRow(styles: LightThemeStyle.allCases, selection: $viewModel.lightThemeStyle, name: \.displayName) { style in
                    (style.palette.contentBackground.color, Color(hex: 0x0E1116))
                }
            }
            VStack(alignment: .leading, spacing: DS.Spacing.sm) {
                SectionHeading(title: "Dark style", detail: viewModel.darkThemeStyle.description)
                StyleRow(styles: DarkThemeStyle.allCases, selection: $viewModel.darkThemeStyle, name: \.displayName) { style in
                    (style.palette.surface.color, Color(hex: 0xF3F4F6))
                }
                SettingsFootnote("Each style is used whenever that mode is showing.")
            }
        }
    }
}

private struct SectionHeading: View {
    let title: String
    var detail: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).typography(.section).foregroundStyle(DS.Colors.ink3).accessibilityAddTraits(.isHeader)
            Spacer(minLength: DS.Spacing.sm)
            if let detail {
                Text(detail).typography(.caption).foregroundStyle(DS.Colors.ink3).lineLimit(1)
            }
        }
        .padding(.horizontal, 4)
    }
}

/// A small drawing of the app in that mode; System is split down the middle.
private struct ModeTile: View {
    let mode: AppearanceMode
    let light: LightThemePalette
    let dark: DarkThemePalette
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: DS.Spacing.sm) {
                preview
                    .aspectRatio(0.72, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: DS.dense(18, mac: 12), style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: DS.dense(18, mac: 12), style: .continuous)
                            .strokeBorder(DS.Colors.line2, lineWidth: 1)
                    )
                    .padding(3)
                    .overlay(
                        RoundedRectangle(cornerRadius: DS.dense(21, mac: 15), style: .continuous)
                            .strokeBorder(isOn ? DS.Colors.ink : .clear, lineWidth: 2)
                    )
                Text(mode.rawValue)
                    .typography(.body)
                    .fontWeight(isOn ? .semibold : .regular)
                    .foregroundStyle(isOn ? DS.Colors.ink : DS.Colors.ink2)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(mode.rawValue)
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder
    private var preview: some View {
        switch mode {
        case .light: MiniApp(isDark: false, light: light, dark: dark)
        case .dark: MiniApp(isDark: true, light: light, dark: dark)
        case .system:
            MiniApp(isDark: false, light: light, dark: dark)
                .overlay(alignment: .trailing) {
                    GeometryReader { proxy in
                        MiniApp(isDark: true, light: light, dark: dark)
                            .mask(alignment: .trailing) { Rectangle().frame(width: proxy.size.width / 2) }
                    }
                }
        }
    }
}

private struct MiniApp: View {
    let isDark: Bool
    let light: LightThemePalette
    let dark: DarkThemePalette

    var body: some View {
        let ground = isDark ? dark.contentBackground.color : light.contentBackground.color
        let surface = isDark ? dark.surface.color : light.surface.color
        let ink = isDark ? Color(hex: 0xF3F4F6) : Color(hex: 0x0E1116)
        let line = ink.opacity(isDark ? 0.12 : 0.09)
        GeometryReader { proxy in
            let w = proxy.size.width
            VStack(alignment: .leading, spacing: w * 0.06) {
                Capsule().fill(ink).frame(width: w * 0.34, height: w * 0.065)
                VStack(alignment: .leading, spacing: w * 0.055) {
                    ForEach([DS.Stage.interview, .applied, .saved], id: \.self) { stage in
                        HStack(spacing: w * 0.04) {
                            Circle().fill(stage.fill).frame(width: w * 0.04)
                            Capsule().fill(ink.opacity(0.18)).frame(width: w * (stage == .applied ? 0.3 : 0.4), height: w * 0.025)
                        }
                    }
                }
                .padding(w * 0.07)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(surface, in: RoundedRectangle(cornerRadius: w * 0.07, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: w * 0.07, style: .continuous).strokeBorder(line, lineWidth: 1))
                Spacer(minLength: 0)
                Capsule().fill(surface)
                    .overlay(Capsule().strokeBorder(line, lineWidth: 1))
                    .overlay(alignment: .trailing) { Circle().fill(ink).frame(width: w * 0.09).padding(.trailing, w * 0.04) }
                    .frame(height: w * 0.17)
            }
            .padding(w * 0.11)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(ground)
        }
    }
}

/// Four "Aa" swatches in the style's own colours, the chosen one outlined in ink.
private struct StyleRow<Style: Hashable & Identifiable>: View {
    let styles: [Style]
    @Binding var selection: Style
    let name: KeyPath<Style, String>
    let colors: (Style) -> (background: Color, text: Color)

    var body: some View {
        HStack(alignment: .top, spacing: DS.dense(10, mac: 10)) {
            ForEach(styles) { style in
                let isOn = style == selection
                let (background, text) = colors(style)
                Button { selection = style } label: {
                    VStack(spacing: DS.Spacing.sm) {
                        Text("Aa")
                            .font(.system(size: DS.dense(17, mac: 14), weight: .semibold))
                            .foregroundStyle(text)
                            .frame(maxWidth: .infinity, minHeight: DS.dense(50, mac: 38))
                            .background(background, in: RoundedRectangle(cornerRadius: DS.dense(13, mac: 9), style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: DS.dense(13, mac: 9), style: .continuous).strokeBorder(DS.Colors.line2, lineWidth: 1))
                            .padding(3)
                            .overlay(
                                RoundedRectangle(cornerRadius: DS.dense(16, mac: 12), style: .continuous)
                                    .strokeBorder(isOn ? DS.Colors.ink : .clear, lineWidth: 2)
                            )
                        Text(style[keyPath: name])
                            .typography(.footnote)
                            .fontWeight(isOn ? .semibold : .regular)
                            .foregroundStyle(isOn ? DS.Colors.ink : DS.Colors.ink2)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(style[keyPath: name])
                .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
            }
        }
        .frame(maxWidth: DS.dense(CGFloat.infinity, mac: 520))
    }
}
