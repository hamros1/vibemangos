/**
 * 3.3.5a's paladin's seals and judgements: each seal's blow at the paladin's attacks, and what the three Judgements do
 * with the seal that is on (their tooltips, Spell.dbc; the factors are theirs: `$AP` the attack power, `$SPH` the Holy
 * spell power, `$MWS` the main hand's speed in seconds, `$mw` to `$MW` its damage).
 */
module dmangos.content.classseals_wrath;

import dmangos.clientversion : byVersion;
import dmangos.content.itemprocs : percentOf;
import dmangos.scripting;

private enum uint holySchool = 1 << 1;
private enum uint sealOfRighteousness = 20_154, sealOfRighteousnessToo = 21_084, sealOfCommand = 20_375,
    sealOfVengeance = 31_801, sealOfCorruption = 53_736, sealOfBlood = 31_892, sealOfTheMartyr = 53_720;
/// The damage over time Vengeance's and Corruption's attacks apply.
private enum uint holyVengeance = 31_803, bloodCorruption = 53_742;

private enum uint bloodSwingCost = 32_221, martyrSwingCost = 53_718, bloodJudgementCost = 32_220, martyrJudgementCost = 53_725;

private immutable SpellRule[] wrathSealRules = [
    SpellRule(bloodSwingCost, harmsCaster: true), SpellRule(martyrSwingCost, harmsCaster: true),
    SpellRule(bloodJudgementCost, harmsCaster: true), SpellRule(martyrJudgementCost, harmsCaster: true),
];

immutable SpellRule[] spellRules = byVersion!(null, null, wrathSealRules);

/// Seal of Righteousness: "granting each melee attack ${$MWS*(0.022*$AP+0.044*$SPH)} additional Holy damage" (its
/// strike's own amount is 0).
@spell("spell_wrath_paladin_seal_of_righteousness") @wrathSpellIds(sealOfRighteousness, sealOfRighteousnessToo)
struct SealOfRighteousness
{
    enum uint strike = 25_742;

    void on(ref SpellContext it, const ref AuraProcced e)
    {
        if (e.effect != 0 || !e.byAlive)
            return it.refuse();
        const speed = it.swingTime(e.target) / 1000.0f;
        it.castProc(strike, e.by, cast(int)(speed * (0.022f * it.attackPower(e.target)
            + 0.044f * it.schoolPower(e.target, holySchool))));
    }
}

/**
 * Seal of Vengeance and of Corruption: "causing attacks to apply Holy Vengeance [Blood Corruption], which deals
 * ${(0.013*$SPH+0.025*$AP)*5} additional Holy damage over $31803d ... Once stacked to $31803u times, each of the
 * Paladin's attacks also deals $42463s1% weapon damage as additional Holy damage".
 */
@spell("spell_wrath_paladin_seal_of_vengeance") @wrathSpellIds(sealOfVengeance, sealOfCorruption)
struct SealOfVengeance
{
    enum uint vengeanceStrike = 42_463, corruptionStrike = 53_739;
    enum fullStacks = 5; // ($31803u)

    void on(ref SpellContext it, const ref AuraProcced e)
    {
        if (e.effect != 0 || !e.byAlive)
            return it.refuse();
        const vengeance = it.spellId == sealOfVengeance, dot = vengeance ? holyVengeance : bloodCorruption;
        const stacks = it.stacksBy(e.by, dot, e.target);
        const tick = cast(int)(0.013f * it.schoolPower(e.target, holySchool) + 0.025f * it.attackPower(e.target));
        it.castProc(dot, e.by, tick > 0 ? tick : 1);
        if (stacks >= fullStacks)
            it.castProc(vengeance ? vengeanceStrike : corruptionStrike, e.by);
    }
}

/// Seal of Blood and of the Martyr: "All melee attacks deal ${0.48*$mw} to ${0.48*$MW} additional Holy damage, but the
/// Paladin loses health equal to $s2% of the total damage inflicted".
@spell("spell_wrath_paladin_seal_of_blood") @wrathSpellIds(sealOfBlood, sealOfTheMartyr)
struct SealOfBlood
{
    enum uint bloodStrike = 31_893, martyrStrike = 53_719;
    enum weaponShare = 48;

    void on(ref SpellContext it, const ref AuraProcced e)
    {
        if (e.effect != 0 || !e.byAlive)
            return it.refuse();
        const blood = it.spellId == sealOfBlood;
        it.castProc(blood ? bloodStrike : martyrStrike, e.by);
        const cost = percentOf(percentOf(e.damage, weaponShare), it.auraAmount(e.target, it.spellId, 1));
        if (cost > 0)
            it.castProc(blood ? bloodSwingCost : martyrSwingCost, e.target, cost);
    }
}

/**
 * Judgement of Light, of Wisdom and of Justice: "Unleashes the energy of a Seal spell to judge an enemy for $20185d
 * [its debuff] ... Refer to individual Seals for additional Judgement effect. Only one Judgement per Paladin can be
 * active at any one time": the seal stays; its own judgement strikes, by the seal's tooltip ("Unleashing this Seal's
 * energy will ..."):
 * $(UL
 * $(LI Righteousness, Command: 20187's, 20467's own formula.)
 * $(LI Vengeance, Corruption: "${1+0.22*$SPH+0.14*$AP} Holy damage ... increased by 10% for each application of
 *   Holy Vengeance [Blood Corruption] on the target".)
 * $(LI Blood, the Martyr: "${0.26*$mw+0.11*$AP+0.18*$SPH} ... at the cost of health equal to 33% of the damage
 *   caused" (the weapon's 26% its effect's; the cost of its average, our estimate).)
 * $(LI Light, Wisdom, Justice: 54158's "${1+0.25*$SPH+0.16*$AP} Holy damage".))
 */
@spell("spell_wrath_paladin_judgement") @wrathSpellIds(20_271, 53_408, 53_407)
struct Judgement
{
    static immutable uint[2][] debuffs = [[20_271, 20_185], [53_408, 20_186], [53_407, 20_184]];
    /// Heart of the Crusader: "your Judgement spells will also increase the critical strike chance of all attacks made
    /// against that target by an additional $s1%": its rank's.
    static immutable uint[2][] crusader = [[20_335, 21_183], [20_336, 54_498], [20_337, 54_499]];
    /// Judgements of the Just: "your Judgement spells also reduce the melee attack speed of the target" (68055, by its
    /// first effect's amount).
    static immutable uint[] just = [53_695, 53_696];
    enum uint slowed = 68_055;

    void on(ref SpellContext it, const ref EffectHit e)
    {
        it.consume();
        const seal = it.ownAuraOfKind(e.caster, SpellTrait.seal);
        if (!seal || !it.alive(e.target))
            return;
        foreach (ref d; debuffs) // one Judgement of this paladin's on it
            it.removeAuraBy(e.target, d[1], e.caster);
        foreach (ref d; debuffs)
            if (d[0] == it.spellId)
                it.castBy(e.caster, d[1], e.target);
        foreach (ref rank; crusader)
            if (it.hasAura(e.caster, rank[0]))
                it.castBy(e.caster, rank[1], e.target);
        foreach (rank; just)
            if (it.hasAura(e.caster, rank))
            {
                it.castBy(e.caster, slowed, e.target);
                break;
            }
        strike(it, e, seal);
    }

    /// What `seal` strikes with.
    private static void strike(ref SpellContext it, const ref EffectHit e, uint seal)
    {
        enum uint righteousness = 20_187, command = 20_467, vengeance = 31_804, corruption = 53_733, blood = 31_898,
            martyr = 53_726, other = 54_158;
        const sp = it.schoolPower(e.caster, holySchool), ap = it.attackPower(e.caster);
        switch (seal)
        {
        case sealOfRighteousness, sealOfRighteousnessToo:
            it.castBy(e.caster, righteousness, e.target);
            break;
        case sealOfCommand:
            it.castBy(e.caster, command, e.target);
            break;
        case sealOfVengeance, sealOfCorruption:
            const stacks = it.stacksBy(e.target, seal == sealOfVengeance ? holyVengeance : bloodCorruption, e.caster);
            hit(it, e, seal == sealOfVengeance ? vengeance : corruption,
                cast(int)((1 + 0.22f * sp + 0.14f * ap) * (1 + 0.1f * stacks)));
            break;
        case sealOfBlood, sealOfTheMartyr:
            const amount = cast(int)(0.11f * ap + 0.18f * sp);
            const cost = cast(int)((it.swingDamage(e.caster) * 0.26f + amount) * 33 / 100);
            if (cost > 0)
                it.castCustom(e.caster, seal == sealOfBlood ? bloodJudgementCost : martyrJudgementCost, e.caster, [cost, 0, 0]);
            hit(it, e, seal == sealOfBlood ? blood : martyr, amount);
            break;
        default:
            hit(it, e, other, cast(int)(1 + 0.25f * sp + 0.16f * ap));
            break;
        }
    }

    /// The paladin's `spell` at the target for `amount` (none: the spell's own).
    private static void hit(ref SpellContext it, const ref EffectHit e, uint spell, int amount)
    {
        if (amount)
            it.castCustom(e.caster, spell, e.target, [amount, 0, 0]);
        else
            it.castBy(e.caster, spell, e.target);
    }
}
