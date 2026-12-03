/**
 * The 1.12 client's object updates (docs/PROTOCOL.md): the update packet's blocks (creating an object, with its
 * movement part, changing its fields, sending it out of range), compressed when large; an object destroyed. The
 * slots a viewer is told are `UpdateValues`' (`dmangos.world.objects`), on the field table of the build
 * (`dmangos.world.objects.updatefields`).
 */
module dmangos.protocol.update;

import std.bitmanip : nativeToBigEndian, nativeToLittleEndian;
import std.exception : enforce;

import dmangos.bytes;
import dmangos.protocol.packet : Packet, ServerPacket;
import dmangos.serialization;
import dmangos.world.session.opcodes;
import dmangos.world.objects.movement : baseMoveSpeed, createBlockSpeedOrder, MovementFlags, MovementInfo, MoveType,
    Position;
import dmangos.world.objects : highGuidOf, HighGuid, UpdateValues, ValueAdjuster;
import dmangos.world.objects.updatefields : Visibility;
import dmangos.vmap.math : putVector;
import dmangos.world.objects.spline : MoveSpline, SplineFlags;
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

    /**
     * Writes the movement part, as `flags` selects it, without transports or attack targets. In the 2.4.3 build
     * (`dmangos.clientversion`) the flags are 2.4.3's: `all` (an object of the world) becomes its high guid, and its
     * low guid for one not living, written as CMaNGOS-tbc's `BuildMovementUpdate` does (`guid`, `typeId`: the
     * object's); the speeds go in its order (`createBlockSpeedOrder`).
     */
    void write(ref ByteWriter writer, ulong guid = 0, ubyte typeId = 0) const
    {
        static if (imported!"dmangos.clientversion".isTbc)
        {
            enum ubyte lowGuidFlag = 0x08, highGuidFlag = 0x10;
            ubyte wire = flags & (UpdateFlags.self | UpdateFlags.transport | UpdateFlags.attackingTarget
                | UpdateFlags.living | UpdateFlags.hasPosition);
            if (flags & (UpdateFlags.all | UpdateFlags.highGuid))
                wire |= highGuidFlag;
            if ((flags & UpdateFlags.all) && !(flags & UpdateFlags.living))
                wire |= lowGuidFlag;
            writer.put(wire);
        }
        else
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
            foreach (type; createBlockSpeedOrder)
                writer.put(speeds[type]);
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
        static if (imported!"dmangos.clientversion".isTbc)
        {
            enum ubyte unitType = 3, playerType = 4;
            if (wire & lowGuidFlag) // (as CMaNGOS-tbc: a unit's and a player's are numbers the client wants)
                writer.put(typeId == unitType ? 0x0Bu : typeId == playerType ? (flags & UpdateFlags.self ? 0x15u : 0x08u)
                    : cast(uint) guid);
            if (wire & highGuidFlag)
                writer.put(flags & UpdateFlags.living ? 0u : cast(uint)(guid >> 32));
        }
        else
        {
            if (flags & UpdateFlags.highGuid)
                writer.put(highGuid);
            if (flags & UpdateFlags.all)
                writer.put(uint(1));
        }
        if (flags & UpdateFlags.transport)
            writer.put(transportTime);
    }
}

/**
 * The values part of a block: the mask's length in words, the words (a bit a slot), then the value of each slot the
 * mask names, as `values` stores it or as `adjust` changes it for this viewer (health in percent for strangers).
 */
void writeValues(ref ByteWriter writer, const ref UpdateValues values, const(uint)[] mask,
    scope ValueAdjuster adjust = null)
{
    writer.put(cast(ubyte) mask.length);
    foreach (word; mask)
        writer.put(word);
    foreach (i; 0 .. values.length)
        if (mask[i / 32] & (1u << (i % 32)))
            writer.put(adjust is null ? values[i] : adjust(i, values[i]));
}

/**
 * The walk so far in a create block, with the path as the 1.12 client's unit spline needs it: that is a
 * Catmull-Rom spline over `count - 3` segments, with a control point before the first point and one
 * after the last. The path here has the one after (its last point twice); the one before is the
 * first point again. Without it a straight walk (two points, three with the end repeated) has no
 * segment: the client builds no segment table, and reads it on the next frame (an access violation at
 * 0x453885, `fld [eax+esi*4]` with eax 0), unless it moved the unit before and has a table left.
 * Paths from movement maps mostly have more points, so they seldom show this.
 */
void writeSplineCreate(ref ByteWriter w, const ref MoveSpline spline)
in (spline.showable, "a create block shows a walk under way only")
{
    w.put(spline.flags);
    if (spline.flags & SplineFlags.finalAngle)
        w.put(spline.facingAngle);
    w.put(spline.timePassed);
    w.put(spline.duration);
    w.put(spline.id);
    w.put(cast(uint) spline.path.length + 1);
    putVector(w, spline.path[0]);
    foreach (point; spline.path)
        putVector(w, point);
    putVector(w, spline.finalDestination);
}

/// Collects update blocks for one `SMSG_UPDATE_OBJECT`.
struct UpdateData
{
    private ByteWriter blocks;
    private uint count;
    private bool hasTransport; // a block creates a ship or zeppelin (the header says so)
    // Objects to forget: one block, written first. The client takes the out-of-range block only as a packet's first
    // (the 3.3.5a client's `Packet_SMSG_UPDATE_OBJECT`, baaronz/decomp: elsewhere it is an unknown block and the rest
    // of the packet is dropped); CMaNGOS-classic's `UpdateData::BuildPacket` writes it first too.
    private ulong[] forgotten;

    /// Number of blocks added (the objects to forget one of them).
    @property uint blockCount() const pure nothrow @nogc @safe
    {
        return count + (forgotten.length != 0);
    }

    /// A create block, for a viewer that sees the fields `seen` covers.
    void addCreate(UpdateType type, ulong guid, const ref MovementBlock movement, const ref UpdateValues values,
        Visibility seen, scope ValueAdjuster adjust = null)
    in (type == UpdateType.createObject || type == UpdateType.createObject2)
    {
        blocks.put(cast(ubyte) type);
        blocks.putPackedGuid(guid);
        blocks.put(cast(ubyte) values.type);
        movement.write(blocks, guid, cast(ubyte) values.type);
        writeValues(blocks, values, values.createMask(seen), adjust);
        ++count;
        if (highGuidOf(guid) == HighGuid.moTransport)
            hasTransport = true;
    }

    /// A values block: the fields changed since the last `clearChanges`.
    void addValues(ulong guid, const ref UpdateValues values, Visibility seen, scope ValueAdjuster adjust = null)
    {
        blocks.put(cast(ubyte) UpdateType.values);
        blocks.putPackedGuid(guid);
        writeValues(blocks, values, values.changesSeen(seen), adjust);
        ++count;
    }

    /// A values block with the slots `which`, whether they changed or not.
    void addSlots(ulong guid, const ref UpdateValues values, const(size_t)[] which, scope ValueAdjuster adjust = null)
    {
        blocks.put(cast(ubyte) UpdateType.values);
        blocks.putPackedGuid(guid);
        writeValues(blocks, values, values.slotsMask(which), adjust);
        ++count;
    }

    /// Objects the viewer should forget, sent as one block.
    void addOutOfRange(const(ulong)[] guids)
    in (guids.length > 0)
    {
        forgotten ~= guids;
    }

    /// Adds the blocks of another update.
    void append()(auto ref const UpdateData other)
    {
        blocks.putBytes(other.blocks.data);
        count += other.count;
        hasTransport |= other.hasTransport;
        forgotten ~= other.forgotten;
    }

    /// Whether no block has been added.
    @property bool empty() const pure nothrow @nogc @safe
    {
        return count == 0 && forgotten.length == 0;
    }

    /// Bytes of blocks so far, before compression.
    @property size_t byteSize() const pure nothrow @nogc @safe
    {
        return blocks.length + (forgotten.length ? 5 + forgotten.length * 9 : 0);
    }

    /**
     * The packet body: the block count and whether a block creates a transport, then the blocks. Bodies over
     * 100 bytes are compressed.
     */
    UpdatePacket build() const
    {
        ByteWriter body_;
        body_.put(blockCount);
        // Whether a block creates a transport: the 1.12 client sets a ship up from such a packet (as vmangos and
        // CMaNGOS send it); with 0, it crashed a few seconds after showing a zeppelin.
        body_.put(ubyte(hasTransport ? 1 : 0));
        if (forgotten.length)
        {
            body_.put(cast(ubyte) UpdateType.outOfRangeObjects);
            body_.put(cast(uint) forgotten.length);
            foreach (guid; forgotten)
                body_.putPackedGuid(guid);
        }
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
