/// The Eye of Eternity's key, three-stage battle, and native vehicle seats.
module dmangos.content.eyeofeternity;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import std.math : cos, sin;

    private enum uint malygos = 28_859, spark = 30_084, vortex = 30_090, redDrake = 30_161;
    private enum uint eyeTimed = 20_387;
    private enum uint lordDisk = 30_234, scionDisk = 30_248, lord = 30_245, scion = 30_249;
    private enum uint bubble = 30_282, field = 30_592;
    private enum uint platform = 193_070, iris10 = 193_958, iris25 = 193_960, exitPortal = 193_908;
    private enum uint[2] gifts = [193_905, 193_967], hearts = [194_158, 194_159];
    private enum uint key10 = 44_582, key25 = 44_581;
    private enum uint rideDrake = 56_071, rideDisk = 61_421, rideVortex = 55_853;
    private enum uint sparkBuff = 56_152, vortexSpin = 55_873, surge = 56_505;
    private enum uint arcaneBreath = 56_272, arcaneStorm = 61_693, skyStorm = 57_459;
    private enum uint surgeDrake = 57_407, surgeSky25 = 60_936;
    private enum uint scionBarrage = 56_397, barrageHit = 63_934;
    private enum Tag challenge = tag!"eye.activate", opened = tag!"eye.iris_opened", wipe = tag!"eye.wipe";
    private enum Tag broken = tag!"eye.platform_broken", releasedDisk = tag!"eye.disk_can_be_taken";
    private enum Tag diskRiderDied = tag!"eye.disk_rider_dead", mode = tag!"eye.difficulty", stage = tag!"eye.stage";
    private enum Tag spin = tag!"eye.vortex_spin";
    private immutable Location center = Location(754.39f, 1301.52f, 266.28f, 3.14f);
    private immutable Location air = Location(754.28f, 1301.1f, 295.6f, 3.14f);
    private immutable Location dragonStart = Location(808.53f, 1213.55f, 295.97f, 0);
    private immutable Location rewards = Location(754.54f, 1301.71f, 220.08f, 0);

    immutable VoiceRule[] voiceRules = [
        VoiceRule(malygos, death: [31_790]),
    ];

    immutable SpellRule[] spellRules = [
        SpellRule(sparkBuff, explicitTargetEffects: 1), SpellRule(rideDrake, explicitTargetEffects: 0b11),
        SpellRule(rideVortex, explicitTargetEffects: 1), SpellRule(56_263, explicitTargetEffects: 1),
        SpellRule(55_852, pulsesOnCreature: true), SpellRule(56_432, pulsesOnCreature: true),
        SpellRule(57_428, pulsesOnCreature: false), // (a Static Field's bursts come by its script)
        SpellRule(surge, pulsesOnCreature: true, explicitTargetEffects: 1),
        SpellRule(vortexSpin, pulsesOnCreature: true),
        SpellRule(barrageHit, explicitTargetEffects: 1 | 2), // (its data aims it at the caster)
        SpellRule(56_091, paysVehicleEnergy: true), SpellRule(56_092, paysVehicleEnergy: true),
        SpellRule(57_090, paysVehicleEnergy: true),
        SpellRule(57_143, paysVehicleEnergy: true, vehicleComboBonusBeyondFirst: [0, 2500, 0]),
        SpellRule(57_108, paysVehicleEnergy: true),
    ];

    @instance("wrath_eye_of_eternity")
    struct Eye
    {
        bool killed;
        @transient EntityRef dragon, floor, iris, exit;
        @transient EncounterState state;
        @transient bool shattered;

        void on(ref InstanceContext copy, const ref Restored e)
        {
            if (killed)
            {
                state = EncounterState.done;
                shattered = true;
            }
        }

        void on(ref InstanceContext copy, const ref CreatureLoaded e)
        {
            if (e.creature.entry == malygos)
                dragon = e.creature;
        }

        void on(ref InstanceContext copy, const ref ObjectLoaded e)
        {
            const large = copy.difficulty & 1;
            switch (e.object.entry)
            {
            case platform: floor = e.object; changePlatform(copy); break;
            case iris10, iris25: iris = e.object; updateIris(copy); break;
            case exitPortal: exit = e.object; updateIris(copy); break;
            default:
                if (!killed && (e.object.entry == gifts[large] || e.object.entry == hearts[large]))
                    copy.despawnObject(e.object);
                break;
            }
        }

        /// "Deliver a killing blow to a Scion of Eternity while riding on a hover disk" (10 and 25 players).
        void on(ref InstanceContext copy, const ref InstanceCondition e)
        {
            if (e.id == 7573 || e.id == 7574)
            {
                const disk = copy.vehicleOf(e.player).entry;
                copy.answer(disk == lordDisk || disk == scionDisk);
            }
        }

        void on(ref InstanceContext copy, const ref Signal e)
        {
            if (e.id == challenge && e.from == iris && state == EncounterState.notStarted)
            {
                if (!dragon)
                    copy.loadCell(dragonStart);
                if (!dragon || !copy.alive(dragon))
                    return;
                state = EncounterState.inProgress;
                updateIris(copy);
                copy.startTimedAchievements(eyeTimed);
                copy.signal(dragon, opened);
            }
            else if (e.from == dragon && e.id == broken)
            {
                shattered = true;
                changePlatform(copy);
            }
            else if (e.from == dragon && e.id == wipe && !killed)
            {
                state = EncounterState.notStarted;
                shattered = false;
                changePlatform(copy);
                updateIris(copy);
            }
        }

        void on(ref InstanceContext copy, const ref CreatureDied e)
        {
            if (e.creature != dragon)
                return;
            killed = true;
            state = EncounterState.done;
            copy.completeEncounter(0);
            copy.bindPlayers();
            copy.loadCell(rewards);
            const large = copy.difficulty & 1;
            copy.respawnObject(gifts[large], 604_800);
            copy.respawnObject(hearts[large], 604_800);
            updateIris(copy);
        }

        private void changePlatform(ref InstanceContext copy)
        {
            if (floor)
                copy.building(floor, shattered ? DestructionState.destroyed : DestructionState.intact);
        }

        private void updateIris(ref InstanceContext copy)
        {
            if (iris)
                copy.objectFlags(iris, state == EncounterState.notStarted ? 0 : ObjectFlag.noInteract,
                    state == EncounterState.notStarted ? ObjectFlag.noInteract : 0);
            if (exit)
                copy.objectFlags(exit, state == EncounterState.inProgress ? ObjectFlag.noInteract : 0,
                    state == EncounterState.inProgress ? 0 : ObjectFlag.noInteract);
        }

        void on(ref InstanceContext copy, const ref Asked e)
        {
            if (e.id == mode)
                copy.answer(copy.difficulty);
            else if (e.id == stage)
                copy.answer(state);
        }
    }

    @gameObject("go_wrath_focusing_iris")
    struct FocusingIris
    {
        void on(ref GameObjectContext iris, const ref ObjectUsed e)
        {
            iris.consume();
            if (iris.hasItem(e.player, iris.self.entry == iris25 ? key25 : key10))
                iris.signalDungeon(challenge);
        }
    }

    @creature("boss_wrath_malygos")
    struct Malygos
    {
        enum Phase : ubyte { idle, ground, vortex, disks, sky }
        enum Step : ubyte
        {
            land, breath, storm, spark, vortex, afterVortex, reinforcements, bomb, surge, drop, staticField, pulse,
            berserk, checkGround, checkRaid, boast, submit, quiet,
        }
        Schedule!Step steps;
        Phase phase;
        ubyte remaining, large;
        EntityRef[] disks, riders, hazards, vortexSeats;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.flying(on: true);
            me.reactState(Reaction.passive);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
            steps.every(Step.boast, 10.seconds, 80.seconds);
        }

        /// He mocks a raider's death, in each phase otherwise.
        void on(ref CreatureContext me, const ref KilledUnit e)
        {
            if (!e.victim.isPlayer || steps.pending(Step.quiet))
                return;
            steps.after(Step.quiet, 6.seconds);
            if (phase == Phase.sky)
                me.sayOneOf(31_784, 31_785, 31_786); // "Alexstrasza, another of your brood falls!" and the like
            else if (phase == Phase.disks)
                me.sayOneOf(31_775, 31_776, 31_777); // "Your energy will be put to good use." and the like
            else
                me.sayOneOf(31_767, 31_768, 31_769); // "Your stupidity has finally caught up with you!" and the like
        }

        void on(ref CreatureContext me, const ref SpellHit e)
        {
            if (e.spell == sparkBuff)
                me.sayText(31_783); // "I am unstoppable!"
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == opened && phase == Phase.idle)
            {
                large = cast(ubyte)(me.askDungeon(mode) & 1);
                me.holdCombat(on: true);
                steps.cancel(Step.boast);
                me.sayText(31_764); // "My patience has reached its limit. I will be rid of you!"
                me.castSelf(61_012, triggered: true);
                me.moveNow(center, 1);
                steps.after(Step.land, 5.seconds);
                steps.after(Step.berserk, 600.seconds);
                steps.every(Step.checkRaid, 3.seconds);
            }
            else if (e.id == diskRiderDied && phase == Phase.disks && remaining && --remaining == 0)
            {
                steps.cancel(Step.bomb);
                steps.cancel(Step.surge);
                me.sayText(31_778); // "ENOUGH! If you intend to reclaim Azeroth's magic, then you shall have it!"
                me.castSelf(58_842, triggered: true);
                steps.after(Step.drop, 6.seconds);
            }
        }

        void on(ref CreatureContext me, const ref MovementDone e)
        {
            if (e.point == 1 && phase == Phase.idle)
                land(me);
        }

        private void land(ref CreatureContext me)
        {
            me.flying(on: false);
            me.teleport(center);
            me.reactState(Reaction.aggressive);
            me.unitFlags(UnitFlag.uninteractible | UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
            me.combatMovement(on: true);
            me.melee(on: true);
            me.zoneCombat();
            ground();
        }

        private void ground()
        {
            phase = Phase.ground;
            steps.cancel(Step.land);
            steps.every(Step.breath, 13.seconds, 18.seconds);
            steps.every(Step.storm, 6.seconds, 13.seconds);
            steps.every(Step.spark, 22.seconds, 26.seconds);
            steps.every(Step.vortex, 35.seconds, 48.seconds);
            steps.every(Step.checkGround, 500.msecs);
        }

        private void takeFlight(ref CreatureContext me)
        {
            phase = Phase.disks;
            me.sayText(31_772); // "I had hoped to end your lives quickly, but you have proven more... resilient ..."
            foreach (step; [Step.breath, Step.storm, Step.spark, Step.vortex, Step.checkGround])
                steps.cancel(step);
            me.melee(on: false);
            me.combatMovement(on: false);
            me.unitFlags(UnitFlag.uninteractible | UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
            me.flying(on: true);
            me.moveNow(air, 2);
            steps.after(Step.reinforcements, 5.seconds);
        }

        private void liftRaid(ref CreatureContext me)
        {
            phase = Phase.vortex;
            me.melee(on: false);
            me.combatMovement(on: false);
            me.flying(on: true);
            me.moveNow(air, 3);
            me.castSelf(vortexSpin, triggered: true);
            EntityRef[25] raid;
            const n = me.playersNear(95, raid[]);
            EntityRef carrier;
            foreach (i, player; raid[0 .. n])
            {
                if (i % 5 == 0)
                {
                    const angle = cast(float)i * 0.25f;
                    Location at = center;
                    at.x += 8 * cos(angle);
                    at.y += 8 * sin(angle);
                    at.z += 11;
                    carrier = me.summon(vortex, at, 12_000);
                    if (carrier)
                    {
                        vortexSeats ~= carrier;
                        me.signal(carrier, spin, cast(int)i);
                    }
                }
                if (carrier)
                    me.castAs(player, rideVortex, carrier, triggered: true);
            }
            steps.after(Step.afterVortex, 10.seconds);
        }

        private void endVortex(ref CreatureContext me)
        {
            foreach (carrier; vortexSeats)
                me.despawn(carrier);
            vortexSeats = null;
            me.teleport(center);
            me.flying(on: false);
            me.melee(on: true);
            me.combatMovement(on: true);
            phase = Phase.ground;
            if (me.healthPercent <= 50)
                takeFlight(me);
        }

        private void flightAdds(ref CreatureContext me)
        {
            me.sayText(31_765); // "Few have experienced the pain I will now inflict upon you!"
            const front = large ? 4 : 2;
            const n = large ? 12 : 6;
            foreach (i; 0 .. n)
            {
                const angle = cast(float)i * 6.283185f / n;
                Location at = center;
                at.x += 29 * cos(angle);
                at.y += 29 * sin(angle);
                if (i >= front)
                    at.z += 13;
                if (const disk = me.summon(i < front ? lordDisk : scionDisk, at))
                {
                    disks ~= disk;
                    ++remaining;
                }
            }
            steps.every(Step.bomb, 7.seconds, 17.seconds);
            steps.every(Step.surge, 22.seconds, 44.seconds);
        }

        private void takeShelter(ref CreatureContext me)
        {
            if (const target = nearRaider(me))
            {
                Location at;
                if (me.locationOf(target, at))
                    if (const shelter = me.summon(bubble, at, 45_000))
                        hazards ~= shelter;
            }
        }

        private void breakFloor(ref CreatureContext me)
        {
            phase = Phase.sky;
            me.sayText(31_779); // "Now your benefactors make their appearance.... But they are too late. ..."
            steps.after(Step.submit, 13.seconds);
            me.castSelf(59_084, triggered: true);
            EntityRef[25] raid;
            foreach (player; raid[0 .. me.playersNear(115, raid[])])
                giveDrake(me, player);
            me.signalDungeon(broken);
            foreach (disk; disks)
                me.despawn(disk);
            disks = null;
            me.unitFlags(UnitFlag.uninteractible | UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
            me.zoneCombat();
            steps.every(Step.staticField, 12.seconds, 21.seconds);
            steps.every(Step.surge, 16.seconds, 27.seconds);
            steps.every(Step.pulse, 3.seconds);
        }

        private void giveDrake(ref CreatureContext me, EntityRef player)
        {
            Location at;
            if (!me.locationOf(player, at))
                return;
            at.z = center.z - 10;
            if (const drake = me.summon(redDrake, at))
            {
                riders ~= drake;
                me.castAs(player, rideDrake, drake, triggered: true);
            }
        }

        private EntityRef riderTarget(ref CreatureContext me)
        {
            const target = nearRaider(me);
            if (const vehicle = me.vehicleOf(target))
                return vehicle;
            return target;
        }

        private EntityRef nearRaider(ref CreatureContext me)
        {
            EntityRef[25] nearby;
            const count = me.playersNear(125, nearby[]);
            return count ? nearby[me.random(cast(uint)count)] : EntityRef.init;
        }

        private void castSurge(ref CreatureContext me)
        {
            if (phase == Phase.disks)
            {
                me.sayText(33_657); // "%s takes a deep breath..."
                me.sayText(31_781); // "You will not succeed while I draw breath!"
                me.castSelf(surge, triggered: true);
                return;
            }
            me.sayOneOf(31_787, 31_788, 31_789); // "Still standing? Not for long." and the like
            if (large)
                me.castSelf(surgeSky25);
            else if (const target = riderTarget(me))
            {
                const rider = target.isPlayer ? target : me.passengerIn(target, 0);
                if (rider.isPlayer)
                    me.sayText(31_321, rider); // "%s fixes his eyes on you!"
                me.castSpell(surgeDrake, target);
            }
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.land: land(me); break;
            case Step.breath:
                if (phase == Phase.ground)
                    me.castSpell(arcaneBreath);
                break;
            case Step.storm: me.castSelf(phase == Phase.sky ? skyStorm : arcaneStorm); break;
            case Step.spark:
                if (phase == Phase.ground)
                {
                    const angle = me.random(4) * 1.5707963f;
                    Location at = center;
                    at.x += 57 * cos(angle);
                    at.y += 57 * sin(angle);
                    if (const actor = me.summon(spark, at, 60_000))
                    {
                        hazards ~= actor;
                        me.sayAs(actor, 32_957); // "A Power Spark forms from a nearby rift!"
                    }
                }
                break;
            case Step.vortex: liftRaid(me); break;
            case Step.afterVortex: endVortex(me); break;
            case Step.reinforcements: flightAdds(me); break;
            case Step.bomb: takeShelter(me); break;
            case Step.surge: castSurge(me); break;
            case Step.drop: breakFloor(me); break;
            case Step.staticField:
                if (const target = riderTarget(me))
                {
                    Location at;
                    if (me.locationOf(target, at))
                        if (const surgeField = me.summon(field, at, 24_000))
                            hazards ~= surgeField;
                }
                break;
            case Step.pulse:
                if (!me.casting) // (a surge takes three seconds to cast)
                    me.castSelf(57_432);
                break;
            case Step.berserk:
                me.sayText(34_057); // "%s goes into a berserker rage!"
                me.castSelf(47_008, triggered: true);
                break;
            case Step.boast:
                if (nearRaider(me)) // "Lesser beings, intruding here! ..." and the like
                    me.sayOneOf(31_759, 31_760, 31_761, 31_762, 31_763);
                break;
            case Step.submit: me.sayText(31_780); break; // "Submit!"
            case Step.quiet: break;
            case Step.checkGround:
                if (phase == Phase.ground && me.healthPercent <= 50)
                    takeFlight(me);
                break;
            case Step.checkRaid:
                if (!nearRaider(me))
                {
                    me.holdCombat(on: false);
                    me.evade();
                }
                break;
            }
        }

        private void clear(ref CreatureContext me)
        {
            steps.clear();
            foreach (disk; disks) // (a rider outlives its disk)
                if (const rider = me.passengerIn(disk, 0))
                    if (rider.isCreature)
                        me.despawn(rider);
            foreach (group; [vortexSeats, disks, hazards])
                foreach (actor; group)
                    me.despawn(actor);
            vortexSeats = disks = hazards = null;
            remaining = 0;
        }
        void on(ref CreatureContext me, const ref Reset e)
        {
            clear(me);
            foreach (drake; riders)
                me.despawn(drake);
            riders = null;
            phase = Phase.idle;
            steps.every(Step.boast, 60.seconds, 80.seconds);
            me.reactState(Reaction.passive);
            me.flying(on: true);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
            me.signalDungeon(wipe);
        }
        void on(ref CreatureContext me, const ref Died e) { clear(me); }
    }

    /// In the larger raid his surge takes three of the drakes (never their riders).
    @spell("spell_wrath_malygos_surge_of_power") @spellIds(surgeSky25)
    struct SurgeOfPower
    {
        enum uint beams = 3;

        void on(ref SpellContext s, const ref TargetChecked e)
        {
            if (e.target.isPlayer)
                s.exclude();
            s.keepAtMost(beams);
        }
    }

    /// A Scion's barrage goes at one raider who is not under one already, and strikes as it arrives.
    @spell("spell_wrath_scion_arcane_barrage") @spellIds(scionBarrage)
    struct ScionBarrage
    {
        void on(ref SpellContext s, const ref TargetChecked e)
        {
            if (!e.target.isPlayer || s.hasAura(e.target, barrageHit))
                s.exclude();
            s.keepAtMost(1);
        }

        void on(ref SpellContext s, const ref EffectHit e)
        {
            s.consume();
            s.castSpell(e.caster, barrageHit, e.target);
        }
    }

    @creature("npc_wrath_malygos_vortex")
    struct Vortex
    {
        enum Step : ubyte { orbit }
        Schedule!Step steps;
        float angle;

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != spin || e.from.entry != malygos)
                return;
            angle = cast(float)e.value * 0.25f;
            me.reactState(Reaction.passive);
            me.flying(on: true);
            steps.every(Step.orbit, 800.msecs);
        }

        void on(ref CreatureContext me, Step step)
        {
            angle += 0.9f;
            Location at = center;
            at.x += 8 * cos(angle);
            at.y += 8 * sin(angle);
            at.z += 11;
            me.moveNow(at, 1);
        }
    }

    @creature("npc_wrath_power_spark")
    struct PowerSpark
    {
        enum Step : ubyte { seek }
        Schedule!Step steps;
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.melee(on: false);
            steps.every(Step.seek, 500.msecs);
        }
        void on(ref CreatureContext me, Step step)
        {
            if (const dragon = me.creatureNearby(malygos, 110))
            {
                if (me.distanceTo(dragon) < 3)
                {
                    me.castSpell(sparkBuff, dragon, triggered: true);
                    me.despawn(1);
                }
                else
                {
                    Location at;
                    if (me.locationOf(dragon, at))
                        me.moveTo(at, 1);
                }
            }
        }
        void on(ref CreatureContext me, const ref Died e)
        {
            steps.clear();
            me.castSelf(55_852, triggered: true);
        }
    }

    @creature("npc_wrath_malygos_lord_hover_disk", "npc_wrath_malygos_scion_hover_disk")
    struct HoverDisk
    {
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.flying(on: true);
        }
        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != releasedDisk)
                return;
            me.setFaction(Faction.friendly);
            me.npcFlags(0x0100_0000);
            me.unitFlags(UnitFlag.uninteractible, set: false);
            Location at = me.location;
            at.z = center.z + 1;
            me.moveNow(at, 1);
        }
    }

    @creature("npc_wrath_nexus_lord", "npc_wrath_scion_of_eternity")
    struct DiskRider
    {
        enum Step : ubyte { engage, bolts, haste }
        Schedule!Step steps;
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
            steps.after(Step.engage, 800.msecs);
        }
        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.engage:
                me.zoneCombat();
                if (const target = me.selectTarget(Pick.random, PickFilter.player))
                    me.attack(target);
                if (me.self.entry == lord)
                    steps.every(Step.bolts, 4.seconds, 7.seconds);
                else
                    steps.every(Step.bolts, 14.seconds, 9.seconds);
                if (me.self.entry == lord)
                    steps.every(Step.haste, 11.seconds);
                break;
            case Step.bolts: me.castSpell(me.self.entry == lord ? 57_058 : scionBarrage); break;
            case Step.haste: me.castSelf(57_060); break;
            }
        }
        void on(ref CreatureContext me, const ref Died e)
        {
            if (const disk = me.vehicleOf(me.self))
                me.signal(disk, releasedDisk);
            if (const boss = me.creatureNearby(malygos, 125))
                me.signal(boss, diskRiderDied);
        }
    }

    @creature("npc_wrath_wyrmrest_skytalon")
    struct Skytalon
    {
        enum Step : ubyte { restoreEnergy }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.flying(on: true);
            me.scriptedCharm(on: true);
            me.castSelf(60_534, triggered: true);
            steps.every(Step.restoreEnergy, 1.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            const energy = me.power(me.self, Power.energy);
            if (energy < 100)
                me.setPower(me.self, Power.energy, energy + 10);
        }
    }

    @creature("npc_wrath_static_field")
    struct StaticField
    {
        enum Step : ubyte { pulse }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.unitFlags(UnitFlag.uninteractible);
            steps.every(Step.pulse, 1.seconds);
        }

        void on(ref CreatureContext me, Step step) { me.castSelf(57_429, triggered: true); }
    }

    @creature("npc_wrath_arcane_overload")
    struct ArcaneOverload
    {
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.castSelf(56_432, triggered: true);
        }
    }
}
