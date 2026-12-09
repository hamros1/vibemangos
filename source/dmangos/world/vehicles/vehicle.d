/**
 * 3.3.5a's vehicles: a creature with seats (`Vehicle.dbc`), and players riding in them.
 *
 * A player boards as aura 236 (`AuraType.controlVehicle`) of its own lands on the vehicle, in the seat the aura's
 * amount less one names (any free one for a negative), and leaves as the aura goes (it asked to, it died, the aura
 * ended). The client seats a unit as a move tells it the unit's transport and seat, with the transport's guid a
 * vehicle's (`HighGuid.vehicle`) or a player's (`CGUnit_C::VehiclePassengerOnUpdateTransport` and
 * `HandleMonsterMovePacket`, baaronz/decomp); a plain move takes it out. Driving, the vehicle's bar, its
 * accessories and changing seats are still to come.
 */
module dmangos.world.vehicles.vehicle;

import dmangos.clientversion : isWotlk;
import dmangos.world.character : Character;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.data.clientdata : ClientData, VehicleSeatEntry;
import dmangos.world.spells : SpellInfo;
import dmangos.world.spells.auras : Aura;

private enum uint controlSeat = 0x800; // `VehicleSeat.dbc`'s flag: whoever sits there drives

/// A vehicle's seats, and who sits in each.
final class Vehicle
{
    enum size_t seatCount = 8; /// `Vehicle.dbc`'s
    const(VehicleSeatEntry)*[seatCount] seats; /// its seats, null where it names none
    ulong[seatCount] passengers;               /// who sits in each, 0 for no one

    /// The seats of `Vehicle.dbc`'s record `vehicleId` (none without `client`).
    this(const ClientData client, uint vehicleId)
    {
        if (client is null)
            return;
        if (const entry = client.vehicles.lookup(vehicleId))
            foreach (i, id; entry.seats)
                if (id)
                    seats[i] = client.vehicleSeats.lookup(id);
    }

    /// The seat `wanted`, if it is one and free, or (`wanted` negative) the first free; -1 for none. A passenger
    /// `gone` says has left (the map, the vehicle by other ways) leaves its seat free.
    int seatFor(int wanted, scope bool delegate(ulong) gone)
    {
        foreach (ref passenger; passengers)
            if (passenger && gone(passenger))
                passenger = 0;
        if (wanted >= 0)
            return wanted < seatCount && seats[wanted] !is null && !passengers[wanted] ? wanted : -1;
        foreach (i; 0 .. seatCount)
            if (seats[i] !is null && !passengers[i])
                return cast(int) i;
        return -1;
    }

    /// The seat `guid` sits in; -1 for none.
    int seatOf(ulong guid) const
    {
        foreach (i, passenger; passengers)
            if (passenger == guid)
                return cast(int) i;
        return -1;
    }
}

unittest
{
    auto vehicle = new Vehicle(null, 0);
    static immutable VehicleSeatEntry seat;
    vehicle.seats[0] = vehicle.seats[2] = &seat;
    bool gone(ulong guid) => guid == 9;
    assert(vehicle.seatFor(-1, &gone) == 0 && vehicle.seatFor(1, &gone) == -1 && vehicle.seatFor(2, &gone) == 2);
    vehicle.passengers[0] = 7;
    assert(vehicle.seatFor(0, &gone) == -1 && vehicle.seatFor(-1, &gone) == 2 && vehicle.seatOf(7) == 0);
    vehicle.passengers[2] = 9; // left by other ways: its seat is free
    assert(vehicle.seatFor(2, &gone) == 2 && vehicle.passengers[2] == 0);
}

/// Player `p` boards `vehicle`, in seat `wanted` (negative: any free one), by `spell`'s aura; false if it cannot (no
/// seat free, not a vehicle). It leaves any vehicle it rides, and its mount, first. In a control seat (`VehicleSeat.dbc`
/// flag 0x800: the client shows the vehicle's bar there, `CVehiclePassenger_C::SetState`) it drives the vehicle.
bool boardVehicle(Character p, Creature vehicle, int wanted, const(SpellInfo)* spell = null)
{
    static if (isWotlk)
    {
        import std.typecons : Yes;
        import dmangos.protocol.movement : monsterStopInSeat;
        import dmangos.world.objects.movement : MovementFlags, Position;
        import dmangos.world.objects.transports : passengerPosition;

        auto map = vehicle.map;
        if (!vehicle.vehicleId || map is null || p.map !is map || !vehicle.alive)
            return false;
        if (vehicle.seating is null)
            vehicle.seating = new Vehicle(vehicle.client, vehicle.vehicleId);
        if (ridesVehicle(p, vehicle.guid))
            return true;
        dismissFromVehicle(p);
        const seat = vehicle.seating.seatFor(wanted, (ulong guid) => !ridesVehicle(cast(Character) map.find(guid), vehicle.guid));
        if (seat < 0)
            return false;
        p.mounting.dismount();
        vehicle.seating.passengers[seat] = p.state.guid;
        const offset = vehicle.seating.seats[seat].offset;
        auto movement = &p.state.movement;
        movement.flags = MovementFlags.onTransport;
        movement.transportGuid = vehicle.guid;
        movement.transportOffset = Position(offset[0], offset[1], offset[2], 0);
        movement.transportSeat = cast(ubyte) seat;
        movement.transportTime = 0;
        const at = vehicle.position;
        passengerPosition(at.x, at.y, at.z, at.orientation, offset[0], offset[1], offset[2], 0, movement.position.x,
            movement.position.y, movement.position.z, movement.position.orientation);
        map.relocated(p);
        map.sendToWatchers(p, monsterStopInSeat(p.state.guid, vehicle.guid, cast(ubyte) seat, movement.transportOffset,
            p.serverTime()), Yes.includeSelf);
        if (vehicle.seating.seats[seat].flags & controlSeat)
            p.pets.takeCharm(vehicle, spell, possess: true, vehicle: Yes.vehicle);
        return true;
    }
    else
        return false;
}

/// Player `p` leaves the vehicle it rides, if it rides one: it stands where the vehicle is.
void leaveVehicle(Character p)
{
    static if (isWotlk)
    {
        import std.typecons : Yes;
        import dmangos.protocol.movement : monsterStop;
        import dmangos.world.objects : HighGuid, highGuidOf;
        import dmangos.world.objects.movement : MovementFlags;

        auto movement = &p.state.movement;
        if (p.map is null || !movement.has(MovementFlags.onTransport) || highGuidOf(movement.transportGuid) != HighGuid.vehicle)
            return;
        auto vehicle = p.map.creatureAt(movement.transportGuid);
        if (vehicle !is null && vehicle.seating !is null)
            foreach (ref passenger; vehicle.seating.passengers)
                if (passenger == p.state.guid)
                    passenger = 0;
        auto at = vehicle is null ? movement.position : vehicle.position;
        movement.flags = MovementFlags.none;
        movement.transportGuid = 0;
        movement.transportOffset = typeof(movement.transportOffset).init;
        movement.transportSeat = 0xFF;
        movement.position = at;
        p.map.relocated(p);
        p.map.sendToWatchers(p, monsterStop(p.state.guid, at, p.serverTime()), Yes.includeSelf);
        if (vehicle !is null && p.pets.charmed is vehicle) // the driver: the vehicle is its own again
            p.pets.endCharm();
    }
}

/// Player `p` gets out of the vehicle it rides (it asked to, it died, it boards another): the aura that seats it ends,
/// and it leaves.
void dismissFromVehicle(Character p)
{
    static if (isWotlk)
    {
        import dmangos.world.objects : HighGuid, highGuidOf;
        import dmangos.world.spells.ids : AuraType;

        const transport = p.state.movement.transportGuid;
        if (p.map is null || !ridesVehicle(p, transport) || highGuidOf(transport) != HighGuid.vehicle)
            return;
        if (auto vehicle = p.map.creatureAt(transport))
            foreach (aura; vehicle.auras.list.dup)
                if (aura.caster == p.state.guid && aura.has(AuraType.controlVehicle))
                {
                    vehicle.loseAura(aura);
                    p.map.flushCreature(vehicle);
                }
        leaveVehicle(p);
    }
}

/// `vehicle` moved (its driver moved it): its passengers, in their seats, are where it is.
void carryPassengers(Creature vehicle)
{
    static if (isWotlk)
    {
        import dmangos.world.objects.transports : passengerPosition;

        if (vehicle.seating is null)
            return;
        const at = vehicle.position;
        foreach (guid; vehicle.seating.passengers)
            if (auto rider = guid ? cast(Character) vehicle.map.find(guid) : null)
                if (ridesVehicle(rider, vehicle.guid))
                {
                    auto movement = &rider.state.movement;
                    const offset = movement.transportOffset;
                    passengerPosition(at.x, at.y, at.z, at.orientation, offset.x, offset.y, offset.z, offset.orientation,
                        movement.position.x, movement.position.y, movement.position.z, movement.position.orientation);
                    vehicle.map.relocated(rider);
                }
    }
}

/// Aura `aura` of `vehicle`'s went: if it seated its caster there, the caster gets out.
void vehicleAuraLost(Creature vehicle, Aura aura)
{
    static if (isWotlk)
    {
        import dmangos.world.spells.ids : AuraType;

        if (vehicle.seating !is null && aura.has(AuraType.controlVehicle))
            if (auto rider = cast(Character) vehicle.map.find(aura.caster))
                if (ridesVehicle(rider, vehicle.guid))
                    leaveVehicle(rider);
    }
}

/// Whether player `p` (null: none) sits in vehicle `vehicleGuid`.
bool ridesVehicle(const Character p, ulong vehicleGuid)
{
    import dmangos.world.objects.movement : MovementFlags;

    return p !is null && p.state !is null && p.state.movement.has(MovementFlags.onTransport)
        && p.state.movement.transportGuid == vehicleGuid;
}
