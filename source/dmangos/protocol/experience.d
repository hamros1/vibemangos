/**
 * The world packets of the 1.12 client for experience (docs/PROTOCOL.md). Moved as they were from
 * `dmangos.world.session.packets`, which imports them publicly while the game modules still name them there.
 */
module dmangos.protocol.experience;

import std.bitmanip : nativeToBigEndian, nativeToLittleEndian;
import std.exception : enforce;

import dmangos.bytes;
import dmangos.protocol.packet : Packet, ServerPacket;
import dmangos.serialization;
import dmangos.world.session.crypt : HeaderCrypt, serverHeaderLength;
import dmangos.world.session.opcodes;
import dmangos.world.session.packets; // the other groups' types, while they move

// ---------------------------------------------------------------------------
// Experience
// ---------------------------------------------------------------------------

/// `SMSG_LOG_XPGAIN` for experience not from a kill ("You gain N experience").
struct ServerLogXpGain
{
    mixin ServerPacket!(Opcode.SMSG_LOG_XPGAIN);
    ulong victim;       /// 0: not a kill
    uint amount;        /// with the rested bonus
    ubyte kind = 1;     /// 0 a kill, 1 anything else
    static if (imported!"dmangos.clientversion".isTbc)
        ubyte referAFriend; /// 2.4.3 (CMaNGOS-tbc and OregonCore `Player::GiveXP`)
}

/// `SMSG_EXPLORATION_EXPERIENCE`: "Discovered AREA: N experience gained".
struct ServerExplorationExperience
{
    mixin ServerPacket!(Opcode.SMSG_EXPLORATION_EXPERIENCE);
    uint area;
    uint experience;
}

/// `SMSG_LEVELUP_INFO`: the level reached and what it added.
struct ServerLevelUpInfo
{
    mixin ServerPacket!(Opcode.SMSG_LEVELUP_INFO);
    uint level;
    uint health;
    uint[5] powers;
    uint[5] stats;
}

/// `SMSG_SET_REST_START`
struct ServerSetRestStart
{
    mixin ServerPacket!(Opcode.SMSG_SET_REST_START);
    uint unknown;
}

/// `SMSG_LOG_XPGAIN` of a kill: the victim, the whole gain, the gain without the rest bonus, the group's rate.
Packet killXpGain(ulong victim, uint total, uint withoutRest, float groupRate)
{
    ByteWriter w;
    w.put(victim);
    w.put(total);
    w.put(ubyte(0));
    w.put(withoutRest);
    w.put(groupRate);
    static if (imported!"dmangos.clientversion".isTbc)
        w.put(ubyte(0)); // 2.4.3: refer-a-friend
    return Packet(Opcode.SMSG_LOG_XPGAIN, w.data);
}
