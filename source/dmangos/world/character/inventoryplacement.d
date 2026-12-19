/// How items are placed in carried and bank slots, mixed into Inventory.
module dmangos.world.character.inventoryplacement;

package mixin template InventoryPlacement()
{
    /// The item's limit per character. `noSpace` gets what does not fit.
    InventoryResult canTakeMoreSimilar(uint entry, uint count, const Item skip, uint* noSpace = null) const
    {
        const proto = entry in world.items;
        if (proto is null)
        {
            if (noSpace)
                *noSpace = count;
            return InventoryResult.cantCarryMoreOfThis;
        }
        if (proto.maxCount > 0)
        {
            const current = this.count(entry, true, skip);
            if (current + count > cast(uint) proto.maxCount)
            {
                if (noSpace)
                    *noSpace = count + current - proto.maxCount;
                return InventoryResult.cantCarryMoreOfThis;
            }
        }
        return limitCategoryRoom(*proto, count, skip, noSpace);
    }

    /**
     * 3.3.5a: room in the item's limit category (`ItemLimitCategory.dbc`, one "to have": Healthstones, Mana Gems,
     * one of each kind of conjured cake). All its kinds count together, the bank too (TrinityCore 3.3.5
     * `CanTakeMoreSimilarItems`: the cores' estimate of the rule; its result is the plain "can't carry more").
     */
    private InventoryResult limitCategoryRoom(const ref ItemTemplate proto, uint count, const Item skip,
        uint* noSpace) const
    {
        const limit = proto.limitCategory ? world.itemLimitHave.get(proto.limitCategory, 0) : 0;
        if (!limit)
            return InventoryResult.ok;
        const category = proto.limitCategory;
        const current = countWhere((const Item item) => item.proto.limitCategory == category, inBank: true, skip);
        if (current + count <= limit)
            return InventoryResult.ok;
        if (noSpace)
            *noSpace = current + count - limit;
        return InventoryResult.cantCarryMoreOfThis;
    }

    /// Where `count` new items of `entry` would go.
    InventoryResult canStoreNew(ubyte bag, ubyte slot, ref ItemPosCount[] dest, uint entry, uint count,
        uint* noSpace = null) const
    {
        ubyte bagSlot;
        return canStore(bag, slot, dest, entry, count, null, No.swap, bagSlot, noSpace);
    }

    /// Where the item would go, carried.
    InventoryResult canStore(ubyte bag, ubyte slot, ref ItemPosCount[] dest, const Item item, Flag!"swap" swap,
        ref ubyte bagSlot) const
    {
        if (item is null)
            return InventoryResult.itemNotFound;
        return canStore(bag, slot, dest, item.entry, item.count, item, swap, bagSlot, null);
    }

    /**
     * Where `count` of `entry` (the item `source`, if it exists) would go,
     * carried: in `bag` and `slot` if given, else onto stacks first, then special bags, then anywhere.
     */
    InventoryResult canStore(ubyte bag, ubyte slot, ref ItemPosCount[] dest, uint entry, uint count,
        const Item source, Flag!"swap" swap, ref ubyte bagSlot, uint* noSpace) const
    {
        const proto = entry in world.items;
        if (proto is null)
            return reportUnplaced(swap ? InventoryResult.itemsCantBeSwapped : InventoryResult.itemNotFound, count, noSpace);
        if (source !is null && source.isBoundNotWith(owner.ownerGuid))
            return reportUnplaced(InventoryResult.dontOwnThatItem, count, noSpace);

        uint noSimilar;
        if (const result = canTakeMoreSimilar(entry, count, source, &noSimilar))
        {
            if (count == noSimilar)
                return reportUnplaced(result, noSimilar, noSpace);
            count -= noSimilar;
        }
        return placeCarried(bag, slot, dest, proto, count, source, swap, bagSlot, noSimilar, noSpace);
    }

    private static InventoryResult reportUnplaced(InventoryResult result, uint left, uint* noSpace)
    {
        if (noSpace)
            *noSpace = left;
        return result;
    }

    private InventoryResult placeCarried(ubyte bag, ubyte slot, ref ItemPosCount[] dest, const(ItemTemplate)* proto,
        uint count, const Item source, Flag!"swap" swap, ref ubyte bagSlot, uint noSimilar, uint* noSpace) const
    {
        // After each step: everything placed is done, a step that failed fails it all.
        bool finished(InventoryResult result, out InventoryResult outcome)
        {
            if (result != InventoryResult.ok)
            {
                outcome = reportUnplaced(result, count + noSimilar, noSpace);
                return true;
            }
            if (count != 0)
                return false;
            outcome = noSimilar == 0 ? InventoryResult.ok
                : reportUnplaced(InventoryResult.cantCarryMoreOfThis, count + noSimilar, noSpace);
            return true;
        }

        InventoryResult outcome;
        // A bag step that cannot hold the item is skipped; only a full placement ends the search.
        bool filledBag(InventoryResult result, out InventoryResult done)
        {
            return result == InventoryResult.ok && count == 0 && finished(result, done);
        }

        const keyringEnd = cast(ubyte)(keyringSlotStart + keyringSize);

        if (bag != nullBag && slot != nullSlot)
            if (finished(storeInSpecificSlot(bag, slot, dest, proto, count, swap, source, bagSlot), outcome))
                return outcome;

        static if (isWotlk)
            if ((bag == nullBag || bag == inventorySlotBag0)
                && finished(storeToken(dest, proto, count, source, bag, slot), outcome))
                return outcome;

        if (bag != nullBag)
        {
            if (proto.stackable > 1)
            {
                if (bag == inventorySlotBag0)
                {
                    if (finished(storeInSlots(keyringSlotStart, keyringSlotEnd, dest, proto, count, Yes.merge, source,
                        bag, slot), outcome))
                        return outcome;
                    if (finished(storeInSlots(inventorySlotItemStart, inventorySlotItemEnd, dest, proto, count, Yes.merge,
                        source, bag, slot), outcome))
                        return outcome;
                }
                else
                {
                    if (finished(storeInBagAny(bag, dest, proto, count, Yes.merge, source, slot, bagSlot), outcome))
                        return outcome;
                }
            }
            if (bag == inventorySlotBag0)
            {
                if (inBagFamily(proto.bagFamily, bagFamilyKeys))
                    if (finished(storeInSlots(keyringSlotStart, keyringEnd, dest, proto, count, No.merge, source, bag,
                        slot), outcome))
                        return outcome;
                if (finished(storeInSlots(inventorySlotItemStart, inventorySlotItemEnd, dest, proto, count, No.merge,
                    source, bag, slot), outcome))
                    return outcome;
            }
            else
            {
                if (finished(storeInBagAny(bag, dest, proto, count, No.merge, source, slot, bagSlot), outcome))
                    return outcome;
            }
        }

        if (proto.stackable > 1)
        {
            if (finished(storeInSlots(keyringSlotStart, keyringSlotEnd, dest, proto, count, Yes.merge, source, bag, slot),
                outcome))
                return outcome;
            if (finished(storeInSlots(inventorySlotItemStart, inventorySlotItemEnd, dest, proto, count, Yes.merge, source,
                bag, slot), outcome))
                return outcome;
            if (proto.bagFamily)
                foreach (ubyte i; inventorySlotBagStart .. inventorySlotBagEnd)
                    if (filledBag(storeInBag(i, dest, proto, count, Yes.merge, No.generalBag, source, bag, slot, bagSlot), outcome))
                        return outcome;
            foreach (ubyte i; inventorySlotBagStart .. inventorySlotBagEnd)
                if (filledBag(storeInBag(i, dest, proto, count, Yes.merge, Yes.generalBag, source, bag, slot, bagSlot), outcome))
                    return outcome;
        }

        if (proto.bagFamily)
        {
            if (inBagFamily(proto.bagFamily, bagFamilyKeys))
                if (finished(storeInSlots(keyringSlotStart, keyringEnd, dest, proto, count, No.merge, source, bag, slot),
                    outcome))
                    return outcome;
            foreach (ubyte i; inventorySlotBagStart .. inventorySlotBagEnd)
                if (filledBag(storeInBag(i, dest, proto, count, No.merge, No.generalBag, source, bag, slot, bagSlot), outcome))
                    return outcome;
        }

        if (source !is null && source.isBag && !source.isEmpty)
            return InventoryResult.nonEmptyBagOverOtherBag;

        if (finished(storeInSlots(inventorySlotItemStart, inventorySlotItemEnd, dest, proto, count, No.merge, source,
            bag, slot), outcome))
            return outcome;
        foreach (ubyte i; inventorySlotBagStart .. inventorySlotBagEnd)
            if (filledBag(storeInBag(i, dest, proto, count, No.merge, Yes.generalBag, source, bag, slot, bagSlot), outcome))
                return outcome;
        return reportUnplaced(InventoryResult.inventoryFull, count + noSimilar, noSpace);
    }

    /**
     * 3.3.5a: a currency token goes to the token slots, in a stack there first (TrinityCore 3.3.5
     * `Player::CanStoreItem`), else where any item goes; any other item is not placed here (`ok`, `count` left).
     */
    private InventoryResult storeToken(ref ItemPosCount[] dest, const(ItemTemplate)* proto, ref uint count,
        const Item source, ubyte bag, ubyte slot) const
    {
        if (!inBagFamily(proto.bagFamily, bagFamilyCurrencyTokens))
            return InventoryResult.ok;
        const merged = storeInSlots(currencyTokenSlotStart, currencyTokenSlotEnd, dest, proto, count, Yes.merge, source, bag,
            slot);
        if (merged != InventoryResult.ok || count == 0)
            return merged;
        return storeInSlots(currencyTokenSlotStart, currencyTokenSlotEnd, dest, proto, count, No.merge, source, bag, slot);
    }

    /// Bag `bag`'s room for the item: its kind's bag first, else any.
    private InventoryResult storeInBagAny(ubyte bag, ref ItemPosCount[] dest, const(ItemTemplate)* proto,
        ref uint count, Flag!"merge" merge, const Item source, ubyte slot, ref ubyte bagSlot) const
    {
        const result = storeInBag(bag, dest, proto, count, merge, No.generalBag, source, nullBag, slot, bagSlot);
        return result == InventoryResult.ok ? result
            : storeInBag(bag, dest, proto, count, merge, Yes.generalBag, source, nullBag, slot, bagSlot);
    }

    /// Where the item would go in the bank.
    InventoryResult canBank(ubyte bag, ubyte slot, ref ItemPosCount[] dest, const Item item, Flag!"swap" swap,
        ref ubyte bagSlot, bool notLoading = true) const
    {
        if (item is null)
            return swap ? InventoryResult.itemsCantBeSwapped : InventoryResult.itemNotFound;
        uint count = item.count;
        const proto = item.proto;
        if (item.isBoundNotWith(owner.ownerGuid))
            return InventoryResult.dontOwnThatItem;
        if (const result = canTakeMoreSimilar(item.entry, item.count, item))
            return result;

        bool done(InventoryResult result, out InventoryResult outcome)
        {
            outcome = result;
            return result != InventoryResult.ok || count == 0;
        }

        bool filledBag(InventoryResult result)
        {
            return result == InventoryResult.ok && count == 0;
        }

        InventoryResult outcome;
        if (bag != nullBag && slot != nullSlot)
        {
            if (slot >= bankBagSlotStart && slot < bankBagSlotEnd)
            {
                if (!item.isBag)
                    return InventoryResult.itemDoesntGoToSlot;
                if (slot - bankBagSlotStart >= bankBagSlots)
                    return InventoryResult.mustPurchaseThatBagSlot;
                if (const result = canUse(item, notLoading))
                    return result;
            }
            if (done(storeInSpecificSlot(bag, slot, dest, proto, count, swap, item, bagSlot), outcome))
                return outcome;
        }

        if (bag != nullBag)
        {
            if (proto.inventoryType == InventoryType.bag && item.isBag && !item.isEmpty)
                return InventoryResult.nonEmptyBagOverOtherBag;
            if (proto.stackable > 1)
            {
                if (bag == inventorySlotBag0)
                {
                    if (done(storeInSlots(bankSlotItemStart, bankSlotItemEnd, dest, proto, count, Yes.merge, item, bag,
                        slot), outcome))
                        return outcome;
                }
                else
                {
                    auto result = storeInBag(bag, dest, proto, count, Yes.merge, No.generalBag, item, nullBag, slot, bagSlot);
                    if (result != InventoryResult.ok)
                        result = storeInBag(bag, dest, proto, count, Yes.merge, Yes.generalBag, item, nullBag, slot, bagSlot);
                    if (done(result, outcome))
                        return outcome;
                }
            }
            if (bag == inventorySlotBag0)
            {
                if (done(storeInSlots(bankSlotItemStart, bankSlotItemEnd, dest, proto, count, No.merge, item, bag, slot),
                    outcome))
                    return outcome;
            }
            else
            {
                auto result = storeInBag(bag, dest, proto, count, No.merge, No.generalBag, item, nullBag, slot, bagSlot);
                if (result != InventoryResult.ok)
                    result = storeInBag(bag, dest, proto, count, No.merge, Yes.generalBag, item, nullBag, slot, bagSlot);
                if (done(result, outcome))
                    return outcome;
            }
        }

        if (proto.stackable > 1)
        {
            if (done(storeInSlots(bankSlotItemStart, bankSlotItemEnd, dest, proto, count, Yes.merge, item, bag, slot),
                outcome))
                return outcome;
            if (proto.bagFamily)
                foreach (ubyte i; bankBagSlotStart .. bankBagSlotEnd)
                    if (filledBag(storeInBag(i, dest, proto, count, Yes.merge, No.generalBag, item, bag, slot, bagSlot)))
                        return InventoryResult.ok;
            foreach (ubyte i; bankBagSlotStart .. bankBagSlotEnd)
                if (filledBag(storeInBag(i, dest, proto, count, Yes.merge, Yes.generalBag, item, bag, slot, bagSlot)))
                    return InventoryResult.ok;
        }

        if (proto.bagFamily)
            foreach (ubyte i; bankBagSlotStart .. bankBagSlotEnd)
                if (filledBag(storeInBag(i, dest, proto, count, No.merge, No.generalBag, item, bag, slot, bagSlot)))
                    return InventoryResult.ok;

        if (done(storeInSlots(bankSlotItemStart, bankSlotItemEnd, dest, proto, count, No.merge, item, bag, slot),
            outcome))
            return outcome;
        foreach (ubyte i; bankBagSlotStart .. bankBagSlotEnd)
            if (filledBag(storeInBag(i, dest, proto, count, No.merge, Yes.generalBag, item, bag, slot, bagSlot)))
                return InventoryResult.ok;
        return InventoryResult.bankFull;
    }

    /// Where `count` of the item would go at one given position, bag 0 or in a bag.
    InventoryResult storeInSpecificSlot(ubyte bag, ubyte slot, ref ItemPosCount[] dest, const(ItemTemplate)* proto,
        ref uint count, Flag!"swap" swap, const Item source, ref ubyte bagSlot) const
    {
        const(Item) other = this[bag, slot] is source ? null : this[bag, slot];
        uint needSpace;
        if (other is null || swap)
        {
            if (bag == inventorySlotBag0)
            {
                if (slot >= keyringSlotStart && slot < keyringSlotStart + keyringSize && !inBagFamily(proto.bagFamily, bagFamilyKeys))
                {
                    bagSlot = bag;
                    return InventoryResult.itemDoesntGoIntoBag2;
                }
                if (slot >= currencyTokenSlotStart && slot < currencyTokenSlotEnd
                    && !inBagFamily(proto.bagFamily, bagFamilyCurrencyTokens))
                {
                    bagSlot = bag;
                    return InventoryResult.itemDoesntGoIntoBag2;
                }
                if ((slot >= buybackSlotStart && slot < buybackSlotEnd) || slot >= playerSlots)
                {
                    bagSlot = bag;
                    return InventoryResult.itemDoesntGoIntoBag2;
                }
            }
            else
            {
                const container = bag < slots.length ? slots[bag] : null; // (callers check the bag first: kept total)
                if (container is null || !container.isBag || slot >= container.contents.length)
                {
                    bagSlot = bag;
                    return InventoryResult.intBagError;
                }
                if (!itemCanGoIntoBag(proto, container.proto))
                {
                    bagSlot = bag;
                    return InventoryResult.itemDoesntGoIntoBag2;
                }
            }
            needSpace = proto.stackable;
        }
        else
        {
            if (const result = other.canBeMergedPartlyWith(proto))
                return result;
            needSpace = proto.stackable - other.count;
        }
        addPosition(dest, itemPos(bag, slot), min(needSpace, count), count);
        return InventoryResult.ok;
    }

    /// Onto stacks (`merge`) or into free slots of an equipped bag: a general one (`generalBag`) or a special one.
    InventoryResult storeInBag(ubyte bag, ref ItemPosCount[] dest, const(ItemTemplate)* proto, ref uint count,
        Flag!"merge" merge, Flag!"generalBag" generalBag, const Item source, ubyte skipBag, ubyte skipSlot, ref ubyte bagSlot) const
    {
        if (bag == skipBag)
        {
            bagSlot = bag;
            return InventoryResult.itemDoesntGoIntoBag2;
        }
        const container = slots[bag];
        if (container is null || container is source || !container.isBag)
        {
            bagSlot = bag;
            return InventoryResult.intBagError;
        }
        const bagProto = container.proto;
        if (generalBag != (bagProto.itemClass == ItemClass.container && bagProto.subClass == itemSubclassContainer)
            || !itemCanGoIntoBag(proto, bagProto))
        {
            bagSlot = bag;
            return InventoryResult.itemDoesntGoIntoBag2;
        }
        foreach (ubyte j; 0 .. cast(ubyte) container.contents.length)
        {
            if (j == skipSlot)
                continue;
            if (fillSlot(container.contents[j], itemPos(bag, j), dest, proto, count, merge, source))
                return InventoryResult.ok;
        }
        return InventoryResult.ok;
    }

    /// Onto stacks (`merge`) or into free slots among the owner's slots `begin` to `end`.
    InventoryResult storeInSlots(ubyte begin, ubyte end, ref ItemPosCount[] dest, const(ItemTemplate)* proto,
        ref uint count, Flag!"merge" merge, const Item source, ubyte skipBag, ubyte skipSlot) const
    {
        foreach (ubyte j; begin .. end)
        {
            if (skipBag == inventorySlotBag0 && j == skipSlot)
                continue;
            if (fillSlot(slots[j], itemPos(inventorySlotBag0, j), dest, proto, count, merge, source))
                break;
        }
        return InventoryResult.ok;
    }

    /// One slot of the two searches above; true once everything is placed.
    static bool fillSlot(const Item occupant, ushort pos, ref ItemPosCount[] dest, const(ItemTemplate)* proto,
        ref uint count, bool merge, const Item source)
    {
        const other = occupant is source ? null : occupant;
        if ((other !is null) != merge)
            return false;
        uint needSpace = proto.stackable;
        if (other !is null)
        {
            if (other.canBeMergedPartlyWith(proto) != InventoryResult.ok)
                return false;
            needSpace -= other.count;
        }
        return addPosition(dest, pos, min(needSpace, count), count) && count == 0;
    }

    /// Adds a destination unless it is already one; takes `amount` off `count`.
    static bool addPosition(ref ItemPosCount[] dest, ushort pos, uint amount, ref uint count)
    {
        if (dest.canFind!(position => position.pos == pos))
            return false;
        dest ~= ItemPosCount(pos, amount);
        count -= amount;
        return true;
    }
}
