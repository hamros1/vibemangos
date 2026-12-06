/// Hellfire Ramparts encounters on the 2.4.3 Spell.dbc and imported world, with in-memory characters.
module dmangos.world.tests.realrules_ramparts;

version (ClientTbc):

import dmangos.world.tests.encountertestparty : Party;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.scripting.api : EncounterState, EntityRef;
import dmangos.world.objects.movement : Position;
import dmangos.world.objects.updatefields;

private void gargolmar(WorldData data, ClientData client, bool heroic)
{
    auto party = new Party(data, client, 543, Position(-1181, 1453, 68), heroic);
    auto boss = party.mobs(17306)[0];
    assert(boss.ai.behaviourName == "boss_watchkeeper_gargolmar", "Gargolmar has his database script");
    party.hit(boss, 1);
    party.waitUntil(() => party.heard(17502) || party.heard(17503) || party.heard(17504), 2, "his aggro line");
    party.waitUntil(() => party.players[0].character.player.auras.find(heroic ? 36814 : 30641) !is null, 20, "Mortal Wound");
    party.waitUntil(() => party.sawCast(34645) && party.heard(17499), 30, "Bellowing Surge, and its line");
    party.waitUntil(() => party.sawCast(32154), 40, "Overpower");
    party.hit(boss, boss.values.get!UNIT_FIELD_HEALTH * 85 / 100);
    party.waitUntil(() => boss.auras.find(22857) !is null, 10, "Retaliation below 20%");
}

private void omor(WorldData data, ClientData client, bool heroic)
{
    auto party = new Party(data, client, 543, Position(-1122, 1717, 89), heroic);
    auto boss = party.mobs(17308)[0];
    assert(boss.ai.behaviourName == "boss_omor_the_unscarred");
    party.hit(boss, 1);
    party.waitUntil(() => party.log.damageEvents.get(heroic ? 39298 : 30697, 0) > 0, 45, "the aura damages another party member");
    foreach (hit; party.log.damageTargets[heroic ? 39298 : 30697]) assert(hit[0] != hit[1]);
    party.waitUntil(() => party.mobs(17540).length != 0, 40, "Fiendish Hound");
    const hound = EntityRef(party.mobs(17540)[0].guid);
    auto copy = party.world.instanceScript(party.map.instanceId);
    assert(copy.keepsCheckpoint(hound));
    boss.ai.evadeWithLinked(party.map);
    assert(!copy.keepsCheckpoint(hound) && copy.ask(EntityRef.init, 17308) == EncounterState.failed);
}

private void riderAndDragon(WorldData data, ClientData client, bool heroic)
{
    auto party = new Party(data, client, 543, Position(-1381, 1718, 83), heroic);
    auto sentries = party.mobs(17517);
    assert(sentries.length == 2 && party.mobs(17537).length == 0);
    party.hit(sentries[0], sentries[0].values.get!UNIT_FIELD_HEALTH);
    party.tick();
    assert(party.mobs(17537).length == 0);
    party.hit(sentries[1], sentries[1].values.get!UNIT_FIELD_HEALTH);
    party.waitUntil(() => party.mobs(17537).length == 1, 40, "the Herald delivers Vazruden after both sentries die");
    auto rider = party.mobs(17537)[0], dragon = party.mobs(17307)[0];
    assert(rider.ai.behaviourName == "boss_vazruden" && dragon.template_.entry == (heroic ? 18432 : 17536));
    const airFire = heroic ? 32492 : 23972;
    party.waitUntil(() => party.log.damageEvents.get(airFire, 0) != 0, 55, "airborne Liquid Fire burns the group");
    if (!heroic) party.waitUntil(() => party.sawCast(15655), 20, "Vazruden's Shield Slam");
    if (heroic) party.hit(dragon, dragon.values.get!UNIT_FIELD_HEALTH * 81 / 100);
    else party.hit(rider, rider.values.get!UNIT_FIELD_HEALTH * 65 / 100);
    party.waitUntil(() => !dragon.scriptFlying, 15,
        heroic ? "Nazan lands at 20% while Vazruden is healthy" : "Vazruden calls Nazan down at 40%");
    party.waitUntil(() => party.log.damageEvents.get(heroic ? 36920 : 34653, 0) != 0, 40, "ground fireball");
    if (heroic) party.waitUntil(() => party.sawCast(39427), 5, "Bellowing Roar on the ground");
    party.waitUntil(() => party.hasObject(heroic ? 182533 : 181890), 4, "ground fireball leaves Liquid Fire");
    const chest = heroic ? 185169 : 185168;
    auto first = heroic ? dragon : rider, last = heroic ? rider : dragon;
    party.hit(first, first.values.get!UNIT_FIELD_HEALTH);
    party.tick();
    assert(!party.hasObject(chest));
    party.hit(last, last.values.get!UNIT_FIELD_HEALTH);
    party.waitUntil(() => party.hasObject(chest), 5, "both deaths unlock the difficulty's chest");
    assert(party.world.askDungeon(party.map.instanceId, EntityRef.init, 17307) == EncounterState.done);
}

void checkRamparts(WorldData data, ClientData client)
{
    gargolmar(data, client, false);
    gargolmar(data, client, true);
    omor(data, client, false);
    omor(data, client, true);
    riderAndDragon(data, client, false);
    riderAndDragon(data, client, true);
}
