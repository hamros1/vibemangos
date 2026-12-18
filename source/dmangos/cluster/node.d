/**
 * A world server's membership in a cluster (docs/CLUSTER.md).
 *
 * The coordinator admits nodes and keeps the **view**: the live members, with a version that
 * increases at every change. Members dial the coordinator, and each other (the lower node id dials
 * the higher, so a pair has one link); a member links only to peers in its latest view, with the
 * incarnation the view gives. A link that fails is dialed again, backing off from 250 ms to 5 s.
 *
 * Fencing: the coordinator remembers the highest incarnation of every node id it has admitted. A
 * restarted node (a higher incarnation) replaces the old one, whose link is closed; a hello from a
 * lower incarnation is refused as stale, and a node refused as stale by its coordinator stops
 * dialing and reports itself `fenced`: it gets no more lease confirmations, so its regions lapse.
 * A process the coordinator has fenced out itself (it was lost while it simulated a gateway's player,
 * `SessionDirectory.mayAdmit`) is refused as retired; no newer start of it exists, so once its own
 * lease has lapsed it starts again as a new incarnation (`reincarnate`) and joins like a restarted node.
 *
 * Regions (`dmangos.cluster.ownership`): the coordinator holds the `RegionAuthority` and
 * publishes its table whenever it changes; every node keeps a `RegionView`, renews its lease from the
 * coordinator's heartbeat echoes, and tells the world server (`onOwnership`) which regions it gained
 * and lost, then answers the releases the coordinator waits for. Ids come in blocks from the
 * coordinator's counters (`IdPool`, `IdCounters`).
 */
module dmangos.cluster.node;

import core.time : Duration, MonoTime, msecs, seconds, usecs;

import dmangos.cluster.config : ClusterConfig, splitAddress;
import dmangos.cluster.link;
import dmangos.cluster.ownership;
import std.exception : enforce;
import dmangos.cluster.protocol;
import std.traits : hasUDA;
import dmangos.cluster.quorum : QuorumElection;
import dmangos.cluster.regions;
import dmangos.cluster.sessions;
import dmangos.log;
import dmangos.net.server : NetSession;

/// Opens a connection for `session` to `host:port`; a failure ends in `session.disconnected`.
alias Dialer = void delegate(string host, ushort port, NetSession session);

/**
 * Player messages a quorum node received while its lease had lapsed, kept for when it holds again in the
 * same term. Their sequences are consumed, so the sender never resends them, and a gateway takes a sent
 * arrival or recovery as delivered. Relayed client packets are bounded; route changes are always kept.
 */
private struct HeldPlayerMessages
{
    enum maxPackets = 4096;

    private static struct Held
    {
        ushort peer;
        ulong incarnation, term;
        immutable(ubyte)[] payload;
        bool packet;
    }

    private Held[] held;
    private size_t packets;

    @property size_t length() const { return held.length; }

    /// Keeps a message of `peer`'s process `incarnation`; false if it is a packet beyond the bound.
    bool hold(ushort peer, ulong incarnation, ulong term, const(ubyte)[] payload, bool packet)
    {
        if (packet && packets >= maxPackets)
            return false;
        held ~= Held(peer, incarnation, term, payload.idup, packet);
        if (packet)
            ++packets;
        return true;
    }

    /**
     * Delivers, in order, those from `term` whose sender is linked now as the same process. Those of
     * another term or process are dropped; those of a sender not linked now wait for its link.
     */
    void release(ulong term, scope ulong delegate(ushort) linkedIncarnation,
        scope void delegate(ushort, const(ubyte)[]) deliver)
    {
        auto pending = held;
        held = null;
        packets = 0;
        foreach (h; pending)
        {
            if (h.term != term)
                continue;
            const current = linkedIncarnation(h.peer);
            if (!current)
                hold(h.peer, h.incarnation, h.term, h.payload, h.packet);
            else if (current == h.incarnation)
                deliver(h.peer, h.payload);
        }
    }

    void clear()
    {
        held = null;
        packets = 0;
    }
}

unittest
{
    HeldPlayerMessages messages;
    ulong[ushort] linked = [2: 7];
    ubyte[][] delivered;
    ulong incarnation(ushort peer) { return linked.get(peer, 0); }
    void deliver(ushort, const(ubyte)[] payload) { delivered ~= payload.dup; }

    assert(messages.hold(2, 7, 1, [1], false) && messages.hold(3, 4, 1, [2], false));
    assert(messages.hold(2, 6, 1, [3], false) && messages.hold(2, 7, 0, [4], false));
    assert(messages.hold(2, 7, 1, [5], true));
    messages.release(1, &incarnation, &deliver);
    assert(delivered == [[1], [5]], "the same process's messages of the term, in order");
    assert(messages.length == 1, "an unlinked sender's message waits for its link");
    linked[3] = 4;
    messages.release(1, &incarnation, &deliver);
    assert(delivered == [[1], [5], [2]] && messages.length == 0);

    foreach (i; 0 .. HeldPlayerMessages.maxPackets)
        assert(messages.hold(2, 7, 1, [6], true));
    assert(!messages.hold(2, 7, 1, [6], true) && messages.hold(2, 7, 1, [7], false), "packets are bounded");
    messages.clear();
    assert(messages.length == 0);
}

/// What the coordinator starts with: the world divided into regions, and the id counters it hands out from.
struct CoordinatorSetup
{
    Region[] regions;     /// from `partition`
    ulong[uint] cost;     /// what each region costs, by id
    IdCounters ids;
    ushort[uint] pinned;   /// maps that share a battlegroup host
    bool[uint] whole;     /// maps that stay one region (dungeons: one node hosts all their copies)
}

/**
 * What a node does with replication messages: the world server implements it. Peers are
 * node ids; a peer linked anew needs this node's whole interest, a lost one's replicas go.
 */
interface ReplicationHandler
{
    void peerLinked(ushort peer);
    void peerLost(ushort peer);
    void interest(ushort peer, uint map, const(ulong)[] added, const(ulong)[] removed);
    void replicaCreate(ushort peer, uint map, ulong cell, ulong guid, const(ubyte)[] state, ulong ownership);
    void replicaValues(ushort peer, uint map, ulong guid, const(ubyte)[] slots);
    void replicaMove(ushort peer, uint map, ulong guid, ushort opcode, const(ubyte)[] body_, const(ubyte)[] motion);
    void replicaRemove(ushort peer, uint map, ulong guid);
    void inRange(ushort peer, uint map, float x, float y, float z, float range, ushort opcode, const(ubyte)[] body_);
    void presence(ushort peer, bool full, const(PresenceEntry)[] entries, const(ulong)[] gone);
    void deliverTo(ushort peer, ulong guid, ushort opcode, const(ubyte)[] body_);
    void whisper(ushort peer, const ref WhisperMessage message);
    void stockRequest(ushort peer, const ref StockRequest message);
    void stockReply(ushort peer, const ref StockReply message);
    void stockRelease(ushort peer, const ref StockRelease message);
    void groupCommand(ushort peer, const ref GroupCommand message);
    void groupState(ushort peer, const ref GroupState message);
    void groupCatalog(ushort peer, const ref GroupCatalog message);
    void memberStatsRequest(ushort peer, const ref MemberStatsRequest message);
    void toEveryone(ushort peer, const ref ToEveryone message);
    void gmRemote(ushort peer, const ref GmRemote message);
    void killShare(ushort peer, const ref KillShare message);
    void scriptQuestCredit(ushort peer, const ref ScriptQuestCredit message);
    void lookingForGroupListed(ushort peer, const ref LookingForGroupListed message);
    void dungeonFinderOrder(ushort peer, const ref DungeonFinderOrder message);
    void groupLootRoll(ushort peer, const ref GroupLootRoll message);
    void lootCoinShare(ushort peer, const ref LootCoinShare message);
    void partyQuest(ushort peer, const ref PartyQuest message);
    void partySummon(ushort peer, const ref PartySummon message);
    void questLootCheck(ushort peer, const ref QuestLootCheck message);
    void partyHeal(ushort peer, const ref PartyHeal message);
    void partyAreaAura(ushort peer, const ref PartyAreaAura message);
    void totemWeaponEnchant(ushort peer, const ref TotemWeaponEnchant message);
    void mindVisionTarget(ushort peer, const ref MindVisionTarget message);
    void areaDamage(ushort peer, const ref AreaDamage message);
    void gameObjectSpell(ushort peer, const ref GameObjectSpell message);
    void scriptGameObject(ushort peer, const ref ScriptGameObject message);
    void scriptCreatureStep(ushort peer, const ref ScriptCreatureStep message);
    void creatureSwing(ushort peer, const ref CreatureSwing message);
    void periodicResult(ushort peer, const ref PeriodicResult message);

    /// A script's signal for a creature this node simulates.
    void scriptSignal(ushort peer, const ref ScriptSignal message);

    /// Guild news from another node: a guild changed, a guild's packet, an invitation.
    void guildNews(ushort peer, MessageType type, const(ubyte)[] payload);

    /// A player of another node logged in or out (its friends here hear of it).
    void friendStatus(ushort peer, const ref FriendStatusChange message);

    /// Whether a player may go into a dungeon this node hosts; and the answer to such a question.
    void dungeonEntryRequest(ushort peer, const ref DungeonEntryRequest message);
    /// ditto
    void dungeonEntryReply(ushort peer, const ref DungeonEntryReply message);
}

/// What a node does with messages about players simulated away from their client.
interface PlayerHandler
{
    void player(ushort peer, PlayerMessageKind kind, uint account, ushort opcode, const(ubyte)[] data);
    void sessionRouteResult(const ref SessionRoute route);
    GatewaySessionRoute[] gatewaySessionRoutes();
}

/// What a node does with session decisions: the world server implements it.
interface SessionHandler
{
    /// The session `serial` of `account` may enter the world.
    void sessionGranted(uint account, ulong serial);

    /// The session `serial` of `account` must end.
    void sessionEvicted(uint account, ulong serial);

    /// The coordinator is (again) linked: the sessions of this node are claimed anew.
    void claimAll();
}

/// See the module documentation.
final class ClusterNode : LinkOwner
{
    private enum Duration firstBackoff = 250.msecs, maxBackoff = 5.seconds;
    /// The dial plan key for the coordinator, whose node id is not known before its hello.
    private enum ushort coordinatorKey = 0;

    /// How long the standby waits, with no link to the coordinator, before taking over.
    enum Duration standbyGrace = 500.msecs;

    /**
     * How long a node's database may take none of its writes (`LoadReport.databaseStalledMs`) before the node
     * counts as stalled: the coordinator grants it no region and sends it no new client, and its world refuses
     * logins and holds arrivals until the database takes its writes again. Well above the writer's probes of an
     * idle database (`Writer.probeAfterMs`), so a node with nothing to write is not taken for a stalled one.
     */
    enum Duration databaseStalledAfter = 2.seconds;

    immutable ushort id;

    /// This process's incarnation: larger for every start, and for every new start within it (`reincarnate`).
    @property ulong incarnation() const pure nothrow @nogc @safe
    {
        return incarnation_;
    }

    /// Where a new incarnation is recorded (`newIncarnation`); none: not recorded.
    string incarnationRecord;

    /**
     * The coordinator fenced this process out and its lease has lapsed: the world server ends what this
     * incarnation simulated and queued, before the node starts again as a new one (`reincarnate`).
     */
    void delegate() onFencedOut;

    package(dmangos.cluster) // (its tests, `dmangos.cluster.nodetests`, read them)
    {
        ClusterConfig config;
        MonoTime delegate() clock;
        Dialer dialer;
        LoadReport delegate() load;
        Hello own;
        ulong incarnation_;
        bool retired;                      // a coordinator refused this incarnation as fenced out: start anew
        bool draining;                     // shutting down cleanly: every coordinator it follows is told (`drain`)

        // The view: authoritative on the coordinator, the latest received on members.
        ulong viewCoordinator;  // the coordinator incarnation the view comes from
        ushort viewCoordinatorNode; // and its node (incarnations of nodes started at once are alike)
        ulong viewVersion;
        ViewMember[] members;

        ulong[ushort] highestIncarnation; // coordinator: fencing
        PeerSequences[ushort] sequences;   // by peer node id
        Link[ushort] links;                // open links, by peer node id
        Link[] handshaking;
        Dial[ushort] dials;                // peers this node dials, and the coordinator (`coordinatorKey`)
        ushort coordinatorId;              // members: the coordinator's id, once known
        bool fenced_;
        QuorumElection election;
        ulong quorumId, electedTerm;
        HeldPlayerMessages heldPlayers;    // received while the lease had lapsed
        SimulationOwner termLeader;
        MonoTime nextWorkerLease;
        ulong appliedOwnership;
        ulong[ushort] readyOwnership;

        // Phase 7: the coordinator role can move to the standby.
        bool coordinatorNow;               // whether this node is the coordinator now
        CoordinatorSetup standbySetup;     // the standby: what it takes over with
        ushort lostCoordinator;            // members: the coordinator whose link closed last, and when
        MonoTime lostCoordinatorAt;
        MonoTime lostCoordinatorHeard;
        bool[ushort] takeoverPending;      // new coordinator: members that have not accepted it yet
        MonoTime lastTakeoverSent;
        MonoTime promotedAt;               // lower bound for fencing leases granted by the old coordinator
        bool[ushort] takeoverGateways;     // gateways whose original client routes must be restored first
        SessionChange[] deferredSessionChanges;

        RegionAuthority authority;         // coordinator
        RegionView regions_;
        IdCounters ids;                    // coordinator
        MonoTime idGrantsFrom;             // coordinator: members' reports come in first
        MonoTime sessionGrantsFrom;        // promoted standby: new logins wait for the old leases (`promote`)
        ubyte[][uint] handOverAfterWait;   // coordinator: bundles of regions released with no next owner (`handOver`)
        ulong[uint] releaseMarks;          // region id -> the writes its release waits for (`writtenThrough`)
        /// Releases sent with their bundles, kept until the coordinator has taken them (`updateOwnership`).
        ReleaseSent[uint] releasesSent;
        SessionChange[] newClaimsWaiting;  // ... these
        IdRequest[][ushort] idRequests;    // coordinator: waiting for `idGrantsFrom`, by member
        IdPool pool_;                      // members
        SessionDirectory directory;        // coordinator
        Arrival[uint] arriving;            // region id -> its objects' state, from its last owner
        ubyte[][uint] leaving;             // region id -> its objects' state, for its next owner
        SessionClaim[] claimsWaiting;      // members: sent once the coordinator is linked
        SessionReleased[] releasesWaiting; // ditto
        bool[ushort] stalledNodes;         // coordinator: nodes whose database takes none of their writes
        MonoTime[ushort] writingSince;     // coordinator: nodes whose database takes their writes, since when
        bool everyStallLogged;             // coordinator: a stall past the limit was let be, as every node stalls
        bool ownStallLogged;               // coordinator: its own database stalled past the limit
        MonoTime nextStallJudgement;       // coordinator: once a heartbeat, as the reports come
    }

    /// Where session decisions go.
    SessionHandler sessions;

    /// Where messages about players simulated on another node go.
    PlayerHandler players;

    /**
     * The world server starts simulating `gained` and stops simulating `lost`. For a gained
     * region whose last owner handed over its objects, `arriving` has their state (by region id); for a
     * lost region on its way to another node (`Region.next`), the world puts its objects' state in
     * `leaving`, and it goes with the release.
     */
    void delegate(const(Region)[] gained, const(Region)[] lost, const(ubyte)[][uint] arriving,
        ref ubyte[][uint] leaving) onOwnership;

    /// Where replication messages go; null: they are dropped.
    ReplicationHandler replication;

    /// Phase 7: this node, the standby, has just become the coordinator; the world server takes up its part.
    void delegate() onPromoted;
    /// Quorum authority ended. The node can follow a subsequently elected coordinator.
    void delegate() onDemoted;
    /// The previous term's writes and local simulation must end before following a new one.
    void delegate() onTermChanged;

    /// A cluster service's call or reply from a peer (docs/SERVICES.md).
    void delegate(ushort peer, const ref ServiceCall call) onServiceCall;

    /// ditto
    void delegate(ushort peer, const ref ServiceReply reply) onServiceReply;

    /// ditto: a service's news for every node.
    void delegate(ushort peer, const ref ServiceNews news) onServiceNews;

    /**
     * Sends a message to node `peer` if it is linked; false if not (replication is resent in full when
     * a link opens, so a message that cannot go now is not needed later).
     */
    bool sendTo(M)(ushort peer, auto ref const M message)
    {
        if (auto link = peer in links)
        {
            link.send(message);
            return true;
        }
        return false;
    }

    /// Whether a message to `peer` would go on a link that stays: linked, and the link not closing.
    bool canSend(ushort peer)
    {
        auto link = linkTo(peer);
        return link !is null && !link.wantsClose;
    }

    /**
     * Sends a message to node `peer` only on a link that stays (`canSend`); false otherwise. For a sender with
     * something else to do when it cannot go (handle it here, try another way); `sendTo` still sends on a closing
     * link, whose queue may yet be flushed, for those without (docs/DESIGN-AUDIT.md, A9).
     */
    bool trySend(M)(ushort peer, auto ref const M message)
    {
        return canSend(peer) && sendTo(peer, message);
    }

    /// A world node requests a loan, return, or retirement from the coordinator.
    void creatureLoan(CreatureLoan request)
    {
        if (isCoordinator)
            applyCreatureLoan(id, request);
        else
            sendToCoordinator(request);
    }

    private void applyCreatureLoan(ushort peer, const ref CreatureLoan request)
    {
        if (auto link = peer in links)
            if (link.peer.gateway)
                return;
        final switch (request.action)
        {
        case CreatureLoan.Action.lend:
            authority.lendCreature(peer, request.spawn, request.map, request.cell, request.caller, request.enemy);
            break;
        case CreatureLoan.Action.returnHome:
            authority.returnCreature(peer, request.spawn, request.epoch);
            break;
        case CreatureLoan.Action.retire:
            authority.retireCreature(peer, request.spawn, request.epoch);
            break;
        }
    }

    /// Initial creature loan releases have no earlier grant to the creature's home node.
    ubyte[] delegate(const ref Region) onCreatureRelease;

    /// What this node's regions cost it lately, for the coordinator's balancing.
    void reportLoads(RegionLoad[] loads)
    {
        if (isCoordinator)
            authority.measuredLoads(id, byRegion(loads));
        else
            sendToCoordinator(RegionLoads(loads));
    }

    private static uint[uint] byRegion(const(RegionLoad)[] loads)
    {
        uint[uint] busy;
        foreach (l; loads)
            busy[l.region] = l.busyUs;
        return busy;
    }

    /**
     * Starts this node's clean shutdown: the coordinator hands its regions, with their objects, to the
     * others. False if there is nobody to tell (the coordinator itself, or no link to it).
     */
    bool drain()
    {
        draining = true; // a coordinator it follows later (the standby that takes over) is told too
        return sendToCoordinator(Drain(incarnation));
    }

    /// Whether this node owns no region any more (a drain is over).
    @property bool ownsNothing()
    {
        // A revoked region leaves the simulation before its writes settle. Wait for the
        // coordinator's table to acknowledge the release, including after a takeover.
        if (regions_.ownedRegions.length || releasesSent.length)
            return false;
        foreach (ref r; regions_.latestTable)
            if (r.owner == id && r.state == RegionState.revoking)
                return false;
        return true;
    }

    /// Sends a message to the coordinator; false if this node is it, or not linked to it.
    bool sendToCoordinator(M)(auto ref const M message)
    {
        if (isCoordinator)
            return false;
        if (auto link = coordinatorId in links)
        {
            link.send(message);
            return true;
        }
        return false;
    }

    /// Sends a message to every linked node.
    void broadcast(M)(auto ref const M message)
    {
        foreach (link; links)
            link.send(message);
    }

    /**
     * This node accepted session `serial` for `account`: the coordinator decides whether it may play. `held`: an
     * earlier coordinator granted it, and it is claimed again for a new one.
     */
    void claimSession(uint account, ulong serial, bool held = false)
    {
        if (isCoordinator)
            return applySessionChange(SessionChange(account, SessionRef(id, serial, incarnation), held: held));
        if (auto link = coordinatorId in links)
            link.send(SessionClaim(account, serial, held));
        else
            claimsWaiting ~= SessionClaim(account, serial, held);
    }

    /// Session `serial` of `account` ended, its character saved.
    void releaseSession(uint account, ulong serial)
    {
        if (isCoordinator)
            return applySessionChange(SessionChange(account, SessionRef(id, serial, incarnation), true));
        if (auto link = coordinatorId in links)
            link.send(SessionReleased(account, serial));
        else
            releasesWaiting ~= SessionReleased(account, serial);
    }

    /**
     * This node's write-behind queue (docs/DESIGN.md, step 6): the number of the newest write queued, and whether
     * everything up to a number is written. A region's release waits for the writes queued before it. Null: no
     * queue, nothing waits.
     */
    ulong delegate() writeMark;
    /// ditto
    bool delegate(ulong) writtenThrough;
    /// ditto: the number up to which every write queued is written, and the newest one the database refused (0: none)
    ulong delegate() writtenUpTo, lastRefusedWrite;

    /// The incarnation in the coordinator's latest view, including this process.
    SimulationOwner simulationOwner(ushort node) const
    {
        if (node == id)
            return SimulationOwner(id, incarnation);
        if (const member = find(node))
            return SimulationOwner(member.nodeId, member.incarnation);
        return SimulationOwner.init;
    }

    bool requestSessionRoute(const ref SessionRoute route)
    {
        auto link = linkTo(coordinatorId);
        if (link is null || link.wantsClose)
            return false;
        link.send(route);
        return true;
    }

    /// Queues a gateway packet for the same process, including during a direct-link outage.
    void sendToGateway(SimulationOwner gateway, const ref PlayerMessage message)
    {
        import dmangos.bytes : ByteWriter;

        if (auto link = linkTo(gateway.node))
            if (link.peer.incarnation == gateway.incarnation && !link.wantsClose)
                return link.send(message);
        if (auto stream = sequences.get(gateway.node, null))
            if (stream.incarnation == gateway.incarnation)
            {
                ByteWriter frame;
                const sequence = stream.nextSend++;
                putMessage(frame, sequence, message, electedTerm);
                stream.retain(sequence, frame.data);
            }
    }

    /// Tells the coordinator a gateway's simulation here stopped, its writes settled; false if it cannot hear now.
    bool simulationStopped(uint account, uint character, ulong token)
    {
        if (isCoordinator)
        {
            directory.stopped(account, character, token, simulationOwner(id));
            return true;
        }
        return sendToCoordinator(SessionRoute(kind: SessionRouteKind.stopped, account: account, character: character,
            token: token));
    }

    /**
     * The client address of the node with the fewest players (by their heartbeats; this node's own
     * load from `load`), for the realm list; empty if none has one.
     */
    string leastBusyClientAddress()
    {
        // Where there are gateways (docs/SERVICES.md), clients go to one of them, the least busy.
        bool anyGateway = config.gateway;
        foreach (link; links)
            anyGateway = anyGateway || link.peer.gateway;
        // Nor to a node whose database takes none of its writes: it refuses logins (`databaseStalledAfter`).
        const stalledMs = databaseStalledAfter.total!"msecs";
        string best;
        uint fewest = uint.max;
        const own = load is null ? LoadReport.init : load();
        if ((!anyGateway || config.gateway) && own.databaseStalledMs < stalledMs)
        {
            best = config.clientAddress;
            fewest = own.players;
        }
        foreach (link; links)
            if (link.peer.clientAddress.length && (!anyGateway || link.peer.gateway) && link.peerLoad.players < fewest
                && link.peerLoad.databaseStalledMs < stalledMs)
            {
                fewest = link.peerLoad.players;
                best = link.peer.clientAddress;
            }
        return best;
    }

    private static struct Dial
    {
        string address;
        ushort expected;    // node id; 0: the coordinator
        MonoTime due;
        Duration backoff = firstBackoff;
        Link pending;       // a dial under way
    }

    /**
     * `incarnation` must be larger than any earlier start of this node's (`newIncarnation`). `load`
     * fills the heartbeats; null sends zeros.
     */
    this(ClusterConfig config, ulong incarnation, MonoTime delegate() clock, Dialer dialer,
        LoadReport delegate() load = null, CoordinatorSetup setup = CoordinatorSetup.init, uint realmId = 1)
    in (config.enabled && realmId && clock !is null && dialer !is null)
    {
        this.config = config;
        this.id = config.nodeId;
        this.incarnation_ = incarnation;
        this.clock = clock;
        this.dialer = dialer;
        this.load = load;
        quorumId = config.quorumId();
        coordinatorNow = config.isCoordinator;
        own = Hello(protocolVersion, config.name, id, incarnation, config.advertised, config.clientAddress,
            config.isCoordinator, 0, config.gateway, quorumId, realmId);
        enforce(!config.gateway || (!config.isCoordinator && !config.standby),
            "cluster: a gateway can be neither the coordinator nor the standby");
        const lease = config.leaseMs.msecs;
        regions_ = new RegionView(id, isCoordinator, lease);
        if (config.standby || config.voter(id) !is null)
            standbySetup = setup;
        if (isCoordinator)
        {
            viewCoordinator = incarnation;
            viewCoordinatorNode = id;
            members = [self];
            viewVersion = 1;
            authority = new RegionAuthority(setup.regions, setup.cost, id, incarnation, lease, clock);
            authority.wholeMaps = setup.whole;
            authority.pinnedMaps = setup.pinned;
            authority.balancing.interval = config.balanceIntervalSeconds.seconds;
            authority.balancing.minLoadUs = config.balanceMinLoadUs;
            authority.balancing.cooldown = config.regionCooldownSeconds.seconds;
            ids = setup.ids;
            idGrantsFrom = clock() + lease + leaseMargin;
            directory = new SessionDirectory;
        }
        else
        {
            pool_ = new IdPool(config.idBlock);
            if (quorumId)
            {
                size_t rank;
                const voting = config.voter(id) !is null;
                foreach (const voter; config.voters)
                {
                    if (voter.nodeId < id)
                        ++rank;
                    if (voting ? voter.nodeId > id : voter.nodeId != id)
                        dials[voter.nodeId] = Dial(voter.address, voter.nodeId, clock());
                }
                if (voting)
                    election = new QuorumElection(SimulationOwner(id, incarnation), config.voters.length, rank,
                        lease, config.heartbeatMs.msecs, clock(), config.voteFile, quorumId);
            }
            else
                dials[coordinatorKey] = Dial(config.coordinator, 0, clock());
        }
    }

    /// What this node owns.
    @property RegionView regions()
    {
        return regions_;
    }

    /// A member's id blocks; null on the coordinator, which takes ids from its own counters.
    @property IdPool pool()
    {
        return pool_;
    }

    /**
     * An incarnation for a process starting now: milliseconds since the Unix epoch, but above the last one
     * recorded at `path` (none: not recorded), which it then records. Without the record, a start after the
     * wall clock stepped back would be refused as an older one (`staleIncarnation`) and stay fenced.
     */
    static ulong newIncarnation(string path = null)
    {
        import std.algorithm.comparison : max;
        import std.datetime.systime : Clock, SysTime;

        const wall = cast(ulong)(Clock.currTime - SysTime.fromUnixTime(0)).total!"msecs";
        if (!path.length)
            return wall;
        const next = max(wall, recordedIncarnation(path) + 1);
        try
            saveIncarnation(path, next);
        catch (Exception e)
            warning!"cluster: cannot record this incarnation in %s: %s"(path, e.msg);
        return next;
    }

    /// The last incarnation recorded at `path`; 0 if none (or unreadable, which is logged).
    static ulong recordedIncarnation(string path)
    {
        import std.conv : to;
        import std.file : exists, readText;
        import std.string : strip;

        try
            if (exists(path))
                return readText(path).strip.to!ulong;
        catch (Exception e)
            warning!"cluster: cannot read the last incarnation in %s: %s"(path, e.msg);
        return 0;
    }

    // Replaced whole and synced, so that a crash leaves the old record or the new one.
    private static void saveIncarnation(string path, ulong incarnation)
    {
        import core.sys.posix.fcntl : open, O_RDONLY;
        import core.sys.posix.unistd : close, fsync;
        import std.file : rename;
        import std.path : dirName;
        import std.stdio : File;
        import std.string : toStringz;

        const temporary = path ~ ".tmp";
        auto file = File(temporary, "w");
        file.writeln(incarnation);
        file.flush();
        enforce(fsync(file.fileno) == 0, "could not sync " ~ temporary);
        file.close();
        rename(temporary, path);
        const directory = open(dirName(path).toStringz, O_RDONLY);
        enforce(directory >= 0, "could not open the directory of " ~ path);
        scope (exit)
            close(directory);
        enforce(fsync(directory) == 0, "could not sync the directory of " ~ path);
    }

    /// Whether this node is the coordinator (the configured one, or the standby since it took over).
    @property bool isCoordinator() const
    {
        return coordinatorNow && (!quorumId || election.term(clock()) == electedTerm);
    }

    ulong messageTerm() { return electedTerm; }

    /// Whether the coordinator refused this node as an older start of itself.
    @property bool fenced() const pure nothrow @nogc @safe
    {
        return fenced_;
    }

    /// The view's version (0 before a member has received one).
    @property ulong version_() const pure nothrow @nogc @safe
    {
        return viewVersion;
    }

    /// The live members, as the view lists them.
    @property const(ViewMember)[] view() const pure nothrow @nogc @safe
    {
        return members;
    }

    /// The open link to a peer node, or null.
    Link linkTo(ushort node)
    {
        return links.get(node, null);
    }

    @property ushort coordinatorNode() const
    {
        return isCoordinator ? id : coordinatorId;
    }

    /// A new connection from another node (the cluster listener's session factory).
    NetSession accept(string remoteAddress)
    {
        auto link = makeLink(dialed: false, remoteAddress, 0);
        handshaking ~= link;
        return link;
    }

    /// Update the designated host also on voters that may take over as coordinator.
    void pinMaps(const(uint)[] maps, ushort node)
    {
        foreach (map; maps)
            standbySetup.pinned[map] = node;
        if (isCoordinator)
            authority.pinMaps(maps, node);
    }

    /// Heartbeats, failure detection and dialing; called every world tick.
    void tick()
    {
        const now = clock();
        const report = load is null ? LoadReport.init : load();
        foreach (link; links)
            link.tick(now, report);
        foreach (link; handshaking)
            link.tick(now, report);
        if (quorumId)
            tickQuorum(now);
        if (isCoordinator && now >= nextStallJudgement)
        {
            nextStallJudgement = now + config.heartbeatMs.msecs;
            judgeDatabaseStalls(now, report);
        }
        else if (!isCoordinator && (stalledNodes.length || writingSince.length))
        {
            // Not seen meanwhile: a coordinator again later, it judges from what it hears from then on.
            stalledNodes = null;
            writingSince = null;
        }
        updateOwnership(now);
        if (heldPlayers.length && regions_.leaseHolds(now))
            releaseHeldPlayers();
        if (fenced_)
            return;
        if (retired && !isCoordinator && !config.gateway && !regions_.leaseHolds(now))
            reincarnate(now);
        if (!quorumId && config.standby && !isCoordinator && lostCoordinator && coordinatorId == 0
            && now - lostCoordinatorAt >= standbyGrace)
            promote(now);
        if (isCoordinator && takeoverPending.length && now - lastTakeoverSent >= 1.seconds)
        {
            lastTakeoverSent = now;
            foreach (peer, _; takeoverPending)
                sendTo(peer, Takeover(incarnation));
        }
        foreach (key, ref dial; dials)
            if (dial.pending is null && now >= dial.due && (key == coordinatorKey || key !in links))
            {
                if (key == coordinatorKey && coordinatorId && coordinatorId in links)
                    continue;
                dial.pending = makeLink(dialed: true, dial.address, dial.expected);
                handshaking ~= dial.pending;
                string host;
                ushort port;
                splitAddress(dial.address, host, port);
                dialer(host, port, dial.pending);
            }
    }

    /**
     * The coordinator: whose database takes none of their writes, as each simulating node says in its heartbeats
     * (and this node in `own`). Those are granted no region and sent no new client (`RegionAuthority.databaseStalled`,
     * `leastBusyClientAddress`); nor is a member whose heartbeats have not come yet.
     *
     * A member stalled for longer than `database_stall_release_seconds` is fenced out (`fenceOutStalled`), but
     * only while another simulating node's database has taken its writes all along, for at least as long: that
     * is how the stall is known to be the member's own (its connection, a lock held on its rows), so that its
     * players can play on elsewhere. When every node's database stalls, the database itself is away: moving the
     * players would gain nothing, and nobody is fenced out; nor just after such an outage, when the first node
     * to write again sees the others' stalls before they have had time to retry. A node whose heartbeats have not
     * come yet counts for neither side, and a member that owns no region has nothing to give up (one fenced out
     * and joined again while its database still stalls). The coordinator does not fence itself out: its own
     * stall is logged.
     */
    private void judgeDatabaseStalls(MonoTime now, const LoadReport own)
    {
        import std.algorithm.searching : canFind;
        import std.algorithm.sorting : sort;

        Duration[ushort] stalls;
        stalls[id] = own.databaseStalledMs.msecs;
        foreach (peer, link; links)
            if (!link.peer.gateway && !link.wantsClose && link.heardLoad && find(peer) !is null)
                stalls[peer] = link.peerLoad.databaseStalledMs.msecs;
        ushort[] stalled, writing;
        foreach (node, stall; stalls)
            if (stall >= databaseStalledAfter)
                stalled ~= node;
            else
                writing ~= node;
        stalled.sort();
        writing.sort();
        foreach (node; stalled)
            if (node !in stalledNodes)
                warning!"cluster: node %s's database has taken none of its writes for %s s: it is granted no region and sent no new client while it stalls"(
                    node, stalls[node].total!"seconds");
        foreach (node, _; stalledNodes)
            if (!stalled.canFind(node))
                info!"cluster: node %s's database takes its writes again, or the node has left"(node);
        stalledNodes = null;
        foreach (node; stalled)
            stalledNodes[node] = true;
        foreach (node, stall; stalls)
            authority.databaseStalled(node, stall >= databaseStalledAfter);
        MonoTime[ushort] since;
        foreach (node; writing)
            since[node] = writingSince.get(node, now);
        writingSince = since;

        if (!config.databaseStallReleaseSeconds)
            return;
        const limit = config.databaseStallReleaseSeconds.seconds;
        ushort[] steady; // writing for at least the limit: they wrote all through the stalls judged now
        foreach (node; writing)
            if (now - writingSince[node] >= limit)
                steady ~= node;
        bool kept, ownPast;
        foreach (node; stalled)
            if (stalls[node] > limit)
            {
                if (node == id)
                    ownPast = true;
                else if (steady.length && authority.owns(node))
                    fenceOutStalled(node, stalls[node], steady);
                else
                    kept = true;
            }
        if (kept && !everyStallLogged)
            warning!"cluster: node(s) %s stalled past database_stall_release_seconds (%s s), but no node's database has taken its writes all that time: the database itself is away, so no node gives up its players"(
                stalled, config.databaseStallReleaseSeconds);
        everyStallLogged = kept;
        if (ownPast && !ownStallLogged)
            error!"cluster: this node's own database (the coordinator's) has taken none of its writes for over database_stall_release_seconds (%s s): a coordinator does not fence itself out"(
                config.databaseStallReleaseSeconds);
        ownStallLogged = ownPast;
    }

    /**
     * The coordinator fences out member `node`, whose database has taken none of its writes for `stall` while
     * those of `writing` take theirs. It is dropped as a lost member is (`closed`): its link closes, so its lease
     * is renewed no more, and its incarnation is refused from then on (`SessionDirectory.fenceOut`), so it never
     * holds a lease again. Its regions and accounts are held until its lease and the margin have run out, then go
     * to the others, which load its players as last saved; the member's queued writes are dropped by its own
     * fence (docs/CLUSTER.md, "Fenced writes"). It joins again as a new incarnation (`reincarnate`).
     */
    private void fenceOutStalled(ushort node, Duration stall, const(ushort)[] writing)
    {
        auto link = links[node];
        error!"cluster: node %s's database has taken none of its writes for %s s (over database_stall_release_seconds, %s s) while node(s) %s write theirs: node %s (incarnation %s) is fenced out. Once its lease has run out, its regions and players go to other nodes, which load the players as last saved: what they did on node %s since is rolled back"(
            node, stall.total!"seconds", config.databaseStallReleaseSeconds, writing, node, link.peer.incarnation, node);
        directory.fenceOut(SimulationOwner(node, link.peer.incarnation));
        link.close("its database stalled past database_stall_release_seconds: fenced out");
    }

    /// One line per link: who, its round trip and duplicates, for the log.
    string[] describe()
    {
        import std.algorithm.sorting : sort;
        import std.format : format;

        const leaseHolds = regions_.leaseHolds(clock());
        string[] lines = [format!"cluster: node %s%s, view %s with %s member(s)%s; owns %s region(s), lease %s"(id,
            isCoordinator ? " (coordinator)" : "", viewVersion, members.length, fenced_ ? ", FENCED" : "",
            regions_.ownedRegions.length, leaseHolds ? "holds" : "LAPSED")];
        if (isCoordinator)
        {
            auto loads = authority.memberLoads();
            auto nodes = loads.keys;
            nodes.sort();
            foreach (node; nodes)
                lines ~= format!"cluster:   node %s carries cost %s"(node, loads[node]);
        }
        auto ids = links.keys;
        ids.sort();
        foreach (peer; ids)
        {
            const link = links[peer];
            const rtt = link.roundTrip == Duration.max ? "?" : format!"%.2f ms"(link.roundTrip.total!"usecs" / 1000.0);
            lines ~= format!"cluster:   link to node %s at %s: round trip %s, %s duplicate(s) dropped"(peer,
                link.peer.address, rtt, link.duplicates);
        }
        return lines;
    }

    // LinkOwner

    RejectReason admit(Link link, const ref Hello hello, out PeerSequences peerSequences)
    {
        if (hello.nodeId == id || hello.nodeId == 0)
            return RejectReason.duplicateNode;
        const voter = config.voter(hello.nodeId);
        if (voter !is null && (hello.address != voter.address || hello.gateway))
            return RejectReason.notInView;
        if (isCoordinator)
        {
            if (takeoverGateways.length && hello.nodeId !in links)
                return RejectReason.notInView; // an absent incarnation may be fenced by a gateway's report
            if (const known = hello.nodeId in highestIncarnation)
                if (hello.incarnation < *known)
                    return RejectReason.staleIncarnation;
            if (!directory.mayAdmit(SimulationOwner(hello.nodeId, hello.incarnation)))
                return RejectReason.retiredIncarnation;
        }
        else if (quorumId && (voter !is null || election !is null))
        {
            if (hello.expected != id && !link.dialed)
                return RejectReason.unexpectedNode;
            if (const previous = hello.nodeId in highestIncarnation)
                if (hello.incarnation < *previous)
                    return RejectReason.staleIncarnation;
        }
        else if (!link.dialed)
        {
            // A peer member dialing this one: it must be the incarnation the view admitted.
            if (hello.expected != id)
                return RejectReason.unexpectedNode;
            const member = find(hello.nodeId);
            if (member is null || member.incarnation != hello.incarnation)
                return RejectReason.notInView;
        }
        else if (!hello.coordinator)
        {
            const member = find(hello.nodeId);
            if (member is null || member.incarnation != hello.incarnation)
                return RejectReason.notInView;
        }
        peerSequences = sequences.require(hello.nodeId, new PeerSequences);
        return RejectReason.none;
    }

    void opened(Link link)
    {
        import std.algorithm.mutation : remove;
        import std.algorithm.searching : countUntil;

        const peer = link.peer.nodeId;
        const at = handshaking.countUntil!"a is b"(link);
        if (at >= 0)
            handshaking = handshaking.remove(at);
        if (auto old = peer in links)
            if (*old !is link)
            {
                const restarted = (*old).peer.incarnation != link.peer.incarnation;
                if (isCoordinator && restarted)
                    noteLostProcess(*old);
                old.close("replaced by a newer link");
                // Another process of the node: what the old one had here (its replicas, its players' presence, the
                // clients it held) goes, as when a link is lost, before the new one says what it has (audit
                // 2026-12-01, cluster finding 9). Its link's close is then that of a replaced link, which does not.
                if (restarted && replication !is null)
                    replication.peerLost(peer);
            }
        links[peer] = link;
        if (quorumId)
        {
            highestIncarnation[peer] = link.peer.incarnation;
            link.markCoordinator(peer == coordinatorId);
        }
        foreach (ref dial; dials)
            if (dial.pending is link)
            {
                dial.pending = null;
                dial.backoff = firstBackoff;
            }
        if (!quorumId && link.peer.coordinator)
            coordinatorId = peer;
        info!"cluster: linked to node %s at %s (incarnation %s)"(peer, link.peer.address, link.peer.incarnation);
        // In quorum mode the peer can discard messages from this term until it accepts the leader.
        if (replication !is null && !(quorumId && isCoordinator))
            replication.peerLinked(peer);
        if (isCoordinator)
            directory.back(peer, link.peer.incarnation);
        else if (!quorumId && link.peer.coordinator)
            coordinatorLinked(link);
        else if (quorumId && peer == coordinatorId)
            link.markCoordinator();

        if (isCoordinator)
        {
            highestIncarnation[peer] = link.peer.incarnation;
            setMember(ViewMember(peer, link.peer.incarnation, link.peer.address, false));
            if (quorumId)
            {
                takeoverPending[peer] = true;
                if (link.peer.gateway)
                    takeoverGateways[peer] = true;
                link.send(Takeover(incarnation));
            }
            link.send(RegionTable(viewCoordinator, authority.version_, authority.regions.dup));
            if (!link.peer.gateway) // a gateway simulates nothing: no regions, no services
            {
                authority.databaseStalled(peer, true); // not known to take its writes until its heartbeats say
                authority.joined(peer);
            }
        }
    }

    /// A member has a coordinator (anew, or the standby that took over): it learns what this node holds.
    private void coordinatorLinked(Link link)
    {
        retired = false; // admitted: this incarnation is not fenced out
        foreach (claim; claimsWaiting)
            link.send(claim);
        foreach (release; releasesWaiting)
            link.send(release);
        claimsWaiting = null;
        releasesWaiting = null;
        // Regions released to an earlier coordinator with no next owner: their objects, again (`unownedSince`).
        foreach (region, ref sent; releasesSent)
            foreach (ref r; regions_.latestTable)
                if (r.id == region && unownedSince(r, sent.epoch))
                    link.send(RegionReleased(region, sent.epoch, cast(ubyte[]) sent.objects));
        // A new coordinator, or this one since it dropped this node, did not hear of the drain (or lost it): it
        // would grant this node regions again while it shuts down.
        if (draining)
            link.send(Drain(incarnation));
        if (sessions !is null)
            sessions.claimAll(); // a new coordinator knows nothing of them
        link.send(IdReport(pool_.highest(IdKind.character), pool_.highest(IdKind.item),
            pool_.highest(IdKind.mail), pool_.highest(IdKind.group), pool_.highest(IdKind.instance),
            pool_.highest(IdKind.pet)));
        pool_.reset();
    }

    private void tickQuorum(MonoTime now)
    {
        if (election !is null)
        {
            if (coordinatorNow && !isCoordinator)
            {
                coordinatorNow = own.coordinator = false;
                regions_.revokeLease();
                takeoverPending = null;
                takeoverGateways = null;
                deferredSessionChanges = null;
                idRequests = null;
                if (onDemoted !is null)
                    onDemoted();
                warning!"cluster: node %s lost its majority lease for term %s"(id, electedTerm);
            }
            const vote = election.tick(now);
            if (vote.term)
                foreach (const voter; config.voters)
                    if (auto link = linkTo(voter.nodeId))
                        link.sendQuorum(vote);
            const term = election.term(now);
            if (term > electedTerm)
            {
                advanceTerm(term, SimulationOwner(id, incarnation));
                promote(now);
            }
            if (isCoordinator)
            {
                regions_.grantUntil(election.validUntil(now));
                return;
            }
        }
        if (auto link = linkTo(coordinatorId))
            if (electedTerm && now >= nextWorkerLease)
            {
                nextWorkerLease = now + config.heartbeatMs.msecs;
                const stamp = cast(ulong)(now - MonoTime.init).total!"usecs";
                const applied = regions_.leaseHolds(now) ? appliedOwnership : 0;
                link.sendQuorum(QuorumWorkerLease(electedTerm, stamp, 0, false, applied));
            }
    }

    private void quorumVoteReceived(Link link, const QuorumVote message)
    {
        const peer = link.peer.nodeId;
        if (election is null || config.voter(peer) is null || linkTo(peer) !is link)
            return;
        if (message.reply)
            election.reply(peer, message, clock());
        else
        {
            const answer = election.request(SimulationOwner(peer, link.peer.incarnation), message, clock());
            link.sendQuorum(answer);
        }
    }

    private void quorumLeaseReceived(Link link, const QuorumWorkerLease message)
    {
        if (!message.term || message.term != electedTerm || !message.stamp)
            return;
        const now = clock();
        if (!message.reply)
        {
            if (isCoordinator && linkTo(link.peer.nodeId) is link)
            {
                readyOwnership[link.peer.nodeId] = message.appliedVersion;
                const remaining = (election.validUntil(now) - now).total!"msecs";
                if (remaining > 0)
                    link.sendQuorum(QuorumWorkerLease(electedTerm, message.stamp, cast(uint) remaining, true));
            }
        }
        else if (linkTo(coordinatorId) is link && regions_.coordinator == electedTerm
            && message.remainingMs && message.remainingMs <= config.leaseMs)
        {
            const sent = MonoTime.init + usecs(cast(long) message.stamp);
            const until = sent + message.remainingMs.msecs;
            if (sent <= now && now < until)
            {
                regions_.grantUntil(until);
                if (election !is null)
                    election.follow(electedTerm, until);
            }
        }
    }

    private void followQuorumLeader(Link link, ulong term, const Takeover message)
    {
        const peer = link.peer.nodeId;
        const leader = SimulationOwner(peer, link.peer.incarnation);
        if (!term || term < electedTerm || config.voter(peer) is null || linkTo(peer) !is link
            || message.incarnation != leader.incarnation || isCoordinator
            || (term == electedTerm && leader != termLeader))
            return;
        if (term > electedTerm)
            advanceTerm(term, leader);
        if (coordinatorId != peer)
        {
            coordinatorId = peer;
            link.markCoordinator();
            info!"cluster: node %s leads quorum term %s"(peer, term);
            sendTakeoverAccepted(link);
            coordinatorLinked(link);
            if (replication !is null)
                replication.peerLinked(peer);
        }
        else
            sendTakeoverAccepted(link);
    }

    private void advanceTerm(ulong term, SimulationOwner leader)
    {
        if (auto former = linkTo(coordinatorId))
            former.markCoordinator(present: false);
        coordinatorId = 0;
        coordinatorNow = own.coordinator = false;
        regions_.revokeLease();
        if (electedTerm)
        {
            if (onTermChanged !is null)
                onTermChanged();
            updateOwnership(clock());
        }
        arriving = null;
        leaving = null;
        electedTerm = term;
        heldPlayers.clear();
        termLeader = leader;
        nextWorkerLease = MonoTime.init;
        appliedOwnership = 0;
        readyOwnership = null;
    }

    /**
     * Phase 7: the standby has had no coordinator for `standbyGrace` after losing it, and takes over:
     * the table it had stands, the members it is linked to are the view, and they are told
     * (`Takeover`, again each second until each accepts).
     */
    private void promote(MonoTime now)
    {
        const old = quorumId ? 0 : lostCoordinator;
        if (quorumId)
            warning!"cluster: node %s elected coordinator for term %s"(id, electedTerm);
        else
            warning!"cluster: the coordinator (node %s) is gone: node %s, the standby, takes over"(old, id);
        coordinatorNow = true;
        own.coordinator = true;
        promotedAt = now;
        dials.remove(coordinatorKey);
        // The view and table go on from the old coordinator's versions: newer than anything members have.
        viewCoordinator = quorumId ? electedTerm : incarnation;
        viewCoordinatorNode = id;
        ++viewVersion;
        members = [self];
        ushort[] live = [id];
        foreach (peer, link; links)
        {
            highestIncarnation[peer] = link.peer.incarnation;
            setMember(ViewMember(peer, link.peer.incarnation, link.peer.address, false));
            if (!link.peer.gateway)
                live ~= peer;
            else
                takeoverGateways[peer] = true;
            takeoverPending[peer] = true;
        }
        const lease = config.leaseMs.msecs;
        if (quorumId && !regions_.latestTable.length)
        {
            authority = new RegionAuthority(standbySetup.regions.dup, standbySetup.cost.dup, id, electedTerm,
                lease, clock);
            foreach (peer; live)
                authority.joined(peer);
        }
        else
        {
            authority = RegionAuthority.adopt(regions_.latestTable, regions_.latestVersion, standbySetup.cost.dup, id,
                live, cast(ushort) old, lostCoordinatorHeard, lease, clock);
            // What the table it took over says: the next failure of a handover is read from this.
            import std.format : format;

            size_t granted, unowned;
            string revoking;
            foreach (ref r; regions_.latestTable)
                if (r.state == RegionState.granted)
                    ++granted;
                else if (r.state == RegionState.revoking)
                    revoking ~= format!" %s(node %s to %s)"(r.id, r.owner, r.next);
                else
                    ++unowned;
            info!"cluster: took over with table version %s: %s granted, %s unowned, revoking:%s"(regions_.latestVersion,
                granted, unowned, revoking.length ? revoking : " none");
        }
        authority.wholeMaps = standbySetup.whole;
        foreach (map, node; standbySetup.pinned)
            authority.pinMaps([map], node);
        authority.balancing.interval = config.balanceIntervalSeconds.seconds;
        authority.balancing.minLoadUs = config.balanceMinLoadUs;
        authority.balancing.cooldown = config.regionCooldownSeconds.seconds;
        if (quorumId)
        {
            regions_.take(viewCoordinator, authority.version_, authority.regions.dup, id);
            regions_.grantUntil(election.validUntil(clock()));
        }
        else
            regions_.promote();
        directory = new SessionDirectory;
        ids = standbySetup.ids;
        idGrantsFrom = now + lease + leaseMargin;
        // A standby knows no session of the old coordinator's. Until every lease that coordinator gave has run out,
        // a member could still be playing an account it was granted, and has not claimed it again yet (it may not
        // even be linked here): a new login of the account elsewhere waits until then, while the sessions claimed
        // again (`SessionClaim.held`) are taken at once, so that a new login evicts them rather than joins them.
        // Under a quorum the term begins only once the old leases have run out, so nothing waits.
        if (!quorumId)
            sessionGrantsFrom = idGrantsFrom;
        if (onPromoted !is null)
            onPromoted();
        if (ids !is null && pool_ !is null)
            foreach (kind; [IdKind.character, IdKind.item, IdKind.mail, IdKind.group, IdKind.instance, IdKind.pet])
                ids.raise(kind, pool_.highest(kind));
        if (sessions !is null)
            sessions.claimAll();
        lastTakeoverSent = now;
        foreach (peer, _; takeoverPending)
            sendTo(peer, Takeover(incarnation));
        publish();
    }

    /**
     * The coordinator fenced this process out (`retired`) and its lease has lapsed, so nothing it
     * simulated or queued under that lease can still be written (docs/CLUSTER.md, "Fenced writes"). It
     * becomes a new incarnation, as a restart would: every link closes, the numbering with every peer starts
     * afresh, and it joins the coordinator again, which grants it regions like any new member. The old
     * incarnation stays fenced: the coordinator never renews it, and peers take the new one's hello as a
     * restart.
     */
    private void reincarnate(MonoTime now)
    {
        import std.algorithm.comparison : max;

        const previous = incarnation_;
        if (incarnationRecord.length && recordedIncarnation(incarnationRecord) > previous)
        {
            // A newer start of this node recorded its incarnation: that process is the node now.
            fenced_ = true;
            error!"cluster: a newer start of node %s exists (recorded in %s): this process stays fenced"(id,
                incarnationRecord);
            return;
        }
        if (onFencedOut !is null)
            onFencedOut();
        incarnation_ = max(previous + 1, newIncarnation(incarnationRecord));
        own.incarnation = incarnation_;
        retired = false;
        warning!"cluster: node %s starts again as incarnation %s (was %s)"(id, incarnation_, previous);
        foreach (link; links)
            link.close("this node starts again as a new incarnation");
        foreach (link; handshaking)
            link.close("this node starts again as a new incarnation");
        sequences = null;
        heldPlayers.clear();
        claimsWaiting = null;
        releasesWaiting = null;
        arriving = null; // handed over to the old incarnation's grants, which the new one never holds
        releasesSent = null;
        coordinatorId = 0;
        viewVersion = 0;
        viewCoordinator = 0;
        viewCoordinatorNode = 0;
        members = null;
        foreach (ref dial; dials)
        {
            dial.pending = null;
            dial.due = now;
            dial.backoff = firstBackoff;
        }
        if (election !is null)
            election.rebind(SimulationOwner(id, incarnation_));
    }

    private void holdPlayer(Link link, ulong term, const(ubyte)[] payload)
    {
        const kind = decode!PlayerMessage(payload).kind;
        const packet = kind == PlayerMessageKind.toHome || kind == PlayerMessageKind.toOwner
            || kind == PlayerMessageKind.gatewayReturn;
        if (!heldPlayers.hold(link.peer.nodeId, link.peer.incarnation, term, payload, packet))
            warning!"cluster: node %s dropped a player packet from node %s while its lease had lapsed"(id,
                link.peer.nodeId);
    }

    private void releaseHeldPlayers()
    {
        if (!heldPlayers.length)
            return;
        const before = heldPlayers.length;
        scope (exit)
            if (heldPlayers.length < before)
                info!"cluster: node %s released %s player message(s) held while its lease had lapsed"(id,
                    before - heldPlayers.length);
        heldPlayers.release(electedTerm, (ushort peer) {
            if (auto link = peer in links)
                return (*link).peer.incarnation;
            return 0UL;
        }, (ushort peer, const(ubyte)[] payload) {
            if (players is null)
                return;
            const m = decode!PlayerMessage(payload);
            players.player(peer, m.kind, m.account, m.opcode, m.data);
        });
    }

    void received(Link link, MessageType type, ulong term, const(ubyte)[] payload)
    {
        const peer = link.peer.nodeId;
        if (quorumId)
        {
            if (type == MessageType.quorumVote)
                return quorumVoteReceived(link, decode!QuorumVote(payload));
            if (type == MessageType.quorumWorkerLease)
                return quorumLeaseReceived(link, decode!QuorumWorkerLease(payload));
            if (type == MessageType.takeover)
                return followQuorumLeader(link, term, decode!Takeover(payload));
            if (!term || term != electedTerm)
                return;
            if (type == MessageType.player)
            {
                if (!regions_.leaseHolds(clock()))
                    return holdPlayer(link, term, payload);
                releaseHeldPlayers(); // the sender's earlier messages first
            }
        }
        else if (term)
            return;
        if (type >= MessageType.stockRequest && type <= MessageType.stockRelease)
        {
            if (replication is null)
                return;
            if (type == MessageType.stockRequest)
            {
                const m = decode!StockRequest(payload);
                replication.stockRequest(peer, m);
            }
            else if (type == MessageType.stockReply)
            {
                const m = decode!StockReply(payload);
                replication.stockReply(peer, m);
            }
            else
            {
                const m = decode!StockRelease(payload);
                replication.stockRelease(peer, m);
            }
            return;
        }
        if (type >= MessageType.guildReload && type <= MessageType.guildInvitation)
        {
            if (replication !is null)
                replication.guildNews(peer, cast(MessageType) type, payload);
            return;
        }
        // The messages that only go to the replication handler, each to its method of the type's name
        // (`@ToReplication` in dmangos.cluster.protocol).
        static foreach (S; messageStructs!())
            static if (hasUDA!(S, ToReplication))
                if (type == S.type)
                {
                    if (replication !is null)
                    {
                        const m = decode!S(payload);
                        __traits(getMember, replication, replicationMethod!S)(peer, m);
                    }
                    return;
                }
        if (type == MessageType.dungeonEntryRequest || type == MessageType.dungeonEntryReply)
        {
            if (replication is null)
                return;
            if (type == MessageType.dungeonEntryRequest)
            {
                const m = decode!DungeonEntryRequest(payload);
                replication.dungeonEntryRequest(peer, m);
            }
            else
            {
                const m = decode!DungeonEntryReply(payload);
                replication.dungeonEntryReply(peer, m);
            }
            return;
        }
        if (type == MessageType.serviceCall || type == MessageType.serviceReply)
        {
            // Cluster services (docs/SERVICES.md): the world's service host answers and receives them.
            if (type == MessageType.serviceCall)
            {
                if (onServiceCall !is null)
                {
                    const m = decode!ServiceCall(payload);
                    onServiceCall(peer, m);
                }
            }
            else if (onServiceReply !is null)
            {
                const m = decode!ServiceReply(payload);
                onServiceReply(peer, m);
            }
            return;
        }
        if (type == MessageType.serviceNews)
        {
            if (onServiceNews !is null)
            {
                const m = decode!ServiceNews(payload);
                onServiceNews(peer, m);
            }
            return;
        }
        if (type == MessageType.partyQuest)
        {
            if (replication !is null)
            {
                const message = decode!PartyQuest(payload);
                replication.partyQuest(peer, message);
            }
            return;
        }
        if (type == MessageType.mindVisionTarget)
        {
            if (replication !is null)
            {
                const message = decode!MindVisionTarget(payload);
                replication.mindVisionTarget(peer, message);
            }
            return;
        }
        if (type == MessageType.toEveryone || type == MessageType.gmRemote)
        {
            if (replication is null)
                return;
            if (type == MessageType.toEveryone)
            {
                const m = decode!ToEveryone(payload);
                replication.toEveryone(peer, m);
            }
            else
            {
                const m = decode!GmRemote(payload);
                replication.gmRemote(peer, m);
            }
            return;
        }
        if (type >= MessageType.groupCommand && type <= MessageType.memberStatsRequest)
        {
            if (replication is null)
                return;
            if (type == MessageType.groupCommand)
            {
                if (!isCoordinator)
                    return;
                const m = decode!GroupCommand(payload);
                replication.groupCommand(peer, m);
            }
            else if (type == MessageType.groupState)
            {
                if (isCoordinator || peer != coordinatorId)
                    return;
                const m = decode!GroupState(payload);
                replication.groupState(peer, m);
            }
            else
            {
                const m = decode!MemberStatsRequest(payload);
                replication.memberStatsRequest(peer, m);
            }
            return;
        }
        if (type == MessageType.groupCatalog)
        {
            if (replication !is null && !isCoordinator && peer == coordinatorId)
            {
                const m = decode!GroupCatalog(payload);
                replication.groupCatalog(peer, m);
            }
            return;
        }
        if (type == MessageType.inRange || type == MessageType.presence || type == MessageType.deliverTo)
        {
            if (replication is null)
                return;
            if (type == MessageType.inRange)
            {
                const m = decode!InRange(payload);
                replication.inRange(peer, m.map, m.x, m.y, m.z, m.range, m.opcode, m.body_);
            }
            else if (type == MessageType.presence)
            {
                const m = decode!Presence(payload);
                replication.presence(peer, m.full, m.entries, m.gone);
            }
            else
            {
                const m = decode!DeliverTo(payload);
                replication.deliverTo(peer, m.guid, m.opcode, m.body_);
            }
            return;
        }
        if (type == MessageType.player)
        {
            if (players !is null)
            {
                const m = decode!PlayerMessage(payload);
                players.player(peer, m.kind, m.account, m.opcode, m.data);
            }
            return;
        }
        if (type >= MessageType.sessionClaim && type <= MessageType.sessionReleased)
            return session(peer, link, type, payload);
        if (type == MessageType.sessionRoute)
        {
            const m = decode!SessionRoute(payload);
            if (isCoordinator && !m.reply)
            {
                if (m.kind == SessionRouteKind.stopped)
                    directory.stopped(m.account, m.character, m.token, SimulationOwner(peer, link.peer.incarnation));
                else if (link.peer.gateway)
                {
                    auto reply = cast(SessionRoute) m;
                    reply.reply = true;
                    const destination = linkTo(m.next.node);
                    const canRoute = simulationOwner(m.next.node) == m.next && (m.next.node == id
                        || (destination !is null && !destination.peer.gateway && !destination.wantsClose
                            && (!quorumId || readyOwnership.get(m.next.node, 0) == authority.version_)));
                    reply.result = takeoverGateways.length ? SessionRouteResult.retry
                        : directory.route(SessionRef(peer, m.serial, link.peer.incarnation), m, clock(), canRoute);
                    sendTo(peer, reply);
                }
            }
            else if (m.reply && peer == coordinatorId && players !is null)
                players.sessionRouteResult(m);
            return;
        }
        if (type >= MessageType.interestUpdate && type <= MessageType.replicaRemove)
            return replicate(peer, type, payload);
        if (type == MessageType.takeover)
        {
            // Phase 7: the standby took over. Taken once this node has lost the old coordinator too.
            const m = decode!Takeover(payload);
            if (isCoordinator || m.incarnation != link.peer.incarnation)
                return;
            if (coordinatorId && coordinatorId in links && coordinatorId != peer)
                return; // the old one is still there for this node: not yet
            if (coordinatorId != peer)
            {
                info!"cluster: node %s took over as the coordinator"(peer);
                coordinatorId = peer;
                link.markCoordinator();
                if (auto dial = coordinatorKey in dials)
                    dial.address = link.peer.address; // if this link breaks, dial the new coordinator
                sendTakeoverAccepted(link);
                coordinatorLinked(link);
            }
            else
                sendTakeoverAccepted(link);
            return;
        }
        if (type == MessageType.takeoverAccepted)
        {
            const m = decode!TakeoverAccepted(payload);
            if (isCoordinator && m.incarnation == link.peer.incarnation && takeoverPending.remove(peer))
            {
                if (takeoverGateways.remove(peer))
                {
                    const gateway = SimulationOwner(peer, m.incarnation);
                    foreach (ref route; m.gatewayRoutes)
                    {
                        const oldTerm = quorumId && route.term < electedTerm;
                        if (directory.restoreGatewayRoute(gateway, route, oldTerm)
                            && !oldTerm && simulationOwner(route.owner.node) != route.owner)
                            directory.lost(route.owner.node, promotedAt + config.leaseMs.msecs + leaseMargin,
                                route.owner.incarnation);
                    }
                    finishTakeoverSessions();
                }
                // It ignored what came before it took this node as its coordinator: the view and table again.
                info!"cluster: node %s took this node as its coordinator: view %s and table version %s sent again"(peer,
                    viewVersion, authority.version_);
                link.send(View(viewCoordinator, viewVersion, members));
                link.send(RegionTable(viewCoordinator, authority.version_, authority.regions.dup));
                if (replication !is null)
                    replication.peerLinked(peer);
            }
            return;
        }
        if (!isCoordinator && link.peer.coordinator)
            switch (type)
            {
            case MessageType.view:
                return takeView(decode!View(payload), peer);
            case MessageType.regionTable:
                auto table = decode!RegionTable(payload);
                const fromNew = table.coordinatorIncarnation != regions_.coordinator
                    || peer != regions_.coordinatorNode;
                if ((quorumId ? electedTerm : link.peer.incarnation) == table.coordinatorIncarnation
                    && (!quorumId || peer == coordinatorId)
                    && regions_.take(table.coordinatorIncarnation, table.version_, table.regions, peer) && !quorumId)
                {
                    if (fromNew) // (a stalled handover is read from this: a draining node's releases are due again)
                        info!"cluster: took table version %s from a new coordinator (node %s): %s release(s) due"(
                            table.version_, peer, regions_.releases().length);
                    // A new coordinator's table drops the old one's lease; its own echoes, already on this link,
                    // renew it now, as the next tick would. In between, a gateway's player would be fenced out
                    // unsaved (`ClusterBridge.fenceGatewaySimulations` runs first in the world's tick).
                    regions_.confirm(link.confirmedAt);
                }
                return;
            case MessageType.idGrant:
                const grant = decode!IdGrant(payload);
                return pool_.granted(grant.kind, grant.first, grant.count);
            case MessageType.regionHandover:
                const handover = decode!RegionHandover(payload);
                arriving[handover.region] = Arrival(handover.epoch, handover.objects.dup);
                return;
            default:
                return;
            }
        if (isCoordinator)
            switch (type)
            {
            case MessageType.regionReleased:
                const release = decode!RegionReleased(payload);
                const early = !authority.grantsYet;
                if (authority.released(peer, release.region, release.epoch))
                {
                    if (early) // (docs/CLUSTER.md: the old coordinator may have granted it on in a table not seen here)
                        info!"cluster: node %s released region %s at epoch %s before this coordinator may grant: it goes on once the old grants have lapsed"(
                            peer, release.region, release.epoch);
                    handOver(release.region, release.objects);
                }
                else if (!keptForNextOwner(release)) // (one this table no longer waits for: stale, or too early)
                    info!"cluster: node %s released region %s at epoch %s, which the table does not wait on: refused"(
                        peer, release.region, release.epoch);
                return;
            case MessageType.creatureLoan:
                const request = decode!CreatureLoan(payload);
                return applyCreatureLoan(peer, request);
            case MessageType.idRequest:
                idRequests[peer] ~= decode!IdRequest(payload);
                return;
            case MessageType.regionLoads:
                const report = decode!RegionLoads(payload);
                authority.measuredLoads(peer, byRegion(report.loads));
                return;
            case MessageType.drain:
                const drain = decode!Drain(payload);
                if (const member = find(peer))
                    if (member.incarnation == drain.incarnation)
                    {
                        info!"cluster: node %s is shutting down: its regions go to the others"(peer);
                        authority.drain(peer);
                    }
                return;
            case MessageType.idReport:
                if (ids is null)
                    return;
                const report = decode!IdReport(payload);
                ids.raise(IdKind.character, report.character);
                ids.raise(IdKind.item, report.item);
                ids.raise(IdKind.mail, report.mail);
                ids.raise(IdKind.group, report.group);
                ids.raise(IdKind.instance, report.instance);
                ids.raise(IdKind.pet, report.pet);
                return;
            default:
                return;
            }
    }

    void closed(Link link)
    {
        import std.algorithm.mutation : remove;
        import std.algorithm.searching : countUntil, startsWith;

        const at = handshaking.countUntil!"a is b"(link);
        if (at >= 0)
            handshaking = handshaking.remove(at);
        const now = clock();
        if (link.closeReason == "refused: retiredIncarnation" && !retired)
        {
            retired = true;
            warning!"cluster: the coordinator fenced this process (node %s, incarnation %s) out: it starts again as a new one once its lease has lapsed"(
                id, incarnation_);
        }
        foreach (key, ref dial; dials)
            if (dial.pending is link)
            {
                dial.pending = null;
                dial.due = now + dial.backoff;
                dial.backoff = dial.backoff * 2 > maxBackoff ? maxBackoff : dial.backoff * 2;
                if (key == coordinatorKey && link.closeReason == "refused: staleIncarnation")
                {
                    fenced_ = true;
                    error!"cluster: the coordinator refused this node (id %s) as an older start of it: fenced"(id);
                }
                else if (link.closeReason.startsWith("refused: "))
                    warning!"cluster: link to %s %s"(link.address, link.closeReason);
            }

        const peer = link.peer.nodeId;
        if (link.state != Link.State.closed || peer == 0)
            return;
        if (auto current = peer in links)
        {
            if (*current !is link)
                return; // an old link that was replaced
            links.remove(peer);
        }
        else
            return; // never opened
        warning!"cluster: link to node %s at %s closed: %s"(peer, link.peer.address, link.closeReason);
        if (replication !is null)
            replication.peerLost(peer);
        if (auto dial = peer in dials)
            dial.due = now + dial.backoff;
        if (peer == coordinatorId)
        {
            coordinatorId = 0;
            if (auto dial = coordinatorKey in dials)
                dial.due = now + dial.backoff;
            lostCoordinator = peer;
            lostCoordinatorAt = now;
            lostCoordinatorHeard = link.lastHeard;
        }
        takeoverPending.remove(peer);
        if (isCoordinator)
        {
            dropMember(peer);
            noteLostProcess(link);
            idRequests.remove(peer);
            if (takeoverGateways.remove(peer))
                finishTakeoverSessions();
        }
    }

private:
    void sendTakeoverAccepted(Link link)
    {
        auto routes = config.gateway && players !is null ? players.gatewaySessionRoutes() : null;
        link.send(TakeoverAccepted(incarnation, routes));
    }

    void noteLostProcess(Link link)
    {
        import std.algorithm.comparison : max;

        const lastHeard = max(link.lastHeard, promotedAt);
        readyOwnership.remove(link.peer.nodeId);
        authority.lost(link.peer.nodeId, lastHeard);
        directory.lost(link.peer.nodeId, lastHeard + config.leaseMs.msecs + leaseMargin, link.peer.incarnation);
    }

    /// A region's objects handed over for the grant at `epoch` (`RegionHandover`).
    static struct Arrival
    {
        ulong epoch;
        ubyte[] objects;
    }

    static struct ReleaseSent
    {
        ulong epoch;
        immutable(ubyte)[] objects;
    }

    struct SessionChange
    {
        uint account;
        SessionRef session;
        bool release;
        bool held; // granted by an earlier coordinator (`SessionClaim.held`)
    }

    void applySessionChange(SessionChange change)
    {
        if (takeoverGateways.length)
            deferredSessionChanges ~= change;
        else if (!change.release && !change.held && clock() < sessionGrantsFrom)
            newClaimsWaiting ~= change; // `promote`: the sessions already in play are claimed again first
        else if (change.release)
        {
            import std.algorithm.mutation : remove;

            newClaimsWaiting = newClaimsWaiting.remove!(claim =>
                claim.account == change.account && claim.session == change.session);
            act(directory.released(change.account, change.session));
        }
        else if (simulationOwner(change.session.node) == change.session.process)
            act(directory.claim(change.account, change.session));
    }

    void finishTakeoverSessions()
    {
        if (takeoverGateways.length)
            return;
        const changes = deferredSessionChanges;
        deferredSessionChanges = null;
        foreach (change; changes)
            applySessionChange(change);
    }

    /// A session message: claims and releases on the coordinator, grants and evictions on members.
    void session(ushort peer, Link link, MessageType type, const(ubyte)[] payload)
    {
        if (isCoordinator)
        {
            if (type == MessageType.sessionClaim)
            {
                const m = decode!SessionClaim(payload);
                applySessionChange(SessionChange(m.account, SessionRef(peer, m.serial, link.peer.incarnation),
                    held: m.held));
            }
            else if (type == MessageType.sessionReleased)
            {
                const m = decode!SessionReleased(payload);
                applySessionChange(SessionChange(m.account, SessionRef(peer, m.serial, link.peer.incarnation), true));
            }
            return;
        }
        if (!link.peer.coordinator || sessions is null)
            return;
        if (type == MessageType.sessionGrant)
        {
            const m = decode!SessionGrant(payload);
            sessions.sessionGranted(m.account, m.serial);
        }
        else if (type == MessageType.sessionEvict)
        {
            const m = decode!SessionEvict(payload);
            sessions.sessionEvicted(m.account, m.serial);
        }
    }

    /**
     * A release sent again to this coordinator of a region an earlier one left nobody's at its epoch (no next owner
     * yet: `ClusterNode.unownedSince`): its objects wait here for the node granted it next (`handOverAfterWait`).
     * False if it is not one (audit 2026-12-01, cluster finding 2).
     */
    private bool keptForNextOwner(const ref RegionReleased release)
    {
        if (!release.objects.length || !authority.unownedAt(release.region, release.epoch))
            return false;
        if (release.region !in handOverAfterWait)
            handOverAfterWait[release.region] = release.objects.dup;
        return true;
    }

    /**
     * The coordinator passes a released region's objects to the node it was granted to, ahead of the
     * table that grants it, on the same link: the new owner has them before it may simulate the region.
     */
    void handOver(uint region, const(ubyte)[] objects)
    {
        if (objects.length == 0)
            return;
        const target = authority.grantedAfter(region);
        if (!target)
        {
            // Released with no next owner yet (one the authority has not chosen, or may not grant to yet:
            // `RegionAuthority.released`): what it had is kept for whoever is granted the region next.
            handOverAfterWait[region] = objects.dup;
            return;
        }
        const epoch = authority.grantedEpoch(region);
        if (target == id)
            arriving[region] = Arrival(epoch, objects.dup);
        else if (target)
            sendTo(target, RegionHandover(region, epoch, cast(ubyte[]) objects));
    }

    /// The directory's decisions, to the sessions they are about: this node's directly, others' by message.
    void act(const(SessionAction)[] actions)
    {
        foreach (a; actions)
        {
            if (simulationOwner(a.session.node) != a.session.process)
                continue;
            if (a.kind == SessionAction.Kind.evict)
                info!"cluster: account %s logged in again; its session on node %s is ended, and the new one waits for it"(
                    a.account, a.session.node);
            else
                verbose!"cluster: account %s may enter the world on node %s"(a.account, a.session.node);
            if (a.session.node == id)
            {
                if (sessions is null)
                    continue;
                if (a.kind == SessionAction.Kind.grant)
                    sessions.sessionGranted(a.account, a.session.serial);
                else
                    sessions.sessionEvicted(a.account, a.session.serial);
            }
            else if (a.kind == SessionAction.Kind.grant)
                sendTo(a.session.node, SessionGrant(a.account, a.session.serial));
            else
                sendTo(a.session.node, SessionEvict(a.account, a.session.serial));
        }
    }

    /// A replication message from `peer`, to the handler.
    void replicate(ushort peer, MessageType type, const(ubyte)[] payload)
    {
        if (replication is null)
            return;
        switch (type)
        {
        case MessageType.interestUpdate:
            const m = decode!InterestUpdate(payload);
            return replication.interest(peer, m.map, m.added, m.removed);
        case MessageType.replicaCreate:
            const m = decode!ReplicaCreate(payload);
            return replication.replicaCreate(peer, m.map, m.cell, m.guid, m.state, m.ownership);
        case MessageType.replicaValues:
            const m = decode!ReplicaValues(payload);
            return replication.replicaValues(peer, m.map, m.guid, m.slots);
        case MessageType.replicaMove:
            const m = decode!ReplicaMove(payload);
            return replication.replicaMove(peer, m.map, m.guid, m.opcode, m.body_, m.motion);
        case MessageType.replicaRemove:
            const m = decode!ReplicaRemove(payload);
            return replication.replicaRemove(peer, m.map, m.guid);
        default:
            return;
        }
    }

    /**
     * Regions: the coordinator hands out and publishes; every node renews its lease, tells the world
     * what it gained and lost, and answers releases. Ids: members ask for blocks, the coordinator
     * grants them once members have had time to report what they hold.
     */
    void updateOwnership(MonoTime now)
    {
        if (isCoordinator)
            coordinate(now);
        else if (!quorumId && coordinatorId)
            if (auto link = coordinatorId in links)
                if (link.peer.incarnation == regions_.coordinator && coordinatorId == regions_.coordinatorNode)
                    regions_.confirm(link.confirmedAt);

        Region[] gained, lost;
        regions_.refresh(now, gained, lost);
        auto releases = regions_.releases();
        announceRegions(now, gained, lost, releases);
        forgetAnsweredReleases();
        sendReleases(releases);

        if (!isCoordinator && coordinatorId in links)
            foreach (kind; pool_.wanted())
                links[coordinatorId].send(IdRequest(kind, config.idBlock));
        if (quorumId)
            appliedOwnership = regions_.leaseHolds(now) ? regions_.latestVersion : 0;
    }

    /**
     * The coordinator's turn: the directory's and the authority's ticks, regions released with no next owner handed
     * over, a changed table published, the sessions' claims and the id blocks granted once members have reported.
     */
    private void coordinate(MonoTime now)
    {
        act(directory.tick(now));
        authority.tick();
        foreach (region; handOverAfterWait.keys) // released with no next owner: on to the one it has now
        {
            import std.algorithm.searching : canFind;

            if (!authority.regions.canFind!(r => r.id == region))
                handOverAfterWait.remove(region); // merged into another since: its state went cold with it
            else if (authority.grantedAfter(region))
            {
                const bundle = handOverAfterWait[region];
                handOverAfterWait.remove(region);
                handOver(region, bundle);
            }
        }
        if (authority.takeChanged())
        {
            const table = RegionTable(viewCoordinator, authority.version_, authority.regions.dup);
            regions_.take(viewCoordinator, table.version_, table.regions.dup, id);
            foreach (link; links)
                link.send(table);
        }
        if (quorumId)
            regions_.grantUntil(election.validUntil(now));
        if (newClaimsWaiting.length && now >= sessionGrantsFrom)
        {
            auto waiting = newClaimsWaiting;
            newClaimsWaiting = null;
            foreach (change; waiting)
                applySessionChange(change);
        }
        if (now >= idGrantsFrom && ids !is null)
        {
            foreach (peer, requests; idRequests)
                if (auto link = peer in links)
                    foreach (request; requests)
                        link.send(IdGrant(request.kind, ids.take(request.kind, request.count), request.count));
            idRequests = null;
        }
    }

    /// The regions this node gained and lost told to the world (with the objects handed over for this grant); the
    /// creatures of those it releases packed to go with them.
    private void announceRegions(MonoTime now, Region[] gained, Region[] lost, Region[] releases)
    {
        if (onCreatureRelease !is null)
            foreach (ref r; releases)
                if (r.creature.spawn && r.id !in leaving && regions_.leaseHolds(now))
                    leaving[r.id] = onCreatureRelease(r);
        if (gained.length || lost.length)
        {
            info!"cluster: regions gained %s, lost %s; this node owns %s"(regionIds(gained), regionIds(lost),
                regionIds(regions_.ownedRegions));
            const(ubyte)[][uint] arrived;
            foreach (ref r; gained)
                if (auto came = r.id in arriving)
                {
                    // Objects handed over for an earlier grant of the region (one not gained then, the lease
                    // having lapsed, and granted to another node since) are older than what that node made of
                    // it: they would bring back creatures killed and loot taken since. Its state comes cold.
                    if (came.epoch == r.epoch)
                        arrived[r.id] = came.objects;
                    else
                        warning!"cluster: region %s's objects were handed over for its grant %s, not this one (%s): it loads afresh"(
                            r.id, came.epoch, r.epoch);
                    arriving.remove(r.id);
                }
            if (onOwnership !is null)
                onOwnership(gained, lost, arrived, leaving);
        }
    }

    /**
     * Whether a region released at `epoch` is still nobody's since (no next owner yet, `RegionAuthority.released`):
     * its objects wait in the coordinator's memory alone for the node granted it next (`handOverAfterWait`). The
     * node that released it keeps them too, and sends them to a coordinator that takes over (audit 2026-12-01,
     * cluster finding 2).
     */
    private static bool unownedSince(const ref Region r, ulong epoch)
    {
        return r.state == RegionState.unowned && r.owner == 0 && r.epoch == epoch;
    }

    /// Releases sent to a coordinator are kept until a table shows the region no longer waiting on this node.
    private void forgetAnsweredReleases()
    {
        // A release goes to a coordinator that may die before taking it, and the one after asks again: what went
        // with it is kept until a table shows the region no longer waiting on this node at that epoch.
        foreach (region; releasesSent.keys)
        {
            const sent = releasesSent[region];
            bool waiting;
            foreach (ref r; regions_.latestTable)
                waiting |= r.id == region && r.epoch == sent.epoch && ((r.owner == id && r.state == RegionState.revoking)
                    || unownedSince(r, sent.epoch));
            if (!waiting)
                releasesSent.remove(region);
        }
    }

    /// Each region this node releases goes to the coordinator (or is handed over, on the coordinator), once this
    /// node's writes up to the release are in.
    private void sendReleases(Region[] releases)
    {
        foreach (ref r; releases)
        {
            // The next owner reads from the database what was saved of the region: not before this node's writes
            // up to the release are in, or it could load state older than what this node wrote (a departure
            // waits the same way). The loop goes on meanwhile.
            if (writeMark !is null)
            {
                const mark = releaseMarks.require(r.id, writeMark());
                if (!writtenThrough(mark))
                    continue;
                releaseMarks.remove(r.id);
            }
            auto objects = leaving.get(r.id, null);
            if (objects is null)
                if (const sent = r.id in releasesSent)
                    if (sent.epoch == r.epoch)
                        objects = cast(ubyte[]) sent.objects;
            if (isCoordinator)
            {
                if (authority.released(id, r.id, r.epoch))
                    handOver(r.id, objects);
            }
            else if (auto link = coordinatorId in links)
            {
                link.send(RegionReleased(r.id, r.epoch, objects));
                info!"cluster: region %s released to coordinator node %s at epoch %s (%s object bytes)"(r.id,
                    coordinatorId, r.epoch, objects.length);
                releasesSent[r.id] = ReleaseSent(r.epoch, objects.idup);
            }
            else
                continue; // sent once the coordinator is back
            leaving.remove(r.id);
            regions_.releaseDone(r);
        }
    }

    /// Region ids for the log; with where they are, when there are only a few.
    static string regionIds(const(Region)[] list)
    {
        import std.algorithm.iteration : map;
        import std.algorithm.sorting : sort;
        import std.array : array, join;
        import std.format : format;

        auto sorted = list.dup;
        sorted.sort!((a, b) => a.id < b.id);
        if (sorted.length > 8)
            return "[" ~ sorted.map!(r => format!"%s"(r.id)).join(", ") ~ "]";
        return "[" ~ sorted.map!(r => format!"%s (map %s, cells x %s..%s, y %s..%s)"(r.id, r.map, r.rect.x0,
            r.rect.x1 - 1, r.rect.y0, r.rect.y1 - 1)).join(", ") ~ "]";
    }

    @property ViewMember self() const
    {
        return ViewMember(id, incarnation, config.advertised, isCoordinator);
    }

    Link makeLink(bool dialed, string address, ushort expected)
    {
        auto hello = own;
        hello.expected = expected;
        return new Link(this, clock, hello, dialed, address, config.heartbeatMs.msecs, config.failureTimeoutMs.msecs, config.key);
    }

    const(ViewMember)* find(ushort node) const
    {
        foreach (ref m; members)
            if (m.nodeId == node)
                return &m;
        return null;
    }

    // Coordinator: the view changes, and every member hears of it.

    void setMember(ViewMember member)
    {
        foreach (ref m; members)
            if (m.nodeId == member.nodeId)
            {
                if (m == member)
                    return publish(); // the same process reconnected: it needs the view again
                m = member;
                return changed();
            }
        members ~= member;
        changed();
    }

    void dropMember(ushort node)
    {
        import std.algorithm.mutation : remove;

        const before = members.length;
        members = members.remove!(m => m.nodeId == node);
        if (members.length != before)
            changed();
    }

    void changed()
    {
        ++viewVersion;
        info!"cluster: view %s: %s"(viewVersion, memberList());
        publish();
    }

    void publish()
    {
        const view = View(viewCoordinator, viewVersion, members);
        foreach (link; links)
            link.send(view);
    }

    // Members: a newer view, and the links it calls for.

    void takeView(View view, ushort from = 0)
    {
        // The same coordinator: its incarnation on the same node (two nodes started at once share an incarnation).
        if (view.coordinatorIncarnation == viewCoordinator && from == viewCoordinatorNode
            && view.version_ <= viewVersion)
            return;
        viewCoordinator = view.coordinatorIncarnation;
        viewCoordinatorNode = from;
        viewVersion = view.version_;
        members = view.members;
        info!"cluster: view %s: %s"(viewVersion, memberList());

        // Links to nodes gone from the view, or to an incarnation it no longer lists, close.
        foreach (peer, link; links)
        {
            if (link.peer.coordinator)
                continue;
            if (quorumId && (election !is null || config.voter(peer) !is null))
                continue;
            const member = find(peer);
            if (member is null || member.incarnation != link.peer.incarnation)
                link.close("no longer in the view");
        }
        // Peers with a higher id are dialed; dials to nodes that left are dropped.
        const now = clock();
        foreach (ref m; members)
            if (!m.coordinator && m.nodeId > id && (!quorumId || (election is null && config.voter(m.nodeId) is null)))
            {
                auto dial = &dials.require(m.nodeId, Dial(m.address, m.nodeId, now));
                dial.address = m.address;
            }
        ushort[] gone;
        foreach (key, ref dial; dials)
            if (key != coordinatorKey && (!quorumId || config.voter(key) is null) && find(key) is null)
                gone ~= key;
        foreach (key; gone)
            dials.remove(key);
    }

    string memberList() const
    {
        import std.algorithm.iteration : map;
        import std.array : join;
        import std.conv : to;

        return members.map!(m => m.nodeId.to!string ~ (m.coordinator ? " (coordinator)" : "") ~ " at " ~ m.address)
            .join(", ");
    }
}
