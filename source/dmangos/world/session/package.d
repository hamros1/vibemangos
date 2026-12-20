/**
 * One client's connection to the world server.
 *
 * Like the login session, `WorldSession` does no I/O. It takes the bytes
 * that arrive and produces the bytes to send, so the unit tests below play
 * a whole client conversation without sockets.
 *
 * The handshake:
 * $(OL
 *   $(LI the server sends `SMSG_AUTH_CHALLENGE` with a random seed;)
 *   $(LI the client answers `CMSG_AUTH_SESSION` with SHA1(account, 0, its seed, the server seed, K),
 *        where K is the session key the login server stored in `account.sessionkey`;)
 *   $(LI from then on, every header is encrypted with K (`dmangos.protocol.crypt`);)
 *   $(LI the server replies `SMSG_ADDON_INFO` and `SMSG_AUTH_RESPONSE` (AUTH_OK).)
 * )
 * The client is then on the character screen, where characters can be listed,
 * created (`dmangos.world.character.playercreate`) and deleted, each request checked
 * first.
 *
 * `CMSG_PLAYER_LOGIN` enters the world.
 *
 * The handlers are grouped by subject, one module per group, each a mixin
 * template that `WorldSession` mixes in:
 * $(UL
 *   $(LI `dmangos.world.session.charscreen`: the character list, creation, deletion and logging in;)
 *   $(LI `dmangos.world.session.inworld`: logging out, movement, queries, chat and settings.)
 * )
 * A mixed-in handler is a member of `WorldSession`, with the same access to its
 * state as the handlers here, and `PacketDispatch` finds it like any other.
 */
module dmangos.world.session;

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
import dmangos.protocol.crypt : clientHeaderLength, HeaderCrypt;
import dmangos.world.data.database : PartySummonCheckpoint, WorldAccount;
import dmangos.world.objects : UpdateData, UpdatePacket;
import dmangos.world.core.map : Inhabitant, Map;
import dmangos.world.character.player : CharacterData, DeathState, PlayerState, PlayerFlags, Viewer;
import dmangos.protocol.opcodes;
import dmangos.world.session.packets;
import dmangos.world.character : Character;
import dmangos.protocol.packet : Packet;
import dmangos.world.core.idsource : IdSource;
import dmangos.world.core.worldenvironment : WorldEnvironment;
import std.typecons : No;

/// Where a session is in the protocol.
enum WorldState
{
    awaitingAuth,    /// challenge sent, waiting for CMSG_AUTH_SESSION
    characterScreen, /// authenticated; the client shows its character list
    inWorld,         /// playing a character
    elsewhere,       /// playing a character simulated on another node of the cluster
    savingLogout,    /// left the world, waiting for the local writer before the character screen opens
    closed,
}

package(dmangos.world) alias Handles = HandlesFor!(Opcode, WorldState); /// the attribute that routes a world packet to its handler

/// Pings closer together than this count as over-speed.
private enum minimumPingInterval = 27.seconds;

/// The most unprocessed input buffered: two maximum-size packets.
private enum maxBufferedInput = 2 * (clientHeaderLength + maxClientPacketSize);

package(dmangos.world) struct GatewayRecoveryCheckpoints
{
    string ongoingEffects;
    PartySummonCheckpoint summonOffer;
    string gmSession; /// `dmangos_gm_session`: the login's GM toggles (`Character.restoreGmSession`)
}

/// See the module documentation.
final class WorldSession : NetSession, ReusesOutput, BoundedOutput
{
    private IdSource ids; /// the world context's role (docs/ARCHITECTURE.md, "Dependencies")
    /// See `BoundedOutput`: `max_pending_output_kb`.
    @property size_t outputLimit() const
    {
        return size_t(env.settings.maxPendingOutputKb) * 1024;
    }

    // A player simulated on another node than its client's (docs/CLUSTER.md).
    package(dmangos.world) ushort ownerNode;              // home: the node simulating this session's player; 0: here
    package(dmangos.world) ushort homeNode;               // owner: the node holding this session's client; 0: here
    package(dmangos.world) bool releaseWhenBack;          // home: the client left while elsewhere; release once the owner saved
    private bool gatewayPaused_;           // home: keep the socket alive while its owner is unreachable
    private ushort returnsFrom;            // home: the old owner that may still send packets back (`awaitReturns`)
    private MonoTime returnsBy;            // home: until when they are waited for
    package(dmangos.world) HeldPacket[] heldPackets;      // home: what the client sent meanwhile, in order (`holdPacket`)
    package(dmangos.world) size_t heldBytes, returnedPackets;
    private MonoTime heldSince;
    package(dmangos.world) SimulationOwner gatewayHome;   // owner: the gateway's incarnation
    package(dmangos.world) uint gatewayCharacter;         // owner: the simulated character, including while loading
    package(dmangos.world) bool gatewayFenced;            // owner: its lease ended while the gateway still has the client
    package(dmangos.world) ulong gatewayToken;            // owner: the coordinator's route for this simulation
    private CharacterData recovery;        // owner: durable state while recovering, until the client loads the map
    private GatewayRecoveryCheckpoints recoveryCheckpoints;
    private MonoTime recoveryReadyBy;      // owner: waiting for the checkpoint and ownership grant
    private MonoTime recoveryReadAt;
    private bool recoveryClaimPending;

    /// The character in the world (docs/DESIGN.md, step 3); null at the character screen.
    package(dmangos.world) Character playing;

    /// A client packet held at the gateway while its player's route changes.
    private static struct HeldPacket
    {
        Opcode opcode;
        immutable(ubyte)[] body_;
    }

    /// The most packets, and bytes, held for one client during a hand-off; beyond them it is disconnected.
    enum size_t maxHeldPackets = 1024, maxHeldBytes = 256 * 1024;

    /// How long a gateway waits for its player's old owner to send back what reached it after the player left.
    enum Duration returnsWait = 5.seconds;

    /**
     * Home (a gateway): while true the player's route is changing (a hand-off to another worker, or its owner out
     * of reach), or its old owner may still send back packets that reached it after the player left
     * (`awaitReturns`). What the client sends meanwhile is held (`holdPacket`), and goes on to the owner, in order,
     * once the route is ready again and the old owner has sent back what it had.
     */
    package(dmangos.world) @property bool gatewayPaused() const
    {
        return gatewayPaused_ || returnsFrom;
    }

    /// ditto: the route changes, or is ready again.
    package(dmangos.world) @property void gatewayPaused(bool paused)
    {
        const resumed = gatewayPaused && !paused && !returnsFrom;
        gatewayPaused_ = paused;
        if (resumed)
            releaseHeldPackets();
    }

    /**
     * Home: the player has just left `oldOwner`, which sends back the client's packets that reach it after that
     * (`packetReturned`), then says it has no more (`returnsCame`): it was asked after the last packet relayed to it,
     * on the same link. Until then, or for at most `returnsWait`, the client's packets are held even once the
     * route is ready again: sent on to the next owner at once, they would overtake those still coming back.
     */
    package(dmangos.world) void awaitReturns(ushort oldOwner)
    {
        returnsFrom = oldOwner;
        returnsBy = env.now() + returnsWait;
    }

    /// Home: the old owner the client's packets wait for (`awaitReturns`), if it has been waited for until `now`.
    package(dmangos.world) ushort returnsOverdue(MonoTime now) const
    {
        return returnsFrom && now >= returnsBy ? returnsFrom : 0;
    }

    /// Home: the old owner awaited (`awaitReturns`); 0 if none.
    package(dmangos.world) @property ushort awaitedOwner() const
    {
        return returnsFrom;
    }

    /// Home: `oldOwner` has sent back what it had (or is gone): once the route is ready, what was held goes on.
    package(dmangos.world) void returnsCame(ushort oldOwner)
    {
        if (!returnsFrom || returnsFrom != oldOwner)
            return;
        returnsFrom = 0;
        if (!gatewayPaused_)
            releaseHeldPackets();
    }

    /**
     * Holds a client packet sent while the route changes, for the next owner. Everything is kept, in order:
     * chat, commands, casts, and moves, whose starts, stops, jumps and landings the owner must see in turn (a
     * landing deals the fall's damage). Only a heartbeat right after another replaces it: it says no more than
     * where the client is now. The owner checks the moves as it would have live: the arrival resets its movement
     * check at the saved position, and a client that went further than its speed allows meanwhile is put back,
     * whether its moves come one by one or at once. A client that sends more than the bound is disconnected:
     * dropping some of its packets would play the rest out of order.
     */
    package(dmangos.world) void holdPacket(Opcode opcode, const(ubyte)[] body_)
    {
        if (opcode == Opcode.MSG_MOVE_HEARTBEAT && heldPackets.length > returnedPackets
            && heldPackets[$ - 1].opcode == Opcode.MSG_MOVE_HEARTBEAT)
        {
            heldBytes = heldBytes - heldPackets[$ - 1].body_.length + body_.length;
            heldPackets[$ - 1].body_ = body_.idup;
            return;
        }
        if (heldPackets.length >= maxHeldPackets || heldBytes + body_.length > maxHeldBytes)
        {
            warning!"%s: '%s' sent over %s packets (%s bytes) while its character changed servers; disconnecting"(
                remoteAddress, account.username, heldPackets.length, heldBytes);
            heldPackets = null;
            heldBytes = returnedPackets = 0;
            kick("too many packets during a hand-off");
            return;
        }
        if (!heldPackets.length)
            heldSince = MonoTime.currTime;
        heldPackets ~= HeldPacket(opcode, body_.idup);
        heldBytes += body_.length;
    }

    /**
     * Home: a packet relayed to the old owner before the route changed that reached it after the player had left
     * it: it came back. It goes before those held since, after those that came back before it.
     */
    package(dmangos.world) void packetReturned(Opcode opcode, const(ubyte)[] body_)
    {
        import std.array : insertInPlace;

        if (!gatewayPaused || state_ != WorldState.elsewhere)
        {
            if (state_ == WorldState.elsewhere)
            {
                warning!"%s: a packet '%s' sent to its old owner came back after the hand-off: sent on late, after newer ones"(
                    remoteAddress, account.username);
                context.relayToOwner(ownerNode, account.id, cast(ushort) opcode, body_); // late, but not lost
            }
            return;
        }
        if (!heldPackets.length)
            heldSince = MonoTime.currTime;
        heldPackets.insertInPlace(returnedPackets++, HeldPacket(opcode, body_.idup));
        heldBytes += body_.length;
    }

    /// Home: the route is ready again; what the client sent meanwhile goes on to the owner, in order.
    private void releaseHeldPackets()
    {
        if (!heldPackets.length)
            return;
        auto held = heldPackets;
        const waited = (MonoTime.currTime - heldSince).total!"msecs", returned = returnedPackets;
        heldPackets = null;
        heldBytes = returnedPackets = 0;
        enum released = "%s: %s packet(s) '%s' sent during its hand-off go on after %s ms, %s of them back from its old owner";
        if (waited >= 500 || returned)
            info!released(remoteAddress, held.length, account.username, waited, returned);
        else
            trace!released(remoteAddress, held.length, account.username, waited, returned);
        foreach (i, packet; held)
        {
            if (gatewayPaused || wantsClose)
            {
                if (gatewayPaused)
                    foreach (rest; held[i .. $])
                        holdPacket(rest.opcode, rest.body_);
                return;
            }
            auto reader = ByteReader(packet.body_);
            handle(packet.opcode, reader);
        }
    }

    /// Home: the route did not go on as it was (the character left, or is restored from its checkpoint).
    package(dmangos.world) void dropHeldPackets(string why)
    {
        returnsFrom = 0; // what still comes back would go to a character that is not there
        if (!heldPackets.length)
            return;
        info!"%s: %s packet(s) '%s' sent during its hand-off dropped: %s"(remoteAddress, heldPackets.length,
            account.username, why);
        heldPackets = null;
        heldBytes = returnedPackets = 0;
    }

    private bool admitted;                 // the account is this session's (see `admit`)
    private bool characterListWaiting;     // list only after an earlier session has saved and released the account
    private bool loginWaiting;             // a player login waits for that
    private ClientPlayerLogin pendingLogin;

    mixin PacketDispatch!Handles;

    package(dmangos.world)
    {
        import dmangos.world.character : PlayerDirectory;
        PlayerDirectory players; /// the players, here and on other nodes
        WorldContext context;
        /// What the session runs on (docs/ARCHITECTURE.md, "Dependencies"): its character-screen handlers read the
        /// data, settings, time and database through it.
        WorldEnvironment env;
        string remoteAddress;
        WorldState state_ = WorldState.awaitingAuth;
        bool finishing;
        bool registered; // listed in the context's session table
        ubyte[] input;
        OutputBuffer output;
        ubyte[] spareOutput;     // the memory of a sent array, given back by the server, for the next output
        ubyte[][] lentOutput;    // the memory of the arrays handed to the server, to know a returned one's whole
        import std.stdio : File;
        File packetLog;          // `packet_log`: what this connection was sent
        bool packetLogFailing;   // its last line could not be written (told once)
        HeaderCrypt crypt;
        uint serverSeed;

        // A decrypted header whose body has not fully arrived yet. Headers are
        // decrypted exactly once, because decryption advances the key stream.
        bool haveHeader;
        uint bodyLength;
        uint pendingOpcode;

        WorldAccount account;
        uint build;
        string carriedAddress;   // the client's address, for a player whose home is another node
        MonoTime lastPing;
        bool pinged;
        uint overspeedPings;
        uint latency;
        bool tutorialRowMissing; // the account's character_tutorial row is written with its first character

    }

    invariant
    {
        assert(state_ != WorldState.characterScreen && state_ != WorldState.inWorld && state_ != WorldState.elsewhere
            && state_ != WorldState.savingLogout
            || (crypt.active && account.hasSessionKey) || homeNode != 0,
            "an authenticated session always encrypts with its account's session key (unless its client is elsewhere)");
        import std.format : format;

        assert((state_ == WorldState.inWorld) == (playing !is null),
            format!"a character exists exactly while in the world (state %s, character %s)"(state_, playing !is null));
        assert(input.length <= maxBufferedInput);
    }

    /// Starts a session and queues `SMSG_AUTH_CHALLENGE`.
    this(WorldContext context, string remoteAddress)
    in (context !is null)
    {
        this.ids = context;
        this.context = context;
        this.players = context;
        this.env = context;
        this.remoteAddress = remoteAddress;
        serverSeed = littleEndianToNative!uint(secureRandom!4);
        send(ServerAuthChallenge(serverSeed: serverSeed)); // (by name: 3.3.5a's has a field before it)
    }

    /**
     * A session whose client is on node `home`: its player's simulation came here. It has
     * no socket: what it sends goes to `home`, what the client sends comes through `fromHome`.
     */
    this(WorldContext context, WorldAccount account, ushort home)
    in (context !is null && home != 0)
    {
        import std.conv : to;

        this.context = context;
        this.ids = context;
        this.players = context;
        this.env = context;
        this.remoteAddress = "client on node " ~ home.to!string;
        this.account = account;
        homeNode = home;
        admitted = true;
        state_ = WorldState.characterScreen;
    }

    /// The node holding this session's client, if it is another; 0 if here.
    @property ushort home() const pure nothrow @nogc @safe
    {
        return homeNode;
    }

    /// The node simulating this session's player, if it is another; 0 if here.
    @property ushort owner() const pure nothrow @nogc @safe
    {
        return ownerNode;
    }

    /// Owner: a packet from the client, relayed by its home node.
    void fromHome(ushort opcode, const(ubyte)[] body_)
    {
        auto reader = ByteReader(body_);
        handle(cast(Opcode) opcode, reader);
    }

    /// Home: a packet for the client from the node simulating its player.
    void fromOwner(ushort opcode, const(ubyte)[] body_)
    {
        if (!wantsClose)
            frame(cast(Opcode) opcode, body_);
    }

    /**
     * Home: the player's simulation came back here, or moved on to node `next` (0: it left the world
     * there, `toCharacterScreen` saying whether by logging out).
     */
    void ownerLeft(bool toCharacterScreen)
    {
        ownerNode = 0;
        if (releaseWhenBack || state_ == WorldState.closed)
        {
            // The client is gone and the owner has saved the character: the account is free.
            if (registered)
                context.sessions.removeSession(account.id, this);
            registered = false;
            state_ = WorldState.closed;
            return;
        }
        state_ = toCharacterScreen ? WorldState.characterScreen : WorldState.closed;
        if (!toCharacterScreen)
            finish();
    }

    /// Home: the player's simulation moved on to node `next` (from one third node to another).
    void ownerMoved(ushort next)
    {
        if (state_ == WorldState.elsewhere)
            ownerNode = next;
    }

    /**
     * The player's simulation arrives here from another node (`Character.arrive`): its character is
     * made; false if it cannot be loaded.
     */
    bool arrive(const(ubyte)[] state)
    {
        auto arriving = new Character(this, context);
        return arriving.arrive(state); // it becomes `playing` as it enters the world
    }

    /// Prepares the replacement world. Gameplay resumes with the existing client's worldport acknowledgement.
    package(dmangos.world) bool beginGatewayRecovery(uint guid, uint clientBuild)
    {
        if (!guid || !context.cluster.sharesCells)
            return false;
        build = clientBuild;
        gatewayCharacter = guid;
        const now = env.now();
        recoveryReadyBy = now + 15.seconds;
        return pollGatewayRecovery(now);
    }

    private bool readGatewayCheckpoint(MonoTime now)
    {
        import dmangos.mysql : DatabaseException;

        if (now < recoveryReadAt)
            return true;
        try
        {
            auto loaded = env.worldDatabase.loadCharacter(gatewayCharacter);
            if (loaded.isNull || loaded.get.account != account.id || !loaded.get.position.isFinite
                || env.worldData.createInfo(loaded.get.race, loaded.get.classId) is null)
                return false;
            const ongoing = env.worldDatabase.loadPlayerSummons(gatewayCharacter);
            const offer = env.worldDatabase.loadPartySummonOffer(gatewayCharacter);
            const gm = env.worldDatabase.loadGmSession(gatewayCharacter);
            recoveryCheckpoints = GatewayRecoveryCheckpoints(ongoing, offer, gm);
            recovery = loaded.get;
        }
        catch (DatabaseException error)
        {
            recoveryReadAt = now + 1.seconds;
            warning!"%s: could not read character %s's recovery checkpoint: %s"(remoteAddress, gatewayCharacter, error.msg);
        }
        return true;
    }

    /// The gateway can see the replacement's grant before its map is ready to simulate.
    package(dmangos.world) bool pollGatewayRecovery(MonoTime now)
    {
        if (recoveryReadyBy == MonoTime.init)
            return true;
        if (now >= recoveryReadyBy)
        {
            warning!"%s: timed out restoring character %s"(remoteAddress, gatewayCharacter);
            return false;
        }
        if (!recovery.guid && !readGatewayCheckpoint(now))
            return false;
        if (recovery.guid && ownsRecoveryPosition(recovery) && readyToRestoreGateway(now))
        {
            recoveryReadyBy = MonoTime.init;
            const at = recovery.position;
            send(ServerTransferPending(recovery.map));
            send(ServerNewWorld(recovery.map, at.x, at.y, at.z, at.orientation));
        }
        return true;
    }

    /// Keep the database wait in the recovery poll, before the client acknowledges its replacement map.
    private bool readyToRestoreGateway(MonoTime now)
    {
        import dmangos.mysql : DatabaseException;
        import dmangos.world.core.config : writeStreamOf;

        if (now < recoveryReadAt)
            return false;
        auto database = env.worldDatabase;
        const stream = writeStreamOf(env.settings);
        try
        {
            if (!recoveryClaimPending)
            {
                database.claimCharacter(gatewayCharacter, stream);
                recoveryClaimPending = true;
            }
            if (database.characterWriteStream(gatewayCharacter) == stream)
                return true;
            recoveryClaimPending = false;
        }
        catch (DatabaseException error)
        {
            warning!"%s: waiting for character %s's recovery claim: %s"(remoteAddress, gatewayCharacter, error.msg);
        }
        recoveryReadAt = now + 1.seconds;
        return false;
    }

    private bool ownsRecoveryPosition(const ref CharacterData saved)
    {
        import dmangos.grid : cellKeyAt;

        return env.canWrite() && context.cluster.sharesCells
            && context.cluster.ownsCell(saved.map, cellKeyAt(saved.position.x, saved.position.y))
            && players.onlinePlayer(ids.playerGuid(saved.guid)) is null
            && context.battlegrounds.mapReady(saved.map);
    }

    package(dmangos.world) void finishGatewayRecovery()
    {
        if (!ownsRecoveryPosition(recovery))
            return clientGone();
        auto saved = recovery;
        const checkpoints = recoveryCheckpoints;
        recovery = CharacterData.init;
        recoveryCheckpoints = GatewayRecoveryCheckpoints.init;
        recoveryClaimPending = false;
        info!"%s: '%s' restored for its gateway from its last saved state (map %s at %.1f %.1f)"(remoteAddress,
            saved.name, saved.map, saved.position.x, saved.position.y);
        auto entering = new Character(this, context);
        entering.enterWorldAtLogin(saved, &checkpoints);
    }

    /// Owner: the client is gone; the player leaves the world here, saved.
    void clientGone()
    {
        if (playing !is null)
            playing.leave("disconnected", No.loggingOut);
        else if (recovery.guid || recoveryReadyBy != MonoTime.init)
        {
            recovery = CharacterData.init;
            recoveryCheckpoints = GatewayRecoveryCheckpoints.init;
            recoveryReadyBy = MonoTime.init;
            recoveryClaimPending = false;
            context.playerRelay.left(homeNode, account.id, false);
            context.playerRelay.remoteDone(account.id);
        }
        state_ = WorldState.closed;
    }

    /// Where the session is: the character screen, in the world, elsewhere (`WorldState`).
    @property WorldState worldState() const
    {
        return state_;
    }

    /// The client's address (the one it connected from, when its simulation moved here from its home).
    @property string address() const
    {
        return carriedAddress.length ? carriedAddress : remoteAddress;
    }

    /// True when the connection should be closed once pending output is flushed.
    @property bool wantsClose() const
    {
        return finishing || state_ == WorldState.closed;
    }

    /// The round-trip time the client last reported, in milliseconds.
    @property uint latencyMs() const
    {
        return latency;
    }

    /// Feeds received bytes and handles every complete packet among them.
    /// A packet whose handling takes longer than this is logged: every other client waits meanwhile.
    private enum slowPacket = 200.msecs;

    void receive(scope const(ubyte)[] data)
    {
        if (wantsClose)
            return;
        if (input.length + data.length > maxBufferedInput)
        {
            warning!"%s: too much unprocessed input, disconnecting"(remoteAddress);
            disconnect();
            return;
        }

        input ~= data;
        while (!wantsClose)
        {
            if (!haveHeader)
            {
                if (input.length < clientHeaderLength)
                    break;
                ubyte[clientHeaderLength] header = input[0 .. clientHeaderLength];
                input = input[clientHeaderLength .. $];
                crypt.decryptHeader(header);

                const size = bigEndianToNative!ushort(header[0 .. 2]); // counts the 4-byte opcode
                pendingOpcode = littleEndianToNative!uint(header[2 .. 6]);
                if (size < 4 || size > maxClientPacketSize || pendingOpcode >= numMessageTypes)
                {
                    warning!"%s: malformed packet header (size %s, opcode 0x%X)"(remoteAddress, size, pendingOpcode);
                    disconnect();
                    break;
                }
                bodyLength = size - 4;
                haveHeader = true;
            }

            if (input.length < bodyLength)
                break;
            auto reader = ByteReader(input[0 .. bodyLength]);
            input = input[bodyLength .. $];
            haveHeader = false;
            const started = MonoTime.currTime;
            handle(cast(Opcode) pendingOpcode, reader);
            const took = MonoTime.currTime - started;
            if (took > slowPacket)
                warning!"%s: handling %s took %s ms"(remoteAddress, cast(Opcode) pendingOpcode, took.total!"msecs");
        }
        if (input.length == 0 || wantsClose)
            input = null;
    }

    /// Takes the bytes that should be sent to the client; the next go into a returned array, if any.
    ubyte[] takeOutput()
    {
        if (output.length == 0)
            return null;
        if (lentOutput.length >= 4)
            lentOutput.length = 0; // never given back (a connection that cannot send): forgotten
        lentOutput ~= output.memory;
        auto pending = output.take(spareOutput);
        spareOutput = null;
        return pending;
    }

    /// See `ReusesOutput`: an array the server has sent, kept for the next output (the largest of two).
    void returnOutput(ubyte[] buffer)
    {
        // The whole of the memory it was written in (it was handed over as the written part).
        foreach (i, memory; lentOutput)
            if (memory.ptr is buffer.ptr)
            {
                lentOutput[i] = lentOutput[$ - 1];
                lentOutput.length -= 1;
                lentOutput.assumeSafeAppend();
                if (output.length == 0 && memory.length > output.capacity)
                    output.take(memory);
                else if (memory.length > spareOutput.length)
                    spareOutput = memory;
                return;
            }
    }

    /// The state of the character being played, if any (its `PlayerState`).
    @property const(PlayerState) state() const
    {
        return playing is null ? null : playing.state;
    }

    /// The character in the world (its `Character`); null at the character screen.
    @property Character character()
    {
        return playing;
    }

    /// One tick of the world update: the character's (`Character.update`).
    void update(Duration elapsed)
    {
        if (playing !is null)
            playing.update(elapsed);
    }

    /**
     * Frames a packet for the client; with `packet_log` set, also writes it there (a file per
     * connection, once the account is known): the time in milliseconds, the opcode and the body in hex.
     * For finding which packet a client cannot take.
     */
    private void frame(Opcode opcode, scope const(ubyte)[] body_)
    {
        if (retiredOpcode(opcode))
            return; // (another message in this client: `retiredOpcode`)
        appendPacket(output, opcode, body_, crypt);
        if (env.settings.packetLog.length && account.username.length)
            logPacket(opcode, body_);
    }

    private void logPacket(Opcode opcode, scope const(ubyte)[] body_, string direction = "")
    {
        import std.conv : to;
        import std.datetime.systime : Clock;
        import std.format : format;
        import std.path : buildPath;
        import std.stdio : File;

        try
        {
            if (!packetLog.isOpen)
                packetLog = File(buildPath(env.settings.packetLog, format!"%s-%s.log"(account.username,
                    Clock.currTime.toUnixTime)), "w");
            const name = () { try return opcode.to!string; catch (Exception) return format!"0x%03X"(cast(uint) opcode); }();
            packetLog.writefln!"%s %s%s %(%02x%)"(Clock.currStdTime / 10_000, direction, name, body_);
            packetLog.flush();
            packetLogFailing = false;
        }
        catch (Exception e)
        {
            // The game goes on; a failing log (a full disk, say) is told once, and again only after a line got through.
            if (!packetLogFailing)
                warning!"%s: the packet log cannot be written: %s"(account.username, e.msg);
            packetLogFailing = true;
        }
    }

    /// Frames a packet another player's session (or the map) sends to this client.
    void deliver(const Packet packet)
    {
        deliver(packet.opcode, packet.body_);
    }

    /// ditto
    void deliver(Opcode opcode, const(ubyte)[] body_)
    {
        if (homeNode)
            return context.relayToHome(homeNode, account.id, cast(ushort) opcode, body_);
        if (!wantsClose)
            frame(opcode, body_);
    }

    /// Saves the character if one is being played, and removes the session from the context's table.
    void disconnected()
    {
        if (state_ == WorldState.elsewhere)
        {
            // The owner saves the player first; the account is released when it says so (`ownerLeft`).
            context.relayDisconnect(ownerNode, account.id);
            releaseWhenBack = true;
            state_ = WorldState.closed;
            return;
        }
        if (releaseWhenBack)
            return;
        if (playing !is null)
            playing.leave("disconnected", No.loggingOut);
        if (registered)
            context.sessions.removeSession(account.id, this);
        registered = false;
        state_ = WorldState.closed;
    }

    /// The session may enter the world (at once standalone; in a cluster once the account is its): character-screen requests waiting for the account can now run.
    void admit()
    {
        admitted = true;
        if (state_ != WorldState.characterScreen)
            return;
        if (characterListWaiting)
        {
            characterListWaiting = false;
            handleCharEnum();
        }
        if (loginWaiting)
        {
            loginWaiting = false;
            handlePlayerLogin(pendingLogin);
        }
    }

    /// Ends the session, e.g. because the account logged in again.
    void kick(string reason)
    {
        info!"%s: '%s' kicked: %s"(remoteAddress, account.username, reason);
        disconnect();
    }

    /// Keep the character screen closed until this server's writer finishes the logout.
    package(dmangos.world) void waitForLogoutSave()
    {
        state_ = WorldState.savingLogout;
        context.sessions.completeLogoutAfterWrites(this);
    }

    package(dmangos.world) void logoutSaved()
    {
        if (state_ != WorldState.savingLogout || wantsClose)
            return;
        if (!env.canWrite())
            return disconnect();
        state_ = WorldState.characterScreen;
        send(ServerLogoutComplete());
    }

package(dmangos.world):
    void handle(Opcode opcode, ref ByteReader reader)
    {
        if (retiredOpcode(opcode, fromClient: true))
            return; // (another message in this client, which this server does not handle: `retiredOpcode`)
        // `packet_log`: what the client sends too, marked "<" (as it is read: a copy of the reader).
        if (env.settings.packetLog.length && account.username.length)
        {
            auto copy = reader;
            logPacket(opcode, copy.readBytes(copy.remaining), "<");
        }
        // Name lookups can be answered at the gateway even while the owner is changing.
        const gatewayNameQuery = state_ == WorldState.elsewhere && env.settings.cluster.gateway
            && opcode == Opcode.CMSG_NAME_QUERY;
        if (state_ == WorldState.elsewhere && !gatewayPaused && !gatewayNameQuery)
            return context.relayToOwner(ownerNode, account.id, cast(ushort) opcode, reader.readBytes(reader.remaining));
        DispatchResult result;
        try
        {
            if ((gatewayPaused || recovery.guid || recoveryReadyBy != MonoTime.init) && !gatewayNameQuery)
            {
                if (recovery.guid && recoveryReadyBy == MonoTime.init
                    && opcode == Opcode.MSG_MOVE_WORLDPORT_ACK && reader.empty)
                    finishGatewayRecovery();
                else if (opcode == Opcode.CMSG_PING)
                    dispatchPacket(opcode, WorldState.characterScreen, reader);
                else if (gatewayPaused && state_ == WorldState.elsewhere)
                    holdPacket(opcode, reader.readBytes(reader.remaining));
                return;
            }
            result = dispatchPacket(opcode, state_, reader);
            // A packet of the player in the world: its character's.
            if (result == DispatchResult.unhandled && playing !is null)
                result = playing.handlePacket(opcode, state_, reader);
        }
        catch (PacketException e) // the body is complete, so "incomplete" means malformed too
        {
            warning!"%s: malformed packet 0x%03X: %s"(remoteAddress, cast(uint) opcode, e.msg);
            disconnect();
            return;
        }

        final switch (result)
        {
        case DispatchResult.handled:
            break;
        case DispatchResult.wrongState:
        case DispatchResult.unhandled:
            if (state_ == WorldState.awaitingAuth)
            {
                // Nothing but CMSG_AUTH_SESSION is accepted before authentication.
                warning!"%s: opcode 0x%03X before authentication, disconnecting"(remoteAddress, cast(uint) opcode);
                disconnect();
            }
            else
                trace!"%s: ignoring opcode 0x%03X in state %s"(remoteAddress, cast(uint) opcode, state_);
            break;
        }
    }

    void send(T)(auto ref const T packet)
    {
        import dmangos.serialization : serialized;

        sendBody(T.opcode, serialized(packet));
    }

    /// The body of a message already serialized (`send`).
    void sendBody(Opcode opcode, const(ubyte)[] body_)
    {
        if (homeNode)
            return context.relayToHome(homeNode, account.id, cast(ushort) opcode, body_);
        frame(opcode, body_);
    }

    void finish()
    {
        finishing = true;
    }

    void disconnect()
    {
        // Played on another node (behind a gateway or not): the owner saves it and takes it out of the world, and
        // the account is released when it says so (`ownerLeft`), as when the client goes (`disconnected`).
        if (state_ == WorldState.elsewhere)
        {
            releaseWhenBack = true; // before the relay: an owner in the same process answers at once
            context.relayDisconnect(ownerNode, account.id);
        }
        if (playing !is null)
            playing.leave("disconnected", No.loggingOut);
        state_ = WorldState.closed;
    }

    /// Replies with an error and closes; every failed check of the handshake ends so.
    void refuse(AuthResponse response, string reason)
    {
        info!"%s: world login refused (%s): %s"(remoteAddress, response, reason);
        send(ServerAuthFailure(response));
        finish();
    }

    // -----------------------------------------------------------------------
    // Handlers
    // -----------------------------------------------------------------------

    @Handles(Opcode.CMSG_NAME_QUERY, WorldState.inWorld, WorldState.elsewhere)
    void handleNameQuery(const ClientNameQuery request)
    {
        import dmangos.world.objects : lowGuid;

        if (request.guid >> 48 != 0) // only player GUIDs use this query
            return;
        const origin = cast(uint)(request.guid >> 32);
        if (origin && origin != env.settings.realmId)
        {
            if (state_ == WorldState.elsewhere && !gatewayPaused)
            {
                import dmangos.bytes : ByteWriter;
                ByteWriter query;
                query.put(request.guid);
                return context.relayToOwner(ownerNode, account.id, cast(ushort) Opcode.CMSG_NAME_QUERY, query.data);
            }
            if (character !is null)
                if (auto copy = character.battlefield.current())
                {
                    ServerNameQueryResponse response;
                    if (copy.foreignName(character.state.guid, request.guid, response))
                        send(response);
                }
            return;
        }
        if (const other = players.onlinePlayer(request.guid))
        {
            const c = other.state;
            return send(ServerNameQueryResponse(request.guid, c.data.name, "", c.data.race, c.data.gender,
                c.data.classId));
        }
        if (const remote = players.remotePlayer(request.guid))
        {
            const c = remote.entry;
            return send(ServerNameQueryResponse(request.guid, c.name, "", c.race, c.gender, c.classId));
        }
        const found = env.worldDatabase.nameInfo(lowGuid(request.guid));
        if (!found.isNull)
            send(ServerNameQueryResponse(request.guid, found.get.name, "", found.get.race, found.get.gender,
                found.get.classId));
    }

    @Handles(Opcode.CMSG_AUTH_SESSION, WorldState.awaitingAuth)
    void handleAuthSession(const ClientAuthSession request)
    {
        build = request.build;
        if (!env.settings.allowedBuilds.canFind(request.build))
            return refuse(AuthResponse.AUTH_VERSION_MISMATCH, "unsupported client build");

        auto found = env.worldDatabase.findAccount(request.account);
        if (found.isNull)
            return refuse(AuthResponse.AUTH_UNKNOWN_ACCOUNT, "no account named '" ~ request.account ~ "'");
        const candidate = found.get;
        if (candidate.locked && candidate.lockedIp != remoteAddress)
            return refuse(AuthResponse.AUTH_FAILED, "account is locked to " ~ candidate.lockedIp);
        if (!candidate.hasSessionKey)
            return refuse(AuthResponse.AUTH_FAILED, "no valid session key; log in through the login server first");
        if (env.worldDatabase.isBanned(candidate.id, remoteAddress))
            return refuse(AuthResponse.AUTH_BANNED, "account or address is banned");

        const ubyte[4] zero = 0;
        const expected = sha1(request.account, zero, nativeToLittleEndian(request.clientSeed),
            nativeToLittleEndian(serverSeed), candidate.sessionKey);
        if (!constantTimeEqual(expected[], request.digest[]))
            return refuse(AuthResponse.AUTH_FAILED, "session proof does not match the stored session key");

        // A client of an operating system or platform not known is closed without a reply.
        if (candidate.os != "Win" && candidate.os != "OSX")
        {
            warning!"%s: unrecognized client OS '%s' for '%s'"(remoteAddress, candidate.os, candidate.username);
            return disconnect();
        }
        if (candidate.platform != "x86" && !(candidate.platform == "PPC" && candidate.os == "OSX"))
        {
            warning!"%s: unrecognized platform '%s' for '%s'"(remoteAddress, candidate.platform, candidate.username);
            return disconnect();
        }
        const addons = parseAddons(request.addonData); // a malformed list disconnects

        env.worldDatabase.recordLogon(candidate.id, remoteAddress);
        account = candidate;
        tutorialRowMissing = !env.worldDatabase.hasTutorialData(account.id);
        crypt.initialize(account.sessionKey);
        send(ServerAddonInfo(buildAddonInfo(addons)));
        send(ServerAuthSuccess());
        state_ = WorldState.characterScreen;
        context.sessions.addSession(account.id, this);
        registered = true;
        info!"%s: '%s' entered the character screen (build %s, %s addons)"(remoteAddress, account.username, build,
            addons.length);
    }

    /// The client finished or skipped a 3.3.5a cinematic.
    @Handles(Opcode.CMSG_COMPLETE_MOVIE, WorldState.inWorld)
    void handleMovieCompleted() {}

    @Handles(Opcode.CMSG_PING, WorldState.characterScreen, WorldState.inWorld, WorldState.savingLogout)
    void handlePing(const ClientPing ping)
    {
        import dmangos.world.gm.access : readGmAccess;

        const now = env.now();
        if (pinged)
        {
            if (now - lastPing < minimumPingInterval)
            {
                ++overspeedPings;
                const limit = env.settings.maxOverspeedPings;
                if (limit && overspeedPings > limit && !(playing is null
                    ? readGmAccess(env.worldDatabase, account.id).allows("staff.access") : playing.isStaff))
                {
                    warning!"%s: '%s' kicked for over-speed pings"(remoteAddress, account.username);
                    return disconnect();
                }
            }
            else
                overspeedPings = 0;
        }
        pinged = true;
        lastPing = now;
        latency = ping.latency;
        send(ServerPong(ping.sequence));
    }

    // -----------------------------------------------------------------------
    // The handler groups
    // -----------------------------------------------------------------------

    mixin CharacterScreenHandlers;
}

// ---------------------------------------------------------------------------
// Tests (the scripted client is in dmangos.world.tests.testclient)
// ---------------------------------------------------------------------------

version (unittest)
{
    import dmangos.world.tests.testclient;
}
