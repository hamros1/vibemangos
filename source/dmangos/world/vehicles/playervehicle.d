/// The seats of a Wrath mount whose vehicle is carried by its owner.
module dmangos.world.vehicles.playervehicle;

import std.typecons : Flag, No, Yes;
import dmangos.protocol.movement : ServerPlayerVehicleData;
import dmangos.protocol.packet : packet;
import dmangos.world.character : Character;
import dmangos.world.data.clientdata : ClientData, isArenaMap;
import dmangos.world.objects.movement : MovementFlags;
import dmangos.world.social.group : Groups;
import dmangos.world.spells : SpellData;
import dmangos.world.spells.auras : Aura, AuraType;
import dmangos.world.spells.casting : SpellTargets, TargetFlags;
import dmangos.world.vehicles.vehicle : dismissFromVehicle, ridesVehicle, Vehicle;

private enum uint rideMount = 46_598; // build 12340, Ride Vehicle Hardcoded (aura 236 on the mount's owner)
private enum uint passengerClick = 0x0200_0000, canExit = 0x0200_0000, canSwitch = 0x0400_0000, canEject = 0x20;

/// A mount spell ends, or supplies the `Vehicle.dbc` record of its creature template.
package(dmangos.world) void showMountVehicle(Character owner, const ClientData client, uint record)
{
    auto state = owner.state;
    if (record == (state.mountSeats is null ? 0 : state.mountSeats.id))
        return;
    clearMountedPassengers(owner);
    state.mountSeats = record ? new Vehicle(client, record) : null;
    updatePassengerClick(owner);
    if (auto map = owner.map)
    {
        const change = packet(ServerPlayerVehicleData(state.guid, record));
        map.sendToWatchers(owner, change, Yes.includeSelf);
    }
}

private void updatePassengerClick(Character owner)
{
    import dmangos.protocol.updatefields : UNIT_NPC_FLAGS;
    auto state = owner.state;
    if (state.mountSeats !is null && freeMountSeat(owner) >= 0)
        state.values.addFlags!UNIT_NPC_FLAGS(passengerClick);
    else
        state.values.removeFlags!UNIT_NPC_FLAGS(passengerClick);
    if (owner.map !is null)
        owner.flushPlayerChanges();
}

/// The stock click names the nearby player (an unpacked GUID). It can only board a group member's mount.
package(dmangos.world) void requestMountSeat(Character rider, ulong guid, Groups groups, const ClientData client,
    const ref SpellData spells)
{
    auto owner = rider.map.unit(guid).session;
    if (owner is null || owner is rider || !groups.sameGroup(rider.state.guid, guid)
        || isArenaMap(client, rider.state.mapId) || !canMountTogether(rider, owner)
        || freeMountSeat(owner) < 0)
        return;
    if (const ride = spells.spell(rideMount))
        rider.spells.castSpell(ride, SpellTargets(TargetFlags.unit, guid), Yes.triggered, 0);
}

private int freeMountSeat(Character owner)
{
    const guid = owner.state.guid;
    auto map = owner.map;
    return owner.state.mountSeats.seatFor(-1, (ulong passenger) => map is null || !ridesVehicle(map.unit(passenger).session, guid));
}

private bool canMountTogether(Character rider, Character owner)
{
    if (rider is null || rider is owner || rider.map is null || rider.map !is owner.map || !rider.state.alive
        || !owner.state.alive || rider.state.inCombat || owner.state.mountSeats is null
        || (rider.state.phaseMask & owner.state.phaseMask) == 0)
        return false;
    enum float interactionDistance = 5;
    return rider.state.position.distanceSq(owner.state.position) <= interactionDistance ^^ 2;
}

/// Aura 236 of the hardcoded ride spell binds its caster to the player it landed on.
package(dmangos.world) void seatByMountAura(Character rider, Character owner, Aura aura)
{
    if (aura.spell.id != rideMount || !aura.has(AuraType.controlVehicle))
        return;
    if (canMountTogether(rider, owner))
    {
        if (ridesVehicle(rider, owner.state.guid))
            return;
        const seat = freeMountSeat(owner);
        if (seat >= 0)
        {
            dismissFromVehicle(rider);
            rider.mounting.dismount();
            seatRider(rider, owner, seat);
            updatePassengerClick(owner);
            return;
        }
    }
    owner.auras.removeAura(aura);
}

private void seatRider(Character rider, Character owner, int seat)
{
    import dmangos.world.vehicles.vehicle : moveToPassengerSeat;

    auto seats = owner.state.mountSeats;
    seats.passengers[seat] = rider.state.guid;
    moveToPassengerSeat(rider, owner.state.guid, owner.state.position, cast(ubyte) seat, seats.seats[seat].offset);
}

/// A seated rider's location comes from the owner's position.
package(dmangos.world) Character riddenMount(Character rider)
{
    import dmangos.world.objects : HighGuid, highGuidOf;

    if (rider.map is null || rider.state is null || !rider.state.movement.has(MovementFlags.onTransport))
        return null;
    const guid = rider.state.movement.transportGuid;
    if (!guid || highGuidOf(guid) != HighGuid.player)
        return null;
    auto owner = rider.map.unit(guid).session;
    return owner !is null && owner.state.mountSeats !is null && owner.state.mountSeats.seatOf(rider.state.guid) >= 0
        ? owner : null;
}

/// Move passengers after their driver's own motion has been accepted.
package(dmangos.world) void carryMountedPassengers(Character owner)
{
    import dmangos.world.vehicles.vehicle : carryPlayerPassenger;

    const seats = owner.state.mountSeats;
    if (seats is null || owner.map is null)
        return;
    const at = owner.state.position;
    foreach (guid; seats.passengers)
        if (guid)
        {
            auto rider = owner.map.unit(guid).session;
            if (ridesVehicle(rider, owner.state.guid))
                carryPlayerPassenger(rider, at);
        }
}

/// The mount leaves, or is about to leave the map; drop its riders before its position changes ownership.
package(dmangos.world) void clearMountedPassengers(Character owner)
{
    const seats = owner.state.mountSeats;
    if (seats is null || owner.map is null)
        return;
    foreach (guid; seats.passengers)
        if (guid)
            if (auto rider = owner.map.unit(guid).session)
                if (ridesVehicle(rider, owner.state.guid))
                    leaveMount(rider, owner, No.asked);
}

/// The passenger's exit, transfer or death removes its ride aura from the owner.
package(dmangos.world) void leaveMount(Character rider, Character owner, Flag!"asked" asked)
{
    const seat = owner.state.mountSeats.seatOf(rider.state.guid);
    if (seat < 0 || (asked && !(owner.state.mountSeats.seats[seat].flags & canExit)))
        return;
    if (auto aura = owner.state.auras.find(rideMount, rider.state.guid))
        owner.auras.removeAura(aura);
    else
        releaseMountSeat(rider, owner, seat);
}

/// The ride aura expired or was removed, by the driver or by the rider.
package(dmangos.world) void mountAuraLost(Character owner, Aura aura)
{
    if (aura.spell.id != rideMount || !aura.has(AuraType.controlVehicle) || owner.map is null || owner.state.mountSeats is null)
        return;
    auto rider = owner.map.unit(aura.caster).session;
    if (!ridesVehicle(rider, owner.state.guid))
        return;
    const seat = owner.state.mountSeats.seatOf(aura.caster);
    if (seat >= 0)
        releaseMountSeat(rider, owner, seat);
}

private void releaseMountSeat(Character rider, Character owner, int seat)
{
    import dmangos.world.vehicles.vehicle : standAfterRide;

    owner.state.mountSeats.passengers[seat] = 0;
    standAfterRide(rider, owner.state.position);
    updatePassengerClick(owner);
}

package(dmangos.world) void switchMountSeat(Character rider, Character owner, int seat)
{
    auto seats = owner.state.mountSeats;
    if (seat < 0 || seat >= Vehicle.seatCount || seats.seats[seat] is null || !(seats.seats[seat].flags & canSwitch)
        || seats.passengers[seat])
        return;
    seats.passengers[seats.seatOf(rider.state.guid)] = 0;
    seatRider(rider, owner, seat);
}

package(dmangos.world) void stepMountSeat(Character rider, Character owner, int step)
{
    auto seats = owner.state.mountSeats;
    const from = seats.seatOf(rider.state.guid);
    enum n = cast(int) Vehicle.seatCount;
    foreach (i; 1 .. n)
    {
        const seat = (from + n + step * i) % n;
        if (seats.seats[seat] !is null && (seats.seats[seat].flags & canSwitch) && !seats.passengers[seat])
            return switchMountSeat(rider, owner, seat);
    }
}

package(dmangos.world) bool ejectMountedPassenger(Character owner, ulong guid)
{
    if (owner.state.mountSeats is null)
        return false;
    const seat = owner.state.mountSeats.seatOf(guid);
    if (seat >= 0 && (owner.state.mountSeats.seats[seat].flagsB & canEject))
        if (auto rider = owner.map.unit(guid).session)
            if (ridesVehicle(rider, owner.state.guid))
                leaveMount(rider, owner, No.asked);
    return true;
}
