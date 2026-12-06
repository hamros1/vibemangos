/// The Steamvault on build 8606 and the imported dungeon and spell targets.
module dmangos.world.tests.realrules_steamvault;
version (ClientTbc):

import dmangos.scripting.api : UnitFlag;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.objects.gameobject : GameObject, goStateActive;
import dmangos.world.objects.movement : Position;
import dmangos.world.objects.updatefields;
import dmangos.world.tests.encountertestparty : Party, checkBosses;

private GameObject fixture(Party p, uint entry)
{
    foreach (o; p.map.objectsNear(p.players[0].character.player.position, 800))
        if (auto go = cast(GameObject)o)
            if (go.spawn.entry == entry) return go;
    assert(false, "missing a Steamvault panel or door");
}

private void thespia(WorldData d, ClientData c, bool heroic)
{
    auto p = new Party(d, c, 545, Position(88, -316, -8), heroic);
    auto boss = p.mobs(17797)[0];
    p.keepAtFullHealth = true;
    p.hit(boss, 1);
    import dmangos.world.combat.unit : Blow, dealDamage;
    foreach (s; p.players[1 .. $]) dealDamage(p.map.unit(s.character.player.guid), p.map.unitOf(boss), 1, Blow.spell());
    auto guards = p.mobs(17917);
    assert(guards.length == 2);
    p.waitUntil(() => guards[0].ai.inCombat && guards[1].ai.inCombat, 3, "both elemental guards defend Thespia");
    p.waitUntil(() => p.log.damageEvents.get(25033, 0) != 0, 40, "Lightning Cloud lands");
    import dmangos.world.objects.dynobject : DynamicObject;
    Position[] cloudCenters;
    foreach (o; p.map.objectsNear(p.players[0].character.player.position, 100))
        if (auto cloud = cast(DynamicObject)o)
            if (cloud.values.get!DYNAMICOBJECT_SPELLID == 25033) cloudCenters ~= cloud.position;
    assert(cloudCenters.length == (heroic ? 2 : 1), "one cloud on normal, two on heroic");
    if (heroic) assert(cloudCenters[0].distanceSq(cloudCenters[1]) > 0, "heroic clouds pick different players");
    if (heroic)
        p.waitUntil(() {
            size_t stunned;
            foreach (s; p.players) if (s.character.player.auras.find(31718)) ++stunned;
            return stunned >= 2;
        }, 25, "heroic Enveloping Winds stuns two players");
    p.move(1, Position(-95, -437, 5)); // party members travel to the door and the other workshop
    p.move(2, Position(-331, -117, -7));
    p.tick();
    auto door = fixture(p, 183049);
    void use(uint entry) { p.world.objectScripts.gameObjectUsed(fixture(p, entry), p.map, p.players[0].character.player.guid); }
    p.hit(boss, boss.values.get!UNIT_FIELD_HEALTH);
    import dmangos.scripting.api : EncounterState, EntityRef;
    p.waitUntil(() => p.world.instanceScript(p.map.instanceId).ask(EntityRef.init, 17797) == EncounterState.done,
        4, "Thespia's death unlocks her panel");
    p.waitUntil(() => !p.mobs(17917).length, 4, "the surviving guards leave when Thespia dies");
    use(184125);
    use(184126);
    assert(door.goState != goStateActive, "Steamrigger's panel waits for him to die");
    auto gnome = p.mobs(17796)[0];
    p.hit(gnome, gnome.values.get!UNIT_FIELD_HEALTH);
    p.waitUntil(() => p.world.instanceScript(p.map.instanceId).ask(EntityRef.init, 17796) == EncounterState.done,
        4, "Steamrigger's death unlocks his panel");
    use(184126);
    assert(door.goState == goStateActive, "both used panels open the main chamber");
}

private void steamrigger(WorldData d, ClientData c, bool heroic)
{
    auto p = new Party(d, c, 545, Position(-330, -122, -8), heroic);
    auto boss = p.mobs(17796)[0];
    p.keepAtFullHealth = true;
    size_t summonedWorkers()
    {
        size_t count;
        foreach (gnome; p.mobs(17951)) if (gnome.summon.summoner == boss.guid) ++count;
        return count;
    }
    auto hp = boss.values.get!UNIT_FIELD_HEALTH;
    p.hit(boss, hp * 26 / 100);
    p.waitUntil(() => summonedWorkers() == 4, 8, "four mechanics at 75%");
    auto damaged = boss.values.get!UNIT_FIELD_HEALTH;
    const repair = heroic ? 37936 : 31532;
    typeof(boss) repairing()
    {
        foreach (gnome; p.mobs(17951))
            if (gnome.summon.summoner == boss.guid && boss.auras.find(repair, gnome.guid)) return gnome;
        return null;
    }
    p.waitUntil(() => repairing() !is null, 30, "a summoned mechanic channels Repair");
    p.waitUntil(() => boss.values.get!UNIT_FIELD_HEALTH > damaged, 5, "the Repair channel heals the boss");
    auto healer = repairing();
    assert(healer !is null);
    p.hit(healer, 1);
    p.waitUntil(() => !boss.auras.find(repair, healer.guid), 1, "hitting a mechanic breaks its channel");
    boss.ai.evadeWithLinked(p.map);
    p.waitUntil(() => summonedWorkers() == 0, 4, "a wipe clears the summoned repair crew");
}

private void kalithresh(WorldData d, ClientData c, bool heroic)
{
    auto p = new Party(d, c, 545, Position(-95, -552, 8), heroic);
    auto boss = p.mobs(17798)[0];
    p.keepAtFullHealth = true;
    p.hit(boss, 1);
    p.waitUntil(() => p.heard(17724), 2, "Kalithresh's greeting (a watched area)");
    auto distillers = p.mobs(17954);
    typeof(boss) active()
    {
        foreach (tank; distillers)
            if (tank.alive && !(tank.values.get!UNIT_FIELD_FLAGS & UnitFlag.uninteractible)) return tank;
        return null;
    }
    p.waitUntil(() => active() !is null && boss.auras.find(37081) !is null, 40, "a distiller opens for the channel");
    auto first = active();
    p.hit(first, first.values.get!UNIT_FIELD_HEALTH);
    foreach (_; 0 .. 140) p.tick();
    assert(!boss.auras.find(36453), "destroying an active distiller prevents Warlord's Rage");
    p.waitUntil(() => active() !is null && active() !is first, 55, "Kalithresh chooses another tank");
    p.waitUntil(() => boss.auras.find(36453) !is null, 30, "the intact distiller empowers Kalithresh");
}

void checkSteamvault(WorldData data, ClientData client)
{
    checkBosses(data, client, &thespia, &steamrigger, &kalithresh);
}
