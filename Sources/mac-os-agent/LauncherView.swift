import AppKit
import MacOSAgentCore
import SwiftUI

/// The launcher, drawn as separate rounded pieces loosely stacked: the bar, the results under
/// it, and each level over the results, the newest at the same place and the older ones slid
/// left under it and dimmed. Every place and size comes from `LauncherLayout`.
struct LauncherView: View {
    let model: LauncherModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let navigation = model.navigation!
        let depth = navigation.depth
        let results = navigation.levels[0]
        ZStack(alignment: .topLeading) {
            if !results.rows.isEmpty {
                let frame = LauncherLayout.resultsFrame(rows: results.rows.count)
                LauncherPanelView(
                    model: model, level: results, isTop: depth == 0, isCovered: depth > 0, numbersRows: true)
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.minX, y: frame.minY)
                    .zIndex(1)
            }
            ForEach(Array(navigation.levels.enumerated().dropFirst()), id: \.offset) { index, level in
                let frame = LauncherLayout.levelFrame(index, depth: depth, rows: level.rows.count)
                LauncherPanelView(model: model, level: level, isTop: index == depth, isCovered: index < depth)
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.minX, y: frame.minY)
                    .transition(levelTransition)
                    .zIndex(Double(1 + index))
            }
            LauncherBar(model: model)
                .frame(width: LauncherLayout.barSize.width, height: LauncherLayout.barSize.height)
                .zIndex(10)
        }
        .padding(LauncherLayout.margin)
        .frame(
            width: LauncherLayout.windowSize.width, height: LauncherLayout.windowSize.height, alignment: .topLeading)
        .animation(levelAnimation, value: depth)
    }

    /// A level slides in a short way from the right as it fades in, and back out the same way.
    private var levelTransition: AnyTransition {
        reduceMotion ? .opacity : .offset(x: LauncherMotion.slideDistance).combined(with: .opacity)
    }

    /// The pane stack's motion in Settings, so the two stacks move alike. See `PaneStackMotion`.
    private var levelAnimation: Animation {
        let motion = PaneStackMotion.standard
        return reduceMotion
            ? .easeInOut(duration: motion.reduceMotionFadeDuration)
            : .spring(duration: motion.slideDuration, bounce: motion.slideBounce)
    }
}

enum LauncherMotion {
    /// How far right a level starts as it slides in, and ends as it slides out.
    static let slideDistance: CGFloat = 140
    /// How dark a covered panel is drawn: a little lighter in light mode, where black reads
    /// stronger over a pale surface.
    static func coveredDimming(dark: Bool) -> Double { dark ? 0.5 : 0.35 }
}

/// One piece's surface: the theme's surface, a faint edge, and a shadow of its own.
private struct LauncherPiece: ViewModifier {
    var isCovered = false
    @Environment(\.panelPalette) private var palette

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: LauncherLayout.cornerRadius, style: .continuous)
        content
            .panelSurface(palette, incognito: false, cornerRadius: LauncherLayout.cornerRadius)
            .overlay {
                shape.fill(.black.opacity(isCovered ? LauncherMotion.coveredDimming(dark: palette.isDark) : 0))
                    .allowsHitTesting(false)
            }
            .overlay { shape.strokeBorder(palette.divider, lineWidth: 0.5) }
            .shadow(color: .black.opacity(0.28), radius: 16, y: 6)
    }
}

// MARK: - The bar

/// The fixed bar: the text field over a row that holds key hints at the results and the path
/// deeper. The row is always there, so the field never moves.
private struct LauncherBar: View {
    let model: LauncherModel
    @Environment(\.panelPalette) private var palette

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                PromptMark(size: 20)
                LauncherField(model: model, placeholder: "What would you like to do?", palette: palette)
            }
            .padding(.horizontal, 22)
            .frame(height: LauncherLayout.fieldRowHeight)
            PanelDivider()
            secondRow
                .padding(.horizontal, 22)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .modifier(LauncherPiece())
    }

    private var secondRow: some View {
        let navigation = model.navigation!
        return HStack(spacing: 16) {
            if navigation.depth > 0 {
                LauncherBreadcrumbs(path: navigation.breadcrumbs)
                    .layoutPriority(1)
            }
            Spacer(minLength: 0)
            Text(verbatim: LauncherHints.text(for: navigation))
                .font(.system(size: 12))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The path, app then action, the last one strongest.
private struct LauncherBreadcrumbs: View {
    let path: [String]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(path.enumerated()), id: \.offset) { index, name in
                if index > 0 {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
                Text(verbatim: name)
                    .font(.system(size: 13))
                    .foregroundStyle(index == path.count - 1 ? .primary : .secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
    }
}

/// What the keys do, for the bar's second row, in the style of the panel's own hints.
@MainActor
enum LauncherHints {
    static func text(for navigation: LauncherNavigation) -> String {
        let row = navigation.top.selectedRow
        var parts: [String] = []
        if navigation.depth == 0, navigation.top.rows.isEmpty {
            parts.append("Type an app, a quick action, or a request for the agent")
        }
        if navigation.top.rows.count > 1 { parts.append("\(Mark.up)\(Mark.down) chooses") }
        if row?.opens != nil, navigation.depth < LauncherLayout.maximumDepth { parts.append("→ shows more") }
        if let verb = row.flatMap(returnVerb) { parts.append("\(Mark.returnKey) \(verb)") }
        parts.append(navigation.depth > 0 ? "← or esc goes back" : "esc closes")
        return parts.joined(separator: "   ")
    }

    static func returnVerb(_ row: LauncherRow) -> String? {
        switch row.action {
        case .takeInstant(let candidate, _): candidate.target.actionLabel
        case .askAgent: "asks the agent"
        case .open: "opens"
        case .hide: "hides"
        case .quit: "quits"
        case .showInFinder: "shows in Finder"
        case .raise: "brings it forward"
        case .openAccessibilitySettings: "opens the setting"
        case nil: row.opens != nil ? "shows more" : nil
        }
    }
}

// MARK: - A panel of rows

private struct LauncherPanelView: View {
    let model: LauncherModel
    let level: LauncherLevel
    let isTop: Bool
    let isCovered: Bool
    /// The results show ⌘1 to ⌘9 at their right, which a level over them covers.
    var numbersRows = false

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(level.rows.enumerated()), id: \.element.id) { index, row in
                        LauncherRowView(
                            row: row, isSelected: index == level.selection,
                            shortcut: numbersRows && index < 9 ? "⌘\(index + 1)" : nil)
                            .id(row.id)
                            .contentShape(.rect)
                            .onTapGesture { if isTop { model.click(index) } }
                    }
                }
                .padding(.vertical, LauncherLayout.panelPadding)
            }
            .scrollDisabled(level.rows.count <= LauncherLayout.maximumVisibleRows)
            .scrollIndicators(.never)
            .onChange(of: level.selection) { _, selection in
                guard level.rows.indices.contains(selection) else { return }
                proxy.scrollTo(level.rows[selection].id)
            }
        }
        .modifier(LauncherPiece(isCovered: isCovered))
        .accessibilityHidden(isCovered)
    }
}

private struct LauncherRowView: View {
    let row: LauncherRow
    let isSelected: Bool
    let shortcut: String?
    @Environment(\.panelPalette) private var palette

    var body: some View {
        HStack(spacing: 10) {
            icon
                .frame(width: 24, height: 24)
            Text(verbatim: row.title)
                .font(.system(size: 14))
                .foregroundStyle(row.isNotice ? .secondary : .primary)
                .lineLimit(1)
                .layoutPriority(1)
            if let detail = row.detail {
                Text(verbatim: detail)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 8)
            if row.opens != nil {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
            if let shortcut {
                Text(verbatim: shortcut)
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
                    .frame(minWidth: 26, alignment: .trailing)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: LauncherLayout.rowHeight)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.textTint(0.1))
            }
        }
        .padding(.horizontal, 6)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder private var icon: some View {
        switch row.icon {
        case .application(let application):
            SuggestionIcon(target: .application(application), size: 24)
        case .quickAction:
            SuggestionIcon(target: .quickAction(id: row.id), size: 20)
        case .agent:
            PromptMark(size: 15)
        case .symbol(let name):
            Image(systemName: name)
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - The field

/// The bar's text field: one line, with the arrows, Return, and Escape going to the launcher.
/// → and ← move through the levels only at the text's end and start, so they still move the
/// insertion point inside the text.
struct LauncherField: NSViewRepresentable {
    let model: LauncherModel
    let placeholder: String
    let palette: PanelPalette

    static let font = NSFont.systemFont(ofSize: 22)

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = Self.font
        field.lineBreakMode = .byTruncatingHead
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.delegate = context.coordinator
        field.setAccessibilityLabel(placeholder)
        context.coordinator.field = field
        update(field)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.model = model
        update(field)
        if context.coordinator.focusRequest != model.focusRequest {
            context.coordinator.focusRequest = model.focusRequest
            DispatchQueue.main.async {
                guard field.window?.makeFirstResponder(field) == true else { return }
                // A text field selects all its text when it takes focus. The caret goes to the end.
                let end = (field.stringValue as NSString).length
                field.currentEditor()?.selectedRange = NSRange(location: end, length: 0)
            }
        }
    }

    private func update(_ field: NSTextField) {
        field.textColor = palette.primaryNSColor
        field.placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [
            .font: Self.font, .foregroundColor: palette.tertiaryNSColor,
        ])
        // A level opening or closing shows that level's own text.
        if field.stringValue != model.text {
            field.stringValue = model.text
            if let editor = field.currentEditor() {
                editor.selectedRange = NSRange(location: (model.text as NSString).length, length: 0)
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var model: LauncherModel
        weak var field: NSTextField?
        var focusRequest = -1

        init(model: LauncherModel) {
            self.model = model
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            model.type(field.stringValue)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            let selection = textView.selectedRange()
            let length = (textView.string as NSString).length
            switch selector {
            case #selector(NSResponder.moveUp(_:)), #selector(NSResponder.insertBacktab(_:)):
                return model.move(by: -1)
            case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.insertTab(_:)):
                return model.move(by: 1)
            case #selector(NSResponder.moveRight(_:)):
                guard selection.length == 0, selection.location == length else { return false }
                return model.openSelected()
            case #selector(NSResponder.moveLeft(_:)):
                guard selection.length == 0, selection.location == 0 else { return false }
                return model.goBack()
            case #selector(NSResponder.insertNewline(_:)):
                model.submit()
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                model.escape()
                return true
            default:
                return false
            }
        }
    }
}
