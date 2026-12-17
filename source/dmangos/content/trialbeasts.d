/// Gormok, the two jormungars, and Icehowl in the Argent Coliseum.
module dmangos.content.trialbeasts;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;
import core.time : Duration;

static if (isWotlk)
{
    import dmangos.content.trialofcrusader : trialMode, trialState;

    private enum uint acidmaw = 35_144, dreadscale = 34_799, snobold = 34_800, firePatch = 34_854, pool = 35_176;
    private enum uint impale = 66_331, stomp = 66_330, anger = 66_636, snobolled = 66_406, bomb = 66_313;
    private enum uint paralysis = 66_830, toxin = 66_823, bile = 66_869;
    private enum uint[4] toxins = [toxin, 67_618, 67_619, 67_620];
    private enum uint submerge = 66_845, emerge = 66_947, sweep = 66_794;
    private enum Tag otherWormDied = tag!"trial.other_worm_died", rideRaider = tag!"trial.snobold_ride";
    private immutable Location arena = Location(563.67f, 139.57f, 393.84f, 4.71f);

    private uint spellFor(ref CreatureContext me, const uint[4] ids)
    {
        return ids[me.askDungeon(trialMode) & 3];
    }

    immutable SpellRule[] spellRules = [
        SpellRule(66_318, pulsesOnCreature: true), SpellRule(66_882, pulsesOnCreature: true),
        SpellRule(66_818, pulsesOnCreature: true), SpellRule(66_821, pulsesOnCreature: true),
        SpellRule(bile, pulsesOnCreature: true), SpellRule(snobolled, explicitTargetEffects: 0b111),
    ];

    @creature("boss_wrath_gormok_the_impaler")
    struct Gormok
    {
        enum Step : ubyte { impale, stomp, throwVassal }
        Schedule!Step steps;
        EntityRef[] vassals;
        ulong[] riders;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            steps.every(Step.impale, 8.seconds, 10.seconds);
            steps.every(Step.stomp, 14.seconds, 22.seconds);
            steps.every(Step.throwVassal, 15.seconds, 20.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.impale: me.castSpell(spellFor(me, [impale, 67_477, 67_478, 67_479])); break;
            case Step.stomp: me.castSelf(spellFor(me, [stomp, 67_647, 67_648, 67_649])); break;
            case Step.throwVassal: throwVassal(me); break;
            }
        }

        private void throwVassal(ref CreatureContext me)
        {
            import std.algorithm.searching : canFind;

            EntityRef[25] nearby, eligible;
            size_t count;
            foreach (player; nearby[0 .. me.playersNear(75, nearby[])])
                if (!riders.canFind(player.guid))
                    eligible[count++] = player;
            if (!count)
                return;
            const target = eligible[me.random(cast(uint)count)];
            Location at;
            if (me.locationOf(target, at))
                if (const rider = me.summon(snobold, at))
                {
                    vassals ~= rider;
                    riders ~= target.guid;
                    me.signal(rider, rideRaider, cast(int)target.guid);
                    me.say(-3_900_006); // "My slaves! Destroy the enemy!"
                    me.castSelf(anger, triggered: true);
                }
            const limit = (me.askDungeon(trialMode) & 1) ? 5 : 4;
            if (vassals.length >= limit)
                steps.cancel(Step.throwVassal);
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            steps.clear();
            foreach (vassal; vassals)
                me.despawn(vassal);
            vassals = null;
            riders = null;
        }
    }

    @creature("npc_wrath_snobold_vassal")
    struct Vassal
    {
        enum Step : ubyte { strike, stun, fire, follow }
        Schedule!Step steps;
        EntityRef rider;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.unitFlags(UnitFlag.uninteractible | UnitFlag.immuneToPlayer, set: false);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != rideRaider || e.from.entry != 34_796)
                return;
            rider = EntityRef(cast(uint)e.value);
            me.castSpell(snobolled, rider, triggered: true);
            steps.every(Step.follow, 1.seconds);
            steps.every(Step.strike, 3.seconds);
            steps.every(Step.stun, 8.seconds);
            steps.every(Step.fire, 5.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (!me.alive(rider) || me.askDungeon(trialState) != EncounterState.inProgress)
            {
                me.removeAura(rider, snobolled);
                me.despawn(1);
                return;
            }
            final switch (step)
            {
            case Step.follow:
                Location at;
                if (me.locationOf(rider, at) && me.distanceTo(rider) > 2)
                    me.moveNow(at, 1);
                break;
            case Step.strike: me.castSpell(66_408, rider, triggered: true); break;
            case Step.stun: me.castSpell(66_407, rider, triggered: true); break;
            case Step.fire:
                EntityRef[25] nearby;
                throwBomb(me);
                break;
            }
        }

        private void throwBomb(ref CreatureContext me)
        {
            EntityRef[25] nearby;
            const count = me.playersNear(55, nearby[]);
            if (!count)
                return;
            const target = nearby[me.random(cast(uint)count)];
            Location at;
            if (me.locationOf(target, at))
            {
                me.castSpell(bomb, target, triggered: true);
                me.summon(firePatch, at, 20_000);
            }
        }

        void on(ref CreatureContext me, const ref Died e) { me.removeAura(rider, snobolled); }
        void on(ref CreatureContext me, const ref Unsummoned e) { me.removeAura(rider, snobolled); }
    }

    @creature("boss_wrath_fire_bomb")
    struct FireBomb
    {
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.castSelf(66_318, triggered: true);
        }
    }

    private mixin template Jormungar(uint entry)
    {
        enum acid = entry == acidmaw;
        enum Step : ubyte { bite, breath, spit, spray, sweep, pool, swap, emerge }
        Schedule!Step steps;
        bool mobile = !acid, submerged, alone;
        EntityRef[] hazards;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.combatMovement(on: mobile);
            me.melee(on: mobile);
        }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            attackPattern(me);
            steps.every(Step.swap, 45.seconds);
        }

        private void attackPattern(ref CreatureContext me)
        {
            if (mobile)
            {
                steps.every(Step.bite, 8.seconds, 16.seconds);
                steps.every(Step.breath, 12.seconds, 20.seconds);
                steps.every(Step.pool, 14.seconds, 15.seconds);
            }
            else
            {
                steps.every(Step.spit, 2.seconds, 2500.msecs); // in place of its blows
                steps.every(Step.spray, 10.seconds, 15.seconds);
                steps.every(Step.sweep, 14.seconds, 17.seconds);
            }
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.bite:
                const target = me.victim;
                if (target)
                {
                    me.castSpell(spellFor(me, acid ? [66_824, 67_612, 67_613, 67_614]
                        : [66_879, 67_624, 67_625, 67_626]), target);
                    me.castSpell(acid ? toxin : bile, target, triggered: true);
                }
                break;
            case Step.breath: me.castSelf(acid ? 66_818 : 66_821); break;
            case Step.spit:
                if (me.victim && !me.casting)
                    me.castSpell(acid ? 66_880 : 66_796, me.victim);
                break;
            case Step.spray:
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                {
                    me.castSpell(acid ? 66_901 : 66_902, target);
                    me.castSpell(acid ? toxin : bile, target, triggered: true);
                }
                break;
            case Step.sweep: me.castSelf(spellFor(me, [sweep, 67_644, 67_645, 67_646])); break;
            case Step.pool:
                if (const patch = me.summon(pool, me.location, 35_000))
                    hazards ~= patch;
                break;
            case Step.swap:
                if (!alone)
                    swap(me);
                break;
            case Step.emerge:
                submerged = false;
                mobile = !mobile;
                me.removeAura(me.self, submerge);
                me.castSelf(emerge, triggered: true);
                me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.uninteractible, set: false);
                me.combatMovement(on: mobile);
                me.melee(on: mobile);
                if (me.victim && mobile)
                    me.attack(me.victim);
                attackPattern(me);
                break;
            }
        }

        private void swap(ref CreatureContext me)
        {
            submerged = true;
            foreach (step; [Step.bite, Step.breath, Step.spit, Step.spray, Step.sweep, Step.pool])
                steps.cancel(step);
            me.combatMovement(on: false);
            me.melee(on: false);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.uninteractible);
            me.castSelf(submerge, triggered: true);
            Location at = arena;
            at.x += cast(int)me.random(33) - 16;
            at.y += cast(int)me.random(33) - 16;
            me.teleport(at);
            steps.after(Step.emerge, 5.seconds);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == otherWormDied && e.from.entry == (acid ? dreadscale : acidmaw))
            {
                alone = true;
                me.sayText(36_147); // "Upon seeing its companion perish, %s becomes enraged!"
                me.castSelf(68_335, triggered: true);
                if (submerged)
                    steps.after(Step.emerge, 1.msecs);
            }
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            if (const other = me.creatureNearby(acid ? dreadscale : acidmaw, 125))
                me.signal(other, otherWormDied);
        }
        void on(ref CreatureContext me, const ref Unsummoned e)
        {
            foreach (hazard; hazards)
                me.despawn(hazard);
        }
    }

    @creature("boss_wrath_acidmaw")
    struct Acidmaw { mixin Jormungar!35_144; }
    @creature("boss_wrath_dreadscale")
    struct Dreadscale { mixin Jormungar!34_799; }

    @creature("npc_wrath_slime_pool")
    struct SlimePool
    {
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.castSelf(66_882, triggered: true);
        }
    }

    @spell("spell_trial_paralytic_toxin")
    @spellIds(toxins[0], toxins[1], toxins[2], toxins[3])
    struct ParalyticToxin
    {
        void on(ref SpellContext s, const ref AuraTicked e)
        {
            // Each tick slows by a tenth more; when nothing is left of the victim's speed it is paralysed.
            if (e.effect != 1)
                return;
            enum int bySpell = 10, perTick = 10, all = 100;
            const grown = s.auraValue(e.target, s.spellId) + perTick; // (another bite leaves him no faster)
            const slow = bySpell + grown < all ? bySpell + grown : all;
            s.setAuraValue(e.target, s.spellId, grown);
            s.setAuraAmount(e.target, s.spellId, 0, -slow);
            if (slow == all && !s.hasAura(e.target, paralysis))
                s.castSpell(e.target, paralysis, e.target);
        }

        /// "You have been infected with a Paralytic Toxin! ..."
        void on(ref SpellContext s, const ref AuraApplied e) { s.sayBroadcast(e.caster, 36_323, e.target); }

        /// The paralysis has no time of its own: it goes with the toxin.
        void on(ref SpellContext s, const ref AuraEnded e) { s.removeAura(e.target, paralysis); }
    }

    @spell("spell_trial_burning_bile")
    @spellIds(bile)
    struct BurningBile
    {
        void on(ref SpellContext s, const ref AuraTicked e)
        {
            EntityRef[25] nearby;
            foreach (player; nearby[0 .. s.playersNear(e.target, 10, nearby[])])
            {
                foreach (poison; toxins)
                    s.removeAura(player, poison);
                s.removeAura(player, paralysis);
            }
        }
    }

    @creature("boss_wrath_icehowl")
    struct Icehowl
    {
        enum Step : ubyte { butt, breath, whirl, crash, mark, roar, charge, trample, impact, recover }
        Schedule!Step steps;
        Location wall;       // where his charge ends
        bool charging, trampled;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            scheduleNormal(35.seconds);
        }

        private void scheduleNormal(Duration untilCrash)
        {
            steps.every(Step.butt, 8500.msecs, 15_500.msecs);
            steps.every(Step.breath, 16.seconds, 20.seconds);
            steps.every(Step.whirl, 16.seconds, 16.seconds);
            steps.after(Step.crash, untilCrash);
        }

        /// Through the place the marked raider stood at when he glared, and on to the arena's wall.
        private void aim(ref CreatureContext me)
        {
            import std.math : atan2, cos, sin;

            const target = me.selectTarget(Pick.random, PickFilter.player);
            Location at;
            if (!target || !me.locationOf(target, at))
            {
                at = arena;
                at.x += 1;
            }
            const angle = atan2(at.y - arena.y, at.x - arena.x);
            const reach = angle > 1 && angle < 2 ? 46 : 50; // (the main gate is nearer)
            wall = arena;
            wall.x += reach * cos(angle);
            wall.y += reach * sin(angle);
            wall.z += 1;
            if (target)
            {
                me.sayText(35_675, target); // "%s glares at $n and lets out a bellowing roar!"
                me.face(target);
            }
        }

        /// Whoever stands in the way of the charge is trampled.
        private void sweepPath(ref CreatureContext me)
        {
            EntityRef[25] struck;
            if (trampled || !me.playersNear(10, struck[]))
                return;
            trampled = true;
            me.castSelf(66_734, triggered: true);
        }

        private void impact(ref CreatureContext me)
        {
            if (!charging)
                return;
            sweepPath(me);
            charging = false;
            steps.cancel(Step.trample);
            steps.cancel(Step.impact);
            if (trampled)
            {
                me.sayText(35_318); // "Trampling combatants underfoot, %s goes into a frothing rage!"
                me.castSelf(spellFor(me, [66_759, 67_657, 67_658, 67_659]), triggered: true);
                steps.after(Step.recover, 1.seconds);
            }
            else
            {
                me.sayText(35_317); // "%s crashes into the Coliseum wall and is stunned!"
                me.castSelf(66_758, triggered: true);
                steps.after(Step.recover, 15.seconds);
            }
        }

        void on(ref CreatureContext me, const ref MovementDone e)
        {
            if (e.point == 2)
                impact(me);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.butt: me.castSpell(spellFor(me, [66_770, 67_654, 67_655, 67_656])); break;
            case Step.breath:
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(spellFor(me, [66_689, 67_650, 67_651, 67_652]), target);
                break;
            case Step.whirl: me.castSelf(67_345); break;
            case Step.crash:
                steps.clear();
                me.combatMovement(on: false);
                me.melee(on: false);
                me.teleport(arena);
                me.castSelf(spellFor(me, [66_683, 67_660, 67_661, 67_662]), triggered: true);
                steps.after(Step.mark, 3900.msecs);
                break;
            case Step.mark:
                aim(me);
                steps.after(Step.roar, 1800.msecs);
                break;
            case Step.roar:
                me.emote(15);
                steps.after(Step.charge, 3.seconds);
                break;
            case Step.charge:
                charging = true;
                trampled = false;
                me.moveNow(wall, 2);
                steps.every(Step.trample, 100.msecs);
                steps.after(Step.impact, 8.seconds); // (should he not get there)
                break;
            case Step.trample: sweepPath(me); break;
            case Step.impact: impact(me); break;
            case Step.recover:
                me.combatMovement(on: true);
                me.melee(on: true);
                scheduleNormal(45.seconds);
                break;
            }
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            steps.clear();
            charging = trampled = false;
        }
    }
}
