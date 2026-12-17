/**
 * Objects as the client sees them: guids, update field values, and the
 * `SMSG_UPDATE_OBJECT` blocks that create and change them.
 *
 * A create block is:
 * $(OL
 *   $(LI the update type and the object's packed guid and type id;)
 *   $(LI the movement part, whose layout the update flags select;)
 *   $(LI the values: a bit mask over all of the type's fields, then every
 *        field whose bit is set, in order.)
 * )
 * On creation, the mask has a bit for every field that is not zero. A
 * values block later sends only the fields that changed.
 */
module dmangos.world.objects;

import dmangos.bytes : bitsFloat, floatBits;

import dmangos.world.objects.spline : SplineFlags;
import std.algorithm.searching : all, any;

import dmangos.bytes;
import dmangos.world.objects.movement;
import dmangos.world.objects.updatefields;
import dmangos.clientversion : isTbc, isWotlk;

/// The top 16 bits of a guid: what kind of object it is.
enum HighGuid : ushort
{
    player = 0x0000,
    item = 0x4000, /// items and containers alike
    gameObject = 0xF110,
    unit = 0xF130,
    pet = 0xF140,
    /// 3.3.5a: a creature that is a vehicle (`creature_def.vehicle_id`): the client seats a passenger only in a unit
    /// whose guid is this kind's, or a player's (`CGUnit_C::VehiclePassengerOnUpdateTransport`, baaronz/decomp)
    vehicle = 0xF150,
    dynamicObject = 0xF100, /// a spell's spot on the ground (`dmangos.world.objects.dynobject`)
    corpse = 0xF101,        /// low guid: its player's
    /// ships and zeppelins: the high part and the entry (2.4.3: 0x1FC0, CMaNGOS-tbc `HIGHGUID_MO_TRANSPORT`)
    moTransport = isTbc ? 0x1FC0 : 0x8000,
}

/// First counter reserved for unsaved objects.
package(dmangos.world) enum uint temporaryCounterStart = 0x00C0_0000;

/// The full guid of an object with low guid `low`.
ulong makeGuid(HighGuid high, uint low) pure nothrow @nogc @safe
{
    return ulong(high) << 48 | low;
}

/// The guid of a creature or game object: its spawn's database guid (24 bits) and its entry.
ulong makeGuid(HighGuid high, uint entry, uint counter) pure nothrow @nogc @safe
in (counter < 1 << 24, "a creature or game object counter has 24 bits")
{
    return ulong(high) << 48 | ulong(entry) << 24 | counter;
}

/// A pet's guid: `HighGuid.pet`, its pet number (24 bits) and a counter (24 bits).
ulong makePetGuid(uint number, uint counter) pure nothrow @nogc @safe
{
    return ulong(HighGuid.pet) << 48 | ulong(number & 0xFF_FFFF) << 24 | (counter & 0xFF_FFFF);
}

/// A player's guid: not 0, and no high part (a player's is 0; a creature's, an object's, an item's are not).
bool isPlayerGuid(ulong guid) pure nothrow @nogc @safe
{
    return guid != 0 && guid <= uint.max;
}

unittest
{
    assert(isPlayerGuid(7) && !isPlayerGuid(0) && !isPlayerGuid(makeGuid(HighGuid.unit, 1, 1)));
}

/// The kind of object a guid names.
HighGuid highGuidOf(ulong guid) pure nothrow @nogc @safe
{
    return cast(HighGuid)(guid >> 48);
}

/// Whether `guid` names a creature of the world (a unit's, or a vehicle's), not a pet's.
bool isCreatureGuid(ulong guid) pure nothrow @nogc @safe
{
    const high = highGuidOf(guid);
    return high == HighGuid.unit || high == HighGuid.vehicle;
}

/// `guid` as its spawn's data names it: a vehicle's with a unit's high part, anything else's as it is.
ulong spawnGuid(ulong guid) pure nothrow @nogc @safe
{
    return highGuidOf(guid) == HighGuid.vehicle ? (guid & 0xFFFF_FFFF_FFFF) | ulong(HighGuid.unit) << 48 : guid;
}

unittest
{
    const vehicle = makeGuid(HighGuid.vehicle, 27894, 5), unit = makeGuid(HighGuid.unit, 27894, 5);
    assert(isCreatureGuid(vehicle) && isCreatureGuid(unit) && !isCreatureGuid(makePetGuid(1, 1)));
    assert(spawnGuid(vehicle) == unit && spawnGuid(unit) == unit && spawnGuid(7) == 7);
}

/// The spawn's database guid in a creature's or game object's guid.
uint counterOf(ulong guid) pure nothrow @nogc @safe
{
    return cast(uint)(guid & 0xFF_FFFF);
}

/// The low 32 bits of a guid: the database id.
uint lowGuid(ulong guid) pure nothrow @nogc @safe
{
    return cast(uint) guid;
}


/// Which fields a viewer sees: everyone.
enum Visibility seenByEveryone = Visibility.public_ | Visibility.dynamic;
/// ditto: a player looking at itself; it is in its own group, so it sees the group's fields too (its quest
/// log's quest ids are group fields: without them the client's quest log is empty).
enum Visibility seenBySelf = seenByEveryone | Visibility.private_ | Visibility.groupOnly;
/// ditto: a member of the player's group.
enum Visibility seenByGroup = seenByEveryone | Visibility.groupOnly;
/// ditto: the owner of an item, pet or other object, on top of what it otherwise sees.
enum Visibility seenByOwner = Visibility.ownerOnly | Visibility.unk2;

/// Changes the value of slot `slot` for one viewer.
alias ValueAdjuster = uint delegate(size_t slot, uint value) const;

/// What a value written into a field of type `type` must be (see `UpdateValues.set`).
private template accepts(FieldType type, T)
{
    import std.traits : isFloatingPoint, isIntegral, isSomeChar, Unqual;

    static if (type == FieldType.float_)
        enum accepts = is(T : float) && isFloatingPoint!T;
    else static if (type == FieldType.guid)
        enum accepts = is(Unqual!T == ulong);
    else // integers, and bytes and two shorts set whole (or part by part with setByte / setHalf)
        enum accepts = (isIntegral!T || is(T == enum) || is(T == bool)) && !isFloatingPoint!T && !isSomeChar!T;
}

/// The table row of an update field constant.
private enum UpdateField rowOf(UpdateFieldId field) = updateFields[field.row];

/**
 * An object's update fields, with a record of which have changed since
 * `clearChanges`. Setters only mark a field when its value really changes.
 *
 * Fields are set by name, and the name decides the type:
 * ---
 * values.set!UNIT_FIELD_HEALTH(60);           // an integer field
 * values.set!UNIT_FIELD_MINDAMAGE(4.5f);      // a float field
 * values.set!UNIT_FIELD_STAT0(Stat.stamina, 22); // the third of five stats
 * values.set!UNIT_FIELD_STAT0(22.5f);         // does not compile: stats are integers
 * ---
 * An index counts elements: guids for guid fields, slots otherwise. It may run
 * past the named field into the ones that follow (`UNIT_FIELD_STAT0` .. `STAT4`
 * are five fields of one slot), as long as they have the same type; a contract
 * checks that.
 */
struct UpdateValues
{
    private TypeId type_;
    private uint[] slots;
    private uint[] changed; // one bit per slot
    static if (isWotlk)
    {
        import dmangos.world.objects.shownauras;

        private ShownAuras shown;

        /// The auras it shows.
        ref const(ShownAuras) shownAuras() const pure nothrow @nogc @safe return
        {
            return shown;
        }

        /// Slot `i` of those becomes `aura`.
        void showAura(size_t i, ShownAura aura) nothrow @safe
        {
            shown.set(i, aura);
            markType();
        }

        // A change of the auras alone goes the way of the fields' changes: with one that everyone sees.
        private void markType() pure nothrow @nogc @safe
        {
            changed[OBJECT_FIELD_TYPE / 32] |= 1u << (OBJECT_FIELD_TYPE % 32);
        }

        private void addAuraWords(ref SlotValue[] found, bool onlyChanged) const nothrow @safe
        {
            foreach (i; 0 .. shownAuraSlots)
                if (onlyChanged ? shown.slotChanged(i) : shown[i].spell != 0)
                    foreach (k, word; shown[i].words)
                        found ~= SlotValue(cast(ushort)(firstAuraWord + i * wordsPerAura + k), word);
        }
    }

    /// A slot of a replica: a field's, or (3.3.5a) a word of its auras; another is ignored.
    void setReplicaSlot(size_t slot, uint value) nothrow @safe
    {
        if (slot < slots.length)
            writeSlot(slot, value);
        else static if (isWotlk)
        {
            shown.setWord(slot, value);
            markType();
        }
    }

    // Not copied: a copy would share both arrays, so a change through it would reach the slots but not be
    // told to the clients through the original's change bits (or the other way round).
    @disable this(this);

    invariant (changed.length == (slots.length + 31) / 32);

    /// The fields of an object of `type`, all zero.
    this(TypeId type) pure nothrow @safe
    {
        type_ = type;
        const count = typesOf(type).length;
        slots = new uint[count];
        changed = new uint[(count + 31) / 32];
    }

    /// The object type the fields belong to.
    @property TypeId type() const pure nothrow @nogc @safe
    {
        return type_;
    }

    /// Number of slots.
    @property size_t length() const pure nothrow @nogc @safe
    {
        return slots.length;
    }

    /// Number of slots the client knows (3.3.5a: the server keeps some past them, `Visibility.serverOnly`).
    @property size_t clientLength() const pure nothrow @nogc @safe
    {
        final switch (type_)
        {
            static foreach (t; __traits(allMembers, TypeId))
            {
        case __traits(getMember, TypeId, t):
                return clientFieldCount!(__traits(getMember, TypeId, t));
            }
        }
    }

    // -----------------------------------------------------------------------
    // Typed access, by field name
    // -----------------------------------------------------------------------

    /// Sets element `index` of `field` (or the field itself) to `value`; see the struct documentation.
    void set(UpdateFieldId field, T)(size_t index, T value)
    in (slotOf!field(index) + (rowOf!field.type == FieldType.guid ? 1 : 0) < slots.length,
        "past the end of the object's fields")
    in (rowOf!field.part || typeAt(slotOf!field(index)) == rowOf!field.type,
        "the index runs into a field of another type")
    {
        enum row = rowOf!field;
        // A view (3.3.5a's packed fields): its byte or half of the slot.
        static if (row.part)
        {
            static assert(__traits(isIntegral, T), row.name ~ " takes an integer");
            enum uint shift = row.part <= 4 ? (row.part - 1) * 8 : (row.part - 5) * 16;
            enum uint mask = (row.part <= 4 ? 0xFFu : 0xFFFFu) << shift;
            const slot = row.offset;
            writeSlot(slot, (slots[slot] & ~mask) | ((cast(uint) value << shift) & mask));
            return;
        }
        else
        {
        static assert(accepts!(row.type, T), "cannot write a " ~ T.stringof ~ " into " ~ row.name ~ ", a "
            ~ __traits(identifier, typeName!(row.type)) ~ " field");
        const slot = slotOf!field(index);
        static if (row.type == FieldType.float_)
            writeSlot(slot, floatBits(value));
        else static if (row.type == FieldType.guid)
        {
            writeSlot(slot, cast(uint) value);
            writeSlot(slot + 1, cast(uint)(value >> 32));
        }
        else
            writeSlot(slot, cast(uint) value);
        // A unit under a fifth of its health shows it (Execute's target: `dmangos.world.spells.aurastate`), wherever the
        // health was set from (CMaNGOS checks it at each `Unit::Update`).
        static if (field == UNIT_FIELD_HEALTH || field == UNIT_FIELD_MAXHEALTH)
            refreshHealthAuraState();
        }
    }

    /// ditto
    void set(UpdateFieldId field, T)(T value)
    {
        set!field(0, value);
    }

    /// `AURA_STATE_HEALTHLESS_20_PERCENT` as the unit's health has it.
    private void refreshHealthAuraState() pure nothrow @nogc @safe
    {
        import dmangos.world.spells.aurastate : AuraState, healthless20Percent, withAuraState;

        if (type_ != TypeId.unit && type_ != TypeId.player)
            return;
        const low = healthless20Percent(slots[UNIT_FIELD_HEALTH], slots[UNIT_FIELD_MAXHEALTH]);
        writeSlot(UNIT_FIELD_AURASTATE, withAuraState(slots[UNIT_FIELD_AURASTATE], AuraState.healthless20Percent, low));
    }

    /// Element `index` of `field`, as its type: `float`, `ulong` for guids, `uint` otherwise.
    auto get(UpdateFieldId field)(size_t index = 0) const
    in (rowOf!field.part || typeAt(slotOf!field(index)) == rowOf!field.type,
        "the index runs into a field of another type")
    {
        enum row = rowOf!field;
        const slot = slotOf!field(index);
        static if (row.part) // a view: its byte or half
            return (slots[row.offset] >> (row.part <= 4 ? (row.part - 1) * 8 : (row.part - 5) * 16))
                & (row.part <= 4 ? 0xFFu : 0xFFFFu);
        else static if (row.type == FieldType.float_)
            return bitsFloat(slots[slot]);
        else static if (row.type == FieldType.guid)
            return slots[slot] | ulong(slots[slot + 1]) << 32;
        else
            return slots[slot];
    }

    /// Sets byte `offset` (0 = lowest) of a `bytes` field.
    void setByte(UpdateFieldId field)(uint offset, ubyte value, size_t index = 0)
    in (offset < 4)
    {
        static assert(rowOf!field.type == FieldType.bytes, rowOf!field.name ~ " is not a bytes field");
        const slot = slotOf!field(index), shift = offset * 8;
        writeSlot(slot, (slots[slot] & ~(0xFFu << shift)) | (uint(value) << shift));
    }

    /// Byte `offset` of a `bytes` field.
    ubyte getByte(UpdateFieldId field)(uint offset, size_t index = 0) const
    in (offset < 4)
    {
        static assert(rowOf!field.type == FieldType.bytes, rowOf!field.name ~ " is not a bytes field");
        return cast(ubyte)(slots[slotOf!field(index)] >> (offset * 8));
    }

    /// Sets half `offset` (0 = low) of a `twoShort` field, or of a `bytes` field holding a 16-bit value.
    void setHalf(UpdateFieldId field)(uint offset, ushort value, size_t index = 0)
    in (offset < 2)
    {
        static assert(rowOf!field.type == FieldType.twoShort || rowOf!field.type == FieldType.bytes,
            rowOf!field.name ~ " has no halves");
        const slot = slotOf!field(index), shift = offset * 16;
        writeSlot(slot, (slots[slot] & ~(0xFFFFu << shift)) | (uint(value) << shift));
    }

    // -----------------------------------------------------------------------
    // Flags: bits of an integer field, set and cleared by name
    // -----------------------------------------------------------------------

    /// Whether any of `bits` is set in `field` (`values.hasAnyFlag!UNIT_FIELD_FLAGS(UnitFlags.inCombat)`).
    bool hasAnyFlag(UpdateFieldId field)(uint bits, size_t index = 0) const
    {
        static assert(rowOf!field.type == FieldType.int_ || rowOf!field.type == FieldType.bytes,
            rowOf!field.name ~ " holds no flags");
        return (get!field(index) & bits) != 0;
    }

    /// Sets `bits` in `field`, the other bits kept.
    void addFlags(UpdateFieldId field)(uint bits, size_t index = 0)
    {
        static assert(rowOf!field.type == FieldType.int_ || rowOf!field.type == FieldType.bytes,
            rowOf!field.name ~ " holds no flags");
        set!field(index, get!field(index) | bits);
    }

    /// Clears `bits` in `field`, the other bits kept.
    void removeFlags(UpdateFieldId field)(uint bits, size_t index = 0)
    {
        static assert(rowOf!field.type == FieldType.int_ || rowOf!field.type == FieldType.bytes,
            rowOf!field.name ~ " holds no flags");
        set!field(index, get!field(index) & ~bits);
    }

    // -----------------------------------------------------------------------
    // A unit's fields game code reads most, by name (a creature's, a pet's or a player's values)
    // -----------------------------------------------------------------------

    /// What the client receives for a creature's equipment slot.
    version (unittest)
    uint virtualItemId(size_t slot) const
    {
        static if (isWotlk)
            return get!UNIT_VIRTUAL_ITEM_SLOT_ID(slot);
        else
            return get!UNIT_VIRTUAL_ITEM_SLOT_DISPLAY(slot);
    }

    /// The spell shown in this aura slot, or zero when empty.
    uint auraSpell(size_t slot) const
    {
        static if (isWotlk)
            return shown[slot].spell;
        else
            return get!UNIT_FIELD_AURA(slot);
    }

    /// 3.3.5a: a Death Knight's runes' refresh, of every type, in refreshes a second (`PLAYER_RUNE_REGEN_1`).
    static if (isWotlk)
    void setRuneRefreshRate(float perSecond)
    {
        foreach (type; 0 .. 4)
            set!PLAYER_RUNE_REGEN_1(type, perSecond);
    }

    /// ditto, of rune type `type`.
    static if (isWotlk)
    void setRuneRefreshRate(size_t type, float perSecond)
    {
        set!PLAYER_RUNE_REGEN_1(type, perSecond);
    }

    /// Whether a player explored the area of explore flag `flag` (`PLAYER_EXPLORED_ZONES_1`'s bit; false past them).
    bool explored(uint flag) const
    {
        import dmangos.world.core.defines : exploredZonesSize;

        return flag / 32 < exploredZonesSize && (get!PLAYER_EXPLORED_ZONES_1(flag / 32) & (1u << (flag % 32))) != 0;
    }

    /// The model a unit shows.
    @property uint displayId() const
    {
        return get!UNIT_FIELD_DISPLAYID;
    }

    /// ditto: `display`, or its own (`UNIT_FIELD_NATIVEDISPLAYID`) if 0
    void setDisplayId(uint display)
    {
        set!UNIT_FIELD_DISPLAYID(display ? display : get!UNIT_FIELD_NATIVEDISPLAYID);
    }

    /// A unit's armor, what its auras add with it (`UNIT_FIELD_RESISTANCES`' first).
    @property uint armor() const
    {
        return get!UNIT_FIELD_RESISTANCES(0);
    }

    /// ditto
    void setArmor(uint value)
    {
        set!UNIT_FIELD_RESISTANCES(0, value);
    }

    /// Field `at` of a player's arena teams (`dmangos.world.social.arenateam.ArenaTeamInfo`, team after team).
    static if (isWotlk)
        @property uint arenaTeamInfo(size_t at) const
        {
            return get!PLAYER_FIELD_ARENA_TEAM_INFO_1_1(at);
        }

    /// The model of the mount a unit rides; 0 if it rides none.
    @property uint mountDisplayId() const
    {
        return get!UNIT_FIELD_MOUNTDISPLAYID;
    }

    /// ditto
    void setMountDisplayId(uint display)
    {
        set!UNIT_FIELD_MOUNTDISPLAYID(display);
    }

    /// The power a unit uses (`Power`).
    @property ubyte powerType() const
    {
        return getByte!UNIT_FIELD_BYTES_0(3);
    }

    /// The unit's target (`UNIT_FIELD_TARGET`: what it has selected, or attacks); 0 if none.
    @property ulong target() const
    {
        return get!UNIT_FIELD_TARGET;
    }

    static if (isWotlk)
    /// A hunter's pet's free talent points (1.12's and 2.4.3's loyalty byte).
    void setPetTalentPoints(ubyte points)
    {
        setByte!UNIT_FIELD_BYTES_1(1, points);
    }

    /// The unit's attack power, without what auras add.
    @property int attackPower() const
    {
        return get!UNIT_FIELD_ATTACK_POWER;
    }

    /// ditto, with it
    @property int totalAttackPower() const
    {
        const mods = get!UNIT_FIELD_ATTACK_POWER_MODS;
        return get!UNIT_FIELD_ATTACK_POWER + cast(short)(mods & 0xFFFF) + cast(short)(mods >> 16);
    }

    /// The least and the most of the unit's main hand blows, and the seconds between them.
    @property float[2] mainHandBlows() const
    {
        return [get!UNIT_FIELD_MINDAMAGE, get!UNIT_FIELD_MAXDAMAGE];
    }

    /// ditto
    @property float mainHandSeconds() const
    {
        return get!UNIT_FIELD_BASEATTACKTIME(0) / 1000.0f;
    }

    /// The unit's attack power and main hand blows.
    void setMainHand(int power, const float[2] blows)
    {
        set!UNIT_FIELD_ATTACK_POWER(power);
        set!UNIT_FIELD_MINDAMAGE(blows[0]);
        set!UNIT_FIELD_MAXDAMAGE(blows[1]);
    }

    /// `more` on each of the unit's main hand blows (`UNIT_FIELD_MINDAMAGE`, `_MAXDAMAGE`), by its swing's time.
    void addMainHandBlows(float delegate(uint swingMs) more)
    {
        const add = more(get!UNIT_FIELD_BASEATTACKTIME(0));
        set!UNIT_FIELD_MINDAMAGE(get!UNIT_FIELD_MINDAMAGE + add);
        set!UNIT_FIELD_MAXDAMAGE(get!UNIT_FIELD_MAXDAMAGE + add);
    }

    /// The unit's pet out (`UNIT_FIELD_SUMMON`: its own pet, a warlock's demon); 0 if none.
    @property ulong summonGuid() const
    {
        return get!UNIT_FIELD_SUMMON;
    }

    /// The unit's stat `which` (`Stat`: strength 0 .. spirit 4).
    int stat(uint which) const
    {
        return get!UNIT_FIELD_STAT0(which);
    }

    /// The unit's health, and its most.
    @property uint health() const
    {
        return get!UNIT_FIELD_HEALTH;
    }

    /// ditto
    void setHealth(T)(T value)
    {
        set!UNIT_FIELD_HEALTH(value);
    }

    /// The health its class and level give alone (`UNIT_FIELD_BASE_HEALTH`).
    @property uint baseHealth() const
    {
        return get!UNIT_FIELD_BASE_HEALTH;
    }

    /// ditto
    @property uint maxHealth() const
    {
        return get!UNIT_FIELD_MAXHEALTH;
    }

    /// The unit it targets, as the client shows it (`UNIT_FIELD_TARGET`); 0: none.
    void setTarget(ulong guid)
    {
        set!UNIT_FIELD_TARGET(guid);
    }

    /// The main hand's attack time, milliseconds (`UNIT_FIELD_BASEATTACKTIME`).
    @property uint mainHandAttackTime() const
    {
        return get!UNIT_FIELD_BASEATTACKTIME;
    }

    /// ditto
    @property void mainHandAttackTime(uint ms)
    {
        set!UNIT_FIELD_BASEATTACKTIME(0, ms);
    }

    /// ditto
    void setMaxHealth(T)(T value)
    {
        set!UNIT_FIELD_MAXHEALTH(value);
    }

    /// The unit's power of kind `which` (`Power`: mana 0, rage 1, focus 2, energy 3, happiness 4), and its most.
    uint power(size_t which) const
    {
        return get!UNIT_FIELD_POWER1(which);
    }

    /// ditto
    void setPower(T)(size_t which, T value)
    {
        set!UNIT_FIELD_POWER1(which, value);
    }

    /// ditto
    uint maxPower(size_t which) const
    {
        return get!UNIT_FIELD_MAXPOWER1(which);
    }

    /// An item's enchantment `slot`'s charges (`ITEM_FIELD_ENCHANTMENT`, a slot's third field: 1.12's poisons').
    uint enchantmentCharges(size_t slot) const
    {
        return get!ITEM_FIELD_ENCHANTMENT(slot * 3 + 2);
    }

    /// ditto
    void setEnchantmentCharges(size_t slot, uint charges)
    {
        set!ITEM_FIELD_ENCHANTMENT(slot * 3 + 2, charges);
    }

    /// An item's enchantment `slot` emptied: its id, time and charges (its owner's `Enchanting` finishes the rest).
    void clearEnchantment(size_t slot)
    {
        foreach (i; 0 .. 3)
            set!ITEM_FIELD_ENCHANTMENT(slot * 3 + i, 0u);
    }

    /// ditto
    void setMaxPower(T)(size_t which, T value)
    {
        set!UNIT_FIELD_MAXPOWER1(which, value);
    }

    /// What its spells of `school` cost more or less: `flat` points, and the `share` (0.1: a tenth more).
    void setPowerCost(size_t school, int flat, float share)
    {
        set!UNIT_FIELD_POWER_COST_MODIFIER(school, flat);
        set!UNIT_FIELD_POWER_COST_MULTIPLIER(school, share);
    }

    /// The unit's mana (its first power), and its most.
    @property uint mana() const
    {
        return get!UNIT_FIELD_POWER1;
    }

    /// ditto
    void setMana(T)(T value)
    {
        set!UNIT_FIELD_POWER1(value);
    }

    /// ditto
    @property uint maxMana() const
    {
        return get!UNIT_FIELD_MAXPOWER1;
    }

    /// ditto
    void setMaxMana(T)(T value)
    {
        set!UNIT_FIELD_MAXPOWER1(value);
    }

    /// The unit's level.
    @property uint level() const
    {
        return get!UNIT_FIELD_LEVEL;
    }

    /// ditto
    void setLevel(T)(T value)
    {
        set!UNIT_FIELD_LEVEL(value);
    }

    /// Whence a player sees (`PLAYER_FARSIGHT`: an object or unit its camera is at); 0, from itself.
    @property ulong farSight() const
    {
        return get!PLAYER_FARSIGHT;
    }

    /// The unit's faction template (`FactionTemplate.dbc`), which decides who is friend and foe.
    @property uint factionTemplate() const
    {
        return get!UNIT_FIELD_FACTIONTEMPLATE;
    }

    /// ditto
    void setFactionTemplate(T)(T value)
    {
        set!UNIT_FIELD_FACTIONTEMPLATE(value);
    }

    /// The emote it keeps up (`Emotes.dbc`; 0: none).
    @property uint emoteState() const
    {
        return get!UNIT_NPC_EMOTESTATE;
    }

    /// ditto: `emote` from now on
    void setEmoteState(uint emote)
    {
        set!UNIT_NPC_EMOTESTATE(emote);
    }

    /// The NPC's flags (`NpcFlags`: gossip, quest giver, vendor, ...).
    @property uint npcFlags() const
    {
        return get!UNIT_NPC_FLAGS;
    }

    /// The spell the unit channels (0: none), and at whom or what.
    @property uint channelSpell() const
    {
        return get!UNIT_CHANNEL_SPELL;
    }

    /// ditto
    @property ulong channelObject() const
    {
        return get!UNIT_FIELD_CHANNEL_OBJECT;
    }

    /// The unit's flags (`UnitFlags`): see `hasAnyFlag`, `addFlags` and `removeFlags` to change some.
    @property uint unitFlags() const
    {
        return get!UNIT_FIELD_FLAGS;
    }

    /// The unit's flags and faction template both (an engine of war that changes sides); whether either changed.
    bool setSide(uint flags, uint faction)
    {
        if (unitFlags == flags && factionTemplate == faction)
            return false;
        set!UNIT_FIELD_FLAGS(flags);
        setFactionTemplate(faction);
        return true;
    }

    /// The unit's aura states (`UNIT_FIELD_AURASTATE`: `dmangos.world.spells.aurastate`), and to set them.
    @property uint auraStates() const
    {
        return get!UNIT_FIELD_AURASTATE;
    }

    /// ditto
    void setAuraStates(uint states)
    {
        set!UNIT_FIELD_AURASTATE(states);
    }

    static if (isTbc)
    {
        /// The unit's second flags (2.4.3's `UNIT_FIELD_FLAGS_2`: shown at once, not faded in, ...).
        @property uint unitFlags2() const
        {
            return get!UNIT_FIELD_FLAGS_2;
        }

        /// ditto: `flags` set, or cleared.
        void setUnitFlags2(uint flags, bool on)
        {
            if (on)
                addFlags!UNIT_FIELD_FLAGS_2(flags);
            else
                removeFlags!UNIT_FIELD_FLAGS_2(flags);
        }
    }

    /// A game object's flags (`GameObjectFlags`: in use, locked, not to be touched, ...).
    @property uint objectFlags() const
    {
        return get!GAMEOBJECT_FLAGS;
    }

    /// A game object given faction template `faction`; whether it had another.
    bool setObjectFaction(uint faction)
    {
        if (get!GAMEOBJECT_FACTION == faction)
            return false;
        set!GAMEOBJECT_FACTION(faction);
        return true;
    }

    /// The low half of the 3.3.5a player's action bar and aura vision field.
    @property ushort overrideSpellBar() const { return cast(ushort) get!PLAYER_FIELD_BYTES2; }
    void setOverrideSpellBar(ushort id) { setHalf!PLAYER_FIELD_BYTES2(0, id); }

    static if (isWotlk)
    {
        /// Wrath's client skips prediction for powers in this mask (CGUnit_C::DoPowerRegen).
        @property ubyte blockedPowerRegen() const { return getByte!PLAYER_FIELD_BYTES2(2); }
        void setBlockedPowerRegen(ubyte mask) { setByte!PLAYER_FIELD_BYTES2(2, mask); }

        void setPowerRegenModifiers(size_t power, float normal, float interrupted)
        {
            set!UNIT_FIELD_POWER_REGEN_FLAT_MODIFIER(power, normal);
            set!UNIT_FIELD_POWER_REGEN_INTERRUPTED_FLAT_MODIFIER(power, interrupted);
        }
    }

    // -----------------------------------------------------------------------
    // Raw slots, for the wire format and tests
    // -----------------------------------------------------------------------

    /// The raw value of slot `i`.
    uint opIndex(size_t i) const pure nothrow @nogc @safe
    {
        return slots[i];
    }

    /// Whether any field changed since `clearChanges`.
    @property bool hasChanges() const pure nothrow @nogc @safe
    {
        return changed.any!(word => word != 0);
    }

    /// Whether a specific field changed since `clearChanges`.
    bool slotChanged(size_t slot) const pure nothrow @nogc @safe
    {
        return (changed[slot / 32] & (1u << (slot % 32))) != 0;
    }

    /// Forgets the changes, e.g. once they have been sent.
    void clearChanges() pure nothrow @nogc @safe
    {
        changed[] = 0;
        static if (isWotlk)
            shown.clearChanges();
    }

    // What a viewer is told, as a mask of slots (one bit each, 32 a word): the update packet writes those slots'
    // values (`dmangos.protocol.update.writeValues`).

    /// A create block's slots: every non-zero field `seen` lets the viewer see.
    uint[] createMask(Visibility seen) const pure nothrow @safe
    {
        const visibility = visibilityOf(type_);
        auto mask = new uint[changed.length];
        foreach (i, value; slots)
            if (value && (visibility[i] & seen))
                mask[i / 32] |= 1u << (i % 32);
        return mask;
    }

    /// A values block's slots with exactly `which`, changed or not.
    uint[] slotsMask(const(size_t)[] which) const pure nothrow @safe
    in (which.all!(slot => slot < slots.length))
    {
        auto mask = new uint[changed.length];
        foreach (slot; which)
            mask[slot / 32] |= 1u << (slot % 32);
        return mask;
    }

    /// The slots that `seen` covers but `seenByEveryone` does not, and that are not zero.
    size_t[] slotsOnlyFor(Visibility seen) const pure nothrow @safe
    {
        const visibility = visibilityOf(type_);
        size_t[] found;
        foreach (i, value; slots)
            if (value && (visibility[i] & seen) && !(visibility[i] & seenByEveryone))
                found ~= i;
        return found;
    }

    /// Sets a slot by number, whatever its type: for `.debug setvalue`, not for game code.
    void setSlot(size_t slot, uint value) pure nothrow @safe
    in (slot < slots.length)
    {
        writeSlot(slot, value);
    }

    /// The slots everyone may see that are not zero, as (slot, value): a replica's state.
    SlotValue[] publicSlots() const nothrow @safe
    {
        const visibility = visibilityOf(type_);
        SlotValue[] found;
        foreach (i, value; slots)
            if (value && (visibility[i] & seenByEveryone))
                found ~= SlotValue(cast(ushort) i, value);
        static if (isWotlk)
            addAuraWords(found, onlyChanged: false);
        return found;
    }

    /// The slots everyone may see that changed since `clearChanges`, zeros included: a replica's update.
    SlotValue[] changedPublicSlots() const nothrow @safe
    {
        const visibility = visibilityOf(type_);
        SlotValue[] found;
        foreach (i, value; slots)
            if ((changed[i / 32] & (1u << (i % 32))) && (visibility[i] & seenByEveryone))
                found ~= SlotValue(cast(ushort) i, value);
        static if (isWotlk)
            addAuraWords(found, onlyChanged: true);
        return found;
    }

    /// Whether a viewer that sees `seen` has changes to be told about.
    bool hasChangesFor(Visibility seen) const pure nothrow @safe
    {
        return changesSeen(seen).any!(word => word != 0);
    }

private:
    static size_t slotOf(UpdateFieldId field)(size_t index) pure nothrow @nogc @safe
    {
        return field + index * (rowOf!field.type == FieldType.guid ? 2 : 1);
    }

    FieldType typeAt(size_t slot) const pure nothrow @nogc @safe
    {
        const types = typesOf(type_);
        return slot < types.length ? types[slot] : FieldType.none;
    }

    void writeSlot(size_t slot, uint value) pure nothrow @nogc @safe
    {
        if (slots[slot] != value)
        {
            slots[slot] = value;
            changed[slot / 32] |= 1u << (slot % 32);
        }
    }

public:
    /// A values block's slots: the fields changed since `clearChanges` that `seen` covers.
    uint[] changesSeen(Visibility seen) const pure nothrow @safe
    {
        const visibility = visibilityOf(type_);
        auto mask = changed.dup;
        foreach (i; 0 .. slots.length)
            if (!(visibility[i] & seen))
                mask[i / 32] &= ~(1u << (i % 32));
        return mask;
    }

}

/// The compile-time per-slot tables of `updatefields`, chosen at run time.
private immutable(FieldType)[] typesOf(TypeId type) pure nothrow @nogc @safe
{
    final switch (type)
    {
        static foreach (t; __traits(allMembers, TypeId))
        {
    case __traits(getMember, TypeId, t):
            return fieldTypes!(__traits(getMember, TypeId, t));
        }
    }
}

/// ditto
private immutable(Visibility)[] visibilityOf(TypeId type) pure nothrow @nogc @safe
{
    final switch (type)
    {
        static foreach (t; __traits(allMembers, TypeId))
        {
    case __traits(getMember, TypeId, t):
            return fieldVisibility!(__traits(getMember, TypeId, t));
        }
    }
}

private alias typeName(FieldType type) = __traits(getMember, FieldType, __traits(allMembers, FieldType)[type]);

/// A slot of an object's fields and its value (replication).
struct SlotValue
{
    ushort slot;
    uint value;
}

// The update packets themselves (the update types and flags, the movement block, `UpdateData`, `UpdatePacket`) are
// the protocol package's (docs/PROTOCOL.md), imported here for the game modules that name them from here.
public import dmangos.protocol.update : maxUpdatePacketBytes, MovementBlock, UpdateData, UpdateFlags, UpdatePacket,
    UpdateType, updateCompression;

unittest
{
    // Packed guids: only the non-zero bytes follow the mask.
    ByteWriter w;
    w.putPackedGuid(makeGuid(HighGuid.item, 0x0102));
    const ubyte[4] expected = [0b1000_0011, 0x02, 0x01, 0x40];
    assert(w.data == expected[]);
    auto r = ByteReader(w.data);
    assert(r.readPackedGuid() == 0x4000_0000_0000_0102);
    assert(lowGuid(makeGuid(HighGuid.item, 77)) == 77);
}

unittest
{
    import core.exception : AssertError;
    import std.exception : assertThrown;

    // Each object type gets exactly its fields.
    assert(UpdateValues(TypeId.player).length == PLAYER_END && UpdateValues(TypeId.item).length == ITEM_END);

    auto values = UpdateValues(TypeId.player);
    values.set!OBJECT_FIELD_GUID(5UL);
    values.set!OBJECT_FIELD_SCALE_X(1.0f);
    values.set!UNIT_FIELD_STAT0(2, 22);      // the third stat
    values.setByte!UNIT_FIELD_BYTES_0(1, 8);
    values.setHalf!PLAYER_BYTES_3(0, 1);
    values.set!PLAYER_FIELD_INV_SLOT_HEAD(15, 0x4000_0000_0000_0007UL); // the main hand's guid
    assert(values[OBJECT_FIELD_SCALE_X] == 0x3F80_0000 && values.get!OBJECT_FIELD_SCALE_X == 1.0f);
    assert(values[UNIT_FIELD_STAT0 + 2] == 22 && values.get!UNIT_FIELD_STAT0(2) == 22);
    assert(values[UNIT_FIELD_BYTES_0] == 0x0800 && values.getByte!UNIT_FIELD_BYTES_0(1) == 8);
    assert(values.get!OBJECT_FIELD_GUID == 5 && values.get!PLAYER_FIELD_INV_SLOT_HEAD(15) == 0x4000_0000_0000_0007);

    // The type rules are checked while compiling; the index rule by a contract.
    static assert(!__traits(compiles, values.set!UNIT_FIELD_STAT0(22.5f)), "stats are integers");
    static assert(!__traits(compiles, values.set!UNIT_FIELD_MINDAMAGE(4)), "damage is a float");
    static assert(!__traits(compiles, values.set!OBJECT_FIELD_GUID(5)), "a guid is a ulong");
    static assert(!__traits(compiles, values.setByte!UNIT_FIELD_HEALTH(0, 1)), "health has no bytes");
    debug assertThrown!AssertError(values.set!UNIT_FIELD_RANGEDATTACKTIME(1, 5), "the slot after it is a float");

    // Creation sends the fields the viewer may see: coinage is private, health public.
    values.set!PLAYER_FIELD_COINAGE(100);
    values.set!UNIT_FIELD_HEALTH(60);
    import dmangos.protocol.update : writeValues;

    ByteWriter self, other;
    writeValues(self, values, values.createMask(seenBySelf));
    writeValues(other, values, values.createMask(seenByEveryone));
    assert(self.length == other.length + 4 * 4,
        "coinage, the third stat and the main hand's two-slot guid are private");

    // Changes: unchanged writes are not recorded.
    values.clearChanges();
    assert(!values.hasChanges);
    values.set!OBJECT_FIELD_SCALE_X(1.0f);
    assert(!values.hasChanges);
    values.set!UNIT_FIELD_HEALTH(59);
    ByteWriter change;
    writeValues(change, values, values.changesSeen(seenByEveryone));
    assert(change.length == 1 + 41 * 4 + 4);
}

unittest
{
    import std.zlib : uncompress;

    // An item: type 2, packed guid, type id, movement flags ALL (adds uint32 1), values.
    auto values = UpdateValues(TypeId.item);
    values.set!OBJECT_FIELD_GUID(makeGuid(HighGuid.item, 1));
    MovementBlock movement;
    movement.flags = UpdateFlags.all;
    UpdateData data;
    data.addCreate(UpdateType.createObject, makeGuid(HighGuid.item, 1), movement, values, seenBySelf);
    const small = data.build();
    assert(!small.compressed);
    // count (4) + transport (1) + type (1) + guid (3) + type id (1) + flags (1) + 1 (4) + mask count (1)
    // + 2 words + 2 values
    assert(small.body_.length == 4 + 1 + 1 + 3 + 1 + 1 + 4 + 1 + 8 + 8);
    assert(small.body_[0 .. 6] == [1, 0, 0, 0, 0, 2]);

    // Large updates are compressed, prefixed with their real size.
    foreach (i; 0 .. 30)
        data.addValues(makeGuid(HighGuid.item, 1), values, seenBySelf);
    const large = data.build();
    assert(large.compressed);
    const size = large.body_[0] | large.body_[1] << 8 | large.body_[2] << 16 | large.body_[3] << 24;
    const plain = cast(const(ubyte)[]) uncompress(large.body_[4 .. $]);
    assert(plain.length == size && plain[0] == 31);
}

unittest
{
    auto values = UpdateValues(TypeId.player);
    values.set!UNIT_FIELD_HEALTH(30);
    values.set!UNIT_FIELD_MAXHEALTH(60);
    values.set!PLAYER_FIELD_COINAGE(5);

    // A viewer can be told something else than the stored value.
    uint percent(size_t slot, uint value) const
    {
        return slot == UNIT_FIELD_HEALTH ? 50 : slot == UNIT_FIELD_MAXHEALTH ? 100 : value;
    }
    import dmangos.protocol.update : writeValues;

    ByteWriter told;
    writeValues(told, values, values.createMask(seenByEveryone), &percent);
    auto r = ByteReader(told.data);
    r.skip(1 + 41 * 4);
    assert(r.read!uint == 50 && r.read!uint == 100);

    // Private changes are not for others.
    values.clearChanges();
    values.set!PLAYER_FIELD_COINAGE(6);
    assert(values.hasChangesFor(seenBySelf) && !values.hasChangesFor(seenByEveryone));

    // The quest log's ids are group fields, and the player sees them in its own log; strangers do not.
    values.clearChanges();
    values.set!PLAYER_QUEST_LOG_1_1(33);
    assert(values.hasChangesFor(seenBySelf) && values.hasChangesFor(seenByGroup)
        && !values.hasChangesFor(seenByEveryone));

    // An out-of-range block: type 4, the count, packed guids.
    UpdateData data;
    assert(data.empty);
    data.addOutOfRange([1, makeGuid(HighGuid.player, 2)]);
    const packet = data.build();
    assert(packet.body_ == [1, 0, 0, 0, 0, 4, 2, 0, 0, 0, 1, 1, 1, 2]);
}

/// 3.3.5a's auras: shown with a create, told as they change, emptied, and carried to a replica.
static if (isWotlk)
unittest
{
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.objects.shownauras : nowMs, ShownAura;

    enum ulong hero = 5, healer = 7;
    auto values = UpdateValues(TypeId.unit);
    values.clearChanges();
    values.showAura(2, ShownAura(1243, 0x31, 60, 1, healer, 60_000, nowMs + 60_000));
    values.showAura(40, ShownAura(589, 0x89, 61, 3, hero, 0, 0));
    assert(values.hasChangesFor(seenByEveryone), "the auras alone are a change");

    UpdateData changes;
    changes.addValues(hero, values, seenByEveryone);
    const told = changes.build();
    assert(told.after.length == 1 && told.after[0].opcode == Opcode.SMSG_AURA_UPDATE);
    const body_ = told.after[0].body_;
    // The unit; slot, spell, flags, level, stack, the caster, the longest and remaining time.
    assert(body_[0 .. 2] == [1, 5]);
    assert(body_[2 .. 10] == [2, 0xDB, 0x04, 0, 0, 0x31, 60, 1]);
    assert(body_[10 .. 12] == [1, 7] && body_[12 .. 16] == [0x60, 0xEA, 0, 0]);
    // Cast by itself: no caster; lasting: no times.
    assert(body_[20 .. $] == [40, 0x4D, 0x02, 0, 0, 0x89, 61, 3]);

    // A node that holds a replica.
    auto copy = UpdateValues(TypeId.unit);
    foreach (s; values.changedPublicSlots)
        copy.setReplicaSlot(s.slot, s.value);
    assert(copy.shownAuras[2].spell == 1243 && copy.shownAuras[2].caster == healer && copy.shownAuras[40].stack == 3);
    assert(copy.hasChangesFor(seenByEveryone));

    values.clearChanges();
    assert(!values.hasChangesFor(seenByEveryone));
    values.showAura(2, ShownAura.init);
    UpdateData gone;
    gone.addValues(hero, values, seenByEveryone);
    assert(gone.build().after[0].body_ == [1, 5, 2, 0, 0, 0, 0], "spell 0 empties the slot");
    foreach (s; values.changedPublicSlots)
        copy.setReplicaSlot(s.slot, s.value);
    assert(copy.shownAuras[2].spell == 0);
}
