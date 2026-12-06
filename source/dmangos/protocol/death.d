/**
 * The 1.12 client's death packets (docs/PROTOCOL.md): where the corpse is, when it may be reclaimed, a resurrection
 * offered, the corpse skinned.
 */
module dmangos.protocol.death;

import dmangos.serialization;
import dmangos.bytes : ByteWriter;
import dmangos.protocol.packet : Packet;
import dmangos.world.session.opcodes : Opcode;

/// `SMSG_CORPSE_RECLAIM_DELAY`: the corpse may be reclaimed in `ms`.
Packet corpseReclaimDelay(uint ms)
{
    ByteWriter w;
    w.put(ms);
    return Packet(Opcode.SMSG_CORPSE_RECLAIM_DELAY, w.data);
}

/**
 * 2.4.3's `SMSG_DEATH_RELEASE_LOC`: the graveyard a ghost was sent to (its map and place), for the map's spirit
 * healer mark (the cores': CMaNGOS-tbc and TrinityCore 3.3.5 `RepopAtGraveyard`).
 */
Packet deathReleaseLocation(uint map, float x, float y, float z)
{
    ByteWriter w;
    w.put(map);
    w.put(x);
    w.put(y);
    w.put(z);
    return Packet(Opcode.SMSG_DEATH_RELEASE_LOC, w.data);
}

/// `MSG_CORPSE_QUERY` without a corpse.
Packet noCorpse()
{
    return Packet(Opcode.MSG_CORPSE_QUERY, [ubyte(0)]);
}

/// `MSG_CORPSE_QUERY`: where to find the corpse on the map (`map`, `x`, `y`, `z`: its instance's entrance when it lies
/// in one) and the map it lies on.
Packet corpseQuery(int map, float x, float y, float z, uint corpseMap)
{
    ByteWriter w;
    w.put(ubyte(1));
    w.put(map);
    w.put(x);
    w.put(y);
    w.put(z);
    w.put(corpseMap);
    return Packet(Opcode.MSG_CORPSE_QUERY, w.data);
}

/// `SMSG_RESURRECT_REQUEST`: `caster` (`name`) offers a resurrection; `waitForTimer`: once the client's delay is up.
Packet resurrectRequest(ulong caster, string name, bool waitForTimer)
{
    ByteWriter w;
    w.put(caster);
    w.put(cast(uint)(name.length + 1)); // the name's length with its end: a player's is not sent, a creature's is
    w.putCString(name);
    w.put(ubyte(0)); // not a spirit healer
    w.put(ubyte(waitForTimer ? 1 : 0));
    return Packet(Opcode.SMSG_RESURRECT_REQUEST, w.data);
}

/// `SMSG_PLAYER_SKINNED`: the corpse was skinned (looted for insignia); `repop`: released to the graveyard.
Packet playerSkinned(bool repop)
{
    return Packet(Opcode.SMSG_PLAYER_SKINNED, [ubyte(repop)]);
}

/// `CMSG_RESURRECT_RESPONSE`
struct ClientResurrectResponse
{
    ulong from;
    ubyte accept; /// 0: declined
}
