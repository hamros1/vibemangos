/**
 * 2.4.3's arena commands, for testing as the battleground's are (`.arena`): one-against-one matches (`testing`),
 * queueing without a battlemaster (`join`), the current match started or ended with a winner; and the teams: made
 * without a charter, joined, led, renamed, rated, disbanded, listed; the week's arena points paid now.
 *
 * The current match's own commands are the battleground's (`.bg start`, `pause`, `status`, `leave`): an arena's
 * copy is a battleground's. A team's change runs as a guild change (one at a time across a cluster), the team
 * looked up inside it.
 */
module dmangos.world.gm.arena;

import dmangos.world.gm.call;

import std.format : format;

import dmangos.world.gm.commands;
import dmangos.world.social.arenateam : ArenaTeam, arenaStartRating, isArenaType;
import dmangos.world.social.arenarosters : ArenaRosters;
import dmangos.world.social.arenaresults : distributeArenaPoints;
import dmangos.world.core.context : WorldContext;
import dmangos.cluster.services : ServiceHost;
import std.typecons : No, Yes;

/// The team named by `text`: its id or its name (any case); null after saying none is.
private ArenaTeam teamOf(GmCall gm, ArenaRosters rosters, string text)
{
    auto team = rosters.named(text);
    if (team is null)
        gm.fail(format!"No arena team %s."(text));
    return team;
}

/// `change` on team `text` as a guild change; false if there is no such team.
private bool changeTeam(GmCall gm, ArenaRosters rosters, string text, scope void delegate(ArenaTeam) change)
{
    if (gm.teamOf(rosters, text) is null)
        return true;
    rosters.commit({
        if (auto team = rosters.named(text))
            change(team);
    });
    return true;
}

/// Roster removals must also respect the rated queue when made through a GM command.
private bool changeRoster(GmCall gm, ArenaRosters rosters, string text, void delegate(ArenaTeam) change)
{
    if (auto team = gm.teamOf(rosters, text))
    {
        const guid = gm.guid;
        rosters.changeRoster(team.id, (ArenaTeam current, bool queued) {
            if (queued)
                gm.fail("That arena team is queued.");
            else
                change(current);
        }, () => gm.isSelf(gm.onlinePlayer(guid)));
    }
    return true;
}

/// `.arena testing [on|off]`: every arena match one against one, rated teams of any rating (CMaNGOS's
/// `.debug arena`), until turned off; the queues matched again at once.
Result handleArenaTestingCommand(GmCall gm, ServiceHost services, OnOff state)
{
    import dmangos.world.instances.bgqueue : BattlegroundArenaTesting, BattlegroundQueueHost;

    services.call!(BattlegroundQueueHost.arenaTesting)(BattlegroundArenaTesting(state == OnOff.on));
    gm.log(format!"set arena testing %s"(state));
    gm.ok(state == OnOff.on ? "Arenas are one against one." : "Arenas are of their size again.");
    return Result.done;
}

/// `.arena join <2|3|5> [rated]`: the player queues for an arena without a battlemaster (rated: as its team of that
/// size, matched by its rating).
Result handleArenaJoinCommand(GmCall gm, uint size, Nullable!string rated)
{
    if (!isArenaType(size))
        return Result.syntax;
    const isRated = !rated.isNull && rated.get == "rated";
    if (!gm.self.battlefield.gmJoinArena(cast(ubyte) size, isRated))
        gm.fail(format!"You are in no %sv%s team."(size, size));
    return Result.done;
}

/// `.arena end <gold|green|draw>`: the current arena match ends now, won by that side (a rated one's ratings move).
Result handleArenaEndCommand(GmCall gm, string side)
{
    import dmangos.world.instances.battleground : Winner;
    import dmangos.world.instances.bgqueue : BattlegroundStatus, isArena;

    Winner winner;
    switch (side)
    {
    case "gold":
        winner = Winner.alliance;
        break;
    case "green":
        winner = Winner.horde;
        break;
    case "draw":
        winner = Winner.none;
        break;
    default:
        return Result.syntax;
    }
    auto copy = gm.self.battlefield.current();
    if (copy is null || !isArena(copy.type) || copy.status != BattlegroundStatus.inProgress)
    {
        gm.fail("Join an arena match in progress first.");
        return Result.done;
    }
    gm.log(format!"ended arena copy %s: %s"(copy.instance, side));
    copy.end(winner);
    return Result.done;
}

/// `.arena createteam <2|3|5> <name>`: the selected player (or oneself) founds a team, without a charter.
@needs(Target.player)
Result handleArenaCreateTeamCommand(GmCall gm, uint size, Rest name)
{
    if (!isArenaType(size) || name.length == 0)
        return Result.syntax;
    auto target = gm.target;
    bool made;
    target.guild.commitChange({ made = target.arenaTeams.gmFound(cast(ubyte) size, name) !is null; });
    if (made)
    {
        gm.log(format!"made %sv%s arena team '%s' for %s"(size, size, name, target.state.name));
        gm.ok(format!"%s is the captain of %s."(target.state.name, name));
    }
    else
        gm.fail(format!"%s is in a %sv%s team already, or the name is taken."(target.state.name,
            size, size));
    return Result.done;
}

/// `.arena addmember <team>`: the selected player (or oneself) joins the team, without an invitation.
@needs(Target.player)
Result handleArenaAddMemberCommand(GmCall gm, ArenaRosters rosters, Rest team)
{
    auto target = gm.target;
    return (gm.changeTeam(rosters, team, (ArenaTeam t) {
        if (target.arenaTeams.gmJoin(t))
            gm.ok(format!"%s joined %s."(target.state.name, t.name));
        else
            gm.fail(format!"%s is full, or %s is in a team of its size."(t.name, target.state.name));
    })) ? Result.done : Result.syntax;
}

/// `.arena removemember <team> <player>`: a member out (the captain: the team disbanded).
Result handleArenaRemoveMemberCommand(GmCall gm, ArenaRosters rosters, string team, Rest player)
{
    return (gm.changeRoster(rosters, team, (ArenaTeam t) {
        if (auto m = t.memberNamed(player))
        {
            rosters.remove(t, m.guid, gm.name);
            gm.ok(format!"%s removed from %s."(player, t.name));
        }
        else
            gm.fail(format!"%s is not in %s."(player, t.name));
    })) ? Result.done : Result.syntax;
}

/// `.arena setteamleader <team> <player>`: a member made captain.
Result handleArenaSetTeamLeaderCommand(GmCall gm, ArenaRosters rosters, string team, Rest player)
{
    return (gm.changeTeam(rosters, team, (ArenaTeam t) {
        if (auto m = t.memberNamed(player))
        {
            rosters.setCaptain(t, m.guid);
            gm.ok(format!"%s is the captain of %s."(m.name, t.name));
        }
        else
            gm.fail(format!"%s is not in %s."(player, t.name));
    })) ? Result.done : Result.syntax;
}

/// `.arena rename <team> <name>`
Result handleArenaRenameCommand(GmCall gm, ArenaRosters rosters, string team, Rest name)
{
    if (name.length == 0)
        return Result.syntax;
    return (gm.changeTeam(rosters, team, (ArenaTeam t) {
        const old = t.name;
        if (rosters.rename(t, name))
            gm.ok(format!"%s is called %s now."(old, name));
        else
            gm.fail(format!"%s is taken, or will not do as a name."(name));
    })) ? Result.done : Result.syntax;
}

/// `.arena disband <team>`
Result handleArenaDisbandCommand(GmCall gm, ArenaRosters rosters, Rest team)
{
    return (gm.changeRoster(rosters, team, (ArenaTeam t) {
        gm.log(format!"disbanded arena team %s '%s'"(t.id, t.name));
        gm.ok(format!"%s disbanded."(t.name));
        rosters.disband(t, gm.name);
    })) ? Result.done : Result.syntax;
}

/// `.arena setrating <team> <rating> [members]`: the team's rating (and with `members`, each member's).
Result handleArenaSetRatingCommand(GmCall gm, ArenaRosters rosters, string team, uint rating, Nullable!string members)
{
    const all = !members.isNull && members.get == "members";
    return (gm.changeTeam(rosters, team, (ArenaTeam t) {
        rosters.setRating(t, rating, all ? Yes.members : No.members);
        gm.ok(format!"%s is rated %s%s."(t.name, rating, all ? ", and so are its members" : ""));
    })) ? Result.done : Result.syntax;
}

/// `.arena resetallratings`: every team and member rated as new (1500), its season's and week's games forgotten.
Result handleArenaResetAllRatingsCommand(GmCall gm, ArenaRosters rosters)
{
    size_t count;
    rosters.commit({
        foreach (team; rosters.teams.all)
        {
            team.gamesWeek = team.winsWeek = team.gamesSeason = team.winsSeason = 0;
            foreach (ref m; team.members)
                m.gamesWeek = m.winsWeek = m.gamesSeason = m.winsSeason = 0;
            rosters.setRating(team, arenaStartRating, Yes.members);
            ++count;
        }
    });
    gm.log("reset every arena rating");
    gm.ok(format!"%s team(s) rated %s again."(count, arenaStartRating));
    return Result.done;
}

/// `.arena info <team>`: a team's size, captain, rating, rank, games, and its members'.
Result handleArenaInfoCommand(GmCall gm, ArenaRosters rosters, Rest team)
{
    auto t = gm.teamOf(rosters, team);
    if (t is null)
        return Result.done;
    gm.ok(format!"%s (%sv%s, id %s): rating %s, rank %s; this week %s/%s, this season %s/%s won"(
        t.name, t.type, t.type, t.id, t.rating, t.rank, t.winsWeek, t.gamesWeek, t.winsSeason, t.gamesSeason));
    foreach (ref m; t.members)
        gm.info(format!"%s%s: rating %s; this week %s/%s, this season %s/%s won"(m.name,
            m.guid == t.captain ? " (captain)" : "", m.personalRating, m.winsWeek, m.gamesWeek, m.winsSeason,
            m.gamesSeason));
    return Result.done;
}

/// `.arena list`: every team, by size and rating.
Result handleArenaListCommand(GmCall gm, ArenaRosters rosters)
{
    import std.algorithm.sorting : sort;

    auto all = rosters.teams.all;
    all.sort!((a, b) => a.type < b.type || (a.type == b.type && a.rating > b.rating));
    if (all.length == 0)
        gm.say("No arena teams.");
    foreach (t; all)
        gm.say(format!"%sv%s %s (id %s): %s, %s member(s)"(t.type, t.type, t.name, t.id, t.rating,
            t.members.length));
    return Result.done;
}

/// `.arena points`: the week's arena points paid now (as on the weekly maintenance), the teams' weeks begun again.
Result handleArenaPointsCommand(GmCall gm, WorldContext context)
{
    distributeArenaPoints(context);
    gm.log("paid the week's arena points");
    gm.ok("The week's arena points are paid.");
    return Result.done;
}

/// `.arena addpoints <points>`: arena points to the selected player (or oneself).
@needs(Target.player)
Result handleArenaAddPointsCommand(GmCall gm, int points)
{
    auto target = gm.target;
    target.honor.modifyArenaCurrency(points);
    target.honor.update();
    gm.ok(format!"%s arena point(s) to %s."(points, target.state.name));
    return Result.done;
}
