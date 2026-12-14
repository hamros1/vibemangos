/// Serpentshrine Cavern's encounters on the 2.4.3 Spell.dbc and imported world, with in-memory characters.
module dmangos.world.tests.realrules_serpentshrine;

version (ClientTbc):

import dmangos.world.tests.encountertestparty : Party;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.scripting.api : EncounterState, EntityRef;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.objects.movement : Position;

private enum uint serpentshrine = 548;

/// Each of the party strikes `boss` for `damage`, so all three are on its threat list.
private void allHit(Party party, Creature boss, uint damage)
{
    import dmangos.world.combat.unit : Blow, dealDamage;

    foreach (p; party.players)
        dealDamage(party.map.unit(p.character.state.guid), party.map.unitOf(boss), damage, Blow.spell());
}

/// Hydross: his helpers' beams out of a fight; pure, Water Tomb and the first Mark of Hydross; drawn out of the
/// Cleansing Field he is corrupted (the beams stop, four tainted spawns); back in it pure again (four pure spawns);
/// his death ends the fight.
private void hydross(WorldData data, ClientData client)
{
    import std.format : format;

    auto party = new Party(data, client, serpentshrine, Position(-232, -366, -0.7));
    party.keepAtFullHealth = true;
    auto boss = party.mobs(21216)[0];
    assert(boss.ai.behaviourName == "boss_hydross_the_unstable");
    party.waitUntil(() => party.sawCast(38015), 7, "his helpers' Blue Beams out of a fight");
    allHit(party, boss, 1);
    party.waitUntil(() => party.heard(20231), 3, "his aggro line");
    party.waitUntil(() => party.sawCast(38235), 9, "Water Tomb");
    party.waitUntil(() => party.sawCast(38215), 9, "the first Mark of Hydross at fifteen seconds");
    assert(!party.sawCast(37961), "pure while in the field");
    // Drawn out of the field (his victim, the first, walks away; he follows).
    const home = boss.ai.hostLocation();
    foreach (i; 0 .. 3)
        party.move(i, Position(home.x + 40, home.y + 5 * i, home.z, 0));
    party.waitUntil(() => party.sawCast(37961) && party.heard(19606), 15, "out of the field, corrupted");
    party.waitUntil(() => party.mobs(22036).length == 4, 2, "four tainted spawns");
    party.waitUntil(() => party.sawCast(38246), 9, "Vile Sludge");
    foreach (spawn; party.mobs(22036))
        party.hit(spawn, spawn.values.health);
    foreach (i; 0 .. 3)
        party.move(i, Position(home.x + 2, home.y + i, home.z, 0));
    party.waitUntil(() => party.heard(19607), 15, "back in the field, pure again");
    party.waitUntil(() => party.mobs(22035).length == 4, 2, "four pure spawns");
    foreach (spawn; party.mobs(22035))
        party.hit(spawn, spawn.values.health);
    party.hit(boss, boss.values.health);
    party.waitUntil(() => party.heard(20238) || party.heard(20239), 3, "his death line");
    party.tick();
    const state = party.world.askDungeon(party.map.instanceId, EntityRef.init, 21216);
    assert(state == EncounterState.done, format("the fight is won, not %s", state));
}

void checkSerpentshrine(WorldData data, ClientData client)
{
    import core.exception : AssertError;
    import std.stdio : stderr;

    bool passed = true;
    foreach (check; [&hydross])
        try
            check(data, client);
        catch (AssertError e)
        {
            stderr.writeln(e);
            passed = false;
        }
    assert(passed, "Serpentshrine Cavern's checks");
}
