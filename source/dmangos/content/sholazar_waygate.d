/// The two entrances to the Waygate open together once its power sources are restored.
module dmangos.content.sholazar_waygate;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    @areaTrigger("at_wrath_sholazar_waygate")
    struct SholazarWaygate
    {
        private enum uint basinGate = 5046, craterGate = 5047, toCrater = 52_056, toBasin = 52_057;
        private enum uint perch = 12_559, overlook = 12_613, greatOne = 13_956;

        void on(ref AreaTriggerContext at, const ref TriggerEntered e)
        {
            if ((e.trigger != basinGate && e.trigger != craterGate) || !at.healthPercentOf(e.player))
                return;
            if (at.questStatus(e.player, greatOne) == QuestProgress.none
                    && (at.questStatus(e.player, perch) != QuestProgress.rewarded
                        || at.questStatus(e.player, overlook) != QuestProgress.rewarded))
                return;
            if (at.castSpell(e.player, e.trigger == basinGate ? toCrater : toBasin, e.player) == ActionResult.ok)
                at.consume();
        }
    }
}
