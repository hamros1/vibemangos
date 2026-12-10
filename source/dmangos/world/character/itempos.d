/**
 * Where an item is (a bag and a slot, `itemPos`) and what kind of place that is; which two-handers Titan's Grip holds
 * in one hand. Out of `dmangos.world.character.inventory`, which imports it publicly.
 */
module dmangos.world.character.itempos;

import dmangos.world.core.defines;
import dmangos.world.data.worlddata : ItemTemplate;

/// The two-handers Titan's Grip holds in one hand: axes, maces and swords (its tooltip; not polearms, staves or
/// fishing poles; ItemSubClass.dbc's 1, 5 and 8).
bool gripsInOneHand(const(ItemTemplate)* proto) pure nothrow @nogc @safe
{
    enum uint weaponClass = 2, axe2 = 1, mace2 = 5, sword2 = 8;
    return proto.itemClass == weaponClass && (proto.subClass == axe2 || proto.subClass == mace2
        || proto.subClass == sword2);
}

/// A position from a bag and a slot.
ushort itemPos(ubyte bag, ubyte slot) pure nothrow @nogc @safe
{
    return cast(ushort)(bag << 8 | slot);
}

/// The backpack, the equipped bags, the keyring, or "anywhere carried".
bool isInventoryPos(ubyte bag, ubyte slot) pure nothrow @nogc @safe
{
    if (bag == inventorySlotBag0)
        return slot == nullSlot || (slot >= inventorySlotItemStart && slot < inventorySlotItemEnd)
            || (slot >= keyringSlotStart && slot < carriedSlotEnd);
    return bag >= inventorySlotBagStart && bag < inventorySlotBagEnd;
}

/// ditto
bool isInventoryPos(ushort pos) pure nothrow @nogc @safe
{
    return isInventoryPos(pos >> 8, pos & 0xFF);
}

/// Worn, or an equipped bag's slot.
bool isEquipmentPos(ubyte bag, ubyte slot) pure nothrow @nogc @safe
{
    return bag == inventorySlotBag0 && (slot < equipmentSlotEnd
        || (slot >= inventorySlotBagStart && slot < inventorySlotBagEnd));
}

/// ditto
bool isEquipmentPos(ushort pos) pure nothrow @nogc @safe
{
    return isEquipmentPos(pos >> 8, pos & 0xFF);
}

/// The bank's slots, its bag slots, or a bank bag.
bool isBankPos(ubyte bag, ubyte slot) pure nothrow @nogc @safe
{
    if (bag == inventorySlotBag0)
        return (slot >= bankSlotItemStart && slot < bankSlotItemEnd) || (slot >= bankBagSlotStart && slot < bankBagSlotEnd);
    return bag >= bankBagSlotStart && bag < bankBagSlotEnd;
}

/// ditto
bool isBankPos(ushort pos) pure nothrow @nogc @safe
{
    return isBankPos(pos >> 8, pos & 0xFF);
}

/// A slot that holds a bag, carried or in the bank.
bool isBagPos(ushort pos) pure nothrow @nogc @safe
{
    const bag = pos >> 8, slot = pos & 0xFF;
    return bag == inventorySlotBag0 && ((slot >= inventorySlotBagStart && slot < inventorySlotBagEnd)
        || (slot >= bankBagSlotStart && slot < bankBagSlotEnd));
}
