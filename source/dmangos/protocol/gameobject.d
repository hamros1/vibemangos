/**
 * The 1.12 client's game object packets (docs/PROTOCOL.md): a custom animation, and fishing's misses.
 */
module dmangos.protocol.gameobject;

import dmangos.bytes : ByteWriter;
import dmangos.protocol.packet : Packet;
import dmangos.world.opcodes : Opcode;

/// `SMSG_GAMEOBJECT_CUSTOM_ANIM`: game object `guid` plays its custom animation `slot` (spells, scripts, a bobber).
Packet gameObjectAnimation(ulong guid, uint slot)
{
    ByteWriter w;
    w.put(guid);
    w.put(slot);
    return Packet(Opcode.SMSG_GAMEOBJECT_CUSTOM_ANIM, w.data);
}

/// `SMSG_FISH_NOT_HOOKED`: the fish got away, the bobber not clicked in time; `SMSG_FISH_ESCAPED`: hooked, but lost.
Packet fishNotHooked()
{
    return Packet(Opcode.SMSG_FISH_NOT_HOOKED, null);
}

/// ditto
Packet fishEscaped()
{
    return Packet(Opcode.SMSG_FISH_ESCAPED, null);
}
