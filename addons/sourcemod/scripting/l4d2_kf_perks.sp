/**
 * Killing Floor Perks for Left 4 Dead 2 (v1: experience system)
 *
 * Brings Killing Floor 1's perk progression to L4D2. Like KF1, every perk's
 * stat accumulates all the time, whichever perk is selected:
 *
 *   Field Medic        HP healed on teammates, defibs, passing pills/adrenaline
 *   Support Specialist damage with shotguns
 *   Commando           damage with SMGs/rifles
 *   Sharpshooter       headshot KILLS with snipers/pistols
 *   Berserker          damage with melee weapons/chainsaw
 *   Firebug            fire damage (molotov, gas can, fireworks, incendiary ammo)
 *   Demolitions        explosive damage (pipe bomb, propane, oxygen, grenade launcher, explosive ammo)
 *
 * Infected perks are the class you spawned as (no selection). They level from
 * damage dealt to survivors: main attack (ability) + right click (claw/rock).
 * The Boomer levels from bile-assist damage (commons hitting survivors it
 * biled) + claw damage, AND a number of survivors boomed.
 *
 * The plugin doubles as a statistics plugin: the per-attack breakdown is saved
 * as named stats in kf_stats (see g_sStatNames).
 *
 * Level thresholds live in configs/kf_perks.cfg.
 *
 * Storage: uses the "killingfloor" entry in configs/databases.cfg if it exists,
 * otherwise "storage-local" (SQLite). To use MySQL, add:
 *
 *   "killingfloor"
 *   {
 *       "driver"    "mysql"
 *       "host"      "localhost"
 *       "database"  "sourcemod"
 *       "user"      "..."
 *       "pass"      "..."
 *   }
 *
 * All SQL is portable between SQLite and MySQL (REPLACE INTO, no driver-specific DDL).
 */

#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>
#include <l4d2_kf_perks>

#define PLUGIN_VERSION		"2.0.0"

#define PERK_COUNT			14
#define SURVIVOR_PERK_COUNT	7
#define FIRST_INFECTED_PERK	7
#define MAX_LEVELS			10
#define MAX_EDICTS			2049

#define TEAM_SURVIVOR		2
#define TEAM_INFECTED		3

#define UPGRADE_INCENDIARY	(1 << 0)
#define UPGRADE_EXPLOSIVE	(1 << 1)
#define UPGRADED_SHOT_WINDOW	0.2

// L4D2 weapon IDs (used by weapon_given / infected_death)
#define WEPID_PISTOL			1
#define WEPID_HUNTING_RIFLE		6
#define WEPID_SNIPER_MILITARY	10
#define WEPID_FIRST_AID_KIT		12
#define WEPID_PAIN_PILLS		15
#define WEPID_ADRENALINE		23
#define WEPID_DEFIBRILLATOR		24
#define WEPID_PISTOL_MAGNUM		32
#define WEPID_SNIPER_AWP		35
#define WEPID_SNIPER_SCOUT		36

// m_zombieClass values
#define ZC_SMOKER	1
#define ZC_BOOMER	2
#define ZC_HUNTER	3
#define ZC_SPITTER	4
#define ZC_JOCKEY	5
#define ZC_CHARGER	6
#define ZC_TANK		8

#define CHAT_TAG			"\x04[KF]\x01"

static const char g_sPerkKeys[PERK_COUNT][] =
{
	"medic", "support", "commando", "sharpshooter", "berserker", "firebug", "demolitions",
	"smoker", "boomer", "hunter", "spitter", "jockey", "charger", "tank"
};

static const char g_sDefaultNames[PERK_COUNT][] =
{
	"Field Medic", "Support Specialist", "Commando", "Sharpshooter", "Berserker", "Firebug", "Demolitions",
	"Smoker", "Boomer", "Hunter", "Spitter", "Jockey", "Charger", "Tank"
};

// Killing Floor 1 vanilla level 1-6 requirements. Infected perks reuse the
// human ladders: Hunter/Tank = Support stack, the rest = Firebug stack.
static const int g_iDefaultThresholds[PERK_COUNT][6] =
{
	{ 200, 750, 4000, 12000, 25000, 100000 },					// Medic: HP healed
	{ 25000, 100000, 500000, 1500000, 3500000, 5500000 },		// Support: shotgun damage
	{ 25000, 100000, 500000, 1500000, 3500000, 5500000 },		// Commando: rifle damage
	{ 30, 100, 700, 2500, 5500, 8500 },						// Sharpshooter: headshot kills
	{ 25000, 100000, 500000, 1500000, 3500000, 5500000 },		// Berserker: melee damage
	{ 10000, 25000, 100000, 500000, 1500000, 3500000 },		// Firebug: fire damage
	{ 10000, 25000, 100000, 500000, 1500000, 3500000 },		// Demolitions: explosive damage
	{ 10000, 25000, 100000, 500000, 1500000, 3500000 },		// Smoker: damage to survivors
	{ 10000, 25000, 100000, 500000, 1500000, 3500000 },		// Boomer: bile-assist + claw damage (+ boomed count)
	{ 25000, 100000, 500000, 1500000, 3500000, 5500000 },		// Hunter: damage to survivors
	{ 10000, 25000, 100000, 500000, 1500000, 3500000 },		// Spitter: damage to survivors
	{ 10000, 25000, 100000, 500000, 1500000, 3500000 },		// Jockey: damage to survivors
	{ 10000, 25000, 100000, 500000, 1500000, 3500000 },		// Charger: damage to survivors
	{ 25000, 100000, 500000, 1500000, 3500000, 5500000 }		// Tank: damage to survivors
};

// ---- Named statistics (saved by NAME in kf_stats, so order here is free) ----
enum
{
	Stat_SmokerTongue = 0,
	Stat_SmokerClaw,
	Stat_BoomerBile,
	Stat_BoomerClaw,
	Stat_BoomerBoomed,
	Stat_HunterPounce,
	Stat_HunterClaw,
	Stat_SpitterAcid,
	Stat_SpitterClaw,
	Stat_JockeyRide,
	Stat_JockeyClaw,
	Stat_ChargerCharge,
	Stat_ChargerClaw,
	Stat_TankPunch,
	Stat_TankRock,
	Stat_TankHittable,
	STAT_COUNT
};

static const char g_sStatNames[STAT_COUNT][] =
{
	"smoker_tongue_dmg", "smoker_claw_dmg",
	"boomer_bile_dmg", "boomer_claw_dmg", "boomer_boomed",
	"hunter_pounce_dmg", "hunter_claw_dmg",
	"spitter_acid_dmg", "spitter_claw_dmg",
	"jockey_ride_dmg", "jockey_claw_dmg",
	"charger_charge_dmg", "charger_claw_dmg",
	"tank_punch_dmg", "tank_rock_dmg", "tank_hittable_dmg"
};

// Per infected perk (index - FIRST_INFECTED_PERK): main attack, right click, extra (-1 = none)
static const int g_iInfMainStat[7] =  { Stat_SmokerTongue, Stat_BoomerBile, Stat_HunterPounce, Stat_SpitterAcid, Stat_JockeyRide, Stat_ChargerCharge, Stat_TankPunch };
static const int g_iInfAltStat[7] =   { Stat_SmokerClaw, Stat_BoomerClaw, Stat_HunterClaw, Stat_SpitterClaw, Stat_JockeyClaw, Stat_ChargerClaw, Stat_TankRock };
static const int g_iInfExtraStat[7] = { -1, -1, -1, -1, -1, -1, Stat_TankHittable };
static const char g_sInfMainLabel[7][] = { "tongue", "bile assist", "pounce", "acid", "ride", "charge", "punch" };
static const char g_sInfAltLabel[7][] =  { "claw", "claw", "claw", "claw", "claw", "claw", "rock" };

// Boomer's second requirement: survivors boomed (KF1 Medic ladder)
static const int g_iDefaultBoomedThresholds[6] = { 200, 750, 4000, 12000, 25000, 100000 };

// ---- Config ----
char g_sPerkName[PERK_COUNT][64];
int g_iThreshold[PERK_COUNT][MAX_LEVELS];
int g_iLevelCount[PERK_COUNT];

// Optional second requirement per perk: a named stat that must also reach a ladder.
int g_iReqStat[PERK_COUNT];
char g_sReqKey[PERK_COUNT][32];			// cfg key for the ladder, e.g. "levels_boomed"
char g_sReqLabel[PERK_COUNT][32];		// shown in menus, e.g. "boomed"
int g_iReqThreshold[PERK_COUNT][MAX_LEVELS];
int g_iReqLevelCount[PERK_COUNT];

int g_iPointsDefibUsed = 50;
int g_iPointsPillsGiven = 50;
int g_iPointsAdrenalineGiven = 25;
int g_iPointsDefibGiven = 30;
int g_iPointsMedkitGiven = 40;

// ---- Player data ----
int g_iStat[MAXPLAYERS + 1][PERK_COUNT];
int g_iLevel[MAXPLAYERS + 1][PERK_COUNT];
float g_fRemainder[MAXPLAYERS + 1][PERK_COUNT];
int g_iSelected[MAXPLAYERS + 1];
bool g_bLoaded[MAXPLAYERS + 1];
bool g_bDirty[MAXPLAYERS + 1];
bool g_bChangedThisRound[MAXPLAYERS + 1];
char g_sAuth[MAXPLAYERS + 1][32];
int g_iNamedStat[MAXPLAYERS + 1][STAT_COUNT];
bool g_bNamedDirty[MAXPLAYERS + 1][STAT_COUNT];

// ---- Upgraded ammo tracking ----
int g_iShotUpgrade[MAXPLAYERS + 1];		// UPGRADE_* bits of the last shot (0 = normal ammo)
float g_fShotTime[MAXPLAYERS + 1];
int g_iLastWeaponRef[MAXPLAYERS + 1];
int g_iLastLoaded[MAXPLAYERS + 1];
int g_iLastBits[MAXPLAYERS + 1];

// ---- Damage tracking ----
int g_iPreHealth[MAX_EDICTS];
int g_iPreTempHealth[MAXPLAYERS + 1];
bool g_bPreIncap[MAXPLAYERS + 1];

// ---- Boomer bile tracking ----
int g_iBiledBy[MAXPLAYERS + 1];		// userid of the Boomer whose bile covers this survivor (0 = none)

// ---- State ----
bool g_bLateLoad;
bool g_bLeftStartArea;
Database g_hDB;
StringMap g_hWeaponPerk;	// weapon classname -> perk index (Sharpshooter entries mean "gun, no damage XP")
StringMap g_hSharpWeapon;	// weapon name without "weapon_" prefix -> true
StringMap g_hStatIndex;		// named stat -> index
ConVar g_cvPillsDecay;

ConVar g_cvEnabled;
ConVar g_cvMultiplier;
ConVar g_cvSaveInterval;
ConVar g_cvChangeAnytime;
ConVar g_cvLevelUpSound;
ConVar g_cvDebug;

GlobalForward g_fwdLevelUp;
GlobalForward g_fwdSelected;

public Plugin myinfo =
{
	name = "[L4D2] Killing Floor Perks",
	author = "",
	description = "Killing Floor 1 style perk progression for L4D2",
	version = PLUGIN_VERSION,
	url = ""
};

// =====================================================================
// Plugin lifecycle
// =====================================================================

public APLRes AskPluginLoad2(Handle myself, bool late, char[] error, int err_max)
{
	if (GetEngineVersion() != Engine_Left4Dead2)
	{
		strcopy(error, err_max, "This plugin only supports Left 4 Dead 2.");
		return APLRes_SilentFailure;
	}

	CreateNative("KF_GetClientPerk", Native_GetClientPerk);
	CreateNative("KF_GetPerkLevel", Native_GetPerkLevel);
	CreateNative("KF_GetPerkStat", Native_GetPerkStat);
	CreateNative("KF_AddPerkStat", Native_AddPerkStat);
	CreateNative("KF_IsClientLoaded", Native_IsClientLoaded);
	CreateNative("KF_GetInfectedPerk", Native_GetInfectedPerk);
	CreateNative("KF_GetBoomedCount", Native_GetBoomedCount);
	CreateNative("KF_GetStat", Native_GetStat);
	CreateNative("KF_AddStat", Native_AddStat);
	RegPluginLibrary("l4d2_kf_perks");

	g_bLateLoad = late;
	return APLRes_Success;
}

public void OnPluginStart()
{
	CreateConVar("kf_perks_version", PLUGIN_VERSION, "Killing Floor Perks version", FCVAR_NOTIFY | FCVAR_DONTRECORD);
	g_cvEnabled = CreateConVar("kf_enabled", "1", "Enable perk experience gain.", _, true, 0.0, true, 1.0);
	g_cvMultiplier = CreateConVar("kf_xp_multiplier", "1.0", "Multiplier applied to all perk progress earned.", _, true, 0.0);
	g_cvSaveInterval = CreateConVar("kf_save_interval", "60", "Seconds between automatic saves (applies next map).", _, true, 10.0);
	g_cvChangeAnytime = CreateConVar("kf_perk_change_anytime", "0", "1 = change perk at any time. 0 = free in the start area, then once per round.", _, true, 0.0, true, 1.0);
	g_cvLevelUpSound = CreateConVar("kf_levelup_sound", "ui/littlereward.wav", "Sound played to a player on level up (empty = none).");
	g_cvDebug = CreateConVar("kf_debug", "0", "Print every XP gain to the earning player's console.", _, true, 0.0, true, 1.0);
	AutoExecConfig(true, "l4d2_kf_perks");

	g_fwdLevelUp = new GlobalForward("KF_OnPerkLevelUp", ET_Ignore, Param_Cell, Param_Cell, Param_Cell);
	g_fwdSelected = new GlobalForward("KF_OnPerkSelected", ET_Ignore, Param_Cell, Param_Cell);

	g_cvPillsDecay = FindConVar("pain_pills_decay_rate");

	g_hStatIndex = new StringMap();
	for (int i = 0; i < STAT_COUNT; i++)
	{
		g_hStatIndex.SetValue(g_sStatNames[i], i);
	}

	BuildWeaponMaps();
	LoadPerkConfig();

	RegConsoleCmd("sm_perk", Cmd_Perk, "Open the perk menu.");
	RegConsoleCmd("sm_perks", Cmd_Perk, "Open the perk menu.");
	RegConsoleCmd("sm_perkstats", Cmd_PerkStats, "Show perk progress. Usage: sm_perkstats [target]");
	RegConsoleCmd("sm_kfstats", Cmd_KFStats, "Show all tracked statistics. Usage: sm_kfstats [target]");
	RegAdminCmd("sm_kf_setstat", Cmd_SetStat, ADMFLAG_ROOT, "Set a perk or named stat. Usage: sm_kf_setstat <target> <perk|stat> <value>");
	RegAdminCmd("sm_kf_reload", Cmd_Reload, ADMFLAG_CONFIG, "Reload configs/kf_perks.cfg");

	HookEvent("heal_success", Event_HealSuccess);
	HookEvent("defibrillator_used", Event_DefibUsed);
	HookEvent("weapon_given", Event_WeaponGiven);
	HookEvent("weapon_fire", Event_WeaponFire);
	HookEvent("player_death", Event_PlayerDeath);
	HookEvent("infected_death", Event_InfectedDeath);
	HookEvent("round_start", Event_RoundStart, EventHookMode_PostNoCopy);
	HookEvent("round_end", Event_SaveAll, EventHookMode_PostNoCopy);
	HookEvent("map_transition", Event_SaveAll, EventHookMode_PostNoCopy);
	HookEvent("player_left_start_area", Event_LeftStartArea, EventHookMode_PostNoCopy);
	HookEvent("player_now_it", Event_PlayerNowIt);
	HookEvent("player_no_longer_it", Event_PlayerNoLongerIt);

	for (int i = 1; i <= MaxClients; i++)
	{
		ResetClient(i);
	}

	if (g_bLateLoad)
	{
		for (int i = 1; i <= MaxClients; i++)
		{
			if (IsClientInGame(i))
			{
				OnClientPutInServer(i);
			}
		}

		int ent = -1;
		while ((ent = FindEntityByClassname(ent, "infected")) != -1)
		{
			HookDamage(ent);
		}
		ent = -1;
		while ((ent = FindEntityByClassname(ent, "witch")) != -1)
		{
			HookDamage(ent);
		}
	}

	ConnectDatabase();
}

public void OnPluginEnd()
{
	SaveAll();
}

public void OnMapStart()
{
	char sound[PLATFORM_MAX_PATH];
	g_cvLevelUpSound.GetString(sound, sizeof(sound));
	if (sound[0] != '\0')
	{
		PrecacheSound(sound, true);
	}

	CreateTimer(g_cvSaveInterval.FloatValue, Timer_AutoSave, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);
}

public void OnMapEnd()
{
	SaveAll();
	g_bLeftStartArea = false;
}

public Action Timer_AutoSave(Handle timer)
{
	SaveAll();
	return Plugin_Continue;
}

// =====================================================================
// Config
// =====================================================================

void BuildWeaponMaps()
{
	g_hWeaponPerk = new StringMap();

	// Support: shotguns
	g_hWeaponPerk.SetValue("weapon_pumpshotgun", Perk_Support);
	g_hWeaponPerk.SetValue("weapon_shotgun_chrome", Perk_Support);
	g_hWeaponPerk.SetValue("weapon_autoshotgun", Perk_Support);
	g_hWeaponPerk.SetValue("weapon_shotgun_spas", Perk_Support);

	// Commando: SMGs and rifles
	g_hWeaponPerk.SetValue("weapon_smg", Perk_Commando);
	g_hWeaponPerk.SetValue("weapon_smg_silenced", Perk_Commando);
	g_hWeaponPerk.SetValue("weapon_smg_mp5", Perk_Commando);
	g_hWeaponPerk.SetValue("weapon_rifle", Perk_Commando);
	g_hWeaponPerk.SetValue("weapon_rifle_ak47", Perk_Commando);
	g_hWeaponPerk.SetValue("weapon_rifle_desert", Perk_Commando);
	g_hWeaponPerk.SetValue("weapon_rifle_sg552", Perk_Commando);
	g_hWeaponPerk.SetValue("weapon_rifle_m60", Perk_Commando);

	// Berserker: melee
	g_hWeaponPerk.SetValue("weapon_melee", Perk_Berserker);
	g_hWeaponPerk.SetValue("weapon_chainsaw", Perk_Berserker);

	// Sharpshooter weapons: no damage XP, but still guns for the upgraded ammo rule
	g_hWeaponPerk.SetValue("weapon_hunting_rifle", Perk_Sharpshooter);
	g_hWeaponPerk.SetValue("weapon_sniper_military", Perk_Sharpshooter);
	g_hWeaponPerk.SetValue("weapon_sniper_awp", Perk_Sharpshooter);
	g_hWeaponPerk.SetValue("weapon_sniper_scout", Perk_Sharpshooter);
	g_hWeaponPerk.SetValue("weapon_pistol", Perk_Sharpshooter);
	g_hWeaponPerk.SetValue("weapon_pistol_magnum", Perk_Sharpshooter);

	g_hSharpWeapon = new StringMap();
	g_hSharpWeapon.SetValue("hunting_rifle", true);
	g_hSharpWeapon.SetValue("sniper_military", true);
	g_hSharpWeapon.SetValue("sniper_awp", true);
	g_hSharpWeapon.SetValue("sniper_scout", true);
	g_hSharpWeapon.SetValue("pistol", true);
	g_hSharpWeapon.SetValue("dual_pistols", true);
	g_hSharpWeapon.SetValue("pistol_magnum", true);
}

/**
 * Parses a space-separated, strictly increasing level list into out[].
 * Returns the number of levels parsed (0 = keep the existing ladder).
 */
int ParseLevels(const char[] levels, int[] out, const char[] perkKey, const char[] cfgKey)
{
	char parts[MAX_LEVELS][16];
	int n = ExplodeString(levels, " ", parts, sizeof(parts), sizeof(parts[]));
	int count = 0, prev = 0;
	for (int i = 0; i < n; i++)
	{
		TrimString(parts[i]);
		if (parts[i][0] == '\0')
		{
			continue;
		}

		int value = StringToInt(parts[i]);
		if (value <= prev)
		{
			LogError("kf_perks.cfg: \"%s\" %s must be increasing and positive (got %d after %d).", perkKey, cfgKey, value, prev);
			break;
		}
		out[count++] = value;
		prev = value;
	}
	return count;
}

void LoadPerkConfig()
{
	// Defaults first, so a missing/broken config still gives KF1 values.
	for (int p = 0; p < PERK_COUNT; p++)
	{
		strcopy(g_sPerkName[p], sizeof(g_sPerkName[]), g_sDefaultNames[p]);
		g_iLevelCount[p] = 6;
		for (int l = 0; l < 6; l++)
		{
			g_iThreshold[p][l] = g_iDefaultThresholds[p][l];
		}
		g_iReqStat[p] = -1;
		g_iReqLevelCount[p] = 0;
		g_sReqKey[p][0] = '\0';
		g_sReqLabel[p][0] = '\0';
	}

	// Boomer: every level also needs a number of survivors boomed.
	int boomer = view_as<int>(Perk_Boomer);
	g_iReqStat[boomer] = Stat_BoomerBoomed;
	strcopy(g_sReqKey[boomer], sizeof(g_sReqKey[]), "levels_boomed");
	strcopy(g_sReqLabel[boomer], sizeof(g_sReqLabel[]), "boomed");
	g_iReqLevelCount[boomer] = 6;
	for (int l = 0; l < 6; l++)
	{
		g_iReqThreshold[boomer][l] = g_iDefaultBoomedThresholds[l];
	}

	char path[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, path, sizeof(path), "configs/kf_perks.cfg");

	KeyValues kv = new KeyValues("KFPerks");
	if (!kv.ImportFromFile(path))
	{
		LogError("Could not read %s, using Killing Floor 1 defaults.", path);
		delete kv;
		return;
	}

	char levels[256];
	int parsed[MAX_LEVELS];
	for (int p = 0; p < PERK_COUNT; p++)
	{
		if (!kv.JumpToKey(g_sPerkKeys[p]))
		{
			continue;
		}

		kv.GetString("name", g_sPerkName[p], sizeof(g_sPerkName[]), g_sDefaultNames[p]);
		kv.GetString("levels", levels, sizeof(levels), "");
		if (levels[0] != '\0')
		{
			int count = ParseLevels(levels, parsed, g_sPerkKeys[p], "levels");
			if (count > 0)
			{
				g_iLevelCount[p] = count;
				for (int l = 0; l < count; l++)
				{
					g_iThreshold[p][l] = parsed[l];
				}
			}
		}

		if (g_iReqStat[p] != -1)
		{
			kv.GetString(g_sReqKey[p], levels, sizeof(levels), "");
			if (levels[0] != '\0')
			{
				int count = ParseLevels(levels, parsed, g_sPerkKeys[p], g_sReqKey[p]);
				if (count > 0)
				{
					g_iReqLevelCount[p] = count;
					for (int l = 0; l < count; l++)
					{
						g_iReqThreshold[p][l] = parsed[l];
					}
				}
			}
		}
		kv.GoBack();
	}

	if (kv.JumpToKey("medic_points"))
	{
		g_iPointsDefibUsed = kv.GetNum("defib_used", 50);
		g_iPointsPillsGiven = kv.GetNum("pills_given", 50);
		g_iPointsAdrenalineGiven = kv.GetNum("adrenaline_given", 25);
		g_iPointsDefibGiven = kv.GetNum("defib_given", 30);
		g_iPointsMedkitGiven = kv.GetNum("medkit_given", 40);
		kv.GoBack();
	}

	delete kv;

	// Thresholds may have changed: recompute levels silently.
	for (int i = 1; i <= MaxClients; i++)
	{
		if (g_bLoaded[i])
		{
			for (int p = 0; p < PERK_COUNT; p++)
			{
				g_iLevel[i][p] = CalcPerkLevel(i, p);
			}
		}
	}
}

// =====================================================================
// Client lifecycle
// =====================================================================

void ResetClient(int client)
{
	for (int p = 0; p < PERK_COUNT; p++)
	{
		g_iStat[client][p] = 0;
		g_iLevel[client][p] = 0;
		g_fRemainder[client][p] = 0.0;
	}
	for (int s = 0; s < STAT_COUNT; s++)
	{
		g_iNamedStat[client][s] = 0;
		g_bNamedDirty[client][s] = false;
	}
	g_iBiledBy[client] = 0;
	g_iSelected[client] = view_as<int>(Perk_Medic);
	g_bLoaded[client] = false;
	g_bDirty[client] = false;
	g_bChangedThisRound[client] = false;
	g_sAuth[client][0] = '\0';
	g_iShotUpgrade[client] = 0;
	g_fShotTime[client] = 0.0;
	g_iLastWeaponRef[client] = INVALID_ENT_REFERENCE;
	g_iLastLoaded[client] = 0;
	g_iLastBits[client] = 0;
}

public void OnClientConnected(int client)
{
	ResetClient(client);
}

public void OnClientPutInServer(int client)
{
	// Hook every client; the callback only counts damage to infected-team victims.
	HookDamage(client);
}

public void OnClientPostAdminCheck(int client)
{
	if (!IsFakeClient(client) && !g_bLoaded[client])
	{
		LoadClient(client);
	}
}

public void OnClientDisconnect(int client)
{
	SaveClient(client);
	ResetClient(client);
}

bool IsValidClient(int client)
{
	return client > 0 && client <= MaxClients && IsClientInGame(client);
}

// Real, loaded survivor who can earn progress.
bool IsEarningSurvivor(int client)
{
	return g_cvEnabled.BoolValue
		&& IsValidClient(client)
		&& !IsFakeClient(client)
		&& g_bLoaded[client]
		&& GetClientTeam(client) == TEAM_SURVIVOR;
}

// Real, loaded infected player who can earn progress. Doesn't need to be alive,
// so acid or a burning hittable that lands after death still counts.
bool IsEarningInfected(int client)
{
	return g_cvEnabled.BoolValue
		&& IsValidClient(client)
		&& !IsFakeClient(client)
		&& g_bLoaded[client]
		&& GetClientTeam(client) == TEAM_INFECTED;
}

int ZombieClassToPerk(int zclass)
{
	switch (zclass)
	{
		case ZC_SMOKER:		return view_as<int>(Perk_Smoker);
		case ZC_BOOMER:		return view_as<int>(Perk_Boomer);
		case ZC_HUNTER:		return view_as<int>(Perk_Hunter);
		case ZC_SPITTER:	return view_as<int>(Perk_Spitter);
		case ZC_JOCKEY:		return view_as<int>(Perk_Jockey);
		case ZC_CHARGER:	return view_as<int>(Perk_Charger);
		case ZC_TANK:		return view_as<int>(Perk_Tank);
	}
	return -1;
}

// Perk for the client's current infected class, or -1.
int GetClientInfectedPerk(int client)
{
	if (!IsValidClient(client) || GetClientTeam(client) != TEAM_INFECTED)
	{
		return -1;
	}
	return ZombieClassToPerk(GetEntProp(client, Prop_Send, "m_zombieClass"));
}

// =====================================================================
// Progress & levels
// =====================================================================

int CalcLevel(int perk, int stat)
{
	int level = 0;
	while (level < g_iLevelCount[perk] && stat >= g_iThreshold[perk][level])
	{
		level++;
	}
	return level;
}

int CalcReqLevel(int perk, int stat)
{
	int level = 0;
	while (level < g_iReqLevelCount[perk] && stat >= g_iReqThreshold[perk][level])
	{
		level++;
	}
	return level;
}

// A perk's level: its main stat's level, capped by its second requirement (if any).
int CalcPerkLevel(int client, int perk)
{
	int level = CalcLevel(perk, g_iStat[client][perk]);
	if (g_iReqStat[perk] != -1)
	{
		int req = CalcReqLevel(perk, g_iNamedStat[client][g_iReqStat[perk]]);
		if (req < level)
		{
			level = req;
		}
	}
	return level;
}

/**
 * Adds progress to a perk. When applyMultiplier is set, kf_xp_multiplier is
 * applied and fractional leftovers are carried over to the next gain.
 */
void AddStat(int client, int perk, int amount, bool applyMultiplier)
{
	if (amount <= 0 || perk < 0 || perk >= PERK_COUNT || !g_bLoaded[client])
	{
		return;
	}

	if (applyMultiplier)
	{
		float scaled = float(amount) * g_cvMultiplier.FloatValue + g_fRemainder[client][perk];
		amount = RoundToFloor(scaled);
		g_fRemainder[client][perk] = scaled - float(amount);
		if (amount <= 0)
		{
			return;
		}
	}

	int newStat = g_iStat[client][perk] + amount;
	if (newStat < g_iStat[client][perk])
	{
		newStat = 2147483647; // overflow guard
	}
	g_iStat[client][perk] = newStat;
	g_bDirty[client] = true;

	if (g_cvDebug.BoolValue)
	{
		PrintToConsole(client, "[KF] +%d %s (total %d)", amount, g_sPerkName[perk], newStat);
	}

	UpdateLevel(client, perk);
}

void UpdateLevel(int client, int perk)
{
	int newLevel = CalcPerkLevel(client, perk);
	int oldLevel = g_iLevel[client][perk];
	g_iLevel[client][perk] = newLevel;

	if (newLevel <= oldLevel)
	{
		return;
	}

	for (int level = oldLevel + 1; level <= newLevel; level++)
	{
		PrintToChatAll("%s \x03%N\x01 reached \x05%s\x01 level \x04%d\x01!", CHAT_TAG, client, g_sPerkName[perk], level);

		Call_StartForward(g_fwdLevelUp);
		Call_PushCell(client);
		Call_PushCell(perk);
		Call_PushCell(level);
		Call_Finish();
	}

	char sound[PLATFORM_MAX_PATH];
	g_cvLevelUpSound.GetString(sound, sizeof(sound));
	if (sound[0] != '\0')
	{
		EmitSoundToClient(client, sound);
	}
}

void SetStat(int client, int perk, int value)
{
	g_iStat[client][perk] = value < 0 ? 0 : value;
	g_fRemainder[client][perk] = 0.0;
	g_bDirty[client] = true;

	// Lowering a stat lowers the level silently; raising it announces.
	int level = CalcPerkLevel(client, perk);
	if (level < g_iLevel[client][perk])
	{
		g_iLevel[client][perk] = level;
	}
	UpdateLevel(client, perk);
}

// Adds raw (never multiplied) progress to a named stat. If a perk uses this
// stat as its second requirement, that perk's level is re-checked.
void AddNamedStat(int client, int stat, int amount)
{
	if (amount <= 0 || stat < 0 || stat >= STAT_COUNT || !g_bLoaded[client])
	{
		return;
	}

	int newValue = g_iNamedStat[client][stat] + amount;
	if (newValue < g_iNamedStat[client][stat])
	{
		newValue = 2147483647; // overflow guard
	}
	g_iNamedStat[client][stat] = newValue;
	g_bNamedDirty[client][stat] = true;
	g_bDirty[client] = true;

	for (int p = 0; p < PERK_COUNT; p++)
	{
		if (g_iReqStat[p] == stat)
		{
			UpdateLevel(client, p);
		}
	}
}

void SetNamedStat(int client, int stat, int value)
{
	g_iNamedStat[client][stat] = value < 0 ? 0 : value;
	g_bNamedDirty[client][stat] = true;
	g_bDirty[client] = true;

	for (int p = 0; p < PERK_COUNT; p++)
	{
		if (g_iReqStat[p] == stat)
		{
			int level = CalcPerkLevel(client, p);
			if (level < g_iLevel[client][p])
			{
				g_iLevel[client][p] = level;
			}
			UpdateLevel(client, p);
		}
	}
}

int FindStatByName(const char[] name)
{
	int index;
	return g_hStatIndex.GetValue(name, index) ? index : -1;
}

// =====================================================================
// Damage perks (Support, Commando, Berserker, Firebug, Demolitions)
// =====================================================================

public void OnEntityCreated(int entity, const char[] classname)
{
	if (entity > MaxClients && entity < MAX_EDICTS
		&& (StrEqual(classname, "infected") || StrEqual(classname, "witch")))
	{
		HookDamage(entity);
	}
}

void HookDamage(int entity)
{
	SDKHook(entity, SDKHook_OnTakeDamageAlive, OnTakeDamageAlive_Pre);
	SDKHook(entity, SDKHook_OnTakeDamageAlivePost, OnTakeDamageAlive_Post);
}

public Action OnTakeDamageAlive_Pre(int victim, int &attacker, int &inflictor, float &damage, int &damagetype)
{
	if (victim > 0 && victim < MAX_EDICTS)
	{
		g_iPreHealth[victim] = GetEntProp(victim, Prop_Data, "m_iHealth");
		if (victim <= MaxClients && IsClientInGame(victim) && GetClientTeam(victim) == TEAM_SURVIVOR)
		{
			g_iPreTempHealth[victim] = GetSurvivorTempHealth(victim);
			g_bPreIncap[victim] = IsIncapacitated(victim);
		}
	}
	return Plugin_Continue;
}

public void OnTakeDamageAlive_Post(int victim, int attacker, int inflictor, float damage, int damagetype,
	int weapon, const float damageForce[3], const float damagePosition[3])
{
	if (victim > 0 && victim <= MaxClients && IsClientInGame(victim) && GetClientTeam(victim) == TEAM_SURVIVOR)
	{
		OnSurvivorDamaged(victim, attacker, inflictor, weapon, damagetype);
		return;
	}

	if (victim <= 0 || victim >= MAX_EDICTS || !IsEarningSurvivor(attacker))
	{
		return;
	}

	if (victim <= MaxClients && (!IsClientInGame(victim) || GetClientTeam(victim) != TEAM_INFECTED))
	{
		return; // friendly fire or non-infected client
	}

	// Count only health actually removed, so overkill (e.g. a shotgun blast
	// on a 50 HP common) doesn't inflate progress.
	int postHealth = GetEntProp(victim, Prop_Data, "m_iHealth");
	if (postHealth < 0)
	{
		postHealth = 0;
	}
	int dealt = g_iPreHealth[victim] - postHealth;
	if (dealt <= 0)
	{
		return;
	}

	int perk = ClassifyDamage(attacker, inflictor, weapon, damagetype);
	if (perk == -1)
	{
		return;
	}

	if (g_cvDebug.BoolValue)
	{
		char infCls[64] = "-", wepCls[64] = "-";
		if (inflictor > 0 && IsValidEntity(inflictor))
		{
			GetEntityClassname(inflictor, infCls, sizeof(infCls));
		}
		if (weapon > 0 && IsValidEntity(weapon))
		{
			GetEntityClassname(weapon, wepCls, sizeof(wepCls));
		}
		PrintToConsole(attacker, "[KF] hit %d: %d dmg type=0x%X inflictor=%s weapon=%s -> %s",
			victim, dealt, damagetype, infCls, wepCls, g_sPerkName[perk]);
	}

	AddStat(attacker, perk, dealt, true);
}

// =====================================================================
// Infected perks: damage dealt to survivors
// =====================================================================

int GetSurvivorTempHealth(int client)
{
	float buffer = GetEntPropFloat(client, Prop_Send, "m_healthBuffer");
	if (buffer <= 0.0)
	{
		return 0;
	}
	float decay = g_cvPillsDecay != null ? g_cvPillsDecay.FloatValue : 0.27;
	float temp = buffer - (GetGameTime() - GetEntPropFloat(client, Prop_Send, "m_healthBufferTime")) * decay;
	return temp > 0.0 ? RoundToFloor(temp) : 0;
}

bool IsIncapacitated(int client)
{
	return GetEntProp(client, Prop_Send, "m_isIncapacitated") != 0;
}

// True if the survivor is pinned by this infected (pounce, tongue, ride, carry, pummel).
bool IsPinnedBy(int survivor, int attacker)
{
	static const char props[][] = { "m_pounceAttacker", "m_tongueOwner", "m_jockeyAttacker", "m_carryAttacker", "m_pummelAttacker" };
	for (int i = 0; i < sizeof(props); i++)
	{
		if (HasEntProp(survivor, Prop_Send, props[i]) && GetEntPropEnt(survivor, Prop_Send, props[i]) == attacker)
		{
			return true;
		}
	}
	return false;
}

// True while a Charger is charging or a Hunter is mid-pounce (impact/landing damage
// can arrive before the pin netprops are set).
bool IsUsingAbility(int client)
{
	int ability = GetEntPropEnt(client, Prop_Send, "m_customAbility");
	if (ability <= MaxClients || !IsValidEntity(ability))
	{
		return false;
	}
	return (HasEntProp(ability, Prop_Send, "m_isCharging") && GetEntProp(ability, Prop_Send, "m_isCharging") != 0)
		|| (HasEntProp(ability, Prop_Send, "m_isLunging") && GetEntProp(ability, Prop_Send, "m_isLunging") != 0);
}

/**
 * Picks the named stat an infected player's hit on a survivor counts for.
 *   Tank:    rock (tank_rock) / hittable (physics props) / punch (everything else)
 *   Spitter: acid (insect_swarm) / claw
 *   Others:  main attack while pinning the survivor (or charging/pouncing), otherwise claw
 */
int ClassifyInfectedHit(int perk, int attacker, int victim, const char[] infCls)
{
	int idx = perk - FIRST_INFECTED_PERK;

	if (perk == view_as<int>(Perk_Tank))
	{
		if (StrEqual(infCls, "tank_rock"))
		{
			return Stat_TankRock;
		}
		if (StrContains(infCls, "prop_physics") == 0 || StrEqual(infCls, "prop_car_alarm"))
		{
			return Stat_TankHittable;
		}
		return Stat_TankPunch;
	}

	if (perk == view_as<int>(Perk_Spitter))
	{
		return StrEqual(infCls, "insect_swarm") ? Stat_SpitterAcid : Stat_SpitterClaw;
	}

	if (perk == view_as<int>(Perk_Boomer))
	{
		return Stat_BoomerClaw; // vomit itself deals no damage
	}

	if (IsPinnedBy(victim, attacker) || IsUsingAbility(attacker))
	{
		return g_iInfMainStat[idx];
	}
	return g_iInfAltStat[idx];
}

void OnSurvivorDamaged(int victim, int attacker, int inflictor, int weapon, int damagetype)
{
	// Who gets credit: an infected player, or the Boomer whose bile drew the common.
	int earner = -1;
	bool bileAssist = false;

	if (attacker > 0 && attacker <= MaxClients)
	{
		if (IsEarningInfected(attacker))
		{
			earner = attacker;
		}
	}
	else if (attacker > MaxClients && g_iBiledBy[victim] != 0 && IsValidEntity(attacker))
	{
		char cls[16];
		GetEntityClassname(attacker, cls, sizeof(cls));
		if (StrEqual(cls, "infected"))
		{
			int boomer = GetClientOfUserId(g_iBiledBy[victim]);
			if (IsEarningInfected(boomer))
			{
				earner = boomer;
				bileAssist = true;
			}
		}
	}

	if (earner == -1)
	{
		return;
	}

	// Health actually removed (permanent + temporary). If this hit incapacitated
	// the survivor, health jumps to the incap pool, so credit what they had left.
	int preTotal = g_iPreHealth[victim] + g_iPreTempHealth[victim];
	int dealt;
	if (!g_bPreIncap[victim] && IsIncapacitated(victim))
	{
		dealt = preTotal;
	}
	else
	{
		int post = GetEntProp(victim, Prop_Data, "m_iHealth");
		if (post < 0)
		{
			post = 0;
		}
		dealt = preTotal - (post + GetSurvivorTempHealth(victim));
	}
	if (dealt <= 0)
	{
		return;
	}

	char infCls[64] = "-";
	if (inflictor > 0 && IsValidEntity(inflictor))
	{
		GetEntityClassname(inflictor, infCls, sizeof(infCls));
	}

	int perk, stat;
	if (bileAssist)
	{
		perk = view_as<int>(Perk_Boomer);
		stat = Stat_BoomerBile;
	}
	else
	{
		perk = GetClientInfectedPerk(earner);
		if (perk == -1)
		{
			return;
		}
		stat = ClassifyInfectedHit(perk, earner, victim, infCls);
	}

	if (g_cvDebug.BoolValue)
	{
		char wepCls[64] = "-";
		if (weapon > 0 && IsValidEntity(weapon))
		{
			GetEntityClassname(weapon, wepCls, sizeof(wepCls));
		}
		PrintToConsole(earner, "[KF] hit %N: %d dmg type=0x%X inflictor=%s weapon=%s -> %s (%s)",
			victim, dealt, damagetype, infCls, wepCls, g_sPerkName[perk], g_sStatNames[stat]);
	}

	AddNamedStat(earner, stat, dealt);
	AddStat(earner, perk, dealt, true);
}

// =====================================================================
// Boomer: survivors boomed
// =====================================================================

public void Event_PlayerNowIt(Event event, const char[] name, bool dontBroadcast)
{
	int victim = GetClientOfUserId(event.GetInt("userid"));
	int boomer = GetClientOfUserId(event.GetInt("attacker"));
	if (!IsValidClient(victim) || GetClientTeam(victim) != TEAM_SURVIVOR
		|| !IsEarningInfected(boomer)
		|| GetEntProp(boomer, Prop_Send, "m_zombieClass") != ZC_BOOMER)
	{
		return;
	}

	// Count each survivor once per coat of bile; a re-bile only moves the assist credit.
	bool alreadyBiled = g_iBiledBy[victim] != 0;
	g_iBiledBy[victim] = GetClientUserId(boomer);

	if (!alreadyBiled)
	{
		if (g_cvDebug.BoolValue)
		{
			PrintToConsole(boomer, "[KF] boomed %N%s", victim, event.GetBool("exploded") ? " (explosion)" : "");
		}
		AddNamedStat(boomer, Stat_BoomerBoomed, 1);
	}
}

public void Event_PlayerNoLongerIt(Event event, const char[] name, bool dontBroadcast)
{
	int victim = GetClientOfUserId(event.GetInt("userid"));
	if (victim > 0)
	{
		g_iBiledBy[victim] = 0;
	}
}

/**
 * Decides which perk a hit counts for, or -1 for none.
 *   1. Fire (molotov, gas can, fireworks, afterburn, incendiary rounds) -> Firebug
 *   2. Explosions from non-weapon sources (pipe bomb, propane, oxygen, grenade launcher) -> Demolitions
 *   3. Bullets fired with incendiary/explosive upgraded ammo -> Firebug/Demolitions
 *   4. The weapon used (shotgun, rifle, melee). Snipers/pistols give no damage XP.
 */
int ClassifyDamage(int attacker, int inflictor, int weapon, int damagetype)
{
	char infCls[64];
	if (inflictor > MaxClients && IsValidEntity(inflictor))
	{
		GetEntityClassname(inflictor, infCls, sizeof(infCls));
	}

	bool inflictorIsWeapon = StrContains(infCls, "weapon_") == 0;

	// 1. Fire
	if ((damagetype & DMG_BURN)
		|| StrEqual(infCls, "inferno")
		|| StrEqual(infCls, "entityflame")
		|| StrEqual(infCls, "fire_cracker_blast"))
	{
		return view_as<int>(Perk_Firebug);
	}

	// 2. Explosives
	if (StrEqual(infCls, "pipe_bomb_projectile") || StrEqual(infCls, "grenade_launcher_projectile"))
	{
		return view_as<int>(Perk_Demolitions);
	}
	if ((damagetype & DMG_BLAST) && inflictor != attacker && !inflictorIsWeapon)
	{
		return view_as<int>(Perk_Demolitions); // propane/oxygen tanks, env_explosion, etc.
	}

	// Find the weapon that dealt the hit.
	int wep = -1;
	if (weapon > MaxClients && IsValidEntity(weapon))
	{
		wep = weapon;
	}
	else if (inflictorIsWeapon)
	{
		wep = inflictor;
	}
	else if (inflictor == attacker)
	{
		wep = GetEntPropEnt(attacker, Prop_Send, "m_hActiveWeapon");
	}

	if (wep <= MaxClients || !IsValidEntity(wep))
	{
		return -1;
	}

	char wepCls[64];
	GetEntityClassname(wep, wepCls, sizeof(wepCls));

	int perk;
	if (!g_hWeaponPerk.GetValue(wepCls, perk))
	{
		return -1;
	}

	// 3. Upgraded ammo on guns
	if (perk != view_as<int>(Perk_Berserker))
	{
		int bits = GetUpgradedShotBits(attacker, wep);
		if (bits & UPGRADE_INCENDIARY)
		{
			return view_as<int>(Perk_Firebug);
		}
		if (bits & UPGRADE_EXPLOSIVE)
		{
			return view_as<int>(Perk_Demolitions);
		}
	}

	// 4. Weapon perk
	if (perk == view_as<int>(Perk_Sharpshooter))
	{
		return -1; // Sharpshooter levels from headshot kills only
	}
	return perk;
}

/**
 * Returns the UPGRADE_* bits if the current hit came from an upgraded round.
 * Checks the live ammo counter first, then falls back to the state cached at
 * weapon_fire so the last upgraded round in the magazine still counts.
 */
int GetUpgradedShotBits(int client, int weapon)
{
	if (!HasEntProp(weapon, Prop_Send, "m_upgradeBitVec"))
	{
		return 0;
	}

	int bits = GetEntProp(weapon, Prop_Send, "m_upgradeBitVec") & (UPGRADE_INCENDIARY | UPGRADE_EXPLOSIVE);
	if (bits != 0 && GetEntProp(weapon, Prop_Send, "m_nUpgradedPrimaryAmmoLoaded") > 0)
	{
		return bits;
	}

	if (GetGameTime() - g_fShotTime[client] <= UPGRADED_SHOT_WINDOW
		&& g_iLastWeaponRef[client] == EntIndexToEntRef(weapon))
	{
		return g_iShotUpgrade[client];
	}
	return 0;
}

public void Event_WeaponFire(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (!IsEarningSurvivor(client))
	{
		return;
	}

	int weapon = GetEntPropEnt(client, Prop_Send, "m_hActiveWeapon");
	if (weapon <= MaxClients || !IsValidEntity(weapon) || !HasEntProp(weapon, Prop_Send, "m_upgradeBitVec"))
	{
		g_iShotUpgrade[client] = 0;
		g_iLastWeaponRef[client] = INVALID_ENT_REFERENCE;
		return;
	}

	int ref = EntIndexToEntRef(weapon);
	int bits = GetEntProp(weapon, Prop_Send, "m_upgradeBitVec") & (UPGRADE_INCENDIARY | UPGRADE_EXPLOSIVE);
	int loaded = GetEntProp(weapon, Prop_Send, "m_nUpgradedPrimaryAmmoLoaded");

	if (ref != g_iLastWeaponRef[client])
	{
		g_iLastLoaded[client] = loaded;
		g_iLastBits[client] = bits;
	}

	// Upgraded if rounds remain, or if the counter just dropped (the last
	// round), in case the game decrements before this event fires.
	bool upgraded = loaded > 0 || loaded < g_iLastLoaded[client];
	if (bits != 0)
	{
		g_iLastBits[client] = bits;
	}

	g_iShotUpgrade[client] = upgraded ? (bits != 0 ? bits : g_iLastBits[client]) : 0;
	g_fShotTime[client] = GetGameTime();
	g_iLastWeaponRef[client] = ref;
	g_iLastLoaded[client] = loaded;
}

// =====================================================================
// Sharpshooter: headshot kills with snipers/pistols
// =====================================================================

bool IsSharpshooterWeapon(const char[] weaponName)
{
	char name[64];
	strcopy(name, sizeof(name), weaponName);
	if (StrContains(name, "weapon_") == 0)
	{
		strcopy(name, sizeof(name), name[7]);
	}

	bool dummy;
	return g_hSharpWeapon.GetValue(name, dummy);
}

bool IsSharpshooterWeaponId(int id)
{
	switch (id)
	{
		case WEPID_PISTOL, WEPID_HUNTING_RIFLE, WEPID_SNIPER_MILITARY,
			WEPID_PISTOL_MAGNUM, WEPID_SNIPER_AWP, WEPID_SNIPER_SCOUT:
		{
			return true;
		}
	}
	return false;
}

// Special infected and witches.
public void Event_PlayerDeath(Event event, const char[] name, bool dontBroadcast)
{
	int dead = GetClientOfUserId(event.GetInt("userid"));
	if (dead > 0)
	{
		g_iBiledBy[dead] = 0;
	}

	if (!event.GetBool("headshot"))
	{
		return;
	}

	int attacker = GetClientOfUserId(event.GetInt("attacker"));
	if (!IsEarningSurvivor(attacker))
	{
		return;
	}

	int victim = GetClientOfUserId(event.GetInt("userid"));
	if (victim > 0)
	{
		if (GetClientTeam(victim) != TEAM_INFECTED)
		{
			return;
		}
	}
	else
	{
		// Commons are handled by infected_death; only count witches here.
		int ent = event.GetInt("entityid");
		char cls[32];
		if (ent <= MaxClients || !IsValidEntity(ent)
			|| !GetEntityClassname(ent, cls, sizeof(cls)) || !StrEqual(cls, "witch"))
		{
			return;
		}
	}

	char weapon[64];
	event.GetString("weapon", weapon, sizeof(weapon));
	if (IsSharpshooterWeapon(weapon))
	{
		AddStat(attacker, view_as<int>(Perk_Sharpshooter), 1, true);
	}
}

// Common infected.
public void Event_InfectedDeath(Event event, const char[] name, bool dontBroadcast)
{
	if (!event.GetBool("headshot"))
	{
		return;
	}

	int attacker = GetClientOfUserId(event.GetInt("attacker"));
	if (!IsEarningSurvivor(attacker))
	{
		return;
	}

	// Avoid double counting witches (handled in player_death).
	int ent = event.GetInt("infected_id");
	if (ent > MaxClients && IsValidEntity(ent))
	{
		char cls[32];
		GetEntityClassname(ent, cls, sizeof(cls));
		if (StrEqual(cls, "witch"))
		{
			return;
		}
	}

	bool sharp = IsSharpshooterWeaponId(event.GetInt("weapon_id"));
	if (!sharp && event.GetInt("weapon_id") == 0)
	{
		char weapon[64];
		GetClientWeapon(attacker, weapon, sizeof(weapon));
		sharp = IsSharpshooterWeapon(weapon);
	}

	if (sharp)
	{
		AddStat(attacker, view_as<int>(Perk_Sharpshooter), 1, true);
	}
}

// =====================================================================
// Medic
// =====================================================================

public void Event_HealSuccess(Event event, const char[] name, bool dontBroadcast)
{
	int healer = GetClientOfUserId(event.GetInt("userid"));
	int subject = GetClientOfUserId(event.GetInt("subject"));
	if (healer == subject || !IsEarningSurvivor(healer))
	{
		return; // self-heals don't count, like KF1
	}

	AddStat(healer, view_as<int>(Perk_Medic), event.GetInt("health_restored"), true);
}

public void Event_DefibUsed(Event event, const char[] name, bool dontBroadcast)
{
	int user = GetClientOfUserId(event.GetInt("userid"));
	if (IsEarningSurvivor(user))
	{
		AddStat(user, view_as<int>(Perk_Medic), g_iPointsDefibUsed, true);
	}
}

public void Event_WeaponGiven(Event event, const char[] name, bool dontBroadcast)
{
	int giver = GetClientOfUserId(event.GetInt("giver"));
	int receiver = GetClientOfUserId(event.GetInt("userid"));
	if (giver == receiver || !IsEarningSurvivor(giver))
	{
		return;
	}

	int points;
	switch (event.GetInt("weapon"))
	{
		case WEPID_PAIN_PILLS:		points = g_iPointsPillsGiven;
		case WEPID_ADRENALINE:		points = g_iPointsAdrenalineGiven;
		case WEPID_DEFIBRILLATOR:	points = g_iPointsDefibGiven;
		case WEPID_FIRST_AID_KIT:	points = g_iPointsMedkitGiven;
	}

	AddStat(giver, view_as<int>(Perk_Medic), points, true);
}

// =====================================================================
// Rounds & perk selection
// =====================================================================

public void Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
	g_bLeftStartArea = false;
	for (int i = 1; i <= MaxClients; i++)
	{
		g_bChangedThisRound[i] = false;
		g_iBiledBy[i] = 0;
	}
}

public void Event_LeftStartArea(Event event, const char[] name, bool dontBroadcast)
{
	g_bLeftStartArea = true;
}

public void Event_SaveAll(Event event, const char[] name, bool dontBroadcast)
{
	SaveAll();
}

bool CanChangePerk(int client)
{
	return g_cvChangeAnytime.BoolValue || !g_bLeftStartArea || !g_bChangedThisRound[client];
}

void SelectPerk(int client, int perk)
{
	if (perk < 0 || perk >= SURVIVOR_PERK_COUNT || perk == g_iSelected[client])
	{
		return;
	}

	if (!CanChangePerk(client))
	{
		PrintToChat(client, "%s You already changed perk this round. Wait for the next round.", CHAT_TAG);
		return;
	}

	if (g_bLeftStartArea)
	{
		g_bChangedThisRound[client] = true;
	}

	g_iSelected[client] = perk;
	g_bDirty[client] = true;
	PrintToChat(client, "%s Selected \x05%s\x01 (level \x04%d\x01).", CHAT_TAG, g_sPerkName[perk], g_iLevel[client][perk]);

	Call_StartForward(g_fwdSelected);
	Call_PushCell(client);
	Call_PushCell(perk);
	Call_Finish();
}

// =====================================================================
// Commands & menu
// =====================================================================

public Action Cmd_Perk(int client, int args)
{
	if (client == 0)
	{
		ReplyToCommand(client, "[KF] This command is for players only.");
		return Plugin_Handled;
	}

	if (!g_bLoaded[client])
	{
		PrintToChat(client, "%s Your perk data hasn't loaded yet.", CHAT_TAG);
		return Plugin_Handled;
	}

	ShowPerkMenu(client);
	return Plugin_Handled;
}

void FormatProgress(int client, int perk, char[] buffer, int maxlen)
{
	char cur[16], next[16];
	FormatNumber(g_iStat[client][perk], cur, sizeof(cur));

	int level = g_iLevel[client][perk];
	if (level >= g_iLevelCount[perk])
	{
		Format(buffer, maxlen, "%s (MAX)", cur);
	}
	else
	{
		FormatNumber(g_iThreshold[perk][level], next, sizeof(next));
		Format(buffer, maxlen, "%s / %s", cur, next);
	}

	// Second requirement, e.g. "| boomed 12 / 200"
	if (g_iReqStat[perk] != -1)
	{
		FormatNumber(g_iNamedStat[client][g_iReqStat[perk]], cur, sizeof(cur));
		if (level >= g_iReqLevelCount[perk])
		{
			Format(buffer, maxlen, "%s | %s %s (MAX)", buffer, g_sReqLabel[perk], cur);
		}
		else
		{
			FormatNumber(g_iReqThreshold[perk][level], next, sizeof(next));
			Format(buffer, maxlen, "%s | %s %s / %s", buffer, g_sReqLabel[perk], cur, next);
		}
	}
}

// "pounce 1,234 + claw 56" (+ extra stat if the class has one)
void FormatBreakdown(int client, int perk, char[] buffer, int maxlen)
{
	int idx = perk - FIRST_INFECTED_PERK;
	char a[16], b[16];
	FormatNumber(g_iNamedStat[client][g_iInfMainStat[idx]], a, sizeof(a));
	FormatNumber(g_iNamedStat[client][g_iInfAltStat[idx]], b, sizeof(b));
	Format(buffer, maxlen, "%s %s + %s %s", g_sInfMainLabel[idx], a, g_sInfAltLabel[idx], b);

	int extra = g_iInfExtraStat[idx];
	if (extra != -1)
	{
		FormatNumber(g_iNamedStat[client][extra], a, sizeof(a));
		Format(buffer, maxlen, "%s + hittable %s", buffer, a);
	}
}

void ShowPerkMenu(int client)
{
	if (GetClientTeam(client) == TEAM_INFECTED)
	{
		ShowInfectedPerkMenu(client);
		return;
	}

	Menu menu = new Menu(PerkMenuHandler);
	menu.SetTitle("Killing Floor Perks\nSelected: %s\n ", g_sPerkName[g_iSelected[client]]);

	char info[4], item[128], progress[96];
	for (int p = 0; p < SURVIVOR_PERK_COUNT; p++)
	{
		IntToString(p, info, sizeof(info));
		FormatProgress(client, p, progress, sizeof(progress));
		Format(item, sizeof(item), "%s%s - Lv %d  [%s]",
			p == g_iSelected[client] ? "> " : "", g_sPerkName[p], g_iLevel[client][p], progress);
		menu.AddItem(info, item);
	}

	menu.Display(client, MENU_TIME_FOREVER);
}

// Infected perk = the class you spawned as, so this menu is read-only.
void ShowInfectedPerkMenu(int client)
{
	int current = GetClientInfectedPerk(client);

	Menu menu = new Menu(PerkMenuHandler);
	menu.SetTitle("Infected Perks\nCurrent: %s (your class)\n ", current != -1 ? g_sPerkName[current] : "none");

	char item[160], progress[96];
	for (int p = FIRST_INFECTED_PERK; p < PERK_COUNT; p++)
	{
		FormatProgress(client, p, progress, sizeof(progress));
		Format(item, sizeof(item), "%s%s - Lv %d  [%s]",
			p == current ? "> " : "", g_sPerkName[p], g_iLevel[client][p], progress);
		menu.AddItem("", item, ITEMDRAW_DISABLED);
	}

	menu.Display(client, MENU_TIME_FOREVER);
}

public int PerkMenuHandler(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_Select)
	{
		char info[4];
		menu.GetItem(param2, info, sizeof(info));
		SelectPerk(param1, StringToInt(info));
		if (IsClientInGame(param1))
		{
			ShowPerkMenu(param1);
		}
	}
	else if (action == MenuAction_End)
	{
		delete menu;
	}
	return 0;
}

public Action Cmd_PerkStats(int client, int args)
{
	int target = client;
	if (args >= 1)
	{
		char arg[64];
		GetCmdArg(1, arg, sizeof(arg));
		target = FindTarget(client, arg, true, false);
		if (target == -1)
		{
			return Plugin_Handled;
		}
	}

	if (target == 0)
	{
		ReplyToCommand(client, "[KF] Usage: sm_perkstats <target>");
		return Plugin_Handled;
	}

	if (!g_bLoaded[target])
	{
		ReplyToCommand(client, "[KF] %N's perk data hasn't loaded yet.", target);
		return Plugin_Handled;
	}

	char progress[96], breakdown[128];
	ReplyToCommand(client, "[KF] Survivor perks for %N (selected: %s)", target, g_sPerkName[g_iSelected[target]]);
	for (int p = 0; p < SURVIVOR_PERK_COUNT; p++)
	{
		FormatProgress(target, p, progress, sizeof(progress));
		ReplyToCommand(client, "  %s: level %d  [%s]", g_sPerkName[p], g_iLevel[target][p], progress);
	}

	ReplyToCommand(client, "[KF] Infected perks for %N", target);
	for (int p = FIRST_INFECTED_PERK; p < PERK_COUNT; p++)
	{
		FormatProgress(target, p, progress, sizeof(progress));
		FormatBreakdown(target, p, breakdown, sizeof(breakdown));
		ReplyToCommand(client, "  %s: level %d  [%s]  (%s)", g_sPerkName[p], g_iLevel[target][p], progress, breakdown);
	}
	return Plugin_Handled;
}

public Action Cmd_KFStats(int client, int args)
{
	int target = client;
	if (args >= 1)
	{
		char arg[64];
		GetCmdArg(1, arg, sizeof(arg));
		target = FindTarget(client, arg, true, false);
		if (target == -1)
		{
			return Plugin_Handled;
		}
	}

	if (target == 0)
	{
		ReplyToCommand(client, "[KF] Usage: sm_kfstats <target>");
		return Plugin_Handled;
	}

	if (!g_bLoaded[target])
	{
		ReplyToCommand(client, "[KF] %N's data hasn't loaded yet.", target);
		return Plugin_Handled;
	}

	char value[16];
	ReplyToCommand(client, "[KF] Statistics for %N", target);
	for (int s = 0; s < STAT_COUNT; s++)
	{
		FormatNumber(g_iNamedStat[target][s], value, sizeof(value));
		ReplyToCommand(client, "  %s: %s", g_sStatNames[s], value);
	}
	return Plugin_Handled;
}

int FindPerkByName(const char[] name)
{
	if (IsCharNumeric(name[0]))
	{
		int index = StringToInt(name);
		return (index >= 0 && index < PERK_COUNT) ? index : -1;
	}

	for (int p = 0; p < PERK_COUNT; p++)
	{
		if (StrContains(g_sPerkKeys[p], name, false) == 0 || StrContains(g_sPerkName[p], name, false) == 0)
		{
			return p;
		}
	}
	return -1;
}

public Action Cmd_SetStat(int client, int args)
{
	if (args < 3)
	{
		ReplyToCommand(client, "[KF] Usage: sm_kf_setstat <target> <perk name, 0-%d, or stat name> <value>", PERK_COUNT - 1);
		return Plugin_Handled;
	}

	char arg[64];
	GetCmdArg(1, arg, sizeof(arg));
	int target = FindTarget(client, arg, true, false);
	if (target == -1)
	{
		return Plugin_Handled;
	}

	if (!g_bLoaded[target])
	{
		ReplyToCommand(client, "[KF] %N's perk data hasn't loaded yet.", target);
		return Plugin_Handled;
	}

	GetCmdArg(2, arg, sizeof(arg));

	// Exact named stat first (e.g. boomer_boomed), then perk name/prefix.
	int stat = FindStatByName(arg);
	if (stat != -1)
	{
		GetCmdArg(3, arg, sizeof(arg));
		SetNamedStat(target, stat, StringToInt(arg));
		ReplyToCommand(client, "[KF] Set %N's %s to %d.", target, g_sStatNames[stat], g_iNamedStat[target][stat]);
		return Plugin_Handled;
	}

	int perk = FindPerkByName(arg);
	if (perk == -1)
	{
		ReplyToCommand(client, "[KF] Unknown perk or stat \"%s\".", arg);
		return Plugin_Handled;
	}

	GetCmdArg(3, arg, sizeof(arg));
	SetStat(target, perk, StringToInt(arg));
	ReplyToCommand(client, "[KF] Set %N's %s stat to %d (level %d).", target, g_sPerkName[perk], g_iStat[target][perk], g_iLevel[target][perk]);
	return Plugin_Handled;
}

public Action Cmd_Reload(int client, int args)
{
	LoadPerkConfig();
	ReplyToCommand(client, "[KF] Reloaded kf_perks.cfg.");
	return Plugin_Handled;
}

// 1234567 -> "1,234,567"
void FormatNumber(int value, char[] buffer, int maxlen)
{
	char raw[16];
	IntToString(value, raw, sizeof(raw));

	int len = strlen(raw);
	int start = (raw[0] == '-') ? 1 : 0;
	int pos = 0;
	for (int i = 0; i < len && pos < maxlen - 1; i++)
	{
		if (i > start && (len - i) % 3 == 0)
		{
			buffer[pos++] = ',';
		}
		buffer[pos++] = raw[i];
	}
	buffer[pos] = '\0';
}

// =====================================================================
// Database
// =====================================================================

void ConnectDatabase()
{
	char config[32];
	strcopy(config, sizeof(config), SQL_CheckConfig("killingfloor") ? "killingfloor" : "storage-local");
	Database.Connect(OnDatabaseConnected, config);
}

public void OnDatabaseConnected(Database db, const char[] error, any data)
{
	if (db == null)
	{
		LogError("Database connection failed: %s", error);
		return;
	}

	g_hDB = db;

	char driver[16];
	g_hDB.Driver.GetIdentifier(driver, sizeof(driver));
	if (StrEqual(driver, "mysql"))
	{
		g_hDB.SetCharset("utf8mb4");
	}

	Transaction txn = new Transaction();
	txn.AddQuery("CREATE TABLE IF NOT EXISTS kf_players ("
		... "steamid VARCHAR(32) NOT NULL PRIMARY KEY, "
		... "name VARCHAR(128) NOT NULL DEFAULT '', "
		... "selected_perk INT NOT NULL DEFAULT 0, "
		... "last_seen INT NOT NULL DEFAULT 0)");
	txn.AddQuery("CREATE TABLE IF NOT EXISTS kf_perk_stats ("
		... "steamid VARCHAR(32) NOT NULL, "
		... "perk INT NOT NULL, "
		... "stat BIGINT NOT NULL DEFAULT 0, "
		... "PRIMARY KEY (steamid, perk))");
	// Named statistics, keyed by name so new stats never need a migration.
	txn.AddQuery("CREATE TABLE IF NOT EXISTS kf_stats ("
		... "steamid VARCHAR(32) NOT NULL, "
		... "stat VARCHAR(48) NOT NULL, "
		... "value BIGINT NOT NULL DEFAULT 0, "
		... "PRIMARY KEY (steamid, stat))");
	g_hDB.Execute(txn, OnTablesReady, OnTxnFailed);
}

public void OnTablesReady(Database db, any data, int numQueries, DBResultSet[] results, any[] queryData)
{
	// Load anyone who joined before the database was ready (or on late load).
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && !IsFakeClient(i) && IsClientAuthorized(i) && !g_bLoaded[i])
		{
			LoadClient(i);
		}
	}
}

public void OnTxnFailed(Database db, any data, int numQueries, const char[] error, int failIndex, any[] queryData)
{
	LogError("Database transaction failed (query %d): %s", failIndex, error);
}

void LoadClient(int client)
{
	if (g_hDB == null)
	{
		return; // loaded once the connection is ready
	}

	if (!GetClientAuthId(client, AuthId_Steam2, g_sAuth[client], sizeof(g_sAuth[])))
	{
		LogError("Could not get the SteamID for %N; progress won't be tracked.", client);
		return;
	}

	char escaped[80], query[256];
	g_hDB.Escape(g_sAuth[client], escaped, sizeof(escaped));

	Transaction txn = new Transaction();
	FormatEx(query, sizeof(query), "SELECT selected_perk FROM kf_players WHERE steamid = '%s'", escaped);
	txn.AddQuery(query);
	FormatEx(query, sizeof(query), "SELECT perk, stat FROM kf_perk_stats WHERE steamid = '%s'", escaped);
	txn.AddQuery(query);
	FormatEx(query, sizeof(query), "SELECT stat, value FROM kf_stats WHERE steamid = '%s'", escaped);
	txn.AddQuery(query);
	g_hDB.Execute(txn, OnClientLoaded, OnTxnFailed, GetClientUserId(client));
}

public void OnClientLoaded(Database db, any userid, int numQueries, DBResultSet[] results, any[] queryData)
{
	int client = GetClientOfUserId(userid);
	if (client == 0 || g_bLoaded[client])
	{
		return; // left before the data arrived
	}

	if (results[0].FetchRow())
	{
		int perk = results[0].FetchInt(0);
		if (perk >= 0 && perk < SURVIVOR_PERK_COUNT)
		{
			g_iSelected[client] = perk;
		}
	}

	while (results[1].FetchRow())
	{
		int perk = results[1].FetchInt(0);
		if (perk >= 0 && perk < PERK_COUNT)
		{
			g_iStat[client][perk] = results[1].FetchInt(1);
		}
	}

	// Unknown stat names (from a newer version) are left alone in the database.
	char statName[64];
	while (results[2].FetchRow())
	{
		results[2].FetchString(0, statName, sizeof(statName));
		int stat = FindStatByName(statName);
		if (stat != -1)
		{
			g_iNamedStat[client][stat] = results[2].FetchInt(1);
		}
	}

	for (int p = 0; p < PERK_COUNT; p++)
	{
		g_iLevel[client][p] = CalcPerkLevel(client, p);
	}

	g_bLoaded[client] = true;
	g_bDirty[client] = false;
	for (int s = 0; s < STAT_COUNT; s++)
	{
		g_bNamedDirty[client][s] = false;
	}

	Call_StartForward(g_fwdSelected);
	Call_PushCell(client);
	Call_PushCell(g_iSelected[client]);
	Call_Finish();

	int sel = g_iSelected[client];
	PrintToChat(client, "%s Perk: \x05%s\x01 level \x04%d\x01. Type \x05!perk\x01 to view or change perks.",
		CHAT_TAG, g_sPerkName[sel], g_iLevel[client][sel]);
}

void SaveClient(int client)
{
	if (g_hDB == null || !g_bLoaded[client] || !g_bDirty[client] || g_sAuth[client][0] == '\0')
	{
		return;
	}

	char escAuth[80], name[MAX_NAME_LENGTH], escName[MAX_NAME_LENGTH * 2 + 1], query[512];
	g_hDB.Escape(g_sAuth[client], escAuth, sizeof(escAuth));
	GetClientName(client, name, sizeof(name));
	g_hDB.Escape(name, escName, sizeof(escName));

	// REPLACE INTO works on both SQLite and MySQL.
	Transaction txn = new Transaction();
	FormatEx(query, sizeof(query),
		"REPLACE INTO kf_players (steamid, name, selected_perk, last_seen) VALUES ('%s', '%s', %d, %d)",
		escAuth, escName, g_iSelected[client], GetTime());
	txn.AddQuery(query);

	for (int p = 0; p < PERK_COUNT; p++)
	{
		FormatEx(query, sizeof(query),
			"REPLACE INTO kf_perk_stats (steamid, perk, stat) VALUES ('%s', %d, %d)",
			escAuth, p, g_iStat[client][p]);
		txn.AddQuery(query);
	}

	for (int s = 0; s < STAT_COUNT; s++)
	{
		if (!g_bNamedDirty[client][s])
		{
			continue;
		}
		FormatEx(query, sizeof(query),
			"REPLACE INTO kf_stats (steamid, stat, value) VALUES ('%s', '%s', %d)",
			escAuth, g_sStatNames[s], g_iNamedStat[client][s]);
		txn.AddQuery(query);
		g_bNamedDirty[client][s] = false;
	}

	g_hDB.Execute(txn, _, OnTxnFailed);
	g_bDirty[client] = false;
}

void SaveAll()
{
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i))
		{
			SaveClient(i);
		}
	}
}

// =====================================================================
// Natives
// =====================================================================

int GetNativeClient(int param)
{
	int client = GetNativeCell(param);
	if (!IsValidClient(client))
	{
		ThrowNativeError(SP_ERROR_NATIVE, "Invalid client index %d", client);
	}
	return client;
}

int GetNativePerk(int param)
{
	int perk = GetNativeCell(param);
	if (perk < 0 || perk >= PERK_COUNT)
	{
		ThrowNativeError(SP_ERROR_NATIVE, "Invalid perk %d", perk);
	}
	return perk;
}

public any Native_GetClientPerk(Handle plugin, int numParams)
{
	int client = GetNativeClient(1);
	return g_bLoaded[client] ? g_iSelected[client] : view_as<int>(Perk_None);
}

public any Native_GetPerkLevel(Handle plugin, int numParams)
{
	int client = GetNativeClient(1);
	return g_iLevel[client][GetNativePerk(2)];
}

public any Native_GetPerkStat(Handle plugin, int numParams)
{
	int client = GetNativeClient(1);
	return g_iStat[client][GetNativePerk(2)];
}

public any Native_AddPerkStat(Handle plugin, int numParams)
{
	int client = GetNativeClient(1);
	int perk = GetNativePerk(2);
	if (!g_bLoaded[client])
	{
		return false;
	}
	AddStat(client, perk, GetNativeCell(3), false);
	return true;
}

public any Native_IsClientLoaded(Handle plugin, int numParams)
{
	return g_bLoaded[GetNativeClient(1)];
}

public any Native_GetInfectedPerk(Handle plugin, int numParams)
{
	int perk = GetClientInfectedPerk(GetNativeClient(1));
	return perk != -1 ? perk : view_as<int>(Perk_None);
}

public any Native_GetBoomedCount(Handle plugin, int numParams)
{
	return g_iNamedStat[GetNativeClient(1)][Stat_BoomerBoomed];
}

public any Native_GetStat(Handle plugin, int numParams)
{
	int client = GetNativeClient(1);
	char name[64];
	GetNativeString(2, name, sizeof(name));
	int stat = FindStatByName(name);
	return stat != -1 ? g_iNamedStat[client][stat] : 0;
}

public any Native_AddStat(Handle plugin, int numParams)
{
	int client = GetNativeClient(1);
	char name[64];
	GetNativeString(2, name, sizeof(name));
	int stat = FindStatByName(name);
	if (stat == -1 || !g_bLoaded[client])
	{
		return false;
	}
	AddNamedStat(client, stat, GetNativeCell(3));
	return true;
}
