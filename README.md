# mac-os-agent

<img src="docs/icon.png" width="128" alt="The mac-os-agent app icon: a white bar with a text cursor in it, and a spark above, on a teal background">

An agent for this Mac that lives in the menu bar. You summon it with a hotkey, tell it what you want ("change the wallpaper to a sunset", "delete zoom"), and it acts on the system.

It is like Siri in shape, without being slow or locked down, and it keeps a visible conversation like an agent chat. It is not a coding tool.

The agent has no name of its own. The app, the repo, the bundle, and its folders are `mac-os-agent`.

## Running it

- Download the latest [release](https://github.com/structuralists/mac-os-agent/releases/latest), which updates itself, or build it.
- `scripts/bundle.sh --install` makes a development build, `mac-os-agent dev`, moves it to `~/Applications`, and launches it. It runs beside a release and shares nothing with it. It has an orange icon in the Dock, an orange Dev mark in its windows, and a filled tile in the menu bar.
- Choose "Sign in with ChatGPT" in the menu bar menu or in Settings. A development build has no sign-in. It reaches its models through [inference-gateway](https://github.com/lubelski/inference-gateway) on this Mac, which has to be running and signed in.
- Press the summon shortcut, Option-Shift-Space (Control-Option-Shift-Space in a development build) unless you change it in Settings, General, to show the launcher, and type what you want done. Click the menu bar icon to show or hide the default agent's chat. Right-click or Control-click the icon for its menu, which lists the agents.
- In the launcher, typing an app's name, or part of it, and pressing Return opens the app at once, without the model. Google Chrome, when it is running, opens a new window on the Space you are on, once you allow it the first time macOS asks. Typing an agent's name finds it like a contact. A request that matches nothing goes to the default agent's chat.
- Typing a quick action's name in the launcher and pressing Return runs it at once, without the model. A quick action is a fixed tool call, or a few, kept in `quick-actions/`. Ask the agent to "make that instant" to save one. Settings, Skills & Quick Actions lists them with your skills. [docs/quick-action-recipes.md](docs/quick-action-recipes.md) has files to copy, such as one that opens a Slack channel.
- The app ships with one agent, Mac, and you can add two more in Settings, Agents. Each has its own chat, model, instructions, memory, and tool bundles.
- Up Arrow on the field's first line recalls your earlier messages, as in a terminal. Settings, Behaviors turns it off, and has other habits from terminal coding agents.
- Delete twice quickly in an empty field starts a new episode, as `/new` does.
- Command-V with a screenshot on the clipboard, or dropping an image on a chat, attaches it to your next message, so the agent can see it. Thumbnails above the field show what is attached.
- Typing a slash in a chat lists its commands and the skills you can invoke. `/skill-name` and some text asks the agent to use that skill for the text.
- Settings opens from the menu bar menu, or with Command-comma while a chat is in front. Command-F in it searches every setting.
- Web search is off unless you choose OpenAI's hosted search or Brave Search in Settings, Core Tools. Brave needs an API key, saved there. A change takes effect at the next launch.

MCP servers go in `mcp-servers.json` in `~/Library/Application Support/mac-os-agent/`, in the `mcpServers` shape other apps use. Settings > MCP Servers shows them, and a new server's tools join at the next launch. You can ask the agent to add, remove, or turn off a server, or to turn an experiment in Settings > Experiments on or off when one is being tried. It asks before every change and never sees a server's secret values.

Settings > Appearance picks the launcher's theme. Agents' chats and the incognito window use the system's own look. Everything the agents keep (the agents in `agents.json`, each one's thread, memory, and instructions, the images you attach, skills, quick actions, themes, usage log) is in `~/Library/Application Support/mac-os-agent/`. A development build keeps its own in `mac-os-agent-dev/` beside it.

## Working on it

- `swift build` and `swift test` build the code and run the tests.
- Run only the bundle, not `swift run`. The bundle has the `Info.plist` with the app's name, identifier, and icon.
- The app icon is `Resources/AppIcon.icon`, and a development build's `Resources/AppIconDevelopment.icon`, Icon Composer files that `bundle.sh` compiles, which needs full Xcode. Its artwork is drawn by `AppIconDrawing.swift`, which has four designs and the development build's. After changing the drawing, redraw the artwork and the pictures in `docs`. A number picks another design.

  ```sh
  scripts/render-icon.sh      # the shipped design
  scripts/render-icon.sh 3    # design 3 instead
  ```
- `swift test --filter <Suite>` runs one suite, such as `LauncherNavigationTests`. A mutating call cannot go inside `#expect`, so bind its result first. Compare a `CGFloat` with `CGFloat(880)`, not a bare literal expression, or `#expect` reports equal values as different.
- `scripts/render-previews.sh --list` finds window states by their `case "name":` lines in the `*Preview.swift` files, and the chat surface's and the incognito window's in the name arrays in `ChatSurfacePreview.swift`. The launcher's states are built by `LauncherPreview` and picked in `main.swift` first. Name a state with its prefix, such as `scripts/render-previews.sh --pr <n> panel:launcher-rest`; with `--pr` the script attaches the renders to the pull request body itself.
- Rules that need no window go in `Sources/MacOSAgentCore` and are tested there. The app target draws and wires, and reads the experiments through `Experiment.<case>.isOn()`.
- An experiment is a case of `Experiment` in `Sources/MacOSAgentCore/BehaviorSettings.swift`, a toggle in `ExperimentsSettingsView` in `BehaviorsSettings.swift`, and an entry under Experiments in `planning/decided.md`. Graduating one deletes all three, every `isOn()` check of it, and the code only its off path used.
- Keys typed in the launcher's field are tested with no window: give `LauncherField.Coordinator` a plain `NSTextView` and a command, as `LauncherModelTests` does.
- `swift build --build-tests` compiles both test targets without running them. `swift test --filter MacOSAgentCoreTests` is what the release poller runs. An app test suite can run alone by its name, as in `swift test --skip-build --filter "MacOSAgentAppTests.IncognitoWindowTests\b"`, and they draw offscreen or stub `orderIn`, but the whole app target is not run on a Mac someone is using. In zsh, loop over a list of suites with `for s in ${(f)"$(…)"}`, since an unquoted variable is not split into words. Several suites run together with a pattern, as in `swift test --filter "MacOSAgentAppTests\.(StopTaskTests|TaskLinksSessionTests)"`.
- Tests that time themselves against the clock are kept out of that run, so a busy Mac does not fail a release. They are skipped unless an environment variable is set: `MAC_OS_AGENT_PERFORMANCE_TESTS=1 swift test --filter InstantActionFirstCharacterTests`.
- The agents are listed in `agents.json` in the data folder, which `AgentRoster` reads and writes. Edit it by hand with the app quit to try two agents. `AgentRoster.inMemory` makes one for tests and previews that writes nothing.
- `--preview-settings agents` shows Settings, Agents with Mac, Bob, and Jane. `--preview-item` takes dot-separated words: an agent's id (`first`, `bob`, `jane`), then `instructions` or `memory`, `bundles` and then a bundle's id (`mcp:linear`) for Bob's tool bundles, `add` for the Add Bundle sheet over them, `keyboard` to scroll the agent's pane to its shortcut, `conflict` for the recorder refusing Mac's ⌥⇧1, `taken` for a default another app holds, `one` for Mac alone, and `delete` for the sheet that asks before deleting the open agent, or the default one, as in `scripts/render-previews.sh settings:agents:bob settings:agents:one.delete`. `scripts/render-previews.sh --experiment <key> settings:<section>` renders a section with an experiment on, while one is being tried. Every other experiment is off in a Settings render.
- Each agent is built at launch by `AgentFactory` in the core library, and paired with its session by `AgentRuntime` in the app target. `AgentFolder` names an agent's own files, and `AgentPaths` the app's. The sign-in is `ModelAccount`, one for the app. A test makes a signed-in session with `AgentSession(loop: loop, account: ModelAccount(signedIn: true))`.
- Each agent's chat is in the chat surface, which `AgentChats` wires up. `panel:about-bob` renders an agent's About window, which `main.swift` picks before the chat surface's states. The launcher's states all have the stand-in agents Mac, Bob, and Jane, as the app has agents. Its agent states are `panel:launcher-agents`, `launcher-agents-unread`, `launcher-agent-bob`, `launcher-unmatched`, and `launcher-unmatched-no-agents`, with stand-in agents from `LauncherPreview.StandInAgents`. `panel:go-ahead-window-bob` draws a long script's own window. The app's menu cannot be rendered offscreen.
- Every way of showing a chat goes to the chat surface (`ChatSurfaceController`). The rule for what a request does is `ChatSurfaceRouting` in the core library, and whether the surface is shown is `ChatSurfacePresence`, tested by `swift test --filter MacOSAgentCoreTests.ChatSurface`, which walks sequences of requests between the two shapes. Never read `NSPopover.isShown` for it: a closing or dragged-away popover still says it is shown. App tests drive `AgentChats` against a controller with no anchor and no preferences (`AgentChatsHarness` in the app tests), so no popover opens and the shape stays docked; they read what it would show from its model. The popover's anchor, dismissal, drag-to-detach, and focus are tried in the installed build. Its states render with `scripts/render-previews.sh panel:popover-chat`, and `popover-working`, `popover-go-ahead`, `popover-tool-open`, `popover-fresh`, `popover-agents`, `popover-commands`, `popover-markdown`, and `popover-window`, from `ChatSurfacePreview`, which `main.swift` picks last. A popover's arrow and material do not draw offscreen, so a popover state is its content at the popover's size over the window background, and a default button draws without its accent. `popover-backdrop-bright`, `popover-backdrop-dark`, and their `-empty` variants draw it over a stand-in wallpaper under a stand-in material, to look at the text field's translucent fill. They are a stand-in: the real material blurs and has vibrancy.
- The popover's size limits and drag rule are `ChatSurfaceSize`, tested by `MacOSAgentCoreTests.ChatSurfaceSizeTests`. The drag itself is `ChatSurfacePopoverContent` and `PopoverResizeEdge` in `ChatSurface.swift`, AppKit views over the hosting view, since a popover has no resizable edge of its own. `panel:popover-resized` renders it at 600 by 700.
- Open apps from the chat's field: the rule is `ChatFieldAppCompletion` in the core library, tested by `MacOSAgentCoreTests.ChatFieldAppCompletionTests`, which also runs the instant actions' corpus of messages that must never match. The surface's side is `ChatFieldAppOpening.swift`. `panel:popover-app-match`, `-off`, `-sentence`, and `-dismissed` render it. Previews set `ChatSurfaceModel.previewOpensApps` in place of the switch, so a render never touches the preferences.
- Settings' sections, their order, and their names are `SettingsSection` in the core library, and the search over them is `SettingsSearch` beside it: one list of entries per section, each a label, a few other words, and the anchor of its group of rows in the pane. A row takes its label from its entry and is marked with `.settingsSearchMark(entry)`, and its `Section` gets `.settingsSearchGroup(entry)`, so a result scrolls there. `swift test --filter MacOSAgentCoreTests.SettingsSearchTests` checks every entry points at a section and a place, and `SettingsSearchAppTests` what a result opens.
- Settings, Skills & Quick Actions is one list over two models, `SkillsSettingsModel` and `QuickActionsSettingsModel`, which still read and change their own files. The rows, their order, the kind filter, and the count are `SkillsAndQuickActionsList` in the core library, tested by `MacOSAgentCoreTests.SkillsAndQuickActionsTests`. `--preview-settings skills-and-quick-actions` renders it with stand-in skills and quick actions. `--preview-item` takes dot-separated words: `skills` or `quick-actions` for the kind filter, `empty` for no quick actions, then a skill's or quick action's id, as in `settings:skills-and-quick-actions:quick-actions.spotify-focus`. The former names `skills` and `actions` still work, with their own kind's filter.
- `--preview-settings <section> --preview-item search-<text>` renders the results for a query, with `_` for a space (`settings:general:search-api_key`), and `reveal-<anchor>` the section scrolled to that group and its first entry's row marked (`settings:core-tools:reveal-web-search`). `general` with `brave`, `brave-saved`, or `gateway` still works and renders Core Tools or Inference, where those controls moved.
- The menu bar icon's mark is `StatusMarkDrawing` in the core library, and `StatusIcon` makes the template image. `scripts/render-previews.sh menubar:states` draws its states at 4x and as their 2x and 1x pixels enlarged, with no window.
- A `--filter` without the target's name, such as `swift test --filter SettingsTool`, also runs app suites whose names match. Prefix it, as in `MacOSAgentCoreTests.SettingsToolTests`, to stay in the core library.
- What the launcher and a chat's field open goes through `NewWindowOpener`, which tests drive with a stand-in `NewWindowSystem`, so no real app is opened or scripted. When the running app opened Chrome with no new window, Settings, Debugging says why, and so does `log show --last 5m --predicate 'subsystem == "dev.lubelski.mac-os-agent" AND category == "new-window"'`. `panel:launcher-app-chrome` draws Chrome's level.
- Previews and the app tests share stand-in apps and quick actions from `InstantActionPreview`, and stand-in conversations from `StandInConversations.StandInThread`.
- The incognito window is `IncognitoView`, beside the chat surface's `ChatSurfaceContent`, sharing its thread views and its composer, `ChatSurfaceComposer`. `IncognitoWindowController.makeModel(for:)` and `makeWindow(for:model:)` build it without showing it, and tests stub `orderIn` and `orderAway`. `panel:incognito-empty`, `panel:incognito`, `panel:incognito-closing`, and `panel:incognito-app-match` render it.
- The theme system styles only the launcher. `PanelTheme.swift` says which theme fields it reads; the rest still parse and style nothing.
- [VISION.md](VISION.md) says what the app is for and what a change is judged against.
- [docs/architecture.md](docs/architecture.md) names the parts of the app, how they connect, and what a change to the structure is judged against.
- [planning/](planning/README.md) records what has been decided, what is planned, and ideas to try later.
- [AGENTS.md](AGENTS.md) has the rules for changing this repo, including how to preview and capture the interface.

## Releases and updates

A release build updates itself with [Sparkle](https://sparkle-project.org). It checks about once a day, downloads a newer build, checks its signature, and relaunches into it. The relaunch waits while a task runs or waits for a go-ahead, while messages are queued, and while the incognito window holds a conversation. Settings, General has Update automatically and Check for Updates, and the menu bar menu and the panel's menu have Check for Updates.

```sh
scripts/release.sh 1.2.0            # build, sign, notarize, and publish v1.2.0 from main
scripts/release.sh 1.2.0 --dry-run  # build the files into build/release and publish nothing
scripts/release.sh --check          # say whether this Mac can release now, and change nothing
```

- A release is a GitHub Release with the zipped app and `appcast.xml`, the feed. Installed copies read the feed from the latest release. The one-time setup is at the top of the script.
- The version is the release tag. The build number is the commit count, which Sparkle compares, so releases are built from `main`.
- A build from `bundle.sh` alone has no feed and never updates itself.
- A release build keeps the sign-in in the login Keychain. A build from `bundle.sh` alone has no sign-in. It sends its model requests through inference-gateway, and keeps other secrets, such as a Brave Search key, in `secrets.json` in the data folder.
- Notarization uses an App Store Connect API key from `~/.appstoreconnect/notary.conf` when there is one, which works with the screen locked. Otherwise it uses the `AIMeter` notarytool profile in the Keychain, which macOS opens only while the screen is unlocked.
- The notarization login and the Sparkle signing key are shared with AI Meter and Claude FM. The public key is in `scripts/sparkle-public-key.txt`.

## License

MIT. See [LICENSE](LICENSE).
