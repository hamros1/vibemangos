/**
 * Potions, gadgets and toys whose use does what only a script can, on every version that has them (`itemeffects`: the
 * ones that CMaNGOS's core serves by id; `itemeffects_wrath`: 3.3.5a's own). Spells alike share a table.
 */
module dmangos.content.itemgadgets;

import dmangos.clientversion : isTbc, isWotlk;
import dmangos.content.itemprocs : deathKnight, druid, hunter, mage, paladin, percentOf, priest, rogue, shaman,
    warlock, warrior;
import dmangos.scripting;

/// An item's dummy that casts one of others.
private struct Outcomes
{
    uint spell;
    uint[] casts;
}

private immutable Outcomes[] outcomes = [
    Outcomes(46_203, [46_736, 46_738, 46_739, 46_740]), // the Goblin Weather Machine
    Outcomes(59_640, [59_645, 59_831, 59_843]), // the Underbelly Elixir: a tuskarr, or worse
    Outcomes(64_981, [64_982, 64_983, 64_984]), // the Vanquished Clutches of Yogg-Saron: a tentacle
    Outcomes(51_582, [30_452]), // Rocket Boots Engaged
    Outcomes(55_004, [54_861]), // Nitro Boosts
];

@spell("spell_shared_item_outcomes") @tbcSpellIds(46_203, 51_582) @wrathSpellIds(59_640, 64_981, 55_004)
struct ItemOutcomes
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        it.consume();
        foreach (ref outcome; outcomes)
            if (outcome.spell == it.spellId)
                it.castSpell(e.caster, outcome.casts[it.random(cast(uint) outcome.casts.length)], e.caster);
    }
}

/// The Lifegiving Gem: more health, and as much healing. 1.12's is 15% of the user's ("Heals yourself for 15% of your
/// maximum health, and increases your maximum health by 15%"), which its data leaves at nothing; later ones' is fixed.
@spell("spell_shared_item_lifegiving_gem") @spellIds(23_725)
struct LifegivingGem
{
    enum uint moreHealth = 23_782, heal = 23_783;
    enum percent = 15;

    void on(ref SpellContext it, const ref EffectHit e)
    {
        it.consume();
        const share = percentOf(it.maxHealth(e.caster), percent);
        foreach (spell; [moreHealth, heal])
            if (isTbc)
                it.castSpell(e.caster, spell, e.caster);
            else
                it.castCustom(e.caster, spell, e.caster, [share, 0, 0]);
    }
}

/// A gadget that does `usual`, or fails with `failure` so many times in a hundred.
private struct Gadget
{
    uint spell;
    uint usual;
    uint failure;
    uint failurePercent;
    bool failsOnUser;
    bool atSelected; /// its own spell names its user: the opponent is the one selected
}

// (How often each fails is TrinityCore's; no data of the client has it.)
private immutable Gadget[] gadgets = [
    Gadget(30_458, 30_456, 30_457, 14, failsOnUser: true), // the Nigh-Invulnerability Belt
    Gadget(30_507, 30_501, 30_504, 20), // the Poultryizer: a giant, angry chicken
    Gadget(13_280, 13_279, 13_493, 15, failsOnUser: true, atSelected: true), // the Gnomish Death Ray
];

@spell("spell_shared_item_gadget") @spellIds(13_280) @tbcSpellIds(30_458, 30_507)
struct UnreliableGadget
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        it.consume();
        if (!e.target)
            return;
        foreach (ref gadget; gadgets)
            if (gadget.spell == it.spellId)
            {
                const fails = it.random(100) < gadget.failurePercent;
                const at = gadget.atSelected ? it.victimOf(e.caster) : e.target;
                it.castSpell(e.caster, fails ? gadget.failure : gadget.usual,
                    fails && gadget.failsOnUser ? e.caster : at);
            }
    }
}

/// The Crazy Alchemist's and the Mad Alchemist's Potion: "Sometimes has the effect of an additional random potion."
@spell("spell_shared_item_alchemists_potion") @tbcSpellIds(45_051) @wrathSpellIds(53_750)
struct AlchemistsPotion
{
    enum uint crazy = 53_750;
    enum uint nightmareSlumber = 53_753, restoreMana = 43_186, manaRegeneration = 28_509;
    // Healing, Rejuvenation, Indestructible, Speed, Wild Magic, Arcane to Shadow Protection
    static immutable uint[] potions = [43_185, 53_761, 53_762, 53_908, 53_909, 53_910, 53_911, 53_913, 53_914,
        53_915];
    // Outland's elixirs, from Onslaught to Greater Stealth Detection
    // (Adept's Elixir and Major Agility have their old spells on 2.4.3)
    static immutable uint[] elixirs = [33_720, isWotlk ? 54_452 : 33_721, 33_726, 28_490, 28_491, 28_493,
        isWotlk ? 54_494 : 28_497, 28_501, 28_503,
        38_954, 39_625, 39_626, 39_627, 39_628, 28_502, 28_514, 28_489, 28_496];

    void on(ref SpellContext it, const ref SpellCast e)
    {
        const ofCrazy = it.spellId == crazy;
        uint[24] pool;
        size_t count;
        void add(uint spell) { pool[count++] = spell; }

        foreach (spell; ofCrazy ? potions : elixirs)
            add(spell);
        if (ofCrazy && !it.inCombat(e.caster)) // (it puts to sleep)
            add(nightmareSlumber);
        if (it.maxPower(e.caster, Power.mana) > 0)
            add(ofCrazy ? restoreMana : manaRegeneration);
        it.castSpell(e.caster, pool[it.random(cast(uint) count)], e.caster);
    }
}

/// Mirren's Drinking Hat: a Loch Modan Lager half the time, a Stouthammer Lite, or an Aerie Peak Pale Ale.
/// (The spells that made them are the old server's own, in no client: the beers by their items.)
@spell("spell_shared_item_mirrens_hat") @tbcSpellIds(29_830)
struct MirrensHat
{
    static immutable uint[6] beers = [23_584, 23_584, 23_584, 23_585, 23_585, 23_586];

    void on(ref SpellContext it, const ref EffectHit e)
    {
        it.consume();
        it.giveItem(e.caster, beers[it.random(6)]);
    }
}

/// The Dire Brew: a Dark Iron dwarf's looks, dressed as the class dresses.
@spell("spell_shared_item_dire_brew") @tbcSpellIds(51_010)
struct DireBrew
{
    enum ubyte female = 1;
    static immutable uint[2] cloth = [25_229, 25_233], leather = [25_230, 25_234], mail = [25_231, 25_235],
        plate = [25_232, 25_236];

    void on(ref SpellContext it, const ref AuraApplied e)
    {
        const sex = it.genderOf(e.target) == female ? 1 : 0;
        uint model;
        switch (it.classOf(e.target))
        {
        case priest, mage, warlock: model = cloth[sex]; break;
        case rogue, druid: model = leather[sex]; break;
        case hunter, shaman: model = mail[sex]; break;
        case warrior, paladin, deathKnight: model = plate[sex]; break;
        default: return;
        }
        it.transformModel(e.target, model);
    }
}

/// Thrallmar's and Honor Hold's Favor: the buff that raises the reputation and experience, as long as they last.
@spell("spell_shared_item_hellfire_favor") @tbcSpellIds(32_096, 32_098)
struct HellfireFavor
{
    enum uint buff = 32_172;

    void on(ref SpellContext it, const ref AuraApplied e) { it.castSpell(e.target, buff, e.target); }
    void on(ref SpellContext it, const ref AuraEnded e) { it.removeAura(e.target, buff); }
}

/// Extract Gas, the Zapthrottle Mote Extractor's: three seconds on, the cloud's motes are the engineer's.
@spell("spell_shared_item_extract_gas") @tbcSpellIds(30_427)
struct ExtractGas
{
    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (e.expired && e.caster.isPlayer && it.harvest(e.caster, e.target) == ActionResult.ok)
            it.despawn(e.target);
    }
}
