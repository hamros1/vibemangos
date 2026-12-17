/**
 * 3.3.5a's Mixology (53042): "You receive an increased effect and duration when you drink any elixir or flask you are able
 * to make" (its tooltip). An elixir's aura names the spell that makes it (the trigger of its first effect, Spell.dbc);
 * how much more it gives is in no client data: the amounts are TrinityCore 3.3.5's (upstream only).
 */
module dmangos.world.spells.mixology;

import dmangos.clientversion : isWotlk;
import dmangos.world.character : Character;
import dmangos.world.spells : SpellInfo;

/// What an elixir or flask `spell` gives more: a percent of each effect, and so much of each besides.
private struct Mix { uint spell; int percent; int[3] flat; }

private immutable Mix[] mixes = [
    // a share of what they give
    { 3219, 100 }, { 24_363, 100 }, // Weak Troll's Blood, Mageblood
    { 21_920, 80 }, { 53_752, 80 }, { 62_380, 80 }, // Frost Power, the lesser flasks
    { 673, 50 }, { 2367, 50 }, { 2374, 50 }, { 3223, 50 }, { 11_474, 50 }, { 17_537, 50 }, { 24_361, 50 },
    { 26_276, 50 }, { 33_720, 50 }, { 39_626, 50 }, { 54_494, 50 }, { 17_626, 50 }, { 28_520, 50 }, { 53_758, 50 },
    { 63_729, 50 },
    // armor and health
    { 53_763, 0, [280, 280, 280] }, { 28_502, 0, [200, 200, 200] }, { 11_349, 0, [140, 140, 140] },
    { 11_348, 0, [140, 140, 140] }, { 3593, 0, [100, 100, 100] }, { 3220, 0, [70, 70, 70] },
    { 2378, 0, [15, 15, 15] }, { 53_751, 0, [160, 0, 0] }, { 39_625, 0, [116, 6, 0] }, { 28_518, 0, [210, 5, 0] },
    // attack and spell power
    { 53_760, 0, [82, 82, 82] }, { 11_406, 0, [50, 50, 50] }, { 53_755, 0, [47, 47, 47] }, { 53_746, 0, [32, 32, 32] },
    { 28_493, 0, [29, 29, 29] }, { 28_501, 0, [29, 29, 29] }, { 28_503, 0, [29, 29, 29] }, { 17_628, 0, [23, 23, 23] },
    { 28_521, 0, [23, 23, 23] }, { 28_540, 0, [23, 23, 23] }, { 33_721, 0, [23, 23, 23] }, { 11_390, 0, [12, 12, 12] },
    { 28_491, 0, [9, 9, 9] }, { 7844, 0, [6, 6, 6] }, { 38_954, 0, [40, 40, 0] }, { 54_452, 0, [13, 13, 8] },
    { 17_539, 0, [19, 19, 5] },
    // stats and ratings
    { 60_347, 0, [27, 27, 27] }, { 28_497, 0, [20, 20, 20] }, { 17_627, 0, [20, 20, 20] }, { 53_747, 0, [20, 20, 20] },
    { 53_748, 0, [20, 20, 20] }, { 54_212, 0, [20, 20, 20] }, { 60_340, 0, [20, 20, 20] }, { 60_341, 0, [20, 20, 20] },
    { 60_343, 0, [20, 20, 20] }, { 60_344, 0, [20, 20, 20] }, { 60_345, 0, [20, 20, 20] }, { 60_346, 0, [20, 20, 20] },
    { 17_629, 0, [17, 17, 17] }, { 28_490, 0, [15, 15, 15] }, { 28_519, 0, [13, 13, 13] }, { 11_334, 0, [11, 11, 11] },
    { 11_405, 0, [11, 11, 11] }, { 11_328, 0, [10, 10, 10] }, { 11_396, 0, [10, 10, 10] }, { 17_535, 0, [10, 10, 10] },
    { 39_628, 0, [10, 10, 10] }, { 53_764, 0, [10, 10, 10] }, { 39_627, 0, [8, 8, 8] }, { 53_749, 0, [8, 8, 8] },
    { 28_509, 0, [6, 6, 6] }, { 33_726, 0, [6, 6, 6] }, { 3160, 0, [5, 5, 5] }, { 3164, 0, [5, 5, 5] },
    { 3166, 0, [5, 5, 5] }, { 17_538, 0, [5, 5, 5] }, { 8212, 0, [5, 0, 0] }, { 3222, 0, [4, 4, 4] },
    { 42_735, 0, [4, 4, 4] }, { 28_514, 0, [-10, -10, -10] },
];

/// Whether `me` mixes `spell` better than others: an elixir or flask it can make, Mixology known.
private const(Mix)* mixOf(Character me, const(SpellInfo)* spell)
{
    enum uint mixology = 53_042, potions = 13; // (the spell family)
    if (spell.casting.spellFamilyName != potions || me.state.auras.find(mixology) is null)
        return null;
    const maker = spell.triggerSpell[0];
    if (!maker || !me.state.knowsSpell(maker))
        return null;
    foreach (ref mix; mixes)
        if (mix.spell == spell.id)
            return &mix;
    return null;
}

/// `me` drinks `spell`: its `amounts` and its duration `ms`, longer as long again.
package void mixed(Character me, const(SpellInfo)* spell, ref int[3] amounts, ref int ms)
{
    static if (isWotlk)
        if (const mix = mixOf(me, spell))
        {
            foreach (i, ref amount; amounts)
                if (amount)
                    amount += amount * mix.percent / 100 + mix.flat[i];
            if (ms > 0)
                ms *= 2;
        }
}

unittest
{
    foreach (i, ref mix; mixes)
        foreach (ref other; mixes[i + 1 .. $])
            assert(mix.spell != other.spell);
}
