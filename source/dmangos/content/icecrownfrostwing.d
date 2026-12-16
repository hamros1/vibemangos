/// The Frostwing Halls gates, Valithria's reward, and the entrance to Sindragosa's lair.
module dmangos.content.icecrownfrostwing;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.icecrownsvalna : crokEntry, svalnaEntry, frostwingStart, svalnaState, resetFrostwing,
        captains, vrykul;
    import dmangos.content.icecrowndreamwalker : dragonEntry, dreamwalkerState;
    import dmangos.content.icecrownsindragosa : sindragosaEntry, sindragosaState, rimefang, spinestalker, lairEntered,
        arena;
    import dmangos.content.icecrownweeklies : essencePreserved;
    import dmangos.content.icecrownsindragosa : iceBlockFormed, iceBlockMelted, iceTomb;

    package enum uint lairTransporter = 202_246;
    package enum Tag lairUnlocked = tag!"icecrown.lair_unlocked";
    private enum uint frostwingDoor = 201_919, dragonEntrance = 201_375, dragonExit = 201_374;
    private enum uint sindragosaDoor = 201_373, shortcutIn = 201_369, shortcutOut = 201_379, frostSigil = 202_181;
    private enum uint[4] roosts = [201_380, 201_381, 201_382, 201_383];
    private enum uint[4] cache = [201_959, 202_338, 202_339, 202_340];
    private enum uint iceBlock = 201_722, dreamwalkerGiver = 38_589; // Respite for a Tormented Soul
    private immutable Location rewardAt = Location(4203.70f, 2484.83f, 364.956f);
    private immutable Location giverAt = Location(4203.65f, 2483.89f, 364.961f, 0);
    private enum ubyte healed = 1, killed = 2, rewardPlaced = 4, reached = 8;
    private enum ubyte dreamwalkerEncounterBit = 9, sindragosaEncounterBit = 10; // DungeonEncounter.dbc.

    package struct Frostwing
    {
        private EncounterState escort, dream, frostwyrm;
        private EntityRef crok, svalna, valithria, sindragosa;
        private EntityRef entrance, chamber, beyond, lair, shortIn, shortOut, sigil, pad;
        private EntityRef[4] roost;
        private EntityRef[ulong] iceBlocks;
        private EntityRef giver;
        private bool preserved;

        void restored(ref InstanceContext copy, ubyte saved)
        {
            if (copy.entryKilled(svalnaEntry))
                escort = EncounterState.done;
            if (saved & healed)
            {
                dream = EncounterState.done;
                copy.completeEncounter(dreamwalkerEncounterBit);
                copy.waitForPlayer();
            }
            if (saved & killed)
            {
                frostwyrm = EncounterState.done;
                copy.completeEncounter(sindragosaEncounterBit);
            }
        }

        void loaded(ref InstanceContext copy, const ref CreatureLoaded e)
        {
            switch (e.creature.entry)
            {
            case crokEntry: crok = e.creature; break;
            case svalnaEntry: svalna = e.creature; break;
            case dragonEntry:
                valithria = e.creature;
                if (dream == EncounterState.done)
                    copy.despawn(valithria, 1);
                break;
            case sindragosaEntry: sindragosa = e.creature; break;
            default: break;
            }
        }

        void loaded(ref InstanceContext copy, const ref ObjectLoaded e, ubyte saved)
        {
            switch (e.object.entry)
            {
            case frostwingDoor: entrance = e.object; break;
            case dragonEntrance: chamber = e.object; break;
            case dragonExit: beyond = e.object; break;
            case sindragosaDoor: lair = e.object; break;
            case shortcutIn: shortIn = e.object; break;
            case shortcutOut: shortOut = e.object; break;
            case frostSigil: sigil = e.object; break;
            case lairTransporter: pad = e.object; break;
            default:
                foreach (i, entry; roosts)
                    if (e.object.entry == entry)
                    {
                        roost[i] = e.object;
                        copy.door(e.object, dream == EncounterState.inProgress);
                        return;
                    }
                return;
            }
            update(copy, saved);
        }

        @property bool sindragosaDefeated() const { return frostwyrm == EncounterState.done; }

        /// Whether the raid's Life Crystals saved Sindragosa's spirit in this attempt.
        @property bool spiritSaved() const { return preserved; }

        private void update(ref InstanceContext copy, ubyte saved)
        {
            if (entrance)
                copy.door(entrance, escort != EncounterState.inProgress);
            if (chamber)
                copy.door(chamber, escort == EncounterState.done && dream != EncounterState.inProgress);
            if (beyond)
                copy.door(beyond, dream == EncounterState.done);
            foreach (gate; roost)
                if (gate)
                    copy.door(gate, dream == EncounterState.inProgress);
            if (lair)
                copy.door(lair, dream == EncounterState.done && frostwyrm != EncounterState.inProgress);
            if (shortIn)
                copy.door(shortIn, dream == EncounterState.done);
            if (shortOut)
                copy.door(shortOut, dream == EncounterState.done);
            if (sigil)
                copy.door(sigil, frostwyrm != EncounterState.done);
            if (pad)
            {
                const enabled = (saved & reached) != 0;
                const locked = ObjectFlag.locked | ObjectFlag.noInteract;
                copy.door(pad, enabled);
                copy.objectFlags(pad, enabled ? 0 : locked, enabled ? locked : 0);
            }
        }

        bool signaled(ref InstanceContext copy, const ref Signal e, ref ubyte saved)
        {
            if (e.from.entry == iceTomb && (e.id == iceBlockFormed || e.id == iceBlockMelted))
            {
                showIceBlock(copy, e.from, e.id == iceBlockFormed);
                return true;
            }
            if (e.id == essencePreserved)
            {
                preserved = true;
                return true;
            }
            if (e.id == frostwingStart)
            {
                if (crok && e.from.isPlayer && escort == EncounterState.notStarted)
                    copy.signal(crok, frostwingStart, cast(int) e.from.guid);
                return true;
            }
            if (e.id == lairEntered)
            {
                if (e.from.isPlayer && dream == EncounterState.done)
                {
                    trySummonSindragosa(copy);
                    if (!(saved & reached))
                    {
                        saved |= reached;
                        update(copy, saved);
                        copy.checkpoint();
                    }
                }
                return true;
            }
            if (e.id == svalnaState && (e.from == crok || e.from == svalna) && escort != EncounterState.done)
            {
                const failed = escort != EncounterState.notStarted && e.value == EncounterState.notStarted;
                escort = cast(EncounterState) e.value;
                if (failed)
                    resetEscort(copy);
                update(copy, saved);
                if (escort == EncounterState.done)
                {
                    copy.bindPlayers();
                    copy.checkpoint();
                }
                return true;
            }
            if (e.id == dreamwalkerState && e.from == valithria && dream != EncounterState.done)
            {
                dream = cast(EncounterState) e.value;
                if (dream == EncounterState.done)
                {
                    saved |= healed;
                    copy.completeEncounter(dreamwalkerEncounterBit);
                    grantReward(copy, saved);
                    summonGiver(copy);
                    copy.bindPlayers();
                }
                update(copy, saved);
                return true;
            }
            if (e.id == sindragosaState && e.from == sindragosa && frostwyrm != EncounterState.done)
            {
                frostwyrm = cast(EncounterState) e.value;
                if (frostwyrm != EncounterState.done)
                    preserved = false;
                if (frostwyrm == EncounterState.done)
                {
                    saved |= killed;
                    copy.completeEncounter(sindragosaEncounterBit);
                    copy.bindPlayers();
                }
                update(copy, saved);
                return true;
            }
            return false;
        }

        private void showIceBlock(ref InstanceContext copy, EntityRef tomb, bool frozen)
        {
            if (auto existing = tomb.guid in iceBlocks)
            {
                if (!frozen)
                {
                    copy.despawnObject(*existing);
                    iceBlocks.remove(tomb.guid);
                }
            }
            else if (frozen && frostwyrm == EncounterState.inProgress)
            {
                Location at;
                if (copy.locationOf(tomb, at))
                    if (const block = copy.summonObject(iceBlock, at, 120))
                    {
                        copy.objectFlags(block, ObjectFlag.noInteract, 0);
                        iceBlocks[tomb.guid] = block;
                    }
            }
        }

        private void resetEscort(ref InstanceContext copy)
        {
            copy.signal(crok, resetFrostwing);
            copy.signal(svalna, resetFrostwing);
            Location at;
            if (copy.locationOf(crok, at))
            {
                EntityRef[1] actor;
                foreach (entry; captains)
                {
                    if (copy.creaturesNear(at, entry, 160, actor[]))
                        copy.signal(actor[0], resetFrostwing);
                    copy.respawnKilled(entry);
                }
            }
            else
                foreach (entry; captains)
                    copy.respawnKilled(entry);
            foreach (entry; vrykul)
                copy.respawnKilled(entry);
        }

        void creatureDied(ref InstanceContext copy, const ref CreatureDied e)
        {
            if (e.creature.entry == rimefang || e.creature.entry == spinestalker)
                trySummonSindragosa(copy);
        }

        private void trySummonSindragosa(ref InstanceContext copy)
        {
            if (dream != EncounterState.done || frostwyrm == EncounterState.done || copy.alive(sindragosa)
                || !copy.entryKilled(rimefang) || !copy.entryKilled(spinestalker))
                return;
            sindragosa = copy.summon(sindragosaEntry, arena);
        }

        void playerEntered(ref InstanceContext copy, EntityRef player, ref ubyte saved)
        {
            grantReward(copy, saved);
            if (saved & healed)
                summonGiver(copy);
            Location at;
            if ((saved & reached) && copy.locationOf(player, at) && at.distanceSq(arena) <= 180 * 180)
                trySummonSindragosa(copy);
        }

        private void summonGiver(ref InstanceContext copy)
        {
            if (!giver && frostwyrm != EncounterState.done)
                giver = copy.summon(dreamwalkerGiver, giverAt);
        }

        private void grantReward(ref InstanceContext copy, ref ubyte saved)
        {
            if ((saved & (healed | rewardPlaced)) != healed)
                return;
            const entry = cache[copy.difficulty];
            if (const chest = copy.summonObject(entry, rewardAt, 604_800))
            {
                copy.objectFlags(chest, 0, ObjectFlag.locked | ObjectFlag.noInteract);
                saved |= rewardPlaced;
                copy.checkpointObject(chest);
            }
        }

        bool asked(ref InstanceContext copy, const ref Asked e, ubyte saved)
        {
            switch (e.id)
            {
            case svalnaState: copy.answer(escort); break;
            case dreamwalkerState: copy.answer(dream); break;
            case sindragosaState: copy.answer(frostwyrm); break;
            case lairUnlocked: copy.answer((saved & reached) ? EncounterState.done : EncounterState.notStarted); break;
            default: return false;
            }
            return true;
        }
    }
}
