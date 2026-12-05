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

void checkSlavePens(WorldData data, ClientData client)
{
    checkBosses(data, client, &rokmar);
}
