/// The six imprisoned bosses and the dragon who leads the assault.
module dmangos.content.violethold_fights;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.northrend_feats : featHolds, featLost;
    import dmangos.content.violethold : erekem, guard, resetPrisoner;

    private enum uint globule = 29_321, sphere = 29_271, sentry = 29_364, bubble = 54_306, drained = 59_820;
    private enum Tag guardFell = tag!"violet_hold.erekem_guard_fell";
    private enum uint opticLink = 54_396, voidShift = 54_361, voidPhase = 54_343;
    immutable SpellRule[] spellRules = [SpellRule(54_379, areaSeenFromCenter: true),
        SpellRule(58_693, areaSeenFromCenter: true), SpellRule(58_694, areaSeenFromCenter: true)];

    immutable VoiceRule[] voiceRules = [
        VoiceRule(erekem, aggro: [31_821], kill: [31_822, 31_823, 31_824], death: [31_825]),
        VoiceRule(29_313, aggro: [32_056], kill: [32_050, 32_051, 32_052], death: [32_049]), // Ichoron
        VoiceRule(29_266, aggro: [31_805], kill: [31_808, 31_809, 31_810], death: [31_811]), // Xevozz
        VoiceRule(29_314, aggro: [31_572], kill: [31_576, 31_577, 31_578], death: [31_579]), // Zuramat
        VoiceRule(31_134, aggro: [31_723], kill: [31_725, 31_726, 31_727], death: [31_728]), // Cyanigosa
    ];

    private mixin template Prisoner()
    {
        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == resetPrisoner)
                me.evade();
        }
    }

    @creature("npc_wrath_erekem")
    struct Erekem
    {
        ubyte guardsLost;

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == resetPrisoner)
                me.evade();
            else if (e.id == guardFell)
                me.sayText(guardsLost++ ? 30_124 : 31_893);
        }

        enum Step : ubyte { bloodlust, shield, heal, shock, strike, freeGuards }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            EntityRef[2] escort;
            foreach (foe; escort[0 .. me.creaturesNearby(guard, 33, escort[])])
                me.attack(foe, e.enemy);
            guardsLost = 0;
            steps.every(Step.bloodlust, 5.seconds, 45.seconds);
            steps.every(Step.shield, 2.seconds, 24.seconds);
            steps.every(Step.heal, 7.seconds, 13.seconds);
            steps.every(Step.shock, 10.seconds, 12.seconds);
            steps.every(Step.strike, 15.seconds, 7.seconds);
            if (me.heroic)
                steps.every(Step.freeGuards, 12.seconds, 18.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            EntityRef[2] escort;
            const count = me.creaturesNearby(guard, 45, escort[]);
            final switch (step)
            {
            case Step.bloodlust: me.castSelf(54_516); break;
            case Step.shield: me.castSelf(54_479); break;
            case Step.heal:
                EntityRef target = me.self;
                foreach (foe; escort[0 .. count])
                    if (me.healthPercentOf(foe) < me.healthPercentOf(target))
                        target = foe;
                if (me.healthPercentOf(target) < 90)
                    me.castSpell(54_481, target);
                break;
            case Step.freeGuards: // Break Bonds
                if (count)
                    me.castSelf(59_463);
                break;
            case Step.shock: me.castSpell(54_511); break;
            case Step.strike: me.castSpell(count ? 53_044 : 51_876); break;
            }
        }

        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }

    @creature("npc_wrath_violet_hold_erekem_guard")
    struct ErekemGuard
    {
        mixin Prisoner;
        enum Step : ubyte { hit, shriek, gush }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            EntityRef[1] shaman;
            if (me.creaturesNearby(erekem, 32, shaman[]))
                me.attack(shaman[0], e.enemy);
            steps.every(Step.hit, 3.seconds, 9.seconds);
            steps.every(Step.shriek, 7.seconds, 12.seconds);
            steps.every(Step.gush, 11.seconds, 27.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.hit)
                me.castSelf(54_462);
            else
                me.castSpell(step == Step.shriek ? 14_516 : 39_215);
        }
        void on(ref CreatureContext me, const ref Died e)
        {
            EntityRef[1] shaman;
            if (me.creaturesNearby(erekem, 60, shaman[]))
                me.signal(shaman[0], guardFell);
        }

        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }

    @creature("npc_wrath_moragg")
    struct Moragg
    {
        mixin Prisoner;
        enum Step : ubyte { spit, link, ray }
        Schedule!Step steps;
        bool pain;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            steps.every(Step.spit, 5.seconds, 8.seconds);
            steps.every(Step.link, 12.seconds, 21.seconds);
            steps.every(Step.ray, 2.seconds, 5.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.spit: me.castSpell(54_527); break;
            case Step.link:
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(opticLink, target);
                break;
            case Step.ray:
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                {
                    me.castSpell(pain ? 54_438 : 54_442, target, triggered: true);
                    pain = !pain;
                }
                break;
            }
        }
        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }

    @creature("npc_wrath_lavanthor")
    struct Lavanthor
    {
        mixin Prisoner;
        enum Step : ubyte { bolt, breath, burn, cauterize }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            steps.every(Step.bolt, 4.seconds, 9.seconds);
            steps.every(Step.breath, 9.seconds, 17.seconds);
            steps.every(Step.burn, 14.seconds, 16.seconds);
            if (me.heroic)
                steps.every(Step.cauterize, 19.seconds, 21.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.bolt:
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(54_235, target);
                break;
            case Step.breath: me.castSpell(54_282); break;
            case Step.burn: me.castSelf(54_249); break;
            case Step.cauterize: me.castSelf(59_466); break;
            }
        }
        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }

    @creature("npc_wrath_ichoron")
    struct Ichoron
    {
        enum uint dehydration = 7320; // the criterion: no globule back with her
        enum Step : ubyte { blast, volley, rejoin }
        Schedule!Step steps;
        EntityRef[10] drops;
        uint landed;
        bool separating, frenzy;
        mixin Prisoner;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.signalDungeon(featHolds, dehydration);
            regroup(me);
        }

        private void regroup(ref CreatureContext me, bool rejoined = false)
        {
            separating = false;
            landed = 0;
            me.removeAura(me.self, drained);
            me.melee(on: true);
            me.combatMovement(on: true);
            me.unitFlags(UnitFlag.uninteractible | UnitFlag.immuneToPlayer, set: false);
            me.holdCombat(on: false);
            me.zoneCombat(); // (the burst lost it its enemies; with none left alive it goes home)
            if (me.healthPercent <= 25)
            {
                if (!frenzy)
                {
                    me.castSelf(54_312, triggered: true);
                    me.sayText(32_054);
                }
                frenzy = true;
            }
            else
            {
                me.castSelf(bubble, triggered: true);
                if (rejoined)
                    me.sayText(32_055);
            }
            steps.every(Step.blast, 4.seconds, 8.seconds);
            steps.every(Step.volley, 7.seconds, 12.seconds);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (separating || frenzy || !e.after)
                return;
            if (++landed < 35 && !e.crossed(25))
                return;
            if (e.after <= 25)
            {
                me.removeAura(me.self, bubble);
                regroup(me);
                return;
            }
            separating = true;
            me.holdCombat(on: true);
            steps.clear();
            me.interrupt();
            me.removeAura(me.self, bubble);
            me.sayText(32_053);
            me.sayText(30_086); // "%s's Protective Bubble shatters!"
            me.castSelf(54_379, triggered: true);
            me.castSelf(drained, triggered: true);
            const current = me.healthOf(me.self);
            const loss = me.maxHealth() * 3 / 10;
            me.setOwnHealth(current > loss ? current - loss : 1);
            me.melee(on: false);
            me.combatMovement(on: false);
            me.unitFlags(UnitFlag.uninteractible | UnitFlag.immuneToPlayer);
            const center = me.location;
            foreach (i, ref drop; drops)
            {
                Location at = center;
                at.x += (i < 5 ? -1 : 1) * (18 + 2 * cast(int)(i % 5));
                at.y += (cast(int)(i % 5) - 2) * 7;
                drop = me.summon(globule, at, 25_000);
                if (drop)
                    me.moveCreature(drop, center, 1, run: true);
            }
            steps.after(Step.rejoin, 18.seconds);
        }

        void on(ref CreatureContext me, const ref SummonedArrived e)
        {
            if (separating && e.point == 1 && e.summoned.entry == globule)
            {
                me.signalDungeon(featLost, dehydration);
                me.castAs(e.summoned, 54_269, me.self, triggered: true);
                const maximum = me.maxHealth();
                const healed = me.healthOf(me.self) + maximum * 3 / 100;
                me.setOwnHealth(healed < maximum ? healed : maximum);
                forget(e.summoned);
                me.despawn(e.summoned);
                if (!haveDrops())
                    steps.after(Step.rejoin, 500.msecs);
            }
        }

        void on(ref CreatureContext me, const ref SummonedDied e)
        {
            if (!separating || e.summoned.entry != globule)
                return;
            if (!e.gone)
                me.castAs(e.summoned, 59_516, e.summoned, triggered: true);
            forget(e.summoned);
            if (!haveDrops())
                steps.after(Step.rejoin, 500.msecs);
        }

        private void forget(EntityRef drop)
        {
            foreach (ref active; drops)
                if (active == drop)
                    active = EntityRef.init;
        }

        private bool haveDrops() const
        {
            foreach (drop; drops)
                if (drop)
                    return true;
            return false;
        }

        private void clearDrops(ref CreatureContext me)
        {
            const remaining = drops;
            drops = drops.init;
            foreach (drop; remaining)
                if (drop)
                    me.despawn(drop);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.blast: me.castSpell(54_237); break;
            case Step.volley: me.castSelf(54_241); break;
            case Step.rejoin:
                regroup(me, rejoined: true);
                clearDrops(me);
                break;
            }
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            separating = frenzy = false;
            landed = 0;
            steps.clear();
            clearDrops(me);
            me.unitFlags(UnitFlag.uninteractible | UnitFlag.immuneToPlayer, set: false);
            me.melee(on: true);
            me.combatMovement(on: true);
        }
    }

    @creature("npc_wrath_ichor_globule")
    struct IchorGlobule
    {
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.castSelf(54_260, triggered: true);
        }
    }

    @creature("npc_wrath_xevozz")
    struct Xevozz
    {
        mixin Prisoner;
        enum Step : ubyte { barrage, buffet, callSphere, watch }
        Schedule!Step steps;
        EntityRef[] spheres;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            steps.every(Step.barrage, 4.seconds, 9.seconds);
            steps.every(Step.buffet, 10.seconds, 14.seconds);
            steps.every(Step.callSphere, 13.seconds, 36.seconds);
            steps.every(Step.watch, 500.msecs);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.barrage: me.castSelf(54_202); break;
            case Step.buffet:
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(54_226, target);
                break;
            case Step.callSphere:
                me.sayOneOf(29_931, 31_806);
                foreach (i; 0 .. (me.heroic ? 2 : 1))
                {
                    Location at = me.location;
                    at.x += i == 0 ? 20 : -20;
                    if (const orb = me.summon(sphere, at, 34_000))
                    {
                        spheres ~= orb;
                        me.sayAs(orb, 30_087); // "%s begins to summon!"
                    }
                }
                break;
            case Step.watch:
                foreach (ref orb; spheres)
                {
                    Location at;
                    if (!orb || !me.locationOf(orb, at))
                        continue;
                    if (at.distanceSq2d(me.location) <= 16)
                    {
                        me.castSelf(54_160, triggered: true);
                        me.sayOneOf(29_981, 31_807);
                        const reached = orb;
                        orb = EntityRef.init;
                        me.despawn(reached);
                    }
                    else
                        me.moveCreature(orb, me.location, 1);
                }
                break;
            }
        }

        private void clear(ref CreatureContext me)
        {
            steps.clear();
            foreach (orb; spheres)
                if (orb)
                    me.despawn(orb);
            spheres = null;
        }
        void on(ref CreatureContext me, const ref Reset e) { clear(me); }
        void on(ref CreatureContext me, const ref Died e) { clear(me); }
    }

    @creature("npc_wrath_ethereal_sphere")
    struct EtherealSphere
    {
        enum Step : ubyte { pull }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.unitFlags(UnitFlag.uninteractible | UnitFlag.immuneToPlayer);
            me.castSelf(54_141, triggered: true);
            steps.after(Step.pull, 22.seconds);
        }
        void on(ref CreatureContext me, Step step) { me.castSelf(54_164, triggered: true); }
    }

    @creature("npc_wrath_zuramat_the_obliterator")
    struct Zuramat
    {
        mixin Prisoner;
        enum uint voidDance = 7587; // the criterion: no sentry killed
        enum Step : ubyte { shroud, shift, create }
        Schedule!Step steps;
        EntityRef[] sentries;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            me.signalDungeon(featHolds, voidDance);
            steps.every(Step.shroud, 8.seconds, 17.seconds);
            steps.every(Step.shift, 6.seconds, 14.seconds);
            steps.every(Step.create, 3.seconds, 10.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.shroud:
                me.castSelf(54_524);
                me.sayText(31_574);
                break;
            case Step.shift:
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(voidShift, target);
                break;
            case Step.create:
                Location at = me.location;
                at.x += cast(int)me.random(15) - 7;
                at.y += cast(int)me.random(15) - 7;
                if (const add = me.summon(sentry, at, 25_000, me.victim))
                    sentries ~= add;
                break;
            }
        }

        void on(ref CreatureContext me, const ref SummonedDied e)
        {
            if (!e.gone && e.summoned.entry == sentry)
                me.signalDungeon(featLost, voidDance);
        }

        private void clear(ref CreatureContext me)
        {
            steps.clear();
            foreach (add; sentries)
                me.despawn(add);
            sentries = null;
        }
        void on(ref CreatureContext me, const ref Reset e) { clear(me); }
        void on(ref CreatureContext me, const ref Died e) { clear(me); }
    }

    @spell("spell_wrath_zuramat_void_shift") @spellIds(voidShift)
    struct VoidShift
    {
        void on(ref SpellContext spell, const ref AuraApplied e)
        {
            if (e.effect == 0)
                spell.castSpell(e.caster, voidPhase, e.target);
        }
    }

    @creature("npc_wrath_void_sentry")
    struct VoidSentry
    {
        enum Step : ubyte { blast }
        Schedule!Step steps;
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.combatMovement(on: false);
            steps.every(Step.blast, 2.seconds, 3.seconds);
        }
        void on(ref CreatureContext me, Step step) { me.castSelf(58_650, triggered: true); }
    }

    @creature("npc_wrath_cyanigosa")
    struct Cyanigosa
    {
        enum Step : ubyte { vacuum, storm, tail, breath, mana }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            steps.every(Step.vacuum, 18.seconds, 31.seconds);
            steps.every(Step.storm, 6.seconds, 17.seconds);
            steps.every(Step.tail, 12.seconds, 13.seconds);
            steps.every(Step.breath, 9.seconds, 14.seconds);
            if (me.heroic)
                steps.every(Step.mana, 15.seconds, 28.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.vacuum:
                me.sayText(31_740);
                me.castSelf(58_694);
                break;
            case Step.storm:
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(58_693, target);
                break;
            case Step.tail: me.castSelf(58_690); break;
            case Step.breath: me.castSpell(58_688); break;
            case Step.mana: me.castSelf(59_374); break;
            }
        }
        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }

    @creature("npc_wrath_teleportation_portal", "npc_wrath_teleportation_portal_elite")
    struct Portal
    {
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.unitFlags(UnitFlag.uninteractible | UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
            me.castSelf(58_008, triggered: true);
        }
    }
}
