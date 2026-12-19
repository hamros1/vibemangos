/**
 * What the world does to a player by itself: breath under water, fatigue in deep water, lava, and
 * falling; mixed into `dmangos.world.character.Character`.
 *
 * Every tenth of a second a moving player's place is looked up in the map's liquids
 * (`dmangos.world.core.terrain`), which gives its `EnvironmentFlags`: in water, under it, in magma or slime,
 * in deep water (the open sea), in liquid deep enough to swim. Those drive the mirror timers, the bars
 * the client shows at the top of the screen (CMaNGOS `Player::UpdateMirrorTimers`):
 *
 * $(UL
 *   $(LI breath: a minute under water (`MirrorTimer.Breath.Max`, longer with Underwater Breathing's
 *     `MOD_WATER_BREATHING`, none with Water Breathing or Unending Breath's `WATER_BREATHING`); then
 *     drowning, a fifth of the maximum health plus up to the level less one, every two seconds;)
 *   $(LI fatigue: a minute in deep water (not on a ship, not flying), then exhaustion like drowning; a
 *     ghost that runs out goes back to its graveyard;)
 *   $(LI lava: a hidden timer of one second, then 605 to 610 fire damage every two seconds (resisted
 *     and absorbed as fire). Slime does nothing, as in CMaNGOS (its damage is commented out there for
 *     Undercity); a liquid with a spell of its own (Naxxramas's slime, 28801) casts that on whoever is
 *     in it, and takes it away again.)
 * )
 *
 * A timer runs down (scale -1) while its cause lasts and fills up again ten times as fast (scale 10)
 * once it ends, until full, when it stops. The client is sent `SMSG_START_MIRROR_TIMER` whenever a
 * timer starts, changes speed or direction, and `SMSG_STOP_MIRROR_TIMER` when it stops, exactly when
 * CMaNGOS sends them (`MirrorTimer` is its timer, statuses and all).
 *
 * Falling: the client's `MSG_MOVE_FALL_LAND` ends a fall begun at the highest point since the last
 * landing (CMaNGOS `Player::HandleFall` and `UpdateFallInformationIfNeed`); 14.57 yards and more
 * hurt, less what Safe Fall takes off (`SAFE_FALL`), and not at all with Slow Fall or Levitate
 * (`FEATHER_FALL`, `HOVER`), on a ship, or immune to physical damage. A fall that kills wears gear by
 * a tenth. Falling under the world (below -500) kills and sends the ghost to its graveyard.
 *
 * All of it is told with `SMSG_ENVIRONMENTALDAMAGELOG` to the player and those who see it. Game
 * masters with their tag on, and `.cheat god`, take none of it.
 */
module dmangos.world.character.environment;

import std.typecons : Flag, No, Yes;

import dmangos.bytes : ByteWriter;
import dmangos.clientversion : isWotlk;
import dmangos.world.character.achievements : CriteriaType;
import dmangos.world.objects.movement : MovementInfo;
import dmangos.protocol.opcodes : Opcode;
import dmangos.world.core.terrain : LiquidData, LiquidStatus;
import dmangos.protocol.environment : MirrorTimerBar, startMirrorTimer, stopMirrorTimer;
public import dmangos.protocol.environment : MirrorTimerType;
public import dmangos.protocol.combat : EnvironmentalDamage;

/// Where a player is relative to liquids (CMaNGOS `EnvironmentFlags`).
enum EnvironmentFlags : uint
{
    none = 0x00,
    inWater = 0x01,    /// swimming or standing in water
    inMagma = 0x02,    /// in magma, or just above it
    inSlime = 0x04,    /// in slime, or just above it
    highSea = 0x08,    /// anywhere in a deep water area
    underwater = 0x10, /// swimming fully under any liquid
    highLiquid = 0x20, /// in any liquid deep enough to swim
    liquid = 0x40,     /// anywhere in an area with any liquid

    liquidHazard = inMagma | inSlime,
    inLiquid = inWater | liquidHazard,
    liquidFlags = underwater | inLiquid | highSea | liquid | highLiquid,
}

/// One `SetEnvironmentFlags` call: `flags` set (`apply`) or cleared.
struct EnvironmentChange
{
    uint flags;
    bool apply;
}

/// The changes a look at the liquids makes, in the order CMaNGOS makes them (the order matters: each has
/// its consequences at once).
struct EnvironmentChanges
{
    private EnvironmentChange[8] list;
    private size_t count;

    /// The changes.
    inout(EnvironmentChange)[] opSlice() inout return pure nothrow @nogc @safe
    {
        return list[0 .. count];
    }

    private void put(uint flags, bool apply) pure nothrow @nogc @safe
    {
        list[count++] = EnvironmentChange(flags, apply);
    }
}

/**
 * CMaNGOS `Player::UpdateTerainEnvironmentFlags`: the flag changes for a point whose liquid `status` and
 * `liquid` the terrain gave, for a unit `collisionHeight` tall. A flag is only looked at for the liquids
 * that decide it (in water only for water and the sea, say), so some last until the next liquid that does.
 */
EnvironmentChanges environmentChanges(LiquidStatus status, const LiquidData liquid, float collisionHeight)
    pure nothrow @nogc @safe
{
    import dmangos.mapfile : mapLiquidTypeDeepWater, mapLiquidTypeMagma, mapLiquidTypeOcean, mapLiquidTypeSlime,
        mapLiquidTypeWater;

    alias E = EnvironmentFlags;
    EnvironmentChanges changes;
    if (status == LiquidStatus.noWater)
    {
        changes.put(E.liquidFlags, false);
        return changes;
    }
    const type = liquid.typeFlags;
    const under = status == LiquidStatus.underWater;
    const inside = under || status == LiquidStatus.inWater;
    const onSurface = inside || status == LiquidStatus.waterWalk;
    changes.put(E.liquid, true);
    if (type & (mapLiquidTypeWater | mapLiquidTypeOcean | mapLiquidTypeMagma | mapLiquidTypeSlime))
        changes.put(E.underwater, under);
    if (type & (mapLiquidTypeWater | mapLiquidTypeOcean))
        changes.put(E.inWater, inside);
    if (type & mapLiquidTypeMagma)
        changes.put(E.inMagma, onSurface);
    if (type & mapLiquidTypeSlime)
        changes.put(E.inSlime, onSurface);
    changes.put(E.highSea, (type & mapLiquidTypeDeepWater) != 0);
    changes.put(E.highLiquid, inside && liquid.level > liquid.depthLevel + collisionHeight * 0.75f);
    return changes;
}

/// `flags` after `change` (CMaNGOS `SetEnvironmentFlags`); `changed` false when it was a no-op (then nothing follows from it).
uint applyEnvironmentChange(uint flags, EnvironmentChange change, out bool changed) pure nothrow @nogc @safe
{
    if (((flags & change.flags) != 0) == change.apply)
        return flags;
    changed = true;
    return change.apply ? flags | change.flags : flags & ~change.flags;
}

unittest
{
    import dmangos.mapfile : mapLiquidTypeDeepWater, mapLiquidTypeMagma, mapLiquidTypeWater;

    alias E = EnvironmentFlags;
    uint flagsAfter(uint flags, LiquidStatus status, LiquidData liquid)
    {
        foreach (change; environmentChanges(status, liquid, 2))
        {
            bool changed;
            flags = applyEnvironmentChange(flags, change, changed);
        }
        return flags;
    }

    // Under a lake 10 deep: in water, under it, deep enough to swim; not the open sea.
    const lake = LiquidData(mapLiquidTypeWater, 1, 100, 90);
    assert(flagsAfter(0, LiquidStatus.underWater, lake) == (E.liquid | E.underwater | E.inWater | E.highLiquid));
    // At the surface, then on the bank above it: still "in an area with liquid".
    assert(flagsAfter(0, LiquidStatus.inWater, lake) == (E.liquid | E.inWater | E.highLiquid));
    assert(flagsAfter(E.liquid | E.inWater, LiquidStatus.aboveWater, lake) == E.liquid);
    // Wading in a stream half a yard deep: in water, not swimming.
    assert(flagsAfter(0, LiquidStatus.inWater, LiquidData(mapLiquidTypeWater, 1, 100, 99.5f)) == (E.liquid | E.inWater));
    // The open sea: deep water whatever the height.
    const sea = LiquidData(mapLiquidTypeWater | mapLiquidTypeDeepWater, 2, 0, -300);
    assert(flagsAfter(0, LiquidStatus.aboveWater, sea) == (E.liquid | E.highSea));
    // Lava counts just above its surface too; leaving every liquid clears all.
    const lava = LiquidData(mapLiquidTypeMagma, 3, 50, 40);
    assert(flagsAfter(0, LiquidStatus.waterWalk, lava) == (E.liquid | E.inMagma));
    assert(flagsAfter(E.liquid | E.inMagma, LiquidStatus.noWater, lava) == 0);

    bool changed;
    assert(applyEnvironmentChange(E.liquid, EnvironmentChange(E.liquid, true), changed) == E.liquid && !changed);
    assert(applyEnvironmentChange(E.liquid, EnvironmentChange(E.liquidFlags, false), changed) == 0 && changed);
}

/// How many timers the client has bars for.
enum uint clientMirrorTimers = 3;

/// What the client needs to hear of a timer (CMaNGOS `MirrorTimer::Status`).
enum MirrorTimerStatus
{
    unchanged,
    fullUpdate,   /// `SMSG_START_MIRROR_TIMER`
    statusUpdate, /// `SMSG_STOP_MIRROR_TIMER` if it stopped, else `SMSG_START_MIRROR_TIMER` again
}

/**
 * One mirror timer, CMaNGOS's `MirrorTimer`: a tracker counting from 0 up to its duration while it runs
 * out (`scale` negative), down again `scale` times as fast while it fills (positive), and a two-second
 * pulse once it has run out. Times in milliseconds.
 */
struct MirrorTimer
{
    enum uint pulseInterval = 2000;

    MirrorTimerType type;
    int scale = -1;
    uint spellId;
    bool active;
    bool frozen;
    MirrorTimerStatus status;
    uint interval;      /// the tracker's: the duration
    uint current;       /// the tracker's: how much has run out
    uint pulse;         /// time since the last pulse, once run out

    /// Its bar, as the client is told it.
    MirrorTimerBar bar() const pure nothrow @nogc @safe
    {
        return MirrorTimerBar(type, remaining, interval, scale, isFrozen, spellId);
    }

    /// Filling up again.
    bool regenerating() const pure nothrow @nogc @safe
    {
        return scale > 0;
    }

    /// Stopped where it is (only while running out).
    bool isFrozen() const pure nothrow @nogc @safe
    {
        return frozen && !regenerating;
    }

    /// What is left.
    uint remaining() const pure nothrow @nogc @safe
    {
        return interval - current;
    }

    /// What the client needs to hear, once: read, it is forgotten.
    MirrorTimerStatus fetchStatus() pure nothrow @nogc @safe
    {
        const was = status;
        status = MirrorTimerStatus.unchanged;
        return was;
    }

    ///
    void stop() pure nothrow @nogc @safe
    {
        if (!active)
            return;
        active = false;
        pulse = 0;
        current = 0;
        status = MirrorTimerStatus.statusUpdate;
    }

    /// Starts it full, `duration` long, if it is set to run out; otherwise stops it.
    void start(uint duration, uint spell = 0) pure nothrow @nogc @safe
    {
        if (scale >= 0)
            return stop();
        active = true;
        pulse = 0;
        current = 0;
        interval = duration;
        spellId = spell;
        status = MirrorTimerStatus.fullUpdate;
    }

    /// A new duration (0 stops it).
    void setDuration(uint duration) pure nothrow @nogc @safe
    {
        if (!duration)
            return stop();
        if (active && duration != interval)
            status = MirrorTimerStatus.fullUpdate;
        interval = duration;
    }

    ///
    void setFrozen(bool state) pure nothrow @nogc @safe
    {
        if (active && state != isFrozen)
            status = MirrorTimerStatus.statusUpdate;
        frozen = state;
    }

    /// Runs out (negative) or fills (positive); 0 freezes it.
    void setScale(int to) pure nothrow @nogc @safe
    {
        if (!to)
            return setFrozen(state: true);
        if (active && to != scale)
            status = MirrorTimerStatus.fullUpdate;
        scale = to;
    }

    /**
     * `diff` milliseconds pass. False when it has run out: at once when it does, then every two seconds
     * (the damage). Filling up, it stops once full.
     */
    bool update(uint diff) pure nothrow @nogc @safe
    {
        import std.math : abs;

        if (!active || isFrozen)
            return true;
        diff *= abs(scale);
        if (scale < 0)
        {
            const was = current;
            current += diff;
            if (current < interval)
                return true;
            const overflow = current - interval;
            current = interval;
            if (was == interval) // run out before: the pulse
            {
                pulse += overflow;
                if (pulse < pulseInterval)
                    return true;
                pulse -= pulseInterval;
            }
            return false;
        }
        if (current > diff)
        {
            current -= diff;
            pulse = 0;
        }
        else
            stop();
        return true;
    }
}

unittest
{
    auto breath = MirrorTimer(MirrorTimerType.breath);
    breath.start(60_000);
    assert(breath.active && breath.fetchStatus == MirrorTimerStatus.fullUpdate);
    assert(breath.fetchStatus == MirrorTimerStatus.unchanged, "told once");

    // A minute under water: nothing, then the first drowning at once, then one every two seconds.
    foreach (_; 0 .. 599)
        assert(breath.update(100));
    assert(breath.remaining == 100);
    assert(!breath.update(100), "out of breath");
    assert(breath.update(1000) && !breath.update(1000), "two seconds on");
    assert(breath.update(1500) && !breath.update(500));

    // Surfacing fills it ten times as fast, and it stops once full.
    breath.setScale(10);
    assert(breath.fetchStatus == MirrorTimerStatus.fullUpdate);
    assert(breath.update(3000) && breath.remaining == 30_000 && breath.active);
    assert(breath.update(3000) && !breath.active && breath.fetchStatus == MirrorTimerStatus.statusUpdate);

    // Set to fill, it does not start; frozen, it waits.
    auto fatigue = MirrorTimer(MirrorTimerType.fatigue, 10);
    fatigue.start(60_000);
    assert(!fatigue.active);
    fatigue.setScale(-1);
    fatigue.start(60_000);
    fatigue.setFrozen(state: true);
    assert(fatigue.fetchStatus == MirrorTimerStatus.statusUpdate);
    assert(fatigue.update(100_000) && fatigue.remaining == 60_000);
}

/// Drowning and exhaustion (CMaNGOS `OnMirrorTimerExpirationPulse`): a fifth of the maximum health plus `roll`, 0 to level - 1.
uint suffocationDamage(uint maxHealth, uint roll) pure nothrow @nogc @safe
{
    return maxHealth / 5 + roll;
}

/// Below this many yards (beyond Safe Fall's) a fall does not hurt (CMaNGOS's threshold, looked at before Safe Fall).
enum float harmlessFall = 14.57f;

/**
 * The damage of a fall of `height` yards (CMaNGOS `Player::HandleFall`): 1.8% of the maximum health per
 * yard beyond Safe Fall's `safeFall` yards, less 24.26%, times the configured `rate`; at most all of it.
 */
uint fallDamage(float height, int safeFall, uint maxHealth, float rate) pure nothrow @nogc @safe
{
    if (!(height >= harmlessFall))
        return 0;
    const share = 0.018f * (height - safeFall) - 0.2426f;
    if (share <= 0)
        return 0;
    const damage = cast(uint)(share * maxHealth * rate);
    return damage > maxHealth ? maxHealth : damage;
}

unittest
{
    assert(fallDamage(14.56f, 0, 1000, 1) == 0 && fallDamage(14.57f, 0, 1000, 1) == 19, "the edge: from 14.57 yards");
    assert(fallDamage(30, 0, 1000, 1) == cast(uint)((0.018f * 30 - 0.2426f) * 1000));
    assert(fallDamage(30, 20, 1000, 1) == 0, "Safe Fall takes 20 yards off");
    assert(fallDamage(30, 0, 1000, 2) == cast(uint)((0.018f * 30 - 0.2426f) * 1000 * 2), "the rate");
    assert(fallDamage(200, 0, 1000, 1) == 1000, "never more than all of it");
    assert(fallDamage(float.nan, 0, 1000, 1) == 0);
    assert(suffocationDamage(1000, 0) == 200 && suffocationDamage(1003, 59) == 259);
}

/**
 * Where the current fall began (CMaNGOS `m_lastFallTime`, `m_lastFallZ`): the highest point since the
 * last landing, by the client's fall time, which starts again at each fall.
 */
struct FallStart
{
    uint time;
    float z = 0;

    /// After a movement packet (`landed`: `MSG_MOVE_FALL_LAND`): a new fall, a higher point, or a landing starts it again.
    void moved(const MovementInfo movement, bool landed) pure nothrow @nogc @safe
    {
        if (time >= movement.fallTime || z <= movement.position.z || landed)
        {
            time = movement.fallTime;
            z = movement.position.z;
        }
    }

    /// From `at` with no fall time: after a teleport, at login, a charge, the end of a slow fall.
    void reset(float at) pure nothrow @nogc @safe
    {
        time = 0;
        z = at;
    }
}

unittest
{
    import dmangos.world.objects.movement : Position;

    MovementInfo at(float z, uint fallTime)
    {
        MovementInfo m;
        m.position = Position(0, 0, z, 0);
        m.fallTime = fallTime;
        return m;
    }

    FallStart fall;
    fall.reset(100);
    fall.moved(at(102, 0), false);   // a jump's top
    assert(fall.z == 102);
    fall.moved(at(90, 300), false);  // falling: the start stays
    fall.moved(at(60, 900), false);
    assert(fall.z == 102 && fall.time == 0);
    fall.moved(at(50, 1000), true);  // landed: the next fall starts here
    assert(fall.z == 50 && fall.time == 1000);
    fall.moved(at(50, 0), false);    // a new fall time: starts again
    assert(fall.time == 0);
}

/// See the module documentation.
final class Surroundings
{
    import dmangos.world.spells.aurahandlers : PlayerAuras;
    import dmangos.world.instances.battlefield : Battlefield;
    import dmangos.world.character.death : Death;
    import dmangos.world.spells.effecthandlers : SpellEffects;
    import dmangos.world.gm.gmsession : GmSession;
    import dmangos.world.creatures.pethandlers : Pets;
    import dmangos.world.spells.spellhandlers : Spells;
    import dmangos.world.character.taxihandlers : Taxi;
    import dmangos.world.character.roles : peer, ConnectedPlayer;
    import dmangos.world.character : Character;
    import dmangos.world.core.context : WorldContext;
    import dmangos.world.objects.ships : Ships;
    import dmangos.world.social.group : Groups;
    import dmangos.world.session : Handles, WorldState;

    import dmangos.world.core.worldenvironment : WorldEnvironment;

    private ConnectedPlayer me;
    private Character character; // the whole player, for what takes it
    // The player's other parts it calls (`handPeers`).
    @peer private
    {
        PlayerAuras auras;
        Battlefield battlefield;
        Death death;
        SpellEffects effects;
        GmSession gmSession;
        Pets pets;
        Spells spells;
        Taxi taxi;
    }

    private WorldEnvironment env;

    // What it uses of the world, handed at construction.
    private WorldContext context;
    private Ships fleet;
    private Groups groups;

    ///
    this(Character me, WorldEnvironment env, WorldContext context, Ships fleet, Groups groups)
    {
        this.me = me;
        this.character = me;
        this.env = env;
        this.context = context;
        this.fleet = fleet;
        this.groups = groups;
    }

    import dmangos.protocol.combat : environmentalDamageLog;
    import core.time : Duration, MonoTime, seconds;
    import std.random : uniform;
    import dmangos.bytes : ByteReader, ByteWriter;
    import dmangos.world.character.environment;
    import dmangos.world.objects.movement : MovementFlags, MovementInfo;
    import dmangos.protocol.opcodes : Opcode;
    import dmangos.world.character.player : DeathState, PlayerFlags;
    import dmangos.world.spells.ids : AuraType;
    import dmangos.world.core.terrain : LiquidData, LiquidStatus;
    import dmangos.protocol.updatefields;

    private
    {
        uint environment;           // `EnvironmentFlags`
        MirrorTimer[4] mirrorTimers = [MirrorTimer(MirrorTimerType.fatigue), MirrorTimer(MirrorTimerType.breath),
            MirrorTimer(MirrorTimerType.feignDeath), MirrorTimer(MirrorTimerType.environmental)];
        float breathingMultiplier = 1; // 0: breathes under water
        uint lastLiquid;            // the `LiquidType.dbc` entry the player was last in, if it has a spell
        FallStart fallStart;
        MonoTime nextEnvironmentCheckpoint;
        bool fallingAtCheckpoint;
        MonoTime nextFallCheckpoint;
    }

    private static struct EnvironmentHandoff
    {
        uint flags, liquid;
        MirrorTimer[4] timers;
        FallStart fall;
    }

    package void writeEnvironmentHandoff(ref ByteWriter writer)
    {
        import dmangos.serialization : serialize;

        serialize(writer, EnvironmentHandoff(environment, lastLiquid, mirrorTimers, fallStart));
    }

    package void readEnvironmentHandoff(ref ByteReader reader)
    {
        import dmangos.serialization : deserialize;

        const state = deserialize!EnvironmentHandoff(reader);
        applyEnvironmentHandoff(state);
        fallingAtCheckpoint = me.state.movement.has(MovementFlags.jumping)
            || me.state.movement.has(MovementFlags.fallingFar);
    }

    private void applyEnvironmentHandoff(const ref EnvironmentHandoff state)
    {
        environment = state.flags;
        lastLiquid = state.liquid;
        mirrorTimers = state.timers;
        fallStart = state.fall;
        refreshWaterBreathing(forceTimerUpdate: true);
    }

    private bool activeEnvironmentTimers() const
    {
        import std.algorithm.searching : any;

        return mirrorTimers[].any!(timer => timer.active);
    }

    package(dmangos.world) const(ubyte)[] environmentRecoveryState()
    {
        if (!activeEnvironmentTimers() && !fallingAtCheckpoint)
            return null;
        ByteWriter state;
        state.put(me.map.id);
        state.put(me.map.instanceId);
        state.put(fleet.transportNow());
        writeEnvironmentHandoff(state);
        state.put(fallingAtCheckpoint);
        return state.data;
    }

    package(dmangos.world) void restoreEnvironmentRecovery(ref ByteReader state)
    {
        import dmangos.serialization : deserialize;
        import std.algorithm.comparison : max;

        if (state.empty || state.read!uint != me.map.id || state.read!uint != me.map.instanceId)
            return;
        const elapsed = cast(uint) max(0, cast(int)(fleet.transportNow() - state.read!uint));
        auto snapshot = deserialize!EnvironmentHandoff(state);
        foreach (ref timer; snapshot.timers)
        {
            if (!timer.active || timer.isFrozen)
                continue;
            const remaining = timer.remaining(), pulse = timer.pulse;
            timer.update(elapsed);
            if (!timer.regenerating && elapsed >= remaining)
                timer.pulse = (pulse + elapsed - remaining) % MirrorTimer.pulseInterval;
        }
        applyEnvironmentHandoff(snapshot);
        fallingAtCheckpoint = !state.empty && state.read!bool;
    }

    /// Game masters with their tag on (CMaNGOS `IsGameMaster`) and `.cheat god` take no environmental damage.
    private bool spared()
    {
        return me.state.gmTagOn || gmSession.godModeCheat;
    }

    /// How tall the player is, for how deep it is in water: its own model's (not a mount's or a form's).
    private float playerCollisionHeight()
    {
        import std.math : isNaN;
        import dmangos.world.creatures.creature : defaultCollisionHeight;

        const native = env.clientData.collisionHeight(me.state.values.get!UNIT_FIELD_NATIVEDISPLAYID);
        const height = native * me.state.values.get!OBJECT_FIELD_SCALE_X;
        return height == 0 || isNaN(height) ? defaultCollisionHeight : height;
    }

    /// Where the player is relative to the map's liquids, every tenth of a second it moves (`afterMove`).
    package void updateEnvironment()
    {
        enum ubyte allLiquids = 0x0F; // MAP_ALL_LIQUIDS

        auto terrain = context.terrain(me.state.mapId);
        const p = me.state.position;
        const height = playerCollisionHeight();
        LiquidData liquid;
        const status = terrain.knows(p.x, p.y) ? terrain.liquidStatus(p.x, p.y, p.z, allLiquids, liquid, height)
            : LiquidStatus.noWater;
        updateLiquidSpell(status, liquid);
        foreach (change; environmentChanges(status, liquid, height))
            changeEnvironment(change);
    }

    /// A liquid with a spell (Naxxramas's slime): cast on whoever is in or under it, taken away out of it (CMaNGOS).
    private void updateLiquidSpell(LiquidStatus status, const LiquidData liquid)
    {
        const entry = status == LiquidStatus.noWater ? null : env.clientData.liquidTypes.lookup(liquid.entry);
        const spell = entry is null ? 0 : entry.spellId;
        const old = env.clientData.liquidTypes.lookup(lastLiquid);
        if (old !is null && old.spellId && old.spellId != spell)
            removeLiquidAura(old.spellId);
        lastLiquid = spell ? entry.id : 0;
        if (!spell)
            return;
        if (status == LiquidStatus.underWater || status == LiquidStatus.inWater)
        {
            if (me.state.auras.find(spell) is null)
                spells.castTriggeredAt(spell, me.state.guid);
        }
        else
            removeLiquidAura(spell);
    }

    private void removeLiquidAura(uint spell)
    {
        if (auto aura = me.state.auras.find(spell))
            auras.removeAura(aura);
    }

    /// One `SetEnvironmentFlags`: the flags, and what follows from each.
    private void changeEnvironment(EnvironmentChange change)
    {
        enum uint underwaterCancels = 0x80, abovewaterCancels = 0x100; // AURA_INTERRUPT_FLAG_*WATER_CANCELS
        alias E = EnvironmentFlags;
        bool changed;
        environment = applyEnvironmentChange(environment, change, changed);
        if (!changed)
            return;
        // Entering water deep enough to swim ends what cannot be done there (a mount); leaving it, the reverse.
        if (change.flags & E.highLiquid)
            auras.interrupt(change.apply ? underwaterCancels : abovewaterCancels);
        if (change.flags & E.highSea)
            mirrorTimers[MirrorTimerType.fatigue].setScale(change.apply ? -1 : 10);
        if (change.flags & E.underwater)
            mirrorTimers[MirrorTimerType.breath].setScale(change.apply && breathingInterval ? -1 : 10);
        if (change.flags & E.liquidHazard)
            mirrorTimers[MirrorTimerType.environmental].setScale(environment & E.liquidHazard ? -1 : 10);
    }

    /// How long the player can hold its breath; 0 if it breathes under water.
    private uint breathingInterval()
    {
        return cast(uint)(env.settings.mirrorTimerBreathMax * 1000 * breathingMultiplier);
    }

    /**
     * `WATER_BREATHING` (Water Breathing, Unending Breath) or `MOD_WATER_BREATHING` (Underwater
     * Breathing's longer breath) began or ended (CMaNGOS `SetWaterBreathingIntervalMultiplier`).
     */
    package(dmangos.world) void refreshWaterBreathing(bool forceTimerUpdate = false)
    {
        breathingMultiplier = me.state.auras.has(AuraType.waterBreathing) ? 0
            : me.state.auras.multiplier(AuraType.modWaterBreathing);
        auto breath = &mirrorTimers[MirrorTimerType.breath];
        if (const interval = breathingInterval)
        {
            breath.setDuration(interval);
            breath.setScale(environment & EnvironmentFlags.underwater ? -1 : 10);
        }
        else
            breath.setScale(10);
        sendMirrorTimers(forceTimerUpdate);
    }

    /// Whether `type` should start now (CMaNGOS `CheckMirrorTimerActivation`).
    private bool mirrorTimerStarts(MirrorTimerType type)
    {
        alias E = EnvironmentFlags;
        final switch (type)
        {
        case MirrorTimerType.fatigue:
            return (environment & E.highSea) && !taxi.flying && !me.state.movement.has(MovementFlags.onTransport);
        case MirrorTimerType.breath:
            return (environment & E.underwater) && breathingInterval;
        case MirrorTimerType.feignDeath:
            return effects.feigningDeath && me.state.deathState == DeathState.alive;
        case MirrorTimerType.environmental:
            const liquid = env.clientData.liquidTypes.lookup(lastLiquid);
            return (environment & E.liquidHazard) && !(liquid !is null && liquid.spellId);
        }
    }

    /// Whether `type` should stop now (CMaNGOS `CheckMirrorTimerDeactivation`).
    private bool mirrorTimerStops(MirrorTimerType type)
    {
        const inLiquid = (environment & EnvironmentFlags.liquid) != 0;
        const alive = me.state.deathState == DeathState.alive;
        final switch (type)
        {
        case MirrorTimerType.fatigue:
            return !inLiquid || (!alive && me.state.deathState != DeathState.ghost);
        case MirrorTimerType.breath, MirrorTimerType.environmental:
            return !inLiquid || !alive;
        case MirrorTimerType.feignDeath:
            return !mirrorTimerStarts(type);
        }
    }

    /// A full timer's duration (CMaNGOS `GetMirrorTimerMaxDuration`).
    private uint mirrorTimerDuration(MirrorTimerType type)
    {
        final switch (type)
        {
        case MirrorTimerType.fatigue:
            return env.settings.mirrorTimerFatigueMax * 1000;
        case MirrorTimerType.breath:
            return breathingInterval;
        case MirrorTimerType.feignDeath:
            return mirrorTimers[type].interval;
        case MirrorTimerType.environmental:
            return env.settings.mirrorTimerEnvironmentalMax * 1000;
        }
    }

    /// The timers' time passes (each tick): they start, stop, and hurt; the client hears what changed.
    package void updateMirrorTimers(Duration elapsed)
    {
        const ms = cast(uint) elapsed.total!"msecs";
        bool changed, pulsed;
        foreach (ref timer; mirrorTimers)
        {
            if (me.state is null)
                return;
            const type = timer.type;
            if (type == MirrorTimerType.feignDeath)
            {
                updateFeignDeathTimer(timer);
                changed |= timer.status != MirrorTimerStatus.unchanged;
                continue;
            }
            if (!timer.active && !mirrorTimerStarts(type))
                continue;
            if (mirrorTimerStops(type))
                timer.stop();
            else if (!timer.active)
                timer.start(mirrorTimerDuration(type));
            else if (!timer.update(ms))
            {
                pulsed = true;
                mirrorTimerRanOut(type);
            }
            changed |= timer.status != MirrorTimerStatus.unchanged;
        }
        if (me.state is null)
            return;
        if (me.gatewayHome.node && (changed || pulsed
            || (env.now() >= nextEnvironmentCheckpoint && activeEnvironmentTimers())))
        {
            nextEnvironmentCheckpoint = env.now() + 1.seconds;
            pets.checkpointSummons((changed || pulsed) ? Yes.immediate : No.immediate, 0, Yes.savePosition);
        }
        sendMirrorTimers();
    }

    private void updateFeignDeathTimer(ref MirrorTimer timer)
    {
        import dmangos.world.spells.auras : Aura;
        import std.typecons : Rebindable;

        Rebindable!(const Aura) active;
        if (mirrorTimerStarts(timer.type))
            foreach (aura; me.state.auras.list)
                if (aura.duration > 0 && aura.has(AuraType.feignDeath)
                    && (active is null || aura.maxDuration > active.maxDuration))
                    active = aura;
        if (active is null)
            return timer.stop();
        if (!timer.active || timer.spellId != active.spell.id || timer.interval != active.maxDuration
            || timer.remaining() < active.duration)
            timer.start(active.maxDuration, active.spell.id);
        timer.current = timer.interval - active.duration;
    }

    /// A timer ran out (and every two seconds after): drowning, exhaustion, lava.
    private void mirrorTimerRanOut(MirrorTimerType type)
    {
        const maxHealth = me.state.values.maxHealth;
        const level = me.state.level;
        final switch (type)
        {
        case MirrorTimerType.fatigue:
            if (me.state.deathState == DeathState.alive)
                environmentalDamage(EnvironmentalDamage.exhausted,
                    suffocationDamage(maxHealth, uniform(0, level, me.map.random)));
            else if (me.state.deathState == DeathState.ghost)
                death.repopAtGraveyard();
            break;
        case MirrorTimerType.breath:
            environmentalDamage(EnvironmentalDamage.drowning, suffocationDamage(maxHealth, uniform(0, level, me.map.random)));
            break;
        case MirrorTimerType.environmental:
            if (environment & EnvironmentFlags.inMagma)
                environmentalDamage(EnvironmentalDamage.lava, uniform!"[]"(env.settings.environmentalDamageMin,
                    env.settings.environmentalDamageMax, me.map.random));
            break;
        case MirrorTimerType.feignDeath:
            break;
        }
    }

    /// `SMSG_START_MIRROR_TIMER` / `SMSG_STOP_MIRROR_TIMER` for the client's timers that changed; with `forced`, every running one.
    package void sendMirrorTimers(bool forced = false)
    {
        foreach (ref timer; mirrorTimers[0 .. clientMirrorTimers])
        {
            auto status = timer.fetchStatus();
            if (forced && timer.active)
                status = MirrorTimerStatus.fullUpdate;
            final switch (status)
            {
            case MirrorTimerStatus.unchanged:
                break;
            case MirrorTimerStatus.fullUpdate:
                me.deliver(startMirrorTimer(timer.bar));
                break;
            case MirrorTimerStatus.statusUpdate:
                // A pause is sent as a whole start too: the client's own pause handler is broken (CMaNGOS).
                if (timer.active)
                    me.deliver(startMirrorTimer(timer.bar));
                else
                    me.deliver(stopMirrorTimer(timer.type));
                break;
            }
        }
    }

    /// Whether every school in `schoolMask` (1 << school) is one the player is immune to (Divine Shield, Ice Block).
    private bool immuneToSchools(uint schoolMask)
    {
        int immune;
        foreach (aura; me.state.auras.list)
            foreach (i; 0 .. 3)
                if ((aura.effects & (1 << i))
                    && (aura.type(i) == AuraType.schoolImmunity || aura.type(i) == AuraType.damageImmunity))
                    immune |= aura.misc(i);
        return (immune & schoolMask) == schoolMask;
    }

    /**
     * Damage the world deals the player (CMaNGOS `Player::EnvironmentalDamage`): lava resisted and absorbed
     * as fire, slime as nature; told to it and those who see it; it stands up; a fall that kills wears its
     * gear by a tenth. Returns the damage dealt.
     */
    package uint environmentalDamage(EnvironmentalDamage type, uint damage)
    {
        import dmangos.world.combat : effectiveResistPercent, rollPartialResist;
        import dmangos.world.social.group : GroupUpdate;

        if (me.state is null || me.state.deathState != DeathState.alive || spared)
            return 0;
        enum uint fire = 2, nature = 3;
        uint absorbed;
        int resisted;
        if (type == EnvironmentalDamage.lava || type == EnvironmentalDamage.slime)
        {
            const school = type == EnvironmentalDamage.lava ? fire : nature;
            if (type == EnvironmentalDamage.lava && immuneToSchools(1 << fire))
                return 0;
            const resistance = cast(int) me.state.values.get!UNIT_FIELD_RESISTANCES(school);
            const level = me.state.level;
            const share = rollPartialResist(effectiveResistPercent(resistance, level, level, victimCreature: false),
                uniform!"[]"(1, 10_000, me.map.random));
            resisted = cast(int)(damage * share);
            damage = resisted >= cast(int) damage ? 0 : cast(uint)(damage - resisted);
            absorbed = auras.absorbIncoming(school, damage);
        }
        me.map.sendToWatchers(character, environmentalDamageLog(me.state.guid, type, damage, absorbed, resisted), Yes.includeSelf);
        if (me.state.values.getByte!UNIT_FIELD_BYTES_1(0) != 0) // any damage but a tick stands one up
        {
            me.state.values.setByte!UNIT_FIELD_BYTES_1(0, 0);
            import dmangos.protocol.packet : packet;
            import dmangos.protocol.unit : ServerStandStateUpdate;

            me.deliver(packet(ServerStandStateUpdate(0)));
        }
        if (!damage)
            return 0;
        const health = me.state.values.health;
        const died = damage >= health;
        me.state.values.setHealth(died ? 0 : health - damage);
        me.flushPlayerChanges();
        if (auto group = groups.of(me.state.guid))
            group.updatePlayerOutOfRange(character, GroupUpdate.currentHealth);
        if (died)
        {
            if (auto copy = battlefield.current())
                copy.playerKilled(victim: me.state.guid, killer: 0);
            // Dying costs a tenth of what it wears but killed by a player or by itself (WoWWiki "Death", 2006-07: the
            // exceptions PvP and "self-inflicted death"; a ghost dying of fatigue loses it too): drowning, fatigue and
            // lava cost it as a fall does (docs/FORMULAS.md "Durability"). Not a fall through the world.
            death.playerDied(type != EnvironmentalDamage.fallToVoid ? Yes.byCreature : No.byCreature);
        }
        return damage;
    }

    /// From `z` with no fall time: after a teleport, at login.
    package void startFallAt(float z)
    {
        fallStart.reset(z);
        if (fallingAtCheckpoint)
        {
            fallingAtCheckpoint = false;
            pets.checkpointSummons(Yes.immediate);
        }
    }

    /**
     * The client landed (`MSG_MOVE_FALL_LAND`, before its movement is taken): the fall's damage
     * (CMaNGOS `Player::HandleFall`). The flags looked at are those of the move before.
     */
    package(dmangos.world) void landed(const MovementInfo movement)
    {
        if (taxi.flying || me.state.deathState != DeathState.alive || spared
            || me.state.movement.has(MovementFlags.onTransport) || me.state.auras.has(AuraType.hover)
            || me.state.auras.has(AuraType.featherFall) || immuneToSchools(1))
            return;
        const height = fallStart.z - movement.position.z;
        const damage = fallDamage(height, me.state.auras.total(AuraType.safeFall), me.state.values.maxHealth,
            env.settings.rateDamageFall);
        if (damage)
            environmentalDamage(EnvironmentalDamage.fall, damage);
        static if (isWotlk) // ("Fall 65 yards without dying")
            if (damage && me.state !is null && me.state.alive)
                me.state.countAchievement(CriteriaType.surviveFall, 0,
                    cast(uint)(height * 100));
    }

    /// After a movement packet: the fall's start (not after a knockback's acknowledgement).
    package(dmangos.world) void trackFall(const MovementInfo movement, Opcode opcode)
    {
        if (opcode == Opcode.CMSG_MOVE_KNOCK_BACK_ACK)
            return;
        const landed = opcode == Opcode.MSG_MOVE_FALL_LAND;
        fallStart.moved(movement, landed);
        if (!me.gatewayHome.node)
            return;
        const falling = !landed && (movement.has(MovementFlags.jumping) || movement.has(MovementFlags.fallingFar));
        const changed = fallingAtCheckpoint != falling;
        fallingAtCheckpoint = falling;
        const now = env.now();
        if (changed || (falling && now >= nextFallCheckpoint))
        {
            nextFallCheckpoint = now + 1.seconds;
            pets.checkpointSummons(Yes.immediate);
        }
    }

    /**
     * Fell under the world (CMaNGOS `HandleMoverRelocation`, below -500): killed (as a fall, without the
     * durability), released, and at the graveyard.
     */
    package(dmangos.world) void fellUnderMap()
    {
        if (me.state.deathState == DeathState.alive)
            environmentalDamage(EnvironmentalDamage.fallToVoid, me.state.values.maxHealth);
        if (me.state.deathState == DeathState.corpse)
            death.buildPlayerRepop();
        death.repopAtGraveyard(); // a game master spared too, as in CMaNGOS
    }
}

/**
 * A tile of open sea, a lake, lava and dry land: breath under the lake (and Water Breathing), fatigue at
 * sea, lava, falls (and Slow Fall), a fall to death, and falling under the world.
 */
unittest
{
    import core.time : MonoTime, msecs, seconds;
    import std.algorithm.iteration : filter;
    import std.array : array;
    import std.file : mkdirRecurse, rmdirRecurse, tempDir, write;
    import std.path : buildPath;
    import dmangos.clientversion : byVersion;
    import dmangos.extractor.maps : buildTestAdt, convertAdt, TestTerrain;
    import dmangos.world.spells.auras : makeAura;
    import dmangos.world.core.config : WorldConfig;
    import dmangos.world.creatures.creature : CreatureSpawn;
    import dmangos.grid : cellKeyAt;
    import dmangos.world.session.inworld : ArrivalAction;
    import dmangos.world.objects.movement : MovementInfo, Position;
    import dmangos.world.character.player : DeathState;
    import dmangos.world.cluster.replication : encodeState;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.spells.ids : AuraType;
    import dmangos.world.core.terrain : pointAt;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.protocol.updatefields;

    // Rows 0-31: the open sea, 32-63 a lake, both 40 deep (to 100); 64-79 lava a yard deep; beyond, dry land at 60.
    const dir = buildPath(tempDir, imported!"std.format".format!"dmangos-environment-test-%s"(imported!"std.process".thisProcessID));
    scope (exit)
        rmdirRecurse(dir);
    mkdirRecurse(buildPath(dir, "maps"));
    TestTerrain land;
    land.height = (row, column) => 60.0f;
    land.areaId = (i, j) => zoneElwynn;
    foreach (i; 0 .. 10)
        foreach (j; 0 .. 16)
        {
            land.waterLevel[[i, j]] = i < 8 ? 100 : 61;
            if (i < 4)
                land.deepWater[[i, j]] = true;
            if (i >= 8)
                land.magma[[i, j]] = true;
        }
    string problem;
    const ushort[uint] flags = [zoneElwynn: exploreElwynn];
    write(buildPath(dir, "maps", "0004831.map"), convertAdt(buildTestAdt(land), flags, problem));

    auto db = newDatabase();
    auto context = newCreationContext(db, (ref WorldConfig c) { c.dataDir = dir; c.movementSpeedCheck = false; c.rateHealth = 0; });
    auto now = MonoTime.currTime;
    context.clock = () => now;
    Position at(float row, float z)
    {
        const p = pointAt(48, 31, row, 10);
        return Position(p[0], p[1], z, 0);
    }

    auto anduin = loggedIn(context, db, 7, "Anduin", at(100, 60));
    auto jaina = loggedIn(context, db, 8, "Jaina", at(101, 60));
    auto me = anduin.session.character;
    auto player = me.state;
    player.values.setMaxHealth(10_000u);
    player.values.setHealth(10_000u);
    anduin.read();
    jaina.read();

    void tick(int ms)
    {
        now += ms.msecs;
        anduin.session.update(ms.msecs);
    }

    void move(Opcode opcode, Position p, uint fallTime = 0)
    {
        anduin.move(opcode, p, fallTime);
        tick(100); // the liquid is looked at once a tenth of a second
    }

    // What the client was told of its timers: [type, remaining, duration, scale] of each start, or [type] of a stop.
    int[][] timers(const(ServerPacketRead)[] packets)
    {
        int[][] told;
        foreach (p; packets)
        {
            auto r = ByteReader(p.body_);
            if (p.opcode == Opcode.SMSG_START_MIRROR_TIMER)
                told ~= [r.read!int, r.read!int, r.read!int, r.read!int];
            else if (p.opcode == Opcode.SMSG_STOP_MIRROR_TIMER)
                told ~= [r.read!int];
        }
        return told;
    }

    // [type, damage] of each environmental damage log.
    uint[][] hurt(const(ServerPacketRead)[] packets)
    {
        uint[][] logs;
        foreach (p; packets)
            if (p.opcode == Opcode.SMSG_ENVIRONMENTALDAMAGELOG)
            {
                auto r = ByteReader(p.body_);
                assert(r.read!ulong == 7);
                logs ~= [uint(r.read!ubyte), r.read!uint];
            }
        return logs;
    }

    // Swimming at the lake's surface: no timer. Diving starts the client's breath timer.
    enum breathSeconds = byVersion!(60, 60, 180);
    enum breathMs = breathSeconds * 1000;
    move(Opcode.MSG_MOVE_HEARTBEAT, at(50, 99));
    assert(timers(anduin.read()) == []);
    move(Opcode.MSG_MOVE_HEARTBEAT, at(50, 90));
    assert(timers(anduin.read()) == [[1, breathMs, breathMs, -1]]);
    foreach (_; 0 .. breathSeconds - 1)
        tick(1000);
    assert(hurt(anduin.read()) == []);
    tick(1000);
    assert(hurt(anduin.read()) == [[1, 2000]], "drowning: a fifth of the health (and 0 to level - 1)");
    tick(1000);
    tick(1000);
    assert(hurt(anduin.read()) == [[1, 2000]], "every two seconds");
    assert(player.values.health == 6000);

    // Surfacing: the bar fills ten times as fast, and goes once full.
    move(Opcode.MSG_MOVE_HEARTBEAT, at(50, 99));
    assert(timers(anduin.read()) == [[1, 1000, breathMs, 10]], "a tick of it filled already");
    foreach (_; 0 .. breathSeconds / 10)
        tick(1000);
    assert(timers(anduin.read()) == [[1]]);

    // Water Breathing: no breath to hold.
    enum uint breathing = 91_101, slowFall = 91_102;
    with (context.worldData.spells)
    {
        byId[breathing] = testSpell(breathing, 6, 1, 0);
        byId.edit(breathing).casting.applyAuraName[0] = AuraType.waterBreathing;
        byId[slowFall] = testSpell(slowFall, 6, 1, 0);
        byId.edit(slowFall).casting.applyAuraName[0] = AuraType.featherFall;
    }
    auto waterBreathing = makeAura(context.worldData.spells.spell(breathing), 7, 1, -1, Yes.positive, [0, 0, 0]);
    me.auras.add(waterBreathing);
    move(Opcode.MSG_MOVE_HEARTBEAT, at(50, 90));
    foreach (_; 0 .. breathSeconds + 10)
        tick(1000);
    assert(timers(anduin.read()) == [] && player.values.health == 6000);
    me.auras.removeAura(waterBreathing);
    tick(100);
    assert(timers(anduin.read()) == [[1, breathMs, breathMs, -1]], "without it, the breath runs out again");
    move(Opcode.MSG_MOVE_HEARTBEAT, at(50, 99));
    anduin.read();

    // Out to sea: fatigue, then exhaustion like drowning. Back in the lake it fills again.
    move(Opcode.MSG_MOVE_HEARTBEAT, at(10, 99));
    assert(timers(anduin.read()) == [[0, 60_000, 60_000, -1]]);
    foreach (_; 0 .. 60)
        tick(1000);
    assert(hurt(anduin.read()) == [[0, 2000]], "exhausted");
    move(Opcode.MSG_MOVE_HEARTBEAT, at(50, 99));
    assert(timers(anduin.read()) == [[0, 1000, 60_000, 10]]);

    // Into the lava: a second, then 605 to 610 fire damage every two seconds; no bar.
    player.values.setHealth(10_000u);
    move(Opcode.MSG_MOVE_HEARTBEAT, at(70, 60.5f));
    tick(1000);
    auto burnt = anduin.read();
    assert(timers(burnt).filter!(t => t[0] == 3).array == []);
    auto lava = hurt(burnt);
    assert(lava.length == 1 && lava[0][0] == 3 && lava[0][1] >= 605 && lava[0][1] <= 610);
    tick(2000);
    assert(hurt(anduin.read()).length == 1);

    // On dry land, a fall of 50 yards: what it costs is told to Jaina too.
    move(Opcode.MSG_MOVE_HEARTBEAT, at(100, 60));
    player.values.setHealth(10_000u);
    anduin.read();
    jaina.read();
    move(Opcode.MSG_MOVE_JUMP, at(100, 110));
    move(Opcode.MSG_MOVE_FALL_LAND, at(100, 60), 3000);
    const fall = fallDamage(50, 0, 10_000, 1);
    assert(hurt(anduin.read()) == [[2, fall]] && player.values.health == 10_000 - fall);
    assert(opcodesOf(jaina.read()).canFind(Opcode.SMSG_ENVIRONMENTALDAMAGELOG));

    // Slow Fall: ordered, and no damage; when it ends the next fall starts where the player is.
    player.values.setHealth(10_000u);
    auto slow = makeAura(context.worldData.spells.spell(slowFall), 7, 1, -1, Yes.positive, [0, 0, 0]);
    me.auras.add(slow);
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_MOVE_FEATHER_FALL));
    move(Opcode.MSG_MOVE_JUMP, at(100, 110));
    move(Opcode.MSG_MOVE_FALL_LAND, at(100, 60), 3000);
    assert(hurt(anduin.read()) == []);
    move(Opcode.MSG_MOVE_JUMP, at(100, 110));
    me.auras.removeAura(slow);
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_MOVE_NORMAL_FALL));
    move(Opcode.MSG_MOVE_FALL_LAND, at(100, 60), 3000);
    assert(hurt(anduin.read()) == [[2, fall]], "50 yards from where it ended");

    // A fall that kills: dead, and its gear worn by a tenth.
    player.values.setHealth(100u);
    move(Opcode.MSG_MOVE_JUMP, at(100, 110));
    move(Opcode.MSG_MOVE_FALL_LAND, at(100, 60), 3000);
    const died = anduin.read();
    assert(hurt(died) == [[2, fall]] && player.deathState == DeathState.corpse);
    assert(opcodesOf(died).canFind(Opcode.SMSG_DURABILITY_DAMAGE_DEATH));

    // Drowned: the same tenth (it cost none; WoWWiki "Death": only PvP and self-inflicted deaths are free).
    me.death.bringBack(1);
    anduin.read();
    me.surroundings.environmentalDamage(EnvironmentalDamage.drowning, 10_000);
    assert(player.deathState == DeathState.corpse && opcodesOf(anduin.read()).canFind(Opcode.SMSG_DURABILITY_DAMAGE_DEATH));

    // Back to life, then under the world: dead at once (shown as a fall), and a ghost.
    me.death.bringBack(1);
    anduin.read();
    move(Opcode.MSG_MOVE_HEARTBEAT, at(100, -600));
    assert(hurt(anduin.read()) == [[2, 10_000]] && player.deathState == DeathState.ghost);

    // The other node carries on the same dive, including both client bars and their damage cadence.
    enum simultaneousTimers = 60;
    context.config.mirrorTimerBreathMax = simultaneousTimers;
    auto traveler = loggedIn(context, db, 9, "Uther", at(10, 90));
    auto diving = traveler.session.character;
    diving.surroundings.updateEnvironment();
    diving.surroundings.updateMirrorTimers(0.msecs);
    traveler.read();
    diving.surroundings.updateMirrorTimers(30.seconds);
    diving.surroundings.startFallAt(90);
    auto next = newCreationContext(db, (ref WorldConfig c) {
        c.dataDir = dir;
        c.rateHealth = 0;
        c.mirrorTimerBreathMax = simultaneousTimers;
    });
    auto relay = new TestPlayerRelay(context, next);
    const beside = at(10, 90);
    const markerSpawn = CreatureSpawn(9000555, creatureInnkeeper, 0, beside.x + 1, beside.y, beside.z);
    auto marker = next.creatureFactory.make(&markerSpawn);
    next.map(0).addObject(marker);
    context.map(0).replicaCreated(2, cellKeyAt(beside.x + 1, beside.y), marker.guid, encodeState(marker, 0));
    assert(diving.actAtReplica(marker.guid, ArrivalAction.init));
    assert(relay.remote !is null);
    assert(timers(traveler.read()) == [[0, 30_000, 60_000, -1], [1, 30_000, 60_000, -1]]);
    relay.remote.character.surroundings.updateMirrorTimers(29_999.msecs);
    assert(!opcodesOf(traveler.read()).canFind(Opcode.SMSG_ENVIRONMENTALDAMAGELOG));
    relay.remote.character.surroundings.updateMirrorTimers(1.msecs);
    assert(opcodesOf(traveler.read()).filter!(op => op == Opcode.SMSG_ENVIRONMENTALDAMAGELOG).array.length == 2,
        "fatigue and drowning run out at their original deadline");

    MovementInfo landing;
    landing.position = at(100, 60);
    relay.remote.character.surroundings.landed(landing);
    assert(opcodesOf(traveler.read()).canFind(Opcode.SMSG_ENVIRONMENTALDAMAGELOG),
        "landing uses the height carried from the old node");
}
