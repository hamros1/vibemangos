/**
 * A player's wear (`Durability`, a part of `Character`): by blows, by spells and by death.
 *
 * Each blow dealt or taken has a 0.5% chance to take a point of durability from a random worn item
 * (`Unit::DealDamage`), and a thrown weapon that does not stack loses one a throw. Death, the spirit healer and spells
 * take points or shares of what is worn or carried (CMaNGOS's `Player::DurabilityLossAll`, `DurabilityPointsLossAll`,
 * `DurabilityLoss`, `DurabilityPointsLoss`, and the spell effects `SPELL_EFFECT_DURABILITY_DAMAGE` and
 * `_DURABILITY_DAMAGE_PCT`). Repairs are the vendors' (`dmangos.world.character.itemhandlers`).
 *
 * An item loses points of durability, never below none nor (a negative loss mends it) above its most; a share of
 * it is at least one point. Broken, a worn item's stats go; mended from broken, they come back. "All" is what is
 * worn, and with the inventory also what is in the backpack and in each bag (a death's tenth only what is worn, the
 * spirit healer's quarter all of it; bags and keys have no durability).
 *
 * `SPELL_EFFECT_DURABILITY_DAMAGE` takes the effect's value from the equipment slot of its misc value, or from
 * everything worn (-1) or carried as well (-2), and tells the combat log (`SMSG_SPELLLOGEXECUTE`: the target, the
 * item's entry or -1, the points); `_PCT` takes the value as a percentage, silently. Only players wear.
 */
module dmangos.world.character.durability;

import std.typecons : Flag, No, Yes;
import dmangos.world.spells : SpellInfo;

/// An item's durability after losing `points` (negative: mended): between none and `max`.
uint durabilityAfter(uint now, uint max, int points) pure nothrow @nogc @safe
{
    const left = cast(long) now - points;
    return left < 0 ? 0 : left > max ? max : cast(uint) left;
}

/// The points a loss of `percent` (0.25: a quarter) of `max` takes: at least one.
int durabilityShare(uint max, double percent) pure nothrow @nogc @safe
{
    const points = cast(uint)(max * percent);
    return points < 1 ? 1 : points;
}

unittest
{
    assert(durabilityAfter(50, 60, 10) == 40 && durabilityAfter(5, 60, 10) == 0);
    assert(durabilityAfter(50, 60, -20) == 60, "mended, up to its most");
    assert(durabilityShare(60, 0.25) == 15 && durabilityShare(3, 0.10) == 1);
}

import dmangos.world.character : Character;
import dmangos.world.core.defines : equipmentSlotEnd, inventorySlotBag0, inventorySlotBagEnd, inventorySlotBagStart,
    inventorySlotItemEnd, inventorySlotItemStart;
import dmangos.world.character.inventory : Item, ItemState;
import dmangos.protocol.updatefields : ITEM_FIELD_DURABILITY, maxBagSize;

/// A player's wear: see the module documentation.
final class Durability
{
    import dmangos.world.character.roles : PlayerPresence;
    private PlayerPresence me;
    private Character character; // the whole player, for what takes it

    ///
    this(Character me)
    {
        this.me = me;
        this.character = me;
    }

    /// `item` loses `points` (negative: mended); broken or mended, a worn item's stats follow.
    void pointsLoss(Item item, int points)
    {
        if (item is null)
            return;
        const old = item.durability, now = durabilityAfter(old, item.maxDurability, points);
        if (now == old)
            return;
        item.values.set!ITEM_FIELD_DURABILITY(now);
        if ((now == 0 || old == 0) && item.isEquipped)
            me.state.inventory.equipmentChanged = true; // broken, or whole again: its stats go or come back
        me.state.inventory.setState(item, ItemState.changed);
    }

    /// `item` loses `percent` of its most durability (at least a point; none without durability).
    void loss(Item item, double percent)
    {
        if (item !is null && item.maxDurability)
            pointsLoss(item, durabilityShare(item.maxDurability, percent));
    }

    /// What it wears (and with `inventory` what it carries) loses `percent` of its durability.
    void lossAll(double percent, Flag!"inventory" inventory)
    {
        forEachWornOrCarried(inventory, (Item item) { loss(item, percent); });
        me.flushInventory(Yes.moneyChanged);
    }

    /// What it wears (and with `inventory` what it carries) loses `points` of durability.
    void pointsLossAll(int points, Flag!"inventory" inventory)
    {
        forEachWornOrCarried(inventory, (Item item) { pointsLoss(item, points); });
        me.flushInventory(Yes.moneyChanged);
    }

    /// The worn item in equipment `slot` loses `points` of durability (a thrown weapon that does not stack, thrown).
    void slotLoss(ubyte slot, uint points)
    {
        pointsLoss(me.state.inventory[inventorySlotBag0, slot], points);
        me.flushInventory();
    }

    /**
     * Damage dealt or taken: a chance in two hundred (`DurabilityLossChance.Damage`, 0.5%) that a worn item of a
     * random equipment slot loses a point of durability; broken, its stats go (CMaNGOS `Unit::DealDamage`,
     * `Player::DurabilityPointLossForEquipSlot`). A melee blow the player deals (`meleeDealt`) does not wear the
     * ranged weapon: patch 1.3.0 fixed "melee weapon abilities ... causing durability damage to ranged weapons"
     * (docs/research/rules-verification.md, 661).
     */
    void wearOnHit(Flag!"meleeDealt" meleeDealt = No.meleeDealt)
    {
        import std.random : uniform, uniform01;

        enum float chancePercent = 0.5f;
        if (me.state is null || uniform01(me.map.random) * 100 >= chancePercent)
            return;
        slotLoss(wornSlot(meleeDealt, uniform(0, equipmentSlotEnd - (meleeDealt ? 1 : 0), me.map.random)), 1);
    }

    /**
     * `SPELL_EFFECT_DURABILITY_DAMAGE` (`percent`: `_PCT`) of effect `i` of `spell` on this player: `value` points
     * (or percent) from the equipment slot of its misc value, or from all it wears (-1) or carries (-2).
     */
    package(dmangos.world) void damageEffect(const(SpellInfo)* spell, size_t i, int value, Flag!"percent" percent,
        ulong caster)
    {
        import dmangos.world.spells.casting : executeTarget;
        import dmangos.protocol.spell : executeLog;

        const slot = spell.miscValue[i];
        void log(int entry)
        {
            if (!percent)
                me.map.sendToWatchers(character, executeLog(caster, spell.id,
                    cast(uint) spell.effect[i], executeTarget(me.state.guid, entry, value)), Yes.includeSelf);
        }

        const carried = slot < -1 ? Yes.inventory : No.inventory;
        if (slot < 0)
        {
            if (percent)
                lossAll(value / 100.0, carried);
            else
                pointsLossAll(value, carried);
            return log(-1);
        }
        if (slot >= inventorySlotBagEnd || (percent && value <= 0))
            return;
        auto item = me.state.inventory[inventorySlotBag0, cast(ubyte) slot];
        if (item is null)
            return;
        log(cast(int) item.proto.entry);
        if (percent)
            loss(item, value / 100.0);
        else
            pointsLoss(item, value);
        me.flushInventory();
    }

    // Each item worn, and with `inventory` each carried (the backpack, the bags' contents).
    private void forEachWornOrCarried(bool inventory, scope void delegate(Item) dg)
    {
        foreach (ubyte slot; 0 .. equipmentSlotEnd)
            dg(me.state.inventory[inventorySlotBag0, slot]);
        if (!inventory)
            return;
        foreach (ubyte slot; inventorySlotItemStart .. inventorySlotItemEnd)
            dg(me.state.inventory[inventorySlotBag0, slot]);
        foreach (ubyte bag; inventorySlotBagStart .. inventorySlotBagEnd)
            if (me.state.inventory[inventorySlotBag0, bag] !is null)
                foreach (ubyte slot; 0 .. maxBagSize)
                    dg(me.state.inventory[bag, slot]);
    }
}

/// The equipment slot a wear roll `drawn` (0 .. the slots, less the ranged one for a melee blow dealt) picks.
ubyte wornSlot(bool meleeDealt, uint drawn) pure nothrow @nogc @safe
{
    import dmangos.world.core.defines : equipmentSlotRanged;

    return cast(ubyte)(meleeDealt && drawn >= equipmentSlotRanged ? drawn + 1 : drawn);
}

unittest
{
    import dmangos.world.core.defines : equipmentSlotEnd, equipmentSlotRanged;

    foreach (uint drawn; 0 .. equipmentSlotEnd - 1)
        assert(wornSlot(true, drawn) != equipmentSlotRanged && wornSlot(true, drawn) < equipmentSlotEnd);
    assert(wornSlot(false, equipmentSlotRanged) == equipmentSlotRanged, "taken, or a ranged blow: any slot");
}

/**
 * The spell effects on a warrior's sword (worn) and a second one in a bag: points from everything carried, logged;
 * a share from the main hand; and the spirit healer's quarter reaching into the bag.
 */
unittest
{
    import dmangos.world.core.defines : equipmentSlotMainhand, inventorySlotBag0;
    import dmangos.world.character.inventory : InventoryResult, ItemPosCount, itemPos;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.spells.ids : SpellEffect;
    import dmangos.world.tests.testclient;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    enum uint bagEntry = 91_401, wearAll = 91_402, wearHand = 91_403;
    context.worldData.items[bagEntry] = context.worldData.items[itemQuiver];
    context.worldData.items.edit(bagEntry).entry = bagEntry;
    context.worldData.items.edit(bagEntry).itemClass = 1; // a container, for anything
    context.worldData.items.edit(bagEntry).subClass = 0;
    with (context.worldData.spells)
    {
        byId[wearAll] = testSpell(wearAll, SpellEffect.durabilityDamage, 1, 5);
        byId.edit(wearAll).miscValue[0] = -2; // all worn and carried
        byId[wearHand] = testSpell(wearHand, SpellEffect.durabilityDamagePct, 1, 50);
        byId.edit(wearHand).miscValue[0] = equipmentSlotMainhand;
    }
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    auto me = anduin.session.character;
    auto inv = me.state.inventory;
    auto worn = inv.equipNew(itemPos(inventorySlotBag0, equipmentSlotMainhand), itemSword);
    assert(worn !is null && worn.proto.entry == itemSword && worn.durability == 20);
    assert(inv.equipNew(itemPos(inventorySlotBag0, 19), bagEntry) !is null);
    ItemPosCount[] dest;
    assert(inv.canStoreNew(19, 0, dest, itemSword, 1) == InventoryResult.ok);
    auto carried = inv.storeNew(dest, itemSword);
    assert(carried !is null && carried.durability == 20);
    anduin.read();

    me.spells.castSpell(context.worldData.spells.spell(wearAll), SpellTargets(TargetFlags.self, 0), Yes.triggered, 0);
    assert(worn.durability == 15 && carried.durability == 15, "worn and in the bag");
    auto r = ByteReader(bodyOf(anduin.read(), Opcode.SMSG_SPELLLOGEXECUTE));
    assert(r.readPackedGuid == me.state.guid && r.read!uint == wearAll && r.read!uint == 1
        && r.read!uint == SpellEffect.durabilityDamage && r.read!uint == 1);
    assert(r.read!ulong == me.state.guid && r.read!int == -1 && r.read!int == 5 && r.empty);

    me.spells.castSpell(context.worldData.spells.spell(wearHand), SpellTargets(TargetFlags.self, 0), Yes.triggered, 0);
    assert(worn.durability == 5 && carried.durability == 15, "half of its most, the main hand only");

    // The spirit healer's quarter: what is in the bag too (five points of twenty).
    me.durability.lossAll(0.25, Yes.inventory);
    assert(worn.durability == 0 && carried.durability == 10);
}
