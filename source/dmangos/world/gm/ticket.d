/**
 * Player support tickets.
 *
 * Each command's action is a function here taking first the player who typed it (`gm`); the catalog
 * (`dmangos.world.gm.commandtable`) names it and `dmangos.world.gm.commands` calls it.
 */
module dmangos.world.gm.ticket;

import dmangos.world.gm.call;
import dmangos.world.character : PlayerDirectory;
import dmangos.world.data.database : WorldDatabase;

import dmangos.world.character : Character;

import std.array : split;
import std.format : format;
import dmangos.bytes : ByteWriter;
import dmangos.world.gm.commands;
import dmangos.world.data.database : TicketRecord;
import dmangos.world.session.opcodes : Opcode;

/// Reads the numeric ticket prefix used by the legacy GM client.
long leadingNumber(string text)
{
    import std.ascii : isDigit;

    size_t i;
    while (i < text.length && (text[i] == ' ' || text[i] == '\t'))
        ++i;
    bool negative;
    if (i < text.length && (text[i] == '-' || text[i] == '+'))
        negative = text[i++] == '-';
    long value;
    while (i < text.length && text[i].isDigit && value < uint.max)
        value = value * 10 + (text[i++] - '0');
    return negative ? -value : value;
}

/// The ticket `id` (closed ones too); false if none.
bool ticketById(Character gm, uint id, out TicketRecord ticket)
{
    foreach (record; gm.env.worldDatabase.tickets(true))
        if (record.id == id)
        {
            ticket = record;
            return true;
        }
    return false;
}

/// Whether the command named a ticket; false after "You must specify a ticket id.".
bool ticketIdGiven(Character gm, uint id)
{
    if (!id)
        gm.redSystemMessage("You must specify a ticket id.");
    return id != 0;
}

/// The ticket `id`, if open (or closed too, with `closedToo`); false after the channel's "Ticket not found.".
bool findTicket(Character gm, uint id, out TicketRecord ticket, bool closedToo = false)
{
    if (gm.ticketById(id, ticket) && (closedToo || !ticket.closed))
        return true;
    gm.tickets.ticketChannelSay("GmTicket:0:Ticket not found.", false);
    return false;
}

/// The online session of the ticket's author; null if offline.
Character ticketAuthor(Character gm, const ref TicketRecord ticket)
{
    return gm.players.onlinePlayer(cast(ulong) ticket.player);
}

/// `.gmTicket list`: every open ticket, a line each, to this GM.
Result handleGmTicketListCommand(GmCall gm, WorldDatabase database, PlayerDirectory players, Rest args = Rest.init)
{
    if (gm.self.env.settings.gmClientChannel.length == 0)
        return Result.syntax;
    gm.self.tickets.ticketChannelSay("GmTicket:2", false);
    foreach (const ref ticket; database.tickets(false))
    {
        auto author = gm.self.ticketAuthor(ticket);
        string assigned;
        if (const assignee = ticket.id in gm.self.ticketDesk.assignedTo)
        {
            if (auto online = players.onlinePlayer(*assignee))
                assigned = online.state.name;
            else
            {
                const info = database.nameInfo(cast(uint) *assignee);
                if (!info.isNull)
                    assigned = info.get.name;
            }
        }
        gm.self.tickets.ticketChannelSay(format!"GmTicket:3:%s:%s:%s:%s:%s:%s"(ticket.id,
            author is null ? ticket.level : author.state.level, author is null ? 0 : 1, assigned,
            author is null ? ticket.name : author.state.name, gm.self.ticketDesk.comments.get(ticket.id, "")),
            false);
    }
    return Result.done;
}

/// `.gmTicket get <id>`: the ticket's words, a line each, to this GM.
Result handleGmTicketGetByIdCommand(GmCall gm, Rest args = Rest.init)
{
    const id = cast(uint) leadingNumber(args);
    if (!gm.self.ticketIdGiven(id))
        return Result.done;
    if (gm.self.env.settings.gmClientChannel.length == 0)
        return Result.syntax;
    TicketRecord ticket;
    if (!gm.self.findTicket(id, ticket))
        return Result.done;
    // A line for each piece between line ends, empty ones too; none for what follows the last line end if empty.
    const lines = ticket.text.split('\n');
    foreach (i, line; lines)
    {
        if (i + 1 == lines.length && line.length == 0)
            break;
        gm.self.tickets.ticketChannelSay(format!"GmTicket:%s:%s:%s"(i == 0 ? 4 : 5, ticket.id, line), false);
    }
    return Result.done;
}

/// `.gmTicket remove <id>`: the ticket is closed, the channel told, its author told.
Result handleGmTicketRemoveByIdCommand(GmCall gm, WorldDatabase database, Rest args = Rest.init)
{
    const id = cast(uint) leadingNumber(args);
    if (!gm.self.ticketIdGiven(id))
        return Result.done;
    if (gm.self.env.settings.gmClientChannel.length == 0)
        return Result.syntax;
    TicketRecord ticket;
    if (!gm.self.findTicket(id, ticket))
        return Result.done;
    const assigned = gm.self.ticketDesk.assignedTo.get(ticket.id, 0);
    if (assigned != 0 && assigned != gm.self.state.guid && !gm.self.allowsStaff("staff.admin"))
    {
        gm.self.tickets.ticketChannelSay("GmTicket:0:Ticket is assigned to another GM.", false);
        return Result.done;
    }
    auto author = gm.self.ticketAuthor(ticket);
    gm.self.tickets.ticketChannelSay(format!"GmTicket:6:%s"(ticket.id), true);
    database.closeTicket(ticket.id);
    if (author !is null)
        author.ticketRemoved();
    return Result.done;
}

/// The player's ticket was removed by a GM.
package void ticketRemoved(Character gm)
{
    import dmangos.protocol.ticket : TicketAnswer, ticketResult;

    gm.deliver(ticketResult(TicketAnswer.deleted, 9));
}

/// `.gmTicket assign <id> [name]`: the ticket to a GM online (this one by default).
Result handleGmTicketAssignToCommand(GmCall gm, PlayerDirectory players, Rest args = Rest.init)
{
    const words = args.text.split;
    if (words.length < 1)
        return Result.syntax;
    const id = cast(uint) leadingNumber(words[0]);
    if (!gm.self.ticketIdGiven(id))
        return Result.done;
    if (gm.self.env.settings.gmClientChannel.length == 0)
        return Result.syntax;
    TicketRecord ticket;
    if (!gm.self.findTicket(id, ticket))
        return Result.done;
    Character assignee = words.length == 1 ? gm.self : players.onlinePlayer(words[1]);
    if (assignee is null)
    {
        gm.self.tickets.ticketChannelSay("GmTicket:0:Player not found.", false);
        return Result.done;
    }
    if (assignee.state is null)
    {
        gm.self.tickets.ticketChannelSay("GmTicket:0:Player isn't online.", false);
        return Result.done;
    }
    if (!assignee.isStaff)
    {
        gm.self.tickets.ticketChannelSay("GmTicket:0:Player is not a GM.", false);
        return Result.done;
    }
    const assigned = gm.self.ticketDesk.assignedTo.get(ticket.id, 0);
    if (assigned == assignee.state.guid)
    {
        gm.self.tickets.ticketChannelSay("GmTicket:0:Ticket already assigned to this GM.", false);
        return Result.done;
    }
    if (assigned != 0 && assigned != gm.self.state.guid)
        if (auto holder = players.onlinePlayer(assigned))
            if (holder.state !is null && !gm.self.allowsStaff("staff.admin"))
            {
                gm.self.tickets.ticketChannelSay("GmTicket:0:Ticket already assigned to another GM.", false);
                return Result.done;
            }
    gm.self.ticketDesk.assignedTo[ticket.id] = assignee.state.guid;
    gm.self.tickets.ticketChannelSay(format!"GmTicket:8:%s:%s"(ticket.id, assignee.state.name), true);
    return Result.done;
}

/// `.gmTicket release <id>`: the ticket no longer assigned.
Result handleGmTicketReleaseCommand(GmCall gm, PlayerDirectory players, Rest args = Rest.init)
{
    const id = cast(uint) leadingNumber(args);
    if (!gm.self.ticketIdGiven(id))
        return Result.done;
    if (gm.self.env.settings.gmClientChannel.length == 0)
        return Result.syntax;
    TicketRecord ticket;
    if (!gm.self.findTicket(id, ticket))
        return Result.done;
    const assigned = gm.self.ticketDesk.assignedTo.get(ticket.id, 0);
    if (assigned == 0)
    {
        gm.self.tickets.ticketChannelSay("GmTicket:0:Ticket not assigned to a GM.", false);
        return Result.done;
    }
    auto holder = players.onlinePlayer(assigned);
    if (!gm.self.allowsStaff("staff.admin") && holder !is null && holder.state !is null
        && holder.allowsStaff("staff.admin"))
    {
        gm.self.tickets.ticketChannelSay("GmTicket:0:You can not release tickets from admins.", false);
        return Result.done;
    }
    gm.self.ticketDesk.assignedTo.remove(ticket.id);
    gm.self.tickets.ticketChannelSay(format!"GmTicket:9:%s"(ticket.id), true);
    return Result.done;
}

/// `.gmTicket comment <id> [comment]`: the ticket's comment set (none without one).
Result handleGmTicketCommentCommand(GmCall gm, Rest args = Rest.init)
{
    import std.string : indexOf;

    const space = args.text.indexOf(' ');
    const comment = space < 0 ? "" : args.text[space + 1 .. $];
    const id = cast(uint) leadingNumber(space < 0 ? args.text : args.text[0 .. space]);
    if (!gm.self.ticketIdGiven(id))
        return Result.done;
    if (gm.self.env.settings.gmClientChannel.length == 0)
        return Result.syntax;
    TicketRecord ticket;
    if (!gm.self.findTicket(id, ticket))
        return Result.done;
    const assigned = gm.self.ticketDesk.assignedTo.get(ticket.id, 0);
    if (assigned != 0 && assigned != gm.self.state.guid && !gm.self.allowsStaff("staff.admin"))
    {
        gm.self.tickets.ticketChannelSay("GmTicket:0:Ticket is assigned to another GM.", false);
        return Result.done;
    }
    gm.self.ticketDesk.comments[ticket.id] = comment;
    gm.self.tickets.ticketChannelSay(format!"GmTicket:10:%s:%s:%s"(ticket.id, gm.self.state.name, comment), true);
    return Result.done;
}

/// `.gmTicket deletepermanent <id>`: the ticket gone for good (closed first if it was open).
Result handleGmTicketDeletePermanentCommand(GmCall gm, WorldDatabase database, Rest args = Rest.init)
{
    const id = cast(uint) leadingNumber(args);
    if (!gm.self.ticketIdGiven(id))
        return Result.done;
    if (gm.self.env.settings.gmClientChannel.length == 0)
        return Result.syntax;
    TicketRecord ticket;
    if (!gm.self.findTicket(id, ticket, true))
        return Result.done;
    Character author;
    if (!ticket.closed)
    {
        author = gm.self.ticketAuthor(ticket);
        gm.self.tickets.ticketChannelSay(format!"GmTicket:6:%s"(ticket.id), true);
        database.closeTicket(ticket.id);
    }
    database.deleteTicket(ticket.id);
    gm.self.ticketDesk.assignedTo.remove(ticket.id);
    gm.self.ticketDesk.comments.remove(ticket.id);
    if (author !is null)
        author.ticketRemoved();
    return Result.done;
}

/// `.gmTicket toggle`: the ticket system on or off.
Result handleGmTicketToggleTicketSystemStatusCommand(GmCall gm, Rest args = Rest.init)
{
    gm.self.ticketDesk.on = !gm.self.ticketDesk.on;
    gm.ok(gm.self.ticketDesk.on ? "TicketSystem enabled." : "TicketSystem disabled.");
    return Result.done;
}

