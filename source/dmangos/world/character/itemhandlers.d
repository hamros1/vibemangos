/**
 * The client's item requests, with vendor purchases, repairs and equip errors: moving, splitting,
 * equipping, destroying and banking items, setting ammo and buying bank bag slots; buying from
 * vendors, selling to them, buying back and repairing. Mixed into
 * `dmangos.world.character.Character`; the rules themselves are `dmangos.world.character.inventory`'s.
 *
 * Each request ends with `flushInventory`: the client is sent the items and fields that changed,
 * and the changed `character_inventory` and `item_instance` rows are saved at once, with the money
 * that paid for them. Saving each change at once, rather than with the character every few minutes,
 * keeps a crash from undoing a purchase or bringing a sold item back.
 *
 * Prices have the reputation's discount and the honor rank's.
 */
module dmangos.world.character.itemhandlers;

import std.typecons : Flag, No, Yes;


import dmangos.world.core.money : Copper;
import dmangos.clientversion : isTbc, isWotlk;
import dmangos.protocol.item : ClientEquipmentSetDelete, ClientEquipmentSetSave, ClientEquipmentSetUse, ServerEquipmentSetSaved, ServerEquipmentSetUseResult, ServerItemRefundInfo;
import dmangos.protocol.packet : ClientGuid;
import dmangos.world.character.store : ItemRefundRecord;
import dmangos.world.combat.honor : Honor;
import dmangos.world.character.achievements : CriteriaType;
import dmangos.world.data.clientdata : ItemExtendedCostEntry;
import dmangos.world.data.database : MailItem;
import dmangos.world.social.guildbank : GuildBanking;

/// See the module documentation.
final class Bags
{
    import dmangos.world.creatures.npchandlers : NpcServices;
    import dmangos.world.character.reputationhandlers : Reputations;
    import dmangos.world.spells.spellhandlers : Spells;
    import dmangos.world.character.roles : peer, PlayerSelf;
    import dmangos.world.character : Character;
    import dmangos.world.cluster.hooks : ClusterHooks;
    import dmangos.world.core.context : WorldContext;
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    import dmangos.world.session : Handles, WorldState;
    import dmangos.bytes;

    private PlayerSelf me;
    // The player's other parts it calls (`handPeers`).
    @peer private
    {
        NpcServices npcs;
        Reputations reputations;
        Spells spells;
    }

    // What it uses of the world, handed at construction.
    private ClusterHooks cluster;
    private WorldContext context;
    private WorldEnvironment env;
    private void delegate(uint entry) boughtItem; // tells the quests which item is being bought (0: none)
    private Honor honor; /// 2.4.3's currencies, for extended costs
    private GuildBanking guildBank; /// 2.4.3's repairs from it

    ///
    this(Character me, ClusterHooks cluster, WorldContext context, WorldEnvironment env,
        Honor honor, GuildBanking guildBank, void delegate(uint entry) boughtItem)
    {
        this.boughtItem = boughtItem;
        this.guildBank = guildBank;
        this.me = me;
        this.cluster = cluster;
        this.context = context;
        this.env = env;
        this.honor = honor;
    }

    import dmangos.protocol.item : ClientWrapItem;
    import dmangos.world.core.money : Copper;
    import dmangos.world.data.database : LootAwardKey;
    import std.algorithm.searching : countUntil;
    import dmangos.log;
    import dmangos.world.creatures.creature : Creature, Npc;
    import dmangos.world.core.defines;
    import dmangos.world.character.inventory;
    import dmangos.world.creatures.npcdata : VendorItem;
    import dmangos.world.creatures.npchandlers : NpcFlag;
    import dmangos.world.objects : UpdateData;
    import dmangos.protocol.opcodes;
    import dmangos.world.character.player : Viewer;
    import dmangos.world.session.packets;
    import dmangos.protocol.updatefields;

package(dmangos.world):
    /// `ERR_BANKSLOT_*`
    enum : uint
    {
        bankSlotFailedTooMany = 0,
        bankSlotInsufficientFunds = 1,
    }

    /// Sends `SMSG_INVENTORY_CHANGE_FAILURE` for an error; `ok` sends nothing.
    package(dmangos.world) void sendEquipError(const EquipError error)
    {
        if (!error)
            return;
        const levelError = error.result == InventoryResult.cantEquipLevel;
        uint requiredLevel;
        if (levelError)
        {
            const proto = error.item !is null ? error.item.proto : error.itemId in env.worldData.items;
            requiredLevel = proto is null ? 0 : proto.requiredLevel;
        }
        me.send(inventoryChangeFailure(error.result, levelError, requiredLevel,
            error.item is null ? 0 : error.item.fullGuid, error.other is null ? 0 : error.other.fullGuid,
            error.bagSlot));
    }

    /// ditto
    package(dmangos.world) void sendEquipError(InventoryResult result, const Item item = null, const Item other = null, ubyte bagSlot = 0)
    {
        sendEquipError(EquipError(result, item, other, bagSlot));
    }

    /// Sends `SMSG_BUY_FAILED`.
    package(dmangos.world) void sendBuyError(BuyResult result, const Npc vendor, size_t vendorSlot)
    {
        me.send(ServerBuyFailed(vendor is null ? 0 : vendor.guid, cast(uint) vendorSlot + 1, result));
    }

    /// Sends `SMSG_SELL_ITEM` with an error.
    void sendSellError(SellResult result, const Npc vendor, ulong item)
    {
        me.send(ServerSellItem(vendor is null ? 0 : vendor.guid, item, result));
    }

    /// "You receive item: ...". `received`: from an NPC; `created`: made ("You create: ..."); `showInChat`: a chat line.
    package(dmangos.world) void sendNewItem(const Item item, uint count, Flag!"received" received, Flag!"created" created,
        Flag!"showInChat" showInChat = Yes.showInChat)
    {
        auto pushed = ServerItemPushResult(me.state.guid, received, created, showInChat, item.bagSlot,
            item.count == count ? item.slot : uint.max, item.entry, 0,
            cast(int) item.values[ITEM_FIELD_RANDOM_PROPERTIES_ID], count);
        static if (isTbc)
            pushed.countHeld = me.state.inventory.count(item.entry);
        me.send(pushed);
        static if (isWotlk) // ("Obtain 100 Dalaran Cooking Awards": those spent since count too)
            me.state.countAchievement(CriteriaType.ownItem, item.entry, count);
    }

    /**
     * Items the inventory had no room for (`Inventory.toMail`: the off hand next to a two-hander), their rows now
     * deleted, are mailed to the player by itself, as CMaNGOS's `AutoUnequipOffhandIfNeed` does: "This item(s) has
     * problems with equipping/storing to inventory." (`mangos_string` 706), on the GM's stationery, at once.
     */
    void mailItemsAway()
    {
        import dmangos.log : info;
        import dmangos.world.data.database : MailRecord;

        enum uint stringNotEquipped = 706;
        enum ubyte stationeryGm = 61;
        enum uint mailCopied = 0x04;
        auto pending = me.inventory.toMail;
        me.inventory.toMail = null;
        foreach (record; pending)
        {
            env.worldDatabase.saveLooseItem(record, me.state.lowGuid);
            MailRecord mail;
            mail.stationery = stationeryGm;
            mail.sender = me.state.lowGuid;
            mail.receiver = me.state.lowGuid;
            mail.subject = env.worldData.serverStrings.get(stringNotEquipped, "");
            mail.checked = mailCopied;
            mail.items ~= MailItem(record.guid, record.entry);
            context.postOffice.postMail(mail, 0);
            info!"%s: '%s' had no room for item %s (guid %s); it was mailed"(me.remoteAddress, me.state.name,
                record.entry, record.guid);
        }
    }

    // -----------------------------------------------------------------------
    // Moving items
    // -----------------------------------------------------------------------

    /// Moves some of a stack to another slot.
    @Handles(Opcode.CMSG_SPLIT_ITEM, WorldState.inWorld)
    void handleSplitItem(const ClientSplitItem request)
    {
        const src = itemPos(request.srcBag, request.srcSlot), dst = itemPos(request.dstBag, request.dstSlot);
        if (src == dst || request.count == 0)
            return;
        if (!me.inventory.isValidPos(request.srcBag, request.srcSlot, Yes.explicitPos))
            return sendEquipError(InventoryResult.itemNotFound);
        if (!me.inventory.isValidPos(request.dstBag, request.dstSlot, No.explicitPos)) // may mean "anywhere"
            return sendEquipError(InventoryResult.itemDoesntGoToSlot);
        sendEquipError(me.inventory.split(src, dst, request.count));
        me.flushInventory();
    }

    /**
     * `CMSG_WRAP_ITEM`: an item wrapped in gift paper (a stack of `ITEM_FLAG_WRAPPER` paper, one used): it
     * becomes the wrapped gift (the paper's own wrapped kind), its own entry and flags kept in `character_gifts`
     * till it is opened. Not a bag, an equipped, bound, stackable, unique or already wrapped item, nor while
     * casting.
     */
    @Handles(Opcode.CMSG_WRAP_ITEM, WorldState.inWorld)
    void handleWrapItem(const ClientWrapItem request)
    {
        import dmangos.world.character.inventory : itemDynFlagWrapped;

        enum uint itemFlagWrapper = 0x200;
        auto gift = me.inventory[request.giftBag, request.giftSlot];
        if (gift is null || !(gift.proto.flags & itemFlagWrapper) || gift.proto.stackable == 1)
            return sendEquipError(InventoryResult.itemNotFound);
        auto item = me.inventory[request.itemBag, request.itemSlot];
        if (item is null)
            return sendEquipError(InventoryResult.itemNotFound);
        if (item is gift || item.values.get!ITEM_FIELD_GIFTCREATOR)
            return sendEquipError(InventoryResult.wrappedCantBeWrapped);
        if (isEquipmentPos(item.pos))
            return sendEquipError(InventoryResult.equippedCantBeWrapped);
        if (item.contents.length)
            return sendEquipError(InventoryResult.bagsCantBeWrapped);
        if (item.bound)
            return sendEquipError(InventoryResult.boundCantBeWrapped);
        if (item.proto.stackable != 1)
            return sendEquipError(InventoryResult.stackableCantBeWrapped);
        if (item.proto.maxCount > 0)
            return sendEquipError(InventoryResult.uniqueCantBeWrapped);
        if (spells.generic.active)
            return sendEquipError(InventoryResult.cantDoRightNow);
        // The paper's wrapped kind.
        uint wrapped = gift.entry;
        switch (wrapped)
        {
        case 5042: wrapped = 5043; break;
        case 5048: wrapped = 5044; break;
        case 17303: wrapped = 17302; break;
        case 17304: wrapped = 17305; break;
        case 17307: wrapped = 17308; break;
        case 21830: wrapped = 21831; break;
        default: break;
        }
        const to = wrapped in env.worldData.items;
        if (to is null)
            return sendEquipError(InventoryResult.itemNotFound);
        env.worldDatabase.saveGift(me.state.lowGuid, item.guid, item.entry, item.values[ITEM_FIELD_FLAGS]);
        item.changeEntry(to);
        item.values.set!ITEM_FIELD_GIFTCREATOR(me.state.guid);
        item.values.set!ITEM_FIELD_FLAGS(itemDynFlagWrapped);
        me.inventory.setState(item, ItemState.changed);
        uint one = 1;
        me.inventory.destroyCount(gift, one);
        me.flushInventory();
    }

    /// Between two of the character's own slots.
    @Handles(Opcode.CMSG_SWAP_INV_ITEM, WorldState.inWorld)
    void handleSwapInvItem(const ClientSwapInvItem request)
    {
        if (request.srcSlot == request.dstSlot)
            return;
        if (!me.inventory.isValidPos(inventorySlotBag0, request.srcSlot, Yes.explicitPos))
            return sendEquipError(InventoryResult.itemNotFound);
        if (!me.inventory.isValidPos(inventorySlotBag0, request.dstSlot, Yes.explicitPos))
            return sendEquipError(InventoryResult.itemDoesntGoToSlot);
        sendEquipError(me.inventory.swap(itemPos(inventorySlotBag0, request.srcSlot),
            itemPos(inventorySlotBag0, request.dstSlot)));
        me.flushInventory();
    }

    /// Moves an item between any two slots, bags included.
    @Handles(Opcode.CMSG_SWAP_ITEM, WorldState.inWorld)
    void handleSwapItem(const ClientSwapItem request)
    {
        const src = itemPos(request.srcBag, request.srcSlot), dst = itemPos(request.dstBag, request.dstSlot);
        if (src == dst)
            return;
        if (!me.inventory.isValidPos(request.srcBag, request.srcSlot, Yes.explicitPos))
            return sendEquipError(InventoryResult.itemNotFound);
        if (!me.inventory.isValidPos(request.dstBag, request.dstSlot, Yes.explicitPos))
            return sendEquipError(InventoryResult.itemDoesntGoToSlot);
        sendEquipError(me.inventory.swap(src, dst));
        me.flushInventory();
    }

    /// An item dragged onto an equipment slot.
    @Handles(Opcode.CMSG_AUTOEQUIP_ITEM_SLOT, WorldState.inWorld)
    void handleAutoEquipItemSlot(const ClientAutoEquipItemSlot request)
    {
        if (!isEquipmentPos(inventorySlotBag0, request.dstSlot))
            return;
        auto item = me.inventory.byGuid(request.item);
        const dst = itemPos(inventorySlotBag0, request.dstSlot);
        if (item is null || item.pos == dst)
            return;
        sendEquipError(me.inventory.swap(item.pos, dst));
        me.flushInventory();
    }

    /// Right-clicking an item to wear it.
    @Handles(Opcode.CMSG_AUTOEQUIP_ITEM, WorldState.inWorld)
    void handleAutoEquipItem(const ClientItemPos request)
    {
        auto source = me.inventory[request.bag, request.slot];
        if (source is null)
            return;
        ushort dest;
        if (const result = me.inventory.canEquip(nullSlot, dest, source, source.isBag ? No.swap : Yes.swap))
            return sendEquipError(result, source);
        const src = source.pos;
        if (dest == src)
            return;

        auto worn = me.inventory[dest];
        if (worn is null)
        {
            me.inventory.remove(request.bag, request.slot);
            me.inventory.equip(dest, source);
            me.inventory.autoUnequipOffhand(request.bag);
        }
        else
        {
            // What is worn goes where the new item was: that slot, that bag, or anywhere.
            const wornBag = worn.bagSlot, wornSlot = worn.slot;
            if (const result = me.inventory.canUnequip(dest, source.isBag ? No.swap : Yes.swap))
                return sendEquipError(result, worn);
            ItemPosCount[] storeDest;
            ushort equipDest;
            ubyte bagSlot;
            InventoryResult result;
            if (isInventoryPos(src) || isBankPos(src))
            {
                // Each try starts afresh, without the positions a failed try found.
                const ubyte[2][3] tries = [[request.bag, request.slot], [request.bag, nullSlot], [nullBag, nullSlot]];
                foreach (attempt; tries)
                {
                    storeDest = null;
                    result = isInventoryPos(src) ? me.inventory.canStore(attempt[0], attempt[1], storeDest, worn, Yes.swap, bagSlot)
                        : me.inventory.canBank(attempt[0], attempt[1], storeDest, worn, Yes.swap, bagSlot);
                    if (result == InventoryResult.ok)
                        break;
                }
            }
            else if (isEquipmentPos(src))
            {
                result = me.inventory.canEquip(request.slot, equipDest, worn, Yes.swap);
                if (result == InventoryResult.ok)
                    result = me.inventory.canUnequip(equipDest, Yes.swap);
            }
            if (result != InventoryResult.ok)
                return sendEquipError(result, worn, source, bagSlot);

            me.inventory.remove(wornBag, wornSlot);
            me.inventory.remove(request.bag, request.slot);
            me.inventory.equip(dest, source);
            if (isInventoryPos(src) || isBankPos(src))
                me.inventory.store(storeDest, worn);
            else if (isEquipmentPos(src))
                me.inventory.equip(equipDest, worn);
            me.inventory.autoUnequipOffhand(request.bag);
        }
        me.flushInventory();
        if (isBagPos(dest))
            me.send(ServerOpenContainer(source.fullGuid));
    }

    /// Destroys an item, or `count` of its stack.
    @Handles(Opcode.CMSG_DESTROYITEM, WorldState.inWorld)
    void handleDestroyItem(const ClientDestroyItem request)
    {
        const pos = itemPos(request.bag, request.slot);
        if (isEquipmentPos(pos) || isBagPos(pos))
            if (const result = me.inventory.canUnequip(pos, No.swap))
                return sendEquipError(result, me.inventory[pos]);
        auto item = me.inventory[request.bag, request.slot];
        if (item is null)
            return sendEquipError(InventoryResult.itemNotFound);
        if (item.proto.flags & itemFlagNoUserDestroy)
            return sendEquipError(InventoryResult.cantDropSoulbound);
        if (request.count)
        {
            uint count = request.count;
            me.inventory.destroyCount(item, count);
        }
        else
            me.inventory.destroy(request.bag, request.slot);
        me.flushInventory();
    }

    /// An item dropped onto a bag.
    @Handles(Opcode.CMSG_AUTOSTORE_BAG_ITEM, WorldState.inWorld)
    void handleAutoStoreBagItem(const ClientAutoStoreBagItem request)
    {
        auto item = me.inventory[request.srcBag, request.srcSlot];
        if (item is null)
            return;
        if (!me.inventory.isValidPos(request.dstBag, nullSlot, No.explicitPos))
            return sendEquipError(InventoryResult.itemDoesntGoToSlot);
        const src = item.pos;
        if (isEquipmentPos(src) || isBagPos(src))
            if (const result = me.inventory.canUnequip(src, isBagPos(src) ? No.swap : Yes.swap))
                return sendEquipError(result, item);
        ItemPosCount[] dest;
        ubyte bagSlot;
        if (const result = me.inventory.canStore(request.dstBag, nullSlot, dest, item, No.swap, bagSlot))
            return sendEquipError(result, item, null, bagSlot);
        if (dest.length == 1 && dest[0].pos == src) // already there
            return sendEquipError(InventoryResult.none, item);
        me.inventory.remove(request.srcBag, request.srcSlot);
        me.inventory.store(dest, item);
        me.flushInventory();
    }

    static if (isWotlk)
    {
        /// 3.3.5a: the equipment manager's list, at login (`SMSG_EQUIPMENT_SET_LIST`).
        package(dmangos.world) void sendEquipmentSets()
        {
            import dmangos.protocol.item : EquipmentSetEntry, equipmentSetList;

            EquipmentSetEntry[] sets;
            foreach (ref record; env.worldDatabase.loadEquipmentSets(me.state.lowGuid))
                sets ~= EquipmentSetEntry(equipmentSetGuid(record.index), record.index, record.name, record.icon,
                    record.items);
            me.send(equipmentSetList(sets));
        }

        /// A set's guid: the character's and its index (never 0 or 1, which the client keeps for "none" and "left").
        private ulong equipmentSetGuid(uint index)
        {
            return ulong(me.state.lowGuid) << 32 | (index + 1);
        }

        /// 3.3.5a: a set saved, new or changed: kept at its index, its guid sent back (TrinityCore 3.3.5
        /// `HandleEquipmentSetSave`: ten sets, a name; the cores' checks).
        @Handles(Opcode.CMSG_EQUIPMENT_SET_SAVE, WorldState.inWorld)
        void handleEquipmentSetSave(const ClientEquipmentSetSave request)
        {
            import dmangos.world.character.store : EquipmentSetRecord;

            enum uint maxSets = 10;
            const set = request.set;
            if (set.index >= maxSets || !set.name.length || set.name.length > 64 || set.icon.length > 128)
                return;
            if (set.guid && set.guid != equipmentSetGuid(set.index))
                return; // (another's, or one moved: the client keeps a set at its index)
            EquipmentSetRecord record;
            record.index = set.index;
            record.name = set.name;
            record.icon = set.icon;
            foreach (slot, guid; set.items)
            {
                // Only what is worn there, or a slot left as it is (the client saves what it wears)
                const worn = me.state.inventory.equipped(cast(ubyte) slot);
                record.items[slot] = guid == 1 ? 1 : worn !is null && worn.fullGuid == guid ? guid : 0;
            }
            env.worldDatabase.saveEquipmentSet(me.state.lowGuid, record);
            me.send(ServerEquipmentSetSaved(set.index, equipmentSetGuid(set.index)));
        }

        /// 3.3.5a: a set deleted.
        @Handles(Opcode.CMSG_DELETEEQUIPMENT_SET, WorldState.inWorld)
        void handleEquipmentSetDelete(const ClientEquipmentSetDelete request)
        {
            const index = cast(uint)(request.guid & 0xFFFF_FFFF) - 1;
            if (request.guid >> 32 != me.state.lowGuid || index >= 10)
                return;
            env.worldDatabase.deleteEquipmentSet(me.state.lowGuid, index);
        }

        /**
         * 3.3.5a: a set put on: each slot's item worn there (from wherever it is carried; the swaps check combat and
         * the slot as a drag would), a slot named empty taken off into the bags, a slot left out kept. The reply ends
         * the client's wait: 0, or 4 when the bags had no room (`Packet_SMSG_EQUIPMENT_SET_USE_RESULT`; TrinityCore
         * 3.3.5 `HandleEquipmentSetUse`).
         */
        @Handles(Opcode.CMSG_EQUIPMENT_SET_USE, WorldState.inWorld)
        void handleEquipmentSetUse(const ClientEquipmentSetUse request)
        {
            enum ubyte bagsFull = 4;
            ubyte result;
            foreach (ubyte slot; 0 .. 19)
            {
                const guid = request.items[slot];
                if (guid == 1 || !guid)
                    continue;
                auto item = me.inventory.byGuid(guid);
                const dst = itemPos(inventorySlotBag0, slot);
                if (item is null || item.pos == dst)
                    continue;
                const error = me.inventory.swap(item.pos, dst);
                if (error.result != InventoryResult.ok)
                    sendEquipError(error);
            }
            foreach (ubyte slot; 0 .. 19)
            {
                if (request.items[slot])
                    continue;
                auto worn = me.inventory.equipped(slot);
                if (worn is null)
                    continue;
                ItemPosCount[] dest;
                ubyte bagSlot;
                if (me.inventory.canUnequip(worn.pos, Yes.swap) != InventoryResult.ok
                    || me.inventory.canStore(nullBag, nullSlot, dest, worn, No.swap, bagSlot) != InventoryResult.ok)
                {
                    result = bagsFull;
                    continue;
                }
                me.inventory.remove(inventorySlotBag0, slot);
                me.inventory.store(dest, worn);
            }
            me.flushInventory();
            me.send(ServerEquipmentSetUseResult(result));
        }
    }

    /// Right-clicking a carried item at the bank.
    @Handles(Opcode.CMSG_AUTOBANK_ITEM, WorldState.inWorld)
    void handleAutoBankItem(const ClientItemPos request)
    {
        auto item = me.inventory[request.bag, request.slot];
        if (item is null)
            return;
        ItemPosCount[] dest;
        ubyte bagSlot;
        if (const result = me.inventory.canBank(nullBag, nullSlot, dest, item, No.swap, bagSlot))
            return sendEquipError(result, item, null, bagSlot);
        if (dest.length == 1 && dest[0].pos == item.pos)
            return sendEquipError(InventoryResult.none, item);
        me.inventory.remove(request.bag, request.slot);
        me.inventory.store(dest, item);
        me.flushInventory();
    }

    /// Right-clicking a banked item, or a carried one.
    @Handles(Opcode.CMSG_AUTOSTORE_BANK_ITEM, WorldState.inWorld)
    void handleAutoStoreBankItem(const ClientItemPos request)
    {
        auto item = me.inventory[request.bag, request.slot];
        if (item is null)
            return;
        ItemPosCount[] dest;
        ubyte bagSlot;
        const result = isBankPos(request.bag, request.slot)
            ? me.inventory.canStore(nullBag, nullSlot, dest, item, No.swap, bagSlot)
            : me.inventory.canBank(nullBag, nullSlot, dest, item, No.swap, bagSlot);
        if (result != InventoryResult.ok)
            return sendEquipError(result, item, null, bagSlot);
        me.inventory.remove(request.bag, request.slot);
        me.inventory.store(dest, item);
        me.flushInventory();
    }

    /// Sets the ammo the character shoots (0: none).
    @Handles(Opcode.CMSG_SET_AMMO, WorldState.inWorld)
    void handleSetAmmo(const ClientSetAmmo request)
    {
        if (!me.state.alive)
            return sendEquipError(InventoryResult.youAreDead);
        if (request.item == 0)
            me.state.values.set!PLAYER_AMMO_ID(0u);
        else
        {
            if (me.state.values[PLAYER_AMMO_ID] == request.item)
                return;
            if (const result = me.inventory.canUseAmmo(request.item))
                return sendEquipError(EquipError(result, null, null, 0, request.item));
            me.state.values.set!PLAYER_AMMO_ID(request.item);
        }
        me.state.refreshEquipmentStats(env.worldData); // the ammunition's damage in the ranged damage
        me.flushPlayerChanges();
    }

    /// Buys the next bank bag slot.
    @Handles(Opcode.CMSG_BUY_BANK_SLOT, WorldState.inWorld)
    void handleBuyBankSlot(const ClientNpcGuid request)
    {
        // The banker must be near. No GM command opens the bank from afar, so the player's own guid is not accepted.
        if (npcs.interactable(request.guid, NpcFlag.banker) is null)
            return;
        const slot = me.inventory.bankBagSlots + 1;
        if (slot > bankBagSlotEnd - bankBagSlotStart)
            return;
        const price = env.clientData.bankBagSlotPrices.lookup(slot);
        if (price is null)
            return me.send(ServerBuyBankSlotResult(bankSlotFailedTooMany));
        if (!me.state.canAfford(Copper(price.price)))
            return me.send(ServerBuyBankSlotResult(bankSlotInsufficientFunds));
        me.inventory.bankBagSlots = cast(ubyte) slot;
        me.state.pay(Copper(price.price));
        me.flushInventory(Yes.moneyChanged);
    }

    // -----------------------------------------------------------------------
    // Vendors
    // -----------------------------------------------------------------------

    /// Sells an item, or `count` of its stack, to a vendor; it waits in a buyback slot.
    @Handles(Opcode.CMSG_SELL_ITEM, WorldState.inWorld)
    void handleSellItem(const ClientSellItem request)
    {
        if (request.item == 0)
            return;
        auto vendor = npcs.interactable(request.vendor, NpcFlag.vendor);
        if (vendor is null)
            return sendSellError(SellResult.cantFindVendor, null, request.item);
        auto item = me.inventory.byGuid(request.item);
        if (item is null)
            return;
        if (item.owner != me.state.guid)
            return sendSellError(SellResult.youDontOwnThatItem, vendor, request.item);
        if (item.isBag && !item.isEmpty) // dragged onto the vendor's list
            return sendSellError(SellResult.onlyEmptyBag, vendor, request.item);
        uint count = request.count;
        if (count == 0) // "sell all"
            count = item.count;
        else if (count > item.count)
            return sendSellError(SellResult.cantSellItem, vendor, request.item);
        if (item.proto.details.sellPrice == 0)
            return sendSellError(SellResult.cantSellItem, vendor, request.item);

        const money = item.sellPrice(baseRepairCost(item, env.clientData)) * count;
        if (count < item.count)
        {
            auto sold = me.inventory.cloneOf(item, count);
            if (sold is null)
            {
                error!"could not copy item %s to sell %s of them"(item.entry, count);
                return sendSellError(SellResult.cantSellItem, vendor, request.item);
            }
            item.count = item.count - count;
            me.inventory.setState(item, ItemState.changed);
            me.inventory.addToBuyback(sold, money, me.secondsInWorld);
        }
        else
        {
            me.inventory.remove(item.bagSlot, item.slot);
            me.inventory.addToBuyback(item, money, me.secondsInWorld);
        }
        me.state.receive(Copper(money));
        me.flushInventory(Yes.moneyChanged);
    }

    /// Buys back an item sold.
    @Handles(Opcode.CMSG_BUYBACK_ITEM, WorldState.inWorld)
    void handleBuybackItem(const ClientBuybackItem request)
    {
        auto vendor = npcs.interactable(request.vendor, NpcFlag.vendor);
        if (vendor is null)
            return sendSellError(SellResult.cantFindVendor, null, 0);
        auto item = me.inventory.buyback(request.slot);
        if (item is null)
            return sendBuyError(BuyResult.cantFindItem, vendor, 0);
        const price = Copper(me.inventory.buybackPrice(request.slot));
        if (!me.state.canAfford(price))
            return sendBuyError(BuyResult.notEnoughMoney, vendor, request.slot);
        ItemPosCount[] dest;
        ubyte bagSlot;
        if (const result = me.inventory.canStore(nullBag, nullSlot, dest, item, No.swap, bagSlot))
            return sendEquipError(result, item, null, bagSlot);
        me.state.pay(price);
        me.inventory.removeFromBuyback(request.slot, destroy: false);
        me.inventory.store(dest, item);
        me.flushInventory(Yes.moneyChanged);
    }

    /// Buys into the first place that holds it.
    @Handles(Opcode.CMSG_BUY_ITEM, WorldState.inWorld)
    void handleBuyItem(const ClientBuyItem request)
    {
        buyFromVendor(request.vendor, request.item, cast(ubyte)(request.count > 255 ? 255 : request.count), nullBag,
            nullSlot); // (3.3.5a's count is 32 bits; a vendor sells a stack of 255 at most)
    }

    /// Buys an item dragged from the vendor into a slot.
    @Handles(Opcode.CMSG_BUY_ITEM_IN_SLOT, WorldState.inWorld)
    void handleBuyItemInSlot(const ClientBuyItemInSlot request)
    {
        ubyte bag = nullBag; // an unknown bag guid
        if (request.bag == me.state.guid)
            bag = inventorySlotBag0;
        else
            foreach (ubyte i; inventorySlotBagStart .. inventorySlotBagEnd)
                if (const container = me.inventory[inventorySlotBag0, i])
                    if (container.fullGuid == request.bag)
                    {
                        bag = i;
                        break;
                    }
        if (bag == nullBag)
            return;
        buyFromVendor(request.vendor, request.item, cast(ubyte)(request.count > 255 ? 255 : request.count), bag,
            request.slot);
    }

    /// Limited stock reserved on the node simulating a vendor this node serves through a stand-in.
    static struct StockReservation
    {
        bool held;
        ushort owner;      /// the node simulating the vendor
        uint map;
        uint maxCount;     /// the item's limit, and how many were reserved: what goes back if unused
        uint count;
        uint left;         /// what the vendor has left
    }

    /// 2.4.3: why the player cannot pay `cost` for `count` (`InventoryResult.ok`: it can).
    private InventoryResult extendedCostRefusal(const ref ItemExtendedCostEntry cost,
        uint count, ubyte inventoryType)
    {
        if (cost.honor * count > honor.honorCurrency)
            return InventoryResult.notEnoughHonorPoints;
        if (cost.arenaPoints * count > honor.arenaCurrency)
            return InventoryResult.notEnoughArenaPoints;
        foreach (k; 0 .. 5)
            if (cost.items[k] && me.state.inventory.count(cost.items[k]) < cost.counts[k] * count)
                return InventoryResult.vendorMissingTurnins;
        static if (isWotlk) // (3.3.5a: the teams of its bracket and above)
            const fromSlot = cost.arenaSlot;
        else
            const fromSlot = 0;
        // (Burning Crusade Classic's rating by slot: `classic_changes.arena_rating_by_slot`)
        const rating = cost.arenaPoints ? env.settings.classicChanges.arenaRatingFor(inventoryType, cost.personalRating)
            : cost.personalRating;
        if (rating && bestPersonalRating(fromSlot) < rating)
            return InventoryResult.personalArenaRatingTooLow;
        return InventoryResult.ok;
    }

    /// 2.4.3: the player's highest personal rating in its arena teams (an extended cost's "personal rating"),
    /// from its team fields.
    private uint bestPersonalRating(uint fromSlot = 0)
    {
        static if (isTbc)
        {
            import dmangos.protocol.updatefields : PLAYER_FIELD_ARENA_TEAM_INFO_1_1;
            import dmangos.world.social.arenateam : ArenaTeamInfo, arenaTeamInfoFields;

            uint best;
            foreach (slot; fromSlot .. 3)
                if (me.state.values.get!PLAYER_FIELD_ARENA_TEAM_INFO_1_1(slot * arenaTeamInfoFields + ArenaTeamInfo.id))
                {
                    const rating = me.state.values.get!PLAYER_FIELD_ARENA_TEAM_INFO_1_1(
                        slot * arenaTeamInfoFields + ArenaTeamInfo.personalRating);
                    if (rating > best)
                        best = rating;
                }
            return best;
        }
        else
            return 0;
    }

    /// 2.4.3: `cost` paid for `count`: the honor, the arena points and the items taken.
    private void payExtendedCost(const ref ItemExtendedCostEntry cost, uint count)
    {
        if (cost.honor)
            honor.modifyHonorCurrency(-cast(int)(cost.honor * count));
        if (cost.arenaPoints)
            honor.modifyArenaCurrency(-cast(int)(cost.arenaPoints * count));
        foreach (k; 0 .. 5)
            if (cost.items[k])
                me.state.inventory.destroyCount(cost.items[k], cost.counts[k] * count, true);
        honor.update();
    }

    /**
     * Buys `count` times the item's buy count, into `bag` and `slot` if given.
     * A limited item of a vendor another node simulates is reserved there first, and the purchase goes
     * on when the answer comes (`reserved`); stock it reserved but did not use goes back.
     */
    void buyFromVendor(ulong vendorGuid, uint entry, ubyte count, ubyte bag, ubyte slot,
        StockReservation reserved = StockReservation.init)
    {
        import dmangos.world.creatures.creature : NpcStandIn;

        bool used;
        scope (exit)
            if (reserved.held && !used && cluster.releaseStock !is null)
                cluster.releaseStock(reserved.owner, reserved.map, vendorGuid, entry, reserved.maxCount, reserved.count);
        if (count < 1)
            count = 1;
        if (me.state is null || !me.state.alive)
            return;
        const proto = entry in env.worldData.items;
        if (proto is null)
            return sendBuyError(BuyResult.cantFindItem, null, 0);
        auto vendor = npcs.interactable(vendorGuid, NpcFlag.vendor);
        if (vendor is null)
            return sendBuyError(BuyResult.distanceTooFar, null, 0);
        const wares = npcs.vendorItems(vendor);
        if (wares.length == 0)
            return sendBuyError(BuyResult.cantFindItem, vendor, 0);
        const vendorSlot = wares.countUntil!(ware => ware.item == entry);
        if (vendorSlot < 0)
            return sendBuyError(BuyResult.cantFindItem, vendor, 0);
        const ware = wares[vendorSlot];
        if (!npcs.canSeeVendorItem(vendor, ware, *proto))
            return sendBuyError(BuyResult.cantFindItem, vendor, vendorSlot);
        // 2.4.3's extended cost: honor, arena points, items, a personal rating, for each one bought
        // (CMaNGOS-tbc `BuyItemFromVendor`); no arena teams yet, so a rating asked is not met.
        const extended = ware.extendedCost ? env.clientData.itemExtendedCosts.lookup(ware.extendedCost) : null;
        if (ware.extendedCost && extended is null)
            return sendBuyError(BuyResult.cantFindItem, vendor, vendorSlot);
        if (extended !is null)
            if (const refused = extendedCostRefusal(*extended, count, proto.inventoryType))
                return sendEquipError(refused);

        const totalCount = proto.buyCount * count;
        const now = env.unixTime;
        auto standIn = cast(NpcStandIn) vendor;
        if (ware.maxCount != 0 && standIn !is null && cluster.reserveStock !is null && !reserved.held)
        {
            // The stock is the creature's node's to count: ask it, and buy when it answers.
            auto reservation = StockReservation(true, standIn.owner, me.state.mapId, ware.maxCount, totalCount);
            cluster.reserveStock(reservation.owner, reservation.map, vendorGuid, entry, ware.maxCount, ware.incrTime,
                proto.buyCount, totalCount, (bool ok, uint left) {
                    if (!ok)
                    {
                        if (me.state !is null)
                            sendBuyError(BuyResult.itemAlreadySold, null, 0);
                        return;
                    }
                    reservation.left = left;
                    buyFromVendor(vendorGuid, entry, count, bag, slot, reservation);
                });
            return;
        }
        if (ware.maxCount != 0 && !reserved.held
            && vendor.vendorItemCount(entry, ware.maxCount, ware.incrTime, proto.buyCount, now) < totalCount)
            return sendBuyError(BuyResult.itemAlreadySold, vendor, vendorSlot);
        // The reputation it needs, and the honor rank (the highest reached, and the level too).
        if (proto.requiredReputationFaction && me.state.reputation !is null
            && me.state.reputation.rankWith(proto.requiredReputationFaction) < proto.requiredReputationRank)
            return sendBuyError(BuyResult.reputationRequired, vendor, vendorSlot);
        if (proto.requiredHonorRank && (me.state.highestHonorRank < proto.requiredHonorRank
            || me.state.level < proto.requiredLevel))
            return sendBuyError(BuyResult.rankRequired, vendor, vendorSlot);
        import std.math : floor;

        const price = Copper(cast(uint) floor(proto.details.buyPrice * count * reputations.buyPriceDiscount(vendor.npcValues.factionTemplate)));
        if (!me.state.canAfford(price))
            return sendBuyError(BuyResult.notEnoughMoney, vendor, vendorSlot);

        Item item;
        if ((bag == nullBag && slot == nullSlot) || isInventoryPos(bag, slot))
        {
            ItemPosCount[] dest;
            if (const result = me.inventory.canStoreNew(bag, slot, dest, entry, totalCount))
                return sendEquipError(EquipError(result, null, null, 0, entry));
            me.state.pay(price);
            item = me.inventory.storeNew(dest, entry);
        }
        else if (isEquipmentPos(bag, slot))
        {
            if (totalCount != 1)
                return sendEquipError(InventoryResult.itemCantBeEquipped);
            ushort dest;
            if (const result = me.inventory.canEquipNew(slot, dest, entry, No.swap))
                return sendEquipError(EquipError(result, null, null, 0, entry));
            me.state.pay(price);
            item = me.inventory.equipNew(dest, entry);
            if (item !is null)
                me.inventory.autoUnequipOffhand();
        }
        else
            return sendEquipError(InventoryResult.itemDoesntGoToSlot);
        if (item is null)
            return me.flushInventory(Yes.moneyChanged);

        used = true;
        if (extended !is null)
        {
            payExtendedCost(*extended, count);
            static if (isWotlk)
                recordRefund(item, price, ware.extendedCost);
        }
        const left = reserved.held ? reserved.left
            : vendor.takeVendorItems(entry, ware.maxCount, ware.incrTime, proto.buyCount, totalCount, now);
        me.send(ServerBuyItem(vendor.guid, cast(uint) vendorSlot + 1, ware.maxCount > 0 ? left : uint.max, totalCount));
        sendNewItem(item, totalCount, Yes.received, No.created);
        boughtItem(entry);
        scope (exit)
            boughtItem(0);
        me.flushInventory(Yes.moneyChanged);
    }

    // -----------------------------------------------------------------------
    // 3.3.5a: refunds (patch 3.2.0: an item bought for honor, arena points or tokens goes back for its price within
    // two hours of play). Its purchase is kept in `dmangos_item_refund`; the item carries the refundable flag. The
    // rules are TrinityCore 3.3.5's (`Player::RefundItem`): the cores' estimate.
    // -----------------------------------------------------------------------

    static if (isWotlk)
    {
        private enum uint itemFlagPurchaseRecord = 0x1000, itemFieldFlagRefundable = 0x1000;
        private enum uint refundSeconds = 2 * 3600;

        /// One item bought for an extended cost, with the purchase-record flag, not stacking: refundable.
        private void recordRefund(Item item, Copper price, uint extendedCost)
        {
            import dmangos.protocol.updatefields : ITEM_FIELD_FLAGS;

            if (!(item.proto.flags & itemFlagPurchaseRecord) || item.proto.stackable != 1)
                return;
            item.values.set!ITEM_FIELD_FLAGS(item.values[ITEM_FIELD_FLAGS] | itemFieldFlagRefundable);
            me.state.inventory.setState(item, ItemState.changed);
            env.worldDatabase.saveItemRefund(me.state.lowGuid, item.guid, price.amount, extendedCost, playedNow());
        }

        private uint playedNow()
        {
            return me.state.progress(me.secondsInWorld()).totalTime;
        }

        /// Its purchase, if it is still refundable to this player; else its flag goes (expired, or traded).
        private bool refundOf(Item item, out ItemRefundRecord record,
            out imported!"dmangos.protocol.item".RefundPrice price)
        {
            import dmangos.protocol.updatefields : ITEM_FIELD_FLAGS;

            if (!(item.values[ITEM_FIELD_FLAGS] & itemFieldFlagRefundable))
                return false;
            record = env.worldDatabase.loadItemRefund(item.guid);
            const cost = env.clientData.itemExtendedCosts.lookup(record.extendedCost);
            const played = playedNow() > record.playedAtPurchase ? playedNow() - record.playedAtPurchase : 0;
            if (record.player != me.state.lowGuid || cost is null || played > refundSeconds)
            {
                item.values.set!ITEM_FIELD_FLAGS(item.values[ITEM_FIELD_FLAGS] & ~itemFieldFlagRefundable);
                me.state.inventory.setState(item, ItemState.changed);
                env.worldDatabase.deleteItemRefund(me.state.lowGuid, item.guid);
                me.flushInventory();
                return false;
            }
            price = imported!"dmangos.protocol.item".RefundPrice(record.money, cost.honor, cost.arenaPoints);
            foreach (k; 0 .. 5)
            {
                price.items[2 * k] = cost.items[k];
                price.items[2 * k + 1] = cost.counts[k];
            }
            return true;
        }

        /// What a refundable item was bought for (its tooltip, the refund dialog).
        @Handles(Opcode.CMSG_ITEM_REFUND_INFO, WorldState.inWorld)
        void handleItemRefundInfo(const ClientGuid request)
        {
            ItemRefundRecord record;
            imported!"dmangos.protocol.item".RefundPrice price;
            if (auto item = me.state.inventory.byGuid(request.guid))
                if (refundOf(item, record, price))
                    me.send(ServerItemRefundInfo(item.fullGuid, price, 0,
                        playedNow() - record.playedAtPurchase));
        }

        /// The item given back for its price: its money, honor, arena points and items, if they fit.
        @Handles(Opcode.CMSG_ITEM_REFUND, WorldState.inWorld)
        void handleItemRefund(const ClientGuid request)
        {
            import dmangos.protocol.item : RefundPrice, ServerItemRefunded, ServerItemRefundRefused;

            ItemRefundRecord record;
            RefundPrice price;
            auto item = me.state.inventory.byGuid(request.guid);
            if (item is null || !refundOf(item, record, price))
                return;
            foreach (k; 0 .. 5)
                if (price.items[2 * k] && price.items[2 * k + 1])
                {
                    ItemPosCount[] dest;
                    if (me.inventory.canStoreNew(nullBag, nullSlot, dest, price.items[2 * k], price.items[2 * k + 1]))
                        return me.send(ServerItemRefundRefused(item.fullGuid));
                }
            me.send(ServerItemRefunded(item.fullGuid, 0, price));
            env.worldDatabase.deleteItemRefund(me.state.lowGuid, item.guid);
            me.inventory.destroy(item.bagSlot, item.slot);
            foreach (k; 0 .. 5)
                if (price.items[2 * k] && price.items[2 * k + 1])
                {
                    ItemPosCount[] dest;
                    if (me.inventory.canStoreNew(nullBag, nullSlot, dest, price.items[2 * k], price.items[2 * k + 1]) == 0)
                        if (auto back = me.inventory.storeNew(dest, price.items[2 * k]))
                            sendNewItem(back, price.items[2 * k + 1], Yes.received, No.created);
                }
            me.state.receive(Copper(price.money));
            if (price.honor)
                honor.modifyHonorCurrency(price.honor);
            if (price.arenaPoints)
                honor.modifyArenaCurrency(price.arenaPoints);
            honor.update();
            me.flushInventory(Yes.moneyChanged);
        }
    }

    // -----------------------------------------------------------------------
    // Repairs
    // -----------------------------------------------------------------------

    /// Repairs one item, or everything carried and worn.
    @Handles(Opcode.CMSG_REPAIR_ITEM, WorldState.inWorld)
    void handleRepairItem(const ClientRepairItem request)
    {
        auto npc = npcs.interactable(request.npc, NpcFlag.repair);
        if (npc is null)
            return;
        const discount = reputations.repairDiscount(npc.npcValues.factionTemplate);
        static if (isTbc) // 2.4.3: from the guild bank's gold
            repairFromGuild = request.guildBank != 0;
        repairedFromGuild = 0;
        if (request.item)
        {
            if (auto item = me.inventory.byGuid(request.item))
                durabilityRepair(item.pos, cost: true, discount);
        }
        else
            durabilityRepairAll(cost: true, discount);
        if (repairFromGuild)
            guildBank.repairsPaid(repairedFromGuild);
        repairFromGuild = false;
        me.flushInventory(Yes.moneyChanged);
    }

    // 2.4.3: this repair is paid from the guild bank (`CMSG_REPAIR_ITEM`'s last byte), and what it has paid so far.
    private bool repairFromGuild;
    private uint repairedFromGuild;

    /// Repairs what is worn, in the backpack, the bags themselves and what is in them.
    void durabilityRepairAll(bool cost, float discount)
    {
        foreach (ubyte i; 0 .. inventorySlotItemEnd)
            durabilityRepair(itemPos(inventorySlotBag0, i), cost, discount);
        foreach (ubyte bag; inventorySlotBagStart .. inventorySlotBagEnd)
            foreach (ubyte i; 0 .. maxBagSize)
                durabilityRepair(itemPos(bag, i), cost, discount);
    }

    /// Back to full durability, paid for if `cost` and the player has the money.
    void durabilityRepair(ushort pos, bool cost, float discount)
    {
        auto item = me.inventory[pos];
        if (item is null || (item.values[ITEM_FIELD_FLAGS] & itemDynFlagWrapped) || item.maxDurability == 0)
            return;
        const wasBroken = item.durability == 0;
        if (cost)
        {
            const price = repairCost(item, env.clientData, discount);
            if (price > 0)
            {
                if (repairFromGuild) // (CMaNGOS-tbc `Player::DurabilityRepair`)
                {
                    if (!guildBank.payRepair(cast(uint) price))
                        return;
                    repairedFromGuild += cast(uint) price;
                }
                else
                {
                    if (!me.state.canAfford(Copper(price)))
                        return;
                    me.state.pay(Copper(price));
                }
            }
        }
        item.values.set!ITEM_FIELD_DURABILITY(item.maxDurability);
        me.inventory.setState(item, ItemState.changed);
        if (isEquipmentPos(pos) && wasBroken) // a broken worn item gives its stats again
            me.inventory.equipmentChanged = true;
    }
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

version (unittest)
{
    import dmangos.bytes : ByteReader;
    import dmangos.serialization : deserialize;
    import dmangos.world.core.defines;
    import dmangos.world.character.inventory;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.protocol.opcodes;
    import dmangos.world.session.packets;
    import dmangos.world.character.player : CharacterData;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.protocol.updatefields;
    import dmangos.auth.accounts : AccountLevel;

    private T packet(T)(const(ServerPacketRead)[] packets)
    {
        auto reader = ByteReader(bodyOf(packets, T.opcode));
        return deserialize!T(reader);
    }
}

/// Buying, wearing, splitting, selling, buying back and destroying, each saved as it happens.
unittest
{
    import std.algorithm.searching : canFind;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    void setup(ref CharacterData c)
    {
        c.money = 1000;
        c.items = [ItemRecord(0, 23, 500, itemSword, 0, 0, 1, 0, "", 0, "", 0, 20)];
    }

    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.player,
        raceHuman, 0, 1, &setup);
    anduin.read();
    const innkeeper = makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn);
    const character = anduin.session.state;
    const inventory = character.inventory;
    enum ubyte bag0 = inventorySlotBag0;

    // Two lots of five jerky, 25 copper a lot.
    anduin.write(Opcode.CMSG_BUY_ITEM, ClientBuyItem(innkeeper, itemJerky, 2, 1));
    const bought = anduin.read();
    const receipt = packet!ServerBuyItem(bought);
    assert(receipt.vendorSlot == 1 && receipt.newCount == uint.max && receipt.count == 10);
    const pushed = packet!ServerItemPushResult(bought);
    assert(pushed.entry == itemJerky && pushed.count == 10 && pushed.slot == 24 && pushed.bag == bag0);
    auto jerky = inventory[bag0, 24];
    assert(jerky.count == 10 && character.money == Copper(950));
    assert(db.itemRows[jerky.guid].count == 10 && db.itemOwners[jerky.guid] == 7 && db.moneySaves[7][0] == 950);

    // The sword, right-clicked, is worn; its row follows it.
    anduin.write(Opcode.CMSG_AUTOEQUIP_ITEM, ClientItemPos(bag0, 23));
    anduin.read();
    assert(inventory.equipped(equipmentSlotMainhand).guid == 500 && inventory[bag0, 23] is null);
    assert(db.itemRows[500].slot == equipmentSlotMainhand);
    assert(character.values[visibleItemEntry + equipmentSlotMainhand * visibleItemStride] == itemSword);

    // Jerky cannot be worn on the head.
    anduin.write(Opcode.CMSG_SWAP_INV_ITEM, ClientSwapInvItem(24, equipmentSlotHead));
    const refused = packet!ServerInventoryChangeFailure(anduin.read());
    assert(refused.result == InventoryResult.itemCantBeEquipped && refused.details.length == 17);

    // Four of the ten split off to the last backpack slot.
    anduin.write(Opcode.CMSG_SPLIT_ITEM, ClientSplitItem(bag0, 24, bag0, 38, 4));
    anduin.read();
    auto four = inventory[bag0, 38];
    assert(jerky.count == 6 && four.count == 4);
    assert(db.itemRows[jerky.guid].count == 6 && db.itemRows[four.guid].count == 4 && db.itemRows[four.guid].slot == 38);

    // Sold for a copper each; its rows go until it is bought back.
    const fourGuid = four.guid;
    anduin.write(Opcode.CMSG_SELL_ITEM, ClientSellItem(innkeeper, four.fullGuid, 0));
    anduin.read();
    assert(inventory[bag0, 38] is null && inventory.buyback(buybackSlotStart).guid == fourGuid);
    assert(character.money == Copper(954) && fourGuid !in db.itemRows && db.moneySaves[7][0] == 954);
    anduin.write(Opcode.CMSG_BUYBACK_ITEM, ClientBuybackItem(innkeeper, buybackSlotStart));
    anduin.read();
    assert(character.money == Copper(950) && inventory.buyback(buybackSlotStart) is null);
    assert(jerky.count == 10 && db.itemRows[jerky.guid].count == 10, "bought back onto the stack it came from");

    // Three thrown away, then the rest.
    const jerkyGuid = jerky.guid;
    anduin.write(Opcode.CMSG_DESTROYITEM, ClientDestroyItem(bag0, 24, 3));
    anduin.read();
    assert(jerky.count == 7 && db.itemRows[jerkyGuid].count == 7);
    anduin.write(Opcode.CMSG_DESTROYITEM, ClientDestroyItem(bag0, 24, 0));
    const destroyed = anduin.read();
    assert(inventory[bag0, 24] is null && jerkyGuid !in db.itemRows);
    assert(opcodesOf(destroyed).canFind!(op => op == Opcode.SMSG_UPDATE_OBJECT
        || op == Opcode.SMSG_COMPRESSED_UPDATE_OBJECT), "one update: the slot cleared, the item forgotten");

    // Too far from the vendor, and too poor.
    anduin.write(Opcode.CMSG_BUY_ITEM, ClientBuyItem(innkeeper, itemJerky, 255, 1));
    assert(packet!ServerBuyFailed(anduin.read()).result == BuyResult.notEnoughMoney);
    anduin.write(Opcode.CMSG_BUY_ITEM, ClientBuyItem(makeGuid(HighGuid.unit, creatureWillem, 79942), itemJerky, 1, 1));
    assert(packet!ServerBuyFailed(anduin.read()).result == BuyResult.distanceTooFar);

    // The bank's bag slots have no prices in the test data: none can be bought.
    anduin.write(Opcode.CMSG_BUY_BANK_SLOT, ClientNpcGuid(makeGuid(HighGuid.unit, creatureBanker, bankerSpawn)));
    assert(packet!ServerBuyBankSlotResult(anduin.read()).result == 0);
}

/// Limited stock of a vendor another node simulates: reserved there, used, refused or given back.
unittest
{
    import dmangos.grid : cellKeyAt;
    import dmangos.world.creatures.npcdata : VendorItem;
    import dmangos.world.cluster.replication : encodeState, Replicable;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    context.worldData.npcs.vendors[creatureInnkeeper] = [VendorItem(itemJerky, 3, 600, 0, 0)]; // three lots, then sold out
    void setup(ref CharacterData c)
    {
        c.money = 60;
    }
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.player,
        raceHuman, 0, 1, &setup);
    anduin.read();

    // The innkeeper is node 2's now: this node holds a replica of it.
    const innkeeper = makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn);
    auto map = context.map(0);
    auto spawned = cast(Replicable) map.findObject(innkeeper);
    const state = encodeState(spawned, 0);
    const home = cellKeyAt(-8951, -130);
    map.release((ulong cell) => cell == home);
    map.replicaCreated(owner: 2, cell: home, guid: innkeeper, state);
    anduin.read();

    // Node 2 has two lots left: it reserves one, and the purchase goes on with what it says is left.
    struct Asked { ushort owner; uint wanted; void delegate(bool, uint) then; }
    Asked asked;
    uint[] released;
    context.cluster.reserveStock = (ushort owner, uint, ulong, uint, uint, uint, uint, uint wanted, void delegate(bool, uint) then) {
        asked = Asked(owner, wanted, then);
    };
    context.cluster.releaseStock = (ushort, uint, ulong, uint, uint, uint count) { released ~= count; };
    anduin.write(Opcode.CMSG_LIST_INVENTORY, ClientNpcGuid(innkeeper));
    assert(!anduin.read().length && asked.owner == 2 && asked.wanted == 0);
    auto earlierList = asked.then;
    anduin.write(Opcode.CMSG_LIST_INVENTORY, ClientNpcGuid(innkeeper));
    earlierList(true, 2);
    assert(!anduin.read().length, "an old stock reply cannot replace a later list");
    asked.then(true, 1);
    const list = packet!ServerListInventory(anduin.read());
    assert(list.items.length == 1 && list.items[0].available == 1 && !released.length);

    anduin.write(Opcode.CMSG_BUY_ITEM, ClientBuyItem(innkeeper, itemJerky, 1, 1));
    assert(anduin.read().length == 0 && asked.owner == 2 && asked.wanted == 5, "nothing until node 2 answers");
    asked.then(true, 1);
    const receipt = packet!ServerBuyItem(anduin.read());
    assert(receipt.newCount == 1 && anduin.session.state.money == Copper(35));

    // Sold out there: refused.
    anduin.write(Opcode.CMSG_BUY_ITEM, ClientBuyItem(innkeeper, itemJerky, 1, 1));
    asked.then(false, 0);
    assert(packet!ServerBuyFailed(anduin.read()).result == BuyResult.itemAlreadySold && released.length == 0);

    // Two lots reserved, but 35 copper does not pay for them (50): the reservation goes back.
    anduin.write(Opcode.CMSG_BUY_ITEM, ClientBuyItem(innkeeper, itemJerky, 2, 1));
    asked.then(true, 0);
    assert(packet!ServerBuyFailed(anduin.read()).result == BuyResult.notEnoughMoney);
    assert(released == [10], "two lots of five back to node 2");
}

/// Gift wrapping: an item wrapped in paper becomes the gift (the paper used); opened, it is itself again.
unittest
{
    import dmangos.world.character.inventory : itemDynFlagWrapped;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    import dmangos.world.data.worlddata : ItemTemplate;

    ItemTemplate paper = cast() context.worldData.items[itemJerky];
    paper.entry = 5042;
    paper.flags = 0x200;
    paper.stackable = 20;
    context.worldData.items[5042] = paper;
    ItemTemplate gift = paper;
    gift.entry = 5043;
    gift.flags = 0;
    gift.stackable = 1;
    context.worldData.items[5043] = gift;
    void setup(ref CharacterData c)
    {
        c.items = [ItemRecord(0, 23, 500, itemSword, 0, 0, 1, 0, "", 0, "", 0, 20),
            ItemRecord(0, 24, 501, 5042, 0, 0, 3, 0, "", 0, "", 0, 0)];
    }

    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.player,
        raceHuman, 0, 1, &setup);
    anduin.read();
    enum ubyte bag0 = inventorySlotBag0;
    const inventory = anduin.session.state.inventory;

    // Paper cannot wrap itself.
    anduin.write(Opcode.CMSG_WRAP_ITEM, cast(const(ubyte)[]) [bag0, ubyte(24), bag0, ubyte(24)]);
    assert(packet!ServerInventoryChangeFailure(anduin.read()).result == InventoryResult.wrappedCantBeWrapped);

    anduin.write(Opcode.CMSG_WRAP_ITEM, cast(const(ubyte)[]) [bag0, ubyte(24), bag0, ubyte(23)]);
    anduin.read();
    auto wrapped = inventory[bag0, 23];
    assert(wrapped.guid == 500 && wrapped.entry == 5043 && (wrapped.values[ITEM_FIELD_FLAGS] & itemDynFlagWrapped));
    assert(inventory[bag0, 24].count == 2, "a sheet of paper used");
    assert(db.giftRows[500] == [itemSword, 0], "what is inside, kept");

    // Wrapped, it cannot be wrapped again.
    anduin.write(Opcode.CMSG_WRAP_ITEM, cast(const(ubyte)[]) [bag0, ubyte(24), bag0, ubyte(23)]);
    assert(packet!ServerInventoryChangeFailure(anduin.read()).result == InventoryResult.wrappedCantBeWrapped);

    // Opened: the sword again.
    anduin.write(Opcode.CMSG_OPEN_ITEM, cast(const(ubyte)[]) [bag0, ubyte(23)]);
    anduin.read();
    assert(inventory[bag0, 23].entry == itemSword && !inventory[bag0, 23].values.get!ITEM_FIELD_GIFTCREATOR);
    assert(500 !in db.giftRows && db.itemRows[500].entry == itemSword);
}
