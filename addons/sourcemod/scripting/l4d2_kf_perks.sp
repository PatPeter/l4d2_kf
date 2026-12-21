/**
 * Killing Floor Perks for Left 4 Dead 2 (v1: experience system)
 *
 * Brings Killing Floor 1's perk progression to L4D2. Like KF1, every perk's
 * stat accumulates all the time, whichever perk is selected:
 *
 *   Field Medic        HP healed on teammates, defibs, passing pills/adrenaline,
 *                      AND saves (freeing pinned teammates + revives + ledge saves)
 *   Support Specialist damage with shotguns
 *   Commando           damage with SMGs/rifles, AND witch kills with them
 *   Sharpshooter       headshot KILLS with any gun
 *   Berserker          damage with melee weapons/chainsaw
 *   Firebug            fire damage (molotov, gas can, fireworks, incendiary ammo)
 *   Demolitions        explosive damage (pipe bomb, propane, oxygen, grenade launcher, explosive ammo)
 *   Survivalist        kills of commons, each special infected class and witches
 *   Gunslinger         damage with pistols/dual pistols/magnum, AND headshot hits with them
 *
 * Infected perks are the class you spawned as (no selection). They level from
 * damage dealt to survivors: main attack (ability) + right click (claw/rock).
 * The Boomer levels from bile-assist damage (commons hitting survivors it
 * biled) + claw damage, AND a number of survivors boomed.
 *
 * The plugin doubles as a statistics plugin: per-weapon, per-source and
 * per-attack breakdowns are saved as named stats in kf_stats (see g_sStatNames).
 *
 * Match results are named stats too: versus map/campaign wins and losses,
 * scavenge round/match wins and losses, coop map/campaign wins. Each versus or
 * scavenge half also updates hidden, admin-only ratings (kf_ratings, one per
 * mode and side: sm_kf_rating / sm_kf_ratingtop). See "Match results and hidden
 * ratings" below. Match results and ratings need left4dhooks.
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
#undef REQUIRE_PLUGIN
#include <left4dhooks>

#define PLUGIN_VERSION		"2.3"

#define PERK_COUNT			16
#define SURVIVOR_PERK_COUNT	9
#define FIRST_INFECTED_PERK	9
#define MAX_LEVELS			10
#define MAX_EDICTS			2049

#define TEAM_SURVIVOR		2
#define TEAM_INFECTED		3

#define UPGRADE_INCENDIARY	(1 << 0)
#define UPGRADE_EXPLOSIVE	(1 << 1)
#define UPGRADED_SHOT_WINDOW	0.2
#define SAVE_DEDUPE_WINDOW		0.5
#define HITGROUP_HEAD			1

// L4D2 weapon IDs (used by weapon_given / infected_death)
#define WEPID_PISTOL			1
#define WEPID_SMG				2
#define WEPID_PUMPSHOTGUN		3
#define WEPID_AUTOSHOTGUN		4
#define WEPID_RIFLE				5
#define WEPID_HUNTING_RIFLE		6
#define WEPID_SMG_SILENCED		7
#define WEPID_SHOTGUN_CHROME	8
#define WEPID_RIFLE_DESERT		9
#define WEPID_SNIPER_MILITARY	10
#define WEPID_SHOTGUN_SPAS		11
#define WEPID_FIRST_AID_KIT		12
#define WEPID_PAIN_PILLS		15
#define WEPID_ADRENALINE		23
#define WEPID_DEFIBRILLATOR		24
#define WEPID_RIFLE_AK47		26
#define WEPID_PISTOL_MAGNUM		32
#define WEPID_SMG_MP5			33
#define WEPID_RIFLE_SG552		34
#define WEPID_SNIPER_AWP		35
#define WEPID_SNIPER_SCOUT		36
#define WEPID_RIFLE_M60			37

// Gun classes for the Sharpshooter breakdown
#define GUN_NONE		-1
#define GUN_PISTOL		0
#define GUN_SMG			1
#define GUN_RIFLE		2
#define GUN_SHOTGUN		3
#define GUN_SNIPER		4

// m_zombieClass values
#define ZC_SMOKER	1
#define ZC_BOOMER	2
#define ZC_HUNTER	3
#define ZC_SPITTER	4
#define ZC_JOCKEY	5
#define ZC_CHARGER	6
#define ZC_TANK		8

#define CHAT_TAG			"\x04[KF]\x01"

// Values for kf_announce (same as l4d2_finale_bonus's finale_escape_bonus_catchup_display,
// except 2 = the leveling player's team instead of the losing team).
#define ANNOUNCE_NONE				0	// nowhere
#define ANNOUNCE_CHAT				1	// all chat
#define ANNOUNCE_TEAM				2	// the player's team's chat, everyone else's console
#define ANNOUNCE_CONSOLE			3	// client consoles only
#define ANNOUNCE_CHAT_AND_CONSOLE	4	// all chat + client consoles
#define ANNOUNCE_FLAG				5	// admin flag letter(s): chat + console to holders only

// !top10
#define TOP_RANKS			10		// show every player ranked this or better
#define TOP_COOLDOWN		3.0		// seconds between queries per player
#define TOP_PANEL_TIME		20		// seconds the panel stays up
#define TOP_NAME_LEN		20		// name characters shown in the panel

static const char g_sPerkKeys[PERK_COUNT][] =
{
	"medic", "support", "commando", "sharpshooter", "berserker", "firebug", "demolitions",
	"survivalist", "gunslinger",
	"smoker", "boomer", "hunter", "spitter", "jockey", "charger", "tank"
};

static const char g_sDefaultNames[PERK_COUNT][] =
{
	"Field Medic", "Support Specialist", "Commando", "Sharpshooter", "Berserker", "Firebug", "Demolitions",
	"Survivalist", "Gunslinger",
	"Smoker", "Boomer", "Hunter", "Spitter", "Jockey", "Charger", "Tank"
};

// Killing Floor 1 vanilla level 1-6 requirements. Infected perks reuse KF1
// ladders scaled to infected damage (~25 per life): Charger/Tank = Support
// welding ladder, the rest = Field Medic ladder.
static const int g_iDefaultThresholds[PERK_COUNT][6] =
{
	{ 250, 750, 4000, 12000, 25000, 100000 },					// Medic: HP healed
	{ 25000, 100000, 500000, 1500000, 3500000, 5500000 },		// Support: shotgun damage
	{ 25000, 100000, 500000, 1500000, 3500000, 5500000 },		// Commando: rifle damage
	{ 30, 100, 700, 2500, 5500, 8500 },						// Sharpshooter: headshot kills
	{ 25000, 100000, 500000, 1500000, 3500000, 5500000 },		// Berserker: melee damage
	{ 10000, 25000, 100000, 500000, 1500000, 3500000 },		// Firebug: fire damage
	{ 10000, 25000, 100000, 500000, 1500000, 3500000 },		// Demolitions: explosive damage
	{ 500, 2000, 10000, 53595, 75000, 107194 },		// Survivalist: kills (commons + SI + witches); level 4 = Zombie Genocidest (53,595), level 6 = 2 x Genocidest
	{ 10000, 25000, 100000, 500000, 1500000, 3500000 },		// Gunslinger: pistol damage (+ headshot hits)
	{ 250, 750, 4000, 12000, 25000, 100000 },			// Smoker: damage to survivors
	{ 250, 750, 4000, 12000, 25000, 100000 },			// Boomer: bile-assist + claw damage (+ boomed count)
	{ 250, 750, 4000, 12000, 25000, 100000 },			// Hunter: damage to survivors
	{ 250, 750, 4000, 12000, 25000, 100000 },			// Spitter: damage to survivors
	{ 250, 750, 4000, 12000, 25000, 100000 },			// Jockey: damage to survivors
	{ 2000, 7000, 35000, 120000, 250000, 370000 },			// Charger: damage to survivors
	{ 2000, 7000, 35000, 120000, 250000, 370000 }			// Tank: damage to survivors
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

	// Survivalist: kills
	Stat_KillsCommon,
	Stat_KillsSmoker,
	Stat_KillsBoomer,
	Stat_KillsHunter,
	Stat_KillsSpitter,
	Stat_KillsJockey,
	Stat_KillsCharger,
	Stat_KillsTank,
	Stat_KillsWitch,

	// Commando: second requirement
	Stat_CommandoWitchKills,

	// Gunslinger: second requirement
	Stat_GunslingerHeadshots,

	// Support: second requirement (door health repaired with bullets, KF1 welding points)
	Stat_SupportDoorRepair,

	// Medic: second requirement (total) and its breakdown
	Stat_MedicSaves,
	Stat_SavedFromSmoker,
	Stat_SavedFromHunter,
	Stat_SavedFromJockey,
	Stat_SavedFromCharger,
	Stat_Revives,
	Stat_LedgeSaves,

	// Medic point sources
	Stat_MedicHealHP,
	Stat_MedicDefibs,
	Stat_MedicPillsGiven,
	Stat_MedicAdrenGiven,
	Stat_MedicDefibGiven,
	Stat_MedicMedkitGiven,

	// Weapon damage (Support, Commando, Berserker, Gunslinger)
	Stat_DmgPumpShotgun,
	Stat_DmgShotgunChrome,
	Stat_DmgAutoShotgun,
	Stat_DmgShotgunSpas,
	Stat_DmgSmg,
	Stat_DmgSmgSilenced,
	Stat_DmgSmgMp5,
	Stat_DmgRifle,
	Stat_DmgRifleAk47,
	Stat_DmgRifleDesert,
	Stat_DmgRifleSg552,
	Stat_DmgRifleM60,
	Stat_DmgMelee,
	Stat_DmgChainsaw,
	Stat_DmgPistol,
	Stat_DmgDualPistols,
	Stat_DmgPistolMagnum,

	// Firebug sources
	Stat_FireInferno,
	Stat_FireFireworks,
	Stat_FireAfterburn,
	Stat_FireAmmo,

	// Demolitions sources
	Stat_DemoPipeBomb,
	Stat_DemoLauncher,
	Stat_DemoBarrel,
	Stat_DemoAmmo,

	// Survivor damage by victim type (all damage perks)
	Stat_DmgToCommon,
	Stat_DmgToSpecial,
	Stat_DmgToWitch,
	Stat_DmgToTank,

	// Sharpshooter: headshot kills by victim and by gun class
	Stat_HsKillsCommon,
	Stat_HsKillsSpecial,
	Stat_HsKillsWitch,
	Stat_HsKillsPistol,
	Stat_HsKillsSmg,
	Stat_HsKillsRifle,
	Stat_HsKillsShotgun,
	Stat_HsKillsSniper,

	// Match results (versus map/campaign, scavenge round/match, coop map/campaign)
	Stat_VsMapWins,
	Stat_VsMapLosses,
	Stat_VsCampaignWins,
	Stat_VsCampaignLosses,
	Stat_ScavRoundWins,
	Stat_ScavRoundLosses,
	Stat_ScavMatchWins,
	Stat_ScavMatchLosses,
	Stat_CoopMapWins,
	Stat_CoopCampaignWins,

	// Survivor performance
	Stat_SurvivorDmgTaken,
	Stat_SurvivorIncaps,
	Stat_SurvivorDeaths,
	Stat_ScavCansPoured,

	// Infected lives per class
	Stat_LivesSmoker,
	Stat_LivesBoomer,
	Stat_LivesHunter,
	Stat_LivesSpitter,
	Stat_LivesJockey,
	Stat_LivesCharger,
	Stat_LivesTank,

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
	"tank_punch_dmg", "tank_rock_dmg", "tank_hittable_dmg",

	"kills_common", "kills_smoker", "kills_boomer", "kills_hunter", "kills_spitter",
	"kills_jockey", "kills_charger", "kills_tank", "kills_witch",

	"commando_witch_kills",

	"gunslinger_headshots",

	"support_door_repair",

	"medic_saves", "saved_from_smoker", "saved_from_hunter", "saved_from_jockey", "saved_from_charger",
	"revives", "ledge_saves",

	"medic_heal_hp", "medic_defibs", "medic_pills_given", "medic_adren_given", "medic_defib_given", "medic_medkit_given",

	"dmg_pumpshotgun", "dmg_shotgun_chrome", "dmg_autoshotgun", "dmg_shotgun_spas",
	"dmg_smg", "dmg_smg_silenced", "dmg_smg_mp5",
	"dmg_rifle", "dmg_rifle_ak47", "dmg_rifle_desert", "dmg_rifle_sg552", "dmg_rifle_m60",
	"dmg_melee", "dmg_chainsaw", "dmg_pistol", "dmg_dual_pistols", "dmg_pistol_magnum",

	"fire_inferno_dmg", "fire_fireworks_dmg", "fire_afterburn_dmg", "fire_ammo_dmg",
	"demo_pipebomb_dmg", "demo_launcher_dmg", "demo_barrel_dmg", "demo_ammo_dmg",

	"dmg_to_common", "dmg_to_special", "dmg_to_witch", "dmg_to_tank",

	"hs_kills_common", "hs_kills_special", "hs_kills_witch",
	"hs_kills_pistol", "hs_kills_smg", "hs_kills_rifle", "hs_kills_shotgun", "hs_kills_sniper",

	"vs_map_wins", "vs_map_losses", "vs_campaign_wins", "vs_campaign_losses",
	"scav_round_wins", "scav_round_losses", "scav_match_wins", "scav_match_losses",
	"coop_map_wins", "coop_campaign_wins",

	"survivor_dmg_taken", "survivor_incaps", "survivor_deaths", "scav_cans_poured",

	"lives_smoker", "lives_boomer", "lives_hunter", "lives_spitter", "lives_jockey", "lives_charger", "lives_tank"
};

// Lives stat per infected perk (index - FIRST_INFECTED_PERK)
static const int g_iLivesStat[7] = { Stat_LivesSmoker, Stat_LivesBoomer, Stat_LivesHunter, Stat_LivesSpitter, Stat_LivesJockey, Stat_LivesCharger, Stat_LivesTank };

// Survivalist kill stat per infected perk (index - FIRST_INFECTED_PERK)
static const int g_iKillStat[7] = { Stat_KillsSmoker, Stat_KillsBoomer, Stat_KillsHunter, Stat_KillsSpitter, Stat_KillsJockey, Stat_KillsCharger, Stat_KillsTank };

// Sharpshooter headshot-kill stat per GUN_* class
static const int g_iHsGunStat[5] = { Stat_HsKillsPistol, Stat_HsKillsSmg, Stat_HsKillsRifle, Stat_HsKillsShotgun, Stat_HsKillsSniper };

// Per infected perk (index - FIRST_INFECTED_PERK): main attack, right click, extra (-1 = none)
static const int g_iInfMainStat[7] =  { Stat_SmokerTongue, Stat_BoomerBile, Stat_HunterPounce, Stat_SpitterAcid, Stat_JockeyRide, Stat_ChargerCharge, Stat_TankPunch };
static const int g_iInfAltStat[7] =   { Stat_SmokerClaw, Stat_BoomerClaw, Stat_HunterClaw, Stat_SpitterClaw, Stat_JockeyClaw, Stat_ChargerClaw, Stat_TankRock };
static const int g_iInfExtraStat[7] = { -1, -1, -1, -1, -1, -1, Stat_TankHittable };
static const char g_sInfMainLabel[7][] = { "tongue", "bile assist", "pounce", "acid", "ride", "charge", "punch" };
static const char g_sInfAltLabel[7][] =  { "claw", "claw", "claw", "claw", "claw", "claw", "rock" };

// Second requirements
static const int g_iDefaultBoomedThresholds[6] = { 30, 100, 350, 1200, 2400, 3600 };			// Boomer: survivors boomed (KF1 Commando Stalker-kill ladder)
static const int g_iDefaultSavesThresholds[6] = { 20, 100, 500, 1500, 3000, 5000 };			// Medic: pin saves + revives + ledge saves
static const int g_iDefaultHeadshotThresholds[6] = { 30, 100, 700, 2500, 5500, 8500 };		// Gunslinger: headshot hits
static const int g_iDefaultWitchThresholds[6] = { 3, 10, 35, 120, 240, 360 };				// Commando: witch kills with SMGs/rifles (KF1 Stalkers / 10)
static const int g_iDefaultRepairThresholds[6] = { 2000, 7000, 35000, 120000, 250000, 370000 };	// Support: door HP repaired (KF1 welding points)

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

// ---- Medic saves ----
int g_iPinVictim[MAXPLAYERS + 1];		// userid of the survivor this SI was pinning at its last damage (0 = none)
float g_fLastSaveTime[MAXPLAYERS + 1];	// per pinned survivor, so one rescue isn't credited twice

// ---- Match results & hidden ratings ----
#define MODE_NONE			0
#define MODE_COOP			1
#define MODE_VERSUS			2
#define MODE_SCAVENGE		3

#define SIDE_SURVIVOR		0
#define SIDE_INFECTED		1

#define PARTICIPATION_MIN	0.25	// share of a half on a side to count for it
#define HALF_MIN_SECONDS	60.0	// shorter halves (restarts) are ignored

// Rating keys: (mode == scavenge ? 2 : 0) + side
#define RATING_COUNT		4
#define RATING_START		1500.0
#define RATING_BOT			1500.0	// bots and not-yet-loaded players in a side's average
#define RATING_K_NEW		40.0	// K for the first RATING_NEW_HALVES halves of a rating
#define RATING_K			20.0
#define RATING_NEW_HALVES	20
#define PERF_EPSILON		1.0

// Survivor performance weights per named stat (others count 0)
#define PERF_DMG_SPECIAL	1.0		// dmg_to_special, dmg_to_tank, dmg_to_witch
#define PERF_DMG_COMMON		0.25
#define PERF_SAVE			100.0	// medic_saves (pin saves, revives, ledge saves)
#define PERF_HEAL_HP		1.0
#define PERF_DEFIB			50.0
#define PERF_DMG_TAKEN		-0.5
#define PERF_CAN			200.0	// scav_cans_poured

static const char g_sRatingKeys[RATING_COUNT][] = { "vs_surv", "vs_inf", "scav_surv", "scav_inf" };

// Average damage per life per infected class until enough lives are recorded (rough guesses).
static const float g_fDefaultClassAvg[7] = { 15.0, 10.0, 25.0, 20.0, 20.0, 25.0, 1500.0 };
#define CLASS_AVG_MIN_LIVES		100
#define CLASS_AVG_MIN_LIVES_TANK	20

bool g_bL4DH;
bool g_bHalfLive;					// a versus/scavenge half is being played
int g_iHalfMode;
float g_fHalfStart;
float g_fSideTime[MAXPLAYERS + 1][2];	// seconds on each side this half
int g_iCurSide[MAXPLAYERS + 1];			// SIDE_*, -1 = neither
float g_fSideSince[MAXPLAYERS + 1];
int g_iMapTeam[MAXPLAYERS + 1];			// logical team (0 = A, 1 = B) played for this map / scavenge round, -1 = none

bool g_bVsSurvived;					// from L4D2_OnEndVersusModeRound
float g_fMaxFlow;
bool g_bCampBaseValid;
int g_iCampBase[2];					// campaign scores before this map
bool g_bMapResultPending;
int g_iMapWinner;					// logical team, -1 = tie
bool g_bCampaignPending;
int g_iCampaignWinner;

int g_iHalfCans;					// scavenge: cans poured this half
bool g_bScavBaseValid;
int g_iScavMatchBase[2];			// m_iScavengeMatchScore when the round started

float g_fRating[MAXPLAYERS + 1][RATING_COUNT];
int g_iRatingHalves[MAXPLAYERS + 1][RATING_COUNT];
bool g_bRatingDirty[MAXPLAYERS + 1];
float g_fHalfSurvPerf[MAXPLAYERS + 1];	// weighted survivor contribution this half
float g_fHalfInfPerf[MAXPLAYERS + 1];	// sum of damage / class average this half
int g_iHalfLives[MAXPLAYERS + 1];

float g_fSurvWeight[STAT_COUNT];
int g_iStatInfClass[STAT_COUNT];		// infected class (perk - FIRST_INFECTED_PERK) of a damage stat, -1 = none

int g_iClassDmg[7];					// server-wide damage and lives per class (kf_class_avg)
int g_iClassLives[7];
bool g_bClassLoaded;
bool g_bClassDirty;

ConVar g_cvRatingLog;
char g_sRatingLog[PLATFORM_MAX_PATH];

// ---- State ----
float g_fTop10Time[MAXPLAYERS + 1];	// engine time of the last !top10 query (cooldown)

bool g_bLateLoad;
bool g_bLeftStartArea;
Database g_hDB;
StringMap g_hWeaponPerk;	// weapon classname -> perk index (Sharpshooter entries mean "gun, no damage XP")
StringMap g_hWeaponStat;	// weapon classname -> Stat_Dmg* breakdown stat
StringMap g_hGunClass;		// weapon name without "weapon_" prefix -> GUN_* class
StringMap g_hStatIndex;		// named stat -> index
ConVar g_cvPillsDecay;

ConVar g_cvEnabled;
ConVar g_cvMultiplier;
ConVar g_cvSaveInterval;
ConVar g_cvChangeAnytime;
ConVar g_cvLevelUpSound;
ConVar g_cvDebug;
ConVar g_cvAnnounce;
ConVar g_cvRewards;

GlobalForward g_fwdLevelUp;
GlobalForward g_fwdSelected;
GlobalForward g_fwdListBonuses;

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
	CreateNative("KF_AreRewardsEnabled", Native_AreRewardsEnabled);
	CreateNative("KF_SelectPerk", Native_SelectPerk);
	CreateNative("KF_CanChangePerk", Native_CanChangePerk);
	CreateNative("KF_GetPerkName", Native_GetPerkName);
	CreateNative("KF_FormatPerkProgress", Native_FormatPerkProgress);
	CreateNative("KF_ListPerkBonuses", Native_ListPerkBonuses);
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
	g_cvAnnounce = CreateConVar("kf_announce", "3", "Where to show level-ups and the perk reminder when progress loads. 0 = nowhere, 1 = all chat, 2 = the player's team's chat + everyone else's console, 3 = client consoles only, 4 = all chat + client consoles, or an admin flag letter (e.g. a = reserved slot) = chat + console only to players with that flag (or root).");
	g_cvRewards = CreateConVar("kf_rewards_enabled", "1", "Master switch for perk rewards (spawn loadouts, Medic heal bonus...). 0 = perks only track progress.", _, true, 0.0, true, 1.0);
	g_cvRatingLog = CreateConVar("kf_rating_log", "1", "Log every hidden rating update to logs/kf_ratings.log.", _, true, 0.0, true, 1.0);
	AutoExecConfig(true, "l4d2_kf_perks");
	BuildPath(Path_SM, g_sRatingLog, sizeof(g_sRatingLog), "logs/kf_ratings.log");

	g_fwdLevelUp = new GlobalForward("KF_OnPerkLevelUp", ET_Ignore, Param_Cell, Param_Cell, Param_Cell);
	g_fwdSelected = new GlobalForward("KF_OnPerkSelected", ET_Ignore, Param_Cell, Param_Cell);
	g_fwdListBonuses = new GlobalForward("KF_OnListPerkBonuses", ET_Ignore, Param_Cell, Param_Cell, Param_Cell, Param_Cell);

	g_cvPillsDecay = FindConVar("pain_pills_decay_rate");

	g_hStatIndex = new StringMap();
	for (int i = 0; i < STAT_COUNT; i++)
	{
		g_hStatIndex.SetValue(g_sStatNames[i], i);
	}

	BuildWeaponMaps();
	LoadPerkConfig();
	SetupPerfWeights();

	RegConsoleCmd("sm_perkstats", Cmd_PerkStats, "Show perk progress. Usage: sm_perkstats [target]");
	RegConsoleCmd("sm_kfstats", Cmd_KFStats, "Show all tracked statistics. Usage: sm_kfstats [target]");
	RegConsoleCmd("sm_top10", Cmd_Top10, "Show the players with the highest perk levels. Usage: sm_top10 [survivor|infected]");
	RegAdminCmd("sm_kf_setstat", Cmd_SetStat, ADMFLAG_ROOT, "Set a perk or named stat. Usage: sm_kf_setstat <target> <perk|stat> <value>");
	RegAdminCmd("sm_kf_reload", Cmd_Reload, ADMFLAG_CONFIG, "Reload configs/kf_perks.cfg");
	RegAdminCmd("sm_kf_rating", Cmd_Rating, ADMFLAG_ROOT, "Show a player's hidden ratings. Usage: sm_kf_rating [target]");
	RegAdminCmd("sm_kf_ratingtop", Cmd_RatingTop, ADMFLAG_ROOT, "Show the top 20 of a hidden rating. Usage: sm_kf_ratingtop <vs_surv|vs_inf|scav_surv|scav_inf>");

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
	HookEvent("revive_success", Event_ReviveSuccess);
	HookEvent("tongue_pull_stopped", Event_SmokerSave);
	HookEvent("choke_stopped", Event_SmokerSave);
	HookEvent("pounce_stopped", Event_PounceStopped);
	HookEvent("jockey_ride_end", Event_JockeyRideEnd);
	HookEvent("charger_pummel_end", Event_ChargerEnd);
	HookEvent("charger_carry_end", Event_ChargerEnd);

	// Match results & hidden ratings
	HookEvent("player_team", Event_PlayerTeam);
	HookEvent("player_disconnect", Event_PlayerDisconnect, EventHookMode_Pre);
	HookEvent("player_incapacitated", Event_PlayerIncapacitated);
	HookEvent("tank_spawn", Event_TankSpawn);
	HookEvent("round_end", Event_RoundEnd, EventHookMode_PostNoCopy);
	HookEvent("map_transition", Event_MapTransition, EventHookMode_PostNoCopy);
	HookEvent("finale_win", Event_FinaleWin, EventHookMode_PostNoCopy);
	HookEventEx("scavenge_round_start", Event_ScavengeRoundStart, EventHookMode_PostNoCopy);
	HookEventEx("gascan_pour_completed", Event_GascanPoured);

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

public void OnAllPluginsLoaded()
{
	g_bL4DH = LibraryExists("left4dhooks");
	if (!g_bL4DH)
	{
		LogMessage("left4dhooks is not loaded: match results and ratings are off.");
	}
}

public void OnLibraryAdded(const char[] name)
{
	if (StrEqual(name, "left4dhooks"))
	{
		g_bL4DH = true;
	}
}

public void OnLibraryRemoved(const char[] name)
{
	if (StrEqual(name, "left4dhooks"))
	{
		g_bL4DH = false;
		g_bHalfLive = false;
	}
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
	CreateTimer(1.0, Timer_SampleFlow, _, TIMER_REPEAT | TIMER_FLAG_NO_MAPCHANGE);

	g_bHalfLive = false;
	g_bCampBaseValid = false;
	g_bMapResultPending = false;
	g_bCampaignPending = false;
	g_bScavBaseValid = false;

	// Game time restarts each map.
	for (int i = 1; i <= MaxClients; i++)
	{
		g_fLastSaveTime[i] = 0.0;
		g_iPinVictim[i] = 0;
	}
}

public void OnMapEnd()
{
	g_bHalfLive = false; // a half cut by a map change isn't rated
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

void AddWeapon(const char[] classname, KFPerk perk, int stat, int gunClass)
{
	g_hWeaponPerk.SetValue(classname, perk);
	if (stat != -1)
	{
		g_hWeaponStat.SetValue(classname, stat);
	}
	if (gunClass != GUN_NONE)
	{
		g_hGunClass.SetValue(classname[7], gunClass); // without "weapon_"
	}
}

void BuildWeaponMaps()
{
	g_hWeaponPerk = new StringMap();
	g_hWeaponStat = new StringMap();
	g_hGunClass = new StringMap();

	// Support: shotguns
	AddWeapon("weapon_pumpshotgun", Perk_Support, Stat_DmgPumpShotgun, GUN_SHOTGUN);
	AddWeapon("weapon_shotgun_chrome", Perk_Support, Stat_DmgShotgunChrome, GUN_SHOTGUN);
	AddWeapon("weapon_autoshotgun", Perk_Support, Stat_DmgAutoShotgun, GUN_SHOTGUN);
	AddWeapon("weapon_shotgun_spas", Perk_Support, Stat_DmgShotgunSpas, GUN_SHOTGUN);

	// Commando: SMGs and rifles
	AddWeapon("weapon_smg", Perk_Commando, Stat_DmgSmg, GUN_SMG);
	AddWeapon("weapon_smg_silenced", Perk_Commando, Stat_DmgSmgSilenced, GUN_SMG);
	AddWeapon("weapon_smg_mp5", Perk_Commando, Stat_DmgSmgMp5, GUN_SMG);
	AddWeapon("weapon_rifle", Perk_Commando, Stat_DmgRifle, GUN_RIFLE);
	AddWeapon("weapon_rifle_ak47", Perk_Commando, Stat_DmgRifleAk47, GUN_RIFLE);
	AddWeapon("weapon_rifle_desert", Perk_Commando, Stat_DmgRifleDesert, GUN_RIFLE);
	AddWeapon("weapon_rifle_sg552", Perk_Commando, Stat_DmgRifleSg552, GUN_RIFLE);
	AddWeapon("weapon_rifle_m60", Perk_Commando, Stat_DmgRifleM60, GUN_RIFLE);

	// Berserker: melee
	AddWeapon("weapon_melee", Perk_Berserker, Stat_DmgMelee, GUN_NONE);
	AddWeapon("weapon_chainsaw", Perk_Berserker, Stat_DmgChainsaw, GUN_NONE);

	// Gunslinger: pistols (dual pistols are a weapon_pistol, see IsDualPistols)
	AddWeapon("weapon_pistol", Perk_Gunslinger, Stat_DmgPistol, GUN_PISTOL);
	AddWeapon("weapon_pistol_magnum", Perk_Gunslinger, Stat_DmgPistolMagnum, GUN_PISTOL);
	g_hGunClass.SetValue("dual_pistols", GUN_PISTOL); // player_death weapon name

	// Snipers: no damage XP, but still guns for the upgraded ammo rule
	AddWeapon("weapon_hunting_rifle", Perk_Sharpshooter, -1, GUN_SNIPER);
	AddWeapon("weapon_sniper_military", Perk_Sharpshooter, -1, GUN_SNIPER);
	AddWeapon("weapon_sniper_awp", Perk_Sharpshooter, -1, GUN_SNIPER);
	AddWeapon("weapon_sniper_scout", Perk_Sharpshooter, -1, GUN_SNIPER);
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

void SetupReq(KFPerk perkId, int stat, const char[] cfgKey, const char[] label, const int[] defaults)
{
	int perk = view_as<int>(perkId);
	g_iReqStat[perk] = stat;
	strcopy(g_sReqKey[perk], sizeof(g_sReqKey[]), cfgKey);
	strcopy(g_sReqLabel[perk], sizeof(g_sReqLabel[]), label);
	g_iReqLevelCount[perk] = 6;
	for (int l = 0; l < 6; l++)
	{
		g_iReqThreshold[perk][l] = defaults[l];
	}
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

	// Perks where every level also needs a second named stat.
	SetupReq(Perk_Boomer, Stat_BoomerBoomed, "levels_boomed", "boomed", g_iDefaultBoomedThresholds);
	SetupReq(Perk_Medic, Stat_MedicSaves, "levels_saves", "saves", g_iDefaultSavesThresholds);
	SetupReq(Perk_Commando, Stat_CommandoWitchKills, "levels_witches", "witches", g_iDefaultWitchThresholds);
	SetupReq(Perk_Gunslinger, Stat_GunslingerHeadshots, "levels_headshots", "headshots", g_iDefaultHeadshotThresholds);
	SetupReq(Perk_Support, Stat_SupportDoorRepair, "levels_repair", "door repair", g_iDefaultRepairThresholds);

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
	g_iPinVictim[client] = 0;
	g_fLastSaveTime[client] = 0.0;
	g_iSelected[client] = view_as<int>(Perk_Medic);
	g_bLoaded[client] = false;
	g_bDirty[client] = false;
	g_bChangedThisRound[client] = false;
	g_sAuth[client][0] = '\0';
	g_fTop10Time[client] = 0.0;
	g_iShotUpgrade[client] = 0;
	g_fShotTime[client] = 0.0;
	g_iLastWeaponRef[client] = INVALID_ENT_REFERENCE;
	g_iLastLoaded[client] = 0;
	g_iLastBits[client] = 0;

	for (int r = 0; r < RATING_COUNT; r++)
	{
		g_fRating[client][r] = RATING_START;
		g_iRatingHalves[client][r] = 0;
	}
	g_bRatingDirty[client] = false;
	g_fSideTime[client][SIDE_SURVIVOR] = 0.0;
	g_fSideTime[client][SIDE_INFECTED] = 0.0;
	g_iCurSide[client] = -1;
	g_fSideSince[client] = 0.0;
	g_iMapTeam[client] = -1;
	ResetHalfPerf(client);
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
	int reqValue = (g_iReqStat[perk] != -1) ? g_iNamedStat[client][g_iReqStat[perk]] : 0;
	return CalcLevelFrom(perk, g_iStat[client][perk], reqValue);
}

// Same as CalcPerkLevel, from raw values (used for players who aren't online).
int CalcLevelFrom(int perk, int stat, int reqValue)
{
	int level = CalcLevel(perk, stat);
	if (g_iReqStat[perk] != -1)
	{
		int req = CalcReqLevel(perk, reqValue);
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
		char chat[192], plain[192];
		FormatEx(chat, sizeof(chat), "%s \x03%N\x01 reached \x05%s\x01 level \x04%d\x01!", CHAT_TAG, client, g_sPerkName[perk], level);
		FormatEx(plain, sizeof(plain), "[KF] %N reached %s level %d!", client, g_sPerkName[perk], level);
		AnnounceLevelUp(client, chat, plain);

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

// Reads kf_announce: a number 0-4 is a mode; letters are admin flags (ANNOUNCE_FLAG, *flags
// set). Anything else (unknown letters, numbers out of range) counts as ANNOUNCE_NONE.
int GetAnnounceMode(int &flags)
{
	char value[32];
	g_cvAnnounce.GetString(value, sizeof(value));
	TrimString(value);
	flags = 0;

	if (IsCharNumeric(value[0]))
	{
		int mode = StringToInt(value);
		return (mode >= ANNOUNCE_NONE && mode <= ANNOUNCE_CHAT_AND_CONSOLE) ? mode : ANNOUNCE_NONE;
	}

	flags = ReadFlagString(value);
	return flags != 0 ? ANNOUNCE_FLAG : ANNOUNCE_NONE;
}

bool HasAnnounceFlag(int client, int flags)
{
	return (GetUserFlagBits(client) & (flags | ADMFLAG_ROOT)) != 0;
}

// Shows a level-up according to kf_announce: chat gets the coloured line, consoles the plain one.
void AnnounceLevelUp(int client, const char[] chat, const char[] plain)
{
	int flags;
	int mode = GetAnnounceMode(flags);
	if (mode == ANNOUNCE_NONE)
	{
		return;
	}

	int team = GetClientTeam(client);
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || IsFakeClient(i))
		{
			continue;
		}

		switch (mode)
		{
			case ANNOUNCE_CHAT:
				PrintToChat(i, "%s", chat);
			case ANNOUNCE_TEAM:
			{
				if (GetClientTeam(i) == team)
				{
					PrintToChat(i, "%s", chat);
				}
				else
				{
					PrintToConsole(i, "%s", plain);
				}
			}
			case ANNOUNCE_CONSOLE:
				PrintToConsole(i, "%s", plain);
			case ANNOUNCE_CHAT_AND_CONSOLE:
			{
				PrintToChat(i, "%s", chat);
				PrintToConsole(i, "%s", plain);
			}
			case ANNOUNCE_FLAG:
			{
				if (HasAnnounceFlag(i, flags))
				{
					PrintToChat(i, "%s", chat);
					PrintToConsole(i, "%s", plain);
				}
			}
		}
	}
}

// A message for one player under kf_announce: the team modes reduce to that player's chat.
void AnnounceToClient(int client, const char[] chat, const char[] plain)
{
	int flags;
	int mode = GetAnnounceMode(flags);
	if (mode == ANNOUNCE_FLAG && !HasAnnounceFlag(client, flags))
	{
		return;
	}

	switch (mode)
	{
		case ANNOUNCE_CHAT, ANNOUNCE_TEAM:
			PrintToChat(client, "%s", chat);
		case ANNOUNCE_CONSOLE:
			PrintToConsole(client, "%s", plain);
		case ANNOUNCE_CHAT_AND_CONSOLE, ANNOUNCE_FLAG:
		{
			PrintToChat(client, "%s", chat);
			PrintToConsole(client, "%s", plain);
		}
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

	if (g_bHalfLive)
	{
		AddHalfPerf(client, stat, amount);
	}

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
// Damage perks (Support, Commando, Berserker, Firebug, Demolitions, Gunslinger)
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
	SDKHook(entity, SDKHook_TraceAttack, OnTraceAttack);
}

// Gunslinger: every pistol/magnum bullet that hits an infected's head (KF2 counts hits, not kills).
public Action OnTraceAttack(int victim, int &attacker, int &inflictor, float &damage, int &damagetype,
	int &ammotype, int hitbox, int hitgroup)
{
	if (hitgroup != HITGROUP_HEAD || !IsEarningSurvivor(attacker))
	{
		return Plugin_Continue;
	}

	if (victim <= MaxClients)
	{
		if (!IsClientInGame(victim) || GetClientTeam(victim) != TEAM_INFECTED)
		{
			return Plugin_Continue;
		}
	}

	int wep = GetEntPropEnt(attacker, Prop_Send, "m_hActiveWeapon");
	if (wep <= MaxClients || !IsValidEntity(wep))
	{
		return Plugin_Continue;
	}

	char wepCls[64];
	GetEntityClassname(wep, wepCls, sizeof(wepCls));
	if (StrEqual(wepCls, "weapon_pistol") || StrEqual(wepCls, "weapon_pistol_magnum"))
	{
		AddNamedStat(attacker, Stat_GunslingerHeadshots, 1);
		if (g_cvDebug.BoolValue)
		{
			PrintToConsole(attacker, "[KF] headshot hit on %d with %s (gunslinger_headshots %d)",
				victim, wepCls, g_iNamedStat[attacker][Stat_GunslingerHeadshots]);
		}
	}
	return Plugin_Continue;
}

bool IsDualPistols(int weapon)
{
	if (HasEntProp(weapon, Prop_Send, "m_isDualWielding"))
	{
		return GetEntProp(weapon, Prop_Send, "m_isDualWielding") != 0;
	}
	if (HasEntProp(weapon, Prop_Send, "m_hasDualWeapons"))
	{
		return GetEntProp(weapon, Prop_Send, "m_hasDualWeapons") != 0;
	}
	return false;
}

// The survivor this SI is pinning right now, or 0.
int GetPinVictim(int client)
{
	static const char props[][] = { "m_pounceVictim", "m_tongueVictim", "m_jockeyVictim", "m_pummelVictim", "m_carryVictim" };
	for (int i = 0; i < sizeof(props); i++)
	{
		if (HasEntProp(client, Prop_Send, props[i]))
		{
			int v = GetEntPropEnt(client, Prop_Send, props[i]);
			if (v > 0 && v <= MaxClients && IsClientInGame(v))
			{
				return v;
			}
		}
	}
	return 0;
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
		else if (victim <= MaxClients && IsClientInGame(victim) && GetClientTeam(victim) == TEAM_INFECTED)
		{
			// Remember who this SI is pinning, so a survivor who kills it gets a save.
			int pinned = GetPinVictim(victim);
			g_iPinVictim[victim] = pinned > 0 ? GetClientUserId(pinned) : 0;
		}
	}
	return Plugin_Continue;
}

public void OnTakeDamageAlive_Post(int victim, int attacker, int inflictor, float damage, int damagetype,
	int weapon, const float damageForce[3], const float damagePosition[3])
{
	if (victim > 0 && victim <= MaxClients && IsClientInGame(victim) && GetClientTeam(victim) == TEAM_SURVIVOR)
	{
		// Damage taken from any source (infected, friendly fire, falls...); only while
		// not incapped, so bleeding out and hits on the incap pool don't count.
		if (IsEarningSurvivor(victim) && !g_bPreIncap[victim])
		{
			AddNamedStat(victim, Stat_SurvivorDmgTaken, GetSurvivorHealthRemoved(victim));
		}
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

	int stat = -1;
	int perk = ClassifyDamage(attacker, inflictor, weapon, damagetype, stat);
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
		PrintToConsole(attacker, "[KF] hit %d: %d dmg type=0x%X inflictor=%s weapon=%s -> %s (%s)",
			victim, dealt, damagetype, infCls, wepCls, g_sPerkName[perk], stat != -1 ? g_sStatNames[stat] : "-");
	}

	AddNamedStat(attacker, stat, dealt);
	AddNamedStat(attacker, GetVictimTypeStat(victim), dealt);
	AddStat(attacker, perk, dealt, true);
}

// dmg_to_common / dmg_to_special / dmg_to_witch / dmg_to_tank
int GetVictimTypeStat(int victim)
{
	if (victim <= MaxClients)
	{
		return GetEntProp(victim, Prop_Send, "m_zombieClass") == ZC_TANK ? Stat_DmgToTank : Stat_DmgToSpecial;
	}
	char cls[16];
	GetEntityClassname(victim, cls, sizeof(cls));
	return StrEqual(cls, "witch") ? Stat_DmgToWitch : Stat_DmgToCommon;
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

// Health actually removed from a survivor by the current hit (permanent + temporary).
// If the hit incapacitated them, health jumps to the incap pool, so it's what they had left.
int GetSurvivorHealthRemoved(int victim)
{
	int preTotal = g_iPreHealth[victim] + g_iPreTempHealth[victim];
	if (!g_bPreIncap[victim] && IsIncapacitated(victim))
	{
		return preTotal;
	}
	int post = GetEntProp(victim, Prop_Data, "m_iHealth");
	if (post < 0)
	{
		post = 0;
	}
	return preTotal - (post + GetSurvivorTempHealth(victim));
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

	int dealt = GetSurvivorHealthRemoved(victim);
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
 *   4. The weapon used (shotgun, rifle, melee, pistol). Snipers give no damage XP.
 *
 * stat receives the named breakdown stat for the hit (-1 = none).
 */
int ClassifyDamage(int attacker, int inflictor, int weapon, int damagetype, int &stat)
{
	stat = -1;
	char infCls[64];
	if (inflictor > MaxClients && IsValidEntity(inflictor))
	{
		GetEntityClassname(inflictor, infCls, sizeof(infCls));
	}

	bool inflictorIsWeapon = StrContains(infCls, "weapon_") == 0;

	// 1. Fire
	if (StrEqual(infCls, "inferno"))
	{
		stat = Stat_FireInferno; // molotov or gas can (the game doesn't tell them apart)
		return view_as<int>(Perk_Firebug);
	}
	if (StrEqual(infCls, "fire_cracker_blast"))
	{
		stat = Stat_FireFireworks;
		return view_as<int>(Perk_Firebug);
	}
	if ((damagetype & DMG_BURN) || StrEqual(infCls, "entityflame"))
	{
		// Burning bullets come straight from the shooter/gun; anything else is afterburn.
		stat = (inflictor == attacker || inflictorIsWeapon) ? Stat_FireAmmo : Stat_FireAfterburn;
		return view_as<int>(Perk_Firebug);
	}

	// 2. Explosives
	if (StrEqual(infCls, "pipe_bomb_projectile"))
	{
		stat = Stat_DemoPipeBomb;
		return view_as<int>(Perk_Demolitions);
	}
	if (StrEqual(infCls, "grenade_launcher_projectile"))
	{
		stat = Stat_DemoLauncher;
		return view_as<int>(Perk_Demolitions);
	}
	if ((damagetype & DMG_BLAST) && inflictor != attacker && !inflictorIsWeapon)
	{
		stat = Stat_DemoBarrel; // propane/oxygen tanks, env_explosion, etc.
		return view_as<int>(Perk_Demolitions);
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
			stat = Stat_FireAmmo;
			return view_as<int>(Perk_Firebug);
		}
		if (bits & UPGRADE_EXPLOSIVE)
		{
			stat = Stat_DemoAmmo;
			return view_as<int>(Perk_Demolitions);
		}
	}

	// 4. Weapon perk
	if (perk == view_as<int>(Perk_Sharpshooter))
	{
		return -1; // Sharpshooter levels from headshot kills only
	}
	if (!g_hWeaponStat.GetValue(wepCls, stat))
	{
		stat = -1;
	}
	if (stat == Stat_DmgPistol && IsDualPistols(wep))
	{
		stat = Stat_DmgDualPistols;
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
// Kills: Survivalist (every kill) and Sharpshooter (headshot kills with any gun)
// =====================================================================

// GUN_* class of a weapon name (with or without "weapon_"), or GUN_NONE.
int GetGunClass(const char[] weaponName)
{
	int offset = (StrContains(weaponName, "weapon_") == 0) ? 7 : 0;
	int gun;
	return g_hGunClass.GetValue(weaponName[offset], gun) ? gun : GUN_NONE;
}

int GetGunClassById(int id)
{
	switch (id)
	{
		case WEPID_PISTOL, WEPID_PISTOL_MAGNUM:
			return GUN_PISTOL;
		case WEPID_SMG, WEPID_SMG_SILENCED, WEPID_SMG_MP5:
			return GUN_SMG;
		case WEPID_RIFLE, WEPID_RIFLE_AK47, WEPID_RIFLE_DESERT, WEPID_RIFLE_SG552, WEPID_RIFLE_M60:
			return GUN_RIFLE;
		case WEPID_PUMPSHOTGUN, WEPID_SHOTGUN_CHROME, WEPID_AUTOSHOTGUN, WEPID_SHOTGUN_SPAS:
			return GUN_SHOTGUN;
		case WEPID_HUNTING_RIFLE, WEPID_SNIPER_MILITARY, WEPID_SNIPER_AWP, WEPID_SNIPER_SCOUT:
			return GUN_SNIPER;
	}
	return GUN_NONE;
}

void CreditKill(int attacker, int killStat)
{
	AddNamedStat(attacker, killStat, 1);
	AddStat(attacker, view_as<int>(Perk_Survivalist), 1, true);
}

void CreditHeadshotKill(int attacker, int victimStat, int gun)
{
	if (gun == GUN_NONE)
	{
		return; // melee, fire, explosives
	}
	AddNamedStat(attacker, victimStat, 1);
	AddNamedStat(attacker, g_iHsGunStat[gun], 1);
	AddStat(attacker, view_as<int>(Perk_Sharpshooter), 1, true);
}

// Special infected and witches.
public void Event_PlayerDeath(Event event, const char[] name, bool dontBroadcast)
{
	int victim = GetClientOfUserId(event.GetInt("userid"));
	int pinned = 0;
	if (victim > 0 && IsEarningSurvivor(victim))
	{
		AddNamedStat(victim, Stat_SurvivorDeaths, 1);
	}
	if (victim > 0)
	{
		g_iBiledBy[victim] = 0;
		pinned = GetClientOfUserId(g_iPinVictim[victim]);
		g_iPinVictim[victim] = 0;
	}

	int attacker = GetClientOfUserId(event.GetInt("attacker"));
	if (!IsEarningSurvivor(attacker))
	{
		return;
	}

	int killStat, hsStat;
	if (victim > 0)
	{
		if (GetClientTeam(victim) != TEAM_INFECTED)
		{
			return;
		}
		int perk = ZombieClassToPerk(GetEntProp(victim, Prop_Send, "m_zombieClass"));
		if (perk == -1)
		{
			return;
		}
		killStat = g_iKillStat[perk - FIRST_INFECTED_PERK];
		hsStat = Stat_HsKillsSpecial;

		// Killing an SI that was pinning a teammate is a save.
		if (pinned > 0)
		{
			CreditSave(attacker, pinned, GetSavedFromStat(perk), true);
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
		killStat = Stat_KillsWitch;
		hsStat = Stat_HsKillsWitch;
	}

	CreditKill(attacker, killStat);

	char weapon[64];
	event.GetString("weapon", weapon, sizeof(weapon));
	int gun = GetGunClass(weapon);

	// Commando: witch kills with SMGs/rifles (KF1's Stalker kills).
	if (killStat == Stat_KillsWitch && (gun == GUN_SMG || gun == GUN_RIFLE))
	{
		AddNamedStat(attacker, Stat_CommandoWitchKills, 1);
		if (g_cvDebug.BoolValue)
		{
			PrintToConsole(attacker, "[KF] witch killed with %s (commando_witch_kills %d)",
				weapon, g_iNamedStat[attacker][Stat_CommandoWitchKills]);
		}
	}

	if (event.GetBool("headshot"))
	{
		CreditHeadshotKill(attacker, hsStat, gun);
	}
}

// Common infected.
public void Event_InfectedDeath(Event event, const char[] name, bool dontBroadcast)
{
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

	CreditKill(attacker, Stat_KillsCommon);

	if (!event.GetBool("headshot"))
	{
		return;
	}

	int weaponId = event.GetInt("weapon_id");
	int gun = GetGunClassById(weaponId);
	if (gun == GUN_NONE && weaponId == 0)
	{
		char weapon[64];
		GetClientWeapon(attacker, weapon, sizeof(weapon));
		gun = GetGunClass(weapon);
	}
	CreditHeadshotKill(attacker, Stat_HsKillsCommon, gun);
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

	int restored = event.GetInt("health_restored");
	AddNamedStat(healer, Stat_MedicHealHP, restored);
	AddStat(healer, view_as<int>(Perk_Medic), restored, true);
}

public void Event_DefibUsed(Event event, const char[] name, bool dontBroadcast)
{
	int user = GetClientOfUserId(event.GetInt("userid"));
	if (IsEarningSurvivor(user))
	{
		AddNamedStat(user, Stat_MedicDefibs, 1);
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

	int points, stat;
	switch (event.GetInt("weapon"))
	{
		case WEPID_PAIN_PILLS:		{ points = g_iPointsPillsGiven; stat = Stat_MedicPillsGiven; }
		case WEPID_ADRENALINE:		{ points = g_iPointsAdrenalineGiven; stat = Stat_MedicAdrenGiven; }
		case WEPID_DEFIBRILLATOR:	{ points = g_iPointsDefibGiven; stat = Stat_MedicDefibGiven; }
		case WEPID_FIRST_AID_KIT:	{ points = g_iPointsMedkitGiven; stat = Stat_MedicMedkitGiven; }
		default:					return;
	}

	AddNamedStat(giver, stat, 1);
	AddStat(giver, view_as<int>(Perk_Medic), points, true);
}

// ---- Saves: Medic's second requirement (medic_saves) ----

int GetSavedFromStat(int perk)
{
	switch (view_as<KFPerk>(perk))
	{
		case Perk_Smoker:	return Stat_SavedFromSmoker;
		case Perk_Hunter:	return Stat_SavedFromHunter;
		case Perk_Jockey:	return Stat_SavedFromJockey;
		case Perk_Charger:	return Stat_SavedFromCharger;
	}
	return -1;
}

/**
 * Credits a save: the breakdown stat and medic_saves. With dedupe, a second
 * credit for the same rescued survivor within SAVE_DEDUPE_WINDOW is ignored
 * (a kill can fire both the pin-end event and player_death).
 */
void CreditSave(int rescuer, int victim, int stat, bool dedupe)
{
	if (stat == -1 || rescuer == victim || !IsEarningSurvivor(rescuer)
		|| !IsValidClient(victim) || GetClientTeam(victim) != TEAM_SURVIVOR)
	{
		return;
	}

	if (dedupe)
	{
		float since = GetGameTime() - g_fLastSaveTime[victim];
		if (since >= 0.0 && since < SAVE_DEDUPE_WINDOW)
		{
			return;
		}
		g_fLastSaveTime[victim] = GetGameTime();
	}

	if (g_cvDebug.BoolValue)
	{
		PrintToConsole(rescuer, "[KF] saved %N (%s)", victim, g_sStatNames[stat]);
	}

	AddNamedStat(rescuer, stat, 1);
	AddNamedStat(rescuer, Stat_MedicSaves, 1);
}

public void Event_ReviveSuccess(Event event, const char[] name, bool dontBroadcast)
{
	int rescuer = GetClientOfUserId(event.GetInt("userid"));
	int victim = GetClientOfUserId(event.GetInt("subject"));
	CreditSave(rescuer, victim, event.GetBool("ledge_hang") ? Stat_LedgeSaves : Stat_Revives, false);
}

// tongue_pull_stopped / choke_stopped: userid = rescuer
public void Event_SmokerSave(Event event, const char[] name, bool dontBroadcast)
{
	CreditSave(GetClientOfUserId(event.GetInt("userid")), GetClientOfUserId(event.GetInt("victim")), Stat_SavedFromSmoker, true);
}

// pounce_stopped: userid = rescuer
public void Event_PounceStopped(Event event, const char[] name, bool dontBroadcast)
{
	CreditSave(GetClientOfUserId(event.GetInt("userid")), GetClientOfUserId(event.GetInt("victim")), Stat_SavedFromHunter, true);
}

// jockey_ride_end: userid = jockey, rescuer = survivor who ended the ride (if any)
public void Event_JockeyRideEnd(Event event, const char[] name, bool dontBroadcast)
{
	int rescuer = GetClientOfUserId(event.GetInt("rescuer"));
	if (rescuer > 0)
	{
		CreditSave(rescuer, GetClientOfUserId(event.GetInt("victim")), Stat_SavedFromJockey, true);
	}
}

// charger_pummel_end / charger_carry_end: userid = charger, rescuer if any
public void Event_ChargerEnd(Event event, const char[] name, bool dontBroadcast)
{
	int rescuer = GetClientOfUserId(event.GetInt("rescuer"));
	if (rescuer > 0)
	{
		CreditSave(rescuer, GetClientOfUserId(event.GetInt("victim")), Stat_SavedFromCharger, true);
	}
}

// =====================================================================
// Rounds & perk selection
// =====================================================================

public void Event_RoundStart(Event event, const char[] name, bool dontBroadcast)
{
	g_bLeftStartArea = false;
	g_bHalfLive = false; // a half that never ended (restart) isn't rated
	for (int i = 1; i <= MaxClients; i++)
	{
		g_bChangedThisRound[i] = false;
		g_iBiledBy[i] = 0;
		g_iPinVictim[i] = 0;
	}
}

public void Event_LeftStartArea(Event event, const char[] name, bool dontBroadcast)
{
	g_bLeftStartArea = true;
	if (!g_bHalfLive && GetMatchMode() == MODE_VERSUS)
	{
		StartHalf(MODE_VERSUS);
	}
}

public void Event_SaveAll(Event event, const char[] name, bool dontBroadcast)
{
	SaveAll();
}

// =====================================================================
// Match results (round/campaign wins) and hidden ratings
// =====================================================================
//
// Versus: a half runs from player_left_start_area to L4D2_OnEndVersusModeRound_Post.
// The map goes to the logical team that gained more campaign score on it
// (L4D_OnSetCampaignScores_Post, so other plugins' score bonuses count); on the
// final map the campaign goes to the higher campaign score.
// Scavenge: a half runs from scavenge_round_start to round_end. The round goes to
// the team whose m_iScavengeMatchScore went up (the game's own tie-break), the
// match to the first team past m_nRoundLimit / 2.
// Coop: map_transition / finale_win credit the living human survivors.
//
// Ratings (admin only, kf_ratings): one per mode and side. After each half every
// human who was on a side for >= PARTICIPATION_MIN of it gets
//   (team + individual) x participation
//   team       = K x (S - E): S = the side's half outcome (0..1), E = Elo
//                expectation from the two sides' average ratings
//   individual = K/2 x clamp((P - mean P) / mean P, -1, 1), zero-sum within the side
// Survivor P = weighted half contribution (g_fSurvWeight); infected P = damage per
// life against that class's server average (GetClassAvg). Versus ratings change
// only in versus, scavenge ratings only in scavenge.

int GetMatchMode()
{
	if (!g_bL4DH)
	{
		return MODE_NONE;
	}
	switch (L4D_GetGameModeType())
	{
		case GAMEMODE_COOP:		return MODE_COOP;
		case GAMEMODE_VERSUS:	return MODE_VERSUS;
		case GAMEMODE_SCAVENGE:	return MODE_SCAVENGE;
	}
	return MODE_NONE;
}

int TeamToSide(int team)
{
	if (team == TEAM_SURVIVOR)
	{
		return SIDE_SURVIVOR;
	}
	return team == TEAM_INFECTED ? SIDE_INFECTED : -1;
}

// Logical team (0 = A, 1 = B) playing a side right now. Unflipped, A are the survivors.
int SideToLogical(int side)
{
	bool flipped = GameRules_GetProp("m_bAreTeamsFlipped") != 0;
	return ((side == SIDE_SURVIVOR) != flipped) ? 0 : 1;
}

bool IsSecondHalf()
{
	return GameRules_GetProp("m_bInSecondHalfOfRound") != 0;
}

void SetupPerfWeights()
{
	for (int s = 0; s < STAT_COUNT; s++)
	{
		g_fSurvWeight[s] = 0.0;
		g_iStatInfClass[s] = -1;
	}
	g_fSurvWeight[Stat_DmgToSpecial] = PERF_DMG_SPECIAL;
	g_fSurvWeight[Stat_DmgToTank] = PERF_DMG_SPECIAL;
	g_fSurvWeight[Stat_DmgToWitch] = PERF_DMG_SPECIAL;
	g_fSurvWeight[Stat_DmgToCommon] = PERF_DMG_COMMON;
	g_fSurvWeight[Stat_MedicSaves] = PERF_SAVE;
	g_fSurvWeight[Stat_MedicHealHP] = PERF_HEAL_HP;
	g_fSurvWeight[Stat_MedicDefibs] = PERF_DEFIB;
	g_fSurvWeight[Stat_SurvivorDmgTaken] = PERF_DMG_TAKEN;
	g_fSurvWeight[Stat_ScavCansPoured] = PERF_CAN;

	for (int c = 0; c < 7; c++)
	{
		g_iStatInfClass[g_iInfMainStat[c]] = c;
		g_iStatInfClass[g_iInfAltStat[c]] = c;
		if (g_iInfExtraStat[c] != -1)
		{
			g_iStatInfClass[g_iInfExtraStat[c]] = c;
		}
	}
}

void ResetHalfPerf(int client)
{
	g_fHalfSurvPerf[client] = 0.0;
	g_fHalfInfPerf[client] = 0.0;
	g_iHalfLives[client] = 0;
}

float GetClassAvg(int c)
{
	int minLives = (c == view_as<int>(Perk_Tank) - FIRST_INFECTED_PERK) ? CLASS_AVG_MIN_LIVES_TANK : CLASS_AVG_MIN_LIVES;
	if (g_iClassLives[c] >= minLives)
	{
		float avg = float(g_iClassDmg[c]) / float(g_iClassLives[c]);
		return avg < 1.0 ? 1.0 : avg;
	}
	return g_fDefaultClassAvg[c];
}

// Called from AddNamedStat while a half is live.
void AddHalfPerf(int client, int stat, int amount)
{
	if (g_fSurvWeight[stat] != 0.0)
	{
		g_fHalfSurvPerf[client] += g_fSurvWeight[stat] * float(amount);
	}

	int c = g_iStatInfClass[stat];
	if (c != -1)
	{
		g_fHalfInfPerf[client] += float(amount) / GetClassAvg(c);
		int total = g_iClassDmg[c] + amount;
		g_iClassDmg[c] = total < g_iClassDmg[c] ? 2147483647 : total;
		g_bClassDirty = true;
	}
}

// A new infected life (SI materialized from ghost, or a human Tank).
void CountLife(int client, int perk)
{
	if (perk < FIRST_INFECTED_PERK || !IsEarningInfected(client))
	{
		return;
	}
	int c = perk - FIRST_INFECTED_PERK;
	AddNamedStat(client, g_iLivesStat[c], 1);
	if (g_bHalfLive)
	{
		g_iHalfLives[client]++;
		g_iClassLives[c]++;
		g_bClassDirty = true;
	}
}

public void L4D_OnMaterializeFromGhost(int client)
{
	CountLife(client, GetClientInfectedPerk(client));
}

public void Event_TankSpawn(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client > 0 && !IsFakeClient(client))
	{
		CountLife(client, view_as<int>(Perk_Tank));
	}
}

public void Event_PlayerIncapacitated(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (IsEarningSurvivor(client))
	{
		AddNamedStat(client, Stat_SurvivorIncaps, 1);
	}
}

public void Event_GascanPoured(Event event, const char[] name, bool dontBroadcast)
{
	if (!g_bHalfLive || g_iHalfMode != MODE_SCAVENGE)
	{
		return;
	}
	g_iHalfCans++; // every pour counts for the team, bots included
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (IsEarningSurvivor(client))
	{
		AddNamedStat(client, Stat_ScavCansPoured, 1);
	}
}

// ---- Side time ----

void FlushSide(int client, float now)
{
	if (g_bHalfLive && g_iCurSide[client] != -1)
	{
		g_fSideTime[client][g_iCurSide[client]] += now - g_fSideSince[client];
	}
	g_fSideSince[client] = now;
}

public void Event_PlayerTeam(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client <= 0 || event.GetBool("isbot"))
	{
		return;
	}
	FlushSide(client, GetGameTime());
	g_iCurSide[client] = event.GetBool("disconnect") ? -1 : TeamToSide(event.GetInt("team"));
}

void StartHalf(int mode)
{
	float now = GetGameTime();
	g_bHalfLive = true;
	g_iHalfMode = mode;
	g_fHalfStart = now;
	g_bVsSurvived = false;
	g_fMaxFlow = 0.0;
	g_iHalfCans = 0;

	for (int i = 1; i <= MaxClients; i++)
	{
		g_fSideTime[i][SIDE_SURVIVOR] = 0.0;
		g_fSideTime[i][SIDE_INFECTED] = 0.0;
		g_fSideSince[i] = now;
		g_iCurSide[i] = (IsClientInGame(i) && !IsFakeClient(i)) ? TeamToSide(GetClientTeam(i)) : -1;
		ResetHalfPerf(i);
	}
}

// Ends the live half: records who played for which logical team and updates
// the ratings. survScore = the survivors' outcome (0..1).
void EndHalf(float survScore)
{
	if (!g_bHalfLive)
	{
		return;
	}

	float now = GetGameTime();
	for (int i = 1; i <= MaxClients; i++)
	{
		FlushSide(i, now);
	}
	g_bHalfLive = false;

	float duration = now - g_fHalfStart;
	if (duration < HALF_MIN_SECONDS)
	{
		return;
	}

	int logical[2];
	logical[SIDE_SURVIVOR] = SideToLogical(SIDE_SURVIVOR);
	logical[SIDE_INFECTED] = SideToLogical(SIDE_INFECTED);
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i) || IsFakeClient(i))
		{
			continue;
		}
		int side = g_fSideTime[i][SIDE_SURVIVOR] >= g_fSideTime[i][SIDE_INFECTED] ? SIDE_SURVIVOR : SIDE_INFECTED;
		if (g_fSideTime[i][side] / duration >= PARTICIPATION_MIN)
		{
			g_iMapTeam[i] = logical[side];
		}
	}

	RateHalf(survScore, duration);
}

// winner = logical team, -1 = tie (nobody credited).
void CreditTeams(int winner, int winStat, int lossStat)
{
	if (winner < 0)
	{
		return;
	}
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsClientInGame(i) && !IsFakeClient(i) && g_bLoaded[i] && g_iMapTeam[i] != -1)
		{
			AddNamedStat(i, g_iMapTeam[i] == winner ? winStat : lossStat, 1);
		}
	}
}

// ---- Versus ----

public Action Timer_SampleFlow(Handle timer)
{
	SampleFlow();
	return Plugin_Continue;
}

void SampleFlow()
{
	if (g_bHalfLive && g_iHalfMode == MODE_VERSUS && g_bL4DH)
	{
		float flow = L4D2_GetFurthestSurvivorFlow();
		if (flow > g_fMaxFlow)
		{
			g_fMaxFlow = flow;
		}
	}
}

public Action L4D2_OnEndVersusModeRound(bool countSurvivors)
{
	g_bVsSurvived = countSurvivors;
	return Plugin_Continue;
}

public void L4D_OnSetCampaignScores_Post(int scoreA, int scoreB)
{
	if (GetMatchMode() != MODE_VERSUS || !g_bCampBaseValid)
	{
		return;
	}
	int mapA = scoreA - g_iCampBase[0];
	int mapB = scoreB - g_iCampBase[1];
	g_iMapWinner = mapA > mapB ? 0 : (mapB > mapA ? 1 : -1);
	g_bMapResultPending = true;
	g_bCampaignPending = L4D_IsMissionFinalMap();
	g_iCampaignWinner = scoreA > scoreB ? 0 : (scoreB > scoreA ? 1 : -1);
	g_bCampBaseValid = false;
}

public void L4D2_OnEndVersusModeRound_Post()
{
	if (GetMatchMode() != MODE_VERSUS)
	{
		return;
	}

	// Campaign scores only change after the second half, so after the first
	// half they're still the totals from before this map.
	if (!IsSecondHalf())
	{
		int scores[2];
		L4D2_GetVersusCampaignScores(scores);
		g_iCampBase[0] = scores[0];
		g_iCampBase[1] = scores[1];
		g_bCampBaseValid = true;
	}

	SampleFlow();
	float survScore = 1.0;
	if (!g_bVsSurvived)
	{
		float maxFlow = L4D2Direct_GetMapMaxFlowDistance();
		float frac = maxFlow > 0.0 ? g_fMaxFlow / maxFlow : 0.0;
		survScore = 0.9 * (frac < 0.0 ? 0.0 : (frac > 1.0 ? 1.0 : frac));
	}
	EndHalf(survScore);

	// Set by L4D_OnSetCampaignScores_Post during the second half's scoring,
	// credited now that the second half's players are recorded.
	if (g_bMapResultPending)
	{
		g_bMapResultPending = false;
		CreditTeams(g_iMapWinner, Stat_VsMapWins, Stat_VsMapLosses);
		if (g_bCampaignPending)
		{
			g_bCampaignPending = false;
			CreditTeams(g_iCampaignWinner, Stat_VsCampaignWins, Stat_VsCampaignLosses);
		}
	}
}

// ---- Scavenge ----

public void Event_ScavengeRoundStart(Event event, const char[] name, bool dontBroadcast)
{
	if (GetMatchMode() != MODE_SCAVENGE)
	{
		return;
	}
	if (!IsSecondHalf())
	{
		g_iScavMatchBase[0] = GameRules_GetProp("m_iScavengeMatchScore", _, 0);
		g_iScavMatchBase[1] = GameRules_GetProp("m_iScavengeMatchScore", _, 1);
		g_bScavBaseValid = true;
		for (int i = 1; i <= MaxClients; i++)
		{
			g_iMapTeam[i] = -1;
		}
	}
	StartHalf(MODE_SCAVENGE);
}

public void Event_RoundEnd(Event event, const char[] name, bool dontBroadcast)
{
	if (!g_bHalfLive || g_iHalfMode != MODE_SCAVENGE || GetMatchMode() != MODE_SCAVENGE)
	{
		return; // versus halves end in L4D2_OnEndVersusModeRound_Post
	}
	int goal = GameRules_GetProp("m_nScavengeItemsGoal");
	float survScore = goal > 0 ? float(g_iHalfCans) / float(goal) : 0.0;
	EndHalf(survScore > 1.0 ? 1.0 : survScore);

	if (IsSecondHalf() && g_bScavBaseValid)
	{
		CreateTimer(1.0, Timer_ScavRoundResult, _, TIMER_FLAG_NO_MAPCHANGE);
	}
}

public Action Timer_ScavRoundResult(Handle timer)
{
	if (!g_bScavBaseValid)
	{
		return Plugin_Stop;
	}
	g_bScavBaseValid = false;

	int score[2];
	score[0] = GameRules_GetProp("m_iScavengeMatchScore", _, 0);
	score[1] = GameRules_GetProp("m_iScavengeMatchScore", _, 1);
	bool upA = score[0] > g_iScavMatchBase[0];
	bool upB = score[1] > g_iScavMatchBase[1];
	int winner = (upA && !upB) ? 0 : ((upB && !upA) ? 1 : -1);
	CreditTeams(winner, Stat_ScavRoundWins, Stat_ScavRoundLosses);

	if (winner != -1 && score[winner] * 2 > GameRules_GetProp("m_nRoundLimit"))
	{
		CreditTeams(winner, Stat_ScavMatchWins, Stat_ScavMatchLosses);
	}
	return Plugin_Stop;
}

// ---- Coop ----

void CreditLivingSurvivors(int stat)
{
	if (GetMatchMode() != MODE_COOP)
	{
		return;
	}
	for (int i = 1; i <= MaxClients; i++)
	{
		if (IsEarningSurvivor(i) && IsPlayerAlive(i))
		{
			AddNamedStat(i, stat, 1);
		}
	}
}

public void Event_MapTransition(Event event, const char[] name, bool dontBroadcast)
{
	CreditLivingSurvivors(Stat_CoopMapWins);
}

public void Event_FinaleWin(Event event, const char[] name, bool dontBroadcast)
{
	CreditLivingSurvivors(Stat_CoopCampaignWins);
}

// ---- Ratings ----

int RatingBase(int mode)
{
	return mode == MODE_SCAVENGE ? 2 : 0;
}

int FindRatingKey(const char[] key)
{
	for (int r = 0; r < RATING_COUNT; r++)
	{
		if (StrEqual(key, g_sRatingKeys[r], false))
		{
			return r;
		}
	}
	return -1;
}

// Average rating of each side as the teams stand now; bots count as RATING_BOT.
void GetSideRatings(int base, float out[2])
{
	float sum[2];
	int count[2];
	for (int i = 1; i <= MaxClients; i++)
	{
		if (!IsClientInGame(i))
		{
			continue;
		}
		int side = TeamToSide(GetClientTeam(i));
		if (side == -1)
		{
			continue;
		}
		sum[side] += (!IsFakeClient(i) && g_bLoaded[i]) ? g_fRating[i][base + side] : RATING_BOT;
		count[side]++;
	}
	for (int side = 0; side < 2; side++)
	{
		out[side] = count[side] > 0 ? sum[side] / float(count[side]) : RATING_BOT;
	}
}

float GetSurvivorExpectation(const float sideRating[2])
{
	return 1.0 / (1.0 + Pow(10.0, (sideRating[SIDE_INFECTED] - sideRating[SIDE_SURVIVOR]) / 400.0));
}

float GetHalfPerf(int client, int side)
{
	if (side == SIDE_SURVIVOR)
	{
		return g_fHalfSurvPerf[client] > 0.0 ? g_fHalfSurvPerf[client] : 0.0;
	}
	int lives = g_iHalfLives[client] > 0 ? g_iHalfLives[client] : 1;
	return g_fHalfInfPerf[client] / float(lives);
}

void ApplyRating(int client, int key, float score, float expected, float ind, float part, float perf, float meanPerf, const char[] note)
{
	float k = g_iRatingHalves[client][key] < RATING_NEW_HALVES ? RATING_K_NEW : RATING_K;
	float team = k * (score - expected);
	float indiv = k * 0.5 * ind;
	if (part > 1.0)
	{
		part = 1.0;
	}
	float old = g_fRating[client][key];
	g_fRating[client][key] = old + (team + indiv) * part;
	g_iRatingHalves[client][key]++;
	g_bRatingDirty[client] = true;
	g_bDirty[client] = true;

	if (g_cvRatingLog.BoolValue)
	{
		LogToFileEx(g_sRatingLog, "%s %N <%s>: %.1f -> %.1f (S %.2f E %.2f P %.2f mean %.2f team %+.1f ind %+.1f part %.2f)%s",
			g_sRatingKeys[key], client, g_sAuth[client], old, g_fRating[client][key],
			score, expected, perf, meanPerf, team, indiv, part, note);
	}
}

void RateHalf(float survScore, float duration)
{
	int base = RatingBase(g_iHalfMode);
	float sideRating[2];
	GetSideRatings(base, sideRating);
	float eSurv = GetSurvivorExpectation(sideRating);

	int players[MAXPLAYERS];
	float perf[MAXPLAYERS];
	for (int side = 0; side < 2; side++)
	{
		int n = 0;
		float total = 0.0;
		for (int i = 1; i <= MaxClients; i++)
		{
			if (IsClientInGame(i) && !IsFakeClient(i) && g_bLoaded[i]
				&& g_fSideTime[i][side] / duration >= PARTICIPATION_MIN)
			{
				players[n] = i;
				perf[n] = GetHalfPerf(i, side);
				total += perf[n];
				n++;
			}
		}
		if (n == 0)
		{
			continue;
		}

		float mean = total / float(n);
		float score = side == SIDE_SURVIVOR ? survScore : 1.0 - survScore;
		float expected = side == SIDE_SURVIVOR ? eSurv : 1.0 - eSurv;
		for (int j = 0; j < n; j++)
		{
			float ind = 0.0;
			if (n >= 2 && mean > 0.0)
			{
				ind = (perf[j] - mean) / (mean > PERF_EPSILON ? mean : PERF_EPSILON);
				ind = ind < -1.0 ? -1.0 : (ind > 1.0 ? 1.0 : ind);
			}
			ApplyRating(players[j], base + side, score, expected, ind,
				g_fSideTime[players[j]][side] / duration, perf[j], mean, "");
		}
	}
}

// Leaving during a live half counts as a loss on each side played long enough,
// so rage-quitting doesn't dodge it.
public void Event_PlayerDisconnect(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client <= 0 || !g_bHalfLive || !IsClientInGame(client) || IsFakeClient(client) || !g_bLoaded[client])
	{
		return;
	}

	float now = GetGameTime();
	FlushSide(client, now);
	g_iCurSide[client] = -1;
	float elapsed = now - g_fHalfStart;
	if (elapsed < HALF_MIN_SECONDS)
	{
		return;
	}

	int base = RatingBase(g_iHalfMode);
	float sideRating[2];
	GetSideRatings(base, sideRating);
	float eSurv = GetSurvivorExpectation(sideRating);
	for (int side = 0; side < 2; side++)
	{
		float part = g_fSideTime[client][side] / elapsed;
		if (part >= PARTICIPATION_MIN)
		{
			ApplyRating(client, base + side, 0.0, side == SIDE_SURVIVOR ? eSurv : 1.0 - eSurv,
				0.0, part, GetHalfPerf(client, side), 0.0, " [left]");
		}
		g_fSideTime[client][side] = 0.0;
	}
	SaveClient(client);
}

// ---- Server-wide class averages (kf_class_avg) ----

public void OnClassAvgLoaded(Database db, DBResultSet results, const char[] error, any data)
{
	if (results == null)
	{
		LogError("Loading kf_class_avg failed: %s", error);
		return;
	}
	// Add to what this session already counted, so nothing is lost.
	while (results.FetchRow())
	{
		int c = results.FetchInt(0) - FIRST_INFECTED_PERK;
		if (c >= 0 && c < 7)
		{
			g_iClassDmg[c] += results.FetchInt(1);
			g_iClassLives[c] += results.FetchInt(2);
		}
	}
	g_bClassLoaded = true;
}

void SaveClassAvg()
{
	if (g_hDB == null || !g_bClassLoaded || !g_bClassDirty)
	{
		return;
	}
	char query[160];
	Transaction txn = new Transaction();
	for (int c = 0; c < 7; c++)
	{
		FormatEx(query, sizeof(query), "REPLACE INTO kf_class_avg (perk, dmg, lives) VALUES (%d, %d, %d)",
			FIRST_INFECTED_PERK + c, g_iClassDmg[c], g_iClassLives[c]);
		txn.AddQuery(query);
	}
	g_hDB.Execute(txn, _, OnTxnFailed);
	g_bClassDirty = false;
}

// ---- Admin commands (ratings are never shown to players) ----

public Action Cmd_Rating(int client, int args)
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
		ReplyToCommand(client, "[KF] Usage: sm_kf_rating <target>");
		return Plugin_Handled;
	}
	if (!g_bLoaded[target])
	{
		ReplyToCommand(client, "[KF] %N's data hasn't loaded yet.", target);
		return Plugin_Handled;
	}

	ReplyToCommand(client, "[KF] Hidden ratings for %N", target);
	for (int r = 0; r < RATING_COUNT; r++)
	{
		ReplyToCommand(client, "  %-10s %7.1f  (%d halves)", g_sRatingKeys[r], g_fRating[target][r], g_iRatingHalves[target][r]);
	}
	return Plugin_Handled;
}

public Action Cmd_RatingTop(int client, int args)
{
	char key[32] = "vs_surv";
	if (args >= 1)
	{
		GetCmdArg(1, key, sizeof(key));
	}
	int r = FindRatingKey(key);
	if (r == -1)
	{
		ReplyToCommand(client, "[KF] Usage: sm_kf_ratingtop <vs_surv|vs_inf|scav_surv|scav_inf>");
		return Plugin_Handled;
	}
	if (g_hDB == null)
	{
		ReplyToCommand(client, "[KF] The database isn't connected.");
		return Plugin_Handled;
	}

	SaveAll(); // queued first, so the query sees online players' latest ratings

	char query[384];
	FormatEx(query, sizeof(query),
		"SELECT r.rating, r.halves, r.steamid, p.name FROM kf_ratings r LEFT JOIN kf_players p ON p.steamid = r.steamid "
		... "WHERE r.rating_key = '%s' AND r.halves > 0 ORDER BY r.rating DESC LIMIT 20", g_sRatingKeys[r]);

	DataPack pack = new DataPack();
	pack.WriteCell(client > 0 ? GetClientUserId(client) : 0);
	pack.WriteCell(r);
	g_hDB.Query(OnRatingTopLoaded, query, pack);
	return Plugin_Handled;
}

void PrintRatingReply(int userid, const char[] text)
{
	if (userid == 0)
	{
		PrintToServer("%s", text);
		return;
	}
	int client = GetClientOfUserId(userid);
	if (client > 0)
	{
		PrintToConsole(client, "%s", text);
	}
}

public void OnRatingTopLoaded(Database db, DBResultSet results, const char[] error, DataPack pack)
{
	pack.Reset();
	int userid = pack.ReadCell();
	int r = pack.ReadCell();
	delete pack;

	if (results == null)
	{
		LogError("sm_kf_ratingtop query failed: %s", error);
		return;
	}

	char line[256], auth[32], name[MAX_NAME_LENGTH];
	FormatEx(line, sizeof(line), "[KF] Top %s (hidden rating)", g_sRatingKeys[r]);
	PrintRatingReply(userid, line);
	int rank = 0;
	while (results.FetchRow())
	{
		float rating = results.FetchFloat(0);
		int halves = results.FetchInt(1);
		results.FetchString(2, auth, sizeof(auth));
		if (results.IsFieldNull(3))
		{
			strcopy(name, sizeof(name), auth);
		}
		else
		{
			results.FetchString(3, name, sizeof(name));
		}
		FormatEx(line, sizeof(line), "  %2d. %7.1f  %-32s (%d halves) %s", ++rank, rating, name, halves, auth);
		PrintRatingReply(userid, line);
	}
	if (rank == 0)
	{
		PrintRatingReply(userid, "  (no rated players yet)");
	}
}

bool CanChangePerk(int client)
{
	return g_cvChangeAnytime.BoolValue || !g_bLeftStartArea || !g_bChangedThisRound[client];
}

// Returns true if the perk is now selected (including when it already was).
bool SelectPerk(int client, int perk)
{
	if (perk < 0 || perk >= SURVIVOR_PERK_COUNT || !g_bLoaded[client])
	{
		return false;
	}
	if (perk == g_iSelected[client])
	{
		return true;
	}

	if (!CanChangePerk(client))
	{
		PrintToChat(client, "%s You already changed perk this round. Wait for the next round.", CHAT_TAG);
		return false;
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
	return true;
}

// =====================================================================
// Commands & menu
// =====================================================================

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

// Survivor perk breakdown rows: perk, stat, label (in display order).
static const KFPerk g_iBdPerk[] =
{
	Perk_Medic, Perk_Medic, Perk_Medic, Perk_Medic, Perk_Medic, Perk_Medic,
	Perk_Medic, Perk_Medic, Perk_Medic, Perk_Medic, Perk_Medic, Perk_Medic,
	Perk_Support, Perk_Support, Perk_Support, Perk_Support,
	Perk_Commando, Perk_Commando, Perk_Commando, Perk_Commando, Perk_Commando, Perk_Commando, Perk_Commando, Perk_Commando,
	Perk_Sharpshooter, Perk_Sharpshooter, Perk_Sharpshooter, Perk_Sharpshooter, Perk_Sharpshooter, Perk_Sharpshooter, Perk_Sharpshooter, Perk_Sharpshooter,
	Perk_Berserker, Perk_Berserker,
	Perk_Firebug, Perk_Firebug, Perk_Firebug, Perk_Firebug,
	Perk_Demolitions, Perk_Demolitions, Perk_Demolitions, Perk_Demolitions,
	Perk_Survivalist, Perk_Survivalist, Perk_Survivalist, Perk_Survivalist, Perk_Survivalist, Perk_Survivalist, Perk_Survivalist, Perk_Survivalist, Perk_Survivalist,
	Perk_Gunslinger, Perk_Gunslinger, Perk_Gunslinger
};
static const int g_iBdStat[] =
{
	Stat_MedicHealHP, Stat_MedicDefibs, Stat_MedicPillsGiven, Stat_MedicAdrenGiven, Stat_MedicDefibGiven, Stat_MedicMedkitGiven,
	Stat_SavedFromSmoker, Stat_SavedFromHunter, Stat_SavedFromJockey, Stat_SavedFromCharger, Stat_Revives, Stat_LedgeSaves,
	Stat_DmgPumpShotgun, Stat_DmgShotgunChrome, Stat_DmgAutoShotgun, Stat_DmgShotgunSpas,
	Stat_DmgSmg, Stat_DmgSmgSilenced, Stat_DmgSmgMp5, Stat_DmgRifle, Stat_DmgRifleAk47, Stat_DmgRifleDesert, Stat_DmgRifleSg552, Stat_DmgRifleM60,
	Stat_HsKillsCommon, Stat_HsKillsSpecial, Stat_HsKillsWitch, Stat_HsKillsPistol, Stat_HsKillsSmg, Stat_HsKillsRifle, Stat_HsKillsShotgun, Stat_HsKillsSniper,
	Stat_DmgMelee, Stat_DmgChainsaw,
	Stat_FireInferno, Stat_FireFireworks, Stat_FireAfterburn, Stat_FireAmmo,
	Stat_DemoPipeBomb, Stat_DemoLauncher, Stat_DemoBarrel, Stat_DemoAmmo,
	Stat_KillsCommon, Stat_KillsSmoker, Stat_KillsBoomer, Stat_KillsHunter, Stat_KillsSpitter, Stat_KillsJockey, Stat_KillsCharger, Stat_KillsTank, Stat_KillsWitch,
	Stat_DmgPistol, Stat_DmgDualPistols, Stat_DmgPistolMagnum
};
static const char g_sBdLabel[][] =
{
	"healed", "defibs", "pills given", "adren given", "defibs given", "medkits given",
	"saved: smoker", "hunter", "jockey", "charger", "revives", "ledge",
	"pump", "chrome", "auto", "spas",
	"smg", "silenced", "mp5", "m16", "ak47", "scar", "sg552", "m60",
	"common", "special", "witch", "| pistol", "smg", "rifle", "shotgun", "sniper",
	"melee", "chainsaw",
	"inferno", "fireworks", "afterburn", "ammo",
	"pipe bomb", "launcher", "barrels", "ammo",
	"common", "smoker", "boomer", "hunter", "spitter", "jockey", "charger", "tank", "witch",
	"pistol", "dual", "magnum"
};

// "pump 1,234, chrome 56, ..." for a survivor perk
void FormatSurvivorBreakdown(int client, int perk, char[] buffer, int maxlen)
{
	buffer[0] = '\0';
	char value[16];
	for (int i = 0; i < sizeof(g_iBdStat); i++)
	{
		if (g_iBdPerk[i] != view_as<KFPerk>(perk))
		{
			continue;
		}
		FormatNumber(g_iNamedStat[client][g_iBdStat[i]], value, sizeof(value));
		Format(buffer, maxlen, "%s%s%s %s", buffer, buffer[0] != '\0' ? ", " : "", g_sBdLabel[i], value);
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

	char progress[96], breakdown[256];
	ReplyToCommand(client, "[KF] Survivor perks for %N (selected: %s)", target, g_sPerkName[g_iSelected[target]]);
	for (int p = 0; p < SURVIVOR_PERK_COUNT; p++)
	{
		FormatProgress(target, p, progress, sizeof(progress));
		FormatSurvivorBreakdown(target, p, breakdown, sizeof(breakdown));
		ReplyToCommand(client, "  %s: level %d  [%s]", g_sPerkName[p], g_iLevel[target][p], progress);
		ReplyToCommand(client, "      %s", breakdown);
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

	// Section headers, keyed by the first stat of each group (enum order).
	static const int groupStart[] =
	{
		Stat_SmokerTongue, Stat_KillsCommon, Stat_CommandoWitchKills, Stat_GunslingerHeadshots, Stat_SupportDoorRepair, Stat_MedicSaves, Stat_MedicHealHP,
		Stat_DmgPumpShotgun, Stat_FireInferno, Stat_DemoPipeBomb, Stat_DmgToCommon, Stat_HsKillsCommon,
		Stat_VsMapWins, Stat_SurvivorDmgTaken, Stat_LivesSmoker
	};
	static const char groupName[][] =
	{
		"Infected", "Kills", "Commando", "Gunslinger", "Support", "Saves", "Medic",
		"Weapon damage", "Fire damage", "Explosive damage", "Damage by victim", "Headshot kills",
		"Matches", "Survivor", "Infected lives"
	};

	char value[16], line[256];
	int perLine = 0, group = 0;
	line[0] = '\0';
	ReplyToCommand(client, "[KF] Statistics for %N", target);
	for (int s = 0; s < STAT_COUNT; s++)
	{
		if (group < sizeof(groupStart) && s == groupStart[group])
		{
			if (line[0] != '\0')
			{
				ReplyToCommand(client, "    %s", line);
				line[0] = '\0';
				perLine = 0;
			}
			ReplyToCommand(client, "  -- %s --", groupName[group]);
			group++;
		}

		FormatNumber(g_iNamedStat[target][s], value, sizeof(value));
		Format(line, sizeof(line), "%s%s%s: %s", line, perLine > 0 ? ", " : "", g_sStatNames[s], value);
		if (++perLine == 4)
		{
			ReplyToCommand(client, "    %s", line);
			line[0] = '\0';
			perLine = 0;
		}
	}
	if (line[0] != '\0')
	{
		ReplyToCommand(client, "    %s", line);
	}
	return Plugin_Handled;
}

// =====================================================================
// !top10: players ranked by how many of the highest levels they have
// =====================================================================

enum struct TopEntry
{
	char auth[32];
	char name[MAX_NAME_LENGTH];
	int stat[PERK_COUNT];
	int req[PERK_COUNT];		// second-requirement stat value per perk
	int level[PERK_COUNT];
	int hist[MAX_LEVELS + 1];	// number of perks at each level
	int total;					// sum of all levels in the list
	bool online;				// levels come from memory, not the database
}

void GetTopRange(bool infected, int &first, int &last)
{
	first = infected ? FIRST_INFECTED_PERK : 0;
	last = infected ? PERK_COUNT : SURVIVOR_PERK_COUNT;
}

public Action Cmd_Top10(int client, int args)
{
	bool infected = (client > 0 && IsClientInGame(client) && GetClientTeam(client) == TEAM_INFECTED);
	if (args >= 1)
	{
		char arg[16];
		GetCmdArg(1, arg, sizeof(arg));
		if (StrContains("infected", arg, false) == 0)
		{
			infected = true;
		}
		else if (StrContains("survivors", arg, false) == 0)
		{
			infected = false;
		}
		else
		{
			PrintToConsole(client, "[KF] Usage: sm_top10 [survivor|infected]");
			return Plugin_Handled;
		}
	}

	if (g_hDB == null)
	{
		PrintToConsole(client, "[KF] The stats database isn't connected.");
		return Plugin_Handled;
	}

	float now = GetEngineTime();
	if (client > 0 && g_fTop10Time[client] > 0.0 && now - g_fTop10Time[client] < TOP_COOLDOWN)
	{
		return Plugin_Handled;
	}
	g_fTop10Time[client] = now;

	int first, last;
	GetTopRange(infected, first, last);

	// Second-requirement stat names for the perks in this list.
	char inList[256], escName[64];
	inList[0] = '\0';
	for (int p = first; p < last; p++)
	{
		if (g_iReqStat[p] != -1)
		{
			g_hDB.Escape(g_sStatNames[g_iReqStat[p]], escName, sizeof(escName));
			Format(inList, sizeof(inList), "%s%s'%s'", inList, inList[0] != '\0' ? ", " : "", escName);
		}
	}
	if (inList[0] == '\0')
	{
		strcopy(inList, sizeof(inList), "''");
	}

	char query[384];
	Transaction txn = new Transaction();
	txn.AddQuery("SELECT steamid, name FROM kf_players");
	FormatEx(query, sizeof(query), "SELECT steamid, perk, stat FROM kf_perk_stats WHERE perk >= %d AND perk < %d", first, last);
	txn.AddQuery(query);
	FormatEx(query, sizeof(query), "SELECT steamid, stat, value FROM kf_stats WHERE stat IN (%s)", inList);
	txn.AddQuery(query);

	int userid = (client > 0) ? GetClientUserId(client) : 0;
	g_hDB.Execute(txn, OnTop10Loaded, OnTop10Failed, (userid << 1) | (infected ? 1 : 0));
	return Plugin_Handled;
}

// Returns the client a !top10 reply goes to: 0 = server console, -1 = gone.
int GetTopReplyClient(int data)
{
	int userid = data >> 1;
	if (userid == 0)
	{
		return 0;
	}
	int client = GetClientOfUserId(userid);
	return client > 0 ? client : -1;
}

public void OnTop10Failed(Database db, any data, int numQueries, const char[] error, int failIndex, any[] queryData)
{
	LogError("!top10 query failed (query %d): %s", failIndex, error);
	int client = GetTopReplyClient(data);
	if (client != -1)
	{
		PrintToConsole(client, "[KF] Couldn't load the top 10, try again later.");
	}
}

// Index of the entry for a steamid, creating it if needed.
int GetTopEntry(ArrayList list, StringMap index, const char[] auth)
{
	int i;
	if (index.GetValue(auth, i))
	{
		return i;
	}
	TopEntry e;
	strcopy(e.auth, sizeof(e.auth), auth);
	strcopy(e.name, sizeof(e.name), auth);
	i = list.PushArray(e);
	index.SetValue(auth, i);
	return i;
}

public void OnTop10Loaded(Database db, any data, int numQueries, DBResultSet[] results, any[] queryData)
{
	int client = GetTopReplyClient(data);
	if (client == -1)
	{
		return;
	}
	bool infected = (data & 1) != 0;
	int first, last;
	GetTopRange(infected, first, last);

	ArrayList list = new ArrayList(sizeof(TopEntry));
	StringMap index = new StringMap();
	TopEntry e;
	char auth[32], statName[64];

	while (results[0].FetchRow())
	{
		results[0].FetchString(0, auth, sizeof(auth));
		int i = GetTopEntry(list, index, auth);
		list.GetArray(i, e);
		results[0].FetchString(1, e.name, sizeof(e.name));
		list.SetArray(i, e);
	}

	while (results[1].FetchRow())
	{
		results[1].FetchString(0, auth, sizeof(auth));
		int perk = results[1].FetchInt(1);
		if (perk < first || perk >= last)
		{
			continue;
		}
		int i = GetTopEntry(list, index, auth);
		list.GetArray(i, e);
		e.stat[perk] = results[1].FetchInt(2);
		list.SetArray(i, e);
	}

	while (results[2].FetchRow())
	{
		results[2].FetchString(0, auth, sizeof(auth));
		results[2].FetchString(1, statName, sizeof(statName));
		int stat = FindStatByName(statName);
		if (stat == -1)
		{
			continue;
		}
		int i = GetTopEntry(list, index, auth);
		list.GetArray(i, e);
		for (int p = first; p < last; p++)
		{
			if (g_iReqStat[p] == stat)
			{
				e.req[p] = results[2].FetchInt(2);
			}
		}
		list.SetArray(i, e);
	}

	// Online players: their newest progress may not be saved yet.
	for (int c = 1; c <= MaxClients; c++)
	{
		if (!IsClientInGame(c) || IsFakeClient(c) || !g_bLoaded[c] || g_sAuth[c][0] == '\0')
		{
			continue;
		}
		int i = GetTopEntry(list, index, g_sAuth[c]);
		list.GetArray(i, e);
		GetClientName(c, e.name, sizeof(e.name));
		for (int p = first; p < last; p++)
		{
			e.level[p] = g_iLevel[c][p];
		}
		e.online = true;
		list.SetArray(i, e);
	}
	delete index;

	// Levels and histograms; drop players with nothing above level 0.
	for (int i = list.Length - 1; i >= 0; i--)
	{
		list.GetArray(i, e);
		int total = 0;
		for (int p = first; p < last; p++)
		{
			if (!e.online)
			{
				e.level[p] = CalcLevelFrom(p, e.stat[p], e.req[p]);
			}
			e.hist[e.level[p]]++;
			total += e.level[p];
		}
		if (total == 0)
		{
			list.Erase(i);
			continue;
		}
		e.total = total;
		list.SetArray(i, e);
	}

	SortADTArrayCustom(list, SortTopEntries);
	ShowTop10(client, list, infected, first, last);
	delete list;
}

// Highest sum of levels first. Equal sums: more perks at the highest level
// first, then the next level down, and so on.
int CompareTopHist(TopEntry a, TopEntry b)
{
	if (a.total != b.total)
	{
		return b.total - a.total;
	}
	for (int lv = MAX_LEVELS; lv >= 0; lv--)
	{
		if (a.hist[lv] != b.hist[lv])
		{
			return b.hist[lv] - a.hist[lv];
		}
	}
	return 0;
}

public int SortTopEntries(int index1, int index2, Handle array, Handle hndl)
{
	ArrayList list = view_as<ArrayList>(array);
	TopEntry a, b;
	list.GetArray(index1, a);
	list.GetArray(index2, b);
	int cmp = CompareTopHist(a, b);
	return cmp != 0 ? cmp : strcmp(a.name, b.name, false);	// ties share a rank; order them by name
}

void ShowTop10(int client, ArrayList list, bool infected, int first, int last)
{
	char title[48];
	strcopy(title, sizeof(title), infected ? "Top 10 infected" : "Top 10 survivors");

	if (list.Length == 0)
	{
		PrintToConsole(client, "[KF] %s: nobody has a perk level yet.", title);
		return;
	}

	Panel panel = (client > 0) ? new Panel() : null;
	if (panel != null)
	{
		panel.SetTitle(title);
	}
	PrintToConsole(client, "[KF] %s", title);

	TopEntry e, prev;
	char levels[64], detail[512], line[128], shortName[TOP_NAME_LEN + 4];
	int rank = 0, ownRank = 0;
	for (int i = 0; i < list.Length; i++)
	{
		list.GetArray(i, e);
		if (i == 0 || CompareTopHist(prev, e) != 0)
		{
			rank = i + 1;	// competition ranking: 1, 2, 2, 4
		}
		prev = e;

		bool own = (client > 0 && StrEqual(e.auth, g_sAuth[client]));
		if (own)
		{
			ownRank = rank;
		}
		if (rank > TOP_RANKS)
		{
			if (ownRank != 0 || client == 0)
			{
				break;
			}
			continue;	// keep looking for the caller's own rank
		}

		// Levels sorted high -> low, e.g. "6 6 5 3 1 0 0 0 0".
		levels[0] = '\0';
		for (int lv = MAX_LEVELS; lv >= 0; lv--)
		{
			for (int n = 0; n < e.hist[lv]; n++)
			{
				Format(levels, sizeof(levels), "%s%s%d", levels, levels[0] != '\0' ? " " : "", lv);
			}
		}

		detail[0] = '\0';
		for (int p = first; p < last; p++)
		{
			Format(detail, sizeof(detail), "%s%s%s %d", detail, p > first ? ", " : "", g_sPerkName[p], e.level[p]);
		}
		PrintToConsole(client, "  %2d. %s  %d  [%s]  (%s)", rank, e.name, e.total, levels, detail);

		if (panel != null)
		{
			strcopy(shortName, TOP_NAME_LEN + 1, e.name);
			if (strlen(e.name) > TOP_NAME_LEN)
			{
				StrCat(shortName, sizeof(shortName), "...");
			}
			FormatEx(line, sizeof(line), "%d. %s - %d (%s)", rank, shortName, e.total, levels);
			panel.DrawText(line);
		}
	}

	if (ownRank > TOP_RANKS)
	{
		FormatEx(line, sizeof(line), "You: #%d", ownRank);
		PrintToConsole(client, "  %s", line);
		if (panel != null)
		{
			panel.DrawText(" ");
			panel.DrawText(line);
		}
	}

	if (panel != null)
	{
		panel.DrawText(" ");
		panel.CurrentKey = 10;
		panel.DrawItem("Close");
		panel.Send(client, Top10PanelHandler, TOP_PANEL_TIME);
		delete panel;
	}
}

public int Top10PanelHandler(Menu menu, MenuAction action, int param1, int param2)
{
	return 0;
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
	// Hidden ratings (admin only), kept out of kf_stats so !kfstats never lists them.
	txn.AddQuery("CREATE TABLE IF NOT EXISTS kf_ratings ("
		... "steamid VARCHAR(32) NOT NULL, "
		... "rating_key VARCHAR(16) NOT NULL, "
		... "rating REAL NOT NULL DEFAULT 1500, "
		... "halves INT NOT NULL DEFAULT 0, "
		... "PRIMARY KEY (steamid, rating_key))");
	// Server-wide damage and lives per infected class, for the infected rating.
	txn.AddQuery("CREATE TABLE IF NOT EXISTS kf_class_avg ("
		... "perk INT NOT NULL PRIMARY KEY, "
		... "dmg BIGINT NOT NULL DEFAULT 0, "
		... "lives INT NOT NULL DEFAULT 0)");
	g_hDB.Execute(txn, OnTablesReady, OnTxnFailed);
}

public void OnTablesReady(Database db, any data, int numQueries, DBResultSet[] results, any[] queryData)
{
	g_hDB.Query(OnClassAvgLoaded, "SELECT perk, dmg, lives FROM kf_class_avg");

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
	FormatEx(query, sizeof(query), "SELECT rating_key, rating, halves FROM kf_ratings WHERE steamid = '%s'", escaped);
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

	char key[32];
	while (results[3].FetchRow())
	{
		results[3].FetchString(0, key, sizeof(key));
		int r = FindRatingKey(key);
		if (r != -1)
		{
			g_fRating[client][r] = results[3].FetchFloat(1);
			g_iRatingHalves[client][r] = results[3].FetchInt(2);
		}
	}
	g_bRatingDirty[client] = false;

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
	char chat[192], plain[192];
	FormatEx(chat, sizeof(chat), "%s Perk: \x05%s\x01 level \x04%d\x01. Type \x05!perk\x01 to view or \x05!perks\x01 to change perks.",
		CHAT_TAG, g_sPerkName[sel], g_iLevel[client][sel]);
	FormatEx(plain, sizeof(plain), "[KF] Perk: %s level %d. Type !perk to view or !perks to change perks.",
		g_sPerkName[sel], g_iLevel[client][sel]);
	AnnounceToClient(client, chat, plain);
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

	if (g_bRatingDirty[client])
	{
		for (int r = 0; r < RATING_COUNT; r++)
		{
			FormatEx(query, sizeof(query),
				"REPLACE INTO kf_ratings (steamid, rating_key, rating, halves) VALUES ('%s', '%s', %.3f, %d)",
				escAuth, g_sRatingKeys[r], g_fRating[client][r], g_iRatingHalves[client][r]);
			txn.AddQuery(query);
		}
		g_bRatingDirty[client] = false;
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
	SaveClassAvg();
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

public any Native_AreRewardsEnabled(Handle plugin, int numParams)
{
	return g_cvRewards.BoolValue;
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

public any Native_SelectPerk(Handle plugin, int numParams)
{
	int client = GetNativeClient(1);
	int perk = GetNativeCell(2);
	if (perk < 0 || perk >= SURVIVOR_PERK_COUNT)
	{
		ThrowNativeError(SP_ERROR_NATIVE, "Invalid survivor perk %d", perk);
	}
	return SelectPerk(client, perk);
}

public any Native_CanChangePerk(Handle plugin, int numParams)
{
	int client = GetNativeClient(1);
	return g_bLoaded[client] && CanChangePerk(client);
}

public any Native_GetPerkName(Handle plugin, int numParams)
{
	int perk = GetNativePerk(1);
	SetNativeString(2, g_sPerkName[perk], GetNativeCell(3));
	return 0;
}

public any Native_FormatPerkProgress(Handle plugin, int numParams)
{
	int client = GetNativeClient(1);
	int perk = GetNativePerk(2);
	char buffer[128];
	FormatProgress(client, perk, buffer, sizeof(buffer));
	SetNativeString(3, buffer, GetNativeCell(4));
	return 0;
}

// The reward plugins describe their own bonuses (KF_OnListPerkBonuses), so the
// descriptions stay next to the values they use.
public any Native_ListPerkBonuses(Handle plugin, int numParams)
{
	int client = GetNativeClient(1);
	int perk = GetNativePerk(2);
	int level = GetNativeCell(3);
	ArrayList lines = view_as<ArrayList>(GetNativeCell(4));
	if (lines == null)
	{
		ThrowNativeError(SP_ERROR_NATIVE, "Invalid lines handle");
	}
	Call_StartForward(g_fwdListBonuses);
	Call_PushCell(client);
	Call_PushCell(perk);
	Call_PushCell(level);
	Call_PushCell(lines);
	Call_Finish();
	return 0;
}
