# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project

SourceMod (SourcePawn) plugins that bring Killing Floor 1 perks to Left 4 Dead 2, for survivors and for each infected class. The project is three plugins (see below). The tracking plugin doubles as a statistics plugin: it records a breakdown of how progress was earned, not just perk totals.

Do not use wiki.killingfloor.com as a source. It is compromised.

`docs/kf1_requirements.md` records every perk's KF1 requirements, their sources, and the values the plugin uses (with open mismatches). Any ladder change must update it in the same commit, with a source.

The Firebug and Demolitions ladders (10,000 … 3,500,000) are intentionally lower than KF1's (25,000 … 5,500,000), because L4D2 has no fire weapons and almost no demolitions weapons. This was the user's decision. Do not change them to match KF1.

`README.md` still describes only `l4d2_kf_perks` (v1).

## Build & deploy

```
./build.sh                 # compile, push to the local L4D2 server, reload all 3 plugins
./build.sh --no-reload     # compile and push, don't reload
./build.sh --no-push       # compile only -> addons/sourcemod/plugins/l4d2_kf_perks.smx
./build.sh --force-config  # also overwrite the server's configs/kf_perks.cfg
```

- `build.sh` uses the compiler bundled with the server at `~/left4dead2/left4dead2/addons/sourcemod/scripting/` (SourceMod 1.11). The server is 32-bit, so this is `spcomp`, not `spcomp64`.
- It adds the server's include directory to the include path, which supplies `sdkhooks`, `sdktools`, `left4dhooks`, etc.
- `SERVER_SM=/path/to/addons/sourcemod` overrides the target server, but `l4d2_` plugins are refused anywhere except a `left4dead2` server.
- Pushing never overwrites an existing server-side `kf_perks.cfg` unless you pass `--force-config`.
- Pushing then sends `sm plugins reload <plugin>` for each plugin to the server's `left4dead2` screen session (`SERVER_SCREEN` overrides, together with `SERVER_SM`), `l4d2_kf_perks` first because the others use its natives.
- Compiled `.smx` files are gitignored.

There are no automated tests. Verify in game with `kf_debug 1`, which prints every XP gain and the perk each hit counted for to the earning player's console. `sm_kf_setstat <target> <perk> <value>` forces level changes.

## The three plugins: what goes where

| Plugin | Role | Owns |
|---|---|---|
| `l4d2_kf_perks` | All perk **tracking**: XP, levels, stats, persistence, perk-change rules | XP sources, `configs/kf_perks.cfg`, the database, `!perkstats`/`!kfstats`/`!top10`, match results, hidden ratings, admin commands (`sm_kf_setstat`, `sm_kf_rating`, `sm_kf_ratingtop`), `kf_debug`, `kf_announce`, `kf_rewards_enabled`, `kf_xp_multiplier`, `kf_perk_change_anytime`, `kf_rating_log` |
| `l4d2_kf_bonuses` | Bonuses applied **automatically**, non-negotiable: the player doesn't choose them | Everything that changes gameplay by perk level without a menu: heal floors, speed, lasers, upgraded ammo, infinite packs, door repair, witch/item outlines, crawl speed |
| `l4d2_kf_loadouts` | The `!perk` (info) and `!perks` (change perk) commands, and things the survivor **chooses** for their loadout, gated by level | `!perk` info panel, `!perks` perk-selection menu (calls `KF_SelectPerk`), default weapon per perk (clientprefs), `kf_loadouts_enabled` |

Deciding where a new feature goes:
- Counts progress, records a stat, or changes how levels are computed → `l4d2_kf_perks`. If a bonus plugin produces the progress (e.g. Support door repair), the bonus plugin detects it and reports it with `KF_AddStat`/`KF_AddPerkStat`; the stat and its ladder live in `l4d2_kf_perks`.
- Always on for a perk/level, no player choice → `l4d2_kf_bonuses`.
- Player picks it from `!perk` (default weapon) → `l4d2_kf_loadouts`.
- Every new bonus must also add its description line in its plugin's `KF_OnListPerkBonuses` (shown by `!perk`), using the same constants as the bonus.
- Never put XP logic in the reward plugins or rewards in the tracking plugin. Never add a fourth plugin without the user's explicit permission.

Shared rules:
- The reward plugins use only the natives and forwards in `scripting/include/l4d2_kf_perks.inc` (all marked optional). A new cross-plugin need means a new native/forward there, implemented in `l4d2_kf_perks`.
- Every reward must check `KF_AreRewardsEnabled()` (`kf_rewards_enabled`: turns off all rewards while XP keeps tracking).
- Rewards key off the **selected** perk (`KF_GetClientPerk`) and its level (`KF_GetPerkLevel`), and only for loaded human survivors (`KF_IsClientLoaded`, not bots).
- Perk selection: free until `player_left_start_area`, then one change per round, unless `kf_perk_change_anytime 1`. Rules live in `l4d2_kf_perks` (`SelectPerk`/`KF_CanChangePerk`).
- Spawn-time rewards share one timeline: loadouts gives the default weapon at `player_spawn` + 1.0 s, bonuses applies weapon upgrades (laser, upgraded ammo) at + 1.5 s, so they land on the default weapon. Both also react to `KF_OnPerkSelected` and to pickups while still in the start area.
- Debug output goes through `kf_debug 1` to the player's console. Keep new player-facing messages out of chat.
- Tier rule for loadouts: incendiary/explosive packs stay level 6 default weapons (at level 5 they'd be used to farm level 5 → 6 in one map).

## `l4d2_kf_perks` (tracking)

All XP logic is in `addons/sourcemod/scripting/l4d2_kf_perks.sp`. The public API (the `KFPerk` enum, natives, forwards) is in `scripting/include/l4d2_kf_perks.inc`. Level thresholds and Medic point values are in `configs/kf_perks.cfg`.


**Perk indices:** 0–8 are survivor perks (`SURVIVOR_PERK_COUNT`, Medic..Demolitions, Survivalist, Gunslinger) and 9–15 are infected perks (`FIRST_INFECTED_PERK`, Smoker..Tank). They are plain `int`s internally (`PERK_COUNT`). Order must match the `KFPerk` enum, the `g_sPerkKeys`/`g_sDefaultNames`/`g_iDefaultThresholds` arrays, and the `perk` column stored in the database. Reordering changes what saved rows mean. v2.1 reordered them without a migration, because no real progress existed yet. Use `view_as<int>(Perk_X)` to convert.

**Progress model (KF1-style):** every perk accumulates its own raw stat all the time, whichever perk is selected. The level is derived as the number of thresholds that stat has reached. All gains go through `AddStat()`, which applies `kf_xp_multiplier` and carries fractional leftovers, then `UpdateLevel()`, which handles the announcement (`kf_announce`: 0 nowhere, 1 all chat, 2 the player's team's chat + others' consoles, 3 consoles only (default), 4 chat + consoles, as in `l4d2_finale_bonus`; or admin flag letter(s), e.g. `a`: chat + console only to players with that flag or root; no cvar bounds so letters aren't clamped, parsed by `GetAnnounceMode`), sound and `KF_OnPerkLevelUp` forward. Only loaded human players earn progress: survivors via `IsEarningSurvivor`, and infected via `IsEarningInfected`, which doesn't require being alive.

**XP sources:**
- **Damage perks** (Support, Commando, Berserker, Firebug, Demolitions, Gunslinger):
  - SDKHooks `OnTakeDamageAlive` pre/post are attached to clients and to `infected`/`witch` entities.
  - The pre hook records health. The post hook credits only the health actually removed, so overkill doesn't count.
  - `ClassifyDamage()` picks the perk, in priority order:
    1. Fire (`DMG_BURN`, `inferno`, `entityflame`) → Firebug.
    2. Non-weapon blast (pipe bomb, grenade launcher, propane/oxygen) → Demolitions.
    3. Incendiary/explosive upgraded ammo → Firebug/Demolitions. Detected by `GetUpgradedShotBits()`, using state cached in the `weapon_fire` event so the last upgraded round still counts.
    4. The weapon classname, through the `g_hWeaponPerk` StringMap.
  - Pistol, dual-pistol and magnum damage → Gunslinger.
  - Sniper entries in that map exist only so upgraded ammo is detected on them. They give no damage XP.
  - `ClassifyDamage` also returns a breakdown named stat for the hit: per weapon (`dmg_*`), fire source (`fire_*`) or explosive source (`demo_*`).
  - The post hook also adds `dmg_to_common/special/witch/tank`.
- **Sharpshooter:** headshot kills with any gun (`g_hGunClass` / `GetGunClassById`). It comes from `player_death` (special infected and witches) and `infected_death` (commons). Witches are excluded from `infected_death` so they aren't counted twice. Breakdown: `hs_kills_*` by victim and by gun class.
- **Survivalist:** every kill, through the same two events. Each kill adds one `kills_*` named stat (common, each SI class, witch) and +1 to the perk.
- **Commando:** damage as above. Its second requirement, `commando_witch_kills`, counts witches killed (killing blow, from `player_death`) with an SMG or rifle, including the M60. It replaces KF1's Stalker kills, and the default ladder is KF1's divided by 10.
- **Gunslinger:** damage as above. Its second requirement, `gunslinger_headshots`, counts every head hit (`OnTraceAttack`, hitgroup 1) with any pistol. It's KF2-style, so the hit doesn't need to kill.
- **Support:** shotgun damage as above. Its second requirement, `support_door_repair`, is door health repaired by any survivor's bullets, whatever perk is selected, as KF1 credits welding points to anyone (KF1 welding points, same ladder: 2000…370000). It is fed by `l4d2_kf_bonuses` through `KF_AddStat`.
- **Medic:**
  - Points come from the `heal_success` (self-heals excluded), `defibrillator_used` and `weapon_given` events. Each source also has a named stat.
  - Its second requirement, `medic_saves`, adds together pin saves (`saved_from_*`), `revives` and `ledge_saves`:
    - Sources: `tongue_pull_stopped`/`choke_stopped`, `pounce_stopped`, `jockey_ride_end`/`charger_*_end` (`rescuer` field), and `revive_success`.
    - A survivor who kills an SI while it is pinning a teammate also gets a save. The pin is cached in the pre-damage hook (`g_iPinVictim`).
    - `CreditSave` ignores a second credit for the same rescued survivor within 0.5 s.

**Infected perks:**
- The perk is the player's class (`m_zombieClass` → `ZombieClassToPerk`). It can't be selected, and the infected `!perk` menu is read-only.
- XP is health removed from survivors, permanent + temp. A hit that incaps credits only the pre-hit total. It is handled in `OnSurvivorDamaged`, called from the same `OnTakeDamageAlive` post hook.
- Every hit adds raw damage to a **named stat** (main attack vs right click, see `g_sStatNames` / `ClassifyInfectedHit`) and `AddStat`s the class perk.
  - Tank: rock = `tank_rock` inflictor, hittable = physics props, otherwise punch.
  - Spitter: acid = `insect_swarm`.
  - Others: main attack if the victim is pinned by the attacker or the attacker is charging/lunging, otherwise claw.
- Boomer:
  - Bile-assist damage = common infected hitting a survivor in `g_iBiledBy`.
  - `boomer_boomed` counts survivors boomed via `player_now_it`, once per coat of bile.
  - It is the Boomer's **second requirement** (`g_iReqStat`/`levels_boomed`). `CalcPerkLevel` = min(main level, requirement level).
- Second requirements are set up with `SetupReq()` in `LoadPerkConfig`: Boomer `levels_boomed`, Medic `levels_saves`, Commando `levels_witches`, Gunslinger `levels_headshots`, Support `levels_repair`.

**`!top10`:** ranks every player in the database by the sum of their perk levels in the list; equal sums fall back to most perks at the highest level, then the next level down, and so on (`CompareTopHist`). So 6,0,0,0,0,0 beats 1,1,1,1,1,1 (same sum, higher level) and 6,0,0,0,0,1 beats both. Players with the same multiset of levels tie and share a rank (competition ranking 1, 2, 2, 4); every player ranked 10 or better is shown, plus the caller's own rank if lower. Survivors (and spectators) see the survivor-perk list, infected players the infected-perk list; `sm_top10 survivor|infected` picks one. Offline players' levels are computed from `kf_perk_stats` + second-requirement rows in `kf_stats` (`CalcLevelFrom`); loaded online players use their in-memory `g_iLevel`. Players with every level 0 are left out. Output is a menu panel plus a per-perk breakdown in the console (nothing in chat). 3 s per-player cooldown.

**Match results** (named stats, public in `!kfstats` "Matches"; need left4dhooks, `GetMatchMode()` from `L4D_GetGameModeType()`):
- Versus: a half runs from `player_left_start_area` to `L4D2_OnEndVersusModeRound_Post`. The campaign scores read after the first half (`L4D2_GetVersusCampaignScores`, unchanged until the second half) are the base; `L4D_OnSetCampaignScores_Post` (after other plugins' bonuses, e.g. `l4d2_finale_escape_bonus`) gives each logical team's map gain → `vs_map_wins/losses`, and on `L4D_IsMissionFinalMap()` the higher campaign score → `vs_campaign_wins/losses`. Credited in `_Post`, after the second half's players are recorded. Ties credit nobody.
- Scavenge: a half runs from `scavenge_round_start` to `round_end`. The round goes to the logical team whose `m_iScavengeMatchScore` rose (1 s after the second half's `round_end`), the match to a round winner past `m_nRoundLimit` / 2 → `scav_round_*`, `scav_match_*`.
- Coop: `map_transition` / `finale_win` → `coop_map_wins` / `coop_campaign_wins` for living human survivors.
- Who played for which team: per half, seconds on each side (`g_fSideTime`, from `player_team`); a human counts if on a side for ≥ 25% (`PARTICIPATION_MIN`) of a half ≥ 60 s, and `g_iMapTeam` = the logical team (`(side == survivor) != m_bAreTeamsFlipped` → A) they last counted for.
- Also: `survivor_dmg_taken` (health removed while not incapped, any source), `survivor_incaps`, `survivor_deaths`, `scav_cans_poured`, `lives_<class>` (`L4D_OnMaterializeFromGhost`, human `tank_spawn`).

**Hidden ratings** (admins only; never print them to players or through `kf_debug`):
- Table `kf_ratings` (steamid, rating_key, rating, halves), separate from `kf_stats` so `!kfstats` never lists them. Keys `vs_surv`, `vs_inf`, `scav_surv`, `scav_inf`; versus halves change only `vs_*`, scavenge halves only `scav_*`; coop/survival none. Start 1500.
- Per half (`RateHalf`), for each counted human: `(team + ind) × participation`. `team = K × (S − E)`, K = 40 for a rating's first 20 halves then 20, E = Elo expectation from the two sides' average ratings as the teams stand (bots 1500). S for survivors (infected 1 − S): versus 1.0 if they reached the saferoom (`L4D2_OnEndVersusModeRound` `countSurvivors`), else 0.9 × furthest flow / map max flow (sampled every 1 s); scavenge cans poured / `m_nScavengeItemsGoal`. `ind = K/2 × clamp((P − mean P) / mean P, −1, 1)` among the side's counted humans (0 with fewer than 2).
- Survivor P: weighted named stats gained during the half (`g_fSurvWeight`, `PERF_*`: SI/tank/witch damage 1, common 0.25, saves 100, heal HP 1, defibs 50, damage taken −0.5, cans 200), floor 0. Infected P: Σ damage / class average ÷ lives this half, so each life is judged against its class and dead lives with no damage pull it down. Both accumulate in `AddHalfPerf`, called from `AddNamedStat` while a half is live.
- Class averages: server-wide damage and lives per class in `kf_class_avg` (only counted in versus/scavenge halves), used after 100 lives (Tank 20); before that `g_fDefaultClassAvg` (rough guesses).
- Leaving during a live half (`player_disconnect`) applies a loss (S = 0) for each side played ≥ 25% so far.
- Because survivors usually score S > 0.5 on a map, the survivor pool settles above the infected pool until E matches the average S. Compare ratings only within one key.
- `kf_rating_log 1` logs every update's inputs to `logs/kf_ratings.log`, for tuning. `sm_kf_rating [target]` and `sm_kf_ratingtop <key>` (top 20 from the database, after a save) are ADMFLAG_ROOT, console only.

**Named stats:** stored in `kf_stats` by **name**, so their enum order is free. Add new stats by appending to the enum and to `g_sStatNames`. Unlike perk indices, they need no migration.

**Persistence:**
- Connects to the `"killingfloor"` entry in databases.cfg if it exists, otherwise `"storage-local"` (SQLite).
- SQL must stay portable between SQLite and MySQL: `REPLACE INTO`, plain `CREATE TABLE IF NOT EXISTS`.
- Tables: `kf_players` (selected survivor perk), `kf_perk_stats` (one row per steamid and perk), `kf_stats` (named statistics; only dirty ones are written), `kf_ratings` (hidden ratings) and `kf_class_avg` (server-wide infected damage/lives per class; loaded once and added to the session's counts, written whole by `SaveAll`).
- Loading is a threaded transaction keyed by userid, so a late callback can't land on a different player.
- Saves write only players whose data changed (`g_bDirty`). They happen on disconnect, `round_end`, `map_transition`, `OnMapEnd` and a repeating timer.

## `l4d2_kf_loadouts` (`!perk`, `!perks` and default weapons)

The two commands are different on purpose:
- `!perk` (`ShowPerkInfo`, a Panel, also printed to the client console) shows the current perk (survivors: selected perk; infected: their class) with its level, the progress needed for the next level (`KF_FormatPerkProgress`), and every bonus granted at the current level. It never changes perk. Bonus lines come from `KF_ListPerkBonuses` (native in `l4d2_kf_perks`, which fires the `KF_OnListPerkBonuses` forward; `l4d2_kf_bonuses` answers it with its own constants), plus the default weapon line added by loadouts itself. Its only item is "Choose default weapon" (level 5+).
- `!perks` (`ShowPerkMenu`) lists every survivor perk with level and progress and is the only place to change perk; infected get a read-only list (`ShowInfectedMenu`). After a change it shows `!perk` for the new perk.

Perk selection goes through `KF_SelectPerk` (change rules stay in `l4d2_kf_perks`). A survivor whose selected perk is level 5+ (`MIN_LEVEL`) can choose one "default weapon" per perk (clientprefs cookie `kf_default_weapon_<perk>`), from the items that perk levels with (`g_Items`, following `BuildWeaponMaps`/`ClassifyDamage`): Medic medkit/defib/pills/adrenaline, Support shotguns, Commando SMGs+rifles, Sharpshooter snipers, Berserker melee+chainsaw, Firebug molotov/incendiary pack, Demolitions grenade launcher/pipe bomb/explosive pack, Gunslinger dual pistols/magnum. Survivalist (jack of all trades) can choose every perk's guns and melee weapons (primary/secondary slot items) at their own tier, except the grenade launcher, chainsaw, molotov and pipe bomb (`IF_NO_SURVIVALIST`); no medical items, throwables or ammo packs (`IsItemForPerk`). Each item has a tier (`Item.level`): level 5 = tier 1 (pills, adrenaline, pump/chrome, the three SMGs, hunting rifle, Scout, blunt melee (bat, cricket bat, crowbar, guitar, frying pan, golf club, nightstick, shovel), molotov, pipe bomb, dual pistols); level 6 = everything, adding tier 2 (medkit, defib, auto/SPAS, all rifles incl. M60, military sniper, AWP, sharp melee (fire axe, katana, knife, machete, pitchfork) and chainsaw, incendiary/explosive packs, grenade launcher, magnum). Locked items show greyed out with their level. Given once per life (`player_spawn` + 1 s, or when progress/cookies load later), only into an empty slot or replacing a single default pistol (secondary items). A perk or choice change before leaving the start area takes back the item it gave and gives the new one; later changes apply next spawn. A melee the map doesn't allow falls back to the pistol and tells the player. `kf_loadouts_enabled` toggles it; `kf_debug 1` logs grants.

## `l4d2_kf_bonuses` (automatic bonuses)

Each bonus is also documented in the header comment of `l4d2_kf_bonuses.sp`; keep both in sync.

- Medic heal floor: a medkit used by a Medic (including on themselves) heals the subject to at least 85/90/95/100 hp at level 3/4/5/6+ (`g_iMedicHealTo`), applied a frame after `heal_success`, capped at max health. Does not add Medic XP.
- Door repair: a bullet or shotgun pellet (`DMG_BULLET`/`DMG_BUCKSHOT`, not burn/blast) hitting `prop_door_rotating`/`_checkpoint` from any human survivor is blocked in an `SDKHook_TraceAttack` hook (melee never connects with doors, and TraceAttack fires for bullets whether or not the game lets them damage doors) and instead restores that much `m_iHealth`, capped at the health the door spawned with (`g_iDoorMaxHealth`, from `SpawnPost`). A Support survivor's cap is spawn health × (1 + 0.25 × Support level) (`DOOR_OVERHEAL_PER_LEVEL`, capped at level 6: 125%…250%), like KF1's weld speed +25%/level. A door already above the hitter's cap is left unchanged (survivor bullets never damage doors while rewards are on). The HP restored goes to the `support_door_repair` named stat (via `KF_AddStat`), Support's second requirement, but only HP the door really lost to damage (`g_iDoorDebt`, from `OnTakeDamage` pre/post) plus new overheal above its highest health so far (`g_iDoorPeak`); shooting a door at its cap, or one the game set back by itself, gives no points (the door is still healed).
- Spotting outlines: witches get an outline only Commandos see, within a Fibonacci distance (`g_fSpotMeters`: 1/1/2/3/5/8/13 m for levels 0-6, `UNITS_PER_METER` 39.37; KF1's 4-16 m showed too much), measured from the nearest point on the player's feet-to-eyes segment. Medic/Firebug/Demolitions/Sharpshooter get the same outline at the same distances on their items (`GetItemGlowKind`, classname minus `_spawn`, or `m_weaponID` for a generic `weapon_spawn`), following `ClassifyDamage`: Medic medkit/defib/pills/adrenaline; Firebug molotov/gas can/fireworks crate/incendiary pack; Demolitions pipe bomb/propane/oxygen/grenade launcher/explosive pack; Sharpshooter laser sight upgrades (`upgrade_laser_sight`, `GLOW_LASER`). Items use the default item outline colour (179,179,255, from `cl_glow_item_r/g/b` 0.7/0.7/1.0); witches stay red. Each target gets an invisible (alpha 0) bone-merged `prop_dynamic_override` copy with a constant glow; `SDKHook_SetTransmit` sends it only to living human survivors of that perk (`g_GlowPerk`) within range; carried items (`m_hOwnerEntity`/`m_hOwner` a client) aren't sent. Removed on `witch_killed` / `OnEntityDestroyed`. `CreateGlow`/`RemoveGlow`/`OnGlowTransmit` are shared.
- Gunslinger crawl (moved from Survivalist, which now has no bonus): incapped crawl speed = `survivor_crawl_speed` × (1 + 0.25 × Gunslinger level) (`CRAWL_BONUS_PER_LEVEL`). The cvar is global, so it is set to the player's value in `SDKHook_PreThink` and restored in `PostThink` (`SetFloat` without replicate/notify; the change hook ignores our own swaps), and `SendConVarValue` gives the client the same value for prediction. `l4d2_kf_bonuses` forces `survivor_allow_crawling 1` while loaded (on load, `OnConfigsExecuted`, and a change hook that reverts any 0) and restores the previous value in `OnPluginEnd`.
- Gunslinger incapped accuracy: `survivor_incapacitated_accuracy_penalty` × (1 − level/6) (`DOWNED_ACCURACY_MAX_LEVEL`, capped at 6: −17/33/50/67/83/100%). The game reads it only in `CTerrorGun::UpdateSpread` (from `ItemPostFrame`, inside the player's PostThink) and skips the magnum, which never has the penalty. So the cvar is swapped in `SDKHook_PostThink` and restored in `PostThinkPost` (not PreThink/PostThink like crawl), and `SendConVarValue` gives the client the same value (the cvar is replicated).
- Medic pills: bonus temp health by level from level 0 (`g_iMedicPillsBonus`: +5/+10/+15/+20/+25 at 0-4, +35 at 5, +50 at 6+), added a frame after `pills_used`, capped at max health. Medic adrenaline: +1 s per level from level 0 (`(level + 1) * ADRENALINE_SECONDS_PER_LEVEL`, +1..+7 s), added a frame after `adrenaline_used` by extending the CountdownTimer at `m_bAdrenalineActive` - 12 (+4 duration, +8 end time). Pills/adrenaline a Medic passes (`weapon_given`) are tagged with the giver's Medic level + 1 on the entity (`g_iItemMedicLevel`), and the tag follows the item through drops/re-passes. Because the entity may be gone by the use event, each client's held tag is snapshotted on `SDKHook_WeaponEquipPost` and on `weapon_given` (`g_iHeldMedicLevel`). The user gets the bonus for the higher of their own Medic level and the item's tag.
- Medic movement: +2.5% per Medic level, 1-6 (`MEDIC_SPEED_PER_LEVEL`, capped at `SPEED_MAX_LEVEL`, +15%), while Medic is selected and not incapped. Set in `PreThink` via `m_flLaggedMovementValue` (networked, so prediction matches); a value some other plugin set is left alone until it returns to 1.0 (`g_fSpeedSet`), and ours is reset to 1.0 in `OnPluginEnd`. Berserker movement: +2.5% per level, 1-6 (`WEAPON_SPEED_PER_LEVEL`) while the active weapon is `weapon_melee` or `weapon_chainsaw` (CS:S knife style); Gunslinger the same while a pistol/dual pistols/magnum is active. Berserker chainsaw fuel: a fresh chainsaw (`m_iClip1` == 30, `CHAINSAW_BASE_FUEL`) picked up by a Berserker gets +25%/level fuel (`CHAINSAW_FUEL_PER_LEVEL`, floor: 37/45/52/60/67/75), set a frame after `WeaponEquipPost`; it stays in that chainsaw. Same code path (`GetPerkSpeed`/`UpdatePerkSpeed`); all speed bonuses cap at `SPEED_MAX_LEVEL`.
- Sharpshooter: at level 6+ (`SHARPSHOOTER_LASER_LEVEL`) the primary gets a laser sight (`m_upgradeBitVec` bit 4, `UPGRADE_LASER`): the primary held 1.5 s after `player_spawn` (after the loadouts default weapon at 1.0 s), any primary equipped before `player_left_start_area` (`SDKHook_WeaponEquipPost`), and the held primary when Sharpshooter is selected in the start area. The laser stays on that weapon.
- Gunslinger: from level 1, capped at 6 (`GUNSLINGER_MAX_LEVEL`), pistols/magnum only. Magazine: +5 per pistol per level (`GUNSLINGER_PISTOL_PER_LEVEL`; single 15→45, dual 30→90) and +4 magnum per level (`GUNSLINGER_MAGNUM_PER_LEVEL`; 8→32). Pistols have unlimited reserve, so a finished reload fills to the game's size; `OnClientPostThinkPost` sees `m_bInReload` end on the still-active weapon and sets `m_iClip1` to the bigger size (and learns the game's size into `g_iBaseClip`). To allow reloading a magazine the game thinks is full, `OnPlayerRunCmd` lowers the clip to game size − 1 when R is pressed (`g_iSavedClip`) and gives it back if the reload doesn't start or is cancelled. A full pistol picked up (`WeaponEquipPost`) is filled to the bigger size. The same code (`GetMagKind`/`GetMagLevel`/`GetMagSize`/`FinishMagReload`) gives Demolitions a Fibonacci grenade launcher magazine by level 0-6: 1, 1, 2, 3, 5, 8, 13 (`g_iGrenadeLauncherClip`); the grenade launcher's reserve is limited, so extra rounds are taken from `m_iAmmo[m_iPrimaryAmmoType]` (`TopUpClip`), and a forced reload counts the rounds the game loaded on top of the saved count. Fire rate +2.5% per level (`GUNSLINGER_ROF_PER_LEVEL`): after a `weapon_fire`, `m_flNextPrimaryAttack` is shortened to now + (delay / (1 + 0.025 × level)).
- Firebug/Demolitions spawn ammo: at level 1+ (`SPAWN_AMMO_LEVEL`) one clip of incendiary/explosive ammo goes into the primary once per life (`g_bSpawnAmmoGiven`), at the same points as the laser (spawn + 1.5 s, primary equipped before leaving the start area, perk picked in the start area): sets `m_upgradeBitVec` bit 0/1 and `m_nUpgradedPrimaryAmmoLoaded` = current `m_iClip1`. Skips the M60/grenade launcher and a gun that already has upgraded ammo loaded.
- Firebug/Demolitions: an incendiary pack deployed by a level 3+ Firebug, or an explosive pack by a level 3+ Demolitions (selected perk and level checked when it's put down, `INFINITE_AMMO_PACK_LEVEL`), never runs out: `m_iUsedBySurvivorsMask` is cleared on spawn and in an `SDKHook_Use` pre hook, so nobody is "already used" and the pack is never used up. Deployer = the pack's `m_hOwnerEntity` if it's a client, else the nearest survivor (200 u) who fired `upgrade_pack_begin` holding the same pack type in the last 10 s. In a finale (`finale_start`/`gauntlet_finale_start`, reset on `round_start`/map start) each survivor gets one use of these packs per 5 minutes (`FINALE_PACK_COOLDOWN`): the cooldown starts on `upgrade_pack_used` (pack from `upgradeid`, else the nearest infinite pack within 128 u), and the Use pre hook returns `Plugin_Handled` with a hint showing the time left while it runs.

## Items to verify in game
- Upgraded-ammo detection on the last round of the magazine.
- Attacker credit for propane, oxygen and gas can explosions.
- Whether witch headshot kills fire `player_death`.
- Infected hit classification (main vs claw) for each class, especially hunter pounce-landing and charger impact damage. The `kf_debug` line prints inflictor/weapon/stat.
- Whether tank rock and hittable damage credit the Tank as attacker, and whether acid credits the Spitter after death.
- Whether `player_now_it` fires again on a re-bile, and its `attacker` for boomer explosions.
- Common infected damage in versus (`cvarlist z_attack`) and SI claw values (`cvarlist pz_claw`).
- Pin-save events: `rescuer` on `jockey_ride_end`/`charger_carry_end`/`charger_pummel_end`, and the rescuer in `pounce_stopped` and `tongue_pull_stopped`. Each rescue must count exactly once.
- `m_isDualWielding` on dual pistols, and whether TraceAttack reports hitgroup 1 on common infected.
- The `weapon` string in `player_death` for a witch kill (Commando `commando_witch_kills` needs it to resolve to an SMG/rifle).
- Default weapons: a melee on maps whose mission file doesn't list it (should fall back to the pistol and tell the player), that two `give pistol` calls produce dual pistols, that the given guns have reserve ammo, and that clientprefs cookies are cached before the spawn timer (otherwise `OnClientCookiesCached` grants it).
- Medic heal bonus: that the floor sticks after `heal_success` (applied next frame) and that the HUD shows it.
- Spotting outlines (witch and items): that an alpha-0 bone-merged copy still draws its glow (and doesn't draw the model), that SetTransmit hides it from other players, and the bride witch model; for items, that `m_ModelName` on a dropped weapon is its world model, that static item models bone-merge, whether map gas cans/propane spawn as `weapon_gascan`/`weapon_propanetank` (not `prop_physics`), and that `upgrade_spawn` laser sights exist as `upgrade_laser_sight` entities with a model.
- Sharpshooter laser: that setting `m_upgradeBitVec` bit 4 shows the laser on the client (not just server-side), and on the M60/grenade launcher.
- Berserker chainsaw fuel: that the fuel HUD copes with more than 30 and that the chainsaw keeps running until the extra fuel is used.
- Gunslinger/grenade launcher magazines: that the HUD shows the bigger magazine (and the grenade launcher reserve drops by the extra rounds), that the grenade launcher fires its extra rounds without a reload between each, that the forced reload at a game-full clip plays normally (no flicker), what happens to the clip when a second pistol makes dual pistols, and that the faster fire rate doesn't stutter from client prediction (the client predicts the script cycle time).
- Firebug/Demolitions spawn ammo: that the client shows the upgraded rounds (HUD counter, tracer/fire effects) after setting the props server-side, and that a reload clears them like a used pack does.
- Infinite ammo packs: whether `m_hOwnerEntity` is the deployer (else the `upgrade_pack_begin` match is used), that clearing `m_iUsedBySurvivorsMask` in the Use pre hook lets the same player reuse it (no "already used" hint) and keeps the pack from disappearing; that `finale_start` fires on every finale type and `upgrade_pack_used` carries `upgradeid`; that blocking Use stops the hold-E progress bar cleanly.
- Medic/Berserker movement: that `m_flLaggedMovementValue` doesn't also speed up other actions noticeably (reload, healing, ladder use) and that it doesn't rubber-band.
- Gunslinger crawl: that incapped crawl movement reads `survivor_crawl_speed` between PreThink and PostThink (if it's read elsewhere the swap has no effect), and that the client doesn't rubber-band.
- Gunslinger incapped accuracy: that downed pistol spread visibly tightens (none of the extra spread at level 6), that the client's crosshair/tracers match, and that other downed players keep the normal penalty.
- Medic pills/adrenaline bonus: that `weapon_given` `weaponentid` is the same entity the receiver equips (so the tag survives a pass), that `pills_used`/`adrenaline_used` `userid` is the user, and that the extended adrenaline timer also extends the speed boost and screen effect (not just the server timer).
- Support door repair: that survivor bullets and shotgun pellets on doors reach `TraceAttack` with `DMG_BULLET`/`DMG_BUCKSHOT` (and that Handled stops any door damage), the doors' spawn `m_iHealth`, whether a repaired door's damage visuals reset, and that a door above its spawn health (Support overheal, `m_iMaxHealth` unchanged) isn't clamped back or broken by the game.
- Match results: that `L4D2_OnEndVersusModeRound_Post` fires once per half with `m_bInSecondHalfOfRound` still set in the second half, that `L4D_OnSetCampaignScores_Post` fires inside the second half's end (before `_Post`) with the scores after other plugins' bonuses, and that the map winner matches the scoreboard. `L4D2_GetFurthestSurvivorFlow` during a half.
- Scavenge: that `scavenge_round_start` fires each half after setup (no half is rated otherwise), `gascan_pour_completed` `userid`, that `m_iScavengeMatchScore` is indexed by logical team and updated 1 s after the second half's `round_end`, and `m_nScavengeItemsGoal`.
- Lives: that `L4D_OnMaterializeFromGhost` fires once per SI life, and whether `tank_spawn` fires again when a Tank is passed to another player (would count an extra life).
- Ratings: that `player_disconnect` (pre) still has the client in game and arrives before `OnClientDisconnect`, so a leaver's loss is saved.
- `infected_death` `weapon_id` for each gun (headshot gun class), and whether incendiary bullets arrive as DMG_BURN (`fire_ammo_dmg`) or through the upgraded-ammo path.
