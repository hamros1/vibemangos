/**
 * The tests of the world context: start-up, the tick, sessions, scripts' hosts and the cluster's hand-offs. Moved out of `dmangos.world.core.context`, which keeps the code.
 */
module dmangos.world.tests.contexttests;

version (unittest):

import std.typecons : Flag, No, Yes;
import dmangos.cluster.protocol : PartyQuest;
import dmangos.bytes : ByteReader, ByteWriter;
import dmangos.cluster.services : ServiceHost, ServiceKind;
import dmangos.world.core.worldenvironment : WorldEnvironment;
import dmangos.world.core.idsource : IdSource;
import dmangos.world.core.scriptworld : ScriptWorld;
import dmangos.world.core.writebehind : Writer;
import dmangos.clientversion : isTbc, isWotlk;
import dmangos.protocol.packet : Packet;
import dmangos.scripting.api : Spawned;
import dmangos.world.character.corpse : Corpse;
import dmangos.world.cluster.hooks : ClusterHooks;
import dmangos.world.cluster.servicecheckpoint : RealmServiceCheckpoint;
import dmangos.world.core.remoteplayers : RemotePlayers;
import dmangos.world.core.scriptcredits : ScriptCredits;
import dmangos.world.core.sessions : Sessions;
import dmangos.world.core.spawner : Spawner;
import dmangos.world.creatures.creature : virtualItemOf;
import dmangos.world.creatures.factory : CreatureFactory;
import dmangos.world.data.database : ArenaForfeitRecord, MailItem;
import dmangos.world.data.scriptlookup : ScriptLookup;
import dmangos.world.data.worldconditions : WorldConditions;
import dmangos.world.data.worlddata : SpawnDataTemplate;
import dmangos.world.gm.ticketdesk : TicketDesk;
import dmangos.world.instances.battleground : Side;
import dmangos.world.objects : isPlayerGuid;
import dmangos.world.objects.factory : GameObjectFactory;
import dmangos.world.objects.spawnindex : SpawnIndex;
import dmangos.world.objects.traps : Traps;
import dmangos.world.social.arenaresults : ArenaResults;
import dmangos.world.spells.summons : Summons;
import core.time : Duration, minutes, MonoTime, msecs, seconds;
import std.path : buildPath;
import std.random : Random, unpredictableSeed;
import std.typecons : Nullable, Tuple;
import dmangos.auth.accounts : AccountLevel;
import dmangos.auth.database : LoginDatabase, MemoryLoginDatabase;
import dmangos.cluster.ownership : IdCounters, IdKind, IdPool;
import dmangos.cluster.protocol : PresenceEntry;
import dmangos.world.session.whisper : WhisperFrom;
import dmangos.cluster.regions : Region, RegionState;
import dmangos.world.creatures.creature : Creature, CreatureParts, CreatureSpawn, CreatureTemplate, Npc, NpcStandIn, TempSpawn, TempSpawnType, VirtualItem;
import dmangos.world.objects.gameobject : GameObject, GameObjectSpawn, GameObjectTemplate, GameObjectType, GoLootState;
import dmangos.world.objects.pools : GameObjectPools;
import dmangos.world.social.auctionhouse;
import dmangos.world.data.database : MailRecord;
import dmangos.world.objects.movement : Position;
import dmangos.world.cluster.migration : Migrant, MigrantKind, encodeBundle;
import dmangos.world.cluster.replication : Replica, Replicator;
import dmangos.world.social.channel : ChannelSettings;
import dmangos.world.core.grid : cellKeyAt;
import dmangos.world.social.channelservice : channelCommand, ChannelCall, ChannelOp, ChannelService, ChannelsHost;
import dmangos.world.instances.battleground : Battlegrounds;
import dmangos.world.events.gameevents : GameEvents, scheduleFor;
import dmangos.world.creatures.linking : CreatureLink, inLinkRange, LinkFlag;
import dmangos.world.creatures.ai : LinkEvent;
import dmangos.world.objects : HighGuid, highGuidOf, makeGuid, temporaryCounterStart, UpdateValues;
import dmangos.world.combat.unit : UnitKind, UnitRef;
import dmangos.world.instances.bgqueue : battlegroundOfMap, BattlegroundQueue, BattlegroundQueueHost;
import dmangos.world.events.scourge : InvasionHost, InvasionState;
import dmangos.world.events.wareffort : WarEffort, WarEffortHost;
import dmangos.world.events.worldpvp : WorldPvp, WorldPvpFollower, WorldPvpHost;
import dmangos.cluster.protocol : ChannelCommand;
import dmangos.world.session.opcodes : ChatType, Language, Opcode;
import dmangos.world.core.map : GameObjectOnMap, Map, MapDirectory;
import dmangos.world.creatures.lore : CreatureLore;
import dmangos.world.core.mapworld : MapWorld;
import dmangos.world.creatures.npcdata : BroadcastText;
import dmangos.world.spells : SpellInfo;
import dmangos.scripting.api : ActionResult, EntityRef, GameObjectHost, Location, QuestProgress, Waypoint;
import dmangos.scripting.registry : ScriptHandle, ScriptKind, ScriptRuntime;
import dmangos.content : scriptModules;
import dmangos.world.instances.scripthost : InstanceScript;
import dmangos.world.social.guild : Guilds, Guild, GuildRight;
import dmangos.world.character.store : DeleteOptions, GuidCounters;
import dmangos.world.objects.transports : ShipObject, mapAt, transportClock;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.core.config : WorldConfig;
import dmangos.world.data.database : DungeonFightCheckpoint, InstanceChestRecord, InstanceCorpseRecord, PickpocketRecord,
    QuestActorCheckpoint, WorldDatabase;
import dmangos.world.creatures.pools : CreaturePools;
import dmangos.vmap.gameobjectmodels : GameObjectModels;
import dmangos.world.objects.collision : GameObjectCollision;
import dmangos.world.objects.elevators : ElevatorPath;
import dmangos.vmap.maptree : ModelCache;
import dmangos.world.core.terrain : Terrain;
import dmangos.world.social.group : GroupDirectory, Groups, memberStatus, MemberStatus;
import dmangos.world.social.groupservice : groupCommand, GroupOp, GroupService;
import dmangos.cluster.protocol : AreaDamage, CreatureLoan, CreatureSwing, GameObjectSpell, GmRemote, GroupCommand, GroupLootRoll,
    KillShare, LootCoinShare, PartyHeal, PeriodicResult, QuestLootCheck, ScriptSignal, SwingRetaliation;
import dmangos.world.character.loot : Loot, LootItem, maxLootItems;
import dmangos.world.core.map : Inhabitant, MapObject, MapSettings, VisibilityFacts;
import dmangos.world.core.online : OnlinePlayer;
import dmangos.world.character : Character, PlayerDirectory;
import dmangos.world.character.player : PlayerState;
import dmangos.world.character.playercreate : CreationSettings;
import dmangos.world.spells.ids : ImplicitTarget, SpellEffect, noEffect;
import dmangos.world.data.worlddata : EventCreature, EventMail, PoolMember, Ship, SpawnGroupCondition, SpellListEntry, WorldData;
import dmangos.world.core.context;

unittest
{
    InstanceEntry[] recent = [InstanceEntry(11, 1000), InstanceEntry(12, 1100), InstanceEntry(13, 1200),
        InstanceEntry(14, 1300)];
    assert(!tooManyInstances(recent, 0), "a fifth");
    recent ~= InstanceEntry(15, 1400);
    assert(tooManyInstances(recent, 0) && tooManyInstances(recent, 16), "a sixth new copy within the hour");
    assert(!tooManyInstances(recent, 12), "back into one of the five");
    assert(withinTheHour(recent, 4600).length == 4 && !tooManyInstances(withinTheHour(recent, 4600), 0),
        "the first an hour old: room for another");
}

/// A signal sent before another but come after it is applied too; each once.
unittest
{
    SignalsSeen seen;
    assert(seen.first(5) && seen.first(4) && !seen.first(5) && !seen.first(4) && seen.first(6));
    foreach (n; 10UL .. 10 + SignalsSeen.window + 2)
        seen.first(n);
    assert(!seen.first(4) && seen.above.length <= SignalsSeen.window && !seen.first(11));
}

/// A scripted world-state gate can spawn and remove an eligible creature in a cell that is already loaded.
unittest
{
    import dmangos.world.data.conditions : Condition, Conditions, ConditionType;
    import dmangos.world.tests.testclient : newCreationContext, newDatabase;

    auto context = newCreationContext(newDatabase());
    const ref spawn = context.worldData.creatureSpawns[0];
    const home = cellKeyAt(spawn.x, spawn.y);
    const guid = makeGuid(HighGuid.unit, spawn.entry, spawn.guid);
    enum uint condition = 88, flag = 99;
    context.worldData.npcs.conditions = new Conditions([Condition(condition, ConditionType.worldState, flag, 1, 1)]);
    context.worldData.conditionalSpawns[spawn.map] = WorldData.ConditionalSpawns([0], null);
    context.worldData.spawnConditions[0][spawn.guid] = SpawnGroupCondition(condition);
    auto where = context.map(spawn.map);
    where.loadCell(home);
    assert(where.creatureAt(guid) is null);
    where.scriptedWorldStates[flag] = 1;
    context.dungeons.refreshConditionalSpawns();
    auto shown = where.creatureAt(guid);
    assert(shown !is null);
    context.dungeons.refreshConditionalSpawns();
    assert(where.creatureAt(guid) is shown);
    where.scriptedWorldStates[flag] = 0;
    context.dungeons.refreshConditionalSpawns();
    assert(where.creatureAt(guid) is null);
}

/// NPC services across nodes: a replica of a creature is served through a stand-in.
unittest
{
    import dmangos.world.creatures.creature : CreatureParts, CreatureTemplate;
    import dmangos.world.cluster.replication : encodeState, Replica;
    import dmangos.world.tests.testclient : newContext, newDatabase;
    import dmangos.world.tests.testdata : testClientData;
    import dmangos.world.objects.updatefields : UNIT_NPC_FLAGS;

    auto context = newContext(newDatabase());
    auto vendor = new CreatureTemplate;
    vendor.entry = 2046;
    vendor.minLevel = vendor.maxLevel = 10;
    vendor.modelId1 = 1;
    vendor.npcFlags = 4 | 4096; // vendor, repairs
    context.worldData.creatureTemplates[2046] = *vendor;
    auto spawn = CreatureSpawn(80339, 2046, 0, -9464, 88, 58, 0);
    CreatureParts parts;
    auto actual = new Creature(spawn, (2046 in context.worldData.creatureTemplates), 1, 10, parts, testClientData());

    auto replica = new Replica(actual.guid, 2, encodeState(actual, 0));
    auto npc = context.npcFor(replica);
    assert(npc !is null && npc.npcTemplate.entry == 2046 && npc.spawnId == 80339);
    assert(npc.npcValues.get!UNIT_NPC_FLAGS == (4 | 4096) && npc.position == actual.position);
    assert(context.npcFor(replica) is npc, "one stand-in per creature: its vendor stock lasts");
    assert(context.npcFor(actual) is actual && context.npcFor(null) is null);
}

// Game events: a creature of an event is away while it is off, comes when it starts, and goes when it ends.
unittest
{
    import dmangos.world.events.gameevents : GameEvent, ScheduleType;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    context.worldData.creatureGameEvents[innkeeperSpawn] = 5;
    const now = context.unixTime;
    context.calendar.gameEvents.events[5] = GameEvent(5, ScheduleType.date, now + 3600, now + 7200, 1440, 60, 0, "test");
    context.calendar.updateGameEvents(context.clock(), Yes.ignoreThrottle);
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    anduin.read();
    const guid = makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn);
    assert(context.map(0).findObject(guid) is null, "its event has not started");

    context.calendar.gameEvents.events[5].start = now - 60; // it is on now
    context.calendar.updateGameEvents(context.clock(), Yes.ignoreThrottle);
    assert(context.calendar.gameEvents.isActive(5) && context.map(0).findObject(guid) !is null, "it came with its event");

    context.calendar.gameEvents.events[5].end = now - 1; // and over
    context.calendar.updateGameEvents(context.clock(), Yes.ignoreThrottle);
    assert(context.map(0).findObject(guid) is null, "it went when the event ended");
}

// Linked creatures: a pack's follower follows its master, and joins the fight when the master is attacked.
unittest
{
    import core.time : msecs, MonoTime;
    import dmangos.world.creatures.linking : LinkFlag;
    import dmangos.world.creatures.motion : FollowMovement;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.packets : ClientGuid;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    context.worldData.creatureLinks.addGuid(bankerSpawn, innkeeperSpawn, LinkFlag.aggroOnAggro | LinkFlag.follow);
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f)); // facing the innkeeper
    anduin.read();
    now += 100.msecs;
    context.update(now);
    auto m = context.map(0);
    auto innkeeper = cast(Creature) m.findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
    auto banker = cast(Creature) m.findObject(makeGuid(HighGuid.unit, creatureBanker, bankerSpawn));
    assert(innkeeper !is null && banker !is null);
    auto follower = cast(FollowMovement) banker.generator;
    assert(follower !is null && follower.leader == innkeeper.guid, "the follower follows its master");

    anduin.write(Opcode.CMSG_ATTACKSWING, ClientGuid(innkeeper.guid));
    foreach (_; 0 .. 20)
    {
        now += 2000.msecs;
        anduin.session.update(2000.msecs);
        if (innkeeper.ai.inCombat)
            break;
    }
    assert(innkeeper.ai.inCombat && banker.ai.inCombat, "attacking the master brings in its pack");
}

// A formation: its leader walks the formation's path, the others take their places behind it.
unittest
{
    import core.time : msecs, MonoTime;
    import std.math : isClose, PI;
    import dmangos.world.creatures.linking : Formation;
    import dmangos.world.creatures.motion : FollowMovement, WaypointMovement, WaypointNode;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    context.worldData.formations[1] = Formation(1, 3, 77, 2); // single file, 3 yards apart, path 77
    context.worldData.formationSlots[innkeeperSpawn] = [1, 0];
    context.worldData.formationSlots[bankerSpawn] = [1, 1];
    context.worldData.waypoints.addPathNode(77, WaypointNode(1, -8951, -130, 83.5f));
    context.worldData.waypoints.addPathNode(77, WaypointNode(2, -8960, -130, 83.5f));
    context.worldData.waypoints.finish();
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    anduin.read();
    now += 100.msecs;
    context.update(now);
    auto m = context.map(0);
    auto leader = cast(Creature) m.findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
    auto member = cast(Creature) m.findObject(makeGuid(HighGuid.unit, creatureBanker, bankerSpawn));
    assert(cast(WaypointMovement) leader.generator !is null, "the leader walks the path");
    auto place = cast(FollowMovement) member.generator;
    assert(place !is null && place.leader == leader.guid && isClose(place.distance, 3) && isClose(place.angle, PI),
        "the member follows three yards behind");
}

// A script's movement step (a path by id, of `waypoint_path`) starts the creature walking it at once.
unittest
{
    import core.time : msecs, MonoTime;
    import dmangos.world.creatures.dbscripts : DbScriptStep, DbScriptType, ScriptCommand;
    import dmangos.world.creatures.motion : MotionType, WaypointMovement, WaypointNode;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    enum uint relay = 540;
    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    context.worldData.waypoints.addPathNode(78, WaypointNode(1, -8951, -130, 83.5f));
    context.worldData.waypoints.addPathNode(78, WaypointNode(2, -8960, -130, 83.5f));
    context.worldData.waypoints.finish();
    DbScriptStep walk = DbScriptStep(relay, 0, 0, ScriptCommand.movement, MotionType.waypoint);
    walk.datalong2 = 78;
    walk.datalong3 = 2; // of `waypoint_path`
    context.worldData.dbScripts.add(DbScriptType.relay, walk);
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    anduin.read();
    now += 100.msecs;
    context.update(now);
    auto m = context.map(0);
    auto keeper = cast(Creature) m.findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
    assert(keeper !is null && keeper.spline.finalized);
    assert(context.startScript(DbScriptType.relay, relay, m, keeper.guid, 0));
    context.dbScripts.updateScripts(0);
    assert(cast(WaypointMovement) keeper.generator !is null, "it walks the path");
    assert(!keeper.spline.finalized, "and is on its way at once");
}

// A pack member linked to come back when its master dies does: dead before it, it respawns as the master falls.
unittest
{
    import core.time : msecs, MonoTime;
    import dmangos.world.creatures.linking : LinkFlag;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields : UNIT_FIELD_HEALTH;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    context.worldData.creatureLinks.addGuid(bankerSpawn, innkeeperSpawn, LinkFlag.respawnOnDeath);
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    anduin.read();
    now += 100.msecs;
    context.update(now);
    auto m = context.map(0);
    const bankerGuid = makeGuid(HighGuid.unit, creatureBanker, bankerSpawn);
    auto innkeeper = cast(Creature) m.findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
    auto banker = cast(Creature) m.findObject(bankerGuid);
    void kill(Creature c)
    {
        c.values.setHealth(0u);
        m.creatureDeath(c);
    }
    kill(banker);
    assert(!banker.alive);
    kill(innkeeper);
    now += 1100.msecs;
    context.update(now);
    auto back = cast(Creature) m.findObject(bankerGuid);
    assert(back !is null && back.alive, "the banker came back as the innkeeper fell");
}

// Game events change creatures (`game_event_creature_data`): while one is on, its spawn is made with the event's
// model; when it ends, the creature is made again as it was.
unittest
{
    import dmangos.world.events.gameevents : GameEvent, ScheduleType;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields : UNIT_FIELD_DISPLAYID;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    context.worldData.eventCreatures[bankerSpawn] = [EventCreature(6, 0, 4242, 0, 0)];
    const now = context.unixTime;
    context.calendar.gameEvents.events[6] = GameEvent(6, ScheduleType.date, now + 3600, now + 7200, 1440, 60, 0, "test");
    context.calendar.updateGameEvents(context.clock(), Yes.ignoreThrottle);
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    anduin.read();
    const guid = makeGuid(HighGuid.unit, creatureBanker, bankerSpawn);
    auto m = context.map(0);
    const usual = (cast(Creature) m.findObject(guid)).values.get!UNIT_FIELD_DISPLAYID;
    assert(usual != 4242);

    context.calendar.gameEvents.events[6].start = now - 60;
    context.calendar.updateGameEvents(context.clock(), Yes.ignoreThrottle);
    auto dressed = cast(Creature) m.findObject(guid);
    assert(dressed.values.get!UNIT_FIELD_DISPLAYID == 4242 && dressed.eventShape == 6, "the event's model");

    context.calendar.gameEvents.events[6].end = now - 1;
    context.calendar.updateGameEvents(context.clock(), Yes.ignoreThrottle);
    auto plain = cast(Creature) m.findObject(guid);
    assert(plain !is dressed && plain.eventShape == 0 && plain.values.get!UNIT_FIELD_DISPLAYID != 4242, "as it was");
}

// A pack member linked to go with its master goes when its master is made to go.
unittest
{
    import core.time : msecs, MonoTime;
    import dmangos.world.creatures.linking : LinkFlag;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    context.worldData.creatureLinks.addGuid(bankerSpawn, innkeeperSpawn, LinkFlag.despawnOnDespawn);
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    anduin.read();
    now += 100.msecs;
    context.update(now);
    auto m = context.map(0);
    const keeperGuid = makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn);
    const bankerGuid = makeGuid(HighGuid.unit, creatureBanker, bankerSpawn);
    (cast(Creature) m.findObject(keeperGuid)).ai.despawnFor(0);
    now += 100.msecs;
    m.update(100.msecs);
    m.update(100.msecs);
    assert(m.findObject(keeperGuid) is null, "the master gone");
    assert(m.findObject(bankerGuid) is null, "its slave with it");
}

// A game event's letters: sent as it starts to the characters of its races, once; a restart with it on sends none.
unittest
{
    import dmangos.world.events.gameevents : GameEvent, ScheduleType;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.testclient;
    import dmangos.world.data.worlddata : EventMail;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    const now = context.unixTime;
    context.calendar.gameEvents.events[5] = GameEvent(5, ScheduleType.date, now + 3600, now + 7200, 1440, 60, 0, "test");
    context.worldData.gameEventMails[5] = [EventMail(0x1, 0, 0, 16285)]; // to humans
    context.worldData.gameEventMails[-5] = [EventMail(0x2, 0, 0, 16285)]; // to orcs, as it ends: none here
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    anduin.read();
    context.calendar.updateGameEvents(context.clock(), Yes.ignoreThrottle);
    context.calendar.eventMails();
    assert(db.mails.length == 0, "not on yet");

    context.calendar.gameEvents.events[5].start = now - 60;
    context.calendar.updateGameEvents(context.clock(), Yes.ignoreThrottle);
    context.calendar.eventMails();
    context.calendar.eventMails();
    assert(db.mails.length == 1 && db.mails.values[0].receiver == 7 && db.mails.values[0].sender == 16285, "one letter");
    assert(db.gameEventStatusRows.keys == [ushort(5)]);

    auto restarted = newCreationContext(db); // the same database: the event was on
    restarted.calendar.gameEvents.events[5] = context.calendar.gameEvents.events[5];
    restarted.worldData.gameEventMails = context.worldData.gameEventMails;
    restarted.calendar.updateGameEvents(restarted.clock(), Yes.ignoreThrottle);
    restarted.calendar.eventMails();
    assert(db.mails.length == 1, "nothing again after a restart");

    restarted.calendar.gameEvents.events[5].end = now - 1;
    restarted.calendar.updateGameEvents(restarted.clock(), Yes.ignoreThrottle);
    restarted.calendar.eventMails();
    assert(db.mails.length == 1 && db.gameEventStatusRows.length == 0, "its end: no orcs to write to");
}

// Pairs whose guids XOR to the same value are told apart; the same pair waits its quiet time.
unittest
{
    NoticeThrottle t;
    const now = MonoTime.currTime;
    assert(t.mayAct(1, 2, now));
    assert(t.mayAct(2, 1, now), "1^2 == 2^1, but these are different pairs");
    assert(t.mayAct(3, 0, now), "and so is 3^0");
    assert(!t.mayAct(1, 2, now + 29.seconds));
    assert(t.mayAct(1, 2, now + 31.seconds));
}

// A whole battleground moves with its objectives, timers, scores and objects on the ground.
unittest
{
    import dmangos.cluster.regions : CellRect;
    import dmangos.world.instances.battleground : Battleground;
    import dmangos.world.instances.bgqueue : BattlegroundType, BattlegroundStatus;
    import dmangos.world.objects.gameobject : GameObjectTemplate;
    import dmangos.world.tests.testclient : newCreationContext, newDatabase;
    import dmangos.world.tests.testdata : mapWarsongGulch;
    import dmangos.world.instances.warsong : WarsongRules;

    enum instance = 123;
    auto db = newDatabase();
    auto from = newCreationContext(db), to = newCreationContext(db);
    const now = MonoTime.currTime, later = now + 60.seconds;
    from.clock = () => now;
    to.clock = () => later;
    const at = Position(1500, 1480, 353);
    const template_ = GameObjectTemplate(entry: 9009, type: GameObjectType.door);
    from.worldData.gameObjectTemplates[template_.entry] = template_;
    to.worldData.gameObjectTemplates[template_.entry] = template_;
    auto copy = from.battlegrounds.open(instance, BattlegroundType.warsongGulch);
    auto field = from.map(mapWarsongGulch, instance);
    auto ground = from.spawnEditor.spawnGameObjectAt(field, template_.entry, at, true);
    assert(ground !is null);
    copy.status = BattlegroundStatus.inProgress;
    copy.testing = true;
    copy.made = now - 31.seconds;
    copy.activeEvents[9] = 2;
    from.dungeons.instances[instance].dead[64] = true;
    from.dungeons.instances[instance].usedUp[65] = true;
    copy.members[42] = Battleground.Member(Side.alliance, now - 4.seconds, 6);
    copy.awaitingResurrection[42] = 123;
    auto rules = cast(WarsongRules) copy.rules;
    rules.dropped[0] = ground.guid;
    rules.dropLeft[0] = 12.seconds;
    rules.carrier[1] = 42;

    auto region = Region(200, mapWarsongGulch, CellRect(-256, -256, 256, 256), 1, 1, RegionState.revoking, 2);
    ubyte[][uint] leaving, unused;
    from.recovery.regionsChanged(null, [region], null, leaving);
    assert(from.battlegrounds.find(instance) is null);
    region.owner = 2;
    region.state = RegionState.granted;
    region.next = 0;
    to.recovery.regionsChanged([region], null, [region.id: cast(const(ubyte)[]) leaving[region.id]], unused);
    auto restored = to.battlegrounds.find(instance);
    assert(restored !is null && restored.status == BattlegroundStatus.inProgress && restored.testing);
    assert(restored.made == later - 31.seconds && restored.untilSpiritHeal == 29.seconds);
    assert(restored.members[42].offlineSince == later - 4.seconds && restored.members[42].killingBlows == 6);
    assert(restored.awaitingResurrection[42] == 123 && restored.activeEvents[9] == 2);
    assert(64 in to.dungeons.instances[instance].dead && 65 in to.dungeons.instances[instance].usedUp);
    auto moved = cast(WarsongRules) restored.rules;
    assert(moved.carrier[1] == 42 && moved.dropped[0] == ground.guid && moved.dropLeft[0] == 12.seconds);
    assert(to.existingMap(mapWarsongGulch, instance).gameObjectAt(ground.guid) !is null);
}

// A cold map grant restores the same snapshot without touching the running map or accepting its stale writes.
unittest
{
    import dmangos.world.instances.bgqueue : BattlegroundType, BattlegroundStatus;
    import dmangos.world.objects.gameobject : GameObjectTemplate;
    import dmangos.world.tests.testclient : newCreationContext, newDatabase;
    import dmangos.world.tests.testdata : mapWarsongGulch;
    import dmangos.world.instances.warsong : WarsongRules, flagOnGround, stateCapturesAlliance, stateFlagHorde;

    enum instance = 123;
    auto db = newDatabase();
    auto from = newCreationContext(db), to = newCreationContext(db);
    const now = MonoTime.currTime;
    from.clock = () => now;
    to.clock = () => now + 25.seconds;
    from.cluster.battlegroundMapEpoch = map => map == mapWarsongGulch ? 4UL : 0UL;
    to.cluster.battlegroundMapEpoch = map => map == mapWarsongGulch ? 5UL : 0UL;
    const banner = GameObjectTemplate(entry: 179786, type: GameObjectType.flagDrop);
    from.worldData.gameObjectTemplates[banner.entry] = banner;
    to.worldData.gameObjectTemplates[banner.entry] = banner;
    auto match = from.battlegrounds.open(instance, BattlegroundType.warsongGulch);
    auto map = from.map(mapWarsongGulch, instance);
    auto flag = from.spawnEditor.spawnGameObjectAt(map, banner.entry, Position(1500, 1480, 353), true);
    assert(flag !is null);
    match.status = BattlegroundStatus.inProgress;
    match.setWorldState(stateCapturesAlliance, 1);
    match.setWorldState(stateFlagHorde, flagOnGround);
    auto rules = cast(WarsongRules) match.rules;
    rules.dropped[1] = flag.guid;
    rules.dropLeft[1] = 8.seconds;
    from.battlegrounds.flushCheckpoints();
    const realm = from.config.realmId;
    const saved = db.loadBattlegroundCheckpoints(realm, mapWarsongGulch, long.min)[0];
    assert(map.gameObjectAt(flag.guid) is flag);

    to.battlegrounds.recoverMap(mapWarsongGulch, false);
    auto restored = to.battlegrounds.find(instance);
    assert(restored !is null && restored.status == BattlegroundStatus.inProgress);
    assert(restored.worldStates[stateCapturesAlliance] == 1 && restored.worldStates[stateFlagHorde] == flagOnGround);
    auto recovered = cast(WarsongRules) restored.rules;
    assert(recovered.dropLeft[1] == 8.seconds && recovered.dropped[1] == flag.guid);
    assert(to.existingMap(mapWarsongGulch, instance).gameObjectAt(flag.guid) !is null);
    assert(!db.saveBattlegroundCheckpoint(realm, mapWarsongGulch, saved));
    to.battlegrounds.closed(restored);
    assert(db.loadBattlegroundCheckpoints(realm, mapWarsongGulch, long.min).length == 0);
    assert(db.highestGuids().instance > instance);
}

// Outdoor scripted objects keep their expiry and scheduled forced despawn through a transfer.
unittest
{
    import dmangos.cluster.regions : CellRect;
    import dmangos.world.objects.gameobject : GameObjectTemplate;
    import dmangos.world.core.grid : cellCoordinate;
    import dmangos.world.tests.testclient : newCreationContext, newDatabase;

    auto db = newDatabase();
    auto from = newCreationContext(db), to = newCreationContext(db);
    auto now = MonoTime.currTime;
    from.clock = () => now;
    to.clock = () => now;
    const template_ = GameObjectTemplate(entry: 9010, type: GameObjectType.spellFocus);
    from.worldData.gameObjectTemplates[template_.entry] = template_;
    to.worldData.gameObjectTemplates[template_.entry] = template_;
    const at = Position(-8930, -120, 83.53f);
    auto oldMap = from.map(0), newMap = to.map(0);
    auto summon = from.summonWildGameObject(oldMap, template_.entry, at, 5);
    auto focus = from.spawnEditor.spawnGameObjectAt(oldMap, template_.entry, at, true);
    focus.forceDespawn(oldMap, 700);
    focus.tick(oldMap, 100);

    const x = cellCoordinate(at.x), y = cellCoordinate(at.y);
    auto region = Region(91, 0, CellRect(x, y, x + 1, y + 1), 1, 1, RegionState.revoking, 2);
    ubyte[][uint] leaving, unused;
    from.recovery.regionsChanged(null, [region], null, leaving);
    assert(oldMap.isReplica(summon.guid) && oldMap.isReplica(focus.guid));
    region.owner = 2;
    region.state = RegionState.granted;
    region.next = 0;
    to.recovery.regionsChanged([region], null, [region.id: cast(const(ubyte)[]) leaving[region.id]], unused);
    auto movedFocus = newMap.gameObjectAt(focus.guid);
    assert(movedFocus !is null && newMap.gameObjectAt(summon.guid) !is null);
    movedFocus.tick(newMap, 500);
    assert(newMap.gameObjectAt(focus.guid) is movedFocus);
    movedFocus.tick(newMap, 150);
    assert(newMap.gameObjectAt(focus.guid) is null);
    to.dbScripts.scriptedGameObjectsDue();
    assert(newMap.gameObjectAt(summon.guid) !is null);
    now += 6.seconds;
    to.dbScripts.scriptedGameObjectsDue();
    assert(newMap.gameObjectAt(summon.guid) is null);
}

unittest
{
    import dmangos.cluster.regions : CellRect;
    import dmangos.world.spells.auras : AuraType, makeAura;
    import dmangos.world.objects.gameobject : GameObjectTemplate, goStateActive;
    import dmangos.world.core.grid : cellCoordinate;
    import dmangos.world.objects.movement : MoveType;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.tests.testclient : newCreationContext, newDatabase;
    import dmangos.world.tests.testdata : creatureInnkeeper;
    import dmangos.world.objects.updatefields : UNIT_FIELD_AURA, UNIT_FIELD_HEALTH, UNIT_FIELD_MAXHEALTH;

    auto db = newDatabase();
    auto oldOwner = newCreationContext(db), newOwner = newCreationContext(db);
    const at = Position(-8930, -120, 83.53f);
    const door = GameObjectTemplate(entry: 9010, type: GameObjectType.door);
    enum uint heal = 40001, slow = 40002;
    auto hot = testSpell(heal, SpellEffect.applyAura, ImplicitTarget.caster, 10);
    hot.casting.applyAuraName[0] = AuraType.periodicHeal;
    hot.casting.amplitude[0] = 500;
    auto snare = testSpell(slow, SpellEffect.applyAura, ImplicitTarget.caster, -50);
    snare.casting.applyAuraName[0] = AuraType.modDecreaseSpeed;
    foreach (context; [oldOwner, newOwner])
    {
        context.worldData.gameObjectTemplates[door.entry] = door;
        context.worldData.spells.byId[heal] = hot;
        context.worldData.spells.byId[slow] = snare;
    }
    auto oldMap = oldOwner.map(0), newMap = newOwner.map(0);
    auto creature = oldOwner.spawnEditor.spawnCreatureAt(oldMap, creatureInnkeeper, at);
    auto object = oldOwner.spawnEditor.spawnGameObjectAt(oldMap, door.entry, at, true);
    assert(oldMap.findObject(creature.guid) is creature && oldMap.findObject(object.guid) is object);
    creature.values.setMaxHealth(100u);
    creature.values.setHealth(1u);
    object.useDoorOrButton(oldMap);
    bool added;
    auto healAura = makeAura(oldOwner.spellInfo(heal), 7, 60, 1000, Yes.positive, [10, 0, 0]);
    healAura.periodTimer[0] = 125;
    creature.receiveAura(healAura, added);
    const normalRun = creature.speeds[MoveType.run];
    creature.receiveAura(makeAura(oldOwner.spellInfo(slow), 8, 60, 750, No.positive, [-50, 0, 0]), added);
    creature.refreshAuraMovement(oldMap);
    assert(creature.speeds[MoveType.run] == normalRun * 0.5f);

    auto wrongCell = oldOwner.migrants.saveMigrant(object);
    wrongCell.home = cellKeyAt(at.x + 100, at.y);
    assert(newOwner.migrants.restoreWorldMigrant(wrongCell, newMap) is null);
    assert(object.spawn.guid !in newOwner.gameObjectSpawnIndex);

    const x = cellCoordinate(at.x), y = cellCoordinate(at.y);
    auto region = Region(1, 0, CellRect(x, y, x + 1, y + 1), 1, 1, RegionState.revoking, 2);
    ubyte[][uint] leaving, unused;
    oldOwner.recovery.regionsChanged(null, [region], null, leaving);
    assert(oldMap.isReplica(creature.guid) && oldMap.isReplica(object.guid));
    region.owner = 2;
    region.state = RegionState.granted;
    region.next = 0;
    newOwner.recovery.regionsChanged([region], null, [region.id: cast(const(ubyte)[]) leaving[region.id]], unused);
    auto restoredCreature = cast(Creature) newMap.findObject(creature.guid);
    auto restoredDoor = cast(GameObject) newMap.findObject(object.guid);
    assert(restoredCreature !is null && restoredCreature.values.health == 1);
    assert(restoredDoor !is null && restoredDoor.goState == goStateActive);
    auto restoredAura = restoredCreature.auras.find(heal, 7);
    assert(restoredAura !is null && restoredAura !is healAura && restoredAura.periodTimer[0] == 125
        && restoredAura.duration == 1000 && restoredAura.slot == healAura.slot);
    const auraSlot = restoredAura.slot;
    assert(restoredCreature.values.get!UNIT_FIELD_AURA(auraSlot) == heal);
    restoredCreature.refreshAuraMovement(newMap);
    assert(restoredCreature.speeds[MoveType.run] == normalRun * 0.5f, "the snare is applied only once");
    restoredCreature.updateAuras(124);
    assert(restoredCreature.values.health == 1);
    restoredCreature.updateAuras(1);
    assert(restoredCreature.values.health == 11, "the next tick heals on the destination");
    restoredCreature.updateAuras(875);
    restoredCreature.refreshAuraMovement(newMap);
    assert(restoredCreature.auras.find(heal, 7) is null && !restoredCreature.values.get!UNIT_FIELD_AURA(auraSlot));
    assert(restoredCreature.speeds[MoveType.run] == normalRun, "the snare expires on the destination");
    const key = cellKeyAt(at.x, at.y);
    size_t creatureCopies, objectCopies;
    foreach (index; newOwner.worldData.creatureCells[0][key])
        creatureCopies += newOwner.worldData.creatureSpawns[index].guid == creature.spawn.guid;
    foreach (index; newOwner.worldData.gameObjectCells[0][key])
        objectCopies += newOwner.worldData.gameObjectSpawns[index].guid == object.spawn.guid;
    assert(creatureCopies == 1 && objectCopies == 1);
    assert(!newMap.isReplica(creature.guid) && !newMap.isReplica(object.guid));
}

// The new owner keeps a scripted summon and expires it at the original time.
unittest
{
    import dmangos.cluster.regions : CellRect;
    import dmangos.world.core.config : WorldConfig;
    import dmangos.world.core.grid : cellCoordinate;
    import dmangos.world.cluster.migration : MigrantKind;
    import dmangos.world.tests.testclient : newCreationContext, newDatabase;
    import dmangos.world.tests.testdata : creatureInnkeeper;
    import dmangos.world.objects.updatefields : UNIT_FIELD_HEALTH;

    auto db = newDatabase();
    void clustered(ref WorldConfig config) { config.cluster.nodeId = 1; }
    auto oldOwner = newCreationContext(db, &clustered), newOwner = newCreationContext(db, &clustered);
    auto cold = newCreationContext(db, &clustered);
    auto now = MonoTime.currTime;
    foreach (owner; [oldOwner, newOwner, cold])
    {
        owner.clock = () => now;
        owner.startClock = now;
        owner.startUnixMillis = oldOwner.startUnixMillis;
    }
    auto source = oldOwner.map(0), destination = newOwner.map(0);
    const at = Position(-8930, -120, 83.53f);
    auto summon = oldOwner.summonCreature(source, creatureInnkeeper, at, TempSpawnType.timed, 3000, 5);
    assert(summon !is null && source.findObject(summon.guid) is summon);
    summon.values.setHealth(1u);
    source.update(1700.msecs);
    now += 1700.msecs;
    assert(summon.summon.timer == 1300);
    summon.totemOwner = 7;
    assert(oldOwner.migrants.saveMigrant(summon).kind == MigrantKind.none, "totems use their existing owner lifecycle");
    summon.totemOwner = 0;

    auto wrongHome = oldOwner.migrants.saveMigrant(summon);
    wrongHome.home = cellKeyAt(at.x + 100, at.y);
    assert(newOwner.migrants.restoreWorldMigrant(wrongHome, destination) is null);
    const x = cellCoordinate(at.x), y = cellCoordinate(at.y);
    auto region = Region(1, 0, CellRect(x, y, x + 1, y + 1), 1, 1, RegionState.revoking, 2);
    ubyte[][uint] leaving, unused;
    oldOwner.recovery.regionsChanged(null, [region], null, leaving);
    assert(source.isReplica(summon.guid));
    now += 300.msecs;
    region.owner = 2;
    region.state = RegionState.granted;
    region.next = 0;
    newOwner.recovery.regionsChanged([region], null, [region.id: cast(const(ubyte)[]) leaving[region.id]], unused);
    auto restored = destination.creatureAt(summon.guid);
    assert(restored !is null && restored !is summon && !destination.isReplica(summon.guid));
    assert(restored.spawn == summon.spawn && restored.values.health == 1);
    assert(restored.summon == TempSpawn(TempSpawnType.timed, 1000, 3000, 5));
    auto restarted = newCreationContext(db, &clustered);
    assert(newOwner.nextTemporaryCounter() != summon.spawn.guid);
    assert(restarted.nextTemporaryCounter() != summon.spawn.guid, "reusing a node ID leaves old live GUIDs reserved");
    destination.update(999.msecs);
    assert(destination.creatureAt(summon.guid) is restored);
    destination.update(1.msecs);
    assert(destination.findObject(summon.guid) is null);
    assert(db.savedCreatureSpawn(summon.spawn.guid).isNull);
    cold.recovery.regionsChanged([region], null, null, unused);
    assert(cold.map(0).findObject(summon.guid) is null);
}

// A loot-bearing outdoor summon can lose its worker while its original corpse is still available.
unittest
{
    import dmangos.cluster.regions : CellRect;
    import dmangos.world.core.grid : cellCoordinate;
    import dmangos.world.tests.testclient : newCreationContext, newDatabase;
    import dmangos.world.tests.testdata : creatureInnkeeper;
    import dmangos.world.objects.updatefields : UNIT_FIELD_HEALTH;

    auto db = newDatabase();
    auto owner = newCreationContext(db, (ref config) { config.cluster.nodeId = 1; });
    auto replacement = newCreationContext(db, (ref config) { config.cluster.nodeId = 2; });
    const spot = Position(-8949.95f, -132.49f, 83.53f);
    auto source = owner.map(0);
    auto summon = owner.summonCreature(source, creatureInnkeeper, spot, TempSpawnType.timed, 120_000, 0);
    summon.values.setHealth(0u);
    summon.die(source, owner.unixTime);
    assert(summon.retainSummonedLootCorpse());
    auto loot = new Loot(summon.guid, null);
    loot.owners[7] = true;
    loot.gold = 25;
    summon.loot = loot;
    owner.deadCreatures.saveNewCorpse(summon);
    assert(db.loadOutdoorCorpses().length == 1 && summon.spawn.guid !in db.creatureRespawns);

    const x = cellCoordinate(spot.x), y = cellCoordinate(spot.y);
    const region = Region(1, 0, CellRect(x, y, x + 1, y + 1), 2, 1, RegionState.granted);
    ubyte[][uint] unused;
    replacement.recovery.regionsChanged([region], null, null, unused);
    auto destination = replacement.map(0);
    auto same = destination.creatureAt(summon.guid);
    assert(same !is null && same !is summon && !same.alive && same.spawn == summon.spawn);
    assert(same.loot.gold == 25 && same.loot.owners[7]);
    destination.corpseExpired(same);
    assert(db.loadOutdoorCorpses().length == 0);
    assert(destination.creatureAt(summon.guid) is null && summon.spawn.guid !in db.creatureRespawns);
}

// The same player can reopen a partially emptied chest on its new owner, without rerolling it.
unittest
{
    import dmangos.cluster.regions : CellRect;
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : lockFormat;
    import dmangos.world.objects.gameobject : GameObjectTemplate, GoLootState;
    import dmangos.world.core.grid : cellCoordinate;
    import dmangos.world.character.loot : lootRow;
    import dmangos.world.character.loothandlers : ClientLootSlot;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.character.playercreate : NewSpell, NewSkill;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.spells.ids : DamageClass;
    import dmangos.world.tests.testclient;

    auto db = newDatabase();
    auto source = newCreationContext(db), destination = newCreationContext(db);
    auto relay = new TestPlayerRelay(source, destination);
    destination.next.item = 10_000; // distinct blocks, as on cluster workers
    const at = Position(-8949.95f, -132.49f, 83.53f);
    auto now = MonoTime.currTime;
    source.clock = destination.clock = () => now;
    source.startClock = destination.startClock = now;
    destination.startUnixMillis = source.startUnixMillis;
    enum uint lock = 999, gather = 2366;
    GameObjectTemplate template_ = {entry: 9011, type: GameObjectType.chest};
    template_.data[0] = lock;
    template_.data[1] = 555;
    auto lockRow = new uint[lockFormat.length];
    lockRow[0] = lock;
    lockRow[1] = 2;
    lockRow[9] = 2;
    auto opening = testSpell(gather, 33, 26, 0);
    opening.miscValue[0] = 2;
    opening.casting.dmgClass = DamageClass.none;
    foreach (node; [source, destination])
    {
        node.worldData.gameObjectTemplates[template_.entry] = template_;
        node.worldData.spells.byId[gather] = opening;
        node.editClientData.locks = typeof(node.editClientData.locks).parse(buildDbc(lockFormat, [lockRow]), "Lock.dbc");
    }
    source.worldData.loot.gameObject.add(555, lootRow(itemJerky, 100, 0, 1, 1, 0));
    source.worldData.loot.gameObject.add(555, lootRow(itemSword, 100, 0, 1, 1, 0));
    auto client = loggedIn(source, db, 7, "Anduin", at, setup: (ref row) {
        row.spells = [NewSpell(gather, true)];
        row.skills = [NewSkill(182, 10, 75)];
    });
    auto oldMap = source.map(0), newMap = destination.map(0);
    auto chest = source.spawnEditor.spawnGameObjectAt(oldMap, template_.entry, at, true);
    assert(chest !is null);
    auto character = cast(PlayerState) client.session.state;
    ByteWriter open;
    open.put(gather);
    SpellTargets target;
    target.mask = TargetFlags.gameObject;
    target.gameObject = chest.guid;
    target.write(open);
    const jerky = character.inventory.count(itemJerky), sword = character.inventory.count(itemSword);
    client.read();
    client.write(Opcode.CMSG_CAST_SPELL, open.data);
    assert(opcodesOf(client.read()).canFind(Opcode.SMSG_LOOT_RESPONSE));
    assert(chest.loot.items.length == 2 && chest.loot.items[0].itemId == itemJerky);
    client.write(Opcode.CMSG_AUTOSTORE_LOOT_ITEM, ClientLootSlot(0));
    assert(character.inventory.count(itemJerky) == jerky + 1);
    assert(chest.loot.items[0].allowed.length == 0 && chest.loot.items[1].allowed[character.guid]);
    chest.gatherUses = 2;
    chest.gatherSkill = 157;
    chest.skilledUp[character.guid] = true;
    chest.despawnTimer = 12_000;
    client.read();

    const x = cellCoordinate(at.x), y = cellCoordinate(at.y);
    Region region = Region(1, 0, CellRect(x, y, x + 1, y + 1), 1, 1, RegionState.revoking, 2);
    ubyte[][uint] leaving, unused;
    source.recovery.regionsChanged(null, [region], null, leaving);
    assert(oldMap.isReplica(chest.guid) && opcodesOf(client.read()).canFind(Opcode.SMSG_LOOT_RELEASE_RESPONSE));
    now += 2.seconds;
    region.owner = 2;
    region.state = RegionState.granted;
    region.next = 0;
    destination.recovery.regionsChanged([region], null, [region.id: cast(const(ubyte)[]) leaving[region.id]], unused);
    auto restored = cast(GameObject) newMap.findObject(chest.guid);
    assert(restored !is null && restored.loot !is null && restored.lootState == GoLootState.activated);
    assert(restored.gatherUses == 2 && restored.gatherSkill == 157 && restored.skilledUp[character.guid]);
    assert(restored.despawnTimer == 10_000);
    assert(restored.loot.items[0].allowed.length == 0 && restored.loot.items[1].allowed[character.guid]);

    // SQL reloads the inventory written by the previous owner. The memory fixture keeps them separately.
    foreach (guid, ref row; db.itemRows)
        if (db.itemOwners[guid] == character.guid)
            db.loadable[cast(uint) character.guid].items ~= row;
    client.write(Opcode.CMSG_CAST_SPELL, open.data);
    assert(relay.remote !is null);
    relay.remote.update(50.msecs);
    assert(relay.remote.state.knowsSpell(gather));
    assert(opcodesOf(client.read()).canFind(Opcode.SMSG_LOOT_RESPONSE));
    client.write(Opcode.CMSG_AUTOSTORE_LOOT_ITEM, ClientLootSlot(0));
    assert(!opcodesOf(client.read()).canFind(Opcode.SMSG_ITEM_PUSH_RESULT));
    client.write(Opcode.CMSG_CAST_SPELL, open.data);
    assert(opcodesOf(client.read()).canFind(Opcode.SMSG_LOOT_RESPONSE));
    client.write(Opcode.CMSG_AUTOSTORE_LOOT_ITEM, ClientLootSlot(1));
    assert(opcodesOf(client.read()).canFind(Opcode.SMSG_ITEM_PUSH_RESULT));
    assert(relay.remote.state.inventory.count(itemJerky) == jerky + 1
        && relay.remote.state.inventory.count(itemSword) == sword + 1);
    assert(restored.lootState == GoLootState.justDeactivated);
}

// A receiver that loaded the old row uses the saved move and rotation in the handoff.
unittest
{
    import dmangos.cluster.regions : CellRect;
    import dmangos.world.objects.gameobject : GameObjectTemplate, goStateActive;
    import dmangos.world.core.grid : cellCoordinate;
    import dmangos.world.tests.testclient : newCreationContext, newDatabase;

    auto db = newDatabase();
    const template_ = GameObjectTemplate(entry: 9012, type: GameObjectType.door);
    const original = GameObjectSpawn(guid: 9_000_020, entry: template_.entry, x: -8930, y: -120, z: 83.5f,
        respawnSeconds: 123);
    db.insertGameObjectSpawn(original);
    auto from = newCreationContext(db), to = newCreationContext(db);
    foreach (world; [from, to])
    {
        world.worldData.gameObjectTemplates[template_.entry] = template_;
        world.spawnEditor.registerGameObjectSpawn(original);
    }
    auto source = from.map(0);
    const oldHome = cellKeyAt(original.x, original.y);
    source.loadCell(oldHome);
    auto old = source.gameObjectAt(from.objectFactory.make(original).guid);
    assert(old !is null);
    GameObjectSpawn changed = original;
    changed.x += 80;
    changed.orientation = 1.5f;
    changed.rotation = [0, 0, 0.68f, 0.73f];
    const newHome = cellKeyAt(changed.x, changed.y);
    from.cluster.ownsCell = (uint, ulong cell) => cell == oldHome;
    assert(from.spawnEditor.respawnGameObjectAs(source, old, changed) is null);
    assert(db.savedGameObjectSpawn(original.guid).get == original && source.gameObjectAt(old.guid) is old);
    // Both cells are now on the same owner. The command can move the object between them.
    from.cluster.ownsCell = (uint, ulong) => true;
    auto moved = from.spawnEditor.respawnGameObjectAs(source, old, changed);
    assert(moved !is null && moved.spawn == changed && db.savedGameObjectSpawn(original.guid).get == changed);
    moved.useDoorOrButton(source);

    const x = cellCoordinate(changed.x), y = cellCoordinate(changed.y);
    Region region = Region(1, 0, CellRect(x, y, x + 1, y + 1), 1, 1, RegionState.revoking, 2);
    ubyte[][uint] leaving, unused;
    from.recovery.regionsChanged(null, [region], null, leaving);
    assert(source.isReplica(old.guid));
    region.owner = 2;
    region.state = RegionState.granted;
    region.next = 0;
    to.recovery.regionsChanged([region], null, [region.id: cast(const(ubyte)[]) leaving[region.id]], unused);
    auto destination = to.map(0);
    auto carried = destination.gameObjectAt(old.guid);
    assert(carried !is null && carried.spawn == changed && carried.position.x == changed.x
        && carried.goState == goStateActive);
    assert(to.worldData.gameObjectCells[0][oldHome].length == 0 && to.worldData.gameObjectCells[0][newHome].length == 1);
    destination.release(cell => cell == newHome);
    destination.loadCell(oldHome);
    assert(destination.gameObjectAt(old.guid) is null, "there is no spawn at the old position after reloading the cell");
    destination.loadCell(newHome);
    assert(destination.gameObjectAt(old.guid).spawn == changed);
}

// A crash leaves no bundle, even when a saved object moved across cells after both nodes started.
unittest
{
    import dmangos.cluster.regions : CellRect;
    import dmangos.world.objects.gameobject : GameObjectTemplate;
    import dmangos.world.core.grid : cellCoordinate;
    import dmangos.world.tests.testclient : newCreationContext, newDatabase;

    auto db = newDatabase();
    const door = GameObjectTemplate(entry: 9012, type: GameObjectType.door);
    const original = GameObjectSpawn(guid: 9_000_020, entry: door.entry, x: -8930, y: -120, z: 83.5f);
    GameObjectSpawn row = original;
    row.entry = 0; // the world loader picked this entry through a spawn group
    db.insertGameObjectSpawn(row);
    auto from = newCreationContext(db), to = newCreationContext(db);
    foreach (world; [from, to])
    {
        world.worldData.gameObjectTemplates[door.entry] = door;
        world.spawnEditor.registerGameObjectSpawn(original);
    }
    const guid = makeGuid(HighGuid.gameObject, door.entry, original.guid);
    const oldHome = cellKeyAt(original.x, original.y);
    auto oldMap = from.map(0);
    oldMap.loadCell(oldHome);
    GameObjectSpawn changed = original;
    changed.x += 80;
    changed.orientation = 1.5f;
    changed.rotation = [0, 0, 0.68f, 0.73f];
    const newHome = cellKeyAt(changed.x, changed.y);
    assert(from.spawnEditor.respawnGameObjectAs(oldMap, oldMap.gameObjectAt(guid), changed) !is null);

    // The replacement gets the new cell first. Its copy of the row still points into the old cell.
    auto replacement = to.map(0);
    bool ownsOld;
    to.cluster.ownsCell = (uint, ulong cell) => cell == newHome || (ownsOld && cell == oldHome);
    const x = cellCoordinate(changed.x), y = cellCoordinate(changed.y);
    const gained = Region(1, 0, CellRect(x, y, x + 1, y + 1), 2, 2, RegionState.granted);
    ubyte[][uint] leaving;
    to.recovery.regionsChanged([gained], null, null, leaving);
    replacement.loadCell(newHome);
    auto recovered = replacement.gameObjectAt(guid);
    assert(recovered !is null && recovered.spawn == changed && recovered.position.x == changed.x);

    // Loading the former cell cannot put the object back there.
    ownsOld = true;
    replacement.loadCell(oldHome);
    size_t copies;
    replacement.forEachObject((MapObject object) { if (object.guid == guid) ++copies; });
    assert(copies == 1 && replacement.gameObjectAt(guid) is recovered);
    assert(to.worldData.gameObjectCells[0][oldHome].length == 0 && to.worldData.gameObjectCells[0][newHome].length == 1);
}

// Absent spawns resume their original timers after either a clean transfer or a lost owner.
unittest
{
    import dmangos.cluster.regions : CellRect;
    import dmangos.world.objects.gameobject : GameObjectTemplate;
    import dmangos.world.core.grid : cellCoordinate;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.tests.testclient : newCreationContext, newDatabase;
    import dmangos.world.tests.testdata : creatureInnkeeper;

    foreach (clean; [true, false])
    {
        auto db = newDatabase();
        auto oldOwner = newCreationContext(db), newOwner = newCreationContext(db), bystander = newCreationContext(db);
        const at = Position(-8930, -120, 83.53f);
        const home = cellKeyAt(at.x, at.y);
        const x = cellCoordinate(at.x), y = cellCoordinate(at.y);
        const creature = CreatureSpawn(9_000_001, creatureInnkeeper, 0, at.x, at.y, at.z);
        const door = GameObjectTemplate(entry: 9011, type: GameObjectType.door);
        const object = GameObjectSpawn(guid: 9_000_001, entry: door.entry, x: at.x, y: at.y, z: at.z);
        auto now = MonoTime.currTime;
        foreach (node; [oldOwner, newOwner, bystander])
        {
            node.clock = () => now;
            node.startClock = now;
            node.startUnixTime = oldOwner.startUnixTime;
            node.spawnEditor.registerCreatureSpawn(creature);
            node.spawnEditor.registerGameObjectSpawn(object);
            node.worldData.gameObjectTemplates[door.entry] = door;
        }
        bool moving;
        oldOwner.cluster.ownsCell = (uint map, ulong cell) => !moving && map == 0 && cell == home;
        newOwner.cluster.ownsCell = (uint map, ulong cell) => moving && map == 0 && cell == home;
        bystander.cluster.ownsCell = (uint, ulong) => false;
        const deadline = oldOwner.unixTime + 10;
        oldOwner.deadCreatures.respawnAt[creature.guid] = deadline;
        oldOwner.objectRespawns.gameObjectRespawnAt[object.guid] = deadline;
        if (!clean)
        {
            db.saveCreatureRespawn(creature.guid, deadline);
            db.saveGameObjectRespawn(object.guid, deadline);
        }

        Region region = Region(1, 0, CellRect(x, y, x + 1, y + 1), 1, 1, RegionState.revoking, 2);
        ubyte[][uint] leaving, unused;
        moving = true;
        if (clean)
        {
            assert(oldOwner.existingMap(0) is null, "the departing owner never loaded these spawns");
            oldOwner.recovery.regionsChanged(null, [region], null, leaving);
            assert(leaving[region.id].length > 8);
        }
        region.owner = 2;
        region.state = RegionState.granted;
        region.next = 0;
        const(ubyte)[][uint] arriving = clean ? [region.id: cast(const(ubyte)[]) leaving[region.id]] : null;
        newOwner.recovery.regionsChanged([region], null, arriving, unused);
        assert(newOwner.deadCreatures.awaitingRespawn(creature.guid) && newOwner.objectRespawns.gameObjectAwaitingRespawn(object.guid));
        auto map = newOwner.map(0);
        map.loadCell(home);
        const creatureGuid = makeGuid(HighGuid.unit, creature.entry, creature.guid);
        const objectGuid = makeGuid(HighGuid.gameObject, object.entry, object.guid);
        assert(map.findObject(creatureGuid) is null && map.findObject(objectGuid) is null);

        db.saveCreatureRespawn(creature.guid, deadline); // by then the departing writer has settled
        db.saveGameObjectRespawn(object.guid, deadline);
        bystander.deadCreatures.respawnAt[creature.guid] = deadline;
        bystander.objectRespawns.gameObjectRespawnAt[object.guid] = deadline;
        now += 11.seconds;
        bystander.deadCreatures.respawnDue(now);
        assert(db.creatureRespawns[creature.guid] == deadline && db.gameObjectRespawns[object.guid] == deadline,
            "another node cannot clear the owning node's timers");
        newOwner.deadCreatures.respawnDue(now);
        auto alive = map.creatureAt(creatureGuid);
        auto ready = map.gameObjectAt(objectGuid);
        assert(alive !is null && alive.alive && ready !is null);
        assert(creature.guid !in db.creatureRespawns && object.guid !in db.gameObjectRespawns);
        now += 2.seconds;
        newOwner.deadCreatures.respawnDue(now);
        assert(map.creatureAt(creatureGuid) is alive && map.gameObjectAt(objectGuid) is ready);
    }
}

// As with Akubar, two cells can host one rare. The deadline, the roll, and its new location outlive a node.
unittest
{
    import dmangos.cluster.regions : CellRect;
    import dmangos.world.cluster.fencing : FencedDatabase;
    import dmangos.world.core.grid : cellCoordinate;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.tests.testclient : newDatabase;
    import dmangos.world.tests.testdata : creatureInnkeeper, testClientData, testWorldData;
    import dmangos.world.objects.updatefields : UNIT_FIELD_HEALTH;
    import dmangos.world.data.worlddata : PoolChooser;

    enum uint realm = 37, pool = 1031;
    enum kind = PoolMember.Kind.creature;
    const placements = [
        CreatureSpawn(guid: 9_000_001, entry: creatureInnkeeper, x: -8900, y: -120, z: 84, respawnSeconds: 10),
        CreatureSpawn(guid: 9_000_002, entry: creatureInnkeeper, x: -6500, y: -120, z: 84, respawnSeconds: 10),
    ];
    const homes = [cellKeyAt(placements[0].x, placements[0].y), cellKeyAt(placements[1].x, placements[1].y)];
    assert(homes[0] != homes[1]);

    auto clock = MonoTime.currTime;
    WorldContext newNode(WorldDatabase db, uint seed = 13)
    {
        auto client = testClientData();
        auto world = testWorldData(client);
        world.pools = new PoolChooser;
        world.pools.limits[pool] = 1;
        foreach (i, ref spawn; placements)
        {
            world.pools.add(pool, PoolMember(kind, spawn.guid));
            world.creatureCells[0][homes[i]] ~= world.creatureSpawns.length;
            world.creatureSpawns ~= spawn;
        }
        auto rng = Random(seed);
        world.pools.choose(rng);
        WorldConfig config;
        config.realmId = realm;
        auto node = new WorldContext(config, db, world, client);
        node.clock = () => clock;
        return node;
    }

    void expectRoll(WorldContext node, uint original, uint wanted)
    {
        foreach (seed; 0u .. 32u)
        {
            auto rng = Random(seed);
            if (node.worldData.pools.rollSingleCreature(pool, original, rng) == wanted)
            {
                node.spawnRandom = Random(seed);
                return;
            }
        }
        assert(false, "no test seed chose the wanted pool member");
    }

    enum Scenario { standalone, split, clean, cold, coldWithLoot }
    foreach (scenario; [Scenario.standalone, Scenario.split, Scenario.clean, Scenario.cold, Scenario.coldWithLoot])
    {
        const recoverLoot = scenario == Scenario.coldWithLoot;
        const cold = scenario == Scenario.cold || recoverLoot;
        auto db = newDatabase();
        auto oldOwner = newNode(db);
        auto remote = scenario == Scenario.standalone ? oldOwner : newNode(db);
        auto winner = scenario == Scenario.clean || cold ? newNode(db) : oldOwner;
        foreach (node; [oldOwner, remote, winner])
        {
            node.startClock = clock;
            node.startUnixTime = oldOwner.startUnixTime;
        }
        if (recoverLoot)
        {
            oldOwner.config.cluster.nodeId = 1;
            winner.config.cluster.nodeId = 2;
        }
        const first = oldOwner.spawner.upInPool(kind, placements[0].guid) ? 0 : 1;
        const second = 1 - first;
        const start = placements[first].guid, alternate = placements[second].guid;
        const startingGuid = makeGuid(HighGuid.unit, creatureInnkeeper, start);
        const alternateGuid = makeGuid(HighGuid.unit, creatureInnkeeper, alternate);
        bool moved;
        if (scenario != Scenario.standalone)
        {
            oldOwner.cluster.ownsCell = (uint mapId, ulong cell) => (!moved || cold)
                && !mapId && cell == homes[first];
            remote.cluster.ownsCell = (uint mapId, ulong cell) => !mapId && cell == homes[second];
            if (cold)
                oldOwner.database = new FencedDatabase(oldOwner.database, () => !moved);
            if (winner !is oldOwner)
                winner.cluster.ownsCell = (uint mapId, ulong cell) => moved && !mapId && cell == homes[first];
        }
        auto firstMap = oldOwner.map(0), secondMap = remote.map(0);
        firstMap.loadCell(homes[first]);
        secondMap.loadCell(homes[second]);
        auto rare = firstMap.creatureAt(startingGuid);
        assert(rare !is null && secondMap.creatureAt(alternateGuid) is null);
        rare.values.setHealth(0u);
        if (recoverLoot)
        {
            rare.die(firstMap, oldOwner.unixTime);
            rare.loot = new Loot(rare.guid, null);
            rare.loot.gold = 25;
            rare.loot.owners[7] = true;
            oldOwner.deadCreatures.saveNewCorpse(rare);
            const corpse = db.loadOutdoorCorpses();
            assert(corpse.length == 1 && corpse[0].spawn == start && start !in db.creatureRespawns);
            assert(!db.updateCreaturePoolState(realm, pool, 0, alternate, 0,
                InstanceCorpseRecord(0, alternate, corpse[0].expiresAt, corpse[0].state)));
            assert(db.loadOutdoorCorpses() == corpse, "a rejected pool write must not create a corpse");
        }
        else
        {
            firstMap.creatureDeath(rare);
            firstMap.corpseExpired(rare);
        }
        const dead = db.loadCreaturePoolStates(realm)[pool];
        assert(dead.spawn == start && dead.due == oldOwner.unixTime + 10 && dead.revision == 1);
        assert(!db.updateCreaturePoolState(realm, pool, 0, alternate, 0), "a stale initial claim loses");

        if (winner !is oldOwner)
        {
            import dmangos.cluster.regions : Region, RegionState;

            const x = cellCoordinate(placements[first].x), y = cellCoordinate(placements[first].y);
            Region region = Region(1, 0, CellRect(x, y, x + 1, y + 1), 1, 1, RegionState.revoking, 2);
            ubyte[][uint] leaving, unused;
            moved = true;
            if (scenario == Scenario.clean)
                oldOwner.recovery.regionsChanged(null, [region], null, leaving);
            region.owner = 2;
            region.state = RegionState.granted;
            region.next = 0;
            const(ubyte)[][uint] arriving = scenario == Scenario.clean
                ? [region.id: cast(const(ubyte)[]) leaving[region.id]] : null;
            winner.recovery.regionsChanged([region], null, arriving, unused);
            auto destination = winner.map(0);
            destination.loadCell(homes[first]);
            assert(winner.deadCreatures.awaitingRespawn(start));
            auto restored = destination.creatureAt(startingGuid);
            if (recoverLoot)
            {
                assert(restored !is null && !restored.alive && restored.loot !is null);
                assert(restored.loot.gold == 25 && 7 in restored.loot.owners);
                assert(secondMap.creatureAt(alternateGuid) is null);
                destination.corpseExpired(restored);
                assert(db.loadOutdoorCorpses().length == 0);
            }
            else
                assert(restored is null);
        }

        clock += 11.seconds;
        if (winner !is oldOwner)
            oldOwner.deadCreatures.respawnDue(clock);
        if (remote !is winner)
            remote.deadCreatures.respawnDue(clock);
        assert(db.loadCreaturePoolStates(realm)[pool] == dead, "only the owner of the selected home can roll");
        expectRoll(winner, start, alternate);
        winner.deadCreatures.respawnDue(clock);
        const waiting = db.loadCreaturePoolStates(realm)[pool];
        assert(waiting.spawn == alternate && waiting.due == winner.unixTime + 10 && waiting.revision == 2);
        assert(!db.updateCreaturePoolState(realm, pool, dead.revision, start, 0), "a stale winner cannot undo the roll");
        assert(secondMap.creatureAt(alternateGuid) is null, "the alternate keeps its own delay");

        // An already running destination learns the choice, and a restarted destination loads the same choice.
        assert(db.loadCreaturePoolStates(realm + 1).length == 0);
        auto finalOwner = scenario == Scenario.split ? remote : newNode(db, 55);
        if (finalOwner !is remote)
        {
            finalOwner.startClock = clock;
            finalOwner.startUnixTime = winner.unixTime;
            if (scenario != Scenario.standalone)
            {
                remote.cluster.ownsCell = (uint, ulong) => false;
                finalOwner.cluster.ownsCell = (uint mapId, ulong cell) => !mapId && cell == homes[second];
            }
        }
        clock += 2.seconds;
        finalOwner.deadCreatures.respawnDue(clock);
        auto destination = finalOwner.map(0);
        destination.loadCell(homes[second]);
        assert(!finalOwner.spawner.upInPool(kind, start) && finalOwner.deadCreatures.awaitingRespawn(alternate));
        assert(destination.creatureAt(alternateGuid) is null);

        clock += 11.seconds;
        expectRoll(finalOwner, alternate, alternate);
        finalOwner.deadCreatures.respawnDue(clock);
        const live = db.loadCreaturePoolStates(realm)[pool];
        auto placed = destination.creatureAt(alternateGuid);
        assert(live.spawn == alternate && !live.due && live.revision == 3 && placed !is null && placed.alive);
        clock += 2.seconds;
        finalOwner.deadCreatures.respawnDue(clock);
        if (remote !is winner && remote !is finalOwner)
            remote.deadCreatures.respawnDue(clock);
        assert(destination.creatureAt(alternateGuid) is placed);
        assert(destination is secondMap || secondMap.creatureAt(alternateGuid) is null);
        assert(!db.updateCreaturePoolState(realm, pool, dead.revision, start, 0));
    }

    // Upgrade from a pre-pool-state database whose pending spawn disagrees with the fresh seed.
    auto legacy = newDatabase();
    auto seeded = newNode(legacy);
    const unseeded = seeded.spawner.upInPool(kind, placements[0].guid) ? placements[1].guid : placements[0].guid;
    const inherited = seeded.unixTime + 10;
    legacy.saveCreatureRespawn(unseeded, inherited);
    auto upgraded = newNode(legacy);
    assert(upgraded.spawner.upInPool(kind, unseeded) && upgraded.deadCreatures.awaitingRespawn(unseeded));
    assert(legacy.loadCreaturePoolStates(realm)[pool].due == inherited);
}

// Opened chests and concurrent uses in a multi-slot pool survive replacement of their workers.
unittest
{
    import dmangos.cluster.regions : CellRect;
    import dmangos.world.objects.gameobject : GameObjectTemplate;
    import dmangos.world.core.grid : cellCoordinate;
    import dmangos.world.tests.testclient;
    import dmangos.world.data.worlddata : PoolChooser;
    import std.algorithm.searching : all;

    enum uint pool = 100, entry = 8010, realm = 9;
    enum kind = PoolMember.Kind.gameObject;
    auto db = newDatabase();
    auto clock = MonoTime.currTime;
    auto epoch = 2_000_000_000L;
    immutable GameObjectSpawn[] placements = [
        GameObjectSpawn(91, entry, 0, -8930, -120, 83.53, respawnSeconds: 30),
        GameObjectSpawn(92, entry, 0, -8930, -180, 83.53, respawnSeconds: 30),
        GameObjectSpawn(93, entry, 0, -8930, -240, 83.53, respawnSeconds: 30),
    ];

    WorldContext worker(ushort id)
    {
        auto client = testClientData();
        auto data = testWorldData(client);
        GameObjectTemplate chest = {entry: entry, type: GameObjectType.chest};
        chest.data[3] = 1;
        data.gameObjectTemplates[entry] = chest;
        data.pools = new PoolChooser;
        data.pools.limits[pool] = 2;
        foreach (spawn; placements)
        {
            data.pools.add(pool, PoolMember(kind, spawn.guid));
            data.gameObjectCells[0][cellKeyAt(spawn.x, spawn.y)] ~= data.gameObjectSpawns.length;
            data.gameObjectSpawns ~= spawn;
        }
        auto rng = Random(13);
        data.pools.choose(rng);
        WorldConfig config;
        config.realmId = realm;
        config.cluster.nodeId = id;
        auto node = new WorldContext(config, db, data, client);
        node.startUnixTime = epoch;
        node.startClock = clock;
        node.clock = () => clock;
        return node;
    }

    auto original = worker(1), other = worker(2);
    GameObjectSpawn[] active;
    foreach (spawn; placements)
        if (original.spawner.upInPool(kind, spawn.guid))
            active ~= spawn;
    assert(active.length == 2);
    GameObject place(WorldContext node, const ref GameObjectSpawn spawn)
    {
        auto map = node.map(0);
        map.loadCell(cellKeyAt(spawn.x, spawn.y));
        return map.gameObjectAt(makeGuid(HighGuid.gameObject, spawn.entry, spawn.guid));
    }
    auto opened = place(original, active[0]);
    auto neighboring = place(other, active[1]);
    assert(opened !is null && neighboring !is null);
    opened.loot = new Loot(opened.guid, null);
    opened.loot.gold = 25;
    opened.loot.owners[7] = true;
    opened.lootState = GoLootState.activated;
    opened.despawnTimer = 300_000;
    original.objectRespawns.saveOpenedChest(original.map(0), opened);
    assert(db.loadOutdoorChests().length == 1);

    auto replacement = worker(3);
    const x = cellCoordinate(active[0].x), y = cellCoordinate(active[0].y);
    ubyte[][uint] unused;
    replacement.recovery.regionsChanged([Region(1, 0, CellRect(x, y, x + 1, y + 1), 3, 1, RegionState.granted)],
        null, null, unused);
    auto resumed = place(replacement, active[0]);
    assert(resumed !is null && resumed.loot.gold == 25 && resumed.loot.owners[7]);
    replacement.map(0).gameObjectUsedUp(resumed);
    assert(db.loadOutdoorChests().length == 0, "depletion and its cooldown commit together");

    other.map(0).gameObjectUsedUp(neighboring); // its cached pool revision predates the first use
    assert(db.loadGameObjectPoolStates(realm)[pool].revision == 1);
    assert(other.objectRespawns.gameObjectPools.refresh());
    const state = db.loadGameObjectPoolStates(realm)[pool];
    assert(state.revision == 2 && state.placements.length == 2 && state.placements.all!(slot => slot.due == epoch + 30));

    auto restarted = worker(4);
    foreach (spawn; placements)
        assert(place(restarted, spawn) is null, "no placement may appear during the saved cooldown");
    clock += 31.seconds;
    restarted.deadCreatures.respawnDue(clock);
    const next = db.loadGameObjectPoolStates(realm)[pool];
    assert(next.revision == 3 && next.placements.length == 2 && next.placements[0].spawn != next.placements[1].spawn);
}

// A takeover that cannot read the opened chests yet keeps the chest's cell unloaded, and loads it once they are
// read: the chest comes back opened with what was left in it, not unopened with new loot.
unittest
{
    import dmangos.cluster.regions : CellRect;
    import dmangos.mysql : DatabaseException;
    import dmangos.world.data.database : WorldDatabase;
    import dmangos.world.objects.gameobject : GameObjectTemplate;
    import dmangos.world.core.grid : cellCoordinate;
    import dmangos.world.tests.testclient;
    import std.typecons : AutoImplement;

    static abstract class ChestsAway : WorldDatabase
    {
        WorldDatabase inner;
        int failures;

        this(WorldDatabase inner) { this.inner = inner; }

        override InstanceChestRecord[] loadOutdoorChests()
        {
            if (failures > 0)
            {
                --failures;
                throw new DatabaseException("the characters database is away");
            }
            return inner.loadOutdoorChests();
        }
    }
    enum string forward(C, alias method) = "return inner." ~ __traits(identifier, method) ~ "(args);";
    alias Failing = AutoImplement!(ChestsAway, forward);

    enum uint entry = 8011;
    auto db = newDatabase();
    auto clock = MonoTime.currTime;
    const spawn = GameObjectSpawn(95, entry, 0, -8930, -120, 83.53, respawnSeconds: 30);

    WorldContext worker(ushort id, WorldDatabase database)
    {
        auto client = testClientData();
        auto data = testWorldData(client);
        GameObjectTemplate chest = {entry: entry, type: GameObjectType.chest};
        chest.data[3] = 1;
        data.gameObjectTemplates[entry] = chest;
        data.gameObjectCells[0][cellKeyAt(spawn.x, spawn.y)] ~= data.gameObjectSpawns.length;
        data.gameObjectSpawns ~= spawn;
        WorldConfig config;
        config.realmId = 9;
        config.cluster.nodeId = id;
        auto node = new WorldContext(config, database, data, client);
        node.startUnixTime = 2_000_000_000L;
        node.startClock = clock;
        node.clock = () => clock;
        return node;
    }
    const guid = makeGuid(HighGuid.gameObject, spawn.entry, spawn.guid);
    const home = cellKeyAt(spawn.x, spawn.y);

    auto original = worker(1, db);
    original.map(0).loadCell(home);
    auto opened = original.map(0).gameObjectAt(guid);
    opened.loot = new Loot(opened.guid, null);
    opened.loot.gold = 25;
    opened.loot.owners[7] = true;
    opened.lootState = GoLootState.activated;
    opened.despawnTimer = 300_000;
    original.objectRespawns.saveOpenedChest(original.map(0), opened);
    assert(db.loadOutdoorChests().length == 1);

    auto away = new Failing(db);
    away.failures = 2;
    auto replacement = worker(3, away);
    const x = cellCoordinate(spawn.x), y = cellCoordinate(spawn.y);
    ubyte[][uint] unused;
    replacement.recovery.regionsChanged([Region(1, 0, CellRect(x, y, x + 1, y + 1), 3, 1, RegionState.granted)],
        null, null, unused);
    replacement.map(0).loadCell(home);
    assert(replacement.map(0).gameObjectAt(guid) is null, "the cell waits for the opened chests");
    replacement.recovery.retryRegionRecovery(); // too soon: no read
    assert(away.failures == 1);
    clock += 1.seconds;
    replacement.recovery.retryRegionRecovery(); // read, and fails again
    assert(replacement.map(0).gameObjectAt(guid) is null);
    clock += 1.seconds;
    replacement.recovery.retryRegionRecovery();
    replacement.map(0).loadCell(home);
    auto resumed = replacement.map(0).gameObjectAt(guid);
    assert(resumed !is null && resumed.loot !is null && resumed.loot.gold == 25 && resumed.loot.owners[7],
        "the chest comes back opened, with what was left in it");
}

// A lost node supplies no bundle, but its durable additions still belong to the next owner.
unittest
{
    import dmangos.cluster.regions : CellRect;
    import dmangos.world.objects.gameobject : GameObjectTemplate;
    import dmangos.world.core.grid : cellCoordinate;
    import dmangos.world.tests.testclient : newCreationContext, newDatabase;
    import dmangos.world.tests.testdata : creatureInnkeeper;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    const at = Position(-8930, -120, 83.53f);
    const creature = CreatureSpawn(9_000_001, creatureInnkeeper, 0, at.x, at.y, at.z);
    const outside = CreatureSpawn(9_000_002, creatureInnkeeper, 0, at.x + 100, at.y, at.z);
    const door = GameObjectTemplate(entry: 9010, type: GameObjectType.door);
    context.worldData.gameObjectTemplates[door.entry] = door;
    const object = GameObjectSpawn(guid: 9_000_001, entry: door.entry, x: at.x, y: at.y, z: at.z);
    db.insertCreatureSpawn(creature);
    db.insertCreatureSpawn(outside);
    db.insertGameObjectSpawn(object);
    const x = cellCoordinate(at.x), y = cellCoordinate(at.y);
    const region = Region(1, 0, CellRect(x, y, x + 1, y + 1), 2, 2, RegionState.granted);
    ubyte[][uint] leaving;
    context.recovery.regionsChanged([region], null, null, leaving);
    auto map_ = context.map(0);
    map_.loadCell(cellKeyAt(at.x, at.y));
    const creatureGuid = makeGuid(HighGuid.unit, creature.entry, creature.guid);
    const objectGuid = makeGuid(HighGuid.gameObject, object.entry, object.guid);
    assert(cast(Creature) map_.findObject(creatureGuid) !is null);
    assert(cast(GameObject) map_.findObject(objectGuid) !is null);
    assert(outside.guid !in context.spawnIndex);
    const creatureCount = context.worldData.creatureSpawns.length, objectCount = context.worldData.gameObjectSpawns.length;
    context.recovery.regionsChanged([region], null, null, leaving);
    assert(context.worldData.creatureSpawns.length == creatureCount && context.worldData.gameObjectSpawns.length == objectCount);
}

// In a dungeon copy too a linked creature comes back (a boss's wipe or death brings its
// adds back): alive again at once, and no longer counted dead in the copy.
unittest
{
    import core.time : msecs, MonoTime;
    import dmangos.world.creatures.linking : LinkFlag;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields : UNIT_FIELD_HEALTH;
    import dmangos.auth.accounts : AccountLevel;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    const addAt = Position(-20, -383, 61), bossAt = Position(-25, -383, 61);
    context.worldData.creatureSpawns ~= CreatureSpawn(90080, creatureBanker, mapDeadmines, addAt.x, addAt.y, addAt.z);
    context.worldData.creatureCells[mapDeadmines][cellKeyAt(addAt.x, addAt.y)] ~= context.worldData.creatureSpawns.length - 1;
    context.worldData.creatureSpawns ~= CreatureSpawn(90081, creatureInnkeeper, mapDeadmines, bossAt.x, bossAt.y, bossAt.z);
    context.worldData.creatureCells[mapDeadmines][cellKeyAt(bossAt.x, bossAt.y)] ~= context.worldData.creatureSpawns.length - 1;
    context.worldData.creatureLinks.addGuid(90080, 90081, LinkFlag.respawnOnDeath);

    const outside = Position(deadminesEntrance[0], deadminesEntrance[1], deadminesEntrance[2]);
    auto hero = loggedIn(context, db, 7, "Varian", outside, AccountLevel.administrator, raceHuman, mapEasternKingdoms, 60);
    hero.say(".worldport 36 -18 -381 61");
    hero.write(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
    hero.read();
    auto m = context.dungeons.instanceMap(hero.session.character.instanceId);
    const addGuid = makeGuid(HighGuid.unit, creatureBanker, 90080);
    auto add = cast(Creature) m.findObject(addGuid);
    auto boss = cast(Creature) m.findObject(makeGuid(HighGuid.unit, creatureInnkeeper, 90081));
    assert(add !is null && boss !is null);
    void kill(Creature c)
    {
        c.values.setHealth(0u);
        m.creatureDeath(c);
    }
    kill(add);
    now += 100.msecs;
    context.update(now); // the deaths phase
    assert(!add.alive && context.dungeons.deadInInstance(m.instanceId, 90080));
    kill(boss);
    now += 1100.msecs;
    context.update(now);
    auto back = cast(Creature) m.findObject(addGuid);
    assert(back !is null && back.alive && !context.dungeons.deadInInstance(m.instanceId, 90080), "the add came back");
}

// "Reset all instances": the client offers it once told the player owns a dungeon to reset and which it left
// (`SMSG_UPDATE_INSTANCE_OWNERSHIP`, `SMSG_UPDATE_LAST_INSTANCE`); after the reset, it owns none.
unittest
{
    import std.algorithm.searching : canFind;
    import std.format : format;
    import dmangos.bytes : ByteReader;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.auth.accounts : AccountLevel;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    const outside = Position(deadminesEntrance[0], deadminesEntrance[1], deadminesEntrance[2]);
    auto hero = loggedIn(context, db, 7, "Varian", outside, AccountLevel.administrator, raceHuman, mapEasternKingdoms, 60);
    hero.read();
    uint value(ServerPacketRead[] packets, Opcode opcode)
    {
        foreach_reverse (p; packets)
            if (p.opcode == opcode)
                return ByteReader(p.body_).read!uint;
        assert(false, "not sent");
    }

    hero.say(".worldport 36 -18 -381 61");
    hero.write(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
    auto inside = hero.read();
    assert(value(inside, Opcode.SMSG_UPDATE_INSTANCE_OWNERSHIP) == 1, "bound to its copy");
    assert(!inside.canFind!(p => p.opcode == Opcode.SMSG_UPDATE_LAST_INSTANCE), "it left no dungeon");

    hero.say(format!".worldport 0 %s %s %s"(outside.x, outside.y, outside.z));
    hero.write(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
    auto out_ = hero.read();
    assert(value(out_, Opcode.SMSG_UPDATE_INSTANCE_OWNERSHIP) == 1);
    assert(value(out_, Opcode.SMSG_UPDATE_LAST_INSTANCE) == mapDeadmines, "the dungeon it left");

    hero.write(Opcode.CMSG_RESET_INSTANCES, null);
    auto reset = hero.read();
    assert(value(reset, Opcode.SMSG_INSTANCE_RESET) == mapDeadmines);
    assert(value(reset, Opcode.SMSG_UPDATE_INSTANCE_OWNERSHIP) == 0, "none left to reset");
}

// A helper that died on the node that borrowed it keeps its corpse and loot when that node loses the loan without a
// clean release (its lease lapsed, or the quorum's term changed) and gives it back with nothing in hand: the
// helper's home reads the death back from the database instead of losing the corpse.
unittest
{
    import dmangos.cluster.regions : CellRect, CreatureLease, Region, RegionState, creatureLeaseMap;
    import dmangos.world.core.grid : cellCoordinate;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields : UNIT_FIELD_HEALTH;

    auto db = newDatabase();
    auto clock = MonoTime.currTime;
    Region lease;
    WorldContext node(ushort id)
    {
        auto n = newCreationContext(db, (ref config) { config.cluster.nodeId = id; });
        n.clock = () => clock;
        n.cluster.creatureLease = (uint spawn) => spawn == lease.creature.spawn ? lease : Region.init;
        n.cluster.sendCreatureLoan = (CreatureLoan) {};
        return n;
    }
    auto home = node(1), borrower = node(2);
    borrower.startClock = home.startClock;
    borrower.startUnixTime = home.startUnixTime;
    const spawn = home.loans.loanSpawn(innkeeperSpawn, 0);
    assert(spawn !is null);
    const guid = makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn);
    const homeCell = cellKeyAt(spawn.x, spawn.y);
    home.cluster.ownsCell = (uint mapId, ulong cell) => !mapId && cell == homeCell;
    borrower.cluster.ownsCell = (uint, ulong) => false;
    home.map(0).loadCell(homeCell);
    assert(home.map(0).creatureAt(guid) !is null);

    const x = cellCoordinate(spawn.x), y = cellCoordinate(spawn.y);
    const loan = Region(50, creatureLeaseMap, CellRect(x, y, x + 1, y + 1), 2, 1, RegionState.granted, 0,
        CreatureLease(innkeeperSpawn, 0));
    Region lending = loan;
    lending.owner = 1;
    lending.state = RegionState.revoking;
    lending.next = 2;
    lease = lending;
    const lent = home.loans.releaseCreatureLoan(lending);
    assert(lent.length, "lent alive");
    lease = loan;
    ubyte[][uint] leaving;
    borrower.recovery.regionsChanged([loan], null, [loan.id: lent], leaving);
    auto there = borrower.map(0);
    auto helper = there.creatureAt(guid);
    assert(helper !is null && helper.alive);

    helper.values.setHealth(0u);
    helper.die(there, borrower.unixTime);
    helper.loot = new Loot(helper.guid, null);
    helper.loot.gold = 25;
    helper.loot.owners[7] = true;
    helper.corpseTimer = 60_000; // the test innkeeper's spawn has no respawn time to keep a corpse for
    helper.respawnAt = borrower.unixTime + 300;
    borrower.deadCreatures.saveNewCorpse(helper);
    assert(db.loadOutdoorCorpses().length == 1);

    // The borrower's lease lapses and comes back (or the term changes): it loses the loan, then holds it again.
    borrower.recovery.regionsChanged(null, [loan], null, leaving);
    assert(there.creatureAt(guid) is null);
    borrower.recovery.regionsChanged([loan], null, null, leaving);

    // The coordinator sends the helper home; the borrower has nothing to send with it.
    Region returning = loan;
    returning.creature.returning = true;
    returning.state = RegionState.revoking;
    returning.next = 1;
    lease = returning;
    const back = borrower.loans.releaseCreatureLoan(returning);
    returning.owner = 1;
    returning.state = RegionState.granted;
    returning.next = 0;
    lease = returning;
    home.recovery.regionsChanged([returning], null, [returning.id: back], leaving);
    auto corpse = home.map(0).creatureAt(guid);
    assert(corpse !is null && !corpse.alive, "dead at home, not risen");
    assert(corpse.loot !is null && corpse.loot.gold == 25 && 7 in corpse.loot.owners, "with its loot");
}

// A database script's quest credit for a player another worker simulates (the player's region and the script's went
// to two different survivors) reaches the player there, once: a kill credit, and an explored area.
unittest
{
    import dmangos.cluster.protocol : ScriptQuestCredit;
    import dmangos.world.creatures.dbscripts : DbScriptStep, DbScriptType, ScriptCommand;
    import dmangos.world.character.quests : Quest, QuestState;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    enum uint relay = 530, explore = 531, questId = 9420, area = 9421, credited = 12346;
    auto db = newDatabase();
    auto scripted = newCreationContext(db, (ref config) { config.cluster.nodeId = 1; });
    auto elsewhere = newCreationContext(db, (ref config) { config.cluster.nodeId = 2; });
    Quest q = {id: questId, method: 2, maxLevel: 60, title: "Greet", specialFlags: 0x20};
    q.reqCreatureOrGoId[0] = credited;
    q.reqCreatureOrGoCount[0] = 2;
    Quest witness = {id: area, method: 2, maxLevel: 60, title: "Witness", specialFlags: 0x02};
    foreach (node; [scripted, elsewhere])
    {
        node.worldData.quests.quests[questId] = q;
        node.worldData.quests.quests[area] = witness;
    }
    scripted.worldData.dbScripts.add(DbScriptType.relay, DbScriptStep(relay, 0, 0, ScriptCommand.killCredit, credited));
    scripted.worldData.dbScripts.add(DbScriptType.relay, DbScriptStep(explore, 0, 0, ScriptCommand.questExplored, area));
    auto anduin = loggedIn(elsewhere, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
    anduin.session.character.quests.add(elsewhere.worldData.quests.quests[questId]);
    anduin.session.character.quests.add(elsewhere.worldData.quests.quests[area]);
    const player = anduin.session.state.guid;

    ScriptQuestCredit[] sent;
    ushort[] to;
    scripted.cluster.scriptQuestCreditElsewhere = (ushort node, const ref ScriptQuestCredit credit) {
        to ~= node;
        sent ~= credit;
    };
    scripted.remotePlayers.lastHeard[player] = typeof(scripted.remotePlayers).Heard(2, MonoTime.currTime, 10); // presence: the player is on node 2
    auto map = scripted.map(0);
    const spawn = scripted.loans.loanSpawn(innkeeperSpawn, 0);
    map.loadCell(cellKeyAt(spawn.x, spawn.y));
    auto keeper = cast(Creature) map.findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
    assert(keeper !is null);
    assert(scripted.startScript(DbScriptType.relay, relay, map, keeper.guid, player));
    assert(scripted.startScript(DbScriptType.relay, explore, map, keeper.guid, player));
    scripted.dbScripts.updateScripts(0);
    assert(sent.length == 2 && to == [2, 2] && sent[0].player == player && sent[1].player == player);
    assert(sent[0].kind == ScriptQuestCredit.Kind.kill && sent[0].quest == credited);
    assert(sent[1].kind == ScriptQuestCredit.Kind.explored && sent[1].quest == area);
    // The direct notification overtakes the older one after a handoff.
    elsewhere.scriptCredits.arrived(sent[1]);
    elsewhere.scriptCredits.arrived(sent[0]);
    const me = anduin.session.state;
    assert(me.questStatus[questId].mobCount[0] == 1, "the kill, credited where the player plays");
    assert(me.questStatus[area].status == QuestState.complete, "and the explored area");

    // Sent again (a resend after a reconnect), the kill is not counted twice.
    elsewhere.scriptCredits.arrived(sent[0]);
    assert(me.questStatus[questId].mobCount[0] == 1 && me.questStatus[questId].status != QuestState.complete);

    // A delayed step is checkpointed outdoors. Lose the sender's notification after its final cursor commits.
    enum delayed = relay + 2;
    scripted.worldData.dbScripts.add(DbScriptType.relay, DbScriptStep(delayed, 1000, 0, ScriptCommand.killCredit, credited));
    assert(scripted.startScript(DbScriptType.relay, delayed, map, keeper.guid, player));
    scripted.dbScripts.updateScripts(0);
    assert(db.loadOutdoorScripts(scripted.config.realmId).length == 1);
    scripted.dbScripts.updateScripts(1000);
    assert(!db.loadOutdoorScripts(scripted.config.realmId).length);
    const pending = db.pendingScriptQuestCredits(scripted.config.realmId);
    assert(pending.length == 1 && sent.length == 3 && sent[2] == pending[0]);
    elsewhere.cluster.scriptQuestCreditElsewhere = scripted.cluster.scriptQuestCreditElsewhere;
    elsewhere.scriptCredits.poll(MonoTime.currTime);
    assert(me.questStatus[questId].mobCount[0] == 2 && me.questStatus[questId].status == QuestState.complete);
    assert(db.questRows[7][questId].mobCount[0] == 2 && !db.pendingScriptQuestCredits(scripted.config.realmId).length);
    elsewhere.scriptCredits.arrived(sent[2]);
    assert(!db.consumeScriptQuestCredit(scripted.config.realmId, sent[2], null));
}

// A node's gameplay messages are numbered from its incarnation, not the wall clock: a start after the clock stepped
// back (its recorded incarnation one above the last) still numbers above everything the last start sent.
unittest
{
    import dmangos.world.tests.testclient : newCreationContext, newDatabase;

    auto db = newDatabase();
    auto before = newCreationContext(db, (ref config) { config.cluster.nodeId = 3; });
    before.nextGameplaySequence(); // a value issued before joining the cluster
    before.incarnation = 1_795_631_257_169;
    ulong last;
    foreach (_; 0 .. 1_100_000)
        last = before.nextGameplaySequence();
    auto after = newCreationContext(db, (ref config) { config.cluster.nodeId = 3; });
    after.incarnation = before.incarnation + 1;
    assert(after.nextGameplaySequence() > last);
    assert(newCreationContext(db).nextGameplaySequence() != 0, "outside a cluster, from the clock as before");
}

// A gathering node's roll that keeps its placement, committed though its answer was lost, still brings the node back:
// the next pass reads the selection again instead of leaving the node away until its cell next loads.
unittest
{
    import dmangos.world.data.database : GameObjectPoolState, WorldDatabase;
    import dmangos.world.objects.gameobject : GameObjectTemplate;
    import dmangos.world.tests.testclient;
    import dmangos.world.data.worlddata : PoolChooser;
    import std.typecons : AutoImplement;

    static abstract class AnswerLost : WorldDatabase
    {
        WorldDatabase inner;
        bool loseNext;

        this(WorldDatabase inner) { this.inner = inner; }

        override bool updateGameObjectPoolState(uint realm, uint pool, const ref GameObjectPoolState state,
            uint exhaustedChest)
        {
            const changed = inner.updateGameObjectPoolState(realm, pool, state, exhaustedChest);
            if (loseNext && changed)
            {
                loseNext = false;
                return false; // the retry on a new connection matched no row: the first attempt had committed
            }
            return changed;
        }
    }
    enum string forward(C, alias method) = "return inner." ~ __traits(identifier, method) ~ "(args);";
    alias Flaky = AutoImplement!(AnswerLost, forward);

    enum uint pool = 101, entry = 8012, realm = 9;
    enum kind = PoolMember.Kind.gameObject;
    auto db = newDatabase();
    auto flaky = new Flaky(db);
    auto clock = MonoTime.currTime;
    const spawn = GameObjectSpawn(96, entry, 0, -8930, -120, 83.53, respawnSeconds: 30);
    auto client = testClientData();
    auto data = testWorldData(client);
    GameObjectTemplate vein = {entry: entry, type: GameObjectType.chest};
    vein.data[3] = 1;
    data.gameObjectTemplates[entry] = vein;
    data.pools = new PoolChooser;
    data.pools.limits[pool] = 1;
    data.pools.add(pool, PoolMember(kind, spawn.guid));
    data.gameObjectCells[0][cellKeyAt(spawn.x, spawn.y)] ~= data.gameObjectSpawns.length;
    data.gameObjectSpawns ~= spawn;
    auto rng = Random(13);
    data.pools.choose(rng);
    WorldConfig config;
    config.realmId = realm;
    config.cluster.nodeId = 1;
    auto node = new WorldContext(config, flaky, data, client);
    node.startUnixTime = 2_000_000_000L;
    node.startClock = clock;
    node.clock = () => clock;
    const guid = makeGuid(HighGuid.gameObject, spawn.entry, spawn.guid);
    const home = cellKeyAt(spawn.x, spawn.y);
    auto map = node.map(0);
    map.loadCell(home);
    auto used = map.gameObjectAt(guid);
    assert(used !is null);
    map.gameObjectUsedUp(used);
    assert(map.gameObjectAt(guid) is null);

    clock += 31.seconds;
    flaky.loseNext = true;
    node.deadCreatures.respawnDue(clock); // the only member is rolled again, kept, and the answer lost
    assert(db.loadGameObjectPoolStates(realm)[pool].placements[0].due == 0, "the roll committed");
    assert(map.gameObjectAt(guid) is null);
    clock += 1.seconds;
    node.deadCreatures.respawnDue(clock);
    assert(map.gameObjectAt(guid) !is null, "back, by the selection read again");
}

// An outdoor summon's corpse row that expired with no worker to release it goes from the database within the hour.
unittest
{
    import dmangos.world.tests.testclient : newCreationContext, newDatabase;

    auto db = newDatabase();
    auto clock = MonoTime.currTime;
    auto node = newCreationContext(db, (ref config) { config.cluster.nodeId = 1; });
    node.clock = () => clock;
    const now = node.unixTime;
    db.saveInstanceCorpse(InstanceCorpseRecord(0, temporaryCounterStart + 5, now - 7200, ""), 0);
    db.saveInstanceCorpse(InstanceCorpseRecord(0, temporaryCounterStart + 6, now + 60, ""), 0);
    node.purgeExpiredOutdoorCorpses();
    const kept = db.loadOutdoorCorpses();
    assert(kept.length == 1 && kept[0].spawn == temporaryCounterStart + 6, "only the expired one goes");
    db.saveInstanceCorpse(InstanceCorpseRecord(0, temporaryCounterStart + 7, now - 7200, ""), 0);
    node.purgeExpiredOutdoorCorpses();
    assert(db.loadOutdoorCorpses().length == 2, "once an hour");
    clock += 3601.seconds;
    node.purgeExpiredOutdoorCorpses();
    assert(db.loadOutdoorCorpses().length == 1);
}

// `.announce` puts a light red <GM> badge and the author's green name before the message, then " broadcasts: " in
// white, to everyone's chat; `.wannounce` the name with a colon, in the middle of everyone's screen. Nothing is said
// without a message. `.gmannounce` reaches the staff only.
unittest
{
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.protocol.packet : packet;
    import dmangos.protocol.teleport : ServerAreaTriggerMessage;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.testclient;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto gm = loggedIn(context, db, 7, "Varian", Position(-8949, -132, 83), AccountLevel.administrator);
    auto listener = loggedIn(context, db, 8, "Anduin", Position(-8949, -130, 83));
    gm.read();
    listener.read();

    gm.say(".announce The bank closes soon");
    assert(systemMessages(listener.read()) == ["|cffff6060<GM>|r|c1f40af20Varian|r|cffffffff broadcasts: |r"
        ~ "The bank closes soon"]);

    gm.say(".wannounce Gates open");
    const screen = listener.read();
    assert(screen.length == 1 && screen[0].opcode == Opcode.SMSG_AREA_TRIGGER_MESSAGE);
    const shown = "|cffff6060<GM>|r|c1f40af20Varian:|r Gates open";
    assert(screen[0].body_ == packet(ServerAreaTriggerMessage(shown)).body_);

    gm.say(".announce");
    assert(systemMessages(listener.read()).length == 0);

    // `.gmannounce` the same, " tells staff: " for " broadcasts: ", to the staff only.
    auto colleague = loggedIn(context, db, 9, "Jaina", Position(-8949, -128, 83), AccountLevel.administrator);
    gm.read();
    listener.read();
    colleague.read();
    gm.say(".gmannounce Restart at noon");
    const toStaff = "|cffff6060<GM>|r|c1f40af20Varian|r|cffffffff tells staff: |rRestart at noon";
    assert(systemMessages(colleague.read()) == [toStaff]);
    assert(systemMessages(listener.read()).length == 0);
}

// 3.3.5a (patch 3.2.0): a raid lock extended outlasts the reset as an ordinary one; an ordinary one expires (it locks
// no more but may be extended again, its copy and dead kept); an expired one goes at the next reset, its copy with it.
unittest
{
    import dmangos.world.data.database : BindExtensionRecord;
    import dmangos.world.instances.dungeons : Dungeons;
    import dmangos.world.tests.testclient : newCreationContext, newDatabase;
    import dmangos.world.tests.testdata : mapMoltenCore;

    alias X = Dungeons.BindExtension;
    auto db = newDatabase();
    auto w = newCreationContext(db);
    auto now = MonoTime.currTime;
    w.clock = () => now;
    auto d = w.dungeons;
    d.extendsLocks = true; // 3.3.5a's rule, tried on this version's data
    enum ulong ann = 1, bob = 2, cat = 3;
    const key = Dungeons.bindKey(mapMoltenCore, ubyte(0));
    const a = d.instanceFor(ann, mapMoltenCore), b = d.instanceFor(bob, mapMoltenCore);
    const c = d.instanceFor(cat, mapMoltenCore);
    assert(a && b && c && a != b && d.instances[a].resetAt > w.unixTime);
    d.instances[a].dead[64] = true;
    d.revokeBind(cat, key);
    assert(d.extendLock(ann, mapMoltenCore, 0, extend: true) && d.extensionOf(ann, a) == X.extended);
    assert(!d.extendLock(cat, mapMoltenCore, 0, extend: true), "no bind, nothing to extend");
    void toReset()
    {
        now += (d.instances[a].resetAt - w.unixTime + 1).seconds;
        d.unloadEmptyInstances(now);
    }

    toReset();
    assert(c !in d.instances, "nobody bound: reset");
    assert(d.bindsOf(ann).get(key, 0) == a && d.extensionOf(ann, a) == X.normal && 64 in d.instances[a].dead);
    assert(d.instances[a].resetAt > w.unixTime, "on till the next reset");
    assert(key !in d.bindsOf(bob) && d.expiredBindsOf(bob) == [b] && b in d.instances);
    assert(db.loadInstances().extensions == [BindExtensionRecord(cast(uint) bob, b, X.expired)]);
    assert(d.extendLock(bob, mapMoltenCore, 0, extend: true), "an expired ID extended locks again");
    assert(d.bindsOf(bob).get(key, 0) == b && d.extensionOf(bob, b) == X.normal);

    toReset();
    assert(key !in d.bindsOf(ann) && key !in d.bindsOf(bob) && a in d.instances && b in d.instances);
    assert(d.extensionOf(ann, a) == X.expired && d.extensionOf(bob, b) == X.expired);

    toReset();
    assert(a !in d.instances && b !in d.instances && d.expiredBindsOf(ann).length == 0);
    assert(db.loadInstances().extensions.length == 0 && db.loadInstances().binds.length == 0);
}
