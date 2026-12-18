/**
 * The 1.12 client's flight master packets (docs/PROTOCOL.md): a node's status, a node learned, the map of the known
 * nodes, a flight's start or refusal.
 */
module dmangos.protocol.taxi;

import dmangos.serialization;
import dmangos.bytes : ByteWriter;
import dmangos.protocol.packet : Packet;
import dmangos.protocol.opcodes : Opcode;
import dmangos.clientversion : isTbc, isWotlk;

/// Words of a character's flight-path mask, a bit a node (2.4.3: 16, CMaNGOS-tbc `TaxiMaskSize`).
enum taxiMaskSize = isTbc ? 16 : 8;

/// `SMSG_TAXINODE_STATUS`: whether the player knows flight master `npc`'s node.
Packet taxiNodeStatus(ulong npc, bool known)
{
    ByteWriter w;
    w.put(npc);
    w.put(ubyte(known));
    return Packet(Opcode.SMSG_TAXINODE_STATUS, w.data);
}

/// `SMSG_NEW_TAXI_PATH`: a node was learned.
Packet newTaxiPath()
{
    return Packet(Opcode.SMSG_NEW_TAXI_PATH, null);
}

/**
 * `SMSG_SHOWTAXINODES`: the map at flight master `npc`, at node `node`, with the nodes known (`mask`, a bit each).
 * 3.3.5a's client reads as many 64-bit words as its highest node needs (`CGTaxiMap::InitializeGame`, baaronz/decomp:
 * TaxiNodes.dbc's 440, so 7), which is 14 of ours; the rest of ours is kept, never sent.
 */
Packet showTaxiNodes(ulong npc, uint node, const uint[taxiMaskSize] mask)
{
    enum size_t sent = isWotlk ? 14 : taxiMaskSize;
    ByteWriter w;
    w.put(1u);
    w.put(npc);
    w.put(node);
    foreach (value; mask[0 .. sent])
        w.put(value);
    return Packet(Opcode.SMSG_SHOWTAXINODES, w.data);
}

/// `SMSG_ACTIVATETAXIREPLY`: the flight starts (0), or why not.
Packet activateTaxiReply(uint reply)
{
    ByteWriter w;
    w.put(reply);
    return Packet(Opcode.SMSG_ACTIVATETAXIREPLY, w.data);
}

/// `CMSG_ACTIVATETAXI`: a flight from one node to the next.
struct ClientActivateTaxi
{
    ulong flightMaster;
    uint[2] nodes;
}

/// `CMSG_ACTIVATETAXIEXPRESS`: a flight over several nodes.
struct ClientActivateTaxiExpress
{
    ulong flightMaster;
    static if (!isWotlk)
        uint totalCost; /// the client's (3.3.5a sends none: TrinityCore 3.3.5 `HandleActivateTaxiExpressOpcode`)
    @LengthPrefix!uint uint[] nodes;
}
