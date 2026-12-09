/**
 * 3.3.5a's achievements: what a player has earned, and its criteria's progress. The client's Achievement.dbc and
 * Achievement_Criteria.dbc say what each needs; the criteria types' meanings are the descriptions the client's data
 * gives them (type 5 "Reach level 10", 9 "Complete 50 quests", 27 a quest, 34 a spell, 36 an item, 46 "Exalted with
 * ...", 47 "5 reputations to exalted", 113 "Get 50000 honorable kills", 7 a skill raised, 8 another achievement, 0 a
 * creature killed, 40 "Become a journeyman cook", 75 "Obtain 15 companion pets", 112 "Learn 25 cooking recipes"). An achievement is earned when its criteria are met: all of them, or its `minimumCriteria` (the
 * criteria of `sharesCriteria`'s if it names one).
 *
 * Statistics (the client's category 1 and below, and counters, flag 0x1: `IsRealAchievement` false) are never
 * earned; their criteria of the types tracked count on past their quantity, as the Statistics tab shows them.
 * Not here yet: realm firsts (flags 0x100, 0x200); criteria with a start, fail or timer event; the other types.
 * A dungeon's or raid's kill counts in its heroic or 25-player category only there, in the others only not there
 * (the categories' names: "Lich King Heroic", "... 25-Player Raid").
 */
module dmangos.world.character.achievements;

import dmangos.world.data.clientdata : AchievementCriteriaEntry, AchievementEntry, ClientData;
import dmangos.clientversion : isWotlk;
import dmangos.protocol.packet : Packet;
import dmangos.world.character.player : PlayerState;

/// The criteria types tracked (the client's data's descriptions; see the module documentation).
enum CriteriaType : uint
{
    killCreature = 0,
    reachLevel = 5,
    reachSkillLevel = 7,
    completeAchievement = 8,
    completeQuestCount = 9,
    completeQuest = 27,
    learnSpell = 34,
    ownItem = 36,
    gainReputation = 46,
    exaltedReputations = 47,
    learnSkillLevel = 40,      /// "Become a journeyman cook": the skill's cap, in tiers of 75
    learnSkillLineSpells = 75, /// "Obtain 15 companion pets": spells known of a skill line
    learnSkillLineRecipes = 112, /// "Learn 25 cooking recipes": ditto, a profession's
    honorableKills = 113,
    completeQuestsInZone = 11, /// "Loremaster of Dragonblight": quests done of a zone (`ZoneOrSort`)
    exploreArea = 43,
    equipItem = 57,            /// "Equip the Sword of a Thousand Truths": worn now (it is earned on equipping)
    // Counted as they happen (`counted`), not from the player's state:
    castSpell = 29,            /// a spell cast (go), its id the asset
    useItem = 41,              /// an item used, its entry
    lootItem = 42,             /// an item looted, its entry; counted by the stack
    doEmote = 54,              /// a text emote, its id (`/hug`)
    useGameObject = 68,        /// an object used, its entry
    beSpellTarget = 28,        /// a spell landed on the player, its id (TrinityCore's `BE_SPELL_TARGET`)
    gainAura = 69,             /// an aura the player gained, its spell's id
    fishInGameObject = 72,     /// a fishing pool fished, its entry
    castSpell2 = 110,          /// a spell of the player's landed on a target, its id (one count a target)
    // (Of the PvP types, those none of whose criteria has a TrinityCore `achievement_criteria_data` condition: won
    // battlegrounds (1), killing blows (56), honorable kills (35), rated wins (37) and duels won (76) have some, not
    // evaluated yet, and stay uncounted.)
    completeBattleground = 15, /// a battleground (or arena) fought to its end, its map
    winArena = 32,             /// a rated arena match won, its map
    honorableKillAtArea = 31,  /// an honorable kill in an area, its id
    honorableKillClass = 52,   /// ditto of a class, its id
    honorableKillRace = 53,    /// ditto of a race, its id
    loseDuel = 77,             /// a duel lost
}

/// Whether criteria of `type` count as things happen (a kill, an item used), not from the player's state at a scan.
bool countedAsTheyHappen(uint type) pure nothrow @nogc @safe
{
    with (CriteriaType)
        switch (type)
        {
        case killCreature, castSpell, useItem, lootItem, doEmote, useGameObject, beSpellTarget, gainAura,
                fishInGameObject, castSpell2, completeBattleground, winArena, honorableKillAtArea, honorableKillClass,
                honorableKillRace, loseDuel:
            return true;
        default:
            return false;
        }
}

/// The achievement's flags (Achievement.dbc): a counter (statistic), realm firsts.
enum uint achievementCounter = 0x1, realmFirstReach = 0x100, realmFirstKill = 0x200;

/// The categories whose kills need a heroic (or 25-player) instance, and those that need a normal one
/// (Achievement_Category.dbc: "Lich King Heroic", "... 25-Player Raid"; "Lich King Dungeon", "... 10-Player Raid").
immutable uint[] heroicCategories = [14921, 14923, 14962, 15002, 15042];
/// ditto
immutable uint[] normalCategories = [14806, 14922, 14961, 15001, 15041];

/// The statistics' category (Achievement_Category.dbc 1): its achievements are never earned (`IsRealAchievement`).
enum uint statisticsCategory = 1;

/// The client's data, indexed: the tracked criteria by type, and each achievement's criteria.
final class AchievementIndex
{
    const(AchievementCriteriaEntry)*[][uint] byType;  /// tracked criteria, by type
    const(AchievementCriteriaEntry)*[][uint] ofAchievement; /// every criterion, by its achievement
    const(AchievementEntry)*[] earnable; /// the achievements that may be earned here
    bool[uint] statistics; /// the statistics (achievements never earned, whose criteria count on)

    this(const ClientData client)
    {
        import std.algorithm.searching : canFind;
        import std.traits : EnumMembers;

        bool[uint] realmFirst;
        bool underStatistics(uint category)
        {
            foreach (_; 0 .. 8)
            {
                if (category == statisticsCategory)
                    return true;
                const row = client.achievementCategories.lookup(category);
                if (row is null || row.parent <= 0)
                    return false;
                category = cast(uint) row.parent;
            }
            return false;
        }

        foreach (ref a; client.achievements.rows)
            if (a.flags & (realmFirstReach | realmFirstKill))
                realmFirst[a.id] = true;
            else if ((a.flags & achievementCounter) || underStatistics(a.category))
                statistics[a.id] = true;
            else
                earnable ~= &a;
        foreach (ref c; client.achievementCriteria.rows)
        {
            ofAchievement[c.achievement] ~= &c;
            if (c.achievement in realmFirst || c.startEvent || c.failEvent || c.timerTime)
                continue;
            if (![EnumMembers!CriteriaType].canFind(c.type))
                continue;
            byType[c.type] ~= &c;
        }
    }

    /// The criteria an achievement counts: its own, or those of the one it shares.
    const(AchievementCriteriaEntry)*[] criteriaOf(const(AchievementEntry)* a) const
    {
        if (auto list = (a.sharesCriteria ? a.sharesCriteria : a.id) in ofAchievement)
            return cast(const(AchievementCriteriaEntry)*[]) *list;
        return null;
    }
}

/// What a criterion's counter must reach (a quantity of 0: once).
ulong needed(const(AchievementCriteriaEntry)* c) pure nothrow @nogc @safe
{
    return c.quantity ? c.quantity : 1;
}

/// The packed time the client reads (`secsToTimeBitFields`), of a unix time, local.
uint packedTime(long unixTime)
{
    import std.datetime.systime : SysTime, unixTimeToStdTime;

    const t = SysTime(unixTimeToStdTime(unixTime));
    return (t.year - 2000) << 24 | (t.month - 1) << 20 | (t.day - 1) << 14 | t.dayOfWeek << 11 | t.hour << 6
        | t.minute;
}

/// What a player's achievements need of it.
interface AchievementHolder
{
    /// The player's state, while it is in the world (null before).
    @property PlayerState state();

    /// `packet` to the player's client.
    void deliver(const Packet packet);

    /// `packet` to the player and everyone who sees it (an achievement earned).
    void toSelfAndWatchers(const Packet packet);

    /// Achievement `id` earned: its reward given (3.3.5a: its title and its letter).
    void achievementRewarded(uint id);
}

/// A player's achievements; see the module documentation.
final class Achievements
{
    import dmangos.protocol.achievement : CriterionProgress, EarnedAchievement;
    import dmangos.protocol.packet : Packet;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.core.worldenvironment : WorldEnvironment;

    private WorldEnvironment env;
    private static AchievementIndex[const(ClientData)] indexes;
    private AchievementHolder holder;
    private uint[uint] earned;     /// achievement → unix time
    private ulong[uint] counters;  /// criterion → counter
    private uint[uint] moved;      /// criterion → unix time
    private bool loaded;
    private uint sinceScan;
    private size_t questCount; // (a scan's)
    private ulong[uint] skillLineSpells; // (a scan's: spells known by skill line)
    private ulong[int] questsByZone; // (a scan's: quests done, by their zone; null till counted)

    /// The scan of the criteria the player's state decides, each so often.
    enum uint scanMs = 5000;

    ///
    this(WorldEnvironment env, AchievementHolder holder)
    {
        this.env = env;
        this.holder = holder;
    }

    private AchievementIndex index()
    {
        return indexFor(env.clientData);
    }

    /// The index of `data`: one for each set of client data (per thread), so two worlds' data never share one.
    private static AchievementIndex indexFor(const(ClientData) data)
    {
        if (auto found = data in indexes)
            return *found;
        return indexes[data] = new AchievementIndex(data);
    }

    /// At login (or after a handoff): what was saved, then what the player meets already, without a toast.
    void load()
    {
        auto player = holder.state;
        if (player is null || loaded)
            return;
        auto records = env.worldDatabase.loadAchievements(player.lowGuid);
        earned = records.earned;
        counters = records.counters;
        moved = records.moved;
        loaded = true;
        scan(announce: false);
    }

    /// `SMSG_ALL_ACHIEVEMENT_DATA`'s lists (or another's, for the inspect frame).
    void lists(out EarnedAchievement[] achievements, out CriterionProgress[] progress) const
    {
        foreach (id, date; earned)
            achievements ~= EarnedAchievement(id, packedTime(date));
        foreach (id, counter; counters)
            progress ~= CriterionProgress(id, counter, packedTime(moved.get(id, 0)));
    }

    /// Each update: the state's criteria, every `scanMs`.
    void update(uint elapsedMs)
    {
        sinceScan += elapsedMs;
        if (!loaded || sinceScan < scanMs)
            return;
        sinceScan = 0;
        scan(announce: true);
    }

    /// A creature of `entry` killed with the player's credit, in a heroic (or 25-player) instance or not.
    void killed(uint entry, bool heroic)
    {
        import std.algorithm.searching : canFind;

        if (!loaded)
            return;
        bool[uint] touched;
        foreach (c; index.byType.get(CriteriaType.killCreature, null))
        {
            if (c.asset != entry || !mayCount(c.achievement))
                continue;
            const a = env.clientData.achievements.lookup(c.achievement);
            if (a is null || (heroic && normalCategories.canFind(a.category))
                    || (!heroic && heroicCategories.canFind(a.category)))
                continue;
            if (progress(c, counters.get(c.id, 0) + 1, true))
                touched[c.achievement] = true;
        }
        settle(touched, true);
    }

    /**
     * Something counted as it happens (`countedAsTheyHappen`: an item used, an object, an emote, a spell cast): the
     * criteria of `type` for `asset` go up by `amount`. Criteria with more conditions (TrinityCore's
     * `achievement_criteria_data`: a zone, a target, a script) count here without them.
     */
    void counted(CriteriaType type, uint asset, uint amount = 1)
    {
        if (!loaded)
            return;
        bool[uint] touched;
        foreach (c; index.byType.get(type, null))
            if (c.asset == asset && mayCount(c.achievement) && progress(c, counters.get(c.id, 0) + amount, announce: true))
                touched[c.achievement] = true;
        if (touched.length)
            settle(touched, announce: true);
    }

    /// Whether the player has earned `achievement`.
    bool has(uint achievement) const
    {
        return (achievement in earned) !is null;
    }

    // The player's side, and not yet earned.
    private bool mayCount(uint achievement)
    {
        import dmangos.world.data.clientdata : Team;

        if (achievement in earned)
            return false;
        const a = env.clientData.achievements.lookup(achievement);
        if (a is null || a.faction < 0)
            return a !is null;
        const team = env.clientData.teamForRace(holder.state.race);
        return (a.faction == 0) == (team == Team.horde);
    }

    // A criterion's counter set (never lowered); whether it moved.
    private bool progress(const(AchievementCriteriaEntry)* c, ulong value, bool announce)
    {
        import dmangos.protocol.achievement : criteriaUpdate;

        const old = counters.get(c.id, 0);
        if (value <= old)
            return false;
        // (a counter past what is needed shows no more; a statistic's counts on)
        if (old >= needed(c) && c.achievement !in index.statistics)
            return false;
        const now = env.unixTime;
        counters[c.id] = value;
        moved[c.id] = cast(uint) now;
        auto player = holder.state;
        env.worldDatabase.saveCriterion(player.lowGuid, c.id, value, cast(uint) now);
        if (announce)
            holder.deliver(criteriaUpdate(player.guid, CriterionProgress(c.id, value, packedTime(now))));
        return true;
    }

    // The achievements whose criteria moved, earned if they are met; then those that count them.
    private void settle(bool[uint] touched, bool announce)
    {
        import dmangos.protocol.achievement : achievementEarned;

        while (touched.length)
        {
            bool[uint] next;
            foreach (ref a; index.earnable)
            {
                const counts = a.sharesCriteria ? a.sharesCriteria : a.id;
                if ((counts !in touched && a.id !in touched) || a.id in earned || !mayCount(a.id) || !met(a))
                    continue;
                const now = env.unixTime;
                earned[a.id] = cast(uint) now;
                auto player = holder.state;
                env.worldDatabase.saveAchievement(player.lowGuid, a.id, cast(uint) now);
                if (announce)
                    holder.toSelfAndWatchers(achievementEarned(player.guid, a.id, packedTime(now)));
                holder.achievementRewarded(a.id);
                // Those that count this one (type 8).
                foreach (c; index.byType.get(CriteriaType.completeAchievement, null))
                    if (c.asset == a.id && mayCount(c.achievement) && progress(c, 1, announce))
                        next[c.achievement] = true;
            }
            touched = next;
        }
    }

    private bool met(const(AchievementEntry)* a)
    {
        const criteria = index.criteriaOf(a);
        if (criteria.length == 0)
            return false;
        size_t done;
        foreach (c; criteria)
            if (counters.get(c.id, 0) >= needed(c))
                ++done;
        return done >= (a.minimumCriteria ? a.minimumCriteria : criteria.length);
    }

    // The criteria the player's state decides.
    private void scan(bool announce)
    {
        auto player = holder.state;
        if (player is null)
            return;
        bool[uint] touched;
        questCount = questCount.max;
        skillLineSpells = null;
        questsByZone = null;
        foreach (type, list; index.byType)
        {
            if (countedAsTheyHappen(type))
                continue;
            foreach (c; list)
                if (mayCount(c.achievement) && progress(c, stateOf(player, c), announce))
                    touched[c.achievement] = true;
        }
        if (!announce) // at login, those met already but not yet earned
            foreach (ref a; index.earnable)
                touched[a.id] = true;
        settle(touched, announce);
    }

    // What the player's state gives a criterion's counter.
    private ulong stateOf(PlayerState player, const(AchievementCriteriaEntry)* c)
    {
        final switch (cast(CriteriaType) c.type)
        {
        case CriteriaType.killCreature, CriteriaType.castSpell, CriteriaType.useItem, CriteriaType.lootItem,
                CriteriaType.doEmote, CriteriaType.useGameObject, CriteriaType.beSpellTarget, CriteriaType.gainAura,
                CriteriaType.fishInGameObject, CriteriaType.castSpell2, CriteriaType.completeBattleground,
                CriteriaType.winArena, CriteriaType.honorableKillAtArea, CriteriaType.honorableKillClass,
                CriteriaType.honorableKillRace, CriteriaType.loseDuel:
            return 0; // (counted as they happen)
        case CriteriaType.reachLevel:
            return player.level;
        case CriteriaType.reachSkillLevel:
            return player.skillRank(c.asset);
        case CriteriaType.completeAchievement:
            return has(c.asset) ? 1 : 0;
        case CriteriaType.completeQuestCount:
            if (questCount == questCount.max)
                questCount = player.questsRewarded().length;
            return questCount;
        case CriteriaType.completeQuest:
            return questRewarded(player, c.asset) ? 1 : 0;
        case CriteriaType.learnSpell:
            return player.knowsSpell(c.asset) ? 1 : 0;
        case CriteriaType.ownItem:
            return player.inventory is null ? 0 : player.inventory.count(c.asset, true);
        case CriteriaType.gainReputation:
            return player.reputation is null ? 0 : cast(ulong) max(0, player.reputation.standingWith(c.asset));
        case CriteriaType.exaltedReputations:
            return exalted(player);
        case CriteriaType.learnSkillLevel:
            return player.skillValue(c.asset)[1] / 75;
        case CriteriaType.learnSkillLineSpells, CriteriaType.learnSkillLineRecipes:
            if (const known = c.asset in skillLineSpells)
                return *known;
            ulong n;
            foreach (spell; player.spells)
                foreach (ability; env.clientData.abilitiesForSpell(spell))
                    if (ability.skillId == c.asset)
                    {
                        ++n;
                        break;
                    }
            skillLineSpells[c.asset] = n;
            return n;
        case CriteriaType.completeQuestsInZone:
            if (questsByZone is null)
            {
                questsByZone[0] = 0; // (counted)
                foreach (id; player.questsRewarded())
                    if (const q = env.worldData.quests.quest(id))
                        ++questsByZone[q.zoneOrSort];
            }
            return questsByZone.get(cast(int) c.asset, 0);
        case CriteriaType.equipItem:
        {
            import dmangos.world.core.defines : equipmentSlotEnd;

            if (player.inventory !is null)
                foreach (ubyte slot; 0 .. equipmentSlotEnd)
                    if (const item = player.inventory.equipped(slot))
                        if (item.proto !is null && item.proto.entry == c.asset)
                            return 1;
            return 0;
        }
        case CriteriaType.exploreArea:
            return explored(player, c.asset) ? 1 : 0;
        case CriteriaType.honorableKills:
            static if (isWotlk)
            {
                import dmangos.world.objects.updatefields : PLAYER_FIELD_LIFETIME_HONORABLE_KILLS;

                return cast(uint) player.values.get!PLAYER_FIELD_LIFETIME_HONORABLE_KILLS;
            }
            else
                return 0;
        }
    }

    /**
     * Whether the player explored an area of world map piece `overlay` (WorldMapOverlay.dbc), by the areas' explore
     * flags (`PLAYER_EXPLORED_ZONES_1`'s bits: TrinityCore 3.3.5's `ACHIEVEMENT_CRITERIA_TYPE_EXPLORE_AREA`).
     */
    private bool explored(PlayerState player, uint overlay)
    {
        const piece = env.clientData.worldMapOverlays.lookup(overlay);
        if (piece is null)
            return false;
        foreach (id; piece.areas)
            if (id)
                if (const area = env.clientData.areas.lookup(id))
                    if (player.values.explored(area.exploreFlag))
                        return true;
        return false;
    }

    private static bool questRewarded(PlayerState player, uint quest)
    {
        if (quest in player.data.rewardedQuests)
            return true;
        if (auto q = quest in player.questStatus)
            return q.rewarded;
        return false;
    }

    // The factions at exalted (42,000 standing and above).
    private ulong exalted(PlayerState player)
    {
        enum int exaltedStanding = 42_000;
        if (player.reputation is null)
            return 0;
        ulong n;
        foreach (ref f; env.clientData.factions.rows)
            if (f.reputationListId >= 0 && player.reputation.standingWith(&f) >= exaltedStanding)
                ++n;
        return n;
    }

    private static int max(int a, int b) pure nothrow @nogc @safe
    {
        return a > b ? a : b;
    }
}

unittest
{
    import std.datetime.systime : SysTime;
    import std.datetime.date : DateTime;

    const t = SysTime(DateTime(2026, 12, 6, 5, 30, 0)).toUnixTime;
    const bits = packedTime(t);
    assert(bits >> 24 == 26 && ((bits >> 20) & 0xF) == 11 && ((bits >> 14) & 0x3F) == 5);
    assert(((bits >> 6) & 0x1F) == 5 && (bits & 0x3F) == 30);
}

/// Two worlds' client data, in either order, each its own index (the audit of 2026-12-06).
unittest
{
    import dmangos.world.data.clientdata : ClientData;

    auto first = new ClientData, second = new ClientData;
    auto a = Achievements.indexFor(first), b = Achievements.indexFor(second);
    assert(a !is b && Achievements.indexFor(first) is a && Achievements.indexFor(second) is b);
}
