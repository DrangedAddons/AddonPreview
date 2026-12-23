# Changelog

## 0.5.0

- **Show with** has eleven more of the game's own windows: Professions, Character, Bags, Bank, Merchant, Trainer, Talking to an NPC, Quest, Trade, Friends and Macros. They work on every version of the game.
- The profession window lists that version's real recipes, with their reagents, skill levels and icons. CraftRoute's own tab shows up in it.
- Pick your main profession under Show with. Left alone, it follows your class.
- The character window shows gear and stats, and bags and bank are filled, all made up from the game's own items when your character has none.
- Frames made from a template keep the template's parent, and a frame whose anchors disagree is placed as in the game.

## 0.4.0

- Pick the version of the game beside the addon list: Forever, Retail, Classic, Classic Era or Anniversary. It lists what's in your World of Warcraft folder, and a version with no game installed is greyed out.
- Each version uses its own addons, art, items, character and account. Your last addon and your changes are kept for each one.
- Show with opens the auction house, mail, group finder and map that version has.
- A menu bar: File, Edit, View and Help.
- **Help > Check for updates** looks for a new version straight away, shows what's new and offers to install it. The app still checks by itself every hour.
- **Help > About** shows the version you have.
- Lists built with AceGUI fill their space and scroll. Attune's steps used to be cut off on the left.
- Blizzard's plain scroll frame works, along with addons that use it.
- An addon stuck in a loop is stopped after 15 seconds and reported, where it used to hang the app.
- The first start, and the first time you open a version, takes less than half as long.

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
