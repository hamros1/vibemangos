/**
 * The world packets of the 1.12 client for what GM commands change: speeds, rooting, spells learned, levels, ... (docs/PROTOCOL.md). Moved as they were from
 * `dmangos.world.packets`, which imports them publicly while the game modules still name them there.
 */
module dmangos.protocol.gm;

import std.bitmanip : nativeToBigEndian, nativeToLittleEndian;
import std.exception : enforce;

import dmangos.bytes;
import dmangos.protocol.packet : ServerPacket;
import dmangos.serialization;
import dmangos.world.crypt : HeaderCrypt, serverHeaderLength;
import dmangos.world.opcodes;
import dmangos.world.packets; // the other groups' types, while they move

// ---------------------------------------------------------------------------
// What GM commands change (speeds, rooting, learning spells, levels, ...)
// ---------------------------------------------------------------------------

/// The orders that only name the player and count: `SMSG_FORCE_MOVE_ROOT`, `SMSG_FORCE_MOVE_UNROOT`,
/// `SMSG_MOVE_WATER_WALK`, `SMSG_MOVE_LAND_WALK`. The client acknowledges each.
struct ServerMovementOrder(Opcode code)
{
    mixin ServerPacket!code;
    @PackedGuid ulong guid;
    uint counter;
}

/// `SMSG_FORCE_*_SPEED_CHANGE`: the player's own speed.
struct ServerForceSpeedChange(Opcode code)
{
    mixin ServerPacket!code;
    @PackedGuid ulong guid;
    uint counter;
    float speed = 0;
}

/// `SMSG_MOVE_KNOCK_BACK`
struct ServerKnockBack
{
    mixin ServerPacket!(Opcode.SMSG_MOVE_KNOCK_BACK);
    @PackedGuid ulong guid;
    uint counter;
    float cos = 0;
    float sin = 0;
    float horizontalSpeed = 0;
    float verticalSpeed = 0;
}

/// `SMSG_LEARNED_SPELL`
struct ServerLearnedSpell
{
    mixin ServerPacket!(Opcode.SMSG_LEARNED_SPELL);
    uint spell;
}

/// `SMSG_REMOVED_SPELL`
struct ServerRemovedSpell
{
    mixin ServerPacket!(Opcode.SMSG_REMOVED_SPELL);
    ushort spell;
}

/// `SMSG_ITEM_PUSH_RESULT`: "You receive item: ..."
struct ServerItemPushResult
{
    mixin ServerPacket!(Opcode.SMSG_ITEM_PUSH_RESULT);
    ulong player;
    uint received;      /// 0 looted, 1 from an NPC
    uint created;       /// 0 received, 1 created
    uint showInChat = 1;
    ubyte bag;          /// the bag's slot, or 255 for the player's own slots
    uint slot;          /// `uint.max` when added to a stack
    uint entry;
    uint suffixFactor;
    int randomPropertyId;
    uint count;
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

/// `ServerMessageType`
enum ServerMessageType : uint
{
    shutdownTime = 1,
    restartTime = 2,
    text = 3,
    shutdownCancelled = 4,
    restartCancelled = 5,
}

/// `SMSG_SERVER_MESSAGE`: a red message in the middle of the screen, such as a shutdown countdown.
struct ServerServerMessage
{
    mixin ServerPacket!(Opcode.SMSG_SERVER_MESSAGE);
    ServerMessageType type;
    @CString string text;
}

/// `SMSG_UPDATE_WORLD_STATE`
struct ServerUpdateWorldState
{
    mixin ServerPacket!(Opcode.SMSG_UPDATE_WORLD_STATE);
    uint state;
    uint value;
}

/// `SMSG_SUMMON_REQUEST`: someone offers to summon the player.
struct ServerSummonRequest
{
    mixin ServerPacket!(Opcode.SMSG_SUMMON_REQUEST);
    ulong summoner;
    uint zone;
    uint timeoutMs;
}

/// `CMSG_SUMMON_RESPONSE`: the player accepts a summon (1.12 sends nothing when it declines).
struct ClientSummonResponse
{
    ulong summoner;
}

/// `SMSG_PLAY_SOUND`
struct ServerPlaySound
{
    mixin ServerPacket!(Opcode.SMSG_PLAY_SOUND);
    uint sound;
}

static assert(wireSize!ServerItemPushResult == 8 + 4 * 3 + 1 + 4 * 5);
static assert(wireSize!ServerLevelUpInfo == 48);

static assert(wireSize!ServerNewWorld == 20);
static assert(wireSize!ClientWorldTeleport == 24);
static assert(wireSize!ClientLootMethod == 16);
static assert(wireSize!ServerRandomRoll == 20);

static assert(wireSize!ServerAccountDataTimes == 128);
static assert(wireSize!ServerInitializeFactions == 4 + 64 * 5);
static assert(wireSize!ServerActionButtons == 480);
