/// Shadow Labyrinth with build 8606 spells, placements, factions, spell lists and doors.
module dmangos.world.tests.realrules_shadowlabyrinth;
version (ClientTbc):

import dmangos.scripting.api : UnitFlag;
import dmangos.world.combat.unit : Blow, dealDamage;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.objects.gameobject : GameObject, goStateActive;
import dmangos.world.objects.movement : Position;
import dmangos.world.objects.updatefields;
import dmangos.world.tests.encountertestparty : Party, checkBosses;

private void hellmaw(WorldData d, ClientData c, bool heroic)
{
    auto p = new Party(d, c, 555, Position(-157, -19, 8), heroic);
    auto boss = p.mobs(18731)[0];
    p.keepAtFullHealth = true;
    p.move(1, Position(-157, -65, 8)); // Load both ends of the ritual chamber.
    auto ritualists = p.mobs(18794);
    assert(ritualists.length == (heroic ? 24 : 18));
    p.waitUntil(() => boss.auras.find(30231) !is null, 2, "the ritual holds Hellmaw");
    foreach (npc; ritualists[1 .. $]) p.hit(npc, npc.values.health);
    p.tick();
    assert(boss.auras.find(30231));
    p.hit(ritualists[0], ritualists[0].values.health);
    p.waitUntil(() => !boss.auras.find(30231) && !(boss.values.unitFlags & UnitFlag.immuneToPlayer),
        3, "the last ritualist releases Hellmaw");
    p.move(0, boss.position);
    clearRoom(p, 18731);
    engageParty(p, 18731);
    p.waitUntil(() => p.sawCast(33547), 40, "the released boss fights with the real Fear list");
}

private GameObject door(Party p, uint entry)
{
    foreach (o; p.map.objectsNear(p.players[0].character.state.position, 800))
        if (auto g = cast(GameObject)o)
            if (g.spawn.entry == entry) return g;
    assert(false, "expected dungeon door");
}

private void clearRoom(Party p, uint boss, float radius = 70)
{
    foreach (npc; p.map.creaturesNear(p.players[0].character.state.position, radius))
        if (npc.alive && npc.spawn.entry != boss) p.hit(npc, npc.values.health);
}

private void engageParty(Party p, uint entry)
{
    auto boss = p.mobs(entry)[0];
    p.hit(boss, 100);
    foreach (s; p.players[1 .. $]) dealDamage(p.map.unit(s.character.state.guid), p.map.unitOf(boss), 1, Blow.spell());
}

private void blackheart(WorldData d, ClientData c, bool heroic)
{
    auto p = new Party(d, c, 555, Position(-343, -16, 13), heroic);
    p.keepAtFullHealth = true;
    auto boss = p.mobs(18667)[0];
    auto gate = door(p, 183296);
    assert(gate.goState != goStateActive);
    // The Cabal beyond the room come in and fill a player's 16 debuff slots on some rolls; Incite Chaos's charm then
    // has none.
    clearRoom(p, 18667, 150);
    engageParty(p, 18667);
    p.waitUntil(() {
        foreach (s; p.players) if (!s.character.state.auras.find(33684)) return false;
        return true;
    }, 40, "Incite Chaos controls the whole party");
    assert(p.sawCast(33676) && p.heard(16433), "Blackheart casts and announces Incite Chaos");
    ulong[ulong] owners;
    foreach (s; p.players)
    {
        const master = s.character.state.values.get!UNIT_FIELD_CHARMEDBY;
        assert(master && master !in owners);
        owners[master] = s.character.state.guid;
    }
    p.waitUntil(() {
        foreach (s; p.players)
        {
            const victim = s.character.melee.attacking;
            foreach (other; p.players) if (s !is other && victim == other.character.state.guid) return true;
        }
        return false;
    }, 5, "a charmed player attacks a different party member");
    p.waitUntil(() {
        foreach (s; p.players) if (s.character.state.auras.find(33684) || s.character.state.values.get!UNIT_FIELD_CHARMEDBY) return false;
        return true;
    }, 18, "players regain their factions and control");
    p.hit(boss, boss.values.health);
    p.waitUntil(() => gate.goState == goStateActive, 2, "Blackheart opens the Refectory Door");
}

private void vorpil(WorldData d, ClientData c, bool heroic)
{
    auto p = new Party(d, c, 555, Position(-254, -264, 17), heroic);
    auto boss = p.mobs(18732)[0];
    scope(failure)
    {
        import std.stdio : stderr;
        stderr.writefln("Vorpil: in combat %s, casts %s, portals %s, travelers %s",
            boss.ai.inCombat, p.log.casts, p.mobs(19224).length, p.mobs(19226).length);
    }
    p.keepAtFullHealth = true;
    p.tick();
    clearRoom(p, 18732);
    engageParty(p, 18732);
    p.waitUntil(() => p.mobs(19224).length == 5, 5, "Vorpil opens the five recorded portals");
    assert(p.heard(17868) || p.heard(17869) || p.heard(17870), "Vorpil announces the pull");
    foreach (spell; [33566u, 33614u, 33615u, 33567u, 33616u])
    {
        bool placed;
        foreach (rift; p.mobs(19224)) placed |= rift.position.distanceSq(d.spellTargets[spell].at) < 1;
        assert(placed, "portal is at its spell_target_position");
    }
    p.hit(boss, boss.values.health / 3);
    p.waitUntil(() => p.mobs(19226).length > 0, 25, "a Void Traveler emerges");
    p.waitUntil(() => boss.auras.find(heroic ? 39364 : 33783) !is null, 65, "a traveler reaches and empowers Vorpil");
    p.move(2, Position(-264, -289, 17));
    const altar = d.spellTargets[33558].at;
    p.waitUntil(() => p.players[2].character.state.position.distanceSq(altar) < 2, 55, "Draw Shadows returns the player to the altar");
    p.waitUntil(() => p.sawCast(heroic ? 39363 : 33617), 6, "Vorpil casts Rain of Fire on the altar");
    p.hit(boss, boss.values.health);
    p.waitUntil(() => !p.mobs(19224).length && !p.mobs(19226).length, 2, "Vorpil's summons leave on death");
    auto gate = door(p, 183295);
    p.move(0, gate.position);
    p.waitUntil(() => gate.goState == goStateActive, 3, "the Screaming Hall Door opens on approach");
}
private void murmur(WorldData d, ClientData c, bool heroic)
{
    auto p = new Party(d, c, 555, Position(-157, -495, 16), heroic);
    auto boss = p.mobs(18708)[0];
    p.keepAtFullHealth = true;
    clearRoom(p, 18708);
    p.tick();
    const maximum = boss.values.maxHealth;
    assert(boss.values.health == maximum * 40 / 100, "Murmur begins at 40% health");

    auto tank = p.players[0].character.state;
    tank.values.set!UNIT_FIELD_TARGET(boss.guid);
    engageParty(p, 18708);
    foreach (_; 0 .. 120) p.tick();
    assert(!p.sawCast(33657), "Resonance waits while someone is in melee");
    assert(!p.sawCast(39365), "Thundering Storm waits while all enemies are nearby");

    if (heroic)
    {
        const far = p.players[2].character.state;
        p.move(2, Position(-157, -465, 16));
        p.waitUntil(() => p.log.damageEvents.get(39365, 0) > 0, 12, "one distant enemy enables Thundering Storm");
        foreach (hit; p.log.damageTargets[39365])
            assert(hit[1] == far.guid, "Thundering Storm strikes players outside 25 yards");
        p.move(2, Position(-157, -493, 16));
    }
    else
    {
        p.move(0, Position(-157, -475, 16)); // Outside Murmur’s 13.5-yard reach plus the melee offset.
        p.waitUntil(() => p.sawCast(33657), 6, "Resonance comes when melee attackers leave");
        p.move(0, Position(-157, -495, 16));
    }

    p.waitUntil(() => p.heard(18799), 30, "Murmur warns the group as Sonic Boom begins");
    const impact = heroic ? 38795 : 33666;
    assert(!p.sawCast(impact));
    p.waitUntil(() => p.log.damageEvents.get(impact, 0) > 0, 7, "the warned Sonic Boom resolves as area damage");
    p.waitUntil(() => p.sawCast(heroic ? 38794 : 33711), 15, "Murmur applies his difficulty's Touch");
    p.waitUntil(() => p.sawCast(33686), 16, "Murmur's Touch produces a Shockwave when it expires");
}

void checkShadowLabyrinth(WorldData d, ClientData c)
{
    checkBosses(d, c, &hellmaw, &blackheart, &vorpil, &murmur);
}
