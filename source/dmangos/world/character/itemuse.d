/**
 * What using, wearing and carrying an item does to it,
 * as CMaNGOS does it:
 *
 * $(UL
 * $(LI Using an item (`CMSG_USE_ITEM`): one that is worn must be worn, the player must be able to use it
 *   (`Inventory.canUse`: class, skill, reputation, ...), and one whose spells may not be cast in combat is
 *   refused in combat (`EQUIP_ERR_NOT_IN_COMBAT`). Used, an item that binds on use (and one that binds on
 *   pickup or is a quest item, given by a game master unbound) is bound (`HandleUseItemOpcode`).)
 * $(LI Its spell charges (`ITEM_FIELD_SPELL_CHARGES`): each use takes one off the spell's charges (towards 0
 *   from either side; an item that stacks keeps its template's). Out of charges, an item whose charges are
 *   negative (it is used up) is destroyed; one with positive charges stays, and using it again fails with
 *   `SPELL_FAILED_NO_CHARGES_REMAIN` (`Spell::TakeCastItem`, `Spell::CheckItems`).)
 * $(LI The equip cooldown: putting on an item with an on-use spell (trigger 0) starts that spell's cooldown for
 *   30 seconds (and its category's), and the client is told (`SMSG_ITEM_COOLDOWN`), unless the item has
 *   `ITEM_FLAG_NO_EQUIPCOOLDOWN` (`Player::ApplyEquipCooldown`). A cooldown already running is kept.)
 * $(LI Timed items (`Duration`, in seconds in `ITEM_FIELD_DURATION`): their time runs down while the item is
 *   carried (worn, in the bags or the bank) and the player is in the world; at 0 the item is destroyed. One
 *   with `ITEM_EXTRA_REAL_TIME_DURATION` loses the time logged out as well, at login. The client is told
 *   the time left (`SMSG_ITEM_TIME_UPDATE`) at login and when such an item comes into the inventory; the
 *   field counts down each second, and is saved every half minute and when the character is saved
 *   (`Player::UpdateItemDuration`, `Item::UpdateDuration`).)
 * )
 *
 * Wear is `dmangos.world.character.durability`'s.
 */
module dmangos.world.character.itemuse;

import dmangos.clientversion : isWotlk;
import dmangos.world.data.clientdata : isArenaMap;
import dmangos.protocol.item : itemCooldown, itemTimeUpdate;

/// Charges after one use: one nearer 0, from either side (`Spell::TakeCastItem`).
int chargesAfterUse(int charges) pure nothrow @nogc @safe
{
    return charges > 0 ? charges - 1 : charges < 0 ? charges + 1 : 0;
}

unittest
{
    assert(chargesAfterUse(3) == 2 && chargesAfterUse(-1) == 0 && chargesAfterUse(-3) == -2 && chargesAfterUse(0) == 0);
}

/// A timed item's seconds left after `elapsed` more seconds; 0: it is gone.
uint secondsLeftAfter(uint left, ulong elapsed) pure nothrow @nogc @safe
{
    return left <= elapsed ? 0 : cast(uint)(left - elapsed);
}

unittest
{
    assert(secondsLeftAfter(1800, 1) == 1799 && secondsLeftAfter(1, 1) == 0 && secondsLeftAfter(5, 3600) == 0);
}

/// Its client item-use request and the glyph slot it chose. Part of Spells.
package(dmangos.world) mixin template ItemSpellRequests()
{
    import dmangos.clientversion : isTbc, isWotlk;
    import dmangos.protocol.spell : ClientUseItem;
    import dmangos.world.session : Handles, WorldState;
    import dmangos.protocol.opcodes : Opcode;
    import dmangos.world.spells.casting : SpellTargets;

    /// The client uses an item: its on-use spell (food, drink, a hearthstone).
    @Handles(Opcode.CMSG_USE_ITEM, WorldState.inWorld)
    void handleUseItem(const ClientUseItem request)
    {
        scope (exit) { static if (isWotlk) castCount = 0; }
        static if (isTbc)
            castCount = request.castCount;
        static if (isWotlk)
            glyphSlot = request.glyphSlot; // (3.3.5a: the socket a glyph's effect 74 goes in)
        SpellTargets targets = request.targets;
        ulong destinationTransport;
        static if (isWotlk)
            destinationTransport = request.destinationTransport;
        if (!prepareItemTargets(targets, destinationTransport))
            return;
        useInventoryItem(me.state.inventory[request.bag, request.slot], targets, handoff: true);
    }

    /// 3.3.5a: the glyph socket the last item used names (`ClientUseItem.glyphSlot`), for its effect 74.
    package(dmangos.world) uint glyphSlot;
}

/// See the module documentation.
final class ItemUse
{
    import dmangos.world.gm.gmsession : GmSession;
    import dmangos.world.combat.combathandlers : Melee;
    import dmangos.world.spells.spellhandlers : Spells;
    import dmangos.world.character.roles : peer, PlayerSelf;
    import dmangos.world.character : Character;
    import dmangos.world.session : Handles, WorldState;

    import dmangos.world.core.worldenvironment : WorldEnvironment;

    private PlayerSelf me;
    // The player's other parts it calls (`handPeers`).
    @peer private
    {
        GmSession gmSession;
        Melee melee;
        Spells spells;
    }

    private WorldEnvironment env;

    private void delegate(uint entry) give; // puts one of the item into the bags

    ///
    this(Character me, WorldEnvironment env, void delegate(uint entry) give)
    {
        this.give = give;
        this.me = me;
        this.env = env;
    }

    import core.time : Duration, msecs, seconds;
    import dmangos.bytes : ByteWriter;
    import dmangos.world.core.defines : inventorySlotBag0;
    import dmangos.world.character.inventory : EquipError, InventoryResult, Item, ItemState;
    import dmangos.world.character.itemuse : chargesAfterUse, secondsLeftAfter;
    import dmangos.protocol.opcodes : Opcode;
    import dmangos.world.spells.casting : SpellCastResult;
    import dmangos.protocol.spell : castResultPacket;
    import dmangos.world.spells : SpellInfo;
    import dmangos.protocol.updatefields;

    /// The item being used while its spell is cast (`CMSG_USE_ITEM`): the cast takes its charges.
    package(dmangos.world) ulong usingItemGuid;
    private bool[ulong] timedItems;      // items with a duration the player carries, by guid
    private Duration durationClock;      // time not yet counted off them (under a second)
    private Duration sinceDurationWrite; // since their time left was last saved

    // -----------------------------------------------------------------------
    // Using
    // -----------------------------------------------------------------------

    /**
     * Whether `item` may be used now (CMaNGOS `HandleUseItemOpcode`): worn if it is to be worn, usable by the
     * player, and no spell of it out of combat only while in combat. The error to send, or `ok`.
     */
    package(dmangos.world) EquipError useItemError(Item item)
    {
        import dmangos.world.core.defines : InventoryType;
        import dmangos.world.spells.casting : spellAttrNotInCombat;

        if (item.proto.inventoryType != InventoryType.nonEquip && !item.isEquipped)
            return EquipError(InventoryResult.itemNotFound, item);
        if (const result = me.state.inventory.canUse(item))
            return EquipError(result, item);
        // 3.3.5a: a holiday's item only while its holiday is on (`HolidayId`: Brewfest's, Hallow's End's; TrinityCore
        // 3.3.5's refusal "can't do that right now": the cores' estimate)
        if (item.proto.holiday)
            if (const active = env.worldData.npcs.conditions.holidayActive)
                if (!active(item.proto.holiday))
                    return EquipError(InventoryResult.cantDoRightNow, item);
        // Burning Crusade Classic's arena bans (`classic_changes.arena_item_bans`)
        if (env.settings.classicChanges.bannedInArena(item.entry) && isArenaMap(env.clientData, me.state.mapId))
            return EquipError(InventoryResult.cantDoRightNow, item);
        if (melee.inCombat)
            foreach (ref use; item.proto.details.spells)
                if (const spell = env.worldData.spells.spell(use.id))
                    if (spell.attributes & spellAttrNotInCombat)
                        return EquipError(InventoryResult.notInCombat, item);
        return EquipError.init;
    }

    /// An item used is bound if it binds on use (or on pickup, or is a quest item, and is not yet bound).
    package(dmangos.world) void bindOnUse(Item item)
    {
        enum uint bindWhenPickedUp = 1, bindWhenUse = 3, bindQuestItem = 4;
        const bonding = item.proto.bonding;
        if ((bonding == bindWhenPickedUp || bonding == bindWhenUse || bonding == bindQuestItem) && !item.bound)
        {
            item.bind();
            me.state.inventory.setState(item, ItemState.changed);
            me.flushInventory();
        }
    }

    /// 3.3.5a: the spell an enchantment of `item` is used for (`EnchantmentType.useSpell`: a tinker's); null if none.
    package(dmangos.world) auto enchantmentUseSpell(const Item item)
    {
        import dmangos.world.character.enchantments : EnchantmentType, enchantmentSlots;

        foreach (e; 0 .. enchantmentSlots)
            if (const effects = item.enchantment(e) in env.worldData.enchantmentEffects)
                foreach (ref effect; *effects)
                    if (effect.type == EnchantmentType.useSpell && effect.arg)
                        if (const spell = env.worldData.spells.spell(effect.arg))
                            return spell;
        return null;
    }

    /// Whether every spell with charges of `item` has some left; if not, the use fails (`NO_CHARGES_REMAIN`).
    package(dmangos.world) bool hasChargesLeft(const Item item)
    {
        foreach (i, charges; item.proto.spellCharges)
            if (charges && item.proto.details.spells[i].id && item.values.get!ITEM_FIELD_SPELL_CHARGES(i) == 0)
                return false;
        return true;
    }

    /**
     * A cast from item `entry` (`guid`, if known) took place: each of its spells with charges loses one, and the
     * item is destroyed when one with negative charges has none left (CMaNGOS `Spell::TakeCastItem`). Without
     * the item itself (a script's cast), one of `entry` with negative charges is used up.
     */
    package(dmangos.world) void takeCastItem(uint entry, ulong guid)
    {
        auto item = guid ? me.state.inventory.byGuid(guid) : null;
        if (item is null || item.entry != entry)
        {
            if (const proto = entry in env.worldData.items)
                foreach (i, ref use; proto.details.spells)
                    if (use.id && proto.spellCharges[i] < 0)
                    {
                        me.state.inventory.destroyCount(entry, 1);
                        return;
                    }
            return;
        }
        bool expendable, withoutCharges;
        foreach (i, ref use; item.proto.details.spells)
        {
            if (!use.id || !item.proto.spellCharges[i])
                continue;
            if (item.proto.spellCharges[i] < 0)
                expendable = true;
            int charges = cast(int) item.values.get!ITEM_FIELD_SPELL_CHARGES(i);
            if (charges)
            {
                charges = chargesAfterUse(charges);
                if (item.proto.stackable == 1)
                    item.values.set!ITEM_FIELD_SPELL_CHARGES(i, charges);
                me.state.inventory.setState(item, ItemState.changed);
            }
            withoutCharges = charges == 0;
        }
        if (expendable && withoutCharges)
        {
            uint one = 1;
            me.state.inventory.destroyCount(item, one);
        }
    }

    /**
     * The cooldown category of a cast of `spell` from item `itemEntry` (0: none): the item's `spellcategory_N`
     * for that spell if it names one, else the spell's (`Player::AddCooldown`, `IsSpellReady`). 456 items name
     * one their spell lacks or differs from, as the Swiftness Potion (2379: none; the item: 4, the healing
     * potions') and the Minor Healthstone (6262: 30; the item: 1153).
     */
    package(dmangos.world) uint cooldownCategoryOf(const(SpellInfo)* spell, uint itemEntry)
    {
        if (itemEntry)
            if (const proto = itemEntry in env.worldData.items)
                foreach (i, ref use; proto.details.spells)
                    if (use.id == spell.id)
                        return proto.spellCategory[i] ? proto.spellCategory[i] : spell.category;
        return spell.category;
    }

    // -----------------------------------------------------------------------
    // Wear
    // -----------------------------------------------------------------------

    // -----------------------------------------------------------------------
    // The equip cooldown
    // -----------------------------------------------------------------------

    /// The items just put on: each on-use spell's 30-second equip cooldown (see the module documentation).
    package void applyEquipCooldowns()
    {
        import core.time : MonoTime;

        enum uint noEquipCooldown = 0x80, onUse = 0;
        auto items = me.state.inventory.justEquipped;
        me.state.inventory.justEquipped = null;
        const now = env.now();
        bool started;
        scope (exit)
            if (started)
                spells.cooldowns.checkpoint(); // a gateway's player keeps it through a worker crash, as a cast's
        foreach (item; items)
        {
            if (item.proto is null || (item.proto.flags & noEquipCooldown) || !item.isEquipped)
                continue;
            foreach (ref use; item.proto.details.spells)
            {
                if (!use.id || use.trigger != onUse)
                    continue;
                const spell = env.worldData.spells.spell(use.id);
                if (spell is null)
                    continue;
                // `Player::AddCooldown` with a forced duration: the spell's 30 s, its category's own time, and
                // nothing if either is still running.
                const running = (spell.id in spells.cooldowns.spellReadyAt && spells.cooldowns.spellReadyAt[spell.id] > now)
                    || (spell.category && spell.category in spells.cooldowns.categoryReadyAt && spells.cooldowns.categoryReadyAt[spell.category] > now);
                if (!running && !gmSession.cooldownCheat)
                {
                    spells.cooldowns.spellReadyAt[spell.id] = now + 30.seconds;
                    const categoryMs = spell.category ? spell.categoryRecoveryTime : 0;
                    if (categoryMs)
                        spells.cooldowns.categoryReadyAt[spell.category] = now + (cast(long) categoryMs).msecs;
                    spells.cooldowns.categoryOf[spell.id] = categoryMs ? spell.category : 0;
                    spells.cooldowns.itemOf[spell.id] = 0;
                    started = true;
                }
                me.deliver(itemCooldown(item.fullGuid, use.id));
            }
        }
    }

    // -----------------------------------------------------------------------
    // Timed items
    // -----------------------------------------------------------------------

    /// `SMSG_ITEM_TIME_UPDATE`: the seconds a timed item has left.
    private void sendItemTime(const Item item)
    {
        me.deliver(itemTimeUpdate(item.fullGuid, item.values[ITEM_FIELD_DURATION]));
    }

    /**
     * At login (or arriving from another node): the timed items carried; those that run in real time lose
     * the `offlineSeconds` logged out (and may be gone); the client is told each one's time left.
     */
    package void loadItemDurations(long offlineSeconds)
    {
        enum uint realTimeDuration = 0x01; // ITEM_EXTRA_REAL_TIME_DURATION
        timedItems = null;
        me.state.inventory.newlyTimed = null;
        bool destroyed;
        foreach (item; me.state.inventory.all())
        {
            const left = item.values[ITEM_FIELD_DURATION];
            if (!left || me.state.inventory.byGuid(item.fullGuid) !is item)
                continue; // none, or in a buyback slot
            if (offlineSeconds > 0 && (item.proto.details.extraFlags & realTimeDuration))
            {
                const now = secondsLeftAfter(left, offlineSeconds);
                if (now == 0)
                {
                    me.state.inventory.destroy(item.bagSlot, item.slot);
                    destroyed = true;
                    continue;
                }
                item.values.set!ITEM_FIELD_DURATION(now);
                me.state.inventory.setState(item, ItemState.changed);
            }
            timedItems[item.fullGuid] = true;
            sendItemTime(item);
        }
        if (destroyed || timedItems.length)
            me.flushInventory();
    }

    /// Each tick: new timed items are told of; each second, every timed item's time runs down (see the module documentation).
    package void updateItemDurations(Duration elapsed)
    {
        if (me.state.inventory.newlyTimed.length)
        {
            foreach (item; me.state.inventory.newlyTimed)
                if (item.fullGuid !in timedItems && me.state.inventory.byGuid(item.fullGuid) is item)
                {
                    timedItems[item.fullGuid] = true;
                    sendItemTime(item);
                }
            me.state.inventory.newlyTimed = null;
        }
        if (timedItems.length == 0)
        {
            durationClock = Duration.zero;
            return;
        }
        durationClock += elapsed;
        const secondsPassed = durationClock.total!"seconds";
        if (secondsPassed == 0)
            return;
        durationClock -= secondsPassed.seconds;
        sinceDurationWrite += secondsPassed.seconds;
        const write = sinceDurationWrite >= 30.seconds;
        if (write)
            sinceDurationWrite = Duration.zero;
        bool changed;
        foreach (guid; timedItems.keys)
        {
            auto item = me.state.inventory.byGuid(guid);
            if (item is null || !item.values[ITEM_FIELD_DURATION])
            {
                timedItems.remove(guid);
                continue;
            }
            const left = secondsLeftAfter(item.values[ITEM_FIELD_DURATION], secondsPassed);
            if (left == 0)
            {
                timedItems.remove(guid);
                const became = isWotlk ? hatchedFrom(item.entry) : 0;
                me.state.inventory.destroy(item.bagSlot, item.slot);
                if (became) // (in the place it leaves)
                    give(became);
            }
            else
            {
                item.values.set!ITEM_FIELD_DURATION(left);
                if (write)
                    me.state.inventory.setState(item, ItemState.changed);
            }
            changed = true;
        }
        if (changed)
            me.flushInventory();
    }

    /// 3.3.5a: what item `entry` becomes when its time is up (0: nothing, it goes): the Mysterious Egg (39878) hatches
    /// into a Cracked Egg (39883), the Disgusting Jar (44717) ripens (44718).
    private static uint hatchedFrom(uint entry) pure nothrow @nogc @safe
    {
        return entry == 39_878 ? 39_883 : entry == 44_717 ? 44_718 : 0;
    }

    /// Before a save: each timed item's time left goes into the database with it.
    package void saveItemDurations()
    {
        foreach (guid, _; timedItems)
            if (auto item = me.state.inventory.byGuid(guid))
                me.state.inventory.setState(item, ItemState.changed);
        if (timedItems.length)
            me.flushInventory();
    }
}

// Equipping an item starts its use spell's 30 s cooldown; a gateway's player keeps it through a worker crash, saved
// as it starts, as a cast's cooldown is.
unittest
{
    import dmangos.cluster.protocol : SimulationOwner;
    import dmangos.world.core.defines : equipmentSlotMainhand, inventorySlotBag0;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.spells : SpellInfo;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata : itemSword;
    import dmangos.world.character.inventory : itemPos;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    enum uint trinket = 91_510;
    SpellInfo use;
    use.id = trinket;
    context.worldData.spells.byId[trinket] = use;
    context.worldData.items.edit(itemSword).details.spells[0].id = trinket;
    auto client = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
    auto me = client.session.character;
    client.session.gatewayHome = SimulationOwner(3, 1);
    auto sword = me.state.inventory[cast(ubyte) inventorySlotBag0, cast(ubyte) equipmentSlotMainhand];
    if (sword is null)
        sword = me.state.inventory.equipNew(itemPos(cast(ubyte) inventorySlotBag0, cast(ubyte) equipmentSlotMainhand), itemSword);
    assert(sword !is null && sword.isEquipped);
    me.state.inventory.justEquipped = [sword];
    me.itemUse.applyEquipCooldowns();
    const saved = db.loadCooldowns(7);
    assert(saved.length == 1 && saved[0].spell == trinket, "the equip cooldown is saved as it starts");
}
