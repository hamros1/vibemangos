/**
 * Spell scripts of the classic world and its dungeons that the world DB binds (`spell_script`) and no other script
 * served, the first part of the audit of those names: Baroness Anastari's possession, Battleguard Sartura's
 * whirlwinds, the Eye of C'Thun's turning glare, the Shade of Eranikus's Deep Slumber, the Fel Curse of the Blasted
 * Lands, and the Ultrasafe Transporters' arrival and malfunction.
 *
 * Facts from CMaNGOS-tbc's spell scripts of these names (`boss_baroness_anastari`, `boss_sartura`, `boss_cthun`,
 * `sunken_templeScripts`, `blasted_lands`, `item_scripts`) as the behaviour, the world DB (which creature casts
 * what) and 2.4.3's Spell.dbc (each spell cast here is there; the period of each aura).
 * Differently: a possession's health is looked at each heartbeat of its player (five seconds), not each second;
 * Sartura's hate is wiped as her whirlwind's aura goes (served by id), where CMaNGOS wipes it at its last spin; the
 * eye's turning ends with its forty seconds of glare, where CMaNGOS's eye takes it away.
 */
module dmangos.content.worldspellsa;

import dmangos.scripting;

/**
 * Baroness Anastari's Possess (17244, a charm of a player): she marks the player Possessed (17246) and goes unseen
 * (17250) while it lasts; the player brought under half health is let go; gone, she is seen and the mark goes.
 */
@spell("spell_anastari_possess")
struct AnastariPossess
{
    enum uint possess = 17_244, possessed = 17_246, unseen = 17_250;

    void on(ref SpellContext it, const ref AuraApplied e)
    {
        if (e.effect != 0)
            return;
        it.castSpell(e.caster, possessed, e.target);
        it.castSpell(e.caster, unseen, e.caster);
    }

    void on(ref SpellContext it, const ref AuraHeartbeat e)
    {
        if (e.effect == 0 && ulong(it.health(e.target)) * 2 < it.maxHealth(e.target))
            it.removeAura(e.target, possess);
    }

    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (e.effect != 0)
            return;
        it.removeAura(e.caster, unseen);
        it.removeAura(e.target, possessed);
    }
}

/**
 * The Whirlwind's spin of Battleguard Sartura (26084, each second of her 26083) and of her Royal Guards (26686, of
 * their 26038): its second effect (a script effect on the spinner) turns her on a player near at random, all her hate
 * gone but for that player's; a guard turns one spin in three. The whirlwind over (its aura gone), all the hate is
 * gone, to be won again.
 */
@spell("spell_aq_whirlwind") @spellIds(26_083, 26_038)
struct AqWhirlwind
{
    enum uint guardSpin = 26_686;
    enum float reach = 30;

    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.effect != 1 || !it.inCombat(e.caster) || (it.spellId == guardSpin && it.random(3) != 0))
            return;
        EntityRef[40] near;
        const players = it.playersNear(e.caster, reach, near[]);
        if (players == 0)
            return;
        const pick = near[it.random(cast(uint) players)];
        it.modifyThreat(e.caster, EntityRef.init, -100);
        it.addThreat(e.caster, pick, 100_000);
    }

    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (e.effect == 0 && e.target.isCreature)
            it.modifyThreat(e.target, EntityRef.init, -100);
    }
}

/**
 * The Eye of C'Thun's Rotate Trigger (26137): it starts turning one way or the other (Rotate 360, 26009; Rotate -360,
 * 26136) as its Dark Glare begins.
 */
@spell("spell_cthun_rotate_trigger")
struct CthunRotateTrigger
{
    enum uint rotateLeft = 26_009, rotateRight = 26_136;

    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.effect == 0 && e.target)
            it.castSpell(e.target, it.random(2) ? rotateLeft : rotateRight, e.target);
    }
}

/**
 * Rotate 360 and Rotate -360 (26009, 26136: a periodic trigger each second with no spell of its own, five minutes):
 * each second the eye turns a seventieth of a circle its way and glares again (Dark Glare, 26029, its cone where it
 * now looks), for the forty seconds its glare lasts (`templeofahnqiraj`'s Eye of C'Thun; CMaNGOS's eye takes the
 * turning away as it ends).
 */
@spell("spell_cthun_periodic_rotate")
struct CthunPeriodicRotate
{
    import std.math : PI;

    enum uint rotateRight = 26_136, darkGlare = 26_029, glareSeconds = 40;
    enum float step = PI / 35;

    void on(ref SpellContext it, const ref AuraTicked e)
    {
        if (e.tick >= glareSeconds)
        {
            it.removeAura(e.target, it.spellId);
            return;
        }
        it.turn(e.target, it.spellId == rotateRight ? -step : step);
        it.castSpell(e.target, darkGlare, EntityRef.init);
    }
}

/// The Shade of Eranikus's Deep Slumber (12890): the sleeper is out of his hate (CMaNGOS's `DeepSlumber`).
@spell("spell_deep_slumber")
struct DeepSlumber
{
    void on(ref SpellContext it, const ref AuraApplied e)
    {
        if (e.effect == 0 && e.caster.isCreature)
            it.modifyThreat(e.caster, e.target, -100);
    }
}

/// Fel Curse (12938, the Blasted Lands' quest item at a demon): the one it strikes takes its effect (12941).
@spell("spell_fel_curse")
struct FelCurse
{
    enum uint effect = 12_941;

    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.effect == 0 && e.target)
            it.castSpell(e.target, effect, e.target);
    }
}

/// The Ultrasafe Transporter: Gadgetzan's teleport (23441) landed: its Transporter Arrival (23450).
@spell("spell_gadgetzan_transporter")
struct GadgetzanTransporter
{
    enum uint arrival = 23_450;

    void on(ref SpellContext it, const ref SpellLanded e)
    {
        if (!e.missed && e.target == e.caster)
            it.castSpell(e.caster, arrival, e.caster);
    }
}

/// The Ultrasafe Transporter: Everlook's teleport (23442) landed: one time in six the transporter malfunctions and
/// sets its user afire (Transporter Malfunction, 23449), else its Transporter Arrival (23450).
@spell("spell_everlook_transporter")
struct EverlookTransporter
{
    enum uint arrival = 23_450, afire = 23_449;

    void on(ref SpellContext it, const ref SpellLanded e)
    {
        if (!e.missed && e.target == e.caster)
            it.castSpell(e.caster, it.random(6) ? arrival : afire, e.caster);
    }
}
