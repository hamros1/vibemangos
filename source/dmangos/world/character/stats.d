/**
 * A player's derived numbers: stats with item bonuses, health and mana,
 * armor and resistances, attack power, weapon damage and swing times.
 *
 * Auras and talents are not applied yet, so this is what a character has
 * with its gear and nothing else. Crit, dodge, parry and block chances come
 * from `meleeChances`.
 */
module dmangos.world.character.stats;

import dmangos.world.character.enchantments : EnchantmentBonus;

import std.algorithm.comparison : max, min;
import std.math : round;
import std.traits : EnumMembers;
import dmangos.clientversion : isTbc, isWotlk;

public import dmangos.world.core.defines : Power, Stat;
import dmangos.world.core.defines;
import dmangos.world.data.worlddata : ItemTemplate, LevelStats, ClassLevelStats, WorldData;

/// The kinds of weapon attack.
enum AttackType
{
    mainHand,
    offHand,
    ranged,
}

/// Item stat types (`item_template`'s `stat_type*`) that change stats.
private enum : uint
{
    itemModMana = 0,
    itemModHealth = 1,
    itemModAgility = 3,
    itemModStrength = 4,
    itemModIntellect = 5,
    itemModSpirit = 6,
    itemModStamina = 7,
    // 3.3.5a's (the client's `s_itemModTokens`), which 2.4.3's items gave by equip spells instead. 41 and 42 (healing,
    // spell damage done) are left out, as TrinityCore leaves them: replaced by spell power, on one item each.
    itemModAttackPower = 38,       /// melee and ranged
    itemModRangedAttackPower = 39,
    itemModManaRegeneration = 43,  /// mana every 5 seconds, casting or not
    itemModSpellPower = 45,        /// spell damage and healing alike
    itemModHealthRegeneration = 46, /// health every 5 seconds, in combat too
    itemModSpellPenetration = 47,  /// the target's resistances its spells ignore
    itemModBlockValue = 48,        /// to the shield's block value
}

/**
 * 2.4.3's combat ratings (`CombatRating`, CMaNGOS-tbc `Unit.h`): the index of each in `PLAYER_FIELD_COMBAT_RATING_1`
 * and in `PlayerStats.ratings`.
 */
enum CombatRating : ubyte
{
    weaponSkill, defenseSkill, dodge, parry, block, hitMelee, hitRanged, hitSpell, critMelee, critRanged, critSpell,
    hitTakenMelee, hitTakenRanged, hitTakenSpell, critTakenMelee, critTakenRanged, critTakenSpell, hasteMelee,
    hasteRanged, hasteSpell, weaponSkillMainhand, weaponSkillOffhand, weaponSkillRanged, expertise,
    armorPenetration, /// 3.3.5a's only (the client's `GetArmorPenetration` reads rating 24)
}

/// ditto: how many (3.3.5a's 25; 2.4.3's 24, without armor penetration)
enum uint combatRatings = isWotlk ? CombatRating.max + 1 : CombatRating.max;

/**
 * An item's (or an enchantment's) stat of `type` adds `value` to the ratings it is (2.4.3's types 12 to 37:
 * CMaNGOS-tbc `Player::_ApplyItemBonuses`; the hit and crit ratings are melee's and ranged's, resilience every crit
 * taken). Other types add none.
 */
void addItemRating(ref int[combatRatings] ratings, uint type, int value) pure nothrow @nogc @safe
{
    with (CombatRating) switch (type)
    {
    case 12: ratings[defenseSkill] += value; break;
    case 13: ratings[dodge] += value; break;
    case 14: ratings[parry] += value; break;
    case 15: ratings[block] += value; break;
    case 16: ratings[hitMelee] += value; break;
    case 17: ratings[hitRanged] += value; break;
    case 18: ratings[hitSpell] += value; break;
    case 19: ratings[critMelee] += value; break;
    case 20: ratings[critRanged] += value; break;
    case 21: ratings[critSpell] += value; break;
    case 22: ratings[hitTakenMelee] += value; break;
    case 23: ratings[hitTakenRanged] += value; break;
    case 24: ratings[hitTakenSpell] += value; break;
    case 25: ratings[critTakenMelee] += value; break;
    case 26: ratings[critTakenRanged] += value; break;
    case 27: ratings[critTakenSpell] += value; break;
    case 28: ratings[hasteMelee] += value; break;
    case 29: ratings[hasteRanged] += value; break;
    case 30: ratings[hasteSpell] += value; break;
    // 3.3.5a: hit, crit and haste rating serve spells too (patch 3.0.2: "now modify both melee attacks and spells")
    case 31:
        ratings[hitMelee] += value;
        ratings[hitRanged] += value;
        static if (isWotlk)
            ratings[hitSpell] += value;
        break;
    case 32:
        ratings[critMelee] += value;
        ratings[critRanged] += value;
        static if (isWotlk)
            ratings[critSpell] += value;
        break;
    case 33: ratings[hitTakenMelee] += value; ratings[hitTakenRanged] += value; ratings[hitTakenSpell] += value; break;
    case 34, 35: ratings[critTakenMelee] += value; ratings[critTakenRanged] += value; ratings[critTakenSpell] += value; break;
    case 36:
        ratings[hasteMelee] += value;
        ratings[hasteRanged] += value;
        static if (isWotlk)
            ratings[hasteSpell] += value;
        break;
    case 37: ratings[expertise] += value; break;
    case 44: // 3.3.5a's armor penetration rating
        static if (isWotlk)
            ratings[armorPenetration] += value;
        break;
    default: break;
    }
}

unittest
{
    int[combatRatings] r;
    addItemRating(r, 35, 10); // resilience
    addItemRating(r, 31, 5);  // hit
    assert(r[CombatRating.critTakenSpell] == 10 && r[CombatRating.hitMelee] == 5 && r[CombatRating.hitSpell] == 0);
}

private enum uint baseAttackTime = 2000;
private enum float baseMinDamage = 1, baseMaxDamage = 2;
private enum float offHandDamagePct = 0.5f; // the off hand deals half damage

/// A weapon's damage range.
struct DamageRange
{
    float min = 0;
    float max = 0;
}

/// Everything `computeStats` derives.
struct PlayerStats
{
    float[5] stats = 0;          /// totals, `UNIT_FIELD_STAT0..4`
    float[5] positiveBonus = 0;  /// from gear, `PLAYER_FIELD_POSSTAT0..4`
    float[5] negativeBonus = 0;  /// `PLAYER_FIELD_NEGSTAT0..4`
    uint maxHealth;
    uint[5] maxPower;            /// by `Power`
    uint baseHealth;
    uint baseMana;
    int[7] resistances;          /// armor, then holy .. arcane
    int attackPower;
    int rangedAttackPower;
    uint[3] attackTime = baseAttackTime; /// by `AttackType`, milliseconds
    DamageRange[3] damage;       /// by `AttackType`
    int[combatRatings] ratings;  /// 2.4.3's combat ratings (`CombatRating`): gear's, enchantments' and auras'
    int spellPower;              /// 3.3.5a: gear's and enchantments' spell power (`itemModSpellPower`)
    int manaPer5;                /// 3.3.5a: gear's and enchantments' mana every 5 seconds (`itemModManaRegeneration`)
    int healthPer5;              /// 3.3.5a: ditto health, in combat too (`itemModHealthRegeneration`)
    int spellPenetration;        /// 3.3.5a: ditto resistance its spells ignore (`itemModSpellPenetration`)
    int blockValue;              /// 3.3.5a: ditto block value, beside the shield's (`itemModBlockValue`)
}

/// What `computeStats` needs about a character.
struct StatInputs
{
    ubyte race;
    ubyte classId;
    uint level;
    ubyte form;          /// the shapeshift form (`UNIT_FIELD_BYTES_1`'s third byte; 0: none)
    uint predatoryStrikes; /// 2.4.3: Predatory Strikes' share of the level as attack power (0, 50, 100, 150)
    uint predatoryWeapon;  /// 3.3.5a: Predatory Strikes' share of the weapon's attack power (its `$s2`)
    LevelStats levelStats;
    ClassLevelStats classStats;
    const(ItemTemplate)*[equipmentSlotEnd] equipment; /// null where nothing is equipped
    AuraMods auras;      /// what auras add (`dmangos.world.spells.auras`)
    EnchantmentBonus enchantments; /// what the worn items' enchantments add (`dmangos.world.character.enchantments`)
    const(ItemTemplate)* ammo; /// the ammunition set (`PLAYER_AMMO_ID`); null if none
}

/// An item's or an enchantment's stat of `type`: 3.3.5a's attack power (`attackPower`, melee and ranged) and on,
/// or a rating.
private void addGearStat(ref PlayerStats result, ref float[2] attackPower, uint type, float value) pure nothrow @nogc @safe
{
    switch (type)
    {
    case itemModAttackPower: attackPower[] += value; break;
    case itemModRangedAttackPower: attackPower[1] += value; break;
    case itemModManaRegeneration: result.manaPer5 += cast(int) value; break;
    case itemModSpellPower: result.spellPower += cast(int) value; break;
    case itemModHealthRegeneration: result.healthPer5 += cast(int) value; break;
    case itemModSpellPenetration: result.spellPenetration += cast(int) value; break;
    case itemModBlockValue: result.blockValue += cast(int) value; break;
    default: addItemRating(result.ratings, type, cast(int) value); break;
    }
}

/**
 * The damage per second the ammunition `ammo` adds to `weapon`'s shots: its own damage, if it is a
 * projectile that fits the weapon (arrows a bow or crossbow, bullets a gun); else none
 * (CMaNGOS `Player::_ApplyAmmoBonuses`, `CheckAmmoCompatibility`).
 */
DamageRange ammoDps(const(ItemTemplate)* weapon, const(ItemTemplate)* ammo) pure nothrow @nogc @safe
{
    enum uint projectile = 6, arrow = 2, bullet = 3, bow = 2, gun = 3, crossbow = 18;
    if (weapon is null || ammo is null || weapon.itemClass != ItemClass.weapon || ammo.itemClass != projectile)
        return DamageRange(0, 0);
    const fits = weapon.subClass == bow || weapon.subClass == crossbow ? ammo.subClass == arrow
        : weapon.subClass == gun ? ammo.subClass == bullet : false;
    return fits ? DamageRange(ammo.details.damage[0].min, ammo.details.damage[0].max) : DamageRange(0, 0);
}

/// What a player's auras add to its stats (`SPELL_AURA_MOD_STAT`, `MOD_RESISTANCE`, `MOD_ATTACK_POWER`, ...).
struct AuraMods
{
    float[5] stats = 0;          /// `MOD_STAT`
    float[5] statPercent = 0;    /// `MOD_PERCENT_STAT`: percent more of each
    float[7] resistances = 0;    /// `MOD_RESISTANCE`: armor, then holy .. arcane
    float attackPower = 0;       /// `MOD_ATTACK_POWER`
    float rangedAttackPower = 0; /// `MOD_RANGED_ATTACK_POWER`
    float health = 0;            /// `MOD_INCREASE_HEALTH`
    float[5] power = 0;          /// `MOD_INCREASE_ENERGY` by power (Vigor: "Increases your maximum Energy by $s1")
    // Multipliers (how percentages of one kind stack: `AuraSet.multiplier`).
    float[5] statTotal = 1;      /// `MOD_TOTAL_STAT_PERCENTAGE`: each stat's total
    float[7] resistanceBase = 1; /// `MOD_BASE_RESISTANCE_PCT`: armor and resistances from items
    float[7] resistanceTotal = 1; /// `MOD_RESISTANCE_PCT`: the totals
    float healthBase = 1;        /// `MOD_BASE_HEALTH_PCT` (3.3.5a's Endurance)
    float healthTotal = 1;       /// `MOD_INCREASE_HEALTH_PERCENT`
    float[5] powerTotal = 1;     /// `MOD_INCREASE_ENERGY_PERCENT`, by `Power`
    float attackPowerTotal = 1;  /// `MOD_ATTACK_POWER_PCT`
    float offHandDamage = 1;     /// `MOD_OFFHAND_DAMAGE_PCT`
    float[3] attackTime = 1;     /// haste and slows by `AttackType` (`AuraSet.attackTimeFactor`)
    float armorFromIntellect = 0; /// `MOD_RESISTANCE_OF_STAT_PERCENT` (Arcane Resilience): percent of intellect as armor
    float[5] attackPowerOfStat = 0; /// `MOD_ATTACK_POWER_OF_STAT_PERCENT` (268): percent of each stat as melee attack power
    float[5] rangedAttackPowerOfStat = 0; /// `MOD_RANGED_ATTACK_POWER_OF_STAT_PERCENT` (212): ditto, ranged
    float armorPerAttackPower = 0; /// 3.3.5a's `MOD_ATTACK_POWER_OF_ARMOR` (285): a melee attack power point for each so much armor
    float rangedAttackPowerTotal = 1; /// `MOD_RANGED_ATTACK_POWER_PCT` (167: Trueshot Aura)
    int[combatRatings] ratings;  /// 2.4.3's `MOD_RATING` (189), by `CombatRating`
}

/// A player's derived numbers: its level's base stats with what its gear and `input`'s other bonuses add.
PlayerStats computeStats(const ref StatInputs input) pure nothrow @safe
in (input.level > 0)
out (result; result.maxHealth >= 1, "a living character has at least one health point")
{
    PlayerStats result;
    result.baseHealth = input.classStats.baseHealth;
    result.baseMana = input.classStats.baseMana;
    foreach (i; 0 .. 5)
        result.stats[i] = input.levelStats.stats[i];

    float healthMod = 0, manaMod = 0, armor = 0;
    float[2] gearAttackPower = 0; // melee, ranged
    float[6] resistance = 0;
    foreach (item; input.equipment)
    {
        if (item is null)
            continue;
        foreach (stat; item.details.stats)
        {
            const value = float(stat.value);
            if (value == 0)
                continue;
            switch (stat.type)
            {
            case itemModMana:
                manaMod += value;
                break;
            case itemModHealth:
                healthMod += value;
                break;
            case itemModAgility:
                addStatBonus(result, Stat.agility, value);
                break;
            case itemModStrength:
                addStatBonus(result, Stat.strength, value);
                break;
            case itemModIntellect:
                addStatBonus(result, Stat.intellect, value);
                break;
            case itemModSpirit:
                addStatBonus(result, Stat.spirit, value);
                break;
            case itemModStamina:
                addStatBonus(result, Stat.stamina, value);
                break;
            default:
                addGearStat(result, gearAttackPower, stat.type, value);
                break;
            }
        }
        armor += item.details.armor * input.auras.resistanceBase[0];
        foreach (i, value; item.details.resistances)
            resistance[i] += value * input.auras.resistanceBase[i + 1];
    }

    // Enchantments: stats, health and mana, resistances (armor first).
    with (input.enchantments)
    {
        manaMod += mods[itemModMana];
        healthMod += mods[itemModHealth];
        addStatBonus(result, Stat.agility, mods[itemModAgility]);
        addStatBonus(result, Stat.strength, mods[itemModStrength]);
        addStatBonus(result, Stat.intellect, mods[itemModIntellect]);
        addStatBonus(result, Stat.spirit, mods[itemModSpirit]);
        addStatBonus(result, Stat.stamina, mods[itemModStamina]);
        foreach (type; 12 .. mods.length)
            if (mods[type] != 0)
                addGearStat(result, gearAttackPower, cast(uint) type, mods[type]);
        armor += resistances[0];
        foreach (i; 1 .. 7)
            resistance[i - 1] += resistances[i];
    }

    result.ratings[] += input.auras.ratings[];
    // Auras: flat stats, then percentages of the totals.
    foreach (i; 0 .. 5)
    {
        if (input.auras.stats[i] != 0)
            addStatBonus(result, cast(Stat) i, input.auras.stats[i]);
        if (input.auras.statPercent[i] != 0)
            addStatBonus(result, cast(Stat) i, result.stats[i] * input.auras.statPercent[i] / 100);
        if (input.auras.statTotal[i] != 1)
            addStatBonus(result, cast(Stat) i, result.stats[i] * (input.auras.statTotal[i] - 1));
    }
    healthMod += input.auras.health;
    manaMod += input.auras.power[Power.mana];
    armor += input.auras.resistances[0];
    foreach (i; 0 .. 6)
        resistance[i] += input.auras.resistances[i + 1];

    // Maximum health and power
    result.maxHealth = cast(uint) max(round((healthMod + result.baseHealth * input.auras.healthBase
        + healthBonusFromStamina(result.stats[Stat.stamina])) * input.auras.healthTotal), 1);
    if (result.baseMana > 0)
        result.maxPower[Power.mana] = cast(uint) max(round((manaMod + result.baseMana
            + manaBonusFromIntellect(result.stats[Stat.intellect])) * input.auras.powerTotal[Power.mana]), 0);
    result.maxPower[Power.rage] = cast(uint) round(1000 * input.auras.powerTotal[Power.rage]);
    result.maxPower[Power.energy] = cast(uint) round((100 + input.auras.power[Power.energy])
        * input.auras.powerTotal[Power.energy]);

    // Armor and resistances
    result.resistances[0] = cast(int)((armor + result.stats[Stat.agility] * 2
        + result.stats[Stat.intellect] * input.auras.armorFromIntellect / 100) * input.auras.resistanceTotal[0]);
    foreach (i; 0 .. 6)
        result.resistances[i + 1] = cast(int)(resistance[i] * input.auras.resistanceTotal[i + 1]);

    // Attack power and damage
    // (Gear's attack power counts as the auras' does: TrinityCore's `ITEM_MOD_ATTACK_POWER`, a `TOTAL_VALUE` modifier)
    // (a stat's share and armor's: TrinityCore 3.3.5 `UpdateAttackPowerAndDamage`, the cores' estimate of the order)
    float[2] fromStats = 0;
    foreach (i; 0 .. 5)
    {
        fromStats[0] += result.stats[i] * input.auras.attackPowerOfStat[i] / 100;
        fromStats[1] += result.stats[i] * input.auras.rangedAttackPowerOfStat[i] / 100;
    }
    if (input.auras.armorPerAttackPower > 0)
        fromStats[0] += result.resistances[0] / input.auras.armorPerAttackPower;
    result.attackPower = cast(int)((meleeAttackPower(input.classId, input.level, result.stats, input.form) + input.auras.attackPower
        + gearAttackPower[0] + feralAttackPower(input) + fromStats[0]) * input.auras.attackPowerTotal);
    result.rangedAttackPower = cast(int)((rangedAttackPower(input.classId, input.level, result.stats)
        + input.auras.rangedAttackPower + gearAttackPower[1] + fromStats[1]) * input.auras.rangedAttackPowerTotal);
    foreach (type; EnumMembers!AttackType)
        weaponDamage(input, type, result);
    return result;
}

/**
 * 3.3.5a: a druid's attack power in Cat, Bear, Dire Bear and Moonkin Form from its main-hand weapon's damage a second
 * (patch 3.0.2's "feral attack power" on the tooltip): 14 a point of it above 54.8, from staves, maces, polearms,
 * daggers and fist weapons (`ItemSubClassMask` 0x02A5F3) (TrinityCore 3.3.5 `ItemTemplate::getFeralBonus`: the cores'
 * estimate of the numbers). None before.
 */
float feralAttackPower(const ref StatInputs input) pure nothrow @nogc @safe
{
    // 2.4.3's Predatory Strikes: "Increases your melee attack power in Cat, Bear, Dire Bear and Moonkin Forms by $s1%
    // of your level" (its tooltip; the spell its cores cast for it, 24868, is in no 2.4.3 Spell.dbc)
    static if (isTbc && !isWotlk)
    {
        enum ubyte cat = 1, bear = 5, direBear = 8, moonkin = 31;
        if (input.form != cat && input.form != bear && input.form != direBear && input.form != moonkin)
            return 0;
        return input.level * input.predatoryStrikes / 100.0f;
    }
    else static if (isWotlk)
    {
        enum ubyte cat = 1, bear = 5, direBear = 8, moonkin = 31;
        if (input.classId != PlayerClass.druid
                || (input.form != cat && input.form != bear && input.form != direBear && input.form != moonkin))
            return 0;
        // Predatory Strikes: "Increases your melee attack power in Cat, Bear and Dire Bear Forms by $s1% of your level
        // and $s2% of any attack power on your equipped weapon" (its tooltip): the feral share and the weapon's own
        const fromLevel = input.form == moonkin ? 0 : input.level * input.predatoryStrikes / 100.0f;
        const weapon = input.equipment[equipmentSlotMainhand];
        if (weapon is null || weapon.itemClass != ItemClass.weapon || weapon.subClass >= 32
                || !((1u << weapon.subClass) & 0x02A5F3) || weapon.details.delay == 0)
            return fromLevel;
        const damage = weapon.details.damage[0];
        const dps = (damage.min + damage.max) / 2 / (weapon.details.delay / 1000.0f);
        const bonus = max(cast(int)(dps * 14.0f) - 767, 0);
        if (input.form == moonkin)
            return bonus;
        int weaponPower;
        foreach (stat; weapon.details.stats)
            if (stat.type == itemModAttackPower)
                weaponPower += stat.value;
        return bonus + fromLevel + (bonus + weaponPower) * input.predatoryWeapon / 100.0f;
    }
    else
        return 0;
}

/**
 * A druid's form talents into `input`, by the ranks it `knows`. 2.4.3's Predatory Strikes: its ranks' `$s1` of the
 * level (50, 100, 150). 3.3.5a's (no spell of 3.3.5a's has their form parts): Predatory Strikes' level `$s1%` and its
 * weapon's `$s2%`; Heart of the Wild: "while in Bear or Dire Bear Form your Stamina is increased by $s3% and while in
 * Cat Form your attack power is increased by $s2%" (its tooltip; its `$s2` for both, 3.3.5a's ranks lacking an
 * effect 3), on the auras' totals. After the auras' are in `input`.
 */
void feralTalents(const WorldData world, ref StatInputs input, scope bool delegate(uint) knows)
{
    static immutable uint[] predatoryStrikes = [16_972, 16_974, 16_975], heartOfTheWild = [17_003, 17_004, 17_005,
        17_006, 24_894];
    static if (isTbc && !isWotlk)
        foreach (rank; [[16_972u, 50u], [16_974u, 100u], [16_975u, 150u]]) // (its ranks' `$s1`)
            if (knows(rank[0]))
                input.predatoryStrikes = rank[1];
    static if (isWotlk)
    {
        foreach (rank; predatoryStrikes)
            if (knows(rank))
                if (const talent = world.spells.spell(rank))
                {
                    input.predatoryStrikes = talent.simpleValue(0);
                    input.predatoryWeapon = talent.simpleValue(1);
                }
        enum ubyte cat = 1, bear = 5, direBear = 8;
        foreach (rank; heartOfTheWild)
            if (knows(rank))
                if (const talent = world.spells.spell(rank))
                {
                    const factor = 1 + talent.simpleValue(1) / 100.0f;
                    if (input.form == bear || input.form == direBear)
                        input.auras.statTotal[Stat.stamina] *= factor;
                    else if (input.form == cat)
                        input.auras.attackPowerTotal *= factor;
                }
    }
}

/// Health from stamina: the first 20 points give 1 health each, the rest 10.
float healthBonusFromStamina(float stamina) pure nothrow @nogc @safe
{
    const base = min(stamina, 20.0f);
    return base + (stamina - base) * 10.0f;
}

/// Mana from intellect: the first 20 points give 1 mana each, the rest 15.
float manaBonusFromIntellect(float intellect) pure nothrow @nogc @safe
{
    const base = min(intellect, 20.0f);
    return base + (intellect - base) * 15.0f;
}

private void addStatBonus(ref PlayerStats result, Stat stat, float value) pure nothrow @nogc @safe
{
    result.stats[stat] += value;
    if (value > 0)
        result.positiveBonus[stat] += value;
    else
        result.negativeBonus[stat] += value;
}

private float meleeAttackPower(ubyte classId, uint level, const float[5] s, ubyte form = 0) pure nothrow @nogc @safe
{
    enum ubyte catForm = 1;
    const l = float(level);
    switch (classId)
    {
    case PlayerClass.warrior:
    case PlayerClass.paladin:
        return l * 3 + s[Stat.strength] * 2 - 20;
    case PlayerClass.druid: // none by its level (1.12); in Cat Form agility too (the tooltip: "40 plus Agility")
        return s[Stat.strength] * 2 - 20 + (form == catForm ? s[Stat.agility] : 0);
    case PlayerClass.rogue:
    case PlayerClass.hunter:
        return l * 2 + s[Stat.strength] + s[Stat.agility] - 20;
    case PlayerClass.shaman: // (3.3.5a: strength and agility, as a rogue's: the cores' estimate, TrinityCore)
        return l * 2 + s[Stat.strength] * (isWotlk ? 1 : 2)
            + (isWotlk ? s[Stat.agility] : 0) - 20;
    case 6: // 3.3.5a's Death Knight: a warrior's (the cores' estimate, TrinityCore)
        return isWotlk ? l * 3 + s[Stat.strength] * 2 - 20 : 0;
    case PlayerClass.mage:
    case PlayerClass.priest:
    case PlayerClass.warlock:
        return s[Stat.strength] - 10;
    default:
        return 0;
    }
}

private float rangedAttackPower(ubyte classId, uint level, const float[5] s) pure nothrow @nogc @safe
{
    const l = float(level);
    switch (classId)
    {
    case PlayerClass.hunter:
        // Patch 2.0.1: "1 Agility will now grant 1 Ranged Attack Power" (1.12: 2)
        static if (isTbc)
            return l * 2 + s[Stat.agility] - 10;
        else
            return l * 2 + s[Stat.agility] * 2 - 10;
    case PlayerClass.rogue:
    case PlayerClass.warrior:
        return l + s[Stat.agility] - 10;
    default:
        return s[Stat.agility] - 10;
    }
}

/// Physical weapon damage, without auras; a ranged weapon's with its ammunition's damage per second times its
/// speed (CMaNGOS `Player::CalculateMinMaxDamage`).
private void weaponDamage(const ref StatInputs input, AttackType type, ref PlayerStats result) pure nothrow @safe
{
    static immutable ubyte[3] slots = [equipmentSlotMainhand, equipmentSlotOffhand, equipmentSlotRanged];
    const weapon = input.equipment[slots[type]];
    const isWeapon = weapon !is null && weapon.itemClass == ItemClass.weapon;
    // The off hand only fights with a weapon in it; a ranged slot without one has no damage.
    if (!isWeapon && type != AttackType.mainHand)
        return;

    float weaponMin = baseMinDamage, weaponMax = baseMaxDamage;
    if (isWeapon)
    {
        weaponMin = weapon.details.damage[0].min;
        weaponMax = weapon.details.damage[0].max;
        if (weapon.details.delay)
            result.attackTime[type] = weapon.details.delay;
    }
    const attackPower = type == AttackType.ranged ? result.rangedAttackPower : result.attackPower;
    const fromAttackPower = max(attackPower, 0) / 14.0f * (result.attackTime[type] / 1000.0f);
    weaponMin += input.enchantments.damage[type];
    weaponMax += input.enchantments.damage[type];
    if (type == AttackType.ranged && isWeapon)
    {
        const ammo = ammoDps(weapon, input.ammo), speed = result.attackTime[type] / 1000.0f;
        weaponMin += ammo.min * speed;
        weaponMax += ammo.max * speed;
    }
    const pct = type == AttackType.offHand ? offHandDamagePct * input.auras.offHandDamage : 1.0f;
    result.damage[type] = DamageRange(max((fromAttackPower + weaponMin) * pct, 0.0f),
        max((fromAttackPower + weaponMax) * pct, 0.0f));
    // Haste and slows change how often it swings, not what a swing deals (that by the weapon's own speed).
    result.attackTime[type] = cast(uint)(result.attackTime[type] * input.auras.attackTime[type]);
}

unittest
{
    import std.math : isClose;

    // A level 1 human warrior (23 str, 20 agi, 22 sta, 20 int, 21 spi; 20 base health) with a
    // 2.3-second 2-5 sword and a 3-armor, +1 stamina shirt.
    auto sword = ItemTemplate.display(1542, 21);
    sword.itemClass = 2;
    sword.details.delay = 2300;
    sword.details.damage[0].min = 2;
    sword.details.damage[0].max = 5;
    auto shirt = ItemTemplate.display(9891, 4);
    shirt.details.armor = 3;
    shirt.details.stats[0].type = 7;
    shirt.details.stats[0].value = 1;

    StatInputs input;
    input.race = 1;
    input.classId = PlayerClass.warrior;
    input.level = 1;
    input.levelStats = LevelStats([23, 20, 22, 20, 21]);
    input.classStats = ClassLevelStats(20, 0);
    input.equipment[equipmentSlotMainhand] = &sword;
    input.equipment[4] = &shirt;

    const s = computeStats(input);
    assert(s.stats == [23.0f, 20, 23, 20, 21] && s.positiveBonus[Stat.stamina] == 1);
    assert(s.maxHealth == 20 + 20 + 3 * 10, "base health, then 20 + 10 per stamina point over 20");
    assert(s.maxPower[Power.mana] == 0 && s.maxPower[Power.rage] == 1000 && s.maxPower[Power.energy] == 100);
    assert(s.resistances[0] == 3 + 40, "item armor plus twice the agility");
    assert(s.attackPower == 3 + 46 - 20 && s.rangedAttackPower == 1 + 20 - 10);
    assert(s.attackTime[AttackType.mainHand] == 2300 && s.attackTime[AttackType.offHand] == 2000);
    const fromAp = 29 / 14.0f * 2.3f;
    assert(isClose(s.damage[AttackType.mainHand].min, fromAp + 2)
        && isClose(s.damage[AttackType.mainHand].max, fromAp + 5));
    assert(s.damage[AttackType.offHand] == DamageRange.init && s.damage[AttackType.ranged] == DamageRange.init);

    // A mage: mana from intellect, unarmed damage, caster attack power.
    StatInputs mage;
    mage.classId = PlayerClass.mage;
    mage.level = 1;
    mage.levelStats = LevelStats([20, 20, 20, 23, 22]);
    mage.classStats = ClassLevelStats(32, 100);
    const m = computeStats(mage);
    assert(m.maxPower[Power.mana] == 100 + 20 + 3 * 15 && m.maxHealth == 32 + 20);
    assert(m.attackPower == 10 && isClose(m.damage[AttackType.mainHand].min, 10 / 14.0f * 2 + 1));
}

// Percentages of totals (talents, Blessing of Kings): they multiply; the items' armor alone is the base.
unittest
{
    import std.math : isClose;

    auto chest = ItemTemplate.display(1, 5);
    chest.details.armor = 100;
    auto dagger = ItemTemplate.display(2, 13);
    dagger.itemClass = 2;
    dagger.details.delay = 2000;
    dagger.details.damage[0].min = 10;
    dagger.details.damage[0].max = 10;
    StatInputs input;
    input.classId = PlayerClass.rogue;
    input.level = 1;
    input.levelStats = LevelStats([20, 20, 100, 20, 20]);
    input.classStats = ClassLevelStats(100, 0);
    input.equipment[4] = &chest;
    input.equipment[equipmentSlotOffhand] = &dagger;
    const plain = computeStats(input);

    input.auras.statTotal[Stat.stamina] = 1.1f * 1.2f; // Kings and Heart of the Wild: 32%, not 30%
    input.auras.resistanceBase[0] = 1.1f;            // Toughness: the items' armor only
    input.auras.healthTotal = 1.05f;
    input.auras.powerTotal[Power.energy] = 1.1f;
    input.auras.offHandDamage = 1.1f;                // Dual Wield Specialization
    const s = computeStats(input);
    assert(isClose(s.stats[Stat.stamina], 132.0f) && isClose(s.positiveBonus[Stat.stamina], 32.0f, 1e-4));
    assert(s.resistances[0] == plain.resistances[0] + 10, "a tenth more of the chest's 100, none of the agility's");
    assert(s.maxHealth == cast(uint) round((100 + healthBonusFromStamina(132)) * 1.05f));
    assert(s.maxPower[Power.energy] == 110);
    assert(isClose(s.damage[AttackType.offHand].min, plain.damage[AttackType.offHand].min * 1.1f));

    input.auras.healthBase = 1.05f; // Endurance: the class's own health only
    assert(computeStats(input).maxHealth == cast(uint) round((105 + healthBonusFromStamina(132)) * 1.05f));
}

/// 3.3.5a's gear stats: attack power (melee and ranged, before the attack power multiplier, as an aura's), ranged
/// attack power, spell power, mana and health every 5 seconds, spell penetration, block value; an enchantment's alike.
unittest
{
    import dmangos.world.data.worlddata : ItemStat;

    auto ring = ItemTemplate.display(1, 11);
    ring.details.stats[0] = ItemStat(38, 40);
    ring.details.stats[1] = ItemStat(39, 10);
    ring.details.stats[2] = ItemStat(45, 25);
    ring.details.stats[3] = ItemStat(43, 6);
    ring.details.stats[4] = ItemStat(46, 4);
    ring.details.stats[5] = ItemStat(47, 12);
    ring.details.stats[6] = ItemStat(48, 20);
    StatInputs input;
    input.classId = PlayerClass.rogue;
    input.level = 1;
    input.levelStats = LevelStats([20, 20, 20, 20, 20]);
    input.classStats = ClassLevelStats(100, 0);
    const plain = computeStats(input);
    input.equipment[10] = &ring;
    input.auras.attackPowerTotal = 1.1f;
    input.enchantments.mods[45] = 5;
    const s = computeStats(input);
    assert(s.attackPower == cast(int)((plain.attackPower + 40) * 1.1f), "the ring's 40, then the tenth more");
    assert(s.rangedAttackPower == plain.rangedAttackPower + 50, "40 of attack power and 10 of ranged");
    assert(s.spellPower == 30 && s.manaPer5 == 6, "the ring's 25 and the enchantment's 5; its 6 mana");
    assert(plain.spellPower == 0 && plain.manaPer5 == 0);
    assert(s.healthPer5 == 4 && s.spellPenetration == 12 && s.blockValue == 20, "health, spell penetration, block");
}

/**
 * A player's own melee chances (crit, dodge, parry, block) and shield block value: what the combat
 * rolls use, and what the character sheet shows, which adds
 * the weapon or defense skill against a target of the same level.
 */
struct MeleeChances
{
    float crit = 0, rangedCrit = 0, dodge = 0, parry = 0, block = 0; /// what the rolls use
    float auraCrit = 0, auraRangedCrit = 0; /// the part of `crit` and `rangedCrit` auras give
    float critShown = 0, rangedCritShown = 0, dodgeShown = 0, parryShown = 0, blockShown = 0; /// the fields
    uint shieldBlock;            /// the shield's block value
    bool canParry, canBlock;     /// the Parry and Block spells are known
}

/// What `meleeChances` needs.
struct ChanceInputs
{
    ubyte classId;
    uint level;
    float agility = 0, strength = 0;
    uint mainHandSkill, rangedSkill, defenseSkill; /// current values
    bool canParry, canBlock;
    uint shieldBlock;            /// the worn shield's block value; 0 without one
    float auraCrit = 0, auraRangedCrit = 0; /// what auras add to melee and ranged crit (`MOD_CRIT_PERCENT`, by weapon)
    float auraDodge = 0, auraParry = 0, auraBlock = 0; /// `MOD_DODGE_PERCENT`, `MOD_PARRY_PERCENT`, `MOD_BLOCK_PERCENT`
    /// 2.4.3's game tables (`GameTables.meleeCrit` and `meleeCritBase`) for this class and level: crit per agility
    /// point and the class's base crit, as fractions; 0 without them (1.12, whose fit is `agilityPerPercent`)
    float critPerAgility = 0, critBase = 0;
    float shieldBlockPercent = 1; /// Multiplier from MOD_SHIELD_BLOCKVALUE_PCT.
    int flatBlock; /// Flat bonuses to the amount blocked.
    /// 3.3.5a's diminished parts: the agility a character is made with at its level (the rest is diminished), and
    /// the dodge, parry and defense its ratings give (`auraDodge`, `auraParry` and `defenseSkill` hold them as well)
    float baseAgility = 0, dodgeFromRating = 0, parryFromRating = 0, defenseFromRating = 0;
}

/**
 * 3.3.5a's avoidance after diminishing returns (patch 3.0.2): of what bonus agility, dodge and parry rating and
 * defense rating give (`x`), `c·x / (x + c·k)`; the rest as it is. The cap `c` and `k` by class (TrinityCore 3.3.5
 * `CalculateDiminishingReturns`: the cores' estimate).
 */
float diminished(ubyte classId, float x, bool parry) pure nothrow @nogc @safe
{
    static immutable float[12] k = [0, 0.956f, 0.956f, 0.988f, 0.988f, 0.983f, 0.956f, 0.988f, 0.983f, 0.983f, 0,
        0.972f];
    static immutable float[12] dodgeCap = [0, 88.129021f, 88.129021f, 145.560408f, 145.560408f, 150.375940f,
        88.129021f, 145.560408f, 150.375940f, 150.375940f, 0, 116.890707f];
    static immutable float[12] parryCap = [0, 47.003525f, 47.003525f, 145.560408f, 145.560408f, 0, 47.003525f,
        145.560408f, 0, 0, 0, 0];
    if (classId >= 12)
        return x;
    const c = parry ? parryCap[classId] : dodgeCap[classId];
    return c > 0 && x + c * k[classId] > 0 ? c * x / (x + c * k[classId]) : 0;
}

unittest
{
    // A warrior with 30% dodge from rating and agility keeps 88.13·30 / (30 + 84.25): about 23.1%
    const d = diminished(1, 30, parry: false);
    assert(d > 23.0f && d < 23.2f);
    assert(diminished(5, 10, true) == 0, "a priest has no parry");
}

/// Crit and dodge from agility: agility per percent, by class and level.
private float agilityPerPercent(ubyte classId, uint level, bool dodge) pure nothrow @nogc @safe
{
    float low, high; // at levels 1 and 60
    switch (classId)
    {
    case 2: case 7: case 11: low = 4.6f; high = 20.0f; break; // paladin, shaman, druid
    case 8: low = 12.9f; high = 20.0f; break;                  // mage
    case 4: low = dodge ? 1.1f : 2.2f; high = dodge ? 14.5f : 29.0f; break; // rogue
    case 3: low = dodge ? 1.8f : 3.5f; high = dodge ? 26.5f : 53.0f; break; // hunter
    case 5: low = 11.0f; high = 20.0f; break;                  // priest
    case 9: low = 8.4f; high = 20.0f; break;                   // warlock
    case 1: low = 3.9f; high = 20.0f; break;                   // warrior
    default: return 0;
    }
    return low * float(60.0f - level) / 59.0f + high * float(level - 1.0f) / 59.0f;
}

/// See `MeleeChances`.
MeleeChances meleeChances(const ChanceInputs input) pure nothrow @nogc @safe
{
    static immutable float[12] baseDodge = [0, 0, 0.75f, 0.64f, 0, 3.00f, 0, 1.75f, 3.25f, 2.00f, 0, 0.75f];
    float clampPct(float v) { return v < 0 ? 0 : v > 100 ? 100 : v; }
    MeleeChances r;
    const cap = input.level * 5; // the highest skill at this level
    const critRate = agilityPerPercent(input.classId, input.level, dodge: false);
    // 2.4.3: the client's tables, the base and agility times the ratio (CMaNGOS-tbc `GetMeleeCritFromAgility`)
    const agilityCrit = input.critPerAgility > 0 ? (input.critBase + input.agility * input.critPerAgility) * 100
        : critRate > 0 ? input.agility / critRate : 0;
    r.crit = agilityCrit + input.auraCrit;
    r.auraCrit = input.auraCrit;
    r.auraRangedCrit = input.auraRangedCrit;
    r.rangedCrit = agilityCrit + input.auraRangedCrit;
    r.critShown = clampPct(r.crit + (int(input.mainHandSkill) - int(cap)) * 0.04f);
    r.rangedCritShown = clampPct(r.rangedCrit + (int(input.rangedSkill) - int(cap)) * 0.04f);
    const defense = (int(input.defenseSkill) - int(cap)) * 0.04f;
    const dodgeRate = agilityPerPercent(input.classId, input.level, dodge: true);
    // 2.4.3: a class's base dodge and its agility's crit ratio times a class factor (CMaNGOS-tbc
    // `UpdateDodgePercentage`, `GetDodgeFromAgility`)
    static immutable float[12] tbcBaseDodge = [0, 0.75f, 0.652f, -5.45f, -0.59f, 3.183f, 1.14f, 1.67f, 3.4575f, 2.011f,
        0, -1.87f];
    static immutable float[12] critToDodge = [0, 1.1f, 1, 1.6f, 2, 1, 1, 1, 1, 1, 0, 1.7f];
    static if (isWotlk)
    {
        // 3.3.5a: 3.2.0's agility a percent (15% more), its own bases; bonus agility, the ratings and the defense
        // rating diminish (TrinityCore 3.3.5 `GetDodgeFromAgility`, `UpdateDodgePercentage`: the cores' estimate)
        static immutable float[12] wotlkBaseDodge = [0, 3.664f, 3.4943f, -4.0873f, 2.0957f, 3.4178f, 3.664f, 2.108f,
            3.6587f, 2.4211f, 0, 5.6097f];
        static immutable float[12] wotlkCritToDodge = [0, 0.85f / 1.15f, 1 / 1.15f, 1.11f / 1.15f, 2 / 1.15f, 1 / 1.15f,
            0.85f / 1.15f, 1.6f / 1.15f, 1 / 1.15f, 0.97f / 1.15f, 0, 2 / 1.15f];
        const fromRating = input.defenseFromRating * 0.04f;
        if (input.classId < 12)
        {
            const perAgility = 100 * input.critPerAgility * wotlkCritToDodge[input.classId];
            const baseAgility = input.baseAgility < input.agility ? input.baseAgility : input.agility;
            r.dodge = wotlkBaseDodge[input.classId] + baseAgility * perAgility + input.auraDodge - input.dodgeFromRating
                - fromRating + diminished(input.classId,
                    (input.agility - baseAgility) * perAgility + input.dodgeFromRating + fromRating, parry: false);
        }
    }
    else if (input.critPerAgility > 0 && input.classId < 12)
        r.dodge = tbcBaseDodge[input.classId] + 100 * input.agility * input.critPerAgility * critToDodge[input.classId]
            + input.auraDodge;
    else
        r.dodge = (input.classId < baseDodge.length ? baseDodge[input.classId] : 0)
            + (dodgeRate > 0 ? input.agility / dodgeRate : 0) + input.auraDodge;
    r.dodgeShown = clampPct(r.dodge + defense);
    r.canParry = input.canParry;
    if (input.canParry)
    {
        r.parry = 5 + input.auraParry;
        static if (isWotlk)
            r.parry += diminished(input.classId, input.parryFromRating + input.defenseFromRating * 0.04f, parry: true)
                - input.parryFromRating - input.defenseFromRating * 0.04f;
        r.parryShown = clampPct(r.parry + defense);
    }
    r.canBlock = input.canBlock;
    if (input.canBlock)
    {
        r.block = 5 + input.auraBlock;
        r.blockShown = clampPct(r.block + defense);
    }
    // 2.4.3 PaperDollFrame.lua gives 0.05 per strength, also observed on the July 2008 Armory
    // (docs/research/rules-second-pass.md). Borodin's Feb 2007 Shield Mastery report describes
    // multiplying the combined shield, item and strength value. The DBC tooltip omits the order.
    static if (isWotlk)
        const strengthBlock = input.strength * 0.5f - 10;
    else static if (isTbc)
        const strengthBlock = input.strength / 20;
    else
        const strengthBlock = input.strength / 20 - 1;
    // 1.12: the percent auras on the shield's own block alone, as before; whether they take the rest too is not
    // known (docs/research/rules-second-pass.md, 353)
    static if (isTbc)
        const shield = (cast(float) input.shieldBlock + input.flatBlock + strengthBlock) * input.shieldBlockPercent;
    else
        const shield = input.shieldBlock * input.shieldBlockPercent + input.flatBlock + strengthBlock;
    r.shieldBlock = shield < 0 ? 0 : cast(uint) shield;
    return r;
}

unittest
{
    // A level 1 human warrior: 23 agility over 3.9 for crit and 23 over 3.9 for dodge, no class base dodge;
    // Parry and Block known, a shield with 5 block, 23 strength.
    auto input = ChanceInputs(1, 1, 23, 23, 5, 0, 5, true, true, 5);
    const c = meleeChances(input);
    assert(c.crit > 5.89f && c.crit < 5.90f && c.critShown > 5.89f && c.critShown < 5.90f);
    assert(c.rangedCritShown < c.crit, "no ranged weapon skill: below the base");
    assert(c.dodge > 5.89f && c.dodge < 5.90f && c.parry == 5 && c.block == 5);
    assert(c.shieldBlock == 5, "5 + 23 / 20 - 1");
    // A mage: no parry or block, and a class base dodge.
    input = ChanceInputs(8, 1, 20, 20, 5, 0, 5, false, false, 0);
    const m = meleeChances(input);
    assert(m.parry == 0 && m.block == 0 && m.parryShown == 0 && m.dodge > 3.25f + 1.5f && m.shieldBlock == 0);
}


// Auras add to the chances: crit (melee and ranged apart), dodge, and parry and block where known.
unittest
{
    auto input = ChanceInputs(1, 1, 23, 23, 5, 0, 5, true, true, 5);
    const plain = meleeChances(input);
    input.auraCrit = 5;
    input.auraRangedCrit = 1;
    input.auraDodge = 2;
    input.auraParry = 3;
    input.auraBlock = 4;
    const buffed = meleeChances(input);
    assert(buffed.crit == plain.crit + 5 && buffed.rangedCrit == plain.rangedCrit + 1);
    assert(buffed.dodge == plain.dodge + 2 && buffed.parry == 8 && buffed.block == 9);
}

// Ammunition adds its damage per second times the ranged weapon's speed; arrows add nothing to a gun.
unittest
{
    import std.math : isClose;

    auto bow = ItemTemplate.display(8106, 15);
    bow.itemClass = ItemClass.weapon;
    bow.subClass = 2;
    bow.details.delay = 2000;
    bow.details.damage[0].min = 3;
    bow.details.damage[0].max = 6;
    auto arrows = ItemTemplate.display(5996, 24);
    arrows.itemClass = 6;
    arrows.subClass = 2;
    arrows.details.damage[0].min = 2;
    arrows.details.damage[0].max = 2.5f;

    StatInputs input;
    input.race = 2;
    input.classId = PlayerClass.hunter;
    input.level = 1;
    input.levelStats = LevelStats([20, 20, 20, 20, 20]);
    input.classStats = ClassLevelStats(20, 0);
    input.equipment[equipmentSlotRanged] = &bow;
    const without = computeStats(input).damage[AttackType.ranged];
    input.ammo = &arrows;
    const with_ = computeStats(input).damage[AttackType.ranged];
    assert(isClose(with_.min, without.min + 4) && isClose(with_.max, without.max + 5), "2 and 2.5 a second, 2 seconds");
    bow.subClass = 3; // a gun
    assert(computeStats(input).damage[AttackType.ranged] == without);
}
