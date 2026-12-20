/**
 * Spell data from the world database (`spell_template`, `spell_chain`,
 * `spell_learn_spell`), and the maps derived from them at load:
 * spell chains (`buildChains`), spells learned with other spells
 * (`buildLearnSpells`) and skills learned with spells (`buildLearnSkills`).
 *
 * Only the fields that character creation uses are loaded.
 */
module dmangos.world.spells;

import dmangos.clientversion : byVersion, isTbc, isWotlk;
import dmangos.protocol.spell : CastNeeds;
import dmangos.world.spells.linktypes : SpellLink;
import dmangos.world.spells.tooltipmasks : fixAffectMasks;
import dmangos.world.spells.tooltipformula : Binding;

public import dmangos.world.spells.ids : AuraType, DamageClass, ImplicitTarget, SpellEffect;

import dmangos.frozen : StaticMap;
import std.algorithm.searching : canFind;
import std.algorithm.sorting : sort;

import dmangos.log;
import dmangos.mysql : MySqlConnection;
import dmangos.world.data.clientdata : ClientData;


/// An `Attributes` bit: the spell is passive.
enum uint spellAttrPassive = 0x00000040;
/// An `Attributes` bit: the spell is not shown.
enum uint spellAttrDoNotDisplay = 0x00000080;
/// An `AttributesEx` bit: the spell is cast when learned.
enum uint spellAttrExCastWhenLearned = 0x80000000;
/// An `AttributesEx2` bit: the spell needs no line of sight, to its target or from its area's centre (all three
/// versions' Spell.dbc; TrinityCore `SPELL_ATTR2_IGNORE_LINE_OF_SIGHT`, CMaNGOS `SPELL_ATTR_EX2_IGNORE_LOS`).
enum uint spellAttrEx2IgnoreLineOfSight = 0x00000004;
/// ditto: whether `spell` needs line of sight.
bool needsLineOfSight(S)(const ref S spell) pure nothrow @nogc @safe
{
    return !(spell.attributesEx2 & spellAttrEx2IgnoreLineOfSight);
}
/// An `AttributesEx2` bit: the spell may be cast at the dead (CMaNGOS `SPELL_ATTR_EX2_CAN_TARGET_DEAD`: Raise Dead's
/// skeleton raised at its corpse, 34018).
enum uint spellAttrEx2CanTargetDead = 0x00000001;
/// An `AttributesEx2` bit: the spell may be cast while not shapeshifted.
enum uint spellAttrEx2AllowWhileNotShapeshifted = 0x00080000;
/// An implicit target: the caster's pet.
enum uint targetUnitCasterPet = 5;

/// The `spell_template` fields character creation needs.
struct SpellInfo
{
    uint id;
    uint attributes;
    uint attributesEx;
    uint attributesEx2;
    uint stances;
    uint casterAuraState;
    int[8] reagents;
    SpellEffect[3] effect;
    int[3] basePoints;
    int[3] baseDice;
    ImplicitTarget[3] implicitTargetA;
    uint[3] itemType;
    int[3] miscValue;
    uint[3] triggerSpell;
    uint category;
    uint recoveryTime;          /// milliseconds
    uint categoryRecoveryTime;  /// milliseconds
    int equippedItemClass = -1;
    int equippedItemSubClassMask;
    uint spellLevel;            /// `SpellLevel`: the level a trainer teaches it from
    SpellCastInfo casting;      /// what casting it needs (`dmangos.world.spells.casting`)
    const(SpellLink)[] links;   /// 3.3.5a: the spells that come with it (`spell_link`)
    bool serverSide;            /// the client does not know it (`dmangos.world.spells.serverspells`): never shown as an aura
    ubyte circleSummons;        /// 2.4.3 summon effects placed on the circumference of their radius.
    /// 3.3.5a: each effect's spell group of which only the highest counts on a unit (TrinityCore's stack rules 3, the
    /// same effect, and 4), 0 for none; and its part of that group (an inner group), 0 for its own
    /// (`dmangos.world.spells.spellgroups`).
    ushort[3] highestOnlyGroup;
    ushort[3] highestOnlyPart; /// ditto

    /// Channelled (`SPELL_ATTR_EX_CHANNELED_1` 0x04 or `_2` 0x40): it lasts while the caster keeps it up.
    bool isChannelled() const pure nothrow @nogc @safe
    {
        return (attributesEx & (0x04 | 0x40)) != 0;
    }

    /**
     * A bleed (`MECHANIC_BLEED`, 15: Rend, Rupture, Garrote, Deep Wound): its damage goes through armor. "isn't
     * mitigated by armor in any way" (Rend and Deep Wounds, 2006); "not reduced by armour" (Garrote, 2005)
     * (docs/research/rules-followup.md, 1).
     */
    bool isBleed() const pure nothrow @nogc @safe
    {
        // (the spell's mechanic, or an effect's: 2.4.3's Rake and Lacerate name bleed on their damage over time only)
        enum uint mechanicBleed = 15;
        return casting.mechanic == mechanicBleed || casting.effectMechanic[].canFind(mechanicBleed);
    }

    /// Takes the ranged slot's weapon (`SPELL_ATTR_USES_RANGED_SLOT`, 0x2: a wand's Shoot, a bow's shot).
    bool usesRangedSlot() const pure nothrow @nogc @safe
    {
        return (attributes & 0x2) != 0;
    }

    /// A resurrection offered at once, without the timer (`SPELL_ATTR_EX3_NO_RES_TIMER`, 0x10).
    bool noResurrectTimer() const pure nothrow @nogc @safe
    {
        return (casting.attributesEx3 & 0x10) != 0;
    }

    /// Lands whatever the target is immune to (`SPELL_ATTR_NO_IMMUNITIES`, 0x20000000).
    bool ignoresImmunities() const pure nothrow @nogc @safe
    {
        return (attributes & 0x2000_0000) != 0;
    }

    /// Whether the spell is passive.
    bool isPassive() const pure nothrow @nogc @safe
    {
        return (attributes & spellAttrPassive) != 0;
    }

    /// Whether one of the spell's effects is `wanted`.
    bool hasEffect(SpellEffect wanted) const pure nothrow @nogc @safe
    {
        return effect[].canFind(wanted);
    }

    /// An effect's value without a roll: base points plus base dice.
    int simpleValue(size_t index) const pure nothrow @nogc @safe
    {
        return basePoints[index] + baseDice[index];
    }
}

/// What a refusal of `info`'s cast names of it (`SMSG_CAST_RESULT`); null for no spell.
const(CastNeeds)* castNeedsOf(const(SpellInfo)* info) pure nothrow @safe
{
    if (info is null)
        return null;
    auto needs = new CastNeeds;
    *needs = CastNeeds(info.equippedItemClass, info.equippedItemSubClassMask, info.reagents,
        info.casting.requiresSpellFocus, info.casting.totems, info.casting.totemCategories);
    return needs;
}

/// The `spell_template` fields casting needs, beside `SpellInfo`'s own.
struct SpellCastInfo
{
    string name;
    uint school;
    uint dispel;
    uint mechanic;
    uint attributesEx3;
    uint stancesNot;
    uint targets;              /// `Targets`: `TARGET_FLAG_*` the client sends
    uint targetCreatureType;
    uint requiresSpellFocus;   /// a spell focus (`GAMEOBJECT_TYPE_SPELL_FOCUS` data0) that must be near: an anvil, a forge
    uint targetAuraState;
    uint castingTimeIndex;
    uint interruptFlags;       /// `SPELL_INTERRUPT_FLAG_*`
    uint auraInterruptFlags;   /// `AURA_INTERRUPT_FLAG_*`
    uint channelInterruptFlags;
    uint procFlags;
    uint procChance;
    uint procCharges;
    uint maxLevel;
    uint baseLevel;
    uint durationIndex;
    uint powerType;
    uint manaCost;
    uint manaCostPerLevel;
    uint manaPerSecond;
    uint manaPerSecondPerLevel;
    uint rangeIndex;
    float speed = 0;
    uint stackAmount;
    uint[8] reagentCount;
    int[3] dieSides;
    float[3] dicePerLevel = 0;
    float[3] realPointsPerLevel = 0;
    ImplicitTarget[3] implicitTargetB;
    uint[3] radiusIndex;
    AuraType[3] applyAuraName;
    uint[3] amplitude;
    float[3] multipleValue = 0;
    uint[3] chainTarget;
    float[3] pointsPerComboPoint = 0;
    uint spellVisual;
    uint spellIconId;          /// `SpellIconID`
    uint manaCostPercentage;
    uint startRecoveryCategory;
    uint startRecoveryTime;    /// the global cooldown it starts, in milliseconds
    uint maxTargetLevel;
    uint spellFamilyName;
    ulong spellFamilyFlags;
    uint maxAffectedTargets;
    DamageClass dmgClass;
    uint preventionType;
    float[3] dmgMultiplier = 0;
    uint[3] effectMechanic;    /// `EffectMechanic1..3`: each effect's own mechanic (a stun on a damaging spell)
    uint[2] totems;            /// `Totem1/2`: tools that must be in the bags (a blacksmith hammer, thieves' tools)
    uint[2] totemCategories;   /// 2.4.3's `TotemCategory`: kinds of tool (`TotemCategory.dbc`), one of each in the bags
    ulong[3] affectMask;       /// `spell_affect`: the spell family mask an effect affects, where it overrides `EffectItemType`
                               /// (3.3.5a: its own `EffectSpellClassMask`'s first two words)
    /// An effect's class mask past its first two words: 3.3.5a's third word (the low half), a Forever realm's third and
    /// fourth (`ClientData.spellMasks`); 0 otherwise
    ulong[3] affectMask3;
    ulong spellFamilyFlags3;   /// its family flags past the first two words, as `affectMask3`
    uint runeCostId;           /// 3.3.5a: its `SpellRuneCost.dbc` row: the Death Knight's runes and runic power
    float[3] bonusMultiplier = 0; /// 3.3.5a's `EffectBonusMultiplier`: an effect's spell power coefficient
    uint[4] auraSpells;        /// 3.3.5a: an aura its caster needs, its target needs, its caster may not have, its
                               /// target may not have (`CasterAuraSpell`.., `ExcludeTargetAuraSpell`; Forbearance's)
    uint attributesEx4;
    uint attributesEx5;        /// 2.4.3's `AttributesEx5` (0x8: usable while stunned); 0 in 1.12
    uint attributesEx6;        /// 2.4.3's `AttributesEx6`; 0 in 1.12
    uint casterAuraStateNot;   /// 2.4.3's `CasterAuraStateNot`: a state its caster may not have (`AuraState`)
    uint targetAuraStateNot;   /// 2.4.3's `TargetAuraStateNot`: a state its target may not have
    int[3] miscValueB;         /// 2.4.3's `EffectMiscValueB1..3` (a stat's spell power's stat); 0 in 1.12
    uint attributesServerside; /// `AttributesServerside`: CMaNGOS's own flags (`SPELL_ATTR_SS_*`)
    /// `spell_threat` (its rank's row, else a lower rank's: CMaNGOS's `FillHigherRanks`): threat more for each target
    /// it lands on (Sunder Armor's, Revenge's, Shield Slam's), more by a share of the attack power, and its damage's
    /// threat times `threatMultiplier` (Mind Blast's double).
    int threatFlat;
    float threatApBonus = 0;
    float threatMultiplier = 1;
    bool threatRow;            /// it has a row (its own or a lower rank's)
}

/**
 * `spell_affect` rows that name other spells than the talent's tooltip (the client's `EffectItemType` names none):
 * Improved Weapon Totems' (29192: "the melee attack power bonus of your Windfury Totem ... the damage caused by your
 * Flametongue Totem") are the weapons' (Windfury Weapon's 0x800000, Flametongue Weapon's 0x200000), not the totems'
 * attacks (Windfury Totem's 8516, 10608, 10610: 0x200000000; Flametongue Totem's 16368: 0x2000000).
 */
private static immutable struct AffectMaskFix
{
    uint spell;
    uint effect;
    ulong mask;
}

/// ditto
private static immutable AffectMaskFix[] affectMaskFixes = [AffectMaskFix(29192, 0, 0x200000000),
    AffectMaskFix(29192, 1, 0x2000000)];

/**
 * 3.3.5a: whether the class mask of effect `i` of an item's equip aura is a stray one. Its trinkets' and weapons'
 * ("Each time you cast a spell", "Your melee attacks have a chance": hidden passives) all carry Judgement's flag,
 * 0x800000, though any class wears them and their tooltips name no spell; only the paladins' own set does mean it.
 * An aura that procs and names no family at all (Trauma, Wrecking Crew, the Charm of the Witch Doctor) has no mask to
 * speak of either: a mask is a family's flags.
 */
private bool strayItemMask(const ref SpellInfo spell, size_t i) pure nothrow @nogc @safe
{
    enum uint judgementGroupHeal = 37_195; // "Each time you cast a Judgement"
    enum ulong judgement = 0x80_0000;
    if (isWotlk && spell.casting.spellFamilyName == 0 && spell.casting.procFlags
            && spell.effect[i] == SpellEffect.applyAura && (spell.casting.applyAuraName[i] == AuraType.procTriggerSpell
                || spell.casting.applyAuraName[i] == AuraType.dummy))
        return spell.casting.affectMask[i] || spell.casting.affectMask3[i];
    return isWotlk && spell.attributes == (spellAttrPassive | spellAttrDoNotDisplay) && spell.id != judgementGroupHeal
        && spell.effect[i] == SpellEffect.applyAura && spell.casting.procFlags
        && spell.casting.affectMask[i] == judgement && !spell.casting.affectMask3[i];
}

/**
 * `spell_proc_event`: what an aura that procs procs on, beside (or instead of) its spell's own `ProcFlags` and
 * `ProcChance`: a school (`schoolMask`), a family and its spells (`familyMask`, per effect), hit kinds (`procEx`:
 * a crit only, a dodge...), a rate a minute instead of a chance, and a cooldown. One row stands for every rank.
 */
struct SpellProcEvent
{
    uint schoolMask;
    uint family;
    ulong[3] familyMask;
    uint procFlags;            /// 0: the spell's own
    uint procEx;               /// `PROC_EX_*`
    float ppmRate = 0;         /// procs a minute at the weapon's speed; 0: by chance
    float customChance = 0;    /// a chance instead of the spell's; 0: the spell's
    uint cooldown;             /// milliseconds between procs (Lightning Shield's 3000, 22648's 120000)
    uint familyMask3;          /// 3.3.5a: the family's third word, for every effect (`wotlkprocs.familyProcs`)
}

/// Whether `spell`'s family flags meet `mask` or the words past it, `mask3` (3.3.5a's third; Forever's third and fourth).
bool familyFlagsMeet(const ref SpellCastInfo spell, ulong mask, ulong mask3) pure nothrow @nogc @safe
{
    return (spell.spellFamilyFlags & mask) != 0 || (spell.spellFamilyFlags3 & mask3) != 0;
}

// A Forever realm's fourth word (bits 96 to 127) is the high half of the words past the first two.
unittest
{
    SpellCastInfo spell;
    spell.spellFamilyFlags3 = 1UL << 40;
    assert(familyFlagsMeet(spell, 0, 1UL << 40), "the fourth word's bit 8");
    assert(!familyFlagsMeet(spell, 0, 1UL << 8) && !familyFlagsMeet(spell, 1UL << 40, 0), "not the third's, nor the second's");
}

/// `spell_template`'s columns of a spell's effects, in `SpellRow` order.
enum spellQuery = "SELECT id, attributes, attributes_ex, attributes_ex_2, stances, "
    ~ "caster_aura_state, reagent_1, reagent_2, reagent_3, reagent_4, reagent_5, reagent_6, reagent_7, reagent_8, "
    ~ "effect_1, effect_2, effect_3, effect_base_points_1, effect_base_points_2, effect_base_points_3, "
    ~ "effect_base_dice_1, effect_base_dice_2, effect_base_dice_3, effect_implicit_target_a_1, effect_implicit_target_a_2, "
    ~ "effect_implicit_target_a_3, effect_item_type_1, effect_item_type_2, effect_item_type_3, effect_misc_value_1, "
    ~ "effect_misc_value_2, effect_misc_value_3, effect_trigger_spell_1, effect_trigger_spell_2, effect_trigger_spell_3, category, recovery_time, "
    ~ "category_recovery_time, equipped_item_class, equipped_item_sub_class_mask, spell_level "
    ~ "FROM spell_override";

/// A Classic spell_override entry used only on the server. Its id is absent from the client's Spell.dbc.
package(dmangos.world) enum uint serverOnlyOverride = 0x8000_0000;

/// A spell's school index from its mask (Spell.dbc's reader does it itself: `tbcspells`).
private enum schoolColumn = byVersion!("CAST(LOG2(school_mask) AS UNSIGNED)", "school_mask", "school_mask");
/// `spell_template`'s casting columns, in `SpellCastRow` order.
enum spellCastQuery = "SELECT id, spell_name, " ~ schoolColumn ~ ", dispel, mechanic, attributes_ex_3, stances_not, targets, "
    ~ "target_creature_type, requires_spell_focus, target_aura_state, casting_time_index, interrupt_flags, aura_interrupt_flags, "
    ~ "channel_interrupt_flags, proc_flags, proc_chance, proc_charges, max_level, base_level, duration_index, power_type, "
    ~ "mana_cost, mana_cost_per_level, mana_per_second, mana_per_second_per_level, range_index, speed, stack_amount, "
    ~ "reagent_count_1, reagent_count_2, reagent_count_3, reagent_count_4, reagent_count_5, reagent_count_6, reagent_count_7, "
    ~ "reagent_count_8, effect_die_sides_1, effect_die_sides_2, effect_die_sides_3, effect_dice_per_level_1, effect_dice_per_level_2, "
    ~ "effect_dice_per_level_3, effect_real_points_per_level_1, effect_real_points_per_level_2, effect_real_points_per_level_3, "
    ~ "effect_implicit_target_b_1, effect_implicit_target_b_2, effect_implicit_target_b_3, effect_radius_index_1, "
    ~ "effect_radius_index_2, effect_radius_index_3, effect_apply_aura_name_1, effect_apply_aura_name_2, effect_apply_aura_name_3, "
    ~ "effect_amplitude_1, effect_amplitude_2, effect_amplitude_3, effect_multiple_value_1, effect_multiple_value_2, "
    ~ "effect_multiple_value_3, effect_chain_target_1, effect_chain_target_2, effect_chain_target_3, "
    ~ "effect_points_per_combo_point_1, effect_points_per_combo_point_2, effect_points_per_combo_point_3, spell_visual, spell_icon_id, "
    ~ "mana_cost_percentage, start_recovery_category, start_recovery_time, max_target_level, spell_family_name, "
    ~ "spell_family_flags, max_affected_targets, damage_class, prevention_type, damage_multiplier_1, damage_multiplier_2, "
    ~ "damage_multiplier_3, effect_mechanic_1, effect_mechanic_2, effect_mechanic_3, totem_1, totem_2, attributes_serverside, attributes_ex_4"
    // (2.4.3's Spell.dbc has a second misc value: a summon's properties, a stat's spell power's stat; 1.12's none)
    ~ byVersion!(", 0, 0, 0", ", effect_misc_value_b_1, effect_misc_value_b_2, effect_misc_value_b_3", ", effect_misc_value_b_1, effect_misc_value_b_2, effect_misc_value_b_3")
    ~ byVersion!(", 0, 0", ", totem_category_1, totem_category_2", ", totem_category_1, totem_category_2")
    ~ (isTbc
        ? ", attributes_ex_5, attributes_ex_6, caster_aura_state_not, target_aura_state_not" : ", 0, 0, 0, 0")
    // (3.3.5a's Spell.dbc: the class masks, the third family word, the coefficients, the aura spells; 2.4.3's has none)
    ~ (isTbc
        ? ", spell_family_flags_3, effect_class_mask_1, effect_class_mask_2, effect_class_mask_3, effect_class_mask_3rd_1, "
            ~ "effect_class_mask_3rd_2, effect_class_mask_3rd_3, effect_bonus_multiplier_1, effect_bonus_multiplier_2, "
            ~ "effect_bonus_multiplier_3, caster_aura_spell, target_aura_spell, exclude_caster_aura_spell, "
            ~ "exclude_target_aura_spell"
        : ", 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0")
    ~ byVersion!(", 0", ", rune_cost_id", ", rune_cost_id") // (2.4.3: none)
    ~ " FROM spell_override";

/// One row of `spellCastQuery` (flat, for `Row.as`).
struct SpellCastRow
{
    uint id;
    string name;
    uint school, dispel, mechanic, attributesEx3, stancesNot, targets, targetCreatureType, requiresSpellFocus,
        targetAuraState, castingTimeIndex, interruptFlags, auraInterruptFlags, channelInterruptFlags, procFlags,
        procChance, procCharges, maxLevel, baseLevel, durationIndex, powerType, manaCost, manaCostPerLevel,
        manaPerSecond, manaPerSecondPerLevel, rangeIndex;
    float speed;
    uint stackAmount;
    uint rc1, rc2, rc3, rc4, rc5, rc6, rc7, rc8;
    int ds1, ds2, ds3;
    float dpl1, dpl2, dpl3;
    float rpl1, rpl2, rpl3;
    uint tb1, tb2, tb3;
    uint ri1, ri2, ri3;
    uint aa1, aa2, aa3;
    uint am1, am2, am3;
    float mv1, mv2, mv3;
    uint ct1, ct2, ct3;
    float pc1, pc2, pc3;
    uint spellVisual, spellIconId, manaCostPercentage, startRecoveryCategory, startRecoveryTime, maxTargetLevel, spellFamilyName;
    ulong spellFamilyFlags;
    uint maxAffectedTargets, dmgClass, preventionType;
    float dm1, dm2, dm3;
    uint em1, em2, em3;
    uint totem1, totem2;
    uint attributesServerside, attributesEx4;
    int mb1, mb2, mb3;
    uint tc1, tc2;
    uint attributesEx5, attributesEx6, casterAuraStateNot, targetAuraStateNot;
    uint spellFamilyFlags3;
    ulong cm1, cm2, cm3;
    uint cw1, cw2, cw3;
    float bm1, bm2, bm3;
    uint casterAuraSpell, targetAuraSpell, excludeCasterAuraSpell, excludeTargetAuraSpell;
    uint runeCostId;

    SpellCastInfo toInfo() const
    {
        SpellCastInfo c;
        static foreach (field; ["name", "school", "dispel", "mechanic", "attributesEx3", "stancesNot", "targets",
                "targetCreatureType", "requiresSpellFocus", "targetAuraState", "castingTimeIndex", "interruptFlags",
                "auraInterruptFlags", "channelInterruptFlags", "procFlags", "procChance", "procCharges", "maxLevel",
                "baseLevel", "durationIndex", "powerType", "manaCost", "manaCostPerLevel", "manaPerSecond",
                "manaPerSecondPerLevel", "rangeIndex", "speed", "stackAmount", "spellVisual", "spellIconId", "manaCostPercentage",
                "startRecoveryCategory", "startRecoveryTime", "maxTargetLevel", "spellFamilyName", "spellFamilyFlags",
                "maxAffectedTargets", "dmgClass", "preventionType", "attributesServerside", "attributesEx4", "attributesEx5",
                "attributesEx6", "casterAuraStateNot", "targetAuraStateNot", "spellFamilyFlags3", "runeCostId"])
            __traits(getMember, c, field) = cast(typeof(__traits(getMember, c, field))) __traits(getMember, this, field);
        c.reagentCount = [rc1, rc2, rc3, rc4, rc5, rc6, rc7, rc8];
        c.dieSides = [ds1, ds2, ds3];
        c.dicePerLevel = [dpl1, dpl2, dpl3];
        c.realPointsPerLevel = [rpl1, rpl2, rpl3];
        c.implicitTargetB = [cast(ImplicitTarget) tb1, cast(ImplicitTarget) tb2, cast(ImplicitTarget) tb3];
        c.radiusIndex = [ri1, ri2, ri3];
        c.applyAuraName = [cast(AuraType) aa1, cast(AuraType) aa2, cast(AuraType) aa3];
        c.amplitude = [am1, am2, am3];
        c.multipleValue = [mv1, mv2, mv3];
        c.chainTarget = [ct1, ct2, ct3];
        c.pointsPerComboPoint = [pc1, pc2, pc3];
        c.dmgMultiplier = [dm1, dm2, dm3];
        c.effectMechanic = [em1, em2, em3];
        c.totems = [totem1, totem2];
        c.miscValueB = [mb1, mb2, mb3];
        c.totemCategories = [tc1, tc2];
        c.affectMask = [cm1, cm2, cm3];
        c.affectMask3 = [cw1, cw2, cw3];
        c.bonusMultiplier = [bm1, bm2, bm3];
        c.auraSpells = [casterAuraSpell, targetAuraSpell, excludeCasterAuraSpell, excludeTargetAuraSpell];
        return c;
    }
}

/// A spell's place in its chain: the rank before, the first rank, its rank, and a spell it requires.
struct SpellChainNode
{
    uint prev;
    uint first;
    ubyte rank;
    uint req;
}

/// A spell learned with another (`spell_learn_spell`, or a learn-spell effect).
struct SpellLearnSpellNode
{
    uint spell;
    bool active;
    bool autoLearned;
}

/// A skill learned with a spell: the skill, its step, and the effect that teaches it.
struct SpellLearnSkillNode
{
    uint skill;
    uint step;
    uint effect;
}


/// One ability's measured threat (`SpellData.applyMeasuredThreat`): a bonus, and a multiplier on its damage's.
struct MeasuredThreat
{
    uint spell;
    int flat;
    float multiplier = 1;
}

/// Magey's classic-warrior wiki, "Threat Mechanics" (measured on Classic Era): the ranks its table lists.
immutable MeasuredThreat[] measuredThreat = [
    MeasuredThreat(23925, 254),        // Shield Slam 4
    MeasuredThreat(11597, 261),        // Sunder Armor 5
    MeasuredThreat(25288, 270, 2.25f), // Revenge 6
    MeasuredThreat(11601, 243, 2.25f), // Revenge 5
    MeasuredThreat(25286, 173),        // Heroic Strike 9
    MeasuredThreat(11567, 145),        // Heroic Strike 8
    MeasuredThreat(20569, 100),        // Cleave 5 ("It does not split its threat")
    MeasuredThreat(25289, 60),         // Battle Shout 7
    MeasuredThreat(11551, 52),         // Battle Shout 6
    MeasuredThreat(11556, 43),         // Demoralizing Shout 5
    MeasuredThreat(676, 99),           // Disarm
    MeasuredThreat(1672, 156, 1.5f),   // Shield Bash 3
    MeasuredThreat(11581, 0, 2.5f),    // Thunder Clap 6
    MeasuredThreat(7373, 135, 1.25f),  // Hamstring 3
    MeasuredThreat(11585, 0, 0.75f),   // Overpower 4
];

final class SpellData
{
    enum holdsStaticData = true; // `dmangos.frozen.freezeAll` goes into it

    StaticMap!(uint, SpellInfo) byId;                 /// every spell, by id (`spell(id)` to read one)
    StaticMap!(uint, SpellChainNode) chains;
    private uint[][uint] chainNext;                   // prev/req -> spells that follow it
    private SpellLearnSpellNode[][uint] learnSpells;  // spell -> spells learned with it
    private SpellLearnSkillNode[uint] learnSkills;    // spell -> skill it teaches
    SpellProcEvent[uint] procEvents;                  /// `spell_proc_event`, by its (first rank's) spell
    /// The spells a known spell puts in place of others in the spellbook (a Forever realm's aura 332, "override
    /// spell": Vanguard's Charge usable in Defensive Stance), by that spell: each [replaced, replacement]
    uint[2][][uint] overrides;
    uint[uint] overridden; /// ditto, each replacement's replaced spell
    /// Each temporary enchantment's (`SPELL_EFFECT_ENCHANT_ITEM_TEMPORARY`, 54, its misc value) coating spell's proc
    /// chance: 3.3.5a's poison tooltips give their chance by it ("Each strike has a $8679h% chance"), its enchantment
    /// record's amount being 100
    uint[uint] coatingChance;
    /// 3.3.5a: the formulas its tooltips give an effect's amount by (`dmangos.world.spells.tooltipformula`), by
    /// `spell * 4 + effect`
    StaticMap!(uint, Binding) formulas;

    /// ditto, of one effect; null if none
    const(Binding)* formula(uint spell, size_t effect) const
    {
        return spell * 4 + cast(uint) effect in formulas;
    }

    /// Whether effect `e` of spell `id` deals or heals an amount: a tooltip formula's place (its damage, a weapon
    /// blow's bonus, a heal, a leech, a periodic one, an absorb).
    bool dealsAmount(uint id, size_t e) const
    {
        const spell = id in byId;
        if (spell is null || e > 2)
            return false;
        switch (spell.effect[e])
        {
        case SpellEffect.schoolDamage, SpellEffect.healthLeech, SpellEffect.heal, SpellEffect.weaponDamageNoschool,
                SpellEffect.weaponDamage, SpellEffect.normalizedWeaponDmg:
            return true;
        case SpellEffect.applyAura, SpellEffect.persistentAreaAura, SpellEffect.applyAreaAuraParty,
                SpellEffect.applyAreaAuraRaid, SpellEffect.applyAreaAuraPet, SpellEffect.applyAreaAuraFriend,
                SpellEffect.applyAreaAuraEnemy, SpellEffect.applyAreaAuraOwner:
            const type = spell.casting.applyAuraName[e];
            return type == AuraType.periodicDamage || type == AuraType.periodicHeal || type == AuraType.periodicLeech
                || type == AuraType.schoolAbsorb || type == AuraType.periodicDummy; // (Explosive Shot's blasts)
        default:
            return false;
        }
    }

    /// What the aura of `id` procs on (`spell_proc_event`, its rank's or its first rank's); null if the spell says.
    const(SpellProcEvent)* procEvent(uint id) const
    {
        if (auto event = id in procEvents)
            return event;
        if (const node = id in chains)
            return node.first in procEvents;
        return null;
    }

    /// The spell, or null.
    const(SpellInfo)* spell(uint id) const
    {
        return id in byId;
    }

    /// The spell, to change (tests, and data fixes while loading); null if none.
    SpellInfo* edit(uint id)
    {
        return byId.edit(id);
    }

    /// The rank before `id` in its chain; 0 if none.
    uint prevInChain(uint id) const
    {
        if (auto node = id in chains)
            return node.prev;
        return 0;
    }

    /// The rank of `id` in its chain; 0 if none.
    ubyte rank(uint id) const
    {
        if (auto node = id in chains)
            return node.rank;
        return 0;
    }

    /// Spells listed after `id` in a chain, in id order.
    const(uint)[] nextInChain(uint id) const
    {
        return chainNext.get(id, null);
    }

    /// The spells learned with spell `id`.
    const(SpellLearnSpellNode)[] learnedWith(uint id) const
    {
        return learnSpells.get(id, null);
    }

    /// Whether learning `spell` teaches `learned` too.
    bool learnsSpell(uint spell, uint learned) const
    {
        return learnedWith(spell).canFind!(node => node.spell == learned);
    }

    /// The skill spell `id` teaches, or null.
    const(SpellLearnSkillNode)* learnedSkill(uint id) const
    {
        return id in learnSkills;
    }

    /**
     * The warrior abilities' threat as measured on Classic Era (Magey's classic-warrior wiki, "Threat Mechanics": its
     * table of the ranks a level 60 uses, "Threat" a bonus added and "Multiplier" one on the damage), in place of the
     * world database's `spell_threat` for those ranks; the ranks it did not measure keep theirs.
     */
    void applyMeasuredThreat()
    {
        foreach (ref m; measuredThreat)
            if (auto spell = byId.edit(m.spell))
            {
                spell.casting.threatFlat = m.flat;
                spell.casting.threatMultiplier = m.multiplier;
                spell.casting.threatApBonus = 0;
                spell.casting.threatRow = true;
            }
    }

    /// A rank without a `spell_threat` row of its own takes its nearest lower rank's (CMaNGOS's `FillHigherRanks`).
    void fillThreatRanks()
    {
        uint[] ids;
        foreach (id, ref const spell; byId)
            if (!spell.casting.threatRow && id in chains)
                ids ~= id;
        foreach (id; ids)
        {
            uint lower = chains[id].prev;
            while (lower && lower in byId && !byId[lower].casting.threatRow)
                lower = lower in chains ? chains[lower].prev : 0;
            if (!lower || lower !in byId)
                continue;
            const from = byId[lower].casting;
            auto spell = byId.edit(id);
            spell.casting.threatFlat = from.threatFlat;
            spell.casting.threatApBonus = from.threatApBonus;
            spell.casting.threatMultiplier = from.threatMultiplier;
            spell.casting.threatRow = true;
        }
    }

    /// Loads the spells and builds every derived map.
    static SpellData load(MySqlConnection world, const ClientData client)
    {
        auto data = new SpellData;
        static if (isTbc)
        {
            // 2.4.3's spells are the client's (`dmangos.world.spells.tbcspells`): the same rows, from Spell.dbc.
            import std.file : read;
            import std.path : buildPath;
            import dmangos.world.spells.tbcspells : nameVehicleRides, spellDbcRows;

            const dbc = cast(const(ubyte)[]) read(buildPath(client.directory, "Spell.dbc"));
            const summons = cast(const(ubyte)[]) read(buildPath(client.directory, "SummonProperties.dbc"));
            void take(const(ubyte)[] file, bool serverSide)
            {
                foreach (row; spellDbcRows(file, spellQuery, summons))
                {
                    const spell = row.as!SpellRow;
                    data.byId[spell.id] = spell.toInfo();
                    data.byId.edit(spell.id).serverSide = serverSide;
                }
                foreach (row; spellDbcRows(file, spellCastQuery))
                {
                    const cast_ = row.as!SpellCastRow;
                    if (auto spell = data.byId.edit(cast_.id))
                        spell.casting = cast_.toInfo();
                }
            }

            take(dbc, serverSide: false);
            static if (isWotlk)
            {
                import dmangos.world.spells.serverspells : serverSpells;

                take(serverSpells(world, (uint id) => data.spell(id) !is null), serverSide: true);
                nameVehicleRides(data, summons);
            }
        }
        else
        {
            foreach (row; world.queryAs!(SpellRow, spellQuery)())
                data.byId[row.id] = row.toInfo();
            foreach (row; world.queryAs!(SpellCastRow, spellCastQuery)())
                if (auto spell = data.byId.edit(row.id))
                {
                    spell.casting = row.toInfo();
                    spell.serverSide = (row.attributesServerside & serverOnlyOverride) != 0;
                }
        }
        static if (isWotlk)
        {
            import dmangos.world.spells.spelllinks : loadLinks;

            loadLinks(data, world);
        }
        data.clearStrayItemMasks();
        // (3.3.5a's spells carry their own class masks: TBC-DB's rows only where one has none)
        foreach (row; world.query!"SELECT spell_id, effect_id, spell_family_mask FROM spell_affect"())
            if (auto spell = data.byId.edit(row.get!uint(0)))
                if (row.get!uint(1) < 3 && !spell.casting.affectMask3[row.get!uint(1)]
                        && !(isWotlk && spell.casting.affectMask[row.get!uint(1)]))
                    spell.casting.affectMask[row.get!uint(1)] = row.get!ulong(2);
        foreach (ref fix; affectMaskFixes)
            if (auto spell = data.byId.edit(fix.spell))
                spell.casting.affectMask[fix.effect] = fix.mask;
        // A realm's own class masks, all four words (a Forever realm's: `ClientData.spellMasks`), over the database's.
        foreach (id, ref masks; client.spellMasks)
            if (auto spell = data.byId.edit(id))
            {
                spell.casting.spellFamilyFlags = masks.family;
                spell.casting.spellFamilyFlags3 = masks.familyHigh;
                spell.casting.affectMask = masks.effect;
                spell.casting.affectMask3 = masks.effectHigh;
            }
        foreach (row; world.query!("SELECT spell_id, school_mask, spell_family_name, spell_family_mask_0, spell_family_mask_1, "
                ~ "spell_family_mask_2, proc_flags, proc_ex, ppm_rate, custom_chance, cooldown_ms FROM spell_proc")())
            data.procEvents[row.get!uint(0)] = SpellProcEvent(row.get!uint(1), row.get!uint(2),
                [row.get!ulong(3), row.get!ulong(4), row.get!ulong(5)], row.get!uint(6), row.get!uint(7),
                row.get!float(8), row.get!float(9), row.get!uint(10));
        foreach (row; world.query!"SELECT spell_id, threat, multiplier, attack_power_bonus FROM spell_threat"())
            if (auto spell = data.byId.edit(row.get!uint(0)))
            {
                spell.casting.threatFlat = row.get!int(1);
                spell.casting.threatMultiplier = row.get!float(2);
                spell.casting.threatApBonus = row.get!float(3);
                spell.casting.threatRow = true;
            }
        if (!isWotlk) // (its ranks at 3.3.5a have their own)
            data.applyMeasuredThreat();
        // Marksman Hit is a scripted event delivered to the unit the DB relay selects.
        if (auto shot = data.byId.edit(12198))
            if (shot.effect[0] == SpellEffect.dummy && shot.implicitTargetA[0] == ImplicitTarget.caster)
                shot.implicitTargetA[0] = ImplicitTarget.unit;
        static if (isTbc)
            data.mapTbcTargets();
        data.collectOverrides(client is null ? null : client.extraOverrides);
        const unknown = data.forgetUnknownIds();
        if (unknown)
            warning!"%s effect, aura, target or damage class ids in spell_template name nothing 1.12 has: taken as none"(
                unknown);

        SpellChainRow[] chainRows = world.queryAs!(SpellChainRow,
            "SELECT spell_id, previous_spell_id, first_spell_id, rank, required_spell_id FROM spell_chain")();
        LearnRow[] learnRows = world.queryAs!(LearnRow, "SELECT spell_id, learned_spell_id, active FROM spell_learn_spell")();
        data.build(client, chainRows, learnRows);
        data.fillThreatRanks();
        static if (isWotlk)
        {
            import dmangos.world.spells.tooltipformula : loadFormulas;

            size_t unread;
            foreach (key, ref binding; loadFormulas(client.directory, (uint s, size_t e) => data.dealsAmount(s, e), unread))
                data.formulas[key] = binding;
            info!"%s spell effects take their amount by their tooltip's formula (%s formulas not read)"(
                data.formulas.length, unread);
        }
        info!"loaded %s spells, %s spell chain nodes, %s spell-learn links, %s spell-learn skills"(
            data.byId.length, data.chains.length, data.learnSpells.length, data.learnSkills.length);
        return data;
    }

    /// `strayItemMask`'s masks go: the auras proc on any spell of the kind their flags say.
    private void clearStrayItemMasks()
    {
        uint[] ids;
        foreach (id, ref const spell; byId)
            foreach (i; 0 .. 3)
                if (strayItemMask(spell, i))
                {
                    ids ~= id;
                    break;
                }
        foreach (id; ids)
        {
            auto spell = byId.edit(id);
            foreach (i; 0 .. 3)
                if (strayItemMask(*spell, i))
                {
                    spell.casting.affectMask[i] = 0;
                    spell.casting.affectMask3[i] = 0;
                }
        }
    }

    /**
     * 2.4.3's channel targets, as 1.12's spells name the same: a channel's tick at the unit channelled at
     * (`TARGET_UNIT_CHANNEL_TARGET`, 77: Arcane Missile) is at the enemy cast at (6); one at the channel's
     * destination (`TARGET_LOCATION_CHANNEL_TARGET_DEST`, 76: Blizzard's) takes its area (its target B, 16) as its
     * own, at the destination its caster's tick gives it (CMaNGOS-tbc `SpellTargetDefines.h`).
     */
    private void mapTbcTargets()
    {
        enum uint unitChannelTarget = 77, locationChannelTargetDest = 76;
        uint[] ids;
        foreach (id, ref const spell; byId)
            ids ~= id;
        foreach (id; ids)
        {
            auto s = byId.edit(id);
            foreach (i; 0 .. 3)
            {
                // Build 8606 target 73, CMaNGOS-tbc TARGET_LOCATION_CASTER_RANDOM_CIRCUMFERENCE.
                if (s.implicitTargetA[i] == 73 && s.effect[i] == SpellEffect.summonWild)
                {
                    s.circleSummons |= cast(ubyte)(1 << i);
                    s.implicitTargetA[i] = ImplicitTarget.locationUnitMinionPosition;
                }
                else if (s.implicitTargetA[i] == unitChannelTarget)
                    s.implicitTargetA[i] = ImplicitTarget.enemy;
                // 3.3.5a's cones: the enemies' (`TARGET_UNIT_CONE_ENEMY_104`: Cone of Cold, Dragon's Breath, Typhoon;
                // 2.4.3 gave the same spells 24) and a script's (110, 2.4.3's 60)
                else if (isWotlk && s.implicitTargetA[i] == 104)
                    s.implicitTargetA[i] = ImplicitTarget.enemiesInCone;
                else if (isWotlk && s.implicitTargetA[i] == 110)
                    s.implicitTargetA[i] = ImplicitTarget.enumUnitsScriptInCone60;
                else if (isWotlk && s.implicitTargetA[i] == 87 // TARGET_DEST_DEST, this cast's chosen position
                    && s.casting.implicitTargetB[i] == ImplicitTarget.enumUnitsScriptAoeAtDestLoc)
                    s.implicitTargetA[i] = ImplicitTarget.locationUnitPosition;
                else if (s.implicitTargetA[i] == locationChannelTargetDest)
                {
                    s.implicitTargetA[i] = s.casting.implicitTargetB[i] ? s.casting.implicitTargetB[i]
                        : ImplicitTarget.locationCasterDest;
                    s.casting.implicitTargetB[i] = ImplicitTarget.none;
                }
            }
        }
    }

    /**
     * Replaces every effect, aura type, target and damage class id that names no member with "none", so
     * that a `final switch` over one never meets a value it does not list. Returns how many there were.
     */
    /// `overrides` and `overridden`, of each spell's aura 332 (its misc value replaced by its value's spell), and
    /// of `extra` (a Forever realm's past a record's third effect: `ClientData.extraOverrides`), where both spells
    /// are there: before `forgetUnknownIds`, which takes the aura as none.
    void collectOverrides(const(uint[2][][uint]) extra = null)
    {
        enum uint overrideSpell = 332;
        foreach (id, ref const spell; byId)
            foreach (i; 0 .. 3)
                if (spell.effect[i] == SpellEffect.enchantItemTemporary && spell.miscValue[i] > 0
                        && spell.casting.procChance)
                    coatingChance[cast(uint) spell.miscValue[i]] = spell.casting.procChance;
        foreach (id, ref const spell; byId)
            foreach (i; 0 .. 3)
                if (spell.effect[i] == SpellEffect.applyAura && spell.casting.applyAuraName[i] == overrideSpell
                    && spell.miscValue[i] > 0 && spell.simpleValue(i) > 0 && cast(uint) spell.miscValue[i] in byId
                    && cast(uint) spell.simpleValue(i) in byId) // (both there: Improved Ghost Wolf's are not)
                {
                    const uint[2] pair = [cast(uint) spell.miscValue[i], cast(uint) spell.simpleValue(i)];
                    overrides[id] ~= pair;
                    overridden[cast(uint) spell.simpleValue(i)] = cast(uint) spell.miscValue[i];
                }
        foreach (giver, pairs; extra)
            foreach (pair; pairs)
                if (giver in byId && pair[0] in byId && pair[1] in byId && !overrides.get(giver, null).canFind(pair))
                {
                    overrides[giver] ~= pair;
                    overridden[pair[1]] = pair[0];
                }
    }

    /**
     * The spellbook `spells` with the spells its known ones replace put in their place (`overrides`), sorted: a
     * Forever warrior with Vanguard has its Charge usable in Defensive Stance where 1.12's Charge was.
     */
    uint[] withOverrides(const(uint)[] spells) const
    {
        import std.algorithm.sorting : sort;

        auto result = spells.dup;
        foreach (giver; spells)
            if (const pairs = giver in overrides)
                foreach (pair; *pairs)
                    foreach (ref id; result)
                        if (id == pair[0])
                            id = pair[1];
        result.sort();
        return result;
    }

    uint forgetUnknownIds()
    {
        import dmangos.world.spells.ids : knownOr;

        uint[] ids;
        foreach (id, ref const spell; byId)
            ids ~= id;
        uint unknown;
        foreach (id; ids)
        {
            auto s = byId.edit(id);
            foreach (i; 0 .. 3)
            {
                s.effect[i] = knownOr!SpellEffect(s.effect[i], unknown);
                s.implicitTargetA[i] = knownOr!ImplicitTarget(s.implicitTargetA[i], unknown);
                s.casting.implicitTargetB[i] = knownOr!ImplicitTarget(s.casting.implicitTargetB[i], unknown);
                s.casting.applyAuraName[i] = knownOr!AuraType(s.casting.applyAuraName[i], unknown);
                // Later values include Wrath auras and Forever's Spell Power Percent.
                const wrathImplemented = isWotlk && (s.casting.applyAuraName[i] == AuraType.overrideSpells
                    || s.casting.applyAuraName[i] == AuraType.shareDamagePercent
                    || s.casting.applyAuraName[i] == AuraType.setVehicleId
                    || s.casting.applyAuraName[i] == AuraType.preventPowerRegen
                    || s.casting.applyAuraName[i] == AuraType.modHealAbsorb
                    || s.casting.applyAuraName[i] == AuraType.modDamageDoneVersusAuraState
                    || s.casting.applyAuraName[i] == AuraType.modMinimumSpeed
                    || s.casting.applyAuraName[i] == AuraType.periodicHaste);
                if (s.casting.applyAuraName[i] >= 293 && s.casting.applyAuraName[i] <= 331
                    && s.casting.applyAuraName[i] != AuraType.modSpellPowerPercent && !wrathImplemented)
                {
                    s.casting.applyAuraName[i] = AuraType.none;
                    ++unknown;
                }
            }
            s.casting.dmgClass = knownOr!DamageClass(s.casting.dmgClass, unknown);
        }
        return unknown;
    }

    /// Builds the derived maps from loaded spells and table rows. Tests call this directly.
    void build(const ClientData client, const(SpellChainRow)[] chainRows, const(LearnRow)[] learnRows)
    {
        buildLearnSkills();
        buildChains(client, chainRows);
        buildLearnSpells(client, learnRows);
        spreadAffectMasks();
        fixAffectMasks(this);
    }

private:
    /**
     * `spell_affect` names a talent's first rank only; its higher ranks affect the same spells (CMaNGOS's
     * `LoadSpellAffects`, `doForHighRanks`): Fire Power rank 2 (12378) has no `EffectItemType` of its own.
     */
    void spreadAffectMasks()
    {
        foreach (id; ascending(chains.keys.dup))
        {
            const first = chains[id].first;
            if (first == id)
                continue;
            const firstSpell = first in byId;
            auto spell = byId.edit(id);
            if (firstSpell is null || spell is null)
                continue;
            foreach (i; 0 .. 3)
                if (firstSpell.casting.affectMask[i] && !spell.casting.affectMask[i])
                    spell.casting.affectMask[i] = firstSpell.casting.affectMask[i];
        }
    }

    /// Spells with a SPELL_EFFECT_SKILL effect teach that skill.
    void buildLearnSkills()
    {
        learnSkills = null;
        foreach (id; ascending(byId.keys.dup))
        {
            const entry = (id in byId);
            foreach (i; 0 .. 3)
            {
                if (entry.effect[i] != SpellEffect.skill)
                    continue;
                const node = SpellLearnSkillNode(cast(uint) entry.miscValue[i], cast(uint) entry.simpleValue(i),
                    entry.effect[i]);
                if (node.skill && node.step)
                {
                    learnSkills[id] = node;
                    break;
                }
            }
        }
    }

    /// The spell chains: talent ranks, then SkillLineAbility forward links, then `spell_chain`.
    void buildChains(const ClientData client, const(SpellChainRow)[] rows)
    {
        chains.clear();
        chainNext = null;

        foreach (talentId; ascending(client.talents.ids.dup))
        {
            const talent = client.talents.lookup(talentId);
            if (!talent.rankId[1])
                continue;
            foreach (j, spellId; talent.rankId)
            {
                if (!spellId || spell(spellId) is null)
                    continue;
                chains[spellId] = SpellChainNode(j > 0 ? talent.rankId[j - 1] : 0, talent.rankId[0],
                    cast(ubyte)(j + 1), 0);
            }
        }

        uint[uint] prevRanks; // forward spell -> its previous rank
        foreach (spellId; client.spellsWithAbilities())
        {
            if (spell(spellId) is null)
                continue;
            foreach (ability; client.abilitiesForSpell(spellId))
            {
                uint forward = ability.forwardSpellId;
                enum uint herbGatheringApprentice = 2366, herbGatheringJourneyman = 2368;
                if (spellId == herbGatheringApprentice)
                    forward = herbGatheringJourneyman;
                if (!forward || spell(forward) is null || client.abilitiesForSpell(forward).length == 0)
                    continue;
                if (forward in chains || forward in prevRanks)
                    continue;
                if (auto prevNode = spellId in chains)
                {
                    chains[forward] = SpellChainNode(spellId, prevNode.first, cast(ubyte)(prevNode.rank + 1), 0);
                    continue;
                }
                prevRanks[forward] = spellId;
            }
        }
        while (prevRanks.length)
        {
            const spellId = ascending(prevRanks.keys)[0];
            const prevId = prevRanks[spellId];
            prevRanks.remove(spellId);
            abilityChainHelper(prevRanks, spellId, prevId, 30);
        }

        foreach (row; rows)
        {
            const node = SpellChainNode(row.prev, row.first, row.rank, row.req);
            if (spell(row.spell) is null)
                continue;
            if (auto existing = row.spell in chains)
            {
                if (existing.rank == node.rank && existing.prev == node.prev && existing.first == node.first
                    && node.req)
                    existing.req = node.req;
                continue;
            }
            if ((node.prev && spell(node.prev) is null) || spell(node.first) is null)
                continue;
            if ((row.spell == node.first) != (node.rank <= 1) || (row.spell == node.first) != (node.prev == 0)
                || (node.rank <= 1) != (node.prev == 0))
                continue;
            if (node.req && spell(node.req) is null)
                continue;
            if (auto pos = client.talentSpellPos(row.spell))
            {
                if (node.rank != pos.rank + 1)
                    continue;
                if (auto talent = client.talents.lookup(pos.talentId))
                {
                    if (node.first != talent.rankId[0]
                        || (node.rank > 1 && node.prev != talent.rankId[node.rank - 2])
                        || node.req != talent.dependsOnSpell)
                        continue;
                }
            }
            chains[row.spell] = node;
        }

        foreach (id; ascending(chains.keys.dup))
        {
            const node = chains[id];
            if (node.prev)
                chainNext[node.prev] ~= id;
            if (node.req)
                chainNext[node.req] ~= id;
        }
    }

    void abilityChainHelper(const uint[uint] prevRanks, uint spellId, uint prevId, uint depth)
    {
        if (spellId in chains)
            return;
        if (auto prevNode = prevId in chains)
        {
            chains[spellId] = SpellChainNode(prevId, prevNode.first, cast(ubyte)(prevNode.rank + 1), 0);
            return;
        }
        auto before = prevId in prevRanks;
        if (before is null)
        {
            chains[prevId] = SpellChainNode(0, prevId, 1, 0);
            chains[spellId] = SpellChainNode(prevId, prevId, 2, 0);
            return;
        }
        if (depth == 0)
        {
            error!"spell chain cycle in SkillLineAbility data at spell %s"(spellId);
            return;
        }
        abilityChainHelper(prevRanks, prevId, *before, depth - 1);
        if (auto prevNode = prevId in chains)
            chains[spellId] = SpellChainNode(prevId, prevNode.first, cast(ubyte)(prevNode.rank + 1), 0);
    }

    /// The spells learned with others: `spell_learn_spell` rows, then SPELL_EFFECT_LEARN_SPELL effects.
    void buildLearnSpells(const ClientData client, const(LearnRow)[] rows)
    {
        learnSpells = null;
        foreach (row; rows)
        {
            if (spell(row.spell) is null || spell(row.learned) is null)
                continue;
            if (client.talentSpellPos(row.learned) !is null)
                continue; // talent spells are never learned this way
            learnSpells[row.spell] ~= SpellLearnSpellNode(row.learned, row.active != 0, false);
        }

        foreach (id; ascending(byId.keys.dup))
        {
            const entry = (id in byId);
            foreach (i; 0 .. 3)
            {
                if (entry.effect[i] != SpellEffect.learnSpell)
                    continue;
                const learned = entry.triggerSpell[i];
                if (spell(learned) is null)
                    continue;
                const autoLearned = entry.implicitTargetA[i] == targetUnitCasterPet
                    || client.talentSpellPos(id) !is null || entry.isPassive || entry.hasEffect(SpellEffect.skillStep);
                if (!learnsSpell(id, learned))
                    learnSpells[id] ~= SpellLearnSpellNode(learned, true, autoLearned);
            }
        }
    }

    static uint[] ascending(uint[] ids)
    {
        ids.sort();
        return ids;
    }
}

/// One `spell_chain` row.
struct SpellChainRow
{
    uint spell;
    uint prev;
    uint first;
    ubyte rank;
    uint req;
}

/// One `spell_learn_spell` row.
struct LearnRow
{
    uint spell;
    uint learned;
    uint active;
}

/// One row of `spellQuery` (flat, for `Row.as`).
struct SpellRow
{
    uint id, attributes, attributesEx, attributesEx2, stances, casterAuraState;
    int r1, r2, r3, r4, r5, r6, r7, r8;
    uint e1, e2, e3;
    int bp1, bp2, bp3;
    int bd1, bd2, bd3;
    uint t1, t2, t3;
    uint it1, it2, it3;
    int m1, m2, m3;
    uint ts1, ts2, ts3;
    uint category, recoveryTime, categoryRecoveryTime;
    int equippedItemClass, equippedItemSubClassMask;
    uint spellLevel;

    SpellInfo toInfo() const
    {
        return SpellInfo(id, attributes, attributesEx, attributesEx2, stances, casterAuraState,
            [r1, r2, r3, r4, r5, r6, r7, r8], [cast(SpellEffect) e1, cast(SpellEffect) e2, cast(SpellEffect) e3], [bp1, bp2, bp3], [bd1, bd2, bd3],
            [cast(ImplicitTarget) t1, cast(ImplicitTarget) t2, cast(ImplicitTarget) t3],
            [it1, it2, it3], [m1, m2, m3], [ts1, ts2, ts3], category, recoveryTime, categoryRecoveryTime,
            equippedItemClass, equippedItemSubClassMask, spellLevel);
    }
}

unittest
{
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : skillLineAbilityFormat;

    auto data = new SpellData;
    foreach (id; [100, 101, 102, 200, 300, 301])
        data.byId[id] = SpellInfo(id);
    data.byId.edit(300).effect[0] = SpellEffect.learnSpell;
    data.byId.edit(300).triggerSpell[0] = 301;
    data.byId.edit(200).effect[1] = SpellEffect.skill;
    data.byId.edit(200).miscValue[1] = 98;
    data.byId.edit(200).basePoints[1] = 0;
    data.byId.edit(200).baseDice[1] = 1;

    // Ranks 100 -> 101 -> 102 linked through SkillLineAbility.forward_spellid.
    auto client = new ClientData;
    const uint[][] abilities = [
        [1, 8, 100, 0, 0, 0, 0, 0, 101, 0, 0, 0, 0, 0, 0],
        [2, 8, 101, 0, 0, 0, 0, 0, 102, 0, 0, 0, 0, 0, 0],
        [3, 8, 102, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    ];
    client.skillLineAbilities = typeof(client.skillLineAbilities).parse(buildDbc(skillLineAbilityFormat, abilities),
        "SkillLineAbility.dbc");
    client.buildIndexes();
    data.build(client, null, [LearnRow(100, 200, 1)]);

    assert(data.prevInChain(101) == 100 && data.prevInChain(102) == 101 && data.prevInChain(100) == 0);
    assert(data.rank(100) == 1 && data.rank(102) == 3);
    assert(data.nextInChain(100) == [101]);
    assert(data.learnsSpell(100, 200) && data.learnedWith(300) == [SpellLearnSpellNode(301, true, false)]);
    assert(data.learnedSkill(200).skill == 98 && data.learnedSkill(200).step == 1);
}

/// `spell_affect` names a talent's first rank; its higher ranks affect the same spells.
unittest
{
    auto data = new SpellData;
    // Fire Power as the world database has it: rank 1 (11124) with `spell_affect` (11124, 0, 0x8C20017); rank 2
    // (12378) with neither an `EffectItemType1` nor a row of its own.
    foreach (id; [11124, 12378])
        data.byId[id] = SpellInfo(id);
    data.byId.edit(11124).casting.affectMask[0] = 0x8C20017;
    auto client = new ClientData;
    client.buildIndexes();
    data.build(client, [SpellChainRow(11124, 0, 11124, 1, 0), SpellChainRow(12378, 11124, 11124, 2, 0)], null);
    assert(data.spell(12378).casting.affectMask[0] == 0x8C20017, "rank 2 affects Fireball as rank 1 does");
    assert(data.spell(12378).casting.affectMask[1] == 0);
}

// Aura 332: Vanguard's (34430) Charge (34131) in rank 3's (11578) place while Vanguard is known; 1.12's without it.
unittest
{
    auto data = new SpellData;
    foreach (id; [34_430, 11_578, 34_131])
        data.byId[id] = SpellInfo(id);
    with (data.byId.edit(34_430))
    {
        effect[0] = SpellEffect.applyAura;
        casting.applyAuraName[0] = cast(AuraType) 332;
        miscValue[0] = 11_578;
        basePoints[0] = 34_130;
        baseDice[0] = 1;
    }
    data.byId[16_262] = data.spell(34_430) is null ? SpellInfo.init : *data.spell(34_430); // one to no spell
    data.byId.edit(16_262).id = 16_262;
    data.byId.edit(16_262).basePoints[0] = 99_998;
    data.collectOverrides();
    assert(data.overrides[34_430] == [[11_578u, 34_131u]] && data.overridden[34_131] == 11_578);
    assert(16_262 !in data.overrides, "a replacement not there");
    assert(data.withOverrides([34_430, 11_578, 78]) == [78, 34_131, 34_430]);
    assert(data.withOverrides([11_578, 78]) == [78, 11_578]);

    // A Forever realm's past a record's third effect (data/overrides.csv: Turn Evil's of Turn Undead's ranks), with
    // one the record has too: each once; one naming no spell, none.
    foreach (id; [10_326, 34_574])
        data.byId[id] = SpellInfo(id);
    data.overrides = null;
    data.overridden = null;
    const uint[2][][uint] extra = [34_430: [[10_326u, 34_574u], [11_578u, 34_131u], [10_326u, 99_999u]]];
    data.collectOverrides(extra);
    assert(data.overrides[34_430] == [[11_578u, 34_131u], [10_326u, 34_574u]]);
    assert(data.overridden[34_574] == 10_326 && data.overridden[34_131] == 11_578);
}
