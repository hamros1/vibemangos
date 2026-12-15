/// Halaa's ownership, garrison and wyvern roosts share the realm's WorldPvp service.
module dmangos.world.events.halaa;

import core.bitop : popcnt;
import dmangos.world.events.worldpvp : CaptureRules, Holder, PvpTeam, TowerInfo, holderOf;

enum uint zoneNagrand = 3518, areaHalaa = 3628, halaaGraveyard = 993;
enum uint halaaBanner = 182210, strengthOfHalaa = 33795, halaaBomb = 24538;
enum uint halaaSaveId = 21;
enum uint halaaGarrisonStart = 1100000, halaaFactionSpawns = 20, halaaGuardCount = 15;
enum uint halaaGarrisonEnd = halaaGarrisonStart + 2 * halaaFactionSpawns;

// Halaa's GameObject 182210. Ownership changes at the end of the slider, after its guards are dead.
enum halaaPoint = TowerInfo("Halaa", halaaBanner, -1572.57f, 7945.30f, -22.475f,
    [2671, 2676, 2677, 2676, 2677, 2673, 2672], 0, [0, 0], [0, 0], zoneNagrand, 530,
    CaptureRules(100, 1, 10, 300, 600, 50), [2495, 2494, 2497], [0, 0, 0], 0);

enum RoostKind : ubyte { broken, repaired, wagon }

struct RoostObject
{
    uint entry;
    PvpTeam attackers;
    ubyte direction; // south, north, east, west
    RoostKind kind;
}

private immutable uint[4][3][2] roostEntries = [
    [[182266, 182276, 182277, 182275], [182267, 182281, 182282, 182280], [182222, 182273, 182274, 182272]],
    [[182297, 182299, 182300, 182298], [182301, 182303, 182304, 182302], [182305, 182307, 182308, 182306]],
];
private immutable uint[4][2][2] roostStates = [
    [[2670, 2662, 2659, 2667], [2669, 2664, 2661, 2666]],
    [[2760, 2762, 2763, 2761], [2668, 2663, 2660, 2665]],
];

RoostObject halaaRoostObject(uint entry) pure nothrow @nogc @safe
{
    foreach (side, ref kinds; roostEntries)
        foreach (kind, ref directions; kinds)
            foreach (dir, id; directions)
                if (id == entry)
                    return RoostObject(id, cast(PvpTeam) side, cast(ubyte) dir, cast(RoostKind) kind);
    return RoostObject.init;
}

struct HalaaState
{
    Holder owner;
    ushort deadGuards;
    ubyte repairedRoosts;
    uint occupation; // rejects reports about guards from a previous occupation
    long nextGuardAt;

    uint guards() const pure nothrow @nogc @safe
    {
        return owner == Holder.none ? 0 : halaaGuardCount - popcnt(cast(uint) deadGuards);
    }

    void captured(Holder side) pure nothrow @nogc @safe
    {
        owner = side;
        deadGuards = repairedRoosts = 0;
        nextGuardAt = 0;
        ++occupation;
    }

    static bool followsCreature(uint guid) pure nothrow @nogc @safe
    {
        return guid >= halaaGarrisonStart && guid < halaaGarrisonEnd;
    }

    static uint guardBit(uint guid) pure nothrow @nogc @safe
    {
        if (!followsCreature(guid))
            return 0;
        const index = (guid - halaaGarrisonStart) % halaaFactionSpawns;
        return index < halaaGuardCount ? 1u << index : 0;
    }

    bool creatureUp(uint guid) const pure nothrow @nogc @safe
    {
        const side = cast(PvpTeam)((guid - halaaGarrisonStart) / halaaFactionSpawns);
        return owner == holderOf(side) && !(guardBit(guid) & deadGuards);
    }

    bool guardDied(uint guid, uint siege, long now) pure nothrow @nogc @safe
    {
        const bit = guardBit(guid);
        if (!bit || siege != occupation || !creatureUp(guid))
            return false;
        deadGuards |= cast(ushort) bit;
        if (!guards())
            nextGuardAt = now + 3600;
        else if (!nextGuardAt)
            nextGuardAt = now + 300;
        return true;
    }

    bool respawnGuard(long now) pure nothrow @nogc @safe
    {
        if (!nextGuardAt || now < nextGuardAt)
            return false;
        deadGuards &= cast(ushort)(deadGuards - 1);
        nextGuardAt = deadGuards ? now + 300 : 0;
        return true;
    }

    bool objectUp(RoostObject object) const pure nothrow @nogc @safe
    {
        if (owner == Holder.none || owner == holderOf(object.attackers))
            return false;
        const repaired = (repairedRoosts & (1u << object.direction)) != 0;
        return object.kind == RoostKind.broken ? !repaired : repaired;
    }

    bool useRoost(RoostObject object, PvpTeam team, uint siege) pure nothrow @nogc @safe
    {
        if (!object.entry || siege != occupation || !objectUp(object) || object.kind == RoostKind.repaired)
            return false;
        if ((object.kind == RoostKind.broken) != (team == object.attackers))
            return false;
        repairedRoosts ^= cast(ubyte)(1u << object.direction);
        return true;
    }

    uint[2][] worldStates() const pure @safe
    {
        uint[2][] fields = [[2493, halaaGuardCount], [2491, guards()],
            [2502, owner == Holder.alliance ? 1u : 0u], [2503, owner == Holder.horde ? 1u : 0u]];
        foreach (side, ref states; roostStates)
            foreach (repaired, ref ids; states)
                foreach (dir, id; ids)
                    fields ~= [id, owner != Holder.none && owner != holderOf(cast(PvpTeam) side)
                        && repaired == ((repairedRoosts >> dir) & 1) ? 1u : 0u];
        return fields;
    }
}

unittest
{
    HalaaState halaa;
    const south = halaaRoostObject(182297);
    const wagon = halaaRoostObject(182305);
    assert(!halaa.objectUp(south) && !halaa.creatureUp(halaaGarrisonStart));
    halaa.captured(Holder.alliance);
    const occupation = halaa.occupation;
    assert(halaa.objectUp(south) && halaa.guards() == halaaGuardCount);
    assert(!halaa.useRoost(south, PvpTeam.alliance, occupation));
    assert(halaa.useRoost(south, PvpTeam.horde, occupation) && halaa.objectUp(wagon));
    assert(halaa.useRoost(wagon, PvpTeam.alliance, occupation) && halaa.objectUp(south));
    foreach (guid; halaaGarrisonStart .. halaaGarrisonStart + halaaGuardCount)
        assert(halaa.guardDied(guid, occupation, 100) && !halaa.guardDied(guid, occupation, 100));
    assert(!halaa.guards() && !halaa.respawnGuard(3699));
    assert(halaa.respawnGuard(3700) && halaa.guards() == 1);
    halaa.captured(Holder.horde);
    assert(!halaa.guardDied(halaaGarrisonStart + halaaFactionSpawns, occupation, 3700));
}
