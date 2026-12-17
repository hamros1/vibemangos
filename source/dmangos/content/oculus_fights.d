/// The Oculus encounters from Drakos's unstable spheres to Eregos's planar shifts.
module dmangos.content.oculus_fights;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.northrend_feats : featHolds, featLost;
    import dmangos.content.oculus : drakos, varos, urom, eregos, oculusProgress, drakes, voids;
    import std.math : atan2, cos, sin;

    private enum uint sphere = 28_166, anomaly = 30_879, centrifugeCore = 28_183;
    private enum uint[3][3] animals = [[27_645, 27_642, 27_644], [27_650, 27_651, 27_653],
        [27_649, 27_648, 27_647]];
    private immutable Location[3] pads = [Location(968.66f, 1042.53f, 527.32f, 0),
        Location(1164.02f, 1170.85f, 527.321f, 0), Location(1118.31f, 1080.38f, 508.361f, 0)];
    private enum uint captain = 28_236, summonBeam = 51_014, beamPulse = 51_019, leyWhelp = 28_276;
    /// Where each captain Varos calls flies in, and where over the ring he stops.
    private immutable Location[2][4] flights = [
        [Location(1205.74, 1060.24, 480.08, 1.15), Location(1239.20, 1064.54, 455.59, 0)],
        [Location(1273.78, 1159.37, 480.08, 4.79), Location(1278.49, 1119.48, 455.63, 0)],
        [Location(1356.85, 1077.12, 480.08, 3.28), Location(1331.33, 1076.38, 455.69, 0)],
        [Location(1296.89, 1002.76, 480.08, 1.71), Location(1291.95, 1024.35, 455.74, 0)]];
    private enum uint[4] calls = [51_008, 51_002, 51_006, 51_007]; // in the same order
    private immutable Location focus = Location(1103.69f, 1048.76f, 512.279f, 0);

    immutable SpellRule[] spellRules = [
        SpellRule(50_758, pulsesOnCreature: true), SpellRule(beamPulse, pulsesOnCreature: true),
        SpellRule(50_785, effectChances: [100, 0, 0], explicitTargetEffects: 1),
        SpellRule(62_136, explicitTargetEffects: 1),
        SpellRule(50_476, effectChances: [0, 0, 0]), SpellRule(50_495, effectChances: [0, 0, 0]),
        SpellRule(50_496, effectChances: [0, 0, 0]), SpellRule(57_976, explicitTargetEffects: 1),
        SpellRule(51_110, areaSeenFromCenter: true),
    ];

    immutable VoiceRule[] voiceRules = [
        VoiceRule(drakos, aggro: [31_793], kill: [31_801, 31_802, 31_803], death: [31_804]),
        VoiceRule(varos, aggro: [31_813], death: [31_819]),
        VoiceRule(urom, kill: [31_831, 31_832, 31_833], death: [31_834]),
        VoiceRule(eregos, aggro: [31_873], kill: [31_878, 31_879, 31_880], death: [31_881]),
    ];

    @creature("npc_wrath_drakos_the_interrogator")
    struct Drakos
    {
        enum Step : ubyte { stomp, pull, balls }
        Schedule!Step steps;
        EntityRef[] balls;
        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            steps.every(Step.stomp, 9.seconds, 12.seconds);
            steps.every(Step.pull, 14.seconds, 20.seconds);
            steps.every(Step.balls, 6.seconds, 12.seconds);
        }
        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.stomp:
                if (me.random(2))
                    me.sayOneOf(31_794, 31_795, 31_796);
                me.castSelf(50_774);
                break;
            case Step.pull:
                me.sayOneOf(31_797, 31_798, 31_799, 31_800);
                me.sayText(27_550); // "%s begins to cast Magic Pull!"
                me.castSelf(51_336);
                break;
            case Step.balls:
                foreach (i; 0 .. 3)
                {
                    const angle = me.random(16) * 0.3926991f;
                    Location at = me.location;
                    at.x += (12 + i * 4) * cos(angle);
                    at.y += (12 + i * 4) * sin(angle);
                    if (const actor = me.summon(sphere, at, 21_000))
                        balls ~= actor;
                }
                break;
            }
        }
        private void clear(ref CreatureContext me)
        {
            steps.clear();
            foreach (actor; balls)
                me.despawn(actor);
            balls = null;
        }
        void on(ref CreatureContext me, const ref Reset e) { clear(me); }
        void on(ref CreatureContext me, const ref Died e) { clear(me); }
    }

    @creature("npc_wrath_oculus_unstable_sphere")
    struct UnstableSphere
    {
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.castSelf(50_758, triggered: true);
            me.wander(10);
        }
    }

    @creature("npc_wrath_varos_cloudstrider")
    struct Varos
    {
        enum Step : ubyte { warn, energize, amplify, call, watch }
        Schedule!Step steps;
        float facing;
        EntityRef[] captains;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.zoneCombat();
            me.combatMovement(on: false);
            me.holdCombat(on: true);
            facing = me.location.orientation;
            steps.every(Step.warn, 6.seconds, 13.seconds);
            steps.every(Step.amplify, 11.seconds, 16.seconds);
            steps.every(Step.call, 14.seconds, 18.seconds);
            steps.every(Step.watch, 3.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.warn:
                facing += 1.5707963f;
                me.faceAngle(facing);
                warnPlayers(me);
                steps.after(Step.energize, 3.seconds);
                break;
            case Step.energize:
                EntityRef[5] players;
                const center = me.location;
                foreach (player; players[0 .. me.playersNear(75, players[])])
                {
                    Location at;
                    if (!me.locationOf(player, at))
                        continue;
                    const angle = atan2(at.y - center.y, at.x - center.x) - facing;
                    if (cos(angle) > 0.7071068f)
                        me.castSpell(50_785, player, triggered: true);
                }
                break;
            case Step.call: callCaptain(me); break;
            case Step.amplify: me.castSpell(51_054); break;
            case Step.watch:
                EntityRef[1] players;
                if (!me.playersNear(75, players[]))
                {
                    me.holdCombat(on: false);
                    me.evade();
                }
                break;
            }
        }

        private void callCaptain(ref CreatureContext me)
        {
            const i = me.random(cast(uint)calls.length);
            me.sayOneOf(31_814, 31_815, 31_816);
            me.sayText(33_077); // "%s calls an Azure Ring Captain!"
            me.castSelf(calls[i]);
            if (const flier = me.summon(captain, flights[i][0], 30_000))
            {
                captains ~= flier;
                me.moveCreature(flier, flights[i][1], 1, run: true);
            }
        }

        /// In his place, a captain has an arcane beam follow each of the party for ten seconds, and flies off.
        void on(ref CreatureContext me, const ref SummonedArrived e)
        {
            if (e.point != 1 || e.summoned.entry != captain)
                return;
            me.castAs(e.summoned, summonBeam, e.summoned, triggered: true);
            me.despawn(e.summoned, 11_000);
        }

        private void dismiss(ref CreatureContext me)
        {
            steps.clear();
            foreach (flier; captains)
                me.despawn(flier);
            captains = null;
        }

        void on(ref CreatureContext me, const ref Died e) { dismiss(me); }

        private void warnPlayers(ref CreatureContext me)
        {
            EntityRef[8] cores;
            const center = me.location;
            foreach (core; cores[0 .. me.creaturesNearby(centrifugeCore, 65, cores[])])
            {
                Location at;
                if (me.locationOf(core, at) && cos(atan2(at.y - center.y, at.x - center.x) - facing) > 0.7071068f)
                    me.castSpell(62_136, core, triggered: true);
            }
        }

        void on(ref CreatureContext me, const ref Reset e) { dismiss(me); }
    }

    @creature("npc_wrath_azure_ring_captain")
    struct RingCaptain
    {
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.flying(on: true);
        }
    }

    @creature("npc_wrath_oculus_arcane_beam")
    struct ArcaneBeam
    {
        enum Step : ubyte { follow }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.unitFlags(UnitFlag.uninteractible);
            me.castSelf(beamPulse, triggered: true);
            steps.every(Step.follow, 500.msecs);
        }

        void on(ref CreatureContext me, Step step)
        {
            Location at;
            if (me.locationOf(me.owner, at))
                me.moveTo(at, 1, run: false);
        }
    }

    @creature("npc_wrath_mage_lord_urom")
    struct Urom
    {
        enum Step : ubyte { waitForParty, frost, timeBomb, prepareBlast, blast, returnToTank }
        Schedule!Step steps;
        ubyte nextWave, remaining;
        Location anchor;
        EntityRef[] phantasms;
        bool started, fighting;

        void on(ref CreatureContext me, const ref Spawned e) { anchor = me.location; }
        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            if (!started)
            {
                started = true;
                me.holdCombat(on: true);
                steps.every(Step.waitForParty, 1.seconds);
            }
            me.zoneCombat();
        }

        private void makeWave(ref CreatureContext me)
        {
            enum uint[3] spells = [50_476, 50_495, 50_496], taunts = [27_411, 27_413, 27_414];
            me.sayText(taunts[nextWave]);
            const landing = me.location;
            me.melee(on: false);
            me.combatMovement(on: false);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
            me.castSelf(spells[nextWave], triggered: true);
            foreach (i, entry; animals[nextWave])
            {
                Location at = landing;
                at.x += (cast(int)i - 1) * 4;
                at.y += 6;
                if (const actor = me.summon(entry, at, 0, me.victim))
                {
                    phantasms ~= actor;
                    ++remaining;
                }
            }
            me.teleport(pads[nextWave++]);
        }

        void on(ref CreatureContext me, const ref SummonedDied e)
        {
            foreach (ref actor; phantasms)
                if (actor == e.summoned && actor)
                {
                    actor = EntityRef.init;
                    if (remaining)
                        --remaining;
                    return;
                }
        }

        private void startFight(ref CreatureContext me)
        {
            fighting = true;
            me.sayText(27_412);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
            me.melee(on: true);
            me.combatMovement(on: true);
            me.zoneCombat();
            steps.every(Step.frost, 5.seconds, 11.seconds);
            steps.every(Step.timeBomb, 9.seconds, 14.seconds);
            steps.every(Step.prepareBlast, 18.seconds, 26.seconds);
        }

        private void checkParty(ref CreatureContext me)
        {
            EntityRef[5] players;
            if (!me.playersNear(360, players[]))
            {
                me.holdCombat(on: false);
                me.evade();
            }
            else if (!fighting && !remaining && me.playersNear(35, players[]))
            {
                if (nextWave < animals.length)
                    makeWave(me);
                else
                    startFight(me);
            }
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.waitForParty: checkParty(me); break;
            case Step.frost: me.castSpell(51_103); break;
            case Step.timeBomb:
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                    me.castSpell(51_121, target);
                break;
            case Step.prepareBlast:
                me.interrupt();
                me.melee(on: false);
                me.combatMovement(on: false);
                me.teleport(focus);
                me.sayText(27_903); // "%s begins to cast Empowered Arcane Explosion!"
                me.sayOneOf(31_829, 31_830);
                steps.after(Step.blast, 2.seconds);
                break;
            case Step.blast:
                me.castSelf(51_110, triggered: true);
                steps.after(Step.returnToTank, 4.seconds);
                break;
            case Step.returnToTank:
                me.melee(on: true);
                me.combatMovement(on: true);
                break;
            }
        }

        private void clear(ref CreatureContext me)
        {
            steps.clear();
            foreach (actor; phantasms)
                if (actor)
                    me.despawn(actor);
            phantasms = null;
            nextWave = remaining = 0;
            fighting = started = false;
        }
        void on(ref CreatureContext me, const ref Died e) { clear(me); }
        void on(ref CreatureContext me, const ref Reset e)
        {
            clear(me);
            me.teleport(anchor);
            const locked = !(me.askDungeon(oculusProgress) & 2);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: locked);
        }
    }

    @creature("npc_wrath_ley_guardian_eregos")
    struct Eregos
    {
        enum Step : ubyte { barrage, volley, rage, whelps, anomalies, returnToFlight }
        Schedule!Step steps;
        EntityRef[] hazards;
        ubyte nextHealth;
        bool shifted;

        void on(ref CreatureContext me, const ref Spawned e) { me.flying(on: true); }
        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            nextHealth = me.heroic ? 60 : 0;
            me.zoneCombat();
            EntityRef[5] players;
            const count = me.playersNear(250, players[]);
            foreach (i, criterion; voids)
            {
                me.signalDungeon(featHolds, criterion);
                foreach (player; players[0 .. count])
                    if (me.vehicleOf(player).entry == drakes[i])
                        me.signalDungeon(featLost, criterion);
            }
            me.combatMovement(on: false);
            attacks();
        }

        private void attacks()
        {
            steps.every(Step.barrage, 3.seconds, 7.seconds);
            steps.every(Step.volley, 9.seconds, 13.seconds);
            steps.every(Step.rage, 35.seconds, 40.seconds);
            steps.every(Step.whelps, 17.seconds, 20.seconds);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (shifted || !nextHealth || !e.after || e.after > nextHealth)
                return;
            shifted = true;
            nextHealth = nextHealth == 60 ? 20 : 0;
            steps.clear();
            me.holdCombat(on: true);
            me.interrupt();
            me.melee(on: false);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
            me.castSelf(51_162, triggered: true);
            me.sayOneOf(31_875, 31_876, 31_877);
            steps.after(Step.anomalies, 1.seconds);
            steps.after(Step.returnToFlight, 18.seconds);
        }

        private EntityRef rider(ref CreatureContext me)
        {
            EntityRef[5] players;
            const count = me.playersNear(125, players[]);
            if (!count)
                return EntityRef.init;
            const player = players[me.random(cast(uint)count)];
            const vehicle = me.vehicleOf(player);
            return vehicle ? vehicle : player;
        }

        private void summonAnomalies(ref CreatureContext me)
        {
            foreach (i; 0 .. 5)
            {
                Location at = me.location;
                const angle = i * 1.2566371f;
                at.x += 8 * cos(angle);
                at.y += 8 * sin(angle);
                if (const hazard = me.summon(anomaly, at, 19_000))
                    hazards ~= hazard;
            }
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.barrage:
                if (const target = rider(me))
                    me.castSpell(50_804, target);
                break;
            case Step.volley: me.castSelf(51_153); break;
            case Step.rage:
                me.sayText(31_874);
                me.castSelf(51_170);
                break;
            case Step.whelps:
                foreach (i; 0 .. 4)
                {
                    Location at = me.location;
                    at.x += 12 * cos(i * 1.5707963f);
                    at.y += 12 * sin(i * 1.5707963f);
                    if (const whelp = me.summon(leyWhelp, at, 300_000, me.victim))
                        hazards ~= whelp;
                }
                break;
            case Step.anomalies: summonAnomalies(me); break;
            case Step.returnToFlight:
                shifted = false;
                me.holdCombat(on: false);
                me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
                me.removeAura(me.self, 51_162);
                me.melee(on: true);
                me.zoneCombat();
                attacks();
                break;
            }
        }

        private void clear(ref CreatureContext me)
        {
            steps.clear();
            foreach (actor; hazards)
                me.despawn(actor);
            hazards = null;
            if (shifted)
                me.melee(on: true);
            shifted = false;
        }
        void on(ref CreatureContext me, const ref Died e) { clear(me); }
        void on(ref CreatureContext me, const ref Reset e)
        {
            clear(me);
            const locked = !(me.askDungeon(oculusProgress) & 4);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: locked);
        }
    }

    @creature("npc_wrath_oculus_planar_anomaly")
    struct PlanarAnomaly
    {
        enum Step : ubyte { hunt, blast }
        Schedule!Step steps;
        EntityRef target;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.flying(on: true);
            me.unitFlags(UnitFlag.uninteractible);
            steps.every(Step.hunt, 500.msecs);
            steps.after(Step.blast, 16.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.blast)
            {
                explode(me);
                return;
            }
            if (!me.alive(target))
            {
                EntityRef[5] players;
                const count = me.playersNear(100, players[]);
                if (!count)
                    return;
                const player = players[me.random(cast(uint)count)];
                target = me.vehicleOf(player);
                if (!target)
                    target = player;
            }
            Location at;
            if (me.distanceTo(target) <= 5)
                explode(me);
            else if (me.locationOf(target, at))
                me.moveTo(at, 1);
        }

        private void explode(ref CreatureContext me)
        {
            if (me.alive(target))
                me.castSpell(57_976, target, triggered: true);
            steps.clear();
            me.despawn(1);
        }
    }
}
