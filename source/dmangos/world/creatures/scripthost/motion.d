/**
 * Where a script sends its creature, or another here: points, paths, following, facing (`CreatureMotionHost`).
 * Mixed into `dmangos.world.creatures.scripthost.CreatureScripting`.
 */
module dmangos.world.creatures.scripthost.motion;

/// See the module documentation.
mixin template ScriptMotion()
{
    import dmangos.scripting.api;
    import dmangos.scripting.api : Waypoint;

    void hostHoldFacing(bool on)
    {
        facingHeld = on;
        me.values.setTarget(on ? 0UL : victim);
    }

    void hostFaceAngle(float facing)
    {
        import std.math : PI;

        if (world_ is null)
            return;
        while (facing < 0)
            facing += 2 * PI;
        while (facing >= 2 * PI)
            facing -= 2 * PI;
        scriptFaceTo(facing);
    }

    void hostMoveTo(Location at, uint point, bool run)
    {
        moveOrdered(at, point, run, 0);
    }

    /// `hostMoveTo`, for itself or for creature `orderedBy`'s script, which hears of the arrival.
    private void moveOrdered(Location at, uint point, bool run, ulong orderedBy)
    {
        import dmangos.vmap.math : Vector3;
        import dmangos.world.creatures.motion : PointMovement;

        auto move = new PointMovement(Vector3(at.x, at.y, at.z), at.orientation, !run, null);
        move.notifyScript = true;
        move.arrivalPoint = point;
        move.orderedBy = orderedBy;
        if (inCombat_ || evadingHome)
        {
            outOfCombat = move; // where it goes once home from the fight
            return;
        }
        me.generator = move;
        if (world_ !is null)
        {
            move.initialize(me, world_);
            world_.wake(me.guid);
        }
    }

    bool hostMoving()
    {
        import dmangos.world.creatures.motion : PointMovement;

        return !me.spline.finalized || cast(PointMovement) me.generator !is null
            || cast(PointMovement) outOfCombat !is null;
    }

    bool hostWaypoint(size_t index, out Waypoint point)
    {
        const path = lore is null ? null : lore.escortPath(me.spawn.entry);
        if (index >= path.length)
            return false;
        point = path[index];
        return true;
    }

    size_t hostWaypointCount()
    {
        return lore is null ? 0 : lore.escortPath(me.spawn.entry).length;
    }

    ActionResult hostMoveOther(EntityRef creature, Location at, uint point, bool run)
    {
        if (world_ is null)
            return ActionResult.notHere;
        if (creature.guid == me.guid)
        {
            hostMoveTo(at, point, run);
            return ActionResult.ok;
        }
        auto other = world_.creatureAt(creature.guid);
        if (other is null || other.ai is null)
            return ActionResult.notHere;
        if (!other.alive)
            return ActionResult.notAllowed;
        other.ai.moveOrdered(at, point, run, other.summon.summoner == me.guid ? me.guid : 0);
        return ActionResult.ok;
    }

    void hostFace(EntityRef target)
    {
        if (world_ !is null)
            scriptFace(target.guid, false);
    }

    ActionResult hostMovementScriptOf(EntityRef who, uint id)
    {
        if (world_ is null || id == 0)
            return ActionResult.notHere;
        auto creature = who.guid == me.guid ? me : world_.creatureAt(who.guid);
        if (creature is null)
            return ActionResult.notHere;
        world_.waypointScript(creature, id);
        return ActionResult.ok;
    }

    void hostMovementScript(uint id)
    {
        if (world_ !is null && id)
            world_.waypointScript(me, id);
    }

    ActionResult hostFollowOf(EntityRef creature, EntityRef leader, float distance, float angle)
    {
        auto who = scriptCreature(creature);
        if (who is null || !who.alive)
            return ActionResult.notHere;
        who.ai.hostFollow(leader, distance, angle);
        return ActionResult.ok;
    }

    ActionResult hostWalkPathOf(EntityRef creature, uint pathId, bool run)
    {
        auto who = scriptCreature(creature);
        if (who is null || !who.alive)
            return ActionResult.notHere;
        who.ai.hostWalkPath(pathId, run);
        return ActionResult.ok;
    }

    ActionResult hostWalkPathFrom(EntityRef creature, uint point, uint pathId, bool run)
    {
        auto who = scriptCreature(creature);
        if (who is null || !who.alive)
            return ActionResult.notHere;
        who.ai.scriptWalkPath(pathId, run, point, byEntry: true);
        return ActionResult.ok;
    }

    ActionResult hostFaceAngleOf(EntityRef creature, float facing)
    {
        auto who = scriptCreature(creature);
        if (who is null || !who.alive || who.ai is null)
            return ActionResult.notHere;
        if (who.ai.inCombat)
            return ActionResult.notAllowed;
        who.ai.hostFaceAngle(facing);
        return ActionResult.ok;
    }

    bool hostTableWaypoint(uint path, size_t index, out Waypoint point)
    {
        const nodes = lore is null || lore.worldData.waypoints is null ? null : lore.worldData.waypoints.path(path);
        if (index >= nodes.length)
            return false;
        const n = nodes[index];
        point = Waypoint(Location(n.x, n.y, n.z, n.orientation), n.delay, n.scriptId);
        return true;
    }

    size_t hostTableWaypointCount(uint path)
    {
        return lore is null || lore.worldData.waypoints is null ? 0 : lore.worldData.waypoints.path(path).length;
    }

    void hostWalkTablePathFrom(uint pathId, uint from, bool run)
    {
        scriptWalkPath(pathId, run, from, byEntry: false, fromTable: true);
    }

    ActionResult hostPausePathOf(EntityRef creature, bool paused)
    {
        import dmangos.world.creatures.motion : WaypointMovement;

        auto who = scriptCreature(creature);
        if (who is null || world_ is null)
            return ActionResult.notHere;
        auto path = cast(WaypointMovement) who.generator;
        if (path is null)
            path = cast(WaypointMovement) who.ai.outOfCombat; // (it fights: its path once home)
        if (path is null)
            return ActionResult.notAllowed;
        path.paused = paused;
        world_.wake(who.guid);
        return ActionResult.ok;
    }

    void hostFollow(EntityRef leader, float distance, float angle)
    {
        import dmangos.world.creatures.motion : FollowMovement, idleMovement;

        MovementGenerator next = leader ? new FollowMovement(leader.guid, distance, angle) : idleMovement();
        if (inCombat_ || evadingHome)
        {
            outOfCombat = next; // how it moves once home from the fight
            return;
        }
        me.generator = next;
        if (world_ !is null)
        {
            if (!leader)
                stopMoving(me, world_);
            next.initialize(me, world_);
            world_.wake(me.guid);
        }
    }

    void hostTeleport(Location at)
    {
        import dmangos.world.creatures.motion : stopMoving;
        import dmangos.protocol.movement : monsterStop;

        if (world_ is null)
            return;
        stopMoving(me, world_);
        me.movement.position = Position(at.x, at.y, at.z, at.orientation);
        world_.sendToObservers(me.guid, monsterStop(me.guid, me.position, me.spline.id));
        if (auto map = world_)
            map.objectRelocated(me);
    }

    /// It turns to `facing` (radians), where it stands (CMaNGOS's `SetFacingTo`).
    void scriptFaceTo(float facing)
    {
        import dmangos.vmap.math : Vector3;
        import dmangos.world.creatures.motion : launch;
        import std.typecons : Yes;

        const p = me.position;
        launch(me, world_, [Vector3(p.x, p.y, p.z), Vector3(p.x, p.y, p.z)], Yes.walk, facing);
    }

    void hostFlying(bool on)
    {
        import dmangos.world.creatures.motion : fallToGround;
        import dmangos.world.objects.movement : MovementFlags;

        const wasFlying = me.flyingMovement;
        me.scriptFlying = on;
        if (on)
            me.movement.flags |= MovementFlags.levitating;
        else
        {
            me.movement.flags &= ~MovementFlags.levitating;
            if (wasFlying && world_ !is null)
                fallToGround(me, world_);
        }
    }

    void hostRooted(bool on)
    {
        if (world_ !is null)
            scriptImmobilized(on, combatOnly: true);
        else
            me.scriptRooted = on;
    }

    void hostMoveNow(Location at, uint point, bool run)
    {
        import dmangos.vmap.math : Vector3;
        import dmangos.world.creatures.motion : PointMovement;

        if (evadingHome || !me.alive)
            return;
        if (!inCombat_)
            return hostMoveTo(at, point, run);
        auto move = new PointMovement(Vector3(at.x, at.y, at.z), at.orientation, !run, null);
        move.notifyScript = true;
        move.arrivalPoint = point;
        me.generator = move;
        if (world_ !is null)
        {
            move.initialize(me, world_);
            world_.wake(me.guid);
        }
    }

    void hostWalkPath(uint pathId, bool run) { scriptWalkPath(pathId, run, 0, byEntry: false); }

    void hostWalkTablePath(uint pathId, bool run) { scriptWalkPath(pathId, run, 0, byEntry: false, fromTable: true); }

    void hostWalkScriptPath(uint pathId, bool run) { scriptWalkPath(pathId, run, 0, byEntry: true, fromScript: true); }

    void hostWander(float radius) { scriptChangeMovement(1, cast(int) radius, asDefault: true); }

    /// Its path `pathId` (`hostWalkPath`; `byEntry`: its entry's, not its spawn's own; `fromTable`: the `waypoint_path`
    /// path of that id, no creature's; `fromScript`: its entry's `script_waypoint` path), heading first for its point
    /// `from` (0: its first).
    package void scriptWalkPath(uint pathId, bool run, uint from, bool byEntry, bool fromTable = false,
        bool fromScript = false)
    {
        import dmangos.world.creatures.motion : WaypointGait, WaypointMovement, WaypointNode;

        const store = lore is null ? null : lore.worldData.waypoints;
        const(WaypointNode)[] path = lore is null ? null : fromScript
            ? (store is null ? null : store.scriptPath(me.spawn.entry, pathId)) : !fromTable
            ? lore.creaturePath(me.spawn.entry, byEntry ? 0 : me.spawn.guid, pathId)
            : store is null ? null : store.path(pathId);
        if (path.length == 0)
            return;
        if (run)
        {
            auto running = path.dup;
            foreach (ref node; running)
                if (node.gait == WaypointGait.default_)
                    node.gait = WaypointGait.run;
            path = running;
        }
        auto next = new WaypointMovement(path, linear: false, pathId);
        if (from)
            next.startAt(from);
        if (inCombat_ || evadingHome)
        {
            outOfCombat = next; // once home from the fight
            return;
        }
        me.generator = next;
        if (world_ !is null)
        {
            next.initialize(me, world_);
            world_.wake(me.guid);
        }
    }

    ActionResult hostSendHome(EntityRef creature)
    {
        auto c = creature.guid == me.guid ? me : scriptCreature(creature);
        if (c is null || !c.alive || lore is null || world_ is null)
            return ActionResult.notHere;
        if (c.ai.inCombat)
            return ActionResult.notAllowed;
        lore.sendCreatureHome(world_, c);
        return ActionResult.ok;
    }
}
