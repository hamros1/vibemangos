/**
 * `.cluster status` (docs/CLUSTER.md): what this node knows of its cluster, for a game master. The members (the
 * coordinator's view) and each one's roles, link, round trip and players (its heartbeats' count; this node's own,
 * its sessions); the regions, by owner, and those moving or without one; the handoffs under way on this node. All
 * of it is this node's own knowledge, no request: another node's handoffs are not in it.
 */
module dmangos.world.cluster.status;

import std.format : format;
import core.time : Duration, MonoTime;
import dmangos.cluster.config : ClusterConfig;
import dmangos.cluster.link : Link;
import dmangos.cluster.node : ClusterNode;
import dmangos.cluster.regions : Region, RegionState;
import dmangos.world.cluster.bridge : ClusterBridge;

/// The lines, `players` this node's sessions.
string[] clusterStatus(ClusterNode node, const ClusterConfig config, ClusterBridge bridge, size_t players)
{
    const coordinator = node.coordinatorNode;
    string[] lines = [format!"Cluster: node %s of %s, view %s%s; lease %s."(node.id, node.view.length, node.version_,
        node.fenced ? ", FENCED" : "", node.regions.leaseHolds(MonoTime.currTime) ? "holds" : "LAPSED")];
    foreach (ref member; node.view)
    {
        const self = member.nodeId == node.id;
        auto link = self ? null : node.linkTo(member.nodeId);
        const gateway = self ? config.gateway : link !is null && link.peer.gateway;
        const roles = roleText(member.nodeId == coordinator, config.voter(member.nodeId) !is null, gateway,
            self && config.standby);
        lines ~= format!"  node %s at %s: %s; %s."(member.nodeId, member.address, roles,
            self ? format!"this node, %s player(s)"(players) : linkText(link));
    }
    lines ~= regionLines(node.regions.latestTable);
    const h = bridge.handoffs;
    lines ~= format!("Handoffs here: %s player(s) simulated here for a client elsewhere, %s leaving, %s just moved "
        ~ "on, %s going back to a gateway.")(h[0], h[1], h[2], h[3]);
    return lines;
}

/// A member's roles.
string roleText(bool coordinator, bool voter, bool gateway, bool standby) pure @safe
{
    string text;
    void add(string role) { text ~= (text.length ? ", " : "") ~ role; }
    if (coordinator)
        add("coordinator");
    if (voter)
        add("voter");
    if (gateway)
        add("gateway");
    if (standby)
        add("standby");
    return text.length ? text : "member";
}

/// A link's state, round trip and the players its heartbeats count.
private string linkText(Link link)
{
    if (link is null)
        return "no link";
    if (link.state != Link.State.open)
        return link.state == Link.State.handshaking ? "link handshaking" : "link closed";
    const rtt = link.roundTrip == Duration.max ? "?" : format!"%.2f ms"(link.roundTrip.total!"usecs" / 1000.0);
    return format!"link open, round trip %s, %s player(s)"(rtt, link.peerLoad.players);
}

/// The regions: how many each node owns, then each moving or unowned one.
string[] regionLines(const(Region)[] table) pure @safe
{
    import std.algorithm.sorting : sort;

    size_t[ushort] owned;
    string[] odd;
    foreach (ref region; table)
    {
        if (region.state == RegionState.granted)
            owned[region.owner]++;
        else if (region.state == RegionState.revoking)
            odd ~= format!"  region %s (map %s) moving from node %s to node %s."(region.id, region.map, region.owner,
                region.next);
        else
            odd ~= format!"  region %s (map %s) has no owner."(region.id, region.map);
    }
    auto owners = owned.keys;
    owners.sort();
    string summary = format!"Regions: %s"(table.length);
    foreach (owner; owners)
        summary ~= format!"; node %s owns %s"(owner, owned[owner]);
    return [summary ~ "."] ~ odd;
}

unittest
{
    assert(roleText(coordinator: true, voter: true, gateway: false, standby: false) == "coordinator, voter");
    assert(roleText(coordinator: false, voter: false, gateway: false, standby: false) == "member");
    Region[] table = [Region(1, 0, Region.init.rect, 1, 1, RegionState.granted),
        Region(2, 0, Region.init.rect, 2, 1, RegionState.granted), Region(3, 1, Region.init.rect, 1, 1,
        RegionState.granted), Region(4, 1, Region.init.rect, 1, 2, RegionState.revoking, 2),
        Region(5, 530, Region.init.rect, 0, 0, RegionState.unowned)];
    assert(regionLines(table) == ["Regions: 5; node 1 owns 2; node 2 owns 1.",
        "  region 4 (map 1) moving from node 1 to node 2.", "  region 5 (map 530) has no owner."]);
}

/// Two nodes: the coordinator's lines name both, its role, the link to the other, and the regions each owns.
unittest
{
    import std.algorithm.searching : canFind, startsWith;
    import dmangos.cluster.node : CoordinatorSetup;
    import dmangos.cluster.nodetests : TestCluster, TestCounters;
    import dmangos.cluster.regions : CellRect;
    import dmangos.world.core.context : clusterBridgeServices, WorldContext;
    import dmangos.world.tests.testclient;

    auto cluster = new TestCluster;
    auto coordinator = cluster.add(1, 9000, 1, CoordinatorSetup([
        Region(1, 0, CellRect(-256, -256, 0, 256), 1, 10, RegionState.granted),
        Region(2, 0, CellRect(0, -256, 256, 256), 2, 11, RegionState.granted)],
        [1u: 10UL, 2u: 10UL], new TestCounters));
    auto member = cluster.add(2, 9001);
    auto db = newDatabase();
    WorldContext[ushort] worlds;
    foreach (node; [coordinator, member])
    {
        auto world = newCreationContext(db);
        world.clock = () => cluster.now;
        world.nodeId = node.id;
        auto bridge = new ClusterBridge(node, clusterBridgeServices(world), 5000);
        node.sessions = world.sessions;
        node.players = bridge;
        node.replication = bridge;
        worlds[node.id] = world;
    }
    assert(newCreationContext(db).cluster.status is null, "alone: not clustered");
    foreach (_; 0 .. 160)
    {
        cluster.run(50, coordinator, member);
        cluster.pump();
    }
    const lines = worlds[1].cluster.status();
    assert(lines[0].startsWith("Cluster: node 1 of 2, view "), lines[0]);
    assert(lines.canFind!(l => l.startsWith("  node 1 at ") && l.canFind("coordinator") && l.canFind("this node")));
    assert(lines.canFind!(l => l.startsWith("  node 2 at ") && l.canFind("link open")), lines[2]);
    assert(lines.canFind("Regions: 2; node 1 owns 1; node 2 owns 1."));
    assert(lines[$ - 1].startsWith("Handoffs here: 0 player(s)"));
}
