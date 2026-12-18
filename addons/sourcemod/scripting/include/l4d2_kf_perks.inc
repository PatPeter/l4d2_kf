#if defined _l4d2_kf_perks_included
	#endinput
#endif
#define _l4d2_kf_perks_included

/**
 * Killing Floor perks for Left 4 Dead 2.
 */
enum KFPerk
{
	Perk_None = -1,
	Perk_Medic = 0,
	Perk_Support,
	Perk_Commando,
	Perk_Sharpshooter,
	Perk_Berserker,
	Perk_Firebug,
	Perk_Demolitions,
	Perk_Survivalist,	// kills of commons, each special infected and witches
	Perk_Gunslinger,	// pistol/dual pistol/magnum damage + headshot hits
	// Infected perks: the perk is the class the player spawned as.
	// Indices are stored in the database.
	Perk_Smoker,
	Perk_Boomer,
	Perk_Hunter,
	Perk_Spitter,
	Perk_Jockey,
	Perk_Charger,
	Perk_Tank,
	Perk_Count
};

/**
 * Called after a player's perk level goes up.
 *
 * @param client        Client index.
 * @param perk          Perk that leveled up.
 * @param newLevel      New level.
 */
forward void KF_OnPerkLevelUp(int client, KFPerk perk, int newLevel);

/**
 * Called after a player selects a perk, including when their saved perk loads.
 *
 * @param client        Client index.
 * @param perk          Selected perk.
 */
forward void KF_OnPerkSelected(int client, KFPerk perk);

/**
 * Called by KF_ListPerkBonuses: add one short, player-readable line to `lines`
 * (lines.PushString) for each bonus this plugin gives `perk` at `level`.
 * Describe the bonus as the level grants it; don't check kf_rewards_enabled or
 * the client's selected perk here.
 *
 * @param client        Client the list is for.
 * @param perk          Perk to describe.
 * @param level         Level to describe.
 * @param lines         ArrayList of strings to add to (owned by the caller).
 */
forward void KF_OnListPerkBonuses(int client, KFPerk perk, int level, ArrayList lines);

/**
 * Gets the client's selected survivor perk (Medic..Gunslinger).
 *
 * @return              Selected perk, or Perk_None if the data hasn't loaded.
 */
native KFPerk KF_GetClientPerk(int client);

/**
 * Gets the client's level in a perk.
 */
native int KF_GetPerkLevel(int client, KFPerk perk);

/**
 * Gets the client's raw progress stat in a perk (damage, heal points, headshot kills, kills...).
 */
native int KF_GetPerkStat(int client, KFPerk perk);

/**
 * Adds raw progress to a perk. The XP multiplier is NOT applied.
 *
 * @return              True if the stat was added (client loaded and valid).
 */
native bool KF_AddPerkStat(int client, KFPerk perk, int amount);

/**
 * Returns whether the client's progress has loaded from the database.
 */
native bool KF_IsClientLoaded(int client);

/**
 * Gets the infected perk for the client's current class.
 *
 * @return              Perk_Smoker..Perk_Tank, or Perk_None if not on the infected team.
 */
native KFPerk KF_GetInfectedPerk(int client);

/**
 * Gets how many survivors the client has boomed (the Boomer perk's second requirement).
 */
native int KF_GetBoomedCount(int client);

/**
 * Gets a named statistic, e.g. "hunter_pounce_dmg", "tank_rock_dmg", "boomer_boomed",
 * "kills_common", "medic_saves", "gunslinger_headshots", "dmg_rifle_ak47". Unknown names return 0.
 */
native int KF_GetStat(int client, const char[] name);

/**
 * Adds to a named statistic (never multiplied). Does not add perk progress.
 *
 * @return              True if the stat exists and the client is loaded.
 */
native bool KF_AddStat(int client, const char[] name, int amount);

/**
 * Returns whether perks currently grant rewards (kf_rewards_enabled), the master
 * switch that every reward plugin (loadouts, perk bonuses) must check.
 */
native bool KF_AreRewardsEnabled();

/**
 * Selects a survivor perk for the client, with the normal change rules (free in
 * the start area, then once per round unless kf_perk_change_anytime 1). Prints
 * the result to the client and fires KF_OnPerkSelected on a change.
 *
 * @param perk          Perk_Medic..Perk_Gunslinger.
 * @return              True if the perk is now selected (also if it already was).
 */
native bool KF_SelectPerk(int client, KFPerk perk);

/**
 * Returns whether the client may change survivor perk right now.
 */
native bool KF_CanChangePerk(int client);

/**
 * Gets a perk's display name (from configs/kf_perks.cfg).
 */
native void KF_GetPerkName(KFPerk perk, char[] buffer, int maxlen);

/**
 * Formats the client's progress in a perk, e.g. "12,345 / 25,000 | saves 3 / 20".
 */
native void KF_FormatPerkProgress(int client, KFPerk perk, char[] buffer, int maxlen);

/**
 * Collects the bonuses a perk gives at a level from every reward plugin, by
 * calling KF_OnListPerkBonuses. Lines are appended to `lines`, which must be an
 * ArrayList of strings (e.g. new ArrayList(ByteCountToCells(128))).
 */
native void KF_ListPerkBonuses(int client, KFPerk perk, int level, ArrayList lines);

public SharedPlugin __pl_l4d2_kf_perks =
{
	name = "l4d2_kf_perks",
	file = "l4d2_kf_perks.smx",
#if defined REQUIRE_PLUGIN
	required = 1,
#else
	required = 0,
#endif
};

#if !defined REQUIRE_PLUGIN
public void __pl_l4d2_kf_perks_SetNTVOptional()
{
	MarkNativeAsOptional("KF_GetClientPerk");
	MarkNativeAsOptional("KF_GetPerkLevel");
	MarkNativeAsOptional("KF_GetPerkStat");
	MarkNativeAsOptional("KF_AddPerkStat");
	MarkNativeAsOptional("KF_IsClientLoaded");
	MarkNativeAsOptional("KF_GetInfectedPerk");
	MarkNativeAsOptional("KF_GetBoomedCount");
	MarkNativeAsOptional("KF_GetStat");
	MarkNativeAsOptional("KF_AddStat");
	MarkNativeAsOptional("KF_AreRewardsEnabled");
	MarkNativeAsOptional("KF_SelectPerk");
	MarkNativeAsOptional("KF_CanChangePerk");
	MarkNativeAsOptional("KF_GetPerkName");
	MarkNativeAsOptional("KF_FormatPerkProgress");
	MarkNativeAsOptional("KF_ListPerkBonuses");
}
#endif
