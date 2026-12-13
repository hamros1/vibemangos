/**
 * 3.3.5a's Honorable Defender (patch 3.2.0: "+50% honor from kills while standing at a controlled capture point" in
 * Arathi Basin and the Eye of the Storm): its 25-yard spell (68652, "Honor gained from kills increased by $s1%"; its
 * radius index 20, 25 yards) on each living member near a point its side holds, off everyone else.
 *
 * The spell is an area aura a trigger creature at the point casts in TrinityCore; here the rules keep it on the
 * members themselves, the same reach from the same point.
 */
module dmangos.world.instances.honorabledefender;

import dmangos.world.instances.battleground : Battleground;

/// The spell, and how near a point its side holds a member has it.
enum uint spellHonorableDefender = 68_652;
/// ditto
enum float defenderReach = 25;

/**
 * Each member of `copy` alive within `defenderReach` of a point of `points` its side holds (`holders[i]`: 0 the
 * Alliance, 1 the Horde, any other nobody) has `spellHonorableDefender`; the others have it taken off.
 */
void keepHonorableDefenders(Battleground copy, const(float[3])[] points, const(ubyte)[] holders)
{
    foreach (guid, ref member; copy.members)
    {
        auto who = copy.participantOnline(guid);
        if (who is null)
            continue;
        const near = copy.memberAlive(guid) && nearHeldPoint(copy.onlinePlayerOf(guid).state.position, member.team,
            points, holders);
        const has = who.battlegroundHasAura(spellHonorableDefender);
        if (near && !has)
            who.battlegroundHoldAura(spellHonorableDefender);
        else if (!near && has)
            who.battlegroundRemoveAura(spellHonorableDefender);
    }
}

/// The battle over, or a member leaving (`guid`; 0: everyone): no one keeps the spell.
void dropHonorableDefenders(Battleground copy, ulong guid = 0)
{
    foreach (member, _; copy.members)
        if (guid == 0 || member == guid)
            copy.removeAuraOf(member, spellHonorableDefender);
}

/// Whether `at` is within `defenderReach` of a point of `points` side `team` holds.
bool nearHeldPoint(P)(const P at, ubyte team, const(float[3])[] points, const(ubyte)[] holders)
{
    foreach (i, p; points)
    {
        const dx = at.x - p[0], dy = at.y - p[1], dz = at.z - p[2];
        if (i < holders.length && holders[i] == team && dx * dx + dy * dy + dz * dz <= defenderReach ^^ 2)
            return true;
    }
    return false;
}

unittest
{
    static struct At
    {
        float x, y, z;
    }

    immutable float[3][2] points = [[0, 0, 0], [100, 0, 0]];
    immutable ubyte[2] holders = [1, 2];
    assert(nearHeldPoint(At(20, 0, 0), 1, points[], holders[]));
    assert(!nearHeldPoint(At(20, 0, 0), 0, points[], holders[]), "the other side's point");
    assert(!nearHeldPoint(At(26, 0, 0), 1, points[], holders[]), "beyond 25 yards");
    assert(!nearHeldPoint(At(100, 0, 0), 1, points[], holders[]), "nobody's point");
}
