/// Outland's timed events on build 8606 and the imported world: Bash'ir Landing's raid (the Skyguard's gathering at
/// the apprentice, their flight, the first wave at the crystalforge) and Shartuul's Transporter (the Degrader
/// possessed, the shield broken, the Punisher brought down and taking the possession over, its waves).
module dmangos.world.tests.realrules_events;
version (ClientTbc):

import std.format : format;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.objects.movement : Position;
import dmangos.world.tests.encountertestparty : Party;
import dmangos.world.creatures.creature : Creature;

private enum uint outland = 530;

private Party party(WorldData d, ClientData c, Position at)
{
    auto p = new Party(d, c, outland, at);
    p.keepAtFullHealth = p.lastingHealth = true;
    return p;
}

/// `c` casts `spell` at `target` as its own (triggered).
private void creatureCasts(Party p, Creature c, uint spell, ulong target)
{
    import dmangos.world.creatures.eventai : castTriggered, castForceCast;

    const ok = c.ai.castSpell(p.world.worldData.spells.spell(spell), target, castTriggered | castForceCast);
    assert(ok, format!"%s cast %s: %s"(c.spawn.entry, spell, c.ai.castRefusal));
    p.tick();
}

private void bashirRaid(WorldData d, ClientData c)
{
    import dmangos.content.bashirlanding : bashirStart;
    import dmangos.scripting.api : EntityRef;

    auto p = party(d, c, Position(2518, 7326, 374));
    p.tick();
    p.world.signalWorldMap(p.map, EntityRef.init, bashirStart, 0); // (as at its hour)
    p.waitUntil(() => p.mobs(23_242).length == 3 && p.mobs(23_241).length == 1, 2, "the Skyguard gathered");
    p.waitUntil(() => p.heard(21_619), 10, "the lieutenant's first words");
    p.waitUntil(() => p.mobs(23_241).length == 1 && p.mobs(23_241)[0].values.mountDisplayId != 0,
        120, "the aether-tech mounted");
    foreach (i; 0 .. 3)
        p.move(i, Position(4012 + i, 5890, 267.5));
    p.waitUntil(() => p.mobs(23_246).length >= 5, 500, "the first wave's slaves at the crystalforge"); // (a long flight)
    auto tech = p.mobs(23_241);
    assert(tech.length == 1 && tech[0].alive, "the aether-tech at work");
}

private void shartuul(WorldData d, ClientData c)
{
    auto p = party(d, c, Position(2712, 7112, 365.5));
    p.tick();
    auto degraders = p.mobs(23_055), shields = p.mobs(23_116);
    assert(degraders.length == 1 && shields.length == 1, "the Degrader and the warp-gate's shield");
    auto degrader = degraders[0], shield = shields[0];
    auto me = p.players[0].character;
    me.spells.castTriggeredAt(40_309, degrader.guid); // Possess Demon (the Crystalforged Darkrune)
    p.waitUntil(() => degrader.auras.find(39_985) !is null, 2, "the Degrader possessed");
    import dmangos.world.creatures.pet : buttonAction;

    assert(degrader.petData !is null && buttonAction(degrader.petData.bar.buttons[6]) == 40_222,
        "Smash Shield at its own button (the seventh control spell)");
    foreach (blow; 0 .. 8)
    {
        if (!shield.alive) // (broken early by a blow's crit: as the eighth)
            break;
        creatureCasts(p, degrader, 40_222, shield.guid); // Smash Shield
        foreach (t; 0 .. 10)
            p.tick();
        if (blow == 0)
            assert(p.heard(21_140), "the Overseer's first whisper");
    }
    p.waitUntil(() => p.heard(21_329), 2, "the last blow's whisper");
    auto punisher = p.mobs(23_113);
    assert(punisher.length == 1, "the Punisher");
    p.waitUntil(() => punisher[0].ai.inCombat, 10, "the Punisher at the Degrader");
    p.hit(punisher[0], punisher[0].values.health); // (brought down: it does not die)
    assert(punisher[0].alive, "the Punisher's death prevented");
    p.waitUntil(() => punisher[0].auras.find(40_382) !is null, 10, "the Punisher possessed in turn");
    p.waitUntil(() => p.mobs(23_055).length == 0, 2, "the Degrader gone");
    p.waitUntil(() => p.heard(21_337), 20, "the Punisher's waves begin");
}

void checkEvents(WorldData d, ClientData c)
{
    bashirRaid(d, c);
    shartuul(d, c);
}
