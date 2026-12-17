/// Flame Leviathan, the vehicle seats on its hull, and the siege's tower hazards.
module dmangos.content.ulduarleviathan;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.raidfeats : featMark;
    import dmangos.content.ulduarfeats : UlduarFeat;
    import dmangos.content.ulduar : flameLeviathan, leviathanState, raidMode, siegeTowers, siegeReady;

    private enum uint siegeEngine = 33_060, chopper = 33_062, demolisher = 33_109;
    private enum uint boardingSeat = 33_114, overloadDevice = 33_143;
    private enum uint mechanolift = 33_214, pyrite = 33_218;
    private enum uint pursued = 62_374, gatheringSpeed = 62_375, batteringRam = 62_376;
    private enum uint vents = 62_396, missileBarrage = 62_400, overload = 62_399, electroshock = 62_522;
    private enum uint shutdown = 62_475, ride = 46_598, napalm = 63_666;
    private enum uint grabCrate = 62_479, reloadAmmo = 62_473, grabbable = 62_495, mechanicSeat = 33_167;
    private enum uint loadIntoCatapult = 64_414, loadedIntoCatapult = 62_427, throwPassenger = 62_324;
    private enum uint passengerLoaded = 62_340;
    private enum uint[4] towerBuff = [64_482, 65_076, 65_077, 65_075];
    private enum uint[4] towerActor = [33_367, 33_365, 33_212, 33_370];
    private enum uint[4] towerStrike = [62_907, 62_912, 62_297, 62_910];
    private enum Tag circuitOverloaded = tag!"ulduar.overload_circuit";
    private enum Tag resetCircuit = tag!"ulduar.reset_circuit";
    private enum Tag turretDestroyed = tag!"ulduar.defense_turret_destroyed";
    private enum Tag reloadPyrite = tag!"ulduar.reload_pyrite";

    immutable VoiceRule[] voiceRules = [
        VoiceRule(flameLeviathan, kill: [33_507], death: [33_506]),
    ];

    immutable SpellRule[] spellRules = [
        SpellRule(pursued, explicitTargetEffects: 0b11),
        SpellRule(batteringRam, explicitTargetEffects: 0b111),
        SpellRule(overload, explicitTargetEffects: 0b11),
        SpellRule(vents, pulsesOnCreature: true),
        SpellRule(grabCrate, effectChances: [100, 0, 0], explicitTargetEffects: 1),
        SpellRule(loadIntoCatapult, effectChances: [0, 0, 0]),
        SpellRule(loadedIntoCatapult, explicitTargetEffects: 1),
    ];

    @creature("boss_wrath_flame_leviathan")
    struct FlameLeviathan
    {
        enum Step
            : ubyte { pursuit, ram, barrage, vents, accelerate, lifts, shutdown, resume, life, storm, frost, flame }
        Schedule!Step steps;
        EntityRef chased;
        ubyte overloads, mode;
        bool disabled;
        EntityRef[] hazards;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            if (!me.askDungeon(siegeReady))
            {
                me.evade();
                return;
            }
            mode = cast(ubyte) me.askDungeon(raidMode);
            me.signalDungeon(leviathanState, EncounterState.inProgress);
            me.tauntImmunity(on: true);
            me.zoneCombat();
            scheduleWeapons();
            steps.after(Step.shutdown, 150.seconds);
            steps.every(Step.lifts, 3.seconds, 12.seconds);
            const mask = me.askDungeon(siegeTowers);
            me.sayText(mask ? 33_491 : 33_487); // "Orbital countermeasures enabled." or "Hostile entities detected. ..."
            foreach (i, time; [140, 35, 105, 70])
                if (mask & (1u << i))
                {
                    me.castSelf(towerBuff[i], triggered: true);
                    steps.after(cast(Step)(Step.life + i), time.seconds);
                }
        }

        private void scheduleWeapons()
        {
            steps.every(Step.pursuit, 1.msecs, 35.seconds);
            steps.every(Step.ram, 2.seconds, 2.seconds);
            steps.every(Step.barrage, 3.seconds, 2.seconds);
            steps.every(Step.vents, 12.seconds, 20.seconds);
            steps.every(Step.accelerate, 15.seconds, 15.seconds);
        }

        void on(ref CreatureContext me, const ref SpellHit e)
        {
            if (e.spell == electroshock)
                me.interrupt();
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != circuitOverloaded || e.from.entry != overloadDevice || disabled || !me.inCombat)
                return;
            ++overloads;
            if (overloads == ((mode & 1) ? 4 : 2))
                steps.after(Step.shutdown, 4.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.pursuit: pickPursuit(me); break;
            case Step.ram:
                if (me.alive(chased) && me.distanceTo(chased) <= 30)
                    me.castSpell(batteringRam, chased, triggered: true);
                break;
            case Step.barrage: me.castSelf(missileBarrage, triggered: true); break;
            case Step.vents: me.castSelf(vents); break;
            case Step.accelerate: me.castSelf(gatheringSpeed, triggered: true); break;
            case Step.lifts: launchMechanolift(me); break;
            case Step.shutdown: stopWeapons(me); break;
            case Step.resume: resumeWeapons(me); break;
            case Step.life:
            case Step.storm:
            case Step.frost:
            case Step.flame:
                callTower(me, cast(size_t) step - Step.life);
                break;
            }
        }

        private void pickPursuit(ref CreatureContext me)
        {
            EntityRef[25] nearby, vehicles;
            size_t count;
            foreach (player; nearby[0 .. me.playersNear(180, nearby[])])
            {
                const carrier = me.vehicleOf(player);
                switch (carrier.entry)
                {
                case siegeEngine:
                case demolisher:
                case chopper:
                    import std.algorithm.searching : canFind;

                    if (carrier != chased && !vehicles[0 .. count].canFind(carrier))
                        vehicles[count++] = carrier;
                    break;
                default:
                    break;
                }
            }
            const previous = chased;
            if (count)
                chased = vehicles[me.random(cast(uint) count)];
            else if (!me.alive(chased))
                chased = me.selectTarget(Pick.random, PickFilter.player);
            if (!chased)
            {
                me.fixate(EntityRef.init);
                return;
            }
            if (previous && previous != chased)
                me.removeOwnAura(previous, pursued);
            me.fixate(chased);
            me.attack(chased);
            me.castSpell(pursued, chased, triggered: true);
            me.sayOneOf(33_488, 33_489, 33_490); // "Threat re-evaluated. ..." and the like
            const driver = chased.isPlayer ? chased : me.passengerIn(chased, 0);
            if (driver.isPlayer)
                me.sayText(33_502, driver); // "%s pursues $n."
        }

        private void stopWeapons(ref CreatureContext me)
        {
            disabled = true;
            overloads = 0;
            foreach (step; [Step.pursuit, Step.ram, Step.barrage, Step.vents, Step.accelerate])
                steps.cancel(step);
            me.interrupt();
            me.removeAura(me.self, gatheringSpeed);
            me.removeAura(me.self, overload);
            me.castSelf(shutdown, triggered: true);
            me.signalDungeon(featMark, UlduarFeat.shutdown);
            me.sayOneOf(33_503, 33_504, 33_505); // "System malfunction. Diverting power to support systems." and the like
            me.sayText(33_304);                  // "%s's circuits overloaded."
            me.rooted(on: true);
            me.melee(on: false);
            me.combatMovement(on: false);
            steps.after(Step.resume, 20.seconds);
        }

        private void resumeWeapons(ref CreatureContext me)
        {
            disabled = false;
            me.sayText(33_538); // "Automatic repair sequence initiated."
            me.rooted(on: false);
            me.removeAura(me.self, shutdown);
            me.melee(on: true);
            me.combatMovement(on: true);
            refreshSeats(me);
            scheduleWeapons();
            steps.after(Step.shutdown, 150.seconds);
        }

        private void refreshSeats(ref CreatureContext me)
        {
            foreach (ubyte i; 2 .. 6)
                if (const seat = me.passengerIn(me.self, i))
                    me.signal(seat, resetCircuit);
        }

        private void launchMechanolift(ref CreatureContext me)
        {
            EntityRef[8] lifts;
            if (me.creaturesNearby(mechanolift, 90, lifts[]) >= lifts.length)
                return;
            auto at = me.location;
            at.x += cast(int) me.random(61) - 30;
            at.y += cast(int) me.random(61) - 30;
            at.z += 38;
            if (const lift = me.summon(mechanolift, at, 45_000))
                hazards ~= lift;
        }

        private void callTower(ref CreatureContext me, size_t i)
        {
            enum uint[4] count = [4, 7, 7, 1];
            enum uint[4] online = [33_497, 33_499, 33_493, 33_495]; // "Freya's Ward online. Acquiring target." ...
            me.sayText(online[i]);
            auto center = me.location;
            foreach (j; 0 .. count[i])
            {
                auto at = center;
                at.x += cast(int) me.random(77) - 38;
                at.y += cast(int) me.random(91) - 45;
                if (const hazard = me.summon(towerActor[i], at, i == 0 ? 180_000 : 25_000))
                    hazards ~= hazard;
            }
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            clearBattle(me);
            refreshSeats(me);
            me.signalDungeon(leviathanState, EncounterState.notStarted);
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            foreach (ubyte i; 2 .. 6)
                if (const seat = me.passengerIn(me.self, i))
                    me.despawn(seat);
            clearBattle(me);
        }

        private void clearBattle(ref CreatureContext me)
        {
            steps.clear();
            disabled = false;
            overloads = 0;
            me.rooted(on: false);
            me.melee(on: true);
            me.combatMovement(on: true);
            me.tauntImmunity(on: false);
            me.fixate(EntityRef.init);
            if (chased)
                me.removeOwnAura(chased, pursued);
            chased = EntityRef.init;
            foreach (actor; hazards)
                me.despawn(actor);
            hazards = null;
            foreach (aura; towerBuff)
                me.removeAura(me.self, aura);
            me.removeAura(me.self, shutdown);
            me.removeAura(me.self, gatheringSpeed);
        }
    }

    @creature("npc_wrath_flame_leviathan_seat")
    struct BoardingSeat
    {
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
        }

        void on(ref CreatureContext me, const ref VehiclePassengerChanged e)
        {
            if (e.seat != 0)
                return;
            const turret = me.passengerIn(me.self, 1);
            if (e.boarded)
            {
                me.unitFlags(UnitFlag.uninteractible);
                me.sayAs(me.vehicleOf(me.self), 33_501); // "Unauthorized entity attempting circuit overload. ..."
                if (turret && me.alive(turret))
                {
                    me.unitFlagsOf(turret, UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
                    me.attack(turret, e.player);
                }
            }
            else
            {
                me.unitFlags(UnitFlag.uninteractible, set: false);
                if (turret && me.alive(turret))
                    me.unitFlagsOf(turret, UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
            }
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != resetCircuit || e.from != me.vehicleOf(me.self))
                return;
            me.refillVehicleAccessories(me.self);
            if (const device = me.passengerIn(me.self, 2))
                me.signal(device, resetCircuit);
        }

        void on(ref CreatureContext me, const ref Unsummoned e)
        {
            me.removeAura(me.self, ride);
            foreach (ubyte slot; 1 .. 3)
                if (const child = me.passengerIn(me.self, slot))
                    me.despawn(child);
        }
    }

    @creature("npc_wrath_overload_control_device")
    struct OverloadControlDevice
    {
        enum Step : ubyte { rearm }
        Schedule!Step steps;
        bool used;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.unitFlags(UnitFlag.uninteractible);
        }

        void on(ref CreatureContext me, const ref SpellClicked e)
        {
            me.consume();
            const seat = me.vehicleOf(me.self);
            if (used || seat.entry != boardingSeat || me.vehicleOf(e.player) != seat)
                return;
            const boss = me.vehicleOf(seat);
            const turret = me.passengerIn(seat, 1);
            if (boss.entry != flameLeviathan || me.askDungeon(leviathanState) != EncounterState.inProgress
                || (turret && me.alive(turret)))
                return;
            used = true;
            me.unitFlags(UnitFlag.uninteractible);
            me.castSpell(overload, boss, triggered: true);
            me.signal(boss, circuitOverloaded);
            me.removeAura(seat, ride);
            if (me.askDungeon(raidMode) & 1)
                steps.after(Step.rearm, 15.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (used && me.askDungeon(leviathanState) == EncounterState.inProgress)
            {
                me.refillVehicleAccessories(me.vehicleOf(me.self));
                used = false;
            }
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            const seat = me.vehicleOf(me.self);
            if (e.id == resetCircuit && e.from == seat)
            {
                used = false;
                steps.clear();
                me.unitFlags(UnitFlag.uninteractible);
            }
            else if (e.id == turretDestroyed && me.vehicleOf(e.from) == seat)
                me.unitFlags(UnitFlag.uninteractible, set: false);
        }
    }

    @creature("boss_wrath_flame_leviathan_turret")
    struct LeviathanCannon
    {
        enum Step : ubyte { fire }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e) { steps.every(Step.fire, 5.seconds); }

        void on(ref CreatureContext me, Step step)
        {
            if (me.askDungeon(leviathanState) != EncounterState.inProgress)
                return;
            EntityRef[25] targets;
            const count = me.playersNear(90, targets[]);
            if (!count)
                return;
            const target = targets[me.random(cast(uint) count)];
            const vehicle = me.vehicleOf(target);
            if (vehicle.entry != boardingSeat)
                me.castSpell(napalm, vehicle ? vehicle : target, triggered: true);
        }
    }

    @creature("npc_wrath_leviathan_defense_turret")
    struct DefenseTurret
    {
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            const seat = me.vehicleOf(me.self);
            if (const device = me.passengerIn(seat, 2))
                me.signal(device, turretDestroyed);
        }
    }

    @creature("npc_wrath_mechanolift_304_a")
    struct Mechanolift
    {
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.flying(on: true);
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            auto at = me.location;
            at.z = 409.81f;
            me.summon(pyrite, at, 45_000);
        }
    }

    @creature("npc_wrath_pyrite_safety_container")
    struct PyriteContainer
    {
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.castSelf(grabbable, triggered: true);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != reloadPyrite)
                return;
            const vehicle = e.from.entry == mechanicSeat ? me.vehicleOf(e.from) : e.from;
            if (vehicle.entry == demolisher
                && me.castAs(vehicle, reloadAmmo, vehicle, triggered: true) == ActionResult.ok)
                me.despawn(1);
        }
    }

    @spell("spell_ulduar_grab_pyrite")
    @spellIds(grabCrate)
    struct GrabPyrite
    {
        void on(ref SpellContext s, const ref TargetChecked e)
        {
            if (e.target.entry != pyrite)
                s.exclude();
        }

        void on(ref SpellContext s, const ref EffectHit e)
        {
            if (e.effect == 0 && e.target.entry == pyrite)
                s.signal(e.target, reloadPyrite);
        }
    }

    @spell("spell_ulduar_load_catapult")
    @spellIds(loadIntoCatapult)
    struct LoadCatapult
    {
        void on(ref SpellContext s, const ref SpellFinished e)
        {
            if (e.caster.entry != mechanicSeat)
                return;
            const vehicle = s.vehicleOf(e.caster);
            const loader = s.passengerIn(e.caster, 0);
            if (vehicle.entry != demolisher || !loader.isPlayer || s.passengerIn(vehicle, 3))
                return;
            s.castCustom(loader, loadedIntoCatapult, vehicle, [4, 0, 0]);
            if (s.passengerIn(vehicle, 3) == loader)
                s.castSpell(vehicle, passengerLoaded, vehicle);
        }
    }

    @spell("spell_ulduar_throw_passenger")
    @spellIds(throwPassenger)
    struct ThrowPassenger
    {
        void on(ref SpellContext s, const ref EffectHit e)
        {
            if (e.caster.entry != demolisher || !e.aimed || e.value < 1 || e.value > 8)
                return;
            const rider = s.passengerIn(e.caster, cast(ubyte)(e.value - 1));
            if (!rider.isPlayer)
                return;
            EntityRef[8] nearby;
            EntityRef nearest;
            float distance = 10 * 10;
            foreach (seat; nearby[0 .. s.creaturesNearby(e.caster, boardingSeat, 110, nearby[])])
            {
                const boss = s.vehicleOf(seat);
                if (boss.entry != flameLeviathan || !s.inCombat(boss) || s.passengerIn(seat, 0)
                    || !s.passengerIn(seat, 2))
                    continue;
                const apart = s.location(seat).distanceSq2d(e.aim);
                if (apart < distance)
                {
                    nearest = seat;
                    distance = apart;
                }
            }
            if (nearest)
                s.castCustom(rider, ride, nearest, [1, 0, 0]);
            if (!nearest || s.vehicleOf(rider) != nearest)
                s.leapFromVehicle(rider, e.aim, 36);
            s.removeAura(e.caster, passengerLoaded);
        }
    }

    private mixin template TowerHazard(size_t index)
    {
        enum Step : ubyte { strike }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            steps.every(Step.strike, 3.seconds, index == 0 ? 18.seconds : 5.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (me.askDungeon(leviathanState) != EncounterState.inProgress)
            {
                me.despawn();
                return;
            }
            me.castSelf(towerStrike[index], triggered: true);
        }
    }

    @creature("npc_wrath_freya_s_ward")
    struct FreyasWard { mixin TowerHazard!0; }

    @creature("npc_wrath_thorim_s_hammer")
    struct ThorimsHammer { mixin TowerHazard!1; }

    @creature("npc_wrath_hodir_s_fury")
    struct HodirsFury { mixin TowerHazard!2; }

    @creature("npc_wrath_mimiron_s_inferno")
    struct MimironsInferno { mixin TowerHazard!3; }
}
