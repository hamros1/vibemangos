/**
 * Account administration, server operations, and shared character management.
 *
 * Each command's action is a function here taking first the player who typed it (`gm`); the catalog
 * (`dmangos.world.gm.commandtable`) names it and `dmangos.world.gm.commands` calls it.
 */
module dmangos.world.gm.admin;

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
bool handleAddPetSpellCommand(Character gm, uint spell)
{
    return gm.petSpellCommand(spell, true);
}

/// `.pet removespell <spell>`: the selected player's pet forgets a spell.
bool handleRemovePetSpellCommand(Character gm, uint spell)
{
    return gm.petSpellCommand(spell, false);
}

/// The selected player's pet learns (`teach`) or forgets a spell.
bool petSpellCommand(Character gm, uint spell, bool teach)
{
    auto target = gm.selectedCharacter(false);
    if (target is null)
        return false;
    if (target.pets.ownPet is null)
    {
        gm.redSystemMessage(format!"%s has no pet."(target.player.data.name));
        return true;
    }
    if (gm.env.worldData.spells.spell(spell) is null)
    {
        gm.redSystemMessage(format!"Unknown spell ID %s."(spell));
        return true;
    }
    target.pets.learnsSpell(spell, teach);
    gm.greenSystemMessage(format!"%s's pet %s spell %s."(target.player.data.name, teach ? "learned" : "forgot",
        spell));
    return true;
}

/// `.pet renamepet <name>`: the player's own pet is renamed.
bool handleRenamePetCommand(Character gm, Rest name = Rest.init)
{
    if (gm.pets.ownPet is null)
    {
        gm.redSystemMessage("You have no pet.");
        return true;
    }
    if (name.length < 1)
    {
        gm.redSystemMessage("You must specify a name.");
        return true;
    }
    gm.greenSystemMessage(format!"Renamed your pet to %s."(name.text));
    gm.pets.renameTo(name.text);
    return true;
}

/// `.modify level <level>`: the selected player's level.
bool handleModifyLevelCommand(Character gm, uint level = 0)
{
    auto target = gm.selectedCharacter(true);
    if (target is null)
        return true;
    if (level == 0 || level > gm.env.settings.maxPlayerLevel)
    {
        gm.redSystemMessage("Enter a level within the server’s level range.");
        return true;
    }
    gm.blueSystemMessage(format!"Setting the level of %s to %u."(target.player.data.name, level));
    target.greenSystemMessage(format!"%s set your level to %u."(gm.player.data.name, level));
    gm.gmLog(format!"used modify level on %s, level %u"(target.player.data.name, level));
    target.gmActions.applyLevel(level);
    return true;
}

/// `.modify gender [0|1]`: the selected player's gender, and its model with it; toggled if none is given.
bool handleGenderChangeCommand(Character gm, Nullable!int requested)
{
    auto found = gm.players.onlinePlayer(gm.player.values.get!UNIT_FIELD_TARGET);
    if (found is null)
    {
        gm.redSystemMessage("Select a player first.");
        return true;
    }
    auto target = gm.grouping.sessionOf(found);
    auto character = target.player;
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
    gm.greenSystemMessage(format!"Set %s's gender to %s(%u)."(character.data.name, gender ? "Female" : "Male",
        gender));
    return true;
}

/// `.scourge [status|start|stop]`: the Scourge Invasion's state, or it started or stopped.
bool handleScourgeCommand(Character gm, string action = "status")
{
    import dmangos.world.events.scourge : InvasionHost, InvasionControl;

    switch (action)
    {
    case "status":
        gm.systemMessage(format!"Scourge Invasion %s. Zones defended: %s."(
            gm.invasionHere.invasion.running ? "active" : "inactive", gm.invasionHere.invasion.victories));
        return true;
    case "start", "stop":
        gm.services.call!(InvasionHost.control)(InvasionControl(action == "start"));
        return true;
    default:
        return false;
    }
}

/// `.worldport <map> <x> <y> <z>`: a teleport to coordinates inside the map grid.
bool handleWorldPortCommand(Character gm, uint mapId, float x, float y, float z)
{
    import std.math : fabs;

    enum float gridEdge = 17_066.666f;
    if (fabs(x) >= gridEdge || fabs(y) >= gridEdge)
        return false;
    gm.travel.commandTeleport(mapId, Position(x, y, z, 0));
    return true;
}

/// `.levelup [levels]`: the selected player (or the GM) up some levels, at most to the server's cap.
bool handleLevelUpCommand(Character gm, int levels = 1)
{
    if (levels <= 0)
        return false;
    auto target = gm.selectedCharacter(true);
    if (target is null)
        target = gm;
    gm.gmLog(format!"used level up command on %s, with %u levels"(target.player.data.name, levels));
    const level = min(levels + target.player.data.level, gm.env.settings.maxPlayerLevel);
    target.gmActions.applyLevel(level);
    target.greenSystemMessage(format!"You have been leveled up to Level %d"(level));
    return true;
}

/// A played time as "[d days, h hours, m minutes, s seconds]".
string playedText(uint seconds)
{
    return format!"[%d days, %d hours, %d minutes, %d seconds]"(seconds / secondsPerDay, seconds / secondsPerHour % 24,
        seconds / secondsPerMinute % 60, seconds % 60);
}

/// `.playerinfo [name]`: what is known of the named player (on any node), or of the selected one.
bool handlePlayerInfoCommand(Character gm, Rest name = Rest.init)
{
    if (name.length < 2) // a name has two letters at least
    {
        if (auto target = gm.selectedCharacter(true))
            target.asGmTarget.describeTo(gm.asGmTarget.gmSink);
        return true;
    }
    auto found = gm.players.onlinePlayer(name);
    if (found !is null)
        gm.grouping.sessionOf(found).asGmTarget.describeTo(gm.asGmTarget.gmSink);
    else if (!gm.asGmTarget.gmElsewhere(name, GmRemoteOp.playerInfo))
        gm.redSystemMessage(format!"Unable to locate player %s."(name));
    return true;
}

/// `.revive`: the selected player alive, with full health, mana and energy, and unrooted.
bool handleReviveCommand(Character gm)
{
    auto target = gm.selectedCharacter(true);
    if (target is null)
        return true;
    target.gmActions.sendMovementOrder(imported!"dmangos.protocol.movement".MoveOrder.unroot);
    if (target.player.deathState != DeathState.alive)
    {
        target.death.bringBack(1);
        target.death.spawnCorpseBones();
    }
    ref values = target.player.values;
    values.set!UNIT_FIELD_HEALTH(values.get!UNIT_FIELD_MAXHEALTH);
    values.set!UNIT_FIELD_POWER1(values.get!UNIT_FIELD_MAXPOWER1);
    values.set!UNIT_FIELD_POWER4(values.get!UNIT_FIELD_MAXPOWER4);
    target.flushPlayerChanges();
    if (target !is gm)
        gm.gmLog("revived player " ~ target.player.data.name);
    return true;
}

/// The selected player, on this map, or null after "Invalid target.".
Character selectedPlayerUnit(Character gm)
{
    auto target = cast(Character) gm.map.find(gm.player.values.get!UNIT_FIELD_TARGET);
    if (target is null)
        gm.redSystemMessage("Invalid target.");
    return target;
}

/// `.paralyze`: the selected player rooted.
bool handleParalyzeCommand(Character gm)
{
    return gm.rootSelectedPlayer(true);
}

/// `.unparalyze`: the selected player free to move again.
bool handleUnParalyzeCommand(Character gm)
{
    return gm.rootSelectedPlayer(false);
}

/// The selected player rooted (`root`) or unrooted, and told by whom.
bool rootSelectedPlayer(Character gm, bool root)
{
    auto target = gm.selectedPlayerUnit();
    if (target is null)
        return true;
    const done = root ? "rooted" : "unrooted";
    gm.blueSystemMessage(root ? "Rooting target." : "Unrooting target.");
    target.blueSystemMessage(format!"You have been %s by %s."(done, gm.player.data.name));
    gm.gmLog(format!"%s player %s"(done, target.player.data.name));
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
    return connection is null ? null : connection.inWorld;
}

/// `.account mute <account> <duration>`: the account cannot speak until then.
bool handleAccountMuteCommand(Character gm, string name, string duration)
{
    const period = parseDuration(duration);
    if (period <= 0)
        return false;
    const until = gm.env.unixTime + period;
    const found = gm.context.accounts.findAccount(name);
    if (!found.isNull)
        gm.env.worldDatabase.setMuteTime(found.get.id, until);
    const text = dateTimeString(until);
    gm.greenSystemMessage(format!"Account '%s' has been muted until %s. The change will be effective immediately."(
        name, text));
    gm.gmLog(format!"muted account %s until %s"(name, text));
    if (auto session = gm.sessionOfAccountName(name))
    {
        session.account.muteTime = until;
        session.systemMessage(format!("Your voice has been muted until %s by a GM. Until this time, you will not "
            ~ "be able to speak in any form.")(text));
    }
    return true;
}

/// `.account unmute <account>`.
bool handleAccountUnmuteCommand(Character gm, string name)
{
    const found = gm.context.accounts.findAccount(name);
    if (!found.isNull)
        gm.env.worldDatabase.setMuteTime(found.get.id, 0);
    gm.greenSystemMessage(format!"Account '%s' has been unmuted."(name));
    gm.gmLog("unmuted account " ~ name);
    if (auto session = gm.sessionOfAccountName(name))
    {
        session.account.muteTime = 0;
        session.systemMessage("Your voice has restored. You may speak again.");
    }
    return true;
}

// -----------------------------------------------------------------------
// Disconnecting
// -----------------------------------------------------------------------

/// Closes a session (an account at its character screen too), saying whose.
void disconnectSession(Character gm, WorldSession connection)
{
    const name = connection.character is null ? "noplayer" : connection.character.data.name;
    gm.asGmTarget.gmSink.system(format!"Disconnecting user with account `%s` IP `%s` Player `%s`."(connection.account.username,
        connection.address, name));
    connection.kick(format!"disconnected by %s"(gm.player.data.name));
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
bool handleKillByPlayerCommand(Character gm, Rest name = Rest.init)
{
    if (name.length < 2)
    {
        gm.redSystemMessage("A player's name is required.");
        return true;
    }
    if (auto found = gm.players.onlinePlayer(name))
        gm.disconnectSession(gm.grouping.sessionOf(found).connection);
    else if (!gm.asGmTarget.gmElsewhere(name, GmRemoteOp.disconnect))
        gm.redSystemMessage(format!"There is nobody online with the name [%s]"(name));
    gm.gmLog("disconnected player " ~ name);
    return true;
}

/// `.kick byaccount <account>`: the account's session closed.
bool handleKillBySessionCommand(Character gm, Rest account = Rest.init)
{
    if (account.length < 2)
    {
        gm.redSystemMessage("A player's name is required.");
        return true;
    }
    gm.disconnectUsersWithAccount(account);
    gm.gmLog("disconnected player with account " ~ account);
    return true;
}

/// `.kick byip <address>`: every session from the address closed.
bool handleKillByIpCommand(Character gm, Rest ip = Rest.init)
{
    if (ip.length < 2)
    {
        gm.redSystemMessage("An IP is required.");
        return true;
    }
    gm.disconnectUsersWithIP(ip);
    gm.gmLog("disconnected players with IP " ~ ip);
    return true;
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
bool handleIpBanCommand(Character gm, string ip, string duration, Rest reason = Rest.init)
{
    const period = parseDuration(duration);
    if (period < 1)
        return false;
    if (!isIPv4Address(ip.findSplitBefore("/")[0]))
    {
        gm.redSystemMessage(format!"Invalid IPv4 address [%s]"(ip));
        return true;
    }
    const expires = ctimeString(gm.env.unixTime + period);
    const range = gm.withPrefixLength(ip);
    gm.greenSystemMessage(format!"Adding [%s] to IP ban table, expires %s.Reason is :%s"(range, expires, reason));
    const address = range[0 .. range.indexOf('/')];
    gm.context.accounts.banIp(range.endsWith("/32") ? address : range, period, gm.player.data.name, reason);
    gm.disconnectUsersWithIP(address);
    gm.gmLog(format!"banned ip address %s, expires %s"(range, expires));
    return true;
}

/// `.ban character <name> <duration> <reason>`: the character's account banned, announced to the world.
bool handleBanCharacterCommand(Character gm, string name, string duration, Rest reason)
{
    const period = parseDuration(duration);
    if (period < 1)
        return false;

    auto online = gm.players.onlinePlayer(name);
    const elsewhere = online is null ? gm.players.remotePlayer(name) : null;
    uint accountId;
    if (online !is null)
    {
        accountId = gm.grouping.sessionOf(online).account.id;
        gm.systemMessage(format!"Banning player '%s' ingame for '%s'."(name, reason));
    }
    else if (elsewhere !is null)
    {
        accountId = elsewhere.entry.account;
        gm.systemMessage(format!"Banning player '%s' ingame for '%s'."(name, reason));
    }
    else
    {
        const owner = gm.env.worldDatabase.characterOwner(gm.env.worldDatabase.characterGuid(normalizedName(name)));
        if (owner.isNull)
        {
            gm.redSystemMessage("Player not found.");
            return true;
        }
        accountId = owner.get.account;
        gm.systemMessage(format!"Banning player '%s' in database for '%s'."(name, reason));
    }
    if (!gm.outranksAccount(accountId))
    {
        gm.redSystemMessage(format!"You cannot ban %s, as they are a staff member of your rank or higher."(name));
        return true;
    }
    gm.context.accounts.banAccount(accountId, period, gm.player.data.name, reason);
    gm.systemMessage(format!"This ban is due to expire on %s."(dateTimeString(gm.env.unixTime + period)));
    if (online !is null)
        gm.grouping.sessionOf(online).asGmTarget.bannedBy(gm.asGmTarget.gmSink, gm.player.data.name);
    else if (elsewhere !is null)
        gm.asGmTarget.gmElsewhere(name, GmRemoteOp.banKick);
    const length = durationString(period);
    gm.gmLog(format!"banned %s, reason %s, for %s"(name, reason, length));
    const message = format!"GM: %s has been banned by %s for %s. Reason: %s"(name, gm.player.data.name, length,
        reason);
    gm.gmActions.sendWorldText(colored(ChatColor.red, message[0 .. min($, 187)]));
    return true;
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
bool handleAccountBannedCommand(Character gm, string name, string duration, Rest reason = Rest.init)
{
    const period = parseDuration(duration);
    if (period < 0)
        return false;
    const found = gm.context.accounts.findAccount(name);
    if (!found.isNull && !gm.outranksAccount(found.get.id))
    {
        gm.redSystemMessage(format!"You cannot ban %s, as they are a staff member of your rank or higher."(name));
        return true;
    }
    if (!found.isNull)
        gm.context.accounts.banAccount(found.get.id, period, gm.player.data.name, reason);
    const until = period ? dateTimeString(gm.env.unixTime + period) : "";
    gm.greenSystemMessage(format!("Account '%s' has been banned %s%s for reason : %s. The change will be effective "
        ~ "immediately.")(name, period ? "until " : "forever", until, reason));
    gm.disconnectUsersWithAccount(name);
    gm.gmLog(format!"banned account %s %s"(name, period ? "until " ~ until : "permanently"));
    return true;
}

/// `.unban ip <address[/bits]>`.
bool handleIpUnbanCommand(Character gm, string ip)
{
    const range = gm.withPrefixLength(ip);
    gm.greenSystemMessage(format!"Deleting [%s] from ip ban table if it exists"(range));
    gm.context.accounts.unbanIp(range.endsWith("/32") ? range[0 .. $ - 3] : range);
    gm.gmLog("unbanned ip address " ~ range);
    return true;
}

/// `.unban character <name>`: the character's account unbanned.
bool handleUnBanCharacterCommand(Character gm, string name)
{
    if (auto online = gm.players.onlinePlayer(name))
        gm.greenSystemMessage(format!"Unbanned player %s ingame."(online.character.data.name));
    else if (const remote = gm.players.remotePlayer(name))
        gm.greenSystemMessage(format!"Unbanned player %s ingame."(remote.entry.name));
    else
        gm.systemMessage(format!"Player %s not found ingame."(name));
    const owner = gm.env.worldDatabase.characterOwner(gm.env.worldDatabase.characterGuid(normalizedName(name)));
    if (!owner.isNull)
        gm.context.accounts.unbanAccount(owner.get.account, gm.player.data.name);
    gm.greenSystemMessage(format!"Unbanned character %s in database."(name));
    gm.gmLog("unbanned " ~ name);
    return true;
}

/// `.unban account <account>`.
bool handleAccountUnbanCommand(Character gm, string name)
{
    const found = gm.context.accounts.findAccount(name);
    if (!found.isNull)
        gm.context.accounts.unbanAccount(found.get.id, gm.player.data.name);
    gm.greenSystemMessage(format!"Account '%s' has been unbanned. This change will be effective immediately."(name));
    gm.gmLog("unbanned account " ~ name);
    return true;
}

// -----------------------------------------------------------------------
// The server
// -----------------------------------------------------------------------

/// `.server setmotd <message>`: the message of the day.
bool handleSetMotdCommand(Character gm, Rest motd = Rest.init)
{
    if (motd.length < 2)
    {
        gm.redSystemMessage("You must specify a message.");
        return true;
    }
    gm.greenSystemMessage("Motd has been set to: " ~ motd);
    gm.context.config.motd = motd;
    gm.gmLog("Set MOTD to " ~ motd);
    return true;
}

/// `.server rehash`: the configuration file read again.
bool handleRehashCommand(Character gm)
{
    import dmangos.world.core.config : loadWorldConfig;

    const message = format!"%s is rehashing config file."(gm.player.data.name);
    gm.gmActions.sendWorldWideScreenText(message);
    gm.gmActions.sendWorldText(message);
    if (gm.context.configPath.length == 0)
        return true;
    try
    {
        // Settings read when the server starts (databases, port, ...) keep their values until a restart.
        gm.context.config = loadWorldConfig(gm.context.configPath);
        info!"configuration %s read again"(gm.context.configPath);
    }
    catch (Exception e)
        error!"cannot read the configuration again: %s"(e.msg);
    return true;
}

/// `.server reloadtable <table>`: a table this server keeps in memory read again (the teleports).
bool handleDbReloadCommand(Character gm, string table)
{
    import dmangos.world.data.worldcatalog : WorldCatalog, WorldCatalogKey;

    gm.context.settleWrites(); // what the GM commands wrote (spawns, vendors, ...) is read back
    if (table.length < 3)
        return false;
    const started = MonoTime.currTime;
    gm.gmActions.sendWorldText(colored(ChatColor.softRed,
        format!"%s started reloading table %s. The server may lag briefly."(gm.player.data.name, table)));
    const reloaded = sicmp(table, "areatrigger_teleport") == 0 || sicmp(table, "game_tele") == 0;
    if (reloaded)
    {
        gm.env.worldData.setTeleports(gm.env.worldDatabase.loadAreaTriggerTeleports(), gm.env.worldDatabase.loadTeleports(),
            gm.env.clientData);
        if (gm.env.settings.cluster.nodeId)
            gm.env.worldDatabase.markWorldCatalogReload(WorldCatalogKey(WorldCatalog.teleports, 0));
        gm.gmActions.sendWorldText(colored(ChatColor.sky, format!"Database reload completed in %u ms."(msecsSince(started))));
    }
    else
        gm.gmActions.sendWorldText(colored(ChatColor.softRed, "Database reload failed."));
    gm.gmLog("reloaded table " ~ table);
    return true;
}

/// Announces a shutdown or restart `delay` seconds away and starts it; the world update counts it down.
void startShutdown(Character gm, uint delay, bool restart)
{
    const what = restart ? "restart" : "shutdown";
    gm.gmActions.sendWorldText(colored(ChatColor.sky, format!"%s scheduled a server %s in %u seconds."(gm.player.data.name, what,
        delay)));
    gm.gmLog(format!"initiated server %s timer %u sec"(what, delay));
    ShutdownTimer timer;
    timer.at = gm.env.now() + delay.seconds;
    timer.restart = restart;
    gm.context.shutdown = timer;
    warning!"'%s' ordered a %s in %s seconds"(gm.player.data.name, what, delay);
}

/// `.server shutdown [seconds]`: by default in the 5 seconds its help promises.
bool handleShutdownCommand(Character gm, uint delay = 5)
{
    gm.startShutdown(delay, false);
    return true;
}

/// `.server restart [seconds]`.
bool handleShutdownRestartCommand(Character gm, uint delay = 5)
{
    gm.startShutdown(delay, true);
    return true;
}

/// `.server cancelshutdown`: the shutdown or restart under way called off.
bool handleCancelShutdownCommand(Character gm)
{
    if (gm.context.shutdown.isNull)
        return false;
    gm.gmActions.sendWorldText(colored(ChatColor.sky, format!"%s cancelled the server %s."(gm.player.data.name,
        gm.context.shutdown.get.restart ? "restart" : "shutdown")));
    gm.context.shutdown.nullify();
    return true;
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
bool handleMassSummonCommand(Character gm)
{
    uint count;
    foreach (other; gm.players.onlinePlayers)
    {
        gm.grouping.sessionOf(other).summonRequest(gm.player.guid, gm.player.data.zone, gm.player.data.map, gm.player.position);
        ++count;
    }
    // Every other node of a cluster asks its own.
    if (gm.asGmTarget.gmEverywhere(GmRemoteOp.massSummon, format!"%u"(gm.player.data.zone)))
        count += cast(uint) gm.context.remotePlayers.all.length;
    gm.gmLog(format!"requested a mass summon of %u players."(count));
    return true;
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
bool handleGlobalPlaySoundCommand(Character gm, uint sound)
{
    if (sound == 0)
        return false;
    gm.gmActions.toEveryone(imported!"dmangos.protocol.worldstate".playSound(sound));
    gm.blueSystemMessage(format!"Broadcasted sound %u to server."(sound));
    gm.gmLog(format!"used play all command soundid %u"(sound));
    return true;
}

// -----------------------------------------------------------------------
// Cheats
// -----------------------------------------------------------------------

/// `.clearcooldowns`: the cooldowns of the selected player's (or the GM's) class spells cleared.
bool handleClearCooldownsCommand(Character gm)
{
    const guid = cast(uint) gm.player.values.get!UNIT_FIELD_TARGET;
    auto target = gm.selectedCharacter(true);
    if (target is null)
    {
        target = gm;
        gm.systemMessage("Targeting yourself.");
    }
    if (target !is gm)
        gm.gmLog("Cleared all cooldowns for player " ~ target.player.data.name);
    // Each class's three skill lines (those of its talent trees), and its name.
    static immutable uint[3][12] treeLines = [[0, 0, 0], [26, 256, 257], [594, 267, 184], [50, 51, 163],
        [253, 38, 39], [56, 78, 613], [0, 0, 0], [373, 374, 375], [6, 8, 237], [355, 354, 593], [0, 0, 0],
        [573, 574, 134]];
    static immutable string[12] classNames = ["", "Warrior", "Paladin", "Hunter", "Rogue", "Priest", "",
        "Shaman", "Mage", "Warlock", "", "Druid"];
    const classId = target.player.data.classId;
    if (classId >= classNames.length || classNames[classId].length == 0)
        return true;
    foreach (line; treeLines[classId])
        target.spells.clearCooldownsOnLine(line, guid);
    gm.blueSystemMessage(format!"Cleared all %s cooldowns."(classNames[classId]));
    return true;
}

/// `.removeauras`: every aura but the passive ones taken off the selected player.
bool handleRemoveAurasCommand(Character gm)
{
    auto target = gm.selectedCharacter(true);
    if (target is null)
        return false;
    gm.blueSystemMessage("Removing all auras...");
    foreach (aura; target.player.auras.list.dup)
        if (!aura.passive)
            target.auras.removeAura(aura);
    if (target !is gm)
        gm.gmLog(format!"Removed all of %s's auras."(target.player.data.name));
    return true;
}

/// `.character resettalents`.
bool handleResetTalentsCommand(Character gm)
{
    auto target = gm.selectedCharacter(true);
    if (target is null)
        return true;
    target.talents.resetTalents();
    gm.greenSystemMessage(format!"Reset talents of %s."(target.player.data.name));
    target.blueSystemMessage(format!"%s reset all your talents."(gm.player.data.name));
    gm.gmLog("reset talents of " ~ target.player.data.name);
    return true;
}

/// `.admin dispelall [1]`: every player here loses its negative auras, and its positive ones too with a number
/// other than 0.
bool handleDispelAllCommand(Character gm, Rest args = Rest.init)
{
    const positive = numberAtStart(args);
    gm.gmLog(format!"used dispelall command, pos %u"(positive));
    // The players of this node (those on another node of a cluster keep theirs).
    foreach (other; gm.players.onlinePlayers)
        gm.grouping.sessionOf(other).auras.dispelAll(positive != 0);
    gm.gmLog("used mass dispel");
    gm.blueSystemMessage("Dispel action done.");
    return true;
}

/// `.character increaseweaponskill [times]`: the skill of the weapon in hand (unarmed with none) advanced.
bool handleIncreaseWeaponSkillCommand(Character gm, uint times = 1)
{
    import dmangos.world.core.defines : equipmentSlotMainhand, equipmentSlotRanged;

    auto target = gm.selectedCharacter(true);
    if (target is null)
        target = gm;
    auto weapon = target.player.inventory.equipped(equipmentSlotMainhand);
    if (weapon is null)
        weapon = target.player.inventory.equipped(equipmentSlotRanged);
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
        gm.redSystemMessage("Unknown skill ID.");
        return true;
    }
    gm.blueSystemMessage(format!"Modifying skill line %d. Advancing %d times."(skill, times));
    gm.gmLog(format!"increased weapon skill (%u) of %s by %u"(skill, target.player.data.name, times));
    const current = target.player.skillValue(skill);
    if (current[1] == 0)
    {
        gm.systemMessage("The player does not know this skill. Adding it now.");
        target.gmActions.applySkill(skill, 1, imported!"dmangos.clientversion".isTbc ? 375 : 300); // (2.4.3's professions reach 375)
    }
    else // up to the maximum
        target.gmActions.applySkill(skill, cast(ushort) min(current[0] + times, current[1]), current[1]);
    return true;
}

/// What a new character of `character`'s race, class and gender starts with, as character creation gives it.
package bool startingAbilities(Character character, out NewCharacter fresh)
{
    import dmangos.world.character.playercreate : CharacterBuilder, CreateRequest;

    auto builder = new CharacterBuilder(character.env.worldData, character.env.clientData,
        character.context.creationSettings, () => 0u);
    const data = &character.player.data;
    CreateRequest request = {name: data.name, race: data.race, classId: data.classId, gender: data.gender};
    return builder.create(0, 0, AccountLevel.player, request, true, fresh);
}

/// `.character resetspells`: the selected player back to the spells a new character of its race and class has.
bool handleResetSpellsCommand(Character gm)
{
    auto target = gm.selectedCharacter(true);
    if (target is null)
        return true;
    NewCharacter fresh;
    if (startingAbilities(target, fresh))
    {
        foreach (spell; target.player.spells.dup)
            if (!fresh.spells.canFind!(known => known.spell == spell))
                target.spellbook.unlearn(spell);
        foreach (known; fresh.spells)
            if (known.active && !known.disabled)
                target.spellbook.learn(known.spell);
    }
    gm.greenSystemMessage(format!"Reset spells of %s to level 1."(target.player.data.name));
    target.blueSystemMessage(format!"%s reset all your spells to starting values."(gm.player.data.name));
    gm.gmLog(format!"reset spells of %s"(target.player.data.name));
    return true;
}

/// `.character resetskills`: the selected player back to a new character's skills, with its level's caps.
bool handleResetSkillsCommand(Character gm)
{
    auto target = gm.selectedCharacter(true);
    if (target is null)
        return true;
    NewCharacter fresh;
    if (!startingAbilities(target, fresh))
        return true;
    foreach (skill; target.player.skillList())
        if (!fresh.skills.canFind!(known => known.skill == skill[0]))
            target.gmActions.applySkill(skill[0], 0, 0);
    foreach (known; fresh.skills)
        target.gmActions.applySkill(known.skill, cast(ushort) known.value, cast(ushort) known.max);
    target.player.updateSkillsForLevel(gm.env.clientData);
    foreach (skill; target.player.skillList())
        target.gmActions.applySkill(skill[0], cast(ushort) skill[1], cast(ushort) skill[2]); // saved with the new caps
    gm.blueSystemMessage("Reset skills to default.");
    gm.gmLog(format!"reset skills of %s to default"(target.player.data.name));
    return true;
}

/// `.fixscale <scale>`: the selected creature's size, and its template's, kept.
bool handleFixScaleCommand(Character gm, float scale = 0)
{
    auto creature = gm.selectedCreature(true);
    if (creature is null)
        return true;
    if (scale < 0.1f)
        return false;
    creature.values.set!OBJECT_FIELD_SCALE_X(scale);
    gm.map.flushObjectChanges(creature);
    const entry = creature.spawn.entry;
    if (auto edited = gm.env.worldData.creatureTemplates.edit(entry))
        edited.scale = scale;
    gm.env.worldDatabase.updateCreatureScale(entry, scale);
    return true;
}

/// `.removesickness`: resurrection sickness taken off the selected player.
bool handleRemoveResurrectionSicknessAuraCommand(Character gm)
{
    enum uint resurrectionSickness = 15007;
    auto target = gm.selectedCharacter(true);
    if (target is null)
        return false;
    gm.blueSystemMessage("Removed resurrection sickness.");
    if (auto aura = target.player.auras.find(resurrectionSickness))
        target.auras.removeAura(aura);
    if (target !is gm)
        gm.gmLog(format!"Removed resurrection sickness from %s"(target.player.data.name));
    return true;
}

/// `.admin castall <spell>`: every player here casts the spell on itself, triggered (not one that teaches).
bool handleCastAllCommand(Character gm, Rest args = Rest.init)
{
    if (args.length < 2)
    {
        gm.redSystemMessage("No spellid specified.");
        return true;
    }
    const spellId = numberAtStart(args);
    const spell = gm.env.worldData.spells.spell(spellId);
    if (spell is null)
    {
        gm.redSystemMessage("Invalid spell specified.");
        return true;
    }
    if (spell.hasEffect(SpellEffect.learnSpell))
    {
        gm.gmLog(format!"used wrong / learnall castall command, spellid %u"(spellId));
        gm.redSystemMessage("Learn spell specified.");
        return true;
    }
    gm.gmLog(format!"used castall command, spellid %u"(spellId));
    foreach (other; gm.players.onlinePlayers)
    {
        auto target = gm.grouping.sessionOf(other);
        if (target.player !is null && !target.transferring)
            target.spells.castTriggeredAt(spellId, target.player.guid);
    }
    gm.blueSystemMessage(format!"Casted spell %u on all players!"(spellId));
    return true;
}

/// `.npc respawn`: the selected corpse gone now, the creature back a second later.
bool handleCreatureRespawnCommand(Character gm)
{
    auto corpse = gm.selectedCreature(false);
    if (corpse is null || corpse.alive || corpse.spawn.guid == 0)
    {
        gm.redSystemMessage("You must select a creature's corpse with a valid CreatureSpawn point.");
        return true;
    }
    const line = format!"Respawning a Creature: `%s` with entry: %u on map: %u sqlid: %u"(corpse.template_.name,
        corpse.spawn.entry, gm.map.id, corpse.spawn.guid);
    gm.blueSystemMessage(line);
    gm.gmLog("Respawned" ~ line["Respawning".length .. $]);
    gm.context.respawnSoon(corpse, gm.map);
    return true;
}

// -----------------------------------------------------------------------
// Whispers to a GM with the tag on
// -----------------------------------------------------------------------

/// `.gm whisperblock`: the GM tag without the <GM> flag; players' whispers get the automatic reply.
bool handleWhisperBlockCommand(Character gm)
{
    if (gm.player.gmTagOn)
        return false;
    gm.player.gmTagOn = true;
    return true;
}

/// The guid and name of the player named `name`, on this node or another; false after "Player not found.".
bool findPlayerAnywhere(Character gm, string name, out ulong guid, out string found)
{
    if (auto online = gm.players.onlinePlayer(name))
    {
        guid = online.character.guid;
        found = online.character.data.name;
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
bool handleAllowWhispersCommand(Character gm, Rest name)
{
    if (name.length < 2)
        return false;
    ulong guid;
    string found;
    if (!gm.findPlayerAnywhere(name, guid, found))
        return true;
    gm.gmSession.allowedWhispers[guid] = true;
    gm.blueSystemMessage(format!"Now accepting whispers from %s."(found));
    return true;
}

/// `.gm blockwhispers <name>`: the player's whispers blocked again.
bool handleBlockWhispersCommand(Character gm, Rest name)
{
    if (name.length < 2)
        return false;
    ulong guid;
    string found;
    if (!gm.findPlayerAnywhere(name, guid, found))
        return true;
    gm.gmSession.allowedWhispers.remove(guid);
    gm.blueSystemMessage(format!"Now blocking whispers from %s."(found));
    return true;
}

// -----------------------------------------------------------------------
// The character group
// -----------------------------------------------------------------------

/// `.character removeitem <item> [count]`: copies of an item taken from the selected player.
bool handleRemoveItemCommand(Character gm, uint itemId, int count = 1)
{
    if (count == 0)
        return false;
    auto target = gm.selectedCharacter(true);
    if (target is null)
        return true;
    if (count > 0)
        target.gmActions.takeItem(itemId, count);
    const item = itemId in gm.env.worldData.items;
    if (item is null)
    {
        gm.redSystemMessage(format!"Cannot remove non valid item id: %u ."(itemId));
        return true;
    }
    gm.gmLog(format!"used remove item %s (id: %u) count %u from %s"(item.details.name, itemId, count,
        target.player.data.name));
    gm.blueSystemMessage(format!"Removing %u copies of item %s (id: %u) from %s's inventory."(count, gm.itemLink(itemId),
        itemId, target.player.data.name));
    target.blueSystemMessage(format!"%s removed %u copies of item %s from your inventory."(gm.player.data.name,
        count, gm.itemLink(itemId)));
    return true;
}

/// `.character additemset <set>`: every item of an item set given to the selected player.
bool handleAddItemSetCommand(Character gm, uint setId = 0)
{
    if (setId == 0)
    {
        gm.redSystemMessage("You must specify a setid.");
        return true;
    }
    auto target = gm.selectedCharacter(true);
    if (target is null)
    {
        gm.redSystemMessage("Unable to select character.");
        return true;
    }
    uint[] entries;
    foreach (entry, ref item; gm.env.worldData.items)
        if (item.details.itemSet == setId)
            entries ~= entry;
    if (entries.length == 0)
    {
        gm.redSystemMessage("Invalid item set.");
        return true;
    }
    entries.sort();
    gm.blueSystemMessage(format!"Searching item set %u..."(setId));
    const started = MonoTime.currTime;
    gm.gmLog(format!"used add item set command, set %u, target %s"(setId, target.player.data.name));
    foreach (entry; entries)
        if (target.gmActions.giveItem(entry, 1) == 0)
        {
            gm.sendNotification("No free slots left!");
            return true;
        }
    gm.greenSystemMessage(format!"Added set to inventory complete. Time: %u ms"(msecsSince(started)));
    return true;
}

/// `.character advanceallskills <amount>`: each of the selected player's skills up, to at most its maximum.
bool handleAdvanceAllSkillsCommand(Character gm, uint amount = 0)
{
    if (amount == 0)
    {
        gm.redSystemMessage("An amount to increment is required.");
        return true;
    }
    auto target = gm.selectedCharacter(true);
    if (target is null)
        return true;
    foreach (skill; target.player.skillList)
        target.gmActions.applySkill(skill[0], cast(ushort) min(skill[1] + amount, skill[2]), cast(ushort) skill[2]);
    target.greenSystemMessage(format!"Advanced all your skill lines by %u points."(amount));
    gm.gmLog(format!"advanced all skills by %u on %s"(amount, target.player.data.name));
    return true;
}

/// `.character showitems`: the selected player's items, each as a link with its count.
bool handleShowItemsCommand(Character gm)
{
    auto target = gm.selectedCharacter(true);
    if (target is null)
        return true;
    foreach (item; target.player.inventory.all())
        gm.systemMessage(format!"Item %u %s Count %u Slot %u ContainerSlots %u"(item.entry, gm.itemLink(item.entry),
            cast(ubyte) target.player.inventory.count(item.entry), item.slot, item.proto.containerSlots));
    gm.gmLog(format!"used show items command on %s,"(target.player.data.name));
    return true;
}

/// `.character showskills`: the selected player's skills with their values.
bool handleShowSkillsCommand(Character gm)
{
    auto target = gm.selectedCharacter(true);
    if (target is null)
        return true;
    foreach (skill; target.player.skillList)
        gm.systemMessage(format!"Skill %u %s %u/%u"(skill[0], gm.skillName(skill[0]), skill[1], skill[2]));
    gm.gmLog(format!"used show skills command on %s,"(target.player.data.name));
    return true;
}

/// `.npc npcfollow`: the selected creature follows this player.
bool handleNpcFollowCommand(Character gm)
{
    import std.math : PI;

    auto creature = gm.selectedCreature(true);
    if (creature is null)
        return true;
    creature.ai.hostFollow(EntityRef(gm.player.guid), 2.0f, PI / 2);
    gm.gmLog(format!"used npc follow command on %s, sqlid %u"(creature.template_.name, creature.spawn.guid));
    return true;
}

/// `.npc nullfollow`: the selected creature follows nobody; it moves as before.
bool handleNullFollowCommand(Character gm)
{
    auto creature = gm.selectedCreature(true);
    if (creature is null)
        return true;
    creature.ai.hostFollow(EntityRef.init, 0, 0);
    gm.gmLog(format!"cancelled npc follow command on %s, sqlid %u"(creature.template_.name, creature.spawn.guid));
    return true;
}

/**
 * `.character forcerename <name>`: the character must take a new name at its next login (the `at_login`
 * rename flag); its old name is reserved (in memory: the world database keeps `reserved_name`, which the
 * server does not write).
 */
bool handleForceRenameCommand(Character gm, string name)
{
    import dmangos.world.character.charenum : AtLoginFlags;
    import dmangos.world.data.worlddata : toLowerName;

    if (name.length > 100)
        return false;
    const guid = gm.env.worldDatabase.characterGuid(normalizedName(name));
    if (guid == 0)
    {
        gm.redSystemMessage("Player with that name not found.");
        return true;
    }
    auto online = gm.players.onlinePlayer(guid);
    const realName = online !is null ? online.character.data.name : normalizedName(name);
    if (online !is null)
    {
        auto target = gm.grouping.sessionOf(online);
        target.player.data.atLogin |= AtLoginFlags.rename;
        target.gmActions.savePlayer();
        target.blueSystemMessage(format!"%s forced your character to be renamed next logon."(gm.player.data.name));
    }
    else
        gm.env.worldDatabase.addAtLoginFlags(guid, AtLoginFlags.rename);
    gm.env.worldData.reservedNames[toLowerName(realName)] = true;
    gm.greenSystemMessage(format!"Forcing %s to rename his character next logon."(name));
    gm.gmLog(format!"forced %s to rename their character (%u)"(realName, guid));
    return true;
}

/// `.character rename <name> <new name>`: the character renamed now, wherever it is.
bool handleRenameCommand(Character gm, string oldName, string wanted)
{
    import dmangos.world.core.names : checkPlayerName, CharNameResult;

    const config = gm.env.settings;
    if (checkPlayerName(wanted, config.minPlayerName, config.strictPlayerNames, config.realmZone)
        != CharNameResult.CHAR_NAME_SUCCESS)
    {
        gm.redSystemMessage("Enter a valid character name.");
        return true;
    }
    const guid = gm.env.worldDatabase.characterGuid(normalizedName(oldName));
    if (guid == 0)
    {
        gm.redSystemMessage("Player not found with this name.");
        return true;
    }
    const newName = normalizedName(wanted);
    if (gm.env.worldDatabase.nameTaken(newName) || !gm.env.worldDatabase.claimName(newName, guid))
    {
        gm.redSystemMessage("Player found with this name in use already.");
        return true;
    }
    gm.env.worldDatabase.renameCharacter(guid, newName);
    if (auto online = gm.players.onlinePlayer(oldName))
        gm.grouping.sessionOf(online).asGmTarget.renamedBy(gm.asGmTarget.gmSink, gm.player.data.name, newName);
    else
        gm.asGmTarget.gmElsewhere(oldName, GmRemoteOp.rename, newName);
    gm.greenSystemMessage(format!"Changed name of '%s' to '%s'."(oldName, wanted));
    gm.gmLog(format!"renamed character %s (GUID: %u) to %s"(oldName, guid, wanted));
    return true;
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
bool handleCreatureSpawnCommand(Character gm, uint entry = 0)
{
    if (entry == 0)
        return false;
    const creatureTemplate = entry in gm.env.worldData.creatureTemplates;
    if (creatureTemplate is null)
    {
        gm.redSystemMessage("Invalid entry id.");
        return true;
    }
    const at = gm.player.position;
    if (gm.context.spawnEditor.spawnCreatureAt(gm.map, entry, at) is null)
    {
        gm.redSystemMessage("Could not spawn the creature.");
        return true;
    }
    gm.blueSystemMessage(format!"Spawned a creature `%s` with entry %u at %f %f %f on map %u"(creatureTemplate.name,
        entry, at.x, at.y, at.z, gm.player.data.map));
    gm.gmLog(format!"spawned a %s at %u %f %f %f"(creatureTemplate.name, gm.player.data.map, at.x, at.y, at.z));
    return true;
}

/// `.character getstanding <faction>`: the selected player's base and current standing with a faction.
bool handleGetStandingCommand(Character gm, uint faction = 0)
{
    auto target = gm.selectedCharacter(true);
    if (target is null)
        return true;
    const factionEntry = gm.env.clientData.factions.lookup(faction);
    const reputation = target.player.reputation;
    const standing = reputation is null ? 0 : reputation.standingWith(faction);
    const base = reputation is null || factionEntry is null ? 0 : reputation.baseOf(factionEntry);
    gm.greenSystemMessage(format!"Reputation for faction %u:"(faction));
    gm.systemMessage(format!"Base Standing: %d"(base));
    gm.blueSystemMessage(format!"Standing: %d"(standing));
    return true;
}

/// `.character setstanding <faction> <standing>`: to that value, its neighbouring factions untouched.
bool handleSetStandingCommand(Character gm, uint faction, int standing)
{
    auto target = gm.selectedCharacter(true);
    if (target is null)
        return true;
    gm.blueSystemMessage(format!"Setting standing of %u to %d on %s."(faction, standing, target.player.data.name));
    if (target.player.reputation !is null)
        target.reputations.modifyReputation(faction, standing - target.player.reputation.standingWith(faction), true);
    target.flushPlayerChanges();
    target.greenSystemMessage(format!"%s set your standing of faction %u to %d."(gm.player.data.name, faction,
        standing));
    gm.gmLog(format!"set standing of faction %u to %u for %s"(faction, standing, target.player.data.name));
    return true;
}

/// `.lookup faction <text>`.
bool handleLookupFactionCommand(Character gm, Rest search)
{
    return gm.lookupNamed(search, "faction", false, (text) {
        LookupResult[] found;
        foreach (id; 0 .. gm.env.clientData.factions.idLimit)
            if (const faction = gm.env.clientData.factions.lookup(id))
                if (faction.name[0].toLower.canFind(text))
                    found ~= LookupResult(faction.id, faction.name[0]);
        return found;
    });
}

/// `.lookup item <text>`.
bool handleLookupItemCommand(Character gm, Rest search)
{
    return gm.lookupNamed(search, "item", true, (text) {
        LookupResult[] found;
        foreach (entry, ref item; gm.env.worldData.items)
            if (item.details.name.toLower.canFind(text))
                found ~= LookupResult(entry, item.details.name);
        found.sort!((a, b) => a.id < b.id);
        return found;
    });
}

/// `.lookup area <text>`: zones and areas by name (each with its map).
bool handleLookupAreaCommand(Character gm, Rest search)
{
    return gm.lookupNamed(search, "area", false, (text) {
        LookupResult[] found;
        foreach (ref area; gm.env.clientData.areas.rows)
            if (area.name[0].toLower.canFind(text))
                found ~= LookupResult(area.id, format!"%s (map %s%s)"(area.name[0], area.mapId,
                    area.zone ? format!", in zone %s"(area.zone) : ""));
        found.sort!((a, b) => a.id < b.id);
        return found;
    });
}

/// `.lookup map <text>`: maps by name.
bool handleLookupMapCommand(Character gm, Rest search)
{
    return gm.lookupNamed(search, "map", false, (text) {
        LookupResult[] found;
        foreach (ref map; gm.env.clientData.maps.rows)
            if (map.name[0].toLower.canFind(text))
                found ~= LookupResult(map.mapId, map.name[0]);
        found.sort!((a, b) => a.id < b.id);
        return found;
    });
}

/// `.lookup taxinode <text>`: flight nodes by name (`.go taxinode` goes there).
bool handleLookupTaxiNodeCommand(Character gm, Rest search)
{
    return gm.lookupNamed(search, "flight node", false, (text) {
        LookupResult[] found;
        foreach (ref node; gm.env.clientData.taxiNodes.rows)
            if (node.name[0].toLower.canFind(text))
                found ~= LookupResult(node.id, format!"%s (map %s)"(node.name[0], node.mapId));
        found.sort!((a, b) => a.id < b.id);
        return found;
    });
}

/// `.lookup title <text>` (2.4.3).
bool handleLookupTitleCommand(Character gm, Rest search)
{
    return gm.lookupNamed(search, "title", false, (text) {
        LookupResult[] found;
        foreach (ref title; gm.env.clientData.charTitles.rows)
            if (title.name[0].toLower.canFind(text))
                found ~= LookupResult(title.id, title.name[0]);
        found.sort!((a, b) => a.id < b.id);
        return found;
    });
}

/// `.lookup creature <text>`.
bool handleLookupCreatureCommand(Character gm, Rest search)
{
    return gm.lookupNamed(search, "creature", false, text => gm.env.worldDatabase.lookup(LookupTable.creature, text, 25));
}

/// `.lookup spell <text>`.
bool handleLookupSpellCommand(Character gm, Rest search)
{
    return gm.lookupNamed(search, "spell", false, text => gm.env.worldDatabase.lookup(LookupTable.spell, text, 25));
}

/// `.lookup skill <text>`.
bool handleLookupSkillCommand(Character gm, Rest search)
{
    return gm.lookupNamed(search, "skill", false, (text) {
        LookupResult[] found;
        foreach (ref skill; gm.env.clientData.skillLines.rows)
            if (skill.name[0].toLower.canFind(text))
                found ~= LookupResult(skill.id, skill.name[0]);
        return found;
    });
}

/// `.lookup object <text>`: the game objects whose name matches, at most 50.
bool handleLookupObjectCommand(Character gm, Rest search)
{
    const text = search.toLower;
    gm.greenSystemMessage(format!"Starting search of object `%s`..."(text));
    const started = MonoTime.currTime;
    uint count;
    foreach (row; gm.env.worldDatabase.lookup(LookupTable.gameObject, text, 50))
    {
        gm.systemMessage(colored(ChatColor.gold, format!"Object %u"(row.id)) ~ " · " ~ row.name);
        if (++count >= 50)
        {
            gm.redSystemMessage("Showing the first 50 matches.");
            break;
        }
    }
    if (count == 0)
        gm.blueSystemMessage("No matches found.");
    gm.blueSystemMessage(format!"Search completed in %u ms."(msecsSince(started)));
    return true;
}

/// `.lookup quest <text>`: the quests whose name matches, at most 25.
bool handleQuestLookupCommand(Character gm, Rest search)
{
    const text = search.toLower;
    if (text.length < 4)
    {
        gm.redSystemMessage("Enter at least four characters to search.");
        return true;
    }
    gm.blueSystemMessage(format!"Starting search of quests `%s`..."(text));
    const started = MonoTime.currTime;
    uint count;
    foreach (row; gm.env.worldDatabase.lookup(LookupTable.quest, text, 25))
    {
        gm.blueSystemMessage(format!"%u · %s"(row.id, row.name));
        if (++count == 25)
        {
            gm.redSystemMessage("More than 25 results returned. aborting.");
            break;
        }
    }
    if (count == 0)
        gm.blueSystemMessage("No matches found.");
    gm.blueSystemMessage(format!"Search completed in %u ms."(msecsSince(started)));
    return true;
}

// -----------------------------------------------------------------------
// Creatures
// -----------------------------------------------------------------------

/// `.npc info`: the selected creature's fields.
bool handleNpcInfoCommand(Character gm)
{
    import dmangos.world.objects : counterOf;

    auto creature = gm.selectedCreature(true);
    if (creature is null)
        return false;
    ref const values = creature.values;
    gm.blueSystemMessage("Showing creature info for " ~ creature.template_.name);
    gm.systemMessage(format!"GUID: %d"(cast(uint) creature.guid));
    gm.systemMessage(format!"Faction: %d"(values.get!UNIT_FIELD_FACTIONTEMPLATE));
    gm.systemMessage(format!"NPCFlags: %d"(values.get!UNIT_NPC_FLAGS));
    gm.systemMessage(format!"DisplayID: %d"(values.get!UNIT_FIELD_DISPLAYID));
    gm.systemMessage(format!"Health (cur/max): %d/%d"(values.get!UNIT_FIELD_HEALTH, values.get!UNIT_FIELD_MAXHEALTH));
    gm.systemMessage(format!"Mana (cur/max): %d/%d"(values.get!UNIT_FIELD_POWER1, values.get!UNIT_FIELD_MAXPOWER1));
    gm.systemMessage("Armor/Holy/Fire/Nature/Frost/Shadow/Arcane");
    gm.systemMessage(format!"%d/%d/%d/%d/%d/%d/%d"(values.get!UNIT_FIELD_RESISTANCES(0),
        values.get!UNIT_FIELD_RESISTANCES(1), values.get!UNIT_FIELD_RESISTANCES(2),
        values.get!UNIT_FIELD_RESISTANCES(3), values.get!UNIT_FIELD_RESISTANCES(4),
        values.get!UNIT_FIELD_RESISTANCES(5), values.get!UNIT_FIELD_RESISTANCES(6)));
    gm.systemMessage(format!"Damage (min/max): %f/%f"(values.get!UNIT_FIELD_MINDAMAGE,
        values.get!UNIT_FIELD_MAXDAMAGE));
    gm.colorSystemMessage(ChatColor.red, format!"Entry ID: %d"(values.get!OBJECT_FIELD_ENTRY));
    gm.colorSystemMessage(ChatColor.red, format!"SQL Entry ID: %d"(counterOf(creature.guid)));
    const bytes = values.get!UNIT_FIELD_BYTES_0;
    gm.systemMessage(format!"UNIT_FIELD_BYTES_0 are %s %s %s %s"(bytes & 0xFF, bytes >> 8 & 0xFF, bytes >> 16 & 0xFF,
        bytes >> 24));
    return true;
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
    gm.write(Opcode.CMSG_SET_SELECTION, ClientGuid(anduin.session.character.guid));
    const me = cast(Player) anduin.session.character;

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
    context.data.spells.spells[blessing] = testSpell(blessing, 6, 1, 5);
    context.data.spells.spells.edit(blessing).casting.applyAuraName[0] = AuraType.modStat;
    context.data.spells.spells[teach] = testSpell(teach, 36, 1, 0);
    context.data.spells.spells[sickness] = testSpell(sickness, 6, 1, -75);
    context.data.spells.spells.edit(sickness).casting.applyAuraName[0] = AuraType.modStat;
    auto gm = loggedIn(context, db, 7, "Varian", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.administrator);
    auto anduin = loggedIn(context, db, 8, "Anduin", Position(-8948, -132, 83.53f));
    gm.read();
    anduin.read();
    auto victim = cast(Player) anduin.session.character;

    gm.say(".admin castall 7");
    assert(systemMessages(gm.read()) == [ChatColor.softRed ~ "No spellid specified.|r"], "one figure is too short");
    gm.say(".admin castall 95999");
    assert(systemMessages(gm.read()) == [ChatColor.softRed ~ "Invalid spell specified.|r"]);
    gm.say(".admin castall 95901");
    assert(systemMessages(gm.read()) == [ChatColor.softRed ~ "Learn spell specified.|r"]);
    gm.say(".admin castall 95900");
    assert(systemMessages(gm.read()).canFind(ChatColor.sky ~ "Casted spell 95900 on all players!|r"));
    assert(victim.auras.find(blessing) !is null && (cast(Player) gm.session.character).auras.find(blessing) !is null);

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
            assert(startingAbilities(anduin.session.inWorld, fresh) && fresh.spells.length);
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
        assert(context.data.creatureTemplates[creatureInnkeeper].scale == 2.0f);
    }

    anduin.session.inWorld.auras.add(makeAura((sickness in context.data.spells.spells), victim.guid, 1, 600_000, false, [-75, 0, 0]));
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
bool handleSetTitleCommand(Character gm, Rest text)
{
    auto target = gm.selectedCharacter(true);
    if (target is null || text.length == 0)
        return text.length != 0;
    auto title = gm.titleNamed(text);
    if (title is null)
        return true;
    target.honor.learnTitle(title.bitIndex);
    target.honor.showTitle(title.bitIndex);
    gm.greenSystemMessage(format!"%s is %s now."(target.player.data.name, title.titled(target.player.data.name)));
    if (target !is gm)
    {
        target.blueSystemMessage(format!"%s gave you the title %s."(gm.player.data.name,
            title.titled(target.player.data.name)));
        gm.gmLog(format!"gave title %s to %s"(title.id, target.player.data.name));
    }
    return true;
}

/// `.character removetitle <title>` (2.4.3): the selected player no longer knows the title.
bool handleRemoveTitleCommand(Character gm, Rest text)
{
    auto target = gm.selectedCharacter(true);
    if (target is null || text.length == 0)
        return text.length != 0;
    auto title = gm.titleNamed(text);
    if (title is null)
        return true;
    if (!target.honor.forgetTitle(title.bitIndex))
    {
        gm.redSystemMessage(format!"%s does not have that title."(target.player.data.name));
        return true;
    }
    gm.greenSystemMessage(format!"Removed the title %s from %s."(title.titled(target.player.data.name),
        target.player.data.name));
    if (target !is gm)
        gm.gmLog(format!"removed title %s from %s"(title.id, target.player.data.name));
    return true;
}

/// `.character titles` (2.4.3): the titles the selected player knows, the one shown marked.
bool handleShowTitlesCommand(Character gm)
{
    auto target = gm.selectedCharacter(true);
    if (target is null)
        return true;
    const known = target.honor.knownTitles, shown = target.honor.chosenTitle;
    gm.greenSystemMessage(format!"Titles of %s"(target.player.data.name));
    bool any;
    foreach (ref title; gm.env.clientData.charTitles.rows)
        if (title.bitIndex && title.bitIndex < 64 && (known & (1UL << title.bitIndex)))
        {
            any = true;
            gm.blueSystemMessage(format!"%s: %s%s"(title.id, (&title).titled(target.player.data.name),
                title.bitIndex == shown ? "  " ~ colored(ChatColor.green, "(shown)") : ""));
        }
    if (!any)
        gm.systemMessage("None.");
    return true;
}

/// `.debug setallratings <rating>` (2.4.3): added to every combat rating of the selected player (0: none).
bool handleSetAllRatingsCommand(Character gm, int rating)
{
    auto target = gm.selectedCharacter(true);
    if (target is null)
        return true;
    target.player.gmRatingBonus = rating;
    target.player.refreshEquipmentStats(gm.env.worldData);
    target.flushPlayerChanges();
    gm.greenSystemMessage(format!"Every combat rating of %s is %s%s by its own."(target.player.data.name,
        rating >= 0 ? "+" : "", rating));
    if (target !is gm)
        gm.gmLog(format!"set every combat rating of %s to +%s"(target.player.data.name, rating));
    return true;
}

/// `.tune show [key-start]`: the scripts' tunable numbers (docs/SCRIPTING.md, "Tunable numbers"), those whose key
/// begins so: the value in force, the default where changed, where the default comes from.
bool handleTuneShowCommand(Character gm, Rest start = Rest.init)
{
    import dmangos.scripting.tunables : currentTunables, declaredTunables;
    import std.algorithm.searching : startsWith;

    const now = currentTunables();
    size_t shown;
    foreach (ref f; declaredTunables())
        if (f.key.startsWith(start.text))
        {
            const changed = f.key in now;
            gm.systemMessage(format!"%s = %s%s%s"(f.key, changed ? *changed : f.defaultValue,
                changed ? " (default " ~ f.defaultValue ~ ")" : "", f.source.length ? "; " ~ f.source : ""));
            ++shown;
        }
    if (!shown)
        gm.redSystemMessage("No script declares a number whose key begins so.");
    return true;
}

/// `.tune set <key> <value>`: a number changed on this server until the next reload; not saved (a lasting change is
/// a row of `script_tunable`, in sql/world/fixes/).
bool handleTuneSetCommand(Character gm, string key, Rest value)
{
    import dmangos.scripting.tunables : applyTunables, currentTunables;

    auto rows = currentTunables();
    rows[key] = value.text;
    const problems = applyTunables(rows);
    if (problems.length)
    {
        foreach (problem; problems)
            gm.redSystemMessage(problem);
        return true;
    }
    gm.systemMessage(format!"%s = %s until the next reload."(key, value.text));
    gm.gmLog(format!"tuned %s to %s"(key, value.text));
    return true;
}

/// `.tune reload`: the numbers read again from `script_tunable`, here and (in a cluster) on every node.
bool handleTuneReloadCommand(Character gm)
{
    import dmangos.scripting.tunables : applyTunables, currentTunables;
    import dmangos.world.data.worldcatalog : WorldCatalog, WorldCatalogKey;

    foreach (problem; applyTunables(gm.env.worldDatabase.loadScriptTunables()))
        gm.redSystemMessage(problem);
    if (gm.env.settings.cluster.nodeId)
        gm.env.worldDatabase.markWorldCatalogReload(WorldCatalogKey(WorldCatalog.tunables, 0));
    gm.systemMessage(format!"%u changed numbers in force."(currentTunables().length));
    gm.gmLog("reloaded script_tunable");
    return true;
}
