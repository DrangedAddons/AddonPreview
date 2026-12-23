# Addon Preview

See and adjust World of Warcraft addon windows without starting the game. Made for WoW: Forever, and it opens Retail, Classic, Classic Era and Anniversary addons too.

It runs the addon's own code with the game's own art and fonts, read from your install, and draws the windows in an app. Buttons, tooltips, menus, scrolling and typing work.

## Using it

- Pick the game version and the addon at the top left. The versions come from your World of Warcraft folder.
- **Use** mode: hover, click, drag, scroll and type as in the game.
- **Edit** mode (F2): click a piece to select it, drag it to move it, or drag a handle to resize it. Arrow keys nudge by 1, with Shift by 10. Esc selects the piece around it, and a double-click picks the text inside a button.
- **Show with**: adds the game's own windows (Professions, Character, Bags, Bank, Merchant, Trainer, Quest, Trade, Friends, Macros, Auction House, Mail, Group Finder, World Map), other addons, and a party or raid around you. Addons yours requires are always there.
- **Dim others** fades everything that isn't your addon. Other pieces work when clicked but can't be changed.
- The panel on the right changes position, size, text, font, colour and opacity.
- When one line of code makes many pieces, such as the rows of a list, a change covers all of them. Untick "Change all" for just one.
- **Save** (Ctrl+S) writes your changes into the addon's Lua. It shows the exact lines first, and you tick the ones you want.
- **Changes** lists what you changed, with the addon line behind each one. Copy the list, undo single changes, or use **Original** to compare.
- Ctrl+wheel zooms and middle-drag pans. **1:1** shows game pixels at their real size.
- Saving a file in the addon's folder reloads the preview and keeps your changes.

## Saving

Each change is tried on a copy in memory first. The app reloads the addon with the new code, repeats your clicks, and compares every piece of the window with what you see. The dialog then says which changes are clean, which would also change something else, and which can't be saved and why. Changes that reach further start unticked.

It can't save text the addon puts together as it runs, one row of a list that a single line makes, or where you dragged a window that remembers its place.

The old files are kept, and **Undo last save** puts them back. Your saved settings and the game itself are never written to.

## What it can't show

- Some addons for versions other than Forever. Those have been tried less, and big ones such as Questie, WeakAuras and Plater still report errors.
- Item stats, spell text and quests: that data comes from the game's servers. Auctions, letters, groups and players are made up.
- EllesmereUI's raid frames, which the game hands out one per player.
- 3D models and some portraits.
- The game's combat restrictions. Code the game would block in combat still works here.

## Building it

    python tools/build_payload.py
    dotnet publish app -c Release -o app/publish

Needs the .NET 10 SDK, and Python 3.13 with `lupa` and `Pillow`. The result is one `AddonPreview.exe` that installs itself.

- `flavors.py`: the versions of the game and how they differ
- `windows.py`, `standin.py`: the game's windows it can open, and made-up items, prices and players
- `engine/`: the frame engine, templates, drawing and input, editing, and the game's functions
- `host.py`, `server.py`, `settings.py`, `web/`: runs the addon and serves the page
- `saver.py`, `luasource.py`: turn changes into Lua edits and check them
- `casc.py`, `db2.py`, `assets.py`, `textlayout.py`: game files, tables, textures and text measuring
- `profiles/<Addon>.lua`: made-up game state for one addon, such as worn items and prices
- `app/`: the Windows app, installer and updater
- `tests/run.py`: input, reload, editing, saving to scratch copies, every look, and addons together with others and the game's windows
- `AddonPreview.exe --selftest <folder>`: runs the page unseen with the scripts in a folder and saves pictures
