import AppKit
import MacOSAgentCore

MainActor.assumeIsolated {
    let app = NSApplication.shared
    // A render never shows anything: no Dock icon, no menu bar, no activation. A development
    // build is in the Dock, and the release and every preview are not.
    let showsInDock = AppBuild.forThisRun().showsInDock(arguments: CommandLine.arguments)
    app.setActivationPolicy(PreviewRender.isRendering ? .prohibited : showsInDock ? .regular : .accessory)

    MainMenu.install(showsMenuBar: showsInDock)
    let arguments = CommandLine.arguments
    if arguments.contains(MCPServerCheck.argument) {
        // Starts the MCP servers in the data folder, reports to standard output and to
        // mcp-check.txt there, and quits. Only with --data-folder, so it never starts the
        // owner's own servers.
        guard arguments.contains(AgentPaths.dataFolderArgument) else {
            print("\(MCPServerCheck.argument) needs \(AgentPaths.dataFolderArgument) <folder>.")
            exit(2)
        }
        Task.detached {
            let report = await MCPServerCheck.run()
            print(report)
            try? report.write(to: AgentPaths.applicationSupport.appending(path: "mcp-check.txt"), atomically: true, encoding: .utf8)
            exit(0)
        }
        app.run()
        return
    }
    if arguments.contains("--preview-settings") || arguments.contains("--preview-panel") {
        // Previews keep their theme choices in preferences of their own, never the owner's.
        // `--preview-theme <id>` shows a theme without saving it, and `--preview-glass off`
        // shows the launcher as it draws with Use Glass off.
        // Without --data-folder, a preview reads an empty temporary themes folder, never the real one.
        let folder = arguments.contains(AgentPaths.dataFolderArgument)
            ? AgentPaths.themesFolder
            : FileManager.default.temporaryDirectory.appending(path: "mac-os-agent-preview-themes", directoryHint: .isDirectory)
        let model = ThemeModel(
            library: ThemeLibrary(folder: folder),
            preferences: ThemePreferences(suiteName: "dev.lubelski.mac-os-agent.preview"))
        if let index = arguments.firstIndex(of: "--preview-theme"), index + 1 < arguments.count {
            model.previewOverride = model.entries.first { $0.id == arguments[index + 1] }?.theme
        }
        if let index = arguments.firstIndex(of: "--preview-glass"), index + 1 < arguments.count {
            model.previewUsesGlass = arguments[index + 1] != "off"
        }
        ThemeModel.shared = model
    }
    if let index = arguments.firstIndex(of: "--preview-settings"), index + 1 < arguments.count,
       let section = SettingsSection.named(arguments[index + 1])
    {
        // A former section's name, `skills` or `actions`, opens the section that holds it now,
        // on its own kind.
        let formerFilter = SkillsAndQuickActionsFilter(formerSectionName: arguments[index + 1])
        // Shows the Settings window with a stand-in session and nothing else, for pull request
        // screenshots. Pass --data-folder too, so its files are not the real ones.
        if let index = arguments.firstIndex(of: "--appearance"), index + 1 < arguments.count {
            app.appearance = NSAppearance(named: arguments[index + 1] == "light" ? .aqua : .darkAqua)
        }
        var item: String?
        if let index = arguments.firstIndex(of: "--preview-item"), index + 1 < arguments.count {
            item = arguments[index + 1]
        }
        SettingsPreview.show(section, item: item, formerFilter: formerFilter)
        app.run()
        return
    }
    if let index = arguments.firstIndex(of: "--preview-panel"), index + 1 < arguments.count,
       let model = LauncherPreview.model(named: arguments[index + 1])
    {
        // The launcher in a stand-in state, drawn offscreen or shown without taking focus.
        if let index = arguments.firstIndex(of: "--appearance"), index + 1 < arguments.count {
            app.appearance = NSAppearance(named: arguments[index + 1] == "light" ? .aqua : .darkAqua)
        }
        let launcher = LauncherPreview.show(model)
        Timer.scheduledTimer(withTimeInterval: 4, repeats: false) { _ in
            _ = launcher
            exit(0)
        }
        app.run()
        return
    }
    if let index = arguments.firstIndex(of: "--preview-panel"), index + 1 < arguments.count,
       let goAhead = NamedAgentsPreview.goAheadWindow(named: arguments[index + 1])
    {
        // A go-ahead's whole script in its window, drawn offscreen or shown without taking focus.
        if let index = arguments.firstIndex(of: "--appearance"), index + 1 < arguments.count {
            app.appearance = NSAppearance(named: arguments[index + 1] == "light" ? .aqua : .darkAqua)
        }
        if PreviewRender.isRendering {
            PreviewRender.render(goAhead.window)
        } else {
            goAhead.window.orderFrontRegardless()
        }
        Timer.scheduledTimer(withTimeInterval: 4, repeats: false) { _ in
            _ = goAhead
            exit(0)
        }
        app.run()
        return
    }
    if let index = arguments.firstIndex(of: "--preview-panel"), index + 1 < arguments.count,
       let model = NamedAgentsPreview.aboutModel(named: arguments[index + 1])
    {
        // An agent's About window with stand-in data, drawn offscreen or shown without taking focus.
        if let index = arguments.firstIndex(of: "--appearance"), index + 1 < arguments.count {
            app.appearance = NSAppearance(named: arguments[index + 1] == "light" ? .aqua : .darkAqua)
        }
        let about = AgentAboutWindowController(model: model, remembersFrame: false)
        if PreviewRender.isRendering {
            PreviewRender.render(about.window)
        } else {
            about.window.orderFrontRegardless()
        }
        Timer.scheduledTimer(withTimeInterval: 4, repeats: false) { _ in
            _ = about
            exit(0)
        }
        app.run()
        return
    }
    if let index = arguments.firstIndex(of: StatusIconPreview.argument), index + 1 < arguments.count,
       let target = PreviewRender.target
    {
        // The menu bar icon's states, drawn into a bitmap. No window.
        let appearance = arguments.firstIndex(of: "--appearance").flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
        exit(StatusIconPreview.render(arguments[index + 1], dark: appearance != "light", to: target) ? 0 : 1)
    }
    if let index = arguments.firstIndex(of: "--preview-panel"), index + 1 < arguments.count,
       let window = ChatSurfacePreview.window(named: arguments[index + 1])
    {
        // The chat surface, drawn offscreen or shown without taking focus: its content at the
        // popover's size, or the window it breaks out into.
        if let index = arguments.firstIndex(of: "--appearance"), index + 1 < arguments.count {
            app.appearance = NSAppearance(named: arguments[index + 1] == "light" ? .aqua : .darkAqua)
        }
        if PreviewRender.isRendering {
            PreviewRender.render(window)
        } else {
            window.orderFrontRegardless()
        }
        Timer.scheduledTimer(withTimeInterval: 4, repeats: false) { _ in
            _ = window
            exit(0)
        }
        app.run()
        return
    }
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
