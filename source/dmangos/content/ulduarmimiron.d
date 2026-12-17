/// Mimiron's three machines, their simultaneous shutdown, and Emergency Mode.
module dmangos.content.ulduarmimiron;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.ulduar : raidMode;
    import dmangos.content.ulduarkologarn : kologarnState;

    package enum uint mimironEntry = 33_350, baseEntry = 33_432;
    package enum Tag mimironState = tag!"ulduar.mimiron", mimironHard = tag!"ulduar.mimiron_hard";
    private enum Tag activate = tag!"ulduar.mimiron_activate", machineDown = tag!"ulduar.mimiron_machine_down";
    private enum Tag emergency = tag!"ulduar.mimiron_emergency", magnet = tag!"ulduar.mimiron_magnet";
    private enum Tag spreadFlame = tag!"ulduar.mimiron_spread", raiderFell = tag!"ulduar.mimiron_raider_fell";
    private enum uint computer = 34_143;
    private enum uint torsoEntry = 33_651, headEntry = 33_670, fire = 34_363, spread = 34_121, fireBot = 34_147;
    private enum uint mine = 34_362, rocket = 34_047, bombBot = 33_836, assaultBot = 34_057, junkBot = 33_855;
    private enum uint frostBomb = 34_149;
    private enum uint spinningUp = 63_414, laserBarrage = 63_274, rapidBurst = 63_382;
    private enum uint[2] burstCannons = [63_387, 64_019];
    private enum uint suppressRoom = 64_570, suppressNear = 65_192, magneticField = 64_668, bombBotBlast = 63_801;
    private enum uint magneticCore = 64_436;
    private enum uint selfRepair = 64_383, boosted = 64_582, visual = 65_084, explosion = 65_085;
    private immutable Location ring = Location(2744.65f, 2569.46f, 364.397f, 3.14f);
    private enum uint[3] machineEntries = [baseEntry, torsoEntry, headEntry];

    immutable SpellRule[] spellRules = [
        SpellRule(magneticCore, explicitTargetEffects: 0b10),
        SpellRule(63_631, pulsesOnCreature: true), SpellRule(63_677, pulsesOnCreature: true),
        SpellRule(64_533, pulsesOnCreature: true), SpellRule(65_085, pulsesOnCreature: true),
        SpellRule(63_666, explicitTargetEffects: 0b11), SpellRule(65_026, explicitTargetEffects: 0b11),
        SpellRule(63_387, explicitTargetEffects: 1), SpellRule(64_531, explicitTargetEffects: 1),
        SpellRule(64_019, explicitTargetEffects: 1), SpellRule(64_532, explicitTargetEffects: 1),
        SpellRule(rapidBurst, pulsesOnCreature: true),
        SpellRule(64_348, explicitTargetEffects: 0b10), SpellRule(64_536, explicitTargetEffects: 0b10),
        SpellRule(64_561, pulsesOnCreature: true), SpellRule(laserBarrage, pulsesOnCreature: true),
        SpellRule(64_444, summonsWildCreature: true),
        SpellRule(spinningUp, pulsesOnCreature: false), SpellRule(visual, pulsesOnCreature: false),
        SpellRule(64_064, pulsesOnCreature: false),
    ];

    @creature("boss_wrath_mimiron")
    struct Mimiron
    {
        enum Phase : ubyte { idle, tank, torso, head, combined, won }
        enum Step : ubyte { next, repair, flames, extinguish, selfDestruct, watch, award, explain, introduce, countdown, quiet }
        Schedule!Step steps;
        EntityRef[3] machines;
        EntityRef[] hazards;
        Phase phase;
        ubyte broken, minutes; // minutes: what the Computer says is left
        bool hard;

        /// Of a player's death, in each phase from the first machine on.
        private enum uint[2][4] boasts = [[34_299, 34_300], [34_301, 34_302], [34_303, 34_304], [34_448, 34_449]];
        /// As each machine fails, and as the next goes into service.
        private enum uint[3] results = [33_638, 33_668, 33_966], services = [33_639, 33_669, 34_033];

        private void computerSays(ref CreatureContext me, uint text)
        {
            if (const voice = me.creatureNearby(computer, 100))
                me.sayAs(voice, text);
        }

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
            me.melee(on: false);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == spreadFlame && e.from.entry == spread && hard && phase != Phase.won)
            {
                hazards ~= e.from;
                return;
            }
            if (e.id == emergency && e.from.isGameObject && phase == Phase.idle)
            {
                hard = true;
                if (nearestRaider(me))
                    start(me);
                return;
            }
            if (e.id == raiderFell && phase >= Phase.tank && phase <= Phase.combined && !steps.pending(Step.quiet))
            {
                me.sayOneOf(boasts[phase - Phase.tank]);
                steps.after(Step.quiet, 6.seconds);
                return;
            }
            if (e.id != machineDown || phase == Phase.won)
                return;
            if (phase == Phase.idle && e.from.entry == baseEntry)
            {
                if (nearestRaider(me))
                    start(me);
                return;
            }
            foreach (i, machine; machines)
                if (e.from == machine)
                {
                    if (phase == Phase.combined)
                        disablePart(me, i);
                    else if (i + 1 == phase)
                    {
                        steps.after(Step.introduce, 2.seconds);
                        steps.after(Step.next, 8.seconds);
                    }
                    return;
                }
        }

        private void start(ref CreatureContext me)
        {
            machines[0] = me.creatureNearby(baseEntry, 75);
            if (!machines[0] || me.askDungeon(kologarnState) != EncounterState.done)
                return;
            phase = Phase.tank;
            me.signalDungeon(mimironState, EncounterState.inProgress);
            me.signal(machines[0], activate, hard ? 2 : 0);
            steps.every(Step.watch, 1.seconds);
            steps.after(Step.selfDestruct, hard ? 600.seconds : 900.seconds);
            if (hard)
            {
                steps.every(Step.flames, 7.seconds, 24.seconds);
                computerSays(me, 34_268); // "Self-destruct sequence initiated."
                minutes = 10;
                steps.every(Step.countdown, 3.seconds, 60.seconds);
                me.sayText(34_244); // "Now, why would you go and do something like that? ..."
            }
            else
            {
                me.sayText(34_298); // "Oh, my! I wasn't expecting company! The workshop is such a mess! How embarrassing!"
                steps.after(Step.explain, 8.seconds);
            }
        }

        private void nextPhase(ref CreatureContext me)
        {
            phase = cast(Phase)(phase + 1);
            me.sayText(services[phase - Phase.torso]);
            if (phase == Phase.combined)
            {
                foreach (part; machines)
                    me.signal(part, activate, hard ? 3 : 1);
                return;
            }
            const i = cast(size_t)phase - 1;
            Location at = ring;
            if (phase == Phase.head)
                at.z += 12;
            machines[i] = me.summon(machineEntries[i], at);
            me.signal(machines[i], activate, hard ? 2 : 0);
            if (phase == Phase.torso && hard)
                steps.every(Step.extinguish, 19.seconds, 28.seconds);
        }

        private void disablePart(ref CreatureContext me, size_t i)
        {
            if (!broken)
                steps.after(Step.repair, 15.seconds); // Self Repair's cast
            broken |= cast(ubyte)(1u << i);
            if (broken == 0b111)
            {
                phase = Phase.won;
                steps.clear();
                steps.after(Step.award, 1.msecs);
            }
        }

        private EntityRef nearestRaider(ref CreatureContext me)
        {
            EntityRef[25] nearby;
            return me.playersNear(75, nearby[]) ? nearby[0] : EntityRef.init;
        }

        private void seedFlames(ref CreatureContext me)
        {
            EntityRef[25] nearby;
            auto count = me.playersNear(75, nearby[]);
            foreach (i; 0 .. 3)
            {
                if (!count)
                    break;
                const pick = me.random(cast(uint)count);
                Location at;
                if (!tooManyFlames(me) && me.locationOf(nearby[pick], at))
                    if (const flame = me.summon(fire, at, 120_000))
                        hazards ~= flame;
                nearby[pick] = nearby[--count];
            }
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.next: nextPhase(me); break;
            case Step.explain: me.sayText(33_636); break; // "We haven't much time, friends! You're going to help me ..."
            case Step.introduce: me.sayText(results[phase - Phase.tank]); break;
            case Step.countdown:
                // "This area will self-destruct in ten minutes." and so on to one, then "Self-destruct sequence finalized."
                enum uint[11] left = [34_279, 34_278, 34_277, 34_276, 34_275, 34_274, 34_273, 34_280, 34_281, 34_282,
                    34_283];
                computerSays(me, left[minutes]);
                if (minutes == 0)
                    steps.cancel(Step.countdown);
                else
                    --minutes;
                break;
            case Step.quiet: break;
            case Step.repair:
                foreach (i, part; machines)
                    if (broken & (1u << i))
                        me.signal(part, activate, hard ? 3 : 1);
                broken = 0;
                break;
            case Step.flames: seedFlames(me); break;
            case Step.extinguish:
                Location at;
                if (me.locationOf(nearestRaider(me), at))
                    if (const unit = me.summon(phase == Phase.head ? fireBot : frostBomb, at, 13_000))
                        hazards ~= unit;
                break;
            case Step.selfDestruct:
                me.sayText(34_305); // "Oh, my! It would seem that we are out of time, my friends!"
                me.castSelf(visual, triggered: true);
                me.castSelf(explosion, triggered: true);
                break;
            case Step.watch:
                if (!nearestRaider(me))
                    resetFight(me);
                break;
            case Step.award:
                me.sayText(34_086); // "It would appear that I've made a slight miscalculation. ..."
                if (hard)
                    computerSays(me, 34_284); // "Self-destruct sequence terminated. Override code A905."
                me.signalDungeon(mimironHard, hard ? 1 : 0);
                me.signalDungeon(mimironState, EncounterState.done);
                foreach (part; machines)
                    if (part)
                        me.despawn(part);
                clearFlames(me);
                break;
            }
        }

        private void resetFight(ref CreatureContext me)
        {
            steps.clear();
            foreach (part; machines[1 .. $])
                if (part)
                    me.despawn(part);
            if (machines[0])
                me.signal(machines[0], activate, -1);
            clearFlames(me);
            broken = 0;
            hard = false;
            phase = Phase.idle;
            machines[] = EntityRef.init;
            me.signalDungeon(mimironState, EncounterState.notStarted);
        }

        private void clearFlames(ref CreatureContext me)
        {
            foreach (hazard; hazards)
                me.despawn(hazard);
            hazards = null;
        }
    }

    private mixin template Machine(uint entry)
    {
        enum Step : ubyte { primary, secondary, third, lift, rockets, laser, barrage, sweep, plasma, suppress, follow }
        Schedule!Step steps;
        EntityRef engineer;
        EntityRef[] summons;
        bool running, together, damaged;
        ubyte mode;
        float aimedAt = 0, sweep = 0; // the cannons' facing, and how far each pulse of the barrage turns it

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.deathPrevention(on: true);
            me.reactState(Reaction.passive);
            me.melee(on: false);
            static if (entry == baseEntry)
            {
                me.reactState(Reaction.defensive);
                me.unitFlags(UnitFlag.uninteractible, set: false);
            }
            else
                me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.uninteractible);
        }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            static if (entry == baseEntry)
                if (!running && !damaged && me.askDungeon(mimironState) == EncounterState.notStarted)
                    if (const director = me.creatureNearby(mimironEntry, 100))
                        me.signal(director, machineDown);
        }

        void on(ref CreatureContext me, const ref KilledUnit e)
        {
            if (e.victim.isPlayer && engineer)
                me.signal(engineer, raiderFell);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == magnet && entry == headEntry && running && !together)
            {
                Location at = me.location;
                at.z = ring.z;
                me.interrupt();
                me.flying(on: false);
                me.teleport(at);
                me.castSelf(64_438, triggered: true);
                steps.after(Step.lift, 20.seconds); // (the core's own time)
                return;
            }
            if (e.id != activate || e.from.entry != mimironEntry)
                return;
            engineer = e.from;
            if (e.value < 0)
            {
                damaged = false;
                halt(me);
                me.removeAura(me.self, boosted);
                me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc | UnitFlag.uninteractible, set: false);
                me.evade();
                me.setOwnHealth(me.maxHealth);
                me.reactState(Reaction.defensive); // the next pull starts the fight again
                return;
            }
            configure(me, (e.value & 1) != 0, (e.value & 2) != 0);
        }

        private void configure(ref CreatureContext me, bool combined, bool hard)
        {
            together = combined;
            mode = cast(ubyte)(me.askDungeon(raidMode) & 1);
            damaged = false;
            running = true;
            steps.clear();
            me.removeAura(me.self, selfRepair);
            me.unitFlags(UnitFlag.uninteractible | UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
            me.setOwnHealth(combined ? me.maxHealth / 2 : me.maxHealth);
            if (hard)
                me.castSelf(boosted, triggered: true);
            Location at = ring;
            static if (entry == headEntry)
                at.z += combined ? 8 : 12;
            else static if (entry == torsoEntry)
                at.z += combined ? 4 : 0;
            me.teleport(at);
            me.reactState(Reaction.aggressive);
            me.combatMovement(on: entry == baseEntry);
            me.melee(on: entry == baseEntry);
            me.zoneCombat();
            steps.every(Step.primary, 4.seconds, entry == headEntry ? 3.seconds : 10.seconds);
            if (entry != headEntry || !combined)
                steps.every(Step.secondary, 11.seconds, 23.seconds);
            if (entry == baseEntry || (entry == headEntry && !combined))
                steps.every(Step.third, 14.seconds, 28.seconds);
            if (entry == baseEntry && !combined)
                steps.every(Step.plasma, 16.seconds, 28.seconds);
            static if (entry == torsoEntry)
            {
                steps.every(Step.rockets, 13.seconds, 21.seconds);
                steps.every(Step.laser, 30.seconds, 60.seconds);
                if (hard && !combined)
                    steps.every(Step.suppress, 6.seconds, 11.seconds);
            }
            static if (entry == baseEntry)
                if (hard && !combined)
                    steps.after(Step.suppress, 60.seconds);
            static if (entry == headEntry)
            {
                me.flying(on: true);
                if (!combined)
                    steps.every(Step.follow, 2.seconds);
            }
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (!running || e.after != 0)
                return;
            damaged = true;
            halt(me);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
            if (together)
                me.castSelf(selfRepair); // fifteen seconds: all three must be down within them
            me.signal(engineer, machineDown);
        }

        private void halt(ref CreatureContext me)
        {
            running = false;
            steps.clear();
            me.interrupt();
            me.melee(on: false);
            me.combatMovement(on: false);
            me.reactState(Reaction.passive);
            foreach (summon; summons)
                me.despawn(summon);
            summons = null;
        }

        void on(ref CreatureContext me, Step step)
        {
            static if (entry == baseEntry)
            {
                if (step == Step.primary && !together)
                    aim(me, mode ? 65_026 : 63_666);
                else if (step == Step.secondary)
                    me.castSelf(63_631);
                else if (step == Step.third)
                    dropMines(me);
                else if (step == Step.plasma)
                    me.castSpell(mode ? 64_529 : 62_997);
                else if (step == Step.suppress)
                {
                    if (me.casting || me.castSelf(suppressRoom) != ActionResult.ok)
                        steps.after(step, 1.seconds);
                    else
                        clearNearestFires(me, 100);
                }
            }
            else static if (entry == torsoEntry)
            {
                if (step == Step.sweep)
                {
                    turnCannons(me);
                    return;
                }
                if (step == Step.barrage)
                {
                    beginBarrage(me);
                    return;
                }
                if (steps.pending(Step.barrage) || steps.pending(Step.sweep))
                    return; // the cannons are all it thinks of
                if (step == Step.primary && !together)
                    aim(me, rapidBurst);
                else if (step == Step.primary)
                    aim(me, mode ? 64_536 : 64_348);
                else if (step == Step.suppress)
                {
                    me.castSelf(suppressNear, triggered: true);
                    clearNearestFires(me, 10);
                }
                else if (step == Step.secondary)
                    me.castSelf(mode ? 64_533 : 63_677);
                else if (step == Step.rockets)
                    launchRocket(me);
                else if (step == Step.laser)
                {
                    me.interrupt();
                    me.castSelf(spinningUp);
                    steps.after(Step.barrage, 4.seconds);
                }
            }
            else
            {
                if (step != Step.lift && steps.pending(Step.lift))
                    return; // (a Magnetic Core holds it down)
                if (step == Step.follow)
                    hoverOver(me);
                else if (step == Step.primary)
                    aim(me, mode ? 64_535 : 63_689);
                else if (step == Step.secondary)
                    spawnBot(me, me.random(2) ? assaultBot : junkBot);
                else if (step == Step.third)
                    spawnBot(me, bombBot);
                else if (step == Step.lift)
                {
                    Location at = me.location;
                    at.z = ring.z + 12;
                    me.teleport(at);
                    me.flying(on: true);
                }
            }
        }

        /// The cannons have spun up for four seconds where all could see them point: they fire, turning one way.
        private void beginBarrage(ref CreatureContext me)
        {
            enum float halfCircle = 3.1415927f;
            enum pulses = 40; // a quarter of a second apart, for ten seconds

            aimedAt = me.location.orientation;
            sweep = (me.random(2) ? halfCircle : -halfCircle) / pulses;
            if (!me.hasAura(me.self, laserBarrage))
            {
                me.interrupt();
                me.castSelf(laserBarrage);
            }
            steps.every(Step.sweep, 250.msecs);
        }

        private void turnCannons(ref CreatureContext me)
        {
            if (!me.hasAura(me.self, laserBarrage))
            {
                steps.cancel(Step.sweep);
                return;
            }
            aimedAt += sweep;
            me.faceAngle(aimedAt);
        }

        private void aim(ref CreatureContext me, uint spell)
        {
            if (const target = me.selectTarget(Pick.random, PickFilter.player))
                me.castSpell(spell, target);
        }

        /// A Rocket Strike at one who stands away from it, if there is any.
        private void launchRocket(ref CreatureContext me)
        {
            Location at;
            auto player = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notInMelee);
            if (!player)
                player = me.selectTarget(Pick.random, PickFilter.player);
            if (player && me.locationOf(player, at))
                if (const spawned = me.summon(rocket, at, 7000))
                    summons ~= spawned;
        }

        /// The Aerial Command Unit goes after the one it is angry with, keeping its height.
        private void hoverOver(ref CreatureContext me)
        {
            enum float close = 5;

            Location at;
            if (me.casting || !me.locationOf(me.victim, at) || at.distanceSq2d(me.location) <= close * close)
                return;
            at.z = ring.z + 12;
            me.moveNow(at, 1);
        }

        private void spawnBot(ref CreatureContext me, uint entry)
        {
            Location at = ring;
            at.x += cast(int)me.random(31) - 15;
            at.y += cast(int)me.random(31) - 15;
            if (const bot = me.summon(entry, at))
            {
                summons ~= bot;
                if (const player = me.selectTarget(Pick.random, PickFilter.player))
                    me.attack(bot, player);
            }
        }

        private void dropMines(ref CreatureContext me)
        {
            import std.math : cos, sin;

            const center = me.location;
            foreach (i; 0 .. 10)
            {
                Location at = center;
                const angle = 6.283185f * i / 10;
                at.x += 8 * cos(angle);
                at.y += 8 * sin(angle);
                if (const placed = me.summon(mine, at, 36_000))
                    summons ~= placed;
            }
        }
    }

    @creature("boss_wrath_leviathan_mk_ii")
    struct Tank { mixin Machine!baseEntry; }
    @creature("boss_wrath_vx_001")
    struct Torso { mixin Machine!torsoEntry; }
    @creature("boss_wrath_aerial_command_unit")
    struct Head { mixin Machine!headEntry; }

    /// Rapid Burst: each half second one of VX-001's two cannons fires at the one it picked, in turn.
    @spell("spell_wrath_vx_001_rapid_burst") @spellIds(rapidBurst)
    struct RapidBurst
    {
        void on(ref SpellContext s, const ref AuraTicked e)
        {
            if (e.effect == 0 && e.target != e.caster)
                s.castSpell(e.caster, burstCannons[e.tick & 1], e.target);
        }
    }

    /// "If the Bomb Bot reaches its target", or dies on the way, it blows up.
    @creature("npc_wrath_bomb_bot")
    struct BombBot
    {
        enum Step : ubyte { reach }
        Schedule!Step steps;
        bool spent;

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            me.melee(on: false);
            steps.every(Step.reach, 1500.msecs, 250.msecs);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (me.victim && me.distanceTo(me.victim) <= 3)
                me.die();
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            if (spent)
                return;
            spent = true;
            steps.clear();
            me.castSelf(bombBotBlast, triggered: true);
            me.despawn(2000);
        }
    }

    @creature("npc_wrath_assault_bot")
    struct AssaultBot
    {
        enum Step : ubyte { field }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref EnteredCombat e) { steps.every(Step.field, 14.seconds, 30.seconds); }
        void on(ref CreatureContext me, Step step) { me.castSpell(magneticField); }
        void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    }

    @creature("npc_wrath_magnetic_core")
    struct MagneticCore
    {
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            if (const head = me.creatureNearby(headEntry, 50))
            {
                me.castSpell(magneticCore, head, triggered: true); // half as much again of all damage to it
                me.signal(head, magnet);
            }
            me.despawn(20_000);
        }
    }

    @creature("npc_wrath_proximity_mine")
    struct ProximityMine
    {
        enum Step : ubyte { check }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.castSelf(65_345, triggered: true);
            steps.every(Step.check, 2.seconds, 300.msecs);
        }

        void on(ref CreatureContext me, Step step)
        {
            EntityRef[1] players;
            if (!me.playersNear(3, players[]))
                return;
            steps.clear();
            me.castSelf(63_009, triggered: true);
            me.despawn(1000);
        }
    }

    private mixin template TimedMachineHazard(uint warning, uint detonate, uint fuse, uint clearRadius = 0)
    {
        enum Step : ubyte { detonate }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.castSelf(warning, triggered: true);
            steps.after(Step.detonate, fuse.msecs);
        }

        void on(ref CreatureContext me, Step step)
        {
            me.castSelf(detonate, triggered: true);
            static if (clearRadius)
                clearNearestFires(me, clearRadius);
            me.despawn(1000);
        }
    }

    @creature("npc_wrath_mimiron_rocket")
    struct RocketStrike { mixin TimedMachineHazard!(64_064, 63_041, 4000); }

    @creature("npc_wrath_frost_bomb")
    struct FrostBomb { mixin TimedMachineHazard!(64_624, 64_626, 10_000, 30); }

    /// No more than seventy-five flames burn at a time.
    private bool tooManyFlames(ref CreatureContext me)
    {
        EntityRef[75] flames;
        const seeds = me.creaturesNearby(fire, 120, flames[]);
        return seeds + me.creaturesNearby(spread, 120, flames[]) >= flames.length;
    }

    private void clearNearestFires(ref CreatureContext me, float radius)
    {
        EntityRef[30] flames;
        foreach (entry; [fire, spread])
            foreach (flame; flames[0 .. me.creaturesNearby(entry, radius, flames[])])
                me.despawn(flame);
    }

    @creature("npc_wrath_emergency_fire_bot")
    struct FireBot
    {
        enum Step : ubyte { spray }
        Schedule!Step steps;
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.castSelf(64_616, triggered: true);
            steps.every(Step.spray, 2.seconds);
        }
        void on(ref CreatureContext me, Step step)
        {
            const flame = me.creatureNearby(spread, 10);
            if (flame)
                me.castSpell(64_619, flame, triggered: true);
            clearNearestFires(me, 10);
        }
    }

    @creature("npc_wrath_mimiron_emergency_fire")
    struct EmergencyFire
    {
        enum Step : ubyte { grow }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.castSelf(64_561, triggered: true);
            if (me.self.entry == fire)
                steps.every(Step.grow, 3.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            EntityRef[1] players;
            Location at;
            if (!me.playersNear(90, players[]) || !me.locationOf(players[0], at))
                return;
            const here = me.location;
            import std.math : sqrt;
            const distance = sqrt(here.distanceSq2d(at));
            if (distance < 3 || tooManyFlames(me))
                return;
            const portion = 3.5f / distance;
            at = Location(here.x + (at.x - here.x) * portion, here.y + (at.y - here.y) * portion, here.z);
            if (const child = me.summon(spread, at, 75_000))
            {
                me.signal(child, spreadFlame);
                steps.cancel(Step.grow);
            }
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != spreadFlame || me.self.entry != spread)
                return;
            if (const director = me.creatureNearby(mimironEntry, 110))
                me.signal(director, spreadFlame);
        }
    }

    @gameObject("go_wrath_mimiron_emergency_button")
    struct EmergencyButton
    {
        void on(ref GameObjectContext go, const ref ObjectUsed e)
        {
            go.consume();
            if (go.askDungeon(mimironState) != EncounterState.notStarted)
                return;
            if (const director = go.creatureNearby(mimironEntry, 105))
                go.signal(director, emergency);
        }
    }
}
