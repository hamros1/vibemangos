/**
 * 3.3.5a's vehicles' world data: which `Vehicle.dbc` record a creature is (`creature_def.vehicle_id`, the cores'
 * `VehicleId`: the client's data has the records but not which creature is which), and the creatures a vehicle
 * carries in its seats as it appears (`vehicle_accessory`, TrinityCore's `vehicle_template_accessory`), and the
 * spells on its bar for whoever drives it (`vehicle_spell`).
 */
module dmangos.world.vehicles.data;

import dmangos.clientversion : isWotlk;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.spells : SpellInfo;

/// A trajectory spell can have a self-only range on its launcher. Use the impact spell's range in that case.
float vehicleAimRange(const ref SpellInfo launcher, const WorldData world, const ClientData client)
{
    import dmangos.world.spells : SpellEffect;
    import dmangos.world.spells.casting : range;

    const direct = range(launcher, client)[1];
    if (direct > 0)
        return direct;
    foreach (i, effect; launcher.effect)
        if (effect == SpellEffect.triggerMissile)
            if (const impact = world.spells.spell(launcher.triggerSpell[i]))
                return range(*impact, client)[1];
    return 0;
}

/// A creature a vehicle carries in a seat as it appears.
struct VehicleAccessory
{
    byte seat;           /// its seat, an index of `Vehicle.dbc`'s eight
    uint entry;          /// the creature
    bool minion;         /// it is the vehicle's (a summon of it), not a creature of its own
    ubyte summonType;    /// how it goes (a `TempSpawnType`: the importer turns TrinityCore's `TempSummonType` into ours)
    uint summonTimerMs;  /// ditto, after how long
}

/// See the module documentation.
struct VehicleData
{
    uint[uint] vehicleOf;                  /// the `Vehicle.dbc` record of a creature, by entry
    VehicleAccessory[][uint] accessories;  /// a vehicle's accessories, by its creature's entry
    uint[][uint] spells;                   /// the spells on a vehicle's bar, by its creature's entry, in slot order

    /// Loads them from `world` (none before 3.3.5a).
    static VehicleData load(C)(C world)
    {
        VehicleData data;
        static if (isWotlk)
        {
            foreach (row; world.query!"SELECT id, vehicle_id FROM creature_def WHERE vehicle_id <> 0"())
                data.vehicleOf[row.get!uint(0)] = row.get!uint(1);
            foreach (row; world.query!("SELECT creature_def_id, seat, accessory_creature_def_id, minion, summon_type, "
                    ~ "summon_timer_ms FROM vehicle_accessory")())
                data.accessories.require(row.get!uint(0), null) ~= VehicleAccessory(cast(byte) row.get!int(1),
                    row.get!uint(2), row.get!uint(3) != 0, cast(ubyte) row.get!uint(4), row.get!uint(5));
            foreach (row; world.query!"SELECT creature_def_id, spell_id FROM vehicle_spell ORDER BY creature_def_id, slot"())
                data.spells.require(row.get!uint(0), null) ~= row.get!uint(1);
        }
        return data;
    }
}
