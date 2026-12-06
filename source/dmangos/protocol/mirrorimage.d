/**
 * 3.3.5a's `SMSG_MIRRORIMAGE_DATA`, as its client reads it (baaronz/decomp `CGUnit_C::OnReceiveMirrorImageDataFromServer`,
 * asked by `RequestMirrorImageData` for a unit with `UNIT_FLAG2_MIRROR_IMAGE`): the unit, its model (the client
 * reads no further unless it is the one it shows), then the race (none: nothing more), gender, class, skin, face, hair
 * style and colour, facial hair, the guild, and the display of eleven worn items (head, shoulders, shirt, chest, waist,
 * legs, feet, wrists, hands, back, tabard).
 */
module dmangos.protocol.mirrorimage;

import dmangos.bytes : ByteWriter;
import dmangos.protocol.packet : Packet;
import dmangos.world.session.opcodes : Opcode;

/// A player's looks, as a mirror image wears them; `race` 0 for a creature's (its model alone).
struct MirrorLooks
{
    uint display;
    ubyte race, gender, classId, skin, face, hairStyle, hairColor, facialHair;
    uint guild;
    uint[11] items; /// the slots' displays, in the order above
}

/// The equipment slots whose items a mirror image shows, in its message's order.
immutable ubyte[11] mirroredSlots = [0, 2, 3, 4, 5, 6, 7, 8, 9, 14, 18];

/// `SMSG_MIRRORIMAGE_DATA` for unit `guid`.
Packet mirrorImageData(ulong guid, const ref MirrorLooks looks)
{
    ByteWriter w;
    w.put(guid);
    w.put(looks.display);
    w.put(looks.race);
    if (looks.race)
    {
        foreach (b; [looks.gender, looks.classId, looks.skin, looks.face, looks.hairStyle, looks.hairColor,
                looks.facialHair])
            w.put(b);
        w.put(looks.guild);
        foreach (item; looks.items)
            w.put(item);
    }
    return Packet(Opcode.SMSG_MIRRORIMAGE_DATA, w.data);
}

unittest
{
    MirrorLooks creature = {display: 0x0102};
    assert(mirrorImageData(7, creature).body_ == [7, 0, 0, 0, 0, 0, 0, 0, 2, 1, 0, 0, 0]);
    MirrorLooks mage = {display: 5, race: 1, gender: 1, classId: 8, guild: 3};
    mage.items[0] = 9;
    const p = mirrorImageData(7, mage);
    assert(p.body_.length == 8 + 4 + 8 + 4 + 44 && p.body_[12 .. 20] == [1, 1, 8, 0, 0, 0, 0, 0]);
    assert(p.body_[20 .. 28] == [3, 0, 0, 0, 9, 0, 0, 0]);
}
