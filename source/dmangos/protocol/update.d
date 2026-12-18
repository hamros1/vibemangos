/**
 * The 1.12 client's object updates (docs/PROTOCOL.md): the update packet's blocks (creating an object, with its
 * movement part, changing its fields, sending it out of range), compressed when large; an object destroyed. The
 * slots a viewer is told are `UpdateValues`' (`dmangos.world.objects`), on the field table of the build
 * (`dmangos.protocol.updatefields`).
 */
module dmangos.protocol.update;

import dmangos.bytes;
import dmangos.protocol.packet : Packet, ServerPacket;
import dmangos.serialization;
import dmangos.protocol.opcodes;
import dmangos.protocol.movementinfo : baseMoveSpeed, createBlockSpeedOrder, MovementFlags, MovementInfo, MoveType,
    Position;
import dmangos.protocol.guid : highGuidOf, HighGuid;
import dmangos.protocol.updatefields : Visibility;
import dmangos.vmap.math : putVector, Vector3;
import dmangos.protocol.movement : SplineFlags, wireSplineFlags;
import std.zlib : compress;
import dmangos.clientversion : isTbc, isWotlk;

enum size_t shownAuraSlots = 255; /// as `dmangos.world.spells.auras.maxAuras`: any byte but 0xFF (no slot)
enum ushort firstAuraWord = 0x8000; /// the number of the first slot's first word
enum size_t wordsPerAura = 6; /// spell; flags, level and stack; caster (2); longest and remaining time

/// The flags of `SMSG_AURA_UPDATE` (the 3.3.5a client's `OnAuraUpdate`; TrinityCore 3.3.5 `AuraFlags`).
enum uint auraShownEffects = 0x07, auraShownSelfCast = 0x08, auraShownPositive = 0x10, auraShownTimed = 0x20,
    auraShownNegative = 0x80;

/// Changes the value of slot `slot` for one viewer.
alias ValueAdjuster = uint delegate(size_t slot, uint value) const;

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

/**
 * 2.4.3's and 3.3.5a's low-guid word of a create block: a number the client wants for a unit (0x0B) and a player (0x15
 * the viewer itself, 0x08 another), the low guid of anything else (as CMaNGOS-tbc's `BuildMovementUpdate`).
 */
uint createLowGuidWord(ubyte typeId, bool isSelf, ulong guid) pure nothrow @nogc @safe
{
    enum ubyte unitType = 3, playerType = 4;
    if (typeId == unitType)
        return 0x0B;
    if (typeId == playerType)
        return isSelf ? 0x15 : 0x08;
    return cast(uint) guid;
}

unittest
{
    assert(createLowGuidWord(3, false, 7) == 0x0B && createLowGuidWord(4, true, 7) == 0x15);
    assert(createLowGuidWord(4, false, 7) == 0x08 && createLowGuidWord(5, false, 0xF110_0000_0000_0007) == 7);
}

static if (isWotlk)
{
    /**
     * 3.3.5a's `SMSG_AURA_UPDATE_ALL` (every aura the unit shows; the client clears the others) or `SMSG_AURA_UPDATE`
     * (the slots that changed; spell 0 empties one): the client's `Packet_AuraUpdate` and `AuraData::Unpack`.
     */
    Packet auraUpdate(Values)(ulong guid, const ref Values values, bool all)
    {
        ByteWriter w;
        w.putPackedGuid(guid);
        foreach (i; 0 .. shownAuraSlots)
        {
            const aura = values.shownAuras[i];
            if (all ? !aura.spell : !values.shownAuras.slotChanged(i))
                continue;
            w.put(cast(ubyte) i);
            w.put(aura.spell);
            if (!aura.spell)
                continue;
            w.put(aura.flags);
            w.put(aura.level);
            w.put(aura.stack);
            if (!(aura.flags & auraShownSelfCast))
                w.putPackedGuid(aura.caster);
            if (aura.flags & auraShownTimed)
            {
                w.put(cast(uint) aura.longest);
                w.put(cast(uint) aura.remaining);
            }
        }
        return Packet(all ? Opcode.SMSG_AURA_UPDATE_ALL : Opcode.SMSG_AURA_UPDATE, w.data);
    }
}

/// What the movement part of a create block contains (`Spline`: the walk's type, `dmangos.world.objects.spline`'s
/// `MoveSpline`; the game names this `dmangos.world.objects.MovementBlock`).
struct MovementBlockOf(Spline)
{
    ubyte flags;         /// a set of `UpdateFlags`
    MovementInfo info;   /// for `living`
    float[MoveType.max + 1] speeds = baseMoveSpeed; /// for `living`
    Position position;   /// for `hasPosition` without `living`
    uint highGuid;       /// for `highGuid`
    uint transportTime;  /// for `transport`: the path's time (elevators)
    uint vehicleId;      /// 3.3.5a: a vehicle's `Vehicle.dbc` record (0: not one), with its facing (`living`'s)
    const(Spline)* spline; /// for `living` with `MovementFlags.splineEnabled`: the walk under way

    /**
     * Writes the movement part, as `flags` selects it, without transports or attack targets. In the 2.4.3 build
     * (`dmangos.clientversion`) the flags are 2.4.3's: `all` (an object of the world) becomes its high guid, and its
     * low guid for one not living, written as CMaNGOS-tbc's `BuildMovementUpdate` does (`guid`, `typeId`: the
     * object's); the speeds go in its order (`createBlockSpeedOrder`).
     */
    void write(ref ByteWriter writer, ulong guid = 0, ubyte typeId = 0, ulong packedRotation = 0) const
    {
        static if (isTbc)
        {
            enum ubyte lowGuidFlag = 0x08, highGuidFlag = 0x10;
            enum ushort rotationFlag = 0x200; // 3.3.5a: a game object's packed rotation (`CClientObjCreate::Get`)
            ushort wire = flags & (UpdateFlags.self | UpdateFlags.transport | UpdateFlags.attackingTarget
                | UpdateFlags.living | UpdateFlags.hasPosition);
            if (flags & (UpdateFlags.all | UpdateFlags.highGuid))
                wire |= highGuidFlag;
            if ((flags & UpdateFlags.all) && !(flags & UpdateFlags.living))
                wire |= lowGuidFlag;
            static if (isWotlk)
            {
                enum ubyte gameObjectType = 5;
                enum ushort vehicleFlag = 0x80; // its vehicle and facing (`CClientObjCreate::Get`)
                if (typeId == gameObjectType)
                    wire |= rotationFlag;
                if (vehicleId)
                    wire |= vehicleFlag;
                writer.put(wire); // 3.3.5a's flags are 16 bits
            }
            else
                writer.put(cast(ubyte) wire);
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
            static if (isWotlk)
                writer.put(pitchRate); // 3.3.5a's ninth (`CClientMoveUpdate`'s reader)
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
        static if (isTbc)
        {
            if (wire & lowGuidFlag)
                writer.put(createLowGuidWord(typeId, (flags & UpdateFlags.self) != 0, guid));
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
        static if (isWotlk)
        {
            if (vehicleId) // (after the transport's time, before the rotation: the client's order)
            {
                writer.put(vehicleId);
                writer.put(info.position.orientation);
            }
            if (wire & rotationFlag)
                writer.put(packedRotation);
        }
    }
}

/// 3.3.5a: a vehicle's create block names its `Vehicle.dbc` record and facing (flag 0x80), after the transport's time.
static if (isWotlk) unittest
{
    static struct NoWalk
    {
        enum showable = false, initialized = false;
        enum uint flags = 0, id = 0;
        enum float facingAngle = 0;
        enum int timePassed = 0, duration = 0;
        enum Vector3[] path = null;
        enum finalDestination = Vector3.init;
    }
    MovementBlockOf!NoWalk block;
    block.flags = UpdateFlags.hasPosition | UpdateFlags.transport;
    block.position = Position(1, 2, 3, 0.5f);
    block.info.position.orientation = 1.25f;
    block.transportTime = 77;
    block.vehicleId = 312;
    ByteWriter w;
    block.write(w);
    auto r = ByteReader(w.data);
    assert((r.read!ushort & 0x80) != 0, "the vehicle flag");
    foreach (_; 0 .. 4)
        r.read!float;
    assert(r.read!uint == 77 && r.read!uint == 312 && r.read!float == 1.25f && r.remaining == 0);
}

/// 3.3.5a: the pitch rate a create block names (the client's base rate, radians a second).
enum float pitchRate = 3.141594f;

/**
 * A rotation (quaternion x, y, z, w) packed as 3.3.5a's create block sends it: x in 22 bits from bit 42, y and z in 21
 * bits from bits 21 and 0, signed fractions, all negated when w is negative (w follows from them). The client unpacks
 * it in its engine (`C4QuaternionCompressed`, not in the decompilation); the layout is TrinityCore 3.3.5's
 * `GameObject::UpdatePackedRotation`.
 */
ulong packRotation(const float[4] q) pure nothrow @nogc @safe
{
    enum long packYZ = 1L << 20, packX = packYZ << 1;
    enum long maskYZ = (packYZ << 1) - 1, maskX = (packX << 1) - 1;
    const sign = q[3] >= 0 ? 1 : -1;
    const long x = cast(int)(q[0] * packX) * sign & maskX;
    const long y = cast(int)(q[1] * packYZ) * sign & maskYZ;
    const long z = cast(int)(q[2] * packYZ) * sign & maskYZ;
    return cast(ulong)(z | y << 21 | x << 42);
}

unittest
{
    // No turn: all zero; half a turn about z (0, 0, 1, 0): z at its largest.
    assert(packRotation([0, 0, 0, 1]) == 0);
    assert(packRotation([0, 0, 0.5f, 0.866f]) == (cast(ulong)(0.5f * (1L << 20)) & 0x1F_FFFF));
    assert(packRotation([0, 0, 0.5f, -0.866f]) == (cast(ulong)(-cast(long)(0.5f * (1L << 20))) & 0x1F_FFFF),
        "w negative: the others negated");
}

/**
 * The values part of a block: the mask's length in words, the words (a bit a slot), then the value of each slot the
 * mask names, as `values` stores it or as `adjust` changes it for this viewer (health in percent for strangers).
 */
void writeValues(Values)(ref ByteWriter writer, const ref Values values, const(uint)[] mask,
    scope ValueAdjuster adjust = null)
{
    // Only as many words as the client's fields take: slots past them are the server's (`Visibility.serverOnly`).
    const words = (values.clientLength + 31) / 32;
    if (mask.length > words)
        mask = mask[0 .. words];
    writer.put(cast(ubyte) mask.length);
    foreach (word; mask)
        writer.put(word);
    foreach (i; 0 .. values.clientLength)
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
void writeSplineCreate(Spline)(ref ByteWriter w, const ref Spline spline)
in (spline.showable, "a create block shows a walk under way only")
{
    w.put(wireSplineFlags(spline.flags));
    if (spline.flags & SplineFlags.finalAngle)
        w.put(spline.facingAngle);
    w.put(spline.timePassed);
    w.put(spline.duration);
    w.put(spline.id);
    // 3.3.5a: its duration's two factors, the vertical acceleration and the effect's start, then the points as they
    // are (a linear path), then the spline's mode, before the destination (the client's `CMoveSpline` reader,
    // baaronz/decomp; the mode byte, read in the client's engine, as TrinityCore 3.3.5's `WriteCreate`).
    static if (isWotlk)
    {
        w.put(1.0f);
        w.put(1.0f);
        w.put(0.0f);
        w.put(uint(0));
        w.put(cast(uint) spline.path.length);
        foreach (point; spline.path)
            putVector(w, point);
        enum ubyte linear = 0;
        w.put(linear);
        putVector(w, spline.finalDestination);
    }
    else
    {
        w.put(cast(uint) spline.path.length + 1);
        putVector(w, spline.path[0]);
        foreach (point; spline.path)
            putVector(w, point);
        putVector(w, spline.finalDestination);
    }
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
    private Packet[] after; // 3.3.5a's auras of its units, which the client takes once it knows them

    /// Number of blocks added (the objects to forget one of them).
    @property uint blockCount() const pure nothrow @nogc @safe
    {
        return count + (forgotten.length != 0);
    }

    /// A create block, for a viewer that sees the fields `seen` covers.
    void addCreate(Values, Spline)(UpdateType type, ulong guid, const ref MovementBlockOf!Spline movement,
        const ref Values values, Visibility seen, scope ValueAdjuster adjust = null)
    in (type == UpdateType.createObject || type == UpdateType.createObject2)
    {
        blocks.put(cast(ubyte) type);
        blocks.putPackedGuid(guid);
        blocks.put(cast(ubyte) values.type);
        static if (isWotlk)
        {
            // A game object's rotation: kept past the client's fields, sent packed in the movement part.
            import dmangos.protocol.updatefields : GAMEOBJECT_ROTATION, TypeId;

            ulong rotation;
            if (values.type == TypeId.gameObject)
            {

                float[4] q;
                foreach (i; 0 .. 4)
                    q[i] = values.get!GAMEOBJECT_ROTATION(i);
                rotation = packRotation(q);
            }
            movement.write(blocks, guid, cast(ubyte) values.type, rotation);
        }
        else
            movement.write(blocks, guid, cast(ubyte) values.type);
        writeValues(blocks, values, values.createMask(seen), adjust);
        ++count;
        static if (isWotlk)
            if (!values.shownAuras.empty)
                after ~= auraUpdate(guid, values, all: true);
        if (highGuidOf(guid) == HighGuid.moTransport)
            hasTransport = true;
    }

    /// A values block: the fields changed since the last `clearChanges`.
    void addValues(Values)(ulong guid, const ref Values values, Visibility seen, scope ValueAdjuster adjust = null)
    {
        blocks.put(cast(ubyte) UpdateType.values);
        blocks.putPackedGuid(guid);
        writeValues(blocks, values, values.changesSeen(seen), adjust);
        ++count;
        static if (isWotlk)
            if (values.shownAuras.hasChanges)
                after ~= auraUpdate(guid, values, all: false);
    }

    /// A values block with the slots `which`, whether they changed or not.
    void addSlots(Values)(ulong guid, const ref Values values, const(size_t)[] which, scope ValueAdjuster adjust = null)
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
        foreach (p; other.after)
            after ~= Packet(p.opcode, p.body_.dup);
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
     * 100 bytes are compressed, at zlib level `compression` (the world's `Compression` setting: 1, the fastest, by
     * default).
     */
    UpdatePacket build(int compression) const
    {
        ByteWriter body_;
        body_.put(blockCount);
        // Whether a block creates a transport: the 1.12 client sets a ship up from such a packet (as vmangos and
        // CMaNGOS send it); with 0, it crashed a few seconds after showing a zeppelin.
        // (3.3.5a's has no such byte: its count, then the blocks: the client's `Packet_SMSG_UPDATE_OBJECT`.)
        static if (!isWotlk)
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
            return UpdatePacket(false, body_.data.dup, after.dup);

        ByteWriter compressed;
        compressed.put(cast(uint) body_.length);
        compressed.putBytes(cast(const(ubyte)[]) compress(body_.data, compression));
        return UpdatePacket(true, compressed.data.dup, after.dup);
    }
}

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
    const(Packet)[] after; /// to be sent after it (3.3.5a's auras)

    /// As a `Packet`: the opcode by whether it is compressed.
    Packet packet() const
    {
        return Packet(compressed ? Opcode.SMSG_COMPRESSED_UPDATE_OBJECT : Opcode.SMSG_UPDATE_OBJECT, body_);
    }
}
