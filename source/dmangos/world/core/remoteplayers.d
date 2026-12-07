/**
 * The players other nodes of the cluster simulate, as each node said of its own (`presence`, docs/CLUSTER.md), and
 * the short-lived hints that route to a player until presence catches up with it: where it was heard from last, and
 * the node it just migrated to. Empty on a standalone server.
 */
module dmangos.world.core.remoteplayers;

import core.time : MonoTime, seconds;
import dmangos.cluster.protocol : PresenceEntry;
import dmangos.world.core.context : RemotePlayer;
import std.typecons : Flag, No, Yes;

/// See the module documentation.
final class RemotePlayers
{
    /// Where a player was heard from (a command it sent through `node`), or went (its migration to `node`).
    static struct Heard
    {
        ushort node;
        MonoTime at;
        uint level;  // known if the player just migrated from this node
    }

    package(dmangos.world) Heard[ulong] lastHeard;   // temporary routing until presence catches up with a player
    package enum presenceGrace = 3.seconds; // presence says where a player is within a second or two

    // Players other nodes simulate: what each node said of its own.
    private RemotePlayer[ulong][ushort] remoteByNode;

    /// What node `node` said of its players: all of them (`full`), or what changed and who left.
    void presence(ushort node, Flag!"full" full, const(PresenceEntry)[] entries, const(ulong)[] gone)
    {
        if (full)
            remoteByNode.remove(node);
        auto players = &remoteByNode.require(node, null);
        foreach (ref e; entries)
        {
            // Another node has it under a later ownership: this is news from before it left here (audit 2026-12-01,
            // cluster finding 7).
            if (laterElsewhere(node, e))
                continue;
            foreach (peer, ref known; remoteByNode)
                if (peer != node)
                    known.remove(e.guid);
            (*players)[e.guid] = RemotePlayer(node, e);
            lastHeard.remove(e.guid); // presence knows where it is now
        }
        foreach (guid; gone)
            (*players).remove(guid);
    }

    private bool laterElsewhere(ushort node, const ref PresenceEntry e)
    {
        foreach (peer, ref known; remoteByNode)
            if (peer != node)
                if (auto held = e.guid in known)
                    if (held.entry.ownership > e.ownership)
                        return true;
        return false;
    }

    /// Node `node` is gone, and its players with it.
    void nodeGone(ushort node)
    {
        remoteByNode.remove(node);
        ulong[] stale;
        foreach (guid, ref hint; lastHeard)
            if (hint.node == node)
                stale ~= guid;
        foreach (guid; stale)
            lastHeard.remove(guid);
    }

    /// The other nodes of the cluster that say who their players are (none standalone).
    ushort[] otherNodes()
    {
        return remoteByNode.keys;
    }

    /// Every player other nodes simulate.
    RemotePlayer[] all()
    {
        RemotePlayer[] found;
        foreach (node, players; remoteByNode)
            found ~= players.values;
        return found;
    }

    /// A player another node simulates, by guid; null if none.
    const(RemotePlayer)* find(ulong guid)
    {
        foreach (node, ref players; remoteByNode)
            if (auto p = guid in players)
                return p;
        return null;
    }

    /// A player another node simulates, by name (any case); null if none.
    const(RemotePlayer)* find(string name)
    {
        import dmangos.world.data.worlddata : toLowerName;

        const wanted = toLowerName(name);
        foreach (node, players; remoteByNode)
            foreach (ref p; players)
                if (toLowerName(p.entry.name) == wanted)
                    return &p;
        return null;
    }

    /// The node a player just migrated to from here, within the grace (with its level); null if none.
    const(Heard)* recentHandoff(ulong guid)
    {
        if (const hint = guid in lastHeard)
            if (hint.level && MonoTime.currTime - hint.at < presenceGrace)
                return hint;
        return null;
    }

    /// The node a player was last heard from or went to, within the grace, if not `here`; 0 if none.
    ushort heardOn(ulong guid, ushort here)
    {
        if (auto hint = guid in lastHeard)
            if (MonoTime.currTime - hint.at < presenceGrace && hint.node != here)
                return hint.node;
        return 0;
    }

    /// A command from `guid` came from `node` (not `here`): it is there, until presence says otherwise.
    void heardFrom(ulong guid, ushort node, ushort here)
    {
        if (node != here)
            lastHeard[guid] = Heard(node, MonoTime.currTime);
    }

    /// A player of level `level` migrates from here to `node`.
    void leftFor(ulong guid, ushort node, uint level)
    {
        lastHeard[guid] = Heard(node, MonoTime.currTime, level);
    }
}

/// A player's presence from the node it left, late, does not take it from the node it went to (audit 2026-12-01,
/// cluster finding 7); a later login or handoff anywhere does.
unittest
{
    import dmangos.cluster.protocol : PresenceEntry;

    auto players = new RemotePlayers;
    players.presence(3, No.full, [PresenceEntry(guid: 9, name: "Jaina", ownership: 6)], null); // the new owner, first
    players.presence(2, No.full, [PresenceEntry(guid: 9, name: "Jaina", ownership: 5)], null); // the old owner, late
    assert(players.find(9) !is null && players.find(9).node == 3, "the later owner's");
    players.presence(2, No.full, null, [9]); // the old owner's `gone`: not the new owner's player
    assert(players.find(9) !is null && players.find(9).node == 3);
    players.presence(2, No.full, [PresenceEntry(guid: 9, name: "Jaina", ownership: 7)], null); // back there, later
    assert(players.find(9).node == 2);
}
