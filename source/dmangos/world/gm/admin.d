/**
 * Account administration, server operations, and shared character management.
 *
 * Each command's action is a function here taking first the player who typed it (`gm`); the catalog
 * (`dmangos.world.gm.commandtable`) names it and `dmangos.world.gm.commands` calls it.
 */
module dmangos.world.gm.admin;

import dmangos.world.gm.call;
import dmangos.world.character : PlayerDirectory;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.data.database : WorldDatabase;

import dmangos.world.character : Character;
import dmangos.world.gm.staff : itemLink, skillName;
import dmangos.world.session : WorldSession;

import core.time : MonoTime;

/// The number `text` starts with, read as `atoi` reads it (at most nine digits); 0 if none.
package uint numberAtStart(const(char)[] text) pure nothrow @nogc @safe
{
    import std.ascii : isDigit;

    uint number;
    foreach (c; text[0 .. text.length < 9 ? text.length : 9])
    {
        if (!c.isDigit)
            break;
        number = number * 10 + (c - '0');
    }
    return number;
}

///
unittest
{
    assert(numberAtStart("95900 rest") == 95_900 && numberAtStart("x1") == 0 && numberAtStart("") == 0);
    assert(numberAtStart("1234567890") == 123_456_789);
}

/// The milliseconds since `started`, for the commands that say how long they took.
package long msecsSince(MonoTime started)
{
    return (MonoTime.currTime - started).total!"msecs";
}

import core.time : MonoTime, seconds;
import std.algorithm.comparison : clamp, min;
import std.algorithm.searching : canFind, endsWith, findSplitBefore;
import std.algorithm.sorting : sort;
import std.format : format;
import std.string : capitalize, indexOf;
import std.uni : sicmp, toLower;
import dmangos.auth.accounts : AccountLevel;
import dmangos.log : error, info, warning;
import dmangos.scripting.api : EntityRef;
import dmangos.world.gm.commands : ChatColor, colored, dateTimeString, durationString,
    ctimeString, parseDuration, isIPv4Address, Nullable, Rest, secondsPerDay, secondsPerHour, secondsPerMinute;
import dmangos.world.core.context : ShutdownTimer;
import dmangos.world.data.database : LookupResult, LookupTable;
import dmangos.world.gm.admin : msecsSince, numberAtStart;
import dmangos.world.gm.targets : GmRemoteOp;
import dmangos.world.core.map : packetBody;
import dmangos.world.objects.movement : Position;
import dmangos.world.core.names : normalizedName;
import dmangos.world.session.opcodes : Opcode;
import dmangos.world.session.packets : ServerSummonRequest;
import dmangos.world.character.player : DeathState;
import dmangos.world.character.playercreate : NewCharacter;
import dmangos.world.spells : SpellEffect;
import dmangos.world.objects.updatefields;

/// `.pet addspell <spell>`: the selected player's pet learns a spell.
Result handleAddPetSpellCommand(GmCall gm, uint spell)
{
    return (gm.self.petSpellCommand(spell, true)) ? Result.done : Result.syntax;
}

/// `.pet removespell <spell>`: the selected player's pet forgets a spell.
Result handleRemovePetSpellCommand(GmCall gm, uint spell)
{
    return (gm.self.petSpellCommand(spell, false)) ? Result.done : Result.syntax;
}

/// The selected player's pet learns (`teach`) or forgets a spell.
bool petSpellCommand(Character gm, uint spell, bool teach)
{
    auto target = gm.selectedCharacter(false);
    if (target is null)
        return false;
    if (target.pets.ownPet is null)
    {
        gm.redSystemMessage(format!"%s has no pet."(target.state.name));
        return true;
    }
    if (gm.env.worldData.spells.spell(spell) is null)
    {
        gm.redSystemMessage(format!"Unknown spell ID %s."(spell));
        return true;
    }
    target.pets.learnsSpell(spell, teach);
    gm.greenSystemMessage(format!"%s's pet %s spell %s."(target.state.name, teach ? "learned" : "forgot",
        spell));
    return true;
}

/// `.pet renamepet <name>`: the player's own pet is renamed.
Result handleRenamePetCommand(GmCall gm, Rest name = Rest.init)
{
    if (gm.self.pets.ownPet is null)
    {
        gm.fail("You have no pet.");
        return Result.done;
    }
    if (name.length < 1)
    {
        gm.fail("You must specify a name.");
        return Result.done;
    }
    gm.ok(format!"Renamed your pet to %s."(name.text));
    gm.self.pets.renameTo(name.text);
    return Result.done;
}

/// `.modify level <level>`: the selected player's level.
Result handleModifyLevelCommand(GmCall gm, uint level = 0)
{
    auto target = gm.self.selectedCharacter(true);
    if (target is null)
        return Result.done;
    if (level == 0 || level > gm.self.env.settings.maxPlayerLevel)
    {
        gm.fail("Enter a level within the server’s level range.");
        return Result.done;
    }
    gm.info(format!"Setting the level of %s to %u."(target.state.name, level));
    target.greenSystemMessage(format!"%s set your level to %u."(gm.self.state.name, level));
    gm.log(format!"used modify level on %s, level %u"(target.state.name, level));
    target.gmActions.applyLevel(level);
    return Result.done;
}

/// `.modify gender [0|1]`: the selected player's gender, and its model with it; toggled if none is given.
Result handleGenderChangeCommand(GmCall gm, PlayerDirectory players, Nullable!int requested)
{
    auto found = players.onlinePlayer(gm.self.state.values.get!UNIT_FIELD_TARGET);
    if (found is null)
    {
        gm.fail("Select a player first.");
        return Result.done;
    }
    auto target = gm.self.grouping.sessionOf(found);
    auto character = target.state;
    const displayId = character.values.get!UNIT_FIELD_NATIVEDISPLAYID;
    const uint gender = requested.isNull ? (character.data.gender == 1 ? 0 : 1) : clamp(requested.get, 0, 1);
    character.data.gender = cast(ubyte) gender;
    character.values.setByte!UNIT_FIELD_BYTES_0(2, cast(ubyte) gender);
    character.values.setHalf!PLAYER_BYTES_3(0, cast(ushort) gender);
    // A race's female model id follows its male one.
    const display = gender == 0 ? displayId - 1 : displayId + 1;
    character.values.set!UNIT_FIELD_DISPLAYID(display);
    character.values.set!UNIT_FIELD_NATIVEDISPLAYID(display);
    target.flushPlayerChanges();
    gm.ok(format!"Set %s's gender to %s(%u)."(character.data.name, gender ? "Female" : "Male",
        gender));
    return Result.done;
}

/// `.scourge [status|start|stop]`: the Scourge Invasion's state, or it started or stopped.
Result handleScourgeCommand(GmCall gm, string action = "status")
{
    import dmangos.world.events.scourge : InvasionHost, InvasionControl;

    switch (action)
    {
    case "status":
        gm.say(format!"Scourge Invasion %s. Zones defended: %s."(
            gm.self.invasionHere.invasion.running ? "active" : "inactive", gm.self.invasionHere.invasion.victories));
        return Result.done;
    case "start", "stop":
        gm.self.services.call!(InvasionHost.control)(InvasionControl(action == "start"));
        return Result.done;
    default:
        return Result.syntax;
    }
}

/// `.worldport <map> <x> <y> <z>`: a teleport to coordinates inside the map grid.
Result handleWorldPortCommand(GmCall gm, uint mapId, float x, float y, float z)
{
    import std.math : fabs;

    enum float gridEdge = 17_066.666f;
    if (fabs(x) >= gridEdge || fabs(y) >= gridEdge)
        return Result.syntax;
    gm.self.travel.commandTeleport(mapId, Position(x, y, z, 0));
    return Result.done;
}

/// `.levelup [levels]`: the selected player (or the GM) up some levels, at most to the server's cap.
Result handleLevelUpCommand(GmCall gm, int levels = 1)
{
    if (levels <= 0)
        return Result.syntax;
    auto target = gm.self.selectedCharacter(true);
    if (target is null)
        target = gm.self;
    gm.log(format!"used level up command on %s, with %u levels"(target.state.name, levels));
    const level = min(levels + target.state.level, gm.self.env.settings.maxPlayerLevel);
    target.gmActions.applyLevel(level);
    target.greenSystemMessage(format!"You have been leveled up to Level %d"(level));
    return Result.done;
}

/// A played time as "[d days, h hours, m minutes, s seconds]".
string playedText(uint seconds)
{
    return format!"[%d days, %d hours, %d minutes, %d seconds]"(seconds / secondsPerDay, seconds / secondsPerHour % 24,
        seconds / secondsPerMinute % 60, seconds % 60);
}

/// `.playerinfo [name]`: what is known of the named player (on any node), or of the selected one.
Result handlePlayerInfoCommand(GmCall gm, PlayerDirectory players, Rest name = Rest.init)
{
    if (name.length < 2) // a name has two letters at least
    {
        if (auto target = gm.self.selectedCharacter(true))
            target.asGmTarget.describeTo(gm.sink);
        return Result.done;
    }
    auto found = players.onlinePlayer(name);
    if (found !is null)
        gm.self.grouping.sessionOf(found).asGmTarget.describeTo(gm.sink);
    else if (!gm.sendElsewhere(name, GmRemoteOp.playerInfo))
        gm.fail(format!"Unable to locate player %s."(name));
    return Result.done;
}

/// `.revive`: the selected player alive, with full health, mana and energy, and unrooted.
Result handleReviveCommand(GmCall gm)
{
    auto target = gm.self.selectedCharacter(true);
    if (target is null)
        return Result.done;
    target.gmActions.sendMovementOrder(imported!"dmangos.protocol.movement".MoveOrder.unroot);
    if (target.state.deathState != DeathState.alive)
    {
        target.death.bringBack(1);
        target.death.spawnCorpseBones();
    }
    ref values = target.state.values;
    values.set!UNIT_FIELD_HEALTH(values.get!UNIT_FIELD_MAXHEALTH);
    values.set!UNIT_FIELD_POWER1(values.get!UNIT_FIELD_MAXPOWER1);
    values.set!UNIT_FIELD_POWER4(values.get!UNIT_FIELD_MAXPOWER4);
    target.flushPlayerChanges();
    if (target !is gm.self)
        gm.log("revived player " ~ target.state.name);
    return Result.done;
}

/// The selected player, on this map, or null after "Invalid target.".
Character selectedPlayerUnit(Character gm)
{
    auto target = cast(Character) gm.map.find(gm.state.values.get!UNIT_FIELD_TARGET);
    if (target is null)
        gm.redSystemMessage("Invalid target.");
    return target;
}

/// `.paralyze`: the selected player rooted.
Result handleParalyzeCommand(GmCall gm)
{
    return (gm.self.rootSelectedPlayer(true)) ? Result.done : Result.syntax;
}

/// `.unparalyze`: the selected player free to move again.
Result handleUnParalyzeCommand(GmCall gm)
{
    return (gm.self.rootSelectedPlayer(false)) ? Result.done : Result.syntax;
}

/// The selected player rooted (`root`) or unrooted, and told by whom.
bool rootSelectedPlayer(Character gm, bool root)
{
    auto target = gm.selectedPlayerUnit();
    if (target is null)
        return true;
    const done = root ? "rooted" : "unrooted";
    gm.blueSystemMessage(root ? "Rooting target." : "Unrooting target.");
    target.blueSystemMessage(format!"You have been %s by %s."(done, gm.state.name));
    gm.gmLog(format!"%s player %s"(done, target.state.name));
    if (root)
        target.gmActions.sendMovementOrder(imported!"dmangos.protocol.movement".MoveOrder.root);
    else
        target.gmActions.sendMovementOrder(imported!"dmangos.protocol.movement".MoveOrder.unroot);
    return true;
}

// -----------------------------------------------------------------------
// Accounts
// -----------------------------------------------------------------------

/// The connection of the account named `name` (in the world or at the character screen), in any case, or
/// null.
WorldSession connectionOfAccountName(Character gm, string name)
{
    const found = gm.context.accounts.findAccount(name);
    return found.isNull ? null : gm.context.sessions.sessionOf(found.get.id);
}

/// ditto: its character, if it is in the world here.
Character sessionOfAccountName(Character gm, string name)
{
    auto connection = gm.connectionOfAccountName(name);
    return connection is null ? null : connection.character;
}

/// `.account mute <account> <duration>`: the account cannot speak until then.
Result handleAccountMuteCommand(GmCall gm, WorldDatabase database, string name, string duration)
{
    const period = parseDuration(duration);
    if (period <= 0)
        return Result.syntax;
    const until = gm.unixTime + period;
    const found = gm.self.context.accounts.findAccount(name);
    if (!found.isNull)
        database.setMuteTime(found.get.id, until);
    const text = dateTimeString(until);
    gm.ok(format!"Account '%s' has been muted until %s. The change will be effective immediately."(
        name, text));
    gm.log(format!"muted account %s until %s"(name, text));
    if (auto session = gm.self.sessionOfAccountName(name))
    {
        session.account.muteTime = until;
        session.systemMessage(format!("Your voice has been muted until %s by a GM. Until this time, you will not "
            ~ "be able to speak in any form.")(text));
    }
    return Result.done;
}

/// `.account unmute <account>`.
Result handleAccountUnmuteCommand(GmCall gm, WorldDatabase database, string name)
{
    const found = gm.self.context.accounts.findAccount(name);
    if (!found.isNull)
        database.setMuteTime(found.get.id, 0);
    gm.ok(format!"Account '%s' has been unmuted."(name));
    gm.log("unmuted account " ~ name);
    if (auto session = gm.self.sessionOfAccountName(name))
    {
        session.account.muteTime = 0;
        session.systemMessage("Your voice has restored. You may speak again.");
    }
    return Result.done;
}

// -----------------------------------------------------------------------
// Disconnecting
// -----------------------------------------------------------------------

/// Closes a session (an account at its character screen too), saying whose.
void disconnectSession(Character gm, WorldSession connection)
{
    const name = connection.state is null ? "noplayer" : connection.state.name;
    gm.asGmTarget.gmSink.system(format!"Disconnecting user with account `%s` IP `%s` Player `%s`."(connection.account.username,
        connection.address, name));
    connection.kick(format!"disconnected by %s"(gm.state.name));
}

/// Disconnects every session from `ip`.
void disconnectUsersWithIP(Character gm, string ip)
{
    auto sessions = gm.context.sessions.sessionsFrom(ip);
    foreach (session; sessions)
        gm.disconnectSession(session);
    if (sessions.length == 0)
        gm.redSystemMessage(format!"There is nobody online with ip [%s]"(ip));
}

/// Disconnects the session of the account named `account`.
void disconnectUsersWithAccount(Character gm, string account)
{
    if (auto connection = gm.connectionOfAccountName(account))
        gm.disconnectSession(connection);
    else
        gm.redSystemMessage(format!"There is nobody online with account [%s]"(account));
}

/// `.kick byplayer <name>`: the named player's session closed, on any node.
Result handleKillByPlayerCommand(GmCall gm, PlayerDirectory players, Rest name = Rest.init)
{
    if (name.length < 2)
    {
        gm.fail("A player's name is required.");
        return Result.done;
    }
    if (auto found = players.onlinePlayer(name))
        gm.self.disconnectSession(gm.self.grouping.sessionOf(found).connection);
    else if (!gm.sendElsewhere(name, GmRemoteOp.disconnect))
        gm.fail(format!"There is nobody online with the name [%s]"(name));
    gm.log("disconnected player " ~ name);
    return Result.done;
}

/// `.kick byaccount <account>`: the account's session closed.
Result handleKillBySessionCommand(GmCall gm, Rest account = Rest.init)
{
    if (account.length < 2)
    {
        gm.fail("A player's name is required.");
        return Result.done;
    }
    gm.self.disconnectUsersWithAccount(account);
    gm.log("disconnected player with account " ~ account);
    return Result.done;
}

/// `.kick byip <address>`: every session from the address closed.
Result handleKillByIpCommand(GmCall gm, Rest ip = Rest.init)
{
    if (ip.length < 2)
    {
        gm.fail("An IP is required.");
        return Result.done;
    }
    gm.self.disconnectUsersWithIP(ip);
    gm.log("disconnected players with IP " ~ ip);
    return Result.done;
}

// -----------------------------------------------------------------------
// Bans
// -----------------------------------------------------------------------

/// `ip` with its CIDR prefix length: "/32" (the one address) when it has none, which the GM is told.
string withPrefixLength(Character gm, string ip)
{
    if (ip.canFind('/'))
        return ip;
    gm.systemMessage("Lack of CIDR address assumes a 32bit match (if you don't understand, don't worry, it worked)");
    return ip ~ "/32";
}

/// `.ban ip <address[/bits]> <duration> [reason]`: the address banned, and its sessions closed.
Result handleIpBanCommand(GmCall gm, string ip, string duration, Rest reason = Rest.init)
{
    const period = parseDuration(duration);
    if (period < 1)
        return Result.syntax;
    if (!isIPv4Address(ip.findSplitBefore("/")[0]))
    {
        gm.fail(format!"Invalid IPv4 address [%s]"(ip));
        return Result.done;
    }
    const expires = ctimeString(gm.unixTime + period);
    const range = gm.self.withPrefixLength(ip);
    gm.ok(format!"Adding [%s] to IP ban table, expires %s.Reason is :%s"(range, expires, reason));
    const address = range[0 .. range.indexOf('/')];
    gm.self.context.accounts.banIp(range.endsWith("/32") ? address : range, period, gm.self.state.name, reason);
    gm.self.disconnectUsersWithIP(address);
    gm.log(format!"banned ip address %s, expires %s"(range, expires));
    return Result.done;
}

/// `.ban character <name> <duration> <reason>`: the character's account banned, announced to the world.
Result handleBanCharacterCommand(GmCall gm, WorldDatabase database, PlayerDirectory players, string name, string duration, Rest reason)
{
    const period = parseDuration(duration);
    if (period < 1)
        return Result.syntax;

    auto online = players.onlinePlayer(name);
    const elsewhere = online is null ? players.remotePlayer(name) : null;
    uint accountId;
    if (online !is null)
    {
        accountId = gm.self.grouping.sessionOf(online).account.id;
        gm.say(format!"Banning player '%s' ingame for '%s'."(name, reason));
    }
    else if (elsewhere !is null)
    {
        accountId = elsewhere.entry.account;
        gm.say(format!"Banning player '%s' ingame for '%s'."(name, reason));
    }
    else
    {
        const owner = database.characterOwner(database.characterGuid(normalizedName(name)));
        if (owner.isNull)
        {
            gm.fail("Player not found.");
            return Result.done;
        }
        accountId = owner.get.account;
        gm.say(format!"Banning player '%s' in database for '%s'."(name, reason));
    }
    if (!gm.self.outranksAccount(accountId))
    {
        gm.fail(format!"You cannot ban %s, as they are a staff member of your rank or higher."(name));
        return Result.done;
    }
    gm.self.context.accounts.banAccount(accountId, period, gm.self.state.name, reason);
    gm.say(format!"This ban is due to expire on %s."(dateTimeString(gm.unixTime + period)));
    if (online !is null)
        gm.self.grouping.sessionOf(online).asGmTarget.bannedBy(gm.sink, gm.self.state.name);
    else if (elsewhere !is null)
        gm.sendElsewhere(name, GmRemoteOp.banKick);
    const length = durationString(period);
    gm.log(format!"banned %s, reason %s, for %s"(name, reason, length));
    const message = format!"GM: %s has been banned by %s for %s. Reason: %s"(name, gm.self.state.name, length,
        reason);
    gm.self.gmActions.sendWorldText(colored(ChatColor.red, message[0 .. min($, 187)]));
    return Result.done;
}

/// Whether this GM may ban `accountId`: its staff rank is below theirs. A failed policy read never is.
bool outranksAccount(Character gm, uint accountId)
{
    import dmangos.mysql : DatabaseException;

    try
        return gm.env.worldDatabase.gmAccessFor(accountId).rank() < gm.security;
    catch (DatabaseException)
        return false;
}

/// `.ban account <account> <duration> [reason]`: banned (for ever with a zero duration), and disconnected.
Result handleAccountBannedCommand(GmCall gm, string name, string duration, Rest reason = Rest.init)
{
    const period = parseDuration(duration);
    if (period < 0)
        return Result.syntax;
    const found = gm.self.context.accounts.findAccount(name);
    if (!found.isNull && !gm.self.outranksAccount(found.get.id))
    {
        gm.fail(format!"You cannot ban %s, as they are a staff member of your rank or higher."(name));
        return Result.done;
    }
    if (!found.isNull)
        gm.self.context.accounts.banAccount(found.get.id, period, gm.self.state.name, reason);
    const until = period ? dateTimeString(gm.unixTime + period) : "";
    gm.ok(format!("Account '%s' has been banned %s%s for reason : %s. The change will be effective "
        ~ "immediately.")(name, period ? "until " : "forever", until, reason));
    gm.self.disconnectUsersWithAccount(name);
    gm.log(format!"banned account %s %s"(name, period ? "until " ~ until : "permanently"));
    return Result.done;
}

/// `.unban ip <address[/bits]>`.
Result handleIpUnbanCommand(GmCall gm, string ip)
{
    const range = gm.self.withPrefixLength(ip);
    gm.ok(format!"Deleting [%s] from ip ban table if it exists"(range));
    gm.self.context.accounts.unbanIp(range.endsWith("/32") ? range[0 .. $ - 3] : range);
    gm.log("unbanned ip address " ~ range);
    return Result.done;
}

/// `.unban character <name>`: the character's account unbanned.
Result handleUnBanCharacterCommand(GmCall gm, WorldDatabase database, PlayerDirectory players, string name)
{
    if (auto online = players.onlinePlayer(name))
        gm.ok(format!"Unbanned player %s ingame."(online.state.name));
    else if (const remote = players.remotePlayer(name))
        gm.ok(format!"Unbanned player %s ingame."(remote.entry.name));
    else
        gm.say(format!"Player %s not found ingame."(name));
    const owner = database.characterOwner(database.characterGuid(normalizedName(name)));
    if (!owner.isNull)
        gm.self.context.accounts.unbanAccount(owner.get.account, gm.self.state.name);
    gm.ok(format!"Unbanned character %s in database."(name));
    gm.log("unbanned " ~ name);
    return Result.done;
}

/// `.unban account <account>`.
Result handleAccountUnbanCommand(GmCall gm, string name)
{
    const found = gm.self.context.accounts.findAccount(name);
    if (!found.isNull)
        gm.self.context.accounts.unbanAccount(found.get.id, gm.self.state.name);
    gm.ok(format!"Account '%s' has been unbanned. This change will be effective immediately."(name));
    gm.log("unbanned account " ~ name);
    return Result.done;
}

// -----------------------------------------------------------------------
// The server
// -----------------------------------------------------------------------

/// `.server setmotd <message>`: the message of the day.
Result handleSetMotdCommand(GmCall gm, Rest motd = Rest.init)
{
    if (motd.length < 2)
    {
        gm.fail("You must specify a message.");
        return Result.done;
    }
    gm.ok("Motd has been set to: " ~ motd);
    gm.self.context.config.motd = motd;
    gm.log("Set MOTD to " ~ motd);
    return Result.done;
}

/// `.server rehash`: the configuration file read again.
Result handleRehashCommand(GmCall gm)
{
    import dmangos.world.core.config : loadWorldConfig;

    const message = format!"%s is rehashing config file."(gm.self.state.name);
    gm.self.gmActions.sendWorldWideScreenText(message);
    gm.self.gmActions.sendWorldText(message);
    if (gm.self.context.configPath.length == 0)
        return Result.done;
    try
    {
        // Settings read when the server starts (databases, port, ...) keep their values until a restart.
        gm.self.context.config = loadWorldConfig(gm.self.context.configPath);
        info!"configuration %s read again"(gm.self.context.configPath);
    }
    catch (Exception e)
        error!"cannot read the configuration again: %s"(e.msg);
    return Result.done;
}

/// `.server reloadtable <table>`: a table this server keeps in memory read again (the teleports).
Result handleDbReloadCommand(GmCall gm, WorldData worldData, WorldDatabase database, string table)
{
    import dmangos.world.data.worldcatalog : WorldCatalog, WorldCatalogKey;

    gm.self.context.settleWrites(); // what the GM commands wrote (spawns, vendors, ...) is read back
    if (table.length < 3)
        return Result.syntax;
    const started = MonoTime.currTime;
    gm.self.gmActions.sendWorldText(colored(ChatColor.softRed,
        format!"%s started reloading table %s. The server may lag briefly."(gm.self.state.name, table)));
    const reloaded = sicmp(table, "areatrigger_teleport") == 0 || sicmp(table, "game_tele") == 0;
    if (reloaded)
    {
        worldData.setTeleports(database.loadAreaTriggerTeleports(), database.loadTeleports(),
            gm.clientData);
        if (gm.self.env.settings.cluster.nodeId)
            database.markWorldCatalogReload(WorldCatalogKey(WorldCatalog.teleports, 0));
        gm.self.gmActions.sendWorldText(colored(ChatColor.sky, format!"Database reload completed in %u ms."(msecsSince(started))));
    }
    else
        gm.self.gmActions.sendWorldText(colored(ChatColor.softRed, "Database reload failed."));
    gm.log("reloaded table " ~ table);
    return Result.done;
}

/// Announces a shutdown or restart `delay` seconds away and starts it; the world update counts it down.
void startShutdown(Character gm, uint delay, bool restart)
{
    const what = restart ? "restart" : "shutdown";
    gm.gmActions.sendWorldText(colored(ChatColor.sky, format!"%s scheduled a server %s in %u seconds."(gm.state.name, what,
        delay)));
    gm.gmLog(format!"initiated server %s timer %u sec"(what, delay));
    ShutdownTimer timer;
    timer.at = gm.env.now() + delay.seconds;
    timer.restart = restart;
    gm.context.shutdown = timer;
    warning!"'%s' ordered a %s in %s seconds"(gm.state.name, what, delay);
}

/// `.server shutdown [seconds]`: by default in the 5 seconds its help promises.
Result handleShutdownCommand(GmCall gm, uint delay = 5)
{
    gm.self.startShutdown(delay, false);
    return Result.done;
}

/// `.server restart [seconds]`.
Result handleShutdownRestartCommand(GmCall gm, uint delay = 5)
{
    gm.self.startShutdown(delay, true);
    return Result.done;
}

/// `.server cancelshutdown`: the shutdown or restart under way called off.
Result handleCancelShutdownCommand(GmCall gm)
{
    if (gm.self.context.shutdown.isNull)
        return Result.syntax;
    gm.self.gmActions.sendWorldText(colored(ChatColor.sky, format!"%s cancelled the server %s."(gm.self.state.name,
        gm.self.context.shutdown.get.restart ? "restart" : "shutdown")));
    gm.self.context.shutdown.nullify();
    return Result.done;
}

// -----------------------------------------------------------------------
// The admin group
// -----------------------------------------------------------------------

/// A summon offered with `SMSG_SUMMON_REQUEST`, and when it lapses.
struct SummonOffer
{
    uint map;
    Position position;
    MonoTime expires;
}


/// `.admin masssummon`: every player, on every node, offered a summon to the GM.
Result handleMassSummonCommand(GmCall gm, PlayerDirectory players)
{
    uint count;
    foreach (other; players.onlinePlayers)
    {
        gm.self.grouping.sessionOf(other).summonRequest(gm.self.state.guid, gm.self.state.zone, gm.self.state.mapId, gm.self.state.position);
        ++count;
    }
    // Every other node of a cluster asks its own.
    if (gm.sendEverywhere(GmRemoteOp.massSummon, format!"%u"(gm.self.state.zone)))
        count += cast(uint) gm.self.context.remotePlayers.all.length;
    gm.log(format!"requested a mass summon of %u players."(count));
    return Result.done;
}

/// Offers the player a summon; it has two minutes to accept.
void summonRequest(Character gm, ulong summoner, uint zone, uint mapId, Position at)
{
    enum offerSeconds = 120;
    gm.gmState.summonOffer = SummonOffer(mapId, at, gm.env.now() + offerSeconds.seconds);
    gm.send(ServerSummonRequest(summoner, zone, offerSeconds * 1000));
}

/// The player answered a summon offer (`CMSG_SUMMON_RESPONSE`, `dmangos.world.objects.rituals`): whether it was this one.
bool acceptGmSummonOffer(Character gm)
{
    if (gm.gmState.summonOffer.isNull || gm.env.now() > gm.gmState.summonOffer.get.expires)
        return false;
    const offer = gm.gmState.summonOffer.get;
    gm.gmState.summonOffer.nullify();
    gm.travel.commandTeleport(offer.map, offer.position);
    return true;
}

/// `.admin playall <sound>`: a sound played for every player here.
Result handleGlobalPlaySoundCommand(GmCall gm, uint sound)
{
    if (sound == 0)
        return Result.syntax;
    gm.self.gmActions.toEveryone(imported!"dmangos.protocol.worldstate".playSound(sound));
    gm.info(format!"Broadcasted sound %u to server."(sound));
    gm.log(format!"used play all command soundid %u"(sound));
    return Result.done;
}

// -----------------------------------------------------------------------
// Cheats
// -----------------------------------------------------------------------

/// `.clearcooldowns`: the cooldowns of the selected player's (or the GM's) class spells cleared.
Result handleClearCooldownsCommand(GmCall gm)
{
    const guid = cast(uint) gm.self.state.values.get!UNIT_FIELD_TARGET;
    auto target = gm.self.selectedCharacter(true);
    if (target is null)
    {
        target = gm.self;
        gm.say("Targeting yourself.");
    }
    if (target !is gm.self)
        gm.log("Cleared all cooldowns for player " ~ target.state.name);
    // Each class's three skill lines (those of its talent trees), and its name.
    static immutable uint[3][12] treeLines = [[0, 0, 0], [26, 256, 257], [594, 267, 184], [50, 51, 163],
        [253, 38, 39], [56, 78, 613], [0, 0, 0], [373, 374, 375], [6, 8, 237], [355, 354, 593], [0, 0, 0],
        [573, 574, 134]];
    static immutable string[12] classNames = ["", "Warrior", "Paladin", "Hunter", "Rogue", "Priest", "",
        "Shaman", "Mage", "Warlock", "", "Druid"];
    const classId = target.state.classId;
    if (classId >= classNames.length || classNames[classId].length == 0)
        return Result.done;
    foreach (line; treeLines[classId])
        target.spells.clearCooldownsOnLine(line, guid);
    gm.info(format!"Cleared all %s cooldowns."(classNames[classId]));
    return Result.done;
}

/// `.removeauras`: every aura but the passive ones taken off the selected player.
Result handleRemoveAurasCommand(GmCall gm)
{
    auto target = gm.self.selectedCharacter(true);
    if (target is null)
        return Result.syntax;
    gm.info("Removing all auras...");
    foreach (aura; target.state.auras.list.dup)
        if (!aura.passive)
            target.auras.removeAura(aura);
    if (target !is gm.self)
        gm.log(format!"Removed all of %s's auras."(target.state.name));
    return Result.done;
}

/// `.character resettalents`.
Result handleResetTalentsCommand(GmCall gm)
{
    auto target = gm.self.selectedCharacter(true);
    if (target is null)
        return Result.done;
    target.talents.resetTalents();
    gm.ok(format!"Reset talents of %s."(target.state.name));
    target.blueSystemMessage(format!"%s reset all your talents."(gm.self.state.name));
    gm.log("reset talents of " ~ target.state.name);
    return Result.done;
}

/// `.admin dispelall [1]`: every player here loses its negative auras, and its positive ones too with a number
/// other than 0.
Result handleDispelAllCommand(GmCall gm, PlayerDirectory players, Rest args = Rest.init)
{
    const positive = numberAtStart(args);
    gm.log(format!"used dispelall command, pos %u"(positive));
    // The players of this node (those on another node of a cluster keep theirs).
    foreach (other; players.onlinePlayers)
        gm.self.grouping.sessionOf(other).auras.dispelAll(positive != 0);
    gm.log("used mass dispel");
    gm.info("Dispel action done.");
    return Result.done;
}

/// `.character increaseweaponskill [times]`: the skill of the weapon in hand (unarmed with none) advanced.
Result handleIncreaseWeaponSkillCommand(GmCall gm, uint times = 1)
{
    import dmangos.world.core.defines : equipmentSlotMainhand, equipmentSlotRanged;

    auto target = gm.self.selectedCharacter(true);
    if (target is null)
        target = gm.self;
    auto weapon = target.state.inventory.equipped(equipmentSlotMainhand);
    if (weapon is null)
        weapon = target.state.inventory.equipped(equipmentSlotRanged);
    uint skill;
    if (weapon !is null && weapon.proto !is null)
    {
        // Weapon subclasses to skill lines, oddities included (exotic ones count as staves).
        static immutable uint[21] bySubClass = [44, 172, 45, 46, 54, 160, 229, 43, 55, 136, 136, 0, 473, 0, 0,
            173, 176, 227, 226, 228, 356];
        if (weapon.proto.subClass < bySubClass.length)
            skill = bySubClass[weapon.proto.subClass];
    }
    else
        skill = 162; // unarmed
    if (skill == 0)
    {
        gm.fail("Unknown skill ID.");
        return Result.done;
    }
    gm.info(format!"Modifying skill line %d. Advancing %d times."(skill, times));
    gm.log(format!"increased weapon skill (%u) of %s by %u"(skill, target.state.name, times));
    const current = target.state.skillValue(skill);
    if (current[1] == 0)
    {
        gm.say("The player does not know this skill. Adding it now.");
        target.gmActions.applySkill(skill, 1, imported!"dmangos.clientversion".isTbc ? 375 : 300); // (2.4.3's professions reach 375)
    }
    else // up to the maximum
        target.gmActions.applySkill(skill, cast(ushort) min(current[0] + times, current[1]), current[1]);
    return Result.done;
}

/// What a new character of `character`'s race, class and gender starts with, as character creation gives it.
package bool startingAbilities(Character character, out NewCharacter fresh)
{
    import dmangos.world.character.playercreate : CharacterBuilder, CreateRequest;

    auto builder = new CharacterBuilder(character.env.worldData, character.env.clientData,
        character.context.creationSettings, () => 0u);
    const data = &character.state.data;
    CreateRequest request = {name: data.name, race: data.race, classId: data.classId, gender: data.gender};
    return builder.create(0, 0, AccountLevel.player, request, true, fresh);
}

/// `.character resetspells`: the selected player back to the spells a new character of its race and class has.
Result handleResetSpellsCommand(GmCall gm)
{
    auto target = gm.self.selectedCharacter(true);
    if (target is null)
        return Result.done;
    NewCharacter fresh;
    if (startingAbilities(target, fresh))
    {
        foreach (spell; target.state.spells.dup)
            if (!fresh.spells.canFind!(known => known.spell == spell))
                target.spellbook.unlearn(spell);
        foreach (known; fresh.spells)
            if (known.active && !known.disabled)
                target.spellbook.learn(known.spell);
    }
    gm.ok(format!"Reset spells of %s to level 1."(target.state.name));
    target.blueSystemMessage(format!"%s reset all your spells to starting values."(gm.self.state.name));
    gm.log(format!"reset spells of %s"(target.state.name));
    return Result.done;
}

/// `.character resetskills`: the selected player back to a new character's skills, with its level's caps.
Result handleResetSkillsCommand(GmCall gm)
{
    auto target = gm.self.selectedCharacter(true);
    if (target is null)
        return Result.done;
    NewCharacter fresh;
    if (!startingAbilities(target, fresh))
        return Result.done;
    foreach (skill; target.state.skillList())
        if (!fresh.skills.canFind!(known => known.skill == skill[0]))
            target.gmActions.applySkill(skill[0], 0, 0);
    foreach (known; fresh.skills)
        target.gmActions.applySkill(known.skill, cast(ushort) known.value, cast(ushort) known.max);
    target.state.updateSkillsForLevel(gm.clientData);
    foreach (skill; target.state.skillList())
        target.gmActions.applySkill(skill[0], cast(ushort) skill[1], cast(ushort) skill[2]); // saved with the new caps
    gm.info("Reset skills to default.");
    gm.log(format!"reset skills of %s to default"(target.state.name));
    return Result.done;
}

/// `.fixscale <scale>`: the selected creature's size, and its template's, kept.
Result handleFixScaleCommand(GmCall gm, WorldData worldData, WorldDatabase database, float scale = 0)
{
    auto creature = gm.self.selectedCreature(true);
    if (creature is null)
        return Result.done;
    if (scale < 0.1f)
        return Result.syntax;
    creature.values.set!OBJECT_FIELD_SCALE_X(scale);
    gm.self.map.flushObjectChanges(creature);
    const entry = creature.spawn.entry;
    if (auto edited = worldData.creatureTemplates.edit(entry))
        edited.scale = scale;
    database.updateCreatureScale(entry, scale);
    return Result.done;
}

/// `.removesickness`: resurrection sickness taken off the selected player.
Result handleRemoveResurrectionSicknessAuraCommand(GmCall gm)
{
    enum uint resurrectionSickness = 15007;
    auto target = gm.self.selectedCharacter(true);
    if (target is null)
        return Result.syntax;
    gm.info("Removed resurrection sickness.");
    if (auto aura = target.state.auras.find(resurrectionSickness))
        target.auras.removeAura(aura);
    if (target !is gm.self)
        gm.log(format!"Removed resurrection sickness from %s"(target.state.name));
    return Result.done;
}

/// `.admin castall <spell>`: every player here casts the spell on itself, triggered (not one that teaches).
Result handleCastAllCommand(GmCall gm, WorldData worldData, PlayerDirectory players, Rest args = Rest.init)
{
    if (args.length < 2)
    {
        gm.fail("No spellid specified.");
        return Result.done;
    }
    const spellId = numberAtStart(args);
    const spell = worldData.spells.spell(spellId);
    if (spell is null)
    {
        gm.fail("Invalid spell specified.");
        return Result.done;
    }
    if (spell.hasEffect(SpellEffect.learnSpell))
    {
        gm.log(format!"used wrong / learnall castall command, spellid %u"(spellId));
        gm.fail("Learn spell specified.");
        return Result.done;
    }
    gm.log(format!"used castall command, spellid %u"(spellId));
    foreach (other; players.onlinePlayers)
    {
        auto target = gm.self.grouping.sessionOf(other);
        if (target.state !is null && !target.transferring)
            target.spells.castTriggeredAt(spellId, target.state.guid);
    }
    gm.info(format!"Casted spell %u on all players!"(spellId));
    return Result.done;
}

/// `.npc respawn`: the selected corpse gone now, the creature back a second later.
Result handleCreatureRespawnCommand(GmCall gm)
{
    auto corpse = gm.self.selectedCreature(false);
    if (corpse is null || corpse.alive || corpse.spawn.guid == 0)
    {
        gm.fail("You must select a creature's corpse with a valid CreatureSpawn point.");
        return Result.done;
    }
    const line = format!"Respawning a Creature: `%s` with entry: %u on map: %u sqlid: %u"(corpse.template_.name,
        corpse.spawn.entry, gm.self.map.id, corpse.spawn.guid);
    gm.info(line);
    gm.log("Respawned" ~ line["Respawning".length .. $]);
    gm.self.context.respawnSoon(corpse, gm.self.map);
    return Result.done;
}

// -----------------------------------------------------------------------
// Whispers to a GM with the tag on
// -----------------------------------------------------------------------

/// `.gm whisperblock`: the GM tag without the <GM> flag; players' whispers get the automatic reply.
Result handleWhisperBlockCommand(GmCall gm)
{
    if (gm.self.state.gmTagOn)
        return Result.syntax;
    gm.self.state.gmTagOn = true;
    return Result.done;
}

/// The guid and name of the player named `name`, on this node or another; false after "Player not found.".
bool findPlayerAnywhere(Character gm, string name, out ulong guid, out string found)
{
    if (auto online = gm.players.onlinePlayer(name))
    {
        guid = online.state.guid;
        found = online.state.name;
        return true;
    }
    if (const remote = gm.players.remotePlayer(name))
    {
        guid = remote.entry.guid;
        found = remote.entry.name;
        return true;
    }
    gm.redSystemMessage("Player not found.");
    return false;
}

/// `.gm allowwhispers <name>`: the player may whisper the GM while its tag is on.
Result handleAllowWhispersCommand(GmCall gm, Rest name)
{
    if (name.length < 2)
        return Result.syntax;
    ulong guid;
    string found;
    if (!gm.self.findPlayerAnywhere(name, guid, found))
        return Result.done;
    gm.self.gmSession.allowedWhispers[guid] = true;
    gm.info(format!"Now accepting whispers from %s."(found));
    return Result.done;
}

/// `.gm blockwhispers <name>`: the player's whispers blocked again.
Result handleBlockWhispersCommand(GmCall gm, Rest name)
{
    if (name.length < 2)
        return Result.syntax;
    ulong guid;
    string found;
    if (!gm.self.findPlayerAnywhere(name, guid, found))
        return Result.done;
    gm.self.gmSession.allowedWhispers.remove(guid);
    gm.info(format!"Now blocking whispers from %s."(found));
    return Result.done;
}

// -----------------------------------------------------------------------
// The character group
// -----------------------------------------------------------------------

/// `.character removeitem <item> [count]`: copies of an item taken from the selected player.
Result handleRemoveItemCommand(GmCall gm, WorldData worldData, uint itemId, int count = 1)
{
    if (count == 0)
        return Result.syntax;
    auto target = gm.self.selectedCharacter(true);
    if (target is null)
        return Result.done;
    if (count > 0)
        target.gmActions.takeItem(itemId, count);
    const item = itemId in worldData.items;
    if (item is null)
    {
        gm.fail(format!"Cannot remove non valid item id: %u ."(itemId));
        return Result.done;
    }
    gm.log(format!"used remove item %s (id: %u) count %u from %s"(item.details.name, itemId, count,
        target.state.name));
    gm.info(format!"Removing %u copies of item %s (id: %u) from %s's inventory."(count, gm.self.itemLink(itemId),
        itemId, target.state.name));
    target.blueSystemMessage(format!"%s removed %u copies of item %s from your inventory."(gm.self.state.name,
        count, gm.self.itemLink(itemId)));
    return Result.done;
}

/// `.character additemset <set>`: every item of an item set given to the selected player.
Result handleAddItemSetCommand(GmCall gm, WorldData worldData, uint setId = 0)
{
    if (setId == 0)
    {
        gm.fail("You must specify a setid.");
        return Result.done;
    }
    auto target = gm.self.selectedCharacter(true);
    if (target is null)
    {
        gm.fail("Unable to select character.");
        return Result.done;
    }
    uint[] entries;
    foreach (entry, ref item; worldData.items)
        if (item.details.itemSet == setId)
            entries ~= entry;
    if (entries.length == 0)
    {
        gm.fail("Invalid item set.");
        return Result.done;
    }
    entries.sort();
    gm.info(format!"Searching item set %u..."(setId));
    const started = MonoTime.currTime;
    gm.log(format!"used add item set command, set %u, target %s"(setId, target.state.name));
    foreach (entry; entries)
        if (target.gmActions.giveItem(entry, 1) == 0)
        {
            gm.self.sendNotification("No free slots left!");
            return Result.done;
        }
    gm.ok(format!"Added set to inventory complete. Time: %u ms"(msecsSince(started)));
    return Result.done;
}

/// `.character advanceallskills <amount>`: each of the selected player's skills up, to at most its maximum.
Result handleAdvanceAllSkillsCommand(GmCall gm, uint amount = 0)
{
    if (amount == 0)
    {
        gm.fail("An amount to increment is required.");
        return Result.done;
    }
    auto target = gm.self.selectedCharacter(true);
    if (target is null)
        return Result.done;
    foreach (skill; target.state.skillList)
        target.gmActions.applySkill(skill[0], cast(ushort) min(skill[1] + amount, skill[2]), cast(ushort) skill[2]);
    target.greenSystemMessage(format!"Advanced all your skill lines by %u points."(amount));
    gm.log(format!"advanced all skills by %u on %s"(amount, target.state.name));
    return Result.done;
}

/// `.character showitems`: the selected player's items, each as a link with its count.
Result handleShowItemsCommand(GmCall gm)
{
    auto target = gm.self.selectedCharacter(true);
    if (target is null)
        return Result.done;
    foreach (item; target.state.inventory.all())
        gm.say(format!"Item %u %s Count %u Slot %u ContainerSlots %u"(item.entry, gm.self.itemLink(item.entry),
            cast(ubyte) target.state.inventory.count(item.entry), item.slot, item.proto.containerSlots));
    gm.log(format!"used show items command on %s,"(target.state.name));
    return Result.done;
}

/// `.character showskills`: the selected player's skills with their values.
Result handleShowSkillsCommand(GmCall gm)
{
    auto target = gm.self.selectedCharacter(true);
    if (target is null)
        return Result.done;
    foreach (skill; target.state.skillList)
        gm.say(format!"Skill %u %s %u/%u"(skill[0], gm.self.skillName(skill[0]), skill[1], skill[2]));
    gm.log(format!"used show skills command on %s,"(target.state.name));
    return Result.done;
}

/// `.npc npcfollow`: the selected creature follows this player.
Result handleNpcFollowCommand(GmCall gm)
{
    import std.math : PI;

    auto creature = gm.self.selectedCreature(true);
    if (creature is null)
        return Result.done;
    creature.ai.hostFollow(EntityRef(gm.self.state.guid), 2.0f, PI / 2);
    gm.log(format!"used npc follow command on %s, sqlid %u"(creature.template_.name, creature.spawn.guid));
    return Result.done;
}

/// `.npc nullfollow`: the selected creature follows nobody; it moves as before.
Result handleNullFollowCommand(GmCall gm)
{
    auto creature = gm.self.selectedCreature(true);
    if (creature is null)
        return Result.done;
    creature.ai.hostFollow(EntityRef.init, 0, 0);
    gm.log(format!"cancelled npc follow command on %s, sqlid %u"(creature.template_.name, creature.spawn.guid));
    return Result.done;
}

/**
 * `.character forcerename <name>`: the character must take a new name at its next login (the `at_login`
 * rename flag); its old name is reserved (in memory: the world database keeps `reserved_name`, which the
 * server does not write).
 */
Result handleForceRenameCommand(GmCall gm, WorldData worldData, WorldDatabase database, PlayerDirectory players, string name)
{
    import dmangos.world.character.charenum : AtLoginFlags;
    import dmangos.world.data.worlddata : toLowerName;

    if (name.length > 100)
        return Result.syntax;
    const guid = database.characterGuid(normalizedName(name));
    if (guid == 0)
    {
        gm.fail("Player with that name not found.");
        return Result.done;
    }
    auto online = players.onlinePlayer(guid);
    const realName = online !is null ? online.state.name : normalizedName(name);
    if (online !is null)
    {
        auto target = gm.self.grouping.sessionOf(online);
        target.state.data.atLogin |= AtLoginFlags.rename;
        target.gmActions.savePlayer();
        target.blueSystemMessage(format!"%s forced your character to be renamed next logon."(gm.self.state.name));
    }
    else
        database.addAtLoginFlags(guid, AtLoginFlags.rename);
    worldData.reservedNames[toLowerName(realName)] = true;
    gm.ok(format!"Forcing %s to rename his character next logon."(name));
    gm.log(format!"forced %s to rename their character (%u)"(realName, guid));
    return Result.done;
}

/// `.character rename <name> <new name>`: the character renamed now, wherever it is.
Result handleRenameCommand(GmCall gm, WorldDatabase database, PlayerDirectory players, string oldName, string wanted)
{
    import dmangos.world.core.names : checkPlayerName, CharNameResult;

    const config = gm.self.env.settings;
    if (checkPlayerName(wanted, config.minPlayerName, config.strictPlayerNames, config.realmZone)
        != CharNameResult.CHAR_NAME_SUCCESS)
    {
        gm.fail("Enter a valid character name.");
        return Result.done;
    }
    const guid = database.characterGuid(normalizedName(oldName));
    if (guid == 0)
    {
        gm.fail("Player not found with this name.");
        return Result.done;
    }
    const newName = normalizedName(wanted);
    if (database.nameTaken(newName) || !database.claimName(newName, guid))
    {
        gm.fail("Player found with this name in use already.");
        return Result.done;
    }
    database.renameCharacter(guid, newName);
    if (auto online = players.onlinePlayer(oldName))
        gm.self.grouping.sessionOf(online).asGmTarget.renamedBy(gm.sink, gm.self.state.name, newName);
    else
        gm.sendElsewhere(oldName, GmRemoteOp.rename, newName);
    gm.ok(format!"Changed name of '%s' to '%s'."(oldName, wanted));
    gm.log(format!"renamed character %s (GUID: %u) to %s"(oldName, guid, wanted));
    return Result.done;
}

// -----------------------------------------------------------------------
// Lookups
// -----------------------------------------------------------------------

/// "Creature 42: Name" with the part searched for in light red.
void sendHighlightedName(Character gm, string prefix, string fullName, string search, uint id)
{
    const offset = fullName.toLower.indexOf(search);
    string name = colored(ChatColor.white, fullName);
    if (offset >= 0 && offset + search.length <= fullName.length)
    {
        const end = offset + search.length;
        name = colored(ChatColor.white, fullName[0 .. offset]) ~ colored(ChatColor.softRed, fullName[offset .. end])
            ~ colored(ChatColor.white, fullName[end .. $]);
    }
    gm.systemMessage(format!"%s %u: %s"(prefix, id, name));
}

/// The lookups that need four letters, and stop at 25 results: started and completed in blue or green.
bool lookupNamed(Character gm, string search, string kind, bool blue, LookupResult[] delegate(string) find)
{
    const text = search.toLower;
    if (text.length < 4)
    {
        gm.redSystemMessage("Enter at least four characters to search.");
        return true;
    }
    void say(string message)
    {
        if (blue)
            gm.blueSystemMessage(message);
        else
            gm.greenSystemMessage(message);
    }

    say(format!"Starting search of %s `%s`..."(kind, text));
    const started = MonoTime.currTime;
    uint count;
    foreach (row; find(text))
    {
        if (kind == "item")
        {
            const item = row.id in gm.env.worldData.items;
            gm.systemMessage(format!"Item %u %s ContainerSlots %u"(row.id, gm.itemLink(row.id), item.containerSlots));
        }
        else
            gm.sendHighlightedName(kind.capitalize, row.name, text, row.id);
        if (++count == 25)
        {
            gm.redSystemMessage("More than 25 results returned. aborting.");
            break;
        }
    }
    say(format!"Search completed in %u ms."(msecsSince(started)));
    return true;
}

/// `.npc spawn <entry>`: a creature spawned at the GM's position, and saved.
Result handleCreatureSpawnCommand(GmCall gm, WorldData worldData, uint entry = 0)
{
    if (entry == 0)
        return Result.syntax;
    const creatureTemplate = entry in worldData.creatureTemplates;
    if (creatureTemplate is null)
    {
        gm.fail("Invalid entry id.");
        return Result.done;
    }
    const at = gm.self.state.position;
    if (gm.self.context.spawnEditor.spawnCreatureAt(gm.self.map, entry, at) is null)
    {
        gm.fail("Could not spawn the creature.");
        return Result.done;
    }
    gm.info(format!"Spawned a creature `%s` with entry %u at %f %f %f on map %u"(creatureTemplate.name,
        entry, at.x, at.y, at.z, gm.self.state.mapId));
    gm.log(format!"spawned a %s at %u %f %f %f"(creatureTemplate.name, gm.self.state.mapId, at.x, at.y, at.z));
    return Result.done;
}

/// `.character getstanding <faction>`: the selected player's base and current standing with a faction.
Result handleGetStandingCommand(GmCall gm, uint faction = 0)
{
    auto target = gm.self.selectedCharacter(true);
    if (target is null)
        return Result.done;
    const factionEntry = gm.clientData.factions.lookup(faction);
    const reputation = target.state.reputation;
    const standing = reputation is null ? 0 : reputation.standingWith(faction);
    const base = reputation is null || factionEntry is null ? 0 : reputation.baseOf(factionEntry);
    gm.ok(format!"Reputation for faction %u:"(faction));
    gm.say(format!"Base Standing: %d"(base));
    gm.info(format!"Standing: %d"(standing));
    return Result.done;
}

/// `.character setstanding <faction> <standing>`: to that value, its neighbouring factions untouched.
Result handleSetStandingCommand(GmCall gm, uint faction, int standing)
{
    auto target = gm.self.selectedCharacter(true);
    if (target is null)
        return Result.done;
    gm.info(format!"Setting standing of %u to %d on %s."(faction, standing, target.state.name));
    if (target.state.reputation !is null)
        target.reputations.modifyReputation(faction, standing - target.state.reputation.standingWith(faction), true);
    target.flushPlayerChanges();
    target.greenSystemMessage(format!"%s set your standing of faction %u to %d."(gm.self.state.name, faction,
        standing));
    gm.log(format!"set standing of faction %u to %u for %s"(faction, standing, target.state.name));
    return Result.done;
}

/// `.lookup faction <text>`.
Result handleLookupFactionCommand(GmCall gm, Rest search)
{
    return (gm.self.lookupNamed(search, "faction", false, (text) {
        LookupResult[] found;
        foreach (id; 0 .. gm.clientData.factions.idLimit)
            if (const faction = gm.clientData.factions.lookup(id))
                if (faction.name[0].toLower.canFind(text))
                    found ~= LookupResult(faction.id, faction.name[0]);
        return found;
    })) ? Result.done : Result.syntax;
}

/// `.lookup item <text>`.
Result handleLookupItemCommand(GmCall gm, WorldData worldData, Rest search)
{
    return (gm.self.lookupNamed(search, "item", true, (text) {
        LookupResult[] found;
        foreach (entry, ref item; worldData.items)
            if (item.details.name.toLower.canFind(text))
                found ~= LookupResult(entry, item.details.name);
        found.sort!((a, b) => a.id < b.id);
        return found;
    })) ? Result.done : Result.syntax;
}

/// `.lookup area <text>`: zones and areas by name (each with its map).
Result handleLookupAreaCommand(GmCall gm, Rest search)
{
    return (gm.self.lookupNamed(search, "area", false, (text) {
        LookupResult[] found;
        foreach (ref area; gm.clientData.areas.rows)
            if (area.name[0].toLower.canFind(text))
                found ~= LookupResult(area.id, format!"%s (map %s%s)"(area.name[0], area.mapId,
                    area.zone ? format!", in zone %s"(area.zone) : ""));
        found.sort!((a, b) => a.id < b.id);
        return found;
    })) ? Result.done : Result.syntax;
}

/// `.lookup map <text>`: maps by name.
Result handleLookupMapCommand(GmCall gm, Rest search)
{
    return (gm.self.lookupNamed(search, "map", false, (text) {
        LookupResult[] found;
        foreach (ref map; gm.clientData.maps.rows)
            if (map.name[0].toLower.canFind(text))
                found ~= LookupResult(map.mapId, map.name[0]);
        found.sort!((a, b) => a.id < b.id);
        return found;
    })) ? Result.done : Result.syntax;
}

/// `.lookup taxinode <text>`: flight nodes by name (`.go taxinode` goes there).
Result handleLookupTaxiNodeCommand(GmCall gm, Rest search)
{
    return (gm.self.lookupNamed(search, "flight node", false, (text) {
        LookupResult[] found;
        foreach (ref node; gm.clientData.taxiNodes.rows)
            if (node.name[0].toLower.canFind(text))
                found ~= LookupResult(node.id, format!"%s (map %s)"(node.name[0], node.mapId));
        found.sort!((a, b) => a.id < b.id);
        return found;
    })) ? Result.done : Result.syntax;
}

/// `.lookup title <text>` (2.4.3).
Result handleLookupTitleCommand(GmCall gm, Rest search)
{
    return (gm.self.lookupNamed(search, "title", false, (text) {
        LookupResult[] found;
        foreach (ref title; gm.clientData.charTitles.rows)
            if (title.name[0].toLower.canFind(text))
                found ~= LookupResult(title.id, title.name[0]);
        found.sort!((a, b) => a.id < b.id);
        return found;
    })) ? Result.done : Result.syntax;
}

/// `.lookup creature <text>`.
Result handleLookupCreatureCommand(GmCall gm, WorldDatabase database, Rest search)
{
    return (gm.self.lookupNamed(search, "creature", false, text => database.lookup(LookupTable.creature, text, 25))) ? Result.done : Result.syntax;
}

/// `.lookup spell <text>`.
Result handleLookupSpellCommand(GmCall gm, WorldDatabase database, Rest search)
{
    return (gm.self.lookupNamed(search, "spell", false, text => database.lookup(LookupTable.spell, text, 25))) ? Result.done : Result.syntax;
}

/// `.lookup skill <text>`.
Result handleLookupSkillCommand(GmCall gm, Rest search)
{
    return (gm.self.lookupNamed(search, "skill", false, (text) {
        LookupResult[] found;
        foreach (ref skill; gm.clientData.skillLines.rows)
            if (skill.name[0].toLower.canFind(text))
                found ~= LookupResult(skill.id, skill.name[0]);
        return found;
    })) ? Result.done : Result.syntax;
}

/// `.lookup object <text>`: the game objects whose name matches, at most 50.
Result handleLookupObjectCommand(GmCall gm, WorldDatabase database, Rest search)
{
    const text = search.toLower;
    gm.ok(format!"Starting search of object `%s`..."(text));
    const started = MonoTime.currTime;
    uint count;
    foreach (row; database.lookup(LookupTable.gameObject, text, 50))
    {
        gm.say(colored(ChatColor.gold, format!"Object %u"(row.id)) ~ " · " ~ row.name);
        if (++count >= 50)
        {
            gm.fail("Showing the first 50 matches.");
            break;
        }
    }
    if (count == 0)
        gm.info("No matches found.");
    gm.info(format!"Search completed in %u ms."(msecsSince(started)));
    return Result.done;
}

/// `.lookup quest <text>`: the quests whose name matches, at most 25.
Result handleQuestLookupCommand(GmCall gm, WorldDatabase database, Rest search)
{
    const text = search.toLower;
    if (text.length < 4)
    {
        gm.fail("Enter at least four characters to search.");
        return Result.done;
    }
    gm.info(format!"Starting search of quests `%s`..."(text));
    const started = MonoTime.currTime;
    uint count;
    foreach (row; database.lookup(LookupTable.quest, text, 25))
    {
        gm.info(format!"%u · %s"(row.id, row.name));
        if (++count == 25)
        {
            gm.fail("More than 25 results returned. aborting.");
            break;
        }
    }
    if (count == 0)
        gm.info("No matches found.");
    gm.info(format!"Search completed in %u ms."(msecsSince(started)));
    return Result.done;
}

// -----------------------------------------------------------------------
// Creatures
// -----------------------------------------------------------------------

/// `.npc info`: the selected creature's fields.
Result handleNpcInfoCommand(GmCall gm)
{
    import dmangos.world.objects : counterOf;

    auto creature = gm.self.selectedCreature(true);
    if (creature is null)
        return Result.syntax;
    ref const values = creature.values;
    gm.info("Showing creature info for " ~ creature.template_.name);
    gm.say(format!"GUID: %d"(cast(uint) creature.guid));
    gm.say(format!"Faction: %d"(values.get!UNIT_FIELD_FACTIONTEMPLATE));
    gm.say(format!"NPCFlags: %d"(values.get!UNIT_NPC_FLAGS));
    gm.say(format!"DisplayID: %d"(values.get!UNIT_FIELD_DISPLAYID));
    gm.say(format!"Health (cur/max): %d/%d"(values.get!UNIT_FIELD_HEALTH, values.get!UNIT_FIELD_MAXHEALTH));
    gm.say(format!"Mana (cur/max): %d/%d"(values.get!UNIT_FIELD_POWER1, values.get!UNIT_FIELD_MAXPOWER1));
    gm.say("Armor/Holy/Fire/Nature/Frost/Shadow/Arcane");
    gm.say(format!"%d/%d/%d/%d/%d/%d/%d"(values.get!UNIT_FIELD_RESISTANCES(0),
        values.get!UNIT_FIELD_RESISTANCES(1), values.get!UNIT_FIELD_RESISTANCES(2),
        values.get!UNIT_FIELD_RESISTANCES(3), values.get!UNIT_FIELD_RESISTANCES(4),
        values.get!UNIT_FIELD_RESISTANCES(5), values.get!UNIT_FIELD_RESISTANCES(6)));
    gm.say(format!"Damage (min/max): %f/%f"(values.get!UNIT_FIELD_MINDAMAGE,
        values.get!UNIT_FIELD_MAXDAMAGE));
    gm.self.colorSystemMessage(ChatColor.red, format!"Entry ID: %d"(values.get!OBJECT_FIELD_ENTRY));
    gm.self.colorSystemMessage(ChatColor.red, format!"SQL Entry ID: %d"(counterOf(creature.guid)));
    const bytes = values.get!UNIT_FIELD_BYTES_0;
    gm.say(format!"UNIT_FIELD_BYTES_0 are %s %s %s %s"(bytes & 0xFF, bytes >> 8 & 0xFF, bytes >> 16 & 0xFF,
        bytes >> 24));
    return Result.done;
}


/// `.setstanding` and `.getstanding` on the selected player, and `.resetreputation`.
unittest
{
    import std.algorithm.searching : canFind;
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : factionFormat;
    import dmangos.world.gm.commands : ChatColor;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes;
    import dmangos.world.session.packets : ClientGuid;
    import dmangos.world.character.player : Player;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto row = new uint[factionFormat.length];
    row[0] = 72;
    row[1] = 3;
    context.client.factions = typeof(context.client.factions).parse(buildDbc(factionFormat, [row]), "Faction.dbc");
    auto gm = loggedIn(context, db, 7, "Varian", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.administrator);
    auto anduin = loggedIn(context, db, 8, "Anduin", Position(-8948, -132, 83.53f));
    gm.read();
    anduin.read();
    gm.write(Opcode.CMSG_SET_SELECTION, ClientGuid(anduin.session.state.guid));
    const me = cast(Player) anduin.session.state;

    gm.say(".character setstanding 72 1000");
    assert(systemMessages(gm.read()) == [ChatColor.sky ~ "Setting standing of 72 to 1000 on Anduin.|r"]);
    assert(me.reputation.standingWith(72) == 1000);
    assert(systemMessages(anduin.read()).canFind(ChatColor.green ~ "Varian set your standing of faction 72 to 1000.|r"));
    gm.say(".character getstanding 72");
    assert(systemMessages(gm.read()) == [ChatColor.green ~ "Reputation for faction 72:|r", "Base Standing: 0",
        ChatColor.sky ~ "Standing: 1000|r"]);
    gm.say(".character resetreputation");
    assert(systemMessages(gm.read()) == [ChatColor.green ~ "Done. Relog for changes to take effect.|r"]);
    assert(me.reputation.standingWith(72) == 0);
}

/// `.admin castall` casts a spell on every player (but not a learning one); `.removesickness` takes resurrection sickness off.
unittest
{
    import std.algorithm.searching : canFind;
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.world.spells.auras : AuraType, makeAura;
    import dmangos.world.gm.commands : ChatColor;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes;
    import dmangos.world.session.packets : ClientGuid;
    import dmangos.world.character.player : Player;
    import dmangos.world.character.playercreate : NewCharacter;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    enum uint blessing = 95900, teach = 95901, sickness = 15007;
    context.worldData.spells.byId[blessing] = testSpell(blessing, 6, 1, 5);
    context.worldData.spells.edit(blessing).casting.applyAuraName[0] = AuraType.modStat;
    context.worldData.spells.byId[teach] = testSpell(teach, 36, 1, 0);
    context.worldData.spells.byId[sickness] = testSpell(sickness, 6, 1, -75);
    context.worldData.spells.edit(sickness).casting.applyAuraName[0] = AuraType.modStat;
    auto gm = loggedIn(context, db, 7, "Varian", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.administrator);
    auto anduin = loggedIn(context, db, 8, "Anduin", Position(-8948, -132, 83.53f));
    gm.read();
    anduin.read();
    auto victim = cast(Player) anduin.session.state;

    gm.say(".admin castall 7");
    assert(systemMessages(gm.read()) == [ChatColor.softRed ~ "No spellid specified.|r"], "one figure is too short");
    gm.say(".admin castall 95999");
    assert(systemMessages(gm.read()) == [ChatColor.softRed ~ "Invalid spell specified.|r"]);
    gm.say(".admin castall 95901");
    assert(systemMessages(gm.read()) == [ChatColor.softRed ~ "Learn spell specified.|r"]);
    gm.say(".admin castall 95900");
    assert(systemMessages(gm.read()).canFind(ChatColor.sky ~ "Casted spell 95900 on all players!|r"));
    assert(victim.auras.find(blessing) !is null && (cast(Player) gm.session.state).auras.find(blessing) !is null);

    // No weapon: unarmed (162), from 1 a step.
    gm.write(Opcode.CMSG_SET_SELECTION, ClientGuid(victim.guid));
    const unarmed = victim.skillValue(162);
    gm.say(".character increaseweaponskill 2");
    assert(systemMessages(gm.read())[0] == ChatColor.sky ~ "Modifying skill line 162. Advancing 2 times.|r");
    assert(unarmed[1] == 0 ? victim.skillValue(162)[0] == 1
        : victim.skillValue(162)[0] == (unarmed[0] + 2 < unarmed[1] ? unarmed[0] + 2 : unarmed[1]));

    // `.character getskillinfo`: the bonus is what the auras add, both halves of the skill's third field.
    {
        import std.format : format;
        import dmangos.world.objects.updatefields : PLAYER_SKILL_INFO_1_1;

        victim.values.setSlot(PLAYER_SKILL_INFO_1_1 + 3 * cast(uint) victim.skillSlot(162) + 2, 3u | 2u << 16);
        const skill = victim.skillValue(162);
        gm.say(".character getskillinfo");
        assert(systemMessages(gm.read()).canFind!(m => m.canFind(format!"Value: %u, MaxValue: %u. (+ 5 bonus)"(
            skill[0], skill[1]))));
    }

    // `.character resetspells` and `resetskills`: what was learned since creation goes.
    {
        gm.write(Opcode.CMSG_SET_SELECTION, ClientGuid(victim.guid));
        gm.say(".character learn 95900");
        gm.say(".character learnskill 164 1 75"); // blacksmithing
        gm.read();
        anduin.read();
        assert(victim.knowsSpell(blessing) && victim.skillValue(164)[1] == 75);
        gm.say(".character resetspells");
        assert(systemMessages(gm.read()) == [ChatColor.green ~ "Reset spells of Anduin to level 1.|r"]);
        assert(systemMessages(anduin.read()).canFind(ChatColor.sky ~ "Varian reset all your spells to starting values.|r"));
        assert(!victim.knowsSpell(blessing));
        {
            NewCharacter fresh;
            assert(startingAbilities(anduin.session.character, fresh) && fresh.spells.length);
            foreach (s; fresh.spells)
                if (s.active && !s.disabled)
                    assert(victim.knowsSpell(s.spell), "a new character's spells");
        }
        gm.say(".character resetskills");
        assert(systemMessages(gm.read()) == [ChatColor.sky ~ "Reset skills to default.|r"]);
        assert(victim.skillValue(164)[1] == 0 && victim.skillList().length > 0);
    }

    // `.fixscale` on the innkeeper.
    {
        import dmangos.world.creatures.creature : Creature;
        import dmangos.world.objects : HighGuid, makeGuid;
        import dmangos.world.objects.updatefields : OBJECT_FIELD_SCALE_X;

        auto keeper = cast(Creature) context.map(0).findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
        gm.write(Opcode.CMSG_SET_SELECTION, ClientGuid(keeper.guid));
        gm.say(".fixscale 0.05");
        assert(systemMessages(gm.read()).length > 0, "too small: the help");
        gm.say(".fixscale 2");
        gm.read();
        assert(keeper.values.get!OBJECT_FIELD_SCALE_X == 2.0f && db.creatureScales[creatureInnkeeper] == 2.0f);
        assert(context.worldData.creatureTemplates[creatureInnkeeper].scale == 2.0f);
    }

    anduin.session.character.auras.add(makeAura((sickness in context.worldData.spells.byId), victim.guid, 1, 600_000, false, [-75, 0, 0]));
    assert(victim.auras.find(sickness) !is null);
    gm.write(Opcode.CMSG_SET_SELECTION, ClientGuid(victim.guid));
    gm.say(".removesickness");
    assert(systemMessages(gm.read()) == [ChatColor.sky ~ "Removed resurrection sickness.|r"]);
    assert(victim.auras.find(sickness) is null);
}

// `.guild create`, `members` and `disband` on the GM itself (nothing selected), in ArcEmu's words.
unittest
{
    import dmangos.world.gm.commands : ChatColor;
    import dmangos.world.tests.testclient;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto gm = loggedIn(context, db, 7, "Jaina", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.gameMaster);
    gm.read();
    gm.say(".guild create Kirin Tor");
    assert(systemMessages(gm.read()).canFind(ChatColor.green ~ "Guild created|r"));
    auto g = context.guilds.named("Kirin Tor");
    assert(g !is null && g.leader == 7);
    gm.say(".guild create Kirin Tor");
    assert(systemMessages(gm.read()).canFind!(m => m.canFind("is already in a guild.")));
    gm.say(".guild rename Kirin Tor");
    {
        const told = systemMessages(gm.read());
        assert(told[$ - 1] == ChatColor.softRed ~ "Guild name Kirin Tor is already taken.|r"
            && !told.canFind!(m => m.canFind(".guild rename")), "a taken name gets its own message, not the usage too");
    }
    gm.say(".guild members");
    const members = systemMessages(gm.read());
    assert(members.canFind(ChatColor.green ~ "Now showing guild members for Kirin Tor|r"));
    assert(members.canFind!(m => m.canFind("Jaina (Rank: ")));
    gm.say(".guild disband");
    assert(systemMessages(gm.read()).canFind(ChatColor.green ~ "Disbanded Guild: Kirin Tor|r"));
    assert(context.guilds.named("Kirin Tor") is null);
    gm.say(".guild create Dal4ran");
    assert(systemMessages(gm.read()).canFind!(m => m.canFind("Error, name can only contain chars A-Z and a-z.")));
}

/// Support cannot ban or unban characters; nobody bans an account of their own staff rank or higher.
unittest
{
    import dmangos.auth.accounts : BanState;
    import dmangos.world.gm.commands : ChatColor;
    import dmangos.world.tests.testclient;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto support = loggedIn(context, db, 6, "Tirion", Position(0, 0, 0), AccountLevel.moderator);
    auto gm = loggedIn(context, db, 7, "Jaina", Position(0, 0, 0), AccountLevel.gameMaster);
    auto admin = loggedIn(context, db, 8, "Varian", Position(0, 0, 0), AccountLevel.administrator);
    auto peer = loggedIn(context, db, 9, "Thrall", Position(0, 0, 0), AccountLevel.gameMaster);
    auto player = loggedIn(context, db, 10, "Anduin", Position(0, 0, 0));
    foreach (c; [&support, &gm, &admin, &peer, &player])
        c.read();
    BanState banOf(string account) { return context.accounts.findAccount(account).get.ban; }
    support.say(".ban character Anduin 1d spam");
    assert(systemMessages(support.read()) == [ChatColor.softRed ~ "Command unavailable. Try .commands.|r"]);
    support.say(".unban character Anduin");
    assert(systemMessages(support.read()) == [ChatColor.softRed ~ "Command unavailable. Try .commands.|r"]);
    assert(banOf("ANDUIN") == BanState.none);

    foreach (target; ["Varian", "Thrall"])
    {
        gm.say(".ban character " ~ target ~ " 1d spam");
        assert(systemMessages(gm.read()).canFind!(m => m.canFind("You cannot ban " ~ target
            ~ ", as they are a staff member of your rank or higher.")));
    }
    gm.say(".ban account VARIAN 1d spam");
    assert(systemMessages(gm.read()).canFind!(m => m.canFind(
        "You cannot ban VARIAN, as they are a staff member of your rank or higher.")));
    assert(banOf("VARIAN") == BanState.none && banOf("THRALL") == BanState.none);

    gm.say(".ban character Anduin 1d spam");
    gm.read();
    assert(banOf("ANDUIN") == BanState.suspended);
    gm.say(".unban character Anduin");
    assert(systemMessages(gm.read()) == [ChatColor.softRed ~ "Command unavailable. Try .commands.|r"]);
    admin.say(".unban character Anduin");
    admin.read();
    assert(banOf("ANDUIN") == BanState.none);
}

// -----------------------------------------------------------------------
// 2.4.3's titles and combat ratings
// -----------------------------------------------------------------------

/// The title `text` names (`CharTitles.dbc`: its id, or a part of its name); null after saying none does.
private const(imported!"dmangos.world.data.clientdata".CharTitlesEntry)* titleNamed(Character gm, string text)
{
    import std.conv : ConvException, to;

    try
        if (auto title = gm.env.clientData.charTitles.lookup(text.to!uint))
            return title;
    catch (ConvException)
    {
        const wanted = text.toLower;
        foreach (ref title; gm.env.clientData.charTitles.rows)
            if (title.name[0].toLower.canFind(wanted))
                return &title;
    }
    gm.redSystemMessage(format!"No title %s. Use .lookup title to find one."(text));
    return null;
}

/// A title as its owner `name` shows it ("Private %s": "Private Anduin").
private string titled(const(imported!"dmangos.world.data.clientdata".CharTitlesEntry)* title, string name)
{
    import std.array : replace;

    return title.name[0].replace("%s", name);
}

/// `.character settitle <title>` (2.4.3): the selected player knows the title (id or name), and shows it.
Result handleSetTitleCommand(GmCall gm, Rest text)
{
    auto target = gm.self.selectedCharacter(true);
    if (target is null || text.length == 0)
        return (text.length != 0) ? Result.done : Result.syntax;
    auto title = gm.self.titleNamed(text);
    if (title is null)
        return Result.done;
    target.honor.learnTitle(title.bitIndex);
    target.honor.showTitle(title.bitIndex);
    gm.ok(format!"%s is %s now."(target.state.name, title.titled(target.state.name)));
    if (target !is gm.self)
    {
        target.blueSystemMessage(format!"%s gave you the title %s."(gm.self.state.name,
            title.titled(target.state.name)));
        gm.log(format!"gave title %s to %s"(title.id, target.state.name));
    }
    return Result.done;
}

/// `.character removetitle <title>` (2.4.3): the selected player no longer knows the title.
Result handleRemoveTitleCommand(GmCall gm, Rest text)
{
    auto target = gm.self.selectedCharacter(true);
    if (target is null || text.length == 0)
        return (text.length != 0) ? Result.done : Result.syntax;
    auto title = gm.self.titleNamed(text);
    if (title is null)
        return Result.done;
    if (!target.honor.forgetTitle(title.bitIndex))
    {
        gm.fail(format!"%s does not have that title."(target.state.name));
        return Result.done;
    }
    gm.ok(format!"Removed the title %s from %s."(title.titled(target.state.name),
        target.state.name));
    if (target !is gm.self)
        gm.log(format!"removed title %s from %s"(title.id, target.state.name));
    return Result.done;
}

/// `.character titles` (2.4.3): the titles the selected player knows, the one shown marked.
Result handleShowTitlesCommand(GmCall gm)
{
    auto target = gm.self.selectedCharacter(true);
    if (target is null)
        return Result.done;
    const known = target.honor.knownTitles, shown = target.honor.chosenTitle;
    gm.ok(format!"Titles of %s"(target.state.name));
    bool any;
    foreach (ref title; gm.clientData.charTitles.rows)
        if (title.bitIndex && title.bitIndex < 64 && (known & (1UL << title.bitIndex)))
        {
            any = true;
            gm.info(format!"%s: %s%s"(title.id, (&title).titled(target.state.name),
                title.bitIndex == shown ? "  " ~ colored(ChatColor.green, "(shown)") : ""));
        }
    if (!any)
        gm.say("None.");
    return Result.done;
}

/// `.debug setallratings <rating>` (2.4.3): added to every combat rating of the selected player (0: none).
Result handleSetAllRatingsCommand(GmCall gm, int rating)
{
    auto target = gm.self.selectedCharacter(true);
    if (target is null)
        return Result.done;
    target.state.gmRatingBonus = rating;
    target.state.refreshEquipmentStats(gm.self.env.worldData);
    target.flushPlayerChanges();
    gm.ok(format!"Every combat rating of %s is %s%s by its own."(target.state.name,
        rating >= 0 ? "+" : "", rating));
    if (target !is gm.self)
        gm.log(format!"set every combat rating of %s to +%s"(target.state.name, rating));
    return Result.done;
}

/// `.tune show [key-start]`: the scripts' tunable numbers (docs/SCRIPTING.md, "Tunable numbers"), those whose key
/// begins so: the value in force, the default where changed, where the default comes from.
Result handleTuneShowCommand(GmCall gm, Rest start = Rest.init)
{
    import dmangos.scripting.tunables : currentTunables, declaredTunables;
    import std.algorithm.searching : startsWith;

    const now = currentTunables();
    size_t shown;
    foreach (ref f; declaredTunables())
        if (f.key.startsWith(start.text))
        {
            const changed = f.key in now;
            gm.say(format!"%s = %s%s%s"(f.key, changed ? *changed : f.defaultValue,
                changed ? " (default " ~ f.defaultValue ~ ")" : "", f.source.length ? "; " ~ f.source : ""));
            ++shown;
        }
    if (!shown)
        gm.fail("No script declares a number whose key begins so.");
    return Result.done;
}

/// `.tune set <key> <value>`: a number changed on this server until the next reload; not saved (a lasting change is
/// a row of `script_tunable`, in sql/world/fixes/).
Result handleTuneSetCommand(GmCall gm, string key, Rest value)
{
    import dmangos.scripting.tunables : applyTunables, currentTunables;

    auto rows = currentTunables();
    rows[key] = value.text;
    const problems = applyTunables(rows);
    if (problems.length)
    {
        foreach (problem; problems)
            gm.fail(problem);
        return Result.done;
    }
    gm.say(format!"%s = %s until the next reload."(key, value.text));
    gm.log(format!"tuned %s to %s"(key, value.text));
    return Result.done;
}

/// `.tune reload`: the numbers read again from `script_tunable`, here and (in a cluster) on every node.
Result handleTuneReloadCommand(GmCall gm, WorldDatabase database)
{
    import dmangos.scripting.tunables : applyTunables, currentTunables;
    import dmangos.world.data.worldcatalog : WorldCatalog, WorldCatalogKey;

    foreach (problem; applyTunables(database.loadScriptTunables()))
        gm.fail(problem);
    if (gm.self.env.settings.cluster.nodeId)
        database.markWorldCatalogReload(WorldCatalogKey(WorldCatalog.tunables, 0));
    gm.say(format!"%u changed numbers in force."(currentTunables().length));
    gm.log("reloaded script_tunable");
    return Result.done;
}
