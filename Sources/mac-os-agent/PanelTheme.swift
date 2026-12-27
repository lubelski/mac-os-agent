import AppKit
import MacOSAgentCore
import SwiftUI

/// The active theme, resolved for how the launcher is drawn right now: light or dark, Increase
/// Contrast, and whether glass and blur are allowed. Every view in the launcher draws its
/// colors from this, through `\.panelPalette`. The chat surface and the incognito window never
/// set it, and draw in the system's own styling.
///
/// A theme whose three text levels are all system label colors, as Glass is, leaves the
/// launcher's foreground alone, so text keeps the system's vibrancy over the glass and the
/// hierarchical styles `.primary`, `.secondary`, and `.tertiary` mean what they always did.
/// Any other theme sets those three levels to its own text colors at the launcher's root, so a
/// view that draws in `.secondary` draws in the theme's secondary text color.
///
/// The launcher reads a theme's surface, text, accent, and divider. The rest of an appearance,
/// the message boxes, the code bracket, the go-ahead card, the incognito colors, the bars' fill
/// and the field, styled the themed panel, which is gone. Theme files keep them, and they are
/// still read and checked, so an older file reads without error.
struct PanelPalette {
    let appearance: ThemeAppearance
    let isDark: Bool
    /// True when the text levels are the system's own label colors.
    let usesSystemText: Bool
    let increasedContrast: Bool
    /// The surface kind as drawn: a glass or blur theme draws solid when glass is off.
    let surfaceKind: ThemeSurfaceKind

    init(theme: Theme, dark: Bool, increasedContrast: Bool = false, allowsGlass: Bool = true) {
        appearance = theme.appearance(dark: dark)
        isDark = theme.fixedAppearance?.isDark ?? dark
        let text = appearance.text
        usesSystemText = text.primary.isSystem && text.secondary.isSystem && text.tertiary.isSystem
        self.increasedContrast = increasedContrast
        surfaceKind = allowsGlass ? appearance.surface.kind : .solid
    }

    /// Glass, light, as the panel draws before anything else is known.
    static let standard = PanelPalette(theme: BuiltInThemes.glass, dark: false)

    // MARK: Text

    var primary: AnyShapeStyle { style(appearance.text.primary) }
    var secondary: AnyShapeStyle { style(appearance.text.secondary) }
    var tertiary: AnyShapeStyle { style(appearance.text.tertiary) }
    var primaryNSColor: NSColor { nsColor(appearance.text.primary) }
    var secondaryNSColor: NSColor { nsColor(appearance.text.secondary) }
    var accentNSColor: NSColor { nsColor(appearance.accent) }

    /// The theme's accent, or nil for the system accent, which the panel leaves to the system.
    var accentOverride: Color? {
        if case .system(.accent, 100) = appearance.accent { return nil }
        return color(appearance.accent)
    }

    // MARK: Lines

    /// The theme's divider: the launcher's edge. Increase Contrast makes it stronger.
    var divider: AnyShapeStyle { style(contrasted(appearance.divider)) }
    /// The hairlines inside the launcher, under its field and above its results: fainter than
    /// the divider.
    var inputDivider: AnyShapeStyle { style(scaled(appearance.divider, by: Self.barDividerStrength)) }
    /// How strong the bars' hairlines are, as a share of the theme's divider: for Glass the
    /// divider's 14 percent becomes 11.
    static let barDividerStrength = 0.75

    private func contrasted(_ color: ThemeColor) -> ThemeColor {
        guard increasedContrast else { return color }
        return scaled(color, toOpacity: min(1, max(0.35, color.opacity * 2.5)))
    }

    // MARK: Surface

    /// The tint laid into glass or over blur.
    var surfaceTint: Color? { appearance.surface.tint.map(color) }

    var fallbackFill: Color { color(appearance.surface.fill) }

    // MARK: Colors

    /// A theme color as a style. A system label color is a hierarchical style while the
    /// theme's text is the system's, so it keeps the system's vibrancy.
    func style(_ color: ThemeColor) -> AnyShapeStyle {
        switch color {
        case .hex:
            return AnyShapeStyle(self.color(color))
        case .system(let system, let percent):
            let opacity = Double(percent) / 100
            guard usesSystemText else { return AnyShapeStyle(self.color(color)) }
            switch system {
            case .label: return opacity == 1 ? AnyShapeStyle(.primary) : AnyShapeStyle(.primary.opacity(opacity))
            case .secondaryLabel: return opacity == 1 ? AnyShapeStyle(.secondary) : AnyShapeStyle(.secondary.opacity(opacity))
            case .tertiaryLabel: return opacity == 1 ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.tertiary.opacity(opacity))
            case .accent: return AnyShapeStyle(self.color(color))
            }
        }
    }

    func color(_ color: ThemeColor) -> Color {
        Color(nsColor: nsColor(color))
    }

    func nsColor(_ color: ThemeColor) -> NSColor {
        switch color {
        case .hex(let red, let green, let blue, let alpha):
            return NSColor(srgbRed: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: CGFloat(alpha) / 255)
        case .system(let system, let percent):
            // The accent the owner picked, which stays in color while the app is inactive.
            // The panel never activates the app, so `Color.accentColor` would turn gray.
            let base: NSColor = switch system {
            case .label: .labelColor
            case .secondaryLabel: .secondaryLabelColor
            case .tertiaryLabel: .tertiaryLabelColor
            case .accent: .controlAccentColor
            }
            return percent == 100 ? base : base.withAlphaComponent(base.alphaComponent * CGFloat(percent) / 100)
        }
    }

    private func scaled(_ color: ThemeColor, by factor: Double) -> ThemeColor {
        scaled(color, toOpacity: min(1, color.opacity * factor))
    }

    private func scaled(_ color: ThemeColor, toOpacity opacity: Double) -> ThemeColor {
        color.scaled(toOpacity: opacity)
    }

}

extension EnvironmentValues {
    /// The active theme as the launcher draws it. Set at the launcher's root by
    /// `themedWithoutSurface()`. Anything that never sets it gets Glass, light.
    @Entry var panelPalette = PanelPalette.standard
}

extension View {
    /// Draws a launcher piece's surface from the theme: Liquid Glass, a frosted blur with its
    /// tint, or the solid fill, with every corner rounded at `cornerRadius`.
    func panelSurface(_ palette: PanelPalette, cornerRadius: CGFloat) -> some View {
        modifier(PanelSurface(palette: palette, shape: .rect(cornerRadius: cornerRadius, style: .continuous)))
    }

    /// Sets the hierarchical text levels and the accent to the theme's own, unless the theme
    /// uses the system's.
    func panelText(_ palette: PanelPalette) -> some View {
        modifier(PanelText(palette: palette))
    }
}

private struct PanelText: ViewModifier {
    let palette: PanelPalette

    func body(content: Content) -> some View {
        if palette.usesSystemText {
            content.tint(palette.accentOverride)
        } else {
            content
                .foregroundStyle(palette.primary, palette.secondary, palette.tertiary)
                .tint(palette.accentOverride)
        }
    }
}

private struct PanelSurface: ViewModifier {
    let palette: PanelPalette
    let shape: RoundedRectangle
    /// Within the window, for small previews over a sample backdrop, instead of behind it.
    var blursWithinWindow = false

    func body(content: Content) -> some View {
        // The content is clipped to the surface's shape too, so a fill inside it never shows
        // past a rounded corner, whether or not the window clips its layer.
        let content = content.clipShape(shape)
        switch palette.surfaceKind {
        case .glass:
            let tint = palette.surfaceTint
            content.glassEffect(tint.map { .regular.tint($0) } ?? .regular, in: shape)
        case .blur:
            content.background {
                ZStack {
                    VisualEffectBackground(dark: palette.isDark, withinWindow: blursWithinWindow)
                    if let tint = palette.surfaceTint {
                        Rectangle().fill(tint)
                    }
                }
                .clipShape(shape)
            }
        case .solid:
            content.background {
                Rectangle().fill(palette.fallbackFill)
                    .clipShape(shape)
            }
        }
    }
}

extension View {
    /// The launcher's surface for a small preview, blurring the preview's own backdrop.
    func previewSurface(_ palette: PanelPalette, cornerRadius: CGFloat) -> some View {
        modifier(PanelSurface(
            palette: palette, shape: .rect(cornerRadius: cornerRadius, style: .continuous), blursWithinWindow: true))
    }
}

/// A frosted blur of what is behind the window, for a theme with a blur surface.
struct VisualEffectBackground: NSViewRepresentable {
    let dark: Bool
    var withinWindow = false

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.state = .active
        update(view)
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        update(view)
    }

    private func update(_ view: NSVisualEffectView) {
        view.material = dark ? .hudWindow : .popover
        view.blendingMode = withinWindow ? .withinWindow : .behindWindow
        view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    }
}

/// Holds the launcher's window to a theme's only appearance, so system controls such as buttons
/// and the text field match it, and lets it follow the Mac again for a theme with both.
struct WindowAppearance: NSViewRepresentable {
    let fixed: ThemeAppearanceKind?

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        let appearance = fixed.flatMap { NSAppearance(named: $0 == .dark ? .darkAqua : .aqua) }
        DispatchQueue.main.async {
            if view.window?.appearance != appearance { view.window?.appearance = appearance }
        }
    }
}

extension PanelPalette {
    var tertiaryNSColor: NSColor { nsColor(appearance.text.tertiary) }

    /// The primary text color at a fraction of its strength, for quiet fills such as a selected
    /// row, table striping, and diff lines.
    func textTint(_ opacity: Double) -> AnyShapeStyle {
        let primary = appearance.text.primary
        switch primary {
        case .system where usesSystemText:
            return AnyShapeStyle(.primary.opacity(opacity))
        default:
            return AnyShapeStyle(color(primary).opacity(opacity))
        }
    }
}

extension View {
    /// The root of the launcher's window, which draws with the active theme and leaves the
    /// surface to each of its pieces: the palette, the text levels and accent, and the window
    /// held to a theme's only appearance.
    func themedWithoutSurface() -> some View {
        modifier(ThemedRoot())
    }
}

private struct ThemedRoot: ViewModifier {
    /// A model of its own for an offscreen render, which must not read the owner's themes
    /// folder. The app sets none, and the launcher draws from the shared model.
    @Environment(ThemeModel.self) private var injectedModel: ThemeModel?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let model = injectedModel ?? ThemeModel.shared
        let theme = model.activeTheme
        let palette = PanelPalette(
            theme: theme, dark: colorScheme == .dark, increasedContrast: contrast == .increased,
            allowsGlass: model.usesGlass && !reduceTransparency)
        content
            .alwaysAppearsActive()
            .panelText(palette)
            .environment(\.panelPalette, palette)
            .background(WindowAppearance(fixed: theme.fixedAppearance))
    }
}

extension View {
    /// Draws the views inside as they look while their window has keyboard focus, whether or
    /// not it has. The launcher looks the same when the owner clicks another app (MAC-88):
    /// SwiftUI otherwise draws controls in an unfocused window in their inactive look, with the
    /// accent and the theme's tint gone gray.
    ///
    /// It covers what SwiftUI draws from `appearsActive`. Liquid Glass reads the window's own
    /// active look instead, which `ActiveAppearancePanel` holds. Nothing in the app reads
    /// `appearsActive` for behavior, so this changes looks only.
    func alwaysAppearsActive() -> some View {
        environment(\.appearsActive, true)
    }
}
