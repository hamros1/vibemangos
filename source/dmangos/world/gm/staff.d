/**
 * Staff presence, announcements, and player support tools.
 *
 * Each command's action is a function here taking first the player who typed it (`gm`); the catalog
 * (`dmangos.world.gm.commandtable`) names it and `dmangos.world.gm.commands` calls it.
 */
module dmangos.world.gm.staff;

import dmangos.world.gm.call;
import dmangos.world.character : PlayerDirectory;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.data.database : WorldDatabase;

import dmangos.world.character : Character;

import std.algorithm.comparison : max, min;
import std.algorithm.searching : canFind;
import std.format : format;
import std.math : floor;
import dmangos.world.social.chatstyle : announcementTint, itemChatLink, playerChatLink;
import dmangos.world.gm.commands : ChatColor, colored, Rest;
import dmangos.world.gm.targets : GmRemoteOp;
import dmangos.world.objects.movement : Position;
import dmangos.world.core.names : normalizedName;
import dmangos.world.character.player : PlayerFlags;
import dmangos.world.objects.updatefields : PLAYER_FIELD_COINAGE, UNIT_FIELD_TARGET, UNIT_NPC_EMOTESTATE;

/// A chat link to an item, in 1.12's link format.
string itemLink(Character gm, uint entry)
{
    const item = entry in gm.env.worldData.items;
    return item is null ? format!"Item %s"(entry) : itemChatLink(entry, item.details.name, item.details.quality);
}

/// `message` as the configured announcement: tag, staff badge and author, in their colours.
string announcement(Character gm, string message, bool onScreen)
{
    const config = gm.env.settings;
    string text = colored(announcementTint(config.announceTagColor), "[" ~ config.announceTag ~ "]");
    if (config.announceGmAdminTag)
    {
        const badge = gm.allowsStaff("staff.admin") ? "<Admin>" : gm.allowsStaff("staff.access") ? "<GM>" : "";
        if (badge.length)
            text ~= colored(announcementTint(config.announceGmTagColor), badge);
    }
    if (onScreen ? config.nameInWAnnounce : config.nameInAnnounce)
    {
        const name = gm.state.name;
        const author = onScreen ? "[" ~ name ~ "]" : playerChatLink(name);
        text ~= colored(announcementTint(config.announceNameColor), author);
    }
    return text ~ ": " ~ colored(announcementTint(config.announceMessageColor), message);
}

/// `.announce <message>`: a chat announcement to the realm.
Result handleAnnounceCommand(GmCall gm, Rest message = Rest.init)
{
    if (message.length < 4 || message.canFind('%'))
    {
        gm.fail("Announcements require at least four characters and cannot contain a percent sign.");
        return Result.done;
    }
    gm.self.gmActions.sendWorldText(gm.self.announcement(message, false));
    gm.log(format!"announced to the realm [%s]"(message));
    return Result.done;
}

/// `.gmannounce <message>`: a message to the staff online.
Result handleGmAnnounceCommand(GmCall gm, Rest message)
{
    const author = colored(ChatColor.green, playerChatLink(gm.self.state.name));
    gm.self.gmActions.sendGmWorldText(colored(ChatColor.red, "[Team]") ~ " " ~ author ~ ": " ~ colored(ChatColor.yellow, message));
    gm.log(format!"announced to staff [%s]"(message));
    return Result.done;
}

/// `.wannounce <message>`: an on-screen announcement to the realm.
Result handleScreenAnnounceCommand(GmCall gm, Rest message)
{
    gm.self.gmActions.sendWorldWideScreenText(gm.self.announcement(message, true));
    gm.log(format!"announced on screen [%s]"(message));
    return Result.done;
}

/// `.gm on`.
Result handleGmOnCommand(GmCall gm)
{
    return (gm.self.setGmMode(true)) ? Result.done : Result.syntax;
}

/// `.gm off`.
Result handleGmOffCommand(GmCall gm)
{
    return (gm.self.setGmMode(false)) ? Result.done : Result.syntax;
}

/// The GM tag and flag on or off, and the player shown or hidden accordingly.
bool setGmMode(Character gm, bool enabled)
{
    if (gm.state.gmTagOn == enabled && gm.state.hasFlag(PlayerFlags.gm) == enabled)
    {
        gm.blueSystemMessage(enabled ? "GM mode is already on." : "GM mode is already off.");
        return true;
    }
    gm.state.gmTagOn = enabled;
    gm.state.setFlag(PlayerFlags.gm, enabled);
    gm.flushPlayerChanges();
    gm.map.refreshVisibility(gm);
    gm.greenSystemMessage(enabled ? "GM mode on. Your GM tag is visible." : "GM mode off. Your GM tag is hidden.");
    return true;
}

/// `.gps`: the position of the selected player or creature, or one's own.
Result handleGpsCommand(GmCall gm)
{
    const guid = gm.self.state.values.get!UNIT_FIELD_TARGET;
    const mapId = gm.self.state.mapId;
    Position at = gm.self.state.position;
    uint zone = gm.self.state.zone;
    if (guid != 0)
    {
        if (auto other = gm.self.map.find(guid))
        {
            at = other.state.position;
            zone = other.state.zone;
        }
        else if (auto object = gm.self.map.findObject(guid))
            at = object.position; // creatures have no area without map data: the GM's zone, close by
        else
        {
            gm.fail("Select a player or creature first.");
            return Result.done;
        }
    }
    gm.say(format!"%s  ·  Map %s  ·  Zone %s  ·  %.3f, %.3f, %.3f  ·  Facing %.3f"
        (colored(ChatColor.green, "Position"), mapId, zone, at.x, at.y, at.z, at.orientation));
    return Result.done;
}

/// `.kickplayer <name> [reason]`: the player disconnected, here or on its node.
Result handleKickCommand(GmCall gm, PlayerDirectory players, string name, Rest reason = Rest("No reason"))
{
    if (auto found = players.onlinePlayer(name))
    {
        auto target = gm.self.grouping.sessionOf(found);
        gm.log(format!"Kicked player %s from the server for %s"(target.state.name, reason));
        target.asGmTarget.kickedBy(gm.sink, gm.self.state.name, gm.self.allowsStaff("staff.admin"), reason);
        return Result.done;
    }
    const remote = players.remotePlayer(name);
    if (remote !is null && gm.sendElsewhere(name, GmRemoteOp.kick, reason))
        gm.log(format!"Kicked player %s from the server for %s"(remote.entry.name, reason));
    else
        gm.fail("Player is not online at the moment.");
    return Result.done;
}

/// `.character additem <item> [count] [random-property]`: items given to the selected player (or oneself).
Result handleAddInvItemCommand(GmCall gm, WorldData worldData, uint itemId, uint count = 1, int randomProperty = 0)
{
    auto target = gm.self.selectedCharacter(false);
    if (target is null)
        target = gm.self;
    const item = itemId in worldData.items;
    if (item is null)
    {
        gm.fail(format!"Item %d is not a valid item!"(itemId));
        return Result.done;
    }
    gm.log(format!"used add item command, item id %u [%s] to %s"(itemId, item.details.name,
        target.state.name));
    // Gives `count`, in as many stacks as it takes, not one stack capped at the item's maximum.
    if (target.gmActions.giveItem(itemId, count == 0 ? 1 : count) == 0)
    {
        gm.self.sendNotification("No free slots were found in your inventory!");
        return Result.done;
    }
    gm.ok(format!"Adding item %s (id: %d) to %s's inventory."(gm.self.itemLink(itemId), itemId,
        target.state.name));
    target.systemMessage(format!"%s added item %s to your inventory."(gm.self.state.name, gm.self.itemLink(itemId)));
    return Result.done;
}

/// `.summon <name>`: the player brought here, from this node or another; offline, moved in the database.
Result handleSummonCommand(GmCall gm, WorldDatabase database, PlayerDirectory players, Rest name)
{
    const at = gm.self.state.position;
    gm.log(format!"summoned %s on map %u, %f %f %f"(name, gm.self.state.mapId, at.x, at.y, at.z));
    if (auto found = players.onlinePlayer(name))
    {
        gm.self.grouping.sessionOf(found).asGmTarget.summonedBy(gm.sink, gm.self.state.name, gm.self.state.mapId, at, gm.self.instanceId_);
        return Result.done;
    }
    if (gm.sendElsewhere(name, GmRemoteOp.summon))
        return Result.done;
    const guid = database.characterGuid(normalizedName(name));
    if (guid == 0)
    {
        gm.fail(format!"Player (%s) does not exist."(name));
        return Result.done;
    }
    database.moveOfflineCharacter(guid, gm.self.state.mapId, at.x, at.y, at.z, gm.self.state.zone);
    const info = database.nameInfo(guid);
    gm.ok(format!"(Offline) %s has been summoned."(info.isNull ? name : info.get.name));
    return Result.done;
}

/// `.appear <name>`: the GM teleported to the player, on this node or another.
Result handleAppearCommand(GmCall gm, PlayerDirectory players, Rest name)
{
    auto found = players.onlinePlayer(name);
    if (found is null)
    {
        if (!gm.sendElsewhere(name, GmRemoteOp.appear))
            gm.fail(format!"Player (%s) does not exist or is not logged in."(name));
        return Result.done;
    }
    gm.self.grouping.sessionOf(found).asGmTarget.appearedToBy(gm.sink, gm.self.state.name,
        (uint map, Position at, uint instance) { gm.self.travel.commandTeleport(map, at, instance); });
    return Result.done;
}

/// `.modify speed <speed>`: the selected player's movement speed.
Result handleModifySpeedCommand(GmCall gm, float speed)
{
    if (speed > 255 || speed < 1)
    {
        gm.fail("Incorrect value. Range is 1..255");
        return Result.done;
    }
    auto target = gm.self.selectedCharacter(true);
    if (target is null)
        return Result.done;
    if (target !is gm.self)
        gm.log(format!"modified speed of %s to %2.2f."(target.state.name, speed));
    gm.ok(format!"You set the speed of %s to %2.2f."(target.state.name, speed));
    target.systemMessage(format!"%s set your speed to %2.2f."(gm.self.state.name, speed));
    target.gmActions.applySpeed(speed);
    return Result.done;
}

/// `.character learnskill <skill> <value> [max]`: a skill line taught to the selected player; its cap at
/// least its value.
Result handleLearnSkillCommand(GmCall gm, uint skill, uint value, uint maximum = 1)
{
    gm.info(format!"Adding skill line %d"(skill));
    auto target = gm.self.selectedCharacter(true);
    if (target is null)
        return Result.syntax;
    gm.log(format!"used add skill of %u %u %u on %s"(skill, value, maximum, target.state.name));
    const cap = max(maximum, value);
    target.gmActions.applySkill(skill, cast(ushort) min(value, ushort.max), cast(ushort) min(cap, ushort.max));
    return Result.done;
}

/// `.character advanceskill <skill> [points]`: a skill raised up to its cap; an unknown one learned.
Result handleModifySkillCommand(GmCall gm, uint skill, uint points = 1)
{
    gm.info(format!"Modifying skill line %d. Advancing %d times."(skill, points));
    auto target = gm.self.selectedCharacter(true);
    if (target is null)
        target = gm.self;
    gm.log(format!"used modify skill of %u %u on %s"(skill, points, target.state.name));
    const current = target.state.skillValue(skill);
    if (current[1] == 0)
    {
        gm.say("The player does not know this skill. Adding it now.");
        target.gmActions.applySkill(skill, 1, imported!"dmangos.clientversion".isTbc ? 375 : 300); // (2.4.3's professions reach 375)
    }
    else
        target.gmActions.applySkill(skill, cast(ushort) min(current[0] + points, current[1]), current[1]);
    return Result.done;
}

/// The name of a skill (from SkillLine.dbc), or null.
string skillName(Character gm, uint skill)
{
    const line = gm.env.clientData.skillLines.lookup(skill);
    return line is null ? null : line.name[0];
}

/// `.character getskillinfo`: the selected player's skills with their values, caps and what auras add.
Result handleGetSkillsInfoCommand(GmCall gm)
{
    auto target = gm.self.selectedCharacter(true);
    if (target is null)
        return Result.syntax;
    gm.info(format!"Player: %s has skills"(target.state.name));
    foreach (skill; target.state.skillList)
    {
        if (gm.clientData.skillLines.lookup(skill[0]) is null)
            gm.fail(format!"Invalid skill: %u"(skill[0]));
        else
            gm.info(format!"  %s: Value: %u, MaxValue: %u. (+ %d bonus)"(gm.self.skillName(skill[0]), skill[1],
                skill[2], cast(int) target.state.skillWithBonus(skill[0]) - cast(int) skill[1]));
    }
    return Result.done;
}

/// `.character removeskill <skill>`: a skill line the selected player has, removed.
Result handleRemoveSkillCommand(GmCall gm, uint skill)
{
    gm.info(format!"Removing skill line %d"(skill));
    auto target = gm.self.selectedCharacter(true);
    if (target is null || target.state.skillValue(skill)[1] == 0)
    {
        gm.fail(format!"Player doesn't have skill line %d"(skill));
        return Result.done;
    }
    target.gmActions.applySkill(skill, 0, 0);
    gm.log(format!"used remove skill of %u on %s"(skill, target.state.name));
    target.systemMessage(format!"%s removed skill line %d from you. "(gm.self.state.name, skill));
    return Result.done;
}

/// `.npc emote [emote]`: the selected creature's emote state.
Result handleEmoteCommand(GmCall gm, uint emote = 0)
{
    auto creature = gm.self.selectedCreature(true);
    if (creature is null)
        return Result.syntax;
    creature.values.set!UNIT_NPC_EMOTESTATE(emote);
    gm.self.map.flushObjectChanges(creature);
    return Result.done;
}

/// `.modify gold <copper>`: money added to or taken from the selected player, down to none.
Result handleModifyGoldCommand(GmCall gm, int total)
{
    auto target = gm.self.selectedCharacter(true);
    if (target is null)
        return Result.done;
    const magnitude = total < 0 ? -long(total) : long(total);
    const gold = cast(uint) floor(magnitude / 10_000.0f);
    const silver = cast(uint) floor(magnitude / 100.0f) % 100;
    const copper = cast(uint)(magnitude % 100);
    const name = target.state.name;
    gm.log(format!"used modify gold on %s, gold: %d"(name, total));
    long newGold = long(target.state.values.get!PLAYER_FIELD_COINAGE) + total;
    if (newGold < 0)
    {
        gm.ok(format!"Taking all gold from %s's backpack..."(name));
        target.greenSystemMessage(format!"%s took the all gold from your backpack."(gm.self.state.name));
        newGold = 0;
    }
    else if (total >= 0)
    {
        gm.ok(format!"Adding %u gold, %u silver, %u copper to %s's backpack..."(gold, silver,
            copper, name));
        target.greenSystemMessage(format!"%s added %u gold, %u silver, %u copper to your backpack."(
            gm.self.state.name, gold, silver, copper));
    }
    else
    {
        gm.ok(format!"Taking %u gold, %u silver, %u copper from %s's backpack..."(gold, silver,
            copper, name));
        target.greenSystemMessage(format!"%s took %u gold, %u silver, %u copper from your backpack."(
            gm.self.state.name, gold, silver, copper));
    }
    target.state.values.set!PLAYER_FIELD_COINAGE(cast(uint) min(newGold, uint.max));
    target.flushPlayerChanges();
    return Result.done;
}

/// `.gotrig <trigger> [instance]`: the GM teleported to an area trigger (the instance is not used).
Result handleTriggerCommand(GmCall gm, uint triggerId, int instanceId = 0)
{
    const entry = triggerId == 0 ? null : gm.clientData.areaTriggers.lookup(triggerId);
    if (entry is null)
    {
        gm.fail(format!"Could not find trigger %s"(triggerId));
        return Result.done;
    }
    gm.self.travel.commandTeleport(entry.mapId, Position(entry.x, entry.y, entry.z, 0));
    gm.ok(format!"Teleported to trigger %u on [%u][%.2f][%.2f][%.2f]"(entry.id, entry.mapId,
        entry.x, entry.y, entry.z));
    return Result.done;
}

/// `.character unlearn <spell>`: a spell the selected player knows, removed.
Result handleUnlearnCommand(GmCall gm, uint spellId = 0)
{
    auto target = gm.self.selectedCharacter(true);
    if (target is null)
        return Result.done;
    if (spellId == 0)
    {
        gm.fail("You must specify a spell id.");
        return Result.done;
    }
    gm.log(format!"removed spell %u from %s"(spellId, target.state.name));
    if (!target.state.knowsSpell(spellId))
    {
        gm.fail(format!"The player does not know spell %u."(spellId));
        return Result.done;
    }
    target.greenSystemMessage(format!"Removed spell %u."(spellId));
    gm.ok(format!"Removed spell %u from %s."(spellId, target.state.name));
    target.spellbook.unlearn(spellId);
    return Result.done;
}

