/// The Blood Furnace on each expansion's real spells, prisoners, doors and creature AI.
module dmangos.world.tests.realrules_bloodfurnace;

import std.typecons : Flag, No, Yes;
import dmangos.clientversion : byVersion;
static if (byVersion!(0, 1, 1)):

import dmangos.scripting.api : EncounterState, EntityRef, UnitFlag;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.objects.gameobject : GameObject, goStateActive;
import dmangos.world.objects.movement : Position;
import dmangos.protocol.updatefields;
import dmangos.world.tests.encountertestparty : Party;

private GameObject dungeonObject(Party party, uint entry)
{
    foreach (o; party.map.objectsNear(party.players[0].character.state.position, 800))
        if (auto go = cast(GameObject) o)
            if (go.spawn.entry == entry) return go;
    assert(false, "missing Blood Furnace object");
}

private void useLever(Party party, GameObject lever)
{
    import dmangos.bytes : ByteWriter;
    import dmangos.protocol.opcodes : Opcode;

    party.move(0, lever.position);
    ByteWriter request;
    request.put(lever.guid);
    party.players[0].fromHome(Opcode.CMSG_GAMEOBJ_USE, request.data);
    party.tick();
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
            if (p.character.state.auras.find(30923)) return true;
        return false;
    }, 40, "The Maker dominates a player");
    party.hit(boss, boss.values.health);
    party.tick();
    assert(dungeonObject(party, 181812).goState == goStateActive, "The Maker opens the way forward");
}

private void broggok(WorldData data, ClientData client, bool heroic)
{
    import std.format : format;
    import dmangos.world.creatures.creature : Creature;

    auto party = new Party(data, client, 542, Position(455, 85, 10), heroic);
    party.keepAtFullHealth = party.lastingHealth = true;
    auto lever = dungeonObject(party, 181982);
    enum doors = [181817u, 181818u, 181820u, 181821u];
    useLever(party, lever);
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
                    party.hit(c, c.values.health);
                    ++removed;
                }
        assert(removed >= 3);
        party.tick();
    }
    assert(dungeonObject(party, 181819).goState == goStateActive, "all four cells release Broggok");
    auto boss = party.mobs(17380)[0];
    party.hit(boss, 1);
    Creature activeCloud;
    party.waitUntil(() {
        foreach (cloud; party.mobs(17662))
            if (cloud.auras.find(heroic ? 38462 : 30914))
            {
                activeCloud = cloud;
                return true;
            }
        return false;
    }, 40, "Broggok's summoned cloud casts its poison");
    foreach (i; 0 .. party.players.length)
        party.move(i, activeCloud.position);
    const poison = heroic ? 38_463 : 30_915;
    foreach (_; 0 .. 60)
    {
        if (party.log.damageEvents.get(poison, 0))
            break;
        party.tick();
    }
    const aura = activeCloud.auras.find(heroic ? 38_462 : 30_914);
    const first = party.players[0].character.state;
    assert(party.log.damageEvents.get(poison, 0), format!("standing in poison takes damage: %s casts, cloud at %s " ~
        "alive %s with %s ms left on the aura, player at %s alive %s, Broggok in combat %s")(
        party.log.casts.get(poison, 0), activeCloud.position, activeCloud.alive, aura ? aura.duration : 0,
        first.position, first.alive, boss.ai.inCombat));
}

private void kelidan(WorldData data, ClientData client, bool heroic)
{
    auto party = new Party(data, client, 542, Position(326, -86, -25), heroic);
    auto boss = party.mobs(17377)[0];
    auto channels = party.mobs(17653);
    assert(channels.length == 5);
    assert(boss.ai.behaviourName == "boss_kelidan_the_breaker");
    static if (byVersion!(0, 0, 1))
    {
        const dungeon = heroic ? 187 : 137;
        const slot = client.lfgDungeons.lookup(dungeon).slot;
        auto group = party.world.groups.of(party.players[0].character.state.guid);
        group.formedForDungeon(slot, null, null);
    }
    foreach (c; channels)
    {
        assert(boss.values.unitFlags & UnitFlag.uninteractible, "Keli'dan waits for the last channeler");
        party.hit(c, c.values.health);
    }
    party.tick();
    assert(!(boss.values.unitFlags & UnitFlag.uninteractible), "Keli'dan breaks free");
    party.waitUntil(() => boss.auras.find(30940) !is null, 35, "Keli'dan warns of Burning Nova");
    party.waitUntil(() => party.log.damageEvents.get(heroic ? 37371 : 33775, 0) > 0, 10, "Fire Nova follows its warning");
    static if (byVersion!(0, 0, 1))
        assert(!party.world.dungeons.encountersDone(party.map.instanceId) && !(group.dungeonFlags & 2),
            "channelers and Fire Nova do not complete the encounter");
    party.hit(boss, boss.values.health);
    party.tick();
    assert(dungeonObject(party, 181823).goState == goStateActive);
    static if (byVersion!(0, 0, 1))
    {
        assert(party.world.dungeons.encountersDone(party.map.instanceId) & 4);
        party.waitUntil(() => (group.dungeonFlags & 2) != 0, 3, "Keli'dan completes the Dungeon Finder run");
    }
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
    party.hit(trash, trash.values.health);
    party.tick();
    useLever(party, lever);
    party.hit(wave[0], wave[0].values.health);
    party.tick();
    wave[1].ai.evadeWithLinked();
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

version (ClientWotlk) version (unittest) unittest
{
    import dmangos.world.tests.realspelltests : RealWorld, haveRealData;

    if (haveRealData())
    {
        auto lab = RealWorld.make();
        checkBloodFurnace(lab.context.worldData, lab.context.editClientData);
    }
}
