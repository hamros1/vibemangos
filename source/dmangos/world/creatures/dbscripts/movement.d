/**
 * The movement commands: walking to a place or the target, movement generators, facing.
 * Mixed into `DbScripts` (`dmangos.world.creatures.dbscripts`), whose imports it uses.
 */
module dmangos.world.creatures.dbscripts.movement;

mixin template DbScriptMovement()
{
    /**
     * `SCRIPT_COMMAND_MOVE_DYNAMIC` (CMaNGOS-tbc's 37: the cores' rule): walks to the target, or to a random point
     * `datalong2` to `datalong` from it, at a random angle, or at `o` (from the target's facing with the additional
     * flag), as `scriptMoveTo` walks to a point.
     */
    private void scriptMoveDynamic(const ref DbScriptStep step, Map map, Creature creature, ScriptThing target)
    {
        import std.math : cos, PI, sin;
        import std.random : uniform;

        const at = target.position;
        DbScriptStep to = step;
        to.dataint[0] = 0;
        to.datalong = 0;
        to.datalong2 = 0;
        to.datalong3 = 0;
        to.dataFlags &= ~ScriptFlag.commandAdditional;
        to.o = 0;
        float x = at.x, y = at.y;
        if (step.datalong)
        {
            const most = cast(float) step.datalong, least = step.datalong2 < step.datalong ? step.datalong2 : 0f;
            const distance = least < most ? uniform(least, most, map.random) : most;
            float angle = step.o != 0 ? step.o : uniform(0f, 2 * PI, map.random);
            if (step.o != 0 && (step.dataFlags & ScriptFlag.commandAdditional))
                angle += at.orientation;
            x += distance * cos(angle);
            y += distance * sin(angle);
        }
        to.x = x;
        to.y = y;
        to.z = at.z;
        scriptMoveTo(to, map, creature, ScriptThing.init);
    }

    /**
     * `SCRIPT_COMMAND_MOVE_TO`: walks to the step's point (its relay script once there), or back to
     * its spawn point; turns where it stands when the point is none; with the additional flag, is
     * there at once.
     */
    private void scriptMoveTo(const ref DbScriptStep step, Map map, Creature creature, ScriptThing target)
    {
        import dmangos.vmap.math : Vector3;
        import dmangos.world.creatures.motion : launch, PointMovement, stopMoving;
        import dmangos.protocol.movement : monsterStop;
        import dmangos.world.objects.spline : MoveSpline;
        import dmangos.world.session.opcodes : Opcode;

        const here = creature.spline.finalized ? creature.position : creature.spline.position;
        Vector3 to = Vector3(step.x, step.y, step.z);
        float facing = step.o;
        if (step.dataint[0] == 1 || step.dataint[0] == 2)
        {
            const s = creature.spawn;
            to = Vector3(s.x, s.y, s.z);
            facing = s.orientation;
        }
        else if ((to.x == 0 && to.y == 0 && to.z == 0)
            || distanceSq(here, Position(to.x, to.y, to.z)) < 0.01f * 0.01f)
        {
            // Just turn round.
            if (creature.spline.finalized)
                launch(creature, map, [Vector3(here.x, here.y, here.z), Vector3(here.x, here.y, here.z)], Yes.walk, step.o);
            return;
        }
        if (step.dataFlags & ScriptFlag.commandAdditional)
        {
            // Teleported there, on the same map
            stopMoving(creature, map);
            creature.movement.position = Position(to.x, to.y, to.z, step.o != 0 ? step.o : here.orientation);
            map.objectRelocated(creature);
            map.sendToObservers(creature.guid, monsterStop(creature.guid, creature.position, creature.spline.id));
            return;
        }
        // Walking, unless told to run (`FORCED_MOVEMENT_RUN`, or a travel speed: a charge).
        const walk = step.datalong3 != 2 && step.datalong2 == 0;
        auto previous = creature.generator;
        if (auto point = cast(PointMovement) previous)
            previous = point.after;
        auto move = new PointMovement(to, facing == 0 ? float.nan : facing, walk, previous);
        move.relay = step.datalong;
        move.relayTarget = target.guid;
        creature.generator = move;
        move.initialize(creature, map);
        map.wake(creature.guid);
    }

    /// `executeScriptCommand`'s `movement`.
    private void movementCommand(ScriptCall call)
    {
        if (call.step.command == ScriptCommand.moveDynamic)
        {
            if (call.creature !is null && call.target.exists)
                scriptMoveDynamic(*call.step, call.map, call.creature, call.target);
            return;
        }
        with (call)
        {
            // `MovementType`: 0 standing, 1 wandering (so far, or as its spawn says), 2 a path round and round,
            // 4 a path there and back: path `datalong2` (0: its own), of `waypoint_path` if `datalong3` has 2.
            import dmangos.world.creatures.motion : idleMovement, MotionType, WanderMovement, WaypointMovement;
            import dmangos.vmap.math : Vector3;

            if (creature is null)
                return;
            const s = creature.spawn;
            switch (step.datalong)
            {
            case MotionType.idle:
                creature.generator = idleMovement();
                break;
            case MotionType.random:
                creature.generator = new WanderMovement(Vector3(s.x, s.y, s.z),
                    step.datalong2 ? float(step.datalong2) : s.wanderDistance, randomRun: false);
                break;
            case MotionType.waypoint, MotionType.linearWaypoint:
                const fromTable = (step.datalong3 & 2) != 0;
                const path = context.worldData.waypoints.pathFor(s.entry, s.guid, step.datalong2, fromTable);
                if (path.length == 0)
                    return;
                creature.generator = new WaypointMovement(path, step.datalong == MotionType.linearWaypoint,
                    step.datalong2, fromTable);
                break;
            default:
                return;
            }
            creature.generator.initialize(creature, map);
            map.wake(creature.guid);
            return;
        }
    }

    /// `executeScriptCommand`'s `setFacing`.
    private void setFacingCommand(ScriptCall call)
    {
        with (call)
        {
            if (creature is null || !target.exists)
                return;
            import std.math : atan2;
            import dmangos.vmap.math : Vector3;
            import dmangos.world.creatures.motion : launch;

            const from = creature.position, to = target.position;
            const facing = step.datalong ? creature.spawn.orientation : atan2(to.y - from.y, to.x - from.x);
            if (creature.spline.finalized
                && launch(creature, map, [Vector3(from.x, from.y, from.z), Vector3(from.x, from.y, from.z)], Yes.walk, facing))
                map.wake(creature.guid);
            return;
        }
    }
}
