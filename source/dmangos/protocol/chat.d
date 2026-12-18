/**
 * The chat packets (`SMSG_MESSAGECHAT`) of the 1.12 client (docs/PROTOCOL.md).
 */
module dmangos.protocol.chat;

import dmangos.protocol.packet : ServerPacket;
import dmangos.serialization;
import dmangos.bytes : ByteWriter;
import dmangos.protocol.packet : Packet;
import dmangos.world.session.opcodes : ChatType, Language, Opcode;
import dmangos.clientversion : isTbc;
import dmangos.protocol.packet : packet;

/**
 * `SMSG_MESSAGECHAT` for the message types a player sends, and the server's own (`CHAT_MSG_SYSTEM`, a
 * battleground's): `channel` is the channel's name for `CHAT_MSG_CHANNEL`.
 */
Packet chatPacket(ChatType type, Language language, ulong sender, string text, ubyte chatTag = 0,
    string channel = null) pure @safe
{
    ByteWriter w;
    w.put(cast(ubyte) type); // one byte here, though the client sends it as a uint32
    w.put(cast(uint) language);
    static if (isTbc)
    {
        // 2.4.3 (CMaNGOS-tbc `BuildChatPacket`): the sender and a word (2.1.0's) always; a channel's name; the
        // target (the speaker again for its own say, yell or party line, as 1.12 sends it), the text, the tag.
        w.put(sender);
        w.put(uint(0));
        if (type == ChatType.CHAT_MSG_CHANNEL)
            w.putCString(channel);
        w.put(sender);
        w.put(cast(uint)(text.length + 1));
        w.putCString(text);
        w.put(chatTag);
        return Packet(Opcode.SMSG_MESSAGECHAT, w.data.dup);
    }
    else
    switch (type)
    {
    case ChatType.CHAT_MSG_SAY:
    case ChatType.CHAT_MSG_PARTY:
    case ChatType.CHAT_MSG_YELL:
        w.put(sender);
        w.put(sender);
        break;
    case ChatType.CHAT_MSG_CHANNEL:
        w.putCString(channel);
        w.put(uint(0)); // the speaker's PvP rank
        w.put(sender);
        break;
    default:
        w.put(sender);
        break;
    }
    w.put(cast(uint)(text.length + 1));
    w.putCString(text);
    w.put(chatTag);
    return Packet(Opcode.SMSG_MESSAGECHAT, w.data.dup);
}

/// `SMSG_MESSAGECHAT` for a creature's say, yell, emote or whisper: its name, and whom it addresses.
Packet monsterChatPacket(ChatType type, ulong sender, string name, string text,
    Language language = Language.LANG_UNIVERSAL, ulong target = 0) pure @safe
{
    ByteWriter w;
    w.put(cast(ubyte) type);
    w.put(cast(uint) language);
    static if (isTbc)
    {
        // 2.4.3: the speaker and a word always; its name; the target, and a creature target's name (not kept here:
        // empty); the text, the tag (CMaNGOS-tbc `BuildChatPacket`).
        w.put(sender);
        w.put(uint(0));
        w.put(cast(uint)(name.length + 1));
        w.putCString(name);
        w.put(target);
        // ... not for a player or a pet: the client reads no name for those (the 3.3.5a client's
        // `CGChat::ChatMessageReceived`, baaronz/decomp; CMaNGOS-tbc's `BuildChatPacket` alike).
        import dmangos.world.objects : HighGuid, isPlayerGuid;

        if (target && !isPlayerGuid(target) && (target >> 48) != HighGuid.pet)
        {
            w.put(uint(1));
            w.putCString("");
        }
        w.put(cast(uint)(text.length + 1));
        w.putCString(text);
        w.put(ubyte(0));
        return Packet(Opcode.SMSG_MESSAGECHAT, w.data.dup);
    }
    else
    // Says and yells name their speaker's guid first; emotes and whispers do not.
    if (type == ChatType.CHAT_MSG_MONSTER_SAY || type == ChatType.CHAT_MSG_MONSTER_YELL)
        w.put(sender);
    w.put(cast(uint)(name.length + 1));
    w.putCString(name);
    w.put(target); // the listener
    w.put(cast(uint)(text.length + 1));
    w.putCString(text);
    w.put(ubyte(0));
    return Packet(Opcode.SMSG_MESSAGECHAT, w.data.dup);
}

static if (!isTbc) // (1.12's layout; 2.4.3's and 3.3.5a's differ)
unittest
{
    // Say: the type (uint8), language, the sender twice, length with the
    // terminator, text, tag.
    const say = chatPacket(ChatType.CHAT_MSG_SAY, Language.LANG_COMMON, 7, "hi").body_;
    assert(say.length == 1 + 4 + 8 + 8 + 4 + 3 + 1);
    assert(say[0] == 0 && say[1 .. 5] == [7, 0, 0, 0] && say[5] == 7);
    assert(say[21 .. 25] == [3, 0, 0, 0] && say[25 .. 28] == ['h', 'i', 0]);
    assert(chatPacket(ChatType.CHAT_MSG_EMOTE, Language.LANG_UNIVERSAL, 7, "waves").body_.length == 1 + 4 + 8 + 4 + 6 + 1);
    // A channel message: the channel's name and the rank before the sender.
    const inChannel = chatPacket(ChatType.CHAT_MSG_CHANNEL, Language.LANG_COMMON, 7, "hi", 0, "world").body_;
    assert(inChannel[5 .. 11] == "world\0" && inChannel[11 .. 15] == [0, 0, 0, 0] && inChannel[15] == 7);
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

/// `SMSG_TEXT_EMOTE`: `guid`'s text emote (`textEmote`, `emoteNum`) at the target named `target` ("" for none).
Packet textEmote(ulong guid, uint emote, uint emoteNum, string target)
{
    return packet(ServerTextEmote(guid, emote, emoteNum,
        cast(uint) target.length + 1, target));
}

/// `CMSG_EMOTE`
struct ClientEmote
{
    uint emote;
}
