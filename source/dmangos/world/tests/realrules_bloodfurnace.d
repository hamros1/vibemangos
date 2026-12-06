/// The Blood Furnace on the 2.4.3 spells, prisoners, doors and creature AI.
module dmangos.world.tests.realrules_bloodfurnace;
version (ClientTbc):

import dmangos.scripting.api : EncounterState, EntityRef;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.objects.gameobject : GameObject, goStateActive;
import dmangos.world.objects.movement : Position;
import dmangos.world.objects.updatefields;
import dmangos.world.tests.encountertestparty : Party;

private GameObject dungeonObject(Party party, uint entry)
{
    foreach (o; party.map.objectsNear(party.players[0].character.player.position, 800))
        if (auto go = cast(GameObject) o)
            if (go.spawn.entry == entry) return go;
    assert(false, "missing Blood Furnace object");
}

private void maker(WorldData data, ClientData client, bool heroic)
{
    auto party = new Party(data, client, 542, Position(329, 131, 10), heroic);
    auto boss = party.mobs(17381)[0];
    party.hit(boss, 1);
    auto copy = party.world.instanceScript(party.map.instanceId);
    assert(copy !is null && copy.ask(EntityRef.init, 17381) == EncounterState.inProgress, "The Maker locks his room");
    party.waitUntil(() {
        foreach (p; party.players)
            if (p.character.player.auras.find(30923)) return true;
        return false;
    }, 40, "The Maker dominates a player");
    party.hit(boss, boss.values.get!UNIT_FIELD_HEALTH);
    party.tick();
    assert(dungeonObject(party, 181812).goState == goStateActive, "The Maker opens the way forward");
}

private void broggok(WorldData data, ClientData client, bool heroic)
{
    auto party = new Party(data, client, 542, Position(455, 85, 10), heroic);
    auto lever = dungeonObject(party, 181982);
    enum doors = [181817u, 181818u, 181820u, 181821u];
    party.world.objectScripts.gameObjectUsed(lever, party.map, party.players[0].character.player.guid);
    foreach (wave, entry; doors)
    {
        auto door = dungeonObject(party, entry);
        assert(door.goState == goStateActive, "the current cell opens");
        if (wave + 1 < doors.length)
            assert(dungeonObject(party, doors[wave+1]).goState != goStateActive, "the next wave waits");
        int removed;
        foreach (kind; [17398u, 17429u])
            foreach (c; party.mobs(kind))
                if (c.position.distanceSq(door.position) < 121)
                {
                    party.hit(c, c.values.get!UNIT_FIELD_HEALTH);
                    ++removed;
                }
        assert(removed >= 3);
        party.tick();
    }
    assert(dungeonObject(party, 181819).goState == goStateActive, "all four cells release Broggok");
    auto boss = party.mobs(17380)[0];
    party.hit(boss, 1);
    party.waitUntil(() {
        foreach (cloud; party.mobs(17662))
            if (cloud.auras.find(heroic ? 38462 : 30914)) return true;
        return false;
    }, 40, "Broggok's summoned cloud casts its poison");
    import dmangos.world.session.packets : ClientTeleportAck;
    import dmangos.world.session.opcodes : Opcode;
    auto session = party.players[0];
    const at = party.mobs(17662)[0].position;
    assert(session.character.travel.teleportTo(542, at, null, party.map.instanceId, true));
    import dmangos.bytes : ByteWriter;
    import dmangos.serialization : serialize;
    ByteWriter ack;
    serialize(ack, ClientTeleportAck(session.character.player.guid, 0, 0));
    session.fromHome(Opcode.MSG_MOVE_TELEPORT_ACK, ack.data);
    party.waitUntil(() => party.log.damageEvents.get(heroic ? 38463 : 30915, 0) > 0, 6, "standing in poison takes damage");
}

private void kelidan(WorldData data, ClientData client, bool heroic)
{
    auto party = new Party(data, client, 542, Position(326, -86, -25), heroic);
    auto boss = party.mobs(17377)[0];
    auto channels = party.mobs(17653);
    assert(channels.length == 5);
    foreach (c; channels)
    {
        assert(boss.values.get!UNIT_FIELD_FLAGS & 0x02000000, "Keli'dan waits for the last channeler");
        party.hit(c, c.values.get!UNIT_FIELD_HEALTH);
    }
    party.tick();
    assert(!(boss.values.get!UNIT_FIELD_FLAGS & 0x02000000), "Keli'dan breaks free");
    party.waitUntil(() => boss.auras.find(30940) !is null, 35, "Keli'dan warns of Burning Nova");
    party.waitUntil(() => party.log.damageEvents.get(heroic ? 37371 : 33775, 0) > 0, 10, "Fire Nova follows its warning");
    party.hit(boss, boss.values.get!UNIT_FIELD_HEALTH);
    party.tick();
    assert(dungeonObject(party, 181823).goState == goStateActive);
}

private void prisonWipe(WorldData data, ClientData client)
{
    import dmangos.world.creatures.creature : Creature;
    auto party = new Party(data, client, 542, Position(455, 85, 10));
    auto lever = dungeonObject(party, 181982);
    auto cell = dungeonObject(party, 181817);
    Creature[] wave;
    Creature trash;
    foreach (c; party.mobs(17398))
        if (c.position.distanceSq(cell.position) < 121) wave ~= c;
        else if (c.position.distanceSq(Position(470, 58, 10)) < 36) trash = c;
    assert(wave.length >= 2 && trash !is null);
    party.hit(trash, trash.values.get!UNIT_FIELD_HEALTH);
    party.tick();
    party.world.objectScripts.gameObjectUsed(lever, party.map, party.players[0].character.player.guid);
    party.hit(wave[0], wave[0].values.get!UNIT_FIELD_HEALTH);
    party.tick();
    wave[1].ai.evadeWithLinked(party.map);
    party.tick();
    assert(cell.goState != goStateActive, "a wipe closes the cell");
    assert(party.world.askDungeon(party.map.instanceId, EntityRef.init, 17380) == EncounterState.failed);
    assert(party.map.unit(wave[0].guid).alive, "the killed prisoner respawns");
    assert(!party.map.unit(trash.guid).alive, "another Nascent Fel Orc outside the cells stays dead");
}

void checkBloodFurnace(WorldData data, ClientData client)
{
    import dmangos.world.tests.encountertestparty : checkBosses;
    checkBosses(data, client, &maker, &broggok, &kelidan);
    prisonWipe(data, client);
}
