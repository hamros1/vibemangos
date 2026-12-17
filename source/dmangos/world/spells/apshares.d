/**
 * 3.3.5a's attack power in spells whose tooltip names no number for it ("Damage increased by attack power"): the shares
 * that CMaNGOS's and TrinityCore's tables of the spells' bonuses agree on. A tooltip's own formula
 * (`dmangos.world.spells.tooltipformula`) goes before them.
 */
module dmangos.world.spells.apshares;

import dmangos.clientversion : isWotlk;
import dmangos.world.spells : SpellInfo;
import dmangos.world.spells.classspells : ofFamily, SpellFamily;

private enum ulong word2 = 1UL << 32;

private struct Share
{
    SpellFamily family;
    ulong flags;
    float[3] each; /// of each effect
}

private immutable Share[] shares = [
    Share(SpellFamily.warrior, 0x80, [0.12f, 0, 0]),                  // Thunder Clap
    Share(SpellFamily.druid, 0x10_0000 * word2, [0.063f, 0, 0]),      // Swipe (Bear)
    Share(SpellFamily.druid, 0x100 * word2, [0.01f, 0.01f, 0]),       // Lacerate's bleed and blow
    Share(SpellFamily.paladin, 0x40 * word2, [0, 0.056f, 0]),         // Holy Shield
    Share(SpellFamily.deathKnight, 0x2, [0.1f, 0, 0]),                // Icy Touch
    Share(SpellFamily.deathKnight, 0x2 * word2, [0, 0.2f, 0]),        // Howling Blast
    Share(SpellFamily.deathKnight, 0x4_0000, [0.06f, 0, 0]),          // Blood Boil
    Share(SpellFamily.deathKnight, 0x20, [0.0475f, 0, 0]),            // Death and Decay, each second
    Share(SpellFamily.deathKnight, 0x2000, [0.15f, 0, 0]),            // Death Coil
];

private struct Own
{
    uint spell;
    float[3] each;
}

private immutable Own[] owns = [
    Own(61_491, [0, 0.12f, 0]), // Intercept's blow
    Own(58_621, [0.08f, 0, 0]), // Glyph of Chains of Ice
    Own(58_859, [0.15f, 0, 0]), // the Spirit Wolves' Spirit Bite
    Own(9007, [0.03f, 0, 0]), Own(9824, [0.03f, 0, 0]), Own(9826, [0.03f, 0, 0]), Own(27_007, [0.03f, 0, 0]),
    Own(49_804, [0.03f, 0, 0]), // Pounce Bleed, each tick
];

/// The hunter's pets' abilities, all their ranks (CMaNGOS's table alone has them).
private struct PetShare
{
    float share;
    uint[] spells;
}

private immutable PetShare[] petShares = [
    // Bad Attitude, Bite, Claw, Demoralizing Screech, Gore, Monstrous Bite, Pin, Ravage, Savage Rend, Smack,
    // Snatch, Stampede, Swipe, Tendon Rip, Venom Web Spray, Wolverine Bite
    PetShare(0.07f, [3009, 3010, 16_827, 16_828, 16_829, 16_830, 16_831, 16_832, 17_253, 17_255, 17_256, 17_257,
        17_258, 17_259, 17_260, 17_261, 24_423, 24_577, 24_578, 24_579, 27_049, 27_050, 27_051, 35_290, 35_291,
        35_292, 35_293, 35_294, 35_295, 49_966, 49_967, 49_968, 49_969, 49_970, 49_971, 49_972, 49_973, 49_974,
        50_245, 50_256, 50_271, 50_433, 50_498, 50_518, 50_541, 52_395, 52_396, 52_397, 52_398, 52_399, 52_471,
        52_472, 52_473, 52_474, 52_475, 52_476, 53_508, 53_526, 53_528, 53_529, 53_532, 53_533, 53_537, 53_538,
        53_540, 53_542, 53_543, 53_544, 53_545, 53_546, 53_547, 53_548, 53_558, 53_559, 53_560, 53_561, 53_562,
        53_571, 53_572, 53_573, 53_578, 53_579, 53_580, 53_581, 53_582, 54_680, 54_706, 55_487, 55_495, 55_496,
        55_497, 55_498, 55_499, 55_505, 55_506, 55_507, 55_508, 55_509, 57_386, 57_389, 57_390, 57_391, 57_392,
        57_393]),
    // Acid Spit, Barrel Toss, Fire Breath, Froststorm Breath, Lava Breath, Lightning Breath, Nether Shock,
    // Poison Spit, Serenity Dust, Sonic Blast, Spore Cloud, Sting
    PetShare(0.049f, [24_844, 25_008, 25_009, 25_010, 25_011, 25_012, 34_889, 35_323, 35_387, 35_389, 35_392,
        50_274, 50_318, 50_479, 50_519, 52_012, 52_013, 52_014, 52_015, 52_016, 53_564, 53_565, 53_566, 53_567,
        53_568, 53_584, 53_586, 53_587, 53_588, 53_589, 53_593, 53_594, 53_596, 53_597, 53_598, 54_644, 55_482,
        55_483, 55_484, 55_485, 55_488, 55_489, 55_490, 55_491, 55_492, 55_555, 55_556, 55_557, 55_749, 55_750,
        55_751, 55_752, 55_753, 55_754, 56_626, 56_627, 56_628, 56_629, 56_630, 56_631, 58_604, 58_607, 58_608,
        58_609, 58_610, 58_611, 62_347, 64_376, 64_377]),
    // Spirit Strike
    PetShare(0.04f, [61_193, 61_194, 61_195, 61_196, 61_197, 61_198]),
    // Thunderstomp
    PetShare(0.0245f, [63_900]),
    // Rake
    PetShare(0.0175f, [59_881, 59_882, 59_883, 59_884, 59_885, 59_886]),
    // Scorpid Poison
    PetShare(0.014f, [24_583, 24_586, 24_587, 24_640, 27_060, 55_728]),
];

/// The share of the attack power in effect `i` of `spell`, which hurts; 0 for another.
float attackPowerShare(const(SpellInfo)* spell, size_t i) pure nothrow @nogc @safe
{
    if (!isWotlk || !hurts(spell, i))
        return 0;
    foreach (ref own; owns)
        if (own.spell == spell.id)
            return own.each[i];
    if (spell.casting.spellFamilyName == SpellFamily.hunter)
    {
        enum ulong petAbility = 0x1000_0000 * word2;
        if (spell.casting.spellFamilyFlags & petAbility)
            foreach (ref pet; petShares)
                foreach (id; pet.spells)
                    if (id == spell.id)
                        return pet.share;
        return 0;
    }
    foreach (ref share; shares)
        if (ofFamily(spell, share.family, share.flags))
            return share.each[i];
    return 0;
}

/// Whether effect `i` of `spell` is damage: a blow, a tick, a shield's.
private bool hurts(const(SpellInfo)* spell, size_t i) pure nothrow @nogc @safe
{
    import dmangos.world.spells.ids : AuraType, SpellEffect;

    const type = spell.casting.applyAuraName[i];
    switch (spell.effect[i])
    {
    case SpellEffect.schoolDamage: return true;
    case SpellEffect.dummy: return (spell.casting.spellFamilyFlags & 0x2000) != 0; // Death Coil: 47632 deals it
    default:
        return type == AuraType.periodicDamage || type == AuraType.procTriggerDamage || type == AuraType.periodicDummy;
    }
}
