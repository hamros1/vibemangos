/**
 * The world packets of the 1.12 client for entering the world (docs/PROTOCOL.md). Moved as they were from
 * `dmangos.world.session.packets`, which imports them publicly while the game modules still name them there.
 */
module dmangos.protocol.login;

import std.bitmanip : nativeToBigEndian, nativeToLittleEndian;
import std.exception : enforce;

import dmangos.bytes;
import dmangos.protocol.packet : ServerPacket;
import dmangos.serialization;
import dmangos.world.session.crypt : HeaderCrypt, serverHeaderLength;
import dmangos.world.session.opcodes;
import dmangos.world.session.packets; // the other groups' types, while they move

// ---------------------------------------------------------------------------
// Entering the world
// ---------------------------------------------------------------------------

/// `SMSG_LOGIN_VERIFY_WORLD`: the client starts loading the map.
struct ServerLoginVerifyWorld
{
    mixin ServerPacket!(Opcode.SMSG_LOGIN_VERIFY_WORLD);
    uint map;
    float x = 0;
    float y = 0;
    float z = 0;
    float orientation = 0;
}

/// Account data types.
enum accountDataTypes = 8;

/// `SMSG_ACCOUNT_DATA_TIMES`: an MD5 per account data type; zero means "none stored".
struct ServerAccountDataTimes
{
    mixin ServerPacket!(Opcode.SMSG_ACCOUNT_DATA_TIMES);
    ubyte[16][accountDataTypes] digests;
}

/// `SMSG_EXPECTED_SPAM_RECORDS`
struct ServerExpectedSpamRecords
{
    mixin ServerPacket!(Opcode.SMSG_EXPECTED_SPAM_RECORDS);
    @LengthPrefix!uint CStringValue[] records;
}

/// A null-terminated string as an array element.
struct CStringValue
{
    @CString string text;
}

/// `SMSG_LOGIN_SETTIMESPEED`
struct ServerLoginSetTimeSpeed
{
    mixin ServerPacket!(Opcode.SMSG_LOGIN_SETTIMESPEED);
    uint gameTime;              /// the game time, packed into the client's date bit fields
    float speed = 0.01666667f;  /// game minutes per real second, as the client expects
}

/// `SMSG_TRIGGER_CINEMATIC`: the race's intro.
struct ServerTriggerCinematic
{
    mixin ServerPacket!(Opcode.SMSG_TRIGGER_CINEMATIC);
    uint sequence;
}

