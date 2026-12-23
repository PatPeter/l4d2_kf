/**
 * l4d2_kf_bonuses - Passive perk bonuses for l4d2_kf_perks.
 *
 * Only reads levels through the l4d2_kf_perks natives. Every bonus is off when
 * kf_rewards_enabled is 0.
 *
 * Medic: a first aid kit used by a Medic (on a teammate or on themselves)
 * heals the subject to at least a level-based floor:
 *   level 3 = 85, level 4 = 90, level 5 = 95, level 6+ = 100 (capped at max health).
 * A kit that would already heal higher is left alone.
 *
 * Medic: pain pills give bonus temp health by Medic level, from level 0:
 *   +5/+10/+15/+20/+25 at levels 0-4, +35 at level 5, +50 at level 6+,
 * on top of the normal 50, capped at max health.
 *
 * Medic: adrenaline lasts +1 second per Medic level from level 0 (level 0 = +1 s, level 6 = +7 s).
 *
 * Both apply when a Medic uses the item, and when someone uses one a Medic
 * passed them: the Medic's level at the time of the pass is stored on the item
 * entity and follows it through drops, pickups and further passes. Whoever uses
 * it gets the bonus of the higher of their own Medic level and the item's.
 *
 * Door repair: a bullet (or shotgun pellet) from any human survivor that hits
 * a door does no damage and instead repairs the door by the damage the hit
 * would have done, up to the health it spawned with (100%). A Support survivor can
 * overheal it to 100% + 25% per Support level (125% at level 1 ... 250% at 6+).
 * A door already above the hitter's cap is left as it is. Broken doors can't be
 * repaired; unbreakable doors (spawned with no health) are left alone. The
 * health restored is added to "support_door_repair", Support's second
 * requirement (KF1's welding points), whatever perk the repairer has selected,
 * but only health the door really lost to damage and new overheal above the
 * highest health it has had: shooting a door at its cap, or one the game set
 * back on its own, earns nothing.
 *
 * Commando: witches have an outline (visible through walls) that only Commandos
 * see, within a Fibonacci distance for their level:
 *   level 0 = 1 m, 1 = 1 m, 2 = 2 m, 3 = 3 m, 4 = 5 m, 5 = 8 m, 6+ = 13 m,
 * measured from the nearest point between the player's feet and eyes.
 * Each witch gets an invisible bone-merged copy of its model that carries the
 * glow; SetTransmit sends that copy only to Commandos in range.
 *
 * Medic / Firebug / Demolitions / Sharpshooter: the same outline, at the same
 * distances, on items lying around (item spawns and dropped items, not carried ones):
 *   Medic        first aid kits, defibrillators, pills, adrenaline
 *   Firebug      molotovs, gas cans, fireworks crates, incendiary packs
 *   Demolitions  pipe bombs, propane, oxygen, grenade launchers, explosive packs
 *   Sharpshooter laser sight upgrades (upgrade_laser_sight)
 * in the game's normal white/blue item outline colour.
 *
 * Crawling: while this plugin is loaded, survivor_allow_crawling is forced to 1
 * (re-applied after configs and if anything changes it), and restored to its
 * previous value when the plugin unloads.
 *
 * Gunslinger: incapped crawling is faster by
 * 25% of the server's survivor_crawl_speed per level (level 6 = 2.5x). The cvar
 * is swapped to the player's value for their own movement (PreThink -> PostThink)
 * and their client is sent the same value so prediction matches.
 *
 * Gunslinger: the extra pistol spread while incapped
 * (survivor_incapacitated_accuracy_penalty) is reduced by 1/6 per level, so it is
 * gone at level 6. Normal spread still applies. The game never applies this
 * penalty to the magnum. The cvar is swapped around the player's weapon code
 * (PostThink -> PostThinkPost), and their client is sent the same value.
 *
 * Medic: +2.5% movement speed per Medic level, levels 1-6 (level 6 = +15%),
 * while Medic is the selected perk and the survivor isn't incapacitated. Uses
 * m_flLaggedMovementValue (networked, so client prediction matches). If another
 * plugin sets a different value, that value is left alone until it goes back to 1.0.
 *
 * Berserker: +2.5% movement speed per level, levels 1-6 (level 6 = +15%), while
 * a melee weapon (weapon_melee) or the chainsaw is the active weapon, like CS:S knives.
 * Berserker: a fresh (full) chainsaw picked up gets +25% fuel per level,
 * levels 1-6 (30 -> 75 at level 6). The fuel stays in that chainsaw.
 * Gunslinger: the same while a pistol, dual pistols or the magnum is the active
 * weapon. Same mechanism as the Medic speed bonus.
 *
 * Sharpshooter: at level 6+ the survivor spawns with a laser sight on their
 * primary weapon: the primary held 1.5 s after spawning (after any default
 * weapon from l4d2_kf_loadouts) and any primary picked up before leaving the
 * start area. The laser stays on the weapon, like a laser sight upgrade.
 *
 * Gunslinger: bigger magazines and faster firing, per level from 1:
 *   pistol: +5 rounds per pistol per level (single 15 -> 45, dual 30 -> 90 at level 6)
 *   magnum: +4 rounds per level (8 -> 32 at level 6)
 *   fire rate: +2.5% per level (level 6 = +15%), pistols and magnum only.
 * The magazine is filled to the bigger size when a reload finishes and when a
 * full pistol is picked up; reloading is allowed until it's full. Fire rate is
 * applied by shortening m_flNextPrimaryAttack after each shot.
 *
 * Demolitions: grenade launcher magazine follows the Fibonacci sequence by
 * level, 0-6 = 1, 1, 2, 3, 5, 8, 13 rounds (vanilla 1). Extra rounds come out of
 * the normal reserve; same reload handling as the Gunslinger magazines.
 *
 * Firebug / Demolitions: at level 1+ the survivor spawns with one clip of
 * incendiary (Firebug) or explosive (Demolitions) ammo in their primary weapon,
 * once per life: the primary held 1.5 s after spawning, or the first primary
 * picked up before leaving the start area (or when the perk is picked there).
 * Not the M60 or grenade launcher, which can't take upgraded ammo.
 *
 * Firebug / Demolitions: an incendiary ammo pack deployed by a level 3+ Firebug,
 * or an explosive ammo pack deployed by a level 3+ Demolitions, never runs out:
 * any survivor can use it any number of times, and it stays until the map ends.
 * The deployer's selected perk and level are checked when the pack is put down.
 * During a finale (from finale_start / gauntlet_finale_start) each survivor can
 * take ammo from these packs only once every 5 minutes.
 */
#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <l4d2_kf_perks>

#define PLUGIN_VERSION	"1.0"

#define TEAM_SURVIVOR	2
#define WEPID_PAIN_PILLS	15
#define WEPID_ADRENALINE	23
#define ADRENALINE_SECONDS_PER_LEVEL	1.0
#define MAX_EDICTS		2049

#define UNITS_PER_METER	39.37	// Source: 1 unit = 1 inch at player scale
#define GLOW_TYPE_CONSTANT	3	// outline visible through walls
#define EF_BONEMERGE		0x001
#define EF_NOSHADOW			0x010
#define EF_NORECEIVESHADOW	0x040
#define EF_BONEMERGE_FASTCULL	0x080

#define CRAWL_BONUS_PER_LEVEL	0.25	// Gunslinger: +25% of survivor_crawl_speed per level

#define DOWNED_ACCURACY_MAX_LEVEL	6	// Gunslinger: incapped accuracy penalty is gone at this level (-1/6 per level)

#define DOOR_OVERHEAL_PER_LEVEL	0.25	// Support: door repair cap +25% of spawn health per level
#define DOOR_OVERHEAL_MAX_LEVEL	6
#define MEDIC_SPEED_PER_LEVEL	0.025	// Medic: +2.5% movement speed per level
#define SPEED_MAX_LEVEL	6
#define CHAINSAW_BASE_FUEL		30		// a fresh chainsaw's fuel (m_iClip1)
#define CHAINSAW_FUEL_PER_LEVEL	0.25	// Berserker: +25% chainsaw fuel per level
#define WEAPON_SPEED_PER_LEVEL	0.025	// Berserker (melee out) / Gunslinger (pistol or magnum out): +2.5% per level

#define SHARPSHOOTER_LASER_LEVEL	6
#define UPGRADE_LASER			(1 << 2)	// m_upgradeBitVec laser sight bit
#define LASER_SPAWN_DELAY		1.5		// after l4d2_kf_loadouts' 1.0 s default weapon
#define GUNSLINGER_PISTOL_PER_LEVEL	5		// extra rounds per pistol per level
#define GUNSLINGER_MAGNUM_PER_LEVEL	4		// extra magnum rounds per level
#define GUNSLINGER_ROF_PER_LEVEL	0.025	// fire rate per level
#define GUNSLINGER_MAX_LEVEL		6
#define PISTOL_SINGLE	0
#define PISTOL_DUAL		1
#define PISTOL_MAGNUM	2
#define MAG_GRENADE_LAUNCHER	3	// Demolitions
#define MAG_KIND_COUNT	4
#define SPAWN_AMMO_LEVEL		1		// Firebug/Demolitions level for a clip of upgraded ammo on spawn
#define UPGRADE_INCENDIARY		(1 << 0)	// m_upgradeBitVec incendiary ammo bit
#define UPGRADE_EXPLOSIVE		(1 << 1)	// m_upgradeBitVec explosive ammo bit

#define INFINITE_AMMO_PACK_LEVEL	3		// Firebug/Demolitions level for a never-ending ammo pack
#define DEPLOY_MATCH_SECONDS		10.0	// upgrade_pack_begin -> pack spawn window
#define DEPLOY_MATCH_DIST_SQ		(200.0 * 200.0)
#define FINALE_PACK_COOLDOWN		300.0	// seconds between uses of an infinite pack, per survivor, in finales
#define PACK_NEAR_DIST_SQ			(128.0 * 128.0)

// Medkit heal floor by Medic level; index = level, 0 = no bonus.
// Levels above the table use its last entry.
int g_iMedicHealTo[] = { 0, 0, 0, 85, 90, 95, 100 };

// Pain pills bonus temp health by Medic level; levels above the table use its last entry.
int g_iMedicPillsBonus[] = { 5, 10, 15, 20, 25, 35, 50 };

ConVar g_cvDebug;
ConVar g_cvPillsDecay;

// Pills/adrenaline a Medic passed: the Medic's level + 1 stored on the entity
// (0 = not passed by a Medic).
int g_iItemRef[2049] = { INVALID_ENT_REFERENCE, ... };
int g_iItemMedicLevel[2049];
// Tagged level (+1) of the pills/adrenaline each client holds. The entity may
// already be gone when pills_used/adrenaline_used fire, so this is
// snapshotted on equip and on weapon_given.
int g_iHeldMedicLevel[MAXPLAYERS + 1];

// Support door repair: health each door spawned with, used as its repair cap.
int g_iDoorRef[MAX_EDICTS] = { INVALID_ENT_REFERENCE, ... };
int g_iDoorMaxHealth[MAX_EDICTS];
// Repair credit: only health the door really lost to damage (g_iDoorDebt) and
// new overheal above the highest health it has had (g_iDoorPeak) earn points,
// so shooting a door the game reset, or one already at its cap, earns nothing.
int g_iDoorPeak[MAX_EDICTS];
int g_iDoorDebt[MAX_EDICTS];
int g_iDoorPreHealth[MAX_EDICTS];

// Spotting outlines (Commando witches, Medic/Firebug/Demolitions items): distance
// in metres by level, Fibonacci (KF1's 4-16 m Stalker distances saw too much through walls);
// levels above the table use its last entry.
float g_fSpotMeters[] = { 1.0, 1.0, 2.0, 3.0, 5.0, 8.0, 13.0 };
#define GLOW_WITCH		0
#define GLOW_MEDIC		1
#define GLOW_FIREBUG	2
#define GLOW_DEMO		3
#define GLOW_LASER		4
#define GLOW_KIND_COUNT	5
int g_iGlowRef[MAX_EDICTS] = { INVALID_ENT_REFERENCE, ... };		// witch/item -> its glow copy
int g_iGlowTargetRef[MAX_EDICTS] = { INVALID_ENT_REFERENCE, ... };	// glow copy -> its witch/item
int g_iGlowKind[MAX_EDICTS];										// glow copy -> GLOW_*

// Gunslinger crawl speed
ConVar g_cvCrawlSpeed;
float g_fBaseCrawlSpeed;				// the server's setting
bool g_bCrawlSwapped;					// cvar currently holds one player's value
float g_fSentCrawlSpeed[MAXPLAYERS + 1];	// value last sent to the client (0 = server's)

// Gunslinger incapped accuracy
ConVar g_cvDownedPenalty;
float g_fBaseDownedPenalty;				// the server's setting
bool g_bDownedPenaltySwapped;			// cvar currently holds one player's value
float g_fSentDownedPenalty[MAXPLAYERS + 1] = { -1.0, ... };	// value last sent to the client (-1 = server's)

ConVar g_cvAllowCrawling;
int g_iAllowCrawlingBefore;				// value to restore on unload

bool g_bLeftStartArea;
bool g_bSpawnAmmoGiven[MAXPLAYERS + 1];

// Gunslinger magazines: the game's own magazine size per pistol kind (learned
// from what a finished reload fills to), and per-client reload tracking.
int g_iBaseClip[MAG_KIND_COUNT] = { 15, 30, 8, 1 };
// Demolitions grenade launcher magazine by level 0-6: Fibonacci (vanilla is 1).
int g_iGrenadeLauncherClip[] = { 1, 1, 2, 3, 5, 8, 13 };
int g_iLoweredClip[MAXPLAYERS + 1];	// what the clip was lowered to for a forced reload
int g_iReloadWeaponRef[MAXPLAYERS + 1] = { INVALID_ENT_REFERENCE, ... };	// weapon being reloaded
int g_iSavedClip[MAXPLAYERS + 1] = { -1, ... };	// real clip while lowered to allow a reload
bool g_bShotThisTick[MAXPLAYERS + 1];	// Firebug/Demolitions spawn clip given this life

float g_fSpeedSet[MAXPLAYERS + 1];	// m_flLaggedMovementValue we last set (0 = not ours)

// Infinite ammo packs: deployed upgrade_ammo_* entities that never run out.
int g_iInfinitePackRef[MAX_EDICTS] = { INVALID_ENT_REFERENCE, ... };
// When each client last started deploying an upgrade pack (upgrade_pack_begin), and which kind.
float g_fDeployBegin[MAXPLAYERS + 1];
bool g_bDeployExplosive[MAXPLAYERS + 1];
bool g_bFinale;								// a finale has started this round
float g_fFinalePackUsed[MAXPLAYERS + 1];	// game time of the last infinite pack use in the finale
float g_fPackHintAt[MAXPLAYERS + 1];		// throttle for the cooldown hint

public Plugin myinfo =
{
	name = "[L4D2] Killing Floor Perk Bonuses",
	author = "",
	description = "Passive bonuses for Killing Floor perk levels",
	version = PLUGIN_VERSION,
	url = ""
};

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	if (GetEngineVersion() != Engine_Left4Dead2)
	{
		strcopy(error, err_max, "This plugin only supports Left 4 Dead 2.");
		return APLRes_SilentFailure;
	}
	return APLRes_Success;
}

public void OnPluginStart()
{
	CreateConVar("kf_bonuses_version", PLUGIN_VERSION, "Killing Floor Perk Bonuses version", FCVAR_NOTIFY | FCVAR_DONTRECORD);
	HookEvent("heal_success", Event_HealSuccess);
	HookEvent("weapon_given", Event_WeaponGiven);
	HookEvent("pills_used", Event_PillsUsed);
	HookEvent("adrenaline_used", Event_AdrenalineUsed);
	HookEvent("player_spawn", Event_PlayerSpawn);
	HookEvent("weapon_fire", Event_WeaponFire);
	HookEvent("witch_killed", Event_WitchKilled);
	HookEvent("round_start", Event_RoundStart, EventHookMode_PostNoCopy);
	HookEvent("player_left_start_area", Event_LeftStartArea, EventHookMode_PostNoCopy);
	HookEventEx("upgrade_pack_begin", Event_UpgradePackBegin);
	HookEventEx("upgrade_pack_used", Event_UpgradePackUsed);
	HookEventEx("finale_start", Event_FinaleStart, EventHookMode_PostNoCopy);
	HookEventEx("gauntlet_finale_start", Event_FinaleStart, EventHookMode_PostNoCopy);

	g_cvPillsDecay = FindConVar("pain_pills_decay_rate");

	g_cvCrawlSpeed = FindConVar("survivor_crawl_speed");
	if (g_cvCrawlSpeed != null)
	{
		g_fBaseCrawlSpeed = g_cvCrawlSpeed.FloatValue;
		g_cvCrawlSpeed.AddChangeHook(OnCrawlSpeedChanged);
	}

	g_cvDownedPenalty = FindConVar("survivor_incapacitated_accuracy_penalty");
	if (g_cvDownedPenalty != null)
	{
		g_fBaseDownedPenalty = g_cvDownedPenalty.FloatValue;
		g_cvDownedPenalty.AddChangeHook(OnDownedPenaltyChanged);
	}

	g_cvAllowCrawling = FindConVar("survivor_allow_crawling");
	if (g_cvAllowCrawling != null)
	{
		g_iAllowCrawlingBefore = g_cvAllowCrawling.IntValue;
		g_cvAllowCrawling.AddChangeHook(OnAllowCrawlingChanged);
		ForceCrawling();
	}

	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i))
		{
			OnClientPutInServer(i);
		}
	}

	// Late load: hook doors and witches that already exist.
	char cls[64];
	for (int ent = MaxClients + 1; ent < GetMaxEntities() && ent < MAX_EDICTS; ent++)
	{
		if (!IsValidEntity(ent) || !GetEntityClassname(ent, cls, sizeof(cls)))
		{
			continue;
		}
		if (IsDoorClass(cls))
		{
			HookDoor(ent);
		}
		else if (GetEntityGlowKind(ent, cls) != -1)
		{
			CreateGlow(ent, GetEntityGlowKind(ent, cls));
		}
	}
}

public void OnPluginEnd()
{
	if (g_cvAllowCrawling != null)
	{
		g_cvAllowCrawling.RemoveChangeHook(OnAllowCrawlingChanged);
		g_cvAllowCrawling.SetInt(g_iAllowCrawlingBefore);
	}

	RestoreCrawlSpeed();
	if (g_cvCrawlSpeed != null)
	{
		char base[16];
		FloatToString(g_fBaseCrawlSpeed, base, sizeof(base));
		for (int i = 1; i <= MaxClients; i++)
		{
			if (IsClientInGame(i) && !IsFakeClient(i) && g_fSentCrawlSpeed[i] != 0.0)
			{
				SendConVarValue(i, g_cvCrawlSpeed, base);
			}
		}
	}

	RestoreDownedPenalty();
	if (g_cvDownedPenalty != null)
	{
		char base[16];
		FloatToString(g_fBaseDownedPenalty, base, sizeof(base));
		for (int i = 1; i <= MaxClients; i++)
		{
			if (IsClientInGame(i) && !IsFakeClient(i) && g_fSentDownedPenalty[i] >= 0.0)
			{
				SendConVarValue(i, g_cvDownedPenalty, base);
			}
		}
	}
	for (int ent = MaxClients + 1; ent < MAX_EDICTS; ent++)
	{
		RemoveGlow(ent);
	}

	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && g_fSpeedSet[i] > 0.0
			&& GetEntPropFloat(i, Prop_Send, "m_flLaggedMovementValue") == g_fSpeedSet[i])
		{
			SetEntPropFloat(i, Prop_Send, "m_flLaggedMovementValue", 1.0);
		}
	}
}

public void OnClientPutInServer(int client)
{
	g_fSpeedSet[client] = 0.0;
	g_fDeployBegin[client] = 0.0;
	g_fFinalePackUsed[client] = 0.0;
	g_fPackHintAt[client] = 0.0;
	g_iHeldMedicLevel[client] = 0;
	SDKHook(client, SDKHook_WeaponEquipPost, OnWeaponEquipPost);
	g_fSentCrawlSpeed[client] = 0.0;
	g_fSentDownedPenalty[client] = -1.0;
	SDKHook(client, SDKHook_PreThink, OnClientPreThink);
	SDKHook(client, SDKHook_PostThink, OnClientPostThink);
	SDKHook(client, SDKHook_PostThinkPost, OnClientPostThinkPost);
	g_iReloadWeaponRef[client] = INVALID_ENT_REFERENCE;
	g_iSavedClip[client] = -1;
	g_bShotThisTick[client] = false;
}

public void OnAllPluginsLoaded()
{
	g_cvDebug = FindConVar("kf_debug");
}

void DebugPrint(int client, const char[] fmt, any ...)
{
	if (g_cvDebug == null || !g_cvDebug.BoolValue)
	{
		return;
	}
	char buffer[192];
	VFormat(buffer, sizeof(buffer), fmt, 3);
	PrintToConsole(client, "[KF bonus] %s", buffer);
}

// =====================================================================
// Medic: medkit heal floor
// =====================================================================

public void Event_HealSuccess(Event event, const char[] name, bool dontBroadcast)
{
	if (!KF_AreRewardsEnabled())
	{
		return;
	}

	int healer = GetClientOfUserId(event.GetInt("userid"));
	if (healer == 0 || IsFakeClient(healer) || !KF_IsClientLoaded(healer) || KF_GetClientPerk(healer) != Perk_Medic)
	{
		return;
	}

	int level = KF_GetPerkLevel(healer, Perk_Medic);
	int healTo = g_iMedicHealTo[level < sizeof(g_iMedicHealTo) ? level : sizeof(g_iMedicHealTo) - 1];
	if (healTo <= 0)
	{
		return;
	}

	// Apply next frame so the game's own medkit heal has finished.
	DataPack pack = new DataPack();
	pack.WriteCell(event.GetInt("userid"));
	pack.WriteCell(event.GetInt("subject"));
	pack.WriteCell(healTo);
	RequestFrame(Frame_ApplyMedicHeal, pack);
}

public void Frame_ApplyMedicHeal(DataPack pack)
{
	pack.Reset();
	int healer = GetClientOfUserId(pack.ReadCell());
	int subject = GetClientOfUserId(pack.ReadCell());
	int healTo = pack.ReadCell();
	delete pack;

	if (subject == 0 || !IsClientInGame(subject) || GetClientTeam(subject) != TEAM_SURVIVOR || !IsPlayerAlive(subject)
		|| GetEntProp(subject, Prop_Send, "m_isIncapacitated"))
	{
		return;
	}

	int maxHealth = GetEntProp(subject, Prop_Data, "m_iMaxHealth");
	if (healTo > maxHealth)
	{
		healTo = maxHealth;
	}

	int health = GetClientHealth(subject);
	if (health >= healTo)
	{
		return;
	}

	SetEntityHealth(subject, healTo);
	// A medkit already clears temp health; make sure none stacks on top.
	SetEntPropFloat(subject, Prop_Send, "m_healthBuffer", 0.0);

	if (healer != 0 && IsClientInGame(healer))
	{
		DebugPrint(healer, "medic heal bonus: %N %d -> %d hp", subject, health, healTo);
	}
}

// =====================================================================
// Medic: pain pills and adrenaline bonuses
// =====================================================================

// The client's Medic level + 1, or 0 if they aren't a loaded human Medic.
int GetMedicLevelTag(int client)
{
	if (client == 0 || !IsClientInGame(client) || IsFakeClient(client) || !KF_IsClientLoaded(client)
		|| KF_GetClientPerk(client) != Perk_Medic)
	{
		return 0;
	}
	return KF_GetPerkLevel(client, Perk_Medic) + 1;
}

int GetItemTag(int entity)
{
	if (entity <= MaxClients || entity >= sizeof(g_iItemRef) || g_iItemRef[entity] != EntIndexToEntRef(entity))
	{
		return 0;
	}
	return g_iItemMedicLevel[entity];
}

bool IsMedicItem(int entity)
{
	char cls[32];
	return entity > MaxClients && IsValidEntity(entity) && GetEntityClassname(entity, cls, sizeof(cls))
		&& (StrEqual(cls, "weapon_pain_pills") || StrEqual(cls, "weapon_adrenaline"));
}

// Medic level (+1) that a use by this client counts at; resets the held tag.
int TakeUseLevelTag(int client)
{
	int tag = GetMedicLevelTag(client);
	if (g_iHeldMedicLevel[client] > tag)
	{
		tag = g_iHeldMedicLevel[client];
	}
	g_iHeldMedicLevel[client] = 0;
	return tag;
}

public void Event_PlayerSpawn(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client != 0)
	{
		g_iHeldMedicLevel[client] = 0;
		g_bSpawnAmmoGiven[client] = false;
		CreateTimer(LASER_SPAWN_DELAY, Timer_SpawnLaser, GetClientUserId(client), TIMER_FLAG_NO_MAPCHANGE);
	}
}

public void OnWeaponEquipPost(int client, int weapon)
{
	if (IsMedicItem(weapon))
	{
		g_iHeldMedicLevel[client] = GetItemTag(weapon);
	}

	FillMagOnPickup(client, weapon);
	FillChainsawOnPickup(client, weapon);

	if (!g_bLeftStartArea && weapon > MaxClients && GetPlayerWeaponSlot(client, 0) == weapon)
	{
		GiveSharpshooterLaser(client);
		GiveSpawnAmmo(client);
	}
}

// =====================================================================
// Sharpshooter laser sight
// =====================================================================

public void OnMapStart()
{
	ResetFinale();
	g_bLeftStartArea = false;
}

public void Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
	ResetFinale();
	g_bLeftStartArea = false;
}

public void Event_LeftStartArea(Event event, const char[] name, bool dontBroadcast)
{
	g_bLeftStartArea = true;
}

public Action Timer_SpawnLaser(Handle timer, int userid)
{
	int client = GetClientOfUserId(userid);
	if (client != 0)
	{
		GiveSharpshooterLaser(client);
		GiveSpawnAmmo(client);
	}
	return Plugin_Stop;
}

// Picking Sharpshooter in the start area lasers the gun already held.
public void KF_OnPerkSelected(int client, KFPerk perk)
{
	if (!g_bLeftStartArea && perk == Perk_Sharpshooter)
	{
		GiveSharpshooterLaser(client);
	}
	if (!g_bLeftStartArea && (perk == Perk_Firebug || perk == Perk_Demolitions))
	{
		GiveSpawnAmmo(client);
	}
}

// Firebug/Demolitions: one clip of incendiary/explosive ammo in the primary, once per life.
void GiveSpawnAmmo(int client)
{
	if (g_bSpawnAmmoGiven[client] || !KF_AreRewardsEnabled() || !IsClientInGame(client) || IsFakeClient(client)
		|| GetClientTeam(client) != TEAM_SURVIVOR || !IsPlayerAlive(client))
	{
		return;
	}
	KFPerk perk = KF_GetClientPerk(client);
	if ((perk != Perk_Firebug && perk != Perk_Demolitions) || KF_GetPerkLevel(client, perk) < SPAWN_AMMO_LEVEL)
	{
		return;
	}

	int weapon = GetPlayerWeaponSlot(client, 0);
	if (weapon == -1 || !HasEntProp(weapon, Prop_Send, "m_upgradeBitVec")
		|| !HasEntProp(weapon, Prop_Send, "m_nUpgradedPrimaryAmmoLoaded"))
	{
		return;
	}
	char cls[48];
	GetEntityClassname(weapon, cls, sizeof(cls));
	if (StrEqual(cls, "weapon_rifle_m60") || StrEqual(cls, "weapon_grenade_launcher"))
	{
		return;
	}
	int clip = GetEntProp(weapon, Prop_Send, "m_iClip1");
	if (clip <= 0)
	{
		return;
	}

	int bits = GetEntProp(weapon, Prop_Send, "m_upgradeBitVec");
	if ((bits & (UPGRADE_INCENDIARY | UPGRADE_EXPLOSIVE)) && GetEntProp(weapon, Prop_Send, "m_nUpgradedPrimaryAmmoLoaded") > 0)
	{
		g_bSpawnAmmoGiven[client] = true;	// already has upgraded ammo; leave it
		return;
	}
	int ammoBit = perk == Perk_Firebug ? UPGRADE_INCENDIARY : UPGRADE_EXPLOSIVE;
	bits = (bits & ~(UPGRADE_INCENDIARY | UPGRADE_EXPLOSIVE)) | ammoBit;
	SetEntProp(weapon, Prop_Send, "m_upgradeBitVec", bits);
	SetEntProp(weapon, Prop_Send, "m_nUpgradedPrimaryAmmoLoaded", clip);
	g_bSpawnAmmoGiven[client] = true;
	DebugPrint(client, "spawn clip of %s ammo (%d rounds) on primary %d",
		perk == Perk_Firebug ? "incendiary" : "explosive", clip, weapon);
}

void GiveSharpshooterLaser(int client)
{
	if (!KF_AreRewardsEnabled() || !IsClientInGame(client) || IsFakeClient(client)
		|| GetClientTeam(client) != TEAM_SURVIVOR || !IsPlayerAlive(client)
		|| KF_GetClientPerk(client) != Perk_Sharpshooter
		|| KF_GetPerkLevel(client, Perk_Sharpshooter) < SHARPSHOOTER_LASER_LEVEL)
	{
		return;
	}

	int weapon = GetPlayerWeaponSlot(client, 0);
	if (weapon == -1 || !HasEntProp(weapon, Prop_Send, "m_upgradeBitVec"))
	{
		return;
	}

	int bits = GetEntProp(weapon, Prop_Send, "m_upgradeBitVec");
	if (!(bits & UPGRADE_LASER))
	{
		SetEntProp(weapon, Prop_Send, "m_upgradeBitVec", bits | UPGRADE_LASER);
		DebugPrint(client, "Sharpshooter laser sight on primary %d", weapon);
	}
}

public void Event_WeaponGiven(Event event, const char[] name, bool dontBroadcast)
{
	int weaponId = event.GetInt("weapon");
	if (weaponId != WEPID_PAIN_PILLS && weaponId != WEPID_ADRENALINE)
	{
		return;
	}

	int receiver = GetClientOfUserId(event.GetInt("userid"));
	int giver = GetClientOfUserId(event.GetInt("giver"));
	if (receiver == 0 || giver == 0 || receiver == giver)
	{
		return;
	}

	// An item a non-Medic passes on keeps the level a Medic gave it.
	int entity = event.GetInt("weaponentid");
	int tag = GetMedicLevelTag(giver);
	int existing = GetItemTag(entity);
	if (existing > tag)
	{
		tag = existing;
	}

	if (entity > MaxClients && entity < sizeof(g_iItemRef) && IsValidEntity(entity))
	{
		g_iItemRef[entity] = EntIndexToEntRef(entity);
		g_iItemMedicLevel[entity] = tag;
	}
	g_iHeldMedicLevel[receiver] = tag;

	if (tag > 0)
	{
		DebugPrint(giver, "passed %s to %N at Medic level %d (ent %d)",
			weaponId == WEPID_PAIN_PILLS ? "pills" : "adrenaline", receiver, tag - 1, entity);
	}
}

// ---- Pills: bonus temp health ----

public void Event_PillsUsed(Event event, const char[] name, bool dontBroadcast)
{
	int userid = event.GetInt("userid");
	int client = GetClientOfUserId(userid);
	if (client == 0)
	{
		return;
	}

	int tag = TakeUseLevelTag(client);
	if (tag <= 0 || !KF_AreRewardsEnabled())
	{
		return;
	}

	int level = tag - 1;
	int bonus = g_iMedicPillsBonus[level < sizeof(g_iMedicPillsBonus) ? level : sizeof(g_iMedicPillsBonus) - 1];

	// Apply next frame so the game's own +50 is already in m_healthBuffer.
	DataPack pack = new DataPack();
	pack.WriteCell(userid);
	pack.WriteCell(bonus);
	RequestFrame(Frame_ApplyPillsBonus, pack);
}
public void Frame_ApplyPillsBonus(DataPack pack)
{
	pack.Reset();
	int client = GetClientOfUserId(pack.ReadCell());
	int bonus = pack.ReadCell();
	delete pack;

	if (client == 0 || !IsClientInGame(client) || GetClientTeam(client) != TEAM_SURVIVOR || !IsPlayerAlive(client)
		|| GetEntProp(client, Prop_Send, "m_isIncapacitated"))
	{
		return;
	}

	// Current temp health, with decay applied, then restart the decay clock from now.
	float decay = g_cvPillsDecay != null ? g_cvPillsDecay.FloatValue : 0.27;
	float now = GetGameTime();
	float temp = GetEntPropFloat(client, Prop_Send, "m_healthBuffer")
		- (now - GetEntPropFloat(client, Prop_Send, "m_healthBufferTime")) * decay;
	if (temp < 0.0)
	{
		temp = 0.0;
	}

	float room = float(GetEntProp(client, Prop_Data, "m_iMaxHealth") - GetClientHealth(client));
	float newTemp = temp + float(bonus);
	if (newTemp > room)
	{
		newTemp = room;
	}
	if (newTemp <= temp)
	{
		return;
	}

	SetEntPropFloat(client, Prop_Send, "m_healthBuffer", newTemp);
	SetEntPropFloat(client, Prop_Send, "m_healthBufferTime", now);
	DebugPrint(client, "medic pills bonus: temp %.0f -> %.0f (+%d)", temp, newTemp, bonus);
}

// ---- Adrenaline: longer effect ----

public void Event_AdrenalineUsed(Event event, const char[] name, bool dontBroadcast)
{
	int userid = event.GetInt("userid");
	int client = GetClientOfUserId(userid);
	if (client == 0)
	{
		return;
	}

	int tag = TakeUseLevelTag(client);
	float bonus = float(tag) * ADRENALINE_SECONDS_PER_LEVEL;	// tag = level + 1: level 0 = +1 s
	if (bonus <= 0.0 || !KF_AreRewardsEnabled())
	{
		return;
	}

	// Apply next frame so the game has started its own adrenaline timer.
	DataPack pack = new DataPack();
	pack.WriteCell(userid);
	pack.WriteFloat(bonus);
	RequestFrame(Frame_ApplyAdrenalineBonus, pack);
}

public void Frame_ApplyAdrenalineBonus(DataPack pack)
{
	pack.Reset();
	int client = GetClientOfUserId(pack.ReadCell());
	float bonus = pack.ReadFloat();
	delete pack;

	if (client == 0 || !IsClientInGame(client) || !IsPlayerAlive(client)
		|| !GetEntProp(client, Prop_Send, "m_bAdrenalineActive", 1))
	{
		return;
	}

	// CTerrorPlayer's adrenaline CountdownTimer sits 12 bytes before
	// m_bAdrenalineActive: +4 duration, +8 end timestamp (as in left4dhooks_lux_library).
	static int timer = -1;
	if (timer == -1)
	{
		timer = FindSendPropInfo("CTerrorPlayer", "m_bAdrenalineActive") - 12;
	}

	float now = GetGameTime();
	float remaining = GetEntDataFloat(client, timer + 8) - now;
	if (remaining <= 0.0)
	{
		return;
	}

	float total = remaining + bonus;
	SetEntDataFloat(client, timer + 4, total, true);
	SetEntDataFloat(client, timer + 8, now + total, true);
	DebugPrint(client, "medic adrenaline bonus: %.1f s -> %.1f s (+%.0f s)", remaining, total, bonus);
}

// =====================================================================
// Door repair: any survivor's bullets repair doors; Support overheals them
// =====================================================================

bool IsDoorClass(const char[] cls)
{
	return StrEqual(cls, "prop_door_rotating") || StrEqual(cls, "prop_door_rotating_checkpoint");
}

public void OnEntityCreated(int entity, const char[] classname)
{
	if (entity <= MaxClients || entity >= MAX_EDICTS)
	{
		return;
	}
	if (IsDoorClass(classname))
	{
		SDKHook(entity, SDKHook_SpawnPost, OnDoorSpawnPost);
	}
	else if (StrEqual(classname, "witch") || StrEqual(classname, "weapon_spawn") || GetItemGlowKind(classname) != -1)
	{
		SDKHook(entity, SDKHook_SpawnPost, OnGlowTargetSpawnPost);
	}
	else if (StrEqual(classname, "upgrade_ammo_incendiary") || StrEqual(classname, "upgrade_ammo_explosive"))
	{
		g_iInfinitePackRef[entity] = INVALID_ENT_REFERENCE;
		SDKHook(entity, SDKHook_SpawnPost, OnAmmoPackSpawnPost);
	}
}

public void OnEntityDestroyed(int entity)
{
	if (entity > MaxClients && entity < MAX_EDICTS)
	{
		RemoveGlow(entity);
	}
}

public void OnDoorSpawnPost(int entity)
{
	HookDoor(entity);
}

void HookDoor(int entity)
{
	int health = GetEntProp(entity, Prop_Data, "m_iHealth");
	int maxHealth = GetEntProp(entity, Prop_Data, "m_iMaxHealth");
	g_iDoorRef[entity] = EntIndexToEntRef(entity);
	g_iDoorMaxHealth[entity] = maxHealth > health ? maxHealth : health;
	g_iDoorPeak[entity] = health > g_iDoorMaxHealth[entity] ? health : g_iDoorMaxHealth[entity];
	g_iDoorDebt[entity] = g_iDoorPeak[entity] - health;
	SDKHook(entity, SDKHook_TraceAttack, OnDoorTraceAttack);
	SDKHook(entity, SDKHook_OnTakeDamage, OnDoorTakeDamage);
	SDKHook(entity, SDKHook_OnTakeDamagePost, OnDoorTakeDamagePost);
}

bool IsMeleeWeapon(int entity)
{
	char cls[32];
	return entity > MaxClients && IsValidEntity(entity) && GetEntityClassname(entity, cls, sizeof(cls))
		&& StrEqual(cls, "weapon_melee");
}

// Real damage to a door (infected, explosions, ...) is health that may be
// repaired for points.
public Action OnDoorTakeDamage(int door, int &attacker, int &inflictor, float &damage, int &damagetype)
{
	g_iDoorPreHealth[door] = GetEntProp(door, Prop_Data, "m_iHealth");
	return Plugin_Continue;
}

public void OnDoorTakeDamagePost(int door, int attacker, int inflictor, float damage, int damagetype)
{
	if (g_iDoorRef[door] != EntIndexToEntRef(door))
	{
		return;
	}
	int lost = g_iDoorPreHealth[door] - GetEntProp(door, Prop_Data, "m_iHealth");
	if (lost > 0)
	{
		g_iDoorDebt[door] += lost;
	}
}

// Bullets call TraceAttack on whatever they hit, whether or not the game would
// let survivor bullets damage the door, so the repair hooks it there.
public Action OnDoorTraceAttack(int door, int &attacker, int &inflictor, float &damage, int &damagetype,
	int &ammotype, int hitbox, int hitgroup)
{
	if (attacker < 1 || attacker > MaxClients || !IsClientInGame(attacker) || IsFakeClient(attacker)
		|| GetClientTeam(attacker) != TEAM_SURVIVOR || !KF_AreRewardsEnabled())
	{
		return Plugin_Continue;
	}

	// Guns only (shotgun pellets included); not melee, fire or blasts.
	if (!(damagetype & (DMG_BULLET | DMG_BUCKSHOT)) || (damagetype & (DMG_BURN | DMG_BLAST)))
	{
		return Plugin_Continue;
	}

	int spawnHealth = g_iDoorRef[door] == EntIndexToEntRef(door) ? g_iDoorMaxHealth[door] : 0;
	if (spawnHealth <= 0)
	{
		return Plugin_Continue;	// unbreakable door: nothing to repair
	}

	// Everyone repairs up to 100%; Support overheals by 25% per level.
	int maxHealth = spawnHealth;
	if (KF_IsClientLoaded(attacker) && KF_GetClientPerk(attacker) == Perk_Support)
	{
		int level = KF_GetPerkLevel(attacker, Perk_Support);
		if (level > DOOR_OVERHEAL_MAX_LEVEL)
		{
			level = DOOR_OVERHEAL_MAX_LEVEL;
		}
		if (level > 0)
		{
			maxHealth = RoundToFloor(float(spawnHealth) * (1.0 + DOOR_OVERHEAL_PER_LEVEL * float(level)));
		}
	}

	int health = GetEntProp(door, Prop_Data, "m_iHealth");
	int repaired = health + RoundToCeil(damage);
	if (repaired > maxHealth)
	{
		repaired = maxHealth;
	}

	if (repaired > health)
	{
		SetEntProp(door, Prop_Data, "m_iHealth", repaired);

		// Support's second requirement (KF1 welding points): only health lost to
		// real damage, plus overheal above the door's highest health so far.
		int peak = g_iDoorPeak[door];
		int below = (repaired < peak ? repaired : peak) - health;
		if (below < 0)
		{
			below = 0;
		}
		int fromDebt = below < g_iDoorDebt[door] ? below : g_iDoorDebt[door];
		int above = repaired - (health > peak ? health : peak);
		if (above < 0)
		{
			above = 0;
		}
		g_iDoorDebt[door] -= fromDebt;
		if (repaired > peak)
		{
			g_iDoorPeak[door] = repaired;
		}

		int credit = fromDebt + above;
		if (credit > 0)
		{
			KF_AddStat(attacker, "support_door_repair", credit);
		}
		DebugPrint(attacker, "repaired door %d: %d -> %d / %d hp, +%d credit (support_door_repair %d)",
			door, health, repaired, maxHealth, credit, KF_GetStat(attacker, "support_door_repair"));
	}

	return Plugin_Handled;
}

// =====================================================================
// Spotting outlines: Commando witches, Medic/Firebug/Demolitions/Sharpshooter items
// =====================================================================

// Which perk sees a glow, and its colour.
KFPerk g_GlowPerk[GLOW_KIND_COUNT] = { Perk_Commando, Perk_Medic, Perk_Firebug, Perk_Demolitions, Perk_Sharpshooter };
int g_iGlowColor[GLOW_KIND_COUNT][3] =
{
	{ 255, 64, 64 },	// witch (Commando)
	// Items use the game's own item outline colour (client cvars cl_glow_item_r/g/b
	// default 0.7 / 0.7 / 1.0), so they look like the normal glow, just from farther away.
	{ 179, 179, 255 },	// medical items (Medic)
	{ 179, 179, 255 },	// fire items (Firebug)
	{ 179, 179, 255 },	// explosive items (Demolitions)
	{ 179, 179, 255 },	// laser sight upgrades (Sharpshooter)
};

// Glow kind for an item classname (a "_spawn" suffix is ignored), or -1.
// Follows l4d2_kf_perks' damage associations: Firebug = molotov, gas can,
// fireworks, incendiary ammo; Demolitions = pipe bomb, propane, oxygen,
// grenade launcher, explosive ammo; Medic = the four medical items.
int GetItemGlowKind(const char[] classname)
{
	char cls[64];
	strcopy(cls, sizeof(cls), classname);
	int len = strlen(cls);
	if (len > 6 && StrEqual(cls[len - 6], "_spawn"))
	{
		cls[len - 6] = '\0';
	}
	if (StrEqual(cls, "weapon_first_aid_kit") || StrEqual(cls, "weapon_defibrillator")
		|| StrEqual(cls, "weapon_pain_pills") || StrEqual(cls, "weapon_adrenaline"))
	{
		return GLOW_MEDIC;
	}
	if (StrEqual(cls, "weapon_molotov") || StrEqual(cls, "weapon_gascan")
		|| StrEqual(cls, "weapon_fireworkcrate") || StrEqual(cls, "weapon_upgradepack_incendiary"))
	{
		return GLOW_FIREBUG;
	}
	if (StrEqual(cls, "weapon_pipe_bomb") || StrEqual(cls, "weapon_propanetank")
		|| StrEqual(cls, "weapon_oxygentank") || StrEqual(cls, "weapon_grenade_launcher")
		|| StrEqual(cls, "weapon_upgradepack_explosive"))
	{
		return GLOW_DEMO;
	}
	if (StrEqual(cls, "upgrade_laser_sight"))
	{
		return GLOW_LASER;
	}
	return -1;
}

// Glow kind for a generic weapon_spawn, by its m_weaponID.
int GetWeaponIdGlowKind(int id)
{
	switch (id)
	{
		case 12, 15, 23, 24:	return GLOW_MEDIC;		// first aid kit, pills, adrenaline, defib
		case 13, 16, 29, 30:	return GLOW_FIREBUG;	// molotov, gas can, fireworks, incendiary pack
		case 14, 17, 18, 21, 31:	return GLOW_DEMO;	// pipe bomb, propane, oxygen, grenade launcher, explosive pack
	}
	return -1;
}

// Glow kind for any entity (witch or item), or -1.
int GetEntityGlowKind(int entity, const char[] classname)
{
	if (StrEqual(classname, "witch"))
	{
		return GLOW_WITCH;
	}
	if (StrEqual(classname, "weapon_spawn"))
	{
		return HasEntProp(entity, Prop_Send, "m_weaponID")
			? GetWeaponIdGlowKind(GetEntProp(entity, Prop_Send, "m_weaponID")) : -1;
	}
	return GetItemGlowKind(classname);
}

public void OnGlowTargetSpawnPost(int entity)
{
	// Next frame, so the model (and a weapon_spawn's weapon ID) is set.
	RequestFrame(Frame_CreateGlow, EntIndexToEntRef(entity));
}

public void Frame_CreateGlow(int ref)
{
	int entity = EntRefToEntIndex(ref);
	char cls[64];
	if (entity != INVALID_ENT_REFERENCE && GetEntityClassname(entity, cls, sizeof(cls)))
	{
		int kind = GetEntityGlowKind(entity, cls);
		if (kind != -1)
		{
			CreateGlow(entity, kind);
		}
	}
}

// An invisible bone-merged copy of the target's model that carries a constant
// glow; SetTransmit sends it only to players of the right perk within range.
void CreateGlow(int target, int kind)
{
	if (EntRefToEntIndex(g_iGlowRef[target]) != INVALID_ENT_REFERENCE)
	{
		return;
	}

	char model[PLATFORM_MAX_PATH];
	GetEntPropString(target, Prop_Data, "m_ModelName", model, sizeof(model));
	if (model[0] == '\0')
	{
		return;
	}

	int glow = CreateEntityByName("prop_dynamic_override");
	if (glow == -1)
	{
		return;
	}

	DispatchKeyValue(glow, "model", model);
	DispatchKeyValue(glow, "solid", "0");
	DispatchKeyValue(glow, "disableshadows", "1");
	DispatchKeyValue(glow, "disablereceiveshadows", "1");

	float pos[3], ang[3];
	GetEntPropVector(target, Prop_Data, "m_vecAbsOrigin", pos);
	GetEntPropVector(target, Prop_Data, "m_angRotation", ang);
	TeleportEntity(glow, pos, ang, NULL_VECTOR);
	DispatchSpawn(glow);

	// Follow the target (and a witch's animation) exactly.
	SetVariantString("!activator");
	AcceptEntityInput(glow, "SetParent", target);
	SetEntProp(glow, Prop_Send, "m_fEffects", EF_BONEMERGE | EF_BONEMERGE_FASTCULL | EF_NOSHADOW | EF_NORECEIVESHADOW);

	// The copy itself is invisible; only its glow shows.
	SetEntityRenderMode(glow, RENDER_TRANSCOLOR);
	SetEntityRenderColor(glow, 255, 255, 255, 0);

	SetEntProp(glow, Prop_Send, "m_iGlowType", GLOW_TYPE_CONSTANT);
	SetEntProp(glow, Prop_Send, "m_nGlowRange", 0);	// range is enforced per client in SetTransmit
	SetEntProp(glow, Prop_Send, "m_nGlowRangeMin", 0);
	SetEntProp(glow, Prop_Send, "m_glowColorOverride",
		g_iGlowColor[kind][0] + g_iGlowColor[kind][1] * 256 + g_iGlowColor[kind][2] * 65536);
	SetEntProp(glow, Prop_Send, "m_bFlashing", 0);

	g_iGlowRef[target] = EntIndexToEntRef(glow);
	g_iGlowTargetRef[glow] = EntIndexToEntRef(target);
	g_iGlowKind[glow] = kind;
	SDKHook(glow, SDKHook_SetTransmit, OnGlowTransmit);
}

public void Event_WitchKilled(Event event, const char[] name, bool dontBroadcast)
{
	int witch = event.GetInt("witchid");
	if (witch > MaxClients && witch < MAX_EDICTS)
	{
		RemoveGlow(witch);
	}
}

void RemoveGlow(int target)
{
	int glow = EntRefToEntIndex(g_iGlowRef[target]);
	g_iGlowRef[target] = INVALID_ENT_REFERENCE;
	if (glow != INVALID_ENT_REFERENCE)
	{
		g_iGlowTargetRef[glow] = INVALID_ENT_REFERENCE;
		RemoveEntity(glow);
	}
}

// Squared spotting range in units for this client and glow kind, or 0.0 if they don't see it.
float GetSpotRangeSq(int client, int kind)
{
	KFPerk perk = g_GlowPerk[kind];
	if (IsFakeClient(client) || GetClientTeam(client) != TEAM_SURVIVOR || !IsPlayerAlive(client)
		|| !KF_IsClientLoaded(client) || KF_GetClientPerk(client) != perk || !KF_AreRewardsEnabled())
	{
		return 0.0;
	}
	int level = KF_GetPerkLevel(client, perk);
	float range = g_fSpotMeters[level < sizeof(g_fSpotMeters) ? level : sizeof(g_fSpotMeters) - 1]
		* UNITS_PER_METER;
	return range * range;
}

public Action OnGlowTransmit(int glow, int client)
{
	// A parented entity can be flagged to always transmit; clear it so this hook decides.
	int flags = GetEdictFlags(glow);
	if (flags & FL_EDICT_ALWAYS)
	{
		SetEdictFlags(glow, flags & ~FL_EDICT_ALWAYS);
	}

	int target = EntRefToEntIndex(g_iGlowTargetRef[glow]);
	if (target == INVALID_ENT_REFERENCE || client < 1 || client > MaxClients || !IsClientInGame(client))
	{
		return Plugin_Handled;
	}

	// An item someone is carrying doesn't glow.
	if (g_iGlowKind[glow] != GLOW_WITCH)
	{
		int owner = GetEntPropEnt(target, Prop_Send, "m_hOwnerEntity");
		if (owner <= 0 && HasEntProp(target, Prop_Send, "m_hOwner"))
		{
			owner = GetEntPropEnt(target, Prop_Send, "m_hOwner");
		}
		if (owner > 0 && owner <= MaxClients)
		{
			return Plugin_Handled;
		}
	}

	float rangeSq = GetSpotRangeSq(client, g_iGlowKind[glow]);
	if (rangeSq <= 0.0)
	{
		return Plugin_Handled;
	}

	// Distance from the nearest point between the player's feet and eyes, so a
	// short range still reaches items on the floor (eyes are ~1.6 m up).
	float eye[3], feet[3], pos[3];
	GetClientEyePosition(client, eye);
	GetClientAbsOrigin(client, feet);
	GetEntPropVector(target, Prop_Data, "m_vecAbsOrigin", pos);
	float z = pos[2] < feet[2] ? feet[2] : (pos[2] > eye[2] ? eye[2] : pos[2]);
	float dx = pos[0] - eye[0], dy = pos[1] - eye[1], dz = pos[2] - z;
	return dx * dx + dy * dy + dz * dz <= rangeSq ? Plugin_Continue : Plugin_Handled;
}

// =====================================================================
// Crawling always on, and Gunslinger: faster incapped crawling
// =====================================================================

public void OnConfigsExecuted()
{
	ForceCrawling();	// server.cfg / map configs may have turned it off
}

void ForceCrawling()
{
	if (g_cvAllowCrawling != null && !g_cvAllowCrawling.BoolValue)
	{
		g_cvAllowCrawling.SetInt(1);
	}
}

public void OnAllowCrawlingChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
	if (!convar.BoolValue)
	{
		convar.SetInt(1);
	}
}

public void OnCrawlSpeedChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
	if (!g_bCrawlSwapped)
	{
		g_fBaseCrawlSpeed = convar.FloatValue;	// a real change by the server/admin
	}
}

// Gunslinger level of an incapped human Gunslinger, or 0 if no incapped bonus applies.
int GetDownedGunslingerLevel(int client)
{
	if (IsFakeClient(client) || GetClientTeam(client) != TEAM_SURVIVOR || !IsPlayerAlive(client)
		|| !GetEntProp(client, Prop_Send, "m_isIncapacitated") || GetEntProp(client, Prop_Send, "m_isHangingFromLedge")
		|| !KF_IsClientLoaded(client) || KF_GetClientPerk(client) != Perk_Gunslinger || !KF_AreRewardsEnabled())
	{
		return 0;
	}
	return KF_GetPerkLevel(client, Perk_Gunslinger);
}

// The client's crawl speed, or 0.0 for the server's normal value.
float GetCrawlBonusSpeed(int client)
{
	int level = GetDownedGunslingerLevel(client);
	if (level <= 0)
	{
		return 0.0;
	}
	return g_fBaseCrawlSpeed * (1.0 + CRAWL_BONUS_PER_LEVEL * float(level));
}

public void OnClientPreThink(int client)
{
	UpdatePerkSpeed(client);

	if (g_cvCrawlSpeed == null)
	{
		return;
	}

	float speed = GetCrawlBonusSpeed(client);

	// Keep the client's prediction in line with the server.
	if (speed != g_fSentCrawlSpeed[client] && !IsFakeClient(client))
	{
		char value[16];
		FloatToString(speed > 0.0 ? speed : g_fBaseCrawlSpeed, value, sizeof(value));
		SendConVarValue(client, g_cvCrawlSpeed, value);
		g_fSentCrawlSpeed[client] = speed;
		if (speed > 0.0)
		{
			DebugPrint(client, "survivalist crawl speed %.1f (server %.1f)", speed, g_fBaseCrawlSpeed);
		}
	}

	if (speed > 0.0)
	{
		g_bCrawlSwapped = true;
		g_cvCrawlSpeed.SetFloat(speed, false, false);	// not replicated, no chat notice
	}
}

public void OnClientPostThink(int client)
{
	RestoreCrawlSpeed();
	ApplyDownedPenalty(client);	// the weapon's spread update runs inside PostThink
}

void RestoreCrawlSpeed()
{
	if (g_bCrawlSwapped && g_cvCrawlSpeed != null)
	{
		g_cvCrawlSpeed.SetFloat(g_fBaseCrawlSpeed, false, false);
		g_bCrawlSwapped = false;
	}
}

// =====================================================================
// Gunslinger: no (or less) accuracy penalty while incapped
// =====================================================================

public void OnDownedPenaltyChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
	if (!g_bDownedPenaltySwapped)
	{
		g_fBaseDownedPenalty = convar.FloatValue;	// a real change by the server/admin
	}
}

// Share of the incapped accuracy penalty left at a Gunslinger level (1.0 = all, 0.0 = none).
float GetDownedPenaltyScale(int level)
{
	return 1.0 - float(CapLevel(level, DOWNED_ACCURACY_MAX_LEVEL)) / float(DOWNED_ACCURACY_MAX_LEVEL);
}

void ApplyDownedPenalty(int client)
{
	if (g_cvDownedPenalty == null)
	{
		return;
	}

	int level = GetDownedGunslingerLevel(client);
	float penalty = level > 0 ? g_fBaseDownedPenalty * GetDownedPenaltyScale(level) : -1.0;

	// Keep the client's prediction in line with the server.
	if (penalty != g_fSentDownedPenalty[client] && !IsFakeClient(client))
	{
		char value[16];
		FloatToString(level > 0 ? penalty : g_fBaseDownedPenalty, value, sizeof(value));
		SendConVarValue(client, g_cvDownedPenalty, value);
		g_fSentDownedPenalty[client] = penalty;
		if (level > 0)
		{
			DebugPrint(client, "gunslinger incapped accuracy penalty %.3f (server %.3f)", penalty, g_fBaseDownedPenalty);
		}
	}

	if (level > 0)
	{
		g_bDownedPenaltySwapped = true;
		g_cvDownedPenalty.SetFloat(penalty, false, false);	// not replicated, no chat notice
	}
}

void RestoreDownedPenalty()
{
	if (g_bDownedPenaltySwapped && g_cvDownedPenalty != null)
	{
		g_cvDownedPenalty.SetFloat(g_fBaseDownedPenalty, false, false);
		g_bDownedPenaltySwapped = false;
	}
}

// =====================================================================
// Movement speed (Medic, Berserker)
// =====================================================================

// Movement multiplier from the client's selected perk (1.0 = none).
bool IsChainsaw(int entity)
{
	char cls[32];
	return entity > MaxClients && IsValidEntity(entity) && GetEntityClassname(entity, cls, sizeof(cls))
		&& StrEqual(cls, "weapon_chainsaw");
}

float GetPerkSpeed(int client)
{
	if (!KF_AreRewardsEnabled() || IsFakeClient(client) || GetClientTeam(client) != TEAM_SURVIVOR
		|| !IsPlayerAlive(client) || GetEntProp(client, Prop_Send, "m_isIncapacitated")
		|| !KF_IsClientLoaded(client))
	{
		return 1.0;
	}

	KFPerk perk = KF_GetClientPerk(client);
	if (perk == Perk_Medic)
	{
		int level = KF_GetPerkLevel(client, Perk_Medic);
		if (level > SPEED_MAX_LEVEL)
		{
			level = SPEED_MAX_LEVEL;
		}
		return 1.0 + MEDIC_SPEED_PER_LEVEL * float(level);
	}
	int active = GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon");
	if ((perk == Perk_Berserker && (IsMeleeWeapon(active) || IsChainsaw(active)))
		|| (perk == Perk_Gunslinger && IsPistolKind(GetMagKind(active))))
	{
		int level = KF_GetPerkLevel(client, perk);
		if (level > SPEED_MAX_LEVEL)
		{
			level = SPEED_MAX_LEVEL;
		}
		return 1.0 + WEAPON_SPEED_PER_LEVEL * float(level);
	}
	return 1.0;
}

void UpdatePerkSpeed(int client)
{
	float current = GetEntPropFloat(client, Prop_Send, "m_flLaggedMovementValue");

	// Another plugin owns a different value: leave it until it is back to normal.
	if (current != 1.0 && current != g_fSpeedSet[client])
	{
		g_fSpeedSet[client] = 0.0;
		return;
	}

	float want = GetPerkSpeed(client);
	if (want != current)
	{
		SetEntPropFloat(client, Prop_Send, "m_flLaggedMovementValue", want);
		DebugPrint(client, "perk movement speed x%.3f", want);
	}
	g_fSpeedSet[client] = want != 1.0 ? want : 0.0;
}

// =====================================================================
// Firebug / Demolitions: infinite ammo packs
// =====================================================================

public void Event_UpgradePackBegin(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client <= 0 || !IsClientInGame(client))
	{
		return;
	}
	int weapon = GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon");
	char cls[48];
	if (weapon <= MaxClients || !IsValidEntity(weapon) || !GetEntityClassname(weapon, cls, sizeof(cls)))
	{
		return;
	}
	if (StrEqual(cls, "weapon_upgradepack_incendiary") || StrEqual(cls, "weapon_upgradepack_explosive"))
	{
		g_fDeployBegin[client] = GetGameTime();
		g_bDeployExplosive[client] = StrEqual(cls, "weapon_upgradepack_explosive");
	}
}

public void OnAmmoPackSpawnPost(int entity)
{
	// The owner may only be set after spawn; check on the next frame.
	RequestFrame(Frame_CheckAmmoPack, EntIndexToEntRef(entity));
}

public void Frame_CheckAmmoPack(int ref)
{
	int entity = EntRefToEntIndex(ref);
	if (entity == INVALID_ENT_REFERENCE)
	{
		return;
	}
	char cls[48];
	GetEntityClassname(entity, cls, sizeof(cls));
	bool explosive = StrEqual(cls, "upgrade_ammo_explosive");

	int deployer = FindPackDeployer(entity, explosive);
	if (deployer <= 0 || !KF_AreRewardsEnabled() || IsFakeClient(deployer) || !KF_IsClientLoaded(deployer))
	{
		return;
	}
	KFPerk perk = explosive ? Perk_Demolitions : Perk_Firebug;
	int level = KF_GetPerkLevel(deployer, perk);
	if (KF_GetClientPerk(deployer) != perk || level < INFINITE_AMMO_PACK_LEVEL)
	{
		return;
	}
	if (!HasEntProp(entity, Prop_Send, "m_iUsedBySurvivorsMask"))
	{
		LogError("%s has no m_iUsedBySurvivorsMask; infinite ammo packs are disabled.", cls);
		return;
	}
	g_iInfinitePackRef[entity] = ref;
	SetEntProp(entity, Prop_Send, "m_iUsedBySurvivorsMask", 0);
	SDKHook(entity, SDKHook_Use, OnAmmoPackUse);
	DebugPrint(deployer, "infinite %s ammo pack (%s level %d)", explosive ? "explosive" : "incendiary",
		explosive ? "Demolitions" : "Firebug", level);
}

// The deployer: the pack's owner if the game sets one, otherwise the nearest
// survivor who started deploying the same kind of pack in the last few seconds.
int FindPackDeployer(int entity, bool explosive)
{
	int owner = GetEntPropEnt(entity, Prop_Send, "m_hOwnerEntity");
	if (owner > 0 && owner <= MaxClients && IsClientInGame(owner))
	{
		return owner;
	}

	float pos[3], other[3];
	GetEntPropVector(entity, Prop_Send, "m_vecOrigin", pos);
	float now = GetGameTime();
	int best = 0;
	float bestDist = DEPLOY_MATCH_DIST_SQ;
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || GetClientTeam(i) != TEAM_SURVIVOR || g_fDeployBegin[i] <= 0.0
			|| now - g_fDeployBegin[i] > DEPLOY_MATCH_SECONDS || g_bDeployExplosive[i] != explosive)
		{
			continue;
		}
		GetClientAbsOrigin(i, other);
		float dist = GetVectorDistance(pos, other, true);
		if (dist <= bestDist)
		{
			bestDist = dist;
			best = i;
		}
	}
	if (best > 0)
	{
		g_fDeployBegin[best] = 0.0;
	}
	return best;
}

bool IsInfinitePack(int entity)
{
	return entity > MaxClients && entity < MAX_EDICTS && g_iInfinitePackRef[entity] != INVALID_ENT_REFERENCE
		&& g_iInfinitePackRef[entity] == EntIndexToEntRef(entity);
}

void ResetFinale()
{
	g_bFinale = false;
	for (int i = 1; i <= MaxClients; i++)
	{
		g_fFinalePackUsed[i] = 0.0;
	}
}

public void Event_FinaleStart(Event event, const char[] name, bool dontBroadcast)
{
	g_bFinale = true;
}

// Seconds until the client can use an infinite pack again (0 = now).
float GetFinalePackCooldown(int client)
{
	if (!g_bFinale || g_fFinalePackUsed[client] <= 0.0)
	{
		return 0.0;
	}
	float left = g_fFinalePackUsed[client] + FINALE_PACK_COOLDOWN - GetGameTime();
	return left > 0.0 ? left : 0.0;
}

// Clear the used-by mask before the game checks it, so nobody is ever "already
// used" and the pack is never counted as used up. In a finale, a survivor still
// on cooldown can't use it at all.
public Action OnAmmoPackUse(int entity, int activator, int caller, UseType type, float value)
{
	if (!IsInfinitePack(entity) || !KF_AreRewardsEnabled())
	{
		return Plugin_Continue;
	}
	if (activator > 0 && activator <= MaxClients && IsClientInGame(activator))
	{
		float left = GetFinalePackCooldown(activator);
		if (left > 0.0)
		{
			float now = GetGameTime();
			if (now - g_fPackHintAt[activator] >= 2.0)
			{
				g_fPackHintAt[activator] = now;
				int secs = RoundToCeil(left);
				PrintHintText(activator, "Finale: you can take more ammo from this pack in %d:%02d", secs / 60, secs % 60);
			}
			return Plugin_Handled;
		}
	}
	SetEntProp(entity, Prop_Send, "m_iUsedBySurvivorsMask", 0);
	return Plugin_Continue;
}

// Start the finale cooldown when someone takes ammo from an infinite pack.
public void Event_UpgradePackUsed(Event event, const char[] name, bool dontBroadcast)
{
	if (!g_bFinale)
	{
		return;
	}
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client <= 0 || !IsClientInGame(client))
	{
		return;
	}
	int pack = event.GetInt("upgradeid");
	if (pack <= MaxClients || !IsValidEntity(pack))
	{
		pack = FindNearInfinitePack(client);	// no usable upgradeid
	}
	if (IsInfinitePack(pack))
	{
		g_fFinalePackUsed[client] = GetGameTime();
		DebugPrint(client, "finale infinite pack cooldown started (%.0f s)", FINALE_PACK_COOLDOWN);
	}
}

int FindNearInfinitePack(int client)
{
	float pos[3], other[3];
	GetClientAbsOrigin(client, pos);
	for (int ent = MaxClients + 1; ent < MAX_EDICTS; ent++)
	{
		if (IsInfinitePack(ent))
		{
			GetEntPropVector(ent, Prop_Send, "m_vecOrigin", other);
			if (GetVectorDistance(pos, other, true) <= PACK_NEAR_DIST_SQ)
			{
				return ent;
			}
		}
	}
	return -1;
}

// =====================================================================
// Bigger magazines (Gunslinger pistols/magnum, Demolitions grenade launcher)
// and Gunslinger faster firing
// =====================================================================

// Magazine kind of a weapon (PISTOL_* / MAG_GRENADE_LAUNCHER), or -1.
int GetMagKind(int weapon)
{
	char cls[32];
	if (weapon <= MaxClients || !IsValidEntity(weapon) || !GetEntityClassname(weapon, cls, sizeof(cls)))
	{
		return -1;
	}
	if (StrEqual(cls, "weapon_pistol_magnum"))
	{
		return PISTOL_MAGNUM;
	}
	if (StrEqual(cls, "weapon_pistol"))
	{
		return HasEntProp(weapon, Prop_Send, "m_isDualWielding") && GetEntProp(weapon, Prop_Send, "m_isDualWielding")
			? PISTOL_DUAL : PISTOL_SINGLE;
	}
	if (StrEqual(cls, "weapon_grenade_launcher"))
	{
		return MAG_GRENADE_LAUNCHER;
	}
	return -1;
}

bool IsPistolKind(int kind)
{
	return kind == PISTOL_SINGLE || kind == PISTOL_DUAL || kind == PISTOL_MAGNUM;
}

// The client's level (capped at 6) in the perk that enlarges this magazine kind, or 0.
int GetMagLevel(int client, int kind)
{
	KFPerk perk = kind == MAG_GRENADE_LAUNCHER ? Perk_Demolitions : Perk_Gunslinger;
	if (kind == -1 || !KF_AreRewardsEnabled() || IsFakeClient(client) || GetClientTeam(client) != TEAM_SURVIVOR
		|| !IsPlayerAlive(client) || !KF_IsClientLoaded(client) || KF_GetClientPerk(client) != perk)
	{
		return 0;
	}
	int level = KF_GetPerkLevel(client, perk);
	return level > GUNSLINGER_MAX_LEVEL ? GUNSLINGER_MAX_LEVEL : level;
}

int GetMagSize(int kind, int level)
{
	switch (kind)
	{
		case PISTOL_SINGLE:	return g_iBaseClip[kind] + GUNSLINGER_PISTOL_PER_LEVEL * level;
		case PISTOL_DUAL:	return g_iBaseClip[kind] + GUNSLINGER_PISTOL_PER_LEVEL * 2 * level;
		case PISTOL_MAGNUM:	return g_iBaseClip[kind] + GUNSLINGER_MAGNUM_PER_LEVEL * level;
		case MAG_GRENADE_LAUNCHER:
		{
			int size = g_iGrenadeLauncherClip[level < sizeof(g_iGrenadeLauncherClip) ? level : sizeof(g_iGrenadeLauncherClip) - 1];
			return size > g_iBaseClip[kind] ? size : g_iBaseClip[kind];
		}
	}
	return 0;
}

// Reserve ammo for the weapon's ammo type (pistols: unlimited, returns -1).
int GetReserve(int client, int weapon, int kind)
{
	if (IsPistolKind(kind))
	{
		return -1;
	}
	int type = GetEntProp(weapon, Prop_Send, "m_iPrimaryAmmoType");
	return type < 0 ? 0 : GetEntProp(client, Prop_Send, "m_iAmmo", _, type);
}

void SetReserve(int client, int weapon, int value)
{
	int type = GetEntProp(weapon, Prop_Send, "m_iPrimaryAmmoType");
	if (type >= 0)
	{
		SetEntProp(client, Prop_Send, "m_iAmmo", value, _, type);
	}
}

// Fill the clip up to the bigger magazine, taking rounds from reserve when it's limited.
void TopUpClip(int client, int weapon, int kind, int clip, int size)
{
	int reserve = GetReserve(client, weapon, kind);
	int add = size - clip;
	if (reserve >= 0 && add > reserve)
	{
		add = reserve;
	}
	if (add <= 0)
	{
		SetEntProp(weapon, Prop_Send, "m_iClip1", clip);
		return;
	}
	SetEntProp(weapon, Prop_Send, "m_iClip1", clip + add);
	if (reserve >= 0)
	{
		SetReserve(client, weapon, reserve - add);
	}
}

// A full weapon picked up gets the bigger magazine straight away.
void FillMagOnPickup(int client, int weapon)
{
	int kind = GetMagKind(weapon);
	int level = GetMagLevel(client, kind);
	if (level <= 0)
	{
		return;
	}
	int clip = GetEntProp(weapon, Prop_Send, "m_iClip1");
	int size = GetMagSize(kind, level);
	if (clip == g_iBaseClip[kind] && size > clip)
	{
		// The reserve may only be set up after the equip; do it next frame.
		DataPack pack = new DataPack();
		pack.WriteCell(GetClientUserId(client));
		pack.WriteCell(EntIndexToEntRef(weapon));
		RequestFrame(Frame_FillMagOnPickup, pack);
	}
}

public void Frame_FillMagOnPickup(DataPack pack)
{
	pack.Reset();
	int client = GetClientOfUserId(pack.ReadCell());
	int weapon = EntRefToEntIndex(pack.ReadCell());
	delete pack;
	if (client <= 0 || weapon == INVALID_ENT_REFERENCE || GetEntPropEnt(weapon, Prop_Send, "m_hOwnerEntity") != client)
	{
		return;
	}
	int kind = GetMagKind(weapon);
	int level = GetMagLevel(client, kind);
	int clip = GetEntProp(weapon, Prop_Send, "m_iClip1");
	if (level > 0 && clip == g_iBaseClip[kind])
	{
		TopUpClip(client, weapon, kind, clip, GetMagSize(kind, level));
	}
}

public void Event_WeaponFire(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client > 0)
	{
		g_bShotThisTick[client] = true;
	}
}

// Allow reloading a magazine that is full by the game's count but not by the
// perk's: lower the clip below the game's size so the reload starts, and
// remember the real count (given back if the reload doesn't start or is cancelled).
public Action OnPlayerRunCmd(int client, int &buttons, int &impulse, float vel[3], float angles[3], int &weapon)
{
	if (!(buttons & IN_RELOAD) || g_iSavedClip[client] != -1 || !IsClientInGame(client))
	{
		return Plugin_Continue;
	}
	int active = GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon");
	int kind = GetMagKind(active);
	int level = GetMagLevel(client, kind);
	if (level <= 0 || GetEntProp(active, Prop_Send, "m_bInReload") || GetReserve(client, active, kind) == 0)
	{
		return Plugin_Continue;
	}
	int clip = GetEntProp(active, Prop_Send, "m_iClip1");
	if (clip >= g_iBaseClip[kind] && clip < GetMagSize(kind, level))
	{
		g_iSavedClip[client] = clip;
		g_iLoweredClip[client] = g_iBaseClip[kind] - 1;
		g_iReloadWeaponRef[client] = EntIndexToEntRef(active);
		SetEntProp(active, Prop_Send, "m_iClip1", g_iLoweredClip[client]);
	}
	return Plugin_Continue;
}

public void OnClientPostThinkPost(int client)
{
	RestoreDownedPenalty();

	bool shot = g_bShotThisTick[client];
	g_bShotThisTick[client] = false;
	if (!IsClientInGame(client))
	{
		return;
	}

	int active = GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon");
	int tracked = EntRefToEntIndex(g_iReloadWeaponRef[client]);

	// A reload we were tracking has ended (or the weapon was switched/dropped).
	if (tracked != INVALID_ENT_REFERENCE && (tracked != active || !GetEntProp(tracked, Prop_Send, "m_bInReload")))
	{
		FinishMagReload(client, tracked, tracked == active);
	}
	else if (tracked == INVALID_ENT_REFERENCE && g_iReloadWeaponRef[client] != INVALID_ENT_REFERENCE)
	{
		g_iReloadWeaponRef[client] = INVALID_ENT_REFERENCE;	// weapon gone
		g_iSavedClip[client] = -1;
	}

	int kind = GetMagKind(active);
	if (kind == -1)
	{
		return;
	}

	// Track a reload the game started on its own (e.g. when empty).
	if (g_iReloadWeaponRef[client] == INVALID_ENT_REFERENCE && GetEntProp(active, Prop_Send, "m_bInReload"))
	{
		g_iReloadWeaponRef[client] = EntIndexToEntRef(active);
	}

	// Gunslinger fire rate: shorten the delay before the next pistol/magnum shot.
	if (shot && IsPistolKind(kind) && !GetEntProp(active, Prop_Send, "m_bInReload"))
	{
		int level = GetMagLevel(client, kind);
		if (level > 0)
		{
			float now = GetGameTime();
			float next = GetEntPropFloat(active, Prop_Send, "m_flNextPrimaryAttack");
			if (next > now)
			{
				float mult = 1.0 + GUNSLINGER_ROF_PER_LEVEL * level;
				SetEntPropFloat(active, Prop_Send, "m_flNextPrimaryAttack", now + (next - now) / mult);
			}
		}
	}
}

void FinishMagReload(int client, int weapon, bool stillActive)
{
	int saved = g_iSavedClip[client];
	g_iSavedClip[client] = -1;
	g_iReloadWeaponRef[client] = INVALID_ENT_REFERENCE;

	int kind = GetMagKind(weapon);
	if (kind == -1)
	{
		return;
	}
	int clip = GetEntProp(weapon, Prop_Send, "m_iClip1");
	int reserve = GetReserve(client, weapon, kind);
	// A finished reload fills to the game's size (or empties a limited reserve);
	// a cancelled one leaves the clip where it was.
	bool finished = stillActive && (clip >= g_iBaseClip[kind] || (reserve == 0 && clip > (saved != -1 ? g_iLoweredClip[client] : 0)));
	if (!finished)
	{
		if (saved != -1)
		{
			SetEntProp(weapon, Prop_Send, "m_iClip1", saved);	// give the real count back
		}
		return;
	}

	if (IsPistolKind(kind) && saved == -1)
	{
		g_iBaseClip[kind] = clip;	// unlimited reserve: the game filled to its own size
	}
	// Rounds actually in the magazine: what the game loaded on top of the real count.
	if (saved != -1)
	{
		clip = saved + (clip - g_iLoweredClip[client]);
	}
	int level = GetMagLevel(client, kind);
	if (level > 0)
	{
		int size = GetMagSize(kind, level);
		TopUpClip(client, weapon, kind, clip, size);
		DebugPrint(client, "magazine %d/%d", GetEntProp(weapon, Prop_Send, "m_iClip1"), size);
	}
	else if (saved != -1)
	{
		SetEntProp(weapon, Prop_Send, "m_iClip1", clip);
	}
}

// =====================================================================
// Berserker: bigger chainsaw fuel tank
// =====================================================================

void FillChainsawOnPickup(int client, int weapon)
{
	if (!IsChainsaw(weapon) || GetEntProp(weapon, Prop_Send, "m_iClip1") != CHAINSAW_BASE_FUEL)
	{
		return;
	}
	DataPack pack = new DataPack();
	pack.WriteCell(GetClientUserId(client));
	pack.WriteCell(EntIndexToEntRef(weapon));
	RequestFrame(Frame_FillChainsaw, pack);
}

public void Frame_FillChainsaw(DataPack pack)
{
	pack.Reset();
	int client = GetClientOfUserId(pack.ReadCell());
	int weapon = EntRefToEntIndex(pack.ReadCell());
	delete pack;
	if (client <= 0 || weapon == INVALID_ENT_REFERENCE || GetEntPropEnt(weapon, Prop_Send, "m_hOwnerEntity") != client
		|| GetEntProp(weapon, Prop_Send, "m_iClip1") != CHAINSAW_BASE_FUEL)
	{
		return;
	}
	if (!KF_AreRewardsEnabled() || IsFakeClient(client) || GetClientTeam(client) != TEAM_SURVIVOR
		|| !KF_IsClientLoaded(client) || KF_GetClientPerk(client) != Perk_Berserker)
	{
		return;
	}
	int level = KF_GetPerkLevel(client, Perk_Berserker);
	if (level > SPEED_MAX_LEVEL)
	{
		level = SPEED_MAX_LEVEL;
	}
	if (level <= 0)
	{
		return;
	}
	int fuel = RoundToFloor(float(CHAINSAW_BASE_FUEL) * (1.0 + CHAINSAW_FUEL_PER_LEVEL * float(level)));
	SetEntProp(weapon, Prop_Send, "m_iClip1", fuel);
	DebugPrint(client, "Berserker chainsaw fuel %d", fuel);
}

// =====================================================================
// Bonus descriptions for !perk (KF_ListPerkBonuses)
// =====================================================================

int CapLevel(int level, int max)
{
	return level < 0 ? 0 : (level > max ? max : level);
}

void AddBonusLine(ArrayList lines, const char[] fmt, any ...)
{
	char line[128];
	VFormat(line, sizeof(line), fmt, 3);
	lines.PushString(line);
}

void AddSpotLine(ArrayList lines, int level, const char[] what)
{
	float meters = g_fSpotMeters[CapLevel(level, sizeof(g_fSpotMeters) - 1)];
	AddBonusLine(lines, "See %s through walls within %.0f m", what, meters);
}

// Keep these in step with the bonuses themselves (same constants and tables).
public void KF_OnListPerkBonuses(int client, KFPerk perk, int level, ArrayList lines)
{
	int speedLevel = CapLevel(level, SPEED_MAX_LEVEL);
	switch (perk)
	{
		case Perk_Medic:
		{
			int healTo = g_iMedicHealTo[CapLevel(level, sizeof(g_iMedicHealTo) - 1)];
			if (healTo > 0)
			{
				AddBonusLine(lines, "Medkits heal to at least %d HP", healTo);
			}
			AddBonusLine(lines, "Pain pills: +%d temp health", g_iMedicPillsBonus[CapLevel(level, sizeof(g_iMedicPillsBonus) - 1)]);
			AddBonusLine(lines, "Adrenaline: +%.0f s", float(level + 1) * ADRENALINE_SECONDS_PER_LEVEL);
			AddBonusLine(lines, "Pills/adrenaline you pass keep your bonus");
			if (speedLevel > 0)
			{
				AddBonusLine(lines, "Movement speed +%.1f%%", MEDIC_SPEED_PER_LEVEL * 100.0 * float(speedLevel));
			}
			AddSpotLine(lines, level, "medical items");
		}
		case Perk_Support:
		{
			int doorLevel = CapLevel(level, DOOR_OVERHEAL_MAX_LEVEL);
			if (doorLevel > 0)
			{
				AddBonusLine(lines, "Shoot doors to repair them up to %.0f%%", 100.0 * (1.0 + DOOR_OVERHEAL_PER_LEVEL * float(doorLevel)));
			}
		}
		case Perk_Commando:
		{
			AddSpotLine(lines, level, "witches");
		}
		case Perk_Sharpshooter:
		{
			AddSpotLine(lines, level, "laser sight upgrades");
			if (level >= SHARPSHOOTER_LASER_LEVEL)
			{
				AddBonusLine(lines, "Laser sight on your primary weapon at spawn");
			}
		}
		case Perk_Berserker:
		{
			if (speedLevel > 0)
			{
				AddBonusLine(lines, "Movement speed +%.1f%% with melee or chainsaw out", WEAPON_SPEED_PER_LEVEL * 100.0 * float(speedLevel));
				AddBonusLine(lines, "New chainsaws have %d fuel (normally %d)",
					RoundToFloor(float(CHAINSAW_BASE_FUEL) * (1.0 + CHAINSAW_FUEL_PER_LEVEL * float(speedLevel))), CHAINSAW_BASE_FUEL);
			}
		}
		case Perk_Firebug, Perk_Demolitions:
		{
			bool fire = perk == Perk_Firebug;
			AddSpotLine(lines, level, fire ? "fire items" : "explosives");
			if (level >= SPAWN_AMMO_LEVEL)
			{
				AddBonusLine(lines, "Spawn with a clip of %s ammo", fire ? "incendiary" : "explosive");
			}
			if (!fire)
			{
				int clip = GetMagSize(MAG_GRENADE_LAUNCHER, CapLevel(level, GUNSLINGER_MAX_LEVEL));
				if (clip > g_iBaseClip[MAG_GRENADE_LAUNCHER])
				{
					AddBonusLine(lines, "Grenade launcher magazine: %d", clip);
				}
			}
			if (level >= INFINITE_AMMO_PACK_LEVEL)
			{
				AddBonusLine(lines, "%s packs you deploy never run out", fire ? "Incendiary" : "Explosive");
			}
		}
		case Perk_Gunslinger:
		{
			int magLevel = CapLevel(level, GUNSLINGER_MAX_LEVEL);
			if (magLevel > 0)
			{
				AddBonusLine(lines, "Magazine: pistol %d, dual %d, magnum %d",
					GetMagSize(PISTOL_SINGLE, magLevel), GetMagSize(PISTOL_DUAL, magLevel), GetMagSize(PISTOL_MAGNUM, magLevel));
				AddBonusLine(lines, "Pistol fire rate +%.1f%%", GUNSLINGER_ROF_PER_LEVEL * 100.0 * float(magLevel));
			}
			if (speedLevel > 0)
			{
				AddBonusLine(lines, "Movement speed +%.1f%% with a pistol out", WEAPON_SPEED_PER_LEVEL * 100.0 * float(speedLevel));
			}
			if (level > 0)
			{
				AddBonusLine(lines, "Crawl %.0f%% faster while incapped", CRAWL_BONUS_PER_LEVEL * 100.0 * float(level));
				AddBonusLine(lines, "Pistol accuracy penalty while incapped -%.0f%%", 100.0 * (1.0 - GetDownedPenaltyScale(level)));
			}
		}
	}
}
