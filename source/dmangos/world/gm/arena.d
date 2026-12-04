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

import std.format : format;

import dmangos.world.character : Character;
import dmangos.world.gm.commands;
import dmangos.world.social.arenateam : ArenaTeam, ArenaTeams, arenaStartRating, isArenaType;

/// The teams as this node holds them now (inside a change: the change's).
private ArenaTeams teams(Character gm)
{
    return gm.guild.mirror.arenaTeams;
}

/// The team named by `text`: its id or its name (any case); null after saying none is.
private ArenaTeam teamOf(Character gm, string text)
{
    import std.conv : ConvException, to;

    ArenaTeam team;
    try
        team = gm.teams.find(text.to!uint);
    catch (ConvException)
        team = gm.teams.named(text);
    if (team is null)
        gm.redSystemMessage(format!"No arena team %s."(text));
    return team;
}

/// `change` on team `text` as a guild change; false if there is no such team.
private bool changeTeam(Character gm, string text, scope void delegate(ArenaTeam) change)
{
    if (gm.teamOf(text) is null)
        return true;
    gm.guild.commitChange({
        auto team = gm.teamOf(text);
        if (team !is null)
            change(team);
    });
    return true;
}

/// Roster removals must also respect the rated queue when made through a GM command.
private bool changeRoster(Character gm, string text, void delegate(ArenaTeam) change)
{
    if (auto team = gm.teamOf(text))
        gm.arenaTeams.changeRoster(team.id, (ArenaTeam current, bool queued) {
            if (queued)
                gm.redSystemMessage("That arena team is queued.");
            else
                change(current);
        });
    return true;
}

/// `.arena testing [on|off]`: every arena match one against one, rated teams of any rating (CMaNGOS's
/// `.debug arena`), until turned off; the queues matched again at once.
bool handleArenaTestingCommand(Character gm, OnOff state)
{
    import dmangos.world.instances.bgqueue : BattlegroundArenaTesting, BattlegroundQueueHost;

    gm.services.call!(BattlegroundQueueHost.arenaTesting)(BattlegroundArenaTesting(state == OnOff.on));
    gm.gmLog(format!"set arena testing %s"(state));
    gm.greenSystemMessage(state == OnOff.on ? "Arenas are one against one." : "Arenas are of their size again.");
    return true;
}

/// `.arena join <2|3|5> [rated]`: the player queues for an arena without a battlemaster (rated: as its team of that
/// size, matched by its rating).
bool handleArenaJoinCommand(Character gm, uint size, Nullable!string rated)
{
    if (!isArenaType(size))
        return false;
    const isRated = !rated.isNull && rated.get == "rated";
    if (!gm.battlefield.gmJoinArena(cast(ubyte) size, isRated))
        gm.redSystemMessage(format!"You are in no %sv%s team."(size, size));
    return true;
}

/// `.arena end <gold|green|draw>`: the current arena match ends now, won by that side (a rated one's ratings move).
bool handleArenaEndCommand(Character gm, string side)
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
        return false;
    }
    auto copy = gm.battlefield.current();
    if (copy is null || !isArena(copy.type) || copy.status != BattlegroundStatus.inProgress)
    {
        gm.redSystemMessage("Join an arena match in progress first.");
        return true;
    }
    gm.gmLog(format!"ended arena copy %s: %s"(copy.instance, side));
    copy.end(winner);
    return true;
}

/// `.arena createteam <2|3|5> <name>`: the selected player (or oneself) founds a team, without a charter.
bool handleArenaCreateTeamCommand(Character gm, uint size, Rest name)
{
    if (!isArenaType(size) || name.length == 0)
        return false;
    auto target = gm.selectedCharacter(true);
    if (target is null)
        return true;
    bool made;
    target.guild.commitChange({ made = target.arenaTeams.gmFound(cast(ubyte) size, name) !is null; });
    if (made)
    {
        gm.gmLog(format!"made %sv%s arena team '%s' for %s"(size, size, name, target.player.data.name));
        gm.greenSystemMessage(format!"%s is the captain of %s."(target.player.data.name, name));
    }
    else
        gm.redSystemMessage(format!"%s is in a %sv%s team already, or the name is taken."(target.player.data.name,
            size, size));
    return true;
}

/// `.arena addmember <team>`: the selected player (or oneself) joins the team, without an invitation.
bool handleArenaAddMemberCommand(Character gm, Rest team)
{
    auto target = gm.selectedCharacter(true);
    if (target is null)
        return true;
    return gm.changeTeam(team, (ArenaTeam t) {
        if (target.arenaTeams.gmJoin(t))
            gm.greenSystemMessage(format!"%s joined %s."(target.player.data.name, t.name));
        else
            gm.redSystemMessage(format!"%s is full, or %s is in a team of its size."(t.name, target.player.data.name));
    });
}

/// `.arena removemember <team> <player>`: a member out (the captain: the team disbanded).
bool handleArenaRemoveMemberCommand(Character gm, string team, Rest player)
{
    return gm.changeRoster(team, (ArenaTeam t) {
        if (auto m = t.memberNamed(player))
        {
            gm.arenaTeams.gmRemove(t, m.guid);
            gm.greenSystemMessage(format!"%s removed from %s."(player, t.name));
        }
        else
            gm.redSystemMessage(format!"%s is not in %s."(player, t.name));
    });
}

/// `.arena setteamleader <team> <player>`: a member made captain.
bool handleArenaSetTeamLeaderCommand(Character gm, string team, Rest player)
{
    return gm.changeTeam(team, (ArenaTeam t) {
        if (auto m = t.memberNamed(player))
        {
            gm.arenaTeams.gmSetCaptain(t, m.guid);
            gm.greenSystemMessage(format!"%s is the captain of %s."(m.name, t.name));
        }
        else
            gm.redSystemMessage(format!"%s is not in %s."(player, t.name));
    });
}

/// `.arena rename <team> <name>`
bool handleArenaRenameCommand(Character gm, string team, Rest name)
{
    if (name.length == 0)
        return false;
    return gm.changeTeam(team, (ArenaTeam t) {
        const old = t.name;
        if (gm.arenaTeams.gmRename(t, name))
            gm.greenSystemMessage(format!"%s is called %s now."(old, name));
    });
}

/// `.arena disband <team>`
bool handleArenaDisbandCommand(Character gm, Rest team)
{
    return gm.changeRoster(team, (ArenaTeam t) {
        gm.gmLog(format!"disbanded arena team %s '%s'"(t.id, t.name));
        gm.greenSystemMessage(format!"%s disbanded."(t.name));
        gm.arenaTeams.gmDisband(t);
    });
}

/// `.arena setrating <team> <rating> [members]`: the team's rating (and with `members`, each member's).
bool handleArenaSetRatingCommand(Character gm, string team, uint rating, Nullable!string members)
{
    const all = !members.isNull && members.get == "members";
    return gm.changeTeam(team, (ArenaTeam t) {
        gm.arenaTeams.gmSetRating(t, rating, all);
        gm.greenSystemMessage(format!"%s is rated %s%s."(t.name, rating, all ? ", and so are its members" : ""));
    });
}

/// `.arena resetallratings`: every team and member rated as new (1500), its season's and week's games forgotten.
bool handleArenaResetAllRatingsCommand(Character gm)
{
    size_t count;
    gm.guild.commitChange({
        foreach (team; gm.teams.all)
        {
            team.gamesWeek = team.winsWeek = team.gamesSeason = team.winsSeason = 0;
            foreach (ref m; team.members)
                m.gamesWeek = m.winsWeek = m.gamesSeason = m.winsSeason = 0;
            gm.arenaTeams.gmSetRating(team, arenaStartRating, true);
            ++count;
        }
    });
    gm.gmLog("reset every arena rating");
    gm.greenSystemMessage(format!"%s team(s) rated %s again."(count, arenaStartRating));
    return true;
}

/// `.arena info <team>`: a team's size, captain, rating, rank, games, and its members'.
bool handleArenaInfoCommand(Character gm, Rest team)
{
    auto t = gm.teamOf(team);
    if (t is null)
        return true;
    gm.greenSystemMessage(format!"%s (%sv%s, id %s): rating %s, rank %s; this week %s/%s, this season %s/%s won"(
        t.name, t.type, t.type, t.id, t.rating, t.rank, t.winsWeek, t.gamesWeek, t.winsSeason, t.gamesSeason));
    foreach (ref m; t.members)
        gm.blueSystemMessage(format!"%s%s: rating %s; this week %s/%s, this season %s/%s won"(m.name,
            m.guid == t.captain ? " (captain)" : "", m.personalRating, m.winsWeek, m.gamesWeek, m.winsSeason,
            m.gamesSeason));
    return true;
}

/// `.arena list`: every team, by size and rating.
bool handleArenaListCommand(Character gm)
{
    import std.algorithm.sorting : sort;

    auto all = gm.teams.all;
    all.sort!((a, b) => a.type < b.type || (a.type == b.type && a.rating > b.rating));
    if (all.length == 0)
        gm.systemMessage("No arena teams.");
    foreach (t; all)
        gm.systemMessage(format!"%sv%s %s (id %s): %s, %s member(s)"(t.type, t.type, t.name, t.id, t.rating,
            t.members.length));
    return true;
}

/// `.arena points`: the week's arena points paid now (as on the weekly maintenance), the teams' weeks begun again.
bool handleArenaPointsCommand(Character gm)
{
    imported!"dmangos.world.social.arenaresults".distributeArenaPoints(gm.context);
    gm.gmLog("paid the week's arena points");
    gm.greenSystemMessage("The week's arena points are paid.");
    return true;
}

/// `.arena addpoints <points>`: arena points to the selected player (or oneself).
bool handleArenaAddPointsCommand(Character gm, int points)
{
    auto target = gm.selectedCharacter(true);
    if (target is null)
        return true;
    target.honor.modifyArenaCurrency(points);
    target.honor.update();
    gm.greenSystemMessage(format!"%s arena point(s) to %s."(points, target.player.data.name));
    return true;
}
