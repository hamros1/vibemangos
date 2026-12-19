/**
 * The cluster node's scenario tests (`dmangos.cluster.node`), and the in-memory cluster they run on
 * (`TestCluster`): nodes wired back to back with one clock.
 */
module dmangos.cluster.nodetests;

version (unittest):

import dmangos.cluster.node;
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

version (unittest)
{
    import dmangos.cluster.config : ClusterConfig;

    /// Nodes wired back to back in memory, with one clock.
    package(dmangos) final class TestCluster
    {
        MonoTime now;
        this() { now = MonoTime.currTime; }
        ClusterNode[string] listening;      // by advertised address
        bool[string] down;                  // addresses that refuse connections
        bool[ClusterNode] isolated;         // nodes cut off from the network: their bytes are lost
        bool[uint] cutLinks;               // a direct link can fail while both nodes still reach the coordinator
        static struct Wire { Link a, b; ClusterNode from, to; }
        Wire[] wires;

        ClusterNode add(ushort id, ushort port, ulong incarnation = 1, CoordinatorSetup setup = CoordinatorSetup.init,
            bool standby = false, bool gateway = false, ushort coordinatorPort = 9000,
            void delegate(ref ClusterConfig) customize = null)
        {
            import std.format : format;

            ClusterConfig c;
            c.nodeId = id;
            c.listenPort = port;
            c.coordinator = format!"127.0.0.1:%s"(coordinatorPort);
            c.standby = standby;
            c.gateway = gateway;
            c.clientAddress = format!"127.0.0.1:%s"(8000 + id);
            if (customize !is null)
                customize(c);
            ClusterNode node;
            node = new ClusterNode(c, incarnation, () => now, (h, p, s) => dial(node, h, p, s), null, setup);
            listening[c.advertised] = node;
            down.remove(c.advertised);
            return node;
        }

        void dial(ClusterNode from, string host, ushort port, NetSession session)
        {
            import std.format : format;

            auto link = cast(Link) session;
            const address = format!"%s:%s"(host, port);
            auto target = listening.get(address, null);
            if (target is null || address in down || from in isolated || target in isolated
                || linkKey(from, target) in cutLinks)
            {
                link.disconnected();
                return;
            }
            wires ~= Wire(link, cast(Link) target.accept("peer"), from, target);
        }

        private static uint linkKey(ClusterNode a, ClusterNode b)
        {
            return a.id < b.id ? (uint(a.id) << 16) | b.id : (uint(b.id) << 16) | a.id;
        }

        void cut(ClusterNode a, ClusterNode b)
        {
            cutLinks[linkKey(a, b)] = true;
            if (auto link = a.linkTo(b.id))
                link.close("test direct link failure");
            pump();
        }

        void restore(ClusterNode a, ClusterNode b)
        {
            cutLinks.remove(linkKey(a, b));
        }

        /// Moves bytes until nothing moves, then closes what wants closing (as the server does).
        void pump()
        {
            foreach (_; 0 .. 50)
            {
                bool moved;
                foreach (w; wires)
                {
                    if (w.from in isolated || w.to in isolated)
                    {
                        w.a.takeOutput();
                        w.b.takeOutput();
                        continue;
                    }
                    moved |= carry(w.a, w.b);
                    moved |= carry(w.b, w.a);
                }
                if (!moved)
                    break;
            }
            Wire[] kept;
            foreach (w; wires)
                if (w.a.wantsClose || w.b.wantsClose)
                {
                    carry(w.a, w.b);
                    carry(w.b, w.a);
                    w.a.disconnected();
                    w.b.disconnected();
                }
                else
                    kept ~= w;
            wires = kept;
        }

        static bool carry(Link from, Link to)
        {
            const bytes = from.takeOutput().dup;
            if (bytes.length == 0)
                return false;
            if (!to.wantsClose)
                to.receive(bytes);
            return true;
        }

        /// `ms` of time in 50 ms ticks of every node.
        void run(int ms, ClusterNode[] nodes...)
        {
            for (int t = 0; t < ms; t += 50)
            {
                now += 50.msecs;
                foreach (node; nodes)
                    node.tick();
                pump();
            }
        }

        /// A node's process dies: its links break, and its address refuses connections.
        void kill(ClusterNode node)
        {
            Wire[] kept;
            foreach (w; wires)
                if (w.from is node || w.to is node)
                {
                    w.a.disconnected();
                    w.b.disconnected();
                }
                else
                    kept ~= w;
            wires = kept;
            down[node.config.advertised] = true;
        }
    }

    private ushort[] ids(const ClusterNode node)
    {
        import std.algorithm.iteration : map;
        import std.algorithm.sorting : sort;
        import std.array : array;

        ushort[] found = node.view.map!(m => cast(ushort) m.nodeId).array;
        return found.sort.release;
    }
}

/// Joining: everyone gets the same view, and the members link to each other.
unittest
{
    auto cluster = new TestCluster;
    auto coordinator = cluster.add(1, 9000);
    auto b = cluster.add(2, 9001), c = cluster.add(3, 9002);
    assert(coordinator.isCoordinator && !b.isCoordinator);

    cluster.run(500, coordinator, b, c);
    foreach (node; [coordinator, b, c])
        assert(ids(node) == [1, 2, 3] && node.version_ == coordinator.version_);
    assert(b.linkTo(1) !is null && b.linkTo(3) !is null && c.linkTo(2) !is null && coordinator.linkTo(3) !is null);
    assert(b.linkTo(3).dialed && !c.linkTo(2).dialed, "the lower id dials");

    // Heartbeats measure round trips (zero here: the clock does not move within a tick).
    cluster.run(1000, coordinator, b, c);
    assert(b.linkTo(3).roundTrip == Duration.zero && b.describe().length == 3);
}

/// Failure: a dead node leaves the view; it comes back with a new incarnation and is let in again.
unittest
{
    auto cluster = new TestCluster;
    auto coordinator = cluster.add(1, 9000);
    auto b = cluster.add(2, 9001), c = cluster.add(3, 9002);
    cluster.run(500, coordinator, b, c);
    const before = coordinator.version_;

    cluster.kill(c);
    cluster.run(100, coordinator, b);
    assert(ids(coordinator) == [1, 2] && ids(b) == [1, 2] && coordinator.version_ == before + 1);
    assert(b.linkTo(3) is null);

    auto c2 = cluster.add(3, 9002, 2);
    cluster.run(6000, coordinator, b, c2); // b's dial to node 3 is backing off
    assert(ids(coordinator) == [1, 2, 3] && ids(b) == [1, 2, 3]);
    assert(b.linkTo(3) !is null && b.linkTo(3).peer.incarnation == 2);
}

/// Silence: a link that hears nothing for the failure timeout closes, though the connection stays.
unittest
{
    auto cluster = new TestCluster;
    auto coordinator = cluster.add(1, 9000);
    auto b = cluster.add(2, 9001);
    cluster.run(500, coordinator, b);
    assert(ids(coordinator) == [1, 2]);

    // Node 2 hangs: it neither ticks nor answers, but its socket is open.
    cluster.run(3100, coordinator);
    assert(ids(coordinator) == [1], "dropped after three seconds of silence");
}

/// Fencing: an older start of a node is refused, and knows it.
unittest
{
    auto cluster = new TestCluster;
    auto coordinator = cluster.add(1, 9000);
    auto fresh = cluster.add(2, 9001, 20);
    cluster.run(500, coordinator, fresh);
    assert(coordinator.view[1].incarnation == 20);

    // The old process (incarnation 10) wakes up and dials the coordinator.
    auto stale = cluster.add(2, 9001, 10);
    cluster.run(500, coordinator, stale);
    assert(stale.fenced && coordinator.view[1].incarnation == 20);
    assert(stale.describe()[0].length > 0);

    // A newer start replaces a live one: what the old one had here goes (audit 2026-12-01, cluster finding 9).
    import std.typecons : BlackHole;

    static final class Losses : BlackHole!ReplicationHandler
    {
        ushort[] lost;
        override void peerLost(ushort peer) { lost ~= peer; }
    }
    auto losses = new Losses;
    coordinator.replication = losses;
    auto newer = cluster.add(2, 9001, 30);
    cluster.run(500, coordinator, newer, fresh);
    assert(coordinator.view[1].incarnation == 30 && coordinator.linkTo(2).peer.incarnation == 30);
    assert(losses.lost == [2], "the old start's replicas and players went");
}

/// Sequences: a frame delivered twice is applied once, also across a reconnect to the same incarnation.
unittest
{
    auto cluster = new TestCluster;
    auto coordinator = cluster.add(1, 9000);
    auto b = cluster.add(2, 9001);
    cluster.run(1000, coordinator, b);

    auto link = coordinator.linkTo(2);
    auto peerLink = b.linkTo(1);
    link.send(Heartbeat(1, 0, 0, 0, 0, 0));
    const frame = link.takeOutput().dup;
    peerLink.receive(frame);
    peerLink.receive(frame);
    assert(peerLink.duplicates == 1);

    // The connection breaks; on the new link the numbers go on, so the old frame is still a duplicate.
    cluster.kill(b);
    cluster.listening.remove("127.0.0.1:9001");
    cluster.listening["127.0.0.1:9001"] = b;
    cluster.down.remove("127.0.0.1:9001");
    cluster.run(1000, coordinator, b);
    auto again = b.linkTo(1);
    assert(again !is null && again !is peerLink);
    again.receive(frame);
    assert(again.duplicates == 2);

    // Rubbish closes the link.
    ubyte[16] junk = 0xFF;
    again.receive(junk[]);
    assert(again.wantsClose && again.closeReason.length > 0);
}

version (unittest)
{
    /// The coordinator's counters, as the world server keeps them.
    package(dmangos) final class TestCounters : IdCounters
    {
        uint[IdKind.max + 1] next = [10, 100, 1000, 5, 1, 1];

        uint take(IdKind kind, uint count)
        {
            const first = next[kind];
            next[kind] += count;
            return first;
        }

        void raise(IdKind kind, uint atLeast)
        {
            if (next[kind] < atLeast)
                next[kind] = atLeast;
        }
    }

    /// The node owning cell (x, y) of map 0 in its own view; 0 if none or more than one.
    private ushort ownerSeen(ClusterNode[] nodes, int x, int y)
    {
        import dmangos.grid : cellKey;

        ushort owner;
        foreach (node; nodes)
            if (node.regions.ownsCell(0, cellKey(x, y)))
            {
                if (owner)
                    return 0;
                owner = node.id;
            }
        return owner;
    }
}

/// Regions: granted after a lease, handed over on join, taken back from a hung node only after its lease.
unittest
{
    import dmangos.grid : cellKey;

    CellCosts costs;
    foreach (x; -40 .. 40)
        costs[0][cellKey(x, x % 7)] = 10;
    auto regions = partition([0u], costs, 8);
    ulong[uint] cost;
    foreach (r; regions)
        cost[r.id] = costOf(costs, r.map, r.rect);
    auto counters = new TestCounters;

    auto cluster = new TestCluster;
    auto coordinator = cluster.add(1, 9000, 1, CoordinatorSetup(regions, cost, counters));
    auto b = cluster.add(2, 9001);
    string[] events;
    b.onOwnership = (const(Region)[] gained, const(Region)[] lost, const(ubyte)[][uint], ref ubyte[][uint]) {
        import std.format : format;

        events ~= format!"+%s -%s"(gained.length, lost.length);
    };
    // Every node hands a region's "objects" to its next owner: [region id, the old owner].
    const(ubyte)[][uint][ushort] received;
    void handsOver(ClusterNode node)
    {
        node.onOwnership = (const(Region)[] gained, const(Region)[] lost, const(ubyte)[][uint] arriving,
            ref ubyte[][uint] leaving) {
            foreach (ref r; lost)
                if (r.next)
                    leaving[r.id] = [cast(ubyte) r.id, cast(ubyte) node.id];
            foreach (id, objects; arriving)
                received[node.id][id] = objects;
            if (node is b)
                events ~= "handover";
        };
    }
    handsOver(coordinator);

    // Within the first lease nothing is anyone's.
    cluster.run(4000, coordinator, b);
    assert(ownerSeen([coordinator, b], 0, 0) == 0 && coordinator.regions.ownedRegions.length == 0);

    // Then all eight are dealt out, every cell to exactly one node.
    cluster.run(2000, coordinator, b);
    assert(coordinator.regions.ownedRegions.length + b.regions.ownedRegions.length == 8);
    assert(b.regions.ownedRegions.length >= 3 && coordinator.regions.ownedRegions.length >= 3);
    foreach (x; [-40, -20, 0, 20, 39])
        assert(ownerSeen([coordinator, b], x, x % 7) != 0);
    assert(events.length == 1);

    // A third node joins: regions move to it, each released before it is granted, with its objects.
    handsOver(b);
    auto c = cluster.add(3, 9002);
    handsOver(c);
    cluster.run(2000, coordinator, b, c);
    assert(c.regions.ownedRegions.length >= 1);
    foreach (ref r; c.regions.ownedRegions)
    {
        const bundle = received.get(3, null).get(r.id, null);
        assert(bundle.length == 2 && bundle[0] == r.id && (bundle[1] == 1 || bundle[1] == 2),
            "the old owner's objects came ahead of the grant");
    }
    assert(coordinator.regions.ownedRegions.length + b.regions.ownedRegions.length
        + c.regions.ownedRegions.length == 8);
    foreach (x; [-40, -20, 0, 20, 39])
        assert(ownerSeen([coordinator, b, c], x, x % 7) != 0);

    // Node 3 is cut off. Its lease runs out before anyone else may take its regions, and on no tick
    // does any cell have two owners (each node judged by its own view and clock).
    const before = c.regions.ownedRegions.length;
    cluster.isolated[c] = true;
    void runChecked(int ms)
    {
        import dmangos.grid : cellKey;

        foreach (_; 0 .. ms / 50)
        {
            cluster.run(50, coordinator, b, c);
            foreach (x; -40 .. 40)
            {
                size_t owners;
                foreach (node; [coordinator, b, c])
                    owners += node.regions.ownsCell(0, cellKey(x, x % 7));
                assert(owners <= 1, "two nodes own one cell");
            }
        }
    }
    runChecked(4000);
    assert(coordinator.version_ > 3, "the coordinator dropped it after the failure timeout");
    assert(c.regions.ownedRegions.length == before, "4 s in, its 5 s lease still holds");
    assert(coordinator.regions.ownedRegions.length + b.regions.ownedRegions.length == 8 - before,
        "so nobody else has its regions yet");
    runChecked(2000);
    assert(c.regions.ownedRegions.length == 0, "the lease has run out: it stopped by itself");
    assert(coordinator.regions.ownedRegions.length + b.regions.ownedRegions.length == 8,
        "and its regions went to the others after the lease and margin");
    foreach (x; [-40, -20, 0, 20, 39])
        assert(ownerSeen([coordinator, b, c], x, x % 7) != 0);

    // Ids: b asked for blocks and got them once the coordinator had waited for reports.
    uint id1, id2;
    assert(b.pool.take(IdKind.item, id1) && b.pool.take(IdKind.item, id2) && id2 == id1 + 1);
    assert(id1 >= 100 && counters.next[IdKind.item] >= id1 + 1000, "the coordinator never hands it out again");
}

version (unittest)
{
    /// Records what the coordinator decides about this node's sessions.
    private final class TestSessions : SessionHandler
    {
        string[] events;
        void sessionGranted(uint account, ulong serial)
        {
            import std.format : format;

            events ~= format!"grant %s/%s"(account, serial);
        }
        void sessionEvicted(uint account, ulong serial)
        {
            import std.format : format;

            events ~= format!"evict %s/%s"(account, serial);
        }
        void claimAll() {}
    }
}

/// One login per account across nodes: a second login evicts the first, and plays only once it released.
unittest
{
    auto cluster = new TestCluster;
    auto coordinator = cluster.add(1, 9000);
    auto b = cluster.add(2, 9001);
    auto here = new TestSessions, there = new TestSessions;
    coordinator.sessions = here;
    b.sessions = there;
    cluster.run(500, coordinator, b);

    b.claimSession(7, 100);
    cluster.run(100, coordinator, b);
    assert(there.events == ["grant 7/100"]);

    // The account logs in on the coordinator: b's session is evicted, the new one waits.
    coordinator.claimSession(7, 5);
    cluster.run(100, coordinator, b);
    assert(there.events == ["grant 7/100", "evict 7/100"] && here.events.length == 0);

    // b's session ends, its character saved: the coordinator's may play.
    b.releaseSession(7, 100);
    cluster.run(100, coordinator, b);
    assert(here.events == ["grant 7/5"]);

    // b logs it in again and is cut off before it can release: the account is freed after b's lease.
    coordinator.releaseSession(7, 5);
    b.claimSession(7, 101);
    cluster.run(100, coordinator, b);
    assert(there.events[$ - 1] == "grant 7/101");
    cluster.isolated[b] = true;
    coordinator.claimSession(7, 6);
    cluster.run(4000, coordinator, b);
    assert(here.events[$ - 1] == "grant 7/5", "not yet: b's lease may still hold");
    cluster.run(2000, coordinator, b);
    assert(here.events[$ - 1] == "grant 7/6");
}

/**
 * Phase 7: the coordinator dies; the standby takes over with the table it had, the other member
 * follows it, and nobody's lease lapses: every region stays where it was, and the dead
 * coordinator's regions are dealt out once its lease is surely over.
 */
unittest
{
    import dmangos.grid : cellKey;

    CellCosts costs;
    foreach (x; -40 .. 40)
        costs[0][cellKey(x, x % 7)] = 10;
    auto regions = partition([0u], costs, 8);
    ulong[uint] cost;
    foreach (r; regions)
        cost[r.id] = costOf(costs, r.map, r.rect);

    auto cluster = new TestCluster;
    auto coordinator = cluster.add(1, 9000, 1, CoordinatorSetup(regions.dup, cost.dup, new TestCounters));
    auto standbyCounters = new TestCounters;
    auto standby = cluster.add(2, 9001, 1, CoordinatorSetup(regions.dup, cost.dup, standbyCounters), standby: true);
    auto member = cluster.add(3, 9002);
    bool promoted;
    standby.onPromoted = () { promoted = true; };
    cluster.run(8000, coordinator, standby, member);
    assert(!standby.isCoordinator && standby.regions.ownedRegions.length && member.regions.ownedRegions.length);
    const standbyHad = standby.regions.ownedRegions.length, memberHad = member.regions.ownedRegions.length;
    const coordinatorHad = coordinator.regions.ownedRegions.length;
    assert(standbyHad + memberHad + coordinatorHad == 8);

    // The coordinator's process dies. Within the failure timeout and the grace the standby takes over;
    // the member follows; their leases hold the whole time, and they keep what they had.
    cluster.kill(coordinator);
    foreach (_; 0 .. 120) // 6 seconds, longer than a lease
    {
        cluster.run(50, standby, member);
        assert(standby.regions.leaseHolds(cluster.now) && member.regions.leaseHolds(cluster.now),
            "no lease lapses while the standby takes over");
        assert(standby.regions.ownedRegions.length >= standbyHad && member.regions.ownedRegions.length >= memberHad);
    }
    assert(standby.isCoordinator && promoted && !member.isCoordinator);
    assert(member.linkTo(2).peer.coordinator, "the member takes the standby as its coordinator");
    assert(ids(standby) == [2, 3] && ids(member) == [2, 3]);

    // Once the old coordinator's lease is surely over, its regions are dealt out again.
    cluster.run(4000, standby, member);
    assert(standby.regions.ownedRegions.length + member.regions.ownedRegions.length == 8);
    foreach (x; [-40, -20, 0, 20, 39])
        assert(ownerSeen([standby, member], x, x % 7) != 0);

    // Ids: the member's blocks now come from the new coordinator's counters (items start at 100 there).
    uint taken;
    assert(member.pool.take(IdKind.item, taken), "a block came from the new coordinator");
    assert(taken >= 100 && taken < standbyCounters.next[IdKind.item]);
}

/**
 * A standby of its own incarnation takes over: its first table replaces the old coordinator's, and with it the
 * old lease. The member's lease holds even between that table's arrival and its next tick, when the world server
 * fences out (unsaved) the players it simulates for a gateway if it does not (docs/CLUSTER.md, "The single standby
 * coordinator").
 */
unittest
{
    import dmangos.grid : cellKey;

    CellCosts costs;
    foreach (x; -40 .. 40)
        costs[0][cellKey(x, x % 7)] = 10;
    auto regions = partition([0u], costs, 8);
    ulong[uint] cost;
    foreach (r; regions)
        cost[r.id] = costOf(costs, r.map, r.rect);

    auto cluster = new TestCluster;
    auto coordinator = cluster.add(1, 9000, 1, CoordinatorSetup(regions.dup, cost.dup, new TestCounters));
    auto standby = cluster.add(2, 9001, 2, CoordinatorSetup(regions.dup, cost.dup, new TestCounters), standby: true);
    auto member = cluster.add(3, 9002);
    cluster.run(8000, coordinator, standby, member);
    assert(member.regions.coordinator == 1 && member.regions.ownedRegions.length);

    cluster.kill(coordinator);
    foreach (_; 0 .. 120)
    {
        cluster.run(50, standby, member); // each step ends with what arrived, before the nodes' next tick
        assert(member.regions.leaseHolds(cluster.now), "the member's lease holds as the new table comes");
    }
    assert(standby.isCoordinator && member.regions.coordinator == 2, "the member took the standby's table");
}


// A service is a region of a map of its own (docs/SERVICES.md): dealt to one node, and moved, after the
// lease, off a node that was lost; never on two at once.
unittest
{
    import dmangos.cluster.services : isServiceMap, serviceMap, ServiceKind, serviceRegions;
    import dmangos.grid : cellKey;

    CellCosts costs;
    foreach (x; -40 .. 40)
        costs[0][cellKey(x, x % 7)] = 10;
    auto regions = partition([0u], costs, 4);
    ulong[uint] cost;
    foreach (r; regions)
        cost[r.id] = costOf(costs, r.map, r.rect);
    uint next;
    foreach (r; regions)
        next = r.id >= next ? r.id + 1 : next;
    foreach (r; serviceRegions([ServiceKind.example], next))
    {
        regions ~= r;
        cost[r.id] = 1;
    }

    auto cluster = new TestCluster;
    auto coordinator = cluster.add(1, 9000, 1, CoordinatorSetup(regions.dup, cost.dup, new TestCounters));
    auto b = cluster.add(2, 9001), c = cluster.add(3, 9002);
    ushort[] hosts(ClusterNode[] nodes...)
    {
        ushort[] found;
        foreach (node; nodes)
            foreach (ref r; node.regions.ownedRegions)
                if (r.map == serviceMap(ServiceKind.example))
                    found ~= node.id;
        return found;
    }
    cluster.run(8000, coordinator, b, c);
    const first = hosts(coordinator, b, c);
    assert(first.length == 1, "one node hosts the service");
    assert(coordinator.regions.ownerAt(serviceMap(ServiceKind.example), 0) == first[0], "and every node knows which");

    // Its host (a member, as the dealing falls) is cut off: after its lease the service is another
    // node's, and on no tick has it two hosts.
    assert(first[0] != 1, "dealt to a member");
    auto lostNode = first[0] == 2 ? b : c;
    cluster.isolated[lostNode] = true;
    foreach (_; 0 .. 140)
    {
        cluster.run(50, coordinator, b, c);
        assert(hosts(coordinator, b, c).length <= 1, "two hosts of one service");
    }
    const now = hosts(coordinator, b, c);
    assert(now.length == 1 && now[0] != first[0], "moved off the lost node");
}

// A gateway (docs/SERVICES.md): no regions are dealt to it, and clients are sent to it.
unittest
{
    import dmangos.grid : cellKey;

    CellCosts costs;
    foreach (x; -40 .. 40)
        costs[0][cellKey(x, x % 7)] = 10;
    auto regions = partition([0u], costs, 4);
    ulong[uint] cost;
    foreach (r; regions)
        cost[r.id] = costOf(costs, r.map, r.rect);
    auto cluster = new TestCluster;
    auto coordinator = cluster.add(1, 9000, 1, CoordinatorSetup(regions.dup, cost.dup, new TestCounters));
    auto member = cluster.add(2, 9001);
    auto gateway = cluster.add(3, 9002, 1, CoordinatorSetup.init, gateway: true);
    cluster.run(8000, coordinator, member, gateway);
    assert(gateway.regions.ownedRegions.length == 0, "a gateway simulates nothing");
    assert(coordinator.regions.ownedRegions.length + member.regions.ownedRegions.length == 4);
    assert(coordinator.leastBusyClientAddress() == "127.0.0.1:8003", "clients go to the gateway");
}

version (unittest)
private final class GatewayCluster
{
    import dmangos.world.cluster.bridge : ClusterBridge;
    import dmangos.world.core.context : clusterBridgeServices;
    import dmangos.world.core.config : WorldConfig;
    import dmangos.world.cluster.fencing : FencedDatabase;
    import dmangos.world.tests.testclient : MemoryWorldDatabase, WorldContext, newCreationContext, newDatabase;

    TestCluster cluster;
    ClusterNode coordinator, gateway, owner;
    MemoryWorldDatabase db;
    WorldContext[ushort] worlds;
    ClusterBridge[ushort] bridges;

    this()
    {
        cluster = new TestCluster;
        coordinator = cluster.add(1, 9000, 1, CoordinatorSetup([
            Region(1, 0, CellRect(-256, -256, 0, 256), 3, 10, RegionState.granted),
            Region(2, 0, CellRect(0, -256, 256, 256), 1, 11, RegionState.granted)],
            [1u: 10UL, 2u: 10UL], new TestCounters));
        gateway = cluster.add(2, 9001, 1, CoordinatorSetup.init, gateway: true);
        owner = cluster.add(3, 9002);
        db = newDatabase();
        foreach (node; [coordinator, gateway, owner])
            connect(node);
    }

    private void connect(ClusterNode bound)
    {
        auto world = newCreationContext(db, (ref WorldConfig settings) { settings.cluster.gateway = bound.config.gateway; });
        world.clock = () => cluster.now;
        world.nodeId = bound.id;
        world.cluster.ownsCell = (uint map, ulong cell) => bound.regions.ownsCell(map, cell);
        world.database = new FencedDatabase(db, () => bound.regions.leaseHolds(cluster.now));
        bound.onOwnership = &world.recovery.regionsChanged;
        auto bridge = new ClusterBridge(bound, clusterBridgeServices(world), 5000);
        bound.sessions = world.sessions;
        bound.players = bridge;
        bound.replication = bridge;
        world.replicator = bridge;
        world.playerRelay = bridge;
        world.cluster.releaseSession = &bound.releaseSession;
        worlds[bound.id] = world;
        bridges[bound.id] = bridge;
    }

    void ticks(int ms, ClusterNode[] active...)
    {
        if (!active.length)
            active = [coordinator, gateway, owner];
        foreach (_; 0 .. ms / 50)
        {
            cluster.run(50, active);
            foreach (n; active)
            {
                worlds[n.id].update(cluster.now);
                bridges[n.id].tick();
            }
            cluster.pump();
        }
    }
}

// A gateway keeps its client's socket through a direct-link fault and a separately verified owner crash.
unittest
{
    import std.algorithm.searching : canFind;
    import dmangos.world.character : Character;
    import dmangos.grid : cellKeyAt;
    import dmangos.world.objects.movement : Position;
    import dmangos.protocol.opcodes : Opcode;
    import dmangos.world.session.packets : ClientPing;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.session : WorldState;
    import dmangos.world.tests.testclient;

    enum uint guid = 7;
    with (new GatewayCluster)
    {
        ticks(8000);
        const at = Position(-8949.95f, -132.49f, 83.53f, 1.97f);
        const cell = cellKeyAt(at.x, at.y);
        assert(gateway.regions.ownerAt(0, cell) == owner.id);
        auto client = loggedIn(worlds[gateway.id], db, guid, "Anduin", at);
        const account = db.loadable[guid].account;
        gateway.claimSession(account, 1);
        ticks(150);
        auto originalSocket = client.session;
        worlds[gateway.id].cluster.regionOwnerAround = (uint map, Position p, float radius) =>
            radius == 0 ? gateway.regions.ownerAt(map, cellKeyAt(p.x, p.y)) : ushort.init;
        originalSocket.update(1100.msecs);
        ticks(300);
        auto simulated = cast(Character) worlds[owner.id].onlinePlayer(guid);
        assert(simulated !is null && originalSocket.worldState == WorldState.elsewhere && originalSocket.owner == owner.id);
        client.read();

        cluster.cut(gateway, owner);
        simulated.deliver(Opcode.SMSG_NOTIFICATION, cast(const(ubyte)[]) "Buffered during the link outage.\0");
        ticks(6500);
        assert(coordinator.simulationOwner(owner.id).node == owner.id && originalSocket.owner == owner.id);
        assert(!originalSocket.wantsClose && worlds[owner.id].onlinePlayer(guid) is simulated);
        client.write(Opcode.CMSG_PING, ClientPing(7, 0));
        assert(opcodesOf(client.read()).canFind(Opcode.SMSG_PONG), "the gateway answers while the owner link is down");
        cluster.restore(gateway, owner);
        ticks(8000);
        assert(gateway.linkTo(owner.id) !is null && worlds[owner.id].onlinePlayer(guid) is simulated);
        auto resumed = opcodesOf(client.read());
        assert(resumed.canFind(Opcode.SMSG_NOTIFICATION) && !resumed.canFind(Opcode.SMSG_NEW_WORLD));

        // A subsequent handoff goes through the gateway too. The directory's crash proof must follow it.
        worlds[owner.id].cluster.regionOwnerAround = (uint, Position, float) => coordinator.id;
        ticks(1800);
        assert(originalSocket.owner == coordinator.id && worlds[owner.id].onlinePlayer(guid) is null);
        worlds[owner.id].cluster.regionOwnerAround = null;
        worlds[coordinator.id].cluster.regionOwnerAround = (uint, Position, float) => owner.id;
        ticks(11500);
        worlds[coordinator.id].cluster.regionOwnerAround = null;
        simulated = cast(Character) worlds[owner.id].onlinePlayer(guid);
        assert(simulated !is null && originalSocket.owner == owner.id
            && worlds[coordinator.id].onlinePlayer(guid) is null);

        auto oldPlayer = cast(PlayerState) simulated.state;
        oldPlayer.movement.position.x += 5;
        ticks(15500);
        const checkpoint = db.progressSaves[$ - 1].position;
        assert(checkpoint.x == at.x + 5, "gateway-hosted players periodically checkpoint");
        db.loadable[guid].position = checkpoint; // the in-memory database records writes separately from reads
        oldPlayer.movement.position.x += 5;
        client.read();
        cluster.kill(owner);
        ticks(3500, coordinator, gateway);
        assert(worlds[coordinator.id].onlinePlayer(guid) is null && !originalSocket.wantsClose);
        assert(!opcodesOf(client.read()).canFind(Opcode.SMSG_NEW_WORLD), "no recovery before the lease expires");

        ticks(4000, coordinator, gateway);
        bridges[owner.id].fenceGatewaySimulations();
        assert(worlds[owner.id].onlinePlayer(guid) is null, "the former worker cannot keep simulating with an expired lease");
        assert(gateway.regions.ownerAt(0, cell) == coordinator.id);
        assert(client.session is originalSocket && !originalSocket.wantsClose && originalSocket.owner == coordinator.id);
        const transfer = opcodesOf(client.read());
        assert(transfer.canFind(Opcode.SMSG_TRANSFER_PENDING) && transfer.canFind(Opcode.SMSG_NEW_WORLD));
        assert(worlds[coordinator.id].onlinePlayer(guid) is null, "wait for the client to load the map");
        client.write(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
        ticks(250, coordinator, gateway);
        auto restored = worlds[coordinator.id].onlinePlayer(guid);
        assert(restored !is null && restored.state.position == checkpoint);
        assert(!opcodesOf(client.read()).canFind(Opcode.SMSG_LOGIN_VERIFY_WORLD));

        // The old process wakes up: its incarnation is refused, and with its lease long lapsed it joins as a new one.
        const oldProcess = SimulationOwner(owner.id, owner.incarnation);
        auto stale = cluster.add(owner.id, 9002, owner.incarnation);
        bool reincarnated;
        stale.onFencedOut = () { reincarnated = true; };
        cluster.run(1000, coordinator, gateway, stale);
        assert(reincarnated && !stale.fenced && stale.incarnation > oldProcess.incarnation);
        assert(!coordinator.directory.mayAdmit(oldProcess), "the old process cannot renew its lease");
        assert(coordinator.simulationOwner(stale.id) == SimulationOwner(stale.id, stale.incarnation),
            "only the new start is a member");
        assert(gateway.linkTo(stale.id) is null || gateway.linkTo(stale.id).peer.incarnation == stale.incarnation);
        assert(worlds[coordinator.id].onlinePlayer(guid) is restored && client.session is originalSocket);
    }
}

// A worker whose database takes none of its writes holds a gateway player's arrival, and what its client says after
// it, until the database takes writes again; then the player arrives and is answered, in order.
unittest
{
    import std.algorithm.searching : canFind;
    import dmangos.grid : cellKeyAt;
    import dmangos.world.objects.movement : Position;
    import dmangos.protocol.opcodes : Opcode;
    import dmangos.world.session : WorldState;
    import dmangos.world.tests.testclient;

    enum uint guid = 7;
    with (new GatewayCluster)
    {
        ticks(8000);
        bool stalled = true;
        worlds[owner.id].cluster.writesStalled = () => stalled;
        const at = Position(-8949.95f, -132.49f, 83.53f, 1.97f);
        assert(gateway.regions.ownerAt(0, cellKeyAt(at.x, at.y)) == owner.id);
        auto client = loggedIn(worlds[gateway.id], db, guid, "Anduin", at);
        gateway.claimSession(db.loadable[guid].account, 1);
        ticks(150);
        worlds[gateway.id].cluster.regionOwnerAround = (uint map, Position p, float radius) =>
            radius == 0 ? gateway.regions.ownerAt(map, cellKeyAt(p.x, p.y)) : ushort.init;
        client.session.update(1100.msecs);
        ticks(300);
        assert(client.session.worldState == WorldState.elsewhere && client.session.owner == owner.id, "handed to the worker");
        assert(worlds[owner.id].onlinePlayer(guid) is null, "the stalled worker holds the arrival");
        client.read();
        client.say("said while the database stalled");
        ticks(300);
        assert(!opcodesOf(client.read()).canFind(Opcode.SMSG_MESSAGECHAT), "held with the arrival");

        stalled = false;
        ticks(300);
        assert(worlds[owner.id].onlinePlayer(guid) !is null, "the database takes writes again: the player arrives");
        assert(opcodesOf(client.read()).canFind(Opcode.SMSG_MESSAGECHAT), "and what it said is answered");
    }
}

// The old coordinator remains connected to a worker, but loses permission to renew either lease.
version (linux) unittest
{
    import dmangos.cluster.config : ClusterVoter;
    import dmangos.world.cluster.bridge : ClusterBridge;
    import dmangos.world.core.context : clusterBridgeServices;
    import dmangos.world.core.config : WorldConfig;
    import dmangos.world.cluster.fencing : FencedDatabase;
    import dmangos.grid : cellKey, cellKeyAt;
    import dmangos.world.objects.movement : Position;
    import dmangos.protocol.opcodes : Opcode;
    import dmangos.world.tests.testclient;
    import std.algorithm.searching : canFind, count;
    import std.conv : to;
    import std.file : mkdir, rmdirRecurse, tempDir;
    import std.path : buildPath;
    import std.uuid : randomUUID;

    const path = buildPath(tempDir(), "dmangos-quorum-" ~ randomUUID().to!string);
    mkdir(path);
    scope (exit) rmdirRecurse(path);
    auto cluster = new TestCluster;
    auto regions = new Region[12];
    ulong[uint] cost;
    foreach (i, ref region; regions)
    {
        const x = -200 + cast(int) i * 10;
        region = Region(cast(uint) i + 1, 0, CellRect(x, -256, x + 10, 256));
        cost[region.id] = 10;
    }
    void configure(ref ClusterConfig settings)
    {
        settings.voters = [ClusterVoter(1, "127.0.0.1:9000"), ClusterVoter(2, "127.0.0.1:9001"),
            ClusterVoter(3, "127.0.0.1:9002")];
        settings.voteFile = buildPath(path, settings.nodeId.to!string);
        settings.validate();
    }
    ClusterNode voter(ushort id, ushort port)
    {
        return cluster.add(id, port, id, CoordinatorSetup(regions.dup, cost.dup, new TestCounters),
            standby: false, gateway: false, 9000, &configure);
    }
    auto primary = voter(1, 9000);
    auto second = voter(2, 9001);
    auto third = voter(3, 9002);
    auto isolatedWorker = cluster.add(4, 9003, 4, CoordinatorSetup.init, coordinatorPort: 9000, customize: &configure);
    auto gateway = cluster.add(5, 9004, 5, CoordinatorSetup.init, gateway: true, coordinatorPort: 9000, customize: &configure);
    auto nodes = [primary, second, third, isolatedWorker, gateway];
    auto db = newDatabase();
    WorldContext[ushort] worlds;
    ClusterBridge[ushort] bridges;
    void connect(ClusterNode node)
    {
        auto world = newCreationContext(db, (ref WorldConfig settings) { settings.cluster = node.config; });
        world.clock = () => cluster.now;
        world.nodeId = node.id;
        world.cluster.ownsCell = (uint map, ulong cell) => node.regions.ownsCell(map, cell);
        world.database = new FencedDatabase(db, () => node.regions.leaseHolds(cluster.now));
        node.onOwnership = &world.recovery.regionsChanged;
        auto bridge = new ClusterBridge(node, clusterBridgeServices(world), 5000);
        node.onTermChanged = &bridge.fenceGatewaySimulations;
        node.sessions = world.sessions;
        node.players = bridge;
        node.replication = bridge;
        world.replicator = bridge;
        world.playerRelay = bridge;
        world.cluster.releaseSession = &node.releaseSession;
        worlds[node.id] = world;
        bridges[node.id] = bridge;
    }
    foreach (node; nodes)
        connect(node);

    void run(int milliseconds)
    {
        foreach (_; 0 .. milliseconds / 50)
        {
            cluster.run(50, nodes);
            foreach (node; nodes)
            {
                bridges[node.id].fenceGatewaySimulations();
                worlds[node.id].update(cluster.now);
                bridges[node.id].tick();
            }
            cluster.pump();
            assert(nodes.count!(n => n.isCoordinator) <= 1, "only one coordinator may hold authority");
            foreach (ref region; regions)
            {
                const cell = cellKey(region.rect.x0, region.rect.y0);
                assert(nodes.count!(n => n.regions.leaseHolds(cluster.now) && n.regions.ownsCell(0, cell)) <= 1,
                    "no cell may have two owners across election terms");
            }
        }
    }

    run(8000);
    assert(primary.isCoordinator && !primary.regions.ownedRegions.length);
    primary.reportLoads([]);
    isolatedWorker.reportLoads([]);
    run(6000);
    assert(primary.isCoordinator && primary.messageTerm() && isolatedWorker.regions.ownedRegions.length);
    assert(isolatedWorker.coordinatorNode == primary.id && gateway.coordinatorNode == primary.id);
    enum uint guid = 7;
    const at = Position(-8949.95f, -132.49f, 83.53f, 1.97f);
    const cell = cellKeyAt(at.x, at.y);
    assert(gateway.regions.ownerAt(0, cell) == third.id);
    auto client = loggedIn(worlds[gateway.id], db, guid, "Anduin", at);
    auto socket = client.session;
    gateway.claimSession(db.loadable[guid].account, 1);
    run(150);
    worlds[gateway.id].cluster.regionOwnerAround = (uint map, Position p, float) =>
        gateway.regions.ownerAt(map, cellKeyAt(p.x, p.y));
    socket.update(1100.msecs);
    run(300);
    auto before = worlds[third.id].onlinePlayer(guid);
    assert(before !is null && socket.owner == third.id);
    client.read();

    const term = primary.messageTerm();
    foreach (isolated; [primary, isolatedWorker])
        foreach (remaining; [second, third, gateway])
            cluster.cut(isolated, remaining);

    run(7000);
    assert(primary.linkTo(isolatedWorker.id) !is null, "the isolated coordinator still reaches its worker");
    assert(!primary.isCoordinator && !primary.regions.leaseHolds(cluster.now)
        && !isolatedWorker.regions.leaseHolds(cluster.now) && !isolatedWorker.regions.ownedRegions.length);
    run(9000);
    auto leader = second.isCoordinator ? second : third;
    assert(leader.isCoordinator && leader.messageTerm() > term && gateway.coordinatorNode == leader.id);
    assert(leader.regions.ownedRegions.length && gateway.regions.leaseHolds(cluster.now));
    assert(gateway.regions.ownerAt(0, cell) == third.id && worlds[third.id].onlinePlayer(guid) is null);
    assert(opcodesOf(client.read()).canFind(Opcode.SMSG_NEW_WORLD),
        "the old simulation expired even though its worker stayed in the majority");
    client.write(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
    run(300);
    auto after = worlds[third.id].onlinePlayer(guid);
    assert(after !is null && after !is before && !socket.wantsClose && client.session is socket);
    foreach (isolated; [primary, isolatedWorker])
        foreach (remaining; [second, third, gateway])
            cluster.restore(isolated, remaining);
    run(12000);
    assert(leader.isCoordinator && !primary.isCoordinator && primary.coordinatorNode == leader.id);
    assert(isolatedWorker.coordinatorNode == leader.id && isolatedWorker.regions.leaseHolds(cluster.now));
}

// Gateway recovery during takeover with the worker missing before or after the old coordinator.
unittest
{
    import std.algorithm.searching : canFind, count;
    import dmangos.world.cluster.bridge : ClusterBridge;
    import dmangos.world.core.context : clusterBridgeServices;
    import dmangos.world.core.config : WorldConfig;
    import dmangos.world.cluster.fencing : FencedDatabase;
    import dmangos.grid : cellKeyAt;
    import dmangos.world.objects.movement : Position;
    import dmangos.protocol.opcodes : Opcode;
    import dmangos.world.session.packets : ClientPing;
    import dmangos.world.tests.testclient;

    foreach (workerFirst; [true, false])
    {
        enum uint guid = 7;
        auto cluster = new TestCluster;
        auto setup = CoordinatorSetup([
            Region(1, 0, CellRect(-256, -256, 0, 256), 3, 10, RegionState.granted),
            Region(2, 0, CellRect(0, -256, 256, 256), 1, 11, RegionState.granted)],
            [1u: 10UL, 2u: 10UL], new TestCounters);
        auto primary = cluster.add(1, 9000, 1, setup);
        setup.ids = new TestCounters;
        auto standby = cluster.add(2, 9001, 2, setup, standby: true);
        auto worker = cluster.add(3, 9002, 3);
        auto gateway = cluster.add(4, 9003, 4, CoordinatorSetup.init, gateway: true);
        auto db = newDatabase();
        WorldContext[ushort] worlds;
        ClusterBridge[ushort] bridges;
        void connect(ClusterNode node)
        {
            auto world = newCreationContext(db, (ref WorldConfig settings) {
                settings.cluster.gateway = node is gateway;
            });
            world.clock = () => cluster.now;
            world.nodeId = node.id;
            world.cluster.ownsCell = (uint map, ulong cell) => node.regions.ownsCell(map, cell);
            world.database = new FencedDatabase(db, () => node.regions.leaseHolds(cluster.now));
            node.onOwnership = &world.recovery.regionsChanged;
            auto bridge = new ClusterBridge(node, clusterBridgeServices(world), 5000);
            node.sessions = world.sessions;
            node.players = bridge;
            node.replication = bridge;
            world.replicator = bridge;
            world.playerRelay = bridge;
            world.cluster.releaseSession = &node.releaseSession;
            worlds[node.id] = world;
            bridges[node.id] = bridge;
        }
        connect(primary);
        connect(standby);
        connect(worker);
        connect(gateway);
        void ticks(int ms, ClusterNode[] active...)
        {
            foreach (_; 0 .. ms / 50)
            {
                cluster.run(50, active);
                foreach (node; active)
                {
                    bridges[node.id].fenceGatewaySimulations();
                    worlds[node.id].update(cluster.now);
                    bridges[node.id].tick();
                }
                cluster.pump();
            }
        }

        ticks(8000, primary, standby, worker, gateway);
        const at = Position(-8949.95f, -132.49f, 83.53f, 1.97f);
        const cell = cellKeyAt(at.x, at.y);
        assert(gateway.regions.ownerAt(0, cell) == worker.id);
        auto client = loggedIn(worlds[gateway.id], db, guid, "Anduin", at);
        auto socket = client.session;
        const account = db.loadable[guid].account;
        gateway.claimSession(account, 1);
        ticks(150, primary, standby, worker, gateway);
        worlds[gateway.id].cluster.regionOwnerAround = (uint map, Position p, float) =>
            gateway.regions.ownerAt(map, cellKeyAt(p.x, p.y));
        socket.update(1100.msecs);
        ticks(300, primary, standby, worker, gateway);
        assert(socket.owner == worker.id && worlds[worker.id].onlinePlayer(guid) !is null);
        assert(bridges[gateway.id].gatewaySessionRoutes().length == 1);
        client.read();

        if (workerFirst)
        {
            cluster.kill(worker);
            assert(standby.regions.ownerAt(0, cell) == worker.id, "the last replicated table still names the worker");
            cluster.kill(primary);
        }
        else
        {
            cluster.kill(primary);
            ticks(200, standby, worker, gateway);
            cluster.kill(worker);
        }
        ticks(2000, standby, gateway);
        assert(standby.isCoordinator && gateway.coordinatorNode == standby.id);
        assert(gateway.regions.ownerAt(0, cell) == 0 && worlds[standby.id].onlinePlayer(guid) is null);
        assert(!socket.wantsClose && !opcodesOf(client.read()).canFind(Opcode.SMSG_NEW_WORLD));
        client.write(Opcode.CMSG_PING, ClientPing(1, 0));
        assert(opcodesOf(client.read()).canFind(Opcode.SMSG_PONG));

        // A shared map grant can reach the gateway before the replacement can apply it.
        bool canApplyGrant;
        standby.regions.allowMap = (uint) => canApplyGrant;
        ticks(5000, standby, gateway);
        bridges[worker.id].fenceGatewaySimulations();
        assert(worlds[worker.id].onlinePlayer(guid) is null);
        assert(gateway.regions.ownerAt(0, cell) == standby.id && socket.owner == standby.id && !socket.wantsClose);
        assert(!opcodesOf(client.read()).canFind(Opcode.SMSG_NEW_WORLD), "wait for the grant to take effect");
        client.write(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
        ticks(200, standby, gateway);
        assert(worlds[standby.id].onlinePlayer(guid) is null, "an early acknowledgement cannot start gameplay");

        canApplyGrant = true;
        ticks(300, standby, gateway);
        const transfer = opcodesOf(client.read());
        assert(transfer.count(Opcode.SMSG_NEW_WORLD) == 1 && transfer.canFind(Opcode.SMSG_TRANSFER_PENDING));
        assert(worlds[standby.id].onlinePlayer(guid) is null, "the client has not acknowledged the transfer yet");
        client.write(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
        ticks(300, standby, gateway);
        auto restored = worlds[standby.id].onlinePlayer(guid);
        assert(restored !is null && restored.state.position == at && client.session is socket);
        assert(!opcodesOf(client.read()).canFind(Opcode.SMSG_LOGIN_VERIFY_WORLD));

        auto stale = cluster.add(worker.id, 9002, worker.incarnation, CoordinatorSetup.init, coordinatorPort: 9001);
        cluster.run(1000, standby, gateway, stale);
        assert(!standby.directory.mayAdmit(SimulationOwner(worker.id, worker.incarnation)));
        assert(stale.incarnation > worker.incarnation
            && standby.simulationOwner(worker.id) == SimulationOwner(worker.id, stale.incarnation),
            "the fenced-out process joins only as a new start");
        assert(worlds[standby.id].onlinePlayer(guid) is restored && !socket.wantsClose);
    }
}

// Live helpers and their loot can return home even after the borrower or home owner fails.
unittest
{
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : factionTemplateFormat;
    import dmangos.grid : cellKeyAt;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.cluster.replication : encodeState;
    import dmangos.world.tests.testclient;
    import dmangos.protocol.updatefields : UNIT_FIELD_FACTIONTEMPLATE, UNIT_FIELD_HEALTH;

    foreach (scenario; 0 .. 5)
    {
        enum uint worldMap = 0;
        const homeCell = cellKeyAt(-8948, -134);
        const callerGuid = makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn);
        const helperGuid = makeGuid(HighGuid.unit, creatureTrainer, trainerSpawn);
        auto cluster = new TestCluster;
        auto coordinator = cluster.add(1, 9000, 1, CoordinatorSetup([
            Region(1, worldMap, CellRect(-256, -256, 0, -2), 3, 10, RegionState.granted),
            Region(2, worldMap, CellRect(-256, -2, 0, 0), 2, 11, RegionState.granted),
            Region(3, worldMap, CellRect(0, -256, 256, 256), 1, 12, RegionState.granted)],
            [1u: 10UL, 2u: 10UL, 3u: 1UL], new TestCounters));
        auto borrower = cluster.add(2, 9001), original = cluster.add(3, 9002);
        auto db = newDatabase();
        WorldContext[ushort] worlds;
        foreach (node; [coordinator, borrower, original])
        {
            auto world = newCreationContext(db, (ref config) { config.cluster.nodeId = node.id; });
            worlds[node.id] = world;
            world.clock = () => cluster.now;
            world.nodeId = node.id;
            // Capture this node in its own activation record.
            void connect(ClusterNode bound, WorldContext context)
            {
                context.cluster.ownsCell = (uint map, ulong cell) => bound.regions.ownsCell(map, cell);
                context.cluster.creatureLease = &bound.regions.creatureRegion;
                context.cluster.sendCreatureLoan = &bound.creatureLoan;
                bound.onCreatureRelease = &context.loans.releaseCreatureLoan;
                bound.onOwnership = &context.recovery.regionsChanged;
            }
            connect(node, world);
            foreach (ref spawn; world.worldData.creatureSpawns)
                if (spawn.guid == trainerSpawn)
                {
                    spawn.y = -134;
                    spawn.respawnSeconds = 300;
                }
            world.worldData.creatureCells[worldMap] = null;
            foreach (i, ref spawn; world.worldData.creatureSpawns)
                world.worldData.creatureCells.require(worldMap, null).require(cellKeyAt(spawn.x, spawn.y), null) ~= i;
            world.worldData.creatureTemplates.edit(creatureTrainer).faction = 14;
            world.worldData.creatureTemplates.edit(creatureTrainer).detection = 0;
            world.worldData.creatureTemplates.edit(creatureTrainer).minLootGold = 25;
            world.worldData.creatureTemplates.edit(creatureTrainer).maxLootGold = 25;
            world.worldData.creatureTemplates.edit(creatureInnkeeper).faction = 14;
        }

        cluster.run(8000, coordinator, borrower, original);
        auto battlefield = worlds[2];
        auto client = loggedIn(battlefield, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
        const humans = client.session.state.values.factionTemplate;
        foreach (world; worlds)
            world.editClientData.factionTemplates = typeof(world.editClientData.factionTemplates).parse(buildDbc(factionTemplateFormat,
                [[humans, 1, 0, 3, 2, 8, 0, 0, 0, 0, 0, 0, 0, 0], [14u, 14, 1, 8, 8, 1, 0, 0,
                0, 0, 0, 0, 0, 0]]), "FactionTemplate.dbc");
        auto homeMap = worlds[3].map(worldMap);
        homeMap.peerInterest(2, [homeCell], null);
        auto helper = homeMap.creatureAt(helperGuid);
        auto field = battlefield.map(worldMap);
        auto caller = field.creatureAt(callerGuid);
        assert(helper !is null, "helper starts under its physical home owner");
        assert(caller !is null, "caller starts on the borrower's side of the border");
        caller.factionTemplate = battlefield.clientData.factionTemplates.lookup(14);
        field.replicaCreated(3, homeCell, helperGuid, encodeState(helper, 0));

        client.write(Opcode.CMSG_ATTACKSWING, ClientGuid(callerGuid));
        foreach (_; 0 .. 40)
        {
            battlefield.update(cluster.now);
            cluster.run(50, coordinator, borrower, original);
        }
        assert(borrower.regions.creatureRegion(trainerSpawn).owner == 2);
        assert(homeMap.creatureAt(helperGuid) is null);
        helper = field.creatureAt(helperGuid);
        assert(helper !is null && helper.ai.inCombat && helper.ai.currentVictim == 7);

        const died = scenario >= 3;
        const playerGuid = client.session.state.guid;
        if (died)
        {
            helper.setLootRecipient(playerGuid, 0);
            helper.values.setHealth(0);
            battlefield.onlinePlayer(playerGuid).melee.killedCreature(helper);
            assert(helper.loot !is null && helper.loot.gold == 25);
            assert(db.loadOutdoorCorpses().length == 1 && trainerSpawn in db.creatureRespawns);
        }
        const homeMoved = scenario == 0 || scenario == 1 || scenario == 4;
        if (scenario == 0 || scenario == 4)
            coordinator.authority.drain(original.id);
        else if (scenario == 1)
            cluster.isolated[original] = true; // its process still ticks until its lease expires
        else
            cluster.isolated[borrower] = true;
        if (homeMoved)
        {
            cluster.run(12000, coordinator, borrower, original);
            const newHome = coordinator.regions.ownerAt(worldMap, homeCell);
            assert(newHome == coordinator.id, "the home moved to the third node while the loan stayed on node 2");
            assert(borrower.regions.creatureRegion(trainerSpawn).owner == 2);
            auto newHomeMap = worlds[newHome].map(worldMap);
            newHomeMap.peerInterest(2, [homeCell], null);
            assert(newHomeMap.creatureAt(helperGuid) is null, "the moved home cannot spawn an active loan");
            if (died)
                cluster.isolated[borrower] = true;
            else
                client.session.clientGone();
        }

        foreach (_; 0 .. 480)
        {
            cluster.run(50, coordinator, borrower, original);
            foreach (world; worlds)
                world.update(cluster.now);
            size_t copies;
            foreach (world; worlds)
                copies += world.map(worldMap).creatureAt(helperGuid) !is null;
            assert(copies <= 1, "at most one node may simulate the helper");
            if (!coordinator.regions.creatureRegion(trainerSpawn).creature.spawn)
                break;
        }
        const home = coordinator.regions.ownerAt(worldMap, homeCell);
        assert(home);
        auto returned = worlds[home].map(worldMap).creatureAt(helperGuid);
        assert(returned !is null, "the creature returned home");
        if (died)
        {
            assert(!returned.alive && returned.loot !is null && returned.loot.gold == 25);
            assert(returned.loot.owners[playerGuid]);
            assert(worlds[home].deadCreatures.awaitingRespawn(trainerSpawn), "the same death still owns the spawn");
        }
        else
            assert(returned.alive);
        assert(!coordinator.regions.creatureRegion(trainerSpawn).creature.spawn, "the temporary lease was retired");
    }
}

// An incarnation stays above the last recorded one, even after the wall clock stepped back.
unittest
{
    import std.conv : to;
    import std.file : exists, readText, remove, tempDir, write;
    import std.path : buildPath;
    import std.process : thisProcessID;
    import std.string : strip;

    const path = buildPath(tempDir, "dmangos-incarnation-" ~ thisProcessID.to!string);
    scope (exit)
        if (exists(path))
            remove(path);
    const first = ClusterNode.newIncarnation(path);
    assert(readText(path).strip.to!ulong == first, "recorded");
    const ahead = first + 3_600_000; // the last start ran an hour ahead: the clock has been stepped back since
    write(path, ahead.to!string ~ "\n");
    assert(ClusterNode.newIncarnation(path) == ahead + 1, "newer than the last start, so not refused as stale");
    assert(ClusterNode.newIncarnation(path) == ahead + 2);
    write(path, "garbage");
    assert(ClusterNode.newIncarnation(path) >= first, "an unreadable record falls back on the clock");

    // A process the coordinator fenced out starts again as a new incarnation, recorded, unless a newer start of
    // the node recorded its own meanwhile: that one is the node now.
    auto cluster = new TestCluster;
    auto node = cluster.add(2, 9001, 10);
    node.incarnationRecord = path;
    write(path, "10\n");
    bool fencedOut;
    node.onFencedOut = () { fencedOut = true; };
    node.retired = true;
    node.tick();
    assert(fencedOut && node.incarnation > 10 && readText(path).strip.to!ulong == node.incarnation && !node.fenced);
    auto older = cluster.add(2, 9001, 10);
    older.incarnationRecord = path;
    fencedOut = false;
    older.onFencedOut = () { fencedOut = true; };
    older.retired = true;
    older.tick();
    assert(older.fenced && older.incarnation == 10 && !fencedOut, "a newer start exists: stay fenced");
}

// A member whose database stalls gets no new region and no new client. Past database_stall_release_seconds, while
// another node's database takes its writes, the coordinator fences it out: its regions go to the others once its
// lease has run out, and it joins again as a new incarnation, granted nothing while it still stalls. When every
// node's database stalls, nobody is fenced out.
unittest
{
    import dmangos.grid : cellKey;

    auto cluster = new TestCluster;
    void releaseAfter(ref ClusterConfig settings)
    {
        settings.databaseStallReleaseSeconds = 3;
    }

    auto coordinator = cluster.add(1, 9000, 1, CoordinatorSetup([
        Region(1, 0, CellRect(-256, -256, 0, 256), 2, 10, RegionState.granted),
        Region(2, 0, CellRect(0, -256, 256, 256), 3, 11, RegionState.granted)],
        [1u: 10UL, 2u: 10UL], new TestCounters), standby: false, gateway: false, 9000, &releaseAfter);
    auto stalling = cluster.add(2, 9001, 1, CoordinatorSetup.init, coordinatorPort: 9000, customize: &releaseAfter);
    auto other = cluster.add(3, 9002, 1, CoordinatorSetup.init, coordinatorPort: 9000, customize: &releaseAfter);
    uint[ushort] stalledMs; // what each node's heartbeats say of its database
    void reports(ClusterNode node)
    {
        node.load = () => LoadReport(0, node.id == other.id ? 5 : 1, 0, stalledMs.get(node.id, 0));
    }
    foreach (node; [coordinator, stalling, other])
        reports(node);
    bool fencedOut;
    stalling.onFencedOut = () { fencedOut = true; };
    ClusterNode[] all = [coordinator, stalling, other];
    cluster.run(8000, all);
    assert(ids(coordinator) == [1, 2, 3] && stalling.regions.ownedRegions.length == 1);
    assert(coordinator.leastBusyClientAddress() == "127.0.0.1:8001");

    // Stalled, but not for long: it keeps what it has and gets no new client.
    stalledMs[stalling.id] = 2500;
    cluster.run(1000, all);
    assert(stalling.id in coordinator.stalledNodes && coordinator.leastBusyClientAddress() != "127.0.0.1:8002");
    assert(ids(coordinator) == [1, 2, 3] && stalling.regions.ownedRegions.length == 1);

    // Every database stalls past the limit: the database itself is away, and nobody gives up.
    stalledMs = [ushort(1): 5000, ushort(2): 5000, ushort(3): 5000];
    cluster.run(1000, all);
    assert(ids(coordinator) == [1, 2, 3] && stalling.regions.ownedRegions.length == 1 && coordinator.everyStallLogged);

    // The others write again. Just after the outage nobody gives up: the member may not have retried yet.
    const before = SimulationOwner(stalling.id, stalling.incarnation);
    stalledMs = [ushort(2): 5000];
    cluster.run(2000, all);
    assert(ids(coordinator) == [1, 2, 3] && stalling.regions.ownedRegions.length == 1);
    // Once they have written for as long as the limit, the stall is the member's own, and it is fenced out.
    cluster.run(1200, all);
    assert(ids(coordinator) == [1, 3] && !coordinator.directory.mayAdmit(before));
    assert(stalling.regions.ownedRegions.length == 1 && !fencedOut, "it simulates until its own lease runs out");
    cluster.run(6000, all);
    assert(coordinator.regions.ownerAt(0, cellKey(-10, 0)) != stalling.id, "its region went to another node");
    assert(fencedOut && stalling.incarnation > before.incarnation && !stalling.fenced, "it started again");
    assert(ids(coordinator) == [1, 2, 3] && coordinator.simulationOwner(stalling.id).incarnation == stalling.incarnation);

    // Joined again while it still stalls: it is granted nothing, and not fenced out again for owning nothing.
    cluster.run(4000, all);
    assert(ids(coordinator) == [1, 2, 3] && stalling.regions.ownedRegions.length == 0);
    assert(coordinator.simulationOwner(stalling.id).incarnation == stalling.incarnation);

    // Its database takes its writes again: it takes part in the balancing again.
    stalledMs = null;
    cluster.run(1000, all);
    assert(coordinator.stalledNodes.length == 0 && stalling.id in coordinator.authority.memberLoads());
}

/**
 * A standby that takes over knows none of the old coordinator's sessions. A login of an account that a member
 * still plays under the old coordinator's lease is not granted elsewhere until that lease has surely run out; a
 * session claimed again as already granted (`SessionClaim.held`) is taken at once, so a new login evicts it, and
 * plays only once it released. The account is never in the world on two nodes.
 */
unittest
{
    import dmangos.grid : cellKey;

    static final class Reclaiming : SessionHandler
    {
        ClusterNode node;
        string[] events;
        bool[uint] granted; // account -> serial granted (one session per account here)
        ulong[uint] serials;

        void sessionGranted(uint account, ulong serial)
        {
            import std.format : format;

            events ~= format!"grant %s/%s"(account, serial);
            granted[account] = true;
        }
        void sessionEvicted(uint account, ulong serial)
        {
            import std.format : format;

            events ~= format!"evict %s/%s"(account, serial);
        }
        void claimAll()
        {
            foreach (account, serial; serials)
                node.claimSession(account, serial, (account in granted) !is null);
        }
        void claim(uint account, ulong serial)
        {
            serials[account] = serial;
            node.claimSession(account, serial);
        }
    }

    CellCosts costs;
    foreach (x; -40 .. 40)
        costs[0][cellKey(x, x % 7)] = 10;
    auto regions = partition([0u], costs, 8);
    ulong[uint] cost;
    foreach (r; regions)
        cost[r.id] = costOf(costs, r.map, r.rect);

    foreach (linked; [false, true])
    {
        auto cluster = new TestCluster;
        auto coordinator = cluster.add(1, 9000, 1, CoordinatorSetup(regions.dup, cost.dup, new TestCounters));
        auto standby = cluster.add(2, 9001, 1, CoordinatorSetup(regions.dup, cost.dup, new TestCounters), standby: true);
        auto player = cluster.add(3, 9002), other = cluster.add(4, 9003);
        auto playing = new Reclaiming, newLogin = new Reclaiming;
        playing.node = player;
        newLogin.node = other;
        player.sessions = playing;
        other.sessions = newLogin;
        cluster.run(8000, coordinator, standby, player, other);
        playing.claim(7, 100);
        cluster.run(100, coordinator, standby, player, other);
        assert(playing.events == ["grant 7/100"]);

        // The coordinator dies. Unlinked from the standby, the player's node goes on under its old lease (and
        // claims nothing); linked, it claims its session again. Meanwhile the account logs in on the other node.
        if (!linked)
            cluster.cut(player, standby);
        cluster.kill(coordinator);
        newLogin.claim(7, 200);
        bool abandoned, secondGrantSeen;
        foreach (_; 0 .. 200) // 10 seconds: past the old coordinator's lease and the standby's wait
        {
            cluster.run(50, standby, player, other);
            if (linked && standby.isCoordinator && !abandoned && cluster.now < standby.sessionGrantsFrom)
            {
                abandoned = true;
                other.claimSession(8, 300);
                other.releaseSession(8, 300);
            }
            const live = playing.events[$ - 1] == "grant 7/100" && player.regions.leaseHolds(cluster.now);
            if (newLogin.events.length && newLogin.events[$ - 1] == "grant 7/200")
            {
                secondGrantSeen = true;
                assert(!live, "the account is never in the world on two nodes");
            }
            if (linked && playing.events[$ - 1] == "evict 7/100" && 7 in playing.serials)
            {
                playing.serials.remove(7); // its character saved, the evicted session ends
                player.releaseSession(7, 100);
            }
        }
        assert(standby.isCoordinator);
        assert(secondGrantSeen, "the new login plays in the end");
        if (linked)
        {
            assert(abandoned);
            other.claimSession(8, 301);
            cluster.run(200, standby, player, other);
            assert(newLogin.events == ["grant 7/200", "grant 8/301"]);
            assert(playing.events.length >= 3 && playing.events[0 .. 3] == ["grant 7/100", "grant 7/100", "evict 7/100"],
                "claimed again at once, then evicted by the new login");
        }
    }
}

/**
 * A region released with its objects to a coordinator that dies before taking the release: the standby that takes
 * over asks again, and the release sent again still carries the objects, which reach the region's next owner once
 * the standby grants anything (one lease after it took over), not before. The releasing node is draining, and tells
 * the standby so as it follows it: nothing is granted back to it.
 */
unittest
{
    import dmangos.grid : cellKey;

    CellCosts costs;
    foreach (x; -40 .. 40)
        costs[0][cellKey(x, x % 7)] = 10;
    auto regions = partition([0u], costs, 8);
    ulong[uint] cost;
    foreach (r; regions)
        cost[r.id] = costOf(costs, r.map, r.rect);

    auto cluster = new TestCluster;
    auto coordinator = cluster.add(1, 9000, 1, CoordinatorSetup(regions.dup, cost.dup, new TestCounters));
    // Its own incarnation: a table from it replaces the old coordinator's (`RegionView.take`).
    auto standby = cluster.add(2, 9001, 2, CoordinatorSetup(regions.dup, cost.dup, new TestCounters), standby: true);
    auto leaving = cluster.add(3, 9002), staying = cluster.add(4, 9003);
    const(ubyte)[][uint][ushort] received;
    void handsOver(ClusterNode node) // its own frame: each callback keeps its own node
    {
        node.onOwnership = (const(Region)[] gained, const(Region)[] lost, const(ubyte)[][uint] arriving,
            ref ubyte[][uint] bundles) {
            foreach (ref r; lost)
                if (r.next)
                    bundles[r.id] = [cast(ubyte) r.id, cast(ubyte) node.id];
            foreach (id, objects; arriving)
                received[node.id][id] = objects;
        };
    }
    foreach (node; [coordinator, standby, leaving, staying])
        handsOver(node);
    cluster.run(8000, coordinator, standby, leaving, staying);
    const had = leaving.regions.ownedRegions.dup;
    assert(had.length);

    // Node 3 drains: the coordinator revokes its regions, and the table reaches everyone, the standby too.
    assert(leaving.drain());
    cluster.run(100, coordinator);
    assert(coordinator.authority.isDraining(leaving.id));
    // The coordinator stops hearing anything: node 3's releases, with their objects, are lost; then it dies.
    cluster.isolated[coordinator] = true;
    cluster.run(200, leaving, standby, staying);
    assert(leaving.regions.ownedRegions.length == 0, "released");
    cluster.isolated.remove(coordinator);
    cluster.kill(coordinator);
    cluster.run(10_000, standby, leaving, staying);
    assert(standby.isCoordinator);
    // The drain went to the old coordinator only: node 3 tells the standby again as it follows it, and is granted
    // nothing while it shuts down.
    assert(standby.authority.isDraining(leaving.id), "the standby knows node 3 is draining");
    assert(leaving.regions.ownedRegions.length == 0 && leaving.ownsNothing, "nothing came back to node 3");
    foreach (ref r; had)
    {
        const owner = standby.regions.ownerAt(r.map, cellKey(r.rect.x0, r.rect.y0));
        assert(owner && owner != coordinator.id && owner != leaving.id, "granted again, elsewhere");
        const bundle = received.get(owner, null).get(r.id, null);
        assert(bundle == [cast(ubyte) r.id, cast(ubyte) leaving.id], "its objects came with the release sent again");
    }
}

// Objects handed over for one grant of a region do not come with a later grant of it: a node that holds a stale
// handover (its lease did not hold when the region came, and the region went elsewhere since) loads the region
// afresh when it is granted the region again, instead of reviving what was killed and looted under the other owner.
unittest
{
    import dmangos.grid : cellKey;

    CellCosts costs;
    foreach (x; -40 .. 40)
        costs[0][cellKey(x, x % 7)] = 10;
    auto regions = partition([0u], costs, 8);
    ulong[uint] cost;
    foreach (r; regions)
        cost[r.id] = costOf(costs, r.map, r.rect);
    auto cluster = new TestCluster;
    auto coordinator = cluster.add(1, 9000, 1, CoordinatorSetup(regions.dup, cost.dup, new TestCounters));
    auto b = cluster.add(2, 9001);
    const(ubyte)[][uint] received;
    b.onOwnership = (const(Region)[] gained, const(Region)[] lost, const(ubyte)[][uint] arriving, ref ubyte[][uint]) {
        foreach (id, objects; arriving)
            received[id] = objects;
    };
    cluster.run(500, coordinator, b);
    // Before anything is granted, b is handed objects for grants of every region that it will never hold.
    foreach (ref r; regions)
        coordinator.sendTo(b.id, RegionHandover(r.id, 1, [cast(ubyte) r.id, 99]));
    cluster.run(6000, coordinator, b);
    assert(b.regions.ownedRegions.length, "granted some regions");
    assert(received.length == 0, "none of the stale objects came with them");
    assert(b.arriving.length == 8 - b.regions.ownedRegions.length);

    // Objects for the grant itself still come.
    auto c = cluster.add(3, 9002);
    const(ubyte)[][uint] cReceived;
    c.onOwnership = (const(Region)[] gained, const(Region)[] lost, const(ubyte)[][uint] arriving,
        ref ubyte[][uint]) {
        foreach (id, objects; arriving)
            cReceived[id] = objects;
    };
    b.onOwnership = (const(Region)[] gained, const(Region)[] lost, const(ubyte)[][uint] arriving,
        ref ubyte[][uint] leaving) {
        foreach (ref r; lost)
            if (r.next)
                leaving[r.id] = [cast(ubyte) r.id, cast(ubyte) 2];
    };
    coordinator.onOwnership = b.onOwnership;
    cluster.run(2000, coordinator, b, c);
    assert(c.regions.ownedRegions.length && cReceived.length == c.regions.ownedRegions.length);
}

// A region's release waits for the writes its node queued before it: until they are in, the region stays its own
// (revoking), and its next owner, which reads what was saved of it, is not granted it. The node's loop goes on.
unittest
{
    import dmangos.grid : cellKey;

    CellCosts costs;
    foreach (x; -40 .. 40)
        costs[0][cellKey(x, x % 7)] = 10;
    auto regions = partition([0u], costs, 8);
    ulong[uint] cost;
    foreach (r; regions)
        cost[r.id] = costOf(costs, r.map, r.rect);
    auto cluster = new TestCluster;
    auto coordinator = cluster.add(1, 9000, 1, CoordinatorSetup(regions.dup, cost.dup, new TestCounters));
    auto b = cluster.add(2, 9001);
    ulong queued = 10, written = 10;
    b.writeMark = () => queued;
    b.writtenThrough = (ulong mark) => written >= mark;
    cluster.run(6000, coordinator, b);
    const had = b.regions.ownedRegions.length;
    assert(had);

    // b saves something of its regions as they go, and its database is slow to take it.
    queued = 20;
    coordinator.authority.drain(b.id);
    cluster.run(2000, coordinator, b);
    assert(b.regions.ownedRegions.length == 0, "it stops simulating them at once");
    size_t waiting;
    foreach (ref r; coordinator.regions.latestTable)
        waiting += r.state == RegionState.revoking && r.owner == b.id;
    assert(waiting == had && !b.ownsNothing, "shutdown waits for every release");
    written = 19; // all but the last write before the release
    cluster.run(500, coordinator, b);
    waiting = 0;
    foreach (ref r; coordinator.regions.latestTable)
        waiting += r.state == RegionState.revoking && r.owner == b.id;
    assert(waiting == had);
    written = 20;
    cluster.run(500, coordinator, b);
    foreach (ref r; coordinator.regions.latestTable)
        assert(r.owner != b.id, "released once they are");
    assert(b.ownsNothing);
}

/// Stock reserved for a purchase whose link dropped before the reply: the reply, come after all, gives the stock back
/// (audit 2026-12-01, cluster finding 11).
unittest
{
    import dmangos.world.cluster.bridge : ClusterBridge;
    import dmangos.world.core.context : clusterBridgeServices;
    import dmangos.world.cluster.fencing : FencedDatabase;
    import dmangos.world.creatures.creature : TempSpawnType;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata : creatureInnkeeper;

    auto cluster = new TestCluster;
    auto coordinator = cluster.add(1, 9000);
    auto owner = cluster.add(2, 9001);
    auto db = newDatabase();
    imported!"dmangos.world.core.context".WorldContext[ushort] worlds;
    ClusterBridge[ushort] bridges;
    foreach (bound; [coordinator, owner])
    {
        auto world = newCreationContext(db);
        world.clock = () => cluster.now;
        world.nodeId = bound.id;
        auto bridge = new ClusterBridge(bound, clusterBridgeServices(world), 5000);
        bound.replication = bridge;
        world.replicator = bridge;
        worlds[bound.id] = world;
        bridges[bound.id] = bridge;
    }
    void ticks(int ms)
    {
        foreach (_; 0 .. ms / 50)
        {
            cluster.run(50, coordinator, owner);
            foreach (id; [ushort(1), ushort(2)])
                bridges[id].tick();
            cluster.pump();
        }
    }
    ticks(2000);
    auto vendor = worlds[2].summonCreature(worlds[2].map(0), creatureInnkeeper, Position(-8949, -132, 83.5f),
        TempSpawnType.manual, 0, 0);
    enum uint item = 159, most = 5;
    const now = worlds[2].unixTime;
    assert(vendor.vendorItemCount(item, most, 3600, 1, now) == most);
    bool answered, bought;
    bridges[1].reserveStock(2, 0, vendor.guid, item, most, 3600, 1, 1, (bool reserved, uint) {
        answered = true;
        bought = reserved;
    });
    bridges[1].peerLost(2); // the link drops (and comes back) before the reply
    assert(answered && !bought, "the buyer is told at once");
    ticks(500);
    assert(vendor.vendorItemCount(item, most, 3600, 1, now) == most, "the late reservation given back");
}

// A region released with no next owner yet (every other member's database stalled) waits, with its objects, in the
// coordinator's memory; the coordinator dies before it grants the region. The node that released it kept the
// objects and sends them to the standby that takes over, which hands them to the node it grants the region to
// (audit 2026-12-01, cluster finding 2).
unittest
{
    import dmangos.grid : cellKey;

    CellCosts costs;
    foreach (x; -40 .. 40)
        costs[0][cellKey(x, x % 7)] = 10;
    auto regions = partition([0u], costs, 8);
    ulong[uint] cost;
    foreach (r; regions)
        cost[r.id] = costOf(costs, r.map, r.rect);

    auto cluster = new TestCluster;
    auto coordinator = cluster.add(1, 9000, 1, CoordinatorSetup(regions.dup, cost.dup, new TestCounters));
    auto standby = cluster.add(2, 9001, 2, CoordinatorSetup(regions.dup, cost.dup, new TestCounters), standby: true);
    auto leaving = cluster.add(3, 9002), staying = cluster.add(4, 9003);
    const(ubyte)[][uint][ushort] received;
    void handsOver(ClusterNode node)
    {
        node.onOwnership = (const(Region)[] gained, const(Region)[] lost, const(ubyte)[][uint] arriving,
            ref ubyte[][uint] bundles) {
            foreach (ref r; lost)
                bundles[r.id] = [cast(ubyte) r.id, cast(ubyte) node.id];
            foreach (id, objects; arriving)
                received[node.id][id] = objects;
        };
    }
    foreach (node; [coordinator, standby, leaving, staying])
        handsOver(node);
    cluster.run(8000, coordinator, standby, leaving, staying);
    const had = leaving.regions.ownedRegions.dup;
    assert(had.length);

    // No member may be granted a region by the time node 3 releases its own: its regions are left nobody's, their
    // objects with the coordinator alone.
    bool stalling;
    foreach (node; [coordinator, standby, staying])
        node.load = () => LoadReport(0, 1, 0, stalling ? 5000 : 0);
    assert(leaving.drain());
    cluster.run(100, coordinator); // node 3's regions revoked, each with a next owner in view
    assert(coordinator.authority.isDraining(leaving.id));
    stalling = true; // which, before node 3 releases them, may be granted nothing
    cluster.run(1500, coordinator, standby, staying);
    cluster.run(1000, coordinator, standby, leaving, staying);
    assert(leaving.regions.ownedRegions.length == 0, "released");
    foreach (ref r; had)
        assert(coordinator.authority.unownedAt(r.id, r.epoch), "nobody's, waiting for a next owner");
    cluster.kill(coordinator);
    stalling = false;
    cluster.run(15_000, standby, leaving, staying);
    assert(standby.isCoordinator);
    foreach (ref r; had)
    {
        const owner = standby.regions.ownerAt(r.map, cellKey(r.rect.x0, r.rect.y0));
        assert(owner && owner != coordinator.id && owner != leaving.id, "granted again, elsewhere");
        const bundle = received.get(owner, null).get(r.id, null);
        assert(bundle == [cast(ubyte) r.id, cast(ubyte) leaving.id], "its objects reached the next owner");
    }
}
