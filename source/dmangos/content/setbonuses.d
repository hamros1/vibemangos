/**
 * The set bonuses, and the class trinkets of the Ashtongue and of the druid's forms, whose aura names no spell: the
 * tooltip of each (Spell.dbc) gives what it does and how often, the world database's `spell_proc` on which spells. On
 * every version that has them; those that change an amount the server works out are in `dmangos.world.spells.setbonuses`.
 */
module dmangos.content.setbonuses;

import dmangos.content.itemprocs : druid, hunter, mage, paladin, percentOf, priest, rogue, shaman, warlock, warrior;
import dmangos.scripting;

/// The forms a druid's aura stands for.
package enum : uint { catForm = 768, bearForm = 5487, direBearForm = 9634, moonkinForm = 24_858, treeOfLife = 33_891 }

package bool isBear(ref SpellContext it, EntityRef who)
{
    return it.hasAura(who, bearForm) || it.hasAura(who, direBearForm);
}

/// Garments of the Oracle: "20% chance that your heals on others will also heal you 10% of the amount healed."
@spell("spell_shared_set_oracle_healing") @spellIds(26_169)
struct OracleHealing
{
    enum uint heal = 26_170;
    enum int share = 10;

    void on(ref SpellContext it, const ref AuraProcced e)
    {
        const healed = percentOf(e.damage, share);
        if (!e.by || e.by == e.target || healed <= 0)
            return it.refuse();
        it.consume();
        it.castCustom(e.target, heal, e.target, [healed, 0, 0]);
    }
}

/// The Dreamwalker Raiment: "On Healing Touch critical hits, you regain 30% of the mana cost of the spell."
@spell("spell_shared_set_exhilarate") @spellIds(28_719)
struct Exhilarate
{
    enum uint mana = 28_742;
    enum int share = 30;

    void on(ref SpellContext it, const ref AuraProcced e)
    {
        const back = e.spell ? percentOf(it.costOf(e.target, e.spell), share) : 0;
        if (back <= 0)
            return it.refuse();
        it.consume();
        it.castCustom(e.target, mana, e.target, [back, 0, 0]);
    }
}

/// Redemption Armor: "a chance to imbue your target with Holy Power", of the kind its class can use.
@spell("spell_shared_set_holy_power") @spellIds(28_789)
struct HolyPower
{
    enum uint armor = 28_790, attackPower = 28_791, spellPower = 28_793, manaRegeneration = 28_795;

    void on(ref SpellContext it, const ref AuraProcced e)
    {
        if (!e.by)
            return it.refuse();
        it.consume();
        switch (it.classOf(e.by))
        {
        case warrior: return cast(void) it.castSpell(e.target, armor, e.by);
        case hunter, rogue: return cast(void) it.castSpell(e.target, attackPower, e.by);
        case mage, warlock: return cast(void) it.castSpell(e.target, spellPower, e.by);
        case paladin, priest, shaman, druid: return cast(void) it.castSpell(e.target, manaRegeneration, e.by);
        default: return;
        }
    }
}

/// The Dreamwalker Raiment: "Your Rejuvenation ticks have a chance to restore 60 mana, 8 energy, or 2 rage to your
/// target", whichever it uses now.
@spell("spell_shared_set_dreamwalker_rejuvenation") @spellIds(28_716)
struct DreamwalkerRejuvenation
{
    enum uint mana = 28_722, rage = 28_723, energy = 28_724;

    void on(ref SpellContext it, const ref AuraProcced e)
    {
        if (!e.by)
            return it.refuse();
        it.consume();
        const kind = it.classOf(e.by);
        const given = kind == warrior || isBear(it, e.by) ? rage : kind == rogue || it.hasAura(e.by, catForm) ? energy
            : it.maxPower(e.by, Power.mana) > 0 ? mana : 0;
        if (given)
            it.castSpell(e.target, given, e.by);
    }
}

/// What a class trinket does by the spell that set it off: a heal, or one of a school.
private struct Outcome
{
    uint aura;
    uint school; /// the schools' mask; 0: a heal
    uint percent;
    uint spell;
    bool atOther;
}

private enum uint physical = 0x1, nature = 0x8, arcane = 0x40, any = 0x7F;

private immutable Outcome[] outcomes = [
    // the priest's: Renew, Shadow Word: Pain (their chance the aura's own)
    Outcome(40_438, 0, 100, 40_440), Outcome(40_438, any, 100, 40_441),
    // the druid's: Rejuvenation, Mangle, Starfire
    Outcome(40_442, 0, 25, 40_446), Outcome(40_442, physical, 40, 40_452), Outcome(40_442, arcane, 25, 40_445),
    // the shaman's: Lesser Healing Wave, Lightning Bolt, Stormstrike
    Outcome(40_463, 0, 10, 40_465), Outcome(40_463, nature, 15, 40_465), Outcome(40_463, physical, 50, 40_466),
    // the paladin's: Flash of Light and Holy Light, the Judgements
    Outcome(40_470, 0, 15, 40_471, atOther: true), Outcome(40_470, any, 50, 40_472, atOther: true),
];

/// The Ashtongue Talismans whose aura leaves the spell to the server.
@spell("spell_shared_item_ashtongue_talisman") @tbcSpellIds(40_438, 40_442, 40_463, 40_470)
struct AshtongueTalisman
{
    void on(ref SpellContext it, const ref AuraProcced e)
    {
        foreach (ref outcome; outcomes)
        {
            if (outcome.aura != it.spellId || (outcome.school ? e.healing || !(outcome.school & e.schoolMask) : !e.healing))
                continue;
            if ((outcome.atOther && !e.by) || it.random(100) >= outcome.percent)
                break;
            it.consume();
            it.castSpell(e.target, outcome.spell, outcome.atOther ? e.by : e.target);
            return;
        }
        it.refuse();
    }
}

/// The Living Root of the Wildheart: "Your spells and attacks in each form have a chance to grant you a blessing".
@spell("spell_shared_item_wildheart_root") @tbcSpellIds(37_336)
struct WildheartRoot
{
    enum uint ursine = 37_340, feline = 37_341, sylvan = 37_342, lunar = 37_343, cenarion = 37_344;

    void on(ref SpellContext it, const ref AuraProcced e)
    {
        it.consume();
        const blessing = isBear(it, e.target) ? ursine : it.hasAura(e.target, catForm) ? feline
            : it.hasAura(e.target, treeOfLife) ? sylvan : it.hasAura(e.target, moonkinForm) ? lunar : cenarion;
        it.castSpell(e.target, blessing, e.target);
    }
}

/// The Nordrassil sets: "When you shift out of Bear Form, Dire Bear Form, or Cat Form" and "out of Moonkin Form", the
/// next Regrowth is quicker, or cheaper.
@spell("spell_shared_set_nordrassil_forms") @tbcSpellIds(catForm, bearForm, direBearForm, moonkinForm)
struct NordrassilForms
{
    enum uint harness = 37_315, nurture = 37_316, regalia = 37_324, mend = 37_325;

    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (e.effect != 0)
            return;
        const moonkin = it.spellId == moonkinForm;
        if (it.hasAura(e.target, moonkin ? regalia : harness))
            it.castSpell(e.target, moonkin ? mend : nurture, e.target);
    }
}

/// The Corruptor Raiment: "Your Shadowbolt spell hits increase the damage of Corruption by $s1% and your Incinerate
/// spell hits increase the damage of Immolate by $s1%."
@spell("spell_shared_set_corruptor") @tbcSpellIds(37_384)
struct Corruptor
{
    enum uint warlockFamily = 5, fire = 0x4;
    enum ulong corruption = 0x2, immolate = 0x4;

    void on(ref SpellContext it, const ref AuraProcced e)
    {
        it.consume();
        if (e.by)
            it.strengthenTicks(e.by, e.target, warlockFamily, e.schoolMask & fire ? immolate : corruption, e.amount);
    }
}

/// The mage's Tempest Regalia and the sets after it: "using a mana gem grants you $37445s1 spell power".
@spell("spell_shared_set_mana_surge") @tbcSpellIds(5405, 10_052, 10_057, 10_058, 27_103) @wrathSpellIds(42_987)
struct ManaSurge
{
    enum uint surge = 37_445;
    static immutable uint[] sets = [37_447, 61_062];

    void on(ref SpellContext it, const ref SpellCast e)
    {
        foreach (worn; sets)
            if (it.hasAura(e.caster, worn))
                it.castSpell(e.caster, surge, e.caster);
    }
}
