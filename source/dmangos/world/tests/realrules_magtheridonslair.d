/// Magtheridon's Lair's encounter on the 2.4.3 Spell.dbc and imported world, with in-memory characters.
module dmangos.world.tests.realrules_magtheridonslair;

version (ClientTbc):

import dmangos.world.tests.encountertestparty : Party;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.scripting.api : EncounterState, EntityRef;
import dmangos.world.objects.movement : Position;

private enum uint magtheridonsLair = 544;

/// The channelers channel at him; set upon, his bonds weaken; the five dead, he breaks free. A cube's user grasps
/// him through its trigger, five grasps cage him, one let go frees him and exhausts its user. Blaze, Quake and Blast
/// Nova come; under 30% the hall falls and Debris follows; his death ends the fight.
private void magtheridon(WorldData data, ClientData client)
{
    import dmangos.world.objects.gameobject : GameObject;
    import std.typecons : Yes;

    auto party = new Party(data, client, magtheridonsLair, Position(-30, 2, 0.7)); // (within hearing of his emotes)
    party.keepAtFullHealth = true;
    auto boss = party.mobs(17257)[0];
    assert(boss.ai.behaviourName == "boss_magtheridon");
    party.waitUntil(() => party.sawCast(30207), 7, "the channelers channel at him");
    auto channelers = party.mobs(17256);
    assert(channelers.length == 5, "five channelers");
    party.hit(channelers[0], 1);
    party.waitUntil(() => party.heard(13689), 3, "his bonds weaken");
    assert(party.world.askDungeon(party.map.instanceId, EntityRef.init, 17256) == EncounterState.inProgress);
    assert(!boss.ai.inCombat, "still caged");
    foreach (c; channelers)
        party.hit(c, c.values.health);
    party.waitUntil(() => party.sawCast(30531), 2, "Soul Transfer as they die");
    party.waitUntil(() => !boss.ai.hostHasAura(EntityRef(boss.guid), 30207), 4, "their grasps on him gone with them");
    party.waitUntil(() => party.heard(13691) && party.heard(17346), 3, "the five dead, he breaks free");
    party.waitUntil(() => boss.ai.inCombat, 5, "and fights");

    // A cube: its user channels at the trigger above it, which grasps him.
    GameObject cubeAt(Position near)
    {
        foreach (o; party.map.objectsNear(near, 6))
            if (auto go = cast(GameObject) o)
                if (go.spawn.entry == 181713)
                    return go;
        assert(false, "no cube there");
    }
    const first = Position(-54.2, 2.3, 0.6);
    const him = EntityRef(boss.guid);
    // The other four triggers grasp him as their cubes' users would.
    foreach (trigger; party.mobs(17376))
        if (trigger.position.distanceSq(Position(first.x, first.y, trigger.position.z, 0)) > 25)
            trigger.ai.castFor(30166, boss.guid, Yes.triggered);
    party.tick();
    assert(!boss.ai.hostHasAura(him, 30168), "four grasps do not cage him");
    party.move(0, Position(first.x + 2, first.y, first.z, 0));
    const user = party.players[0].character.state.guid;
    party.world.objectScripts.gameObjectUsed(cubeAt(first), party.map, user);
    party.waitUntil(() => party.map.unit(user).auraSet.find(30410) !is null, 2, "the cube's user channels");
    party.waitUntil(() => boss.ai.hostHasAura(him, 30168), 2, "its trigger's grasp, the fifth, cages him");
    party.waitUntil(() => party.heard(17348), 2, "\"Not again!\"");
    party.players[0].character.spells.channel.end(Yes.cancelled); // (its user lets go)
    party.waitUntil(() => !boss.ai.hostHasAura(him, 30168), 2, "one let go, the cage goes");
    party.waitUntil(() => party.map.unit(user).auraSet.find(44032) !is null, 2, "Mind Exhaustion on its user");
    party.world.objectScripts.gameObjectUsed(cubeAt(first), party.map, user);
    party.tick();
    assert(party.map.unit(user).auraSet.find(30410) is null, "exhausted, the cube does nothing");

    party.waitUntil(() => party.sawCast(30541), 15, "Blaze");
    party.waitUntil(() => party.sawCast(30657), 40, "Quake at forty seconds");
    party.waitUntil(() => party.sawCast(30616) && party.heard(18739), 20, "Blast Nova at 55 seconds");
    party.hit(boss, boss.values.health * 72 / 100);
    party.waitUntil(() => party.heard(17336), 3, "under 30%: the walls");
    party.waitUntil(() => party.sawCast(36455), 7, "the hall shakes");
    party.waitUntil(() => party.sawCast(36449), 10, "Debris Knockdown");
    party.waitUntil(() => party.sawCast(30632), 17, "a Debris warning");
    party.waitUntil(() => party.sawCast(30631), 11, "and its fall ten seconds on");
    party.hit(boss, boss.values.health);
    party.waitUntil(() => party.heard(17347), 3, "his death line");
    party.tick();
    assert(party.world.askDungeon(party.map.instanceId, EntityRef.init, 17257) == EncounterState.done);
}

void checkMagtheridonsLair(WorldData data, ClientData client)
{
    magtheridon(data, client);
}
