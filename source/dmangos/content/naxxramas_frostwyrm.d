/// Sapphiron, Kel'Thuzad, and their creatures and spells in the Frostwyrm Lair.
module dmangos.content.naxxramas_frostwyrm;

import core.time : Duration;
import dmangos.clientversion : byVersion, isWotlk;
import dmangos.content.naxxramas_shared;
import dmangos.scripting;
import dmangos.scripting.encounter : between, retry, where;

// ---------------------------------------------------------------------------
// The Frostwyrm Lair
// ---------------------------------------------------------------------------

/**
 * Sapphiron: his frost aura, Cleave, Tail Sweep, Life Drain, blizzards; above a tenth of his health he
 * returns to the center, freezes players and breathes frost across the room before landing.
 *
 * The copy saves him while he fights (`Naxxramas.setSapphiron`); he asks it to (`NaxxSignal.saveSapphiron`) as each
 * timer or phase moves on, after the change, so that a worker's crash resumes him where he was: his breath begun
 * is cast on (`Creature.saveState` keeps the cast), and lands once.
 */
@creature("boss_sapphiron")
struct Sapphiron
{
    // own timers: the flight, ice blocks, and breath are checkpointed after each phase transition.
    enum uint emoteBreath = 7213, emoteEnraged = 2384;
    enum uint frostAuraTick = 28_531, wrathFrostAura25 = 55_799, wrathTailSweep = 55_697, wrathLifeDrain25 = 55_665;
    enum : uint
    {
        doubleAttack = 19_818,
        frostAura = 28_529,
        berserk = 26_662,
        cleave = 19_983,
        tailSweep = 15_847,
        lifeDrain = 28_542,
        summonBlizzard = 28_560,
        chill = 28_534, /// his blizzard summons a patch of cold where it is every three seconds
        chillArea = 28_547,
        dragonHover = 18_430,
        icebolt = 28_522,
        frostBreathDummy = 30_101, frostBreath = 28_524, iceboltImmunity = 31_800,
    }
    enum Step : ubyte { berserk, air, cleave, tail, drain, blizzard, icebolt, land, ground }
    Schedule!Step steps;
    bool inAir;
    ubyte icebolts;
    EntityRef[] frozen;
    EntityRef[] splashed;
    static immutable flight = Location(3522.386f, -5236.784f, 137.709f);

    mixin(encounterOf!"NaxxEncounter.sapphiron");

    void on(ref CreatureContext me, const ref Spawned e)
    {
        if (!me.hasAura(me.self, doubleAttack))
            me.castSelf(doubleAttack, triggered: true);
        // Born, he takes the raid in his lair at once; come again after a wipe and a restart, he waits to be pulled.
        if (me.askDungeon(NaxxEncounter.sapphiron) == EncounterState.special)
            me.zoneCombat();
    }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell == frostBreath)
            me.signalDungeon(NaxxSignal.saveSapphiron); // landed: a crash from now on must not breathe it again
    }

    /// `step` again after `interval` (one whose cast failed: soon), the change saved.
    private void again(ref CreatureContext me, Step step, bool casted, Duration interval)
    {
        steps.after(step, casted ? interval : retry);
        if (casted)
            me.signalDungeon(NaxxSignal.saveSapphiron);
    }

    void engaged(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.castSelf(isWotlk ? naxxRaidSpell(me, frostAuraTick, wrathFrostAura25) : frostAura, triggered: true);
        steps.after(Step.berserk, 15 * 60.seconds);
        steps.after(Step.air, 46.seconds);
        groundSteps(me);
        me.signalDungeon(NaxxSignal.saveSapphiron); // his timers with the fight the copy saved as it began
    }

    private void groundSteps(ref CreatureContext me)
    {
        steps.after(Step.cleave, 5.seconds);
        steps.after(Step.tail, 12.seconds);
        steps.after(Step.drain, 11.seconds);
        steps.after(Step.blizzard, 15.seconds);
    }

    private void clearIce(ref CreatureContext me)
    {
        foreach (target; frozen)
        {
            me.removeAura(target, icebolt);
            static if (!isWotlk)
                me.removeAura(target, iceboltImmunity);
        }
        frozen = null;
        splashed = null;
        me.signalDungeon(NaxxSignal.clearIceBlocks);
    }

    void died(ref CreatureContext me) { clearIce(me); }

    /// An Icebolt at one of the raid not frozen and not beside a block; whether it froze one (the copy saved him).
    private bool freeze(ref CreatureContext me)
    {
        import std.algorithm.searching : canFind;
        EntityRef[40] raid;
        const count = me.threatList(raid[]);
        EntityRef[] eligible;
        foreach (who; raid[0 .. count])
            if (who.isPlayer && me.alive(who) && !frozen.canFind(who) && !splashed.canFind(who))
                eligible ~= who;
        if (!eligible.length)
            return false;
        const target = eligible[me.random(cast(uint) eligible.length)];
        if (me.castSpell(icebolt, target, triggered: true) != ActionResult.ok || !me.hasAura(target, icebolt))
            return false;
        frozen ~= target;
        static if (!isWotlk)
            me.castAs(target, iceboltImmunity, target, triggered: true);
        Location block;
        if (me.locationOf(target, block))
            foreach (who; raid[0 .. count])
            {
                Location at;
                if (who.isPlayer && me.locationOf(who, at) && (at.x - block.x) ^^ 2
                    + (at.y - block.y) ^^ 2 + (at.z - block.z) ^^ 2 <= 100 && !splashed.canFind(who))
                    splashed ~= who;
            }
        // Last: the copy makes the block and saves it with him, as he is now.
        me.signalDungeon(NaxxSignal.freezePlayer, cast(int) target.guid);
        return true;
    }

    void reset(ref CreatureContext me)
    {
        clearIce(me);
        inAir = false;
        me.flying(on: false);
        me.melee(on: true);
        me.combatMovement(on: true);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.berserk:
            if (me.castSelf(berserk) == ActionResult.ok)
            {
                me.sayText(emoteEnraged);
                me.signalDungeon(NaxxSignal.saveSapphiron);
            }
            else
                steps.after(step, retry);
            break;
        case Step.air:
            if (me.healthPercent <= 10)
                break;
            inAir = true;
            foreach (s; [Step.cleave, Step.tail, Step.drain, Step.blizzard])
                steps.cancel(s);
            me.melee(on: false);
            me.combatMovement(on: false);
            me.emote(254); // EMOTE_ONESHOT_LIFTOFF
            me.teleport(flight);
            me.flying(on: true);
            static if (!isWotlk)
                me.castSelf(dragonHover, triggered: true);
            icebolts = 0;
            steps.after(Step.icebolt, 8.seconds);
            me.signalDungeon(NaxxSignal.saveSapphiron);
            break;
        case Step.icebolt:
            const targetsToFreeze = isWotlk ? (me.heroic ? 3 : 2) : 5;
            if (icebolts < targetsToFreeze)
            {
                ++icebolts;
                steps.after(step, 3.seconds);
                if (!freeze(me)) // last: it has the copy save him
                    me.signalDungeon(NaxxSignal.saveSapphiron); // nobody to freeze: his count moved on
            }
            else
            {
                me.sayText(emoteBreath);
                me.castSelf(frostBreathDummy, triggered: true);
                steps.after(Step.land, 8.seconds);
                me.castSelf(frostBreath);
                me.signalDungeon(NaxxSignal.saveSapphiron); // his breath begun: a crash resumes its cast
            }
            break;
        case Step.land:
            clearIce(me);
            static if (!isWotlk)
                me.removeAura(me.self, dragonHover);
            me.emote(293); // EMOTE_ONESHOT_LAND
            me.flying(on: false);
            steps.after(Step.ground, 2.seconds);
            me.signalDungeon(NaxxSignal.saveSapphiron);
            break;
        case Step.ground:
            inAir = false;
            me.melee(on: true);
            me.combatMovement(on: true);
            if (const t = me.selectTarget(Pick.topThreat))
                me.attack(t);
            groundSteps(me);
            steps.after(Step.air, 67.seconds);
            me.signalDungeon(NaxxSignal.saveSapphiron);
            break;
        case Step.cleave:
            const cleaved = me.castSpell(cleave) == ActionResult.ok;
            again(me, step, cleaved, cleaved ? between(me, 5000, 10_000) : retry);
            break;
        case Step.tail:
            const swept = me.castSelf(isWotlk ? wrathTailSweep : tailSweep) == ActionResult.ok;
            again(me, step, swept, swept ? between(me, 15_000, 20_000) : retry);
            break;
        case Step.drain:
            again(me, step, me.castSelf(naxxRaidSpell(me, lifeDrain, wrathLifeDrain25)) == ActionResult.ok, 24.seconds);
            break;
        case Step.blizzard:
            // Summon Blizzard (28560): its player calls the Blizzard (28561, five minutes) at their feet, and it goes
            // after a player of his choosing (CMaNGOS's `SummonBlizzard`, `JustSummoned`). Its Chill (28534, its
            // template's aura) chills and slows those it passes over.
            if (const target = me.selectTarget(Pick.random, PickFilter.player))
            {
                Location at;
                if (me.locationOf(target, at))
                {
                    const chased = me.selectTarget(Pick.random, PickFilter.player);
                    me.summon(npcBlizzard, at, 300_000, chased ? chased : target);
                }
            }
            again(me, step, casted: true, isWotlk && me.heroic ? 7.seconds : 20.seconds);
            break;
        }
    }
}

static if (isWotlk)
{
    /// Sapphiron's Blizzard: 3.3.5a has no aura on it, it chills those about it every three seconds.
    @creature("boss_wrath_blizzard")
    struct SapphironBlizzard
    {
        enum Step : ubyte { chill }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.melee(on: false);
            steps.every(Step.chill, 3.seconds);
        }

        void on(ref CreatureContext me, Step step) { me.castSelf(naxxRaidSpell(me, 28_547, 55_699), triggered: true); }
    }
}

/**
 * What the server keeps of this raid's spells (`SpellRule`). The auras a gateway player's checkpoint keeps
 * (`Character.encounterAuraRecoveryState`):
 * $(UL
 *   $(LI Sapphiron's Icebolt freeze and the immunity that goes with it, which last until he lands: a crash's
 *     outage, which his timers do not count, does not count against them either; and his Life Drain;)
 *   $(LI the Horsemen's marks, with their stacks;)
 *   $(LI Kel'Thuzad's Frost Blast and Detonate Mana, a few seconds each, which wait with his fight's timers too;
 *     Frost Blast's ticks are saved one by one.))
 * And the detonation's burn, which strikes those about the player and not the player.
 */
immutable SpellRule[] spellRules = [
    SpellRule(Sapphiron.icebolt, keptThroughCrash: true, pausesWithFight: true),
    SpellRule(Sapphiron.iceboltImmunity, keptThroughCrash: true, pausesWithFight: true),
    // The 40-player Classic encounter curses ten random players (Warcraft Wiki, Sapphiron (Classic)).
    SpellRule(Sapphiron.lifeDrain, keptThroughCrash: true, areaRandomPlayerLimit: byVersion!(10, 0, 0)),
    SpellRule(Sapphiron.frostAuraTick, resistsPeriodicDamage: byVersion!(1, 0, 0) != 0),
    SpellRule(Sapphiron.chillArea, resistsPeriodicDamage: byVersion!(1, 0, 0) != 0,
        groundTicksOnTarget: byVersion!(1, 0, 0) != 0),
    SpellRule(Kelthuzad.frostBlast, keptThroughCrash: true, pausesWithFight: true, savedEachTick: true),
    SpellRule(Kelthuzad.manaDetonation, keptThroughCrash: true, pausesWithFight: true),
    SpellRule(DetonateManaKelthuzad.detonation, harmsFriendsAround: true),
    // Sapphiron's Frost Breath (both ranks): from where it lands, at those it sees there and not behind an ice block.
    SpellRule(Sapphiron.frostBreath, areaSeenFromCenter: true),
    SpellRule(29_318, areaSeenFromCenter: true),
] ~ (isWotlk ? [SpellRule(Sapphiron.wrathLifeDrain25, keptThroughCrash: true)] : []);

static if (isWotlk)
{
    /// A raider still frozen by Icebolt is protected from Sapphiron's breath.
    @spell("spell_wrath_sapphiron_breath") @spellIds(Sapphiron.frostBreath, 29_318)
    struct FrostBreathIcebolt
    {
        void on(ref SpellContext it, const ref TargetChecked e)
        {
            if (it.hasAura(e.target, Sapphiron.icebolt))
                it.exclude();
        }
    }
}

/**
 * Kel'Thuzad's Frost Blast (27808): each second of its stun, he strikes the player for a quarter of their health and a
 * bit more (29879, 26% of the most they have; CMaNGOS's `FrostBlast`).
 */
@spell("spell_kel_thuzad_frost_blast")
struct FrostBlastKelthuzad
{
    enum uint damage = 29_879;

    void on(ref SpellContext it, const ref AuraTicked e)
    {
        if (e.effect != 1)
            return;
        it.consume();
        if (const amount = it.maxHealth(e.target) * 26 / 100)
            it.castCustom(e.caster, damage, e.target, [cast(int) amount, 0, 0]);
    }
}

/**
 * Kel'Thuzad's Detonate Mana (27819): at its five seconds, half the player's mana burns, and as much strikes those
 * about them (27820, the player's; CMaNGOS's `DetonateManaKelThuzad`).
 */
@spell("spell_detonate_mana_kt") @spellIds(Kelthuzad.manaDetonation)
struct DetonateManaKelthuzad
{
    enum uint detonation = 27_820;

    void on(ref SpellContext it, const ref AuraTicked e)
    {
        it.consume();
        const mana = it.power(e.target, Power.mana);
        const burnt = mana / 2;
        if (burnt <= 0)
            return;
        it.setPower(e.target, Power.mana, mana - burnt);
        it.castCustom(e.target, detonation, e.target, [burnt, 0, 0]);
    }
}

/// Chains of Kel'Thuzad (28408): its script effect has him chain the raid (`Kelthuzad.chainRaid`).
@spell("spell_chains_kel_thuzad")
struct ChainsOfKelthuzad
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.effect == 0 && e.caster.entry == npcKelthuzad)
            it.signal(e.caster, NaxxSignal.chains);
    }
}

/// Chains of Kel'Thuzad's charm (28410) went from a raider, its time up or broken: its scale (28409) goes with it.
@spell("spell_chains_kel_thuzad_charm") @spellIds(28_410)
struct ChainsOfKelthuzadCharm
{
    void on(ref SpellContext it, const ref AuraEnded e)
    {
        static if (!isWotlk)
            it.removeAura(e.target, 28_409);
    }
}

/**
 * Kel'Thuzad: summons the dead from his alcoves for five minutes while he channels; then fights with
 * Frostbolt, Frost Bolt Nova, Mana Detonation, Shadow Fissure and Frost Blast; below 40% the Lich King
 * sends him Guardians of Icecrown. His Chains turn raiders against their allies, and he breaks
 * the shackles when more than three of them are shackled (the copy counts them). A raid that wipes while he
 * channels (nobody alive in his chamber) leaves him to give up.
 *
 * The copy saves him, his minions and his guardians while he fights (`Naxxramas.setKelthuzad`); he asks it to
 * (`NaxxSignal.saveKelthuzad`) as each wave, phase or timer moves on, after the change, so that a worker's crash
 * resumes him where he was: channelling in his first phase, with the waves still to come and none twice, or fighting
 * with his guardians sent and those to come. His Chains are his to keep: the raiders he holds, back in the copy
 * after a crash, are his again until the Chains' saved time is up (`Step.unchain`).
 */
@creature("boss_kelthuzad")
struct Kelthuzad
{
    // own timers: waves, guardians, frost casts, and charm share the checkpointed phase schedule.
    enum uint saySummonMinions = 12_999, sayRequestAid = 12_998, sayAnswerRequest = 12_994, sayFrostBlast = 13_020,
        deathLine = 13_019;
    static immutable uint[3] aggroLines = [12_995, 12_996, 12_997];
    enum uint slayLine = 13_021;
    enum : uint
    {
        channelVisual = 29_423, // "Kel'Thuzad Channel": pulses its effect (29422) every second
        frostBolt = 28_478,
        frostBoltNova = 28_479,
        manaDetonation = 27_819,
        shadowFissure = 27_810,
        frostBlast = 27_808,
        guardianInit = 29_898,     /// the copy starts counting shackled guardians (event 10536)
        clearAllShackles = 29_910,
        chains = 28_408, chainsTarget = 28_410, chainsScale = 28_409,
    }
    enum uint sayShackles = 13_492;
    /// The Guardians of Icecrown the Lich King sends, one every ten seconds.
    enum ubyte guardianCount = 5;
    /// How long his Chains hold a raider (28410's twenty seconds).
    enum chainsLast = 20.seconds;
    /// How far from him the raid fights in his first phase: with nobody alive within it, the raid wiped.
    enum float chamber = 120;

    enum Step : ubyte { soldiers, abominations, weavers, phase2, frostBolt, nova, detonation, fissure, blast,
        guardians, lichKing, chains, unchain, introSoldiers, introAbominations, introWeavers, introOver }
    Schedule!Step steps;
    ubyte phase, guardiansSent;
    EntityRef[] chained;

    /**
     * His first phase (CMaNGOS's `boss_kelthuzad`): at 4, 9 and 12 seconds nine soldiers, three abominations and a
     * soul weaver in each of the seven alcoves, idle there unless someone comes near; and from the alcoves, ever
     * faster, the minions that walk out to him and join his fight as they reach him: 120 soldiers, 14 abominations,
     * 14 soul weavers. At 5:10 the alcoves' idle ones go, and he speaks; at 5:25 he fights.
     */
    static struct Wave
    {
        uint entry;
        uint firstMs;          /// its periodic summoning begins (from his first pulse)
        ubyte[2][] rates;      /// how many come at each pace: [count, seconds apart]
    }
    static immutable Wave[3] waves = [
        Wave(npcSoldierFrozen, 7000, [[13, 5], [15, 4], [18, 3], [27, 2], [47, 1]]),
        Wave(npcUnstoppableAbom, 15_000, [[2, 30], [2, 25], [5, 20], [3, 15], [2, 10]]),
        Wave(npcSoulWeaver, 1000, [[1, 40], [1, 20], [3, 30], [9, 15]]),
    ];
    enum ubyte[3] introPerAlcove = [9, 3, 1];
    enum uint introOverMs = (isWotlk ? 3 * 60 + 33 : 5 * 60 + 10) * 1000;
    enum uint phaseTwoMs = (isWotlk ? 3 * 60 + 48 : 5 * 60 + 25) * 1000;
    /// Those of each wave summoned so far.
    ushort[3] summoned;
    /// The alcoves' idle ones, those walking out to him, and those that reached him and fight: his to send on after
    /// a crash (the copy leaves his first phase's minions to him).
    EntityRef[] intro, walking, arrived;

    /// How long until the next of wave `w`, its `summoned[w]` come already; zero: none more.
    private uint nextInMs(size_t w) const
    {
        uint done;
        foreach (rate; waves[w].rates)
        {
            done += rate[0];
            if (summoned[w] < done)
                return rate[1] * 1000;
        }
        return 0;
    }

    /// The copy checkpoints him as he is now: called last, after the change.
    private void save(ref CreatureContext me)
    {
        me.signalDungeon(NaxxSignal.saveKelthuzad);
    }

    private void releaseRaid(ref CreatureContext me)
    {
        foreach (who; chained)
        {
            me.removeAura(who, chainsTarget);
            static if (!isWotlk)
                me.removeAura(who, chainsScale);
        }
        chained = null;
        steps.cancel(Step.unchain);
    }

    /// `who` is his: the Chains' charm and their scale on them, and no threat of theirs left.
    private bool chain(ref CreatureContext me, EntityRef who)
    {
        if (me.castSpell(chainsTarget, who, triggered: true) != ActionResult.ok || !me.hasAura(who, chainsTarget))
            return false;
        static if (!isWotlk)
            me.castAs(who, chainsScale, who, triggered: true);
        me.modifyThreat(who, -100);
        return true;
    }

    private void chainRaid(ref CreatureContext me)
    {
        const tank = me.victim;
        if (!tank.isPlayer || !me.alive(tank) || me.distanceTo(tank) > 100)
            return;
        EntityRef[40] threat;
        EntityRef[] others;
        foreach (who; threat[0 .. me.threatList(threat[])])
            if (who != tank && who.isPlayer && me.alive(who) && me.distanceTo(who) <= 100)
                others ~= who;
        if (others.length <= 4)
            return;
        releaseRaid(me);
        EntityRef[5] chosen;
        chosen[0] = tank;
        foreach (ref who; chosen[1 .. $])
        {
            const i = me.random(cast(uint) others.length);
            who = others[i];
            others[i] = others[$ - 1];
            others.length--;
        }
        me.sayText(13_017 + me.random(2));
        foreach (who; chosen)
            if (chain(me, who))
                chained ~= who;
        if (chained.length)
        {
            steps.after(Step.unchain, chainsLast);
            save(me);
        }
    }

    /**
     * A player is back in his copy (after a crash, say). Channelling, he channels on, untouchable; fighting, he takes
     * them into his fight. One his Chains held when the copy was saved is his again until the Chains' saved time is
     * up; one they no longer hold is free of any Chains its own save brought back.
     */
    private void playerBack(ref CreatureContext me, EntityRef player)
    {
        import std.algorithm.searching : canFind;

        if (phase == 1)
        {
            // Back after a crash: those walking out go on to him, those that reached him fight, the alcoves' idle
            // ones stay idle.
            channel(me);
            foreach (minion; walking)
                if (me.alive(minion))
                    me.moveCreature(minion, me.location, 0, run: false);
            foreach (minion; arrived)
                if (me.alive(minion))
                    me.attack(minion, player);
            return;
        }
        if (phase < 2)
            return;
        me.zoneCombat();
        me.removeAura(player, chainsTarget);
        static if (!isWotlk)
            me.removeAura(player, chainsScale);
        if (chained.canFind(player) && steps.pending(Step.unchain) && me.alive(player))
            chain(me, player);
    }

    /// His first phase as it holds him: untouchable, rooted, no melee.
    private void channel(ref CreatureContext me)
    {
        me.unitFlags(UnitFlag.uninteractible, set: true);
        me.rooted(on: true);
        me.melee(on: false);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == NaxxSignal.chains)
            return chainRaid(me);
        if (e.id == NaxxSignal.kelthuzadPlayerBack)
            return playerBack(me, EntityRef(cast(uint) e.value));
        if (e.id == NaxxSignal.clearShackles)
        {
            me.sayText(sayShackles);
            me.castSelf(clearAllShackles, triggered: true);
            return;
        }
        if (e.id != NaxxSignal.startKt || phase)
            return;
        // Phase one: he channels, untouchable, while his minions come from the alcoves.
        phase = 1;
        summoned = 0;
        intro = walking = arrived = null;
        me.sayText(saySummonMinions);
        me.castSelf(channelVisual, triggered: true);
        channel(me);
        steps.after(Step.introSoldiers, 4.seconds);
        steps.after(Step.introAbominations, 9.seconds);
        steps.after(Step.introWeavers, 12.seconds);
        foreach (w, step; [Step.soldiers, Step.abominations, Step.weavers])
            steps.after(step, (waves[w].firstMs + nextInMs(w)).msecs);
        steps.after(Step.introOver, introOverMs.msecs);
        steps.after(Step.phase2, phaseTwoMs.msecs);
        save(me);
    }

    /**
     * A minion of `entry` from one of the alcoves, after someone. Called last in its step: the copy saves it with
     * him as it comes (`Naxxramas.on(CreatureLoaded)`), so his timer for the next is already set.
     */
    private void fromAlcove(ref CreatureContext me, uint entry)
    {
        EntityRef[12] alcoves;
        const n = me.creaturesNearby(npcWorldTrigger, 120, alcoves[]);
        if (!n)
            return;
        me.summon(entry, where(me, alcoves[me.random(cast(uint) n)]), 0,
            me.selectTarget(Pick.random, PickFilter.player));
    }

    /// A minion of his first phase's waves out of a random alcove, walking to him (it fights as it reaches him).
    private void walkOut(ref CreatureContext me, uint entry)
    {
        EntityRef[12] alcoves;
        const n = me.creaturesNearby(npcWorldTrigger, 120, alcoves[]);
        if (!n)
            return;
        if (const minion = me.summon(entry, near(me, where(me, alcoves[me.random(cast(uint) n)]), 4)))
        {
            walking ~= minion;
            me.moveCreature(minion, me.location, 0, run: false);
        }
    }

    /// `count` of `entry` idle in each alcove, within a few yards of it.
    private void introIn(ref CreatureContext me, uint entry, ubyte count)
    {
        EntityRef[12] alcoves;
        foreach (alcove; alcoves[0 .. me.creaturesNearby(npcWorldTrigger, 120, alcoves[])])
            foreach (_; 0 .. count)
                if (const minion = me.summon(entry, near(me, where(me, alcove), 10)))
                    intro ~= minion;
    }

    /// A place within `yards` of `at`.
    private static Location near(ref CreatureContext me, Location at, uint yards)
    {
        import std.math : cos, sin, PI;

        const angle = me.random(360) * PI / 180, d = float(me.random(yards * 10)) / 10;
        at.x += d * cos(angle);
        at.y += d * sin(angle);
        return at;
    }

    /// One of his waves reached him: it fights.
    void on(ref CreatureContext me, const ref SummonedArrived e)
    {
        import std.algorithm.mutation : remove;
        import std.algorithm.searching : countUntil;

        const i = walking.countUntil(e.summoned);
        if (i < 0)
            return;
        walking = walking.remove(i);
        arrived ~= e.summoned;
        if (const target = me.selectTarget(Pick.random, PickFilter.player))
            me.attack(e.summoned, target);
        save(me);
    }

    void on(ref CreatureContext me, const ref SummonedDied e)
    {
        import std.algorithm.mutation : remove;
        import std.algorithm.searching : countUntil;

        foreach (list; [&intro, &walking, &arrived])
        {
            const i = (*list).countUntil(e.summoned);
            if (i >= 0)
                *list = (*list).remove(i);
        }
    }

    /// Whether `minion` is still at an alcove (idle there, not drawn out into the fight).
    private bool nearAlcove(ref CreatureContext me, EntityRef minion)
    {
        EntityRef[12] alcoves;
        const at = where(me, minion);
        foreach (alcove; alcoves[0 .. me.creaturesNearby(npcWorldTrigger, 120, alcoves[])])
        {
            const there = where(me, alcove);
            if (at.distanceSq2d(there) <= 16 * 16)
                return true;
        }
        return false;
    }

    /// Whether anyone of the raid lives in his chamber; nobody, and the raid wiped in his first phase.
    private bool raidHere(ref CreatureContext me)
    {
        EntityRef[1] anyone;
        return me.playersNear(chamber, anyone[]) > 0;
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        if (phase >= 2)
            me.sayText(aggroLines[me.random(3)]);
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            me.sayText(slayLine);
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (phase == 2 && e.after < (isWotlk ? 45 : 40))
        {
            phase = 3;
            me.sayText(sayRequestAid);
            static if (!isWotlk)
                me.castSelf(guardianInit, triggered: true);
            steps.after(Step.lichKing, 4.seconds);
            steps.after(Step.guardians, (isWotlk ? 8 : 5).seconds);
            save(me);
        }
    }

    /// Wave `w` of his first phase: its next timed (if any more come), then its minion (last: the copy saves both).
    private void wave(ref CreatureContext me, Step step, size_t w)
    {
        if (phase != 1)
            return;
        if (!raidHere(me))
            return giveUp(me);
        ++summoned[w];
        if (const next = nextInMs(w))
            steps.after(step, next.msecs);
        walkOut(me, waves[w].entry);
        save(me);
    }

    /// An intro batch: `count` of `entry` in each alcove.
    private void introBatch(ref CreatureContext me, uint entry, ubyte count)
    {
        if (phase != 1)
            return;
        if (!raidHere(me))
            return giveUp(me);
        introIn(me, entry, count);
        save(me);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.soldiers:
            wave(me, step, 0);
            break;
        case Step.abominations:
            wave(me, step, 1);
            break;
        case Step.weavers:
            wave(me, step, 2);
            break;
        case Step.introSoldiers, Step.introAbominations, Step.introWeavers:
            const w = step - Step.introSoldiers;
            introBatch(me, waves[w].entry, introPerAlcove[w]);
            break;
        case Step.introOver:
            // The alcoves' idle ones go (those that something drew out of their alcove fight on), and he speaks.
            foreach (minion; intro)
                if (me.alive(minion) && nearAlcove(me, minion))
                    me.despawn(minion);
            intro = null;
            me.sayText(aggroLines[me.random(3)]);
            save(me);
            break;
        case Step.phase2:
            phase = 2;
            me.interrupt();
            me.removeAura(me.self, channelVisual);
            me.unitFlags(UnitFlag.uninteractible, set: false);
            me.rooted(on: false);
            me.melee(on: true);
            me.zoneCombat();
            walking = arrived = null;
            steps.after(Step.frostBolt, between(me, 1000, 60_000));
            if (!isWotlk || me.heroic)
                steps.after(Step.chains, 60.seconds);
            steps.after(Step.nova, 15.seconds);
            steps.after(Step.detonation, 20.seconds);
            steps.after(Step.fissure, 25.seconds);
            steps.after(Step.blast, between(me, 30_000, 60_000));
            save(me);
            break;
        case Step.frostBolt:
            const bolted = me.castSpell(naxxRaidSpell(me, frostBolt, 55_802)) == ActionResult.ok;
            again(me, step, bolted, between(me, 1000, 60_000));
            break;
        case Step.nova:
            again(me, step, me.castSelf(naxxRaidSpell(me, frostBoltNova, 55_807)) == ActionResult.ok, 15.seconds);
            break;
        case Step.detonation:
            const target = me.selectTarget(Pick.random, PickFilter.player | PickFilter.manaUser);
            again(me, step, target && me.castSpell(manaDetonation, target) == ActionResult.ok, 20.seconds);
            break;
        case Step.fissure:
            const target = me.selectTarget(Pick.random, PickFilter.player);
            again(me, step, target && me.castSpell(shadowFissure, target) == ActionResult.ok, 25.seconds);
            break;
        case Step.blast:
            const target = me.selectTarget(Pick.random, PickFilter.player);
            const blasted = target && me.castSpell(frostBlast, target) == ActionResult.ok;
            if (blasted && me.random(2))
                me.sayText(sayFrostBlast);
            again(me, step, blasted, between(me, 30_000, 60_000));
            break;
        case Step.chains:
            again(me, step, me.castSelf(chains) == ActionResult.ok, 60.seconds);
            break;
        case Step.unchain:
            releaseRaid(me);
            save(me);
            break;
        case Step.lichKing:
            EntityRef[1] lichKing;
            if (me.creaturesNearby(16_980, 200, lichKing[]))
                me.sayAs(lichKing[0], sayAnswerRequest);
            break;
        case Step.guardians:
            const count = isWotlk ? (me.heroic ? 4 : 2) : guardianCount;
            if (guardiansSent < count)
            {
                ++guardiansSent;
                steps.after(step, (isWotlk ? 6 : 10).seconds);
                fromAlcove(me, npcGuardianIcecrown);
                save(me);
            }
            break;
        }
    }

    /// `step` again after `interval` (one whose cast failed: soon), the change saved.
    private void again(ref CreatureContext me, Step step, bool casted, Duration interval)
    {
        steps.after(step, casted ? interval : retry);
        if (casted)
            save(me);
    }

    /// Home, as before the fight: the copy's encounter failed (it lets his minions go).
    private void reset(ref CreatureContext me)
    {
        releaseRaid(me);
        steps.clear();
        phase = guardiansSent = 0;
        summoned = 0;
        intro = walking = arrived = null;
        me.removeAura(me.self, channelVisual);
        me.unitFlags(UnitFlag.uninteractible, set: false);
        me.rooted(on: false);
        me.melee(on: true);
        me.signalDungeon(NaxxEncounter.kelthuzad, EncounterState.failed);
    }

    /// The raid wiped while he channelled: nobody left to fight, he is home again (he never entered combat to leave).
    private void giveUp(ref CreatureContext me)
    {
        me.interrupt();
        reset(me);
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        reset(me);
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        releaseRaid(me);
        steps.clear();
        me.sayText(deathLine);
        me.signalDungeon(NaxxEncounter.kelthuzad, EncounterState.done);
    }
}

/// A Guardian of Icecrown: Blood Tap as it fights on; every two seconds it tells the copy whether it is
/// shackled (Guardian of Icecrown, event 10537).
@creature("npc_icecrown_guardian")
struct IcecrownGuardian
{
    // own timers: shackle events adjust the guardian's behavior without restarting its blood taps.
    enum uint guardianPassive = 29_897, bloodTap = 28_470, guardianShackle = 29_899;
    /// Shackle Undead, its three ranks.
    static immutable uint[3] shackleUndead = [9484, 9485, 10_955];
    enum Step : ubyte { tap, shackleCheck }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        static if (!isWotlk)
        {
            if (!me.hasAura(me.self, guardianPassive))
                me.castSelf(guardianPassive, triggered: true);
            steps.every(Step.shackleCheck, 2.seconds);
        }
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        steps.after(Step.tap, 15.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.tap:
            steps.after(step, me.castSelf(bloodTap) == ActionResult.ok ? 15.seconds : retry);
            break;
        case Step.shackleCheck:
            static if (!isWotlk)
                foreach (rank; shackleUndead)
                    if (me.hasAura(me.self, rank))
                    {
                        me.castSelf(guardianShackle, triggered: true);
                        break;
                    }
            break;
        }
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        steps.clear();
    }
}

// ---------------------------------------------------------------------------
// The halls' creatures
// ---------------------------------------------------------------------------

/// A Stoneskin Gargoyle: stone (untouchable) until someone comes within 17 yards; Acid Volley; Stoneskin
/// below 30%.
@creature("npc_stoneskin_gargoyle")
struct StoneskinGargoyle
{
    // own timers: the stone phase suspends its attack schedule until it can fly again.
    enum uint stoneform = 29_154, stoneskin = 28_995, acidVolley = 29_325, noise = 13_080;
    enum Step : ubyte { volley, watch }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        stone(me);
    }

    private void stone(ref CreatureContext me)
    {
        if (isWotlk || me.castSelf(stoneform, triggered: true) == ActionResult.ok)
        {
            me.unitFlags(UnitFlag.uninteractible | UnitFlag.immuneToPlayer, set: true);
            steps.every(Step.watch, 1.seconds);
        }
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        steps.cancel(Step.watch);
        static if (!isWotlk)
            me.removeAura(me.self, stoneform);
        me.unitFlags(UnitFlag.uninteractible | UnitFlag.immuneToPlayer, set: false);
        steps.after(Step.volley, 4.seconds);
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (e.after < 30 && !me.hasAura(me.self, stoneskin))
            me.castSelf(stoneskin);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.watch:
            EntityRef[1] near;
            if (me.playersNear(17, near[]))
            {
                steps.cancel(Step.watch);
                me.unitFlags(UnitFlag.uninteractible | UnitFlag.immuneToPlayer, set: false);
                me.attack(near[0]);
            }
            break;
        case Step.volley:
            steps.after(step, me.castSelf(acidVolley) == ActionResult.ok ? 8.seconds : retry);
            break;
        }
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        steps.clear();
        stone(me);
    }
}

/// A Living Poison: bursts when a player comes within four yards of it.
@creature("npc_living_poison")
struct LivingPoison
{
    // own timers: the trigger detonates once when a player approaches and then despawns.
    enum uint explode = 28_433;
    enum Step : ubyte { watch }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.melee(on: false);
        static if (isWotlk)
            me.reactState(Reaction.passive);
        steps.every(Step.watch, 500.msecs);
    }

    void on(ref CreatureContext me, Step step)
    {
        EntityRef[1] near;
        if (me.playersNear(4, near[]))
        {
            steps.clear();
            me.castSelf(explode, triggered: true);
            me.die();
        }
    }
}
