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
import dmangos.world.social.guildmutation : GuildMutation;
import dmangos.protocol.arena : arenaTeamStats;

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

/**
 * Teamless arena (`teamless_arena`): a side's result (its team: its leader's own) as one for each of its players' own
 * team of that size, which moves as the player's own rating does: against the other side's rating. None if the
 * leader's team is gone (its size unknown).
 */
ArenaResultRecord[] ownResults(ArenaTeams all, const ref ArenaResultRecord r)
{
    auto side = all.find(r.team);
    if (side is null)
        return null;
    ArenaResultRecord[] results;
    foreach (uint p; r.players)
        if (auto own = all.of(p, side.slot))
            results ~= ArenaResultRecord(r.realm, r.match, own.id, r.won,
                r.won ? ratingWon(own.rating, r.opponentRating) : ratingLost(own.rating, r.opponentRating),
                r.opponentRating, [p]);
    return results;
}

unittest
{
    import dmangos.world.data.database : ArenaTeamMemberRecord, ArenaTeamRecord;

    ArenaTeamRecord a, b;
    a.id = 1, a.type = 2, a.rating = 1500, a.captain = 7;
    a.members = [ArenaTeamMemberRecord(7, 0, 0, 0, 0, 1500)];
    b.id = 2, b.type = 2, b.rating = 1700, b.captain = 8;
    b.members = [ArenaTeamMemberRecord(8, 0, 0, 0, 0, 1700)];
    auto all = new ArenaTeams;
    all.load([a, b]);
    const side = ArenaResultRecord(1, 77, 1, true, 16, 1600, [7, 8, 9]);
    auto results = ownResults(all, side);
    assert(results.length == 2, "9 has no team of its own");
    foreach (ref r; results)
        applyResult(all.find(r.team), r, all);
    const low = 1500 + ratingWon(1500, 1600), high = 1700 + ratingWon(1700, 1600);
    assert(low - 1500 > high - 1700, "a lower one gains more");
    assert(all.find(1).rating == low && all.find(1).member(7).personalRating == low);
    assert(all.find(2).rating == high && all.find(2).member(8).personalRating == high);
}

/// The realm's applying of results, polled with the world's tick.
struct ArenaResults
{
    import dmangos.world.core.context : WorldContext;
    import dmangos.world.social.arenaseasons : ArenaSeasons;

    private MonoTime nextPoll;
    private ArenaSeasons seasons;

    void poll(WorldContext world, MonoTime now)
    {
        import dmangos.log : warning;
        import dmangos.mysql : DatabaseException;

        if (now < nextPoll)
            return;
        nextPoll = now + 5.seconds;
        try
        {
            foreach (ref r; world.database.pendingArenaResults())
                apply(world, r);
            foreach (ref f; world.database.pendingArenaForfeits())
                applyForfeit(world, f);
            seasons.poll(world);
        }
        catch (DatabaseException error)
            warning!"arena results will be applied later: %s"(error.msg);
    }

    /// One forfeit, as a guild change.
    static void applyForfeit(WorldContext world, const ref imported!"dmangos.world.data.database".ArenaForfeitRecord f)
    {
        world.guildWriter.commit(world, (ref GuildMutation m) {
            m.database.markArenaForfeitApplied(f.realm, f.match, f.player);
            auto team = m.guilds.arenaTeams.find(f.team);
            if (team !is null && world.config.classicChanges.teamlessArena) // (the leader's: the player's own instead)
                team = m.guilds.arenaTeams.of(f.player, team.slot);
            if (team is null || !.applyForfeit(team, f))
                return; // disbanded, or the player gone from it, since
            m.database.saveArenaTeamMember(team.id, *team.member(f.player));
            world.guildWriter.arenaTeamChanged(world, team.id);
        });
    }

    /// One result, as a guild change.
    static void apply(WorldContext world, const ref ArenaResultRecord r)
    {
        world.guildWriter.commit(world, (ref GuildMutation m) {
            m.database.markArenaResultApplied(r.realm, r.match, r.team);
            auto teams = m.guilds.arenaTeams;
            if (!world.config.classicChanges.teamlessArena)
                return applyTo(world, m, r);
            foreach (ref own; ownResults(teams, r))
                applyTo(world, m, own);
        });
    }

    // One team's result, within the guild change `m`; its members online here sent its new stats after.
    private static void applyTo(WorldContext world, ref GuildMutation m, const ref ArenaResultRecord r)
    {
        auto teams = m.guilds.arenaTeams;
        auto team = teams.find(r.team);
        if (team is null)
            return; // disbanded since
        applyResult(team, r, teams);
        m.database.saveArenaTeam(team.record);
        foreach (p; r.players)
            if (auto member = team.member(p))
                m.database.saveArenaTeamMember(team.id, *member);
        world.guildWriter.arenaTeamChanged(world, team.id);
        const stats = arenaTeamStats(team.record);
        uint[] members;
        foreach (ref member; team.members)
            members ~= member.guid;
        world.guildWriter.after(() {
            foreach (low; members)
                if (auto session = world.onlinePlayer(world.playerGuid(low)))
                    if (session.state !is null)
                        session.deliver(stats);
        });
    }
}

/// 2.4.3: what a forfeit does to `team`'s member: its own rating lost against the other team's, a game counted. False
/// if it is no longer a member.
bool applyForfeit(ArenaTeam team, const ref imported!"dmangos.world.data.database".ArenaForfeitRecord f)
{
    auto m = team.member(f.player);
    if (m is null)
        return false;
    m.personalRating = movedRating(m.personalRating, ratingLost(m.personalRating, f.opponentRating));
    ++m.gamesWeek;
    ++m.gamesSeason;
    return true;
}

unittest
{
    import dmangos.world.data.database : ArenaForfeitRecord, ArenaTeamMemberRecord, ArenaTeamRecord;

    ArenaTeamRecord t;
    t.id = 1;
    t.type = 2;
    t.rating = 1500;
    t.members = [ArenaTeamMemberRecord(7, 0, 0, 0, 0, 1500)];
    auto all = new ArenaTeams;
    all.load([t]);
    auto team = all.find(1);
    auto left = ArenaForfeitRecord(1, 77, 1, 7, 1500);
    assert(applyForfeit(team, left));
    assert(team.member(7).personalRating == 1484 && team.member(7).gamesWeek == 1 && team.member(7).winsWeek == 0,
        "a loss against an equal team: 16 points");
    assert(team.rating == 1500 && team.gamesWeek == 0, "the team's own numbers stay");
    auto stranger = ArenaForfeitRecord(1, 77, 1, 8, 1500);
    assert(!applyForfeit(team, stranger), "not a member");
}

/**
 * The week's arena points (patch 2.2's rules, Blizzard's arena FAQ): a team that played at least 10 games this week
 * earns each member who played at least 30% of them the points of its rating (`arenaPoints`: the team's, or the
 * member's own when 150+ below); a player in several teams gets the most of them. Then every team's week begins
 * again (`ArenaTeam::FinishWeek`). Returns the points by player (low guid).
 */
uint[uint] weekPoints(ArenaTeams teams)
{
    import std.math : ceil;

    uint[uint] points;
    foreach (team; teams.all)
    {
        if (team.gamesWeek >= 10)
        {
            const least = cast(uint) ceil(team.gamesWeek * 0.3);
            foreach (ref m; team.members)
            {
                const earned = m.gamesWeek >= least ? arenaPoints(team.type, team.rating, m.personalRating) : 0;
                if (earned > points.get(m.guid, 0))
                    points[m.guid] = earned;
            }
        }
        team.gamesWeek = 0;
        team.winsWeek = 0;
        foreach (ref m; team.members)
        {
            m.gamesWeek = 0;
            m.winsWeek = 0;
        }
    }
    return points;
}

unittest
{
    import dmangos.world.data.database : ArenaTeamMemberRecord, ArenaTeamRecord;

    ArenaTeamRecord a, b, c;
    a.id = 1, a.type = 5, a.rating = 1500, a.gamesWeek = 10;
    a.members = [ArenaTeamMemberRecord(7, 3, 0, 0, 0, 1500), ArenaTeamMemberRecord(8, 2, 0, 0, 0, 1500)];
    b.id = 2, b.type = 2, b.rating = 1500, b.gamesWeek = 12;
    b.members = [ArenaTeamMemberRecord(7, 12, 0, 0, 0, 1500)];
    c.id = 3, c.type = 3, c.rating = 2000, c.gamesWeek = 9;
    c.members = [ArenaTeamMemberRecord(9, 9, 0, 0, 0, 2000)];
    auto teams = new ArenaTeams;
    teams.load([a, b, c]);
    const points = weekPoints(teams);
    assert(points[7] == 344, "the most of its teams: the 5v5's 344 over the 2v2's 261");
    assert(points.get(8, 0) == 0, "2 of 10 games: under 30%");
    assert(points.get(9, 0) == 0, "a team of 9 games earns nobody anything");
    assert(teams.find(1).gamesWeek == 0 && teams.find(2).members[0].gamesWeek == 0, "the week begins again");
}

/// The week's arena points paid (`weekPoints`), as one guild change; the online players' honor read again after.
void distributeArenaPoints(imported!"dmangos.world.core.context".WorldContext world)
{
    import dmangos.log : info;
    import dmangos.world.combat.honor : withinArenaCap;

    size_t paid;
    world.guildWriter.commit(world, (ref GuildMutation m) {
        auto teams = m.guilds.arenaTeams;
        foreach (guid, points; weekPoints(teams))
        {
            auto honor = m.database.loadHonor(guid).columns;
            honor.arenaCurrency = withinArenaCap(cast(long) honor.arenaCurrency + points); // over the cap: lost
            m.database.saveHonor(guid, honor, null);
            ++paid;
        }
        foreach (team; teams.all)
        {
            m.database.saveArenaTeam(team.record);
            foreach (ref member; team.members)
                m.database.saveArenaTeamMember(team.id, member);
            world.guildWriter.arenaTeamChanged(world, team.id);
        }
    });
    world.honorMaintained(); // the online players' points read again
    info!"arena: the week's points paid to %s player(s)"(paid);
}
