/// Holidays' and world events' scripts on build 8606 and the imported world: Highlord Kruul come, his hands and his
/// infernaling summoner's hounds; a Pallid Horror's Flameshockers and its death in Stormwind; the Shade of the
/// Horseman over Goldshire (his fires lit, put out, his landing, his death and the Jack-o'-Lantern); an Outland
/// orphan at the Throne of the Elements.
module dmangos.world.tests.realrules_worldB;
version (ClientTbc):

import std.format : format;
import dmangos.world.character.quests : QuestState;
import dmangos.world.creatures.creature : Creature, TempSpawnType;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.objects.movement : Position;
import dmangos.world.tests.encountertestparty : Party;

private Party party(WorldData d, ClientData c, uint map, Position at)
{
    auto p = new Party(d, c, map, at);
    p.keepAtFullHealth = p.lastingHealth = true;
    return p;
}

private Creature summon(Party p, uint entry, Position at, ulong summoner = 0)
{
    auto one = p.world.summonCreature(p.map, entry, at, TempSpawnType.manual, 0, summoner);
    assert(one !is null, format!"creature %s summoned"(entry));
    p.tick();
    return one;
}

/// Highlord Kruul in the Blasted Lands: his greeting, his two hands at his sides, his summoner's first hound.
private void kruul(WorldData d, ClientData c)
{
    auto p = party(d, c, 0, Position(-11_650, -3086, 20.1));
    summon(p, 18_338, Position(-11_640, -3080, 20.1, 0));
    p.waitUntil(() => p.mobs(19_214).length == 2, 3, "his two Hands of the Highlord");
    // "Azeroth has cowered too long under our shadow! ...", "Your fate is sealed, Azeroth! ..."
    assert(p.heard(16_046) || p.heard(16_047), "his greeting");
    p.waitUntil(() => p.hasObject(183_278), 5, "his infernaling summoner");
    p.waitUntil(() => p.mobs(19_207).length > 0, 25, "an Infernal Hound from it");
}

/// A Pallid Horror in Stormwind Keep: its ring of Flameshockers and its fear on those near; slain, its Flameshockers gone and
/// Bolvar's thanks.
private void pallidHorror(WorldData d, ClientData c)
{
    auto p = party(d, c, 0, Position(-8445, 335, 122.6));
    auto horror = summon(p, 16_394, Position(-8435, 340, 122.6, 0));
    p.waitUntil(() => p.mobs(16_383).length >= 5, 3, "its Flameshockers");
    // Its Aura of Fear (28313) lands on its foes within 15 yards, not on it (the spell's enemies-around target).
    assert(p.players[0].character.state.auras.find(28_313) !is null, "its Aura of Fear on those near");
    p.hit(horror, horror.values.health);
    p.waitUntil(() => p.mobs(16_383).length == 0, 3, "its Flameshockers gone");
    p.waitUntil(() => p.heard(12_318), 3, "Bolvar's thanks");
}

/// The Shade of the Horseman over Goldshire: his words, his fires, every one put out, his landing, his death, the
/// Large Jack-o'-Lantern.
private void shadeOverGoldshire(WorldData d, ClientData c)
{
    import dmangos.scripting.api : EntityRef, SpellHit;

    auto p = party(d, c, 0, Position(-9450, 60, 56.5));
    p.world.calendar.gameEvents.start(12, on: true); // Hallow's End: its fires in the village
    p.waitUntil(() => p.mobs(23_537).length > 0, 15, "Goldshire's fires");
    auto shade = summon(p, 23_543, Position(-9528.89, -13.0, 73.86, 1.03));
    p.waitUntil(() => p.heard(22_022) /* "Prepare yourselves, the bells have tolled! ..." */, 3, "his coming");
    const player = EntityRef(p.players[0].character.state.guid);
    bool lit;
    foreach (second; 0 .. 380)
    {
        foreach (f; p.map.creaturesNear(Position(-9440, 60, 56), 150))
            if (f.spawn.entry == 23_537 && f.auras.find(42_074) !is null)
            {
                lit = true;
                f.ai.raiseFrom(SpellHit(player, 42_348, 16)); // a bucket's splash
            }
        foreach (t; 0 .. 10)
            p.tick();
        if (p.heard(22_027) /* "My flames have died, ..." */)
            break;
    }
    assert(lit, "his fires lit");
    assert(p.heard(22_027) /* "My flames have died, ..." */, "all fires out: he lands");
    assert(shade.alive);
    p.tick();
    p.hit(shade, shade.values.health);
    p.waitUntil(() => p.heard(22_757) /* "So eager you are, for my blood to spill. ..." */, 3, "his last words");
    p.waitUntil(() => p.hasObject(186_887), 3, "the Large Jack-o'-Lantern");
}

/// Salandria at the Throne of the Elements: her quest's event, her words, her run to the fire and back.
private void orphanAtTheThrone(WorldData d, ClientData c)
{
    // (By the fire she runs to, in hearing of her "Ow!  Hot!!" there: her other lines are whispers to her owner.)
    auto p = party(d, c, 530, Position(-735, 6944, 33));
    p.world.calendar.gameEvents.start(10, on: true); // Children's Week: the throne's trigger
    p.waitUntil(() => p.mobs(22_839).length > 0, 15, "the throne's trigger");
    auto me = p.players[0].character;
    const q = p.world.worldData.quests.quest(10_953);
    assert(q !is null, "Visit the Throne of the Elements");
    me.quests.add(*q);
    summon(p, 22_817, Position(-779, 6946, 33.4, 0), me.state.guid);
    p.waitUntil(() => p.heardWords("I'm gonna go have a closer look at the fire one!"), 4, "her wonder");
    assert(me.state.questStatus[10_953].status == QuestState.complete, "the quest's event");
    p.waitUntil(() => p.heardWords("Ow!  Hot!!"), 30, "too close to the fire");
    p.waitUntil(() => p.heardWords("Don't worry, I'm fine."), 30, "back with her owner");
}

void checkWorldB(WorldData d, ClientData c)
{
    import core.exception : AssertError;
    import std.stdio : stderr;

    bool passed = true;
    foreach (check; [&kruul, &pallidHorror, &shadeOverGoldshire, &orphanAtTheThrone])
        try
            check(d, c);
        catch (AssertError e)
        {
            stderr.writeln(e);
            passed = false;
        }
    assert(passed, "2.4.3 holidays' and world events' assertions failed");
}
