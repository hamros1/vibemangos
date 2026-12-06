/// The Underbog on its build 8606 spells and imported world spawns.
module dmangos.world.tests.realrules_underbog;
version (ClientTbc):

import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.objects.movement : Position;
import dmangos.world.objects.updatefields;
import dmangos.world.tests.encountertestparty : Party, checkBosses;

private void hungarfen(WorldData data, ClientData client, bool heroic)
{
    auto p = new Party(data, client, 546, Position(-121, -389, 37), heroic);
    auto boss = p.mobs(17770)[0];
    p.keepAtFullHealth = true;
    p.hit(boss, 1);
    p.waitUntil(() => p.mobs(17990).length > 0, 10, "a mushroom sprouts near its player");
    auto mushroom = p.mobs(17990)[0];
    p.waitUntil(() => mushroom.auras.find(31698) !is null, 5, "the mushroom grows");
    p.waitUntil(() => p.log.damageEvents.get(34168, 0) > 0, 20, "the mushroom releases its cloud");
    const health = boss.values.get!UNIT_FIELD_HEALTH;
    p.hit(boss, health * 81 / 100);
    p.waitUntil(() => boss.auras.find(31673) !is null, 4, "Foul Spores roots Hungarfen at 20%");
    p.waitUntil(() => boss.values.get!UNIT_FIELD_HEALTH > health - health * 81 / 100, 5, "Foul Spores heals him");
    boss.ai.evadeWithLinked(p.map);
    p.tick();
    assert(p.mobs(17990).length == 0, "a wipe clears the mushrooms");
}

private void ghazan(WorldData data, ClientData client, bool heroic)
{
    auto p = new Party(data, client, 546, Position(231, -472, 48), heroic);
    auto boss = p.mobs(18105)[0];
    p.hit(boss, 1);
    assert(!boss.auras.find(15716));
    p.hit(boss, boss.values.get!UNIT_FIELD_HEALTH * 77 / 100);
    p.waitUntil(() => boss.auras.find(15716) !is null, 7, "Ghaz'an's database enrage");
}

private void muselek(WorldData d, ClientData c, bool heroic)
{
    auto p = new Party(d, c, 546, Position(290, -122, 30), heroic, heroic ? 70 : 64);
    auto boss = p.mobs(17826)[0], bear = p.mobs(17827)[0];
    p.keepAtFullHealth = true;
    p.hit(boss, boss.values.get!UNIT_FIELD_HEALTH * 32 / 100);
    p.waitUntil(() => bear.ai.inCombat, 3, "Claw fights with Musel'ek");
    p.waitUntil(() => p.hasObject(182145) || p.players[0].character.player.auras.find(31932) !is null,
        7, "the hunter throws his Freezing Trap");
    import dmangos.world.objects.gameobject : GameObject;
    foreach (o; p.map.objectsNear(p.players[0].character.player.position, 25))
        if (auto trap = cast(GameObject)o)
            if (trap.spawn.entry == 182145)
            {
                assert(trap.owner == boss.guid, "the hunter owns the trap");
                p.world.trapSprung(p.map, p.players[0].character, trap);
            }
    p.waitUntil(() {
        int frozen;
        foreach (s; p.players) if (s.character.player.auras.find(31932)) ++frozen;
        return frozen >= 2;
    }, 4, "the trap freezes nearby party members");
    p.waitUntil(() => p.players[0].character.player.auras.find(31615) !is null, 4, "Hunter's Mark accompanies the trap");
    p.waitUntil(() => bear.auras.find(34971) !is null, 24, "Bear Command enrages Claw");
}

private void aimedShot(WorldData d, ClientData c, bool heroic)
{
    import dmangos.world.combat.unit : Blow, dealDamage;

    auto p = new Party(d, c, 546, Position(290, -102, 30), heroic, heroic ? 70 : 64);
    p.keepAtFullHealth = true;
    auto boss = p.mobs(17826)[0];
    const tank = p.players[0].character.player.position;
    p.move(1, boss.position);
    p.hit(boss, 1000);
    dealDamage(p.map.unit(p.players[1].character.player.guid), p.map.unitOf(boss), 1, Blow.spell());
    foreach (_; 0 .. 90) p.tick();
    assert(p.log.damageEvents.get(31623, 0) == 0, "another opponent beside the hunter prevents Aimed Shot");
    p.move(1, tank);
    p.waitUntil(() => p.log.damageEvents.get(31623, 0) > 0, 35, "Aimed Shot lands once the last opponent leaves melee");
}

private void stalker(WorldData data, ClientData client, bool heroic)
{
    auto p = new Party(data, client, 546, Position(143, 23, 27), heroic);
    auto boss = p.mobs(17882)[0];
    p.keepAtFullHealth = true;
    import dmangos.world.combat.unit : Blow, dealDamage;
    p.hit(boss, 100);
    foreach (s; p.players[1 .. $])
        dealDamage(p.map.unit(s.character.player.guid), p.map.unitOf(boss), 1, Blow.spell());
    p.waitUntil(() => p.log.damageEvents.get(31717, 0) > 0, 10, "Chain Lightning");
    bool suspended()
    {
        foreach (s; p.players[1 .. $])
            if (s.character.player.auras.find(31719)) return true;
        return false;
    }
    p.waitUntil(&suspended, 30, "the Black Stalker suspends a player other than the tank");
    p.waitUntil(() => p.log.damageEvents.get(31715, 0) > 0 || p.log.damageEvents.get(31716, 0) > 0, 35, "Static Charge");
    if (heroic)
    {
        p.waitUntil(() => p.mobs(22299).length >= 3, 35, "three heroic spore striders");
        const adds = p.mobs(22299);
        assert(adds[0].spawn.x != adds[1].spawn.x || adds[0].spawn.y != adds[1].spawn.y,
            "the striders arrive at separate points on the summon circle");
    }
    else assert(p.mobs(22299).length == 0);
}

void checkUnderbog(WorldData data, ClientData client)
{
    checkBosses(data, client, &hungarfen, &ghazan, &muselek, &aimedShot, &stalker);
}
