/**
 * l4d2_kf_loadouts - the !perk and !perks commands for l4d2_kf_perks.
 *
 * !perk shows the player's current perk (survivors: the selected perk;
 * infected: their class), its level, what is needed for the next level, and
 * every bonus that level gives (collected from the reward plugins with
 * KF_ListPerkBonuses). It doesn't change perks. From there a survivor whose
 * perk is level 5 or higher can choose a "default weapon": one weapon or item
 * they level that perk with, which they are given every time they spawn.
 *
 * !perks lists all perks with their levels and progress, and is the only way
 * to change perk (infected get a read-only list).
 *
 * It only reads and changes perks through the l4d2_kf_perks natives and forwards.
 *
 * Default weapon rules:
 * - Each survivor perk has its own choice, saved with clientprefs.
 * - The choices are the items that perk levels with (see g_Items): tier 1 items
 *   at level 5, everything at level 6. Survivalist can pick any perk's guns and
 *   melee weapons (tier 1 at level 5, tier 2 at level 6), except the grenade
 *   launcher, chainsaw, molotov and pipe bomb.
 * - Given once per life: on player_spawn, or when progress/cookies finish loading
 *   if that happens later.
 * - It only fills an empty slot, or replaces a single default pistol for a
 *   secondary-slot item, so weapons carried through a map transition are kept.
 * - Changing perk or default weapon before leaving the start area swaps it right
 *   away (the item this plugin gave, if still held, is taken back). After that,
 *   the change takes effect on the next spawn.
 */
#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <clientprefs>
#include <l4d2_kf_perks>

#define PLUGIN_VERSION		"2.1"

#define TEAM_SURVIVOR		2
#define TEAM_INFECTED		3
#define SURVIVOR_PERKS		9	// Perk_Medic..Perk_Gunslinger
#define FIRST_INFECTED_PERK	9
#define MIN_LEVEL			5	// level needed to choose a default weapon
#define SPAWN_DELAY			1.0
#define CHAT_TAG			"\x04[KF]\x01"

#define SLOT_PRIMARY		0
#define SLOT_SECONDARY		1
#define SLOT_THROWABLE		2
#define SLOT_MEDKIT			3
#define SLOT_PILLS			4

#define IF_MELEE			(1 << 0)	// melee script name: can fail if the map doesn't allow it
#define IF_GIVE_TWICE		(1 << 1)	// two pistols = dual pistols
#define IF_NO_SURVIVALIST	(1 << 2)	// not offered to Survivalist

enum struct Item
{
	KFPerk perk;
	int level;			// 5 = tier 1, 6 = tier 2
	int slot;
	char id[24];		// saved in the cookie
	char give[24];		// argument to "give"
	char name[24];
	int flags;
}

// The items each perk levels with (l4d2_kf_perks BuildWeaponMaps / ClassifyDamage).
// Tier 1 items (level 5) are the game's tier 1 weapons and lighter items; tier 2
// (level 6) are tier 2 weapons, the M60/grenade launcher/chainsaw/magnum, and
// medkit-slot items.
Item g_Items[] =
{
	// Medic: heals, defibs, and pills/adrenaline/medkits/defibs given to teammates
	{ Perk_Medic, 6, SLOT_MEDKIT, "first_aid_kit", "first_aid_kit", "First Aid Kit", 0 },
	{ Perk_Medic, 6, SLOT_MEDKIT, "defibrillator", "defibrillator", "Defibrillator", 0 },
	{ Perk_Medic, 5, SLOT_PILLS, "pain_pills", "pain_pills", "Pain Pills", 0 },
	{ Perk_Medic, 5, SLOT_PILLS, "adrenaline", "adrenaline", "Adrenaline", 0 },

	// Support: shotgun damage
	{ Perk_Support, 5, SLOT_PRIMARY, "pumpshotgun", "pumpshotgun", "Pump Shotgun", 0 },
	{ Perk_Support, 5, SLOT_PRIMARY, "shotgun_chrome", "shotgun_chrome", "Chrome Shotgun", 0 },
	{ Perk_Support, 6, SLOT_PRIMARY, "autoshotgun", "autoshotgun", "Tactical Shotgun", 0 },
	{ Perk_Support, 6, SLOT_PRIMARY, "shotgun_spas", "shotgun_spas", "SPAS Shotgun", 0 },

	// Commando: SMG and rifle damage
	{ Perk_Commando, 5, SLOT_PRIMARY, "smg", "smg", "SMG", 0 },
	{ Perk_Commando, 5, SLOT_PRIMARY, "smg_silenced", "smg_silenced", "Silenced SMG", 0 },
	{ Perk_Commando, 5, SLOT_PRIMARY, "smg_mp5", "smg_mp5", "MP5", 0 },
	{ Perk_Commando, 6, SLOT_PRIMARY, "rifle", "rifle", "M16", 0 },
	{ Perk_Commando, 6, SLOT_PRIMARY, "rifle_ak47", "rifle_ak47", "AK-47", 0 },
	{ Perk_Commando, 6, SLOT_PRIMARY, "rifle_desert", "rifle_desert", "Combat Rifle", 0 },
	{ Perk_Commando, 6, SLOT_PRIMARY, "rifle_sg552", "rifle_sg552", "SG552", 0 },
	{ Perk_Commando, 6, SLOT_PRIMARY, "rifle_m60", "rifle_m60", "M60", 0 },

	// Sharpshooter: the snipers (the guns mapped to Sharpshooter)
	{ Perk_Sharpshooter, 5, SLOT_PRIMARY, "hunting_rifle", "hunting_rifle", "Hunting Rifle", 0 },
	{ Perk_Sharpshooter, 6, SLOT_PRIMARY, "sniper_military", "sniper_military", "Military Sniper", 0 },
	{ Perk_Sharpshooter, 5, SLOT_PRIMARY, "sniper_scout", "sniper_scout", "Scout", 0 },
	{ Perk_Sharpshooter, 6, SLOT_PRIMARY, "sniper_awp", "sniper_awp", "AWP", 0 },

	// Berserker: melee and chainsaw damage
	{ Perk_Berserker, 5, SLOT_SECONDARY, "baseball_bat", "baseball_bat", "Baseball Bat", IF_MELEE },
	{ Perk_Berserker, 5, SLOT_SECONDARY, "cricket_bat", "cricket_bat", "Cricket Bat", IF_MELEE },
	{ Perk_Berserker, 5, SLOT_SECONDARY, "crowbar", "crowbar", "Crowbar", IF_MELEE },
	{ Perk_Berserker, 5, SLOT_SECONDARY, "electric_guitar", "electric_guitar", "Electric Guitar", IF_MELEE },
	{ Perk_Berserker, 6, SLOT_SECONDARY, "fireaxe", "fireaxe", "Fire Axe", IF_MELEE },
	{ Perk_Berserker, 5, SLOT_SECONDARY, "frying_pan", "frying_pan", "Frying Pan", IF_MELEE },
	{ Perk_Berserker, 5, SLOT_SECONDARY, "golfclub", "golfclub", "Golf Club", IF_MELEE },
	{ Perk_Berserker, 6, SLOT_SECONDARY, "katana", "katana", "Katana", IF_MELEE },
	{ Perk_Berserker, 6, SLOT_SECONDARY, "knife", "knife", "Knife", IF_MELEE },
	{ Perk_Berserker, 6, SLOT_SECONDARY, "machete", "machete", "Machete", IF_MELEE },
	{ Perk_Berserker, 5, SLOT_SECONDARY, "tonfa", "tonfa", "Nightstick", IF_MELEE },
	{ Perk_Berserker, 6, SLOT_SECONDARY, "pitchfork", "pitchfork", "Pitchfork", IF_MELEE },
	{ Perk_Berserker, 5, SLOT_SECONDARY, "shovel", "shovel", "Shovel", IF_MELEE },
	{ Perk_Berserker, 6, SLOT_SECONDARY, "chainsaw", "chainsaw", "Chainsaw", IF_NO_SURVIVALIST },

	// Firebug: fire damage
	{ Perk_Firebug, 5, SLOT_THROWABLE, "molotov", "molotov", "Molotov", IF_NO_SURVIVALIST },
	{ Perk_Firebug, 6, SLOT_MEDKIT, "upgradepack_incendiary", "upgradepack_incendiary", "Incendiary Ammo Pack", 0 },

	// Demolitions: explosive damage
	{ Perk_Demolitions, 6, SLOT_PRIMARY, "grenade_launcher", "grenade_launcher", "Grenade Launcher", IF_NO_SURVIVALIST },
	{ Perk_Demolitions, 5, SLOT_THROWABLE, "pipe_bomb", "pipe_bomb", "Pipe Bomb", IF_NO_SURVIVALIST },
	{ Perk_Demolitions, 6, SLOT_MEDKIT, "upgradepack_explosive", "upgradepack_explosive", "Explosive Ammo Pack", 0 },

	// Gunslinger: pistol damage
	{ Perk_Gunslinger, 5, SLOT_SECONDARY, "dual_pistols", "pistol", "Dual Pistols", IF_GIVE_TWICE },
	{ Perk_Gunslinger, 6, SLOT_SECONDARY, "pistol_magnum", "pistol_magnum", "Magnum", 0 },
};

static const char g_sPerkKeys[SURVIVOR_PERKS][] =
{
	"medic", "support", "commando", "sharpshooter", "berserker", "firebug", "demolitions",
	"survivalist", "gunslinger"
};

ConVar g_cvEnabled;
ConVar g_cvDebug;
Cookie g_hCookie[SURVIVOR_PERKS];

int g_iChoice[MAXPLAYERS + 1][SURVIVOR_PERKS];	// g_Items index, -1 = none
bool g_bGranted[MAXPLAYERS + 1];				// handled for this life
int g_iGivenRef[MAXPLAYERS + 1];				// entity ref of the item we gave
int g_iGivenSlot[MAXPLAYERS + 1];
bool g_bRemovedPistol[MAXPLAYERS + 1];			// we took a single pistol to make room
bool g_bLeftStartArea;

public Plugin myinfo =
{
	name = "[L4D2] Killing Floor Perk Menu & Default Weapons",
	author = "",
	description = "!perk: current perk, progress and bonuses; !perks: change perk; default spawn weapons from level 5",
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
	CreateConVar("kf_loadouts_version", PLUGIN_VERSION, "Killing Floor perk menu & default weapons version", FCVAR_NOTIFY | FCVAR_DONTRECORD);
	g_cvEnabled = CreateConVar("kf_loadouts_enabled", "1", "Give level 5+ survivors their chosen default weapon on spawn (also needs kf_rewards_enabled 1).", _, true, 0.0, true, 1.0);

	char name[48];
	for (int p = 0; p < SURVIVOR_PERKS; p++)
	{
		FormatEx(name, sizeof(name), "kf_default_weapon_%s", g_sPerkKeys[p]);
		g_hCookie[p] = new Cookie(name, "Killing Floor default spawn weapon for this perk", CookieAccess_Private);
	}

	RegConsoleCmd("sm_perk", Cmd_Perk, "Show your current perk, progress to the next level and its bonuses.");
	RegConsoleCmd("sm_perks", Cmd_Perks, "Change perk.");

	HookEvent("player_spawn", Event_PlayerSpawn);
	HookEvent("round_start", Event_RoundStart, EventHookMode_PostNoCopy);
	HookEvent("player_left_start_area", Event_LeftStartArea, EventHookMode_PostNoCopy);

	for (int i = 1; i <= MaxClients; i++)
	{
		ResetClient(i);
		ResetChoices(i);
		if (IsClientInGame(i) && AreClientCookiesCached(i))
		{
			OnClientCookiesCached(i);
		}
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
	ResetChoices(client);
}

void ResetClient(int client)
{
	g_bGranted[client] = false;
	g_bRemovedPistol[client] = false;
	g_iGivenRef[client] = INVALID_ENT_REFERENCE;
	g_iGivenSlot[client] = -1;
}

void ResetChoices(int client)
{
	for (int p = 0; p < SURVIVOR_PERKS; p++)
	{
		g_iChoice[client][p] = -1;
	}
}

public void OnClientCookiesCached(int client)
{
	if (IsFakeClient(client))
	{
		return;
	}

	char id[24];
	for (int p = 0; p < SURVIVOR_PERKS; p++)
	{
		g_hCookie[p].Get(client, id, sizeof(id));
		int item = FindItem(id);
		g_iChoice[client][p] = (item != -1 && IsItemForPerk(item, p)) ? item : -1;
	}

	// The spawn timer may have run before the cookies arrived.
	if (IsSpawnedSurvivor(client))
	{
		GrantDefault(client);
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

bool IsSpawnedSurvivor(int client)
{
	return client > 0 && client <= MaxClients && IsClientInGame(client) && !IsFakeClient(client)
		&& GetClientTeam(client) == TEAM_SURVIVOR && IsPlayerAlive(client);
}

int FindItem(const char[] id)
{
	if (id[0] == '\0')
	{
		return -1;
	}
	for (int i = 0; i < sizeof(g_Items); i++)
	{
		if (StrEqual(g_Items[i].id, id))
		{
			return i;
		}
	}
	return -1;
}

// Survivalist (jack of all trades) gets every gun and melee weapon of every perk,
// at that item's own tier, except those flagged IF_NO_SURVIVALIST (grenade
// launcher, chainsaw, molotov, pipe bomb). No medical items, throwables or ammo packs.
bool IsItemForPerk(int item, int perk)
{
	if (view_as<KFPerk>(perk) == Perk_Survivalist)
	{
		return (g_Items[item].slot == SLOT_PRIMARY || g_Items[item].slot == SLOT_SECONDARY)
			&& !(g_Items[item].flags & IF_NO_SURVIVALIST);
	}
	return g_Items[item].perk == view_as<KFPerk>(perk);
}

bool PerkHasItems(int perk)
{
	for (int i = 0; i < sizeof(g_Items); i++)
	{
		if (IsItemForPerk(i, perk))
		{
			return true;
		}
	}
	return false;
}

// The perk whose default weapon applies right now, or -1.
int GetActivePerk(int client)
{
	if (!KF_IsClientLoaded(client))
	{
		return -1;
	}
	int perk = view_as<int>(KF_GetClientPerk(client));
	return (perk >= 0 && perk < SURVIVOR_PERKS) ? perk : -1;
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

	// New life: the previous life's item is no longer ours to take back.
	ResetClient(client);

	// Delay so transition inventory and the spawn itself have settled.
	CreateTimer(SPAWN_DELAY, Timer_Spawned, userid, TIMER_FLAG_NO_MAPCHANGE);
}

public Action Timer_Spawned(Handle timer, int userid)
{
	int client = GetClientOfUserId(userid);
	if (client != 0)
	{
		GrantDefault(client);
	}
	return Plugin_Stop;
}

public void KF_OnPerkSelected(int client, KFPerk perk)
{
	if (IsSpawnedSurvivor(client))
	{
		Reapply(client);
	}
}

// After a perk or default weapon change: swap it now in the start area,
// otherwise on the next spawn.
void Reapply(int client)
{
	if (!g_bGranted[client])
	{
		GrantDefault(client);
		return;
	}
	if (g_bLeftStartArea)
	{
		return;
	}
	RevokeDefault(client);
	GrantDefault(client);
}

// =====================================================================
// Default weapon
// =====================================================================

void GrantDefault(int client)
{
	if (!g_cvEnabled.BoolValue || !KF_AreRewardsEnabled() || g_bGranted[client]
		|| !IsSpawnedSurvivor(client) || !AreClientCookiesCached(client))
	{
		return;
	}

	int perk = GetActivePerk(client);
	if (perk == -1)
	{
		return;	// progress not loaded yet; KF_OnPerkSelected retries
	}

	g_bGranted[client] = true;

	int item = g_iChoice[client][perk];
	if (item == -1 || KF_GetPerkLevel(client, view_as<KFPerk>(perk)) < g_Items[item].level)
	{
		return;
	}

	GiveItem(client, item);
}

void GiveItem(int client, int item)
{
	int slot = g_Items[item].slot;
	int current = GetPlayerWeaponSlot(client, slot);

	if (current != -1)
	{
		if (slot != SLOT_SECONDARY || !IsSinglePistol(current))
		{
			DebugPrint(client, "slot %d occupied, not giving %s", slot, g_Items[item].name);
			return;
		}

		RemovePlayerItem(client, current);
		RemoveEntity(current);
		g_bRemovedPistol[client] = true;
	}

	CheatCommand(client, "give", g_Items[item].give);
	if (g_Items[item].flags & IF_GIVE_TWICE)
	{
		CheatCommand(client, "give", g_Items[item].give);
	}

	int weapon = GetPlayerWeaponSlot(client, slot);
	if (weapon == -1)
	{
		// e.g. the map's mission file doesn't allow this melee weapon.
		LogMessage("Could not give \"%s\" to %L", g_Items[item].give, client);
		PrintToChat(client, "%s Your default weapon (\x05%s\x01) isn't available on this map.", CHAT_TAG, g_Items[item].name);
		RestorePistol(client);
		return;
	}

	g_iGivenRef[client] = EntIndexToEntRef(weapon);
	g_iGivenSlot[client] = slot;
	DebugPrint(client, "gave default weapon %s (slot %d)", g_Items[item].name, slot);
}

// Takes back the item this plugin gave, if the player still holds it.
void RevokeDefault(int client)
{
	int weapon = EntRefToEntIndex(g_iGivenRef[client]);
	int slot = g_iGivenSlot[client];
	if (weapon != INVALID_ENT_REFERENCE && slot != -1 && GetPlayerWeaponSlot(client, slot) == weapon)
	{
		RemovePlayerItem(client, weapon);
		RemoveEntity(weapon);
	}

	RestorePistol(client);
	ResetClient(client);
}

void RestorePistol(int client)
{
	if (g_bRemovedPistol[client] && GetPlayerWeaponSlot(client, SLOT_SECONDARY) == -1)
	{
		CheatCommand(client, "give", "pistol");
	}
	g_bRemovedPistol[client] = false;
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

// =====================================================================
// !perk menus
// =====================================================================

public Action Cmd_Perk(int client, int args)
{
	if (CheckMenuClient(client))
	{
		ShowPerkInfo(client);
	}
	return Plugin_Handled;
}

public Action Cmd_Perks(int client, int args)
{
	if (CheckMenuClient(client))
	{
		if (GetClientTeam(client) == TEAM_INFECTED)
		{
			ShowInfectedMenu(client);
		}
		else
		{
			ShowPerkMenu(client);
		}
	}
	return Plugin_Handled;
}

bool CheckMenuClient(int client)
{
	if (client == 0)
	{
		ReplyToCommand(client, "[KF] This command is for players only.");
		return false;
	}
	if (!KF_IsClientLoaded(client))
	{
		PrintToChat(client, "%s Your perk data hasn't loaded yet.", CHAT_TAG);
		return false;
	}
	return true;
}

// !perk: the current perk, progress to the next level, and the bonuses it gives
// at the current level. Read-only apart from the default weapon choice; perks
// are changed with !perks. The same text goes to the client console.
void ShowPerkInfo(int client)
{
	bool infected = GetClientTeam(client) == TEAM_INFECTED;
	int perk = infected ? view_as<int>(KF_GetInfectedPerk(client)) : GetActivePerk(client);

	Panel panel = new Panel();
	char line[192], name[64], progress[128];

	if (perk == -1)
	{
		panel.SetTitle("Killing Floor Perk");
		panel.DrawText(infected ? "Spawn as a special infected to see its perk." : "No perk selected.");
	}
	else
	{
		KFPerk kfPerk = view_as<KFPerk>(perk);
		int level = KF_GetPerkLevel(client, kfPerk);
		KF_GetPerkName(kfPerk, name, sizeof(name));
		KF_FormatPerkProgress(client, kfPerk, progress, sizeof(progress));

		FormatEx(line, sizeof(line), "%s - level %d", name, level);
		panel.SetTitle(line);
		PrintToConsole(client, "[KF] %s", line);

		if (StrContains(progress, "(MAX)") != -1 && StrContains(progress, "/") == -1)
		{
			FormatEx(line, sizeof(line), "Max level: %s", progress);
		}
		else
		{
			FormatEx(line, sizeof(line), "To level %d: %s", level + 1, progress);
		}
		panel.DrawText(line);
		PrintToConsole(client, "[KF] %s", line);
		panel.DrawText(" ");

		ArrayList lines = new ArrayList(ByteCountToCells(128));
		KF_ListPerkBonuses(client, kfPerk, level, lines);
		int choice = infected ? -1 : g_iChoice[client][perk];
		bool canChoose = !infected && level >= MIN_LEVEL && PerkHasItems(perk);
		if (canChoose && g_cvEnabled.BoolValue)
		{
			FormatEx(line, sizeof(line), "Default spawn weapon: %s", choice != -1 ? g_Items[choice].name : "none chosen");
			lines.PushString(line);
		}

		if (!KF_AreRewardsEnabled())
		{
			panel.DrawText("Bonuses are turned off on this server.");
			PrintToConsole(client, "[KF] Bonuses are turned off on this server.");
		}
		else if (lines.Length == 0)
		{
			panel.DrawText(level == 0 ? "No bonuses at level 0." : "No bonuses at this level.");
			PrintToConsole(client, "[KF] No bonuses at this level.");
		}
		else
		{
			FormatEx(line, sizeof(line), "Bonuses at level %d:", level);
			panel.DrawText(line);
			PrintToConsole(client, "[KF] %s", line);
			for (int i = 0; i < lines.Length; i++)
			{
				lines.GetString(i, progress, sizeof(progress));
				FormatEx(line, sizeof(line), "- %s", progress);
				panel.DrawText(line);
				PrintToConsole(client, "[KF]   %s", line);
			}
		}
		delete lines;

		panel.DrawText(" ");
		if (canChoose)
		{
			panel.DrawItem("Choose default weapon", g_cvEnabled.BoolValue && KF_AreRewardsEnabled() ? ITEMDRAW_DEFAULT : ITEMDRAW_DISABLED);
		}
		if (!infected)
		{
			panel.DrawText("Type !perks to change perk.");
		}
	}

	panel.CurrentKey = 10;
	panel.DrawItem("Exit", ITEMDRAW_CONTROL);
	panel.Send(client, PerkInfoHandler, MENU_TIME_FOREVER);
	delete panel;
}

public int PerkInfoHandler(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_Select && param2 == 1 && IsClientInGame(param1))
	{
		ShowWeaponMenu(param1);
	}
	return 0;
}

void ShowPerkMenu(int client)
{
	int selected = GetActivePerk(client);
	if (selected == -1)
	{
		return;
	}

	Menu menu = new Menu(PerkMenuHandler);
	char name[64], info[4], item[192], progress[128];
	KF_GetPerkName(view_as<KFPerk>(selected), name, sizeof(name));
	menu.SetTitle("Choose perk\nSelected: %s%s\n ", name,
		KF_CanChangePerk(client) ? "" : "\nYou can't change perk again this round");

	for (int p = 0; p < SURVIVOR_PERKS; p++)
	{
		KFPerk perk = view_as<KFPerk>(p);
		KF_GetPerkName(perk, name, sizeof(name));
		KF_FormatPerkProgress(client, perk, progress, sizeof(progress));
		IntToString(p, info, sizeof(info));
		FormatEx(item, sizeof(item), "%s%s - Lv %d  [%s]", p == selected ? "> " : "", name, KF_GetPerkLevel(client, perk), progress);
		menu.AddItem(info, item);
	}

	menu.Display(client, MENU_TIME_FOREVER);
}

public int PerkMenuHandler(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_Select)
	{
		char info[4];
		menu.GetItem(param2, info, sizeof(info));
		if (KF_SelectPerk(param1, view_as<KFPerk>(StringToInt(info))) && IsClientInGame(param1))
		{
			ShowPerkInfo(param1);
		}
	}
	else if (action == MenuAction_End)
	{
		delete menu;
	}
	return 0;
}

void ShowWeaponMenu(int client)
{
	int perk = GetActivePerk(client);
	if (perk == -1)
	{
		return;
	}
	if (KF_GetPerkLevel(client, view_as<KFPerk>(perk)) < MIN_LEVEL)
	{
		ShowPerkInfo(client);
		return;
	}

	char name[64], info[8], item[64];
	KF_GetPerkName(view_as<KFPerk>(perk), name, sizeof(name));
	int choice = g_iChoice[client][perk];
	int level = KF_GetPerkLevel(client, view_as<KFPerk>(perk));

	Menu menu = new Menu(WeaponMenuHandler);
	menu.SetTitle("%s default weapon\nGiven on spawn into an empty slot\n ", name);

	menu.AddItem("-1", choice == -1 ? "> None" : "None");
	for (int i = 0; i < sizeof(g_Items); i++)
	{
		if (!IsItemForPerk(i, perk))
		{
			continue;
		}
		IntToString(i, info, sizeof(info));
		if (level >= g_Items[i].level)
		{
			FormatEx(item, sizeof(item), "%s%s", i == choice ? "> " : "", g_Items[i].name);
			menu.AddItem(info, item);
		}
		else
		{
			FormatEx(item, sizeof(item), "%s (level %d)", g_Items[i].name, g_Items[i].level);
			menu.AddItem(info, item, ITEMDRAW_DISABLED);
		}
	}

	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME_FOREVER);
}

public int WeaponMenuHandler(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_Select)
	{
		char info[8];
		menu.GetItem(param2, info, sizeof(info));
		SetChoice(param1, StringToInt(info));
		if (IsClientInGame(param1))
		{
			ShowPerkInfo(param1);
		}
	}
	else if (action == MenuAction_Cancel && param2 == MenuCancel_ExitBack)
	{
		ShowPerkInfo(param1);
	}
	else if (action == MenuAction_End)
	{
		delete menu;
	}
	return 0;
}

void SetChoice(int client, int item)
{
	int perk = GetActivePerk(client);
	if (perk == -1 || KF_GetPerkLevel(client, view_as<KFPerk>(perk)) < MIN_LEVEL
		|| (item != -1 && (item < 0 || item >= sizeof(g_Items) || !IsItemForPerk(item, perk)
			|| KF_GetPerkLevel(client, view_as<KFPerk>(perk)) < g_Items[item].level)))
	{
		return;
	}
	if (item == g_iChoice[client][perk])
	{
		return;
	}

	g_iChoice[client][perk] = item;
	if (AreClientCookiesCached(client))
	{
		g_hCookie[perk].Set(client, item != -1 ? g_Items[item].id : "");
	}

	if (item == -1)
	{
		PrintToChat(client, "%s Default weapon cleared.", CHAT_TAG);
	}
	else if (!g_bLeftStartArea || !IsSpawnedSurvivor(client))
	{
		PrintToChat(client, "%s Default weapon: \x05%s\x01.", CHAT_TAG, g_Items[item].name);
	}
	else
	{
		PrintToChat(client, "%s Default weapon: \x05%s\x01. You'll get it on your next spawn.", CHAT_TAG, g_Items[item].name);
	}

	if (IsSpawnedSurvivor(client))
	{
		Reapply(client);
	}
}

// Infected perk = the class you spawned as, so this menu is read-only.
void ShowInfectedMenu(int client)
{
	KFPerk current = KF_GetInfectedPerk(client);
	char name[64], item[192], progress[128];

	Menu menu = new Menu(InfectedMenuHandler);
	if (current != Perk_None)
	{
		KF_GetPerkName(current, name, sizeof(name));
	}
	else
	{
		strcopy(name, sizeof(name), "none");
	}
	menu.SetTitle("Infected Perks\nCurrent: %s (your class)\n ", name);

	for (int p = FIRST_INFECTED_PERK; p < view_as<int>(Perk_Count); p++)
	{
		KFPerk perk = view_as<KFPerk>(p);
		KF_GetPerkName(perk, name, sizeof(name));
		KF_FormatPerkProgress(client, perk, progress, sizeof(progress));
		FormatEx(item, sizeof(item), "%s%s - Lv %d  [%s]", perk == current ? "> " : "", name, KF_GetPerkLevel(client, perk), progress);
		menu.AddItem("", item, ITEMDRAW_DISABLED);
	}

	menu.Display(client, MENU_TIME_FOREVER);
}

public int InfectedMenuHandler(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_End)
	{
		delete menu;
	}
	return 0;
}
