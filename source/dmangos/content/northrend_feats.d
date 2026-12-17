/// What the achievements of Northrend's dungeons ask of their fights.
module dmangos.content.northrend_feats;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    /// A fight's script tells its dungeon that a criterion (`Achievement_Criteria.dbc`'s id) holds, or no longer does.
    enum Tag featHolds = tag!"northrend.feat_holds", featLost = tag!"northrend.feat_lost";
    /// The event of a timed criterion (`Achievement_Criteria.dbc`) happens: its time begins for all in the copy.
    enum Tag timeFeat = tag!"northrend.time_feat";

    /**
     * The criteria that hold in a copy now, asked as `InstanceCondition` when a kill or a credit is counted. A fight
     * sets its own as it begins and leaves it as it ends: the kill is counted after the boss's death is told.
     */
    struct Feats
    {
        private uint[] held;

        /// Whether `e` was about a criterion.
        bool heard(ref InstanceContext copy, const ref Signal e)
        {
            if (e.id == featHolds)
                hold(e.value);
            else if (e.id == featLost)
                lose(e.value);
            else if (e.id == timeFeat)
                copy.startTimedAchievements(e.value);
            else
                return false;
            return true;
        }

        ///
        void hold(uint criterion)
        {
            if (!holds(criterion))
                held ~= criterion;
        }

        ///
        void lose(uint criterion)
        {
            import std.algorithm.iteration : filter;
            import std.array : array;

            held = held.filter!(c => c != criterion).array;
        }

        ///
        bool holds(uint criterion) const
        {
            import std.algorithm.searching : canFind;

            return held.canFind(criterion);
        }

        /// The answer to a criterion's condition, if it is one that holds.
        void judge(ref InstanceContext copy, const ref InstanceCondition e) const
        {
            if (holds(e.id))
                copy.answer(1);
        }
    }
}
