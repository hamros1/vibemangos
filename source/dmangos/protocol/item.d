/**
 * The world packets of the 1.12 client for items, repairs and inventory errors (docs/PROTOCOL.md). Moved as they were from
 * `dmangos.world.session.packets`, which imports them publicly while the game modules still name them there.
 */
module dmangos.protocol.item;

import std.bitmanip : nativeToBigEndian, nativeToLittleEndian;
import std.exception : enforce;

import dmangos.bytes;
import dmangos.protocol.packet : Packet, ServerPacket;
import dmangos.serialization;
import dmangos.world.session.crypt : HeaderCrypt, serverHeaderLength;
import dmangos.world.session.opcodes;
import dmangos.world.session.packets; // the other groups' types, while they move

// ---------------------------------------------------------------------------
// Items, repairs and inventory errors
// ---------------------------------------------------------------------------

/// `CMSG_SWAP_INV_ITEM`: two of the character's own slots.
struct ClientSwapInvItem
{
    ubyte srcSlot;
    ubyte dstSlot;
}

/// `CMSG_SWAP_ITEM`
struct ClientSwapItem
{
    ubyte dstBag;
    ubyte dstSlot;
    ubyte srcBag;
    ubyte srcSlot;
}

/// `CMSG_SPLIT_ITEM`
struct ClientSplitItem
{
    ubyte srcBag;
    ubyte srcSlot;
    ubyte dstBag;
    ubyte dstSlot;
    static if (imported!"dmangos.clientversion".isWotlk)
        uint count; /// (3.3.5a's ammo stacks to 1,000: TrinityCore's ItemPackets.h)
    else
        ubyte count;
}

/// An item by its place: `CMSG_AUTOEQUIP_ITEM`, `CMSG_AUTOBANK_ITEM`, `CMSG_AUTOSTORE_BANK_ITEM`.
struct ClientItemPos
{
    ubyte bag;
    ubyte slot;
}

/// `CMSG_AUTOEQUIP_ITEM_SLOT`
struct ClientAutoEquipItemSlot
{
    ulong item;
    ubyte dstSlot;
}

/// `CMSG_AUTOSTORE_BAG_ITEM`
struct ClientAutoStoreBagItem
{
    ubyte srcBag;
    ubyte srcSlot;
    ubyte dstBag;
}

/// `CMSG_DESTROYITEM`
struct ClientDestroyItem
{
    ubyte bag;
    ubyte slot;
    static if (imported!"dmangos.clientversion".isWotlk)
        uint count; /// 0: all of it (3.3.5a: four bytes)
    else
    {
        ubyte count; /// ditto
        ubyte[3] unknown;
    }
}

/// `CMSG_SET_AMMO`
struct ClientSetAmmo
{
    uint item;
}

/// `CMSG_SELL_ITEM`
struct ClientSellItem
{
    ulong vendor;
    ulong item;
    static if (imported!"dmangos.clientversion".isWotlk)
        uint count; /// 0: all of it (3.3.5a: four bytes)
    else
        ubyte count; /// ditto
}

/// `CMSG_BUYBACK_ITEM`
struct ClientBuybackItem
{
    ulong vendor;
    uint slot; /// `buybackSlotStart` + the index
}

/// `CMSG_BUY_ITEM`
struct ClientBuyItem
{
    ulong vendor;
    uint item;
    static if (imported!"dmangos.clientversion".isWotlk)
    {
        uint vendorSlot; /// 3.3.5a: the item's place in the vendor's list, then the count, 32 bits
        uint count;      /// (TrinityCore 3.3.5's `BuyItem::Read`)
    }
    else
    {
        ubyte count;
        ubyte unknown; /// always 1
    }
}

/// `CMSG_BUY_ITEM_IN_SLOT`: into a given bag (the player's guid for its own slots) and slot.
struct ClientBuyItemInSlot
{
    ulong vendor;
    uint item;
    static if (imported!"dmangos.clientversion".isWotlk)
    {
        uint vendorSlot; /// 3.3.5a: as `ClientBuyItem`'s; its count 32 bits
        ulong bag;
        ubyte slot;
        uint count;
    }
    else
    {
        ulong bag;
        ubyte slot;
        ubyte count;
    }
}

/// `CMSG_REPAIR_ITEM`; an item guid of 0 repairs everything.
struct ClientRepairItem
{
    ulong npc;
    ulong item;
    static if (imported!"dmangos.clientversion".isTbc)
        ubyte guildBank; /// 2.4.3 (2.3.2): paid from the guild bank's gold
}

/// `SMSG_INVENTORY_CHANGE_FAILURE`; built by `inventoryChangeFailure`.
struct ServerInventoryChangeFailure
{
    mixin ServerPacket!(Opcode.SMSG_INVENTORY_CHANGE_FAILURE);
    ubyte result;
    @Remainder ubyte[] details;
}

/**
 * An inventory error: for an error, the required level (for "too low level"), then the two
 * items involved and the slot of the bag that refused the item.
 */
ServerInventoryChangeFailure inventoryChangeFailure(ubyte result, bool levelError, uint requiredLevel,
    ulong item, ulong other, ubyte bagSlot)
{
    ServerInventoryChangeFailure packet;
    packet.result = result;
    // 3.3.5a: "none" is 83 (59 is "cannot be disenchanted"), and the level comes last (TrinityCore 3.3.5
    // `InventoryResult`, `InventoryChangeFailure::Write`).
    static if (imported!"dmangos.clientversion".isWotlk)
    {
        enum ubyte noneBefore = 59, noneNow = 83;
        if (result == noneBefore)
            packet.result = noneNow;
    }
    if (result == 0)
        return packet;
    ByteWriter details;
    if (levelError && !imported!"dmangos.clientversion".isWotlk)
        details.put(requiredLevel);
    details.put(item);
    details.put(other);
    details.put(bagSlot);
    if (levelError && imported!"dmangos.clientversion".isWotlk)
        details.put(requiredLevel);
    packet.details = details.data.dup;
    return packet;
}

/// `SMSG_BUY_ITEM`: bought; `newCount` is what the vendor has left, `uint.max` if unlimited.
struct ServerBuyItem
{
    mixin ServerPacket!(Opcode.SMSG_BUY_ITEM);
    ulong vendor;
    uint vendorSlot; /// from 1
    uint newCount;
    uint count;
}

/// `SMSG_BUY_FAILED`: why buying from a vendor failed.
struct ServerBuyFailed
{
    mixin ServerPacket!(Opcode.SMSG_BUY_FAILED);
    ulong vendor;
    uint vendorSlot; /// from 1
    ubyte result;
}

/// `SMSG_SELL_ITEM`: why selling to a vendor failed.
struct ServerSellItem
{
    mixin ServerPacket!(Opcode.SMSG_SELL_ITEM);
    ulong vendor;
    ulong item;
    ubyte result;
}

/// `SMSG_BUY_BANK_SLOT_RESULT`
struct ServerBuyBankSlotResult
{
    mixin ServerPacket!(Opcode.SMSG_BUY_BANK_SLOT_RESULT);
    uint result;
}

/// `SMSG_OPEN_CONTAINER`: opens a bag just put on.
struct ServerOpenContainer
{
    mixin ServerPacket!(Opcode.SMSG_OPEN_CONTAINER);
    ulong bag;
}

/// `SMSG_ITEM_PUSH_RESULT`: "You receive item: ..."
struct ServerItemPushResult
{
    mixin ServerPacket!(Opcode.SMSG_ITEM_PUSH_RESULT);
    ulong player;
    uint received;      /// 0 looted, 1 from an NPC
    uint created;       /// 0 received, 1 created
    uint showInChat = 1;
    ubyte bag;          /// the bag's slot, or 255 for the player's own slots
    uint slot;          /// `uint.max` when added to a stack
    uint entry;
    uint suffixFactor;
    int randomPropertyId;
    uint count;
    static if (imported!"dmangos.clientversion".isTbc)
        uint countHeld; /// 2.4.3: how many the player now has (CMaNGOS-tbc `Player::SendNewItem`)
}

/// `SMSG_SET_PROFICIENCY`
struct ServerSetProficiency
{
    mixin ServerPacket!(Opcode.SMSG_SET_PROFICIENCY);
    ubyte itemClass;
    uint subClassMask;
}

/// `SMSG_DURABILITY_DAMAGE_DEATH`: the player's gear lost durability as it died.
Packet durabilityDamageDeath() { return Packet(Opcode.SMSG_DURABILITY_DAMAGE_DEATH, null); }

/// `SMSG_READ_ITEM_OK`: the item `guid` may be read (its pages).
Packet readItemOk(ulong guid)
{
    ByteWriter w;
    w.put(guid);
    return Packet(Opcode.SMSG_READ_ITEM_OK, w.data);
}

/// `SMSG_ITEM_COOLDOWN`: item `item`'s use `spell` is cooling down.
Packet itemCooldown(ulong item, uint spell)
{
    ByteWriter w;
    w.put(item);
    w.put(spell);
    return Packet(Opcode.SMSG_ITEM_COOLDOWN, w.data);
}

/// `SMSG_ITEM_TIME_UPDATE`: the seconds timed item `item` has left.
Packet itemTimeUpdate(ulong item, uint seconds)
{
    ByteWriter w;
    w.put(item);
    w.put(seconds);
    return Packet(Opcode.SMSG_ITEM_TIME_UPDATE, w.data);
}

/// `SMSG_ITEM_ENCHANT_TIME_UPDATE`: the seconds temporary enchantment `slot` of `item` (`owner`'s) has left.
Packet itemEnchantTimeUpdate(ulong item, uint slot, uint seconds, ulong owner)
{
    ByteWriter w;
    w.put(item);
    w.put(slot);
    w.put(seconds);
    w.put(owner);
    return Packet(Opcode.SMSG_ITEM_ENCHANT_TIME_UPDATE, w.data);
}

/// `.debug itempushresult`'s packet: `SMSG_ITEM_PUSH_RESULT` laid out as 2.4.3 lays it out, its unknowns given.
Packet debugItemPushResult(ulong player, uint type, uint count, uint unk1, uint item, uint unk2, uint unk3,
    uint unk4)
{
    ByteWriter w;
    w.put(player);
    w.put(type);
    w.put(uint(1));
    w.put(count);
    w.put(ubyte(0xFF));
    w.put(unk1);
    w.put(item);
    w.put(unk2);
    w.put(unk3);
    w.put(unk4);
    return Packet(Opcode.SMSG_ITEM_PUSH_RESULT, w.data);
}

/// `CMSG_SOCKET_GEMS` (2.4.3): the item, and the gem for each of its three sockets (0: none put in).
struct ClientSocketGems
{
    ulong item;
    ulong gem1, gem2, gem3;
}

/// `CMSG_WRAP_ITEM`
struct ClientWrapItem
{
    ubyte giftBag;
    ubyte giftSlot;
    ubyte itemBag;
    ubyte itemSlot;
}

/// `CMSG_READ_ITEM`
struct ClientReadItem
{
    ubyte bag;
    ubyte slot;
}

/**
 * An item's stats and damages, as the item query sends them: 1.12's and 2.4.3's ten stat pairs and five damages;
 * 3.3.5a's count of stats, then those (the client takes at most ten: it does not check), its scaling stats (none),
 * and two damages (the client's `ItemStats_C::Unpack`, baaronz/decomp).
 */
void putItemStatsAndDamage(Details)(ref ByteWriter w, const ref Details d, uint scalingDistribution = 0,
    uint scalingValue = 0) pure @safe
{
    static if (imported!"dmangos.clientversion".isWotlk)
    {
        uint statCount;
        foreach (stat; d.stats)
            statCount += stat.type != 0 && statCount < 10;
        w.put(statCount);
        uint written;
        foreach (stat; d.stats)
            if (stat.type != 0 && written < statCount)
            {
                w.put(stat.type);
                w.put(stat.value);
                ++written;
            }
        w.put(scalingDistribution); // an heirloom's (`ScalingStatDistribution.dbc`): the client works its stats out
        w.put(scalingValue);
        foreach (damage; d.damage[0 .. 2])
        {
            w.put(damage.min);
            w.put(damage.max);
            w.put(damage.school);
        }
    }
    else
    {
    foreach (stat; d.stats)
    {
        w.put(stat.type);
        w.put(stat.value);
    }
    foreach (damage; d.damage)
    {
        w.put(damage.min);
        w.put(damage.max);
        w.put(damage.school);
    }
    }
}
