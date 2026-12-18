/**
 * A map's players and objects moving to and from other nodes (docs/CLUSTER.md): released, migrated out and in,
 * creature loans, and what peers are interested in.
 * Mixed into `Map` (`dmangos.world.core.map`), whose imports it uses.
 */
module dmangos.world.core.mapmigration;

mixin template MapMigration()
{
    // -----------------------------------------------------------------------
    // Players moving between nodes
    // -----------------------------------------------------------------------

    /// How long a guid an arriving player's client has may wait for this map to hold it.
    enum Duration lingerFor = 5.seconds;

    /// Every guid the player's client has from this map: objects and players.
    ulong[] knownTo(ulong guid)
    {
        ulong[] known;
        const slot = slotFor(guid);
        if (slot == uint.max || at(slot).player is null)
            return known;
        foreach (k; at(slot).known)
            known ~= at(k).guid;
        return known;
    }

    /**
     * A player's simulation leaves for node `next`. Its replica takes the same slot while the cell is
     * observed for combat or a client still sees it. An update from the next owner replaces the replica.
     */
    void removeForMigration(Inhabitant who, ushort next)
    {
        const guid = who.state.guid;
        const slot = slotFor(guid);
        auto placeholder = new Replica(guid, next, encodePlayerState(who.state, serverTime()));
        foreach (k; knownOf(slot, wantPlayers: true) ~ knownOf(slot, wantPlayers: false))
            unsee(slot, k);
        clearInterest(slot);
        releaseCasterReplicas(slot);
        at(slot).replicatedTo = null; // the next node's replica replaces those elsewhere
        at(slot).lingering = null;
        lingerUntil.remove(guid);
        if (at(slot).viewers.length == 0 && (replicator is null || at(slot).cell !in localInterest))
            return dropEntity(slot);
        takeFromCell(slot);
        dropValue(players, slot);
        auto e = &at(slot);
        e.player = null;
        e.object = placeholder;
        e.mover = placeholder;
        e.replica = true;
        ++replicaCount_;
        e.known = SlotBits.init;
        e.visibilityAt = placeholder.position;
        putInCell(slot, cellKeyAt(placeholder.position.x, placeholder.position.y));
    }

    /**
     * A player's simulation arrives from another node; its client already has `known`. Nothing it has
     * is sent again: what is in sight and known is marked seen, what is in sight and new is created,
     * what it has but is out of sight goes out of range, and what it has that this map does not hold
     * yet lingers until its replica comes (adopted silently) or `lingerFor` passes (out of range).
     * Players here who saw its replica go on seeing it, now as itself.
     */
    void addMigrated(Inhabitant who, const(ulong)[] known)
    {
        const guid = who.state.guid;
        bool[ulong] knows;
        foreach (k; known)
            knows[k] = true;

        // Its replica here, if any, becomes the player in its slot: those who saw it see the real one now.
        bool[uint] sawReplica;
        auto slot = slotFor(guid);
        if (slot != uint.max && at(slot).replica)
        {
            foreach (v; at(slot).viewers)
                sawReplica[v] = true;
            takeFromCell(slot);
            stopTicking(slot);
            auto e = &at(slot);
            e.object = null;
            e.mover = null;
            e.replica = false;
            --replicaCount_;
            e.player = who;
        }
        else
            slot = newEntity(Entity(guid, who));
        players ~= slot;
        place(slot, who.state.position);
        at(slot).visibilityAt = who.state.position;
        updateInterest(slot, who.state.position); // for peers, and for unloading idle cells
        const time = serverTime();

        // Players in sight: each pair gets what it does not have.
        bool[uint] inSight;
        UpdateData received;
        MapObject[] personalAfter; // shown with a view of their own, after their create blocks
        foreach (o; playerSlotsNear(who.state.position, settings.visibilityDistance))
        {
            if (o == slot)
                continue;
            auto other = at(o).player;
            inSight[o] = true;
            see(slot, o);
            see(o, slot);
            if (other.state.guid !in knows)
                received.append(other.appearanceFor(who, time));
            if (o !in sawReplica)
                deliverUpdate(other, who.appearanceFor(other, time));
        }
        foreach (o, _; sawReplica)
            if (o !in inSight)
            {
                unsee(o, slot);
                UpdateData forget;
                forget.addOutOfRange([guid]);
                deliverUpdate(at(o).player, forget);
            }

        // Objects in sight.
        foreach (o; objectSlotsNear(who.state.position, settings.visibilityDistance, load: true))
        {
            auto object = at(o).object;
            if (!objectVisibleTo(o, object, who, at(o).replica))
                continue;
            inSight[o] = true;
            see(slot, o);
            if (object.guid !in knows)
            {
                if (!received.empty && received.byteSize + object.appearance(time).byteSize > maxUpdatePacketBytes)
                {
                    deliverUpdate(who, received);
                    received = UpdateData.init;
                }
                received.append(object.appearance(time));
                personalAfter ~= object;
            }
        }
        if (!received.empty)
            deliverUpdate(who, received);
        foreach (object; personalAfter)
            personalize(who, object);

        // What the client has that is not in sight: out of range if this map holds it, lingering if not.
        ulong[] gone;
        foreach (k; known)
        {
            if (k == guid)
                continue;
            const s = slotFor(k);
            if (s != uint.max && s in inSight)
                continue;
            if (s != uint.max || !questSpawnVisible(who.state, k))
                gone ~= k;
            else
                at(slot).lingering ~= k;
        }
        if (gone.length)
        {
            UpdateData forget;
            forget.addOutOfRange(gone);
            deliverUpdate(who, forget);
        }
        if (at(slot).lingering.length)
            lingerUntil[guid] = MonoTime.currTime + lingerFor;
        replicatePlayer(who);
    }

    /// Whether `object` lingered for the player in `slot` (its client has it): now it is simply seen.
    private bool adoptLingering(uint slot, ulong object)
    {
        auto lingering = &at(slot).lingering;
        foreach (g; *lingering)
            if (g == object)
            {
                dropValue(*lingering, object);
                return true;
            }
        return false;
    }

    /// Lingering guids whose replica did not come in time go out of range on the client.
    private void expireLingering()
    {
        if (lingerUntil.length == 0)
            return;
        const now = MonoTime.currTime;
        ulong[] done;
        foreach (player, until; lingerUntil)
            if (now >= until)
            {
                done ~= player;
                const slot = slotFor(player);
                if (slot != uint.max && at(slot).player !is null && at(slot).lingering.length)
                {
                    UpdateData forget;
                    forget.addOutOfRange(at(slot).lingering);
                    deliverUpdate(at(slot).player, forget);
                    at(slot).lingering = null;
                }
            }
        foreach (player; done)
            lingerUntil.remove(player);
    }

    /// Puts a resting object back in the tick: something gave it something to do.
    void wake(ulong guid)
    {
        const slot = slotFor(guid);
        if (slot != uint.max && at(slot).mover !is null)
            startTicking(slot);
    }

    /**
     * What each cell holds, weighed for how much of the loop it takes: an object in the tick
     * `ticking`, a resting one `resting`, a player simulated here `player`. Replicas count for nothing
     * here: the node that simulates them weighs them.
     */
    void weighCells(uint ticking, uint resting, uint player, scope void delegate(ulong cell, ulong weight) sink)
    {
        ulong[ulong] weights;
        foreach (slot, ref e; entities)
        {
            if (e.replica || e.cell == noCell)
                continue;
            const weight = e.player !is null ? player : e.tickIndex != notTicking ? ticking : resting;
            weights[e.cell] = weights.get(e.cell, 0) + weight;
        }
        foreach (cell, weight; weights)
            sink(cell, weight);
    }

    /// Objects in the tick now (neither resting nor asleep).
    @property size_t tickingCount() const
    {
        return ticking.length;
    }

    /// Objects asleep on the timer wheel now.
    @property size_t sleepingCount() const
    {
        return sleeping;
    }

    /// An object moved; its cell follows, and who sees it once it has gone far enough.
    void objectRelocated(MapObject object)
    {
        const slot = objectSlot(object);
        if (slot == uint.max)
            return;
        const position = object.position;
        // A creature notices and is noticed at most once a second.
        if (auto creature = cast(Creature) object)
            if (clockMs >= at(slot).noticeAt)
            {
                at(slot).noticeAt = clockMs + aiRelocationNotifyDelay;
                creatureNoticing(creature, slot);
            }
        const key = cellKeyAt(position.x, position.y);
        if (at(slot).mover !is null && at(slot).cell != key)
        {
            takeFromCell(slot);
            putInCell(slot, key);
            replicate(slot, key);
            if (at(slot).interest.length)
                updateInterest(slot, position);
        }
        else if (objectCollision !is null && object.fields.type == TypeId.gameObject)
            updateObjectCollision(slot);
        if (distanceSquared(at(slot).visibilityAt, position) < settings.relocationLimit ^^ 2)
            return;
        at(slot).visibilityAt = position;
        updateObjectVisibility(object);
    }

    /**
     * A region was lost (`inside` says which cells): the objects that spawned there go, the players
     * who saw them are told they are out of range, and the cells may load again if regained.
     */
    void release(scope bool delegate(ulong cell) inside)
    {
        ulong[] gone;
        foreach (slot, ref e; entities)
            if (e.home != noCell && inside(e.home))
                gone ~= e.guid;
        forget(gone);
        ulong[] unloaded;
        foreach (cell, _; loadedCells)
            if (inside(cell))
                unloaded ~= cell;
        foreach (cell; unloaded)
            loadedCells.remove(cell);
    }

    /**
     * A region leaves for node `next` with its objects (`inside` says which cells are it):
     * each object homed there is written out by `save`, and stays here as a replica of `next`'s object,
     * so nobody who sees it notices; peers holding replicas of it will get `next`'s. Returns the bundle
     * (`dmangos.world.cluster.migration`) for `next`.
     */
    const(ubyte)[] migrateOut(scope bool delegate(ulong cell) inside, ushort next,
        scope Migrant delegate(MapObject) save, const(Migrant)[] timers = null)
    {
        uint[] leaving;
        foreach (slot, ref e; entities)
            if (e.home != noCell && inside(e.home))
                leaving ~= slot;
        Migrant[] migrants = timers.dup;
        foreach (slot; leaving)
        {
            if (!entities.holds(slot))
                continue;
            auto migrant = moveObjectOut(slot, next, save);
            if (migrant.kind != MigrantKind.none)
                migrants ~= migrant;
        }
        ulong[] cells;
        foreach (cell, _; loadedCells)
            if (inside(cell))
                cells ~= cell;
        foreach (cell; cells)
            loadedCells.remove(cell);
        return encodeBundle(cells, migrants);
    }

    /// A read-only migration bundle for a battleground checkpoint.
    package(dmangos.world) const(ubyte)[] snapshotObjects(scope Migrant delegate(MapObject) save)
    {
        Migrant[] migrants;
        foreach (slot, ref e; entities)
            if (e.home != noCell && !e.replica && e.object !is null)
            {
                auto migrant = save(e.object);
                if (migrant.kind == MigrantKind.none)
                    continue;
                migrant.home = e.home;
                migrants ~= migrant;
            }
        return encodeBundle(loadedCells.keys, migrants);
    }

    /// Captures one object and replaces its local simulation with a replica of the new owner.
    private Migrant moveObjectOut(uint slot, ushort next, scope Migrant delegate(MapObject) save)
    {
        auto object = at(slot).object;
        const home = at(slot).home;
        auto migrant = save(object);
        if (migrant.kind == MigrantKind.none)
            return migrant; // a player's corpse or pet stays here
        if (world !is null)
            world.objectLeft(this, object); // its state is in the migrant: what it held here goes
        migrant.home = home;
        clearInterest(slot);
        releaseCasterReplicas(slot);
        at(slot).home = noCell;
        at(slot).replicatedTo = null;
        if (auto source = cast(Replicable) object)
        {
            auto replica = makeReplica(object.guid, next, encodeState(source, serverTime()));
            auto e = &at(slot);
            e.object = replica;
            e.mover = replica;
            e.replica = true;
            ++replicaCount_;
            e.visibilityAt = replica.position;
            const cell = cellKeyAt(replica.position.x, replica.position.y);
            if (e.cell != cell)
            {
                takeFromCell(slot);
                putInCell(slot, cell);
            }
            startTicking(slot);
        }
        return migrant;
    }

    /**
     * A region arrives with its objects from its last owner: `restore` rebuilds each, which
     * replaces any replica of it in its slot (its viewers keep seeing it), and the cells it had loaded
     * count as loaded here.
     */
    void migrateIn(const(ubyte)[] bundle, scope MapObject delegate(const ref Migrant) restore)
    {
        ulong[] cells;
        Migrant[] migrants;
        decodeBundle(bundle, cells, migrants);
        foreach (cell; cells)
            loadedCells[cell] = true;
        foreach (ref m; migrants)
            moveObjectIn(m, restore);
    }

    /// Restores one object, retaining the slot and viewers of any existing replica.
    private void moveObjectIn(const ref Migrant m, scope MapObject delegate(const ref Migrant) restore)
    {
        auto object = restore(m);
        if (object is null)
            return;
        const guid = object.guid;
        const at_ = cellKeyAt(object.position.x, object.position.y);
        auto slot = slotFor(guid);
        if (slot != uint.max && at(slot).replica)
            becomeOwn(slot, object, m.home, at_);
        else
        {
            if (slot != uint.max)
            {
                // Spawned afresh here a moment ago (a gained cell loaded before its bundle was applied): the
                // migrant is the newer state. Its viewers see it go and come back as it really is.
                import dmangos.log : warning;

                warning!"migration: object %016X was spawned here afresh; the migrated one replaces it"(guid);
                forget([guid]);
            }
            slot = newEntity(Entity(guid, null, object, cast(Moving) object, replica: false, noCell, 0, m.home,
                object.position));
            putInCell(slot, at_);
        }
        if (at(slot).mover !is null)
            startTicking(slot);
        holdCreatureHere(object);
        if (auto creature = cast(Creature) object)
            if (creature.ai !is null)
            {
                if (creature.ai.inCombat)
                    trackCreatureCombat(creature, fighting: true);
                creature.ai.resumeSpellHandoff(this);
            }
        if (auto go = cast(GameObject) object)
            if (world !is null)
                world.objectScripts.noteTickingObject(go, this); // its script can resume ticking
        replicate(slot, at_);
        updateObjectVisibility(object);
    }

    /// A creature lease moves one spawn independently of the region containing its home.
    ubyte[] releaseCreatureLoan(ulong guid, ushort next, scope Migrant delegate(MapObject) save)
    {
        const slot = slotFor(guid);
        if (slot == uint.max || at(slot).replica)
            return null;
        auto migrant = moveObjectOut(slot, next, save);
        if (migrant.kind == MigrantKind.none)
            return null;
        if (!next)
            forget([guid]);
        return cast(ubyte[]) encodeBundle(null, [migrant]);
    }

    void giveCreatureHome(ulong guid, ulong cell)
    {
        const slot = slotFor(guid);
        if (slot != uint.max && !at(slot).replica)
            at(slot).home = cell;
    }

    /// Known unit replicas within the caller's assistance radius.
    Replica[] creatureReplicasNear(Position center, float range)
    {
        Replica[] result;
        foreach (slot; objectSlotsNear(center, range))
            if (auto replica = cast(Replica) at(slot).object)
                if (replica.fields.type == TypeId.unit)
                    result ~= replica;
        return result;
    }

    bool mayAskRemoteAssistance() const { return world !is null && world.lendsCreatures(this); }

    void askRemoteAssistance(Creature caller, UnitRef enemy, float radius)
    {
        if (mayAskRemoteAssistance())
            world.loans.askCreatureLoans(this, caller, enemy, radius);
    }

    /// Cells were gained: every player looks around again, so those near them load, and so do cells other nodes want.
    void ownershipGained()
    {
        foreach (slot; players.dup)
            if (entities.holds(slot) && at(slot).player !is null)
                updateVisibility(at(slot).player);
        foreach (cell, _; peerCells)
            loadCell(cell);
    }
}
