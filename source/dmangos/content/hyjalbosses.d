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
        { label: "frostArmor", spell: 31256, aim: Aim.self, first: span(18_000, 24_000), every: span(30_000, 45_000) },
        { label: "icebolt", spell: 31249, aim: Aim.randomPlayer, first: span(5000, 9000), every: span(9000, 15_000) },
        { label: "frostNova", spell: 31250, aim: Aim.randomPlayer, first: span(12_000, 17_000),
          every: span(25_000, 30_000) },
        { label: "deathAndDecay", spell: 31258, aim: Aim.randomPlayer, first: span(21_000, 28_000),
          every: span(45_000) },
        { label: "berserk", spell: 26662, aim: Aim.self, first: span(600_000), every: span(300_000), say: 4428 },
    ];
    Abilities!abilities casts;

    void on(ref CreatureContext me, const ref Spawned e) { comes(me, 18221); }
    void on(ref CreatureContext me, const ref KilledUnit e) { killed(me, e, [18226, 18227, 18228]); }
    void on(ref CreatureContext me, const ref Died e) { me.sayText(18220); }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell == 31250) // Frost Nova
            me.sayText(me.random(2) ? 18225 : 18224);
        else if (e.spell == 31258) // Death and Decay
            me.sayText(me.random(2) ? 18223 : 18222);
    }
}

/// Death and Decay (31258): on Jaina, each tick half a percent of her health.
@spell("spell_winterchill_death_and_decay") @spellIds(31258)
struct WinterchillDeathAndDecay
{
    void on(ref SpellContext it, const ref AuraTicked e)
    {
        if (e.target.entry == 17772)
            it.setAmount(cast(int)(it.maxHealth(e.target) / 200));
    }
}

@creature("boss_anetheron")
struct Anetheron
{
    static immutable Ability[] abilities = [
        { label: "carrionSwarm", spell: 31306, aim: Aim.randomPlayer, first: span(20_000, 28_000),
          every: span(10_000, 15_000) },
        { label: "sleep", spell: 31298, aim: Aim.self, first: span(25_000, 32_000), every: span(35_000, 48_000) },
        { label: "inferno", spell: 31299, aim: Aim.randomPlayer, first: span(30_000, 48_000),
          every: span(50_000, 55_000) },
        { label: "berserk", spell: 26662, aim: Aim.self, first: span(600_000), every: span(300_000) },
    ];
    Abilities!abilities casts;
    // own timers: a look each half second for the Towering Infernal his Inferno brings (still for 1.5 seconds).
    enum Step : ubyte { infernal, wake }
    Schedule!Step steps;
    EntityRef[8] infernals;
    ubyte infernalCount, looks;
    EntityRef waking;

    void on(ref CreatureContext me, const ref Spawned e) { comes(me, 18230); }
    void on(ref CreatureContext me, const ref KilledUnit e) { killed(me, e, [18237, 18238, 18239]); }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        if (!me.hasAura(me.self, 31317))
            me.castSelf(31317, triggered: true); // Vampiric Aura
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
        me.sayText(18229);
        foreach (one; infernals[0 .. infernalCount])
            if (me.alive(one))
                me.castAs(one, 7, one, triggered: true); // Suicide
    }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell == 31306) // Carrion Swarm
            me.sayText(me.random(2) ? 18234 : 18233);
        else if (e.spell == 31298) // Sleep
            me.sayText(me.random(2) ? 18232 : 18231);
        else if (e.spell == 31299) // Inferno: his words, his infernal on its way
        {
            me.sayText(me.random(2) ? 18236 : 18235);
            looks = 0;
            steps.after(Step.infernal, 500.msecs);
        }
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.infernal: // a Towering Infernal of his not yet seen: still, burning, at the raid in 1.5 seconds
            EntityRef[16] found;
            foreach (one; found[0 .. me.creaturesNearby(toweringInfernal, 150, found[])])
            {
                import std.algorithm.searching : canFind;

                if (infernals[0 .. infernalCount].canFind(one))
                    continue;
                if (infernalCount < infernals.length)
                    infernals[infernalCount++] = one;
                me.unitFlagsOf(one, UnitFlag.pacified | UnitFlag.stunned); // (still: CMaNGOS's combat script status)
                me.castAs(one, 31304, one, triggered: true); // Infernal Immolation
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
            me.castAs(waking, 31302, waking, triggered: true); // Infernal Stun
            if (const prey = me.selectTarget(Pick.random, PickFilter.player))
                me.attack(waking, prey);
            break;
        }
    }
}

/// Sleep (31298): never at Anetheron's victim.
@spell("spell_anetheron_sleep") @spellIds(31298)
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
        { label: "cleave", spell: 31436, aim: Aim.victim, first: span(6000, 21_000), every: span(6000, 21_000) },
        { label: "warStomp", spell: 31480, aim: Aim.self, first: span(12_000, 18_000), every: span(15_000, 30_000) },
        { label: "cripple", spell: 31477, aim: Aim.randomPlayer, first: span(15_000), every: span(12_000, 20_000) },
        { label: "mark", spell: 31447, aim: Aim.self, first: span(45_000) },
    ];
    Abilities!abilities casts;
    uint marks;

    void on(ref CreatureContext me, const ref Spawned e) { comes(me, 18240); }
    void on(ref CreatureContext me, const ref KilledUnit e) { killed(me, e, [18243, 18244, 18245]); }
    void on(ref CreatureContext me, const ref Died e) { me.playSound(11018); }
    void on(ref CreatureContext me, const ref Reset e) { marks = 0; }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell != 31447) // Mark of Kaz'rogal: his words; the next five seconds sooner, down to ten
            return;
        me.sayText(me.random(2) ? 18242 : 18241);
        ++marks;
        casts.reset!"mark"(45_000 - (marks < 7 ? marks : 7) * 5000);
    }
}

/// Mark of Kaz'rogal (31447): on those with mana; one drained to none bursts (31463), the mark gone.
@spell("spell_mark_of_kazrogal") @spellIds(31447)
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
            it.castSpell(e.target, 31463, e.target);
            it.removeAura(e.target, 31447);
        }
    }
}

@creature("boss_azgalor")
struct Azgalor
{
    static immutable Ability[] abilities = [
        { label: "cleave", spell: 31345, aim: Aim.victim, first: span(10_000, 16_000), every: span(8000, 16_000) },
        { label: "rainOfFire", spell: 31340, aim: Aim.randomPlayer, first: span(25_000), every: span(15_000) },
        { label: "howl", spell: 31344, aim: Aim.self, first: span(30_000), every: span(18_000, 20_000) },
        { label: "doom", spell: 31347, aim: Aim.self, first: span(45_000, 55_000), every: span(45_000, 55_000) },
        { label: "berserk", spell: 26662, aim: Aim.self, first: span(600_000), every: span(300_000) },
    ];
    Abilities!abilities casts;

    void on(ref CreatureContext me, const ref Spawned e) { comes(me, 18247); }
    void on(ref CreatureContext me, const ref KilledUnit e) { killed(me, e, [18253, 18254, 18255]); }
    void on(ref CreatureContext me, const ref Died e) { me.sayText(18248); }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell == 31347) // Doom
            me.sayText(me.random(2) ? 18251 : 18252);
    }
}

/// Doom (31347): never at Azgalor's victim.
@spell("spell_azgalor_doom") @spellIds(31347)
struct AzgalorDoom
{
    void on(ref SpellContext it, const ref TargetChecked e)
    {
        if (e.target == it.victimOf(e.caster))
            it.exclude();
    }
}
