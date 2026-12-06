/// Normal and heroic Mana-Tombs on build 8606 and the imported world.
module dmangos.world.tests.realrules_manatombs;
version (ClientTbc):

import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.objects.movement : Position;
import dmangos.world.objects.updatefields;
import dmangos.world.tests.encountertestparty : Party, checkBosses;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.combat.unit : Blow, dealDamage;

private void pull(Party p, Creature boss)
{
    p.keepAtFullHealth = true;
    p.hit(boss, 100);
    foreach (s; p.players[1 .. $])
        dealDamage(p.map.unit(s.character.player.guid), p.map.unitOf(boss), 1, Blow.spell());
}

private void pandemonius(WorldData d, ClientData c, bool heroic)
{
    auto p = new Party(d, c, 557, Position(-71, -124, -1), heroic);
    auto boss = p.mobs(18341)[0];
    pull(p, boss);
    p.waitUntil(() => boss.auras.find(heroic ? 38759 : 32358) !is null, 25, "Dark Shell");
    const blast = heroic ? 38760 : 32325;
    p.waitUntil(() => p.log.casts.get(blast, 0) > 0, 25, "first Void Blast");
    p.waitUntil(() => p.log.casts.get(blast, 0) == 5, 8, "successive Void Blasts in one volley");
}

private void tavarok(WorldData d, ClientData c, bool heroic)
{
    auto p = new Party(d, c, 557, Position(-320, -222, -1), heroic);
    pull(p, p.mobs(18343)[0]);
    p.waitUntil(() {
        foreach (s; p.players[1 .. $])
            if (s.character.player.auras.find(32361)) return true;
        return false;
    }, 40, "the database spell list imprisons a player other than the tank");
}

private void shaffar(WorldData d, ClientData c, bool heroic)
{
    auto p = new Party(d, c, 557, Position(-184, 9, 17), heroic);
    auto boss = p.mobs(18344)[0];
    assert(p.mobs(18431).length == 3, "the three original beacons are world spawns");
    pull(p, boss);
    p.waitUntil(() {
        foreach (beacon; p.mobs(18431)) if (beacon.summon.summoner == boss.guid) return true;
        return false;
    }, 28, "Shaffar summons a new beacon");
    p.waitUntil(() => p.mobs(18430).length > 0, 28, "a surviving beacon becomes an apprentice");
    p.waitUntil(() => p.log.damageEvents.get(32363, 0) + p.log.damageEvents.get(32364, 0) > 0, 10, "Shaffar casts his bolts");
    bool allTransformed()
    {
        foreach (b; p.mobs(18431)) if (!b.summon.summoner) return false;
        return true;
    }
    p.waitUntil(&allTransformed, 10, "the opening beacons finish their transformation");
    boss.ai.evadeWithLinked(p.map);
    p.waitUntil(() {
        foreach (beacon; p.mobs(18431)) if (beacon.summon.summoner) return false;
        return !p.mobs(18430).length;
    }, 4, "a wipe clears summoned beacons and apprentices");
    p.waitUntil(() => p.mobs(18431).length == 3, 5, "a second pull gets the three original beacons");
}

void checkManaTombs(WorldData d, ClientData c) { checkBosses(d, c, &pandemonius, &tavarok, &shaffar); }
