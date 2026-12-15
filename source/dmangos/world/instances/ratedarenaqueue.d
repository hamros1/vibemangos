/// The shared queue's rated arena roster and season state.
module dmangos.world.instances.ratedarenaqueue;

import dmangos.clientversion : isTbc;
import dmangos.world.instances.bgqueue : BattlegroundType, bracketCount;
import std.typecons : No, Yes;

mixin template RatedArenaQueue()
{
    private bool[uint] ratedSeasonClosed; /// by realm, as reported by its arena season coordinator

    /**
     * Whether a rated team may not change its roster: its group is waiting (until its last player leaves or accepts
     * the invitation), or it is in a rated match still running (until the match's copy closes, after its rating).
     */
    bool arenaTeamQueued(uint realm, uint team) const
    {
        static if (isTbc)
            return ratedTeamWaiting(waiting[BattlegroundType.allArenas], realm, team)
                || ratedTeamFighting(running, realm, team);
        else
            return false;
    }

    /// Close rated intake for this realm and clear its waiting tickets. Matches with issued invites can finish.
    bool arenaSeasonAvailable(uint realm, bool open)
    {
        if (open)
        {
            const changed = ratedSeasonClosed.remove(realm);
            durable.save(changed ? Yes.changed : No.changed, &saveState);
            return true;
        }
        bool changed;
        if (realm !in ratedSeasonClosed)
        {
            ratedSeasonClosed[realm] = true;
            changed = true;
            foreach (guid, ref slots; tickets)
            {
                if (guid >> 32 != realm)
                    continue;
                foreach (i, ref ticket; slots)
                    if (ticket.type == BattlegroundType.allArenas && ticket.stage == Stage.queued && ticket.group.rated)
                    {
                        leaveQueue(guid, cast(int) i, Yes.tell, No.refill);
                    }
            }
        }
        durable.save(changed ? Yes.changed : No.changed, &saveState);
        foreach (ref copy; running)
            if (copy.arena.rated && (copy.arena.realms[0] == realm || copy.arena.realms[1] == realm))
                return false;
        return true;
    }

    private static bool ratedTeamFighting(const Running[uint] copies, uint realm, uint team)
    {
        if (!team)
            return false;
        foreach (ref copy; copies)
            if (copy.arena.rated)
                foreach (side; 0 .. 2)
                    if (copy.arena.teams[side] == team && copy.arena.realms[side] == realm)
                        return true;
        return false;
    }

    private static bool ratedTeamWaiting(const ref Waiting[][2][bracketCount] brackets, uint realm, uint team)
    {
        if (!team)
            return false;
        foreach (ref bracket; brackets)
            foreach (ref side; bracket)
                foreach (g; side)
                    if (g.rated && g.arenaTeam == team && g.players.length && g.players[0] >> 32 == realm)
                        return true;
        return false;
    }
}
