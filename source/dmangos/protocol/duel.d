/**
 * The duel packets of the 1.12 client (docs/PROTOCOL.md): the challenge, the countdown, the bounds, the end and its
 * winner.
 */
module dmangos.protocol.duel;

import dmangos.bytes : ByteWriter;
import dmangos.protocol.packet : Packet;
import dmangos.world.session.opcodes : Opcode;

/// `SMSG_DUEL_REQUESTED`: `challenger` asks for a duel, under the flag `arbiter`.
Packet duelRequested(ulong arbiter, ulong challenger)
{
    ByteWriter w;
    w.put(arbiter);
    w.put(challenger);
    return Packet(Opcode.SMSG_DUEL_REQUESTED, w.data);
}

/// `SMSG_DUEL_COUNTDOWN`: the duel starts in `ms`.
Packet duelCountdown(uint ms)
{
    ByteWriter w;
    w.put(ms);
    return Packet(Opcode.SMSG_DUEL_COUNTDOWN, w.data);
}

/// `SMSG_DUEL_OUTOFBOUNDS`: too far from the flag (it is forfeited if it stays so); `SMSG_DUEL_INBOUNDS`: back.
Packet duelOutOfBounds()
{
    return Packet(Opcode.SMSG_DUEL_OUTOFBOUNDS, null);
}

/// ditto
Packet duelInBounds()
{
    return Packet(Opcode.SMSG_DUEL_INBOUNDS, null);
}

/// `SMSG_DUEL_COMPLETE`: the duel is over; `finished`: fought out (not interrupted).
Packet duelComplete(bool finished)
{
    ByteWriter w;
    w.put(ubyte(finished));
    return Packet(Opcode.SMSG_DUEL_COMPLETE, w.data);
}

/// `SMSG_DUEL_WINNER`: `winner` beat `loser`; `fled`: the loser fled (left the bounds) rather than lost.
Packet duelWinner(bool fled, string winner, string loser)
{
    ByteWriter w;
    w.put(ubyte(fled));
    w.putCString(winner);
    w.putCString(loser);
    return Packet(Opcode.SMSG_DUEL_WINNER, w.data);
}
