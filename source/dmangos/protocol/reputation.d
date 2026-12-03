/**
 * The 1.12 client's reputation packets: the faction list (docs/PROTOCOL.md).
 */
module dmangos.protocol.reputation;

import std.bitmanip : nativeToBigEndian, nativeToLittleEndian;
import std.exception : enforce;

import dmangos.bytes;
import dmangos.protocol.packet : Packet, ServerPacket;
import dmangos.serialization;
import dmangos.world.session.opcodes;
import dmangos.world.session.packets; // the other groups' types

/// Reputation list entries (64 in 1.12, 128 in 2.4.3: CMaNGOS-tbc `SendInitialReputations`).
enum reputationListSize = imported!"dmangos.clientversion".isTbc ? 128 : 64;

/// One faction of `SMSG_INITIALIZE_FACTIONS`.
struct FactionState
{
    ubyte flags;
    int standing;
}

/// `SMSG_INITIALIZE_FACTIONS`
struct ServerInitializeFactions
{
    mixin ServerPacket!(Opcode.SMSG_INITIALIZE_FACTIONS);
    uint count = reputationListSize;
    FactionState[reputationListSize] factions;
}

/// A faction's line in `initializeFactions`: its flags and its standing (0, 0 for a faction not in the list).
struct FactionLine
{
    ubyte flags;
    int standing;
}

/// `SMSG_INITIALIZE_FACTIONS`: the whole reputation list.
Packet initializeFactions(const(FactionLine)[] lines)
{
    ByteWriter w;
    w.put(cast(uint) lines.length);
    foreach (l; lines)
    {
        w.put(l.flags);
        w.put(l.standing);
    }
    return Packet(Opcode.SMSG_INITIALIZE_FACTIONS, w.data);
}

/// `SMSG_SET_FACTION_VISIBLE`: list entry `id` is shown now.
Packet factionVisible(uint id)
{
    ByteWriter w;
    w.put(id);
    return Packet(Opcode.SMSG_SET_FACTION_VISIBLE, w.data);
}

/// A standing changed, for `factionStanding`.
struct StandingChange
{
    uint id;
    int standing;
}

/// `SMSG_SET_FACTION_STANDING`: the standings changed.
Packet factionStanding(const(StandingChange)[] changes)
{
    ByteWriter w;
    static if (imported!"dmangos.clientversion".isTbc)
        w.put(0.0f); // 2.4.3: the refer-a-friend bonus (CMaNGOS-tbc and OregonCore `ReputationMgr::SendState`)
    static if (imported!"dmangos.clientversion".isWotlk)
        w.put(ubyte(0)); // 3.3.5a: whether to show the reputation effect (the client's `OnSetFactionStanding`)
    w.put(cast(uint) changes.length);
    foreach (c; changes)
    {
        w.put(c.id);
        w.put(c.standing);
    }
    return Packet(Opcode.SMSG_SET_FACTION_STANDING, w.data);
}

/// A faction's forced reaction, for `forcedReactions`.
struct ForcedReaction
{
    uint faction;
    uint rank;
}

/// `SMSG_SET_FORCED_REACTIONS`: every faction whose reaction a spell forces.
Packet forcedReactions(const(ForcedReaction)[] forced)
{
    ByteWriter w;
    w.put(cast(uint) forced.length);
    foreach (f; forced)
    {
        w.put(f.faction);
        w.put(f.rank);
    }
    return Packet(Opcode.SMSG_SET_FORCED_REACTIONS, w.data);
}

/// `CMSG_SET_FACTION_ATWAR`, `CMSG_SET_FACTION_INACTIVE`
struct ClientFactionFlag
{
    uint id;   /// the faction's reputation list index
    ubyte flag; /// set or cleared
}

/// `CMSG_SET_WATCHED_FACTION`: the faction shown on the bar, by its reputation list index (-1: none).
struct ClientSetWatchedFaction
{
    int index;
}
