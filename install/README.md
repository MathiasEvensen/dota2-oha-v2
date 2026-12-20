# OHA v2 – install & play

## Install / uninstall

| | Linux / macOS | Windows |
|---|---|---|
| Install | `./install-oha-v2.sh` | double-click `install-oha-v2.bat` |
| Uninstall (restores old script) | `./uninstall-oha-v2.sh` | double-click `uninstall-oha-v2.bat` |
| Status | `./oha-v2.sh status` | `powershell -ExecutionPolicy Bypass -File oha-v2.ps1 status` |
| Check for updates | `./oha-v2.sh check` | `powershell -ExecutionPolicy Bypass -File oha-v2.ps1 check` |

To update: `git pull` in the repo (copy mode: then `sync`). With FretBots or Buff loaded, the game also says in chat when a
newer version is on GitHub. To turn that off, set `Customize.Check_For_Updates = false`.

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

Details: [README_V2.md](../README_V2.md) → FretBots.
