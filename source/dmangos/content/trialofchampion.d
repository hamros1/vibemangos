/// The five-player tournament under the Coliseum.
module dmangos.content.trialofchampion;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.northrend_feats : Feats;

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

    private enum uint tirion = 34_996;

    immutable VoiceRule[] voiceRules = [
        VoiceRule(eadric, aggro: [35_758], kill: [35_759, 35_760]),
        VoiceRule(paletress, aggro: [35_229], kill: [35_765, 35_766]),
        VoiceRule(knight, aggro: [35_767], kill: [35_768, 35_769], death: [35_770]),
    ];

    /// How the herald calls each rider in, in the order of the rider tables.
    private enum uint[5] hordeNames = [35_334, 35_338, 35_336, 35_335, 35_337];
    private enum uint[5] allianceNames = [35_245, 35_248, 35_247, 35_249, 35_246];

    /// The Black Knight breaks in on the victory.
    private immutable SpokenLine[] intrusion = [
        SpokenLine(0, tirion, 35_544),      // "Well done. You have proven yourself today-"
        SpokenLine(3000, jaeren, 35_545),   // "What's that, up near the rafters?"
        SpokenLine(3000, arelas, 35_545),
        SpokenLine(9000, knight, 35_546),   // "You spoiled my grand entrance, rat."
        SpokenLine(13_000, tirion, 35_547), // "What is the meaning of this?"
        SpokenLine(16_000, knight, 35_548), // "Did you honestly think an agent of the Lich King would be bested ..."
        SpokenLine(25_000, knight, 35_549), // "I've come to finish my task."
    ];

    private enum Round : ubyte { ready, escorts, mounted, foot, guards, contestant, arrival, blackKnight }

    /// What tells the achievements of each victory (not in the client's Spell.dbc).
    private enum uint championsCredit = 68_572, paletressCredit = 68_574, eadricCredit = 68_575, knightCredit = 68_663;
    package enum Tag creditFor = tag!"trial_of_the_champion.credit";

    @instance("wrath_trial_of_the_champion")
    struct TrialOfChampion
    {
        @transient Feats feats;

        void on(ref InstanceContext copy, const ref InstanceCondition e) { feats.judge(copy, e); }

        enum Step : ubyte { next, watch, speak, challenge, farewell }
        ubyte victories, faction, argentChoice;
        ubyte[3] lineup;
        @transient Round round;
        @transient ubyte joust;
        @transient EntityRef door, herald, mount, opponent;
        @transient EntityRef[3] riders;
        @transient EntityRef[] enemies;
        @transient EntityRef[] company; // who speaks
        @transient Speech speech;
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
            if (entry == tirion || entry == jaeren || entry == arelas || entry == knight)
                company ~= e.creature;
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
            if (feats.heard(copy, e))
                return;
            if (e.id == startMatch && e.from == herald && round == Round.ready && !(victories & 4))
            {
                joust = 0;
                round = !(victories & 1) ? Round.escorts : !(victories & 2) ? Round.guards : Round.arrival;
                setGate(copy);
                if (round == Round.escorts) // "The Sunreavers are proud to present ..." or "The Silver Covenant is pleased ..."
                    copy.sayText(herald, faction == 2 ? 35_259 : 35_260);
                else if (round == Round.guards) // "Well fought! Your next challenge comes from the Crusade's own ranks. ..."
                    announce(copy, 35_541);
                else
                    sequence.after(Step.speak, speech.begin(intrusion));
                sequence.after(Step.next, round == Round.escorts ? 7.seconds : 3.seconds);
                sequence.every(Step.watch, 3.seconds);
            }
            else if (e.id == creditFor)
                copy.creditSpell(e.value, e.from);
            else if (e.id == yieldMatch && round == Round.contestant && e.from == opponent)
                complete(copy, 1);
        }

        private void announce(ref InstanceContext copy, uint text)
        {
            foreach (one; company)
                if (one.entry == tirion)
                    copy.sayText(one, text);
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
            copy.sayText(herald, faction == 2 ? allianceNames[lineup[joust]] : hordeNames[lineup[joust]]);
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
                    // "Are you up to the challenge? I will not hold back." or "Thank you, good herald. ..."
                    copy.sayText(opponent, argentChoice == 1 ? 35_347 : 35_762);
                    sequence.after(Step.challenge, 5.seconds);
                }
                break;
            case Round.arrival:
                if (!mount)
                {
                    mount = copy.summon(gryphon, flight, 12_000);
                    if (mount)
                        copy.moveTo(mount, podium, 1);
                    sequence.after(Step.next, 5.seconds);
                }
                else
                {
                    EntityRef[1] arrivals;
                    if (copy.creaturesNear(podium, knight, 28, arrivals[]))
                        opponent = arrivals[0];
                    if (mount)
                        copy.despawn(mount);
                    mount = EntityRef.init;
                    if (!opponent || !copy.alive(opponent))
                        opponent = copy.summon(knight, ring);
                    if (opponent)
                        copy.unitFlags(opponent, protectedFlags);
                    sequence.after(Step.challenge, 22.seconds);
                }
                break;
            case Round.blackKnight: break;
            }
        }

        /// The one opponent of the round has said his piece and fights.
        private void challenge(ref InstanceContext copy)
        {
            if (!opponent)
                return;
            if (round == Round.arrival)
            {
                round = Round.blackKnight;
                copy.unitFlags(opponent, protectedFlags, set: false);
                copy.signal(opponent, enterRing);
            }
            copy.attack(opponent, copy.anyPlayer());
        }

        void on(ref InstanceContext copy, Step step)
        {
            final switch (step)
            {
            case Step.next: next(copy); return;
            case Step.challenge: challenge(copy); return;
            case Step.speak:
                if (const pause = speech.speak(copy, company))
                    sequence.after(Step.speak, pause.msecs);
                return;
            case Step.farewell: announce(copy, 35_797); return; // "Go now and rest; you've earned it."
            case Step.watch: break;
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
            case Round.guards:
                round = Round.contestant;
                // "Entering the arena, a paladin who is no stranger ..." or "The next combatant is second to none ..."
                copy.sayText(herald, argentChoice == 1 ? 35_542 : 35_543);
                break;
            default: return;
            }
            sequence.after(Step.next, 5.seconds);
        }

        private void complete(ref InstanceContext copy, ubyte segment)
        {
            victories |= cast(ubyte)(1u << segment);
            sequence.clear();
            copy.completeEncounter(segment);
            copy.creditSpell(segment == 0 ? championsCredit : segment == 2 ? knightCredit
                : argentChoice == 1 ? eadricCredit : paletressCredit, opponent);
            copy.bindPlayers();
            if (segment < 2)
            {
                const cache = chests[segment == 0 ? 0 : argentChoice][copy.difficulty & 1];
                copy.loadCell(ring);
                copy.respawnObject(cache, 604_800);
            }
            else
            {
                announce(copy, 35_796); // "My congratulations, champions. ..."
                sequence.after(Step.farewell, 9.seconds);
            }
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
