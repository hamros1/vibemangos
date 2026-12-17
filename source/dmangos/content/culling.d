/// The grain investigation, Scourge waves, Town Hall and Arthas's pursuit of Mal'Ganis.
module dmangos.content.culling;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    package enum Tag malganisStarted = tag!"culling.malganis_fighting", malganisDeparted = tag!"culling.malganis_left";
    private enum Tag progress = tag!"culling.progress", investigate = tag!"culling.investigate";
    private enum Tag uncover = tag!"culling.uncover_crate", invite = tag!"culling.invite_arthas";
    private enum Tag advance = tag!"culling.advance", crateCount = tag!"culling.grain";
    private enum Tag waveCount = tag!"culling.wave", rescues = tag!"culling.saved_guardian";
    private enum uint arthas = 26_499, uther = 26_528, jaina = 26_497;
    private enum uint meathook = 26_529, salramm = 26_530, epoch = 26_532, malganis = 26_533;
    private enum uint corruptor = 32_273, guardian = 32_281, rift = 28_409;
    private enum uint dispellingIllusions = 13_149; // quest
    private enum uint disruptor = 37_888, disruption = 49_590, crate = 190_094, revealedGrain = 190_095;
    private enum uint townGate = 191_788, passage = 188_686, finalGate = 187_711, finalGateInner = 187_723;
    private enum uint[2] caches = [190_663, 193_597];
    private enum uint showGrain = 3479, grainWorldState = 3480, wavesWorldState = 3504;
    private enum uint guardiansMinutes = 3931, showGuardian = 3932;
    private enum uint[5] waveMarkers = [3583, 3584, 3582, 3581, 3585];
    private enum uint ghoul = 28_249, enraged = 27_729, necromancer = 28_200, cryptFiend = 27_734;
    private enum uint acolyte = 27_731, stalker = 28_199, abomination = 27_736;
    private enum uint agent = 27_744, adversary = 27_742, hunter = 27_743;
    private immutable Location initial = Location(1983.86, 1287.04, 145.56, 3.09);
    private immutable Location purge = Location(2047.95, 1287.60, 142.86, 3.18);
    private immutable Location cityEntrance = Location(2091.99, 1277.26, 140.47, 1.13);
    private immutable Location townHall = Location(2366.24, 1195.25, 132.04, 3.16);
    private immutable Location bookcase = Location(2425.90, 1118.84, 148.08, 6.07);
    private immutable Location gauntlet = Location(2534.99, 1126.16, 130.86, 2.84);
    private immutable Location marketRow = Location(2363.44, 1404.91, 128.79, 2.78);
    private immutable Location finalSquare = Location(2301.06, 1478.98, 128.13, 1.76);
    private immutable Location dreadlord = Location(2296.86, 1501.02, 128.45, 5.13);
    private immutable Location rewards = Location(2288.35, 1498.73, 128.41, 5.29);
    private immutable Location[5] grain = [Location(1628.98, 812.14, 120.69, 0),
        Location(1579.42, 621.45, 99.73, 0), Location(1570.92, 669.93, 102.31, 0),
        Location(1674.39, 872.31, 120.39, 0), Location(1629.68, 731.37, 112.85, 0)];
    private immutable Location[5] square = [Location(2131.47, 1352.62, 131.37, 6.11),
        Location(2226.36, 1331.81, 127.02, 3.30), Location(2183.60, 1238.82, 136.55, 2.16),
        Location(2267.00, 1168.06, 137.82, 2.79), Location(2351.66, 1218.68, 130.06, 4.63)];
    private immutable Location[4] hallStops = [Location(2433.15, 1192.57, 148.15, 5.54),
        Location(2414.35, 1136.08, 148.16, 1.35), Location(2429.03, 1102.69, 148.15, 1.95),
        Location(2457.01, 1113.93, 150.08, 3.27)];
    private enum uint[6][10] waves = [[ghoul, ghoul, ghoul], [ghoul, enraged, necromancer],
        [ghoul, enraged, necromancer, cryptFiend], [necromancer, cryptFiend, acolyte, acolyte, acolyte, acolyte],
        [meathook], [ghoul, necromancer, cryptFiend, stalker], [ghoul, enraged, enraged, abomination],
        [ghoul, enraged, necromancer, abomination], [ghoul, necromancer, cryptFiend, abomination], [salramm]];

    /// The scenes Arthas's script speaks, and the points in them at which the dungeon moves people.
    private enum Tag playScene = tag!"culling.play_scene", cue = tag!"culling.cue";
    private enum Scenes : int { parting, gates }
    private enum Cue : int { heraldComes = 1, utherLeaves, jainaLeaves, toGates, heraldLeaves, wavesBegin }

    private enum Stage : ubyte { arrival, grain, meeting, outside, streets, hallDoor, hall, bookcase, shortcut,
        alley, market, lastBattle, finished }

    immutable SpellRule[] spellRules = [SpellRule(disruption, explicitTargetEffects: 1)];

    @instance("wrath_culling_of_stratholme")
    struct Culling
    {
        enum Step
            : ubyte { nextWave, enterHall, retort, passage, alleyPack, vow, farewell, timer, watch }
        Stage stage;
        ubyte revealed, wave;
        bool corruptorDefeated, meathookDefeated;
        long deadline;
        @transient EntityRef prince, mentor, mage, captain, dragon, prisoner, timeRift, archenemy, herald;
        @transient EntityRef[] enemies;
        @transient EntityRef[5] crates;
        @transient EntityRef cityGate, shelf, squareGate, insideGate;
        @transient Schedule!Step steps;
        @transient ubyte hallway;
        @transient bool timerStarted;
        @transient uint marker;

        void on(ref InstanceContext copy, const ref Restored e)
        {
            final switch (stage)
            {
            case Stage.arrival, Stage.grain, Stage.outside, Stage.hallDoor, Stage.bookcase, Stage.shortcut,
                Stage.market, Stage.finished: break;
            case Stage.meeting: stage = Stage.grain; break;
            case Stage.streets:
                stage = Stage.outside;
                wave = meathookDefeated ? 5 : 0;
                break;
            case Stage.hall: stage = Stage.hallDoor; break;
            case Stage.alley: stage = Stage.shortcut; break;
            case Stage.lastBattle: stage = Stage.market; break;
            }
        }

        void on(ref InstanceContext copy, const ref PlayerEntered e)
        {
            if (stage >= Stage.outside && stage < Stage.finished && !copy.alive(prince))
                summonArthas(copy, stablePosition());
            if (deadline > copy.unixTime && !corruptorDefeated)
                startGuardian(copy);
            states(copy);
        }

        private void summonArthas(ref InstanceContext copy, Location at)
        {
            prince = copy.summon(arthas, at);
            if (prince)
                copy.keepLoaded(prince, on: true);
        }

        private Location stablePosition()
        {
            if (stage >= Stage.market)
                return marketRow;
            if (stage >= Stage.shortcut)
                return gauntlet;
            if (stage >= Stage.bookcase)
                return bookcase;
            if (stage >= Stage.hallDoor)
                return townHall;
            return purge;
        }

        private void states(ref InstanceContext copy)
        {
            import core.bitop : popcnt;

            copy.worldState(showGrain, stage == Stage.grain);
            copy.worldState(grainWorldState, popcnt(cast(uint)revealed));
            copy.worldState(wavesWorldState, wave);
            foreach (id; waveMarkers)
                copy.worldState(id, id == marker);
            const remaining = !corruptorDefeated && deadline > copy.unixTime ? deadline - copy.unixTime : 0;
            copy.worldState(showGuardian, remaining > 0);
            copy.worldState(guardiansMinutes, cast(uint)((remaining + 59) / 60));
        }

        void on(ref InstanceContext copy, const ref ObjectLoaded e)
        {
            switch (e.object.entry)
            {
            case crate:
                Location at;
                if (copy.locationOf(e.object, at))
                    foreach (i, near; grain)
                        if (at.distanceSq2d(near) < 4)
                        {
                            crates[i] = e.object;
                            if (revealed & (1u << i))
                                exposeGrain(copy, i);
                            break;
                        }
                break;
            case townGate: cityGate = e.object; break;
            case passage: shelf = e.object; break;
            case finalGate: squareGate = e.object; break;
            case finalGateInner: insideGate = e.object; break;
            case caches[0], caches[1]:
                if (stage != Stage.finished)
                    copy.despawnObject(e.object);
                return;
            default: return;
            }
            doors(copy);
        }

        private void doors(ref InstanceContext copy)
        {
            if (cityGate)
                copy.door(cityGate, stage >= Stage.streets);
            if (shelf)
                copy.door(shelf, stage >= Stage.shortcut);
            if (squareGate)
                copy.door(squareGate, stage >= Stage.lastBattle);
            if (insideGate)
                copy.door(insideGate, stage != Stage.lastBattle);
        }

        private void exposeGrain(ref InstanceContext copy, size_t index)
        {
            if (crates[index])
                copy.despawnObject(crates[index]);
            copy.summonObject(revealedGrain, grain[index]);
        }

        private void seeCrate(ref InstanceContext copy, EntityRef helper)
        {
            Location at;
            if (!copy.locationOf(helper, at))
                return;
            foreach (i, near; grain)
                if (!(revealed & (1u << i)) && at.distanceSq2d(near) < 4)
                {
                    revealed |= cast(ubyte)(1u << i);
                    exposeGrain(copy, i);
                    if (revealed == 31)
                        copy.killCreditAll(30_996);
                    states(copy);
                    break;
                }
        }

        void on(ref InstanceContext copy, const ref Signal e)
        {
            if (e.id == investigate && e.from.entry == 26_527 && stage == Stage.arrival)
            {
                stage = Stage.grain;
                states(copy);
            }
            else if (e.id == uncover && e.from.entry == 27_827 && stage == Stage.grain)
                seeCrate(copy, e.from);
            else if (e.id == invite && e.from.entry == 27_915 && stage == Stage.grain && revealed == 31)
                meetUther(copy);
            else if (e.id == advance && e.from == prince)
            {
                captain = EntityRef(cast(uint)e.value);
                continueEscort(copy);
            }
            else if (e.id == cue && e.from == prince)
                stageScene(copy, cast(Cue)e.value);
            else if (e.id == malganisDeparted && e.from == archenemy && stage == Stage.lastBattle)
                finish(copy);
        }

        private void meetUther(ref InstanceContext copy)
        {
            stage = Stage.meeting;
            summonArthas(copy, initial);
            mentor = copy.summon(uther, Location(1971.2, 1288.6, 145.6, 0.1));
            mage = copy.summon(jaina, Location(1978.0, 1292.0, 145.6, 5.7));
            copy.signal(prince, playScene, Scenes.parting);
            states(copy);
        }

        private void stageScene(ref InstanceContext copy, Cue at)
        {
            // (a wipe may have moved the escort on from the scene that still plays)
            if (stage != (at >= Cue.utherLeaves && at <= Cue.toGates ? Stage.meeting : Stage.streets))
                return;
            final switch (at)
            {
            case Cue.utherLeaves:
                if (mentor)
                    copy.despawn(mentor, 2000);
                break;
            case Cue.jainaLeaves:
                if (mage)
                    copy.despawn(mage, 2000);
                break;
            case Cue.toGates:
                copy.moveTo(prince, purge, 1);
                stage = Stage.outside;
                break;
            case Cue.heraldComes: herald = copy.summon(malganis, Location(2113.45, 1287.99, 136.38, 3.07), 40_000); break;
            case Cue.heraldLeaves:
                if (herald)
                    copy.despawn(herald);
                break;
            case Cue.wavesBegin: spawnWave(copy); break;
            }
        }

        private void continueEscort(ref InstanceContext copy)
        {
            switch (stage)
            {
            case Stage.outside:
                copy.sayText(prince, 27_535);
                copy.moveTo(prince, cityEntrance, 1);
                stage = Stage.streets;
                if (copy.difficulty && !deadline && !corruptorDefeated)
                {
                    deadline = copy.unixTime + 25 * 60;
                    startGuardian(copy);
                }
                copy.signal(prince, playScene, Scenes.gates);
                break;
            case Stage.hallDoor:
                stage = Stage.hall;
                hallway = 0;
                copy.sayText(prince, 27_800); // "Follow me, I know the way through."
                steps.after(Step.enterHall, 1.seconds);
                break;
            case Stage.bookcase:
                copy.sayText(prince, 28_040); // "This will only take a moment."
                stage = Stage.shortcut;
                steps.after(Step.passage, 2.seconds);
                break;
            case Stage.shortcut:
                stage = Stage.alley;
                copy.sayText(prince, 28_562); // "Let's move through here as quickly as possible. ..."
                steps.after(Step.alleyPack, 2.seconds);
                break;
            case Stage.market:
                stage = Stage.lastBattle;
                copy.moveTo(prince, finalSquare, 1);
                copy.sayText(prince, 28_563); // "Justice will be done."
                steps.after(Step.vow, 4.seconds);
                archenemy = copy.summon(malganis, dreadlord, 0, captain);
                if (archenemy)
                {
                    copy.unitFlags(archenemy, UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
                    copy.attack(prince, archenemy);
                }
                break;
            default: break;
            }
            if (stage == Stage.streets || stage == Stage.hall || stage == Stage.alley || stage == Stage.lastBattle)
                steps.every(Step.watch, 3.seconds);
            doors(copy);
        }

        private void startGuardian(ref InstanceContext copy)
        {
            if (timerStarted)
                return;
            timerStarted = true;
            timeRift = copy.summon(rift, Location(2443.63, 1280.45, 133.01, 1.73));
            prisoner = copy.summon(guardian, Location(2321.49, 1268.38, 132.85, 0.42));
            dragon = copy.summon(corruptor, Location(2331.64, 1273.27, 132.95, 3.72));
            steps.every(Step.timer, 3.seconds);
        }

        private void checkGuardian(ref InstanceContext copy)
        {
            if (copy.unixTime >= deadline)
            {
                steps.cancel(Step.timer);
                foreach (actor; [dragon, prisoner, timeRift])
                    if (actor)
                        copy.despawn(actor, actor == dragon ? 2000 : 0);
                if (dragon)
                    copy.sayText(dragon, 32_666); // "The process is finally complete! My work here is done."
            }
            states(copy);
        }

        private void spawnEnemies(ref InstanceContext copy, Location at, const(uint)[] entries)
        {
            foreach (i, entry; entries)
                if (entry)
                {
                    Location pos = at;
                    pos.x += (cast(int)(i % 3) - 1) * 2.5f;
                    pos.y += (i / 3) * 3;
                    if (const actor = copy.summon(entry, pos))
                    {
                        if (entry == epoch)
                            copy.unitFlags(actor, UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
                        enemies ~= actor;
                    }
                }
        }

        private void spawnWave(ref InstanceContext copy)
        {
            if (wave == 10)
            {
                stage = Stage.hallDoor;
                steps.cancel(Step.watch);
                marker = 0;
                copy.sayText(prince, 28_890); // "Champions, meet me at the Town Hall at once. ..."
                copy.moveTo(prince, townHall, 1, run: true);
            }
            else
            {
                const site = (wave + (wave >= 5 ? 2 : 0)) % square.length;
                marker = waveMarkers[site];
                spawnEnemies(copy, square[site], waves[wave++]);
            }
            states(copy);
        }

        private void spawnHall(ref InstanceContext copy)
        {
            if (hallway == hallStops.length)
            {
                stage = Stage.bookcase;
                steps.cancel(Step.watch);
                copy.sayText(prince, 27_906); // "The quickest path to Mal'Ganis lies behind that bookshelf ahead."
                copy.moveTo(prince, bookcase, 1);
                return;
            }
            // "What is this sorcery?", "More vile sorcery! ..." and "Watch your backs: they have us surrounded ..."
            enum uint[3] alarms = [27_814, 27_882, 27_901];
            if (hallway < alarms.length)
                copy.sayText(prince, alarms[hallway]);
            const at = hallStops[hallway++];
            copy.moveTo(prince, at, 1);
            if (hallway == hallStops.length)
            {
                spawnEnemies(copy, at, [epoch]);
                if (enemies.length)
                {
                    // "Prince Arthas Menethil, on this day, a powerful darkness has taken hold of your soul. ..."
                    copy.sayText(enemies[$ - 1], 27_911);
                    steps.after(Step.retort, 16.seconds);
                }
            }
            else if (copy.difficulty)
                spawnEnemies(copy, at, [adversary, agent, hunter, agent]);
            else
                spawnEnemies(copy, at, [adversary, hunter, agent]);
        }

        void on(ref InstanceContext copy, Step step)
        {
            final switch (step)
            {
            case Step.nextWave: spawnWave(copy); break;
            case Step.enterHall: spawnHall(copy); break;
            case Step.retort: // "I do what I must for Lordaeron, and neither your words nor your actions will stop me."
                if (prince)
                    copy.sayText(prince, 27_916);
                break;
            case Step.vow: // "We're going to finish this right now, Mal'Ganis. Just you... and me."
                if (prince)
                    copy.sayText(prince, 28_520);
                break;
            case Step.farewell: // "You performed well this day. Anything that Mal'Ganis has left behind is yours. ..."
                if (prince)
                    copy.sayText(prince, 28_530);
                // Chromie comes for them: A Royal Escort ends with her.
                enum uint chromieAtTheEnd = 30_997;
                copy.summon(chromieAtTheEnd, Location(2311.61, 1497.85, 128.01, 4.14));
                break;
            case Step.passage:
                copy.sayText(prince, 28_041); // "I'm relieved this secret passage still works."
                doors(copy);
                copy.moveTo(prince, gauntlet, 1);
                break;
            case Step.alleyPack:
                copy.moveTo(prince, Location(2430.0, 1263.5, 130.8, 0), 1);
                spawnEnemies(copy, Location(2430.0, 1263.5, 130.8, 0), [ghoul, ghoul, enraged, necromancer]);
                break;
            case Step.timer: checkGuardian(copy); break;
            case Step.watch: checkEscort(copy); break;
            }
        }

        void on(ref InstanceContext copy, const ref CreatureDied e)
        {
            if (e.creature == dragon && copy.unixTime < deadline)
            {
                copy.bindPlayers();
                corruptorDefeated = true;
                steps.cancel(Step.timer);
                if (prisoner)
                    copy.removeAura(prisoner, 60_451);
                if (timeRift)
                    copy.despawn(timeRift);
                states(copy);
                return;
            }
            foreach (i, actor; enemies)
                if (actor == e.creature)
                {
                    enemies[i] = enemies[$ - 1];
                    enemies.length--;
                    switch (e.creature.entry)
                    {
                    case meathook:
                        meathookDefeated = true;
                        copy.completeEncounter(0);
                        break;
                    case salramm: copy.completeEncounter(1); break;
                    case epoch: copy.completeEncounter(2); break;
                    default: break;
                    }
                    if (e.creature.entry == meathook || e.creature.entry == salramm || e.creature.entry == epoch)
                        copy.bindPlayers();
                    if (!enemies.length)
                        cleared(copy);
                    return;
                }
        }

        private void cleared(ref InstanceContext copy)
        {
            switch (stage)
            {
            case Stage.streets: steps.after(Step.nextWave, 5.seconds); break;
            case Stage.hall:
                // "Mal'Ganis appears to have more than Scourge in his arsenal. ...", "Let's move on.", "Mal'Ganis is not ..."
                enum uint[3] relief = [27_840, 27_889, 27_902];
                if (prince && hallway && hallway <= relief.length)
                    copy.sayText(prince, relief[hallway - 1]);
                steps.after(Step.enterHall, 4.seconds);
                break;
            case Stage.alley:
                copy.sayText(prince, 28_048); // "At last some good luck. Market Row has not caught fire yet. ..."
                copy.moveTo(prince, marketRow, 1, run: true);
                stage = Stage.market;
                steps.cancel(Step.watch);
                break;
            default: break;
            }
        }

        private void checkEscort(ref InstanceContext copy)
        {
            EntityRef[5] players;
            foreach (player; players[0 .. copy.players(players[])])
                if (copy.alive(player))
                    return;
            foreach (step; [Step.watch, Step.nextWave, Step.enterHall, Step.retort, Step.alleyPack, Step.vow])
                steps.cancel(step);
            foreach (actor; enemies)
                copy.despawn(actor);
            enemies = null;
            if (archenemy)
                copy.despawn(archenemy);
            archenemy = EntityRef.init;
            if (prince)
                copy.despawn(prince);
            const restored = Restored.init;
            on(copy, restored);
            summonArthas(copy, stablePosition());
            marker = 0;
            states(copy);
            doors(copy);
        }

        private void finish(ref InstanceContext copy)
        {
            stage = Stage.finished;
            copy.keepLoaded(prince, on: false);
            steps.cancel(Step.watch);
            doors(copy);
            copy.completeEncounter(3);
            copy.creditSpell(58_630, prince); // (not in the client's Spell.dbc: the achievements name it)
            copy.killCreditAll(31_006);
            copy.bindPlayers();
            copy.sayText(prince, 28_529); // "I'll hunt you to the ends of the earth if I have to! ..."
            steps.after(Step.farewell, 8.seconds);
            copy.loadCell(rewards);
            copy.respawnObject(caches[copy.difficulty & 1], 604_800);
        }

        void on(ref InstanceContext copy, const ref Asked e)
        {
            if (e.id == progress)
                copy.answer(stage);
            else if (e.id == crateCount)
                copy.answer(revealed);
            else if (e.id == waveCount)
                copy.answer(wave);
            else if (e.id == rescues)
                copy.answer(corruptorDefeated);
            else if (e.id == malganisStarted)
                copy.answer(stage == Stage.lastBattle);
        }
    }

    @creature("npc_wrath_culling_chromie_at_entrance")
    struct EntranceChromie
    {
        /// Their quest hands over the disruptor: its taker needs no word with them first.
        void on(ref CreatureContext me, const ref QuestAccepted e)
        {
            if (e.quest == dispellingIllusions)
                me.signalDungeon(investigate);
        }

        /// Those who took the quest elsewhere, or lost the disruptor, ask for one; somebody must start the search.
        private bool mayAsk(ref CreatureContext me, EntityRef player)
        {
            const stage = me.askDungeon(progress);
            return stage == Stage.arrival || (stage == Stage.grain && !me.itemCount(player, disruptor));
        }

        void on(ref CreatureContext me, const ref GossipHello e)
        {
            me.consume();
            GossipMenu menu;
            if (mayAsk(me, e.player))
                menu.add(GossipIcon.chat, "I need an Arcane Disruptor to investigate the grain.", 1);
            me.sendGossip(e.player, 12_939, menu);
        }
        void on(ref CreatureContext me, const ref GossipSelect e)
        {
            me.consume();
            if (e.action == 1 && mayAsk(me, e.player)
                && (me.itemCount(e.player, disruptor) || me.giveItem(e.player, disruptor)))
                me.signalDungeon(investigate);
        }
    }

    @creature("npc_wrath_grain_crate_helper")
    struct GrainCrate
    {
        void on(ref CreatureContext me, const ref SpellHit e)
        {
            if (e.spell == disruption && e.caster.isPlayer)
                me.signalDungeon(uncover);
        }
    }

    @creature("npc_wrath_culling_chromie_in_city")
    struct CityChromie
    {
        void on(ref CreatureContext me, const ref GossipHello e)
        {
            me.consume();
            GossipMenu menu;
            if (me.askDungeon(progress) == Stage.grain && me.askDungeon(crateCount) == 31)
                menu.add(GossipIcon.chat, "The five crates are exposed. I am ready to meet Arthas.", 1);
            me.sendGossip(e.player, 12_992, menu);
        }
        void on(ref CreatureContext me, const ref GossipSelect e)
        {
            me.consume();
            if (e.action == 1)
                me.signalDungeon(invite);
        }
    }

    @creature("npc_wrath_arthas")
    struct Arthas
    {
        /// Uther and Jaina leave him outside the city.
        static immutable Beat[] parting = [
            { at: 2000, text: 27_314 },                // "Glad you could make it, Uther."
            { at: 6000, text: 27_315, by: uther },     // "Watch your tone with me, boy. ..."
            { at: 13_000, text: 27_316 },              // "As if I could forget. Listen, Uther, ..."
            { at: 22_000, text: 27_317 },              // "Oh, no. We're too late. These people have all been infected! ..."
            { at: 33_000, text: 27_318, by: uther },   // "What?"
            { at: 35_000, text: 27_319 },              // "This entire city must be purged."
            { at: 39_000, text: 27_320, by: uther },   // "How can you even consider that? ..."
            { at: 45_000, text: 27_321 },              // "Damn it, Uther! As your future king, ..."
            { at: 51_000, text: 27_322, by: uther },   // "You are not my king yet, boy! ..."
            { at: 57_000, text: 27_323 },              // "Then I must consider this an act of treason."
            { at: 60_000, text: 27_324, by: uther },   // "Treason? Have you lost your mind, Arthas?"
            { at: 65_000, text: 27_325 },              // "Have I? Lord Uther, by my right of succession ..."
            { at: 78_000, text: 27_326, by: jaina },   // "Arthas! You can't just--"
            { at: 80_000, text: 27_327 },              // "It's done! ..."
            { at: 92_000, text: 27_328, by: uther },   // "You've just crossed a terrible threshold, Arthas."
            { at: 95_000, signal: cue, value: Cue.utherLeaves },
            { at: 97_000, text: 27_329 },              // "Jaina?"
            { at: 99_000, text: 27_330, by: jaina },   // "I'm sorry, Arthas. I can't watch you do this."
            { at: 102_000, signal: cue, value: Cue.jainaLeaves },
            { at: 108_000, text: 27_466, signal: cue, value: Cue.toGates }, // "Take position here, ..."
        ];
        /// Mal'Ganis meets him inside the gates.
        static immutable Beat[] gates = [
            { at: 9000, signal: cue, value: Cue.heraldComes },
            { at: 10_000, text: 27_574, by: malganis }, // "Yes, this is the beginning. ..."
            { at: 22_000, text: 27_575, by: malganis }, // "As you can see, your people are now mine. ..."
            { at: 35_000, text: 27_577, signal: cue, value: Cue.heraldLeaves }, // "I won't allow it, Mal'Ganis! ..."
            { at: 45_000, text: 27_584 },              // "Mal'Ganis will send out some of his Scourge minions ..."
            { at: 50_000, signal: cue, value: Cue.wavesBegin },
        ];
        Sequence!(parting, "parting") farewell;
        Sequence!(gates, "gates") welcome;

        void on(ref CreatureContext me, const ref Signal e)
        {
            if (e.id != playScene)
                return;
            if (e.value == Scenes.parting)
                farewell.start();
            else
                welcome.start();
        }

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.npcFlags(1);
            me.deathPrevention(on: true);
        }
        void on(ref CreatureContext me, const ref GossipHello e)
        {
            me.consume();
            const stage = me.askDungeon(progress);
            GossipMenu menu;
            if (stage == Stage.outside || stage == Stage.hallDoor || stage == Stage.bookcase
                || stage == Stage.shortcut || stage == Stage.market)
                menu.add(GossipIcon.chat, "We are ready to move on, Prince Arthas.", 1);
            me.sendGossip(e.player, 13_177, menu, withQuests: false);
        }
        void on(ref CreatureContext me, const ref GossipSelect e)
        {
            me.consume();
            if (e.action == 1)
                me.signalDungeon(advance, cast(int)e.player.guid);
        }
    }
}
