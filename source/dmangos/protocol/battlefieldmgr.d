/**
 * 3.3.5a's battlefield manager: the queue for a battle fought in the open world (Wintergrasp), its invitations and
 * its way in and out. The layouts are the client's (baaronz/decomp `BattlefieldInfo.cpp`, the `Packet_SMSG_
 * BATTLEFIELD_MGR_*` handlers and `CGBattlefieldInfo::BattlefieldMgr*`). The client keeps one such queue
 * (`m_worldPvPQueues[1]`), by the battle's id, which it only hands back.
 */
module dmangos.protocol.battlefieldmgr;

import dmangos.bytes : ByteWriter;
import dmangos.protocol.packet : Packet;
import dmangos.world.session.opcodes : Opcode;

/// `CMSG_BATTLEFIELD_MGR_QUEUE_REQUEST`, `CMSG_BATTLEFIELD_MGR_EXIT_REQUEST`: the battle.
struct ClientBattlefieldMgrBattle
{
    uint battle;
}

/// `CMSG_BATTLEFIELD_MGR_QUEUE_INVITE_RESPONSE`, `CMSG_BATTLEFIELD_MGR_ENTRY_INVITE_RESPONSE`: the battle, and the
/// answer.
struct ClientBattlefieldMgrAnswer
{
    uint battle;
    ubyte accepted;
}

/// Why a player is out of a battle or its queue (`SMSG_BATTLEFIELD_MGR_EJECTED`): the client forgets the queue for
/// 1, 2, 4, 5 and 7 to 11, and tells its frame whether it was 8 (TrinityCore's names: 1 closed, 8 left).
enum EjectReason : ubyte
{
    closed = 1,
    left = 8,
}

/// `SMSG_BATTLEFIELD_MGR_QUEUE_INVITE`: queue for the battle to come? (`warmup`: before it begins).
Packet battlefieldQueueInvite(uint battle, bool warmup)
{
    ByteWriter w;
    w.put(battle);
    w.put(ubyte(warmup));
    return Packet(Opcode.SMSG_BATTLEFIELD_MGR_QUEUE_INVITE, w.data);
}

/// `SMSG_BATTLEFIELD_MGR_QUEUE_REQUEST_RESPONSE`: the queue answered for area `area`: queued, or not; whether it
/// was full (the client's "logging in": not full); whether the battle is yet to begin.
Packet battlefieldQueueResponse(uint battle, uint area, bool queued, bool full, bool warmup)
{
    ByteWriter w;
    w.put(battle);
    w.put(area);
    w.put(ubyte(queued));
    w.put(ubyte(!full));
    w.put(ubyte(warmup));
    return Packet(Opcode.SMSG_BATTLEFIELD_MGR_QUEUE_REQUEST_RESPONSE, w.data);
}

/// `SMSG_BATTLEFIELD_MGR_ENTRY_INVITE`: into the battle in area `area`, if answered before `until` (Unix time, as
/// the client's UI time counts).
Packet battlefieldEntryInvite(uint battle, uint area, uint until)
{
    ByteWriter w;
    w.put(battle);
    w.put(area);
    w.put(until);
    return Packet(Opcode.SMSG_BATTLEFIELD_MGR_ENTRY_INVITE, w.data);
}

/// `SMSG_BATTLEFIELD_MGR_ENTERED`: in the battle (invited; on the attacking side; its away status cleared).
Packet battlefieldEntered(uint battle, bool invited, bool attacking, bool clearedAway)
{
    ByteWriter w;
    w.put(battle);
    w.put(ubyte(invited));
    w.put(ubyte(attacking));
    w.put(ubyte(clearedAway));
    return Packet(Opcode.SMSG_BATTLEFIELD_MGR_ENTERED, w.data);
}

/// `SMSG_BATTLEFIELD_MGR_EJECT_PENDING`: out soon (`remove`: out of the queue too).
Packet battlefieldEjectPending(uint battle, bool remove)
{
    ByteWriter w;
    w.put(battle);
    w.put(ubyte(remove));
    return Packet(Opcode.SMSG_BATTLEFIELD_MGR_EJECT_PENDING, w.data);
}

/// `SMSG_BATTLEFIELD_MGR_EJECTED`: out, and why; whether the battle is under way; whether the player was moved.
Packet battlefieldEjected(uint battle, EjectReason reason, bool battling, bool relocated)
{
    ByteWriter w;
    w.put(battle);
    w.put(cast(ubyte) reason);
    w.put(ubyte(battling ? 2 : 0));
    w.put(ubyte(relocated));
    return Packet(Opcode.SMSG_BATTLEFIELD_MGR_EJECTED, w.data);
}

unittest
{
    assert(battlefieldQueueInvite(1, true).body_ == [1, 0, 0, 0, 1]);
    assert(battlefieldQueueResponse(1, 4197, true, false, true).body_ == [1, 0, 0, 0, 0x65, 0x10, 0, 0, 1, 1, 1]);
    assert(battlefieldEntryInvite(1, 4197, 0x01020304).body_ == [1, 0, 0, 0, 0x65, 0x10, 0, 0, 4, 3, 2, 1]);
    assert(battlefieldEntered(1, true, false, false).body_ == [1, 0, 0, 0, 1, 0, 0]);
    assert(battlefieldEjectPending(1, true).body_ == [1, 0, 0, 0, 1]);
    assert(battlefieldEjected(1, EjectReason.left, true, false).body_ == [1, 0, 0, 0, 8, 2, 0]);
}
