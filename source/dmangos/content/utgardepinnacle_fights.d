/// The Pinnacle's altar, frozen beasts, and the dead kings on their boats.
module dmangos.content.utgardepinnacle_fights;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.northrend_feats : featHolds, featLost;
    import dmangos.content.utgardepinnacle : svala, palehoof, image, frozen, beasts, beginSvala, thaw, freeze, raidSize;

    private enum uint ritualChanneler = 27_281, worm = 27_228;
    private enum uint fount = 27_339, avengingSpirit = 27_386;
    private enum uint[4] boatKings = [27_303, 27_307, 27_308, 27_309];
    private enum uint[4] invocations = [31_465, 31_466, 31_467, 31_468];
    private enum uint paralyze = 48_278, sword = 48_277, swordHeroic = 59_930;
    private enum Tag taken = tag!"pinnacle.ritual_taken";
    private immutable Location altar = Location(296.65f, -346.29f, 91.35f, 4.71f);
    private immutable Location mirror = Location(295.82f, -366.14f, 92.56f, 1.58f);

    immutable SpellRule[] spellRules = [
        SpellRule(sword, explicitTargetEffects: 1), SpellRule(swordHeroic, explicitTargetEffects: 1),
        SpellRule(48_271, explicitTargetEffects: 1), SpellRule(48_274, explicitTargetEffects: 1),
        SpellRule(48_275, explicitTargetEffects: 1), SpellRule(48_380, pulsesOnCreature: true),
        SpellRule(59_320, pulsesOnCreature: true), SpellRule(paralyze, explicitTargetEffects: 1),
    ];

    immutable VoiceRule[] voiceRules = [
        VoiceRule(svala, aggro: [29_672], kill: [29_675, 29_676, 29_677], death: [29_683]),
        VoiceRule(palehoof, aggro: [31_447], kill: [31_452, 31_453]),
        VoiceRule(26_861, aggro: [31_464], kill: [31_469, 31_470, 31_471, 31_472], death: [31_473]), // King Ymiron
    ];

    @creature("npc_wrath_svala")
    struct SvalaPrelude
    {
        enum Step : ubyte { watch, pledge, answer, rise, appear }
        Schedule!Step steps;
        EntityRef apparition;
        bool started;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
            steps.every(Step.watch, 500.msecs);
        }

        private void start(ref CreatureContext me)
        {
            if (started)
                return;
            started = true;
            steps.cancel(Step.watch);
            me.signalDungeon(beginSvala);
            me.sayText(29_684); // "My liege! I have done as you asked..."
            apparition = me.summon(image, mirror, 15_000);
            if (apparition)
                me.castAs(apparition, 54_142, me.self, triggered: true);
            steps.after(Step.answer, 2.seconds);
            steps.after(Step.rise, 4.seconds);
            steps.after(Step.pledge, 8.seconds);
            steps.after(Step.appear, 10.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.watch)
            {
                EntityRef[1] players;
                if (me.playersNear(24, players[]))
                    start(me);
            }
            else if (step == Step.answer)
            {
                if (apparition)
                    me.sayAs(apparition, 29_688); // "Your sacrifice is a testament to your obedience."
            }
            else if (step == Step.pledge)
                me.sayText(29_686);
            else if (step == Step.rise)
            {
                me.castSelf(54_140, triggered: true);
                me.flying(on: true);
                Location at = altar;
                at.z += 5;
                me.moveNow(at, 1);
            }
            else if (const boss = me.summon(svala, altar))
            {
                me.castAs(boss, 54_205, boss, triggered: true);
                if (apparition)
                {
                    me.sayAs(apparition, 29_689); // "Your first test awaits you."
                    me.despawn(apparition);
                }
                me.sayAs(boss, 29_687);
                me.despawn(1);
            }
        }
    }

    @creature("npc_wrath_svala_sorrowgrave")
    struct Sorrowgrave
    {
        enum Step : ubyte { strike, flames, swordFall }
        Schedule!Step steps;
        EntityRef captive;
        EntityRef[3] attendants;
        bool sacrificed, heroic;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            heroic = me.askDungeon(raidSize) != 0;
            me.zoneCombat();
            resume();
        }

        private void resume()
        {
            steps.every(Step.strike, 7.seconds, 12.seconds);
            steps.every(Step.flames, 14.seconds, 18.seconds);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (sacrificed || !e.after || e.after > 50)
                return;
            sacrificed = true;
            captive = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim);
            if (!captive)
                captive = me.victim;
            if (!captive.isPlayer)
                return;
            steps.clear();
            me.interrupt();
            me.melee(on: false);
            me.combatMovement(on: false);
            me.castSelf(48_267, triggered: true);
            me.sayOneOf(29_678, 29_679, 29_680, 29_681, 29_682);
            me.castAs(captive, 48_276, captive, triggered: true);
            foreach (i, ref assistant; attendants)
            {
                Location at = altar;
                at.x += (cast(int)i - 1) * 4;
                at.y += i == 1 ? 5 : -2;
                assistant = me.summon(ritualChanneler, at, 12_000);
                if (assistant)
                    me.signal(assistant, taken, cast(int)captive.guid);
            }
            steps.after(Step.swordFall, 8.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.strike: me.castSpell(15_667); break;
            case Step.flames: me.castSelf(48_258); break;
            case Step.swordFall:
                foreach (assistant; attendants)
                    if (me.alive(assistant) && me.alive(captive))
                    {
                        me.castSpell(heroic ? swordHeroic : sword, captive, triggered: true);
                        break;
                    }
                clear(me);
                me.melee(on: true);
                me.combatMovement(on: true);
                resume();
                break;
            }
        }

        private void clear(ref CreatureContext me)
        {
            if (captive)
                me.removeAura(captive, paralyze);
            captive = EntityRef.init;
            foreach (ref assistant; attendants)
            {
                if (assistant)
                    me.despawn(assistant);
                assistant = EntityRef.init;
            }
        }

        void on(ref CreatureContext me, const ref Died e) { clear(me); steps.clear(); }
        void on(ref CreatureContext me, const ref Reset e)
        {
            clear(me);
            steps.clear();
            sacrificed = false;
        }
    }

    @creature("npc_wrath_ritual_channeler")
    struct RitualChanneler
    {
        EntityRef victim;

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != taken || e.from.entry != svala)
                return;
            victim = EntityRef(cast(uint)e.value);
            me.reactState(Reaction.passive);
            me.melee(on: false);
            me.castSpell(paralyze, victim, triggered: true);
        }

        void on(ref CreatureContext me, const ref Died e) { me.removeOwnAura(victim, paralyze); }
        void on(ref CreatureContext me, const ref Unsummoned e) { me.removeOwnAura(victim, paralyze); }
    }

    @creature("npc_wrath_gortok_palehoof", "npc_wrath_frenzied_worgen", "npc_wrath_ravenous_furbolg",
        "npc_wrath_massive_jormungar", "npc_wrath_ferocious_rhino")
    struct StasisFight
    {
        enum Step : ubyte { primary, secondary, third }
        Schedule!Step steps;
        bool heroic;

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == freeze)
            {
                steps.clear();
                me.reactState(Reaction.passive);
                me.melee(on: false);
                me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc | UnitFlag.uninteractible);
                me.castSelf(frozen, triggered: true);
            }
            else if (e.id == thaw)
            {
                me.removeAura(me.self, frozen);
                me.setFaction(Faction.hostile);
                me.reactState(Reaction.aggressive);
                me.melee(on: true);
                me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc | UnitFlag.uninteractible, set: false);
            }
        }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            heroic = me.askDungeon(raidSize) != 0;
            me.zoneCombat();
            steps.every(Step.primary, 5.seconds, 10.seconds);
            steps.every(Step.secondary, 10.seconds, 16.seconds);
            steps.every(Step.third, 17.seconds, 24.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            switch (me.self.entry)
            {
            case palehoof:
                if (step == Step.primary)
                    me.castSpell(48_260);
                else if (step == Step.secondary)
                    me.castSpell(heroic ? 59_268 : 48_261);
                else
                    me.castSelf(heroic ? 59_267 : 48_256);
                break;
            case beasts[0]:
                if (step == Step.primary)
                    me.castSpell(heroic ? 59_265 : 48_137);
                else
                    me.castSelf(step == Step.secondary ? 48_138 : 48_142);
                break;
            case beasts[1]:
                if (step == Step.primary)
                    me.castSpell(heroic ? 59_273 : 48_140);
                else
                    me.castSelf(step == Step.secondary ? 48_144 : 48_139);
                break;
            case beasts[2]:
                if (step == Step.primary)
                    me.castSpell(48_132);
                else if (step == Step.secondary)
                    me.castSelf(48_133);
                else
                    me.summon(worm, me.location, 24_000, me.victim);
                break;
            case beasts[3]:
                if (step == Step.primary)
                    me.castSpell(heroic ? 59_264 : 48_130);
                else if (step == Step.secondary)
                    me.castSpell(heroic ? 59_263 : 48_105);
                else
                    me.castSelf(48_131);
                break;
            default: break;
            }
        }

        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }

    @creature("npc_wrath_king_ymiron")
    struct KingYmiron
    {
        enum uint kingsBane = 7598; // the criterion: no one struck while his Bane stood
        enum Step : ubyte { bane, rot, slash, invoke, recover, gift }
        Schedule!Step steps;
        EntityRef spirit;
        EntityRef[] summons;
        ubyte nextHealth, visited, blessing, span;
        bool invoking, heroic;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            heroic = me.askDungeon(raidSize) != 0;
            span = heroic ? 20 : 33;
            nextHealth = heroic ? 80 : 66;
            me.zoneCombat();
            me.signalDungeon(featHolds, kingsBane);
            prepareAttacks();
        }

        void on(ref CreatureContext me, const ref SpellHitTarget e)
        {
            if ((e.spell == 48_295 || e.spell == 59_302) && e.target.isPlayer)
                me.signalDungeon(featLost, kingsBane);
        }

        private void prepareAttacks()
        {
            steps.every(Step.rot, 6.seconds, 12.seconds);
            steps.every(Step.slash, 10.seconds, 17.seconds);
            steps.every(Step.bane, 14.seconds, 24.seconds);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (!invoking && nextHealth && e.after && e.after <= nextHealth)
                chooseSpirit(me);
        }

        private void chooseSpirit(ref CreatureContext me)
        {
            uint[4] choices;
            uint count;
            foreach (i; 0 .. boatKings.length)
                if (!(visited & (1u << i)))
                    choices[count++] = cast(uint)i;
            if (!count)
                return;
            blessing = cast(ubyte)choices[me.random(count)];
            visited |= cast(ubyte)(1u << blessing);
            nextHealth = nextHealth > span ? cast(ubyte)(nextHealth - span) : 0;
            steps.clear();
            invoking = true;
            me.interrupt();
            me.holdCombat(on: true);
            me.combatMovement(on: false);
            me.melee(on: false);
            me.castSelf(51_750, triggered: true);
            spirit = me.creatureNearby(boatKings[blessing], 100);
            Location at;
            if (spirit && me.locationOf(spirit, at))
                me.moveNow(at, 1);
            steps.after(Step.invoke, 4.seconds);
        }

        void on(ref CreatureContext me, const ref MovementDone e)
        {
            if (e.point == 1 && invoking && steps.pending(Step.invoke))
                steps.after(Step.invoke, 0.msecs);
        }

        private void invoke(ref CreatureContext me)
        {
            if (spirit)
            {
                me.sayText(invocations[blessing]);
                me.face(spirit);
                me.castSpell(48_307, spirit, triggered: true);
                me.castAs(spirit, 48_316, me.self, triggered: true);
            }
            steps.after(Step.recover, 4.seconds);
        }

        private void gift(ref CreatureContext me)
        {
            switch (blessing)
            {
            case 0:
                if (const actor = me.summon(fount, me.location, 20_000))
                    summons ~= actor;
                break;
            case 1: me.castSpell(heroic ? 59_304 : 48_423); break;
            case 2: me.castSelf(heroic ? 59_305 : 48_529); break;
            case 3:
                foreach (i; 0 .. 4)
                {
                    Location at = me.location;
                    at.x += (i & 1) ? 5 : -5;
                    at.y += (i & 2) ? 5 : -5;
                    if (const actor = me.summon(avengingSpirit, at, 25_000, me.victim))
                        summons ~= actor;
                }
                break;
            default: break;
            }
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.bane: me.castSelf(heroic ? 59_301 : 48_294); break;
            case Step.rot: me.castSpell(heroic ? 59_300 : 48_291); break;
            case Step.slash: me.castSpell(48_292); break;
            case Step.invoke: invoke(me); break;
            case Step.recover:
                invoking = false;
                me.holdCombat(on: false);
                me.combatMovement(on: true);
                me.melee(on: true);
                me.zoneCombat();
                prepareAttacks();
                steps.every(Step.gift, 2.seconds, 12.seconds);
                break;
            case Step.gift:
                gift(me);
                if (nextHealth && me.healthPercent <= nextHealth)
                    chooseSpirit(me);
                break;
            }
        }

        private void clear(ref CreatureContext me)
        {
            steps.clear();
            foreach (actor; summons)
                me.despawn(actor);
            summons = null;
            spirit = EntityRef.init;
            invoking = false;
            nextHealth = visited = 0;
        }

        void on(ref CreatureContext me, const ref Died e) { clear(me); }
        void on(ref CreatureContext me, const ref Reset e) { clear(me); }
    }

    @creature("npc_wrath_ymiron_spirit_fount")
    struct SpiritFount
    {
        enum Step : ubyte { drift }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.unitFlags(UnitFlag.uninteractible);
            me.castSelf(me.askDungeon(raidSize) ? 59_320 : 48_380, triggered: true);
            steps.every(Step.drift, 3.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            EntityRef[5] candidates;
            const count = me.playersNear(55, candidates[]);
            Location at;
            if (count && me.locationOf(candidates[me.random(cast(uint)count)], at))
                me.moveTo(at, 1, run: false);
        }
    }
}
