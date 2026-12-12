/// Bonuses shared by spell casts and the character sheet.
module dmangos.world.spells.power;

import std.typecons : Flag, No, Yes;

import dmangos.clientversion : isTbc;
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
