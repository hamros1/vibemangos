/// 3.3.5a's placements that the TrinityCore import had lost: Alterac Valley, Eye of the Storm's flag, world PvP's capture
/// points and what else a rule here looks up (sql/world/fixes/wotlk/0270 to 0275), on the real data.
module dmangos.world.tests.wrathplaces;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk):

import core.time : minutes, seconds;
import std.format : format;
import std.math : abs;

import dmangos.world.events.halaa : halaaPoint, halaaRoostObject, HalaaState;
import dmangos.world.events.worldpvp : Holder, towers;
import dmangos.world.instances.battleground : Battleground;
import dmangos.world.instances.bgqueue : BattlegroundStatus, BattlegroundType;
import dmangos.world.objects.movement : Position;
import dmangos.world.tests.realspelltests : haveRealData, RealWorld;
import dmangos.world.tests.wrathsieges : Siege;

/// Alterac Valley: the gates, a tower's banner and its marshal, the captain and the general, whose death ends the battle.
unittest
{
    import dmangos.world.instances.alterac : npcCaptainStonehearth, npcDrekThar, npcVanndar;
    import dmangos.world.creatures.creature : Creature;

    if (!haveRealData())
        return;
    enum uint gate = 180_424, towerBanner = 178_925, contestedBanner = 179_435, marshal = 14_764, supplies = 178_785,
        guide = 13_116;
    enum ubyte alliance = 0, horde = 1;
    auto s = Siege.make(BattlegroundType.alteracValley, 962);
    s.move(alliance, Position(775, -490, 100));
    assert(s.object(gate) !is null, "the gate is shut before the battle");
    while (s.copy.status != BattlegroundStatus.inProgress)
        s.run(1.seconds);
    void kill(Creature c)
    {
        assert(c !is null);
        c.values.setHealth(0u);
        s.map.creatureDeath(c);
        s.copy.rules.creatureKilled(s.copy, c.template_.entry, s.guid(horde));
        s.run(1.seconds);
    }

    Creature one(uint entry, Position near)
    {
        s.move(horde, near);
        auto found = s.creatures(entry);
        assert(found.length == 1, format!"%s of %s"(found.length, entry));
        return found[0];
    }

    const bunker = Position(203, -360, 57);
    const hall = Position(715, -5, 51);
    one(marshal, hall);
    s.use(horde, towerBanner, bunker);
    s.run(2.seconds);
    bool flies(uint entry)
    {
        auto flag = s.object(entry, bunker);
        return flag !is null && abs(flag.position.x - bunker.x) + abs(flag.position.y - bunker.y) < 5;
    }

    assert(!flies(towerBanner) && flies(contestedBanner), "Icewing Bunker is assaulted");
    s.run(4.minutes + 5.seconds, 1.seconds);
    s.move(horde, hall);
    assert(!s.creatures(marshal).length, "and falls, with its marshal");

    s.move(alliance, Position(672, -367, 30));
    assert(s.creatures(guide).length, "Stormpike Graveyard has its spirit guide");
    s.move(alliance, Position(880, -440, 55));
    assert(s.object(supplies) !is null, "Irondeep Mine its supplies");
    one(npcDrekThar, Position(-1370, -219, 99));
    kill(one(npcCaptainStonehearth, Position(-57, -286, 16)));
    assert(s.copy.status == BattlegroundStatus.inProgress);
    kill(one(npcVanndar, Position(722, -11, 51)));
    assert(s.copy.status == BattlegroundStatus.waitLeave, "the general's death ends it");
}

/// Eye of the Storm: the bubbles before the battle, the flag and the towers' banners in it.
unittest
{
    if (!haveRealData())
        return;
    enum uint flag = 184_141, neutralBanner = 184_382;
    immutable uint[2] forcefields = [184_719, 184_720];
    auto s = Siege.make(BattlegroundType.eyeOfTheStorm, 963);
    foreach (ubyte side; 0 .. 2)
        assert(s.object(forcefields[side]) !is null || s.object(forcefields[1 - side]) !is null);
    while (s.copy.status != BattlegroundStatus.inProgress)
        s.run(1.seconds);
    s.move(0, Position(2174, 1569, 1160));
    assert(s.object(flag) !is null, "the flag stands in the middle");
    s.move(0, Position(2050, 1372, 1195));
    assert(s.object(neutralBanner) !is null, "a tower nobody holds shows it");
}

/// Every capture point stands where the rules have it; Halaa's roosts and wagons are there, and its garrison.
unittest
{
    if (!haveRealData())
        return;
    auto w = RealWorld.make();
    bool[uint] roosts;
    bool[string] standing;
    foreach (ref spawn; w.context.worldData.gameObjectSpawns)
    {
        foreach (ref t; towers)
            if (spawn.entry == t.capturePoint && spawn.map == t.map && abs(spawn.x - t.x) + abs(spawn.y - t.y) < 5)
                standing[t.name] = true;
        if (halaaRoostObject(spawn.entry).entry)
            roosts[spawn.entry] = true;
    }
    foreach (ref t; towers)
        assert(t.name in standing, t.name);
    assert(roosts.length == 24, format!"%s roosts"(roosts.length));
    uint garrison;
    foreach (ref spawn; w.context.worldData.creatureSpawns)
        garrison += HalaaState.followsCreature(spawn.guid);
    assert(garrison == 40);
    assert(towers[$ - 1].name == halaaPoint.name, "Halaa is the last, after Wintergrasp's workshops");
    assert(w.context.worldPvp.state.halaa.owner == Holder.none);
}

/// What else came back: each where 2.4.3 has it, once.
unittest
{
    if (!haveRealData())
        return;
    auto w = RealWorld.make();
    static immutable uint[2][] creatures = [[2283, 1], [4842, 1], [5399, 1], [5400, 1], [6228, 1], [6490, 1], [7354, 1],
        [8923, 1], [9718, 2], [10_080, 2], [10_081, 1], [10_082, 1], [10_387, 4], [10_393, 2], [10_516, 1], [10_820, 1],
        [11_688, 1], [18_564, 1], [18_581, 1], [20_482, 1], [14_461, 1], [14_454, 1], [14_464, 1], [14_457, 1]];
    static immutable uint[2][] objects = [[177_491, 1], [177_213, 1], [179_550, 1], [181_757, 12], [184_141, 1],
        [179_666, 7]];
    uint[uint] npcs, gos;
    foreach (ref spawn; w.context.worldData.creatureSpawns)
        ++npcs[spawn.entry];
    foreach (ref spawn; w.context.worldData.gameObjectSpawns)
        ++gos[spawn.entry];
    foreach (c; creatures)
        assert(npcs.get(c[0], 0) == c[1], format!"creature %s: %s"(c[0], npcs.get(c[0], 0)));
    foreach (o; objects)
        assert(gos.get(o[0], 0) == o[1], format!"object %s: %s"(o[0], gos.get(o[0], 0)));
}

/// The runes of Arathi Basin and the Eye of the Storm take turns, one at each place, and have a pickup's reach.
unittest
{
    if (!haveRealData())
        return;
    auto w = RealWorld.make();
    uint[uint] pools;
    foreach (ref spawn; w.context.worldData.gameObjectSpawns)
        if ((spawn.map == 529 || spawn.map == 566) && (spawn.entry == 179_871 || spawn.entry == 179_904
            || spawn.entry == 179_905))
        {
            const pool = w.context.worldData.pools.singleGameObjectPool(spawn.guid);
            assert(pool, format!"rune %s is in no group of one"(spawn.guid));
            ++pools[pool];
            auto rune = w.context.objectFactory.make(spawn);
            rune.instanceId = 1;
            assert(rune.trapRadius == 3);
        }
    assert(pools.length == 5 + 4);
    foreach (n; pools)
        assert(n == 3);
}

/// The six battlegrounds' Calls to Arms take turns: never two at once, each every sixth week.
unittest
{
    if (!haveRealData())
        return;
    static immutable ushort[6] rota = [2053, 2054, 20, 21, 18, 19];
    auto w = RealWorld.make();
    size_t seen;
    enum long friday = 1_767_348_000, week = 7 * 86_400; // 2026-01-02, ten in the morning
    ushort before;
    foreach (n; 0 .. 12)
    {
        ushort on;
        foreach (ref e; w.context.worldData.gameEvents)
        {
            import std.algorithm : canFind;

            if (!rota[].canFind(e.id) || !e.activeAt(friday + n * week))
                continue;
            assert(!on, format!"%s and %s at once"(on, e.id));
            on = e.id;
        }
        assert(on, "one a week");
        if (before)
            foreach (i, id; rota)
                if (id == before)
                    assert(on == rota[(i + 1) % $], format!"%s follows %s"(on, before));
        before = on;
        ++seen;
    }
    assert(seen == 12);
}
