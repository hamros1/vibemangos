/**
 * The trinkets, weapons and set pieces whose equip aura procs something its data does not say, on every version that
 * has them: the tooltip of each (Spell.dbc) gives what it does, the world database's `spell_proc` how often. Spells
 * alike share a table; a row of a spell that a version lacks is never asked there. (`itemprocs_wrath`: 3.3.5a's own.)
 */
module dmangos.content.itemprocs;

import dmangos.scripting;

/// `ChrClasses.dbc`
package enum : ubyte
{
    warrior = 1, paladin = 2, hunter = 3, rogue = 4, priest = 5, deathKnight = 6, shaman = 7, mage = 8,
    warlock = 9, druid = 11
}

private enum ubyte offHand = 1, ranged = 2;

package int percentOf(uint amount, int percent)
{
    return cast(int)(cast(long) amount * percent / 100);
}

/// Whether `who` would be below `percent` of its health with `less` of it gone.
package bool isBelow(ref SpellContext it, EntityRef who, int percent, uint less = 0)
{
    const health = it.health(who);
    return (health > less ? health - less : 0) * 100UL < cast(ulong) it.maxHealth(who) * percent;
}

/// The tanks' trinkets: "Melee attacks which reduce you below $s1% health" (their data's spell).
@spell("spell_shared_item_low_health_guard")
@tbcSpellIds(45_057) @wrathSpellIds(52_420, 71_634, 71_640, 75_475, 75_481)
struct LowHealthGuard
{
    void on(ref SpellContext it, const ref AuraProcced e)
    {
        if (!isBelow(it, e.target, e.amount))
            it.refuse();
    }
}

/// The Crystal Spire of Karabor: "If your target is below $s1% health", before the heal.
@spell("spell_shared_item_crystal_spire") @tbcSpellIds(40_971)
struct CrystalSpire
{
    void on(ref SpellContext it, const ref AuraProcced e)
    {
        if (!e.by || !isBelow(it, e.by, e.amount, less: e.damage))
            it.refuse();
    }
}

/// An aura whose effect `effect` procs a spell its data does not name, at the bearer, at the other side, or both.
private struct Follow
{
    uint aura;
    ubyte effect;
    uint own; /// 0: none
    uint others;
}

private immutable Follow[] follows = [
    Follow(23_780, 1, 23_781), // Aegis of Preservation: Aegis Heal
    Follow(33_896, 2, 33_898), // Desperate Defense: Desperate Rage
    Follow(28_847, 0, 28_848), // Healing Touch Refund
    Follow(28_849, 0, 28_850), // the Totem of Flowing Water's Lesser Healing Wave
    Follow(13_234, 0, 13_235), // the Harm Prevention Belt: Forcefield Collapse
    Follow(59_915, 0, 59_914), // Discerning Eye of the Beast: $s1% of its mana
    Follow(27_522, 0, 29_471, 27_526), // Mana Drain, gained and drained
    Follow(40_336, 0, 29_471, 27_526),
    Follow(46_939, 0, 29_471, 27_526), // the Black Bow of the Betrayer
    Follow(28_809, 0, 0, 28_810), // Vestments of Faith: Armor of Faith on the one healed
    Follow(37_377, 0, 37_379), // the Voidheart Raiment, by shadow and by fire
    Follow(39_437, 0, 37_378),
    Follow(37_188, 0, 43_838), // Crystalforge Battlegear: the party's mana
    Follow(37_288, 0, 37_238), // the Living Root of the Wildheart's kin: Infusion
    Follow(37_295, 0, 37_238),
    Follow(38_432, 0, 38_430), // Cyclone Harness: Stormpower
    Follow(32_748, 0, 0, 32_747), // Deadly Throw's and Maim's interruption
    Follow(44_835, 0, 0, 32_747),
];

@spell("spell_shared_item_proc_follow")
@spellIds(23_780, 28_847, 28_849, 13_234, 27_522, 28_809)
@tbcSpellIds(33_896, 40_336, 46_939, 37_377, 39_437, 37_188, 37_288, 37_295, 38_432, 32_748, 44_835) @wrathSpellIds(59_915)
struct ProcFollow
{
    void on(ref SpellContext it, const ref AuraProcced e)
    {
        foreach (ref follow; follows)
            if (follow.aura == it.spellId && follow.effect == e.effect)
            {
                it.consume();
                if (follow.own)
                    it.castSpell(e.target, follow.own, e.target);
                if (follow.others && e.by)
                    it.castSpell(e.target, follow.others, e.by);
            }
    }
}

/// An aura that does a share of the damage or healing that set it off (`percent` 0: its amount).
private struct Share
{
    uint aura;
    uint spell;
    bool atOther;
    int percent;
}

private immutable Share[] shares = [
    Share(39_372, 39_373), // Frozen Shadoweave: the wearer healed
    Share(37_381, 37_382), // the beast lord's: the pet healed (the spell's own target)
    Share(71_875, 71_879, atOther: true), // the Black Bruise's Necrotic Touch
    Share(71_877, 71_879, atOther: true),
    Share(26_467, 26_470, atOther: true, percent: 15), // the Scarab Brooch: "up to 15% of the amount healed"
];

@spell("spell_shared_item_proc_share") @spellIds(26_467) @tbcSpellIds(39_372, 37_381) @wrathSpellIds(71_875, 71_877)
struct ProcShare
{
    void on(ref SpellContext it, const ref AuraProcced e)
    {
        foreach (ref share; shares)
            if (share.aura == it.spellId)
            {
                const value = percentOf(e.damage, share.percent ? share.percent : e.amount);
                if (value <= 0 || (share.atOther && !e.by))
                    return it.refuse();
                it.consume();
                it.castCustom(e.target, share.spell, share.atOther ? e.by : e.target, [value, 0, 0]);
            }
    }
}

/// A trinket that gathers `charge`s and lets `burst` go at the target with the `at`th.
private struct Capacitor
{
    uint aura;
    uint charge;
    uint at;
    uint burst;
    uint offHandBurst;
}

private immutable Capacitor[] capacitors = [
    Capacitor(37_657, 37_658, 3, 37_661), // the Lightning Capacitor
    Capacitor(54_841, 54_842, 4, 54_843), // the Thunder Capacitor
    Capacitor(67_712, 67_713, 3, 67_714), // Reign of the Unliving
    Capacitor(67_758, 67_759, 3, 67_760), // Reign of the Dead
    Capacitor(71_406, 71_432, 8, 71_433, 71_434), // the Tiny Abomination in a Jar: the hand that gave the last
    Capacitor(71_545, 71_432, 7, 71_433, 71_434),
];

@spell("spell_shared_item_capacitor") @tbcSpellIds(37_657) @wrathSpellIds(54_841, 67_712, 67_758, 71_406, 71_545)
struct CapacitorTrinket
{
    void on(ref SpellContext it, const ref AuraProcced e)
    {
        if (!e.by)
            return it.refuse();
        foreach (ref trinket; capacitors)
            if (trinket.aura == it.spellId)
            {
                it.consume();
                it.castSpell(e.target, trinket.charge, e.target);
                if (it.auraStacks(e.target, trinket.charge) < trinket.at)
                    return;
                it.removeAura(e.target, trinket.charge);
                const off = trinket.offHandBurst && e.hand == offHand;
                it.castSpell(e.target, off ? trinket.offHandBurst : trinket.burst, e.by);
            }
    }

    void on(ref SpellContext it, const ref AuraEnded e) // taken off: what it gathered goes
    {
        foreach (ref trinket; capacitors)
            if (trinket.aura == it.spellId)
                it.removeAura(e.target, trinket.charge);
    }
}

/// A trinket's buff that starts at `stacks` of `bonus` and loses one each time it procs.
private struct Waning
{
    uint aura;
    uint bonus;
    ubyte stacks;
}

private immutable Waning[] wanings = [
    Waning(24_574, 24_575, 10), // Brittle Armor: the Zandalarian Hero Badge
    Waning(26_463, 26_464, 10), // Mercurial Shield: the Petrified Scarab
    Waning(24_658, 24_659, 12), // Unstable Power: the Zandalarian Hero Charm
    Waning(24_661, 24_662, 20), // Restless Strength: the Zandalarian Hero Medallion
    Waning(71_563, 71_564, 5), // Deadly Precision: the Nevermelting Ice Crystal (its bonus procs itself)
];

@spell("spell_shared_item_waning") @spellIds(24_574, 26_463, 24_658, 24_661) @wrathSpellIds(71_563)
struct WaningBonus
{
    private static const(Waning)* of(uint spell)
    {
        foreach (ref waning; wanings)
            if (waning.aura == spell)
                return &waning;
        return null;
    }

    void on(ref SpellContext it, const ref AuraApplied e)
    {
        const waning = of(it.spellId);
        if (waning is null || e.effect != 0)
            return;
        it.castSpell(e.target, waning.bonus, e.target);
        it.setAuraStacks(e.target, waning.bonus, waning.stacks);
    }

    void on(ref SpellContext it, const ref AuraProcced e)
    {
        const waning = of(it.spellId);
        const stacks = waning is null ? 0 : it.auraStacks(e.target, waning.bonus);
        it.consume();
        if (stacks)
            it.setAuraStacks(e.target, waning.bonus, stacks - 1);
    }

    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (const waning = of(it.spellId))
            it.removeAura(e.target, waning.bonus);
    }
}

/// A Shattered Sun pendant: the Light's for one exalted with the Aldor, the Arcane's with the Scryers.
private struct SunwellPendant
{
    uint aura;
    uint light;
    uint arcane;
    bool arcaneAtOther;
}

private immutable SunwellPendant[] pendants = [
    SunwellPendant(45_481, 45_479, 45_429, arcaneAtOther: true), // Acumen: Light's Wrath, Arcane Bolt
    SunwellPendant(45_482, 45_480, 45_428, arcaneAtOther: true), // Might: Light's Strength, Arcane Strike
    SunwellPendant(45_483, 45_432, 45_431), // Resolve: Light's Ward, Arcane Insight
    SunwellPendant(45_484, 45_478, 45_430, arcaneAtOther: true), // Restoration: Light's Salvation, Arcane Surge
];

@spell("spell_shared_item_sunwell_pendant") @tbcSpellIds(45_481, 45_482, 45_483, 45_484)
struct SunwellPendantProc
{
    enum uint aldor = 932, scryers = 934, arcaneBolt = 45_429;
    enum ubyte exalted = 7;

    void on(ref SpellContext it, const ref AuraProcced e)
    {
        foreach (ref pendant; pendants)
            if (pendant.aura == it.spellId)
            {
                if (it.reputationRank(e.target, aldor) >= exalted)
                    it.castSpell(e.target, pendant.light, e.target);
                else if (it.reputationRank(e.target, scryers) < exalted || (pendant.arcaneAtOther && !e.by)
                        || (pendant.arcane == arcaneBolt && e.healing)) // a bolt is not for one healed
                    return it.refuse();
                else
                    it.castSpell(e.target, pendant.arcane, pendant.arcaneAtOther ? e.by : e.target);
                it.consume();
            }
    }
}

/// The Mark of Conquest: a melee hit heals (its data's spell), a shot restores mana.
@spell("spell_shared_item_mark_of_conquest") @tbcSpellIds(33_510)
struct MarkOfConquest
{
    enum uint mana = 39_599;

    void on(ref SpellContext it, const ref AuraProcced e)
    {
        if (e.hand != ranged)
            return;
        it.consume();
        it.castSpell(e.target, mana, e.target);
    }
}

/// Darkmoon Card: Madness: a kill brings one of the madnesses that serve the class.
@spell("spell_shared_item_aura_of_madness") @tbcSpellIds(39_446)
struct AuraOfMadness
{
    enum uint sociopath = 39_511, delusional = 40_997, kleptomania = 40_998, megalomania = 40_999,
        paranoia = 41_002, manic = 41_005, narcissism = 41_009, martyrComplex = 41_011, dementia = 41_404;
    enum int thisIsMadness = 21_954; // broadcast_text: "This is madness!"
    enum sayPercent = 10;
    static immutable uint[] fighter = [sociopath, delusional, kleptomania, paranoia, manic, martyrComplex];
    static immutable uint[] hybrid = [sociopath, delusional, kleptomania, megalomania, paranoia, manic, narcissism,
        martyrComplex, dementia];
    static immutable uint[] caster = [megalomania, paranoia, manic, narcissism, martyrComplex, dementia];
    static immutable uint[] marksman = [delusional, kleptomania, paranoia, manic, narcissism, martyrComplex];

    void on(ref SpellContext it, const ref AuraProcced e)
    {
        it.consume();
        const playerClass = it.classOf(e.target);
        immutable(uint)[] madnesses = caster;
        if (playerClass == warrior || playerClass == rogue || playerClass == deathKnight)
            madnesses = fighter;
        else if (playerClass == paladin || playerClass == druid)
            madnesses = hybrid;
        else if (playerClass == hunter)
            madnesses = marksman;
        it.castSpell(e.target, madnesses[it.random(cast(uint) madnesses.length)], e.target);
        if (it.random(100) < sayPercent)
            it.say(e.target, thisIsMadness);
    }
}

/// Dementia: every five seconds 5% more or 5% less damage and healing, by chance.
@spell("spell_shared_item_dementia") @tbcSpellIds(41_404)
struct Dementia
{
    enum uint increased = 41_406, reduced = 41_409;

    void on(ref SpellContext it, const ref AuraTicked e)
    {
        it.consume();
        if (it.random(2))
            it.castSpell(e.target, increased, e.target);
        else // (its data has +5 as the other's; its text says reduced)
            it.castCustom(e.target, reduced, e.target, [-5, -5, -5], 0b111);
    }
}

/// Charm of the Witch Doctor: "Your healing spells have a $h% chance to place a healing effect on your target, healing $s2%
/// of the target's base health every $43821t sec. for $43821d."
@spell("spell_shared_witch_doctor") @tbcSpellIds(43_820)
struct WitchDoctor
{
    enum uint replenishment = 43_821;
    enum uint percent = 10; // 43820's $s2

    void on(ref SpellContext it, const ref AuraProcced e)
    {
        it.consume();
        if (e.by)
            it.castCustom(e.target, replenishment, e.by, [cast(int)(it.baseHealth(e.by) * percent / 100), 0, 0]);
    }
}
