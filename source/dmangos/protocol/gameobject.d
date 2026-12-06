/**
 * The 1.12 client's game object packets (docs/PROTOCOL.md): a custom animation, and fishing's misses.
 */
module dmangos.protocol.gameobject;

import dmangos.bytes : ByteWriter;
import dmangos.protocol.packet : Packet;
import dmangos.world.session.opcodes : Opcode;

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

/// `SMSG_GAMEOBJECT_PAGETEXT`: game object `guid`'s page is shown.
Packet gameObjectPageText(ulong guid)
{
    ByteWriter w;
    w.put(guid);
    return Packet(Opcode.SMSG_GAMEOBJECT_PAGETEXT, w.data);
}

/// `SMSG_GAMEOBJECT_SPAWN_ANIM_OBSOLETE`: game object `guid` appears with its spawn animation.
Packet gameObjectSpawnAnim(ulong guid)
{
    ByteWriter w;
    w.put(guid);
    return Packet(Opcode.SMSG_GAMEOBJECT_SPAWN_ANIM_OBSOLETE, w.data);
}

/// 3.3.5a's `SMSG_ENABLE_BARBER_SHOP`: the player sat in a barber's chair; the client opens the shop.
Packet enableBarberShop()
{
    return Packet(Opcode.SMSG_ENABLE_BARBER_SHOP, null);
}

/// 3.3.5a's `SMSG_BARBER_SHOP_RESULT`: bought (0), too poor (1), not in a barber's chair (2) (baaronz/decomp
/// `Packet_SMSG_BARBER_SHOP_RESULT`).
Packet barberShopResult(uint result)
{
    ByteWriter w;
    w.put(result);
    return Packet(Opcode.SMSG_BARBER_SHOP_RESULT, w.data);
}

/// 3.3.5a's `CMSG_ALTER_APPEARANCE`: the styles bought (`BarberShopStyle.dbc` ids; the skin colour's 0 for a race
/// without), and the hair colour itself (baaronz/decomp `CGBarberShop::ApplyAppearanceChange`).
struct ClientAlterAppearance
{
    uint hairStyle, hairColor, facialHair, skinColor;
}
