# Killing Floor Perks for Left 4 Dead 2

A SourceMod plugin that brings Killing Floor 1's perk progression to L4D2. Survivors earn experience in seven perks, and infected players in seven more (one per class). Each perk levels from 0 to 6. The plugin also records statistics, such as each infected class's main-attack and right-click damage.

This is v1, the experience system only. Perk bonuses come in a later version.

## Requirements

- A Left 4 Dead 2 dedicated server
- SourceMod 1.11 or newer, with the bundled SDKHooks and SDKTools extensions
- A database: SQLite works out of the box, MySQL is optional

## Project layout

```
addons/sourcemod/
├── scripting/l4d2_kf_perks.sp            plugin source
├── scripting/include/l4d2_kf_perks.inc   API for other plugins
├── configs/kf_perks.cfg                  level thresholds and Medic points
└── plugins/l4d2_kf_perks.smx             compiled plugin (built by build.sh, not committed)
build.sh                                  compile and push to the server
```

## Perks

Like Killing Floor 1, every perk earns progress at all times, whichever perk you have selected.

| Perk | Earns progress from |
|---|---|
| Field Medic | HP restored healing teammates (not yourself), reviving with a defibrillator, passing pills or adrenaline |
| Support Specialist | Damage dealt with shotguns |
| Commando | Damage dealt with SMGs and rifles, including the M60 |
| Sharpshooter | Headshot **kills** with snipers and pistols |
| Berserker | Damage dealt with melee weapons and the chainsaw |
| Firebug | Fire damage: molotovs, gas cans, fireworks, burning, incendiary ammo |
| Demolitions | Explosive damage: pipe bombs, propane and oxygen tanks, grenade launcher, explosive ammo |

Only damage that actually removes health counts. For example, a shotgun blast on a 50 HP common infected counts as at most 50.

### Infected perks

On the infected team, your perk is the class you spawned as, so it can't be selected. `!perk` shows your infected levels as a read-only list. Infected perks level from damage dealt to survivors, counting both permanent and temporary health. A hit that incapacitates a survivor counts only the health they had left.

| Perk | Main attack (left click) | Right click | Earns progress from |
|---|---|---|---|
| Smoker | Tongue drag and choke | Claw | Main + claw damage |
| Boomer | Bile assist: damage commons deal to survivors you biled | Claw | Main + claw damage, **and** survivors boomed |
| Hunter | Pounce and shred | Claw | Main + claw damage |
| Spitter | Acid | Claw | Main + claw damage |
| Jockey | Ride | Claw | Main + claw damage |
| Charger | Charge impact, slam and pummel | Claw | Main + claw damage |
| Tank | Punch | Rock | Punch + rock + hittable damage |

Every Boomer level needs **both** its damage total and its number of survivors boomed. Each survivor counts once per coat of bile.

## Level requirements

The total progress needed for each level, and the defaults in `configs/kf_perks.cfg`. Most come from Killing Floor 1. See [docs/kf1_requirements.md](docs/kf1_requirements.md) for the KF1 values, their sources, and where this plugin differs.

| Perk | Progress measured in | Level 1 | Level 2 | Level 3 | Level 4 | Level 5 | Level 6 |
|---|---|---:|---:|---:|---:|---:|---:|
| Field Medic | Heal points | 250 | 750 | 4,000 | 12,000 | 25,000 | 100,000 |
| Support Specialist | Shotgun damage | 25,000 | 100,000 | 500,000 | 1,500,000 | 3,500,000 | 5,500,000 |
| Support (also required) | Door HP repaired by shooting doors | 2,000 | 7,000 | 35,000 | 120,000 | 250,000 | 370,000 |
| Commando | SMG/rifle damage | 25,000 | 100,000 | 500,000 | 1,500,000 | 3,500,000 | 5,500,000 |
| Sharpshooter | Headshot kills | 30 | 100 | 700 | 2,500 | 5,500 | 8,500 |
| Berserker | Melee damage | 25,000 | 100,000 | 500,000 | 1,500,000 | 3,500,000 | 5,500,000 |
| Firebug | Fire damage | 10,000 | 25,000 | 100,000 | 500,000 | 1,500,000 | 3,500,000 |
| Demolitions | Explosive damage | 10,000 | 25,000 | 100,000 | 500,000 | 1,500,000 | 3,500,000 |
| Smoker, Hunter, Spitter, Jockey | Damage to survivors | 250 | 750 | 4,000 | 12,000 | 25,000 | 100,000 |
| Charger, Tank | Damage to survivors | 2,000 | 7,000 | 35,000 | 120,000 | 250,000 | 370,000 |
| Boomer | Bile assist + claw damage | 250 | 750 | 4,000 | 12,000 | 25,000 | 100,000 |
| Boomer (also required) | Survivors boomed | 30 | 100 | 350 | 1,200 | 2,400 | 3,600 |

Firebug and Demolitions are deliberately one step easier per level than Killing Floor 1 (25,000 … 5,500,000). L4D2 has no fire weapons and almost no demolitions weapons, so fire and explosive damage only come from throwables, props, the grenade launcher and upgraded ammo.

### Medic points

| Action | Points |
|---|---:|
| Healing a teammate with a medkit | HP restored |
| Reviving a teammate with a defibrillator | 50 |
| Passing pills | 50 |
| Passing adrenaline | 25 |
| Passing a defibrillator* | 30 |
| Passing a medkit* | 40 |

\* Standard L4D2 only lets you pass pills and adrenaline. These two count only if another plugin allows passing defibrillators or medkits.

Thresholds and Medic points can be changed in `configs/kf_perks.cfg`, which allows up to 10 levels per perk. Reload it with `sm_kf_reload`. To speed up leveling without editing thresholds, raise `kf_xp_multiplier`.

Every level-up is announced to the whole server, e.g. `[KF] Player reached Berserker level 3!`.

## Commands

| Command | Access | Description |
|---|---|---|
| `!perk` / `!perks` | Everyone | Survivors: menu with every perk's level and progress, where you select your perk. Infected: read-only list of infected perks |
| `!perkstats [player]` | Everyone | Print perk progress, with each infected perk's main/right-click breakdown |
| `!kfstats [player]` | Everyone | Print every tracked statistic |
| `sm_kf_setstat <player> <perk or stat> <value>` | Root admin | Set a perk's progress or a named stat such as `boomer_boomed` (for testing) |
| `sm_kf_reload` | Config admin | Reload `configs/kf_perks.cfg` |

Changing perk is free until you leave the start area. After that, it's once per round.

## Console variables

These go in `cfg/sourcemod/l4d2_kf_perks.cfg`, which the plugin creates on first load.

| Cvar | Default | Description |
|---|---|---|
| `kf_enabled` | `1` | Enable perk progress |
| `kf_xp_multiplier` | `1.0` | Multiplier applied to all progress earned |
| `kf_save_interval` | `60` | Seconds between automatic saves (takes effect next map) |
| `kf_perk_change_anytime` | `0` | `1` = change perk at any time |
| `kf_levelup_sound` | `ui/littlereward.wav` | Sound the player hears on level-up (empty = none) |
| `kf_debug` | `0` | Print every progress gain to the player's console |
| `kf_announce` | `3` | Where level-ups and the perk reminder on load are shown: `0` nowhere, `1` all chat, `2` the player's team's chat + everyone else's console, `3` client consoles only, `4` all chat + client consoles, or an admin flag letter (e.g. `a` = reserved slot) = chat + console only to players with that flag (or root) |

## Building and installing

```
./build.sh                 # compile, copy to the server and reload
./build.sh --no-reload     # compile and copy, don't reload
./build.sh --no-push       # compile only
./build.sh --force-config  # also overwrite the server's kf_perks.cfg
```

`build.sh` compiles with the server's own SourceMod compiler, using `spcomp` or `spcomp64` to match the server's architecture. The default server location is `~/left4dead2/left4dead2/addons/sourcemod`; set `SERVER_SM` to use another. Push never overwrites the server's existing `kf_perks.cfg` unless you pass `--force-config`.

After pushing, `build.sh` reloads each plugin through the server's `left4dead2` screen session. Reload only works on plugins the server has already loaded: load a new one with `sm plugins load <plugin>`, or change map.

## Saving progress

Progress is saved to SQLite (`storage-local`) by default. To use MySQL, add a `killingfloor` entry to `configs/databases.cfg`:

```
"killingfloor"
{
	"driver"    "mysql"
	"host"      "localhost"
	"database"  "sourcemod"
	"user"      "..."
	"pass"      "..."
}
```

Tables: `kf_players` (selected perk), `kf_perk_stats` (one row per perk) and `kf_stats` (named statistics such as `hunter_pounce_dmg`, `hunter_claw_dmg`, `tank_rock_dmg`, `boomer_boomed`).

## For plugin developers

`scripting/include/l4d2_kf_perks.inc` provides:

- **Functions:** `KF_GetClientPerk`, `KF_GetPerkLevel`, `KF_GetPerkStat`, `KF_AddPerkStat`, `KF_IsClientLoaded`, `KF_GetInfectedPerk`, `KF_GetBoomedCount`, `KF_GetStat`, `KF_AddStat`.
- **Notifications:** `KF_OnPerkLevelUp` and `KF_OnPerkSelected`.
