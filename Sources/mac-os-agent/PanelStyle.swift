import MacOSAgentCore
import SwiftUI

/// The hairline that sets the launcher's field apart from the row under it, and its results
/// from the bar. The color is the theme's divider at a fainter strength than the theme's own
/// divider, `PanelPalette.barDividerStrength`.
struct PanelDivider: View {
    @Environment(\.panelPalette) private var palette

    var body: some View {
        Rectangle()
            .fill(palette.inputDivider)
            .frame(height: 1)
            .accessibilityHidden(true)
    }
}
