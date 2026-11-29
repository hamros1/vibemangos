/**
 * The 1.12 client's object updates (docs/PROTOCOL.md): the update packet's blocks (creating an object, with its
 * movement part, changing its fields, sending it out of range), compressed when large; an object destroyed. The
 * fields' values are written by `UpdateValues` (`dmangos.world.objects`) on the field table of the build
 * (`dmangos.world.updatefields`); the spline of a walk under way by `writeSplineCreate` (`dmangos.world.spline`).
 */
module dmangos.protocol.update;

import std.bitmanip : nativeToBigEndian, nativeToLittleEndian;
import std.exception : enforce;

import dmangos.bytes;
import dmangos.protocol.packet : Packet, ServerPacket;
import dmangos.serialization;
import dmangos.world.opcodes;
import dmangos.world.movement : baseMoveSpeed, MovementFlags, MovementInfo, MoveType, Position;
import dmangos.world.objects : highGuidOf, HighGuid, UpdateValues, ValueAdjuster;
import dmangos.world.updatefields : Visibility;
import dmangos.world.spline : MoveSpline, SplineFlags, writeSplineCreate;
import std.zlib : compress;

/// `SMSG_UPDATE_OBJECT`; the body is built by `dmangos.world.objects.UpdateData`.
struct ServerUpdateObject
{
    mixin ServerPacket!(Opcode.SMSG_UPDATE_OBJECT);
    @Remainder ubyte[] body_;
}

/// `SMSG_COMPRESSED_UPDATE_OBJECT`
struct ServerCompressedUpdateObject
{
    mixin ServerPacket!(Opcode.SMSG_COMPRESSED_UPDATE_OBJECT);
    @Remainder ubyte[] body_;
}

/// `SMSG_DESTROY_OBJECT`: the client forgets an object (a player that left the world).
struct ServerDestroyObject
{
    mixin ServerPacket!(Opcode.SMSG_DESTROY_OBJECT);
    ulong guid;
}

/// The kind of an update block.
enum UpdateType : ubyte
{
    values = 0,
    movement = 1,
    createObject = 2,
    createObject2 = 3, /// a new object: a player, creature or game object that just appeared
    outOfRangeObjects = 4,
    nearObjects = 5,
}

/// What a create block's movement part holds.
enum UpdateFlags : ubyte
{
    none = 0x00,
    self = 0x01,          /// the receiving client's own player
    transport = 0x02,
    attackingTarget = 0x04,
    highGuid = 0x08,
    all = 0x10,           /// adds a uint32 1
    living = 0x20,        /// adds movement info and speeds
    hasPosition = 0x40,   /// adds a position, for objects that are not living
}


/// What the movement part of a create block contains.
struct MovementBlock
{
    ubyte flags;         /// a set of `UpdateFlags`
    MovementInfo info;   /// for `living`
    float[MoveType.max + 1] speeds = baseMoveSpeed; /// for `living`
    Position position;   /// for `hasPosition` without `living`
    uint highGuid;       /// for `highGuid`
    uint transportTime;  /// for `transport`: the path's time (elevators)
    const(MoveSpline)* spline; /// for `living` with `MovementFlags.splineEnabled`: the walk under way

    /// Writes the movement part, as `flags` selects it, without transports or attack targets.
    void write(ref ByteWriter writer) const
    {
        writer.put(flags);
        if (flags & UpdateFlags.living)
        {
            // A unit that is not walking a spline has no spline to show, whatever its flags say: a walk that
            // has ended (a replica's ends between its ticks) included. It stands, facing where it ended.
            const walking = info.has(MovementFlags.splineEnabled) && spline !is null && spline.showable;
            MovementInfo living = info;
            if (!walking && info.has(MovementFlags.splineEnabled))
            {
                living.flags &= ~(MovementFlags.splineEnabled | MovementFlags.forward);
                if (spline !is null && spline.initialized && (spline.flags & SplineFlags.finalAngle))
                    living.position.orientation = spline.facingAngle;
            }
            living.write(writer);
            foreach (speed; speeds)
                writer.put(speed);
            if (walking)
                writeSplineCreate(writer, *spline);
        }
        else if (flags & UpdateFlags.hasPosition)
        {
            writer.put(position.x);
            writer.put(position.y);
            writer.put(position.z);
            writer.put(position.orientation);
        }
        if (flags & UpdateFlags.highGuid)
            writer.put(highGuid);
        if (flags & UpdateFlags.all)
            writer.put(uint(1));
        if (flags & UpdateFlags.transport)
            writer.put(transportTime);
    }
}

/// Collects update blocks for one `SMSG_UPDATE_OBJECT`.
struct UpdateData
{
    private ByteWriter blocks;
    private uint count;
    private bool hasTransport; // a block creates a ship or zeppelin (the header says so)

    /// Number of blocks added.
    @property uint blockCount() const pure nothrow @nogc @safe
    {
        return count;
    }

    /// A create block, for a viewer that sees the fields `seen` covers.
    void addCreate(UpdateType type, ulong guid, const ref MovementBlock movement, const ref UpdateValues values,
        Visibility seen, scope ValueAdjuster adjust = null)
    in (type == UpdateType.createObject || type == UpdateType.createObject2)
    {
        blocks.put(cast(ubyte) type);
        blocks.putPackedGuid(guid);
        blocks.put(cast(ubyte) values.type);
        movement.write(blocks);
        values.writeCreate(blocks, seen, adjust);
        ++count;
        if (highGuidOf(guid) == HighGuid.moTransport)
            hasTransport = true;
    }

    /// A values block: the fields changed since the last `clearChanges`.
    void addValues(ulong guid, const ref UpdateValues values, Visibility seen, scope ValueAdjuster adjust = null)
    {
        blocks.put(cast(ubyte) UpdateType.values);
        blocks.putPackedGuid(guid);
        values.writeChanges(blocks, seen, adjust);
        ++count;
    }

    /// A values block with the slots `which`, whether they changed or not.
    void addSlots(ulong guid, const ref UpdateValues values, const(size_t)[] which, scope ValueAdjuster adjust = null)
    {
        blocks.put(cast(ubyte) UpdateType.values);
        blocks.putPackedGuid(guid);
        values.writeSlots(blocks, which, adjust);
        ++count;
    }

    /// Objects the viewer should forget, sent as one block.
    void addOutOfRange(const(ulong)[] guids)
    in (guids.length > 0)
    {
        blocks.put(cast(ubyte) UpdateType.outOfRangeObjects);
        blocks.put(cast(uint) guids.length);
        foreach (guid; guids)
            blocks.putPackedGuid(guid);
        ++count;
    }

    /// Adds the blocks of another update.
    void append()(auto ref const UpdateData other)
    {
        blocks.putBytes(other.blocks.data);
        count += other.count;
        hasTransport |= other.hasTransport;
    }

    /// Whether no block has been added.
    @property bool empty() const pure nothrow @nogc @safe
    {
        return count == 0;
    }

    /// Bytes of blocks so far, before compression.
    @property size_t byteSize() const pure nothrow @nogc @safe
    {
        return blocks.length;
    }

    /**
     * The packet body: the block count and whether a block creates a transport, then the blocks. Bodies over
     * 100 bytes are compressed.
     */
    UpdatePacket build() const
    {
        ByteWriter body_;
        body_.put(count);
        // Whether a block creates a transport: the 1.12 client sets a ship up from such a packet (as vmangos and
        // CMaNGOS send it); with 0, it crashed a few seconds after showing a zeppelin.
        body_.put(ubyte(hasTransport ? 1 : 0));
        body_.putBytes(blocks.data);
        if (body_.length <= 100)
            return UpdatePacket(false, body_.data.dup);

        ByteWriter compressed;
        compressed.put(cast(uint) body_.length);
        compressed.putBytes(cast(const(ubyte)[]) compress(body_.data, updateCompression));
        return UpdatePacket(true, compressed.data.dup);
    }
}

/**
 * The zlib level update packets are compressed with (the `Compression` setting: 1, the fastest,
 * by default); set from the configuration as the world starts. The world's thread's own: the only one that
 * builds update packets (the database writer's thread builds none).
 */
int updateCompression = 1;

/**
 * The most bytes of blocks one update packet should carry before it is compressed:
 * the largest packet the client accepts (32766 bytes), less 128 kept in reserve.
 */
enum size_t maxUpdatePacketBytes = 32_766 - 128;

/// An `SMSG_UPDATE_OBJECT` or `SMSG_COMPRESSED_UPDATE_OBJECT` body.
struct UpdatePacket
{
    bool compressed;
    ubyte[] body_;

    /// As a `Packet`: the opcode by whether it is compressed.
    Packet packet() const
    {
        return Packet(compressed ? Opcode.SMSG_COMPRESSED_UPDATE_OBJECT : Opcode.SMSG_UPDATE_OBJECT, body_);
    }
}
