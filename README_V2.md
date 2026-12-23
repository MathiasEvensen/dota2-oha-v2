# Open Hyper AI v2 (OHA v2)

A fork of [Open Hyper AI](https://github.com/forest0xia/dota2bot-OpenHyperAI) (the Steam Workshop script `3246316298`),
based on the upstream `pr-140-refactor` branch, which is the readable source of the current workshop build
(`0.7.41 - 2026/04/16`; the workshop copy is minified).

v2 is installed **next to** the workshop script. The workshop files are never modified, and the
installer can switch back to the old script at any time.

Bots running v2 have names ending in **`.OHA2`** (the workshop version uses `.OHA`), so you can check in game
which script is loaded.

At the start of a match one bot posts the build number with a credit to the original author (forest0xia), and one line with the chat
commands. FretBots prints the votes, their results, one line with its own commands, and the bot roles (at 0:20).

### Chat commands

| Command | What it does |
|---|---|
| `!pos 2` | swap position with the bot that has it (before the horn) |
| `!3pos 5` | give the 3rd player of your team position 5 (before the horn) |
| `!pick HERO`, `!ban HERO` | during hero selection; `!pick` in all chat picks for an enemy bot |
| `!sp en` | bot language: `en`, `zh`, `ru`, `ja` (default: `Customize.Localization`) |

With FretBots (`-` works as well as `!`):

| Command | What it does |
|---|---|
| `!info`, `!networth`, `!getroles` | difficulty and net worth, net worth only, bot roles |
| `!stats gold`, `!get SETTING` | bonuses the bots got so far, value of a setting |
| `!diff 3` (host) | change the difficulty |
| `!ddreset`, `!ddtoggle`, `!ddsuspend`, `!ddenable` (host) | rubber band: off and undone, on/off, off, on |
| `!set SETTING VALUE`, `!nudge SETTING VALUE` (host) | change a setting |
| `!kb BOT`, `!enablecheat` (host) | kill a bot, allow cheat commands |
| `!gs`, `!bs`, `!asound`, `!csound`, `!esound` | random good, bad, Asian, CIS or English sound |
| `!ps NAME`, `!me SOUND`, `!vo HERO SOUND`, `!voc SOUND` | a certain sound, from your hero, from another hero, from a caster |

---

## Install / uninstall

The installer links `…/dota 2 beta/game/dota/scripts/vscripts/bots` to this repo's `bots/` folder.
Whatever was in `vscripts/bots` before (for example the copy or link made by `quick-install-oha`) is moved to
`vscripts/bots.oha-v2-backup`. Uninstalling removes the link and moves the backup back.

| | Linux / macOS | Windows |
|---|---|---|
| install (gets the latest version first) | `install/install-oha-v2.sh` | double-click `install\install-oha-v2.bat` |
| update to the latest version | `install/oha-v2.sh update` | `powershell -ExecutionPolicy Bypass -File install\oha-v2.ps1 update` |
| uninstall + restore old | `install/uninstall-oha-v2.sh` | double-click `install\uninstall-oha-v2.bat` |
| status | `install/oha-v2.sh status` | `powershell -ExecutionPolicy Bypass -File install\oha-v2.ps1 status` |
| check for updates | `install/oha-v2.sh check` | `powershell -ExecutionPolicy Bypass -File install\oha-v2.ps1 check` |

* You don't need admin or root rights, and you shouldn't use `sudo`. Linux and macOS use a symlink. Windows uses a directory junction.
* **Copy mode:** `install --copy` (Windows: `oha-v2.ps1 install -Copy`) copies the files instead of linking them.
  Use it if Steam runs as a Flatpak or Snap (they can't see files outside their sandbox) or if the repo is on a network drive.
  After editing the repo, run `oha-v2.sh sync` (or `oha-v2.ps1 sync`).
* If something else replaced v2 after you installed it (for example the workshop quick-install script), install and uninstall
  stop without changing anything and tell you where your backup is.
* The installer finds Steam on its own, including extra library folders and Flatpak or Snap Steam. To set the path yourself, pass
  `--dota "<…>/steamapps/common/dota 2 beta"` (or `-Dota` on Windows), or set the `DOTA_PATH` environment variable.
* **Updates:** `install` and `update` first get the newest version from GitHub
  ([MathiasEvensen/dota2-oha-v2](https://github.com/MathiasEvensen/dota2-oha-v2), branch `main`), then re-sync a copy install.
  In a git clone that is a fast-forward to `main`: edits in `bots/customize` are kept (stashed around the update; if they clash
  with the update, the new files win and your version stays in `git stash`). Other local changes, another branch or commits that
  aren't on GitHub leave everything as it is. A zip download is replaced with GitHub's latest archive: edited customize files
  are kept and the new version is saved as `<name>.new` (the installer remembers the pristine files in `.oha-v2-customize-orig/`
  to tell your edits apart). Offline it installs what is there. `--no-update` / `-NoUpdate` or `OHA_NO_UPDATE=1` skips it.
  After updating, `install` re-runs the new installer for the actual install.
* `check` (and `status`) only compare your build with GitHub's and list the commits you don't have yet; they change nothing.
  `check` works without Dota installed. Set `OHA_NO_UPDATE_CHECK=1` to stop `status` from going online.
* Every file and folder name is lowercase, and every `require` path matches. That means v2 runs on case-sensitive Linux without
  the lowercase "Linux patch" step the workshop installer needs.

### Playing

1. Create a **Custom Lobby** and set **Server Location** to **Local Host**.
2. For the bot teams, pick **Local Dev Script**. Picking the "Open Hyper AI" workshop entry still loads the old
   workshop version.
3. FretBots (optional, needs **Enable Cheats**): `sv_cheats 1; script_reload_code bots/fretbots`. This now loads v2's FretBots.

### Permanent customization

Upstream reads overrides from `vscripts/game/Customize`. v2 reads them from **`vscripts/game/customize_v2/`**
(`general.lua`, `hero/<name>.lua`), so your v2 settings and your workshop settings don't overwrite each other.
You can also edit `bots/customize/general.lua` in this repo directly.

---

## What changed

### Patch 7.42 / 7.42a (the script targeted 7.41a)
Patch notes come from the Dota 2 datafeed (`7.41b`…`7.42a`). Item and neutral data comes from d2vpkr `neutral_items.txt` and `npc_heroes.txt`.

* **Items:** removed Javelin, Helm of the Overlord and Khanda. Hero builds that used them now buy
  Vladmir's/Ristul's Devotion, Skadi, Ethereal Blade or Caduceus instead. Added the new upgrades (Caduceus, Skypiercer, Starforge,
  Ristul's Devotion, Sabatons of Mordiggian, Bloodslinger) to the item tables. Component recipes come from the engine.
  Bots can use the new actives: Skypiercer (Disarm), Caduceus (Force), Bloodslinger, Brick, and the Greater Horn of Battle.
  Heaven's Halberd cast range is now 500.
* **Neutral items:** there are now 4 tiers (0:00 / 15:00 / 30:00 / 50:00) and the item pools match 7.42. Enhancements are rolled from
  the global pool plus the hero's primary-attribute pool, like the real game does. Both FretBots and Buff mode use this.
* **Map:** the Dire fountain moved about 300 units toward the Dire Ancient. Tormentor now spawns at 15:00, and bots pick up the
  Greater Horn of Battle it drops. Roshan's respawn now gets 1 minute shorter after each kill (minimum 5 minutes).
  Twin Gates and towers are found at runtime, so their 7.42 moves need no change.
* **Abilities:** rewrote the logic for Leshrac's Nihilism (now a no-target disarm plus dispel) and Chen's Zealot (now resurrects
  the anointed creep). Removed abilities (Swiftslash, Drums of Slom, MegaMeepo, and others) were already nil-guarded.
* **New hero Bex & Bogg:** added only to the name tables, so games with a human Bex don't break. Bots don't pick Bex.

### Human-like reactions (`bots/funclib/systems/humanizer.lua`)
* For enemy heroes, `IsCastingAbility`, `IsUsingAbility`, `IsChanneling` and `GetCurrentActiveAbility` only return true after a
  reaction delay. Bots can no longer silence a hero during a spell's cast animation. Channels (TP, Black Hole, …) can still
  be interrupted, because they last longer than the delay.
* An enemy hero that has just come out of the fog, or just blinked, stays hidden from `GetNearbyHeroes` and `GetUnitList`
  for one reaction time.
* The delay depends on the lobby difficulty: Passive/Easy 0.45 s, Medium 0.37 s, Hard 0.31 s, Unfair 0.26 s. A random jitter of
  −0.05 to +0.08 s is added each time. You can change this in `Customize.Humanize` in `bots/customize/general.lua`.
* **Decision time:** a spell or item on an enemy hero (Hex, stuns, silences, skillshots aimed at a hero) goes out only after the
  bot has wanted it for one more reaction time. Shadow Shaman no longer hexes on the first frame you walk into range. Spells on
  creeps and casts away from enemies (escapes) are not delayed. A queued combo (blink + ultimate) is one decision: it goes out
  completely or not at all. `DecisionTime = false` turns this off.
* **Fog of war:** `GetUnitToUnitDistance`, `GetUnitToLocationDistance` and `GetExtrapolatedLocation` no longer give the real
  position of an enemy hidden in fog. Before, a cached handle let bots track heroes through the fog.
  Attack and move orders on an enemy hero the bot can't see now go to the place it was last seen, and spells on it are
  not cast. Before, the engine walked the bot straight to the hero's real position through the fog.
* **High ground:** if an enemy hero is in range of some of our units but all of them stand lower (and none has flying
  vision), the hero counts as unseen: it's left out of `CanBeSeen`, the hero lists and the last-seen info. Ward, tower or
  ally vision on its level, Dust and similar reveals, and standing right next to it still show it. `HighGroundVision = false`
  turns this off.
* **Illusions:** `IsIllusion()` and the illusion modifiers on an enemy only give away a copy once the team has a clue which
  unit is the real hero: it was alone and they followed it with their eyes since then, or it cast a spell or used an item.
  Blinks, Doppelganger, Manta, losing it in the fog, and (60% of the time) a new copy appearing right next to it make them
  lose track. Until then every Phantom Lancer copy looks real. `IllusionGuessing = false` restores the old all-knowing behaviour.

### Team play
* Farm mode now gives way to a team fight nearby for **cores too**. Before, cores ignored fights until level 18. The join radius is
  2400 for cores and 3000 for supports, and you can scale it with `Customize.TeamPlay.TeamFight_Join`.
* Help-ally now checks every ally in range, not only the closest one: 2500 for supports, 2000 for cores (1600 during laning).
  Its desire is 0.65 for fights within 1000 and falls to 0.4 at the edge. Before it was a flat 0.4, which lost against farm and push.
* Help-ally ignores pokes. It only joins when the ally is below 70% HP or at least two enemies are on it.
  It joins an ally's own initiation only from within 1600. It also skips the fight when it's farther than 1600 and the
  allies already there outnumber the enemies by 2.
  (The first v2 version used 3500 / 3200 / 4000 and a 0.72 desire, and reacted to any hit. Bots fought all the time.)
* Help-a-core (upstream, desire up to 0.85 within 3500) uses the same gating, with a 0.68 cap and the same radii.
  `Fu.GetClosestCore` tested the bot instead of the team member, so it fired for core bots on any ally and never
  for supports. That bug is fixed.
* **Tower defence weighs more** (`Customize.TeamPlay.Defend_Priority`, 0 = old, 1 = default, 2 = more). After laning the T1/T2
  defend desire is higher, both supports answer a 2-hero push, and bots that should respond get a 0.55 floor while enemy
  heroes hit the building. Farm yields to it. Fights within 1000 of our own buildings are joined from 800 further away with
  a higher desire (0.68 → 0.55). The building counts as an ally in the risk checks, and retreat counts a healthy own tower
  as an extra ally.
* **Illusions:** a bot that is alone with only enemy illusions around no longer trades hits with them until they expire.
  It finishes nearly dead ones, keeps hitting creeps, or walks to an ally or its lane. Dangerous illusions (> 35% of its HP
  in 5 s) are still fought.
* Full description of how bots join, stay in and leave fights: [docs/TEAM_FIGHTS.md](docs/TEAM_FIGHTS.md).
* After `Group_Up_Minute` (default 22), farm desire goes down over time (to 95% at first and 80% after 15 more minutes), and bots group up as soon as 3 allies are pushing or
  doing Roshan or Tormentor.
* **Supports stop stealing the core's last hits.** Pos 4/5 bots used Valve's built-in laning, which last-hits freely, and the
  team-roam last-hit grab only held back when `GetTeamMember` could see the core. That call only returns the bot itself in
  LAN sandboxes. Pos 4/5 now use OHA's laning Think, and every last-hit path (laning, team-roam, the buggy-hero laning override)
  asks `Fu.ShouldYieldLastHitToCore`. So does team-roam's support target picking, which grabbed last hits in roam / ward /
  rune modes next to the lane. The support leaves the creep alone when a core (pos 1-3, bot or human) is within 1600 of
  it and the creep is within the core's attack range + 650. It still takes the hit when the core is out of reach or busy
  killing another creep at the same moment. Its share of the rest (`Customize.Support_LastHit_Share`, default 0.2;
  0 = none, 1 = old behavior) is one free last hit every `7.5 / share` seconds (about 1 in 5 of a lane's last hits).
  The first version rolled dice per creep, and the roll was redone whenever the engine handed out a new handle for the same
  creep, so a waiting pos 4 took most of the offlaner's creeps. Denies and harass are unchanged.

### Wisdom Shrines and Watchers (`bots/funclib/systems/map_objectives.lua`)
* Bots hardly ever took them. The team-roam "unstuck" logic pulled any bot out of Valve's wisdom shrine mode after 5 seconds,
  long before it could walk there. It now only steps in when the bot hasn't moved for 8 seconds or has been in that mode for a minute.
* On top of Valve's own modes, the roam/outpost mode now sends bots itself. At every 7:00 one bot per team (supports first, then
  the offlaner; cores only if no one else is close) walks to our side's Wisdom Shrine and stands there for the countdown.
  It takes the enemy one only when close and no enemies were seen there. It gives up when enemies show up, when it gets hurt, or
  after 75 s.
* A bot close to a Watcher that isn't ours, with no enemies around, channels it (supports from further away). Watchers near
  enemy towers are skipped.
* Fixed: a bot in Valve's watcher mode far from the Tormentor teleported toward the Tormentor.
* **The real reason none of this ran:** the roam/outpost mode returned early on every think, because a helper returns `0`
  when nothing applies and `0` counts as true in Lua. The outpost capture and the shrine/watcher code after it never ran.
  Fixed. The positions of both shrines and all 10 watchers are also built in (taken from the 7.42 map file), because the
  shrines sit at the map edges in the fog: bots no longer need to see a shrine to go there.
* **Outposts** (`mode_outpost_generic.lua`): bots hardly ever took them either. The capture code looked for the
  outposts only once, skipped every outpost because `IsInvulnerable()` is always true for them (they are captured,
  not attacked), and only ever started after an enemy T2 was down. Now: an outpost on our half that the enemy holds
  is taken back any time, the enemy's one once one of their T2 towers is down (the game's rule since 7.27). Bots
  within 3500 go for it (desire 0.35-0.58: since 7.33 an outpost is only a TP point). Three failed channels put the
  outpost on a 90 s cooldown.

### Stuck bots
* Every `Action_Move*` call now records the bot's destination. If a bot keeps trying to reach a far point but hardly moves
  for 7 seconds, or keeps switching modes back and forth in place, it walks for 4 seconds to an allied group, its lane front,
  or the nearest allied tower.
* Ward spots that a support can't reach are skipped for 3 minutes. Some old spots may now be inside trees or cliffs after 7.42's mid lane and Twin Gate changes.

### Wards and dewarding
* Fixed the ward mode desire. It used to work out to `HP * 0.6 * 0.6`, at most 0.36, which almost always lost against other modes.
* Fixed a bug where a support could walk to a sentry spot and plant an observer there.
* Both supports now buy vision. Pos 5 mainly buys observers and pos 4 mainly buys sentries, and each also carries one of the other
  type later in the game. If only one support is a bot, it buys both. Combined observer and sentry stacks are counted correctly,
  and bots can buy the last ward in stock.
* Bots now deward proactively: supports place sentries at the enemy team's usual ward spots on our half of the map, rechecking
  each spot every 5 minutes. Any enemy ward that becomes visible gets attacked, by supports first.

### FretBots: low difficulty votes no longer snowball late
On low votes, several bonuses grew with game time no matter which difficulty you voted. v2 uses a factor
`f = difficulty / 5`, limited to 0.1–1. Difficulty 5 and higher are unchanged.

* Base mana regen used to grow with no limit, to about 10 mana/s at 40 minutes even on difficulty 1. It now grows `f` times as fast and
  is capped at `(2 + 6f) * 1.15`.
* The rubber band on the human kill lead (dynamic difficulty: GPM base, increment and cap, death-bonus chance and stats) is scaled by `f`,
  and starts at a bigger kill lead. It only helps bots on the team that plays against the humans (the team with fewer humans; with
  equal numbers there is no rubber band and no throttle). `Customize.Fretbots.Rubber_Band = false` turns it off.
  **It never worked before build 7:** FretBots didn't know which team was the bot team, so the kill lead was always 0. From
  difficulty 5 up it makes bots a lot richer when they fall behind.
* Death-award caps are scaled by `max(0.2, f)`, chances by `0.5 + 0.5f`, and bots get at most 1 award per death below difficulty 3.
* The GPM/XPM catch-up clamp grows `min(1, 1.15f)` times as fast. After minute 30, per-minute gold and XP catch-up shrinks by up to 32% on
  difficulty 1 (over 20 minutes). The first version tapered from minute 25 by up to 48%, and bots hit a wall late.
* **Humans and bots on one team** (for example 3 humans + 2 bots against 5 bots):
  * Enemy bots are measured against the human who plays their position. The positions your ally bots play are taken out first, and
    their targets are estimated from the humans' income. Before build 7, positions 4 and 5 were measured against the *richest* human,
    so with three humans the enemy supports got about 80% more gold than in a game with five humans (difficulty 2).
  * Your ally bots get the same kind of bonuses times `Default_Ally_Scale` (0.5), or the scale you vote for. They get no rubber band
    and no throttle.
  * Ally bots join a fight that a human starts within 1600 (after the laning phase, if it isn't hopeless), and they skip a wisdom
    shrine a human just took.
  * Position assignment is the same as before v2: each bot plays the position of its own place in the team list, and the humans have
    the others. With humans in places 1, 3 and 5 the bots play 2 and 4, without `!pos`. FretBots doesn't use the list for its
    bonuses: it looks at the lanes the ally bots actually go to.
* Neutral item timings are pulled toward the real game timings. Enhancements are given at the level the game uses for that tier
  (they were always level 1).
* The host can change the difficulty during the match with `!diff 3` (or `!set difficulty 3`). Bots keep the neutral items they have
  and still get the later tiers.
* **Throttle (all difficulties):** FretBots cuts every bot bonus (per-minute gold/XP and death awards) once the bots lead
  on destroyed buildings: from 10 points down to nothing at 20 (T1 = 1, T2 = 2, T3 = 3, barracks 2 + 4, T4 = 5).
  All T1s and T2s plus one high ground lane is already 18, and the lead only shrinks when the humans destroy bot
  buildings, so the bots lost their bonuses for the rest of the game and fell off a cliff late. v2 only throttles
  while the bots are also ahead in net worth: full bonuses up to a 5% team net worth lead, nothing from a 30% lead
  (the larger of the building and net-worth values is used). For the same reason as the rubber band, the throttle had no effect
  before build 7 with any preset.
* **`Customize.Scaling`** in `bots/customize/general.lua` picks the scaling: `'current'` (default, as described here),
  `'previous'` (v2 before the late-game fix: building-only throttle, taper from 25 min by up to 60%, late farm desire
  90% -> 70%) or `'original'` (upstream Open Hyper AI: no low-difficulty limits, uncapped mana regen growth,
  building-only throttle, no late farm taper). Only the bonuses and late farming change: the humanizer (reaction and
  decision time, fog / high ground vision, illusion guessing) works the same with every preset (`Customize.Humanize`).
* Fixed a bug where dynamic difficulty read an undefined global `victim` and threw an error on every bot death. Because of that,
  death bonuses never ran.
* The "levels" award now uses the 7.42 XP-per-level table (66 600 XP to reach level 30). The old table was out of date.

---

### No network access
The upstream script contacted an external server at game start and end, and for the AI chat.
It sent player names, Steam IDs, the script version and the difficulty to `chatgpt-with-dota2bot.onrender.com`,
and the server's reply could lower the difficulty you were allowed to pick. It also had unused helpers for opendota.com.
v2 removes every HTTP call (`fretbots/chat.lua`, `ts_libs/utils/http_utils/http_req.lua`, `funclib/systems/utils.lua`).
Bot trash talk still works because it runs locally. The AI chat replies are gone.

The one exception is the **update check** (`funclib/systems/update_check.lua`). It only runs when FretBots or Buff is loaded,
because plain bot scripts can't make HTTP requests. It downloads `bots/funclib/systems/build.lua` from this repo on GitHub.
If GitHub has a higher build number, it also downloads the titles of the newest commits that touched `bots/`, then prints them
in chat at pre-game with a note on how to update. Both requests are anonymous GETs: nothing is sent and gameplay isn't affected.
To turn it off, set `Customize.Check_For_Updates = false`.

## Development

* The **Lua under `bots/` is the source of truth** in v2. `typescript/` is kept only for reference. Don't run
  `npm run build`, because it would overwrite v2's Lua changes.
* `tools/check_lua.sh`: LuaJIT syntax check of every bot file.
* `tools/test_installer.sh` / `tools/test_installer.ps1`: installer tests against fake Steam folders, including updating from
  a fake GitHub (a local git repo, and a local tarball / zip for downloaded installs). The shell tests run under
  bash 5 and macOS's bash 3.2; the PowerShell tests run under pwsh 7, using symlinks because junctions only exist on Windows.
* **Build stamp:** `bots/funclib/systems/build.lua` holds the build number that the update check compares. Enable the hook once per clone
  with `git config core.hooksPath tools/git-hooks`. After that, every commit that changes `bots/` gets the next build number
  and today's date (HEAD + 1, so retrying a failed commit doesn't skip a number; `--amend` does skip one, which is
  harmless). Pushing to `main` is what makes players see the notice. To skip the bump for one commit, use `OHA_NO_BUILD_BUMP=1 git commit …`.
* `tools/test_update_check.lua`: offline test of the in-game update check (`luajit tools/test_update_check.lua`). The `check`
  command and the hook are covered in `tools/test_installer.sh` (section 10), using a local repo as a stand-in for GitHub.
* `tools/test_fretbots.lua`: runs the real `bots/fretbots.lua` through simulated matches with a mocked server API (vote, roles, bonuses,
  neutral items, rubber band, throttle, all 20 line-ups of 3 humans + 2 bots, changing the difficulty mid-game).
* `tools/test_support_lasthit.lua`: offline test of the support last-hit rule (`luajit tools/test_support_lasthit.lua`).
* `tools/test_illusions_defend.lua`: offline test of the illusion-ignore rule and the defend-priority helpers.
* `tools/test_humanizer.lua`: offline unit test of the reaction-time module with a mocked bot API
  (`luajit tools/test_humanizer.lua`).
* `tools/test_humanizer_v2.lua`: high ground vision, orders on unseen heroes, decision time and illusion guessing.
* `tools/test_team_roam_help.lua`: helping allies versus farm / push, and picking up objective loot.
* `tools/test_map_objectives.lua`: wisdom shrine / watcher assignment and actions.
* `tools/lowercase_paths.py`: the migration that lowercased all paths (safe to run again).
* `git remote upstream` points to forest0xia/dota2bot-OpenHyperAI. The v2 work is on `main`.
