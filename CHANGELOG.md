# Changelog

## 0.3.0

- See your addon together with what it belongs to. Addons it requires load by themselves, so DailyReals shows inside Dungeon Journal.
- **Show with** adds other addons and the game's own Auction House, Mail, Group Finder and World Map. The choice is remembered for each addon.
- Only your addon's pieces can be changed. The rest works when you click it but is locked, and Save never writes to it.
- **Dim others** fades everything that isn't yours.
- Auctions, letters, groups and players are made up from the game's own items, dungeons and classes, and are the same every time. Pick a party or a raid under Show with.
- A text held by a corner and a side keeps its own height, as in the game. It used to drop to the middle of its box.
- Fit shows your window and the one it sits beside.

## 0.2.0

- Save your changes into the addon's Lua (Save button or Ctrl+S). It shows the lines it will change and lets you pick.
- Every change is tried on a copy first and compared with the preview. The dialog says when one would also change something else, and why when one can't be saved.
- The old files are kept. Undo last save, on the Changes tab, puts them back.
- A changed button label is listed under the button's name.
- Addons load faster.

## 0.1.0

First version.

- Runs a WoW Forever addon outside the game and draws its windows with the game's own art and fonts. Hover, click, drag, scroll and type as you would in game.
- Edit mode: drag to move, handles to resize, arrow keys to nudge, and fields for position, size, text, font, colour and opacity.
- One change can cover every row of a list, or just the one you picked.
- Undo, redo, a list of changes with the addon line behind each one, and a button to compare with the original.
- Changes are kept when the addon reloads and when the app closes. The addon's own files are never touched.
- Installs per user, with Start menu and desktop shortcuts, and updates itself from its releases.
