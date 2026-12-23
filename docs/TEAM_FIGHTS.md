# Bot team-fight behavior (OHA v2)

This document explains how the bots decide to join a fight, stay in it, or leave it, and how to tune that.
Each bot picks one active mode at a time: every mode returns a desire from 0 to 1 every ~300 ms, and the highest
one wins (see `CLAUDE.md` → *Mode Desire System*). Nothing tells the team to "team fight" as a whole. A fight
happens because several bots each decide on their own that a fight mode is worth more than farming or pushing.

Files: `bots/mode_team_roam_generic.lua` (help logic), `bots/mode_farm_generic.lua` (leaving the jungle),
`bots/mode_retreat_generic.lua` (leaving the fight), `bots/mode_attack_generic.lua` (attack override for a few heroes),
`bots/funclib/general_utils/bot_mode.lua` and `combat.lua` (shared fight helpers).

## Desire levels that matter for fights

| Mode | Typical desire | Notes |
|---|---|---|
| Valve attack (`BOT_MODE_ATTACK`) | ~0.65 | Valve's built-in C++ mode: the bot fights the enemies right in front of it. Only the heroes in `Utils.BuggyHeroesDueToValveTooLazy` use OHA's override in `funclib/systems/override_generic/mode_attack_generic.lua` (max 0.7). |
| Help a core that is being hit (team_roam) | 0.68 → 0.4 (0.69 → 0.55 at our building) | Post-laning only, see below |
| Help an ally that is being hit (team_roam) | 0.65 → 0.4 (0.68 → 0.55 at our building) | Post-laning only, see below |
| Ignore illusions while alone (team_roam) | 0.68 | Beats Valve's attack mode, see *Illusions* |
| Team-roam target pick (team_roam) | ≤ 0.64 | Only while farming / pushing / defending / attacking / roaming etc.; picks a hero or creep to hit next |
| Farm | ≤ 0.6 | Lower with `Customize.Force_Group_Push_Level`, and ×0.9 → ×0.7 after `Group_Up_Minute` |
| Defend tower | ≤ 0.6 | 0.55 / 0.6 floor while enemy heroes hit the building (`Defend_Priority` 1 / 2); farm yields to it |
| Push tower | ≤ 0.525 | Other team-roam desires above 0.6 are cut to 0.5 while a bot is pushing (`CapForLanePush`); helping an ally or core is exempt, so close fights beat push |
| Retreat | 0 → 0.7, or > 1 to run | HP/mana formula plus number of enemies; values above 1 force a run |

Every help desire is also scaled by the bot's own HP: from full value at 70% HP down to 0 at 25–30% HP.
A hurt bot therefore stays out of fights even if someone needs help.

## Joining a fight

### 1. Help a core that is being hit (`X.ConsiderHelpWhenCoreIsTargeted`)
Only after the laning phase. The bot looks at the **closest allied core** (pos 1–3) within **2000** (cores) /
**2500** (supports), +800 per `TeamFight_Join` step above 1. It joins when all of these are true:

* its own HP is ≥ 40% (≥ 55% if it was hit by a hero in the last 2 s), and it isn't already chasing someone or retreating hard;
* the core has > 20% HP;
* the fight isn't hopeless: enemies near the core ≤ allies near the core + 1;
* it is a **real fight**: the core is below 70% HP, or at least 2 enemies are near it;
* it isn't **already covered**: if the bot is farther than 1600 away and the allies near the core outnumber the enemies by 2, it stays put;
* an enemy is attacking or chasing the core, or hit it in the last 2.5 s.

Desire: 0.68 when the target enemy is within 1000, down to 0.4 at 2500. Beyond 2500 it only joins when that enemy is below 30% HP.
At our own building see *Fights at our own buildings* below.

### 2. Help any ally that is being hit (`ConsiderHelpAlly`)
Only after the laning phase. Same idea, for every allied hero within **2500** (supports) / **2000** (cores; 1600 during
laning), +800 per `TeamFight_Join` step above 1. It skips the check entirely when its own HP is < 45% (< 60% right after being hit).
For each ally in range:

* hopeless fights are skipped (enemies ≤ allies + 1), and so are fights that are already covered (see above);
* an enemy that attacks / chases / hit (last 2 s) the ally only counts when it's a **real fight**: ally < 70% HP or ≥ 2 enemies near it;
* the ally's **own initiation** (the ally is in attack mode on that enemy) is only followed from within **1600**.

The closest qualifying ally wins. Desire: 0.65 within 1000 of that ally, down to 0.4 at 2500.

### Fights at our own buildings (`Defend_Priority`)
After laning, when the ally / core stands within 1000 of one of our living towers, barracks or the ancient
(`Fu.IsLocNearOurBuilding`), the fight is treated as a defence (each step of `Defend_Priority`):

* join radius +800 (help-ally and help-a-core), and farm leaves camps for a team fight there from +800 further;
* the building counts as one more ally in the hopeless and already-covered checks;
* any hit on the ally counts as a real fight (no 70% HP / 2-enemies rule), and an ally's initiation is followed from 2500;
* desire 0.68 (ally) / 0.69 (core) within 1000, down to 0.55 at 3300, so even the far end beats push (0.525).

Retreat also counts a healthy own tower (> 15% HP, within 800) as an extra ally after laning, so bots hold
under it instead of backing off at the first even trade.

### 3. Leaving the jungle (`mode_farm_generic.lua`)
Farming returns 0, so a fight mode or Valve's attack mode can take over, when:

* a **team fight** is going on within **2400** (cores) / **3000** (supports), +800 per `TeamFight_Join` step above 1
  (2000 for very farm-heavy heroes below level 10). A "team fight" (`Fu.GetTeamFightLocation`) means an ally has
  2+ allies in attack mode around it (`Fu.IsInTeamFight`) and 2+ enemies within 1400;
* an ally within 2000 is retreating and is being hit (2+ enemies on it, or damaged by a hero in the last second);
* after `Group_Up_Minute` (22, turbo ×0.6), level 12+ and 3+ allies are pushing / doing Roshan / Tormentor (grouping up).

### 4. Fighting in the lane
During the laning phase none of the help logic runs. Lane trades come from Valve's attack mode and the laning mode.
Bots on OHA's own laning `Think` (pos 4/5, the heroes in `Utils.BuggyHeroesDueToValveTooLazy`, and a pos 1 with a human pos 5)
harass in lane. Supports only do it when at most one enemy creep is close; cores need > 60% HP and at most 2 creeps
hitting them. Other bots use Valve's built-in laning.
A low-HP bot that is being pressured drops its laning desire to 0.05 so retreat can win.

## Defending towers (`funclib/systems/defend.lua`)

The Lua is the source of truth (`typescript/` is reference only). `Defend_Priority` (default 1) changes:

* desire multiplier after laning: T1 ×(1 + prio) (was ×1), T2 ×(3 + prio) (was ×3), T3+ ×5 as before;
* `ShouldDefend` with 2 enemies near the building: both supports respond (was the closest one), the carry from
  3200 + 800 × prio;
* while an enemy hero is hitting the building (an enemy hero within 1200 has it as its attack target), the bots that
  `ShouldDefend` picks for that building (role-aware) and that can get there in time get a floor of 0.55 (prio 1) / 0.6 (prio 2). Not in hopeless fights, not during laning;
* farm: when this bot's own defend desire (`bot._defendDesireByLane`, last second) is ≥ 0.4, farm returns 0.05 below it
  and drops its 3 s commitment floor, so defend wins the farm/defend tie at 0.6.

## Illusions (`Fu.GetIgnorableIllusions`, team_roam)

Valve's attack mode happily hits enemy illusions until they expire. When a bot is **alone** (no allied hero within
1200, via `GetUnitList` so it also works in LAN sandboxes), has at least 35% HP, and only illusions are around (no real enemy hero visible within 1600, none that went into the fog within 1200 in
the last 0.5-3 s) and it is busy with them (attacking one, or in attack mode), team_roam takes over at 0.68 and:

1. finishes an illusion that dies in about two hits and is in range;
2. otherwise hits the weakest creep within 900 (after laning also neutrals within 700; during laning only last hits);
3. otherwise walks to the closest ally hero (within 6000) or back to its lane front;
4. once there with nothing else to do, it may hit the closest illusion.

It stays on while the conditions hold. Illusions that would deal > 35% of the bot's HP in 5 s, Tempest Double and Meepo
clones are never ignored. Detection is `Fu.IsSuspiciousIllusion` (illusion modifiers, dead owner, level mismatch).

## Staying in or leaving a fight (`mode_retreat_generic.lua`)

Retreat desire starts from a curve over `HP × 0.8 + mana × 0.2` (5 s of regen projected), then:

* **+** per extra enemy over allies nearby, and +0.25 if we're not stronger (`Fu.WeAreStronger`, a power estimate of
  all heroes in range) and not outnumbering them. Enemies seen in the last 5 s within 3200 count even in the fog;
* an ally with Aegis or a ready WK reincarnation counts as an extra ally; Shallow Grave, False Promise, Satanic
  and Slark's Shadow Dance lower the desire;
* **+** when enemies are on our high ground and we're outnumbered;
* **−** when no enemies or towers are around, and during laning when nothing is hitting the bot.

`X.ShouldRun` returns a run duration, which beats every other mode. It fires for Medusa's Stone Gaze, a low-HP walk
home that regen won't fix, Muerta's ultimate / Bristleback's quills about to kill the bot, standing next to the
enemy fountain or a high-ground tower and barracks, and early-game chases deep in enemy territory against a target it
can't kill. Separate checks (`X.GetUnitDesire`, `X.RetreatWhenTowerTargetedDesire`) handle summons and illusions
hitting the bot, and tower aggro.

## Settings (`bots/customize/general.lua` or `game/customize_v2/general.lua`)

```lua
Customize.TeamPlay = {
    TeamFight_Join = 1,     -- 0 = v2 help logic off, 1 = default, 2/3 = +800 / +1600 join radius
    Group_Up_Minute = 22,   -- after this minute farm tapers off and bots group for objectives
    Defend_Priority = 1,    -- 0 = old defend behaviour, 1 = default, 2 = even more eager (see above)
}
Customize.Force_Group_Push_Level = 1  -- 2 / 3 = farm desire ×0.65 / ×0.3 (more grouping)
```

## Tuning notes

* **Bots too eager:** lower the help desires (`helpDesire` in `GetDesireHelper`), the radii in
  `ConsiderHelpAlly` / `X.ConsiderHelpWhenCoreIsTargeted`, or the farm `nJoinDist`. Keep the help desires below
  ~0.7: at 0.7+ they override retreat's middle values and bots fight on at low HP.
* **Bots too passive / farming while the team dies:** raise `TeamFight_Join` first. If that isn't enough, raise the
  far end of the help desire (0.4) above farm's 0.6 cap, but keep it under 0.7.
* **Desire landmarks:** push 0.525 < farm/defend 0.6 < Valve attack 0.65 < OHA override 0.7 (`BOT_MODE_DESIRE_ABSOLUTE`).
  A help desire above 0.6 pulls a bot off farm or push. Above 0.65 it also overrides Valve's attack mode, so the
  bot changes target to the ally's fight.
* **LAN sandboxes:** `ConsiderHelpAlly`, `Fu.GetClosestCore` and `Fu.GetTeamFightLocation` iterate `GetTeamMember`,
  which other code in this repo notes can return only the bot itself in LAN per-bot sandboxes. If that's the case in
  a lobby, these help paths don't trigger there and fights come from Valve's attack mode alone.

## History

* Upstream: help-ally 0.4 flat within 3500; supports left camps for fights within 2500, cores only from level 18.
  Help-a-core up to 0.85 within 3500, but `Fu.GetClosestCore` tested the bot instead of the member, so it fired
  for core bots on *any* ally and never for supports.
* v2 first version: help-ally 0.72 within 3500 on any hit; farm left camps at 3200 / 4000. Bots fought constantly.
* v2 calmer: real-fight and already-covered checks, smaller radii, desires capped at 0.65 / 0.68,
  and `Fu.GetClosestCore` fixed.
* v2 now: the numbers above, plus `Defend_Priority` (tower defence and fights at our buildings weigh more) and
  ignoring illusions while alone.
