/**
 * What the GM ticket system keeps beside the `gm_tickets` table: whether it takes tickets, and the GM a ticket is
 * assigned to and the comment on it (the table has no columns for them, so they last as long as the node).
 */
module dmangos.world.gm.ticketdesk;

/// See the module documentation.
final class TicketDesk
{
    /// Whether the ticket system takes tickets (`.gmTicket toggle`; the client's help asks).
    bool on = true;
    /// The GM a ticket is assigned to (by ticket id).
    ulong[uint] assignedTo;
    /// A GM's comment on a ticket (by ticket id).
    string[uint] comments;
}
