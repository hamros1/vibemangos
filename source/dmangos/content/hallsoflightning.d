/// The Halls of Lightning's four encounters and the doors beyond them.
module dmangos.content.hallsoflightning;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import dmangos.content.northrend_feats : Feats;

    package enum uint bjarngrim = 28_586, volkhan = 28_587, ionar = 28_546, loken = 28_923;
    package enum Tag ionarVisibility = tag!"halls_of_lightning.ionar_visibility";
    private enum uint[4] gates = [191_416, 191_325, 191_326, 191_324];
    private enum uint globe = 192_654;
    private immutable Location throne = Location(1186.47, 33.83, 60.81, 3.16);

    @instance("wrath_halls_of_lightning")
    struct LightningHalls
    {
        @transient Feats feats;

        void on(ref InstanceContext copy, const ref InstanceCondition e) { feats.judge(copy, e); }

        ubyte defeated;
        @transient EntityRef[4] doors;
        @transient EntityRef throneGlobe;

        void on(ref InstanceContext copy, const ref ObjectLoaded e)
        {
            if (e.object.entry == globe)
                throneGlobe = e.object;
            else
                foreach (i, entry; gates)
                    if (e.object.entry == entry)
                    {
                        doors[i] = e.object;
                        copy.door(e.object, (defeated & (1u << i)) != 0);
                        return;
                    }
        }

        void on(ref InstanceContext copy, const ref CreatureDied e)
        {
            switch (e.creature.entry)
            {
            case bjarngrim: finish(copy, 0); break;
            case volkhan: finish(copy, 1); break;
            case ionar: finish(copy, 2); break;
            case loken:
                finish(copy, 3);
                copy.bindPlayers();
                copy.loadCell(throne);
                if (throneGlobe)
                    copy.signal(throneGlobe, throneAnim);
                break;
            default: break;
            }
        }

        void on(ref InstanceContext copy, const ref Signal e)
        {
            if (feats.heard(copy, e))
                return;
            if (e.id == ionarVisibility && e.from.entry == ionar)
                copy.creaturePhase(e.from, e.value ? 1 : 2);
        }

        private void finish(ref InstanceContext copy, ubyte bit)
        {
            defeated |= cast(ubyte)(1u << bit);
            copy.completeEncounter(bit);
            if (doors[bit])
                copy.door(doors[bit], open: true);
        }
    }

    private enum Tag throneAnim = tag!"halls_of_lightning.throne_animation";

    @gameObject("go_wrath_loken_throne")
    struct LokenThrone
    {
        void on(ref GameObjectContext me, const ref Signal e)
        {
            if (e.id == throneAnim)
                me.customAnim();
        }
    }
}
