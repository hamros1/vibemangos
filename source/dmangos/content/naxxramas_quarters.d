/// The Arachnid, Plague, Military, and Construct quarters of Naxxramas.
module dmangos.content.naxxramas_quarters;

import dmangos.clientversion : isWotlk;
import dmangos.content.naxxramas_shared;
import dmangos.scripting;
import dmangos.scripting.encounter : between, retry, where;
import dmangos.scripting.state : appended;

// ---------------------------------------------------------------------------
// The Arachnid Quarter
// ---------------------------------------------------------------------------

/// Anub'Rekhan: Impale, Locust Swarm (a Crypt Guard comes after it), and corpse scarabs (left out).
@creature("boss_anubrekhan")
struct AnubRekhan
{
    // own timers: a successful Locust Swarm schedules a guard and frees its slot on death.
    static immutable uint[3] aggroLines = [13_000, 13_002, 13_003];
    enum uint slayLine = 13_005;
    enum : uint { doubleAttack = 18_943, impale = 28_783, locustSwarm = 28_785 }
    enum Step : ubyte { impale, swarm, guard }
    Schedule!Step steps;
    EntityRef[4] guards;

    mixin(encounterOf!"NaxxEncounter.anubRekhan");

    void on(ref CreatureContext me, const ref Spawned e)
    {
        if (!me.hasAura(me.self, doubleAttack))
            me.castSelf(doubleAttack, triggered: true);
    }

    void engaged(ref CreatureContext me, const ref EnteredCombat e)
    {
        steps.after(Step.impale, 15.seconds);
        steps.after(Step.swarm, between(me, 80_000, 120_000));
        steps.after(Step.guard, 20.seconds);
    }

    void reset(ref CreatureContext me)
    {
        foreach (ref g; guards)
            if (g)
            {
                me.despawn(g);
                g = EntityRef.init;
            }
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.impale:
            const target = me.selectTarget(Pick.random, PickFilter.player);
            steps.after(step, target && me.castSpell(naxxRaidSpell(me, impale, 56_090), target) == ActionResult.ok
                ? 15.seconds : retry);
            break;
        case Step.swarm:
            if (me.castSelf(naxxRaidSpell(me, locustSwarm, 54_021)) == ActionResult.ok)
            {
                steps.after(Step.guard, 3.seconds);
                steps.after(step, between(me, 80_000, 120_000));
            }
            else
                steps.after(step, retry);
            break;
        case Step.guard:
            foreach (ref g; guards)
                if (!g || !me.alive(g))
                {
                    g = me.summon(npcCryptGuard, Location.init, 0, me.selectTarget(Pick.random, PickFilter.player));
                    break;
                }
            break;
        }
    }

    /// A guard slain frees its place. (Summoned to go when dead, it leaves the map as it dies, and `alive` of a
    /// creature not here says yes: after four guards no more came.)
    void on(ref CreatureContext me, const ref SummonedDied e)
    {
        foreach (ref g; guards)
            if (g == e.summoned)
                g = EntityRef.init;
    }
}

/// A controlled worshipper can sacrifice itself beside Faerlina to suppress her poison and frenzy.
@spell("spell_faerlina_widow_embrace")
struct WidowsEmbrace
{
    void on(ref SpellContext it, const ref AuraApplied e)
    {
        if (e.effect != 0 || e.target.entry != npcFaerlina)
            return;
        it.removeAura(e.target, Faerlina.enrage);
        static if (isWotlk)
            it.removeAura(e.target, Faerlina.enrage25);
    }

    void on(ref SpellContext it, const ref EffectHit e)
    {
        static if (!isWotlk)
            if (e.effect == 1 && e.caster.entry == npcFaerlinaWorshipper)
                it.castSpell(e.caster, 28_748, e.caster);
    }
}

@creature("boss_faerlina")
struct Faerlina
{
    // own timers: Widow's Embrace delays Frenzy and Poison Bolt Volley independently.
    static immutable uint[1] aggroLines = [12_856];
    enum uint slayLine = 12_854, deathLine = 12_853, emoteFrenzy = 1191;
    enum : uint { poisonboltVolley = 28_796, enrage = 28_798, rainOfFire = 28_794 }
    enum uint embrace = 28_732, embrace25 = 54_097, enrage25 = 54_100;
    enum Step : ubyte { volley, rain, enrage }
    Schedule!Step steps;
    @appended EntityRef[6] attendants;

    // Four Worshippers and the two Followers that join them in the larger raid.
    static immutable Location[6] places = [Location(3344.3f, -3618.31f, 261.08f, 4.69f),
        Location(3350.26f, -3619.11f, 261.08f, 4.69f), Location(3356.71f, -3620.05f, 261.08f, 4.57f),
        Location(3362.66f, -3620.97f, 261.08f, 4.57f), Location(3347.28f, -3618.71f, 261.08f, 4.69f),
        Location(3359.69f, -3620.51f, 261.08f, 4.57f)];

    mixin(encounterOf!"NaxxEncounter.faerlina");

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == NaxxSignal.faerlinaIntro)
            me.sayText(faerlinaIntroLine);
    }

    void engaged(ref CreatureContext me, const ref EnteredCombat e)
    {
        static if (isWotlk)
        {
            foreach (i; 0 .. 4)
                attendants[i] = me.summon(npcFaerlinaWorshipper, places[i], 0, e.enemy);
            if (me.heroic)
                foreach (i; 4 .. places.length)
                    attendants[i] = me.summon(npcFaerlinaFollower, places[i], 0, e.enemy);
        }
        steps.after(Step.volley, 8.seconds);
        steps.after(Step.rain, between(me, 6000, 18_000));
        steps.after(Step.enrage, 60.seconds);
    }

    void reset(ref CreatureContext me)
    {
        static if (isWotlk)
            foreach (ref attendant; attendants)
                if (attendant)
                {
                    me.despawn(attendant);
                    attendant = EntityRef.init;
                }
    }

    void on(ref CreatureContext me, const ref SpellHit e)
    {
        static if (isWotlk)
            if (me.heroic && e.spell == embrace25 && e.caster.entry == npcFaerlinaWorshipper)
                me.signal(e.caster, NaxxSignal.worshipperSacrifice);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.volley:
            if (me.hasAura(me.self, naxxRaidSpell(me, embrace, embrace25)))
            {
                steps.after(step, 1.seconds);
                break;
            }
            steps.after(step, me.castSelf(naxxRaidSpell(me, poisonboltVolley, 54_098)) == ActionResult.ok
                ? between(me, 8000, 15_000) : retry);
            break;
        case Step.rain:
            const target = me.selectTarget(Pick.random, PickFilter.player);
            steps.after(step, target && me.castSpell(naxxRaidSpell(me, rainOfFire, 54_099), target) == ActionResult.ok
                ? between(me, 6000, 18_000) : retry);
            break;
        case Step.enrage:
            if (me.hasAura(me.self, naxxRaidSpell(me, embrace, embrace25)))
            {
                steps.after(step, 1.seconds);
                break;
            }
            if (me.castSelf(naxxRaidSpell(me, enrage, enrage25)) == ActionResult.ok)
            {
                me.sayText(12_857 + me.random(3));
                me.sayText(emoteFrenzy);
                steps.after(step, 60.seconds);
            }
            else
                steps.after(step, retry);
            break;
        }
    }
}

static if (isWotlk)
{
    /// A Worshipper's death casts the Embrace in 10-player. In 25-player, the controlled Worshipper casts it.
    @creature("npc_wrath_naxxramas_worshipper")
    struct NaxxramasWorshipper
    {
        enum Step : ubyte { fireball }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            steps.after(Step.fireball, 2.seconds);
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            if (!me.heroic)
                me.castSpell(Faerlina.embrace, me.self, triggered: true);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == NaxxSignal.worshipperSacrifice)
                me.die();
        }

        void on(ref CreatureContext me, Step step)
        {
            const spell = naxxRaidSpell(me, 54_095, 54_096);
            steps.after(step, me.castSpell(spell) == ActionResult.ok ? 3.seconds : retry);
        }
    }
}

/// Maexxna: Web Wrap (a player cocooned on the wall until the wrap is broken), Web Spray, Poison Shock,
/// Necrotic Poison, spiderlings every thirty seconds, and a frenzy below 30%.
@creature("boss_maexxna")
struct Maexxna
{
    // own timers: the wrap moves several players to separate anchors and the same schedule spawns spiderlings.
    enum uint emoteFrenzy = 1191;
    enum : uint
    {
        doubleAttack = 19_818,
        webSpray = 29_484,
        poisonShock = 28_741,
        necroticPoison = 28_776,
        frenzy = isWotlk ? 54_123 : 28_747,
        frenzy25 = 54_124,
        webWrapStun = 28_622,
    }
    enum Step : ubyte { wrap, spray, shock, necrotic, spiderlings }
    Schedule!Step steps;
    bool frenzied;

    mixin(encounterOf!"NaxxEncounter.maexxna");

    void on(ref CreatureContext me, const ref Spawned e)
    {
        if (!me.hasAura(me.self, doubleAttack))
            me.castSelf(doubleAttack, triggered: true);
    }

    void engaged(ref CreatureContext me, const ref EnteredCombat e)
    {
        steps.after(Step.wrap, 20.seconds);
        steps.after(Step.spray, 40.seconds);
        steps.after(Step.shock, between(me, 10_000, 20_000));
        steps.after(Step.necrotic, between(me, 20_000, 30_000));
        steps.after(Step.spiderlings, 30.seconds);
    }

    void reset(ref CreatureContext me)
    {
        frenzied = false;
        EntityRef[24] adds;
        foreach (entry; [npcSpiderling, npcWebWrap])
            foreach (a; adds[0 .. me.creaturesNearby(entry, 150, adds[])])
                me.despawn(a);
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (!frenzied && e.after < 30 && me.castSelf(naxxRaidSpell(me, frenzy, frenzy25)) == ActionResult.ok)
        {
            frenzied = true;
            me.sayText(emoteFrenzy);
        }
    }

    static if (isWotlk)
    {
        /// Where she hangs them (3.3.5a has no invisible men there; these are where 1.12's stand).
        static immutable Location[6] walls = [Location(3489.61f, -3839.83f, 322, 1.539f),
            Location(3507.45f, -3838.96f, 322, 1.520f), Location(3526.49f, -3842.83f, 322, 1.042f),
            Location(3541.51f, -3852.34f, 322, 0.602f), Location(3551.26f, -3865.88f, 322, 0.459f),
            Location(3558.49f, -3883.90f, 321.5f, 0.113f)];

        /// A player (two of twenty-five), not her victim, wrapped on a wall of their own.
        private void webWrap(ref CreatureContext me)
        {
            const first = me.random(cast(uint) walls.length);
            EntityRef previous;
            foreach (attempt; 0 .. 8)
            {
                const target = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim);
                if (!target)
                    return;
                if (target == previous || me.hasAura(target, webWrapStun))
                    continue;
                const wall = walls[(first + (previous ? 1 : 0)) % walls.length];
                me.teleport(target, wall);
                me.castSpell(webWrapStun, target, triggered: true);
                if (const wrap = me.summon(npcWebWrap, wall))
                    me.signal(wrap, NaxxSignal.webWrapped, cast(int)(target.guid & 0x7FFF_FFFF));
                if (previous || !me.heroic)
                    return;
                previous = target;
            }
        }
    }
    else
    /// Up to three players (not her victim) thrown to the invisible men on her walls, one each, who wrap them;
    /// with none of them about, a player is wrapped where they stand.
    private void webWrap(ref CreatureContext me)
    {
        EntityRef[6] men;
        auto n = me.creaturesNearby(npcInvisibleMan, 100, men[]);
        EntityRef[3] chosen;
        size_t taken;
        foreach (attempt; 0 .. 8)
        {
            if (taken == chosen.length || (n == 0 && taken == 1))
                break;
            const target = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim);
            if (!target)
                break;
            bool again;
            foreach (c; chosen[0 .. taken])
                again |= c == target;
            if (!again)
                chosen[taken++] = target;
        }
        foreach (target; chosen[0 .. taken])
        {
            if (n == 0)
            {
                me.castSpell(webWrapStun, target, triggered: true);
                if (const wrap = me.summon(npcWebWrap, where(me, target)))
                    me.signal(wrap, NaxxSignal.webWrapped, cast(int)(target.guid & 0x7FFF_FFFF));
                continue;
            }
            // A wall of its own (the chosen man taken out of the choice).
            const i = me.random(cast(uint) n);
            const man = men[i];
            men[i] = men[--n];
            me.teleport(target, where(me, man));
            me.signal(man, NaxxSignal.webWrapPull, cast(int)(target.guid & 0x7FFF_FFFF));
        }
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.wrap:
            webWrap(me);
            steps.after(step, 40.seconds);
            break;
        case Step.spray:
            steps.after(step, me.castSelf(naxxRaidSpell(me, webSpray, 54_125)) == ActionResult.ok ? 40.seconds : retry);
            break;
        case Step.shock:
            steps.after(step, me.castSelf(naxxRaidSpell(me, poisonShock, 54_122)) == ActionResult.ok
                ? between(me, 10_000, 20_000) : retry);
            break;
        case Step.necrotic:
            steps.after(step, me.castSpell(naxxRaidSpell(me, necroticPoison, 54_121)) == ActionResult.ok
                ? between(me, 20_000, 30_000) : retry);
            break;
        case Step.spiderlings:
            import std.math : cos, sin, PI;

            const at = me.location;
            foreach (i; 0 .. 8)
                me.summon(npcSpiderling, Location(at.x + 12 * cos(i * PI / 4), at.y + 12 * sin(i * PI / 4), at.z), 0,
                    me.selectTarget(Pick.random, PickFilter.player));
            steps.after(step, 30.seconds);
            break;
        }
    }
}

/// An invisible man on Maexxna's walls (`npc_invible_man`): the player she throws to him is wrapped there a few
/// seconds later (stunned, in a Web Wrap that holds them until broken), if still alive.
@creature("npc_invible_man")
struct InvisibleMan
{
    // own timers: the wrap starts after pulling a specific player to the wall.
    EntityRef victim;
    enum Step : ubyte { wrap }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        me.combatMovement(on: false);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id != NaxxSignal.webWrapPull)
            return;
        victim = EntityRef(cast(uint) e.value);
        steps.after(Step.wrap, 5.seconds); // they have landed
    }

    void on(ref CreatureContext me, Step step)
    {
        if (victim && me.alive(victim))
        {
            me.castSpell(Maexxna.webWrapStun, victim, triggered: true);
            if (const wrap = me.summon(npcWebWrap, where(me, victim)))
                me.signal(wrap, NaxxSignal.webWrapped, cast(int)(victim.guid & 0x7FFF_FFFF));
        }
        victim = EntityRef.init;
    }
}

/// A Naxxramas Military Sub-Boss Trigger (`spell_anchor`): one of the places in Gothik's hall his trainees,
/// knights and riders come from (his script finds them), and the anchor his summoning spells aim at; it stays
/// where it is and keeps out of fights.
@creature("spell_anchor", "npc_wrath_naxxramas_gothik_add_anchor")
struct SubBossAnchor
{
    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        me.combatMovement(on: false);
    }
}

/// A Web Wrap: holds its player until broken (or until the player is dead).
@creature("npc_web_wrap")
struct WebWrap
{
    enum uint selfStun = 29_826;
    EntityRef held;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.combatMovement(on: false);
        static if (!isWotlk)
            me.castSelf(selfStun, triggered: true);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == NaxxSignal.webWrapped)
            held = EntityRef(cast(uint) e.value);
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        if (held)
            me.removeAura(held, Maexxna.webWrapStun);
        me.despawn(5000);
    }
}

// ---------------------------------------------------------------------------
// The Plague Quarter
// ---------------------------------------------------------------------------

/**
 * Noth the Plaguebringer: Blink (his hatred forgotten), his curse, Plagued Warriors; every ninety
 * seconds he goes up to his balcony (untouchable) and his skeletal champions and guardians come in
 * waves, longer each time.
 */
@creature("boss_noth")
struct Noth
{
    // own timers: the balcony phase pauses ground attacks and runs its own waves.
    static immutable uint[3] aggroLines = [13_061, 13_062, 13_063];
    enum uint slayLine = 13_065, deathLine = 13_064, saySummon = 13_067;
    enum : uint { blink = 29_208, cripple = 29_212, cripple25 = 54_814, curse = 29_213, curse25 = 54_835,
        immuneAll = 29_230 }
    static immutable balcony = Location(2633.49f, -3529.56f, 274.111f, 6.18113f);
    static immutable ground = Location(2685.06f, -3502.37f, 261.315f, 0);

    enum uint phaseProtection = UnitFlag.uninteractible | (isWotlk ? UnitFlag.notAttackable : 0);

    enum Step : ubyte { warriors, blink, curse, balconyPhase, groundPhase, waves }
    Schedule!Step steps;
    ubyte balconyVisits;
    bool onBalcony;

    mixin(encounterOf!"NaxxEncounter.noth");

    void engaged(ref CreatureContext me, const ref EnteredCombat e)
    {
        groundSteps(me);
    }

    private void groundSteps(ref CreatureContext me)
    {
        steps.after(Step.warriors, 12.seconds);
        steps.after(Step.blink, between(me, 25_000, 30_000));
        steps.after(Step.curse, between(me, 10_000, 15_000));
        steps.after(Step.balconyPhase, 90.seconds);
    }

    void reset(ref CreatureContext me)
    {
        balconyVisits = 0;
        onBalcony = false;
        me.unitFlags(phaseProtection, set: false);
        static if (!isWotlk)
            me.removeAura(me.self, immuneAll);
        me.rooted(on: false);
        me.melee(on: true);
        EntityRef[32] adds;
        foreach (entry; [npcPlaguedWarrior, npcPlaguedChampion, npcPlaguedGuardian])
            foreach (a; adds[0 .. me.creaturesNearby(entry, 200, adds[])])
                me.despawn(a);
    }

    /// `count` of `entry` near random players.
    private void summonNear(ref CreatureContext me, uint entry, uint count)
    {
        foreach (_; 0 .. count)
            if (const target = me.selectTarget(Pick.random, PickFilter.player))
            {
                const l = where(me, target);
                me.summon(entry, Location(l.x + me.random(10) - 5.0f, l.y + me.random(10) - 5.0f, l.z), 0, target);
            }
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.warriors:
            me.sayText(saySummon);
            summonNear(me, npcPlaguedWarrior, isWotlk && !me.heroic ? 2 : 3);
            steps.after(step, 30.seconds);
            break;
        case Step.blink:
            // Those near him crippled, he blinks away, his hatred forgotten.
            me.castSelf(naxxRaidSpell(me, cripple, cripple25));
            const l = me.location;
            me.castSelf(blink, triggered: true);
            me.teleport(Location(l.x + me.random(30) - 15.0f, l.y + me.random(30) - 15.0f, l.z, l.orientation));
            me.resetThreat();
            steps.after(step, between(me, 25_000, 30_000));
            break;
        case Step.curse:
            steps.after(step, me.castSelf(naxxRaidSpell(me, curse, curse25)) == ActionResult.ok
                ? between(me, 50_000, 60_000) : retry);
            break;
        case Step.balconyPhase:
            // Up to his balcony: untouchable while his skeletons fight.
            onBalcony = true;
            ++balconyVisits;
            foreach (s; [Step.warriors, Step.blink, Step.curse])
                steps.cancel(s);
            me.teleport(balcony);
            static if (!isWotlk)
                me.castSelf(immuneAll, triggered: true);
            me.unitFlags(phaseProtection, set: true);
            me.melee(on: false);
            me.rooted(on: true);
            steps.after(Step.waves, 10.seconds);
            static immutable uint[3] stay = [70_000, 97_000, 120_000];
            steps.after(Step.groundPhase, stay[balconyVisits > 3 ? 2 : balconyVisits - 1].msecs);
            break;
        case Step.waves:
            if (!onBalcony)
                break;
            static if (isWotlk)
            {
                // Champions at first, then guardians among them, then guardians alone: two pairs of twenty-five.
                const pair = me.heroic ? 2 : 1;
                summonNear(me, balconyVisits < 3 ? npcPlaguedChampion : npcPlaguedGuardian, pair);
                summonNear(me, balconyVisits == 1 ? npcPlaguedChampion : npcPlaguedGuardian, pair);
            }
            else
            {
                summonNear(me, balconyVisits == 1 ? npcPlaguedChampion : npcPlaguedGuardian, 2);
                summonNear(me, npcPlaguedChampion, 2);
            }
            steps.after(step, 30.seconds);
            break;
        case Step.groundPhase:
            onBalcony = false;
            steps.cancel(Step.waves);
            me.teleport(ground);
            static if (!isWotlk)
                me.removeAura(me.self, immuneAll);
            me.unitFlags(phaseProtection, set: false);
            me.rooted(on: false);
            me.melee(on: true);
            me.resetThreat();
            if (const target = me.selectTarget(Pick.nearest))
                me.attack(target);
            groundSteps(me);
            steps.after(Step.warriors, 5.seconds);
            break;
        }
    }
}

/// Heigan the Unclean: Decrepit Fever and Mana Burn on the ground for ninety seconds, then 45 seconds on
/// his platform channelling his plague cloud. The fissures erupt faster during the channel.
@creature("boss_heigan")
struct Heigan
{
    // own timers: the dance pauses ground attacks and advances the floor eruptions.
    static immutable uint[3] aggroLines = [13_041, 13_042, 13_043];
    enum uint slayLine = 13_045, deathLine = 13_044, sayChanneling = 13_049;
    static immutable uint[4] taunts = [13_046, 13_047, 13_048, 13_050];
    enum : uint { decrepitFever = 29_998, decrepitFever25 = 55_011, manaBurn = 29_310, plagueCloud = 29_350 }
    static immutable platform = Location(2794.61f, -3707.68f, 276.552f, 2.32f);

    enum Step : ubyte { fever, burn, platformPhase, groundPhase, taunt, wave }
    Schedule!Step steps;
    size_t wave;
    bool onPlatform;
    static immutable uint[6] waves = [30_116, 30_117, 30_118, 30_119, 30_118, 30_117];

    mixin(encounterOf!"NaxxEncounter.heigan");

    void engaged(ref CreatureContext me, const ref EnteredCombat e)
    {
        groundSteps(me);
        steps.after(Step.wave, 15.seconds);
        steps.after(Step.taunt, between(me, 25_000, 90_000));
    }

    private void groundSteps(ref CreatureContext me)
    {
        steps.after(Step.fever, between(me, 15_000, 20_000));
        steps.after(Step.burn, 5.seconds);
        steps.after(Step.platformPhase, 90.seconds);
    }

    void reset(ref CreatureContext me)
    {
        wave = 0;
        onPlatform = false;
        me.rooted(on: false);
        me.melee(on: true);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.wave:
            if (const controller = me.creatureNearby(17_293, 100))
                me.castAs(controller, waves[wave], controller, triggered: true);
            wave = (wave + 1) % waves.length;
            steps.after(step, onPlatform ? 3.seconds : 10.seconds);
            break;
        case Step.fever:
            steps.after(step, me.castSelf(naxxRaidSpell(me, decrepitFever, decrepitFever25)) == ActionResult.ok
                ? between(me, 20_000, 25_000) : retry);
            break;
        case Step.burn:
            steps.after(step, me.castSelf(manaBurn) == ActionResult.ok ? between(me, 10_000, 15_000) : retry);
            break;
        case Step.platformPhase:
            onPlatform = true;
            wave = 0;
            steps.after(Step.wave, 6.seconds);
            steps.cancel(Step.fever);
            steps.cancel(Step.burn);
            me.teleport(platform);
            me.sayText(sayChanneling);
            me.melee(on: false);
            me.rooted(on: true);
            me.castSelf(plagueCloud);
            steps.after(Step.groundPhase, 45.seconds);
            break;
        case Step.groundPhase:
            onPlatform = false;
            wave = 0;
            steps.after(Step.wave, 10.seconds);
            me.interrupt();
            me.removeAura(me.self, plagueCloud);
            me.rooted(on: false);
            me.melee(on: true);
            if (const target = me.selectTarget(Pick.nearest))
                me.attack(target);
            groundSteps(me);
            break;
        case Step.taunt:
            me.sayText(taunts[me.random(4)]);
            steps.after(step, between(me, 25_000, 90_000));
            break;
        }
    }
}

/// A Diseased (or Rotting) Maggot: does not follow into Heigan's room.
@creature("npc_diseased_maggot")
struct DiseasedMaggot
{
    enum Step : ubyte { check }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        steps.every(Step.check, 3.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        EntityRef[1] trigger;
        if (me.creaturesNearby(npcWorldTrigger, 45, trigger[]))
            me.evade();
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        steps.clear();
    }
}

/// Loatheb uses Corrupted Mind and a poison aura in 1.12. Wrath uses Necrotic Aura and Deathbloom.
/// Both fights summon spores and accelerate Inevitable Doom.
@creature("boss_loatheb")
struct Loatheb
{
    // own timers: a successful Necrotic Aura starts the next healing window and both announcements.
    enum : uint { corruptedMind = 29_201, poisonAura = 29_865, inevitableDoom = 29_204, removeCurse = 30_281 }
    enum uint necroticAura = 55_593, deathbloom = 29_865, deathbloom25 = 55_053, summonSpore = 29_234;
    enum uint fungalCreep = 29_232, auraApplied = 32_334, auraFading = 32_805, auraFaded = 32_335;
    enum Step : ubyte { mind, doom, spore, curse, softEnrage, necrotic, bloom, fading, faded }
    Schedule!Step steps;
    bool enraged;

    mixin(encounterOf!"NaxxEncounter.loatheb");

    void engaged(ref CreatureContext me, const ref EnteredCombat e)
    {
        steps.after(Step.doom, 2 * 60.seconds);
        steps.after(Step.softEnrage, 5 * 60.seconds);
        if (isWotlk)
        {
            steps.after(Step.necrotic, 17.seconds);
            steps.after(Step.bloom, 5.seconds);
            steps.after(Step.spore, 18.seconds);
        }
        else
        {
            if (!me.hasAura(me.self, poisonAura))
                me.castSelf(poisonAura, triggered: true);
            steps.after(Step.mind, 5.seconds);
            steps.after(Step.spore, 13.seconds);
            steps.after(Step.curse, 2.seconds);
        }
    }

    void reset(ref CreatureContext me)
    {
        enraged = false;
        EntityRef[16] spores;
        foreach (s; spores[0 .. me.creaturesNearby(npcSpore, 100, spores[])])
            me.despawn(s);
    }

    void on(ref CreatureContext me, const ref SummonedDied e)
    {
        static if (isWotlk)
            if (e.summoned.entry == npcSpore)
                me.castAs(e.summoned, fungalCreep, e.summoned, triggered: true);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.mind:
            steps.after(step, me.castSelf(corruptedMind) == ActionResult.ok ? 15.seconds : retry);
            break;
        case Step.doom:
            const doom = naxxRaidSpell(me, inevitableDoom, 55_052);
            steps.after(step, me.castSelf(doom) == ActionResult.ok ? (enraged ? 15.seconds : 30.seconds) : retry);
            break;
        case Step.spore:
            import std.math : cos, sin, PI;

            static if (isWotlk)
            {
                const nextSpore = me.heroic ? 15.seconds : 36.seconds;
                steps.after(step, me.castSelf(summonSpore) == ActionResult.ok ? nextSpore : retry);
                break;
            }
            const at = me.location;
            const angle = me.random(360) * PI / 180;
            me.summon(npcSpore, Location(at.x + 15 * cos(angle), at.y + 15 * sin(angle), at.z));
            steps.after(step, 13.seconds);
            break;
        case Step.curse:
            steps.after(step, me.castSelf(removeCurse) == ActionResult.ok ? 30.seconds : retry);
            break;
        case Step.softEnrage:
            enraged = true;
            steps.after(Step.doom, 15.seconds);
            break;
        case Step.necrotic:
            if (me.castSelf(necroticAura) == ActionResult.ok)
            {
                me.sayText(auraApplied);
                steps.after(Step.fading, 14.seconds);
                steps.after(Step.faded, 17.seconds);
                steps.after(step, 20.seconds);
            }
            else
                steps.after(step, retry);
            break;
        case Step.bloom:
            const bloom = naxxRaidSpell(me, deathbloom, deathbloom25);
            steps.after(step, me.castSelf(bloom) == ActionResult.ok ? 30.seconds : retry);
            break;
        case Step.fading:
            me.sayText(auraFading);
            break;
        case Step.faded:
            me.sayText(auraFaded);
            break;
        }
    }
}

static if (isWotlk)
{
    /// A raider takes the final burst when Deathbloom finishes naturally.
    @spell("spell_wrath_loatheb_bloom") @spellIds(Loatheb.deathbloom, Loatheb.deathbloom25)
    struct Deathbloom
    {
        void on(ref SpellContext it, const ref AuraEnded e)
        {
            if (e.effect == 0 && e.expired && it.health(e.target))
                it.castSpell(e.target, 55_594, e.target);
        }
    }
}

// ---------------------------------------------------------------------------
// The Military Quarter
// ---------------------------------------------------------------------------

/// Instructor Razuvious uses Unbalancing Strike and Disrupting Shout. Wrath's raid can control his understudies.
@creature("boss_razuvious")
struct Razuvious
{
    // own timers: keep the active strike and shout timers in existing creature handoff state.
    static immutable uint[4] aggroLines = [13_075, 13_076, 13_078, 13_080];
    enum uint slayLine = 13_081, deathLine = 13_079;
    enum : uint { unbalancingStrike = 26_613, disruptingShout = 29_107, hopeless = 29_125, jaggedKnife = 55_550 }
    enum Step : ubyte { strike, shout, knife }
    Schedule!Step steps;
    @appended EntityRef[4] understudies;
    static immutable Location[4] understudyPlaces = [Location(2757.48f, -3111.52f, 267.768f, 3.927f),
        Location(2762.05f, -3084.47f, 267.768f, 2.129f), Location(2778.91f, -3114.14f, 267.768f, 5.288f),
        Location(2781.87f, -3088.19f, 267.768f, 0.908f)];

    mixin(encounterOf!"NaxxEncounter.razuvious");

    private void prepareStudents(ref CreatureContext me)
    {
        foreach (i; 0 .. (me.heroic ? understudies.length : 2))
        {
            if (understudies[i])
                me.despawn(understudies[i]);
            understudies[i] = me.summon(npcDeathKnightUnderstudy, understudyPlaces[i]);
        }
    }

    void on(ref CreatureContext me, const ref Spawned e)
    {
        static if (isWotlk)
            prepareStudents(me);
    }

    void reset(ref CreatureContext me)
    {
        static if (isWotlk)
            prepareStudents(me);
    }

    void engaged(ref CreatureContext me, const ref EnteredCombat e)
    {
        steps.after(Step.strike, 30.seconds);
        steps.after(Step.shout, 15.seconds);
        static if (isWotlk)
            steps.after(Step.knife, 10.seconds);
    }

    void died(ref CreatureContext me)
    {
        me.castSelf(hopeless, triggered: true);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.strike:
            steps.after(step, me.castSpell(unbalancingStrike) == ActionResult.ok ? 30.seconds : retry);
            break;
        case Step.shout:
            steps.after(step, me.castSelf(naxxRaidSpell(me, disruptingShout, 55_543)) == ActionResult.ok
                ? 25.seconds : retry);
            break;
        case Step.knife:
            if (const target = me.selectTarget(Pick.random, PickFilter.player))
                me.castSpell(jaggedKnife, target);
            steps.after(step, between(me, 10_000, 15_000));
            break;
        }
    }
}

static if (isWotlk)
{
    /// Fighting an understudy starts the instructor's encounter.
    @creature("npc_wrath_death_knight_understudy")
    struct DeathKnightUnderstudy
    {
        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            if (const instructor = me.creatureNearby(16_061, 80))
                me.attack(instructor, e.enemy);
        }
    }
}

/**
 * Gothik the Harvester: from his balcony (untouchable) he sends unrelenting trainees, death knights and
 * riders against the living side for four and a half minutes, then comes down and fights with Shadow
 * Bolt and Harvest Soul, teleporting between the two sides until he has done so four times or is below
 * 30%.
 */
@creature("boss_gothik")
struct Gothik
{
    // own timers: the waves, the gate, and the two rooms share his phase schedule.
    static immutable uint[4] speech = [13_030, 13_031, 13_032, 13_033];
    enum uint slayLine = 13_027, deathLine = 13_026, sayTeleport = 13_028;
    enum : uint { harvestSoul = 28_679, shadowBolt = 29_317, immuneAll = 29_230 }
    alias sides = gothikSides;

    enum uint phaseProtection = UnitFlag.uninteractible | (isWotlk ? UnitFlag.notAttackable : 0);

    enum Step : ubyte { speech, trainee, knight, rider, groundPhase, bolt, harvest, teleport }
    Schedule!Step steps;
    ubyte speechStep, teleports, side;

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        static if (!isWotlk)
            me.castSelf(immuneAll, triggered: true);
        me.unitFlags(phaseProtection, set: true);
        me.rooted(on: true);
        me.melee(on: false);
        speechStep = teleports = side = 0;
        steps.after(Step.speech, 1.seconds);
        steps.after(Step.trainee, 24.seconds);
        steps.after(Step.knight, 74.seconds);
        steps.after(Step.rider, 134.seconds);
        steps.after(Step.groundPhase, 274.seconds);
        me.signalDungeon(NaxxEncounter.gothik, EncounterState.inProgress);
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        steps.clear();
        me.sayText(deathLine);
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            me.sayText(slayLine);
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        steps.clear();
        static if (!isWotlk)
            me.removeAura(me.self, immuneAll);
        me.unitFlags(phaseProtection, set: false);
        me.rooted(on: false);
        me.melee(on: true);
        me.signalDungeon(NaxxEncounter.gothik, EncounterState.failed);
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (e.after <= 30 && steps.pending(Step.teleport))
            steps.after(Step.teleport, 0.msecs); // open after the hit is applied
    }

    private void openGate(ref CreatureContext me)
    {
        steps.cancel(Step.teleport);
        me.signalDungeon(NaxxEncounter.gothik, EncounterState.special);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.speech:
            if (speechStep < speech.length)
            {
                me.sayText(speech[speechStep++]);
                steps.after(step, 4.seconds);
            }
            break;
        case Step.trainee:
            steps.after(step, 20.seconds);
            me.signalDungeon(NaxxSignal.gothikWave, npcUnrelentingTrainee);
            break;
        case Step.knight:
            steps.after(step, 25.seconds);
            me.signalDungeon(NaxxSignal.gothikWave, npcUnrelentingKnight);
            break;
        case Step.rider:
            steps.after(step, 30.seconds);
            me.signalDungeon(NaxxSignal.gothikWave, npcUnrelentingRider);
            break;
        case Step.groundPhase:
            foreach (s; [Step.trainee, Step.knight, Step.rider])
                steps.cancel(s);
            me.sayText(sayTeleport);
            static if (!isWotlk)
                me.removeAura(me.self, immuneAll);
            me.unitFlags(phaseProtection, set: false);
            me.rooted(on: false);
            me.melee(on: true);
            me.teleport(sides[side]);
            me.resetThreat();
            if (const target = me.selectTarget(Pick.nearest))
                me.attack(target);
            steps.after(Step.bolt, 2.seconds);
            steps.after(Step.harvest, 2.seconds);
            steps.after(Step.teleport, 20.seconds);
            me.signalDungeon(NaxxSignal.saveGothik);
            break;
        case Step.bolt:
            steps.after(step, me.castSpell(naxxRaidSpell(me, shadowBolt, 56_405)) == ActionResult.ok
                ? between(me, 1000, 2000) : retry);
            break;
        case Step.harvest:
            steps.after(step, me.castSelf(harvestSoul) == ActionResult.ok ? 15.seconds : retry);
            break;
        case Step.teleport:
            if (me.healthPercent <= 30)
            {
                openGate(me);
                break;
            }
            ++teleports;
            side ^= 1;
            me.teleport(sides[side]);
            me.resetThreat();
            if (const target = me.selectTarget(Pick.nearest))
                me.attack(target);
            if (teleports == 4)
                openGate(me);
            else
            {
                steps.after(step, 20.seconds);
                me.signalDungeon(NaxxSignal.saveGothik);
            }
            break;
        }
    }
}

/// The Horsemen's marks: each stacks on the raid, the spirit of a slain horseman marks on with his.
enum uint markOfKorthazz = 28_832, markOfBlaumeux = 28_833, markOfMograine = 28_834, markOfZeliek = 28_835;

immutable SpellRule[] spellRules = [
    SpellRule(markOfKorthazz, keptThroughCrash: true),
    SpellRule(markOfBlaumeux, keptThroughCrash: true),
    SpellRule(markOfMograine, keptThroughCrash: true),
    SpellRule(markOfZeliek, keptThroughCrash: true),
];

/**
 * A Horseman's mark, one more stack on a player: the Horseman's Mark (28836) strikes the player for shadow damage
 * by the stacks (CMaNGOS's `spell_horsemen_mark`): none at the first, 250 at the second, 1000 at the third, 3000
 * at the fourth, then 1000 for each.
 */
@spell("spell_horsemen_mark") @spellIds(markOfKorthazz, markOfBlaumeux, markOfMograine, markOfZeliek)
struct HorsemenMark
{
    enum uint markDamage = 28_836;

    static int damageAt(uint stacks) pure nothrow @nogc @safe
    {
        static if (isWotlk)
        {
            static immutable int[] damage = [0, 0, 500, 1000, 1500, 4000, 12_000];
            return stacks < damage.length ? damage[stacks] : 20_000 + 1000 * (cast(int) stacks - 7);
        }
        else switch (stacks)
        {
        case 0, 1: return 0;
        case 2: return 250;
        case 3: return 1000;
        case 4: return 3000;
        default: return 1000 * cast(int) stacks;
        }
    }

    void on(ref SpellContext it, const ref AuraStacked e)
    {
        if (const damage = damageAt(e.stacks))
            it.castCustom(e.caster, markDamage, e.target, [damage, 0, 0]);
    }
}

unittest
{
    assert(HorsemenMark.damageAt(1) == 0 && HorsemenMark.damageAt(3) == 1000);
    static if (isWotlk)
    {
        assert(HorsemenMark.damageAt(2) == 500 && HorsemenMark.damageAt(4) == 1500);
        assert(HorsemenMark.damageAt(6) == 12_000 && HorsemenMark.damageAt(7) == 20_000);
    }
    else
    {
        assert(HorsemenMark.damageAt(2) == 250 && HorsemenMark.damageAt(4) == 3000);
        assert(HorsemenMark.damageAt(5) == 5000 && HorsemenMark.damageAt(9) == 9000);
    }
}

static if (isWotlk)
{
    /// A horseman's corner, and for the two who cast from theirs the bolt, the spell on the whole room when nobody is
    /// near enough for it, and its words.
    private struct HorsemanCorner
    {
        uint entry;
        Location at;
        uint bolt, bolt25, punishment, punishmentLine;
    }

    private immutable HorsemanCorner[4] horsemanCorners = [
        HorsemanCorner(npcBaronRivendare, Location(2584.3f, -2971.9f, 241.35f, 2.8f)),
        HorsemanCorner(npcThane, Location(2542.7f, -3014.1f, 241.35f, 1.7f)),
        HorsemanCorner(npcBlaumeux, Location(2468.3f, -2947.5f, 241.28f, 0.1f), 57_374, 57_464, 57_381, 33_087),
        HorsemanCorner(npcZeliek, Location(2517.6f, -2897.2f, 241.28f, 4.9f), 57_376, 57_465, 57_377, 33_088),
    ];
}

/**
 * What the Four Horsemen share: their mark every twelve seconds, their special every twelve, shield walls
 * at 50% and 20%; each that dies leaves its spirit; the four dead are the encounter. In Wrath's raid each first
 * runs to a corner of the room: Rivendare and Korth'azz fight on from there, Blaumeux and Zeliek stay and cast.
 */
private mixin template Horseman(uint mark, uint special, uint spirit, uint aggro, uint specialLine, uint slay,
    uint death, uint special25 = special)
{
    enum uint shieldWall = 29_061;
    enum Step : ubyte { mark, special, enrage, settle, bolt }
    Schedule!Step steps;
    ubyte walls;

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.signalDungeon(NaxxEncounter.fourHorsemen, EncounterState.inProgress);
        me.sayText(aggro);
        steps.after(Step.mark, (isWotlk ? 24 : 20).seconds);
        steps.after(Step.special, 15.seconds);
        steps.after(Step.enrage, (isWotlk ? 10 : 20) * 60.seconds);
        // His fellows join in.
        foreach (other; [fourthHorseman, npcZeliek, npcThane, npcBlaumeux])
        {
            EntityRef[1] h;
            if (other != me.self.entry && me.creaturesNearby(other, 200, h[]))
                me.attack(h[0], e.enemy);
        }
        static if (isWotlk)
        {
            me.combatMovement(on: false);
            me.melee(on: false);
            me.moveNow(corner(me).at, 1);
            steps.after(Step.settle, 15.seconds); // (should something hold it up on the way)
        }
    }

    static if (isWotlk)
    {
        private ref immutable(HorsemanCorner) corner(ref CreatureContext me)
        {
            foreach (ref one; horsemanCorners)
                if (one.entry == me.self.entry)
                    return one;
            return horsemanCorners[0];
        }

        /// In its corner: the fight begins there.
        private void settle(ref CreatureContext me)
        {
            steps.cancel(Step.settle);
            if (corner(me).bolt)
            {
                steps.after(Step.bolt, 1.msecs);
                return;
            }
            me.melee(on: true);
            me.combatMovement(on: true);
            if (const target = me.selectTarget(Pick.nearest, PickFilter.player))
                me.attack(target);
        }

        /// A bolt at the nearest player within 45 yards; with nobody there, the whole room is punished.
        private void shoot(ref CreatureContext me)
        {
            const at = corner(me);
            const target = me.selectTarget(Pick.nearest, PickFilter.player);
            if (target && me.distanceTo(target) <= 45)
                me.castSpell(naxxRaidSpell(me, at.bolt, at.bolt25), target);
            else if (me.castSelf(at.punishment) == ActionResult.ok)
                me.sayText(at.punishmentLine);
        }

        /// Whom the special strikes: Rivendare his victim, Zeliek the nearest, the others anyone in their reach.
        private EntityRef specialTarget(ref CreatureContext me)
        {
            if (me.self.entry == npcBaronRivendare)
                return me.victim;
            if (me.self.entry == npcZeliek)
                return me.selectTarget(Pick.nearest, PickFilter.player);
            EntityRef[25] near;
            const count = me.playersNear(me.self.entry == npcThane ? 20 : 45, near[]);
            return count ? near[me.random(cast(uint) count)] : EntityRef.init;
        }

        void on(ref CreatureContext me, const ref MovementDone e)
        {
            if (e.point == 1 && steps.pending(Step.settle))
                settle(me);
        }
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        static if (!isWotlk)
            if ((walls == 0 && e.after <= 50) || (walls == 1 && e.after <= 20))
                if (me.castSelf(shieldWall, triggered: true) == ActionResult.ok)
                    ++walls;
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            me.sayText(slay);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.mark:
            steps.after(step, me.castSelf(mark) == ActionResult.ok ? (isWotlk ? 15 : 12).seconds : retry);
            break;
        case Step.special:
            static if (isWotlk)
                const target = me.casting ? EntityRef.init : specialTarget(me);
            else
                const target = me.selectTarget(Pick.random, PickFilter.player);
            if (target && me.castSpell(naxxRaidSpell(me, special, special25), target) == ActionResult.ok)
            {
                if (me.random(10) == 0)
                    me.sayText(specialLine);
                steps.after(step, 12.seconds);
            }
            else
                steps.after(step, retry);
            break;
        case Step.enrage:
            me.castSelf(26_662, triggered: true); // berserk
            break;
        case Step.settle:
            static if (isWotlk)
                settle(me);
            break;
        case Step.bolt:
            static if (isWotlk)
            {
                if (!me.casting)
                    shoot(me);
                steps.after(step, 500.msecs);
            }
            break;
        }
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        steps.clear();
        walls = 0;
        static if (isWotlk)
        {
            me.melee(on: true);
            me.combatMovement(on: true);
        }
        me.signalDungeon(NaxxEncounter.fourHorsemen, EncounterState.failed);
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        steps.clear();
        me.sayText(death);
        static if (!isWotlk)
            me.castSelf(spirit, triggered: true);
        me.signalDungeon(NaxxEncounter.fourHorsemen, EncounterState.done);
    }
}

/// Lady Blaumeux: Mark of Blaumeux, Void Zone.
@creature("boss_lady_blaumeux")
struct LadyBlaumeux
{
    mixin Horseman!(markOfBlaumeux, 28_863, 28_931, 13_010, 13_013, 13_012, 13_011, 57_463) horseman;
    alias steps = horseman.steps;
    alias on = horseman.on;
}

/// Highlord Mograine: Mark of Mograine, Righteous Fire.
@creature("boss_alexandros_mograine")
struct HighlordMograine
{
    mixin Horseman!(markOfMograine, 28_882, 28_928, 13_051, 13_057, 13_055, 13_054) horseman;
    alias steps = horseman.steps;
    alias on = horseman.on;
}

static if (isWotlk)
{
    /// Baron Rivendare: Mark of Rivendare and Unholy Shadow in the Wrath raid.
    @creature("boss_wrath_naxxramas_baron_rivendare")
    struct BaronRivendare
    {
        mixin Horseman!(markOfMograine, 28_882, 0, 13_051, 13_057, 13_055, 33_116, 57_369) horseman;
        alias steps = horseman.steps;
        alias on = horseman.on;
    }
}

/// Thane Korth'azz: Mark of Korth'azz, Meteor.
@creature("boss_thane_korthazz")
struct ThaneKorthazz
{
    mixin Horseman!(markOfKorthazz, 28_884, 28_932, 13_034, 13_037, 13_036, 13_035, 57_467) horseman;
    alias steps = horseman.steps;
    alias on = horseman.on;
}

/// Sir Zeliek: Mark of Zeliek, Holy Wrath.
@creature("boss_sir_zeliek")
struct SirZeliek
{
    mixin Horseman!(markOfZeliek, 28_883, 28_934, 13_097, 13_100, 13_099, 13_098, 57_466) horseman;
    alias steps = horseman.steps;
    alias on = horseman.on;
}

// ---------------------------------------------------------------------------
// The Construct Quarter
// ---------------------------------------------------------------------------

/// Patchwerk: Hateful Strike on the healthiest of those in his reach among his most hated, a frenzy at
/// 5%, berserk after seven minutes (and slime bolts at whoever then).
@creature("boss_patchwerk")
struct Patchwerk
{
    // own timers: Hateful Strike selects and adds threat to several ranks before choosing its target.
    static immutable uint[2] aggroLines = [13_068, 13_069];
    enum uint slayLine = 13_071, deathLine = 13_070, emoteBerserk = 4428, emoteEnraged = 2384;
    enum : uint { hatefulStrike = 28_308, enrage = 28_131, berserk = 26_662, slimebolt = 32_309 }
    enum uint hatefulStrike25 = 59_192; // Spell.dbc (build 12340)
    enum Step : ubyte { strike, berserk, slimebolt }
    Schedule!Step steps;
    bool enraged, berserked;

    mixin(encounterOf!"NaxxEncounter.patchwerk");

    void engaged(ref CreatureContext me, const ref EnteredCombat e)
    {
        steps.after(Step.strike, (isWotlk ? 3600 : 1200).msecs);
        steps.after(Step.berserk, (isWotlk ? 6 : 7) * 60.seconds);
    }

    void reset(ref CreatureContext me)
    {
        enraged = berserked = false;
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (!enraged && e.after < 5 && me.castSelf(enrage) == ActionResult.ok)
        {
            enraged = true;
            me.sayText(emoteEnraged);
        }
    }

    private void strike(ref CreatureContext me)
    {
        const tank = me.victim;
        EntityRef best;
        uint bestHealth;
        static if (isWotlk)
        {
            // In Wrath the two or three eligible ranks include the tank. Grant their threat after choosing them.
            EntityRef[3] meleeThreat;
            uint inReach;
            const ranks = me.heroic ? 3 : 2;
        }
        for (uint rank; ; ++rank)
        {
            static if (isWotlk)
            {
                if (inReach == ranks)
                    break;
            }
            else if (rank == 4)
                break;
            const target = me.selectTarget(Pick.topThreat, PickFilter.player, rank);
            if (!target)
                break;
            if (!me.inMeleeReach(target))
                continue;
            static if (isWotlk)
                meleeThreat[inReach++] = target;
            if (target == tank)
                continue;
            const health = me.healthOf(target);
            if (health > bestHealth)
            {
                best = target;
                bestHealth = health;
            }
        }
        static if (isWotlk)
            foreach (target; meleeThreat[0 .. inReach])
                me.addThreat(target, 1000);
        if (!best && me.inMeleeReach(tank))
            best = tank;
        if (best)
            me.castSpell(naxxRaidSpell(me, hatefulStrike, hatefulStrike25), best);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.strike:
            strike(me);
            steps.after(step, 1200.msecs);
            break;
        case Step.berserk:
            if (me.castSelf(berserk) == ActionResult.ok)
            {
                berserked = true;
                me.sayText(emoteBerserk);
                steps.after(Step.slimebolt, 2.seconds);
            }
            else
                steps.after(step, retry);
            break;
        case Step.slimebolt:
            me.castSpell(slimebolt);
            steps.after(step, 2.seconds);
            break;
        }
    }
}

/// Mutating Injection: run out or dispelled, it bursts and leaves a poison cloud where its bearer stands.
@spell("spell_grobbulus_mutating_injection") @spellIds(Grobbulus.mutatingInjection)
struct MutatingInjection
{
    void on(ref SpellContext s, const ref AuraEnded e)
    {
        if (e.effect != 0 || !e.target.isPlayer || !s.health(e.target) || !s.inCombat(e.caster))
            return;
        s.castSpell(e.target, Grobbulus.mutagenExplosion, e.target);
        s.summon(npcGrobbulusCloud, s.location(e.target), 60_000);
    }
}

/// Grobbulus: Mutating Injection (a poison cloud where its bearer stands ten seconds on), Slime Spray (a
/// fallout slime from it), poison clouds of his own, slime streams at whoever when nobody is in his reach,
/// berserk after twelve minutes.
@creature("boss_grobbulus")
struct Grobbulus
{
    // own timers: Injection and Slime Spray also control the release of clouds and slimes.
    enum : uint { slimeStream = 28_137, mutatingInjection = 28_169, mutagenExplosion = 28_206, poisonCloud = 28_240,
        slimeSpray = 28_157,
        berserk = 26_662 }
    enum Step : ubyte { injection, spray, ownCloud, berserk, meleeCheck }
    Schedule!Step steps;

    mixin(encounterOf!"NaxxEncounter.grobbulus");

    void engaged(ref CreatureContext me, const ref EnteredCombat e)
    {
        steps.after(Step.injection, 12.seconds);
        steps.after(Step.spray, between(me, 20_000, 30_000));
        steps.after(Step.ownCloud, 15.seconds);
        steps.after(Step.berserk, 12 * 60.seconds);
        steps.after(Step.meleeCheck, 5.seconds);
    }

    void reset(ref CreatureContext me)
    {
        EntityRef[24] adds;
        foreach (entry; [npcFalloutSlime, npcGrobbulusCloud])
            foreach (a; adds[0 .. me.creaturesNearby(entry, 150, adds[])])
                me.despawn(a);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.injection:
            const target = me.selectTarget(Pick.random, PickFilter.player);
            if (target)
                me.castSpell(mutatingInjection, target); // (what comes of it: `MutatingInjection`)
            // Faster as he weakens.
            steps.after(step, (6000 + me.healthPercent * 70).msecs);
            break;
        case Step.spray:
            if (me.castSelf(naxxRaidSpell(me, slimeSpray, 54_364)) == ActionResult.ok)
            {
                if (const v = me.victim)
                    me.summon(npcFalloutSlime, where(me, v), 0, me.selectTarget(Pick.random, PickFilter.player));
                steps.after(step, between(me, 30_000, 33_000));
            }
            else
                steps.after(step, retry);
            break;
        case Step.ownCloud:
            me.summon(npcGrobbulusCloud, me.location, 60_000);
            steps.after(step, 15.seconds);
            break;
        case Step.berserk:
            if (me.castSelf(berserk) != ActionResult.ok)
                steps.after(step, retry);
            break;
        case Step.meleeCheck:
            if (!me.selectTarget(Pick.topThreat, PickFilter.inMelee))
                me.castSelf(slimeStream, triggered: true);
            steps.after(step, 5.seconds);
            break;
        }
    }
}

/// Decimate leaves living players, their controlled units and Zombie Chow at five percent of maximum health.
/// A target already below the threshold takes no damage.
@spell("spell_gluth_decimate")
struct GluthDecimate
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.effect || (e.target.entry != npcZombieChow && !it.playerControlled(e.target)))
            return;
        const current = it.health(e.target);
        const maximum = it.maxHealth(e.target);
        const floor = maximum >= 20 ? maximum / 20 : 1;
        if (current > floor)
            it.castCustom(e.caster, 28_375, e.target, [cast(int)(current - floor), 0, 0]);
    }
}

/// Gluth uses a 105-second approximation until a reference pull establishes the Decimate trigger.
/// Mortal Wound, Terrifying Roar, frenzies and Decimate (his zombie chows brought
/// low, and they crawl to him), eating the chows that reach him; zombie chows come from the doors every
/// six seconds; berserk after six and a half minutes.
@creature("boss_gluth")
struct Gluth
{
    // own timers: a successful Decimate moves his chows before restarting their timer.
    enum uint emoteEnraged = 2384, emoteDevours = 12_242;
    // (25 players: 54427, `spell_difficulty`)
    enum : uint { doubleAttack = 19_818, mortalWound = 25_646, decimate = 28_374, frenzy = 28_371,
        berserk = 26_662, terrifyingRoar = 29_685 }
    enum Step : ubyte { chow, mortalWound, decimate, frenzy, roar, berserk, eat }
    Schedule!Step steps;

    mixin(encounterOf!"NaxxEncounter.gluth");

    void on(ref CreatureContext me, const ref Spawned e)
    {
        if (!me.hasAura(me.self, doubleAttack))
            me.castSelf(doubleAttack, triggered: true);
    }

    void engaged(ref CreatureContext me, const ref EnteredCombat e)
    {
        steps.after(Step.chow, 6.seconds);
        steps.after(Step.mortalWound, 10.seconds);
        steps.after(Step.decimate, 105.seconds);
        steps.after(Step.frenzy, 10.seconds);
        steps.after(Step.roar, 20.seconds);
        steps.after(Step.berserk, 390.seconds);
        steps.after(Step.eat, 3.seconds);
    }

    void reset(ref CreatureContext me)
    {
        EntityRef[40] chows;
        foreach (c; chows[0 .. me.creaturesNearby(npcZombieChow, 200, chows[])])
            me.despawn(c);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.chow:
            // A zombie chow from one of the doors.
            EntityRef[12] doorsNear;
            const n = me.creaturesNearby(npcWorldTrigger, 120, doorsNear[]);
            if (n)
                me.summon(npcZombieChow, where(me, doorsNear[me.random(cast(uint) n)]), 0,
                    me.selectTarget(Pick.random, PickFilter.player));
            steps.after(step, 6.seconds);
            break;
        case Step.mortalWound:
            steps.after(step, me.castSpell(mortalWound) == ActionResult.ok ? 10.seconds : retry);
            break;
        case Step.decimate:
            if (me.castSelf(naxxRaidSpell(me, decimate, 54_426)) == ActionResult.ok)
            {
                // Every chow brought low; they crawl to him.
                EntityRef[40] chows;
                foreach (c; chows[0 .. me.creaturesNearby(npcZombieChow, 200, chows[])])
                {
                    me.moveCreature(c, me.location, 0);
                }
                steps.after(step, 105.seconds);
            }
            else
                steps.after(step, retry);
            break;
        case Step.frenzy:
            if (me.castSelf(frenzy) == ActionResult.ok)
            {
                me.sayText(emoteEnraged);
                steps.after(step, 10.seconds);
            }
            else
                steps.after(step, retry);
            break;
        case Step.roar:
            steps.after(step, me.castSelf(terrifyingRoar) == ActionResult.ok ? 20.seconds : retry);
            break;
        case Step.berserk:
            if (me.castSelf(berserk) != ActionResult.ok)
                steps.after(step, retry);
            break;
        case Step.eat:
            // Chows that reach him are eaten: five percent of his health each.
            EntityRef[8] near;
            foreach (c; near[0 .. me.creaturesNearby(npcZombieChow, 6, near[])])
            {
                me.sayText(emoteDevours);
                me.despawn(c);
                const hp = me.healthPercent + 5;
                me.setHealthPercent(hp > 100 ? 100 : hp);
            }
            steps.after(step, 3.seconds);
            break;
        }
    }
}

/**
 * What Stalagg and Feugen share: each falls (not dead) when slain; if the other falls within five seconds
 * both die and Thaddius wakes, else the fallen one rises again.
 */
private mixin template ThaddiusAdd(uint other, uint warstompOrPull, uint aggro, uint slay, uint death)
{
    enum uint powerSurgeOrStatic = warstompOrPull;
    static if (isWotlk)
        enum Step : ubyte { ability, rise, resumeChase, tesla }
    else
        enum Step : ubyte { ability, rise, resumeChase }
    Schedule!Step steps;
    bool down;
    static if (isWotlk)
        @appended Location platform;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.deathPrevention(on: true);
        static if (isWotlk)
        {
            platform = me.location;
            steps.every(Step.tesla, 1.seconds);
        }
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.signalDungeon(NaxxEncounter.thaddius, EncounterState.inProgress);
        me.sayText(aggro);
        steps.after(Step.ability, between(me, 10_000, 15_000));
        EntityRef[1] o;
        if (me.creaturesNearby(other, 200, o[]))
            me.attack(o[0], e.enemy);
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            me.sayText(slay);
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (down || e.after != 0)
            return;
        down = true;
        me.standState(StandState.dead);
        me.unitFlags(UnitFlag.uninteractible, set: true);
        me.melee(on: false);
        me.combatMovement(on: false);
        steps.clear();
        EntityRef[1] o;
        if (me.creaturesNearby(other, 200, o[]))
            me.signal(o[0], NaxxSignal.addFell);
        steps.after(Step.rise, 5.seconds);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == NaxxSignal.magneticPull && !down)
        {
            if (const victim = me.victim)
                me.modifyThreat(victim, -100);
            if (e.value)
                me.addThreat(EntityRef(cast(uint) e.value), 0);
            me.combatMovement(on: false);
            steps.after(Step.resumeChase, 3.seconds);
            return;
        }
        if (e.id == NaxxSignal.addsDone && (down || e.value))
        {
            // The other fell within our window and died: so do we (else we rose again beside Thaddius). With a value,
            // the copy found the other slain for the lockout as we came back (`Naxxramas`, `CreatureLoaded`).
            steps.clear();
            me.sayText(death);
            me.deathPrevention(on: false);
            me.die();
            return;
        }
        if (e.id != NaxxSignal.addFell || !down)
            return;
        // Both down within the window: both die, and Thaddius wakes.
        steps.clear();
        me.signalDungeon(NaxxEncounter.thaddius, EncounterState.special);
        EntityRef[1] o;
        if (me.creaturesNearby(other, 200, o[]))
            me.signal(o[0], NaxxSignal.addsDone);
        me.sayText(death);
        me.deathPrevention(on: false);
        me.die();
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        static if (isWotlk)
        {
        case Step.tesla:
            checkTeslaLink(me);
            break;
        }
        case Step.ability:
            steps.after(step, me.castSelf(powerSurgeOrStatic) == ActionResult.ok ? between(me, 10_000, 15_000) : retry);
            break;
        case Step.rise:
            // Alone too long: it rises again.
            down = false;
            me.standState(StandState.stand);
            me.unitFlags(UnitFlag.uninteractible, set: false);
            me.melee(on: true);
            me.combatMovement(on: true);
            me.setHealthPercent(100);
            steps.after(Step.ability, between(me, 10_000, 15_000));
            static if (isWotlk)
                steps.every(Step.tesla, 1.seconds);
            if (const t = me.selectTarget(Pick.nearest))
                me.attack(t);
            break;
        case Step.resumeChase:
            if (!me.inMeleeReach(me.victim) && me.threatOf(me.victim) == 0)
                if (const nearby = me.selectTarget(Pick.nearest, PickFilter.player | PickFilter.inMelee))
                    me.attack(nearby);
            me.combatMovement(on: true);
            break;
        }
    }

    static if (isWotlk)
    {
        private void checkTeslaLink(ref CreatureContext me)
        {
            EntityRef[2] coils;
            EntityRef nearest;
            float distance = float.max;
            foreach (coil; coils[0 .. me.creaturesNearby(npcTeslaCoil, 150, coils[])])
            {
                const fromPlatform = platform.distanceSq(where(me, coil));
                if (fromPlatform < distance)
                {
                    nearest = coil;
                    distance = fromPlatform;
                }
            }
            if (!nearest)
                return;
            if (me.inCombat && me.location.distanceSq(platform) > 28 * 28)
            {
                const target = me.selectTarget(Pick.random, PickFilter.player);
                me.signal(nearest, NaxxSignal.coilShock, cast(int) target.guid);
            }
            else
                me.signal(nearest, NaxxSignal.coilLink);
        }
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        steps.clear();
        down = false;
        me.standState(StandState.stand);
        me.unitFlags(UnitFlag.uninteractible, set: false);
        me.melee(on: true);
        me.combatMovement(on: true);
        static if (isWotlk)
            steps.every(Step.tesla, 1.seconds);
        me.signalDungeon(NaxxEncounter.thaddius, EncounterState.failed);
    }
}

/// Stalagg: Power Surge.
@creature("boss_stalagg")
struct Stalagg
{
    mixin ThaddiusAdd!(npcFeugen, isWotlk ? 54_529 : 28_134, 13_083, 13_085, 13_084) add;
    alias steps = add.steps;
    alias on = add.on;
}

/// Feugen: Static Field.
@creature("boss_feugen")
struct Feugen
{
    mixin ThaddiusAdd!(npcStalagg, 28_135, 13_023, 13_025, 13_024) add;
    alias steps = add.steps;
    alias on = add.on;
}

/// Thaddius: wakes when Stalagg and Feugen are dead; Polarity Shift, Chain Lightning, Ball Lightning at
/// whoever when nobody is in his reach; berserk after six minutes.
@creature("boss_thaddius")
struct Thaddius
{
    // own timers: the add deaths start his fight and polarity updates the nearby raid together.
    static immutable uint[3] aggroLines = [13_086, 13_087, 13_088];
    enum uint slayLine = 13_096, deathLine = 13_089, sayElect = 13_090;
    enum : uint { spawn = 28_160, ballLightning = 28_299, chainLightning = 28_167, polarityShift = 28_089,
        berserk = 27_680 }
    enum Step : ubyte { wake, polarity, chain, ball, berserk }
    Schedule!Step steps;
    bool awake;
    static if (isWotlk)
        @appended bool poweringUp;

    mixin(encounterOf!"NaxxEncounter.thaddius");

    void on(ref CreatureContext me, const ref Spawned e)
    {
        if (!me.askDungeon(askThaddiusWakes))
        {
            me.unitFlags(UnitFlag.uninteractible | UnitFlag.immuneToPlayer, set: true);
            me.reactState(Reaction.passive);
            if (!me.hasAura(me.self, spawn))
                me.castSelf(spawn, triggered: true); // waiting, stunned, till his coils' masters fall
        }
        else if (!awake && !steps.pending(Step.wake))
            // they fell before this world (a crash in his ten seconds): he wakes
            steps.after(Step.wake, (isWotlk ? 12 : 10).seconds);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == NaxxSignal.addsDone && !awake)
            steps.after(Step.wake, (isWotlk ? 12 : 10).seconds);
    }

    void engaged(ref CreatureContext me, const ref EnteredCombat e)
    {
        steps.after(Step.polarity, 15.seconds);
        steps.after(Step.chain, between(me, 10_000, 20_000));
        steps.after(Step.ball, 1.seconds);
        steps.after(Step.berserk, 6 * 60.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.wake:
            static if (isWotlk)
            {
                if (!poweringUp)
                {
                    poweringUp = true;
                    EntityRef[2] coils;
                    foreach (coil; coils[0 .. me.creaturesNearby(npcTeslaCoil, 150, coils[])])
                        me.signal(coil, NaxxSignal.coilWake);
                    steps.after(Step.wake, 2.seconds);
                    break;
                }
                poweringUp = false;
            }
            awake = true;
            me.removeAura(me.self, spawn);
            static if (isWotlk)
                me.castSelf(28_136, triggered: true);
            me.unitFlags(UnitFlag.uninteractible | UnitFlag.immuneToPlayer, set: false);
            me.reactState(Reaction.aggressive);
            me.zoneCombat();
            break;
        case Step.polarity:
            if (me.castSelf(polarityShift) == ActionResult.ok)
            {
                me.sayText(sayElect);
                steps.after(step, 30.seconds);
            }
            else
                steps.after(step, retry);
            break;
        case Step.chain:
            const target = me.selectTarget(Pick.random, PickFilter.player);
            steps.after(step,
                target && me.castSpell(naxxRaidSpell(me, chainLightning, 54_531), target) == ActionResult.ok
                ? 15.seconds : retry);
            break;
        case Step.ball:
            if (!me.selectTarget(Pick.topThreat, PickFilter.inMelee))
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(ballLightning, target);
            steps.after(step, 1.seconds);
            break;
        case Step.berserk:
            if (me.castSelf(berserk) != ActionResult.ok)
                steps.after(step, retry);
            break;
        }
    }
}

static if (isWotlk)
{
    /// Each Tesla Coil beams to one platform guardian and shocks its enemies if the link is broken.
    @creature("npc_wrath_naxxramas_thaddius_power_coil")
    struct TeslaCoil
    {
        enum uint stalaggBeam = 28_096, feugenBeam = 28_111, shock = 28_099, wakeShock = 28_159;
        enum uint linkBreaks = 12_156, overload = 12_178;
        bool overloaded;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.combatMovement(on: false);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == NaxxSignal.coilWake && e.from.entry == npcThaddius)
            {
                me.sayText(overload);
                me.castSpell(wakeShock, e.from, triggered: true);
                return;
            }
            if (e.from.entry != npcStalagg && e.from.entry != npcFeugen)
                return;
            const beam = e.from.entry == npcStalagg ? stalaggBeam : feugenBeam;
            if (e.id == NaxxSignal.coilLink)
            {
                overloaded = false;
                if (!me.hasAura(e.from, beam))
                    me.castSpell(beam, e.from, triggered: true);
            }
            else if (e.id == NaxxSignal.coilShock)
            {
                if (!overloaded)
                {
                    overloaded = true;
                    me.removeAura(e.from, beam);
                    me.sayText(linkBreaks);
                }
                if (e.value)
                    me.castSpell(shock, EntityRef(cast(uint) e.value), triggered: true);
            }
        }
    }

    /// The Construct Quarter's three streams of Living Poison. Each wave crosses the corridor and despawns.
    @creature("npc_wrath_naxxramas_poison_corridor_trigger")
    struct PoisonCorridor
    {
        enum uint npcLivingPoison = 16_027;
        enum uint farBank = 4;
        enum Step : ubyte { wave }
        Schedule!Step steps;

        // Lane paths from the 3.3.5a movement captures documented in TrinityCore's naxxramas.cpp.
        static immutable Location[3][3] lanes = [
            [Location(3175.40, -3134.52, 293.38, 4.45), Location(3167.05, -3150.39, 294.06),
                Location(3158.18, -3163.79, 293.31)],
            [Location(3154.52, -3125.65, 293.44, 4.65), Location(3149.71, -3143.00, 294.06),
                Location(3145.94, -3158.58, 293.32)],
            [Location(3128.61, -3119.23, 293.42, 4.72), Location(3128.87, -3140.03, 294.06),
                Location(3129.54, -3156.75, 293.32)],
        ];

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            steps.after(Step.wave, 1.msecs);
        }

        void on(ref CreatureContext me, Step step)
        {
            foreach (i, ref lane; lanes)
                if (const slime = me.summon(npcLivingPoison, lane[0], 25_000))
                    me.moveCreature(slime, lane[1], cast(uint) i + 1);
            // Five interleaved waves, with each lane's group repeating every 31 seconds.
            steps.after(step, 6200.msecs);
        }

        void on(ref CreatureContext me, const ref SummonedArrived e)
        {
            if (e.summoned.entry != npcLivingPoison)
                return;
            if (e.point >= 1 && e.point <= lanes.length)
                me.moveCreature(e.summoned, lanes[e.point - 1][2], farBank);
            else if (e.point == farBank)
                me.despawn(e.summoned, 500);
        }
    }
}
