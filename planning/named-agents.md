# Named agents

The app ships with one agent and can have up to two more. Each agent has a name and a chat of its own. In the launcher an agent works like a contact: typing its name gives a level for dealing with it, and a request that matches nothing offers to send it to one of them. Being worked out with the owner in Figma since 2026-12-08. Nothing is built.

Several agents, each with its own chat, departs from "One thread" in [decided.md](decided.md). The owner is directing that change. The thread and its episodes stay how each agent's chat is kept.

## Mockups

- Round 1, the first pass at every part: https://www.figma.com/design/eXUoA7lfForUBX80cJDnoE?node-id=0-1
- Round 2, answering round 1's comments: https://www.figma.com/design/eXUoA7lfForUBX80cJDnoE?node-id=6-2
- Round 3, answering round 2's: https://www.figma.com/design/eXUoA7lfForUBX80cJDnoE?node-id=12-2

## Settled

- **Messages:** in a one-to-one chat, messages are full-width text boxes, with no pictures or names. Only the fill tells your words from the agent's, as in the panel today.
- **The chat's title bar:** it keeps today's height. The close control is on the left. The agent's name is centered, with a subtitle under it that is plain text set per agent. There is no picture.
- **Model details:** the model, thinking, tools and the like go in an info window, not in the title bar.
- **Notes about actions:** the notes for apps opened and quick actions run leave the chat. Those start in the launcher now.
- **Sending:** anything sent to an agent from the launcher brings that agent's chat forward. There is no quiet send.
- **The menu bar:** agents are listed in the app's one menu bar menu. They get no menu bar icons of their own.
- **Adding agents:** agents are added in Settings, and nowhere else.
- **Memory:** whether an agent has memory is one setting. Whether it uses shared memory is another.
- **No pictures:** agents have no pictures anywhere: not in chats, the launcher, menus, or Settings. In the launcher every agent gets the same mark that "Ask the Agent" has today.
- **Unread, not "waiting on you":** an agent with something new for you shows an unread count, as a person's chat would. The words "waiting on you" are not used.
- **The app's menu:** the launcher comes first, then the agents, then the app's own items.
- **Tools come in bundles:** an agent is given bundles of tools, the way an MCP server delivers a bundle, and lists of them are vertical.
- **Chat windows:** they can close and minimize but not zoom or go full screen, so the green button is greyed out.

## Open

- **Where the chats live:** a window each, one window with a drawer of agents, or one window with a tab bar under the title bar. If it is the drawer, it is about 90% of the window's height, has a heavier edge and a button to open and close it, and its highlight runs edge to edge.
- **How the launcher offers "Send to"** for a request that matches nothing: a row per agent, one row with the agents as its level, or the agents side by side in one row.
- **Settings:** agents get a section of their own, styled like the rest of Settings and on its stack of sliding panes.
- **Tools:** how bundles work in detail: narrowing a bundle to some of its tools, and whether you can make bundles of your own.
- **About an agent:** its model, thinking, tool bundles, memory and the chat's usage, shown as a drawer on the chat's right edge, a popover, or a window of its own.
- **Go-aheads:** the owner wants go-ahead requests to be much clearer than a one-line summary, even at more tokens: a script written out line by line with what each line does, drawn as a flow, or told as what will change. It can wait if it turns out to be a big piece of work.
