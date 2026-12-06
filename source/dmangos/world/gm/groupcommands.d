/**
 * Groups for game masters (`.group`): the selected player's group listed, summoned, revived; a member removed, the
 * leadership handed over, the group broken up. A change is the leader's own command (its node's group service
 * decides it, as the leader's client would ask), so the leader must be on this node.
 *
 * Each command is a function here taking a `GmCall` (`dmangos.world.gm.call`); the services it uses are its
 * parameters. The catalog (`dmangos.world.gm.commandtable`) names it and `dmangos.world.gm.commands` calls it.
 */
module dmangos.world.gm.groupcommands;

import std.format : format;

import dmangos.world.character : Character, PlayerDirectory;
import dmangos.world.data.database : WorldDatabase;
import dmangos.world.gm.call;
import dmangos.world.gm.commands;
import dmangos.world.gm.staff : handleSummonCommand;
import dmangos.world.social.group : Group, Groups;
import dmangos.world.social.grouphandlers : Grouping;

/// The target's group; null after saying there is none.
private Group groupOf(GmCall gm, Groups groups)
{
    auto group = groups.of(gm.target.state.guid);
    if (group is null)
        gm.fail(format!"%s is in no group."(gm.target.state.name));
    return group;
}

/// The group's leader, if it is on this node; null after saying it is not.
private Character leaderHere(GmCall gm, PlayerDirectory players, Group group)
{
    if (auto leader = players.onlinePlayer(group.leader))
        return Grouping.sessionOf(leader);
    gm.fail("The group's leader is not on this node.");
    return null;
}

/// `.group list`: the selected player's group: its members, the leader marked, who is online.
@needs(Target.playerOrSelf)
Result handleGroupListCommand(GmCall gm, Groups groups, PlayerDirectory players)
{
    auto group = groupOf(gm, groups);
    if (group is null)
        return Result.done;
    gm.ok(format!"%s of %s member(s)"(group.isRaid ? "Raid" : "Party", group.members.length));
    foreach (ref m; group.members)
    {
        const online = players.onlinePlayer(m.guid) !is null || players.remotePlayer(m.guid) !is null;
        gm.info(format!"%s%s (subgroup %s)%s"(m.name, m.guid == group.leader ? " (leader)" : "",
            m.subGroup + 1, online ? "" : "  " ~ colored(ChatColor.grey, "offline")));
    }
    return Result.done;
}

/// `.group summon`: every member of the selected player's group brought here.
@needs(Target.playerOrSelf)
Result handleGroupSummonCommand(GmCall gm, Groups groups, WorldDatabase database, PlayerDirectory players)
{
    auto group = groupOf(gm, groups);
    if (group is null)
        return Result.done;
    foreach (ref m; group.members.dup)
        if (m.guid != gm.self.state.guid)
            handleSummonCommand(gm, database, players, Rest(m.name));
    gm.ok(format!"Summoned the group of %s."(gm.target.state.name));
    return Result.done;
}

/// `.group revive`: every member of the selected player's group on this node alive and whole.
@needs(Target.playerOrSelf)
Result handleGroupReviveCommand(GmCall gm, Groups groups, PlayerDirectory players)
{
    import dmangos.world.character.player : DeathState;
    import dmangos.world.objects.updatefields;

    auto group = groupOf(gm, groups);
    if (group is null)
        return Result.done;
    size_t revived;
    foreach (ref m; group.members)
        if (auto online = players.onlinePlayer(m.guid))
        {
            auto member = Grouping.sessionOf(online);
            if (member.state.deathState != DeathState.alive)
            {
                member.death.bringBack(1);
                member.death.spawnCorpseBones();
            }
            ref values = member.state.values;
            values.set!UNIT_FIELD_HEALTH(values.get!UNIT_FIELD_MAXHEALTH);
            values.set!UNIT_FIELD_POWER1(values.get!UNIT_FIELD_MAXPOWER1);
            member.flushPlayerChanges();
            ++revived;
        }
    gm.ok(format!"Revived %s member(s) of the group of %s."(revived, gm.target.state.name));
    gm.log(format!"revived the group of %s"(gm.target.state.name));
    return Result.done;
}

/// `.group remove <player>`: a member out of the selected player's group (by its leader's command).
@needs(Target.playerOrSelf)
Result handleGroupRemoveCommand(GmCall gm, Groups groups, PlayerDirectory players, Rest name)
{
    import dmangos.protocol.packet : ClientGuid;
    import std.uni : sicmp;

    auto group = groupOf(gm, groups);
    if (group is null)
        return Result.done;
    foreach (ref m; group.members)
        if (sicmp(m.name, name) == 0)
        {
            if (auto leader = leaderHere(gm, players, group))
            {
                if (m.guid == group.leader)
                    leader.grouping.handleGroupDisband();
                else
                    leader.grouping.handleGroupUninviteGuid(ClientGuid(m.guid));
                gm.ok(format!"Removed %s from the group."(m.name));
                gm.log(format!"removed %s from the group of %s"(m.name, gm.target.state.name));
            }
            return Result.done;
        }
    gm.fail(format!"%s is not in the group."(name));
    return Result.done;
}

/// `.group leader <player>`: a member made the leader of the selected player's group.
@needs(Target.playerOrSelf)
Result handleGroupLeaderCommand(GmCall gm, Groups groups, PlayerDirectory players, Rest name)
{
    import dmangos.protocol.packet : ClientGuid;
    import std.uni : sicmp;

    auto group = groupOf(gm, groups);
    if (group is null)
        return Result.done;
    foreach (ref m; group.members)
        if (sicmp(m.name, name) == 0)
        {
            if (auto leader = leaderHere(gm, players, group))
            {
                leader.grouping.handleGroupSetLeader(ClientGuid(m.guid));
                gm.ok(format!"%s leads the group now."(m.name));
            }
            return Result.done;
        }
    gm.fail(format!"%s is not in the group."(name));
    return Result.done;
}

/// `.group disband`: the selected player's group broken up: every member removed by the leader, who then leaves.
@needs(Target.playerOrSelf)
Result handleGroupDisbandCommand(GmCall gm, Groups groups, PlayerDirectory players)
{
    import dmangos.protocol.packet : ClientGuid;

    auto group = groupOf(gm, groups);
    if (group is null)
        return Result.done;
    auto leader = leaderHere(gm, players, group);
    if (leader is null)
        return Result.done;
    const leaderGuid = group.leader;
    ulong[] others;
    foreach (ref m; group.members)
        if (m.guid != leaderGuid)
            others ~= m.guid;
    foreach (guid; others)
        leader.grouping.handleGroupUninviteGuid(ClientGuid(guid));
    if (groups.of(leaderGuid) !is null)
        leader.grouping.handleGroupDisband();
    gm.ok(format!"Disbanded the group of %s."(gm.target.state.name));
    gm.log(format!"disbanded the group of %s"(gm.target.state.name));
    return Result.done;
}
