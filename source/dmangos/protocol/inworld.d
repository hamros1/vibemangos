/**
 * The world packets of the 1.12 client for what a player in the world asks and is told: queries, stand state, action bars, tutorials, ... (docs/PROTOCOL.md). Moved as they were from
 * `dmangos.world.packets`, which imports them publicly while the game modules still name them there.
 */
module dmangos.protocol.inworld;

import std.bitmanip : nativeToBigEndian, nativeToLittleEndian;
import std.exception : enforce;

import dmangos.bytes;
import dmangos.protocol.packet : ServerPacket;
import dmangos.serialization;
import dmangos.world.crypt : HeaderCrypt, serverHeaderLength;
import dmangos.world.opcodes;
import dmangos.world.packets; // the other groups' types, while they move

// ---------------------------------------------------------------------------
// In the world
// ---------------------------------------------------------------------------

/// `CMSG_NAME_QUERY`
struct ClientNameQuery
{
    ulong guid;
}

/// `SMSG_NAME_QUERY_RESPONSE`
struct ServerNameQueryResponse
{
    mixin ServerPacket!(Opcode.SMSG_NAME_QUERY_RESPONSE);
    ulong guid;
    @CString string name;
    @CString string realm; /// empty: this realm
    uint race;
    uint gender;
    uint classId;
}

/// `CMSG_ITEM_QUERY_SINGLE`
struct ClientItemQuerySingle
{
    uint entry;
    ulong guid;
}

/// `SMSG_ITEM_QUERY_SINGLE_RESPONSE`; the body is built by `dmangos.world.queries`.
struct ServerItemQueryResponse
{
    mixin ServerPacket!(Opcode.SMSG_ITEM_QUERY_SINGLE_RESPONSE);
    @Remainder ubyte[] body_;
}

/// `CMSG_CREATURE_QUERY`, `CMSG_GAMEOBJECT_QUERY`
struct ClientObjectQuery
{
    uint entry;
    ulong guid;
}

/// `SMSG_CREATURE_QUERY_RESPONSE`, built by `queries.creatureQueryResponse`.
struct ServerCreatureQueryResponse
{
    mixin ServerPacket!(Opcode.SMSG_CREATURE_QUERY_RESPONSE);
    @Remainder ubyte[] body_;
}

/// `SMSG_GAMEOBJECT_QUERY_RESPONSE`, built by `queries.gameObjectQueryResponse`.
struct ServerGameObjectQueryResponse
{
    mixin ServerPacket!(Opcode.SMSG_GAMEOBJECT_QUERY_RESPONSE);
    @Remainder ubyte[] body_;
}

/// `SMSG_NOTIFICATION`: a message in the middle of the screen.
struct ServerNotification
{
    mixin ServerPacket!(Opcode.SMSG_NOTIFICATION);
    @CString string text;
}

/// `SMSG_QUERY_TIME_RESPONSE`
struct ServerQueryTimeResponse
{
    mixin ServerPacket!(Opcode.SMSG_QUERY_TIME_RESPONSE);
    uint unixTime;
}

/// `SMSG_PLAYED_TIME`
struct ServerPlayedTime
{
    mixin ServerPacket!(Opcode.SMSG_PLAYED_TIME);
    uint total;
    uint level;
}

/// `CMSG_STANDSTATECHANGE`
struct ClientStandStateChange
{
    uint state;
}

/// `SMSG_STANDSTATE_UPDATE`
struct ServerStandStateUpdate
{
    mixin ServerPacket!(Opcode.SMSG_STANDSTATE_UPDATE);
    ubyte state;
}

/// `CMSG_SET_ACTION_BUTTON`
struct ClientSetActionButton
{
    ubyte button;
    uint packed; /// action | type << 24; 0 clears the button
}

/// `CMSG_SET_ACTIONBAR_TOGGLES`
struct ClientSetActionBarToggles
{
    ubyte toggles;
}

/// `CMSG_TUTORIAL_FLAG`
struct ClientTutorialFlag
{
    uint flag;
}

/// `CMSG_ZONEUPDATE`
struct ClientZoneUpdate
{
    uint zone;
}

/// `SMSG_LOGOUT_RESPONSE`
struct ServerLogoutResponse
{
    mixin ServerPacket!(Opcode.SMSG_LOGOUT_RESPONSE);
    uint reason;   /// 0 = can log out
    ubyte instant; /// 1 = no 20-second countdown
}

/// `SMSG_LOGOUT_COMPLETE`: back to the character screen.
struct ServerLogoutComplete
{
    mixin ServerPacket!(Opcode.SMSG_LOGOUT_COMPLETE);
}

/// `SMSG_LOGOUT_CANCEL_ACK`
struct ServerLogoutCancelAck
{
    mixin ServerPacket!(Opcode.SMSG_LOGOUT_CANCEL_ACK);
}
