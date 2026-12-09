/**
 * 3.3.5a: an heirloom's stats grow with its wearer (patch 3.0.2). Its template names a
 * `ScalingStatDistribution.dbc` row (which stats, and each one's share) and a `ScalingStatValue` mask (which of
 * `ScalingStatValues.dbc`'s columns, by level, give the budget, armor, damage per second and spell power). The
 * wearer's level counts up to the row's highest. The rules are TrinityCore 3.3.5's `Player::_ApplyItemBonuses` and
 * `_ApplyWeaponDamage`: a stat is its share of the budget (shares of 10,000); armor, where the mask names some,
 * replaces the template's; a weapon's first damage is its damage per second times its speed, 30% either side of
 * that (20% for a two-handed one).
 */
module dmangos.world.character.heirlooms;

import dmangos.world.data.clientdata : GameTables, ScalingStatDistributionEntry, ScalingStatValuesEntry;
import dmangos.world.data.worlddata : ItemStat, ItemTemplate;

/// `proto` as a wearer of `level` has it: a copy with its scaled stats, armor and damage for an heirloom (kept, one
/// per template and level, per thread); `proto` itself for any other item.
const(ItemTemplate)* scaledForLevel(const ref GameTables tables, const(ItemTemplate)* proto, uint level)
{
    if (proto is null || !proto.scalingDistribution || !proto.scalingValue)
        return proto;
    const key = Key(proto, level);
    if (auto known = key in scaled)
        return *known;
    const distribution = byId(tables.scalingDistributions, proto.scalingDistribution);
    const values = distribution is null ? null
        : byLevel(tables.scalingValues, level < distribution.maxLevel ? level : distribution.maxLevel);
    if (values is null)
        return scaled[key] = proto;
    auto copy = new ItemTemplate;
    *copy = *proto;
    scale(*copy, *distribution, *values, proto.scalingValue);
    return scaled[key] = copy;
}

private const(T)* byId(T)(const(T)[] rows, uint id)
{
    foreach (ref row; rows)
        if (row.id == id)
            return &row;
    return null;
}

// ScalingStatValues.dbc's rows go by their level, not their id (level 80 is row 200;
// TrinityCore 3.3.5's `ScalingStatValuesfmt` indexes the second field).
private const(ScalingStatValuesEntry)* byLevel(const(ScalingStatValuesEntry)[] rows, uint level)
{
    foreach (ref row; rows)
        if (row.level == level)
            return &row;
    return null;
}

private struct Key
{
    const(ItemTemplate)* proto;
    uint level;
}

private const(ItemTemplate)*[Key] scaled;

/// The stats, armor and first damage of `item` from `distribution` and `values` by `mask`.
void scale(ref ItemTemplate item, const ref ScalingStatDistributionEntry distribution,
    const ref ScalingStatValuesEntry values, uint mask) pure nothrow @safe
{
    enum uint spellPowerStat = 45; // ITEM_MOD_SPELL_POWER
    item.details.stats = ItemStat.init;
    size_t n;
    const share = budget(values, mask);
    foreach (i, stat; distribution.stats)
        if (stat >= 0)
            item.details.stats[n++] = ItemStat(stat, cast(int)(share * distribution.shares[i] / 10_000));
    if (mask & 0x8000 && n < item.details.stats.length)
        item.details.stats[n++] = ItemStat(spellPowerStat, values.spellPower);
    if (const a = armor(values, mask))
        item.details.armor = a;
    if (const perSecond = dps(values, mask))
    {
        const average = perSecond * item.details.delay / 1000.0f;
        const spread = mask & (0x400 | 0x1000) ? 0.2f : 0.3f;
        item.details.damage[0].min = (1 - spread) * average;
        item.details.damage[0].max = (1 + spread) * average;
    }
}

private uint budget(const ref ScalingStatValuesEntry v, uint mask) pure nothrow @nogc @safe
{
    foreach (i, bit; [0x1u, 0x2, 0x4])
        if (mask & bit)
            return v.budget[i];
    return mask & 0x8 ? v.primaryBudget : mask & 0x10 ? v.budget[3] : mask & 0x40000 ? v.tertiaryBudget : 0;
}

private uint armor(const ref ScalingStatValuesEntry v, uint mask) pure nothrow @nogc @safe
{
    foreach (i; 0 .. 4)
        if (mask & (0x20u << i))
            return v.shoulderArmor[i];
    if (mask & 0x80000)
        return v.cloakArmor;
    foreach (i; 0 .. 4)
        if (mask & (0x100000u << i))
            return v.chestArmor[i];
    return 0;
}

private uint dps(const ref ScalingStatValuesEntry v, uint mask) pure nothrow @nogc @safe
{
    foreach (i; 0 .. 6)
        if (mask & (0x200u << i))
            return v.dps[i];
    return 0;
}

unittest
{
    // A one-handed weapon's (0x4 budget, 0x200 dps) with stamina and strength at half each, at level 10.
    ScalingStatDistributionEntry d;
    d.stats = -1;
    d.stats[0] = 7;
    d.stats[1] = 4;
    d.shares[0] = d.shares[1] = 5000;
    d.maxLevel = 80;
    ScalingStatValuesEntry v;
    v.budget[2] = 20;
    v.dps[0] = 10;
    v.cloakArmor = 99;
    ItemTemplate sword;
    sword.details.delay = 2000;
    sword.details.armor = 5;
    scale(sword, d, v, 0x4 | 0x200);
    assert(sword.details.stats[0] == ItemStat(7, 10) && sword.details.stats[1] == ItemStat(4, 10));
    assert(sword.details.stats[2] == ItemStat.init, "no third stat");
    assert(sword.details.armor == 5, "the mask names no armor");
    assert(sword.details.damage[0].min == 14 && sword.details.damage[0].max == 26, "20 average, 30% either side");
    ItemTemplate cloak;
    scale(cloak, d, v, 0x80000 | 0x8000);
    assert(cloak.details.armor == 99 && cloak.details.stats[2].type == 45);
}
