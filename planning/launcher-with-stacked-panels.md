# A launcher with a bar and stacked panels

A launcher on the summon shortcut, apart from the conversation. It opens apps, takes actions on them, and hands a typed request to the agent. Worked out with the owner in Figma over six rounds, 2026-12-07 and 2026-12-08. The owner's verdict on round 6: "didn't expect to like this but I'm pretty into it ... this feels like it's worth trying". The first slice, for apps, was built behind a switch in Settings, Experiments, and settled on 2026-12-08 with named agents, which reach agents from the launcher (owner: "I say ship it and proceed with whatever else needs to be built"). The summon shortcut shows the launcher, and the switch is gone. What is built is in "The launcher" and "Named agents" in [decided.md](decided.md).

## Mockups

- Round 6, the shape this file describes: https://www.figma.com/design/Mi6eIb7ay2c07ysfCxcgA9?node-id=30-2
- Round 5, the same levels drawn for files, folders, people, conversations, and the clipboard, in one or two columns: https://www.figma.com/design/Mi6eIb7ay2c07ysfCxcgA9?node-id=23-2

## The shape

Three kinds of piece, each a rounded panel of its own, loosely stacked rather than joined.

- **The bar.** One piece of fixed width, 760 points in the mockups. It has two rows: the text field, and a row under it that holds key hints at the first level and the path (breadcrumbs) deeper. The second row is there in every state, so the bar keeps one shape and the cursor never moves or gets squeezed, however deep or long the path.
- **The results.** Their own panel, a small gap under the bar, at the bar's width. The bar's width is their minimum.
- **A level.** Moving right on a result (→) slides that result's panel in from the right, over the results. It is narrower than the bar, 620 points, and its right edge lines up with the bar's, so it fits within the bar's width while the results show at least a minimum at its left. It hangs past the bar's right edge only when the stack is too deep for every covered panel to show that much, and then by just enough. The results keep their width underneath, so their ⌘ keys are covered, not squeezed.

Going deeper:

- **Each new level lands in the same place,** a few points lower, and the older levels slide left under it. The right edge of the stack stays at the bar's until the stack is too deep to fit, then moves right by just enough. This is option C of round 6, row 4, which the owner preferred ("this style of stacking looks pretty nice").
- **Covered panels dim** and keep their width, so the results and every level above them still peek out. The way back stays in view.
- **← or Escape goes back one level.** Escape at the first level closes the launcher.

The field at every level:

- **Typing filters the top panel's list.** In a file's "Send to" list, typing "da" narrows it to the matching people.
- **Where a level needs words,** such as a message to a person or an answer to the agent, they are typed in the bar, and the top panel says where they will go. No level has a text field of its own.

The path, when it gets long, follows the usual breadcrumb rules: the middle folds into "…", which opens a menu of the folded levels, a long name is cut in the middle, and typed words are quoted and cut at the end.

## The first slice

Enough to feel the shape with the keyboard, on the one kind of thing the app already finds well, apps:

- The results are the instant actions the panel offers today, apps and quick actions, and a last row that hands the typed text to the agent.
- An app's level lists things to do with it, such as open, hide, quit, and show its windows.
- Its windows are the third level.
- Return on a request sends it to the agent in today's panel, which holds the conversation until conversation windows of their own are designed.

Not in the first slice: files, folders, people, conversations waiting on an answer, the clipboard, conversation windows of their own, and choosing several things at once (the owner tabled it).

## Open

- Whether the results still matter once a level covers them. The owner: "tbd in practice".
- Where the bar sits on the screen, and what a level does when the bar is near the screen's right edge and there is no room to hang past it.
- What a folder's level shows, its contents or things to do with it. Round 5 found folders the one kind that strains the shape.

## Readings

- A request typed in the launcher goes to an agent's chat: the default agent's when nothing else matches, or the one picked from its row or "Send to…". The conversation windows are each agent's chat, with "Chats open in" a window each or one window with a drawer. See [named-agents.md](named-agents.md).
- Apps and quick actions taken in the launcher run through the default agent's session, so they are kept in that agent's thread. With no agents an app still opens, and a quick action does nothing.
