/// Icecrown Citadel (map 631), its lockout, and the Lower Spire.
module dmangos.content.icecrown;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;
import dmangos.scripting.encounter : between, retry;
import dmangos.scripting.state : appended, AppendedSince;

static if (isWotlk)
{
    package import dmangos.content.icecrowngunship : gunshipState;
    import dmangos.content.icecrowngunship : GunshipBattle, GunshipStep, gunshipDocked, gunshipFreeze, gunshipLaunch,
        gunshipOffering;
    import dmangos.content.icecrownfeats : CitadelFeat, CitadelFeats, gunshipCredit;
    import dmangos.content.raidfeats : featMark;
    import dmangos.content.icecrownplagueworks : Plagueworks, PlagueStep;
    import dmangos.content.icecrowncrimsonhall : CrimsonHall;
    import dmangos.content.icecrownweeklies : essenceCondition, ExecutionStep;
    import dmangos.content.icecrownthrone : FrozenThrone;
    import dmangos.content.icecrownfrostwing : Frostwing, lairTransporter, lairUnlocked;
    import dmangos.content.icecrownsvalna : frostwingStart;

    private enum uint npcMarrowgar = 36_612, npcColdflame = 36_672;
    private enum uint marrowgarEntrance = 201_857, icewallWest = 201_910, icewallEast = 201_911;
    package enum uint npcDeathwhisper = 36_855;
    private enum uint oratoryEntrance = 201_563, deathwhisperElevator = 202_220, riseGate = 201_825;
    private enum uint deathbringer = 37_813, hordeAtTheRise = 37_187, allianceAtTheRise = 37_200;
    private immutable uint[4] deathbringerCaches = [202_239, 202_240, 202_238, 202_241];
    private enum uint lightTransporter = 202_242, rampartTransporter = 202_243, oratoryTransporter = 202_245,
        riseTransporter = 202_244, spireTransporter = 202_235;
    private enum uint lightTeleport = 70_781, rampartTeleport = 70_857, oratoryTeleport = 70_856, riseTeleport = 70_858;
    private enum uint lairTeleport = 70_861;
    private enum uint spireTeleport = 70_859, frostTrap = 37_744, coldflameJets = 70_460;
    private enum uint transporterLocked = 0x10, transporterText = 15_221;
    private enum uint boneSlice = 69_055, boneSlice25 = 70_814, boneStorm = 69_076, icePulse = 69_147;
    private enum uint spikes = 69_057, spikes25 = 70_826, spikesHeroic = 72_088, spikes25Heroic = 72_089;
    private enum uint impaled = 69_065, rideSpike = 46_598, coldflame = 69_140, stormFlame = 72_705;
    private enum uint[3] spikeSummons = [69_062, 72_669, 72_670];
    private enum uint marrowgarWelcome = 38_508;
    private enum ubyte gunshipEncounterBit = 2; // DungeonEncounter.dbc, map 631.
    package enum Tag raidMode = tag!"icecrown.mode", marrowgarState = tag!"icecrown.marrowgar",
        deathwhisperState = tag!"icecrown.deathwhisper", deathwhisperIntro = tag!"icecrown.deathwhisper_intro";
    package enum Tag saurfangState = tag!"icecrown.saurfang", saurfangStart = tag!"icecrown.saurfang_start",
        saurfangPlayerDied = tag!"icecrown.saurfang_player_died",
        saurfangIntroOffered = tag!"icecrown.saurfang_offering";
    private enum Tag
        marrowgarGreeting = tag!"icecrown.marrowgar_greeting", sliceSoak = tag!"icecrown.marrowgar_slice_soak";
    private enum Tag beginJets = tag!"icecrown.begin_jets", finishJets = tag!"icecrown.finish_jets",
        jetsLive = tag!"icecrown.jets_live", spireUnlocked = tag!"icecrown.spire_unlocked";

    immutable SpellRule[] spellRules = [
        SpellRule(boneStorm, pulsesOnCreature: true),
        SpellRule(boneSlice, adjustsWeaponDamage: true),
        SpellRule(boneSlice25, adjustsWeaponDamage: true),
        SpellRule(spikeSummons[0], summonsWildCreature: true),
        SpellRule(spikeSummons[1], summonsWildCreature: true),
        SpellRule(spikeSummons[2], summonsWildCreature: true),
    ];

    @instance("wrath_icecrown_citadel")
    struct IcecrownCitadel
    {
        EncounterState marrowgar;
        bool greeted;
        @transient EntityRef boss;
        @transient EntityRef[3] doors;
        EncounterState deathwhisper;
        bool sermonStarted;
        @transient EntityRef lady, oratory, elevator;
        @transient EntityRef lightPad, rampartPad, oratoryPad, risePad;
        @appended bool gunshipDefeated, armorySpawned;
        @appended bool saurfangDefeated;
        @AppendedSince(2) ubyte plagueValves;
        @AppendedSince(2) bool clearedJets;
        @AppendedSince(3) ubyte frostwingProgress;
        @transient GunshipBattle gunship;
        @transient Schedule!GunshipStep gunshipSteps;
        @transient EntityRef saurfang, saurfangDoor, riseEnvoy;
        @transient EncounterState saurfangStatus;
        @transient Plagueworks plagueworks;
        @transient CrimsonHall crimsonHall;
        @transient Frostwing frostwing;
        @transient FrozenThrone throne;
        @transient Schedule!PlagueStep plagueSteps;
        @transient Schedule!ExecutionStep executionSteps;
        @transient EntityRef spirePad;
        @transient EntityRef[] jetTraps;
        @transient bool jetsStarted;
        @transient CitadelFeats feats;

        void on(ref InstanceContext copy, const ref Restored e)
        {
            if (copy.entryKilled(npcMarrowgar))
                marrowgar = EncounterState.done;
            else if (marrowgar == EncounterState.inProgress)
                marrowgar = EncounterState.notStarted;
            if (copy.entryKilled(npcDeathwhisper))
                deathwhisper = EncounterState.done;
            else if (deathwhisper == EncounterState.inProgress)
                deathwhisper = EncounterState.notStarted;
            saurfangDefeated |= copy.entryKilled(deathbringer);
            plagueworks.restored(copy);
            crimsonHall.restored(copy);
            frostwing.restored(copy, frostwingProgress);
            throne.restored(copy);
            if (gunshipDefeated)
                copy.completeEncounter(gunshipEncounterBit);
            if (armorySpawned)
                copy.waitForPlayer();
        }

        void on(ref InstanceContext copy, const ref CreatureLoaded e)
        {
            crimsonHall.loaded(copy, e);
            frostwing.loaded(copy, e);
            throne.loaded(copy, e);
            if (e.creature.entry == npcMarrowgar && !e.summoned)
                boss = e.creature;
            if (e.creature.entry == npcDeathwhisper && !e.summoned)
                lady = e.creature;
            if (e.creature.entry == deathbringer && !e.summoned)
                saurfang = e.creature;
            plagueworks.loaded(copy, e, plagueValves);
            if (e.creature.entry == frostTrap && !e.summoned && !clearedJets)
                rememberTrap(copy, e.creature);
        }

        void on(ref InstanceContext copy, const ref PlayerEntered e)
        {
            frostwing.playerEntered(copy, e.player, frostwingProgress);
            throne.playerEntered(copy, e.player);
            if (deathwhisper == EncounterState.done)
                gunship.prepare(copy, e.player, gunshipDefeated);
            if (gunshipDefeated && !armorySpawned)
                unlockArmory(copy);
            if (gunship.finalDock)
                prepareRise(copy);
        }

        void on(ref InstanceContext copy, const ref ShipArrived e)
        {
            gunship.arrived(copy, gunshipSteps, e);
            if (gunshipDefeated && !armorySpawned)
                unlockArmory(copy);
            if (gunship.finalDock)
                prepareRise(copy);
        }

        private void prepareRise(ref InstanceContext copy)
        {
            updateTransporter(copy, risePad, available: true);
            if (saurfangDefeated)
                copy.respawnObject(deathbringerCaches[copy.difficulty], 7 * 24 * 60 * 60);
            else if (!riseEnvoy)
                riseEnvoy = copy.summon(gunship.hordeRaid ? hordeAtTheRise : allianceAtTheRise,
                    Location(-556.01f, 2211.42f, 539.37f, 0));
        }

        void on(ref InstanceContext copy, const ref PlayerDied e)
        {
            plagueworks.playerDied(copy, plagueValves, plagueSteps);
            if (saurfang && saurfangStatus == EncounterState.inProgress)
                copy.signal(saurfang, saurfangPlayerDied, cast(int) e.player.guid);
        }

        private void unlockArmory(ref InstanceContext copy)
        {
            if (auto armory = gunship.armory(copy))
            {
                armorySpawned = true;
                copy.checkpointObject(armory);
            }
        }

        void on(ref InstanceContext copy, const ref CreatureDied e)
        {
            crimsonHall.actorDied(copy, e);
            frostwing.creatureDied(copy, e);
            plagueworks.finishWave(copy, plagueValves);
            if (gunship.creatureDied(copy, gunshipSteps, e.creature))
            {
                gunshipDefeated = true;
                copy.completeEncounter(gunshipEncounterBit);
                copy.bindPlayers();
                if (gunship.boardedTooOften)
                    feats.boardedTooOften();
                copy.creditSpell(gunshipCredit, e.creature);
            }
        }

        void on(ref InstanceContext copy, GunshipStep step)
        {
            gunship.run(copy, gunshipSteps, step);
        }

        void on(ref InstanceContext copy, PlagueStep step)
        {
            plagueworks.run(copy, plagueSteps, plagueValves, step);
        }

        void on(ref InstanceContext copy, ExecutionStep step)
        {
            crimsonHall.run(copy, executionSteps);
        }

        void on(ref InstanceContext copy, const ref InstanceCondition e)
        {
            if (e.id == essenceCondition)
                copy.answer(frostwing.spiritSaved);
            else
                feats.judge(copy, e);
        }

        void on(ref InstanceContext copy, const ref ObjectLoaded e)
        {
            plagueworks.loaded(copy, e, plagueValves);
            crimsonHall.loaded(copy, e);
            frostwing.loaded(copy, e, frostwingProgress);
            throne.loaded(copy, e);
            switch (e.object.entry)
            {
            case marrowgarEntrance: doors[0] = e.object; break;
            case icewallWest: doors[1] = e.object; break;
            case icewallEast: doors[2] = e.object; break;
            case oratoryEntrance: oratory = e.object; break;
            case deathwhisperElevator: elevator = e.object; break;
            case riseGate: saurfangDoor = e.object; break;
            case lightTransporter: lightPad = e.object; break;
            case rampartTransporter: rampartPad = e.object; break;
            case oratoryTransporter: oratoryPad = e.object; break;
            case riseTransporter: risePad = e.object; break;
            case spireTransporter: spirePad = e.object; break;
            default: return;
            }
            updateDoors(copy);
        }

        private void updateDoors(ref InstanceContext copy)
        {
            if (doors[0])
                copy.door(doors[0], marrowgar != EncounterState.inProgress);
            foreach (door; doors[1 .. $])
                if (door)
                    copy.door(door, marrowgar == EncounterState.done);
            if (oratory)
                copy.door(oratory, deathwhisper != EncounterState.inProgress);
            if (elevator && deathwhisper == EncounterState.done)
                copy.startElevator(elevator);
            if (saurfangDoor)
                copy.door(saurfangDoor, saurfangDefeated || saurfangStatus == EncounterState.special
                    || saurfangStatus == EncounterState.failed);
            updateTransporter(copy, lightPad, marrowgar == EncounterState.done);
            updateTransporter(copy, oratoryPad, marrowgar == EncounterState.done);
            updateTransporter(copy, rampartPad, deathwhisper == EncounterState.done);
            updateTransporter(copy, risePad, gunship.finalDock);
            updateTransporter(copy, spirePad, clearedJets);
        }

        private void updateTransporter(ref InstanceContext copy, EntityRef pad, bool available)
        {
            if (!pad)
                return;
            copy.door(pad, available);
            copy.objectFlags(pad, available ? 0 : transporterLocked, available ? transporterLocked : 0);
        }

        void on(ref InstanceContext copy, const ref Signal e)
        {
            feats.signaled(copy, e);
            if (e.id == frostwingStart && !saurfangDefeated)
                return;
            if (plagueworks.signaled(copy, e, plagueValves, plagueSteps)
                || crimsonHall.signaled(copy, e, executionSteps)
                || frostwing.signaled(copy, e, frostwingProgress)
                || throne.signaled(copy, e, frostwing.sindragosaDefeated))
                return;
            if (e.id == beginJets && saurfangDefeated && !jetsStarted && !clearedJets)
            {
                jetsStarted = true;
                foreach (trap; jetTraps)
                    startTrap(copy, trap);
                return;
            }
            if (e.id == finishJets && jetsStarted && !clearedJets)
            {
                clearedJets = true;
                foreach (trap; jetTraps)
                    copy.signal(trap, finishJets);
                jetTraps = null;
                updateTransporter(copy, spirePad, available: true);
                copy.checkpoint();
                return;
            }
            if (e.id == gunshipLaunch)
            {
                if (deathwhisper == EncounterState.done && !gunshipDefeated)
                    gunship.launch(copy, gunshipSteps, e.from, EntityRef(cast(uint) e.value));
                return;
            }
            if (e.id == gunshipFreeze && e.from == gunship.opposingHull)
            {
                gunship.callMage(copy);
                return;
            }
            if (e.id == saurfangStart && e.from == riseEnvoy && mayStartSaurfang())
            {
                saurfangStatus = EncounterState.special;
                updateDoors(copy);
                copy.signal(saurfang, saurfangStart, gunship.hordeRaid ? 1 : 0);
                return;
            }
            if (e.id == saurfangState && e.from == saurfang && !saurfangDefeated)
            {
                saurfangStatus = cast(EncounterState) e.value;
                if (saurfangStatus == EncounterState.done)
                {
                    saurfangDefeated = true;
                    prepareRise(copy);
                    copy.bindPlayers();
                    copy.checkpoint();
                }
                updateDoors(copy);
                return;
            }
            if (e.id == marrowgarGreeting && !greeted && copy.alive(boss))
            {
                greeted = true;
                copy.sayText(boss, marrowgarWelcome);
                return;
            }
            if (e.id == deathwhisperIntro && !sermonStarted && copy.alive(lady)
                && deathwhisper == EncounterState.notStarted)
            {
                sermonStarted = true;
                copy.signal(lady, deathwhisperIntro);
                return;
            }
            const state = cast(EncounterState) e.value;
            if (e.id == marrowgarState && e.from == boss && marrowgar != EncounterState.done)
                marrowgar = state;
            else if (e.id == deathwhisperState && e.from == lady && deathwhisper != EncounterState.done)
                deathwhisper = state;
            else
                return;
            updateDoors(copy);
            if (state == EncounterState.done)
            {
                if (e.id == deathwhisperState)
                    gunship.prepare(copy, copy.anyPlayer(), gunshipDefeated);
                copy.bindPlayers();
                copy.checkpoint();
            }
        }

        void on(ref InstanceContext copy, const ref Asked e)
        {
            if (e.id == raidMode)
                copy.answer(copy.difficulty);
            else if (e.id == marrowgarState)
                copy.answer(marrowgar);
            else if (e.id == deathwhisperState)
                copy.answer(deathwhisper);
            else if (e.id == gunshipState)
                copy.answer(gunshipDefeated ? EncounterState.done : gunship.state);
            else if (e.id == gunshipDocked)
                copy.answer(gunship.finalDock);
            else if (e.id == gunshipOffering)
                copy.answer(e.from == gunship.captain && !gunshipDefeated
                    && gunship.state == EncounterState.notStarted);
            else if (e.id == saurfangState)
                copy.answer(saurfangDefeated ? EncounterState.done : saurfangStatus);
            else if (e.id == saurfangIntroOffered)
                copy.answer(e.from == riseEnvoy && mayStartSaurfang());
            else if (e.id == jetsLive)
                copy.answer(jetsStarted && !clearedJets);
            else if (e.id == spireUnlocked)
                copy.answer(clearedJets ? EncounterState.done : EncounterState.notStarted);
            else if (!crimsonHall.asked(copy, e) && !frostwing.asked(copy, e, frostwingProgress)
                && !throne.asked(copy, e, frostwing.sindragosaDefeated))
                plagueworks.asked(copy, e, plagueValves);
        }

        private void rememberTrap(ref InstanceContext copy, EntityRef trap)
        {
            import std.algorithm.searching : canFind;

            if (jetTraps.canFind(trap))
                return;
            jetTraps ~= trap;
            if (jetsStarted)
                startTrap(copy, trap);
        }

        private void startTrap(ref InstanceContext copy, EntityRef trap)
        {
            // The original traps are paired across the hall. Each loaded trap keeps the same side's phase.
            Location at;
            if (copy.locationOf(trap, at))
                copy.signal(trap, beginJets, at.y > 2769.23f ? 1 : 11);
        }

        private bool mayStartSaurfang() const
        {
            return gunship.finalDock && saurfang && !saurfangDefeated && saurfangStatus == EncounterState.notStarted;
        }
    }

    @areaTrigger("icecrown_rise_portal")
    struct RisePortal
    {
        void on(ref AreaTriggerContext at, const ref TriggerEntered e)
        {
            at.consume();
            if (at.askDungeon(saurfangState) != EncounterState.done || at.inCombat(e.player))
                return;
            at.signalDungeon(beginJets);
            at.teleport(e.player, Location(4126.35f, 2769.23f, 350.963f));
        }
    }

    @areaTrigger("icecrown_clear_coldflame_jets")
    struct ClearColdflameJets
    {
        void on(ref AreaTriggerContext at, const ref TriggerEntered e)
        {
            at.signalDungeon(finishJets);
        }
    }

    @creature("npc_wrath_frost_freeze_trap")
    struct FrostFreezeTrap
    {
        enum Step : ubyte { ignite, extinguish }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id == beginJets)
                steps.every(Step.ignite, e.value.seconds, 22.seconds);
            else if (e.id == finishJets)
                stop(me);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.ignite && me.askDungeon(jetsLive))
            {
                me.castSelf(coldflameJets, triggered: true);
                steps.after(Step.extinguish, 10.seconds);
            }
            else
                me.removeAura(me.self, coldflameJets);
        }

        private void stop(ref CreatureContext me)
        {
            steps.clear();
            me.removeAura(me.self, coldflameJets);
        }
    }

    @areaTrigger("icecrown_marrowgar_entrance")
    struct MarrowgarEntrance
    {
        void on(ref AreaTriggerContext at, const ref TriggerEntered e)
        {
            at.signalDungeon(marrowgarGreeting);
        }
    }

    @gameObject("go_icecrown_scourge_transporter")
    struct ScourgeTransporter
    {
        void on(ref GameObjectContext go, const ref ObjectUsed e)
        {
            go.consume();
            GossipMenu menu;
            foreach (const ref destination; destinations)
                if (mayTravel(go, destination))
                    menu.add(GossipIcon.chat, destination.name, destination.spell);
            if (menu.options.length)
                go.sendGossip(e.player, transporterText, menu);
        }

        void on(ref GameObjectContext go, const ref GossipSelect e)
        {
            foreach (const ref destination; destinations)
                if (e.action == destination.spell && mayTravel(go, destination))
                {
                    go.castSpell(e.player, destination.spell, e.player, triggered: false);
                    return;
                }
        }

        private static bool mayTravel(ref GameObjectContext go, const ref Destination destination)
        {
            return go.self.entry != destination.pad && go.askDungeon(destination.required) == destination.answer;
        }

        private struct Destination
        {
            uint pad, spell;
            Tag required;
            string name;
            int answer = EncounterState.done;
        }

        private static immutable Destination[] destinations = [
            Destination(lightTransporter, lightTeleport, marrowgarState, "Light's Hammer"),
            Destination(oratoryTransporter, oratoryTeleport, marrowgarState, "Oratory of the Damned"),
            Destination(rampartTransporter, rampartTeleport, deathwhisperState, "Rampart of Skulls"),
            Destination(riseTransporter, riseTeleport, gunshipDocked, "Deathbringer's Rise", 1),
            Destination(spireTransporter, spireTeleport, spireUnlocked, "Upper Spire"),
            Destination(lairTransporter, lairTeleport, lairUnlocked, "Sindragosa's Lair"),
        ];
    }

    @spell("spell_icecrown_scourge_transporter")
    @spellIds(lightTeleport, oratoryTeleport, rampartTeleport, riseTeleport, spireTeleport, lairTeleport)
    struct TransporterSpell
    {
        void on(ref SpellContext s, const ref CastChecked e)
        {
            if (e.caster.isPlayer && s.inCombat(e.caster))
                s.refuse();
        }
    }

    @creature("boss_wrath_lord_marrowgar")
    struct Marrowgar
    {
        enum Step : ubyte { slice, spike, flame, storm, stormMove, stormEnd, berserk, boundary }
        Schedule!Step steps;
        EntityRef[3] protectedFromSpikes;
        bool storming;
        ubyte mode, stormMovesLeft;
        Location home;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            home = me.location;
        }

        void on(ref CreatureContext me, const ref EnteredCombat e)
        {
            mode = cast(ubyte) me.askDungeon(raidMode);
            me.signalDungeon(marrowgarState, EncounterState.inProgress);
            me.sayText(37_684);
            me.zoneCombat();
            steps.after(Step.slice, 10.seconds);
            steps.after(Step.spike, 15.seconds);
            steps.every(Step.flame, 5.seconds);
            steps.after(Step.storm, between(me, 45_000, 50_000));
            steps.after(Step.berserk, 10 * 60.seconds);
            steps.every(Step.boundary, 2.seconds);
        }

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != sliceSoak || e.from != me.self || !e.value)
                return;
            foreach (ref slot; protectedFromSpikes)
                if (!slot)
                {
                    slot = EntityRef(cast(uint) e.value);
                    break;
                }
        }

        void on(ref CreatureContext me, const ref CreatureCastFinished e)
        {
            switch (e.spell)
            {
            case spikes, spikes25, spikesHeroic, spikes25Heroic:
                impalePlayers(me);
                break;
            case boneStorm:
                beginStorm(me);
                break;
            case coldflame, stormFlame:
                sendFlames(me);
                break;
            default:
                break;
            }
        }

        private void impalePlayers(ref CreatureContext me)
        {
            import std.algorithm.searching : canFind;

            static immutable uint[3] lines = [37_695, 37_696, 37_693];
            EntityRef[25] nearby;
            EntityRef[25] candidates;
            uint count;
            foreach (player; nearby[0 .. me.playersNear(75, nearby[])])
                if (player != me.victim && !protectedFromSpikes[].canFind(player) && !me.hasAura(player, impaled))
                    candidates[count++] = player;
            const requested = (mode & 1) ? 3 : 1;
            bool impaledSomeone;
            foreach (i; 0 .. requested)
            {
                if (!count)
                    break;
                const selected = me.random(count);
                const player = candidates[selected];
                candidates[selected] = candidates[--count];
                impaledSomeone |= me.castAs(player, spikeSummons[i], player, triggered: true) == ActionResult.ok;
            }
            if (impaledSomeone)
                me.sayText(lines[me.random(cast(uint) lines.length)]);
        }

        private void sendFlames(ref CreatureContext me)
        {
            import std.math : atan2, cos, sin, PI;

            const origin = me.location;
            if (storming)
            {
                foreach (ray; 0 .. 4)
                {
                    Location at = origin;
                    at.orientation += ray * cast(float) (PI / 2);
                    at.x += 5 * cos(at.orientation);
                    at.y += 5 * sin(at.orientation);
                    me.summon(npcColdflame, at, 12_000);
                }
                return;
            }
            auto target = me.selectTarget(Pick.random,
                PickFilter.player | PickFilter.notVictim | PickFilter.notInMelee);
            if (!target)
                target = me.victim;
            Location there;
            if (!target || !me.locationOf(target, there))
                return;
            Location at = origin;
            at.orientation = atan2(there.y - at.y, there.x - at.x);
            at.x += 15 * cos(at.orientation);
            at.y += 15 * sin(at.orientation);
            me.summon(npcColdflame, at, 12_000);
        }

        private void beginStorm(ref CreatureContext me)
        {
            storming = true;
            me.sayText(36_554);
            me.melee(on: false);
            me.combatMovement(on: false);
            const duration = (mode & 1) ? 30.seconds : 20.seconds;
            steps.cancel(Step.slice);
            steps.after(Step.stormEnd, duration);
            stormMovesLeft = 2;
            steps.after(Step.stormMove, duration / 3);
            moveStorm(me);
        }

        private void moveStorm(ref CreatureContext me)
        {
            // One of the two farthest from him.
            auto target = me.selectTarget(Pick.farthest, PickFilter.player, me.random(2));
            if (!target)
                target = me.selectTarget(Pick.farthest, PickFilter.player);
            Location at;
            if (target && me.locationOf(target, at))
                me.moveNow(at, 1);
        }

        private void endStorm(ref CreatureContext me)
        {
            storming = false;
            steps.cancel(Step.stormMove);
            me.removeAura(me.self, boneStorm);
            me.melee(on: true);
            me.combatMovement(on: true);
        }

        void on(ref CreatureContext me, Step step)
        {
            final switch (step)
            {
            case Step.slice:
                if (me.inMeleeReach(me.victim))
                {
                    protectedFromSpikes[] = EntityRef.init;
                    me.castSpell(boneSlice, me.victim);
                }
                steps.after(step, 2.seconds);
                break;
            case Step.spike:
                if (!storming || (mode & 2))
                    me.castSelf(spikes);
                steps.after(step, between(me, 15_000, 20_000));
                break;
            case Step.flame:
                me.castSelf(storming ? stormFlame : coldflame);
                break;
            case Step.storm:
                if (me.castSelf(boneStorm) == ActionResult.ok)
                {
                    me.sayText(36_553);
                    steps.after(step, between(me, 90_000, 95_000));
                }
                else
                    steps.after(step, retry);
                break;
            case Step.stormMove:
                moveStorm(me);
                if (--stormMovesLeft)
                    steps.after(step, (mode & 1) ? 10.seconds : 6666.msecs);
                break;
            case Step.stormEnd:
                endStorm(me);
                steps.after(Step.slice, 10.seconds);
                if (!(mode & 2))
                    steps.after(Step.spike, 15.seconds);
                break;
            case Step.berserk:
                me.sayText(37_690);
                me.castSelf(26_662, triggered: true);
                break;
            case Step.boundary:
                if (me.location.distanceSq2d(home) > 95 * 95)
                    me.evade();
                break;
            }
        }

        void on(ref CreatureContext me, const ref Reset e)
        {
            steps.clear();
            protectedFromSpikes[] = EntityRef.init;
            endStorm(me);
            me.signalDungeon(marrowgarState, EncounterState.failed);
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            steps.clear();
            me.sayText(37_688);
            me.signalDungeon(marrowgarState, EncounterState.done);
        }

        void on(ref CreatureContext me, const ref KilledUnit e)
        {
            if (e.victim.isPlayer)
                me.sayText(me.random(2) ? 37_686 : 37_687);
        }
    }

    @creature("npc_wrath_bone_spike")
    struct BoneSpike
    {
        enum Step : ubyte { check, tooLong }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.melee(on: false);
            me.reactState(Reaction.passive);
            me.combatMovement(on: false);
            const passenger = me.owner;
            if (!passenger.isPlayer || !me.healthOf(passenger))
            {
                me.despawn();
                return;
            }
            me.castSpell(impaled, passenger, triggered: true);
            me.castAs(passenger, rideSpike, me.self, triggered: true);
            steps.every(Step.check, 500.msecs);
            steps.after(Step.tooLong, 8.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            if (step == Step.tooLong)
            {
                if (me.hasAura(me.owner, impaled))
                    me.signalDungeon(featMark, CitadelFeat.impaledLong);
            }
            else if (me.askDungeon(marrowgarState) != EncounterState.inProgress || !me.healthOf(me.owner)
                || !me.hasAura(me.owner, impaled))
            {
                me.removeAura(me.owner, impaled);
                me.despawn();
            }
        }

        void on(ref CreatureContext me, const ref Died e)
        {
            me.removeAura(me.owner, impaled);
            me.despawn(500);
        }

        void on(ref CreatureContext me, const ref Unsummoned e)
        {
            me.removeAura(me.owner, impaled);
        }
    }

    @creature("npc_wrath_coldflame")
    struct Coldflame
    {
        enum Step : ubyte { advance }
        Schedule!Step steps;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.castSelf(icePulse, triggered: true);
            steps.every(Step.advance, 500.msecs);
        }

        void on(ref CreatureContext me, Step step)
        {
            import std.math : cos, sin;

            if (me.askDungeon(marrowgarState) != EncounterState.inProgress)
            {
                me.despawn();
                return;
            }
            auto at = me.location;
            at.x += 5 * cos(at.orientation);
            at.y += 5 * sin(at.orientation);
            me.teleport(at);
            me.castSelf(icePulse, triggered: true);
        }
    }

    @spell("spell_icecrown_marrowgar_bone_slice")
    @spellIds(boneSlice, boneSlice25)
    struct BoneSlice
    {
        void on(ref SpellContext it, const ref EffectDamage e)
        {
            if (e.target.isPlayer)
                it.signal(e.caster, sliceSoak, cast(int) e.target.guid);
            if (e.targets > 1)
                it.setAmount(e.value / cast(int) e.targets);
        }
    }

    @spell("spell_icecrown_marrowgar_bone_storm_damage")
    @spellIds(69_075, 70_834, 70_835, 70_836)
    struct BoneStormDamage
    {
        void on(ref SpellContext it, const ref EffectDamage e)
        {
            import std.algorithm.comparison : max;
            import std.math : sqrt;

            const distance = sqrt(it.location(e.caster).distanceSq2d(it.location(e.target)));
            it.setAmount(cast(int) (e.value / max(1.0f, sqrt(distance))));
        }
    }

    @spell("spell_icecrown_coldflame_damage")
    @spellIds(69_146, 70_823, 70_824, 70_825)
    struct ColdflameDamage
    {
        void on(ref SpellContext it, const ref TargetChecked e)
        {
            if (it.hasAura(e.target, impaled))
                it.exclude();
        }

        void on(ref SpellContext it, const ref AuraApplied e)
        {
            if (it.hasAura(e.target, impaled))
                it.removeAura(e.target, it.spellId);
        }
    }
}
