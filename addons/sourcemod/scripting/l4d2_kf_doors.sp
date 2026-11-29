/**
 * l4d2_kf_doors - Survivor melee weapons repair doors instead of damaging them.
 *
 * A melee hit (weapon_melee) from a survivor on a door does no damage. Instead
 * the door regains health equal to the damage the hit would have done, up to
 * the health it spawned with. Doors that are already broken can't be repaired,
 * and unbreakable doors (spawned with no health) are left alone.
 *
 * Independent of perks and of kf_rewards_enabled; toggle with kf_melee_repairs_doors.
 */
#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>

#define PLUGIN_VERSION	"1.0"

#define TEAM_SURVIVOR	2
#define MAX_EDICTS		2049

ConVar g_cvEnabled;
ConVar g_cvDebug;

// Health each door spawned with, used as its repair cap.
int g_iDoorRef[MAX_EDICTS] = { INVALID_ENT_REFERENCE, ... };
int g_iDoorMaxHealth[MAX_EDICTS];

public Plugin myinfo =
{
	name = "[L4D2] Melee Door Repair",
	author = "",
	description = "Survivor melee weapons repair doors instead of damaging them",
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
	CreateConVar("kf_doors_version", PLUGIN_VERSION, "Melee Door Repair version", FCVAR_NOTIFY | FCVAR_DONTRECORD);
	g_cvEnabled = CreateConVar("kf_melee_repairs_doors", "1", "1 = survivor melee hits repair doors instead of damaging them.", _, true, 0.0, true, 1.0);

	// Late load: hook doors that already exist. Their current health is the best
	// guess at their max if m_iMaxHealth isn't set.
	char cls[64];
	for (int ent = MaxClients + 1; ent < GetMaxEntities() && ent < MAX_EDICTS; ent++)
	{
		if (IsValidEntity(ent) && GetEntityClassname(ent, cls, sizeof(cls)) && IsDoorClass(cls))
		{
			HookDoor(ent);
		}
	}
}

public void OnAllPluginsLoaded()
{
	g_cvDebug = FindConVar("kf_debug");
}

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
	if (!g_cvEnabled.BoolValue || attacker < 1 || attacker > MaxClients || !IsClientInGame(attacker)
		|| GetClientTeam(attacker) != TEAM_SURVIVOR)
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
		return Plugin_Handled;	// unbreakable door: nothing to repair, and no damage either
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
		if (g_cvDebug != null && g_cvDebug.BoolValue && !IsFakeClient(attacker))
		{
			PrintToConsole(attacker, "[KF doors] repaired door %d: %d -> %d / %d hp", door, health, repaired, maxHealth);
		}
	}

	return Plugin_Handled;
}
