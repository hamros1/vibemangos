/**
 * The tests of the inventory (`dmangos.world.character.inventory`), moved out of it: storing, equipping, banking,
 * the keyring, reputation-gated items.
 */
module dmangos.world.tests.inventorytests;

version (unittest):

import std.algorithm.comparison : min;
import std.typecons : Flag, No, Yes;
import std.algorithm.mutation : remove;
import std.algorithm.searching : canFind, countUntil;
import std.conv : ConvException, to;
import dmangos.log;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.core.defines;
import dmangos.world.objects : HighGuid, makeGuid, UpdateData, UpdateValues;
import dmangos.world.objects.updatefields;
import dmangos.world.data.worlddata : ItemTemplate, WorldData;
import dmangos.clientversion : isTbc, isWotlk;
import dmangos.world.character.inventory;

import dmangos.world.tests.testdata;

/// A warrior who knows swords, staves and bows.
private final class TestOwner : InventoryOwner
{
    bool dualWield;
    uint level = 10;

    @property ulong ownerGuid() const { return makeGuid(HighGuid.player, 7); }
    @property uint ownerLevel() const { return level; }
    @property ubyte highestHonorRank() const { return 0; }
    @property ubyte ownerClass() const { return classWarrior; }
    @property ubyte ownerRace() const { return raceHuman; }
    ushort skillRank(uint skill) const
    {
        return skill == skillSwords || skill == skillStaves || skill == skillBows ? 1 : 0;
    }
    bool hasSpell(uint spell) const { return false; }
    ubyte reputationRank(uint faction) const { return faction == 59 ? 5 : 3; } // honored with Thorium Brotherhood
    @property bool dualWields() const { return dualWield; }
    @property bool titansGrip() const { return false; }
    @property bool alive() const { return true; }
    @property bool inCombat() const { return false; }
    @property bool inArenaMatch() const { return false; }
}

private Inventory testInventory(WorldData world, out UpdateValues* fields)
{
    fields = new UpdateValues(TypeId.player);
    return new Inventory(world, new TestOwner, fields, testItemGuids());
}

/// The keyring: 4 slots to level 40, 8 to 50, 12 to 60 (Blizzard's 1.11 announcement; it gave 8 at 40, 12 at 50).
unittest
{
    auto world = testWorldData(testClientData());
    auto owner = new TestOwner;
    auto inventory = new Inventory(world, owner, new UpdateValues(TypeId.player), testItemGuids());
    uint at(uint level)
    {
        owner.level = level;
        return inventory.keyringSize;
    }
    assert(at(1) == 4 && at(39) == 4 && at(40) == 8 && at(49) == 8 && at(50) == 12 && at(60) == 12); // 1.11.0 as released
}

/// Storing: onto stacks first, then free backpack slots; special bags take what belongs in them.
unittest
{
    auto world = testWorldData(testClientData());
    UpdateValues* fields;
    auto inventory = testInventory(world, fields);
    enum ubyte bag0 = inventorySlotBag0;

    ItemPosCount[] dest;
    assert(inventory.canStoreNew(nullBag, nullSlot, dest, itemJerky, 5) == InventoryResult.ok);
    auto jerky = inventory.storeNew(dest, itemJerky);
    assert(jerky.guid == 1000 && jerky.slot == inventorySlotItemStart && jerky.count == 5);
    assert(fields.get!PLAYER_FIELD_PACK_SLOT_1 == jerky.fullGuid);

    // 18 more: 15 onto the stack of 20, 3 in a new stack.
    dest = null;
    assert(inventory.canStoreNew(nullBag, nullSlot, dest, itemJerky, 18) == InventoryResult.ok);
    assert(dest == [ItemPosCount(itemPos(bag0, 23), 15), ItemPosCount(itemPos(bag0, 24), 3)]);
    inventory.storeNew(dest, itemJerky);
    assert(jerky.count == 20 && inventory[bag0, 24].count == 3 && inventory.count(itemJerky) == 23);

    // A quiver in a bag slot; arrows go into it before the backpack.
    auto quiver = inventory.create(itemQuiver, 1);
    assert(quiver.isBag && quiver.contents.length == 6);
    ushort equipDest;
    assert(inventory.canEquip(nullSlot, equipDest, quiver, No.swap) == InventoryResult.ok);
    assert(equipDest == itemPos(bag0, inventorySlotBagStart));
    inventory.equip(equipDest, quiver);
    dest = null;
    assert(inventory.canStoreNew(nullBag, nullSlot, dest, itemArrow, 250) == InventoryResult.ok);
    assert(dest == [ItemPosCount(itemPos(19, 0), 200), ItemPosCount(itemPos(19, 1), 50)]);
    inventory.storeNew(dest, itemArrow);
    assert(inventory[19, 1].count == 50 && inventory[19, 1].container is quiver);
    assert(quiver.values.get!CONTAINER_FIELD_SLOT_1(1) == inventory[19, 1].fullGuid);

    // Jerky does not go into a quiver, so a full backpack is full.
    foreach (ubyte slot; 25 .. inventorySlotItemEnd)
        inventory.storeNew([ItemPosCount(itemPos(bag0, slot), 1)], itemShirt);
    dest = null;
    uint noSpace;
    assert(inventory.canStoreNew(nullBag, nullSlot, dest, itemShirt, 1, &noSpace) == InventoryResult.inventoryFull);
    assert(noSpace == 1);
    // ... though onto the stack of 3 there is room for 17.
    dest = null;
    assert(inventory.canStoreNew(nullBag, nullSlot, dest, itemJerky, 30, &noSpace) == InventoryResult.inventoryFull);
    assert(noSpace == 13 && dest == [ItemPosCount(itemPos(bag0, 24), 17)]);

    // A bag with something in it cannot be taken off; an item limit is kept.
    assert(inventory.canUnequip(quiver.pos, No.swap) == InventoryResult.canOnlyDoWithEmptyBags);
    world.items.edit(itemHearthstone).maxCount = 1;
    world.items.edit(itemHearthstone).stackable = 1;
    assert(inventory.canTakeMoreSimilar(itemHearthstone, 1, null) == InventoryResult.ok);
    assert(inventory.canTakeMoreSimilar(itemHearthstone, 2, null) == InventoryResult.cantCarryMoreOfThis);
}

/// Equipping, swapping, two-handers and splitting stacks.
unittest
{
    auto world = testWorldData(testClientData());
    UpdateValues* fields;
    auto inventory = testInventory(world, fields);
    enum ubyte bag0 = inventorySlotBag0;

    ushort dest;
    assert(inventory.canEquipNew(nullSlot, dest, itemSword, No.swap) == InventoryResult.ok);
    assert(dest == itemPos(bag0, equipmentSlotMainhand));
    auto sword = inventory.equipNew(dest, itemSword);
    assert(inventory.equipped(equipmentSlotMainhand) is sword && inventory.equipmentChanged);
    assert(fields.get!PLAYER_VISIBLE_ITEM_1_0(equipmentSlotMainhand * visibleItemStride) == itemSword);

    // A staff wants the main hand: taken, unless swapping.
    auto staff = inventory.create(itemStaff, 1);
    assert(inventory.canEquip(nullSlot, dest, staff, No.swap) == InventoryResult.itemCantBeEquipped);
    assert(inventory.canEquip(nullSlot, dest, staff, Yes.swap) == InventoryResult.ok);
    inventory.store([ItemPosCount(itemPos(bag0, 30), 1)], staff);

    // Dragging the staff onto the main hand trades places with the sword.
    assert(!inventory.swap(staff.pos, itemPos(bag0, equipmentSlotMainhand)));
    assert(inventory.equipped(equipmentSlotMainhand) is staff && inventory[bag0, 30] is sword);
    assert(inventory.twoHandUsed);
    assert(fields.get!PLAYER_VISIBLE_ITEM_1_0(equipmentSlotMainhand * visibleItemStride) == itemStaff);

    // Nothing goes in the off hand next to a two-hander; without dual wield no sword goes there at all.
    assert(inventory.swap(sword.pos, itemPos(bag0, equipmentSlotOffhand)).result == InventoryResult.itemCantBeEquipped);

    // A shirt cannot be worn as a weapon.
    auto shirt = inventory.storeNew([ItemPosCount(itemPos(bag0, 31), 1)], itemShirt, creator: 42);
    assert(shirt.record.creator == 42);
    const error = inventory.swap(shirt.pos, itemPos(bag0, equipmentSlotMainhand));
    assert(error.result == InventoryResult.itemCantBeEquipped && error.item is shirt);

    // Splitting: some of a stack moves, all of it or more cannot.
    auto jerky = inventory.storeNew([ItemPosCount(itemPos(bag0, 23), 20)], itemJerky, creator: 42);
    assert(jerky.record.creator == 0);
    assert(!inventory.split(jerky.pos, itemPos(bag0, 24), 5));
    assert(jerky.count == 15 && inventory[bag0, 24].count == 5);
    assert(inventory.split(jerky.pos, itemPos(bag0, 25), 15).result == InventoryResult.couldntSplitItems);
    assert(inventory.split(jerky.pos, itemPos(bag0, 25), 16).result == InventoryResult.triedToSplitMoreThanCount);

    // Dropping a stack onto another fills it and leaves the rest.
    assert(!inventory.swap(itemPos(bag0, 24), jerky.pos));
    assert(jerky.count == 20 && inventory[bag0, 24] is null);
}

/// Banking, buyback, and what saving and the client are told.
unittest
{
    import dmangos.world.objects : UpdateData;

    auto world = testWorldData(testClientData());
    UpdateValues* fields;
    auto inventory = testInventory(world, fields);
    enum ubyte bag0 = inventorySlotBag0;

    auto jerky = inventory.storeNew([ItemPosCount(itemPos(bag0, 23), 10)], itemJerky);
    auto shirt = inventory.storeNew([ItemPosCount(itemPos(bag0, 24), 1)], itemShirt);
    UpdateData update;
    assert(inventory.writeUpdates(update) && update.blockCount == 2, "two create blocks");
    const first = inventory.takeChanges();
    assert(first.length == 2 && first[0].state == ItemState.new_ && first[1].record.slot == 24);
    assert(jerky.state == ItemState.unchanged && inventory.takeChanges().length == 0);

    // To the bank: the first bank slot. A bank bag slot must be bought first.
    ItemPosCount[] dest;
    ubyte bagSlot;
    assert(inventory.canBank(nullBag, nullSlot, dest, jerky, No.swap, bagSlot) == InventoryResult.ok);
    assert(dest == [ItemPosCount(itemPos(bag0, bankSlotItemStart), 10)]);
    inventory.remove(bag0, 23);
    inventory.store(dest, jerky);
    auto quiver = inventory.create(itemQuiver, 1);
    dest = null;
    assert(inventory.canBank(bag0, bankBagSlotStart, dest, quiver, No.swap, bagSlot)
        == InventoryResult.mustPurchaseThatBagSlot);
    inventory.bankBagSlots = 1;
    dest = null;
    assert(inventory.canBank(bag0, bankBagSlotStart, dest, quiver, No.swap, bagSlot) == InventoryResult.ok);
    const moved = inventory.takeChanges();
    assert(moved.length == 1 && moved[0].state == ItemState.changed && moved[0].record.slot == bankSlotItemStart);

    // Sold: the shirt waits in the first buyback slot, its rows deleted until it is bought back.
    inventory.remove(bag0, 24);
    inventory.addToBuyback(shirt, 7, 100);
    assert(inventory.buyback(buybackSlotStart) is shirt && inventory.buybackPrice(buybackSlotStart) == 7);
    assert(fields.get!PLAYER_FIELD_BUYBACK_TIMESTAMP_1 == 100 + 30 * 3600);
    const sold = inventory.takeChanges();
    assert(sold.length == 1 && sold[0].state == ItemState.removed && shirt.state == ItemState.new_);
    inventory.removeFromBuyback(buybackSlotStart, destroy: false);
    inventory.store([ItemPosCount(itemPos(bag0, 24), 1)], shirt);
    const bought = inventory.takeChanges();
    assert(bought.length == 1 && bought[0].state == ItemState.new_ && fields.get!PLAYER_FIELD_BUYBACK_PRICE_1 == 0);

    // Destroyed: its rows are deleted and the client forgets it; one never saved just vanishes.
    inventory.markAllSent();
    inventory.destroy(bag0, 24);
    auto never = inventory.storeNew([ItemPosCount(itemPos(bag0, 25), 1)], itemShirt);
    inventory.destroy(never.bagSlot, never.slot);
    const destroyed = inventory.takeChanges();
    assert(destroyed.length == 1 && destroyed[0].state == ItemState.removed && destroyed[0].record.guid == shirt.guid);
    UpdateData gone;
    assert(!inventory.writeUpdates(gone) && inventory.writeForgotten(gone) && gone.blockCount == 1,
        "one out-of-range block, nothing created");
}

/// Reputation-gated items (`RequiredReputationFaction`/`Rank`) ask for the owner's real rank with the faction.
unittest
{
    auto world = testWorldData(testClientData());
    UpdateValues* fields;
    auto inventory = testInventory(world, fields);
    world.items.edit(itemShirt).requiredReputationFaction = 59; // Thorium Brotherhood: the owner is honored
    world.items.edit(itemShirt).requiredReputationRank = 5;
    auto shirt = inventory.create(itemShirt, 1);
    assert(inventory.canUse(shirt) == InventoryResult.ok);
    world.items.edit(itemShirt).requiredReputationRank = 6; // revered
    assert(inventory.canUse(shirt) == InventoryResult.cantEquipReputation);
    world.items.edit(itemShirt).requiredReputationFaction = 21; // neutral with the Booty Bay pirates
    world.items.edit(itemShirt).requiredReputationRank = 3;
    assert(inventory.canUse(shirt) == InventoryResult.ok);
}
