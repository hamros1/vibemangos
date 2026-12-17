/// The lesser foes of Icecrown Citadel: the Lower Spire's alarms and wards, the Rotting Frost Giant, the Crimson
/// Hall's San'layn.
module dmangos.content.icecrowntrash;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;
import dmangos.scripting.abilities;
import dmangos.scripting.encounter : between;

static if (isWotlk)
{
    private enum uint ward = 37_007, stoneform = 70_733, saberLash = 71_021, disruptingShout = 71_022;
    private enum uint darkReckoning = 69_483, reckoningBurst = 69_482;
    private enum uint deathPlague = 72_865, plagueBurst = 72_864, plagueKills = 72_867, recentlyInfected = 72_884;
    private enum uint broodkeeper = 36_725, fiend = 37_901, empoweringOrb = 201_741;
    private enum Tag alarmed = tag!"icecrown.ward_alarmed", descend = tag!"icecrown.broodkeeper_descend",
        offered = tag!"icecrown.orb_offered";

    private enum uint[4] alarms = [70_536, 70_545, 70_546, 70_547];
    // The trap's spell is cast by whoever stepped on it: it is at them, not at the enemies about them.
    immutable SpellRule[] spellRules = [
        SpellRule(alarms[0], explicitTargetEffects: 1), SpellRule(alarms[1], explicitTargetEffects: 1),
        SpellRule(alarms[2], explicitTargetEffects: 1), SpellRule(alarms[3], explicitTargetEffects: 1),
    ];

    /// A Spirit Alarm wakes the ward that stands closest to it.
    @spell("spell_icecrown_spirit_alarm")
    @spellIds(alarms[0], alarms[1], alarms[2], alarms[3])
    struct SpiritAlarm
    {
        void on(ref SpellContext s, const ref AuraApplied e)
        {
            if (!e.target.isPlayer)
                return;
            EntityRef[4] wards;
            EntityRef closest;
            float best = float.max;
            const from = s.location(e.target);
            foreach (who; wards[0 .. s.creaturesNearby(e.target, ward, 100, wards[])])
            {
                const far = from.distanceSq(s.location(who));
                if (far < best)
                {
                    best = far;
                    closest = who;
                }
            }
            if (closest && s.hasAura(closest, stoneform))
                s.signal(closest, alarmed, cast(int) e.target.guid);
        }
    }

    @creature("npc_icecrown_deathbound_ward")
    struct DeathboundWard
    {
        enum Step : ubyte { lash, shout }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e) { turnToStone(me); }

        private void turnToStone(ref CreatureContext me)
        {
            me.reactState(Reaction.passive);
            me.castSelf(stoneform, triggered: true);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != alarmed || !me.hasAura(me.self, stoneform))
                return;
            static immutable uint[3] lines = [37_443, 38_517, 38_518];
            me.sayText(lines[me.random(lines.length)]);
            me.reactState(Reaction.aggressive);
            me.attack(EntityRef(cast(uint) e.value));
        }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.removeAura(me.self, stoneform);
            me.reactState(Reaction.aggressive);
            steps.after(Step.lash, between(me, 3000, 6000));
            steps.after(Step.shout, between(me, 6000, 8000));
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.lash)
            {
                me.castSpell(saberLash, me.victim);
                steps.after(step, between(me, 6000, 8000));
            }
            else
            {
                me.castSelf(disruptingShout);
                steps.after(step, between(me, 12_000, 16_000));
            }
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            steps.clear();
            turnToStone(me);
        }
    }

    /// A Deathspeaker High Priest's mark bursts about its bearer after eight seconds.
    @spell("spell_icecrown_dark_reckoning")
    @spellIds(darkReckoning)
    struct DarkReckoning
    {
        void on(ref SpellContext s, const ref AuraTicked e)
        {
            if (s.health(e.caster))
                s.castSpell(e.caster, reckoningBurst, e.target);
        }
    }

    @creature("npc_wrath_rotting_frost_giant")
    struct RottingFrostGiant
    {
        enum Step : ubyte { plague, stomp, breath }
        private enum uint stomp = 64_652, arcticBreath = 72_848;
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            steps.after(Step.stomp, 5.seconds);
            steps.after(Step.plague, 15.seconds);
            steps.after(Step.breath, between(me, 20_000, 25_000));
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.plague:
                if (const host = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim))
                {
                    me.sayText(38_679, host);
                    me.castSpell(deathPlague, host);
                }
                steps.after(step, 15.seconds);
                break;
            case Step.stomp:
                me.castSpell(stomp, me.victim);
                steps.after(step, 15.seconds);
                break;
            case Step.breath:
                me.castSpell(arcticBreath, me.victim);
                steps.after(step, between(me, 20_000, 25_000));
                break;
            }
        }

        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }

    /// The plague bursts on those about its host and lives on in them; a host that infects nobody dies.
    @spell("spell_icecrown_death_plague")
    @spellIds(deathPlague)
    struct DeathPlague
    {
        private enum float reach = 8;

        void on(ref SpellContext s, const ref AuraTickEnded e)
        {
            EntityRef[25] nearby;
            bool spread;
            foreach (player; nearby[0 .. s.playersNear(e.target, reach, nearby[])])
                if (player != e.target && !s.hasAura(player, recentlyInfected) && !s.hasAura(player, deathPlague))
                {
                    s.castSpell(e.target, deathPlague, player);
                    spread = true;
                }
            s.castSpell(e.target, spread ? recentlyInfected : plagueKills, e.target);
        }
    }

    /// The burst spares its host and those who have just had the plague.
    @spell("spell_icecrown_death_plague_burst")
    @spellIds(plagueBurst)
    struct DeathPlagueBurst
    {
        void on(ref SpellContext s, const ref TargetChecked e)
        {
            if (e.target == e.caster || s.hasAura(e.target, recentlyInfected) || s.hasAura(e.target, deathPlague))
                s.exclude();
        }
    }

    // The San'layn of the Crimson Hall and the Spire's nerubians. Which spells are theirs is from memory of
    // TrinityCore (each exists in the client data); the times are estimates.
    /// The orb its pack drinks from: anyone can take its power once the pack has turned to the raid (from memory).
    private void offerOrb(ref CreatureContext me)
    {
        if (const orb = me.objectNearby(empoweringOrb, 25))
            me.signal(orb, offered);
    }

    @gameObject("go_icecrown_empowering_orb")
    struct EmpoweringOrb
    {
        void on(ref GameObjectContext me, const ref Signal e)
        {
            if (e.id == offered)
                me.objectFlags(me.self, ObjectFlag.noInteract, set: false);
        }

        // One drink each pack.
        void on(ref GameObjectContext me, const ref ObjectUsed e)
        {
            me.objectFlags(me.self, ObjectFlag.noInteract, set: true);
        }
    }

    @creature("npc_wrath_darkfallen_advisor")
    struct DarkfallenAdvisor
    {
        static immutable Ability[] abilities = [
            { label: "slap", spell: 72_057, first: span(10_000), every: span(10_000, 15_000) },
            { label: "protection", spell: 72_065, aim: Aim.self, first: span(15_000), every: span(20_000, 25_000) },
            { label: "warding", spell: 72_066, aim: Aim.self, first: span(25_000), every: span(20_000, 25_000) },
        ];
        Abilities!abilities casts;

        void on(ref CreatureContext me, const ref EnteredCombat e) { offerOrb(me); }
    }

    @creature("npc_wrath_darkfallen_blood_knight")
    struct DarkfallenBloodKnight
    {
        static immutable Ability[] abilities = [
            { label: "aura", spell: 71_736, aim: Aim.self, first: span(500), triggered: true },
            { label: "strike", spell: 70_437, first: span(5000), every: span(5000, 9000) },
            { label: "mirror", spell: 70_450, first: span(8000, 13_000), every: span(8000, 14_000) },
        ];
        Abilities!abilities casts;

        void on(ref CreatureContext me, const ref EnteredCombat e) { offerOrb(me); }
    }

    @creature("npc_wrath_darkfallen_archmage")
    struct DarkfallenArchmage
    {
        static immutable Ability[] abilities = [
            { label: "fireball", spell: 70_409, first: span(1000), every: span(4000, 6000) },
            { label: "amplify", spell: 70_408, aim: Aim.randomPlayer, first: span(10_000),
                every: span(15_000, 20_000) },
            { label: "polymorph", spell: 70_410, aim: Aim.randomPlayerNotVictim, first: span(15_000),
                every: span(20_000, 25_000) },
            { label: "blastWave", spell: 70_407, aim: Aim.self, first: span(5000), every: span(15_000, 20_000),
                when: enemiesWithin(10) },
        ];
        Abilities!abilities casts;

        void on(ref CreatureContext me, const ref EnteredCombat e) { offerOrb(me); }
    }

    /// Nobles call Vampiric Fiends (their summoning spell is not in the 3.3.5a client).
    @creature("npc_wrath_darkfallen_noble")
    struct DarkfallenNoble
    {
        enum Step : ubyte { fiends }
        static immutable Ability[] abilities = [
            { label: "bolt", spell: 72_960, first: span(1000), every: span(3000, 5000) },
            { label: "chains", spell: 70_645, aim: Aim.randomPlayerNotVictim, first: span(10_000),
                every: span(15_000, 20_000) },
        ];
        Abilities!abilities casts;
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            offerOrb(me);
            steps.every(Step.fiends, 11.seconds, 30.seconds);
        }

        void on(ref CreatureContext me, Step step) { me.summon(fiend, me.location, 60_000, me.victim); }

        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }

    @creature("npc_wrath_vampiric_fiend")
    struct VampiricFiend
    {
        enum Step : ubyte { rot }
        private enum uint diseaseCloud = 41_290, leechingRot = 70_671;
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e) { me.castSelf(diseaseCloud, triggered: true); }
        void on(ref CreatureContext me, const ref EnteredCombat e) { steps.after(Step.rot, 10.seconds); }

        void on(ref CreatureContext me, Step step)
        {
            me.castSelf(leechingRot, triggered: true);
            me.despawn(1000);
        }

        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }

    /// Tacticians step through the shadows to somebody out of their reach.
    @creature("npc_wrath_darkfallen_tactician")
    struct DarkfallenTactician
    {
        enum Step : ubyte { leap }
        private enum uint shadowstep = 70_431;
        static immutable Ability[] abilities = [
            { label: "strike", spell: 70_437, first: span(5000), every: span(5000, 9000) },
            { label: "sap", spell: 70_432, first: span(12_000), every: span(20_000, 25_000) },
        ];
        Abilities!abilities casts;
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            offerOrb(me);
            steps.every(Step.leap, 8.seconds, 15.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            const prey = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notInMelee);
            if (!prey)
                return;
            me.resetThreat();
            me.attack(prey);
            me.castSpell(shadowstep, prey, triggered: true);
        }

        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }

    /// The broodkeepers of the Spire's ceiling come down on those who walk beneath them.
    @areaTrigger("icecrown_broodkeepers")
    struct BroodkeeperAmbush
    {
        void on(ref AreaTriggerContext at, const ref TriggerEntered e)
        {
            Location below;
            if (!at.locationOf(e.player, below))
                return;
            EntityRef[8] brood;
            foreach (who; brood[0 .. at.creaturesNear(below, broodkeeper, 90, brood[])])
                at.signal(who, descend, cast(int) e.player.guid);
        }
    }

    @creature("npc_wrath_nerub_ar_broodkeeper")
    struct Broodkeeper
    {
        private enum uint landed = 1;
        static immutable Ability[] abilities = [
            { label: "scarabs", spell: 70_965, first: span(2000), every: span(5000, 8000) },
            { label: "web", spell: 70_980, aim: Aim.randomPlayerNotVictim, first: span(8000),
                every: span(15_000, 20_000) },
            { label: "mending", spell: 71_020, aim: Aim.self, first: span(6000), every: span(12_000, 16_000),
                when: healthBelow(70) },
        ];
        Abilities!abilities casts;
        EntityRef intruder;

        void on(ref CreatureContext me, const ref Spawned e) { hang(me); }

        private void hang(ref CreatureContext me)
        {
            intruder = EntityRef.init;
            me.reactState(Reaction.passive);
            me.flying(on: true);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != descend || intruder)
                return;
            intruder = EntityRef(cast(uint) e.value);
            Location floor = me.location, below;
            if (me.locationOf(intruder, below))
                floor.z = below.z;
            me.moveNow(floor, landed);
        }

        void on(ref CreatureContext me, const ref MovementDone e)
        {
            if (e.point != landed)
                return;
            me.flying(on: false);
            me.reactState(Reaction.aggressive);
            me.attack(intruder);
        }

        void on(ref CreatureContext me, const ref Reset e) { hang(me); }
    }
}
