/// The Oratory of the Damned, Lady Deathwhisper, and her cultists.
module dmangos.content.icecrowndeathwhisper;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;
import dmangos.scripting.encounter : between, retry, where;

static if (isWotlk)
{
    import dmangos.content.icecrownfeats : CitadelFeat;
    import dmangos.content.raidfeats : featMark;
    import dmangos.content.icecrown : deathwhisperIntro, deathwhisperState, marrowgarState, raidMode;
    import dmangos.content.icecrownweeklies : Deprogramming;

    private enum uint fanatic = 37_890, adherent = 37_949, reanimatedFanatic = 38_009, reanimatedAdherent = 38_010;
    private enum uint deformedFanatic = 38_135, empoweredAdherent = 38_136;
    private enum uint[4] fanatics = [fanatic, 38_393, 38_628, 38_629];
    private enum uint[4] adherents = [adherent, 38_394, 38_625, 38_626];
    private enum uint[4] reanimatedFanatics = [reanimatedFanatic, 38_398, 38_630, 38_631];
    private enum uint[4] reanimatedAdherents = [reanimatedAdherent, 38_397, 39_000, 39_001];
    private enum uint[4] deformedFanatics = [deformedFanatic, 38_395, 38_634, 38_635];
    private enum uint[4] empoweredAdherents = [empoweredAdherent, 38_396, 38_632, 38_633];
    private enum uint barrier = 70_842, shadowbolt = 71_254, deathAndDecay = 71_001, dominate = 71_289;
    private enum uint frostbolt = 71_420, volley = 72_905, touch = 71_204, summonShade = 71_363, shadeSummon = 71_426;
    private enum uint channeling = 43_897, transformOrder = 70_895, empowerOrder = 70_896, martyrOrder = 70_897;
    private enum uint transform = 70_900, empower = 70_901, fanaticMartyrdom = 71_236, adherentMartyrdom = 70_903;
    private enum uint feignDeath = 70_628, fullHeal = 17_683, clearDebuffs = 34_098, berserk = 26_662;
    private enum uint teleportVisual = 41_236, unselectable = 0x0200_0000;
    private enum Tag shadeTarget = tag!"icecrown.deathwhisper_shade_target", awakened = tag!"icecrown.cultist_rose";

    immutable SpellRule[] spellRules = [
        SpellRule(barrier, absorbsDamageWithMana: true),
        SpellRule(dominate, npcCharmControlsPlayer: true),
    ];

    @areaTrigger("icecrown_deathwhisper_entrance")
    struct OratoryEntrance
    {
        void on(ref AreaTriggerContext at, const ref TriggerEntered e)
        {
            at.signalDungeon(deathwhisperIntro);
        }
    }

    @creature("npc_wrath_lady_deathwhisper")
    struct Deathwhisper
    {
        enum Step : ubyte { sermon, bolt, decay, dominate, wave, cultist, volley, touch, shade, berserk }
        Schedule!Step steps;
        @transient EntityRef[] summons;
        EntityRef spiritTarget;
        @transient Deprogramming rescue;
        uint wave, sermonLine;
        ubyte mode;
        bool fighting, phaseTwo;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.castSelf(channeling, triggered: true);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == deathwhisperIntro && !fighting)
                steps.after(Step.sermon, 1.msecs);
            if (e.id == awakened && fighting)
                me.sayText(38_133);
        }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            if (me.askDungeon(marrowgarState) != EncounterState.done)
            {
                me.evade();
                return;
            }
            fighting = true;
            mode = cast(ubyte) me.askDungeon(raidMode);
            me.signalDungeon(deathwhisperState, EncounterState.inProgress);
            me.removeAura(me.self, channeling);
            me.melee(on: false);
            me.combatMovement(on: false);
            me.zoneCombat();
            me.castSelf(barrier, triggered: true);
            me.sayText(38_122);
            steps.cancel(Step.sermon);
            steps.after(Step.bolt, 2.seconds);
            steps.after(Step.wave, 5.seconds);
            steps.after(Step.cultist, 15.seconds);
            steps.after(Step.decay, 17.seconds);
            if (mode)
                steps.after(Step.dominate, 27.seconds);
            steps.after(Step.berserk, 600.seconds);
            rescue.begin(me, me.victim);
        }

        void on(ref CreatureContext me, const ref AuraRemoved e)
        {
            if (!fighting || phaseTwo || e.spell != barrier || me.power(me.self, Power.mana) != 0)
                return;
            phaseTwo = true;
            me.interrupt();
            me.sayText(38_126);
            me.sayText(38_121);
            me.melee(on: true);
            me.combatMovement(on: true);
            me.resetThreat();
            steps.cancel(Step.cultist);
            steps.cancel(Step.wave);
            if (mode & 2)
            {
                me.tauntImmunity(on: true);
                steps.after(Step.wave, 1.msecs);
            }
            steps.after(Step.touch, between(me, 6000, 9000));
            steps.after(Step.bolt, 12.seconds);
            steps.after(Step.shade, 12.seconds);
            steps.after(Step.volley, 20.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if ((step == Step.dominate || step == Step.shade) && me.casting)
            {
                steps.after(step, retry);
                return;
            }
            final switch (step)
            {
            case Step.sermon:
                static immutable uint[7] sermon = [38_134, 38_135, 38_136, 38_137, 38_138, 38_139, 38_140];
                static immutable uint[6] gaps = [10, 10, 9, 21, 10, 10];
                me.sayText(sermon[sermonLine]);
                if (sermonLine < gaps.length)
                    steps.after(step, gaps[sermonLine].seconds);
                ++sermonLine;
                break;
            case Step.bolt:
                const target = phaseTwo ? me.victim : me.selectTarget(Pick.random, PickFilter.player);
                if (target && me.castSpell(phaseTwo ? frostbolt : shadowbolt, target) == ActionResult.ok)
                    steps.after(step, phaseTwo ? 12.seconds : between(me, 2450, 3600));
                else
                    steps.after(step, retry);
                break;
            case Step.decay:
                const target = me.selectTarget(Pick.random, PickFilter.player);
                if (target && me.castSpell(deathAndDecay, target) == ActionResult.ok)
                    steps.after(step, between(me, 22_000, 30_000));
                else
                    steps.after(step, retry);
                break;
            case Step.dominate:
                me.sayText(38_127);
                selectPlayers(me, mode == 3 ? 3 : 1, dominate, (player) {
                    me.castSpell(dominate, player, triggered: true);
                });
                steps.after(step, between(me, 40_000, 45_000));
                break;
            case Step.wave:
                summonWave(me);
                steps.after(step, (mode & 2) ? 45.seconds : 60.seconds);
                break;
            case Step.cultist:
                improveCultist(me);
                steps.after(step, 25.seconds);
                break;
            case Step.volley:
                steps.after(step, me.castSelf(volley) == ActionResult.ok ? 20.seconds : retry);
                break;
            case Step.touch:
                steps.after(step, me.castSpell(touch, me.victim) == ActionResult.ok ? 8.seconds : retry);
                break;
            case Step.shade:
                selectPlayers(me, (mode & 1) ? 2 : 1, 0, (player) {
                    spiritTarget = player;
                    me.castSpell(summonShade, player, triggered: true);
                    spiritTarget = EntityRef.init;
                });
                steps.after(step, 12.seconds);
                break;
            case Step.berserk:
                me.sayText(38_128);
                me.castSelf(berserk, triggered: true);
                break;
            }
        }

        private void selectPlayers(ref CreatureContext me, uint wanted, uint excludedAura,
            scope void delegate(EntityRef) use)
        {
            EntityRef[25] nearby, eligible;
            size_t count;
            foreach (player; nearby[0 .. me.playersNear(95, nearby[])])
                if (player != me.victim && (!excludedAura || !me.hasAura(player, excludedAura)))
                    eligible[count++] = player;
            while (count && wanted--)
            {
                const selected = me.random(cast(uint) count);
                const player = eligible[selected];
                eligible[selected] = eligible[--count];
                use(player);
            }
        }

        private void summonWave(ref CreatureContext me)
        {
            // The six alcoves lining the oratory and the top of its entry stairs.
            static immutable Location[7] spawn = [
                Location(-579, 2154, 51, 1.57), Location(-599, 2155, 51, 1.57), Location(-619, 2154, 51, 1.57),
                Location(-579, 2270, 51, 4.71), Location(-599, 2269, 51, 4.71), Location(-619, 2269, 51, 4.71),
                Location(-524, 2212, 63, 3.14),
            ];
            const first = wave++ & 1;
            if (!phaseTwo || (mode & 1))
                foreach (i; 0 .. 3)
                    summonCultist(me, ((first + i) & 1) ? adherent : fanatic, spawn[first * 3 + i]);
            if (!phaseTwo && (mode & 1))
                foreach (i; 0 .. 3)
                    summonCultist(me, ((first + i) & 1) ? fanatic : adherent, spawn[(first ^ 1) * 3 + i]);
            if ((!phaseTwo && (mode & 1)) || (phaseTwo && !(mode & 1)))
                summonCultist(me, me.random(2) ? fanatic : adherent, spawn[6]);
        }

        private void summonCultist(ref CreatureContext me, uint entry, Location at)
        {
            auto target = me.selectTarget(Pick.random, PickFilter.player);
            if (auto cultist = me.summon(entry, at, 0, target))
            {
                summons ~= cultist;
                me.castAs(cultist, teleportVisual, cultist, triggered: true);
            }
        }

        private void improveCultist(ref CreatureContext me)
        {
            EntityRef chosen;
            uint entry, count;
            foreach (cultist; summons)
            {
                const form = me.entryOf(cultist);
                if ((form == fanatics[mode] || form == adherents[mode]) && me.healthOf(cultist) && !me.random(++count))
                {
                    entry = form;
                    chosen = cultist;
                }
            }
            if (!chosen)
                return;
            const order = me.random(2) ? martyrOrder : entry == fanatics[mode] ? transformOrder : empowerOrder;
            if (me.castSpell(order, chosen, triggered: true) == ActionResult.ok && order != martyrOrder)
                me.sayText(order == transformOrder ? 38_132 : 38_130);
        }

        void on(ref CreatureContext me, const ref SpellSummoned e)
        {
            if (e.spell == shadeSummon && spiritTarget)
            {
                summons ~= e.summoned;
                me.signal(e.summoned, shadeTarget, cast(int) spiritTarget.guid);
            }
        }

        void on(ref CreatureContext me, const ref SummonedDied e)
        {
            import std.algorithm.mutation : remove;

            summons = summons.remove!(c => c == e.summoned);
        }

        private void endFight(ref CreatureContext me)
        {
            fighting = phaseTwo = false;
            wave = 0;
            steps.clear();
            auto remaining = summons;
            summons = null;
            foreach (summon; remaining)
                me.despawn(summon);
        }

        /// How many of the six sorts of cultist stand with her ("at least five different types of Cultists").
        private size_t cultistKinds(ref CreatureContext me)
        {
            static immutable uint[4][6] forms = [fanatics, adherents, deformedFanatics, empoweredAdherents,
                reanimatedFanatics, reanimatedAdherents];
            size_t kinds;
            foreach (form; forms)
                foreach (cultist; summons)
                    if (me.alive(cultist) && me.entryOf(cultist) == form[mode])
                    {
                        ++kinds;
                        break;
                    }
            return kinds;
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            endFight(me);
            rescue.end(me);
            me.tauntImmunity(on: false);
            me.removeAura(me.self, barrier);
            me.setPower(me.self, Power.mana, me.maxPower(me.self, Power.mana));
            me.castSelf(channeling, triggered: true);
            me.signalDungeon(deathwhisperState, EncounterState.failed);
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            if (cultistKinds(me) >= 5)
                me.signalDungeon(featMark, CitadelFeat.fullHouse);
            endFight(me);
            rescue.finish(me);
            me.sayText(38_125);
            me.signalDungeon(deathwhisperState, EncounterState.done);
        }

        void on(ref CreatureContext me, const ref KilledUnit e)
        {
            if (e.victim.isPlayer)
                me.sayText(me.random(2) ? 38_123 : 38_124);
        }
    }

    @creature("npc_wrath_deathwhisper_cult_fanatic_forms")
    struct CultFanatic { mixin Cultist!true; }

    @creature("npc_wrath_deathwhisper_cult_adherent_forms")
    struct CultAdherent { mixin Cultist!false; }

    private mixin template Cultist(bool isFanatic)
    {
        enum Step : ubyte { primary, secondary, buff, fever, collapse, rise }
        Schedule!Step steps;
        EntityRef enemy;
        ubyte mode;

        void on(ref CreatureContext me, const ref Spawned e) { mode = cast(ubyte) me.askDungeon(raidMode); }

        void on(ref CreatureContext me, const ref EnteredCombat e) { startAttacks(); }

        private void startAttacks()
        {
            steps.after(Step.primary, 10.seconds);
            steps.after(Step.secondary, 12.seconds);
            steps.after(Step.buff, 17.seconds);
            static if (!isFanatic)
                steps.after(Step.fever, 14.seconds);
        }

        void on(ref CreatureContext me, const ref SpellHit e)
        {
            if (e.caster != me.owner || me.entryOf(me.self) != (isFanatic ? fanatics : adherents)[mode])
                return;
            if (e.spell == martyrOrder)
            {
                enemy = me.victim;
                me.interrupt();
                if (me.castSelf(isFanatic ? fanaticMartyrdom : adherentMartyrdom) == ActionResult.ok)
                {
                    me.melee(on: false);
                    me.combatMovement(on: false);
                    steps.clear();
                }
            }
            else if (e.spell == (isFanatic ? transformOrder : empowerOrder))
            {
                me.interrupt();
                me.castSelf(isFanatic ? transform : empower);
            }
        }

        void on(ref CreatureContext me, const ref CreatureCastFinished e)
        {
            if (e.spell == transform || e.spell == empower)
            {
                me.changeEntry((isFanatic ? deformedFanatics : empoweredAdherents)[mode]);
                me.castSelf(fullHeal, triggered: true);
            }
            else if (e.spell == fanaticMartyrdom || e.spell == adherentMartyrdom
                || (e.spell >= 72_495 && e.spell <= 72_500))
                steps.after(Step.collapse, 2.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.primary:
                const spell = isFanatic ? 70_659u : me.entryOf(me.self) == empoweredAdherents[mode] ? 70_906u : 70_594u;
                steps.after(step, me.castSpell(spell, me.victim) == ActionResult.ok ? 17.seconds : retry);
                break;
            case Step.secondary:
                const spell = isFanatic ? 70_670u : 71_237u;
                steps.after(step, me.castSpell(spell, me.victim) == ActionResult.ok ? 14.seconds : retry);
                break;
            case Step.buff:
                steps.after(step, me.castSelf(isFanatic ? 70_674 : 70_768) == ActionResult.ok ? 25.seconds : retry);
                break;
            case Step.fever:
                steps.after(step, me.castSpell(67_767, me.victim) == ActionResult.ok ? 12.seconds : retry);
                break;
            case Step.collapse:
                me.changeEntry((isFanatic ? reanimatedFanatics : reanimatedAdherents)[mode]);
                me.castSelf(clearDebuffs, triggered: true);
                me.castSelf(fullHeal, triggered: true);
                me.castSelf(feignDeath, triggered: true);
                me.unitFlags(unselectable);
                steps.after(Step.rise, 6.seconds);
                break;
            case Step.rise:
                me.removeAura(me.self, feignDeath);
                me.unitFlags(unselectable, set: false);
                me.castSelf(isFanatic ? 71_235 : 71_234, triggered: true);
                me.melee(on: true);
                me.combatMovement(on: true);
                if (enemy)
                    me.attack(enemy);
                me.zoneCombat();
                me.signal(me.owner, awakened);
                startAttacks();
                break;
            }
        }

        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }

    @creature("npc_wrath_vengeful_shade")
    struct VengefulShade
    {
        enum Step : ubyte { pursue }
        Schedule!Step steps;
        EntityRef target;
        uint duration;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.melee(on: false);
            me.combatMovement(on: false);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == shadeTarget && e.from == me.owner)
            {
                target = EntityRef(cast(uint) e.value);
                steps.every(Step.pursue, 2.seconds, 300.msecs);
            }
        }

        void on(ref CreatureContext me, Step step)
        {
            if (++duration >= 24 || !me.healthOf(target)
                || me.askDungeon(deathwhisperState) != EncounterState.inProgress)
            {
                me.despawn();
                return;
            }
            if (me.location.distanceSq2d(where(me, target)) <= 9)
            {
                static immutable uint[4] blast = [71_544, 72_010, 72_011, 72_012];
                const mode = me.askDungeon(raidMode);
                me.castSpell(blast[mode], target, triggered: true);
                me.despawn(500);
                steps.clear();
                return;
            }
            if (duration == 1)
                me.follow(target, 0.5f, 0);
        }
    }
}
