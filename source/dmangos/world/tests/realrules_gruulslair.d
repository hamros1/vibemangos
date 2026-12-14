/// Gruul's Lair's encounters on the 2.4.3 Spell.dbc and imported world, with in-memory characters.
module dmangos.world.tests.realrules_gruulslair;

version (ClientTbc):

import dmangos.world.tests.encountertestparty : Party;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.scripting.api : EncounterState, EntityRef;
import dmangos.world.objects.movement : Position;

private enum uint gruulsLair = 565;

/// Maulgar's council fights with him; a line as each falls; under half his health Flurry, then his charge; his death
/// ends the fight.
private void maulgar(WorldData data, ClientData client)
{
    auto party = new Party(data, client, gruulsLair, Position(120, 192, -11.5));
    party.keepAtFullHealth = true;
    auto king = party.mobs(18831)[0];
    assert(king.ai.behaviourName == "boss_high_king_maulgar");
    party.hit(king, 1);
    party.waitUntil(() => party.heard(20066), 3, "his aggro line");
    foreach (entry; [18832u, 18834, 18835, 18836])
        party.waitUntil(() => party.mobs(entry).length == 1 && party.mobs(entry)[0].ai.inCombat, 3,
            "his council fights with him");
    party.waitUntil(() => party.sawCast(33054), 3, "Krosh's Spell Shield");
    auto kiggler = party.mobs(18835)[0];
    assert(kiggler.ai.rangedMode, "Kiggler keeps his distance to cast");
    foreach (_; 0 .. 250) // (nearly thirty seconds into the fight)
        party.tick();
    const at = kiggler.ai.hostLocation();
    party.move(0, Position(at.x + 2, at.y, at.z, 0)); // (the one on his threat list)
    party.waitUntil(() => party.sawCast(33237), 6, "Kiggler's Arcane Explosion at the one beside him");
    party.waitUntil(() => party.mobs(18847).length > 0, 12, "Olm's Wild Fel Stalker");
    auto krosh = party.mobs(18832)[0];
    party.hit(krosh, krosh.values.health);
    party.waitUntil(() => party.heard(20068), 3, "a line as the first of them falls");
    party.hit(king, king.values.health * 55 / 100);
    party.waitUntil(() => party.sawCast(33232) && party.heard(20067), 3, "Flurry under half");
    party.waitUntil(() => party.sawCast(26561), 5, "then his charge");
    foreach (entry; [18834u, 18835, 18836])
        foreach (council; party.mobs(entry))
            party.hit(council, council.values.health);
    party.waitUntil(() => party.heard(20071), 3, "the fourth's line");
    party.hit(king, king.values.health);
    party.waitUntil(() => party.heard(20075), 3, "his death line");
    party.tick();
    const state = party.world.askDungeon(party.map.instanceId, EntityRef.init, 18831);
    import std.format : format;
    assert(state == EncounterState.done, format("the fight is won, not %s", state));
}

/// Gruul: Hurtful Strike and Cave In early; Growth at thirty seconds; Ground Slam, its grasp on the players, and
/// Shatter as he stops looking about; his death ends the fight.
private void gruul(WorldData data, ClientData client)
{
    auto party = new Party(data, client, gruulsLair, Position(225, 350, -4.7));
    party.keepAtFullHealth = true;
    auto boss = party.mobs(19044)[0];
    assert(boss.ai.behaviourName == "boss_gruul");
    party.hit(boss, 1);
    party.waitUntil(() => party.heard(20116), 3, "his aggro line");
    party.waitUntil(() => party.sawCast(33813), 8, "Hurtful Strike");
    party.waitUntil(() => party.sawCast(36240), 12, "Cave In");
    party.waitUntil(() => party.sawCast(36300) && party.heard(18790), 22, "Growth at thirty seconds");
    party.waitUntil(() => party.sawCast(33525), 12, "Ground Slam at 35-40 seconds");
    party.waitUntil(() => party.heard(20117) || party.heard(20118), 2, "with its line");
    const first = party.players[0].character.state.guid;
    party.waitUntil(() => party.map.unit(first).auraSet.find(33572) !is null, 4, "Gronn Lord's Grasp on the players");
    party.waitUntil(() => party.map.unit(first).auraSet.find(33652) !is null, 10, "five stacks: Stoned");
    party.waitUntil(() => party.sawCast(33654), 14, "Shatter as he stops looking about");
    party.waitUntil(() => party.sawCast(33671), 2, "the stoned burst");
    party.tick();
    assert(party.map.unit(first).auraSet.find(33572) is null && party.map.unit(first).auraSet.find(33652) is null,
        "the grasp and the stone gone");
    party.hit(boss, boss.values.health);
    party.waitUntil(() => party.world.askDungeon(party.map.instanceId, EntityRef.init, 19044) == EncounterState.done, 3,
        "his death ends the fight");
}

void checkGruulsLair(WorldData data, ClientData client)
{
    import core.exception : AssertError;
    import std.stdio : stderr;

    bool passed = true;
    foreach (check; [&maulgar, &gruul])
        try
            check(data, client);
        catch (AssertError e)
        {
            stderr.writeln(e);
            passed = false;
        }
    assert(passed, "Gruul's Lair's checks");
}
