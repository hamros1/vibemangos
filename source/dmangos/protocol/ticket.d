/**
 * The GM ticket packets of the 1.12 client (docs/PROTOCOL.md): the results of making, changing and taking back a
 * ticket, the ticket itself, and whether tickets are taken.
 */
module dmangos.protocol.ticket;

import std.typecons : Flag, No, Yes;
import dmangos.bytes : ByteWriter;
import dmangos.protocol.packet : Packet;
import dmangos.serialization : CString;
import dmangos.world.session.opcodes : Opcode;
import dmangos.clientversion : isTbc, isWotlk;

/// Which ticket answer.
enum TicketAnswer : ubyte
{
    created,
    textUpdated,
    deleted,
    got,
    systemStatus,
}

/// 2.4.3's `SMSG_COMPLAIN_RESULT`: the spam report received (0). 3.3.5a's client reads a second byte: 12 for a calendar
/// invitation's report, whose answer ends the wait of its calendar (`Player_C.cpp`, `CGCalendar::CalendarError`).
Packet complainResult(Flag!"ofCalendar" ofCalendar = No.ofCalendar)
{
    static if (isWotlk)
        return Packet(Opcode.SMSG_COMPLAIN_RESULT, [ubyte(0), ubyte(ofCalendar ? 12 : 0)]);
    else
        return Packet(Opcode.SMSG_COMPLAIN_RESULT, [ubyte(0)]);
}

static if (isWotlk)
unittest
{
    assert(complainResult().body_ == [0, 0] && complainResult(Yes.ofCalendar).body_ == [0, 12]);
}

/// A ticket answer that is only its result code (`SMSG_GMTICKET_CREATE`, `_UPDATETEXT`, `_DELETETICKET`,
/// `_GETTICKET` without a ticket, `_SYSTEMSTATUS`).
Packet ticketResult(TicketAnswer answer, uint result)
{
    static immutable Opcode[TicketAnswer.max + 1] opcodes = [Opcode.SMSG_GMTICKET_CREATE,
        Opcode.SMSG_GMTICKET_UPDATETEXT, Opcode.SMSG_GMTICKET_DELETETICKET, Opcode.SMSG_GMTICKET_GETTICKET,
        Opcode.SMSG_GMTICKET_SYSTEMSTATUS];
    ByteWriter w;
    w.put(result);
    return Packet(opcodes[answer], w.data);
}

/// `SMSG_GMTICKET_GETTICKET`: the player's ticket (`result`: it has text), its words and how long it has waited.
Packet ticketText(uint result, uint id, string text, float days)
{
    ByteWriter w;
    w.put(result);
    static if (isWotlk)
        w.put(id);
    w.putCString(text);
    w.put(ubyte(0));   // its category
    w.put(days);       // days in the queue
    w.put(days);       // the oldest ticket's
    w.put(0.0f);       // since the oldest was last updated
    w.put(ubyte(0));   // not escalated
    w.put(ubyte(0));   // not read by a GM
    return Packet(Opcode.SMSG_GMTICKET_GETTICKET, w.data);
}

/// `CMSG_GMTICKET_UPDATETEXT`
struct ClientTicketUpdate
{
    @CString string text;
}

/// `CMSG_BUG`
struct ClientBug
{
    uint suggestion;
    uint unused;
    @CString string content;
    uint unused2;
    @CString string type;
}

/// `CMSG_GMTICKET_CREATE`: where the player is, and the text.
struct ClientTicketCreate
{
    static if (!isTbc)
        ubyte category; /// (2.4.3 has none; a chat log follows its text: CMaNGOS-tbc `HandleGMTicketCreateOpcode`)
    uint map;
    float x, y, z;
    @CString string text;
}
