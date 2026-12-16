/**
 * Spells whose effect is a script (`spell_scripts`): what their dummy or script effects do.
 */
module dmangos.content.spells;

import dmangos.clientversion : isTbc, isWotlk;
import dmangos.scripting;

/**
 * Life Tap (`spell_life_tap`): the warlock turns health into mana. The health is the effect's amount with the spell
 * power's share, a cost (no damage taken); the mana as much, more by Improved Life Tap (a dummy aura on the spell),
 * given by its own spell (31818, `SMSG_SPELLENERGIZELOG`). A tap that would leave no health does nothing (the warlock
 * does not die of its own spell: CMaNGOS fizzles it).
 */
@spell("spell_life_tap")
struct LifeTap
{
    enum uint manaSpell = 31_818;
    enum ubyte auraDummy = 4; // SPELL_AURA_DUMMY

    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.effect != 0 || e.value <= 0)
            return;
        it.consume(); // done here; the spell has no database script to run besides
        const amount = cast(uint)(e.value + it.spellPower(e.caster));
        if (it.health(e.caster) <= amount)
            return;
        it.damage(e.caster, amount);
        const mana = cast(int)(amount * (it.affectingAuraTotal(e.caster, auraDummy) + 100) / 100);
        if (it.castCustom(e.caster, manaSpell, e.caster, [mana, 0, 0]) != ActionResult.ok)
            it.energize(e.caster, Power.mana, mana); // (a world without the server's spell)
    }
}

/**
 * Execute (`spell_warrior_execute`): as it is cast (whether it then lands or not), its damage spell (20647) strikes,
 * for its amount and all the rage left, each point worth the rank's multiplier.
 */
@spell("spell_warrior_execute")
struct WarriorExecute
{
    enum uint damageSpell = 20_647;

    void on(ref SpellContext it, const ref SpellCast e)
    {
        static if (!isWotlk) // (3.3.5a's is the server's: dmangos.world.spells.physicalclasses)
        {
            const damage = it.effectValue(0) + cast(int)(it.power(e.caster, Power.rage) * it.damageMultiplier(0));
            it.castCustom(e.caster, damageSpell, e.target, [damage, 0, 0]);
        }
    }
}

/// Execute's damage (`spell_warrior_execute_damage`): if it lands, all the rage is spent.
@spell("spell_warrior_execute_damage")
struct WarriorExecuteDamage
{
    void on(ref SpellContext it, const ref SpellLanded e)
    {
        static if (!isWotlk)
            if (!e.missed)
                it.setPower(e.caster, Power.rage, 0);
    }
}

/// Preparation (`spell_preparation`): every other rogue ability's cooldown ends.
@spell("spell_preparation")
struct Preparation
{
    enum uint family = 8; // SPELLFAMILY_ROGUE
    enum uint self = 14_185;

    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.effect != 0)
            return;
        it.consume();
        // 2.4.3's tooltip names its six: Evasion, Sprint, Vanish, Cold Blood, Shadowstep and Premeditation (1.12's:
        // "all other Rogue abilities"); 3.3.5a's five, without Premeditation, and its glyph's "also instantly resets
        // the
        // cooldown of Blade Flurry, Dismantle, and Kick" (56819)
        enum uint glyph = 56_819;
        enum ulong glyphed = 0x4000_0000 | 0x10_0000_0000_0000 | 0x10;
        static if (isWotlk)
            it.resetCooldownsOf(e.caster, family, 0x240_0000_0860 | (it.hasAura(e.caster, glyph) ? glyphed : 0), self);
        else static if (isTbc)
            it.resetCooldownsOf(e.caster, family, 0x260_0000_0860, self);
        else
            it.resetCooldowns(e.caster, family, 0, self);
    }
}

/// Vanish (`spell_vanish`): as it is cast, the rogue stealths at once, by the highest Stealth it knows (its
/// cooldown ended for it).
@spell("spell_vanish")
struct Vanish
{
    enum uint stealth = 1784;

    void on(ref SpellContext it, const ref SpellCast e)
    {
        it.castHighestRank(e.caster, stealth);
    }
}

/// Improved Sap (`spell_improved_sap`): the Sap done, the rogue may stealth again at once.
@spell("spell_improved_sap")
struct ImprovedSap
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        it.consume();
        it.castHighestRank(e.caster, Vanish.stealth);
    }
}

/// Hate to Zero (a creature's spell): the target's threat on the caster is gone; it fights on with
/// whoever has the most now.
@spell("spell_hate_to_zero")
struct HateToZero
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.target)
            it.modifyThreat(e.caster, e.target, -100);
        it.consume();
    }
}

/**
 * Curse of Agony: its damage grows: of its twelve ticks, the first four deal half the average and
 * the last four half again as much, rounded up (the total stays what the spell says: 84 of rank 1's 7 a tick).
 */
@spell("spell_curse_of_agony")
struct CurseOfAgony
{
    void on(ref SpellContext it, const ref AuraTicked e)
    {
        if (e.ticks < 3)
            return;
        const third = e.ticks / 3;
        if (e.tick <= third)
            it.setAmount(e.amount / 2);
        else if (e.tick > e.ticks - third)
            it.setAmount(e.amount + (e.amount + 1) / 2); // (the half a point the first ticks lost)
    }
}

/**
 * Sentry Totem (6495, `spell_sentry_totem`): "Summons an immobile Sentry Totem with $s1 health at your feet for $d that
 * allows vision of nearby area and warns of enemies that attack it. Right-Click on buff to switch back and forth
 * between totem sight and shaman sight" (its tooltip, 1.12.1's and 2.4.3's alike; its aura's "Allows vision through
 * Sentry Totem"). As its aura (effect 1, a dummy) lands on the shaman, the shaman sees from the totem, its air totem;
 * the aura clicked off stays, and the sight switches between the totem and the shaman (CMaNGOS-tbc's `SentryTotem`
 * lets the click take the aura and the totem's sight away for good, which the tooltip does not say). The aura gone,
 * the shaman sees from itself again. Its warning when the totem is struck is the client's.
 */
@spell("spell_sentry_totem")
struct SentryTotemSight
{
    enum uint spell = 6495;
    enum ubyte airSlot = 3;

    void on(ref SpellContext it, const ref AuraApplied e)
    {
        if (e.effect == 1)
            if (const totem = it.totemOf(e.target, airSlot))
                it.seeFrom(e.target, totem);
    }

    void on(ref SpellContext it, const ref AuraCancelling e)
    {
        const totem = it.totemOf(e.target, airSlot);
        if (!totem)
            return; // (no totem to see from: it goes)
        it.refuse();
        it.seeFrom(e.target, it.sightOf(e.target) == totem ? EntityRef.init : totem);
    }

    void on(ref SpellContext it, const ref AuraEnded e)
    {
        const sight = it.sightOf(e.target);
        if (sight && sight == it.totemOf(e.target, airSlot))
            it.seeFrom(e.target);
    }
}

/// The Sentry Totem (3968, `npc_sentry_totem`): destroyed, or gone (its time up, another air totem put down, called
/// back), it takes its aura from its shaman, and with it the sight (CMaNGOS-tbc's `SentryTotemAI`).
@creature("npc_sentry_totem")
struct SentryTotem
{
    void on(ref CreatureContext me, const ref Died e)
    {
        gone(me);
    }

    void on(ref CreatureContext me, const ref Unsummoned e)
    {
        gone(me);
    }

    private static void gone(ref CreatureContext me)
    {
        if (me.owner)
            me.removeAura(me.owner, SentryTotemSight.spell);
    }
}
