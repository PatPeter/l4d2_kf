# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project

A SourceMod (SourcePawn) plugin, `l4d2_kf_perks`, that brings Killing Floor 1 perks to Left 4 Dead 2, for survivors and for each infected class. It is also a statistics plugin: it records a breakdown of how progress was earned, not just perk totals. v1 is only the experience/leveling system. Perk bonuses are planned for later and should consume the plugin's natives and forwards, not be merged into the XP code.

Do not use wiki.killingfloor.com as a source. It is compromised.

## Build & deploy

```
./build.sh                 # compile, then push to the local L4D2 server
./build.sh --no-push       # compile only -> addons/sourcemod/plugins/l4d2_kf_perks.smx
./build.sh --force-config  # also overwrite the server's configs/kf_perks.cfg
```

- `build.sh` uses the compiler bundled with the server at `~/left4dead2/left4dead2/addons/sourcemod/scripting/` (SourceMod 1.11). The server is 32-bit, so this is `spcomp`, not `spcomp64`.
- It adds the server's include directory to the include path, which supplies `sdkhooks`, `sdktools`, `left4dhooks`, etc.
- `SERVER_SM=/path/to/addons/sourcemod` overrides the target server.
- Pushing never overwrites an existing server-side `kf_perks.cfg` unless you pass `--force-config`.
- Pushing does not reload the plugin. On the server, run `sm plugins reload l4d2_kf_perks` or change map.
- Compiled `.smx` files are gitignored.

There are no automated tests. Verify in game with `kf_debug 1`, which prints every XP gain and the perk each hit counted for to the earning player's console. `sm_kf_setstat <target> <perk> <value>` forces level changes.

## Architecture

All logic is in `addons/sourcemod/scripting/l4d2_kf_perks.sp`. The public API (the `KFPerk` enum, natives, forwards) is in `scripting/include/l4d2_kf_perks.inc`. Level thresholds and Medic point values are in `configs/kf_perks.cfg`.

**Perk indices:** 0–6 are survivor perks (`SURVIVOR_PERK_COUNT`) and 7–13 are infected perks (`FIRST_INFECTED_PERK`, Smoker..Tank). They are plain `int`s internally (`PERK_COUNT`). Order must match the `KFPerk` enum, the `g_sPerkKeys`/`g_sDefaultNames`/`g_iDefaultThresholds` arrays, and the `perk` column stored in the database. Never reorder them, because that would corrupt saved progress. Use `view_as<int>(Perk_X)` to convert.

**Progress model (KF1-style):** every perk accumulates its own raw stat all the time, whichever perk is selected. The level is derived as the number of thresholds that stat has reached. All gains go through `AddStat()`, which applies `kf_xp_multiplier` and carries fractional leftovers, then `UpdateLevel()`, which handles the chat announcement, sound and `KF_OnPerkLevelUp` forward. Only loaded human players earn progress: survivors via `IsEarningSurvivor`, and infected via `IsEarningInfected`, which doesn't require being alive.

**XP sources:**
- **Damage perks** (Support, Commando, Berserker, Firebug, Demolitions):
  - SDKHooks `OnTakeDamageAlive` pre/post are attached to clients and to `infected`/`witch` entities.
  - The pre hook records health. The post hook credits only the health actually removed, so overkill doesn't count.
  - `ClassifyDamage()` picks the perk, in priority order:
    1. Fire (`DMG_BURN`, `inferno`, `entityflame`) → Firebug.
    2. Non-weapon blast (pipe bomb, grenade launcher, propane/oxygen) → Demolitions.
    3. Incendiary/explosive upgraded ammo → Firebug/Demolitions. Detected by `GetUpgradedShotBits()`, using state cached in the `weapon_fire` event so the last upgraded round still counts.
    4. The weapon classname, through the `g_hWeaponPerk` StringMap.
  - Sniper/pistol entries in that map exist only so upgraded ammo is detected on them. They give no damage XP.
- **Sharpshooter:** headshot kills with snipers/pistols, from the `player_death` event (special infected and witches) and `infected_death` (commons). Witches are excluded from `infected_death` so they aren't counted twice.
- **Medic:** from the `heal_success` (self-heals excluded), `defibrillator_used` and `weapon_given` events.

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

**Named stats:** stored in `kf_stats` by **name**, so their enum order is free. Add new stats by appending to the enum and to `g_sStatNames`. Unlike perk indices, they need no migration.

**Persistence:**
- Connects to the `"killingfloor"` entry in databases.cfg if it exists, otherwise `"storage-local"` (SQLite).
- SQL must stay portable between SQLite and MySQL: `REPLACE INTO`, plain `CREATE TABLE IF NOT EXISTS`.
- Tables: `kf_players` (selected survivor perk), `kf_perk_stats` (one row per steamid and perk) and `kf_stats` (named statistics; only dirty ones are written).
- Loading is a threaded transaction keyed by userid, so a late callback can't land on a different player.
- Saves write only players whose data changed (`g_bDirty`). They happen on disconnect, `round_end`, `map_transition`, `OnMapEnd` and a repeating timer.

**Perk selection:** free until `player_left_start_area`, then one change per round, unless `kf_perk_change_anytime 1`.

**Items to verify in game:**
- Upgraded-ammo detection on the last round of the magazine.
- Attacker credit for propane, oxygen and gas can explosions.
- Whether witch headshot kills fire `player_death`.
- Infected hit classification (main vs claw) for each class, especially hunter pounce-landing and charger impact damage. The `kf_debug` line prints inflictor/weapon/stat.
- Whether tank rock and hittable damage credit the Tank as attacker, and whether acid credits the Spitter after death.
- Whether `player_now_it` fires again on a re-bile, and its `attacker` for boomer explosions.
- Common infected damage in versus (`cvarlist z_attack`) and SI claw values (`cvarlist pz_claw`).
