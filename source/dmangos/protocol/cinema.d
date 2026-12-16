/// 3.3.5a's cinematic movie commands.
module dmangos.protocol.cinema;

import dmangos.protocol.packet : ServerPacket;
import dmangos.world.session.opcodes : Opcode;

/// The client reads one uint and opens that Movie.dbc entry (baaronz/decomp, CGGameUI::MessageHandler).
struct ServerTriggerMovie
{
    mixin ServerPacket!(Opcode.SMSG_TRIGGER_MOVIE);
    uint movie;
}
