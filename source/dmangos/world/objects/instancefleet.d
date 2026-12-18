/// An instance-local ship driven by the stops in its TaxiPathNode.dbc route.
module dmangos.world.objects.instancefleet;

import std.algorithm.comparison : clamp, min;
import std.math : atan2, sqrt;
import std.typecons : No, Yes;
import dmangos.clientversion : isWotlk;
import dmangos.world.character : Character;
import dmangos.world.character.teleport : ShipCrossing;
import dmangos.world.core.map : Map, deliverBuilt;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.objects : seenByEveryone, UpdateData;
import dmangos.world.objects.gameobject : GameObjectTemplate, GameObjectType;
import dmangos.world.objects.movement : MovementFlags, Position;
import dmangos.world.objects.shipcursor : ShipCursor;
import dmangos.world.objects.transports : KeyFrame, PathNode, ShipObject, generatePath, mapAt, passengerPosition,
    roundTime;

/// A stopped or moving ship in one raid copy. Templates and route geometry are shared while the cursor is local.
package(dmangos.world) final class InstanceVessel
{
    private struct Stop
    {
        uint event;
        uint time;
    }

    private Map map;
    private const(KeyFrame)[] frames;
    private const Stop[] stops;
    private uint period;
    private ShipCursor cursor;
    private ShipObject ship;
    private uint delegate() clock;
    private uint nextEvent;
    private float speed, acceleration;
    private ulong[] deckActors;

    static InstanceVessel create(Map map, const ClientData client, const(GameObjectTemplate)* model,
        uint initialEvent, uint delegate() clock)
    {
        static if (isWotlk)
            return createWrathShip(map, client, model, initialEvent, clock);
        else
            return null;
    }

    static if (isWotlk)
    private static InstanceVessel createWrathShip(Map map, const ClientData client, const(GameObjectTemplate)* model,
        uint initialEvent, uint delegate() clock)
    {
        if (map is null || !map.instanceId || model is null || model.type != GameObjectType.moTransport)
            return null;
        const ship = model.moTransport;
        PathNode[] path;
        foreach (p; client.taxiPathPoints.get(ship.taxiPath, null))
        {
            if (p.mapId != map.id)
                return null;
            path ~= PathNode(p.mapId, p.x, p.y, p.z, p.actionFlag, p.delay, p.arrivalEvent);
        }
        auto frames = generatePath(path, ship.moveSpeed, ship.accelRate);
        const period = roundTime(frames);
        if (period)
            foreach (const ref frame; frames)
                if (frame.isStop && frame.node.arrivalEvent == initialEvent && frame.arriveTime < period)
                    return new InstanceVessel(map, model, frames, period, initialEvent, clock);
        return null;
    }

    private this(Map map, const(GameObjectTemplate)* template_, const(KeyFrame)[] frames, uint period,
        uint initialEvent, uint delegate() clock)
    {
        assert(map !is null && template_ !is null && frames.length && period && clock !is null);
        this.map = map;
        this.frames = frames;
        this.period = period;
        this.clock = clock;
        speed = template_.moTransport.moveSpeed;
        acceleration = template_.moTransport.accelRate;
        Stop[] known;
        foreach (const ref frame; frames)
            if (frame.isStop && frame.node.arrivalEvent)
                known ~= Stop(frame.node.arrivalEvent, frame.arriveTime);
        stops = known;
        auto dock = stopFor(initialEvent);
        assert(dock < period, "the ship has no such arrival event");
        cursor = ShipCursor(period, dock);
        ship = new ShipObject(template_, period, poseAt(dock), clock);
        ship.setDocked(dock, period);
        map.addEverywhere(ship);
    }

    @property ulong guid() const { return ship.guid; }
    @property Position position() const { return ship.position; }
    @property uint interior() const { return ship.interior; }

    bool depart(uint arrivalEvent)
    {
        const now = clock();
        const end = stopFor(arrivalEvent);
        // (a route with one stop, the Isle of Conquest's gunships: around to it again)
        if (end >= period || !cursor.depart(now, end, stops.length == 1 ? Yes.round : No.round))
            return false;
        nextEvent = arrivalEvent;
        ship.setSailing(cursor.phase(now), period);
        publish();
        return true;
    }

    /// Advances the authoritative pose and reports the arrival event once.
    uint tick()
    {
        const now = clock();
        const progress = cursor.phase(now);
        const nextPose = poseAt(progress);
        if (nextPose != position)
        {
            ship.moveTo(nextPose);
            carryActors(progress);
        }
        ship.setProgress(progress, period);
        if (!cursor.docked(now))
            return 0;
        ship.setDocked(progress, period);
        publish();
        const event = nextEvent;
        nextEvent = 0;
        return event;
    }

    void remove()
    {
        foreach (actor; deckActors)
            if (map.creatureAt(actor) !is null)
                map.removeObject(actor);
        deckActors = null;
        map.removeEverywhere(ship.guid);
    }

    /// Marks a deck placement after spawning it from its interior map's template and coordinates.
    void attach(Creature actor, Position offset)
    {
        actor.movement.flags |= MovementFlags.onTransport;
        actor.movement.transportGuid = guid;
        actor.movement.transportOffset = offset;
        actor.movement.transportSeat = 255;
        actor.movement.transportTime = cursor.phase(clock());
        actor.movement.position = onDeck(offset);
        deckActors ~= actor.guid;
        map.objectRelocated(actor);
        actor.tellPlatformMovement(map);
        map.wake(actor.guid);
    }

    bool land(Character player, Position offset)
    {
        if (player.state is null || player.currentMap !is map || !player.state.alive)
            return false;
        const crossing = ShipCrossing(guid, ship.entry, offset, cursor.phase(clock()));
        return player.travel.teleportTo(map.id, onDeck(offset), toInstance: map.instanceId,
            checked: Yes.checked, crossing: &crossing);
    }

    private void carryActors(uint progress)
    {
        import dmangos.world.vehicles.vehicle : carryPassengers;

        foreach (actorGuid; deckActors)
            if (auto actor = map.creatureAt(actorGuid))
                if (actor.movement.transportGuid == guid)
                {
                    actor.movement.position = onDeck(actor.movement.transportOffset);
                    actor.movement.transportTime = progress;
                    map.objectRelocated(actor);
                    if (actor.vehicleId)
                        carryPassengers(actor);
                }
    }

    private void publish()
    {
        UpdateData changes;
        changes.addValues(ship.guid, ship.fields, seenByEveryone);
        auto packet = changes.build(map.compression);
        ship.fields.clearChanges();
        foreach (player; map.playersNow())
            deliverBuilt(player, packet);
    }

    /// Deck coordinates (as in the associated ship interior's placement data) to world coordinates.
    Position onDeck(Position offset) const
    {
        const dock = position;
        Position result;
        passengerPosition(dock.x, dock.y, dock.z, dock.orientation, offset.x, offset.y, offset.z, offset.orientation,
            result.x, result.y, result.z, result.orientation);
        return result;
    }

    private uint stopFor(uint event) const
    {
        foreach (const ref stop; stops)
            if (stop.event == event)
                return stop.time;
        return period;
    }

    private Position poseAt(uint progress) const
    {
        size_t index;
        mapAt(frames, progress, index);
        const ref current = frames[index];
        const next = index + 1;
        if (current.teleport || next >= frames.length || progress < current.departureTime
            || current.nextArriveTime <= current.departureTime || current.nextDistFromPrev <= 0)
            return positionOf(current);

        const travelled = travelledInLeg(current, (progress - current.departureTime) * 0.001f);
        const along = clamp(travelled / current.nextDistFromPrev, 0.0f, 1.0f);
        return alongSpline(index, along);
    }

    private float travelledInLeg(const ref KeyFrame frame, float afterDeparture) const
    {
        const length = frame.distSinceStop + frame.distUntilStop;
        if (length <= 0 || acceleration <= 0 || speed <= 0)
            return 0;
        const peak = min(speed, sqrt(length * acceleration));
        const ramp = peak / acceleration;
        const total = length / peak + ramp;
        const elapsed = clamp(frame.timeFrom + afterDeparture, 0.0f, total);
        if (elapsed < ramp)
            return 0.5f * acceleration * elapsed ^^ 2 - frame.distSinceStop;
        if (elapsed > total - ramp)
            return length - 0.5f * acceleration * (total - elapsed) ^^ 2 - frame.distSinceStop;
        return peak * (elapsed - ramp / 2) - frame.distSinceStop;
    }

    private static Position positionOf(const ref KeyFrame frame)
    {
        return Position(frame.node.x, frame.node.y, frame.node.z, frame.facing);
    }

    private Position alongSpline(size_t i, float t) const
    {
        import std.math : PI;

        const a = positionOf(frames[i]);
        const b = positionOf(frames[i + 1]);
        const before = i > 0 && !frames[i - 1].teleport ? positionOf(frames[i - 1]) : extend(a, b);
        const after = i + 2 < frames.length && !frames[i + 1].teleport ? positionOf(frames[i + 2]) : extend(b, a);
        const dx = tangent(before.x, a.x, b.x, after.x, t);
        const dy = tangent(before.y, a.y, b.y, after.y, t);
        return Position(coordinate(before.x, a.x, b.x, after.x, t), coordinate(before.y, a.y, b.y, after.y, t),
            coordinate(before.z, a.z, b.z, after.z, t), atan2(dy, dx) + PI);
    }

    private static Position extend(Position end, Position nearest)
    {
        return Position(2 * end.x - nearest.x, 2 * end.y - nearest.y, 2 * end.z - nearest.z, end.orientation);
    }

    private static float coordinate(float p, float a, float b, float q, float t)
    {
        return a + t * (b - p + t * (2 * p - 5 * a + 4 * b - q + t * (-p + 3 * a - 3 * b + q))) / 2;
    }

    private static float tangent(float p, float a, float b, float q, float t)
    {
        return (b - p + 2 * t * (2 * p - 5 * a + 4 * b - q) + 3 * t ^^ 2 * (-p + 3 * a - 3 * b + q)) / 2;
    }
}
