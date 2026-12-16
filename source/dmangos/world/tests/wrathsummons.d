/// 3.3.5a: pets and guardians at level 80 have its stats and their share of their owner's.
module dmangos.world.tests.wrathsummons;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk):

import std.format : format;

import dmangos.world.creatures.creature : Creature;
import dmangos.world.spells.casting : SpellCastResult;
import dmangos.world.tests.realspelltests : haveRealData, RealWorld;

unittest
{
    import core.time : msecs;

    if (!haveRealData())
        return;
    enum ubyte warlock = 9, deathKnight = 6, shaman = 7;
    auto w = RealWorld.make(20_261_217, true);
    void run(int seconds)
    {
        foreach (_; 0 .. seconds * 4)
        {
            w.now += 250.msecs;
            w.context.update(w.now);
        }
    }

    // a warlock's imp
    enum uint summonImp = 688, imp = 416;
    auto warlockClient = w.character(801, "Wilfred", warlock, 80, [summonImp]);
    auto master = warlockClient.session.character;
    assert(w.cast_(warlockClient, summonImp) == SpellCastResult.ok);
    run(12);
    auto demon = master.pets.ownPet;
    assert(demon !is null && demon.template_.entry == imp && demon.values.level == 80);
    assert(demon.values.maxHealth > 2129, format!"the imp has %s health"(demon.values.maxHealth));
    assert(demon.values.mainHandBlows[0] > 305, format!"it strikes for %s"(demon.values.mainHandBlows));

    // a Death Knight's ghoul, at a Corpse Dust
    enum uint raiseDead = 46_584, corpseDust = 37_201, ghoul = 26_125;
    auto knightClient = w.character(802, "Koltira", deathKnight, 80, [raiseDead]);
    auto knight = knightClient.session.character;
    knight.state.inventory.addItem(corpseDust, 1);
    assert(w.cast_(knightClient, raiseDead) == SpellCastResult.ok);
    run(1);
    Creature raised = knight.pets.ownPet;
    foreach (g; knight.guardians.ownGuardians)
        if (g.template_.entry == ghoul)
            raised = g;
    assert(raised !is null && raised.values.level == 80);
    const share = knight.state.stats.stats[2] * 3;
    assert(raised.values.maxHealth >= 5338 + share - 5, format!"the ghoul has %s health"(raised.values.maxHealth));
    assert(raised.values.attackPower > 2 * 331, format!"and %s attack power"(raised.values.attackPower));

    // a shaman's wolves
    enum uint feralSpirit = 51_533, wolf = 29_264;
    auto shamanClient = w.character(803, "Drek", shaman, 80, [feralSpirit]);
    auto caller = shamanClient.session.character;
    assert(w.cast_(shamanClient, feralSpirit) == SpellCastResult.ok);
    run(1);
    auto pack = caller.guardians.ownGuardians;
    assert(pack.length == 2, format!"%s wolves"(pack.length));
    foreach (g; pack)
    {
        assert(g.template_.entry == wolf && g.values.level == 80);
        assert(g.values.maxHealth > 2400, format!"a wolf has %s health"(g.values.maxHealth));
        assert(g.values.mainHandBlows[0] > 240, format!"it strikes for %s"(g.values.mainHandBlows));
    }
}
