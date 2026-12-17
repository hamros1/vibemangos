/**
 * The `conditions` table: requirements that gossip menus, gossip options, trainer spells and vendor
 * items name by id, and whether a player meets them.
 *
 * A condition checks a player (its items, skills, spells, quests, reputation, race, class, level,
 * zone, death, combat), or
 * combines other conditions with AND, OR and NOT. The ones that need systems this server does not
 * have yet (world states, world scripts, encounters) are never met: a menu option that needs one stays hidden, which errs
 * towards showing less. Each such type is logged once.
 */
module dmangos.world.data.conditions;

import std.typecons : Flag, No, Yes;

import dmangos.world.spells.ids;

import dmangos.log;
import dmangos.world.data.clientdata : ClientData, Team;
import dmangos.world.character.player : PlayerState;
import dmangos.world.data.clientdata : teamFaction;

/// What a condition checks: the `conditions.type` column's values.
enum ConditionType : int
{
    not = -3,
    or = -2,
    and = -1,
    none = 0,
    aura = 1,
    item = 2,
    itemEquipped = 3,
    areaId = 4,
    reputationRankMin = 5,
    team = 6,
    skill = 7,
    questRewarded = 8,
    questTaken = 9,
    adCommissionAura = 10,
    pvpRank = 11,
    activeGameEvent = 12,
    areaFlag = 13,
    raceClass = 14,
    level = 15,
    spell = 17,
    instanceScript = 18,
    questAvailable = 19,
    questNone = 22,
    itemWithBank = 23,
    activeHoliday = 26,
    learnableAbility = 28,
    skillBelow = 29,
    reputationRankMax = 30,
    completedEncounter = 31,
    lastWaypoint = 33,
    experience = 34, /// value1: 1 while the player gains experience, 0 while it has stopped
    gender = 35,
    deadOrAway = 36,
    creatureInRange = 37,
    pvpScript = 38,
    spawnCount = 39,
    worldScript = 40,
    worldState = 42,
    isInCombat = 43,
    achievement = 44,
    dailyQuestDone = 45,
    difficultyMask = 46,
    creatureNearPlayer = 47,
}

/// A `conditions` row.
struct Condition
{
    uint entry;
    int type;
    uint value1;
    uint value2;
    uint value3;
    uint value4;
    uint flags;
}

/// The columns of `Condition`.
enum conditionQuery = "SELECT id, type, value_1, value_2, value_3, value_4, flags FROM world_condition";

private enum : uint
{
    conditionFlagReverseResult = 0x1, // CONDITION_FLAG_REVERSE_RESULT
    conditionFlagSwapTargets = 0x2,   // CONDITION_FLAG_SWAP_TARGETS
}

/// Who a condition is checked for, and what is around the object that asks (a creature, for gossip).
struct ConditionSubject
{
    const(PlayerState) player;

    /// Whether a living creature of this entry is within range yards of the source; null when there is no source.
    bool delegate(uint entry, float range) creatureInRange;

    /// An instance-defined condition, and the source creature's last visited waypoint.
    bool delegate(uint id) instanceCondition;
    uint waypoint;
    bool delegate(uint id, uint expected) worldCondition;
    int delegate(uint id) worldState;
    bool delegate(uint id) completedEncounter;
    bool delegate(uint zone, uint team) pvpScript;
    bool delegate(uint id) achievementEarned;
    bool delegate(uint id) dailyQuestDone;
    bool delegate(uint entry, float range) creatureNearPlayer;
    ubyte difficulty;
}

/// Signed comparison shared by condition rows and binary world-state expressions.
package bool compareConditionOperands(uint op, int lhs, int rhs)
{
    switch (op)
    {
    case 1: return lhs == rhs;
    case 2: return lhs != rhs;
    case 3: return lhs < rhs;
    case 4: return lhs <= rhs;
    case 5: return lhs > rhs;
    case 6: return lhs >= rhs;
    default: return false;
    }
}

/// See the module documentation.
final class Conditions
{
    private Condition[uint] entries;
    private bool[int] reported; // unsupported types already logged

    /// Whether a game event is active, and whether one of a holiday is (`dmangos.world.events.gameevents`); null: none is.
    bool delegate(uint id) eventActive, holidayActive;

    ///
    this(const(Condition)[] rows)
    {
        foreach (row; rows)
            entries[row.entry] = row;
    }

    /// The rows loaded.
    @property size_t length() const
    {
        return entries.length;
    }

    /// Whether condition `id` holds; 0 always does, an unknown id never.
    bool satisfied(uint id, const ref ConditionSubject subject, const ClientData client)
    {
        return id == 0 || (subject.player !is null || canCheckWithoutPlayer(id, 0))
            && meets(id, subject, client, 0);
    }

private:
    bool meets(uint id, const ref ConditionSubject subject, const ClientData client, uint depth)
    {
        const condition = id in entries;
        if (condition is null || depth > 16) // a missing or circular reference: not met
            return false;
        if ((condition.flags & conditionFlagSwapTargets) && !isLogic(condition.type))
            return unsupported(condition.type, "with swapped targets");
        const result = evaluate(*condition, subject, client, depth);
        return (condition.flags & conditionFlagReverseResult) ? !result : result;
    }

    private bool canCheckWithoutPlayer(uint id, uint depth) const
    {
        auto condition = id in entries;
        if (condition is null || depth > 16)
            return false;
        const ref c = *condition;
        with (ConditionType) switch (c.type)
        {
        case not:
            return canCheckWithoutPlayer(c.value1, depth + 1);
        case or, and:
            return canCheckWithoutPlayer(c.value1, depth + 1) && canCheckWithoutPlayer(c.value2, depth + 1)
                && (!c.value3 || canCheckWithoutPlayer(c.value3, depth + 1))
                && (!c.value4 || canCheckWithoutPlayer(c.value4, depth + 1));
        case none, worldScript, worldState, instanceScript, lastWaypoint, creatureInRange, activeGameEvent,
            completedEncounter, pvpScript,
            activeHoliday:
            return true;
        default:
            return false;
        }
    }

    static bool isLogic(int type)
    {
        return type == ConditionType.not || type == ConditionType.or || type == ConditionType.and
            || type == ConditionType.none;
    }

    bool evaluate(const ref Condition c, const ref ConditionSubject subject, const ClientData client, uint depth)
    {
        bool sub(uint id)
        {
            return meets(id, subject, client, depth + 1);
        }

        const player = subject.player;
        with (ConditionType) switch (c.type)
        {
        case not:
            return !sub(c.value1);
        case or:
            return (c.value3 && sub(c.value3)) || (c.value4 && sub(c.value4)) || sub(c.value1) || sub(c.value2);
        case and:
            return (!c.value3 || sub(c.value3)) && (!c.value4 || sub(c.value4)) && sub(c.value1) && sub(c.value2);
        case none:
            return true;
        case aura:
            // An aura of spell value1 whose effect value2 is one.
            foreach (a; player.auras.list)
                if (a.spell.id == c.value1 && (c.value2 > 2 || a.spell.effect[c.value2] == 6 /* apply aura */))
                    return true;
            return false;
        case adCommissionAura:
            // An Argent Dawn commission: an aura usable while mounted or an ability, of spell visual 3580.
            enum uint castableWhileMounted = 0x01000000, isAbility = 0x10;
            foreach (a; player.auras.list)
                if ((a.spell.attributes & (castableWhileMounted | isAbility)) && a.spell.casting.spellVisual == 3580)
                    return true;
            return false;
        case item:
            return player.hasItem(c.value1, c.value2);
        case itemWithBank:
            return itemCountWithBank(player, c.value1) >= c.value2;
        case itemEquipped:
            return equipped(player, c.value1);
        case areaId:
            return (player.zone == c.value1 || player.area == c.value1) == (c.value2 == 0);
        case team:
            const playerTeam = client.teamForRace(player.race);
            return teamFaction(playerTeam) == c.value1;
        case skill:
            const value = player.skillValue(c.value1);
            return value[1] != 0 && value[0] >= c.value2;
        case skillBelow:
            const value = player.skillValue(c.value1);
            if (c.value2 == 1)
                return value[1] == 0;
            return value[1] != 0 && value[0] < c.value2;
        case questRewarded, questTaken, questNone, dailyQuestDone:
            return questMatches(c, subject);
        case reputationRankMin, reputationRankMax:
            const faction = client.factions.lookup(c.value1);
            if (faction is null || player.reputation is null)
                return false;
            const rank = player.reputation.rankWith(faction);
            return c.type == reputationRankMin ? rank >= c.value2 : rank <= c.value2;
        case areaFlag:
            const area = client.areas.lookup(player.area);
            return area !is null && (!c.value1 || (area.flags & c.value1)) && (!c.value2 || !(area.flags & c.value2));
        case raceClass:
            return (!c.value1 || (1u << (player.race - 1)) & c.value1)
                && (!c.value2 || (1u << (player.classId - 1)) & c.value2);
        case pvpRank:
        {
            // `CONDITION_PVP_RANK`: the honor rank (internal, 0 to 18) within value1 and value2.
            import dmangos.world.objects.updatefields : PLAYER_BYTES_3;

            const rank = player.values.getByte!PLAYER_BYTES_3(3);
            return rank >= c.value1 && rank <= c.value2;
        }
        case level: // value2: 0 equal, 1 at least, 2 at most
            const lv = player.level;
            return c.value2 == 0 ? lv == c.value1 : c.value2 == 1 ? lv >= c.value1 : c.value2 == 2 && lv <= c.value1;
        case spell:
            return c.value2 == 0 ? player.knowsSpell(c.value1) : c.value2 == 1 && !player.knowsSpell(c.value1);
        case learnableAbility:
            return learnable(c, player, client);
        case gender:
            return player.gender == c.value1;
        case experience:
            import dmangos.world.character.player : PlayerFlags;

            return player.hasFlag(PlayerFlags.noExperience) == (c.value1 == 0);
        case deadOrAway:
            // The player dead (its distance from the source is not part of the subject; groups not yet).
            import dmangos.world.character.player : DeathState;

            return c.value1 == 0 && player.deathState != DeathState.alive;
        case isInCombat:
            import dmangos.world.core.defines : UnitFlags;
            import dmangos.world.objects.updatefields : UNIT_FIELD_FLAGS;

            return (player.values.hasAnyFlag!UNIT_FIELD_FLAGS(UnitFlags.inCombat)) != (c.value1 != 0);
        case creatureInRange:
            return subject.creatureInRange !is null && subject.creatureInRange(c.value1, c.value2);
        case creatureNearPlayer:
            return subject.creatureNearPlayer !is null && subject.creatureNearPlayer(c.value1, c.value2);
        case achievement:
            return subject.achievementEarned !is null && subject.achievementEarned(c.value1);
        case difficultyMask:
            return subject.difficulty < 32 && (c.value1 & (1u << subject.difficulty)) != 0;
        case instanceScript:
            return subject.instanceCondition !is null && subject.instanceCondition(c.value1);
        case completedEncounter:
            return subject.completedEncounter !is null
                && (subject.completedEncounter(c.value1) || (c.value2 && subject.completedEncounter(c.value2)));
        case worldScript:
            return subject.worldCondition !is null && subject.worldCondition(c.value1, c.value2);
        case pvpScript:
            return subject.pvpScript !is null && subject.pvpScript(c.value1, c.value2);
        case worldState:
        {
            if (subject.worldState is null)
                return false;
            const value = subject.worldState(c.value1), operand = cast(int) c.value3;
            return compareConditionOperands(c.value2, value, operand);
        }
        case lastWaypoint:
            if (c.value2 == 0)
                return subject.waypoint != 0 && subject.waypoint == c.value1;
            if (c.value2 == 1)
                return subject.waypoint != 0 && subject.waypoint <= c.value1;
            return c.value2 == 2 && subject.waypoint != 0 && subject.waypoint >= c.value1;
        case activeGameEvent:
            return eventActive !is null && eventActive(c.value1);
        case activeHoliday:
            return holidayActive !is null && holidayActive(c.value1);
        default:
            return unsupported(c.type, null);
        }
    }

    static bool questMatches(const ref Condition c, const ref ConditionSubject subject)
    {
        import dmangos.world.character.quests : QuestState;

        const player = subject.player;
        with (ConditionType) switch (c.type)
        {
        case questRewarded:
            return (c.value1 in player.data.rewardedQuests) !is null;
        case questNone:
            return (c.value1 in player.data.rewardedQuests) is null;
        case dailyQuestDone:
            return subject.dailyQuestDone !is null && subject.dailyQuestDone(c.value1);
        case questTaken:
            // The quest is in the log: 1 incomplete, 2 complete and not rewarded, else either.
            const q = c.value1 in player.questStatus;
            if (q is null)
                return false;
            const incomplete = q.status == QuestState.incomplete,
                complete = q.status == QuestState.complete && !q.rewarded;
            return c.value2 == 1 ? incomplete : c.value2 == 2 ? complete : incomplete || complete;
        default:
            return false;
        }
    }

    /// `CONDITION_LEARNABLE_ABILITY`
    static bool learnable(const ref Condition c, const PlayerState player, const ClientData client)
    {
        if (player.knowsSpell(c.value1) || (c.value2 && itemCountWithBank(player, c.value2) >= 1))
            return false;
        foreach (ability; client.abilitiesForSpell(c.value1))
        {
            const value = player.skillValue(ability.skillId);
            if (value[1] == 0)
                return false;
            if (ability.classMask && !(ability.classMask & (1u << (player.classId - 1))))
                return false;
            if (ability.raceMask && !(ability.raceMask & (1u << (player.race - 1))))
                return false;
            return ability.reqSkillValue <= value[0];
        }
        return false;
    }

    static uint itemCountWithBank(const PlayerState player, uint entry)
    {
        return player.inventory.count(entry, true);
    }

    static bool equipped(const PlayerState player, uint entry)
    {
        return player.inventory.hasEquipped(entry, 1);
    }

    bool unsupported(int type, string how)
    {
        if (type !in reported)
        {
            reported[type] = true;
            warning!"conditions of type %s%s are not supported yet: they are never met"(type,
                how.length ? " " ~ how : "");
        }
        return false;
    }
}

unittest
{
    import dmangos.world.character.player : CharacterData;
    import dmangos.world.character.playercreate : KnownAbilities;
    import dmangos.world.tests.testdata : raceHuman, testClientData, testItemGuids, testWorldData;

    auto client = testClientData();
    const rows = [
        Condition(1, ConditionType.level, 10, 1),       // level >= 10
        Condition(2, ConditionType.raceClass, 1, 0),    // human
        Condition(3, ConditionType.and, 1, 2),
        Condition(4, ConditionType.or, 1, 2),
        Condition(5, ConditionType.not, 1),
        Condition(6, ConditionType.level, 10, 1, 0, 0, conditionFlagReverseResult),
        Condition(7, ConditionType.aura, 1234),         // the aura of spell 1234 (effect 0)
        Condition(8, ConditionType.team, 469),
    ];
    auto conditions = new Conditions(rows);
    CharacterData c;
    c.guid = 1;
    c.race = raceHuman;
    c.classId = 1;
    c.level = 5;
    const KnownAbilities none;
    auto player = new PlayerState(c, none, testWorldData(client), client, testItemGuids());
    const subject = ConditionSubject(player);
    assert(conditions.satisfied(0, subject, client) && !conditions.satisfied(99, subject, client));
    assert(!conditions.satisfied(1, subject, client) && conditions.satisfied(2, subject, client));
    assert(!conditions.satisfied(3, subject, client) && conditions.satisfied(4, subject, client));
    assert(conditions.satisfied(5, subject, client) && conditions.satisfied(6, subject, client));
    assert(!conditions.satisfied(7, subject, client) && conditions.satisfied(8, subject, client));

    // With the aura of spell 1234 on, its condition holds.
    import dmangos.world.spells.auras : makeAura;
    import dmangos.world.spells : SpellInfo;

    auto spell = new SpellInfo;
    spell.id = 1234;
    spell.effect[0] = SpellEffect.applyAura;
    bool isNew;
    player.auras.apply(makeAura(spell, 1, 10, 60_000, Yes.positive, [1, 0, 0]), player.values, isNew);
    assert(conditions.satisfied(7, subject, client), "the aura is on");
}

/// Map and realm script conditions also work when no player is involved.
unittest
{
    import dmangos.world.tests.testdata : testClientData;

    auto client = testClientData();
    auto conditions = new Conditions([
        Condition(1, ConditionType.worldState, 20, 1, 0),
        Condition(2, ConditionType.worldState, 20, 3, 0),
        Condition(3, ConditionType.worldScript, 30, 5),
        Condition(4, ConditionType.and, 2, 3),
        Condition(5, ConditionType.level, 10, 1),
        Condition(6, ConditionType.not, 5),
    ]);
    ConditionSubject subject;
    assert(!conditions.satisfied(1, subject, client));
    int state;
    subject.worldState = (uint id) => id == 20 ? state : 0;
    subject.worldCondition = (uint id, uint expected) => id == 30 && expected == 5;
    assert(conditions.satisfied(1, subject, client) && !conditions.satisfied(4, subject, client));
    state = -1;
    assert(!conditions.satisfied(1, subject, client) && conditions.satisfied(4, subject, client));
    assert(!conditions.satisfied(5, subject, client) && !conditions.satisfied(6, subject, client));
}
