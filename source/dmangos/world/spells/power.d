/// Bonuses shared by spell casts and the character sheet.
module dmangos.world.spells.power;

import std.typecons : Flag, No, Yes;

import dmangos.clientversion : isTbc, isWotlk;
import dmangos.world.character.stats : PlayerStats, Stat;
import dmangos.world.objects : UpdateValues;
import dmangos.world.objects.updatefields : UNIT_FIELD_STAT0;
import dmangos.world.spells.auras : AuraSet, AuraType;

package(dmangos.world) int damagePower(const ref PlayerStats stats, const ref UpdateValues values,
    const ref AuraSet auras, int schoolMask)
{
    return cast(int)((stats.spellPower + auras.totalByMiscMask(AuraType.modDamageDone, schoolMask)
        + statShare(values, auras, AuraType.modSpellDamageOfStatPercent, schoolMask)
        + stats.attackPower * auras.totalByMiscMask(AuraType.modSpellDamageOfAttackPower, schoolMask) / 100)
        * auras.multiplier(AuraType.modSpellPowerPercent)); // (a Forever realm's Blood Fury)
}

package(dmangos.world) int healingPower(const ref PlayerStats stats, const ref UpdateValues values,
    const ref AuraSet auras)
{
    return cast(int)((stats.spellPower + auras.total(AuraType.modHealingDone)
        + statShare(values, auras, AuraType.modSpellHealingOfStatPercent, -1)
        + stats.attackPower * auras.total(AuraType.modSpellHealingOfAttackPower) / 100)
        * auras.multiplier(AuraType.modSpellPowerPercent));
}

/// What auras make of a spell's cost.
struct CostChange
{
    int flat;    /// `SPELL_AURA_MOD_POWER_COST_SCHOOL` (73: Burst of Knowledge's 100 less mana)
    int percent; /// `SPELL_AURA_MOD_POWER_COST_SCHOOL_PCT` (72: the Spirit of Redemption's free holy spells)
}

/**
 * What `auras` change of the cost of a spell of `school` paid with `powerType`. 3.3.5a's auras name the powers they are
 * about by their second misc value, a bit each (Owl's Focus's 4 is focus, Divine Illumination's 1 mana): the others'
 * costs stay.
 */
CostChange costChange(const ref AuraSet auras, uint school, uint powerType)
{
    CostChange change;
    if (school >= 7)
        return change;
    foreach (aura; auras.list)
        foreach (i; 0 .. 3)
        {
            const type = aura.type(i);
            if ((type != AuraType.modPowerCostSchool && type != AuraType.modPowerCostSchoolPct)
                    || !(aura.effects & (1 << i)) || !(aura.misc(i) & (1 << school)))
                continue;
            static if (isWotlk)
                if (powerType < 7 && !(aura.spell.casting.miscValueB[i] & (1 << powerType)))
                    continue;
            const amount = aura.amount[i] * cast(int) aura.stacks;
            if (type == AuraType.modPowerCostSchool)
                change.flat += amount;
            else
                change.percent += amount;
        }
    return change;
}

/// The client's own count of what its spells cost, by school (`UNIT_FIELD_POWER_COST_MODIFIER`, `_MULTIPLIER`): without
/// them it greys a spell out, or lets one be cast that the server refuses.
package(dmangos.world) void setCostFields(ref UpdateValues values, const ref AuraSet auras, uint powerType)
{
    foreach (school; 0 .. 7)
    {
        const change = costChange(auras, school, powerType);
        values.setPowerCost(school, change.flat, change.percent / 100.0f);
    }
}

private int statShare(const ref UpdateValues values, const ref AuraSet auras, AuraType type, int schoolMask)
{
    static if (isTbc)
    {
        // Both expansion Spell.dbcs: damage (174) has a school mask then a stat, healing (175)
        // has the stat in its first misc field (Spiritual Guidance and Lunar Guidance).
        float power = 0;
        foreach (aura; auras.list)
            foreach (i; 0 .. 3)
            {
                if (!(aura.effects & (1 << i)) || aura.type(i) != type)
                    continue;
                if (type == AuraType.modSpellDamageOfStatPercent && !(aura.misc(i) & schoolMask))
                    continue;
                const stat = type == AuraType.modSpellHealingOfStatPercent ? aura.misc(i) : aura.spell.casting.miscValueB[i];
                if (stat >= 0 && stat <= Stat.spirit)
                    power += cast(int) values.get!UNIT_FIELD_STAT0(stat) * aura.amount[i] / 100.0f;
            }
        return cast(int) power;
    }
    else
    {
        // The 1.12.1 effects always take their share from spirit.
        const percent = type == AuraType.modSpellHealingOfStatPercent ? auras.total(type) : auras.totalByMiscMask(type, schoolMask);
        return percent > 0 ? cast(int)(values.get!UNIT_FIELD_STAT0(Stat.spirit) * percent / 100.0f) : 0;
    }
}

unittest
{
    import dmangos.world.objects.updatefields : TypeId;
    import dmangos.world.spells : SpellEffect, SpellInfo;
    import dmangos.world.spells.auras : makeAura;

    auto spell = new SpellInfo;
    spell.effect[] = SpellEffect.applyAura;
    spell.casting.applyAuraName = [AuraType.modSpellDamageOfStatPercent, AuraType.modSpellHealingOfStatPercent,
        AuraType.modSpellDamageOfAttackPower];
    spell.miscValue = [4, Stat.spirit, 4];
    spell.casting.miscValueB[0] = Stat.spirit;
    AuraSet auras;
    auras.list ~= makeAura(spell, 1, 60, -1, Yes.positive, [5, 10, 10]);
    PlayerStats stats;
    stats.spellPower = 7;
    stats.attackPower = 100;
    auto values = UpdateValues(TypeId.player);
    values.set!UNIT_FIELD_STAT0(Stat.spirit, 100);
    assert(damagePower(stats, values, auras, 4) == 22);
    assert(damagePower(stats, values, auras, 8) == 7);
    assert(healingPower(stats, values, auras) == 17);
}

/// Burst of Knowledge takes 100 mana off a spell of any school but the physical; on 3.3.5a nothing off an energy cost.
unittest
{
    import dmangos.world.spells : SpellEffect, SpellInfo;
    import dmangos.world.spells.auras : makeAura;

    auto spell = new SpellInfo;
    spell.effect[0] = SpellEffect.applyAura;
    spell.casting.applyAuraName[0] = AuraType.modPowerCostSchool;
    spell.miscValue[0] = 126;
    spell.casting.miscValueB[0] = 1;
    AuraSet auras;
    auras.list ~= makeAura(spell, 1, 60, -1, Yes.positive, [-100, 0, 0]);
    assert(costChange(auras, 2, 0) == CostChange(-100, 0) && costChange(auras, 0, 0) == CostChange.init);
    assert(costChange(auras, 2, 3).flat == (isWotlk ? 0 : -100));
}
