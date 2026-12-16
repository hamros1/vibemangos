/// The Wintergrasp guides channel Spirit Heal beside the faction's graveyards.
module dmangos.content.wintergrasp_spirit_guide;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    @creature("npc_wrath_wintergrasp_spirit_guide")
    struct WintergraspSpiritGuide
    {
        enum Step : ubyte { channel }
        Schedule!Step sequence;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.reactState(Reaction.passive);
            sequence.every(Step.channel, 1.seconds, 30.seconds);
        }

        void on(ref CreatureContext me, Step step) { me.castSelf(22_011); }
    }
}
