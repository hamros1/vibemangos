/// Yogg-Saron's inner doors and the Celestial Planetarium's attempt window.
module dmangos.content.ulduardescent;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.ulduaryogg : saraEntry, brainEntry, brainHome, portal, yoggState, yoggPhase, activeVision,
        shatteredVision, visionEntered, visionExited, exitPortal, returnToRoom, chosenKeepers, chooseKeeper,
            observationKeepers, illusionRoom;
    import dmangos.content.ulduaralgalon : algalonEntry, algalonState, planetarium, planetariumOpened, planetariumTime,
        unlockPlanetarium, despawnObserver;

    package enum InnerStep : ubyte { clock }
    private enum uint prisonDoor = 194_773;
    private enum uint[3] planetariumDoors = [194_767, 194_911, 194_910];
    private enum uint[3] visionDoors = [194_637, 194_635, 194_636];
    private enum uint[2] keys = [194_628, 194_752], gifts = [194_821, 194_822];
    private enum uint algalonCredit = 65_184;
    private enum uint heraldArmor = 226, heraldWeapons = 232;
    private enum uint observerTimer = 4132, observerMinutes = 4131;

    package struct InnerSanctum
    {
        private bool freed, unlocked, observed;
        private ubyte assistance;
        private long deadline;
        @transient private EntityRef sara, brain, prison, observer;
        @transient private EntityRef[3] doorsToAlgalon;
        @transient private EntityRef[3] doors;
        @transient private EncounterState yogg, algalon;
        @transient private int vision = -1;
        @transient private ubyte phase;
        @transient private bool revealed, descentCleared, heraldGear;

        /// The attempt and the weapon recheck both qualified when Algalon was defeated.
        @property bool heraldQualified() const { return observed && heraldGear; }

        @property uint keepersHelping() const
        {
            import core.bitop : popcnt;

            return popcnt(assistance);
        }

        /// The vision the brain shows now (a room of `visionPortal`; none: -1).
        package @property int visionShown() const { return vision; }

        void playerEntered(ref InstanceContext copy, const ref PlayerEntered e)
        {
            Location at;
            if (unlocked && copy.locationOf(e.player, at) && at.distanceSq(planetarium) < 160 * 160)
                prepareObserver(copy);
        }

        void restored(ref InstanceContext copy, ref Schedule!InnerStep timers)
        {
            if (freed)
                yogg = EncounterState.done;
            if (observed)
                algalon = EncounterState.done;
            if (deadline && !observed)
                timers.every(InnerStep.clock, 1.seconds);
        }

        void loaded(ref InstanceContext copy, const ref CreatureLoaded e)
        {
            switch (e.creature.entry)
            {
            case saraEntry:
                sara = e.creature;
                if (freed)
                    copy.despawn(sara);
                break;
            case observationKeepers[0], observationKeepers[1], observationKeepers[2], observationKeepers[3]:
                foreach (i, entry; observationKeepers)
                    if (e.creature.entry == entry && (assistance & (1u << i)))
                        copy.despawn(e.creature);
                break;
            case brainEntry:
                brain = e.creature;
                if (freed)
                    copy.despawn(brain);
                else
                    copy.signal(brain, shatteredVision, revealed ? 1 : 0);
                break;
            default:
                break;
            }
        }

        void loaded(ref InstanceContext copy, const ref ObjectLoaded e)
        {
            if (e.object.entry == prisonDoor)
            {
                prison = e.object;
                updatePrison(copy);
                return;
            }
            foreach (i, entry; planetariumDoors)
                if (e.object.entry == entry)
                {
                    doorsToAlgalon[i] = e.object;
                    copy.door(e.object, unlocked);
                    return;
                }
            if (e.object.entry == gifts[copy.difficulty & 1] && !observed)
            {
                copy.despawnObject(e.object);
                return;
            }
            foreach (i, entry; visionDoors)
                if (e.object.entry == entry)
                {
                    doors[i] = e.object;
                    copy.door(e.object, revealed && vision == i);
                    return;
                }
            foreach (key; keys)
                if (e.object.entry == key && unlocked)
                {
                    releaseControl(copy, e.object);
                    prepareObserver(copy);
                    return;
                }
        }

        void descentOpened(ref InstanceContext copy)
        {
            descentCleared = true;
            updatePrison(copy);
        }

        private void updatePrison(ref InstanceContext copy)
        {
            if (prison)
                copy.door(prison, freed || (descentCleared && yogg != EncounterState.inProgress));
        }

        private void updateVision(ref InstanceContext copy, int response)
        {
            revealed = response == 1;
            foreach (i, door; doors)
                if (door)
                    copy.door(door, revealed && vision == i);
            copy.loadCell(brainHome);
            if (brain)
                copy.signal(brain, shatteredVision, response);
        }

        private void releaseControl(ref InstanceContext copy, EntityRef object)
        {
            copy.objectFlags(object, ObjectFlag.noInteract, 0);
            foreach (door; doorsToAlgalon)
                if (door)
                    copy.door(door, open: true);
        }

        bool signaled(ref InstanceContext copy, ref Schedule!InnerStep timers, const ref Signal e, ubyte freedKeepers)
        {
            if (e.from == sara && sara)
            {
                switch (e.id)
                {
                case yoggState:
                    yogg = cast(EncounterState)e.value;
                    if (yogg == EncounterState.done)
                    {
                        freed = true;
                        copy.completeEncounter(12);
                        copy.bindPlayers();
                    }
                    else if (yogg == EncounterState.notStarted)
                    {
                        updateVision(copy, -2);
                        if (brain)
                            copy.signal(brain, shatteredVision, -3);
                    }
                    updatePrison(copy);
                    return true;
                case yoggPhase: phase = cast(ubyte)e.value; return true;
                case activeVision: vision = e.value; return true;
                case shatteredVision: updateVision(copy, e.value); return true;
                default: break;
                }
            }
            if (e.from.entry == portal && e.id == visionEntered && phase == 2 && sara)
            {
                copy.signal(sara, visionEntered);
                return true;
            }
            if (e.from.entry == exitPortal && e.id == visionExited)
            {
                copy.teleportToSpellDestination(EntityRef(cast(uint)e.value), returnToRoom);
                copy.removeAura(EntityRef(cast(uint)e.value), illusionRoom);
                return true;
            }
            if (e.id == chooseKeeper && yogg == EncounterState.notStarted)
            {
                foreach (i, entry; observationKeepers)
                    if (e.from.entry == entry && (freedKeepers & (1u << i)))
                    {
                        assistance |= cast(ubyte)(1u << i);
                        copy.despawn(e.from, 250);
                        copy.checkpoint();
                        return true;
                    }
            }
            if (e.id == unlockPlanetarium && e.from.entry == keys[copy.difficulty & 1] && !unlocked)
            {
                unlocked = true;
                releaseControl(copy, e.from);
                prepareObserver(copy);
                copy.checkpoint();
                return true;
            }
            if (e.from == observer && observer && e.id == algalonState)
            {
                if (observed)
                    return true;
                algalon = cast(EncounterState)e.value;
                if (algalon == EncounterState.inProgress)
                {
                    const levels = copy.equippedItemLevels();
                    heraldGear = copy.difficulty == 0 && levels.armor <= heraldArmor && levels.weapons <= heraldWeapons;
                    if (!deadline)
                    {
                        deadline = copy.unixTime + 3600;
                        timers.every(InnerStep.clock, 1.seconds);
                        updateClock(copy, timers);
                        copy.checkpoint();
                    }
                }
                else if (algalon == EncounterState.done)
                {
                    // A player can change weapons during the fight. Check again before giving the spell credit.
                    heraldGear = heraldGear && copy.equippedItemLevels().weapons <= heraldWeapons;
                    observed = true;
                    timers.clear();
                    copy.worldState(observerTimer, 0);
                    copy.respawnObject(gifts[copy.difficulty & 1], 604_800);
                    copy.completeEncounter(13);
                    copy.creditSpell(algalonCredit, e.from);
                    copy.bindPlayers();
                }
                return true;
            }
            return false;
        }

        private void prepareObserver(ref InstanceContext copy)
        {
            if (!unlocked || observed || (deadline && deadline <= copy.unixTime) || copy.alive(observer))
                return;
            copy.loadCell(planetarium);
            observer = copy.summon(algalonEntry, planetarium);
            if (observer)
                copy.keepLoaded(observer, on: true);
        }

        void updateClock(ref InstanceContext copy, ref Schedule!InnerStep timers)
        {
            if (observed || !deadline)
                return;
            const left = deadline - copy.unixTime;
            if (left <= 0)
            {
                timers.clear();
                copy.worldState(observerTimer, 0);
                if (observer)
                    copy.signal(observer, despawnObserver);
                algalon = EncounterState.notStarted;
            }
            else
            {
                copy.worldState(observerTimer, 1);
                copy.worldState(observerMinutes, cast(uint)((left + 59) / 60));
            }
        }

        bool asked(ref InstanceContext copy, const ref Asked e)
        {
            switch (e.id)
            {
            case yoggState: copy.answer(yogg); return true;
            case yoggPhase: copy.answer(phase); return true;
            case activeVision: copy.answer(vision); return true;
            case chosenKeepers: copy.answer(assistance); return true;
            case algalonState: copy.answer(algalon); return true;
            case planetariumOpened: copy.answer(unlocked); return true;
            case planetariumTime:
                const secondsLeft = deadline ? deadline - copy.unixTime : unlocked ? 3600 : 0;
                copy.answer(secondsLeft > 0 ? cast(int)secondsLeft : 0);
                return true;
            default: return false;
            }
        }
    }
}
