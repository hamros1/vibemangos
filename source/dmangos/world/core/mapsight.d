/**
 * What a map's players see: the cells each is interested in, where it sees from, and who and what it sees.
 * Mixed into `Map` (`dmangos.world.core.map`), whose imports it uses.
 */
module dmangos.world.core.mapsight;

mixin template MapSight()
{
    // -----------------------------------------------------------------------
    // Interest, sight and visibility
    // -----------------------------------------------------------------------

    private enum sendsExtraAuraDurations = byVersion!(0, 1, 0);

    private Packet auraDurationsFor(Inhabitant viewer, ulong target)
    {
        if (auto set = unit(target).auraSet)
            return set.extraDurationsFor(target, viewer.state.guid);
        return Packet.init;
    }

    private void queueAuraDurations(Inhabitant viewer, ulong target, ref Packet[] after)
    {
        const durations = auraDurationsFor(viewer, target);
        if (durations.body_.length)
            after ~= durations;
    }

    private void sendAuraDurations(Inhabitant viewer, ulong target)
    {
        const durations = auraDurationsFor(viewer, target);
        if (durations.body_.length)
            viewer.deliver(durations);
    }

    /// The cells a local player or fighting creature is near now; the map's interest follows.
    void updateInterest(uint slot, Position position)
    {
        const eye = at(slot).eye;
        observeCells(slot, position, settings.visibilityDistance, at(slot).farSeeing ? &eye : null);
    }

    /// A ground effect observes its occupied cells even if its caster moves away from them.
    package(dmangos.world) void observeGroundArea(MapObject spot, float radius)
    {
        if (replicator !is null)
        {
            const slot = objectSlot(spot);
            if (slot != uint.max)
                observeCells(slot, spot.position, radius);
        }
    }

    private void observeCells(uint slot, Position position, float radius, scope const(Position)* eye = null)
    {
        ulong[] near;
        foreach (cell; cellKeysNear(position, radius))
            near ~= cell;
        if (eye !is null)
            foreach (cell; cellKeysNear(*eye, radius))
                if (!near.canFind(cell))
                    near ~= cell;
        auto had = at(slot).interest;
        foreach (cell; near)
            if (!had.canFind(cell))
                if (localInterest.require(cell, 0)++ == 0)
                {
                    if (!interestRemoved.remove(cell))
                        interestAdded[cell] = true;
                }
        foreach (cell; had)
            if (!near.canFind(cell))
                dropInterest(cell);
        at(slot).interest = near;
    }

    private void clearInterest(uint slot)
    {
        foreach (cell; at(slot).interest)
            dropInterest(cell);
        at(slot).interest = null;
    }

    void dropInterest(ulong cell)
    {
        if (auto count = cell in localInterest)
            if (--*count == 0)
            {
                localInterest.remove(cell);
                if (!interestAdded.remove(cell))
                    interestRemoved[cell] = true;
            }
    }

    /// Puts a player in its cell; whether the cell changed.
    bool place(uint slot, Position position)
    {
        const key = cellKeyAt(position.x, position.y);
        if (at(slot).cell == key)
            return false;
        takeFromCell(slot);
        putInCell(slot, key);
        return true;
    }

    /// Keep interest at the last eye position while its replica arrives at this node.
    package(dmangos.world) void retainEye(ulong viewer, ulong target, Position position)
    {
        const slot = slotFor(viewer);
        if (slot == uint.max)
            return;
        at(slot).eyeGuid = target;
        at(slot).eyeUntil = clockMs + 2_000;
        at(slot).eye = position;
    }

    /// Where the player in `slot` sees from (`eyeOf`, as of its last `updateVisibility`).
    private Position sightOf(uint slot)
    {
        return at(slot).farSeeing ? at(slot).eye : at(slot).player.state.position;
    }

    /// Whether the player in `viewer` sees as far as `position` (`visibilityDistance` from where it sees from).
    private bool inSightOf(uint viewer, Position position)
    {
        return distanceSquared(sightOf(viewer), position) <= settings.visibilityDistance ^^ 2;
    }

    /// Who sees whom, for every player near `who`, both ways.
    void updateVisibility(Inhabitant who)
    {
        const slot = slotFor(who.state.guid);
        bool far;
        bool symmetric;
        const eye = updateEye(who, slot, far, symmetric);
        updateInterest(slot, who.state.position); // for peers, and for unloading idle cells

        // Who is in sight: sets kept by the map (their memory reused), emptied again on the way out. Not
        // reentered: nothing it calls updates another player's visibility.
        assert(!updatingVisibility, "updateVisibility reentered: its sets are the map's");
        updatingVisibility = true;
        scope (exit)
            updatingVisibility = false;
        const time = serverTime();
        ulong[] gone; // what `who` forgets, in one block at the end
        updatePlayerSight(who, slot, eye, far, symmetric, time, gone);
        updateObjectSight(who, slot, eye, time, gone);

        if ((questSpawnPhases.length || spawnPhaseMasks.length || instancePhaseMasks.length)
            && at(slot).lingering.length)
        {
            import std.algorithm.mutation : SwapStrategy, remove;

            at(slot).lingering = at(slot).lingering.remove!((ulong g) {
                if (questSpawnVisible(who.state, g))
                    return false;
                gone ~= g;
                return true;
            }, SwapStrategy.unstable);
        }

        if (gone.length == 0)
            return;
        UpdateData forgetAll;
        forgetAll.addOutOfRange(gone);
        deliverUpdate(who, forgetAll);
    }

    /**
     * The players in sight of `who` and those who see it, each way on its own: newly in sight get each other's
     * create blocks, those out of sight forget (`who` through `gone`).
     */
    private void updatePlayerSight(Inhabitant who, uint slot, Position eye, bool far, bool symmetric, uint time, ref ulong[] gone)
    {
        auto near = borrowList();
        scope (exit)
            giveBackList(near);
        playerSlotsInto(who.state.position, settings.visibilityDistance, near);
        // What `who` sees is near its eye; who sees `who`, near where it stands (the same, unless far-seeing).
        auto seenNear = near;
        if (far)
        {
            seenNear = borrowList();
            playerSlotsInto(eye, settings.visibilityDistance, seenNear);
        }
        scope (exit)
            if (far)
                giveBackList(seenNear);
        alias inSight = playersInSight;
        foreach (o; seenNear)
            if (o != slot)
                inSight.add(o);
        scope (exit)
            foreach (o; seenNear)
                inSight.remove(o);

        // Newly in sight, each way on its own (a ghost and the living do not see each other alike,
        // `playerSees`): `who` gets the others' create blocks a packet's worth at a time; they get `who`'s,
        // built and compressed once for each kind of viewer (a crowd is one kind).
        UpdateData received;
        static if (sendsExtraAuraDurations)
            Packet[] timersAfter;
        UpdatePacket[uint] shown;
        void iSeeIt(uint o, bool iSee)
        {
            if (iSee)
            {
                see(slot, o);
                const block = at(o).player.appearanceFor(who, time);
                if (!received.empty && received.byteSize + block.byteSize > maxUpdatePacketBytes)
                {
                    deliverUpdate(who, received);
                    received = UpdateData.init;
                }
                received.append(block);
                static if (sendsExtraAuraDurations)
                    queueAuraDurations(who, at(o).guid, timersAfter);
            }
        }
        void itSeesMe(uint o, bool sees)
        {
            if (sees)
            {
                see(o, slot);
                auto other = at(o).player;
                const kind = who.appearanceKind(other);
                auto packet = kind in shown;
                if (packet is null)
                    packet = &(shown[kind] = who.appearanceFor(other, time).build(compression));
                deliverBuilt(other, *packet);
                static if (sendsExtraAuraDurations)
                    sendAuraDurations(other, who.state.guid);
            }
        }
        foreach (o; seenNear)
        {
            if (o == slot)
                continue;
            // Only `who`'s own set is read for a pair already known (the other's entry is a cache miss each).
            const iSee = !at(slot).known[o] && (symmetric || playerSeesSlot(slot, o));
            iSeeIt(o, iSee);
            if (!far) // the same players see `who`
                itSeesMe(o, symmetric ? iSee : !at(o).known[slot] && (!at(o).farSeeing
                    || inSightOf(o, who.state.position)) && playerSeesSlot(o, slot));
        }
        if (far)
            foreach (o; near)
                if (o != slot)
                    itSeesMe(o, !at(o).known[slot] && (!at(o).farSeeing || inSightOf(o, who.state.position))
                        && playerSeesSlot(o, slot));
        if (!received.empty)
            deliverUpdate(who, received);
        static if (sendsExtraAuraDurations)
            foreach (timers; timersAfter)
                who.deliver(timers);
        forgetInvisiblePlayers(who, slot, far, symmetric, gone);
    }

    /// `who` forgets invisible players in one block. Viewers that lose sight of `who` forget it as well.
    private void forgetInvisiblePlayers(Inhabitant who, uint slot, bool far, bool symmetric, ref ulong[] gone)
    {
        const guid = who.state.guid;
        auto knownPlayers = borrowList();
        scope (exit)
            giveBackList(knownPlayers);
        knownInto(slot, wantPlayers: true, knownPlayers);
        void forgetMe(uint v)
        {
            unsee(v, slot);
            UpdateData forget;
            forget.addOutOfRange([guid]);
            deliverUpdate(at(v).player, forget);
        }
        foreach (o; knownPlayers)
            if (!playersInSight[o] || (!symmetric && !playerSeesSlot(slot, o)))
            {
                gone ~= at(o).guid;
                unsee(slot, o);
                if (symmetric && at(o).known[slot])
                    forgetMe(o); // it saw `who` too
            }
        if (!symmetric)
        {
            auto watching = borrowList();
            scope (exit)
                giveBackList(watching);
            foreach (v; at(slot).viewers)
                if (at(v).player !is null)
                    watching ~= v;
            foreach (v; watching)
                if (!(far || at(v).farSeeing ? inSightOf(v, who.state.position) : playersInSight[v] != 0)
                        || !playerSeesSlot(v, slot))
                    forgetMe(v);
        }
    }

    /// The creatures and game objects in sight of `who`'s eye: those newly in sight shown, those out of it in `gone`.
    private void updateObjectSight(Inhabitant who, uint slot, Position eye, uint time, ref ulong[] gone)
    {
        // In packets of a few dozen.
        auto nearObjects = borrowList();
        scope (exit)
            giveBackList(nearObjects);
        objectSlotsInto(eye, settings.visibilityDistance, nearObjects, load: true);
        scope (exit)
            foreach (o; nearObjects)
                objectsInSight.remove(o);
        UpdateData created;
        MapObject[] personalAfter; // shown with a view of their own, after their create blocks
        foreach (o; nearObjects)
        {
            auto object = at(o).object;
            if (!objectVisibleTo(o, object, who, at(o).replica))
                continue;
            objectsInSight.add(o);
            if (!see(slot, o))
                continue;
            if (adoptLingering(slot, object.guid))
                continue;
            const block = object.appearance(time);
            if (!created.empty && (created.blockCount >= maxBlocksPerPacket
                || created.byteSize + block.byteSize > maxUpdatePacketBytes))
            {
                deliverUpdate(who, created);
                created = UpdateData.init;
            }
            created.append(block);
            if (object.fields.type == TypeId.player || cast(PerViewer) object !is null
                    || (sendsExtraAuraDurations && cast(Creature) object !is null))
                personalAfter ~= object;
        }
        if (!created.empty)
            deliverUpdate(who, created);
        foreach (object; personalAfter)
        {
            personalize(who, object);
            static if (sendsExtraAuraDurations)
                sendAuraDurations(who, object.guid);
        }
        auto knownObjects = borrowList();
        scope (exit)
            giveBackList(knownObjects);
        knownInto(slot, wantPlayers: false, knownObjects);
        foreach (o; knownObjects)
            if (!objectsInSight[o])
            {
                gone ~= at(o).guid;
                unsee(slot, o);
            }
    }

    /// The guids of the objects `who`'s client has been told of.
    package(dmangos.world) ulong[] objectsKnownTo(Inhabitant who)
    {
        ulong[] guids;
        const slot = slotFor(who.state.guid);
        if (slot != uint.max)
            foreach (k; at(slot).known)
                if (at(k).object !is null)
                    guids ~= at(k).guid;
        return guids;
    }

    /// An object moved: players it came near get it, those it left lose it.
    void updateObjectVisibility(MapObject object)
    {
        const slot = objectSlot(object);
        if (slot == uint.max)
            return;
        const guid = object.guid;
        foreach (p; playerSlotsNear(object.position, settings.visibilityDistance))
        {
            auto who = at(p).player;
            if (at(p).known[slot] || (at(p).farSeeing && !inSightOf(p, object.position))
                    || !objectVisibleTo(slot, object, who, at(slot).replica))
                continue;
            see(p, slot);
            if (adoptLingering(p, guid))
                continue; // the client has it already (it came from another node with it)
            deliverUpdate(who, object.appearance(serverTime()));
            personalize(who, object);
            static if (sendsExtraAuraDurations)
                sendAuraDurations(who, object.guid);
        }
        foreach (p; at(slot).viewers.dup)
            if (!inSightOf(p, object.position)
                || ((at(slot).replica || guid in concealedTraps
                    || phasedSpawn(guid))
                    && !objectVisibleTo(slot, object, at(p).player, at(slot).replica)))
            {
                unsee(p, slot);
                UpdateData forget;
                forget.addOutOfRange([guid]);
                deliverUpdate(at(p).player, forget);
            }
    }

    /// The keys of the cells that can hold something within `range` yards of `center`, row by row.
    static auto cellKeysNear(Position center, float range)
    {
        import std.algorithm.iteration : joiner, map;
        import std.range : iota;

        const reach = cast(int)(range / cellSize) + 1;
        const cx = cellCoordinate(center.x), cy = cellCoordinate(center.y);
        return iota(cx - reach, cx + reach + 1)
            .map!(x => iota(cy - reach, cy + reach + 1).map!(y => cellKey(x, y)))
            .joiner;
    }

    static float distanceSquared(Position a, Position b) pure nothrow @nogc @safe
    {
        return a.distanceSq(b);
    }
}
