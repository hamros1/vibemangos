/// The Frozen Throne hazards and the Val'kyr's player-carrying vehicle.
module dmangos.content.icecrownthroneadds;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.icecrownfeats : CitadelFeat;
    import dmangos.content.raidfeats : featMark;
    import dmangos.content.icecrown : raidMode;

    package enum Tag assigned = tag!"icecrown.throne_add_target";
    package enum uint carried = 68_985;
    private enum Tag growDefile = tag!"icecrown.grow_defile", markVictim = tag!"icecrown.throne_contact";
    private enum uint trapReady = 73_525, trapWarning = 73_530;
    private enum uint trapSearch = 74_282, trapBlast = 73_529, spiritBlast = 70_503;
    private enum uint[4] defileVisual = [72_756, 74_162, 74_163, 74_164];
    private enum uint[4] defileDamage = [72_754, 73_708, 73_709, 73_710];
    private enum uint[4] iceBurst = [69_108, 73_773, 73_774, 73_775];
    private immutable Location platform = Location(503.62f, -2124.66f, 840.94f);

    // Defile's damage records omit a radius. The script filters this maximum area to the current growth.
    private enum float maxDefileRadius = 36;
    immutable SpellRule[] spellRules = [
        SpellRule(trapReady, pulsesOnCreature: true), SpellRule(trapSearch, effectRadius: [5, 0, 0]),
        SpellRule(defileDamage[0], effectRadius: [maxDefileRadius, maxDefileRadius, 0]),
        SpellRule(defileDamage[1], effectRadius: [maxDefileRadius, maxDefileRadius, 0]),
        SpellRule(defileDamage[2], effectRadius: [maxDefileRadius, maxDefileRadius, 0]),
        SpellRule(defileDamage[3], effectRadius: [maxDefileRadius, maxDefileRadius, 0]),
    ];

    @creature("npc_wrath_frozen_throne_defile")
    struct Defile
    {
        enum Step : ubyte { pulse }
        Schedule!Step steps;
        private ubyte growth, mode;
        private uint hits;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.unitFlags(UnitFlag.notAttackable | UnitFlag.uninteractible);
            mode = cast(ubyte) me.askDungeon(raidMode);
            me.castSelf(defileVisual[mode], triggered: true);
            steps.every(Step.pulse, 1.seconds);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == growDefile)
                ++hits;
        }

        void on(ref CreatureContext me, Step step)
        {
            hits = 0;
            me.castSelf(defileDamage[mode], triggered: true);
            while (hits && growth < 20)
            {
                --hits;
                ++growth;
                me.castSelf(defileVisual[mode], triggered: true);
            }
        }
    }

    @spell("spell_icecrown_defile_contact")
    @spellIds(defileDamage[0], defileDamage[1], defileDamage[2], defileDamage[3])
    struct DefileContact
    {
        void on(ref SpellContext s, const ref TargetChecked e)
        {
            uint growth;
            foreach (i, spell; defileDamage)
                if (s.spellId == spell)
                    growth = s.auraStacks(e.caster, defileVisual[i]);
            const reach = 6.0f + 1.5f * (growth ? growth - 1 : 0);
            if (!e.target.isPlayer || s.location(e.caster).distanceSq(s.location(e.target)) > reach * reach)
                s.exclude();
        }

        void on(ref SpellContext s, const ref EffectDamage e)
        {
            if (e.target.isPlayer && e.value > 0)
                s.signal(e.caster, growDefile);
        }
    }

    @creature("npc_wrath_frozen_throne_shadow_trap")
    struct ShadowTrap
    {
        enum Step : ubyte { arm }
        Schedule!Step steps;
        bool exploded;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.unitFlags(UnitFlag.notAttackable | UnitFlag.uninteractible);
            me.castSelf(trapWarning, triggered: true);
            steps.after(Step.arm, 5.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            me.removeAura(me.self, trapWarning);
            me.castSelf(trapReady, triggered: true);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != markVictim || exploded)
                return;
            exploded = true;
            me.removeAura(me.self, trapReady);
            me.castSelf(trapBlast, triggered: true);
            me.despawn(800);
        }
    }

    @spell("spell_icecrown_throne_shadow_trap_contact")
    @spellIds(trapSearch)
    struct TrapContact
    {
        void on(ref SpellContext s, const ref TargetChecked e)
        {
            if (!e.target.isPlayer)
                s.exclude();
            s.keepAtMost(1);
        }

        void on(ref SpellContext s, const ref EffectHit e)
        {
            if (e.target.isPlayer)
                s.signal(e.caster, markVictim);
        }
    }

    @creature("npc_wrath_frozen_throne_ice_sphere")
    struct IceSphere
    {
        enum Step : ubyte { seek }
        Schedule!Step steps;
        EntityRef prey;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.melee(on: false);
            me.castSelf(69_090, triggered: true);
            steps.every(Step.seek, 1.seconds, 300.msecs);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (!me.alive(prey))
            {
                EntityRef[25] nearby;
                const count = me.playersNear(75, nearby[]);
                if (!count)
                {
                    me.despawn(1);
                    return;
                }
                prey = nearby[me.random(cast(uint) count)];
                me.castSpell(69_091, prey, triggered: true);
                me.follow(prey, 0.1f, 0);
            }
            if (me.distanceTo(prey) <= 3)
            {
                const mode = me.askDungeon(raidMode);
                me.castSelf(iceBurst[mode], triggered: true);
                me.despawn(100);
            }
        }
    }

    @creature("boss_wrath_raging_spirit")
    struct RagingSpirit
    {
        enum Step : ubyte { shriek }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != assigned || !e.value)
                return;
            const original = EntityRef(cast(uint) e.value);
            me.castAs(original, 69_198, me.self, triggered: true);
            me.attack(original);
        }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            steps.every(Step.shriek, 3.seconds, 11.seconds);
        }

        void on(ref CreatureContext me, Step step) { me.castSelf(69_242); }
        void on(ref CreatureContext me, const ref Reset e) { me.despawn(1); }
    }

    @creature("npc_wrath_frozen_throne_vile_spirit")
    struct VileSpirit
    {
        enum Step : ubyte { ready, seek }
        Schedule!Step steps;
        EntityRef prey;
        bool exploding;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.melee(on: false);
            me.flying(on: true);
            steps.after(Step.ready, me.self.entry == 39_190 ? 3.seconds : 30.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (exploding)
                return;
            if (step == Step.ready || !me.alive(prey))
            {
                EntityRef[25] nearby;
                const count = me.playersNear(100, nearby[]);
                if (!count)
                {
                    me.despawn(1);
                    return;
                }
                prey = nearby[me.random(cast(uint) count)];
                me.follow(prey, 0.1f, 0);
            }
            if (me.distanceTo(prey) <= 5)
            {
                exploding = true;
                me.castSelf(spiritBlast, triggered: true);
                if (me.self.entry != 39_190) // (a Wicked Spirit, inside Frostmourne)
                    me.signalDungeon(featMark, CitadelFeat.spiritBurst);
                me.despawn(500);
            }
            else
                steps.after(Step.seek, 350.msecs);
        }
    }

    @creature("boss_wrath_val_kyr_shadowguard")
    struct ValKyr
    {
        enum Step : ubyte { grab, siphon }
        private enum uint siphon = 73_488, siphonHeal = 73_489, transformed = 73_501;
        Schedule!Step steps;
        EntityRef prey;
        bool boarding, freed;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.melee(on: false);
            me.flying(on: true);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != assigned || prey)
                return;
            prey = EntityRef(cast(uint) e.value);
            me.follow(prey, 0.3f, 0);
            steps.after(Step.grab, 300.msecs);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.grab)
                grab(me);
            else if (me.alive(prey))
            {
                me.castSpell(siphon, prey, triggered: true);
                me.castSelf(siphonHeal, triggered: true);
                steps.after(step, 3.seconds);
            }
        }

        private void grab(ref CreatureContext me)
        {
            import std.math : atan2, cos, sin;

            if (!me.alive(prey))
            {
                me.despawn(1);
                return;
            }
            if (me.distanceTo(prey) > 3 || me.castAs(prey, carried, me.self, triggered: true) != ActionResult.ok)
            {
                steps.after(Step.grab, 300.msecs);
                return;
            }
            boarding = true;
            me.follow(EntityRef.init);
            Location rim = platform;
            const here = me.location;
            const angle = atan2(here.y - platform.y, here.x - platform.x);
            rim.x += 47 * cos(angle);
            rim.y += 47 * sin(angle);
            rim.z += 4;
            me.moveNow(rim, 1);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (boarding && !freed && (me.askDungeon(raidMode) & 2) && e.crossed(50))
            {
                release(me);
                me.castSelf(transformed, triggered: true);
                Location over = platform;
                over.z += 26;
                me.moveNow(over, 2);
                steps.after(Step.siphon, 1.seconds);
            }
        }

        void on(ref CreatureContext me, const ref MovementDone e)
        {
            if (e.point == 1 && !freed)
            {
                release(me);
                me.despawn(1);
            }
        }

        private void release(ref CreatureContext me)
        {
            freed = true;
            me.removeAura(me.self, carried);
            me.removeAura(prey, carried);
        }

        void on(ref CreatureContext me, const ref Died e) { release(me); }
        void on(ref CreatureContext me, const ref Unsummoned e) { release(me); }
    }
}
