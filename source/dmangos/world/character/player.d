/**
 * A character in the world: what is loaded for it from the database, the
 * player and item objects built from it, and what logging out saves.
 *
 * On login `PlayerState` fills the update fields from the character row, its
 * inventory and skills, its level's base stats and its display ids, with
 * the derived numbers from `dmangos.world.character.stats`. The client draws the
 * character, its gear, bags, skills and spellbook from these fields and
 * from the packets sent before the player enters the map, which
 * `Character` sends.
 *
 * Auras, quests, reputation, guild membership, pets and corpses are loaded separately.
 */
module dmangos.world.character.player;

import std.algorithm.comparison : clamp, max, min;
import std.algorithm.iteration : sum;
import std.algorithm.searching : canFind;
import std.array : split;
import std.conv : to;

import dmangos.auth.accounts : AccountLevel;
import dmangos.log;
import dmangos.world.data.clientdata : ClientData, maskOf, skillFlagMaximized;
import dmangos.world.spells.foreverrules : offHandHit, rageDecayDelay, rageLossFactor, weaponBenefit;
import dmangos.world.objects.movement;
import dmangos.world.objects;
import dmangos.protocol.opcodes : ChatTag;
import dmangos.world.session.packets : ServerLevelUpInfo;
import dmangos.world.core.defines;
import dmangos.clientversion : isTbc, isWotlk;
import dmangos.world.vehicles.vehicle : Vehicle;
import dmangos.rules : rules;
import dmangos.world.character.enchantments : EnchantmentEffect;
import dmangos.world.character.stats : CombatRating;
import dmangos.world.combat : creatureTypes;
import dmangos.world.core.defines : deathKnight, runicPower, taxiMaskSize;
import dmangos.protocol.updatefields : shapeshiftFormByte, shapeshiftFormField;
public import dmangos.world.character.inventory : ItemRecord, parseNumbers;
import dmangos.world.character.inventory : Inventory, InventoryOwner, Item;
import dmangos.world.character.runes : Runes;
import dmangos.world.character.achievements : AchievementMark, CountedOn, CriteriaType;
public import dmangos.world.core.money : Copper; // the purse is Copper
import dmangos.world.character.playercreate : KnownAbilities, KnownSkill, NewSkill, NewSpell;
import dmangos.world.spells : SpellEffect;
import dmangos.world.character.stats;
import dmangos.world.character.heirlooms : scaledForLevel;
import dmangos.world.spells.auras : AuraSet, AuraType;
import dmangos.world.character.quests : QuestData, QuestStatus;
import dmangos.world.character.reputation : Reputation;
import dmangos.world.combat.relations : ReputationRank;
import dmangos.world.combat : AttackType, DamageMods, Fighter;
import dmangos.protocol.updatefields;
import dmangos.world.data.worlddata : CreateAction, maxLevel, WorldData;

/// Number of `character_tutorial` fields.
enum tutorialFields = 8;

/// `character_homebind`
struct HomeBind
{
    uint map;
    uint zone;
    float x = 0;
    float y = 0;
    float z = 0;
}

/**
 * `characters.extra_flags` bits: rules a character took on. (High bits: CMaNGOS's game master states used the low
 * ones, which characters it saved may still have.)
 */
enum ExtraFlags : uint
{
    selfFound = 0x1_0000,     /// Hardcore's Self-Found: no trading, auction house or mail with players
    selfFoundGivenUp = 0x2_0000, /// Self-Found given up, for good
    transmogOff = 0x4_0000,      /// transmog turned off: the items' own looks shown (`dmangos.world.character.transmog`)
}

/// What logging a character in reads from the characters database.
struct CharacterData
{
    uint guid;
    uint account;
    string name;
    ubyte race;
    ubyte classId;
    ubyte gender;
    uint level;
    uint xp;
    uint money;
    uint playerBytes;
    uint playerBytes2;
    uint playerFlags;
    Position position;
    uint map;
    uint zone;
    uint cinematic;
    uint totalTime;      /// seconds played
    uint levelTime;      /// seconds played at this level
    uint atLogin;
    uint watchedFaction;
    uint health;
    uint[5] power;
    string exploredZones;
    uint ammoId;
    ubyte actionBars;

    ItemRecord[] items;
    NewSkill[] skills;
    QuestStatus[] quests;          /// `character_queststatus`
    NewSpell[] spells;
    CreateAction[] actions;
    bool hasHomeBind;
    HomeBind homeBind;
    uint[tutorialFields] tutorials;
    bool[uint] rewardedQuests;   /// `character_queststatus` rows with `rewarded` set
    float restBonus = 0;         /// `rest_bonus`: rested XP
    long logoutTime;             /// `logout_time`, Unix time
    uint drunk;                  /// `drunk`: how drunk, 0 .. 0xFFFF (`PlayerState.drunk`)
    bool logoutResting;          /// `is_logout_resting`: logged out in an inn or a city
    long deathExpireTime;        /// `death_expire_time`: deaths until then make the corpse wait longer
    uint[taxiMaskSize] taxiMask; /// `taximask`: the flight masters' nodes it knows, a bit each
    string taxiPath;             /// `taxi_path`: a flight under way (`dmangos.world.character.taxi.taxiPathText`)
    uint extraFlags;             /// `extra_flags`: `ExtraFlags`
}

/// What logging out writes back (the fields that can change in the world so far).
struct CharacterProgress
{
    uint guid;
    Position position;
    uint map;
    uint zone;
    uint totalTime;
    uint levelTime;
    uint health;
    uint[5] power;
    ubyte actionBars;
    uint cinematic;
    uint atLogin;
    uint level;
    uint xp;
    uint money;
    string exploredZones; /// 64 numbers
    string equipmentCache; /// what the character screen shows worn: entry and enchantments per slot, then a bag
    uint ammoId;
    float restBonus = 0;
    bool resting;         /// `is_logout_resting`
    uint playerFlags;     /// `playerFlags`: the ghost flag among them
    long deathExpireTime; /// `death_expire_time`
    string taxiMask;      /// `taximask`: 8 numbers (2.4.3: 16), each followed by a space
    string taxiPath;      /// `taxi_path`: the flight under way, if any
    ushort drunk;         /// `drunk`
    uint extraFlags;      /// `extra_flags`
}

/// Who looks at a player: the player itself, a member of its group, or anyone else.
enum Viewer
{
    self,
    groupMate,
    stranger,
}

/// A packed `SMSG_ACTION_BUTTONS` entry: the action in the low 24 bits, the type above.
uint packActionButton(uint action, ubyte type) pure nothrow @nogc @safe
{
    return (action & 0x00FF_FFFF) | uint(type) << 24;
}

/// `PlayerFlags` that change in the world.
enum PlayerFlags : uint
{
    groupLeader = 0x01,
    afk = 0x02,
    dnd = 0x04,
    gm = 0x08,
    ghost = 0x10,
    resting = 0x20,
    hideHelm = 0x400,
    hideCloak = 0x800,
    noExperience = 0x2000000, /// 3.3.5a's `PLAYER_FLAGS_NO_XP_GAIN`: it stopped its experience (Slahtz, Behsten)
}

/// `DeathState`, for a player: alive, dead where it fell (`CORPSE`), or released (`DEAD`, a ghost).
enum DeathState : ubyte
{
    alive,
    corpse,
    ghost,
}

/// `RestType`: why a player is resting.
enum RestType
{
    none,
    tavern, /// inside an inn's area trigger
    city,   /// in a capital
}

private enum : uint
{
    unitFlagPlayerControlled = 0x00000008,
    unitByte2FlagSupportable = 0x08,
    unitByte2FlagUnk5 = 0x20,
}

private enum float defaultBoundingRadius = 0.388999998569489f, defaultCombatReach = 1.5f;


/// The enchantment slots whose effects a worn item gives: 1.12's permanent, temporary and random property's (3 to 5);
/// 2.4.3's also its sockets (2 to 4), their bonus (5) and its random property's or suffix's (6 to 10).
package static immutable size_t[] wornEnchantSlots = isTbc
    ? [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10] : [0, 1, 3, 4, 5];

final class PlayerState : InventoryOwner
{
    /// 2.4.3, for testing (`.debug setallratings`): added to every combat rating.
    int gmRatingBonus;
    static if (isWotlk)
    {
        Runes runes; /// 3.3.5a: a Death Knight's runes

        /// The ready runes, a bit each.
        package(dmangos.world) uint readyRuneMask() const { return runes.readyMask; }

        /// 3.3.5a: achievement criteria counted as things happen (`Achievements.counted`, handed over at login).
        void delegate(CriteriaType type, uint asset, uint amount, CountedOn on) achievementCounted;

        /// ditto: `asset` counted for criteria of `type`, `on` a unit or with a value (for their conditions).
        void countAchievement(CriteriaType type, uint asset, uint amount = 1, CountedOn on = CountedOn.init)
        {
            if (achievementCounted !is null)
                achievementCounted(type, asset, amount, on);
        }

        /// ditto: something that starts or fails criteria (`Achievements.marked`).
        void delegate(AchievementMark mark, uint asset) achievementMarked;

        /// ditto
        void markAchievement(AchievementMark mark, uint asset = 0)
        {
            if (achievementMarked !is null)
                achievementMarked(mark, asset);
        }

        /// ditto: damage and healing done (`Achievements.produced`).
        void delegate(uint damage, uint healing) achievementProduced;

        /// ditto: a daily quest done (`Achievements.dailyDone`).
        void delegate() achievementDaily;

        /// ditto: a spell cast, from item `item` (0: none; TrinityCore's `Spell::_cast`).
        void countCast(uint spell, uint item)
        {
            countAchievement(CriteriaType.castSpell, spell);
            if (item)
                countAchievement(CriteriaType.useItem, item);
        }
    }
    else
        /// ditto
        package(dmangos.world) uint readyRuneMask() const { return 0; }

    CharacterData data;
    ulong guid;

    bool[uint] appearances; /// transmog's collection (`dmangos.world.character.transmog`): item entries
    bool[uint] legacy;      /// the account's Legacy Challenges and boss kills (`dmangos.world.character.legacy`)
    uint legacyTicks;       /// ditto: the zone checks' seconds, one in ten checking them

    /// Whether it was rewarded `quest`.
    bool questRewarded(uint quest) const
    {
        if (quest in data.rewardedQuests)
            return true;
        const status = quest in questStatus;
        return status !is null && status.rewarded;
    }

    /// Whether it plays Self-Found (`ExtraFlags.selfFound`).
    bool selfFound() const pure nothrow @nogc @safe => (data.extraFlags & ExtraFlags.selfFound) != 0;
    /// Whether it turned transmog off (`ExtraFlags.transmogOff`).
    bool transmogOff() const pure nothrow @nogc @safe => (data.extraFlags & ExtraFlags.transmogOff) != 0;
    /// ditto
    void transmogOff(bool off) pure nothrow @nogc @safe
    {
        data.extraFlags = off ? data.extraFlags | ExtraFlags.transmogOff : data.extraFlags & ~ExtraFlags.transmogOff;
    }
    /**
     * Its ownership generation in a cluster: higher with each node that simulates it (each login, and each handoff:
     * the last one's plus one), so that news of it a node had before (its presence, its replica) gives way to the
     * news of the node that has it now (audit 2026-12-01, cluster findings 7 and 8).
     */
    ulong ownership;
    UpdateValues values;
    Inventory inventory;
    MovementInfo movement;
    package(dmangos.world) Vehicle mountSeats; /// Passenger seats while this player is mounted. Rebuilt from the aura.
    Position cinematicEye = Position(float.nan); /// temporary viewpoint during an in-world cinematic
    PlayerStats stats;
    MeleeChances chances;                /// own melee chances (`meleeChances`), for the combat rolls
    DamageMods damageMods;               /// what its auras do to damage it deals and takes (`computeDerived`)
    AuraSet auras;                       /// its auras (`dmangos.world.spells.auras`)
    Reputation reputation;               /// its standing with factions (`dmangos.world.character.reputation`); null until loaded
    QuestStatus[uint] questStatus;       /// its progress in quests, by quest (`mQuestStatus`)
    DeathState deathState;               /// alive, a body, or a ghost (`dmangos.world.character.death`)
    uint[] spells;                       /// active, enabled spells: the spellbook
    uint[maxActionButtons] actionButtons; /// packed, 0 = empty
    uint[2] proficiency;                 /// item sub-class masks for weapons and armor (`SMSG_SET_PROFICIENCY`)
    string autoReply;                    /// the AFK or DND message
    /// The GM tag in chat (`.gm on`, `.gm whisperblock`).
    bool gmTagOn;
    uint formCreatureType;               /// the creature type its shapeshift form makes it (0: none, a humanoid)
    bool gmInvisible;                    /// `.invisible`: only game masters with their tag on (and its group) see it
    bool lookingForGroupListed;          /// 2.4.3: listed in the Looking For Group tool (the LookingForGroup channel)
    bool professionRingEnchants;         /// 2.4.3: `classic_changes.profession_ring_enchants` (`enchantmentRequirementsMet`)
    uint phaseMask = 1;                  /// 3.3.5a: the phases it is in, one bit each, from its phase auras (1: none)
    /// Whether the player can dual wield: a spell with `SPELL_EFFECT_DUAL_WIELD` is known.
    bool dualWield;
    bool titanGrip; /// 3.3.5a's Titan's Grip: two-handed axes, maces and swords in one hand
    /// The area within `data.zone`; the zone itself where there is no map data.
    uint area;
    /// Uncredited health regeneration, in milliseconds times the health-per-five-seconds rate.
    private double healthRegenProgress = 0;

    /**
     * Builds the player from its database rows and the skills and spells
     * `CharacterBuilder.loadAbilities` worked out. Problems in the data are logged and skipped.
     * `nextItemGuid` numbers the items it will be given.
     */
    this(const ref CharacterData character, const ref KnownAbilities abilities, const WorldData world,
        const ClientData client, uint delegate() nextItemGuid, ulong publicGuid = 0)
    in (character.guid != 0, "guid 0 is no character")
    in (character.level > 0, "levels start at 1")
    out (; values.type == TypeId.player && !values.hasChanges, "a fresh player has nothing left to send")
    {
        data = cast(CharacterData) character;
        gameTables = world.gameTables;
        clientData = client;
        guid = publicGuid ? publicGuid : makeGuid(HighGuid.player, character.guid);
        movement.position = character.position;
        values = UpdateValues(TypeId.player);
        inventory = new Inventory(world, this, &values, nextItemGuid);
        inventory.canMail = true; // an off hand with no room goes by mail (`Inventory.toMail`)

        loadItems();
        values.set!PLAYER_AMMO_ID(character.ammoId); // its damage counts in the ranged damage
        computeDerived(world);
        setPlayerFields(world, client);
        setSkills(abilities.skills);
        warnSkillCapsBehind(client);
        setSpells(abilities, world, client);
        foreach (action; character.actions)
            if (action.button < maxActionButtons && world.isActionButtonDataValid(action))
                actionButtons[action.button] = packActionButton(action.action, action.type);
        values.clearChanges();
        inventory.equipmentChanged = false;
        foreach (item; inventory.all())
            item.values.clearChanges();
    }

    /// The equipped item in `slot` (0 .. 18), or null.
    const(Item) equipped(ubyte slot) const
    in (slot < equipmentSlotEnd)
    {
        return inventory.equipped(slot);
    }

    // -----------------------------------------------------------------------
    // Who it is: the facts read most, without the database row (`data`), which loading and saving fill
    // -----------------------------------------------------------------------

    /// Its level.
    @property uint level() const pure nothrow @nogc @safe { return data.level; }
    /// Its race (`ChrRaces.dbc`).
    @property ubyte race() const pure nothrow @nogc @safe { return data.race; }
    /// Its class (`ChrClasses.dbc`).
    @property ubyte classId() const pure nothrow @nogc @safe { return data.classId; }
    /// 0 male, 1 female.
    @property ubyte gender() const pure nothrow @nogc @safe { return data.gender; }
    /// Its name.
    @property string name() const pure nothrow @nogc @safe { return data.name; }
    /// The map it is on (as last saved, or set by a teleport).
    @property uint mapId() const pure nothrow @nogc @safe { return data.map; }
    @property uint accountId() const pure nothrow @nogc @safe { return data.account; } /// its account's id
    /// The zone it is in.
    @property uint zone() const pure nothrow @nogc @safe { return data.zone; }
    /// Its GUID's low part: its `characters.guid` (`guid` is the whole GUID).
    @property uint lowGuid() const pure nothrow @nogc @safe { return data.guid; }

    // -----------------------------------------------------------------------
    // InventoryOwner
    // -----------------------------------------------------------------------

    @property ulong ownerGuid() const
    {
        return guid;
    }

    @property uint ownerLevel() const
    {
        return data.level;
    }

    @property ubyte highestHonorRank() const
    {
        return values.getByte!PLAYER_FIELD_BYTES(3);
    }

    @property ubyte ownerClass() const
    {
        return data.classId;
    }

    @property ubyte ownerRace() const
    {
        return data.race;
    }

    ushort skillRank(uint skill) const
    {
        return skillValue(skill)[0];
    }

    /// Neutral until the reputation is loaded, and with a faction that has none (CMaNGOS `GetReputationRank`).
    ubyte reputationRank(uint faction) const
    {
        return reputation is null ? ReputationRank.neutral : reputation.rankWith(faction);
    }

    @property bool dualWields() const
    {
        return dualWield;
    }

    @property bool titansGrip() const
    {
        return titanGrip;
    }

    /// Alive (not a corpse, not a ghost) with health: what `fighter.alive` says, without building a `Fighter`.
    @property bool alive() const
    {
        return deathState == DeathState.alive && values.health > 0;
    }

    /// Fighting (`UNIT_FLAG_IN_COMBAT`).
    @property bool inCombat() const
    {
        return values.hasAnyFlag!UNIT_FIELD_FLAGS(UnitFlags.inCombat);
    }
    bool arenaMatchOn; /// 2.4.3: its arena's doors are open (`Character.battlegroundArenaMatch`)
    @property bool inArenaMatch() const { return arenaMatchOn; } /// ditto

    /**
     * The create block for the player itself: its items, then the player.
     * Once it is sent, call `inventory.markAllSent`.
     */
    UpdateData createForSelf(uint serverTime) const
    {
        UpdateData update;
        MovementBlock itemMovement;
        itemMovement.flags = UpdateFlags.all;
        foreach (item; inventory.all())
            update.addCreate(UpdateType.createObject, item.fullGuid, itemMovement, item.values,
                seenBySelf | seenByOwner);

        auto self = motionForOthers(serverTime);
        self.flags |= UpdateFlags.self;
        update.addCreate(UpdateType.createObject2, guid, self, values, seenBySelf);
        return update;
    }

    /**
     * The player as another player first sees it: no items and no private fields. A stranger sees
     * health in percent; a group mate sees the real values and the
     * group-only fields.
     */
    UpdateData createForOthers(uint serverTime, bool groupMate, uint viewerFaction = 0) const
    {
        uint groupValue(size_t slot, uint value) const
        {
            return slot == UNIT_FIELD_FACTIONTEMPLATE ? viewerFaction : value;
        }

        UpdateData update;
        const other = motionForOthers(serverTime);
        update.addCreate(UpdateType.createObject, guid, other, values, groupMate ? seenByGroup : seenByEveryone,
            viewerFaction ? &groupValue : groupMate ? null : &strangerValue);
        return update;
    }

    /// The movement part of the player's create block for others.
    MovementBlock motionForOthers(uint serverTime) const
    {
        MovementBlock other;
        other.flags = UpdateFlags.all | UpdateFlags.living | UpdateFlags.hasPosition;
        other.info = movement;
        other.info.time = serverTime;
        other.speeds = speeds;
        other.vehicleId = mountSeats is null ? 0 : mountSeats.id;
        return other;
    }

    /// The fields a stranger sees, as (slot, value): a replica's state on another node.
    SlotValue[] strangerSlots() const
    {
        auto slots = values.replicaSlots;
        foreach (ref s; slots)
            s.value = strangerValue(s.slot, s.value);
        return slots;
    }

    /// Those changed since `clearChanges`.
    SlotValue[] changedStrangerSlots() const
    {
        auto slots = values.changedReplicaSlots;
        foreach (ref s; slots)
            s.value = strangerValue(s.slot, s.value);
        return slots;
    }

    /// Adds a values block with the fields changed since `clearChanges` that `viewer` may see; false if none.
    bool addChanges(ref UpdateData update, Viewer viewer) const
    {
        const seen = seenBy(viewer);
        if (!values.hasChangesFor(seen))
            return false;
        update.addValues(guid, values, seen, viewer == Viewer.stranger ? &strangerValue : null);
        return true;
    }

    /**
     * Health, maximum health and the group-only fields as
     * `viewer` should now see them, for a player who joined or left the viewer's group.
     */
    UpdateData groupView(Viewer viewer, uint viewerFaction = 0) const
    in (viewer != Viewer.self)
    {
        uint groupValue(size_t slot, uint value) const
        {
            return slot == UNIT_FIELD_FACTIONTEMPLATE ? viewerFaction : value;
        }

        size_t[] slots = [size_t(UNIT_FIELD_HEALTH), size_t(UNIT_FIELD_MAXHEALTH), size_t(UNIT_FIELD_FACTIONTEMPLATE)];
        if (viewer == Viewer.groupMate)
            slots ~= values.slotsOnlyFor(seenByGroup);
        UpdateData update;
        update.addSlots(guid, values, slots,
            viewerFaction ? &groupValue : viewer == Viewer.stranger ? &strangerValue : null);
        return update;
    }

    /// The fields `viewer` sees.
    static Visibility seenBy(Viewer viewer) pure nothrow @nogc @safe
    {
        final switch (viewer)
        {
        case Viewer.self:
            return seenBySelf;
        case Viewer.groupMate:
            return seenByGroup;
        case Viewer.stranger:
            return seenByEveryone;
        }
    }

    /// Forgets the changes once every viewer has been told.
    void clearChanges()
    {
        values.clearChanges();
    }

    /// The player's position.
    @property Position position() const pure nothrow @nogc @safe
    {
        return movement.position;
    }

    /// Sits, stands, kneels or lies down (`UNIT_FIELD_BYTES_1`, byte 0).
    void setStandState(ubyte state)
    {
        values.setByte!UNIT_FIELD_BYTES_1(0, state);
    }

    /// Whom the player has selected; 0 for nobody.
    void setTarget(ulong target)
    {
        values.set!UNIT_FIELD_TARGET(target);
    }

    /// A looping emote (dancing, ...) or 0.
    void setEmoteState(uint emote)
    {
        values.set!UNIT_NPC_EMOTESTATE(emote);
    }

    /// The power the class uses.
    @property Power powerType() const
    {
        return cast(Power) values.getByte!UNIT_FIELD_BYTES_0(3);
    }

    /// Whether the player has `count` of `entry`, carried or equipped, not in the bank.
    bool hasItem(uint entry, uint count = 1) const
    {
        return inventory.count(entry) >= count;
    }

    /// The purse (`PLAYER_FIELD_COINAGE`).
    @property Copper money() const
    {
        return Copper(values[PLAYER_FIELD_COINAGE]);
    }

    /// Whether the purse holds `cost`.
    bool canAfford(const Copper cost) const
    {
        return money >= cost;
    }

    /// Takes `cost` from the purse, which must hold it (`canAfford`, asked first).
    void pay(const Copper cost)
    in (canAfford(cost), "paying more than the purse holds")
    {
        values.set!PLAYER_FIELD_COINAGE((money - cost).amount);
    }

    /// Puts `amount` in the purse, which holds at most `Copper.max`.
    void receive(const Copper amount)
    {
        values.set!PLAYER_FIELD_COINAGE((money + amount).amount);
    }

    /**
     * The item bonuses of every worn item at once: the stats, armor, damage and the rest
     * worked out again from what is worn now. Health and mana keep their values, within the new maximums.
     */
    void refreshEquipmentStats(const WorldData world)
    {
        inventory.equipmentChanged = false;
        computeDerived(world);
        uint[maxPowers] power;
        foreach (i; 0 .. maxPowers)
            power[i] = values[UNIT_FIELD_POWER1 + i];
        setStatFields(values[UNIT_FIELD_HEALTH], power);
    }

    /// Whether a `PlayerFlags` flag is set.
    bool hasFlag(PlayerFlags flag) const
    {
        return values.hasAnyFlag!PLAYER_FLAGS(flag);
    }

    /// Sets or clears a `PlayerFlags` flag.
    void setFlag(PlayerFlags flag, bool on)
    {
        const flags = values.get!PLAYER_FLAGS;
        values.set!PLAYER_FLAGS(on ? flags | flag : flags & ~flag);
    }

    /// Whether it gains experience: 3.3.5a's players may stop it (`stopExperience`).
    @property bool gainsExperience() const
    {
        return !hasFlag(PlayerFlags.noExperience);
    }

    /// ditto
    void stopExperience(bool stopped)
    {
        setFlag(PlayerFlags.noExperience, stopped);
    }

    /// The tag shown with the player's chat: GM, then AFK, then DND, else none.
    @property ChatTag chatTag() const
    {
        if (gmTagOn)
            return ChatTag.CHAT_TAG_GM;
        if (hasFlag(PlayerFlags.afk))
            return ChatTag.CHAT_TAG_AFK;
        if (hasFlag(PlayerFlags.dnd))
            return ChatTag.CHAT_TAG_DND;
        return ChatTag.CHAT_TAG_NONE;
    }

    /// Missing hit points for heal targeting. Dead and full-health players are ineligible for a bounce.
    @property uint missingHealth() const
    {
        const health = values.health, maximum = values.maxHealth;
        return health && health < maximum ? maximum - health : 0;
    }

    /// A field's value as a viewer outside the group sees it: health in percent of 100.
    uint strangerValue(size_t slot, uint value) const
    {
        import std.math : ceil;

        if (slot == UNIT_FIELD_HEALTH)
        {
            const maximum = values.maxHealth;
            return maximum ? cast(uint) ceil(100.0 * value / maximum) : 0;
        }
        return slot == UNIT_FIELD_MAXHEALTH ? 100 : value;
    }

    uint levelSince; /// seconds in the world when the level last changed (its level time starts there)

    /// A new level: its played time starts now, `secondsInWorld` into this session.
    void restartLevelTime(uint secondsInWorld)
    {
        data.levelTime = 0;
        levelSince = secondsInWorld;
    }

    /// What logging out saves, with `secondsInWorld` added to the played time.
    CharacterProgress progress(uint secondsInWorld) const
    {
        CharacterProgress p;
        p.guid = data.guid;
        p.position = movement.position;
        p.map = data.map;
        p.zone = data.zone;
        p.totalTime = data.totalTime + secondsInWorld;
        p.levelTime = data.levelTime + (secondsInWorld > levelSince ? secondsInWorld - levelSince : 0);
        p.health = values[UNIT_FIELD_HEALTH];
        foreach (i; 0 .. maxPowers)
            p.power[i] = values[UNIT_FIELD_POWER1 + i];
        p.actionBars = values.getByte!PLAYER_FIELD_BYTES(2);
        p.cinematic = data.cinematic;
        p.atLogin = data.atLogin;
        p.level = data.level;
        p.xp = values[PLAYER_XP];
        p.money = values[PLAYER_FIELD_COINAGE];
        p.exploredZones = exploredZonesText();
        p.equipmentCache = equipmentCacheText();
        p.ammoId = values[PLAYER_AMMO_ID];
        p.restBonus = restBonus;
        p.resting = hasFlag(PlayerFlags.resting);
        p.playerFlags = values.get!PLAYER_FLAGS;
        p.deathExpireTime = data.deathExpireTime;
        p.taxiPath = data.taxiPath;
        p.drunk = drunk;
        p.extraFlags = data.extraFlags;
        foreach (value; data.taxiMask)
        {
            import std.conv : to;

            p.taxiMask ~= value.to!string ~ " ";
        }
        return p;
    }

    /**
     * `characters.equipmentCache` as logging out writes it: per equipment slot the visible
     * entry and its permanent and temporary enchantments as one number, then the first bag.
     */
    string equipmentCacheText() const
    {
        import std.array : appender;
        import std.format : formattedWrite;

        auto text = appender!string;
        foreach (ubyte slot; 0 .. equipmentSlotEnd)
        {
            const block = visibleItemEntry + slot * visibleItemStride;
            auto enchants = values[block + 1];
            static if (!isWotlk) // 3.3.5a already packs both enchantments in one word.
                enchants |= values[block + 2] << 16;
            text.formattedWrite!"%s %s "(values[block], enchants);
        }
        const bag = inventory[inventorySlotBag0, inventorySlotBagStart];
        text.formattedWrite!"%s 0 "(bag is null ? 0 : bag.entry);
        return text[];
    }

    /// `PLAYER_EXPLORED_ZONES_1`, as `characters.exploredZones` stores it.
    string exploredZonesText() const
    {
        import std.algorithm.iteration : map;
        import std.array : join;

        uint[exploredZonesSize] zones;
        foreach (i, ref zone; zones)
            zone = values.get!PLAYER_EXPLORED_ZONES_1(i);
        return zones[].map!(z => z.to!string).join(" ") ~ " ";
    }

    // -----------------------------------------------------------------------
    // Regeneration and rest
    // -----------------------------------------------------------------------

    /// Rested XP: the bonus left, why the player rests, and since when it has been counted.
    float restBonus = 0;
    RestType restType; /// ditto
    uint innTrigger;   /// the inn's area trigger, while resting in it
    long restCountedAt; /// Unix time

    /**
     * Health per second out of combat, from spirit and class: half of what a two-second tick gives (docs/FORMULAS.md
     * "Health and mana from spirit"). The tick by class is the 1.x research's (WoWWiki "Health regeneration"): spirit
     * times 0.09 plus 6.5 (druid), 0.25 plus 6 (hunter), 0.5 plus 2 (rogue), 0.11 plus 7 (shaman), 0.07 plus 6
     * (warlock), 0.8 plus 6 (warrior); a mage's, a paladin's and a priest's had no constant found, and stay
     * CMaNGOS's lines.
     */
    float healthRegenPerSecond() const
    {
        // 2.4.3: the client's paper doll's formula, the first 50 spirit at one ratio and the rest at another, a
        // two-second tick (CMaNGOS-tbc `OCTRegenHPPerSpirit`, "Formula from PaperDollFrame script")
        static if (isTbc)
            if (gameTables.loaded)
            {
                import dmangos.world.data.clientdata : GameTables;
                const spirit = float(values.get!UNIT_FIELD_STAT0(Stat.spirit));
                const first = spirit < 50 ? spirit : 50;
                return (first * GameTables.of(gameTables.octRegenHp, data.classId, data.level)
                    + (spirit - first) * GameTables.of(gameTables.regenHpPerSpirit, data.classId, data.level)) / 2
                    * lowLevelRegen;
            }
        return healthRegenPerTick(cast(PlayerClass) data.classId, values.get!UNIT_FIELD_STAT0(Stat.spirit)) / 2;
    }

    /**
     * 2.4.3: what rating `cr` (`CombatRating`) is worth at this level: a percent of its chance, or (defense, weapon
     * skill, expertise) points; its rating over `gtCombatRatings` (CMaNGOS-tbc `GetRatingBonusValue`). 0 in 1.12.
     */
    float ratingBonus(CombatRating cr) const
    {
        static if (isTbc)
        {
            if (!gameTables.loaded || stats.ratings[cr] <= 0)
                return 0;
            const level = data.level > 100 ? 100 : data.level;
            const index = cr * 100 + level - 1;
            const per = index < gameTables.combatRatings.length ? gameTables.combatRatings[index] : 0;
            // 3.3.5a: times the class's factor (TrinityCore 3.3.5 `GetRatingMultiplier`)
            const scalarAt = (data.classId - 1) * 32 + cast(uint) cr;
            const scalar = data.classId && scalarAt < gameTables.ratingScalars.length ? gameTables.ratingScalars[scalarAt]
                : 1.0f;
            return per > 0 ? stats.ratings[cr] * scalar / per : 0;
        }
        else
            return 0;
    }

    /**
     * The whole points of skill (a weapon's, defense) rating `cr` gives: 3.3.5a's client takes `int(pct - 0.5)`
     * (baaronz/decomp Player_C.cpp), so its sheet and the server agree; before it, the whole part.
     */
    uint ratingPoints(CombatRating cr) const
    {
        const bonus = ratingBonus(cr);
        static if (isWotlk)
            return bonus > 0.5f ? cast(uint)(bonus - 0.5f) : 0;
        else
            return cast(uint) bonus;
    }

    /// 2.4.3: the ratings a fight reads: hit, weapon and defense skill, expertise (its rating's points and the
    /// `MOD_EXPERTISE` auras of the main hand's weapon, a quarter percent each), resilience (CMaNGOS-tbc
    /// `UpdateRating`, `UpdateExpertise`, `GetExpertisePercent`).
    /// 2.4.3: the expertise of the weapon in `slot`: its rating's points and the `MOD_EXPERTISE` auras for it.
    private uint expertisePoints(ubyte slot) const
    {
        const weapon = weaponFor(slot);
        const points = cast(int) ratingBonus(CombatRating.expertise)
            + auras.totalForWeapon(AuraType.modExpertise, weapon is null ? -1 : weapon.proto.subClass);
        return points > 0 ? points : 0;
    }

    /// ditto
    private void tbcRatingsInto(ref Fighter f) const
    {
        with (CombatRating)
        {
            f.meleeHitRating = ratingBonus(hitMelee); // (ranged hit rating its own: a scope's)
            f.rangedHitRating = ratingBonus(hitRanged);
            f.weaponSkill[0] += ratingPoints(weaponSkill) + ratingPoints(weaponSkillMainhand);
            f.weaponSkill[1] += ratingPoints(weaponSkill) + ratingPoints(weaponSkillOffhand);
            f.weaponSkill[2] += ratingPoints(weaponSkill) + ratingPoints(weaponSkillRanged);
            f.defenseSkill += ratingPoints(defenseSkill);
            f.expertise = expertisePoints(equipmentSlotMainhand) * 0.25f;
            f.offHandExpertise = expertisePoints(equipmentSlotOffhand) * 0.25f;
            // Weapon Mastery: "Reduces the chance for your attacks to be dodged by $s1%" (its tooltip; its
            // `MOD_COMBAT_RESULT_CHANCE` of a dodge, 2: -1 and -2)
            enum int victimDodged = 2;
            f.dodgedLess = -auras.totalByMisc(AuraType.modCombatResultChance, victimDodged)
                - auras.total(AuraType.modEnemyDodge);
            static if (!isWotlk)
                foreach (talent; auras.list) // Blessed Life's ranks: their proc chance (its 31934 is in no Spell.dbc)
                    if (talent.spell.id >= 31828 && talent.spell.id <= 31830)
                        f.halvedChance = talent.spell.casting.procChance;
            f.resilience = [ratingBonus(critTakenMelee), ratingBonus(critTakenRanged), ratingBonus(critTakenSpell)];
            static if (isWotlk) // its rating's, and its auras' for the weapon in hand
            {
                f.criticalBlockChance = auras.total(AuraType.modBlockCritChance);
                f.spellDeflectChance = auras.total(AuraType.deflectSpells);
                const weapon = inventory.equipped(equipmentSlotMainhand);
                f.armorPenetration = ratingBonus(armorPenetration) + auras.totalForWeapon(AuraType.modArmorPenetrationPct,
                    weapon is null || weapon.proto.itemClass != ItemClass.weapon ? -1 : cast(int) weapon.proto.subClass);
            }
        }
    }

    /**
     * 2.4.3: an item's enchantment `effects` with a random suffix's amounts: an effect of none takes its suffix's
     * percent of the item's factor (`ITEM_FIELD_PROPERTY_SEED`; CMaNGOS-tbc `Player::ApplyEnchantment`).
     */
    private static EnchantmentEffect[3] suffixScaled(const Item item,
        const(EnchantmentEffect)[3] effects, const WorldData world)
    {
        typeof(return) scaled = effects;
        const property = cast(int) item.values[ITEM_FIELD_RANDOM_PROPERTIES_ID];
        if (property >= 0)
            return scaled;
        const enchantments = -property in world.suffixEnchantments, percents = -property in world.suffixPercents;
        if (enchantments is null || percents is null)
            return scaled;
        const factor = item.values[ITEM_FIELD_PROPERTY_SEED];
        foreach (ref e; scaled)
            if (e.amount == 0)
                foreach (k; 0 .. 3)
                    if ((*enchantments)[k] && (*percents)[k])
                        if (const known = (*enchantments)[k] in world.enchantmentEffects)
                            if ((*known)[0].type == e.type && (*known)[0].arg == e.arg)
                                e.amount = (*percents)[k] * factor / 10_000;
        return scaled;
    }

    /// What its casts take of their time: its auras' (Curse of Tongues) and 2.4.3's spell haste rating's.
    float castSpeedFactor() const
    {
        return auras.castTimeFactor() / (1 + ratingBonus(CombatRating.hasteSpell) / 100);
    }

    /// 2.4.3's game tables (`WorldData.gameTables`), for the regeneration; none in 1.12.
    imported!"dmangos.world.data.clientdata".GameTables gameTables;
    private const(ClientData) clientData; /// as built: a Forever realm's talent rules read it (`foreverrules`)

    /// ditto, a two-second tick's.
    static float healthRegenPerTick(PlayerClass classId, float spirit) pure nothrow @nogc @safe
    {
        switch (classId)
        {
        default: return 0;
        case PlayerClass.druid: return spirit * 0.09f + 6.5f;
        case PlayerClass.hunter: return spirit * 0.25f + 6;
        case PlayerClass.mage: return spirit * 0.11f + 1;
        case PlayerClass.paladin: return spirit * 0.25f;
        case PlayerClass.priest: return spirit * 0.15f + 1.4f;
        case PlayerClass.rogue: return spirit * 0.5f + 2;
        case PlayerClass.shaman: return spirit * 0.11f + 7;
        case PlayerClass.warlock: return spirit * 0.07f + 6;
        case PlayerClass.warrior: return spirit * 0.8f + 6;
        }
    }

    /// How much more health a player regenerates not standing: a third (WoWWiki "Health regeneration": "increased by
    /// 33% while sitting").
    enum float sittingHealthRegen = rules.sittingHealthRegen; // (2.4.3: half again)

    /// Milliseconds left of the five-second rule: after mana is spent, spirit regenerates none of it (`manaSpent`).
    uint spiritPaused;

    /**
     * Mana was spent on a spell: for five seconds spirit's regeneration stops, but for the share
     * `MOD_MANA_REGEN_INTERRUPT` auras keep (Meditation); for a channel, paid as it starts, as long as it channels if
     * that is longer (WoWWiki "Mana regeneration": "Tranquility channels for 10 seconds and interrupts your
     * regeneration for the full 10 seconds").
     */
    void manaSpent(uint channelMs = 0)
    {
        spiritPaused = max(spiritPaused, 5000, channelMs);
    }

    /// Mana per second, from spirit and class, times what `MOD_POWER_REGEN_PERCENT` auras of mana make it (Innervate,
    /// Evocation); while the five-second rule holds, only the share auras keep.
    float manaRegenPerSecond() const
    {
        if (powerRegenBlocked(Power.mana))
            return 0;
        const full = spiritManaPerSecond() * powerRegenFactor(Power.mana);
        if (spiritPaused == 0)
            return full;
        const kept = auras.total(AuraType.modManaRegenInterrupt);
        return kept > 0 ? full * min(kept, 100) / 100.0f : 0;
    }

    /// 3.3.5a: patch 3.3.0's "low-level health and mana regeneration increased by up to 200%, tapering to normal at
    /// level 15": twice at level 1 (TrinityCore's reading too), a fourteenth less each level after.
    private float lowLevelRegen() const
    {
        return isWotlk && data.level < 15 ? 1 + (15 - data.level) / 14.0f : 1;
    }

    /// Mana per second from spirit, by class.
    float spiritManaPerSecond() const
    {
        const spirit = float(values.get!UNIT_FIELD_STAT0(Stat.spirit));
        // 2.4.3 (2.4.0's): the square root of intellect times spirit times the class's ratio, a second (CMaNGOS-tbc
        // `Player::UpdateManaRegen`, `OCTRegenMPPerSpirit`)
        static if (isTbc)
            if (gameTables.loaded)
            {
                import std.math : sqrt;
                import dmangos.world.data.clientdata : GameTables;
                const intellect = float(values.get!UNIT_FIELD_STAT0(Stat.intellect));
                return sqrt(intellect) * spirit * GameTables.of(gameTables.regenMpPerSpirit, data.classId, data.level)
                    * lowLevelRegen;
            }
        float perTick;
        switch (cast(PlayerClass) data.classId)
        {
        case PlayerClass.druid, PlayerClass.hunter, PlayerClass.paladin, PlayerClass.warlock:
            perTick = spirit / 5 + 15;
            break;
        case PlayerClass.mage, PlayerClass.priest:
            perTick = spirit / 4 + 12.5f;
            break;
        case PlayerClass.shaman:
            perTick = spirit / 5 + 17;
            break;
        default:
            perTick = 0;
            break;
        }
        return perTick / 2; // the values above are per two-second tick
    }

    /// What `MOD_POWER_REGEN_PERCENT` auras of `power` make its regeneration (or a rage's decay): Innervate,
    /// Evocation, Adrenaline Rush.
    float powerRegenFactor(Power power) const
    {
        return auras.multiplier(AuraType.modPowerRegenPercent, (int misc) => misc == power);
    }

    /**
     * Whether an aura that stops regeneration holds (`SPELL_AURA_INTERRUPT_REGEN`: Bloodrage, Enrage put the
     * warrior or druid in combat for it, CMaNGOS's `SetInDummyCombatState`, which only those two spells do).
     */
    bool regenInterrupted() const
    {
        enum uint enrage = 5229, bloodrage = 29131;
        foreach (aura; auras.list)
            if (aura.has(AuraType.interruptRegen) && (aura.spell.id == enrage || aura.spell.id == bloodrage))
                return true;
        return false;
    }

    /**
     * Health per five seconds: out of combat from spirit, times
     * `MOD_HEALTH_REGEN_PERCENT` auras (Regeneration), a third more sitting (`sittingHealthRegen`); in combat none, but the share
     * `MOD_REGEN_DURING_COMBAT` auras keep of it; and always `MOD_HEALTH_REGEN_IN_COMBAT`'s (Demon Armor).
     */
    double healthRegenPerFiveSeconds(float healthRate, bool inCombat) const
    {
        float add = 0;
        const duringCombat = auras.total(AuraType.modRegenDuringCombat);
        if (!inCombat || duringCombat)
        {
            add = healthRegenPerSecond() * healthRate;
            add *= inCombat ? duringCombat / 100.0f : auras.multiplier(AuraType.modHealthRegenPercent);
            if (values.getByte!UNIT_FIELD_BYTES_1(0) != 0)
                add *= sittingHealthRegen; // not standing
        }
        double perFiveSeconds = add * 5.0;
        perFiveSeconds += stats.healthPer5; // 3.3.5a's gear's, in combat too (TrinityCore 3.3.5 `m_baseHealthRegen`)
        foreach (aura; auras.list)
        {
            // The Alterac Valley officer auras specify health per second. Troll's Blood, Demon Armor,
            // and the other effects of this type give health per five seconds.
            enum uint gripOfCommand = 21172, auraOfBattle = 21174;
            const scale = aura.spell.id == gripOfCommand || aura.spell.id == auraOfBattle ? 5 : 1;
            foreach (i; 0 .. aura.amount.length)
                if ((aura.effects & (1 << i)) && aura.type(i) == AuraType.modHealthRegenInCombat)
                    perFiveSeconds += aura.amount[i] * cast(int) aura.stacks * scale;
        }
        return max(0.0, perFiveSeconds);
    }

    /**
     * Regeneration over `milliseconds`: health, mana, energy, and out of combat rage
     * decaying; Bloodrage and Enrage count as combat for it (`regenInterrupted`). Returns whether anything changed.
     */
    bool regenerate(uint milliseconds, float healthRate, float manaRate, float rageLoss, float energyRate,
        bool inCombat = false)
    {
        bool changed;
        inCombat |= regenInterrupted();
        const health = values.health, maxHealth = values.maxHealth;
        if (health < maxHealth && health > 0)
        {
            healthRegenProgress += healthRegenPerFiveSeconds(healthRate, inCombat) * milliseconds;
            const missing = maxHealth - health;
            enum millisecondsPerFiveSeconds = 5000;
            const gained = cast(uint) min(healthRegenProgress / millisecondsPerFiveSeconds, missing);
            healthRegenProgress = gained == missing ? 0 : healthRegenProgress - gained * double(millisecondsPerFiveSeconds);
            if (gained)
            {
                values.setHealth(health + gained);
                changed = true;
            }
        }
        else
            healthRegenProgress = 0;
        changed |= addPower(Power.mana, cast(int)(manaRegenPerSecond() * manaRate * (milliseconds / 1000)));
        spiritPaused = spiritPaused > milliseconds ? spiritPaused - milliseconds : 0;
        static if (!isWotlk) // (3.3.5a's: `regeneratePowerSmoothly`)
        {
            changed |= addPower(Power.energy, cast(int)((milliseconds / 100) * energyRate * powerRegenFactor(Power.energy)));
            if (inCombat && clientData !is null && clientData.foreverIds.length) // a Forever realm's Lingering Rage
                rageHeld = rageDecayDelay(auras.list, clientData);
            if (!inCombat && rageHeld > milliseconds)
                rageHeld -= milliseconds;
            else if (!inCombat)
            {
                rageHeld = 0;
                const forever = clientData !is null && clientData.foreverIds.length; // (Anger Management's)
                const kept = forever ? rageLossFactor(auras.list, clientData) : 1;
                changed |= addPower(Power.rage, -cast(int)((milliseconds / 200) * 2.5f * rageLoss
                    * powerRegenFactor(Power.rage) * kept));
            }
            // Rage gained over time (`MOD_POWER_REGEN` of rage, its amount in tenths every five seconds): Anger
            // Management's "Generates 1 rage per 3 seconds while in combat" (its tooltip; 17 tenths every five)
            else if (const perFive = auras.totalByMisc(AuraType.modPowerRegen, Power.rage))
                changed |= regenerateFraction(Power.rage, perFive * double(milliseconds) / 5000, rageGainFraction);
        }
        return changed;
    }

    private double energyFraction = 0, rageFraction = 0, runicFraction = 0; // `regeneratePowerSmoothly`'s parts
    private uint rageHeld; /// milliseconds out of combat before rage decays (a Forever realm's Lingering Rage)
    private double rageGainFraction = 0; // (rage over time's part of a point)

    /**
     * 3.3.5a's energy and rage over `milliseconds`, at every update: 10 energy a second, and out of combat 12.5 rage
     * a second lost, in proportion to the time, the parts of a point kept. Its client shows them so between the
     * server's values (`CGUnit_C::DoPowerRegen`, `GetPowerRegenBase`, baaronz/decomp; TrinityCore 3.3.5
     * `Player::Regenerate`), and lets a spell be cast when it shows enough. Returns whether either changed.
     */
    bool regeneratePowerSmoothly(uint milliseconds, float rageLoss, float energyRate, bool inCombat)
    {
        inCombat |= regenInterrupted();
        bool changed;
        if (!powerRegenBlocked(Power.energy))
            changed |= regenerateFraction(Power.energy, 10.0 * energyRate * powerRegenFactor(Power.energy) * milliseconds
                / 1000, energyFraction);
        if (inCombat) // (3.3.5a's Butchery: "you generate 1 runic power per 5 sec while in combat", its aura 85's)
        {
            rageFraction = 0;
            const butchery = data.classId == deathKnight ? auras.totalByMisc(AuraType.modPowerRegen, runicPower) : 0;
            runicFraction = butchery ? runicFraction : 0;
            if (butchery && !powerRegenBlocked(cast(Power) runicPower))
                changed |= regenerateFraction(cast(Power) runicPower, butchery * milliseconds / 5000.0, runicFraction);
        }
        else
        {
            if (!powerRegenBlocked(Power.rage))
                changed |= regenerateFraction(Power.rage, -12.5 * rageLoss * powerRegenFactor(Power.rage) * milliseconds
                    / 1000, rageFraction);
            // A Death Knight's runic power: 1.5 a second lost (15 tenths; TrinityCore 3.3.5's 30 each two seconds,
            // the cores' estimate)
            if (data.classId == deathKnight && !powerRegenBlocked(cast(Power) runicPower))
                changed |= regenerateFraction(cast(Power) runicPower,
                    -15.0 * milliseconds / 1000, runicFraction);
        }
        return changed;
    }

    /// Adds `amount` (with what `fraction` kept) to `power` in whole points, keeping the rest; none at its bounds.
    private bool regenerateFraction(Power power, double amount, ref double fraction)
    {
        const now = values.power(power), maximum = values.maxPower(power);
        if (maximum == 0 || (amount > 0 && now >= maximum) || (amount < 0 && now == 0))
        {
            fraction = 0;
            return false;
        }
        const total = amount + fraction;
        const whole = cast(int) total; // toward zero
        fraction = total - whole;
        return whole != 0 && addPower(power, whole);
    }

    /// Adds (or takes) power, within 0 and the maximum. Returns whether it changed.
    private bool addPower(Power power, int amount)
    {
        const now = values.power(power), maximum = values.maxPower(power);
        const next = cast(uint) (amount < 0 ? (now > -amount ? now + amount : 0) : min(now + amount, maximum));
        if (next == now)
            return false;
        values.setPower(power, next);
        return true;
    }

    /**
     * How drunk the player is (CMaNGOS's `m_drunk`): 0 sober, from 0x2 tipsy, from 12800 drunk, from 23000 smashed;
     * the client sees it beside the gender (`PLAYER_BYTES_3`'s first half, its low bit the gender). It wears off
     * (`soberUp`) and death ends it.
     */
    package(dmangos.world) ushort drunk;
    private int drunkMs; // since it last wore off by a step

    /// Its drunken state: 0 sober, 1 tipsy, 2 drunk, 3 smashed (`GetDrunkenstateByValue`).
    @property uint drunkenState() const pure nothrow @nogc @safe
    {
        return drunk >= 23_000 ? 3 : drunk >= 12_800 ? 2 : (drunk & 0xFFFE) ? 1 : 0;
    }

    /// Sets how drunk it is (`SetDrunkValue`).
    package(dmangos.world) void setDrunk(uint value)
    {
        drunk = cast(ushort)(value > 0xFFFF ? 0xFFFF : value);
        values.setHalf!PLAYER_BYTES_3(0, cast(ushort)((data.gender & 1) | (drunk & 0xFFFE)));
        if (!drunk)
            drunkMs = 0;
    }

    /// Time passes: 256 less every 10 seconds (`HandleSobering`).
    package void soberUp(int ms)
    {
        if (!drunk)
            return;
        drunkMs += ms;
        if (drunkMs > 10_000)
        {
            drunkMs = 0;
            setDrunk(drunk <= 256 ? 0 : drunk - 256);
        }
    }

    /// At login: as drunk as it was, less for the time away (sober after 15 minutes, CMaNGOS's `soberFactor`).
    package void setDrunkAfter(uint saved, long secondsAway)
    {
        enum long sober = 15 * 60;
        const away = secondsAway < 0 ? 0 : secondsAway;
        setDrunk(away >= sober ? 0 : cast(uint)(saved * (1 - cast(double) away / sober)));
    }

    /// Sets the rest (`dmangos.world.character.experience.restCap`: at most one and a half levels), shown as "rested" over 10.
    void setRestBonus(float bonus, uint maxPlayerLevel)
    {
        import dmangos.world.character.experience : restCap;

        if (data.level >= maxPlayerLevel || bonus < 0)
            bonus = 0;
        const maximum = restCap(values.get!PLAYER_NEXT_LEVEL_XP);
        restBonus = bonus > maximum ? maximum : bonus;
        if (restBonus > 10)
            values.setByte!PLAYER_BYTES_2(3, RestState.rested);
        else if (restBonus <= 1)
            values.setByte!PLAYER_BYTES_2(3, RestState.normal);
        values.set!PLAYER_REST_STATE_EXPERIENCE(cast(uint) restBonus);
    }

    /// The rested XP earned in `seconds` (`dmangos.world.character.experience.restEarned`: 5% of a level each 8 hours, as the
    /// client shows it, at rate 1).
    float computeRest(long seconds, float rate) const
    {
        import dmangos.world.character.experience : restEarned;

        return restEarned(seconds, values.get!PLAYER_NEXT_LEVEL_XP, rate);
    }

    /// Starts or stops resting (the resting flag); `trigger` is the inn's area trigger, if any.
    void setRestType(RestType type, long now, uint trigger = 0)
    {
        restType = type;
        setFlag(PlayerFlags.resting, type != RestType.none);
        if (type != RestType.none)
        {
            innTrigger = trigger;
            restCountedAt = now;
        }
    }

    /// Stuns the player for logging out: the stunned flag, and sitting down if standing.
    void setLogoutStun(bool on)
    {
        enum uint unitFlagStunned = 0x00040000; // UNIT_FLAG_STUNNED
        const flags = values.unitFlags;
        values.set!UNIT_FIELD_FLAGS(on ? flags | unitFlagStunned : flags & ~unitFlagStunned);
        if (on && values.getByte!UNIT_FIELD_BYTES_1(0) == 0)
            setStandState(1);
        else if (!on && values.getByte!UNIT_FIELD_BYTES_1(0) == 1)
            setStandState(0);
    }

    // -----------------------------------------------------------------------
    // What GM commands change
    // -----------------------------------------------------------------------

    /**
     * Sets the level: the stats of `level`, with full health and mana
     * and no XP. Returns what the level added (`SMSG_LEVELUP_INFO`).
     */
    ServerLevelUpInfo changeLevel(uint level, const WorldData world, const ClientData client)
    in (level >= 1 && level <= maxLevel)
    {
        const before = world.classStats(data.classId, data.level), beforeStats = world.levelStats(data.race,
            data.classId, data.level);
        const earnedBefore = talentPointsEarned(data.level, world);
        const spentTalents = earnedBefore - min(earnedBefore, values[PLAYER_CHARACTER_POINTS1]);
        const xp = data.level == level ? values[PLAYER_XP] : 0;

        data.level = level;
        data.health = 0;              // full
        data.power[Power.mana] = uint.max; // full; rage and energy keep what they have
        data.xp = xp;
        data.money = values[PLAYER_FIELD_COINAGE];
        data.exploredZones = exploredZonesText();
        computeDerived(world);
        setPlayerFields(world, client);
        updateSkillsForLevel(client);
        const earned = talentPointsEarned(level, world);
        values.set!PLAYER_CHARACTER_POINTS1(earned > spentTalents ? earned - spentTalents : 0);

        const after = world.classStats(data.classId, level),
            afterStats = world.levelStats(data.race, data.classId, level);
        ServerLevelUpInfo info;
        info.level = level;
        // (with what the level's stamina and intellect give, as the bars show)
        info.health = after.baseHealth - before.baseHealth + cast(int) (healthBonusFromStamina(
            afterStats.stats[Stat.stamina]) - healthBonusFromStamina(beforeStats.stats[Stat.stamina]));
        if (after.baseMana)
            info.powers[0] = after.baseMana - before.baseMana + cast(int) (manaBonusFromIntellect(
                afterStats.stats[Stat.intellect]) - manaBonusFromIntellect(beforeStats.stats[Stat.intellect]));
        foreach (i; 0 .. 5)
            info.stats[i] = afterStats.stats[i] - beforeStats.stats[i];
        return info;
    }

    /**
     * After a level change, a skill that goes with the level (weapons, defense) may now
     * rise to 5 a level; one the race and class have maximized (`SKILL_FLAG_MAXIMIZED`) is full.
     */
    void updateSkillsForLevel(const ClientData client)
    {
        import dmangos.world.character.playercreate : skillRangeType, SkillRange;

        const maxNew = cast(ushort) min(data.level * 5, ushort.max);
        const raceMask = 1u << (data.race - 1), classMask = 1u << (data.classId - 1);
        foreach (skill; skillList())
        {
            const entry = client.skillLines.lookup(skill[0]);
            if (entry is null || skill[2] == 1)
                continue;
            const range = skillRangeType(entry, racial: false);
            if (range != SkillRange.level && range != SkillRange.mono)
                continue;
            bool maximized;
            foreach (info; client.raceClassInfo(skill[0]))
                if ((info.raceMask & raceMask) && (info.classMask & classMask))
                {
                    maximized = (info.flags & skillFlagMaximized) != 0;
                    break;
                }
            const value = maximized ? maxNew : cast(ushort) min(skill[1], maxNew);
            if (value != skill[1] || maxNew != skill[2])
                setSkill(skill[0], value, maxNew);
        }
    }

    /// `ANOMALY skill-cap-behind` in the log for each skill that goes with the level (weapons, Defense) whose
    /// maximum is under 5 a level: a level's caps that were never saved (tools/harness/packetscan.py's kind).
    private void warnSkillCapsBehind(const ClientData client)
    {
        import dmangos.log : warning;
        import dmangos.world.character.playercreate : skillRangeType, SkillRange;

        if (client is null)
            return;
        foreach (skill; skillList())
        {
            const entry = client.skillLines.lookup(skill[0]);
            if (entry is null || skill[2] <= 1 || skillRangeType(entry, racial: false) != SkillRange.level)
                continue;
            if (skill[2] < data.level * 5)
                warning!"ANOMALY skill-cap-behind: %s (%s) level %s has skill %s at most %s"(data.name, guid,
                    data.level, skill[0], skill[2]);
        }
    }

    /// Movement speeds, in yards per second (the speed rates times the base speeds).
    float[MoveType.max + 1] speeds = baseMoveSpeed;

    /**
     * `_LoadQuestStatus`: the saved progress, and the quest log: the quests taken and not yet
     * rewarded, in slots, complete or with their kill counters.
     */
    void loadQuestLog(const QuestData quests)
    {
        import dmangos.world.character.quests : maxQuestLogSize, QuestState;

        foreach (q; data.quests)
            questStatus[q.quest] = q;
        uint slot;
        foreach (ref q; data.quests)
        {
            if (slot >= maxQuestLogSize)
                break;
            // In the log: under way, failed (a timed quest whose time ran out keeps it), or done and not rewarded.
            if (quests.quest(q.quest) is null || (q.status != QuestState.incomplete && q.status != QuestState.failed
                && (q.status != QuestState.complete || q.rewarded)))
                continue;
            import dmangos.world.character.quests : questCounterBits, questCounterShift, questCounterWord, questLogField,
                questSlotQuest, questSlotState, questSlotTimer, questStateShift;
            values.setSlot(questLogField(slot, questSlotQuest), q.quest);
            // The counters (3.3.5a's over two words), and the state (in 1.12 the same word's high byte).
            uint state = q.status == QuestState.complete ? 1 : q.status == QuestState.failed ? 2 : 0;
            foreach (i, count; q.mobCount)
            {
                const word = questLogField(slot, questCounterWord(i));
                values.setSlot(word, values[word] | (count & ((1u << questCounterBits) - 1)) << questCounterShift(i));
            }
            const stateWord = questLogField(slot, questSlotState);
            values.setSlot(stateWord, values[stateWord] | state << questStateShift);
            values.setSlot(questLogField(slot, questSlotTimer), cast(uint) q.timer); // a timed quest's end (Unix time)
            ++slot;
        }
    }

    /// The skill slot of `skill`, or -1.
    ptrdiff_t skillSlot(uint skill) const
    {
        foreach (i; 0 .. maxPlayerSkills)
            if ((values[PLAYER_SKILL_INFO_1_1 + 3 * i] & 0xFFFF) == skill && skill != 0)
                return i;
        return -1;
    }

    /// A skill's value and maximum, or [0, 0] if the player does not have it.
    ushort[2] skillValue(uint skill) const
    {
        const slot = skillSlot(skill);
        if (slot < 0)
            return [0, 0];
        const word = values[PLAYER_SKILL_INFO_1_1 + 3 * slot + 1];
        return [cast(ushort) word, cast(ushort)(word >> 16)];
    }

    /// 3.3.5a: whether the player has the skill and level enchantment `id` asks for (`SpellItemEnchantment.dbc`'s:
    /// a jewelcrafter's own gems, an enchanter's ring enchants; TrinityCore 3.3.5 `ApplyEnchantment` skips it else).
    bool enchantmentRequirementsMet(uint id, const WorldData world) const
    {
        // 2.4.3 under `classic_changes.profession_ring_enchants`: the enchanter's own ring enchants (Striking,
        // Spellpower, Healing Power, Stats: 2928 to 2931) only while it is one (Burning Crusade Classic)
        static if (isTbc && !isWotlk)
        {
            enum uint enchanting = 333, firstRingEnchant = 2928, lastRingEnchant = 2931;
            if (professionRingEnchants && id >= firstRingEnchant && id <= lastRingEnchant)
                return skillWithBonus(enchanting) > 0;
        }
        if (const needs = id in world.enchantmentRequirements)
            return (!(*needs)[0] || skillWithBonus((*needs)[0]) >= (*needs)[1]) && data.level >= (*needs)[2];
        return true;
    }

    /**
     * A skill's value with what auras add (`MOD_SKILL` for a while, `MOD_SKILL_TALENT` for good: the skill's
     * third field): what combat uses. 0 if the player does not have it.
     */
    uint skillWithBonus(uint skill) const
    {
        return skillNow(skill)[0];
    }

    /// `skillWithBonus` and the skill's maximum, from one look through the skills (combat asks often).
    uint[2] skillNow(uint skill) const
    {
        const slot = skillSlot(skill);
        if (slot < 0)
            return [0, 0];
        const word = values[PLAYER_SKILL_INFO_1_1 + 3 * slot + 1];
        const bonus = values[PLAYER_SKILL_INFO_1_1 + 3 * slot + 2];
        const total = cast(int)(word & 0xFFFF) + cast(short)(bonus & 0xFFFF) + cast(short)(bonus >> 16);
        return [total > 0 ? total : 0, word >> 16];
    }

    /// The auras' skill bonuses into the skills' third fields: the temporary half, then the permanent.
    void refreshSkillBonuses()
    {
        foreach (i; 0 .. maxPlayerSkills)
        {
            const id = values[PLAYER_SKILL_INFO_1_1 + 3 * i] & 0xFFFF;
            if (id == 0)
                continue;
            const temporary = auras.totalByMisc(AuraType.modSkill, id);
            const permanent = auras.totalByMisc(AuraType.modSkillTalent, id);
            values.setSlot(PLAYER_SKILL_INFO_1_1 + 3 * i + 2,
                cast(uint) cast(ushort) cast(short) temporary | cast(uint) cast(ushort) cast(short) permanent << 16);
        }
    }

    /// The staff.support capability grants languages for this session without writing character_skills.
    package(dmangos.world) void learnGmLanguages()
    {
        import dmangos.world.core.defines : languageSkills;

        foreach (skill; languageSkills)
            if (skillSlot(skill) < 0)
                setSkill(skill, 300, 300);
    }

    /// The skills the player has: id, value and maximum.
    uint[3][] skillList() const
    {
        uint[3][] list;
        foreach (i; 0 .. maxPlayerSkills)
            if (const id = values[PLAYER_SKILL_INFO_1_1 + 3 * i] & 0xFFFF)
            {
                const word = values[PLAYER_SKILL_INFO_1_1 + 3 * i + 1];
                list ~= [id, word & 0xFFFF, word >> 16];
            }
        return list;
    }

    /// Adds the skill or changes it; a maximum of 0 removes it. False if no slot is free.
    bool setSkill(uint skill, ushort value, ushort maxValue)
    in (skill > 0 && skill <= ushort.max)
    {
        auto slot = skillSlot(skill);
        if (maxValue == 0)
        {
            if (slot >= 0)
                foreach (i; 0 .. 3)
                    values.set!PLAYER_SKILL_INFO_1_1(3 * slot + i, 0u);
            return true;
        }
        if (slot < 0)
            foreach (i; 0 .. maxPlayerSkills)
                if (values[PLAYER_SKILL_INFO_1_1 + 3 * i] == 0)
                {
                    slot = i;
                    break;
                }
        if (slot < 0)
            return false;
        values.set!PLAYER_SKILL_INFO_1_1(3 * slot, skill);
        values.set!PLAYER_SKILL_INFO_1_1(3 * slot + 1, value | uint(maxValue) << 16);
        return true;
    }

    /// Whether the spellbook has the spell.
    bool knowsSpell(uint spell) const
    {
        return spells.canFind(spell);
    }

    /// Whether the player knows `spell`: in the spellbook, or a saved lower rank it replaced; not disabled.
    bool hasSpell(uint spell) const
    {
        return knowsSpell(spell) || data.spells.canFind!(row => row.spell == spell && !row.disabled);
    }

    /// A `character_spell` row was written: `data.spells`, which the next `loadAbilities` starts from, follows.
    void recordSpellRow(const NewSpell row)
    {
        foreach (ref saved; data.spells)
            if (saved.spell == row.spell)
            {
                saved = row;
                return;
            }
        data.spells ~= row;
    }

    /// A `character_spell` row was deleted.
    void forgetSpellRow(uint spell)
    {
        import std.algorithm.mutation : remove;

        data.spells = data.spells.remove!(row => row.spell == spell);
    }

    /// A `character_skills` row was written; a `max` of 0 means it was deleted.
    void recordSkillRow(const NewSkill row)
    {
        import std.algorithm.mutation : remove;

        data.skills = data.skills.remove!(saved => saved.skill == row.skill);
        if (row.max)
            data.skills ~= row;
    }

    /**
     * The spellbook, skills and proficiencies of new abilities (a spell learned in the world). True if
     * the proficiencies changed, which the client is told with `SMSG_SET_PROFICIENCY`.
     */
    bool applyAbilities(const ref KnownAbilities abilities, const WorldData world, const ClientData client)
    {
        foreach (skill; skillList)
            if (!abilities.skills.canFind!(known => known.skill == skill[0]))
                setSkill(skill[0], 0, 0);
        foreach (known; abilities.skills)
            setSkill(known.skill, known.value, known.max);
        const before = proficiency;
        spells = null;
        proficiency = [0, 0];
        dualWield = titanGrip = false;
        setSpells(abilities, world, client);
        return proficiency != before;
    }

private:
    // -----------------------------------------------------------------------
    // Items
    // -----------------------------------------------------------------------

    void loadItems()
    {
        // Character slots first, so the bags exist before what is in them.
        foreach (pass; 0 .. 2)
            foreach (ref record; data.items)
            {
                if ((record.bag == 0) != (pass == 0))
                    continue;
                if (auto problem = inventory.load(record))
                    warning!"character %s: item %s (entry %s) in bag %s slot %s not loaded: %s"(data.guid,
                        record.guid, record.entry, record.bag, record.slot, problem);
            }
    }

    // -----------------------------------------------------------------------
    // Fields (the character row, its level's stats, display ids, the stat system)
    // -----------------------------------------------------------------------

    /// 2.4.3: the gems in the sockets of what is worn (unbroken), by colour: meta, red, yellow, blue.
    package uint[4] wornGemCounts(const WorldData world)
    {
        uint[4] counts;
        static if (isTbc)
            foreach (ubyte slot; 0 .. equipmentSlotEnd)
                if (const item = inventory.equipped(slot))
                    if (item.durability != 0 || item.maxDurability == 0)
                        foreach (socket; 2 .. 5)
                            if (const color = item.enchantment(socket) in world.gemColors)
                                foreach (b; 0 .. 4)
                                    if (*color & (1u << b))
                                        ++counts[b];
        return counts;
    }

    void computeDerived(const WorldData world)
    {
        refreshSkillBonuses(); // before the chances, which use them
        StatInputs input;
        input.race = data.race;
        input.classId = data.classId;
        input.level = data.level;
        input.form = values.getByte!(shapeshiftFormField)(shapeshiftFormByte);
        input.levelStats = world.levelStats(data.race, data.classId, data.level);
        input.classStats = world.classStats(data.classId, data.level);
        const disarmed = values.hasAnyFlag!UNIT_FIELD_FLAGS(UnitFlags.disarmed);
        // 3.3.5a: the off hand's (and shield's) and the ranged weapon's taken too (Dismantle; Disarm's ranged)
        const offDisarmed = isWotlk && auras.has(AuraType.modDisarmOffhand), rangedDisarmed = isWotlk
            && auras.has(AuraType.modDisarmRanged);
        const gemCounts = wornGemCounts(world); // (2.4.3: a meta gem works while its condition holds)
        foreach (ubyte slot; 0 .. equipmentSlotEnd)
            if (const item = inventory.equipped(slot))
                if ((item.durability != 0 || item.maxDurability == 0) // a broken item gives nothing
                        && !(disarmed && slot == equipmentSlotMainhand) // nor a weapon taken (Disarm)
                        && !(offDisarmed && slot == equipmentSlotOffhand) && !(rangedDisarmed && slot == equipmentSlotRanged))
                {
                    input.equipment[slot] = scaledForLevel(world.gameTables, item.proto, data.level); // (an heirloom)
                    // Its enchantments: the permanent, the temporary and the random property's (2.4.3's: its gems
                    // and their bonus too, the property's in 6 to 10).
                    const attack = slot == equipmentSlotMainhand ? 0 : slot == equipmentSlotOffhand ? 1
                        : slot == equipmentSlotRanged ? 2 : -1;
                    foreach (enchantSlot; wornEnchantSlots)
                        if (const effects = item.enchantment(enchantSlot) in world.enchantmentEffects)
                        {
                            if (const condition = item.enchantment(enchantSlot) in world.enchantmentConditions)
                                if (!world.conditionMet(*condition, gemCounts))
                                    continue;
                            if (!enchantmentRequirementsMet(item.enchantment(enchantSlot), world))
                                continue;
                            input.enchantments.add(suffixScaled(item, *effects, world), attack,
                                item.proto.details.delay);
                        }
                }
        input.ammo = values[PLAYER_AMMO_ID] in world.items;
        // What auras add (stat and resistance modifiers, ...).
        foreach (i; 0 .. 5)
        {
            input.auras.stats[i] = auras.totalByMisc(AuraType.modStat, i) + auras.totalByMisc(AuraType.modStat, -1);
            input.auras.statPercent[i] = auras.totalByMisc(AuraType.modPercentStat, i)
                + auras.totalByMisc(AuraType.modPercentStat, -1);
        }
        foreach (school; 0 .. 7)
            input.auras.resistances[school] = auras.totalByMiscMask(AuraType.modResistance, 1 << school)
                + auras.greatestByMiscMask(AuraType.modResistanceExclusive, 1 << school);
        input.auras.attackPower = auras.total(AuraType.modAttackPower);
        input.auras.rangedAttackPower = auras.total(AuraType.modRangedAttackPower);
        // (and 2.4.3's `MOD_INCREASE_MAX_HEALTH`, 230, and `MOD_INCREASE_HEALTH_2`, 250)
        input.auras.health = auras.total(AuraType.modIncreaseHealth) + auras.total(AuraType.modIncreaseMaxHealth)
            + auras.total(AuraType.modIncreaseHealth2);
        foreach (int power; 0 .. 5)
            input.auras.power[power] = auras.totalByMisc(AuraType.modIncreaseEnergy, power);
        foreach (int i; 0 .. 5)
        {
            input.auras.statTotal[i] = auras.multiplier(AuraType.modTotalStatPercentage, (int m) => m == i || m == -1);
            input.auras.powerTotal[i] = auras.multiplier(AuraType.modIncreaseEnergyPercent, (int m) => m == i);
        }
        foreach (int school; 0 .. 7)
        {
            input.auras.resistanceBase[school] = auras.multiplier(AuraType.modBaseResistancePct,
                (int m) => (m & (1 << school)) != 0);
            input.auras.resistanceTotal[school] = auras.multiplier(AuraType.modResistancePct,
                (int m) => (m & (1 << school)) != 0);
        }
        // 2.4.3's and 3.3.5a's Enrage (5229): "reduces base armor by 27% in Bear Form and 16% in Dire Bear Form" (its tooltip; the
        // spell its cores cast for it, 25503, is in neither's Spell.dbc): the items' armor
        static if (isTbc) // (the feral set 70726: "no longer decreases your armor")
            if (auras.find(5229) !is null && (!isWotlk || auras.find(70_726) is null) && (input.form == 5 || input.form == 8))
                input.auras.resistanceBase[0] *= input.form == 5 ? 0.73f : 0.84f;
        static if (isWotlk)
            input.auras.healthBase = auras.multiplier(AuraType.modBaseHealthPct);
        input.auras.healthTotal = auras.multiplier(AuraType.modIncreaseHealthPercent);
        input.auras.attackPowerTotal = auras.multiplier(AuraType.modAttackPowerPct);
        input.auras.offHandDamage = auras.multiplier(AuraType.modOffhandDamagePct);
        foreach (uint type; 0 .. 3)
            input.auras.attackTime[type] = auras.attackTimeFactor(type);
        input.auras.armorFromIntellect = auras.totalByMiscMask(AuraType.modResistanceOfStatPercent, 1); // armor only
        foreach (int i; 0 .. 5)
        {
            input.auras.attackPowerOfStat[i] = auras.totalByMisc(AuraType.modAttackPowerOfStatPercent, i);
            input.auras.rangedAttackPowerOfStat[i] = auras.totalByMisc(AuraType.modRangedAttackPowerOfStatPercent, i);
        }
        input.auras.armorPerAttackPower = auras.total(AuraType.modAttackPowerOfArmor);
        input.auras.rangedAttackPowerTotal = auras.multiplier(AuraType.modRangedAttackPowerPct);
        static if (isTbc) // 2.4.3's `MOD_RATING`: its ratings a bit each in its misc value
            foreach (cr; 0 .. combatRatings)
                input.auras.ratings[cr] = auras.totalByMiscMask(AuraType.modRating, 1 << cr) + gmRatingBonus;
        static if (isTbc) // (Predatory Strikes' and Heart of the Wild's form parts)
            if (data.classId == PlayerClass.druid)
                feralTalents(world, input, (uint spell) => knowsSpell(spell));
        stats = computeStats(input);
        static if (isTbc)
        {
            // `MOD_RATING_FROM_STAT` (220): its ratings (a bit each in its misc value) gain a percent of the stat
            // its second misc value names (CMaNGOS-tbc `Player::UpdateRating`)
            foreach (aura; auras.list)
                foreach (k; 0 .. 3)
                    if ((aura.effects & (1 << k)) && aura.type(k) == AuraType.modRatingFromStat)
                    {
                        const stat = aura.spell.casting.miscValueB[k];
                        if (stat >= 0 && stat < 5)
                            foreach (cr; 0 .. combatRatings)
                                if (aura.misc(k) & (1 << cr))
                                    stats.ratings[cr] += cast(int)(stats.stats[stat] * aura.amount[k] / 100.0f);
                    }
            foreach (cr; 0 .. combatRatings)
                values.set!PLAYER_FIELD_COMBAT_RATING_1(cr, cast(uint)(stats.ratings[cr] > 0 ? stats.ratings[cr] : 0));
            // 2.4.3's haste rating: the attacks that much faster (CMaNGOS-tbc `ApplyRatingMod`'s attack time percent)
            foreach (type, cr; [CombatRating.hasteMelee, CombatRating.hasteMelee, CombatRating.hasteRanged])
                if (const haste = ratingBonus(cr))
                    stats.attackTime[type] = cast(uint)(stats.attackTime[type] / (1 + haste / 100));
        }
        chances = meleeChances(chanceInputs(world));
        damageMods = DamageMods.of(auras, (ubyte slot) {
            const item = inventory.equipped(slot);
            return item is null || item.proto.itemClass != ItemClass.weapon ? -1 : cast(int) item.proto.subClass;
        }, (AttackType type) => stats.damage[type].max > 0 ? weaponSchool(type) : 0);
        foreverDamageMods();
    }

    /// A Forever realm's damage talents on `damageMods`: Lone Wolf (with no pet out alone), Improved Tracking (the
    /// tracked type's damage more).
    private void foreverDamageMods()
    {
        import dmangos.world.spells.foreverrules : improvedTracking, loneWolfUndone;

        if (clientData is null || !clientData.foreverIds.length)
            return;
        const undone = loneWolfUndone(clientData, auras.list, values.summonGuid != 0);
        damageMods.swing[] *= undone;
        damageMods.school[] *= undone;
        improvedTracking(clientData, auras.list, damageMods.versus[]);
    }

    // The school index of a swing of `type`: its weapon's first damage line.
    private uint weaponSchool(AttackType type) const
    {
        static immutable ubyte[3] slots = [equipmentSlotMainhand, equipmentSlotOffhand, equipmentSlotRanged];
        const item = inventory.equipped(slots[type]);
        return item is null ? 0 : item.proto.details.damage[0].school;
    }

    /**
     * What the melee formulas (`dmangos.world.combat`) need of this player now: its weapons and their
     * skills and damage, its own chances, its defense and armor.
     */
    public Fighter fighter() const
    {
        import dmangos.world.character.inventory : itemSkill;

        Fighter f;
        f.guid = guid;
        f.player = f.playerControlled = true;
        if (formCreatureType)
            f.creatureType = formCreatureType; // a beast in Cat Form
        f.level = data.level;
        f.classId = data.classId;
        f.position = movement.position;
        f.combatReach = values.get!UNIT_FIELD_COMBATREACH;
        enum uint running = MovementFlags.forward | MovementFlags.backward | MovementFlags.strafeLeft
            | MovementFlags.strafeRight;
        f.runningAround = (movement.flags & running) && !(movement.flags & MovementFlags.walkMode);
        f.alive = deathState == DeathState.alive && values.health > 0;
        f.standing = values.getByte!UNIT_FIELD_BYTES_1(0) == 0;
        enum uint skillUnarmed = 162, skillDefense = 95;
        static immutable ubyte[3] slots = [equipmentSlotMainhand, equipmentSlotOffhand, equipmentSlotRanged];
        foreach (type, slot; slots)
        {
            const item = weaponFor(slot);
            const skill = item !is null ? itemSkill(item.proto) : type == AttackType.mainHand ? skillUnarmed : 0;
            if (skill)
            {
                const now = skillNow(skill);
                f.weaponSkill[type] = now[0];
                f.weaponSkillMax[type] = now[1];
            }
            f.damage[type] = [stats.damage[type].min, stats.damage[type].max];
            // Its attack power against a creature type, as damage a blow at its speed (CMaNGOS's
            // `MeleeDamageBonusDone`: AP / 14 a second), and its flat damage against one.
            if (auras.list.length)
                foreach (t; 1 .. creatureTypes)
                {
                    const typeMask = 1 << (t - 1);
                    const ap = auras.totalByMiscMask(type == AttackType.ranged ? AuraType.modRangedAttackPowerVersus
                        : AuraType.modMeleeAttackPowerVersus, typeMask);
                    const flat = auras.totalByMiscMask(AuraType.modDamageDoneCreature, typeMask);
                    if (ap || flat)
                        f.damageVersusFlat[type][t] = ap / 14.0f * stats.attackTime[type] / 1000.0f + flat;
                }
            if (item !is null)
                f.damageSchool[type] = item.proto.details.damage[0].school;
            if (f.damageSchool[type] == 0)
                f.weaponDamageFlat[type] = auras.totalForWeapon(AuraType.modDamageDone,
                    item is null ? -1 : item.proto.subClass, 1);
        }
        f.crit = chances.crit;
        f.auraCrit = chances.auraCrit;
        const ignored = -auras.totalByMiscMask(AuraType.modTargetResistance, 1); // (its physical part: armor)
        f.armorIgnored = ignored > 0 ? ignored : 0;
        if (clientData !is null && clientData.foreverIds.length) // a Forever realm's Weaponmaster with a mace
        {
            const weapon = weaponFor(equipmentSlotMainhand);
            const subClass = weapon is null ? -1 : cast(int) weapon.proto.subClass;
            // (and Forever's own share of armor ignored, 280: its Mace Specialization, Serrated Blades)
            f.armorIgnoredPercent = weaponBenefit(auras.list, clientData, subClass).armorIgnored
                + auras.totalForWeapon(AuraType.modArmorPenetrationPct, subClass);
        }
        f.reductionIgnored = isWotlk ? auras.total(AuraType.modIgnoreDamageReduction) : 0; // (Sanctified Wrath)
        f.hitBonus = auras.total(AuraType.modHitChance); // `MOD_HIT_CHANCE`: fewer misses
        if (clientData !is null && clientData.foreverIds.length) // a Forever realm's Furious Precision: off hand
        {
            f.offHandHitBonus = offHandHit(auras.list, clientData);
            f.hitBonus -= f.offHandHitBonus;
        }
        static if (isTbc)
            tbcRatingsInto(f);
        f.dualWield = dualWield && weaponFor(equipmentSlotOffhand) !is null // `hasOffhandWeaponForAttack`
            && !(isWotlk && auras.has(AuraType.modDisarmOffhand)); // (3.3.5a's Dismantle)
        static if (isTbc && !isWotlk) // the shaman's Dual Wield Specialization: "while dual wielding" only
            if (!f.dualWield)
                foreach (aura; auras.list)
                    if (aura.spell.id == 30_816 || aura.spell.id == 30_818 || aura.spell.id == 30_819)
                        f.hitBonus -= aura.amount[0];
        const defense = skillNow(skillDefense);
        f.defenseSkill = defense[0];
        f.defenseSkillMax = defense[1];
        f.dodge = chances.dodge;
        f.parry = chances.parry;
        f.block = chances.block;
        // A parry needs a weapon in hand; a block a shield.
        f.canParry = chances.canParry
            && (weaponFor(equipmentSlotMainhand) !is null || weaponFor(equipmentSlotOffhand) !is null);
        const shield = inventory.equipped(equipmentSlotOffhand);
        f.canBlock = chances.canBlock && shield !is null && shield.proto.details.block
            && (shield.durability != 0 || shield.maxDurability == 0);
        f.shieldBlock = chances.shieldBlock;
        f.armor = stats.resistances[0] > 0 ? stats.resistances[0] : 0;
        f.swingMs = stats.attackTime;
        damageMods.into(f);
        // An aura needing its holder under 35% health (`CasterAuraState` 13: Ardent Defender's "When you have less
        // than 35% health, all damage taken is reduced"): its damage taken only while it is
        enum uint underThirtyFivePercent = 13;
        if (values.health * 100 >= values.maxHealth * 35)
            foreach (aura; auras.list)
                if (aura.spell.casterAuraState == underThirtyFivePercent)
                    foreach (i; 0 .. 3)
                        if ((aura.effects & (1 << i)) && aura.type(i) == AuraType.modDamagePercentTaken
                                && aura.amount[i] > -100)
                            foreach (s; 0 .. 7)
                                if (aura.misc(i) & (1 << s))
                                    f.damageTaken[s] /= (100.0f + aura.amount[i]) / 100.0f;
        f.stealthFrom(auras);
        if (auras.list.length)
        {
            import dmangos.world.combat : Immunities;

            f.immune = Immunities.of(auras);
            f.attackerChancesFrom(auras);
            f.invisibilityFrom(auras);
        }
        return f;
    }

    /// The skill a swing of `type` uses: that of the weapon (item class 2, not broken) in its slot; unarmed for
    /// an empty main hand; 0 if none.
    public uint weaponSkillFor(AttackType type) const
    {
        import dmangos.world.character.inventory : itemSkill;

        enum uint skillUnarmed = 162;
        static immutable ubyte[3] slots = [equipmentSlotMainhand, equipmentSlotOffhand, equipmentSlotRanged];
        const item = weaponFor(slots[type]);
        return item !is null ? itemSkill(item.proto) : type == AttackType.mainHand ? skillUnarmed : 0;
    }

    /// The melee chances again, after a weapon or defense skill changed.
    public void refreshChances(const WorldData world)
    {
        chances = meleeChances(chanceInputs(world));
    }

    private const(Item) weaponFor(ubyte slot) const
    {
        enum uint itemClassWeapon = 2;
        const item = inventory.equipped(slot);
        if (item is null || item.proto.itemClass != itemClassWeapon)
            return null;
        return item.durability != 0 || item.maxDurability == 0 ? item : null;
    }

    /// Adds (or takes) power of `type`, within 0 and the maximum. Returns whether it changed.
    public bool modifyPower(Power type, int amount)
    {
        return addPower(type, amount);
    }

    /// What `meleeChances` needs of this player: its weapons' and defense skills, its Parry and Block.
    private ChanceInputs chanceInputs(const WorldData world) const
    {
        import dmangos.world.character.inventory : itemSkill;
        import dmangos.world.spells : SpellEffect;

        ChanceInputs c;
        c.classId = data.classId;
        c.level = data.level;
        static if (isTbc)
            if (world.gameTables.loaded)
            {
                import dmangos.world.data.clientdata : GameTables;
                c.critPerAgility = GameTables.of(world.gameTables.meleeCrit, data.classId, data.level);
                if (data.classId >= 1 && data.classId <= world.gameTables.meleeCritBase.length)
                    c.critBase = world.gameTables.meleeCritBase[data.classId - 1];
            }
        c.agility = stats.stats[Stat.agility];
        c.strength = stats.stats[Stat.strength];
        uint skillFor(ubyte slot, uint unarmed)
        {
            const item = inventory.equipped(slot);
            const skill = item is null ? unarmed : itemSkill(item.proto);
            return skill ? skillWithBonus(skill) : 0;
        }
        enum uint skillUnarmed = 162, skillDefense = 95;
        c.mainHandSkill = skillFor(equipmentSlotMainhand, skillUnarmed);
        c.rangedSkill = skillFor(equipmentSlotRanged, 0);
        c.defenseSkill = skillWithBonus(skillDefense);
        foreach (id; spells)
            if (const info = world.spells.spell(id))
            {
                c.canParry |= info.hasEffect(SpellEffect.parry);
                c.canBlock |= info.hasEffect(SpellEffect.block);
            }
        c.shieldBlockPercent = auras.multiplier(AuraType.modShieldBlockvaluePct);
        if (const shield = inventory.equipped(equipmentSlotOffhand))
            if (shield.durability != 0 || shield.maxDurability == 0)
                c.shieldBlock = shield.proto.details.block;
        c.flatBlock = auras.total(AuraType.modShieldBlockvalue);
        static if (isWotlk)
            c.flatBlock = max(0, c.flatBlock + stats.blockValue);
        // What auras (talents, buffs) add to the chances; crit only those for the weapon in hand.
        int subClassOf(ubyte slot)
        {
            const item = inventory.equipped(slot);
            return item is null || item.proto.itemClass != ItemClass.weapon ? -1 : cast(int) item.proto.subClass;
        }
        const critAll = auras.total(AuraType.modCritChanceAll); // (3.3.5a's 290: Combat Expertise)
        c.auraCrit = auras.totalForWeapon(AuraType.modCritPercent, subClassOf(equipmentSlotMainhand)) + critAll;
        c.auraRangedCrit = auras.totalForWeapon(AuraType.modCritPercent, subClassOf(equipmentSlotRanged)) + critAll;
        if (clientData !is null && clientData.foreverIds.length) // a Forever realm's Weaponmaster with an axe
            c.auraCrit += weaponBenefit(auras.list, clientData, subClassOf(equipmentSlotMainhand)).crit;
        c.auraDodge = auras.total(AuraType.modDodgePercent);
        c.auraParry = auras.total(AuraType.modParryPercent);
        c.auraBlock = auras.total(AuraType.modBlockPercent);
        // 2.4.3's ratings, as the chances and skills they are (CMaNGOS-tbc `UpdateRating`)
        with (CombatRating)
        {
            c.auraCrit += ratingBonus(critMelee);
            c.auraRangedCrit += ratingBonus(critRanged);
            c.auraDodge += ratingBonus(dodge);
            c.auraParry += ratingBonus(parry);
            c.auraBlock += ratingBonus(block);
            c.defenseSkill += ratingPoints(defenseSkill);
            static if (isWotlk)
            {
                c.dodgeFromRating = ratingBonus(dodge);
                c.parryFromRating = ratingBonus(parry);
                c.defenseFromRating = ratingPoints(defenseSkill);
                c.baseAgility = world.levelStats(data.race, data.classId, data.level).stats[Stat.agility];
            }
            c.mainHandSkill += ratingPoints(weaponSkill) + ratingPoints(weaponSkillMainhand);
            c.rangedSkill += ratingPoints(weaponSkill) + ratingPoints(weaponSkillRanged);
        }
        return c;
    }

    /**
     * 3.3.5a: the glyph sockets (`GlyphSlot.dbc`'s, each at its place) and those open at this level: two at 15, a
     * major at 30, a minor at 50, a minor at 70, a major at 80 (patch 3.0.2; the bits as TrinityCore 3.3.5's
     * `InitGlyphsForLevel` sets them, the cores' estimate).
     */
    static if (isWotlk)
    private void setGlyphSlots(const ClientData client)
    {
        foreach (ref slot; client.glyphSlots.rows)
            if (slot.order >= 1 && slot.order <= 6)
                values.set!PLAYER_FIELD_GLYPH_SLOTS_1(slot.order - 1, slot.id);
        uint open;
        if (data.level >= 15)
            open |= 0x01 | 0x02;
        if (data.level >= 30)
            open |= 0x08;
        if (data.level >= 50)
            open |= 0x04;
        if (data.level >= 70)
            open |= 0x10;
        if (data.level >= 80)
            open |= 0x20;
        values.set!PLAYER_GLYPHS_ENABLED(open);
    }

    void setPlayerFields(const WorldData world, const ClientData client)
    {
        alias v = values;
        const race = client.races.lookup(data.race);
        const classEntry = client.classes.lookup(data.classId);
        const powerType = classEntry is null ? Power.mana : cast(Power) classEntry.powerType;

        v.set!OBJECT_FIELD_GUID(guid);
        v.set!OBJECT_FIELD_TYPE(TypeMask.object | TypeMask.unit | TypeMask.player);

        // Display ids, by race and gender
        const displayId = race is null ? 0 : (data.gender == 0 ? race.maleDisplayId : race.femaleDisplayId);
        v.set!OBJECT_FIELD_SCALE_X(client.displayScale(displayId));
        v.set!UNIT_FIELD_DISPLAYID(displayId);
        v.set!UNIT_FIELD_NATIVEDISPLAYID(displayId);
        const model = displayId in world.models;
        v.set!UNIT_FIELD_BOUNDINGRADIUS(model is null ? defaultBoundingRadius : model.boundingRadius);
        static if (isWotlk) // (3.3.5a: how high a hovering unit floats; 1 by default)
            v.set!(imported!"dmangos.protocol.updatefields".UNIT_FIELD_HOVERHEIGHT)(1.0f);
        v.set!UNIT_FIELD_COMBATREACH(model is null ? defaultCombatReach : model.combatReach);

        v.setLevel(data.level);
        v.setFactionTemplate(race is null ? 0 : race.factionId);
        v.set!UNIT_FIELD_BYTES_0(data.race | data.classId << 8 | data.gender << 16 | uint(powerType) << 24);
        if (powerType == Power.rage || powerType == Power.mana)
            v.setByte!UNIT_FIELD_BYTES_1(1, 0xEE); // UNIT_BYTES_1_OFFSET_PET_LOYALTY
        // (3.3.5a reads this byte as PvP, free-for-all and sanctuary: `mirrorPvpByte`)
        v.setByte!UNIT_FIELD_BYTES_2(1, isWotlk ? 0 : unitByte2FlagSupportable | unitByte2FlagUnk5);
        v.set!UNIT_FIELD_FLAGS(unitFlagPlayerControlled);
        v.set!UNIT_MOD_CAST_SPEED(1.0f);

        // Health and powers: saved values, within the maximums.
        setStatFields(data.health == 0 ? uint.max : data.health, data.power);

        // Player
        // AFK, DND, GM, and the PvP wish and free-for-all do not outlast a logout.
        v.set!PLAYER_FLAGS(data.playerFlags & ~(PlayerFlags.afk | PlayerFlags.dnd | PlayerFlags.gm | 0x200u | 0x80u));
        v.set!PLAYER_BYTES(data.playerBytes);
        v.set!PLAYER_BYTES_2(data.playerBytes2);
        v.setByte!PLAYER_BYTES_2(3, RestState.normal);
        v.setHalf!PLAYER_BYTES_3(0, data.gender);
        v.setByte!PLAYER_FIELD_BYTES(2, data.actionBars);
        v.set!PLAYER_XP(data.xp);
        v.set!PLAYER_NEXT_LEVEL_XP(world.xpForLevel(data.level));
        static if (isTbc)
            v.set!PLAYER_FIELD_MAX_LEVEL(rules.maxLevel); // the level the client shows as the last
        static if (isWotlk)
            setGlyphSlots(client);
        v.set!PLAYER_FIELD_COINAGE(data.money);
        v.set!PLAYER_AMMO_ID(data.ammoId);
        v.set!PLAYER_FIELD_WATCHED_FACTION_INDEX(data.watchedFaction);
        foreach (i, n; parseNumbers(data.exploredZones, exploredZonesSize))
            v.set!PLAYER_EXPLORED_ZONES_1(i, n);
    }

    /// The spells' costs, and damage by school and healing for the expansion character sheets.
    package(dmangos.world) void setSpellBonusFields()
    {
        import dmangos.world.spells.power : setCostFields;

        setCostFields(values, auras, powerType);
        static if (isTbc)
        {
            import dmangos.world.spells.power : damagePower, healingPower;

            foreach (school; 1 .. 7)
                values.set!PLAYER_FIELD_MOD_DAMAGE_DONE_POS(school, max(0, damagePower(stats, values, auras, 1 << school)));
            values.set!PLAYER_FIELD_MOD_HEALING_DONE_POS(max(0, healingPower(stats, values, auras)));
            // The sheet's spell penetration (spell schools' share of `MOD_TARGET_RESISTANCE`, negative) and armor
            // ignored (its physical share) (CMaNGOS-tbc `HandleModTargetResistance`).
            enum int spellSchools = 0x7E, physical = 1;
            values.set!PLAYER_FIELD_MOD_TARGET_RESISTANCE(auras.totalByMiscMask(AuraType.modTargetResistance, spellSchools));
            values.set!PLAYER_FIELD_MOD_TARGET_PHYSICAL_RESISTANCE(
                auras.totalByMiscMask(AuraType.modTargetResistance, physical));
        }
        static if (isTbc && !isWotlk)
        {
            // The sheet's mana a second, not casting and casting: spirit's (with its auras), and mana per five
            // seconds; casting, of spirit's the share `MOD_MANA_REGEN_INTERRUPT` keeps (CMaNGOS-tbc `UpdateManaRegen`).
            const perFive = (auras.totalByMisc(AuraType.modPowerRegen, Power.mana) + stats.manaPer5) / 5.0f;
            const spirit = spiritManaPerSecond() * powerRegenFactor(Power.mana);
            const kept = min(max(auras.total(AuraType.modManaRegenInterrupt), 0), 100);
            values.set!PLAYER_FIELD_MOD_MANA_REGEN(perFive + spirit);
            values.set!PLAYER_FIELD_MOD_MANA_REGEN_INTERRUPT(perFive + spirit * kept / 100.0f);
        }
        static if (isWotlk)
            setPowerRegenFields();
    }

    private import dmangos.world.character.powerprediction : WrathPowerPrediction;
    mixin WrathPowerPrediction;

    /// Write the derived stats and clamp health and powers to the new maxima.
    void setStatFields(uint health, const uint[maxPowers] power)
    {
        alias v = values;
        v.setMaxHealth(stats.maxHealth);
        v.setHealth(min(health, stats.maxHealth));
        foreach (i; 0 .. maxPowers)
        {
            v.setMaxPower(i, stats.maxPower[i]);
            v.setPower(i, min(power[i], stats.maxPower[i]));
        }
        static if (isWotlk)
            if (data.classId == deathKnight)
            {
                // Its six runes (power 5: their count, as TrinityCore 3.3.5 keeps it at 8, the cores' estimate) and
                // 100 runic power (1000 tenths), which empties out of combat.
                enum uint runes = 5, runicPower = runicPower;
                v.setMaxPower(runes, 8);
                v.setPower(runes, 8);
                v.setRuneRefreshRate(1000.0f / Runes.refreshMs); // (the client's own timer)
                const most = 1000 + auras.totalByMisc(AuraType.modIncreaseEnergy, runicPower); // (Runic Power Mastery)
                v.setMaxPower(runicPower, most);
                v.setPower(runicPower, min(v.power(runicPower), most));
            }
        v.set!UNIT_FIELD_BASE_HEALTH(stats.baseHealth);
        v.set!UNIT_FIELD_BASE_MANA(stats.baseMana);
        // Stats are whole numbers on the wire: UNIT_FIELD_STAT* are integer fields, and the float bonus
        // fields are sent converted to integers too.
        foreach (i; 0 .. 5)
        {
            v.set!UNIT_FIELD_STAT0(i, cast(int) stats.stats[i]);
            static if (isTbc) // (2.4.3: the unit's, every unit's)
            {
                v.set!UNIT_FIELD_POSSTAT0(i, cast(int) stats.positiveBonus[i]);
                v.set!UNIT_FIELD_NEGSTAT0(i, cast(int) stats.negativeBonus[i]);
            }
            else
            {
                v.set!PLAYER_FIELD_POSSTAT0(i, cast(int) stats.positiveBonus[i]);
                v.set!PLAYER_FIELD_NEGSTAT0(i, cast(int) stats.negativeBonus[i]);
            }
        }
        foreach (i; 0 .. 7)
        {
            v.set!UNIT_FIELD_RESISTANCES(i, stats.resistances[i]);
            v.set!PLAYER_FIELD_MOD_DAMAGE_DONE_PCT(i, 1.0f);
        }
        setSpellBonusFields();
        v.set!UNIT_FIELD_ATTACK_POWER(stats.attackPower);
        v.set!UNIT_FIELD_RANGED_ATTACK_POWER(stats.rangedAttackPower);
        // Attack times are sent as whole numbers, not floats.
        v.set!UNIT_MOD_CAST_SPEED(castSpeedFactor()); // Curse of Tongues: the client's cast bar
        v.set!UNIT_FIELD_BASEATTACKTIME(stats.attackTime[AttackType.mainHand]);
        v.set!UNIT_FIELD_BASEATTACKTIME(1, stats.attackTime[AttackType.offHand]); // the off hand
        v.set!UNIT_FIELD_RANGEDATTACKTIME(stats.attackTime[AttackType.ranged]);
        v.set!UNIT_FIELD_MINDAMAGE(stats.damage[AttackType.mainHand].min);
        v.set!UNIT_FIELD_MAXDAMAGE(stats.damage[AttackType.mainHand].max);
        v.set!UNIT_FIELD_MINOFFHANDDAMAGE(stats.damage[AttackType.offHand].min);
        v.set!UNIT_FIELD_MAXOFFHANDDAMAGE(stats.damage[AttackType.offHand].max);
        v.set!UNIT_FIELD_MINRANGEDDAMAGE(stats.damage[AttackType.ranged].min);
        v.set!UNIT_FIELD_MAXRANGEDDAMAGE(stats.damage[AttackType.ranged].max);
        v.set!PLAYER_CRIT_PERCENTAGE(chances.critShown);
        v.set!PLAYER_RANGED_CRIT_PERCENTAGE(chances.rangedCritShown);
        v.set!PLAYER_DODGE_PERCENTAGE(chances.dodgeShown);
        static if (isTbc)
        {
            v.set!PLAYER_EXPERTISE(expertisePoints(equipmentSlotMainhand));
            v.set!PLAYER_OFFHAND_EXPERTISE(expertisePoints(equipmentSlotOffhand));
        }
        v.set!PLAYER_PARRY_PERCENTAGE(chances.parryShown);
        v.set!PLAYER_BLOCK_PERCENTAGE(chances.blockShown);
        static if (isTbc) // 2.4.3's character sheet (CMaNGOS-tbc `UpdateAllSpellCritChances`)
        {
            v.set!PLAYER_OFFHAND_CRIT_PERCENTAGE(chances.critShown);
            v.set!PLAYER_SHIELD_BLOCK(chances.shieldBlock);
            const spellBase = spellCritFromIntellect() + auras.total(AuraType.modSpellCritChance)
                + auras.total(AuraType.modCritChanceAll);
            foreach (school; 0 .. 7)
                v.set!PLAYER_SPELL_CRIT_PERCENTAGE1(school,
                    spellBase + auras.totalByMiscMask(AuraType.modSpellCritChanceSchool, 1 << school));
        }
    }

    /// The crit chance of this player's spells, from its intellect by class and level (2.4.3: and its rating).
    public float spellCritFromIntellect() const
    {
        // Intellect per percent at level 60 (14.77 + 60 × 0.65 = 53.77 a paladin's, 59.5 a mage's, 59.2 a priest's,
        // 59.5 a shaman's, 60.6 a warlock's, 60.0 a druid's) is Blizzard's (Tseric, docs/FORMULAS.md "Spell crit
        // from intellect"); the base and the slope by level are CMaNGOS's fit.
        static immutable float[3][12] table = [[0, 0, 10], [0, 0, 10], [3.70f, 14.77f, 0.65f], [0, 0, 10],
            [0, 0, 10], [2.97f, 10.03f, 0.82f], [0, 0, 10], [3.54f, 11.51f, 0.80f], [3.70f, 14.673f, 0.7471f],
            [3.18f, 11.30f, 0.82f], [0, 0, 10], [3.33f, 12.41f, 0.79f]];
        const row = table[data.classId < table.length ? data.classId : 0];
        const intellect = values.get!UNIT_FIELD_STAT0(Stat.intellect);
        // 2.4.3: the client's tables, the class's base and intellect times the ratio (CMaNGOS-tbc
        // `GetSpellCritFromIntellect`)
        static if (isTbc)
        {
            import dmangos.world.data.clientdata : GameTables;
            const tables = &gameTables;
            const classId = data.classId;
            if (tables.loaded && classId >= 1 && classId <= tables.spellCritBase.length)
                return (tables.spellCritBase[classId - 1]
                    + intellect * GameTables.of(tables.spellCrit, classId, data.level)) * 100
                    + ratingBonus(CombatRating.critSpell);
        }
        return row[0] + intellect / (row[1] + row[2] * data.level);
    }

    /// The skill fields: id and step, value and maximum, bonus.
    void setSkills(const(KnownSkill)[] known)
    {
        foreach (position, skill; known)
        {
            if (position == maxPlayerSkills)
                break;
            values.set!PLAYER_SKILL_INFO_1_1(3 * position, skill.skill | uint(skill.step) << 16);
            values.set!PLAYER_SKILL_INFO_1_1(3 * position + 1, skill.value | uint(skill.max) << 16);
        }
    }

    /// The quests this player has handed in: those loaded, and those since (`questStatus`), in order.
    public uint[] questsRewarded() const
    {
        import std.algorithm.sorting : sort;

        bool[uint] rewarded = data.rewardedQuests.dup;
        foreach (ref q; questStatus.byValue)
            if (q.rewarded)
                rewarded[q.quest] = true;
        auto ids = rewarded.keys;
        ids.sort();
        return ids;
    }

    /// The talent points this player has earned at `level`: its level's, and a Death Knight's from its quests.
    public uint talentPointsEarned(uint level, const WorldData world) const
    {
        uint fromQuests;
        static if (isWotlk)
            if (data.classId == deathKnight)
                foreach (id; questsRewarded())
                    if (const quest = world.quests.quest(id))
                        fromQuests += quest.rewTalents;
        return talentPointsForLevel(level, data.classId, fromQuests);
    }

    /// The spellbook, unspent talent points, free professions and proficiencies.
    void setSpells(const ref KnownAbilities abilities, const WorldData world, const ClientData client)
    {
        uint[uint] talentRanks; // talent id -> highest rank known, 1-based
        foreach (id; abilities.spellbook)
        {
            const info = world.spells.spell(id);
            if (info is null)
                continue;
            spells ~= id;
            if (const position = client.talentSpellPos(id))
                if (position.rank + 1 > talentRanks.get(position.talentId, 0))
                    talentRanks[position.talentId] = position.rank + 1;
            // The proficiency effect, which applies when the passive spell is cast at login
            if (info.hasEffect(SpellEffect.proficiency))
            {
                if (info.equippedItemClass == ItemClass.weapon)
                    proficiency[0] |= info.equippedItemSubClassMask;
                else if (info.equippedItemClass == ItemClass.armor)
                    proficiency[1] |= info.equippedItemSubClassMask;
            }
            if (info.hasEffect(SpellEffect.dualWield)) // the dual wield effect
                dualWield = true;
            if (info.hasEffect(SpellEffect.titanGrip)) // 3.3.5a's Titan's Grip
                titanGrip = true;
        }

        // Free talent points: those the level earned less those spent.
        const spent = talentRanks.byValue.sum;
        const earned = talentPointsEarned(data.level, world);
        values.set!PLAYER_CHARACTER_POINTS1(earned > spent ? earned - spent : 0);
        values.set!PLAYER_CHARACTER_POINTS2(abilities.freePrimaryProfessions);
    }
}

/**
 * The talent points a character of `level` has earned: one per level from 10 on. 3.3.5a's Death Knight (`classId`):
 * one per level from 56 on, and those its quests gave (`questTalents`) (patch 3.0.2; TrinityCore 3.3.5
 * `Player::InitTalentForLevel`).
 */
package uint talentPointsForLevel(uint level, ubyte classId = 0, uint questTalents = 0) pure nothrow @nogc @safe
{
    import dmangos.world.core.defines : deathKnight, deathKnightLevel;

    if (rules.deathKnights && classId == deathKnight)
        return (level > deathKnightLevel ? level - deathKnightLevel : 0) + questTalents;
    return level < 10 ? 0 : level - 9;
}

unittest
{
    assert(talentPointsForLevel(55) == 46 && talentPointsForLevel(9) == 0);
    static if (isWotlk)
        assert(talentPointsForLevel(58, 6, 10) == 13 && talentPointsForLevel(55, 6) == 0);
}

unittest
{
    assert(parseNumbers("1 -1 4294967295", 4) == [1, -1, -1, 0]);
    assert(parseNumbers("", 2) == [0, 0] && parseNumbers("x 5", 2) == [0, 5]);
    assert(packActionButton(6603, 0) == 6603 && packActionButton(117, 0x80) == 0x8000_0075);
}

unittest
{
    import std.algorithm.searching : canFind;
    import dmangos.world.tests.testdata;

    auto client = testClientData();
    auto world = testWorldData(client);
    world.items.edit(itemSword).details.delay = 2300;
    world.items.edit(itemSword).details.damage[0].min = 2;
    world.items.edit(itemSword).details.damage[0].max = 5;
    world.xpForNextLevel = [0, 400];

    CharacterData c;
    c.guid = 7;
    c.name = "Tester";
    c.race = raceHuman;
    c.classId = classWarrior;
    c.level = 1;
    c.xp = 50;
    c.money = 1234;
    c.playerBytes = 0x01020304;
    c.position = Position(-8949.95f, -132.493f, 83.5312f, 0);
    c.health = 999; // more than the maximum: clamped
    c.power[Power.rage] = 2000;
    c.exploredZones = "1 2 3";
    c.watchedFaction = uint.max;
    c.items = [
        ItemRecord(0, 15, 100, itemSword, 0, 0, 1, 0, "0 0 0 0 0", 0, "", 0, 20),
        ItemRecord(0, 23, 101, itemJerky, 0, 0, 5, 0, "", 0, "", 0, 0),
        ItemRecord(0, 19, 102, itemQuiver, 0, 0, 1, 0, "", 0, "", 0, 0),
        ItemRecord(102, 0, 103, itemArrow, 0, 0, 200, 0, "", 0, "", 0, 0),
        ItemRecord(102, 9, 104, itemArrow, 0, 0, 1, 0, "", 0, "", 0, 0), // the quiver has 6 slots
        ItemRecord(0, 24, 105, 999999, 0, 0, 1, 0, "", 0, "", 0, 0),      // no template
        ItemRecord(0, 15, 106, itemShirt, 0, 0, 1, 0, "", 0, "", 0, 0),   // slot taken
    ];
    c.skills = [NewSkill(skillSwords, 1, 5), NewSkill(12345, 1, 1)];
    c.spells = [NewSpell(spellOneHandedSwords, true, false), NewSpell(spellFireball, false, false)];
    // 6603 is not a test spell.
    c.actions = [CreateAction(0, 6603, 0), CreateAction(1, spellOneHandedSwords, 0), CreateAction(200, 1, 0)];

    import dmangos.world.character.playercreate : CharacterBuilder, CreationSettings;

    KnownAbilities abilities;
    assert(new CharacterBuilder(world, client, CreationSettings.init, () => 1u).loadAbilities(c.race, c.classId,
        c.level, AccountLevel.player, c.skills, c.spells, abilities));
    auto p = new PlayerState(c, abilities, world, client, testItemGuids());
    assert(p.guid == 7);
    const loaded = p.inventory.all();
    assert(loaded.length == 4, "the unknown, overflowing and doubled-up items are not loaded");

    // The player's slots and the quiver's contents point at the item objects.
    assert(p.values.get!PLAYER_FIELD_INV_SLOT_HEAD(15) == makeGuid(HighGuid.item, 100));
    assert(p.values.get!PLAYER_FIELD_INV_SLOT_HEAD(19) == makeGuid(HighGuid.item, 102));
    assert(p.values.get!PLAYER_FIELD_PACK_SLOT_1 == makeGuid(HighGuid.item, 101));
    const quiver = p.inventory[inventorySlotBag0, 19];
    assert(quiver.values.type == TypeId.container && quiver.values[CONTAINER_FIELD_NUM_SLOTS] == 6);
    assert(quiver.values.get!CONTAINER_FIELD_SLOT_1 == makeGuid(HighGuid.item, 103));
    const arrows = p.inventory[19, 0];
    assert(arrows.values.get!ITEM_FIELD_CONTAINED == makeGuid(HighGuid.item, 102));
    assert(arrows.values.get!ITEM_FIELD_OWNER == p.guid && arrows.count == 200);
    const sword = p.equipped(15);
    assert(sword.values[OBJECT_FIELD_TYPE] == (TypeMask.object | TypeMask.item));
    assert(sword.durability == 20 && sword.maxDurability == 20);

    // The sword is visible in the main hand.
    assert(p.values[visibleItemEntry + 15 * visibleItemStride] == itemSword);

    // Unit fields.
    assert(p.values[UNIT_FIELD_BYTES_0] == (raceHuman | classWarrior << 8 | 0 << 16 | Power.rage << 24));
    assert(p.values[UNIT_FIELD_MAXHEALTH] == 20 + 20 + 2 * 10 && p.values[UNIT_FIELD_HEALTH] == 60);
    assert(p.values[UNIT_FIELD_POWER1 + Power.rage] == 1000);
    assert(p.values[UNIT_FIELD_BASEATTACKTIME] == 2300);
    assert(p.values.get!UNIT_FIELD_MAXDAMAGE > 5);
    assert(p.values.get!OBJECT_FIELD_SCALE_X == 1, "no display info: scale 1");
    assert(p.values[UNIT_FIELD_STAT0] == 23 && p.values[UNIT_FIELD_STAT0 + 2] == 22, "stats are integers");

    // Player fields.
    assert(p.values[PLAYER_BYTES] == 0x01020304 && p.values.getByte!PLAYER_BYTES_2(3) == 2);
    assert(p.values[PLAYER_XP] == 50 && p.values[PLAYER_NEXT_LEVEL_XP] == 400);
    assert(p.values[PLAYER_FIELD_COINAGE] == 1234);
    assert(p.values[PLAYER_EXPLORED_ZONES_1 + 2] == 3);
    assert(p.values[PLAYER_FIELD_WATCHED_FACTION_INDEX] == uint.max);
    assert(p.values[PLAYER_CHARACTER_POINTS1] == 0 && p.values[PLAYER_CHARACTER_POINTS2] == 2);

    // Skills: the saved one first, then those the default spells teach; the unknown one is skipped.
    assert(p.values[PLAYER_SKILL_INFO_1_1] == skillSwords && p.values[PLAYER_SKILL_INFO_1_1 + 1] == (1 | 5 << 16));
    foreach (i; 0 .. maxPlayerSkills)
        assert((p.values[PLAYER_SKILL_INFO_1_1 + 3 * i] & 0xFFFF) != 12345);

    // The spellbook has the saved active spells and the re-learned default ones; invalid action buttons
    // are dropped.
    assert(p.spells.canFind(spellOneHandedSwords) && p.spells.canFind(spellLanguageCommon)
        && !p.spells.canFind(spellFireball));
    assert(p.actionButtons[0] == 0 && p.actionButtons[1] == spellOneHandedSwords);

    // The create packet: four items, then the player.
    const update = p.createForSelf(1000);
    assert(update.blockCount == 5);

    // Changes after loading are sent as a values block.
    UpdateData changes;
    assert(!p.addChanges(changes, Viewer.self));
    p.setStandState(1);
    p.values.set!PLAYER_FIELD_COINAGE(1);
    assert(p.addChanges(changes, Viewer.self) && p.addChanges(changes, Viewer.stranger) && changes.blockCount == 2);
    p.clearChanges();
    p.values.set!PLAYER_FIELD_COINAGE(2);
    assert(p.addChanges(changes, Viewer.self) && !p.addChanges(changes, Viewer.stranger), "money is private");

    // Others see health in percent, and no items.
    p.values.setHealth(31);
    assert(p.strangerValue(UNIT_FIELD_HEALTH, 31) == 52 && p.strangerValue(UNIT_FIELD_MAXHEALTH, 60) == 100);
    assert(p.createForOthers(1000, false).blockCount == 1 && p.groupView(Viewer.groupMate).blockCount == 1);

    // Flags and the chat tag.
    p.setFlag(PlayerFlags.afk, on: true);
    assert(p.hasFlag(PlayerFlags.afk) && p.chatTag == ChatTag.CHAT_TAG_AFK);
    p.gmTagOn = true;
    assert(p.chatTag == ChatTag.CHAT_TAG_GM && p.powerType == Power.rage);

    // Saving adds the time played.
    p.movement.position = Position(1, 2, 3, 4);
    const saved = p.progress(60);
    assert(saved.position == Position(1, 2, 3, 4) && saved.totalTime == 60 && saved.health == 31);
    // A new level 40 seconds in: its time starts there; the total goes on.
    p.restartLevelTime(40);
    assert(p.progress(60).levelTime == 20 && p.progress(60).totalTime == 60);
    assert(saved.equipmentCache.split.length == 2 * (equipmentSlotEnd + 1));
    assert(saved.equipmentCache.split[2 * equipmentSlotMainhand] == "25" && saved.equipmentCache.split[$ - 2] == "2101",
        "the sword, and the quiver in the first bag slot");
}

// The five-second rule: mana spent stops spirit's regeneration for five seconds, but for what Meditation keeps.
unittest
{
    import dmangos.world.tests.testclient;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto rexxar = loggedIn(context, db, 7, "Rexxar", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.player,
        raceOrc); // a hunter: mana
    auto me = cast(PlayerState) rexxar.session.state;
    const full = me.manaRegenPerSecond();
    assert(full > 0);
    me.manaSpent();
    assert(me.manaRegenPerSecond() == 0, "casting: none from spirit");
    me.regenerate(2000, 1, 1, 1, 1);
    assert(me.spiritPaused == 3000 && me.manaRegenPerSecond() == 0);
    me.regenerate(3000, 1, 1, 1, 1);
    assert(me.spiritPaused == 0 && me.manaRegenPerSecond() == full, "five seconds on: all of it again");
}
