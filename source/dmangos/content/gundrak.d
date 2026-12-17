/// Gundrak's altars, rotating bridge, and the heroic den below Moorabi.
module dmangos.content.gundrak;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.northrend_feats : Feats;

    package enum uint slad = 29_304, moorabi = 29_305, galdarah = 29_306, colossus = 29_307;
    package enum uint elemental = 29_573, eck = 29_932;
    private enum uint dweller = 29_920, eckDoor = 192_632, eckExit = 192_569, finalDoor = 192_568;
    private enum uint trapdoor = 193_188, bridgeCollision = 192_633, altarBeam = 30_298;
    private enum uint[2] ends = [193_208, 193_209];
    private enum uint[3] altars = [192_518, 192_520, 192_519];
    private enum uint[4] keys = [192_564, 192_567, 192_565, 192_566];
    private enum uint[3] beams = [57_071, 57_072, 57_068];
    private enum Tag offer = tag!"gundrak.altar_offer", turned = tag!"gundrak.bridge_altars";
    private immutable Location den = Location(1643.88, 936.28, 107.20, 0.67);
    private immutable Location[3] shrines = [Location(1775.29, 679.68, 129.24, 0),
        Location(1693.51, 743.59, 142.79, 0), Location(1772.22, 804.96, 129.24, 0)];

    @instance("wrath_gundrak")
    struct Gundrak
    {
        @transient Feats feats;

        void on(ref InstanceContext copy, const ref InstanceCondition e) { feats.judge(copy, e); }

        enum Step : ubyte { checkDen }
        @transient Schedule!Step sequence;
        ubyte defeated, offered;
        @transient EntityRef king, statue, ferocious, denGate, denExit, bridge, collision, finalGate;
        @transient EntityRef[2] exitGates;
        @transient EntityRef[3] altar;
        @transient EntityRef[4] key;
        @transient bool finalFight;

        void on(ref InstanceContext copy, const ref CreatureLoaded e)
        {
            if (e.creature.entry == galdarah)
            {
                king = e.creature;
                access(copy);
            }
            else if (e.creature.entry == colossus)
            {
                statue = e.creature;
                if (defeated & 2)
                    copy.despawn(statue);
            }
        }

        void on(ref InstanceContext copy, const ref PlayerEntered e)
        {
            appearEck(copy);
        }

        void on(ref InstanceContext copy, const ref ObjectLoaded e)
        {
            const entry = e.object.entry;
            switch (entry)
            {
            case eckDoor: denGate = e.object; break;
            case eckExit: denExit = e.object; break;
            case finalDoor: finalGate = e.object; break;
            case trapdoor: bridge = e.object; break;
            case bridgeCollision: collision = e.object; break;
            case ends[0], ends[1]: exitGates[entry - ends[0]] = e.object; break;
            default:
                foreach (i, id; altars)
                    if (entry == id)
                        altar[i] = e.object;
                foreach (i, id; keys)
                    if (entry == id)
                        key[i] = e.object;
                break;
            }
            access(copy);
        }

        private void access(ref InstanceContext copy)
        {
            const active = offered == 7;
            foreach (i, shrine; altar)
                if (shrine)
                {
                    const bit = 1u << i;
                    const usable = (defeated & bit) && !(offered & bit);
                    copy.objectFlags(shrine, usable ? 0 : ObjectFlag.noInteract, usable ? ObjectFlag.noInteract : 0);
                    copy.door(shrine, (offered & bit) != 0);
                }
            foreach (i, lock; key)
                if (lock)
                    copy.door(lock, i < altar.length ? (offered & (1u << i)) != 0 : active);
            foreach (path; [bridge, collision])
                if (path)
                    copy.door(path, active);
            if (finalGate)
                copy.door(finalGate, active && !finalFight);
            foreach (exit; exitGates)
                if (exit)
                    copy.door(exit, (defeated & 16) != 0);
            if (king)
                copy.unitFlags(king, UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: !active);
            if (denGate)
                copy.door(denGate, copy.difficulty && (defeated & 4));
            if (denExit)
                copy.door(denExit, (defeated & 8) != 0);
        }

        void on(ref InstanceContext copy, const ref Signal e)
        {
            if (feats.heard(copy, e))
                return;
            if (e.id != offer)
                return;
            foreach (i, shrine; altar)
                if (shrine == e.from)
                {
                    const bit = 1u << i;
                    if ((defeated & bit) && !(offered & bit))
                    {
                        offered |= cast(ubyte)bit;
                        copy.checkpoint();
                        EntityRef[2] emitters;
                        if (copy.creaturesNear(shrines[i], altarBeam, 12, emitters[]))
                            copy.castSpell(emitters[0], beams[i]);
                        access(copy);
                    }
                    return;
                }
        }

        private void appearEck(ref InstanceContext copy)
        {
            if (copy.difficulty && (defeated & 4) && !(defeated & 8) && !ferocious && copy.allPlacementsKilled(dweller))
                ferocious = copy.summon(eck, den);
        }

        void on(ref InstanceContext copy, const ref CreatureDied e)
        {
            switch (e.creature.entry)
            {
            case slad: defeat(copy, 0, 0); break;
            case elemental:
                if (statue && copy.alive(statue))
                {
                    defeat(copy, 1, 1);
                    copy.despawn(statue);
                }
                break;
            case moorabi: defeat(copy, 2, 2); appearEck(copy); break;
            case dweller:
                if (copy.difficulty && !ferocious && !(defeated & 8))
                    sequence.after(Step.checkDen, 500.msecs);
                break;
            case eck: defeat(copy, 3, 3); break;
            case galdarah:
                finalFight = false;
                defeat(copy, 4, copy.difficulty ? 4 : 3);
                break;
            default: break;
            }
        }

        void on(ref InstanceContext copy, const ref CreatureEngaged e)
        {
            if (e.creature == king)
            {
                finalFight = true;
                access(copy);
            }
        }
        void on(ref InstanceContext copy, const ref CreatureEvaded e)
        {
            if (e.creature == king)
            {
                finalFight = false;
                access(copy);
            }
        }

        void on(ref InstanceContext copy, Step step) { appearEck(copy); }

        private void defeat(ref InstanceContext copy, ubyte flag, ubyte encounter)
        {
            defeated |= cast(ubyte)(1u << flag);
            copy.completeEncounter(encounter);
            copy.bindPlayers();
            access(copy);
        }

        void on(ref InstanceContext copy, const ref Asked e)
        {
            if (e.id == turned)
                copy.answer(offered);
        }
    }

    @gameObject("go_wrath_gundrak_altar")
    struct Altar
    {
        void on(ref GameObjectContext me, const ref ObjectUsed e)
        {
            me.consume();
            me.signalDungeon(offer);
        }
    }
}
