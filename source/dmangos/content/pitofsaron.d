/// The expedition through the quarry, its tunnel, and the gate to the Halls of Reflection.
module dmangos.content.pitofsaron;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.northrend_feats : Feats;

    package enum uint garfrost = 36_494, ick = 36_476, krick = 36_477, tyrannus = 36_658, rimefang = 36_661;
    package enum Tag permafrost = tag!"pit_of_saron.permafrost", clearRocks = tag!"pit_of_saron.clear_rocks";
    package enum Tag dropRock = tag!"pit_of_saron.drop_rock";
    package enum Tag ruleRimefang = tag!"pit_of_saron.rimefang", markRimefang = tag!"pit_of_saron.rimefang_mark";
    package enum Tag readyTyrannus = tag!"pit_of_saron.ready_tyrannus";
    private enum uint iceWall = 201_885, portcullis = 201_848, rock = 196_485, icicle = 36_847;
    package enum uint jaina = 36_993, sylvanas = 36_990;
    private enum uint martin = 37_591, gorkun = 37_592;
    private enum Tag enterTunnel = tag!"pit_of_saron.enter_tunnel", leaveTunnel = tag!"pit_of_saron.leave_tunnel";
    private enum Tag platformReached = tag!"pit_of_saron.platform", quarryProgress = tag!"pit_of_saron.progress";
    private enum Tag rescuers = tag!"pit_of_saron.rescuers", cavernState = tag!"pit_of_saron.cavern";
    private enum uint shielded = UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc | UnitFlag.uninteractible;
    private immutable Location landing = Location(1017.30, 168.97, 642.93, 5.27);
    private immutable Location overlook = Location(1018.13, 165.53, 628.20, 2.19);
    private immutable Location entrance = Location(440.79, 213.76, 528.71, 6.23);
    private immutable Location prisoners = Location(631.14, 111.81, 510.58, 2.60);
    private immutable Location exit = Location(1100.46, 247.40, 628.01, 2.38);

    /// Don't Look Up: the tunnel passed with no one struck, at the first try. Its credit is not in the client's Spell.dbc.
    private enum uint dontLookUp = 72_845;
    package enum Tag icicleStruck = tag!"pit_of_saron.icicle_struck";
    package enum Tag krickSlain = tag!"pit_of_saron.krick_slain", tauntPlayers = tag!"pit_of_saron.taunt";

    immutable VoiceRule[] voiceRules = [
        VoiceRule(garfrost, aggro: [37_218], kill: [37_219, 37_220], death: [37_221]),
        VoiceRule(tyrannus, aggro: [38_718], kill: [38_715, 38_716], death: [38_714]),
    ];

    @instance("wrath_pit_of_saron")
    struct PitOfSaron
    {
        @transient Feats feats;

        void on(ref InstanceContext copy, const ref InstanceCondition e) { feats.judge(copy, e); }

        enum Step : ubyte { collapse, taunt, arrive, dismissal, verdict, ambush }
        ubyte defeated, team;
        @transient EntityRef frozenGate, reflectionGate, giant, dragon, airborne, scourgelord;
        @transient EntityRef entryLeader, localForeman, witness;
        @transient EntityRef[] stones;
        @transient bool collapsing, reached, greeted, concluded, struck;
        @transient Schedule!Step sequence;

        void on(ref InstanceContext copy, const ref PlayerEntered e)
        {
            if (!team)
            {
                team = copy.horde(e.player) ? 2 : 1;
                copy.checkpoint();
            }
            if (team == 1 && !greeted)
            {
                greeted = true;
                if (entryLeader)
                    copy.creaturePhase(entryLeader, 2);
                if (localForeman)
                    copy.creaturePhase(localForeman, 2);
                copy.summon(jaina, entrance);
                copy.summon(martin, prisoners);
            }
            if (defeated & 4)
                welcome(copy);
        }

        void on(ref InstanceContext copy, const ref CreatureLoaded e)
        {
            const actor = e.creature;
            switch (actor.entry)
            {
            case sylvanas:
                entryLeader = actor;
                if (team == 1)
                    copy.creaturePhase(actor, 2);
                break;
            case gorkun:
                localForeman = actor;
                if (team == 1)
                    copy.creaturePhase(actor, 2);
                break;
            case garfrost: giant = actor; break;
            case rimefang:
                dragon = actor;
                copy.unitFlags(actor, shielded);
                if (defeated & 4)
                    copy.creaturePhase(actor, 2);
                break;
            case tyrannus:
                if (!scourgelord)
                    airborne = actor;
                copy.unitFlags(actor, shielded, set: !scourgelord);
                if (defeated & 4)
                    copy.creaturePhase(actor, 2);
                break;
            default: break;
            }
        }

        void on(ref InstanceContext copy, const ref ObjectLoaded e)
        {
            switch (e.object.entry)
            {
            case iceWall: frozenGate = e.object; break;
            case portcullis: reflectionGate = e.object; break;
            default: return;
            }
            gates(copy);
        }

        private void gates(ref InstanceContext copy)
        {
            if (frozenGate)
                copy.door(frozenGate, (defeated & 3) == 3);
            if (reflectionGate)
                copy.door(reflectionGate, (defeated & 4) != 0);
        }

        private void clearCover(ref InstanceContext copy)
        {
            foreach (stone; stones)
                copy.despawnObject(stone);
            stones = null;
        }

        private bool behindRock(ref InstanceContext copy, Location source, Location destination)
        {
            const dx = destination.x - source.x, dy = destination.y - source.y;
            const length = dx * dx + dy * dy;
            if (length < 1)
                return false;
            foreach (stone; stones)
            {
                Location cover;
                if (!copy.locationOf(stone, cover))
                    continue;
                const part = ((cover.x - source.x) * dx + (cover.y - source.y) * dy) / length;
                if (part > 0 && part < 1
                    && Location(source.x + part * dx, source.y + part * dy, cover.z).distanceSq2d(cover) < 9)
                    return true;
            }
            return false;
        }

        private void frostPulse(ref InstanceContext copy)
        {
            Location origin;
            if (!copy.locationOf(giant, origin))
                return;
            EntityRef[5] players;
            foreach (player; players[0 .. copy.players(players[])])
            {
                Location at;
                if (copy.alive(player) && copy.locationOf(player, at) && origin.distanceSq(at) < 3600
                    && !behindRock(copy, origin, at))
                    copy.castSpell(giant, copy.difficulty ? 70_336 : 68_786, player);
            }
        }

        void on(ref InstanceContext copy, const ref Signal e)
        {
            if (feats.heard(copy, e))
                return;
            if (e.from == giant)
            {
                if (e.id == permafrost)
                    frostPulse(copy);
                else if (e.id == clearRocks)
                    clearCover(copy);
                else if (e.id == dropRock)
                {
                    Location at;
                    if (copy.locationOf(EntityRef(cast(uint)e.value), at))
                        if (const thrown = copy.summonObject(rock, at, 120))
                            stones ~= thrown;
                }
            }
            if (e.from.entry == krick)
            {
                if (e.id == tauntPlayers && airborne)
                    copy.sayText(airborne, 36_852); // "Worthless gnat! Death is all that awaits you!"
                else if (e.id == krickSlain)
                    sequence.after(Step.dismissal, 3.seconds);
            }
            if (e.id == icicleStruck)
                struck = true;
            if ((defeated & 3) != 3 || (defeated & 4))
                return;
            if (e.id == enterTunnel && !collapsing)
            {
                collapsing = true;
                if (airborne)
                    copy.sayText(airborne, 36_714); // "Rimefang, trap them within the tunnel! BURY THEM ALIVE!"
                sequence.every(Step.collapse, 1.seconds, 3.seconds);
            }
            else if (e.id == leaveTunnel)
            {
                collapsing = false;
                sequence.cancel(Step.collapse);
            }
            else if (e.id == platformReached && !reached)
            {
                reached = true;
                if (!struck)
                    copy.creditSpell(dontLookUp, airborne);
                struck = true; // (the first try only)
                copy.loadCell(landing);
                if (dragon)
                    copy.signal(dragon, ruleRimefang, 1);
                if (airborne) // "Alas, brave, brave adventurers, your meddling has reached its end. ..."
                    copy.sayText(airborne, 37_233);
                sequence.after(Step.taunt, 22.seconds);
                sequence.after(Step.arrive, 34.seconds);
            }
            else if (e.id == markRimefang && e.from == scourgelord && dragon)
                copy.signal(dragon, markRimefang, e.value);
        }

        private void collapse(ref InstanceContext copy)
        {
            EntityRef[5] players;
            foreach (player; players[0 .. copy.players(players[])])
            {
                Location at;
                if (!copy.alive(player) || !copy.locationOf(player, at) || at.x < 970 || at.x > 1090
                    || at.y < -145 || at.y > 88)
                    continue;
                at.x += cast(int)copy.random(7) - 3;
                at.y += cast(int)copy.random(7) - 3;
                copy.summon(icicle, at, 6500);
            }
        }

        private void arrive(ref InstanceContext copy)
        {
            if (airborne)
                copy.despawn(airborne);
            airborne = EntityRef.init;
            scourgelord = copy.summon(tyrannus, overlook);
            if (!scourgelord)
            {
                sequence.after(Step.arrive, 2.seconds);
                return;
            }
            copy.unitFlags(scourgelord, shielded, set: false);
            copy.signal(scourgelord, readyTyrannus);
            copy.attack(scourgelord, copy.anyPlayer());
        }

        private void welcome(ref InstanceContext copy)
        {
            if (concluded || !team)
                return;
            concluded = true;
            if (dragon)
                copy.despawn(dragon);
            copy.loadCell(exit);
            copy.summon(team == 2 ? 38_189u : 38_188u, exit);
            Location at = exit;
            at.y -= 9;
            copy.summon(team == 2 ? 37_581u : 37_580u, at);
        }

        void on(ref InstanceContext copy, Step step)
        {
            final switch (step)
            {
            case Step.collapse: collapse(copy); break;
            case Step.taunt:
                if (airborne) // "Ha, such an amusing gesture from the rabble. ..."
                    copy.sayText(airborne, 37_234);
                break;
            case Step.arrive: arrive(copy); break;
            case Step.dismissal:
                if (airborne) // "Do not think that I shall permit you entry into my master's sanctum so easily. ..."
                    copy.sayText(airborne, 36_853);
                sequence.after(Step.verdict, 2.seconds);
                break;
            case Step.verdict:
                if (witness)
                {
                    // "A fitting end for a traitor. ..." or "What a cruel end. Come, heroes. ..."
                    copy.sayText(witness, team == 2 ? 36_847 : 36_855);
                    copy.despawn(witness, 8000);
                }
                witness = EntityRef.init;
                sequence.after(Step.ambush, 6.seconds);
                break;
            case Step.ambush:
                if (airborne) // "Your pursuit shall be in vain, intruders, ..."
                    copy.sayText(airborne, 36_708);
                if (const player = copy.anyPlayer())
                {
                    Location at;
                    if (copy.locationOf(player, at))
                    {
                        at.x += 9;
                        foreach (entry; [36_886u, 36_877, 36_877])
                        {
                            at.y += 4;
                            copy.summon(entry, at, 28_000, player);
                        }
                    }
                }
                break;
            }
        }

        void on(ref InstanceContext copy, const ref CreatureDied e)
        {
            switch (e.creature.entry)
            {
            case garfrost:
                defeated |= 1;
                copy.completeEncounter(0);
                clearCover(copy);
                if (airborne)
                    copy.sayText(airborne, 36_765); // "Another shall take his place. You waste your time."
                break;
            case ick:
                defeated |= 2;
                copy.completeEncounter(1);
                Location beside;
                if (copy.locationOf(e.creature, beside))
                {
                    beside.x += 5;
                    witness = copy.summon(team == 2 ? sylvanas : jaina, beside, 90_000);
                }
                break;
            case tyrannus:
                if (e.creature != scourgelord)
                    return;
                defeated |= 4;
                copy.completeEncounter(2);
                copy.bindPlayers();
                welcome(copy);
                break;
            default: return;
            }
            gates(copy);
        }

        void on(ref InstanceContext copy, const ref CreatureEvaded e)
        {
            if (e.creature == scourgelord)
            {
                copy.unitFlags(scourgelord, shielded);
                copy.despawn(scourgelord);
                scourgelord = EntityRef.init;
                reached = false;
                if (dragon)
                    copy.signal(dragon, ruleRimefang, 0);
            }
        }

        void on(ref InstanceContext copy, const ref Asked e)
        {
            if (e.id == quarryProgress)
                copy.answer(defeated);
            else if (e.id == rescuers)
                copy.answer(team);
            else if (e.id == cavernState)
                copy.answer(collapsing);
        }
    }

    @areaTrigger("wrath_pit_of_saron_cavern")
    struct Cavern
    {
        void on(ref AreaTriggerContext at, const ref TriggerEntered e)
        {
            at.signalDungeon(e.trigger == 5580 ? enterTunnel : leaveTunnel);
        }
    }

    @areaTrigger("wrath_pit_of_saron_platform")
    struct Overlook
    {
        void on(ref AreaTriggerContext at, const ref TriggerEntered e)
        {
            at.signalDungeon(platformReached);
        }
    }
}
