/// The Upper Spire's throne teleporter, the collapsing rim, and the final cutscene.
module dmangos.content.icecrownthrone;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.icecrownlichking : lichKing, tirion, throneOpen, lichKingState, throneIntro, throneRim,
        thronePlatform, throneRimWarning, throneResurrect, tirionAt, platform, corpseTerenas;

    import dmangos.content.icecrownplagueworks : putricide;
    import dmangos.content.icecrownbloodqueen : queenEntry;
    import dmangos.content.icecrownfrostmourne : spiritRoom;

    private enum Tag throneEntered = tag!"icecrown.throne_entered";
    private enum uint frozenThrone = 70_860, massResurrection = 72_423, fallOfTheLichKing = 16;
    private enum uint platformEntry = 202_161, rimEntry = 202_078;
    private enum uint wind = 202_188, frozenEdge = 202_189, edgeWarning = 202_190;

    @areaTrigger("icecrown_frozen_throne_entrance")
    struct FrozenThroneEntrance
    {
        void on(ref AreaTriggerContext at, const ref TriggerEntered e)
        {
            if (at.askDungeon(throneOpen) && at.askDungeon(lichKingState) != EncounterState.inProgress
                && at.castSpell(e.player, frozenThrone, e.player, triggered: false) == ActionResult.ok)
            {
                at.consume();
                at.signalDungeon(throneEntered);
            }
        }
    }

    package struct FrozenThrone
    {
        private EntityRef boss, highlord, rim, floor, winterWind, frostedRim, warning;
        private EncounterState fight;
        private bool hasRim = true, platformBroken;

        void restored(ref InstanceContext copy)
        {
            if (copy.entryKilled(lichKing))
                fight = EncounterState.done;
        }

        void playerEntered(ref InstanceContext copy, EntityRef player)
        {
            Location at;
            if (copy.locationOf(player, at) && at.distanceSq(spiritRoom) <= 70 * 70)
                copy.teleportToSpellDestination(player, frozenThrone);
        }

        private bool open(ref InstanceContext copy, bool sindragosaDefeated) const
        {
            return fight == EncounterState.done
                || (sindragosaDefeated && copy.entryKilled(putricide) && copy.entryKilled(queenEntry));
        }

        void loaded(ref InstanceContext copy, const ref CreatureLoaded e)
        {
            if (e.creature.entry == lichKing && !e.summoned)
                boss = e.creature;
            else if (e.creature.entry == tirion)
                highlord = e.creature;
        }

        void loaded(ref InstanceContext copy, const ref ObjectLoaded e)
        {
            switch (e.object.entry)
            {
            case rimEntry:
                rim = e.object;
                copy.building(rim, hasRim ? DestructionState.intact : DestructionState.destroyed);
                break;
            case platformEntry:
                floor = e.object;
                copy.building(floor, platformBroken ? DestructionState.damaged : DestructionState.intact);
                break;
            case wind: winterWind = e.object; break;
            case frozenEdge: frostedRim = e.object; break;
            case edgeWarning: warning = e.object; break;
            default: break;
            }
        }

        bool signaled(ref InstanceContext copy, const ref Signal e, bool sindragosaDefeated)
        {
            if (e.id == throneEntered)
            {
                if (fight != EncounterState.done && e.from.isPlayer && !copy.alive(highlord)
                    && open(copy, sindragosaDefeated))
                    highlord = copy.summon(tirion, tirionAt);
                return true;
            }
            if (e.id == throneIntro)
            {
                if (e.from == highlord && boss && fight == EncounterState.notStarted && open(copy, sindragosaDefeated))
                    copy.signal(boss, throneIntro, e.value);
                return true;
            }
            if (e.from != boss)
                return false;
            switch (e.id)
            {
            case lichKingState:
                const before = fight;
                fight = cast(EncounterState) e.value;
                if (fight == EncounterState.done && before != EncounterState.done)
                    awardVictory(copy);
                break;
            case throneRim:
                updateRim(copy, e.value != 0);
                break;
            case throneRimWarning:
                if (warning)
                    copy.door(warning, e.value != 0);
                break;
            case thronePlatform:
                platformBroken = e.value != 0;
                if (floor)
                    copy.building(floor, platformBroken ? DestructionState.damaged : DestructionState.intact);
                break;
            case throneResurrect:
                offerResurrections(copy);
                break;
            default: return false;
            }
            return true;
        }

        private void updateRim(ref InstanceContext copy, bool restored)
        {
            hasRim = restored;
            if (rim)
                copy.building(rim, restored ? DestructionState.intact : DestructionState.destroyed);
            if (frostedRim)
                copy.door(frostedRim, restored);
            if (winterWind)
                copy.door(winterWind, restored);
            if (warning)
                copy.door(warning, open: false);
        }

        private void offerResurrections(ref InstanceContext copy)
        {
            EntityRef[1] deadKing;
            if (!copy.creaturesNear(platform, corpseTerenas, 100, deadKing[]))
                return;
            EntityRef[25] raid;
            foreach (player; raid[0 .. copy.players(raid[])])
                if (!copy.alive(player) && onThrone(copy, player))
                    copy.castSpell(deadKing[0], massResurrection, player);
        }

        private void awardVictory(ref InstanceContext copy)
        {
            EntityRef[25] raid;
            foreach (player; raid[0 .. copy.players(raid[])])
                if (onThrone(copy, player))
                    copy.playMovie(player, fallOfTheLichKing);
            copy.bindPlayers();
            copy.checkpoint();
        }

        private bool onThrone(ref InstanceContext copy, EntityRef player)
        {
            Location at;
            return copy.locationOf(player, at) && at.distanceSq(platform) <= 90 * 90;
        }

        bool asked(ref InstanceContext copy, const ref Asked e, bool sindragosaDefeated)
        {
            if (e.id == throneOpen)
                copy.answer(open(copy, sindragosaDefeated));
            else if (e.id == lichKingState)
                copy.answer(fight);
            else
                return false;
            return true;
        }
    }
}
