/**
 * A server packet as game code hands it to a sink: its opcode and its body, built by a function of
 * `dmangos.protocol` (docs/PROTOCOL.md). Game code names neither the opcode nor the bytes.
 */
module dmangos.protocol.packet;

import dmangos.world.opcodes : Opcode;

/// One server packet: what a sink (`deliver`, `sendToObservers`, ...) sends.
struct Packet
{
    Opcode opcode;
    const(ubyte)[] body_;
}

/// A typed server packet (a struct of `dmangos.world.packets` with its `ServerPacket` opcode) as a `Packet`.
Packet packet(T)(auto ref const T message) if (is(typeof(T.opcode) == Opcode))
{
    import dmangos.bytes : ByteWriter;
    import dmangos.serialization : serialize;

    ByteWriter w;
    serialize(w, message);
    return Packet(T.opcode, w.data);
}
