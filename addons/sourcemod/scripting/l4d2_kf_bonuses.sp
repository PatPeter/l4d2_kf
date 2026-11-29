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
 * It applies when a Medic takes pills, and when someone takes pills a Medic
 * passed them: the bonus is stored on the pills entity at the Medic's level
 * when passed, and follows the pills if they are dropped and picked up again.
 * Whoever takes them gets the larger of their own Medic bonus and the pills'.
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

// Medkit heal floor by Medic level; index = level, 0 = no bonus.
// Levels above the table use its last entry.
int g_iMedicHealTo[] = { 0, 0, 0, 85, 90, 95, 100 };

// Pain pills bonus temp health by Medic level; levels above the table use its last entry.
int g_iMedicPillsBonus[] = { 5, 10, 15, 20, 25, 35, 50 };

ConVar g_cvDebug;
ConVar g_cvPillsDecay;

// Pills a Medic passed: bonus temp health stored on the entity.
int g_iPillsRef[2049] = { INVALID_ENT_REFERENCE, ... };
int g_iPillsBonus[2049];
// Bonus of the pills each client currently holds (the entity may already be
// gone when pills_used fires, so this is snapshotted on equip/pass).
int g_iHeldPillsBonus[MAXPLAYERS + 1];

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
	HookEvent("player_spawn", Event_PlayerSpawn);

	g_cvPillsDecay = FindConVar("pain_pills_decay_rate");

	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i))
		{
			OnClientPutInServer(i);
		}
	}
}

public void OnClientPutInServer(int client)
{
	g_iHeldPillsBonus[client] = 0;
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
// Medic: pain pills bonus
// =====================================================================

// Bonus temp health for pills taken by / passed by this client, 0 if not a Medic.
int GetMedicPillsBonus(int client)
{
	if (client == 0 || !IsClientInGame(client) || IsFakeClient(client) || !KF_IsClientLoaded(client)
		|| KF_GetClientPerk(client) != Perk_Medic)
	{
		return 0;
	}
	int level = KF_GetPerkLevel(client, Perk_Medic);
	return g_iMedicPillsBonus[level < sizeof(g_iMedicPillsBonus) ? level : sizeof(g_iMedicPillsBonus) - 1];
}

int GetTaggedPillsBonus(int entity)
{
	if (entity <= MaxClients || entity >= sizeof(g_iPillsRef) || g_iPillsRef[entity] != EntIndexToEntRef(entity))
	{
		return 0;
	}
	return g_iPillsBonus[entity];
}

bool IsPainPills(int entity)
{
	char cls[32];
	return entity > MaxClients && IsValidEntity(entity) && GetEntityClassname(entity, cls, sizeof(cls))
		&& StrEqual(cls, "weapon_pain_pills");
}

public void Event_PlayerSpawn(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client != 0)
	{
		g_iHeldPillsBonus[client] = 0;
	}
}

public void OnWeaponEquipPost(int client, int weapon)
{
	if (IsPainPills(weapon))
	{
		g_iHeldPillsBonus[client] = GetTaggedPillsBonus(weapon);
	}
}

public void Event_WeaponGiven(Event event, const char[] name, bool dontBroadcast)
{
	if (event.GetInt("weapon") != WEPID_PAIN_PILLS)
	{
		return;
	}

	int receiver = GetClientOfUserId(event.GetInt("userid"));
	int giver = GetClientOfUserId(event.GetInt("giver"));
	if (receiver == 0 || giver == 0 || receiver == giver)
	{
		return;
	}

	// Pills a non-Medic passes on keep the bonus a Medic gave them.
	int entity = event.GetInt("weaponentid");
	int bonus = GetMedicPillsBonus(giver);
	int tagged = GetTaggedPillsBonus(entity);
	if (tagged > bonus)
	{
		bonus = tagged;
	}

	if (entity > MaxClients && entity < sizeof(g_iPillsRef) && IsValidEntity(entity))
	{
		g_iPillsRef[entity] = EntIndexToEntRef(entity);
		g_iPillsBonus[entity] = bonus;
	}
	g_iHeldPillsBonus[receiver] = bonus;

	if (bonus > 0)
	{
		DebugPrint(giver, "passed pills to %N with +%d bonus (ent %d)", receiver, bonus, entity);
	}
}

public void Event_PillsUsed(Event event, const char[] name, bool dontBroadcast)
{
	int userid = event.GetInt("userid");
	int client = GetClientOfUserId(userid);
	if (client == 0)
	{
		return;
	}

	int bonus = GetMedicPillsBonus(client);
	if (g_iHeldPillsBonus[client] > bonus)
	{
		bonus = g_iHeldPillsBonus[client];
	}
	g_iHeldPillsBonus[client] = 0;

	if (bonus <= 0 || !KF_AreRewardsEnabled())
	{
		return;
	}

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
