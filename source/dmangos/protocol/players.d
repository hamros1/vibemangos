/**
 * The world packets of the 1.12 client for other players (docs/PROTOCOL.md). Moved as they were from
 * `dmangos.world.packets`, which imports them publicly while the game modules still name them there.
 */
module dmangos.protocol.players;

import std.bitmanip : nativeToBigEndian, nativeToLittleEndian;
import std.exception : enforce;

import dmangos.bytes;
import dmangos.protocol.packet : ServerPacket;
import dmangos.serialization;
import dmangos.world.crypt : HeaderCrypt, serverHeaderLength;
import dmangos.world.opcodes;
import dmangos.world.packets; // the other groups' types, while they move

// ---------------------------------------------------------------------------
// Other players
// ---------------------------------------------------------------------------

/// `SMSG_DESTROY_OBJECT`: the client forgets an object (a player that left the world).
struct ServerDestroyObject
{
    mixin ServerPacket!(Opcode.SMSG_DESTROY_OBJECT);
    ulong guid;
}

/// `CMSG_SET_SELECTION`
struct ClientSetSelection
{
    ulong guid;
}

/// `SMSG_CHAT_WRONG_FACTION`: a whisper to the other faction.
struct ServerChatWrongFaction
{
    mixin ServerPacket!(Opcode.SMSG_CHAT_WRONG_FACTION);
}

/// `SMSG_CHAT_PLAYER_NOT_FOUND`: a whisper to nobody.
struct ServerChatPlayerNotFound
{
    mixin ServerPacket!(Opcode.SMSG_CHAT_PLAYER_NOT_FOUND);
    @CString string name;
}

/// `CMSG_TEXT_EMOTE`: /wave, /dance, ...
struct ClientTextEmote
{
    uint textEmote; /// `EmotesText.dbc` id
    uint emoteNum;  /// which of the emote's texts
    ulong target;
}

/// `SMSG_EMOTE`: a one-shot animation.
struct ServerEmote
{
    mixin ServerPacket!(Opcode.SMSG_EMOTE);
    uint emote;  /// `Emotes.dbc` id
    ulong guid;
}

/// `SMSG_TEXT_EMOTE`: the text of an emote, in the chat window of those around.
struct ServerTextEmote
{
    mixin ServerPacket!(Opcode.SMSG_TEXT_EMOTE);
    ulong guid;
    uint textEmote;
    uint emoteNum;
    uint targetNameLength; /// with the terminator; 1 for no target
    @CString string targetName;
}
