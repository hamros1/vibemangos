/**
 * Duels: the request, the countdown, the flag's distance, and the end. Mixed into
 * `dmangos.world.character.Character`.
 *
 * The Duel spell at another player plants a flag between them and asks the other; accepted, both
 * count down 3 seconds and are then enemies of each other (`PLAYER_DUEL_TEAM` 1 and 2 with the same
 * `PLAYER_DUEL_ARBITER`), in melee and with spells. Whoever would fall to the other's blow is left
 * with 1 health and loses (and begs); one who stays more than 50 yards from the flag for 10 seconds
 * flees and loses; declining, logging out or teleporting ends it. Everyone around hears who won.
 */
module dmangos.world.combat.duelhandlers;

import std.typecons : Flag, No, Yes;
import dmangos.protocol.chat : ServerEmote;
import dmangos.protocol.duel : duelComplete, duelCountdown, duelInBounds, duelOutOfBounds, duelRequested, duelWinner;
import dmangos.protocol.packet : packet;
import dmangos.clientversion : isWotlk;
import dmangos.world.character.achievements : CriteriaType;

/// How a duel ended.
enum DuelEnd : ubyte
{
    interrupted = 0,
    won = 1,
    fled = 2,
}

/// The duel flag (`gameobject_template` 21680), the Duel spell's `EffectMiscValue`.
enum uint duelFlagEntry = 21680;

/// One side of a duel.
final class DuelState
{
    ulong initiator;
    ulong opponent;
    ulong arbiter;     /// the flag's guid
    float[3] flagAt;   /// where the flag stands
    long startTimer;   /// when it was accepted (Unix time); 0 before or once it has begun
    long startTime;    /// when it began; 0 before
    long outOfBound;   /// since when this side is too far from the flag; 0 if it is not
    bool toTheDeath;   /// a Mak'gora (Hardcore's duel to the death): its last blow kills
    bool agreed;       /// a Mak'gora's: the one asked typed "I Agree" (`dmangos.world.gm.hardcore`)
}

/// See the module documentation.
final class Dueling
{
    import dmangos.world.combat.combathandlers : Melee;
    import dmangos.world.spells.aurahandlers : PlayerAuras;
    import dmangos.world.character.roles : peer, ConnectedPlayer;
    import dmangos.world.character : Character, PlayerDirectory;
    import dmangos.world.session : Handles, WorldState;

    import dmangos.world.core.worldenvironment : WorldEnvironment;

    private ConnectedPlayer me;
    private Character character; // the whole player, for what takes it
    // The player's other parts it calls (`handPeers`).
    @peer private
    {
        PlayerAuras auras;
        Melee melee;
    }

    private WorldEnvironment env;

    private PlayerDirectory players;

    ///
    this(Character me, WorldEnvironment env, PlayerDirectory players)
    {
        this.me = me;
        this.character = me;
        this.env = env;
        this.players = players;
    }

    import dmangos.bytes : ByteReader;
    import dmangos.log : info;
    import dmangos.world.combat.duelhandlers;
    import dmangos.world.objects.gameobject : GameObject, GameObjectSpawn;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.protocol.opcodes;
    import dmangos.protocol.updatefields;

package(dmangos.world):
    DuelState duel; // this player's side of its duel, while one is asked or on

    /// The other duelist's session, while a duel is asked or on.
    Dueling opponent()
    {
        if (duel is null)
            return null;
        auto other = players.onlinePlayer(duel.opponent);
        return other is null || other.dueling.duel is null || other.state is null ? null : other.dueling;
    }

    /**
     * `side`'s pet and guardians carry its duel (its team and flag) for the relations, so that they fight its opponent
     * and are fought by it as `side` is (audit 2026-12-01, R12).
     */
    package(dmangos.world) static void duelToCreatures(Character side)
    {
        import dmangos.protocol.updatefields : PLAYER_DUEL_ARBITER, PLAYER_DUEL_TEAM;

        if (side is null || side.state is null)
            return;
        const team = side.state.values.get!PLAYER_DUEL_TEAM, arbiter = side.state.values.get!PLAYER_DUEL_ARBITER;
        if (auto pet = side.pets.ownPet)
        {
            pet.controllerDuelTeam = team;
            pet.controllerDuelArbiter = arbiter;
        }
        foreach (guardian; side.guardians.ownGuardians())
        {
            guardian.controllerDuelTeam = team;
            guardian.controllerDuelArbiter = arbiter;
        }
    }

    /// Whether this player's duel is a Mak'gora (a duel to the death).
    package(dmangos.world) bool toTheDeath()
    {
        return duel !is null && duel.toTheDeath;
    }

    /// Whether this player is in a duel that has begun.
    package(dmangos.world) bool inDuel()
    {
        return duel !is null && duel.startTime != 0;
    }

    /// Whether this player is in a duel that has begun with `guid`.
    package(dmangos.world) bool duelingWith(ulong guid)
    {
        return duel !is null && duel.startTime != 0 && duel.opponent == guid;
    }

    /**
     * The Duel spell's effect: a flag midway between the two, the request to both, and each one's side
     * of the duel.
     */
    package(dmangos.world) void startDuel(ulong target, bool toTheDeath = false)
    {
        auto other = players.onlinePlayer(target);
        if (other is null || other is character || other.state is null || other.map !is me.map)
            return;
        if (duel !is null || other.dueling.duel !is null)
            return;
        const a = me.state.position, b = other.state.position;
        const at = [(a.x + b.x) / 2, (a.y + b.y) / 2, a.z];
        import core.atomic : atomicOp;

        static shared uint flags; // one count for the node, whichever thread the duel is on
        const spawnGuid = (uint(env.node) << 20) | (0x80000 + (atomicOp!"+="(flags, 1) & 0x7FFFF));
        ulong arbiter = makeGuid(HighGuid.gameObject, duelFlagEntry, spawnGuid);
        if (auto template_ = duelFlagEntry in env.worldData.gameObjectTemplates)
        {
            auto spawn = GameObjectSpawn(spawnGuid, duelFlagEntry, me.state.mapId, at[0], at[1], at[2],
                a.orientation);
            auto flag = new GameObject(spawn, template_);
            flag.values.set!GAMEOBJECT_FACTION(me.state.values.factionTemplate);
            flag.values.set!GAMEOBJECT_LEVEL(me.state.level + 1);
            flag.values.clearChanges();
            arbiter = flag.guid;
            me.map.addObject(flag);
        }
        const requested = duelRequested(arbiter, me.state.guid);
        me.deliver(requested);
        other.deliver(requested);
        foreach (pair; [[character, other], [other, character]])
        {
            auto side = pair[0], against = pair[1];
            auto state = new DuelState;
            state.initiator = me.state.guid;
            state.opponent = against.state.guid;
            state.arbiter = arbiter;
            state.flagAt = at;
            state.toTheDeath = toTheDeath;
            side.dueling.duel = state;
            side.state.values.set!PLAYER_DUEL_ARBITER(arbiter);
            side.flushPlayerChanges();
            duelToCreatures(side);
        }
    }

    /// The one asked accepts; both count down 3 seconds.
    @Handles(Opcode.CMSG_DUEL_ACCEPTED, WorldState.inWorld)
    void handleDuelAccepted()
    {
        auto other = opponent();
        if (other is null || duel.initiator == me.state.guid)
            return;
        if (duel.startTimer || duel.startTime || other.duel.startTimer || other.duel.startTime)
            return;
        if (duel.toTheDeath && !duel.agreed) // (Mak'gora: "type 'I Agree' to begin", Blizzard 2023-06-28)
        {
            import dmangos.protocol.chat : chatPacket;
            import dmangos.world.social.chatstyle : ChatColor, systemChatText;

            return me.deliver(chatPacket(ChatType.CHAT_MSG_SYSTEM, Language.LANG_UNIVERSAL, 0, systemChatText(
                "Death in a Mak'gora is permanent. Type /makgora I Agree to accept.", ChatColor.softRed)));
        }
        const now = env.unixTime;
        duel.startTimer = other.duel.startTimer = now;
        const countdown = duelCountdown(3000);
        me.deliver(countdown);
        other.me.deliver(countdown);
    }

    /// Declined (or, once begun, given up: lost).
    @Handles(Opcode.CMSG_DUEL_CANCELLED, WorldState.inWorld)
    void handleDuelCancelled()
    {
        auto other = opponent();
        if (other is null)
            return;
        if (duel.startTime)
        {
            melee.stop(No.clientInitiated);
            other.melee.stop(No.clientInitiated);
            beg();
            return end(DuelEnd.won);
        }
        end(DuelEnd.interrupted);
    }

    /// The duel each tick: it begins 3 seconds after it was accepted; the flag's distance is watched.
    void update()
    {
        if (duel is null)
            return;
        const now = env.unixTime;
        // The countdown over, by the initiator's side: the teams are set, and the duel is on.
        if (duel.startTimer && now >= duel.startTimer + 3 && duel.initiator == me.state.guid)
            if (auto other = opponent())
            {
                me.state.values.set!PLAYER_DUEL_TEAM(1u);
                other.me.state.values.set!PLAYER_DUEL_TEAM(2u);
                duelToCreatures(character);
                duelToCreatures(other.character);
                duel.startTimer = other.duel.startTimer = 0;
                duel.startTime = other.duel.startTime = now;
                me.flushPlayerChanges();
                other.me.flushPlayerChanges();
            }
        if (duel is null || duel.startTime == 0)
            return;
        // The flag's distance: 50 yards out, 10 seconds to come within 40 again.
        const p = me.state.position;
        const d2 = (p.x - duel.flagAt[0]) ^^ 2 + (p.y - duel.flagAt[1]) ^^ 2 + (p.z - duel.flagAt[2]) ^^ 2;
        if (duel.outOfBound == 0)
        {
            if (d2 > 50 ^^ 2)
            {
                duel.outOfBound = now;
                me.deliver(duelOutOfBounds());
            }
        }
        else if (d2 <= 40 ^^ 2)
        {
            duel.outOfBound = 0;
            me.deliver(duelInBounds());
        }
        else if (now >= duel.outOfBound + 10)
            end(DuelEnd.fled);
    }

    /// `EMOTE_ONESHOT_BEG` (spell 7267's): the loser begs.
    void beg()
    {
        enum uint emoteBeg = 20;
        me.map.sendToWatchers(character, packet(ServerEmote(emoteBeg, me.state.guid)), Yes.includeSelf);
    }

    /**
     * The opponent's blow would have killed this player in the duel: it keeps 1 health, both stop
     * fighting, it begs and loses.
     */
    package void duelLost()
    {
        auto other = opponent();
        me.state.values.setHealth(1u);
        melee.stop(No.clientInitiated);
        if (other !is null)
            other.melee.stop(No.clientInitiated);
        beg();
        end(DuelEnd.won);
    }

    /**
     * The duel is over, called on the losing (or leaving) side: both are told it is over, the
     * players around who won, the flag goes, the debuffs each put on the other in it go, and the
     * duel fields are cleared.
     */
    package(dmangos.world) void end(DuelEnd how)
    {
        if (duel is null)
            return;
        auto other = opponent();
        const complete = duelComplete(how != DuelEnd.interrupted);
        me.deliver(complete);
        if (other !is null)
            other.me.deliver(complete);
        if (how != DuelEnd.interrupted && other !is null)
        {
            me.map.sendToWatchers(character, duelWinner(how != DuelEnd.won, other.me.state.name,
                me.state.name), Yes.includeSelf);
            info!"%s: '%s' %s a duel with '%s'"(me.remoteAddress, me.state.name, how == DuelEnd.won ? "lost" : "fled",
                other.me.state.name);
            static if (isWotlk) // achievements: TrinityCore's `LOSE_DUEL` and the winner's `WIN_DUEL` (not fled)
                if (how == DuelEnd.won)
                {
                    me.state.countAchievement(CriteriaType.loseDuel, 0);
                    other.me.state.countAchievement(CriteriaType.winDuel, 0);
                }
        }
        if (me.map.findObject(duel.arbiter) !is null)
            me.map.removeObject(duel.arbiter);
        foreach (side; other is null ? [this] : [this, other])
        {
            const enemy = side is this ? (other is null ? 0 : other.me.state.guid) : me.state.guid;
            foreach (aura; side.me.state.auras.list.dup)
                if (!aura.positive && aura.caster == enemy)
                    side.auras.removeAura(aura);
            side.me.state.values.set!PLAYER_DUEL_ARBITER(0UL);
            side.me.state.values.set!PLAYER_DUEL_TEAM(0u);
            duelToCreatures(side.character);
            side.duel = null;
            side.me.flushPlayerChanges();
        }
    }
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

/**
 * Anduin challenges Jaina; she accepts; after the countdown they are enemies, and his blow that
 * would kill her leaves her at 1 health and ends the duel, which everyone around hears.
 */
unittest
{
    testDuel(crossNode: false);
    testDuel(crossNode: true);
}

/// A player's duel with themselves is no duel: no request, no flag, no side.
unittest
{
    import dmangos.world.objects.movement : Position;
    import dmangos.protocol.opcodes;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    import std.algorithm.searching : canFind;

    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    anduin.read();
    auto me = anduin.session.character;
    me.dueling.startDuel(me.state.guid);
    assert(me.dueling.duel is null, "no side of a duel");
    assert(!opcodesOf(anduin.read()).canFind(Opcode.SMSG_DUEL_REQUESTED), "no request");
}

version (unittest)
private void testDuel(bool crossNode)
{
    import core.time : MonoTime, msecs, seconds;
    import std.algorithm.searching : canFind;
    import dmangos.bytes : ByteWriter;
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : spellCastTimesFormat, spellRangeFormat;
    import dmangos.grid : cellKeyAt;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.character.playercreate : NewSpell;
    import dmangos.world.cluster.replication : encodePlayerState;
    import dmangos.protocol.opcodes;
    import dmangos.world.session.packets : ClientGuid;
    import dmangos.world.character.player : DeathState, PlayerState;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.protocol.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto home = crossNode ? newCreationContext(db) : context;
    auto now = MonoTime.currTime;
    enum uint duelSpell = 7266;
    foreach (node; crossNode ? [home, context] : [context])
    {
        node.clock = () => now;
        node.editClientData.spellCastTimes = typeof(node.editClientData.spellCastTimes).parse(buildDbc(spellCastTimesFormat,
            [[1u, 0, 0, 0]]), "SpellCastTimes.dbc");
        node.editClientData.spellRanges = typeof(node.editClientData.spellRanges).parse(buildDbc(spellRangeFormat,
            [spellRangeRow(1, 0, 30)]), "SpellRange.dbc");
        node.worldData.spells.byId[duelSpell] = testSpell(duelSpell, 83, 25, 0);
        node.worldData.spells.edit(duelSpell).miscValue[0] = duelFlagEntry;
    }

    auto relay = crossNode ? new TestPlayerRelay(home, context) : null;

    // Facing each other, two yards apart.
    auto anduin = loggedIn(home, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 0),
        setup: (ref c) { c.spells ~= NewSpell(duelSpell, true, false); });
    auto jaina = loggedIn(context, db, 8, "Jaina", Position(-8948.0f, -132.49f, 83.53f, 3.14159f));
    anduin.read();
    jaina.read();
    auto j = cast(PlayerState) jaina.session.state;
    if (crossNode)
    {
        context.cluster.regionOwnerAround = (uint, Position, float) => ushort(1);
        home.map(0).replicaCreated(context.nodeId, cellKeyAt(j.position.x, j.position.y), j.guid, encodePlayerState(j, 0));
    }

    ByteWriter cast_;
    cast_.put(duelSpell);
    SpellTargets(TargetFlags.unit, j.guid).write(cast_);
    anduin.write(Opcode.CMSG_CAST_SPELL, cast_.data);
    auto challenger = anduin.session;
    if (crossNode)
    {
        assert(relay.remote !is null && challenger.character is null);
        challenger = relay.remote;
        challenger.update(50.msecs);
        now += 11.seconds;
        assert(challenger.character.migrationTarget() == 0, "a pending challenge pins the challenger");
        assert(jaina.session.character.migrationTarget() == 0, "a pending challenge pins the opponent");
    }
    auto a = cast(PlayerState) challenger.state;
    assert(opcodesOf(jaina.read()).canFind(Opcode.SMSG_DUEL_REQUESTED), "Jaina is challenged");
    const flag = a.values.get!PLAYER_DUEL_ARBITER;
    assert(flag != 0 && j.values.get!PLAYER_DUEL_ARBITER == flag);

    // Not enemies before it begins.
    anduin.write(Opcode.CMSG_ATTACKSWING, ClientGuid(j.guid));
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_ATTACKSTOP));

    ByteWriter accept;
    accept.put(flag);
    jaina.write(Opcode.CMSG_DUEL_ACCEPTED, accept.data);
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_DUEL_COUNTDOWN));
    now += 3.seconds;
    challenger.update(50.msecs);
    assert(a.values.get!PLAYER_DUEL_TEAM == 1 && j.values.get!PLAYER_DUEL_TEAM == 2, "it has begun");

    // Now he may attack her; at 3 health her fall ends the duel instead.
    j.values.setHealth(3u);
    anduin.write(Opcode.CMSG_ATTACKSWING, ClientGuid(j.guid));
    anduin.read();
    foreach (_; 0 .. 40)
    {
        now += 2.seconds;
        challenger.update(2000.msecs);
        jaina.session.update(50.msecs);
        if (a.values.get!PLAYER_DUEL_TEAM == 0)
            break;
    }
    assert(a.values.get!PLAYER_DUEL_TEAM == 0 && j.values.get!PLAYER_DUEL_ARBITER == 0, "over");
    assert(j.values.health == 1 && j.deathState == DeathState.alive, "she lost, and lives");
    const heard = opcodesOf(jaina.read());
    assert(heard.canFind(Opcode.SMSG_DUEL_WINNER) && heard.canFind(Opcode.SMSG_DUEL_COMPLETE));
    if (crossNode)
    {
        auto regionOwner = context.cluster.regionOwnerAround;
        context.cluster.regionOwnerAround = null; // keep the test on this node while the combat flag wears off
        now += 10.seconds;
        challenger.update(50.msecs);
        context.cluster.regionOwnerAround = regionOwner;
        assert(challenger.character.migrationTarget() == 1, "normal placement resumes after the duel");
    }
}
