/// Convincing the frightened recruits on the Argent Stand's troll patrol.
module dmangos.content.zuldrak_recruits;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    private enum uint intestinalFortitude = 12_509, rallyCredit = 50_633, cower = 431;
    private immutable uint[3] rallied = [27_496, 27_497, 27_500];

    @creature("npc_wrath_crusade_recruit")
    struct CrusadeRecruit
    {
        enum Step : ubyte { leave }
        Schedule!Step sequence;
        bool reassured;
        float heading;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            heading = me.location.orientation;
            me.reactState(Reaction.passive);
            me.emoteState(cower);
        }

        void on(ref CreatureContext me, const ref GossipHello e)
        {
            me.consume();
            GossipMenu choices;
            if (!reassured && me.questStatus(e.player, intestinalFortitude) == QuestProgress.incomplete)
                choices.add(GossipIcon.chat, "The Crusade needs you. Return to the Argent Stand.", 1);
            me.sendGossip(e.player, 13_069, choices, withQuests: false);
        }

        void on(ref CreatureContext me, const ref GossipSelect e)
        {
            if (e.action != 1 || reassured || me.questStatus(e.player, intestinalFortitude) != QuestProgress.incomplete)
                return;
            me.consume();
            reassured = true;
            me.npcFlags(0);
            me.emoteState(0);
            me.face(e.player);
            me.sayText(rallied[me.random(rallied.length)], e.player);
            me.castAs(e.player, rallyCredit, e.player, triggered: true);
            sequence.after(Step.leave, 3.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            import std.math : cos, sin;

            Location at = me.location;
            at.x += 10 * cos(heading);
            at.y += 10 * sin(heading);
            me.moveNow(at, 1);
            me.despawn(5_000);
        }
    }
}
