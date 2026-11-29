/**
 * The 1.12 client's reputation packets: the faction list (docs/PROTOCOL.md).
 */
module dmangos.protocol.reputation;

import std.bitmanip : nativeToBigEndian, nativeToLittleEndian;
import std.exception : enforce;

import dmangos.bytes;
import dmangos.protocol.packet : Packet, ServerPacket;
import dmangos.serialization;
import dmangos.world.opcodes;
import dmangos.world.packets; // the other groups' types

/// Reputation list entries (64 in 1.12).
enum reputationListSize = 64;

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
