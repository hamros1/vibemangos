/**
 * The scripts in the world (docs/SCRIPTING.md): Mr. Smite's fight driven by the real creature AI,
 * his script's state carried to another node with him, and the Deadmines' dungeon script opening a
 * door when its guardian falls, saved in `instance.data` and read back after a restart.
 */
module dmangos.world.tests.scripttests;

import std.typecons : Flag, No, Yes;

import dmangos.world.spells.ids;
import dmangos.cluster.protocol : ScriptQuestCredit;

version (unittest):

import core.time : MonoTime, msecs, seconds;
import std.algorithm.searching : canFind;

import dmangos.auth.accounts : AccountLevel;
import dmangos.clientversion : isTbc;
import dmangos.bytes : ByteReader, ByteWriter, floatBits;
import dmangos.world.creatures.creature : Creature, CreatureSpawn;
import dmangos.world.objects.gameobject : GameObject, GameObjectSpawn, GameObjectTemplate;
import dmangos.grid : cellKeyAt;
import dmangos.world.objects.movement : Position;
import dmangos.protocol.opcodes : Opcode;
import dmangos.world.tests.testclient;
import dmangos.world.tests.testdata;
import dmangos.protocol.updatefields;
import dmangos.scripting.api : ActionResult;
import dmangos.world.character.player : PlayerState;

/// Mr. Smite's phases, by the real AI; his state goes with him to another node; it goes when he does.
unittest
{
    import dmangos.content.deadmines : MrSmite, mrSmite;
    import dmangos.world.tests.realscriptkit : showsItem;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    // The test world's innkeeper plays Mr. Smite; his two weapons are items the test world has.
    auto smiteTemplate = cast() context.worldData.creatureTemplates[creatureInnkeeper];
    smiteTemplate.entry = mrSmite;
    context.worldData.creatureTemplates[mrSmite] = smiteTemplate;
    context.worldData.creatureScriptNames[mrSmite] = "boss_mr_smite";
    context.worldData.items[MrSmite.axe] = context.worldData.items[itemSword];
    context.worldData.items[MrSmite.hammer] = context.worldData.items[itemStaff];
    const before = context.scripts.liveScripts;

    const at = Position(-8949.95f, -132.49f, 83.53f);
    auto hero = loggedIn(context, db, 7, "Varian", at, AccountLevel.player, raceHuman, mapEasternKingdoms, 30);
    hero.read();
    CreatureSpawn spawn = {guid: 79990, entry: mrSmite, map: mapEasternKingdoms, x: at.x + 2, y: at.y, z: at.z};
    auto map = context.map(mapEasternKingdoms);
    auto smite = context.creatureFactory.make(&spawn);
    map.addObject(smite);
    assert(smite.ai.scripted && smite.ai.behaviourName == "boss_mr_smite");
    assert(context.scripts.liveScripts == before + 1);

    const max = smite.values.maxHealth;
    void hit(uint percent)
    {
        const damage = max * percent / 100;
        smite.ai.attackedBy(hero.session.character.unit);
        smite.ai.damageTaken(hero.session.character.unit, damage);
        smite.values.setHealth(smite.values.health - damage);
    }

    hit(30); // 100% -> 70%: still phase one
    assert(smite.ai.inCombat && smite.values.getByte!UNIT_FIELD_BYTES_1(0) == 0);
    hit(10); // -> 60%: past two thirds: he stomps, and goes to his chest (none here: he kneels where he is) to rearm
    assert(smite.values.getByte!UNIT_FIELD_BYTES_1(0) == 0, "not before his stomp is done");
    smite.ai.update(2600);
    assert(smite.values.getByte!UNIT_FIELD_BYTES_1(0) == 8, "kneeling");
    smite.ai.update(1000);
    assert(smite.values.getByte!UNIT_FIELD_BYTES_1(0) == 8, "not yet");
    smite.ai.update(2100);
    const axe = context.virtualItem(MrSmite.axe);
    assert(smite.values.getByte!UNIT_FIELD_BYTES_1(0) == 0, "up again");
    assert(smite.showsItem(0, axe) && smite.showsItem(1, axe));

    // He moves to another node: made anew from his spawn there, his state (phase two) read into it. What a script
    // holds him to (rooted for the fight, kept from dying) goes along.
    smite.ai.scriptImmobilized(true, true);
    smite.ai.scriptDeathPrevention(true);
    ByteWriter w;
    smite.saveState(w, 0);
    smite.ai.scriptImmobilized(false, false);
    smite.ai.scriptDeathPrevention(false);
    auto elsewhere = newCreationContext(db);
    elsewhere.worldData.creatureTemplates[mrSmite] = smiteTemplate;
    elsewhere.worldData.creatureScriptNames[mrSmite] = "boss_mr_smite";
    elsewhere.worldData.items[MrSmite.hammer] = elsewhere.worldData.items[itemStaff];
    auto moved = elsewhere.creatureFactory.make(&spawn);
    auto r = ByteReader(w.data);
    moved.loadState(r, 0);
    assert(moved.scriptRooted && moved.ai.deathPrevention, "still held in place and kept from dying");
    moved.ai.scriptImmobilized(false, false);
    moved.ai.scriptDeathPrevention(false);
    auto there = elsewhere.map(mapEasternKingdoms);
    there.addObject(moved);
    // Past one third there: his last change, the hammer (from phase two, so not the axes again).
    const movedMax = moved.values.maxHealth;
    moved.values.setHealth(movedMax * 40 / 100);
    moved.ai.update(1100); // back in the fight with his axes
    moved.ai.damageTaken(hero.session.character.unit, movedMax * 10 / 100);
    moved.values.setHealth(movedMax * 30 / 100);
    moved.ai.update(2600);
    assert(moved.values.getByte!UNIT_FIELD_BYTES_1(0) == 8, "the phase came along: the next change");
    moved.ai.update(3100);
    assert(moved.showsItem(0, elsewhere.virtualItem(MrSmite.hammer)));
    assert(moved.showsItem(1), "one two-handed hammer");

    // Gone from the map: his script's state is freed.
    map.removeObject(smite.guid);
    assert(context.scripts.liveScripts == before);
}

/// The Deadmines: the Factory Door opens when Rhahk'Zor falls, stays open, and is open after a restart.
unittest
{
    import dmangos.content.deadmines : factoryDoor, rhahkZor;
    import dmangos.world.core.context : WorldContext;
    import dmangos.world.instances.scripthost : instanceDataPrefix;
    import dmangos.world.session.packets : ClientGuid;

    auto db = newDatabase();
    const doorAt = Position(-16, -383, 61), guardAt = Position(-20, -383, 61);
    void prepare(WorldContext context)
    {
        auto door = GameObjectTemplate.init;
        door.entry = factoryDoor;
        door.type = 0; // a door
        door.displayId = 411;
        door.name = "Factory Door";
        context.worldData.gameObjectTemplates[factoryDoor] = door;
        context.worldData.gameObjectSpawns ~= GameObjectSpawn(90001, factoryDoor, mapDeadmines, doorAt.x, doorAt.y, doorAt.z);
        context.worldData.gameObjectCells[mapDeadmines][cellKeyAt(doorAt.x, doorAt.y)] ~= context.worldData.gameObjectSpawns.length - 1;
        auto guard = cast() context.worldData.creatureTemplates[creatureInnkeeper];
        guard.entry = rhahkZor;
        context.worldData.creatureTemplates[rhahkZor] = guard;
        context.worldData.creatureSpawns ~= CreatureSpawn(90002, rhahkZor, mapDeadmines, guardAt.x, guardAt.y, guardAt.z);
        context.worldData.creatureCells[mapDeadmines][cellKeyAt(guardAt.x, guardAt.y)] ~= context.worldData.creatureSpawns.length - 1;
        context.worldData.instanceScriptNames[mapDeadmines] = "instance_deadmines";
    }

    auto context = newCreationContext(db);
    prepare(context);
    const outside = Position(deadminesEntrance[0], deadminesEntrance[1], deadminesEntrance[2]);
    auto hero = loggedIn(context, db, 7, "Varian", outside, AccountLevel.administrator, raceHuman, mapEasternKingdoms, 60);
    hero.read();
    hero.say(".worldport 36 -16 -380 61");
    hero.write(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
    const copy = hero.session.character.instanceId;
    auto script = context.instanceScript(copy);
    assert(script !is null && script.name == "instance_deadmines");
    auto map = context.dungeons.instanceMap(copy);
    auto door = cast(GameObject) map.findObject(makeDoorGuid(factoryDoor, 90001));
    assert(door !is null && door.goState == 1, "closed while Rhahk'Zor lives");

    auto guard = cast(Creature) map.findObject(makeCreatureGuid(rhahkZor, 90002));
    assert(guard !is null);
    guard.die(map, context.unixTime);
    context.deadCreatures.creatureDied(guard);
    assert(door.goState == 0, "open");
    const saved = db.loadInstances().instances;
    assert(saved.length == 1 && saved[0].data.length > instanceDataPrefix.length
        && saved[0].data[0 .. instanceDataPrefix.length] == instanceDataPrefix, "saved in instance.data");

    // A restart: the copy, its dead and its script's state come back; the door loads open.
    hero.write(Opcode.CMSG_LOGOUT_REQUEST, null);
    auto again = newCreationContext(db);
    prepare(again);
    db.moveOfflineCharacter(7, mapDeadmines, -16, -380, 61, 1581);
    auto back = loggedIn(again, db, 7, "Varian", Position(-16, -380, 61), AccountLevel.administrator, raceHuman,
        mapDeadmines, 60);
    assert(back.session.character.instanceId == copy);
    auto reloaded = cast(GameObject) again.dungeons.instanceMap(copy).findObject(makeDoorGuid(factoryDoor, 90001));
    assert(reloaded !is null && reloaded.goState == 0, "open when it loads");
    assert(again.dungeons.instanceMap(copy).findObject(makeCreatureGuid(rhahkZor, 90002)) is null, "he stays dead");

    // The copy is shut down: its script goes from memory (its state stays saved).
    const live = again.scripts.liveScripts;
    back.say(format(".instance shutdown %s", copy));
    assert(again.instanceScript(copy) is null && again.scripts.liveScripts < live);
}

private ulong makeDoorGuid(uint entry, uint spawn)
{
    import dmangos.world.objects : HighGuid, makeGuid;

    return makeGuid(HighGuid.gameObject, entry, spawn);
}

private ulong makeCreatureGuid(uint entry, uint spawn)
{
    import dmangos.world.objects : HighGuid, makeGuid;

    return makeGuid(HighGuid.unit, entry, spawn);
}

private string format(Args...)(string spec, Args args)
{
    static import std.format;

    return std.format.format(spec, args);
}

/**
 * A player killed in a dungeon who logs out is taken off the copy it was in, though its saved place
 * is its graveyard on another map (the map's tick once found it there with no character, and crashed).
 */
unittest
{
    import dmangos.world.session.packets : ClientGuid;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    const outside = Position(deadminesEntrance[0], deadminesEntrance[1], deadminesEntrance[2]);
    auto hero = loggedIn(context, db, 7, "Varian", outside, AccountLevel.administrator, raceHuman, mapEasternKingdoms, 60);
    hero.say(".worldport 36 -16 -380 61");
    hero.write(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
    const copy = hero.session.character.instanceId;
    auto inside = context.dungeons.instanceMap(copy);
    const guid = hero.session.state.guid;
    assert(inside.find(guid) !is null);
    hero.write(Opcode.CMSG_SET_SELECTION, ClientGuid(guid));
    hero.say(".kill");
    {
        import dmangos.world.character.player : DeathState;

        assert(hero.session.state.deathState != DeathState.alive, "dead");
    }
    hero.write(Opcode.CMSG_LOGOUT_REQUEST, null);
    assert(inside.find(guid) is null && inside.population == 0, "off the copy");
    context.update(MonoTime.currTime); // and its tick goes on
}

/// The Defias Cannon fired: the Iron Clad Door opens half a second on, and Mr. Smite raises the alarm.
unittest
{
    import dmangos.content.deadmines : ironCladDoor, mrSmite;
    import dmangos.world.creatures.npcdata : BroadcastText;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    enum uint cannonEntry = 16398;
    const cannonAt = Position(-16, -385, 61), doorAt = Position(-10, -390, 61), smiteAt = Position(-20, -390, 61);
    static struct Placed { uint entry, type; Position at; uint guid; }
    foreach (p; [Placed(cannonEntry, 10, cannonAt, 90010), Placed(ironCladDoor, 0, doorAt, 90011)])
    {
        const entry = p.entry, type = p.type, at = p.at, guid = p.guid;
        auto t = GameObjectTemplate.init;
        t.entry = entry;
        t.type = type;
        t.displayId = 411;
        t.name = entry == cannonEntry ? "Defias Cannon" : "Iron Clad Door";
        context.worldData.gameObjectTemplates[entry] = t;
        context.worldData.gameObjectSpawns ~= GameObjectSpawn(guid, entry, mapDeadmines, at.x, at.y, at.z);
        context.worldData.gameObjectCells[mapDeadmines][cellKeyAt(at.x, at.y)] ~= context.worldData.gameObjectSpawns.length - 1;
    }
    context.worldData.gameObjectScriptNames[cannonEntry] = "go_defias_cannon";
    auto smite = cast() context.worldData.creatureTemplates[creatureInnkeeper];
    smite.entry = mrSmite;
    context.worldData.creatureTemplates[mrSmite] = smite;
    context.worldData.creatureScriptNames[mrSmite] = "boss_mr_smite";
    context.worldData.creatureSpawns ~= CreatureSpawn(90012, mrSmite, mapDeadmines, smiteAt.x, smiteAt.y, smiteAt.z);
    context.worldData.creatureCells[mapDeadmines][cellKeyAt(smiteAt.x, smiteAt.y)] ~= context.worldData.creatureSpawns.length - 1;
    context.worldData.instanceScriptNames[mapDeadmines] = "instance_deadmines";
    BroadcastText alarm;
    alarm.maleText = "You there! Check out that noise.";
    alarm.chatType = 1;
    context.worldData.scriptTexts[-1036000] = alarm;
    auto now = MonoTime.currTime;
    context.clock = () => now;

    const outside = Position(deadminesEntrance[0], deadminesEntrance[1], deadminesEntrance[2]);
    auto hero = loggedIn(context, db, 7, "Varian", outside, AccountLevel.administrator, raceHuman, mapEasternKingdoms, 60);
    hero.say(".worldport 36 -16 -383 61");
    hero.write(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
    hero.read();
    auto map = context.dungeons.instanceMap(hero.session.character.instanceId);
    auto cannon = cast(GameObject) map.findObject(makeDoorGuid(cannonEntry, 90010));
    auto door = cast(GameObject) map.findObject(makeDoorGuid(ironCladDoor, 90011));
    assert(cannon !is null && cannon.behaviour && door.goState == 1);
    hero.session.character.objects.use(cannon);
    assert(door.goState == 1, "not at once");
    context.update(now);
    now += 600.msecs;
    context.update(now);
    assert(door.goState == 0, "blown open");
    const heard = hero.read();
    assert(opcodesOf(heard).canFind(Opcode.SMSG_MESSAGECHAT), "the alarm");
    // Gone with its map: the cannon's script is freed with it.
    const live = context.scripts.liveScripts;
    hero.say(format(".instance shutdown %s", hero.session.character.instanceId));
    assert(context.scripts.liveScripts < live);
}

/**
 * An escort: the Defias Traitor, his quest taken, walks his path with the player, waits at its end,
 * gives the quest's event, and goes back home.
 */
unittest
{
    import dmangos.bytes : ByteWriter;
    import dmangos.scripting.api : Location, Waypoint;
    import dmangos.world.character.quests : Quest;
    import dmangos.world.character.quests : QuestState;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    enum uint traitorEntry = 467, quest = 155;
    const at = Position(-8949.95f, -132.49f, 83.53f);
    auto traitor = cast() context.worldData.creatureTemplates[creatureInnkeeper];
    traitor.entry = traitorEntry;
    traitor.npcFlags = 2; // a quest giver
    context.worldData.creatureTemplates[traitorEntry] = traitor;
    context.worldData.creatureScriptNames[traitorEntry] = "npc_defias_traitor";
    context.worldData.escortPaths[traitorEntry] = [Waypoint(Location(at.x + 6, at.y, at.z)),
        Waypoint(Location(at.x + 6, at.y + 6, at.z)), Waypoint(Location(at.x + 3, at.y + 6, at.z), 2000)];
    Quest q = {id: quest, method: 2, maxLevel: 60, title: "The Defias Brotherhood"};
    q.specialFlags = 0x2; // an event
    context.worldData.quests.quests[quest] = q;
    context.worldData.quests.creatureStarts[traitorEntry] = [quest];

    auto hero = loggedIn(context, db, 7, "Varian", at, AccountLevel.player, raceHuman, mapEasternKingdoms, 20);
    hero.read();
    CreatureSpawn spawn = {guid: 90020, entry: traitorEntry, map: mapEasternKingdoms, x: at.x + 2, y: at.y, z: at.z};
    auto map = context.map(mapEasternKingdoms);
    auto him = context.creatureFactory.make(&spawn);
    map.addObject(him);

    ByteWriter accept;
    accept.put(him.guid);
    accept.put(quest);
    hero.write(Opcode.CMSG_QUESTGIVER_ACCEPT_QUEST, accept.data);
    assert(hero.session.state.questStatus[quest].status == QuestState.incomplete);
    assert(him.values.get!UNIT_NPC_FLAGS == 0, "nobody else takes him on his way");
    foreach (_; 0 .. 60)
    {
        now += 250.msecs;
        context.update(now);
    }
    assert(hero.session.state.questStatus[quest].status == QuestState.complete, "the hideout reached");
    foreach (_; 0 .. 40)
    {
        now += 250.msecs;
        context.update(now);
    }
    assert(map.findObject(him.guid) is null, "gone home (to come back at his spawn)");
}

/// A replacement restores the Defias Traitor and waits for the player before continuing the escort.
unittest
{
    import dmangos.cluster.regions : CellRect, Region, RegionState;
    import dmangos.scripting.api : Location, Waypoint;
    import dmangos.world.creatures.creature : TempSpawnType;
    import dmangos.grid : cellCoordinate;
    import dmangos.world.cluster.migration : encodeBundle;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.character.quests : Quest, QuestState;

    enum uint entry = 467, quest = 155, counter = 90020;
    const at = Position(-8949.95f, -132.49f, 83.53f);
    auto db = newDatabase();
    auto now = MonoTime.currTime;
    const spawn = CreatureSpawn(counter, entry, mapEasternKingdoms, at.x + 2, at.y, at.z);
    db.insertCreatureSpawn(spawn);
    const x = cellCoordinate(spawn.x), y = cellCoordinate(spawn.y);
    const home = cellKeyAt(spawn.x, spawn.y);

    auto worker(ushort id, bool clean = false)
    {
        auto world = newCreationContext(db, (ref config) { config.cluster.nodeId = id; });
        world.clock = () => now;
        auto prototype = cast() world.worldData.creatureTemplates[creatureInnkeeper];
        prototype.entry = entry;
        prototype.npcFlags = 2;
        world.worldData.creatureTemplates[entry] = prototype;
        world.worldData.creatureScriptNames[entry] = "npc_defias_traitor";
        world.worldData.escortPaths[entry] = [Waypoint(Location(at.x + 6, at.y, at.z)),
            Waypoint(Location(at.x + 6, at.y + 6, at.z)), Waypoint(Location(at.x + 3, at.y + 6, at.z), 2000)];
        Quest q = {id: quest, method: 2, maxLevel: 60, specialFlags: 0x2, title: "The Defias Brotherhood"};
        world.worldData.quests.quests[quest] = q;
        world.worldData.quests.creatureStarts[entry] = [quest];
        const region = Region(1, mapEasternKingdoms, CellRect(x, y, x + 1, y + 1), id, id, RegionState.granted);
        ubyte[][uint] unused;
        const(ubyte)[][uint] arriving;
        if (clean)
            arriving[region.id] = encodeBundle(null, null);
        world.recovery.regionsChanged([region], null, arriving, unused);
        world.map(mapEasternKingdoms).loadCell(home);
        return world;
    }

    auto original = worker(1);
    auto hero = loggedIn(original, db, 7, "Varian", at, AccountLevel.player, raceHuman, mapEasternKingdoms, 20);
    const guid = makeGuid(HighGuid.unit, entry, counter);
    ByteWriter accept;
    accept.put(guid);
    accept.put(quest);
    hero.write(Opcode.CMSG_QUESTGIVER_ACCEPT_QUEST, accept.data);
    assert(db.loadQuestActors(original.config.realmId).length == 1);
    auto source = original.map(mapEasternKingdoms);
    auto helper = original.summonCreature(source, creatureInnkeeper, at, TempSpawnType.timed, 30_000, guid);
    foreach (_; 0 .. 12)
        original.update(now += 250.msecs);
    const saved = db.loadQuestActors(original.config.realmId)[0];
    assert(hero.session.state.questStatus[quest].status == QuestState.incomplete);

    auto recovered = worker(2);
    auto destination = recovered.map(mapEasternKingdoms);
    auto escort = destination.creatureAt(guid);
    assert(escort !is null && escort.values.get!UNIT_NPC_FLAGS == 0 && escort.questActorWait > 0);
    assert(destination.creatureAt(helper.guid) !is null);
    foreach (_; 0 .. 16)
        recovered.update(now += 250.msecs);
    assert(escort.questActorWait > 0 && escort.ai.questActorPlayer() == 7);
    auto before = db.questRows[7].values;
    auto restored = loggedIn(recovered, db, 7, "Varian", at, AccountLevel.player, raceHuman, mapEasternKingdoms, 20,
        (ref character) { character.quests = before; });
    foreach (_; 0 .. 90)
        recovered.update(now += 250.msecs);
    assert(restored.session.state.questStatus[quest].status == QuestState.complete);
    assert(db.loadQuestActors(recovered.config.realmId).length == 0);

    db.saveQuestActor(recovered.config.realmId, saved); // a stale checkpoint predating the clean handoff
    auto clean = worker(3, true);
    assert(clean.map(mapEasternKingdoms).creatureAt(guid).values.get!UNIT_NPC_FLAGS == 2);
    assert(db.loadQuestActors(clean.config.realmId).length == 0);
}

/// Life Tap (`spell_life_tap`): the warlock's health becomes as much mana; a tap that would kill does nothing.
unittest
{
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import dmangos.world.spells : SpellInfo;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto tap = SpellInfo(1454);
    tap.effect[0] = SpellEffect.dummy; // dummy
    tap.basePoints[0] = 19;
    tap.baseDice[0] = 1;
    tap.implicitTargetA[0] = ImplicitTarget.caster; // the caster
    context.worldData.spells.byId[1454] = tap;
    context.worldData.spellScriptNames[1454] = "spell_life_tap";

    const at = Position(-8949.95f, -132.49f, 83.53f);
    auto warlock = loggedIn(context, db, 7, "Varian", at, AccountLevel.player, raceOrc, mapEasternKingdoms, 10);
    warlock.read();
    auto v = &(cast(PlayerState) warlock.session.state).values;
    v.setMana(0u);
    const health = v.health;
    warlock.session.character.spells.castSpell((1454 in context.worldData.spells.byId), SpellTargets(TargetFlags.self, 0), Yes.triggered, 0);
    const paid = health - v.health;
    assert(paid >= 20 && v.mana == paid, "health into as much mana");

    v.setHealth(5u);
    warlock.session.character.spells.castSpell((1454 in context.worldData.spells.byId), SpellTargets(TargetFlags.self, 0), Yes.triggered, 0);
    assert(v.health == 5, "not to death");
}

/// A scent of Lar'korwi (`at_scent_larkorwi`): walked into on the quest, the mate comes out, once.
unittest
{
    import dmangos.content.ungoro : ScentOfLarkorwi;
    import dmangos.world.session.packets : ClientAreaTrigger;
    import dmangos.world.character.quests : Quest;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto mate = cast() context.worldData.creatureTemplates[creatureInnkeeper];
    mate.entry = ScentOfLarkorwi.larkorwiMate;
    context.worldData.creatureTemplates[mate.entry] = mate;
    context.worldData.areaTriggerScriptNames[triggerInn] = "at_scent_larkorwi";
    Quest q = {id: ScentOfLarkorwi.questScent, method: 2, maxLevel: 60, title: "The Scent of Lar'korwi"};
    context.worldData.quests.quests[q.id] = q;

    const inn = Position(innPosition[0], innPosition[1], innPosition[2]);
    auto hunter = loggedIn(context, db, 7, "Varian", inn, AccountLevel.player, raceHuman, mapEasternKingdoms, 50);
    hunter.read();
    auto map = context.map(mapEasternKingdoms);
    size_t mates()
    {
        size_t n;
        foreach (c; map.creaturesNear(inn, 30))
            n += c.spawn.entry == mate.entry;
        return n;
    }

    hunter.write(Opcode.CMSG_AREATRIGGER, ClientAreaTrigger(triggerInn));
    assert(mates == 0, "not on the quest");
    hunter.session.character.quests.add(context.worldData.quests.quests[q.id]);
    hunter.write(Opcode.CMSG_AREATRIGGER, ClientAreaTrigger(triggerInn));
    assert(mates == 1, "it comes out");
    hunter.write(Opcode.CMSG_AREATRIGGER, ClientAreaTrigger(triggerInn));
    assert(mates == 1, "once");
}

/// Lady Katrana Prestor (`npc_lady_katrana_prestor`): a menu of the script's, three steps, the quest's event.
unittest
{
    import dmangos.content.stormwind : LadyKatranaPrestor;
    import dmangos.world.session.packets : ClientGossipSelectOption, ClientNpcGuid;
    import dmangos.world.character.quests : Quest, QuestState;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    enum uint katrana = 1749;
    auto lady = cast() context.worldData.creatureTemplates[creatureInnkeeper];
    lady.entry = katrana;
    lady.npcFlags = 1 | 2; // gossip, quest giver
    context.worldData.creatureTemplates[katrana] = lady;
    context.worldData.creatureScriptNames[katrana] = "npc_lady_katrana_prestor";
    Quest q = {id: LadyKatranaPrestor.questTrueMasters, method: 2, maxLevel: 60, title: "The True Masters"};
    q.specialFlags = 0x2; // an event
    context.worldData.quests.quests[q.id] = q;

    const at = Position(-8949.95f, -132.49f, 83.53f);
    auto hero = loggedIn(context, db, 7, "Varian", at, AccountLevel.player, raceHuman, mapEasternKingdoms, 40);
    hero.read();
    CreatureSpawn spawn = {guid: 90030, entry: katrana, map: mapEasternKingdoms, x: at.x + 2, y: at.y, z: at.z};
    auto map = context.map(mapEasternKingdoms);
    auto her = context.creatureFactory.make(&spawn);
    map.addObject(her);
    hero.read();

    hero.session.character.quests.add(context.worldData.quests.quests[q.id]);
    hero.write(Opcode.CMSG_GOSSIP_HELLO, ClientNpcGuid(her.guid));
    auto menu = hero.read();
    assert(opcodesOf(menu) == [Opcode.SMSG_GOSSIP_MESSAGE]);
    // Its text is the script's (2693), its one option the script's.
    assert(menu[0].body_[8 .. 12] == [0x85, 0x0A, 0, 0] && menu[0].body_[12] == 1);
    foreach (step; 0 .. 3)
    {
        hero.write(Opcode.CMSG_GOSSIP_SELECT_OPTION, ClientGossipSelectOption(her.guid, 0));
        assert(opcodesOf(hero.read()).canFind(Opcode.SMSG_GOSSIP_MESSAGE));
    }
    assert(hero.session.state.questStatus[q.id].status == QuestState.complete, "her advice heard");
    // Done: her usual menu again (here: her quest giver's).
    hero.write(Opcode.CMSG_GOSSIP_HELLO, ClientNpcGuid(her.guid));
    assert(hero.read().length > 0);
}

/// A script's signal to a creature another node simulates: sent there, applied once though it is resent.
unittest
{
    import dmangos.cluster.protocol : ScriptSignal;
    import dmangos.scripting.api : CreatureContext, EntityRef, Signal;
    import dmangos.scripting.registry : describe, ScriptKind;
    import dmangos.world.cluster.replication : encodeState, Replica;

    static struct SignalCounter
    {
        uint count;

        void on(ref CreatureContext me, const ref Signal e)
        {
            me.npcFlags(++count);
        }
    }

    auto db = newDatabase();
    auto here = newCreationContext(db), there = newCreationContext(db);
    here.nodeId = 1;
    there.nodeId = 2;
    there.scripts.add(describe!(SignalCounter, ScriptKind.creature)("npc_signal_counter"));
    there.worldData.creatureScriptNames[creatureInnkeeper] = "npc_signal_counter";
    ScriptSignal[] sent;
    ushort sentTo;
    here.cluster.signalElsewhere = (ushort node, const ref ScriptSignal m) { sentTo = node; sent ~= m; };

    const at = Position(-8949.95f, -132.49f, 83.53f);
    CreatureSpawn spawn = {guid: 90040, entry: creatureInnkeeper, map: mapEasternKingdoms, x: at.x, y: at.y, z: at.z};
    auto creature = there.creatureFactory.make(&spawn);
    auto thereMap = there.map(mapEasternKingdoms);
    thereMap.addObject(creature);
    auto hereMap = here.map(mapEasternKingdoms);
    hereMap.replicaCreated(owner: 2, cell: cellKeyAt(at.x, at.y), guid: creature.guid, encodeState(creature, 0));

    assert(here.signalCreature(hereMap, EntityRef(7), EntityRef(creature.guid), 5, 1) == ActionResult.ok);
    assert(sentTo == 2 && sent.length == 1 && sent[0].to == creature.guid && sent[0].origin == 1);
    there.scriptSignalArrived(sent[0]);
    there.scriptSignalArrived(sent[0]); // resent after a reconnect
    assert(creature.values.get!UNIT_NPC_FLAGS == 1, "applied once");
    here.signalCreature(hereMap, EntityRef(7), EntityRef(creature.guid), 5, 1);
    there.scriptSignalArrived(sent[1]);
    assert(creature.values.get!UNIT_NPC_FLAGS == 2, "the next one too");
    assert(here.signalCreature(hereMap, EntityRef(7), EntityRef(12345), 5, 1) == ActionResult.notHere);
}

/// Curse of Agony (`spell_curse_of_agony`): its ticks on a creature ramp up, half, whole, half again.
unittest
{
    import dmangos.world.spells.auras : AuraType, makeAura;
    import dmangos.world.spells : SpellInfo;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto agony = SpellInfo(980);
    agony.effect[0] = SpellEffect.applyAura; // an aura
    agony.casting.applyAuraName[0] = AuraType.periodicDamage;
    agony.casting.amplitude[0] = 2000;
    agony.casting.school = 1; // holy here: no resistance roll in the test
    context.worldData.spells.byId[980] = agony;
    context.worldData.spellScriptNames[980] = "spell_curse_of_agony";

    const at = Position(-8949.95f, -132.49f, 83.53f);
    auto warlock = loggedIn(context, db, 7, "Varian", at, AccountLevel.player, raceOrc, mapEasternKingdoms, 10);
    warlock.read();
    CreatureSpawn spawn = {guid: 90050, entry: creatureInnkeeper, map: mapEasternKingdoms, x: at.x + 2, y: at.y, z: at.z};
    auto map = context.map(mapEasternKingdoms);
    auto victim = context.creatureFactory.make(&spawn);
    map.addObject(victim);
    victim.values.setMaxHealth(10_000u);
    victim.values.setHealth(10_000u);

    // Rank 1's 7 a tick, as spell_template has it: the half points the first ticks lose come back at the last.
    auto aura = makeAura((980 in context.worldData.spells.byId), warlock.session.state.guid, 10, 24_000, No.positive, [7, 0, 0]);
    uint[] dealt;
    foreach (tick; 1 .. 13)
    {
        aura.duration = 24_000 - tick * 2000;
        const before = victim.values.health;
        warlock.session.character.auras.auraTick(victim, aura, 0);
        dealt ~= before - victim.values.health;
    }
    assert(dealt == [3, 3, 3, 3, 7, 7, 7, 7, 11, 11, 11, 11], "a ramp, 84 in all");
}

/// A caster's handoff leaves periodic damage and its rewards with the original caster.
unittest
{
    import dmangos.cluster.protocol : decode, KillShare, PeriodicResult, PresenceEntry;
    import dmangos.dbc : buildDbc;
    import dmangos.serialization : serialize;
    import dmangos.world.spells.aurahandlers : ProcFlag;
    import dmangos.world.spells.auras : AuraType, makeAura;
    import dmangos.world.spells.caster : Caster;
    import dmangos.world.data.clientdata : spellDurationFormat;
    import dmangos.world.cluster.fencing : FencedDatabase;
    import dmangos.world.core.defines : Power;
    import dmangos.world.session.inworld : ArrivalAction;
    import dmangos.world.character.quests : Quest, QuestState, QuestStatus;
    import dmangos.world.cluster.replication : encodeState;
    import dmangos.world.spells.auraapplication : applyAura;
    import dmangos.world.spells : SpellInfo;

    auto db = newDatabase();
    auto source = newCreationContext(db), destination = newCreationContext(db), pvpOwner = newCreationContext(db);
    auto relay = new TestPlayerRelay(source, destination);
    pvpOwner.nodeId = 3;
    enum agonyId = 980, duration = 24_000, period = 2000;
    auto agony = SpellInfo(agonyId);
    agony.effect[0] = SpellEffect.applyAura;
    agony.casting.applyAuraName[0] = AuraType.periodicDamage;
    agony.casting.amplitude[0] = period;
    agony.casting.school = 1; // holy here for deterministic damage
    agony.casting.durationIndex = 1;
    agony.basePoints[0] = 6;
    agony.baseDice[0] = 1;
    Quest quest;
    quest.id = 5801;
    quest.reqCreatureOrGoId[0] = creatureInnkeeper;
    quest.reqCreatureOrGoCount[0] = 2; // repeated credit would also count
    foreach (node; [source, destination, pvpOwner])
    {
        node.editClientData.spellDurations = typeof(node.editClientData.spellDurations).parse(buildDbc(spellDurationFormat,
            [[1u, duration, 0, duration]]), "SpellDuration.dbc");
        node.worldData.spells.byId[agonyId] = agony;
        node.worldData.spellScriptNames[agonyId] = "spell_curse_of_agony";
        node.worldData.quests.quests[quest.id] = quest;
        node.worldData.quests.link();
    }

    const at = Position(100, 100, 40);
    auto warlock = loggedIn(source, db, 7, "Warlock", at, AccountLevel.player, raceOrc, mapEasternKingdoms, 20,
        setup: (ref c) { c.quests = [QuestStatus(quest.id, QuestState.incomplete)]; });
    auto session = warlock.session.character;
    const guid = session.state.guid;
    auto map = source.map(mapEasternKingdoms);
    auto innkeeper = source.worldData.creatureTemplates.edit(creatureInnkeeper);
    innkeeper.minLootGold = innkeeper.maxLootGold = 1;
    auto spawn = CreatureSpawn(91_001, creatureInnkeeper, map.id, at.x + 1, at.y, at.z);
    auto mob = source.creatureFactory.make(&spawn);
    map.addObject(mob);
    mob.values.setLevel(20u);
    mob.values.setMaxHealth(100u);
    mob.values.setHealth(84u);
    session.state.damageMods.threat[1] = 2;
    auto caster = Caster.of(session);
    const spell = source.worldData.spells.spell(agonyId);
    applyAura(caster, spell, 0, map.unitOf(mob), 1);
    mob.updateAuras(period);
    assert(mob.values.health == 81 && mob.lootRecipient == guid);

    auto humanClient = loggedIn(pvpOwner, db, 8, "Human", Position(500, 500, at.z), AccountLevel.player, raceHuman,
        mapEasternKingdoms, 20);
    auto human = humanClient.session.character;
    human.state.values.setMaxHealth(7u);
    human.state.values.setHealth(7u);
    human.auras.add(makeAura(pvpOwner.worldData.spells.spell(agonyId), guid, 20, duration, No.positive, [7, 0, 0]));
    KillShare[] shares;
    source.cluster.killShareElsewhere = (ushort node, const ref KillShare share) {
        assert(node == 2 && share.target == guid);
        shares ~= share;
        ByteWriter payload;
        serialize(payload, share);
        const decoded = decode!KillShare(payload.data);
        destination.killShareArrived(decoded);
    };
    pvpOwner.remotePlayers.presence(1, Yes.full, [PresenceEntry(guid: guid, level: 20)], null);
    pvpOwner.cluster.killShareElsewhere = (ushort node, const ref KillShare share) {
        assert(node == 1 && !share.forwarded);
        source.killShareArrived(share);
    };
    auto acrossSpawn = CreatureSpawn(91_002, creatureInnkeeper, map.id, at.x + 4, at.y, at.z);
    auto across = destination.creatureFactory.make(&acrossSpawn);
    map.replicaCreated(2, cellKeyAt(across.position.x, across.position.y), across.guid, encodeState(across, 0));
    assert(session.actAtReplica(across.guid, ArrivalAction.init));
    auto moved = relay.remote.character;
    assert(moved.state.guid == guid && !map.unit(guid) && map.findObject(guid) is null);

    bool holdsLease;
    pvpOwner.database = new FencedDatabase(db, () => holdsLease);
    humanClient.session.update(period.msecs);
    assert(human.state.values.health == 7 && !shares.length,
        "a target owner whose lease expired cannot deal damage or award the kill");
    holdsLease = true;
    humanClient.session.update(period.msecs); // the victim's node still knows only the caster's old owner
    humanClient.session.update(period.msecs);
    assert(!human.state.alive && shares.length == 1 && shares[0].victim == human.state.guid && shares[0].forwarded);
    static if (isTbc)
        assert(moved.state.values[PLAYER_FIELD_LIFETIME_HONORABLE_KILLS] == 1);
    else
        assert(moved.state.values.get!PLAYER_FIELD_LIFETIME_HONORBALE_KILLS == 1);

    source.remotePlayers.presence(2, Yes.full, [PresenceEntry(guid: guid, level: 20)], null);
    const threat = mob.ai.threatOf(guid);
    mob.updateAuras(period);
    assert(mob.values.health == 78 && mob.ai.threatOf(guid) == threat + 6);
    foreach (tick; 3 .. 12)
        mob.updateAuras(period);
    assert(mob.values.health == 11 && shares.length == 1);
    mob.updateAuras(period); // the final tick still uses Curse of Agony's ramp
    mob.updateAuras(period);
    assert(!mob.alive && mob.lootRecipient == guid && mob.loot !is null && mob.loot.currentLooter == guid);
    assert(shares.length == 2 && shares[1].victim == mob.guid && shares[1].xp > 0 && !shares[1].forwarded);
    assert(moved.state.questStatus[quest.id].mobCount[0] == 1);

    enum uint leechLife = 91_070, leechMana = 91_071, procAura = 91_072, procBuff = 91_073;
    foreach (node; [source, destination])
    {
        foreach (id, type; [leechLife: AuraType.periodicLeech, leechMana: AuraType.periodicManaLeech])
        {
            auto leech = SpellInfo(id);
            leech.effect[0] = SpellEffect.applyAura;
            leech.casting.applyAuraName[0] = type;
            leech.casting.amplitude[0] = period;
            leech.casting.school = 1;
            leech.casting.multipleValue[0] = id == leechLife ? 0.5f : 1;
            leech.miscValue[0] = Power.mana;
            node.worldData.spells.byId[id] = leech;
        }
    }
    auto buff = SpellInfo(procBuff);
    buff.effect[0] = SpellEffect.applyAura;
    buff.implicitTargetA[0] = ImplicitTarget.caster;
    buff.casting.applyAuraName[0] = AuraType.modStat;
    destination.worldData.spells.byId[procBuff] = buff;
    auto proc = SpellInfo(procAura);
    proc.effect[0] = SpellEffect.applyAura;
    proc.casting.applyAuraName[0] = AuraType.procTriggerSpell;
    proc.casting.procFlags = ProcFlag.dealHarmfulPeriodic;
    proc.casting.procChance = 100;
    proc.casting.procCharges = 2;
    proc.triggerSpell[0] = procBuff;
    destination.worldData.spells.byId[procAura] = proc;
    auto procEffect = makeAura(destination.worldData.spells.spell(procAura), guid, 20, -1, Yes.positive, [0, 0, 0]);
    moved.auras.add(procEffect);
    moved.state.values.setMaxHealth(100u);
    moved.state.values.setHealth(50u);
    moved.state.values.setMaxPower(Power.mana, 100u);
    moved.state.values.setPower(Power.mana, 10u);

    spawn.guid = 91_003;
    auto drained = source.creatureFactory.make(&spawn);
    map.addObject(drained);
    drained.values.setHealth(60u);
    drained.values.setByte!UNIT_FIELD_BYTES_0(3, Power.mana);
    drained.values.setPower(Power.mana, 6u);
    destination.map(map.id).replicaCreated(1, cellKeyAt(drained.position.x, drained.position.y), drained.guid,
        encodeState(drained, 0));
    bool isNew;
    drained.receiveAura(makeAura(source.worldData.spells.spell(leechLife), guid, 20, period, No.positive, [20, 0, 0]), isNew);
    drained.receiveAura(makeAura(source.worldData.spells.spell(leechMana), guid, 20, period, No.positive, [12, 0, 0]), isNew);
    PeriodicResult[] ticks;
    source.cluster.sendPeriodicResult = (ushort node, const ref PeriodicResult tick) {
        assert(node == 2);
        ticks ~= cast(PeriodicResult) tick;
    };
    drained.updateAuras(period);
    assert(drained.values.health == 40 && drained.values.power(Power.mana) == 0);
    assert(ticks.length == 2 && ticks[0].drained == 20 && ticks[1].drained == 6);
    foreach (tick; ticks)
    {
        ByteWriter payload;
        serialize(payload, tick);
        const decoded = decode!PeriodicResult(payload.data);
        destination.remoteSpells.periodicResultArrived(1, decoded);
        destination.remoteSpells.periodicResultArrived(1, decoded);
    }
    assert(moved.state.values.health == 60 && moved.state.values.power(Power.mana) == 16);
    assert(procEffect.charges == 1 && moved.hasAuraOf(procBuff));

    // A remote channel leeches only while the caster's node says it is aimed at this victim.
    import dmangos.cluster.protocol : AreaDamage;
    import dmangos.world.data.clientdata : factionTemplateFormat, spellRangeFormat;
    import dmangos.world.cluster.replication : encodePlayerState;
    import dmangos.world.spells.casting : spellAttrEx3AlwaysHit, SpellCastResult, SpellTargets, TargetFlags;
    import dmangos.world.spells.ids : ImplicitTarget;

    enum uint channelled = 91_076;
    enum uint hostile = 14;
    auto channel = cast(SpellInfo) *source.worldData.spells.spell(leechLife);
    channel.id = channelled;
    channel.attributesEx |= 0x04;
    channel.casting.durationIndex = 1;
    channel.casting.rangeIndex = 1;
    channel.casting.attributesEx3 |= spellAttrEx3AlwaysHit;
    channel.implicitTargetA[0] = ImplicitTarget.enemy;
    channel.basePoints[0] = 19;
    channel.baseDice[0] = 1;
    const ownFaction = moved.state.values.factionTemplate;
    const float thirtyYards = 30;
    uint[spellRangeFormat.length] spellRange;
    spellRange[0] = 1;
    spellRange[2] = floatBits(thirtyYards);
    foreach (node; [source, destination])
    {
        node.worldData.spells.byId[channelled] = channel;
        node.editClientData.spellRanges = typeof(node.editClientData.spellRanges).parse(buildDbc(spellRangeFormat, [spellRange[]]),
            "SpellRange.dbc");
        node.editClientData.factionTemplates = typeof(node.editClientData.factionTemplates).parse(buildDbc(factionTemplateFormat,
            [[ownFaction, 1, 0, 3, 2, 8, 0, 0, 0, 0, 0, 0, 0, 0],
            [hostile, 14u, 0, 8, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0]]), "FactionTemplate.dbc");
    }
    drained.values.setFactionTemplate(hostile);
    drained.factionTemplate = source.clientData.factionTemplates.lookup(hostile);
    destination.map(map.id).replicaCreated(1, cellKeyAt(drained.position.x, drained.position.y), drained.guid,
        encodeState(drained, 0));
    auto defend = proc;
    defend.casting.procFlags = ProcFlag.takeHarmfulPeriodic;
    source.worldData.spells.byId[procBuff] = buff;
    source.worldData.spells.byId[procAura] = defend;
    auto victimProc = makeAura(source.worldData.spells.spell(procAura), drained.guid, 20, -1, Yes.positive, [0, 0, 0]);
    drained.receiveAura(victimProc, isNew);
    const casterCell = cellKeyAt(moved.state.position.x, moved.state.position.y);
    destination.cluster.sendAreaDamage = (ushort node, const ref AreaDamage hit) {
        assert(node == 1 && hit.channelled && hit.target == drained.guid);
        map.replicaCreated(2, casterCell, guid, encodePlayerState(moved.state, 0));
        source.remoteSpells.areaDamageArrived(2, hit);
        source.remoteSpells.areaDamageArrived(2, hit);
        return true;
    };
    assert(moved.spells.castSpell(destination.worldData.spells.spell(channelled), SpellTargets(TargetFlags.unit, drained.guid),
        No.triggered, 0) == SpellCastResult.ok);
    auto drainAura = drained.auras.find(channelled);
    assert(drainAura !is null && drainAura.stacks == 1 && drainAura.amount[0] == 20);
    drained.updateAuras(period);
    assert(ticks.length == 3 && ticks[2].drained == 20 && drained.values.health == 20);
    assert(victimProc.charges == 1 && drained.auras.find(procBuff) !is null);
    destination.remoteSpells.periodicResultArrived(1, ticks[2]);
    destination.remoteSpells.periodicResultArrived(1, ticks[2]);
    assert(moved.state.values.health == 70);
    moved.spells.channel.end(Yes.cancelled);
    assert(drained.auras.find(channelled) is null);
    map.replicaCreated(2, casterCell, guid, encodePlayerState(moved.state, 0));
    drained.updateAuras(period);
    assert(ticks.length == 3 && drained.values.health == 20 && victimProc.charges == 1);

    // A drain reported from a map the caster is no longer on (both hosted here) gives it no life.
    auto elsewhere = ticks[0];
    elsewhere.sequence = ticks[2].sequence + 1;
    elsewhere.map = mapKalimdor;
    destination.map(mapKalimdor);
    destination.remoteSpells.periodicResultArrived(1, elsewhere);
    assert(moved.state.values.health == 70, "the caster left the drained target's map");
    elsewhere.sequence++;
    elsewhere.map = map.id;
    destination.remoteSpells.periodicResultArrived(1, elsewhere);
    assert(moved.state.values.health == 80, "but takes it on the same map");
}

/// Hate to Zero (`spell_hate_to_zero`), a creature's spell: its target's threat on it is gone.
unittest
{
    import dmangos.world.spells : SpellInfo;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto hate = SpellInfo(9204);
    hate.effect[0] = SpellEffect.dummy; // dummy
    context.worldData.spells.byId[9204] = hate;
    context.worldData.spellScriptNames[9204] = "spell_hate_to_zero";

    const at = Position(-8949.95f, -132.49f, 83.53f);
    auto hero = loggedIn(context, db, 7, "Varian", at, AccountLevel.player, raceHuman, mapEasternKingdoms, 10);
    hero.read();
    CreatureSpawn spawn = {guid: 90060, entry: creatureInnkeeper, map: mapEasternKingdoms, x: at.x + 2, y: at.y, z: at.z};
    auto map = context.map(mapEasternKingdoms);
    auto boss = context.creatureFactory.make(&spawn);
    map.addObject(boss);
    boss.ai.attackedBy(hero.session.character.unit);
    boss.ai.damageTaken(hero.session.character.unit, 50);
    const guid = hero.session.state.guid;
    assert(boss.ai.threatOf(guid) > 0);
    boss.ai.spellEffectScript((9204 in context.worldData.spells.byId), 0, guid, 0);
    assert(boss.ai.threatOf(guid) == 0, "its hate gone");
}

/**
 * Shadowfang Keep's prisoners (here in the test world's dungeon): no help before Rethilgore falls;
 * then Deathstalker Adamant offers to open the courtyard, walks there, opens its door, and leaves.
 */
unittest
{
    import dmangos.scripting.api : Location, Waypoint;
    import dmangos.content.shadowfang : adamant, courtyardDoor, rethilgore;
    import dmangos.world.session.packets : ClientGossipSelectOption, ClientNpcGuid;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    const doorAt = Position(-10, -383, 61), prisonerAt = Position(-20, -383, 61), guardAt = Position(-25, -383, 61);
    auto door = GameObjectTemplate.init;
    door.entry = courtyardDoor;
    door.displayId = 411;
    door.name = "Courtyard Door";
    context.worldData.gameObjectTemplates[courtyardDoor] = door;
    context.worldData.gameObjectSpawns ~= GameObjectSpawn(90070, courtyardDoor, mapDeadmines, doorAt.x, doorAt.y, doorAt.z);
    context.worldData.gameObjectCells[mapDeadmines][cellKeyAt(doorAt.x, doorAt.y)] ~= context.worldData.gameObjectSpawns.length - 1;
    static struct Who { uint entry; Position at; uint guid, flags; }
    foreach (w; [Who(adamant, prisonerAt, 90071, 1), Who(rethilgore, guardAt, 90072, 0)])
    {
        const entry = w.entry, at = w.at, guid = w.guid, flags = w.flags;
        auto t = cast() context.worldData.creatureTemplates[creatureInnkeeper];
        t.entry = entry;
        t.npcFlags = flags;
        context.worldData.creatureTemplates[entry] = t;
        context.worldData.creatureSpawns ~= CreatureSpawn(guid, entry, mapDeadmines, at.x, at.y, at.z);
        context.worldData.creatureCells[mapDeadmines][cellKeyAt(at.x, at.y)] ~= context.worldData.creatureSpawns.length - 1;
    }
    context.worldData.creatureScriptNames[adamant] = "npc_shadowfang_prisoner";
    context.worldData.instanceScriptNames[mapDeadmines] = "instance_shadowfang_keep";
    context.worldData.escortPaths[adamant] = [Waypoint(Location(-15, -383, 61)), Waypoint(Location(-11, -383, 61))];

    const outside = Position(deadminesEntrance[0], deadminesEntrance[1], deadminesEntrance[2]);
    auto hero = loggedIn(context, db, 7, "Varian", outside, AccountLevel.administrator, raceHuman, mapEasternKingdoms, 60);
    hero.say(".worldport 36 -18 -381 61");
    hero.write(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
    hero.read();
    auto map = context.dungeons.instanceMap(hero.session.character.instanceId);
    auto prisoner = cast(Creature) map.findObject(makeCreatureGuid(adamant, 90071));
    auto guard = cast(Creature) map.findObject(makeCreatureGuid(rethilgore, 90072));
    auto courtyard = cast(GameObject) map.findObject(makeDoorGuid(courtyardDoor, 90070));
    assert(prisoner !is null && guard !is null && courtyard !is null && courtyard.goState == 1);

    size_t options()
    {
        hero.write(Opcode.CMSG_GOSSIP_HELLO, ClientNpcGuid(prisoner.guid));
        const menu = hero.read();
        foreach (p; menu)
            if (p.opcode == Opcode.SMSG_GOSSIP_MESSAGE)
                return p.body_[12];
        return 0;
    }

    assert(options == 0, "locked in while Rethilgore lives");
    guard.die(map, context.unixTime);
    context.deadCreatures.creatureDied(guard);
    assert(options == 1, "free: he offers to open the courtyard");
    hero.write(Opcode.CMSG_GOSSIP_SELECT_OPTION, ClientGossipSelectOption(prisoner.guid, 0));
    foreach (_; 0 .. 80)
    {
        now += 250.msecs;
        context.update(now);
    }
    assert(courtyard.goState == 0, "the courtyard door is open");
    assert(map.findObject(prisoner.guid) is null, "and he is gone");
}

/**
 * The Disciple of Naralex (here in the test world's dungeon): silent until the four Fanglords are
 * slain; then he leads the way (two ambushes, each waited out until its creatures are dead), performs
 * the ritual at Naralex (three waves, Mutanus last), and with Mutanus dead Naralex wakes and both go.
 */
unittest
{
    import dmangos.scripting.api : Location, Waypoint;
    import dmangos.content.wailingcaverns;
    import dmangos.world.session.packets : ClientGossipSelectOption, ClientNpcGuid;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    const start = Position(-40, -383, 61);
    static struct Who { uint entry; float x; uint guid, flags; }
    uint nextGuid = 90100;
    foreach (w; [Who(disciple, start.x, 0, 1), Who(naralex, start.x + 36, 0, 0), Who(cobrahn, start.x - 10, 0, 0),
            Who(pythas, start.x - 11, 0, 0), Who(anacondra, start.x - 12, 0, 0), Who(serpentis, start.x - 13, 0, 0)])
    {
        auto t = cast() context.worldData.creatureTemplates[creatureInnkeeper];
        t.entry = w.entry;
        t.npcFlags = w.flags;
        if (w.entry == disciple) // as the database has him: immune to players (no ambusher's ally in a fight with them)
            t.unitFlags |= 0x100;
        context.worldData.creatureTemplates[w.entry] = t;
        context.worldData.creatureSpawns ~= CreatureSpawn(nextGuid++, w.entry, mapDeadmines, w.x, start.y, start.z);
        context.worldData.creatureCells[mapDeadmines][cellKeyAt(w.x, start.y)] ~= context.worldData.creatureSpawns.length - 1;
    }
    foreach (entry; [ravager, viper, DiscipleOfNaralex.adder, moccasin, ectoplasm, mutanus])
    {
        auto t = cast() context.worldData.creatureTemplates[creatureInnkeeper];
        t.entry = entry;
        context.worldData.creatureTemplates[entry] = t;
    }
    context.worldData.creatureScriptNames[disciple] = "npc_disciple_of_naralex";
    context.worldData.instanceScriptNames[mapDeadmines] = "instance_wailing_caverns";
    Waypoint[] path;
    foreach (i; 0 .. 72)
        path ~= Waypoint(Location(start.x + 0.5f * (i + 1), start.y, start.z));
    context.worldData.escortPaths[disciple] = path;

    const outside = Position(deadminesEntrance[0], deadminesEntrance[1], deadminesEntrance[2]);
    auto hero = loggedIn(context, db, 7, "Varian", outside, AccountLevel.administrator, raceHuman, mapEasternKingdoms, 60);
    hero.say(".worldport 36 -38 -382 61");
    hero.write(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
    hero.say(".cheat god");
    hero.read();
    auto map = context.dungeons.instanceMap(hero.session.character.instanceId);
    Creature find(uint entry)
    {
        foreach (c; map.creaturesNear(Position(start.x + 20, start.y, start.z), 80))
            if (c.spawn.entry == entry && c.alive)
                return c;
        return null;
    }
    size_t count(uint entry)
    {
        size_t n;
        foreach (c; map.creaturesNear(Position(start.x + 20, start.y, start.z), 80))
            n += c.spawn.entry == entry && c.alive;
        return n;
    }
    void run(int seconds)
    {
        foreach (_; 0 .. seconds * 4)
        {
            now += 250.msecs;
            context.update(now);
        }
    }

    auto guide = find(disciple);
    assert(guide !is null && find(naralex) !is null);
    size_t options()
    {
        hero.write(Opcode.CMSG_GOSSIP_HELLO, ClientNpcGuid(guide.guid));
        foreach (p; hero.read())
            if (p.opcode == Opcode.SMSG_GOSSIP_MESSAGE)
                return p.body_[12];
        return 0;
    }

    assert(options == 0, "the Fanglords live");
    foreach (lord; [cobrahn, pythas, anacondra, serpentis])
    {
        auto c = find(lord);
        c.die(map, context.unixTime);
        context.deadCreatures.creatureDied(c);
    }
    assert(options == 1, "the event may begin");
    hero.write(Opcode.CMSG_GOSSIP_SELECT_OPTION, ClientGossipSelectOption(guide.guid, 0));
    // Each stop's creatures, killed by the hero: the disciple goes on when they are dead.
    void kill(uint entry)
    {
        import dmangos.world.combat.unit : Blow, dealDamage;

        foreach (c; map.creaturesNear(guide.position, 1000))
            if (c.spawn.entry == entry && c.alive)
                dealDamage(hero.session.character.unit, map.unitOf(c), c.values.health, Blow.spell());
    }
    size_t anywhere(uint entry)
    {
        size_t n;
        foreach (c; map.creaturesNear(guide.position, 1000))
            n += c.spawn.entry == entry && c.alive;
        return n;
    }
    run(10);
    assert(anywhere(ravager) == 2, "the first ambush");
    run(10);
    assert(anywhere(viper) + anywhere(DiscipleOfNaralex.adder) == 0, "he waits while the raptors live");
    kill(ravager);
    run(30);
    assert(anywhere(viper) + anywhere(DiscipleOfNaralex.adder) == 3, "the second, after his Cleansing");
    kill(viper);
    kill(DiscipleOfNaralex.adder);
    run(45);
    assert(anywhere(moccasin) == 3, "the ritual: the first nightmares");
    kill(moccasin);
    run(5);
    assert(anywhere(ectoplasm) == 7);
    kill(ectoplasm);
    run(25);
    assert(anywhere(mutanus) == 1, "Mutanus");
    kill(mutanus);
    run(70);
    assert(find(naralex) is null && find(disciple) is null, "awake, and gone");
    const saved = db.loadInstances().instances;
    assert(saved.length == 1 && saved[0].data.length > 30, "the caverns remember");
}

/**
 * Kalimdor scripts in the world (`npc_twiggy_flathead`, `npc_mist`): summons made friendly, one set
 * on the player with a hostile faction, its death told to its summoner (the next comes sooner); a
 * follower following its player; an item given.
 */
unittest
{
    import dmangos.dbc : buildDbc;
    import dmangos.scripting.api : EntityRef;
    import dmangos.content.barrens : TwiggyFlathead;
    import dmangos.content.teldrassil : Mist;
    import dmangos.world.data.clientdata : factionTemplateFormat;
    import dmangos.world.creatures.motion : FollowMovement;
    import dmangos.world.character.quests : Quest, QuestState;
    import dmangos.world.character.teleport : moveTo;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    enum uint mist = 3568;
    foreach (entry; [TwiggyFlathead.twiggy, TwiggyFlathead.challenger, TwiggyFlathead.bigWill, mist])
    {
        auto t = cast() context.worldData.creatureTemplates[creatureInnkeeper];
        t.entry = entry;
        context.worldData.creatureTemplates[entry] = t;
    }
    context.worldData.creatureScriptNames[TwiggyFlathead.twiggy] = "npc_twiggy_flathead";
    context.worldData.creatureScriptNames[mist] = "npc_mist";
    (cast() context.worldData.creatureTemplates[mist]).npcFlags = 2; // a quest giver
    Quest q = {id: Mist.questMist, method: 2, maxLevel: 60, title: "Mist"};
    q.specialFlags = 0x2;
    context.worldData.quests.quests[q.id] = q;
    context.worldData.quests.creatureStarts[mist] = [q.id];

    const at = Position(-1690, -4330, 2.79f); // by the arena (on the test world's one map)
    auto hero = loggedIn(context, db, 7, "Varian", at, AccountLevel.player, raceHuman, mapEasternKingdoms, 30);
    hero.read();
    enum uint players = 1, monsters = 8;
    const humans = hero.session.state.values.factionTemplate;
    context.editClientData.factionTemplates = typeof(context.editClientData.factionTemplates).parse(buildDbc(factionTemplateFormat,
        [[humans, 1, 0, players | 2, 2, monsters, 0, 0, 0, 0, 0, 0, 0, 0],
        [14u, 14, 0, monsters, 0, players, 0, 0, 0, 0, 0, 0, 0, 0],
        [35u, 35, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
        [79u, 79, 0, players | 2, 2, monsters, 0, 0, 0, 0, 0, 0, 0, 0]]), "FactionTemplate.dbc");
    auto map = context.map(mapEasternKingdoms);
    void run(int ms)
    {
        for (; ms > 0; ms -= 250)
        {
            now += 250.msecs;
            context.update(now);
        }
    }

    // Twiggy: six challengers come, friendly; the first is set on the player.
    CreatureSpawn spawn = {guid: 90040, entry: TwiggyFlathead.twiggy, map: mapEasternKingdoms, x: at.x + 3, y: at.y, z: at.z};
    auto twiggy = context.creatureFactory.make(&spawn);
    map.addObject(twiggy);
    twiggy.ai.signalled(EntityRef(hero.session.state.guid), TwiggyFlathead.signalStart, 0);
    run(1500);
    Creature[] challengers;
    foreach (c; map.creaturesNear(Position(-1680, -4330, 2.79f), 30)) // the arena's places
        if (c.spawn.entry == TwiggyFlathead.challenger)
            challengers ~= c;
    assert(challengers.length == 6, "the challengers come");
    foreach (c; challengers)
        assert(c.values.factionTemplate == 35 && c.summon.summoner == twiggy.guid);
    run(5000);
    Creature[] fighting()
    {
        Creature[] found;
        foreach (c; challengers)
            if (c.alive && c.ai.inCombat)
                found ~= c;
        return found;
    }
    assert(fighting.length == 1 && fighting[0].ai.currentVictim == hero.session.state.guid
        && fighting[0].values.factionTemplate == 14, "the first steps up");
    // It falls: Twiggy hears of it, and the next steps up fifteen seconds later (not twenty-five).
    fighting[0].die(map, context.unixTime);
    run(16_000);
    assert(fighting.length == 1, "the next, sooner");

    // Mist: her quest taken, she follows the player with her faction.
    CreatureSpawn mistSpawn = {guid: 90041, entry: mist, map: mapEasternKingdoms, x: at.x - 3, y: at.y, z: at.z};
    auto cub = context.creatureFactory.make(&mistSpawn);
    map.addObject(cub);
    ByteWriter accept;
    accept.put(cub.guid);
    accept.put(q.id);
    hero.write(Opcode.CMSG_QUESTGIVER_ACCEPT_QUEST, accept.data);
    assert(hero.session.state.questStatus[q.id].status == QuestState.incomplete);
    assert(cast(FollowMovement) cub.generator !is null && cub.values.factionTemplate == 79);
    assert(cub.values.get!UNIT_NPC_FLAGS == 0, "nobody else takes her");
    // The player gone far away: she goes, and the quest fails.
    hero.write(Opcode.MSG_MOVE_HEARTBEAT, moveTo(Position(at.x + 150, at.y, at.z)));
    run(2000);
    assert(hero.session.state.questStatus[q.id].status == QuestState.failed && map.findObject(cub.guid) is null);
}

/**
 * Dungeon scripts' own hooks in the world: Tuten'kash's gong (here in the test world's dungeon) is a
 * goober whose event reaches the copy's script; it summons the first wave on the one who rang it and
 * the gong cannot be rung again while the wave lives.
 */
unittest
{
    import dmangos.content.razorfendowns : gong, gongEvent, tombFiend;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    const gongAt = Position(-16, -385, 61);
    auto t = GameObjectTemplate.init;
    t.entry = gong;
    t.type = 10; // a goober
    t.displayId = 411;
    t.name = "Gong";
    t.data[2] = gongEvent;
    context.worldData.gameObjectTemplates[gong] = t;
    context.worldData.gameObjectSpawns ~= GameObjectSpawn(90200, gong, mapDeadmines, gongAt.x, gongAt.y, gongAt.z);
    context.worldData.gameObjectCells[mapDeadmines][cellKeyAt(gongAt.x, gongAt.y)] ~= context.worldData.gameObjectSpawns.length - 1;
    auto fiend = cast() context.worldData.creatureTemplates[creatureInnkeeper];
    fiend.entry = tombFiend;
    context.worldData.creatureTemplates[tombFiend] = fiend;
    context.worldData.instanceScriptNames[mapDeadmines] = "instance_razorfen_downs";

    const outside = Position(deadminesEntrance[0], deadminesEntrance[1], deadminesEntrance[2]);
    auto hero = loggedIn(context, db, 7, "Varian", outside, AccountLevel.administrator, raceHuman, mapEasternKingdoms, 60);
    hero.say(".worldport 36 -16 -383 61");
    hero.write(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
    hero.read();
    auto map = context.dungeons.instanceMap(hero.session.character.instanceId);
    auto theGong = cast(GameObject) map.findObject(makeDoorGuid(gong, 90200));
    assert(theGong !is null);
    size_t fiends()
    {
        size_t n;
        foreach (c; map.creaturesNear(Position(2500, 850, 45), 200))
            n += c.spawn.entry == tombFiend && c.alive;
        return n;
    }

    hero.session.character.objects.use(theGong);
    assert(fiends == 8, "the first wave");
    assert(theGong.values.get!GAMEOBJECT_FLAGS & 0x10, "the gong is silent while they live");
}

/**
 * A dungeon script's own timer and its actions on the copy's creatures, in the world: the Altar of
 * the Keepers (here in the test world's dungeon) is used; five seconds later the first Stone Keeper
 * is woken by the copy's script and attacks the one who used it.
 */
unittest
{
    import dmangos.content.uldaman : keepersAltar, stoneKeeper;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    const at = Position(-20, -383, 61);
    auto t = cast() context.worldData.creatureTemplates[creatureInnkeeper];
    t.entry = stoneKeeper;
    t.npcFlags = 0;
    context.worldData.creatureTemplates[stoneKeeper] = t;
    context.worldData.creatureSpawns ~= CreatureSpawn(90300, stoneKeeper, mapDeadmines, at.x, at.y, at.z);
    context.worldData.creatureCells[mapDeadmines][cellKeyAt(at.x, at.y)] ~= context.worldData.creatureSpawns.length - 1;
    context.worldData.instanceScriptNames[mapDeadmines] = "instance_uldaman";

    const outside = Position(deadminesEntrance[0], deadminesEntrance[1], deadminesEntrance[2]);
    auto hero = loggedIn(context, db, 7, "Varian", outside, AccountLevel.administrator, raceHuman, mapEasternKingdoms, 60);
    hero.say(".worldport 36 -16 -383 61");
    hero.write(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
    hero.say(".cheat god");
    hero.read();
    auto map = context.dungeons.instanceMap(hero.session.character.instanceId);
    auto keeper = cast(Creature) map.findObject(makeCreatureGuid(stoneKeeper, 90300));
    assert(keeper !is null && !keeper.ai.inCombat);

    context.scriptedEvent(keepersAltar, map, hero.session.state.guid, 0);
    foreach (_; 0 .. 12) // three seconds: not yet
    {
        now += 250.msecs;
        context.update(now);
    }
    assert(!keeper.ai.inCombat);
    foreach (_; 0 .. 12)
    {
        now += 250.msecs;
        context.update(now);
    }
    assert(keeper.ai.inCombat, "the keeper wakes and attacks");
}

/**
 * Signals between a dungeon's script and its objects' scripts, in the world: a Fire of Aku'mai (here
 * in the test world's dungeon) cannot be lit while Kelris lives; his death is told to the fire by the
 * copy's script, and lit then, it calls the first wave.
 */
unittest
{
    import dmangos.content.blackfathomdeeps : akumaiSnapjaw, kelris, shrine1;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    const fireAt = Position(-16, -385, 61), kelrisAt = Position(-24, -383, 61);
    auto fire = GameObjectTemplate.init;
    fire.entry = shrine1;
    fire.type = 1; // a button
    fire.displayId = 411;
    fire.name = "Fire of Aku'mai";
    context.worldData.gameObjectTemplates[shrine1] = fire;
    context.worldData.gameObjectSpawns ~= GameObjectSpawn(90400, shrine1, mapDeadmines, fireAt.x, fireAt.y, fireAt.z);
    context.worldData.gameObjectCells[mapDeadmines][cellKeyAt(fireAt.x, fireAt.y)] ~= context.worldData.gameObjectSpawns.length - 1;
    context.worldData.gameObjectScriptNames[shrine1] = "go_fire_of_akumai";
    foreach (entry; [kelris, akumaiSnapjaw])
    {
        auto t = cast() context.worldData.creatureTemplates[creatureInnkeeper];
        t.entry = entry;
        t.npcFlags = 0;
        context.worldData.creatureTemplates[entry] = t;
    }
    context.worldData.creatureSpawns ~= CreatureSpawn(90401, kelris, mapDeadmines, kelrisAt.x, kelrisAt.y, kelrisAt.z);
    context.worldData.creatureCells[mapDeadmines][cellKeyAt(kelrisAt.x, kelrisAt.y)] ~= context.worldData.creatureSpawns.length - 1;
    context.worldData.instanceScriptNames[mapDeadmines] = "instance_blackfathom_deeps";

    const outside = Position(deadminesEntrance[0], deadminesEntrance[1], deadminesEntrance[2]);
    auto hero = loggedIn(context, db, 7, "Varian", outside, AccountLevel.administrator, raceHuman, mapEasternKingdoms, 60);
    hero.say(".worldport 36 -16 -383 61");
    hero.write(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
    hero.say(".cheat god");
    hero.read();
    auto map = context.dungeons.instanceMap(hero.session.character.instanceId);
    auto theFire = cast(GameObject) map.findObject(makeDoorGuid(shrine1, 90400));
    auto boss = cast(Creature) map.findObject(makeCreatureGuid(kelris, 90401));
    assert(theFire !is null && boss !is null && theFire.goState == 1);
    size_t snapjaws()
    {
        size_t n;
        foreach (c; map.creaturesNear(Position(-818, -160, -26), 100))
            n += c.spawn.entry == akumaiSnapjaw && c.alive;
        return n;
    }
    void run(int seconds)
    {
        foreach (_; 0 .. seconds * 4)
        {
            now += 250.msecs;
            context.update(now);
        }
    }

    hero.session.character.objects.use(theFire);
    run(5);
    assert(theFire.goState == 1 && snapjaws == 0, "not while Kelris lives");
    boss.die(map, context.unixTime);
    context.deadCreatures.creatureDied(boss);
    hero.session.character.objects.use(theFire);
    run(5);
    assert(theFire.goState == 0 && snapjaws == 3, "lit: the first wave comes");
}

/**
 * A dungeon script hears its creatures' fights, in the world: Kirtonos the Herald (here in the test
 * world's dungeon) attacked, his gate shuts; he gives up, and it opens again.
 */
unittest
{
    import dmangos.content.scholomance : gateKirtonos, kirtonos;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    const gateAt = Position(-16, -385, 61), bossAt = Position(-20, -383, 61);
    auto gate = GameObjectTemplate.init;
    gate.entry = gateKirtonos;
    gate.displayId = 411;
    gate.name = "Gate";
    gate.data[0] = 1; // open until a fight shuts it
    context.worldData.gameObjectTemplates[gateKirtonos] = gate;
    context.worldData.gameObjectSpawns ~= GameObjectSpawn(90500, gateKirtonos, mapDeadmines, gateAt.x, gateAt.y, gateAt.z);
    context.worldData.gameObjectCells[mapDeadmines][cellKeyAt(gateAt.x, gateAt.y)] ~= context.worldData.gameObjectSpawns.length - 1;
    auto t = cast() context.worldData.creatureTemplates[creatureInnkeeper];
    t.entry = kirtonos;
    t.npcFlags = 0;
    context.worldData.creatureTemplates[kirtonos] = t;
    context.worldData.creatureSpawns ~= CreatureSpawn(90501, kirtonos, mapDeadmines, bossAt.x, bossAt.y, bossAt.z);
    context.worldData.creatureCells[mapDeadmines][cellKeyAt(bossAt.x, bossAt.y)] ~= context.worldData.creatureSpawns.length - 1;
    context.worldData.instanceScriptNames[mapDeadmines] = "instance_scholomance";

    const outside = Position(deadminesEntrance[0], deadminesEntrance[1], deadminesEntrance[2]);
    auto hero = loggedIn(context, db, 7, "Varian", outside, AccountLevel.administrator, raceHuman, mapEasternKingdoms, 60);
    hero.say(".worldport 36 -16 -383 61");
    hero.write(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
    hero.read();
    auto map = context.dungeons.instanceMap(hero.session.character.instanceId);
    auto theGate = cast(GameObject) map.findObject(makeDoorGuid(gateKirtonos, 90500));
    auto boss = cast(Creature) map.findObject(makeCreatureGuid(kirtonos, 90501));
    assert(theGate !is null && boss !is null);
    boss.ai.attackedBy(hero.session.character.unit);
    assert(boss.ai.inCombat && theGate.goState == 1, "the fight shuts the gate");
    // The fight given up (as `enterEvadeMode` tells it).
    import dmangos.scripting.api : EntityRef;

    context.dungeonFight(map.instanceId, EntityRef(boss.guid), EntityRef.init);
    assert(theGate.goState == 0, "given up: open again");
}

/**
 * A raid's copy script in the real world (Molten Core's, here on the test world's dungeon): a player
 * entering is told to it; the runes doused, Majordomo and his eight guards are summoned onto the copy's
 * map (each summon told to the script as it loads), and the copy answers its creatures' questions.
 */
unittest
{
    import dmangos.scripting.api : EncounterState, EntityRef;
    import dmangos.content.moltencore;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    foreach (entry; [npcMajordomo, npcFlamewakerHealer, npcFlamewakerElite])
    {
        auto t = cast() context.worldData.creatureTemplates[creatureInnkeeper];
        t.entry = entry;
        context.worldData.creatureTemplates[entry] = t;
    }
    context.worldData.creatureScriptNames[npcMajordomo] = "boss_majordomo";
    context.worldData.instanceScriptNames[mapDeadmines] = "instance_molten_core";

    const outside = Position(deadminesEntrance[0], deadminesEntrance[1], deadminesEntrance[2]);
    auto hero = loggedIn(context, db, 7, "Varian", outside, AccountLevel.administrator, raceHuman, mapEasternKingdoms, 60);
    hero.say(".worldport 36 -16 -380 61");
    hero.write(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
    const copy = hero.session.character.instanceId;
    auto map = context.dungeons.instanceMap(copy);
    size_t count(uint entry)
    {
        size_t n;
        map.forEachObject((o) {
            if (auto c = cast(Creature) o)
                n += c.spawn.entry == entry && c.alive;
        });
        return n;
    }

    assert(count(npcMajordomo) == 0, "the runes burn");
    foreach (which; Encounter.magmadar .. Encounter.majordomo)
    {
        context.signalDungeon(copy, EntityRef.init, which, EncounterState.done);
        context.signalDungeon(copy, EntityRef.init, which, EncounterState.special);
    }
    assert(count(npcMajordomo) == 1 && count(npcFlamewakerHealer) == 4 && count(npcFlamewakerElite) == 4);
    assert(context.askDungeon(copy, EntityRef.init, Encounter.sulfuron) == EncounterState.special);
    foreach (_; 0 .. 8)
    {
        now += 250.msecs;
        context.update(now);
    }
    assert(count(npcMajordomo) == 1, "summoned once");
}

/// A creature's SEND_EVENT spell starts its event as a player's does: the event's script runs,
/// around the player it was cast at (`event_test_summon` puts a creature beside them).
unittest
{
    import dmangos.world.core.map : MapObject;
    import dmangos.world.spells : SpellInfo;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto call = SpellInfo(99_001);
    call.effect[0] = SpellEffect.sendEvent;
    call.implicitTargetA[0] = ImplicitTarget.enemy;
    call.miscValue[0] = 7777;
    context.worldData.spells.byId[99_001] = call;
    context.worldData.eventScriptNames[7777] = "event_test_summon";

    const at = Position(-8949.95f, -132.49f, 83.53f);
    auto hero = loggedIn(context, db, 7, "Varian", at, AccountLevel.player, raceHuman, mapEasternKingdoms, 10);
    hero.read();
    CreatureSpawn spawn = {guid: 90090, entry: creatureInnkeeper, map: mapEasternKingdoms, x: at.x + 2, y: at.y, z: at.z};
    auto map = context.map(mapEasternKingdoms);
    auto caller = context.creatureFactory.make(&spawn);
    map.addObject(caller);
    size_t trainers()
    {
        size_t n;
        map.forEachObject((MapObject o) {
            if (auto c = cast(Creature) o)
                if (c.template_.entry == creatureTrainer)
                    ++n;
        });
        return n;
    }
    const before = trainers();
    assert(caller.ai.castFor(99_001, hero.session.state.guid, Yes.triggered) == ActionResult.ok);
    assert(trainers() == before + 1, "the event's script ran");
}

/// A creature's script hears its aura go when it runs out (`AuraRemoved`).
unittest
{
    import dmangos.world.spells.auras : makeAura;
    import dmangos.world.core.map : MapObject;
    import dmangos.world.spells : SpellInfo;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto mark = SpellInfo(99_002);
    mark.effect[0] = SpellEffect.applyAura;
    context.worldData.spells.byId[99_002] = mark;
    context.worldData.creatureScriptNames[creatureInnkeeper] = "npc_test_aura_removed";

    const at = Position(-8949.95f, -132.49f, 83.53f);
    CreatureSpawn spawn = {guid: 90091, entry: creatureInnkeeper, map: mapEasternKingdoms, x: at.x, y: at.y, z: at.z};
    auto map = context.map(mapEasternKingdoms);
    auto marked = context.creatureFactory.make(&spawn);
    map.addObject(marked);
    size_t trainers()
    {
        size_t n;
        map.forEachObject((MapObject o) {
            if (auto c = cast(Creature) o)
                if (c.template_.entry == creatureTrainer)
                    ++n;
        });
        return n;
    }
    const before = trainers();
    bool isNew;
    marked.auras.apply(makeAura(99_002 in context.worldData.spells.byId, 7, 10, 100, No.positive, [0, 0, 0]), marked.values, isNew);
    marked.updateAuras(50);
    assert(trainers() == before, "still on");
    marked.updateAuras(100);
    assert(marked.auras.find(99_002) is null && trainers() == before + 1, "it ran out, and the script heard");
}

/// A creature's script hears the creatures its spell summons (`SpellSummoned`).
unittest
{
    import dmangos.world.core.map : MapObject;
    import dmangos.world.spells : SpellInfo;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto call = SpellInfo(99_003);
    call.effect[0] = SpellEffect.summon;
    call.implicitTargetA[0] = ImplicitTarget.caster;
    call.miscValue[0] = creatureBanker;
    context.worldData.spells.byId[99_003] = call;
    context.worldData.creatureScriptNames[creatureInnkeeper] = "npc_test_spell_summoned";

    const at = Position(-8949.95f, -132.49f, 83.53f);
    CreatureSpawn spawn = {guid: 90092, entry: creatureInnkeeper, map: mapEasternKingdoms, x: at.x, y: at.y, z: at.z};
    auto map = context.map(mapEasternKingdoms);
    auto caller = context.creatureFactory.make(&spawn);
    map.addObject(caller);
    size_t count(uint entry)
    {
        size_t n;
        map.forEachObject((MapObject o) {
            if (auto c = cast(Creature) o)
                if (c.template_.entry == entry)
                    ++n;
        });
        return n;
    }
    const bankers = count(creatureBanker);
    assert(caller.ai.castFor(99_003, caller.guid, Yes.triggered) == ActionResult.ok);
    assert(count(creatureBanker) == bankers + 2, "the spell's creature, and another as the script heard of it");
}

/// A creature's heal of a percent of its target's health (2.4.3's `SPELL_EFFECT_HEAL_PCT`: the Head of the Horseman's
/// Heal Body).
unittest
{
    import dmangos.world.spells : SpellInfo;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto mend = SpellInfo(99_004);
    mend.effect[0] = SpellEffect.healPct;
    mend.implicitTargetA[0] = ImplicitTarget.friend;
    mend.basePoints[0] = 49;
    mend.baseDice[0] = 1;
    context.worldData.spells.byId[99_004] = mend;
    const at = Position(-8949.95f, -132.49f, 83.53f);
    CreatureSpawn one = {guid: 90093, entry: creatureInnkeeper, map: mapEasternKingdoms, x: at.x, y: at.y, z: at.z};
    CreatureSpawn two = {guid: 90094, entry: creatureInnkeeper, map: mapEasternKingdoms, x: at.x + 2, y: at.y, z: at.z};
    auto map = context.map(mapEasternKingdoms);
    auto healer = context.creatureFactory.make(&one), hurt = context.creatureFactory.make(&two);
    map.addObject(healer);
    map.addObject(hurt);
    const most = hurt.values.maxHealth;
    hurt.values.setHealth(1);
    assert(healer.ai.castFor(99_004, hurt.guid, Yes.triggered) == ActionResult.ok);
    assert(hurt.values.health > most / 2 - 2 && hurt.values.health < most, "half its health back");
}

/// A creature's own periodic trigger aura casts its trigger spell at the creature each tick (here a summon of a
/// trainer); not one whose spell a module's rule leaves to a script (`pulsesOnCreature: false`).
unittest
{
    import dmangos.world.core.map : MapObject;
    import dmangos.world.spells.auras : AuraType, makeAura;
    import dmangos.world.spells : SpellInfo;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto call = SpellInfo(99_006);
    call.effect[0] = SpellEffect.summon;
    call.implicitTargetA[0] = ImplicitTarget.caster;
    call.miscValue[0] = creatureTrainer;
    context.worldData.spells.byId[99_006] = call;
    foreach (id; [99_005u, 99_007u])
    {
        auto pulse = SpellInfo(id);
        pulse.effect[0] = SpellEffect.applyAura;
        pulse.casting.applyAuraName[0] = AuraType.periodicTriggerSpell;
        pulse.casting.amplitude[0] = 1000;
        pulse.triggerSpell[0] = 99_006;
        context.worldData.spells.byId[id] = pulse;
    }
    const at = Position(-8949.95f, -132.49f, 83.53f);
    CreatureSpawn spawn = {guid: 90095, entry: creatureInnkeeper, map: mapEasternKingdoms, x: at.x, y: at.y, z: at.z};
    auto map = context.map(mapEasternKingdoms);
    auto pulsing = context.creatureFactory.make(&spawn);
    map.addObject(pulsing);
    size_t trainers()
    {
        size_t n;
        map.forEachObject((MapObject o) {
            if (auto c = cast(Creature) o)
                if (c.template_.entry == creatureTrainer)
                    ++n;
        });
        return n;
    }
    const before = trainers();
    bool isNew;
    foreach (id; [99_007u, 99_005u])
        pulsing.auras.apply(makeAura(id in context.worldData.spells.byId, pulsing.guid, 10, 10_000, Yes.positive,
            [0, 0, 0]), pulsing.values, isNew);
    pulsing.updateAuras(1000);
    assert(trainers() == before + 1, "one tick of the pulsing aura, none of the other");
}

/// A creature's spell at a destination about it at random (2.4.3's `TARGET_LOCATION_CASTER_RANDOM_CIRCUMFERENCE`,
/// 73): a trigger missile's summon comes at the effect's radius from it.
unittest
{
    import std.math : abs, sqrt;
    import dmangos.bytes : floatBits;
    import dmangos.dbc : buildDbc;
    import dmangos.world.core.map : MapObject;
    import dmangos.world.data.clientdata : spellRadiusFormat;
    import dmangos.world.spells : SpellInfo;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    context.editClientData.spellRadii = typeof(context.editClientData.spellRadii).parse(buildDbc(spellRadiusFormat,
        [[1u, floatBits(8), 0, 0]]), "SpellRadius.dbc");
    auto call = SpellInfo(99_008);
    call.effect[0] = SpellEffect.summon;
    call.miscValue[0] = creatureTrainer;
    context.worldData.spells.byId[99_008] = call;
    auto missile = SpellInfo(99_009);
    missile.effect[0] = SpellEffect.triggerMissile;
    missile.implicitTargetA[0] = ImplicitTarget.locationCasterDest;
    missile.casting.implicitTargetB[0] = cast(ImplicitTarget) 73;
    missile.casting.radiusIndex[0] = 1;
    missile.triggerSpell[0] = 99_008;
    context.worldData.spells.byId[99_009] = missile;
    const at = Position(-8949.95f, -132.49f, 83.53f);
    CreatureSpawn spawn = {guid: 90096, entry: creatureInnkeeper, map: mapEasternKingdoms, x: at.x, y: at.y, z: at.z};
    auto map = context.map(mapEasternKingdoms);
    auto sower = context.creatureFactory.make(&spawn);
    map.addObject(sower);
    assert(sower.ai.castFor(99_009, sower.guid, Yes.triggered) == ActionResult.ok);
    Creature sown;
    map.forEachObject((MapObject o) {
        if (auto c = cast(Creature) o)
            if (c.template_.entry == creatureTrainer)
                sown = c;
    });
    assert(sown !is null, "the missile's summon");
    const yards = sqrt((sown.position.x - at.x) ^^ 2 + (sown.position.y - at.y) ^^ 2);
    assert(abs(yards - 8) < 0.5f, "at the radius from it");
}

/// A step's claim that committed though its answer was lost (and the retry could not reconnect) is read back, not
/// abandoned: its quest credit reaches the player, once, and the run goes on to its next step.
unittest
{
    import core.time : msecs, seconds;
    import std.algorithm.searching : canFind;
    import std.typecons : AutoImplement;
    import dmangos.mysql : DatabaseException;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.data.database : OutdoorQuestUpdate, OutdoorScriptCheckpoint, OutdoorSummonRequest,
        OutdoorWorldState, QuestActorCheckpoint, WorldDatabase;
    import dmangos.world.creatures.dbscripts : DbScriptStep, DbScriptType, ScriptCommand;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.character.quests : Quest, QuestState;

    static abstract class AnswerLost : WorldDatabase
    {
        WorldDatabase inner;
        bool loseNext;
        int claims;

        this(WorldDatabase inner) { this.inner = inner; }

        override bool advanceOutdoorScript(uint realm, ushort origin, ulong sequence, uint cursor, bool finished,
            const(OutdoorQuestUpdate)[] updates, const(QuestActorCheckpoint)[] summons,
            const(OutdoorScriptCheckpoint)[] relays, const(OutdoorSummonRequest)[] forwards,
            const(OutdoorWorldState)[] worldStates, const(ScriptQuestCredit)[] credits)
        {
            const advanced = inner.advanceOutdoorScript(realm, origin, sequence, cursor, finished, updates, summons,
                relays, forwards, worldStates, credits);
            claims += advanced;
            if (loseNext && updates.length)
            {
                loseNext = false;
                throw new DatabaseException("the COMMIT's answer was lost, and so was the connection");
            }
            return advanced;
        }
    }
    enum string forward(C, alias method) = "return inner." ~ __traits(identifier, method) ~ "(args);";
    alias Flaky = AutoImplement!(AnswerLost, forward);

    enum uint relay = 520, questId = 9410;
    auto db = newDatabase();
    auto now = MonoTime.currTime;
    auto context = newCreationContext(db, (ref config) { config.cluster.nodeId = 1; });
    context.clock = () => now;
    Quest q = {id: questId, method: 2, maxLevel: 60, title: "Witness", specialFlags: 0x02};
    context.worldData.quests.quests[questId] = q;
    with (context.worldData.dbScripts)
    {
        add(DbScriptType.relay, DbScriptStep(relay, 1000, 1, ScriptCommand.questExplored, questId));
        add(DbScriptType.relay, DbScriptStep(relay, 3000, 0, ScriptCommand.emote, 5));
    }
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
    auto map = context.map(0);
    auto keeper = cast(Creature) map.findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
    anduin.session.character.quests.add(context.worldData.quests.quests[questId]);
    anduin.read();
    auto flaky = new Flaky(db);
    flaky.loseNext = true;
    context.database = flaky;

    assert(context.startScript(DbScriptType.relay, relay, map, keeper.guid, anduin.session.state.guid));
    context.dbScripts.updateScripts(0);
    assert(db.loadOutdoorScripts(context.config.realmId).length == 1, "tracked outdoors");
    context.dbScripts.updateScripts(1000); // claimed and committed, but the answer is lost
    const me = cast(PlayerState) anduin.session.state;
    assert(flaky.claims == 1 && me.questStatus[questId].status != QuestState.complete, "not applied yet");
    now += 2.seconds; // past the retry's second, whatever part of a second the clock had begun on
    context.dbScripts.updateScripts(0); // read back: the step is this run's
    assert(me.questStatus[questId].status == QuestState.complete, "the committed credit reaches the player");
    assert(flaky.claims == 1, "not claimed twice");
    assert(context.dbScripts.runningScripts == 1, "the run goes on");
    anduin.read();
    context.dbScripts.updateScripts(2000);
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_EMOTE), "its next step runs");
    assert(context.dbScripts.runningScripts == 0 && db.loadOutdoorScripts(context.config.realmId).length == 0);
}

// ---------------------------------------------------------------------------
// The raids' auras in a gateway player's checkpoint (`SpellRule.keptThroughCrash`; `dmangos.world.spells.aurahandlers`)
// ---------------------------------------------------------------------------

/**
 * Sapphiron's freeze comes back from a gateway player's checkpoint with the time it had, however long the crash's
 * outage: his air phase does not count it either, and his breath must find the frozen still frozen. Life Drain loses
 * the outage, as Chromaggus's afflictions do.
 */
unittest
{
    import core.time : MonoTime, seconds;
    import dmangos.bytes : ByteReader;
    import dmangos.cluster.protocol : SimulationOwner;
    import dmangos.content.naxxramas_frostwyrm : Sapphiron;
    import dmangos.world.spells.auras : makeAura;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.spells.ids : AuraType, SpellEffect;
    import dmangos.world.tests.testclient;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    foreach (spell; [Sapphiron.icebolt, Sapphiron.iceboltImmunity, Sapphiron.lifeDrain])
    {
        context.worldData.spells.byId[spell] = testSpell(spell, SpellEffect.applyAura, 6, 0);
        context.worldData.spells.edit(spell).casting.applyAuraName[0] = spell == Sapphiron.icebolt
            ? AuraType.modStun : spell == Sapphiron.lifeDrain ? AuraType.periodicLeech : AuraType.schoolImmunity;
    }
    auto client = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    auto session = client.session.character;
    client.session.gatewayHome = SimulationOwner(4, 1);
    const sapphiron = 0xF130_0000_0000_0100UL | (ulong(15_989) << 24);
    session.auras.add(makeAura(context.worldData.spells.spell(Sapphiron.icebolt), sapphiron, 63, 25_000, No.positive, [0, 0, 0]));
    session.auras.add(makeAura(context.worldData.spells.spell(Sapphiron.iceboltImmunity), 7, 60, 27_000, Yes.positive, [127, 0, 0]));
    session.auras.add(makeAura(context.worldData.spells.spell(Sapphiron.lifeDrain), sapphiron, 63, 12_000, No.positive, [100, 0, 0]));
    assert(db.loadPlayerSummons(7).length, "the freeze was not checkpointed as it came");
    const saved = session.auras.encounterAuraRecoveryState();
    foreach (spell; [Sapphiron.icebolt, Sapphiron.iceboltImmunity, Sapphiron.lifeDrain])
        session.auras.removeAura(session.state.auras.find(spell));

    // The worker is lost; the player comes back thirty seconds on (longer than any of the three lasts).
    now += 30.seconds;
    auto state = ByteReader(saved);
    session.auras.restoreEncounterAuraRecovery(state);
    auto freeze = session.state.auras.find(Sapphiron.icebolt), immunity = session.state.auras.find(
        Sapphiron.iceboltImmunity);
    assert(freeze !is null && freeze.duration == 25_000 && freeze.caster == sapphiron,
        "the frozen player came back thawed: the outage counted against the freeze");
    assert(immunity !is null && immunity.duration == 27_000, "the frozen player lost the immunity");
    assert(session.state.auras.find(Sapphiron.lifeDrain) is null, "Life Drain outlasted its time");
}

/**
 * Kel'Thuzad's Frost Blast and Detonate Mana come back from a gateway player's checkpoint with the time they had, their
 * next ticks too: his fight's timers do not count a crash's outage, and neither do they.
 */
unittest
{
    import core.time : MonoTime, seconds;
    import dmangos.bytes : ByteReader;
    import dmangos.cluster.protocol : SimulationOwner;
    import dmangos.content.naxxramas_frostwyrm : Kelthuzad;
    import dmangos.world.spells.auras : makeAura;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.spells.ids : AuraType, SpellEffect;
    import dmangos.world.tests.testclient;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    foreach (id; [Kelthuzad.frostBlast, Kelthuzad.manaDetonation])
    {
        context.worldData.spells.byId[id] = testSpell(id, SpellEffect.applyAura, 6, 0);
        context.worldData.spells.edit(id).casting.applyAuraName[0] = AuraType.dummy;
    }
    auto client = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    auto session = client.session.character;
    client.session.gatewayHome = SimulationOwner(4, 1);
    const kelthuzad = 0xF130_0000_0000_0100UL | (ulong(15_990) << 24);
    session.auras.add(makeAura(context.worldData.spells.spell(Kelthuzad.frostBlast), kelthuzad, 63, 4_000, No.positive, [0, 0, 0]));
    session.auras.add(makeAura(context.worldData.spells.spell(Kelthuzad.manaDetonation), kelthuzad, 63, 5_000, No.positive,
        [0, 0, 0]));
    assert(db.loadPlayerSummons(7).length, "the blast was not checkpointed as it came");
    const saved = session.auras.encounterAuraRecoveryState();
    foreach (id; [Kelthuzad.frostBlast, Kelthuzad.manaDetonation])
        session.auras.removeAura(session.state.auras.find(id));

    now += 10.seconds; // the worker is lost; the player comes back ten seconds on (longer than either lasts)
    auto state = ByteReader(saved);
    session.auras.restoreEncounterAuraRecovery(state);
    auto blast = session.state.auras.find(Kelthuzad.frostBlast);
    auto detonate = session.state.auras.find(Kelthuzad.manaDetonation);
    assert(blast !is null && blast.duration == 4_000 && blast.caster == kelthuzad,
        "the Frost Blast came back gone or short: the outage counted against it");
    assert(detonate !is null && detonate.duration == 5_000, "the Detonate Mana came back gone or short");
}

/**
 * The Four Horsemen's marks come back from a gateway player's checkpoint with their stacks: each mark is saved as it
 * stacks, and the outage counts against its time, as against Life Drain's.
 */
unittest
{
    import core.time : MonoTime, seconds;
    import dmangos.bytes : ByteReader;
    import dmangos.cluster.protocol : SimulationOwner;
    import dmangos.content.naxxramas_quarters : markOfKorthazz;
    import dmangos.world.spells.auras : makeAura;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.spells.ids : AuraType, SpellEffect;
    import dmangos.world.tests.testclient;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    context.worldData.spells.byId[markOfKorthazz] = testSpell(markOfKorthazz, SpellEffect.applyAura, 6, 0);
    context.worldData.spells.edit(markOfKorthazz).casting.applyAuraName[0] = AuraType.dummy;
    context.worldData.spells.edit(markOfKorthazz).casting.stackAmount = 99;
    auto client = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    auto session = client.session.character;
    client.session.gatewayHome = SimulationOwner(4, 1);
    const thane = 0xF130_0000_0000_0100UL | (ulong(16_064) << 24);
    foreach (_; 0 .. 3)
        session.auras.add(makeAura(context.worldData.spells.spell(markOfKorthazz), thane, 63, 75_000, No.positive, [0, 0, 0]));
    assert(session.state.auras.find(markOfKorthazz).stacks == 3);
    assert(db.loadPlayerSummons(7).length, "the mark was not checkpointed as it stacked");
    const saved = session.auras.encounterAuraRecoveryState();
    session.auras.removeAura(session.state.auras.find(markOfKorthazz));

    now += 10.seconds; // the worker is lost; the player comes back ten seconds on
    auto state = ByteReader(saved);
    session.auras.restoreEncounterAuraRecovery(state);
    auto mark = session.state.auras.find(markOfKorthazz);
    assert(mark !is null && mark.stacks == 3 && mark.caster == thane, "the marks did not come back with their stacks");
    assert(mark.duration <= 65_000 && mark.duration > 64_000, "the outage did not count against the mark");
}

// What a script makes of a death is written as a checkpoint (the death itself is already queued), and only what
// changed is written.
unittest
{
    static import dmangos.content.deadmines;
    import dmangos.scripting.api : CreatureDied, EntityRef;
    import dmangos.scripting.registry : ScriptRuntime;
    import dmangos.content.deadmines : rhahkZor;
    import dmangos.world.data.database : InstanceChestRecord;
    import dmangos.world.instances.scripthost : InstanceScript;
    import dmangos.world.objects : HighGuid, makeGuid;

    bool[] checkpoints;
    auto script = InstanceScript.make(ScriptRuntime.of!(dmangos.content.deadmines)(), "instance_deadmines", 1, 36,
        null, (string, bool checkpoint, const(InstanceChestRecord)[]) { checkpoints ~= checkpoint; },
        (MigrantKind, uint) => EntityRef.init,
        (uint) => false);
    const guard = EntityRef(makeGuid(HighGuid.unit, rhahkZor, 90002));
    script.raiseCheckpointed(CreatureDied(guard, EntityRef.init, false));
    assert(checkpoints == [true], "Rhahk'Zor's death settled with its door");
    script.raiseCheckpointed(CreatureDied(guard, EntityRef.init, false));
    assert(checkpoints == [true], "nothing changed: nothing written");
    script.raise(CreatureDied(EntityRef(makeGuid(HighGuid.unit, 4417, 90003)), EntityRef.init, false));
    assert(checkpoints == [true]);

    // Progress is a checkpoint of itself, from an event that asks for none and a script that does not either.
    checkpoints = null;
    script = InstanceScript.make(ScriptRuntime.of!(dmangos.content.deadmines)(), "instance_deadmines", 2, 36,
        null, (string, bool checkpoint, const(InstanceChestRecord)[]) { checkpoints ~= checkpoint; },
        (MigrantKind, uint) => EntityRef.init,
        (uint) => false);
    script.raise(CreatureDied(guard, EntityRef.init, false));
    assert(checkpoints == [true], "the script's progress was not checkpointed");
}

// (here, not beside `progressOf`: types of `dmangos.scripting` itself are the engine's, and no progress)
unittest // progress: what a checkpoint is asked for, and what it is not
{
    import core.time : seconds;
    import dmangos.scripting.api : EntityRef;
    import dmangos.scripting.schedule : Schedule;
    import dmangos.scripting.state : clock, progressOf, transient;

    enum Fight : ubyte { notStarted, inProgress, done }
    enum Step { wave }
    static struct Rift { ubyte sent; @clock int nextMs; EntityRef keeper; }
    static struct Copy
    {
        Fight[2] fights;
        bool opened;
        Rift[] rifts;
        Schedule!Step steps;
        EntityRef boss;
        EntityRef[] guards;
        float angle = 0;
        @clock int leftMs;
        @transient uint seen;
    }
    Copy c;
    auto was = progressOf(c);
    bool moved()
    {
        const now = progressOf(c);
        scope (exit) was = now;
        return now != was;
    }
    c.steps.after(Step.wave, 5.seconds);
    c.boss = EntityRef(7);
    c.guards ~= EntityRef(8);
    c.angle = 2;
    c.leftMs = 900;
    c.seen = 3;
    assert(!moved(), "who is there, a timer or a cache is no progress");
    c.fights[1] = Fight.inProgress;
    assert(moved());
    c.fights[0] = Fight.inProgress;
    c.fights[1] = Fight.notStarted;
    assert(moved(), "which of two fights counts");
    c.opened = true;
    assert(moved());
    c.rifts ~= Rift(0, 100);
    assert(moved());
    c.rifts[0].nextMs = 50;
    assert(!moved());
    ++c.rifts[0].sent;
    assert(moved());
}
