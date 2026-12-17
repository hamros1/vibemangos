/// The Frostwing Hall escort and Sister Svalna's encounter.
module dmangos.content.icecrownsvalna;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;
import dmangos.scripting.encounter : between;

static if (isWotlk)
{
    package enum Tag frostwingStart = tag!"icecrown.frostwing_start", svalnaState = tag!"icecrown.svalna";
    private enum Tag advance = tag!"icecrown.frostwing_advance", endEscort = tag!"icecrown.frostwing_end_escort",
        spearVictim = tag!"icecrown.svalna_spear_victim", pullOutSpear = tag!"icecrown.svalna_pull_out_spear",
        shieldBroken = tag!"icecrown.svalna_shield_broken";
    package enum uint crokEntry = 37_129, svalnaEntry = 37_126;
    package enum Tag resetFrostwing = tag!"icecrown.frostwing_reset";
    private enum Tag captainFell = tag!"icecrown.frostwing_captain_fell",
        svalnaFell = tag!"icecrown.svalna_fell";
    private enum uint impalingSpear = 71_443, spear = 38_248, hurlSpear = 71_466, removeSpear = 71_462;
    private enum uint caress = 70_078, revive = 70_053, aetherShield = 71_463, surge = 71_465;
    package enum uint[4] captains = [37_122, 37_123, 37_124, 37_125];
    private enum uint[4] risen = [37_491, 37_493, 37_494, 37_495];
    package enum uint[5] vrykul = [37_127, 37_132, 37_133, 37_134, 38_125];
    private immutable Location[3] stops = [
        Location(4356.85f, 2636.39f, 351.10f, 4.712389f), Location(4356.70f, 2576.20f, 351.10f, 4.712389f),
        Location(4356.77f, 2524.27f, 358.43f, 4.712389f),
    ];
    private immutable float[4] packEdges = [2655, 2615, 2550, 2498];
    private immutable Location landing = Location(4356.71f, 2484.33f, 358.42f, 1.570796f);
    private enum uint dominate = 14_515, armor = 70_714;
    immutable SpellRule[] spellRules = [SpellRule(surge, pulsesOnCreature: true),
        SpellRule(dominate, npcCharmControlsPlayer: true), SpellRule(71_274, pulsesOnCreature: true)];

    immutable VoiceRule[] voiceRules = [
        VoiceRule(svalnaEntry, kill: [37_654]),
        VoiceRule(crokEntry, death: [-3_900_012]),
        VoiceRule(captains[0], kill: [37_075], death: [37_074]),
        VoiceRule(captains[1], kill: [37_658], death: [37_665]),
        VoiceRule(captains[2], kill: [37_660], death: [37_666]),
        VoiceRule(captains[3], kill: [37_662], death: [37_668]),
        VoiceRule(risen[0], kill: [37_075], death: [37_077]),
        VoiceRule(risen[1], kill: [37_658], death: [37_659]),
        VoiceRule(risen[2], kill: [37_660], death: [37_661]),
        VoiceRule(risen[3], kill: [37_662], death: [37_663]),
    ];

    /// What the Argent party and Sister Svalna say at the mouth of the hall.
    private static immutable Beat[] musterLines = [
        { at: 0, text: 36_945 },
        { at: 7000, text: 36_948, by: captains[0] },
        { at: 14_000, text: 36_946 },
        { at: 25_000, call: "svalnaTaunts" },
        { at: 35_000, call: "setOff" },
    ];

    @areaTrigger("icecrown_begin_frostwing")
    struct FrostwingEntrance
    {
        void on(ref AreaTriggerContext at, const ref TriggerEntered e)
        {
            at.signalDungeon(frostwingStart);
        }
    }

    @creature("npc_wrath_crok_scourgebane")
    struct CrokScourgebane
    {
        enum Step : ubyte { move, check, scourgeStrike, deathStrike, deathCoil }
        Schedule!Step steps;
        Sequence!(musterLines, "muster") muster;
        EntityRef starter;
        EntityRef[4] party;
        @transient EntityRef[] enemies;
        uint waypoint;
        ubyte fallen;
        bool walking, atPack, weakened;

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == frostwingStart && !walking && me.askDungeon(svalnaState) == EncounterState.notStarted)
            {
                starter = EntityRef(cast(uint) e.value);
                walking = true;
                me.signalDungeon(svalnaState, EncounterState.special);
                me.combatMovement(on: false);
                foreach (i, entry; captains)
                {
                    party[i] = me.creatureNearby(entry, 55);
                    if (party[i])
                        me.signal(party[i], advance);
                }
                muster.start();
            }
            else if (e.id == resetFrostwing)
            {
                walking = atPack = weakened = false;
                muster.stop();
                waypoint = 0;
                fallen = 0;
                enemies = null;
                steps.clear();
                me.combatMovement(on: true);
                me.evade();
            }
        }

        void svalnaTaunts(ref CreatureContext me)
        {
            if (auto mistress = me.creatureNearby(svalnaEntry, 250))
                me.sayAs(mistress, 37_024);
        }

        void setOff(ref CreatureContext me) { steps.after(Step.move, 1.msecs); }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (!weakened && e.after <= 10)
            {
                weakened = true;
                me.sayText(walking ? 37_164 : 37_165);
            }
        }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            steps.every(Step.scourgeStrike, 5.seconds, 12.seconds);
            steps.every(Step.deathStrike, 18.seconds, 29.seconds);
            if (me.heroic)
                steps.every(Step.deathCoil, 10.seconds, 15.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.scourgeStrike)
            {
                me.castSpell(71_488);
                return;
            }
            if (step == Step.deathCoil)
            {
                me.castSpell(71_490);
                return;
            }
            if (step == Step.deathStrike)
            {
                if (me.healthPercent < 35)
                    me.castSelf(armor, triggered: true);
                me.castSpell(71_489);
                return;
            }
            EntityRef[1] living;
            if (!me.playersNear(95, living[]))
            {
                me.signalDungeon(svalnaState, EncounterState.notStarted);
                return;
            }
            if (!me.healthOf(starter))
                starter = living[0];
            if (step == Step.move)
            {
                atPack = false;
                me.moveNow(stops[waypoint], 1);
                steps.after(Step.check, 8.seconds);
                return;
            }
            if (!atPack)
            {
                if (me.location.distanceSq(stops[waypoint]) > 16)
                {
                    steps.after(Step.move, 1.seconds);
                    return;
                }
                atPack = true;
                if (waypoint == 0)
                    me.sayText(37_013);
                collectPack(me);
            }
            foreach (foe; enemies)
                if (me.healthOf(foe))
                {
                    steps.after(Step.check, 1.seconds);
                    return;
                }
            if (waypoint < 2)
            {
                ++waypoint;
                me.sayText(37_015);
                loseCaptain(me);
                steps.after(Step.move, 3.seconds);
            }
            else if (auto mistress = me.creatureNearby(svalnaEntry, 100))
            {
                me.sayText(37_016);
                foreach (i; 0 .. party.length)
                    if (fallen & (1u << i))
                        me.signal(mistress, captainFell, cast(int) i);
                me.signal(mistress, endEscort, cast(int) starter.guid);
                walking = false;
            }
            else
                steps.after(Step.check, 1.seconds);
        }

        void on(ref CreatureContext me, const ref MovementDone e)
        {
            if (walking && e.point == 1)
                steps.after(Step.check, 500.msecs);
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            if (walking)
                me.signalDungeon(svalnaState, EncounterState.notStarted);
            else
                steps.clear();
        }

        private void loseCaptain(ref CreatureContext me)
        {
            ubyte[4] living;
            uint count;
            foreach (i, captain; party)
                if (me.alive(captain))
                    living[count++] = cast(ubyte) i;
            if (!count)
                return;
            const selected = living[me.random(count)];
            if (const mistress = me.creatureNearby(svalnaEntry, 170))
            {
                me.sayAs(mistress, 37_065);
                me.castAs(mistress, caress, party[selected], triggered: true);
            }
            fallen |= cast(ubyte)(1u << selected);
            me.signal(party[selected], endEscort);
        }

        private void collectPack(ref CreatureContext me)
        {
            enemies = null;
            EntityRef[15] nearby;
            foreach (entry; vrykul)
                foreach (foe; nearby[0 .. me.creaturesNearby(entry, 85, nearby[])])
                {
                    Location at;
                    if (me.locationOf(foe, at) && at.y >= packEdges[waypoint + 1] && at.y < packEdges[waypoint])
                    {
                        enemies ~= foe;
                        me.signal(foe, advance, cast(int) starter.guid);
                    }
                }
        }

    }

    private mixin template Captain(size_t index)
    {
        enum Step : ubyte { strike, support, special, farewell, charge }
        Schedule!Step steps;
        bool undead, usedShield;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            undead = me.self.entry == risen[index];
            if (undead)
            {
                me.castSelf(70_089, triggered: true);
                static immutable uint[4] awakened = [37_076, 37_664, 37_667, 37_669];
                me.sayText(awakened[index]);
            }
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == advance)
                me.follow(e.from, 3.5f + index, 1.25f + 0.9f * index);
            else if (e.id == endEscort)
                me.die();
            else if (e.id == svalnaFell)
                steps.after(Step.farewell, e.value.seconds);
            else if (e.id == resetFrostwing)
            {
                me.follow(EntityRef.init);
                me.evade();
            }
        }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            steps.every(Step.strike, (2 + index).seconds, 7.seconds);
            steps.every(Step.support, (7 + index).seconds, 12.seconds);
            if (undead)
                steps.every(Step.special, 15.seconds, 22.seconds);
            static if (index == 2)
                steps.after(Step.charge, 1.seconds);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            static if (index == 1)
                if (!usedShield && e.crossed(25))
                {
                    usedShield = true;
                    me.castSelf(71_550, triggered: true);
                }
        }

        void on(ref CreatureContext me, Step step)
        {
            static immutable uint[4] strikes = [71_546, 71_549, 71_552, 71_590];
            static immutable uint[4] newStrikes = [71_778, 71_549, 71_552, 71_786];
            static immutable uint[4] supports = [71_548, 71_551, 71_554, 71_592];
            static immutable uint[4] newSupports = [71_780, 71_551, 71_554, 71_787];
            static immutable uint[4] specials = [dominate, 71_784, 71_785, 71_788];
            if (me.casting)
                return;
            final switch (step)
            {
            case Step.strike:
                me.castSpell(undead ? newStrikes[index] : strikes[index]);
                break;
            case Step.support:
                static if (index == 0)
                    support(me);
                else
                    me.castSpell(undead ? newSupports[index] : supports[index]);
                break;
            case Step.special:
                if (auto player = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim))
                    me.castSpell(specials[index], player);
                break;
            case Step.farewell:
                static immutable uint[4] farewells = [37_534, 37_533, 37_535, 37_536];
                me.sayText(farewells[index]);
                break;
            case Step.charge:
                // Captain Grondel, at a victim out of his reach.
                const far = me.victim ? me.distanceTo(me.victim) : 0;
                const charged = far >= 8 && far <= 25 && me.castSpell(71_553) == ActionResult.ok;
                steps.after(step, charged ? between(me, 15_000, 19_000) : 1.seconds);
                break;
            }
        }

        private void support(ref CreatureContext me)
        {
            auto ally = me.creatureNearby(undead ? svalnaEntry : crokEntry, 45);
            if (!ally)
                ally = me.self;
            if (me.healthPercentOf(ally) < 70)
                me.castSpell(undead ? 71_782 : 71_595, ally);
            else
                me.castSpell(undead ? 71_780 : 71_548, ally);
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            usedShield = false;
            foreach (step; [Step.strike, Step.support, Step.special, Step.charge])
                steps.cancel(step);
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            import std.algorithm.searching : canFind;

            if (vrykul[].canFind(e.killer.entry))
                if (auto mistress = me.creatureNearby(svalnaEntry, 250))
                    me.sayAs(mistress, 37_163);
        }
    }

    @creature("npc_wrath_captain_arnath")
    struct Arnath { mixin Captain!0; }
    @creature("npc_wrath_captain_brandon")
    struct Brandon { mixin Captain!1; }
    @creature("npc_wrath_captain_grondel")
    struct Grondel { mixin Captain!2; }
    @creature("npc_wrath_captain_rupert")
    struct Rupert { mixin Captain!3; }

    /// Whom a vrykul's spell is for.
    private enum Aim : ubyte { self, victim, other /** someone else than his victim, if there is one */ }

    private struct VrykulSpell
    {
        uint entry, spell;
        Aim aim;
        ubyte firstLeast, firstMost, least, most; /// seconds (`most` 0: once)
    }

    private enum uint frostbinder = 37_127, battleMaiden = 37_132, warlord = 37_133, huntress = 37_134,
        deathbringer = 38_125;

    /// What each of the hall's vrykul casts.
    private immutable VrykulSpell[] vrykulSpells = [
        VrykulSpell(frostbinder, 71_270, Aim.self, 0, 0, 0, 0),          // Arctic Chill
        VrykulSpell(frostbinder, 71_306, Aim.other, 7, 14, 12, 17),      // Twisted Winds
        VrykulSpell(frostbinder, 71_274, Aim.self, 15, 20, 15, 20),      // Frozen Orb
        VrykulSpell(battleMaiden, 71_257, Aim.victim, 2, 4, 5, 8),       // Barbaric Strike
        VrykulSpell(battleMaiden, 71_258, Aim.self, 14, 21, 17, 24),     // Adrenaline Rush
        VrykulSpell(warlord, 71_244, Aim.self, 0, 0, 12, 15),            // Warlord's Presence
        VrykulSpell(warlord, 41_056, Aim.self, 8, 13, 8, 13),            // Whirlwind
        VrykulSpell(huntress, 71_253, Aim.other, 1, 3, 2, 4),            // Shoot
        VrykulSpell(huntress, 71_249, Aim.self, 5, 10, 7, 14),           // Ice Trap
        VrykulSpell(huntress, 71_252, Aim.other, 9, 14, 9, 14),          // Volley
        VrykulSpell(huntress, 71_251, Aim.self, 12, 16, 14, 18),         // Rapid Shot
        VrykulSpell(deathbringer, 71_296, Aim.victim, 1, 2, 3, 5),       // Shadow Bolt
        VrykulSpell(deathbringer, 71_298, Aim.other, 4, 6, 6, 8),        // Banish
    ];

    private immutable(VrykulSpell)* spellOf(uint entry, size_t nth)
    {
        foreach (ref one; vrykulSpells)
            if (one.entry == entry && nth-- == 0)
                return &one;
        return null;
    }

    unittest
    {
        foreach (entry; vrykul) // the step list has room for four of them
            assert(spellOf(entry, 1) !is null && spellOf(entry, 4) is null);
    }

    @creature("npc_wrath_icecrown_frostwing_vrykul")
    struct FrostwingVrykul
    {
        // own timers: which spells he has goes by his entry.
        enum Step : ubyte { first, second, third, fourth, embrace }
        private enum uint summonWarhawk = 71_705, summonYmirjar = 71_303, deathsEmbrace = 71_299;
        Schedule!Step steps;
        bool calledHelp;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            if (me.self.entry == huntress)
                me.castSelf(summonWarhawk, triggered: true);
            if (me.self.entry == huntress || me.self.entry == deathbringer)
                me.rangedMode(on: true, 25);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == advance && e.value)
                me.attack(EntityRef(cast(uint) e.value));
        }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            static foreach (nth; 0 .. 4)
                if (const spell = spellOf(me.self.entry, nth))
                    steps.after(cast(Step) nth, between(me, spell.firstLeast * 1000, spell.firstMost * 1000 + 1));
        }

        /// The Deathbringer at half health: more Ymirjar to his side, and death's embrace about him.
        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (me.self.entry != deathbringer || calledHelp || e.after > 50 || e.after == 0)
                return;
            calledHelp = true;
            steps.after(Step.embrace, 1.msecs);
            me.castSelf(summonYmirjar, triggered: true);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (me.casting)
            {
                steps.after(step, 500.msecs);
                return;
            }
            if (step == Step.embrace)
            {
                me.castSelf(deathsEmbrace);
                steps.after(step, between(me, 18_000, 25_000));
                return;
            }
            const spell = spellOf(me.self.entry, step);
            EntityRef target = spell.aim == Aim.self ? me.self : me.victim;
            if (spell.aim == Aim.other)
                if (const someone = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim))
                    target = someone;
            if (target)
                me.castSpell(spell.spell, target);
            if (spell.most)
                steps.after(step, between(me, spell.least * 1000, spell.most * 1000));
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            steps.clear();
            calledHelp = false;
        }
    }

    @creature("npc_wrath_sister_svalna")
    struct SisterSvalna
    {
        enum Step : ubyte { spear, surge, burst }
        Schedule!Step steps;
        ubyte fallen;
        bool available;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
            me.flying(on: true);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == captainFell && e.from.entry == crokEntry && e.value >= 0 && e.value < risen.length)
                fallen |= cast(ubyte)(1u << e.value);
            else if (e.id == resetFrostwing)
            {
                fallen = 0;
                if (available)
                    me.evade();
            }
            else if (e.id == shieldBroken)
            {
                me.removeAura(me.self, aetherShield);
                me.sayText(37_978, EntityRef(cast(uint) e.value));
            }
            else if (e.id == endEscort && !available)
            {
                available = true;
                me.sayText(37_020);
                me.castSelf(revive, triggered: true);
                const target = EntityRef(cast(uint) e.value);
                foreach (i, entry; risen)
                    if (fallen & (1u << i))
                    {
                        Location at = landing;
                        at.x += cast(int) i * 4 - 6;
                        me.summon(entry, at, 0, target);
                    }
                me.moveNow(landing, 1);
            }
        }

        void on(ref CreatureContext me, const ref MovementDone e)
        {
            if (e.point == 1 && available)
            {
                me.flying(on: false);
                me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
                me.reactState(Reaction.defensive);
            }
        }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            if (!available)
            {
                me.evade();
                return;
            }
            if (auto crok = me.creatureNearby(crokEntry, 80))
            {
                me.sayAs(crok, 37_017);
                me.attack(crok, me.self);
            }
            me.sayText(37_653);
            me.signalDungeon(svalnaState, EncounterState.inProgress);
            me.zoneCombat();
            steps.every(Step.spear, 18.seconds, 26.seconds);
            steps.every(Step.surge, 8.seconds, 22.seconds);
            steps.after(Step.burst, between(me, 15_000, 20_000));
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.surge)
                me.castSelf(surge, triggered: true);
            else if (step == Step.burst)
            {
                me.castSelf(71_468); // Aether Burst
                steps.after(step, between(me, 20_000, 25_000));
            }
            else if (auto target = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim))
            {
                Location at;
                if (me.locationOf(target, at))
                    if (auto projectile = me.summon(spear, at, 30_000))
                    {
                        me.signal(projectile, spearVictim, cast(int) target.guid);
                        me.sayText(37_977, target);
                        me.castSpell(impalingSpear, target, triggered: true);
                        me.castSelf(aetherShield, triggered: true);
                    }
            }
        }

        private void cleanUp(ref CreatureContext me)
        {
            steps.clear();
            me.removeAura(me.self, aetherShield);
            me.removeAura(me.self, surge);
            EntityRef[25] nearby;
            foreach (player; nearby[0 .. me.playersNear(95, nearby[])])
                me.removeAura(player, impalingSpear);
            foreach (entry; [spear, risen[0], risen[1], risen[2], risen[3]])
                foreach (actor; nearby[0 .. me.creaturesNearby(entry, 95, nearby[])])
                    me.despawn(actor);
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            cleanUp(me);
            available = false;
            fallen = 0;
            me.reactState(Reaction.passive);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
            me.flying(on: true);
            me.signalDungeon(svalnaState, EncounterState.notStarted);
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            cleanUp(me);
            me.sayText(37_135);
            int wait = 5;
            foreach (entry; captains)
                if (auto captain = me.creatureNearby(entry, 100))
                    if (me.healthOf(captain))
                    {
                        me.signal(captain, svalnaFell, wait);
                        wait += 6;
                    }
            me.signalDungeon(svalnaState, EncounterState.done);
        }
    }

    @creature("npc_wrath_impaling_spear")
    struct ImpalingSpear
    {
        EntityRef player;
        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == spearVictim)
                player = EntityRef(cast(uint) e.value);
            else if (e.id == pullOutSpear)
            {
                me.removeAura(player, impalingSpear);
                me.despawn(1);
            }
        }
        void on(ref CreatureContext me, const ref Unsummoned e)
        {
            if (player)
                me.removeAura(player, impalingSpear);
        }
    }

    @spell("spell_icecrown_remove_impaling_spear")
    @spellIds(removeSpear)
    struct RemoveSpear
    {
        void on(ref SpellContext s, const ref EffectHit e)
        {
            if (e.target.entry == spear && e.caster.isPlayer)
                s.signal(e.target, pullOutSpear);
        }
    }

    @spell("spell_icecrown_svalna_hurl_spear")
    @spellIds(hurlSpear)
    struct HurlSpear
    {
        void on(ref SpellContext s, const ref CastChecked e)
        {
            if (e.target.entry != svalnaEntry || !s.hasAura(e.target, aetherShield))
                s.refuse();
        }
        void on(ref SpellContext s, const ref SpellLanded e)
        {
            if (!e.missed && e.target.entry == svalnaEntry)
                s.signal(e.target, shieldBroken, cast(int) e.caster.guid);
        }
    }
}
