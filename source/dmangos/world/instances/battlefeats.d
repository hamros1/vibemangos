/**
 * 3.3.5a: what a battle gives its players' achievements (`dmangos.world.character.achievements`): its begin (the
 * criteria against the clock), the objectives its scoreboard counts, a flag grabbed, Strand's relic. What a criterion
 * asks of the battle itself its rules answer (`BattlegroundRules.achievementHolds`).
 *
 * The objectives' ids are those Achievement_Criteria.dbc's texts name ("Capture the flag" 42, "Return the flag" 44).
 */
module dmangos.world.instances.battlefeats;

import dmangos.clientversion : isWotlk;

static if (isWotlk):

import dmangos.world.character : Character;
import dmangos.world.character.achievements : AchievementMark, CriteriaType;
import dmangos.world.instances.battleground : Battleground, Side;

/// The objective a scoreboard column of the battleground on `map` counts (0: none).
uint objectiveOf(uint map, size_t column) pure nothrow @nogc @safe
{
    static immutable uint[4] alterac = [63, 65, 61, 64]; // graveyards assaulted, defended; towers ditto
    switch (map)
    {
    case 30:
        return column < alterac.length ? alterac[column] : 0;
    case 489: // Warsong Gulch: flags captured, returned
        return column == 0 ? 42 : column == 1 ? 44 : 0;
    case 529: // Arathi Basin: bases assaulted, defended
        return column == 0 ? 122 : column == 1 ? 123 : 0;
    case 566: // Eye of the Storm: flags captured
        return column == 0 ? 183 : 0;
    case 628: // the Isle of Conquest: bases assaulted, defended
        return column == 0 ? 245 : column == 1 ? 246 : 0;
    default:
        return 0;
    }
}

/// The event a battle on `map` begins with (0: none), which starts the criteria that ask for a quick victory.
uint beginOf(uint map) pure nothrow @nogc @safe
{
    switch (map)
    {
    case 30:
        return 9166;
    case 489:
        return 8563;
    case 529:
        return 9158;
    case 566:
        return 13_180;
    default: // (Strand of the Ancients names its rounds itself)
        return 0;
    }
}

/// Player `guid`'s scoreboard `column` went up by `by`.
void objectiveTaken(Battleground copy, ulong guid, size_t column, uint by)
{
    const objective = objectiveOf(copy.mapId, column);
    if (objective)
        if (auto who = cast(Character) copy.participant(guid))
            who.state.countAchievement(CriteriaType.battlegroundObjective, objective, by);
}

/// The battle begins.
void battleBegins(Battleground copy)
{
    if (const event = beginOf(copy.mapId))
        battleEvent(copy, event);
}

/// Event `event` for everyone in the battle.
void battleEvent(Battleground copy, uint event)
{
    foreach (guid, ref m; copy.members)
        if (auto who = cast(Character) copy.participant(guid))
            who.state.markAchievement(AchievementMark.event, event);
}

/// Warsong Gulch: `who`, of `side`, took the enemy's flag from its base: 75 seconds to bring it home.
void flagGrabbed(Battleground copy, ulong who, Side side)
{
    // (TrinityCore's "Silverwing Flag Picked Up" and "Warsong Flag Picked Up", not in the client's Spell.dbc)
    enum uint silverwingTaken = 61_265, warsongTaken = 61_266;
    if (auto player = cast(Character) copy.participant(who))
        player.state.markAchievement(AchievementMark.landed, side == Side.horde ? silverwingTaken : warsongTaken);
}

/// Strand of the Ancients: the Titan Relic in `side`'s hands, each of its players' doing.
void relicTaken(Battleground copy, Side side)
{
    enum uint relicCaptured = 65_246;
    foreach (guid, ref m; copy.members)
        if (m.team == side)
            if (auto who = cast(Character) copy.participant(guid))
                who.state.countAchievement(CriteriaType.beSpellTarget, relicCaptured);
}

/// `who`'s seaforium charge went off at a wall (blast `spell`): Strand's, and the Isle's small and huge ones.
void chargeStruck(Character who, uint spell)
{
    // ("Explosives Expert"'s 60937 is not in the client's Spell.dbc; 68366 and 68367 are its "Bomb Credit")
    switch (spell)
    {
    case 52_408:
        return who.state.countAchievement(CriteriaType.beSpellTarget, 60_937);
    case 66_676, 67_814:
        return who.state.countAchievement(CriteriaType.castSpell, 68_366);
    case 66_672, 67_813:
        return who.state.countAchievement(CriteriaType.castSpell, 68_367);
    default:
    }
}

unittest
{
    assert(objectiveOf(489, 0) == 42 && objectiveOf(489, 2) == 0 && objectiveOf(30, 3) == 64 && objectiveOf(1, 0) == 0);
    assert(beginOf(566) == 13_180 && beginOf(607) == 0);
}
