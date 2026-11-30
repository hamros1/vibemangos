/**
 * Dynamic objects: the spot a persistent area aura covers
 * (Blizzard, Consecration, Rain of Fire), seen by the clients as the spell's effect on the ground.
 * The caster's session ticks it (`dmangos.world.spells.spellhandlers`); here is what the clients see of it.
 */
module dmangos.world.objects.dynobject;

import dmangos.world.objects.movement : Position;
import dmangos.world.objects;
import dmangos.world.cluster.replication : Replicable;
import dmangos.world.objects.updatefields;

/// See the module documentation.
final class DynamicObject : Replicable
{
    immutable ulong guid_;
    immutable float radius;
    Position at;
    UpdateValues values;

    /// `spell`'s spot of `radius` yards at `at`, cast by `caster`.
    this(uint counter, ulong caster, uint spell, size_t effect, float radius, Position at)
    {
        guid_ = makeGuid(HighGuid.dynamicObject, counter);
        this.radius = radius;
        this.at = at;
        values = UpdateValues(TypeId.dynamicObject);
        values.set!OBJECT_FIELD_GUID(guid_);
        values.set!OBJECT_FIELD_ENTRY(spell);
        values.set!OBJECT_FIELD_SCALE_X(1.0f);
        values.set!DYNAMICOBJECT_CASTER(caster);
        values.setByte!DYNAMICOBJECT_BYTES(0, cast(ubyte)(1 << effect)); // which effect
        values.set!DYNAMICOBJECT_SPELLID(spell);
        values.set!DYNAMICOBJECT_RADIUS(radius);
        values.set!DYNAMICOBJECT_POS_X(at.x);
        values.set!DYNAMICOBJECT_POS_Y(at.y);
        values.set!DYNAMICOBJECT_POS_Z(at.z);
        values.set!DYNAMICOBJECT_FACING(at.orientation);
        values.clearChanges();
    }

    /// Its guid.
    @property ulong guid() const
    {
        return guid_;
    }

    /// Where it lies.
    @property Position position() const
    {
        return at;
    }

    /// Its fields.
    ref UpdateValues fields()
    {
        return values;
    }

    /// Ground effects are stationary.
    MovementBlock motion(uint serverTime) const
    {
        MovementBlock block;
        block.flags = UpdateFlags.all | UpdateFlags.hasPosition;
        block.position = at;
        return block;
    }

    /// Its create block: a position and its fields (`UPDATEFLAG_ALL | UPDATEFLAG_HAS_POSITION`).
    UpdateData appearance(uint serverTime) const
    {
        const movement = motion(serverTime);
        UpdateData update;
        update.addCreate(UpdateType.createObject, guid_, movement, values, seenByEveryone);
        return update;
    }
}

unittest
{
    import dmangos.world.cluster.replication : encodeState, Replica;

    auto spot = new DynamicObject(5, 7, 10, 0, 8, Position(1, 2, 3, 0));
    assert(highGuidOf(spot.guid) == HighGuid.dynamicObject && spot.values.get!DYNAMICOBJECT_SPELLID == 10);
    assert(spot.values.get!DYNAMICOBJECT_RADIUS == 8 && spot.appearance(0).blockCount == 1);
    auto observed = new Replica(spot.guid, 2, encodeState(spot, 0));
    assert(observed.position == spot.position && observed.fields.get!DYNAMICOBJECT_RADIUS == 8
        && observed.appearance(0).blockCount == 1);
}
