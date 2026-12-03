/**
 * Game events for game masters (`.event`): listed with which are on, one shown, one started now (on until stopped,
 * whatever its clock says) or that start taken back (an event its clock has on stays on).
 *
 * Each command's action is a function here taking first the player who typed it (`gm`); the catalog
 * (`dmangos.world.gm.commandtable`) names it and `dmangos.world.gm.commands` calls it.
 */
module dmangos.world.gm.eventcommands;

import std.format : format;

import dmangos.world.character : Character;
import dmangos.world.gm.commands;

/// `.event list [active]`: the game events (with `active`, only those on), each with its state.
bool handleEventListCommand(Character gm, Nullable!string which)
{
    import std.algorithm.sorting : sort;

    auto events = gm.events.eventCalendar.gameEvents;
    const onlyActive = !which.isNull && which.get == "active";
    auto ids = events.events.keys;
    ids.sort();
    size_t shown;
    foreach (id; ids)
    {
        const on = events.isActive(id);
        if (onlyActive && !on)
            continue;
        ++shown;
        gm.systemMessage(format!"%s: %s  %s"(id, events.events[id].description,
            on ? colored(ChatColor.green, events.started(id) ? "on (started)" : "on") : colored(ChatColor.grey, "off")));
    }
    if (shown == 0)
        gm.systemMessage("No events.");
    return true;
}

/// `.event info <id>`: one event's schedule and state.
bool handleEventInfoCommand(Character gm, ushort id)
{
    auto events = gm.events.eventCalendar.gameEvents;
    const e = id in events.events;
    if (e is null)
    {
        gm.redSystemMessage(format!"No event %s."(id));
        return true;
    }
    gm.greenSystemMessage(format!"%s: %s"(id, e.description));
    gm.blueSystemMessage(format!"Every %s min for %s min, from %s to %s%s"(e.occurence, e.length,
        dateTimeString(e.start), dateTimeString(e.end), e.holiday ? format!", holiday %s"(e.holiday) : ""));
    gm.systemMessage(events.isActive(id) ? (events.started(id) ? "On: started by a command." : "On.") : "Off.");
    return true;
}

/// `.event start <id>`: an event on now (until `.event stop`); its spawns come within a few seconds.
bool handleEventStartCommand(Character gm, ushort id)
{
    auto calendar = gm.events.eventCalendar;
    if (id !in calendar.gameEvents.events)
    {
        gm.redSystemMessage(format!"No event %s."(id));
        return true;
    }
    calendar.gameEvents.start(id, true);
    calendar.updateGameEvents(gm.env.now(), true);
    gm.greenSystemMessage(format!"Started event %s (%s)."(id, calendar.gameEvents.events[id].description));
    gm.gmLog(format!"started game event %s"(id));
    return true;
}

/// `.event stop <id>`: an event started by a command taken back (one its clock has on stays on).
bool handleEventStopCommand(Character gm, ushort id)
{
    auto calendar = gm.events.eventCalendar;
    if (!calendar.gameEvents.started(id))
    {
        gm.redSystemMessage(format!"Event %s was not started by a command."(id));
        return true;
    }
    calendar.gameEvents.start(id, false);
    calendar.updateGameEvents(gm.env.now(), true);
    gm.greenSystemMessage(calendar.gameEvents.isActive(id) ? format!"Event %s stays on by its clock."(id)
        : format!"Stopped event %s."(id));
    gm.gmLog(format!"stopped game event %s"(id));
    return true;
}
