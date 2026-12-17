/**
 * The item and holiday spells CMaNGOS's core scripts by id (the generic cases of `Spell::EffectDummy` and
 * `Spell::EffectScriptEffect`, which no `spell_scripts` row names), bound here by `@spellIds`: the Deviate
 * Fish and its Savory Delight, the Noggenfogger Elixir, the engineers' gadgets (the Shrink Ray, the
 * Net-o-Matic, the Mind Control Cap, the Universal Remote, the transporter, the dragonlings and the battle
 * chicken), the Six Demon Bag, Hourglass Sand, the Hallow's End treats and costumes, the tributes of
 * Uther and Grom, the Love is in the Air candies and bracelets, Elune's Candle, the fetid skull, the
 * bending shinbone, Polly, the worg pup, the RC tank, the Jubling and the Ashbringer's call.
 *
 * Each does what the case does and nothing else: no database script follows (the case returned).
 */
module dmangos.content.itemeffects;

import dmangos.scripting;

/// `Gender`
private enum : ubyte { male = 0, female = 1 }

/// Deviate Fish: one of its five surprises (sleepy, invigorated, shrunk, party time, a healthy spirit).
@spell("spell_deviate_fish") @spellIds(8063)
struct DeviateFish
{
    static immutable uint[5] surprises = [8064, 8065, 8066, 8067, 8068];

    void on(ref SpellContext it, const ref EffectHit e)
    {
        it.consume();
        if (e.caster.isPlayer)
            it.castSpell(e.caster, surprises[it.random(5)], e.caster);
    }
}

/// Savory Deviate Delight: the eater flips out as a ninja, or turns pirate, as a man or a woman.
@spell("spell_savory_deviate_delight") @spellIds(8213)
struct SavoryDeviateDelight
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        it.consume();
        if (!e.caster.isPlayer)
            return;
        const man = it.genderOf(e.caster) == male;
        const spell = it.random(2) ? (man ? 8219 : 8220) : (man ? 8221 : 8222); // Flip Out, Yaaarrrr
        it.castSpell(e.caster, spell, e.caster);
    }
}

/// Noggenfogger Elixir: a skeleton, slow fall, or shrunk.
@spell("spell_noggenfogger_elixir") @spellIds(16_589)
struct NoggenfoggerElixir
{
    static immutable uint[3] outcomes = [16_595, 16_593, 16_591];

    void on(ref SpellContext it, const ref EffectHit e)
    {
        it.consume();
        if (e.caster.isPlayer)
            it.castSpell(e.caster, outcomes[it.random(3)], e.caster);
    }
}

/// Hourglass Sand: the bronze affliction of Chromaggus goes.
@spell("spell_hourglass_sand") @spellIds(23_645)
struct HourglassSand
{
    enum uint broodAfflictionBronze = 23_170;

    void on(ref SpellContext it, const ref EffectHit e)
    {
        it.consume();
        it.removeAura(e.caster, broodAfflictionBronze);
    }
}

/**
 * The Six Demon Bag: a fireball (a quarter), a frostbolt (a quarter), chain lightning (a fifth), enveloping
 * winds, a felhound minion, or a polymorph: on the target, or (three in a hundred) on its user. Each polymorph is a
 * spell of its own: 15534 reaches its target, 14621 its caster (their implicit targets in Spell.dbc).
 */
@spell("spell_six_demon_bag") @spellIds(14_537)
struct SixDemonBag
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        it.consume();
        if (!e.target)
            return;
        const roll = it.random(100);
        if (roll < 25)
            it.castSpell(e.caster, 15_662, e.target); // Fireball
        else if (roll < 50)
            it.castSpell(e.caster, 11_538, e.target); // Frostbolt
        else if (roll < 70)
            it.castSpell(e.caster, 21_179, e.target); // Chain Lightning
        else if (roll < 85)
            it.castSpell(e.caster, 25_189, e.target); // Enveloping Winds
        else if (roll < 90)
            it.castSpell(e.caster, 14_642, e.caster); // Summon Felhound Minion
        else if (roll < 97)
            it.castSpell(e.caster, 15_534, e.target); // Polymorph
        else
            it.castSpell(e.caster, 14_621, e.caster); // Polymorph, backfiring
    }
}

/// The Gnomish Shrink Ray: mostly the target shrinks; sometimes its user does, or both sides grow or shrink.
@spell("spell_gnomish_shrink_ray") @spellIds(13_006)
struct GnomishShrinkRay
{
    enum : uint { grow = 13_004, shrinkAll = 13_010, shrink = 13_003 }

    void on(ref SpellContext it, const ref EffectHit e)
    {
        it.consume();
        if (!e.target)
            return;
        const roll = it.random(100);
        if (roll < 3)
            it.castSpell(e.caster, grow, e.caster); // the user's party grows
        else if (roll < 6)
            it.castSpell(e.caster, shrinkAll, e.caster); // the user's party shrinks
        else if (roll < 9)
            it.castSpell(e.caster, grow, e.target); // the enemies grow
        else if (roll < 12)
            it.castSpell(e.caster, shrinkAll, e.target); // the enemies shrink
        else if (roll < 24)
            it.castSpell(e.caster, shrink, e.caster); // the user shrinks
        else
            it.castSpell(e.caster, shrink, e.target);
    }
}

/// The Net-o-Matic Projector: the target netted; now and then its user instead, or a longer net with a charge.
@spell("spell_net_o_matic") @spellIds(13_120)
struct NetOMatic
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        it.consume();
        if (!e.target)
            return;
        const roll = it.random(100);
        it.castSpell(e.caster, roll < 2 ? 16_566 : roll < 4 ? 13_119 : 13_099, e.target);
    }
}

/// The Gnomish Mind Control Cap: nine times in ten the target is controlled; once in ten a player turns it on its user.
@spell("spell_gnomish_mind_control_cap") @spellIds(13_180)
struct GnomishMindControlCap
{
    enum uint mindControl = 13_181;

    void on(ref SpellContext it, const ref EffectHit e)
    {
        it.consume();
        if (!e.target)
            return;
        const roll = it.random(10);
        if (roll == 1 && e.target.isPlayer)
            it.castSpell(e.target, mindControl, e.caster);
        else if (roll)
            it.castSpell(e.caster, mindControl, e.target);
    }
}

/// The Gnomish Universal Remote: the machine is controlled, malfunctions (rooted), or is enraged.
@spell("spell_gnomish_universal_remote") @spellIds(8344)
struct GnomishUniversalRemote
{
    static immutable uint[3] outcomes = [8345, 8346, 8347];

    void on(ref SpellContext it, const ref EffectHit e)
    {
        it.consume();
        if (e.target)
            it.castSpell(e.caster, outcomes[it.random(3)], e.target);
    }
}

/// The Ultrasafe Transporter: Gadgetzan: there, or (one in six) somewhere else.
@spell("spell_ultrasafe_transporter_gadgetzan") @spellIds(23_453)
struct UltrasafeTransporterGadgetzan
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        it.consume();
        it.castSpell(e.caster, it.random(6) ? 23_441 : 23_446, e.caster);
    }
}

/// The dragonlings and the battle chicken: the item summons its machine.
@spell("spell_engineering_companion") @spellIds(23_074, 23_075, 23_076, 23_133)
struct EngineeringCompanion
{
    static uint summonOf(uint spell)
    {
        switch (spell)
        {
        case 23_074: return 19_804; // Arcanite Dragonling
        case 23_075: return 12_749; // Mithril Mechanical Dragonling
        case 23_076: return 4073;  // Mechanical Dragonling
        case 23_133: return 13_166; // Gnomish Battle Chicken
        default: return 0;
        }
    }

    void on(ref SpellContext it, const ref EffectHit e)
    {
        it.consume();
        if (e.caster.isPlayer)
            it.castSpell(e.caster, summonOf(it.spellId), e.caster);
    }
}

/// A Hallow's End treat: larger and orange, a skeleton, a pirate or a ghost.
@spell("spell_hallows_end_treat") @spellIds(24_930)
struct HallowsEndTreat
{
    static immutable uint[4] outcomes = [24_924, 24_925, 24_926, 24_927];

    void on(ref SpellContext it, const ref EffectHit e)
    {
        it.consume();
        it.castSpell(e.caster, outcomes[it.random(4)], e.caster);
    }
}

/// The Hallow's End costumes: a player of the group dressed as a pirate, a ninja, a leper gnome or a ghost (of its
/// sex), or (the random one) as any of them, a skeleton, a bat or a wisp.
@spell("spell_hallows_end_costume") @spellIds(24_717, 24_718, 24_719, 24_720, 24_737)
struct HallowsEndCostume
{
    static uint costume(uint spell, bool man, uint roll)
    {
        switch (spell)
        {
        case 24_717: return man ? 24_708 : 24_709; // Pirate
        case 24_718: return man ? 24_711 : 24_710; // Ninja
        case 24_719: return man ? 24_712 : 24_713; // Leper Gnome
        case 24_737: return man ? 24_735 : 24_736; // Ghost
        case 24_720: // Random
            switch (roll)
            {
            case 0: return man ? 24_708 : 24_709;
            case 1: return man ? 24_711 : 24_710;
            case 2: return man ? 24_712 : 24_713;
            case 3: return 24_723; // Skeleton
            case 4: return 24_732; // Bat
            case 5: return man ? 24_735 : 24_736;
            default: return 24_740; // Wisp
            }
        default:
            return 0;
        }
    }

    void on(ref SpellContext it, const ref EffectHit e)
    {
        it.consume();
        if (!e.target.isPlayer)
            return;
        if (const spell = costume(it.spellId, it.genderOf(e.target) == male, it.random(7)))
            it.castSpell(e.caster, spell, e.target);
    }
}

/// Uther's and Grom's Tributes: the blessing of the user's race.
@spell("spell_tribute") @spellIds(24_194, 24_195)
struct Tribute
{
    static uint blessingOf(uint spell, ubyte race)
    {
        if (spell == 24_194) // Uther's
            switch (race)
            {
            case 1: return 24_105; // human
            case 3: return 24_107; // dwarf
            case 4: return 24_108; // night elf
            case 7: return 24_106; // gnome
            default: return 0;
            }
        switch (race) // Grom's
        {
        case 2: return 24_104; // orc
        case 5: return 24_103; // undead
        case 6: return 24_102; // tauren
        case 8: return 24_101; // troll
        default: return 0;
        }
    }

    void on(ref SpellContext it, const ref EffectHit e)
    {
        it.consume();
        if (e.caster.isPlayer)
            if (const blessing = blessingOf(it.spellId, it.raceOf(e.caster)))
                it.castSpell(e.caster, blessing, e.caster);
    }
}

/// Create Heart Candy: one of the eight sayings.
@spell("spell_create_heart_candy") @spellIds(26_678)
struct CreateHeartCandy
{
    static immutable uint[8] candies = [26_668, 26_670, 26_671, 26_672, 26_673, 26_674, 26_675, 26_676];

    void on(ref SpellContext it, const ref EffectHit e)
    {
        it.consume();
        it.castSpell(e.caster, candies[it.random(8)], e.caster);
    }
}

/// Give Friendship Bracelet: a heartbroken player is heartbroken no more, and makes a bracelet of its own.
@spell("spell_give_friendship_bracelet") @spellIds(26_899)
struct GiveFriendshipBracelet
{
    enum uint heartbroken = 26_898, cancelHeartbroken = 26_921;

    void on(ref SpellContext it, const ref EffectHit e)
    {
        it.consume();
        if (!e.target.isPlayer || !it.hasAura(e.target, heartbroken))
            return;
        it.removeAura(e.target, heartbroken);
        it.castSpell(e.target, cancelHeartbroken, e.target);
    }
}

/// Elune's Candle: at Omen, one of its five burning sparks (damage); at anything else, a harmless one.
@spell("spell_elunes_candle") @spellIds(26_374)
struct ElunesCandle
{
    enum uint omen = 15_467, harmless = 26_636;
    static immutable uint[5] sparks = [26_622, 26_623, 26_624, 26_625, 26_649];

    void on(ref SpellContext it, const ref EffectHit e)
    {
        it.consume();
        if (!e.target)
            return;
        it.castSpell(e.caster, e.target.entry == omen && e.target.isCreature ? sparks[it.random(5)] : harmless,
            e.target);
    }
}

/// Test Fetid Skull: a resonating skull, or bone dust.
@spell("spell_test_fetid_skull") @spellIds(17_271)
struct TestFetidSkull
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        it.consume();
        if (e.caster.isPlayer)
            it.castSpell(e.caster, it.random(2) ? 17_269 : 17_270, e.caster);
    }
}

/// The Bending Shinbone: one time in five it breaks; else it bends.
@spell("spell_bending_shinbone") @spellIds(8856)
struct BendingShinbone
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        it.consume();
        if (e.caster.isPlayer)
            it.castSpell(e.caster, it.random(5) == 0 ? 8854 : 8855, e.caster);
    }
}

/// Polly Eats the E.C.A.C.: Polly becomes Polly Jr.
@spell("spell_polly_eats_the_ecac") @spellIds(9976)
struct PollyEatsTheEcac
{
    enum uint summonPollyJr = 9998;

    void on(ref SpellContext it, const ref EffectHit e)
    {
        it.consume();
        if (!e.target.isCreature)
            return;
        it.castSpell(e.target, summonPollyJr, e.target);
        it.despawn(e.target, 100);
    }
}

/// Capture Worg Pup: the pup goes (into the cage the spell makes).
@spell("spell_capture_worg_pup") @spellIds(15_998)
struct CaptureWorgPup
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.effect != 0)
            return;
        it.consume();
        if (e.target.isCreature)
            it.despawn(e.target);
    }
}

/// Summon RC Tank: the tank, for a player.
@spell("spell_summon_rc_tank") @spellIds(24_935)
struct SummonRcTank
{
    enum uint rcTank = 24_934;

    void on(ref SpellContext it, const ref EffectHit e)
    {
        it.consume();
        if (e.caster.isPlayer)
            it.castSpell(e.caster, rcTank, e.target);
    }
}

/// Jubling Cooldown: the Jubling's own cooldown spell, cast by who it reaches (not triggered).
@spell("spell_jubling_cooldown") @spellIds(23_853)
struct JublingCooldown
{
    enum uint jublingCooldown = 23_852;

    void on(ref SpellContext it, const ref EffectHit e)
    {
        it.consume();
        if (e.target)
            it.castSpell(e.target, jublingCooldown, EntityRef.init, triggered: false);
    }
}

/// Call of the Ashbringer: one of its twelve whispers, heard by its bearer alone.
@spell("spell_call_of_the_ashbringer") @spellIds(28_414)
struct CallOfTheAshbringer
{
    static immutable uint[12] whispers = [8906, 8907, 8908, 8920, 8921, 8922, 8923, 8924, 8925, 8926, 8927, 8928];

    void on(ref SpellContext it, const ref EffectHit e)
    {
        it.consume();
        if (e.caster.isPlayer)
            it.playSound(e.caster, whispers[it.random(12)]);
    }
}
