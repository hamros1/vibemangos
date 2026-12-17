/// Valithria Dreamwalker's healing encounter and its dream phase.
module dmangos.content.icecrowndreamwalker;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;
import dmangos.scripting.encounter : between, retry;

static if (isWotlk)
{
    import dmangos.content.icecrownfeats : CitadelFeat;
    import dmangos.content.raidfeats : featMark;
    import dmangos.content.icecrown : raidMode;
    import dmangos.content.icecrownsvalna : svalnaState;

    package enum Tag dreamwalkerState = tag!"icecrown.dreamwalker", dreamwalkerStart = tag!"icecrown.dreamwalker_start";
    private enum Tag dreamwalkerReset = tag!"icecrown.dreamwalker_reset";
    package enum uint dragonEntry = 36_789, combatTrigger = 38_752;
    private enum uint archmage = 37_868, skeleton = 36_791, zombie = 37_934, abomination = 37_886,
        suppresser = 37_863, worm = 37_907, column = 37_918, manaVoid = 38_068;
    private enum uint portalGreen = 37_945, portalRed = 38_430, portalGreenBefore = 38_186, portalRedBefore = 38_429;
    private enum uint cloudGreen = 37_985, cloudRed = 38_421;
    private enum uint portalVisual = 70_763, portalNightmareVisual = 71_994, dreamState = 70_766;
    private enum uint portalWarningVisual = 71_304, nightmareWarningVisual = 71_986;
    private enum uint emeraldVigor = 70_873, nightmare = 71_941, nightmareDamage = 71_940, dreamSlip = 71_196,
        rage = 71_189;
    private enum uint columnVisual = 70_715, columnDamage = 70_702, manaVoidPulse = 71_085;
    private enum uint frostboltVolley = 70_759, layWaste = 69_325, fireball = 70_754;
    private enum uint suppression = 70_588, acidBurst = 70_744, corrosion = 70_749, gutSpray = 70_633;
    private enum uint corruption = 70_904;
    private immutable Location[4] roosts = [
        Location(4241.19f, 2557.49f, 364.95f), Location(4241.34f, 2411.52f, 364.95f),
        Location(4166.02f, 2557.49f, 364.95f), Location(4166.17f, 2411.52f, 364.95f),
    ];
    private immutable Location[6] initialArchmages = [
        Location(4222.86f, 2504.58f, 364.96f, 3.90954f), Location(4223.4f, 2465.11f, 364.952f, 2.3911f),
        Location(4230.44f, 2478.56f, 364.953f, 2.93215f), Location(4230.53f, 2490.22f, 364.957f, 3.36849f),
        Location(4185.29f, 2464.01f, 364.87f, 0.798137f), Location(4183.7f, 2503.93f, 364.879f, 5.50843f),
    ];

    immutable SpellRule[] spellRules = [
        SpellRule(manaVoidPulse, pulsesOnCreature: true), SpellRule(layWaste, pulsesOnCreature: true),
        SpellRule(nightmare, effectChances: [100, 100, 0]),
    ];

    @creature("boss_wrath_valithria_dreamwalker")
    struct Dreamwalker
    {
        enum Step : ubyte { reinforcements, portalWarning, portals, corruption, vanish, defeat }
        Schedule!Step steps;
        ubyte mode, wave;
        bool fought, hopeful, warned;
        @transient EntityRef[] helpers;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.deathPrevention(on: true);
            me.setHealthPercent(50);
            mode = cast(ubyte) me.askDungeon(raidMode);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != dreamwalkerStart || fought || me.askDungeon(dreamwalkerState) == EncounterState.done
                || me.askDungeon(svalnaState) != EncounterState.done)
                return;
            fought = true;
            me.sayText(37_875);
            me.bossFrame(shown: true);
            me.signalDungeon(dreamwalkerState, EncounterState.inProgress);
            steps.after(Step.reinforcements, 10.seconds);
            steps.after(Step.portalWarning, 30.seconds);
            if (mode & 2)
                steps.after(Step.corruption, 10.seconds);
        }

        void on(ref CreatureContext me, const ref CreatureHealed e)
        {
            if (!fought)
            {
                if (me.askDungeon(dreamwalkerState) == EncounterState.done)
                    return;
                if (me.askDungeon(svalnaState) != EncounterState.done)
                {
                    me.setHealthPercent(50);
                    return;
                }
                if (const starter = me.creatureNearby(combatTrigger, 65))
                    me.signal(starter, dreamwalkerStart);
                if (!fought)
                    return;
            }
            if (me.healthPercent == 100)
            {
                fought = false;
                clearWave(me);
                me.sayText(37_852);
                me.bossFrame(shown: false);
                me.castSelf(rage, triggered: true);
                me.signalDungeon(dreamwalkerState, EncounterState.done);
                steps.after(Step.vanish, 4.seconds);
            }
            else if (!hopeful && me.healthPercent >= 75)
            {
                hopeful = true;
                me.sayText(37_878);
            }
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (fought && e.after == 0)
                steps.after(Step.defeat, 1.msecs);
            if (fought && !warned && e.crossed(25))
            {
                warned = true;
                me.sayText(37_877);
            }
        }

        void on(ref CreatureContext me, Step step)
        {
            if (!fought && step != Step.vanish)
                return;
            final switch (step)
            {
            case Step.reinforcements:
                reinforcements(me);
                if (fought)
                    steps.after(step, (wave < 12 ? 18 - wave : 6).seconds);
                break;
            case Step.portalWarning:
                summonPortals(me, warning: true);
                steps.after(Step.portals, 15.seconds);
                break;
            case Step.portals:
                me.sayText(37_876);
                summonPortals(me, warning: false);
                steps.after(Step.portalWarning, 30.seconds);
                break;
            case Step.corruption:
                me.castSelf(corruption, triggered: true);
                steps.after(step, 10.seconds);
                break;
            case Step.vanish:
                me.castSelf(dreamSlip, triggered: true);
                me.despawn(1000);
                break;
            case Step.defeat:
                fail(me);
                break;
            }
        }

        private void reinforcements(ref CreatureContext me)
        {
            static immutable uint[6] waves = [archmage, zombie, suppresser, skeleton, abomination, suppresser];
            const entry = waves[wave++ % waves.length];
            EntityRef[25] nearby;
            const living = me.playersNear(95, nearby[]);
            if (!living)
            {
                fail(me);
                return;
            }
            const count = mode & 1 ? 4 : 2;
            foreach (i; 0 .. count)
            {
                const target = entry == suppresser ? me.self : nearby[i % living];
                if (auto add = me.summon(entry, roosts[(i + wave) % roosts.length], 0, target))
                    helpers ~= add;
            }
        }

        private void summonPortals(ref CreatureContext me, bool warning)
        {
            import std.math : cos, sin;

            const count = mode & 1 ? 8 : 3;
            const entry = mode & 2 ? (warning ? portalRedBefore : portalRed)
                : (warning ? portalGreenBefore : portalGreen);
            foreach (i; 0 .. count)
            {
                const angle = 6.2831853f * i / count;
                auto at = me.location;
                at.x += 17 * cos(angle);
                at.y += 17 * sin(angle);
                if (auto portal = me.summon(entry, at, warning ? 15_000 : 18_000))
                    helpers ~= portal;
            }
        }

        private void clearWave(ref CreatureContext me)
        {
            steps.clear();
            foreach (actor; helpers)
                me.despawn(actor);
            helpers = null;
            EntityRef[25] nearby;
            foreach (player; nearby[0 .. me.playersNear(120, nearby[])])
            {
                me.removeAura(player, dreamState);
                me.removeAura(player, emeraldVigor);
                me.removeAura(player, nightmare);
                me.removeAura(player, nightmareDamage);
            }
        }

        private void fail(ref CreatureContext me)
        {
            if (!fought)
                return;
            fought = false;
            hopeful = warned = false;
            wave = 0;
            me.bossFrame(shown: false);
            clearWave(me);
            me.setHealthPercent(50);
            me.signalDungeon(dreamwalkerState, EncounterState.failed);
            if (const starter = me.creatureNearby(combatTrigger, 65))
                me.signal(starter, dreamwalkerReset);
        }

        void on(ref CreatureContext me, const ref Reset e) { fail(me); }
        void on(ref CreatureContext me, const ref Died e) { fail(me); }
    }

    @creature("npc_wrath_green_dragon_combat_trigger")
    struct DreamwalkerTrigger
    {
        enum Step : ubyte { reset }
        Schedule!Step steps;
        EntityRef[6] archmages;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            if (me.askDungeon(dreamwalkerState) != EncounterState.done)
                replaceArchmages(me);
        }

        void on(ref CreatureContext me, Step step) { replaceArchmages(me); }

        private void replaceArchmages(ref CreatureContext me)
        {
            const count = me.askDungeon(raidMode) & 1 ? 6 : 4;
            foreach (i; 0 .. count)
            {
                if (me.healthOf(archmages[i]))
                    me.despawn(archmages[i]);
                archmages[i] = me.summon(archmage, initialArchmages[i]);
            }
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            import std.algorithm.searching : canFind;

            if (e.id == dreamwalkerReset)
                steps.after(Step.reset, 5.seconds);
            else if (e.id == dreamwalkerStart && (e.from.entry == dragonEntry || archmages[].canFind(e.from)))
                if (auto dragon = me.creatureNearby(dragonEntry, 60))
                    me.signal(dragon, dreamwalkerStart);
        }
    }

    @creature("npc_wrath_risen_archmage")
    struct RisenArchmage
    {
        enum Step : ubyte { volley, pillar, drain }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            if (auto starter = me.creatureNearby(combatTrigger, 100))
                me.signal(starter, dreamwalkerStart);
            steps.every(Step.volley, 6.seconds, 12.seconds);
            steps.every(Step.pillar, 10.seconds, 20.seconds);
            steps.every(Step.drain, 15.seconds, 25.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.volley)
                me.castSelf(frostboltVolley);
            else if (auto target = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim))
            {
                Location at;
                if (me.locationOf(target, at))
                    me.summon(step == Step.pillar ? column : manaVoid, at, step == Step.pillar ? 5000 : 25_000);
            }
        }

        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }

    @creature("npc_wrath_dreamwalker_column")
    struct ColumnOfFrost
    {
        enum Step : ubyte { erupt }
        Schedule!Step steps;
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.castSelf(columnVisual, triggered: true);
            steps.after(Step.erupt, 2.seconds);
        }
        void on(ref CreatureContext me, Step e) { me.castSelf(columnDamage, triggered: true); }
    }

    @creature("npc_wrath_dreamwalker_mana_void")
    struct ManaVoid
    {
        void on(ref CreatureContext me, const ref Spawned e) { me.castSelf(manaVoidPulse, triggered: true); }
    }

    @creature("npc_wrath_blazing_skeleton")
    struct BlazingSkeleton
    {
        enum Step : ubyte { waste, burn }
        Schedule!Step steps;
        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            steps.every(Step.waste, 11.seconds, 25.seconds);
            steps.every(Step.burn, 2500.msecs);
        }
        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.waste)
                me.castSelf(layWaste);
            else if (!me.casting && me.victim)
                me.castSpell(fireball, me.victim);
        }
        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }

    @creature("npc_wrath_suppresser")
    struct Suppresser
    {
        enum Step : ubyte { suppress }
        Schedule!Step steps;
        void on(ref CreatureContext me, const ref Spawned e) { steps.every(Step.suppress, 2.seconds); }
        void on(ref CreatureContext me, Step step)
        {
            if (auto dragon = me.creatureNearby(dragonEntry, 110))
                me.castSpell(suppression, dragon);
        }
    }

    @creature("npc_wrath_blistering_zombie")
    struct BlisteringZombie
    {
        bool bursting;
        void on(ref CreatureContext me, const ref EnteredCombat e) { me.castSelf(corrosion, triggered: true); }
        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (!bursting && e.crossed(10))
            {
                bursting = true;
                me.deathPrevention(on: true);
                me.castSelf(acidBurst);
            }
        }
        void on(ref CreatureContext me, const ref CreatureCastFinished e)
        {
            if (bursting)
                me.die();
        }
    }

    @creature("npc_wrath_gluttonous_abomination")
    struct GluttonousAbomination
    {
        enum Step : ubyte { spray }
        Schedule!Step steps;
        void on(ref CreatureContext me, const ref EnteredCombat e) { steps.every(Step.spray, 10.seconds); }
        void on(ref CreatureContext me, Step step) { me.castSpell(gutSpray, me.victim); }
        void on(ref CreatureContext me, const ref Died e)
        {
            foreach (_; 0 .. 8)
                me.summon(worm, me.location, 35_000, e.killer);
        }
    }

    @creature("npc_wrath_dreamwalker_side_portal")
    struct DreamPortal
    {
        bool used;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            switch (me.self.entry)
            {
            case portalGreenBefore:
                me.npcFlags(0);
                me.castSelf(portalWarningVisual, triggered: true);
                break;
            case portalRedBefore:
                me.npcFlags(0);
                me.castSelf(nightmareWarningVisual, triggered: true);
                break;
            case portalGreen:
                me.castSelf(portalVisual, triggered: true);
                break;
            case portalRed:
                me.castSelf(portalNightmareVisual, triggered: true);
                break;
            default: break;
            }
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == tag!"icecrown.dream_used_portal")
            {
                used = true;
                me.npcFlags(0);
                me.despawn();
            }
        }

        /// "Enter every portal spawned by Valithria": one that closes unused.
        void on(ref CreatureContext me, const ref Unsummoned e)
        {
            if (!used && (me.self.entry == portalGreen || me.self.entry == portalRed)
                && me.askDungeon(dreamwalkerState) == EncounterState.inProgress)
                me.signalDungeon(featMark, CitadelFeat.missedPortal);
        }
    }

    @spell("spell_icecrown_dream_portal")
    @spellIds(dreamState)
    struct EnterDream
    {
        void on(ref SpellContext s, const ref AuraApplied e)
        {
            if (e.effect != 0 || !e.target.isPlayer)
                return;
            EntityRef[1] portals;
            foreach (entry; [portalGreen, portalRed])
                if (s.creaturesNearby(e.target, entry, 6, portals[]))
                {
                    s.signal(portals[0], tag!"icecrown.dream_used_portal");
                    return;
                }
        }
    }

    @spell("spell_icecrown_dreamwalker_cloud_gift")
    @spellIds(emeraldVigor, nightmare, nightmareDamage)
    struct DreamCloudGift
    {
        void on(ref SpellContext s, const ref TargetChecked e)
        {
            if (!e.target.isPlayer || !s.hasAura(e.target, dreamState))
                s.exclude();
        }
    }

    @creature("npc_wrath_dreamwalker_cloud")
    struct DreamCloud
    {
        enum Step : ubyte { touch }
        Schedule!Step steps;
        void on(ref CreatureContext me, const ref Spawned e) { steps.every(Step.touch, 500.msecs); }
        void on(ref CreatureContext me, Step step)
        {
            if (me.askDungeon(dreamwalkerState) != EncounterState.inProgress)
                return;
            EntityRef[8] near;
            foreach (player; near[0 .. me.playersNear(8, near[])])
                if (me.hasAura(player, dreamState))
                {
                    if (me.self.entry == cloudGreen)
                        me.castSelf(emeraldVigor, triggered: true);
                    else
                    {
                        me.castSelf(nightmare, triggered: true);
                        me.castSelf(nightmareDamage, triggered: true);
                    }
                    me.despawn(1000);
                    steps.clear();
                    return;
                }
        }
    }
}
