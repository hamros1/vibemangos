/**
 * The 1.12 client's environment packets (docs/PROTOCOL.md): the mirror timers (breath, fatigue, feign death).
 */
module dmangos.protocol.environment;

import dmangos.bytes : ByteWriter;
import dmangos.protocol.packet : Packet;
import dmangos.protocol.opcodes : Opcode;

/// The mirror timers; the first three are the client's bars, the last the server's own (CMaNGOS `MirrorTimer::Type`).
enum MirrorTimerType : uint
{
    fatigue = 0,
    breath = 1,
    feignDeath = 2,
    environmental = 3, /// lava: not shown
}

/// A mirror timer's bar as the client is told it (`dmangos.world.character.environment.MirrorTimer.bar`). Times in
/// milliseconds.
struct MirrorTimerBar
{
    MirrorTimerType type;
    uint remaining, duration;
    int scale; /// negative while it runs out, positive while it fills
    bool frozen;
    uint spellId;
}

/// `SMSG_START_MIRROR_TIMER`
Packet startMirrorTimer(const MirrorTimerBar bar)
{
    ByteWriter w;
    w.put(cast(uint) bar.type);
    w.put(bar.remaining);
    w.put(bar.duration);
    w.put(bar.scale);
    w.put(cast(ubyte) bar.frozen);
    w.put(bar.spellId);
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
    const bar = MirrorTimerBar(MirrorTimerType.breath, remaining: 89_000, duration: 90_000, scale: -1);
    assert(startMirrorTimer(bar).body_ == [1, 0, 0, 0, 0xA8, 0x5B, 1, 0, 0x90, 0x5F, 1, 0, 0xFF, 0xFF, 0xFF, 0xFF, 0, 0,
        0, 0, 0]);
}
