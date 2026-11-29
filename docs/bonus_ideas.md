# Perk bonus ideas

Suggestions from a comparison of our perks against Killing Floor 1 (and KF2 where useful), 2026-11-29. Nothing here is built yet. Effort ratings are estimates and haven't been checked against the code.

KF1 numbers came from StrategyWiki, the Killing Floor fandom pages and general knowledge, not from wiki.killingfloor.com (compromised). Check any exact value against a source before it goes into `kf1_requirements.md`.

Deliberately not ported, because they make survivors miserable to play against: armor, extra health, resistance to infected damage, damage multipliers (including headshot damage), recoil reduction, zed time, pin immunity (KF1 Berserker's "Clots can't grab") and trader discounts.

## Survivor bonuses

Best fun-per-effort first.

| # | Perk | Idea | Per level | Effort |
|---|---|---|---|---|
| 1 | Commando | Bigger SMG/rifle magazine (KF1 +25%), not the M60 | +5% per level, capped at +25% | Low, reuses the Gunslinger magazine code |
| 2 | Firebug | Less damage from survivor-made fire only (KF1 fire resistance) | −15% per level, −90% at level 6 | Low |
| 3 | Demolitions | Less damage from your own or teammates' explosives only | −10% per level, −60% at level 6 | Low |
| 4 | Gunslinger | Faster switch to pistols and the magnum (KF2) | −5% per level | Low; the animation may cut short |
| 5 | Support | More shotgun reserve ammo (KF1 carry weight) | +10% per level | Low–Med |
| 6 | Demolitions | Grenade launcher reserve +3 per level; at level 6, the first pipe bomb each map is refunded | — | Low |
| 7 | Firebug / Demolitions | More upgraded rounds from each ammo pack | +10% per level | Low |
| 8 | Commando | Aim at an SI, Tank or Witch to see its health (KF1) | 4–16 m, line of sight only | Low–Med; needs a hint/HUD message (ask about the output channel) |
| 9 | Berserker | Faster melee swings (KF1 +25%) | +3% per level, capped low | Med |
| 10 | Survivalist | Slower bleed-out while incapped and not pinned | −8% per level | Low |
| 11 | Medic | Faster medkit/defib use on others | −4% per level | Med–High |
| 12 | Sharpshooter, Commando, Support | Faster reloads | +3–5% per level | High; built once, it would cover all three perks |

## Infected bonuses

Kept small, because the server already runs other plugins that change the Boomer, Charger, Jockey, Spitter and Hunter.

| # | Perk | Idea | Per level |
|---|---|---|---|
| 1 | All SI | Faster movement in ghost mode only | +5% per level |
| 2 | All SI except Tank | Shorter ability cooldown | −2.5% per level |
| 3 | All SI | Shorter respawn timer, maybe not in finales | −0.5 s per level, −3 s at level 6 |
| 4 | Tank | Frustration fills more slowly | −5% per level |
| 5 | Tank | Shorter rock-throw cooldown | −3% per level |
| 6 | All SI | In ghost mode, aim at a survivor to see their perk and level | Information only |
| 7 | Boomer | Bile lasts a little longer | +0.25 s per level; uncertain feasibility |
| 8 | Smoker | Shorter cooldown after the tongue is broken | −5% per level |
