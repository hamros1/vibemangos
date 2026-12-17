/**
 * The holidays' lesser spells, on every version that has them: Hallow's End's tricks and treats, the Brew of the Month
 * Club's brews, the Lunar Festival's blessing, Winter Veil's mistletoe and reindeer. What each does is in its text in
 * Spell.dbc; TrinityCore 3.3.5 gives which spell follows which and the chances.
 */
module dmangos.content.holidays_shared;

import dmangos.clientversion : isTbc;
import dmangos.content.worldspells : visualFood;
import dmangos.scripting;

private enum ubyte female = 1;

/// Trick or Treat (an innkeeper's): a treat, or a trick.
@spell("spell_shared_trick_or_treat") @spellIds(24_751, 24_714, 24_750)
struct TrickOrTreat
{
    private enum uint trickOrTreat = 24_751, trick = 24_714, trickPicked = 24_750, treat = 24_715,
        recently = 24_755;
    // a man's, a woman's: no costume but a frog's shape (24753), leper gnome, pirate, ghost, ninja, skeleton
    private static immutable uint[2][6] tricks = [[24_753, 24_753], [24_712, 24_713], [24_708, 24_709],
        [24_735, 24_736], [24_710, 24_711], [24_723, 24_723]];

    void on(ref SpellContext it, const ref EffectHit e)
    {
        it.consume();
        if (!e.target.isPlayer)
            return;
        switch (it.spellId)
        {
        case trickOrTreat:
            it.castSpell(e.caster, it.random(2) ? trick : treat, e.target);
            it.castSpell(e.caster, recently, e.target);
            break;
        case trick:
            it.castSpell(e.target, trickPicked, e.target);
            break;
        default:
            it.castSpell(e.caster, tricks[it.random(cast(uint) tricks.length)][it.genderOf(e.target) == female],
                e.target);
        }
    }
}

/// Tricky Treat eaten while the last one's rush is on, after more than three of them: it may upset the tummy.
@spell("spell_shared_tricky_treat") @tbcSpellIds(44_436)
struct TrickyTreat
{
    private enum uint rush = 42_965, sugar = 42_919, upsetTummy = 42_966, enough = 3, chance = 33;

    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.effect != 0)
            return;
        it.consume();
        if (it.hasAura(e.caster, rush) && it.auraStacks(e.caster, sugar) > enough && it.random(100) < chance)
            it.castSpell(e.caster, upsetTummy, e.caster);
    }
}

/// Create Water Bucket: the barrel splashes.
@spell("spell_shared_water_barrel") @tbcSpellIds(42_144)
struct WaterBarrel
{
    private enum uint splash = 43_244, justLooted = 44_410;

    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.effect != 1)
            return;
        it.consume();
        it.castSpell(e.target, splash, e.target);
        it.castSpell(e.target, justLooted, e.target);
    }
}

/// A brew's aura, and what comes when it is over.
private immutable uint[2][5] brewsEnd = [
    [50_098, 50_099], // Wild Winter Pilsner: Unleash the Beast
    [49_864, 49_860], // Izzard's Ever Flavor: a belch
    [49_822, 50_072], // Metok's Bubble Bock: bubbles
    [49_738, 49_737], // Blackrock Lager: fire
    [49_869, 49_867], // Bartlett's Bitter Brew: out it comes
];

/// ditto
@spell("spell_shared_brew_after_effect") @tbcSpellIds(50_098, 49_864, 49_822, 49_738, 49_869)
struct BrewAfterEffect
{
    void on(ref SpellContext it, const ref AuraEnded e)
    {
        foreach (ref brew; brewsEnd)
            if (brew[0] == it.spellId)
                it.castSpell(e.target, brew[1], e.target);
    }
}

/// A Brew of the Month drunk: the empty bottle is kept, to be thrown; the Draenic Pale Ale (42264) may show a pink
/// elekk, the Stranglethorn Brew (49962) the jungle.
@spell("spell_shared_brew_of_the_month")
@tbcSpellIds(42_254, 42_255, 42_256, 42_257, 42_258, 42_259, 42_260, 42_261, 42_263, 42_264, 43_959, 43_961, 49_962)
struct BrewOfTheMonth
{
    private enum uint paleAle = 42_264, jungleMadness = 49_962, emptyBottle = 51_655, pinkElekk = 49_908,
        jungle = 50_010;

    void on(ref SpellContext it, const ref SpellCast e)
    {
        it.castSpell(e.caster, it.spellId == jungleMadness ? jungle : emptyBottle, e.caster);
        if (it.spellId == paleAle && it.random(2))
            it.castSpell(e.caster, pinkElekk, e.caster);
    }
}

/// Binary Brew: Gnomish Binary for the Alliance, Goblin Binary for the Horde.
@spell("spell_shared_binary_brew") @tbcSpellIds(50_243)
struct BinaryBrew
{
    private enum uint gnomish = 50_242, goblin = 50_246;

    void on(ref SpellContext it, const ref EffectHit e)
    {
        import dmangos.content.brewfest : BrewfestMountTransformation;

        it.consume();
        const alliance = BrewfestMountTransformation.allianceRace(it.raceOf(e.caster));
        it.castSpell(e.caster, alliance ? gnomish : goblin, e.caster);
    }
}

/// The empty bottle thrown breaks on who is there.
@spell("spell_shared_empty_bottle") @tbcSpellIds(51_694)
struct EmptyBottle
{
    private enum uint onSomebody = 51_695;

    void on(ref SpellContext it, const ref EffectHit e)
    {
        it.consume();
        if (e.target)
            it.castSpell(e.caster, onSomebody, e.target);
    }
}

/// What one effect of a spell does to the one it hits.
private struct Followed
{
    uint spell;
    ubyte effect;
    uint casts;   /// this cast on itself (0: nothing)
    uint removes; /// this aura gone (0: none)
}

private immutable Followed[] followed = [
    Followed(43_876, 0, 0, 43_883),  // Dismount Ram
    Followed(49_466, 1, 47_523),     // the mole machine's way into the Grim Guzzler
    Followed(26_393, 1, 26_394),     // Elune's Blessing: the quest of that name (8868)
];

/// ditto
@spell("spell_shared_holiday_followed") @spellIds(26_393) @tbcSpellIds(43_876, 49_466)
struct HolidayFollowed
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        foreach (ref next; followed)
        {
            if (next.spell != it.spellId || next.effect != e.effect || !e.target)
                continue;
            it.consume();
            if (next.casts)
                it.castSpell(e.target, next.casts, e.target);
            if (next.removes)
                it.removeAura(e.target, next.removes);
        }
    }
}

/// Mistletoe: a kiss leaves the kissed something (Create Mistletoe, Holly, Snowflakes).
@spell("spell_shared_mistletoe") @spellIds(26_218)
struct Mistletoe
{
    private static immutable uint[3] gifts = [26_206, 26_207, 45_036];

    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.effect != 0)
            return;
        it.consume();
        const kinds = isTbc ? gifts.length : 2; // (1.12 has no snowflakes to give)
        it.castSpell(e.caster, gifts[it.random(cast(uint) kinds)], e.target);
    }
}

/// Reindeer Transformation (Fresh Holly, Preserved Holly): the mount becomes a reindeer as fast, flying if it flew.
@spell("spell_shared_reindeer") @spellIds(25_860)
struct ReindeerTransformation
{
    private enum uint fastFlying = 44_825, flying = 44_824, swift = 25_859, reindeer = 25_858;

    void on(ref SpellContext it, const ref EffectHit e)
    {
        it.consume();
        const flew = it.fliesMounted(e.caster);
        const rate = it.dismount(e.caster);
        if (rate <= 0)
            return;
        const fast = rate >= 1.99f;
        it.castSpell(e.caster, flew ? (fast ? fastFlying : flying) : (fast ? swift : reindeer), e.caster);
    }
}

/// The holidays' foods: "If you spend at least 10 seconds eating you will become well fed" (1.12's data has the trigger).
@spell("spell_shared_holiday_food") @tbcSpellIds(24_869) @wrathSpellIds(61_874, 71_068, 71_071, 71_073, 71_074)
struct HolidayFood
{
    enum uint wellFed = 24_870, afterSeconds = 10;

    void on(ref SpellContext it, const ref AuraTicked e)
    {
        if (e.tick == afterSeconds)
            it.castSpell(e.target, wellFed, e.target);
    }

    void on(ref SpellContext it, const ref AuraHeartbeat e) { it.playVisual(e.target, visualFood); }
}

/// The Pilgrim's Bounty's foods, likewise: each its own.
@spell("spell_shared_bounty_food") @wrathSpellIds(65_418, 65_419, 65_420, 65_421, 65_422)
struct BountyFood
{
    static immutable uint[2][] wellFed = [[65_418, 65_410], [65_419, 65_416], [65_420, 65_412], [65_421, 65_415],
        [65_422, 65_414]];

    void on(ref SpellContext it, const ref AuraTicked e)
    {
        if (e.tick != 1) // (its one tick, at ten seconds)
            return;
        it.consume();
        foreach (ref food; wellFed)
            if (food[0] == it.spellId)
                it.castSpell(e.target, food[1], e.target);
    }

    void on(ref SpellContext it, const ref AuraHeartbeat e) { it.playVisual(e.target, visualFood); }
}
