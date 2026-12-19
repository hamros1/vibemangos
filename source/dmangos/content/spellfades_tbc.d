/**
 * 2.4.3's spell scripts that the world DB binds (`spell_script`) and that needed the engine's help: the drinks of
 * Karazhan's Ghostly Stewards and the Bloodmaul Brewmasters worn off (Drunken Skull Crack, Drunken Haze), the
 * illusions that fade when struck (Illusion Passive: the Syndicate Spectre, the Illusionary Nightmare and their
 * kin), and Goblin Jumper Cables that fail.
 *
 * Facts from CMaNGOS-tbc's scripts of these names (`spell_scripts.cpp`, `item_scripts.cpp`) as the behaviour, the
 * world DB (`creature_ai_event`: who casts them; `item_def`: the cables) and 2.4.3's Spell.dbc (each spell cast here
 * is there: their effects' order, Illusion Passive's proc flags and chance).
 * Differently: the cables' chances are success one in three for the first and one in two for the XL (CMaNGOS-tbc's
 * "fail chances" 67 and 50 are given as the chances its effect happens, the XL then the worse: read here as named).
 * Elsewhere: Brewfest's rams are `dmangos.content.brewfest`'s, the Nether Vapor's lightning `dmangos.content.theeye`'s,
 * the Stormcrow Amulet `dmangos.content.zangarmarsh`'s; a smith's Forget (`spell_forget_36435` and the four others)
 * is the engine's own `SPELL_EFFECT_UNLEARN_SPECIALIZATION`, which forgets what a trainer taught only with the
 * specialization (CMaNGOS-tbc's lists, each of them so).
 */
module dmangos.content.spellfades_tbc;

import dmangos.scripting;

/// The cables' chances of reviving: the first's one in three, the XL's one in two.
immutable SpellRule[] spellRules = [SpellRule(8342, effectChances: [33, 100, 100]),
    SpellRule(22_999, effectChances: [50, 100, 100])];

/**
 * Drunken Skull Crack (29690, a Ghostly Steward's) and Drunken Haze (37591, a Bloodmaul Brewmaster's): as its stun
 * (the first) or its haste (the second) wears off, its player is as much less drunk as its drink made it.
 */
@spell("spell_inebriate_removal")
struct InebriateRemoval
{
    void on(ref SpellContext it, const ref AuraEnded e)
    {
        const skullCrack = it.spellId == 29_690;
        if (e.target.isPlayer && e.effect == (skullCrack ? 1 : 0))
            it.inebriate(e.target, -it.effectValue(skullCrack ? 2 : 1));
    }
}

/// Illusion Passive (7131, an illusion's own aura): struck, the illusion fades a second on.
@spell("spell_illusion_passive")
struct IllusionPassive
{
    void on(ref SpellContext it, const ref AuraProcced e)
    {
        if (e.caster.isCreature)
            it.despawn(e.caster, 1000);
    }
}

/// Goblin Jumper Cables (8342) and their XL (22999): failing to revive, they shock their user (Defibrillated!, 8338
/// and 23055).
@spell("spell_goblin_jumper_cables")
struct GoblinJumperCables
{
    void on(ref SpellContext it, const ref EffectFailed e)
    {
        if (e.effect == 0)
            it.castSpell(e.caster, it.spellId == 8342 ? 8338 : 23_055, e.caster);
    }
}
