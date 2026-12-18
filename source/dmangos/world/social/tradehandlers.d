/**
 * Trading between two players.
 *
 * One player opens a trade with another of its faction within 11 yards; the other's client asks
 * it to begin, and both see the window. Each puts up to six items and some money on its side;
 * any change takes back both sides' acceptance. When both accept, the trade goes through if both
 * can pay and carry what they get: the items change hands (saved as their giver's rows gone and
 * their taker's new), so does the money, and both are saved.
 *
 * The seventh, "will not be traded" slot holds an item its owner keeps, for the other to enchant: a spell cast at it
 * (`TARGET_FLAG_TRADE_ITEM`, the slot's number for its guid) is not cast then but remembered for its side (`TradeData::
 * SetSpell`: both acceptances taken back, both windows showing it), and cast when the trade goes through, at once and
 * paying its costs (`TRIGGERED_FORCE_COSTS`), on the other's item, which stays with its owner. Changing that item
 * forgets the other's spell; a spell whose item (or the scroll it is cast from) is gone, or that cannot be cast as
 * the trade completes, is forgotten and the trade waits (`WorldSession::HandleAcceptTradeOpcode`).
 */
module dmangos.world.social.tradehandlers;

import std.typecons : Flag, No, Yes;
import dmangos.world.social.chatstyle : redSystemLine;

import dmangos.protocol.packet : ClientGuid;

import dmangos.protocol.trade : ClientAcceptTrade, ClientClearTradeItem, ClientSetTradeGold, ClientSetTradeItem;

import dmangos.world.core.money : Copper;
import dmangos.clientversion : isTbc, isWotlk;
import dmangos.protocol.item : enchantmentLog;
import dmangos.protocol.trade : tradeStatus;
import dmangos.world.character.enchantments : EnchantmentSlot;
import dmangos.world.spells : SpellInfo;
public import dmangos.protocol.trade : TradeStatus;

/// Trade slots: seven, of which six change hands (the last is "will not be traded").
enum uint tradeSlotCount = 7, tradeSlotTradedCount = 6;

/// How far apart two players may trade, in yards.
enum float tradeDistance = 11.11f;

/// One side of a trade.
final class TradeSide
{
    ulong trader;           /// the other player
    ulong[tradeSlotCount] items; /// the items put up, by their full guid; 0 empty
    uint money;
    bool accepted;
    uint spell;             /// cast at the other's "will not be traded" item when the trade goes through; 0: none
    ulong spellItem;        /// ... from this item of the caster's (a scroll); 0: none
    uint spellItemEntry;    /// ... its entry
    uint changesAsked = 1;  /// how often its client asked to change it, as that client counts
    uint offerVersion = 1;  /// how often it changed: the other side accepts the offer of this number only
}

/// See the module documentation.
final class Trading
{
    import dmangos.world.character.itemuse : ItemUse;
    import dmangos.world.combat.combathandlers : Melee;
    import dmangos.world.spells.spellhandlers : Spells;
    import dmangos.world.character.taxihandlers : Taxi;
    import dmangos.world.character.roles : peer, PlayerSelf;
    import dmangos.world.character : Character, PlayerDirectory;
    import dmangos.world.session : Handles, WorldState;

    import dmangos.world.core.worldenvironment : WorldEnvironment;

    private PlayerSelf me;
    private Character character; // the whole player, for what takes it
    // The player's other parts it calls (`handPeers`).
    @peer private
    {
        ItemUse itemUse;
        Melee melee;
        Spells spells;
        Taxi taxi;
    }

    private WorldEnvironment env;

    private PlayerDirectory players;

    private uint delegate() nextItemGuid;
    private void delegate() settlementUncertain;

    ///
    this(Character me, WorldEnvironment env, PlayerDirectory players, uint delegate() nextItemGuid,
        void delegate() settlementUncertain)
    {
        this.me = me;
        this.character = me;
        this.env = env;
        this.players = players;
        this.nextItemGuid = nextItemGuid;
        this.settlementUncertain = settlementUncertain;
    }

    import dmangos.world.core.money : Copper;
    import dmangos.bytes : ByteReader, ByteWriter;
    import dmangos.log : info;
    import dmangos.world.data.clientdata : Team;
    import dmangos.world.core.defines : UnitFlags;
    import dmangos.world.core.defines : inventorySlotBag0, inventorySlotBagEnd, inventorySlotBagStart,
        inventorySlotItemEnd, inventorySlotItemStart, nullBag, nullSlot;
    import dmangos.world.character.inventory : Inventory, InventoryResult, Item, ItemPosCount, ItemRecord, ItemState;
    import dmangos.world.data.database : InventorySettlement;
    import dmangos.protocol.opcodes;
    import dmangos.world.character.player : DeathState;
    import dmangos.world.social.tradehandlers;
    import dmangos.protocol.updatefields;

package(dmangos.world):
    TradeSide tradeSide; // this player's side of the trade under way; null if none

    /// The other side's session, while trading.
    Trading tradePartner()
    {
        if (tradeSide is null)
            return null;
        auto other = players.onlinePlayer(tradeSide.trader);
        return other is null || other.trading.tradeSide is null || other.state is null ? null : other.trading;
    }

    /// Sends `SMSG_TRADE_STATUS`.
    void sendTradeStatus(TradeStatus status, ulong trader = 0, uint result = 0, bool targetResult = false)
    {
        me.deliver(tradeStatus(status, trader, result, targetResult));
    }

    /// The item at `guid` in this player's inventory; null if it is not there.
    package(dmangos.world) Item itemByGuid(ulong guid)
    {
        if (guid == 0)
            return null;
        foreach (ubyte slot; 0 .. inventorySlotItemEnd)
            if (auto item = me.state.inventory[inventorySlotBag0, slot])
            {
                if (item.fullGuid == guid)
                    return item;
                if (item.isBag && slot >= inventorySlotBagStart && slot < inventorySlotBagEnd)
                    foreach (ubyte i; 0 .. cast(ubyte) item.contents.length)
                        if (auto inner = me.state.inventory[slot, i])
                            if (inner.fullGuid == guid)
                                return inner;
            }
        return null;
    }

    /// Whether an item may be traded: not bound (unless `bindingAllowed`: mail of an account-bound item to one's own
    /// characters), not an equipped or non-empty bag, not worn.
    package bool canBeTraded(const Item item, bool bindingAllowed = false)
    {
        return canBeTradedTo(cast(Item) item, 0, bindingAllowed);
    }

    /// ditto, in the trade window to `to` (raid loot trading: `Item.lootTradeOpen`)
    package bool canBeTradedTo(Item item, ulong to, bool bindingAllowed = false)
    {
        if (item.bound && !bindingAllowed && !(to && item.lootTradeOpen(to, env.unixTime)))
            return false;
        if (item.isBag && (item.bagSlot == inventorySlotBag0 && item.slot < inventorySlotItemStart || !item.isEmpty))
            return false;
        return !(item.bagSlot == inventorySlotBag0 && item.slot < inventorySlotBagEnd);
    }

    /// One side of the window (`traderSide`: the other's), for this player's client.
    void sendUpdateTrade(bool traderSide)
    {
        auto partner = tradePartner();
        if (partner is null)
            return;
        auto side = traderSide ? partner.tradeSide : tradeSide;
        auto owner = traderSide ? partner : this;
        import dmangos.protocol.trade : TradeItemShown, tradeStatusExtended;

        TradeItemShown[tradeSlotCount] shown;
        foreach (ubyte i; 0 .. tradeSlotCount)
            if (auto item = owner.itemByGuid(side.items[i]))
            {
                enum uint wrappedFlag = 0x8; // ITEM_FLAG_WRAPPED
                shown[i] = TradeItemShown(item.entry, item.proto.displayId, item.count,
                    item.values.get!ITEM_FIELD_GIFTCREATOR, item.values.get!ITEM_FIELD_ENCHANTMENT(0),
                    item.values.get!ITEM_FIELD_CREATOR, cast(uint) item.values.get!ITEM_FIELD_SPELL_CHARGES(0),
                    item.values[ITEM_FIELD_RANDOM_PROPERTIES_ID], item.proto.details.lockId, item.maxDurability,
                    item.durability);
                shown[i].wrapped = item.values.hasAnyFlag!ITEM_FIELD_FLAGS(wrappedFlag);
                shown[i].suffixFactor = cast(uint) item.values.get!ITEM_FIELD_PROPERTY_SEED;
                static if (isTbc)
                    foreach (g; 0 .. 3)
                        shown[i].gems[g] = item.enchantment(
                            EnchantmentSlot.socket0 + g);
            }
        // the spell to be cast on the non-traded slot's item
        me.deliver(tradeStatusExtended(traderSide, side.changesAsked, side.offerVersion, side.money, side.spell,
            shown[]));
    }

    /// Both sides' acceptance taken back: something of this side's changed, so both look again.
    void tradeChanged()
    {
        tradeSide.offerVersion++;
        auto partner = tradePartner();
        if (partner is null)
            return;
        foreach (side; [this, partner])
            if (side.tradeSide.accepted)
            {
                side.tradeSide.accepted = false;
                side.sendTradeStatus(TradeStatus.backToTrade);
            }
        partner.sendUpdateTrade(traderSide: true);
    }

    /// The trade ends, the other told (and this player if `tellMe`).
    package(dmangos.world) void cancelTrade(Flag!"tellMe" tellMe, TradeStatus status = TradeStatus.tradeCanceled)
    {
        if (tradeSide is null)
            return;
        if (auto partner = tradePartner())
        {
            partner.sendTradeStatus(status);
            partner.tradeSide = null;
        }
        if (tellMe)
            sendTradeStatus(status);
        tradeSide = null;
    }

    /// This player moved: a trade with one no longer in reach is cancelled for both.
    package(dmangos.world) void cancelTradeOutOfReach()
    {
        auto partner = tradePartner();
        if (partner !is null && (partner.me.map !is me.map
                || me.state.position.distanceSq(partner.me.state.position) > tradeDistance ^^ 2))
            cancelTrade(Yes.tellMe);
    }

    /// This player asks another to trade.
    @Handles(Opcode.CMSG_INITIATE_TRADE, WorldState.inWorld)
    void handleInitiateTrade(const ClientGuid request)
    {
        initiateTrade(request.guid, mayMigrate: true);
    }

    void initiateTrade(ulong target, bool mayMigrate)
    {
        if (tradeSide !is null)
            return;
        if (me.state.deathState != DeathState.alive)
            return sendTradeStatus(TradeStatus.youDead);
        if (me.state.values.hasAnyFlag!UNIT_FIELD_FLAGS(UnitFlags.stunned))
            return sendTradeStatus(TradeStatus.youStunned);
        if (character.loggingOut)
            return sendTradeStatus(TradeStatus.youLogout);
        auto other = players.onlinePlayer(target);
        if (other is null && mayMigrate)
            return initiateTradeAtReplica(target);
        if (other is null || other.state is null || other.map !is me.map)
            return sendTradeStatus(TradeStatus.noTarget);
        if (other is character || other.trading.tradeSide !is null)
            return sendTradeStatus(TradeStatus.busy);
        if (other.state.deathState != DeathState.alive)
            return sendTradeStatus(TradeStatus.targetDead);
        if (other.state.values.hasAnyFlag!UNIT_FIELD_FLAGS(UnitFlags.stunned))
            return sendTradeStatus(TradeStatus.targetStunned);
        if (other.loggingOut)
            return sendTradeStatus(TradeStatus.targetLogout);
        if (env.clientData.teamForRace(me.state.race) != env.clientData.teamForRace(other.state.race))
            return sendTradeStatus(TradeStatus.wrongFaction);
        if (me.state.selfFound || other.state.selfFound) // (Hardcore's Self-Found trades with no one)
            return me.deliver(redSystemLine("Self-Found players cannot trade."));
        const a = me.state.position, b = other.state.position;
        if (a.distanceSq(b) > tradeDistance ^^ 2)
            return sendTradeStatus(TradeStatus.targetTooFar);
        tradeSide = new TradeSide;
        tradeSide.trader = other.state.guid;
        other.trading.tradeSide = new TradeSide;
        other.trading.tradeSide.trader = me.state.guid;
        other.trading.sendTradeStatus(TradeStatus.beginTrade, me.state.guid);
    }

    /// Check what the local replica can tell us before moving. The owner checks the live player.
    void initiateTradeAtReplica(ulong target)
    {
        import dmangos.world.session.inworld : ArrivalAction;
        import dmangos.world.cluster.replication : Replica;

        auto replica = cast(Replica) me.map.findObject(target);
        if (replica is null || replica.fields.type != TypeId.player)
            return sendTradeStatus(TradeStatus.noTarget);
        if (!replica.fields.health)
            return sendTradeStatus(TradeStatus.targetDead);
        if (replica.fields.hasAnyFlag!UNIT_FIELD_FLAGS(UnitFlags.stunned))
            return sendTradeStatus(TradeStatus.targetStunned);
        if (env.clientData.teamForRace(me.state.race)
            != env.clientData.teamForRace(replica.fields.getByte!UNIT_FIELD_BYTES_0(0)))
            return sendTradeStatus(TradeStatus.wrongFaction);
        const a = me.state.position, b = replica.position;
        if (a.distanceSq(b) > tradeDistance ^^ 2)
            return sendTradeStatus(TradeStatus.targetTooFar);
        ArrivalAction action;
        action.tradeTarget = target;
        if (melee.inCombat || taxi.flying || !me.actAtReplica(target, action))
            sendTradeStatus(TradeStatus.busy);
    }

    /// The asked one's client agrees; both windows open.
    @Handles(Opcode.CMSG_BEGIN_TRADE, WorldState.inWorld)
    void handleBeginTrade()
    {
        if (auto partner = tradePartner())
        {
            partner.sendTradeStatus(TradeStatus.openWindow);
            sendTradeStatus(TradeStatus.openWindow);
        }
    }

    /// The other player is busy, or ignores this one: the trade ends.
    @Handles(Opcode.CMSG_BUSY_TRADE, WorldState.inWorld)
    void handleBusyTrade()
    {
        cancelTrade(Yes.tellMe, TradeStatus.busy);
    }

    /// ditto
    @Handles(Opcode.CMSG_IGNORE_TRADE, WorldState.inWorld)
    void handleIgnoreTrade()
    {
        cancelTrade(Yes.tellMe, TradeStatus.ignoreYou);
    }

    /// This player cancels the trade.
    @Handles(Opcode.CMSG_CANCEL_TRADE, WorldState.inWorld)
    void handleCancelTrade()
    {
        cancelTrade(Yes.tellMe);
    }

    /// An item of this player's in a trade slot.
    @Handles(Opcode.CMSG_SET_TRADE_ITEM, WorldState.inWorld)
    void handleSetTradeItem(const ClientSetTradeItem request)
    {
        if (tradeSide is null)
            return;
        tradeSide.changesAsked++;
        auto item = request.tradeSlot < tradeSlotCount ? me.state.inventory[request.bag, request.slot] : null;
        if (item is null || (request.tradeSlot != tradeSlotTradedCount
                && !canBeTradedTo(item, tradePartner() is null ? 0 : tradePartner().me.state.guid)))
            return sendTradeStatus(TradeStatus.tradeCanceled);
        foreach (put; tradeSide.items)
            if (put == item.fullGuid)
                return sendTradeStatus(TradeStatus.tradeCanceled);
        tradeSide.items[request.tradeSlot] = item.fullGuid;
        if (request.tradeSlot == tradeSlotTradedCount) // another item to enchant: the other's spell is forgotten
            if (auto partner = tradePartner())
                partner.setTradeSpell(0, 0, 0);
        tradeChanged();
    }

    /// A trade slot emptied.
    @Handles(Opcode.CMSG_CLEAR_TRADE_ITEM, WorldState.inWorld)
    void handleClearTradeItem(const ClientClearTradeItem request)
    {
        if (tradeSide is null)
            return;
        tradeSide.changesAsked++;
        if (request.tradeSlot >= tradeSlotCount)
            return;
        tradeSide.items[request.tradeSlot] = 0;
        if (request.tradeSlot == tradeSlotTradedCount)
            if (auto partner = tradePartner())
                partner.setTradeSpell(0, 0, 0);
        tradeChanged();
    }

    /// The money this side offers: checked when the trade goes through.
    @Handles(Opcode.CMSG_SET_TRADE_GOLD, WorldState.inWorld)
    void handleSetTradeGold(const ClientSetTradeGold request)
    {
        if (tradeSide is null)
            return;
        tradeSide.changesAsked++;
        if (tradeSide.money == request.money)
            return;
        tradeSide.money = request.money;
        tradeChanged();
    }

    /// This side takes back its acceptance.
    @Handles(Opcode.CMSG_UNACCEPT_TRADE, WorldState.inWorld)
    void handleUnacceptTrade()
    {
        auto partner = tradePartner();
        if (partner is null)
            return;
        tradeSide.accepted = false;
        partner.sendTradeStatus(TradeStatus.backToTrade);
    }

    /// This side accepts; when both have, the trade goes through.
    @Handles(Opcode.CMSG_ACCEPT_TRADE, WorldState.inWorld)
    void handleAcceptTrade(const ClientAcceptTrade request)
    {
        auto partner = tradePartner();
        if (partner is null)
            return;
        auto mine = tradeSide, his = partner.tradeSide;
        if (request.offerVersion != his.offerVersion) // the other changed the offer while this one accepted it
            return sendTradeStatus(TradeStatus.backToTrade);
        mine.accepted = true;
        const a = me.state.position, b = partner.me.state.position;
        if (a.distanceSq(b) > tradeDistance ^^ 2)
        {
            sendTradeStatus(TradeStatus.targetTooFar);
            mine.accepted = false;
            return;
        }
        if (!me.state.canAfford(Copper(mine.money)))
        {
            sendTradeStatus(TradeStatus.closeWindow, 0, InventoryResult.notEnoughMoney);
            mine.accepted = false;
            return partner.sendTradeStatus(TradeStatus.backToTrade);
        }
        if (!partner.me.state.canAfford(Copper(his.money)))
        {
            partner.sendTradeStatus(TradeStatus.closeWindow, 0, InventoryResult.notEnoughMoney);
            his.accepted = false;
            return sendTradeStatus(TradeStatus.backToTrade);
        }
        Item[] myItems, hisItems;
        foreach (i; 0 .. tradeSlotTradedCount)
        {
            if (auto item = itemByGuid(mine.items[i]))
            {
                if (!canBeTradedTo(item, partner.me.state.guid))
                    return sendTradeStatus(TradeStatus.tradeCanceled);
                myItems ~= item;
            }
            if (auto item = partner.itemByGuid(his.items[i]))
            {
                if (!partner.canBeTradedTo(item, me.state.guid))
                    return sendTradeStatus(TradeStatus.tradeCanceled);
                hisItems ~= item;
            }
            if ((mine.items[i] && !itemByGuid(mine.items[i])) || (his.items[i] && !partner.itemByGuid(his.items[i])))
                return cancelTrade(Yes.tellMe);
        }
        if (!his.accepted)
            return partner.sendTradeStatus(TradeStatus.tradeAccept);
        // The spells at the "will not be traded" items: still castable, or forgotten and the trade waits.
        if (!tradeSpellReady(partner) || !partner.tradeSpellReady(this))
            return;

        partner.sendTradeStatus(TradeStatus.tradeAccept);
        finishTrade(partner, myItems, hisItems);
    }

    private void finishTrade(Trading partner, Item[] myItems, Item[] hisItems)
    {
        import dmangos.mysql : DatabaseException, TransactionLost;
        import std.uuid : randomUUID;

        auto mine = tradeSide, his = partner.tradeSide;
        const myOffer = Copper(mine.money), hisOffer = Copper(his.money);
        const myBalance = ulong((me.state.money - myOffer).amount) + hisOffer.amount;
        const hisBalance = ulong((partner.me.state.money - hisOffer).amount) + myOffer.amount;
        if (myBalance > Copper.max.amount)
            return rejectReceipt(partner, InventoryResult.cantDoRightNow);
        if (hisBalance > Copper.max.amount)
            return partner.rejectReceipt(this, InventoryResult.cantDoRightNow);
        TradePlan myPlan, hisPlan;
        if (const error = planReceipt(myItems, hisItems, partner.me.state.lowGuid, cast(uint) myBalance, myPlan))
            return rejectReceipt(partner, error);
        if (const error = partner.planReceipt(hisItems, myItems, me.state.lowGuid, cast(uint) hisBalance, hisPlan))
            return partner.rejectReceipt(this, error);

        me.flushInventory();
        partner.me.flushInventory();
        try
        {
            if (!env.worldDatabase.settleTrade(randomUUID().toString(), myPlan.saved, hisPlan.saved, &env.canWrite))
                return rejectReceipt(partner, InventoryResult.cantDoRightNow);
        }
        catch (TransactionLost error)
        {
            settlementUncertain();
            partner.settlementUncertain();
            throw error;
        }
        catch (DatabaseException error)
        {
            rejectReceipt(partner, InventoryResult.cantDoRightNow);
            throw error;
        }

        me.state.pay(myOffer);
        me.state.receive(hisOffer);
        partner.me.state.pay(hisOffer);
        partner.me.state.receive(myOffer);
        applyTradePlan(myItems, myPlan);
        partner.applyTradePlan(hisItems, hisPlan);
        castTradeSpell(partner);
        partner.castTradeSpell(this);
        tradeSide = null;
        partner.tradeSide = null;
        me.flushInventory();
        partner.me.flushInventory();
        info!"%s: '%s' traded %s items and %s copper for %s items and %s copper with '%s'"(me.remoteAddress,
            me.state.name, myItems.length, mine.money, hisItems.length, his.money, partner.me.state.name);
        partner.sendTradeStatus(TradeStatus.tradeComplete);
        sendTradeStatus(TradeStatus.tradeComplete);
    }

    // -----------------------------------------------------------------------
    // Enchanting across the window (the "will not be traded" slot)
    // -----------------------------------------------------------------------

    package(dmangos.world) bool tradeSpellCompleting; /// the trade's spell is being cast as the trade goes through

    /// This side's spell at the other's "will not be traded" item (0: none), the item it is cast from; both sides see it.
    package void setTradeSpell(uint spell, ulong fromItem, uint fromEntry)
    {
        auto partner = tradePartner();
        if (partner is null || (tradeSide.spell == spell && tradeSide.spellItem == fromItem))
            return;
        tradeSide.spell = spell;
        tradeSide.spellItem = fromItem;
        tradeSide.spellItemEntry = fromEntry;
        tradeSide.offerVersion++;
        tradeSide.accepted = false;
        partner.tradeSide.accepted = false;
        partner.sendUpdateTrade(traderSide: true);
        sendUpdateTrade(traderSide: false);
    }

    /**
     * A spell cast at the trade window (`Spell::CheckCast`, last): only while trading, at the "will not be traded"
     * slot; remembered for when the trade goes through (`dontReport`: nothing cast now).
     */
    package(dmangos.world) imported!"dmangos.world.spells.casting".SpellCastResult tradeSpellCheck(
        const(SpellInfo)* spell, const ref imported!"dmangos.world.spells.casting".SpellTargets targets,
        uint castItemEntry)
    {
        import dmangos.world.spells.casting : SpellCastResult;

        if (tradeSpellCompleting)
            return SpellCastResult.ok;
        if (tradePartner() is null)
            return SpellCastResult.notTrading;
        if (targets.item != tradeSlotTradedCount)
            return SpellCastResult.itemNotReady;
        // 2.4.3: an enchant for one's own items only, a ring's (`SPELL_ATTR_EX2_ENCHANT_OWN_ITEM_ONLY`, 0x2000, or its
        // enchantment's soulbound flag, 1: both in 2.4.3's client data; CMaNGOS-tbc `CheckItems`)
        static if (isTbc)
        {
            import dmangos.world.spells.ids : SpellEffect;

            enum uint enchantOwnItemOnly = 0x2000, enchantmentSoulbound = 1;
            foreach (i; 0 .. 3)
                if (spell.effect[i] == SpellEffect.enchantItem || spell.effect[i] == SpellEffect.enchantItemTemporary)
                {
                    const enchantment = env.clientData.spellItemEnchantments.lookup(cast(uint) spell.miscValue[i]);
                    if ((spell.attributesEx2 & enchantOwnItemOnly)
                            || (enchantment !is null && (enchantment.flags & enchantmentSoulbound)))
                        return SpellCastResult.notTradeable;
                }
        }
        setTradeSpell(spell.id, castItemEntry ? itemUse.usingItemGuid : 0, castItemEntry);
        return SpellCastResult.dontReport;
    }

    /// The trade's spell as the targets will have it: the other's "will not be traded" item, by its guid.
    private imported!"dmangos.world.spells.casting".SpellTargets tradeSpellTargets(typeof(this) partner)
    {
        import dmangos.world.spells.casting : SpellTargets, TargetFlags;

        auto t = SpellTargets(TargetFlags.tradeItem);
        t.item = partner.tradeSide.items[tradeSlotTradedCount];
        return t;
    }

    /// Whether this side's spell (if any) may be cast as the trade goes through; if not it is forgotten.
    private bool tradeSpellReady(typeof(this) partner)
    {
        import dmangos.world.spells.casting : SpellCastResult;
        import dmangos.protocol.spell : castResultPacket;

        if (!tradeSide.spell)
            return true;
        const spell = env.worldData.spells.spell(tradeSide.spell);
        auto targets = tradeSpellTargets(partner);
        bool ready = spell !is null && partner.itemByGuid(targets.item) !is null
            && (!tradeSide.spellItem || itemByGuid(tradeSide.spellItem) !is null);
        if (ready)
        {
            tradeSpellCompleting = true;
            scope (exit)
                tradeSpellCompleting = false;
            const result = spells.checks.checkCast(spell, targets, No.triggered, tradeSide.spellItemEntry, Yes.starting);
            if (result != SpellCastResult.ok)
            {
                spells.deliverCastResult(spell.id, result, spell);
                ready = false;
            }
        }
        if (!ready)
            setTradeSpell(0, 0, 0);
        return ready;
    }

    /// This side's spell, cast now at the other's item, at once and paying its costs.
    private void castTradeSpell(typeof(this) partner)
    {
        if (!tradeSide.spell)
            return;
        if (const spell = env.worldData.spells.spell(tradeSide.spell))
        {
            tradeSpellCompleting = true;
            scope (exit)
                tradeSpellCompleting = false;
            itemUse.usingItemGuid = tradeSide.spellItem;
            spells.castSpell(spell, tradeSpellTargets(partner), No.triggered, tradeSide.spellItemEntry);
            itemUse.usingItemGuid = 0;
        }
    }

    /// An enchantment a spell puts on its item target: the caster's own, or (at the trade window) the other's.
    package(dmangos.world) void enchantTarget(const ref imported!"dmangos.world.spells.casting".SpellTargets targets, uint enchantment,
        bool temporary, int durationSeconds, bool prismatic = false)
    {
        import dmangos.world.spells.casting : TargetFlags;

        auto owner = !(targets.mask & TargetFlags.tradeItem) ? character : tradePartner() is null ? null : tradePartner().character;
        if (owner is null)
            return;
        owner.enchanting.enchantItem(targets.item, enchantment, temporary, durationSeconds, prismatic);
        static if (isWotlk) // the combat log's line, for both
            if (auto item = owner.state.inventory.byGuid(targets.item))
            {
                const log = enchantmentLog(owner.state.guid, me.state.guid,
                    item.entry, enchantment);
                me.deliver(log);
                if (owner !is character)
                    owner.deliver(log);
            }
    }

    private struct TradePlacement
    {
        ItemPosCount target;
        ItemRecord item;
    }

    private struct TradePlan
    {
        InventorySettlement saved;
        TradePlacement[] incoming;
    }

    /// Use the normal inventory rules on a private copy, with each earlier placement visible to the next.
    private InventoryResult planReceipt(Item[] outgoing, Item[] incoming, uint giver, uint money, out TradePlan plan)
    {
        import dmangos.world.objects : UpdateValues;
        import dmangos.world.core.defines : buybackSlotStart, buybackSlotEnd;

        auto fields = UpdateValues(TypeId.player);
        auto draft = new Inventory(env.worldData, me.state, &fields, nextItemGuid);
        auto live = me.state.inventory;
        draft.bankBagSlots = live.bankBagSlots;
        foreach (item; live.all())
        {
            if (item.container is null && item.slot >= buybackSlotStart && item.slot < buybackSlotEnd)
                continue;
            const row = item.record;
            if (draft.load(row) !is null)
                return InventoryResult.intBagError;
        }
        foreach (item; outgoing)
            draft.destroy(item.bagSlot, item.slot);

        foreach (item; incoming)
        {
            auto record = item.record;
            record.giftCreator = giver;
            auto received = Item.load(record, item.proto, me.state.guid);
            ItemPosCount[] destinations;
            ubyte bagSlot;
            const result = draft.canStore(nullBag, nullSlot, destinations, received, No.swap, bagSlot);
            if (result != InventoryResult.ok)
                return result;

            foreach (i, ref pos; destinations)
            {
                auto part = i + 1 == destinations.length ? received
                    : draft[pos.pos] is null ? draft.cloneOf(received, pos.count)
                    : Item.load(record, item.proto, me.state.guid);
                part.state = ItemState.new_;
                plan.incoming ~= TradePlacement(pos, part.record);
                draft.store(destinations[i .. i + 1], part);
            }
        }
        plan.saved = InventorySettlement(me.state.lowGuid, money, me.state.values[PLAYER_BYTES_2], draft.takeChanges());
        return InventoryResult.ok;
    }

    private void applyTradePlan(Item[] outgoing, const ref TradePlan plan)
    {
        import dmangos.world.character : AlreadySaved, InventorySave;

        auto inventory = me.state.inventory;
        foreach (item; outgoing)
            inventory.destroy(item.bagSlot, item.slot);
        foreach (ref part; plan.incoming)
        {
            auto item = Item.load(part.item, part.item.entry in env.worldData.items, me.state.guid);
            item.state = ItemState.new_;
            inventory.store([part.target], item);
        }
        me.flushInventory(InventorySave(AlreadySaved()));
    }

    private void rejectReceipt(Trading partner, InventoryResult error)
    {
        // The client closes both windows on this status: the trade ends here.
        sendTradeStatus(TradeStatus.closeWindow, 0, error);
        partner.sendTradeStatus(TradeStatus.closeWindow, 0, error, targetResult: true);
        tradeSide = partner.tradeSide = null;
    }
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

/// Anduin gives Jaina jerky and 50 copper for 20 of hers: asked, begun, set up, accepted by both, done.
unittest
{
    import std.algorithm.searching : canFind;
    import dmangos.bytes : ByteWriter;
    import dmangos.world.core.defines : inventorySlotBag0, nullBag, nullSlot;
    import dmangos.world.character.inventory : InventoryResult, ItemPosCount;
    import dmangos.world.objects.movement : Position;
    import dmangos.protocol.opcodes;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    auto jaina = loggedIn(context, db, 8, "Jaina", Position(-8945, -132, 83.5f));
    anduin.read();
    jaina.read();
    auto a = cast(PlayerState) anduin.session.state, j = cast(PlayerState) jaina.session.state;
    ItemPosCount[] dest;
    assert(a.inventory.canStoreNew(nullBag, nullSlot, dest, itemJerky, 5) == InventoryResult.ok);
    auto jerky = a.inventory.storeNew(dest, itemJerky);
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.spells.ids : ImplicitTarget, SpellEffect;
    import dmangos.world.character.inventory : Item;
    import dmangos.protocol.updatefields : ITEM_FIELD_CREATOR;
    enum tailor = 96517;
    context.worldData.spells.byId[tailor] = testSpell(tailor, SpellEffect.createItem, ImplicitTarget.caster, 1);
    context.worldData.spells.edit(tailor).itemType[0] = itemShirt;
    dest = null;
    assert(a.inventory.canStoreNew(nullBag, nullSlot, dest, itemShirt, 1) == InventoryResult.ok);
    anduin.session.character.spells.castTriggeredAt(tailor, a.guid);
    auto shirt = a.inventory[dest[0].pos];
    assert(shirt !is null && shirt.values.get!ITEM_FIELD_CREATOR == a.guid);
    anduin.read();
    jaina.read();
    a.receive(Copper(100));
    j.receive(Copper(100));

    ByteWriter target;
    target.put(j.guid);
    anduin.write(Opcode.CMSG_INITIATE_TRADE, target.data);
    assert(opcodesOf(jaina.read()) == [Opcode.SMSG_TRADE_STATUS], "Jaina is asked");
    jaina.write(Opcode.CMSG_BEGIN_TRADE, null);
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_TRADE_STATUS));

    anduin.write(Opcode.CMSG_SET_TRADE_ITEM, [ubyte(0), jerky.bagSlot, jerky.slot]);
    anduin.write(Opcode.CMSG_SET_TRADE_ITEM, [ubyte(1), shirt.bagSlot, shirt.slot]);
    ByteWriter fifty;
    fifty.put(50u);
    anduin.write(Opcode.CMSG_SET_TRADE_GOLD, fifty.data);
    ByteWriter twenty;
    twenty.put(20u);
    jaina.write(Opcode.CMSG_SET_TRADE_GOLD, twenty.data);
    assert(opcodesOf(jaina.read()).canFind(Opcode.SMSG_TRADE_STATUS_EXTENDED), "she sees what he puts up");
    anduin.read();

    ByteWriter outdated, accept, acceptHis;
    outdated.put(1u);
    anduin.write(Opcode.CMSG_ACCEPT_TRADE, outdated.data);
    assert(!anduin.session.character.trading.tradeSide.accepted, "Jaina's money came after what he accepts");
    accept.put(2u);
    anduin.write(Opcode.CMSG_ACCEPT_TRADE, accept.data);
    assert(a.inventory[jerky.bagSlot, jerky.slot] is jerky, "not before both accept");
    acceptHis.put(4u); // two items and the money
    jaina.write(Opcode.CMSG_ACCEPT_TRADE, acceptHis.data);
    assert(a.inventory[jerky.bagSlot, jerky.slot] is null, "gone from Anduin");
    assert(a.inventory.count(itemJerky) == 0 && j.inventory.count(itemJerky) == 5, "now Jaina's");
    assert(a.money == Copper(70) && j.money == Copper(130));
    assert(db.itemOwners[jerky.guid] == j.lowGuid && db.itemOwners[shirt.guid] == j.lowGuid);
    assert(db.moneySaves[a.lowGuid][0] == 70 && db.moneySaves[j.lowGuid][0] == 130);
    auto received = j.inventory.byGuid(shirt.fullGuid);
    assert(received !is null && received.values.get!ITEM_FIELD_CREATOR == a.guid);
    auto loaded = Item.load(db.itemRows[shirt.guid], shirt.proto, j.guid);
    assert(loaded.values.get!ITEM_FIELD_CREATOR == a.guid);
    assert(opcodesOf(jaina.read()).canFind(Opcode.SMSG_TRADE_STATUS));
}

/// A cap on ownership blocks both sides, even though the recipient has free bag slots.
unittest
{
    import dmangos.world.character.inventory : InventoryResult, Item, ItemPosCount;
    import dmangos.world.data.worlddata : ItemTemplate;
    import std.algorithm.searching : canFind;
    import dmangos.bytes : ByteReader, ByteWriter;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.core.defines : nullBag, nullSlot;
    import dmangos.world.objects.movement : Position;
    import dmangos.protocol.opcodes;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto world = newCreationContext(db);
    ItemTemplate uniqueShirt = world.worldData.items[itemShirt];
    uniqueShirt.maxCount = 1;
    world.worldData.items[itemShirt] = uniqueShirt;
    auto giver = loggedIn(world, db, 7, "Anduin", Position(-8949, -132, 83.5));
    auto taker = loggedIn(world, db, 8, "Jaina", Position(-8945, -132, 83.5));
    auto a = cast(PlayerState) giver.session.state, b = cast(PlayerState) taker.session.state;
    Item putShirt(PlayerState player)
    {
        ItemPosCount[] dest;
        assert(player.inventory.canStoreNew(nullBag, nullSlot, dest, itemShirt, 1) == InventoryResult.ok);
        return player.inventory.storeNew(dest, itemShirt);
    }

    auto offered = putShirt(a), held = putShirt(b);
    a.receive(Copper(100));
    b.receive(Copper(100));
    giver.session.character.flushInventory(Yes.moneyChanged);
    taker.session.character.flushInventory(Yes.moneyChanged);
    ByteWriter target, gold, accept;
    target.put(b.guid);
    gold.put(10u);
    accept.put(2u); // each side changes its offer once
    giver.write(Opcode.CMSG_INITIATE_TRADE, target.data);
    taker.write(Opcode.CMSG_BEGIN_TRADE, null);
    giver.write(Opcode.CMSG_SET_TRADE_ITEM, [ubyte(0), offered.bagSlot, offered.slot]);
    taker.write(Opcode.CMSG_SET_TRADE_GOLD, gold.data);
    giver.read();
    taker.read();
    giver.write(Opcode.CMSG_ACCEPT_TRADE, accept.data);
    taker.write(Opcode.CMSG_ACCEPT_TRADE, accept.data);

    assert(taker.read().canFind!(p => p.opcode == Opcode.SMSG_TRADE_STATUS
        && ByteReader(p.body_).read!uint == TradeStatus.closeWindow));
    assert(a.inventory.byGuid(offered.fullGuid) is offered && b.inventory.byGuid(held.fullGuid) is held);
    assert(a.money == Copper(100) && b.money == Copper(100));
    assert(db.itemOwners[offered.guid] == a.lowGuid && db.itemOwners[held.guid] == b.lowGuid);
    assert(db.moneySaves[a.lowGuid][0] == 100 && db.moneySaves[b.lowGuid][0] == 100);

    // The error closed both windows, so the trade is over. When the second shirt is also offered in a new one, the
    // outgoing shirt frees the limit and its slot.
    assert(giver.session.character.trading.tradeSide is null && taker.session.character.trading.tradeSide is null);
    giver.write(Opcode.CMSG_INITIATE_TRADE, target.data);
    taker.write(Opcode.CMSG_BEGIN_TRADE, null);
    giver.write(Opcode.CMSG_SET_TRADE_ITEM, [ubyte(0), offered.bagSlot, offered.slot]);
    taker.write(Opcode.CMSG_SET_TRADE_GOLD, gold.data);
    taker.write(Opcode.CMSG_SET_TRADE_ITEM, [ubyte(0), held.bagSlot, held.slot]);
    accept = ByteWriter.init;
    accept.put(3u); // the taker changed the offer twice
    giver.write(Opcode.CMSG_ACCEPT_TRADE, accept.data);
    ByteWriter acceptOnce;
    acceptOnce.put(2u);
    taker.write(Opcode.CMSG_ACCEPT_TRADE, acceptOnce.data);
    assert(db.itemOwners[offered.guid] == b.lowGuid && db.itemOwners[held.guid] == a.lowGuid);
    assert(a.money == Copper(110) && b.money == Copper(90));
}

/// A player who asks to trade with themselves is told they are busy, and no trade begins.
unittest
{
    import dmangos.bytes : ByteReader, ByteWriter;
    import dmangos.world.objects.movement : Position;
    import dmangos.protocol.opcodes;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    anduin.read();
    ByteWriter target;
    target.put(anduin.session.state.guid);
    anduin.write(Opcode.CMSG_INITIATE_TRADE, target.data);
    const status = bodyOf(anduin.read(), Opcode.SMSG_TRADE_STATUS);
    assert(status.length >= 4 && ByteReader(status).read!uint == TradeStatus.busy, "busy");
    assert(anduin.session.character.trading.tradeSide is null, "no trade begun");
}

/// A trade requested across nodes uses the ordinary trade there, including cancellation and disconnect.
unittest
{
    import core.time : MonoTime, msecs, seconds;
    import dmangos.world.core.defines : inventorySlotBag0;
    import dmangos.grid : cellKeyAt;
    import dmangos.world.character.inventory : ItemRecord;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.cluster.replication : encodePlayerState;
    import dmangos.world.tests.testclient;

    auto db = newDatabase();
    auto home = newCreationContext(db), owner = newCreationContext(db);
    auto now = MonoTime.currTime;
    home.clock = owner.clock = () => now;
    auto relay = new TestPlayerRelay(home, owner);
    const item = ItemRecord(0, 23, 500, itemJerky, 0, 0, 5);
    auto anduin = loggedIn(home, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f),
        setup: (ref c) { c.money = 100; c.items = [item]; });
    auto jaina = loggedIn(owner, db, 8, "Jaina", Position(-8945, -132, 83.5f),
        setup: (ref c) { c.money = 100; });
    auto j = cast(PlayerState) jaina.session.state;
    home.map(0).replicaCreated(owner.nodeId, cellKeyAt(j.position.x, j.position.y), j.guid, encodePlayerState(j, 0));
    owner.cluster.regionOwnerAround = (uint, Position, float) => ushort(1);
    db.itemRows[item.guid] = item;
    db.itemOwners[item.guid] = 7;

    bool received(ref TestClient client, TradeStatus status)
    {
        foreach (packet; client.read())
            if (packet.opcode == Opcode.SMSG_TRADE_STATUS && ByteReader(packet.body_).read!uint == status)
                return true;
        return false;
    }

    ByteWriter target, fifty, twenty, accept;
    target.put(j.guid);
    fifty.put(50u);
    twenty.put(20u);
    accept.put(1u);
    anduin.write(Opcode.CMSG_INITIATE_TRADE, target.data);
    assert(relay.remote !is null && anduin.session.character is null, "the requester moved");
    relay.remote.update(50.msecs);
    auto a = cast(PlayerState) relay.remote.state;
    assert(received(jaina, TradeStatus.beginTrade));
    now += 11.seconds;
    assert(relay.remote.character.migrationTarget() == 0 && jaina.session.character.migrationTarget() == 0);
    jaina.write(Opcode.CMSG_BEGIN_TRADE, null);
    assert(received(anduin, TradeStatus.openWindow));
    anduin.write(Opcode.CMSG_SET_TRADE_ITEM, [ubyte(0), inventorySlotBag0, ubyte(23)]);
    anduin.write(Opcode.CMSG_SET_TRADE_GOLD, fifty.data);
    anduin.write(Opcode.CMSG_ACCEPT_TRADE, accept.data);
    jaina.write(Opcode.CMSG_CANCEL_TRADE, null);
    assert(received(anduin, TradeStatus.tradeCanceled));
    assert(a.money == Copper(100) && j.money == Copper(100) && db.itemOwners[item.guid] == 7);
    assert(a.inventory.count(itemJerky) == 5 && j.inventory.count(itemJerky) == 0);
    assert(relay.remote.character.migrationTarget() == home.nodeId);

    anduin.write(Opcode.CMSG_INITIATE_TRADE, target.data);
    assert(received(jaina, TradeStatus.beginTrade));
    jaina.write(Opcode.CMSG_BEGIN_TRADE, null);
    anduin.write(Opcode.CMSG_SET_TRADE_ITEM, [ubyte(0), inventorySlotBag0, ubyte(23)]);
    anduin.write(Opcode.CMSG_SET_TRADE_GOLD, fifty.data);
    jaina.write(Opcode.CMSG_SET_TRADE_GOLD, twenty.data);
    ByteWriter acceptHers, acceptHis;
    acceptHers.put(2u); // her money
    acceptHis.put(3u); // his item and his money
    anduin.write(Opcode.CMSG_ACCEPT_TRADE, acceptHers.data);
    jaina.write(Opcode.CMSG_ACCEPT_TRADE, acceptHis.data);
    assert(received(anduin, TradeStatus.tradeComplete) && received(jaina, TradeStatus.tradeComplete));
    assert(a.inventory.count(itemJerky) == 0 && j.inventory.count(itemJerky) == 5);
    assert(a.money == Copper(70) && j.money == Copper(130));
    assert(db.itemOwners[item.guid] == 8 && db.moneySaves[7][0] == 70 && db.moneySaves[8][0] == 130);

    anduin.write(Opcode.CMSG_INITIATE_TRADE, target.data);
    assert(received(jaina, TradeStatus.beginTrade));
    jaina.write(Opcode.CMSG_BEGIN_TRADE, null);
    anduin.write(Opcode.CMSG_SET_TRADE_GOLD, fifty.data);
    anduin.write(Opcode.CMSG_ACCEPT_TRADE, accept.data);
    jaina.session.clientGone();
    assert(received(anduin, TradeStatus.targetLogout));
    assert(a.money == Copper(70) && db.itemOwners[item.guid] == 8 && db.moneySaves[8][0] == 130);
}

/**
 * Anduin enchants Jaina's shirt in the "will not be traded" slot: the spell is kept and shown, not cast; it is cast
 * when the trade goes through, the reagent taken, and the shirt stays hers, enchanted. Not trading: refused.
 */
unittest
{
    import std.algorithm.searching : canFind;
    import dmangos.bytes : ByteReader, ByteWriter;
    import dmangos.world.core.defines : nullBag, nullSlot;
    import dmangos.world.character.enchantments : EnchantmentEffect, EnchantmentType;
    import dmangos.world.character.inventory : InventoryResult, ItemPosCount;
    import dmangos.world.objects.movement : Position;
    import dmangos.protocol.opcodes;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.spells.casting : SpellCastResult, SpellTargets, TargetFlags;
    import dmangos.protocol.spell : castResultPacket;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.spells.ids : SpellEffect;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.protocol.updatefields : ITEM_FIELD_ENCHANTMENT;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    enum uint enchantShirt = 91_601, enchantment = 902;
    context.worldData.enchantmentEffects[enchantment] = [EnchantmentEffect(EnchantmentType.stat, 1, 7), EnchantmentEffect.init,
        EnchantmentEffect.init];
    context.worldData.spells.byId[enchantShirt] = testSpell(enchantShirt, SpellEffect.enchantItem, 0, 0);
    context.worldData.spells.edit(enchantShirt).miscValue[0] = enchantment;
    context.worldData.spells.edit(enchantShirt).reagents[0] = itemJerky;
    context.worldData.spells.edit(enchantShirt).casting.reagentCount[0] = 1;
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    auto jaina = loggedIn(context, db, 8, "Jaina", Position(-8945, -132, 83.5f));
    auto a = cast(PlayerState) anduin.session.state, j = cast(PlayerState) jaina.session.state;
    a.spells ~= enchantShirt;
    ItemPosCount[] dest;
    assert(a.inventory.canStoreNew(nullBag, nullSlot, dest, itemJerky, 2) == InventoryResult.ok);
    a.inventory.storeNew(dest, itemJerky);
    dest = null;
    assert(j.inventory.canStoreNew(nullBag, nullSlot, dest, itemShirt, 1) == InventoryResult.ok);
    auto shirt = j.inventory.storeNew(dest, itemShirt);
    anduin.read();
    jaina.read();
    enum ubyte previewCast = isTbc ? 4 : 0;
    ubyte[] atTradeSlot()
    {
        ByteWriter w;
        static if (isWotlk)
            w.put(previewCast);
        w.put(enchantShirt);
        static if (isTbc)
            w.put(isWotlk ? ubyte(0) : previewCast);
        auto targets = SpellTargets(TargetFlags.tradeItem);
        targets.item = 6; // the "will not be traded" slot
        targets.write(w);
        return w.data.dup;
    }

    // Not trading: "Tried to enchant a trade item, but not trading".
    anduin.write(Opcode.CMSG_CAST_SPELL, atTradeSlot());
    assert(bodyOf(anduin.read(), Opcode.SMSG_CAST_RESULT)
        == castResultPacket(enchantShirt, SpellCastResult.notTrading, castCount: previewCast).body_);

    ByteWriter target;
    target.put(j.guid);
    anduin.write(Opcode.CMSG_INITIATE_TRADE, target.data);
    jaina.write(Opcode.CMSG_BEGIN_TRADE, null);
    jaina.write(Opcode.CMSG_SET_TRADE_ITEM, [ubyte(6), shirt.bagSlot, shirt.slot]);
    anduin.read();
    jaina.read();

    // Cast at it: kept, not cast; both windows show it.
    anduin.write(Opcode.CMSG_CAST_SPELL, atTradeSlot());
    const mine = anduin.read();
    assert(bodyOf(mine, Opcode.SMSG_CAST_RESULT)
        == castResultPacket(enchantShirt, SpellCastResult.dontReport, castCount: previewCast).body_);
    assert(!opcodesOf(mine).canFind(Opcode.SMSG_SPELL_GO) && a.inventory.count(itemJerky) == 2);
    auto shown = ByteReader(bodyOf(jaina.read(), Opcode.SMSG_TRADE_STATUS_EXTENDED));
    assert(shown.read!ubyte == 1, "his side, as she sees it");
    static if (isTbc)
        shown.read!uint; // trade ID
    shown.read!uint;
    shown.read!uint;
    shown.read!uint; // money
    assert(shown.read!uint == enchantShirt);

    // Both accept: cast now, the jerky taken, the shirt still hers and enchanted.
    ByteWriter accept;
    accept.put(2u); // the shirt put up; the spell at it
    anduin.write(Opcode.CMSG_ACCEPT_TRADE, accept.data);
    jaina.write(Opcode.CMSG_ACCEPT_TRADE, accept.data);
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_SPELL_GO));
    assert(a.inventory.count(itemJerky) == 1, "the reagent paid");
    assert(j.inventory.byGuid(shirt.fullGuid) is shirt && shirt.values.get!ITEM_FIELD_ENCHANTMENT(0) == enchantment);
}

/// Raid loot trading (`classic_changes.raid_loot_trading`): a looted item open for trade goes in the window to one who
/// could have looted it, to no one else, and never by mail or auction; once its time is out, it is bound.
unittest
{
    import dmangos.world.character.inventory : InventoryResult, ItemPosCount;
    import dmangos.world.core.defines : nullBag, nullSlot;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.testclient : loggedIn, newCreationContext, newDatabase;
    import dmangos.world.tests.testdata : itemSword;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    auto me = anduin.session.character;
    ItemPosCount[] dest;
    assert(me.state.inventory.canStoreNew(nullBag, nullSlot, dest, itemSword, 1) == InventoryResult.ok);
    auto sword = me.state.inventory.storeNew(dest, itemSword);
    sword.bind();
    enum ulong jaina = 8, thrall = 9;
    assert(!me.trading.canBeTradedTo(sword, jaina), "bound");
    sword.openLootTrade(context.unixTime + 7200, [jaina]);
    assert(me.trading.canBeTradedTo(sword, jaina) && !me.trading.canBeTradedTo(sword, thrall));
    assert(!me.trading.canBeTraded(sword), "not by mail or auction");
    sword.tradeableUntil = context.unixTime - 1;
    assert(!me.trading.canBeTradedTo(sword, jaina) && sword.bound && sword.tradeableUntil == 0, "its time is out");
}
