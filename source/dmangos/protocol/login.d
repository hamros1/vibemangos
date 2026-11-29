/**
 * The world packets of the 1.12 client for entering the world (docs/PROTOCOL.md). Moved as they were from
 * `dmangos.world.packets`, which imports them publicly while the game modules still name them there.
 */
module dmangos.protocol.login;

import std.bitmanip : nativeToBigEndian, nativeToLittleEndian;
import std.exception : enforce;

import dmangos.bytes;
import dmangos.protocol.packet : ServerPacket;
import dmangos.serialization;
import dmangos.world.crypt : HeaderCrypt, serverHeaderLength;
import dmangos.world.opcodes;
import dmangos.world.packets; // the other groups' types, while they move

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

/// `SMSG_SET_REST_START`
struct ServerSetRestStart
{
    mixin ServerPacket!(Opcode.SMSG_SET_REST_START);
    uint unknown;
}

/// `SMSG_BINDPOINTUPDATE`: where the hearthstone leads.
struct ServerBindPointUpdate
{
    mixin ServerPacket!(Opcode.SMSG_BINDPOINTUPDATE);
    float x = 0;
    float y = 0;
    float z = 0;
    uint map;
    uint zone;
}

/// `SMSG_TUTORIAL_FLAGS`: 256 bits, one per tutorial seen.
struct ServerTutorialFlags
{
    mixin ServerPacket!(Opcode.SMSG_TUTORIAL_FLAGS);
    uint[8] flags;
}

/// One spellbook entry of `SMSG_INITIAL_SPELLS`.
struct InitialSpell
{
    ushort spell;
    ushort unknown; /// "it's not slot id"
}

/// One cooldown of `SMSG_INITIAL_SPELLS`.
struct InitialCooldown
{
    ushort spell;
    ushort item;
    ushort category;
    uint spellMs;    /// the spell's own cooldown left (0 when its category's is given)
    uint categoryMs; /// its category's cooldown left
}

/// `SMSG_INITIAL_SPELLS`: the spellbook and the cooldowns running.
struct ServerInitialSpells
{
    mixin ServerPacket!(Opcode.SMSG_INITIAL_SPELLS);
    ubyte unknown;
    @LengthPrefix!ushort InitialSpell[] spells;
    @LengthPrefix!ushort InitialCooldown[] cooldowns;
}

/// `SMSG_ACTION_BUTTONS`: 120 packed buttons.
struct ServerActionButtons
{
    mixin ServerPacket!(Opcode.SMSG_ACTION_BUTTONS);
    uint[120] buttons;
}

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

/// `SMSG_LOGIN_SETTIMESPEED`
struct ServerLoginSetTimeSpeed
{
    mixin ServerPacket!(Opcode.SMSG_LOGIN_SETTIMESPEED);
    uint gameTime;              /// the game time, packed into the client's date bit fields
    float speed = 0.01666667f;  /// game minutes per real second, as the client expects
}

/// `SMSG_FRIEND_LIST`, empty.
struct ServerFriendList
{
    mixin ServerPacket!(Opcode.SMSG_FRIEND_LIST);
    ubyte count;
}

/// `SMSG_IGNORE_LIST`, empty.
struct ServerIgnoreList
{
    mixin ServerPacket!(Opcode.SMSG_IGNORE_LIST);
    ubyte count;
}

/// `SMSG_INIT_WORLD_STATES`, without any world states (those with some are written by `sendInitWorldStates`).
struct ServerInitWorldStates
{
    mixin ServerPacket!(Opcode.SMSG_INIT_WORLD_STATES);
    uint map;
    uint zone;
    ushort count;
}

/// `SMSG_SET_PROFICIENCY`
struct ServerSetProficiency
{
    mixin ServerPacket!(Opcode.SMSG_SET_PROFICIENCY);
    ubyte itemClass;
    uint subClassMask;
}

/// `SMSG_TRIGGER_CINEMATIC`: the race's intro.
struct ServerTriggerCinematic
{
    mixin ServerPacket!(Opcode.SMSG_TRIGGER_CINEMATIC);
    uint sequence;
}

/// `SMSG_UPDATE_OBJECT`; the body is built by `dmangos.world.objects.UpdateData`.
struct ServerUpdateObject
{
    mixin ServerPacket!(Opcode.SMSG_UPDATE_OBJECT);
    @Remainder ubyte[] body_;
}

/// `SMSG_COMPRESSED_UPDATE_OBJECT`
struct ServerCompressedUpdateObject
{
    mixin ServerPacket!(Opcode.SMSG_COMPRESSED_UPDATE_OBJECT);
    @Remainder ubyte[] body_;
}
