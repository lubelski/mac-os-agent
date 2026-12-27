# The chat in a menu bar popover

Every agent's chat is in a popover under the menu bar icon, on whichever Space is in front, for quick chats. A longer chat can be broken out into a window. Before this, an agent's chat was a free-floating window that sat on one Space, so from any other Space it was out of reach.

The owner asked for it on 2026-12-27, to try: a menu bar item that opens a popover "for quick chats", reachable "from any space", with "a way to break it out for longer chats", in "more native styling and not our theme system". Messages keep "the left aligned shape" and tool calls their "concise" descriptions. The rest of the presentation was left to be rethought. No mockups were drawn. The design details below are the builder's choices, and any of them can change.

It was built behind the "Chat in a menu bar popover" switch in Settings, Experiments, and it won the same day (owner, 2026-12-27: "the popover experiment can graduate. it's great."). The switch, the floating chat windows, the drawer, and "Chats open in" were deleted. The record, with the four lines it was tried with, is under "The chat surface" in [decided.md](decided.md).

## The shape

There is one chat surface, and it has two shapes.

- **Docked,** it is a popover under the menu bar icon. A click on the icon opens it and a second click closes it. It also closes on Escape and on a click anywhere outside it, as a menu bar popover does. It opens on the Space in front, over a full-screen app too.
- **Broken out,** it is an ordinary window: a title bar with the app's name centered, the three window buttons, and a size and place it remembers. A click on the menu bar icon brings the window to the Space in front.
- **Moving between the two:** a button at the right of the surface's header breaks the popover out into the window, and the same button in the window puts it back in the menu bar. Dragging the popover away from the menu bar also breaks it out, which is what a popover on macOS does. Closing the window docks the surface again. The shape is remembered across launches.

The surface shows one agent's chat at a time. Its header names the agent, and with more than one agent the name is a menu of the agents, each with its unread count. So there is one popover for every agent, and no popover or menu bar icon per agent.

Everything that showed an agent's chat window before shows the surface on that agent: the menu bar icon (the default agent the first time, then whichever agent it last showed), each agent's own shortcut, an agent's row in the menu bar menu, and a request sent from the launcher. An agent's shortcut pressed while the surface is open on that agent closes it.

What does not change: the launcher and its shortcut, the right-click menu, Settings, and an agent's About window. The incognito window took the surface's views later the same day (see "The incognito window" below). A task belongs to its session, so closing the popover does not stop it, and the menu bar icon still shows a task running, a go-ahead waiting, and unread replies.

## What is in it

From the top: a header, a dividing line, the thread, the go-ahead card when one is waiting, a dividing line, and the text field with its line of key hints. The popover opens at about 420 by 560 points, or at the size the owner last dragged it to (see Resizing). It does not grow or shrink with the conversation, so nothing moves when a reply arrives.

- **The header:** the agent's name with its subtitle beside it in the secondary color. At the right, the button that breaks out or docks, and a menu with New Episode, About the agent, Incognito Window, and Settings.
- **Your messages:** across the full width, text at the left, in a box with a faint tint of the accent color.
- **The agent's replies:** plain text with no box, starting at the same left edge as the text in your messages. Only your words are boxed, so a turn reads as a prompt and what came of it.
- **Tool calls:** one line each, as today: the tool's name, then the short description of the call, cut at the end of the line. They are set smaller and in the secondary color, with a mark at the left that turns while the call runs and says so if it failed. Calls made one after another sit close together. A click on a line opens its input and output in place, under the line. There is no inspector window beside a popover.
- **Episodes:** a date between hairlines, as today. A new episode is the next thing in the thread, with a little more room around its date line than above a new exchange. The old chat window's fresh page, an empty page as tall as the view with the earlier episodes held above it, is not used here (owner, 2026-12-27: "it should just be a more normal chronology"). A thread with nothing in it shows one quiet line.
- **Working:** a small system progress mark, "Working…", and Stop, last in the thread.
- **The go-ahead card:** the question, the command in a monospaced box that keeps to three lines, then Deny and Allow Once as system buttons, with Allow Once the default.
- **The text field:** under a dividing line that runs the full width, so where the thread stops scrolling is never in doubt. It holds one icon at its left and the text, as the repo's rule says. Its box is filled with the text background color at 60 percent, with a 1-point outline in the separator color, so the popover's material shows through while the tint, white in light mode and near black in dark, always pushes toward contrast with the text (owner, 2026-12-27: "make text inpt tarnslucent but keep it tintned enough that we don't ever get legiblity issues"). The strength is `ChatSurfaceField.fillStrength`. Slash commands list in the surface, directly above the field, not in a window of their own. Attached images show as thumbnails above the field.

## The styling

The surface takes nothing from the theme system: no palette, no theme file, no "Use glass" switch, and no message layout setting. Settings, Appearance does not reach it, and is now about the launcher alone.

- **Fonts** are the system's text styles at their own sizes: body for messages, a smaller style for tool calls and labels, the system monospaced face for commands and code.
- **Colors** are the system's semantic ones: the label colors by rank, the separator color, the accent color for your messages' tint and the default button, the system red for an error. They follow light and dark and the accessibility settings by themselves.
- **Materials** are whatever the popover and the window give. Nothing is drawn behind the content.
- **Controls** are the system's buttons, menus, and progress marks, unstyled.
- **State never changes a font's weight.** Hover, focus, and selection show by color or a background.

## Built

Built as above, with these choices where the shape was silent or came out otherwise:

- **The menu bar icon and a broken-out window:** a click brings the window to the Space in front, as above, unless it is already in front with the focus. Then the click puts it away, the way a second click closes the popover. It stays broken out, and the next click brings it back. An agent's shortcut does the same for that agent.
- **Docking** with the header's button opens the popover at once, on the same chat. The first time it breaks out, the window opens where the popover was.
- **Escape** closes the slash command list first, then the popover. In the window it closes nothing, as in an ordinary window. While a go-ahead is waiting, Escape answers Deny and Return Allow Once, as on the old chat window's card.
- **The go-ahead card** also has Always Deny and Always Allow where the old chat window's card offered them. A command longer than three lines says how many more there are, with Show All, which opens the long script's window of its own.
- **The agents menu:** beside the chevron, the count of unread replies in the other agents' chats, so a reply elsewhere shows without opening the menu.
- **Shown or not** is kept by the surface from its own calls and the popover's and the window's, never asked of the popover, and each showing gets a new popover. Asking the popover left a press of an agent's shortcut doing nothing after it closed the popover, and the popover unable to open again after it was dragged out and docked (owner's first use, 2026-12-27). Only the menu bar icon's own click counts a popover its press just closed as still open. The rule is `ChatSurfacePresence` in the core library.
- **Keep on Top,** in the header's ⋯ menu with a check, only in the broken-out window: on, the window floats above other apps' windows and stays up when the app is not active (owner, 2026-12-27: yes to bringing it back). It gives way while another of the app's windows, such as Settings or an About window, has the focus, as the old panel's did, and floats again when the focus goes back to it or to another app. In the popover the item is left out, not greyed: a popover closes on a click outside it, so it has nothing to keep on top. The choice is kept across launches, under a key of its own. The themed panel's setting, `SummonPanelKeepsOnTop`, went with that panel and is left in the preferences unread. The incognito window has no Keep on Top. The rule is `ChatSurfaceWindowLevel` in the core library. Like the old panel's item, it has no key equivalent.
- **The text field's icon** is the app's triangle mark, as in the old chat window's field, in the system's accent color. It was the system's sparkle until the owner's first use.

## Resizing

Added after the owner's use (2026-12-27: "let's make the popover resizable (within reason)").

- The popover's bottom edge and its two bottom corners resize it. There is no grip to see. Over them the pointer becomes the resize pointer, as on a window's edge.
- It hangs from the icon by its top center, so a corner widens it on both sides, and the corner stays under the pointer.
- It goes no smaller than 360 by 420 points, the broken-out window's minimum, and no larger than 720 wide and the screen's visible height less 48 points.
- The size is kept across launches. One kept on a larger screen is shown clamped to this one and kept as it was. The broken-out window opens the first time at the popover's size.
- The limits and the drag rule are `ChatSurfaceSize` in the core library.

## Opening apps from the field

Added after the owner's use (2026-12-27: "let's do another experiment we we try to sneak app launching back into the popover. it shoudl be minimal visually and feel like an autocomplete. if it's recognized, it activates without waking the agent"). It is behind its own switch, "Open apps from the chat's field", in Settings, Experiments, and is still being tried.

- **What counts.** One line, no image attached, at least two characters, and the whole draft, ignoring case and accents, is the start of an app's name or of the name from one of its words on: "saf" for Safari, "chr" for Google Chrome. A launch verb does not count, so "open safari" goes to the agent like "open safari and find my tabs". The instant actions' guards hold: a short everyday word such as "find" or a sentence fragment offers nothing. The app has to be the matcher's clear first choice, with no close second, so on a Mac with Safari Technology Preview "saf" offers neither until the owner has opened Safari from it once and the learned use puts it ahead. Apps only, never a quick action. The rule is `ChatFieldAppCompletion` in the core library.
- **How it shows.** The rest of the name after the insertion point in the tertiary label color, the app's icon in place of the field's triangle, in the same room, and the key hints line saying "↵ open Safari" and "esc dismiss". Nothing changes size or moves. VoiceOver hears "Return opens Safari", and "Return sends to Mac" when the match goes.
- **Keys.** Return opens the app, empties the field, and closes the popover; the broken-out window and the incognito window stay. Escape puts the completion away for the draft and what is typed after it, so Return sends the text, and a second Escape closes the popover. Typing past the name drops the match. Right Arrow or Tab at the end takes the rest of the name as typed text, and the app stays matched. Command-Return always sends.
- **The thread.** No line shows. The opening is kept in the shown agent's thread, as the launcher keeps an opening in the default agent's, so it joins that agent's next request. One that lands while a task runs is not kept, as with the launcher. The incognito window keeps nothing.
- **Where.** Agents' chats and the incognito window, which has this and nothing more of the instant actions since it left the themed panel.
- **Cost.** Matching reads the instant actions' list of apps in memory, never the disk, on each change to the draft. An app's icon is read once, the first time it matches, and kept.

## The incognito window

Added after the owner's use (2026-12-27: "incognito should move to the modern look as well").

- It is an ordinary titled window, "Incognito" in its title bar, drawn by the surface's own views: the thread, the go-ahead card, and the text field with its key hints, in the system's styling. It is a window only, never the popover.
- Its header, where an agent's chat has the agent's name and subtitle, has the model's name and "Not saved", so it is plain at a glance that this is not an agent's chat. Its menu has Clear Conversation, Close and Discard, and Settings…. The empty thread says "This window opens apps and answers questions, and keeps nothing.", and the field says "Open an app or ask a question".
- What it is did not change: a conversation held in memory only, on the default agent's model and instructions, with its own loop, store, and three tools, opened by the menu item or `/incognito`. Closing or clearing it with a task running asks first, in a card above the field, and Escape answers no and never closes it.
- It opens centered at the popover's first size and keeps no size or place. It has no Keep on Top.
- Its field gets the surface's app completion, under the same switch, and nothing else. The match cards and quick actions it had in the themed panel went with that panel.
- It is `IncognitoView`, a small sibling of the surface's content that shares its thread and its composer, `ChatSurfaceComposer`, rather than flags through the surface's view. `scripts/render-previews.sh panel:incognito-empty panel:incognito panel:incognito-closing panel:incognito-app-match` draws it.

## Open, for use to settle

- Whether one surface is enough, or a long chat in a window should leave the popover free for a quick word with another agent. With the floating chat windows gone, the surface is the only way to see two agents' chats, one after the other.
- Whether a click outside should close the popover while a go-ahead is waiting or a draft is typed. It does for now, since the draft and the card are kept and are there on the next click.
- Whether opening a tool call in place is enough, or the full inspector's facts are missed.
- Whether the launcher should take the same styling. It keeps the theme system, and Settings, Appearance is about it alone. The incognito window took the surface's views (2026-12-27).
