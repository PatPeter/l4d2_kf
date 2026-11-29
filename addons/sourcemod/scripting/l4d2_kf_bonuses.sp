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
 * Support: a melee hit (weapon_melee) on a door from a Support survivor does no
 * damage and instead repairs the door by the damage the hit would have done, up
 * to the health it spawned with. Broken doors can't be repaired; unbreakable
 * doors (spawned with no health) are left alone. Other survivors damage doors
 * normally. The health restored is added to "support_door_repair", Support's
 * second requirement (KF1's welding points).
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

	g_cvPillsDecay = FindConVar("pain_pills_decay_rate");

	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i))
		{
			OnClientPutInServer(i);
		}
	}

	// Late load: hook doors that already exist.
	char cls[64];
	for (int ent = MaxClients + 1; ent < GetMaxEntities() && ent < MAX_EDICTS; ent++)
	{
		if (IsValidEntity(ent) && GetEntityClassname(ent, cls, sizeof(cls)) && IsDoorClass(cls))
		{
			HookDoor(ent);
		}
	}
}

public void OnClientPutInServer(int client)
{
	g_iHeldMedicLevel[client] = 0;
	SDKHook(client, SDKHook_WeaponEquipPost, OnWeaponEquipPost);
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
	}
}

public void OnWeaponEquipPost(int client, int weapon)
{
	if (IsMedicItem(weapon))
	{
		g_iHeldMedicLevel[client] = GetItemTag(weapon);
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
// Support: melee repairs doors
// =====================================================================

bool IsDoorClass(const char[] cls)
{
	return StrEqual(cls, "prop_door_rotating") || StrEqual(cls, "prop_door_rotating_checkpoint");
}

public void OnEntityCreated(int entity, const char[] classname)
{
	if (entity > MaxClients && entity < MAX_EDICTS && IsDoorClass(classname))
	{
		SDKHook(entity, SDKHook_SpawnPost, OnDoorSpawnPost);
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
	SDKHook(entity, SDKHook_OnTakeDamage, OnDoorTakeDamage);
}

bool IsMeleeWeapon(int entity)
{
	char cls[32];
	return entity > MaxClients && IsValidEntity(entity) && GetEntityClassname(entity, cls, sizeof(cls))
		&& StrEqual(cls, "weapon_melee");
}

public Action OnDoorTakeDamage(int door, int &attacker, int &inflictor, float &damage, int &damagetype,
	int &weapon, float damageForce[3], float damagePosition[3])
{
	if (attacker < 1 || attacker > MaxClients || !IsClientInGame(attacker) || IsFakeClient(attacker)
		|| GetClientTeam(attacker) != TEAM_SURVIVOR || !KF_AreRewardsEnabled()
		|| !KF_IsClientLoaded(attacker) || KF_GetClientPerk(attacker) != Perk_Support)
	{
		return Plugin_Continue;
	}

	// The melee weapon may come through as the weapon or as the inflictor.
	if (!IsMeleeWeapon(weapon) && !IsMeleeWeapon(inflictor))
	{
		return Plugin_Continue;
	}

	int maxHealth = g_iDoorRef[door] == EntIndexToEntRef(door) ? g_iDoorMaxHealth[door] : 0;
	if (maxHealth <= 0)
	{
		return Plugin_Continue;	// unbreakable door: nothing to repair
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
		// Support's second requirement (KF1 welding points): health actually restored.
		KF_AddStat(attacker, "support_door_repair", repaired - health);
		DebugPrint(attacker, "support repaired door %d: %d -> %d / %d hp (support_door_repair %d)",
			door, health, repaired, maxHealth, KF_GetStat(attacker, "support_door_repair"));
	}

	return Plugin_Handled;
}
