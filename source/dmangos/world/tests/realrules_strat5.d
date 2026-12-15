/// Stratholme's Five of the Silver Hand and the shaman's Sentry Totem on build 8606 and the imported world: the eternal
/// flame doused, the five come and Aurius turns; their spells, the Vicar's heal on the hurt; the last slain, True
/// Masters of the Light's credit. The totem's sight on its shaman, switched by a click on the buff, gone with the
/// totem.
module dmangos.world.tests.realrules_strat5;
version (ClientTbc):

import std.format : format;
import std.typecons : Yes;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.objects.movement : Position;
import dmangos.world.spells.casting : SpellTargets, TargetFlags;
import dmangos.world.tests.encountertestparty : Party;

private enum uint stratholme = 329;

/// The flame doused: the five, one by one, and Aurius turned; their spells; the last slain, the credit.
private void silverHand(WorldData d, ClientData c)
{
    enum uint douse = 31_497, gregor = 17_910, cathela = 17_911, aelmar = 17_913, vicar = 17_914, aurius = 10_917;
    enum uint quest = 9737, credit = 17_915;
    auto p = new Party(d, c, stratholme, Position(3684, -3641, 141.4), heroic: false, level: 60);
    p.keepAtFullHealth = p.lastingHealth = true;
    p.tick();
    auto me = p.players[0].character;
    const q = p.world.worldData.quests.quest(quest);
    assert(q !is null, "True Masters of the Light");
    me.quests.add(*q);
    me.spells.castSpell(p.world.worldData.spells.spell(douse), SpellTargets(TargetFlags.self, 0), Yes.triggered, 0);
    p.waitUntil(() => p.mobs(gregor).length && p.mobs(cathela).length && p.mobs(aelmar).length && p.mobs(vicar).length
        && p.mobs(17_912).length, 20, "the five of the Silver Hand");
    auto auriusNow = p.mobs(aurius);
    assert(auriusNow.length == 1 && auriusNow[0].values.factionTemplate == 14, "Aurius turned");
    foreach (i; 0 .. 3)
        p.move(i, Position(3662 + i, -3612, 137.5));
    p.waitUntil(() => p.sawCast(32_771) && p.sawCast(32_778), 20, "Gregor's Holy Shock, Aelmar's Judgement");
    assert(p.mobs(cathela)[0].auras.find(32_777) !is null, "Cathela's Holy Shield on herself");
    auto hurt = p.mobs(gregor)[0];
    p.hit(hurt, hurt.values.maxHealth / 2);
    p.waitUntil(() => p.sawCast(32_769) || p.sawCast(32_770), 15, "the Vicar's light on the hurt");
    foreach (entry; [gregor, cathela, 17_912, aelmar, vicar])
    {
        assert(me.state.questStatus[quest].mobCount[0] == 0, format!"no credit before %s falls"(entry));
        foreach (one; p.mobs(entry))
            p.hit(one, one.values.health);
        p.tick();
    }
    p.waitUntil(() => me.state.questStatus[quest].mobCount[0] == 1, 3, "the chapel's protection removed");
    assert(p.mobs(credit).length <= 1, format!"credit %s"(credit));
}

/// The Sentry Totem: its shaman sees from it; a click on the buff switches the sight, the buff kept; the totem
/// destroyed, or another air totem put down, the buff and the sight go; put down again over itself, it stays.
private void sentryTotem(WorldData d, ClientData c)
{
    import dmangos.bytes : ByteWriter;
    import dmangos.world.session.opcodes : Opcode;

    enum uint sentry = 6495, graceOfAir = 8835, totem = 3968;
    enum ubyte shaman = 7, orc = 2;
    auto p = new Party(d, c, 0, Position(-8835, 615, 93), heroic: false, level: 70, thirdClass: shaman, thirdRace: orc);
    p.tick();
    auto session = p.players[2];
    auto me = session.character;
    void put(uint spell)
    {
        me.spells.castSpell(p.world.worldData.spells.spell(spell), SpellTargets(TargetFlags.self, 0), Yes.triggered, 0);
        p.tick();
    }
    void click()
    {
        ByteWriter b;
        b.put(sentry);
        session.fromHome(Opcode.CMSG_CANCEL_AURA, b.data.dup);
        p.tick();
    }
    ulong sight() { return me.state.values.farSight; }
    ulong placed() { return me.pets.totems[3]; }

    put(sentry);
    assert(placed() && (placed() >> 24 & 0xFF_FFFF) == totem, "the Sentry Totem in the air slot");
    assert(me.state.auras.find(sentry) !is null, "its buff");
    assert(sight() == placed(), format!"seeing from the totem: %x"(sight()));
    click();
    assert(me.state.auras.find(sentry) !is null && sight() == 0, "the buff kept, the shaman's own sight");
    click();
    assert(sight() == placed(), "the totem's sight again");
    put(sentry);
    assert(me.state.auras.find(sentry) !is null && sight() == placed(), "put down again: the new one's sight");
    auto standing = p.map.creatureAt(placed());
    p.hit(standing, standing.values.health);
    p.tick();
    assert(me.state.auras.find(sentry) is null && sight() == 0, "destroyed: the buff and the sight gone");
    put(sentry);
    assert(sight() == placed());
    put(graceOfAir);
    assert(me.state.auras.find(sentry) is null && sight() == 0, "another air totem: the buff and the sight gone");
}

void checkStrat5(WorldData d, ClientData c)
{
    import core.exception : AssertError;
    import std.stdio : stderr;

    bool passed = true;
    foreach (check; [&silverHand, &sentryTotem])
        try
            check(d, c);
        catch (AssertError e)
        {
            stderr.writeln(e);
            passed = false;
        }
    assert(passed, "2.4.3 Stratholme's Five and the Sentry Totem: assertions failed");
}
