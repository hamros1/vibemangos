/// 3.3.5a's two arenas with floors of their own, on the real data.
module dmangos.world.tests.wratharenatests;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk):

import core.time : seconds;
import std.algorithm.searching : any;
import std.math : abs;

import dmangos.world.instances.arena : ArenaRules;
import dmangos.world.instances.bgqueue : BattlegroundStatus, BattlegroundType;
import dmangos.world.objects.movement : Position;
import dmangos.world.session.opcodes : Opcode;
import dmangos.world.tests.realspelltests : haveRealData;
import dmangos.world.tests.wrathsieges : Siege;

private void begin(ref Siege s)
{
    foreach (_; 0 .. 130)
        if (s.copy.status == BattlegroundStatus.waitJoin)
            s.run(1.seconds);
    assert(s.copy.status == BattlegroundStatus.inProgress);
}

/// The Ring of Valor: the lifts bring both sides up, the fire burns and dies, the pillars take turns.
unittest
{
    if (!haveRealData())
        return;
    enum uint lift = 194_582, fire = 192_704, axe = 194_583, ivory = 194_587, axeWall = 194_580, ivoryWall = 194_578;
    enum float floor = 28.28;
    auto s = Siege.make(BattlegroundType.ringOfValor, 971);
    assert(cast(ArenaRules) s.copy.rules !is null);
    bool open(uint entry) { return s.object(entry).goState == 0; }

    foreach (ubyte side; 0 .. 2)
        assert(abs(s.who(side).state.position.z - 3.55) < 1, "below, on the lifts");
    const below = s.object(lift).position.z;
    begin(s);
    assert(!open(fire) && open(axe) && !open(ivory) && !open(axeWall) && open(ivoryWall), "the first pair is up");
    s.run(20.seconds);
    assert(abs(s.object(lift).position.z - below - 25.5) < 1.5, "the lifts are up");
    assert(open(fire));
    s.run(6.seconds);
    assert(!open(fire) && open(axe));
    s.run(21.seconds);
    assert(!open(axe) && open(ivory) && open(axeWall) && !open(ivoryWall), "the pillars change");
    s.run(25.seconds);
    assert(open(axe) && !open(ivory) && !open(axeWall) && open(ivoryWall), "and back");
    foreach (ubyte side; 0 .. 2)
        s.move(side, Position(763.5, -284, floor));
    assert(s.copy.status == BattlegroundStatus.inProgress);
}

/// The Dalaran Sewers: the pipes flush who lingers; the waterfall comes, blocks sight, and goes.
unittest
{
    if (!haveRealData())
        return;
    enum uint water = 191_877, wall = 194_395;
    auto s = Siege.make(BattlegroundType.dalaranSewers, 972);
    bool open(uint entry) { return s.object(entry).goState == 0; }
    bool thrown(ubyte side)
    {
        return s.client[side].read().any!(p => p.opcode == Opcode.SMSG_MOVE_KNOCK_BACK);
    }
    // (`Siege.run` reads the packets away: steps by hand)
    uint throws(int seconds_)
    {
        uint n;
        foreach (_; 0 .. seconds_ * 2)
        {
            s.w.now += 1.seconds / 2;
            s.w.context.update(s.w.now);
            n += thrown(0);
        }
        return n;
    }

    begin(s);
    assert(open(water) && open(wall), "dry at first");
    assert(throws(9) == 2, "two flushes");
    s.move(0, Position(1292.6, 792, 7.2));
    foreach (_; 0 .. 61)
    {
        s.run(1.seconds);
        if (!open(water))
            break;
    }
    assert(!open(water) && open(wall), "it is heard first");
    s.run(5.seconds);
    assert(!open(wall));
    assert(throws(3) >= 1, "and throws back who stands in it");
    s.run(30.seconds);
    assert(open(water) && open(wall));
}
