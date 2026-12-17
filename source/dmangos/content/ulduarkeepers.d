/// The four Keeper encounters' doors, caches, and the gate below the Observation Ring.
module dmangos.content.ulduarkeepers;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.ulduarhodir : hodirEntry, hodirState, hodirRare, prepareHodir;
    import dmangos.content.ulduarthorim : thorimEntry, colossusEntry, giantEntry, thorimState, corridorState,
        thorimHard,
        thorimLever, thorimFaction;
    import dmangos.content.ulduarfreya : freyaEntry, freyaState, killedElders, freyaHard, elders;
    import dmangos.content.ulduarmimiron : baseEntry, mimironEntry, mimironState, mimironHard;
    import dmangos.content.ulduarvezax : keepersFreed;

    private enum uint keeperGate = 194_255, firstCorridorDoor = 194_557, secondCorridorDoor = 194_558;
    private enum uint towerField = 194_559, portcullis = 194_560;
    private enum uint lever = 194_264, emergencyButton = 194_739;
    private enum uint[4] keeperEntries = [hodirEntry, thorimEntry, freyaEntry, mimironEntry];
    private enum uint[4] keeperBits = [7, 8, 9, 10];
    private enum uint[3] keeperCredits = [64_899, 64_985, 65_074]; // Mimiron's is the death of his Leviathan
    private enum Tag[4] states = [hodirState, thorimState, freyaState, mimironState];
    private enum Tag[4] hardModes = [hodirRare, thorimHard, freyaHard, mimironHard];
    private enum uint[4] winterCaches = [194_307, 194_308, 194_200, 194_201];
    private enum uint[4] stormCaches = [194_312, 194_315, 194_313, 194_314];
    private enum uint[4] innovationCaches = [194_789, 194_956, 194_957, 194_958];

    package struct KeeperWings
    {
        ubyte cleared, killedElderMask;
        ubyte[4] reward; /// the rare cache, Sif, living elders, Emergency Mode
        bool factionDecided, hordeRaid;
        @transient EncounterState[4] encounters;
        @transient EntityRef[4] keepers;
        @transient EntityRef[2] gauntletGuards;
        @transient EntityRef gate, gauntletEntry, gauntletMiddle, gauntletEnd, field;
        @transient bool leverPulled;
        @transient ubyte gauntletClears;

        void restored(ref InstanceContext copy)
        {
            foreach (i; 0 .. keeperEntries.length)
                if (cleared & (1u << i))
                    encounters[i] = EncounterState.done;
            if (encounters[1] != EncounterState.done) // the way to Thorim is fought from its start
            {
                copy.respawnKilled(colossusEntry);
                copy.respawnKilled(giantEntry);
            }
        }

        void playerEntered(ref InstanceContext copy, const ref PlayerEntered e)
        {
            if (!factionDecided)
            {
                factionDecided = true;
                hordeRaid = copy.horde(e.player);
                copy.checkpoint();
            }
            if (!(cleared & 1) && keepers[0])
                copy.signal(keepers[0], prepareHodir, hordeRaid ? 1 : 0);
        }

        void loaded(ref InstanceContext copy, const ref CreatureLoaded e)
        {
            if (e.summoned)
                return;
            foreach (i, entry; keeperEntries)
                if (e.creature.entry == entry)
                {
                    keepers[i] = e.creature;
                    if (encounters[i] == EncounterState.done)
                        copy.despawn(e.creature);
                    else if (i == 0 && factionDecided)
                        copy.signal(e.creature, prepareHodir, hordeRaid ? 1 : 0);
                    return;
                }
            if (e.creature.entry == colossusEntry)
                gauntletGuards[0] = e.creature;
            else if (e.creature.entry == giantEntry)
                gauntletGuards[1] = e.creature;
            else
                return;
            updateDoors(copy);
        }

        void loaded(ref InstanceContext copy, const ref ObjectLoaded e)
        {
            switch (e.object.entry)
            {
            case keeperGate: gate = e.object; break;
            case firstCorridorDoor: gauntletMiddle = e.object; break;
            case secondCorridorDoor: gauntletEnd = e.object; break;
            case towerField: field = e.object; break;
            case portcullis: gauntletEntry = e.object; break;
            case lever, emergencyButton:
                copy.objectFlags(e.object, 0, ObjectFlag.noInteract);
                return;
            default:
                if (isCache(e.object.entry) && !releasedCache(e.object.entry, copy.difficulty & 1))
                    copy.despawnObject(e.object);
                return;
            }
            updateDoors(copy);
        }

        void died(ref InstanceContext copy, const ref CreatureDied e)
        {
            if (e.summoned)
                return;
            foreach (i, entry; elders)
                if (e.creature.entry == entry)
                {
                    killedElderMask |= cast(ubyte)(1u << i);
                    copy.checkpoint();
                    return;
                }
            if (e.creature.entry == colossusEntry)
                gauntletClears |= 1;
            else if (e.creature.entry == giantEntry)
                gauntletClears |= 2;
            else
                return;
            updateDoors(copy);
        }

        bool signaled(ref InstanceContext copy, const ref Signal e)
        {
            if (e.id == thorimLever && e.from.entry == lever)
            {
                leverPulled = encounters[1] == EncounterState.inProgress;
                updateDoors(copy);
                return true;
            }
            foreach (i, keeper; keepers)
                if (keeper && e.from == keeper)
                {
                    if (e.id == hardModes[i])
                    {
                        reward[i] = cast(ubyte)e.value;
                        return true;
                    }
                    if (e.id == states[i])
                    {
                        setEncounter(copy, i, cast(EncounterState)e.value);
                        return true;
                    }
                }
            return false;
        }

        private void setEncounter(ref InstanceContext copy, size_t i, EncounterState state)
        {
            if (encounters[i] == EncounterState.done)
                return;
            encounters[i] = state;
            if (state == EncounterState.done)
            {
                cleared |= cast(ubyte)(1u << i);
                award(copy, i, copy.difficulty & 1);
                copy.completeEncounter(cast(ubyte)keeperBits[i]);
                copy.bindPlayers();
                if (i < keeperCredits.length)
                    copy.creditSpell(keeperCredits[i], keepers[i]);
                else
                    defeatMachine(copy);
            }
            else if (i == 1 && state == EncounterState.notStarted)
            {
                leverPulled = false;
                gauntletClears = 0;
                copy.respawnKilled(colossusEntry);
                copy.respawnKilled(giantEntry);
            }
            updateDoors(copy);
        }

        /// Mimiron lives on: the wreck of his Leviathan Mk II is the kill.
        private void defeatMachine(ref InstanceContext copy)
        {
            Location at;
            EntityRef[1] machine;
            if (copy.locationOf(keepers[3], at) && copy.creaturesNear(at, baseEntry, 150, machine[]))
                copy.defeatCreature(machine[0], copy.anyPlayer());
        }

        private void updateDoors(ref InstanceContext copy)
        {
            if (gate)
                copy.door(gate, cleared == 15);
            if (gauntletEntry)
                copy.door(gauntletEntry, leverPulled || encounters[1] == EncounterState.done);
            if (gauntletMiddle)
                copy.door(gauntletMiddle, (gauntletClears & 1) || encounters[1] == EncounterState.done);
            if (gauntletEnd)
                copy.door(gauntletEnd, (gauntletClears & 2) || encounters[1] == EncounterState.done);
            if (field)
                copy.door(field, encounters[1] != EncounterState.inProgress);
            foreach (i, guard; gauntletGuards)
                if (guard && copy.alive(guard))
                {
                    const unlocked = leverPulled && (i == 0 || (gauntletClears & 1) != 0);
                    copy.unitFlags(guard, UnitFlag.immuneToPlayer, set: !unlocked);
                }
        }

        private void award(ref InstanceContext copy, size_t i, uint mode)
        {
            enum uint lifetime = 604_800;
            switch (i)
            {
            case 0:
                copy.respawnObject(winterCaches[mode], lifetime);
                if (reward[i])
                    copy.respawnObject(winterCaches[mode + 2], lifetime);
                return;
            case 1:
                copy.respawnObject(stormCaches[mode + (reward[i] ? 2 : 0)], lifetime);
                return;
            case 2:
                copy.respawnObject(freyaCache(mode), lifetime);
                return;
            case 3:
                copy.respawnObject(innovationCaches[mode + (reward[i] ? 2 : 0)], lifetime);
                return;
            default: return;
            }
        }

        private uint freyaCache(uint mode)
        {
            import core.bitop : popcnt;

            return 194_324 + (mode ? 4 : 0) + popcnt(reward[2]);
        }

        private bool isCache(uint entry)
        {
            import std.algorithm.searching : canFind;

            return winterCaches[].canFind(entry) || stormCaches[].canFind(entry) || innovationCaches[].canFind(entry)
                || (entry >= 194_324 && entry <= 194_331);
        }

        private bool releasedCache(uint entry, uint mode)
        {
            return ((cleared & 1) && (entry == winterCaches[mode] || (reward[0] && entry == winterCaches[mode + 2])))
                || ((cleared & 2) && entry == stormCaches[mode + (reward[1] ? 2 : 0)])
                || ((cleared & 4) && entry == freyaCache(mode))
                || ((cleared & 8) && entry == innovationCaches[mode + (reward[3] ? 2 : 0)]);
        }

        bool asked(ref InstanceContext copy, const ref Asked e)
        {
            foreach (i, key; states)
                if (e.id == key)
                {
                    copy.answer(encounters[i]);
                    return true;
                }
            switch (e.id)
            {
            case corridorState: copy.answer(gauntletClears == 3 ? 2 : gauntletClears & 1); return true;
            case thorimFaction: copy.answer(hordeRaid); return true;
            case killedElders: copy.answer(killedElderMask); return true;
            case keepersFreed: copy.answer(cleared == 15); return true;
            default: return false;
            }
        }
    }
}
