/// The Shattered Halls on the 2.4.3 spell records, creatures and Blade Dance placements.
module dmangos.world.tests.realrules_shatteredhalls;
version (ClientTbc):

import dmangos.scripting.api : EncounterState, EntityRef;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.objects.movement : Position;
import dmangos.world.objects.updatefields;
import dmangos.world.tests.encountertestparty : Party;

private void nethekurse(WorldData data, ClientData client, bool heroic)
{
    auto party = new Party(data, client, 540, Position(179, 287, -8), heroic);
    auto boss = party.mobs(16807)[0];
    int converts;
    foreach (c; party.mobs(17083))
    {
        if (c.position.distanceSq(Position(179,289,-8)) > 40*40) continue;
        assert(!boss.ai.inCombat, "the warlock waits for the four converts in his room");
        party.hit(c, c.values.get!UNIT_FIELD_HEALTH);
        party.tick();
        ++converts;
    }
    assert(converts == 4 && boss.ai.inCombat, "the last convert brings Nethekurse into combat");
    party.waitUntil(() => party.mobs(17471).length > 0, 20, "a Lesser Shadow Fissure appears");
    assert(!boss.auras.find(30502), "Dark Spin waits for low health");
    party.hit(boss, boss.values.get!UNIT_FIELD_HEALTH * 82 / 100);
    party.waitUntil(() => boss.auras.find(30502) !is null, 5, "Dark Spin at 20%");
    party.waitUntil(() => party.log.damageEvents.get(30505, 0) > 0, 6, "Dark Spin's shadow bolts hit the party");
    party.hit(boss, boss.values.get!UNIT_FIELD_HEALTH);
    party.tick();
    assert(party.world.askDungeon(party.map.instanceId, EntityRef.init, 16807) == EncounterState.done);
    import dmangos.world.objects.gameobject : GameObject, goStateActive;
    int doors;
    foreach (o; party.map.objectsNear(boss.position, 120))
        if (auto door = cast(GameObject) o)
            if (door.spawn.entry == 182539 || door.spawn.entry == 182540)
            {
                assert(door.goState == goStateActive);
                ++doors;
            }
    assert(doors == 2, "both chamber doors open on the kill");
}

private void omrogg(WorldData data, ClientData client, bool heroic)
{
    import dmangos.world.combat.unit : Blow, dealDamage;
    auto party = new Party(data, client, 540, Position(375, 57, -7), heroic);
    // Thunderclap refreshes the players' stats. Keep the unhealed test party alive for Beatdown.
    party.keepAtFullHealth = true;
    auto boss = party.mobs(16809)[0];
    party.hit(boss, 200);
    foreach (p; party.players[1 .. $]) dealDamage(party.map.unit(p.character.player.guid), party.map.unitOf(boss), 1, Blow.spell());
    party.waitUntil(() => party.mobs(19523).length == 1 && party.mobs(19524).length == 1, 2, "both heads speak");
    party.waitUntil(() => boss.auras.find(heroic ? 36056 : 30598) !is null, 40, "Burning Maul");
    party.waitUntil(() => party.log.damageEvents.get(30600, 0) > 0, 25, "Burning Maul triggers Blast Wave");
    const victim = boss.ai.hostVictim();
    assert(victim.isPlayer && victim.guid != party.players[0].character.player.guid, "Beatdown changes targets");
}

private void kargath(WorldData data, ClientData client, bool heroic)
{
    auto party = new Party(data, client, 540, Position(231, -84, 5), heroic);
    auto boss = party.mobs(16808)[0];
    party.hit(boss, 1);
    assert(party.mobs(20709).length >= 8);
    party.waitUntil(() => party.mobs(17621).length + party.mobs(17622).length + party.mobs(17623).length > 0,
        35, "a guard enters the arena");
    bool leftCenter;
    party.waitUntil(() {
        leftCenter |= boss.position.distanceSq(Position(231, -84, 5)) > 36;
        return leftCenter && party.log.damageEvents.get(30739, 0) > 0;
    }, 25, "Blade Dance moves across the cage and damages the party");
    boss.ai.evadeWithLinked(party.map);
    assert(party.world.askDungeon(party.map.instanceId, EntityRef.init, 16808) == EncounterState.failed);
}

private void convertWipe(WorldData data, ClientData client)
{
    auto party = new Party(data, client, 540, Position(160, 259, -13));
    auto boss = party.mobs(16807)[0];
    import dmangos.world.creatures.creature : Creature;
    Creature[] converts;
    foreach (c; party.mobs(17083))
        if (c.position.distanceSq(Position(179,289,-8)) < 40*40) converts ~= c;
    assert(converts.length == 4);
    party.hit(converts[0], converts[0].values.get!UNIT_FIELD_HEALTH);
    party.tick();
    party.hit(converts[1], 1);
    // Drop the party's combat with the converts while the warlock is still watching.
    foreach (c; converts[1 .. $]) c.ai.evadeWithLinked(party.map);
    assert(!boss.ai.inCombat);
    assert(party.map.unit(converts[0].guid).alive, "a wipe during the introduction restores the four converts");
}

void checkShatteredHalls(WorldData data, ClientData client)
{
    import dmangos.world.tests.encountertestparty : checkBosses;
    checkBosses(data, client, &nethekurse, &omrogg, &kargath);
    convertWipe(data, client);
}
