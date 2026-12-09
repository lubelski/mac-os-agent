# Named agents

The app ships with one agent and can have up to two more. Each agent has a name and a chat of its own. In the launcher an agent works like a contact: typing its name gives a level for dealing with it, and a request that matches nothing offers to send it to one of them. Designed with the owner in Figma on 2026-12-08, built in steps behind the "Named agents" experiment, and settled as how the app works on 2026-12-08 (owner: "I say ship it and proceed with whatever else needs to be built"). The switch is gone. What is built is in "Named agents" in [decided.md](decided.md).

Several agents, each with its own chat, departs from "One thread" in [decided.md](decided.md). The owner is directing that change. The thread and its episodes stay how each agent's chat is kept.

## Mockups

- Round 1, the first pass at every part: https://www.figma.com/design/eXUoA7lfForUBX80cJDnoE?node-id=0-1
- Round 2, answering round 1's comments: https://www.figma.com/design/eXUoA7lfForUBX80cJDnoE?node-id=6-2
- Round 3, answering round 2's: https://www.figma.com/design/eXUoA7lfForUBX80cJDnoE?node-id=12-2
- Round 4, a go-ahead's full details: https://www.figma.com/design/eXUoA7lfForUBX80cJDnoE?node-id=21-2
- Round 5, a default agent, and no agents: https://www.figma.com/design/eXUoA7lfForUBX80cJDnoE?node-id=24-2

## Settled

- **Messages:** in a one-to-one chat, messages are full-width text boxes, with no pictures or names. Only the fill tells your words from the agent's, as in the panel today.
- **The chat's title bar:** it keeps today's height. The close control is on the left. The agent's name is centered, with a subtitle under it that is plain text set per agent. There is no picture.
- **About an agent:** its model, thinking, tool bundles, memory and the chat's usage open in a window of its own, from ⓘ in the chat's title bar. Not in the title bar itself.
- **Notes about actions:** the notes for apps opened and quick actions run leave the chat. Those start in the launcher now.
- **Sending:** anything sent to an agent from the launcher brings that agent's chat forward. There is no quiet send.
- **The menu bar:** agents are listed in the app's one menu bar menu. They get no menu bar icons of their own.
- **Adding agents:** agents are added in Settings, and nowhere else.
- **Memory:** whether an agent has memory is one setting. Whether it uses shared memory is another.
- **No pictures:** agents have no pictures anywhere: not in chats, the launcher, menus, or Settings. In the launcher every agent's row gets the same mark that "Ask the Agent" has today. The launcher's field has no mark of its own.
- **Unread, not "waiting on you":** an agent with something new for you shows an unread count, as a person's chat would. The words "waiting on you" are not used.
- **The app's menu:** the launcher comes first, then the agents, then the app's own items.
- **Tools come in bundles:** an agent is given bundles of tools, the way an MCP server delivers a bundle, and lists of them are vertical.
- **Chat windows:** they can close and minimize but not zoom or go full screen, so the green button is greyed out.
- **No tabs, for now:** a tab bar of agents is set aside.
- **A go-ahead's full details:** the card in the chat stays short however long its script is, and offers the whole script in a window of its own. An expand mark on the script opens it.
- **Where the chats live:** both a window per agent and one window with a drawer of agents are offered. If it is the drawer, it is about 90% of the window's height, has a heavier edge and a button to open and close it, and its highlight runs edge to edge. Which one is used is a setting.
- **A default agent:** one agent is the default. A request that matches nothing in the launcher goes to it.
- **No agents:** deleting the last agent warns first. With no agents, a request that matches nothing can only be searched, the way Alfred offers web searches for anything it doesn't match.
- **Bundles you make yourself:** set aside for now. Agents get bundles from the app and from MCP servers.

## Built

- **How the launcher offers the other agents** for a request that matches nothing: the default agent's row first, so Return sends to it, then "Send to…" with the others as its level, then a web search. As round 5 drew it.
- **Where the two settings live:** the default agent and "Chats open in" sit at the top of Settings › Agents. As round 5 drew it.
- **A go-ahead's full details:** the card in a chat keeps one height, with three lines of the script, the fourth fading, and how many are left. An expand mark, or a click on the script, opens the whole script with line numbers in a window of its own, with Allow Once as its default and Deny on Escape, as in the card. Answering in either place answers both. As round 4, column B, drew it.

- **Each agent's own shortcut:** a global shortcut per agent that shows or hides its chat, ⌥⇧1 to ⌥⇧3 by its place in the list unless the owner records another or removes it, set in its pane in Settings › Agents. The menu shows it beside the agent. A default follows the agent's place, so the first agent always has ⌥⇧1.

## Open

Nothing. Settings › Agents and tool bundles with narrowing are built, as are the readings below.

## Readings where the design is silent

These are the builder's choices, made so the work could go on. Any of them can be changed.

- Today's memory folder is the first agent's own memory. Shared memory is a separate folder, `memory-shared/`, with its own journal. An agent with its switch on gets a second block after its own, `<shared_memory>`, and its memory tools take `memory: "shared"`. It needs the agent's own memory on.
- The app's tools are grouped into ten bundles: Apps, Shell Commands, Files and Folders, System, Reminders, Calendar, Themes, Quick Actions, Web Search, and Settings (the settings group behind `use_tool`). Each MCP server is one bundle. Every agent has, outside any bundle, what reads its own chat history, loading skills, `set_links`, `find_tools` and `use_tool` while a group is behind them, and `run_script`. The memory tools follow the memory switch.
- An agent's bundle is on, off, narrowed to some of its tools, or removed from its list. A bundle with no record is on, so an old roster, a new agent, and a new MCP server's bundle are all on. A switch that is off keeps the bundle in the list; Remove Bundle, from the row's menu or the bundle's pane, takes it out, and Add Bundle… brings it back.
- Skills, MCP servers, web search and the episode timeout stay app-wide.
- The incognito window opens beside the default agent's chat, on that agent's model and its edited instructions, read as each incognito conversation starts. It keeps its own instant actions, the one window that still matches apps and quick actions as you type.
- Apps and quick actions opened from the launcher run through the default agent's session, so they are kept in that agent's thread and it knows what the owner did. Its chat shows nothing for them. With no agents an app still opens, and a quick action, which needs an agent to run, does nothing.
- The first agent keeps today's files at the top of the data folder; any later agent's files are under `agents/<id>/`. Nothing moves on disk when the app updates.
- Deleting an agent moves its files to the Trash.
- Chat windows keep the panel's borderless style, so they have no traffic lights. The minimize control is drawn in the bar beside the close button, where the yellow button would be, and shows on hover as close does. There is no green button to grey out: nothing zooms or goes full screen.
- A minimized chat counts as hidden: its replies are unread, and every way of showing it brings it back from the Dock. With the drawer, the shared window and its drawer go to the Dock and come back as one. Choosing another agent while it is there shows that agent's chat in its place and takes the minimized one off the Dock.
- The incognito window does not minimize. It discards its conversation when it closes, and a window in the Dock is easy to forget.
- With the drawer, a chat stays Centered: the panel menu greys slide over and says why. Each chat's own place is kept from before the drawer and given back when it goes.

## Later, on its own

- **How a go-ahead lays out a script:** written out line by line with what each line does, drawn as a flow, or told as what will change (round 3, row 1). It is a different problem from named agents and gets its own investigation.
