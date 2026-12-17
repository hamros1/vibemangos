/// Plagueworks doors and release valves share Icecrown Citadel's raid lockout.
module dmangos.content.icecrownplagueworks;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    package enum Tag festergutState = tag!"icecrown.festergut", rotfaceState = tag!"icecrown.rotface",
        putricideState = tag!"icecrown.putricide", laboratoryOpen = tag!"icecrown.laboratory_open",
        festergutStinky = tag!"icecrown.festergut_stinky", mutationPhase = tag!"icecrown.mutation_phase";
    private enum Tag releaseValve = tag!"icecrown.release_valve", beginAirlock = tag!"icecrown.begin_airlock";
    package enum uint festergut = 36_626, rotface = 36_627, putricide = 36_678;
    private enum uint gasValve = 201_616, oozeValve = 201_615, airlock = 201_612, plagueSigil = 202_182;
    private enum uint trap = 38_879, insect = 37_782, summonInsect = 70_484;
    private enum uint[3] entrances = [201_371, 201_370, 201_372];
    private enum uint[2] coloredDoors = [201_613, 201_614], tubes = [201_617, 201_618];
    private enum uint[2] valves = [gasValve, oozeValve];
    private enum uint[3] bosses = [festergut, rotface, putricide];
    private enum Tag[3] encounterTags = [festergutState, rotfaceState, putricideState];
    package enum uint professorProtection = UnitFlag.immuneToPlayer | UnitFlag.uninteractible;
    private enum ubyte bothValves = 0b11, airlockCleared = 0b100;
    private immutable Location[2] traps = [
        Location(4356.94f, 3098.38f, 367.82f),
        Location(4356.73f, 3133.53f, 382.31f),
    ];

    package enum PlagueStep : ubyte { insects, festergutMourned, rotfaceMourned }

    package struct Plagueworks
    {
        private EncounterState[3] state;
        private EntityRef[3] door, boss;
        private EntityRef[2] valve, pipe, coloredDoor;
        private EntityRef collision, sigil;
        private EntityRef[2] trapCasters;
        private EntityRef[] swarm;
        private ubyte waves;
        private bool trapStarted;
        private bool canMutate;

        void restored(ref InstanceContext copy)
        {
            foreach (i, entry; bosses)
                if (copy.entryKilled(entry))
                    state[i] = EncounterState.done;
        }

        void loaded(ref InstanceContext copy, const ref CreatureLoaded e, ubyte released)
        {
            if (e.summoned)
            {
                if (e.creature.entry == insect && trapStarted)
                {
                    swarm ~= e.creature;
                    if (auto player = copy.anyPlayer())
                        copy.attack(e.creature, player);
                }
                return;
            }
            if (e.creature.entry == trap)
            {
                Location at;
                if (copy.locationOf(e.creature, at))
                    trapCasters[at.y > 3116.0f ? 1 : 0] = e.creature;
                return;
            }
            foreach (i, entry; bosses)
                if (e.creature.entry == entry)
                {
                    boss[i] = e.creature;
                    if (entry == putricide)
                        setProfessor(copy, released);
                    return;
                }
        }

        void loaded(ref InstanceContext copy, const ref ObjectLoaded e, ubyte released)
        {
            if (remember(e.object))
                update(copy, released);
        }

        private bool remember(EntityRef object)
        {
            switch (object.entry)
            {
            case airlock: collision = object; return true;
            case plagueSigil: sigil = object; return true;
            default: break;
            }
            foreach (i, entry; entrances)
                if (object.entry == entry)
                {
                    door[i] = object;
                    return true;
                }
            foreach (i, entry; valves)
            {
                if (object.entry == entry)
                    valve[i] = object;
                else if (object.entry == coloredDoors[i])
                    coloredDoor[i] = object;
                else if (object.entry == tubes[i])
                    pipe[i] = object;
                else
                    continue;
                return true;
            }
            return false;
        }

        private void update(ref InstanceContext copy, ubyte released)
        {
            foreach (i, room; door)
                if (room)
                    copy.door(room, state[i] != EncounterState.inProgress
                        && (i < valves.length || (released & airlockCleared)));
            foreach (i, handle; valve)
            {
                const on = (released & (1u << i)) != 0;
                if (handle)
                {
                    const canUse = state[i] == EncounterState.done && !on;
                    copy.objectFlags(handle, canUse ? 0 : ObjectFlag.noInteract, canUse ? ObjectFlag.noInteract : 0);
                    copy.door(handle, on);
                }
                if (pipe[i])
                    copy.door(pipe[i], on);
                if (coloredDoor[i])
                    copy.door(coloredDoor[i], on);
            }
            if (collision)
                copy.door(collision, (released & bothValves) == bothValves && !trapStarted);
            if (sigil)
                copy.door(sigil, state[2] != EncounterState.done);
            setProfessor(copy, released);
        }

        private void setProfessor(ref InstanceContext copy, ubyte released)
        {
            if (boss[2])
                copy.unitFlags(boss[2], professorProtection, set: !(released & airlockCleared));
        }

        bool signaled(ref InstanceContext copy, const ref Signal e, ref ubyte released, ref Schedule!PlagueStep steps)
        {
            if (e.id == beginAirlock)
            {
                if (!trapStarted && released == bothValves)
                {
                    trapStarted = true;
                    waves = 3;
                    update(copy, released);
                    steps.after(PlagueStep.insects, 1.seconds);
                }
                return true;
            }
            if (e.id == festergutStinky)
            {
                if (copy.alive(boss[0]))
                    copy.signal(boss[0], festergutStinky);
                return true;
            }
            if (e.id == mutationPhase)
            {
                if (e.from == boss[2])
                    canMutate = e.value != 0;
                else if (canMutate && e.from.isPlayer && state[2] == EncounterState.inProgress)
                    copy.castSpell(e.from, copy.difficulty & 1 ? 71_503 : 70_311, e.from);
                return true;
            }
            if (e.id == releaseValve)
            {
                foreach (i, handle; valve)
                    if (handle && e.from == handle && state[i] == EncounterState.done && !(released & (1u << i)))
                    {
                        released |= cast(ubyte) (1u << i);
                        update(copy, released);
                        copy.checkpoint();
                        break;
                    }
                return true;
            }
            foreach (i, id; encounterTags)
                if (e.id == id && e.from == boss[i] && state[i] != EncounterState.done)
                {
                    state[i] = cast(EncounterState) e.value;
                    update(copy, released);
                    if (state[i] == EncounterState.done)
                    {
                        if (i < 2) // the professor has a word for each of his creations, from his balcony
                            steps.after(i ? PlagueStep.rotfaceMourned : PlagueStep.festergutMourned, 4.seconds);
                        copy.bindPlayers();
                        copy.checkpoint();
                    }
                    return true;
                }
            return false;
        }

        void run(ref InstanceContext copy, ref Schedule!PlagueStep steps, ref ubyte released, PlagueStep step)
        {
            if (step != PlagueStep.insects)
            {
                copy.sayText(boss[2], step == PlagueStep.rotfaceMourned ? 37_847 : 37_848);
                return;
            }
            const player = copy.anyPlayer();
            if (!player)
            {
                resetTrap(copy, released, steps);
                return;
            }
            if (waves)
            {
                --waves;
                foreach (i, caster; trapCasters)
                    foreach (_; 0 .. ((copy.difficulty & 1) ? 4 : 2))
                        if (!caster || copy.castSpell(caster, summonInsect, caster) != ActionResult.ok)
                            copy.summon(insect, traps[i], 20_000, player);
                steps.after(step, 8.seconds);
            }
            else
            {
                finishWave(copy, released);
                if (trapStarted)
                    steps.after(step, 1.seconds);
            }
        }

        void finishWave(ref InstanceContext copy, ref ubyte released)
        {
            import std.algorithm.searching : any;

            if (!trapStarted || waves || swarm.any!(actor => copy.alive(actor)))
                return;
            released |= airlockCleared;
            trapStarted = false;
            swarm = null;
            update(copy, released);
            copy.checkpoint();
        }

        void playerDied(ref InstanceContext copy, ubyte released, ref Schedule!PlagueStep steps)
        {
            if (trapStarted && !copy.anyPlayer())
                resetTrap(copy, released, steps);
        }

        private void resetTrap(ref InstanceContext copy, ubyte released, ref Schedule!PlagueStep steps)
        {
            steps.clear();
            trapStarted = false;
            foreach (actor; swarm)
                if (copy.alive(actor))
                    copy.despawn(actor);
            swarm = null;
            update(copy, released);
        }

        void asked(ref InstanceContext copy, const ref Asked e, ubyte released)
        {
            if (e.id == laboratoryOpen)
                copy.answer((released & airlockCleared) != 0);
            else if (e.id == mutationPhase)
                copy.answer(canMutate);
            else
                foreach (i, id; encounterTags)
                    if (e.id == id)
                    {
                        copy.answer(state[i]);
                        return;
                    }
        }
    }

    @areaTrigger("icecrown_plague_airlock")
    struct PlagueAirlock
    {
        void on(ref AreaTriggerContext at, const ref TriggerEntered e)
        {
            at.signalDungeon(beginAirlock);
        }
    }

    @gameObject("go_icecrown_plague_valve")
    struct PlagueValve
    {
        void on(ref GameObjectContext go, const ref ObjectUsed e)
        {
            go.consume();
            go.signalDungeon(releaseValve);
        }
    }
}
