/**
 * The 1.12 client's environment packets (docs/PROTOCOL.md): the mirror timers (breath, fatigue, feign death).
 */
module dmangos.protocol.environment;

import dmangos.bytes : ByteWriter;
import dmangos.protocol.packet : Packet;
import dmangos.world.character.environment : MirrorTimer, MirrorTimerType;
import dmangos.world.session.opcodes : Opcode;

/// `SMSG_START_MIRROR_TIMER`
Packet startMirrorTimer(const MirrorTimer timer)
{
    ByteWriter w;
    w.put(cast(uint) timer.type);
    w.put(timer.remaining);
    w.put(timer.interval);
    w.put(timer.scale);
    w.put(cast(ubyte) timer.isFrozen);
    w.put(timer.spellId);
    return Packet(Opcode.SMSG_START_MIRROR_TIMER, w.data);
}

/// `SMSG_STOP_MIRROR_TIMER`
Packet stopMirrorTimer(MirrorTimerType type)
{
    ByteWriter w;
    w.put(cast(uint) type);
    return Packet(Opcode.SMSG_STOP_MIRROR_TIMER, w.data);
}

unittest
{
    auto timer = MirrorTimer(MirrorTimerType.breath);
    timer.start(90_000);
    timer.update(1000);
    assert(startMirrorTimer(timer).body_ == [1, 0, 0, 0, 0xA8, 0x5B, 1, 0, 0x90, 0x5F, 1, 0, 0xFF, 0xFF, 0xFF, 0xFF, 0, 0,
        0, 0, 0]);
}
