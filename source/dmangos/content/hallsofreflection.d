/// The Frostmourne introduction, the spirit waves, and the escape to the gunship.
module dmangos.content.hallsofreflection;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    package enum uint falric = 38_112, marwyn = 38_113, general = 36_723, pursuer = 36_954;
    package enum Tag escortMovement = tag!"reflection.escort_movement";
    private enum Tag beginWaves = tag!"reflection.begin_waves", startEscape = tag!"reflection.begin_escape";
    private enum Tag reachThrone = tag!"reflection.reach_throne", restartSpirits = tag!"reflection.restart_spirits";
    private enum Tag progress = tag!"reflection.progress", waveNumber = tag!"reflection.wave";
    private enum Tag barrierNumber = tag!"reflection.wall";
    private enum Tag currentStage = tag!"reflection.stage";
    private enum Tag foundBlade = tag!"reflection.found_blade", awakenBlade = tag!"reflection.awaken_blade";
    private enum uint quelDelar = 37_158, compulsion = 70_013;
    private enum uint rescueCredit = 72_830;
    private enum uint escapeCredit = 38_211;
    private enum uint allianceBladeQuest = 24_480, hordeBladeQuest = 24_561;
    private enum uint npcFlagGossip = 1;
    private enum uint firstDoor = 201_976, sealedDoor = 197_341, throneDoor = 197_342, retreatDoor = 197_343;
    private enum uint caveIn = 201_596, iceWall = 201_385, wallTarget = 37_014, sword = 202_302, portal = 195_682;
    private enum uint[2] introduction = [37_221, 37_223], companions = [36_955, 37_554];
    private enum uint[4] chest = [201_710, 202_212, 202_336, 202_337];
    private enum uint[5] spirits = [38_173, 38_176, 38_172, 38_175, 38_177];
    private enum uint protectedFlags = UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc | UnitFlag.uninteractible;
    private immutable Location foyer = Location(5236.66, 1929.90, 707.78, 0.87);
    private immutable Location altar = Location(5306.95, 1998.49, 709.34, 1.28);
    private immutable Location center = Location(5309.44, 2006.20, 707.78, 3.92);
    private immutable Location throne = Location(5549.01, 2257.04, 733.01, 1.15);
    private immutable Location prison = Location(5552.73, 2262.72, 733.01, 4.01);
    private immutable Location extraction = Location(5259.06, 1669.27, 784.30, 0.87);
    private immutable Location[8] spiritSpawns = [Location(5309.58, 2042.67, 707.78, 4.69),
        Location(5295.89, 2040.34, 707.78, 5.08), Location(5340.84, 1992.46, 707.78, 2.76),
        Location(5325.07, 1977.60, 707.78, 2.08), Location(5277.36, 1993.23, 707.78, 0.40),
        Location(5275.48, 2001.14, 707.78, 0.17), Location(5295.64, 1973.76, 707.78, 1.18),
        Location(5311.03, 1972.23, 707.78, 1.64)];
    private immutable Location[8] escapeRoute = [Location(5601.22, 2207.65, 731.54, 5.22),
        Location(5607.22, 2173.91, 731.13, 2.61), Location(5583.43, 2138.78, 731.15, 4.26),
        Location(5560.28, 2104.03, 731.41, 4.06), Location(5510.99, 2000.77, 734.72, 3.97),
        Location(5452.64, 1905.76, 746.53, 4.12), Location(5338.13, 1768.43, 767.24, 3.86),
        extraction];
    private immutable Location[4] barriers = [Location(5547.83, 2083.70, 731.43, 1.03),
        Location(5503.21, 1969.55, 737.02, 1.27), Location(5439.98, 1879.01, 752.70, 1.06),
        Location(5318.29, 1749.18, 771.94, 0.87)];

    private enum Stage : ubyte { waiting, introduction, spirits, corridor, chase, rescued }

    immutable SpellRule[] spellRules = [SpellRule(rescueCredit, explicitTargetEffects: 1)];

    @instance("wrath_halls_of_reflection")
    struct Reflection
    {
        enum Step : ubyte { uther, loseSword, nextWave, watch, walk, breach, deadline, rescue, swordFight }
        ubyte fallen, faction;
        bool introduced;
        @transient Stage stage;
        @transient ubyte wave, path, barrier;
        @transient EntityRef starter, apparition, mentor, leader, king, target, wall;
        @transient EntityRef bladeBearer, bladeActor, bladeMentor;
        @transient EntityRef entrance, corridor, throneGate, escapeGate, cave, frostmourne;
        @transient EntityRef[2] commanders;
        @transient EntityRef[] attackers;
        @transient Schedule!Step sequence;
        @transient bool relieved;

        void on(ref InstanceContext copy, const ref Restored e)
        {
            if (fallen & 8)
                stage = Stage.rescued;
            else if (fallen & 2)
                stage = Stage.corridor;
        }

        void on(ref InstanceContext copy, const ref PlayerEntered e)
        {
            if (!faction)
            {
                faction = copy.horde(e.player) ? 2 : 1;
                copy.checkpoint();
            }
            if (stage == Stage.waiting && !copy.alive(starter))
            {
                starter = copy.summon(introduction[faction - 1], foyer);
                Location at = foyer;
                at.x -= 4;
                copy.summon(faction == 2 ? 37_779u : 37_582u, at);
            }
            if (stage == Stage.rescued)
                reward(copy);
            states(copy);
        }

        void on(ref InstanceContext copy, const ref ObjectLoaded e)
        {
            switch (e.object.entry)
            {
            case firstDoor: entrance = e.object; break;
            case sealedDoor: corridor = e.object; break;
            case throneDoor: throneGate = e.object; break;
            case retreatDoor: escapeGate = e.object; break;
            case caveIn: cave = e.object; break;
            case sword: frostmourne = e.object; break;
            default: return;
            }
            doors(copy);
        }

        private void doors(ref InstanceContext copy)
        {
            if (entrance)
                copy.door(entrance, stage != Stage.spirits);
            if (corridor)
                copy.door(corridor, (fallen & 2) != 0);
            if (throneGate)
                copy.door(throneGate, (fallen & 4) != 0);
            if (escapeGate)
                copy.door(escapeGate, stage != Stage.waiting);
            if (cave)
                copy.door(cave, (fallen & 8) != 0);
            if (frostmourne && introduced)
                copy.despawnObject(frostmourne);
        }

        void on(ref InstanceContext copy, const ref CreatureLoaded e)
        {
            const actor = e.creature;
            if (actor.entry == falric || actor.entry == marwyn)
            {
                const index = actor.entry == falric ? 0 : 1;
                commanders[index] = actor;
                copy.unitFlags(actor, protectedFlags, set: (index == 0 ? wave != 5 : wave != 10));
            }
            else if (actor.entry == general)
            {
                copy.creaturePhase(actor, fallen & 2 ? 1 : 2);
                copy.unitFlags(actor, protectedFlags, set: !(fallen & 2));
            }
        }

        private void states(ref InstanceContext copy)
        {
            copy.worldState(4884, stage == Stage.spirits);
            copy.worldState(4882, wave);
        }

        void on(ref InstanceContext copy, const ref Signal e)
        {
            const bladeHere = copy.alive(bladeActor); // (unfought, it goes in two minutes)
            if (e.id == foundBlade && stage == Stage.waiting && !bladeHere)
                bladeBearer = EntityRef(cast(uint)e.value);
            else if (e.id == awakenBlade && stage == Stage.waiting && !bladeHere && bladeBearer)
                summonBlade(copy);
            else if (e.id == beginWaves && e.from == starter && stage == Stage.waiting && !bladeHere)
            {
                if (introduced || e.value == 2)
                    startSpirits(copy);
                else
                {
                    stage = Stage.introduction;
                    copy.moveTo(starter, altar, 1, run: true);
                    copy.keepLoaded(starter, on: true);
                    sequence.after(Step.uther, 7.seconds);
                }
            }
            else if (e.id == restartSpirits && stage == Stage.waiting && introduced)
                startSpirits(copy);
            else if (e.id == reachThrone && (fallen & 7) == 7 && stage == Stage.corridor)
                prepareChase(copy);
            else if (e.id == startEscape && e.from == leader && stage == Stage.corridor)
                startChase(copy);
            else if (e.id == escortMovement && e.from == leader && stage == Stage.chase && e.value == path)
                atWaypoint(copy);
        }

        private void summonBlade(ref InstanceContext copy)
        {
            if (!copy.alive(bladeBearer))
            {
                bladeBearer = EntityRef.init;
                return;
            }
            bladeMentor = copy.summon(37_225, Location(5302.00, 1988.70, 707.78, 3.70), 70_000);
            bladeActor = copy.summon(quelDelar, Location(5298.47, 1994.85, 709.42, 3.98), 115_000);
            if (!bladeActor)
                return;
            copy.unitFlags(bladeActor, protectedFlags);
            copy.castSpell(bladeActor, 70_300);
            copy.moveTo(bladeActor, Location(5295.82, 1991.91, 707.71, 0), 1);
            sequence.after(Step.swordFight, 5.seconds);
        }

        private void looseBlade(ref InstanceContext copy)
        {
            if (!copy.alive(bladeActor) || !copy.alive(bladeBearer))
            {
                if (bladeActor)
                    copy.despawn(bladeActor);
                bladeActor = bladeBearer = EntityRef.init;
                return;
            }
            copy.unitFlags(bladeActor, protectedFlags, set: false);
            copy.attack(bladeActor, bladeBearer);
        }

        private void atAltar(ref InstanceContext copy)
        {
            mentor = copy.summon(37_225, Location(5307.81, 2003.17, 709.42, 4.54));
            apparition = copy.summon(37_226, Location(5362.46, 2062.69, 707.78, 3.94));
            if (apparition)
            {
                copy.unitFlags(apparition, protectedFlags);
                copy.moveTo(apparition, Location(5312.93, 2010.24, 709.34, 3.81), 1, run: true);
            }
            sequence.after(Step.loseSword, 11.seconds);
        }

        private void takeSword(ref InstanceContext copy)
        {
            if (mentor)
                copy.despawn(mentor);
            if (apparition)
            {
                copy.castSpell(apparition, 72_729);
                copy.sayText(apparition, 37_615);
                copy.moveTo(apparition, Location(5355.49, 2055.15, 707.69, 0.0), 2, run: true);
                copy.despawn(apparition, 10_000);
            }
            startSpirits(copy);
        }

        private void startSpirits(ref InstanceContext copy)
        {
            stage = Stage.spirits;
            introduced = true;
            if (starter)
            {
                copy.keepLoaded(starter, on: false);
                copy.despawn(starter);
                starter = EntityRef.init;
            }
            wave = fallen & 1 ? 5 : 0;
            doors(copy);
            states(copy);
            copy.checkpoint();
            sequence.after(Step.nextWave, 5.seconds);
            sequence.every(Step.watch, 3.seconds);
        }

        private void nextWave(ref InstanceContext copy)
        {
            ++wave;
            states(copy);
            if (wave == 5 || wave == 10)
            {
                const index = wave == 5 ? 0 : 1;
                if (!commanders[index])
                    copy.loadCell(index == 0 ? Location(5276.58, 2037.45, 709.40, 0)
                        : Location(5342.23, 1975.70, 709.40, 0));
                if (commanders[index])
                {
                    copy.unitFlags(commanders[index], protectedFlags, set: false);
                    copy.attack(commanders[index], copy.anyPlayer());
                }
                else
                {
                    --wave;
                    sequence.after(Step.nextWave, 2.seconds);
                }
                return;
            }
            const player = copy.anyPlayer();
            const count = copy.difficulty ? 5 : 4;
            foreach (i; 0 .. count)
            {
                const entry = spirits[(i + wave + copy.random(3)) % spirits.length];
                const at = spiritSpawns[(wave * 3 + i) % spiritSpawns.length];
                if (const shadow = copy.summon(entry, at))
                {
                    attackers ~= shadow;
                    copy.unitFlags(shadow, protectedFlags, set: false);
                    copy.castSpell(shadow, 72_630);
                    copy.castSpell(shadow, 72_130);
                    if (player)
                        copy.attack(shadow, player);
                }
            }
        }

        private void prepareChase(ref InstanceContext copy)
        {
            if (!copy.alive(leader))
                leader = copy.summon(companions[faction - 1], throne);
            if (!copy.alive(king))
            {
                king = copy.summon(pursuer, prison);
                if (leader && king)
                    copy.castSpell(leader, faction == 2 ? 70_194 : 69_708, king);
            }
            if (leader)
                copy.killCreditAll(leader.entry);
            gatesOfChase(copy);
        }

        private void gatesOfChase(ref InstanceContext copy)
        {
            if (leader)
                copy.keepLoaded(leader, on: true);
            if (king)
            {
                copy.keepLoaded(king, on: true);
                copy.unitFlags(king, protectedFlags);
            }
            doors(copy);
        }

        private void startChase(ref InstanceContext copy)
        {
            if (!king)
                return;
            stage = Stage.chase;
            path = barrier = 0;
            copy.removeAura(king, faction == 2 ? 70_194 : 69_708);
            copy.castSpell(king, 69_780);
            copy.castSpell(leader, faction == 2 ? 70_188 : 69_787);
            sequence.after(Step.walk, 500.msecs);
            sequence.every(Step.watch, 3.seconds);
        }

        private void walk(ref InstanceContext copy)
        {
            const at = escapeRoute[path];
            copy.moveTo(leader, at, path, run: true);
            Location following = path == 0 ? prison : escapeRoute[path - 1];
            following.x += 8;
            copy.moveTo(king, following, 1);
            sequence.after(Step.deadline, 45.seconds);
        }

        private void atWaypoint(ref InstanceContext copy)
        {
            sequence.cancel(Step.deadline);
            if (path < 3)
            {
                ++path;
                sequence.after(Step.walk, 300.msecs);
            }
            else if (path == escapeRoute.length - 1)
                sequence.after(Step.rescue, 5.seconds);
            else
                raiseBarrier(copy);
        }

        private void raiseBarrier(ref InstanceContext copy)
        {
            barrier = cast(ubyte)(path - 2);
            const at = barriers[barrier - 1];
            target = copy.summon(wallTarget, at, 55_000);
            wall = copy.summonObject(iceWall, at, 55);
            if (target)
            {
                copy.castSpell(king, 69_768, target);
                copy.castSpell(leader, faction == 2 ? 70_224 : 69_784, target);
            }
            const count = 3 + barrier;
            foreach (i; 0 .. count)
            {
                Location spot = escapeRoute[path];
                spot.x += 10 + 3 * i;
                spot.y += (cast(int)(i % 3) - 1) * 4;
                const entry = i < 3 ? 36_940 : i & 1 ? 36_941 : 37_069;
                if (const foe = copy.summon(entry, spot, 0, copy.anyPlayer()))
                    attackers ~= foe;
            }
            sequence.after(Step.deadline, 48.seconds);
            if (!attackers.length)
                sequence.after(Step.breach, 2.seconds);
        }

        private void breach(ref InstanceContext copy)
        {
            sequence.cancel(Step.deadline);
            if (wall)
                copy.despawnObject(wall);
            if (target)
                copy.despawn(target);
            wall = target = EntityRef.init;
            ++path;
            sequence.after(Step.walk, 1.seconds);
        }

        private void stopped(ref InstanceContext copy)
        {
            sequence.clear();
            foreach (actor; attackers)
                copy.despawn(actor);
            attackers = null;
            if (wall)
                copy.despawnObject(wall);
            if (target)
                copy.despawn(target);
            if (stage == Stage.chase)
            {
                if (leader)
                    copy.despawn(leader);
                if (king)
                    copy.despawn(king);
                leader = king = EntityRef.init;
                stage = Stage.corridor;
                prepareChase(copy);
            }
            else
                stage = Stage.waiting;
            wave = 0;
            foreach (commander; commanders) // they wait for their wave again
                if (copy.alive(commander))
                    copy.unitFlags(commander, protectedFlags);
            target = wall = EntityRef.init;
            states(copy);
            doors(copy);
        }

        void on(ref InstanceContext copy, Step step)
        {
            final switch (step)
            {
            case Step.uther: atAltar(copy); break;
            case Step.loseSword: takeSword(copy); break;
            case Step.nextWave: nextWave(copy); break;
            case Step.watch:
                EntityRef[5] players;
                foreach (player; players[0 .. copy.players(players[])])
                    if (copy.alive(player))
                        return;
                stopped(copy);
                break;
            case Step.walk: walk(copy); break;
            case Step.breach: breach(copy); break;
            case Step.deadline:
                if (king)
                    copy.castSpell(king, 70_063);
                stopped(copy);
                break;
            case Step.rescue: rescued(copy); break;
            case Step.swordFight: looseBlade(copy); break;
            }
        }

        private void rescued(ref InstanceContext copy)
        {
            stage = Stage.rescued;
            fallen |= 8;
            sequence.clear();
            if (king)
                copy.despawn(king);
            if (leader)
            {
                EntityRef[5] players;
                foreach (player; players[0 .. copy.players(players[])])
                    copy.castSpell(leader, rescueCredit, player);
            }
            copy.killCreditAll(escapeCredit);
            copy.completeEncounter(2);
            copy.bindPlayers();
            doors(copy);
            reward(copy);
        }

        private void reward(ref InstanceContext copy)
        {
            if (relieved || !faction)
                return;
            relieved = true;
            copy.loadCell(extraction);
            if (!copy.alive(leader))
                leader = copy.summon(companions[faction - 1], extraction);
            copy.createShip(faction == 2 ? 201_599u : 201_598u, 22_714);
            Location position = extraction;
            position.x -= 5;
            if (const rewardChest = copy.summonObject(chest[(copy.difficulty & 1) * 2 + faction - 1], position))
                copy.objectFlags(rewardChest, 0, ObjectFlag.noInteract);
            position.y -= 5;
            copy.summonObject(portal, position);
        }

        void on(ref InstanceContext copy, const ref CreatureDied e)
        {
            switch (e.creature.entry)
            {
            case falric:
                fallen |= 1;
                copy.completeEncounter(1);
                sequence.after(Step.nextWave, 10.seconds);
                return;
            case marwyn:
                fallen |= 2;
                stage = Stage.corridor;
                copy.completeEncounter(0);
                sequence.clear();
                states(copy);
                doors(copy);
                copy.loadCell(Location(5415.54, 2117.84, 707.78, 0));
                EntityRef[1] guardian;
                if (copy.creaturesNear(Location(5415.54, 2117.84, 707.78, 0), general, 20, guardian[]))
                {
                    copy.creaturePhase(guardian[0], 1);
                    copy.unitFlags(guardian[0], protectedFlags, set: false);
                }
                return;
            case quelDelar:
                if (e.creature == bladeActor)
                {
                    if (bladeMentor)
                    {
                        copy.castSpell(bladeMentor, 73_036);
                        copy.despawn(bladeMentor, 5000);
                    }
                    bladeActor = bladeBearer = EntityRef.init;
                }
                return;
            case general:
                fallen |= 4;
                copy.checkpoint();
                doors(copy);
                return;
            default: break;
            }
            foreach (i, foe; attackers)
                if (foe == e.creature)
                {
                    attackers[i] = attackers[$ - 1];
                    attackers.length--;
                    if (!attackers.length)
                        sequence.after(stage == Stage.chase ? Step.breach : Step.nextWave, 4.seconds);
                    return;
                }
        }

        void on(ref InstanceContext copy, const ref Asked e)
        {
            if (e.id == progress)
                copy.answer(fallen);
            else if (e.id == waveNumber)
                copy.answer(wave);
            else if (e.id == barrierNumber)
                copy.answer(barrier);
            else if (e.id == currentStage)
                copy.answer(stage);
        }
    }

    @creature("npc_wrath_reflection_intro_companion", "npc_wrath_reflection_escape_companion")
    struct Companion
    {
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.npcFlags(npcFlagGossip);
        }

        void on(ref CreatureContext me, const ref GossipHello e)
        {
            me.consume();
            const entry = me.self.entry;
            const state = me.askDungeon(currentStage);
            GossipMenu menu;
            if (state == Stage.waiting)
            {
                menu.add(GossipIcon.chat, "We are ready to approach Frostmourne.", 1);
                menu.add(GossipIcon.chat, "Start the fight at the altar.", 2);
            }
            else if (state == Stage.corridor)
                menu.add(GossipIcon.chat, "We are ready to escape.", 3);
            uint text;
            switch (entry)
            {
            case 37_221: text = 15_339; break;
            case 37_223: text = 15_215; break;
            case 36_955: text = 15_081; break;
            default: text = 15_157; break;
            }
            me.sendGossip(e.player, text, menu);
        }

        void on(ref CreatureContext me, const ref GossipSelect e)
        {
            me.consume();
            if (e.action == 1 || e.action == 2)
                me.signalDungeon(beginWaves, cast(int)e.action);
            else if (e.action == 3)
                me.signalDungeon(startEscape);
        }

        void on(ref CreatureContext me, const ref MovementDone e)
        {
            me.signalDungeon(escortMovement, cast(int)e.point);
        }
    }

    @areaTrigger("wrath_halls_of_reflection_route")
    struct Route
    {
        void on(ref AreaTriggerContext at, const ref TriggerEntered e)
        {
            if (e.trigger == 5697)
                at.signalDungeon(restartSpirits);
            else if (e.trigger == 5605)
                at.signalDungeon(reachThrone);
            else if (e.trigger == 5689 && at.hasAura(e.player, compulsion)
                    && (at.questStatus(e.player, allianceBladeQuest) == QuestProgress.incomplete
                        || at.questStatus(e.player, hordeBladeQuest) == QuestProgress.incomplete))
                at.signalDungeon(foundBlade, cast(int)e.player.guid);
            else if (e.trigger == 5660)
                at.signalDungeon(awakenBlade);
        }
    }
}
