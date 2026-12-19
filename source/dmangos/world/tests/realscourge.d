/// Test the event with the installed world database and the client's actual gossip/menu packets.
module dmangos.world.tests.realscourge;

import std.typecons : Flag, No, Yes;

version(unittest):
import core.time : msecs;
import std.format : format;
import dmangos.world.tests.realspelltests : RealWorld, haveRealData;
import dmangos.world.events.scourge;
import dmangos.world.tests.testclient;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.combat.unit : Blow, dealDamage;
import dmangos.protocol.updatefields : UNIT_FIELD_HEALTH, UNIT_FIELD_MAXHEALTH;
import dmangos.rules : rules;

unittest
{
    if (!haveRealData()) return;
    auto w = RealWorld.make(20261122, true);
    auto who = w.character(23, "Defender", 1, 60, []);
    auto me = who.session.character;
    me.gmSession.godModeCheat = true;
    w.context.services.call!(InvasionHost.control)(InvasionControl(true));
    assert(w.context.calendar.gameEvents.isActive(93));
    const layout = w.context.invasionHere.invasionLayout;
    assert(layout.ships.length == 14 && layout.camps.length == 42);
    ubyte[3][6] counts;
    foreach (ref site; layout.camps) ++counts[site.zone][site.ship];
    foreach (i, zone; invasionZones)
        foreach (j; 0 .. zone.ships) assert(counts[i][j] == 3);
    auto map = me.currentMap;
    void step(uint ms)
    {
        for (uint elapsed; elapsed < ms; elapsed += 200)
        {
            w.now += 200.msecs;
            w.context.update(w.now);
            who.read();
        }
    }
    void move(Position p)
    {
        me.travel.teleportTo(0, p, null, 0, Yes.checked);
        who.write(Opcode.MSG_MOVE_TELEPORT_ACK, ClientTeleportAck(me.state.guid, 0, 0));
    }
    Creature near(Position p, uint entry, float range = 8)
    {
        foreach (c; map.creaturesNear(p, range))
            if (c.template_.entry == entry && c.alive) return c;
        return null;
    }
    void kill(Creature c)
    {
        dealDamage(me.unit, map.unitOf(c), c.values.health + 1, Blow.spell());
    }
    ubyte[] castResult;
    bool offered;
    void gossip(Creature npc)
    {
        who.write(Opcode.CMSG_GOSSIP_HELLO, ClientNpcGuid(npc.guid));
        auto menu = bodyOf(who.read(), Opcode.SMSG_GOSSIP_MESSAGE);
        offered = menu.length >= 16 && menu[12] != 0;
        if (!offered) return;
        who.write(Opcode.CMSG_GOSSIP_SELECT_OPTION, ClientGossipSelectOption(npc.guid, 0));
        castResult = bodyOf(who.read(), Opcode.SMSG_CAST_RESULT).dup;
    }
    foreach (site; layout.camps)
    {
        if (site.zone != 3) continue;
        move(site.position);
        step(1200);
        auto shard = near(site.position,16136);
        assert(shard !is null, format!"camp %s has no intact shard"(site.spawn));
        const initial = shard.values.health;
        uint slain;
        // The shard loses health through the undead's own EventAI death cast.
        for (uint t; !near(site.position,16172) && t < 2600000; t += 1000)
        {
            step(1000);
            foreach (c; map.creaturesNear(site.position, 60))
                if (c.alive && (c.template_.entry == 16141 || c.template_.entry == 16298 ||
                    c.template_.entry == 16299 || c.template_.entry == 14697 ||
                    c.template_.entry == 16379 || c.template_.entry == 16380))
                {
                    kill(c);
                    ++slain;
                    if (!shard.alive) break;
                }
        }
        auto broken = near(site.position,16172);
        assert(slain && broken !is null, format!"camp %s killed %s undead; shard %s/%s"(site.spawn,slain,shard.values.health,initial));
        step(1000);
        uint bosses;
        foreach (_; 0 .. 4)
        {
            auto cultist = near(site.position,16230);
            assert(cultist !is null);
            move(cultist.position);
            assert(me.gmActions.giveItem(22484,7,Yes.received,No.created));
            gossip(cultist);
            assert(me.state.inventory.count(22484) == 7 && cultist.alive);
            assert(me.gmActions.giveItem(22484,1,Yes.received,No.created));
            gossip(cultist);
            step(400);
            auto boss = near(site.position,16143, 25);
            assert(!me.state.inventory.count(22484) && boss !is null && !cultist.alive,
                format!"site %s boss %s, runes %s, summoned %s, engineer alive %s, option %s, cast result %s, player alive %s, fighting %s"(site.spawn,bosses,me.state.inventory.count(22484),boss !is null,cultist.alive,offered,castResult,me.state.alive,me.state.inCombat));
            gossip(cultist);
            kill(boss);
            ++bosses;
            step(400);
            assert(bosses == 4 || broken.alive);
        }
        assert(!broken.alive && w.context.invasionHere.invasion.cleared(site.stamp(w.context.invasionHere.invasion)));
    }
    assert(!w.context.invasionHere.invasion.remaining(3) && w.context.invasionHere.invasion.victories == 1);
    assert(w.context.invasionHere.invasion.remaining(4) == 2 && w.context.calendar.gameEvents.isActive(94));
    InvasionHost restored;
    restored.restore(w.db.worldState(invasionSaveId));
    assert(restored.state == w.context.invasionHere.invasion && !restored.unreadableSave);
}

static if (rules.elementalInvasionStages)
unittest
{
    if (!haveRealData())
        return;
    verifyElementalInvasion(11, 179667, 14455, 14454, 100174);
    verifyElementalInvasion(13, 179666, 14460, 14461, 100170);
    verifyElementalInvasion(38, 179665, 14458, 14457, 100178);
    verifyElementalInvasion(39, 179664, 14462, 14464, 100182);
}

private void verifyElementalInvasion(short event, uint riftEntry, uint invader, uint lord, uint spawnId)
{
    import core.time : Duration, seconds;
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.grid : cellKeyAt;
    import dmangos.protocol.guid : HighGuid, makeGuid;
    import dmangos.world.core.config : WorldConfig;
    import dmangos.world.core.context : WorldContext;
    import dmangos.world.events.elemental : closedStage, elementalSaveId, lordStage;
    import dmangos.world.objects.gameobject : GameObjectSpawn;
    import dmangos.world.tests.testdata : raceHuman;

    auto w = RealWorld.make();
    auto data = w.context.worldData;
    auto client = w.context.editClientData;
    const lordSpawn = *w.context.creatureSpawnOf(spawnId);
    GameObjectSpawn riftSpawn;
    foreach (ref row; data.gameObjectSpawns)
        if (row.entry == riftEntry && data.gameObjectGameEvents.get(row.guid, 0) == event)
        {
            riftSpawn = row;
            break;
        }
    assert(riftSpawn.guid);
    const riftGuid = makeGuid(HighGuid.gameObject, riftEntry, riftSpawn.guid);
    const lordGuid = makeGuid(HighGuid.unit, lord, spawnId);
    const riftAt = Position(riftSpawn.x, riftSpawn.y, riftSpawn.z);
    const lordAt = Position(lordSpawn.x, lordSpawn.y, lordSpawn.z);
    const riftCell = cellKeyAt(riftSpawn.x, riftSpawn.y), lordCell = cellKeyAt(lordSpawn.x, lordSpawn.y);
    const schedule = w.context.calendar.gameEvents.events[cast(ushort) event];
    long opened = 1_800_000_000;
    const searchEnd = opened + 60L * schedule.occurence;
    while (opened < searchEnd && !w.context.calendar.gameEvents.windowAt(event, opened).active)
        opened += 3600;
    assert(opened < searchEnd, "the native event should recur within one period");
    opened = w.context.calendar.gameEvents.windowAt(event, opened).start + 60;

    void startAt(long time)
    {
        auto clock = &w.now;
        w.context.startClock = w.now;
        w.context.startUnixTime = time;
        w.context.clock = () => *clock;
        w.context.calendar.updateGameEvents(w.now, Yes.ignoreThrottle);
        w.context.services.tick(Duration.zero);
    }
    ubyte stage() { return w.context.calendar.elemental.stage(event); }
    startAt(opened);
    auto map = w.context.map(1);
    map.loadCell(riftCell);
    map.loadCell(lordCell);
    assert(stage() == 1 && map.gameObjectAt(riftGuid) !is null && map.creatureAt(lordGuid) is null);
    auto fighter = loggedIn(w.context, w.db, 23, "Defender", riftAt, AccountLevel.player, raceHuman, 1, 60);
    auto me = fighter.session.character;
    me.gmSession.godModeCheat = true;
    Creature[] wave()
    {
        Creature[] living;
        foreach (c; map.creaturesNear(riftAt, 65))
            if (c.alive && c.spawn.entry == invader && c.summon.summoner == riftGuid)
                living ~= c;
        return living;
    }
    w.context.objectScripts.gameObjectScriptsTick(500);
    assert(wave().length == 3);
    uint killed;
    while (killed < 50)
    {
        auto living = wave();
        assert(living.length, "the rift should reinforce its own wave");
        foreach (c; living)
        {
            dealDamage(me.unit, map.unitOf(c), c.values.health + 1, Blow.spell());
            assert(!c.alive);
            if (++killed == 50)
                break;
        }
        w.now += 1.seconds;
        w.context.update(w.now);
        fighter.read();
        assert(stage() == (killed == 50 ? 2 : 1));
        w.context.objectScripts.gameObjectScriptsTick(70_000);
    }
    assert(wave().length == 4 && map.creatureAt(lordGuid) is null);

    w.context.startUnixTime += 3 * 3600;
    w.context.services.tick(Duration.zero);
    auto boss = map.creatureAt(lordGuid);
    assert(stage() == lordStage && boss !is null && boss.alive);
    foreach (guid; spawnId + 1 .. spawnId + 4)
        assert(w.context.calendar.creatureInEvents(guid));
    w.context.objectScripts.gameObjectScriptsTick(70_000);
    assert(map.gameObjectAt(riftGuid) !is null && wave().length == 6);

    me.travel.teleportTo(1, lordAt, null, 0, Yes.checked);
    fighter.write(Opcode.MSG_MOVE_TELEPORT_ACK, ClientTeleportAck(me.state.guid, 0, 0));
    const beforeDeath = w.db.worldState(elementalSaveId);
    dealDamage(me.unit, map.unitOf(boss), boss.values.health + 1, Blow.spell());
    assert(!boss.alive && boss.loot !is null && boss.loot.owners.get(me.state.guid, false));
    assert(w.db.loadOutdoorCorpses().length == 1 && w.db.worldState(elementalSaveId) == beforeDeath);
    const lootId = boss.loot.items.length ? boss.loot.items[0].itemId : 0;
    const gold = boss.loot.gold;
    const deathTime = w.context.unixTime;
    w.now += 1.seconds;
    w.context.update(w.now);
    assert(stage() == closedStage && map.gameObjectAt(riftGuid) is null);
    assert(wave().length && map.creatureAt(lordGuid) is boss);

    // Keep the writes that existed just after the kill, before the invasion service got its death report.
    w.db.saveWorldState(elementalSaveId, beforeDeath);
    w.context = new WorldContext(WorldConfig.init, w.db, data, client);
    startAt(deathTime + 2);
    map = w.context.map(1);
    map.loadCell(riftCell);
    map.loadCell(lordCell);
    const restored = map.creatureAt(lordGuid);
    assert(stage() == closedStage && map.gameObjectAt(riftGuid) is null);
    assert(restored !is null && !restored.alive && restored.loot !is null);
    assert(restored.loot.owners.get(me.state.guid, false) && restored.loot.gold == gold);
    assert(!lootId || restored.loot.items[0].itemId == lootId);

    startAt(opened + 3600L + schedule.occurence * 60L);
    assert(stage() == 1 && map.gameObjectAt(riftGuid) !is null && !w.context.calendar.creatureInEvents(spawnId));
}
