/// Hellfire Ramparts encounters on the real Spell.dbc and imported world, with in-memory characters.
module dmangos.world.tests.realrules_ramparts;

import dmangos.clientversion : byVersion;

static if (byVersion!(false, true, true)):

import dmangos.world.tests.encountertestparty : Party;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.scripting.api : EncounterState, EntityRef;
import dmangos.world.objects.movement : Position;
import dmangos.protocol.updatefields;

private void gargolmar(WorldData data, ClientData client, bool heroic)
{
    auto party = new Party(data, client, 543, Position(-1181, 1453, 68), heroic);
    auto boss = party.mobs(17306)[0];
    assert(boss.ai.behaviourName == "boss_watchkeeper_gargolmar", "Gargolmar has his database script");
    party.hit(boss, 1);
    party.waitUntil(() => party.heard(17502) || party.heard(17503) || party.heard(17504), 2, "his aggro line");
    party.waitUntil(() => party.players[0].character.state.auras.find(heroic ? 36814 : 30641) !is null, 20, "Mortal Wound");
    party.waitUntil(() => party.sawCast(34645) && party.heard(17499), 30, "Bellowing Surge, and its line");
    party.waitUntil(() => party.sawCast(32154), 40, "Overpower");
    party.hit(boss, boss.values.health * 85 / 100);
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
    boss.ai.evadeWithLinked();
    assert(!copy.keepsCheckpoint(hound) && copy.ask(EntityRef.init, 17308) == EncounterState.failed);
}

private void riderAndDragon(WorldData data, ClientData client, bool heroic)
{
    auto party = new Party(data, client, 543, Position(-1381, 1718, 83), heroic);
    auto sentries = party.mobs(17517);
    assert(sentries.length == 2 && party.mobs(17537).length == 0);
    party.hit(sentries[0], sentries[0].values.health);
    party.tick();
    assert(party.mobs(17537).length == 0);
    party.hit(sentries[1], sentries[1].values.health);
    party.waitUntil(() => party.mobs(17537).length == 1, 40, "the Herald delivers Vazruden after both sentries die");
    auto rider = party.mobs(17537)[0], dragon = party.mobs(17307)[0];
    assert(rider.ai.behaviourName == "boss_vazruden" && dragon.template_.entry == (heroic ? 18432 : 17536));
    const airFire = heroic ? 32492 : 23972;
    party.waitUntil(() => party.log.damageEvents.get(airFire, 0) != 0, 55, "airborne Liquid Fire burns the group");
    if (!heroic) party.waitUntil(() => party.sawCast(15655), 20, "Vazruden's Shield Slam");
    if (heroic) party.hit(dragon, dragon.values.health * 81 / 100);
    else party.hit(rider, rider.values.health * 65 / 100);
    party.waitUntil(() => !dragon.scriptFlying, 15,
        heroic ? "Nazan lands at 20% while Vazruden is healthy" : "Vazruden calls Nazan down at 40%");
    party.waitUntil(() => party.log.damageEvents.get(heroic ? 36920 : 34653, 0) != 0, 40, "ground fireball");
    if (heroic) party.waitUntil(() => party.sawCast(39427), 5, "Bellowing Roar on the ground");
    party.waitUntil(() => party.hasObject(heroic ? 182533 : 181890), 4, "ground fireball leaves Liquid Fire");
    const chest = heroic ? 185169 : 185168;
    auto first = heroic ? dragon : rider, last = heroic ? rider : dragon;
    static if (byVersion!(false, false, true))
    {
        const dungeon = heroic ? 188 : 136;
        const slot = client.lfgDungeons.lookup(dungeon).slot;
        auto group = party.world.groups.of(party.players[0].character.state.guid);
        group.formedForDungeon(slot, null, null);
    }
    party.hit(first, first.values.health);
    party.tick();
    assert(!party.hasObject(chest), "one death must not spawn the chest");
    static if (byVersion!(false, false, true))
    {
        assert(!(party.world.dungeons.encountersDone(party.map.instanceId) & 4), "one death must not complete the encounter");
        assert(!(group.dungeonFlags & 2), "one death must not complete the Dungeon Finder run");
    }
    party.hit(last, last.values.health);
    party.waitUntil(() => party.hasObject(chest), 5, "both deaths unlock the difficulty's chest");
    assert(party.world.askDungeon(party.map.instanceId, EntityRef.init, 17307) == EncounterState.done);
    static if (byVersion!(false, false, true))
    {
        assert(party.world.dungeons.encountersDone(party.map.instanceId) & 4);
        party.waitUntil(() => (group.dungeonFlags & 2) != 0, 3, "both deaths complete the Dungeon Finder run");
        lootRewardChest(party, chest);
    }
}

version (ClientWotlk)
private void lootRewardChest(Party party, uint chest)
{
    import dmangos.protocol.spell : ClientCastSpell, SpellTargets, TargetFlags;
    import dmangos.world.objects.gameobject : GameObject;

    GameObject reward;
    foreach (object; party.map.objectsNear(party.players[0].character.state.position, 800))
        if (auto go = cast(GameObject) object)
            if (go.spawn.entry == chest)
            {
                reward = go;
                break;
            }
    assert(reward !is null);
    party.move(0, reward.position);
    const opening = ClientCastSpell(1, 6_247, 0, SpellTargets(mask: TargetFlags.gameObject, gameObject: reward.guid)).encode();
    party.players[0].fromHome(cast(ushort) opening.opcode, opening.body_);
    party.waitUntil(() => reward.loot !is null && reward.loot.items.length != 0, 8, "the reward chest opens with loot");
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

version (ClientWotlk) version (unittest) unittest
{
    import dmangos.world.tests.realspelltests : RealWorld, haveRealData;

    if (haveRealData())
    {
        auto lab = RealWorld.make();
        checkRamparts(lab.context.worldData, lab.context.editClientData);
    }
}
