/**
 * The world packets of the 1.12 client for NPCs: gossip, trainers, vendors, binders (docs/PROTOCOL.md). Moved as they were from
 * `dmangos.world.session.packets`, which imports them publicly while the game modules still name them there.
 */
module dmangos.protocol.npc;

import std.bitmanip : nativeToBigEndian, nativeToLittleEndian;
import std.exception : enforce;

import dmangos.bytes;
import dmangos.protocol.packet : Packet, ServerPacket;
import dmangos.serialization;
import dmangos.world.session.crypt : HeaderCrypt, serverHeaderLength;
import dmangos.world.session.opcodes;
import dmangos.world.session.packets; // the other groups' types, while they move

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
    static if (imported!"dmangos.clientversion".isTbc)
        uint menuId; /// 2.4.3: the menu's id, as `SMSG_GOSSIP_MESSAGE` gave it
    uint option;
    @Remainder ubyte[] code;
}

/// One line of a gossip menu.
struct GossipMessageItem
{
    uint index;
    ubyte icon;
    ubyte coded;           /// the client asks for a code before selecting it
    static if (imported!"dmangos.clientversion".isTbc)
        uint boxMoney;     /// 2.4.3 (2.0.3's): money it costs, asked in a box (CMaNGOS-tbc `SendGossipMenu`)
    @CString string message;
    static if (imported!"dmangos.clientversion".isTbc)
        @CString string boxMessage; /// 2.4.3: the box's text
}

/// One quest offered in a gossip menu.
struct GossipQuestItem
{
    uint quest;
    uint icon;
    int level;
    static if (imported!"dmangos.clientversion".isWotlk)
    {
        uint flags;       /// 3.3.5a: the quest's flags, then whether it is repeatable, before the title (the client's
        ubyte repeatable; /// `Packet_SMSG_GOSSIP_MESSAGE` and `OnQuestGiverQuestList`, baaronz/decomp)
    }
    @CString string title;
}

/// `SMSG_GOSSIP_MESSAGE`: an NPC's gossip menu.
struct ServerGossipMessage
{
    mixin ServerPacket!(Opcode.SMSG_GOSSIP_MESSAGE);
    ulong guid;
    static if (imported!"dmangos.clientversion".isTbc)
        uint menuId;       /// 2.4.3 (2.4.0's): the menu's id
    uint textId;
    @LengthPrefix!uint GossipMessageItem[] items;
    @LengthPrefix!uint GossipQuestItem[] quests;
}

/**
 * The most options, and the most quests, a gossip menu or a quest list shows: the client keeps 32 of each, and a
 * quest list's longer one overruns it (the 3.3.5a client's `Packet_SMSG_GOSSIP_MESSAGE` and `OnQuestGiverQuestList`,
 * baaronz/decomp; 1.12's GossipFrame.lua `NUMGOSSIPBUTTONS` = 32).
 */
enum maxGossipEntries = 32;

/// `message` with no more options or quests than the client shows (`maxGossipEntries`).
void capEntries(ref ServerGossipMessage message) pure nothrow @nogc @safe
{
    if (message.items.length > maxGossipEntries)
        message.items = message.items[0 .. maxGossipEntries];
    if (message.quests.length > maxGossipEntries)
        message.quests = message.quests[0 .. maxGossipEntries];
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
    static if (imported!"dmangos.clientversion".isTbc)
        uint extendedCost; /// 2.4.3: what it costs besides money (CMaNGOS-tbc `SendListInventory`)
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

/// `SMSG_SPIRIT_HEALER_CONFIRM`: spirit healer `guid` asks (yes resurrects, `CMSG_SPIRIT_HEALER_ACTIVATE`).
Packet spiritHealerConfirm(ulong guid)
{
    ByteWriter w;
    w.put(guid);
    return Packet(Opcode.SMSG_SPIRIT_HEALER_CONFIRM, w.data);
}
