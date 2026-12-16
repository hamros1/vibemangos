/// The five-player tournament under the Coliseum.
module dmangos.content.trialofchampion;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    package enum uint eadric = 35_119, paletress = 34_928, knight = 35_451, jaeren = 35_004, arelas = 35_005;
    package enum Tag standings = tag!"trial_of_the_champion.standings", yieldMatch = tag!"trial_of_the_champion.yield";
    package enum Tag enterRing = tag!"trial_of_the_champion.enter";
    package enum Tag roundStatus = tag!"trial_of_the_champion.round";
    private enum Tag startMatch = tag!"trial_of_the_champion.start";
    private enum uint npcFlagGossip = 1;
    private enum uint mainGate = 195_647, gryphon = 35_491;
    private enum uint protectedFlags = UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc | UnitFlag.uninteractible;
    private enum uint[5] hordeRiders = [35_572, 35_569, 35_571, 35_570, 35_617];
    private enum uint[5] allianceRiders = [34_705, 34_702, 34_701, 34_657, 34_703];
    private enum uint[5] hordeMounts = [35_638, 35_635, 35_640, 35_641, 35_634];
    private enum uint[5] allianceMounts = [35_637, 35_633, 35_768, 34_658, 35_636];
    private enum uint[5] hordeEscorts = [33_320, 33_323, 33_322, 33_321, 33_324];
    private enum uint[5] allianceEscorts = [33_217, 33_317, 33_318, 33_319, 33_316];
    private enum uint[3] soldiery = [35_309, 35_305, 35_307];
    private enum uint[2][3] chests = [[195_709, 195_710], [195_374, 195_375], [195_323, 195_324]];
    private immutable Location ring = Location(746.65, 618.05, 411.09, 4.71);
    private immutable Location entryway = Location(746.32, 657.39, 411.68, 4.71);
    private immutable Location podium = Location(746.64, 631.02, 411.57, 4.71);
    private immutable Location flight = Location(746.26, 654.42, 419.28, 4.71);

    private enum Round : ubyte { ready, escorts, mounted, foot, guards, contestant, arrival, blackKnight }

    @instance("wrath_trial_of_the_champion")
    struct TrialOfChampion
    {
        enum Step : ubyte { next, watch }
        ubyte victories, faction, argentChoice;
        ubyte[3] lineup;
        @transient Round round;
        @transient ubyte joust;
        @transient EntityRef door, herald, mount, opponent;
        @transient EntityRef[3] riders;
        @transient EntityRef[] enemies;
        @transient Schedule!Step sequence;

        void on(ref InstanceContext copy, const ref PlayerEntered e)
        {
            if (!faction)
            {
                faction = copy.horde(e.player) ? 2 : 1;
                argentChoice = cast(ubyte)(copy.random(2) + 1);
                uint pool = 31;
                foreach (number, ref slot; lineup)
                {
                    uint pick = copy.random(cast(uint)(5 - number));
                    foreach (index; 0 .. 5)
                        if (pool & (1u << index))
                        {
                            if (!pick--)
                            {
                                slot = cast(ubyte)index;
                                pool &= ~(1u << index);
                                break;
                            }
                        }
                }
                copy.checkpoint();
            }
            if (faction == 2 && (!herald || herald.entry != arelas))
            {
                if (herald)
                    copy.creaturePhase(herald, 2);
                herald = copy.summon(arelas, podium);
            }
        }

        void on(ref InstanceContext copy, const ref CreatureLoaded e)
        {
            const entry = e.creature.entry;
            if (entry == jaeren && faction == 2)
                copy.creaturePhase(e.creature, 2);
            else if (entry == jaeren || entry == arelas)
                herald = e.creature;
            else if (round == Round.mounted)
                foreach (i, chosen; lineup)
                    if (entry == challenger(chosen))
                    {
                        riders[i] = e.creature;
                        copy.unitFlags(e.creature, protectedFlags);
                    }
        }

        void on(ref InstanceContext copy, const ref ObjectLoaded e)
        {
            if (e.object.entry == mainGate)
            {
                door = e.object;
                setGate(copy);
                return;
            }
            foreach (i, cache; chests)
                if (e.object.entry == cache[copy.difficulty & 1] && !earned(i))
                {
                    copy.despawnObject(e.object);
                    return;
                }
        }

        private bool earned(size_t i) const
        {
            return i == 0 ? (victories & 1) != 0 : (victories & 2) && argentChoice == i;
        }

        private void setGate(ref InstanceContext copy)
        {
            if (door)
                copy.door(door, round == Round.ready);
        }

        private uint challenger(ubyte i) const { return faction == 2 ? allianceRiders[i] : hordeRiders[i]; }
        private uint charger(ubyte i) const { return faction == 2 ? allianceMounts[i] : hordeMounts[i]; }
        private uint cavalier(ubyte i) const { return faction == 2 ? allianceEscorts[i] : hordeEscorts[i]; }

        void on(ref InstanceContext copy, const ref Signal e)
        {
            if (e.id == startMatch && e.from == herald && round == Round.ready && !(victories & 4))
            {
                joust = 0;
                round = !(victories & 1) ? Round.escorts : !(victories & 2) ? Round.guards : Round.arrival;
                setGate(copy);
                sequence.after(Step.next, 3.seconds);
                sequence.every(Step.watch, 3.seconds);
            }
            else if (e.id == yieldMatch && round == Round.contestant && e.from == opponent)
                complete(copy, 1);
        }

        private void addEnemy(ref InstanceContext copy, uint entry, Location at)
        {
            if (const actor = copy.summon(entry, at))
            {
                enemies ~= actor;
                copy.unitFlags(actor, protectedFlags, set: false);
                copy.signal(actor, enterRing);
                copy.attack(actor, copy.anyPlayer());
            }
        }

        private void escorts(ref InstanceContext copy)
        {
            foreach (i; 0 .. 3)
            {
                Location at = entryway;
                at.x += (cast(int)i - 1) * 12;
                at.y -= 9 + 3 * i;
                addEnemy(copy, cavalier(lineup[joust]), at);
            }
        }

        private void champions(ref InstanceContext copy, bool mounted)
        {
            foreach (i, pick; lineup)
            {
                Location at = ring;
                at.x += (cast(int)i - 1) * 12;
                at.y += 14;
                if (!mounted && riders[i] && copy.alive(riders[i]))
                {
                    const rider = riders[i];
                    enemies ~= rider;
                    copy.unitFlags(rider, protectedFlags, set: false);
                    copy.signal(rider, enterRing);
                    copy.attack(rider, copy.anyPlayer());
                }
                else
                    addEnemy(copy, mounted ? charger(pick) : challenger(pick), at);
            }
        }

        private void next(ref InstanceContext copy)
        {
            final switch (round)
            {
            case Round.ready: break;
            case Round.escorts: escorts(copy); break;
            case Round.mounted: champions(copy, mounted: true); break;
            case Round.foot: champions(copy, mounted: false); break;
            case Round.guards:
                foreach (i, entry; soldiery)
                    foreach (column; 0 .. 3)
                    {
                        Location at = ring;
                        at.x += (cast(int)column - 1) * 13;
                        at.y += 19 - 4 * i;
                        addEnemy(copy, entry, at);
                    }
                break;
            case Round.contestant:
                opponent = copy.summon(argentChoice == 1 ? eadric : paletress, podium);
                if (opponent)
                {
                    copy.setFaction(opponent, Faction.monster);
                    copy.attack(opponent, copy.anyPlayer());
                }
                break;
            case Round.arrival:
                if (!mount)
                {
                    mount = copy.summon(gryphon, flight, 12_000);
                    if (mount)
                        copy.moveTo(mount, podium, 1);
                    sequence.after(Step.next, 6.seconds);
                }
                else
                {
                    round = Round.blackKnight;
                    EntityRef[1] arrivals;
                    if (copy.creaturesNear(podium, knight, 28, arrivals[]))
                        opponent = arrivals[0];
                    if (mount)
                        copy.despawn(mount);
                    mount = EntityRef.init;
                    if (!opponent || !copy.alive(opponent))
                        opponent = copy.summon(knight, ring);
                    if (opponent)
                    {
                        copy.unitFlags(opponent, protectedFlags, set: false);
                        copy.signal(opponent, enterRing);
                        copy.attack(opponent, copy.anyPlayer());
                    }
                }
                break;
            case Round.blackKnight: break;
            }
        }

        void on(ref InstanceContext copy, Step step)
        {
            if (step == Step.next)
            {
                next(copy);
                return;
            }
            EntityRef[5] players;
            foreach (player; players[0 .. copy.players(players[])])
                if (copy.alive(player))
                    return;
            sequence.clear();
            foreach (actor; enemies)
                copy.despawn(actor);
            foreach (actor; riders)
                if (actor)
                    copy.despawn(actor);
            if (opponent)
                copy.despawn(opponent);
            if (mount)
                copy.despawn(mount);
            enemies = null;
            riders = riders.init;
            mount = opponent = EntityRef.init;
            round = Round.ready;
            setGate(copy);
        }

        void on(ref InstanceContext copy, const ref CreatureDied e)
        {
            if (e.creature == opponent)
            {
                if (round == Round.contestant)
                    complete(copy, 1);
                else if (round == Round.blackKnight)
                    complete(copy, 2);
                return;
            }
            foreach (i, actor; enemies)
                if (actor == e.creature)
                {
                    enemies[i] = enemies[$ - 1];
                    enemies.length--;
                    if (!enemies.length)
                        advance(copy);
                    return;
                }
        }

        private void advance(ref InstanceContext copy)
        {
            switch (round)
            {
            case Round.escorts:
                if (++joust == lineup.length)
                    round = Round.mounted;
                break;
            case Round.mounted: round = Round.foot; break;
            case Round.foot: complete(copy, 0); return;
            case Round.guards: round = Round.contestant; break;
            default: return;
            }
            sequence.after(Step.next, 5.seconds);
        }

        private void complete(ref InstanceContext copy, ubyte segment)
        {
            victories |= cast(ubyte)(1u << segment);
            sequence.clear();
            copy.completeEncounter(segment);
            if (segment < 2)
            {
                const cache = chests[segment == 0 ? 0 : argentChoice][copy.difficulty & 1];
                copy.loadCell(ring);
                copy.respawnObject(cache, 604_800);
            }
            else
                copy.bindPlayers();
            mount = opponent = EntityRef.init;
            riders = riders.init;
            round = Round.ready;
            setGate(copy);
        }

        void on(ref InstanceContext copy, const ref Asked e)
        {
            if (e.id == standings)
                copy.answer(victories);
            else if (e.id == roundStatus)
                copy.answer(round);
        }
    }

    @creature("npc_wrath_trial_herald")
    struct Herald
    {
        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            me.npcFlags(npcFlagGossip);
        }

        void on(ref CreatureContext me, const ref GossipHello e)
        {
            me.consume();
            GossipMenu menu;
            const score = me.askDungeon(standings);
            if (score < 7 && me.askDungeon(roundStatus) == Round.ready)
                menu.add(GossipIcon.chat, score ? "We are ready for the next trial." : "We are ready to joust.", 1);
            me.sendGossip(e.player, score == 0 ? 14_688 : score < 3 ? 14_737 : 14_738, menu);
        }

        void on(ref CreatureContext me, const ref GossipSelect e)
        {
            me.consume();
            if (e.action == 1)
                me.signalDungeon(startMatch);
        }
    }
}
