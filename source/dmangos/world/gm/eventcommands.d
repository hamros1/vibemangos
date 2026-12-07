/**
 * Game events for game masters (`.event`): listed with which are on, one shown, one started now (on until stopped,
 * whatever its clock says) or that start taken back (an event its clock has on stays on).
 *
 * Each command is a function here taking a `GmCall` (`dmangos.world.gm.call`); the services it uses are its
 * parameters. The catalog (`dmangos.world.gm.commandtable`) names it and `dmangos.world.gm.commands` calls it.
 */
module dmangos.world.gm.eventcommands;

import std.typecons : Yes;

import std.format : format;

import dmangos.world.events.gameevents : EventCalendar;
import dmangos.world.gm.call;
import dmangos.world.gm.commands;

/// `.event list [active]`: the game events (with `active`, only those on), each with its state.
Result handleEventListCommand(GmCall gm, EventCalendar calendar, Nullable!string which)
{
    import std.algorithm.sorting : sort;

    auto events = calendar.gameEvents;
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
        gm.say(format!"%s: %s  %s"(id, events.events[id].description,
            on ? colored(ChatColor.green, events.started(id) ? "on (started)" : "on") : colored(ChatColor.grey, "off")));
    }
    if (shown == 0)
        gm.say("No events.");
    return Result.done;
}

/// `.event info <id>`: one event's schedule and state.
Result handleEventInfoCommand(GmCall gm, EventCalendar calendar, ushort id)
{
    auto events = calendar.gameEvents;
    const e = id in events.events;
    if (e is null)
    {
        gm.fail(format!"No event %s."(id));
        return Result.done;
    }
    gm.ok(format!"%s: %s"(id, e.description));
    gm.info(format!"Every %s min for %s min, from %s to %s%s"(e.occurence, e.length,
        dateTimeString(e.start), dateTimeString(e.end), e.holiday ? format!", holiday %s"(e.holiday) : ""));
    gm.say(events.isActive(id) ? (events.started(id) ? "On: started by a command." : "On.") : "Off.");
    return Result.done;
}

/// `.event start <id>`: an event on now (until `.event stop`); its spawns come within a few seconds.
Result handleEventStartCommand(GmCall gm, EventCalendar calendar, ushort id)
{
    if (id !in calendar.gameEvents.events)
    {
        gm.fail(format!"No event %s."(id));
        return Result.done;
    }
    calendar.gameEvents.start(id, true);
    calendar.updateGameEvents(gm.now, Yes.ignoreThrottle);
    gm.ok(format!"Started event %s (%s)."(id, calendar.gameEvents.events[id].description));
    gm.log(format!"started game event %s"(id));
    return Result.done;
}

/// `.event stop <id>`: an event started by a command taken back (one its clock has on stays on).
Result handleEventStopCommand(GmCall gm, EventCalendar calendar, ushort id)
{
    if (!calendar.gameEvents.started(id))
    {
        gm.fail(format!"Event %s was not started by a command."(id));
        return Result.done;
    }
    calendar.gameEvents.start(id, false);
    calendar.updateGameEvents(gm.now, Yes.ignoreThrottle);
    gm.ok(calendar.gameEvents.isActive(id) ? format!"Event %s stays on by its clock."(id)
        : format!"Stopped event %s."(id));
    gm.log(format!"stopped game event %s"(id));
    return Result.done;
}
