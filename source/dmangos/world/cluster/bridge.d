/**
 * The world server's side of replication (docs/CLUSTER.md): replicas of this node's
 * objects go out through the cluster's links, replication messages from other nodes go to the map
 * they are about, and every tick each map's interest changes go to every linked node.
 */
module dmangos.world.cluster.bridge;

import dmangos.cluster.protocol : AreaDamage, CreatureSwing, GameObjectSpell, GroupLootRoll, LootCoinShare, PartyHeal, PeriodicResult,
    GroupCatalog, PartyAreaAura, PartyQuest, PartySummon, QuestLootCheck, ScriptCreatureStep, ScriptGameObject, ScriptQuestCredit, TotemWeaponEnchant, LookingForGroupListed, DungeonFinderOrder;

import core.time : Duration, MonoTime, msecs, seconds;

import dmangos.cluster.node : ClusterNode, PlayerHandler, ReplicationHandler;
import dmangos.cluster.protocol : DeliverTo, InRange, InterestUpdate, PlayerMessage, PlayerMessageKind, Presence,
    PresenceEntry, SimulationOwner, ChannelCommand, GmRemote, KillShare, ScriptSignal, DungeonEntryRequest, DungeonEntryReply, FriendStatusChange, GuildBroadcast, GuildInvitation, GuildReload, MessageType, GroupCommand, RegionLoad, ToEveryone, GroupState, MemberStatsRequest, ReplicaCreate, ReplicaMove, ReplicaRemove, ReplicaValues, StockRelease, StockReply, StockRequest,
    WhisperMessage;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.social.group : Group, Groups;
import dmangos.world.session.whisper : deliverWhisper, WhisperFrom;
import dmangos.world.objects.movement : Position;
import dmangos.protocol.opcodes : Opcode;
import dmangos.log;
import dmangos.world.core.bridgeworld : ClusterBridgeServices, ClusterBridgeWorld;
import dmangos.world.core.context : PlayerRelay;
import dmangos.world.cluster.replication : Replicator;
import dmangos.world.character : Character;
import dmangos.world.session : WorldSession, WorldState;
import dmangos.cluster.services : ServiceHost;
import dmangos.world.character : PlayerDirectory;
import dmangos.world.cluster.hooks : ClusterHooks;
import dmangos.world.core.map : MapDirectory;
import dmangos.world.core.idsource : IdSource;
import dmangos.world.core.remoteplayers : RemotePlayers;
import dmangos.world.core.scriptcredits : ScriptCredits;
import dmangos.world.core.sessions : Sessions;
import dmangos.world.core.worldenvironment : WorldEnvironment;
import dmangos.world.creatures.dbscripts : DbScripts;
import dmangos.world.data.database : WorldAccount;
import dmangos.world.instances.dungeons : Dungeons;
import dmangos.world.social.grouprelay : GroupRelay;
import dmangos.world.social.groupservice : GroupService;
import dmangos.world.spells.remotespells : RemoteSpells;
import std.typecons : No, Yes;

/// See the module documentation. Also relays players simulated away from their client.
final class ClusterBridge : Replicator, ReplicationHandler, PlayerRelay, PlayerHandler
{
    import dmangos.world.cluster.gatewaysessions : GatewaySessions;
    mixin GatewaySessions;

    private ClusterNode node;
    private ClusterBridgeWorld world;
    private WorldEnvironment env;
    private MapDirectory maps;
    private PlayerDirectory players;
    private IdSource ids;
    private ClusterHooks cluster;
    private Groups groups;
    private GroupRelay groupRelay;
    private RemoteSpells remoteSpells;
    private ServiceHost services;
    private Dungeons dungeons;
    private GroupService groupService;
    private Sessions sessions;
    private RemotePlayers remotePlayers;
    private ScriptCredits scriptCredits;
    private DbScripts dbScripts;
    private WorldSession delegate(WorldAccount, ushort) newOwnerSession;
    private WorldSession[uint] remote;         // owner: sessions whose client is on another node, by account
    private MonoTime[WorldSession] releaseAt;  // home: sessions whose owner was lost, released after its lease
    private uint leaseMs;
    private PresenceEntry[ulong] presenceSent;  // what peers were last told of this node's players
    private struct PendingStock
    {
        ushort owner;
        MonoTime expires;
        void delegate(bool, uint) then;
        uint map;
        ulong creature;
        uint item, maxCount, wanted; // a purchase's reservation: what a late reply's stock gives back
    }

    private PendingStock[uint] stockWaiting;
    /// Purchases that timed out: a reply that comes after all gives its reserved stock back.
    private PendingStock[uint] stockAbandoned;

    /// A gateway's player who left here before its last saves were known written, so not yet reported.
    private struct Departure
    {
        SimulationOwner gateway;
        uint character;
        ulong token;
        uint account;
        bool toCharacterScreen;
        ulong term;
        bool fenced;
    }

    private Departure[uint] departures; // by account

    /// A direct client's departure and its logout-complete packet wait for the same saves.
    private struct DirectDeparture
    {
        ushort home;
        ulong mark;
        bool toCharacterScreen;
        ushort logoutOpcode; // the empty completion packet sent after the session leaves
        bool fenced;
    }

    private DirectDeparture[uint] directDepartures;
    private uint nextStockRequest = 1;
    private MonoTime nextPresence;

    /// `leaseMs`: the cluster's lease, which a lost owner certainly stopped within.
    private MonoTime delegate() clock; // the world's

    ///
    this(ClusterNode node, ClusterBridgeServices deps, uint leaseMs = 0)
    {
        this.node = node;
        this.leaseMs = leaseMs;
        world = deps.world;
        env = deps.env;
        maps = deps.maps;
        players = deps.players;
        ids = deps.ids;
        cluster = deps.cluster;
        groups = deps.groups;
        groupRelay = deps.groupRelay;
        remoteSpells = deps.remoteSpells;
        services = deps.services;
        dungeons = deps.dungeons;
        groupService = deps.groupService;
        sessions = deps.sessions;
        remotePlayers = deps.remotePlayers;
        scriptCredits = deps.scriptCredits;
        dbScripts = deps.dbScripts;
        newOwnerSession = deps.newOwnerSession;
        cluster.lookingForGroupListedElsewhere = &sendLookingForGroupListed;
        cluster.status = &statusLines;
        clock = () => env.now(); // (read each time: a test sets the world's clock later)
        groupService.dungeonOrderElsewhere = &sendDungeonFinderOrder;
        cluster.gatewayReachable = (ushort home) => linkedOwner(home).node != 0;
        cluster.nodeReachable = (ushort target) => node.canSend(target);
        cluster.announcePresence = &announcePresence;
    }

    /// Whether this node may write (its lease holds: `WorldContext.canWrite`).
    private @property bool writable()
    {
        return env.canWrite();
    }

    /// Sends what each map's players became near and left since the last tick, and once a second what changed of them.
    void tick()
    {
        const now = clock();
        gatewayTick(now);
        retryDepartures();
        retryDirectDepartures();
        sendWritesDone();
        releaseHeldArrivals();
        if (stockWaiting.length || stockAbandoned.length)
        {
            uint[] expired;
            foreach (request, ref pending; stockWaiting)
                if (now >= pending.expires)
                    expired ~= request;
            foreach (request; expired)
            {
                auto pending = stockWaiting[request];
                stockWaiting.remove(request);
                if (pending.wanted)
                {
                    pending.expires = now + 60.seconds; // long past any reply the owner still sends
                    stockAbandoned[request] = pending;
                }
                pending.then(false, 0);
            }
            expired = null;
            foreach (request, ref pending; stockAbandoned)
                if (now >= pending.expires)
                    expired ~= request;
            foreach (request; expired)
                stockAbandoned.remove(request);
        }
        if (now >= nextPresence)
        {
            nextPresence = now + 1000.msecs;
            sendPresence();
        }
        if (releaseAt.length)
        {
            WorldSession[] due;
            foreach (session, at; releaseAt)
                if (now >= at)
                    due ~= session;
            foreach (session; due)
            {
                releaseAt.remove(session);
                session.ownerLeft(toCharacterScreen: false);
            }
        }
        foreach (map; world.allMaps)
        {
            ulong[] added, removed;
            map.takeInterest(added, removed);
            if (added.length || removed.length)
                node.broadcast(InterestUpdate(map.id, added, removed));
        }
    }

    /// The departures of a fenced-out incarnation: the coordinator ended its simulations; gateways recover them.
    void forgetDepartures()
    {
        if (departures.length)
            info!"cluster: %s held departure(s) of the fenced-out incarnation dropped"(departures.length);
        departures = null;
        directDepartures = null;
    }

    /// The writer can drop saves when its lease lapses. End these clients if their links survive.
    void fenceDirectDepartures()
    {
        foreach (ref departure; directDepartures)
            departure.fenced = true;
    }

    /// A player message held with an arrival (`holdArrival`).
    private static struct HeldArrival
    {
        ushort peer;
        ulong incarnation; // the sender's: a message from an earlier start of it is not delivered
        PlayerMessageKind kind;
        ushort opcode;
        immutable(ubyte)[] data;
    }

    /// An account's arrival held, and what came for the account after it, in order.
    private static struct HeldAccount
    {
        SimulationOwner writer; // the node whose writes it waits for (`HandoffWrites`); none: it waits for none
        ulong mark;             // ... up to this number
        MonoTime writerGone;    // when `writer` was first seen gone from the view
        MonoTime since;         // when the arrival came
        size_t packets;         // the client packets among `messages` (`heldArrivalPackets`)
        HeldArrival[] messages;
    }

    /**
     * The nodes this node sent players to, each with the number of the newest write queued when the last of them went
     * (`HandoffWrites`), and how far it has been told (`writesDone`): each tick it is told how far the writes have
     * come (`Writer.writtenUpTo`), so a player waits for its own writes only, not for those of a player sent later.
     */
    private struct Promised
    {
        ulong mark; // the newest write any player sent there waits for
        ulong told; // the number it was last told
    }
    private Promised[ushort] writesPromised;

    /// The writes other nodes said they have written, by incarnation: everything up to the number (`writesDone`).
    private ulong[SimulationOwner] writesDone;

    /// The newest write each incarnation said its database refused, and the newest of those already logged here.
    private ulong[SimulationOwner] writesRefused, refusalsLogged;

    /// A player's state went to `target`: it is told when the writes its sender queued before it are written.
    private void promiseWrites(ushort target, const(ubyte)[] state)
    {
        const writes = Character.migrationWrites(state);
        if (!writes.mark || target == node.id)
            return;
        auto promised = &writesPromised.require(target, Promised.init);
        if (writes.mark > promised.mark)
            promised.mark = writes.mark;
    }

    /// Tells each node players went to how far this node's writes have come (and the newest one refused).
    private void sendWritesDone()
    {
        if (!writesPromised.length || !writable)
            return; // a lapsed lease drops writes: they are not "written", and the next nodes wait for its end
        import dmangos.plaindata : encode;

        const upTo = node.writtenUpTo is null ? ulong.max : node.writtenUpTo();
        const refused = node.lastRefusedWrite is null ? 0 : node.lastRefusedWrite();
        ushort[] done;
        foreach (target, ref promised; writesPromised)
        {
            const now = upTo < promised.mark ? upTo : promised.mark;
            if (now <= promised.told)
                continue;
            ubyte[] body;
            encode(body, now);
            encode(body, refused);
            if (!node.sendTo(target, PlayerMessage(PlayerMessageKind.writesDone, 0, 0, body)))
                continue;
            promised.told = now;
            if (now >= promised.mark)
                done ~= target;
        }
        foreach (target; done)
            writesPromised.remove(target);
    }

    /// `peer` has written everything it queued up to a number; and the newest write its database refused.
    private void receiveWritesDone(ushort peer, const(ubyte)[] data)
    {
        import dmangos.plaindata : decode;

        const writer = linkedOwner(peer, Yes.allowClosing);
        if (!writer.node || data.length != 2 * ulong.sizeof)
            return;
        ulong mark, refused;
        decode(data, mark);
        decode(data, refused);
        auto done = &writesDone.require(writer, 0);
        if (mark > *done)
            *done = mark;
        if (refused > writesRefused.get(writer, 0))
            writesRefused[writer] = refused;
        // Earlier incarnations of the node write nothing more.
        SimulationOwner[] earlier;
        foreach (owner, _; writesDone)
            if (owner.node == writer.node && owner.incarnation != writer.incarnation)
                earlier ~= owner;
        foreach (owner; earlier)
        {
            writesDone.remove(owner);
            writesRefused.remove(owner);
            refusalsLogged.remove(owner);
        }
        releaseHeldArrivals(); // now, not at the next tick: the players wait for nothing else
    }

    /**
     * A refused write of the node `held` waited for falls among the writes it waited for: the player arrives as the
     * database has it, without that write (kept in the sender's file of failed writes), as after a crash of that node
     * (docs/CLUSTER.md, "A move waits at the next node"). Told once for each refused write.
     */
    private void logRefusedBefore(uint account, const ref HeldAccount held)
    {
        const refused = writesRefused.get(held.writer, 0);
        if (!refused || refused > held.mark || refused <= refusalsLogged.get(held.writer, 0))
            return;
        refusalsLogged[held.writer] = refused;
        error!"cluster: account %s arrives from node %s after its database refused write %s (kept in that node's file of failed writes): if it was this character's, the character arrives without it"(
            account, held.writer.node, refused);
    }

    /**
     * Whether the writes an arrival waits for can no longer stop it: written, or never to be: the node that queued
     * them left the cluster (its view) or started anew, and its lease has run out since, so none of them is
     * written from then on (`Writer.leaseLapsed`); the arrival's own claim fences any still in flight
     * (`WorldDatabase.claimCharacter`).
     */
    private bool writesSettled(ref HeldAccount held, MonoTime now)
    {
        if (!held.mark || writesDone.get(held.writer, 0) >= held.mark)
            return true;
        if (node.simulationOwner(held.writer.node) == held.writer)
        {
            held.writerGone = MonoTime.init;
            return false;
        }
        if (held.writerGone == MonoTime.init)
        {
            held.writerGone = now;
            info!"cluster: node %s, whose writes an arrival waits for, is gone: the arrival waits for its lease to run out"(
                held.writer.node);
        }
        import dmangos.cluster.ownership : leaseMargin;

        return now - held.writerGone >= env.settings.cluster.leaseMs.msecs + leaseMargin;
    }

    private HeldAccount[uint] heldArrivals; // by account
    private size_t heldArrivalPackets; // the client packets held, all arrivals together
    private bool droppingHeldPackets;  // over `maxHeldArrivalPackets`: told once until it is under again

    /// The most client packets held with arrivals; beyond them they are dropped (and the drop logged).
    enum maxHeldArrivalPackets = 4096;

    /**
     * A player arriving here (from another node, or handed here by a gateway) waits while it cannot be loaded yet:
     *
     * $(UL
     * $(LI while the node it comes from has not said the writes it queued before it are written (`HandoffWrites`,
     *   `writesDone`): its saves among them, which this node loads it from;)
     * $(LI while this node's database takes none of its writes (`WorldContext.databaseStalled`): loading it
     *   would read past this node's own unwritten saves, and its own saves could not be written.)
     * )
     *
     * Whatever comes for its account after the arrival waits with it, in order, and all goes on once it can be
     * loaded. If this node is fenced out meanwhile (`forgetHeldArrivals`), the arrival is dropped and the player is
     * restored elsewhere, as with every player it simulated. True if the message was held.
     */
    private bool holdArrival(ushort peer, PlayerMessageKind kind, uint account, ushort opcode, const(ubyte)[] data)
    {
        auto held = account in heldArrivals;
        if (held is null)
        {
            HeldAccount waits;
            if (kind == PlayerMessageKind.migrate)
                waits = arrivalWrites(data);
            else if (kind == PlayerMessageKind.gatewayArrival && data.length >= ulong.sizeof)
                waits = arrivalWrites(data[ulong.sizeof .. $]); // after the gateway's route token
            else if (kind != PlayerMessageKind.gatewayRecover)
                return false;
            const stalled = world.databaseStalled;
            if (!stalled && writesSettled(waits, MonoTime.currTime))
                return false;
            if (stalled)
                info!"cluster: account %s's arrival from node %s waits: this node's database takes none of its writes"(
                    account, peer);
            waits.since = MonoTime.currTime;
            heldArrivals[account] = waits;
            held = account in heldArrivals;
        }
        const packet = kind == PlayerMessageKind.toOwner;
        if (packet && heldArrivalPackets >= maxHeldArrivalPackets)
        {
            if (!droppingHeldPackets)
                warning!"cluster: over %s client packets wait with arrivals: those that follow are dropped"(
                    maxHeldArrivalPackets);
            droppingHeldPackets = true;
            return true;
        }
        if (packet)
        {
            ++heldArrivalPackets;
            ++held.packets;
        }
        held.messages ~= HeldArrival(peer, linkedOwner(peer, Yes.allowClosing).incarnation, kind, opcode, data.idup);
        return true;
    }

    /// The writes a player's state waits for: its sender's, up to the number it ends with (`HandoffWrites`).
    private HeldAccount arrivalWrites(const(ubyte)[] state)
    {
        const writes = Character.migrationWrites(state);
        HeldAccount waits;
        if (writes.mark && writes.writer && writes.writer != node.id)
        {
            // The process that queued them, as the state says (audit 2026-12-01, cluster finding 6: the view's at
            // arrival may be a later start of it, which never says it wrote them). Gone from the view, it is lost:
            // its lease is waited out.
            waits.writer = SimulationOwner(writes.writer, writes.incarnation);
            waits.mark = writes.mark;
        }
        return waits;
    }

    /**
     * Whether a sender of the held messages is only away for now: unlinked, but in the view as the same process. Its
     * arrival waits for the link to come back rather than going (audit 2026-12-01, cluster finding 5); a sender gone
     * from the view, or replaced by another process, is not waited for: its messages are dropped as they come up.
     */
    private bool senderAway(const ref HeldAccount held)
    {
        foreach (ref m; held.messages)
            if (!linkedOwner(m.peer, Yes.allowClosing).incarnation && node.simulationOwner(m.peer).incarnation == m.incarnation)
                return true;
        return false;
    }

    /// The arrivals that can be loaded now, and what followed them, go on in order.
    private void releaseHeldArrivals()
    {
        if (!heldArrivals.length || world.databaseStalled)
            return;
        const now = MonoTime.currTime;
        uint[] ready;
        foreach (account, ref held; heldArrivals)
            if (writesSettled(held, now) && !senderAway(held))
                ready ~= account;
        foreach (account; ready)
        {
            const held = heldArrivals[account];
            heldArrivals.remove(account);
            heldArrivalPackets -= held.packets;
            if (heldArrivalPackets < maxHeldArrivalPackets)
                droppingHeldPackets = false;
            logRefusedBefore(account, held);
            // A move waits a tick or two for the writes before it: only a longer wait is told.
            if (now - held.since >= 500.msecs)
                info!"cluster: account %s's arrival goes on after %s ms: node %s's writes before it are written (or its lease ran out), and this node's database takes its writes"(
                    account, (now - held.since).total!"msecs", held.writer.node);
            foreach (m; held.messages)
                if (linkedOwner(m.peer, Yes.allowClosing).incarnation == m.incarnation)
                    deliverPlayer(m.peer, m.kind, account, m.opcode, m.data);
        }
    }

    /// The arrivals held of a fenced-out incarnation, or of an ended term: their players are restored elsewhere.
    void forgetHeldArrivals()
    {
        if (heldArrivals.length)
            info!"cluster: %s arrival(s) held while the database stalled dropped: their players are restored elsewhere"(
                heldArrivals.length);
        heldArrivals = null;
        heldArrivalPackets = 0;
        droppingHeldPackets = false;
    }

    /// Run before processing world ticks so an expired worker cannot keep a gateway's simulation alive.
    void fenceGatewaySimulations()
    {
        if (writable)
            return;
        WorldSession[] expired;
        foreach (session; remote)
            if (session.gatewayHome.node)
                expired ~= session;
        foreach (session; expired)
        {
            session.gatewayFenced = true;
            session.clientGone();
        }
    }

    // Replicator: this node's objects, to the nodes that want them.

    void create(ushort peer, uint map, ulong cell, ulong guid, const(ubyte)[] state, ulong ownership)
    {
        node.sendTo(peer, ReplicaCreate(map, cell, guid, cast(ubyte[]) state, ownership));
    }

    void values(ushort peer, uint map, ulong guid, const(ubyte)[] slots)
    {
        node.sendTo(peer, ReplicaValues(map, guid, cast(ubyte[]) slots));
    }

    void move(ushort peer, uint map, ulong guid, ushort opcode, const(ubyte)[] body_, const(ubyte)[] motion)
    {
        node.sendTo(peer, ReplicaMove(map, guid, opcode, cast(ubyte[]) body_, cast(ubyte[]) motion));
    }

    void remove(ushort peer, uint map, ulong guid)
    {
        node.sendTo(peer, ReplicaRemove(map, guid));
    }

    // ReplicationHandler: other nodes' messages, to the maps.

    void peerLinked(ushort peer)
    {
        node.sendTo(peer, Presence(true, presenceSent.values, null));
        if (node.isCoordinator)
        {
            uint[] ids;
            foreach (ref state; groups.states())
            {
                node.sendTo(peer, state);
                ids ~= state.id;
            }
            node.sendTo(peer, GroupCatalog(ids));
        }
        foreach (map; world.allMaps)
        {
            auto cells = map.interestCells;
            if (cells.length)
                node.sendTo(peer, InterestUpdate(map.id, cells, null));
        }
    }

    void peerLost(ushort peer)
    {
        services.peerLost(peer); // calls sent there wait for their service to be elsewhere
        world.presenceLost(peer);
        foreach (map; world.allMaps)
            map.peerGone(peer);
        // Stock asked of it: the buyer is answered now. A purchase is kept as abandoned: the link may come back to
        // the same process, whose reply then gives its reservation back (audit 2026-12-01, cluster finding 11); a
        // process that is gone took what it reserved with it, and the entry lapses.
        uint[] unanswered;
        foreach (request, ref pending; stockWaiting)
            if (pending.owner == peer)
                unanswered ~= request;
        foreach (request; unanswered)
        {
            auto pending = stockWaiting[request];
            stockWaiting.remove(request);
            if (pending.wanted)
            {
                pending.expires = clock() + 60.seconds;
                stockAbandoned[request] = pending;
            }
            pending.then(false, 0);
        }
        // Dungeon entries asked of it: no answer comes; refused, the player may ask again (audit 2026-12-01, cluster
        // finding 13).
        foreach (request; entryWaiting.keys)
            if (entryWaiting[request].host == peer)
            {
                auto callback = entryWaiting[request].then;
                entryWaiting.remove(request);
                callback(0x02);
            }
        // Players it held the clients of: they leave the world here, saved (it cannot say they did).
        WorldSession[] orphans;
        foreach (account, session; remote)
            if (session.home == peer && !session.gatewayHome.node)
                orphans ~= session;
        foreach (session; orphans)
            session.clientGone();
        foreach (account; directDepartures.keys)
            if (directDepartures[account].home == peer)
                directDepartures.remove(account);
        // Players it simulated: their clients are told to go; the accounts are free once its lease is surely over.
        foreach (session; sessions.allSessions)
            if (session.worldState == WorldState.elsewhere && session.owner == peer)
            {
                if (accountGatewayPaused(session))
                    continue;
                session.kick("the server simulating this character was lost");
                releaseAt[session] = clock() + (leaseMs + 500).msecs;
            }
    }

    private bool accountGatewayPaused(WorldSession session)
    {
        if (auto route = gatewayRoutes.get(session.account.id, null))
            if (route.client is session)
            {
                session.gatewayPaused = true;
                return true;
            }
        return false;
    }

    void inRange(ushort peer, uint map, float x, float y, float z, float range, ushort opcode, const(ubyte)[] body_)
    {
        if (auto m = maps.existingMap(map))
            m.deliverInRange(Position(x, y, z, 0), range, cast(Opcode) opcode, body_);
    }

    void presence(ushort peer, bool full, const(PresenceEntry)[] entries, const(ulong)[] gone)
    {
        remotePlayers.presence(peer, full ? Yes.full : No.full, entries, gone);
    }

    void deliverTo(ushort peer, ulong guid, ushort opcode, const(ubyte)[] body_)
    {
        if (auto who = players.onlinePlayer(guid))
            who.deliver(cast(Opcode) opcode, body_);
    }

    /// Replicator: a range packet for a peer's players.
    void inRange(ushort peer, uint map, Position center, float range, ushort opcode, const(ubyte)[] body_)
    {
        node.sendTo(peer, InRange(map, center.x, center.y, center.z, range, opcode, cast(ubyte[]) body_));
    }

    /// For the context: checks or reserves limited stock on the node simulating a vendor.
    void reserveStock(ushort owner, uint map, ulong creature, uint item, uint maxCount, uint incrTime, uint buyCount,
        uint wanted, void delegate(bool, uint) then)
    {
        const request = nextStockRequest++;
        if (!node.sendTo(owner, StockRequest(request, map, creature, item, maxCount, incrTime, buyCount, wanted)))
            return then(false, 0);
        // A purchase times out too: the buyer is answered, and a reservation the reply makes after that is given
        // back (`stockReply`), not kept from everyone until the vendor restocks.
        const expiry = clock() + env.settings.cluster.failureTimeoutMs.msecs;
        stockWaiting[request] = PendingStock(owner, expiry, then, map, creature, item, maxCount, wanted);
    }

    /// For the context: gives reserved stock back.
    void releaseStock(ushort owner, uint map, ulong creature, uint item, uint maxCount, uint count)
    {
        node.sendTo(owner, StockRelease(map, creature, item, maxCount, count));
    }

    /// Another node's player views or buys the stock of a creature simulated here.
    void stockRequest(ushort peer, const ref StockRequest m)
    {
        auto vendor = vendorHere(m.map, m.creature);
        bool reserved;
        uint left;
        if (vendor !is null)
        {
            const now = env.unixTime;
            const available = vendor.vendorItemCount(m.item, m.maxCount, m.incrTime, m.buyCount, now);
            if (available >= m.wanted)
            {
                left = m.wanted ? vendor.takeVendorItems(m.item, m.maxCount, m.incrTime, m.buyCount, m.wanted, now)
                    : available;
                reserved = true;
            }
        }
        node.sendTo(peer, StockReply(m.request, reserved, left));
    }

    void stockReply(ushort peer, const ref StockReply m)
    {
        if (auto pending = m.request in stockWaiting)
        {
            if (pending.owner == peer)
            {
                auto callback = pending.then;
                stockWaiting.remove(m.request);
                callback(m.reserved, m.left);
            }
        }
        else if (auto late = m.request in stockAbandoned)
            if (late.owner == peer)
            {
                // The buyer was told it failed: what the owner reserved for it goes back on sale.
                if (m.reserved)
                    releaseStock(peer, late.map, late.creature, late.item, late.maxCount, late.wanted);
                stockAbandoned.remove(m.request);
            }
    }

    void stockRelease(ushort peer, const ref StockRelease m)
    {
        if (auto vendor = vendorHere(m.map, m.creature))
            vendor.giveBackVendorItems(m.item, m.maxCount, m.count);
    }

    /// A creature this node simulates (not a replica), or null.
    private Creature vendorHere(uint map, ulong guid)
    {
        if (auto m = maps.existingMap(map))
            return cast(Creature) m.findObject(guid);
        return null;
    }

    /// For the context: a packet for a player another node simulates.
    void deliverRemote(ushort target, ulong guid, ushort opcode, const(ubyte)[] body_)
    {
        node.sendTo(target, DeliverTo(guid, opcode, cast(ubyte[]) body_));
    }

    /// For the context (not on the coordinator): a group command, for the coordinator's groups.
    void forwardGroup(const ref GroupCommand command)
    {
        node.sendToCoordinator(command);
    }

    /// On the coordinator: another node's player's group command.
    void groupCommand(ushort peer, const ref GroupCommand m)
    {
        groupService.run(m, peer);
    }

    /// Not on the coordinator: a group changed there; the mirror here follows.
    void groupState(ushort peer, const ref GroupState m)
    {
        groups.mirror(m);
    }

    void groupCatalog(ushort peer, const ref GroupCatalog m)
    {
        groups.reconcileMirrors(m.ids);
    }

    /// For the context: asks a member's node for its full stats.
    void requestMemberStats(ushort target, ulong requester, ulong member)
    {
        node.sendTo(target, MemberStatsRequest(requester, member));
    }

    /// A member's full stats, for a player on `peer`.
    void memberStatsRequest(ushort peer, const ref MemberStatsRequest m)
    {
        import dmangos.protocol.group : partyMemberStatsFull;
        import dmangos.world.core.online : PartyPet;
        import dmangos.world.social.group : memberStatus;

        auto member = players.onlinePlayer(m.member);
        const stats = partyMemberStatsFull(m.member, member is null ? null : member.state, memberStatus(member),
            member is null ? PartyPet.init : member.partyPet);
        node.sendTo(peer, DeliverTo(m.requester, cast(ushort) stats.opcode, stats.body_.dup));
    }

    /// How much a cell's contents weigh in the loop: an object in the tick, a resting one, a player.
    enum uint weightTicking = 10, weightResting = 1, weightPlayer = 100;

    /**
     * Phase 6: this node's loop time over `elapsed` (`busy` of it), divided among the regions it owns
     * by what each holds (`Map.weighCells`), as µs a second.
     */
    RegionLoad[] regionLoads(Duration busy, Duration elapsed)
    {
        const owned = node.regions.ownedRegions;
        if (owned.length == 0 || elapsed <= Duration.zero)
            return null;
        ulong[uint] weight;
        ulong total;
        foreach (m; world.allMaps)
            m.weighCells(weightTicking, weightResting, weightPlayer, (ulong cell, ulong w) {
                const x = cast(int)(cell >> 32), y = cast(int) cast(uint) cell;
                foreach (ref r; owned)
                    if (r.map == m.id && r.rect.contains(x, y))
                    {
                        weight[r.id] = weight.get(r.id, 0) + w;
                        total += w;
                        break;
                    }
            });
        const perSecond = busy.total!"usecs" * 1_000_000 / elapsed.total!"usecs";
        RegionLoad[] loads;
        foreach (ref r; owned)
            loads ~= RegionLoad(r.id, total ? cast(uint)(perSecond * weight.get(r.id, 0) / total) : 0);
        return loads;
    }

    /// Players simulated here for clients on other nodes.
    @property size_t visitors() const
    {
        return remote.length;
    }

    /// For the context: a packet for every other node's players.
    void toEveryoneElsewhere(ushort opcode, bool staffOnly, const(ubyte)[] body_)
    {
        node.broadcast(ToEveryone(opcode, staffOnly, body_.dup));
    }

    /// Another node's world text, for the players here.
    void toEveryone(ushort peer, const ref ToEveryone m)
    {
        world.deliverToOwn(cast(Opcode) m.opcode, m.body_, m.staffOnly);
    }

    /// For the context: a group member's share of a kill here, for the node that simulates it.
    void sendKillShare(ushort target, const ref KillShare share)
    {
        node.sendTo(target, share);
    }

    /// A share of another node's kill, for a player here.
    void killShare(ushort peer, const ref KillShare m)
    {
        world.killShareArrived(m);
    }

    /// For the context: a database script's quest credit, for the node that simulates its player.
    void sendScriptQuestCredit(ushort target, const ref ScriptQuestCredit credit)
    {
        node.sendTo(target, credit);
    }

    /// For the context: whether a player another node simulates is listed in the Looking For Group tool.
    void sendLookingForGroupListed(ushort target, const ref LookingForGroupListed listed)
    {
        node.sendTo(target, listed);
    }

    /// The coordinator's Looking For Group tool listed a player here, or no longer does.
    void lookingForGroupListed(ushort peer, const ref LookingForGroupListed m)
    {
        if (cluster.lookingForGroupListedHere !is null)
            cluster.lookingForGroupListedHere(m.player, m.listed);
    }

    /// For the context: a Dungeon Finder order for a player another node simulates.
    void sendDungeonFinderOrder(ushort target, const ref DungeonFinderOrder entry)
    {
        node.sendTo(target, entry);
    }

    /// The coordinator's Dungeon Finder has work for a player here.
    void dungeonFinderOrder(ushort peer, const ref DungeonFinderOrder m)
    {
        if (peer == node.coordinatorNode)
            groupService.dungeonOrderHere(m);
    }

    /// Another node's database script credits a player here.
    void scriptQuestCredit(ushort peer, const ref ScriptQuestCredit m)
    {
        scriptCredits.arrived(m);
    }

    bool sendGroupLootRoll(ushort peer, const ref GroupLootRoll message)
    {
        return node.trySend(peer, message);
    }

    void groupLootRoll(ushort peer, const ref GroupLootRoll message)
    {
        groupRelay.groupLootRollArrived(peer, message);
    }

    bool canSendLootCoins(ushort peer)
    {
        return node.canSend(peer);
    }

    bool sendLootCoinShare(ushort peer, const ref LootCoinShare message)
    {
        return node.trySend(peer, message);
    }

    void lootCoinShare(ushort peer, const ref LootCoinShare message)
    {
        groupRelay.lootCoinShareArrived(peer, message);
    }

    bool sendPartyQuest(ushort peer, const ref PartyQuest message)
    {
        return node.trySend(peer, message);
    }

    void partyQuest(ushort peer, const ref PartyQuest message)
    {
        if (writable)
            groupRelay.receivePartyQuest(message);
    }

    bool sendQuestLootCheck(ushort peer, const ref QuestLootCheck message)
    {
        return node.trySend(peer, message);
    }

    void questLootCheck(ushort peer, const ref QuestLootCheck message)
    {
        groupRelay.questLootCheckArrived(peer, message);
    }

    bool sendPartyHeal(ushort peer, const ref PartyHeal message)
    {
        return node.trySend(peer, message);
    }

    void partyHeal(ushort peer, const ref PartyHeal message)
    {
        remoteSpells.partyHealArrived(peer, message);
    }

    bool sendAreaDamage(ushort peer, const ref AreaDamage message)
    {
        return node.trySend(peer, message);
    }

    void areaDamage(ushort peer, const ref AreaDamage message)
    {
        remoteSpells.areaDamageArrived(peer, message);
    }

    bool sendGameObjectSpell(ushort peer, const ref GameObjectSpell message)
    {
        return node.trySend(peer, message);
    }

    void gameObjectSpell(ushort peer, const ref GameObjectSpell message)
    {
        remoteSpells.gameObjectSpellArrived(peer, message);
    }

    bool sendScriptGameObject(ushort peer, const ref ScriptGameObject message)
    {
        return node.trySend(peer, message);
    }

    void scriptGameObject(ushort peer, const ref ScriptGameObject message)
    {
        dbScripts.scriptGameObjectArrived(peer, message);
    }

    bool sendPartySummon(ushort peer, const ref PartySummon message)
    {
        return node.trySend(peer, message);
    }

    void partySummon(ushort peer, const ref PartySummon message)
    {
        groupRelay.routePartySummon(message, peer);
    }

    bool sendScriptCreatureStep(ushort peer, const ref ScriptCreatureStep message)
    {
        return node.trySend(peer, message);
    }

    void scriptCreatureStep(ushort peer, const ref ScriptCreatureStep message)
    {
        dbScripts.scriptCreatureStepArrived(peer, message);
    }

    bool sendTotemWeaponEnchant(ushort peer, const ref TotemWeaponEnchant message)
    {
        return node.trySend(peer, message);
    }

    void totemWeaponEnchant(ushort peer, const ref TotemWeaponEnchant message)
    {
        remoteSpells.totemWeaponEnchantArrived(peer, message);
    }

    import dmangos.cluster.protocol : MindVisionTarget;

    bool sendMindVisionTarget(ushort peer, const ref MindVisionTarget message)
    {
        return node.trySend(peer, message); // refused at once, not after waiting for an answer on a closing link
    }

    void mindVisionTarget(ushort peer, const ref MindVisionTarget message)
    {
        remoteSpells.mindVisionTargetArrived(peer, message);
    }

    bool sendPartyAreaAura(ushort peer, const ref PartyAreaAura message)
    {
        return node.trySend(peer, message);
    }

    void partyAreaAura(ushort peer, const ref PartyAreaAura message)
    {
        remoteSpells.partyAreaAuraArrived(peer, message);
    }

    bool sendCreatureSwing(ushort peer, const ref CreatureSwing message)
    {
        return node.trySend(peer, message);
    }

    void creatureSwing(ushort peer, const ref CreatureSwing message)
    {
        remoteSpells.creatureSwingArrived(peer, message);
    }

    void sendPeriodicResult(ushort peer, const ref PeriodicResult message)
    {
        node.sendTo(peer, message);
    }

    void periodicResult(ushort peer, const ref PeriodicResult message)
    {
        remoteSpells.periodicResultArrived(peer, message);
    }

    /// For the context: guild news for every other node.
    void sendGuildReload(uint guild, bool arenaTeam)
    {
        foreach (peer; remotePlayers.otherNodes())
            node.sendTo(peer, GuildReload(guild, arenaTeam));
    }

    /// ditto
    void sendGuildBroadcast(uint guild, uint right, ushort opcode, const(ubyte)[] body_)
    {
        foreach (peer; remotePlayers.otherNodes())
            node.sendTo(peer, GuildBroadcast(guild, right, opcode, body_.dup));
    }

    /// For the context: an invitation for a player node `target` simulates.
    void sendGuildInvitation(ushort target, ulong player, uint guild, ulong inviter, string inviterName, string guildName,
        bool arenaTeam)
    {
        node.sendTo(target, GuildInvitation(player, guild, inviter, inviterName, guildName, arenaTeam));
    }

    /// See `ReplicationHandler.guildNews`.
    void guildNews(ushort peer, MessageType type, const(ubyte)[] payload)
    {
        import dmangos.cluster.protocol : decode;

        switch (type)
        {
        case MessageType.guildReload:
        {
            const m = decode!GuildReload(payload);
            world.guildReloaded(m.guild, m.arenaTeam);
            break;
        }
        case MessageType.guildBroadcast:
        {
            const m = decode!GuildBroadcast(payload);
            world.guildToMembersHere(m.guild, cast(Opcode) m.opcode, m.body_, m.right);
            break;
        }
        case MessageType.guildInvitation:
        {
            const m = decode!GuildInvitation(payload);
            world.guildInvitationArrived(m.target, m.guild, m.inviter, m.inviterName, m.guildName, m.arenaTeam);
            break;
        }
        default:
            break;
        }
    }

    /// For the context: a player here logged in or out; every other node hears of it, for its friends.
    void announceFriend(ulong guid, bool online, ubyte status, uint area, uint level, uint classId)
    {
        foreach (peer; remotePlayers.otherNodes())
            node.sendTo(peer, FriendStatusChange(guid, online, status, area, level, classId));
    }

    /// See `ReplicationHandler.friendStatus`.
    void friendStatus(ushort peer, const ref FriendStatusChange m)
    {
        import dmangos.world.social : FriendInfo, FriendStatus;

        const info = FriendInfo(cast(FriendStatus) m.status, m.area, m.level, m.classId);
        foreach (session; players.onlinePlayers)
            if (session.state !is null)
                session.contacts.friendNews(m.guid, m.online, info);
    }

    private uint nextEntryRequest = 1;
    private struct EntryWaiting
    {
        ushort host;
        void delegate(ubyte) then;
    }

    private EntryWaiting[uint] entryWaiting; // dungeon entries asked, by request: their host, and what is done then

    /// For the context: asks the node hosting dungeon `map` whether `player` may go in.
    void askDungeonEntry(ushort host, ulong player, uint map, uint instance, bool gameMaster,
        void delegate(ubyte abort) then)
    {
        const request = nextEntryRequest++;
        if (!node.sendTo(host, DungeonEntryRequest(request, player, map, instance, gameMaster)))
            return then(0x02);
        entryWaiting[request] = EntryWaiting(host, then);
    }

    /// See `ReplicationHandler.dungeonEntryRequest`.
    void dungeonEntryRequest(ushort peer, const ref DungeonEntryRequest m)
    {
        node.sendTo(peer, DungeonEntryReply(m.request, dungeons.dungeonEntryProblem(m.player, m.map, m.instance,
            m.gameMaster)));
    }

    /// See `ReplicationHandler.dungeonEntryReply`.
    void dungeonEntryReply(ushort peer, const ref DungeonEntryReply m)
    {
        if (auto waiting = m.request in entryWaiting)
            if (waiting.host == peer)
            {
                auto callback = waiting.then;
                entryWaiting.remove(m.request);
                callback(m.abort);
            }
    }

    /// For the context: a script's signal for a creature another node simulates.
    void sendScriptSignal(ushort target, const ref ScriptSignal signal)
    {
        node.sendTo(target, signal);
    }

    /// See `ReplicationHandler.scriptSignal`.
    void scriptSignal(ushort peer, const ref ScriptSignal m)
    {
        world.scriptSignalArrived(m);
    }

    /// For the context: a GM command for a player another node simulates.
    void sendGmRemote(ushort target, const ref GmRemote command)
    {
        node.sendTo(target, command);
    }

    /// A GM command of another node's GM, for a player here (or, `appearAt`, for that GM, here).
    void gmRemote(ushort peer, const ref GmRemote m)
    {
        import dmangos.world.gm.targets : GmSink;
        import dmangos.protocol.opcodes : ChatType, Language;
        import dmangos.protocol.chat : chatPacket;

        auto sink = GmSink((string text) {
            const reply = chatPacket(ChatType.CHAT_MSG_SYSTEM, Language.LANG_UNIVERSAL, 0, text);
            node.sendTo(peer, DeliverTo(m.gm, cast(ushort) reply.opcode, reply.body_.dup));
        });
        import dmangos.world.gm.targets : aboutInstances, everywhere, GmRemoteOp;

        if (aboutInstances(m.op))
        {
            import dmangos.world.gm.instance : describeInstance, resetAllHere, resetInstanceHere, shutdownInstanceHere;

            final switch (m.op)
            {
            case GmRemoteOp.instanceInfo:
                return describeInstance(env, dungeons, m.instance, sink);
            case GmRemoteOp.instanceShutdown:
                return shutdownInstanceHere(dungeons, players, m.instance, sink);
            case GmRemoteOp.instanceReset:
            {
                string name = "?";
                if (auto here = players.onlinePlayer(m.target))
                    name = here.state.name;
                else if (auto remote = players.remotePlayer(m.target))
                    name = remote.entry.name;
                return resetInstanceHere(dungeons, m.instance, m.target, name, m.gmCanKickGms, sink);
            }
            case GmRemoteOp.instanceResetAll:
                return resetAllHere(dungeons, m.target);
            case GmRemoteOp.kick, GmRemoteOp.summon, GmRemoteOp.appear, GmRemoteOp.appearAt, GmRemoteOp.disconnect,
                GmRemoteOp.banKick, GmRemoteOp.rename, GmRemoteOp.playerInfo, GmRemoteOp.kill, GmRemoteOp.revive,
                GmRemoteOp.saveAll, GmRemoteOp.massSummon:
                return;
            }
        }

        if (everywhere(m.op))
        {
            // For every player here.
            foreach (here; players.onlinePlayers)
                if (here.state !is null)
                    here.asGmTarget.gmTargeted(m, sink, (GmRemote back) {});
            return;
        }
        auto session = players.onlinePlayer(m.target);
        if (session is null || session.state is null)
            return sink.red("Player is not online at the moment.");
        session.asGmTarget.gmTargeted(m, sink, (GmRemote back) { node.sendTo(peer, back); });
    }

    /// On the coordinator: groups for the other nodes' mirrors.
    void groupChanged(const Group group)
    {
        node.broadcast(Groups.stateOf(group));
    }

    /// ditto
    void groupRemoved(uint id)
    {
        GroupState gone;
        gone.id = id;
        gone.removed = true;
        node.broadcast(gone);
    }

    /// For the context: a whisper for a player another node simulates.
    void whisperRemote(ushort target, ulong guid, WhisperFrom from, string text)
    {
        node.sendTo(target, WhisperMessage(guid, from.guid, from.race, from.staff, from.chatTag, text));
    }

    /// A whisper from another node for a player this one simulates: checked and delivered here, answered there.
    void whisper(ushort peer, const ref WhisperMessage m)
    {
        auto target = players.onlinePlayer(m.to);
        if (target is null)
            return; // it left meanwhile
        auto session = cast(Character) target;
        deliverWhisper(target, WhisperFrom(m.from, m.fromRace, m.fromStaff, m.fromChatTag), m.text,
            env.settings.allowTwoSideInteractionChat,
            (ulong sender) => session !is null && session.chat.allowsWhispersFrom(sender),
            (ubyte race) => cast(uint) env.clientData.teamForRace(race),
            (Opcode op, const(ubyte)[] b) { node.sendTo(peer, DeliverTo(m.from, cast(ushort) op, cast(ubyte[]) b)); });
    }

    private static PresenceEntry presenceOf(Character who)
    {
        import dmangos.world.core.context : PresenceFlags;
        import dmangos.world.character.player : PlayerFlags;

        const p = who.state;
        uint flags;
        if (p.gmTagOn)
            flags |= PresenceFlags.gmTag;
        if (p.hasFlag(PlayerFlags.afk))
            flags |= PresenceFlags.afk;
        if (p.hasFlag(PlayerFlags.dnd))
            flags |= PresenceFlags.dnd;
        if (who.isStaff)
            flags |= PresenceFlags.staff;
        return PresenceEntry(p.guid, p.data.name, p.data.account, p.data.race, p.data.classId,
            cast(ubyte) p.data.level, p.data.gender, p.data.zone, flags, cast(ubyte) who.security, p.autoReply,
            who.isStaff ? who.staffRoles : null, p.ownership);
    }

    /// Publish a player's arrival or departure before other actions can use their presence.
    private void announcePresence(Character who, bool arrived)
    {
        const guid = who.state.guid;
        if (arrived)
        {
            const entry = presenceOf(who);
            presenceSent[guid] = entry;
            node.broadcast(Presence(false, [entry], null));
        }
        else if (presenceSent.remove(guid))
            node.broadcast(Presence(false, null, [guid]));
    }

    /// What changed of this node's players since the last time, to every peer.
    private void sendPresence()
    {
        PresenceEntry[] changed;
        bool[ulong] here;
        foreach (who; players.onlinePlayers)
        {
            const entry = presenceOf(who);
            here[entry.guid] = true;
            if (auto sent = entry.guid in presenceSent)
                if (*sent == entry)
                    continue;
            presenceSent[entry.guid] = entry;
            changed ~= entry;
        }
        ulong[] gone;
        foreach (guid, _; presenceSent)
            if (guid !in here)
                gone ~= guid;
        foreach (guid; gone)
            presenceSent.remove(guid);
        if (changed.length || gone.length)
            node.broadcast(Presence(false, changed, gone));
    }

    // PlayerRelay: this node's half of players simulated away from their clients.

    void toHome(ushort home, uint account, ushort opcode, const(ubyte)[] body_)
    {
        if (opcode == Opcode.SMSG_LOGOUT_COMPLETE)
            if (auto departure = account in directDepartures)
                if (departure.home == home && departure.toCharacterScreen)
                {
                    departure.logoutOpcode = opcode;
                    if (reportDirectDeparture(account, *departure))
                        directDepartures.remove(account);
                    return;
                }
        const message = PlayerMessage(PlayerMessageKind.toHome, account, opcode, cast(ubyte[]) body_);
        if (auto session = remote.get(account, null))
            if (session.gatewayHome.node)
            {
                if (writable)
                    node.sendToGateway(session.gatewayHome, message);
                return;
            }
        node.sendTo(home, message);
    }

    void toOwner(ushort owner, uint account, ushort opcode, const(ubyte)[] body_)
    {
        node.sendTo(owner, PlayerMessage(PlayerMessageKind.toOwner, account, opcode, cast(ubyte[]) body_));
    }

    void disconnect(ushort owner, uint account)
    {
        if (auto route = gatewayRoutes.get(account, null))
        {
            route.closing = true;
            if (!route.pending.token)
                sendGatewayDisconnect(route, account);
            return;
        }
        node.sendTo(owner, PlayerMessage(PlayerMessageKind.disconnect, account, 0, null));
    }

    void migrate(ushort target, uint account, const(ubyte)[] state)
    {
        if (env.settings.cluster.gateway)
        {
            promiseWrites(target, state);
            return startGatewayMove(account, target, state, node.id);
        }
        if (auto session = remote.get(account, null))
            if (session.gatewayHome.node)
            {
                promiseWrites(target, state);
                node.sendTo(session.home, PlayerMessage(PlayerMessageKind.gatewayMove, account, target,
                    cast(ubyte[]) state));
                // The client's packets the gateway relays before it hears go back to it, to follow the player.
                returnToGateway[account] = MovedOnGateway(session.gatewayHome, MonoTime.currTime);
                return;
            }
        promiseWrites(target, state);
        node.sendTo(target, PlayerMessage(PlayerMessageKind.migrate, account, 0, cast(ubyte[]) state));
        if (account in remote)
            movedOn[account] = MovedOn(target, MonoTime.currTime); // the client's packets still on their way
    }

    void moved(ushort home, uint account, ushort next)
    {
        if (auto session = remote.get(account, null))
            if (session.gatewayHome.node)
                return; // the saved handoff goes through the gateway
        node.sendTo(home, PlayerMessage(PlayerMessageKind.moved, account, next, null));
    }

    /// Where a player simulated here moved on to, for the client's packets sent before its home knew.
    private static struct MovedOn
    {
        ushort node;
        MonoTime at;
    }
    private MovedOn[uint] movedOn;

    /// `.cluster status`'s lines (`dmangos.world.cluster.status`).
    private string[] statusLines()
    {
        import dmangos.world.cluster.status : clusterStatus;

        return clusterStatus(node, env.settings.cluster, this, sessions.sessionCount);
    }

    /// Handoffs under way here, for `.cluster status`: players simulated here whose client is elsewhere, players
    /// leaving for another node, players just moved on (their packets still coming), players going back to a gateway.
    size_t[4] handoffs() const pure nothrow @nogc @safe
    {
        return [remote.length, departures.length, movedOn.length, returnToGateway.length];
    }

    /// The gateway of a player simulated here until moments ago, which routes it to its next owner.
    private static struct MovedOnGateway
    {
        SimulationOwner gateway;
        MonoTime at;
        uint returned; // client packets sent back to it since
    }
    private MovedOnGateway[uint] returnToGateway;

    /// The gateway a packet for a player that left here for another worker goes back to; none if long ago.
    private SimulationOwner returnsTo(uint account)
    {
        import core.time : seconds;

        if (auto m = account in returnToGateway)
        {
            if (MonoTime.currTime - m.at < 5.seconds)
                return m.gateway;
            returnToGateway.remove(account);
        }
        return SimulationOwner.init;
    }

    /// The node a player simulated here until moments ago moved on to; 0 if none (or long ago).
    private ushort movedOnTo(uint account)
    {
        import core.time : seconds;

        if (auto m = account in movedOn)
        {
            if (MonoTime.currTime - m.at < 5.seconds)
                return m.node;
            movedOn.remove(account);
        }
        return 0;
    }

    void left(ushort home, uint account, bool toCharacterScreen)
    {
        if (auto session = remote.get(account, null))
            if (session.gatewayHome.node)
            {
                // The coordinator and gateway may only hear once the saves are written: the next owner
                // loads them. Until then (a database stall, a lapsed lease) the departure waits for the tick.
                const departure = Departure(session.gatewayHome, session.gatewayCharacter, session.gatewayToken,
                    account, toCharacterScreen, node.messageTerm(), session.gatewayFenced);
                if (!writable || !env.settleWrites() || !reportDeparture(departure))
                {
                    departures[account] = departure;
                    info!"cluster: account %s left before its saves were written; its departure waits for them"(account);
                }
                return;
            }
        DirectDeparture departure;
        departure.home = home;
        departure.mark = node.writeMark is null ? 0 : node.writeMark();
        departure.toCharacterScreen = toCharacterScreen;
        departure.fenced = !writable;
        if (!reportDirectDeparture(account, departure))
            directDepartures[account] = departure;
    }

    private bool reportDirectDeparture(uint account, const ref DirectDeparture departure)
    {
        if (!writable || (departure.toCharacterScreen && !departure.logoutOpcode))
            return false;
        if (node.writtenThrough !is null && !node.writtenThrough(departure.mark))
            return false;
        const screen = departure.toCharacterScreen && !departure.fenced;
        if (!node.trySend(departure.home, PlayerMessage(PlayerMessageKind.left, account, screen ? 1 : 0, null)))
            return false;
        if (screen)
            node.sendTo(departure.home, PlayerMessage(PlayerMessageKind.toHome, account, departure.logoutOpcode,
                null));
        return true;
    }

    private void retryDirectDepartures()
    {
        foreach (account; directDepartures.keys)
            if (reportDirectDeparture(account, directDepartures[account]))
                directDepartures.remove(account);
    }

    /// Reports a gateway player's stopped simulation to the coordinator, then the gateway; false if it cannot yet.
    private bool reportDeparture(const ref Departure departure)
    {
        if (!node.simulationStopped(departure.account, departure.character, departure.token))
            return false;
        import dmangos.bytes : ByteWriter;

        ByteWriter body;
        body.put(departure.token);
        const message = PlayerMessage(departure.fenced ? PlayerMessageKind.gatewayStopped : PlayerMessageKind.left,
            departure.account, departure.toCharacterScreen ? 1 : 0, body.data.dup);
        node.sendToGateway(departure.gateway, message);
        return true;
    }

    /**
     * Reports the departures `left` could not, once nothing written for them waits or could still be written.
     * A new term ends them instead: the worker's previous simulation is fenced, and the gateway
     * recovers its routes from the checkpoints.
     */
    private void retryDepartures()
    {
        if (!departures.length)
            return;
        const term = node.messageTerm();
        const settled = writable && world.localWritesSettled;
        uint[] done;
        foreach (account, ref departure; departures)
            if (departure.term != term)
                done ~= account;
            else if (settled && reportDeparture(departure))
            {
                info!"cluster: account %s's departure reported now that its saves are written"(account);
                done ~= account;
            }
        foreach (account; done)
            departures.remove(account);
    }

    void remoteDone(uint account)
    {
        remote.remove(account);
    }

    // PlayerHandler: the other halves' messages.

    void player(ushort peer, PlayerMessageKind kind, uint account, ushort opcode, const(ubyte)[] data)
    {
        if (kind == PlayerMessageKind.writesDone)
            return receiveWritesDone(peer, data);
        if (!holdArrival(peer, kind, account, opcode, data))
            deliverPlayer(peer, kind, account, opcode, data);
    }

    /// A player message that need not wait (`holdArrival`), or one that waited.
    private void deliverPlayer(ushort peer, PlayerMessageKind kind, uint account, ushort opcode, const(ubyte)[] data)
    {
        final switch (kind)
        {
        case PlayerMessageKind.migrate:
            // Back home, or arriving at a node that will simulate it for its home.
            if (auto home = sessions.sessionOf(account))
                if (home.worldState == WorldState.elsewhere)
                {
                    if (!home.arrive(data))
                        home.kick("the character could not be loaded after moving between servers");
                    return;
                }
            // Its client's node: the sender's, or (from one third node to another) the one the state names.
            const homeNode = Character.migrationHome(data);
            const clientAt = homeNode ? homeNode : peer;
            movedOn.remove(account);
            auto session = newOwnerSession(Character.migrationAccount(data), clientAt);
            remote[account] = session;
            if (!session.arrive(data))
            {
                warning!"cluster: a player of account %s from node %s could not be loaded"(account, peer);
                remote.remove(account);
                left(clientAt, account, false);
            }
            return;
        case PlayerMessageKind.toOwner:
            if (auto session = account in remote)
            {
                if (!session.gatewayHome.node || session.gatewayHome == linkedOwner(peer, Yes.allowClosing))
                    session.fromHome(opcode, data);
            }
            else if (const next = movedOnTo(account))
                toOwner(next, account, opcode, data); // sent before its home heard it moved on
            else if (linkedOwner(peer, Yes.allowClosing).node && returnsTo(account) == linkedOwner(peer, Yes.allowClosing))
            {
                // Sent before the gateway heard the player moved on: back to it, to follow the player in order.
                node.sendTo(peer, PlayerMessage(PlayerMessageKind.gatewayReturn, account, opcode, cast(ubyte[]) data));
                if (returnToGateway[account].returned++ == 0)
                    info!"cluster: a packet of account %s's client came after its player left this node: back to its gateway"(
                        account);
            }
            return;
        case PlayerMessageKind.gatewayReturn:
            if (auto route = gatewayRoutes.get(account, null))
                route.client.packetReturned(cast(Opcode) opcode, data);
            return;
        case PlayerMessageKind.gatewayFlush:
            // Everything the gateway relayed here for the player came before this, and what had to go back went back.
            node.sendTo(peer, PlayerMessage(PlayerMessageKind.gatewayFlushed, account, 0, null));
            return;
        case PlayerMessageKind.gatewayFlushed:
            if (auto route = gatewayRoutes.get(account, null))
                route.client.returnsCame(peer);
            return;
        case PlayerMessageKind.toHome:
            if (auto route = gatewayRoutes.get(account, null))
            {
                if (route.owner == linkedOwner(peer, Yes.allowClosing) && node.simulationOwner(peer) == route.owner
                    && !route.pending.token)
                    route.client.fromOwner(opcode, data);
                return;
            }
            if (auto session = sessions.sessionOf(account))
            {
                if (session.worldState == WorldState.elsewhere && session.owner != peer)
                    session.ownerMoved(peer); // its new owner spoke before its old one's word came
                session.fromOwner(opcode, data);
            }
            return;
        case PlayerMessageKind.gatewayStopped:
        case PlayerMessageKind.left:
            if (auto route = gatewayRoutes.get(account, null))
            {
                import dmangos.bytes : ByteReader;

                auto bytes = ByteReader(data);
                if (route.owner != linkedOwner(peer, Yes.allowClosing) || bytes.remaining != ulong.sizeof
                        || bytes.read!ulong != route.ownerToken)
                    return;
                if (kind == PlayerMessageKind.gatewayStopped && !route.closing)
                {
                    route.ownerStopped = true;
                    route.client.gatewayPaused = true;
                }
                else if (!route.pending.token)
                    finishGatewayRoute(account, opcode == 1);
                return;
            }
            if (kind == PlayerMessageKind.gatewayStopped)
                return;
            if (auto session = sessions.sessionOf(account))
                if (session.worldState == WorldState.elsewhere || session.owner == peer)
                    session.ownerLeft(opcode == 1);
            return;
        case PlayerMessageKind.disconnect:
            if (auto session = account in remote)
            {
                if (!session.gatewayHome.node || session.gatewayHome == linkedOwner(peer, Yes.allowClosing))
                    session.clientGone();
            }
            else if (const next = movedOnTo(account))
                disconnect(next, account);
            return;
        case PlayerMessageKind.moved:
            if (account in gatewayRoutes)
                return;
            if (auto session = sessions.sessionOf(account))
                if (session.owner == peer)
                    session.ownerMoved(opcode);
            return;
        case PlayerMessageKind.gatewayMove:
            if (env.settings.cluster.gateway)
                startGatewayMove(account, opcode, data, peer);
            return;
        case PlayerMessageKind.gatewayArrival, PlayerMessageKind.gatewayRecover:
            return receiveGatewayPlayer(peer, kind, account, data);
        case PlayerMessageKind.writesDone:
            return; // above
        }
    }

    private void receiveGatewayPlayer(ushort peer, PlayerMessageKind kind, uint account, const(ubyte)[] data)
    {
        import dmangos.bytes : ByteReader;

        const home = linkedOwner(peer);
        auto link = node.linkTo(peer);
        if (!home.node || link is null || !link.peer.gateway || account in remote)
            return;
        auto r = ByteReader(data);
        const token = r.read!ulong;
        if (!token)
            return;
        departures.remove(account); // the gateway routed the account anew: it no longer waits for that one
        WorldSession session;
        if (kind == PlayerMessageKind.gatewayArrival)
        {
            const state = r.readBytes(r.remaining);
            const auth = Character.migrationAccount(state);
            const original = Character.migrationHome(state);
            if (auth.id != account || (original && original != peer))
                return;
            session = newOwnerSession(auth, peer);
            session.gatewayHome = home;
            session.gatewayToken = token;
            session.gatewayCharacter = Character.migrationCharacter(state);
            remote[account] = session;
            if (session.arrive(state))
                return;
        }
        else
        {
            WorldAccount auth;
            auth.id = account;
            auth.username = r.readString(r.read!uint).idup;
            auth.muteTime = r.read!long;
            const clientBuild = r.read!uint, character = r.read!uint;
            if (!r.empty)
                return;
            session = newOwnerSession(auth, peer);
            session.gatewayHome = home;
            session.gatewayToken = token;
            session.gatewayCharacter = character;
            remote[account] = session;
            if (session.beginGatewayRecovery(character, clientBuild))
                return;
        }
        left(peer, account, false);
        remote.remove(account);
    }

    void interest(ushort peer, uint map, const(ulong)[] added, const(ulong)[] removed)
    {
        maps.map(map).peerInterest(peer, added, removed);
    }

    void replicaCreate(ushort peer, uint map, ulong cell, ulong guid, const(ubyte)[] state, ulong ownership)
    {
        maps.map(map).replicaCreated(owner: peer, cell: cell, guid: guid, state, ownership);
    }

    void replicaValues(ushort peer, uint map, ulong guid, const(ubyte)[] slots)
    {
        if (auto m = maps.existingMap(map))
            m.replicaValues(peer, guid, slots);
    }

    void replicaMove(ushort peer, uint map, ulong guid, ushort opcode, const(ubyte)[] body_, const(ubyte)[] motion)
    {
        if (auto m = maps.existingMap(map))
            m.replicaMoved(peer, guid, opcode, body_, motion);
    }

    void replicaRemove(ushort peer, uint map, ulong guid)
    {
        if (auto m = maps.existingMap(map))
            m.replicaRemoved(peer, guid);
    }
}
