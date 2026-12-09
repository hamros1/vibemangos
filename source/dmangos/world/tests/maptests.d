/**
 * The tests of a map: who sees whom, cells, visibility, movement updates and the packets that follow. Moved out of `dmangos.world.core.map`, which keeps the code.
 */
module dmangos.world.tests.maptests;

version (unittest):

import std.typecons : Flag, No, Yes;
import dmangos.vmap.math : Vector3;
import core.time : Duration, MonoTime, msecs, seconds, usecs;
import std.algorithm.searching : canFind;
import std.random : Random, unpredictableSeed;
import dmangos.events : EventQueue;
import dmangos.store : SlotBits, Store;
import dmangos.serialization : serialize;
import dmangos.bytes : ByteWriter;
import dmangos.clientversion : isWotlk;
import dmangos.protocol.packet : Packet;
import dmangos.world.creatures.npchandlers : NpcFlag;
import dmangos.world.objects.movement : Position;
import dmangos.world.core.grid : cellCoordinate, cellKey, cellKeyAt, noCell;
import dmangos.world.creatures.ai : LinkEvent;
import dmangos.world.combat.unit : UnitRef;
import dmangos.world.creatures.creature : Creature, TempSpawnType;
import dmangos.world.objects.elevators : ElevatorPath;
import dmangos.world.objects.gameobject : GameObject, GameObjectTemplate, GameObjectType, goStateReady;
import dmangos.world.objects.collision : GameObjectCollision;
import dmangos.world.objects.elevators : DockRoute;
import dmangos.world.creatures.motion : MotionWorld;
import dmangos.world.objects : counterOf, highGuidOf, makeGuid, maxUpdatePacketBytes, seenByEveryone, seenByOwner,
    UpdateData, UpdatePacket, UpdateValues;
import dmangos.world.session.opcodes : Opcode;
import dmangos.world.session.packets : ServerDestroyObject;
import dmangos.world.character.player : DeathState, PlayerState;
import dmangos.world.character.quests : QuestSpawnPhase;
import dmangos.world.objects.updatefields : GAMEOBJECT_FACING, GAMEOBJECT_STATE, TypeId, UNIT_FIELD_FACTIONTEMPLATE, UNIT_FIELD_FLAGS;
import dmangos.world.cluster.migration : decodeBundle, encodeBundle, Migrant, MigrantKind;
import dmangos.world.cluster.replication : decodeSlots, encodeMotion, encodePlayerSlots, encodePlayerState, encodeSlots, encodeState, Replica,
    Replicable, Replicator;
import dmangos.world.core.terrain : defaultHeightSearch, defaultWaterSearch, invalidHeightValue, LiquidData,
    LiquidStatus, Terrain;
import dmangos.world.core.map;

import std.algorithm.searching : count;
import dmangos.auth.accounts : AccountLevel;
import dmangos.world.character.player : CharacterData;
import dmangos.world.character.playercreate : CharacterBuilder, CreationSettings, KnownAbilities;
import dmangos.world.tests.testdata;

/// A player that records what it is sent.
private final class Watcher : Inhabitant
{
    PlayerState player;
    Opcode[] received;

    this(uint guid, Position position)
    {
        auto client = testClientData();
        auto world = testWorldData(client);
        CharacterData c;
        c.guid = guid;
        c.race = raceHuman;
        c.classId = classWarrior;
        c.level = 1;
        c.position = position;
        KnownAbilities abilities;
        new CharacterBuilder(world, client, CreationSettings.init, () => 1u).loadAbilities(c.race, c.classId,
            c.level, AccountLevel.player, null, null, abilities);
        player = new PlayerState(c, abilities, world, client, testItemGuids());
    }

    @property const(PlayerState) state() const
    {
        return player;
    }

    uint kind;          // the version of its block others get (as a group would set it)
    size_t built;       // how often its create block was built

    UpdateData appearanceFor(const Inhabitant viewer, uint serverTime) const
    {
        ++(cast() this).built;
        return player.createForOthers(serverTime, false);
    }

    uint appearanceKind(const Inhabitant viewer) const
    {
        return (cast(const Watcher) viewer).kind == kind ? 0 : 1;
    }

    void deliver(Opcode opcode, const(ubyte)[] body_)
    {
        received ~= opcode;
    }

    void deliver(const Packet packet) { deliver(packet.opcode, packet.body_); }

    void moveTo(float x, float y)
    {
        player.movement.position.x = x;
        player.movement.position.y = y;
    }

    Opcode[] take()
    {
        auto got = received;
        received = null;
        return got;
    }
}


unittest
{
    // A stealthed player: its group and its side see it, an enemy only when it detects it.
    const hidden = PlayerView(2, true, false, false, false, true);
    const enemy = PlayerView(1, true), gm = PlayerView(3, true, false, true);
    assert(!playerSees(enemy, hidden, () => VisibilityFacts(false, false, float.infinity, false)));
    assert(playerSees(enemy, hidden, () => VisibilityFacts(false, false, float.infinity, true)));
    assert(playerSees(enemy, hidden, () => VisibilityFacts(false, true, float.infinity, false)));
    assert(playerSees(enemy, hidden, () => VisibilityFacts(true, false, float.infinity, false)));
    assert(playerSees(gm, hidden, () => VisibilityFacts(false, false, float.infinity, false)));
    assert(playerSees(hidden, hidden, () => VisibilityFacts.init));
    // A ghost of its side sees it only near its corpse, as any living player.
    const ghost = PlayerView(4, false, true);
    assert(!playerSees(ghost, hidden, () => VisibilityFacts(false, true, 100, true)));
    assert(playerSees(ghost, hidden, () => VisibilityFacts(false, true, 10, true)));
    // Phases: only players sharing one see each other, a group member and a game master alike.
    auto phased = PlayerView(5, true);
    phased.phases = 2;
    auto both = PlayerView(6, true, false, true);
    both.phases = 1 | 2;
    assert(!playerSees(enemy, phased, () => VisibilityFacts(true, true)) && !playerSees(phased, enemy, () => VisibilityFacts(true, true)));
    assert(!playerSees(gm, phased, () => VisibilityFacts.init), "a game master's tag does not cross phases");
    assert(playerSees(both, phased, () => VisibilityFacts.init) && playerSees(phased, both, () => VisibilityFacts.init));
    assert(playerSees(phased, phased, () => VisibilityFacts.init), "itself");
}

unittest
{
    auto map = new Map(0, MapSettings.init, () => 1000u);
    auto alice = new Watcher(1, Position(0, 0, 0));
    auto bob = new Watcher(2, Position(50, 0, 0));
    auto carol = new Watcher(3, Position(500, 0, 0));

    // Joining: those in sight are introduced to each other.
    map.add(alice);
    assert(alice.take() == []);
    map.add(bob);
    assert(map.seeEachOther(1, 2) && map.seeEachOther(2, 1));
    assert(alice.take() == [Opcode.SMSG_COMPRESSED_UPDATE_OBJECT]
        && bob.take() == [Opcode.SMSG_COMPRESSED_UPDATE_OBJECT]);
    map.add(carol);
    assert(!map.seeEachOther(1, 3) && carol.take() == [] && map.population == 3);

    // Messages: to watchers, or to everyone in range.
    const ubyte[1] body_ = [1];
    map.sendToWatchers(bob, Opcode.MSG_MOVE_HEARTBEAT, body_);
    assert(alice.take() == [Opcode.MSG_MOVE_HEARTBEAT] && bob.take() == [] && carol.take() == []);
    map.sendInRange(Position(0, 0, 0), 25, Opcode.SMSG_MESSAGECHAT, body_);
    assert(alice.take() == [Opcode.SMSG_MESSAGECHAT] && bob.take() == [], "bob is 50 yards away");
    assert(map.near(Position(400, 0, 0), 150) == [cast(Inhabitant) carol]);
    assert(map.watchers(alice) == [cast(Inhabitant) bob] && map.watchers(carol).length == 0);

    // Small moves do not recompute visibility; crossing the distance does, both ways.
    bob.moveTo(55, 0);
    map.relocated(bob);
    assert(alice.take() == [] && bob.take() == []);
    bob.moveTo(450, 0);
    map.relocated(bob);
    assert(!map.seeEachOther(1, 2) && map.seeEachOther(2, 3));
    assert(alice.take() == [Opcode.SMSG_UPDATE_OBJECT], "an out-of-range block");
    assert(bob.take().length == 2 && carol.take() == [Opcode.SMSG_COMPRESSED_UPDATE_OBJECT]);

    // Leaving: those who saw the player destroy it.
    map.remove(bob);
    assert(carol.take() == [Opcode.SMSG_DESTROY_OBJECT] && alice.take() == [] && map.population == 2);
    assert(map.find(2) is null && map.find(1) is alice);
}

/// An invisible player is worked out again once a second, as a stealthed one is: an enemy who comes to see through
/// it (See Invisibility) without moving sees it within the second (design audit A2).
unittest
{
    import core.time : msecs;
    import dmangos.world.spells.auras : makeAura;
    import dmangos.world.spells.ids : AuraType, SpellEffect;
    import dmangos.world.spells : SpellInfo;

    auto map = new Map(0, MapSettings.init, () => 1000u);
    auto alice = new Watcher(1, Position(0, 0, 0));
    auto bob = new Watcher(2, Position(5, 0, 0));
    map.add(alice);
    map.add(bob);
    bool detected;
    map.visibilityFacts = (ulong viewer, ulong seen, Position seenAt) => VisibilityFacts(false, false,
        float.infinity, detected);

    auto invisibility = SpellInfo(11392);
    invisibility.effect[0] = SpellEffect.applyAura;
    invisibility.casting.applyAuraName[0] = AuraType.modInvisibility;
    bool isNew;
    alice.player.auras.apply(makeAura(&invisibility, alice.player.guid, 60, -1, Yes.positive, [100, 0, 0]),
        alice.player.values, isNew);
    map.refreshVisibility(alice);
    assert(!map.seeEachOther(2, 1) && map.seeEachOther(1, 2), "bob does not see her; she sees him");

    detected = true; // bob sees through it now, neither moving
    map.update(1100.msecs);
    assert(map.seeEachOther(2, 1), "worked out again within the second");
}

/// Far Sight: a player sees from its eye (here a player far off), and is still seen where it stands.
unittest
{
    import dmangos.world.objects.updatefields : PLAYER_FARSIGHT;

    auto map = new Map(0, MapSettings.init, () => 1000u);
    auto alice = new Watcher(1, Position(0, 0, 0));
    auto bob = new Watcher(2, Position(50, 0, 0));
    auto carol = new Watcher(3, Position(500, 0, 0));
    map.add(alice);
    map.add(bob);
    map.add(carol);

    alice.player.values.set!PLAYER_FARSIGHT(carol.player.guid);
    map.refreshVisibility(alice);
    assert(map.seeEachOther(1, 3) && !map.seeEachOther(1, 2), "alice sees what is near her eye, not bob");
    assert(map.seeEachOther(2, 1) && !map.seeEachOther(3, 1), "bob still sees her; carol does not");

    // Bob moving far enough to work out his sight again does not take alice from him, nor carol from her.
    bob.moveTo(70, 0);
    map.relocated(bob);
    assert(map.seeEachOther(2, 1) && map.seeEachOther(1, 3));

    alice.player.values.set!PLAYER_FARSIGHT(0UL);
    map.refreshVisibility(alice);
    assert(map.seeEachOther(1, 2) && !map.seeEachOther(1, 3) && map.seeEachOther(2, 1));
}

/// Creatures and game objects: cells load when a player comes near, and objects come and go with sight.
unittest
{
    import dmangos.world.objects.updatefields : TypeId;

    static final class Thing : MapObject
    {
        ulong id;
        Position at;
        UpdateValues values = UpdateValues(TypeId.gameObject);
        this(ulong id, Position at) { this.id = id; this.at = at; }
        ref UpdateValues fields() { return values; }
        @property ulong guid() const { return id; }
        @property Position position() const { return at; }
        UpdateData appearance(uint) const
        {
            import dmangos.world.objects : MovementBlock, UpdateFlags, UpdateType;
            import dmangos.world.objects.updatefields : Visibility;

            UpdateData update;
            MovementBlock block;
            block.flags = UpdateFlags.hasPosition;
            auto values = UpdateValues(TypeId.gameObject);
            update.addCreate(UpdateType.createObject, id, block, values, Visibility.public_);
            return update;
        }
    }

    ulong[] loaded;
    MapObject[] spawner(uint, ulong cell)
    {
        loaded ~= cell;
        if (cell == cellKeyAt(10, 0))
            return [new Thing(0xF110_0000_0000_0001, Position(10, 0, 0)),
                new Thing(0xF110_0000_0000_0002, Position(60, 0, 0))];
        return null;
    }

    auto map = new Map(0, MapSettings.init, () => 1000u, &spawner);
    auto alice = new Watcher(1, Position(0, 0, 0));
    map.add(alice);
    assert(map.objectCount == 2 && map.seesObject(1, 0xF110_0000_0000_0001)
        && map.seesObject(1, 0xF110_0000_0000_0002));
    assert(alice.take() == [Opcode.SMSG_UPDATE_OBJECT], "both objects in one packet");
    const cellsLoaded = loaded.length;

    // Walking 120 yards on: the first object is out of sight, the second still in; nothing loads twice.
    alice.moveTo(120, 0);
    map.relocated(alice);
    assert(!map.seesObject(1, 0xF110_0000_0000_0001) && map.seesObject(1, 0xF110_0000_0000_0002));
    assert(alice.take() == [Opcode.SMSG_UPDATE_OBJECT], "an out-of-range block");
    alice.moveTo(0, 0);
    map.relocated(alice);
    assert(map.seesObject(1, 0xF110_0000_0000_0001) && map.objectCount == 2);
    foreach (cell; loaded)
        assert(loaded.count(cell) == 1, "a cell is loaded once");
    assert(loaded.length >= cellsLoaded);
}

/// Objects that move: they tick, change cell, and come into and out of sight as they go.
unittest
{
    import dmangos.world.creatures.motion : MotionWorld;
    import dmangos.world.objects.updatefields : TypeId;

    static final class Walker : Moving
    {
        Position at;
        UpdateValues values = UpdateValues(TypeId.unit);
        this(Position at) { this.at = at; }
        ref UpdateValues fields() { return values; }
        @property ulong guid() const { return 0xF130_0000_0000_0009; }
        @property Position position() const { return at; }
        UpdateData appearance(uint) const
        {
            import dmangos.world.objects : MovementBlock, UpdateFlags, UpdateType;
            import dmangos.world.objects.updatefields : Visibility;

            UpdateData update;
            MovementBlock block;
            block.flags = UpdateFlags.hasPosition;
            auto values = UpdateValues(TypeId.unit);
            update.addCreate(UpdateType.createObject, guid, block, values, Visibility.public_);
            return update;
        }

        /// East at 100 yards a second, telling whoever sees it.
        @property bool resting() const { return false; }

        void tick(MotionWorld world, int diff)
        {
            at.x += diff / 10.0f;
            const ubyte[1] body_ = [0];
            world.sendToObservers(guid, Opcode.SMSG_MONSTER_MOVE, body_);
        }
    }

    import core.time : msecs;

    auto walker = new Walker(Position(0, 0, 0));
    MapObject[] spawner(uint, ulong cell)
    {
        return cell == cellKeyAt(0, 0) ? [cast(MapObject) walker] : null;
    }

    auto map = new Map(0, MapSettings.init, () => 1000u, &spawner);
    auto alice = new Watcher(1, Position(50, 0, 0));
    map.add(alice);
    assert(map.seesObject(1, walker.guid) && alice.take() == [Opcode.SMSG_UPDATE_OBJECT]);

    // Under a millisecond waits for the next tick; then it moves, and those who see it hear of it.
    map.update(500.usecs);
    assert(walker.at.x == 0 && alice.take() == []);
    map.update(600.usecs);
    assert(walker.at.x == 0.1f && alice.take() == [Opcode.SMSG_MONSTER_MOVE]);

    // 200 yards east: out of alice's sight, in its new cell.
    map.update(2000.msecs);
    assert(!map.seesObject(1, walker.guid) && alice.take() == [Opcode.SMSG_MONSTER_MOVE, Opcode.SMSG_UPDATE_OBJECT]);
    assert(map.objectsNear(walker.position, 1) == [cast(MapObject) walker]);
    assert(map.objectsNear(Position(0, 0, 0), 5).length == 0);

    // Alice follows; it comes back into sight when she does.
    alice.moveTo(210, 0);
    map.relocated(alice);
    assert(map.seesObject(1, walker.guid) && alice.take() == [Opcode.SMSG_UPDATE_OBJECT]);
}

/// Arriving in a crowd: the newcomer's block is built once per kind of viewer, and theirs reach it batched.
unittest
{
    auto map = new Map(0, MapSettings.init, () => 1000u);
    Watcher[] crowd;
    foreach (uint i; 1 .. 5)
    {
        crowd ~= new Watcher(i, Position(i, 0, 0));
        map.add(crowd[$ - 1]);
    }
    crowd[3].kind = 1; // in another group than the newcomer
    foreach (w; crowd)
    {
        w.take();
        w.built = 0;
    }

    auto newcomer = new Watcher(9, Position(0, 1, 0));
    map.add(newcomer);
    assert(newcomer.built == 2, "one build for the three like it, one for the one in another group");
    assert(newcomer.take() == [Opcode.SMSG_COMPRESSED_UPDATE_OBJECT], "the four blocks in one packet");
    foreach (w; crowd)
        assert(w.take() == [Opcode.SMSG_COMPRESSED_UPDATE_OBJECT] && w.built == 1);
}

/// Ownership: unowned cells do not spawn; a released region's objects go, and come back when regained.
unittest
{
    import dmangos.world.objects.updatefields : TypeId;

    static final class Stone : MapObject
    {
        ulong id;
        Position at;
        UpdateValues values = UpdateValues(TypeId.gameObject);
        this(ulong id, Position at) { this.id = id; this.at = at; }
        ref UpdateValues fields() { return values; }
        @property ulong guid() const { return id; }
        @property Position position() const { return at; }
        UpdateData appearance(uint) const
        {
            import dmangos.world.objects : MovementBlock, UpdateFlags, UpdateType;
            import dmangos.world.objects.updatefields : Visibility;

            UpdateData update;
            MovementBlock block;
            block.flags = UpdateFlags.hasPosition;
            auto values = UpdateValues(TypeId.gameObject);
            update.addCreate(UpdateType.createObject, id, block, values, Visibility.public_);
            return update;
        }
    }

    enum ulong west = 0xF110_0000_0000_0001, east = 0xF110_0000_0000_0002;
    MapObject[] spawner(uint, ulong cell)
    {
        if (cell == cellKeyAt(-10, 0))
            return [new Stone(west, Position(-10, 0, 0))];
        if (cell == cellKeyAt(10, 0))
            return [new Stone(east, Position(10, 0, 0))];
        return null;
    }
    bool eastOwned = false;
    bool owns(ulong cell)
    {
        return cell != cellKeyAt(10, 0) || eastOwned;
    }

    auto map = new Map(0, MapSettings.init, () => 1000u, &spawner, null, &owns);
    auto alice = new Watcher(1, Position(0, 0, 0));
    map.add(alice);
    alice.take();
    assert(map.findObject(west) !is null && map.findObject(east) is null, "the east cell is not this node's");

    // The east cell is gained: alice sees its stone without moving.
    eastOwned = true;
    map.ownershipGained();
    assert(map.findObject(east) !is null && map.seesObject(1, east) && alice.take() == [Opcode.SMSG_UPDATE_OBJECT]);

    // It is lost again: the stone goes, and alice is told.
    eastOwned = false;
    map.release((ulong cell) => cell == cellKeyAt(10, 0));
    assert(map.findObject(east) is null && !map.seesObject(1, east) && map.findObject(west) !is null);
    assert(alice.take() == [Opcode.SMSG_UPDATE_OBJECT], "an out-of-range block");
    assert(map.objectCount == 1);
}

/// Replication: another node's player sees this node's objects, their changes and moves, and their going.
unittest
{
    import dmangos.world.creatures.motion : MotionWorld;
    import dmangos.world.objects : MovementBlock, UpdateFlags;
    import dmangos.world.cluster.replication : Replicable, Replicator;
    import dmangos.world.objects.updatefields;

    // An owned object that the test moves by hand.
    static final class Boar : Replicable, Moving
    {
        Position at;
        UpdateValues values = UpdateValues(TypeId.unit);
        this(Position at)
        {
            this.at = at;
            values.set!OBJECT_FIELD_GUID(guid);
            values.setHealth(50u);
            values.clearChanges();
        }
        @property ulong guid() const { return 0xF130_0000_0000_0042; }
        @property Position position() const { return at; }
        ref UpdateValues fields() { return values; }
        MovementBlock motion(uint time) const
        {
            MovementBlock m;
            m.flags = UpdateFlags.all | UpdateFlags.living | UpdateFlags.hasPosition;
            m.info.position = at;
            m.info.time = time;
            return m;
        }
        UpdateData appearance(uint time) const
        {
            import dmangos.world.objects : UpdateType;

            UpdateData u;
            auto m = motion(time);
            u.addCreate(UpdateType.createObject, guid, m, values, seenByEveryone);
            return u;
        }
        void tick(MotionWorld, int) {}
        @property bool resting() const { return true; }
    }

    // Two maps as two nodes would hold them, with what goes between them carried at once.
    static final class Wire : Replicator
    {
        Map[ushort] node;
        ushort from;
        void create(ushort peer, uint, ulong cell, ulong guid, const(ubyte)[] state, ulong ownership) { node[peer].replicaCreated(owner: from, cell: cell, guid: guid, state, ownership); }
        void values(ushort peer, uint, ulong guid, const(ubyte)[] slots) { node[peer].replicaValues(from, guid, slots); }
        void move(ushort peer, uint, ulong guid, ushort op, const(ubyte)[] b, const(ubyte)[] m) { node[peer].replicaMoved(from, guid, op, b, m); }
        void remove(ushort peer, uint, ulong guid) { node[peer].replicaRemoved(from, guid); }
        void inRange(ushort peer, uint, Position c, float r, ushort op, const(ubyte)[] b) { node[peer].deliverInRange(c, r, cast(Opcode) op, b); }
    }

    auto boar = new Boar(Position(500, 0, 0));
    MapObject[] spawner(uint, ulong cell)
    {
        return cell == cellKeyAt(500, 0) ? [cast(MapObject) boar] : null;
    }
    // Node 1 owns everything east of x = 400; node 2 the rest.
    auto owner = new Map(0, MapSettings.init, () => 1000u, &spawner, null, (ulong cell) => cast(int)(cell >> 32) >= 6);
    auto viewer = new Map(0, MapSettings.init, () => 1000u, &spawner, null, (ulong cell) => cast(int)(cell >> 32) < 6);
    auto wire = new Wire;
    wire.from = 1;
    wire.node[2] = viewer;
    owner.replicator = wire;
    auto back = new Wire;
    back.from = 2;
    back.node[1] = owner;
    viewer.replicator = back;

    // A player on node 2, 50 yards from the boar: node 2 tells node 1 where it is interested.
    auto alice = new Watcher(1, Position(450, 0, 0));
    viewer.add(alice);
    assert(viewer.objectCount == 0 && owner.objectCount == 0, "node 2 does not own the boar's cell");
    ulong[] added, removed;
    viewer.takeInterest(added, removed);
    assert(added.length == 25 && removed.length == 0);
    alice.take();
    owner.peerInterest(2, added, removed);
    assert(owner.objectCount == 1, "node 1 loaded the cell for node 2");
    assert(viewer.replicaCount == 1 && viewer.isReplica(boar.guid) && viewer.seesObject(1, boar.guid));
    static bool oneUpdate(Opcode[] got)
    {
        return got.length == 1 && (got[0] == Opcode.SMSG_UPDATE_OBJECT || got[0] == Opcode.SMSG_COMPRESSED_UPDATE_OBJECT);
    }
    assert(oneUpdate(alice.take()), "the boar's create block");
    import core.time : msecs;

    viewer.update(1.msecs);
    assert(viewer.tickingCount == 0, "a replica that is not walking leaves the tick");

    // Its health changes; it walks.
    boar.values.setHealth(20u);
    owner.flushObjectChanges(boar);
    assert(viewer.findObject(boar.guid).fields[UNIT_FIELD_HEALTH] == 20);
    assert(oneUpdate(alice.take()), "a values block");
    boar.at = Position(510, 0, 0);
    const ubyte[1] body_ = [7];
    owner.sendToObservers(boar.guid, Opcode.SMSG_MONSTER_MOVE, body_);
    assert(alice.take() == [Opcode.SMSG_MONSTER_MOVE] && viewer.findObject(boar.guid).position.x == 510);

    // It runs off out of node 2's interest: its replica goes.
    boar.at = Position(900, 0, 0);
    owner.objectRelocated(boar);
    assert(viewer.replicaCount == 0 && !viewer.seesObject(1, boar.guid));
    assert(oneUpdate(alice.take()), "an out-of-range block");

    // Back again, then node 1 is lost: the replica goes with it.
    boar.at = Position(500, 0, 0);
    owner.objectRelocated(boar);
    assert(viewer.replicaCount == 1);
    alice.take();
    viewer.peerGone(1);
    assert(viewer.replicaCount == 0 && oneUpdate(alice.take()));

    // Alice walks away: the interest shrinks, and node 1 stops sending.
    alice.moveTo(-500, 0);
    viewer.relocated(alice);
    viewer.takeInterest(added, removed);
    assert(added.length == 25 && removed.length == 25);
    owner.peerInterest(2, added, removed);
    assert(owner.replicaCount == 0);
}

/// Phasing: a spawn in another phase is seen only by a player who shares one of its phases, and comes into sight as
/// soon as the player's phases change to include it.
unittest
{
    import dmangos.world.objects.gameobject : GameObjectSpawn;
    import dmangos.world.objects : HighGuid;

    enum uint spawn = 143;
    const at = Position(20, 20, 0);
    const template_ = GameObjectTemplate(entry: 9124, type: GameObjectType.goober);
    const row = GameObjectSpawn(guid: spawn, entry: template_.entry, x: at.x, y: at.y);
    auto object = new GameObject(row, &template_);
    auto map = new Map(0, MapSettings.init, () => 1000u);
    map.spawnPhaseMasks = [makeGuid(HighGuid.gameObject, spawn): 2u];
    auto alice = new Watcher(1, at); // the normal world's phase
    auto bob = new Watcher(2, at);
    bob.player.phaseMask = 2 | 1;
    map.add(alice);
    map.add(bob);
    map.addObject(object);
    assert(!map.seesObject(1, object.guid) && !map.questSpawnVisible(alice.player, object.guid), "not in her phase");
    assert(map.seesObject(2, object.guid) && map.questSpawnVisible(bob.player, object.guid), "in one of his");

    // The normal world's spawns (none listed) and a summon (not of the world database).
    const normalTemplate = GameObjectTemplate(entry: 9125, type: GameObjectType.goober);
    const normalRow = GameObjectSpawn(guid: spawn + 1, entry: normalTemplate.entry, x: at.x, y: at.y);
    const summonRow = GameObjectSpawn(guid: imported!"dmangos.world.objects".temporaryCounterStart + 1,
        entry: normalTemplate.entry, x: at.x, y: at.y);
    auto normal = new GameObject(normalRow, &normalTemplate);
    auto summoned = new GameObject(summonRow, &normalTemplate);
    map.addObject(normal);
    map.addObject(summoned);
    assert(map.seesObject(1, normal.guid) && map.seesObject(2, normal.guid) && map.seesObject(1, summoned.guid));

    alice.player.phaseMask = 2;
    map.refreshVisibility(alice);
    assert(map.seesObject(1, object.guid), "seen once she is in its phase");
    static if (isWotlk)
        assert(!map.seesObject(1, normal.guid), "the normal world's spawn: not in her phase now");
    else
        assert(map.seesObject(1, normal.guid), "2.4.3's phase shows its spawns and hides nothing of the world");
    assert(map.seesObject(1, summoned.guid), "a summon is not the world database's: still seen");
    static if (isWotlk)
        assert(map.seesObject(1, bob.player.guid) && map.seesObject(2, alice.player.guid), "they share phase 2");
    bob.player.phaseMask = 1;
    map.refreshVisibility(bob);
    static if (isWotlk)
        assert(!map.seesObject(1, bob.player.guid) && !map.seesObject(2, alice.player.guid), "no phase shared");
    alice.player.phaseMask = 1;
    map.refreshVisibility(alice);
    assert(!map.seesObject(1, object.guid), "and gone when she leaves it");
    assert(map.seesObject(1, normal.guid), "the normal world's again");
    static if (isWotlk)
        assert(map.seesObject(1, bob.player.guid) && map.seesObject(2, alice.player.guid), "seen again");
}

/// Quest eligibility is evaluated on the player's node, including before a carried-over spawn arrives.
unittest
{
    import dmangos.world.objects.gameobject : GameObjectSpawn;
    import dmangos.world.objects : HighGuid;
    import dmangos.world.character.quests : QuestPhaseState, QuestState, QuestStatus;

    enum uint quest = 9001, spawn = 142;
    const at = Position(20, 20, 0);
    const template_ = GameObjectTemplate(entry: 9123, type: GameObjectType.goober);
    const row = GameObjectSpawn(guid: spawn, entry: template_.entry, x: at.x, y: at.y);
    auto object = new GameObject(row, &template_);
    auto destination = new Map(0, MapSettings.init, () => 1000u);
    destination.questSpawnPhases = [makeGuid(HighGuid.gameObject, spawn): [QuestSpawnPhase(quest, QuestPhaseState.rewarded)]];

    auto alice = new Watcher(1, at);
    alice.player.questStatus[quest] = QuestStatus(quest, QuestState.complete, true);
    destination.addMigrated(alice, [object.guid]);
    auto bob = new Watcher(2, at);
    bob.player.questStatus[quest] = QuestStatus(quest, QuestState.complete);
    destination.addMigrated(bob, [object.guid]);
    assert(bob.take().canFind(Opcode.SMSG_UPDATE_OBJECT), "hidden object is dropped before its replica exists");
    alice.take();

    destination.replicaCreated(2, cellKeyAt(at.x, at.y), object.guid, encodeState(object, 1000));
    assert(destination.seesObject(1, object.guid) && alice.take().length == 0, "eligible client keeps its old create");
    assert(!destination.seesObject(2, object.guid) && bob.take().length == 0);

    bob.player.questStatus[quest].rewarded = true;
    destination.refreshVisibility(bob);
    assert(destination.seesObject(2, object.guid) && bob.take().length == 1);
    destination.replicaRemoved(2, object.guid);
    destination.addObject(object);
    assert(destination.seesObject(1, object.guid) && destination.seesObject(2, object.guid),
        "the same rules apply after the spawn's owner changes");
}

/// Players on different nodes: each sees the other's replica, its moves, its changes and its going.
unittest
{
    import dmangos.world.cluster.replication : Replicator;
    import dmangos.world.objects.updatefields;

    static final class Wire : Replicator
    {
        Map to;
        ushort from;
        void create(ushort, uint, ulong cell, ulong guid, const(ubyte)[] state, ulong ownership) { to.replicaCreated(owner: from, cell: cell, guid: guid, state, ownership); }
        void values(ushort, uint, ulong guid, const(ubyte)[] slots) { to.replicaValues(from, guid, slots); }
        void move(ushort, uint, ulong guid, ushort op, const(ubyte)[] b, const(ubyte)[] m) { to.replicaMoved(from, guid, op, b, m); }
        void remove(ushort, uint, ulong guid) { to.replicaRemoved(from, guid); }
        void inRange(ushort, uint, Position c, float r, ushort op, const(ubyte)[] b) { to.deliverInRange(c, r, cast(Opcode) op, b); }
    }
    static bool has(const(Opcode)[] got, Opcode op)
    {
        foreach (o; got)
            if (o == op)
                return true;
        return false;
    }

    auto one = new Map(0, MapSettings.init, () => 1000u);
    auto two = new Map(0, MapSettings.init, () => 1000u);
    auto toTwo = new Wire, toOne = new Wire;
    toTwo.to = two, toTwo.from = 1;
    toOne.to = one, toOne.from = 2;
    one.replicator = toTwo;
    two.replicator = toOne;
    void exchangeInterest()
    {
        ulong[] added, removed;
        one.takeInterest(added, removed);
        two.peerInterest(1, added, removed);
        two.takeInterest(added, removed);
        one.peerInterest(2, added, removed);
    }

    auto alice = new Watcher(1, Position(0, 0, 0));
    auto bob = new Watcher(2, Position(30, 0, 0));
    one.add(alice);
    two.add(bob);
    exchangeInterest();
    assert(one.isReplica(2) && two.isReplica(1), "each node holds the other's player");
    assert(one.seesObject(1, 2) && two.seesObject(2, 1));
    assert(one.findObject(2).fields[OBJECT_FIELD_GUID] == 2);
    alice.take();
    bob.take();

    // Bob moves: alice gets the very packet bob's watchers would.
    bob.moveTo(40, 0);
    two.relocated(bob);
    const ubyte[1] heartbeat = [9];
    two.sendToWatchers(bob, Opcode.MSG_MOVE_HEARTBEAT, heartbeat);
    assert(alice.take() == [Opcode.MSG_MOVE_HEARTBEAT] && one.findObject(2).position.x == 40);

    // Bob's health changes: alice sees it as a stranger does, in percent.
    bob.player.values.setMaxHealth(200u);
    bob.player.values.setHealth(50u);
    two.playerChanged(bob);
    bob.player.clearChanges();
    assert(one.findObject(2).fields[UNIT_FIELD_HEALTH] == 25 && one.findObject(2).fields[UNIT_FIELD_MAXHEALTH] == 100);
    assert((cast(Replica) one.findObject(2)).missingHealth == 150);
    const told = alice.take();
    assert(has(told, Opcode.SMSG_UPDATE_OBJECT) || has(told, Opcode.SMSG_COMPRESSED_UPDATE_OBJECT),
        "alice's client is told of the change");

    // Bob leaves: alice's node forgets him.
    two.remove(bob);
    assert(!one.isReplica(2) && !one.seesObject(1, 2));
}

/// Migration: a region's objects move to another node, and no player on any node notices.
unittest
{
    import core.time : msecs;
    import dmangos.bytes : ByteReader, ByteWriter;
    import dmangos.world.cluster.migration : Migrant, MigrantKind;
    import dmangos.world.creatures.motion : MotionWorld;
    import dmangos.world.objects : MovementBlock, UpdateFlags, UpdateType;
    import dmangos.world.cluster.replication : Replicable, Replicator;
    import dmangos.world.objects.updatefields;

    // A creature-like object whose whole state is its position and health.
    static final class Stag : Replicable, Moving
    {
        Position at;
        UpdateValues values = UpdateValues(TypeId.unit);
        this(Position at, uint health)
        {
            this.at = at;
            values.set!OBJECT_FIELD_GUID(guid);
            values.setHealth(health);
            values.clearChanges();
        }
        @property ulong guid() const { return 0xF130_0000_0000_0077; }
        @property Position position() const { return at; }
        ref UpdateValues fields() { return values; }
        MovementBlock motion(uint time) const
        {
            MovementBlock m;
            m.flags = UpdateFlags.all | UpdateFlags.living | UpdateFlags.hasPosition;
            m.info.position = at;
            return m;
        }
        UpdateData appearance(uint time) const
        {
            UpdateData u;
            auto m = motion(time);
            u.addCreate(UpdateType.createObject, guid, m, values, seenByEveryone);
            return u;
        }
        void tick(MotionWorld, int) {}
        @property bool resting() const { return true; }
    }

    // Three nodes' maps, with what each sends carried to the others at once.
    static final class Wire : Replicator
    {
        Map[ushort] node;
        ushort from;
        void create(ushort peer, uint, ulong cell, ulong guid, const(ubyte)[] state, ulong ownership) { node[peer].replicaCreated(owner: from, cell: cell, guid: guid, state, ownership); }
        void values(ushort peer, uint, ulong guid, const(ubyte)[] slots) { node[peer].replicaValues(from, guid, slots); }
        void move(ushort peer, uint, ulong guid, ushort op, const(ubyte)[] b, const(ubyte)[] m) { node[peer].replicaMoved(from, guid, op, b, m); }
        void remove(ushort peer, uint, ulong guid) { node[peer].replicaRemoved(from, guid); }
        void inRange(ushort peer, uint, Position c, float r, ushort op, const(ubyte)[] b) { node[peer].deliverInRange(c, r, cast(Opcode) op, b); }
    }

    Stag stag = new Stag(Position(500, 0, 0), 42);
    MapObject[] spawner(uint, ulong cell)
    {
        return cell == cellKeyAt(500, 0) ? [cast(MapObject) stag] : null;
    }
    bool aOwns = true;
    auto a = new Map(0, MapSettings.init, () => 1000u, &spawner, null, (ulong) => aOwns);
    auto b = new Map(0, MapSettings.init, () => 1000u, &spawner, null, (ulong) => !aOwns);
    auto c = new Map(0, MapSettings.init, () => 1000u, &spawner, null, (ulong) => false);
    Map[ushort] all = [1: a, 2: b, 3: c];
    foreach (ushort id, map; all)
    {
        auto wire = new Wire;
        wire.from = id;
        foreach (ushort other, m; all)
            if (other != id)
                wire.node[other] = m;
        map.replicator = wire;
    }
    void exchangeInterest()
    {
        foreach (ushort id, map; all)
        {
            ulong[] added, removed;
            map.takeInterest(added, removed);
            foreach (ushort other, m; all)
                if (other != id)
                    m.peerInterest(id, added, removed);
        }
    }

    auto onA = new Watcher(1, Position(480, 0, 0));
    auto onB = new Watcher(2, Position(520, 0, 0));
    auto onC = new Watcher(3, Position(500, 20, 0));
    a.add(onA);
    b.add(onB);
    c.add(onC);
    exchangeInterest();
    assert(!a.isReplica(stag.guid) && b.isReplica(stag.guid) && c.isReplica(stag.guid));
    foreach (w; [onA, onB, onC])
    {
        assert(w.player !is null);
        w.take();
    }
    assert(a.seesObject(1, stag.guid) && b.seesObject(2, stag.guid) && c.seesObject(3, stag.guid), "everyone sees it");

    // The region moves from node 1 to node 2, with the stag (now hurt) in it; a body that does not move
    // (a player's corpse) stays.
    static final class Body : MapObject
    {
        import dmangos.world.objects.updatefields : TypeId;

        UpdateValues values = UpdateValues(TypeId.corpse);
        ref UpdateValues fields() { return values; }
        @property ulong guid() const { return 0xF101_0000_0000_0099; }
        @property Position position() const { return Position(495, 0, 0); }
        UpdateData appearance(uint) const { return UpdateData.init; }
    }
    auto corpseLike = new Body;
    a.addObject(corpseLike);
    foreach (w; [onA, onB, onC])
        w.take(); // its creation
    stag.values.setHealth(13u);
    stag.values.clearChanges();
    aOwns = false;
    Stag restored;
    const bundle = a.migrateOut((ulong) => true, 2, (MapObject o) {
        if (cast(Stag) o is null)
            return Migrant.init;
        ByteWriter w;
        w.put((cast(Stag) o).values[UNIT_FIELD_HEALTH]);
        w.put((cast(Stag) o).at.x);
        return Migrant(MigrantKind.creature, 77, 0, w.data);
    });
    assert(a.isReplica(stag.guid), "node 1 keeps showing it, now as node 2's");
    assert(a.findObject(corpseLike.guid) is corpseLike, "the body stays");
    b.migrateIn(bundle, (const ref Migrant m) {
        auto r = ByteReader(m.state);
        const health = r.read!uint;
        restored = new Stag(Position(r.read!float, 0, 0), health);
        return cast(MapObject) restored;
    });
    assert(!b.isReplica(stag.guid) && b.findObject(stag.guid) is restored && restored.values[UNIT_FIELD_HEALTH] == 13);
    assert(a.isReplica(stag.guid) && c.isReplica(stag.guid), "the others hold node 2's replica now");
    foreach (w; [onA, onB, onC])
        assert(w.take() == [], "no client noticed anything");

    // It moves on its new owner: every client sees it.
    restored.at = Position(505, 0, 0);
    const ubyte[1] body_ = [1];
    b.sendToObservers(restored.guid, Opcode.SMSG_MONSTER_MOVE, body_);
    foreach (w; [onA, onB, onC])
        assert(w.take() == [Opcode.SMSG_MONSTER_MOVE]);
    assert(a.findObject(stag.guid).position.x == 505 && c.findObject(stag.guid).position.x == 505);
}

/// Migration: a migrant that finds a fresh spawn of itself replaces it; the migrated state wins.
unittest
{
    import dmangos.bytes : ByteReader, ByteWriter;
    import dmangos.world.cluster.migration : decodeBundle, encodeBundle, Migrant, MigrantKind;
    import dmangos.world.objects.updatefields;

    static final class Pillar : MapObject
    {
        UpdateValues values = UpdateValues(TypeId.gameObject);
        this(uint state) { values.set!OBJECT_FIELD_ENTRY(state); }
        @property ulong guid() const { return 0xF110_0000_0000_0005; }
        @property Position position() const { return Position(-5, -5, 0); }
        ref UpdateValues fields() { return values; }
        UpdateData appearance(uint) const
        {
            import dmangos.world.objects : MovementBlock, UpdateFlags, UpdateType;
            import dmangos.world.objects.updatefields : Visibility;

            UpdateData u;
            MovementBlock block;
            block.flags = UpdateFlags.hasPosition;
            u.addCreate(UpdateType.createObject, guid, block, values, Visibility.public_);
            return u;
        }
    }
    MapObject[] spawner(uint, ulong cell)
    {
        return cell == cellKeyAt(-5, -5) ? [cast(MapObject) new Pillar(1)] : null;
    }
    auto map = new Map(0, MapSettings.init, () => 1000u, &spawner);
    auto alice = new Watcher(1, Position(0, 0, 0));
    map.add(alice);
    assert(map.findObject(0xF110_0000_0000_0005).fields[OBJECT_FIELD_ENTRY] == 1, "spawned afresh");

    ByteWriter w;
    w.put(uint(2));
    const home = cellKeyAt(-5, -5);
    const bundle = encodeBundle([home], [Migrant(MigrantKind.gameObject, 5, home, w.data)]);
    map.migrateIn(bundle, (const ref Migrant m) {
        auto r = ByteReader(m.state);
        return cast(MapObject) new Pillar(r.read!uint);
    });
    assert(map.findObject(0xF110_0000_0000_0005).fields[OBJECT_FIELD_ENTRY] == 2, "the migrated state won");
    assert(map.objectCount == 1 && map.seesObject(1, 0xF110_0000_0000_0005));

    const leaving = map.migrateOut(cell => cell == home, 2,
        (MapObject object) => Migrant(MigrantKind.gameObject, 5, 0, w.data));
    ulong[] cells;
    Migrant[] objects;
    decodeBundle(leaving, cells, objects);
    assert(cells == [home] && objects.length == 1 && objects[0].home == home,
        "the cell just west and south of the map origin has ordinary migration state");
}

/// Players moving between nodes: the handover sends nothing to anyone; what follows reaches everyone.
unittest
{
    import dmangos.world.cluster.replication : Replicator;

    static final class Wire : Replicator
    {
        Map to;
        ushort from;
        void create(ushort, uint, ulong cell, ulong guid, const(ubyte)[] state, ulong ownership) { to.replicaCreated(owner: from, cell: cell, guid: guid, state, ownership); }
        void values(ushort, uint, ulong guid, const(ubyte)[] slots) { to.replicaValues(from, guid, slots); }
        void move(ushort, uint, ulong guid, ushort op, const(ubyte)[] b, const(ubyte)[] m) { to.replicaMoved(from, guid, op, b, m); }
        void remove(ushort, uint, ulong guid) { to.replicaRemoved(from, guid); }
        void inRange(ushort, uint, Position c, float r, ushort op, const(ubyte)[] b) { to.deliverInRange(c, r, cast(Opcode) op, b); }
    }

    auto home = new Map(0, MapSettings.init, () => 1000u);
    auto owner = new Map(0, MapSettings.init, () => 1000u);
    auto toOwner = new Wire, toHome = new Wire;
    toOwner.to = owner, toOwner.from = 1;
    toHome.to = home, toHome.from = 2;
    home.replicator = toOwner;
    owner.replicator = toHome;
    void exchangeInterest()
    {
        ulong[] added, removed;
        home.takeInterest(added, removed);
        owner.peerInterest(1, added, removed);
        owner.takeInterest(added, removed);
        home.peerInterest(2, added, removed);
    }

    auto alice = new Watcher(1, Position(0, 0, 0));      // simulated at home, about to move
    auto homeWatcher = new Watcher(2, Position(10, 0, 0));
    auto ownerWatcher = new Watcher(3, Position(-10, 0, 0));
    home.add(alice);
    home.add(homeWatcher);
    owner.add(ownerWatcher);
    exchangeInterest();
    assert(owner.isReplica(1) && home.isReplica(3));
    // A guid alice's client has that the owner does not hold yet: an object only home knew of.
    auto known = home.knownTo(1) ~ [ulong(0xF130_0000_0000_0099)];
    foreach (w; [alice, homeWatcher, ownerWatcher])
        w.take();

    home.removeForMigration(alice, 2);
    auto arrived = new Watcher(1, Position(0, 0, 0)); // the same player, now on the owner
    owner.addMigrated(arrived, known);
    foreach (w; [alice, arrived, homeWatcher, ownerWatcher])
        assert(w.take() == [], "nobody's client noticed the handover");
    assert(home.isReplica(1) && home.seesObject(2, 1), "home's player sees alice's replica now");
    assert(!owner.isReplica(1) && owner.seeEachOther(1, 3), "the owner's player sees alice herself now");

    // The object the owner did not hold arrives as a replica a moment later: adopted, not created again.
    import dmangos.world.cluster.replication : encodePlayerState;

    owner.replicaCreated(owner: 1, cell: cellKeyAt(10, 0), guid: 0xF130_0000_0000_0099, encodePlayerState(homeWatcher.player, 0));
    assert(arrived.take() == [] && owner.seesObject(1, 0xF130_0000_0000_0099), "the client had it already");
    assert(ownerWatcher.take().length == 1, "the owner's own player had not seen it: it gets its create block");

    // Alice moves on the owner: its player sees it, and home's through the replica.
    arrived.moveTo(5, 0);
    owner.relocated(arrived);
    const ubyte[1] heartbeat = [3];
    owner.sendToWatchers(arrived, Opcode.MSG_MOVE_HEARTBEAT, heartbeat);
    assert(ownerWatcher.take() == [Opcode.MSG_MOVE_HEARTBEAT]);
    assert(homeWatcher.take() == [Opcode.MSG_MOVE_HEARTBEAT] && home.findObject(1).position.x == 5);
}

/// Speech across nodes: a say reaches players in range on other nodes, each node delivering to its own.
unittest
{
    import dmangos.world.cluster.replication : Replicator;

    static final class Wire : Replicator
    {
        Map to;
        ushort from;
        void create(ushort, uint, ulong cell, ulong guid, const(ubyte)[] state, ulong ownership) { to.replicaCreated(owner: from, cell: cell, guid: guid, state, ownership); }
        void values(ushort, uint, ulong guid, const(ubyte)[] slots) { to.replicaValues(from, guid, slots); }
        void move(ushort, uint, ulong guid, ushort op, const(ubyte)[] b, const(ubyte)[] m) { to.replicaMoved(from, guid, op, b, m); }
        void remove(ushort, uint, ulong guid) { to.replicaRemoved(from, guid); }
        void inRange(ushort, uint, Position c, float r, ushort op, const(ubyte)[] b) { to.deliverInRange(c, r, cast(Opcode) op, b); }
    }
    auto one = new Map(0, MapSettings.init, () => 1000u);
    auto two = new Map(0, MapSettings.init, () => 1000u);
    auto a = new Wire, b = new Wire;
    a.to = two, a.from = 1;
    b.to = one, b.from = 2;
    one.replicator = a;
    two.replicator = b;
    auto alice = new Watcher(1, Position(0, 0, 0));
    auto near = new Watcher(2, Position(20, 0, 0));
    auto far = new Watcher(3, Position(60, 0, 0));
    one.add(alice);
    two.add(near);
    two.add(far);
    ulong[] added, removed;
    two.takeInterest(added, removed);
    one.peerInterest(2, added, removed);
    foreach (w; [alice, near, far])
        w.take();

    const ubyte[1] say = [5];
    one.sendInRange(alice.player.position, 25, Opcode.SMSG_MESSAGECHAT, say);
    assert(alice.take() == [Opcode.SMSG_MESSAGECHAT] && near.take() == [Opcode.SMSG_MESSAGECHAT]);
    assert(far.take() == [], "40 yards beyond a say's range");
}

/**
 * A cell no player has been near for the unload delay unloads with its objects; the
 * cells near a player stay, and so does a cell holding what cannot simply go (a corpse).
 */
unittest
{
    import dmangos.world.objects.gameobject : GameObject, GameObjectSpawn, GameObjectTemplate;
    import dmangos.world.objects.updatefields : TypeId;

    static final class Body : MapObject
    {
        UpdateValues values = UpdateValues(TypeId.corpse);
        ref UpdateValues fields() { return values; }
        @property ulong guid() const { return 0xF101_0000_0000_0042; }
        @property Position position() const { return Position(-3000, 0, 0); }
        UpdateData appearance(uint) const { return UpdateData.init; }
    }

    GameObjectTemplate rock = {entry: 7, type: 5, displayId: 1, name: "Rock"};
    MapObject[] spawner(uint, ulong) { return null; }
    auto map = new Map(0, MapSettings(100, 10, 30_000), () => 1000u, &spawner);
    auto alice = new Watcher(1, Position(0, 0, 0));
    map.add(alice);
    const nearSpawn = GameObjectSpawn(1, 7, 0, 10, 0, 0), farSpawn = GameObjectSpawn(2, 7, 0, 3000, 0, 0);
    auto near = new GameObject(nearSpawn, &rock);
    auto far = new GameObject(farSpawn, &rock);
    map.addObject(near);
    map.addObject(far);
    map.addObject(new Body);
    alice.take();

    assert(map.unloadIdleCells(20_000) == 0, "not idle long enough");
    assert(map.unloadIdleCells(10_000) == 1, "the far cell; the corpse's stays");
    assert(map.findObject(far.guid) is null && !map.cellLoaded(cellKeyAt(3000, 0)));
    assert(map.findObject(near.guid) !is null && map.findObject(0xF101_0000_0000_0042) !is null);
    assert(alice.take() == [], "nobody saw it go");
}

/// The timer wheel (docs/DESIGN.md, step 4): an object with nothing to do for a while leaves the tick,
/// comes back when its time is up (or when woken), and its next tick counts all the time it slept.
unittest
{
    import core.time : msecs;
    import dmangos.world.objects.updatefields : TypeId;

    static final class Napper : Moving, Idler
    {
        ulong id;
        Position at;
        int idle;          // what it says after a tick
        int[] ticks;       // the time each tick gave it
        UpdateValues values = UpdateValues(TypeId.unit);
        this(ulong id) { this.id = id; }
        ref UpdateValues fields() { return values; }
        @property ulong guid() const { return id; }
        @property Position position() const { return at; }
        UpdateData appearance(uint) const { return UpdateData.init; }
        void tick(MotionWorld, int diff) { ticks ~= diff; }
        @property bool resting() const { return false; }
        @property int idleFor() const { return idle; }
    }

    auto map = new Map(0, MapSettings.init, () => 1000u);
    auto napper = new Napper(0xF130_0000_0000_0042);
    map.addObject(napper);
    assert(map.tickingCount == 1);

    // Busy: it ticks every time.
    map.update(50.msecs);
    map.update(50.msecs);
    assert(napper.ticks == [50, 50] && map.tickingCount == 1);

    // Idle for a second: out of the tick, then back with the whole second (and the tick it woke in).
    napper.idle = 1000;
    map.update(50.msecs);
    assert(map.tickingCount == 0 && map.sleepingCount == 1);
    napper.idle = 0;
    foreach (_; 0 .. 19)
        map.update(50.msecs); // 950 ms: not yet
    assert(napper.ticks.length == 3, "asleep");
    map.update(50.msecs); // 1,000 ms after it fell asleep
    assert(napper.ticks.length == 4 && napper.ticks[3] == 1000, "woken on time, with its sleep");
    assert(map.tickingCount == 1 && map.sleepingCount == 0);

    // Woken early (something gave it something to do): its next tick has the time since it fell asleep.
    napper.idle = 5000;
    map.update(50.msecs);
    napper.idle = 0;
    foreach (_; 0 .. 6)
        map.update(50.msecs);
    map.wake(napper.guid);
    map.update(50.msecs);
    assert(napper.ticks[$ - 1] == 350 && map.sleepingCount == 0, "300 ms asleep and this tick's 50");
    foreach (_; 0 .. 120)
        map.update(50.msecs); // its old wheel entry comes due and is stale: no second waking
    assert(map.tickingCount == 1);

    // Gone while asleep: nothing left behind.
    napper.idle = 2000;
    map.update(50.msecs);
    map.removeObject(napper.guid);
    assert(map.sleepingCount == 0);
    foreach (_; 0 .. 60)
        map.update(50.msecs);
}

/// Only a player's sight loads cells: a creature's or a script's search looks at what is loaded,
/// so searches do not spread loading across the map.
unittest
{
    ulong[] loaded;
    MapObject[] spawner(uint, ulong cell)
    {
        loaded ~= cell;
        return null;
    }

    auto map = new Map(0, MapSettings.init, () => 1000u, &spawner);
    assert(map.objectsNear(Position(0, 0, 0), 1000).length == 0 && loaded.length == 0, "a search loads nothing");
    assert(map.creaturesNear(Position(5000, 5000, 0), 100_000).length == 0 && loaded.length == 0,
        "nor does a huge one (it goes through the cells that hold anything)");
    auto alice = new Watcher(1, Position(0, 0, 0));
    map.add(alice);
    assert(loaded.length > 0 && map.cellLoaded(cellKeyAt(0, 0)), "a player's sight does");
}

/// Changes in the map's tick go out once, at its end; outside it at once.
unittest
{
    import core.time : msecs;
    import dmangos.world.objects.updatefields : TypeId, UNIT_FIELD_HEALTH, UNIT_FIELD_LEVEL;

    static final class Fidget : Moving
    {
        ulong id;
        Position at;
        Map map;
        UpdateValues values = UpdateValues(TypeId.unit);
        this(ulong id) { this.id = id; }
        ref UpdateValues fields() { return values; }
        @property ulong guid() const { return id; }
        @property Position position() const { return at; }
        UpdateData appearance(uint) const
        {
            import dmangos.world.objects : MovementBlock, UpdateFlags, UpdateType;
            import dmangos.world.objects.updatefields : Visibility;

            UpdateData u;
            MovementBlock b;
            b.flags = UpdateFlags.hasPosition;
            u.addCreate(UpdateType.createObject, id, b, values, Visibility.public_);
            return u;
        }
        void tick(MotionWorld, int)
        {
            // Two changes in one tick, each flushed.
            values.setHealth(values.health + 1);
            map.flushObjectChanges(this);
            values.setLevel(values.level + 1);
            map.flushObjectChanges(this);
        }
        @property bool resting() const { return false; }
    }

    auto map = new Map(0, MapSettings.init, () => 1000u);
    auto alice = new Watcher(1, Position(0, 0, 0));
    map.add(alice);
    auto fidget = new Fidget(0xF130_0000_0000_0077);
    fidget.map = map;
    map.addObject(fidget);
    alice.take();
    map.update(50.msecs);
    assert(alice.take().count(Opcode.SMSG_UPDATE_OBJECT) == 1, "two changes in the tick: one update");
    fidget.values.setHealth(100u);
    map.flushObjectChanges(fidget);
    assert(alice.take() == [Opcode.SMSG_UPDATE_OBJECT], "outside the tick: at once");
}

// `playerSees`, rule by rule.
unittest
{
    const alive = PlayerView(1, true, false), body_ = PlayerView(2, false, false), ghost = PlayerView(3, false, true);
    PlayerView gm = alive;

    gm.gmTag = true;
    VisibilityFacts f;
    size_t asked;
    VisibilityFacts facts() { ++asked; return f; }

    assert(playerSees(alive, body_, &facts) && playerSees(body_, alive, &facts) && asked == 0, "no ghost: no facts");
    assert(!playerSees(alive, ghost, &facts) && playerSees(gm, ghost, &facts));
    f.sameGroup = true;
    assert(playerSees(alive, ghost, &facts), "its group");
    f = VisibilityFacts.init;
    assert(!playerSees(ghost, ghost, &facts), "a ghost of the other side");
    f.cooperate = true;
    assert(playerSees(ghost, ghost, &facts), "of its own");
    assert(!playerSees(ghost, alive, &facts), "the living far from its corpse");
    f.corpseDistance = 44;
    assert(playerSees(ghost, alive, &facts) && !playerSees(ghost, body_, &facts), "near it: the living, not a body");

    // An invisible game master: its group and tagged game masters see it, nobody else, never a ghost.
    PlayerView hidden = alive;
    hidden.gmInvisible = true;
    f = VisibilityFacts.init;
    assert(!playerSees(alive, hidden, &facts) && playerSees(gm, hidden, &facts));
    f.sameGroup = true;
    assert(playerSees(alive, hidden, &facts) && !playerSees(ghost, hidden, &facts));
    assert(playerSees(hidden, alive, &facts), "it sees everyone");
}

// A creature a script set apart (an escortee on the players' faction) is attacked by the monsters near it that
// would attack a player; creatures as spawned leave each other alone.
unittest
{
    import core.time : MonoTime, msecs;
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : factionTemplateFormat;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f)); // the cells load
    auto map = context.map(0);
    auto escortee = cast(Creature) map.findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
    auto monster = cast(Creature) map.findObject(makeGuid(HighGuid.unit, creatureTrainer, trainerSpawn));
    enum uint players = 1, monsters = 8;
    enum uint escortFaction = 100; // on the players' side
    context.editClientData.factionTemplates = typeof(context.editClientData.factionTemplates).parse(buildDbc(factionTemplateFormat,
        [[escortFaction, 1, 0, players | 2, 2, monsters, 0, 0, 0, 0, 0, 0, 0, 0], [14u, 14, 0, monsters, 0, players, 0,
        0, 0, 0, 0, 0, 0, 0]]), "FactionTemplate.dbc");
    monster.factionTemplate = context.clientData.factionTemplates.lookup(14);
    context.worldData.creatureTemplates.edit(creatureTrainer).faction = 14; // its own: as spawned
    context.worldData.creatureTemplates.edit(creatureTrainer).detection = 20; // it aggroes as a monster does
    escortee.movement.position = Position(monster.position.x + 3, monster.position.y, monster.position.z);

    void moved()
    {
        now += 2000.msecs;
        map.update(2000.msecs);
        map.objectRelocated(escortee);
    }
    moved();
    assert(monster.ai.currentVictim == 0, "as spawned: no fight");
    escortee.factionTemplate = context.clientData.factionTemplates.lookup(escortFaction); // a script's escort faction
    escortee.totemOwner = anduin.session.state.guid;
    moved();
    assert(monster.ai.currentVictim == 0, "proximity does not draw aggro on a totem");
    escortee.totemOwner = 0;
    moved();
    assert(monster.ai.currentVictim == escortee.guid, "the monster falls on the escorted");
}

/// A player's replica from the node it left, late, does not replace the replica from the node it went to; one from a
/// later owner does (audit 2026-12-01, cluster finding 8). (A game object stands in for the player's state here.)
unittest
{
    import dmangos.world.objects.gameobject : GameObjectSpawn;

    const template_ = GameObjectTemplate(entry: 1, type: GameObjectType.door, displayId: 1, size: 1);
    const spawn = GameObjectSpawn(guid: 1, entry: 1);
    auto source = new GameObject(spawn, &template_);
    const guid = source.guid;
    auto map = new Map(0, MapSettings.init, () => 0);
    map.replicaCreated(3, cellKeyAt(0, 0), guid, encodeState(source, 0), 6); // the new owner's, first
    map.replicaCreated(2, cellKeyAt(0, 0), guid, encodeState(source, 0), 5); // the old owner's, late
    assert((cast(Replica) map.findObject(guid)).owner == 3);
    map.replicaCreated(2, cellKeyAt(0, 0), guid, encodeState(source, 0), 7); // a later owner
    assert((cast(Replica) map.findObject(guid)).owner == 2);
}

/// A critter (`NO_MELEE_FLEE`): it never swings; attacked by a player it runs for 30 seconds, then gives up the fight.
unittest
{
    import core.time : MonoTime, msecs, seconds;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.core.defines : UnitFlags;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.tests.testclient;
    import dmangos.world.objects.updatefields : UNIT_FIELD_FLAGS;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    context.worldData.creatureTemplates.edit(creatureInnkeeper).staticFlags1 = 0x00100000; // NO_MELEE_FLEE
    auto now = MonoTime.currTime;
    context.clock = () => now;
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
    anduin.read();
    const innkeeper = makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn);
    auto critter = cast(Creature) context.map(0).findObject(innkeeper);
    assert(critter !is null);
    anduin.write(Opcode.CMSG_ATTACKSWING, ClientGuid(innkeeper));
    anduin.session.update(50.msecs);
    assert(critter.ai.inCombat && critter.ai.fleeingAtLowHealth, "running");
    assert(critter.values.unitFlags & UnitFlags.fleeing);
    foreach (_; 0 .. 31)
    {
        now += 1.seconds;
        context.map(0).update(1000.msecs);
    }
    assert(!critter.ai.fleeingAtLowHealth && !(critter.values.unitFlags & UnitFlags.fleeing));
    assert(!critter.ai.inCombat || critter.ai.runningHome, "it gave up the fight");
}
