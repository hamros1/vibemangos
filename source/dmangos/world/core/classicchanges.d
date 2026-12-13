/**
 * The rules Blizzard's Classic re-releases changed (Burning Crusade Classic, its Anniversary realms, Wrath of the
 * Lich King Classic), each a realm's choice: off unless switched on, alone or by a preset. The client of 2.4.3 or
 * 3.3.5a is the same; what each rule does and where it comes from: docs/classic-changes/README.md.
 */
module dmangos.world.core.classicchanges;

import std.exception : enforce;

import dmangos.clientversion : isTbc, isWotlk;
import dmangos.json : JsonName;

/// Bloodlust and Heroism (both versions' `Spell.dbc`); Sated, 3.3.5a's (`raid_wide_bloodlust` keeps it on 2.4.3 as a
/// cooldown of this spell, which that client does not know).
enum uint bloodlust = 2825, heroism = 32_182, sated = 57_724;

/// 3.3.5a's Icecrown Citadel buffs, 5% to 30% (Hellscream's Warsong for the Horde, Strength of Wrynn for the
/// Alliance: damage, healing and health, `Spell.dbc`).
enum uint icecrownCitadel = 631;
static immutable uint[6] hellscreamsWarsong = [73_816, 73_818, 73_819, 73_820, 73_821, 73_822];
static immutable uint[6] strengthOfWrynn = [73_762, 73_824, 73_825, 73_826, 73_827, 73_828]; /// ditto

/// The items Burning Crusade Classic made unusable in arenas (patch 2.5.3, January 2022): Mind Quickening Gem, Nigh
/// Invulnerability Belt, Gnomish Net-o-Matic Projector, Dazzling Longsword, Silent Fang, Skull of Impending Doom.
static immutable uint[6] arenaBannedItems = [19_339, 23_825, 10_720, 869, 13_953, 4984];

/// The `classic_changes` object of the world configuration.
struct ClassicChanges
{
    /**
     * Switches on a release's rules (those for this server's client): "tbc-classic", "tbc-anniversary" (TBC
     * Classic's and its own) or "wrath-classic"; empty: none. A rule switched on below stays on either way.
     */
    string preset;

    /// The Services channel: every character joins it at login (Classic realms, 2022), for offers of services.
    @JsonName("services_channel") bool servicesChannel;
    /**
     * Days a guild's master may be away before the guild's highest-ranked member to log in takes over (the Classic
     * realms' guild master replacement; Blizzard's figure is 90). 0: never.
     */
    @JsonName("guild_dethrone_days") uint guildDethroneDays;
    /**
     * On a PvP realm, a faction with more than this share (percent) of the realm's characters of level 10 and up
     * takes no new characters from accounts without one of that faction there (the Classic realms' faction balance
     * restriction). 0: none.
     */
    @JsonName("faction_balance_percent") uint factionBalancePercent;
    /// 3.3.5a: an account's Death Knight on a realm needs no level 55 character there (Wrath Classic's launch).
    @JsonName("death_knight_without_level") bool deathKnightWithoutLevel;
    /// 3.3.5a: the mounts and companions any of an account's characters on the realm has, every one has (3.4.3).
    @JsonName("account_mounts") bool accountMounts;
    /**
     * 2.4.3: Bloodlust and Heroism reach the whole raid within their reach, not the caster's party, and leave Sated:
     * no other for 10 minutes, unless a boss is killed or wiped on first, which also readies them again (TBC
     * Anniversary: "Heroism/Bloodlust is now raid-wide with a 10-minute Sated/Exhaustion debuff ... will only reset on
     * boss kill and wipe"). 2.4.3's client has no Sated: it is kept here, unseen.
     */
    @JsonName("raid_wide_bloodlust") bool raidWideBloodlust;
    /**
     * 3.3.5a: minutes from which a spell's cooldown (its own or its category's) ends when a boss is killed or wiped
     * on (Wrath Classic's "long cooldowns", 3.4.3's notes; Blizzard gives no figure: the presets' 3 is ours). 0: none.
     */
    @JsonName("encounter_reset_cooldown_minutes") uint encounterResetCooldownMinutes;

    /**
     * 2.4.3: Burning Crusade Classic's dungeon entry: level 65 for the Shattered Halls and the Steamvault, Expert
     * Riding for the Botanica, the Mechanar and the Arcatraz (as fan sites report it; Blizzard's notes do not say).
     */
    @JsonName("dungeon_entry_rules") bool dungeonEntryRules;

    /**
     * Dungeon boosting (Burning Crusade and Wrath Classic: experience "greatly reduced" with a large level gap in the
     * group; Blizzard gave no figures): a group's kill in a dungeon or raid gives a member this many levels or more
     * below the group's highest member near it `boost_xp_percent` of its share. 0: no such rule.
     */
    @JsonName("boost_xp_level_gap") uint boostXpLevelGap;
    @JsonName("boost_xp_percent") uint boostXpPercent = 10; /// ditto

    /**
     * Dungeon boosting's other half (Wrath Classic, as players reported it; Blizzard gave no details): a dungeon
     * creature tapped by a group `boost_xp_level_gap` levels apart or more ignores crowd control and slows.
     */
    @JsonName("boost_crowd_control_immunity") bool boostCrowdControlImmunity;

    /// The mechanics a boosted creature ignores (`boost_crowd_control_immunity`), bit `mechanic - 1` each: charm,
    /// disorient, fear, root, sleep, snare, stun, freeze, knockout, polymorph, banish, shackle, horror, daze, sap.
    enum uint boostImmuneMechanics = () {
        uint mask;
        foreach (m; [1, 2, 5, 7, 10, 11, 12, 13, 14, 17, 18, 20, 24, 27, 30])
            mask |= 1u << (m - 1);
        return mask;
    }();

    /**
     * Pickpocketing bots (Wrath Classic, as players reported it; Blizzard gave no figure): at most this many
     * pickpockets an hour (a character's, since it logged in). 0: no cap.
     */
    @JsonName("pickpockets_per_hour") uint pickpocketsPerHour;

    /**
     * Burning Crusade Classic's same-faction battlegrounds (`dmangos.world.instances.samefaction`): a group that waited
     * this many seconds with too few of the other faction for a match fills the other side; not Alterac Valley. 0:
     * none.
     */
    @JsonName("same_faction_battleground_seconds") uint sameFactionBattlegroundSeconds;

    /// Vendors' limited-supply recipes sold without limit and bound when bought (`dmangos.world.data.classicdata`).
    @JsonName("unlimited_vendor_recipes") bool unlimitedVendorRecipes;

    /// 2.4.3: a heroic dungeon boss drops one of the epic gems at this percent (`dmangos.world.data.classicdata`); 0: none.
    @JsonName("heroic_epic_gem_percent") uint heroicEpicGemPercent;

    /// `.character boost` (`dmangos.world.gm.boost`): the Classic boost, to 58 on 2.4.3 or 70 on 3.3.5a.
    @JsonName("character_boost") bool characterBoost;

    /**
     * 1.12 and 2.4.3: dual talent specialization (`dmangos.world.character.talentgroups`) from this level, bought and
     * switched at a class trainer of the player's class (0: none; 3.3.5a has its own, 3.1.0's). Classic's is 40
     * (Anniversary realms, Blizzard 2024-11-27; WoW Forever, Blizzard's class deep dives, 2026-09-30).
     */
    @JsonName("dual_spec_level") uint dualSpecLevel;
    /// ditto: its price in gold (Blizzard names none; 50 in the guides to Anniversary's and Season of Discovery's).
    @JsonName("dual_spec_gold") uint dualSpecGold = 50;

    /**
     * 3.3.5a: Icecrown Citadel's buff, in percent (5 to 30, by fives; 0: none). With `icecrown_buff_ramp_start` (Unix
     * time) instead it grows as Wrath Classic's did: 5% from then, 5% more every two weeks, up to 30%.
     */
    @JsonName("icecrown_buff_percent") uint icecrownBuffPercent;
    @JsonName("icecrown_buff_ramp_start") long icecrownBuffRampStart; /// ditto

    /**
     * 3.3.5a: Wrath Classic's Titan Rune dungeons (`dmangos.world.instances.titanrunes`): the protocol a heroic's
     * Mysterious Device begins (1 Alpha, 2 Beta; 0: none), once `titan_rune_players` (and all in the dungeon) have
     * used it. Its creatures' health and damage rise by the percents (0: the protocol's, as players reported them:
     * Alpha +100% health, +30% damage; Beta +40% damage, and +200% health, ours).
     */
    @JsonName("titan_rune_protocol") uint titanRuneProtocol;
    @JsonName("titan_rune_players") uint titanRunePlayers = 5; /// ditto
    @JsonName("titan_rune_health_percent") uint titanRuneHealthPercent; /// ditto
    @JsonName("titan_rune_damage_percent") uint titanRuneDamagePercent; /// ditto

    /// The protocol's health and damage, in percent more.
    uint titanRuneHealth() const
    {
        return titanRuneHealthPercent ? titanRuneHealthPercent : titanRuneProtocol == 2 ? 200 : 100;
    }

    /// ditto
    uint titanRuneDamage() const
    {
        return titanRuneDamagePercent ? titanRuneDamagePercent : titanRuneProtocol == 2 ? 40 : 30;
    }

    /// The Icecrown Citadel buff's spell at `now` for the Horde or the Alliance; 0: none.
    uint icecrownBuff(long now, bool horde) const
    {
        enum long twoWeeks = 14 * 86_400;
        uint percent = icecrownBuffPercent;
        if (icecrownBuffRampStart)
            percent = now < icecrownBuffRampStart ? 0
                : cast(uint) (5 * (1 + (now - icecrownBuffRampStart) / twoWeeks) < 30
                    ? 5 * (1 + (now - icecrownBuffRampStart) / twoWeeks) : 30);
        if (percent < 5)
            return 0;
        return (horde ? hellscreamsWarsong : strengthOfWrynn)[(percent > 30 ? 30 : percent) / 5 - 1];
    }

    /// Whether a creature tapped by a group whose levels span `levelSpan` ignores crowd control and slows.
    bool boostedCreature(uint levelSpan) const
    {
        return boostCrowdControlImmunity && boostXpLevelGap && levelSpan >= boostXpLevelGap;
    }

    /// The share of its kill experience a member `below` levels under the group's highest keeps (`boost_xp_*`).
    float boostedXpShare(uint below) const
    {
        return boostXpLevelGap && below >= boostXpLevelGap ? boostXpPercent / 100.0f : 1;
    }

    /// 2.4.3: an enchanter's ring enchants work only while it is one (Burning Crusade Classic, as fan sites report it).
    @JsonName("profession_ring_enchants") bool professionRingEnchants;

    /**
     * An attunement any of the account's characters has is every one's (TBC Anniversary): an entry's quest, item or
     * heroic key, as of login.
     */
    @JsonName("account_attunements") bool accountAttunements;

    /**
     * 2.4.3: Burning Crusade Classic's content phase, 1 to 5 (0: all open): what is not out yet may not be entered.
     * Phase 2 opens Serpentshrine Cavern and Tempest Keep, 3 Hyjal and the Black Temple, 4 Zul'Aman, 5 the Sunwell
     * and Magisters' Terrace.
     */
    @JsonName("content_phase") uint contentPhase;

    /**
     * 3.3.5a: Wrath Classic's arena without teams: a group of any players queues rated, each player rated on its own
     * (Blizzard: "Now that teams have been removed, you can queue with any other member(s) of your faction from your
     * realm"). The client's interface is team-based, so a player at the level cap has a team of its own of each size,
     * founded at login and called after it: that team's rating is the player's.
     */
    @JsonName("teamless_arena") bool teamlessArena;

    /// Whether the content phase lets players into `map` (`content_phase`).
    bool phaseOpens(uint map) const
    {
        enum uint serpentshrine = 548, theEye = 550, hyjal = 534, blackTemple = 564, zulAman = 568, sunwell = 580,
            magistersTerrace = 585;
        if (!contentPhase)
            return true;
        uint phase = 1;
        switch (map)
        {
        case serpentshrine, theEye: phase = 2; break;
        case hyjal, blackTemple: phase = 3; break;
        case zulAman: phase = 4; break;
        case sunwell, magistersTerrace: phase = 5; break;
        default: break;
        }
        return contentPhase >= phase;
    }

    /**
     * 2.4.3: Burning Crusade Classic's badge catch-up: Kazzak and Doomwalker drop this many Badges of Justice (0:
     * none; the preset's 2 is ours; `dmangos.world.data.classicdata`).
     */
    @JsonName("badge_catch_up") uint badgeCatchUp;

    /// 2.4.3: Burning Crusade Classic's arena bans (`arenaBannedItems`): not used, and their weapons' procs not, in arenas.
    @JsonName("arena_item_bans") bool arenaItemBans;

    /// Whether `item` is barred in an arena (`arena_item_bans`).
    bool bannedInArena(uint item) const
    {
        import std.algorithm.searching : canFind;

        return arenaItemBans && arenaBannedItems[].canFind(item);
    }

    /**
     * 2.4.3: Burning Crusade Classic's personal arena rating by item slot. With `arena_rating_by_slot` on, an item
     * bought with arena points asks the rating of its slot instead of `ItemExtendedCost.dbc`'s (0: none). Classic's
     * Season 1 asked only shoulders (2000) and weapons (1850, later 1700); its Season 4 beta notes gave shoulders
     * 2200, weapons 2050, head 1700, chest 1600, legs 1550. No preset sets them. The client's tooltip still shows
     * its own data's rating.
     */
    @JsonName("arena_rating_by_slot") bool arenaRatingBySlot;
    @JsonName("arena_rating_shoulders") uint arenaRatingShoulders; /// ditto
    @JsonName("arena_rating_weapons") uint arenaRatingWeapons;     /// ditto
    @JsonName("arena_rating_head") uint arenaRatingHead;           /// ditto
    @JsonName("arena_rating_chest") uint arenaRatingChest;         /// ditto
    @JsonName("arena_rating_legs") uint arenaRatingLegs;           /// ditto
    @JsonName("arena_rating_other") uint arenaRatingOther;         /// ditto: every other slot

    /// The personal rating an arena-point item of `inventoryType` asks (`arena_rating_*`); `dbcRating` without them.
    uint arenaRatingFor(ubyte inventoryType, uint dbcRating) const
    {
        enum : ubyte { head = 1, shoulders = 3, chest = 5, legs = 7, weapon = 13, ranged = 15, twoHandWeapon = 17,
            robe = 20, weaponMainhand = 21, weaponOffhand = 22, thrown = 25, rangedRight = 26 }
        if (!arenaRatingBySlot)
            return dbcRating;
        switch (inventoryType)
        {
        case head: return arenaRatingHead;
        case shoulders: return arenaRatingShoulders;
        case chest, robe: return arenaRatingChest;
        case legs: return arenaRatingLegs;
        case weapon, ranged, twoHandWeapon, weaponMainhand, weaponOffhand, thrown, rangedRight:
            return arenaRatingWeapons;
        default: return arenaRatingOther;
        }
    }

    /**
     * Raid loot trading (Burning Crusade Classic; 3.3's own on Wrath Classic): an item that binds on pickup, looted
     * from a creature in a dungeon or raid, may be traded for two hours to another who could have looted it. The
     * client sees it unbound meanwhile; the server keeps it from mail, auction and the guild bank. A restart ends it.
     */
    @JsonName("raid_loot_trading") bool raidLootTrading;

    /// 3.3.5a: a mount runs and flies as fast as its rider's riding skill allows, and a flying mount runs where one
    /// may not fly but Dalaran and Wintergrasp (3.4.3).
    @JsonName("riding_skill_mount_speed") bool ridingSkillMountSpeed;

    /// 3.3.5a: whether a flying mount runs where one may not fly (`riding_skill_mount_speed`).
    @property bool flyingMountsRun() const
    {
        return isWotlk && ridingSkillMountSpeed;
    }

    /// 2.4.3: whether `spell` is Bloodlust or Heroism under `raid_wide_bloodlust`.
    bool raidWide(uint spell) const
    {
        return raidWideBloodlust && (spell == bloodlust || spell == heroism);
    }

    /// The rules switched on by `preset`, added.
    void applyPreset()
    {
        switch (preset)
        {
        case "":
            return;
        case "tbc-anniversary":
            accountAttunements = true;
            guildDethroneDays = guildDethroneDays ? guildDethroneDays : 90;
            raidWideBloodlust = arenaRatingBySlot = true;
            // Weapons at 1700 (Blizzard, February 2026); shoulders as Burning Crusade Classic's first season asked.
            arenaRatingWeapons = arenaRatingWeapons ? arenaRatingWeapons : 1700;
            arenaRatingShoulders = arenaRatingShoulders ? arenaRatingShoulders : 2000;
            goto case "tbc-classic";
        case "tbc-classic":
            servicesChannel = dungeonEntryRules = professionRingEnchants = raidLootTrading = characterBoost = true;
            badgeCatchUp = badgeCatchUp ? badgeCatchUp : 2;
            sameFactionBattlegroundSeconds = sameFactionBattlegroundSeconds ? sameFactionBattlegroundSeconds : 120;
            arenaItemBans = unlimitedVendorRecipes = true;
            heroicEpicGemPercent = heroicEpicGemPercent ? heroicEpicGemPercent : 5;
            boostXpLevelGap = boostXpLevelGap ? boostXpLevelGap : 10;
            factionBalancePercent = factionBalancePercent ? factionBalancePercent : 60;
            return;
        case "wrath-classic":
            servicesChannel = boostCrowdControlImmunity = raidLootTrading = characterBoost = true;
            pickpocketsPerHour = pickpocketsPerHour ? pickpocketsPerHour : 300;
            boostXpLevelGap = boostXpLevelGap ? boostXpLevelGap : 10;
            factionBalancePercent = factionBalancePercent ? factionBalancePercent : 60;
            deathKnightWithoutLevel = accountMounts = ridingSkillMountSpeed = true;
            encounterResetCooldownMinutes = encounterResetCooldownMinutes ? encounterResetCooldownMinutes : 3;
            titanRuneProtocol = titanRuneProtocol ? titanRuneProtocol : 2;
            teamlessArena = true;
            return;
        default:
            assert(0); // (validate's)
        }
    }

    /// Throws if a rule is not for this server's client.
    void validate() const
    {
        enforce(preset == "" || ((preset == "tbc-classic" || preset == "tbc-anniversary") && isTbc)
            || (preset == "wrath-classic" && isWotlk),
            "classic_changes.preset must be \"tbc-classic\" or \"tbc-anniversary\" on 2.4.3, \"wrath-classic\" on 3.3.5a");
        enforce(!(icecrownBuffPercent || icecrownBuffRampStart) || isWotlk, "classic_changes.icecrown_buff_* are 3.3.5a's");
        enforce(icecrownBuffPercent % 5 == 0 && icecrownBuffPercent <= 30,
            "classic_changes.icecrown_buff_percent is 0 to 30, by fives");
        enforce(boostXpPercent <= 100, "classic_changes.boost_xp_percent must be at most 100");
        enforce(factionBalancePercent == 0 || (factionBalancePercent > 50 && factionBalancePercent < 100),
            "classic_changes.faction_balance_percent must be 0 or between 51 and 99");
        enforce(isWotlk || !(deathKnightWithoutLevel || accountMounts || ridingSkillMountSpeed
            || encounterResetCooldownMinutes), "classic_changes: death_knight_without_level, account_mounts, "
            ~ "riding_skill_mount_speed and encounter_reset_cooldown_minutes are 3.3.5a's");
        enforce(heroicEpicGemPercent <= 100 && (!heroicEpicGemPercent || (isTbc && !isWotlk)),
            "classic_changes.heroic_epic_gem_percent is 2.4.3's, 0 to 100");
        enforce(!characterBoost || isTbc, "classic_changes.character_boost is 2.4.3's and 3.3.5a's");
        enforce(titanRuneProtocol <= 2 && (!titanRuneProtocol || isWotlk) && titanRunePlayers >= 1 && titanRunePlayers <= 5
            && titanRuneHealthPercent <= 1000 && titanRuneDamagePercent <= 1000,
            "classic_changes.titan_rune_* are 3.3.5a's: protocol 0 to 2, players 1 to 5, percents up to 1000");
        enforce(badgeCatchUp <= 10 && (!badgeCatchUp || (isTbc && !isWotlk)), "classic_changes.badge_catch_up is 2.4.3's, 0 to 10");
        enforce(!arenaRatingBySlot || (isTbc && !isWotlk), "classic_changes.arena_rating_by_slot is 2.4.3's");
        enforce(!teamlessArena || isWotlk, "classic_changes.teamless_arena is 3.3.5a's");
        enforce(contentPhase <= 5 && (!contentPhase || (isTbc && !isWotlk)), "classic_changes.content_phase is 2.4.3's, 1 to 5");
        enforce(!(raidWideBloodlust || dungeonEntryRules || professionRingEnchants || arenaItemBans) || (isTbc && !isWotlk),
            "classic_changes: raid_wide_bloodlust, dungeon_entry_rules, profession_ring_enchants and arena_item_bans are 2.4.3's");
    }
}

unittest
{
    ClassicChanges rules;
    assert(rules.arenaRatingFor(3, 1950) == 1950, "the data's own");
    rules.arenaRatingBySlot = true;
    rules.arenaRatingShoulders = 2000;
    rules.arenaRatingWeapons = 1850;
    assert(rules.arenaRatingFor(3, 1950) == 2000 && rules.arenaRatingFor(17, 0) == 1850);
    assert(rules.arenaRatingFor(10, 1500) == 0, "the hands: none");
}

unittest
{
    ClassicChanges rules;
    assert(rules.phaseOpens(580), "no phases: all open");
    rules.contentPhase = 1;
    assert(rules.phaseOpens(532) && !rules.phaseOpens(548) && !rules.phaseOpens(580));
    rules.contentPhase = 3;
    assert(rules.phaseOpens(564) && !rules.phaseOpens(568));
    rules.contentPhase = 5;
    assert(rules.phaseOpens(580) && rules.phaseOpens(585));
}

unittest
{
    ClassicChanges rules;
    assert(rules.icecrownBuff(0, horde: true) == 0, "off");
    rules.icecrownBuffPercent = 30;
    assert(rules.icecrownBuff(0, horde: true) == 73_822 && rules.icecrownBuff(0, horde: false) == 73_828);
    rules.icecrownBuffRampStart = 1000;
    assert(rules.icecrownBuff(999, horde: false) == 0, "not yet");
    assert(rules.icecrownBuff(1000, horde: false) == 73_762, "5% at the start");
    assert(rules.icecrownBuff(1000 + 14 * 86_400, horde: true) == 73_818, "10% two weeks on");
    assert(rules.icecrownBuff(1000 + 400 * 86_400, horde: true) == 73_822, "30% at most");
}

unittest
{
    ClassicChanges rules;
    assert(rules.boostedXpShare(30) == 1, "off");
    rules.boostXpLevelGap = 10;
    assert(rules.boostedXpShare(9) == 1 && rules.boostedXpShare(10) == 0.1f);
}

unittest
{
    ClassicChanges none;
    none.validate();
    none.applyPreset();
    assert(!none.servicesChannel && !none.guildDethroneDays);
}
