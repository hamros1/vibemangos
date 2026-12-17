/// The three Ruby Sanctum encounters that release Halion.
module dmangos.content.rubysanctumguards;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    package enum uint baltharus = 39_751, saviana = 39_747, zarithrian = 39_746;
    package enum Tag rubyMode = tag!"ruby.difficulty";
    private enum uint clone = 39_899, flamecaller = 39_814;
    private enum uint crushingCleave = 40_504, brand = 74_502, siphoned = 74_507, tempest = 75_125;
    private enum uint repel = 74_509, cloneVisual = 64_195;
    private enum uint beacon = 74_453, conflagration = 74_452, breath = 74_403, enrage = 78_722;
    private enum uint roar = 74_384, cleaveArmor = 74_367, blastNova = 74_392, lavaGout = 74_394;
    private enum Tag cloneFights = tag!"ruby.copy_attack";

    immutable VoiceRule[] voiceRules = [
        VoiceRule(baltharus, aggro: [39_935], kill: [39_937, 39_938], death: [39_936]),
        VoiceRule(saviana, aggro: [39_932], kill: [39_934, 39_933]),
        VoiceRule(zarithrian, aggro: [39_781], kill: [39_782, 39_783], death: [39_784]),
    ];

    immutable SpellRule[] spellRules = [
        SpellRule(tempest, pulsesOnCreature: true), SpellRule(repel, pulsesOnCreature: true),
        SpellRule(beacon, explicitTargetEffects: 1), SpellRule(conflagration, explicitTargetEffects: 1),
        SpellRule(blastNova, pulsesOnCreature: true),
    ];

    @creature("npc_wrath_ruby_sanctum_baltharus")
    struct Baltharus
    {
        enum Step : ubyte { cleave, cyclone, brand, clone, watch, gloat }
        enum uint xerestrasza = 40_429;
        Schedule!Step steps;
        EntityRef[] copies;
        ubyte nextThreshold;
        bool large, gloated;

        void on(ref CreatureContext me, const ref Spawned e) { steps.every(Step.watch, 2.seconds); }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            steps.clear();
            large = (me.askDungeon(rubyMode) & 1) != 0;
            nextThreshold = large ? 66 : 50;
            me.zoneCombat();
            steps.every(Step.cleave, 7.seconds, 10.seconds);
            steps.every(Step.cyclone, 13.seconds, 20.seconds);
            steps.every(Step.brand, 17.seconds, 25.seconds);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (nextThreshold && e.crossed(nextThreshold) && e.after)
                steps.after(Step.clone, 1.msecs);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.cleave: me.castSpell(crushingCleave); break;
            case Step.cyclone: me.castSelf(tempest); break;
            case Step.brand: castBrand(me); break;
            case Step.clone: split(me); break;
            case Step.watch:
                EntityRef[1] near;
                if (gloated || !me.playersNear(75, near[]))
                    break;
                gloated = true;
                steps.cancel(Step.watch);
                if (const guardian = me.creatureNearby(xerestrasza, 100))
                    me.sayAs(guardian, 40_598); // "Help! I am trapped within this tree! I require aid!"
                steps.after(Step.gloat, 7.seconds);
                break;
            case Step.gloat: me.sayText(40_614); break; // "Your power wanes, ancient one.... Soon you will join your ..."
            }
        }

        private void castBrand(ref CreatureContext me)
        {
            const other = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim);
            const target = other ? other : me.victim;
            if (target)
                me.castSpell(brand, target, triggered: true);
        }

        private void split(ref CreatureContext me)
        {
            nextThreshold = nextThreshold == 66 ? 33 : 0;
            me.sayText(39_939); // "Twice the pain and half the fun."
            me.castSelf(repel, triggered: true);
            if (const copy = me.summon(clone, me.location, 0, me.victim))
            {
                copies ~= copy;
                me.signal(copy, cloneFights);
            }
            if (nextThreshold && me.healthPercent <= nextThreshold)
                steps.after(Step.clone, 1.seconds);
        }

        private void clear(ref CreatureContext me)
        {
            steps.clear();
            foreach (copy; copies)
                me.despawn(copy);
            copies = null;
        }
        void on(ref CreatureContext me, const ref Died e) { clear(me); }
        void on(ref CreatureContext me, const ref Reset e) { clear(me); }
    }

    @creature("npc_wrath_ruby_sanctum_baltharus_copy")
    struct BaltharusCopy
    {
        enum Step : ubyte { cleave, cyclone }
        Schedule!Step steps;
        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.from.entry == baltharus && e.id == cloneFights)
            {
                me.castSelf(cloneVisual, triggered: true);
                me.zoneCombat();
                steps.every(Step.cleave, 8.seconds);
                steps.every(Step.cyclone, 12.seconds, 16.seconds);
            }
        }
        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.cleave)
                me.castSpell(crushingCleave);
            else
                me.castSelf(tempest);
        }
        void on(ref CreatureContext me, const ref Reset e) { me.despawn(1); }
    }

    @spell("spell_ruby_enervating_brand")
    @spellIds(brand)
    struct EnervatingBrand
    {
        void on(ref SpellContext s, const ref AuraTicked e)
        {
            EntityRef[25] nearby;
            foreach (player; nearby[0 .. s.playersNear(e.target, 12, nearby[])])
                if (player != e.target)
                    s.castSpell(e.caster, siphoned, e.caster);
        }
    }

    @creature("npc_wrath_saviana_ragefire")
    struct Saviana
    {
        enum Step : ubyte { breath, rage, lift, torch, land }
        Schedule!Step steps;
        Location roost;
        EntityRef[] marked;
        bool airborne, large;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            large = (me.askDungeon(rubyMode) & 1) != 0;
            me.zoneCombat();
            ground();
        }

        private void ground()
        {
            steps.every(Step.breath, 7.seconds, 15.seconds);
            steps.every(Step.rage, 12.seconds, 22.seconds);
            steps.after(Step.lift, 30.seconds);
        }

        private void air(ref CreatureContext me)
        {
            steps.cancel(Step.breath);
            steps.cancel(Step.rage);
            me.interrupt();
            me.melee(on: false);
            me.combatMovement(on: false);
            me.flying(on: true);
            airborne = true;
            roost = me.location;
            Location at = roost;
            at.z += 11;
            me.moveNow(at, 1);
            EntityRef[25] nearby;
            size_t choices = me.playersNear(75, nearby[]);
            foreach (_; 0 .. (large ? 5 : 2))
            {
                if (!choices)
                    break;
                const i = me.random(cast(uint)choices);
                const player = nearby[i];
                nearby[i] = nearby[--choices];
                if (me.castSpell(beacon, player, triggered: true) == ActionResult.ok)
                    marked ~= player;
            }
            steps.after(Step.torch, 5.seconds);
            steps.after(Step.land, 11.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.breath: me.castSpell(breath); break;
            case Step.rage:
                me.sayText(24_144); // "%s becomes enraged!"
                me.castSelf(enrage, triggered: true);
                break;
            case Step.lift: air(me); break;
            case Step.torch:
                me.sayText(39_925); // "Burn in the master's flame!"
                foreach (player; marked)
                    me.castSpell(conflagration, player, triggered: true);
                break;
            case Step.land:
                me.moveNow(roost, 2);
                break;
            }
        }

        void on(ref CreatureContext me, const ref MovementDone e)
        {
            if (e.point == 2 && airborne)
            {
                clear(me);
                me.flying(on: false);
                me.melee(on: true);
                me.combatMovement(on: true);
                ground();
            }
        }

        private void clear(ref CreatureContext me)
        {
            steps.clear();
            foreach (player; marked)
                me.removeAura(player, beacon);
            marked = null;
            airborne = false;
        }
        void on(ref CreatureContext me, const ref Died e) { clear(me); }
        void on(ref CreatureContext me, const ref Reset e)
        {
            clear(me);
            me.flying(on: false);
        }
    }

    @creature("npc_wrath_general_zarithrian")
    struct Zarithrian
    {
        enum Step : ubyte { roar, cleave, adds }
        Schedule!Step steps;
        EntityRef[] callers;
        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            steps.every(Step.roar, 17.seconds, 26.seconds);
            steps.every(Step.cleave, 7.seconds, 13.seconds);
            steps.every(Step.adds, 24.seconds, 35.seconds);
        }
        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.roar: me.castSelf(roar); break;
            case Step.cleave: me.castSpell(cleaveArmor); break;
            case Step.adds:
                me.sayText(39_785); // "Turn them to ash, minions!"
                foreach (i; 0 .. ((me.askDungeon(rubyMode) & 1) ? 4 : 2))
                {
                    Location at = me.location;
                    at.x += (i & 1) ? 14 : -14;
                    at.y += (i & 2) ? -11 : 11;
                    if (const add = me.summon(flamecaller, at, 0, me.victim))
                        callers ~= add;
                }
                break;
            }
        }
        private void clear(ref CreatureContext me)
        {
            steps.clear();
            foreach (caller; callers)
                me.despawn(caller);
            callers = null;
        }
        void on(ref CreatureContext me, const ref Reset e) { clear(me); }
        void on(ref CreatureContext me, const ref Died e) { clear(me); }
    }

    @creature("npc_wrath_onyx_flamecaller")
    struct Flamecaller
    {
        enum Step : ubyte { nova, gout }
        Schedule!Step steps;
        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            steps.every(Step.nova, 8.seconds, 20.seconds);
            steps.every(Step.gout, 3.seconds, 6.seconds);
        }
        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.nova)
                me.castSelf(blastNova);
            else
                me.castSpell(lavaGout);
        }
        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }
}
