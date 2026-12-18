/**
 * The packets of a scripted session (`dmangos.loadgen.session`), read and written by this module's own small readers.
 *
 * The generator and the server share `dmangos.protocol`, so a layout wrong there agrees with itself and no bot
 * notices. These readers are written from independent sources instead, and share nothing with the server's structs:
 * - 3.3.5a: the client's decompilation (baaronz/decomp), and what a real client sent in recorded sessions.
 * - 2.4.3: the client's own handlers for what it reads (disassembled), CMaNGOS-tbc and OregonCore for the rest.
 *
 * Readers check the layouts the script uses and report missing or extra bytes. The layout is
 * an argument, not the build's, so every build tests both.
 */
module dmangos.loadgen.wire;

import std.exception : enforce;
import std.format : format;

import dmangos.clientversion : byVersion;

/// Which client's layouts.
enum Layout
{
    classic, /// 1.12.1: played by tools/testclient.py, not here
    tbc,     /// 2.4.3
    wotlk,   /// 3.3.5a
}

/// The build's client's.
enum Layout clientLayout = byVersion!(Layout.classic, Layout.tbc, Layout.wotlk);

/// The opcodes a session sends or reads: the same numbers in both versions (CMaNGOS-tbc, OregonCore; the 3.3.5a
/// client's `NETMESSAGE`).
enum Op : ushort
{
    charCreate = 0x036,
    charEnum = 0x037,
    charCreated = 0x03A,
    characters = 0x03B,
    playerLogin = 0x03D,
    loginFailed = 0x041,
    logoutRequest = 0x04B,
    logoutResponse = 0x04C,
    logoutComplete = 0x04D,
    updateObject = 0x0A9,
    moveStartForward = 0x0B5,
    moveStop = 0x0B7,
    teleportAck = 0x0C7,
    moveHeartbeat = 0x0EE,
    castSpell = 0x12E,
    castFailed = 0x130,
    spellStart = 0x131,
    spellGo = 0x132,
    setSelection = 0x13D,
    attackSwing = 0x141,
    attackerState = 0x14A,
    loot = 0x15D,
    lootMoney = 0x15E,
    lootRelease = 0x15F,
    lootResponse = 0x160,
    lootReleased = 0x161,
    lootMoneyNotify = 0x163,
    lootClearMoney = 0x165,
    queryTime = 0x1CE,
    timeAnswer = 0x1CF,
    xpGain = 0x1D0,
    authChallenge = 0x1EC,
    authSession = 0x1ED,
    authResponse = 0x1EE,
    compressedUpdate = 0x1F6,
    verifyWorld = 0x236,
    setActiveMover = 0x26A,
    realmSplit = 0x38C,
    timeSync = 0x390,
    timeSyncAnswer = 0x391,
}

/// The answers to the character screen's requests.
enum ubyte authOk = 0x0C, createOk = 0x2F;

/// A packet the client would misread.
class WireException : Exception
{
    ///
    this(string message, string file = __FILE__, size_t line = __LINE__) pure nothrow @safe
    {
        super(message, file, line);
    }
}

/// Reads a packet from its front.
private struct Cursor
{
    string name;          /// the packet's, for errors
    const(ubyte)[] data;  /// what is left

pure @safe:
    private const(ubyte)[] take(size_t count)
    {
        if (data.length < count)
            throw new WireException(format!"%s ends %s bytes early"(name, count - data.length));
        const taken = data[0 .. count];
        data = data[count .. $];
        return taken;
    }

    ///
    ubyte u8()
    {
        return take(1)[0];
    }

    ///
    ushort u16()
    {
        const b = take(2);
        return cast(ushort)(b[0] | b[1] << 8);
    }

    ///
    uint u32()
    {
        const b = take(4);
        return b[0] | b[1] << 8 | b[2] << 16 | uint(b[3]) << 24;
    }

    ///
    ulong u64()
    {
        const low = u32();
        return low | ulong(u32()) << 32;
    }

    ///
    float f32() @trusted
    {
        const bits = u32();
        return *cast(const(float)*)&bits;
    }

    /// Three coordinates.
    float[3] point()
    {
        float[3] p;
        foreach (ref c; p)
            c = f32();
        return p;
    }

    /// A guid with its zero bytes left out, a mask of the rest before it.
    ulong packedGuid()
    {
        const mask = u8();
        ulong guid;
        foreach (i; 0 .. 8)
            if (mask & 1 << i)
                guid |= ulong(u8()) << 8 * i;
        return guid;
    }

    /// Text up to a zero byte.
    string text()
    {
        foreach (i, b; data)
            if (b == 0)
            {
                const bytes = take(i + 1);
                return () @trusted { return (cast(const(char)[]) bytes[0 .. i]).idup; }();
            }
        throw new WireException(name ~ " has an endless string");
    }

    ///
    void skip(size_t count)
    {
        take(count);
    }

    /// The packet is read: nothing may be left of it.
    void done()
    {
        if (data.length)
            throw new WireException(format!"%s has %s bytes more than the client reads"(name, data.length));
    }
}

// ---------------------------------------------------------------------------
// The update fields a session looks at.

/// The kinds of objects, as their create blocks number them.
enum Kind : ubyte
{
    object,
    item,
    container,
    unit,
    player,
    gameObject,
    dynamicObject,
    corpse,
}

/// Where the fields a session reads are (2.4.3: both cores' `UpdateFields.h`; 3.3.5a: the client's descriptors).
struct Fields
{
    ushort entry, health, xp, money;
    ushort[Kind.max + 1] counts; /// the fields of each kind of object
}

///
immutable(Fields) fieldsOf(Layout layout) pure nothrow @nogc @safe
{
    static immutable Fields tbc = {
        entry: 3, health: 0x16, xp: 0x39E, money: 0x5B5,
        counts: [6, 0x3C, 0x86, 0xEA, 0x638, 0x1A, 0x10, 0x28],
    };
    static immutable Fields wotlk = {
        entry: 3, health: 0x18, xp: 0x27A, money: 0x492,
        counts: [6, 0x40, 0x8A, 0x94, 0x52E, 0x12, 0x0C, 0x24],
    };
    return layout == Layout.wotlk ? wotlk : tbc;
}

// ---------------------------------------------------------------------------
// Movement.

/// Movement flags.
enum Moving : uint
{
    forward = 0x1,
    onTransport = 0x200,
    jumping = 0x1000,
    swimming = 0x20_0000,
    flying = 0x200_0000,
    splineElevation = 0x400_0000,
    spline = 0x800_0000,
}

/// Where something is and which way it looks.
struct Place
{
    float x = 0, y = 0, z = 0, facing = 0;
}

/// A movement block's status (`MovementInfo::Read`; 3.3.5a: `CMovementStatus`), and its flags.
private Place movementStatus(ref Cursor c, Layout layout, out uint flags) pure @safe
{
    const wide = layout == Layout.wotlk;
    flags = c.u32();
    const more = wide ? c.u16() : c.u8();
    c.skip(4); // time
    const p = c.point();
    const place = Place(p[0], p[1], p[2], c.f32());
    if (flags & Moving.onTransport)
    {
        if (wide)
            c.packedGuid();
        else
            c.skip(8);
        c.skip(16 + 4);
        if (wide)
            c.skip(more & 0x400 ? 1 + 4 : 1);
    }
    if (flags & (Moving.swimming | Moving.flying) || (wide && more & 0x20))
        c.skip(4); // pitch
    c.skip(4); // time falling
    if (flags & Moving.jumping)
        c.skip(16);
    if (flags & Moving.splineElevation)
        c.skip(4);
    return place;
}

/// The spline appended to a living object on a path.
private void skipSpline(ref Cursor c, Layout layout) pure @safe
{
    const flags = c.u32();
    const wide = layout == Layout.wotlk;
    const uint toAngle = wide ? 0x2_0000 : 0x4_0000, toTarget = wide ? 0x1_0000 : 0x2_0000,
        toPoint = wide ? 0x8000 : 0x1_0000;
    if (flags & toAngle)
        c.skip(4);
    else if (flags & toTarget)
        c.skip(8);
    else if (flags & toPoint)
        c.skip(12);
    c.skip(12); // elapsed time, duration and id
    if (wide)
        c.skip(4 * 4); // two duration factors, the vertical acceleration, when it starts
    c.skip(size_t(c.u32()) * 12);
    if (wide)
        c.skip(1); // how it is evaluated
    c.skip(12); // destination
}

// ---------------------------------------------------------------------------
// Update packets.

/// One changed update field.
struct FieldValue
{
    ushort index;
    uint value;
}

/// One block of an update packet.
struct Block
{
    ///
    enum Type
    {
        values,
        move,
        create,
    }

    Type type;
    ulong guid;
    Kind kind;           /// `create`: what it is
    bool self;           /// `create`: the player's own character
    bool placed;         /// `create`: `place` is known
    Place place;
    FieldValue[] fields;
}

private FieldValue[] fieldValues(ref Cursor c) pure @safe
{
    const words = c.u8();
    uint[] mask;
    foreach (_; 0 .. words)
        mask ~= c.u32();
    FieldValue[] values;
    foreach (i; 0 .. words * 32)
        if (mask[i / 32] & 1u << i % 32)
            values ~= FieldValue(cast(ushort) i, c.u32());
    return values;
}

/// A create block's movement part.
private void createdWhere(ref Cursor c, Layout layout, ref Block block) pure @safe
{
    const wide = layout == Layout.wotlk;
    const flags = wide ? c.u16() : c.u8();
    block.self = (flags & 0x1) != 0;
    if (flags & 0x20) // living
    {
        uint moving;
        block.place = movementStatus(c, layout, moving);
        block.placed = true;
        c.skip(4 * (wide ? 9 : 8)); // speeds
        if (moving & Moving.spline)
            skipSpline(c, layout);
    }
    else if (wide && flags & 0x100) // on something: its guid, where it is, where on it, and its facing there
    {
        c.packedGuid();
        const p = c.point();
        c.skip(12);
        block.place = Place(p[0], p[1], p[2], c.f32());
        block.placed = true;
        c.skip(4);
    }
    else if (flags & 0x40)
    {
        const p = c.point();
        block.place = Place(p[0], p[1], p[2], c.f32());
        block.placed = true;
    }
    if (flags & 0x8)
        c.skip(4);
    if (flags & 0x10)
        c.skip(4);
    if (flags & 0x4)
        c.packedGuid(); // whom it fights
    if (flags & 0x2)
        c.skip(4); // a transport's time
    if (wide && flags & 0x80)
        c.skip(8); // a vehicle
    if (wide && flags & 0x200)
        c.skip(8); // a game object's rotation
}

// zlib writes into the supplied slice and reports how many bytes it used.
private const(ubyte)[] inflateUpdate(const(ubyte)[] compressed, uint size) @trusted
{
    import etc.c.zlib : uncompress2, Z_OK;

    enum limit = 8 * 1024 * 1024;
    if (!size || size > limit)
        throw new WireException(format!"SMSG_COMPRESSED_UPDATE_OBJECT declares %s uncompressed bytes"(size));
    auto plain = new ubyte[size];
    size_t written = plain.length, consumed = compressed.length;
    if (uncompress2(plain.ptr, &written, compressed.ptr, &consumed) != Z_OK
            || written != plain.length || consumed != compressed.length)
        throw new WireException("SMSG_COMPRESSED_UPDATE_OBJECT length does not match the compressed stream");
    return plain;
}

/// The blocks of `SMSG_UPDATE_OBJECT`, or of `SMSG_COMPRESSED_UPDATE_OBJECT` (its size, then the packet deflated).
Block[] updateBlocks(Op op, const(ubyte)[] body_, Layout layout) @safe
{
    auto c = Cursor("SMSG_UPDATE_OBJECT", body_);
    if (op == Op.compressedUpdate)
    {
        c.name = "SMSG_COMPRESSED_UPDATE_OBJECT";
        const size = c.u32();
        c.data = inflateUpdate(c.data, size);
    }
    const count = c.u32();
    if (layout != Layout.wotlk)
        c.skip(1); // whether a transport is in it
    Block[] blocks;
    foreach (i; 0 .. count)
    {
        Block block;
        const type = c.u8();
        switch (type)
        {
        case 0:
            block.guid = c.packedGuid();
            block.fields = fieldValues(c);
            break;
        case 1:
            block.type = Block.Type.move;
            block.guid = c.packedGuid();
            createdWhere(c, layout, block);
            break;
        case 2, 3:
            block.type = Block.Type.create;
            block.guid = c.packedGuid();
            const kind = c.u8();
            if (kind > Kind.max)
                throw new WireException(format!"%s creates an object of type %s"(c.name, kind));
            block.kind = cast(Kind) kind;
            createdWhere(c, layout, block);
            block.fields = fieldValues(c);
            const known = fieldsOf(layout).counts[kind];
            if (block.fields.length && block.fields[$ - 1].index >= known)
                throw new WireException(format!"%s: field 0x%X of a %s, which has 0x%X"(c.name,
                    block.fields[$ - 1].index, block.kind, known));
            break;
        case 4, 5:
            foreach (_; 0 .. c.u32())
                c.packedGuid();
            continue;
        default:
            throw new WireException(format!"%s: block %s of %s is of type %s"(c.name, i + 1, count, type));
        }
        blocks ~= block;
    }
    c.done();
    return blocks;
}

// ---------------------------------------------------------------------------
// The character screen.

/// `SMSG_AUTH_CHALLENGE`: the server's seed.
uint authChallenge(const(ubyte)[] body_, Layout layout) pure @safe
{
    auto c = Cursor("SMSG_AUTH_CHALLENGE", body_);
    if (layout == Layout.wotlk)
        c.skip(4);
    const seed = c.u32();
    if (layout == Layout.wotlk)
        c.skip(32); // both header keys' seeds
    c.done();
    return seed;
}

/// `SMSG_AUTH_RESPONSE`'s result; the billing and the expansion follow a success.
ubyte authResponse(const(ubyte)[] body_) pure @safe
{
    auto c = Cursor("SMSG_AUTH_RESPONSE", body_);
    const result = c.u8();
    if (result == authOk)
    {
        c.skip(4 + 1 + 4 + 1);
        c.done();
    }
    return result;
}

/// A character of the character screen.
struct Listed
{
    ulong guid;
    string name;
    ubyte race, class_, level;
    uint map;
    float[3] at;
}

/// `SMSG_CHAR_ENUM`
Listed[] characterList(const(ubyte)[] body_, Layout layout) pure @safe
{
    auto c = Cursor("SMSG_CHAR_ENUM", body_);
    Listed[] list;
    foreach (_; 0 .. c.u8())
    {
        Listed one;
        one.guid = c.u64();
        one.name = c.text();
        one.race = c.u8();
        one.class_ = c.u8();
        c.skip(6); // gender and looks
        one.level = c.u8();
        c.skip(4); // zone
        one.map = c.u32();
        one.at = c.point();
        c.skip(4 + 4); // guild, flags
        if (layout == Layout.wotlk)
            c.skip(4); // what may be customized
        c.skip(1 + 3 * 4); // the first login, the pet
        c.skip((layout == Layout.wotlk ? 23 : 20) * (4 + 1 + 4)); // what it wears
        list ~= one;
    }
    c.done();
    return list;
}

/// A one-byte result from the character screen.
ubyte onlyByte(string name, const(ubyte)[] body_) pure @safe
{
    auto c = Cursor(name, body_);
    const value = c.u8();
    c.done();
    return value;
}

/// Where `SMSG_LOGIN_VERIFY_WORLD` puts the player.
struct Entered
{
    uint map;
    Place at;
}

/// ditto
Entered verifyWorld(const(ubyte)[] body_) pure @safe
{
    auto c = Cursor("SMSG_LOGIN_VERIFY_WORLD", body_);
    Entered e;
    e.map = c.u32();
    const p = c.point();
    e.at = Place(p[0], p[1], p[2], c.f32());
    c.done();
    return e;
}

/// `SMSG_LOGOUT_RESPONSE`: 0, or why not.
uint logoutRefusal(const(ubyte)[] body_) pure @safe
{
    auto c = Cursor("SMSG_LOGOUT_RESPONSE", body_);
    const reason = c.u32();
    c.skip(1); // at once
    c.done();
    return reason;
}

// ---------------------------------------------------------------------------
// In the world.

/// `SMSG_TIME_SYNC_REQ`'s counter.
uint onlyUint(string name, const(ubyte)[] body_) pure @safe
{
    auto c = Cursor(name, body_);
    const value = c.u32();
    c.done();
    return value;
}

/// `SMSG_QUERY_TIME_RESPONSE`: the time and the daily reset countdown. Build 8606 reads both at 0x51DE90,
/// and build 12340 in `Packet_SMSG_QUERY_TIME_RESPONSE` (QuestLog.cpp).
uint serverTime(const(ubyte)[] body_) pure @safe
{
    auto c = Cursor("SMSG_QUERY_TIME_RESPONSE", body_);
    const time = c.u32();
    c.skip(4);
    c.done();
    return time;
}

/// The refusal of a cast (0x130).
struct CastRefusal
{
    uint spell;
    ubyte reason;
}

/// Reads one: the reason's details may follow.
CastRefusal castRefusal(const(ubyte)[] body_, Layout layout) pure @safe
{
    auto c = Cursor("SMSG_CAST_FAILED", body_);
    if (layout == Layout.wotlk)
        c.skip(1); // the cast's count
    CastRefusal refusal;
    refusal.spell = c.u32();
    refusal.reason = c.u8();
    if (layout != Layout.wotlk)
        c.skip(1);
    return refusal;
}

/// `SMSG_SPELL_START` and `SMSG_SPELL_GO`
struct Casting
{
    ulong caster;
    uint spell;
    ubyte count;
    ulong[] hits, misses; /// `SMSG_SPELL_GO`: whom it hit and missed
}

/// Reads either. Only `reader`'s own casts are read to the end (of others', the caster alone is returned).
Casting casting(Op op, const(ubyte)[] body_, Layout layout, ulong reader) pure @safe
{
    auto c = Cursor(op == Op.spellGo ? "SMSG_SPELL_GO" : "SMSG_SPELL_START", body_);
    const wide = layout == Layout.wotlk;
    Casting cast_;
    c.packedGuid(); // the item cast, or the caster
    cast_.caster = c.packedGuid();
    if (cast_.caster != reader)
        return cast_;
    if (wide)
        cast_.count = c.u8();
    cast_.spell = c.u32();
    if (!wide && op == Op.spellStart)
        cast_.count = c.u8();
    const flags = wide ? c.u32() : c.u16();
    c.skip(4); // the cast time, or the time now
    if (op == Op.spellGo)
    {
        foreach (_; 0 .. c.u8())
            cast_.hits ~= c.u64();
        foreach (_; 0 .. c.u8())
        {
            cast_.misses ~= c.u64();
            if (c.u8() == 11) // reflected
                c.skip(1);
        }
    }
    const targets = c.u32();
    if (targets & ~0x1A_02u)
        throw new WireException(format!"%s of spell %s has targets 0x%X, which a session does not read"(c.name,
            cast_.spell, targets));
    if (targets)
        c.packedGuid();
    if (wide)
    {
        // A death knight's runes; and what a start has for a channelled heal or an immunity.
        if (flags & 0x20_0000 || (op == Op.spellStart && flags & 0xC0A_0000))
            throw new WireException(format!"%s of spell %s has flags 0x%X, which a session does not read"(c.name,
                cast_.spell, flags));
        if (flags & 0x800)
            c.skip(4); // the power left
        if (flags & 0x2_0000)
            c.skip(8); // a missile's elevation and delay
    }
    if (flags & 0x20)
        c.skip(8); // the ammunition
    if (wide && flags & 0x8_0000)
        c.skip(8);
    c.done();
    return cast_;
}

/// `SMSG_ATTACKERSTATEUPDATE`: a melee swing.
struct Swing
{
    ulong attacker, victim;
    uint damage;
}

/// ditto
Swing swing(const(ubyte)[] body_, Layout layout) pure @safe
{
    auto c = Cursor("SMSG_ATTACKERSTATEUPDATE", body_);
    Swing s;
    const flags = c.u32();
    s.attacker = c.packedGuid();
    s.victim = c.packedGuid();
    s.damage = c.u32();
    if (layout == Layout.wotlk)
    {
        c.skip(4); // more than it had
        const lines = c.u8();
        c.skip(lines * 12); // school, damage, damage
        if (flags & 0x60)
            c.skip(lines * 4); // absorbed
        if (flags & 0x180)
            c.skip(lines * 4); // resisted
        c.skip(1 + 4 + 4); // the victim's state, two unused
        if (flags & 0x2000)
            c.skip(4); // blocked
        if (flags & 0x80_0000)
            c.skip(4); // rage
    }
    else
    {
        c.skip(c.u8() * 20); // school, damage, damage, absorbed, resisted
        c.skip(4 + 4 + 4 + 4); // the victim's state, two unused, blocked
    }
    if (flags & 1)
        throw new WireException("SMSG_ATTACKERSTATEUPDATE with the debugging values");
    c.done();
    return s;
}

/// `SMSG_LOG_XPGAIN`
struct XpGain
{
    ulong victim; /// 0: not for a kill
    uint amount;
}

/// ditto
XpGain xpGain(const(ubyte)[] body_) pure @safe
{
    auto c = Cursor("SMSG_LOG_XPGAIN", body_);
    XpGain gain;
    gain.victim = c.u64();
    gain.amount = c.u32();
    if (c.u8() == 0)
        c.skip(4 + 4); // without the rested bonus, the group's factor
    c.skip(1); // a recruited friend's bonus
    c.done();
    return gain;
}

/// One item of a loot window.
struct LootItem
{
    ubyte slot;
    uint item, count;
    ubyte slotType; /// 0: may be taken
}

/// `SMSG_LOOT_RESPONSE`
struct LootWindow
{
    ulong guid;
    ubyte type;  /// 0: refused
    ubyte error; /// why
    uint money;
    LootItem[] items;
}

/// ditto
LootWindow lootWindow(const(ubyte)[] body_) pure @safe
{
    auto c = Cursor("SMSG_LOOT_RESPONSE", body_);
    LootWindow w;
    w.guid = c.u64();
    w.type = c.u8();
    if (w.type == 0)
        w.error = c.u8();
    else
    {
        w.money = c.u32();
        foreach (_; 0 .. c.u8())
        {
            LootItem item;
            item.slot = c.u8();
            item.item = c.u32();
            item.count = c.u32();
            c.skip(4 + 4 + 4); // the model, the random suffix and property
            item.slotType = c.u8();
            w.items ~= item;
        }
    }
    c.done();
    return w;
}

/// `SMSG_LOOT_MONEY_NOTIFY`
uint moneyLooted(const(ubyte)[] body_, Layout layout) pure @safe
{
    auto c = Cursor("SMSG_LOOT_MONEY_NOTIFY", body_);
    const money = c.u32();
    if (layout == Layout.wotlk)
        c.skip(1); // whether it is all the player's
    c.done();
    return money;
}

/// `SMSG_LOOT_RELEASE_RESPONSE`: whose window closes.
ulong lootReleased(const(ubyte)[] body_) pure @safe
{
    auto c = Cursor("SMSG_LOOT_RELEASE_RESPONSE", body_);
    const guid = c.u64();
    const released = c.u8();
    c.done();
    if (released != 1)
        throw new WireException("SMSG_LOOT_RELEASE_RESPONSE refused the release");
    return guid;
}

// ---------------------------------------------------------------------------
// What the client sends.

/// Builds a packet's body.
struct Body
{
    const(ubyte)[] data; ///

pure nothrow @safe:
    ///
    ref Body u8(ubyte value) return
    {
        data ~= value;
        return this;
    }

    ///
    ref Body u16(ushort value) return
    {
        return u8(cast(ubyte) value).u8(value >> 8);
    }

    ///
    ref Body u32(uint value) return
    {
        return u16(cast(ushort) value).u16(value >> 16);
    }

    ///
    ref Body u64(ulong value) return
    {
        return u32(cast(uint) value).u32(value >> 32);
    }

    ///
    ref Body f32(float value) return @trusted
    {
        return u32(*cast(uint*)&value);
    }

    ///
    ref Body bytes(scope const(ubyte)[] value) return
    {
        data ~= value;
        return this;
    }

    ///
    ref Body text(string value) return @trusted
    {
        return bytes(cast(const(ubyte)[]) value).u8(0);
    }

    ///
    ref Body packedGuid(ulong guid) return
    {
        ubyte mask;
        const(ubyte)[] parts;
        foreach (i; 0 .. 8)
            if (const part = cast(ubyte)(guid >> 8 * i))
            {
                mask |= 1 << i;
                parts ~= part;
            }
        return u8(mask).bytes(parts);
    }
}

/// `CMSG_AUTH_SESSION`
const(ubyte)[] authSession(Layout layout, uint build, string account, uint seed, const ubyte[20] digest,
    const(ubyte)[] addons) pure nothrow @safe
{
    Body b;
    b.u32(build).u32(0).text(account); // (the login server's id)
    if (layout == Layout.wotlk)
        b.u32(0); // the login server's kind
    b.u32(seed);
    if (layout == Layout.wotlk)
        b.u32(0).u32(0).u32(1).u64(3); // region, battlegroup, realm, the proof of work
    return b.bytes(digest[]).bytes(addons).data;
}

/// `CMSG_CHAR_CREATE`: the first of every look.
const(ubyte)[] createCharacter(string name, ubyte race, ubyte class_) pure nothrow @safe
{
    return Body().text(name).u8(race).u8(class_).bytes(new ubyte[7]).data;
}

/// Every movement packet of the player's.
const(ubyte)[] movement(Layout layout, ulong mover, uint flags, uint time, const Place at) pure nothrow @safe
{
    Body b;
    if (layout == Layout.wotlk)
        b.packedGuid(mover).u32(flags).u16(0);
    else
        b.u32(flags).u8(0);
    return b.u32(time).f32(at.x).f32(at.y).f32(at.z).f32(at.facing).u32(0).data; // (no time falling)
}

/// `CMSG_CAST_SPELL` at a unit.
const(ubyte)[] castSpell(Layout layout, ubyte count, uint spell, ulong target) pure nothrow @safe
{
    Body b;
    if (layout == Layout.wotlk)
        b.u8(count).u32(spell).u8(0);
    else
        b.u32(spell).u8(count);
    return target ? b.u32(0x2).packedGuid(target).data : b.u32(0).data;
}

version (unittest) private const(ubyte)[] hex(string text) pure @safe
{
    import std.conv : parse;
    import std.string : split;

    const(ubyte)[] bytes;
    foreach (word; text.split)
    {
        auto digits = word;
        bytes ~= parse!ubyte(digits, 16);
    }
    return bytes;
}

// What is sent, against the bytes of a real 3.3.5a client's packets (the recorded sessions; synthetic identifiers and
// coordinates) and of CMaNGOS-tbc's readers.
unittest
{
    const at = Place(1, -2, 0.5, 0);
    assert(movement(Layout.wotlk, 5, Moving.forward, 0x01020304, at) == hex("01 05 01 00 00 00 00 00 04 03 02 01
        00 00 80 3F 00 00 00 C0 00 00 00 3F 00 00 00 00 00 00 00 00"));
    assert(movement(Layout.tbc, 5, Moving.forward, 0x01020304, at) == hex("01 00 00 00 00 04 03 02 01
        00 00 80 3F 00 00 00 C0 00 00 00 3F 00 00 00 00 00 00 00 00"));
    const ulong wolf = 0xF130_0001_2B01_3855;
    assert(castSpell(Layout.wotlk, 2, 585, wolf)
        == hex("02 49 02 00 00 00 02 00 00 00 DF 55 38 01 2B 01 30 F1"));
    assert(castSpell(Layout.tbc, 2, 585, wolf) == hex("49 02 00 00 02 02 00 00 00 DF 55 38 01 2B 01 30 F1"));
    assert(createCharacter("Abc", 1, 5) == hex("41 62 63 00 01 05 00 00 00 00 00 00 00"));
    const ubyte[20] digest = 7;
    assert(authSession(Layout.tbc, 8606, "A", 9, digest, [1]).length == 4 + 4 + 2 + 4 + 20 + 1);
    assert(authSession(Layout.wotlk, 12_340, "A", 9, digest, [1]).length == 4 + 4 + 2 + 4 + 4 + 12 + 8 + 20 + 1);
}

// A reader takes its packet to the last byte: one short and one over are told.
unittest
{
    import std.exception : collectExceptionMsg;

    const answer = hex("01 02 03 04 00 00 01 00");
    assert(serverTime(answer) == 0x0403_0201);
    assert(collectExceptionMsg(serverTime(answer[0 .. 4])) == "SMSG_QUERY_TIME_RESPONSE ends 4 bytes early");
    assert(collectExceptionMsg(serverTime(answer ~ ubyte(0)))
        == "SMSG_QUERY_TIME_RESPONSE has 1 bytes more than the client reads");
}

// Create blocks of a creature under way and of an item; a field the kind of object does not have is told.
unittest
{
    import std.exception : collectExceptionMsg;

    static const(ubyte)[] creature(Layout layout, ubyte index)
    {
        const wide = layout == Layout.wotlk;
        Body b;
        b.u32(1);
        if (!wide)
            b.u8(0);
        b.u8(3).packedGuid(0xF130_0000_0000_0007).u8(3);
        if (wide)
            b.u16(0x20).u32(Moving.spline).u16(0);
        else
            b.u8(0x20).u32(Moving.spline).u8(0);
        b.u32(99).f32(1).f32(2).f32(3).f32(4).u32(0);
        b.f32(2.5).f32(7);
        foreach (_; 0 .. wide ? 7 : 6)
            b.f32(1);
        b.u32(0).u32(400).u32(1000).u32(5);
        if (wide)
            b.f32(1).f32(1).f32(0).u32(0);
        b.u32(1).bytes(new ubyte[12]);
        if (wide)
            b.u8(0);
        b.f32(9).f32(8).f32(7);
        b.u8(1).u32(1 << 3); // the entry
        b.u32(299);
        return index ? b.data[0 .. $ - 9] ~ Body().u8(cast(ubyte)(index + 1)).bytes(new ubyte[index * 4]).u32(1u << 31).u32(1).data
            : b.data;
    }

    static foreach (layout; [Layout.tbc, Layout.wotlk])
    {{
        const blocks = updateBlocks(Op.updateObject, creature(layout, 0), layout);
        assert(blocks.length == 1 && blocks[0].type == Block.Type.create && blocks[0].kind == Kind.unit);
        assert(blocks[0].place == Place(1, 2, 3, 4) && !blocks[0].self);
        assert(blocks[0].fields == [FieldValue(3, 299)]);
        assert(collectExceptionMsg(updateBlocks(Op.updateObject, creature(layout, 9), layout)).length);
    }}
    // The same packet read as the other version's is not taken for a good one.
    assert(collectExceptionMsg(updateBlocks(Op.updateObject, creature(Layout.tbc, 0), Layout.wotlk)).length);
}

// A compressed update must match both its declared size and the end of its zlib stream.
unittest
{
    import std.exception : assertThrown;
    import std.zlib : compress;

    const plain = Body().u32(0).u8(0).data;
    const compressed = cast(const(ubyte)[]) compress(plain);
    assert(updateBlocks(Op.compressedUpdate, Body().u32(5).bytes(compressed).data, Layout.tbc).length == 0);
    assertThrown!WireException(updateBlocks(Op.compressedUpdate, Body().u32(4).bytes(compressed).data, Layout.tbc));
    assertThrown!WireException(updateBlocks(Op.compressedUpdate, Body().u32(5).bytes(compressed).u8(0).data, Layout.tbc));
}

// The reader's own cast, hitting one and missing another.
unittest
{
    static const(ubyte)[] go(Layout layout)
    {
        Body b;
        b.packedGuid(5).packedGuid(5);
        if (layout == Layout.wotlk)
            b.u8(3).u32(133).u32(0x100);
        else
            b.u32(133).u16(0x100);
        return b.u32(0).u8(1).u64(7).u8(1).u64(8).u8(1).u32(2).packedGuid(7).data;
    }

    static foreach (layout; [Layout.tbc, Layout.wotlk])
    {{
        const c = casting(Op.spellGo, go(layout), layout, 5);
        assert(c.caster == 5 && c.spell == 133 && c.hits == [7] && c.misses == [8]);
        assert(casting(Op.spellGo, go(layout), layout, 6).spell == 0); // another's
    }}
}

unittest
{
    const window = lootWindow(Body().u64(9).u8(1).u32(3).u8(1).u8(2).u32(7073).u32(1).u32(0).u32(0).u32(0).u8(0).data);
    assert(window.money == 3 && window.items == [LootItem(2, 7073, 1, 0)]);
    assert(lootWindow(Body().u64(9).u8(0).u8(4).data).error == 4);
    assert(xpGain(Body().u64(9).u32(50).u8(0).u32(50).f32(1).u8(0).data) == XpGain(9, 50));
    assert(xpGain(Body().u64(0).u32(45).u8(1).u8(0).data) == XpGain(0, 45)); // a quest's or exploring's
}
