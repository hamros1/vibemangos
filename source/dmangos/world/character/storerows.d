/**
 * Rows of the characters database as `CharacterStatements` (`dmangos.world.character.store`) reads them: each field
 * names its column (`MySqlConnection.select`), so a column added to, or moved in, a SELECT cannot be read as another.
 * The fields keep the types the columns were read as before; the records the world uses are made from them.
 */
module dmangos.world.character.storerows;

import dmangos.mysql : Column;
import dmangos.world.character.player : tutorialFields;
import dmangos.world.character.inventory : ItemRecord;
import dmangos.world.data.database : AuraRecord, CooldownRecord, CorpseRecord, HonorPointRecord, MailRecord, PetRecord,
    SocialRow, TicketRecord;
import dmangos.clientversion : isTbc;

package(dmangos.world):

/// A player's request for help.
struct TicketRow
{
    uint id;
    @Column("author_guid") uint player;
    @Column("author_name") string name;
    uint level;
    @Column("mapid") uint map;
    float x = 0, y = 0, z = 0;
    string text;
    long created;
    uint state;

    TicketRecord toRecord() const
    {
        return TicketRecord(id, player, name, level, map, x, y, z, text, created, state != 0);
    }
}

/// The database connection's latest auto-increment id.
struct InsertIdRow
{
    uint id;
}

/// A `character_spell` row.
struct SpellRow
{
    uint spell;
    bool active, disabled;
}

/// A `character_queststatus` row's quest alone.
struct QuestRow
{
    uint quest;
}

/// A `character_tutorial` row's flags.
struct TutorialRow
{
    @Column("tut%s") uint[tutorialFields] tutorials;
}

/// A `character_social` row.
struct SocialDbRow
{
    uint friend, flags;
    string note;

    SocialRow toRecord() const
    {
        return SocialRow(friend, cast(ubyte) flags, note);
    }
}

/// A `character_spell_cooldown` row, in `CooldownRecord`'s order.
struct CooldownRow
{
    @Column("SpellId") uint spell;
    @Column("SpellExpireTime") long spellExpires;
    @Column("Category") uint category;
    @Column("CategoryExpireTime") long categoryExpires;
    @Column("ItemId") uint item;

    CooldownRecord toRecord() const
    {
        return CooldownRecord(this.tupleof);
    }
}

/// A `character_aura` or `pet_aura` row, in `AuraRecord`'s order.
struct AuraRow
{
    @Column("caster_guid") ulong caster;
    uint spell;
    @Column("stackcount") uint stacks;
    @Column("basepoints%s") int[3] amount;
    @Column("periodictime%s") int[3] periodTimer;
    @Column("maxduration") int maxDuration;
    @Column("remaintime") int remaining;
    @Column("effIndexMask") uint effectMask;
    @Column("remaincharges") uint charges;
    @Column("caster_life") uint casterLife;

    AuraRecord toRecord() const
    {
        return AuraRecord(this.tupleof);
    }
}

/// The `characters` honor columns (2.4.3's points and titles; 0 on 1.12).
struct HonorRow
{
    @Column("honor_highest_rank") uint highestRank;
    @Column("honor_standing") uint standing;
    @Column("stored_honor_rating") float storedRating = 0;
    @Column("stored_dishonorable_kills") int storedDishonorableKills;
    @Column("stored_honorable_kills") int storedHonorableKills;
    @Column(isTbc ? "honor_currency" : "0") uint honorCurrency;
    @Column(isTbc ? "arena_currency" : "0") uint arenaCurrency;
    @Column(isTbc ? "known_titles" : "0") ulong knownTitles;
    @Column(isTbc ? "chosen_title" : "0") uint chosenTitle;
}

/// 3.3.5a's further `characters` honor columns.
struct WotlkHonorRow
{
    @Column("known_titles_2") ulong titles2;
    @Column("known_titles_3") ulong titles3;
    @Column("bonus_battle_win_day") uint bonusWinDay;
}

/// A `character_honor_cp` row.
struct HonorPointRow
{
    @Column("victim_type") uint victimType;
    uint victim;
    float honor = 0;
    uint date, type;

    HonorPointRecord toRecord() const
    {
        return HonorPointRecord(cast(ubyte) victimType, victim, honor, date, cast(ubyte) type);
    }
}

/// A `character_battleground_data` row.
struct BattleDataRow
{
    @Column("instance_id") uint instance;
    uint team;
    @Column("join_x") float joinX = 0;
    @Column("join_y") float joinY = 0;
    @Column("join_z") float joinZ = 0;
    @Column("join_o") float joinO = 0;
    @Column("join_map") uint joinMap;
}

/// A `corpse` row, in `CorpseRecord`'s order.
struct CorpseRow
{
    uint player;
    @Column("position_x") float x = 0;
    @Column("position_y") float y = 0;
    @Column("position_z") float z = 0;
    float orientation = 0;
    uint map;
    long time;
    @Column("corpse_type") ubyte type;

    CorpseRecord toRecord() const
    {
        return CorpseRecord(this.tupleof);
    }
}

/// A `character_pet` row.
struct PetRow
{
    uint id, entry, owner;
    @Column("IFNULL(modelid, 0)") uint modelId;
    @Column("CreatedBySpell") uint createdBySpell;
    @Column("PetType") uint type;
    uint level, exp;
    @Column("Reactstate") uint reactState;
    @Column("loyaltypoints") int loyaltyPoints;
    uint loyalty, xpForNextLoyalty;
    @Column("trainpoint") int trainingPoints;
    @Column("IFNULL(name, '')") string name;
    uint renamed, slot;
    @Column("curhealth") uint health;
    @Column("curmana") uint mana;
    @Column("curhappiness") uint happiness;
    @Column("savetime") long saveTime;
    @Column("IFNULL(abdata, '')") string actionBar;
    @Column("IFNULL(teachspelldata, '')") string teachSpells;
    @Column("resettalents_cost") uint resetCost;
    @Column("resettalents_time") long resetTime;

    /// The pet, without its spells.
    PetRecord toRecord() const
    {
        PetRecord p;
        static foreach (field; ["id", "entry", "owner", "modelId", "createdBySpell", "level", "exp", "loyaltyPoints",
                "loyalty", "xpForNextLoyalty", "trainingPoints", "name", "slot", "health", "mana", "happiness",
                "saveTime", "actionBar", "teachSpells", "resetCost", "resetTime"])
            __traits(getMember, p, field) = __traits(getMember, this, field);
        p.type = cast(ubyte) type;
        p.reactState = cast(ubyte) reactState;
        p.renamed = renamed != 0;
        return p;
    }
}

/// A `pet_spell` row.
struct PetSpellRow
{
    uint spell, active;
}

/// A `mail` row joined with one of its `mail_items` (0 where it has none), as `lettersOf` gathers them.
struct MailRow
{
    @Column("m.id") uint id;
    @Column("m.messageType") uint messageType;
    @Column("m.stationery") int stationery;
    @Column("m.mailTemplateId") uint templateId;
    @Column("m.sender") uint sender;
    @Column("m.receiver") uint receiver;
    @Column("IFNULL(m.subject, '')") string subject;
    @Column("m.itemTextId") uint itemTextId;
    @Column("m.expire_time") long expireTime;
    @Column("m.deliver_time") long deliverTime;
    @Column("m.money") uint money;
    @Column("m.cod") uint cod;
    @Column("m.checked") uint checked;
    @Column("IFNULL(mi.item_guid, 0)") uint itemGuid;
    @Column("IFNULL(mi.item_template, 0)") uint itemEntry;

    /// The letter, without its items.
    MailRecord toRecord() const
    {
        return MailRecord(id, cast(ubyte) messageType, cast(ubyte) stationery, templateId, sender, receiver, subject,
            itemTextId, expireTime, deliverTime, money, cod, checked);
    }
}

/// An `item_instance` row as `looseItem` reads it (its place, none: `bag` and `slot` 0).
struct ItemInstanceRow
{
    @Column("itemEntry") uint entry;
    @Column("creatorGuid") uint creator;
    @Column("giftCreatorGuid") uint giftCreator;
    uint count, duration;
    string charges;
    uint flags;
    string enchantments;
    int randomPropertyId;
    uint durability;
    @Column("itemTextId") uint textId;

    ItemRecord toRecord(uint guid) const
    {
        ItemRecord i;
        i.guid = guid;
        static foreach (field; ["entry", "creator", "giftCreator", "count", "duration", "charges", "flags",
                "enchantments", "randomPropertyId", "durability", "textId"])
            __traits(getMember, i, field) = __traits(getMember, this, field);
        return i;
    }
}

/// A `dmangos_achievement` row.
struct AchievementRow
{
    uint achievement, date;
}

/// A `dmangos_achievement_progress` row.
struct AchievementProgressRow
{
    uint criteria;
    ulong counter;
    uint date;
}

/// A `dmangos_equipment_set` row (`items`: the items' guids, space separated).
struct EquipmentSetRow
{
    @Column("set_index") uint index;
    string name, icon, items;
}

/// A `dmangos_character_glyph` row.
struct GlyphRow
{
    uint slot, glyph;
}

/// A `dmangos_item_refund` row, in `ItemRefundRecord`'s order.
struct ItemRefundRow
{
    uint player, money;
    @Column("extended_cost") uint extendedCost;
    uint played;
}
