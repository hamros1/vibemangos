/// Sethekk Halls with the original build 8606 spells and database placements.
module dmangos.world.tests.realrules_sethekk;
version (ClientTbc):

import dmangos.scripting.api : ObjectFlag, UnitFlag;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.objects.gameobject : GameObject, goStateActive;
import dmangos.world.objects.movement : Position;
import dmangos.world.objects.updatefields;
import dmangos.world.tests.encountertestparty : Party, checkBosses;

private void syth(WorldData d, ClientData c, bool heroic)
{
    auto p = new Party(d, c, 556, Position(-145, 174, 2), heroic);
    auto boss = p.mobs(18472)[0];
    const hp = boss.values.get!UNIT_FIELD_HEALTH;
    p.keepAtFullHealth = true;
    p.hit(boss, hp / 4 + 1);
    void wave(uint n) {
        p.waitUntil(() {
            foreach (entry; [19203u, 19204u, 19205u, 19206u]) if (p.mobs(entry).length != n) return false;
            return true;
        }, 5, "one elemental of each school per wave");
    }
    wave(1);
    assert(p.heard(17733), "Syth announces the elemental wave");
    p.hit(boss, hp / 4 + 1);
    wave(2);
    boss.ai.evadeWithLinked(p.map);
    wave(0);
}

private GameObject fixture(Party p, uint entry)
{
    foreach (o; p.map.objectsNear(p.players[0].character.player.position, 800))
        if (auto g = cast(GameObject)o)
            if (g.spawn.entry == entry) return g;
    assert(false, "missing a Sethekk Halls fixture");
}

private void ikiss(WorldData d, ClientData c, bool heroic)
{
    auto p = new Party(d, c, 556, Position(45, 287, 25), heroic);
    p.keepAtFullHealth = true;
    auto boss = p.mobs(18473)[0];
    p.waitUntil(() => p.heard(17769), 3, "Ikiss greets players who approach");
    const hp = boss.values.get!UNIT_FIELD_HEALTH;
    const volley = heroic ? 40424 : 35059;
    p.hit(boss, 1);
    p.waitUntil(() => p.sawCast(volley), 15, "Ikiss uses Arcane Volley during ground combat");
    const beforeBlink = p.log.casts[volley];
    p.hit(boss, hp / 4);
    p.waitUntil(() => p.sawCast(38194), 7, "Ikiss blinks on crossing his first threshold");
    p.waitUntil(() => p.log.damageEvents.get(heroic ? 40425 : 38197, 0) > 0, 12, "Blink leads to Arcane Explosion");
    assert(p.heard(19738), "Ikiss announces the explosion");
    p.waitUntil(() => p.log.casts.get(volley, 0) > beforeBlink, 4, "Arcane Volley follows Arcane Explosion");
    auto door = fixture(p, 183398), coffer = fixture(p, 187372);
    assert(coffer.values.get!GAMEOBJECT_FLAGS & ObjectFlag.noInteract);
    p.hit(boss, boss.values.get!UNIT_FIELD_HEALTH);
    p.waitUntil(() => door.goState == goStateActive && !(coffer.values.get!GAMEOBJECT_FLAGS & ObjectFlag.noInteract),
        5, "Ikiss opens the exit and his coffer");
}

private void anzu(WorldData d, ClientData c, bool heroic)
{
    auto p = new Party(d, c, 556, Position(-87, 288, 26), heroic);
    p.keepAtFullHealth = true;
    auto who = p.players[0].character;
    auto spell = p.world.spellInfo(40098); // Essence-Infused Moonstone
    assert(spell && spell.effect[1] == 61 && spell.miscValue[1] == 14797);
    p.world.scriptedEvent(spell.miscValue[1], p.map, who.player.guid, 0);
    if (!heroic) { p.tick(); assert(!p.mobs(23035).length); return; }
    p.waitUntil(() => p.mobs(23035).length == 1, 25, "the ritual brings Anzu to the Raven's Claw");
    auto boss = p.mobs(23035)[0];
    p.waitUntil(() => p.heard(20797), 3, "Anzu speaks at the start of the ritual");
    p.waitUntil(() => p.mobs(23134).length == 1, 3, "the ritual brings the Hawk Spirit");
    auto hawk = p.mobs(23134)[0];
    assert(hawk.values.get!UNIT_FIELD_HEALTH == hawk.values.get!UNIT_FIELD_MAXHEALTH);
    who.spells.castTriggeredAt(2050, hawk.guid); // Lesser Heal has no periodic aura.
    p.tick();
    assert(!p.sawCast(40237));
    who.spells.castTriggeredAt(774, hawk.guid); // Rank one Rejuvenation, actual periodic heal.
    p.waitUntil(() => p.sawCast(40237), 3, "a druid HoT wakes the full-health Hawk");
    p.waitUntil(() => !(boss.values.get!UNIT_FIELD_FLAGS & UnitFlag.immuneToPlayer), 15, "Anzu materializes");
    assert(p.heard(20799), "Anzu speaks again before materializing");
    p.hit(boss, boss.values.get!UNIT_FIELD_HEALTH * 35 / 100);
    p.waitUntil(() => boss.auras.find(42354) !is null && p.mobs(23132).length > 0, 8, "Anzu is banished during the brood wave");
    assert(p.heard(20991), "Anzu announces the brood");
    foreach (bird; p.mobs(23132)) p.hit(bird, bird.values.get!UNIT_FIELD_HEALTH);
    p.waitUntil(() => !boss.auras.find(42354), 5, "killing the last brood ends the banish early");
}
private void spellBomb(WorldData d, ClientData c, bool heroic)
{
    if (!heroic) return;
    import dmangos.world.creatures.eventai : castTriggered;
    import dmangos.world.spells.casting : SpellCastResult, SpellTargets, TargetFlags;

    auto p = new Party(d, c, 556, Position(-87, 288, 26), true, 70, 5);
    auto priest = p.players[2].character;
    // Exercise two casts during the same eight-second debuff, without other enemies interrupting them.
    foreach (npc; p.map.creaturesNear(priest.player.position, 70)) npc.ai.scriptDespawn(0);
    p.tick();
    p.world.scriptedEvent(14797, p.map, priest.player.guid, 0);
    p.waitUntil(() => p.mobs(23035).length == 1, 5, "Anzu is present");
    auto boss = p.mobs(23035)[0];
    boss.ai.bind(p.map);
    assert(boss.ai.scriptCast(40303, priest.player.guid, castTriggered));
    p.waitUntil(() => priest.player.auras.find(40303) !is null, 2, "Spell Bomb lands");
    auto patient = priest.player;
    patient.values.set!UNIT_FIELD_HEALTH(500_000u);
    priest.player.values.set!UNIT_FIELD_MAXPOWER1(5000u);
    priest.player.values.set!UNIT_FIELD_POWER1(5000u);
    assert(priest.spells.castSpell(p.world.spellInfo(2050), SpellTargets(TargetFlags.unit, patient.guid), false, 0)
        == SpellCastResult.ok);
    p.waitUntil(() => p.log.damageEvents.get(40305, 0) > 0, 5, "casting with Spell Bomb burns its owner's mana and health");
    assert(priest.player.values.get!UNIT_FIELD_POWER1 < 3100);
    assert(priest.player.values.get!UNIT_FIELD_HEALTH < priest.player.values.get!UNIT_FIELD_MAXHEALTH);
    import dmangos.world.spells.procs : procRule;
    assert(procRule(p.world.spellInfo(40303), d.spells.procEvent(40303), c.procOptions).cooldown == 1000,
        "Spell Bomb can penalize the next eligible cast one second later");
    const first = p.log.damageEvents[40305];
    scope(failure)
    {
        import std.stdio : stderr;
        stderr.writefln("Spell Bomb: heals %s, Power Burn casts %s, mana %s, active auras %s",
            p.log.casts.get(2050, 0), p.log.casts.get(40305, 0), priest.player.values.get!UNIT_FIELD_POWER1,
            priest.player.auras.list.length);
    }
    p.waitUntil(() => !priest.player.auras.find(40305), 3, "the first Power Burn stun wears off");
    assert(priest.spells.castSpell(p.world.spellInfo(2050), SpellTargets(TargetFlags.unit, patient.guid), false, 0)
        == SpellCastResult.ok);
    p.waitUntil(() => p.log.damageEvents.get(40305, 0) > first, 3, "a second heal triggers the same Spell Bomb");
    assert(priest.player.values.get!UNIT_FIELD_POWER1 < 1200);
}

void checkSethekk(WorldData d, ClientData c) { checkBosses(d, c, &syth, &ikiss, &anzu, &spellBomb); }
