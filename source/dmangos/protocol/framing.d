/**
 * The world packets of the 1.12 client for the framing of world packets: sizes, opcodes, the encrypted headers (docs/PROTOCOL.md). Moved as they were from
 * `dmangos.world.session.packets`, which imports them publicly while the game modules still name them there.
 */
module dmangos.protocol.framing;

import std.bitmanip : nativeToBigEndian, nativeToLittleEndian;
import std.exception : enforce;

import dmangos.bytes;
import dmangos.protocol.packet : ServerPacket;
import dmangos.serialization;
import dmangos.world.session.crypt : HeaderCrypt, maxServerHeaderLength, serverHeaderLength;
import dmangos.world.session.opcodes;
import dmangos.clientversion : isWotlk;
import dmangos.world.session.packets; // the other groups' types, while they move

// ---------------------------------------------------------------------------
// Framing
// ---------------------------------------------------------------------------

/**
 * A server packet's header in `buffer`: its size (the body's and the opcode's two bytes, big-endian) and its opcode.
 * 3.3.5a's packet over 0x7FFF bytes has a three-byte size, its first byte's high bit set (the 3.3.5a
 * client's `WowConnection`, baaronz/decomp); 1.12's and 2.4.3's are two bytes, at most `ushort.max`.
 */
ubyte[] frameHeader(return ref ubyte[maxServerHeaderLength] buffer, Opcode opcode, size_t bodyLength)
{
    const size = bodyLength + 2;
    static if (isWotlk)
        if (size > 0x7FFF)
        {
            enforce!PacketException(size <= 0x7FFFFF, "packet too large");
            buffer[0] = cast(ubyte)(0x80 | (size >> 16));
            buffer[1 .. 3] = nativeToBigEndian(cast(ushort) size);
            buffer[3 .. 5] = nativeToLittleEndian(cast(ushort) opcode);
            return buffer[0 .. 5];
        }
    enforce!PacketException(size <= ushort.max, "packet too large");
    buffer[0 .. 2] = nativeToBigEndian(cast(ushort) size);
    buffer[2 .. 4] = nativeToLittleEndian(cast(ushort) opcode);
    return buffer[0 .. 4];
}

/// Frames a server packet: the header (encrypted by `crypt` once active), then the body.
ubyte[] encodePacket(T)(auto ref const T packet, ref HeaderCrypt crypt) if (is(typeof(T.opcode) == Opcode))
out (bytes; bytes.length >= serverHeaderLength)
{
    ByteWriter payload;
    serialize(payload, packet);
    return encodePacket(T.opcode, payload.data, crypt);
}

/// Frames a body that is already serialized, e.g. one body sent to many players.
ubyte[] encodePacket(Opcode opcode, const(ubyte)[] body_, ref HeaderCrypt crypt)
out (bytes; bytes.length >= serverHeaderLength + body_.length)
{
    ubyte[maxServerHeaderLength] buffer;
    auto header = frameHeader(buffer, opcode, body_.length);
    crypt.encryptHeader(header);
    return header.dup ~ body_;
}

/**
 * Frames a body straight onto the end of `output`, as `encodePacket` does but without a temporary
 * array: the hot path of every packet relayed to many players.
 */
/**
 * Output that grows by doubling and keeps its own length (docs/DESIGN.md, step 5): appending a packet
 * is a bounds check and a copy, where `~=` on an array asks the collector for its capacity every time.
 */
struct OutputBuffer
{
    private ubyte[] store;
    private size_t used;

    /// Appends `bytes`.
    void put(scope const(ubyte)[] bytes) pure nothrow @safe
    {
        if (used + bytes.length > store.length)
        {
            size_t size = store.length ? store.length : 4096;
            while (size < used + bytes.length)
                size *= 2;
            auto grown = new ubyte[size];
            grown[0 .. used] = store[0 .. used];
            store = grown;
        }
        store[used .. used + bytes.length] = bytes[];
        used += bytes.length;
    }

    /// What has been written.
    @property size_t length() const pure nothrow @nogc @safe
    {
        return used;
    }

    /// Hands over what was written; writing goes on into `next` (the memory of an array handed over
    /// before, given back), or into new memory.
    ubyte[] take(ubyte[] next = null) pure nothrow @nogc @safe
    {
        auto written = store[0 .. used];
        store = next;
        used = 0;
        return written;
    }

    /// The memory written into, how much of it there is (to keep the larger of two).
    @property size_t capacity() const pure nothrow @nogc @safe
    {
        return store.length;
    }

    /// The whole memory written into (what `take` hands over is the written part of it).
    @property ubyte[] memory() pure nothrow @nogc @safe
    {
        return store;
    }
}

/// `appendPacket` into an `OutputBuffer`.
void appendPacket(ref OutputBuffer output, Opcode opcode, scope const(ubyte)[] body_, ref HeaderCrypt crypt)
{
    ubyte[maxServerHeaderLength] buffer;
    auto header = frameHeader(buffer, opcode, body_.length);
    crypt.encryptHeader(header);
    output.put(header[]);
    output.put(body_);
}

void appendPacket(ref ubyte[] output, Opcode opcode, scope const(ubyte)[] body_, ref HeaderCrypt crypt)
{
    ubyte[maxServerHeaderLength] buffer;
    auto header = frameHeader(buffer, opcode, body_.length);
    crypt.encryptHeader(header);
    output ~= header[];
    output ~= body_;
}

unittest
{
    HeaderCrypt plain;
    ubyte[] appended;
    appendPacket(appended, Opcode.SMSG_AUTH_CHALLENGE, [0x44, 0x33, 0x22, 0x11], plain);
    assert(appended == encodePacket(ServerAuthChallenge(0x11223344), plain));
}

unittest
{
    HeaderCrypt plain;
    const bytes = encodePacket(ServerAuthChallenge(0x11223344), plain);
    const ubyte[8] expected = [0x00, 0x06, 0xEC, 0x01, 0x44, 0x33, 0x22, 0x11];
    assert(bytes == expected[]);

    // One character with a 4-letter name: 158 fixed bytes + name + terminator, plus the count.
    ServerCharEnum list;
    list.characters = [CharacterEntry(1, "Test")];
    assert(encodePacket(list, plain).length == 4 + 1 + 158 + 5);
}
