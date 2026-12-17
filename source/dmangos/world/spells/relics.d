/**
 * Relics that add spell power to some spells: "Increases healing done by Lesser Healing Wave by up to $s1", "Increases
 * the spell power of your Starfire spell by $s1" (the tooltips of 1.12's, 2.4.3's and 3.3.5a's idols, librams and
 * totems).
 *
 * Their auras are one of two kinds. An override class script (112) names by its misc value what it affects, the same in
 * every version and for every relic of a kind, so these are found by that (`scripted`). A dummy (4) says it in its
 * tooltip alone: in the data its mask is none (1.12, 2.4.3) or often another spell's (3.3.5a: Libram of Tolerance's
 * Holy Light has 0x10), so these are listed (`tooltips`). The amount is added to the spell power the spell is cast with,
 * before the coefficient, as "by up to" says.
 *
 * Not here: the arena's Librams of Justice (60656 ..) and the Libram of Divine Purpose (43743), whose second effect is
 * the amount itself, by the coefficient already, as a modifier of the spell (an ordinary aura 107).
 */
module dmangos.world.spells.relics;

import dmangos.clientversion : isTbc;
import dmangos.world.spells : SpellInfo;
import dmangos.world.spells.caster : Caster;
import dmangos.world.spells.ids : AuraType;

/// What a relic adds its amount to: the spells of `family` (`SpellFamilyName`) with a flag of `mask`.
private struct Relic
{
    uint by; /// the class script's number, or the relic's spell
    uint family;
    ulong mask;
    bool heals;
    bool periodicOnly; /// "the periodic healing of"
}

private enum : uint { druid = 7, paladin = 10, shaman = 11 }

private enum ulong lesserHealingWave = 0x80, healingWave = 0x40, rejuvenation = 0x10, lifebloom = 0x10_0000_0000,
    nourish = 0x200_0000_0000_0000, shocks = 0x9010_0000, lightning = 0x3, moonfire = 0x2, starfire = 0x4,
    insectSwarm = 0x20_0000, consecration = 0x20, exorcismAndHolyWrath = 0x2_0000_0000 | 0x20_0000_0000_0000;

/// The heals themselves: 1.12's Holy Light and Flash of Light heal by a spell of their own, with a flag of its own.
private enum ulong holyLight = isTbc ? 0x8000_0000 : 0x4000, flashOfLight = isTbc ? 0x4000_0000 : 0x2000;

private immutable Relic[] scripted = [
    Relic(3736, shaman, lesserHealingWave, heals: true),
    Relic(4415, druid, rejuvenation, heals: true), Relic(4953, druid, rejuvenation, heals: true),
    Relic(4418, shaman, shocks),
    Relic(4554, shaman, lightning), Relic(5142, shaman, lightning), Relic(6008, shaman, lightning),
    Relic(8627, shaman, lightning),
    Relic(4555, druid, moonfire), Relic(5148, druid, starfire),
    Relic(5147, paladin, consecration),
];

private immutable Relic[] tooltips = [
    Relic(28_851, paladin, flashOfLight, heals: true), // Libram of Light
    Relic(28_853, paladin, flashOfLight, heals: true), // Libram of Divinity
    Relic(32_403, paladin, flashOfLight, heals: true), // Blessed Book of Nagrand
    Relic(34_231, paladin, holyLight, heals: true),    // Libram of the Lightbringer
    Relic(60_792, paladin, holyLight, heals: true),    // Libram of Tolerance
    Relic(64_956, paladin, holyLight, heals: true),    // Libram of the Resolute
    Relic(33_695, paladin, exorcismAndHolyWrath),      // Libram of Wracking
    Relic(34_294, shaman, healingWave, heals: true),   // Totem of Spontaneous Regrowth
    Relic(34_246, druid, lifebloom, heals: true, periodicOnly: true), // Idol of the Emerald Queen
    Relic(60_779, druid, lifebloom, heals: true, periodicOnly: true), // Idol of Lush Moss
    Relic(64_949, druid, nourish, heals: true),        // Idol of the Flourishing Life
    Relic(64_950, druid, insectSwarm),                 // Idol of the Crying Wind
];

/// What `auras`' relics add to the power `spell` heals (`heal`) or deals damage with, directly or over time.
int relicBonus(A)(const ref A auras, const(SpellInfo)* spell, bool heal, bool periodic = false)
{
    if (!spell.casting.spellFamilyFlags)
        return 0;
    int bonus;
    foreach (aura; auras.list)
        foreach (i; 0 .. 3)
        {
            if (!(aura.effects & (1 << i)))
                continue;
            const type = aura.type(i);
            if (type != AuraType.dummy && type != AuraType.overrideClassScripts)
                continue;
            const script = type == AuraType.overrideClassScripts;
            foreach (ref relic; script ? scripted : tooltips)
                if (relic.by == (script ? cast(uint) aura.misc(i) : aura.spell.id) && relic.heals == heal
                        && relic.family == spell.casting.spellFamilyName && (relic.mask & spell.casting.spellFamilyFlags)
                        && (periodic || !relic.periodicOnly))
                    bonus += aura.amount[i];
        }
    return bonus;
}

/// ditto, of a caster's.
int relicBonus(ref Caster caster, const(SpellInfo)* spell, bool heal, bool periodic = false)
{
    auto auras = caster.unit.auraSet;
    return auras is null ? 0 : relicBonus(*auras, spell, heal: heal, periodic: periodic);
}

/// The Totem of Life for Lesser Healing Wave alone, as healing; the Idol of the Emerald Queen for Lifebloom's ticks.
unittest
{
    import dmangos.world.spells.auras : Aura;

    static struct Auras { const(Aura)[] list; }
    static Aura worn(uint spell, AuraType type, int misc, int amount)
    {
        auto info = new SpellInfo;
        info.id = spell;
        info.casting.applyAuraName[0] = type;
        info.miscValue[0] = misc;
        auto aura = new Aura;
        aura.spell = info;
        aura.effects = 1;
        aura.amount[0] = amount;
        return aura;
    }

    static SpellInfo of(uint family, ulong flags)
    {
        SpellInfo spell;
        spell.casting.spellFamilyName = family;
        spell.casting.spellFamilyFlags = flags;
        return spell;
    }

    const auras = Auras([worn(27_855, AuraType.overrideClassScripts, 3736, 80), worn(34_246, AuraType.dummy, 0, 88)]);
    const lesser = of(shaman, lesserHealingWave), wave = of(shaman, healingWave), bloom = of(druid, lifebloom);
    assert(relicBonus(auras, &lesser, heal: true) == 80 && relicBonus(auras, &wave, heal: true) == 0);
    assert(relicBonus(auras, &lesser, heal: false) == 0);
    assert(relicBonus(auras, &bloom, heal: true) == 0 && relicBonus(auras, &bloom, heal: true, periodic: true) == 88);
}
