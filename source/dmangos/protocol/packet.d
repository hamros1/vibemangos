/**
 * A server packet as game code hands it to a sink: its opcode and its body, built by a function of
 * `dmangos.protocol` (docs/PROTOCOL.md). Game code names neither the opcode nor the bytes.
 */
module dmangos.protocol.packet;

import dmangos.world.session.opcodes : Opcode;

/// One server packet: what a sink (`deliver`, `sendToObservers`, ...) sends.
struct Packet
{
    Opcode opcode;
    const(ubyte)[] body_;
}

/// Declares the opcode of a server packet: a struct of the protocol package that `packet` turns into a `Packet`.
mixin template ServerPacket(Opcode code)
{
    enum Opcode opcode = code;
}

/// A typed server packet (a struct of the protocol package with its `ServerPacket` opcode) as a `Packet`.
Packet packet(T)(auto ref const T message) if (is(typeof(T.opcode) == Opcode))
{
    import dmangos.bytes : ByteWriter;
    import dmangos.serialization : serialize;

    ByteWriter w;
    serialize(w, message);
    return Packet(T.opcode, w.data);
}

/// A packet that only carries a guid: `CMSG_GROUP_UNINVITE_GUID`, `CMSG_GROUP_SET_LEADER`,
/// `CMSG_REQUEST_PARTY_MEMBER_STATS`.
struct ClientGuid
{
    ulong guid;
}

/// A client packet of one byte (`CMSG_TOTEM_DESTROYED`'s slot).
struct ClientByte
{
    ubyte value;
}

/// A client packet of one word (`CMSG_CANCEL_TEMP_ENCHANTMENT`'s slot).
struct ClientWord
{
    uint value;
}
