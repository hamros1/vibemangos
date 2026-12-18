/**
 * A map's replicas (docs/CLUSTER.md): those other nodes send it, and those it sends them, with the casters'
 * replicas it holds.
 * Mixed into `Map` (`dmangos.world.core.map`), whose imports it uses.
 */
module dmangos.world.core.mapreplication;

mixin template MapReplication()
{
    // -----------------------------------------------------------------------
    // Replication
    // -----------------------------------------------------------------------

    /**
     * Node `peer` wants what this node simulates in the `added` cells, and no longer in the
     * `removed` ones: replicas go to it and away from it, and wanted cells this node owns load.
     */
    void peerInterest(ushort peer, const(ulong)[] added, const(ulong)[] removed)
    {
        foreach (cell; removed)
        {
            if (auto peers = cell in peerCells)
            {
                (*peers).remove(peer);
                if ((*peers).length == 0)
                    peerCells.remove(cell);
            }
            if (const list = cell in cellLists)
                foreach (slot; list.objects ~ list.players)
                    if (at(slot).replicatedTo.canFind(peer) && !hasCasterReplica(at(slot).guid, peer))
                    {
                        dropValue(at(slot).replicatedTo, peer);
                        replicator.remove(peer, id, at(slot).guid);
                    }
        }
        foreach (cell; added)
        {
            peerCells[cell][peer] = true;
            loadCell(cell); // replicates what it spawns
            if (const list = cell in cellLists)
            {
                foreach (slot; list.objects)
                    replicate(slot, cell);
                foreach (slot; list.players)
                    replicatePlayer(at(slot).player);
            }
        }
    }

    /// Node `peer` is gone: it holds no replicas any more, and those it sent go.
    void peerGone(ushort peer)
    {
        ulong[] emptied;
        foreach (cell, ref peers; peerCells)
            if (peers.remove(peer) && peers.length == 0)
                emptied ~= cell;
        foreach (cell; emptied)
            peerCells.remove(cell);
        emptied.length = 0;
        foreach (guid, ref peers; casterReplicas)
            if (peers.remove(peer) && !peers.length)
                emptied ~= guid;
        foreach (guid; emptied)
            casterReplicas.remove(guid);
        ulong[] gone;
        foreach (slot, ref e; entities)
        {
            dropValue(e.replicatedTo, peer);
            if (e.replica && (cast(Replica) e.object).owner == peer)
                gone ~= e.guid;
        }
        forget(gone);
    }

    private Replica makeReplica(ulong guid, ushort owner, const(ubyte)[] state)
    {
        auto replica = phasedReplica(guid, owner, state);
        if (elevatorPath !is null && elevatorClock !is null && replica.fields.type == TypeId.gameObject)
            replica.setElevator(elevatorPath(guid, replica.fields), elevatorClock);
        return replica;
    }

    /// Fields of a replica changed on its owner.
    void replicaValues(ushort owner, ulong guid, const(ubyte)[] slots)
    {
        if (auto replica = replicaFrom(owner, guid))
        {
            const isPlayer = replica.fieldsOf.type == TypeId.player;
            const before = isPlayer ? viewOf(guid, replica.fieldsOf) : PlayerView.init;
            const lootViewChanged = replica.applySlots(slots);
            flushObjectChanges(replica);
            if (lootViewChanged)
                refreshViewers(replica);
            // Another node's player died, released or came back: who sees it may change (`playerSees`).
            if (isPlayer && viewOf(guid, replica.fieldsOf) != before)
                updateObjectVisibility(replica);
        }
    }

    /// A replica started or stopped a walk: its players get the packet the owner's players got.
    void replicaMoved(ushort owner, ulong guid, ushort opcode, const(ubyte)[] body_, const(ubyte)[] motion)
    {
        if (auto replica = replicaFrom(owner, guid))
        {
            replica.applyMotion(motion);
            startTicking(slotFor(guid));
            sendToObservers(guid, cast(Opcode) opcode, body_);
            objectRelocated(replica);
        }
    }

    /// A replica is no longer sent: it goes.
    void replicaRemoved(ushort owner, ulong guid)
    {
        if (replicaFrom(owner, guid) !is null)
            forget([guid]);
    }

    /// The cells this map started or stopped observing since the last call.
    void takeInterest(out ulong[] added, out ulong[] removed)
    {
        foreach (cell, _; interestAdded)
            added ~= cell;
        foreach (cell, _; interestRemoved)
            removed ~= cell;
        interestAdded = null;
        interestRemoved = null;
    }

    /// Every cell this map observes, for a node that just linked.
    ulong[] interestCells() const
    {
        return localInterest.keys;
    }

    /// Replicas of other nodes' objects on this map.
    @property size_t replicaCount() const
    {
        return replicaCount_;
    }

    /// Whether `guid` is a replica here.
    bool isReplica(ulong guid) const
    {
        const slot = slotFor(guid);
        return slot != uint.max && entities.at(slot).replica;
    }

    /// The home cell of a world object that moves when this node releases its region.
    package(dmangos.world) ulong migrantHome(ulong guid)
    {
        const slot = slotFor(guid);
        if (slot == uint.max || at(slot).replica)
            return noCell;
        auto object = at(slot).object;
        if (auto creature = cast(Creature) object)
            return creature.meleeController || creature.totemOwner ? noCell : at(slot).home;
        return cast(GameObject) object is null ? noCell : at(slot).home;
    }

    // -----------------------------------------------------------------------
    // Replicas this node sends other nodes, and casters' replicas it holds
    // -----------------------------------------------------------------------

    /// Replicas of an own object for every peer that wants its cell and has none; removals for those that do not.
    void replicate(uint slot, ulong cell)
    {
        if (replicator is null || at(slot).replica)
            return;
        auto source = cast(Replicable) at(slot).object;
        if (source is null)
            return;
        replicateSlot(slot, cell, () => encodeState(source, serverTime()));
    }

    /// A local player, as `replicate` for objects: a replica on every node that wants its cell.
    void replicatePlayer(Inhabitant who)
    {
        if (replicator is null)
            return;
        const slot = slotFor(who.state.guid);
        replicateSlot(slot, at(slot).cell, () => encodePlayerState(who.state, serverTime()));
    }

    /// Replicas of what is in `slot` for the peers that want `cell`, and removals for the others.
    void replicateSlot(uint slot, ulong cell, scope const(ubyte)[] delegate() makeState)
    {
        const guid = at(slot).guid;
        auto wanted = cell in peerCells;
        foreach (peer; at(slot).replicatedTo.dup)
            if ((wanted is null || peer !in *wanted) && !hasCasterReplica(guid, peer))
            {
                dropValue(at(slot).replicatedTo, peer);
                replicator.remove(peer, id, guid);
            }
        if (wanted is null)
            return;
        const(ubyte)[] state;
        foreach (peer, _; *wanted)
            if (!at(slot).replicatedTo.canFind(peer))
            {
                if (state is null)
                    state = makeState();
                at(slot).replicatedTo ~= peer;
                replicator.create(peer, id, cell, guid, state, ownershipOf(slot));
            }
    }

    /// Supply a caster's identity and combat state to a target owner without a nearby observer.
    package(dmangos.world) void holdCasterReplica(ulong guid, ushort peer, uint milliseconds, bool refresh = false)
    {
        import std.algorithm.comparison : max;

        if (replicator is null || instanceId || !peer || !milliseconds)
            return;
        const slot = slotFor(guid);
        if (slot == uint.max || at(slot).replica || at(slot).cell == noCell)
            return;
        auto e = &at(slot);
        auto source = cast(Replicable) e.object;
        if (e.player is null && source is null)
            return;
        auto peers = &casterReplicas.require(guid, null);
        auto deadline = &(*peers).require(peer, 0UL);
        *deadline = max(*deadline, clockMs + milliseconds);
        const known = e.replicatedTo.canFind(peer);
        if (known && !refresh)
            return;
        const state = e.player !is null ? encodePlayerState(e.player.state, serverTime())
            : encodeState(source, serverTime());
        if (!known)
            e.replicatedTo ~= peer;
        replicator.create(peer, id, e.cell, guid, state, ownershipOf(slot));
    }

    /// A local player's ownership generation (`PlayerState.ownership`) for its replicas; 0 for anything else.
    private ulong ownershipOf(uint slot)
    {
        auto player = at(slot).player;
        return player is null || player.state is null ? 0 : player.state.ownership;
    }

    private bool hasCasterReplica(ulong guid, ushort peer) const
    {
        const peers = guid in casterReplicas;
        return peers !is null && (peer in *peers) !is null;
    }

    private void expireCasterReplicas()
    {
        if (!casterReplicas.length)
            return;
        struct Pin { ulong guid; ushort peer; }
        Pin[] expired;
        foreach (guid, const peers; casterReplicas)
            foreach (peer, deadline; peers)
                if (deadline <= clockMs)
                    expired ~= Pin(guid, peer);
        foreach (pin; expired)
        {
            auto peers = pin.guid in casterReplicas;
            (*peers).remove(pin.peer);
            if (!(*peers).length)
                casterReplicas.remove(pin.guid);
            const slot = slotFor(pin.guid);
            if (slot != uint.max && !at(slot).replica)
                removeCasterReplicaIfUnobserved(slot, pin.peer);
        }
    }

    private void releaseCasterReplicas(uint slot)
    {
        const guid = at(slot).guid;
        if (const peers = guid in casterReplicas)
        {
            foreach (peer, _; *peers)
                removeCasterReplicaIfUnobserved(slot, peer);
            casterReplicas.remove(guid);
        }
    }

    private void removeCasterReplicaIfUnobserved(uint slot, ushort peer)
    {
        auto e = &at(slot);
        const wanted = e.cell in peerCells;
        if ((wanted is null || peer !in *wanted) && e.replicatedTo.canFind(peer))
        {
            dropValue(e.replicatedTo, peer);
            replicator.remove(peer, id, e.guid);
        }
    }

    /// Objects go: the players who saw them are told, peers holding replicas of them too.
    void forget(const(ulong)[] gone)
    {
        ulong[][uint] lost; // viewer slot -> the guids it loses
        uint[] slots;
        foreach (guid; gone)
        {
            const slot = slotFor(guid);
            if (slot == uint.max || at(slot).object is null)
                continue;
            slots ~= slot;
            foreach (v; at(slot).viewers)
                lost[v] ~= guid;
        }
        foreach (v, guids; lost)
        {
            UpdateData forget;
            forget.addOutOfRange(guids);
            deliverUpdate(at(v).player, forget);
        }
        foreach (slot; slots)
        {
            if (!entities.holds(slot))
                continue;
            foreach (peer; at(slot).replicatedTo)
                replicator.remove(peer, id, at(slot).guid);
            at(slot).replicatedTo = null;
            if (world !is null)
                world.objectLeft(this, at(slot).object);
            if (entities.holds(slot))
                dropEntity(slot);
        }
    }

    /// The replica `guid`, if `owner` sends it.
    Replica replicaFrom(ushort owner, ulong guid)
    {
        const slot = slotFor(guid);
        if (slot == uint.max || !at(slot).replica)
            return null;
        auto replica = cast(Replica) at(slot).object;
        return replica.owner == owner ? replica : null;
    }

    // What gameplay asks of another node's object, so it need not know the replica's class: which node simulates
    // it, and a unit as a `UnitRef` whichever node it is on.

    /// The node that simulates `object`: 0 if this node does (it is no replica).
    static ushort nodeOf(const MapObject object)
    {
        auto replica = cast(const Replica) object;
        return replica is null ? 0 : replica.owner;
    }

    /// ditto, of the object `guid` here; 0 also if it is not here.
    ushort nodeOf(ulong guid)
    {
        return nodeOf(findObject(guid));
    }

    /// `object` as a unit, when it is another node's player or creature (`UnitRef.observed`); none otherwise.
    UnitRef observedUnit(MapObject object)
    {
        return observedUnit(object, this);
    }

    /// ditto, for who has no map at hand: a unit on `map`.
    static UnitRef observedUnit(MapObject object, Map map)
    {
        auto replica = cast(Replica) object;
        return replica is null || (replica.fields.type != TypeId.player && replica.fields.type != TypeId.unit)
            ? UnitRef.init : UnitRef.observed(replica, map);
    }

    /// ditto, of the object `guid` here.
    UnitRef observedUnit(ulong guid)
    {
        return observedUnit(findObject(guid));
    }

    /// Other nodes' players and creatures within `range` yards of `center` (`observedUnit`).
    UnitRef[] observedUnitsNear(Position center, float range)
    {
        UnitRef[] found;
        foreach (object; objectsNear(center, range))
            if (auto other = observedUnit(object))
                found ~= other;
        return found;
    }

    /// The unit `guid` here: this node's (`unit`), else another node's as it is seen here (`observedUnit`).
    UnitRef anyUnit(ulong guid)
    {
        if (auto here = unit(guid))
            return here;
        return observedUnit(guid);
    }
}
