/**
 * The ships, zeppelins and elevators this node runs: the ships at sea on their schedules
 * (`dmangos.world.objects.transports`), the clock they keep, and each elevator's home and path (`WorldContext.fleet`).
 */
module dmangos.world.objects.ships;

import dmangos.world.objects.movement : Position;
import dmangos.world.objects : UpdateValues;
import dmangos.world.core.map : Map;
import dmangos.world.objects.transports : ShipObject, mapAt, transportClock;
import dmangos.world.objects.elevators : ElevatorPath;
import dmangos.world.character : Character;
import dmangos.world.data.worlddata : Ship;
import dmangos.world.core.context : WorldContext;

/// See the module documentation.
final class Ships
{
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    private WorldEnvironment env; /// what it runs on (docs/ARCHITECTURE.md, "Dependencies")

    import dmangos.world.core.map : MapDirectory;
    private MapDirectory mapDir; /// the maps
    private WorldContext context;


    this(WorldContext world)
    {
        this.env = world;
        this.context = world;
        this.mapDir = world;
    }

    /// A ship sailing: its schedule, its object, and the map it is on now (`uint.max`: not placed yet).
    package struct ShipAtSea
    {
        const(Ship)* ship;
        ShipObject object;
        uint map = uint.max;
    }

    package(dmangos.world) ShipAtSea[] ships;

    /// The transport clock now: the wall clock's milliseconds, moving with `clock`.
    uint transportNow()
    {
        return transportClock(context.startUnixMillis + (env.now() - context.startClock).total!"msecs");
    }

    package struct ElevatorAnimation
    {
        uint entry;
        float[4] rotation;
        ElevatorPath path;
    }

    package ElevatorAnimation[ulong] elevatorAnimations;

    package(dmangos.world) bool[ulong][uint] longElevatorHomes;

    /// Keep routes longer than a grid cell available while this map is active.
    package(dmangos.world) bool[ulong] elevatorHomesFor(uint mapId)
    {
        import dmangos.world.objects.gameobject : GameObjectType;
        import dmangos.grid : cellSize;

        if (auto homes = mapId in longElevatorHomes)
            return *homes;
        bool[ulong] homes;
        foreach (cell, indices; env.worldData.gameObjectCells.get(mapId, null))
            foreach (index; indices)
            {
                const spawn = &env.worldData.gameObjectSpawns[index];
                const proto = spawn.entry in env.worldData.gameObjectTemplates;
                if (proto is null || proto.type != GameObjectType.transport || proto.transport.pause || spawn.respawnSeconds < 0)
                    continue;
                const path = ElevatorPath(env.clientData.transportFrames(spawn.entry), spawn.worldRotation);
                if (path.travelsAcross(cellSize))
                {
                    homes[cell] = true;
                    break;
                }
            }
        longElevatorHomes[mapId] = homes;
        return homes;
    }

    package(dmangos.world) void refreshElevatorHomes(Map map_)
    {
        longElevatorHomes.remove(map_.id);
        map_.elevatorHomes = elevatorHomesFor(map_.id);
    }

    package(dmangos.world) ElevatorPath elevatorPathOf(ulong guid, const ref UpdateValues fields)
    {
        import dmangos.world.objects.gameobject : GameObjectType;
        import dmangos.protocol.updatefields;

        if (fields.type != TypeId.gameObject || fields.get!GAMEOBJECT_TYPE_ID != GameObjectType.transport
            || fields.get!GAMEOBJECT_LEVEL != 0)
            return ElevatorPath.init;
        const entry = fields.get!OBJECT_FIELD_ENTRY;
        float[4] rotation;
        foreach (i, ref component; rotation)
            component = fields.get!GAMEOBJECT_ROTATION(i);
        auto animation = guid in elevatorAnimations;
        if (animation is null || animation.entry != entry || animation.rotation != rotation)
        {
            elevatorAnimations[guid] = ElevatorAnimation(entry, rotation, ElevatorPath(env.clientData.transportFrames(entry), rotation));
            animation = guid in elevatorAnimations;
        }
        return animation.path;
    }

    /// The current pose of a loaded elevator or a ship in this copy.
    package(dmangos.world) bool platformPose(Map map_, ulong guid, out Position at, out float maxSpeed)
    {
        import dmangos.clientversion : isWotlk;
        import dmangos.world.objects.transports : raidShipOn;
        import dmangos.protocol.updatefields;

        static if (isWotlk)
            if (auto ship = raidShipOn(map_, guid))
            {
                at = ship.position;
                maxSpeed = ship.speed;
                return true;
            }
        auto platform = map_.findObject(guid);
        if (platform is null)
            return false;
        const fields = &platform.fields();
        const path = elevatorPathOf(guid, *fields);
        if (!path.valid)
            return false;

        const stationary = Position(fields.get!GAMEOBJECT_POS_X, fields.get!GAMEOBJECT_POS_Y,
            fields.get!GAMEOBJECT_POS_Z, fields.get!GAMEOBJECT_FACING);
        at = path.positionAt(stationary, transportNow());
        maxSpeed = path.maxSpeed;
        return at.isFinite;
    }

    /// Resolve a client-supplied position relative to a transport in its current raid copy.
    package(dmangos.world) bool resolveSpellDestination(Map map_, ulong guid, ref float[3] coordinates)
    {
        import std.math : abs;
        import dmangos.world.objects.movement : Position;
        import dmangos.world.objects.transports : passengerPosition;

        if (!guid || map_ is null || !map_.instanceId)
            return true;
        const offset = Position(coordinates[0], coordinates[1], coordinates[2]);
        Position deck;
        float speed, facing;
        if (!offset.isFinite || abs(offset.x) > 100 || abs(offset.y) > 100 || abs(offset.z) > 100
            || !platformPose(map_, guid, deck, speed))
            return false;
        passengerPosition(deck.x, deck.y, deck.z, deck.orientation, offset.x, offset.y, offset.z, 0,
            coordinates[0], coordinates[1], coordinates[2], facing);
        return true;
    }

    /**
     * Each tick: each ship is where its schedule says. One that came to another map leaves the old one (its
     * players forget it) for the new one (its players get it), and the players aboard cross with it.
     * Ships on dungeon maps are not sailed.
     */
    package(dmangos.world) void updateShips()
    {
        import dmangos.log : info;
        import dmangos.world.objects.movement : MovementFlags, Position;

        if (ships.length == 0 && env.worldData.ships.length)
            foreach (ref ship; env.worldData.ships)
            {
                import std.algorithm.searching : canFind;

                if (env.settings.disabledTransports.canFind(ship.entry))
                    continue; // left out by the configuration
                bool dungeon;
                foreach (ref k; ship.frames)
                    dungeon |= context.dungeons.instanceable(k.node.map);
                if (dungeon)
                    continue;
                const k = ship.frames[0];
                const t = ship.entry in env.worldData.gameObjectTemplates;
                ships ~= ShipAtSea(&ship, new ShipObject(t, ship.period,
                    Position(k.node.x, k.node.y, k.node.z, k.facing), &transportNow));
            }
        const clock = transportNow();
        foreach (ref s; ships)
        {
            size_t frame;
            const map = mapAt(s.ship.frames, clock % s.ship.period, frame);
            // Arriving at a crossing, it is at the next frame, on the next map.
            auto k = &s.ship.frames[frame];
            if (k.teleport)
                k = &s.ship.frames[(frame + 1) % s.ship.frames.length];
            const at = Position(k.node.x, k.node.y, k.node.z, k.facing);
            s.object.moveTo(at);
            if (map == s.map)
                continue;
            const from = s.map;
            s.map = map;
            Character[] aboard;
            if (from != uint.max)
                if (auto old = mapDir.existingMap(from))
                {
                    foreach (who; old.playersNow())
                    {
                        const move = &who.state.movement;
                        if (move.has(MovementFlags.onTransport) && move.transportGuid == s.object.guid)
                            if (auto session = cast(Character) who)
                                aboard ~= session;
                    }
                    old.removeEverywhere(s.object.guid);
                }
            if (auto there = mapDir.existingMap(map))
                there.addEverywhere(s.object);
            info!"%s sails to map %s (%s aboard)"(s.ship.name, map, aboard.length);
            foreach (session; aboard)
                session.travel.rideShipAcross(map, at, s.object.guid, s.ship.entry);
        }
    }
}
