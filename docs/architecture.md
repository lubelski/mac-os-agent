# Architecture

`mac-os-agent` is one text field with two ways to answer it.
The instant path answers without a model: it opens an app or runs a quick action the moment the owner presses Return.
The agent loop answers with a model: it sends the conversation, runs the tools the model asks for, and repeats until the model has nothing more to do.
Every other part either feeds one of those two, shows what they did, or keeps what they need between launches.

[VISION.md](../VISION.md) names three kinds of request. The first is the instant path. The second and third are both the agent loop, with tools or without.

![The parts of mac-os-agent: the app shell holds the sign-in, builds each agent's parts, and builds the panel, the incognito window, and Settings. A session per conversation window sends Return to the instant path or the agent loop. The loop uses the prompt, the model provider, and the tools. Everything reads and changes what the agent keeps on disk.](architecture/parts.svg)

## What a change is judged against

A change fits the structure when it keeps these six things true. Each one protects something in the vision.

1. **The instant path never waits.** It runs on every keystroke, so it reads nothing from the network and nothing slow from disk. It decides from lists read ahead of time.
2. **A request starts with the same bytes as the one before it.** The tool list is built once at launch. The instructions are read once per message. The thread only grows at its end. This is what makes a reply fast, and it is why so many settings say "takes effect at the next launch."
3. **The loop knows no model API and no particular tool.** It sees `ModelProvider` and `AgentTool`. A new provider or a new tool never changes the loop.
4. **A tool reaches the owner only by asking for a go-ahead, and reaches the Mac through a seam.** A tool never draws anything. What it touches on the Mac sits behind a protocol that a test replaces.
5. **Logic lives in the core library. The app target draws and wires.** Anything with a rule in it can be tested without a window.
6. **What the agent keeps is plain files in one folder.** Settings and the agent's own tools change them through the same types, so the two can never disagree about a file's shape.

A change should be resisted when it makes the instant path wait, changes the start of a request in the middle of a run, teaches the loop about one tool or one provider, or puts a rule where only a window can exercise it.

## The parts

| Part | What it owns | Where | What it does not know |
|---|---|---|---|
| **App shell** | Launch, the menu bar icon, the summon shortcut and each agent's own shortcut, updates. It builds every other part once and passes each what it needs. It reads the roster at launch and keeps a runtime per entry in `AgentsController`, which builds, rebuilds, and takes runtimes down as Settings adds and deletes agents and changes their memory, with no relaunch. A chat window comes and goes with its agent. It goes over all of them for what is app-wide: the status icon, the Stop items, and what a relaunch into an update would cut off. `AgentChats` gives each agent a chat window of its own, and the app can show any agent's chat or send it text. The summon shortcut shows the launcher, and the menu bar icon the default agent's chat, or the launcher with no agents. | `main.swift`, `AppDelegate.swift`, `AgentsController.swift`, `SummonTriggerController.swift`, `AgentShortcutsController.swift`, `AppUpdater.swift` | How any part works inside. |
| **Panel** | The text field, the conversation, the tool call inspector, and where the window sits. Each agent's chat window is a panel, under placement names of its own, with the agent's name over its subtitle in the bar, no instant actions (the chat surface's field opens apps behind its own experiment, below), no lines for apps opened or quick actions run, and ⓘ for the agent's About window (`AgentAboutWindow.swift`). With "Chats open in" set to the drawer, `AgentChats` shows one agent's chat at a time, with the drawer of agents (`ChatDrawer.swift`) as a child window down its left side. A shell script's go-ahead in a chat offers its whole script in a window of its own (`GoAheadScriptWindow.swift`). The launcher on the summon shortcut: a bar with stacked panels that opens apps, acts on them, lists agents as contacts, and sends a request to an agent's chat through `LauncherAgentActions`, which `AgentChats` gives it. | `SummonPanel.swift`, `SummonView.swift`, `InputField.swift`, the `Panel*` and `*View` files, the `Launcher*` files, and `Launcher/` in the core library for the launcher's rules and its seam to running apps | The model, the tools, and the files. It draws a session. |
| **Chat surface**, being tried behind Chat in a menu bar popover | One agent's chat at a time, docked as an `NSPopover` under the menu bar icon or broken out into an ordinary titled window, with one content view for both. While the switch is on, `AgentChats` sends every request to show a chat here instead of to the agent's chat window: the menu bar icon, each agent's shortcut, the menu's agent rows, and the launcher's sends. What a request does, given the shape, whether the surface is shown, and which agent it shows, is `ChatSurfaceRouting` in the core library. Whether it is shown is `ChatSurfacePresence`, also there, kept from the controller's own calls and the delegates' and never asked of the `NSPopover`, and each showing gets a new popover. The popover resizes by its bottom edge and corners within `ChatSurfaceSize`'s limits. `ChatSurfaceMemory` keeps the shape, the last agent, and the popover's size. Its thread is drawn by native views beside the panel's (`NativeThreadViews.swift`) over the same session and `Transcript` rows, with system text styles, semantic colors, and system controls, and nothing from the theme system. It shares the panel's text field (`InputField`) for its keys, which reads the palette from the environment; the surface sets none, so the field gets the default, the system's label colors and accent. With Open apps from the chat's field on, the field completes an app's name and Return opens it through `InstantActions` with no model request, by `ChatFieldAppCompletion`'s rule (`ChatFieldAppOpening.swift`); with it off, the surface never matches a draft. | `ChatSurface.swift`, `ChatSurfaceView.swift`, `NativeThreadViews.swift`, and `ChatSurfaceRouting.swift`, `ChatSurfacePresence.swift`, `ChatSurfaceSize.swift`, and `InstantActions/ChatFieldAppCompletion.swift` in the core library | The theme, the message layout, and "Use glass". The loop and the tools: it draws a session. |
| **Incognito window** | A panel over a conversation held in memory, beside the default agent's chat, on that agent's model and edited instructions. It is the one window that still matches apps and quick actions as you type. | `IncognitoWindow.swift` | Nothing an agent keeps. It gets its own loop, its own store, and three tools. |
| **Session** | One conversation window's state: what Return does, the running task, the go-ahead card, the queue. One per agent, and one for the incognito window. | `AgentSession.swift` | How a reply is produced. It calls the loop and listens to its events. The sign-in, which it reads from the account. |
| **Instant path** | Matching the draft to an app or a quick action, and ranking by what the owner picked before. Opening the app, with Google Chrome as a new window on the current Space (`NewWindowOpener`). | `InstantActions/`, `Applications/ApplicationMatcher.swift`, `Applications/NewWindowOpener.swift`, `InstantActionsModel.swift` | The model. |
| **Agent loop** | One instruction from start to finish, every write to the thread, and keeping a message's images before the line that points to them. | `AgentLoop.swift`, `ThreadStore.swift`, `Episodes.swift`, `Images/ImageStorage.swift` | Any provider's API, any tool's purpose, and the window. |
| **Prompt** | The instructions at the head of a request, and the skills: the owner's, in the skills folder, and the ones that are part of the app. | `AgentInstructions.swift`, `Skills.swift`, `AppSkills.swift`, `Memory/MemoryBlock.swift` | The conversation. |
| **Model provider** | Turning a request into one provider's API call and its stream back into events. The ChatGPT sign-in's exchanges with OpenAI. | `ModelProvider.swift`, `OpenAI/`, `Ollama/` | Tools' behavior and the thread's storage. |
| **Tools** | Everything the agent can do, each as one `AgentTool`. | `AgentTool.swift`, `ToolRegistry.swift`, and a folder per family: `Applications/`, `System/`, `PersonalData/`, `Memory/`, `Themes/`, `QuickActions/`, `WebSearch/`, `ToolGroups/`, `MCP/`, `Scripts/` | The window and the model. |
| **Settings window** | Showing and changing what the agent keeps and how this run is set up, and finding any setting by searching. An Agents section adds, changes, and deletes agents through `AgentsControl`, the app's small surface for what needs more than a roster edit, and each agent's pane holds its instructions and memory. Skills and quick actions share one list, whose rule is `SkillsAndQuickActionsList` in the core library, while each kind keeps its own model and detail. The sections and the search's index of every setting, `SettingsSection` and `SettingsSearch`, are in the core library, and each pane's rows take their labels from the index. | `SettingsWindow.swift`, `SettingsOneStack.swift`, `SettingsSearchViews.swift`, the `*Settings.swift` files | Nothing of its own. It uses the same library types the tools use. |
| **Agent** | One agent: its definition (a stable id, a name, a subtitle), its folder of its own files, and the factory that builds its prompt, thread, tools, provider, and loop from that folder and the parts every agent shares. The roster lists the agents in order, each with its model, thinking, and memory switch, and says which is the default, and has the changes Settings makes: add, rename, remove with the next default chosen. An agent with memory off has no memory library, so no memory block and no memory tools. With the Named agents experiment on, an agent also has tool bundles (`ToolBundles`): the app's tools grouped into a few bundles and one per MCP server, each on, off, narrowed to some tools, or removed, with a bundle that has no record on. And a shared memory switch, which adds the one shared memory folder to its own, in a second block and through the memory tools' `memory` argument. Deleting an agent moves the files it owns (`AgentFolder.ownedItems`) to the Trash as one folder named for it. Each provider reads its agent's model and thinking from the roster at every request. In the app target, a runtime pairs an agent's parts with its session, and every session shares one copy of the instant actions and the skill commands. | `Agents/` (`AgentDefinition`, `AgentFolder`, `AgentFactory`, `AgentRoster`, `AgentRosterChanges`, `AgentsPaneStack`, `ToolBundles`, `AgentShortcuts`), and `AgentRuntime.swift` in the app target | The windows, and every other agent. |
| **Account** | The sign-in, whether this Mac keeps a registration, the account's model list, and what the model pickers offer. One for the app: every session, Settings, and the menu bar menu read it, so a sign-in reaches them all at once. | `ModelAccount.swift` | The agents and the windows. It opens the browser and shows an alert through closures the app sets. |
| **What the agent keeps** | The thread, attached images, memory, skills, quick actions, themes, MCP files, the usage log, preferences, secrets. | `AgentPaths.swift`, `SecretStorage.swift`, `Images/`, each library type | Who is reading it. |

Paths under **Where** are in `Sources/mac-os-agent/` for the first five rows and the Settings window, and in `Sources/MacOSAgentCore/` for the rest, except `AgentRuntime.swift` and the `ChatSurface` files named as in the core library. `InstantActionsModel.swift` is the instant path's one file in the app target. The Settings window borrows one set of views from the panel: History shows a command with the tool call inspector's facts, input, and output (`ToolInspectorView.swift`), read from the thread by `HistoryPanes`.

### Four ways a capability reaches the agent

These are easy to confuse, and each new capability has to pick one.

- **A built-in tool** is in the tool list of every request. It costs the prompt its description and schema every time. Use it for what the agent does often.
- **A tool in a group** is left out of the list. The instructions name the group in one line, and the model reaches the tool through `find_tools` and `use_tool`. Use it for what the agent does rarely. See `ToolGroups/OnDemandTools.swift`.
- **An MCP server's tool** comes from a program the owner listed in `mcp-servers.json`. It joins the list at launch from a cached copy, so launch never waits for a server.
- **A skill** is prose the model reads, in a folder the agent can write to. A **quick action** is data the app runs, with no model. A skill teaches. A quick action repeats. A skill can also be **part of the app** (`AppSkills`): the same to the model, but it ships in the app and nothing in the skills folder can change it. Use one for guidance the app depends on that the owner should not edit, such as how to file an issue about the app. Its name and description join the skills list in the instructions, so adding or changing one changes the start of every request, once, at the update that ships it.

## What Return does

![What Return does: the session first checks for an instant match, then for one of the app's slash commands, and otherwise hands the message to the agent loop, which appends it to the thread, builds the request, streams the reply, and runs tools until a reply asks for none.](architecture/return.svg)

Three details the picture leaves out:

- A quick action's steps run through the loop's own tool runner (`AgentLoop.runQuickAction`), with every go-ahead already given, since the owner chose the action from a list. So the instant path and the loop share one way of running a tool and one way of writing to the thread.
- The task belongs to the session, not to the window. Hiding the panel does not stop it.
- When a task is stopped, every call the model made still gets a result before the loop returns. The thread is always valid input for the next request.

## What a request is made of

![A request is the tool list, the instructions, and the current episode. The tool list is built once at launch. The instructions are read at each message, and the memory block at their end is taken once per episode. The episode only grows at its end.](architecture/request.svg)

Rule 2 above is the one that shapes the most code, so here is when each thing is read.

| When | What | Why then |
|---|---|---|
| Once, at launch, and when an agent is added or its memory switches or bundles change | Each agent's tool list, the same list for every agent over that agent's own thread, memory, and task links, less the memory tools for an agent with memory off: built-in tools, `set_links`, `find_tools` and `use_tool` with the settings group, MCP tools from their cache, `run_script`. Which web search is on. | A change would move every byte after it in the request. |
| Once per episode | The memory block at the end of the instructions. | The agent changes memory while it works. The block it started with has to hold for the episode. |
| Once per message | The editable instructions and the list of skills, including the skills that are part of the app, whose lines are fixed in the build. | An edit should apply soon, and never in the middle of a turn. |
| Once per image, per episode | An attached image's bytes, made once when it was attached, read from its file the first time a request carries it. | The same image has to be the same bytes in every request of its episode. |
| Every time | Quick actions, themes, the list of apps, Settings switches that only change how the panel behaves. | None of these is in the request. |

A new feature that changes the tool list or the instructions is read at launch. One that does not can be live.

## Where things are kept

| Kept in | What | Rule |
|---|---|---|
| The data folder, `~/Library/Application Support/mac-os-agent/` | The roster, `agents.json`: the agents in order, each one's name, subtitle, model, thinking, memory switches, and tool bundles, and which is the default. Each agent's own files, which `AgentFolder` names: the thread and its search index, memory and its journal, task links, the edited instructions. The first agent's are at the top of the folder, where they always were, and any other agent's are in `agents/<id>/`. Shared by every agent: the shared memory, `memory-shared/`, which an agent with its switch on reads and adds to, the images attached to messages (`images/`, one file each, named by the hash of its bytes), skills, quick actions, themes, the MCP files, the usage log. | Plain files. The thread and the journal are only ever added to. The thread points to an image's file and never holds its bytes. `--data-folder` points a run at another folder. |
| Preferences | The summon shortcut, behaviors, experiments, web search, the active theme, the message layout, the episode timeout. | Small choices with no content in them. |
| Secrets | The sign-in and API keys. | The Keychain in a release build, `secrets.json` in the data folder otherwise. See `SecretStorage`. Never in the preferences and never logged. |
| Memory only | An incognito conversation and its images, the access token, the message queue, the problem log. | Gone when the window closes or the app quits. |

## Where the code does not match this yet

This section is the point of the exercise. Each item is something the picture above states more cleanly than the code does. None is a bug. Each is a place where the next change has to guess, so each needs a decision: fix the code, or change the picture.

1. **The core library is two things.** It holds the agent (the loop, the tools, the stores) and it holds the panel's rules (`PanelGeometry`, `PanelSlide`, `PanelLayering`, `PaneStack`, `SettingsPaneStack`, `SettingsSearch`, `Transcript`, `Markdown`, `CodeHighlighting`, `ToolOutputFormat`, `Themes/`, `SummonTrigger`, `AppIconDrawing`). The rule in use is "can be tested without a window," not "is part of the agent." 48 of its 108 files sit at the top level with no folder to say which they are.
2. **The session holds rules, and it is in the app target.** `AgentSession.swift` is 1,031 lines. It decides what Return does, runs quick actions, keeps the queue, and writes the status lines after a task. By rule 5 those belong in the core library. It also carries about 8 properties that exist only for previews.
3. **One provider does three jobs.** `ModelProvider` is the seam, and `OpenAIResponsesProvider` is the only type behind it. It sends to OpenAI, to Ollama, and through inference-gateway, choosing by the model's id and the build. `Ollama/` holds a model list and no provider. `ModelAccess`, which is about every provider, is in `OpenAI/InferenceGateway.swift`.
4. **"Built once and passed in" has holes.** Preferences are read through statics in core files, such as `HarnessBehavior.recallEarlierMessages.isOn()`, from wherever the value is wanted. `EventKitStore.shared`, `ThemeModel.shared`, and `KeepOnTopSetting.shared` are reached directly.
5. **"Read at launch" is a habit, not a type.** Each feature that must be fixed for the run says so in a comment and captures its own value: `WebSearchContext(launched:)`, `AgentPrompt.taskLinks`, `AgentPrompt.toolGroups`. Nothing holds "this run's setup" in one place, so nothing stops the next feature from reading its switch live and breaking rule 2.
6. **Incognito is a second set of parts and also a flag.** The loop, store, tools, and instructions are separate objects, which is the clean half. The session and the views also branch on `isIncognito` in 6 files.
7. **The loop knows two things that are not the loop.** `runQuickAction` and `logAppOpening` are extensions on `AgentLoop`, in `QuickActions/` and `InstantActions/`. They are there because the loop is the only thing allowed to write to the thread and run a tool. That suggests a smaller part inside the loop, "write to the thread and run a tool," which the loop and the instant path would both use.
8. **Preview code lives beside the code it previews.** `PanelPreview.swift` and four more preview files are in the app target, and `main.swift` spends most of its length on preview arguments.
9. **Some app-wide parts still hang off one agent.** The launcher runs its apps and quick actions through the default agent's session, which keeps them in that agent's thread. Settings shows the launch agent's tools, and History and Debugging follow the default agent. Every agent's session holds the one instant actions model the launcher matches with, though a chat never matches a draft, so only the incognito window, with its own copy, matches as you type. Each is a choice that holds while the launcher is where apps and quick actions start.

## Keeping this true

This file describes the top level only. It should change when a part is added, removed, or given a new job, and not otherwise. `planning/decided.md` records how each feature behaves.

The diagrams are hand-written SVG in `docs/architecture/`. Edit the file, then look at it before committing. `qlmanage -t -s 1400 -o <folder> <file.svg>` draws one to a PNG without opening a window.
