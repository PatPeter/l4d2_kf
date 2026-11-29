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
 */
#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <l4d2_kf_perks>

#define PLUGIN_VERSION	"1.0"

#define TEAM_SURVIVOR	2

// Medkit heal floor by Medic level; index = level, 0 = no bonus.
// Levels above the table use its last entry.
int g_iMedicHealTo[] = { 0, 0, 0, 85, 90, 95, 100 };

ConVar g_cvDebug;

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
