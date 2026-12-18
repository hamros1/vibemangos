/**
 * Guids as the client reads them: a high part that says what kind of object one names, and the low part's counter.
 */
module dmangos.protocol.guid;

import dmangos.clientversion : byVersion, isTbc;

/// The top 16 bits of a guid: what kind of object it is.
enum HighGuid : ushort
{
    player = 0x0000,
    item = 0x4000, /// items and containers alike
    gameObject = 0xF110,
    unit = 0xF130,
    pet = 0xF140,
    /// 3.3.5a: a creature that is a vehicle (`creature_def.vehicle_id`): the client seats a passenger only in a unit
    /// whose guid is this kind's, or a player's (`CGUnit_C::VehiclePassengerOnUpdateTransport`, baaronz/decomp)
    vehicle = 0xF150,
    dynamicObject = 0xF100, /// a spell's spot on the ground (`dmangos.world.objects.dynobject`)
    corpse = 0xF101,        /// low guid: its player's
    /// ships and zeppelins: the high part and the entry (2.4.3: 0x1FC0, CMaNGOS-tbc `HIGHGUID_MO_TRANSPORT`)
    moTransport = byVersion!(0x8000, 0x1FC0, 0x1FC0),
}

/// The full guid of an object with low guid `low`.
ulong makeGuid(HighGuid high, uint low) pure nothrow @nogc @safe
{
    return ulong(high) << 48 | low;
}

/// The guid of a creature or game object: its spawn's database guid (24 bits) and its entry.
ulong makeGuid(HighGuid high, uint entry, uint counter) pure nothrow @nogc @safe
in (counter < 1 << 24, "a creature or game object counter has 24 bits")
{
    return ulong(high) << 48 | ulong(entry) << 24 | counter;
}

/// A pet's guid: `HighGuid.pet`, its pet number (24 bits) and a counter (24 bits).
ulong makePetGuid(uint number, uint counter) pure nothrow @nogc @safe
{
    return ulong(HighGuid.pet) << 48 | ulong(number & 0xFF_FFFF) << 24 | (counter & 0xFF_FFFF);
}

/// A player's guid: not 0, and no high part (a player's is 0; a creature's, an object's, an item's are not).
bool isPlayerGuid(ulong guid) pure nothrow @nogc @safe
{
    return guid != 0 && guid <= uint.max;
}

/// The kind of object a guid names.
HighGuid highGuidOf(ulong guid) pure nothrow @nogc @safe
{
    return cast(HighGuid)(guid >> 48);
}

/// Whether `guid` names a creature of the world (a unit's, or a vehicle's), not a pet's.
bool isCreatureGuid(ulong guid) pure nothrow @nogc @safe
{
    const high = highGuidOf(guid);
    return high == HighGuid.unit || high == HighGuid.vehicle;
}

/// `guid` as its spawn's data names it: a vehicle's with a unit's high part, anything else's as it is.
ulong spawnGuid(ulong guid) pure nothrow @nogc @safe
{
    return highGuidOf(guid) == HighGuid.vehicle ? (guid & 0xFFFF_FFFF_FFFF) | ulong(HighGuid.unit) << 48 : guid;
}

/// The spawn's database guid in a creature's or game object's guid.
uint counterOf(ulong guid) pure nothrow @nogc @safe
{
    return cast(uint)(guid & 0xFF_FFFF);
}

/// The low 32 bits of a guid: the database id.
uint lowGuid(ulong guid) pure nothrow @nogc @safe
{
    return cast(uint) guid;
}

unittest
{
    assert(isPlayerGuid(7) && !isPlayerGuid(0) && !isPlayerGuid(makeGuid(HighGuid.unit, 1, 1)));
}

unittest
{
    const vehicle = makeGuid(HighGuid.vehicle, 27894, 5), unit = makeGuid(HighGuid.unit, 27894, 5);
    assert(isCreatureGuid(vehicle) && isCreatureGuid(unit) && !isCreatureGuid(makePetGuid(1, 1)));
    assert(spawnGuid(vehicle) == unit && spawnGuid(unit) == unit && spawnGuid(7) == 7);
}
