# Changelog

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
