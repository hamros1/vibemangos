/// Crimson Hall progression and the Blood Prince Council's linked deaths.
module dmangos.content.icecrowncrimsonhall;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.icecrowncouncil : councilState, councilIntro, orb, princes, visitor;
    import dmangos.content.icecrownbloodqueen : bloodQueenState, queenEntry;
    import dmangos.content.icecrownweeklies : BloodQuickening, crimsonHallReached, ExecutionStep;

    private enum uint entrance = 201_376, queenDoor = 201_746, bloodSigil = 202_183;
    private enum uint[2] councilExits = [201_377, 201_378];

    package struct CrimsonHall
    {
        private EncounterState council, queen;
        private EntityRef controller, guest, queenBoss;
        private EntityRef[3] prince;
        private EntityRef wayIn, queenRoom, sigil;
        private EntityRef[2] passages;
        private BloodQuickening quickening;

        void restored(ref InstanceContext copy)
        {
            if (copy.entryKilled(orb))
                council = EncounterState.done;
            if (copy.entryKilled(queenEntry))
                queen = EncounterState.done;
        }

        void loaded(ref InstanceContext copy, const ref CreatureLoaded e)
        {
            if (e.summoned)
                return;
            const creature = e.creature;
            switch (creature.entry)
            {
            case orb: controller = creature; return;
            case visitor: guest = creature; break;
            case queenEntry: queenBoss = creature; break;
            default:
                foreach (i, entry; princes)
                    if (creature.entry == entry)
                        prince[i] = creature;
                break;
            }
            if (creature == queenBoss)
                copy.unitFlags(creature, UnitFlag.immuneToPlayer, set: council != EncounterState.done);
            else if (council == EncounterState.done && !copy.killed(creature)
                && (creature == guest || creature == prince[0] || creature == prince[1] || creature == prince[2]))
                copy.despawn(creature);
        }

        void loaded(ref InstanceContext copy, const ref ObjectLoaded e)
        {
            switch (e.object.entry)
            {
            case entrance: wayIn = e.object; break;
            case councilExits[0]: passages[0] = e.object; break;
            case councilExits[1]: passages[1] = e.object; break;
            case queenDoor: queenRoom = e.object; break;
            case bloodSigil: sigil = e.object; break;
            default: return;
            }
            update(copy);
        }

        private void update(ref InstanceContext copy)
        {
            if (wayIn)
                copy.door(wayIn, council != EncounterState.inProgress);
            foreach (passage; passages)
                if (passage)
                    copy.door(passage, council == EncounterState.done);
            if (queenRoom)
                copy.door(queenRoom, council == EncounterState.done && queen != EncounterState.inProgress);
            if (sigil)
                copy.door(sigil, queen != EncounterState.done);
            if (queenBoss && copy.alive(queenBoss))
                copy.unitFlags(queenBoss, UnitFlag.immuneToPlayer, set: council != EncounterState.done);
        }

        void run(ref InstanceContext copy, ref Schedule!ExecutionStep steps)
        {
            quickening.pass(copy, steps);
        }

        bool signaled(ref InstanceContext copy, const ref Signal e, ref Schedule!ExecutionStep steps)
        {
            if (e.id == crimsonHallReached)
            {
                if (queen != EncounterState.done)
                    quickening.begin(copy, steps);
                return true;
            }
            if (e.id == councilIntro)
            {
                if (controller && e.from.isPlayer && council != EncounterState.done)
                    copy.signal(controller, councilIntro);
                return true;
            }
            if (e.id == councilState && e.from == controller && council != EncounterState.done)
            {
                council = cast(EncounterState) e.value;
                update(copy);
                return true;
            }
            if (e.id == bloodQueenState && e.from == queenBoss && queen != EncounterState.done)
            {
                queen = cast(EncounterState) e.value;
                update(copy);
                if (queen == EncounterState.done)
                {
                    quickening.queenDied(copy, steps);
                    copy.bindPlayers();
                    copy.checkpoint();
                }
                return true;
            }
            return false;
        }

        void actorDied(ref InstanceContext copy, const ref CreatureDied e)
        {
            if (e.creature != controller || council != EncounterState.inProgress)
                return;
            council = EncounterState.done;
            EntityRef player = e.killer.isPlayer ? e.killer : copy.ownerOf(e.killer);
            if (!player)
                player = copy.anyPlayer();
            foreach (who; prince)
                if (copy.alive(who))
                    copy.defeatCreature(who, player);
            update(copy);
            copy.bindPlayers();
            copy.checkpoint();
        }

        bool asked(ref InstanceContext copy, const ref Asked e)
        {
            if (e.id == councilState)
                copy.answer(council);
            else if (e.id == bloodQueenState)
                copy.answer(queen);
            else
                return false;
            return true;
        }
    }
}
