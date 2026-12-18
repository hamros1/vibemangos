/**
 * Vehicles, their riders and accessories, for a creature's script (`CreatureVehicleHost`).
 * Mixed into `dmangos.world.creatures.scripthost.CreatureScripting`.
 */
module dmangos.world.creatures.scripthost.vehicles;

/// See the module documentation.
mixin template ScriptVehicles()
{
    import dmangos.scripting.api;

    EntityRef hostVehicleOf(EntityRef rider)
    {
        return castHost.hostVehicleOf(rider);
    }

    EntityRef hostPassengerIn(EntityRef vehicle, ubyte seat)
    {
        return castHost.hostPassengerIn(vehicle, seat);
    }

    ActionResult hostRefillVehicleAccessories(EntityRef vehicle)
    {
        if (world_ is null)
            return ActionResult.notHere;
        if (auto carrier = world_.creatureAt(vehicle.guid))
            if (carrier.alive && carrier.vehicleId)
            {
                seatAccessories(carrier);
                return ActionResult.ok;
            }
        return ActionResult.notHere;
    }

    ActionResult hostMoveVehicleAccessory(EntityRef vehicle, ubyte from, ubyte to)
    {
        auto carrier = world_ is null ? null : world_.creatureAt(vehicle.guid);
        if (carrier is null)
            return ActionResult.notHere;
        return moveAccessory(carrier, from, to) ? ActionResult.ok : ActionResult.notAllowed;
    }

    import dmangos.world.vehicles.vehicle : moveAccessory, seatAccessories, seatCreature;

    ActionResult hostBoardVehicle(EntityRef vehicle, int seat)
    {
        auto carrier = world_ is null ? null : world_.creatureAt(vehicle.guid);
        if (carrier is null || carrier.ai is null)
            return ActionResult.notHere;
        return seatCreature(carrier, me, seat) ? ActionResult.ok : ActionResult.notAllowed;
    }

    ActionResult hostLeaveVehicle(EntityRef rider) { return castHost.hostLeaveVehicle(rider); }
}
