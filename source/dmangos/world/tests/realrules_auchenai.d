/// The Crypts use the dungeon's ordinary kill records. There are no encounter doors.
module dmangos.world.tests.realrules_auchenai;
version (ClientTbc):

import dmangos.world.combat.unit : Blow, dealDamage;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.objects.movement : Position;
import dmangos.world.objects.updatefields;
import dmangos.world.tests.encountertestparty : Party, checkBosses;

private void shirrak(WorldData d, ClientData c, bool heroic)
{
    auto p = new Party(d, c, 558, Position(-51, -163, 26), heroic);
    auto boss = p.mobs(18371)[0];
    p.keepAtFullHealth = true;
    p.hit(boss, 100);
    foreach (s; p.players[1 .. $]) dealDamage(p.map.unit(s.character.player.guid), p.map.unitOf(boss), 1, Blow.spell());
    p.waitUntil(() {
        auto aura = p.players[0].character.player.auras.find(32264);
        return aura && aura.stacks == 4;
    }, 6, "Inhibit Magic has four stacks in melee");
    auto far = boss.position;
    far.x += 48;
    p.move(2, far);
    p.waitUntil(() {
        auto aura = p.players[2].character.player.auras.find(32264);
        return aura && aura.stacks == 1;
    }, 6, "moving away immediately reduces the next Inhibit Magic pulse");
    p.move(2, boss.position);
    p.waitUntil(() => p.mobs(18374).length != 0, 25, "Focus Fire puts its marker down");
    p.waitUntil(() => p.log.damageEvents.get(heroic ? 38382 : 32302, 0) > 0, 10, "the warned spot erupts");
}
private void maladaar(WorldData d, ClientData c, bool heroic)
{
    auto p = new Party(d, c, 558, Position(67, -388, 27), heroic);
    auto boss = p.mobs(18373)[0];
    p.keepAtFullHealth = true;
    p.hit(boss, 100);
    foreach (s; p.players[1 .. $]) dealDamage(p.map.unit(s.character.player.guid), p.map.unitOf(boss), 1, Blow.spell());
    p.waitUntil(() => p.mobs(18441).length != 0, 45, "Maladaar steals a party member's soul");
    auto copy = p.mobs(18441)[0];
    p.waitUntil(() => p.log.casts.get(37335, 0) > 0, 15, "the warrior copy uses its Mortal Strike list");
    auto victim = p.players[1].character.player.auras.find(32346) ? p.players[1] : p.players[2];
    assert(victim.character.player.auras.find(32346));
    p.hit(copy, copy.values.get!UNIT_FIELD_HEALTH);
    p.waitUntil(() => !victim.character.player.auras.find(32346), 3, "killing the copy releases the stolen soul");
    p.hit(boss, boss.values.get!UNIT_FIELD_HEALTH * (heroic ? 76 : 86) / 100);
    p.waitUntil(() => p.mobs(18478).length == 1, 8, "one Avatar of the Martyred appears");
    p.hit(boss, boss.values.get!UNIT_FIELD_HEALTH);
    p.waitUntil(() => p.mobs(19412).length == 1, 4, "D'ore is freed");
    assert(p.mobs(18478).length == 1, "the Avatar survives Maladaar");
    assert(p.world.dungeons.entryKilledInInstance(p.map.instanceId, 18373));
}
void checkAuchenai(WorldData d, ClientData c) { checkBosses(d, c, &shirrak, &maladaar); }
