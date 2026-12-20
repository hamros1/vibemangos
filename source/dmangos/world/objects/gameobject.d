/**
 * Game objects: `gameobject_template` entries, `gameobject` spawns, and the
 * `GameObject` built from them, with its loot state:
 * a door or button used opens and closes again after its time; a goober is in
 * use for its time; a chest opened holds its loot until emptied (or 5 minutes);
 * a consumable chest or goober, and a generic object used, goes once done and
 * comes back after its spawn's respawn time. What using them does is
 * `dmangos.world.objects.gameobjecthandlers`. Boats and zeppelins
 * (`GAMEOBJECT_TYPE_MO_TRANSPORT`) are not spawns: `dmangos.world.objects.transports` sails them.
 */
module dmangos.world.objects.gameobject;

import dmangos.world.core.map : Map;

import std.math : cos, sin;

import dmangos.bytes : ByteReader, ByteWriter;
import dmangos.clientversion : isWotlk;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.objects.elevators : ElevatorMotion, ElevatorPath;
import dmangos.world.character.loot : Loot;
import dmangos.world.core.map : MapObject, Moving, PerViewer;
import dmangos.world.creatures.motion : MotionWorld;
import dmangos.world.cluster.replication : Replicable;
import dmangos.world.objects.movement : Position;
import dmangos.world.objects;
import dmangos.protocol.updatefields;
import dmangos.world.character.loot : LootItem;

/// Game object types the server treats specially.
enum GameObjectType : uint
{
    door = 0,
    button = 1,
    questGiver = 2,
    chest = 3,          /// herbs and veins too
    binder = 4,
    generic = 5,
    trap = 6,
    chair = 7,
    spellFocus = 8,
    text = 9,
    goober = 10,
    transport = 11,     /// elevators and other continuously animated platforms
    camera = 13,
    moTransport = 15,   /// ships and zeppelins
    fishingNode = 17,   /// the bobber
    summoningRitual = 18, /// a ritual's portal (`dmangos.world.objects.rituals`)
    mailbox = 19,
    spellCaster = 22,   /// casts its spell on whoever uses it (a mage's portal, a Lightwell): data 0 the spell,
                        /// 1 its charges (0: unlimited), 2 for its owner's party only
    meetingStone = 23,  /// data 0, 1: the levels it serves; data 2: the area it queues for
    flagStand = 24,     /// a battleground's flag at its base
    fishingHole = 25,   /// a school of fish: a catch near it comes from it
    flagDrop = 26,      /// a battleground's flag on the ground
    auraGenerator = 30, /// a spell aura sustained around the object
    barberChair = 32,   /// 3.3.5a's: sitting in it opens the barber shop; data0 its height, data1 its slots
    destructibleBuilding = 33, /// 3.3.5a's: a siege's wall, tower or gate (`dmangos.world.objects.buildings`)
    guildBank = 34,     /// 2.4.3's guild vault
}

/// The loot state of a game object: where it is in being used and coming back.
enum GoLootState : ubyte
{
    notReady,
    ready,              /// as spawned
    activated,          /// in use: open, looted from
    justDeactivated,    /// done: back to ready, or gone
}

/// A `gameobject_template` row.
struct GameObjectTemplate
{
    uint entry;
    uint type;
    uint displayId;
    string name;
    uint faction;
    uint flags;
    float size = 1;
    int[24] data;           /// by type: read through its view (`trap`), not by index
    uint extraFlags;
    string iconName;        /// `IconName`: the cursor over it (migration 20)
    string castBarCaption;  /// 2.4.3's `castBarCaption`: its cast bar's text (migration 20)

    /// A trap's data (`GAMEOBJECT_TYPE_TRAP`).
    @property TrapData trap() const pure nothrow @nogc @safe
    {
        return TrapData.of(data);
    }

    /// A chest's data (`GAMEOBJECT_TYPE_CHEST`).
    @property ChestData chest() const pure nothrow @nogc @safe
    {
        return ChestData.of(data);
    }

    /// A door's data (`GAMEOBJECT_TYPE_DOOR`).
    @property DoorData door() const pure nothrow @nogc @safe
    {
        return DoorData.of(data);
    }

    /// A button's data (`GAMEOBJECT_TYPE_BUTTON`).
    @property ButtonData button() const pure nothrow @nogc @safe
    {
        return ButtonData.of(data);
    }

    /// A quest giver's data (`GAMEOBJECT_TYPE_QUESTGIVER`).
    @property QuestGiverData questGiver() const pure nothrow @nogc @safe
    {
        return QuestGiverData.of(data);
    }

    /// A chair's data (`GAMEOBJECT_TYPE_CHAIR`).
    @property ChairData chair() const pure nothrow @nogc @safe
    {
        return ChairData.of(data);
    }

    /// A spell focus's data (`GAMEOBJECT_TYPE_SPELL_FOCUS`).
    @property SpellFocusData spellFocus() const pure nothrow @nogc @safe
    {
        return SpellFocusData.of(data);
    }

    /// A goober's data (`GAMEOBJECT_TYPE_GOOBER`).
    @property GooberData goober() const pure nothrow @nogc @safe
    {
        return GooberData.of(data);
    }

    /// An elevator's data (`GAMEOBJECT_TYPE_TRANSPORT`).
    @property TransportData transport() const pure nothrow @nogc @safe
    {
        return TransportData.of(data);
    }

    /// A camera's data (`GAMEOBJECT_TYPE_CAMERA`).
    @property CameraData camera() const pure nothrow @nogc @safe
    {
        return CameraData.of(data);
    }

    /// A ship's or zeppelin's data (`GAMEOBJECT_TYPE_MO_TRANSPORT`).
    @property ShipData moTransport() const pure nothrow @nogc @safe
    {
        return ShipData.of(data);
    }

    /// A spellcaster's data (`GAMEOBJECT_TYPE_SPELLCASTER`: a mage's portal, a Lightwell).
    @property SpellCasterData spellCaster() const pure nothrow @nogc @safe
    {
        return SpellCasterData.of(data);
    }

    /// A meeting stone's data (`GAMEOBJECT_TYPE_MEETINGSTONE`).
    @property MeetingStoneData meetingStone() const pure nothrow @nogc @safe
    {
        return MeetingStoneData.of(data);
    }

    /// A fishing pool's data (`GAMEOBJECT_TYPE_FISHINGHOLE`).
    @property FishingHoleData fishingHole() const pure nothrow @nogc @safe
    {
        return FishingHoleData.of(data);
    }
}

/// `gameobject_template.data0..9` of a chest (`GAMEOBJECT_TYPE_CHEST`: a chest, an ore vein, a herb), by name.
struct ChestData
{
    uint lock;          /// data0: `lockId`
    uint loot;          /// data1: `gameobject_loot_template` entry
    int restock;        /// data2: seconds
    bool consumable;    /// data3: goes once looted
    int minRestock;     /// data4: the least gatherings before it may be exhausted (a vein's, a herb's)
    int maxRestock;     /// data5: the most
    uint lootedEvent;   /// data6
    uint linkedTrap;    /// data7: the trap sprung as it opens
    uint quest;         /// data8
    uint level;         /// data9

    /// From the template's data.
    static ChestData of(const(int)[] data) pure nothrow @nogc @safe
    {
        return ChestData(cast(uint) data[0], cast(uint) data[1], data[2], data[3] != 0, data[4], data[5],
            cast(uint) data[6], cast(uint) data[7], cast(uint) data[8], cast(uint) data[9]);
    }
}

/// `gameobject_template.data0..12` of a trap (`GAMEOBJECT_TYPE_TRAP`), by name (design audit B7).
struct TrapData
{
    uint lock;          /// data0: `lockId` (12: a hunter's trap)
    uint level;         /// data1
    int diameter;       /// data2: its reach across (the hunters' traps: as a radius)
    uint spell;         /// data3: cast at who springs it
    int charges;        /// data4: 0 never used up
    int cooldown;       /// data5: seconds (0: `trapDefaultCooldown`)
    int autoClose;      /// data6: in `autoCloseSecond`s
    int startDelay;     /// data7
    bool serverOnly;    /// data8
    bool stealthed;     /// data9: seen only by who detects it
    bool large;         /// data10
    bool invisible;     /// data11: `stealthAffected`, seen only with invisibility detection

    /// From the template's data.
    static TrapData of(const(int)[] data) pure nothrow @nogc @safe
    {
        return TrapData(cast(uint) data[0], cast(uint) data[1], data[2], cast(uint) data[3], data[4], data[5], data[6],
            data[7], data[8] != 0, data[9] != 0, data[10] != 0, data[11] != 0);
    }
}

/// A second in a template's time until it closes: a fixed-point number of seconds, since 3.0.3 milliseconds.
enum int autoCloseSecond = isWotlk ? 1000 : 0x10000;

// The other types' data by name, as far as the server reads them: the members of CMaNGOS's `GameObjectInfo` union, in
// order (mangos-classic `GameObject.h`; design audit B7).

/// `gameobject_template.data0..2` of a door (`GAMEOBJECT_TYPE_DOOR`).
struct DoorData
{
    bool startOpen;     /// data0
    uint lock;          /// data1: `lockId`
    uint autoClose;     /// data2: in `autoCloseSecond`s

    /// From the template's data.
    static DoorData of(const(int)[] data) pure nothrow @nogc @safe
    {
        return DoorData(data[0] != 0, cast(uint) data[1], cast(uint) data[2]);
    }
}

/// `gameobject_template.data0..3` of a button (`GAMEOBJECT_TYPE_BUTTON`): a lever.
struct ButtonData
{
    bool startOpen;     /// data0
    uint lock;          /// data1: `lockId`
    uint autoClose;     /// data2: in `autoCloseSecond`s
    uint linkedTrap;    /// data3: the trap sprung as it is used

    /// From the template's data.
    static ButtonData of(const(int)[] data) pure nothrow @nogc @safe
    {
        return ButtonData(data[0] != 0, cast(uint) data[1], cast(uint) data[2], cast(uint) data[3]);
    }
}

/// `gameobject_template.data0..3` of a quest giver (`GAMEOBJECT_TYPE_QUESTGIVER`).
struct QuestGiverData
{
    uint lock;          /// data0: `lockId`
    uint questList;     /// data1
    uint pageMaterial;  /// data2
    uint gossip;        /// data3: `gossipID`, its own gossip menu

    /// From the template's data.
    static QuestGiverData of(const(int)[] data) pure nothrow @nogc @safe
    {
        return QuestGiverData(cast(uint) data[0], cast(uint) data[1], cast(uint) data[2], cast(uint) data[3]);
    }
}

/// `gameobject_template.data0..1` of a chair (`GAMEOBJECT_TYPE_CHAIR`).
struct ChairData
{
    uint slots;         /// data0: places side by side (0: one)
    uint height;        /// data1: added to the low chair's stand state

    /// From the template's data.
    static ChairData of(const(int)[] data) pure nothrow @nogc @safe
    {
        return ChairData(cast(uint) data[0], cast(uint) data[1]);
    }
}

/// `gameobject_template.data0..2` of a spell focus (`GAMEOBJECT_TYPE_SPELL_FOCUS`): an anvil, a forge, a fire.
struct SpellFocusData
{
    uint focus;         /// data0: `focusId`, what a spell's `RequiresSpellFocus` names
    uint distance;      /// data1: `dist`, its reach
    uint linkedTrap;    /// data2

    /// From the template's data.
    static SpellFocusData of(const(int)[] data) pure nothrow @nogc @safe
    {
        return SpellFocusData(cast(uint) data[0], cast(uint) data[1], cast(uint) data[2]);
    }
}

/// `gameobject_template.data0..12` of a goober (`GAMEOBJECT_TYPE_GOOBER`): a thing used once or now and then.
struct GooberData
{
    uint lock;          /// data0: `lockId`
    int quest;          /// data1: `questId`, the quest it is used for
    uint event;         /// data2: `eventId`
    uint autoClose;     /// data3: in `autoCloseSecond`s
    uint customAnim;    /// data4
    bool consumable;    /// data5: goes once used
    int cooldown;       /// data6
    uint page;          /// data7: `pageId`, a page of text it shows
    uint language;      /// data8
    uint pageMaterial;  /// data9
    uint spell;         /// data10: `spellId`, cast on its user
    bool noDamageImmune; /// data11
    uint linkedTrap;    /// data12

    /// From the template's data.
    static GooberData of(const(int)[] data) pure nothrow @nogc @safe
    {
        return GooberData(cast(uint) data[0], data[1], cast(uint) data[2], cast(uint) data[3], cast(uint) data[4],
            data[5] != 0, data[6], cast(uint) data[7], cast(uint) data[8], cast(uint) data[9], cast(uint) data[10],
            data[11] != 0, cast(uint) data[12]);
    }
}

/// `gameobject_template.data0..2` of an elevator (`GAMEOBJECT_TYPE_TRANSPORT`).
struct TransportData
{
    uint pause;         /// data0: shown as its level (`GAMEOBJECT_LEVEL`); one that pauses stays put
    bool startOpen;     /// data1
    uint autoClose;     /// data2: in `autoCloseSecond`s

    /// From the template's data.
    static TransportData of(const(int)[] data) pure nothrow @nogc @safe
    {
        return TransportData(cast(uint) data[0], data[1] != 0, cast(uint) data[2]);
    }
}

/// `gameobject_template.data0..1` of a camera (`GAMEOBJECT_TYPE_CAMERA`).
struct CameraData
{
    uint lock;          /// data0: `lockId`
    uint cinematic;     /// data1: `cinematicId`, played to its user

    /// From the template's data.
    static CameraData of(const(int)[] data) pure nothrow @nogc @safe
    {
        return CameraData(cast(uint) data[0], cast(uint) data[1]);
    }
}

/// `gameobject_template.data0..2` of a ship or zeppelin (`GAMEOBJECT_TYPE_MO_TRANSPORT`).
struct ShipData
{
    uint taxiPath;      /// data0: `taxiPathId`, its route
    uint moveSpeed;     /// data1
    uint accelRate;     /// data2

    /// From the template's data.
    static ShipData of(const(int)[] data) pure nothrow @nogc @safe
    {
        return ShipData(cast(uint) data[0], cast(uint) data[1], cast(uint) data[2]);
    }
}

/// `gameobject_template.data0..2` of a spellcaster (`GAMEOBJECT_TYPE_SPELLCASTER`).
struct SpellCasterData
{
    uint spell;         /// data0: `spellId`, cast on its user
    int charges;        /// data1: uses before it is locked (0: never)
    bool partyOnly;     /// data2: only its owner's group may use it

    /// From the template's data.
    static SpellCasterData of(const(int)[] data) pure nothrow @nogc @safe
    {
        return SpellCasterData(cast(uint) data[0], data[1], data[2] != 0);
    }
}

/// `gameobject_template.data0..2` of a meeting stone (`GAMEOBJECT_TYPE_MEETINGSTONE`).
struct MeetingStoneData
{
    uint minLevel;      /// data0
    uint maxLevel;      /// data1: 0 none
    uint area;          /// data2: `areaID`, the dungeon it gathers for

    /// From the template's data.
    static MeetingStoneData of(const(int)[] data) pure nothrow @nogc @safe
    {
        return MeetingStoneData(cast(uint) data[0], cast(uint) data[1], cast(uint) data[2]);
    }
}

/// `gameobject_template.data0..3` of a fishing pool (`GAMEOBJECT_TYPE_FISHINGHOLE`).
struct FishingHoleData
{
    uint radius;        /// data0: how close the bobber must land
    uint loot;          /// data1: `lootId`
    uint minOpens;      /// data2: `minSuccessOpens`, the least catches before it is fished out
    uint maxOpens;      /// data3: `maxSuccessOpens`, the most

    /// From the template's data.
    static FishingHoleData of(const(int)[] data) pure nothrow @nogc @safe
    {
        return FishingHoleData(cast(uint) data[0], cast(uint) data[1], cast(uint) data[2], cast(uint) data[3]);
    }
}

/// A `gameobject` row: one spawn.
struct GameObjectSpawn
{
    uint guid;
    uint entry;
    uint map;
    float x = 0;
    float y = 0;
    float z = 0;
    float orientation = 0;
    float[4] rotation = 0;
    int respawnSeconds;
    ubyte spawnMask = 1; /// 2.4.3's `spawnMask`: the difficulties it is in (1 normal, 2 heroic)

    /// The static speed, restoration and berserking pickups in Warsong Gulch, Arathi Basin and the Eye of the Storm.
    package(dmangos.world) @property bool battlegroundPowerUp() const
    {
        return (map == 489 || map == 529 || map == 566) && (entry == 179871 || entry == 179904 || entry == 179905);
    }

    /// The world rotation, deriving a quaternion from the facing when the spawn has none.
    package @property float[4] worldRotation() const
    {
        float[4] result = rotation;
        if (result[2] == 0 && result[3] == 0)
        {
            result[2] = sin(orientation / 2);
            result[3] = cos(orientation / 2);
        }
        return result;
    }
}

/// Game object states, flags and dynamic flags.
enum : uint
{
    goStateActive = 0,  // open
    goStateReady = 1,   // closed
    goStateActiveAlternative = 2,
    goFlagInUse = 0x01,
    goFlagLocked = 0x02,
    goDynFlagActivate = 0x01, // usable (for a quest), and it sparkles
    goFlagTransport = 0x08,
    goFlagNoInteract = 0x10,
    goFlagNoDespawn = 0x20,
}

/// State-changing actions of SPELL_EFFECT_ACTIVATE_OBJECT.
package(dmangos.world) enum GameObjectAction : uint
{
    disturb = 5,
    unlock = 6,
    lock = 7,
    open = 8,
    openAndUnlock = 9,
    close = 10,
    destroy = 12,
    rebuild = 13,
    despawn = 15,
    makeInert = 16,
    closeAndLock = 18,
}

/**
 * Seconds a trap whose template gives no cooldown waits before it springs again. No 1.12 source gives it; CMaNGOS
 * waits 4 ("template or 4 seconds", `GameObject::Update`), and so does every trap here (world traps waited 1 until
 * 2026-11-30, from nothing; docs/RULES-AUDIT.md).
 */
enum int trapDefaultCooldown = 4;

/// See the module documentation.
import dmangos.scripting.registry : ScriptHandle, ScriptRuntime;

final class GameObject : Replicable, Moving, PerViewer
{
    immutable ulong guid_;
    const(GameObjectTemplate)* template_;
    const GameObjectSpawn spawn;
    UpdateValues values;
    private ElevatorMotion elevator;
    GoLootState lootState = GoLootState.ready;
    Loot loot;                   /// what it holds while open (a chest)
    int pulseInterval;            /// ms between casts of a summoned area-damage trap
    int restoreTimer;            /// ms until a door or button goes back, a goober is done or a timed trap fires
    uint instanceId;             /// the dungeon instance it is in (0: none): used up there, it stays so
    long trapReadyAt;            /// a trap's cooldown: it springs again from then (Unix time)
    ulong owner;                 /// who made it (a fishing bobber's angler); 0: a spawn
    uint holeCatches;            /// a fishing hole's catches so far, against `holeMaxCatches`
    uint holeMaxCatches;         /// ... chosen between its least and greatest when first fished
    uint trapUses;               /// a trap's springs so far, against its charges
    uint casterUses;             /// a spell caster's (a Lightwell's) uses so far, against its charges
    uint gatherUses;             /// a vein's (or herb's) times emptied so far, against its least and most opens
    uint gatherSkill;            /// the opener's mining skill, used if this loot refills
    int despawnTimer;            /// ms until a chest opened but not emptied goes; 0: none
    private int forcedDespawnMs;
    package(dmangos.world) long carriedExpiry;  /// lifetime read from a region handoff
    bool[ulong] skilledUp;       /// those it gave a skill-up: once until it respawns
    uint ritualSpell;            /// a summoning portal's: the spell that made it (`dmangos.world.objects.rituals`)
    ulong[] ritualUsers;         /// ... those who joined, the caster first
    ulong ritualTarget;          /// ... the player to summon
    uint buildingHealth;         /// a destructible building's hits left (`dmangos.world.objects.buildings`)
    ubyte buildingState;         /// ... its `BuildingState`
    /// Whether it is usable for `viewer`'s quests; null: for nobody.
    bool delegate(ulong viewer) activatesFor;

    ///
    this(const ref GameObjectSpawn spawn, const(GameObjectTemplate)* template_)
    in (template_ !is null && template_.entry == spawn.entry)
    {
        this.spawn = spawn;
        this.template_ = template_;
        guid_ = makeGuid(HighGuid.gameObject, spawn.entry, spawn.guid);
        values = UpdateValues(TypeId.gameObject);
        setFields();
        values.clearChanges();
    }

    /// The guid: high part, entry and spawn guid.
    @property ulong guid() const
    {
        return guid_;
    }

    /// See `MapObject.fields`.
    ref UpdateValues fields()
    {
        return values;
    }

    /// Its type, from the template.
    @property GameObjectType type() const
    {
        return cast(GameObjectType) template_.type;
    }

    package(dmangos.world) @property bool doorOrButton() const
    {
        return type == GameObjectType.door || type == GameObjectType.button;
    }

    /// Its state: `goStateActive` (open) or `goStateReady` (closed).
    @property uint goState() const
    {
        return values.get!GAMEOBJECT_STATE;
    }

    /// The `Lock.dbc` entry opening it needs; 0 for none.
    @property uint lockId() const
    {
        switch (type)
        {
        case GameObjectType.door:
            return template_.door.lock;
        case GameObjectType.button:
            return template_.button.lock;
        case GameObjectType.questGiver:
            return template_.questGiver.lock;
        case GameObjectType.chest:
            return template_.chest.lock;
        case GameObjectType.trap:
            return template_.trap.lock;
        case GameObjectType.goober:
            return template_.goober.lock;
        default:
            return 0;
        }
    }

    /// Its `gameobject_loot_template` id (a chest's).
    @property uint lootId() const
    {
        return type == GameObjectType.chest ? template_.chest.loot
            : type == GameObjectType.fishingHole ? template_.fishingHole.loot : 0;
    }

    /// How long it stays open or in use, in milliseconds.
    @property int autoCloseMs() const
    {
        int raw;
        switch (type)
        {
        case GameObjectType.door:
            raw = template_.door.autoClose;
            break;
        case GameObjectType.button:
            raw = template_.button.autoClose;
            break;
        case GameObjectType.trap:
            raw = template_.trap.autoClose;
            break;
        case GameObjectType.goober:
            raw = template_.goober.autoClose;
            break;
        default:
            return 0;
        }
        static if (isWotlk)
            return raw;
        else
            return cast(int)(cast(long) cast(uint) raw * 1000 / autoCloseSecond);
    }

    /// Whether it goes once used: a consumable chest or goober goes once used.
    @property bool consumable() const
    {
        return (type == GameObjectType.chest && template_.chest.consumable)
            || (type == GameObjectType.goober && template_.goober.consumable);
    }

    /// Open (or closed) for its time, if it is not in use already.
    void useDoorOrButton(Map map, uint restoreMs = 0, bool alternative = false)
    {
        if (lootState != GoLootState.ready)
            return;
        switchDoorOrButton(activate: true, alternative);
        lootState = GoLootState.activated;
        restoreTimer = restoreMs ? restoreMs : autoCloseMs;
        map.flushGameObject(this);
    }

    /// A door a script opens or closes for good: no timer brings it back.
    void setDoorOpen(bool open)
    {
        values.set!GAMEOBJECT_STATE(open ? goStateActive : goStateReady);
    }

    /// Opened (or closed) for `restoreMs`, unless it is so already.
    void useOpenable(Map map, bool open, uint restoreMs)
    {
        if (goState == (open ? goStateActive : goStateReady))
            return;
        useDoorOrButton(map, restoreMs);
    }

    package(dmangos.world) bool canScriptToggleOpenable(bool open) const
    {
        return doorOrButton && lootState == GoLootState.ready && goState != (open ? goStateActive : goStateReady);
    }

    /// Installs the state of a saved timed toggle on an outdoor door or button.
    package(dmangos.world) void installOpenableState(bool open, int remainingMs)
    {
        const active = remainingMs > 0;
        const flags = values.get!GAMEOBJECT_FLAGS;
        values.set!GAMEOBJECT_FLAGS(active ? flags | goFlagInUse : flags & ~goFlagInUse);
        setDoorOpen(active ? open : !open);
        lootState = active ? GoLootState.activated : GoLootState.ready;
        restoreTimer = active ? remainingMs : 0;
    }

    /// Apply a state-only spell action. No normal use event, trap, or loot is triggered.
    package(dmangos.world) bool applySpellState(Map map, GameObjectAction action)
    {
        switch (action)
        {
        case GameObjectAction.unlock, GameObjectAction.lock:
            setSpellFlag(goFlagLocked, action == GameObjectAction.lock);
            break;
        case GameObjectAction.makeInert:
            setSpellFlag(goFlagNoInteract, active: true);
            break;
        case GameObjectAction.openAndUnlock, GameObjectAction.open:
            if (!doorOrButton)
                return false;
            if (action == GameObjectAction.openAndUnlock)
                setSpellFlag(goFlagLocked, active: false);
            useOpenable(map, open: true, 0);
            break;
        case GameObjectAction.destroy:
            if (!doorOrButton)
                return false;
            useDoorOrButton(map, 0, alternative: true);
            break;
        case GameObjectAction.close, GameObjectAction.rebuild, GameObjectAction.closeAndLock:
            if (!doorOrButton)
                return false;
            if (lootState == GoLootState.activated)
            {
                switchDoorOrButton(activate: false);
                lootState = GoLootState.ready;
                restoreTimer = 0;
            }
            if (action == GameObjectAction.closeAndLock)
                setSpellFlag(goFlagLocked, active: true);
            break;
        default:
            return false;
        }
        map.flushGameObject(this);
        return true;
    }

    private void setSpellFlag(uint flag, bool active)
    {
        const flags = values.get!GAMEOBJECT_FLAGS;
        values.set!GAMEOBJECT_FLAGS(active ? flags | flag : flags & ~flag);
    }

    /// Sets or clears the in-use flag, and the state the other way.
    private void switchDoorOrButton(bool activate, bool alternative = false)
    {
        const flags = values.get!GAMEOBJECT_FLAGS;
        values.set!GAMEOBJECT_FLAGS(activate ? flags | goFlagInUse : flags & ~goFlagInUse);
        const active = alternative ? goStateActiveAlternative : goStateActive;
        values.set!GAMEOBJECT_STATE(goState == goStateReady ? active : goStateReady);
    }

    /// The goober used (`GAMEOBJECT_TYPE_GOOBER` in `Use`): in use and open for its time.
    void activateGoober(Map map)
    {
        values.addFlags!GAMEOBJECT_FLAGS(goFlagInUse);
        lootState = GoLootState.activated;
        values.set!GAMEOBJECT_STATE(goStateActive);
        restoreTimer = autoCloseMs;
        map.flushGameObject(this);
    }

    package(dmangos.world) void forceDespawn(Map map, uint delayMs)
    {
        import std.algorithm.comparison : min;

        if (!delayMs)
            map.gameObjectUsedUp(this);
        else
            forcedDespawnMs = cast(int) min(delayMs, cast(uint) int.max);
    }

    /// See `Moving.tick`: the loot states move on.
    void tick(MotionWorld w, int diff)
    {
        if (elevator.active)
            elevator.advance(stationaryPosition);
        auto map = cast(Map) w;
        if (map is null)
            return;
        if (forcedDespawnMs > 0 && (forcedDespawnMs -= diff) <= 0)
            return forceDespawn(map, 0);
        final switch (lootState)
        {
        case GoLootState.notReady:
            return;
        case GoLootState.ready:
            if (type == GameObjectType.trap && restoreTimer > 0 && (restoreTimer -= diff) <= 0)
            {
                restoreTimer = pulseInterval;
                map.triggerTimedTrap(this);
            }
            return;
        case GoLootState.activated:
            switch (type)
            {
            case GameObjectType.door, GameObjectType.button:
                if (restoreTimer > 0 && (restoreTimer -= diff) <= 0) // its time, or a script's
                {
                    // back as it was
                    switchDoorOrButton(activate: false);
                    lootState = GoLootState.justDeactivated;
                }
                break;
            case GameObjectType.goober:
                if ((restoreTimer -= diff) <= 0)
                {
                    values.removeFlags!GAMEOBJECT_FLAGS(goFlagInUse);
                    lootState = GoLootState.justDeactivated;
                }
                break;
            case GameObjectType.chest:
                if (loot !is null)
                {
                    loot.update();
                    if (despawnTimer && (despawnTimer -= diff) <= 0)
                        lootState = GoLootState.justDeactivated;
                }
                break;
            default:
                break;
            }
            if (lootState == GoLootState.activated)
                return;
            break;
        case GoLootState.justDeactivated:
            break;
        }
        // Just deactivated: ready again; the consumable (and the generic used) go for their respawn time.
        if (type == GameObjectType.goober)
            values.set!GAMEOBJECT_STATE(goStateReady);
        if (type == GameObjectType.chest && behaviour && map.world !is null)
        {
            import dmangos.scripting.api : EntityRef, Looted;

            ulong opener;
            if (loot !is null)
                foreach (who, _; loot.opened)
                    opener = who;
            map.world.objectScripts.raiseObject(this, map, Looted(EntityRef(opener)));
        }
        loot = null;
        despawnTimer = 0;
        lootState = GoLootState.ready;
        map.flushGameObject(this);
        if (consumable || type == GameObjectType.generic)
            map.gameObjectUsedUp(this);
    }

    /**
     * A trap sprung at `now` (Unix time): it springs again after its template's cooldown (`trap.cooldown`, data5),
     * or `trapDefaultCooldown` when the template gives none; true if that was its last charge (`trap.charges`,
     * data4; 0: never used up), unless `spendsCharge` is false (a trap only its script answers, casting nothing).
     * One rule for every trap, whoever owns it (design audit A3).
     */
    bool springTrapCharge(long now, bool spendsCharge = true)
    {
        const trap = template_.trap;
        trapReadyAt = now + (trap.cooldown > 0 ? trap.cooldown : trapDefaultCooldown);
        return spendsCharge && trap.charges > 0 && ++trapUses >= trap.charges;
    }

    /// A trap's activation radius (`trap.diameter` / 2; the hunters' traps, lock 12, use it whole); 0: none.
    @property float trapRadius() const
    {
        if (type != GameObjectType.trap)
            return 0;
        if (instanceId && spawn.battlegroundPowerUp)
            return 3; // battleground pickups have zero diameter and use a three-yard radius
        const trap = template_.trap;
        return trap.lock == 12 ? trap.diameter : trap.diameter / 2.0f;
    }

    /// See `Moving.resting`: nothing pending (a door that stays open waits for nothing either).
    @property bool resting() const
    {
        if (elevator.active)
            return false;
        if (type == GameObjectType.trap && lootState == GoLootState.ready && restoreTimer > 0)
            return false;
        if (lootState == GoLootState.activated)
            return (type == GameObjectType.door || type == GameObjectType.button) && restoreTimer <= 0;
        return lootState == GoLootState.ready || lootState == GoLootState.notReady;
    }

    /// See `PerViewer`: whether some viewer may see a quest's sparkle on it.
    bool personalized() const
    {
        return activatesFor !is null;
    }

    /// ditto
    const(size_t)[] personalSlots() const
    {
        static immutable size_t[1] slots = [GAMEOBJECT_DYN_FLAGS];
        return slots[];
    }

    /// ditto: `GAMEOBJECT_DYN_FLAGS` with `goDynFlagActivate` for one whose quest needs it.
    uint fieldFor(ulong viewer, uint viewerGroup, size_t slot, uint value) const
    {
        if (slot == GAMEOBJECT_DYN_FLAGS && activatesFor !is null && activatesFor(viewer))
            return value | goDynFlagActivate;
        return value;
    }

    /// Where it is in the world, including an elevator's current offset.
    @property Position position() const
    {
        return elevator.active ? elevator.position : stationaryPosition;
    }

    /// The spawn position, which the client uses as its animation origin.
    package(dmangos.world) @property Position stationaryPosition() const
    {
        return Position(spawn.x, spawn.y, spawn.z, spawn.orientation);
    }

    /// The stationary transform from the live fields, which may be newer than the receiving node's spawn row.
    package(dmangos.world) static GameObjectSpawn migrantPlacement(const ref GameObjectSpawn spawn, const(ubyte)[] state)
    {
        auto reader = ByteReader(state);
        const count = reader.read!ushort;
        if (count <= GAMEOBJECT_FACING)
            return spawn;
        const fields = reader.readBytes(count * float.sizeof);
        float value(size_t slot)
        {
            auto field = ByteReader(fields[slot * float.sizeof .. $]);
            return field.read!float;
        }
        GameObjectSpawn placed = spawn;
        placed.x = value(GAMEOBJECT_POS_X);
        placed.y = value(GAMEOBJECT_POS_Y);
        placed.z = value(GAMEOBJECT_POS_Z);
        placed.orientation = value(GAMEOBJECT_FACING);
        foreach (i, ref part; placed.rotation)
            part = value(GAMEOBJECT_ROTATION + i);
        if (placed.rotation == spawn.worldRotation)
            placed.rotation = spawn.rotation;
        return placed;
    }

    package(dmangos.world) void setElevator(ElevatorPath path, uint delegate() clock)
    {
        elevator = ElevatorMotion(path, clock);
        if (elevator.active)
            elevator.advance(stationaryPosition);
    }

    /// Releases an elevator to run on the transport clock and updates its server-side position.
    package(dmangos.world) bool startElevator(Map map)
    {
        if (type != GameObjectType.transport || map.elevatorPath is null || map.elevatorClock is null)
            return false;
        if (elevator.active)
            return true;
        const paused = values.get!GAMEOBJECT_LEVEL;
        values.set!GAMEOBJECT_LEVEL(0);
        auto path = map.elevatorPath(guid, values);
        if (!path.valid)
        {
            values.set!GAMEOBJECT_LEVEL(paused);
            return false;
        }
        values.set!GAMEOBJECT_STATE(goStateReady);
        setElevator(path, map.elevatorClock);
        if (map.findObject(guid) is this)
        {
            map.flushGameObject(this);
            map.wake(guid);
        }
        return true;
    }

    /**
     * 3.3.5a: a ship of one voyage (a paused transport: Strand of the Ancients' two) sails: the client runs it to its
     * pause (`GAMEOBJECT_LEVEL`) and holds it there, and it is where that puts it here too. `since`: the milliseconds
     * since it sailed.
     */
    package(dmangos.world) bool sail(Map map, const ClientData client, uint delegate() since)
    {
        import std.algorithm.comparison : min;

        const pause = values.get!GAMEOBJECT_LEVEL;
        if (type != GameObjectType.transport || elevator.active || !pause)
            return false;
        auto path = ElevatorPath.voyage(client.transportFrames(spawn.entry), spawn.worldRotation);
        if (!path.valid)
            return false;
        values.set!GAMEOBJECT_STATE(goStateActive);
        setElevator(path, () => min(since(), pause));
        elevator.voyage = true;
        map.flushGameObject(this);
        map.wake(guid);
        return true;
    }

    /// The create block for a game object: a position, no movement.
    UpdateData appearance(uint serverTime) const
    {
        UpdateData update;
        const block = motion(serverTime);
        update.addCreate(UpdateType.createObject, guid_, block, values, seenByEveryone);
        return update;
    }

    /// Its fields and pending door, goober or trap state, for its next owner (docs/CLUSTER.md).
    void saveState(ref ByteWriter w, uint now, long expires = 0,
        const LootItem claimed = null, ulong looter = 0) const
    {
        w.put(cast(ushort) values.length);
        foreach (slot; 0 .. values.length)
            w.put(values[slot]);
        // Its script's state (docs/SCRIPTING.md).
        ByteWriter state;
        if (scripts !is null)
            (cast() scripts).save(behaviour, state);
        w.put(cast(uint) state.length);
        w.putBytes(state.data);
        w.put(expires);
        w.put(forcedDespawnMs);
        w.put(now);
        if (type == GameObjectType.chest)
        {
            w.put(cast(ubyte) lootState);
            w.put(despawnTimer);
            w.put(now);
            w.put(gatherUses);
            w.put(gatherSkill);
            w.put(cast(uint) skilledUp.length);
            foreach (guid, _; skilledUp)
                w.put(guid);
            w.put(loot !is null);
            if (loot !is null)
                loot.saveHandoff(w, claimed, looter, withCoinPayout: true);
            return;
        }
        if (type == GameObjectType.door || type == GameObjectType.button
            || type == GameObjectType.goober || type == GameObjectType.trap)
            if (lootState != GoLootState.ready || restoreTimer || trapReadyAt || trapUses)
            {
                w.put(cast(ubyte) lootState);
                w.put(restoreTimer);
                w.put(now);
                w.put(trapReadyAt);
                w.put(trapUses);
            }
    }

    /// The server's scripts, and its own script's state; no handle if it has none.
    ScriptRuntime scripts;
    /// ditto
    ScriptHandle behaviour;

    /// Reads what `saveState` wrote into one made anew from the same spawn.
    void loadState(ref ByteReader r, uint now)
    {
        import std.algorithm.comparison : max;

        const count = r.read!ushort;
        foreach (slot; 0 .. count)
        {
            const value = r.read!uint;
            if (slot < values.length)
                values.setSlot(slot, value);
        }
        values.clearChanges();
        auto state = ByteReader(r.readBytes(r.read!uint));
        if (scripts !is null && state.remaining)
            scripts.load(behaviour, state);
        carriedExpiry = r.read!long;
        forcedDespawnMs = r.read!int;
        const transferMs = cast(int)(now - r.read!uint);
        if (forcedDespawnMs > 0 && transferMs > 0)
            forcedDespawnMs = max(1, forcedDespawnMs - transferMs);
        if (type == GameObjectType.chest)
        {
            const storedLootState = r.read!ubyte;
            if (storedLootState <= GoLootState.max)
                lootState = cast(GoLootState) storedLootState;
            despawnTimer = r.read!int;
            const transit = cast(int)(now - r.read!uint);
            if (despawnTimer > 0 && transit > 0)
                despawnTimer = max(1, despawnTimer - transit);
            gatherUses = r.read!uint;
            gatherSkill = r.read!uint;
            const skilled = r.read!uint;
            r.ensureAvailable(cast(size_t) skilled * ulong.sizeof);
            foreach (_; 0 .. skilled)
                skilledUp[r.read!ulong] = true;
            if (r.read!bool)
                loot = Loot.loadHandoff(guid, r, withCoinPayout: true);
            return;
        }
        // The runtime tail is optional. Older senders and inactive spawns omit it.
        if (!r.remaining)
            return;
        const storedLootState = r.read!ubyte;
        if (storedLootState <= GoLootState.max)
            lootState = cast(GoLootState) storedLootState;
        restoreTimer = r.read!int;
        const transit = cast(int)(now - r.read!uint); // signed delta on the shared wrapping clock
        if (restoreTimer > 0 && transit > 0)
            restoreTimer = max(1, restoreTimer - transit); // 0 is a door that stays open indefinitely
        trapReadyAt = r.read!long;
        trapUses = r.read!uint;
    }

    /// See `Replicable.motion`: a position, and an elevator's path time (the transport clock, as ships have it).
    MovementBlock motion(uint serverTime) const
    {
        MovementBlock block;
        block.flags = UpdateFlags.all | UpdateFlags.hasPosition;
        if (template_.type == GameObjectType.transport)
            block.flags |= UpdateFlags.transport;
        block.position = stationaryPosition;
        // The transport clock its world gave it as it was made (the fleet's, which ships keep too: the client keeps
        // one transport time); none (a test's), the server time.
        block.transportTime = elevator.clock !is null && !elevator.voyage ? elevator.clock() : serverTime;
        return block;
    }

private:
    void setFields()
    {
        alias t = template_;
        values.set!OBJECT_FIELD_GUID(guid_);
        values.set!OBJECT_FIELD_TYPE(TypeMask.object | TypeMask.gameObject);
        values.set!OBJECT_FIELD_ENTRY(t.entry);
        values.set!OBJECT_FIELD_SCALE_X(t.size > 0 ? t.size : 1.0f);
        values.set!GAMEOBJECT_POS_X(spawn.x);
        values.set!GAMEOBJECT_POS_Y(spawn.y);
        values.set!GAMEOBJECT_POS_Z(spawn.z);
        values.set!GAMEOBJECT_FACING(spawn.orientation);
        foreach (i, part; spawn.worldRotation)
            values.set!GAMEOBJECT_ROTATION(i, part);
        values.set!GAMEOBJECT_FACTION(t.faction);
        uint flags = t.flags;
        uint state = goStateReady;
        switch (t.type)
        {
        case GameObjectType.door, GameObjectType.button:
            state = t.door.startOpen ? goStateActive : goStateReady; // a button's is the same place
            break;
        case GameObjectType.transport:
            flags |= goFlagTransport | goFlagNoDespawn;
            values.set!GAMEOBJECT_LEVEL(t.transport.pause);
            state = t.transport.startOpen ? goStateActive : goStateReady;
            break;
        default:
            break;
        }
        values.set!GAMEOBJECT_FLAGS(flags);
        values.set!GAMEOBJECT_DISPLAYID(t.displayId);
        values.set!GAMEOBJECT_STATE(state);
        values.set!GAMEOBJECT_TYPE_ID(t.type);
        // a destructible building's health bar, whole (`dmangos.world.objects.buildings`)
        buildingHealth = t.type == GameObjectType.destructibleBuilding ? t.data[0] + t.data[5] : 0;
        values.set!GAMEOBJECT_ANIMPROGRESS(buildingHealth ? 255u : 100u);
    }
}

unittest
{
    GameObjectTemplate mailbox;
    mailbox.entry = 32349;
    mailbox.type = 19;
    mailbox.displayId = 3851;
    mailbox.name = "Mailbox";
    const spawn = GameObjectSpawn(1001, 32349, 0, -9456, 45, 56, 1.0f);
    auto go = new GameObject(spawn, &mailbox);
    assert(highGuidOf(go.guid) == HighGuid.gameObject && counterOf(go.guid) == 1001);
    assert(go.values[GAMEOBJECT_DISPLAYID] == 3851 && go.values[GAMEOBJECT_STATE] == 1);
    assert(go.values.get!GAMEOBJECT_ROTATION(3) > 0.87f, "cos(0.5): the facing made a rotation");
    assert(go.appearance(0).blockCount == 1);
}

/// An open door keeps its reset deadline when its region changes owners.
unittest
{
    import core.time : msecs;
    import dmangos.grid : cellKeyAt;
    import dmangos.world.core.map : Map, MapSettings;
    import dmangos.world.cluster.migration : Migrant, MigrantKind;

    enum uint sent = 0xFFFF_FF00, received = 0x100; // 512 ms of transit across the clock wrap
    GameObjectTemplate door = {entry: 4, type: GameObjectType.door};
    door.data[2] = autoCloseSecond; // until the door closes
    GameObjectTemplate trap = {entry: 5, type: GameObjectType.trap};
    const doorSpawn = GameObjectSpawn(guid: 19, entry: door.entry, x: 100, y: 100);
    const trapSpawn = GameObjectSpawn(guid: 20, entry: trap.entry, x: 101, y: 100);
    const fusedSpawn = GameObjectSpawn(guid: 21, entry: trap.entry, x: 102, y: 100);
    auto owner = new Map(0, MapSettings.init, () => sent, null);
    auto next = new Map(0, MapSettings.init, () => received, null);
    auto opened = new GameObject(doorSpawn, &door);
    auto sprung = new GameObject(trapSpawn, &trap);
    auto fused = new GameObject(fusedSpawn, &trap);
    fused.restoreTimer = 1000;
    owner.addObject(opened);
    owner.addObject(sprung);
    owner.addObject(fused);
    opened.useDoorOrButton(owner);
    sprung.trapReadyAt = 3910;
    sprung.trapUses = 1;
    assert(opened.goState == goStateActive && opened.restoreTimer == 1000);
    const cell = cellKeyAt(doorSpawn.x, doorSpawn.y);
    const bundle = owner.migrateOut(key => key == cell, 2, (MapObject object) {
        auto go = cast(GameObject) object;
        ByteWriter state;
        go.saveState(state, sent);
        return Migrant(MigrantKind.gameObject, go.spawn.guid, 0, state.release());
    });
    assert(owner.isReplica(opened.guid) && owner.isReplica(sprung.guid));
    next.migrateIn(bundle, (const ref Migrant migrant) {
        auto go = migrant.spawn == doorSpawn.guid ? new GameObject(doorSpawn, &door)
            : new GameObject(migrant.spawn == trapSpawn.guid ? trapSpawn : fusedSpawn, &trap);
        auto state = ByteReader(migrant.state);
        go.loadState(state, received);
        assert(state.empty);
        return cast(MapObject) go;
    });
    auto restored = next.gameObjectAt(opened.guid);
    assert(restored.goState == goStateActive && restored.restoreTimer == 488);
    auto restoredTrap = next.gameObjectAt(sprung.guid);
    assert(restoredTrap.trapReadyAt == 3910 && restoredTrap.trapUses == 1);
    next.update(487.msecs);
    assert(restored.goState == goStateActive && next.timedTrapsFired.length == 0);
    next.update(1.msecs);
    assert(next.timedTrapsFired == [fused.guid]);
    next.update(1000.msecs);
    assert(next.timedTrapsFired == [fused.guid]);
    assert(restored.goState == goStateReady && restored.lootState == GoLootState.ready
        && !(restored.values.get!GAMEOBJECT_FLAGS & goFlagInUse));
    assert(next.objectCount == 3 && !next.isReplica(restored.guid));
}
