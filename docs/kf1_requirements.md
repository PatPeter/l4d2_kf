# Killing Floor perk requirements: sources and what this plugin uses

This file records each Killing Floor 1 perk's level requirements, where each number came from, and the value `l4d2_kf_perks` uses. When a ladder is changed, update this file in the same commit.

**Do not use wiki.killingfloor.com as a source. It is compromised.**

Each KF1 level needs **all** of its requirements. In this plugin, a perk's main ladder is `levels` in `configs/kf_perks.cfg`, and its second requirement is the `levels_*` key named below. The same numbers are built into `l4d2_kf_perks.sp` as defaults.

## Sources

| Key | Source | Covers | Checked |
|---|---|---|---|
| SW | [StrategyWiki: Killing Floor/Perks](https://strategywiki.org/wiki/Killing_Floor/Perks) | Levels 0–6 for all 7 KF1 perks: requirements and bonuses | 2026-11-28. The site refuses automated fetches (HTTP 403), so the user pasted the page text. |
| CB | [CheatBook: Killing Floor](https://www.cheatbook.de/files/killingfloor.htm) | Levels 1–6 for all 7 KF1 perks. No game version given. | 2026-11-28, read directly |
| SG | [Steam guide: Leveling perks from level 0](https://steamcommunity.com/sharedfiles/filedetails/?id=489460290) (2015, updated 2017) | Level 6 only, all 7 perks | 2026-11-28, read directly |
| CMD | Commando research, 2026-11-19: [Fandom: Commando](https://killingfloor.fandom.com/wiki/Commando_(Killing_Floor)), [StrategyWiki](https://strategywiki.org/wiki/Killing_Floor/Perks), [Steam: 2400 Stalkers to level commando?](https://steamcommunity.com/app/1250/discussions/0/864972620795867498/) | Commando Stalker kills | 2026-11-19 |
| v1 | The v1 build, 2026-11-14 | All main ladders | The sources used then weren't recorded. |

## Survivor perks from KF1

### Field Medic

| Level | 1 | 2 | 3 | 4 | 5 | 6 |
|---|---|---|---|---|---|---|
| KF1: HP healed on teammates (SW, CB) | **250** | 750 | 4,000 | 12,000 | 25,000 | 100,000 |
| KF1: HP healed (SG) | | | | | | 100,000 |
| Plugin `levels`: heal points | 250 | 750 | 4,000 | 12,000 | 25,000 | 100,000 |
| Plugin `levels_saves` (not from KF) | 20 | 100 | 500 | 1,500 | 3,000 | 5,000 |

- Level 1 was 200 from v1 (source not recorded). It was changed to KF1's 250 on 2026-11-28 (user decision).
- Heal points also come from defibs and passing items (`medic_points` in the config). KF1 counts only healing.
- `levels_saves` (pin saves + revives + ledge saves) is an L4D2 addition, chosen by the user on 2026-11-15.

### Support Specialist

| Level | 1 | 2 | 3 | 4 | 5 | 6 |
|---|---|---|---|---|---|---|
| KF1: shotgun damage (SW, CB) | 25,000 | 100,000 | 500,000 | 1,500,000 | 3,500,000 | 5,500,000 |
| KF1: door HP welded (SW, CB) | 2,000 | 7,000 | 35,000 | 120,000 | 250,000 | 370,000 |
| KF1: level 6 (SG) | | | | | | 370,000 welded, 5,500,000 damage |
| Plugin `levels`: shotgun damage | 25,000 | 100,000 | 500,000 | 1,500,000 | 3,500,000 | 5,500,000 |
| Plugin `levels_repair`: door HP repaired with bullets | 2,000 | 7,000 | 35,000 | 120,000 | 250,000 | 370,000 |

- Welding is replaced by repairing doors by shooting them (`support_door_repair`; melee at first, changed to bullets because melee never connects with doors, user 2026-12-13). The numbers are copied from KF1 unchanged.
- Any survivor can repair, up to the door's spawn health, and earns `support_door_repair` whatever perk is selected. KF1 also gives welding points for every weld actually added, to anyone, and none past the door's maximum (`KFUseTrigger.AddWeld`, [source](https://github.com/InsultingPros/KillingFloor/blob/HEAD/KFMod/Classes/KFUseTrigger.uc)).
- A Support can overheal a door to 125/150/175/200/225/250% of spawn health at levels 1–6 (user, 2026-12-05). KF1 instead makes Support weld faster: code ×1.0/1.25/1.5/1.75/2.5/2.5/2.5 at levels 0–6 (`GetWeldSpeedModifier`, [source](https://github.com/InsultingPros/KillingFloor/blob/HEAD/KFMod/Classes/KFVetSupportSpec.uc)); its description text says +10% at level 0 and +100% at level 4.
- Level 3 was briefly set to 33,500 from memory (commit `85de49c`). It was corrected to 35,000 from these sources.
- An older GameFAQs thread gives different, uncertain numbers (e.g. 120,000 welded at a lower level). It is treated as an older patch.

### Commando

| Level | 1 | 2 | 3 | 4 | 5 | 6 |
|---|---|---|---|---|---|---|
| KF1: Bullpup/M4/AK47/SCAR damage (SW, CB) | 25,000 | 100,000 | 500,000 | 1,500,000 | 3,500,000 | 5,500,000 |
| KF1: Stalker kills (SW, CB, CMD) | 30 | 100 | 350 | 1,200 | 2,400 | 3,600 |
| KF1: level 6 (SG) | | | | | | 3,600 Stalkers, 5,500,000 damage |
| Plugin `levels`: SMG/rifle damage | 25,000 | 100,000 | 500,000 | 1,500,000 | 3,500,000 | 5,500,000 |
| Plugin `levels_witches`: Witch kills with SMGs/rifles | 3 | 10 | 35 | 120 | 240 | 360 |

- Witches replace Stalkers at **KF1 ÷ 10**, because L4D2 has very few Witches (user decision, 2026-11-19).
- Older patches had other Stalker numbers (600 at level 3, 4,000 at level 5; CheatBook's level 5 unlock note also says 4,000). The table above is the final version.

### Sharpshooter

| Level | 1 | 2 | 3 | 4 | 5 | 6 |
|---|---|---|---|---|---|---|
| KF1: headshots with precision weapons (SW, CB) | 30 | 100 | 700 | 2,500 | 5,500 | 8,500 |
| KF1: level 6 (SG) | | | | | | 8,500 |
| Plugin `levels`: headshot kills with any gun | 30 | 100 | 700 | 2,500 | 5,500 | 8,500 |

KF1 counts only precision weapons: 9mm pistol, Handcannon, .44 Magnum, Lever Action Rifle, Crossbow and M14 (SW). Here any gun counts (user decision, 2026-11-15). SW and CB say "headshots"; this plugin counts headshot kills (user decision, 2026-11-14).

### Berserker

| Level | 1 | 2 | 3 | 4 | 5 | 6 |
|---|---|---|---|---|---|---|
| KF1: melee damage (SW, CB) | 25,000 | 100,000 | 500,000 | 1,500,000 | 3,500,000 | 5,500,000 |
| KF1: level 6 (SG) | | | | | | 5,500,000 |
| Plugin `levels`: melee + chainsaw damage | 25,000 | 100,000 | 500,000 | 1,500,000 | 3,500,000 | 5,500,000 |

### Firebug

| Level | 1 | 2 | 3 | 4 | 5 | 6 |
|---|---|---|---|---|---|---|
| KF1: fire damage (SW, CB) | **25,000** | **100,000** | **500,000** | **1,500,000** | **3,500,000** | **5,500,000** |
| KF1: level 6 (SG) | | | | | | **5,500,000** |
| Plugin `levels`: fire damage | **10,000** | **25,000** | **100,000** | **500,000** | **1,500,000** | **3,500,000** |

- **Intentionally lower than KF1** (user decision, confirmed 2026-11-28). StrategyWiki, CheatBook and the Steam guide all give 25,000…5,500,000. This plugin uses 10,000…3,500,000, one step easier per level, because L4D2 has no fire weapons: fire damage only comes from molotovs, gas cans, fireworks and incendiary ammo. Don't "correct" it to KF1.

### Demolitions

| Level | 1 | 2 | 3 | 4 | 5 | 6 |
|---|---|---|---|---|---|---|
| KF1: explosive damage (SW, CB) | **25,000** | **100,000** | **500,000** | **1,500,000** | **3,500,000** | **5,500,000** |
| KF1: level 6 (SG) | | | | | | **5,500,000** |
| Plugin `levels`: explosive damage | **10,000** | **25,000** | **100,000** | **500,000** | **1,500,000** | **3,500,000** |

- **Intentionally lower than KF1**, like Firebug (user decision, confirmed 2026-11-28). All three sources give 25,000…5,500,000. L4D2 has no demolitions weapons apart from the grenade launcher, so explosive damage mostly comes from pipe bombs, propane/oxygen tanks and explosive ammo. Don't "correct" it to KF1.

## Perks that aren't in KF1

None of these values come from a KF1 ladder for the same perk. They reuse KF1 ladders, as noted.

| Perk | Requirement | Plugin values (levels 1–6) | Origin |
|---|---|---|---|
| Survivalist | Kills of commons, each SI and witches | 500 / 2,000 / 10,000 / 53,595 / 75,000 / 107,194 | User, 2026-11-29. Level 4 is L4D's Zombie Genocidest achievement (kill 53,595 infected); level 6 (107,194) is Genocidest twice over. Meant to be near-impossible: a long-term kill counter, not a perk players grind. Replaced the Support/Commando/Berserker damage ladder (25,000 … 5,500,000), which was in kills and so unreachable (~25,000 maps). |
| Gunslinger | Pistol/dual pistol/magnum damage | 10,000 … 3,500,000 | This plugin's Firebug ladder. KF2's Gunslinger has 25 levels on one XP curve, so it has no 6-level ladder to copy. |
| Gunslinger | `levels_headshots`: head hits with pistols | 30 … 8,500 | Sharpshooter ladder. Every head hit counts, as in KF2. |
| Smoker, Boomer, Hunter, Spitter, Jockey | Damage to survivors (Boomer: bile assist + claw) | 250 / 750 / 4,000 / 12,000 / 25,000 / 100,000 | KF1 Field Medic ladder (HP healed; SW, CB). User, 2026-12-05. |
| Charger, Tank | Damage to survivors | 2,000 / 7,000 / 35,000 / 120,000 / 250,000 / 370,000 | KF1 Support Specialist welding ladder (door HP welded; SW, CB). User, 2026-12-05: the two classes that deal the most damage. |
| Boomer | `levels_boomed`: survivors boomed | 30 / 100 / 350 / 1,200 / 2,400 / 3,600 | KF1 Commando Stalker-kill ladder, unchanged (SW, CB, CMD). User, 2026-12-05. |

Gunslinger was set to match the Firebug ladder, not chosen for the numbers themselves. If the Firebug ladder ever changes, decide whether it changes with it.

**Infected ladders, 2026-12-05.** Until then infected reused survivor damage ladders (Hunter/Tank 25,000 … 5,500,000; the rest this plugin's Firebug ladder 10,000 … 3,500,000; boomed the Medic ladder 250 … 100,000), and no player of 475 had reached level 1 in any infected perk. Server data at the change (versus/scavenge, `kf_class_avg`): damage per life Smoker 24.9, Boomer 25.4, Hunter 26.3, Spitter 18.7, Jockey 20.3, Charger 27.9, Tank 74.6 (8 lives). Best player per class: 916 (Spitter) to 3,391 (Charger); most survivors boomed: 73. With the new ladders: Smoker 9 L1 / 3 L2, Hunter 15 / 6, Spitter 7 / 3, Jockey 5 / 1, Boomer 4 L1 (held back by boomed), Charger 1 L1, Tank 0.
