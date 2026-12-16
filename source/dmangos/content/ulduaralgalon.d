/// Algalon's planetarium and the two sides of his black holes.
module dmangos.content.ulduaralgalon;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.ulduar : raidMode;

    package enum uint algalonEntry = 32_871;
    package enum Tag algalonState = tag!"ulduar.algalon", planetariumOpened = tag!"ulduar.algalon_opened";
    package enum Tag planetariumTime = tag!"ulduar.algalon_time";
    package immutable Location planetarium = Location(1632.668f, -302.7656f, 417.3211f, 1.530165f);
    package enum Tag unlockPlanetarium = tag!"ulduar.algalon_unlock";
    package enum Tag despawnObserver = tag!"ulduar.algalon_expired";
    private enum uint blackHole = 32_953, star = 32_955, constellation = 33_052, darkMatter = 34_097;
    private enum uint smashMarker = 33_104, phasePunch = 64_412, shifted = 64_417, hiding = 62_168;
    private enum uint ascend = 64_487, blackHoleVisual = 64_135;
    private enum uint normalKey = 45_796, heroicKey = 45_798, heroicConsole = 194_752;
    private enum uint[2] quantum = [64_395, 64_592], bang = [64_443, 64_584];
    private enum uint[2] smash = [62_311, 64_596], starExplosion = [64_122, 65_108];

    immutable SpellRule[] spellRules = [
        SpellRule(bang[0], pulsesOnCreature: true, effectChances: [100, 0, 0]),
        SpellRule(bang[1], pulsesOnCreature: true, effectChances: [100, 0, 0]),
        SpellRule(ascend, pulsesOnCreature: true), SpellRule(phasePunch, explicitTargetEffects: 0b11),
        SpellRule(hiding, explicitTargetEffects: 0b11), SpellRule(shifted, explicitTargetEffects: 0b11),
        SpellRule(smash[0], pulsesOnCreature: true, effectRadius: [25, 25, 0]),
        SpellRule(smash[1], pulsesOnCreature: true, effectRadius: [25, 25, 0]),
        SpellRule(starExplosion[0], pulsesOnCreature: true), SpellRule(starExplosion[1], pulsesOnCreature: true),
    ];

    @creature("boss_wrath_algalon_the_observer")
    struct Algalon
    {
        enum Step : ubyte { strike, punch, stars, constellation, smash, bang, matter, fury, victory, leave }
        Schedule!Step steps;
        EntityRef[] stars, actors;
        ubyte mode;
        bool latePhase, finished;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.deathPrevention(on: true);
            me.setFaction(Faction.hostile);
            me.unitFlags(UnitFlag.uninteractible | UnitFlag.immuneToPlayer, set: false);
        }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            if (finished || me.askDungeon(planetariumTime) <= 0)
            {
                me.evade();
                return;
            }
            mode = cast(ubyte)(me.askDungeon(raidMode) & 1);
            me.signalDungeon(algalonState, EncounterState.inProgress);
            me.zoneCombat();
            steps.every(Step.strike, 4.seconds, 7.seconds);
            steps.every(Step.punch, 15.seconds);
            steps.every(Step.stars, 14.seconds, 60.seconds);
            steps.every(Step.constellation, 24.seconds, 45.seconds);
            steps.every(Step.smash, 26.seconds);
            steps.every(Step.bang, 90.seconds);
            steps.after(Step.fury, 360.seconds);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == despawnObserver && !finished)
            {
                me.castSelf(ascend, triggered: true);
                clearSky(me);
                me.despawn(1000);
            }
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (finished || !me.inCombat)
                return;
            if (e.after <= 2)
            {
                finished = true;
                steps.clear();
                steps.after(Step.victory, 1.msecs);
            }
            else if (!latePhase && e.after <= 20)
            {
                latePhase = true;
                steps.cancel(Step.stars);
                steps.cancel(Step.constellation);
                foreach (starRef; stars)
                    me.despawn(starRef);
                stars = null;
                spawnRing(me, blackHole, 4, 17);
                steps.every(Step.matter, 6.seconds, 30.seconds);
            }
        }

        private void spawnRing(ref CreatureContext me, uint entry, uint count, float radius)
        {
            import std.math : cos, sin;

            foreach (i; 0 .. count)
            {
                Location at = planetarium;
                const angle = 6.283185f * i / count;
                at.x += radius * cos(angle);
                at.y += radius * sin(angle);
                if (entry == constellation)
                    at.z += 10;
                if (const add = me.summon(entry, at))
                {
                    if (entry == star)
                        stars ~= add;
                    else
                        actors ~= add;
                    if (entry == constellation || entry == darkMatter)
                        if (const player = me.selectTarget(Pick.random, PickFilter.player))
                            me.attack(add, player);
                }
            }
        }

        private void callSmash(ref CreatureContext me)
        {
            EntityRef[25] targets;
            auto count = me.playersNear(75, targets[]);
            foreach (i; 0 .. (mode ? 3 : 1))
            {
                if (!count)
                    break;
                const index = me.random(cast(uint)count);
                Location at;
                if (me.locationOf(targets[index], at))
                    if (const marker = me.summon(smashMarker, at, 8000))
                        actors ~= marker;
                targets[index] = targets[--count];
            }
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.strike: me.castSpell(quantum[mode]); break;
            case Step.punch: me.castSpell(phasePunch); break;
            case Step.stars: spawnRing(me, star, 4, 18); break;
            case Step.constellation: spawnRing(me, constellation, 3, 25); break;
            case Step.smash: callSmash(me); break;
            case Step.bang: me.castSelf(bang[mode]); break;
            case Step.matter: spawnRing(me, darkMatter, 4, 17); break;
            case Step.fury: me.castSelf(ascend, triggered: true); break;
            case Step.victory:
                clearSky(me);
                me.signalDungeon(algalonState, EncounterState.done);
                me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
                me.evade();
                steps.after(Step.leave, 15.seconds);
                break;
            case Step.leave: me.despawn(); break;
            }
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            if (!finished)
            {
                clearSky(me);
                latePhase = false;
                me.signalDungeon(algalonState, EncounterState.notStarted);
            }
        }

        private void clearSky(ref CreatureContext me)
        {
            steps.clear();
            foreach (starRef; stars)
                me.despawn(starRef);
            foreach (actor; actors)
                me.despawn(actor);
            stars = actors = null;
            EntityRef[25] near;
            foreach (player; near[0 .. me.playersNear(120, near[])])
                foreach (aura; [phasePunch, shifted, hiding])
                    me.removeAura(player, aura);
        }
    }

    @creature("npc_wrath_collapsing_star")
    struct CollapsingStar
    {
        enum Step : ubyte { fade }
        Schedule!Step steps;
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            steps.every(Step.fade, 1.seconds);
        }
        void on(ref CreatureContext me, Step step)
        {
            const health = me.healthPercent;
            if (health <= 1)
                me.die();
            else
                me.setHealthPercent(health - 1);
        }
        void on(ref CreatureContext me, const ref Died e)
        {
            const mode = me.askDungeon(raidMode) & 1;
            me.castSelf(starExplosion[mode], triggered: true);
            me.summon(blackHole, me.location, 120_000);
        }
    }

    @creature("npc_wrath_black_hole")
    struct BlackHole
    {
        enum Step : ubyte { circle }
        Schedule!Step steps;
        EntityRef[] sheltered;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.castSelf(blackHoleVisual, triggered: true);
            steps.every(Step.circle, 400.msecs);
        }
        void on(ref CreatureContext me, Step step)
        {
            if (me.askDungeon(algalonState) != EncounterState.inProgress)
            {
                releasePlayers(me, []);
                me.despawn(1);
                return;
            }
            if (const nearby = me.creatureNearby(constellation, 5))
            {
                releasePlayers(me, []);
                me.despawn(nearby);
                me.despawn(1);
                return;
            }
            EntityRef[25] near;
            const count = me.playersNear(5, near[]);
            const inside = near[0 .. count];
            releasePlayers(me, inside);
            foreach (player; inside)
                if (!me.hasAura(player, hiding))
                    me.castAs(player, hiding, player, triggered: true);
            sheltered = inside.dup;
        }

        void on(ref CreatureContext me, const ref Unsummoned e) { releasePlayers(me, []); }

        private void releasePlayers(ref CreatureContext me, const(EntityRef)[] staying)
        {
            import std.algorithm.searching : canFind;

            EntityRef[16] holes;
            const nearby = holes[0 .. me.creaturesNearby(blackHole, 15, holes[])];
            foreach (player; sheltered)
                if (!staying.canFind(player) && !anotherHole(me, player, nearby))
                    me.removeAura(player, hiding);
        }

        private bool anotherHole(ref CreatureContext me, EntityRef player, const(EntityRef)[] holes)
        {
            Location at;
            if (!me.locationOf(player, at))
                return false;
            foreach (hole; holes)
            {
                Location opening;
                if (hole != me.self && me.locationOf(hole, opening) && opening.distanceSq(at) <= 25)
                    return true;
            }
            return false;
        }
    }

    @creature("npc_wrath_living_constellation")
    struct Constellation
    {
        enum Step : ubyte { barrage }
        Schedule!Step steps;
        void on(ref CreatureContext me, const ref Spawned e) { me.flying(on: true); }
        void on(ref CreatureContext me, const ref EnteredCombat e) { steps.every(Step.barrage, 3.seconds, 4.seconds); }
        void on(ref CreatureContext me, Step step) { me.castSpell(65_799); }
        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }

    @creature("npc_wrath_algalon_cosmic_smash")
    struct CosmicSmash
    {
        enum Step : ubyte { collide }
        Schedule!Step steps;
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.castSelf(62_300, triggered: true);
            steps.after(Step.collide, 4.seconds);
        }
        void on(ref CreatureContext me, Step step)
        {
            me.castSelf(smash[me.askDungeon(raidMode) & 1], triggered: true);
            me.despawn(1000);
        }
    }

    @spell("spell_ulduar_phase_punch")
    @spellIds(phasePunch)
    struct PhasePunch
    {
        void on(ref SpellContext s, const ref AuraStacked e)
        {
            if (e.stacks == 5 && e.target.isPlayer)
            {
                s.removeAura(e.target, phasePunch);
                s.castSpell(e.target, shifted, e.target);
            }
        }
    }

    @spell("spell_ulduar_big_bang")
    @spellIds(bang[0], bang[1])
    struct BigBang
    {
        void on(ref SpellContext s, const ref TargetChecked e)
        {
            if (s.hasAura(e.target, hiding) || s.hasAura(e.target, shifted))
                s.exclude();
        }
    }

    @gameObject("go_wrath_celestial_planetarium_access")
    struct PlanetariumAccess
    {
        void on(ref GameObjectContext go, const ref ObjectUsed e)
        {
            go.consume();
            if (go.askDungeon(planetariumOpened))
                return;
            if (go.hasItem(e.player, heroicKey) || (go.self.entry != heroicConsole && go.hasItem(e.player, normalKey)))
                go.signalDungeon(unlockPlanetarium);
        }
    }

    @spell("spell_ulduar_cosmic_smash")
    @spellIds(smash[0], smash[1])
    struct SmashDamage
    {
        void on(ref SpellContext s, const ref EffectDamage e)
        {
            if (e.effect != 0)
                return;
            const distanceSq = s.location(e.caster).distanceSq(s.location(e.target));
            const share = 8.0f / (8.0f + distanceSq * 0.1f);
            s.setAmount(cast(int)(e.value * share));
        }
    }
}
