# Named agents

The app ships with one agent and can have up to two more. Each agent has a name and a chat of its own. In the launcher an agent works like a contact: typing its name gives a level for dealing with it, and a request that matches nothing offers to send it to one of them. Being worked out with the owner in Figma since 2026-12-08. Nothing is built.

Several agents, each with its own chat, departs from "One thread" in [decided.md](decided.md). The owner is directing that change. The thread and its episodes stay how each agent's chat is kept.

## Mockups

- Round 1, the first pass at every part: https://www.figma.com/design/eXUoA7lfForUBX80cJDnoE?node-id=0-1
- Round 2, answering round 1's comments: https://www.figma.com/design/eXUoA7lfForUBX80cJDnoE?node-id=6-2

## Settled

- **Messages:** in a one-to-one chat, messages are full-width text boxes, with no pictures or names. Only the fill tells your words from the agent's, as in the panel today.
- **The chat's title bar:** it keeps today's height. The close control is on the left. The agent's name is centered, with a subtitle under it that is plain text set per agent. There is no picture.
- **Model details:** the model, thinking, tools and the like go in an info window, not in the title bar.
- **Notes about actions:** the notes for apps opened and quick actions run leave the chat. Those start in the launcher now.
- **Sending:** anything sent to an agent from the launcher brings that agent's chat forward. There is no quiet send.
- **The menu bar:** agents are listed in the app's one menu bar menu. They get no menu bar icons of their own.
- **Adding agents:** agents are added in Settings, and nowhere else.
- **Memory:** whether an agent has memory is one setting. Whether it uses shared memory is another.

## Open

- **Where the chats live:** a window each, one window with a drawer of agents, or one window with a tab per agent. If it is the drawer, the drawer is about 90% of the window's height and has a button to open and close it.
- **How the launcher offers "Send to"** for a request that matches nothing: a row per agent, one row with the agents as its level, or the agents side by side in one row.
- **Settings:** agents get a section of their own, styled like the rest of Settings and on its stack of sliding panes.
- **Tools:** how to choose an agent's tools from a catalog of hundreds, for an agent that should get a short list, though not a tiny one.
