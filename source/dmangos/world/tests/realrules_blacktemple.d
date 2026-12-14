/// Black Temple's encounters on the 2.4.3 Spell.dbc and imported world, with in-memory characters.
module dmangos.world.tests.realrules_blacktemple;

version (ClientTbc):

import dmangos.world.tests.encountertestparty : Party;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.objects.gameobject : GameObject;
import dmangos.scripting.api : EncounterState, EntityRef;
import dmangos.world.objects.movement : Position;

private enum uint blackTemple = 564;

/// Each player of the party strikes `boss` for `damage`: all of them are on its threat list.
private void allHit(Party party, Creature boss, uint damage)
{
    import dmangos.world.combat.unit : Blow, dealDamage;

    foreach (p; party.players)
        dealDamage(party.map.unit(p.character.state.guid), party.map.unitOf(boss), damage, Blow.spell());
}

/// High Warlord Naj'entus: his words; Needle Spine; Impaling Spine at a player not his victim, its line, a Naj'entus
/// Spine where the player stands; the spine taken up ending the impaling; Tidal Shield holding his spines until a
/// hurled spine breaks it (Tidal Burst, its line); his death, and the fight won.
private void najentus(WorldData data, ClientData client)
{
    import std.format : format;

    auto party = new Party(data, client, blackTemple, Position(420, 740, 15.1));
    party.keepAtFullHealth = party.lastingHealth = true;
    auto boss = party.mobs(22887)[0];
    assert(boss.ai.behaviourName == "boss_najentus");
    allHit(party, boss, 1);
    party.waitUntil(() => boss.ai.hostInCombat(), 3, "the fight");
    party.tick();
    assert(boss.auras.find(19818) !is null, "Double Attack");
    party.waitUntil(() => party.heard(21085), 2, "his words");
    party.waitUntil(() => party.sawCast(39835), 13, "Needle Spine");
    party.waitUntil(() => party.sawCast(39837), 12, "Impaling Spine");
    party.waitUntil(() => party.heard(21089) || party.heard(21090), 2, "its line");
    size_t impaled = size_t.max;
    foreach (i, p; party.players)
        if (p.character.state.auras.find(39837) !is null)
            impaled = i;
    assert(impaled != size_t.max, "a player impaled");
    party.tick();
    assert(party.hasObject(185584), "a Naj'entus Spine where the player stands");
    auto spineTaker = party.players[impaled].character;
    GameObject spine;
    foreach (o; party.map.objectsNear(spineTaker.state.position, 10))
        if (auto go = cast(GameObject) o)
            if (go.spawn.entry == 185584) spine = go;
    assert(spine !is null, "the spine near the impaled");
    spineTaker.objects.scriptTakesUse(spine); // (its script; its use's spell, Create Naj'entus Spine, after)
    spineTaker.spells.castForcedOnSelf(39956);
    party.tick();
    assert(spineTaker.state.auras.find(39837) is null, "the impaling over");
    assert(spineTaker.state.inventory.count(32408) == 1, "the spine in hand");
    party.waitUntil(() => party.sawCast(39872), 50, "Tidal Shield");
    party.tick();
    assert(boss.auras.find(39872) !is null, "shielded");
    spineTaker.spells.castTriggeredAt(39948, boss.guid); // Hurl Spine
    party.waitUntil(() => party.sawCast(39878), 2, "Tidal Burst");
    assert(party.heard(21088) || party.heard(21087) || party.heard(21095), "its line");
    assert(boss.auras.find(39872) is null, "the shield broken");
    party.hit(boss, boss.values.health);
    party.waitUntil(() => !boss.alive, 3, "his death");
    party.waitUntil(() => party.heard(21093), 2, "his last words");
    party.tick();
    const state = party.world.askDungeon(party.map.instanceId, EntityRef.init, 22887);
    assert(state == EncounterState.done, format("the fight is won, not %s", state));
}

/// Black Temple's checks.
void checkBlackTemple(WorldData data, ClientData client)
{
    import core.exception : AssertError;
    import std.stdio : stderr;

    bool passed = true;
    foreach (check; [&najentus])
        try
            check(data, client);
        catch (AssertError e)
        {
            stderr.writeln(e);
            passed = false;
        }
    assert(passed, "Black Temple's checks");
}
