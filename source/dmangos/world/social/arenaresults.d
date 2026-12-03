/**
 * 2.4.3: rated arena results applied to this realm's teams. A match's node writes each team's result into the team's
 * realm (`WorldDatabase.publishArenaResult`); every few seconds the realm applies those not applied yet, each as one
 * guild change (`GuildWriter`: one at a time across the cluster, marked applied in the same transaction): the team's
 * rating moved, its games and wins counted, its rank among the teams of its size; each player who fought, its own
 * rating moved against the other team's and its games counted (CMaNGOS-tbc `ArenaTeam::WonAgainst`, `LostAgainst`,
 * `MemberWon`, `MemberLost`). The members here are sent the team's new stats.
 */
module dmangos.world.social.arenaresults;

import core.time : MonoTime, seconds;

import dmangos.world.data.database : ArenaResultRecord;
import dmangos.world.social.arenateam;

/// What a result does to `team`: its rating, games, wins and rank; its players' (the caller saves them).
void applyResult(ArenaTeam team, const ref ArenaResultRecord r, ArenaTeams all)
{
    team.rating = movedRating(team.rating, r.change);
    ++team.gamesWeek;
    ++team.gamesSeason;
    if (r.won)
    {
        ++team.winsWeek;
        ++team.winsSeason;
    }
    team.rank = all.rankOf(team.type, team.rating);
    foreach (p; r.players)
        if (auto m = team.member(p))
        {
            const change = r.won ? ratingWon(m.personalRating, r.opponentRating)
                : ratingLost(m.personalRating, r.opponentRating);
            m.personalRating = movedRating(m.personalRating, change);
            ++m.gamesWeek;
            ++m.gamesSeason;
            if (r.won)
            {
                ++m.winsWeek;
                ++m.winsSeason;
            }
        }
}

unittest
{
    import dmangos.world.data.database : ArenaTeamMemberRecord, ArenaTeamRecord;

    ArenaTeamRecord t;
    t.id = 1;
    t.type = 2;
    t.rating = 1500;
    t.members = [ArenaTeamMemberRecord(7, 0, 0, 0, 0, 1500), ArenaTeamMemberRecord(8, 0, 0, 0, 0, 1600),
        ArenaTeamMemberRecord(9, 0, 0, 0, 0, 1500)];
    auto all = new ArenaTeams;
    all.load([t]);
    auto team = all.find(1);
    auto won = ArenaResultRecord(1, 77, 1, true, 16, 1500, [7, 8]);
    applyResult(team, won, all);
    assert(team.rating == 1516 && team.gamesWeek == 1 && team.winsSeason == 1 && team.rank == 1);
    assert(team.member(7).personalRating == 1516 && team.member(8).personalRating == 1611);
    assert(team.member(8).winsWeek == 1 && team.member(9).gamesWeek == 0, "only those who fought");
    auto lost = ArenaResultRecord(1, 78, 1, false, -16, 1500, [7]);
    applyResult(team, lost, all);
    assert(team.rating == 1500 && team.gamesSeason == 2 && team.winsSeason == 1 && team.member(7).gamesWeek == 2);
}

/// The realm's applying of results, polled with the world's tick.
struct ArenaResults
{
    import dmangos.world.core.context : WorldContext;

    private MonoTime nextPoll;

    void poll(WorldContext world, MonoTime now)
    {
        import dmangos.log : warning;
        import dmangos.mysql : DatabaseException;

        if (now < nextPoll)
            return;
        nextPoll = now + 5.seconds;
        try
            foreach (ref r; world.database.pendingArenaResults())
                apply(world, r);
        catch (DatabaseException error)
            warning!"arena results will be applied later: %s"(error.msg);
    }

    /// One result, as a guild change.
    static void apply(WorldContext world, const ref ArenaResultRecord r)
    {
        world.guildWriter.commit(world, {
            world.database.markArenaResultApplied(r.realm, r.match, r.team);
            auto teams = world.guilds.arenaTeams;
            auto team = teams.find(r.team);
            if (team is null)
                return; // disbanded since
            applyResult(team, r, teams);
            world.database.saveArenaTeam(team.record);
            foreach (p; r.players)
                if (auto m = team.member(p))
                    world.database.saveArenaTeamMember(team.id, *m);
            world.guildWriter.arenaTeamChanged(world, team.id);
            const stats = imported!"dmangos.protocol.arena".arenaTeamStats(team.record);
            uint[] members;
            foreach (ref m; team.members)
                members ~= m.guid;
            world.guildWriter.after(() {
                foreach (low; members)
                    if (auto session = world.onlinePlayer(world.playerGuid(low)))
                        if (session.character !is null)
                            session.deliver(stats);
            });
        });
    }
}
