/**
 * Children's Week in Northrend (3.3.5a): the Oracle (Roo, 33533) and Wolvar (Kekek, 33532) orphans at the places
 * their first three quests take them.
 *
 * The order, the pauses and the ten yards are TrinityCore 3.3.5's (`childrens_week.cpp`); the lines are
 * `broadcast_text`'s, Snowball 21343 3.3.5a's Spell.dbc's.
 */
module dmangos.content.childrensweek_northrend;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    private enum uint wolvarOrphan = 33_532, oracleOrphan = 33_533;
    private enum uint invisibleStalker = 11_686; // the triggers' first model is an imp
    private enum float noticeRange = 10, orphanRange = 60;

    /// `player`'s own orphan of `entry`, if it is out and near.
    private EntityRef orphanOf(ref CreatureContext me, EntityRef player, uint entry, float range = orphanRange)
    {
        EntityRef[16] found;
        foreach (orphan; found[0 .. me.creaturesNearby(entry, range, found)])
            if (me.ownerOf(orphan) == player)
                return orphan;
        return EntityRef.init;
    }

    /// What a beat of a visit does beside its words.
    private enum Act : ubyte
    {
        none,
        approach,  /// the orphan walks up to the host
        turn,      /// the orphan turns to the host
        dance,     /// ditto, and the host dances
        throwBall, /// ditto, and the host throws a snowball at it
        throwBack, /// the orphan throws one back
    }

    /// A beat: the orphan's words or the host's (to the player with `toPlayer`), and the seconds to the next.
    private struct Beat
    {
        Act act;
        uint orphanSays, hostSays, wait;
        bool toPlayer;
    }

    /// A host's visit: the quest, whose orphan it takes; the quest is done with the last beat.
    private struct Visit
    {
        uint host, quest, orphan;
        immutable(Beat)[] beats;
    }

    private static immutable Visit[] visits = [
        // The Winterfin Playmate: "Look!"; "Wanna see what I can do?"; "We can dance too!"; "Now dance together!";
        // "We made a new friend!"
        { 34_489, 13_950, oracleOrphan, [
            { Act.approach, orphanSays: 34_620, wait: 3 }, { Act.dance, hostSays: 34_617, wait: 3 },
            { orphanSays: 34_618, wait: 3 }, { hostSays: 34_619, wait: 5 }, { orphanSays: 34_615 } ] },
        // The Snowfall Glade Playmate: "Look!"; "Better watch out!"; "Got you good!"; "Got you back!";
        // "Good snowball fight!"
        { 34_490, 13_951, wolvarOrphan, [
            { Act.approach, orphanSays: 34_620, wait: 5 }, { Act.throwBall, hostSays: 34_624, wait: 5 },
            { hostSays: 34_621, wait: 5 }, { Act.throwBack, orphanSays: 34_622, wait: 5 },
            { orphanSays: 34_623 } ] },
        // Grizzlemaw's trunk: "We here! Only, if this is world tree, how come it broke ...?"
        { 34_381, 13_929, oracleOrphan, [
            { Act.approach, wait: 2 }, { Act.turn, orphanSays: 34_576, wait: 5 }, {} ] },
        // High-Oracle Soo-roo: "Look! Is that us? ..."; "We remember this visit, ..."; "Looks like we blessed ..."
        { 34_386, 13_933, oracleOrphan, [
            { Act.approach, orphanSays: 34_606, wait: 3 },
            { Act.turn, hostSays: 35_492, wait: 6, toPlayer: true }, { orphanSays: 34_607 } ] },
        // Elder Kekek: "Look! That must be Kekek ...!"; "No worry, Kekek. ..."; "Hmm... that Kekek very old. ..."
        { 34_387, 13_934, wolvarOrphan, [
            { Act.approach, orphanSays: 34_610, wait: 3 }, { Act.turn, hostSays: 35_493, wait: 6 },
            { orphanSays: 34_636 } ] },
    ];

    /// One whom an orphan is taken to see (`visits`).
    @creature("npc_wrath_winterfin_playmate", "npc_wrath_snowfall_glade_playmate", "npc_wrath_high_oracle_soo_roo",
        "npc_wrath_elder_kekek", "npc_wrath_dnd_northrend_children_s_week_trigger")
    struct OrphanHost
    {
        enum Step : ubyte { look, beat }
        Schedule!Step steps;
        EntityRef player, orphan;
        ubyte next; /// the visit's next beat

        private enum uint biggestTree = 34_381, snowball = 21_343, stateDance = 10;

        void on(ref CreatureContext me, const ref Spawned e)
        {
            if (me.self.entry == biggestTree)
                me.display(invisibleStalker);
            steps.every(Step.look, 1.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            foreach (ref visit; visits)
                if (visit.host == me.self.entry)
                    return step == Step.look ? look(me, visit) : play(me, visit);
        }

        private void look(ref CreatureContext me, const ref Visit visit)
        {
            if (player)
                return;
            EntityRef[40] near;
            foreach (who; near[0 .. me.playersNear(noticeRange, near)])
            {
                if (me.questStatus(who, visit.quest) != QuestProgress.incomplete)
                    continue;
                orphan = orphanOf(me, who, visit.orphan);
                if (!orphan)
                    continue;
                player = who;
                next = 0;
                return play(me, visit);
            }
        }

        private void play(ref CreatureContext me, const ref Visit visit)
        {
            Location at;
            if (!me.locationOf(player, at) || !me.alive(orphan)) // either left
                return finish(me);
            const beat = visit.beats[next++];
            act(me, beat.act);
            if (beat.orphanSays)
                me.sayAs(orphan, beat.orphanSays);
            if (beat.hostSays)
                me.sayText(beat.hostSays, beat.toPlayer ? player : EntityRef.init);
            if (next < visit.beats.length)
            {
                steps.after(Step.beat, beat.wait.seconds);
                return;
            }
            me.groupQuestEvent(player, visit.quest);
            me.followOf(orphan, player);
            finish(me);
        }

        private void act(ref CreatureContext me, Act act)
        {
            import std.math : cos, sin;

            if (act == Act.approach)
            {
                auto at = me.location;
                at.x += cos(at.orientation) * 5;
                at.y += sin(at.orientation) * 5;
                me.moveCreature(orphan, at, 1);
            }
            else if (act == Act.throwBack)
                me.castAs(orphan, snowball, me.self);
            else if (act != Act.none)
                turnOrphan(me);
            if (act == Act.dance)
                me.emoteState(stateDance);
            else if (act == Act.throwBall)
                me.castSpell(snowball, orphan);
        }

        private void turnOrphan(ref CreatureContext me)
        {
            import std.math : atan2;

            Location at;
            if (me.locationOf(orphan, at))
                me.faceAngleOf(orphan, atan2(me.location.y - at.y, me.location.x - at.x));
        }

        private void finish(ref CreatureContext me)
        {
            steps.cancel(Step.beat);
            me.emoteState(0);
            player = orphan = EntityRef.init;
        }
    }

    /// Grizzlemaw, for Kekek: "You think maybe one day, Kekek lead Frenzyheart home, like bear-men ...?"
    @creature("npc_wrath_dnd_northrend_children_s_week_trigger_2")
    struct GrizzlemawTrigger
    {
        enum Step : ubyte { look }
        Schedule!Step steps;

        private enum uint homeOfTheBearMen = 13_930, leadThemHome = 34_603;
        private enum float trunkHeight = 130; // two of the triggers hang high in the trunk: the ten yards are level ones

        void on(ref CreatureContext me, const ref Spawned e)
        {
            me.display(invisibleStalker);
            steps.every(Step.look, 1.seconds);
        }

        void on(ref CreatureContext me, Step step)
        {
            EntityRef[40] near;
            foreach (who; near[0 .. me.playersNear(trunkHeight, near)])
            {
                Location at;
                if (me.questStatus(who, homeOfTheBearMen) != QuestProgress.incomplete || !me.locationOf(who, at)
                        || me.location.distanceSq2d(at) > noticeRange * noticeRange)
                    continue;
                const orphan = orphanOf(me, who, wolvarOrphan, trunkHeight);
                if (!orphan)
                    continue;
                me.questEvent(who, homeOfTheBearMen);
                me.sayAs(orphan, leadThemHome);
            }
        }
    }
}
