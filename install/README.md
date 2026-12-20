# OHA v2 – install & play

## Install / uninstall

| | Linux / macOS | Windows |
|---|---|---|
| Install (gets the latest version first) | `./install-oha-v2.sh` | double-click `install-oha-v2.bat` |
| Update to the latest version | `./oha-v2.sh update` | `powershell -ExecutionPolicy Bypass -File oha-v2.ps1 update` |
| Uninstall (restores old script) | `./uninstall-oha-v2.sh` | double-click `uninstall-oha-v2.bat` |
| Status | `./oha-v2.sh status` | `powershell -ExecutionPolicy Bypass -File oha-v2.ps1 status` |
| Check for updates (changes nothing) | `./oha-v2.sh check` | `powershell -ExecutionPolicy Bypass -File oha-v2.ps1 check` |

Get the files with `git clone https://github.com/MathiasEvensen/dota2-oha-v2.git` or as a zip from GitHub
(Code → Download ZIP), then run the installer from the `install` folder.

**Updating.** `install` and `update` download the newest version from GitHub before anything else, so running the
installer again is all it takes. A copy install (`--copy`) is re-synced automatically.
- **git clone:** fast-forwards to GitHub's `main`. Your edits in `bots/customize` are kept. If you changed other
  files, are on another branch, or have commits that aren't on GitHub, nothing is touched and you get a warning.
- **zip download:** the folders are replaced with GitHub's latest. Customize files you edited are kept, and the
  new version of such a file is saved next to it as `<name>.new`, so you can copy over new options.
- **No internet:** it installs the version that is already there.
- `--no-update` (Windows: `-NoUpdate`) installs the files as they are, without asking GitHub.

Tip: a copy of `bots/customize/general.lua` placed at `<dota 2 beta>/game/dota/scripts/vscripts/game/customize_v2/general.lua`
is used instead of the one in the repo and is never touched by an update.

With FretBots or Buff loaded, the game also says in chat when a newer version is on GitHub. To turn that off, set
`Customize.Check_For_Updates = false`.

Don't use `sudo`. For Flatpak/Snap Steam, or a repo on a network drive, use copy mode:
`./oha-v2.sh install --copy` (Windows: `oha-v2.ps1 install -Copy`). After editing the files, run `sync`.

## Lobby

1. Custom Lobby → **Server Location: Local Host**
2. **Enable Cheats** on (needed for FretBots)
3. Bot script for both teams: **Local Dev Script**

Bots named `*.OHA2` = v2 is running.

## FretBots (harder bots + bonuses)

1. Add `-console` to Dota 2's Steam launch options, then open the console with `` ` ``.
2. During hero selection run:
   ```
   sv_cheats 1; script_reload_code bots/fretbots
   ```
3. Type a difficulty `0`–`10` in chat to vote. If nobody votes, it uses the default (2).

Lighter alternative (equal bonuses for everyone): `sv_cheats 1; script_reload_code bots/buff/buff`

Default difficulty and voting can be changed in `bots/customize/general.lua` → `Customize.Fretbots`.

## Bot scaling

Set `Customize.Scaling` in `bots/customize/general.lua`:

| Value | Bots in the late game |
|---|---|
| `'current'` (default) | Keep their FretBots bonuses unless they're ahead in both buildings and net worth. Cores keep farming longer. |
| `'previous'` | OHA v2 before the late-game fix. Bonuses stop once they've destroyed enough of your towers, so they can fall off late. |
| `'original'` | Upstream Open Hyper AI scaling. Same bonuses on every difficulty vote, no v2 limits. |

This only changes the bonuses and how long cores keep farming. The human-like limits (reaction time, decision time
before spells like hex, no seeing through fog or up cliffs, guessing the real Phantom Lancer) stay on with every value;
they have their own switches in `Customize.Humanize`.

Details: [README_V2.md](../README_V2.md) → FretBots.
