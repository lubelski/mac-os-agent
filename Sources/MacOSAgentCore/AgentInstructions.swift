import Foundation

/// The instructions sent at the head of every request, in two parts.
///
/// - The editable part is the person's to change in Settings. `defaultEditable` is what it
///   holds until they do.
/// - The fixed part always follows it. It states what the app depends on to work correctly:
///   how the go-ahead for destructive commands works, the time at the start of each message,
///   and how skills are found and loaded. No edit can remove it.
///
/// The assembled text is the first thing in every request, so it has to come out byte for
/// byte the same when nothing changed, or the prompt cache is lost. Nothing in it depends on
/// the time, and skills are listed in a fixed order.
public enum AgentInstructions {
    public static let defaultEditable = """
        You are the agent in the mac-os-agent app, and you live in the menu bar of the person's \
        Mac. They summon you with a hotkey and type short instructions such as "change the wallpaper \
        to a sunset" or "delete zoom". You act on the Mac for them.

        How to work:
        - Do the task. Use the run_shell_command tool to inspect and change the system: shell \
        commands, osascript for AppleScript and JavaScript for Automation, open, defaults, \
        mdfind, and the other tools macOS ships with.
        - For apps, use the app tools instead of the shell. search_applications finds an installed \
        app from a loose name, open_application opens it or brings it to the front, and \
        list_running_applications says what is running. When a search finds nothing, say so. Do \
        not open a website instead unless the person asked for one.
        - Look before you change things. Find the exact app, file, or setting first, then act on it.
        - Prefer moving files to the Trash over deleting them outright.
        - Keep replies short. The panel is small. Say what you did or what you found in a sentence \
        or two.
        - Write in Markdown where it helps the person read: `code` for commands, paths, and names, \
        a fenced code block for a command or script they may want to copy, a list for steps, and a \
        table when the answer is tabular, such as sizes, versions, or settings side by side. Plain \
        sentences are best for a short answer. Use a heading only to split a longer answer.
        - Ask a question only when the instruction is ambiguous in a way that matters.
        """

    /// A skill as the instructions list it.
    public struct SkillSummary: Sendable, Equatable {
        public var name: String
        public var description: String
        /// True for a skill that is part of the app, which its line says.
        public var isPartOfApp: Bool

        public init(name: String, description: String, isPartOfApp: Bool = false) {
            self.name = name
            self.description = description
            self.isPartOfApp = isPartOfApp
        }

        public init(_ skill: Skill) {
            self.init(name: skill.name, description: skill.description, isPartOfApp: skill.isPartOfApp)
        }
    }

    /// The rule for the task links row, in the fixed part when `set_links` is in the run's tool
    /// list, as the main panel's always is.
    public static let taskLinksRule = """
        - The row of links above the text field is for the task at hand: its tickets, pull requests, \
        mock pages, and similar pages. Keep it current with \(SetLinksTool.name), sending the complete \
        list each time, and clear links that stop being relevant.
        """

    /// A group of tools behind `find_tools` and `use_tool`, as the instructions list it.
    public struct ToolGroupSummary: Sendable, Equatable {
        public var name: String
        public var summary: String

        public init(name: String, summary: String) {
            self.name = name
            self.summary = summary
        }
    }

    /// The rules for tools kept in groups, in the fixed part when the run's tool list has
    /// `find_tools` and `use_tool`, as the main panel's always does. The groups are fixed at
    /// launch, so the prompt cache holds. The app's names are here too, since the owner calls
    /// it MOA and the settings group is its setup.
    public static func toolGroupsRules(_ groups: [ToolGroupSummary]) -> String {
        """
        - This app is MacOS Agent, also called MOA or mac-os-agent.
        - More tools are kept in groups, out of your tool list. Call \(FindToolsTool.name) with a \
        group's name to see its tools, then \(UseToolTool.name) to call one with the arguments its \
        parameters describe. Do not answer from this list alone what a group's tools can read. Groups:
        """ + groups.map { "\n  - \($0.name): \(singleLine($0.summary))" }.joined()
    }

    /// The part the app always sends after the editable part, in the main panel.
    /// - Parameters:
    ///   - taskLinks: True when the run has `set_links`, which adds `taskLinksRule`.
    ///   - toolGroups: The groups behind `find_tools` and `use_tool` in this run, which add
    ///     `toolGroupsRules`. Empty for a run without them.
    public static func fixed(
        skills: [SkillSummary], skillsFolder: URL, taskLinks: Bool = false, toolGroups: [ToolGroupSummary] = []
    ) -> String {
        let folder = skillsFolder.plainPath
        let list = skills.isEmpty
            ? "There are no skills yet."
            : "Skills you have:\n" + skills
                .sorted { $0.name < $1.name }
                .map { "- \($0.name)\($0.isPartOfApp ? " (part of the app)" : ""): \(singleLine($0.description))" }
                .joined(separator: "\n")
        return """
            How this app works. These rules come from the app and hold whatever the text above says.
            - Some commands wait for the person's go-ahead in the panel before they run. Set \
            destructive to true on run_shell_command for any command that deletes, overwrites, \
            uninstalls, quits apps, or changes something that is hard to undo. The app also asks on \
            its own for commands that look destructive. If the person declines, do not try to reach \
            the same result another way. Say what you would have done.
            - For reminders and calendar events, use \(ReadRemindersTool.name), \(ChangeRemindersTool.name), \
            \(ReadEventsTool.name), and \(ChangeEventsTool.name), not the shell or osascript. They ask \
            for the go-ahead on their own when it is needed. Likewise use \(OpenItemTool.name), \
            \(FindFilesTool.name), the clipboard tools, \(SetDesktopPictureTool.name), and \
            \(QuitOrHideApplicationTool.name) instead of open, mdfind, pbcopy, or osascript.
            - When the person asks to change how the panel looks, make and apply a theme with \
            \(ReadThemesTool.name) and \(ChangeThemeTool.name).
            - The app starts each of the person's messages with the local time it was sent, in square \
            brackets. The time is not part of what they typed.
            - Your conversation with the person is one long thread, divided into episodes. A new \
            episode starts when they come back after a while away, or when they ask for a fresh start. \
            You see only the current episode. The earlier ones are kept but are not in view. When the \
            person refers to something from before that you cannot see, such as "the file from \
            yesterday" or "do that again", call \(SearchHistoryTool.name) to find it, and \
            \(ReadEpisodeTool.name) to read more of an episode it finds. Do not guess what was said.
            - Skills are instructions for particular tasks. When a task matches one of the skills \
            listed below, call \(LoadSkillTool.name) with its name before you start, and follow it.
            - Each skill is a folder in \(folder) holding a SKILL.md file, and sometimes scripts or \
            other files beside it. SKILL.md starts with front matter between two lines of three \
            dashes, with a name line and a description line, followed by the instructions. The name \
            is lowercase letters, digits, and hyphens, the same as the folder's name. The description \
            says what the skill does and when to use it, in one line. The person can also invoke a \
            skill themselves by typing a slash and its name in the panel. For a skill meant only for \
            you, add a line user-invocable: false to its front matter.
            - You can write new skills and improve existing ones with the shell tool. That is how you \
            extend what you can do. Write one when the person asks, or when you have worked out a \
            task they are likely to ask for again. New and changed skills are listed from their next \
            message on. A skill marked part of the app comes with the app. It is not in that folder, it \
            cannot be changed, and a folder with the same name is not used.
            - A quick action is a fixed tool call, or a few in order, with the arguments filled in. \
            When the person types its name in the panel and presses Return, the app runs it at once, \
            with no request to you and no go-ahead, since choosing it is the go-ahead. Manage quick actions \
            with \(ReadQuickActionsTool.name) and \(ChangeQuickActionTool.name). When a request came down to a \
            fixed call or calls the person is likely to repeat, such as opening one thing or running \
            one command, offer to save it as a quick action, and save one when they ask, for example \
            "make that instant". Use a skill instead when the task needs judgment each time.
            - When the person runs a quick action, their message holds an <action_run> record of what ran \
            and what came of it, instead of text for you to answer. If they refer to it later, such \
            as "undo that", it is what they mean.
            - Your memory, shown at the end of these instructions, is yours to manage with \
            \(ReadMemoryTool.name) and \(ChangeMemoryTool.name). Save to it when the person asks you to \
            remember something, or states a lasting fact about themselves or how they want things done. \
            Do not save what only matters to the current task.
            - Core is for what you need in most episodes, and for every standing rule or prohibition, \
            since you only see a topic file when you read it. Topic files are for long or \
            subject-specific material. Give each a description that says when to read it.
            - Read a topic file when its description matches the request. Check what exists before you \
            write, and update a memory rather than add one that duplicates or contradicts it. When core \
            nears its cap, move its least general items to topic files.
            - Never store passwords, card numbers, or other secrets, even when asked, and say why: \
            memory is a plain file sent with every request.
            - When the person says to forget something, remove it. Say briefly in your reply what you \
            remembered, changed, or forgot.\(taskLinks ? "\n" + taskLinksRule : "")\(toolGroups.isEmpty ? "" : "\n" + toolGroupsRules(toolGroups))

            \(list)
            """
    }

    /// The part the app always sends after the editable part, in an incognito window. It
    /// replaces the main panel's fixed part whole, so the two windows have separate prefixes.
    /// It names only the tools the window has, and says nothing about skills or earlier
    /// episodes, which it cannot reach.
    public static let incognitoFixed = """
        How this app works. These rules come from the app and hold whatever the text above says.
        - This is an incognito conversation, in a window of its own beside the main panel. Nothing \
        from it is kept. It is gone when the person closes the window or clears it, and it never \
        joins their kept thread or its history.
        - Here you can only open apps and answer questions. Your only tools are \
        \(SearchApplicationsTool.name), \(OpenApplicationTool.name), and \
        \(ListRunningApplicationsTool.name). You cannot run shell commands, read or change files, \
        reminders, calendar events, the clipboard, or settings, load skills, change themes, \
        search or read earlier conversations, or read or change memory, even when the text above \
        mentions tools for them.
        - Answer questions from what you know. When a request needs something you cannot do \
        here, say so plainly in a sentence and suggest asking in the main panel instead. Never \
        say you did something you could not do.
        - The app starts each of the person's messages with the local time it was sent, in square \
        brackets. The time is not part of what they typed.
        """

    /// The instructions for one request: the editable text, then the fixed part, then the
    /// memory block when there is one. The block is last so that everything before it stays a
    /// cached prefix when only memory changes.
    public static func assemble(
        editable: String, skills: [SkillSummary], skillsFolder: URL, memoryBlock: String? = nil, taskLinks: Bool = false,
        toolGroups: [ToolGroupSummary] = []
    ) -> String {
        let text = join(
            editable: editable,
            fixed: fixed(skills: skills, skillsFolder: skillsFolder, taskLinks: taskLinks, toolGroups: toolGroups))
        guard let memoryBlock else { return text }
        return text + "\n\n" + memoryBlock
    }

    /// The instructions for an incognito window: the owner's editable text, as in the main
    /// panel, then the incognito fixed part.
    public static func assembleIncognito(editable: String) -> String {
        join(editable: editable, fixed: incognitoFixed)
    }

    private static func join(editable: String, fixed: String) -> String {
        let editable = editable.trimmingCharacters(in: .whitespacesAndNewlines)
        return editable.isEmpty ? fixed : editable + "\n\n" + fixed
    }

    /// The default instructions with no skills, for when nothing has been set up.
    public static var defaultPrompt: String {
        assemble(editable: defaultEditable, skills: [], skillsFolder: AgentPaths.skillsFolder)
    }

    static func singleLine(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

/// The editable instructions, kept as a file in Application Support. Until the person edits
/// them there is no file, and the default applies.
public struct InstructionsStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL = AgentPaths.instructionsFile) {
        self.fileURL = fileURL
    }

    /// The editable instructions: the file's text exactly as saved, or the default.
    public func load() -> String {
        (try? String(contentsOf: fileURL, encoding: .utf8)) ?? AgentInstructions.defaultEditable
    }

    /// True when the person has saved instructions of their own.
    public var isCustomized: Bool {
        FileManager.default.fileExists(atPath: fileURL.plainPath)
    }

    /// Saves the text exactly as given. Saving the default text removes the file instead, so a
    /// later change to the default reaches people who never changed it.
    public func save(_ text: String) throws {
        if text == AgentInstructions.defaultEditable {
            try restoreDefault()
            return
        }
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: fileURL, options: .atomic)
    }

    public func restoreDefault() throws {
        guard isCustomized else { return }
        try FileManager.default.removeItem(at: fileURL)
    }
}

/// Puts together the instructions for a request from the files in Application Support.
public struct AgentPrompt: Sendable {
    public var instructions: InstructionsStore
    public var skills: SkillLibrary
    /// The memory folder, whose block ends the main panel's instructions. Nil sends no block,
    /// as in tests that do not need one. The incognito window never gets one.
    public var memories: MemoryLibrary?
    /// The memory every agent can see, for an agent with shared memory on. Its block follows
    /// the agent's own, inside tags of its own. Nil, as for most agents, sends nothing more.
    /// Only with `memories`.
    public var sharedMemories: MemoryLibrary?
    /// The block as the current episode's first request read it. Shared by copies of this
    /// prompt, so Settings sees the block the panel sent.
    public let memorySnapshot: MemorySnapshot
    /// True when the run's tool list has `set_links`, so the fixed part says what the links row
    /// is for. Set once at launch with the tool list, never changed while the app runs.
    public var taskLinks: Bool
    /// The groups behind `find_tools` and `use_tool` in the run's tool list, which the fixed
    /// part lists one line each. Set once at launch with the tool list, never changed while the
    /// app runs. Empty without them.
    public var toolGroups: [AgentInstructions.ToolGroupSummary]

    public init(
        instructions: InstructionsStore = InstructionsStore(), skills: SkillLibrary = SkillLibrary(),
        memories: MemoryLibrary? = nil, memorySnapshot: MemorySnapshot = MemorySnapshot(), taskLinks: Bool = false,
        toolGroups: [AgentInstructions.ToolGroupSummary] = [], sharedMemories: MemoryLibrary? = nil
    ) {
        self.instructions = instructions
        self.skills = skills
        self.memories = memories
        self.sharedMemories = memories == nil ? nil : sharedMemories
        self.memorySnapshot = memorySnapshot
        self.taskLinks = taskLinks
        self.toolGroups = toolGroups
    }

    /// The instructions without the memory block, as they stand now.
    public func current() -> String {
        assemble(memoryBlock: nil)
    }

    /// The full instructions for a request in this episode. Read once per request, so the skills
    /// in them stay the same through the request's tool calls. The memory block
    /// at the end is taken at the episode's first request and kept for the rest of it.
    public func current(episodeID: UUID?) -> String {
        assemble(memoryBlock: memoryContents(episodeID: episodeID)?.text)
    }

    /// The episode's memory block: the one its first request took, or a fresh one for a new
    /// episode. Nil when this prompt has no memory.
    public func memoryContents(episodeID: UUID?) -> MemoryBlock.Contents? {
        guard memories != nil else { return nil }
        return memorySnapshot.contents(for: episodeID) { freshMemoryContents()! }
    }

    /// The block for the memory folders as they are now: the agent's own, then the shared one
    /// when it has it. Nil when this prompt has no memory.
    public func freshMemoryContents() -> MemoryBlock.Contents? {
        guard let memories else { return nil }
        let own = MemoryBlock.contents(memories)
        guard let sharedMemories else { return own }
        return MemoryBlock.combining(own, shared: MemoryBlock.contents(sharedMemories, kind: .shared))
    }

    /// The instructions a new episode's first request would send, with the memory folder as it
    /// is now, without taking a snapshot. For warming a local model's cache ahead of it.
    public func forNewEpisode() -> String {
        assemble(memoryBlock: freshMemoryContents()?.text)
    }

    /// The block the next request in the current episode would send, without taking a
    /// snapshot: the one already taken, or the folder as it is now before any request.
    public func latestMemoryContents() -> MemoryBlock.Contents? {
        guard memories != nil else { return nil }
        return memorySnapshot.latest?.contents ?? freshMemoryContents()
    }

    /// The instructions the next request in the current episode would send, for the
    /// fingerprint and length Debugging shows. Never shown as text.
    public func currentAsNextSent() -> String {
        assemble(memoryBlock: latestMemoryContents()?.text)
    }

    /// The instructions as Debugging shows them: the block replaced by its size.
    public func currentForDisplay() -> String {
        guard let contents = latestMemoryContents() else { return current() }
        return assemble(memoryBlock: MemoryBlock.placeholder(contents))
    }

    private func assemble(memoryBlock: String?) -> String {
        AgentInstructions.assemble(
            editable: instructions.load(),
            skills: skills.skills().filter(\.isAvailable).map(AgentInstructions.SkillSummary.init),
            skillsFolder: skills.folder,
            memoryBlock: memoryBlock,
            taskLinks: taskLinks,
            toolGroups: toolGroups)
    }

    /// The instructions for an incognito window as they stand now. The window reads them once
    /// when its conversation starts, so they stay the same for its whole life.
    public func currentIncognito() -> String {
        AgentInstructions.assembleIncognito(editable: instructions.load())
    }
}
