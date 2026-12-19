/**
 * The game's rules that differ by client version, one table per version (docs/VERSIONS.md, "The rules seam"): the
 * level cap, what the races and classes are, the coefficients of the formulas that changed, the timers patches moved.
 * `rules` is this build's table, a constant: `rules.maxLevel`. Code asks the rule, not the version (`isTbc`,
 * `isWotlk`), so what differs is read side by side here, each value with the patch or source that set it; a value
 * that is not a rule (a wire constant, a client file's layout) is `byVersion!(classic, tbc, wotlk)`
 * (dmangos.clientversion). tools/harness/versions-lint.py counts the version tests left outside the seam.
 *
 * A rule is a value or a flag, never code: a formula reads its coefficients here and stays where it was.
 */
module dmangos.rules;

import dmangos.clientversion : ClientVersion, clientVersion;

@safe:

/// The rules of one client version (`rulesOf`).
struct Rules
{
    /// The expansion's last level (`MaxPlayerLevel`'s default; the level the client shows as the last).
    uint maxLevel;
    /// The playable races (a bit each: `1 << (race - 1)`) and classes. 2.4.3: and the Blood Elf (10) and the Draenei
    /// (11); 3.3.5a: and the Death Knight (6).
    uint playableRaces, playableClasses;
    /// Whether the Death Knight is a class: its talent points come from its quests, its attack power is a warrior's.
    bool deathKnights;
    /// The level a GM's `.character boost` reaches (0: none on 1.12).
    uint boostLevel;
    /// A boost's riding skill, its bags (an item) and its gold.
    uint boostRiding, boostBag, boostGold;

    /// Health regenerated not standing, times standing's: a third more (WoWWiki "Health regeneration": "increased
    /// by 33% while sitting"); 2.4.3: half again (CMaNGOS-tbc `RegenerateHealth`).
    float sittingHealthRegen;
    /// Seconds a character holds its breath: a minute until patch 3.0.2 ("changed from 60 seconds to 3 minutes").
    uint breathSeconds;

    /// The level from which a kill is grey nine levels below (0: never; 1.12: a fifth below, all the way). The
    /// Burning Crusade made level 60's 47 a 51 (Wowpedia "Mob experience"; CMaNGOS-tbc `GetGrayLevel`).
    uint grayNineBelowFrom;
    /// The level above which a quest's money at the cap is divided more (0: never): 2.4.3's Outland quests
    /// (CMaNGOS-tbc `Quest::XPValue`).
    uint questMoneyDividedAbove;

    /// Melee attack power per point of a shaman's strength and agility (3.3.5a: a rogue's, the cores' estimate,
    /// TrinityCore).
    float shamanApPerStrength, shamanApPerAgility;
    /// Ranged attack power per point of a hunter's agility (patch 2.0.1: "1 Agility will now grant 1 Ranged Attack
    /// Power"; 1.12: 2).
    float hunterRangedApPerAgility;

    /// What the weapon must beat the capped defense by for a crushing blow: three levels; 3.3.5a four, so that a raid
    /// boss no longer crushes a tank of the highest level (the cores agree).
    int crushDeficit;
    /// Whether a creature never dazes a player of up to level 5, and one of up to 10 half as often (3.3.5a's).
    bool lowLevelsHardlyDazed;
    /// Percent of glancing blows a point of defense over the skill adds (2.1.0's "far rarer": CMaNGOS-tbc
    /// `CalculateEffectiveGlanceChance`; 3.3.5a's formula is its own), and a wand class's base from level 30 (the
    /// others' is 10; the same source).
    int glancePerPoint, wandGlanceFrom30;
    /// Whether the wand classes' glancing blows do less (until patch 3.3.0: "Mage, warlock and priest melee attacks no
    /// longer have increased glancing").
    bool wandUsersGlanceWorse;
    /// How many times resilience's percent a crit does less, and at most how much less (patch 3.0.3: "increased from
    /// 30% to 33%", "from 2 times ... to 2.2 times").
    float resilienceCritFactor, resilienceCritMost;
    /// Whether resilience takes off all a player's damage (3.3.5a's), not that over time and crits alone.
    bool resilienceCutsAllDamage;
    /// Whether an attacker's level above 59 counts four and a half more against armor (CMaNGOS-tbc
    /// `CalcArmorReducedDamage`; the wiki's A / (A + 467.5 L - 22167.5)).
    bool armorSteeperAbove59;
    /// Whether the rage of a blow dealt counts the weapon's speed (patch 2.0.1; CMaNGOS-tbc `Player::RewardRage`).
    bool rageCountsWeaponSpeed;
    /// Strength for a point of block value, and the points taken off (docs/research/rules-second-pass.md, 353).
    float strengthPerBlock, strengthBlockLess;
    /// Whether the percent auras take the whole block value, not the shield's own alone (the same document).
    bool blockPercentOnAll;
    /// Whether the hit, crit and haste ratings of items serve spells too (patch 3.0.2 made one rating of each).
    bool ratingsServeSpells;
    /// Whether each recovery category has a global cooldown of its own.
    bool globalCooldownByCategory;

    /// The shortest auction, in hours, and the lengths an auction may have in it (2.4.3: CMaNGOS-tbc
    /// `MIN_AUCTION_TIME`).
    uint minAuctionHours;
    uint[3] auctionLengths;
    /// The deposit, times the house's percentage of the price for each shortest span (2.4.3: three times 1.12's
    /// rate for each 12 hours; CMaNGOS-tbc `GetAuctionDeposit`).
    uint auctionDepositTimes;

    /// What a kill adds to five times the player's level, by the map's expansion (0, 1, 2): 2.4.3's Burning Crusade
    /// content 235, not 45 (CMaNGOS-tbc `BaseGain`); 3.3.5a's Northrend 580 (TrinityCore's `BaseGain`; Wowpedia "Mob
    /// experience": the cores' estimate).
    uint[3] killBaseGain;
    /// An elite's experience in a five-player instance, times a normal creature's (Wowpedia "Mob experience":
    /// "elites in instances give 2.5 * XP when solo-ed"; 3.3.5a: TrinityCore 3.3.5's `Trinity::XP::Gain`).
    float eliteDungeonFactor;

    /// Seconds a battleground's invitation lasts, and after which the invited are reminded. 3.3.5a: patch 3.2.2's
    /// "reduced to 40 seconds when not already in a Battleground".
    uint battlegroundInviteSeconds, battlegroundRemindSeconds;
    /// The battlegrounds a player may queue for at once (patch 3.2.2: "no more than two Battlegrounds at a time";
    /// TrinityCore 3.3.5's `PLAYER_MAX_BATTLEGROUND_QUEUES`).
    uint battlegroundQueues;
    /// The most arena points a player holds.
    uint arenaPointCap;
    /// Kalimdor's rifts escalate in waves before their elemental lords arrive.
    bool elementalInvasionStages;
    /// Eligible creatures shorten successive taunts and become temporarily immune.
    bool npcTauntDiminishes;
    /// Flight masters dismiss pets, with a Soul Shard returned for a paid warlock summon.
    bool taxiDismissesPets;
}

/// Each version's rules, in `ClientVersion`'s order.
immutable Rules[3] rulesOf = [
    ClientVersion.classic: Rules(
        maxLevel: 60,
        taxiDismissesPets: true,
        elementalInvasionStages: true,
        playableRaces: 0xFF,
        playableClasses: classBits(1, 2, 3, 4, 5, 7, 8, 9, 11),
        deathKnights: false,
        boostLevel: 0,
        boostRiding: 75, boostBag: 4499, boostGold: 20,
        sittingHealthRegen: 4.0f / 3,
        breathSeconds: 60,
        grayNineBelowFrom: 0,
        questMoneyDividedAbove: 0,
        shamanApPerStrength: 2, shamanApPerAgility: 0,
        hunterRangedApPerAgility: 2,
        crushDeficit: 15,
        lowLevelsHardlyDazed: false,
        glancePerPoint: 2,
        wandGlanceFrom30: 30,
        wandUsersGlanceWorse: true,
        resilienceCritFactor: 2, resilienceCritMost: 0.30f,
        resilienceCutsAllDamage: false,
        armorSteeperAbove59: false,
        rageCountsWeaponSpeed: false,
        strengthPerBlock: 20, strengthBlockLess: 1,
        blockPercentOnAll: false,
        ratingsServeSpells: false,
        globalCooldownByCategory: false,
        minAuctionHours: 2, auctionLengths: [1, 4, 12],
        auctionDepositTimes: 1,
        killBaseGain: [45, 45, 45], eliteDungeonFactor: 2.5f,
        battlegroundInviteSeconds: 80, battlegroundRemindSeconds: 60,
        battlegroundQueues: 3,
        arenaPointCap: 5_000,
    ),
    ClientVersion.tbc: Rules(
        maxLevel: 70,
        playableRaces: 0x6FF,
        playableClasses: classBits(1, 2, 3, 4, 5, 7, 8, 9, 11),
        deathKnights: false,
        boostLevel: 58,
        boostRiding: 75, boostBag: 4499, boostGold: 20,
        sittingHealthRegen: 1.5f,
        breathSeconds: 60,
        grayNineBelowFrom: 60,
        questMoneyDividedAbove: 60,
        shamanApPerStrength: 2, shamanApPerAgility: 0,
        hunterRangedApPerAgility: 1,
        crushDeficit: 15,
        lowLevelsHardlyDazed: false,
        glancePerPoint: 1,
        wandGlanceFrom30: 10,
        wandUsersGlanceWorse: true,
        resilienceCritFactor: 2, resilienceCritMost: 0.30f,
        resilienceCutsAllDamage: false,
        armorSteeperAbove59: true,
        rageCountsWeaponSpeed: true,
        strengthPerBlock: 20, strengthBlockLess: 0,
        blockPercentOnAll: true,
        ratingsServeSpells: false,
        globalCooldownByCategory: false,
        minAuctionHours: 12, auctionLengths: [1, 2, 4],
        auctionDepositTimes: 3,
        killBaseGain: [45, 235, 235], eliteDungeonFactor: 2.5f,
        battlegroundInviteSeconds: 80, battlegroundRemindSeconds: 60,
        battlegroundQueues: 3,
        arenaPointCap: 5_000,
    ),
    ClientVersion.wotlk: Rules(
        npcTauntDiminishes: true,
        maxLevel: 80,
        playableRaces: 0x6FF,
        playableClasses: classBits(1, 2, 3, 4, 5, 6, 7, 8, 9, 11),
        deathKnights: true,
        boostLevel: 70,
        boostRiding: 225, boostBag: 30_744, boostGold: 100,
        sittingHealthRegen: 1.5f,
        breathSeconds: 180,
        grayNineBelowFrom: 60,
        questMoneyDividedAbove: 60,
        shamanApPerStrength: 1, shamanApPerAgility: 1,
        hunterRangedApPerAgility: 1,
        crushDeficit: 20,
        lowLevelsHardlyDazed: true,
        glancePerPoint: 1,
        wandGlanceFrom30: 10,
        wandUsersGlanceWorse: false,
        resilienceCritFactor: 2.2f, resilienceCritMost: 0.33f,
        resilienceCutsAllDamage: true,
        armorSteeperAbove59: true,
        rageCountsWeaponSpeed: true,
        strengthPerBlock: 2, strengthBlockLess: 10,
        blockPercentOnAll: true,
        ratingsServeSpells: true,
        globalCooldownByCategory: true,
        minAuctionHours: 12, auctionLengths: [1, 2, 4],
        auctionDepositTimes: 3,
        killBaseGain: [45, 235, 580], eliteDungeonFactor: 2.75f,
        battlegroundInviteSeconds: 40, battlegroundRemindSeconds: 20,
        battlegroundQueues: 2,
        arenaPointCap: 10_000,
    ),
];

/// This build's rules.
enum Rules rules = rulesOf[clientVersion];

/// The mask of classes `ids` (`1 << (id - 1)` each).
private uint classBits(uint[] ids...) pure nothrow
{
    uint mask;
    foreach (id; ids)
        mask |= 1u << (id - 1);
    return mask;
}

unittest
{
    // The tables say what the code said before them.
    static assert(rulesOf[ClientVersion.classic].playableClasses == 0x5DF);
    static assert(rulesOf[ClientVersion.wotlk].playableClasses == 0x5FF);
    static assert(rules.maxLevel == [60, 70, 80][clientVersion]);
}
