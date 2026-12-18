/**
 * Orders that change how a player moves, the client's acknowledgements of them, and what those who see
 * the player are told; mixed into `dmangos.world.character.Character`.
 *
 * The server never moves a player itself: it orders its client (`SMSG_FORCE_*_SPEED_CHANGE`,
 * `SMSG_FORCE_MOVE_ROOT`, `SMSG_MOVE_KNOCK_BACK`, `SMSG_MOVE_WATER_WALK`, `SMSG_MOVE_FEATHER_FALL`,
 * `SMSG_MOVE_SET_HOVER` and their opposites), each with the next number of the order counter, and the
 * client answers with an acknowledgement that carries its movement as it obeys. That answer, as in
 * CMaNGOS (`MovementHandler.cpp`), is taken like any move and shown to the others as
 * `MSG_MOVE_SET_*_SPEED`, `MSG_MOVE_ROOT` / `MSG_MOVE_UNROOT`, `MSG_MOVE_KNOCK_BACK`, `MSG_MOVE_WATER_WALK`,
 * `MSG_MOVE_FEATHER_FALL` or `MSG_MOVE_HOVER`, so that their clients move the player at its new speed,
 * stop it where it is rooted, and throw it as it is thrown.
 *
 * Speeds follow CMaNGOS's `Unit::UpdateSpeed` (`speedRate`): run speed by the strongest
 * `MOD_INCREASE_SPEED` on foot, or the strongest `MOD_INCREASE_MOUNTED_SPEED` mounted, times the greater
 * of the stacking `MOD_SPEED_ALWAYS` (`MOD_MOUNTED_SPEED_ALWAYS`) and the strongest
 * `MOD_SPEED_NOT_STACK` (`MOD_MOUNTED_SPEED_NOT_STACK`); swim speed by `MOD_INCREASE_SWIM_SPEED` alone;
 * run, run back and swim all slowed by the strongest `MOD_DECREASE_SPEED`, and run and swim capped by
 * `USE_NORMAL_MOVEMENT_SPEED`. A ghost runs and swims faster by its aura's spell (`ghostSpeed`), as the
 * ghost aura is applied by hand (`dmangos.world.character.death`).
 *
 * Water Walking (`WATER_WALK`, and every ghost), Slow Fall and Levitate (`FEATHER_FALL`) and `HOVER` are
 * ordered when the first aura of their kind begins and taken back when the last ends.
 */
module dmangos.world.character.moveorders;

import std.typecons : No, Yes;

import dmangos.bytes : ByteReader, ByteWriter;
import dmangos.world.spells.auras : AuraSet;
import dmangos.world.objects.movement : baseMoveSpeed, MovementInfo, MoveType;
import dmangos.protocol.opcodes : Opcode;
import dmangos.world.spells.ids : AuraType;

import dmangos.protocol.movement : forceSpeedChange, MoveOrder, movementOrder, moveTypeOfAck, rootRelayOpcode,
    speedAckOpcodes, speedRelayOpcode;
import dmangos.clientversion : isTbc, isWotlk;
import dmangos.protocol.movement : knockBackRelay, moveFlagRelay;
import dmangos.world.objects.movement : SpellPullMotion;

/**
 * A player's speed rate for `type` by its auras (CMaNGOS `Unit::UpdateSpeed`); `mounted`: it has a mount
 * (`UNIT_FIELD_MOUNTDISPLAYID`). The speed is the rate times `baseMoveSpeed`. Walking, swimming backwards and
 * turning are only ever 1 here: no aura changes them (CMaNGOS updates only run, run back and swim from auras).
 * `ridingFloor`: the least a mount's own running and flying increase may be (`ridingSkillFloor`).
 */
float speedRate(MoveType type, const ref AuraSet auras, bool mounted, int[2] ridingFloor = [0, 0])
{
    import std.algorithm.comparison : max;

    int main;
    float stack = 1, nonStack = 1;
    switch (type)
    {
    case MoveType.run:
        if (mounted)
        {
            main = max(auras.strongestIncrease(AuraType.modIncreaseMountedSpeed), ridingFloor[0]);
            stack = auras.multiplier(AuraType.modMountedSpeedAlways);
            nonStack = (100.0f + auras.strongestIncrease(AuraType.modMountedSpeedNotStack)) / 100.0f;
        }
        else
        {
            main = auras.strongestIncrease(AuraType.modIncreaseSpeed);
            stack = auras.multiplier(AuraType.modSpeedAlways);
            nonStack = (100.0f + auras.strongestIncrease(AuraType.modSpeedNotStack)) / 100.0f;
        }
        break;
    case MoveType.swim:
        main = auras.strongestIncrease(AuraType.modIncreaseSwimSpeed);
        break;
    static if (isTbc)
    {
    // 2.4.3: a flying mount's auras when mounted, flight form's otherwise (CMaNGOS-tbc `Unit::UpdateSpeed`)
    case MoveType.flight:
        if (mounted)
        {
            main = auras.strongestIncrease(AuraType.modFlightSpeedMounted);
            if (main) // (a flying mount)
                main = max(main, ridingFloor[1]);
            stack = auras.multiplier(AuraType.modFlightSpeedMountedStacking);
            nonStack = (100.0f + auras.strongestIncrease(AuraType.modFlightSpeedMountedNotStacking)) / 100.0f;
        }
        else
        {
            main = auras.strongestIncrease(AuraType.modFlightSpeed);
            stack = auras.multiplier(AuraType.modFlightSpeedStacking);
            nonStack = (100.0f + auras.strongestIncrease(AuraType.modFlightSpeedNotStacking)) / 100.0f;
        }
        break;
    }
    case MoveType.runBack:
        break;
    default:
        return 1;
    }
    const bonus = max(nonStack, stack);
    float rate = main ? bonus * (100.0f + main) / 100.0f : bonus;
    if (type == MoveType.run || type == MoveType.swim)
        if (const normal = auras.strongestIncrease(AuraType.useNormalMovementSpeed))
        {
            const cap = normal / baseMoveSpeed[type];
            if (rate > cap)
                rate = cap;
        }
    if (const slow = auras.strongestDecrease(AuraType.modDecreaseSpeed))
        rate *= (100.0f + slow) / 100.0f;
    static if (isWotlk) // (Ghost Wolf: "may not bring you below your normal movement speed")
        if (type == MoveType.run)
            rate = max(rate, auras.strongestIncrease(AuraType.modMinimumSpeed) / 100.0f);
    return max(rate, 0.01f);
}

/// The Riding skill (`SkillLine.dbc`).
enum uint ridingSkill = 762;

/**
 * 3.4.3's "Mount speed and ability now scale with player riding skill" (`classic_changes.riding_skill_mount_speed`):
 * the least increase, ground and flying, a mount gives at `skill` (Riding's ranks: Apprentice 75, 60%; Journeyman
 * 150, 100%; Expert 225, 150% flying; Artisan 300, 280% flying). A mount's own greater one (310%) stays.
 */
int[2] ridingSkillFloor(uint skill) pure nothrow @nogc @safe
{
    return [skill >= 150 ? 100 : skill >= 75 ? 60 : 0, skill >= 300 ? 280 : skill >= 225 ? 150 : 0];
}

unittest
{
    assert(ridingSkillFloor(0) == [0, 0] && ridingSkillFloor(75) == [60, 0] && ridingSkillFloor(225) == [100, 150]);
    assert(ridingSkillFloor(300) == [100, 280]);
}

unittest
{
    import dmangos.world.spells.auras : Aura, makeAura;
    import dmangos.world.spells : SpellInfo;
    import dmangos.world.spells.ids : SpellEffect;

    AuraSet auras;
    SpellInfo[] spells;
    void add(AuraType type, int amount)
    {
        SpellInfo s;
        s.id = cast(uint)(90_000 + spells.length);
        s.effect[0] = SpellEffect.applyAura;
        s.casting.applyAuraName[0] = type;
        spells ~= s;
        auras.list ~= makeAura(&spells[$ - 1], 1, 60, -1, (amount > 0) ? Yes.positive : No.positive, [amount, 0, 0]);
    }

    spells.reserve(16); // the auras point into it
    bool rate(MoveType type, bool mounted, float expected)
    {
        import std.math : isClose;

        return isClose(speedRate(type, auras, mounted), expected);
    }

    assert(rate(MoveType.run, false, 1) && rate(MoveType.walk, false, 1));
    add(AuraType.modIncreaseSpeed, 70);         // Sprint
    add(AuraType.modIncreaseSpeed, 30);         // Aspect of the Cheetah: only the strongest
    add(AuraType.modIncreaseMountedSpeed, 60);  // a horse
    assert(rate(MoveType.run, false, 1.7f), "on foot: Sprint");
    assert(rate(MoveType.run, true, 1.6f), "mounted: the mount alone");
    assert(rate(MoveType.swim, false, 1), "swimming: neither");
    add(AuraType.modMountedSpeedAlways, 10);    // Riding Crop / Mithril Spurs
    assert(rate(MoveType.run, true, 1.1f * 1.6f));
    add(AuraType.modSpeedNotStack, 8);          // Minor Speed: the greater of it and the stacking kind
    assert(rate(MoveType.run, false, 1.08f * 1.7f));
    add(AuraType.modDecreaseSpeed, -50);        // a snare: running back too
    assert(rate(MoveType.runBack, false, 0.5f));
    assert(rate(MoveType.run, false, 1.08f * 1.7f * 0.5f));
    add(AuraType.modDecreaseSpeed, -100);
    assert(speedRate(MoveType.swim, auras, false) == 0.01f, "never quite nothing");
}

/// `CMSG_FORCE_MOVE_ROOT_ACK`, `CMSG_FORCE_MOVE_UNROOT_ACK`, `CMSG_MOVE_KNOCK_BACK_ACK`: whose, the order's number, the movement.
struct ClientMoveAck
{
    ulong guid;
    uint counter;
    MovementInfo movement;

    ///
    static ClientMoveAck read(ref ByteReader r)
    {
        ClientMoveAck ack;
        static if (isWotlk)
            ack.guid = r.readPackedGuid(); // 3.3.5a: packed (`CGUnit_C::BuildMovementUpdate`)
        else
            ack.guid = r.read!ulong;
        ack.counter = r.read!uint;
        ack.movement = MovementInfo.read(r);
        return ack;
    }
}

/// `CMSG_FORCE_*_SPEED_CHANGE_ACK`: as `ClientMoveAck`, and the speed the client now moves at.
struct ClientSpeedAck
{
    ClientMoveAck ack;
    float speed = 0;

    ///
    static ClientSpeedAck read(ref ByteReader r)
    {
        auto ack = ClientMoveAck.read(r);
        return ClientSpeedAck(ack, r.read!float);
    }
}

/// `CMSG_MOVE_WATER_WALK_ACK`, `CMSG_MOVE_FEATHER_FALL_ACK`, `CMSG_MOVE_HOVER_ACK`: as `ClientMoveAck`, and whether it was set.
struct ClientMoveFlagAck
{
    ClientMoveAck ack;
    uint applied;

    ///
    static ClientMoveFlagAck read(ref ByteReader r)
    {
        auto ack = ClientMoveAck.read(r);
        return ClientMoveFlagAck(ack, r.read!uint);
    }
}

unittest
{
    import dmangos.world.objects.movement : Position;

    MovementInfo m;
    m.position = Position(1, 2, 3, 0);
    ByteWriter w;
    w.put(7UL);
    w.put(4u);
    m.write(w);
    w.put(10.5f);
    auto r = ByteReader(w.data);
    const ack = ClientSpeedAck.read(r);
    assert(r.empty && ack.ack.guid == 7 && ack.ack.counter == 4 && ack.ack.movement == m && ack.speed == 10.5f);
    assert(moveTypeOfAck(Opcode.CMSG_FORCE_RUN_BACK_SPEED_CHANGE_ACK) == MoveType.runBack);
    assert(speedAckOpcodes.length == MoveType.max + 1);
}

/// See the module documentation.
final class MoveOrders
{
    import dmangos.world.session.movementhandlers : PlayerMovement;
    import dmangos.world.character.environment : Surroundings;
    import dmangos.world.character.roles : peer, PlayerSelf;
    import dmangos.world.character : Character;
    import dmangos.world.session : Handles, WorldState;

    private PlayerSelf me;
    // The player's other parts it calls (`handPeers`).
    @peer private
    {
        PlayerMovement movement;
        Surroundings surroundings;
    }

    package(dmangos.world) uint counter; /// the number of the next movement order (its client acknowledges each, `MSG_MOVE_TELEPORT_ACK` among them)
    package(dmangos.world) SpellPullMotion spellPull; /// a spell's pull under way

    // Classic rules (`dmangos.world.core.classicchanges`): whether a flying mount only runs where the player is, and
    // the least increases its riding skill gives a mount (`ridingSkillFloor`).
    private bool delegate() flightGrounded;
    private int[2] delegate() ridingFloor;

    ///
    this(Character me, bool delegate() flightGrounded = null, int[2] delegate() ridingFloor = null)
    {
        this.me = me;
        this.flightGrounded = flightGrounded;
        this.ridingFloor = ridingFloor;
    }

    import std.math : abs;
    import dmangos.log;
    import dmangos.world.character.moveorders;
    import dmangos.world.objects.movement : baseMoveSpeed, MovementFlags, MoveType;
    import dmangos.protocol.opcodes : Opcode;
    import dmangos.world.character.player : DeathState, PlayerFlags;
    import dmangos.world.spells.ids : AuraType;
    import dmangos.protocol.updatefields : PLAYER_FLAGS, UNIT_FIELD_MOUNTDISPLAYID;

    private
    {
        uint[MoveType.max + 1] pendingSpeedAcks; // speed orders not yet acknowledged, by kind
        bool waterWalking, featherFalling, hovering, flyable; // as last ordered
    }

    /// 2.4.3, for testing: flying allowed anywhere (`.cheat fly`), and the flight speed (`.cheat flyspeed`; 0: its own).
    package(dmangos.world) bool flyCheat;
    /// ditto
    package(dmangos.world) float flightSpeedCheat = 0;

    /// An order that names the player and counts (water walk, ...), chosen at run time.
    private void sendCountedOrder(MoveOrder order)
    {
        me.deliver(movementOrder(order, me.state.guid, counter++));
    }

    /// `SMSG_FORCE_*_SPEED_CHANGE`: the player's speed for one kind of movement, which its client acknowledges.
    package void forceSpeed(MoveType type, float speed)
    {
        me.state.speeds[type] = speed;
        ++pendingSpeedAcks[type];
        me.deliver(forceSpeedChange(type, me.state.guid, counter++, speed));
        movement.resetMovementCheck();
    }

    /// A ghost's run and swim speed factors, from its aura's spell (`dmangos.world.character.death`: `ghostSpeeds`).
    package(dmangos.world) float[2] ghostSpeeds = [1, 1];

    // The ghost's factor for `type`: swimming its swim factor, backwards none, the rest its run factor.
    private float ghostSpeed(MoveType type)
    {
        if (me.state.deathState != DeathState.ghost || type == MoveType.runBack)
            return 1;
        return ghostSpeeds[type == MoveType.swim ? 1 : 0];
    }

    /// Run, run back and swim speeds by the player's auras and mount (`speedRate`), and its being a ghost; each changed one ordered.
    package(dmangos.world) void refreshSpeeds()
    {
        const mounted = me.state.values.get!UNIT_FIELD_MOUNTDISPLAYID != 0;
        static if (isTbc)
            enum speedTypes = [MoveType.run, MoveType.runBack, MoveType.swim, MoveType.flight];
        else
            enum speedTypes = [MoveType.run, MoveType.runBack, MoveType.swim];
        const int[2] floor = mounted && ridingFloor !is null ? ridingFloor() : [0, 0];
        foreach (type; speedTypes)
        {
            auto speed = baseMoveSpeed[type] * speedRate(type, me.state.auras, mounted, floor) * ghostSpeed(type);
            static if (isTbc)
                if (type == MoveType.flight && flightSpeedCheat > 0)
                    speed = flightSpeedCheat;
            if (speed != me.state.speeds[type])
                forceSpeed(type, speed);
        }
    }

    /**
     * Water walking (a `WATER_WALK` aura, or a ghost), slow fall (`FEATHER_FALL`) and hover (`HOVER`): each ordered
     * when it begins and taken back when it ends (CMaNGOS `Unit::SetWaterWalk`, `SetFeatherFall`, `SetHover`).
     * The end of a slow fall starts the next fall where the player is.
     */
    package(dmangos.world) void refreshMovementAuras()
    {
        const ghost = me.state.values.hasAnyFlag!PLAYER_FLAGS(PlayerFlags.ghost);
        const walk = ghost || me.state.auras.has(AuraType.waterWalk);
        if (walk != waterWalking)
        {
            waterWalking = walk;
            sendCountedOrder(walk ? MoveOrder.waterWalk : MoveOrder.landWalk);
        }
        const feather = me.state.auras.has(AuraType.featherFall);
        if (feather != featherFalling)
        {
            featherFalling = feather;
            sendCountedOrder(feather ? MoveOrder.featherFall : MoveOrder.normalFall);
            if (!feather)
                surroundings.startFallAt(me.state.position.z);
        }
        const hover = me.state.auras.has(AuraType.hover);
        if (hover != hovering)
        {
            hovering = hover;
            sendCountedOrder(hover ? MoveOrder.hover : MoveOrder.unhover);
        }
        // 2.4.3: flying, by the fly aura (flight form) or a flying mount's speed (CMaNGOS-tbc
        // `HandleAuraModIncreaseFlightSpeed`: `SetCanFly`)
        static if (isTbc)
        {
            const fly = flyCheat || ((me.state.auras.has(AuraType.fly)
                || me.state.auras.has(AuraType.modFlightSpeedMounted)) && !(flightGrounded !is null && flightGrounded()));
            if (fly != flyable)
            {
                flyable = fly;
                sendCountedOrder(fly ? MoveOrder.canFly : MoveOrder.cantFly);
            }
        }
    }

    /**
     * The client moves at a new speed (CMaNGOS `HandleForceSpeedChangeAckOpcodes`): its move is taken, and those
     * who see it are told the speed. Of several orders of one kind only the last is checked against the speed
     * the server keeps; a client that disagrees is logged (CMaNGOS kicks one that is faster).
     */
    @Handles(speedAckOpcodes, WorldState.inWorld)
    void handleForceSpeedChangeAck(const ClientSpeedAck answer, Opcode opcode)
    {
        const type = moveTypeOfAck(opcode);
        const ack = &answer.ack;
        if (ack.guid != me.state.guid || !movement.takeMovement(ack.movement, opcode))
            return;
        ByteWriter speed;
        speed.put(answer.speed);
        movement.relayMovement(speedRelayOpcode(type), ack.movement, speed.data);
        movement.movedOn(ack.movement, opcode);
        if (me.state is null)
            return;
        if (pendingSpeedAcks[type] > 0 && --pendingSpeedAcks[type] > 0)
            return;
        if (!ack.movement.has(MovementFlags.onTransport) && abs(me.state.speeds[type] - answer.speed) > 0.01f)
            warning!"%s: '%s' acknowledged %s speed %.2f, but it is %.2f"(me.remoteAddress, me.state.name, type,
                answer.speed, me.state.speeds[type]);
    }

    /// Rooted or free (CMaNGOS `HandleMoveRootAck`): those who see the player stop it where it is, or let it go.
    @Handles([Opcode.CMSG_FORCE_MOVE_ROOT_ACK, Opcode.CMSG_FORCE_MOVE_UNROOT_ACK], WorldState.inWorld)
    void handleMoveRootAck(const ClientMoveAck ack, Opcode opcode)
    {
        const unroot = opcode == Opcode.CMSG_FORCE_MOVE_UNROOT_ACK;
        // Only a change: freed while not rooted, or rooted while already, is nothing to show.
        if (ack.guid != me.state.guid || me.state.movement.has(MovementFlags.root) != unroot)
            return;
        if (!movement.takeMovement(ack.movement, opcode))
            return;
        movement.relayMovement(rootRelayOpcode(!unroot), ack.movement);
        movement.movedOn(ack.movement, opcode);
    }

    /// Thrown (CMaNGOS `HandleMoveKnockBackAck`): those who see the player see it fly, its launch after the move.
    @Handles(Opcode.CMSG_MOVE_KNOCK_BACK_ACK, WorldState.inWorld)
    void handleMoveKnockBackAck(const ClientMoveAck ack)
    {
        if (ack.guid != me.state.guid || !movement.takeMovement(ack.movement, Opcode.CMSG_MOVE_KNOCK_BACK_ACK))
            return;
        if (spellPull.speed > 0 && ack.counter == spellPull.order)
            spellPull.acknowledged = true;
        const m = &ack.movement;
        ByteWriter launch;
        launch.put(m.jumpCos);
        launch.put(m.jumpSin);
        launch.put(m.jumpXySpeed);
        launch.put(m.jumpVelocity);
        movement.relayMovement(knockBackRelay, ack.movement, launch.data);
        movement.movedOn(ack.movement, Opcode.CMSG_MOVE_KNOCK_BACK_ACK);
    }

    /// Water walking, slow fall or hover on or off (CMaNGOS `HandleMoveFlagChangeOpcode`): shown with the move.
    @Handles([Opcode.CMSG_MOVE_WATER_WALK_ACK, Opcode.CMSG_MOVE_FEATHER_FALL_ACK, Opcode.CMSG_MOVE_HOVER_ACK,
        Opcode.CMSG_MOVE_SET_CAN_FLY_ACK], WorldState.inWorld)
    void handleMoveFlagAck(const ClientMoveFlagAck answer, Opcode opcode)
    {
        const ack = &answer.ack;
        if (ack.guid != me.state.guid || !movement.takeMovement(ack.movement, opcode))
            return;
        movement.relayMovement(moveFlagRelay(opcode), ack.movement);
        movement.movedOn(ack.movement, opcode);
    }
}

/**
 * Speeds by aura and mount, ordered to the player and shown to Jaina once acknowledged; root, knockback and
 * water walking likewise.
 */
unittest
{
    import dmangos.world.spells.auras : makeAura;
    import dmangos.world.objects.movement : MovementFlags, MovementInfo, Position;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.spells.ids : SpellEffect;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.protocol.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
    auto jaina = loggedIn(context, db, 8, "Jaina", Position(-8940, -132, 83.5f));
    auto me = anduin.session.character;
    auto player = me.state;
    anduin.read();
    jaina.read();

    enum uint sprint = 91_201, snare = 91_202, horse = 91_203, waterWalking = 91_204;
    with (context.worldData.spells)
    {
        byId[sprint] = testSpell(sprint, 6, 1, 50);
        byId.edit(sprint).casting.applyAuraName[0] = AuraType.modIncreaseSpeed;
        byId[snare] = testSpell(snare, 6, 1, -50);
        byId.edit(snare).casting.applyAuraName[0] = AuraType.modDecreaseSpeed;
        byId[horse] = testSpell(horse, 6, 1, 0);
        byId.edit(horse).casting.applyAuraName[0] = AuraType.mounted;
        byId.edit(horse).miscValue[0] = creatureInnkeeper; // any creature: its model is the mount's
        byId.edit(horse).effect[1] = SpellEffect.applyAura;
        byId.edit(horse).casting.applyAuraName[1] = AuraType.modIncreaseMountedSpeed;
        byId[waterWalking] = testSpell(waterWalking, 6, 1, 0);
        byId.edit(waterWalking).casting.applyAuraName[0] = AuraType.waterWalk;
    }
    auto aura(uint spell, int amount, int second = 0)
    {
        return makeAura(context.worldData.spells.spell(spell), 7, 1, -1, (amount >= 0) ? Yes.positive : No.positive, [amount, second, 0]);
    }

    // [order counter, speed] of each speed order of `opcode`.
    float[][] ordered(const(ServerPacketRead)[] packets, Opcode opcode)
    {
        float[][] found;
        foreach (p; packets)
            if (p.opcode == opcode)
            {
                auto r = ByteReader(p.body_);
                assert(r.readPackedGuid() == 7);
                found ~= [float(r.read!uint), r.read!float];
            }
        return found;
    }

    ubyte[] ack(uint counter, uint flags = 0, const(ubyte)[] tail = null)
    {
        MovementInfo m;
        m.flags = flags;
        m.position = player.position;
        ByteWriter w;
        w.put(7UL);
        w.put(counter);
        m.write(w);
        w.putBytes(tail);
        return w.data.dup;
    }

    // What Jaina was told but the object updates (Anduin's aura slots).
    ushort[] told()
    {
        import std.algorithm.iteration : filter;
        import std.array : array;

        return opcodesOf(jaina.read()).filter!(o => o != Opcode.SMSG_UPDATE_OBJECT
            && o != Opcode.SMSG_COMPRESSED_UPDATE_OBJECT).array;
    }

    ubyte[] floats(float[] values...)
    {
        ByteWriter w;
        foreach (v; values)
            w.put(v);
        return w.data.dup;
    }

    // Sprint: the run speed ordered; Jaina sees nothing until the client has it.
    auto running = aura(sprint, 50);
    me.auras.add(running);
    const sprinting = ordered(anduin.read(), Opcode.SMSG_FORCE_RUN_SPEED_CHANGE);
    assert(sprinting.length == 1 && sprinting[0][1] == 10.5f && told() == []);
    anduin.write(Opcode.CMSG_FORCE_RUN_SPEED_CHANGE_ACK, ack(cast(uint) sprinting[0][0], 0, floats(10.5f)));
    auto seen = jaina.read();
    assert(opcodesOf(seen) == [Opcode.MSG_MOVE_SET_RUN_SPEED], "the speed, as the client has it");
    auto r = ByteReader(seen[0].body_);
    assert(r.readPackedGuid() == 7);
    MovementInfo.read(r);
    assert(r.read!float == 10.5f && r.empty);

    // A snare: running back and swimming slowed too.
    auto slowed = aura(snare, -50);
    me.auras.add(slowed);
    auto orders = anduin.read();
    assert(ordered(orders, Opcode.SMSG_FORCE_RUN_SPEED_CHANGE)[0][1] == 5.25f);
    assert(ordered(orders, Opcode.SMSG_FORCE_RUN_BACK_SPEED_CHANGE)[0][1] == 2.25f);
    assert(ordered(orders, Opcode.SMSG_FORCE_SWIM_SPEED_CHANGE).length == 1);
    me.auras.removeAura(slowed);
    anduin.read();

    // Mounted: the mount's speed, not Sprint's; dismounted, Sprint's again.
    auto mount = aura(horse, 0, 60);
    me.auras.add(mount);
    assert(player.values.get!UNIT_FIELD_MOUNTDISPLAYID != 0);
    assert(ordered(anduin.read(), Opcode.SMSG_FORCE_RUN_SPEED_CHANGE)[0][1] == 7.0f * 1.6f);
    me.auras.removeAura(mount);
    assert(ordered(anduin.read(), Opcode.SMSG_FORCE_RUN_SPEED_CHANGE)[0][1] == 10.5f);
    me.auras.removeAura(running);
    assert(ordered(anduin.read(), Opcode.SMSG_FORCE_RUN_SPEED_CHANGE)[0][1] == 7.0f);

    // Rooted: shown once the client is; again is nothing new; freed.
    anduin.write(Opcode.CMSG_FORCE_MOVE_ROOT_ACK, ack(20, MovementFlags.root));
    assert(told() == [Opcode.MSG_MOVE_ROOT]);
    anduin.write(Opcode.CMSG_FORCE_MOVE_ROOT_ACK, ack(21, MovementFlags.root));
    assert(told() == []);
    anduin.write(Opcode.CMSG_FORCE_MOVE_UNROOT_ACK, ack(22));
    assert(told() == [Opcode.MSG_MOVE_UNROOT]);

    // Knocked back: upwards is negative, as the client counts it; Jaina sees the launch after the move.
    me.knockedBack(Position(-8960, -132.49f, 83.53f), 10, 5);
    auto knock = anduin.read();
    assert(opcodesOf(knock) == [Opcode.SMSG_MOVE_KNOCK_BACK]);
    r = ByteReader(knock[0].body_);
    r.readPackedGuid();
    r.read!uint;
    r.read!float;
    r.read!float;
    assert(r.read!float == 10 && r.read!float == -5);
    MovementInfo thrown;
    thrown.flags = MovementFlags.jumping;
    thrown.position = player.position;
    thrown.jumpVelocity = -5;
    thrown.jumpCos = 1;
    thrown.jumpXySpeed = 10;
    ByteWriter knockAck;
    knockAck.put(7UL);
    knockAck.put(23u);
    thrown.write(knockAck);
    anduin.write(Opcode.CMSG_MOVE_KNOCK_BACK_ACK, knockAck.data);
    seen = jaina.read();
    assert(opcodesOf(seen) == [Opcode.MSG_MOVE_KNOCK_BACK]);
    r = ByteReader(seen[0].body_);
    r.readPackedGuid();
    assert(MovementInfo.read(r).jumpVelocity == -5);
    assert(r.read!float == 1 && r.read!float == 0 && r.read!float == 10 && r.read!float == -5 && r.empty);

    // Water Walking: ordered, shown once acknowledged, taken back when the aura ends.
    auto walking = aura(waterWalking, 0);
    me.auras.add(walking);
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_MOVE_WATER_WALK));
    enum uint waterWalkFlag = 0x10000000; // MOVEFLAG_WATERWALKING
    anduin.write(Opcode.CMSG_MOVE_WATER_WALK_ACK, ack(24, waterWalkFlag, floats(1)));
    assert(told() == [Opcode.MSG_MOVE_WATER_WALK]);
    me.auras.removeAura(walking);
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_MOVE_LAND_WALK));
}

// The faster movement is allowed only along an acknowledged pull's path, while that pull is active.
unittest
{
    import core.time : MonoTime, msecs;
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.world.core.config : WorldConfig;
    import dmangos.world.objects.movement : MovementFlags, Position;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    enum Report { onPath, unacknowledged, offPath, expired }
    foreach (knockback; [false, true])
    foreach (report; [Report.onPath, Report.unacknowledged, Report.offPath, Report.expired])
    {
        auto db = newDatabase();
        auto world = newCreationContext(db, (ref WorldConfig config) { config.movementSpeedSlack = 1; });
        auto now = MonoTime.currTime;
        world.clock = () => now;
        const start = Position(-8950, -140, 84, 0);
        auto client = loggedIn(world, db, 7, "Anduin", start, AccountLevel.player);
        auto me = client.session.character;
        Position goal = start;
        goal.x += 40;
        client.read();
        if (knockback)
            me.knockedBack(Position(start.x - 10, start.y, start.z), 30, 5);
        else
            me.pulledToward(goal, 1, 30);
        assert(me.moveOrders.spellPull.speed == 30);
        if (report != Report.unacknowledged)
        {
            MovementInfo launch;
            launch.position = start;
            launch.flags = MovementFlags.jumping;
            ByteWriter ack;
            ack.put(me.state.guid);
            ack.put(me.moveOrders.spellPull.order);
            launch.write(ack);
            client.write(Opcode.CMSG_MOVE_KNOCK_BACK_ACK, ack.data);
            assert(me.moveOrders.spellPull.acknowledged);
        }
        now += (report == Report.expired ? 2500 : 600).msecs;
        MovementInfo move;
        move.position = start;
        move.position.x += report == Report.expired ? 40 : 18;
        if (report == Report.offPath)
            move.position.y += 15;
        move.flags = MovementFlags.jumping;
        assert(me.movement.takeMovement(move, Opcode.MSG_MOVE_HEARTBEAT) == (report == Report.onPath));
    }

    auto db = newDatabase();
    auto world = newCreationContext(db, (ref WorldConfig config) {
        config.movementSpeedTolerance = 1;
        config.movementSpeedSlack = 0;
    });
    auto now = MonoTime.currTime;
    world.clock = () => now;
    const start = Position(-8950, -140, 84, 0);
    auto client = loggedIn(world, db, 7, "Anduin", start, AccountLevel.player);
    auto me = client.session.character;
    me.state.speeds[MoveType.run] = 14;
    now += 1000.msecs;
    MovementInfo move;
    move.position = Position(start.x + 12, start.y, start.z);
    assert(me.movement.takeMovement(move, Opcode.MSG_MOVE_HEARTBEAT));
    move.position.x = start.x + 15;
    assert(!me.movement.takeMovement(move, Opcode.MSG_MOVE_HEARTBEAT));
}
