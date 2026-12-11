/**
 * The tests of a world session: the handshake, the character screen, framing, relaying and closing. Moved out of `dmangos.world.session`, which keeps the code.
 */
module dmangos.world.tests.sessiontests;

import std.typecons : Flag, No, Yes;

version (unittest):

import core.time : Duration, MonoTime, msecs, seconds;
import std.algorithm.searching : canFind;
import std.bitmanip : bigEndianToNative, littleEndianToNative, nativeToLittleEndian;
import dmangos.auth.accounts : AccountLevel;
import dmangos.cluster.protocol : SimulationOwner;
import dmangos.bytes;
import dmangos.timer : IntervalTimer;
import dmangos.crypto.hash : constantTimeEqual, sha1;
import dmangos.crypto.random : secureRandom;
import dmangos.log;
import dmangos.net.dispatch : DispatchResult, HandlesFor = Handles, PacketDispatch;
import dmangos.net.server : BoundedOutput, NetSession, ReusesOutput;
import dmangos.world.session.addons : buildAddonInfo, parseAddons;
import dmangos.world.session.charscreen : CharacterScreenHandlers;
import dmangos.world.core.context : WorldContext;
import dmangos.world.session.crypt : clientHeaderLength, HeaderCrypt;
import dmangos.world.data.database : PartySummonCheckpoint, WorldAccount;
import dmangos.world.objects : UpdateData, UpdatePacket;
import dmangos.world.core.map : deliverUpdate, Inhabitant, Map;
import dmangos.world.character.player : CharacterData, DeathState, PlayerState, PlayerFlags, Viewer;
import dmangos.world.session.opcodes;
import dmangos.world.session.packets;
import dmangos.world.character : Character;
import dmangos.protocol.packet : Packet;
import dmangos.world.core.idsource : IdSource;
import dmangos.world.core.worldenvironment : WorldEnvironment;
import dmangos.world.session;
import dmangos.world.tests.testclient;

/// A successful handshake, then the character list, a ping and an attempt to enter the world with a character
/// that cannot be loaded.
unittest
{
    auto db = newDatabase();
    auto context = newContext(db);
    auto client = TestClient(new WorldSession(context, "127.0.0.1"), testKey);

    const replies = authenticate(client);
    assert(replies.length == 2);
    assert(replies[0].opcode == Opcode.SMSG_ADDON_INFO && replies[0].body_.length == 8);
    assert(replies[1].opcode == Opcode.SMSG_AUTH_RESPONSE);
    assert(replies[1].body_ == [AuthResponse.AUTH_OK, 0, 0, 0, 0, 0, 0, 0, 0, 0]);
    assert(client.session.worldState == WorldState.characterScreen);
    assert(db.logons == ["4@127.0.0.1"] && context.sessions.sessionCount == 1);

    client.write(Opcode.CMSG_CHAR_ENUM, null);
    auto list = client.read();
    assert(list.length == 1 && list[0].opcode == Opcode.SMSG_CHAR_ENUM);
    auto reader = ByteReader(list[0].body_);
    const characters = deserialize!ServerCharEnum(reader);
    assert(characters.characters.length == 1);
    assert(characters.characters[0].name == "Thrall" && characters.characters[0].level == 60);
    assert(characters.characters[0].equipment[4] == EquipmentDisplay(30606, 17));

    client.write(Opcode.CMSG_PING, ClientPing(42, 25));
    const pong = client.read();
    assert(pong.length == 1 && pong[0].opcode == Opcode.SMSG_PONG && pong[0].body_ == [42, 0, 0, 0]);
    assert(client.session.latencyMs == 25);

    client.write(Opcode.CMSG_PLAYER_LOGIN, ClientPlayerLogin(1));
    const refused = client.read();
    assert(refused[0].opcode == Opcode.SMSG_CHARACTER_LOGIN_FAILED);
    assert(refused[0].body_ == [ubyte(CharacterLoginFailure.CHAR_LOGIN_NO_CHARACTER)]);
    // A cluster node whose database takes none of its writes lets no one into the world.
    context.cluster.writesStalled = () => true;
    client.write(Opcode.CMSG_PLAYER_LOGIN, ClientPlayerLogin(1));
    assert(client.read()[0].body_ == [ubyte(CharacterLoginFailure.CHAR_LOGIN_FAILED)]);
    context.cluster.writesStalled = null;

    // Opcodes without a handler, or not handled on the character screen, are ignored once authenticated.
    client.write(Opcode.CMSG_NAME_QUERY, [1, 0, 0, 0, 0, 0, 0, 0]);
    assert(!client.session.wantsClose);

    client.session.disconnected();
    assert(context.sessions.sessionCount == 0);
}

/// Packets split into single bytes, with each header decrypted exactly once.
unittest
{
    auto client = TestClient(new WorldSession(newContext(newDatabase()), "127.0.0.1"), testKey);
    authenticate(client);
    foreach (sequence; 0 .. 3)
    {
        ByteWriter ping;
        serialize(ping, ClientPing(sequence, 0));
        client.write(Opcode.CMSG_PING, ping.data, 1);
        const pong = client.read();
        assert(pong.length == 1 && pong[0].body_[0] == sequence);
    }
}

/// Every failed check is answered in the clear and closes the connection.
unittest
{
    auto db = newDatabase();
    auto context = newContext(db);

    static ubyte attempt(WorldContext context, string account, ubyte[sessionKeyLength] key, uint build = 5875)
    {
        auto client = TestClient(new WorldSession(context, "10.0.0.1"), key);
        const result = authResult(authenticate(client, account, key, build));
        assert(client.session.wantsClose && client.session.worldState != WorldState.characterScreen);
        return result;
    }

    ubyte[sessionKeyLength] wrongKey = testKey;
    wrongKey[0] ^= 1;
    assert(attempt(context, "PLAYER", wrongKey) == AuthResponse.AUTH_FAILED);
    assert(attempt(context, "NOBODY", testKey) == AuthResponse.AUTH_UNKNOWN_ACCOUNT);
    assert(attempt(context, "PLAYER", testKey, 4222) == AuthResponse.AUTH_VERSION_MISMATCH);

    db.bannedAccounts[4] = true;
    assert(attempt(context, "PLAYER", testKey) == AuthResponse.AUTH_BANNED);
    db.bannedAccounts.remove(4);

    db.accounts["PLAYER"].locked = true;
    db.accounts["PLAYER"].lockedIp = "10.9.9.9";
    assert(attempt(context, "PLAYER", testKey) == AuthResponse.AUTH_FAILED);
    db.accounts["PLAYER"].locked = false;

    db.accounts["PLAYER"].hasSessionKey = false;
    assert(attempt(context, "PLAYER", testKey) == AuthResponse.AUTH_FAILED);
    assert(context.sessions.sessionCount == 0 && db.logons.length == 0);
}

/// Anything but CMSG_AUTH_SESSION before authentication, or a malformed header, disconnects.
unittest
{
    auto context = newContext(newDatabase());

    auto early = TestClient(new WorldSession(context, "127.0.0.1"), testKey);
    early.read();
    early.write(Opcode.CMSG_CHAR_ENUM, null);
    assert(early.session.worldState == WorldState.closed);

    auto garbage = new WorldSession(context, "127.0.0.1");
    const ubyte[6] badHeader = [0xFF, 0xFF, 0, 0, 0, 0];
    garbage.receive(badHeader);
    assert(garbage.worldState == WorldState.closed);
}

/// Pings faster than every 27 seconds get a player kicked after `max_overspeed_pings`.
unittest
{
    auto context = newContext(newDatabase());
    auto now = MonoTime.currTime;
    context.clock = () => now;
    auto client = TestClient(new WorldSession(context, "127.0.0.1"), testKey);
    authenticate(client);

    foreach (i; 0 .. 3) // the first ping sets the pace, the next two are tolerated
    {
        client.write(Opcode.CMSG_PING, ClientPing(i, 0));
        now += 5.seconds;
    }
    assert(!client.session.wantsClose);
    client.write(Opcode.CMSG_PING, ClientPing(3, 0));
    assert(client.session.wantsClose);

    // Pings at the normal pace are fine forever.
    auto steady = TestClient(new WorldSession(context, "127.0.0.1"), testKey);
    authenticate(steady);
    foreach (i; 0 .. 10)
    {
        steady.write(Opcode.CMSG_PING, ClientPing(i, 0));
        now += 30.seconds;
    }
    assert(!steady.session.wantsClose);
}

/// Logging in again kicks the earlier session of the same account.
unittest
{
    auto context = newContext(newDatabase());
    auto first = TestClient(new WorldSession(context, "10.0.0.1"), testKey);
    authenticate(first);
    auto second = TestClient(new WorldSession(context, "10.0.0.2"), testKey);
    authenticate(second);

    assert(first.session.wantsClose && !second.session.wantsClose);
    first.session.disconnected();
    assert(context.sessions.sessionCount == 1, "closing the kicked session must not remove its replacement");
}

/// In a cluster the character list and login wait for the account grant; an eviction kicks.
unittest
{
    import dmangos.world.character.player : CharacterData;

    auto db = newDatabase();
    auto context = newContext(db);
    uint[] claimed, released;
    ulong lastSerial;
    context.cluster.claimSession = (uint account, ulong serial, bool) { claimed ~= account; lastSerial = serial; };
    context.cluster.releaseSession = (uint account, ulong serial) { released ~= account; };

    auto client = TestClient(new WorldSession(context, "127.0.0.1"), testKey);
    CharacterData c;
    c.guid = 7;
    c.account = db.accounts["PLAYER"].id;
    c.name = "Waiter";
    c.race = 2;    // an orc shaman: what `newContext` can create
    c.classId = 7;
    c.level = 1;
    db.loadable[7] = c;
    authenticate(client);
    assert(claimed == [c.account], "the session claimed its account");

    client.write(Opcode.CMSG_CHAR_ENUM, null);
    client.write(Opcode.CMSG_PLAYER_LOGIN, ClientPlayerLogin(7));
    assert(client.read().length == 0, "the list and login both wait for the grant");
    context.sessions.sessionGranted(c.account, lastSerial + 1);
    assert(client.read().length == 0, "a grant for another session counts for nothing");
    context.sessions.sessionGranted(c.account, lastSerial);
    const packets = opcodesOf(client.read());
    assert(packets[0] == Opcode.SMSG_CHAR_ENUM && packets.canFind(Opcode.SMSG_LOGIN_VERIFY_WORLD),
        "the client gets its list, then enters the world once granted");
    assert(client.session.state !is null);

    // Another node takes the account: this session is kicked, and on closing releases it.
    context.sessions.sessionEvicted(c.account, lastSerial);
    assert(client.session.wantsClose);
    client.session.disconnected();
    assert(released == [c.account]);
}

/// A session evicted while its player is simulated on another node (no gateway): the owner saves the player and
/// takes it out of the world, and only then is the account released, never while the character is still in play.
unittest
{
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.tests.testclient : TestPlayerRelay, loggedIn, newCreationContext;

    auto db = newDatabase();
    auto home = newCreationContext(db), owner = newCreationContext(db);
    assert(!home.config.cluster.gateway);
    auto relay = new TestPlayerRelay(home, owner);
    uint[] released;
    bool ownerHadIt;
    home.cluster.releaseSession = (uint account, ulong) {
        ownerHadIt = owner.onlinePlayer(makeGuid(HighGuid.player, 7)) !is null;
        released ~= account;
    };
    auto client = loggedIn(home, db, 7, "Wanderer", Position(-8949.95f, -132.49f, 83.53f));
    const account = client.session.account.id;
    assert(client.session.character.migrateTo(owner.nodeId));
    assert(client.session.worldState == WorldState.elsewhere && owner.onlinePlayer(makeGuid(HighGuid.player, 7)) !is null);

    home.sessions.sessionEvicted(account, home.sessions.sessionSerial(client.session));
    assert(client.session.wantsClose);
    client.session.disconnected();
    assert(owner.onlinePlayer(makeGuid(HighGuid.player, 7)) is null, "the kicked player left the world on its owner");
    assert(released == [account] && !ownerHadIt, "the account is released once the owner saved the player, not before");
}

/// A player simulated on another node: handed over, relayed both ways, and back to the character screen.
unittest
{
    import core.time : seconds;
    import std.algorithm.searching : countUntil;
    import dmangos.world.core.context : PlayerRelay;
    import dmangos.world.character.player : CharacterData;
    import dmangos.world.objects : HighGuid, makeGuid;

    auto db = newDatabase();
    auto home = newContext(db);
    auto owner = newContext(db);
    home.config.cluster.gateway = true;

    // Two nodes joined in memory: what one relays, the other gets at once.
    static final class Pipe : PlayerRelay
    {
        WorldContext homeContext, ownerContext;
        WorldSession remote;
        string[] log;
        void toHome(ushort, uint account, ushort opcode, const(ubyte)[] body_)
        {
            homeContext.sessions.sessionOf(account).fromOwner(opcode, body_);
        }
        void toOwner(ushort, uint, ushort opcode, const(ubyte)[] body_)
        {
            remote.fromHome(opcode, body_);
        }
        void disconnect(ushort, uint) { remote.clientGone(); }
        void migrate(ushort, uint, const(ubyte)[] state)
        {
            log ~= "migrate";
            remote = new WorldSession(ownerContext, Character.migrationAccount(state), 1);
            assert(remote.arrive(state));
        }
        void left(ushort, uint account, bool toCharacterScreen)
        {
            log ~= "left";
            homeContext.sessions.sessionOf(account).ownerLeft(toCharacterScreen);
        }
        void remoteDone(uint) { log ~= "done"; }
        void moved(ushort, uint, ushort) { log ~= "moved"; }
    }
    auto pipe = new Pipe;
    pipe.homeContext = home;
    pipe.ownerContext = owner;
    home.playerRelay = owner.playerRelay = pipe;
    home.nodeId = 1;
    owner.nodeId = 2;
    // Everything belongs to node 2: a player simulated on node 1 moves there.
    home.cluster.regionOwnerAround = owner.cluster.regionOwnerAround = (uint, Position, float) => ushort(2);

    CharacterData c;
    c.guid = 7;
    c.account = db.accounts["PLAYER"].id;
    c.name = "Wanderer";
    c.race = 2; // an orc shaman: what `newContext` can create
    c.classId = 7;
    c.level = 1;
    db.loadable[7] = c;
    auto client = TestClient(new WorldSession(home, "127.0.0.1"), testKey);
    authenticate(client);
    client.write(Opcode.CMSG_PLAYER_LOGIN, ClientPlayerLogin(7));
    client.read();

    // Its ground is node 2's: it moves there as it logs in.
    client.session.update(1.seconds);
    assert(pipe.log == ["migrate"] && client.session.worldState == WorldState.elsewhere && client.session.owner == 2);
    assert(pipe.remote.worldState == WorldState.inWorld && owner.onlinePlayer(makeGuid(HighGuid.player, 7)) !is null);
    assert(home.onlinePlayer(makeGuid(HighGuid.player, 7)) is null);

    // The client has its create packet and can ask for its own name while the gateway waits for a route.
    client.session.gatewayPaused = true;
    client.write(Opcode.CMSG_NAME_QUERY, ClientNameQuery(c.guid));
    const nameReply = client.read();
    assert(nameReply.length == 1 && nameReply[0].opcode == Opcode.SMSG_NAME_QUERY_RESPONSE,
        "a name query during the gateway handoff must still get a reply");
    auto nameReader = ByteReader(nameReply[0].body_);
    const name = deserialize!ServerNameQueryResponse(nameReader);
    assert(name.guid == c.guid && name.name == c.name && name.race == c.race && name.gender == c.gender
        && name.classId == c.classId);

    // What the client sends while the route changes is held, and reaches the owner in order once it is ready.
    client.write(Opcode.CMSG_MESSAGECHAT, chatBody(ChatType.CHAT_MSG_SAY, "said during the hand-off"));
    client.write(Opcode.CMSG_STANDSTATECHANGE, ClientStandStateChange(1));
    assert(client.read().length == 0 && client.session.heldPackets.length == 2, "held at the gateway");
    client.session.gatewayPaused = false;
    auto released = client.read();
    const said = released.countUntil!(p => p.opcode == Opcode.SMSG_MESSAGECHAT);
    const sat = released.countUntil!(p => p.opcode == Opcode.SMSG_STANDSTATE_UPDATE);
    assert(said >= 0 && sat > said, "the owner answers both, in the order they were sent");
    assert(client.session.heldPackets.length == 0);
    client.write(Opcode.CMSG_STANDSTATECHANGE, ClientStandStateChange(0));
    client.read();

    // The client sits down: node 2 handles it, and the answer comes back to the client, encrypted for it.
    client.write(Opcode.CMSG_STANDSTATECHANGE, ClientStandStateChange(1));
    const answer = client.read();
    assert(answer.length >= 1 && opcodesOf(answer).canFind(Opcode.SMSG_STANDSTATE_UPDATE));

    // It logs out there (the 20-second logout, on node 2's clock): node 1's session is back at the character screen.
    auto now = MonoTime.currTime;
    owner.clock = () => now;
    client.write(Opcode.CMSG_LOGOUT_REQUEST, null);
    client.read();
    now += 30.seconds;
    pipe.remote.update(30.seconds);
    client.read();
    assert(pipe.log == ["migrate", "left", "done"]);
    assert(client.session.worldState == WorldState.characterScreen && client.session.owner == 0);
}

/// A gateway holds a client's packets during a hand-off: heartbeats coalesce, returned packets go first, the bound kicks.
unittest
{
    import std.typecons : BlackHole;
    import dmangos.world.core.context : PlayerRelay;
    import dmangos.world.tests.testclient;

    auto client = TestClient(new WorldSession(newContext(newDatabase()), "127.0.0.1"), testKey);
    authenticate(client);
    auto session = client.session;
    session.state_ = WorldState.elsewhere;
    session.gatewayPaused = true;
    session.holdPacket(Opcode.MSG_MOVE_START_FORWARD, [1]);
    session.holdPacket(Opcode.MSG_MOVE_HEARTBEAT, [2]);
    session.holdPacket(Opcode.MSG_MOVE_HEARTBEAT, [3]);
    session.holdPacket(Opcode.MSG_MOVE_HEARTBEAT, [4]);
    session.holdPacket(Opcode.CMSG_MESSAGECHAT, [5]);
    session.holdPacket(Opcode.MSG_MOVE_STOP, [6]);
    assert(session.heldPackets.length == 4 && session.heldPackets[1].body_ == [4],
        "a heartbeat right after another replaces it; starts, stops and chat stay, in order");
    session.packetReturned(Opcode.CMSG_MESSAGECHAT, [7]);
    session.packetReturned(Opcode.CMSG_MESSAGECHAT, [8]);
    assert(session.heldPackets[0].body_ == [7] && session.heldPackets[1].body_ == [8]
        && session.heldPackets[2].body_ == [1], "those that came back from the old owner go first, in order");
    session.holdPacket(Opcode.MSG_MOVE_HEARTBEAT, [9]);
    assert(session.heldPackets.length == 7, "after a stop, a heartbeat is kept");
    session.dropHeldPackets("a test");
    assert(session.heldPackets.length == 0 && session.heldBytes == 0 && session.returnedPackets == 0);

    // The route is ready before the old owner has sent back all it had: the client's packets wait for its word, and
    // what comes back meanwhile still goes before them.
    final class Relay : BlackHole!PlayerRelay
    {
        ubyte[] sent; // the first byte of each packet sent to the owner
        override void toOwner(ushort, uint, ushort, const(ubyte)[] body_) { sent ~= body_[0]; }
    }
    auto relay = new Relay;
    session.context.playerRelay = relay;
    session.awaitReturns(5);
    session.holdPacket(Opcode.CMSG_MESSAGECHAT, [20]);
    session.gatewayPaused = false;
    session.holdPacket(Opcode.CMSG_MESSAGECHAT, [21]);
    session.packetReturned(Opcode.CMSG_MESSAGECHAT, [19]);
    session.returnsCame(6);
    assert(session.gatewayPaused && relay.sent.length == 0, "held until that old owner's word");
    assert(session.returnsOverdue(session.context.clock() + WorldSession.returnsWait) == 5);
    session.returnsCame(5);
    assert(!session.gatewayPaused && relay.sent == [19, 20, 21], "then sent on, those that came back first");
    session.gatewayPaused = true;

    foreach (i; 0 .. WorldSession.maxHeldPackets)
        session.holdPacket(Opcode.CMSG_MESSAGECHAT, [1]);
    assert(!session.wantsClose);
    session.holdPacket(Opcode.CMSG_MESSAGECHAT, [1]);
    assert(session.wantsClose && session.heldPackets.length == 0, "beyond the bound the client is disconnected");
}

/**
 * A player away from home moving on to a third node: straight there, its home told, the
 * client's packets then going there; and back home from there.
 */
unittest
{
    import core.time : seconds;
    import std.format : format;
    import dmangos.world.core.context : PlayerRelay;
    import dmangos.world.character.player : CharacterData;
    import dmangos.world.objects : HighGuid, makeGuid;

    auto db = newDatabase();
    WorldContext[ushort] nodes;
    foreach (ushort id; 1 .. 4)
    {
        nodes[id] = newContext(db);
        nodes[id].nodeId = id;
    }

    // Three nodes joined in memory; each knows which one it is.
    static final class Mesh
    {
        WorldContext[ushort] nodes;
        WorldSession[uint][ushort] remotes; // node -> account -> owner-side session
        string[] log;
    }
    static final class Relay : PlayerRelay
    {
        Mesh mesh;
        ushort self;
        this(Mesh mesh, ushort self) { this.mesh = mesh; this.self = self; }
        void toHome(ushort home, uint account, ushort opcode, const(ubyte)[] body_)
        {
            auto session = mesh.nodes[home].sessions.sessionOf(account);
            if (session.worldState == WorldState.elsewhere && session.owner != self)
                session.ownerMoved(self);
            session.fromOwner(opcode, body_);
        }
        void toOwner(ushort owner, uint account, ushort opcode, const(ubyte)[] body_)
        {
            mesh.log ~= format!"to %s"(owner);
            if (auto s = account in mesh.remotes.require(owner, null))
                s.fromHome(opcode, body_);
        }
        void disconnect(ushort owner, uint account) { mesh.remotes[owner][account].clientGone(); }
        void migrate(ushort target, uint account, const(ubyte)[] state)
        {
            mesh.log ~= format!"migrate %s->%s"(self, target);
            if (auto home = mesh.nodes[target].sessions.sessionOf(account))
                if (home.worldState == WorldState.elsewhere)
                {
                    assert(home.arrive(state));
                    return;
                }
            const homeNode = Character.migrationHome(state);
            auto session = new WorldSession(mesh.nodes[target], Character.migrationAccount(state),
                homeNode ? homeNode : self);
            mesh.remotes.require(target, null)[account] = session;
            assert(session.arrive(state));
        }
        void left(ushort home, uint account, bool toCharacterScreen)
        {
            mesh.nodes[home].sessions.sessionOf(account).ownerLeft(toCharacterScreen);
        }
        void remoteDone(uint account) { mesh.remotes[self].remove(account); }
        void moved(ushort home, uint account, ushort next)
        {
            mesh.log ~= format!"moved %s"(next);
            mesh.nodes[home].sessions.sessionOf(account).ownerMoved(next);
        }
    }
    auto mesh = new Mesh;
    mesh.nodes = nodes;
    foreach (id, node; nodes)
        node.playerRelay = new Relay(mesh, id);
    // Node 2 owns the ground at first; then node 3; then node 1, the home.
    ushort groundOwner = 2;
    foreach (node; nodes)
        node.cluster.regionOwnerAround = (uint, Position, float) => groundOwner;
    auto now = MonoTime.currTime;
    foreach (node; nodes)
        node.clock = () => now;

    CharacterData c;
    c.guid = 7;
    c.account = db.accounts["PLAYER"].id;
    c.name = "Wanderer";
    c.race = 2; // an orc shaman: what `newContext` can create
    c.classId = 7;
    c.level = 1;
    db.loadable[7] = c;
    auto client = TestClient(new WorldSession(nodes[1], "127.0.0.1"), testKey);
    authenticate(client);
    client.write(Opcode.CMSG_PLAYER_LOGIN, ClientPlayerLogin(7));
    client.read();
    const guid = makeGuid(HighGuid.player, 7);

    client.session.update(1.seconds);
    assert(mesh.log == ["migrate 1->2"] && client.session.owner == 2);

    // Node 3's ground now: node 2 hands the player straight to node 3, and the home follows it.
    groundOwner = 3;
    now += 11.seconds;
    mesh.remotes[2][c.account].update(1.seconds);
    assert(mesh.log == ["migrate 1->2", "migrate 2->3", "moved 3"], "no stop at home on the way");
    assert(client.session.owner == 3 && client.session.worldState == WorldState.elsewhere);
    assert(nodes[3].onlinePlayer(guid) !is null && nodes[2].onlinePlayer(guid) is null);
    auto third = mesh.remotes[3][c.account];
    assert(third.home == 1, "node 3 knows the client is on node 1, not node 2");

    // The client sits: node 3 handles it, and the answer comes to the client from there.
    client.write(Opcode.CMSG_STANDSTATECHANGE, ClientStandStateChange(1));
    assert(mesh.log[$ - 1] == "to 3");
    assert(opcodesOf(client.read()).canFind(Opcode.SMSG_STANDSTATE_UPDATE));

    // Home's ground: back home from node 3.
    groundOwner = 1;
    now += 11.seconds;
    third.update(1.seconds);
    assert(mesh.log[$ - 1] == "migrate 3->1" && client.session.worldState == WorldState.inWorld);
    assert(client.session.owner == 0 && nodes[1].onlinePlayer(guid) !is null);
}

/// Whispers across nodes: to a player another node simulates, checked and delivered by that node.
unittest
{
    import dmangos.cluster.protocol : PresenceEntry;
    import dmangos.world.core.context : PresenceFlags;
    import dmangos.world.character.player : CharacterData;
    import dmangos.world.session.whisper : WhisperFrom;

    auto db = newDatabase();
    auto context = newContext(db);
    ushort sentTo;
    ulong sentGuid;
    WhisperFrom sentFrom;
    context.cluster.whisperRemote = (ushort node, ulong guid, WhisperFrom from, string text) {
        sentTo = node;
        sentGuid = guid;
        sentFrom = from;
        assert(text == "hello");
    };
    context.remotePlayers.presence(2, Yes.full, [PresenceEntry(0x77, "Faraway", 9, 2, 7, 10, 0, 12, PresenceFlags.afk, 0, "brb")], null);
    auto client = loggedIn(context, db, 7, "Whisperer", Position(0, 0, 0), AccountLevel.player, raceOrc, 0, 1,
        (ref CharacterData c) { c.classId = 7; }); // an orc shaman: what `newContext` can load
    assert(client.session.worldState == WorldState.inWorld);

    client.write(Opcode.CMSG_MESSAGECHAT, chatBody(ChatType.CHAT_MSG_WHISPER, "hello", "faraway"));
    assert(client.read().length == 0, "the receiver's node answers, not this one");
    assert(sentTo == 2 && sentGuid == 0x77 && sentFrom.guid == client.session.state.guid && sentFrom.race == 2);

    client.write(Opcode.CMSG_MESSAGECHAT, chatBody(ChatType.CHAT_MSG_WHISPER, "hello", "nobody"));
    assert(opcodesOf(client.read()) == [Opcode.SMSG_CHAT_PLAYER_NOT_FOUND]);

    // Node 2 is lost: its players with it.
    context.presenceLost(2);
    client.write(Opcode.CMSG_MESSAGECHAT, chatBody(ChatType.CHAT_MSG_WHISPER, "hello", "faraway"));
    assert(opcodesOf(client.read()) == [Opcode.SMSG_CHAT_PLAYER_NOT_FOUND]);
}

/// Whispers from another node: checked where the receiver is, the answers going back to the sender.
unittest
{
    import dmangos.world.character.player : CharacterData;
    import dmangos.world.session.whisper : deliverWhisper, WhisperFrom;

    auto db = newDatabase();
    auto context = newContext(db);
    auto gm = loggedIn(context, db, 8, "Keeper", Position(0, 0, 0), AccountLevel.player, raceOrc, 0, 1,
        (ref CharacterData c) { c.classId = 7; });
    (cast(PlayerState) gm.session.state).gmTagOn = true;
    gm.read();

    Opcode[] back;
    auto from = WhisperFrom(0x99, 2, false, 0); // a player on another node
    void whisperTo(TestClient* target)
    {
        back = null;
        deliverWhisper(target.session.character, from, "help", false,
            (ulong sender) => target.session.character.chat.allowsWhispersFrom(sender),
            (ubyte race) => cast(uint) context.clientData.teamForRace(race), (Opcode op, const(ubyte)[]) { back ~= op; });
    }
    whisperTo(&gm);
    assert(back == [Opcode.SMSG_MESSAGECHAT] && gm.read().length == 0, "the GM's automatic reply, back to the sender");
    gm.session.character.gmSession.allowedWhispers[0x99] = true;
    whisperTo(&gm);
    assert(gm.read().length == 1 && back == [Opcode.SMSG_MESSAGECHAT], "allowed: the GM hears it, the sender gets its copy");
}

/**
 * Combat with another node's creature: attacking its replica moves the player to the node that
 * simulates it, where the attack begins; while the fight lasts the player stays there, whoever owns
 * the ground.
 */
unittest
{
    import core.time : MonoTime, msecs, seconds;
    import std.algorithm.searching : canFind;
    import std.format : format;
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : factionTemplateFormat;
    import dmangos.world.core.context : PlayerRelay, WorldContext;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.core.grid : cellKeyAt;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.session.packets : ClientGuid, ClientPlayerLogin;
    import dmangos.world.character.player : CharacterData;
    import dmangos.world.cluster.replication : encodeState, Replica;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    WorldContext[ushort] nodes;
    foreach (ushort id; 1 .. 3)
    {
        nodes[id] = newCreationContext(db);
        nodes[id].nodeId = id;
    }
    static final class Mesh
    {
        WorldContext[ushort] nodes;
        WorldSession[uint][ushort] remotes;
        string[] log;
    }
    static final class Relay : PlayerRelay
    {
        Mesh mesh;
        ushort self;
        this(Mesh mesh, ushort self) { this.mesh = mesh; this.self = self; }
        void toHome(ushort home, uint account, ushort opcode, const(ubyte)[] body_)
        {
            auto session = mesh.nodes[home].sessions.sessionOf(account);
            session.fromOwner(opcode, body_);
        }
        void toOwner(ushort owner, uint account, ushort opcode, const(ubyte)[] body_)
        {
            if (auto s = account in mesh.remotes.require(owner, null))
                s.fromHome(opcode, body_);
        }
        void disconnect(ushort owner, uint account) { mesh.remotes[owner][account].clientGone(); }
        void migrate(ushort target, uint account, const(ubyte)[] state)
        {
            mesh.log ~= format!"migrate %s->%s"(self, target);
            const homeNode = Character.migrationHome(state);
            auto session = new WorldSession(mesh.nodes[target], Character.migrationAccount(state),
                homeNode ? homeNode : self);
            mesh.remotes.require(target, null)[account] = session;
            assert(session.arrive(state));
        }
        void left(ushort home, uint account, bool toCharacterScreen) {}
        void remoteDone(uint account) { mesh.remotes[self].remove(account); }
        void moved(ushort home, uint account, ushort next) {}
    }
    auto mesh = new Mesh;
    mesh.nodes = nodes;
    foreach (id, node; nodes)
    {
        node.playerRelay = new Relay(mesh, id);
        node.cluster.regionOwnerAround = (uint, Position, float) => ushort(1); // node 1's ground throughout
    }
    auto now = MonoTime.currTime;
    foreach (node; nodes)
        node.clock = () => now;

    CharacterData c;
    c.guid = 7;
    c.account = db.accounts["PLAYER"].id;
    c.name = "Wanderer";
    c.race = 1; // a human warrior: what `newCreationContext` has
    c.classId = 1;
    c.level = 1;
    c.position = Position(-8949.95f, -132.49f, 83.53f, 1.97f);
    db.loadable[7] = c;
    auto client = TestClient(new WorldSession(nodes[1], "127.0.0.1"), testKey);
    authenticate(client);
    client.write(Opcode.CMSG_PLAYER_LOGIN, ClientPlayerLogin(7));
    client.read();

    // The innkeeper, an enemy, simulated by node 2; node 1 holds a replica of it.
    const innkeeper = makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn);
    const cell = cellKeyAt(-8951, -130);
    nodes[2].map(0).peerInterest(1, [cell], null);
    auto owned = cast(Creature) nodes[2].map(0).findObject(innkeeper);
    assert(owned !is null);
    const monsters = 8u;
    nodes[2].editClientData.factionTemplates = typeof(nodes[2].editClientData.factionTemplates).parse(buildDbc(factionTemplateFormat,
        [[1u, 1, 0, 1 | 2, 2, monsters, 0, 0, 0, 0, 0, 0, 0, 0], [14u, 14, 0, monsters, monsters, 1 | 2, 0, 0, 0, 0, 0,
        0, 0, 0]]), "FactionTemplate.dbc");
    owned.factionTemplate = nodes[2].clientData.factionTemplates.lookup(14);
    nodes[1].map(0).removeObject(innkeeper);
    nodes[1].map(0).replicaCreated(owner: 2, cell: cell, guid: innkeeper, encodeState(owned, 0));
    assert(cast(Replica) nodes[1].map(0).findObject(innkeeper) !is null);

    // Attacking the replica: the player moves to node 2, and the attack begins there.
    client.write(Opcode.CMSG_ATTACKSWING, ClientGuid(innkeeper));
    assert(mesh.log == ["migrate 1->2"], "moved to the creature's node");
    auto there = mesh.remotes[2][c.account];
    there.update(50.msecs);
    assert(there.character.melee.attacking == innkeeper && owned.ai.inCombat, "fighting there");

    // The ground is node 1's, but the fight keeps the player on node 2.
    now += 11.seconds;
    there.update(1.seconds);
    assert(mesh.log == ["migrate 1->2"], "no move while fighting");
}

/**
 * Noticed by another node's creature: an enemy whose replica is near the player when it moves (within
 * its aggro radius) moves the player to the creature's node, where the creature attacks; and not
 * again for the same creature within 30 seconds.
 */
unittest
{
    import core.time : MonoTime, msecs, seconds;
    import std.algorithm.searching : canFind;
    import std.format : format;
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : factionTemplateFormat;
    import dmangos.world.core.context : PlayerRelay, WorldContext;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.core.grid : cellKeyAt;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.session.packets : ClientGuid, ClientPlayerLogin;
    import dmangos.world.character.player : CharacterData;
    import dmangos.world.cluster.replication : encodeState, Replica;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    WorldContext[ushort] nodes;
    foreach (ushort id; 1 .. 3)
    {
        nodes[id] = newCreationContext(db);
        nodes[id].nodeId = id;
    }
    static final class Mesh
    {
        WorldContext[ushort] nodes;
        WorldSession[uint][ushort] remotes;
        string[] log;
    }
    static final class Relay : PlayerRelay
    {
        Mesh mesh;
        ushort self;
        this(Mesh mesh, ushort self) { this.mesh = mesh; this.self = self; }
        void toHome(ushort home, uint account, ushort opcode, const(ubyte)[] body_)
        {
            auto session = mesh.nodes[home].sessions.sessionOf(account);
            session.fromOwner(opcode, body_);
        }
        void toOwner(ushort owner, uint account, ushort opcode, const(ubyte)[] body_)
        {
            if (auto s = account in mesh.remotes.require(owner, null))
                s.fromHome(opcode, body_);
        }
        void disconnect(ushort owner, uint account) { mesh.remotes[owner][account].clientGone(); }
        void migrate(ushort target, uint account, const(ubyte)[] state)
        {
            mesh.log ~= format!"migrate %s->%s"(self, target);
            const homeNode = Character.migrationHome(state);
            auto session = new WorldSession(mesh.nodes[target], Character.migrationAccount(state),
                homeNode ? homeNode : self);
            mesh.remotes.require(target, null)[account] = session;
            assert(session.arrive(state));
        }
        void left(ushort home, uint account, bool toCharacterScreen) {}
        void remoteDone(uint account) { mesh.remotes[self].remove(account); }
        void moved(ushort home, uint account, ushort next) {}
    }
    auto mesh = new Mesh;
    mesh.nodes = nodes;
    foreach (id, node; nodes)
    {
        node.playerRelay = new Relay(mesh, id);
        node.cluster.regionOwnerAround = (uint, Position, float) => ushort(1); // node 1's ground throughout
    }
    auto now = MonoTime.currTime;
    foreach (node; nodes)
        node.clock = () => now;

    CharacterData c;
    c.guid = 7;
    c.account = db.accounts["PLAYER"].id;
    c.name = "Wanderer";
    c.race = 1; // a human warrior: what `newCreationContext` has
    c.classId = 1;
    c.level = 1;
    c.position = Position(-8949.95f, -132.49f, 83.53f, 1.97f);
    db.loadable[7] = c;
    auto client = TestClient(new WorldSession(nodes[1], "127.0.0.1"), testKey);
    authenticate(client);
    client.write(Opcode.CMSG_PLAYER_LOGIN, ClientPlayerLogin(7));
    client.read();
    const monsters = 8u, humans = client.session.state.values.factionTemplate;
    foreach (node; nodes)
        node.editClientData.factionTemplates = typeof(node.editClientData.factionTemplates).parse(buildDbc(factionTemplateFormat,
            [[humans, 1, 0, 1 | 2, 2, monsters, 0, 0, 0, 0, 0, 0, 0, 0], [14u, 14, 0, monsters, monsters, 1 | 2, 0, 0, 0,
            0, 0, 0, 0, 0]]), "FactionTemplate.dbc");

    // The innkeeper, an enemy, simulated by node 2; node 1 holds a replica of it.
    const innkeeper = makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn);
    const cell = cellKeyAt(-8951, -130);
    nodes[2].map(0).peerInterest(1, [cell], null);
    auto owned = cast(Creature) nodes[2].map(0).findObject(innkeeper);
    assert(owned !is null);
    owned.factionTemplate = nodes[2].clientData.factionTemplates.lookup(14);
    owned.values.setFactionTemplate(14u);
    foreach (node; nodes)
        node.worldData.creatureTemplates.edit(creatureInnkeeper).detection = 20;
    nodes[1].map(0).removeObject(innkeeper);
    nodes[1].map(0).replicaCreated(owner: 2, cell: cell, guid: innkeeper, encodeState(owned, 0));
    assert(cast(Replica) nodes[1].map(0).findObject(innkeeper) !is null);
    const second = makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn + 1);
    nodes[1].map(0).replicaCreated(owner: 2, cell: cell, guid: second, encodeState(owned, 0));

    // The player moves near it: node 1 judges the creature would notice it, and it moves to node 2.
    auto moving = client.session.character;
    nodes[1].map(0).refreshVisibility(moving);
    const movement = moving.state.movement;
    moving.movement.movedOn(movement, Opcode.MSG_MOVE_HEARTBEAT);
    assert(mesh.log == ["migrate 1->2"], "moved to the creature's node");
    auto there = mesh.remotes[2][c.account];
    there.update(50.msecs);
    assert(owned.ai.inCombat && owned.ai.currentVictim == 7, "noticed, and attacked, there");
}

/// A gateway's GM restored from its checkpoint after its worker crashed keeps its GM toggles, as far as its staff
/// role allows them then: a checkpoint read back never grants what the account may not have.
unittest
{
    import core.time : msecs;
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.cluster.protocol : SimulationOwner;
    import dmangos.world.core.context : PlayerRelay;
    import dmangos.world.character.player : PlayerFlags;

    static final class Gateway : PlayerRelay // node 4, the gateway: what the worker sends it goes nowhere
    {
        void toHome(ushort, uint, ushort, const(ubyte)[]) {}
        void toOwner(ushort, uint, ushort, const(ubyte)[]) {}
        void disconnect(ushort, uint) {}
        void migrate(ushort, uint, const(ubyte)[]) {}
        void left(ushort, uint, bool) {}
        void moved(ushort, uint, ushort) {}
        void remoteDone(uint) {}
    }

    auto db = newDatabase();
    auto crashed = newCreationContext(db);
    auto client = loggedIn(crashed, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.gameMaster);
    client.session.gatewayHome = SimulationOwner(4, 1);
    foreach (command; [".cheat god on", ".cheat triggerpass on", ".gm on", ".invisible"])
        client.say(command);
    auto gm = client.session.character;
    gm.gmSession.allowedWhispers[8] = true; // `.gm allowwhispers Jaina`
    assert(gm.gmSession.godModeCheat && gm.gmSession.triggerpassCheat && gm.state.gmTagOn && gm.state.gmInvisible && gm.gmSession.invincible);
    client.session.update(50.msecs);
    assert(db.loadGmSession(7).length, "the toggles are checkpointed as they are set");

    // The worker dies with it (nothing more is written); another restores the login from the checkpoint.
    Character restore()
    {
        auto replacement = newCreationContext(db);
        replacement.playerRelay = new Gateway;
        replacement.cluster.ownsCell = (uint, ulong) => true;
        auto session = new WorldSession(replacement, db.accounts["ANDUIN"], 4);
        session.gatewayHome = SimulationOwner(4, 1);
        assert(session.beginGatewayRecovery(7, 5875));
        session.finishGatewayRecovery();
        assert(session.character !is null);
        return session.character;
    }

    auto back = restore();
    assert(back.gmSession.godModeCheat && back.gmSession.triggerpassCheat && !back.gmSession.powerCheat, "the cheats it had, and no others");
    assert(back.state.gmTagOn && back.state.hasFlag(PlayerFlags.gm), "GM mode");
    assert(back.state.gmInvisible && back.gmSession.invincible, "invisible");
    assert(8 in back.gmSession.allowedWhispers);

    // Its staff role is taken away before it is restored again: nothing comes back.
    db.gmAccessRows.remove(client.session.account.id);
    auto demoted = restore();
    assert(!demoted.gmSession.godModeCheat && !demoted.gmSession.triggerpassCheat && !demoted.gmSession.invincible, "no cheat it may not have");
    assert(!demoted.state.gmTagOn && !demoted.state.hasFlag(PlayerFlags.gm) && !demoted.state.gmInvisible);
    assert(demoted.gmSession.allowedWhispers.length == 0);
}

/// A level gained raises the weapon skills' maximum to 5 a level, and that maximum is saved: after a relog the
/// player keeps it (the server had kept it in the fields alone, so a level 60 logged in with its level 1 caps).
unittest
{
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    enum uint unarmed = 162;
    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
    anduin.read();
    auto character = anduin.session.character;
    character.gmActions.applySkill(unarmed, 1, 5); // as a new character has it
    character.gmActions.applyLevel(10);
    assert(character.state.skillValue(unarmed) == [1, 50], "5 a level");
    assert(db.skillRows[7][unarmed] == [1, 50], "and saved");
}
