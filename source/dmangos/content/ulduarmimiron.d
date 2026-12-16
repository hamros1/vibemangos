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
    private enum Tag spreadFlame = tag!"ulduar.mimiron_spread";
    private enum uint torsoEntry = 33_651, headEntry = 33_670, fire = 34_363, spread = 34_121, fireBot = 34_147;
    private enum uint mine = 34_362, rocket = 34_047, bombBot = 33_836, assaultBot = 34_057, junkBot = 33_855;
    private enum uint frostBomb = 34_149;
    private enum uint selfRepair = 64_383, boosted = 64_582, visual = 65_084, explosion = 65_085;
    private immutable Location ring = Location(2744.65f, 2569.46f, 364.397f, 3.14f);
    private enum uint[3] machineEntries = [baseEntry, torsoEntry, headEntry];

    immutable SpellRule[] spellRules = [
        SpellRule(63_631, pulsesOnCreature: true), SpellRule(63_677, pulsesOnCreature: true),
        SpellRule(64_533, pulsesOnCreature: true), SpellRule(65_085, pulsesOnCreature: true),
        SpellRule(63_666, explicitTargetEffects: 0b11), SpellRule(65_026, explicitTargetEffects: 0b11),
        SpellRule(63_387, explicitTargetEffects: 1), SpellRule(64_531, explicitTargetEffects: 1),
        SpellRule(64_348, explicitTargetEffects: 0b10), SpellRule(64_536, explicitTargetEffects: 0b10),
        SpellRule(64_561, pulsesOnCreature: true), SpellRule(63_274, pulsesOnCreature: true),
        SpellRule(64_444, summonsWildCreature: true),
    ];

    @creature("boss_wrath_mimiron")
    struct Mimiron
    {
        enum Phase : ubyte { idle, tank, torso, head, combined, won }
        enum Step : ubyte { next, repair, flames, extinguish, selfDestruct, watch, award }
        Schedule!Step steps;
        EntityRef[3] machines;
        EntityRef[] hazards;
        Phase phase;
        ubyte broken;
        bool hard;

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
                        steps.after(Step.next, 8.seconds);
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
                steps.every(Step.flames, 7.seconds, 24.seconds);
        }

        private void nextPhase(ref CreatureContext me)
        {
            phase = cast(Phase)(phase + 1);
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
                steps.after(Step.repair, 10.seconds);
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
                if (me.locationOf(nearby[pick], at))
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
                    if (const unit = me.summon(phase == Phase.torso ? frostBomb : fireBot, at, 13_000))
                        hazards ~= unit;
                break;
            case Step.selfDestruct:
                me.castSelf(visual, triggered: true);
                me.castSelf(explosion, triggered: true);
                break;
            case Step.watch:
                if (!nearestRaider(me))
                    resetFight(me);
                break;
            case Step.award:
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
        enum Step : ubyte { primary, secondary, third, lift, rockets, laser, plasma }
        Schedule!Step steps;
        EntityRef engineer;
        EntityRef[] summons;
        bool running, together, damaged;
        ubyte mode;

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

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == magnet && entry == headEntry && running && !together)
            {
                me.flying(on: false);
                me.teleport(ring);
                me.castSelf(64_438, triggered: true);
                steps.after(Step.lift, 10.seconds);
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
                steps.every(Step.laser, 30.seconds, 38.seconds);
            }
            static if (entry == headEntry)
                me.flying(on: true);
        }

        void on(ref CreatureContext me, const ref Damaged e)
        {
            if (!running || e.after != 0)
                return;
            damaged = true;
            halt(me);
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
            if (together)
                me.castSelf(selfRepair, triggered: true);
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
            }
            else static if (entry == torsoEntry)
            {
                if (step == Step.primary)
                    aim(me, together ? (mode ? 64_536 : 64_348) : (mode ? 64_531 : 63_387));
                else if (step == Step.secondary)
                    me.castSelf(mode ? 64_533 : 63_677);
                else if (step == Step.rockets)
                    summonAtHero(me, rocket, 7000);
                else if (step == Step.laser)
                    me.castSelf(63_274);
            }
            else
            {
                if (step == Step.primary)
                    aim(me, mode ? 64_535 : 63_689);
                else if (step == Step.secondary)
                    spawnBot(me, me.random(2) ? assaultBot : junkBot);
                else if (step == Step.third)
                    spawnBot(me, bombBot);
                else if (step == Step.lift)
                {
                    Location at = ring;
                    at.z += 12;
                    me.teleport(at);
                    me.flying(on: true);
                }
            }
        }

        private void aim(ref CreatureContext me, uint spell)
        {
            if (const target = me.selectTarget(Pick.random, PickFilter.player))
                me.castSpell(spell, target);
        }

        private void summonAtHero(ref CreatureContext me, uint add, uint duration)
        {
            Location at;
            if (const player = me.selectTarget(Pick.random, PickFilter.player))
                if (me.locationOf(player, at))
                    if (const spawned = me.summon(add, at, duration))
                        summons ~= spawned;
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

    @creature("npc_wrath_magnetic_core")
    struct MagneticCore
    {
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.castSelf(64_436, triggered: true);
            if (const head = me.creatureNearby(headEntry, 50))
                me.signal(head, magnet);
            me.despawn(10_000);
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
            if (distance < 3)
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
