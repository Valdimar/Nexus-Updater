# Nexus-Updater

Installs and updates Windower addons **from outside the game**: from your GitHub repos, or from a folder of
zips. The game never makes a network request. Plain PowerShell, no installer: open `Nexus-Updater.ps1` in a
text editor and read it.

**Status: version 0.9.2.** Valdimar has run 0.5, 0.6.2 and 0.7 (0.7's window crashed at start; fixed in 0.7.1);
0.9 ran on Windows (Valdimar's screenshot 2026-12-23). Nothing changes until you've seen the plan and said OK, old versions are backed up first, and `-DryRun` changes nothing at all.

## Use

Get it from https://github.com/Valdimar/Nexus-Updater (Code > Download ZIP), unzip it anywhere (the folder name
doesn't matter), and double-click **`Nexus-Updater.exe`**. From then on it can update itself (see below).

## The window (Nexus-Updater.exe)

One list, one check box per addon, with what's installed, what's on GitHub and what it does (two lines a row; when
the window is narrower than the text, scroll the list sideways, or hover over a row for the whole description):

- **Ticked = yours.** Tick an addon to install it, untick it to stop managing it (its files stay in your addons
  folder; nothing is ever deleted). **Nexus is always ticked**, with a greyed tick box: the other addons use it, so it can't be unticked.
- **Install / Update** shows what it's about to do (install, update, stop managing), asks OK, then does it:
  backups first, your `data` folders never touched. What the script prints shows in the box below.
- **Tick All** ticks everything that has a repo, **Untick All** unticks everything but Nexus (nothing changes
  until you press Install / Update), and **Check For Updates** asks GitHub again.
- **Change...** picks your Windower4 folder. On the first run it asks by itself.
- **Backups:** where the old version of an addon is zipped before it's updated. **Change...** picks any folder
  (a folder window, with Make New Folder); **use default** goes back to `Windower4\addon-backups`. Untick **Save
  backups** to stop saving them (it asks first: without a backup you can't go back to the old version); tick it
  again and your chosen folder comes back.
- The line at the top shows the updater's own version; it turns orange when GitHub has a newer one, and
  **Update Nexus-Updater** gets it (the .exe included) and restarts the window.

Keep `Nexus-Updater.exe` in the same folder as `Nexus-Updater.ps1` and `addons.json`: the window runs the script
(hidden) for every check and install, so the two never disagree. It needs nothing installed: .NET Framework 4,
which Windows 10 and 11 already have. Windows may warn about an unknown program the first time ("Windows
protected your PC": More info, Run anyway), since it isn't signed. Its source is `gui/NexusUpdaterGui.cs`;
`gui/build.bat` rebuilds it with the C# compiler that comes with Windows.

**First run:** it asks for your **Windower4 folder** (the one that contains `addons`; picking the `addons` folder
itself works too). It's remembered in `my-addons.json`, and every addon is installed **inside it**:
`<Windower4>\addons\<addon folder>`. The list has fourteen addons (Nexus, Ailment, Attainment, GearLens, GearGrid,
PREMAforge, LimbusLedger, BirdBrain, Job-HUD, GalliMeter, TimersRedux, SkillchainsRedux, WardrobeSort, BlackBox); tick the ones you want and
press Install / Update. Your choice is saved in `my-addons.json` next to the script.

After an install, in game: `//lua load <folder>` for new ones and `//nx reload all` for updated ones.

## Without the window

The window is the way to use it; there's no `.bat` any more (0.8.8). The script still has its text menu (update,
add, stop managing, Windower folder, backups, U to update the updater) and the options below, for anyone who
wants them: in PowerShell, from the updater's folder,
`powershell -ExecutionPolicy Bypass -File .\Nexus-Updater.ps1` (add options after it, e.g. `-DryRun`).

## Checking is quick

**Update my addons** doesn't download every addon to see whether it changed. For all addons at the same time, it
asks GitHub's API for each repo's latest commit. If that's the commit it saw last time, the addon is unchanged.
If not, it reads only the addon's main `.lua` at that commit (a few KB) and compares its `_addon.version` with
yours. Only addons with a newer version are downloaded in full.

It remembers each answer's fingerprint (its ETag) in `my-addons.json`, so next time GitHub answers "not modified"
for a repo that hasn't changed and nothing is read. Those answers don't count against GitHub's limit of 60 API
requests an hour without a sign-in, so normal use stays far below it. A line like
`Quick check: 10 addon(s) in 0.6 s (9 unchanged since last time, 1 read)` shows what happened.

A push shows up within about a minute (GitHub's API caches for 60 s). If the API doesn't answer (the limit is
reached, say), that addon is checked through its raw file instead, which can lag a push by up to 5 minutes; the
quick-check line says when that happened.

The updater's own `Nexus-Updater.ps1` is checked in the same batch, so the window's top line shows
the updater's own version: (latest), or a newer one waiting on GitHub (orange in the window).

- If a main file can't be read, that addon falls back to the full download, as before.
- To check the very moment after a push, use `-FullCheck`, which downloads every addon as 0.5 did.
- `main` in `addons.json` names the main file when it isn't `<folder>.lua` (raw links are case-sensitive:
  Attainment's is `attainment.lua`).

## Updating the updater

Each check reads the version line in `Nexus-Updater.ps1` on GitHub (Valdimar/Nexus-Updater): the window's top line
says (latest), or turns orange when there's a newer one. It only reads; nothing changes.
It's checked through GitHub's API like the addons, so a new push shows within about a minute (up to 5 if the
API didn't answer).

Press **Update Nexus-Updater** (`-SelfUpdate` without the window) to get the latest files. It downloads the repo's
zip (not cached, so always current), reads the version in it, copies the files that changed next to the script and
restarts the window. Files the updater no longer ships (the old `Nexus-Updater.bat`) are removed. The files it replaces are saved first in `updater-backups\v<old version>-<time>\`.

- **Kept:** `my-addons.json` (your list and Windower folder) is never touched. In `addons.json` your own
  `windower` and `branch` are put back into the new copy; the addon list itself comes from GitHub (that's how new
  addons and repos reach you).
- No check with `-ZipFolder` or `-NoSelfCheck`; `-DryRun` shows the versions but changes nothing.
- Where it looks is `updater` in `addons.json` (`repo`, `branch`, `path`; `path` blank = files at the repo root).

## Setup

Edit `addons.json`:
- `windower`: optional; your Windower4 folder if you'd rather not use the picker (the picker's choice, saved in
  `my-addons.json`, is used first).
- `branch`: the branch to read (default `main`).
- each addon: `name`, `folder` (under `addons\`), `repo` (`owner/name`), `path` (the addon's folder inside the
  repo; blank if the repo root is the addon), `main` (optional: the main `.lua` when it isn't `<folder>.lua`), `enabled` (false = no repo yet, shown greyed and not installable),
  `description` (the line in the list) and `conflicts` (addons that do the same job; it warns, it doesn't block).
  Switch `enabled` on as you create each repo.

## Options

`-ZipFolder D:\Downloads` (use zips such as `GearGrid-v0.10.zip` in that folder instead of GitHub; an addon
counts as available when a zip for it is there), `-Windower "C:\Path\Windower4"`, `-List` (just list),
`-Update` (update your list, no menu), `-Add Nexus,GearGrid` (add and install, no menu), `-DryRun`, `-Yes`
(skip the y/N question), `-Config <file>`, `-Backups <folder>|off|on|default` (where old versions are saved, or
not at all; remembered), `-SelfUpdate` (update the updater, then stop), `-NoSelfCheck` (skip the
check at start), `-FullCheck` (download every addon to check, no quick check). For the window: `-Status` (prints
one `NXU-STATUS <json>` line with every addon and version, asks nothing) and `-Set A,B` (your list becomes exactly
these plus Nexus, each installed or updated).

## What it does and doesn't do

- Newer = a higher `_addon.version` in the addon's main `.lua` (0.10 beats 0.9).
- Before changing an addon it zips the installed folder (settings included) into `Windower4\addon-backups\`, or
  the backup folder you chose, unless you switched backups off. The setting is kept in `my-addons.json`
  (`backupDir`, `backupsOff`).
- It never touches `data\`. It never replaces an existing `libs\*.dll` (loaded DLLs are locked, and you build
  yours); a missing DLL from the repo is added, a different one is reported.
- An addon that ships C++ source (`plugin\`) but has no DLL yet is flagged: build it once (`plugin\build.bat`);
  until then it uses its text fallback.
- If a file is locked it stops and says which addon to unload.
- Public repos need nothing. For a **private** repo set `$env:GITHUB_TOKEN = '...'` in the PowerShell window
  first; it is never saved.
- It only talks to `github.com` / `api.github.com` / `raw.githubusercontent.com`, over https, and only writes
  inside `Windower4\addons`, the backup folder, `my-addons.json`, your temp folder and, when you update the updater,
  its own folder (its files and `updater-backups`).

## Version history

- **0.9.2** - BlackBox (Valdimar/BlackBox) is in the list: a crash recorder that logs what the game and addons do
  and writes a report after a crash. Put `lua load BlackBox` above your other `lua load` lines in `scripts/init.txt`.
- **0.9.1** - The Check Again button is now called Check For Updates.
- **0.9** - SkillchainsRedux (Valdimar/SkillChainsRedux) is in the list: the skillchain window, Ivaar's
  Skillchains redrawn with nui. Installs to `addons\SkillchainsRedux`.
- **0.8.9** - GalliMeter's line no longer mentions Discord (GalliMeter dropped it).
- **0.8.8** - No more `Nexus-Updater.bat`: the window (Nexus-Updater.exe) is how it's run. Update Nexus-Updater
  removes an old copy's `.bat` (it goes into the backup with the other replaced files). The script and its options
  are unchanged, for PowerShell.
- **0.8.7** - Every addon's "What it does" is shortened to fit the window's two lines (no sideways scrolling at the
  normal size). The window splits each description into its two lines itself, the version and status columns are a
  little narrower, and the description column leaves room for the vertical scroll bar.
- **0.8.6** - A separator between Check Again and Install / Update too.
- **0.8.5** - The window's buttons read Tick All | Untick All | Check Again, with separators, then Install / Update
  (each word capitalized). Untick All unticks everything but Nexus.
- **0.8.4** - The window's addon list: two lines a row, so "What it does" wraps, and that column is as wide as the
  longest description needs, with a horizontal scroll bar when the window is narrower. The window starts taller
  (900 x 720) and gives the list more of it.
- **0.8.3** - WardrobeSort (Valdimar/WardrobeSort) is in the list: each job's gear into its own wardrobe, from your
  GearSwap files or the game's job list.
- **0.8.2** - TimersRedux (Valdimar/TimersRedux) is in the list: recast bars, buff durations and custom timers, a Lua
  version of Windower's Timers plugin (turn the plugin off when you use it).
- **0.8.1** - In the window, Nexus's tick box is drawn greyed (ticked and disabled), since it's always installed.
- **0.8** - You choose where addon backups go, or switch them off: the window's Backups row (folder window, Save
  backups tick box, use default), menu choice 5 in the .bat, or `-Backups <folder>|off|on|default`. The y/N
  question and the end of every update say where the backups went, or that they're off.
- **0.7.1** - Fix: 0.7's Nexus-Updater.exe crashed on Windows at start ("Method not found: String.TrimEnd(Char)").
  It was built against Mono's library, which has an overload .NET Framework doesn't; it's now built against the
  .NET Framework 4.8 reference assemblies, so a call Windows lacks fails the build instead.
- **0.7** - **Nexus-Updater.exe**: a window with a check box per addon (Nexus always ticked), versions, an Install /
  update button, the updater's own version and its update button. It runs the script for everything, through the new
  `-Status` and `-Set` options. Self-update can replace the running .exe (renamed to `.exe.old`, removed next start).
  Fix: `-Add A,B` from the .bat arrived as one name "A,B"; names are split on commas now.
- **0.6.3** - The quick check asks GitHub's API for each repo's latest commit (ETag remembered, so unchanged repos
  cost a free "not modified"), then reads the main file at that commit. A push now shows within about a minute,
  not up to 5: Valdimar's 0.6.2 still saw Job-HUD 4.8 a few minutes after 4.9 was pushed. Falls back to the raw
  file when the API doesn't answer.
- **0.6.2** - The updater's version line sits above the addon list when you update, checked in the same quick
  batch as the addons (its ETag remembered too), yellow when GitHub has a newer updater. The check at start uses
  the same ETag. Fix: that start check could have created `my-addons.json` before the first-run picker.
- **0.6.1** - U / `-SelfUpdate` read the version from the zip they download, not from the raw file. In 0.5-0.6 U
  reused the start-of-run check, which can be up to 5 minutes stale: right after the 0.6 push, Valdimar's U said
  "GitHub v0.5" (the zip it would have installed was already 0.6).
- **0.6** - Quick check: reads only each addon's main `.lua` (all at once, with the ETag remembered in
  `my-addons.json` so unchanged files aren't read again) and downloads only addons that have a newer version.
  `-FullCheck` for the old way. `addons.json`: every addon's `path` is blank (all ten repos have their files at the
  root now) and Attainment has `"main": "attainment.lua"`.
- **0.5** - The updater has its own repo, Valdimar/Nexus-Updater (files at the repo root; it used to sit in the
  Nexus repo's `Nexus-Updater/` folder). It checks that repo for a newer updater at start, and menu choice **U** /
  `-SelfUpdate` downloads and installs it (backup in `updater-backups\`, your settings kept, restarts itself).
  New options `-SelfUpdate`, `-NoSelfCheck`; `updater` in `addons.json`. `Nexus-Updater.bat` runs everything inside
  one `( )` block so it can be replaced while it runs.
- **0.4.7** - Ailment's and GearLens's repos (Valdimar/Ailment, Valdimar/GearLens) are switched on in `addons.json`: every addon in the list now has a repo.
- **0.4.6** - GearGrid's repo (Valdimar/GearGrid) is switched on in `addons.json`.
- **0.4.5** - LimbusLedger's repo (Valdimar/LimbusLedger) is switched on in `addons.json`.
- **0.4.4** - BirdBrain's repo (Valdimar/BirdBrain, addon in its `BirdBrain/` folder) is switched on in `addons.json`.
- **0.4.3** - Nexus's repo (Valdimar/Nexus, which also holds this updater) is switched on in `addons.json`.
- **0.4.2** - GalliMeter's repo (Valdimar/GalliMeter) is switched on in `addons.json`.
- **0.4.1** - Attainment's repo (Valdimar/Attainment) is switched on in `addons.json`.
- **0.4** - You choose the Windower4 folder with a folder picker (first run, or option 4); it's saved, and addons are
  installed inside its `addons` folder. The usual places are only where the picker starts, never used unasked.
- **0.3.1** - PREMAforge's repo (Valdimar/PREMAforge) is switched on in `addons.json`.
- **0.3** - The list is Nexus, Ailment, Attainment, GearLens, GearGrid, PREMAforge, LimbusLedger, BirdBrain, Job-HUD
  and GalliMeter. Nexus is always installed (`"required": true` in `addons.json`): added to your list on every run,
  can't be removed from it. Only Job-HUD has a repo so far; the rest are greyed until `enabled` is switched on.
- **0.2** - Pick which addons to install, saved in `my-addons.json`; later runs offer Update / Add more / Stop
  managing; a line on what each addon does; asks before changing anything; conflict and missing-DLL notes.
  `-Apply` and `-Only` are gone (the question replaces `-Apply`).
- **0.1** - First version: checks and updates every enabled addon; dry run unless `-Apply`.
