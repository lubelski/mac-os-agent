import AppKit
import MacOSAgentCore
import Observation

/// The state of one conversation window while it works: its history, the running task, and
/// the sign-in. The task belongs to this object, not to the window, so hiding the main panel
/// never stops it.
///
/// There are two kinds, one per window:
/// - The main panel's session runs on the kept thread. It keeps track of episodes: when the
///   panel comes up after the current episode has timed out, or after `/new`, it starts a
///   fresh page, and the owner's next message starts a new episode.
/// - The incognito window's session runs on a loop of its own over a store held only in
///   memory, with the incognito tools and instructions. It has no episode timeout. `/new` and
///   Clear start its conversation over, and closing the window drops the session and
///   everything in it.
@MainActor
@Observable
final class AgentSession {
    enum SignInState: Equatable {
        case signedOut
        case signingIn
        case signedIn
    }

    enum Kind: Equatable {
        /// The main panel, on the kept thread.
        case kept
        /// The incognito window, held in memory only.
        case incognito
    }

    /// What the owner asked to do with an incognito conversation.
    enum Discard: Equatable {
        /// Close the window, which discards the conversation.
        case close
        /// Discard the conversation and keep the window open on a fresh one.
        case clear
    }

    let kind: Kind
    /// The conversation's history.
    private(set) var transcript = Transcript()
    private(set) var streamingText = ""
    private(set) var isRunning = false
    private(set) var pendingConfirmation: ConfirmationRequest?
    private(set) var signInState: SignInState = .signedOut
    /// True when this Mac keeps a registration with OpenAI, signed in or not, so a sign-in
    /// reuses it. Settings then offers to register a different account instead.
    private(set) var hasRegistration = false
    /// The signed-in account's own model list, or nil until it has been read, when signed out,
    /// and when reading it failed. The pickers fall back to `OpenAIModel.all`.
    private(set) var accountModels: [OpenAIModel]?
    /// Changes every time the window is shown, so the text field takes focus again.
    private(set) var focusRequest = 0
    /// Changes each time an incognito conversation is discarded and started over, so the
    /// history and the inspector let go of the old one.
    private(set) var conversation = 0
    /// A close or clear asked for while a task runs, waiting for the owner to confirm it.
    private(set) var pendingDiscard: Discard?
    var draft = "" {
        didSet {
            syncInstantActionMode()
            instantActions.draftChanged(instantActionDraft)
            if draft != oldValue { draftChangedForHint() }
            suggestionListFollowsDraft()
        }
    }
    /// The images attached to the next message, reduced and encoded already, in the order they
    /// were attached. They show as thumbnails above the text field. See `AttachmentRow`.
    private(set) var attachments: [PreparedImage] = [] {
        didSet {
            guard attachments != oldValue else { return }
            attachmentNotice = nil
            // With an image attached, Return sends to the agent, so no instant action is offered.
            instantActions.draftChanged(instantActionDraft)
            suggestionListFollowsDraft()
        }
    }
    /// A line in the row of attached images: why an image was not attached, or that the
    /// model cannot read images. It goes when the images change.
    private(set) var attachmentNotice: String?
    /// Whether the model the next reply goes to reads images: true, false, or nil when it is not
    /// known. Set by the app from the model setting and what Ollama says. See `ImageInput`.
    @ObservationIgnored var imageInputSupported: () -> Bool? = { true }
    /// For previews: draws the attached images' remove controls as if the pointer were over them.
    @ObservationIgnored var previewRevealsAttachmentControls = false
    /// For previews: where the conversation's images are read when there is no loop.
    @ObservationIgnored var previewImages: (any ImageStorage)?

    /// What the instant actions match: the draft, or nothing while an image is attached.
    private var instantActionDraft: String { attachments.isEmpty ? draft : "" }
    /// The skills the main panel offers as slash commands, kept live. Nil in the incognito
    /// window, which has no skills, and where nothing set one up.
    var skillCommands: SkillCommandsModel?
    /// Which of the listed commands Return or Tab completes.
    private(set) var hintSelection = 0
    /// The draft the owner dismissed the command list for with Escape. It stays dismissed while
    /// they keep typing after it.
    private(set) var dismissedHintDraft: String?
    /// The skill commands as they were when the running task started, to tell afterwards which
    /// ones it added or changed.
    @ObservationIgnored private var menuAtTaskStart: SlashCommandMenu?
    /// The quick actions as they were when the running task started, to tell afterwards which
    /// ones it added or changed.
    @ObservationIgnored private var quickActionsAtTaskStart: [QuickActionEntry]?
    /// The memory folder the main panel's agent reads and writes. Nil in the incognito window,
    /// which keeps nothing.
    @ObservationIgnored var memories: MemoryLibrary?
    /// How long the memory journal was when the running task started, to tell afterwards what
    /// the task remembered, changed, or forgot.
    @ObservationIgnored private var memoryJournalAtTaskStart: Int?
    /// What Return does for the draft without the model, such as opening an app.
    @ObservationIgnored var instantActions = InstantActions()
    /// Set by the window: hides it the normal way, and shows it again.
    @ObservationIgnored var hidePanel: (() -> Void)?
    @ObservationIgnored var showPanel: (() -> Void)?
    /// Set by the app on the main panel's session: opens the incognito window, or brings it
    /// forward when it is open. `/incognito` calls it.
    @ObservationIgnored var openIncognito: (() -> Void)?
    /// Set by the incognito window: takes the window away once its conversation is discarded.
    @ObservationIgnored var closeWindow: (() -> Void)?

    /// True for the incognito window's session. Nothing from it is written anywhere.
    var isIncognito: Bool { kind == .incognito }

    @ObservationIgnored var onStatusChange: (() -> Void)?
    /// Each tool's source group by name, for the inspector to show for calls stored before the
    /// group was kept with the result.
    @ObservationIgnored var toolSources: [String: String] = [:]
    /// Errors since launch, for Settings > Debugging. Message content never goes here. The
    /// incognito session has a log of its own, which nothing shows and which goes with it.
    @ObservationIgnored let problems: ProblemLog
    @ObservationIgnored private var loop: AgentLoop?
    /// Makes the loop for a new incognito conversation, over a fresh `InMemoryThreadStore`.
    @ObservationIgnored private let makeLoop: (() -> AgentLoop)?
    @ObservationIgnored private let authenticator: ChatGPTAuthenticator?
    /// Reads the account's model list. Nil without an authenticator, as in a development build,
    /// which then offers `OpenAIModel.all`.
    @ObservationIgnored private let modelCatalog: OpenAIModelCatalog?
    /// Goes up at every sign-in and sign-out, so a model list read for an earlier account is dropped.
    @ObservationIgnored private var account = 0
    /// `.gateway` in a development build, which reaches its models through inference-gateway.
    /// It starts signed in and shows no sign-in controls.
    @ObservationIgnored var modelAccess: ModelAccess = .signIn
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var confirmation: CheckedContinuation<ConfirmationAnswer, Never>?
    @ObservationIgnored private let episodeTimeout: () -> TimeInterval
    @ObservationIgnored var clock: () -> Date = { Date() }
    /// For a preview of the scrollback: the history opens at its top instead of its end.
    @ObservationIgnored var previewStartsAtTop = false
    /// For a preview of the fresh-start slot: stand-in lines that show how content lays out.
    @ObservationIgnored var previewFreshStartContent: [String]?
    /// For a preview of the hover controls: shows them all, since a capture has no pointer.
    @ObservationIgnored var previewRevealsControls = false
    /// For previews and tests: the panel with bars experiment's switch, in place of the
    /// preferences. See `panelWithBars`.
    @ObservationIgnored var forcedPanelWithBars: Bool?
    /// For previews and tests: the queue experiment's switch, in place of the preferences.
    @ObservationIgnored var forcedQueuesWhileRunning: Bool?
    /// For a preview of the panel with bars: draws the working row as if the pointer were over it.
    @ObservationIgnored var previewHoversWorkingRow = false
    /// For a preview of the panel with bars: draws queued messages as if the pointer were over them.
    @ObservationIgnored var previewHoversQueuedMessage = false
    /// The task links the row above the pill shows, with the panel with bars experiment on: the
    /// ones `set_links` kept for the current episode. See `TaskLinksRow`.
    var taskLinks: [TaskLink] = []
    /// Where `set_links` keeps them. Nil in the incognito window, and when the experiment was
    /// off at launch, so the tool is not in the run's list.
    @ObservationIgnored var taskLinkStore: TaskLinkStore?
    /// True after a fresh start in the panel, until the next message starts the episode.
    @ObservationIgnored private var startsNewEpisode = false
    /// The entries a preview session was made from, so its history can be drawn again when the
    /// panel with bars switch is forced on after it was made.
    @ObservationIgnored private var previewEntries: [ThreadEntry]?
    /// Logging an app the owner opened, with the panel with bars experiment on. A message or a
    /// quick action waits for it, so the opening is in the thread before the entry that follows.
    @ObservationIgnored private var openingLog: Task<Void, Never>?
    /// Where the switches in Settings, Behaviors and Experiments are read. Previews and tests
    /// set a stand-in suite, so they never read the owner's.
    @ObservationIgnored var preferences: UserDefaults = .standard
    /// Up and Down Arrow through the owner's earlier messages in this window.
    @ObservationIgnored private var recall = MessageRecall()
    /// Messages sent while a task ran, waiting for their turn. Held in memory only, one per
    /// window. An experiment, behind `Experiment.queueMessagesWhileRunning`.
    private(set) var queue = MessageQueue()
    /// The list under the text field, with the suggestions-in-the-field experiment on. See
    /// `SuggestionListState`.
    @ObservationIgnored let suggestionList = SuggestionListState()
    /// True while Up and Down Arrow are moving through the owner's earlier messages.
    var isRecallingMessage: Bool { recall.isRecalling }
    /// What a preview's tool rows say, from its stand-in tools.
    @ObservationIgnored private var previewSummaries = ToolCallSummaries.builtIn.showingDisplayNames()
    /// Set when an MCP display name changed while a task ran, so the rows are drawn again from
    /// the thread when it can be.
    @ObservationIgnored private var namesChangedSinceDrawn = false
    @ObservationIgnored private var namesObserver: (any NSObjectProtocol)?

    /// Where the owner's MCP display names are kept, so a call to a tool no longer listed still
    /// reads by the name saved for it. Set by the app. Nil reads it from the listed MCP tools.
    @ObservationIgnored var mcpSettings: MCPSettingsStore?

    /// What the rows say about each call: the tools' own summaries, with MCP calls by display
    /// names. The thread keeps the literal names, so the rows are drawn from them each time.
    static func rowSummaries(_ tools: [any AgentTool], savedNames: MCPSettingsStore? = nil) -> ToolCallSummaries {
        ToolCallSummaries(tools, showsDisplayNames: true, savedNames: savedNames)
    }

    /// The main panel's session, on the kept thread.
    /// - Parameter signedIn: For tests, which run without an authenticator.
    init(
        loop: AgentLoop?, authenticator: ChatGPTAuthenticator?,
        episodeTimeout: @escaping () -> TimeInterval = { EpisodeTimeoutSetting.current() },
        signedIn: Bool = false, problems: ProblemLog = ProblemLog()
    ) {
        kind = .kept
        self.problems = problems
        self.loop = loop
        makeLoop = nil
        self.authenticator = authenticator
        modelCatalog = authenticator.map { OpenAIModelCatalog(authenticator: $0) }
        self.episodeTimeout = episodeTimeout
        if signedIn { signInState = .signedIn }
        // A rename in Settings, MCP Servers, reaches the rows already drawn.
        namesObserver = NotificationCenter.default.addObserver(
            forName: MCPSettingsStore.namesDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.displayNamesDidChange() }
        }
    }

    isolated deinit {
        if let namesObserver { NotificationCenter.default.removeObserver(namesObserver) }
    }

    /// Draws the rows again from the thread, now or once the running task is done.
    private func displayNamesDidChange() {
        namesChangedSinceDrawn = true
        followPanelWithBarsSwitch()
    }

    /// An incognito window's session. It starts a conversation at once.
    /// - Parameters:
    ///   - makeLoop: Makes the loop for each conversation, over a fresh `InMemoryThreadStore`,
    ///     with the incognito tools and instructions. Called again on `/new` and Clear.
    ///   - signedIn: Whether the main panel's session is signed in. The app keeps it in step.
    init(incognito makeLoop: @escaping () -> AgentLoop, signedIn: Bool) {
        kind = .incognito
        problems = ProblemLog()
        self.makeLoop = makeLoop
        authenticator = nil
        modelCatalog = nil
        episodeTimeout = { .infinity }
        if signedIn { signInState = .signedIn }
        startConversation()
    }

    /// Stand-in state for rendering a window without a model.
    init(
        previewEntries: [ThreadEntry], streamingText: String = "", pendingConfirmation: ConfirmationRequest? = nil,
        isRunning: Bool = false, runningCallIDs: [String] = [], freshStart: Bool = false, incognito: Bool = false,
        summaries: ToolCallSummaries = ToolCallSummaries.builtIn.showingDisplayNames()
    ) {
        kind = incognito ? .incognito : .kept
        problems = ProblemLog()
        loop = nil
        makeLoop = nil
        authenticator = nil
        modelCatalog = nil
        episodeTimeout = { EpisodeTimeoutSetting.current() }
        if incognito {
            transcript.beginEpisode(at: previewEntries.first?.date ?? Date())
            for entry in previewEntries { transcript.apply(entry) }
        } else {
            transcript = Transcript(entries: previewEntries, summaries: summaries)
            self.previewEntries = previewEntries
            previewSummaries = summaries
        }
        if freshStart { transcript.beginEpisode(at: Date()) }
        for callID in runningCallIDs { transcript.setToolStatus(callID, .running) }
        if let pendingConfirmation { transcript.setToolStatus(pendingConfirmation.callID, .waitingForConfirmation) }
        self.streamingText = streamingText
        self.pendingConfirmation = pendingConfirmation
        self.isRunning = isRunning
        signInState = .signedIn
        preferences = SummonPanel.previewPreferences
    }

    /// For previews: sets a tool row's status.
    func previewSetStatus(_ callID: String, _ status: TranscriptRow.ToolStatus) {
        transcript.setToolStatus(callID, status)
    }

    /// For previews: adds a row for a call whose arguments have not arrived.
    func previewToolStarted(_ callID: String) {
        transcript.toolStarted(callID)
    }

    /// For previews: the line in the row of attached images.
    func previewAttachmentNotice(_ notice: String) {
        attachmentNotice = notice
    }

    /// For previews: shows the question asked when the owner closes or clears while a task runs.
    func previewPendingDiscard(_ discard: Discard) {
        pendingDiscard = discard
    }

    /// Loads the whole thread as history and checks for a stored sign-in.
    func start() async {
        if let loop, kind == .kept {
            transcript = Transcript(
                entries: await loop.thread.entries, summaries: Self.rowSummaries(loop.tools, savedNames: mcpSettings), showsLines: panelWithBars)
            reloadTaskLinks()
        }
        if let authenticator {
            hasRegistration = await authenticator.registration() != nil
            if await authenticator.isSignedIn() {
                signInState = .signedIn
                refreshModels()
            }
        }
        onStatusChange?()
    }

    func panelDidAppear() {
        // A local model reads the prefix of the next request while the owner types. Other
        // providers ignore it.
        if let loop, kind == .kept, !isRunning {
            Task { await loop.warm() }
        }
        followPanelWithBarsSwitch()
        focusRequest += 1
        instantActions.refresh()
        skillCommands?.reload()
        refreshEpisode()
    }

    /// Draws the main panel's history again when the panel with bars switch changed since it was
    /// drawn, since the switch decides whether a quick action's run and an opened app read as
    /// one line, or when an MCP display name changed, since a call's row reads by it. A fresh
    /// page stays fresh. Nothing in the thread changes. While a task runs, it waits for the next
    /// time the panel comes up.
    func followPanelWithBarsSwitch() {
        let wanted = panelWithBars
        guard kind == .kept, transcript.showsLines != wanted || namesChangedSinceDrawn, !isRunning else { return }
        if let previewEntries {
            namesChangedSinceDrawn = false
            redraw(previewEntries, summaries: previewSummaries, showsLines: wanted)
            return
        }
        guard let loop else { return }
        Task {
            let entries = await loop.thread.entries
            guard !isRunning, transcript.showsLines != panelWithBars || namesChangedSinceDrawn else { return }
            namesChangedSinceDrawn = false
            redraw(entries, summaries: Self.rowSummaries(loop.tools, savedNames: mcpSettings), showsLines: panelWithBars)
        }
    }

    private func redraw(_ entries: [ThreadEntry], summaries: ToolCallSummaries, showsLines: Bool) {
        let fresh = transcript.hasPendingEpisode
        transcript = Transcript(entries: entries, summaries: summaries, showsLines: showsLines)
        if fresh { transcript.beginEpisode(at: clock()) }
    }

    /// Starts a fresh page when the main panel's current episode has timed out. Idleness counts
    /// from the last activity, not from when the panel was shown. An incognito conversation has
    /// no timeout: it lasts until the owner clears it or closes its window.
    func refreshEpisode() {
        guard kind == .kept, !isRunning else { return }
        if transcript.currentEpisodeHasTimedOut(now: clock(), timeout: episodeTimeout()) {
            beginFreshEpisode()
        }
    }

    // MARK: - Commands

    func perform(_ command: SlashCommand) {
        guard !isRunning else { return }
        switch (command, kind) {
        case (.new, .kept):
            beginFreshEpisode()
        case (.new, .incognito):
            performDiscard(.clear)
        case (.incognito, .kept):
            openIncognito?()
        case (.incognito, .incognito):
            transcript.appendNotice("This window is already incognito. Nothing from it is kept.")
        }
    }

    // MARK: - The command list

    /// The commands the owner can type here: the app's own, and in the main panel the skills
    /// they can invoke. The incognito window has no skills, so it offers none.
    var slashMenu: SlashCommandMenu {
        guard !isIncognito, let skillCommands else { return .builtInOnly }
        return skillCommands.menu
    }

    /// The commands listed above the text field for the draft, or none once Escape dismissed them.
    var commandSuggestions: [SlashCommandItem] {
        guard dismissedHintDraft == nil else { return [] }
        return slashMenu.suggestions(for: draft)
    }

    private func draftChangedForHint() {
        hintSelection = 0
        if let dismissed = dismissedHintDraft, draft.isEmpty || !draft.hasPrefix(dismissed) {
            dismissedHintDraft = nil
        }
    }

    /// Up, Down, or Shift-Tab while commands are listed. False when there is nothing to choose
    /// between, so the key does what it always does.
    func moveHintSelection(by offset: Int) -> Bool {
        let count = commandSuggestions.count
        guard count > 1 else { return false }
        hintSelection = (hintSelection + offset % count + count) % count
        return true
    }

    /// Tab while commands are listed: puts the chosen one in the field. A skill gets a space
    /// after it, for its text. False when no command is listed, so Tab does what it always does.
    func completeHint() -> Bool {
        let suggestions = commandSuggestions
        guard !suggestions.isEmpty else { return false }
        complete(suggestions[min(hintSelection, suggestions.count - 1)])
        return true
    }

    /// A click on a listed command, or Tab or Return on the chosen one.
    func complete(_ item: SlashCommandItem) {
        // While a skill's text is typed, the line already has the command.
        guard !(draft.hasPrefix(item.name) && draft.dropFirst(item.name.count).first?.isWhitespace == true) else { return }
        draft = item.completion
        focusRequest += 1
    }

    /// Escape while commands are listed: hides the list for this draft and returns true, or
    /// returns false when none is listed, so Escape goes on to the inspector or the panel.
    func dismissHint() -> Bool {
        guard !commandSuggestions.isEmpty else { return false }
        dismissedHintDraft = draft
        return true
    }

    /// Escape's first step: the list under the text field when it is open, then an instant
    /// action suggestion or the command list, whichever is showing. A slash rules out a
    /// suggestion, so at most one of them is.
    func dismissSuggestionOrHint() -> Bool {
        // The match card opens by itself, so closing it alone would bring it straight back.
        // Escape dismisses the suggestion too, which keeps it away while the owner types on.
        if panelWithBars, suggestionList.isOpen {
            closeSuggestionList()
            _ = instantActions.dismiss()
            return true
        }
        return closeSuggestionList() || instantActions.dismiss() || dismissHint()
    }

    private func beginFreshEpisode() {
        startsNewEpisode = true
        transcript.beginEpisode(at: clock())
        reloadTaskLinks()
    }

    // MARK: - Task links

    /// Reads the links `set_links` kept for the current episode. A fresh page has none until
    /// the model sets some in the new episode.
    func reloadTaskLinks() {
        guard let store = taskLinkStore, !isIncognito, !transcript.hasPendingEpisode else {
            if !taskLinks.isEmpty { taskLinks = [] }
            return
        }
        let thread = loop?.thread
        Task {
            let episode = await thread?.currentEpisode?.id
            let links = store.links(inEpisode: episode)
            if links != taskLinks { taskLinks = links }
        }
    }

    /// Clear Links in the row's menu. The model is not told, as with the links mod's
    /// `/links clear`.
    func clearTaskLinks() {
        try? taskLinkStore?.clear()
        taskLinks = []
    }

    // MARK: - Discarding an incognito conversation

    /// The close button and Close and Discard in the incognito window's top bar, Command-W, and
    /// Clear. With no task running it happens at once. With one running, the window asks first,
    /// since the task stops and the conversation is gone.
    func requestDiscard(_ discard: Discard) {
        guard kind == .incognito else { return }
        if isRunning {
            pendingDiscard = discard
        } else {
            performDiscard(discard)
        }
    }

    /// The owner confirmed: stop the task and discard.
    func confirmDiscard() {
        guard let discard = pendingDiscard else { return }
        performDiscard(discard)
    }

    /// The owner chose to keep the conversation.
    func cancelDiscard() {
        pendingDiscard = nil
    }

    private func performDiscard(_ discard: Discard) {
        endConversation()
        switch discard {
        case .clear:
            startConversation()
            focusRequest += 1
        case .close:
            closeWindow?()
        }
    }

    /// Lets go of the incognito conversation: its task, its loop and store, its rows, and the draft.
    private func endConversation() {
        pendingDiscard = nil
        task?.cancel()
        resolveConfirmation(false)
        task = nil
        isRunning = false
        streamingText = ""
        loop = nil
        transcript = Transcript()
        draft = ""
        attachments = []
        recall.reset()
        queue.clear()
        conversation += 1
        onStatusChange?()
    }

    private func startConversation() {
        guard let makeLoop else { return }
        loop = makeLoop()
        transcript = Transcript()
        transcript.beginEpisode(at: clock())
    }

    // MARK: - Running instructions

    /// Return. Takes the instant action the row offers when there is one, and otherwise sends
    /// the text to the agent.
    func submit() {
        guard !isRunning || queuesWhileRunning else { return }
        // With an image attached, Return sends to the agent and takes no instant action.
        if !attachments.isEmpty {
            submitToAgent()
            return
        }
        // The switch may have changed in Settings since the last keystroke.
        syncInstantActionMode()
        // With the list under the field open, Return acts on its highlighted row.
        if submitFromSuggestionList() { return }
        // While a task runs, what the app does itself, an instant action or one of its own
        // commands, is not queued: it stays in the field until the task ends.
        if isRunning, let candidate = instantActions.offered(for: draft) {
            transcript.appendNotice("\(candidate.title) can be run when the task ends. Command-Return queues the text as a message instead.")
            return
        }
        if let candidate = instantActions.take(for: draft) {
            perform(candidate)
            return
        }
        // A partly typed command, such as `/ren`, completes to the chosen one first. A command
        // typed in full runs.
        let suggestions = commandSuggestions
        if !suggestions.isEmpty, slashMenu.parse(draft) == nil, !draft.contains(where: \.isWhitespace) {
            complete(suggestions[min(hintSelection, suggestions.count - 1)])
            return
        }
        submitToAgent()
    }

    /// An instant action, such as opening an app. Nothing is sent to the model, so the episode's
    /// request, and its prompt cache, stay as they were. With the panel with bars experiment on,
    /// the main panel logs the opening in the thread, where it shows as a line and joins the next
    /// request of its episode. With it off nothing is written. The main panel hides the normal way. The incognito window stays, since hiding it is
    /// closing it. If the action fails, the window comes back with the text and a line saying
    /// why, which is shown only and never kept.
    func perform(_ candidate: InstantActionCandidate) {
        if case .quickAction(let id) = candidate.target {
            runQuickAction(id: id, title: candidate.title)
            return
        }
        let text = draft
        let conversation = conversation
        draft = ""
        recall.reset()
        if kind == .kept { hidePanel?() }
        Task {
            do {
                try await instantActions.perform(candidate)
                if case .application(let application) = candidate.target {
                    await logOpening(application, in: conversation)
                }
            } catch {
                let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                problems.record("Instant action", "Could not open \(candidate.title): \(message)")
                guard conversation == self.conversation else { return }
                if draft.isEmpty { draft = text }
                transcript.appendNotice("Could not open \(candidate.title). \(message)")
                showPanel?()
            }
        }
    }

    /// Logs an app the owner opened, with the panel with bars experiment on, in the main panel
    /// only: the incognito window writes nothing. Nothing is sent to the model. An opening that
    /// lands while a task runs is not logged, since it could fall between a call and its result.
    private func logOpening(_ application: InstalledApplication, in conversation: Int) async {
        guard kind == .kept, panelWithBars, let loop, !isRunning, conversation == self.conversation else { return }
        let startsNew = startsNewEpisode
        startsNewEpisode = false
        let now = clock()
        let log = Task {
            do {
                try await loop.logAppOpening(
                    ThreadItem.AppOpening(application), startsNewEpisode: startsNew, now: now,
                    onEvent: { event in await self.handle(event, in: conversation) })
            } catch {
                let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                problems.record("Instant action", "Could not log opening \(application.name): \(message)")
            }
        }
        openingLog = log
        await log.value
        if openingLog == log { openingLog = nil }
    }

    /// Waits for an opening that is being logged, so it is in the thread before what follows.
    private func waitForOpeningLog() async {
        await openingLog?.value
    }

    /// A quick action, from the instant row. It runs with no model request, through the same
    /// tools the agent's calls use, and with every go-ahead given, since the owner chose it from
    /// a list. Unlike opening an app it is kept: the owner's typed text and a record of each
    /// step go into the thread as their message, so the agent sees what happened next time.
    /// The main panel hides the normal way and comes back when a step fails, with the text in
    /// the field and the failure in the history.
    ///
    /// - Parameter typed: the text the launcher had, which leaves the field as it is. Nil takes
    ///   the field's text and clears it.
    private func runQuickAction(id: String, title: String, typed: String? = nil) {
        guard kind == .kept, let loop else { return }
        let text = typed ?? draft
        // Read as it is now, so the action runs as its file says, or not at all.
        guard let entry = instantActions.quickActionLibrary?.entry(id: id), let action = entry.action, entry.isAvailable else {
            instantActions.reloadActions()
            transcript.appendError("\(title) cannot be run. " + (instantActions.quickActionLibrary?.entry(id: id)?.problem
                ?? "It was turned off or removed from the quick actions folder."))
            return
        }
        let startsNew = startsNewEpisode
        startsNewEpisode = false
        let conversation = conversation
        if typed == nil {
            draft = ""
            recall.reset()
        }
        streamingText = ""
        isRunning = true
        onStatusChange?()
        hidePanel?()
        if let skillCommands {
            skillCommands.reload()
            menuAtTaskStart = skillCommands.menu
        }
        quickActionsAtTaskStart = instantActions.quickActionLibrary?.entries()
        task = Task {
            await waitForOpeningLog()
            do {
                let entry = try await loop.runQuickAction(
                    action, typed: text, startsNewEpisode: startsNew, now: clock(),
                    onEvent: { event in await self.handle(event, in: conversation) })
                if case .userMessage(_, _, let record?, _) = entry.item, let failed = record.failedStep {
                    let output = record.steps[failed].output
                    problems.record("Quick action", "\(action.name) stopped at step \(failed + 1): \(output.prefix(200))")
                    if draft.isEmpty { draft = text }
                    showPanel?()
                }
            } catch is CancellationError {
                finishTask(conversation, ending: .stopped)
                return
            } catch {
                appendError(error, in: conversation)
                if draft.isEmpty { draft = text }
                showPanel?()
                finishTask(conversation, ending: .failed)
                return
            }
            finishTask(conversation, ending: .finished)
        }
    }

    // MARK: - From the launcher

    /// An app or quick action taken in the launcher, which keeps its own text: the field and its
    /// suggestion stay as they are. It works as Return on the instant row does. An app that fails
    /// to open, or a quick action that fails, shows the panel with a line saying why.
    func performFromLauncher(_ candidate: InstantActionCandidate, typed: String) {
        if case .quickAction(let id) = candidate.target {
            guard !isRunning else {
                transcript.appendNotice("\(candidate.title) can be run when the task ends.")
                showPanel?()
                return
            }
            runQuickAction(id: id, title: candidate.title, typed: typed)
            return
        }
        let conversation = conversation
        Task {
            do {
                try await instantActions.perform(candidate)
                if case .application(let application) = candidate.target {
                    await logOpening(application, in: conversation)
                }
            } catch {
                let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                problems.record("Instant action", "Could not open \(candidate.title): \(message)")
                guard conversation == self.conversation else { return }
                transcript.appendNotice("Could not open \(candidate.title). \(message)")
                showPanel?()
            }
        }
    }

    /// A request from the launcher: shows the panel and sends the text to the agent there, in the
    /// one conversation. The field's own text stays. While a task runs it is queued with the queue
    /// experiment on, and otherwise waits in the field when the field is empty, with a line
    /// saying so.
    func sendFromLauncher(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        showPanel?()
        if isRunning {
            if queuesWhileRunning {
                queue.append(text)
            } else {
                if draft.isEmpty { draft = text }
                transcript.appendNotice("The request from the launcher can be sent when the task ends.")
            }
            return
        }
        if !send(text), draft.isEmpty { draft = text }
    }

    /// Command-Return, and Return when nothing is offered: sends the text to the agent. While a
    /// task runs with the queue experiment on, the message waits in the queue instead.
    func submitToAgent() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let images = attachments
        // A message with images and no text can be sent.
        guard !text.isEmpty || !images.isEmpty else { return }
        // The app's own commands keep the images for the next message.
        if case .builtIn(let command) = slashMenu.parse(text) {
            if submitCommand(command, typed: text) {
                draft = ""
                recall.reset()
            }
            return
        }
        if isRunning {
            guard queuesWhileRunning else { return }
            queue.append(text, images: images)
            draft = ""
            attachments = []
            recall.reset()
            return
        }
        if send(text, images: images) {
            draft = ""
            attachments = []
            recall.reset()
        }
    }

    // MARK: - Attached images

    /// Attaches images from a paste or a drop. Each is reduced and encoded once, here, off the
    /// main thread. Those past `ImageAttachment.limit`, and any that cannot be read, are left
    /// out with a line saying so.
    @discardableResult
    func attach(_ sources: [ImagePaste.Source]) -> Task<Void, Never> {
        let conversation = conversation
        return Task {
            let results = await Task.detached(priority: .userInitiated) {
                sources.map { source in
                    Result { () throws -> PreparedImage in
                        switch source {
                        case .file(let url): try ImagePreparation.prepare(contentsOf: url)
                        case .data(let data): try ImagePreparation.prepare(data)
                        }
                    }
                }
            }.value
            guard conversation == self.conversation else { return }
            var prepared: [PreparedImage] = []
            var problem: String?
            for result in results {
                switch result {
                case .success(let image): prepared.append(image)
                case .failure(let error): problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                }
            }
            attach(prepared: prepared)
            if let problem { attachmentNotice = problem }
        }
    }

    /// What a drop on the panel carried that can be an image. A drop of only other files, such
    /// as a PDF, attaches nothing and says why, since the drop was taken before its files were read.
    func attachDropped(_ sources: [ImagePaste.Source]) {
        if sources.isEmpty {
            attachmentNotice = ImagePreparation.PreparationError.notAnImage.errorDescription
        } else {
            attach(sources)
        }
    }

    /// Attaches images already prepared. The same picture twice is attached once.
    func attach(prepared images: [PreparedImage]) {
        let new = images.reduce(into: [PreparedImage]()) { kept, image in
            if !attachments.contains(where: { $0.id == image.id }), !kept.contains(where: { $0.id == image.id }) {
                kept.append(image)
            }
        }
        let room = ImagePaste.room(attached: attachments.count, adding: new.count)
        attachments += new.prefix(room)
        if room < new.count { attachmentNotice = ImagePaste.limitNotice(leftOut: new.count - room) }
        focusRequest += 1
    }

    /// The remove control on an attached image's thumbnail.
    func removeAttachment(_ id: String) {
        attachments.removeAll { $0.id == id }
        focusRequest += 1
    }

    /// The bytes of an image the conversation shows: one attached or queued, or one in the
    /// thread, read from where the loop keeps them. Nil when they are gone.
    func imageData(for image: ImageAttachment) -> Data? {
        if let attached = attachments.first(where: { $0.id == image.id }) { return attached.data }
        for item in queue.items {
            if let queued = item.images.first(where: { $0.id == image.id }) { return queued.data }
        }
        return (loop?.images ?? previewImages)?.data(for: image)
    }

    /// One of the app's own commands, typed and sent, or from keys, such as Delete twice for
    /// `/new`. Both come here, so they behave the same. While a task runs it is not run and not
    /// queued: with the queue experiment on a line says it can be used when the task ends, and
    /// with it off nothing happens, as Return does nothing then. Returns true when it ran.
    @discardableResult
    private func submitCommand(_ command: SlashCommand, typed: String) -> Bool {
        if isRunning {
            if queuesWhileRunning {
                transcript.appendNotice("\(typed) can be used when the task ends.")
            }
            return false
        }
        perform(command)
        return true
    }

    /// Delete twice in quick succession in an empty field, with the behavior on: does what
    /// typing `/new` and Return does, through the same path. Returns false when the behavior is
    /// off or the field has text, so the key does what it always does.
    func startNewEpisodeFromKeys() -> Bool {
        guard HarnessBehavior.doubleDeleteStartsNewEpisode.isOn(preferences), draft.isEmpty else { return false }
        if submitCommand(.new, typed: SlashCommand.new.name) {
            recall.reset()
        }
        return true
    }

    /// Whether Return while a task runs queues the message. Read each time, so the switch in
    /// Settings applies at once.
    var queuesWhileRunning: Bool { forcedQueuesWhileRunning ?? Experiment.queueMessagesWhileRunning.isOn(preferences) }

    /// Sends one message to the agent as its own turn: the field's text, or a queued message.
    /// Returns false when nothing was sent and the text should stay where it was.
    @discardableResult
    private func send(_ text: String, images: [PreparedImage] = []) -> Bool {
        guard !isRunning else { return false }
        // A model known not to read images is not sent them. The text and images stay.
        if !images.isEmpty, imageInputSupported() == false {
            attachmentNotice = ImageInput.unsupportedMessage(modelID: ModelSetting.effective(preferences))
            return false
        }
        // A known command is the app's to handle. It is never sent or written down.
        var skill: ThreadItem.SkillInvocation?
        switch slashMenu.parse(text) {
        case .builtIn(let command):
            perform(command)
            return true
        case .skill(let command, _):
            // Read as it is now, so the agent gets the instructions the owner sees in Settings.
            switch skillCommands?.library.invocation(typed: text, command: command) {
            case .success(let invocation):
                skill = invocation
            case .failure(let error):
                skillCommands?.reload()
                transcript.appendError("\(command.slashName) cannot be used. \(Self.describe(error))")
                return false
            case nil:
                return false
            }
        case nil:
            break
        }
        guard let loop else { return false }
        guard signInState == .signedIn else {
            transcript.appendError("Sign in with ChatGPT first, from the mac-os-agent menu in the menu bar.")
            return false
        }
        let startsNew = startsNewEpisode
        startsNewEpisode = false
        let conversation = conversation
        streamingText = ""
        isRunning = true
        onStatusChange?()
        if !isIncognito, let skillCommands {
            skillCommands.reload()
            menuAtTaskStart = skillCommands.menu
        }
        if !isIncognito { quickActionsAtTaskStart = instantActions.quickActionLibrary?.entries() }
        if !isIncognito { memoryJournalAtTaskStart = memories?.journal.entries().count }

        // The task holds the session strongly until it ends. Discarding an incognito
        // conversation cancels it, and anything it reports after that is dropped.
        task = Task {
            var ending = TaskEnding.finished
            await waitForOpeningLog()
            do {
                try await loop.run(
                    text,
                    skill: skill,
                    images: images,
                    startsNewEpisode: startsNew,
                    onEvent: { event in await self.handle(event, in: conversation) },
                    answer: { request in await self.requestConfirmation(request, in: conversation) })
            } catch is CancellationError {
                ending = .stopped
                update(conversation) {
                    $0.stopUnfinishedTools()
                    $0.appendNotice("Stopped.")
                }
            } catch {
                ending = .failed
                appendError(error, in: conversation)
            }
            finishTask(conversation, ending: ending)
        }
        return true
    }

    private enum TaskEnding {
        case finished
        case stopped
        case failed
    }

    /// Waits for the running task, for tests.
    func waitUntilIdle() async {
        await task?.value
    }

    /// Changes the history, unless the conversation the change belongs to has been discarded.
    private func update(_ conversation: Int, _ change: (inout Transcript) -> Void) {
        guard conversation == self.conversation else { return }
        change(&transcript)
    }

    /// Stops the running task. Hiding the main panel does not call this. The task is cancelled
    /// before a waiting go-ahead is answered, so the tool sees a stop and not the owner declining.
    func stop() {
        task?.cancel()
        resolveConfirmation(false)
    }

    func resolveConfirmation(_ approved: Bool) {
        resolveConfirmation(approved ? .allowOnce : .deny)
    }

    /// Answers the waiting go-ahead. `.alwaysAllow` and `.alwaysDeny` come only from a card
    /// that offers them, and the tool that asked saves the setting.
    func resolveConfirmation(_ answer: ConfirmationAnswer) {
        guard let confirmation else { return }
        self.confirmation = nil
        if let request = pendingConfirmation {
            // A script runs on after a call it made is declined.
            let status: TranscriptRow.ToolStatus = answer.allows || request.fromScript ? .running : .finished
            transcript.setToolStatus(request.callID, status)
        }
        pendingConfirmation = nil
        onStatusChange?()
        confirmation.resume(returning: answer)
    }

    private func requestConfirmation(_ request: ConfirmationRequest, in conversation: Int) async -> ConfirmationAnswer {
        if Task.isCancelled || conversation != self.conversation { return .deny }
        resolveConfirmation(false)
        pendingConfirmation = request
        transcript.setToolStatus(request.callID, .waitingForConfirmation)
        onStatusChange?()
        return await withCheckedContinuation { continuation in
            confirmation = continuation
        }
    }

    private func finishTask(_ conversation: Int, ending: TaskEnding) {
        guard conversation == self.conversation else { return }
        task = nil
        isRunning = false
        streamingText = ""
        resolveConfirmation(false)
        announceSkillCommandChanges()
        announceActionChanges()
        announceMemoryChanges()
        onStatusChange?()
        switch ending {
        case .finished: sendNextQueued()
        case .stopped: queue.pause(.stopped)
        case .failed: queue.pause(.failed)
        }
    }

    // MARK: - The queue

    /// After a turn that finished normally: the next queued message, as its own turn.
    private func sendNextQueued() {
        guard let item = queue.next() else { return }
        sendQueued(item)
    }

    private func sendQueued(_ item: MessageQueue.Item) {
        if !send(item.text, images: item.images) {
            // It could not go out, such as when signed out. It goes back to the front, paused.
            queue.putBack(item)
            queue.pause(.failed)
        }
    }

    /// Send in the paused queue's line: sends the next message and resumes the queue.
    func resumeQueue() {
        guard !isRunning, let item = queue.resume() else { return }
        sendQueued(item)
    }

    func clearQueue() {
        queue.clear()
    }

    func removeQueued(_ id: UUID) {
        queue.remove(id)
    }

    /// Edit on a queued row: takes it out of the queue and into the field, when the field is
    /// empty, so nothing typed is lost.
    func editQueued(_ id: UUID) {
        guard draft.isEmpty, attachments.isEmpty, let item = queue.pullBackItem(id) else { return }
        draft = item.text
        attachments = item.images
        recall.reset()
        focusRequest += 1
    }

    // MARK: - Habits from terminal coding agents

    /// Up (-1) or Down (1) with the insertion point on the field's first or last line. Up on an
    /// empty field while messages are queued takes the newest back into the field. Otherwise,
    /// with the behavior on, it moves through the owner's earlier messages in this window.
    /// Returns false when it did nothing, so the key does what it always does.
    ///
    /// While a suggestion shows for typed text, the arrows never recall: they belong to the
    /// suggestion, and with nothing to move between they move the insertion point. Recall that
    /// is already under way goes on, even when a recalled message shows a suggestion.
    func recallMessage(by offset: Int) -> Bool {
        guard recall.isRecalling || !isShowingSuggestion else { return false }
        if offset < 0, draft.isEmpty, attachments.isEmpty, !recall.isRecalling, let item = queue.pullBackItem() {
            // A queued message comes back whole, with its images. Recalling a sent one brings
            // back its text only.
            draft = item.text
            attachments = item.images
            return true
        }
        guard HarnessBehavior.recallEarlierMessages.isOn(preferences), !isRunning || queuesWhileRunning else { return false }
        let text = offset < 0
            ? recall.older(current: draft, history: { recallHistory })
            : recall.newer(current: draft)
        guard let text else { return false }
        draft = text
        return true
    }

    /// The owner's messages in this window, newest first. The main panel's history is the whole
    /// kept thread. The incognito window's is only its own conversation.
    var recallHistory: [String] {
        MessageRecall.history(newestFirst: transcript.rows.reversed().lazy.compactMap { row in
            switch row.kind {
            case .user(let text, _, _): text
            // A quick action's line keeps what was typed for it, which is recalled as before.
            case .line(let line): line.typed
            default: nil
            }
        })
    }

    /// Control-C, with the behavior on: stops the running task the way Command-Period does, or
    /// with no task running clears the field. Returns false when it did nothing, as with an
    /// empty field and no task, so the key does what it always does.
    func interrupt() -> Bool {
        guard HarnessBehavior.controlCStopsOrClears.isOn(preferences) else { return false }
        if isRunning {
            stop()
            return true
        }
        guard !draft.isEmpty else { return false }
        draft = ""
        recall.reset()
        return true
    }

    /// After a task in which a skill the owner can invoke was added or changed, such as one the
    /// agent just wrote, the list already has it, and a quiet line by the text field says so.
    private func announceSkillCommandChanges() {
        guard let before = menuAtTaskStart, let skillCommands else { return }
        menuAtTaskStart = nil
        skillCommands.reload()
        if let notice = SlashCommandMenu.changes(from: before, to: skillCommands.menu).notice {
            transcript.appendNotice(notice)
        }
    }

    /// After a task in which a quick action was added or changed, such as one the agent just
    /// saved, the instant row already offers it, and a quiet line by the text field says so.
    private func announceActionChanges() {
        guard let before = quickActionsAtTaskStart, let library = instantActions.quickActionLibrary else { return }
        quickActionsAtTaskStart = nil
        instantActions.reloadActions()
        if let notice = QuickActionLibrary.changeNotice(from: before, to: library.entries()) {
            transcript.appendNotice(notice)
        }
    }

    /// After a task that changed memory, a quiet line by the text field says so, such as
    /// "Remembered in core." Only the agent's own changes count, not one made in Settings or an
    /// editor while the task ran.
    private func announceMemoryChanges() {
        guard let before = memoryJournalAtTaskStart, let memories else { return }
        memoryJournalAtTaskStart = nil
        if let notice = MemoryLibrary.changeNotice(Array(memories.journal.entries().dropFirst(before))) {
            transcript.appendNotice(notice)
        }
    }

    private static func describe(_ error: SkillLibrary.LoadError) -> String {
        switch error {
        case .notFound: "The skill is no longer in the skills folder."
        case .turnedOff: "The skill is turned off in Settings."
        case .broken(let problem): problem
        }
    }

    private func handle(_ event: AgentEvent, in conversation: Int) {
        guard conversation == self.conversation else { return }
        switch event {
        case .entryAdded(let entry):
            switch entry.item {
            case .assistantMessage, .toolCall: streamingText = ""
            default: break
            }
            transcript.apply(entry)
        case .textDelta(let text):
            streamingText += text
        case .toolCallStarted(let callID, _):
            transcript.toolStarted(callID)
        case .toolRunning(let callID, let summary):
            transcript.toolRunning(callID, command: summary)
        case .toolFinished(let callID):
            transcript.setToolStatus(callID, .finished)
            // A command may have written a skill or an action. The lists follow at once.
            skillCommands?.reload()
            if !isIncognito { instantActions.reloadActions() }
            // A call to `set_links` changes the row.
            reloadTaskLinks()
        case .quickActionStarted(let start):
            transcript.beginActionRun(start)
        }
    }

    private func appendError(_ error: Error, in conversation: Int) {
        let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        update(conversation) { $0.appendError(message) }
        problems.record("Request", message)
    }

    /// Keeps the incognito session's sign-in in step with the main panel's.
    func followSignIn(_ state: SignInState) {
        guard kind == .incognito, signInState != state else { return }
        signInState = state
    }

    // MARK: - Sign-in

    /// What the model pickers offer: the account's list when it has been read, the fallback
    /// otherwise, and the saved model after them when the list leaves it out. A local model is
    /// offered in its own list, from Ollama, so it is never added here as an OpenAI model.
    func modelChoices(current: String) -> (models: [OpenAIModel], currentIsUnlisted: Bool) {
        if Ollama.modelName(fromID: current) != nil { return (accountModels ?? OpenAIModel.all, false) }
        return OpenAIModel.choices(listed: accountModels, current: current)
    }

    /// Reads the signed-in account's model list in the background. Nothing waits on it: the
    /// pickers show the fallback until it arrives, and keep it when reading fails.
    private func refreshModels() {
        guard let modelCatalog else { return }
        let account = account
        Task {
            do {
                let models = try await modelCatalog.fetch()
                guard account == self.account, signInState == .signedIn else { return }
                accountModels = models
            } catch {
                guard account == self.account else { return }
                accountModels = nil
                problems.record("Models", (error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
            onStatusChange?()
        }
    }

    /// - Parameter differentAccount: Register anew for another ChatGPT account, instead of
    ///   reusing the kept registration.
    func signIn(differentAccount: Bool = false) {
        guard let authenticator, signInState != .signingIn else { return }
        signInState = .signingIn
        onStatusChange?()
        Task {
            do {
                try await authenticator.signIn(differentAccount: differentAccount) { url in
                    await MainActor.run { _ = NSWorkspace.shared.open(url) }
                }
                signInState = .signedIn
                // A sign-in may be a different account, so its list is read again.
                account += 1
                accountModels = nil
                refreshModels()
            } catch ChatGPTSignIn.SignInError.cancelled {
                signInState = await authenticator.isSignedIn() ? .signedIn : .signedOut
            } catch {
                signInState = await authenticator.isSignedIn() ? .signedIn : .signedOut
                problems.record("Sign-in", (error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
                Self.showAlert("Sign-in did not finish", error)
            }
            hasRegistration = await authenticator.registration() != nil
            onStatusChange?()
        }
    }

    func cancelSignIn() {
        guard let authenticator else { return }
        Task { await authenticator.cancelSignIn() }
    }

    /// Signs out at once on this Mac, then waits for OpenAI to confirm the revocation. When it
    /// does not, the owner is told in the same way as a sign-in that did not finish.
    func signOut() {
        guard let authenticator else { return }
        signInState = .signedOut
        account += 1
        accountModels = nil
        onStatusChange?()
        Task {
            let result = await authenticator.signOut()
            hasRegistration = await authenticator.registration() != nil
            onStatusChange?()
            if result == .notConfirmed {
                let message = "You are signed out on this Mac, but OpenAI did not confirm that it ended the session. To be sure, disconnect mac-os-agent in ChatGPT Settings."
                problems.record("Sign-out", message)
                Self.showAlert("Signed out on this Mac only", message: message)
            }
        }
    }

    private static func showAlert(_ title: String, _ error: Error) {
        showAlert(title, message: (error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
    }

    private static func showAlert(_ title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        NSApp.activate()
        alert.runModal()
    }
}
