/**
 * 3.3.5a's vehicles: a creature with seats (`Vehicle.dbc`), and players riding in them.
 *
 * A player boards as aura 236 (`AuraType.controlVehicle`) of its own lands on the vehicle, in the seat the aura's
 * amount less one names (any free one for a negative), and leaves as the aura goes (it asked to, it died, the aura
 * ended). The client seats a unit as a move tells it the unit's transport and seat, with the transport's guid a
 * vehicle's (`HighGuid.vehicle`) or a player's (`CGUnit_C::VehiclePassengerOnUpdateTransport` and
 * `HandleMonsterMovePacket`, baaronz/decomp); a plain move takes it out.
 *
 * A creature rides the same way: by aura 236 of its own, by its script (`seatCreature`), or as one of the vehicle's
 * accessories. It is held in its seat (`Creature.seated`), carried along, and gets out as its aura goes, its script
 * says, it dies, or the vehicle dies or goes; an accessory that is the vehicle's own (`minion`) goes with it.
 */
module dmangos.world.vehicles.vehicle;

import std.typecons : Flag, No, Yes;

import dmangos.scripting.api : EntityRef, VehiclePassengerChanged;
import dmangos.world.character : Character;
import dmangos.world.objects : HighGuid, highGuidOf;
import dmangos.world.core.map : Map;
import dmangos.world.objects.movement : Position;
import dmangos.world.spells.ids : AuraType;
import dmangos.world.creatures.creature : Creature, TempSpawnType;
import dmangos.world.data.clientdata : ClientData, VehicleSeatEntry;
import dmangos.world.spells : SpellInfo;
import dmangos.world.spells.auras : Aura;
import dmangos.world.vehicles.playervehicle : ejectMountedPassenger, leaveMount, riddenMount, stepMountSeat, switchMountSeat;

/// Wrath's client picks this Opening spell for a lock of type Open From Vehicle.
package(dmangos.world) enum uint openFromVehicle = 61_437;

/// A vehicle's seats, and who sits in each.
final class Vehicle
{
    enum size_t seatCount = 8; /// `Vehicle.dbc`'s
    immutable uint id;
    const(VehicleSeatEntry)*[seatCount] seats; /// its seats, null where it names none
    ulong[seatCount] passengers;               /// who sits in each, 0 for no one
    private bool[seatCount] accessory;         // whether an accessory of the vehicle's sits there
    private bool[seatCount] minion;            // ditto, one that is the vehicle's own: it goes with it

    /// The seats of `Vehicle.dbc`'s record `vehicleId` (none without `client`).
    this(const ClientData client, uint vehicleId)
    {
        id = vehicleId;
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

// Select these declarations before the Character and aura modules import back into this module.
version (ClientWotlk)
{
    package(dmangos.world) bool canOpenFromVehicle(Character player)
    {
        return ridden(player) !is null;
    }

    // `VehicleSeat.dbc`'s flags (the client's, baaronz/decomp): whoever sits there drives; may leave it; may switch to
    // it; (its second flags) may be put out of it by the driver.
    private enum uint controlSeat = 0x800, exitableSeat = 0x200_0000, switchableSeat = 0x400_0000, ejectableSeat = 0x20;

    /// Player `p` boards `vehicle`, in seat `wanted` (negative: any free one), by `spell`'s aura; false if it cannot (no
    /// seat free, not a vehicle). It leaves any vehicle it rides, and its mount, first.
    bool boardVehicle(Character p, Creature vehicle, int wanted, const(SpellInfo)* spell = null)
    {
        auto map = vehicle.map;
        if (!vehicle.vehicleId || map is null || p.map !is map || !vehicle.alive)
            return false;
        if (vehicle.seating is null)
            vehicle.seating = new Vehicle(vehicle.client, vehicle.vehicleId);
        if (ridesVehicle(p, vehicle.guid))
            return true;
        dismissFromVehicle(p);
        const seat = vehicle.seating.seatFor(wanted, goneFrom(vehicle));
        if (seat < 0)
            return false;
        p.mounting.dismount();
        sit(p, vehicle, seat, spell);
        if (!p.state.knowsSpell(openFromVehicle))
        {
            import dmangos.protocol.packet : packet;
            import dmangos.protocol.spell : ServerLearnedSpell;

            p.deliver(packet(ServerLearnedSpell(openFromVehicle)));
        }
        return true;
    }

    /**
     * Player `p` moves to seat `seat` of the vehicle it rides (`CMSG_REQUEST_VEHICLE_SWITCH_SEAT`; its driver's
     * `CMSG_CHANGE_SEATS_ON_CONTROLLED_VEHICLE`): one the client lets a player switch to (`VehicleSeat.dbc` flag
     * 0x4000000, `CVehicle_C::GetVirtualSeatInfo`), and free. From the driver's seat it stops driving; into it, it drives.
     */
    void switchSeat(Character p, int seat)
    {
        if (auto owner = riddenMount(p))
            return switchMountSeat(p, owner, seat);
        auto vehicle = ridden(p);
        if (vehicle is null)
            return;
        const from = vehicle.seating.seatOf(p.state.guid);
        if (from < 0 || seat == from || seat < 0 || seat >= Vehicle.seatCount || vehicle.seating.seats[seat] is null
            || !(vehicle.seating.seats[seat].flags & switchableSeat) || vehicle.seating.seatFor(seat, goneFrom(vehicle)) != seat)
            return;
        vehicle.seating.passengers[from] = 0;
        passengerChanged(vehicle, p.state.guid, from, boarded: false);
        if (p.pets.charmed is vehicle && !(vehicle.seating.seats[seat].flags & controlSeat))
            p.pets.endCharm(Yes.keepAura);
        sit(p, vehicle, seat, seatSpell(p, vehicle));
    }

    /// Player `p` moves to the seat before its own (`step` -1: `CMSG_REQUEST_VEHICLE_PREV_SEAT`) or after it (1), the
    /// nearest one it may switch to, going round.
    void stepSeat(Character p, int step)
    {
        if (auto owner = riddenMount(p))
            return stepMountSeat(p, owner, step);
        auto vehicle = ridden(p);
        if (vehicle is null)
            return;
        const from = vehicle.seating.seatOf(p.state.guid);
        enum n = cast(int) Vehicle.seatCount;
        foreach (i; 1 .. n)
        {
            const seat = ((from + step * i) % n + n) % n;
            const entry = vehicle.seating.seats[seat];
            if (entry !is null && (entry.flags & switchableSeat) && vehicle.seating.seatFor(seat, goneFrom(vehicle)) == seat)
                return switchSeat(p, seat);
        }
    }

    /// Player `driver`, driving its vehicle, puts passenger `guid` out (`CMSG_EJECT_PASSENGER`), from a seat whose
    /// passenger may be put out (`VehicleSeat.dbc`'s second flags, 0x20: `CVehicle_C::GetVirtualSeatInfo`).
    void ejectPassenger(Character driver, ulong guid)
    {
        if (ejectMountedPassenger(driver, guid))
            return;
        auto vehicle = ridden(driver);
        if (vehicle is null || driver.pets.charmed !is vehicle || guid == driver.state.guid)
            return;
        const seat = vehicle.seating.seatOf(guid);
        if (seat < 0 || !(vehicle.seating.seats[seat].flagsB & ejectableSeat))
            return;
        if (auto passenger = cast(Character) vehicle.map.find(guid))
            dismissFromVehicle(passenger);
    }

    // `p` sits in seat `seat` of `vehicle` (free): those who see it, and its own client, are shown it seated
    // (`SMSG_MONSTER_MOVE_TRANSPORT`). In a control seat (flag 0x800: the client shows the vehicle's bar there,
    // `CVehiclePassenger_C::SetState`) it drives the vehicle, by `spell`'s aura.
    private void sit(Character p, Creature vehicle, int seat, const(SpellInfo)* spell)
    {
        vehicle.seating.passengers[seat] = p.state.guid;
        moveToPassengerSeat(p, vehicle.guid, vehicle.position, cast(ubyte) seat, vehicle.seating.seats[seat].offset);
        if ((vehicle.seating.seats[seat].flags & controlSeat) && p.pets.charmed !is vehicle)
        {
            p.pets.takeCharm(vehicle, spell, possess: true, vehicle: Yes.vehicle);
            scaleToGear(p, vehicle);
        }
        passengerChanged(vehicle, p.state.guid, seat, boarded: true);
    }

    /**
     * A siege vehicle's "Gear Scaling" ("Increases the health and damage of the vehicle according to the pilot's
     * power") as `driver` takes it: a percent for each item level its gear averages over 170 (205 in the Isle of
     * Conquest, patch 3.2's). The levels are TrinityCore 3.3.5's estimates (`spell_gen_vehicle_scaling`); which of the
     * spells of that name each vehicle has is recorded nowhere: Ulduar's engines take patch 3.1's first, Wintergrasp's
     * and the Strand's its second, the Isle's patch 3.2's.
     */
    private void scaleToGear(Character driver, Creature vehicle)
    {
        import std.typecons : Yes;
        import dmangos.world.spells.auras : makeAura;

        uint scaling;
        float from = 170;
        switch (vehicle.template_.entry)
        {
        case 33_060, 33_062, 33_109:
            scaling = 65_266;
            break;
        case 27_881, 28_094, 28_312, 32_627, 28_781:
            scaling = 65_635;
            break;
        case 34_775, 34_776, 34_793, 34_802, 35_069, 35_273:
            scaling = 66_668;
            from = 205;
            break;
        default:
            return;
        }
        const spell = driver.env.spellInfo(scaling);
        foreach (aura; vehicle.auras.list.dup)
            if (aura.spell.id == scaling)
                vehicle.loseAura(aura); // the last driver's
        const over = cast(int)(averageItemLevel(driver) - from);
        if (spell is null || over <= 0)
            return;
        bool isNew;
        auto aura = makeAura(spell, driver.state.guid, driver.state.level, -1, Yes.positive, [over, over, over]);
        vehicle.receiveAura(aura, isNew);
    }

    /// What `p`'s equipment averages: no shirt, tabard, off hand or ranged weapon counted, an empty slot as 0, and an
    /// item under epic as 13 levels lower (TrinityCore 3.3.5 `Player::GetAverageItemLevel`).
    float averageItemLevel(Character p)
    {
        import dmangos.world.core.defines : equipmentSlotBody, equipmentSlotEnd, equipmentSlotOffhand, equipmentSlotRanged,
            equipmentSlotTabard;

        import std.algorithm.comparison : among;

        float sum = 0;
        uint counted;
        foreach (ubyte slot; 0 .. equipmentSlotEnd)
        {
            if (slot == equipmentSlotBody || slot == equipmentSlotOffhand || slot == equipmentSlotRanged
                || slot == equipmentSlotTabard)
                continue;
            ++counted;
            if (const item = p.state.inventory.equipped(slot))
                sum += item.proto.details.itemLevel - (item.proto.details.quality.among(4, 5) ? 0 : 13);
        }
        return sum / counted;
    }

    /// Player `p` leaves the vehicle it rides, if it rides one: it stands where the vehicle is.
    void leaveVehicle(Character p)
    {
        import dmangos.world.objects.movement : MovementFlags;

        auto movement = &p.state.movement;
        if (p.map is null || !movement.has(MovementFlags.onTransport) || highGuidOf(movement.transportGuid) != HighGuid.vehicle)
            return;
        auto vehicle = p.map.creatureAt(movement.transportGuid);
        const seat = movement.transportSeat;
        if (vehicle !is null && vehicle.seating !is null)
            foreach (ref passenger; vehicle.seating.passengers)
                if (passenger == p.state.guid)
                    passenger = 0;
        standAfterRide(p, vehicle is null ? movement.position : vehicle.position);
        if (vehicle !is null && p.pets.charmed is vehicle) // the driver: the vehicle is its own again
            p.pets.endCharm();
        passengerChanged(vehicle, p.state.guid, seat, boarded: false);
        if (!p.state.knowsSpell(openFromVehicle))
        {
            import dmangos.protocol.packet : packet;
            import dmangos.protocol.spell : ServerRemovedSpell;

            p.deliver(packet(ServerRemovedSpell(openFromVehicle)));
        }
    }

    private void passengerChanged(Creature vehicle, ulong player, int seat, bool boarded)
    {
        if (vehicle !is null && vehicle.ai !is null && seat >= 0 && seat < Vehicle.seatCount)
            vehicle.ai.raiseFrom(VehiclePassengerChanged(EntityRef(player), cast(ubyte) seat, boarded));
    }

    /**
     * Player `p` gets out of the vehicle it rides (it died, teleports, boards another; `asked`: it asked to, from a seat
     * it may leave, `VehicleSeat.dbc` flag 0x2000000: `CGPetInfo::PetDismiss`): the aura that seats it ends, and it
     * leaves.
     */
    void dismissFromVehicle(Character p, Flag!"asked" asked = No.asked)
    {
        if (auto owner = riddenMount(p))
            return leaveMount(p, owner, asked);
        auto vehicle = ridden(p);
        if (vehicle is null)
        {
            leaveVehicle(p); // (its vehicle gone from the map)
            return;
        }
        const seat = vehicle.seating.seatOf(p.state.guid);
        if (asked && seat >= 0 && !(vehicle.seating.seats[seat].flags & exitableSeat))
            return;
        foreach (aura; vehicle.auras.list.dup)
            if (aura.caster == p.state.guid && aura.has(AuraType.controlVehicle))
            {
                vehicle.loseAura(aura);
                p.map.flushCreature(vehicle);
            }
        leaveVehicle(p);
    }

    // The vehicle `p` sits in, here; null if none.
    private Creature ridden(Character p)
    {
        const transport = p.state is null ? 0 : p.state.movement.transportGuid;
        if (p.map is null || highGuidOf(transport) != HighGuid.vehicle || !ridesVehicle(p, transport))
            return null;
        auto vehicle = p.map.creatureAt(transport);
        return vehicle is null || vehicle.seating is null ? null : vehicle;
    }

    // The spell of the aura that seats `p` in `vehicle`; null if none.
    private const(SpellInfo)* seatSpell(Character p, Creature vehicle)
    {
        foreach (aura; vehicle.auras.list)
            if (aura.caster == p.state.guid && aura.has(AuraType.controlVehicle))
                return aura.spell;
        return null;
    }

    // Whether a passenger of `vehicle` (a player, a creature) has left it by other ways (the map, its seat), for
    // `Vehicle.seatFor`.
    private bool delegate(ulong) goneFrom(Creature vehicle)
    {
        return (ulong guid) {
            import dmangos.world.objects.movement : MovementFlags;

            if (auto player = cast(Character) vehicle.map.find(guid))
                return !ridesVehicle(player, vehicle.guid);
            auto creature = vehicle.map.creatureAt(guid);
            return creature is null || !creature.alive || !creature.movement.has(MovementFlags.onTransport)
                || creature.movement.transportGuid != vehicle.guid;
        };
    }

    /// `vehicle` moved (its driver moved it, or it walks or flies): its passengers, in their seats, are where it is.
    void carryPassengers(Creature vehicle)
    {
        import dmangos.world.objects.transports : passengerPosition;

        if (vehicle.seating is null || vehicle.map is null)
            return;
        const at = vehicle.position;
        foreach (guid; vehicle.seating.passengers)
        {
            auto creature = guid ? vehicle.map.creatureAt(guid) : null;
            if (creature !is null && creature.movement.transportGuid == vehicle.guid)
            {
                const offset = creature.movement.transportOffset;
                Position seat;
                passengerPosition(at.x, at.y, at.z, at.orientation, offset.x, offset.y, offset.z, offset.orientation,
                    seat.x, seat.y, seat.z, seat.orientation);
                if (seat != creature.movement.position)
                {
                    creature.movement.position = seat;
                    vehicle.map.objectRelocated(creature);
                    carryPassengers(creature);
                }
                continue;
            }
            if (auto rider = guid ? cast(Character) vehicle.map.find(guid) : null)
                if (ridesVehicle(rider, vehicle.guid))
                    carryPlayerPassenger(rider, at);
        }
    }

    /**
     * `vehicle`'s accessories (`vehicle_accessory`: a drake's rider, a siege engine's gunner) appear in their seats, as it
     * first ticks after it spawns: summoned by it, held in place (they may still fight from their seats), shown seated
     * (`SMSG_MONSTER_MOVE_TRANSPORT`). One whose seat is not free goes again.
     */
    void seatAccessories(Creature vehicle)
    {
        vehicle.accessoriesSeated = true;
        auto map = vehicle.map;
        auto lore = map is null || vehicle.ai is null ? null : vehicle.ai.spellCaster().lore;
        if (lore is null)
            return;
        const accessories = lore.worldData.npcs.vehicles.accessories;
        const selected = vehicle.template_.entry in accessories;
        const list = selected is null ? vehicle.spawn.entry in accessories : selected;
        if (list is null)
            return;
        if (vehicle.seating is null)
            vehicle.seating = new Vehicle(vehicle.client, vehicle.vehicleId);
        const at = vehicle.position;
        const ambient = map.spawnPhases(vehicle.guid);
        const phases = ambient == uint.max ? 0 : ambient;
        foreach (accessory; *list)
        {
            const seat = vehicle.seating.seatFor(accessory.seat, goneFrom(vehicle)); // (-1: the first free one)
            if (seat < 0)
                continue;
            auto passenger = lore.summonCreature(map, accessory.entry, at, cast(TempSpawnType) accessory.summonType,
                accessory.summonTimerMs, vehicle.guid, phases);
            if (passenger !is null)
            {
                sitCreature(vehicle, passenger, cast(ubyte) seat);
                vehicle.seating.accessory[seat] = true;
                vehicle.seating.minion[seat] = accessory.minion;
            }
        }
    }

    /// Move a live creature accessory to a free seat on the same vehicle.
    bool moveAccessory(Creature vehicle, ubyte from, ubyte to)
    {
        auto seating = vehicle.seating;
        if (vehicle.map is null || seating is null || from >= Vehicle.seatCount || to >= Vehicle.seatCount || from == to)
            return false;
        auto passenger = vehicle.map.creatureAt(seating.passengers[from]);
        if (passenger is null || !passenger.alive || passenger.movement.transportGuid != vehicle.guid
            || seating.seatFor(to, goneFrom(vehicle)) != to)
            return false;
        const accessory = seating.accessory[from], minion = seating.minion[from];
        seating.passengers[from] = 0;
        sitCreature(vehicle, passenger, to);
        seating.accessory[to] = accessory;
        seating.minion[to] = minion;
        return true;
    }

    /// Creature `passenger`, not an accessory, takes seat `wanted` of `vehicle` (negative: any free one) and rides along,
    /// leaving any other vehicle it rides; false if it cannot.
    bool seatCreature(Creature vehicle, Creature passenger, int wanted)
    {
        if (!vehicle.vehicleId || vehicle.map is null || passenger.map !is vehicle.map || vehicle is passenger
            || !vehicle.alive || !passenger.alive)
            return false;
        if (vehicle.seating is null)
            vehicle.seating = new Vehicle(vehicle.client, vehicle.vehicleId);
        if (vehicle.seating.seatOf(passenger.guid) >= 0)
            return true;
        const seat = vehicle.seating.seatFor(wanted, goneFrom(vehicle));
        if (seat < 0)
            return false;
        dismissCreature(passenger);
        sitCreature(vehicle, passenger, cast(ubyte) seat);
        return true;
    }

    /// Creature `rider`'s `spell` landed on `vehicle` as `applied`: an aura 236 among its `effects` seats it, in the seat
    /// its amount (of `values`) less one names; with no such seat free the aura goes. On one that is no vehicle it does
    /// nothing.
    void rideByAura(Creature rider, Creature vehicle, const(SpellInfo)* spell, ubyte effects, const int[3] values,
        Aura applied)
    {
        if (rider is null || rider is vehicle || !vehicle.vehicleId)
            return;
        foreach (j; 0 .. 3)
            if ((effects & (1 << j)) && spell.casting.applyAuraName[j] == AuraType.controlVehicle)
            {
                if (!seatCreature(vehicle, rider, values[j] - 1))
                {
                    vehicle.loseAura(applied);
                    vehicle.map.flushCreature(vehicle);
                }
                return;
            }
    }

    /// Creature `rider` is about to leave the map: its seat is free.
    void vacateSeat(Creature rider)
    {
        leaveSeat(rider);
    }

    /// The objects `gone` are about to leave `map`: the creatures among them out of their seats, their passengers out of
    /// theirs. `gone` again.
    const(ulong)[] seatsVacated(Map map, const(ulong)[] gone)
    {
        foreach (guid; gone)
            if (auto creature = map.creatureAt(guid))
            {
                vacateSeat(creature);
                emptySeats(creature, gone: true);
            }
        return gone;
    }

    /// Creature `rider` gets out of the vehicle it rides, if it rides one: the auras that seat it end, and it comes down
    /// where its seat was.
    void dismissCreature(Creature rider)
    {
        import dmangos.world.creatures.motion : fallToGround;
        import dmangos.protocol.movement : monsterStop;

        auto vehicle = leaveSeat(rider);
        auto map = rider.map;
        if (map is null || (vehicle is null && !rider.seated))
            return;
        if (fallToGround(rider, map))
            return;
        if (vehicle !is null)
            rider.movement.position = vehicle.position;
        map.objectRelocated(rider);
        map.sendToObservers(rider.guid, monsterStop(rider.guid, rider.position, serverTimeOf(rider)));
    }

    /// Creature `rider` is thrown from the vehicle it rides toward `at`, at `speed` yards a second along the ground; false
    /// if it rides none.
    bool throwCreature(Creature rider, Position at, float speed)
    {
        import dmangos.world.creatures.motion : toss;

        if (!rider.alive || leaveSeat(rider) is null)
            return false;
        toss(rider, rider.map, at, speed);
        return true;
    }

    // `rider`'s seat is free and it sits in none; nobody is told yet. The vehicle it sat in, null for none.
    private Creature leaveSeat(Creature rider)
    {
        import dmangos.world.objects.movement : MovementFlags;

        if (!rider.seated || rider.map is null)
            return null;
        auto movement = &rider.movement;
        auto vehicle = rider.map.creatureAt(movement.transportGuid);
        movement.flags &= ~MovementFlags.onTransport;
        movement.transportGuid = 0;
        movement.transportOffset = typeof(movement.transportOffset).init;
        movement.transportSeat = 0xFF;
        if (vehicle is null || vehicle.seating is null)
            return null;
        foreach (seat, ref passenger; vehicle.seating.passengers)
            if (passenger == rider.guid)
            {
                passenger = 0;
                vehicle.seating.accessory[seat] = vehicle.seating.minion[seat] = false;
            }
        bool lost;
        foreach (aura; vehicle.auras.list.dup)
            if (aura.caster == rider.guid && aura.has(AuraType.controlVehicle))
            {
                vehicle.loseAura(aura);
                lost = true;
            }
        if (lost)
            vehicle.map.flushCreature(vehicle);
        return vehicle;
    }

    private uint serverTimeOf(Creature creature)
    {
        auto lore = creature.ai is null ? null : creature.ai.spellCaster().lore;
        return lore is null ? 0 : lore.serverTime();
    }

    /// Creature `rider` died: it falls out of its seat, unless it is an accessory (its vehicle keeps the body there).
    void passengerDied(Creature rider)
    {
        if (rider.seated && rider.map !is null)
        {
            auto vehicle = rider.map.creatureAt(rider.movement.transportGuid);
            const seat = vehicle is null || vehicle.seating is null ? -1 : vehicle.seating.seatOf(rider.guid);
            if (seat < 0 || !vehicle.seating.accessory[seat])
                dismissCreature(rider);
        }
    }

    /// `vehicle` died, or (`gone`) is about to leave its map: its passengers get out; its own accessories go with it, with
    /// its body a little later.
    void emptySeats(Creature vehicle, bool gone)
    {
        enum uint minionStaysMs = 2000;

        if (vehicle.seating is null || vehicle.map is null)
            return;
        auto map = vehicle.map;
        foreach (seat; 0 .. Vehicle.seatCount)
        {
            const guid = vehicle.seating.passengers[seat];
            if (!guid)
                continue;
            auto creature = map.creatureAt(guid);
            if (creature is null)
            {
                auto rider = cast(Character) map.find(guid);
                if (gone && ridesVehicle(rider, vehicle.guid))
                    dismissFromVehicle(rider);
            }
            else if (creature.movement.transportGuid != vehicle.guid)
                continue;
            else if (!vehicle.seating.minion[seat])
                dismissCreature(creature);
            else if (gone)
                creature.unsummon(map);
            else if (creature.ai !is null)
                creature.ai.despawnFor(minionStaysMs);
        }
    }

    // `passenger` sits in seat `seat` of `vehicle` (free), where it is held: those who see it are shown it seated.
    private void sitCreature(Creature vehicle, Creature passenger, ubyte seat)
    {
        import dmangos.protocol.movement : monsterStopInSeat;
        import dmangos.world.creatures.motion : haltInPlace;
        import dmangos.world.objects.movement : MovementFlags;
        import dmangos.world.objects.transports : passengerPosition;

        haltInPlace(passenger);
        const offset = vehicle.seating.seats[seat].offset;
        vehicle.seating.passengers[seat] = passenger.guid;
        vehicle.seating.accessory[seat] = vehicle.seating.minion[seat] = false;
        auto movement = &passenger.movement;
        movement.flags |= MovementFlags.onTransport;
        movement.transportGuid = vehicle.guid;
        movement.transportOffset = Position(offset[0], offset[1], offset[2], 0);
        movement.transportSeat = seat;
        const at = vehicle.position;
        passengerPosition(at.x, at.y, at.z, at.orientation, offset[0], offset[1], offset[2], 0, movement.position.x,
            movement.position.y, movement.position.z, movement.position.orientation);
        auto map = vehicle.map;
        map.objectRelocated(passenger);
        map.sendToObservers(passenger.guid, monsterStopInSeat(passenger.guid, vehicle.guid, seat,
            movement.transportOffset, serverTimeOf(passenger)));
    }

    /// Aura `aura` of `vehicle`'s went: if it seated its caster there, the caster gets out.
    void vehicleAuraLost(Creature vehicle, Aura aura)
    {
        if (vehicle.seating is null || !aura.has(AuraType.controlVehicle))
            return;
        if (auto creature = vehicle.map.creatureAt(aura.caster))
        {
            if (creature.seated && creature.movement.transportGuid == vehicle.guid)
                dismissCreature(creature);
        }
        else if (auto rider = cast(Character) vehicle.map.find(aura.caster))
            if (ridesVehicle(rider, vehicle.guid))
                leaveVehicle(rider);
    }
}
else
{
    // Older builds use the shared call sites for movement and auras but have no vehicle seats.
    package(dmangos.world) bool canOpenFromVehicle(Character player) { return false; }
    bool boardVehicle(Character p, Creature vehicle, int wanted, const(SpellInfo)* spell = null) { return false; }
    void switchSeat(Character p, int seat) {}
    void stepSeat(Character p, int step) {}
    void ejectPassenger(Character driver, ulong guid) {}
    void leaveVehicle(Character p) {}
    void dismissFromVehicle(Character p, Flag!"asked" asked = No.asked) {}
    void carryPassengers(Creature vehicle) {}
    void seatAccessories(Creature vehicle) {}
    bool moveAccessory(Creature vehicle, ubyte from, ubyte to) { return false; }
    bool seatCreature(Creature vehicle, Creature passenger, int wanted) { return false; }
    void rideByAura(Creature rider, Creature vehicle, const(SpellInfo)* spell, ubyte effects, const int[3] values,
        Aura applied) {}
    void vacateSeat(Creature rider) {}
    const(ulong)[] seatsVacated(Map map, const(ulong)[] gone) { return gone; }
    void dismissCreature(Creature rider) {}
    bool throwCreature(Creature rider, Position at, float speed) { return false; }
    void passengerDied(Creature rider) {}
    void emptySeats(Creature vehicle, bool gone) {}
    void vehicleAuraLost(Creature vehicle, Aura aura) {}
}

/// Seat a player on a vehicle's authoritative transport offset and show the attachment to its observers.
package(dmangos.world) void moveToPassengerSeat(Character rider, ulong vehicle, Position at, ubyte seat,
    const ref float[3] offset)
{
    import dmangos.protocol.movement : monsterStopInSeat;
    import dmangos.world.objects.movement : MovementFlags;
    import dmangos.world.objects.transports : passengerPosition;

    auto map = rider.map;
    auto movement = &rider.state.movement;
    movement.flags = MovementFlags.onTransport;
    movement.transportGuid = vehicle;
    movement.transportOffset = Position(offset[0], offset[1], offset[2], 0);
    movement.transportSeat = seat;
    movement.transportTime = 0;
    passengerPosition(at.x, at.y, at.z, at.orientation, offset[0], offset[1], offset[2], 0, movement.position.x,
        movement.position.y, movement.position.z, movement.position.orientation);
    map.relocated(rider);
    map.sendToWatchers(rider, monsterStopInSeat(rider.state.guid, vehicle, seat, movement.transportOffset,
        rider.serverTime()), Yes.includeSelf);
}

/// Keep a seated player's world position aligned with a moving vehicle.
package(dmangos.world) void carryPlayerPassenger(Character rider, Position at)
{
    import dmangos.world.objects.transports : passengerPosition;

    auto movement = &rider.state.movement;
    const offset = movement.transportOffset;
    Position seat;
    passengerPosition(at.x, at.y, at.z, at.orientation, offset.x, offset.y, offset.z, offset.orientation,
        seat.x, seat.y, seat.z, seat.orientation);
    if (seat == movement.position)
        return;
    movement.position = seat;
    rider.map.relocated(rider);
}

/// A player gets out of its seat and stands at the vehicle's position.
package(dmangos.world) void standAfterRide(Character rider, Position at)
{
    import dmangos.protocol.movement : monsterStop;
    import dmangos.world.objects.movement : MovementFlags;

    auto movement = &rider.state.movement;
    movement.flags = MovementFlags.none;
    movement.transportGuid = 0;
    movement.transportOffset = typeof(movement.transportOffset).init;
    movement.transportSeat = 0xFF;
    movement.position = at;
    rider.map.relocated(rider);
    rider.map.sendToWatchers(rider, monsterStop(rider.state.guid, at, rider.serverTime()), Yes.includeSelf);
}

/// Whether player `p` (null: none) sits in vehicle `vehicleGuid`.
bool ridesVehicle(const Character p, ulong vehicleGuid)
{
    import dmangos.world.objects.movement : MovementFlags;

    return p !is null && p.state !is null && p.state.movement.has(MovementFlags.onTransport)
        && p.state.movement.transportGuid == vehicleGuid;
}
