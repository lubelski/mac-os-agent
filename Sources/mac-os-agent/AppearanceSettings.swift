import AppKit
import MacOSAgentCore
import SwiftUI

/// The Appearance section, which is about the launcher: its themes as small live previews,
/// the actions on them, and the Use Glass switch. Choosing a theme applies it to the launcher at
/// once. Agents' chats, the incognito window, and Settings itself keep the system's own look.
///
/// The themed panel's message layout, "Messages", went with the panel. Its stored value is
/// ignored, not deleted. See `ThemePreferences`.
struct AppearanceSettingsView: View {
    @Bindable var model: ThemeModel
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var deleting: ThemeEntry?

    private let columns = [GridItem(.adaptive(minimum: 168, maximum: 240), spacing: 14, alignment: .top)]

    /// The section's opening line.
    static let opening = "How the launcher looks. Agents' chats and the incognito window use the system's own look."

    var body: some View {
        ScrollViewReader { proxy in
            form
                .task {
                    try? await Task.sleep(for: .milliseconds(100))
                    if let target = model.previewScrollTarget { proxy.scrollTo(target, anchor: .top) }
                }
        }
    }

    private var form: some View {
        Form {
            Section {
                grid(model.builtInEntries)
                    .settingsSearchMark(SettingsSearchEntry.Appearance.builtInThemes)
            } header: {
                VStack(alignment: .leading, spacing: 12) {
                    Text(Self.opening)
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .textCase(nil)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(SettingsSearchEntry.Appearance.builtInThemes.label)
                }
            } footer: {
                Text("Click a theme to use it in the launcher. Built-in themes cannot be changed. Duplicate one to make your own.")
                    .foregroundStyle(.secondary)
            }
            .settingsSearchGroup(SettingsSearchEntry.Appearance.builtInThemes)

            Section {
                let own = model.ownEntries
                let readable = own.filter { $0.theme != nil }
                Group {
                    if readable.isEmpty {
                        Text("None yet. Duplicate a theme, put a theme file in the themes folder, or ask the agent to make one.")
                            .foregroundStyle(.secondary)
                    } else {
                        grid(readable)
                    }
                }
                .settingsSearchMark(SettingsSearchEntry.Appearance.yourThemes)
                ForEach(own.filter { $0.theme == nil }) { entry in
                    BrokenThemeRow(entry: entry, model: model, deleting: $deleting)
                }
            } header: {
                Text(SettingsSearchEntry.Appearance.yourThemes.label)
            } footer: {
                Text("Each theme is a JSON file in the themes folder in Application Support. A new or changed file shows here and in the launcher straight away.")
                    .foregroundStyle(.secondary)
            }
            .settingsSearchGroup(SettingsSearchEntry.Appearance.yourThemes)

            Section {
                HStack {
                    Button("Duplicate \(model.activeEntry?.name ?? "Theme")") { model.duplicate(model.activeID) }
                        .disabled(model.activeEntry?.theme == nil)
                    Button("Delete \(model.activeEntry?.isBuiltIn == false ? model.activeEntry!.name : "Theme")…") {
                        deleting = model.activeEntry
                    }
                    .disabled(model.activeEntry?.isBuiltIn != false)
                    Spacer()
                    Button(SettingsSearchEntry.Appearance.showThemesFolder.label) { model.revealFolder() }
                }
                .settingsSearchMark(SettingsSearchEntry.Appearance.showThemesFolder)
                if let error = model.errorMessage {
                    Text(error).font(.callout).foregroundStyle(.red)
                }
            }
            .settingsSearchGroup(SettingsSearchEntry.Appearance.showThemesFolder)

            Section {
                Toggle(SettingsSearchEntry.Appearance.useGlass.label, isOn: Binding(get: { model.usesGlass }, set: { model.setUsesGlass($0) }))
                    .settingsSearchMark(SettingsSearchEntry.Appearance.useGlass)
            } header: {
                Text("Glass")
            } footer: {
                Text(reduceTransparency
                     ? "Reduce Transparency is on in Accessibility settings, so the launcher draws every theme on its solid fill whatever this says."
                     : "When this is off, the launcher draws every theme on its solid fill, without Liquid Glass or blur. It does the same while Reduce Transparency is on in Accessibility settings.")
                    .foregroundStyle(.secondary)
            }
            // Also where `--preview-item glass` scrolls.
            .settingsSearchGroup(SettingsSearchEntry.Appearance.useGlass)
        }
        .formStyle(.grouped)
        .confirmationDialog(
            "Delete the theme \(deleting?.name ?? "")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            presenting: deleting
        ) { entry in
            Button("Delete", role: .destructive) { model.delete(entry.id) }
        } message: { entry in
            Text(entry.id == model.activeID
                 ? "Its file, \(entry.id).json, is removed, and the launcher goes back to Glass."
                 : "Its file, \(entry.id).json, is removed.")
        }
        .onAppear { model.reload() }
    }

    private func grid(_ entries: [ThemeEntry]) -> some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 16) {
            ForEach(entries) { entry in
                if let theme = entry.theme {
                    ThemeCard(
                        entry: entry, theme: theme, isActive: entry.id == model.activeID,
                        allowsGlass: model.usesGlass && !reduceTransparency,
                        select: { model.select(entry.id) })
                    .contextMenu {
                        Button("Use in the Launcher") { model.select(entry.id) }
                        Button("Duplicate") { model.duplicate(entry.id) }
                        if !entry.isBuiltIn {
                            Button("Show in Finder") { model.revealFile(entry) }
                            Divider()
                            Button("Delete…") { deleting = entry }
                        }
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }
}

/// A theme file that could not be read, with its problem, as a broken skill is shown.
private struct BrokenThemeRow: View {
    let entry: ThemeEntry
    let model: ThemeModel
    @Binding var deleting: ThemeEntry?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "\(entry.id).json")
                Text(entry.problem ?? "")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button("Show in Finder") { model.revealFile(entry) }
            Button("Delete…") { deleting = entry }
        }
        .accessibilityElement(children: .combine)
    }
}

/// One theme in the chooser: a live preview and its name. The active one has a ring in the
/// accent color. The name keeps one weight whether or not it is chosen.
private struct ThemeCard: View {
    let entry: ThemeEntry
    let theme: Theme
    let isActive: Bool
    let allowsGlass: Bool
    let select: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button(action: select) {
            VStack(alignment: .leading, spacing: 6) {
                ThemeSample(theme: theme, dark: colorScheme == .dark, allowsGlass: allowsGlass)
                    .overlay {
                        RoundedRectangle(cornerRadius: ThemeSample.cornerRadius + 3, style: .continuous)
                            .strokeBorder(isActive ? AnyShapeStyle(Color(nsColor: .controlAccentColor)) : AnyShapeStyle(.separator),
                                          lineWidth: isActive ? 2.5 : 1)
                            .padding(-3)
                    }
                HStack(spacing: 4) {
                    Text(theme.name)
                    if isActive {
                        Image(systemName: "checkmark")
                            .font(.caption)
                            .foregroundStyle(Color(nsColor: .controlAccentColor))
                            .accessibilityHidden(true)
                    }
                }
                Text(theme.fixedAppearance == nil ? "Light and dark" : theme.fixedAppearance == .dark ? "Dark only" : "Light only")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 3)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(theme.name)
        .accessibilityValue(isActive ? "In use" : "")
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .help(isActive ? "\(theme.name) is in use" : "Use \(theme.name) in the launcher")
    }
}

/// The launcher drawn small with a theme, over a small busy backdrop so glass and blur show
/// their translucency: the bar, with its field and the row of key hints under it, and the
/// results under the bar, the chosen one tinted. It is its own small view, independent of the
/// launcher's views.
struct ThemeSample: View {
    let theme: Theme
    let dark: Bool
    var allowsGlass = true
    static let cornerRadius: CGFloat = 12
    /// The launcher's pieces, in the proportion of the real ones.
    static let pieceCornerRadius: CGFloat = 6

    var body: some View {
        // Glass and blur need the window server. Drawn offscreen, an untinted glass piece comes
        // out clear, so the backdrop's lines run through the sample's text, a tinted one comes
        // out blank with none of its content, and a blur draws only its tint. So a render draws
        // each piece with the theme's own opaque fill, as the launcher's render does with Use
        // glass off.
        let palette = PanelPalette(theme: theme, dark: dark, allowsGlass: allowsGlass && !PreviewRender.isRendering)
        ZStack {
            SampleBackdrop(dark: palette.isDark)
            VStack(alignment: .leading, spacing: 5) {
                VStack(spacing: 0) {
                    Text(verbatim: "What would you like to do?")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 9)
                        .frame(height: 22)
                    Rectangle().fill(palette.inputDivider).frame(height: 1)
                    Text(verbatim: "\(Mark.up)\(Mark.down) chooses")
                        .font(.system(size: 7))
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.horizontal, 9)
                        .frame(height: 13)
                }
                .modifier(SamplePiece(palette: palette))
                VStack(spacing: 1) {
                    row("Safari", color: .blue, isSelected: true, palette: palette)
                    row("Calendar", color: .red, isSelected: false, palette: palette)
                    row("Notes", color: .yellow, isSelected: false, palette: palette)
                }
                .padding(3)
                .modifier(SamplePiece(palette: palette))
            }
            .font(.system(size: 9))
            .environment(\.panelPalette, palette)
            .panelText(palette)
            .padding(8)
        }
        .frame(height: 124)
        .clipShape(.rect(cornerRadius: Self.cornerRadius, style: .continuous))
        .environment(\.colorScheme, palette.isDark ? .dark : .light)
        .accessibilityHidden(true)
    }

    /// One result: a small square in an app icon's place, and its name.
    private func row(_ title: String, color: Color, isSelected: Bool, palette: PanelPalette) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2, style: .continuous).fill(color.opacity(0.85)).frame(width: 9, height: 9)
            Text(verbatim: title)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 5)
        .frame(height: 15)
        .background {
            if isSelected { RoundedRectangle(cornerRadius: 4, style: .continuous).fill(palette.textTint(0.1)) }
        }
    }
}

/// One of the sample's pieces: the theme's surface and a faint edge, as a launcher piece has.
private struct SamplePiece: ViewModifier {
    let palette: PanelPalette

    func body(content: Content) -> some View {
        content
            .previewSurface(palette, cornerRadius: ThemeSample.pieceCornerRadius)
            .overlay {
                RoundedRectangle(cornerRadius: ThemeSample.pieceCornerRadius, style: .continuous)
                    .strokeBorder(palette.divider, lineWidth: 0.5)
            }
    }
}

/// A small document page with lines of text and two colored blocks, behind a sample.
private struct SampleBackdrop: View {
    let dark: Bool

    var body: some View {
        let ink: Color = dark ? .white.opacity(0.55) : .black.opacity(0.55)
        VStack(alignment: .leading, spacing: 6) {
            ForEach(0..<12, id: \.self) { line in
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 1).fill(ink).frame(width: CGFloat(60 + (line * 37) % 90), height: 3)
                    if line % 4 == 1 { RoundedRectangle(cornerRadius: 2).fill(.blue.opacity(0.75)).frame(width: 34, height: 7) }
                    if line % 5 == 3 { RoundedRectangle(cornerRadius: 2).fill(.orange.opacity(0.85)).frame(width: 26, height: 7) }
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(dark ? Color(white: 0.14) : .white)
    }
}
