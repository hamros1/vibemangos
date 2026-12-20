/**
 * A player's movement: its packets checked (speed, falls) and relayed, the unit it moves, elevators it rides.
 */
module dmangos.world.session.movementhandlers;

import dmangos.world.vehicles.vehicle : carryPassengers, dismissFromVehicle, ejectPassenger, stepSeat, switchSeat;
import dmangos.world.vehicles.playervehicle : carryMountedPassengers, requestMountSeat, riddenMount;
import dmangos.clientversion : byVersion, isTbc, isWotlk;
import dmangos.protocol.movement : ClientMove, ClientMoveTimeSkipped, ClientNotActiveMover, ServerMoveTimeSkipped,
    heartbeat, movementRelay;
import dmangos.protocol.packet : ClientGuid, packet;
import dmangos.world.social.tradehandlers : Trading;
import std.typecons : Yes;
import dmangos.protocol.unit : mountSpecialAnim;


final class PlayerMovement
{
    import dmangos.world.spells.aurahandlers : PlayerAuras;
    import dmangos.world.spells.crowdcontrol : CrowdControl;
    import dmangos.world.character.exploration : Explorer;
    import dmangos.world.character.moveorders : MoveOrders;
    import dmangos.world.creatures.pethandlers : Pets;
    import dmangos.world.spells.spellhandlers : Spells;
    import dmangos.world.character.environment : Surroundings;
    import dmangos.world.character.taxihandlers : Taxi;
    import dmangos.world.character.teleport : Travel;
    import dmangos.world.character.roles : peer, PlayerSelf;
    import dmangos.log;
    import dmangos.world.social.group : GroupUpdate;
    import dmangos.world.objects.movement : MovementFlags, MovementInfo, MoveType, movingOrTurning, Position;
    import dmangos.protocol.opcodes;
    import dmangos.world.session.packets;
    import dmangos.world.spells.auras : AuraInterrupt;
    import dmangos.world.character.teleport : Teleport;
    import dmangos.protocol.updatefields : UNIT_FIELD_BYTES_1;
    import dmangos.log : warning;
    import dmangos.protocol.unit : ServerStandStateUpdate;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : MovementFlags;
    import dmangos.protocol.opcodes : movementOpcodes;
    import dmangos.protocol.unit : ClientStandStateChange;
    import core.time : MonoTime;
    import dmangos.world.objects.movement : MovementInfo;
    import dmangos.protocol.opcodes : Opcode;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.character : Character;
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    import dmangos.world.objects.ships : Ships;
    import dmangos.world.social.group : Groups;
    import dmangos.world.session : Handles, WorldState;
    import dmangos.bytes;

    private PlayerSelf me;
    private Character character; // the whole player, for what takes it
    // The player's other parts it calls (`handPeers`).
    @peer private
    {
        PlayerAuras auras;
        CrowdControl crowdControl;
        Explorer explorer;
        MoveOrders moveOrders;
        Pets pets;
        Spells spells;
        Surroundings surroundings;
        Taxi taxi;
        Travel travel;
    }

    // What it uses of the world, handed at construction.
    private WorldEnvironment env;
    private Ships fleet;
    private Groups groups;

    // The movement check: where the player was, and when.
    package(dmangos.world) Position checkpoint;
    package(dmangos.world) MonoTime checkpointTime;
    private Trading trading;
    /// Where a root or stun found the player (NaN: none holds it): a client moving on from there is put back.
    private Position heldAt = Position(float.nan, float.nan, float.nan);
    private Position groupPositionAt; // where group members out of sight last heard the player was

    ///
    this(Character me, WorldEnvironment env, Ships fleet, Groups groups, Trading trading)
    {
        this.trading = trading;
        this.me = me;
        this.character = me;
        this.env = env;
        this.fleet = fleet;
        this.groups = groups;
    }

    private ulong boardedShip;           // Classic needs its ship refreshed after the first clock skip

    private ulong alignedElevator;       // the latest client position agreed with this platform

    private MonoTime lastElevatorMotion;

    @Handles(movementOpcodes, WorldState.inWorld)
    void handleMovement(const ClientMove move, Opcode opcode)
    {
        const movement = move.movement;
        // Possessing a creature or a player (Mind Control, Eyes of the Beast), the client moves it, not the player.
        if (pets.activeMover)
            return moveMover(movement, opcode);
        // Possessed, its client moves nothing: its possessor's does.
        if (crowdControl.playerPossessor)
            return;
        if (!takeMovement(movement, opcode))
            return;
        // Those who see the player see it move: the same opcode, with the mover's guid and the server's time.
        relayMovement(opcode, movement);
        movedOn(movement, opcode);
    }

    /**
     * `CMSG_MOVE_FALL_RESET`: a jump that hit something on the way up comes down sooner. Taken like any move,
     * but not shown to others: their clients have no handler for it (CMaNGOS).
     */
    @Handles(Opcode.CMSG_MOVE_FALL_RESET, WorldState.inWorld)
    void handleMoveFallReset(const ClientMove move)
    {
        const movement = move.movement;
        if (takeMovement(movement, Opcode.CMSG_MOVE_FALL_RESET))
            movedOn(movement, Opcode.CMSG_MOVE_FALL_RESET);
    }

    /**
     * The first half of taking a client's move (its movement packets, and the acknowledgements that carry one:
     * CMaNGOS `ProcessMovementInfo`): checked, a landing's fall damage, then the player's movement. False if it
     * is not taken (nothing more is done with it). After showing it to others, `movedOn` does the rest.
     */
    package(dmangos.world) bool takeMovement(const MovementInfo movement, Opcode opcode)
    {
        // In flight, feared or disoriented the server moves the player (the client may still send heartbeats).
        if (taxi.flying || !crowdControl.inControl)
            return false;
        if (riddenMount(character) !is null)
            return false;
        // A position the client cannot be at.
        const p = movement.position;
        if (!env.clientData.isValidMapCoord(me.state.mapId, p.x, p.y, p.z, p.orientation))
        {
            warning!"%s: '%s' sent an invalid position; disconnecting"(me.remoteAddress, me.state.name);
            character.disconnect();
            return false;
        }
        // Until the client confirms a teleport, its movement packets are from before it; a player
        // logging out is rooted.
        if (travel.teleporting != Teleport.none || character.loggingOut)
            return false;
        // The fall it ends, judged before anything else (`dmangos.world.character.environment`).
        if (opcode == Opcode.MSG_MOVE_FALL_LAND)
            surroundings.landed(movement);
        // On a ship or an elevator the player moves with it: not checked, and checked afresh once off.
        if (movement.has(MovementFlags.onTransport))
            checkpoint = p, checkpointTime = env.now();
        else if (!followsSpellPull(movement, opcode) && (!passesHold(movement) || !passesSpeedCheck(p)))
            return false;
        alignedElevator = 0; // a fresh client position or offset must be checked before following it
        static if (byVersion!(1, 0, 0))
        {
            if (!movement.has(MovementFlags.onTransport))
                boardedShip = 0;
            else if (!me.state.movement.has(MovementFlags.onTransport)
                    || movement.transportGuid != me.state.movement.transportGuid)
                boardedShip = movement.transportGuid;
        }
        me.state.movement = movement;
        spells.spellsOnMovement(movement.flags);

        // Moving stands the player up and ends a looping emote.
        if (movement.flags & movingOrTurning)
        {
            if (me.state.values.getByte!UNIT_FIELD_BYTES_1(0) != character.standStateStand)
                me.state.setStandState(character.standStateStand);
            me.state.setEmoteState(0);
            me.flushPlayerChanges();
        }
        return true;
    }

    /// Short, directional speed allowance for an acknowledged pull the server ordered.
    private bool followsSpellPull(const ref MovementInfo motion, Opcode opcode)
    {
        import std.algorithm.comparison : min;
        import std.math : abs;

        if (moveOrders.spellPull.speed == 0)
            return false;
        const now = env.now();
        const elapsed = (now - moveOrders.spellPull.sentAt).total!"msecs" / 1000.0f;
        enum float networkSlackSeconds = 0.5f, positionSlack = 1;
        if (elapsed > moveOrders.spellPull.distance / moveOrders.spellPull.speed + networkSlackSeconds)
        {
            moveOrders.spellPull = typeof(moveOrders.spellPull).init;
            return false;
        }
        const landing = opcode == Opcode.MSG_MOVE_FALL_LAND;
        if (!moveOrders.spellPull.acknowledged || (!landing && !motion.has(MovementFlags.jumping)
            && !motion.has(MovementFlags.fallingFar)))
            return false;
        const dx = motion.position.x - moveOrders.spellPull.start.x, dy = motion.position.y - moveOrders.spellPull.start.y;
        const forward = dx * moveOrders.spellPull.directionX + dy * moveOrders.spellPull.directionY;
        const sideways = dx * moveOrders.spellPull.directionY - dy * moveOrders.spellPull.directionX;
        const limit = min(moveOrders.spellPull.distance, moveOrders.spellPull.speed * (elapsed + networkSlackSeconds));
        if (forward < -positionSlack || forward > limit + positionSlack || abs(sideways) > positionSlack)
            return false;
        checkpoint = motion.position;
        checkpointTime = now;
        if (landing)
            moveOrders.spellPull = typeof(moveOrders.spellPull).init;
        return true;
    }

    /// Shows the player's move to those who see it: `opcode`, its guid, the move at the server's time, then `extra`.
    /// The possessed creature moves where the client says, as those who see it are shown.
    private void moveMover(const MovementInfo movement, Opcode opcode)
    {
        if (auto victim = pets.possessedPlayer)
            if (victim.state !is null && victim.state.guid == pets.activeMover)
            {
                // A player possessed moves where this client says: those who see it, and its own client, are shown.
                const at = movement.position;
                if (!env.clientData.isValidMapCoord(victim.state.mapId, at.x, at.y, at.z, at.orientation))
                    return;
                victim.state.movement = movement;
                MovementInfo relayed = movement;
                relayed.time = me.serverTime();
                const packet = movementRelay(opcode, victim.state.guid, relayed);
                me.map.sendToWatchers(victim, packet);
                victim.deliver(packet);
                me.map.relocated(victim);
                return;
            }
        auto creature = cast(Creature) me.map.findObject(pets.activeMover);
        if (creature is null || !creature.alive || creature.immobilized || !creature.spline.finalized)
            return;
        const p = movement.position;
        if (!env.clientData.isValidMapCoord(me.state.mapId, p.x, p.y, p.z, p.orientation))
            return;
        creature.movement.position = p;
        creature.movement.flags = movement.flags;
        MovementInfo relayed = movement;
        relayed.time = me.serverTime();
        me.map.sendToObservers(creature.guid, movementRelay(opcode, creature.guid, relayed));
        me.map.objectRelocated(creature);
        carryPassengers(creature); // (3.3.5a) a vehicle driven: its passengers with it
    }

    /// The client skipped forward on its movement clock. The elapsed time has no effect on server movement checks.
    @Handles(Opcode.CMSG_MOVE_TIME_SKIPPED, WorldState.inWorld)
    void handleMoveTimeSkipped(const ClientMoveTimeSkipped request)
    {
        if (me.map is null || travel.teleporting != Teleport.none || character.loggingOut || taxi.flying
                || crowdControl.playerPossessor)
            return;
        if (const mover = pets.activeMover)
        {
            if (request.guid == mover)
                skipControlledMoverTime(request);
            return;
        }
        if (request.guid != me.state.guid)
            return;
        me.state.movement.time += request.skippedMs;
        static if (byVersion!(1, 0, 0))
        {
            const ship = boardedShip;
            boardedShip = 0;
            if (ship && me.state.movement.has(MovementFlags.onTransport) && me.state.movement.transportGuid == ship
                    && me.map.refreshShip(character, ship))
                return;
        }
        me.map.sendToWatchers(character, packet(ServerMoveTimeSkipped(request.guid, request.skippedMs)));
    }

    private void skipControlledMoverTime(const ClientMoveTimeSkipped request)
    {
        const notice = packet(ServerMoveTimeSkipped(request.guid, request.skippedMs));
        if (auto player = pets.possessedPlayer)
        {
            if (player.state !is null && player.state.guid == request.guid && player.currentMap is me.map)
            {
                player.state.movement.time += request.skippedMs;
                me.map.sendToWatchers(player, notice, Yes.includeSelf, character);
            }
        }
        else if (auto creature = cast(Creature) me.map.findObject(request.guid))
            if (creature.alive)
            {
                creature.movement.time += request.skippedMs;
                me.map.sendToObserversExcept(request.guid, notice, character);
            }
    }

    /**
     * The client stops moving the player (a possession begins): where it left it, the player's last move (the 3.3.5a
     * client's `CGUnit_C::SetActiveMover`, baaronz/decomp; CMaNGOS-classic and -tbc keep it the same way).
     */
    @Handles(Opcode.CMSG_MOVE_NOT_ACTIVE_MOVER, WorldState.inWorld)
    void handleMoveNotActiveMover(const ClientNotActiveMover request)
    {
        if (request.guid != me.state.guid)
            return;
        const at = request.movement.position;
        if (env.clientData.isValidMapCoord(me.state.mapId, at.x, at.y, at.z, at.orientation))
            me.state.movement = request.movement;
    }

    static if (isWotlk)
    {
        import dmangos.protocol.movement : ClientChangeSeats, ClientSwitchSeat, vehicleMoveRelay;

        /// Wrath's right-click on a player flagged as a vehicle.
        @Handles(Opcode.CMSG_PLAYER_VEHICLE_ENTER, WorldState.inWorld)
        void handleEnterPlayerVehicle(const ClientGuid request)
        {
            requestMountSeat(character, request.guid, groups, env.clientData, env.worldData.spells);
        }

        /// 3.3.5a: a passenger asks to leave its vehicle (`CGUnit_C::VehicleExit`, baaronz/decomp: an empty message).
        @Handles(Opcode.CMSG_REQUEST_VEHICLE_EXIT, WorldState.inWorld)
        void handleRequestVehicleExit()
        {
            dismissFromVehicle(character, Yes.asked);
        }

        /// 3.3.5a: the driver gets out (`CGPetInfo::PetDismiss`): the vehicle's last move, then out.
        @Handles(Opcode.CMSG_DISMISS_CONTROLLED_VEHICLE, WorldState.inWorld)
        void handleDismissControlledVehicle(const ClientMove move)
        {
            if (pets.activeMover && move.guid == pets.activeMover)
                moveMover(move.movement, vehicleMoveRelay);
            dismissFromVehicle(character, Yes.asked);
        }

        /// 3.3.5a: a passenger asks for the seat before its own, or after (empty messages: `CGUnit_C::VehiclePrevSeat`,
        /// `VehicleNextSeat`).
        @Handles(Opcode.CMSG_REQUEST_VEHICLE_PREV_SEAT, WorldState.inWorld)
        void handleRequestVehiclePrevSeat()
        {
            stepSeat(character, -1);
        }

        /// ditto
        @Handles(Opcode.CMSG_REQUEST_VEHICLE_NEXT_SEAT, WorldState.inWorld)
        void handleRequestVehicleNextSeat()
        {
            stepSeat(character, 1);
        }

        /// 3.3.5a: a passenger asks for a seat it names, of the vehicle it rides.
        @Handles(Opcode.CMSG_REQUEST_VEHICLE_SWITCH_SEAT, WorldState.inWorld)
        void handleRequestVehicleSwitchSeat(const ClientSwitchSeat request)
        {
            if (request.vehicle == me.state.movement.transportGuid)
                switchSeat(character, request.seat);
        }

        /// 3.3.5a: the driver moves to another seat: the vehicle's last move, then the seat.
        @Handles(Opcode.CMSG_CHANGE_SEATS_ON_CONTROLLED_VEHICLE, WorldState.inWorld)
        void handleChangeSeatsOnControlledVehicle(const ClientChangeSeats request)
        {
            if (pets.activeMover && request.guid == pets.activeMover)
                moveMover(request.movement, vehicleMoveRelay);
            if (request.vehicle == me.state.movement.transportGuid)
                switchSeat(character, request.seat);
        }

        /// 3.3.5a: the driver puts a passenger out (`CVehicle_C::EjectPassenger`: its guid, unpacked).
        @Handles(Opcode.CMSG_EJECT_PASSENGER, WorldState.inWorld)
        void handleEjectPassenger(const ClientGuid request)
        {
            ejectPassenger(character, request.guid);
        }
    }

    /// The client says which unit it moves (as possession begins and ends): the server already knows.
    @Handles(Opcode.CMSG_SET_ACTIVE_MOVER, WorldState.inWorld)
    void handleSetActiveMover()
    {
    }

    package(dmangos.world) void relayMovement(Opcode opcode, const MovementInfo movement, scope const(ubyte)[] extra = null)
    {
        MovementInfo relayed = movement;
        relayed.time = me.serverTime();
        me.map.sendToWatchers(character, movementRelay(opcode, me.state.guid, relayed, extra));
    }

    /// Move an elevator or raid ship passenger between client heartbeats.
    package(dmangos.world) void updatePlatformPassenger()
    {
        import core.time : msecs;
        import std.math : abs;
        import dmangos.world.objects : highGuidOf, HighGuid;
        import dmangos.world.objects.transports : passengerPosition;

        auto move = &me.state.movement;
        const type = highGuidOf(move.transportGuid);
        if (me.map is null || travel.teleporting != Teleport.none || !move.has(MovementFlags.onTransport)
            || (type != HighGuid.gameObject && !(isWotlk && type == HighGuid.moTransport && me.map.instanceId)))
        {
            alignedElevator = 0;
            return;
        }

        const offset = move.transportOffset;
        Position platform, current;
        float maxSpeed;
        if (!offset.isFinite || abs(offset.x) > 100 || abs(offset.y) > 100 || abs(offset.z) > 100
            || !fleet.platformPose(me.map, move.transportGuid, platform, maxSpeed))
        {
            alignedElevator = 0;
            return;
        }
        passengerPosition(platform.x, platform.y, platform.z, platform.orientation,
            offset.x, offset.y, offset.z, offset.orientation, current.x, current.y, current.z, current.orientation);
        if (!env.clientData.isValidMapCoord(me.state.mapId, current.x, current.y, current.z, current.orientation))
            return;

        if (alignedElevator != move.transportGuid)
        {
            // The client may have reported the same offset from a slightly earlier phase of the path.
            const allowance = 5.0f + 0.4f * maxSpeed;
            const p = move.position;
            if (current.distanceSq(p) > allowance ^^ 2)
                return;
            alignedElevator = move.transportGuid;
        }
        if (move.position == current)
            return;

        move.position = current;
        checkpoint = current;
        const now = env.now();
        checkpointTime = now;
        if (now - lastElevatorMotion >= 250.msecs)
        {
            lastElevatorMotion = now;
            relayMovement(heartbeat, *move);
        }
        movedOn(*move, heartbeat);
    }

    /// The second half of taking a move (see `takeMovement`): where the player is now, for the map, the group,
    /// its zone and surroundings, and its fall.
    package(dmangos.world) void movedOn(const MovementInfo movement, Opcode opcode)
    {
        const p = movement.position;
        carryMountedPassengers(character);
        me.map.relocated(character);
        if (me.state is null)
            return; // a replica noticed the player and the new node owns it

        // Group members who do not see the player follow it on their map.
        if (distance2d(groupPositionAt, p) >= env.settings.visibilityRelocationLimit)
            if (auto group = groups.of(me.state.guid))
            {
                groupPositionAt = p;
                group.updatePlayerOutOfRange(character, GroupUpdate.position);
            }
        explorer.afterMove();
        trading.cancelTradeOutOfReach();
        surroundings.trackFall(movement, opcode);
        if (p.z < -500)
            surroundings.fellUnderMap();
    }

    /**
     * Whether the player can reach the reported position at its server-authorized speeds, with
     * the configured tolerance. A rejected move returns the player to the checkpoint.
     */
    bool passesSpeedCheck(Position position)
    {
        import core.time : seconds;
        import std.algorithm.comparison : max;

        // Accounts with permissions skip the speed check.
        if (!env.settings.movementSpeedCheck || me.isStaff)
            return true;
        const now = env.now();
        const elapsed = (now - checkpointTime).total!"msecs" / 1000.0;
        // This window can include movement before entering or leaving water.
        auto fastest = max(me.state.speeds[MoveType.run], me.state.speeds[MoveType.swim]);
        static if (isTbc) // (and in 2.4.3 flying)
            fastest = max(fastest, me.state.speeds[MoveType.flight]);
        const allowed = fastest * env.settings.movementSpeedTolerance * elapsed + env.settings.movementSpeedSlack;
        const moved = distance2d(checkpoint, position);
        if (moved > allowed)
        {
            warning!"%s: '%s' moved %.1f yards in %.1f seconds (at most %.1f allowed); put back"(me.remoteAddress,
                me.state.name, moved, elapsed, allowed);
            travel.teleportTo(me.state.mapId, checkpoint);
            return false;
        }
        if (now - checkpointTime >= 2.seconds)
        {
            checkpoint = position;
            checkpointTime = now;
        }
        return true;
    }

    /**
     * Whether a move is allowed while a root or stun holds the player (TrinityCore issue 29565: a client ignoring
     * `SMSG_FORCE_MOVE_ROOT` walked on). From where the hold found it, the client may still be a little ahead (the
     * order on its way: `heldSlack`), and may fall; further, it is put back there.
     */
    bool passesHold(const ref MovementInfo movement)
    {
        import std.math : isNaN;
        import dmangos.world.spells.ids : AuraType;

        enum float heldSlack = 3;
        const held = me.state.auras.has(AuraType.modStun) || me.state.auras.has(AuraType.modRoot);
        if (!held || me.isStaff)
        {
            heldAt.x = float.nan;
            return true;
        }
        if (heldAt.x.isNaN)
            heldAt = me.state.position;
        if (movement.flags & (MovementFlags.jumping | MovementFlags.fallingFar)
            || distance2d(heldAt, movement.position) <= heldSlack)
            return true;
        warning!"%s: '%s' moved while rooted or stunned; put back"(me.remoteAddress, me.state.name);
        travel.teleportTo(me.state.mapId, heldAt);
        return false;
    }

    /// Starts the movement check afresh at the player's position: at login and after teleports.
    package(dmangos.world) void resetMovementCheck()
    {
        checkpoint = me.state.position;
        checkpointTime = env.now();
        groupPositionAt = me.state.position;
    }

    static float distance2d(Position a, Position b)
    {
        import std.math : sqrt;

        return sqrt(a.distanceSq2d(b));
    }

    /// The player's mount rears up: those around see it.
    @Handles(Opcode.CMSG_MOUNTSPECIAL_ANIM, WorldState.inWorld)
    void handleMountSpecialAnim()
    {
        me.map.sendToWatchers(character, mountSpecialAnim(me.state.guid));
    }

    @Handles(Opcode.CMSG_STANDSTATECHANGE, WorldState.inWorld)
    void handleStandStateChange(const ClientStandStateChange request)
    {
        enum : uint { stand = 0, sit = 1, sleep = 3, kneel = 8 }
        if (request.state != stand && request.state != sit && request.state != sleep && request.state != kneel)
            return;
        // Never while dead, mounted or on a flight (the client sends none then: the 3.3.5a client's
        // `CGPlayer_C::ChangeStandState`, baaronz/decomp; `UNIT_FLAG_TAXI_FLIGHT` is 1.12's and 2.4.3's too).
        import dmangos.protocol.updatefields : UNIT_FIELD_FLAGS, UNIT_FIELD_MOUNTDISPLAYID;

        enum uint taxiFlight = 0x100000;
        const v = &me.state.values;
        if (!me.state.alive || v.get!UNIT_FIELD_MOUNTDISPLAYID || (v.unitFlags & taxiFlight) || crowdControl.outOfControl)
            return;
        auras.interrupt(AuraInterrupt.animCancels);
        me.state.setStandState(cast(ubyte) request.state);
        if (request.state == stand)
            auras.interrupt(AuraInterrupt.standingCancels); // food and drink end
        me.flushPlayerChanges();
        me.send(ServerStandStateUpdate(cast(ubyte) request.state));
    }
}
