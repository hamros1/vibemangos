/**
 * Groups for game masters (`.group`): the selected player's group listed, summoned, revived; a member removed, the
 * leadership handed over, the group broken up. A change is the leader's own command (its node's group service
 * decides it, as the leader's client would ask), so the leader must be on this node.
 *
 * Each command's action is a function here taking first the player who typed it (`gm`); the catalog
 * (`dmangos.world.gm.commandtable`) names it and `dmangos.world.gm.commands` calls it.
 */
module dmangos.world.gm.groupcommands;

import std.format : format;

import dmangos.world.character : Character;
import dmangos.world.gm.commands;
import dmangos.world.gm.staff : handleSummonCommand;
import dmangos.world.social.group : Group;

/// The selected player's (or one's own) group; null after saying there is none.
private Group groupOf(Character gm, out Character target)
{
    target = gm.selectedCharacter(true);
    if (target is null)
        target = gm;
    auto group = gm.groups.of(target.player.guid);
    if (group is null)
        gm.redSystemMessage(format!"%s is in no group."(target.player.data.name));
    return group;
}

/// The group's leader, if it is on this node; null after saying it is not.
private Character leaderHere(Character gm, Group group)
{
    if (auto leader = gm.players.onlinePlayer(group.leader))
        return gm.grouping.sessionOf(leader);
    gm.redSystemMessage("The group's leader is not on this node.");
    return null;
}

/// `.group list`: the selected player's group: its members, the leader marked, who is online.
bool handleGroupListCommand(Character gm)
{
    Character target;
    auto group = gm.groupOf(target);
    if (group is null)
        return true;
    gm.greenSystemMessage(format!"%s of %s member(s)"(group.isRaid ? "Raid" : "Party", group.members.length));
    foreach (ref m; group.members)
    {
        const online = gm.players.onlinePlayer(m.guid) !is null || gm.players.remotePlayer(m.guid) !is null;
        gm.blueSystemMessage(format!"%s%s (subgroup %s)%s"(m.name, m.guid == group.leader ? " (leader)" : "",
            m.subGroup + 1, online ? "" : "  " ~ colored(ChatColor.grey, "offline")));
    }
    return true;
}

/// `.group summon`: every member of the selected player's group brought here.
bool handleGroupSummonCommand(Character gm)
{
    Character target;
    auto group = gm.groupOf(target);
    if (group is null)
        return true;
    foreach (ref m; group.members.dup)
        if (m.guid != gm.player.guid)
            gm.handleSummonCommand(Rest(m.name));
    gm.greenSystemMessage(format!"Summoned the group of %s."(target.player.data.name));
    return true;
}

/// `.group revive`: every member of the selected player's group on this node alive and whole.
bool handleGroupReviveCommand(Character gm)
{
    import dmangos.world.character.player : DeathState;
    import dmangos.world.objects.updatefields;

    Character target;
    auto group = gm.groupOf(target);
    if (group is null)
        return true;
    size_t revived;
    foreach (ref m; group.members)
        if (auto online = gm.players.onlinePlayer(m.guid))
        {
            auto member = gm.grouping.sessionOf(online);
            if (member.player.deathState != DeathState.alive)
            {
                member.death.bringBack(1);
                member.death.spawnCorpseBones();
            }
            ref values = member.player.values;
            values.set!UNIT_FIELD_HEALTH(values.get!UNIT_FIELD_MAXHEALTH);
            values.set!UNIT_FIELD_POWER1(values.get!UNIT_FIELD_MAXPOWER1);
            member.flushPlayerChanges();
            ++revived;
        }
    gm.greenSystemMessage(format!"Revived %s member(s) of the group of %s."(revived, target.player.data.name));
    gm.gmLog(format!"revived the group of %s"(target.player.data.name));
    return true;
}

/// `.group remove <player>`: a member out of the selected player's group (by its leader's command).
bool handleGroupRemoveCommand(Character gm, Rest name)
{
    import dmangos.protocol.packet : ClientGuid;
    import std.uni : sicmp;

    Character target;
    auto group = gm.groupOf(target);
    if (group is null)
        return true;
    foreach (ref m; group.members)
        if (sicmp(m.name, name) == 0)
        {
            if (auto leader = gm.leaderHere(group))
            {
                if (m.guid == group.leader)
                    leader.grouping.handleGroupDisband();
                else
                    leader.grouping.handleGroupUninviteGuid(ClientGuid(m.guid));
                gm.greenSystemMessage(format!"Removed %s from the group."(m.name));
                gm.gmLog(format!"removed %s from the group of %s"(m.name, target.player.data.name));
            }
            return true;
        }
    gm.redSystemMessage(format!"%s is not in the group."(name));
    return true;
}

/// `.group leader <player>`: a member made the leader of the selected player's group.
bool handleGroupLeaderCommand(Character gm, Rest name)
{
    import dmangos.protocol.packet : ClientGuid;
    import std.uni : sicmp;

    Character target;
    auto group = gm.groupOf(target);
    if (group is null)
        return true;
    foreach (ref m; group.members)
        if (sicmp(m.name, name) == 0)
        {
            if (auto leader = gm.leaderHere(group))
            {
                leader.grouping.handleGroupSetLeader(ClientGuid(m.guid));
                gm.greenSystemMessage(format!"%s leads the group now."(m.name));
            }
            return true;
        }
    gm.redSystemMessage(format!"%s is not in the group."(name));
    return true;
}

/// `.group disband`: the selected player's group broken up: every member removed by the leader, who then leaves.
bool handleGroupDisbandCommand(Character gm)
{
    import dmangos.protocol.packet : ClientGuid;

    Character target;
    auto group = gm.groupOf(target);
    if (group is null)
        return true;
    auto leader = gm.leaderHere(group);
    if (leader is null)
        return true;
    const leaderGuid = group.leader;
    ulong[] others;
    foreach (ref m; group.members)
        if (m.guid != leaderGuid)
            others ~= m.guid;
    foreach (guid; others)
        leader.grouping.handleGroupUninviteGuid(ClientGuid(guid));
    if (gm.groups.of(leaderGuid) !is null)
        leader.grouping.handleGroupDisband();
    gm.greenSystemMessage(format!"Disbanded the group of %s."(target.player.data.name));
    gm.gmLog(format!"disbanded the group of %s"(target.player.data.name));
    return true;
}
