/**
 * Creatures: what `creature_template` and its companion tables say about
 * an entry, what `creature` says about a spawn, and the `Creature` object
 * built from the two: its level, model, faction, equipment and combat
 * stats.
 *
 * A creature moves as its movement generator (`dmangos.world.creatures.motion`) has it
 * move, as the map ticks; AI, combat, death and respawning come with the
 * milestones that need them.
 */
module dmangos.world.creatures.creature;

import dmangos.world.spells.spelllinks : linkedAuras, linkedEnds;
import dmangos.world.vehicles.vehicle : carryPassengers, emptySeats, passengerDied, seatAccessories, Vehicle, vehicleAuraLost;
import dmangos.protocol.combat : periodicAuraLog;
import dmangos.world.creatures.pet : PetState;

import dmangos.world.combat : Fighter;
import dmangos.world.combat.unit : UnitRef;
import dmangos.world.spells.auras : AuraSet, AuraTick, Aura, AuraType, purgedBy;
import dmangos.world.character.loot : Loot, LootItem;
import dmangos.world.creatures.ai : CreatureAI;
import dmangos.world.core.map : Map;
import dmangos.world.data.clientdata : FactionTemplateEntry;
import dmangos.world.core.defines : UnitFlags;

import std.algorithm.comparison : among, max, min;
import std.random : Random, uniform;

import dmangos.world.data.clientdata : ClientData;
import dmangos.world.core.map : Idler, Moving, PerViewer;
import dmangos.world.cluster.replication : Replica, Replicable;
import dmangos.vmap.math : Vector3;
import dmangos.world.creatures.motion : fallToGround, followSpline, IdleMovement, idleMovement, MotionWorld, MovementGenerator, readMovement, saveMovement, WaypointStore;
import dmangos.world.objects.movement : baseMoveSpeed, MovementFlags, MovementInfo, MoveType, Position;
import dmangos.bytes : ByteReader, ByteWriter;
import dmangos.world.objects.spline : MoveSpline, SplineFlags;
import dmangos.world.spells : SpellInfo;
import dmangos.world.objects;
import dmangos.protocol.updatefields;
import dmangos.clientversion : isTbc, isWotlk;
import dmangos.protocol.movement : SplineMode, splineMode, splineSpeed;
import dmangos.world.combat.relations : mirrorPvpByte;
import dmangos.world.objects : isPlayerGuid;

import dmangos.world.spells.auraapplication : clearCasterAuraTimer, remotePeriodicCreatureTick, tbcAuraTimers;

/// Of `StaticFlags1`: damage leaves it at 1 health; it never leaves its place; it takes no part in a fight.
enum uint staticFlagUnkillable = 0x8, staticFlagSessile = 0x100, staticFlagIgnoreCombat = 0x0200_0000;
/// `StaticFlags2` (Blizzard's names, as TrinityCore's `CreatureData.h` and CMaNGOS's `CreatureDefines.h` list them).
enum uint staticFlag2NoWoundedSlowdown = 0x40, staticFlag2IgnoreFeignDeath = 0x100,
    staticFlag2IgnoreMisdirection = 0x0100_0000, staticFlag2NoSkillGains = 0x4000_0000;

/// `creature_template.ExtraFlags` (CMaNGOS's own column, `CREATURE_EXTRA_FLAG_*`): the bits the server reads.
enum CreatureExtraFlag : uint
{
    instanceBind = 0x01,        /// killing it binds the group to the instance
    noAggroOnSight = 0x02,      /// it does not attack on sight (defensive)
    noParry = 0x04,
    noParryHasten = 0x08,       /// its parries do not hasten its next swing
    noBlock = 0x10,
    runDuringWander = 0x20,     /// it runs while wandering
    neverCrushes = 0x40,        /// its blows never crush (ours: CMaNGOS and TrinityCore each name such bosses)
    aggroZone = 0x200,          /// in a dungeon, a player's attack puts it in combat with everyone there
    noCallAssist = 0x800,       /// it does not call for help when it starts fighting
    walkInWater = 0x8000,       /// it walks on a water bed, not swims
    dualWieldForced = 0x0080_0000, /// it fights with two weapons
    tauntDiminishes = 0x4000_0000, /// our bit for Wrath's encounter-specific taunt diminishing returns
}

/// The `creature_template` columns the server uses, in this order.
struct CreatureTemplate
{
    uint entry;
    string name;
    string subName;
    uint minLevel;
    uint maxLevel;
    uint modelId1;
    uint modelId2;
    uint modelId3;
    uint modelId4;
    uint faction;
    float scale = 0;
    uint family;
    uint creatureType;
    uint inhabitType;
    uint racialLeader;
    uint npcFlags;
    uint unitFlags;
    uint dynamicFlags;
    uint extraFlags;        /// `CreatureExtraFlag`s
    uint typeFlags;
    float speedWalk = 1;
    float speedRun = 1;
    uint unitClass;
    uint rank;
    float healthMultiplier = 1;
    float powerMultiplier = 1;
    uint minLevelHealth;
    uint maxLevelHealth;
    uint minLevelMana;
    uint maxLevelMana;
    uint meleeBaseAttackTime;
    uint rangedBaseAttackTime;
    uint petSpellDataId;
    uint movementType;
    uint gossipMenuId;
    uint equipmentTemplateId;
    uint civilian;
    uint trainerType;           /// `TrainerType`: class, mounts, tradeskills or pets
    uint trainerSpell;          /// `TrainerSpell`: a tradeskill trainer teaches those who know this spell
    uint trainerClass;          /// `TrainerClass`
    uint trainerRace;           /// `TrainerRace`
    uint trainerTemplateId;     /// `TrainerTemplateId`: its `npc_trainer_template` list
    uint vendorTemplateId;      /// `VendorTemplateId`: its `npc_vendor_template` list
    // Combat (see `selectLevel`).
    float damageMultiplier = 1; /// `DamageMultiplier`; negative: the template's own damage
    float damageVariance = 1;   /// `DamageVariance`
    float armorMultiplier = 1;  /// `ArmorMultiplier`; negative: the template's own armor
    float minMeleeDmg = 0;
    float maxMeleeDmg = 0;
    float minRangedDmg = 0;
    float maxRangedDmg = 0;
    uint armor;
    uint meleeAttackPower;
    uint rangedAttackPower;
    uint damageSchool;          /// `DamageSchool`: the school of its melee attacks
    uint detection;             /// `Detection`: its aggro radius against its own level, in yards
    uint pursuit;               /// `Pursuit`: milliseconds it chases before its victim may get away
    uint leash;                 /// `Leash`: how far from where the fight began it follows; 0: no limit
    float experienceMultiplier = 1; /// `ExperienceMultiplier`
    uint lootId;                /// `LootId`: its `creature_loot_template` entry
    uint minLootGold;           /// `MinLootGold`, in copper
    uint maxLootGold;           /// `MaxLootGold`
    uint skinningLootId;        /// `SkinningLootId`
    uint pickpocketLootId;      /// `PickpocketLootId`
    uint staticFlags1;          /// `StaticFlags1`: `NO_XP` 0x2, `NO_LOOT` 0x4
    uint staticFlags2;          /// `StaticFlags2`: `NO_WOUNDED_SLOWDOWN` 0x40 (`motion.woundedSlowdown`)
    uint callForHelp;           /// `CallForHelp`: how far it calls for help when it starts fighting; 0: 5 yards
    int resistanceHoly, resistanceFire, resistanceNature; /// `Resistance*`
    int resistanceFrost, resistanceShadow, resistanceArcane;
    uint spellList;             /// `SpellList`: its `creature_spell_list` (0: none)
    uint mechanicImmuneMask;    /// `MechanicImmuneMask`: bit `mechanic - 1` for each mechanic it ignores (bosses: stuns, fear)
    uint schoolImmuneMask;      /// `SchoolImmuneMask`: the schools that cannot hurt it

    uint regenerateStats = 14;   /// RegenerateStats: out-of-combat health (2) and power (8).
    int expansion;              /// 2.4.3's `Expansion`: whose class-level stats it takes (-1: none, its own range)
    string iconName;            /// 2.4.3's `IconName`: the cursor over it (migration 20)
    uint unseenModel;           /// the invisible one of its models, if it has others too (`ClientData.unseenModel`)

    /// Its resistance to `school` (1 holy .. 6 arcane).
    int resistance(uint school) const pure nothrow @nogc @safe
    {
        switch (school)
        {
        case 1: return resistanceHoly;
        case 2: return resistanceFire;
        case 3: return resistanceNature;
        case 4: return resistanceFrost;
        case 5: return resistanceShadow;
        case 6: return resistanceArcane;
        default: return 0;
        }
    }

    /// The four models, `ModelId1` .. `ModelId4`.
    @property uint[4] modelIds() const pure nothrow @nogc @safe
    {
        return [modelId1, modelId2, modelId3, modelId4];
    }
}

/// The `creature_template` query that fills `CreatureTemplate`.
enum creatureTemplateQuery = "SELECT id, name, IFNULL(subname, ''), min_level, max_level, "
    ~ (isTbc ? "display_id_1, display_id_2, display_id_3, display_id_4, " // (TBC-DB's names)
        : "display_id_1, display_id_2, display_id_3, display_id_4, ")
    ~ "faction, scale, family, creature_type, inhabit_type, racial_leader, npc_flags, unit_flags, "
    ~ "dynamic_flags, extra_flags, creature_type_flags, speed_walk, speed_run, class, rank, health_multiplier, "
    ~ "power_multiplier, min_level_health, max_level_health, min_level_mana, max_level_mana, melee_attack_time_ms, "
    ~ "ranged_attack_time_ms, pet_spell_data_id, movement_type, gossip_menu_id, equipment_template_id, "
    ~ (isTbc ? "0, " : "civilian, ") // (2.4.3's has no `Civilian`: none is)
    ~ "trainer_type, trainer_spell, trainer_class, trainer_race, trainer_template_id, vendor_template_id, "
    ~ "damage_multiplier, damage_variance, armor_multiplier, min_melee_damage, max_melee_damage, min_ranged_damage, max_ranged_damage, "
    ~ "armor, melee_attack_power, ranged_attack_power, damage_school, detection, pursuit, leash, experience_multiplier, "
    ~ "loot_id, loot_min_copper, loot_max_copper, skinning_loot_id, pickpocket_loot_id, static_flags_1, static_flags_2, call_for_help, "
    ~ "resistance_holy, resistance_fire, resistance_nature, resistance_frost, resistance_shadow, resistance_arcane, "
    ~ "spell_list, mechanic_immune_mask, school_immune_mask, regenerate_stats"
    ~ (isTbc ? ", expansion" : ", 0") ~ ", icon_name, 0 FROM creature_def";

/// When a summoned creature goes (`none`: not a summon).
enum TempSpawnType : ubyte
{
    manual = 0,              /// when unsummoned
    dead = 1,                /// when its corpse goes
    corpse = 2,              /// as soon as it dies
    corpseTimed = 3,         /// its time after it dies
    timed = 4,               /// after its time
    timedOutOfCombat = 5,    /// after its time out of combat
    timedOrDead = 6,         /// after its time, or when its corpse goes
    timedOrCorpse = 7,       /// after its time, or as soon as it dies
    timedOutOfCombatOrDead = 8,
    timedOutOfCombatOrCorpse = 9,
    none = 255,
}

/// A summoned creature's state.
struct TempSpawn
{
    TempSpawnType type = TempSpawnType.none;
    int timer;          /// milliseconds left
    uint duration;      /// the whole time, for the timers that start again in combat
    ulong summoner;

    /// Whether a timer runs while it is alive (it must keep ticking).
    @property bool timed() const pure nothrow @nogc @safe
    {
        with (TempSpawnType) return type.among(timed, timedOutOfCombat, timedOrDead, timedOrCorpse,
            timedOutOfCombatOrDead, timedOutOfCombatOrCorpse) != 0;
    }

    /// `diff` milliseconds on; whether it goes now.
    bool update(Creature creature, int diff)
    {
        with (TempSpawnType) final switch (type)
        {
        case none, manual, dead:
            return false; // a dead one goes with its corpse
        case corpse:
            return !creature.alive;
        case corpseTimed:
            return !creature.alive && (timer -= diff) <= 0;
        case timed:
            return (timer -= diff) <= 0;
        case timedOrDead:
            return creature.alive && (timer -= diff) <= 0;
        case timedOrCorpse:
            return !creature.alive || (timer -= diff) <= 0;
        case timedOutOfCombat, timedOutOfCombatOrDead, timedOutOfCombatOrCorpse:
            if (!creature.alive)
                return type == timedOutOfCombatOrCorpse;
            if (creature.ai !is null && creature.ai.inCombat)
            {
                timer = duration; // the time counts out of combat only
                return false;
            }
            return (timer -= diff) <= 0;
        }
    }
}

/// A `creature` row: one spawn.
struct CreatureSpawn
{
    uint guid;
    uint entry;
    uint map;
    float x = 0;
    float y = 0;
    float z = 0;
    float orientation = 0;
    uint respawnSeconds;
    float wanderDistance = 0;
    uint movementType;
    uint respawnSecondsMax;     /// `spawntimesecsmax`: the respawn time is between the two
    ubyte spawnMask = 1;        /// 2.4.3's `spawnMask`: the difficulties it is in (1 normal, 2 heroic)
}

/// `creature_addon` or `creature_template_addon`: how a creature stands, sits, rides or loops an emote, and the
/// auras it has from its spawn.
struct CreatureAddon
{
    uint mount;       /// a display id
    uint standState;
    uint sheathState;
    uint emote;
    immutable(uint)[] auras; /// `auras`: spells it casts on itself as it comes (CMaNGOS's `LoadCreatureAddon`)
}

/// The spell ids of an addon's `auras` column (spaces between them); those that are no number are left out.
immutable(uint)[] parseAddonAuras(const(char)[] text) pure @safe
{
    import std.array : split;
    import std.conv : ConvException, to;

    uint[] ids;
    foreach (word; text.split)
    {
        try
        {
            if (const id = word.to!uint)
                ids ~= id;
        }
        catch (ConvException)
        {
        }
    }
    return ids.idup;
}

unittest
{
    assert(parseAddonAuras("") == []);
    assert(parseAddonAuras("28534") == [28534]);
    assert(parseAddonAuras(" 18950  8601 x 0 ") == [18950, 8601]);
}

/// `creature_template_classlevelstats` for one level and class.
struct CreatureClassStats
{
    uint baseHealth;            /// `BaseHealthExp0`
    uint baseMana;
    float baseDamage = 0;       /// `BaseDamageExp0`
    float baseMeleeAttackPower = 0;
    float baseRangedAttackPower = 0;
    float baseArmor = 0;
    uint baseHealthExp1;        /// 2.4.3: `BaseHealthExp1`, The Burning Crusade's
    float baseDamageExp1 = 0;   /// 2.4.3: `BaseDamageExp1`
    uint baseHealthExp2;        /// 3.3.5a: Wrath of the Lich King's
    float baseDamageExp2 = 0;   /// ditto
}

/**
 * A creature's combat stats: health, mana, armor, attack power and
 * weapon damage, from the class stats of its level, or (without them, or when the template's
 * multipliers say so) the template's own numbers. The creature rate settings
 * are all 1.
 */
struct CreatureCombatStats
{
    uint health = 1, mana;
    float armor = 0;
    float meleeAttackPower = 0, rangedAttackPower = 0;
    float[2][3] damage = 0;       /// by attack type (main hand, off hand, ranged): minimum, maximum
}

/// ditto
CreatureCombatStats selectLevel(const ref CreatureTemplate t, uint level, const(CreatureClassStats)* stats)
    pure nothrow @nogc @safe
{
    import std.math : round;

    CreatureCombatStats r;
    uint health = uint.max, mana = uint.max;
    float armor = -1;
    float[2][3] weapon = 0;
    float meleePower = 0, rangedPower = 0;
    bool usedDamageMulti;
    const damageMulti = t.damageMultiplier; // times the rank's damage modifier, which is 1
    if (stats !is null)
    {
        if (t.healthMultiplier >= 0)
            health = cast(uint) round(stats.baseHealth * t.healthMultiplier);
        if (t.powerMultiplier >= 0)
            mana = cast(uint) round(stats.baseMana * t.powerMultiplier);
        if (t.armorMultiplier >= 0)
            armor = round(stats.baseArmor * t.armorMultiplier);
        if (t.damageMultiplier >= 0 && t.armorMultiplier >= 0)
        {
            usedDamageMulti = true;
            const melee = t.meleeBaseAttackTime / 1000.0f, ranged = t.rangedBaseAttackTime / 1000.0f;
            weapon[0][0] = ((stats.baseDamage * t.damageVariance) + stats.baseMeleeAttackPower / 14.0f) * melee
                * damageMulti;
            weapon[0][1] = ((stats.baseDamage * t.damageVariance * 1.5f) + stats.baseMeleeAttackPower / 14.0f) * melee
                * damageMulti;
            weapon[1] = weapon[0]; // the off hand's modifier halves it
            weapon[2][0] = ((stats.baseDamage * t.damageVariance) + stats.baseRangedAttackPower / 14.0f) * ranged
                * damageMulti;
            weapon[2][1] = ((stats.baseDamage * t.damageVariance * 1.5f) + stats.baseRangedAttackPower / 14.0f)
                * ranged * damageMulti;
            meleePower = stats.baseMeleeAttackPower;
            rangedPower = stats.baseRangedAttackPower;
        }
    }
    if (!usedDamageMulti || armor == -1)
    {
        const span = t.maxLevel == t.minLevel ? 0 : float(level - t.minLevel) / (t.maxLevel - t.minLevel);
        if (armor == -1)
        {
            const lowHealth = t.minLevelHealth < t.maxLevelHealth ? t.minLevelHealth : t.maxLevelHealth;
            const highHealth = t.minLevelHealth < t.maxLevelHealth ? t.maxLevelHealth : t.minLevelHealth;
            health = lowHealth + cast(uint)(span * (highHealth - lowHealth));
            const lowMana = t.minLevelMana < t.maxLevelMana ? t.minLevelMana : t.maxLevelMana;
            const highMana = t.minLevelMana < t.maxLevelMana ? t.maxLevelMana : t.minLevelMana;
            mana = lowMana + cast(uint)(span * (highMana - lowMana));
            armor = t.armor;
        }
        if (!usedDamageMulti)
        {
            weapon[0] = [t.minMeleeDmg * damageMulti, t.maxMeleeDmg * damageMulti];
            weapon[1] = [t.minMeleeDmg * damageMulti / 2, t.maxMeleeDmg * damageMulti / 2];
            weapon[2] = [t.minRangedDmg * damageMulti, t.maxRangedDmg * damageMulti];
            meleePower = t.meleeAttackPower;
            rangedPower = t.rangedAttackPower;
        }
    }
    r.health = health < 1 ? 1 : health;
    r.mana = mana == uint.max ? 0 : mana;
    r.armor = armor;
    r.meleeAttackPower = meleePower;
    r.rangedAttackPower = rangedPower;
    // Physical damage: the weapon's damage and the attack power over its swing time;
    // the off hand's damage modifier is 50%.
    const uint[3] times = [t.meleeBaseAttackTime, t.meleeBaseAttackTime, t.rangedBaseAttackTime];
    foreach (type; 0 .. 3)
    {
        const power = type == 2 ? rangedPower : meleePower;
        const base = power * (times[type] / 1000.0f) / 14.0f;
        const totalPct = type == 1 ? 0.5f : 1.0f;
        r.damage[type] = [(base + weapon[type][0]) * totalPct, (base + weapon[type][1]) * totalPct];
    }
    return r;
}

/// The key of `CreatureClassStats` by level and class.
uint classStatsKey(uint level, uint unitClass) pure nothrow @nogc @safe
{
    return level << 8 | unitClass;
}

/// An item a creature holds: what `setVirtualItem` shows of it.
struct VirtualItem
{
    uint display;
    ubyte itemClass;
    ubyte subClass;
    ubyte material;
    ubyte inventoryType;
    ubyte sheath;
    uint entry; /// the item itself (3.3.5a's field names it, not its display)
}

/// How item `entry` shows in a creature's hand: from the server's items (`items`), else (3.3.5a) from the client's
/// own `Item.dbc`. No display: nothing.
VirtualItem virtualItemOf(Items)(uint entry, const ref Items items,
    const ClientData client)
{
    if (const item = entry in items)
        return VirtualItem(item.displayId, cast(ubyte) item.itemClass, cast(ubyte) item.subClass,
            cast(ubyte) item.details.material, item.inventoryType, cast(ubyte) item.details.sheath, entry);
    static if (isWotlk)
        if (client !is null)
            if (const row = client.itemDbc.lookup(entry))
                return VirtualItem(row.display, cast(ubyte) row.itemClass, cast(ubyte) row.subClass,
                    cast(ubyte) row.material, cast(ubyte) row.inventoryType, cast(ubyte) row.sheath, entry);
    return VirtualItem.init;
}

/// What building a creature needs besides its spawn and template.
struct CreatureParts
{
    const(CreatureAddon)* addon;     /// null if none
    VirtualItem[3] equipment;        /// main hand, off hand, ranged
    CreatureClassStats classStats;   /// for the chosen level; zero if there is no row
    bool hasClassStats;
    float boundingRadius = 0.5f;     /// from `creature_model_info`
    float combatReach = 1.5f;        /// ditto
    ubyte gender;                    /// ditto
    float collisionHeight = 0;       /// the model's (`CreatureModelData.dbc`), before scaling; 0 if unknown
}

/// The collision height of a model that has none.
enum float defaultCollisionHeight = 2.03128f;

private enum : uint
{
    unitByte2FlagAuras = 0x10, // UNIT_BYTE2_FLAG_AURAS
    sheathMelee = 1,           // SHEATH_STATE_MELEE
}

/// A vendor's limited items: how many are left, and since when.
struct VendorStocks
{
    /// A limited item's stock since it was first bought, and when it last grew.
    static struct Stock
    {
        uint count;
        long lastIncrement;
    }

    Stock[uint] items; /// by item

    /**
     * How many of a limited item (`maxCount` > 0) the vendor
     * has at Unix time `now`; it grows by `buyCount` every `incrTime` seconds, back to `maxCount`.
     */
    uint count(uint item, uint maxCount, uint incrTime, uint buyCount, long now)
    {
        if (maxCount == 0)
            return 0;
        auto stock = item in items;
        if (stock is null)
            return maxCount;
        if (stock.lastIncrement + incrTime <= now)
        {
            // A restock time of 0 restocks the item fully at once, rather than dividing by zero.
            const steps = incrTime == 0 ? maxCount : cast(uint)((now - stock.lastIncrement) / incrTime);
            if (stock.count + steps * buyCount >= maxCount)
            {
                items.remove(item);
                return maxCount;
            }
            stock.count += steps * buyCount;
            stock.lastIncrement = now;
        }
        return stock.count;
    }

    /// `used` were bought; returns how many are left.
    uint take(uint item, uint maxCount, uint incrTime, uint buyCount, uint used, long now)
    {
        if (maxCount == 0)
            return 0;
        auto stock = item in items;
        if (stock is null)
        {
            const left = maxCount > used ? maxCount - used : 0;
            items[item] = Stock(left, now);
            return left;
        }
        if (stock.lastIncrement + incrTime <= now)
        {
            const steps = incrTime == 0 ? maxCount : cast(uint)((now - stock.lastIncrement) / incrTime);
            stock.count = stock.count + steps * buyCount < maxCount ? stock.count + steps * buyCount : maxCount;
        }
        stock.count = stock.count > used ? stock.count - used : 0;
        stock.lastIncrement = now;
        return stock.count;
    }

    /// Puts back `count` of a limited item a purchase did not complete with (stock it reserved).
    void giveBack(uint item, uint maxCount, uint count)
    {
        if (auto stock = item in items)
            stock.count = stock.count + count < maxCount ? stock.count + count : maxCount;
    }
}

/**
 * What NPC services (gossip, trainers, vendors, innkeepers, bankers) need of a creature: the creature
 * itself, or on a cluster node a stand-in for a replica of another node's (`NpcStandIn`).
 */
interface Npc
{
    @property ulong guid() const;
    @property Position position() const;
    ref inout(UpdateValues) npcValues() inout;
    @property const(CreatureTemplate)* npcTemplate() const;
    /// Its top gossip menu: its template's, unless a database script changed it (`SCRIPT_COMMAND_SET_GOSSIP_MENU`).
    @property uint gossipMenu() const;
    /// Its `creature` row (`npc_gossip` and the like are by spawn).
    @property uint spawnId() const;
    uint vendorItemCount(uint item, uint maxCount, uint incrTime, uint buyCount, long now);
    uint takeVendorItems(uint item, uint maxCount, uint incrTime, uint buyCount, uint used, long now);
}

/**
 * An NPC another node simulates, as this node serves it: its replica's fields and position,
 * its template from the world data every node shares. A clustered vendor's owner supplies the stock
 * shown in its list and reserves stock for a purchase.
 */
final class NpcStandIn : Npc
{
    private Replica replica;
    private const(CreatureTemplate)* template_;
    private VendorStocks stock;

    ///
    this(Replica replica, const(CreatureTemplate)* template_)
    {
        this.replica = replica;
        this.template_ = template_;
    }

    /// The node simulating the real creature: limited stock is reserved there.
    @property ushort owner() const
    {
        return replica.owner;
    }

    /// The replica it stands for now (replicas are replaced when their owner changes).
    void follow(Replica replica)
    {
        this.replica = replica;
    }

    @property ulong guid() const { return replica.guid; }
    @property Position position() const { return replica.position; }
    ref inout(UpdateValues) npcValues() inout { return replica.fieldsOf; }
    @property const(CreatureTemplate)* npcTemplate() const { return template_; }
    @property uint gossipMenu() const { return template_.gossipMenuId; } // (a script's change is its node's)
    @property uint spawnId() const { return cast(uint) counterOf(replica.guid); } // a creature's guid holds its spawn

    uint vendorItemCount(uint item, uint maxCount, uint incrTime, uint buyCount, long now)
    {
        return stock.count(item, maxCount, incrTime, buyCount, now);
    }

    uint takeVendorItems(uint item, uint maxCount, uint incrTime, uint buyCount, uint used, long now)
    {
        return stock.take(item, maxCount, incrTime, buyCount, used, now);
    }
}

/// See the module documentation.
final class Creature : Moving, Idler, Replicable, Npc, PerViewer
{
    immutable ulong guid_;
    const(CreatureTemplate)* template_;
    /// Its immunity set (`creature_immunities`, set 0: CMaNGOS's `UpdateImmunitiesSet(0)` as it is made): what no
    /// spell does to it beside its template's masks (Curse of Tongues' slowing, a taunt, a poison).
    imported!"dmangos.world.combat".Immunities immunitySet;
    bool spawnHover; /// its spawn's data has it hover (`SPAWN_FLAG_HOVER`), whatever its auras
    immutable uint vehicleId;  /// 3.3.5a: the vehicle it is (`Vehicle.dbc`, `creature_def.vehicle_id`); 0: not one
    Vehicle seating; /// ditto: its seats and passengers, once one boards
    bool accessoriesSeated; /// ditto: its accessories (`vehicle_accessory`) came, on its first tick
    const CreatureSpawn spawn;
    MovementInfo movement;
    UpdateValues values;
    float[MoveType.max + 1] speeds = baseMoveSpeed;
    float collisionHeight = defaultCollisionHeight; /// its height, by its model and scale

    MoveSpline spline;              /// the walk under way, if not finalized
    int positionTimer;              /// milliseconds until the position follows the walk
    MovementGenerator generator;      /// how it moves on its own; idle unless set before its first tick
    private bool motionStarted;
    private Map map_; // the map that holds it (`Map.hold`), or last held it

    /// The map that holds it now, or the one it left last (what it was doing as it left, a cast that killed it,
    /// finishes there); null before any map takes it in.
    @property Map map()
    {
        return map_;
    }

    /// `Map`'s: map `held` took it in.
    package(dmangos.world) void heldBy(Map held)
    {
        map_ = held;
    }

    /**
     * A creature from a spawn: a level between the template's, a model among its models,
     * and the fields that follow. `display` is the chosen model; `level` the chosen level.
     */
    this(const ref CreatureSpawn spawn, const(CreatureTemplate)* template_, uint display, uint level,
        const ref CreatureParts parts, const ClientData client, uint petNumber = 0, uint vehicleId = 0)
    in (template_ !is null) // A heroic spawn keeps its guid and uses its difficulty template.
    {
        this.spawn = spawn;
        this.template_ = template_;
        // A pet's guid is `HIGHGUID_PET`'s, with its number where a creature has its entry; (3.3.5a) a vehicle's is
        // `HighGuid.vehicle`'s.
        this.vehicleId = petNumber ? 0 : vehicleId;
        guid_ = petNumber ? makePetGuid(petNumber, spawn.guid)
            : makeGuid(this.vehicleId ? HighGuid.vehicle : HighGuid.unit, spawn.entry, spawn.guid);
        movement.position = Position(spawn.x, spawn.y, spawn.z, spawn.orientation);
        movement.flags = MovementFlags.walkMode; // it walks, not runs
        generator = idleMovement();
        speeds[MoveType.walk] = baseMoveSpeed[MoveType.walk] * template_.speedWalk;
        speeds[MoveType.run] = baseMoveSpeed[MoveType.run] * template_.speedRun;
        values = UpdateValues(TypeId.unit);
        this.client = client;
        setFields(display, level, parts, client);
        factionTemplate = client.factionTemplates.lookup(template_.faction);
        // `FACTION_TEMPLATE_FLAG_ASSIST_PLAYERS`: such creatures fight players' fights, flagged as they are.
        if (factionTemplate !is null && (factionTemplate.flags & 0x800))
        {
            values.addFlags!UNIT_FIELD_FLAGS(UnitFlags.pvp);
            mirrorPvpByte(values, 0);
        }
        templateEquipment = parts.equipment;
        if (parts.addon !is null)
            addonAuras = parts.addon.auras;
        addonAurasDue = addonAuras.length > 0;
        ai = new CreatureAI(this);
        // The model's collision height, scaled; `defaultCollisionHeight` if it has none.
        const height = parts.collisionHeight * values.get!OBJECT_FIELD_SCALE_X;
        collisionHeight = height == 0 ? defaultCollisionHeight : height;
        values.clearChanges();
    }

    /// What its template gives it to hold (main hand, off hand, ranged).
    VirtualItem[3] templateEquipment;

    /// Its addon's auras (`creature_addon`, else `creature_template_addon`), cast on itself at its first tick; one it
    /// has already (brought by a handoff with its state) is not cast again.
    immutable(uint)[] addonAuras;
    private bool addonAurasDue;

    private uint emoteAtRest; // the emote state its fight put off

    /// It fights: its idle emote (sleeping, working, dancing) ends until it is home again.
    package void stopIdleEmote()
    {
        if (const emote = values.emoteState)
        {
            emoteAtRest = emote;
            values.setEmoteState(0);
        }
    }

    /// It is at rest again: its idle emote too, unless a script gave it another.
    package void resumeIdleEmote()
    {
        if (emoteAtRest && !values.emoteState)
            values.setEmoteState(emoteAtRest);
        emoteAtRest = 0;
    }

    /// Its addon's auras anew at its next tick: an evade took them (CMaNGOS loads the addon again then).
    package(dmangos.world) void renewAddonAuras() { addonAurasDue = addonAuras.length > 0; }

    private void castAddonAuras()
    {
        addonAurasDue = false;
        if (ai !is null)
            ai.castAddonAuras(addonAuras);
    }

    /// What it holds in `slot` (0 main hand, 1 off hand, 2 ranged); no display: nothing.
    void setVirtualItem(size_t slot, const VirtualItem item)
    {
        // 3.3.5a's field is the item's entry: the client looks up the rest (TrinityCore's `SetVirtualItem`; the
        // decompilation's `m_unitVirtualItemSlotId`).
        static if (isWotlk)
        {
            values.set!UNIT_VIRTUAL_ITEM_SLOT_ID(slot, item.display ? item.entry : 0);
            heldClass[slot] = item.display ? item.itemClass : 0;
            return;
        }
        else
        {
        values.set!UNIT_VIRTUAL_ITEM_SLOT_DISPLAY(slot, item.display);
        // 2.4.3 moved the material up a byte (the item's `Unk0` before it, none here) and the inventory type to the
        // second word, before the sheath (CMaNGOS-tbc `Creature::SetVirtualItem`).
        static if (isTbc)
        {
            values.set!UNIT_VIRTUAL_ITEM_INFO(2 * slot, item.display ? item.itemClass | uint(item.subClass) << 8
                | uint(item.material) << 24 : 0);
            values.set!UNIT_VIRTUAL_ITEM_INFO(2 * slot + 1, item.display ? uint(item.inventoryType)
                | uint(item.sheath) << 8 : 0);
        }
        else
        {
            values.set!UNIT_VIRTUAL_ITEM_INFO(2 * slot, item.display ? item.itemClass | uint(item.subClass) << 8
                | uint(item.material) << 16 | uint(item.inventoryType) << 24 : 0);
            values.set!UNIT_VIRTUAL_ITEM_INFO(2 * slot + 1, item.display ? uint(item.sheath) : 0);
        }
        }
    }

    static if (isWotlk)
        private ubyte[3] heldClass; // 3.3.5a: the item class of what it holds (its field has the entry alone)

    /**
     * Made a pet, before it is added to a map: it belongs to `owner`. Its guid is
     * already `HIGHGUID_PET`'s, with its pet number where a creature has its entry.
     */
    void becomePet(ulong owner, PetState state)
    in (highGuidOf(guid_) == HighGuid.pet, "made with its pet number (`WorldContext.makePetCreature`)")
    {
        petOwner = owner;
        petData = state;
    }

    /// The guid: high part, entry and spawn guid.
    @property ulong guid() const
    {
        return guid_;
    }

    private VendorStocks vendorStock; // what its limited items have left

    /// See `VendorStocks.count`.
    uint vendorItemCount(uint item, uint maxCount, uint incrTime, uint buyCount, long now)
    {
        return vendorStock.count(item, maxCount, incrTime, buyCount, now);
    }

    /// See `VendorStocks.take`.
    uint takeVendorItems(uint item, uint maxCount, uint incrTime, uint buyCount, uint used, long now)
    {
        return vendorStock.take(item, maxCount, incrTime, buyCount, used, now);
    }

    /// See `VendorStocks.giveBack`.
    void giveBackVendorItems(uint item, uint maxCount, uint count)
    {
        vendorStock.giveBack(item, maxCount, count);
    }

    /// See `Npc`.
    ref inout(UpdateValues) npcValues() inout
    {
        return values;
    }

    /// ditto
    @property const(CreatureTemplate)* npcTemplate() const
    {
        return template_;
    }

    /// Whether it sees through a feigned death (`StaticFlags2` `IGNORE_FEIGN_DEATH`: `UnitRef.untouchableTo`).
    @property bool ignoresFeignDeath() const
    {
        return template_ !is null && (template_.staticFlags2 & staticFlag2IgnoreFeignDeath) != 0;
    }

    /// Whether threat meant for it is never redirected (`IGNORE_MISDIRECTION`: Misdirection, Tricks of the Trade).
    @property bool ignoresMisdirection() const
    {
        return template_ !is null && (template_.staticFlags2 & staticFlag2IgnoreMisdirection) != 0;
    }

    uint scriptGossipMenu; /// a database script's top gossip menu for it (0: its template's)

    /// ditto
    @property uint gossipMenu() const
    {
        return scriptGossipMenu ? scriptGossipMenu : template_.gossipMenuId;
    }

    /// ditto
    @property uint spawnId() const
    {
        return spawn.guid;
    }

    /// See `MapObject.fields`.
    ref UpdateValues fields()
    {
        return values;
    }

    /// Where the creature is.
    @property Position position() const
    {
        return movement.position;
    }

    /// The players attacking it, by guid.
    bool[ulong] attackers;

    /// A temporary summon: how it goes (`TempSpawnType`), its time, who summoned it.
    TempSpawn summon;

    /// A pet's owner (a player's guid); 0 for any other creature.
    ulong petOwner;

    /// Called by a script or spell with no time limit (a boss, a wave), and alive: nothing would call it again, and
    /// its cell's spawns do not bring it back, so it stays until it dies or its dungeon copy goes.
    @property bool calledForGood() const { return alive && summon.type != TempSpawnType.none && !summon.timed; }
    ulong totemOwner;           /// a totem's owner (0: not a totem)
    ulong guardianOwner;        /// a guardian's owner (`dmangos.world.creatures.guardians`; 0: not a guardian)
    ulong charmSequence;        /// replies to swings sent before this charm no longer apply
    uint totemSpell;            /// what a totem casts: its aura, or (active) at enemies
    bool totemActive;           /// it casts its spell at enemies (its spell has a cast time); else it holds an aura
    ushort eventShape;          /// the game event whose `game_event_creature_data` it was made with (0: none)
    /// The controller's `PLAYER_FLAGS` (free-for-all, contested), for the relations (`dmangos.world.combat.pvp`).
    uint controllerPlayerFlags;
    /// The controller's duel, for the relations: its `PLAYER_DUEL_TEAM` and `PLAYER_DUEL_ARBITER` (0: none).
    uint controllerDuelTeam;
    ulong controllerDuelArbiter; /// ditto
    /// The pet's own state (`dmangos.world.creatures.pet`); null for any other creature.
    PetState petData;
    package(dmangos.world) uint phaseOverride; /// zero uses the phase of its database spawn or summon

    /// The player in control of its melee, if it is a pet, charmed creature or guardian.
    package(dmangos.world) @property ulong meleeController() const
    {
        return petOwner ? petOwner : guardianOwner;
    }

    /// The dungeon instance it lives in (0: none): it does not respawn there, and is not saved.
    uint instanceId;

    /// Dead: milliseconds until its corpse goes; and when it comes back (Unix time).
    int corpseTimer;
    long respawnAt; /// ditto

    /// Who tapped it (its first damage), and that one's group.
    ulong lootRecipient;
    uint lootGroupRecipient; /// ditto
    /// How much others than players (a guard, an escort) have hurt it since it was tapped (`paysTapper`).
    package(dmangos.world) uint othersDamage;
    /// Dead: what it dropped; null when nothing (or looted).
    Loot loot;
    package(dmangos.world) bool suppressBodyLoot; /// A death script deferred the encounter's loot.

    /// Its auras (`dmangos.world.spells.auras`): what players' spells left on it.
    AuraSet auras;

    /// Who dealt the fatal blow, available during the synchronous death scripts.
    package(dmangos.world) ulong deathKiller;
    /// The spells a script marked it used by (`SpellContext.markUsed`: a corpse Use Corpse raised), while it is here.
    package(dmangos.world) uint[] usedBySpells;
    private struct ExpiredChannel
    {
        uint spell, deadline;
        ulong caster, token;
    }
    private ExpiredChannel[] expiredChannels;

    /// `UNIT_DYNFLAG_LOOTABLE`, `UNIT_DYNFLAG_TAPPED`
    enum uint dynLootable = 0x01, dynTapped = 0x04;

    /// Tapped by `player` (and its group), or (0) by nobody; everyone sees it grey.
    void setLootRecipient(ulong player, uint group)
    {
        lootRecipient = player;
        lootGroupRecipient = player ? group : 0;
        othersDamage = 0;
        if (!player)
            boostImmuneMask = 0;
        const flags = values.get!UNIT_DYNAMIC_FLAGS & ~(dynLootable | dynTapped);
        values.set!UNIT_DYNAMIC_FLAGS(player ? flags | dynTapped : flags);
    }

    /// Whether `player` (or its group `group`) tapped it.
    bool tappedBy(ulong player, uint group) const
    {
        return lootRecipient && (player == lootRecipient || (lootGroupRecipient && group == lootGroupRecipient));
    }

    /**
     * Whether its death by no player's blow (its script's, a guard's, an escort's) is still its tapper's kill: in a
     * dungeon always (Akama's blow on Illidan, a boss that ends itself), elsewhere unless others dealt more than half
     * its health (TrinityCore's `IsDamageEnoughForLootingAndReward`).
     */
    bool paysTapper() const
    {
        return lootRecipient && (instanceId || othersDamage <= values.maxHealth / 2);
    }

    /// See `PerViewer.personalized`.
    bool personalized() const
    {
        return lootRecipient != 0 || loot !is null;
    }

    /// See `PerViewer.personalSlots`.
    const(size_t)[] personalSlots() const
    {
        static immutable size_t[1] slots = [UNIT_DYNAMIC_FLAGS];
        return slots[];
    }

    /**
     * See `PerViewer.fieldFor`: the dynamic flags each viewer sees. Who tapped it (or its
     * group) does not see it tapped, and sees its corpse sparkle while there is something for it.
     */
    uint fieldFor(ulong viewer, uint viewerGroup, size_t slot, uint value) const
    {
        if (slot != UNIT_DYNAMIC_FLAGS)
            return value;
        if (tappedBy(viewer, viewerGroup))
            value &= ~dynTapped;
        if (!alive && loot !is null && loot.canLoot(viewer))
            value |= dynLootable;
        return value;
    }

    private float auraSpeedFactor = 1; /// what its slows and speed-ups multiply its speeds by now
    private bool auraHeld;              /// rooted or stunned, as last told

    bool thrown; /// in the air by a knockback (3.3.5a): nothing else moves it till it lands

    /// 3.3.5a: what its attack power adds to effect `i` of its `spell` (a hunter's pet's abilities, a Spirit Wolf's bite).
    package(dmangos.world) int attackPowerIn(const(SpellInfo)* spell, size_t i) const
    {
        static if (isWotlk)
        {
            import dmangos.world.spells.apshares : attackPowerShare;

            if (petData !is null || guardianOwner)
                return cast(int)(values.totalAttackPower * attackPowerShare(spell, i));
        }
        return 0;
    }
    bool scriptRooted; /// held in place by its script
    uint scriptAttackTimePercent = 100; /// its script's share of its own attack time (Malchezaar's axes); 100 at respawn
    int scriptMeleeSchool = -1;   /// its script's school for its swings (Hydross's frost, then nature); -1: its template's
    uint scriptSchoolImmune;      /// schools its script makes it immune to, beside its template's (Hydross's forms)
    bool scriptTauntImmune;       /// whether its script prevents taunts (Lady Deathwhisper's second phase)
    import dmangos.world.spells.diminishing : NpcTauntReturns;
    private NpcTauntReturns tauntReturns;
    private enum uint savedTauntReturns = 1u << 31; // extension bit on the saved expired-channel count

    package(dmangos.world) bool diminishesTaunts() const
    {
        import dmangos.rules : rules;

        return rules.npcTauntDiminishes && template_ !is null && !petOwner && !(values.unitFlags & UnitFlags.playerControlled)
            && (template_.extraFlags & CreatureExtraFlag.tauntDiminishes) != 0;
    }

    package(dmangos.world) bool resistsRepeatedTaunts()
    {
        return diminishesTaunts() && map !is null && map.world !is null && tauntReturns.hits == NpcTauntReturns.immuneStep
            && tauntReturns.step(map.world.serverTime(), hasTimedTaunt()) == NpcTauntReturns.immuneStep;
    }

    private bool hasTimedTaunt() const
    {
        foreach (aura; auras.list)
            if (aura.maxDuration > 0 && !aura.positive && aura.has(AuraType.modTaunt))
                return true;
        return false;
    }

    package(dmangos.world) void resetTauntReturns() { tauntReturns = NpcTauntReturns.init; }
    bool keepSpawnLoaded; /// A battleground escort must keep its original spawn while it is away from home.
    bool scriptFlying; /// its script has it fly: its ways go straight through the air (raid scripts)

    /// An air-capable creature following a database spline flies along its recorded coordinates.
    package(dmangos.world) @property bool flyingMovement() const
    {
        import dmangos.world.creatures.motion : MotionType, WaypointMovement;

        if (scriptFlying || (spawn.movementType == MotionType.path && (template_.inhabitType & 4)))
            return true;
        const route = cast(const WaypointMovement) generator;
        return route !is null && route.flightLeg;
    }

    /// Its habitat and template allow it to swim, with the walk-in-water exception for creatures such as crabs.
    package(dmangos.world) @property bool canSwim() const
    {
        enum uint inhabitWater = 2;
        return (template_.inhabitType & inhabitWater) && !(template_.extraFlags & CreatureExtraFlag.walkInWater);
    }

    /// Its habitat is water, without land or flying movement.
    package @property bool waterOnly() const
    {
        enum uint inhabitLandOrAir = 1 | 4;
        return canSwim && !(template_.inhabitType & inhabitLandOrAir) && !flyingMovement;
    }

    package @property bool surfaceWalking() const
    {
        return !waterOnly && movement.has(MovementFlags.waterWalking) && !movement.has(MovementFlags.swimming);
    }

    /// Change the movement mode and its public flag together.
    package(dmangos.world) bool setSwimming(bool swimming)
    {
        const flags = values.unitFlags;
        if (movement.has(MovementFlags.swimming) == swimming && ((flags & UnitFlags.swimming) != 0) == swimming)
            return false;
        if (swimming)
            movement.flags |= MovementFlags.swimming;
        else
            movement.flags &= ~MovementFlags.swimming;
        values.set!UNIT_FIELD_FLAGS(swimming ? flags | UnitFlags.swimming : flags & ~UnitFlags.swimming);
        return true;
    }

    private Vector3 lastSwimProbe = Vector3(float.nan, float.nan, float.nan);
    package(dmangos.world) ulong lastPlatformUpdate;
    package(dmangos.world) int missingPlatformMs;

    package(dmangos.world) @property bool ridingPlatform() const
    {
        return movement.has(MovementFlags.onTransport) && movement.transportGuid != 0;
    }

    package(dmangos.world) void tellPlatformMovement(MotionWorld world)
    {
        import dmangos.protocol.movement : heartbeat, movementRelay;

        world.sendToObservers(guid, movementRelay(heartbeat, guid, movement));
    }

    package(dmangos.world) void leavePlatform(MotionWorld world)
    {
        if (!ridingPlatform)
            return;
        movement.flags &= ~MovementFlags.onTransport;
        movement.transportGuid = 0;
        movement.transportOffset = Position.init;
        missingPlatformMs = 0;
        tellPlatformMovement(world);
    }

    /// Switch movement mode between splines when the creature reaches a shoreline.
    package void refreshSwimming(MotionWorld world)
    {
        if (!canSwim || flyingMovement || !spline.finalized)
            return;
        const at = position;
        const point = Vector3(at.x, at.y, at.z);
        if (point == lastSwimProbe)
            return;
        lastSwimProbe = point;
        const surface = movement.has(MovementFlags.waterWalking) ? world.waterSurface(point) : -200_000;
        const onSurface = surface > -200_000 && at.z >= surface - 0.15f;
        const swims = !onSurface && world.swimmableAt(point, collisionHeight);
        if (setSwimming(swims))
        {
            world.flushCreature(this);
            // 3.3.5a: and its splines swim, or no longer (baaronz/decomp `CGUnit_C` spline packets)
            static if (isWotlk)
                world.sendToObservers(guid, splineMode(swims ? SplineMode.startSwim : SplineMode.stopSwim, guid));
        }
    }

    /// 3.3.5a: whether it sits in a vehicle's seat (`dmangos.world.vehicles.vehicle`).
    @property bool seated() const
    {
        import dmangos.world.objects : HighGuid, highGuidOf;

        return isWotlk && movement.has(MovementFlags.onTransport)
            && highGuidOf(movement.transportGuid) == HighGuid.vehicle;
    }

    /// Rooted or stunned (or held by its script, or in a vehicle's seat): it does not move.
    @property bool immobilized() const
    {
        import dmangos.world.spells.auras : AuraType;

        return scriptRooted || heldStill || auras.has(AuraType.modRoot);
    }

    /// Stunned or in a vehicle's seat: it does not even turn, as a rooted one may.
    @property bool heldStill() const
    {
        import dmangos.world.spells.auras : AuraType;

        return seated || auras.has(AuraType.modStun);
    }

    private static bool flightAuraOf(const Aura aura)
    {
        static if (isTbc)
            return aura.has(AuraType.modFlightSpeed) || aura.has(AuraType.modFlightSpeedNotStacking);
        else
            return false;
    }

    /// Whether its flight speed is not its own now.
    private bool flightChanged() const
    {
        static if (isTbc)
            return speeds[MoveType.flight] != baseMoveSpeed[MoveType.flight];
        else
            return false;
    }

    /// What its auras of flight speed multiply it by (2.4.3's; the strongest alone counts).
    static if (isTbc)
    private float flightAuraFactor() const
    {
        import dmangos.world.spells.auras : AuraType;
        import std.algorithm.comparison : max;

        return 1 + max(auras.strongestIncrease(AuraType.modFlightSpeed),
            auras.strongestIncrease(AuraType.modFlightSpeedNotStacking)) / 100.0f;
    }

    /// How fast its script or its path moves it: at a walk, at a run, or on wings its auras make faster than that.
    float pace(bool walk) const
    {
        import std.algorithm.comparison : max;

        const ground = speeds[walk ? MoveType.walk : MoveType.run];
        static if (isTbc)
            if (!walk && flightAuraFactor > 1)
                return max(ground, speeds[MoveType.flight]);
        return ground;
    }

    /// After its auras may have changed: how fast its wings carry it (a ridden gryphon's, a proto-drake's Flight).
    static if (isTbc)
    private void refreshFlight(MotionWorld world)
    {
        const flight = baseMoveSpeed[MoveType.flight] * auraSpeedFactor * flightAuraFactor;
        if (flight == speeds[MoveType.flight])
            return;
        speeds[MoveType.flight] = flight;
        world.sendToObservers(guid, splineSpeed(MoveType.flight, guid, flight));
    }

    /**
     * After its auras may have changed: its walk and run speeds by its strongest speed-up and slow, and held
     * where it is while rooted or stunned (a walk under way stops; stunned shows on its flags). The clients
     * are told what changed.
     */
    void refreshAuraMovement(MotionWorld world)
    {
        import dmangos.bytes : ByteWriter;
        import dmangos.world.spells.auras : AuraType;
        import dmangos.world.creatures.motion : stopMoving;
        import dmangos.protocol.opcodes : Opcode;

        const factor = (1 + auras.strongestIncrease(AuraType.modIncreaseSpeed) / 100.0f)
            * (1 + auras.strongestDecrease(AuraType.modDecreaseSpeed) / 100.0f);
        if (factor != auraSpeedFactor && factor > 0)
        {
            // (2.4.3: its swim and flight speeds too: the cores' estimate, TrinityCore 3.3.5's `Unit::UpdateSpeed`)
            static if (isTbc)
                static immutable types = [MoveType.walk, MoveType.run, MoveType.swim, MoveType.flight];
            else
                static immutable types = [MoveType.walk, MoveType.run];
            foreach (type; types)
                speeds[type] = speeds[type] / auraSpeedFactor * factor;
            auraSpeedFactor = factor;
            foreach (type; types)
                world.sendToObservers(guid, splineSpeed(type, guid, speeds[type]));
        }
        static if (isTbc)
            refreshFlight(world);
        // Its attack times by its haste and slows (Thunder Clap, Chilled): the template's, scaled; its casts too.
        {
            const castSpeed = auras.castTimeFactor();
            if (castSpeed != values.get!UNIT_MOD_CAST_SPEED)
            {
                values.set!UNIT_MOD_CAST_SPEED(castSpeed);
                world.flushCreature(this);
            }
            const melee = cast(uint)(template_.meleeBaseAttackTime * auras.attackTimeFactor(0) * scriptAttackTimePercent / 100),
                ranged = cast(uint)(template_.rangedBaseAttackTime * auras.attackTimeFactor(2));
            if (melee != values.get!UNIT_FIELD_BASEATTACKTIME || ranged != values.get!UNIT_FIELD_RANGEDATTACKTIME)
            {
                values.set!UNIT_FIELD_BASEATTACKTIME(melee);
                values.set!UNIT_FIELD_BASEATTACKTIME(1, melee);
                values.set!UNIT_FIELD_RANGEDATTACKTIME(ranged);
                world.flushCreature(this);
            }
        }
        struct MovementAura
        {
            AuraType aura;
            MovementFlags flag;
            imported!"dmangos.protocol.movement".SplineMode enable, disable;
        }

        import dmangos.protocol.movement : SplineMode, splineMode;

        static immutable MovementAura[] modes = [
            MovementAura(AuraType.waterWalk, MovementFlags.waterWalking, SplineMode.waterWalk, SplineMode.landWalk),
            MovementAura(AuraType.featherFall, MovementFlags.safeFall, SplineMode.featherFall, SplineMode.normalFall),
            MovementAura(AuraType.hover, MovementFlags.hover, SplineMode.hover, SplineMode.unhover),
        ];
        uint changedModes;
        foreach (mode; modes)
        {
            // (Its spawn's data may keep it hovering: `SPAWN_FLAG_HOVER`.)
            const enabled = auras.has(mode.aura) || (spawnHover && mode.flag == MovementFlags.hover);
            if (enabled == movement.has(mode.flag))
                continue;
            if (enabled)
                movement.flags |= mode.flag;
            else
                movement.flags &= ~mode.flag;
            changedModes |= mode.flag;
            world.sendToObservers(guid, splineMode(enabled ? mode.enable : mode.disable, guid));
        }
        const falling = !spline.finalized && (spline.flags & SplineFlags.falling);
        if (changedModes & MovementFlags.waterWalking)
        {
            lastSwimProbe = Vector3(float.nan, float.nan, float.nan);
            if (!falling && !flyingMovement)
            {
                const at = spline.finalized ? position : spline.position;
                if (world.waterSurface(Vector3(at.x, at.y, at.z)) > -200_000)
                    stopMoving(this, world);
            }
            refreshSwimming(world);
        }
        if (falling && movement.has(MovementFlags.hover))
            stopMoving(this, world);
        else if ((changedModes & ~movement.flags & (MovementFlags.hover | MovementFlags.waterWalking))
            || (falling && (changedModes & MovementFlags.safeFall)))
            fallToGround(this, world, falling);
        const held = immobilized;
        const flags = values.unitFlags;
        // Crowd control on its flags (CMaNGOS's `SetStunned`, `SetFleeing`, `SetConfused`, silence, pacify, disarm).
        import dmangos.world.spells.auras : crowdControlUnitFlags;

        uint flagged = (flags & ~crowdControlUnitFlags) | auras.crowdControlFlags;
        if (ai !is null && ai.fleeingAtLowHealth) // its own flight, not an aura's
            flagged |= UnitFlags.fleeing;
        // As a stun, fear or disorientation begins its cast stops; a silence stops a spell it prevents.
        if (ai !is null)
        {
            enum uint stopsAll = UnitFlags.stunned | UnitFlags.fleeing | UnitFlags.confused;
            if ((flagged & stopsAll) & ~(flags & stopsAll))
                ai.crowdControlBegan(silenceOnly: false);
            else if ((flagged & UnitFlags.silenced) && !(flags & UnitFlags.silenced))
                ai.crowdControlBegan(silenceOnly: true);
        }
        if (flagged != flags)
        {
            values.set!UNIT_FIELD_FLAGS(flagged);
            world.flushCreature(this);
        }
        if (held == auraHeld)
            return;
        auraHeld = held;
        if (held && !(spline.flags & SplineFlags.falling))
            stopMoving(this, world);
        world.sendToObservers(guid, imported!"dmangos.protocol.movement".splineMode(
            held ? imported!"dmangos.protocol.movement".SplineMode.root
                : imported!"dmangos.protocol.movement".SplineMode.unroot, guid));
    }

    /**
     * It becomes a creature of template `t` (a script's doing): its look, faction, flags, speeds and its
     * stats at its level are the new entry's; it keeps its guid, place, fight and its health's share.
     */
    void changeEntry(const(CreatureTemplate)* t, uint display, const ref CreatureParts parts, const ClientData client)
    {
        const maxHealth = values.maxHealth;
        const share = maxHealth ? float(values.health) / maxHealth : 1.0f;
        enum uint kept = UnitFlags.inCombat | UnitFlags.pvp | UnitFlags.stunned | UnitFlags.swimming
            | UnitFlags.playerControlled;
        const flags = values.unitFlags & kept;
        const level = values.level;
        template_ = t;
        setFields(display, level, parts, client);
        values.addFlags!UNIT_FIELD_FLAGS(flags);
        const health = cast(uint)(values.maxHealth * share);
        values.setHealth(health ? health : 1);
        factionTemplate = client.factionTemplates.lookup(t.faction);
        speeds[MoveType.walk] = baseMoveSpeed[MoveType.walk] * t.speedWalk * auraSpeedFactor;
        speeds[MoveType.run] = baseMoveSpeed[MoveType.run] * t.speedRun * auraSpeedFactor;
    }

    /**
     * `aura`, made by whoever cast it (`dmangos.world.spells.auraapplication.applyAura`), on it: another's of the same spell that
     * may not stay beside it goes, and it shows what it does to its look. Returns the aura it has now (the one it had,
     * one stack more: `isNew` false).
     */
    Aura receiveAura(Aura aura, out bool isNew, uint presetStacks = 0)
    {
        const diminishingTaunt = diminishesTaunts() && map !is null && map.world !is null && aura.duration > 0
            && !aura.positive && aura.has(AuraType.modTaunt);
        ubyte tauntStep;
        if (diminishingTaunt)
        {
            tauntStep = tauntReturns.step(map.world.serverTime(), hasTimedTaunt());
            const duration = NpcTauntReturns.duration(tauntStep, aura.duration);
            if (!duration)
                return null;
            aura.duration = aura.maxDuration = duration;
        }
        if (auto displaced = auras.displacedBy(aura, values)) // another's that may not stay
            loseAura(displaced);
        auto applied = auras.apply(aura, values, isNew, presetStacks);
        if (applied is null)
            return null;
        if (diminishingTaunt)
        {
            tauntReturns.landed(tauntStep, map.world.serverTime(), applied.duration);
            if (!isNew)
            {
                import std.algorithm.mutation : remove;

                // A refreshed taunt is the newest one for `tauntedBy` too.
                auras.list = auras.list.remove!(a => a is applied) ~ applied;
            }
        }
        static if (isWotlk)
            if (isNew && applied.has(AuraType.mirrorImage))
                mirrorCaster(applied);
        if (isNew && (applied.has(AuraType.mechanicImmunity) || applied.has(AuraType.mechanicImmunityMask)))
            foreach (other; auras.list.dup)
                if (other.purgedBy(applied))
                    loseAura(other);
        if (isNew && (applied.has(AuraType.transform) || applied.has(AuraType.mirrorImage)))
            refreshLook();
        refreshAuraStats(); // its armor, resistances and attack power at once (Sunder Armor's next blow)
        // Its crowd control at once (CMaNGOS's `SetStunned` as the aura lands), not at its next tick: a stun of a
        // tenth of a second (Arcane Explosion's on its caster) would run out first.
        // So are its attack and cast times and speeds (Thunder Clap, Chilled, Hamstring: CMaNGOS's
        // `ApplyAttackTimePercentMod`, `UpdateSpeed` as it lands).
        with (AuraType)
            if (isNew && (applied.has(modStun) || applied.has(modFear) || applied.has(modConfuse) || applied.has(modSilence)
                    || applied.has(modPacify) || applied.has(modDisarm) || applied.has(modRoot)
                    || applied.has(modMeleeHaste) || applied.has(modAttackSpeed) || applied.has(modRangedHaste)
                    || applied.has(modCastingSpeed) || applied.has(modDecreaseSpeed) || applied.has(modIncreaseSpeed)
                    || applied.has(modSpeedAlways) || applied.has(modSpeedNotStack) || flightAuraOf(applied)))
                if (auto motion = cast(MotionWorld) map)
                    refreshAuraMovement(motion);
        if (isNew && applied.spell.links.length && map !is null)
            linkedAuras(map.unitOf(this), applied);
        return applied;
    }

    /**
     * The model it shows: its newest transform's (a harmful one first: Hex over a shape it took), else its own
     * (CMaNGOS's `RestoreDisplayId`); a transform's model is in its amount (`auraapplication.transformLook`), as a
     * mirror image's is (its caster's, `mirrorCaster`).
     */
    void refreshLook()
    {
        if (!alive)
            return;
        int model;
        bool harmful;
        foreach (aura; auras.list)
            foreach (i; 0 .. 3)
                if ((aura.effects & (1 << i)) && (aura.type(i) == AuraType.transform
                        || aura.type(i) == AuraType.mirrorImage) && aura.amount[i] > 0 && (!harmful || !aura.positive))
                {
                    model = aura.amount[i];
                    harmful = !aura.positive;
                }
        values.set!UNIT_FIELD_DISPLAYID(model > 0 ? cast(uint) model : values.get!UNIT_FIELD_NATIVEDISPLAYID);
    }

    static if (isWotlk)
    {
        /// The unit whose looks it wears (aura 247's caster: a mage's Mirror Image), 0 for none.
        ulong mirrored() const
        {
            foreach (aura; auras.list)
                foreach (i; 0 .. 3)
                    if ((aura.effects & (1 << i)) && aura.type(i) == AuraType.mirrorImage)
                        return aura.caster;
            return 0;
        }

        /**
         * `SPELL_AURA_CLONE_CASTER` (247) on it: it wears its caster's model (in the aura's amount, as a transform's),
         * and `UNIT_FLAG2_MIRROR_IMAGE` (0x10) has the client ask for the rest (`CGUnit_C::RequestMirrorImageData`).
         */
        private void mirrorCaster(Aura aura)
        {
            import dmangos.protocol.updatefields : UNIT_FIELD_FLAGS_2;

            enum uint mirrorImageFlag = 0x10;
            auto caster = map.unit(aura.caster);
            auto fields = caster.fields;
            if (fields is null)
                return;
            foreach (i; 0 .. 3)
                if ((aura.effects & (1 << i)) && aura.type(i) == AuraType.mirrorImage)
                    aura.amount[i] = cast(int) fields.get!UNIT_FIELD_DISPLAYID;
            values.addFlags!UNIT_FIELD_FLAGS_2(mirrorImageFlag);
        }
    }

    /// Its aura goes (it ran out, `expired`, was dispelled or cancelled, or a script took it away): its script, and
    /// its spell's, hear of it.
    void loseAura(Aura aura, bool expired = false)
    {
        static if (tbcAuraTimers)
            clearCasterAuraTimer(map, guid, aura);
        auras.remove(aura, values);
        if (tauntReturns.hits && map !is null && map.world !is null && aura.maxDuration > 0 && !aura.positive
            && aura.has(AuraType.modTaunt) && !hasTimedTaunt())
            tauntReturns.ended(map.world.serverTime());
        refreshAuraStats(); // its stats back as the aura goes
        if (aura.has(AuraType.transform) || aura.has(AuraType.mirrorImage))
            refreshLook();
        if (auto caster = map.unit(aura.caster)) // its caster's class rules (Wyvern Sting's poison as it wakes)
            caster.auraEndedOn(map.unitOf(this), aura);
        vehicleAuraLost(this, aura); // (3.3.5a) the aura that seated its caster in it
        if (ai is null)
            return;
        if (aura.spell.links.length)
            linkedEnds(map.unitOf(this), aura);
        ai.auraLost(aura.caster, aura.spell.id);
        tellSpellAuraEnded(aura, expired);
    }

    private void tellSpellAuraEnded(Aura aura, bool expired)
    {
        import dmangos.scripting.api : AuraEnded, EntityRef;

        foreach (i; 0 .. 3)
            if (aura.effects & (1 << i))
                ai.spellScriptEvent(aura.spell, AuraEnded(EntityRef(aura.caster), EntityRef(guid), cast(ubyte) i, expired,
                    aura.scriptValue, spent: aura.type(i) == AuraType.schoolAbsorb && aura.amount[i] <= 0));
    }

    /// An aura can expire before the caster's completion reaches this creature's owner.
    package(dmangos.world) bool consumeChannelCompletion(uint spell, ulong caster, ulong token, size_t effect, uint now)
    {
        import std.algorithm.mutation : remove;

        if (auto aura = auras.find(spell, caster))
            if (aura.channelToken == token && !aura.detachedChannel && (aura.effects & (1u << effect)))
            {
                loseAura(aura, expired: true);
                map.flushCreature(this);
                return true;
            }
        foreach (i, result; expiredChannels)
            if (result.spell == spell && result.caster == caster && result.token == token)
            {
                expiredChannels = expiredChannels.remove(i);
                return cast(int)(result.deadline - now) > 0;
            }
        return false;
    }

    /// Its auras' time passes: their casters do what their ticks do; those that ended go.
    void updateAuras(int diff)
    {
        import std.algorithm.mutation : remove;
        import std.algorithm.searching : canFind;
        import std.random : uniform01;
        import dmangos.world.spells.auraapplication : channelAuraActive, updateFriendAreaAddons;
        import dmangos.world.spells.damage : crystalPrison, namedChannelTriggerEffect, namedCreatureChannelEffect;
        import dmangos.world.spells.huntermarks : endedHunterMarks, tracksHunterLifetime;
        import dmangos.world.spells.ids : noEffect;

        if (tracksHunterLifetime && map.world !is null && auras.list.length)
        {
            auto ended = endedHunterMarks(map.world.hunterMarks, auras.list);
            foreach (aura; ended)
                loseAura(aura);
            if (ended.length)
                map.flushCreature(this);
        }
        AuraTick[] ticks;
        Aura[] expired, heartbeats;
        auras.update(diff, ticks, expired, heartbeats);
        foreach (tick; ticks)
        {
            if (!alive)
                break;
            if (tick.aura.channelToken && namedChannelTriggerEffect(*tick.aura.spell) == tick.effect)
                continue; // Only the caster can confirm that the channel finished.
            if (tick.aura.caster
                && namedCreatureChannelEffect(*tick.aura.spell) != noEffect
                && !channelAuraActive(map.unitOf(this), tick.aura, true))
                continue;
            selfTick(tick.aura, tick.effect); // what heals or gives it power, whoever cast it
            if (auto caster = map.unit(tick.aura.caster)) // (and its caster's rules: Improved Mend Pet)
                caster.auraTick(this, tick.aura, tick.effect);
            else if (isPlayerGuid(tick.aura.caster)
                && tick.aura.type(tick.effect).among(AuraType.periodicDamage, AuraType.periodicLeech, AuraType.periodicManaLeech))
            {
                auto victim = map.unitOf(this);
                if (victim.map.world !is null) // its caster left this map: the tick is resolved for it
                    remotePeriodicCreatureTick(victim.map.world, victim, tick.aura,
                        tick.effect);
            }
        }
        // Crowd control breaking early (`SPELL_ATTR_HEARTBEAT_RESIST`).
        foreach (aura; heartbeats)
            if (!expired.canFind(aura) && uniform01(map.random) * 100 < aura.heartbeatChance)
                expired ~= aura;
        foreach (aura; expired)
        {
            const effect = aura.channelToken && !aura.detachedChannel
                ? namedChannelTriggerEffect(*aura.spell) : noEffect;
            if (alive && ai !is null && effect != noEffect && (aura.effects & (1u << effect)))
                if (auto context = ai.spellCaster().lore)
                {
                    const now = context.fleet.transportNow();
                    expiredChannels = expiredChannels.remove!(result => cast(int)(result.deadline - now) <= 0);
                    const grace = aura.spell.id == crystalPrison ? 6_000 : 5_000;
                    expiredChannels ~= ExpiredChannel(aura.spell.id, now + grace, aura.caster, aura.channelToken);
                }
            loseAura(aura, expired: true);
        }
        if (expired.length)
            map.flushCreature(this);
        if (alive && ai !is null && auras.list.length)
        {
            auto holder = ai.spellCaster();
            if (holder.lore !is null)
                updateFriendAreaAddons(holder);
        }
    }

    /**
     * A tick of an aura on it that heals it or gives it power, whoever cast it (a hunter's Mend Pet, its own Spirit
     * Bond, a voidwalker's Consume Shadows): `PERIODIC_HEAL` its amount (less by what it takes: `healingTaken`),
     * `OBS_MOD_HEALTH` and `OBS_MOD_MANA` that share of its maximum, `PERIODIC_ENERGIZE` its amount of its power;
     * shown in the combat log (`SMSG_PERIODICAURALOG`). Damage is its caster's doing (`UnitRef.auraTick`).
     */
    private void selfTick(Aura aura, size_t i)
    {
        import dmangos.bytes : ByteWriter;
        import dmangos.protocol.opcodes : Opcode;
        import dmangos.world.spells.ids : AuraType;

        const amount = aura.amount[i] > 0 ? aura.amount[i] : 0;
        const type = aura.type(i);
        uint power = 0, gained, healingAbsorbed;
        switch (type)
        {
        case AuraType.periodicHeal, AuraType.obsModHealth:
        {
            const health = values.health, top = values.maxHealth;
            uint heal = type == AuraType.obsModHealth ? cast(uint)(ulong(top) * amount / 100)
                : auras.healingTaken(amount, aura.spell.casting.school);
            if (type == AuraType.periodicHeal)
                healingAbsorbed = UnitRef.of(this, map).absorbHealing(aura.spell.casting.school, heal);
            gained = health + heal > top ? top - health : heal;
            values.setHealth(health + gained);
            break;
        }
        case AuraType.obsModMana, AuraType.periodicEnergize:
        {
            power = type == AuraType.obsModMana ? 0 : cast(uint) aura.misc(i);
            if (power > 4)
                return;
            const has = values.power(power), top = values.maxPower(power);
            const add = type == AuraType.obsModMana ? cast(uint)(ulong(top) * amount / 100) : amount;
            gained = has + add > top ? top - has : add;
            values.setPower(power, has + gained);
            break;
        }
        default:
            return;
        }
        map.sendToObservers(guid, periodicAuraLog(guid, aura, i, gained, power, healingAbsorbed));
        map.flushCreature(this);
    }

    /// Someone looks into its loot; the corpse lasts two minutes more at least.
    void inspectingLoot()
    {
        enum int minimumLootingTime = 2 * 60 * 1000;
        if (corpseTimer < minimumLootingTime)
            corpseTimer = minimumLootingTime;
    }

    /// Nothing left in its loot; it goes within two minutes.
    void lootedOut()
    {
        enum int minimumLootingTime = 2 * 60 * 1000;
        loot = null;
        // A creature with a skin to take is skinnable now; its corpse stays its full time for that.
        if (template_.skinningLootId && !skinned)
        {
            values.addFlags!UNIT_FIELD_FLAGS(unitFlagSkinnable);
            return;
        }
        if (corpseTimer > minimumLootingTime)
            corpseTimer = minimumLootingTime;
    }

    /// `UNIT_FLAG_SKINNABLE`: looted, and its skin is still on.
    enum uint unitFlagSkinnable = 0x04000000;

    /// Its skin was taken (cast at): the corpse goes once that loot is gone.
    bool skinned;

    /// Mechanics it ignores while tapped by a boosting group (`classic_changes.boost_crowd_control_immunity`).
    uint boostImmuneMask;

    /// Its pockets were emptied; they fill again at `pocketsRestockAt` (Unix time).
    bool pocketsEmptied;
    long pocketsRestockAt; /// ditto

    /// Whether it may be skinned now: dead, looted, with its skin still on.
    @property bool skinnable() const
    {
        return !alive && values.hasAnyFlag!UNIT_FIELD_FLAGS(unitFlagSkinnable);
    }

    /// The skill a skin of it takes: herbalism or mining for those `CreatureTypeFlags` says, else skinning.
    @property uint skinningSkill() const
    {
        enum uint skinWithHerbalism = 0x100, skinWithMining = 0x200;
        enum uint herbalism = 182, mining = 186, skinning = 393;
        return template_.typeFlags & skinWithHerbalism ? herbalism : template_.typeFlags & skinWithMining ? mining
            : skinning;
    }

    /// Its fighting mind (`dmangos.world.creatures.ai`).
    CreatureAI ai;

    /// The client data (factions, for its relations), and its faction template (null if unknown).
    const ClientData client;
    const(FactionTemplateEntry)* factionTemplate;

    /// It has health left.
    @property bool alive() const
    {
        return values.health > 0;
    }

    /// What the melee formulas (`dmangos.world.combat`) need of it now.
    private float[7] auraResistances = 0; /// what its auras last added to its armor and resistances (`refreshAuraStats`)
    private uint ownArmor; /// its armor before a script set it (`scriptArmor`; 0: not set)

    /// Its armor without its auras' is `armor` (0: its own again), as its script sets (`CreatureContext.armor`).
    package(dmangos.world) void scriptArmor(uint armor)
    {
        const added = cast(uint) auraResistances[0];
        const field = values.armor;
        const without = field > added ? field - added : 0;
        if (armor == 0)
        {
            if (ownArmor == 0)
                return;
            armor = ownArmor;
            ownArmor = 0;
        }
        else if (ownArmor == 0)
            ownArmor = without ? without : 1;
        values.setArmor(armor + added);
    }
    private float auraHealth = 0;         /// to its maximum health, likewise
    private float[3] auraDamage = 0;      /// to its blows' damage, by attack type, likewise
    private uint statsAuraChanges = uint.max; /// `auras.changes` its stats were last worked out at

    /// The maximum health `without` becomes with its auras.
    private float healthWithAuras(float without) const
    {
        import dmangos.world.spells.ids : AuraType;

        return (without + auras.total(AuraType.modIncreaseHealth) + auras.total(AuraType.modIncreaseMaxHealth))
            * auras.multiplier(AuraType.modIncreaseHealthPercent);
    }

    /**
     * Its armor, resistances, attack power and damage again from its auras (CMaNGOS's `UpdateResistances`,
     * `UpdateAttackPowerAndDamage`), when they changed: of what it has without them, `MOD_BASE_RESISTANCE_PCT`, the
     * flat `MOD_RESISTANCE` (Sunder Armor, Faerie Fire, Curse of the Elements) and the strongest
     * `MOD_RESISTANCE_EXCLUSIVE`, times `MOD_RESISTANCE_PCT`; `MOD_ATTACK_POWER` and `MOD_RANGED_ATTACK_POWER`
     * (Demoralizing Shout), and its blows by them (a fourteenth of it a second of its swing); its maximum health from
     * `MOD_INCREASE_HEALTH` and its percentage, its health kept as the same share of it. What its auras added
     * before is taken off first, so what else set them (a GM's `.modify`, a script) stays. A pet's are its own
     * (`showPetStats`); a charmed creature keeps these.
     */
    void refreshAuraStats()
    {
        import std.algorithm.comparison : max;
        import dmangos.world.spells.ids : AuraType;

        if ((petData !is null && petData.base.health) || statsAuraChanges == auras.changes)
            return;
        statsAuraChanges = auras.changes;
        foreach (uint school; 0 .. 7)
        {
            const mask = 1 << school;
            bool matches(int misc) { return (misc & mask) != 0; }
            const without = max(0.0f, cast(float) values.get!UNIT_FIELD_RESISTANCES(school) - auraResistances[school]);
            float value = without * auras.multiplier(AuraType.modBaseResistancePct, &matches)
                + auras.totalByMiscMask(AuraType.modResistance, mask)
                + auras.greatestByMiscMask(AuraType.modResistanceExclusive, mask);
            value = max(0.0f, value * auras.multiplier(AuraType.modResistancePct, &matches));
            values.set!UNIT_FIELD_RESISTANCES(school, cast(uint) value);
            auraResistances[school] = cast(uint) value - without;
        }
        const int[2] mods = [auras.total(AuraType.modAttackPower), auras.total(AuraType.modRangedAttackPower)];
        values.set!UNIT_FIELD_ATTACK_POWER_MODS(cast(uint) cast(ushort) cast(short) mods[0]);
        values.set!UNIT_FIELD_RANGED_ATTACK_POWER_MODS(cast(uint) cast(ushort) cast(short) mods[1]);
        const uint[3] swing = [values.get!UNIT_FIELD_BASEATTACKTIME(0), values.get!UNIT_FIELD_BASEATTACKTIME(1),
            values.get!UNIT_FIELD_RANGEDATTACKTIME];
        void blows(size_t type, float delegate() min_, void delegate(float) setMin, float delegate() max_,
            void delegate(float) setMax)
        {
            const more = mods[type == 2] / 14.0f * swing[type] / 1000.0f;
            const low = min_() - auraDamage[type], high = max_() - auraDamage[type];
            setMin(max(0.0f, low + more));
            setMax(max(0.0f, high + more));
            auraDamage[type] = max_() - high;
        }
        const without = max(1.0f, values.maxHealth - auraHealth), most = max(1.0f, healthWithAuras(without));
        if (most != values.maxHealth)
        {
            const share = values.maxHealth ? cast(double) values.health / values.maxHealth : 0;
            values.setMaxHealth(cast(uint) most);
            if (values.health)
                values.setHealth(max(1u, cast(uint)(share * cast(uint) most + 0.5)));
            auraHealth = cast(uint) most - without;
        }
        blows(0, () => values.get!UNIT_FIELD_MINDAMAGE, (float v) { values.set!UNIT_FIELD_MINDAMAGE(v); },
            () => values.get!UNIT_FIELD_MAXDAMAGE, (float v) { values.set!UNIT_FIELD_MAXDAMAGE(v); });
        blows(1, () => values.get!UNIT_FIELD_MINOFFHANDDAMAGE, (float v) { values.set!UNIT_FIELD_MINOFFHANDDAMAGE(v); },
            () => values.get!UNIT_FIELD_MAXOFFHANDDAMAGE, (float v) { values.set!UNIT_FIELD_MAXOFFHANDDAMAGE(v); });
        blows(2, () => values.get!UNIT_FIELD_MINRANGEDDAMAGE, (float v) { values.set!UNIT_FIELD_MINRANGEDDAMAGE(v); },
            () => values.get!UNIT_FIELD_MAXRANGEDDAMAGE, (float v) { values.set!UNIT_FIELD_MAXRANGEDDAMAGE(v); });
    }

    /**
     * It swings an off hand even without an off-hand weapon: its template says so
     * (`CREATURE_EXTRA_FLAG_DUAL_WIELD_FORCED`), or a Dual Wield spell (674) taught it (CMaNGOS's `SetCanDualWield`).
     */
    bool canDualWield;

    /// Whether it holds a weapon in `hand` (0 the main hand, 1 the off hand, 2 the ranged slot).
    bool holdsWeapon(size_t hand) const
    {
        enum uint itemClassWeapon = 2;
        static if (isWotlk)
            return heldClass[hand] == itemClassWeapon;
        else
            return (values.get!UNIT_VIRTUAL_ITEM_INFO(2 * hand) & 0xFF) == itemClassWeapon;
    }

    /// Whether it swings an off hand: it holds a weapon there (CMaNGOS's `Creature::hasWeapon(OFF_ATTACK)`), or may anyway.
    bool hasOffhandWeapon() const
    {
        return canDualWield || holdsWeapon(1);
    }

    Fighter fighter() const
    {
        enum uint rankWorldBoss = 3;              // the world boss rank
        Fighter f;
        f.guid = guid_;
        f.worldBoss = template_.rank == rankWorldBoss;
        f.level = values.level;
        f.position = movement.position;
        f.combatReach = values.get!UNIT_FIELD_COMBATREACH;
        f.runningAround = !spline.finalized && !(movement.flags & MovementFlags.walkMode);
        f.swimming = movement.has(MovementFlags.swimming);
        f.alive = alive;
        f.standing = values.getByte!UNIT_FIELD_BYTES_1(0) == 0;
        f.damage = [[values.get!UNIT_FIELD_MINDAMAGE, values.get!UNIT_FIELD_MAXDAMAGE],
            [values.get!UNIT_FIELD_MINOFFHANDDAMAGE, values.get!UNIT_FIELD_MAXOFFHANDDAMAGE],
            [values.get!UNIT_FIELD_MINRANGEDDAMAGE, values.get!UNIT_FIELD_MAXRANGEDDAMAGE]];
        // A hunter's pet hits by its mood (its happiness, the fourth power).
        {
            import dmangos.world.creatures.pet : PetState, PetType;
            import dmangos.world.creatures.pethandlers : moodDamageFactor;

            if (const pet = petData)
                if (pet.type == PetType.hunter)
                {
                    const factor = moodDamageFactor(values.power(4));
                    f.damage[0][0] *= factor;
                    f.damage[0][1] *= factor;
                }
        }
        const school = scriptMeleeSchool >= 0 ? uint(scriptMeleeSchool) : template_.damageSchool;
        f.damageSchool[] = school;
        f.creatureType = template_.creatureType;
        static if (isWotlk)
        {
            import dmangos.world.combat : traitOf;

            f.trait = traitOf(template_.entry);
        }
        f.dualWield = hasOffhandWeapon; // its swings miss more, as a player's do with two weapons
        {
            import dmangos.world.combat : AttackType, DamageMods;

            if (auras.list.length) // its own auras: an enrage's damage, a curse's damage taken; stealth
            {
                import dmangos.world.spells.ids : AuraType;

                DamageMods.of(auras, (ubyte) => -1, (AttackType) => school).into(f);
                f.stealthFrom(auras);
                static if (isTbc) // (Sunwell Radiance: "reducing the enemies' chance to dodge by $s2%")
                    f.dodgedLess = -auras.total(AuraType.modEnemyDodge);
            }
            import dmangos.world.combat : Immunities;

            const mechanics = template_.mechanicImmuneMask | boostImmuneMask;
            const schools = template_.schoolImmuneMask | scriptSchoolImmune;
            if (auras.list.length || mechanics || schools || immunitySet.any)
                f.immune = Immunities.of(auras, mechanics, schools, immunitySet);
            if (scriptTauntImmune)
            {
                import dmangos.world.spells.ids : AuraType, SpellEffect;

                f.immune.add(0, SpellEffect.attackMe);
                f.immune.add(1, AuraType.modTaunt);
            }
            if (auras.list.length)
            {
                f.attackerChancesFrom(auras);
                f.invisibilityFrom(auras);
            }
        }
        // Crit, dodge, parry and block chances: 5% each for creatures, and what its auras add (a hunter pet's
        // Ferocity, an enrage's crit, a Forever Intimidation's 100 on its stunning blow: 290, all crit).
        f.crit = f.dodge = f.parry = f.block = 5;
        if (petData !is null)
            f.crit += petData.ownerShare.crit;
        if (auras.list.length)
        {
            import dmangos.world.spells.ids : AuraType;

            f.crit += auras.total(AuraType.modCritPercent) + auras.total(AuraType.modCritChanceAll);
            f.hitBonus += auras.total(AuraType.modHitChance); // Insect Swarm's less
            // Its physical blows' flat part (`MOD_DAMAGE_DONE` of physical: Curse of Weakness's less), as CMaNGOS's
            // `MeleeDamageBonusDone` adds it to a creature's blows as to a player's.
            const physical = auras.totalByMiscMask(AuraType.modDamageDone, 1);
            foreach (type; 0 .. 3)
                if (f.damageSchool[type] == 0)
                    f.weaponDamageFlat[type] = physical;
            f.dodge += auras.total(AuraType.modDodgePercent);
            f.parry += auras.total(AuraType.modParryPercent);
            f.block += auras.total(AuraType.modBlockPercent);
        }
        f.canParry = !(template_.extraFlags & CreatureExtraFlag.noParry);
        f.canBlock = !(template_.extraFlags & CreatureExtraFlag.noBlock);
        f.neverCrushes = (template_.extraFlags & CreatureExtraFlag.neverCrushes) != 0;
        f.armor = values.get!UNIT_FIELD_RESISTANCES(0);
        f.evading = ai !is null && ai.evading;
        return f;
    }

    /**
     * Takes `damage` from its health. Returns whether that killed it;
     * the caller then lets it die (`die`).
     */
    bool takeDamage(uint damage)
    {
        const health = values.health;
        // Death prevention: its script keeps it at 1 health.
        if (health <= damage && ai !is null && ai.deathPrevention)
        {
            values.setHealth(1u);
            return false;
        }
        if (health <= damage)
        {
            values.setHealth(0u);
            return true;
        }
        values.setHealth(health - damage);
        return false;
    }

    /**
     * It has just died, as far as there is death yet: it stops where it is and
     * moves no more; its corpse stays (despawning, respawning and loot come with death proper).
     */
    void die(MotionWorld world, long now)
    {
        import std.random : uniform;
        import dmangos.world.creatures.motion : IdleMovement, stopMoving;

        // Its corpse lasts by its rank, at most 90% of its
        // respawn time (random between the spawn's two), which counts from now; it no longer offers its services.
        const respawnDelay = spawn.respawnSecondsMax > spawn.respawnSeconds
            ? uniform!"[]"(spawn.respawnSeconds, spawn.respawnSecondsMax) : spawn.respawnSeconds;
        uint decay = corpseLifetime;
        if (decay > respawnDelay * 9 / 10)
            decay = respawnDelay * 9 / 10;
        corpseTimer = decay * 1000;
        respawnAt = now + respawnDelay;
        if (loot !is null)
        {
            loot.sendReleaseForAll(); // close a pickpocketing window before generating body loot
            loot = null;
        }
        auto map = cast(Map) world;
        foreach (aura; auras.list.dup) // every aura goes on death; its caster's class rules hear of it (Curse of Doom)
        {
            auras.remove(aura, values);
            if (map !is null)
            {
                if (auto caster = map.unit(aura.caster))
                    caster.auraDiedWith(this, aura);
                vehicleAuraLost(this, aura);
                if (ai !is null && ai.notifiesAuraEndOnDeath(aura.spell.id))
                    tellSpellAuraEnded(aura, expired: false);
            }
        }
        expiredChannels = null;
        values.set!UNIT_NPC_FLAGS(0u);
        stopMoving(this, world);
        generator = idleMovement();
        attackers = null;
        values.set!UNIT_FIELD_TARGET(0UL);
        values.removeFlags!UNIT_FIELD_FLAGS(UnitFlags.inCombat);
        if (ai !is null)
            ai.died();
        if (map !is null)
        {
            passengerDied(this);
            emptySeats(this, gone: false);
        }
    }

    uint corpseSeconds; /// how long a script has its corpse stay; 0: as its rank gives

    private uint corpseLifetime() const
    {
        if (corpseSeconds)
            return corpseSeconds;
        static immutable uint[5] decayByRank = [60, 300, 300, 3600, 300]; // normal, elite, rare elite, boss, rare
        return decayByRank[template_.rank < decayByRank.length ? template_.rank : 0];
    }

    /// A summon has no respawn delay. If its summon type leaves a corpse, keep it for its loot.
    package(dmangos.world) bool retainSummonedLootCorpse()
    {
        import std.algorithm.comparison : among, min;

        with (TempSpawnType)
            if (corpseTimer || summon.type.among(none, corpse, timedOrCorpse, timedOutOfCombatOrCorpse))
                return false;
        corpseTimer = corpseLifetime * 1000;
        if (summon.type.among(TempSpawnType.corpseTimed, TempSpawnType.timed))
            corpseTimer = min(corpseTimer, summon.timer);
        return corpseTimer > 0;
    }

    /// It goes from `map` (its owner took it away: a totem); alive, its script hears of it (`Unsummoned`).
    package(dmangos.world) void unsummon(Map map)
    {
        if (ai !is null)
            ai.unsummoned();
        map.removeObject(guid);
    }

    /**
     * Movement on each tick: follows the walk under way, then lets the movement generator
     * decide, starting it on the first tick.
     */
    void tick(MotionWorld world, int diff)
    {
        if (questActorWait > 0)
        {
            auto combat = cast(Map) world;
            if (combat !is null && combat.unit(questActorWaitFor))
                questActorWait = 0;
            else if ((questActorWait -= diff) > 0)
                return;
        }
        if (!motionStarted)
        {
            motionStarted = true;
            generator.initialize(this, world);
        }
        if (summon.type != TempSpawnType.none && summon.update(this, diff))
        {
            if (auto combat = cast(Map) world)
            {
                // Alive, its own script and its summoner's hear it went.
                if (ai !is null)
                    ai.unsummoned();
                if (alive && summon.summoner)
                    if (auto summoner = combat.creatureAt(summon.summoner))
                        if (summoner.ai !is null)
                            summoner.ai.summonedGone(guid);
                combat.corpseExpired(this); // its summoned time is up: it goes
            }
            return;
        }
        if (addonAurasDue && alive)
            if (auto combat = cast(Map) world)
                castAddonAuras();
        if (!alive)
        {
            // A corpse: rolls on its loot end; when its time is up it goes.
            if (loot !is null)
                loot.update();
            corpseTimer -= diff;
            if (corpseTimer <= 0)
                if (auto combat = cast(Map) world)
                    combat.corpseExpired(this);
            return;
        }
        if (auras.list.length)
            if (auto combat = cast(Map) world)
                updateAuras(diff);
        if (!alive)
            return;
        enum uint crowdControlFlags = UnitFlags.stunned | UnitFlags.fleeing | UnitFlags.confused | UnitFlags.silenced
            | UnitFlags.pacified | UnitFlags.disarmed;
        enum movementAuraFlags = MovementFlags.waterWalking | MovementFlags.safeFall | MovementFlags.hover;
        if (auras.list.length || auraHeld || auraSpeedFactor != 1
            || flightChanged || (movement.flags & movementAuraFlags)
            || (values.unitFlags & crowdControlFlags))
            refreshAuraMovement(world);
        refreshAuraStats(); // (an aura gone since: its stats back)
        if (petData !is null && petData.statsShownAt != auras.changes) // a pet's stats are made of its auras too
        {
            import dmangos.world.creatures.pet : showPetStats;

            showPetStats(this);
            world.flushCreature(this);
        }
        if (spline.finalized)
            thrown = false;
        if (!spline.finalized && (thrown || (spline.flags & SplineFlags.falling)))
        {
            followSpline(this, diff);
            if (spline.finalized)
                refreshSwimming(world);
            return;
        }
        if (ai !is null)
            if (cast(Map) world !is null) // a map ticks it (a test's motion world does not fight)
                ai.update(diff);
        if (vehicleId && !accessoriesSeated)
            seatAccessories(this);
        followSpline(this, diff);
        generator.update(this, world, diff);
        if (seating !is null) // (3.3.5a) a vehicle walking or flying (a scripted flight): its passengers with it
            carryPassengers(this);
    }

    /// Before replaying an outdoor escort or follower, allow its player to reconnect through the gateway.
    package(dmangos.world) int questActorWait;
    package(dmangos.world) ulong questActorWaitFor;

    /// What a create block shows of it: a unit with its movement, its walk and public fields.
    UpdateData appearance(uint serverTime) const
    {
        UpdateData update;
        const block = motion(serverTime);
        update.addCreate(UpdateType.createObject, guid_, block, values, seenByEveryone);
        return update;
    }

    /**
     * See `Idler.idleFor`: alive, standing, without auras, timers or anything for its AI to do, it
     * only waits for its movement generator's next step; a corpse without loot only waits to go.
     */
    @property int idleFor() const
    {
        if (!motionStarted || ridingPlatform)
            return 0;
        if (!alive)
            return loot is null && corpseTimer > 0 ? corpseTimer : 0;
        if (summon.timed || auras.list.length || !spline.finalized || (ai !is null && ai.active))
            return 0;
        return generator.idleFor(this);
    }

    /// See `Moving.resting`: idle, standing, and started (a creature needs its first tick).
    @property bool resting() const
    {
        import dmangos.world.creatures.motion : IdleMovement;

        return motionStarted && spline.finalized && !ridingPlatform && cast(const IdleMovement) generator !is null
            && (ai is null || !ai.active) && alive && auras.list.length == 0 && !summon.timed;
    }

    /// See `Replicable.motion`: living, with its speeds and the walk under way.
    MovementBlock motion(uint serverTime) const
    {
        MovementBlock block;
        block.flags = UpdateFlags.all | UpdateFlags.living | UpdateFlags.hasPosition;
        block.info = movement;
        block.info.time = serverTime;
        block.speeds = speeds;
        block.spline = &spline;
        block.vehicleId = vehicleId;
        return block;
    }

    /**
     * Writes everything about the creature that changes once it exists, for its next owner to go on
     * with (docs/CLUSTER.md): every field, its movement and walk, its movement generator's
     * state and its vendor stock.
     */
    void saveState(ref ByteWriter w, uint now, const LootItem claimed = null, ulong looter = 0,
        scope const uint* factionOverride = null) const
    {
        w.put(cast(ushort) values.length);
        foreach (slot; 0 .. values.length)
            w.put(factionOverride !is null && slot == UNIT_FIELD_FACTIONTEMPLATE ? *factionOverride : values[slot]);
        movement.write(w);
        foreach (speed; speeds)
            w.put(speed);
        spline.writeExact(w);
        w.put(positionTimer);
        w.put(motionStarted);
        saveMovement(w, generator);
        w.put(cast(ushort) vendorStock.items.length);
        foreach (item, stock; vendorStock.items)
        {
            w.put(item);
            w.put(stock.count);
            w.put(stock.lastIncrement);
        }
        (cast() ai).saveBehaviour(w); // its script's state (docs/SCRIPTING.md)
        ai.saveEventAi(w);
        ai.saveGroundHandoff(w);
        ai.saveCastHandoff(w);
        w.put(lootRecipient);
        w.put(lootGroupRecipient);
        ai.saveCombat(w);
        auras.saveState(w);
        w.put(auraSpeedFactor);
        w.put(auraHeld);
        w.put(corpseTimer);
        w.put(now);
        w.put(respawnAt);
        w.put(skinned);
        w.put(pocketsEmptied);
        w.put(pocketsRestockAt);
        w.put(loot !is null);
        if (loot !is null)
            loot.saveHandoff(w, claimed, looter, withCoinPayout: true);
        const channel = ai.hasCreatureChannel;
        const taunt = tauntReturns.hits != 0;
        if (expiredChannels.length || channel || taunt)
        {
            w.put(cast(uint) expiredChannels.length | (taunt ? savedTauntReturns : 0));
            foreach (ref result; expiredChannels)
            {
                w.put(result.spell);
                w.put(result.deadline);
                w.put(result.caster);
                w.put(result.token);
            }
        }
        if (taunt)
        {
            w.put(tauntReturns.hits);
            w.put(cast(int)(tauntReturns.resetAt - now));
        }
        if (channel)
            ai.saveCreatureChannel(w);
    }

    /**
     * Reads what `saveState` wrote into a creature made anew from the same spawn (whose generator was
     * chosen as for any spawn): it is then the creature its last owner had, where it had it.
     */
    void loadState(ref ByteReader r, uint now, const(SpellInfo)* delegate(uint) spell = null,
        const WaypointStore waypoints = null)
    {
        import std.algorithm.comparison : max;

        // Its armor, resistances and blows as it spawns, not as saved: what its auras added is in the saved ones,
        // and its auras, back with it, add it again (`refreshAuraStats`).
        uint[7] spawnResistances;
        float[6] spawnDamage;
        foreach (uint school; 0 .. 7)
            spawnResistances[school] = values.get!UNIT_FIELD_RESISTANCES(school);
        spawnDamage = [values.get!UNIT_FIELD_MINDAMAGE, values.get!UNIT_FIELD_MAXDAMAGE,
            values.get!UNIT_FIELD_MINOFFHANDDAMAGE, values.get!UNIT_FIELD_MAXOFFHANDDAMAGE,
            values.get!UNIT_FIELD_MINRANGEDDAMAGE, values.get!UNIT_FIELD_MAXRANGEDDAMAGE];
        const count = r.read!ushort;
        foreach (slot; 0 .. count)
        {
            const value = r.read!uint;
            if (slot < values.length)
                values.setSlot(slot, value);
        }
        if (petData is null && !petOwner) // (a pet's stats are its own: `showPetStats`)
        {
            foreach (uint school; 0 .. 7)
                values.set!UNIT_FIELD_RESISTANCES(school, spawnResistances[school]);
            values.set!UNIT_FIELD_MINDAMAGE(spawnDamage[0]);
            values.set!UNIT_FIELD_MAXDAMAGE(spawnDamage[1]);
            values.set!UNIT_FIELD_MINOFFHANDDAMAGE(spawnDamage[2]);
            values.set!UNIT_FIELD_MAXOFFHANDDAMAGE(spawnDamage[3]);
            values.set!UNIT_FIELD_MINRANGEDDAMAGE(spawnDamage[4]);
            values.set!UNIT_FIELD_MAXRANGEDDAMAGE(spawnDamage[5]);
        }
        auraResistances[] = 0;
        auraDamage[] = 0;
        auraHealth = 0;
        statsAuraChanges = uint.max;
        values.clearChanges();
        movement = MovementInfo.read(r);
        scriptFlying = movement.has(MovementFlags.levitating);
        foreach (ref speed; speeds)
            speed = r.read!float;
        spline = MoveSpline.readExact(r);
        positionTimer = r.read!int;
        motionStarted = r.read!bool;
        generator = readMovement(r, this, waypoints, generator);
        vendorStock.items = null;
        foreach (_; 0 .. r.read!ushort)
        {
            const item = r.read!uint;
            vendorStock.items[item] = VendorStocks.Stock(r.read!uint, r.read!long);
        }
        ai.loadBehaviour(r);
        ai.loadEventAi(r);
        ai.loadGroundHandoff(r);
        ai.loadCastHandoff(r);
        lootRecipient = r.read!ulong;
        lootGroupRecipient = r.read!uint;
        ai.loadCombat(r, waypoints);
        auras.loadState(r, values, spell);
        if (petData is null && !petOwner)
        {
            // Its maximum health is the saved one (a script or the raid's size may have set it), its auras' part in it.
            const factor = healthWithAuras(1) - healthWithAuras(0);
            if (factor > 0)
                auraHealth = values.maxHealth - (values.maxHealth - healthWithAuras(0)) / factor;
        }
        auraSpeedFactor = r.read!float;
        auraHeld = r.read!bool;
        corpseTimer = r.read!int;
        const transit = cast(int)(now - r.read!uint);
        if (corpseTimer > 0 && transit > 0)
            corpseTimer = max(1, corpseTimer - transit);
        respawnAt = r.read!long;
        skinned = r.read!bool;
        pocketsEmptied = r.read!bool;
        pocketsRestockAt = r.read!long;
        if (r.read!bool)
            loot = Loot.loadHandoff(guid, r, withCoinPayout: true);
        expiredChannels = null;
        tauntReturns = NpcTauntReturns.init;
        if (!r.empty)
        {
            const extension = r.read!uint;
            foreach (_; 0 .. (extension & ~savedTauntReturns))
            {
                const result = ExpiredChannel(r.read!uint, r.read!uint, r.read!ulong, r.read!ulong);
                if (cast(int)(result.deadline - now) > 0)
                    expiredChannels ~= result;
            }
            if (extension & savedTauntReturns)
                tauntReturns = NpcTauntReturns(r.read!ubyte, now + r.read!int - max(0, transit));
        }
        if (!r.empty)
            ai.loadCreatureChannel(r, transit);
        values.clearChanges();
    }

private:
    void setFields(uint display, uint level, const ref CreatureParts parts, const ClientData client)
    {
        alias t = template_;
        values.set!OBJECT_FIELD_GUID(guid_);
        values.set!OBJECT_FIELD_TYPE(TypeMask.object | TypeMask.unit);
        values.set!OBJECT_FIELD_ENTRY(t.entry);
        const scale = t.scale > 0 ? t.scale : client.displayScale(display);
        values.set!OBJECT_FIELD_SCALE_X(scale);

        // Class, gender, power type, model.
        enum : ubyte { powerMana = 0, powerRage = 1, powerEnergy = 3 }
        const powerType = t.unitClass == 1 ? powerRage : t.unitClass == 4 ? powerEnergy : powerMana;
        values.set!UNIT_FIELD_BYTES_0(uint(t.unitClass) << 8 | uint(parts.gender) << 16 | uint(powerType) << 24);
        values.set!UNIT_FIELD_DISPLAYID(display);
        values.set!UNIT_FIELD_NATIVEDISPLAYID(display);
        values.set!UNIT_FIELD_BOUNDINGRADIUS(parts.boundingRadius * scale);
        static if (isWotlk) // (3.3.5a: how high a hovering unit floats; 1 by default)
            values.set!(imported!"dmangos.protocol.updatefields".UNIT_FIELD_HOVERHEIGHT)(1.0f);
        values.set!UNIT_FIELD_COMBATREACH(parts.combatReach * scale);
        values.set!UNIT_MOD_CAST_SPEED(1.0f);

        // Health, mana, armor, attack power and damage from the class stats, or the template's.
        values.setLevel(level);
        const combat = selectLevel(*t, level, parts.hasClassStats ? &parts.classStats : null);
        const health = combat.health, mana = combat.mana;
        values.set!UNIT_FIELD_RESISTANCES(0, cast(uint) combat.armor);
        ownArmor = 0;
        foreach (uint school; 1 .. 7)
            values.set!UNIT_FIELD_RESISTANCES(school, cast(uint) t.resistance(school));
        values.set!UNIT_FIELD_ATTACK_POWER(cast(int) combat.meleeAttackPower);
        values.set!UNIT_FIELD_RANGED_ATTACK_POWER(cast(int) combat.rangedAttackPower);
        values.set!UNIT_FIELD_MINDAMAGE(combat.damage[0][0]);
        values.set!UNIT_FIELD_MAXDAMAGE(combat.damage[0][1]);
        values.set!UNIT_FIELD_MINOFFHANDDAMAGE(combat.damage[1][0]);
        values.set!UNIT_FIELD_MAXOFFHANDDAMAGE(combat.damage[1][1]);
        values.set!UNIT_FIELD_MINRANGEDDAMAGE(combat.damage[2][0]);
        values.set!UNIT_FIELD_MAXRANGEDDAMAGE(combat.damage[2][1]);
        // Its fields as it spawns, without its auras' part (`refreshAuraStats`): worked out again at its next update.
        auraResistances[] = 0;
        auraDamage[] = 0;
        auraHealth = 0;
        statsAuraChanges = uint.max;
        values.setHealth(health);
        values.setMaxHealth(health);
        values.setPower(0, mana);
        values.setMaxPower(0, mana);
        values.setMaxPower(1, 1000u); // rage
        values.setMaxPower(3, 100u);  // energy
        values.setPower(3, 100u);

        // Faction, flags, attack times.
        values.setFactionTemplate(t.faction);
        values.set!UNIT_NPC_FLAGS(t.npcFlags);
        values.set!UNIT_FIELD_FLAGS(t.unitFlags);
        values.set!UNIT_DYNAMIC_FLAGS(t.dynamicFlags);
        scriptAttackTimePercent = 100;
        scriptMeleeSchool = -1;
        scriptSchoolImmune = 0;
        scriptTauntImmune = false;
        values.set!UNIT_FIELD_BASEATTACKTIME(t.meleeBaseAttackTime);
        values.set!UNIT_FIELD_BASEATTACKTIME(1, t.meleeBaseAttackTime);
        canDualWield = (t.extraFlags & CreatureExtraFlag.dualWieldForced) != 0;
        values.set!UNIT_FIELD_RANGEDATTACKTIME(t.rangedBaseAttackTime);
        values.setByte!UNIT_FIELD_BYTES_2(0, cast(ubyte) sheathMelee);
        values.setByte!UNIT_FIELD_BYTES_2(1, cast(ubyte) unitByte2FlagAuras);

        // What it holds.
        foreach (slot, ref item; parts.equipment)
            if (item.display)
                setVirtualItem(slot, item);

        // The addon: mount, stand and sheath state, looping emote.
        if (const addon = parts.addon)
        {
            values.set!UNIT_FIELD_MOUNTDISPLAYID(addon.mount);
            values.setByte!UNIT_FIELD_BYTES_1(0, cast(ubyte) addon.standState);
            values.setByte!UNIT_FIELD_BYTES_2(0, cast(ubyte) addon.sheathState);
            values.set!UNIT_NPC_EMOTESTATE(addon.emote);
        }
    }
}

/// One of the template's models, each as likely; an invisible one before all others.
uint chooseDisplay(const ref CreatureTemplate t, ref Random rng)
{
    if (t.unseenModel)
        return t.unseenModel;
    uint[4] models;
    size_t count;
    foreach (model; t.modelIds)
        if (model)
            models[count++] = model;
    return count ? models[uniform(0, count, rng)] : 0;
}

/// The level: between the template's minimum and maximum.
uint chooseLevel(const ref CreatureTemplate t, ref Random rng)
{
    const low = max(1, min(t.minLevel, t.maxLevel)), high = max(low, max(t.minLevel, t.maxLevel));
    return low == high ? low : uniform!"[]"(low, high, rng);
}

unittest
{
    import dmangos.world.tests.testdata : testClientData;

    CreatureTemplate hogger;
    hogger.entry = 448;
    hogger.name = "Hogger";
    hogger.minLevel = hogger.maxLevel = 11;
    hogger.modelId1 = 384;
    hogger.faction = 20;
    hogger.unitClass = 1;
    hogger.healthMultiplier = 3;
    hogger.meleeBaseAttackTime = 2000;
    hogger.npcFlags = 2;
    hogger.speedRun = 1.14286f;
    auto rng = Random(1);
    auto marker = hogger;
    marker.unseenModel = 11_686;
    assert(chooseDisplay(marker, rng) == 11_686);
    assert(chooseDisplay(hogger, rng) == 384 && chooseLevel(hogger, rng) == 11);

    CreatureParts parts;
    parts.classStats = CreatureClassStats(74, 0, 10.5f, 30, 4, 400);
    parts.hasClassStats = true;
    const spawn = CreatureSpawn(89, 448, 0, -9726, 1019, 45, 1.5f);
    auto creature = new Creature(spawn, &hogger, 384, 11, parts, testClientData());
    assert(highGuidOf(creature.guid) == HighGuid.unit && counterOf(creature.guid) == 89);
    assert(creature.values[OBJECT_FIELD_ENTRY] == 448 && creature.values[UNIT_FIELD_MAXHEALTH] == 222);
    // The combat numbers: armor 400, attack power 30; damage over its 2 s swing:
    // ((10.5 + 30 / 14) * 2) plus the attack power's 30 * 2 / 14 again (physical damage), up to 1.5 times the base.
    assert(creature.values[UNIT_FIELD_RESISTANCES] == 400 && creature.values.get!UNIT_FIELD_ATTACK_POWER == 30);
    const minDamage = creature.values.get!UNIT_FIELD_MINDAMAGE, maxDamage = creature.values.get!UNIT_FIELD_MAXDAMAGE;
    assert(minDamage > 29.56f && minDamage < 29.58f && maxDamage > 40.06f && maxDamage < 40.08f);
    assert(creature.values.get!UNIT_FIELD_MINOFFHANDDAMAGE > 14.78f, "the off hand: half");
    assert(creature.values[UNIT_NPC_FLAGS] == 2);
    assert(creature.values.getByte!UNIT_FIELD_BYTES_0(3) == 1, "a warrior uses rage");
    assert(creature.speeds[MoveType.run] > 7.9f && creature.appearance(0).blockCount == 1);

    // Its crit: 5%, and what its auras add, all crit (290: a Forever Intimidation's 100 on the pet) as melee crit.
    import dmangos.world.spells.auras : AuraType, makeAura;
    import dmangos.world.spells : SpellInfo;
    import dmangos.world.spells.ids : SpellEffect;
    import std.typecons : Yes;

    assert(creature.fighter.crit == 5);
    static SpellInfo allCrit;
    allCrit.id = 19_577;
    allCrit.effect[0] = SpellEffect.applyAura;
    allCrit.casting.applyAuraName[0] = AuraType.modCritChanceAll;
    bool isNew;
    creature.auras.apply(makeAura(&allCrit, 1, 1, -1, Yes.positive, [100, 0, 0]), creature.values, isNew);
    assert(creature.fighter.crit == 105);
}
