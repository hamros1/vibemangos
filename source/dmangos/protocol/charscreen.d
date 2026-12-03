/**
 * The world packets of the 1.12 client for the character screen (docs/PROTOCOL.md). Moved as they were from
 * `dmangos.world.session.packets`, which imports them publicly while the game modules still name them there.
 */
module dmangos.protocol.charscreen;

import std.bitmanip : nativeToBigEndian, nativeToLittleEndian;
import std.exception : enforce;

import dmangos.bytes;
import dmangos.protocol.packet : Packet, ServerPacket;
import dmangos.serialization;
import dmangos.world.session.crypt : HeaderCrypt, serverHeaderLength;
import dmangos.world.session.opcodes;
import dmangos.world.session.packets; // the other groups' types, while they move

// ---------------------------------------------------------------------------
// Character screen
// ---------------------------------------------------------------------------

/// Number of equipment entries in a character list entry: the equipment slots and the first bag slot (1.12, 2.4.3);
/// 3.3.5a's every bag slot too, 23 (the 3.3.5a client's `RealmConnection::HandleCharEnum`, baaronz/decomp).
enum characterListEquipmentSlots = imported!"dmangos.clientversion".isWotlk ? 23 : 20;

/// The most characters a 1.12 client accepts in its list.
enum maxCharactersPerRealm = 10;

/// What one equipment slot looks like on the character screen.
struct EquipmentDisplay
{
    uint displayId;
    ubyte inventoryType;
    /// 2.4.3: the glow of its enchantment (`SpellItemEnchantment`'s aura id; CMaNGOS-tbc `BuildEnumData`); 0 for
    /// now: the 2.4.3 enchantments are not loaded yet.
    static if (imported!"dmangos.clientversion".isTbc)
        uint enchantAura;
}

static assert(wireSize!EquipmentDisplay == (imported!"dmangos.clientversion".isTbc ? 9 : 5));

/// One character in `SMSG_CHAR_ENUM`.
struct CharacterEntry
{
    ulong guid;
    @CString string name;
    ubyte race;
    ubyte classId;
    ubyte gender;
    ubyte skin;
    ubyte face;
    ubyte hairStyle;
    ubyte hairColor;
    ubyte facialHair;
    ubyte level;
    uint zone;
    uint map;
    float x = 0;
    float y = 0;
    float z = 0;
    uint guildId;
    uint flags;          /// `CharacterFlags`
    static if (imported!"dmangos.clientversion".isWotlk)
        uint customizationFlags; /// 3.3.5a (the client's `HandleCharEnum`): a customization, faction or race change
                                 /// asked for at login (none: 0)
    ubyte firstLogin;
    uint petDisplayId;
    uint petLevel;
    uint petFamily;
    EquipmentDisplay[characterListEquipmentSlots] equipment;
}

/// `SMSG_CHAR_ENUM`
struct ServerCharEnum
{
    mixin ServerPacket!(Opcode.SMSG_CHAR_ENUM);
    @LengthPrefix!ubyte CharacterEntry[] characters;
}

/// `CMSG_CHAR_CREATE`
struct ClientCharCreate
{
    @CString string name;
    ubyte race;
    ubyte classId;
    ubyte gender;
    ubyte skin;
    ubyte face;
    ubyte hairStyle;
    ubyte hairColor;
    ubyte facialHair;
    ubyte outfitId;
}

/// `SMSG_CHAR_CREATE`; the code is a `CharacterResponse` or, for name problems, a `CharNameResult`.
struct ServerCharCreate
{
    mixin ServerPacket!(Opcode.SMSG_CHAR_CREATE);
    ubyte result;
}

/// `CMSG_CHAR_DELETE`
struct ClientCharDelete
{
    ulong guid;
}

/// `SMSG_CHAR_DELETE`
struct ServerCharDelete
{
    mixin ServerPacket!(Opcode.SMSG_CHAR_DELETE);
    CharacterResponse result;
}

/// `CMSG_PLAYER_LOGIN`
struct ClientPlayerLogin
{
    ulong guid;
}

/// `SMSG_CHARACTER_LOGIN_FAILED`
struct ServerCharacterLoginFailed
{
    mixin ServerPacket!(Opcode.SMSG_CHARACTER_LOGIN_FAILED);
    CharacterLoginFailure reason;
}

/// `SMSG_CHAR_RENAME`: the rename's `result`; on success the character and its new name.
Packet charRename(ubyte result, bool success, ulong guid, string name)
{
    ByteWriter w;
    w.put(result);
    if (success)
    {
        w.put(guid);
        w.putCString(name);
    }
    return Packet(Opcode.SMSG_CHAR_RENAME, w.data);
}

/// `CMSG_CHAR_RENAME`
struct ClientCharRename
{
    ulong guid;
    @CString string name;
}
