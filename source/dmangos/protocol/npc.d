/**
 * The world packets of the 1.12 client for NPCs: gossip, trainers, vendors, binders (docs/PROTOCOL.md). Moved as they were from
 * `dmangos.world.packets`, which imports them publicly while the game modules still name them there.
 */
module dmangos.protocol.npc;

import std.bitmanip : nativeToBigEndian, nativeToLittleEndian;
import std.exception : enforce;

import dmangos.bytes;
import dmangos.protocol.packet : ServerPacket;
import dmangos.serialization;
import dmangos.world.crypt : HeaderCrypt, serverHeaderLength;
import dmangos.world.opcodes;
import dmangos.world.packets; // the other groups' types, while they move

// ---------------------------------------------------------------------------
// NPCs: gossip, trainers, vendors, binders
// ---------------------------------------------------------------------------

/// The NPC a player talks to: `CMSG_GOSSIP_HELLO`, `CMSG_BANKER_ACTIVATE`, `CMSG_BINDER_ACTIVATE`,
/// `CMSG_TRAINER_LIST`, `CMSG_LIST_INVENTORY`.
struct ClientNpcGuid
{
    ulong guid;
}

/// `CMSG_GOSSIP_SELECT_OPTION`; a coded option is followed by the code typed.
struct ClientGossipSelectOption
{
    ulong guid;
    uint option;
    @Remainder ubyte[] code;
}

/// One line of a gossip menu.
struct GossipMessageItem
{
    uint index;
    ubyte icon;
    ubyte coded;           /// the client asks for a code before selecting it
    @CString string message;
}

/// One quest offered in a gossip menu.
struct GossipQuestItem
{
    uint quest;
    uint icon;
    int level;
    @CString string title;
}

/// `SMSG_GOSSIP_MESSAGE`: an NPC's gossip menu.
struct ServerGossipMessage
{
    mixin ServerPacket!(Opcode.SMSG_GOSSIP_MESSAGE);
    ulong guid;
    uint textId;
    @LengthPrefix!uint GossipMessageItem[] items;
    @LengthPrefix!uint GossipQuestItem[] quests;
}

/// `SMSG_GOSSIP_COMPLETE`: the gossip window closes.
struct ServerGossipComplete
{
    mixin ServerPacket!(Opcode.SMSG_GOSSIP_COMPLETE);
}

/// `SMSG_GOSSIP_POI`: a flag on the minimap.
struct ServerGossipPoi
{
    mixin ServerPacket!(Opcode.SMSG_GOSSIP_POI);
    uint flags;
    float x = 0;
    float y = 0;
    uint icon;
    uint data;
    @CString string name;
}

/// `CMSG_NPC_TEXT_QUERY`
struct ClientNpcTextQuery
{
    uint textId;
    ulong guid;
}

/// An emote of an NPC text option: played after `delay`.
struct NpcTextEmote
{
    uint delay;
    uint emote;
}

/// One of an NPC text's eight options: the male and female text, chosen at random by probability.
struct NpcTextOption
{
    float probability = 0;
    @CString string text0;
    @CString string text1;
    uint language;
    NpcTextEmote[3] emotes;
}

/// `SMSG_NPC_TEXT_UPDATE`: the answer to an NPC text query.
struct ServerNpcTextUpdate
{
    mixin ServerPacket!(Opcode.SMSG_NPC_TEXT_UPDATE);
    uint textId;
    NpcTextOption[8] options;
}

/// `SMSG_SHOW_BANK`
struct ServerShowBank
{
    mixin ServerPacket!(Opcode.SMSG_SHOW_BANK);
    ulong banker;
}

/// `SMSG_PLAYERBOUND`: the hearthstone is bound here.
struct ServerPlayerBound
{
    mixin ServerPacket!(Opcode.SMSG_PLAYERBOUND);
    ulong binder;
    uint area;
}

/// One spell of `SMSG_TRAINER_LIST`.
struct TrainerListSpell
{
    uint spell;
    ubyte state;             /// `TrainerSpellState`: 0 green, 1 red, 2 gray
    uint cost;
    uint talentCost;
    uint primaryProfessionFirstRank; /// equal to the previous field for the learn button to be enabled
    ubyte requiredLevel;
    uint requiredSkill;
    uint requiredSkillValue;
    uint[3] requiredSpells;
}

/// `SMSG_TRAINER_LIST`: what a trainer teaches.
struct ServerTrainerList
{
    mixin ServerPacket!(Opcode.SMSG_TRAINER_LIST);
    ulong trainer;
    uint trainerType;
    @LengthPrefix!uint TrainerListSpell[] spells;
    @CString string greeting;
}

/// `CMSG_TRAINER_BUY_SPELL`
struct ClientTrainerBuySpell
{
    ulong trainer;
    uint spell;
}

/// `SMSG_TRAINER_BUY_SUCCEEDED`
struct ServerTrainerBuySucceeded
{
    mixin ServerPacket!(Opcode.SMSG_TRAINER_BUY_SUCCEEDED);
    ulong trainer;
    uint spell;
}

/// `SMSG_PLAY_SPELL_VISUAL`: a visual kit (`SpellVisualKit.dbc`) on an object.
struct ServerPlaySpellVisual
{
    mixin ServerPacket!(Opcode.SMSG_PLAY_SPELL_VISUAL);
    ulong guid;
    uint kit;
}

/// `SMSG_PLAY_SPELL_IMPACT`
struct ServerPlaySpellImpact
{
    mixin ServerPacket!(Opcode.SMSG_PLAY_SPELL_IMPACT);
    ulong guid;
    uint kit;
}

/// `SMSG_SUPERCEDED_SPELL`: a higher rank replaces a spell in the spellbook and on the action bars.
struct ServerSupercededSpell
{
    mixin ServerPacket!(Opcode.SMSG_SUPERCEDED_SPELL);
    ushort oldSpell;
    ushort newSpell;
}

static assert(wireSize!TrainerListSpell == 38);
static assert(wireSize!ServerPlayerBound == 12);

/// One item of `SMSG_LIST_INVENTORY`.
struct VendorListItem
{
    uint slot;               /// numbered from 1
    uint item;
    uint displayId;
    uint available;          /// 0xFFFFFFFF: unlimited
    uint price;
    uint maxDurability;
    uint buyCount;
}

/// `SMSG_LIST_INVENTORY`: what a vendor sells; an empty list is followed by an error byte.
struct ServerListInventory
{
    mixin ServerPacket!(Opcode.SMSG_LIST_INVENTORY);
    ulong vendor;
    @LengthPrefix!ubyte VendorListItem[] items;
    @Remainder ubyte[] error;
}

/// `SMSG_BINDER_CONFIRM`: the client asks whether to bind the hearthstone here.
struct ServerBinderConfirm
{
    mixin ServerPacket!(Opcode.SMSG_BINDER_CONFIRM);
    ulong binder;
}
