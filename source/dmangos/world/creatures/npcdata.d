/**
 * What NPCs say and offer, from the world database: gossip menus and
 * their options, the texts they show, points of interest, trainer greetings, trainers' spell
 * lists, vendors' item lists, and the conditions that decide what is shown.
 */
module dmangos.world.creatures.npcdata;

import dmangos.world.vehicles.data : VehicleData;
import dmangos.log;
import dmangos.mysql : MySqlConnection;
import dmangos.world.data.conditions : Condition, conditionQuery, Conditions;
import dmangos.world.spells : SpellData, SpellEffect;
import dmangos.clientversion : isTbc;

/// A `gossip_menu` row: the text a menu shows when its condition holds.
struct GossipMenuText
{
    uint menuId;
    uint textId;
    uint scriptId;
    uint conditionId;
}

/// A `gossip_menu_option` row.
struct GossipMenuOption
{
    uint menuId;
    uint id;
    uint icon;
    string text;
    uint broadcastText;      /// the text from `broadcast_text` instead, if not 0
    uint optionId;           /// `GossipOption`: what selecting it does
    uint npcFlag;            /// shown only by NPCs with one of these flags
    int actionMenuId;        /// the menu it opens; negative closes the window
    uint actionPoiId;        /// a `points_of_interest` flag it shows
    uint actionScriptId;
    bool boxCoded;
    uint boxMoney;        /// unused: the 1.12 menu has no price to confirm (TBC's; CMaNGOS classic leaves it unread)
    string boxText;
    uint boxBroadcastText;
    uint conditionId;
}

/// What selecting a gossip option does (`option_id`).
enum GossipOption : uint
{
    none = 0,
    gossip = 1,
    questGiver = 2,
    vendor = 3,
    taxiVendor = 4,
    trainer = 5,
    spiritHealer = 6,
    spiritGuide = 7,
    innkeeper = 8,
    banker = 9,
    petitioner = 10,
    tabardDesigner = 11,
    battlefield = 12,
    auctioneer = 13,
    stablePet = 14,
    armorer = 15,
    unlearnTalents = 16,
    unlearnPetSkills = 17,
    learnDualSpec = 18, /// 3.3.5a
    wintergraspQueue = 19, /// 3.3.5a battlefield registrar
    wintergraspGraveyard = 20, /// the spirit guide's destination, a WorldSafeLocs entry
    bot = 99,
}

/// An emote of a text, played after a delay.
struct TextEmote
{
    uint delay;
    uint emote;
}

/// One of an `npc_text`'s eight options.
struct GossipTextOption
{
    string text0;            /// said by a male NPC
    string text1;            /// by a female one
    uint language;
    float probability = 0;
    TextEmote[3] emotes;
    uint broadcastText;      /// `npc_text_broadcast_text`: the texts come from `broadcast_text`
}

/// An `npc_text` row.
struct GossipText
{
    GossipTextOption[8] options;
}

/// A `broadcast_text` row.
struct BroadcastText
{
    string maleText;
    string femaleText;
    uint language;
    uint chatType;   /// how the text is spoken: 0 say, 1 yell, 2 emote, 3 boss emote, 4 whisper, 5 boss whisper, 6 zone yell
    TextEmote[3] emotes;
    uint sound;      /// its voice (`SoundEntries.dbc`), from the script text that speaks it; 0: none

    /// The gender's text, or the other one if it has none.
    string text(bool female) const pure nothrow @nogc @safe
    {
        if (female)
            return femaleText.length ? femaleText : maleText;
        return maleText.length ? maleText : femaleText;
    }
}

/// A `points_of_interest` row: a flag on the minimap.
struct PointOfInterest
{
    float x = 0;
    float y = 0;
    uint icon;
    uint flags;
    uint data;
    string name;
}

/// An `npc_trainer` or `npc_trainer_template` row, checked.
struct TrainerSpell
{
    uint spell;              /// the trainer's spell that teaches it
    uint cost;
    uint reqSkill;
    uint reqSkillValue;
    uint reqLevel;           /// the row's, or the spell's level
    uint[3] reqAbility;      /// spells the player must know; 0 for none
    uint conditionId;
    bool providedReqLevel;   /// the row set the level, rather than the spell
    uint learnedSpell;       /// what the player learns
}

/// An `npc_vendor` or `npc_vendor_template` row.
struct VendorItem
{
    uint item;
    uint maxCount;           /// 0: unlimited
    uint incrTime;           /// seconds before a sold-out item comes back
    uint slot;
    uint conditionId;
    uint extendedCost;       /// 2.4.3: its `ItemExtendedCost.dbc` row (honor, arena points, items), 0 for none
}

/// See the module documentation.
final class NpcData
{
    GossipMenuText[][uint] menus;               /// by menu id, in table order
    GossipMenuOption[][uint] options;           /// by menu id, in option order
    GossipText[uint] texts;                     /// `npc_text`, by id
    BroadcastText[uint] broadcastTexts;         /// by id
    uint[uint] npcGossip;                       /// `npc_gossip`: a spawn's text, by spawn guid
    PointOfInterest[uint] pointsOfInterest;     /// by id
    string[uint] trainerGreetings;              /// `trainer_greeting`, by creature entry
    TrainerSpell[][uint] trainers;              /// `npc_trainer`, by creature entry
    TrainerSpell[][uint] trainerTemplates;      /// `npc_trainer_template`, by template id
    VendorItem[][uint] vendors;                 /// `npc_vendor`, by creature entry
    VendorItem[][uint] vendorTemplates;         /// `npc_vendor_template`, by template id
    VehicleData vehicles;                       /// 3.3.5a's: which creature is which vehicle, their accessories
    Conditions conditions;

    ///
    this()
    {
        conditions = new Conditions(null);
    }

    /// Reads the tables. `spells` checks the trainers' spells.
    static NpcData load(MySqlConnection world, const SpellData spells)
    {
        auto data = new NpcData;
        data.conditions = new Conditions(world.queryAs!(Condition, conditionQuery)());

        foreach (row; world.queryAs!(GossipMenuText,
            "SELECT menu_id, npc_text_id, script_id, condition_id FROM gossip_menu ORDER BY menu_id, position")())
            data.menus[row.menuId] ~= row;
        foreach (row; world.queryAs!(GossipMenuOption, "SELECT menu_id, id, option_icon, IFNULL(option_text, ''), "
            ~ "option_broadcast_text_id, option_id, npc_flag, action_menu_id, action_point_of_interest_id, "
            ~ "action_script_id, box_coded, box_copper, IFNULL(box_text, ''), box_broadcast_text_id, condition_id "
            ~ "FROM gossip_menu_option ORDER BY menu_id, id")())
            data.options[row.menuId] ~= row;

        foreach (row; world.query!("SELECT id, IFNULL(text_male, ''), IFNULL(text_female, ''), language_id, emote_id_1, emote_id_2, "
            ~ "emote_id_3, emote_delay_1, emote_delay_2, emote_delay_3, chat_type_id FROM broadcast_text")())
        {
            BroadcastText text;
            text.maleText = row.get!string(1);
            text.femaleText = row.get!string(2);
            text.language = row.get!uint(3);
            text.chatType = row.get!uint(10);
            foreach (i; 0 .. 3)
                text.emotes[i] = TextEmote(row.get!uint(7 + i), row.get!uint(4 + i));
            data.broadcastTexts[row.get!uint(0)] = text;
        }
        // How a line is spoken and its voice are not in the client's broadcast texts for most: the script text that
        // speaks it has them (CMaNGOS's `script_texts.broadcast_text_id`, schema 29).
        foreach (row; world.query!("SELECT broadcast_text_id, type, sound FROM script_text WHERE broadcast_text_id <> 0 "
            ~ "ORDER BY id DESC")())
            if (auto text = row.get!uint(0) in data.broadcastTexts)
            {
                if (!text.chatType)
                    text.chatType = row.get!uint(1);
                if (!text.sound)
                    text.sound = row.get!uint(2);
            }
        data.loadTexts(world);
        data.vehicles = VehicleData.load(world);

        foreach (row; world.query!"SELECT creature_spawn_id, npc_text_id FROM creature_spawn_gossip"())
            data.npcGossip[row.get!uint(0)] = row.get!uint(1);
        foreach (row; world.query!"SELECT id, x, y, icon, flags, data, icon_name FROM point_of_interest"())
            data.pointsOfInterest[row.get!uint(0)] = PointOfInterest(row.get!float(1), row.get!float(2),
                row.get!uint(3), row.get!uint(4), row.get!uint(5), row.get!string(6));
        foreach (row; world.query!"SELECT creature_def_id, text FROM trainer_greeting"())
            data.trainerGreetings[row.get!uint(0)] = row.get!string(1);

        data.trainerTemplates = loadTrainers(world.query!(trainerQuery!"trainer_template_id" ~ "trainer_template_spell")(), spells);
        data.trainers = loadTrainers(world.query!(trainerQuery!"creature_def_id" ~ "trainer_spell")(), spells);
        foreach (row; world.queryAs!(VendorRow, vendorQuery!"vendor_template_id" ~ "vendor_template_item ORDER BY vendor_template_id, slot")())
            data.vendorTemplates[row.entry] ~= row.toItem;
        foreach (row; world.queryAs!(VendorRow, vendorQuery!"creature_def_id" ~ "vendor_item ORDER BY creature_def_id, slot")())
            data.vendors[row.entry] ~= row.toItem;

        import std.algorithm.iteration : map, sum;

        info!("loaded %s gossip menus with %s options, %s npc texts, %s broadcast texts, %s conditions, "
            ~ "%s trainers and %s trainer templates, %s vendors and %s vendor templates")(data.menus.length,
            data.options.byValue.map!(list => list.length).sum, data.texts.length, data.broadcastTexts.length,
            data.conditions.length,
            data.trainers.length, data.trainerTemplates.length, data.vendors.length, data.vendorTemplates.length);
        return data;
    }

    /// `npc_text`, then `npc_text_broadcast_text`, which overrides it.
    private void loadTexts(MySqlConnection world)
    {
        enum perOption = 10;
        foreach (row; world.query!npcTextQuery())
        {
            const id = row.get!uint(0);
            if (id == 0)
                continue;
            GossipText text;
            foreach (i, ref option; text.options)
            {
                const at = 1 + i * perOption;
                option.text0 = row.get!string(at);
                option.text1 = row.get!string(at + 1);
                option.language = row.get!uint(at + 2);
                option.probability = row.get!float(at + 3);
                foreach (j; 0 .. 3)
                    option.emotes[j] = TextEmote(row.get!uint(at + 4 + 2 * j), row.get!uint(at + 5 + 2 * j));
            }
            texts[id] = text;
        }
        foreach (row; world.query!("SELECT id, probability_0, probability_1, probability_2, probability_3, probability_4, probability_5, probability_6, probability_7, "
            ~ "broadcast_text_id_0, broadcast_text_id_1, broadcast_text_id_2, broadcast_text_id_3, broadcast_text_id_4, "
            ~ "broadcast_text_id_5, broadcast_text_id_6, broadcast_text_id_7 FROM npc_text_broadcast")())
        {
            const id = row.get!uint(0);
            if (id == 0)
                continue;
            GossipText text;
            foreach (i, ref option; text.options)
            {
                option.probability = row.get!float(1 + i);
                const broadcastId = row.get!uint(9 + i);
                if (const broadcast = broadcastId in broadcastTexts)
                {
                    option.language = broadcast.language;
                    option.emotes = broadcast.emotes;
                    option.broadcastText = broadcastId;
                }
            }
            texts[id] = text;
        }
    }

    static TrainerSpell[] loadTrainer(MySqlConnection world, uint entry, const SpellData spells)
    {
        return loadTrainers(world.query!(trainerQuery!"creature_def_id" ~ "trainer_spell WHERE creature_def_id = ?")(entry), spells).get(entry, null);
    }

    /// Rows whose spell teaches another, keyed by creature entry or template id.
    static TrainerSpell[][uint] loadTrainers(Rows)(Rows rows, const SpellData spells)
    {
        TrainerSpell[][uint] trainers;
        foreach (row; rows)
        {
            const entry = row.get!uint(0), spellId = row.get!uint(1);
            TrainerSpell trainerSpell = trainerLesson(spells, spellId, row.get!uint(2), row.get!uint(5));
            if (!trainerSpell.learnedSpell)
            {
                trace!"trainer %s: spell %s is not a supported lesson; ignored"(entry, spellId);
                continue;
            }
            trainerSpell.reqSkill = row.get!uint(3);
            trainerSpell.reqSkillValue = row.get!uint(4);
            foreach (i; 0 .. 3)
                trainerSpell.reqAbility[i] = row.get!uint(6 + i);
            trainerSpell.conditionId = row.get!uint(9);
            trainers[entry] ~= trainerSpell;
        }
        return trainers;
    }
}

/**
 * Resolves the taught spell using the trainer spell's learn effect. 1.12's database lists the trainer's teaching
 * spell; 2.4.3's (TBC-DB) the spell learned itself, unless it teaches by a learn effect at the player (a profession's
 * rank), whose spell is then the one learned (CMaNGOS-tbc `ObjectMgr::LoadTrainers`).
 */
TrainerSpell trainerLesson(const SpellData spells, uint spellId, uint cost, uint requiredLevel)
{
    enum uint targetNone = 0, targetUnitCaster = 1;
    const spell = spells.spell(spellId);
    if (spell is null || (!isTbc && spell.effect[0] != SpellEffect.learnSpell))
        return TrainerSpell.init;
    uint learned = spellId;
    foreach (i; 0 .. 3)
        if (spell.effect[i] == SpellEffect.learnSpell && spell.triggerSpell[i]
            && (spell.implicitTargetA[i] == targetNone || spell.implicitTargetA[i] == targetUnitCaster))
            learned = spell.triggerSpell[i];
    // Classic-DB's pet-only Elemental Fury and zzOLDHip Shot III are obsolete player lessons.
    if (learned == 877 || learned == 1973)
        return TrainerSpell.init;
    TrainerSpell lesson;
    lesson.spell = spellId;
    lesson.cost = cost;
    lesson.reqLevel = requiredLevel ? requiredLevel : spell.spellLevel;
    lesson.providedReqLevel = requiredLevel != 0;
    lesson.learnedSpell = learned;
    return lesson;
}

/// A trainer table's columns: `key` is whose list it is, a creature's or a template's.
private enum trainerQuery(string key) = "SELECT " ~ key ~ ", spell_id, cost_copper, required_skill, required_skill_value, "
    ~ "required_level, required_ability_1, required_ability_2, required_ability_3, condition_id FROM ";

/// ditto, a vendor table's
private enum vendorQuery(string key) = "SELECT " ~ key ~ ", item_id, max_count, restock_seconds, slot, condition_id"
    ~ (isTbc ? ", extended_cost" : ", 0") ~ " FROM ";

private struct VendorRow
{
    uint entry, item, maxCount, incrTime, slot, conditionId, extendedCost;

    VendorItem toItem() const
    {
        return VendorItem(item, maxCount, incrTime, slot, conditionId, extendedCost);
    }
}

package(dmangos.world) VendorItem[] readVendorItems(MySqlConnection world, uint entry)
{
    VendorItem[] result;
    foreach (row; world.queryAs!(VendorRow, vendorQuery!"creature_def_id" ~ "vendor_item WHERE creature_def_id = ? ORDER BY slot, item_id")(entry))
        result ~= row.toItem;
    return result;
}

/// `npc_text`'s columns, eight options of ten.
private enum npcTextQuery = () {
    import std.format : format;

    string sql = "SELECT id";
    foreach (i; 0 .. 8)
        sql ~= format!(", IFNULL(text_%1$s_0, ''), IFNULL(text_%1$s_1, ''), language_%1$s, probability_%1$s, emote_%1$s_0, "
            ~ "emote_%1$s_1, emote_%1$s_2, emote_%1$s_3, emote_%1$s_4, emote_%1$s_5")(i);
    return sql ~ " FROM npc_text";
}();
