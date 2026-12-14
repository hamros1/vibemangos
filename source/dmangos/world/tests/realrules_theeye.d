/// Tempest Keep: The Eye's encounters on the 2.4.3 Spell.dbc and imported world, with in-memory characters.
module dmangos.world.tests.realrules_theeye;

version (ClientTbc):

import dmangos.world.tests.encountertestparty : Party;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.scripting.api : EncounterState, EntityRef;
import dmangos.world.objects.movement : Position;

private enum uint theEye = 550;

/// Each player of the party strikes `boss` for `damage`: all of them are on its threat list.
private void allHit(Party party, Creature boss, uint damage)
{
    import dmangos.world.combat.unit : Blow, dealDamage;

    foreach (p; party.players)
        dealDamage(party.map.unit(p.character.state.guid), party.map.unitOf(boss), damage, Blow.spell());
}

/// Void Reaver: his line; Pounding and its words; an Arcane Orb at the one beyond 18 yards; Knock Away; his death
/// line, and the fight won.
private void voidReaver(WorldData data, ClientData client)
{
    import std.format : format;

    auto party = new Party(data, client, theEye, Position(415, 405, 14.9));
    party.keepAtFullHealth = party.lastingHealth = true;
    party.move(2, Position(395, 395, 14.9)); // (beyond 18 yards of him)
    auto boss = party.mobs(19516)[0];
    assert(boss.ai.behaviourName == "boss_void_reaver");
    allHit(party, boss, 1);
    party.waitUntil(() => party.heard(20906), 3, "his aggro line");
    party.waitUntil(() => party.sawCast(34172), 5, "an Arcane Orb");
    party.waitUntil(() => party.sawCast(34162) && (party.heard(20911) || party.heard(20912)), 16,
        "Pounding, his words");
    party.waitUntil(() => party.sawCast(25778), 20, "Knock Away");
    party.hit(boss, boss.values.health);
    party.waitUntil(() => party.heard(20907), 3, "his death line");
    party.tick();
    const state = party.world.askDungeon(party.map.instanceId, EntityRef.init, 19516);
    assert(state == EncounterState.done, format("the fight is won, not %s", state));
}

/// Al'ar: to his first platform; an Ember or Flame Quills; his first death prevented (Ember Blast, Rebirth in the
/// middle); his second phase's Melt Armor and Dive Bomb with its two Embers; an Ember's death a fiftieth of his health;
/// his death, and the fight won.
private void alar(WorldData data, ClientData client)
{
    import std.format : format;

    auto party = new Party(data, client, theEye, Position(338, 50, 18.3));
    party.keepAtFullHealth = party.lastingHealth = true;
    auto boss = party.mobs(19514)[0];
    assert(boss.ai.behaviourName == "boss_alar");
    allHit(party, boss, 1);
    party.waitUntil(() => boss.ai.hostInCombat(), 3, "the fight");
    party.waitUntil(() => party.mobs(19551).length >= 1 || party.sawCast(34229), 40, "an Ember, or Flame Quills");
    party.hit(boss, boss.values.health);
    party.waitUntil(() => party.sawCast(34341), 3, "his first death prevented: Ember Blast");
    assert(boss.alive, "alive yet");
    party.waitUntil(() => party.sawCast(34342), 40, "Rebirth in the middle");
    party.waitUntil(() => party.sawCast(35410), 20, "Melt Armor");
    party.waitUntil(() => party.sawCast(35367), 30, "Dive Bomb's fire ball");
    party.waitUntil(() => party.mobs(19551).length >= 2, 12, "two Embers where he fell");
    const before = boss.values.health;
    auto ember = party.mobs(19551)[0];
    party.hit(ember, ember.values.health);
    party.tick();
    assert(boss.values.health < before, "an Ember's death, a fiftieth of his health");
    party.waitUntil(() { // (his death prevented until he lands)
        party.hit(boss, boss.values.health);
        return !boss.alive;
    }, 10, "his death, once landed");
    party.tick();
    const state = party.world.askDungeon(party.map.instanceId, EntityRef.init, 19514);
    assert(state == EncounterState.done, format("the fight is won, not %s", state));
}

/// High Astromancer Solarian: her words; Arcane Missiles; at fifty seconds the split (to the middle, gone, three
/// spotlights, four Solarium Agents at each, then two Solarium Priests, she at the third); under 20% her void form
/// (Solarian Transform, her words, 31000 armor, Void Bolt); her death, and the fight won.
private void solarian(WorldData data, ClientData client)
{
    import std.format : format;

    auto party = new Party(data, client, theEye, Position(437, -365, 18));
    party.keepAtFullHealth = party.lastingHealth = true;
    auto boss = party.mobs(18805)[0];
    assert(boss.ai.behaviourName == "boss_high_astromancer_solarian");
    // (the trash near her room, whose Domination would take the party, gone first)
    foreach (o; party.map.objectsNear(boss.position, 80))
        if (auto c = cast(Creature) o)
            if (c.alive && c.ai !is null && c.template_.entry != 18805 && c.template_.entry != 18928)
                c.ai.scriptDespawn(0);
    allHit(party, boss, 1);
    party.waitUntil(() => boss.ai.hostInCombat(), 3, "the fight");
    party.waitUntil(() => party.heard(20849), 2, "her words");
    party.waitUntil(() => party.sawCast(33031), 8, "Arcane Missiles");
    party.waitUntil(() => party.heard(20854) || party.heard(20855), 55, "the split, her words");
    party.waitUntil(() => party.mobs(18928).length == 4, 3, "three spotlights (and the room's own)");
    party.waitUntil(() => party.mobs(18925).length == 12, 8, "four Solarium Agents at each");
    party.waitUntil(() => party.mobs(18806).length == 2, 20, "two Solarium Priests");
    party.tick();
    assert(boss.values.displayId != 11686, "she is seen again");
    party.hit(boss, boss.values.health - boss.values.maxHealth / 6);
    party.waitUntil(() => party.sawCast(39117) && party.heard(20372), 3, "her void form");
    party.waitUntil(() => party.heard(20373), 4, "the void, her words");
    const armor = boss.values.armor;
    assert(armor >= 31_000, format("31000 armor, not %s", armor));
    party.waitUntil(() => party.sawCast(39329), 14, "Void Bolt");
    party.hit(boss, boss.values.health);
    party.waitUntil(() => !boss.alive, 3, "her death");
    party.waitUntil(() => party.heard(20850), 2, "her last words");
    party.tick();
    const state = party.world.askDungeon(party.map.instanceId, EntityRef.init, 18805);
    assert(state == EncounterState.done, format("the fight is won, not %s", state));
}

void checkTheEye(WorldData data, ClientData client)
{
    import core.exception : AssertError;
    import std.stdio : stderr;

    bool passed = true;
    foreach (check; [&alar, &voidReaver, &solarian])
        try
            check(data, client);
        catch (AssertError e)
        {
            stderr.writeln(e);
            passed = false;
        }
    assert(passed, "The Eye's checks");
}
