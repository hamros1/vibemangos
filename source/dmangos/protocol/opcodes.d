/**
 * World protocol opcodes and result codes for 1.12.x clients.
 *
 * Names and values are the protocol's usual ones. Unlike the rest of the
 * code base they keep their upper-case spelling, so they can be looked up in
 * any 1.12 protocol
 * reference unchanged. Only the opcodes this server uses are listed, in
 * value order; the client knows `numMessageTypes` of them.
 */
module dmangos.protocol.opcodes;

import dmangos.clientversion : byVersion, isTbc, isWotlk;

/**
 * World packet opcodes (subset). A name's value is its number in this build's client: 2.4.3 and 3.3.5a keep 1.12's
 * numbers for nearly every opcode the server uses (`isTbc ?` and `isWotlk ?` where they do not: 3.3.5a's from
 * TrinityCore's `3.3.5` Opcodes.h; it inserted one before the ready check's, so those after are one higher). 3.3.5a
 * gives some 1.12 numbers to other opcodes (the meeting stone's, `SMSG_UPDATE_AURA_DURATION`, `SMSG_SET_REST_START`,
 * `SMSG_ATTACKSWING_NOTSTANDING`'s the lock warning's): docs/VERSIONS.md lists them, to be replaced as 3.3.5's features come.
 */
/**
 * Whether this build's client gives `opcode` to another message (3.3.5a: the meeting stone's numbers are the raid
 * lock extension (`CMSG_SET_SAVED_INSTANCE_EXTEND`), the Dungeon Finder status request (0x296), the mailbox (0x297, sent),
 * and others (0x2BB, its join refusal's, is the Dungeon Finder's `SMSG_LFG_ROLE_CHOSEN`,
 * which is sent); `SMSG_SET_REST_START`
 * a quest removed: TrinityCore 3.3.5's Opcodes.h, docs/wotlk-survey/). The session neither sends nor takes them.
 */
bool retiredOpcode(uint opcode, bool fromClient = false) pure nothrow @nogc @safe
{
    // (0x06B is 1.12's `SMSG_IGNORE_LIST`, and the client's `CMSG_SET_CONTACT_NOTES` in 2.4.3 and 3.3.5a: taken)
    static if (isWotlk)
        return (opcode >= 0x293 && opcode <= 0x299 && (opcode != 0x296 || !fromClient) && (opcode != 0x297 || fromClient))
            || (opcode == 0x292 && !fromClient)
            || opcode == 0x21E || (opcode == 0x06B && !fromClient);
    else
        return false;
}

enum Opcode : uint
{
    CMSG_WORLD_TELEPORT = 0x008,
    SMSG_DESTRUCTIBLE_BUILDING_DAMAGE = 0x032, /// 3.3.5a's: a building hit (the combat log)
    CMSG_CHAR_CREATE = 0x036,
    CMSG_CHAR_ENUM = 0x037,
    CMSG_CHAR_DELETE = 0x038,
    SMSG_CHAR_CREATE = 0x03A,
    SMSG_CHAR_ENUM = 0x03B,
    SMSG_CHAR_DELETE = 0x03C,
    CMSG_PLAYER_LOGIN = 0x03D,
    SMSG_NEW_WORLD = 0x03E,
    SMSG_TRANSFER_PENDING = 0x03F,
    SMSG_TRANSFER_ABORTED = 0x040,
    SMSG_CHARACTER_LOGIN_FAILED = 0x041,
    SMSG_LOGIN_SETTIMESPEED = 0x042,
    CMSG_PLAYER_LOGOUT = 0x04A,
    CMSG_LOGOUT_REQUEST = 0x04B,
    SMSG_LOGOUT_RESPONSE = 0x04C,
    SMSG_LOGOUT_COMPLETE = 0x04D,
    CMSG_LOGOUT_CANCEL = 0x04E,
    SMSG_LOGOUT_CANCEL_ACK = 0x04F,
    CMSG_NAME_QUERY = 0x050,
    SMSG_NAME_QUERY_RESPONSE = 0x051,
    CMSG_PET_NAME_QUERY = 0x052,
    SMSG_PET_NAME_QUERY_RESPONSE = 0x053,
    CMSG_ITEM_QUERY_SINGLE = 0x056,
    SMSG_ITEM_QUERY_SINGLE_RESPONSE = 0x058,
    CMSG_GAMEOBJECT_QUERY = 0x05E,
    SMSG_GAMEOBJECT_QUERY_RESPONSE = 0x05F,
    CMSG_CREATURE_QUERY = 0x060,
    SMSG_CREATURE_QUERY_RESPONSE = 0x061,
    CMSG_FRIEND_LIST = 0x066,
    SMSG_FRIEND_LIST = 0x067,
    SMSG_FRIEND_STATUS = 0x068,
    CMSG_ADD_FRIEND = 0x069,
    CMSG_DEL_FRIEND = 0x06A,
    SMSG_IGNORE_LIST = 0x06B,
    CMSG_SET_CONTACT_NOTES = 0x06B, /// (2.4.3's, on 1.12's ignore list number) a friend's note written
    CMSG_ADD_IGNORE = 0x06C,
    CMSG_DEL_IGNORE = 0x06D,
    CMSG_GROUP_INVITE = 0x06E,
    SMSG_GROUP_INVITE = 0x06F,
    CMSG_GROUP_ACCEPT = 0x072,
    CMSG_GROUP_DECLINE = 0x073,
    SMSG_GROUP_DECLINE = 0x074,
    CMSG_GROUP_UNINVITE = 0x075,
    CMSG_GROUP_UNINVITE_GUID = 0x076,
    SMSG_GROUP_UNINVITE = 0x077,
    CMSG_GROUP_SET_LEADER = 0x078,
    SMSG_GROUP_SET_LEADER = 0x079,
    CMSG_LOOT_METHOD = 0x07A,
    CMSG_GROUP_DISBAND = 0x07B,
    SMSG_GROUP_DESTROYED = 0x07C,
    SMSG_GROUP_LIST = 0x07D,
    SMSG_PARTY_MEMBER_STATS = 0x07E,
    SMSG_PARTY_COMMAND_RESULT = 0x07F,
    CMSG_WHO = 0x062,
    SMSG_WHO = 0x063,
    CMSG_MESSAGECHAT = 0x095,
    SMSG_MESSAGECHAT = 0x096,
    CMSG_JOIN_CHANNEL = 0x097,
    CMSG_LEAVE_CHANNEL = 0x098,
    SMSG_CHANNEL_NOTIFY = 0x099,
    CMSG_CHANNEL_LIST = 0x09A,
    SMSG_CHANNEL_LIST = 0x09B,
    CMSG_CHANNEL_PASSWORD = 0x09C,
    CMSG_CHANNEL_SET_OWNER = 0x09D,
    CMSG_CHANNEL_OWNER = 0x09E,
    CMSG_CHANNEL_MODERATOR = 0x09F,
    CMSG_CHANNEL_UNMODERATOR = 0x0A0,
    CMSG_CHANNEL_MUTE = 0x0A1,
    CMSG_CHANNEL_UNMUTE = 0x0A2,
    CMSG_CHANNEL_INVITE = 0x0A3,
    CMSG_CHANNEL_KICK = 0x0A4,
    CMSG_CHANNEL_BAN = 0x0A5,
    CMSG_CHANNEL_UNBAN = 0x0A6,
    CMSG_CHANNEL_ANNOUNCEMENTS = 0x0A7,
    CMSG_CHANNEL_MODERATE = 0x0A8,
    SMSG_UPDATE_OBJECT = 0x0A9,
    SMSG_DESTROY_OBJECT = 0x0AA,
    CMSG_OPEN_ITEM = 0x0AC,
    CMSG_GAMEOBJ_USE = 0x0B1,
    CMSG_AREATRIGGER = 0x0B4,
    MSG_MOVE_START_FORWARD = 0x0B5,
    MSG_MOVE_START_BACKWARD = 0x0B6,
    MSG_MOVE_STOP = 0x0B7,
    MSG_MOVE_START_STRAFE_LEFT = 0x0B8,
    MSG_MOVE_START_STRAFE_RIGHT = 0x0B9,
    MSG_MOVE_STOP_STRAFE = 0x0BA,
    MSG_MOVE_JUMP = 0x0BB,
    MSG_MOVE_START_TURN_LEFT = 0x0BC,
    MSG_MOVE_START_TURN_RIGHT = 0x0BD,
    MSG_MOVE_STOP_TURN = 0x0BE,
    MSG_MOVE_START_PITCH_UP = 0x0BF,
    MSG_MOVE_START_PITCH_DOWN = 0x0C0,
    MSG_MOVE_STOP_PITCH = 0x0C1,
    MSG_MOVE_SET_RUN_MODE = 0x0C2,
    MSG_MOVE_SET_WALK_MODE = 0x0C3,
    MSG_MOVE_TELEPORT = 0x0C5,
    MSG_MOVE_TELEPORT_ACK = 0x0C7,
    MSG_MOVE_FALL_LAND = 0x0C9,
    MSG_MOVE_START_SWIM = 0x0CA,
    MSG_MOVE_STOP_SWIM = 0x0CB,
    MSG_MOVE_SET_RUN_SPEED = 0x0CD,
    MSG_MOVE_SET_RUN_BACK_SPEED = 0x0CF,
    MSG_MOVE_SET_SWIM_SPEED = 0x0D3,
    MSG_MOVE_SET_SWIM_BACK_SPEED = 0x0D5,
    MSG_MOVE_SET_FACING = 0x0DA,
    MSG_MOVE_SET_PITCH = 0x0DB,
    MSG_MOVE_WORLDPORT_ACK = 0x0DC,
    SMSG_MONSTER_MOVE = 0x0DD,
    SMSG_MOVE_WATER_WALK = 0x0DE,
    SMSG_MOVE_LAND_WALK = 0x0DF,
    // Movement orders the client acknowledges, and what others are told of them (CMaNGOS `MovementHandler.cpp`).
    MSG_MOVE_SET_WALK_SPEED = 0x0D1,
    MSG_MOVE_SET_TURN_RATE = 0x0D8,
    CMSG_FORCE_RUN_SPEED_CHANGE_ACK = 0x0E3,
    CMSG_FORCE_RUN_BACK_SPEED_CHANGE_ACK = 0x0E5,
    CMSG_FORCE_SWIM_SPEED_CHANGE_ACK = 0x0E7,
    CMSG_FORCE_MOVE_ROOT_ACK = 0x0E9,
    CMSG_FORCE_MOVE_UNROOT_ACK = 0x0EB,
    MSG_MOVE_ROOT = 0x0EC,
    MSG_MOVE_UNROOT = 0x0ED,
    CMSG_MOVE_KNOCK_BACK_ACK = 0x0F0,
    MSG_MOVE_KNOCK_BACK = 0x0F1,
    SMSG_MOVE_FEATHER_FALL = 0x0F2,
    SMSG_MOVE_NORMAL_FALL = 0x0F3,
    SMSG_MOVE_SET_HOVER = 0x0F4,
    SMSG_MOVE_UNSET_HOVER = 0x0F5,
    CMSG_MOVE_HOVER_ACK = 0x0F6,
    MSG_MOVE_HOVER = 0x0F7,
    MSG_MOVE_FEATHER_FALL = 0x2B0,
    MSG_MOVE_WATER_WALK = 0x2B1,
    CMSG_MOVE_FALL_RESET = 0x2CA,
    CMSG_MOVE_TIME_SKIPPED = 0x2CE,
    CMSG_MOVE_FEATHER_FALL_ACK = 0x2CF,
    CMSG_MOVE_WATER_WALK_ACK = 0x2D0,
    CMSG_MOVE_NOT_ACTIVE_MOVER = 0x2D1,
    SMSG_FORCE_WALK_SPEED_CHANGE = 0x2DA,
    CMSG_FORCE_WALK_SPEED_CHANGE_ACK = 0x2DB,
    CMSG_FORCE_SWIM_BACK_SPEED_CHANGE_ACK = 0x2DD,
    SMSG_FORCE_TURN_RATE_CHANGE = 0x2DE,
    CMSG_FORCE_TURN_RATE_CHANGE_ACK = 0x2DF,
    // Breath, fatigue and environmental damage (CMaNGOS `Player::SendMirrorTimer*`, `SendEnvironmentalDamageLog`).
    SMSG_START_MIRROR_TIMER = 0x1D9,
    SMSG_PAUSE_MIRROR_TIMER = 0x1DA,
    SMSG_STOP_MIRROR_TIMER = 0x1DB,
    SMSG_ENVIRONMENTALDAMAGELOG = 0x1FC,
    SMSG_PET_CAST_FAILED = 0x138,
    CMSG_REPOP_REQUEST = 0x15A,
    SMSG_PET_TAME_FAILURE = 0x173,
    CMSG_PET_SET_ACTION = 0x174,
    CMSG_PET_ACTION = 0x175,
    CMSG_PET_ABANDON = 0x176,
    CMSG_PET_RENAME = 0x177,
    SMSG_PET_NAME_INVALID = 0x178,
    SMSG_PET_SPELLS = 0x179,
    SMSG_PET_MODE = 0x17A,
    CMSG_RECLAIM_CORPSE = 0x1D2,
    CMSG_WRAP_ITEM = 0x1D3,
    CMSG_PET_CAST_SPELL = 0x1F0,
    MSG_CORPSE_QUERY = 0x216,
    CMSG_SPIRIT_HEALER_ACTIVATE = 0x21C,
    SMSG_CORPSE_RECLAIM_DELAY = 0x269,
    CMSG_PET_CANCEL_AURA = 0x26B,
    MSG_LIST_STABLED_PETS = 0x26F,
    CMSG_STABLE_PET = 0x270,
    CMSG_UNSTABLE_PET = 0x271,
    CMSG_BUY_STABLE_SLOT = 0x272,
    SMSG_STABLE_RESULT = 0x273,
    CMSG_STABLE_REVIVE_PET = 0x274,
    CMSG_STABLE_SWAP_PET = 0x275,
    CMSG_REQUEST_PET_INFO = 0x279,
    SMSG_PET_BROKEN = 0x2AF,
    SMSG_DURABILITY_DAMAGE_DEATH = 0x2BD,
    SMSG_PLAYER_SKINNED = 0x2BC,
    SMSG_FORCE_RUN_SPEED_CHANGE = 0x0E2,
    SMSG_FORCE_RUN_BACK_SPEED_CHANGE = 0x0E4,
    SMSG_FORCE_SWIM_SPEED_CHANGE = 0x0E6,
    SMSG_FORCE_MOVE_ROOT = 0x0E8,
    SMSG_FORCE_MOVE_UNROOT = 0x0EA,
    MSG_MOVE_HEARTBEAT = 0x0EE,
    SMSG_MOVE_KNOCK_BACK = 0x0EF,
    SMSG_TRIGGER_CINEMATIC = 0x0FA,
    SMSG_TUTORIAL_FLAGS = 0x0FD,
    CMSG_TUTORIAL_FLAG = 0x0FE,
    CMSG_TUTORIAL_CLEAR = 0x0FF,
    CMSG_TUTORIAL_RESET = 0x100,
    CMSG_STANDSTATECHANGE = 0x101,
    SMSG_EMOTE = 0x103,
    SMSG_AI_REACTION = 0x13C,
    CMSG_ATTACKSWING = 0x141,
    CMSG_ATTACKSTOP = 0x142,
    SMSG_ATTACKSTART = 0x143,
    SMSG_ATTACKSTOP = 0x144,
    SMSG_ATTACKSWING_NOTINRANGE = 0x145,
    SMSG_ATTACKSWING_BADFACING = 0x146,
    SMSG_ATTACKSWING_NOTSTANDING = 0x147,
    SMSG_ATTACKSWING_DEADTARGET = 0x148,
    SMSG_ATTACKSWING_CANT_ATTACK = 0x149,
    SMSG_ATTACKERSTATEUPDATE = 0x14A,
    SMSG_CANCEL_COMBAT = 0x14E,
    CMSG_SETSHEATHED = 0x1E0,
    CMSG_TEXT_EMOTE = 0x104,
    SMSG_TEXT_EMOTE = 0x105,
    CMSG_AUTOEQUIP_ITEM = 0x10A,
    CMSG_AUTOSTORE_BAG_ITEM = 0x10B,
    CMSG_SWAP_ITEM = 0x10C,
    CMSG_SWAP_INV_ITEM = 0x10D,
    CMSG_SPLIT_ITEM = 0x10E,
    CMSG_AUTOEQUIP_ITEM_SLOT = 0x10F,
    CMSG_DESTROYITEM = 0x111,
    SMSG_INVENTORY_CHANGE_FAILURE = 0x112,
    SMSG_OPEN_CONTAINER = 0x113,
    SMSG_INITIALIZE_FACTIONS = 0x122,
    SMSG_SET_FACTION_VISIBLE = 0x123,
    SMSG_SET_FACTION_STANDING = 0x124,
    CMSG_SET_FACTION_ATWAR = 0x125,
    SMSG_SET_PROFICIENCY = 0x127,
    CMSG_SET_ACTION_BUTTON = 0x128,
    SMSG_ACTION_BUTTONS = 0x129,
    SMSG_INITIAL_SPELLS = 0x12A,
    SMSG_LEARNED_SPELL = 0x12B,
    SMSG_SUPERCEDED_SPELL = 0x12C,
    CMSG_SET_SELECTION = 0x13D,
    SMSG_BINDPOINTUPDATE = 0x155,
    SMSG_PLAYERBOUND = 0x158,
    SMSG_ITEM_PUSH_RESULT = 0x166,
    CMSG_AUTOSTORE_LOOT_ITEM = 0x108,
    CMSG_SEND_MAIL = 0x238,
    SMSG_SEND_MAIL_RESULT = 0x239,
    CMSG_GET_MAIL_LIST = 0x23A,
    SMSG_MAIL_LIST_RESULT = 0x23B,
    CMSG_ITEM_TEXT_QUERY = 0x243,
    CMSG_PAGE_TEXT_QUERY = 0x05A,
    SMSG_PAGE_TEXT_QUERY_RESPONSE = 0x05B,
    CMSG_READ_ITEM = 0x0AD,
    SMSG_READ_ITEM_OK = 0x0AE,
    SMSG_READ_ITEM_FAILED = 0x0AF,
    SMSG_ITEM_TEXT_QUERY_RESPONSE = 0x244,
    CMSG_MAIL_TAKE_MONEY = 0x245,
    CMSG_MAIL_TAKE_ITEM = 0x246,
    CMSG_MAIL_MARK_AS_READ = 0x247,
    CMSG_MAIL_RETURN_TO_SENDER = 0x248,
    CMSG_MAIL_DELETE = 0x249,
    CMSG_MAIL_CREATE_TEXT_ITEM = 0x24A,
    MSG_QUERY_NEXT_MAIL_TIME = 0x284,
    SMSG_RECEIVED_MAIL = 0x285,
    SMSG_SHOWTAXINODES = 0x1A9,
    CMSG_TAXINODE_STATUS_QUERY = 0x1AA,
    SMSG_TAXINODE_STATUS = 0x1AB,
    CMSG_TAXIQUERYAVAILABLENODES = 0x1AC,
    CMSG_ACTIVATETAXI = 0x1AD,
    SMSG_ACTIVATETAXIREPLY = 0x1AE,
    SMSG_NEW_TAXI_PATH = 0x1AF,
    SMSG_PET_ACTION_FEEDBACK = 0x2C6,
    CMSG_MOVE_SPLINE_DONE = 0x2C9,
    CMSG_PET_SPELL_AUTOCAST = 0x2F3,
    CMSG_ACTIVATETAXIEXPRESS = 0x312,
    MSG_AUCTION_HELLO = 0x255,
    CMSG_AUCTION_SELL_ITEM = 0x256,
    CMSG_AUCTION_REMOVE_ITEM = 0x257,
    CMSG_AUCTION_LIST_ITEMS = 0x258,
    CMSG_AUCTION_LIST_OWNER_ITEMS = 0x259,
    CMSG_AUCTION_PLACE_BID = 0x25A,
    SMSG_AUCTION_COMMAND_RESULT = 0x25B,
    SMSG_AUCTION_LIST_RESULT = 0x25C,
    SMSG_AUCTION_OWNER_LIST_RESULT = 0x25D,
    SMSG_AUCTION_BIDDER_NOTIFICATION = 0x25E,
    SMSG_AUCTION_OWNER_NOTIFICATION = 0x25F,
    CMSG_AUCTION_LIST_BIDDER_ITEMS = 0x264,
    SMSG_AUCTION_BIDDER_LIST_RESULT = 0x265,
    SMSG_AUCTION_REMOVED_NOTIFICATION = 0x28D,
    CMSG_LEARN_TALENT = 0x251,
    CMSG_QUEST_QUERY = 0x05C,
    SMSG_QUEST_QUERY_RESPONSE = 0x05D,
    CMSG_QUESTGIVER_STATUS_QUERY = 0x182,
    SMSG_QUESTGIVER_STATUS = 0x183,
    /// Every mark in sight: 2.4.3's (CMaNGOS-tbc `Opcodes.h`) one below 3.3.5a's
    CMSG_QUESTGIVER_STATUS_MULTIPLE_QUERY = byVersion!(0x416, 0x416, 0x417),
    SMSG_QUESTGIVER_STATUS_MULTIPLE = byVersion!(0x417, 0x417, 0x418), /// ditto
    CMSG_QUESTGIVER_HELLO = 0x184,
    SMSG_QUESTGIVER_QUEST_LIST = 0x185,
    CMSG_QUESTGIVER_QUERY_QUEST = 0x186,
    SMSG_QUESTGIVER_QUEST_DETAILS = 0x188,
    CMSG_QUESTGIVER_ACCEPT_QUEST = 0x189,
    CMSG_QUESTGIVER_COMPLETE_QUEST = 0x18A,
    SMSG_QUESTGIVER_REQUEST_ITEMS = 0x18B,
    CMSG_QUESTGIVER_REQUEST_REWARD = 0x18C,
    SMSG_QUESTGIVER_OFFER_REWARD = 0x18D,
    CMSG_QUESTGIVER_CHOOSE_REWARD = 0x18E,
    SMSG_QUESTGIVER_QUEST_INVALID = 0x18F,
    CMSG_QUESTGIVER_CANCEL = 0x190,
    SMSG_QUESTGIVER_QUEST_COMPLETE = 0x191,
    CMSG_QUESTLOG_SWAP_QUEST = 0x193,
    CMSG_QUESTLOG_REMOVE_QUEST = 0x194,
    SMSG_QUESTLOG_FULL = 0x195,
    SMSG_QUESTUPDATE_FAILED = 0x196,
    SMSG_QUESTUPDATE_FAILEDTIMER = 0x197,
    SMSG_QUESTUPDATE_COMPLETE = 0x198,
    SMSG_QUESTUPDATE_ADD_KILL = 0x199,
    SMSG_QUESTUPDATE_ADD_ITEM = 0x19A,
    SMSG_DUEL_REQUESTED = 0x167,
    SMSG_DUEL_OUTOFBOUNDS = 0x168,
    SMSG_DUEL_INBOUNDS = 0x169,
    SMSG_DUEL_COMPLETE = 0x16A,
    SMSG_DUEL_WINNER = 0x16B,
    CMSG_DUEL_ACCEPTED = 0x16C,
    CMSG_DUEL_CANCELLED = 0x16D,
    SMSG_DUEL_COUNTDOWN = 0x2B7,
    CMSG_INITIATE_TRADE = 0x116,
    CMSG_BEGIN_TRADE = 0x117,
    CMSG_BUSY_TRADE = 0x118,
    CMSG_IGNORE_TRADE = 0x119,
    CMSG_ACCEPT_TRADE = 0x11A,
    CMSG_UNACCEPT_TRADE = 0x11B,
    CMSG_CANCEL_TRADE = 0x11C,
    CMSG_SET_TRADE_ITEM = 0x11D,
    CMSG_CLEAR_TRADE_ITEM = 0x11E,
    CMSG_SET_TRADE_GOLD = 0x11F,
    SMSG_TRADE_STATUS = 0x120,
    SMSG_TRADE_STATUS_EXTENDED = 0x121,
    CMSG_USE_ITEM = 0x0AB,
    CMSG_CAST_SPELL = 0x12E,
    CMSG_CANCEL_CAST = 0x12F,
    SMSG_CAST_RESULT = 0x130,
    SMSG_SPELL_START = 0x131,
    SMSG_SPELL_GO = 0x132,
    SMSG_SPELL_FAILURE = 0x133,
    SMSG_CLIENTCACHE_VERSION = 0x4AB, /// 3.3.5a's: the version of what the client caches
    SMSG_SPELL_FAILED_OTHER = 0x2A6, /// 3.3.5a's: another's cast failed (`spellFailurePackets`)
    SMSG_SPELL_COOLDOWN = 0x134,
    SMSG_COOLDOWN_EVENT = 0x135,
    SMSG_SPELL_DELAYED = 0x1E2,
    SMSG_CLIENT_CONTROL_UPDATE = 0x159,
    CMSG_SET_ACTIVE_MOVER = 0x26A,
    SMSG_SET_FLAT_SPELL_MODIFIER = 0x266,
    SMSG_SET_PCT_SPELL_MODIFIER = 0x267,
    SMSG_CANCEL_AUTO_REPEAT = 0x29C,
    CMSG_CANCEL_AURA = 0x136,
    SMSG_UPDATE_AURA_DURATION = 0x137,
    SMSG_AURA_UPDATE_ALL = 0x495, /// 3.3.5a
    SMSG_AURA_UPDATE = 0x496, /// ditto
    SMSG_SPELLBREAKLOG = 0x14F, /// (2.4.3's) a hold broken by a blow
    SMSG_SPELLHEALLOG = 0x150,
    SMSG_SPELLENERGIZELOG = 0x151,
    SMSG_SPELLLOGMISS = 0x24B,
    SMSG_GAMEOBJECT_SPAWN_ANIM_OBSOLETE = 0x214,      /// (1.12's, 2.4.3's)
    SMSG_UPDATE_INSTANCE_ENCOUNTER_UNIT = 0x214,      /// 3.3.5a: a boss for the frames at the screen's side, or its end
    SMSG_SPELLLOGEXECUTE = 0x24C,
    SMSG_PERIODICAURALOG = 0x24E,
    SMSG_SPELLDAMAGESHIELD = 0x24F,
    SMSG_RESURRECT_REQUEST = 0x15B,
    CMSG_EMOTE = 0x102,
    CMSG_REQUEST_ACCOUNT_DATA = 0x20A,
    CMSG_READY_FOR_ACCOUNT_DATA_TIMES = 0x4FF, /// (3.3.5a's) the character screen asks for the account's times
    SMSG_TALENTS_INFO = 0x4C0,          /// (3.3.5a's) the talent ranks learned and the points left
    CMSG_PET_LEARN_TALENT = 0x47A,          /// (3.3.5a's) a hunter's pet's talent rank learned
    CMSG_LEARN_PREVIEW_TALENTS_PET = 0x4C2, /// ditto: those chosen in the frame's preview
    CMSG_LEARN_PREVIEW_TALENTS = 0x4C1, /// (3.3.5a's) talent ranks chosen in the frame's preview, learned together
    CMSG_UPDATE_ACCOUNT_DATA = 0x20B,
    SMSG_UPDATE_ACCOUNT_DATA = 0x20C,
    CMSG_QUEST_CONFIRM_ACCEPT = 0x19B,
    SMSG_QUEST_CONFIRM_ACCEPT = 0x19C,
    CMSG_MOUNTSPECIAL_ANIM = 0x171,
    SMSG_MOUNTSPECIAL_ANIM = 0x172,
    CMSG_BUG = 0x1CA,
    CMSG_CHAT_IGNORED = 0x225,
    CMSG_ITEM_NAME_QUERY = 0x2C4,
    SMSG_ITEM_NAME_QUERY_RESPONSE = 0x2C5,
    CMSG_PET_UNLEARN = 0x2F0,
    SMSG_PET_UNLEARN_CONFIRM = 0x2F1,
    CMSG_GMTICKET_CREATE = 0x205,
    SMSG_GMTICKET_CREATE = 0x206,
    CMSG_GMTICKET_UPDATETEXT = 0x207,
    SMSG_GMTICKET_UPDATETEXT = 0x208,
    CMSG_GMTICKET_GETTICKET = 0x211,
    SMSG_GMTICKET_GETTICKET = 0x212,
    CMSG_GMTICKET_DELETETICKET = 0x217,
    SMSG_GMTICKET_DELETETICKET = 0x218,
    CMSG_GMTICKET_SYSTEMSTATUS = 0x21A,
    SMSG_GMTICKET_SYSTEMSTATUS = 0x21B,
    CMSG_CHAR_RENAME = 0x2C7,
    SMSG_CHAR_RENAME = 0x2C8,
    CMSG_RESET_INSTANCES = 0x31D,
    SMSG_INSTANCE_RESET = 0x31E,
    SMSG_INSTANCE_RESET_FAILED = 0x31F,
    SMSG_UPDATE_LAST_INSTANCE = 0x320,
    SMSG_UPDATE_INSTANCE_OWNERSHIP = 0x32B,
    CMSG_SELF_RES = 0x2B3,
    SMSG_FEIGN_DEATH_RESISTED = 0x2B4,
    CMSG_CANCEL_AUTO_REPEAT_SPELL = 0x26D,
    CMSG_INSPECT = 0x114,
    SMSG_INSPECT = 0x115,
    CMSG_UNLEARN_SKILL = 0x202,
    CMSG_TOGGLE_HELM = 0x2B9,
    CMSG_TOGGLE_CLOAK = 0x2BA,
    CMSG_PET_STOP_ATTACK = 0x2EA,
    CMSG_RESURRECT_RESPONSE = 0x15C,
    SMSG_SPLINE_SET_RUN_SPEED = 0x2FE,
    SMSG_SPLINE_SET_WALK_SPEED = 0x301,
    SMSG_SPLINE_SET_SWIM_SPEED = 0x300,
    SMSG_SPLINE_SET_FLIGHT_SPEED = 0x385, /// (2.4.3's)
    SMSG_SPLINE_MOVE_UNROOT = 0x304,
    SMSG_SPLINE_MOVE_FEATHER_FALL = 0x305,
    SMSG_SPLINE_MOVE_NORMAL_FALL = 0x306,
    SMSG_SPLINE_MOVE_SET_HOVER = 0x307,
    SMSG_SPLINE_MOVE_UNSET_HOVER = 0x308,
    SMSG_SPLINE_MOVE_WATER_WALK = 0x309,
    SMSG_SPLINE_MOVE_LAND_WALK = 0x30A,
    SMSG_SPLINE_MOVE_START_SWIM = 0x30B,    /// 3.3.5a: a creature swims (its spline animates as a swim)
    SMSG_SPLINE_MOVE_STOP_SWIM = 0x30C,     /// ditto: no longer
    SMSG_SPLINE_MOVE_SET_RUN_MODE = 0x30D,  /// 3.3.5a: a creature runs (its spline has no run flag there)
    SMSG_SPLINE_MOVE_SET_WALK_MODE = 0x30E, /// ditto: walks
    SMSG_SPLINE_MOVE_ROOT = 0x31A,
    SMSG_DISPEL_FAILED = 0x262,
    SMSG_SPELLDISPELLOG = 0x27B,
    SMSG_SPELLSTEALLOG = 0x333, /// (2.4.3's) the auras Spellsteal took
    SMSG_SPELLNONMELEEDAMAGELOG = 0x250,
    CMSG_LOOT = 0x15D,
    CMSG_LOOT_MONEY = 0x15E,
    CMSG_LOOT_RELEASE = 0x15F,
    SMSG_LOOT_RESPONSE = 0x160,
    SMSG_LOOT_RELEASE_RESPONSE = 0x161,
    SMSG_LOOT_REMOVED = 0x162,
    SMSG_LOOT_MONEY_NOTIFY = 0x163,
    SMSG_LOOT_CLEAR_MONEY = 0x165,
    SMSG_PARTYKILLLOG = 0x1F5,
    SMSG_LOOT_ALL_PASSED = 0x29E,
    SMSG_LOOT_ROLL_WON = 0x29F,
    CMSG_LOOT_ROLL = 0x2A0,
    SMSG_LOOT_START_ROLL = 0x2A1,
    SMSG_LOOT_ROLL = 0x2A2,
    CMSG_LOOT_MASTER_GIVE = 0x2A3,
    SMSG_LOOT_MASTER_LIST = 0x2A4,
    SMSG_LOOT_LIST = byVersion!(0x3F8, 0x3F8, 0x3F9), /// (2.4.3's) a corpse's looters
    SMSG_USERLIST_ADD = byVersion!(0x3EF, 0x3EF, 0x3F0),    /// (2.4.3's) one joined a built-in channel: its member list
    SMSG_USERLIST_REMOVE = byVersion!(0x3F0, 0x3F0, 0x3F1), /// (2.4.3's) one left a channel
    SMSG_USERLIST_UPDATE = byVersion!(0x3F1, 0x3F1, 0x3F2), /// (2.4.3's) one joined a player's channel
    SMSG_SET_FORCED_REACTIONS = 0x2A5,
    SMSG_RAID_GROUP_ONLY = 0x286,
    CMSG_GOSSIP_HELLO = 0x17B,
    CMSG_GOSSIP_SELECT_OPTION = 0x17C,
    SMSG_GOSSIP_MESSAGE = 0x17D,
    SMSG_GOSSIP_COMPLETE = 0x17E,
    CMSG_NPC_TEXT_QUERY = 0x17F,
    SMSG_NPC_TEXT_UPDATE = 0x180,
    CMSG_LIST_INVENTORY = 0x19E,
    SMSG_LIST_INVENTORY = 0x19F,
    CMSG_SELL_ITEM = 0x1A0,
    SMSG_SELL_ITEM = 0x1A1,
    CMSG_BUY_ITEM = 0x1A2,
    CMSG_BUY_ITEM_IN_SLOT = 0x1A3,
    SMSG_BUY_ITEM = 0x1A4,
    SMSG_BUY_FAILED = 0x1A5,
    CMSG_TRAINER_LIST = 0x1B0,
    SMSG_TRAINER_LIST = 0x1B1,
    CMSG_TRAINER_BUY_SPELL = 0x1B2,
    SMSG_TRAINER_BUY_SUCCEEDED = 0x1B3,
    SMSG_TRAINER_BUY_FAILED = 0x1B4,
    CMSG_BINDER_ACTIVATE = 0x1B5,
    CMSG_BANKER_ACTIVATE = 0x1B7,
    SMSG_SHOW_BANK = 0x1B8,
    CMSG_BUY_BANK_SLOT = 0x1B9,
    SMSG_BUY_BANK_SLOT_RESULT = 0x1BA,
    SMSG_NOTIFICATION = 0x1CB,
    CMSG_PLAYED_TIME = 0x1CC,
    SMSG_PLAYED_TIME = 0x1CD,
    CMSG_QUERY_TIME = 0x1CE,
    SMSG_QUERY_TIME_RESPONSE = 0x1CF,
    SMSG_LOG_XPGAIN = 0x1D0,
    SMSG_ENCHANTMENTLOG = 0x1D7, /// (3.3.5a's) the combat log's enchantment put on an item
    SMSG_LEVELUP_INFO = 0x1D4,
    MSG_MINIMAP_PING = 0x1D5,
    CMSG_PING = 0x1DC,
    SMSG_PONG = 0x1DD,
    SMSG_CLEAR_COOLDOWN = 0x1DE,
    SMSG_GAMEOBJECT_PAGETEXT = 0x1DF,
    SMSG_AUTH_CHALLENGE = 0x1EC,
    CMSG_AUTH_SESSION = 0x1ED,
    SMSG_AUTH_RESPONSE = 0x1EE,
    SMSG_PLAY_SPELL_VISUAL = 0x1F3,
    CMSG_ZONEUPDATE = 0x1F4,
    SMSG_COMPRESSED_UPDATE_OBJECT = 0x1F6,
    SMSG_PLAY_SPELL_IMPACT = 0x1F7,
    SMSG_EXPLORATION_EXPERIENCE = 0x1F8,
    MSG_RANDOM_ROLL = 0x1FB,
    SMSG_REMOVED_SPELL = 0x203,
    SMSG_ACCOUNT_DATA_TIMES = 0x209,
    SMSG_CHAT_WRONG_FACTION = 0x219,
    SMSG_SET_REST_START = 0x21E,
    SMSG_GOSSIP_POI = 0x224,
    SMSG_LOGIN_VERIFY_WORLD = 0x236,
    CMSG_SET_AMMO = 0x268,
    CMSG_GROUP_CHANGE_SUB_GROUP = 0x27E,
    CMSG_REQUEST_PARTY_MEMBER_STATS = 0x27F,
    CMSG_GROUP_SWAP_SUB_GROUP = 0x280,
    CMSG_AUTOSTORE_BANK_ITEM = 0x282,
    CMSG_AUTOBANK_ITEM = 0x283,
    CMSG_GROUP_RAID_CONVERT = 0x28E,
    CMSG_GROUP_ASSISTANT_LEADER = 0x28F,
    CMSG_BUYBACK_ITEM = 0x290,
    SMSG_SERVER_MESSAGE = 0x291,
    SMSG_STANDSTATE_UPDATE = 0x29D,
    CMSG_REPAIR_ITEM = 0x2A8,
    SMSG_CHAT_PLAYER_NOT_FOUND = 0x2A9,
    MSG_TALENT_WIPE_CONFIRM = 0x2AA,
    SMSG_SUMMON_REQUEST = 0x2AB,
    CMSG_SUMMON_RESPONSE = 0x2AC,
    SMSG_AREA_TRIGGER_MESSAGE = 0x2B8,
    CMSG_SET_ACTIONBAR_TOGGLES = 0x2BF,
    CMSG_BATTLEFIELD_LIST = 0x23C,
    SMSG_BATTLEFIELD_LIST = 0x23D,
    CMSG_BATTLEFIELD_STATUS = 0x2D3,
    SMSG_BATTLEFIELD_STATUS = 0x2D4,
    CMSG_BATTLEFIELD_PORT = 0x2D5,
    CMSG_BATTLEMASTER_HELLO = 0x2D7,
    MSG_PVP_LOG_DATA = 0x2E0,
    CMSG_LEAVE_BATTLEFIELD = 0x2E1,
    CMSG_AREA_SPIRIT_HEALER_QUERY = 0x2E2,
    CMSG_AREA_SPIRIT_HEALER_QUEUE = 0x2E3,
    SMSG_AREA_SPIRIT_HEALER_TIME = 0x2E4,
    SMSG_GROUP_JOINED_BATTLEGROUND = 0x2E8,
    MSG_BATTLEGROUND_PLAYER_POSITIONS = 0x2E9,
    SMSG_BATTLEGROUND_PLAYER_JOINED = 0x2EC,
    SMSG_BATTLEGROUND_PLAYER_LEFT = 0x2ED,
    CMSG_BATTLEMASTER_JOIN = 0x2EE,
    SMSG_ITEM_ENCHANT_TIME_UPDATE = 0x1EB,
    SMSG_ITEM_TIME_UPDATE = 0x1EA,
    SMSG_ITEM_COOLDOWN = 0x0B0,
    SMSG_SPIRIT_HEALER_CONFIRM = 0x222,
    SMSG_INIT_WORLD_STATES = 0x2C2,
    SMSG_UPDATE_WORLD_STATE = 0x2C3,
    SMSG_INSTANCE_SAVE_CREATED = 0x2CB, /// (2.4.3's) "You are now saved to this instance"
    SMSG_RAID_INSTANCE_INFO = 0x2CC,
    SMSG_RAID_INSTANCE_MESSAGE = 0x2FA,
    CMSG_REQUEST_RAID_INFO = 0x2CD,
    SMSG_PLAY_SOUND = 0x2D2,
    SMSG_PLAY_MUSIC = 0x277,
    SMSG_ZONE_UNDER_ATTACK = 0x254,
    SMSG_FORCE_SWIM_BACK_SPEED_CHANGE = 0x2DC,
    SMSG_BINDER_CONFIRM = 0x2EB,
    SMSG_ADDON_INFO = 0x2EF,
    SMSG_PARTY_MEMBER_STATS_FULL = 0x2F2,
    SMSG_WEATHER = 0x2F4,
    CMSG_PUSHQUESTTOPARTY = 0x19D,
    MSG_CHANNEL_START = 0x139,
    SMSG_GAMEOBJECT_CUSTOM_ANIM = 0x0B3,
    SMSG_FISH_NOT_HOOKED = 0x1C8,
    SMSG_FISH_ESCAPED = 0x1C9,
    MSG_CHANNEL_UPDATE = 0x13A,
    CMSG_CANCEL_CHANNELLING = 0x13B,
    MSG_QUEST_PUSH_RESULT = 0x276,
    CMSG_SET_FACTION_INACTIVE = 0x317,
    CMSG_SET_WATCHED_FACTION = 0x318,
    MSG_MOVE_TIME_SKIPPED = 0x319,
    MSG_RAID_TARGET_UPDATE = 0x321,
    MSG_RAID_READY_CHECK = 0x322,
    MSG_RAID_READY_CHECK_CONFIRM = 0x3AE,  /// (2.4.3's) a member's answer, to the whole group
    MSG_RAID_READY_CHECK_FINISHED = byVersion!(0x3C5, 0x3C5, 0x3C6), /// (2.4.3's) the leader's client closes the check
    SMSG_PET_ACTION_SOUND = 0x324,
    SMSG_SPELLINSTAKILLLOG = 0x32F,
    SMSG_EXPECTED_SPAM_RECORDS = 0x332,
    SMSG_DEFENSE_MESSAGE = byVersion!(0x33B, 0x33A, 0x33A),
    CMSG_GUILD_QUERY = 0x054,
    SMSG_GUILD_QUERY_RESPONSE = 0x055,
    CMSG_GUILD_CREATE = 0x081,
    CMSG_GUILD_INVITE = 0x082,
    SMSG_GUILD_INVITE = 0x083,
    CMSG_GUILD_ACCEPT = 0x084,
    CMSG_GUILD_DECLINE = 0x085,
    SMSG_GUILD_DECLINE = 0x086,
    CMSG_GUILD_INFO = 0x087,
    SMSG_GUILD_INFO = 0x088,
    CMSG_GUILD_ROSTER = 0x089,
    SMSG_GUILD_ROSTER = 0x08A,
    CMSG_GUILD_PROMOTE = 0x08B,
    CMSG_GUILD_DEMOTE = 0x08C,
    CMSG_GUILD_LEAVE = 0x08D,
    CMSG_GUILD_REMOVE = 0x08E,
    CMSG_GUILD_DISBAND = 0x08F,
    CMSG_GUILD_LEADER = 0x090,
    CMSG_GUILD_MOTD = 0x091,
    SMSG_GUILD_EVENT = 0x092,
    SMSG_GUILD_COMMAND_RESULT = 0x093,
    CMSG_PETITION_SHOWLIST = 0x1BB,
    SMSG_PETITION_SHOWLIST = 0x1BC,
    CMSG_PETITION_BUY = 0x1BD,
    CMSG_PETITION_SHOW_SIGNATURES = 0x1BE,
    SMSG_PETITION_SHOW_SIGNATURES = 0x1BF,
    CMSG_PETITION_SIGN = 0x1C0,
    SMSG_PETITION_SIGN_RESULTS = 0x1C1,
    MSG_PETITION_DECLINE = 0x1C2,
    CMSG_OFFER_PETITION = 0x1C3,
    CMSG_TURN_IN_PETITION = 0x1C4,
    SMSG_TURN_IN_PETITION_RESULTS = 0x1C5,
    CMSG_PETITION_QUERY = 0x1C6,
    SMSG_PETITION_QUERY_RESPONSE = 0x1C7,
    MSG_SAVE_GUILD_EMBLEM = 0x1F1,
    MSG_TABARDVENDOR_ACTIVATE = 0x1F2,
    MSG_PETITION_RENAME = 0x2C1,
    CMSG_GUILD_RANK = 0x231,
    CMSG_GUILD_ADD_RANK = 0x232,
    CMSG_GUILD_DEL_RANK = 0x233,
    CMSG_GUILD_SET_PUBLIC_NOTE = 0x234,
    CMSG_GUILD_SET_OFFICER_NOTE = 0x235,
    CMSG_GUILD_INFO_TEXT = 0x2FC,

    // PvP and honor
    CMSG_TOGGLE_PVP = 0x253,
    SMSG_PVP_CREDIT = 0x28C,
    MSG_INSPECT_HONOR_STATS = 0x2D6,
    CMSG_MEETINGSTONE_JOIN = 0x292,
    CMSG_MEETINGSTONE_LEAVE = 0x293,
    CMSG_MEETINGSTONE_CHEAT = 0x294,
    SMSG_MEETINGSTONE_SETQUEUE = 0x295,
    CMSG_MEETINGSTONE_INFO = 0x296,
    CMSG_LFG_GET_STATUS = 0x296, /// 3.3.5a's Dungeon Finder queue view request
    SMSG_MEETINGSTONE_COMPLETE = 0x297,
    SMSG_SHOW_MAILBOX = 0x297, /// 3.3.5a's: the mailbox window opens
    SMSG_MEETINGSTONE_IN_PROGRESS = 0x298,
    SMSG_MEETINGSTONE_MEMBER_ADDED = 0x299,
    SMSG_MEETINGSTONE_JOINFAILED = 0x2BB,

    // 2.4.3's own (docs/VERSIONS.md: of the 580 above, 575 have the same number in 2.4.3; `SMSG_DEFENSE_MESSAGE` is
    // one less there; the 1.12 friend lists and `CMSG_MEETINGSTONE_LEAVE` are gone). Sent only by the 2.4.3 build.
    MSG_SET_DUNGEON_DIFFICULTY = 0x329,
    SMSG_INSTANCE_DIFFICULTY = 0x33B, /// (1.12's `SMSG_DEFENSE_MESSAGE` number: 2.4.3 moved that one down)
    CMSG_SOCKET_GEMS = 0x347,             /// (2.4.3's) gems put in an item's sockets
    SMSG_ARENA_TEAM_COMMAND_RESULT = 0x349, /// (2.4.3's) arena teams
    CMSG_ARENA_TEAM_QUERY = 0x34B,
    SMSG_ARENA_TEAM_QUERY_RESPONSE = 0x34C,
    CMSG_ARENA_TEAM_ROSTER = 0x34D,
    SMSG_ARENA_TEAM_ROSTER = 0x34E,
    CMSG_ARENA_TEAM_INVITE = 0x34F,
    SMSG_ARENA_TEAM_INVITE = 0x350,
    CMSG_ARENA_TEAM_ACCEPT = 0x351,
    CMSG_ARENA_TEAM_DECLINE = 0x352,
    CMSG_ARENA_TEAM_LEAVE = 0x353,
    CMSG_ARENA_TEAM_REMOVE = 0x354,
    CMSG_ARENA_TEAM_DISBAND = 0x355,
    CMSG_ARENA_TEAM_LEADER = 0x356,
    SMSG_ARENA_TEAM_EVENT = 0x357,
    CMSG_BATTLEMASTER_JOIN_ARENA = 0x358,
    SMSG_ARENA_TEAM_STATS = 0x35B,
    SMSG_ARENA_ERROR = 0x376,
    MSG_INSPECT_ARENA_TEAMS = 0x377,
    SMSG_DEATH_RELEASE_LOC = 0x378, /// (2.4.3's) where a released ghost's graveyard is, for its map
    CMSG_GUILD_BANKER_ACTIVATE = byVersion!(0x3E5, 0x3E5, 0x3E6),   /// (2.4.3's) the guild vault used
    CMSG_GUILD_BANK_QUERY_TAB = byVersion!(0x3E6, 0x3E6, 0x3E7),
    SMSG_GUILD_BANK_LIST = byVersion!(0x3E7, 0x3E7, 0x3E8),
    CMSG_GUILD_BANK_SWAP_ITEMS = byVersion!(0x3E8, 0x3E8, 0x3E9),
    CMSG_GUILD_BANK_BUY_TAB = byVersion!(0x3E9, 0x3E9, 0x3EA),
    CMSG_GUILD_BANK_UPDATE_TAB = byVersion!(0x3EA, 0x3EA, 0x3EB),
    CMSG_GUILD_BANK_DEPOSIT_MONEY = byVersion!(0x3EB, 0x3EB, 0x3EC),
    CMSG_GUILD_BANK_WITHDRAW_MONEY = byVersion!(0x3EC, 0x3EC, 0x3ED),
    MSG_GUILD_BANK_LOG_QUERY = byVersion!(0x3ED, 0x3ED, 0x3EE),
    CMSG_SPELLCLICK = byVersion!(0x3F7, 0x3F7, 0x3F8), /// (2.4.3's) a creature clicked
    MSG_GUILD_PERMISSIONS = byVersion!(0x3FC, 0x3FC, 0x3FD),
    MSG_GUILD_BANK_MONEY_WITHDRAWN = byVersion!(0x3FD, 0x3FD, 0x3FE),
    MSG_GUILD_EVENT_LOG_QUERY = byVersion!(0x3FE, 0x3FE, 0x3FF), /// (2.4.3's) the guild's event log
    MSG_QUERY_GUILD_BANK_TEXT = byVersion!(0x409, 0x409, 0x40A),
    CMSG_SET_GUILD_BANK_TEXT = byVersion!(0x40A, 0x40A, 0x40B),             /// (2.4.3's) gems put in an item's sockets
    SMSG_TITLE_EARNED = 0x373,            /// (2.4.3's) a title learned (or lost)
    // 2.4.3's Looking For Group tool (3.3.5a's numbers here are its Dungeon Finder's: handled in 2.4.3 only)
    MSG_LOOKING_FOR_GROUP = 0x1FF,
    CMSG_SET_LOOKING_FOR_GROUP = 0x200,
    CMSG_LFG_SET_AUTOJOIN = 0x35C,
    CMSG_LFG_CLEAR_AUTOJOIN = 0x35D,
    CMSG_LFM_SET_AUTOFILL = 0x35E,
    CMSG_LFM_CLEAR_AUTOFILL = 0x35F,
    CMSG_CLEAR_LOOKING_FOR_GROUP = 0x363,
    CMSG_CLEAR_LOOKING_FOR_MORE = 0x364,
    CMSG_SET_LOOKING_FOR_MORE = 0x365,
    CMSG_SET_LFG_COMMENT = 0x366,
    SMSG_LFG_UPDATE = 0x36C,
    SMSG_LFG_UPDATE_LFM = 0x36D,
    SMSG_LFG_UPDATE_LFG = 0x36E,
    CMSG_SET_TITLE = 0x374,               /// (2.4.3's) the title shown chosen
    CMSG_CANCEL_MOUNT_AURA = 0x375,       /// (2.4.3's) the mount button pressed: off the mount
    CMSG_CANCEL_TEMP_ENCHANTMENT = 0x379, /// (2.4.3's) a worn item's temporary enchantment removed
    SMSG_TOTEM_CREATED = byVersion!(0x412, 0x412, 0x413),           /// (2.4.3's) the totem bar's slot filled
    CMSG_OPT_OUT_OF_LOOT = byVersion!(0x408, 0x408, 0x409), /// (2.4.3's) "Pass on Loot"
    CMSG_CHANNEL_DISPLAY_LIST = byVersion!(0x3D1, 0x3D1, 0x3D2), /// (2.4.3's) the pane's list
    CMSG_GET_CHANNEL_MEMBER_COUNT = byVersion!(0x3D3, 0x3D3, 0x3D4), /// (2.4.3's)
    SMSG_CHANNEL_MEMBER_COUNT = byVersion!(0x3D4, 0x3D4, 0x3D5),     /// (2.4.3's)
    CMSG_REPORT_PVP_AFK = byVersion!(0x3E3, 0x3E3, 0x3E4), /// (2.4.3's) a battleground player idle
    CMSG_GMSURVEY_SUBMIT = 0x32A, /// (2.4.3's) a game master survey's answers
    CMSG_COMPLAIN = byVersion!(0x3C6, 0x3C6, 0x3C7),       /// (2.4.3's) a spammer reported
    SMSG_COMPLAIN_RESULT = byVersion!(0x3C7, 0x3C7, 0x3C8), /// (2.4.3's) ditto: received
    SMSG_CROSSED_INEBRIATION_THRESHOLD = byVersion!(0x3C0, 0x3C0, 0x3C1), /// (2.4.3's) "You feel tipsy", "X looks drunk"
    SMSG_MOTD = 0x33D,            /// (2.4.3's) the message of the day
    SMSG_INSPECT_TALENT = byVersion!(0x3F3, 0x3F3, 0x3F4), /// (2.4.3's) a player inspected, with its talents
    CMSG_TOTEM_DESTROYED = byVersion!(0x413, 0x413, 0x414),         /// (2.4.3's) a totem right-clicked away, by its slot
    SMSG_MOVE_SET_CAN_FLY = 0x343,     /// (2.4.3's) flying allowed, an order the client acknowledges
    SMSG_MOVE_UNSET_CAN_FLY = 0x344,
    CMSG_MOVE_SET_CAN_FLY_ACK = 0x345,
    CMSG_MOVE_SET_FLY = 0x346,         /// (2.4.3's) a move: flying on or off
    MSG_MOVE_START_ASCEND = 0x359,
    MSG_MOVE_STOP_ASCEND = 0x35A,
    MSG_MOVE_START_DESCEND = 0x3A7,
    MSG_MOVE_UPDATE_CAN_FLY = 0x3AD,   /// what others are told of a player's flying allowed
    MSG_MOVE_SET_FLIGHT_SPEED = 0x37E,
    SMSG_REALM_SPLIT = 0x38B,
    MSG_PARTY_ASSIGNMENT = 0x38E, /// (2.4.3's) a raid's main tank or main assist set or cleared
    SMSG_TIME_SYNC_REQ = 0x390, /// (2.4's) the server asks the client's time, by a counter
    CMSG_TIME_SYNC_RESP = 0x391,
    CMSG_REALM_SPLIT = 0x38C, /// the client asks, at the character screen, whether its realm is being split
    MSG_MOVE_SET_FLIGHT_BACK_SPEED = 0x380,
    SMSG_FORCE_FLIGHT_SPEED_CHANGE = 0x381,
    CMSG_FORCE_FLIGHT_SPEED_CHANGE_ACK = 0x382,
    SMSG_FORCE_FLIGHT_BACK_SPEED_CHANGE = 0x383,
    CMSG_FORCE_FLIGHT_BACK_SPEED_CHANGE_ACK = 0x384,
    SMSG_UPDATE_COMBO_POINTS = 0x39D, /// the combo points and their target (1.12: player fields)
    SMSG_INIT_EXTRA_AURA_INFO = 0x3A3, /// 2.4.3's: the caster's visible aura durations on a unit entering sight
    SMSG_SET_EXTRA_AURA_INFO = 0x3A4, /// 2.4.3's: an aura's time on another unit, for its caster
    SMSG_SET_EXTRA_AURA_INFO_NEED_UPDATE = 0x3A5, /// 2.4.3's: a duration that changed without its slot changing
    SMSG_CLEAR_EXTRA_AURA_INFO = 0x3A6, /// 2.4.3's: the caster's aura ended on the unit
    SMSG_FEATURE_SYSTEM_STATUS = byVersion!(0x3C8, 0x3C8, 0x3C9),
    SMSG_SEND_UNLEARN_SPELLS = byVersion!(0x41D, 0x41D, 0x41E),
    // 3.3.5a's only (TrinityCore 3.3.5 `Opcodes.h`): past the other clients' numbers
    CMSG_CANCEL_GROWTH_AURA = 0x29B,       /// 3.3.5a's: its growth auras cancelled (the client's "cancel aura" menu)
    CMSG_QUEST_POI_QUERY = 0x1E3,          /// 3.3.5a's: the map areas of the quests in the log (25 at most)
    SMSG_QUEST_POI_QUERY_RESPONSE = 0x1E4, /// ditto: the answer
    CMSG_QUERY_QUESTS_COMPLETED = 0x500,   /// 3.3.5a's: every quest the character has handed in
    SMSG_QUERY_QUESTS_COMPLETED_RESPONSE = 0x501,
    CMSG_ALTER_APPEARANCE = 0x426,     /// 3.3.5a's: the barber shop's styles bought
    SMSG_ENABLE_BARBER_SHOP = 0x427,   /// ditto: the player sat in a barber's chair
    SMSG_BARBER_SHOP_RESULT = 0x428,   /// ditto: bought (0), too poor (1), not sitting (2)
    // 3.3.5a's calendar (TrinityCore 3.3.5 `Opcodes.h`)
    CMSG_CALENDAR_GET_CALENDAR = 0x429,
    CMSG_CALENDAR_GET_EVENT = 0x42A,
    CMSG_CALENDAR_GUILD_FILTER = 0x42B,
    CMSG_CALENDAR_ARENA_TEAM = 0x42C,
    CMSG_CALENDAR_ADD_EVENT = 0x42D,
    CMSG_CALENDAR_UPDATE_EVENT = 0x42E,
    CMSG_CALENDAR_REMOVE_EVENT = 0x42F,
    CMSG_CALENDAR_COPY_EVENT = 0x430,
    CMSG_CALENDAR_EVENT_INVITE = 0x431,
    CMSG_CALENDAR_EVENT_RSVP = 0x432,
    CMSG_CALENDAR_EVENT_REMOVE_INVITE = 0x433,
    CMSG_CALENDAR_EVENT_STATUS = 0x434,
    CMSG_CALENDAR_EVENT_MODERATOR_STATUS = 0x435,
    SMSG_CALENDAR_SEND_CALENDAR = 0x436,
    SMSG_CALENDAR_SEND_EVENT = 0x437,
    SMSG_CALENDAR_FILTER_GUILD = 0x438,
    SMSG_CALENDAR_ARENA_TEAM = 0x439,
    SMSG_CALENDAR_EVENT_INVITE = 0x43A,
    SMSG_CALENDAR_EVENT_INVITE_REMOVED = 0x43B,
    SMSG_CALENDAR_EVENT_STATUS = 0x43C,
    SMSG_CALENDAR_COMMAND_RESULT = 0x43D,
    SMSG_CALENDAR_EVENT_INVITE_ALERT = 0x440,
    SMSG_CALENDAR_EVENT_INVITE_REMOVED_ALERT = 0x441,
    SMSG_CALENDAR_EVENT_REMOVED_ALERT = 0x443,
    SMSG_CALENDAR_EVENT_UPDATED_ALERT = 0x444,
    SMSG_CALENDAR_EVENT_MODERATOR_STATUS_ALERT = 0x445,
    CMSG_CALENDAR_COMPLAIN = 0x446,
    CMSG_CALENDAR_GET_NUM_PENDING = 0x447,
    CMSG_CALENDAR_EVENT_SIGNUP = 0x4BA,
    SMSG_CALENDAR_CLEAR_PENDING_ACTION = 0x4BB,
    CMSG_LFG_JOIN = 0x35C,                       /// 3.3.5a's Dungeon Finder (2.4.3's `CMSG_LFG_SET_AUTOJOIN`): refused
    CMSG_LFD_PLAYER_LOCK_INFO_REQUEST = 0x36E,   /// ditto: the frame opened (2.4.3's `SMSG_LFG_UPDATE_LFG`'s number)
    CMSG_LFD_PARTY_LOCK_INFO_REQUEST = 0x371,    /// ditto: for the group
    SMSG_LFG_DISABLED = 0x398,                   /// ditto: the Dungeon Finder is off
    SMSG_LFG_PLAYER_INFO = 0x36F,                /// ditto: the random dungeons' rewards and what the player may not join
    SMSG_LFG_PARTY_INFO = 0x372,                 /// ditto: what each other member of the group may not join
    CMSG_LFG_LEAVE = 0x35D,                      /// ditto: out of the queue (2.4.3's `CMSG_LFG_CLEAR_AUTOJOIN`'s number)
    CMSG_LFG_SET_ROLES = 0x36A,                  /// ditto: a member's answer to its group's role check
    SMSG_LFG_ROLE_CHECK_UPDATE = 0x363,          /// ditto: how the group's role check stands
    SMSG_LFG_JOIN_RESULT = 0x364,                /// ditto: a join taken, or why not
    SMSG_LFG_QUEUE_STATUS = 0x365,               /// ditto: how long the wait is, and what the group still needs
    SMSG_LFG_UPDATE_PLAYER = 0x367,              /// ditto: the player's queue state
    SMSG_LFG_UPDATE_PARTY = 0x368,               /// ditto: its group's
    SMSG_LFG_ROLE_CHOSEN = 0x2BB,                /// ditto: a member answered the role check
    SMSG_INSTANCE_LOCK_WARNING_QUERY = 0x147,    /// 3.3.5a: saved to this copy unless it leaves (1.12's attack swing's)
    CMSG_INSTANCE_LOCK_RESPONSE = 0x13F,         /// ditto: its answer, to be saved or to leave
    CMSG_SET_SAVED_INSTANCE_EXTEND = 0x292,      /// 3.3.5a: a saved ID extended or not (1.12's meeting stone join's)
    SMSG_LFG_PROPOSAL_UPDATE = 0x361,            /// ditto: a dungeon offered to a group found, and who accepted
    CMSG_LFG_PROPOSAL_RESULT = 0x362,            /// ditto: a player accepts the dungeon offered, or declines it
    CMSG_LFG_TELEPORT = 0x370,                   /// ditto: into the group's dungeon, or out of it
    SMSG_LFG_TELEPORT_DENIED = 0x200,            /// ditto: why not (2.4.3's `CMSG_SET_LOOKING_FOR_GROUP`'s number)
    CMSG_LFG_SET_BOOT_VOTE = 0x36C,              /// ditto: a vote on putting a member out (2.4.3's `SMSG_LFG_UPDATE`'s)
    SMSG_LFG_BOOT_PROPOSAL_UPDATE = 0x36D,       /// ditto: how that vote stands (2.4.3's `SMSG_LFG_UPDATE_LFM`'s)
    SMSG_LFG_PLAYER_REWARD = 0x1FF,              /// ditto: a random dungeon done, and its reward (`MSG_LOOKING_FOR_GROUP`'s)
    SMSG_CALENDAR_SEND_NUM_PENDING = 0x448,
    SMSG_PHASE_SHIFT_CHANGE = 0x47C, /// 3.3.5a: the player's phases (one bit each)
    SMSG_MONSTER_MOVE_TRANSPORT = 0x2AE,  /// 3.3.5a's: a unit's move in a transport's or vehicle's seat
    CMSG_REQUEST_VEHICLE_EXIT = 0x476,    /// ditto: a passenger asks to leave its vehicle
    CMSG_REQUEST_VEHICLE_PREV_SEAT = 0x477,   /// ditto: to move to the seat before its own
    CMSG_REQUEST_VEHICLE_NEXT_SEAT = 0x478,   /// ditto: after
    CMSG_REQUEST_VEHICLE_SWITCH_SEAT = 0x479, /// ditto: to a seat it names
    CMSG_DISMISS_CONTROLLED_VEHICLE = 0x46D,  /// ditto: its driver gets out (a move of the vehicle)
    CMSG_CHANGE_SEATS_ON_CONTROLLED_VEHICLE = 0x49B, /// ditto: its driver moves to another seat (ditto, then the seat)
    SMSG_PLAYER_VEHICLE_DATA = 0x4A7,         /// ditto: an aura temporarily gives a player a vehicle's client data
    CMSG_PLAYER_VEHICLE_ENTER = 0x4A8,        /// ditto: a player clicks another player's mounted vehicle
    CMSG_EJECT_PASSENGER = 0x4A9,             /// ditto: its driver puts a passenger out
    SMSG_TRIGGER_MOVIE = 0x464,             /// 3.3.5a's Movie.dbc selection
    CMSG_COMPLETE_MOVIE = 0x465,            /// 3.3.5a's acknowledgement
    SMSG_QUESTUPDATE_ADD_PVP_KILL = 0x46F,     /// 3.3.5a's: one more player killed for a quest
    SMSG_ACHIEVEMENT_EARNED = 0x468,           /// 3.3.5a's: a player earned an achievement
    CMSG_GAMEOBJ_REPORT_USE = 0x481,           /// 3.3.5a's: an object used, for the achievements (a book read)
    CMSG_HEARTH_AND_RESURRECT = 0x49C,         /// 3.3.5a's: out of Wintergrasp, alive
    SMSG_SOCKET_GEMS_RESULT = 0x50B,           /// 3.3.5a's: what an item's sockets hold now
    SMSG_CRITERIA_DELETED = 0x49D,             /// 3.3.5a's: a criterion's progress is none again
    SMSG_CRITERIA_UPDATE = 0x46A,              /// ditto: a criterion's progress
    CMSG_QUERY_INSPECT_ACHIEVEMENTS = 0x46B,   /// ditto: another player's, for the inspect frame
    SMSG_RESPOND_INSPECT_ACHIEVEMENTS = 0x46C, /// ditto: the answer
    SMSG_ALL_ACHIEVEMENT_DATA = 0x47D,
    SMSG_POWER_UPDATE = 0x480,          /// 3.3.5a's: corrects a unit's predicted power
    SMSG_HIGHEST_THREAT_UPDATE = 0x482, /// 3.3.5a's: a creature's threat list, and its new victim
    SMSG_THREAT_UPDATE = 0x483,         /// ditto: its threat list
    SMSG_THREAT_REMOVE = 0x484,         /// ditto: one unit off it
    SMSG_THREAT_CLEAR = 0x485,          /// ditto: emptied
    SMSG_CONVERT_RUNE = 0x486,          /// 3.3.5a's: a rune's type changed (a death rune, and back)
    SMSG_RESYNC_RUNES = 0x487,          /// ditto: every rune's type and refresh
    SMSG_ADD_RUNE_POWER = 0x488,        /// ditto: runes made ready (Empower Rune Weapon, Blood Tap)
    CMSG_REMOVE_GLYPH = 0x48A,
    CMSG_DISMISS_CRITTER = 0x48D, /// 3.3.5a's: the companion sent away from its portrait
    CMSG_AUCTION_LIST_PENDING_SALES = 0x48F, /// 3.3.5a's: the owner's sold auctions whose money is on its way
    SMSG_AUCTION_LIST_PENDING_SALES = 0x490, /// ditto: the answer
    CMSG_GET_MIRRORIMAGE_DATA = 0x401, /// 3.3.5a's: a mirror image's looks asked for
    SMSG_MIRRORIMAGE_DATA = 0x402,     /// ditto: the answer
    SMSG_EQUIPMENT_SET_SAVED = 0x137,  /// 3.3.5a: a set's index and guid (1.12's `SMSG_UPDATE_AURA_DURATION`, which 3.3.5a's
                                       /// aura update replaces)
    CMSG_DELETEEQUIPMENT_SET = 0x13E,
    SMSG_ITEM_REFUND_INFO_RESPONSE = 0x4B2, /// (3.3.5a's)
    CMSG_ITEM_REFUND_INFO = 0x4B3,          /// ditto
    CMSG_ITEM_REFUND = 0x4B4,               /// ditto
    SMSG_ITEM_REFUND_RESULT = 0x4B5,        /// ditto
    SMSG_EQUIPMENT_SET_LIST = 0x4BC,
    CMSG_EQUIPMENT_SET_SAVE = 0x4BD,
    CMSG_EQUIPMENT_SET_USE = 0x4D5,
    SMSG_EQUIPMENT_SET_USE_RESULT = 0x4D6,
    // 3.3.5a's battlefield manager: Wintergrasp's queue and its way in (decomp BattlefieldInfo.cpp)
    SMSG_BATTLEFIELD_MGR_ENTRY_INVITE = 0x4DE,          /// in now? (battle, area, until when)
    CMSG_BATTLEFIELD_MGR_ENTRY_INVITE_RESPONSE = 0x4DF, /// ditto, answered
    SMSG_BATTLEFIELD_MGR_ENTERED = 0x4E0,               /// in the battle
    SMSG_BATTLEFIELD_MGR_QUEUE_INVITE = 0x4E1,          /// queue for the battle to come?
    CMSG_BATTLEFIELD_MGR_QUEUE_INVITE_RESPONSE = 0x4E2, /// ditto, answered
    CMSG_BATTLEFIELD_MGR_QUEUE_REQUEST = 0x4E3,         /// queue (a battlemaster's, the frame's)
    SMSG_BATTLEFIELD_MGR_QUEUE_REQUEST_RESPONSE = 0x4E4, /// ditto: queued, or not
    SMSG_BATTLEFIELD_MGR_EJECT_PENDING = 0x4E5,         /// out soon
    SMSG_BATTLEFIELD_MGR_EJECTED = 0x4E6,               /// out of the battle (or its queue)
    CMSG_BATTLEFIELD_MGR_EXIT_REQUEST = 0x4E7,          /// out of its queue
    SMSG_BATTLEFIELD_MGR_STATE_CHANGE = 0x4E8,          /// the battle's state, from and to
    MSG_SET_RAID_DIFFICULTY = 0x4EB,
    CMSG_UI_TIME_REQUEST = 0x4F6, /// 3.3.5a: a timer world state (an arena's, Wintergrasp's) asks the server's time
    SMSG_UI_TIME = 0x4F7,         /// ditto: its Unix time
}

/// One past the highest opcode the build's client uses: 1.12's 0x33C, 2.4.3's 0x424 (CMaNGOS-tbc `NUM_MSG_TYPES`). A
/// header naming one past it is malformed.
enum uint numMessageTypes = byVersion!(0x33C, 0x424, 0x51F);

/// Result codes of `SMSG_AUTH_RESPONSE` (the AUTH_* range of the response codes).
enum AuthResponse : ubyte
{
    AUTH_OK = 0x0C,
    AUTH_FAILED = 0x0D,
    AUTH_REJECT = 0x0E,
    AUTH_BAD_SERVER_PROOF = 0x0F,
    AUTH_UNAVAILABLE = 0x10,
    AUTH_SYSTEM_ERROR = 0x11,
    AUTH_BILLING_ERROR = 0x12,
    AUTH_BILLING_EXPIRED = 0x13,
    AUTH_VERSION_MISMATCH = 0x14,
    AUTH_UNKNOWN_ACCOUNT = 0x15,
    AUTH_INCORRECT_PASSWORD = 0x16,
    AUTH_SESSION_EXPIRED = 0x17,
    AUTH_SERVER_SHUTTING_DOWN = 0x18,
    AUTH_ALREADY_LOGGING_IN = 0x19,
    AUTH_LOGIN_SERVER_NOT_FOUND = 0x1A,
    AUTH_WAIT_QUEUE = 0x1B,
    AUTH_BANNED = 0x1C,
    AUTH_ALREADY_ONLINE = 0x1D,
    AUTH_NO_TIME = 0x1E,
    AUTH_DB_BUSY = 0x1F,
    AUTH_SUSPENDED = 0x20,
    AUTH_PARENTAL_CONTROL = 0x21,
}

/// Result codes of `SMSG_CHARACTER_LOGIN_FAILED`.
enum CharacterLoginFailure : ubyte
{
    CHAR_LOGIN_NO_WORLD = 0x01,
    CHAR_LOGIN_DUPLICATE_CHARACTER = 0x02,
    CHAR_LOGIN_NO_INSTANCES = 0x03,
    CHAR_LOGIN_DISABLED = 0x04,
    CHAR_LOGIN_NO_CHARACTER = 0x05,
    CHAR_LOGIN_LOCKED_FOR_TRANSFER = 0x06,
    CHAR_LOGIN_LOCKED_BY_BILLING = 0x07,
    /// (3.3.5a's 8 is "locked by the mobile auction house": its plain failure is 0, survey 1's decomp)
    CHAR_LOGIN_FAILED = byVersion!(0x08, 0x08, 0x00),
}

/// Result codes of `SMSG_CHAR_CREATE` and `SMSG_CHAR_DELETE` (the CHAR_* range of the response codes).
/// (2.4.3 renumbered them: CMaNGOS-tbc `ResponseCodes`.)
enum CharacterResponse : ubyte
{
    CHAR_CREATE_IN_PROGRESS = byVersion!(0x2D, 0x2E, 0x2E),
    CHAR_CREATE_SUCCESS = byVersion!(0x2E, 0x2F, 0x2F),
    CHAR_CREATE_ERROR = byVersion!(0x2F, 0x30, 0x30),
    CHAR_CREATE_FAILED = byVersion!(0x30, 0x31, 0x31),
    CHAR_CREATE_NAME_IN_USE = byVersion!(0x31, 0x32, 0x32),
    CHAR_CREATE_PVP_TEAMS_VIOLATION = byVersion!(0x33, 0x34, 0x34),
    CHAR_CREATE_SERVER_LIMIT = byVersion!(0x34, 0x35, 0x35),
    CHAR_CREATE_ACCOUNT_LIMIT = byVersion!(0x35, 0x36, 0x36),
    /// 3.3.5a's: a Death Knight needs a level 55 character on the realm; one Death Knight a realm (TrinityCore 3.3.5
    /// `ResponseCodes`; the others never send them: there, as `CHAR_CREATE_FAILED`)
    CHAR_CREATE_LEVEL_REQUIREMENT = byVersion!(0x30, 0x31, 59),
    CHAR_CREATE_UNIQUE_CLASS_LIMIT = byVersion!(0x30, 0x31, 60), /// ditto
    /// In the client's order between NAME_IN_USE and PVP_TEAMS_VIOLATION (as vmangos numbers them). CMaNGOS has
    /// 0x3A, marked unsure, which the client shows as "character deletion failed".
    CHAR_CREATE_DISABLED = byVersion!(0x32, 0x33, 0x33),
    CHAR_DELETE_IN_PROGRESS = byVersion!(0x38, 0x3A, 0x46),
    CHAR_DELETE_SUCCESS = byVersion!(0x39, 0x3B, 0x47),
    CHAR_DELETE_FAILED = byVersion!(0x3A, 0x3C, 0x48),
    CHAR_DELETE_FAILED_GUILD_LEADER = byVersion!(0x3A, 0x3E, 0x4A), /// the same code as `CHAR_DELETE_FAILED`: the real one is not known
}

/// The kind of a chat message (`SMSG_MESSAGECHAT`, `CMSG_MESSAGECHAT`).
/// (2.4.3 renumbered them all: CMaNGOS-tbc `ChatMsg`.)
enum ChatType : uint
{
    CHAT_MSG_SAY = byVersion!(0x00, 0x1, 0x1),
    CHAT_MSG_PARTY = byVersion!(0x01, 0x2, 0x2),
    CHAT_MSG_PARTY_LEADER = 0x33, /// 3.3.5a's: the party's leader says it
    CHAT_MSG_RAID = byVersion!(0x02, 0x3, 0x3),
    CHAT_MSG_GUILD = byVersion!(0x03, 0x4, 0x4),
    CHAT_MSG_OFFICER = byVersion!(0x04, 0x5, 0x5),
    CHAT_MSG_YELL = byVersion!(0x05, 0x6, 0x6),
    CHAT_MSG_WHISPER = byVersion!(0x06, 0x7, 0x7),
    CHAT_MSG_WHISPER_INFORM = byVersion!(0x07, 0x9, 0x9),
    CHAT_MSG_EMOTE = byVersion!(0x08, 0xA, 0xA),
    CHAT_MSG_TEXT_EMOTE = byVersion!(0x09, 0xB, 0xB),
    CHAT_MSG_SYSTEM = byVersion!(0x0A, 0x0, 0x0),
    CHAT_MSG_MONSTER_SAY = byVersion!(0x0B, 0xC, 0xC),
    CHAT_MSG_MONSTER_YELL = byVersion!(0x0C, 0xE, 0xE),
    CHAT_MSG_MONSTER_EMOTE = byVersion!(0x0D, 0x10, 0x10),
    CHAT_MSG_CHANNEL = byVersion!(0x0E, 0x11, 0x11),
    CHAT_MSG_AFK = byVersion!(0x14, 0x17, 0x17),
    CHAT_MSG_DND = byVersion!(0x15, 0x18, 0x18),
    CHAT_MSG_BG_SYSTEM_NEUTRAL = byVersion!(0x52, 0x24, 0x24),
    CHAT_MSG_BG_SYSTEM_ALLIANCE = byVersion!(0x53, 0x25, 0x25),
    CHAT_MSG_BG_SYSTEM_HORDE = byVersion!(0x54, 0x26, 0x26),
    CHAT_MSG_BATTLEGROUND = byVersion!(0x5C, 0x2C, 0x2C),
    CHAT_MSG_BATTLEGROUND_LEADER = byVersion!(0x5D, 0x2D, 0x2D),
    CHAT_MSG_IGNORED = byVersion!(0x16, 0x19, 0x19),
    CHAT_MSG_MONSTER_WHISPER = byVersion!(0x1A, 0xF, 0xF),
    CHAT_MSG_RAID_LEADER = byVersion!(0x57, 0x27, 0x27),
    CHAT_MSG_RAID_WARNING = byVersion!(0x58, 0x28, 0x28),
    CHAT_MSG_RAID_BOSS_WHISPER = byVersion!(0x59, 0x2A, 0x2A),
    CHAT_MSG_RAID_BOSS_EMOTE = byVersion!(0x5A, 0x29, 0x29),
}

/// The badge shown next to a speaker's name.
enum ChatTag : ubyte
{
    CHAT_TAG_NONE = 0,
    CHAT_TAG_AFK = 1,
    CHAT_TAG_DND = 2,
    CHAT_TAG_GM = byVersion!(3, 4, 4), /// (2.4.3's tag is a mask: 3 would be AFK and DND)
}

/// The language a message is spoken in.
enum Language : uint
{
    LANG_UNIVERSAL = 0,
    LANG_ORCISH = 1,
    LANG_DARNASSIAN = 2,
    LANG_TAURAHE = 3,
    LANG_DWARVISH = 6,
    LANG_COMMON = 7,
    LANG_DEMONIC = 8,
    LANG_TITAN = 9,
    LANG_THALASSIAN = 10,
    LANG_DRACONIC = 11,
    LANG_KALIMAG = 12,
    LANG_GNOMISH = 13,
    LANG_TROLL = 14,
    LANG_GUTTERSPEAK = 33,
    LANG_DRAENEI = 35,          /// 2.4.3's
    LANG_ADDON = 0xFFFFFFFF,
}

/**
 * The client's movement opcodes, whose bodies are a `MovementInfo` and nothing
 * else: every `MSG_MOVE_*` opcode except `MSG_MOVE_TIME_SKIPPED` (a guid and a
 * time), the teleport messages, which have handlers of their own, and what the
 * server sends others when the client acknowledges an order (speeds, root, knockback, water walk, feather
 * fall, hover: `dmangos.world.character.moveorders`). Collected
 * from `Opcode` at compile time, so an opcode added there is routed to the
 * movement handler without further changes.
 */
enum Opcode[] movementOpcodes = () {
    import std.algorithm.searching : canFind, startsWith;

    // Not a MovementInfo, or a reply to the server rather than a move to show others.
    enum notMovement = ["MSG_MOVE_TIME_SKIPPED", "MSG_MOVE_TELEPORT", "MSG_MOVE_TELEPORT_ACK",
        "MSG_MOVE_WORLDPORT_ACK", "MSG_MOVE_SET_RUN_SPEED", "MSG_MOVE_SET_RUN_BACK_SPEED", "MSG_MOVE_SET_SWIM_SPEED",
        "MSG_MOVE_SET_SWIM_BACK_SPEED", "MSG_MOVE_SET_WALK_SPEED", "MSG_MOVE_SET_TURN_RATE", "MSG_MOVE_ROOT",
        "MSG_MOVE_UNROOT", "MSG_MOVE_KNOCK_BACK", "MSG_MOVE_HOVER", "MSG_MOVE_FEATHER_FALL", "MSG_MOVE_WATER_WALK",
        "MSG_MOVE_SET_FLIGHT_SPEED", "MSG_MOVE_SET_FLIGHT_BACK_SPEED", "MSG_MOVE_UPDATE_CAN_FLY"];
    Opcode[] opcodes = [Opcode.CMSG_MOVE_SET_FLY]; // (2.4.3's, a move of its own)
    static foreach (name; __traits(allMembers, Opcode))
        static if (name.startsWith("MSG_MOVE_") && !notMovement.canFind(name))
            opcodes ~= __traits(getMember, Opcode, name);
    return opcodes;
}();

static assert(movementOpcodes.length == 25);

/**
 * Whether no two members of `E` share a value, except the members named in `aliases` (each meant to repeat
 * another's value). Checked at compile time below, for the enums whose values come from the client.
 */
bool uniqueValues(E, aliases...)()
{
    import std.algorithm.searching : canFind;
    import std.traits : EnumMembers;

    enum string[] allowed = [aliases];
    string[] names;
    static foreach (m; __traits(allMembers, E))
        names ~= m;
    foreach (i, a; [EnumMembers!E])
        foreach (j, b; [EnumMembers!E])
            if (i < j && a == b && !allowed.canFind(names[i]) && !allowed.canFind(names[j]))
                return false;
    return true;
}

static assert(uniqueValues!(Opcode, byVersion!("SMSG_INSTANCE_DIFFICULTY", "", ""),
    "SMSG_SHOW_MAILBOX", "CMSG_LFG_GET_STATUS",
    "CMSG_SET_CONTACT_NOTES", "SMSG_EQUIPMENT_SET_SAVED", "CMSG_LFG_JOIN", "CMSG_LFD_PLAYER_LOCK_INFO_REQUEST",
    "CMSG_LFG_LEAVE", "SMSG_LFG_ROLE_CHECK_UPDATE", "SMSG_LFG_JOIN_RESULT", "SMSG_LFG_QUEUE_STATUS",
    "SMSG_LFG_ROLE_CHOSEN", "SMSG_LFG_TELEPORT_DENIED", "SMSG_LFG_PLAYER_REWARD", "CMSG_LFG_SET_BOOT_VOTE",
    "SMSG_LFG_BOOT_PROPOSAL_UPDATE", "SMSG_INSTANCE_LOCK_WARNING_QUERY", "SMSG_UPDATE_INSTANCE_ENCOUNTER_UNIT", "CMSG_SET_SAVED_INSTANCE_EXTEND")(),
    "two opcodes share a value");
// (1.12 has no instance difficulty: its number is 1.12's defense message's; 2.4.3's contact notes take 1.12's ignore
// list's, which 2.4.3 replaced by the contact list; 3.3.5a's Dungeon Finder takes 2.4.3's LFG numbers, its lock
// warning 1.12's attack swing refusal's, which none sends; its lock extension 1.12's meeting stone join's, which it
// does not handle; its boss frames 1.12's spawn animation's, which 3.3.5a is not sent)
static assert(uniqueValues!(CharacterResponse, "CHAR_DELETE_FAILED_GUILD_LEADER",
    isWotlk ? "" : "CHAR_CREATE_LEVEL_REQUIREMENT",
    isWotlk ? "" : "CHAR_CREATE_UNIQUE_CLASS_LIMIT")(),
    "two character responses share a value");
// (the Death Knight's two refusals are 3.3.5a's; the others' clients have only "failed")

unittest
{
    enum Probe { a = 1, b = 2, c = 1 }
    static assert(!uniqueValues!Probe());
    static assert(uniqueValues!(Probe, "c")());
}
