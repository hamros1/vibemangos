/**
 * The 1.12.1 client's update fields: the 32-bit slots that describe every
 * object it knows about.
 *
 * Everything here comes from one table, `updateFields`, the field list of
 * client build 5875: each field's object type, name, first slot, size in slots,
 * value type and visibility. At compile time it is turned into
 * $(UL
 *   $(LI a `ushort` constant per field, under its usual name (`UNIT_FIELD_HEALTH`), so
 *        fields can be looked up in any 1.12 reference;)
 *   $(LI `fieldCount!type`, the number of slots of each object type;)
 *   $(LI `fieldTypes!type` and `fieldVisibility!type`, a per-slot array of each.)
 * )
 * `dmangos.world.objects.UpdateValues` uses these to check, while compiling,
 * that a float is never written into an integer field, and to send other
 * players only the fields they may see.
 *
 * `PLAYER_FIELD_MOD_DAMAGE_DONE_PCT` is a float (1.0 = 100%), though the
 * generated field list calls it an integer: it is stored and sent as a float.
 */
module dmangos.protocol.updatefields;

import dmangos.clientversion : byVersion, isTbc, isWotlk;

/// Visible aura slots, and how many of them are for positive auras.
/// (2.4.3: 56, 40 of them positive: CMaNGOS-tbc and OregonCore `MAX_AURAS`, `MAX_POSITIVE_AURAS`)
/// (3.3.5a: 255, the client's slot a byte and 0xFF none, `CGUnit_C::OnAuraUpdate`; one range for both kinds)
enum uint maxAuras = byVersion!(48, 56, 255),
    maxPositiveAuras = byVersion!(32, 40, 0);

/// `TypeMask`, sent in `OBJECT_FIELD_TYPE`.
enum TypeMask : uint
{
    object = 0x0001,
    item = 0x0002,
    container = 0x0004,
    unit = 0x0008,
    player = 0x0010,
    gameObject = 0x0020,
    dynamicObject = 0x0040,
    corpse = 0x0080,
}

/// The object type, sent in a create block.
enum TypeId : ubyte
{
    object = 0,
    item = 1,
    container = 2,
    unit = 3,
    player = 4,
    gameObject = 5,
    dynamicObject = 6,
    corpse = 7,
}

/// The type of a field's value.
enum FieldType : ubyte
{
    none,
    int_,     /// a 32-bit integer (signed or not)
    guid,     /// two slots, low half first
    float_,
    bytes,    /// four separate bytes
    twoShort, /// two 16-bit halves
}

/// Who may see a field.
enum Visibility : uint
{
    none = 0x000,
    public_ = 0x001,     /// everyone
    private_ = 0x002,    /// the player itself
    ownerOnly = 0x004,   /// the owner (of an item, a pet)
    unk1 = 0x008,
    unk2 = 0x010,
    specialInfo = 0x020, /// a caster of Beast Lore
    groupOnly = 0x040,   /// the group
    unk5 = 0x080,
    dynamic = 0x100,     /// everyone, with values that depend on who looks
    serverOnly = 0x8000, /// nobody: a slot the server keeps past the client's fields (3.3.5a's object positions)
}

/// One row of the field table.
struct UpdateField
{
    TypeMask owner; /// the type that declares the field
    string name;
    ushort offset;  /// first slot
    ushort size;    /// in slots; 0 for the `*_END` markers
    FieldType type;
    Visibility visibility;
    /**
     * A view into another field's slot instead of slots of its own (size 0): 1 to 4 its byte 0 to 3, 5 and 6 its
     * 16-bit half 0 and 1. 3.3.5a packs fields 2.4.3 kept apart (`GAMEOBJECT_STATE` is byte 0 of
     * `GAMEOBJECT_BYTES_1`), and the code names them alike in every version.
     */
    ubyte part;
}

/// The field table of this build's client (`dmangos.clientversion`); see the module documentation.
static if (isWotlk)
    alias updateFields = wotlkUpdateFields;
else static if (isTbc)
    alias updateFields = tbcUpdateFields;
else
    alias updateFields = classicUpdateFields;

/**
 * The 3.3.5a client's field table (build 12340), generated from the client decompilation's object data layouts
 * (baaronz/decomp: `CGObjectData` ... `CGCorpseData`, each member at its offset; the generator is
 * tools/genwotlkfields.py). Names are 2.4.3's where 3.3.5a keeps the field, TrinityCore 3.3.5's for its own;
 * visibility (the server's, not in the client) is the 2.4.3 row's of that name, else TrinityCore's.
 */
immutable UpdateField[] wotlkUpdateFields = () {
    alias F = UpdateField, O = TypeMask, T = FieldType, V = Visibility;
    return [
    F(O.object, "OBJECT_FIELD_GUID", 0x0, 2, T.guid, V.public_),
    F(O.object, "OBJECT_FIELD_TYPE", 0x2, 1, T.int_, V.public_),
    F(O.object, "OBJECT_FIELD_ENTRY", 0x3, 1, T.int_, V.public_),
    F(O.object, "OBJECT_FIELD_SCALE_X", 0x4, 1, T.float_, V.public_),
    F(O.object, "OBJECT_FIELD_PADDING", 0x5, 1, T.int_, V.none),
    F(O.object, "OBJECT_END", 0x6, 0, T.none, V.none),
    F(O.item, "ITEM_FIELD_OWNER", 0x6, 2, T.guid, V.public_),
    F(O.item, "ITEM_FIELD_CONTAINED", 0x8, 2, T.guid, V.public_),
    F(O.item, "ITEM_FIELD_CREATOR", 0xA, 2, T.guid, V.public_),
    F(O.item, "ITEM_FIELD_GIFTCREATOR", 0xC, 2, T.guid, V.public_),
    F(O.item, "ITEM_FIELD_STACK_COUNT", 0xE, 1, T.int_, V.ownerOnly | V.unk2),
    F(O.item, "ITEM_FIELD_DURATION", 0xF, 1, T.int_, V.ownerOnly | V.unk2),
    F(O.item, "ITEM_FIELD_SPELL_CHARGES", 0x10, 5, T.int_, V.ownerOnly | V.unk2),
    F(O.item, "ITEM_FIELD_FLAGS", 0x15, 1, T.int_, V.public_),
    F(O.item, "ITEM_FIELD_ENCHANTMENT", 0x16, 36, T.int_, V.public_),
    F(O.item, "ITEM_FIELD_PROPERTY_SEED", 0x3A, 1, T.int_, V.public_),
    F(O.item, "ITEM_FIELD_RANDOM_PROPERTIES_ID", 0x3B, 1, T.int_, V.public_),
    F(O.item, "ITEM_FIELD_DURABILITY", 0x3C, 1, T.int_, V.ownerOnly | V.unk2),
    F(O.item, "ITEM_FIELD_MAXDURABILITY", 0x3D, 1, T.int_, V.ownerOnly | V.unk2),
    F(O.item, "ITEM_FIELD_CREATE_PLAYED_TIME", 0x3E, 1, T.int_, V.public_),
    F(O.item, "ITEM_FIELD_PAD", 0x3F, 1, T.int_, V.none),
    F(O.item, "ITEM_END", 0x40, 0, T.none, V.none),
    F(O.container, "CONTAINER_FIELD_NUM_SLOTS", 0x40, 1, T.int_, V.public_),
    F(O.container, "CONTAINER_ALIGN_PAD", 0x41, 1, T.bytes, V.none),
    F(O.container, "CONTAINER_FIELD_SLOT_1", 0x42, 72, T.guid, V.public_),
    F(O.container, "CONTAINER_END", 0x8A, 0, T.none, V.none),
    F(O.unit, "UNIT_FIELD_CHARM", 0x6, 2, T.guid, V.public_),
    F(O.unit, "UNIT_FIELD_SUMMON", 0x8, 2, T.guid, V.public_),
    F(O.unit, "UNIT_FIELD_CRITTER", 0xA, 2, T.guid, V.private_),
    F(O.unit, "UNIT_FIELD_CHARMEDBY", 0xC, 2, T.guid, V.public_),
    F(O.unit, "UNIT_FIELD_SUMMONEDBY", 0xE, 2, T.guid, V.public_),
    F(O.unit, "UNIT_FIELD_CREATEDBY", 0x10, 2, T.guid, V.public_),
    F(O.unit, "UNIT_FIELD_TARGET", 0x12, 2, T.guid, V.public_),
    F(O.unit, "UNIT_FIELD_CHANNEL_OBJECT", 0x14, 2, T.guid, V.public_),
    F(O.unit, "UNIT_CHANNEL_SPELL", 0x16, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_BYTES_0", 0x17, 1, T.bytes, V.public_),
    F(O.unit, "UNIT_FIELD_HEALTH", 0x18, 1, T.int_, V.dynamic),
    F(O.unit, "UNIT_FIELD_POWER1", 0x19, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_POWER2", 0x1A, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_POWER3", 0x1B, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_POWER4", 0x1C, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_POWER5", 0x1D, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_POWER6", 0x1E, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_POWER7", 0x1F, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_MAXHEALTH", 0x20, 1, T.int_, V.dynamic),
    F(O.unit, "UNIT_FIELD_MAXPOWER1", 0x21, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_MAXPOWER2", 0x22, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_MAXPOWER3", 0x23, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_MAXPOWER4", 0x24, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_MAXPOWER5", 0x25, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_MAXPOWER6", 0x26, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_MAXPOWER7", 0x27, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_POWER_REGEN_FLAT_MODIFIER", 0x28, 7, T.float_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_POWER_REGEN_INTERRUPTED_FLAT_MODIFIER", 0x2F, 7, T.float_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_LEVEL", 0x36, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_FACTIONTEMPLATE", 0x37, 1, T.int_, V.public_),
    F(O.unit, "UNIT_VIRTUAL_ITEM_SLOT_ID", 0x38, 3, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_FLAGS", 0x3B, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_FLAGS_2", 0x3C, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_AURASTATE", 0x3D, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_BASEATTACKTIME", 0x3E, 2, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_RANGEDATTACKTIME", 0x40, 1, T.int_, V.private_),
    F(O.unit, "UNIT_FIELD_BOUNDINGRADIUS", 0x41, 1, T.float_, V.public_),
    F(O.unit, "UNIT_FIELD_COMBATREACH", 0x42, 1, T.float_, V.public_),
    F(O.unit, "UNIT_FIELD_DISPLAYID", 0x43, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_NATIVEDISPLAYID", 0x44, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_MOUNTDISPLAYID", 0x45, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_MINDAMAGE", 0x46, 1, T.float_, V.private_ | V.ownerOnly | V.specialInfo),
    F(O.unit, "UNIT_FIELD_MAXDAMAGE", 0x47, 1, T.float_, V.private_ | V.ownerOnly | V.specialInfo),
    F(O.unit, "UNIT_FIELD_MINOFFHANDDAMAGE", 0x48, 1, T.float_, V.private_ | V.ownerOnly | V.specialInfo),
    F(O.unit, "UNIT_FIELD_MAXOFFHANDDAMAGE", 0x49, 1, T.float_, V.private_ | V.ownerOnly | V.specialInfo),
    F(O.unit, "UNIT_FIELD_BYTES_1", 0x4A, 1, T.bytes, V.public_),
    F(O.unit, "UNIT_FIELD_PETNUMBER", 0x4B, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_PET_NAME_TIMESTAMP", 0x4C, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_PETEXPERIENCE", 0x4D, 1, T.int_, V.ownerOnly),
    F(O.unit, "UNIT_FIELD_PETNEXTLEVELEXP", 0x4E, 1, T.int_, V.ownerOnly),
    F(O.unit, "UNIT_DYNAMIC_FLAGS", 0x4F, 1, T.int_, V.dynamic),
    F(O.unit, "UNIT_MOD_CAST_SPEED", 0x50, 1, T.float_, V.public_),
    F(O.unit, "UNIT_CREATED_BY_SPELL", 0x51, 1, T.int_, V.public_),
    F(O.unit, "UNIT_NPC_FLAGS", 0x52, 1, T.int_, V.dynamic),
    F(O.unit, "UNIT_NPC_EMOTESTATE", 0x53, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_STAT0", 0x54, 1, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_STAT1", 0x55, 1, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_STAT2", 0x56, 1, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_STAT3", 0x57, 1, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_STAT4", 0x58, 1, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_POSSTAT0", 0x59, 1, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_POSSTAT1", 0x5A, 1, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_POSSTAT2", 0x5B, 1, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_POSSTAT3", 0x5C, 1, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_POSSTAT4", 0x5D, 1, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_NEGSTAT0", 0x5E, 1, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_NEGSTAT1", 0x5F, 1, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_NEGSTAT2", 0x60, 1, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_NEGSTAT3", 0x61, 1, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_NEGSTAT4", 0x62, 1, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_RESISTANCES", 0x63, 7, T.int_, V.private_ | V.ownerOnly | V.specialInfo),
    F(O.unit, "UNIT_FIELD_RESISTANCEBUFFMODSPOSITIVE", 0x6A, 7, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_RESISTANCEBUFFMODSNEGATIVE", 0x71, 7, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_BASE_MANA", 0x78, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_BASE_HEALTH", 0x79, 1, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_BYTES_2", 0x7A, 1, T.bytes, V.public_),
    F(O.unit, "UNIT_FIELD_ATTACK_POWER", 0x7B, 1, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_ATTACK_POWER_MODS", 0x7C, 1, T.twoShort, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_ATTACK_POWER_MULTIPLIER", 0x7D, 1, T.float_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_RANGED_ATTACK_POWER", 0x7E, 1, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_RANGED_ATTACK_POWER_MODS", 0x7F, 1, T.twoShort, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_RANGED_ATTACK_POWER_MULTIPLIER", 0x80, 1, T.float_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_MINRANGEDDAMAGE", 0x81, 1, T.float_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_MAXRANGEDDAMAGE", 0x82, 1, T.float_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_POWER_COST_MODIFIER", 0x83, 7, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_POWER_COST_MULTIPLIER", 0x8A, 7, T.float_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_MAXHEALTHMODIFIER", 0x91, 1, T.float_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_HOVERHEIGHT", 0x92, 1, T.float_, V.public_),
    F(O.unit, "UNIT_FIELD_PADDING", 0x93, 1, T.int_, V.none),
    F(O.unit, "UNIT_END", 0x94, 0, T.none, V.none),
    F(O.player, "PLAYER_DUEL_ARBITER", 0x94, 2, T.guid, V.public_),
    F(O.player, "PLAYER_FLAGS", 0x96, 1, T.int_, V.public_),
    F(O.player, "PLAYER_GUILDID", 0x97, 1, T.int_, V.public_),
    F(O.player, "PLAYER_GUILDRANK", 0x98, 1, T.int_, V.public_),
    F(O.player, "PLAYER_BYTES", 0x99, 1, T.bytes, V.public_),
    F(O.player, "PLAYER_BYTES_2", 0x9A, 1, T.bytes, V.public_),
    F(O.player, "PLAYER_BYTES_3", 0x9B, 1, T.bytes, V.public_),
    F(O.player, "PLAYER_DUEL_TEAM", 0x9C, 1, T.int_, V.public_),
    F(O.player, "PLAYER_GUILD_TIMESTAMP", 0x9D, 1, T.int_, V.public_),
    F(O.player, "PLAYER_QUEST_LOG_1_1", 0x9E, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_1_2", 0x9F, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_1_3", 0xA0, 2, T.twoShort, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_1_4", 0xA2, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_2_1", 0xA3, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_2_2", 0xA4, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_2_3", 0xA5, 2, T.twoShort, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_2_4", 0xA7, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_3_1", 0xA8, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_3_2", 0xA9, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_3_3", 0xAA, 2, T.twoShort, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_3_4", 0xAC, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_4_1", 0xAD, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_4_2", 0xAE, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_4_3", 0xAF, 2, T.twoShort, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_4_4", 0xB1, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_5_1", 0xB2, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_5_2", 0xB3, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_5_3", 0xB4, 2, T.twoShort, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_5_4", 0xB6, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_6_1", 0xB7, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_6_2", 0xB8, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_6_3", 0xB9, 2, T.twoShort, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_6_4", 0xBB, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_7_1", 0xBC, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_7_2", 0xBD, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_7_3", 0xBE, 2, T.twoShort, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_7_4", 0xC0, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_8_1", 0xC1, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_8_2", 0xC2, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_8_3", 0xC3, 2, T.twoShort, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_8_4", 0xC5, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_9_1", 0xC6, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_9_2", 0xC7, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_9_3", 0xC8, 2, T.twoShort, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_9_4", 0xCA, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_10_1", 0xCB, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_10_2", 0xCC, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_10_3", 0xCD, 2, T.twoShort, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_10_4", 0xCF, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_11_1", 0xD0, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_11_2", 0xD1, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_11_3", 0xD2, 2, T.twoShort, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_11_4", 0xD4, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_12_1", 0xD5, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_12_2", 0xD6, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_12_3", 0xD7, 2, T.twoShort, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_12_4", 0xD9, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_13_1", 0xDA, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_13_2", 0xDB, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_13_3", 0xDC, 2, T.twoShort, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_13_4", 0xDE, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_14_1", 0xDF, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_14_2", 0xE0, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_14_3", 0xE1, 2, T.twoShort, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_14_4", 0xE3, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_15_1", 0xE4, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_15_2", 0xE5, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_15_3", 0xE6, 2, T.twoShort, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_15_4", 0xE8, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_16_1", 0xE9, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_16_2", 0xEA, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_16_3", 0xEB, 2, T.twoShort, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_16_4", 0xED, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_17_1", 0xEE, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_17_2", 0xEF, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_17_3", 0xF0, 2, T.twoShort, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_17_4", 0xF2, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_18_1", 0xF3, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_18_2", 0xF4, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_18_3", 0xF5, 2, T.twoShort, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_18_4", 0xF7, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_19_1", 0xF8, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_19_2", 0xF9, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_19_3", 0xFA, 2, T.twoShort, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_19_4", 0xFC, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_20_1", 0xFD, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_20_2", 0xFE, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_20_3", 0xFF, 2, T.twoShort, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_20_4", 0x101, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_21_1", 0x102, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_21_2", 0x103, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_21_3", 0x104, 2, T.twoShort, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_21_4", 0x106, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_22_1", 0x107, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_22_2", 0x108, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_22_3", 0x109, 2, T.twoShort, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_22_4", 0x10B, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_23_1", 0x10C, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_23_2", 0x10D, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_23_3", 0x10E, 2, T.twoShort, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_23_4", 0x110, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_24_1", 0x111, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_24_2", 0x112, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_24_3", 0x113, 2, T.twoShort, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_24_4", 0x115, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_25_1", 0x116, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_25_2", 0x117, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_25_3", 0x118, 2, T.twoShort, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_25_4", 0x11A, 1, T.int_, V.private_),
    F(O.player, "PLAYER_VISIBLE_ITEM_1_ENTRYID", 0x11B, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_1_ENCHANTMENT", 0x11C, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_2_ENTRYID", 0x11D, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_2_ENCHANTMENT", 0x11E, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_3_ENTRYID", 0x11F, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_3_ENCHANTMENT", 0x120, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_4_ENTRYID", 0x121, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_4_ENCHANTMENT", 0x122, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_5_ENTRYID", 0x123, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_5_ENCHANTMENT", 0x124, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_6_ENTRYID", 0x125, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_6_ENCHANTMENT", 0x126, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_7_ENTRYID", 0x127, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_7_ENCHANTMENT", 0x128, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_8_ENTRYID", 0x129, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_8_ENCHANTMENT", 0x12A, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_9_ENTRYID", 0x12B, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_9_ENCHANTMENT", 0x12C, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_10_ENTRYID", 0x12D, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_10_ENCHANTMENT", 0x12E, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_11_ENTRYID", 0x12F, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_11_ENCHANTMENT", 0x130, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_12_ENTRYID", 0x131, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_12_ENCHANTMENT", 0x132, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_13_ENTRYID", 0x133, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_13_ENCHANTMENT", 0x134, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_14_ENTRYID", 0x135, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_14_ENCHANTMENT", 0x136, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_15_ENTRYID", 0x137, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_15_ENCHANTMENT", 0x138, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_16_ENTRYID", 0x139, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_16_ENCHANTMENT", 0x13A, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_17_ENTRYID", 0x13B, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_17_ENCHANTMENT", 0x13C, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_18_ENTRYID", 0x13D, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_18_ENCHANTMENT", 0x13E, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_19_ENTRYID", 0x13F, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_19_ENCHANTMENT", 0x140, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_CHOSEN_TITLE", 0x141, 1, T.int_, V.public_),
    F(O.player, "PLAYER_FAKE_INEBRIATION", 0x142, 1, T.int_, V.public_),
    F(O.player, "PLAYER_FIELD_PAD_0", 0x143, 1, T.int_, V.none),
    F(O.player, "PLAYER_FIELD_INV_SLOT_HEAD", 0x144, 46, T.guid, V.private_),
    F(O.player, "PLAYER_FIELD_PACK_SLOT_1", 0x172, 32, T.guid, V.private_),
    F(O.player, "PLAYER_FIELD_BANK_SLOT_1", 0x192, 56, T.guid, V.private_),
    F(O.player, "PLAYER_FIELD_BANKBAG_SLOT_1", 0x1CA, 14, T.guid, V.private_),
    F(O.player, "PLAYER_FIELD_VENDORBUYBACK_SLOT_1", 0x1D8, 24, T.guid, V.private_),
    F(O.player, "PLAYER_FIELD_KEYRING_SLOT_1", 0x1F0, 64, T.guid, V.private_),
    F(O.player, "PLAYER_FIELD_CURRENCYTOKEN_SLOT_1", 0x230, 64, T.guid, V.private_),
    F(O.player, "PLAYER_FARSIGHT", 0x270, 2, T.guid, V.private_),
    F(O.player, "PLAYER__FIELD_KNOWN_TITLES", 0x272, 6, T.guid, V.private_),
    F(O.player, "PLAYER_FIELD_KNOWN_CURRENCIES", 0x278, 2, T.guid, V.private_),
    F(O.player, "PLAYER_XP", 0x27A, 1, T.int_, V.private_),
    F(O.player, "PLAYER_NEXT_LEVEL_XP", 0x27B, 1, T.int_, V.private_),
    F(O.player, "PLAYER_SKILL_INFO_1_1", 0x27C, 384, T.twoShort, V.private_),
    F(O.player, "PLAYER_CHARACTER_POINTS1", 0x3FC, 1, T.int_, V.private_),
    F(O.player, "PLAYER_CHARACTER_POINTS2", 0x3FD, 1, T.int_, V.private_),
    F(O.player, "PLAYER_TRACK_CREATURES", 0x3FE, 1, T.int_, V.private_),
    F(O.player, "PLAYER_TRACK_RESOURCES", 0x3FF, 1, T.int_, V.private_),
    F(O.player, "PLAYER_BLOCK_PERCENTAGE", 0x400, 1, T.float_, V.private_),
    F(O.player, "PLAYER_DODGE_PERCENTAGE", 0x401, 1, T.float_, V.private_),
    F(O.player, "PLAYER_PARRY_PERCENTAGE", 0x402, 1, T.float_, V.private_),
    F(O.player, "PLAYER_EXPERTISE", 0x403, 1, T.int_, V.private_),
    F(O.player, "PLAYER_OFFHAND_EXPERTISE", 0x404, 1, T.int_, V.private_),
    F(O.player, "PLAYER_CRIT_PERCENTAGE", 0x405, 1, T.float_, V.private_),
    F(O.player, "PLAYER_RANGED_CRIT_PERCENTAGE", 0x406, 1, T.float_, V.private_),
    F(O.player, "PLAYER_OFFHAND_CRIT_PERCENTAGE", 0x407, 1, T.float_, V.private_),
    F(O.player, "PLAYER_SPELL_CRIT_PERCENTAGE1", 0x408, 7, T.float_, V.private_),
    F(O.player, "PLAYER_SHIELD_BLOCK", 0x40F, 1, T.int_, V.private_),
    F(O.player, "PLAYER_SHIELD_BLOCK_CRIT_PERCENTAGE", 0x410, 1, T.float_, V.private_),
    F(O.player, "PLAYER_EXPLORED_ZONES_1", 0x411, 128, T.bytes, V.private_),
    F(O.player, "PLAYER_REST_STATE_EXPERIENCE", 0x491, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_COINAGE", 0x492, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_MOD_DAMAGE_DONE_POS", 0x493, 7, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_MOD_DAMAGE_DONE_NEG", 0x49A, 7, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_MOD_DAMAGE_DONE_PCT", 0x4A1, 7, T.float_, V.private_),
    F(O.player, "PLAYER_FIELD_MOD_HEALING_DONE_POS", 0x4A8, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_MOD_HEALING_PCT", 0x4A9, 1, T.float_, V.private_),
    F(O.player, "PLAYER_FIELD_MOD_HEALING_DONE_PCT", 0x4AA, 1, T.float_, V.private_),
    F(O.player, "PLAYER_FIELD_MOD_TARGET_RESISTANCE", 0x4AB, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_MOD_TARGET_PHYSICAL_RESISTANCE", 0x4AC, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_BYTES", 0x4AD, 1, T.bytes, V.private_),
    F(O.player, "PLAYER_AMMO_ID", 0x4AE, 1, T.int_, V.private_),
    F(O.player, "PLAYER_SELF_RES_SPELL", 0x4AF, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_PVP_MEDALS", 0x4B0, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_BUYBACK_PRICE_1", 0x4B1, 12, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_BUYBACK_TIMESTAMP_1", 0x4BD, 12, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_KILLS", 0x4C9, 1, T.twoShort, V.private_),
    F(O.player, "PLAYER_FIELD_TODAY_CONTRIBUTION", 0x4CA, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_YESTERDAY_CONTRIBUTION", 0x4CB, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_LIFETIME_HONORABLE_KILLS", 0x4CC, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_BYTES2", 0x4CD, 1, T.bytes, V.private_),
    F(O.player, "PLAYER_FIELD_WATCHED_FACTION_INDEX", 0x4CE, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_COMBAT_RATING_1", 0x4CF, 25, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_ARENA_TEAM_INFO_1_1", 0x4E8, 21, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_HONOR_CURRENCY", 0x4FD, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_ARENA_CURRENCY", 0x4FE, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_MAX_LEVEL", 0x4FF, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_DAILY_QUESTS_1", 0x500, 25, T.int_, V.private_),
    F(O.player, "PLAYER_RUNE_REGEN_1", 0x519, 4, T.float_, V.private_),
    F(O.player, "PLAYER_NO_REAGENT_COST_1", 0x51D, 3, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_GLYPH_SLOTS_1", 0x520, 6, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_GLYPHS_1", 0x526, 6, T.int_, V.private_),
    F(O.player, "PLAYER_GLYPHS_ENABLED", 0x52C, 1, T.int_, V.private_),
    F(O.player, "PLAYER_PET_SPELL_POWER", 0x52D, 1, T.int_, V.private_),
    F(O.player, "PLAYER_END", 0x52E, 0, T.none, V.none),
    F(O.gameObject, "OBJECT_FIELD_CREATED_BY", 0x6, 2, T.guid, V.public_),
    F(O.gameObject, "GAMEOBJECT_DISPLAYID", 0x8, 1, T.int_, V.public_),
    F(O.gameObject, "GAMEOBJECT_FLAGS", 0x9, 1, T.int_, V.public_),
    F(O.gameObject, "GAMEOBJECT_PARENTROTATION", 0xA, 4, T.float_, V.public_),
    F(O.gameObject, "GAMEOBJECT_DYNAMIC", 0xE, 1, T.twoShort, V.dynamic),
    F(O.gameObject, "GAMEOBJECT_FACTION", 0xF, 1, T.int_, V.public_),
    F(O.gameObject, "GAMEOBJECT_LEVEL", 0x10, 1, T.int_, V.public_),
    F(O.gameObject, "GAMEOBJECT_BYTES_1", 0x11, 1, T.bytes, V.public_),
    F(O.gameObject, "GAMEOBJECT_END", 0x12, 0, T.none, V.none),
    F(O.gameObject, "GAMEOBJECT_STATE", 0x11, 0, T.int_, V.public_, 1),
    F(O.gameObject, "GAMEOBJECT_TYPE_ID", 0x11, 0, T.int_, V.public_, 2),
    F(O.gameObject, "GAMEOBJECT_ARTKIT", 0x11, 0, T.int_, V.public_, 3),
    F(O.gameObject, "GAMEOBJECT_ANIMPROGRESS", 0x11, 0, T.int_, V.public_, 4),
    F(O.gameObject, "GAMEOBJECT_DYN_FLAGS", 0xE, 0, T.int_, V.dynamic, 5),
    F(O.gameObject, "GAMEOBJECT_POS_X", 0x12, 1, T.float_, V.serverOnly),
    F(O.gameObject, "GAMEOBJECT_POS_Y", 0x13, 1, T.float_, V.serverOnly),
    F(O.gameObject, "GAMEOBJECT_POS_Z", 0x14, 1, T.float_, V.serverOnly),
    F(O.gameObject, "GAMEOBJECT_FACING", 0x15, 1, T.float_, V.serverOnly),
    F(O.gameObject, "GAMEOBJECT_ROTATION", 0x16, 4, T.float_, V.serverOnly),
    F(O.dynamicObject, "DYNAMICOBJECT_CASTER", 0x6, 2, T.guid, V.public_),
    F(O.dynamicObject, "DYNAMICOBJECT_BYTES", 0x8, 1, T.bytes, V.public_),
    F(O.dynamicObject, "DYNAMICOBJECT_SPELLID", 0x9, 1, T.int_, V.public_),
    F(O.dynamicObject, "DYNAMICOBJECT_RADIUS", 0xA, 1, T.float_, V.public_),
    F(O.dynamicObject, "DYNAMICOBJECT_CASTTIME", 0xB, 1, T.int_, V.public_),
    F(O.dynamicObject, "DYNAMICOBJECT_END", 0xC, 0, T.none, V.none),
    F(O.dynamicObject, "DYNAMICOBJECT_POS_X", 0xC, 1, T.float_, V.serverOnly),
    F(O.dynamicObject, "DYNAMICOBJECT_POS_Y", 0xD, 1, T.float_, V.serverOnly),
    F(O.dynamicObject, "DYNAMICOBJECT_POS_Z", 0xE, 1, T.float_, V.serverOnly),
    F(O.dynamicObject, "DYNAMICOBJECT_FACING", 0xF, 1, T.float_, V.serverOnly),
    F(O.corpse, "CORPSE_FIELD_OWNER", 0x6, 2, T.guid, V.public_),
    F(O.corpse, "CORPSE_FIELD_PARTY", 0x8, 2, T.guid, V.public_),
    F(O.corpse, "CORPSE_FIELD_DISPLAY_ID", 0xA, 1, T.int_, V.public_),
    F(O.corpse, "CORPSE_FIELD_ITEM", 0xB, 19, T.int_, V.public_),
    F(O.corpse, "CORPSE_FIELD_BYTES_1", 0x1E, 1, T.bytes, V.public_),
    F(O.corpse, "CORPSE_FIELD_BYTES_2", 0x1F, 1, T.bytes, V.public_),
    F(O.corpse, "CORPSE_FIELD_GUILD", 0x20, 1, T.int_, V.public_),
    F(O.corpse, "CORPSE_FIELD_FLAGS", 0x21, 1, T.int_, V.public_),
    F(O.corpse, "CORPSE_FIELD_DYNAMIC_FLAGS", 0x22, 1, T.int_, V.dynamic),
    F(O.corpse, "CORPSE_FIELD_PAD", 0x23, 1, T.int_, V.none),
    F(O.corpse, "CORPSE_END", 0x24, 0, T.none, V.none),
    F(O.corpse, "CORPSE_FIELD_FACING", 0x24, 1, T.float_, V.serverOnly),
    F(O.corpse, "CORPSE_FIELD_POS_X", 0x25, 1, T.float_, V.serverOnly),
    F(O.corpse, "CORPSE_FIELD_POS_Y", 0x26, 1, T.float_, V.serverOnly),
    F(O.corpse, "CORPSE_FIELD_POS_Z", 0x27, 1, T.float_, V.serverOnly),
    ];
}();

/// The 2.4.3 client's field table (build 8606): CMaNGOS-tbc's `g_updateFieldsData`, row for row (but the damage done
/// percent, a float, as in 1.12's).
immutable UpdateField[] tbcUpdateFields = () {
    alias F = UpdateField, O = TypeMask, T = FieldType, V = Visibility;
    return [
    F(O.object, "OBJECT_FIELD_GUID", 0x0, 2, T.guid, V.public_),
    F(O.object, "OBJECT_FIELD_TYPE", 0x2, 1, T.int_, V.public_),
    F(O.object, "OBJECT_FIELD_ENTRY", 0x3, 1, T.int_, V.public_),
    F(O.object, "OBJECT_FIELD_SCALE_X", 0x4, 1, T.float_, V.public_),
    F(O.object, "OBJECT_FIELD_PADDING", 0x5, 1, T.int_, V.none),
    F(O.object, "OBJECT_END", 0x6, 0, T.none, V.none),
    F(O.container, "CONTAINER_FIELD_NUM_SLOTS", 0x3C, 1, T.int_, V.public_),
    F(O.container, "CONTAINER_ALIGN_PAD", 0x3D, 1, T.bytes, V.none),
    F(O.container, "CONTAINER_FIELD_SLOT_1", 0x3E, 72, T.guid, V.public_),
    F(O.container, "CONTAINER_END", 0x86, 0, T.none, V.none),
    F(O.item, "ITEM_FIELD_OWNER", 0x6, 2, T.guid, V.public_),
    F(O.item, "ITEM_FIELD_CONTAINED", 0x8, 2, T.guid, V.public_),
    F(O.item, "ITEM_FIELD_CREATOR", 0xA, 2, T.guid, V.public_),
    F(O.item, "ITEM_FIELD_GIFTCREATOR", 0xC, 2, T.guid, V.public_),
    F(O.item, "ITEM_FIELD_STACK_COUNT", 0xE, 1, T.int_, V.ownerOnly | V.unk2),
    F(O.item, "ITEM_FIELD_DURATION", 0xF, 1, T.int_, V.ownerOnly | V.unk2),
    F(O.item, "ITEM_FIELD_SPELL_CHARGES", 0x10, 5, T.int_, V.ownerOnly | V.unk2),
    F(O.item, "ITEM_FIELD_FLAGS", 0x15, 1, T.int_, V.public_),
    F(O.item, "ITEM_FIELD_ENCHANTMENT", 0x16, 33, T.int_, V.public_),
    F(O.item, "ITEM_FIELD_PROPERTY_SEED", 0x37, 1, T.int_, V.public_),
    F(O.item, "ITEM_FIELD_RANDOM_PROPERTIES_ID", 0x38, 1, T.int_, V.public_),
    F(O.item, "ITEM_FIELD_ITEM_TEXT_ID", 0x39, 1, T.int_, V.ownerOnly),
    F(O.item, "ITEM_FIELD_DURABILITY", 0x3A, 1, T.int_, V.ownerOnly | V.unk2),
    F(O.item, "ITEM_FIELD_MAXDURABILITY", 0x3B, 1, T.int_, V.ownerOnly | V.unk2),
    F(O.item, "ITEM_END", 0x3C, 0, T.none, V.none),
    F(O.unit, "UNIT_FIELD_CHARM", 0x6, 2, T.guid, V.public_),
    F(O.unit, "UNIT_FIELD_SUMMON", 0x8, 2, T.guid, V.public_),
    F(O.unit, "UNIT_FIELD_CHARMEDBY", 0xA, 2, T.guid, V.public_),
    F(O.unit, "UNIT_FIELD_SUMMONEDBY", 0xC, 2, T.guid, V.public_),
    F(O.unit, "UNIT_FIELD_CREATEDBY", 0xE, 2, T.guid, V.public_),
    F(O.unit, "UNIT_FIELD_TARGET", 0x10, 2, T.guid, V.public_),
    F(O.unit, "UNIT_FIELD_PERSUADED", 0x12, 2, T.guid, V.public_),
    F(O.unit, "UNIT_FIELD_CHANNEL_OBJECT", 0x14, 2, T.guid, V.public_),
    F(O.unit, "UNIT_FIELD_HEALTH", 0x16, 1, T.int_, V.dynamic),
    F(O.unit, "UNIT_FIELD_POWER1", 0x17, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_POWER2", 0x18, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_POWER3", 0x19, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_POWER4", 0x1A, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_POWER5", 0x1B, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_MAXHEALTH", 0x1C, 1, T.int_, V.dynamic),
    F(O.unit, "UNIT_FIELD_MAXPOWER1", 0x1D, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_MAXPOWER2", 0x1E, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_MAXPOWER3", 0x1F, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_MAXPOWER4", 0x20, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_MAXPOWER5", 0x21, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_LEVEL", 0x22, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_FACTIONTEMPLATE", 0x23, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_BYTES_0", 0x24, 1, T.bytes, V.public_),
    F(O.unit, "UNIT_VIRTUAL_ITEM_SLOT_DISPLAY", 0x25, 3, T.int_, V.public_),
    F(O.unit, "UNIT_VIRTUAL_ITEM_INFO", 0x28, 6, T.bytes, V.public_),
    F(O.unit, "UNIT_FIELD_FLAGS", 0x2E, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_FLAGS_2", 0x2F, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_AURA", 0x30, 56, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_AURAFLAGS", 0x68, 14, T.bytes, V.public_),
    F(O.unit, "UNIT_FIELD_AURALEVELS", 0x76, 14, T.bytes, V.public_),
    F(O.unit, "UNIT_FIELD_AURAAPPLICATIONS", 0x84, 14, T.bytes, V.public_),
    F(O.unit, "UNIT_FIELD_AURASTATE", 0x92, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_BASEATTACKTIME", 0x93, 2, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_RANGEDATTACKTIME", 0x95, 1, T.int_, V.private_),
    F(O.unit, "UNIT_FIELD_BOUNDINGRADIUS", 0x96, 1, T.float_, V.public_),
    F(O.unit, "UNIT_FIELD_COMBATREACH", 0x97, 1, T.float_, V.public_),
    F(O.unit, "UNIT_FIELD_DISPLAYID", 0x98, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_NATIVEDISPLAYID", 0x99, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_MOUNTDISPLAYID", 0x9A, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_MINDAMAGE", 0x9B, 1, T.float_, V.private_ | V.ownerOnly | V.specialInfo),
    F(O.unit, "UNIT_FIELD_MAXDAMAGE", 0x9C, 1, T.float_, V.private_ | V.ownerOnly | V.specialInfo),
    F(O.unit, "UNIT_FIELD_MINOFFHANDDAMAGE", 0x9D, 1, T.float_, V.private_ | V.ownerOnly | V.specialInfo),
    F(O.unit, "UNIT_FIELD_MAXOFFHANDDAMAGE", 0x9E, 1, T.float_, V.private_ | V.ownerOnly | V.specialInfo),
    F(O.unit, "UNIT_FIELD_BYTES_1", 0x9F, 1, T.bytes, V.public_),
    F(O.unit, "UNIT_FIELD_PETNUMBER", 0xA0, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_PET_NAME_TIMESTAMP", 0xA1, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_PETEXPERIENCE", 0xA2, 1, T.int_, V.ownerOnly),
    F(O.unit, "UNIT_FIELD_PETNEXTLEVELEXP", 0xA3, 1, T.int_, V.ownerOnly),
    F(O.unit, "UNIT_DYNAMIC_FLAGS", 0xA4, 1, T.int_, V.dynamic),
    F(O.unit, "UNIT_CHANNEL_SPELL", 0xA5, 1, T.int_, V.public_),
    F(O.unit, "UNIT_MOD_CAST_SPEED", 0xA6, 1, T.float_, V.public_),
    F(O.unit, "UNIT_CREATED_BY_SPELL", 0xA7, 1, T.int_, V.public_),
    F(O.unit, "UNIT_NPC_FLAGS", 0xA8, 1, T.int_, V.dynamic),
    F(O.unit, "UNIT_NPC_EMOTESTATE", 0xA9, 1, T.int_, V.public_),
    F(O.unit, "UNIT_TRAINING_POINTS", 0xAA, 1, T.twoShort, V.ownerOnly),
    F(O.unit, "UNIT_FIELD_STAT0", 0xAB, 1, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_STAT1", 0xAC, 1, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_STAT2", 0xAD, 1, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_STAT3", 0xAE, 1, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_STAT4", 0xAF, 1, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_POSSTAT0", 0xB0, 1, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_POSSTAT1", 0xB1, 1, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_POSSTAT2", 0xB2, 1, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_POSSTAT3", 0xB3, 1, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_POSSTAT4", 0xB4, 1, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_NEGSTAT0", 0xB5, 1, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_NEGSTAT1", 0xB6, 1, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_NEGSTAT2", 0xB7, 1, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_NEGSTAT3", 0xB8, 1, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_NEGSTAT4", 0xB9, 1, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_RESISTANCES", 0xBA, 7, T.int_, V.private_ | V.ownerOnly | V.specialInfo),
    F(O.unit, "UNIT_FIELD_RESISTANCEBUFFMODSPOSITIVE", 0xC1, 7, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_RESISTANCEBUFFMODSNEGATIVE", 0xC8, 7, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_BASE_MANA", 0xCF, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_BASE_HEALTH", 0xD0, 1, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_BYTES_2", 0xD1, 1, T.bytes, V.public_),
    F(O.unit, "UNIT_FIELD_ATTACK_POWER", 0xD2, 1, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_ATTACK_POWER_MODS", 0xD3, 1, T.twoShort, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_ATTACK_POWER_MULTIPLIER", 0xD4, 1, T.float_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_RANGED_ATTACK_POWER", 0xD5, 1, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_RANGED_ATTACK_POWER_MODS", 0xD6, 1, T.twoShort, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_RANGED_ATTACK_POWER_MULTIPLIER", 0xD7, 1, T.float_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_MINRANGEDDAMAGE", 0xD8, 1, T.float_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_MAXRANGEDDAMAGE", 0xD9, 1, T.float_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_POWER_COST_MODIFIER", 0xDA, 7, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_POWER_COST_MULTIPLIER", 0xE1, 7, T.float_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_MAXHEALTHMODIFIER", 0xE8, 1, T.float_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_PADDING", 0xE9, 1, T.int_, V.none),
    F(O.unit, "UNIT_END", 0xEA, 0, T.none, V.none),
    F(O.player, "PLAYER_DUEL_ARBITER", 0xEA, 2, T.guid, V.public_),
    F(O.player, "PLAYER_FLAGS", 0xEC, 1, T.int_, V.public_),
    F(O.player, "PLAYER_GUILDID", 0xED, 1, T.int_, V.public_),
    F(O.player, "PLAYER_GUILDRANK", 0xEE, 1, T.int_, V.public_),
    F(O.player, "PLAYER_BYTES", 0xEF, 1, T.bytes, V.public_),
    F(O.player, "PLAYER_BYTES_2", 0xF0, 1, T.bytes, V.public_),
    F(O.player, "PLAYER_BYTES_3", 0xF1, 1, T.bytes, V.public_),
    F(O.player, "PLAYER_DUEL_TEAM", 0xF2, 1, T.int_, V.public_),
    F(O.player, "PLAYER_GUILD_TIMESTAMP", 0xF3, 1, T.int_, V.public_),
    F(O.player, "PLAYER_QUEST_LOG_1_1", 0xF4, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_1_2", 0xF5, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_1_3", 0xF6, 1, T.bytes, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_1_4", 0xF7, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_2_1", 0xF8, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_2_2", 0xF9, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_2_3", 0xFA, 1, T.bytes, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_2_4", 0xFB, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_3_1", 0xFC, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_3_2", 0xFD, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_3_3", 0xFE, 1, T.bytes, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_3_4", 0xFF, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_4_1", 0x100, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_4_2", 0x101, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_4_3", 0x102, 1, T.bytes, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_4_4", 0x103, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_5_1", 0x104, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_5_2", 0x105, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_5_3", 0x106, 1, T.bytes, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_5_4", 0x107, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_6_1", 0x108, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_6_2", 0x109, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_6_3", 0x10A, 1, T.bytes, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_6_4", 0x10B, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_7_1", 0x10C, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_7_2", 0x10D, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_7_3", 0x10E, 1, T.bytes, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_7_4", 0x10F, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_8_1", 0x110, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_8_2", 0x111, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_8_3", 0x112, 1, T.bytes, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_8_4", 0x113, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_9_1", 0x114, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_9_2", 0x115, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_9_3", 0x116, 1, T.bytes, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_9_4", 0x117, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_10_1", 0x118, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_10_2", 0x119, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_10_3", 0x11A, 1, T.bytes, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_10_4", 0x11B, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_11_1", 0x11C, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_11_2", 0x11D, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_11_3", 0x11E, 1, T.bytes, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_11_4", 0x11F, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_12_1", 0x120, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_12_2", 0x121, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_12_3", 0x122, 1, T.bytes, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_12_4", 0x123, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_13_1", 0x124, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_13_2", 0x125, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_13_3", 0x126, 1, T.bytes, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_13_4", 0x127, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_14_1", 0x128, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_14_2", 0x129, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_14_3", 0x12A, 1, T.bytes, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_14_4", 0x12B, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_15_1", 0x12C, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_15_2", 0x12D, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_15_3", 0x12E, 1, T.bytes, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_15_4", 0x12F, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_16_1", 0x130, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_16_2", 0x131, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_16_3", 0x132, 1, T.bytes, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_16_4", 0x133, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_17_1", 0x134, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_17_2", 0x135, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_17_3", 0x136, 1, T.bytes, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_17_4", 0x137, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_18_1", 0x138, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_18_2", 0x139, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_18_3", 0x13A, 1, T.bytes, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_18_4", 0x13B, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_19_1", 0x13C, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_19_2", 0x13D, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_19_3", 0x13E, 1, T.bytes, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_19_4", 0x13F, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_20_1", 0x140, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_20_2", 0x141, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_20_3", 0x142, 1, T.bytes, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_20_4", 0x143, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_21_1", 0x144, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_21_2", 0x145, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_21_3", 0x146, 1, T.bytes, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_21_4", 0x147, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_22_1", 0x148, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_22_2", 0x149, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_22_3", 0x14A, 1, T.bytes, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_22_4", 0x14B, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_23_1", 0x14C, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_23_2", 0x14D, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_23_3", 0x14E, 1, T.bytes, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_23_4", 0x14F, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_24_1", 0x150, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_24_2", 0x151, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_24_3", 0x152, 1, T.bytes, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_24_4", 0x153, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_25_1", 0x154, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_25_2", 0x155, 1, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_25_3", 0x156, 1, T.bytes, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_25_4", 0x157, 1, T.int_, V.private_),
    F(O.player, "PLAYER_VISIBLE_ITEM_1_CREATOR", 0x158, 2, T.guid, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_1_0", 0x15A, 12, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_1_PROPERTIES", 0x166, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_1_PAD", 0x167, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_2_CREATOR", 0x168, 2, T.guid, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_2_0", 0x16A, 12, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_2_PROPERTIES", 0x176, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_2_PAD", 0x177, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_3_CREATOR", 0x178, 2, T.guid, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_3_0", 0x17A, 12, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_3_PROPERTIES", 0x186, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_3_PAD", 0x187, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_4_CREATOR", 0x188, 2, T.guid, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_4_0", 0x18A, 12, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_4_PROPERTIES", 0x196, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_4_PAD", 0x197, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_5_CREATOR", 0x198, 2, T.guid, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_5_0", 0x19A, 12, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_5_PROPERTIES", 0x1A6, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_5_PAD", 0x1A7, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_6_CREATOR", 0x1A8, 2, T.guid, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_6_0", 0x1AA, 12, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_6_PROPERTIES", 0x1B6, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_6_PAD", 0x1B7, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_7_CREATOR", 0x1B8, 2, T.guid, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_7_0", 0x1BA, 12, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_7_PROPERTIES", 0x1C6, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_7_PAD", 0x1C7, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_8_CREATOR", 0x1C8, 2, T.guid, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_8_0", 0x1CA, 12, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_8_PROPERTIES", 0x1D6, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_8_PAD", 0x1D7, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_9_CREATOR", 0x1D8, 2, T.guid, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_9_0", 0x1DA, 12, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_9_PROPERTIES", 0x1E6, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_9_PAD", 0x1E7, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_10_CREATOR", 0x1E8, 2, T.guid, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_10_0", 0x1EA, 12, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_10_PROPERTIES", 0x1F6, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_10_PAD", 0x1F7, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_11_CREATOR", 0x1F8, 2, T.guid, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_11_0", 0x1FA, 12, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_11_PROPERTIES", 0x206, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_11_PAD", 0x207, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_12_CREATOR", 0x208, 2, T.guid, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_12_0", 0x20A, 12, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_12_PROPERTIES", 0x216, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_12_PAD", 0x217, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_13_CREATOR", 0x218, 2, T.guid, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_13_0", 0x21A, 12, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_13_PROPERTIES", 0x226, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_13_PAD", 0x227, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_14_CREATOR", 0x228, 2, T.guid, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_14_0", 0x22A, 12, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_14_PROPERTIES", 0x236, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_14_PAD", 0x237, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_15_CREATOR", 0x238, 2, T.guid, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_15_0", 0x23A, 12, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_15_PROPERTIES", 0x246, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_15_PAD", 0x247, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_16_CREATOR", 0x248, 2, T.guid, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_16_0", 0x24A, 12, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_16_PROPERTIES", 0x256, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_16_PAD", 0x257, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_17_CREATOR", 0x258, 2, T.guid, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_17_0", 0x25A, 12, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_17_PROPERTIES", 0x266, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_17_PAD", 0x267, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_18_CREATOR", 0x268, 2, T.guid, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_18_0", 0x26A, 12, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_18_PROPERTIES", 0x276, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_18_PAD", 0x277, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_19_CREATOR", 0x278, 2, T.guid, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_19_0", 0x27A, 12, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_19_PROPERTIES", 0x286, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_19_PAD", 0x287, 1, T.int_, V.public_),
    F(O.player, "PLAYER_CHOSEN_TITLE", 0x288, 1, T.int_, V.public_),
    F(O.player, "PLAYER_FIELD_PAD_0", 0x289, 1, T.int_, V.none),
    F(O.player, "PLAYER_FIELD_INV_SLOT_HEAD", 0x28A, 46, T.guid, V.private_),
    F(O.player, "PLAYER_FIELD_PACK_SLOT_1", 0x2B8, 32, T.guid, V.private_),
    F(O.player, "PLAYER_FIELD_BANK_SLOT_1", 0x2D8, 56, T.guid, V.private_),
    F(O.player, "PLAYER_FIELD_BANKBAG_SLOT_1", 0x310, 14, T.guid, V.private_),
    F(O.player, "PLAYER_FIELD_VENDORBUYBACK_SLOT_1", 0x31E, 24, T.guid, V.private_),
    F(O.player, "PLAYER_FIELD_KEYRING_SLOT_1", 0x336, 64, T.guid, V.private_),
    F(O.player, "PLAYER_FIELD_VANITYPET_SLOT_1", 0x376, 36, T.guid, V.private_),
    F(O.player, "PLAYER_FARSIGHT", 0x39A, 2, T.guid, V.private_),
    F(O.player, "PLAYER__FIELD_KNOWN_TITLES", 0x39C, 2, T.guid, V.private_),
    F(O.player, "PLAYER_XP", 0x39E, 1, T.int_, V.private_),
    F(O.player, "PLAYER_NEXT_LEVEL_XP", 0x39F, 1, T.int_, V.private_),
    F(O.player, "PLAYER_SKILL_INFO_1_1", 0x3A0, 384, T.twoShort, V.private_),
    F(O.player, "PLAYER_CHARACTER_POINTS1", 0x520, 1, T.int_, V.private_),
    F(O.player, "PLAYER_CHARACTER_POINTS2", 0x521, 1, T.int_, V.private_),
    F(O.player, "PLAYER_TRACK_CREATURES", 0x522, 1, T.int_, V.private_),
    F(O.player, "PLAYER_TRACK_RESOURCES", 0x523, 1, T.int_, V.private_),
    F(O.player, "PLAYER_BLOCK_PERCENTAGE", 0x524, 1, T.float_, V.private_),
    F(O.player, "PLAYER_DODGE_PERCENTAGE", 0x525, 1, T.float_, V.private_),
    F(O.player, "PLAYER_PARRY_PERCENTAGE", 0x526, 1, T.float_, V.private_),
    F(O.player, "PLAYER_EXPERTISE", 0x527, 1, T.int_, V.private_),
    F(O.player, "PLAYER_OFFHAND_EXPERTISE", 0x528, 1, T.int_, V.private_),
    F(O.player, "PLAYER_CRIT_PERCENTAGE", 0x529, 1, T.float_, V.private_),
    F(O.player, "PLAYER_RANGED_CRIT_PERCENTAGE", 0x52A, 1, T.float_, V.private_),
    F(O.player, "PLAYER_OFFHAND_CRIT_PERCENTAGE", 0x52B, 1, T.float_, V.private_),
    F(O.player, "PLAYER_SPELL_CRIT_PERCENTAGE1", 0x52C, 7, T.float_, V.private_),
    F(O.player, "PLAYER_SHIELD_BLOCK", 0x533, 1, T.int_, V.private_),
    F(O.player, "PLAYER_EXPLORED_ZONES_1", 0x534, 128, T.bytes, V.private_),
    F(O.player, "PLAYER_REST_STATE_EXPERIENCE", 0x5B4, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_COINAGE", 0x5B5, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_MOD_DAMAGE_DONE_POS", 0x5B6, 7, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_MOD_DAMAGE_DONE_NEG", 0x5BD, 7, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_MOD_DAMAGE_DONE_PCT", 0x5C4, 7, T.float_, V.private_), // (a float: see above)
    F(O.player, "PLAYER_FIELD_MOD_HEALING_DONE_POS", 0x5CB, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_MOD_TARGET_RESISTANCE", 0x5CC, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_MOD_TARGET_PHYSICAL_RESISTANCE", 0x5CD, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_BYTES", 0x5CE, 1, T.bytes, V.private_),
    F(O.player, "PLAYER_AMMO_ID", 0x5CF, 1, T.int_, V.private_),
    F(O.player, "PLAYER_SELF_RES_SPELL", 0x5D0, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_PVP_MEDALS", 0x5D1, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_BUYBACK_PRICE_1", 0x5D2, 12, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_BUYBACK_TIMESTAMP_1", 0x5DE, 12, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_KILLS", 0x5EA, 1, T.twoShort, V.private_),
    F(O.player, "PLAYER_FIELD_TODAY_CONTRIBUTION", 0x5EB, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_YESTERDAY_CONTRIBUTION", 0x5EC, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_LIFETIME_HONORABLE_KILLS", 0x5ED, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_BYTES2", 0x5EE, 1, T.bytes, V.private_),
    F(O.player, "PLAYER_FIELD_WATCHED_FACTION_INDEX", 0x5EF, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_COMBAT_RATING_1", 0x5F0, 24, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_ARENA_TEAM_INFO_1_1", 0x608, 18, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_HONOR_CURRENCY", 0x61A, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_ARENA_CURRENCY", 0x61B, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_MOD_MANA_REGEN", 0x61C, 1, T.float_, V.private_),
    F(O.player, "PLAYER_FIELD_MOD_MANA_REGEN_INTERRUPT", 0x61D, 1, T.float_, V.private_),
    F(O.player, "PLAYER_FIELD_MAX_LEVEL", 0x61E, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_DAILY_QUESTS_1", 0x61F, 25, T.int_, V.private_),
    F(O.player, "PLAYER_END", 0x638, 0, T.none, V.none),
    F(O.gameObject, "OBJECT_FIELD_CREATED_BY", 0x6, 2, T.guid, V.public_),
    F(O.gameObject, "GAMEOBJECT_DISPLAYID", 0x8, 1, T.int_, V.public_),
    F(O.gameObject, "GAMEOBJECT_FLAGS", 0x9, 1, T.int_, V.public_),
    F(O.gameObject, "GAMEOBJECT_ROTATION", 0xA, 4, T.float_, V.public_),
    F(O.gameObject, "GAMEOBJECT_STATE", 0xE, 1, T.int_, V.public_),
    F(O.gameObject, "GAMEOBJECT_POS_X", 0xF, 1, T.float_, V.public_),
    F(O.gameObject, "GAMEOBJECT_POS_Y", 0x10, 1, T.float_, V.public_),
    F(O.gameObject, "GAMEOBJECT_POS_Z", 0x11, 1, T.float_, V.public_),
    F(O.gameObject, "GAMEOBJECT_FACING", 0x12, 1, T.float_, V.public_),
    F(O.gameObject, "GAMEOBJECT_DYN_FLAGS", 0x13, 1, T.int_, V.dynamic),
    F(O.gameObject, "GAMEOBJECT_FACTION", 0x14, 1, T.int_, V.public_),
    F(O.gameObject, "GAMEOBJECT_TYPE_ID", 0x15, 1, T.int_, V.public_),
    F(O.gameObject, "GAMEOBJECT_LEVEL", 0x16, 1, T.int_, V.public_),
    F(O.gameObject, "GAMEOBJECT_ARTKIT", 0x17, 1, T.int_, V.public_),
    F(O.gameObject, "GAMEOBJECT_ANIMPROGRESS", 0x18, 1, T.int_, V.dynamic),
    F(O.gameObject, "GAMEOBJECT_PADDING", 0x19, 1, T.int_, V.none),
    F(O.gameObject, "GAMEOBJECT_END", 0x1A, 0, T.none, V.none),
    F(O.dynamicObject, "DYNAMICOBJECT_CASTER", 0x6, 2, T.guid, V.public_),
    F(O.dynamicObject, "DYNAMICOBJECT_BYTES", 0x8, 1, T.bytes, V.public_),
    F(O.dynamicObject, "DYNAMICOBJECT_SPELLID", 0x9, 1, T.int_, V.public_),
    F(O.dynamicObject, "DYNAMICOBJECT_RADIUS", 0xA, 1, T.float_, V.public_),
    F(O.dynamicObject, "DYNAMICOBJECT_POS_X", 0xB, 1, T.float_, V.public_),
    F(O.dynamicObject, "DYNAMICOBJECT_POS_Y", 0xC, 1, T.float_, V.public_),
    F(O.dynamicObject, "DYNAMICOBJECT_POS_Z", 0xD, 1, T.float_, V.public_),
    F(O.dynamicObject, "DYNAMICOBJECT_FACING", 0xE, 1, T.float_, V.public_),
    F(O.dynamicObject, "DYNAMICOBJECT_CASTTIME", 0xF, 1, T.int_, V.public_),
    F(O.dynamicObject, "DYNAMICOBJECT_END", 0x10, 0, T.none, V.none),
    F(O.corpse, "CORPSE_FIELD_OWNER", 0x6, 2, T.guid, V.public_),
    F(O.corpse, "CORPSE_FIELD_PARTY", 0x8, 2, T.guid, V.public_),
    F(O.corpse, "CORPSE_FIELD_FACING", 0xA, 1, T.float_, V.public_),
    F(O.corpse, "CORPSE_FIELD_POS_X", 0xB, 1, T.float_, V.public_),
    F(O.corpse, "CORPSE_FIELD_POS_Y", 0xC, 1, T.float_, V.public_),
    F(O.corpse, "CORPSE_FIELD_POS_Z", 0xD, 1, T.float_, V.public_),
    F(O.corpse, "CORPSE_FIELD_DISPLAY_ID", 0xE, 1, T.int_, V.public_),
    F(O.corpse, "CORPSE_FIELD_ITEM", 0xF, 19, T.int_, V.public_),
    F(O.corpse, "CORPSE_FIELD_BYTES_1", 0x22, 1, T.bytes, V.public_),
    F(O.corpse, "CORPSE_FIELD_BYTES_2", 0x23, 1, T.bytes, V.public_),
    F(O.corpse, "CORPSE_FIELD_GUILD", 0x24, 1, T.int_, V.public_),
    F(O.corpse, "CORPSE_FIELD_FLAGS", 0x25, 1, T.int_, V.public_),
    F(O.corpse, "CORPSE_FIELD_DYNAMIC_FLAGS", 0x26, 1, T.int_, V.dynamic),
    F(O.corpse, "CORPSE_FIELD_PAD", 0x27, 1, T.int_, V.none),
    F(O.corpse, "CORPSE_END", 0x28, 0, T.none, V.none),
    ];
}();

/// The 1.12.1 client's field table (build 5875).
immutable UpdateField[] classicUpdateFields = () {
    alias F = UpdateField, O = TypeMask, T = FieldType, V = Visibility;
    return [
    F(O.object, "OBJECT_FIELD_GUID", 0x0, 2, T.guid, V.public_),
    F(O.object, "OBJECT_FIELD_TYPE", 0x2, 1, T.int_, V.public_),
    F(O.object, "OBJECT_FIELD_ENTRY", 0x3, 1, T.int_, V.public_),
    F(O.object, "OBJECT_FIELD_SCALE_X", 0x4, 1, T.float_, V.public_),
    F(O.object, "OBJECT_FIELD_PADDING", 0x5, 1, T.int_, V.none),
    F(O.object, "OBJECT_END", 0x6, 0, T.none, V.none),
    F(O.item, "ITEM_FIELD_OWNER", 0x6, 2, T.guid, V.public_),
    F(O.item, "ITEM_FIELD_CONTAINED", 0x8, 2, T.guid, V.public_),
    F(O.item, "ITEM_FIELD_CREATOR", 0xA, 2, T.guid, V.public_),
    F(O.item, "ITEM_FIELD_GIFTCREATOR", 0xC, 2, T.guid, V.public_),
    F(O.item, "ITEM_FIELD_STACK_COUNT", 0xE, 1, T.int_, V.ownerOnly | V.unk2),
    F(O.item, "ITEM_FIELD_DURATION", 0xF, 1, T.int_, V.ownerOnly | V.unk2),
    F(O.item, "ITEM_FIELD_SPELL_CHARGES", 0x10, 5, T.int_, V.ownerOnly | V.unk2),
    F(O.item, "ITEM_FIELD_FLAGS", 0x15, 1, T.int_, V.public_),
    F(O.item, "ITEM_FIELD_ENCHANTMENT", 0x16, 21, T.int_, V.public_),
    F(O.item, "ITEM_FIELD_PROPERTY_SEED", 0x2B, 1, T.int_, V.public_),
    F(O.item, "ITEM_FIELD_RANDOM_PROPERTIES_ID", 0x2C, 1, T.int_, V.public_),
    F(O.item, "ITEM_FIELD_ITEM_TEXT_ID", 0x2D, 1, T.int_, V.ownerOnly),
    F(O.item, "ITEM_FIELD_DURABILITY", 0x2E, 1, T.int_, V.ownerOnly | V.unk2),
    F(O.item, "ITEM_FIELD_MAXDURABILITY", 0x2F, 1, T.int_, V.ownerOnly | V.unk2),
    F(O.item, "ITEM_END", 0x30, 0, T.none, V.none),
    F(O.container, "CONTAINER_FIELD_NUM_SLOTS", 0x30, 1, T.int_, V.public_),
    F(O.container, "CONTAINER_ALIGN_PAD", 0x31, 1, T.bytes, V.none),
    F(O.container, "CONTAINER_FIELD_SLOT_1", 0x32, 72, T.guid, V.public_),
    F(O.container, "CONTAINER_END", 0x7A, 0, T.none, V.none),
    F(O.unit, "UNIT_FIELD_CHARM", 0x6, 2, T.guid, V.public_),
    F(O.unit, "UNIT_FIELD_SUMMON", 0x8, 2, T.guid, V.public_),
    F(O.unit, "UNIT_FIELD_CHARMEDBY", 0xA, 2, T.guid, V.public_),
    F(O.unit, "UNIT_FIELD_SUMMONEDBY", 0xC, 2, T.guid, V.public_),
    F(O.unit, "UNIT_FIELD_CREATEDBY", 0xE, 2, T.guid, V.public_),
    F(O.unit, "UNIT_FIELD_TARGET", 0x10, 2, T.guid, V.public_),
    F(O.unit, "UNIT_FIELD_PERSUADED", 0x12, 2, T.guid, V.public_),
    F(O.unit, "UNIT_FIELD_CHANNEL_OBJECT", 0x14, 2, T.guid, V.public_),
    F(O.unit, "UNIT_FIELD_HEALTH", 0x16, 1, T.int_, V.dynamic),
    F(O.unit, "UNIT_FIELD_POWER1", 0x17, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_POWER2", 0x18, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_POWER3", 0x19, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_POWER4", 0x1A, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_POWER5", 0x1B, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_MAXHEALTH", 0x1C, 1, T.int_, V.dynamic),
    F(O.unit, "UNIT_FIELD_MAXPOWER1", 0x1D, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_MAXPOWER2", 0x1E, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_MAXPOWER3", 0x1F, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_MAXPOWER4", 0x20, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_MAXPOWER5", 0x21, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_LEVEL", 0x22, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_FACTIONTEMPLATE", 0x23, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_BYTES_0", 0x24, 1, T.bytes, V.public_),
    F(O.unit, "UNIT_VIRTUAL_ITEM_SLOT_DISPLAY", 0x25, 3, T.int_, V.public_),
    F(O.unit, "UNIT_VIRTUAL_ITEM_INFO", 0x28, 6, T.bytes, V.public_),
    F(O.unit, "UNIT_FIELD_FLAGS", 0x2E, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_AURA", 0x2F, 48, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_AURAFLAGS", 0x5F, 6, T.bytes, V.public_),
    F(O.unit, "UNIT_FIELD_AURALEVELS", 0x65, 12, T.bytes, V.public_),
    F(O.unit, "UNIT_FIELD_AURAAPPLICATIONS", 0x71, 12, T.bytes, V.public_),
    F(O.unit, "UNIT_FIELD_AURASTATE", 0x7D, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_BASEATTACKTIME", 0x7E, 2, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_RANGEDATTACKTIME", 0x80, 1, T.int_, V.private_),
    F(O.unit, "UNIT_FIELD_BOUNDINGRADIUS", 0x81, 1, T.float_, V.public_),
    F(O.unit, "UNIT_FIELD_COMBATREACH", 0x82, 1, T.float_, V.public_),
    F(O.unit, "UNIT_FIELD_DISPLAYID", 0x83, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_NATIVEDISPLAYID", 0x84, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_MOUNTDISPLAYID", 0x85, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_MINDAMAGE", 0x86, 1, T.float_, V.private_ | V.ownerOnly | V.specialInfo),
    F(O.unit, "UNIT_FIELD_MAXDAMAGE", 0x87, 1, T.float_, V.private_ | V.ownerOnly | V.specialInfo),
    F(O.unit, "UNIT_FIELD_MINOFFHANDDAMAGE", 0x88, 1, T.float_, V.private_ | V.ownerOnly | V.specialInfo),
    F(O.unit, "UNIT_FIELD_MAXOFFHANDDAMAGE", 0x89, 1, T.float_, V.private_ | V.ownerOnly | V.specialInfo),
    F(O.unit, "UNIT_FIELD_BYTES_1", 0x8A, 1, T.bytes, V.public_),
    F(O.unit, "UNIT_FIELD_PETNUMBER", 0x8B, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_PET_NAME_TIMESTAMP", 0x8C, 1, T.int_, V.public_),
    F(O.unit, "UNIT_FIELD_PETEXPERIENCE", 0x8D, 1, T.int_, V.ownerOnly),
    F(O.unit, "UNIT_FIELD_PETNEXTLEVELEXP", 0x8E, 1, T.int_, V.ownerOnly),
    F(O.unit, "UNIT_DYNAMIC_FLAGS", 0x8F, 1, T.int_, V.dynamic),
    F(O.unit, "UNIT_CHANNEL_SPELL", 0x90, 1, T.int_, V.public_),
    F(O.unit, "UNIT_MOD_CAST_SPEED", 0x91, 1, T.float_, V.public_),
    F(O.unit, "UNIT_CREATED_BY_SPELL", 0x92, 1, T.int_, V.public_),
    F(O.unit, "UNIT_NPC_FLAGS", 0x93, 1, T.int_, V.public_),
    F(O.unit, "UNIT_NPC_EMOTESTATE", 0x94, 1, T.int_, V.public_),
    F(O.unit, "UNIT_TRAINING_POINTS", 0x95, 1, T.twoShort, V.ownerOnly),
    F(O.unit, "UNIT_FIELD_STAT0", 0x96, 1, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_STAT1", 0x97, 1, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_STAT2", 0x98, 1, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_STAT3", 0x99, 1, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_STAT4", 0x9A, 1, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_RESISTANCES", 0x9B, 7, T.int_, V.private_ | V.ownerOnly | V.specialInfo),
    F(O.unit, "UNIT_FIELD_BASE_MANA", 0xA2, 1, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_BASE_HEALTH", 0xA3, 1, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_BYTES_2", 0xA4, 1, T.bytes, V.public_),
    F(O.unit, "UNIT_FIELD_ATTACK_POWER", 0xA5, 1, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_ATTACK_POWER_MODS", 0xA6, 1, T.twoShort, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_ATTACK_POWER_MULTIPLIER", 0xA7, 1, T.float_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_RANGED_ATTACK_POWER", 0xA8, 1, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_RANGED_ATTACK_POWER_MODS", 0xA9, 1, T.twoShort, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_RANGED_ATTACK_POWER_MULTIPLIER", 0xAA, 1, T.float_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_MINRANGEDDAMAGE", 0xAB, 1, T.float_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_MAXRANGEDDAMAGE", 0xAC, 1, T.float_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_POWER_COST_MODIFIER", 0xAD, 7, T.int_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_POWER_COST_MULTIPLIER", 0xB4, 7, T.float_, V.private_ | V.ownerOnly),
    F(O.unit, "UNIT_FIELD_PADDING", 0xBB, 1, T.int_, V.none),
    F(O.unit, "UNIT_END", 0xBC, 0, T.none, V.none),
    F(O.player, "PLAYER_DUEL_ARBITER", 0xBC, 2, T.guid, V.public_),
    F(O.player, "PLAYER_FLAGS", 0xBE, 1, T.int_, V.public_),
    F(O.player, "PLAYER_GUILDID", 0xBF, 1, T.int_, V.public_),
    F(O.player, "PLAYER_GUILDRANK", 0xC0, 1, T.int_, V.public_),
    F(O.player, "PLAYER_BYTES", 0xC1, 1, T.bytes, V.public_),
    F(O.player, "PLAYER_BYTES_2", 0xC2, 1, T.bytes, V.public_),
    F(O.player, "PLAYER_BYTES_3", 0xC3, 1, T.bytes, V.public_),
    F(O.player, "PLAYER_DUEL_TEAM", 0xC4, 1, T.int_, V.public_),
    F(O.player, "PLAYER_GUILD_TIMESTAMP", 0xC5, 1, T.int_, V.public_),
    F(O.player, "PLAYER_QUEST_LOG_1_1", 0xC6, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_1_2", 0xC7, 2, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_2_1", 0xC9, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_2_2", 0xCA, 2, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_3_1", 0xCC, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_3_2", 0xCD, 2, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_4_1", 0xCF, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_4_2", 0xD0, 2, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_5_1", 0xD2, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_5_2", 0xD3, 2, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_6_1", 0xD5, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_6_2", 0xD6, 2, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_7_1", 0xD8, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_7_2", 0xD9, 2, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_8_1", 0xDB, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_8_2", 0xDC, 2, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_9_1", 0xDE, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_9_2", 0xDF, 2, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_10_1", 0xE1, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_10_2", 0xE2, 2, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_11_1", 0xE4, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_11_2", 0xE5, 2, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_12_1", 0xE7, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_12_2", 0xE8, 2, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_13_1", 0xEA, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_13_2", 0xEB, 2, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_14_1", 0xED, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_14_2", 0xEE, 2, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_15_1", 0xF0, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_15_2", 0xF1, 2, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_16_1", 0xF3, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_16_2", 0xF4, 2, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_17_1", 0xF6, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_17_2", 0xF7, 2, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_18_1", 0xF9, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_18_2", 0xFA, 2, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_19_1", 0xFC, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_19_2", 0xFD, 2, T.int_, V.private_),
    F(O.player, "PLAYER_QUEST_LOG_20_1", 0xFF, 1, T.int_, V.groupOnly),
    F(O.player, "PLAYER_QUEST_LOG_20_2", 0x100, 2, T.int_, V.private_),
    F(O.player, "PLAYER_VISIBLE_ITEM_1_CREATOR", 0x102, 2, T.guid, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_1_0", 0x104, 8, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_1_PROPERTIES", 0x10C, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_1_PAD", 0x10D, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_2_CREATOR", 0x10E, 2, T.guid, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_2_0", 0x110, 8, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_2_PROPERTIES", 0x118, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_2_PAD", 0x119, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_3_CREATOR", 0x11A, 2, T.guid, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_3_0", 0x11C, 8, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_3_PROPERTIES", 0x124, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_3_PAD", 0x125, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_4_CREATOR", 0x126, 2, T.guid, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_4_0", 0x128, 8, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_4_PROPERTIES", 0x130, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_4_PAD", 0x131, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_5_CREATOR", 0x132, 2, T.guid, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_5_0", 0x134, 8, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_5_PROPERTIES", 0x13C, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_5_PAD", 0x13D, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_6_CREATOR", 0x13E, 2, T.guid, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_6_0", 0x140, 8, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_6_PROPERTIES", 0x148, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_6_PAD", 0x149, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_7_CREATOR", 0x14A, 2, T.guid, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_7_0", 0x14C, 8, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_7_PROPERTIES", 0x154, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_7_PAD", 0x155, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_8_CREATOR", 0x156, 2, T.guid, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_8_0", 0x158, 8, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_8_PROPERTIES", 0x160, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_8_PAD", 0x161, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_9_CREATOR", 0x162, 2, T.guid, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_9_0", 0x164, 8, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_9_PROPERTIES", 0x16C, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_9_PAD", 0x16D, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_10_CREATOR", 0x16E, 2, T.guid, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_10_0", 0x170, 8, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_10_PROPERTIES", 0x178, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_10_PAD", 0x179, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_11_CREATOR", 0x17A, 2, T.guid, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_11_0", 0x17C, 8, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_11_PROPERTIES", 0x184, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_11_PAD", 0x185, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_12_CREATOR", 0x186, 2, T.guid, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_12_0", 0x188, 8, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_12_PROPERTIES", 0x190, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_12_PAD", 0x191, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_13_CREATOR", 0x192, 2, T.guid, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_13_0", 0x194, 8, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_13_PROPERTIES", 0x19C, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_13_PAD", 0x19D, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_14_CREATOR", 0x19E, 2, T.guid, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_14_0", 0x1A0, 8, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_14_PROPERTIES", 0x1A8, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_14_PAD", 0x1A9, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_15_CREATOR", 0x1AA, 2, T.guid, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_15_0", 0x1AC, 8, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_15_PROPERTIES", 0x1B4, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_15_PAD", 0x1B5, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_16_CREATOR", 0x1B6, 2, T.guid, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_16_0", 0x1B8, 8, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_16_PROPERTIES", 0x1C0, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_16_PAD", 0x1C1, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_17_CREATOR", 0x1C2, 2, T.guid, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_17_0", 0x1C4, 8, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_17_PROPERTIES", 0x1CC, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_17_PAD", 0x1CD, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_18_CREATOR", 0x1CE, 2, T.guid, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_18_0", 0x1D0, 8, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_18_PROPERTIES", 0x1D8, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_18_PAD", 0x1D9, 1, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_19_CREATOR", 0x1DA, 2, T.guid, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_19_0", 0x1DC, 8, T.int_, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_19_PROPERTIES", 0x1E4, 1, T.twoShort, V.public_),
    F(O.player, "PLAYER_VISIBLE_ITEM_19_PAD", 0x1E5, 1, T.int_, V.public_),
    F(O.player, "PLAYER_FIELD_INV_SLOT_HEAD", 0x1E6, 46, T.guid, V.private_),
    F(O.player, "PLAYER_FIELD_PACK_SLOT_1", 0x214, 32, T.guid, V.private_),
    F(O.player, "PLAYER_FIELD_BANK_SLOT_1", 0x234, 48, T.guid, V.private_),
    F(O.player, "PLAYER_FIELD_BANKBAG_SLOT_1", 0x264, 12, T.guid, V.private_),
    F(O.player, "PLAYER_FIELD_VENDORBUYBACK_SLOT_1", 0x270, 24, T.guid, V.private_),
    F(O.player, "PLAYER_FIELD_KEYRING_SLOT_1", 0x288, 64, T.guid, V.private_),
    F(O.player, "PLAYER_FARSIGHT", 0x2C8, 2, T.guid, V.private_),
    F(O.player, "PLAYER__FIELD_COMBO_TARGET", 0x2CA, 2, T.guid, V.private_),
    F(O.player, "PLAYER_XP", 0x2CC, 1, T.int_, V.private_),
    F(O.player, "PLAYER_NEXT_LEVEL_XP", 0x2CD, 1, T.int_, V.private_),
    F(O.player, "PLAYER_SKILL_INFO_1_1", 0x2CE, 384, T.twoShort, V.private_),
    F(O.player, "PLAYER_CHARACTER_POINTS1", 0x44E, 1, T.int_, V.private_),
    F(O.player, "PLAYER_CHARACTER_POINTS2", 0x44F, 1, T.int_, V.private_),
    F(O.player, "PLAYER_TRACK_CREATURES", 0x450, 1, T.int_, V.private_),
    F(O.player, "PLAYER_TRACK_RESOURCES", 0x451, 1, T.int_, V.private_),
    F(O.player, "PLAYER_BLOCK_PERCENTAGE", 0x452, 1, T.float_, V.private_),
    F(O.player, "PLAYER_DODGE_PERCENTAGE", 0x453, 1, T.float_, V.private_),
    F(O.player, "PLAYER_PARRY_PERCENTAGE", 0x454, 1, T.float_, V.private_),
    F(O.player, "PLAYER_CRIT_PERCENTAGE", 0x455, 1, T.float_, V.private_),
    F(O.player, "PLAYER_RANGED_CRIT_PERCENTAGE", 0x456, 1, T.float_, V.private_),
    F(O.player, "PLAYER_EXPLORED_ZONES_1", 0x457, 64, T.bytes, V.private_),
    F(O.player, "PLAYER_REST_STATE_EXPERIENCE", 0x497, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_COINAGE", 0x498, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_POSSTAT0", 0x499, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_POSSTAT1", 0x49A, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_POSSTAT2", 0x49B, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_POSSTAT3", 0x49C, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_POSSTAT4", 0x49D, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_NEGSTAT0", 0x49E, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_NEGSTAT1", 0x49F, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_NEGSTAT2", 0x4A0, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_NEGSTAT3", 0x4A1, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_NEGSTAT4", 0x4A2, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_RESISTANCEBUFFMODSPOSITIVE", 0x4A3, 7, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_RESISTANCEBUFFMODSNEGATIVE", 0x4AA, 7, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_MOD_DAMAGE_DONE_POS", 0x4B1, 7, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_MOD_DAMAGE_DONE_NEG", 0x4B8, 7, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_MOD_DAMAGE_DONE_PCT", 0x4BF, 7, T.float_, V.private_),
    F(O.player, "PLAYER_FIELD_BYTES", 0x4C6, 1, T.bytes, V.private_),
    F(O.player, "PLAYER_AMMO_ID", 0x4C7, 1, T.int_, V.private_),
    F(O.player, "PLAYER_SELF_RES_SPELL", 0x4C8, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_PVP_MEDALS", 0x4C9, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_BUYBACK_PRICE_1", 0x4CA, 12, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_BUYBACK_TIMESTAMP_1", 0x4D6, 12, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_SESSION_KILLS", 0x4E2, 1, T.twoShort, V.private_),
    F(O.player, "PLAYER_FIELD_YESTERDAY_KILLS", 0x4E3, 1, T.twoShort, V.private_),
    F(O.player, "PLAYER_FIELD_LAST_WEEK_KILLS", 0x4E4, 1, T.twoShort, V.private_),
    F(O.player, "PLAYER_FIELD_THIS_WEEK_KILLS", 0x4E5, 1, T.twoShort, V.private_),
    F(O.player, "PLAYER_FIELD_THIS_WEEK_CONTRIBUTION", 0x4E6, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_LIFETIME_HONORBALE_KILLS", 0x4E7, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_LIFETIME_DISHONORBALE_KILLS", 0x4E8, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_YESTERDAY_CONTRIBUTION", 0x4E9, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_LAST_WEEK_CONTRIBUTION", 0x4EA, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_LAST_WEEK_RANK", 0x4EB, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_BYTES2", 0x4EC, 1, T.bytes, V.private_),
    F(O.player, "PLAYER_FIELD_WATCHED_FACTION_INDEX", 0x4ED, 1, T.int_, V.private_),
    F(O.player, "PLAYER_FIELD_COMBAT_RATING_1", 0x4EE, 20, T.int_, V.private_),
    F(O.player, "PLAYER_END", 0x502, 0, T.none, V.none),
    F(O.gameObject, "OBJECT_FIELD_CREATED_BY", 0x6, 2, T.guid, V.public_),
    F(O.gameObject, "GAMEOBJECT_DISPLAYID", 0x8, 1, T.int_, V.public_),
    F(O.gameObject, "GAMEOBJECT_FLAGS", 0x9, 1, T.int_, V.public_),
    F(O.gameObject, "GAMEOBJECT_ROTATION", 0xA, 4, T.float_, V.public_),
    F(O.gameObject, "GAMEOBJECT_STATE", 0xE, 1, T.int_, V.public_),
    F(O.gameObject, "GAMEOBJECT_POS_X", 0xF, 1, T.float_, V.public_),
    F(O.gameObject, "GAMEOBJECT_POS_Y", 0x10, 1, T.float_, V.public_),
    F(O.gameObject, "GAMEOBJECT_POS_Z", 0x11, 1, T.float_, V.public_),
    F(O.gameObject, "GAMEOBJECT_FACING", 0x12, 1, T.float_, V.public_),
    F(O.gameObject, "GAMEOBJECT_DYN_FLAGS", 0x13, 1, T.int_, V.dynamic),
    F(O.gameObject, "GAMEOBJECT_FACTION", 0x14, 1, T.int_, V.public_),
    F(O.gameObject, "GAMEOBJECT_TYPE_ID", 0x15, 1, T.int_, V.public_),
    F(O.gameObject, "GAMEOBJECT_LEVEL", 0x16, 1, T.int_, V.public_),
    F(O.gameObject, "GAMEOBJECT_ARTKIT", 0x17, 1, T.int_, V.public_),
    F(O.gameObject, "GAMEOBJECT_ANIMPROGRESS", 0x18, 1, T.int_, V.dynamic),
    F(O.gameObject, "GAMEOBJECT_PADDING", 0x19, 1, T.int_, V.none),
    F(O.gameObject, "GAMEOBJECT_END", 0x1A, 0, T.none, V.none),
    F(O.dynamicObject, "DYNAMICOBJECT_CASTER", 0x6, 2, T.guid, V.public_),
    F(O.dynamicObject, "DYNAMICOBJECT_BYTES", 0x8, 1, T.bytes, V.public_),
    F(O.dynamicObject, "DYNAMICOBJECT_SPELLID", 0x9, 1, T.int_, V.public_),
    F(O.dynamicObject, "DYNAMICOBJECT_RADIUS", 0xA, 1, T.float_, V.public_),
    F(O.dynamicObject, "DYNAMICOBJECT_POS_X", 0xB, 1, T.float_, V.public_),
    F(O.dynamicObject, "DYNAMICOBJECT_POS_Y", 0xC, 1, T.float_, V.public_),
    F(O.dynamicObject, "DYNAMICOBJECT_POS_Z", 0xD, 1, T.float_, V.public_),
    F(O.dynamicObject, "DYNAMICOBJECT_FACING", 0xE, 1, T.float_, V.public_),
    F(O.dynamicObject, "DYNAMICOBJECT_PAD", 0xF, 1, T.bytes, V.public_),
    F(O.dynamicObject, "DYNAMICOBJECT_END", 0x10, 0, T.none, V.none),
    F(O.corpse, "CORPSE_FIELD_OWNER", 0x6, 2, T.guid, V.public_),
    F(O.corpse, "CORPSE_FIELD_FACING", 0x8, 1, T.float_, V.public_),
    F(O.corpse, "CORPSE_FIELD_POS_X", 0x9, 1, T.float_, V.public_),
    F(O.corpse, "CORPSE_FIELD_POS_Y", 0xA, 1, T.float_, V.public_),
    F(O.corpse, "CORPSE_FIELD_POS_Z", 0xB, 1, T.float_, V.public_),
    F(O.corpse, "CORPSE_FIELD_DISPLAY_ID", 0xC, 1, T.int_, V.public_),
    F(O.corpse, "CORPSE_FIELD_ITEM", 0xD, 19, T.int_, V.public_),
    F(O.corpse, "CORPSE_FIELD_BYTES_1", 0x20, 1, T.bytes, V.public_),
    F(O.corpse, "CORPSE_FIELD_BYTES_2", 0x21, 1, T.bytes, V.public_),
    F(O.corpse, "CORPSE_FIELD_GUILD", 0x22, 1, T.int_, V.public_),
    F(O.corpse, "CORPSE_FIELD_FLAGS", 0x23, 1, T.int_, V.public_),
    F(O.corpse, "CORPSE_FIELD_DYNAMIC_FLAGS", 0x24, 1, T.int_, V.dynamic),
    F(O.corpse, "CORPSE_FIELD_PAD", 0x25, 1, T.int_, V.none),
    F(O.corpse, "CORPSE_END", 0x26, 0, T.none, V.none),
    ];
}();

/**
 * A field's first slot, together with its row in `updateFields`.
 *
 * Fields of different object types share offsets (`ITEM_FIELD_SPELL_CHARGES`
 * and `UNIT_FIELD_TARGET` are both slot 16), so the offset alone does not say
 * which field is meant. The row does, and `UpdateValues.set!field` uses it
 * to look up the field's type. Everywhere else a field is just its offset:
 * `alias offset this` makes `UNIT_FIELD_STAT0 + 2` and `values[UNIT_FIELD_HEALTH]`
 * work as with plain numbers.
 */
struct UpdateFieldId
{
    ushort offset;
    ushort row;
    alias offset this;
}

// One constant per field: `enum UNIT_FIELD_HEALTH = UpdateFieldId(0x16, 54);` and so on.
mixin(() {
    import std.conv : to;

    string code;
    foreach (i, field; updateFields)
        code ~= "enum " ~ field.name ~ " = UpdateFieldId(" ~ field.offset.to!string ~ ", " ~ i.to!string ~ ");\n";
    return code;
}());

/// The type masks an object of `type` has: its own and those of its bases.
TypeMask typeMaskOf(TypeId type) pure nothrow @nogc @safe
{
    final switch (type)
    {
    case TypeId.object:
        return TypeMask.object;
    case TypeId.item:
        return TypeMask.object | TypeMask.item;
    case TypeId.container:
        return TypeMask.object | TypeMask.item | TypeMask.container;
    case TypeId.unit:
        return TypeMask.object | TypeMask.unit;
    case TypeId.player:
        return TypeMask.object | TypeMask.unit | TypeMask.player;
    case TypeId.gameObject:
        return TypeMask.object | TypeMask.gameObject;
    case TypeId.dynamicObject:
        return TypeMask.object | TypeMask.dynamicObject;
    case TypeId.corpse:
        return TypeMask.object | TypeMask.corpse;
    }
}

/// Number of slots an object of `type` has: the end of its last field.
enum ushort fieldCount(TypeId type) = () {
    ushort end;
    foreach (field; updateFields)
        if ((field.owner & typeMaskOf(type)) && field.offset + field.size > end)
            end = cast(ushort)(field.offset + field.size);
    return end;
}();

/// Number of slots the client knows of an object of `type`: the end of its last field not `Visibility.serverOnly`.
enum ushort clientFieldCount(TypeId type) = () {
    ushort end;
    foreach (field; updateFields)
        if ((field.owner & typeMaskOf(type)) && !(field.visibility & Visibility.serverOnly)
            && field.offset + field.size > end)
            end = cast(ushort)(field.offset + field.size);
    return end;
}();

/// Each slot's value type, for an object of `type` (a guid's second slot is `guid` too).
immutable FieldType[] fieldTypes(TypeId type) = () {
    auto types = new FieldType[fieldCount!type];
    foreach (field; updateFields)
        if (field.owner & typeMaskOf(type))
            types[field.offset .. field.offset + field.size] = field.type;
    return types;
}();

/// Each slot's visibility, for an object of `type`.
immutable Visibility[] fieldVisibility(TypeId type) = () {
    auto flags = new Visibility[fieldCount!type];
    foreach (field; updateFields)
        if (field.owner & typeMaskOf(type))
            flags[field.offset .. field.offset + field.size] = field.visibility;
    return flags;
}();

/// The row of the field that starts at `offset` for an object of `type`.
UpdateField fieldAt(TypeId type, ushort offset) pure nothrow @safe
{
    foreach (field; updateFields)
        if ((field.owner & typeMaskOf(type)) && field.offset == offset && field.size > 0)
            return field;
    return UpdateField.init;
}

static if (isWotlk)
{
    enum visibleItemEntry = PLAYER_VISIBLE_ITEM_1_ENTRYID;

    /// Slots per equipment entry in the `PLAYER_VISIBLE_ITEM_*` block: 3.3.5a's entry, then its enchantments.
    enum ushort visibleItemStride = PLAYER_VISIBLE_ITEM_2_ENTRYID - PLAYER_VISIBLE_ITEM_1_ENTRYID;

    /// Enchantments shown on a visible item: 3.3.5a's permanent and temporary, a 16-bit half each.
    enum visibleEnchantments = 2;
}
else
{
    enum visibleItemEntry = PLAYER_VISIBLE_ITEM_1_0;

    /// Slots per equipment entry in the `PLAYER_VISIBLE_ITEM_*` block.
    enum ushort visibleItemStride = PLAYER_VISIBLE_ITEM_2_CREATOR - PLAYER_VISIBLE_ITEM_1_CREATOR;

    /// Enchantments shown on a visible item.
    enum visibleEnchantments = PLAYER_VISIBLE_ITEM_1_PROPERTIES - PLAYER_VISIBLE_ITEM_1_0 - 1;
}

/// Skills the client has slots for.
enum maxPlayerSkills = fieldAt(TypeId.player, PLAYER_SKILL_INFO_1_1).size / 3;

/// Inventory positions of bag 0 the player's fields have a guid for: equipment to keyring (3.3.5a's currency tokens,
/// after the keyring, not among them).
static if (isWotlk)
    enum playerInventorySlots = (PLAYER_FIELD_CURRENCYTOKEN_SLOT_1 - PLAYER_FIELD_INV_SLOT_HEAD) / 2;
else
    enum playerInventorySlots = (PLAYER_FARSIGHT - PLAYER_FIELD_INV_SLOT_HEAD) / 2;

/// Slots a bag can have.
enum maxBagSize = fieldAt(TypeId.container, CONTAINER_FIELD_SLOT_1).size / 2;

// The layout, cross-checked against the client's known field counts and offsets.
static if (!isTbc)
{
    static assert(updateFields.length == 324, "CMaNGOS's g_updateFieldsData has 324 entries");
    static assert(fieldCount!(TypeId.player) == PLAYER_END && fieldCount!(TypeId.unit) == UNIT_END);
    static assert(fieldCount!(TypeId.item) == ITEM_END && fieldCount!(TypeId.container) == CONTAINER_END);
    static assert(PLAYER_END == 1282 && UNIT_END == 188 && CONTAINER_END == 122);
    static assert(ITEM_FIELD_SPELL_CHARGES.offset == UNIT_FIELD_TARGET.offset
        && ITEM_FIELD_SPELL_CHARGES.row != UNIT_FIELD_TARGET.row, "same slot, different fields");
    static assert(visibleItemStride == 12 && visibleEnchantments == 7);
    static assert(maxPlayerSkills == 128 && maxBagSize == 36);
    static assert(playerInventorySlots == 113, "INVENTORY_SLOT_BAG_0 positions 0 .. KEYRING_SLOT_END");
    static assert(PLAYER_FIELD_PACK_SLOT_1 == PLAYER_FIELD_INV_SLOT_HEAD + 2 * 23,
        "the backpack follows equipment and bags");
    static assert(fieldTypes!(TypeId.player)[UNIT_FIELD_STAT0] == FieldType.int_);
    static assert(fieldTypes!(TypeId.player)[UNIT_FIELD_MINDAMAGE] == FieldType.float_);
    static assert(fieldTypes!(TypeId.item)[ITEM_FIELD_OWNER + 1] == FieldType.guid);
    static assert(fieldVisibility!(TypeId.player)[UNIT_FIELD_HEALTH] == Visibility.dynamic, "a percentage for strangers");
    static assert(fieldVisibility!(TypeId.player)[PLAYER_FIELD_COINAGE] == Visibility.private_);
}
else static if (isWotlk)
{
    // The ends of 3.3.5a's blocks (TrinityCore 3.3.5's UpdateFields.h agrees), from the decompilation's layouts.
    static assert(fieldCount!(TypeId.player) == PLAYER_END && fieldCount!(TypeId.unit) == UNIT_END);
    static assert(fieldCount!(TypeId.item) == ITEM_END && fieldCount!(TypeId.container) == CONTAINER_END);
    static assert(PLAYER_END == 0x52E && UNIT_END == 0x94 && CONTAINER_END == 0x8A && ITEM_END == 0x40);
    static assert(GAMEOBJECT_END == 0x12 && DYNAMICOBJECT_END == 0xC && CORPSE_END == 0x24);
    static assert(visibleItemStride == 2 && maxPlayerSkills == 128 && maxBagSize == 36);
    static assert(PLAYER_FIELD_PACK_SLOT_1 == PLAYER_FIELD_INV_SLOT_HEAD + 2 * 23, "the backpack follows the bags");
}
else
{
    static assert(updateFields.length == 399, "CMaNGOS-tbc's g_updateFieldsData has 399 entries");
    static assert(fieldCount!(TypeId.player) == PLAYER_END && fieldCount!(TypeId.unit) == UNIT_END);
    static assert(fieldCount!(TypeId.item) == ITEM_END && fieldCount!(TypeId.container) == CONTAINER_END);
    static assert(PLAYER_END == 0x638 && UNIT_END == 0xEA && CONTAINER_END == 0x86 && ITEM_END == 0x3C);
}

/**
 * Where a unit's shapeshift form and its vis flags (`UNIT_VIS_FLAGS_*`: ghost, creep, untrackable) are: 1.12 keeps
 * the form in `UNIT_FIELD_BYTES_1`'s byte 2 and the vis flags in its byte 3; 2.4.3 moved the form to
 * `UNIT_FIELD_BYTES_2`'s byte 3 and the vis flags to `UNIT_FIELD_BYTES_1`'s byte 2 (CMaNGOS-tbc `Unit.h`).
 */
enum shapeshiftFormField = isTbc ? UNIT_FIELD_BYTES_2 : UNIT_FIELD_BYTES_1;
/// ditto
enum ubyte shapeshiftFormByte = byVersion!(2, 3, 3);
/// ditto
enum ubyte visFlagsByte = byVersion!(3, 2, 2);
