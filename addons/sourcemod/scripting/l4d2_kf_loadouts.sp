/**
 * l4d2_kf_loadouts - Killing Floor style spawn loadouts for l4d2_kf_perks.
 *
 * A survivor whose selected perk is high enough level spawns with extra gear,
 * like KF1's level 5/6 starting weapons. It only reads levels through the
 * l4d2_kf_perks natives and forwards.
 *
 * Rules:
 * - The loadout is given once per life: on player_spawn, or when the player's
 *   progress finishes loading if that happens after they spawned.
 * - It only fills empty slots, so weapons a survivor brought through a map
 *   transition are never replaced. The exceptions are the Berserker machete and
 *   the Gunslinger dual pistols, which replace a single default pistol.
 * - Changing perk before leaving the start area swaps the loadout: items this
 *   plugin gave (and still held) are removed and the new perk's are given.
 *   A change after that takes effect on the next spawn.
 */
#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <l4d2_kf_perks>

#define PLUGIN_VERSION	"1.0"

#define TEAM_SURVIVOR	2
#define SLOT_COUNT		5	// 0 primary, 1 secondary, 2 throwable, 3 medkit slot, 4 pills slot
#define SPAWN_DELAY		1.0

#define LF_REPLACE_PISTOL	(1 << 0)	// replace a single default pistol in the slot
#define LF_INCENDIARY		(1 << 1)	// load the weapon with incendiary ammo
#define LF_GIVE_TWICE		(1 << 2)	// give the item twice (two pistols = dual pistols)
#define LF_EXPLOSIVE		(1 << 3)	// load the weapon with explosive ammo

#define UPGRADE_INCENDIARY	(1 << 0)
#define UPGRADE_EXPLOSIVE	(1 << 1)

enum struct LoadoutEntry
{
	KFPerk perk;
	int minLevel;
	int slot;
	char item[32];	// argument to the "give" command
	int flags;
}

// When several entries for the same perk and slot qualify, the one with the
// highest minLevel wins (so level 6 items can be added later).
LoadoutEntry g_Loadout[] =
{
	{ Perk_Medic,     5, 4, "pain_pills",     0 },
	{ Perk_Support,   5, 0, "shotgun_chrome", 0 },
	{ Perk_Commando,  5, 0, "smg_silenced",   0 },
	{ Perk_Berserker, 5, 1, "machete",        LF_REPLACE_PISTOL },
	{ Perk_Firebug,   5, 0, "smg",            LF_INCENDIARY },
	{ Perk_Demolitions,5, 0, "pumpshotgun",   LF_EXPLOSIVE },
	{ Perk_Sharpshooter,5, 0, "sniper_scout", 0 },
	{ Perk_Gunslinger,5, 1, "pistol",         LF_REPLACE_PISTOL | LF_GIVE_TWICE },
};

ConVar g_cvEnabled;
ConVar g_cvDebug;

bool g_bGranted[MAXPLAYERS + 1];					// loadout handled for this life
int g_iGrantedRef[MAXPLAYERS + 1][SLOT_COUNT];	// entity refs of items we gave
bool g_bRemovedPistol[MAXPLAYERS + 1];			// we took a pistol to give a melee
bool g_bLeftStartArea;

public Plugin myinfo =
{
	name = "[L4D2] Killing Floor Perk Loadouts",
	author = "",
	description = "Spawn loadouts for high level Killing Floor perks",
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
	CreateConVar("kf_loadouts_version", PLUGIN_VERSION, "Killing Floor Perk Loadouts version", FCVAR_NOTIFY | FCVAR_DONTRECORD);
	g_cvEnabled = CreateConVar("kf_loadouts_enabled", "1", "Give perk spawn loadouts (also needs kf_rewards_enabled 1).", _, true, 0.0, true, 1.0);

	HookEvent("player_spawn", Event_PlayerSpawn);
	HookEvent("round_start", Event_RoundStart, EventHookMode_PostNoCopy);
	HookEvent("player_left_start_area", Event_LeftStartArea, EventHookMode_PostNoCopy);

	for (int i = 1; i <= MaxClients; i++)
	{
		ResetClient(i);
	}
}

public void OnAllPluginsLoaded()
{
	g_cvDebug = FindConVar("kf_debug");
}

public void OnMapStart()
{
	g_bLeftStartArea = false;
}

public void OnClientDisconnect(int client)
{
	ResetClient(client);
}

void ResetClient(int client)
{
	g_bGranted[client] = false;
	g_bRemovedPistol[client] = false;
	for (int s = 0; s < SLOT_COUNT; s++)
	{
		g_iGrantedRef[client][s] = INVALID_ENT_REFERENCE;
	}
}

void DebugPrint(int client, const char[] fmt, any ...)
{
	if (g_cvDebug == null || !g_cvDebug.BoolValue)
	{
		return;
	}
	char buffer[192];
	VFormat(buffer, sizeof(buffer), fmt, 3);
	PrintToConsole(client, "[KF loadout] %s", buffer);
}

bool IsLoadoutClient(int client)
{
	return client > 0 && client <= MaxClients && IsClientInGame(client) && !IsFakeClient(client)
		&& GetClientTeam(client) == TEAM_SURVIVOR && IsPlayerAlive(client);
}

// =====================================================================
// Events
// =====================================================================

public void Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
	g_bLeftStartArea = false;
}

public void Event_LeftStartArea(Event event, const char[] name, bool dontBroadcast)
{
	g_bLeftStartArea = true;
}

public void Event_PlayerSpawn(Event event, const char[] name, bool dontBroadcast)
{
	int userid = event.GetInt("userid");
	int client = GetClientOfUserId(userid);
	if (client == 0)
	{
		return;
	}

	// New life: refs from the previous life are gone or no longer ours to take.
	ResetClient(client);

	// Delay so transition inventory and the spawn itself have settled.
	CreateTimer(SPAWN_DELAY, Timer_Spawned, userid, TIMER_FLAG_NO_MAPCHANGE);
}

public Action Timer_Spawned(Handle timer, int userid)
{
	int client = GetClientOfUserId(userid);
	if (client != 0)
	{
		GrantLoadout(client);
	}
	return Plugin_Stop;
}

public void KF_OnPerkSelected(int client, KFPerk perk)
{
	if (!IsLoadoutClient(client))
	{
		return;
	}

	if (!g_bGranted[client])
	{
		// Progress loaded after the spawn timer ran.
		GrantLoadout(client);
		return;
	}

	if (g_bLeftStartArea)
	{
		return;	// the new perk's loadout comes with the next spawn
	}

	RevokeLoadout(client);
	GrantLoadout(client);
}

// =====================================================================
// Loadout
// =====================================================================

void GrantLoadout(int client)
{
	if (!g_cvEnabled.BoolValue || !KF_AreRewardsEnabled() || g_bGranted[client] || !IsLoadoutClient(client) || !KF_IsClientLoaded(client))
	{
		return;
	}

	KFPerk perk = KF_GetClientPerk(client);
	if (perk == Perk_None)
	{
		return;
	}

	g_bGranted[client] = true;
	int level = KF_GetPerkLevel(client, perk);

	for (int slot = 0; slot < SLOT_COUNT; slot++)
	{
		int best = -1;
		for (int i = 0; i < sizeof(g_Loadout); i++)
		{
			if (g_Loadout[i].perk == perk && g_Loadout[i].slot == slot && level >= g_Loadout[i].minLevel
				&& (best == -1 || g_Loadout[i].minLevel > g_Loadout[best].minLevel))
			{
				best = i;
			}
		}

		if (best != -1)
		{
			GiveEntry(client, best);
		}
	}
}

void GiveEntry(int client, int index)
{
	int slot = g_Loadout[index].slot;
	int current = GetPlayerWeaponSlot(client, slot);

	if (current != -1)
	{
		if (!(g_Loadout[index].flags & LF_REPLACE_PISTOL) || !IsSinglePistol(current))
		{
			DebugPrint(client, "slot %d occupied, skipping %s", slot, g_Loadout[index].item);
			return;
		}

		RemovePlayerItem(client, current);
		RemoveEntity(current);
		g_bRemovedPistol[client] = true;
	}

	CheatCommand(client, "give", g_Loadout[index].item);
	if (g_Loadout[index].flags & LF_GIVE_TWICE)
	{
		CheatCommand(client, "give", g_Loadout[index].item);
	}

	int weapon = GetPlayerWeaponSlot(client, slot);
	if (weapon == -1)
	{
		// e.g. the map's mission file doesn't allow this melee weapon.
		LogMessage("Could not give \"%s\" to %L", g_Loadout[index].item, client);
		if (g_bRemovedPistol[client])
		{
			CheatCommand(client, "give", "pistol");
			g_bRemovedPistol[client] = false;
		}
		return;
	}

	g_iGrantedRef[client][slot] = EntIndexToEntRef(weapon);

	int upgrade = (g_Loadout[index].flags & LF_INCENDIARY) ? UPGRADE_INCENDIARY
		: (g_Loadout[index].flags & LF_EXPLOSIVE) ? UPGRADE_EXPLOSIVE : 0;
	if (upgrade != 0)
	{
		// Like picking up an ammo upgrade: one full magazine of special rounds.
		int clip = GetEntProp(weapon, Prop_Send, "m_iClip1");
		SetEntProp(weapon, Prop_Send, "m_upgradeBitVec", GetEntProp(weapon, Prop_Send, "m_upgradeBitVec") | upgrade);
		SetEntProp(weapon, Prop_Send, "m_nUpgradedPrimaryAmmoLoaded", clip > 0 ? clip : 1);
	}

	DebugPrint(client, "gave %s (slot %d)%s", g_Loadout[index].item, slot,
		upgrade == UPGRADE_INCENDIARY ? " with incendiary ammo" : upgrade == UPGRADE_EXPLOSIVE ? " with explosive ammo" : "");
}

// Removes the items this plugin gave that the player still holds.
void RevokeLoadout(int client)
{
	for (int slot = 0; slot < SLOT_COUNT; slot++)
	{
		int weapon = EntRefToEntIndex(g_iGrantedRef[client][slot]);
		g_iGrantedRef[client][slot] = INVALID_ENT_REFERENCE;

		if (weapon != INVALID_ENT_REFERENCE && GetPlayerWeaponSlot(client, slot) == weapon)
		{
			RemovePlayerItem(client, weapon);
			RemoveEntity(weapon);
		}
	}

	if (g_bRemovedPistol[client] && GetPlayerWeaponSlot(client, 1) == -1)
	{
		CheatCommand(client, "give", "pistol");
	}
	g_bRemovedPistol[client] = false;
	g_bGranted[client] = false;
}

bool IsSinglePistol(int weapon)
{
	char cls[32];
	GetEntityClassname(weapon, cls, sizeof(cls));
	if (!StrEqual(cls, "weapon_pistol"))
	{
		return false;
	}
	return !HasEntProp(weapon, Prop_Send, "m_isDualWielding") || !GetEntProp(weapon, Prop_Send, "m_isDualWielding");
}

void CheatCommand(int client, const char[] command, const char[] arg)
{
	int flags = GetCommandFlags(command);
	SetCommandFlags(command, flags & ~FCVAR_CHEAT);
	FakeClientCommand(client, "%s %s", command, arg);
	SetCommandFlags(command, flags);
}
