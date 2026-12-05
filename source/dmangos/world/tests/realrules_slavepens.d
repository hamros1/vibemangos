/// Slave Pens encounters on build 8606 and the imported 2.4.3 world.
module dmangos.world.tests.realrules_slavepens;
version (ClientTbc):

import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.objects.movement : Position;
import dmangos.world.objects.updatefields;
import dmangos.world.tests.encountertestparty : Party, checkBosses;

private void rokmar(WorldData data, ClientData client, bool heroic)
{
    auto party = new Party(data, client, 547, Position(24, -447, 3), heroic);
    auto boss = party.mobs(17991)[0];
    assert(!boss.auras.find(34970));
    party.hit(boss, 1);
    // Source spell-list condition 872 checks the caster's health (unit_condition 728).
    foreach (_; 0 .. 30)
    {
        party.tick();
        assert(!boss.auras.find(34970), "Rokmar cast Enrage above the database's 20% threshold");
    }
    party.hit(boss, boss.values.get!UNIT_FIELD_HEALTH * 83 / 100);
    party.waitUntil(() => boss.auras.find(34970) !is null, 5, "Rokmar enrages at low health");
}

private void mennu(WorldData data, ClientData client, bool heroic)
{
    auto party = new Party(data, client, 547, Position(128, -380, 30), heroic);
    party.keepAtFullHealth = true;
    auto boss = party.mobs(17941)[0];
    const health = boss.values.get!UNIT_FIELD_HEALTH;
    party.hit(boss, health / 2);
    party.waitUntil(() => party.mobs(20208).length != 0, 40, "Mennu summons his Healing Ward below 75%");
    party.waitUntil(() => boss.values.get!UNIT_FIELD_HEALTH > health - health / 2, 8, "the ward heals Mennu");
    auto ward = party.mobs(20208)[0];
    assert(ward.scriptRooted && ward.auras.find(heroic ? 38799 : 34978));
    party.waitUntil(() => boss.auras.find(31986) !is null, 25, "Stoneskin covers Mennu in range");
    auto stone = party.mobs(18177)[0];
    party.hit(stone, stone.values.get!UNIT_FIELD_HEALTH);
    party.waitUntil(() => !boss.auras.find(31986), 2, "destroying Stoneskin removes its protection");
    boss.ai.evadeWithLinked(party.map);
    party.tick();
    assert(party.mobs(20208).length == 0, "Mennu's wards leave on a wipe");
}

private void quagmirran(WorldData data, ClientData client, bool heroic)
{
    import dmangos.scripting.api : EncounterState, EntityRef;
    auto party = new Party(data, client, 547, Position(-281, -667, 9), heroic);
    party.keepAtFullHealth = true;
    auto boss = party.mobs(17942)[0];
    party.hit(boss, 1);
    party.waitUntil(() => party.log.damageEvents.get(38163, 0) >= 2, 35, "Acid Spray pulses toward the chosen player");
    party.waitUntil(() => party.log.damageEvents.get(heroic ? 39340 : 34780, 0) > 0, 45, "Poison Bolt Volley");
    party.hit(boss, boss.values.get!UNIT_FIELD_HEALTH);
    party.tick();
    assert(party.world.askDungeon(party.map.instanceId, EntityRef.init, 17942) == EncounterState.done);
}

void checkSlavePens(WorldData data, ClientData client)
{
    checkBosses(data, client, &mennu, &rokmar, &quagmirran);
}
