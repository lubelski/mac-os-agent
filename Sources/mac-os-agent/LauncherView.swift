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
                    model: model, level: results, isTop: depth == 0, isCovered: depth > 0,
                    focus: navigation.focus, numbersRows: true)
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.minX, y: frame.minY)
                    .zIndex(1)
            }
            ForEach(Array(navigation.levels.enumerated().dropFirst()), id: \.offset) { index, level in
                let frame = LauncherLayout.levelFrame(index, depth: depth, rows: level.rows.count, hasHeader: level.header != nil)
                LauncherPanelView(
                    model: model, level: level, isTop: index == depth, isCovered: index < depth,
                    focus: navigation.focus)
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
    }

    /// A level slides in a short way from the right as it fades in, and back out the same way.
    /// The model animates the changes that open and close levels, and starting over is not
    /// animated, so a level only slides when the owner moves through the levels.
    private var levelTransition: AnyTransition {
        reduceMotion ? .opacity : .offset(x: LauncherMotion.slideDistance).combined(with: .opacity)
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
            LauncherField(
                model: model, placeholder: model.navigation.placeholder ?? "What would you like to do?", palette: palette,
                showsCaret: model.navigation.focus == .field)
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
    /// The keys for where focus is. In the field: ↓ to reach the list, and what Return does with
    /// the default row. In the list: the arrows, which move through the rows and the levels.
    static func text(for navigation: LauncherNavigation) -> String {
        let row = navigation.top.selectedRow
        let deeper = navigation.depth > 0
        var parts: [String] = []
        switch navigation.focus {
        case .field:
            if navigation.depth == 0, navigation.top.rows.isEmpty {
                parts.append("Type an app, a quick action, or a request for the agent")
            }
            if !navigation.top.rows.isEmpty { parts.append("\(Mark.down) or tab moves to the list") }
            if let verb = row.flatMap({ returnVerb($0, in: navigation) }) { parts.append("\(Mark.returnKey) \(verb)") }
            parts.append(deeper ? "esc goes back" : "esc closes")
        case .list:
            parts.append("\(Mark.up)\(Mark.down) chooses")
            if row?.opens != nil, navigation.depth < LauncherLayout.maximumDepth { parts.append("→ shows more") }
            if let verb = row.flatMap({ returnVerb($0, in: navigation) }) { parts.append("\(Mark.returnKey) \(verb)") }
            parts.append(deeper ? "← or esc goes back" : "esc closes")
        }
        return parts.joined(separator: "   ")
    }

    static func returnVerb(_ row: LauncherRow, in navigation: LauncherNavigation? = nil) -> String? {
        let name = { (id: String) in navigation?.agent(id)?.name ?? "the agent" }
        return switch row.action {
        case .takeInstant(let candidate, _): candidate.target.actionLabel
        case .askAgent: "asks the agent"
        case .open: "opens"
        case .hide: "hides"
        case .quit: "quits"
        case .showInFinder: "shows in Finder"
        case .raise, .bringToFront: "brings it forward"
        case .openAccessibilitySettings: "opens the setting"
        case .openChat(let id): "opens \(navigation?.agent(id)?.possessive ?? "the agent's") chat"
        case .sendToAgent(_, let id): "sends to \(name(id))"
        case .sendClipboard: "sends the clipboard"
        case .sendFile: "chooses a file"
        case .showAbout: "shows About"
        case .openAgentSettings, .addAgent: "opens Settings"
        case .searchWeb: "searches the web"
        case .searchWikipedia: "searches Wikipedia"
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
    /// Where focus is, which decides how the top panel marks its selected row.
    var focus = LauncherFocus.list
    /// The results show ⌘1 to ⌘9 at their right, which a level over them covers.
    var numbersRows = false

    /// The top panel marks its row as focused only with focus in the list, and as the default
    /// with focus in the field. A covered panel marks the row it opened, the way back.
    private var selectedMark: LauncherRowMark {
        isTop && focus == .field ? .default : .selected
    }

    var body: some View {
        VStack(spacing: 0) {
            if let header = level.header {
                LauncherLevelHeader(header: header)
            }
            rows
        }
        .modifier(LauncherPiece(isCovered: isCovered))
        .accessibilityHidden(isCovered)
    }

    private var rows: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(level.rows.enumerated()), id: \.element.id) { index, row in
                        LauncherRowView(
                            row: row, mark: index == level.selection ? selectedMark : .none,
                            shortcut: numbersRows && index < 9 ? "⌘\(index + 1)" : nil)
                            .id(row.id)
                            .contentShape(.rect)
                            .onTapGesture { if isTop { model.click(index) } }
                    }
                }
                .padding(.vertical, LauncherLayout.panelPadding)
            }
            .scrollDisabled(level.rows.count <= LauncherLayout.maximumVisibleRows - (level.header == nil ? 0 : 2))
            .scrollIndicators(.never)
            .onChange(of: level.selection) { _, selection in
                guard level.rows.indices.contains(selection) else { return }
                proxy.scrollTo(level.rows[selection].id)
            }
        }
    }
}

/// A level's name over its quiet line, such as an agent's subtitle and status, above a hairline.
private struct LauncherLevelHeader: View {
    let header: LauncherLevel.Header

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: header.title)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                if !header.subtitle.isEmpty {
                    Text(verbatim: header.subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            PanelDivider()
        }
        .frame(height: LauncherLayout.levelHeaderHeight)
        .accessibilityElement(children: .combine)
    }
}

private struct LauncherRowView: View {
    let row: LauncherRow
    let mark: LauncherRowMark
    private var isSelected: Bool { mark != .none }
    let shortcut: String?
    @Environment(\.panelPalette) private var palette

    var body: some View {
        HStack(spacing: 10) {
            icon
                .frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: row.title)
                    .font(.system(size: 14))
                    .foregroundStyle(row.isNotice ? .secondary : .primary)
                    .lineLimit(1)
                if let subtitle = row.subtitle, !subtitle.isEmpty {
                    Text(verbatim: subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .layoutPriority(1)
            if let detail = row.detail {
                Text(verbatim: detail)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 8)
            if let badge = row.badge, badge > 0 {
                LauncherBadge(count: badge)
            }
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
            let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
            switch mark {
            case .selected: shape.fill(palette.textTint(0.1))
            case .default: shape.strokeBorder(palette.textTint(0.22), lineWidth: 1)
            case .none: EmptyView()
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

/// A small count, such as an agent's unread replies, in the accent, before the ›.
private struct LauncherBadge: View {
    let count: Int

    var body: some View {
        Text(verbatim: count > 99 ? "99+" : "\(count)")
            .font(.system(size: 11, weight: .semibold).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .frame(minWidth: 18, minHeight: 18)
            .background(Color.accentColor, in: .capsule)
            .accessibilityLabel(count == 1 ? "1 unread reply" : "\(count) unread replies")
    }
}

/// How a row is marked.
enum LauncherRowMark: Equatable {
    case none
    /// The row Return runs while focus is in the field: an outline, so it reads as the default
    /// and not as where focus is.
    case `default`
    /// The row focus is on, in the list, and the row a covered panel opened: a fill.
    case selected
}

// MARK: - The field

/// The bar's text field: one line, with the arrows, Return, and Escape going to the launcher.
/// With focus in the field, ← and → move the insertion point. With focus in the list, the caret
/// is hidden and they move through the levels. See `LauncherFocus`.
struct LauncherField: NSViewRepresentable {
    let model: LauncherModel
    let placeholder: String
    let palette: PanelPalette
    /// False with focus in the list: the field keeps its text and keyboard focus, so typing still
    /// lands in it, but draws no caret.
    var showsCaret = true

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
        if let editor = field.currentEditor() as? NSTextView {
            let caret = showsCaret ? palette.primaryNSColor : NSColor.clear
            if editor.insertionPointColor != caret {
                editor.insertionPointColor = caret
                editor.updateInsertionPointStateAndRestartTimer(true)
            }
        }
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
            switch selector {
            case #selector(NSResponder.moveUp(_:)):
                // In a one-line field ↑ would only jump the caret to the start.
                model.move(by: -1)
                return true
            case #selector(NSResponder.insertBacktab(_:)):
                return model.move(by: -1)
            case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.insertTab(_:)):
                return model.move(by: 1)
            case #selector(NSResponder.moveRight(_:)):
                return model.arrowRight()
            case #selector(NSResponder.moveLeft(_:)):
                return model.arrowLeft()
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
