/// Battle for Mount Hyjal (map 534): the four bosses of the waves: Rage Winterchill, Anetheron, Kaz'rogal, Azgalor.
///
/// Facts from CMaNGOS-tbc's `boss_rage_winterchill`, `boss_anetheron`, `boss_kazrogal` and `boss_azgalor` (their
/// timers and choices), 2.4.3's Spell.dbc (each spell below is there) and broadcast_text (each line).
/// - Each comes with its wave's words on its way, kills with its words, and dies with its words (Kaz'rogal's sound).
/// - Rage Winterchill: Frost Armor, Icebolt, Frost Nova and Death and Decay at a player (each with his words; the
///   decay's ticks on Jaina half a percent of her health); Berserk at ten minutes, then each five.
/// - Anetheron: Vampiric Aura; Carrion Swarm and Sleep (never his victim), each with his words; Inferno at a player
///   (his words): a Towering Infernal, still and burning (Infernal Immolation) a moment, then at the raid (Infernal
///   Stun); Berserk; his infernals gone as he resets, dead as he dies.
/// - Kaz'rogal: Malevolent Cleave, War Stomp, Cripple; Mark of Kaz'rogal (his words) every 45 seconds, five sooner each
///   time down to ten: a mana user's mana drained, and at none it bursts.
/// - Azgalor: Cleave, Rain of Fire, Howl of Azgalor; Doom at a player but his victim (his words); Berserk.
/// (Done in the script, as this engine has it not: Mark of Kaz'rogal's targets (with mana now, not mana users).)
module dmangos.content.hyjalbosses;

import dmangos.scripting;
import dmangos.content.hyjal : anetheron, toweringInfernal;

/// Its words as it comes (CMaNGOS-tbc's `JustRespawned`), and at each player it kills (one of three).
private void comes(ref CreatureContext me, uint words)
{
    me.sayText(words);
}

private void killed(ref CreatureContext me, const ref KilledUnit e, uint[3] words)
{
    if (e.victim.isPlayer)
        me.sayText(words[me.random(3)]);
}

@creature("boss_rage_winterchill")
struct RageWinterchill
{
    static immutable Ability[] abilities = [
        { label: "frostArmor", spell: 31_256, aim: Aim.self, first: span(18_000, 24_000), every: span(30_000, 45_000) },
        { label: "icebolt", spell: 31_249, aim: Aim.randomPlayer, first: span(5000, 9000), every: span(9000, 15_000) },
        { label: "frostNova", spell: 31_250, aim: Aim.randomPlayer, first: span(12_000, 17_000),
          every: span(25_000, 30_000) },
        { label: "deathAndDecay", spell: 31_258, aim: Aim.randomPlayer, first: span(21_000, 28_000),
          every: span(45_000) },
        { label: "berserk", spell: 26_662, aim: Aim.self, first: span(600_000), every: span(300_000), say: 4428 },
    ];
    Abilities!abilities casts;

    void on(ref CreatureContext me, const ref Spawned e) { comes(me, 18_221); }
    void on(ref CreatureContext me, const ref KilledUnit e) { killed(me, e, [18_226, 18_227, 18_228]); }
    void on(ref CreatureContext me, const ref Died e) { me.sayText(18_220); }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell == 31_250) // Frost Nova
            me.sayText(me.random(2) ? 18_225 : 18_224);
        else if (e.spell == 31_258) // Death and Decay
            me.sayText(me.random(2) ? 18_223 : 18_222);
    }
}

/// Death and Decay (31258): on Jaina, each tick half a percent of her health.
@spell("spell_winterchill_death_and_decay") @spellIds(31_258)
struct WinterchillDeathAndDecay
{
    void on(ref SpellContext it, const ref AuraTicked e)
    {
        if (e.target.entry == 17_772)
            it.setAmount(cast(int)(it.maxHealth(e.target) / 200));
    }
}

@creature("boss_anetheron")
struct Anetheron
{
    static immutable Ability[] abilities = [
        { label: "carrionSwarm", spell: 31_306, aim: Aim.randomPlayer, first: span(20_000, 28_000),
          every: span(10_000, 15_000) },
        { label: "sleep", spell: 31_298, aim: Aim.self, first: span(25_000, 32_000), every: span(35_000, 48_000) },
        { label: "inferno", spell: 31_299, aim: Aim.randomPlayer, first: span(30_000, 48_000),
          every: span(50_000, 55_000) },
        { label: "berserk", spell: 26_662, aim: Aim.self, first: span(600_000), every: span(300_000) },
    ];
    Abilities!abilities casts;
    // own timers: a look each half second for the Towering Infernal his Inferno brings (still for 1.5 seconds).
    enum Step : ubyte { infernal, wake }
    Schedule!Step steps;
    EntityRef[8] infernals;
    ubyte infernalCount, looks;
    EntityRef waking;

    void on(ref CreatureContext me, const ref Spawned e) { comes(me, 18_230); }
    void on(ref CreatureContext me, const ref KilledUnit e) { killed(me, e, [18_237, 18_238, 18_239]); }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        if (!me.hasAura(me.self, 31_317))
            me.castSelf(31_317, triggered: true); // Vampiric Aura
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        foreach (one; infernals[0 .. infernalCount])
            me.despawn(one);
        infernalCount = 0;
        steps.clear();
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        me.sayText(18_229);
        foreach (one; infernals[0 .. infernalCount])
            if (me.alive(one))
                me.castAs(one, 7, one, triggered: true); // Suicide
    }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell == 31_306) // Carrion Swarm
            me.sayText(me.random(2) ? 18_234 : 18_233);
        else if (e.spell == 31_298) // Sleep
            me.sayText(me.random(2) ? 18_232 : 18_231);
        else if (e.spell == 31_299) // Inferno: his words, his infernal on its way
        {
            me.sayText(me.random(2) ? 18_236 : 18_235);
            looks = 0;
            steps.after(Step.infernal, 500.msecs);
        }
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.infernal: // a Towering Infernal of his not yet seen: still, burning, at the raid in 1.5 seconds
            ubyte kept; // (those gone make room for the new)
            foreach (one; infernals[0 .. infernalCount])
                if (me.alive(one))
                    infernals[kept++] = one;
            infernalCount = kept;
            EntityRef[16] found;
            foreach (one; found[0 .. me.creaturesNearby(toweringInfernal, 150, found[])])
            {
                import std.algorithm.searching : canFind;

                if (infernals[0 .. infernalCount].canFind(one))
                    continue;
                if (infernalCount < infernals.length)
                    infernals[infernalCount++] = one;
                me.unitFlagsOf(one, UnitFlag.pacified | UnitFlag.stunned); // (still: CMaNGOS's combat script status)
                me.castAs(one, 31_304, one, triggered: true); // Infernal Immolation
                waking = one;
                steps.after(Step.wake, 1500.msecs);
                return;
            }
            if (++looks < 20)
                steps.after(Step.infernal, 500.msecs);
            break;
        case Step.wake:
            if (!waking || !me.alive(waking))
                return;
            me.unitFlagsOf(waking, UnitFlag.pacified | UnitFlag.stunned, set: false);
            me.castAs(waking, 31_302, waking, triggered: true); // Infernal Stun
            if (const prey = me.selectTarget(Pick.random, PickFilter.player))
                me.attack(waking, prey);
            break;
        }
    }
}

/// Sleep (31298): never at Anetheron's victim.
@spell("spell_anetheron_sleep") @spellIds(31_298)
struct AnetheronSleep
{
    void on(ref SpellContext it, const ref TargetChecked e)
    {
        if (e.target == it.victimOf(e.caster))
            it.exclude();
    }
}

@creature("boss_kazrogal")
struct Kazrogal
{
    static immutable Ability[] abilities = [
        { label: "cleave", spell: 31_436, aim: Aim.victim, first: span(6000, 21_000), every: span(6000, 21_000) },
        { label: "warStomp", spell: 31_480, aim: Aim.self, first: span(12_000, 18_000), every: span(15_000, 30_000) },
        { label: "cripple", spell: 31_477, aim: Aim.randomPlayer, first: span(15_000), every: span(12_000, 20_000) },
        { label: "mark", spell: 31_447, aim: Aim.self, first: span(45_000) },
    ];
    Abilities!abilities casts;
    uint marks;

    void on(ref CreatureContext me, const ref Spawned e) { comes(me, 18_240); }
    void on(ref CreatureContext me, const ref KilledUnit e) { killed(me, e, [18_243, 18_244, 18_245]); }
    void on(ref CreatureContext me, const ref Died e) { me.playSound(11_018); }
    void on(ref CreatureContext me, const ref Reset e) { marks = 0; }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell != 31_447) // Mark of Kaz'rogal: his words; the next five seconds sooner, down to ten
            return;
        me.sayText(me.random(2) ? 18_242 : 18_241);
        ++marks;
        casts.reset!"mark"(45_000 - (marks < 7 ? marks : 7) * 5000);
    }
}

/// Mark of Kaz'rogal (31447): on those with mana; one drained to none bursts (31463), the mark gone.
@spell("spell_mark_of_kazrogal") @spellIds(31_447)
struct MarkOfKazrogal
{
    void on(ref SpellContext it, const ref TargetChecked e)
    {
        if (it.power(e.target, Power.mana) <= 0)
            it.exclude();
    }

    void on(ref SpellContext it, const ref AuraTickEnded e)
    {
        if (e.target.isPlayer && it.power(e.target, Power.mana) == 0)
        {
            it.castSpell(e.target, 31_463, e.target);
            it.removeAura(e.target, 31_447);
        }
    }
}

@creature("boss_azgalor")
struct Azgalor
{
    static immutable Ability[] abilities = [
        { label: "cleave", spell: 31_345, aim: Aim.victim, first: span(10_000, 16_000), every: span(8000, 16_000) },
        { label: "rainOfFire", spell: 31_340, aim: Aim.randomPlayer, first: span(25_000), every: span(15_000) },
        { label: "howl", spell: 31_344, aim: Aim.self, first: span(30_000), every: span(18_000, 20_000) },
        { label: "doom", spell: 31_347, aim: Aim.self, first: span(45_000, 55_000), every: span(45_000, 55_000) },
        { label: "berserk", spell: 26_662, aim: Aim.self, first: span(600_000), every: span(300_000) },
    ];
    Abilities!abilities casts;

    void on(ref CreatureContext me, const ref Spawned e) { comes(me, 18_247); }
    void on(ref CreatureContext me, const ref KilledUnit e) { killed(me, e, [18_253, 18_254, 18_255]); }
    void on(ref CreatureContext me, const ref Died e) { me.sayText(18_248); }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell == 31_347) // Doom
            me.sayText(me.random(2) ? 18_251 : 18_252);
    }
}

/// Doom (31347): never at Azgalor's victim.
@spell("spell_azgalor_doom") @spellIds(31_347)
struct AzgalorDoom
{
    void on(ref SpellContext it, const ref TargetChecked e)
    {
        if (e.target == it.victimOf(e.caster))
            it.exclude();
    }
}
