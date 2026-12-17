/// The descent from Azjol-Nerub's gate to Anub'arak's chamber.
module dmangos.content.azjolnerub;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.northrend_feats : Feats;

    package enum uint krikthir = 28_684, hadronox = 28_921, anubarak = 29_120;
    package enum uint watchHimDie = 4240;
    private enum uint hadronoxDenied = 4244; // the criteria of two achievements
    package enum Tag beginDescent = tag!"azjol.hadronox_ready", gatesWebbed = tag!"azjol.hadronox_gates_webbed";
    private enum uint krikGate = 192_395;
    private enum uint[3] finalGates = [192_396, 192_397, 192_398];
    private immutable Location hadronoxDen = Location(515.59, 544.20, 673.63, 5.74);

    @instance("wrath_azjol_nerub")
    struct AzjolNerub
    {
        ubyte defeated;
        @transient EntityRef spider, gate;
        @transient EntityRef[3] chamber;
        @transient bool finalFight, doorsWebbed;
        @transient Feats feats;

        void on(ref InstanceContext copy, const ref CreatureLoaded e)
        {
            if (e.creature.entry == hadronox)
            {
                spider = e.creature;
                if ((defeated & 3) == 1)
                    copy.signal(spider, beginDescent);
            }
            else if (e.creature.entry == anubarak)
                copy.unitFlags(e.creature, UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: (defeated & 3) != 3);
        }

        void on(ref InstanceContext copy, const ref ObjectLoaded e)
        {
            if (e.object.entry == krikGate)
            {
                gate = e.object;
                copy.door(gate, (defeated & 1) != 0);
            }
            else
                foreach (i, entry; finalGates)
                    if (e.object.entry == entry)
                    {
                        chamber[i] = e.object;
                        copy.door(e.object, !finalFight);
                        return;
                    }
        }

        void on(ref InstanceContext copy, const ref CreatureDied e)
        {
            switch (e.creature.entry)
            {
            case krikthir:
                finish(copy, 0);
                copy.loadCell(Location(530.58, 628.02, 780.98, 0));
                if (gate)
                    copy.door(gate, open: true);
                copy.loadCell(hadronoxDen);
                if (spider)
                    copy.signal(spider, beginDescent);
                break;
            case hadronox:
                finish(copy, 1);
                EntityRef[1] guardian;
                if (copy.creaturesNear(Location(551.02, 248.28, 223.97, 0), anubarak, 42, guardian[]))
                    copy.unitFlags(guardian[0], UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
                break;
            case anubarak:
                finish(copy, 2);
                seal(copy, active: false);
                copy.bindPlayers();
                break;
            default: break;
            }
        }

        void on(ref InstanceContext copy, const ref CreatureEngaged e)
        {
            if (e.creature.entry == anubarak)
                seal(copy, active: true);
        }

        void on(ref InstanceContext copy, const ref CreatureEvaded e)
        {
            if (e.creature.entry == anubarak)
                seal(copy, active: false);
        }

        void on(ref InstanceContext copy, const ref Signal e)
        {
            if (feats.heard(copy, e))
                return;
            if (e.id == gatesWebbed && e.from == spider)
                doorsWebbed = e.value != 0;
        }

        void on(ref InstanceContext copy, const ref InstanceCondition e)
        {
            if (e.id == hadronoxDenied)
                copy.answer(!doorsWebbed);
            else
                feats.judge(copy, e);
        }

        void on(ref InstanceContext copy, const ref Asked e)
        {
            if (e.id == gatesWebbed)
                copy.answer(doorsWebbed);
        }

        private void finish(ref InstanceContext copy, ubyte bit)
        {
            defeated |= cast(ubyte)(1u << bit);
            copy.completeEncounter(bit);
        }

        private void seal(ref InstanceContext copy, bool active)
        {
            finalFight = active;
            foreach (door; chamber)
                if (door)
                    copy.door(door, !active);
        }
    }
}
