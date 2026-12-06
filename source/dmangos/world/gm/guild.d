/**
 * Guild administration.
 *
 * `.guild`: the selected player's guild renamed, listed, left or disbanded.
 *
 * Each command is a function here taking a `GmCall` (`dmangos.world.gm.call`): its target is found before it
 * runs (`@needs`), and the services it uses are its parameters. The catalog (`dmangos.world.gm.commandtable`)
 * names it and `dmangos.world.gm.commands` calls it.
 */
module dmangos.world.gm.guild;

import std.format : format;

import dmangos.world.data.database : WorldDatabase;
import dmangos.world.gm.call;
import dmangos.world.gm.commands : Rest;
import dmangos.world.social.guild : Guilds;

/// `.guild rename <name>`: the selected player's guild is renamed in the database, for the next start.
@needs(Target.guildMember)
Result handleRenameGuildCommand(ref GmCall gm, Guilds guilds, WorldDatabase database, Rest name = Rest.init)
{
    if (name.length == 0)
        return Result.syntax;
    if (guilds.named(name) !is null)
    {
        gm.fail(format!"Guild name %s is already taken."(name));
        return Result.done;
    }
    const guild = gm.target.guild.current();
    gm.ok(format!"Changed guild name of %s to %s. This will take effect next restart."(guild.name, name));
    database.renameGuild(guild.id, name);
    return Result.done;
}

/// `.guild members`: the selected player's guild's members and their ranks.
@needs(Target.guildMember)
Result handleGuildMembersCommand(ref GmCall gm)
{
    const guild = gm.target.guild.current();
    gm.ok(format!"Now showing guild members for %s"(guild.name));
    foreach (ref member; guild.members)
    {
        string rankName;
        foreach (ref rank; guild.ranks)
            if (rank.id == member.rank)
                rankName = rank.name;
        gm.info(format!"%s (Rank: %s)"(member.name, rankName));
    }
    return Result.done;
}

/// `.guild removeplayer`: the selected player is removed from its guild (not its leader).
@needs(Target.guildMember)
Result handleGuildRemovePlayerCommand(ref GmCall gm)
{
    auto target = gm.target;
    if (target.guild.current().leader == target.state.lowGuid)
        return Result.syntax;
    const guildName = target.guild.current().name;
    gm.ok(format!"Removed %s from %s."(target.state.name, guildName));
    if (!gm.onSelf)
        gm.log(format!"Kicked %s from Guild %s"(target.state.name, guildName));
    target.gmLeaveGuild();
    return Result.done;
}

/// `.guild disband`: the selected player's guild is disbanded.
@needs(Target.guildMember)
Result handleGuildDisbandCommand(ref GmCall gm)
{
    const guildName = gm.target.guild.current().name;
    gm.ok(format!"Disbanded Guild: %s"(guildName));
    gm.log(format!"Disbanded guild %s"(guildName));
    gm.target.gmDisbandGuild();
    return Result.done;
}

/// `.guild addplayer <guild>`: the selected player joins the named guild at its lowest rank, without an invitation.
@needs(Target.player)
Result handleGuildAddPlayerCommand(ref GmCall gm, Guilds guilds, Rest name)
{
    if (guilds.named(name) is null)
    {
        gm.fail(format!"No guild %s."(name));
        return Result.done;
    }
    auto target = gm.target;
    bool joined;
    target.guild.commitChange({
        if (auto g = target.guild.mirror.named(name))
            joined = target.guild.gmJoin(g);
    });
    if (joined)
    {
        gm.ok(format!"%s joined %s."(target.state.name, name));
        gm.log(format!"added %s to guild %s"(target.state.name, name));
    }
    else
        gm.fail(format!"%s is in a guild already."(target.state.name));
    return Result.done;
}

/// `.guild setrank <rank>`: the selected player's rank in its guild (0 is the guild master's: `.guild` cannot give it).
@needs(Target.guildMember)
Result handleGuildSetRankCommand(ref GmCall gm, uint rank)
{
    auto target = gm.target;
    bool set;
    target.guild.commitChange({ set = target.guild.gmSetRank(rank); });
    if (set)
        gm.ok(format!"%s has rank %s now."(target.state.name, rank));
    else
        gm.fail("No such rank, or it is the guild master's.");
    return Result.done;
}
