/**
 * Handlers for a character in the world: logging out, movement, queries
 * (names, items, ...), the character's own settings, and chat.
 *
 * `InWorldHandlers` is mixed into `dmangos.world.character.Character`, like
 * `dmangos.world.session.charscreen.CharacterScreenHandlers`.
 *
 * Movement is shown to those who see the player (`dmangos.world.core.map`) and
 * checked against the player's speed. Chat reaches those in range, the
 * group, a channel or one player, depending on its type; a message starting
 * with `.` may be a command (`dmangos.world.gm.commands`).
 */
module dmangos.world.session.inworld;


    import dmangos.world.objects.movement : baseMoveSpeed, MovementFlags, MovementInfo, MoveType, movingOrTurning, Position;
    import dmangos.world.creatures.creature : Creature;
import dmangos.world.spells.casting : SpellTargets;
/// What a player moving to another node does on arrival (`performArrivalAction`).
struct ArrivalAction
{
    ulong attack;      /// a creature to attack
    uint spell;        /// a spell to cast ...
    ulong spellTarget; /// ... at this unit
    ulong loot;        /// a corpse to loot
    ulong useObject;   /// a game object to use
    ulong castObject;  /// the game object `spell` is cast at (a lock to open)
    ulong noticedBy;   /// a creature that noticed the player (it attacks, if it still would here)
    uint teleportMap = uint.max; /// a far teleport into a dungeon this node hosts (uint.max: none) ...
    Position teleportTo;         /// ... to here ...
    uint teleportInstance = uint.max; /// ... into this copy (uint.max: the player's own), its checks passed
    bool requiresLiveBattleground; /// an invitation sent after the match started cannot create its copy
    ulong tradeTarget; /// a player to ask to trade
    ulong useItem; /// the character's exact inventory item used at another node's target
    ulong namedCreature; /// the creature implicitly selected before the handoff
    SpellTargets castTargets;
}

/// The start of a player's handoff to another node (`migrateTo`): whose session it is (design audit C3).
struct HandoffAccount
{
    uint account;
    string username;
    ubyte reserved;   /// 0: a field of the envelope kept for its layout
    long muteTime;
    uint character;   /// the character's guid
}

/**
 * The end of a player's handoff, before its home: the node that sent it and the number of the newest write it had
 * queued (`Writer.mark`), the player's saves among them. The next node loads the character from the database, so
 * the arrival waits until that node says it has written them (`writtenThrough`); 0: nothing to wait for.
 */
struct HandoffWrites
{
    ushort writer;
    ulong mark;
}

/// How the player leaves its map (`leaveMap`).
enum Leaving
{
    world,      /// out of the world, not by logging out (a kick, the client gone)
    loggingOut, /// out of the world by logging out
    farTeleport, /// to another map, on this node
}

/// What a player's handoff carries after its movement block (`MovementInfo.write`): plain data, read whole.
struct HandoffCarried
{
    ulong[] known;           /// the objects its client has (`Map.knownTo`)
    ArrivalAction action;    /// what it does as it arrives
    uint instanceId;         /// the dungeon copy it is in ...
    uint entryMap;           /// ... and where it came into it from (`.instance exit`)
    Position entryPoint;
    string address;          /// its client's, for `.playerinfo` there
    uint build;              /// its client's
    uint moveOrderCounter;   /// the next number of a movement order its client acknowledges
    float[MoveType.max + 1] speeds; /// `.modify speed` included
}

mixin template InWorldHandlers()
{
    import dmangos.protocol.chat : ClientEmote;
    import dmangos.protocol.item : ClientReadItem;
    import dmangos.protocol.query : ClientItemNameQuery, ClientPageTextQuery;
    import dmangos.protocol.session : ClientRequestAccountData, ClientUpdateAccountData;
    import dmangos.protocol.spell : ClientUnlearnSkill;
    import dmangos.protocol.ticket : ClientBug, ClientTicketCreate, ClientTicketUpdate;
    import core.time : Duration;
    import dmangos.world.session.inworld : ArrivalAction, HandoffAccount, HandoffCarried, HandoffWrites, Leaving;
    import dmangos.world.character.records : Record, RecordsRead, SaveOccasion;

    private ArrivalAction pendingArrival; // what a player moved here for does at its first tick
    private bool battlegroundCheckDue;    // arrived on a battleground's map: is its copy still here?
    private ulong alignedElevator;       // the latest client position agreed with this platform
    private MonoTime lastElevatorMotion;
    import std.format : format;
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.bytes : ByteWriter;
    import dmangos.log;
    import dmangos.world.core.defines : maxActionButtons;
    import dmangos.world.data.database : TicketRecord;
    import dmangos.world.social.group : GroupUpdate;
    import dmangos.world.core.map : packetBody;
    import dmangos.world.objects.movement : baseMoveSpeed, MovementFlags, MovementInfo, MoveType, movingOrTurning, Position;
    import dmangos.world.session.opcodes;
    import dmangos.world.session.packets;
    import dmangos.world.spells.auras : AuraInterrupt;
    import dmangos.world.social.tradehandlers : TradeStatus;
    import dmangos.world.combat.duelhandlers : DuelEnd;
    import dmangos.world.character.player : DeathState, PlayerFlags, RestType;
    import dmangos.world.social.channelservice : ChannelOp;
    import dmangos.protocol.chat : chatPacket;
    import dmangos.world.session.queries : ClientChat, ClientWho, whoList, WhoEntry, creatureQueryResponse, gameObjectQueryResponse,
        itemQueryResponse;
    import dmangos.world.data.clientdata : EmotesTextEntry;
    import dmangos.world.character.teleport : Teleport;
    import dmangos.world.objects.updatefields : PLAYER_FIELD_BYTES, UNIT_FIELD_BYTES_1, UNIT_FIELD_TARGET;
    import dmangos.world.data.worlddata : CreateAction;

private:
    enum ubyte standStateStand = 0;

    /**
     * Saves the character and leaves the world, its channels and
     * (logging out normally, from a party) its group. `loggingOut` is false for a lost connection.
     */
    /**
     * What a move to another node carries of the player after its header (`migrateTo`, `arrive`), in the order
     * written and read: each part's write and read are one `final switch` each, so neither can be left out or
     * put out of step (design audit C1).
     */
    package(dmangos.world) enum Carried
    {
        session,          /// the session's timers, flood count and GM state
        death,            /// a ghost's corpse and its timers
        pvp,              /// the PvP flag and its timer
        replicaImpacts,   /// spells of other nodes on their way to it
        channelAndGround, /// a channel kept, and its ground effects
        camera,           /// a far sight or Eyes of the Beast
        fishing,          /// a bobber out
        ritual,           /// a summoning ritual's portal it holds
        summons,          /// its guardians, totems and companion
        spellCast,        /// a cast under way
        flight,           /// a flight under way
        environment,      /// breath, fatigue and a fall
        remoteLoot,       /// loot it has open on another node
        questOffer,       /// a quest offered to it
        summonOffer,      /// a summons offered to it
        petPossession,    /// its pet, possessed or not
    }

    /// When an arrival reads a carried part: before the player enters the world, once it has, or once its saved
    /// records are read too (`RecordsRead`).
    package(dmangos.world) enum CarriedRead
    {
        beforeWorld,
        inWorld,
        afterRecords,
    }

    private static CarriedRead carriedReadAt(Carried part)
    {
        final switch (part)
        {
        case Carried.session, Carried.death, Carried.pvp:
            return CarriedRead.beforeWorld;
        case Carried.replicaImpacts, Carried.channelAndGround, Carried.camera, Carried.fishing, Carried.ritual,
                Carried.summons, Carried.spellCast:
            return CarriedRead.inWorld;
        case Carried.flight, Carried.environment, Carried.remoteLoot, Carried.questOffer, Carried.summonOffer,
                Carried.petPossession:
            return CarriedRead.afterRecords;
        }
    }

    /// Writes `part` of a move's state; the parts taken from the player as it left come in.
    private void writeCarried(Camera, Pet)(Carried part, ref ByteWriter w, const ref Camera camera,
        const(ubyte)[] fishing, const(ubyte)[] ritual, const(ubyte)[] summons, const ref Pet pet)
    {
        import dmangos.serialization : serialize;

        final switch (part)
        {
        case Carried.session:
            return writeSessionHandoff(w);
        case Carried.death:
            return death.writeHandoff(w);
        case Carried.pvp:
            return pvp.writePvPHandoff(w);
        case Carried.replicaImpacts:
            return remoteSpells.writeReplicaImpacts(player.guid, w);
        case Carried.channelAndGround:
            return spells.writeChannelAndGroundHandoff(w);
        case Carried.camera:
            return serialize(w, camera);
        case Carried.fishing:
            w.put(cast(uint) fishing.length);
            return w.putBytes(fishing);
        case Carried.ritual:
            w.put(cast(uint) ritual.length);
            return w.putBytes(ritual);
        case Carried.summons:
            w.put(cast(uint) summons.length);
            return w.putBytes(summons);
        case Carried.spellCast:
            return spells.writeCastHandoff(w);
        case Carried.flight:
            return spells.writeFlightHandoff(w);
        case Carried.environment:
            return surroundings.writeEnvironmentHandoff(w);
        case Carried.remoteLoot:
            return looting.writeRemoteLootHandoff(w);
        case Carried.questOffer:
            return quests.writeOffer(w);
        case Carried.summonOffer:
            return rituals.writeSummonOffer(w);
        case Carried.petPossession:
            return pets.writePossession(w, pet);
        }
    }

    /// Reads the carried parts read at `when`, in their order.
    private void readCarried(CarriedRead when, ref ByteReader r)
    {
        static foreach (part; imported!"std.traits".EnumMembers!Carried)
            if (carriedReadAt(part) == when)
                readCarried(part, r);
    }

    private void readCarried(Carried part, ref ByteReader r)
    {
        final switch (part)
        {
        case Carried.session:
            return readSessionHandoff(r);
        case Carried.death:
            return death.readHandoff(r);
        case Carried.pvp:
            return pvp.readPvPHandoff(r);
        case Carried.replicaImpacts:
            return remoteSpells.readReplicaImpacts(player.guid, map.id, map.instanceId, r);
        case Carried.channelAndGround:
            return spells.readChannelAndGroundHandoff(r);
        case Carried.camera:
            return spells.restoreCameraHandoff(r);
        case Carried.fishing:
            return spells.restoreFishingHandoff(r);
        case Carried.ritual:
            return rituals.restoreRitualHandoff(r);
        case Carried.summons:
            return pets.restoreSummonsOnHandoff(r);
        case Carried.spellCast:
            return spells.readCastHandoff(r);
        case Carried.flight:
            spells.readFlightHandoff(r);
            return resetMovementCheck(); // from where the flight leaves it, before the fall is restored
        case Carried.environment:
            return surroundings.readEnvironmentHandoff(r);
        case Carried.remoteLoot:
            return looting.readRemoteLootHandoff(r);
        case Carried.questOffer:
            return quests.readOffer(r);
        case Carried.summonOffer:
            return rituals.readSummonOffer(r);
        case Carried.petPossession:
            return pets.onArrival(pets.readPossession(r));
        }
    }

    /**
     * What leaving its map ends, whichever way it leaves this node's world (design audit A8, C1): an NPC's charm
     * (its charmer stays behind), a flight (it would arrive flying, on the taxi's mount), a Silithyst carried (it
     * falls here), loot open, spells under way, a trade, a duel, the pet (which comes out again after a teleport)
     * and a companion (which does not). A move to another node (`migrateTo`) carries most of these instead.
     */
    package(dmangos.world) void leaveMap(Leaving how)
    {
        crowdControl.releaseNpcCharm();
        taxi.onLeave();
        zonePvp.leaving();
        if (how == Leaving.loggingOut)
            auras.interrupt(AuraInterrupt.leaveWorld);
        looting.releaseLootOnLeave();
        spells.spellsOnLeave();
        if (how == Leaving.farTeleport)
            trading.cancelTrade(true);
        else
            trading.cancelTrade(false, TradeStatus.targetLogout);
        dueling.end(DuelEnd.fled);
        pets.onLeave();
        spells.dismissCompanion();
    }

    void leaveWorld(string why, bool loggingOut)
    {
        // The map it is on: `Death.onLogout` may put its saved place at a graveyard of another map.
        auto leaving = map;
        leaveMap(loggingOut ? Leaving.loggingOut : Leaving.world);
        if (!savedUnread) // the records it could not read stay as saved (`readSaved`)
            saveRecords(SaveOccasion.leaving); // all but the battleground's, saved once it has left it (below)
        // A fenced simulation can be replaced behind a gateway. Its queue and channel state
        // still belong to the player, so only an authoritative session reports this logout.
        const authoritative = env.canWrite();
        if (authoritative)
            battlefield.battlegroundLoggedOut();
        if (!savedUnread)
            saveRecord(Record.battleground, SaveOccasion.leaving);
        death.onLogout();
        const progress = player.progress(secondsInWorld());
        if (saveProgressOnLeave)
            env.worldDatabase.saveProgress(progress);
        if (connection.gatewayHome.node)
        {
            env.worldDatabase.deletePartySummonOffer(player.data.guid);
            env.worldDatabase.saveGmSession(player.data.guid, null);
        }
        env.worldDatabase.setOnline(player.data.guid, account.id, false, env.settings.realmId);
        if (!saveProgressOnLeave)
            warning!"%s: '%s' left the world (%s); progress remains at the last durable save"(
                remoteAddress, account.username, why);
        else if (env.canWrite())
            info!"%s: '%s' left the world (%s); '%s' saved at map %s %.1f %.1f %.1f"(remoteAddress, account.username,
                why, player.data.name, progress.map, progress.position.x, progress.position.y, progress.position.z);
        else
            warning!"%s: '%s' left the world (%s); '%s' NOT saved: this node may no longer write (cluster lease lapsed)"(
                remoteAddress, account.username, why, player.data.name);
        if (melee.attacking)
            melee.stop(false);
        grouping.leaveGroupsOnLogout(loggingOut);
        if (authoritative)
            context.channelCommand(this, ChannelOp.leaveAll, null);
        contacts.announceToFriends(false);
        guild.logout();
        auto group = groups.of(player.guid);
        context.leaveWorld(this, leaving);
        // The others see the player offline; a party it left tells them itself (in a cluster, the
        // group here is a mirror that has not heard yet).
        if (group !is null && (group.isRaid || !loggingOut))
            group.updatePlayerOnlineStatus(this, false);
        player = null;
        teleporting = Teleport.none;
        state_ = WorldState.characterScreen;
        connection.playing = null; // the connection is back at the character screen
        if (homeNode) // simulated here for another node's client: it hears, and this session ends
        {
            context.playerRelay.left(homeNode, account.id, loggingOut);
            context.playerRelay.remoteDone(account.id);
            state_ = WorldState.closed;
        }
        loggingOut = false;
    }

    // -----------------------------------------------------------------------
    // Moving between nodes (docs/CLUSTER.md)
    // -----------------------------------------------------------------------

    /// How far around a player its ground must all be another node's before it moves there.
    enum float migrationMargin = 25;

    /**
     * The node this player's simulation should move to now, or 0. It moves when it stands well inside
     * another node's ground (`migrationMargin` all round: no going back and forth along a border), not
     * within ten seconds of its last move, or while it is busy with another player or creature. Away from home, it
     * goes straight on to a third node, its home told.
     */
    package(dmangos.world) ushort migrationTarget()
    {
        import core.time : seconds;
        import dmangos.world.instances.bgqueue : battlegroundOfMap;

        if (cluster.regionOwnerAround is null || teleporting != Teleport.none || loggingOut || transferring)
            return 0;
        if (context.draining)
        {
            // This node is going: a visiting player moves on as soon as its ground is another's; one
            // whose client is here stays, and is logged out (saved) when the node stops.
            if (homeNode == 0)
                return 0;
            const next = cluster.regionOwnerAround(player.data.map, player.position, 0);
            return next == env.node ? 0 : next;
        }
        // The whole match moves together. Combat and recent player moves cannot keep it on the former map host.
        if (battlefield.battleground_.instance && instanceId_ == battlefield.battleground_.instance && battlegroundOfMap(player.data.map))
            if (const owner = dungeons.dungeonHost(player.data.map))
                return owner == env.node ? 0 : owner;
        if (migratedAt != MonoTime.init && env.now() - migratedAt < 10.seconds)
            return 0;
        // Combat and control of another unit stay with that unit's simulation. Ordinary balancing
        // lets a taxi flight finish on its current node.
        if (melee.inCombat || taxi.flying || dueling.duel !is null || trading.tradeSide !is null || pets.charmed !is null || crowdControl.npcCharmer)
            return 0;
        // A gateway owns no ground, including the edge between two world nodes.
        const margin = env.settings.cluster.gateway ? 0 : migrationMargin;
        const owner = cluster.regionOwnerAround(player.data.map, player.position, margin);
        if (owner == 0 || owner == env.node)
            return 0;
        return owner;
    }

    /**
     * What a player moved to an object's or player's node does there at once: the action it asked
     * for on the node it came from (an attack, a spell, its loot).
     */
    void performArrivalAction(const ArrivalAction action)
    {
        pendingArrival = ArrivalAction.init;
        import dmangos.world.session.packets : ClientGuid;
        import dmangos.world.spells.casting : SpellTargets, TargetFlags;

        if (action.teleportMap != uint.max)
        {
            // Into a dungeon this node hosts: its copy is chosen here. Turned away (a lockout, a full
            // copy), the player goes back to the node of the ground it stands on at the next look.
            if (!travel.teleportTo(action.teleportMap, action.teleportTo, null, action.teleportInstance, true,
                action.requiresLiveBattleground))
                migratedAt = MonoTime.init;
            return;
        }

        if (action.attack)
            melee.handleAttackSwing(ClientGuid(action.attack));
        if (action.tradeTarget)
            trading.initiateTrade(action.tradeTarget, false);
        if (action.noticedBy)
            if (auto creature = cast(Creature) map.findObject(action.noticedBy))
                if (creature.ai !is null && creature.ai.mayNotice)
                    creature.ai.moveInLineOfSight(unit, map);
        if (action.spell)
            if (const spell = env.worldData.spells.spell(action.spell))
                if (player.knowsSpell(action.spell))
                {
                    if (action.namedCreature)
                    {
                        if (spells.resumeNamedScriptCast(spell, action.namedCreature))
                            spells.castSpell(spell, action.castTargets, false, 0);
                        return;
                    }
                    const playerHandoff = imported!"dmangos.world.objects".isPlayerGuid(action.spellTarget)
                        && spells.isPlayerHandoffSpell(*spell);
                    spells.castSpell(spell, SpellTargets(TargetFlags.unit, action.spellTarget), false, 0, playerHandoff);
                }
        if (action.loot)
            looting.handleLoot(ClientGuid(action.loot));
        if (action.useObject)
            objects.handleGameObjectUse(ClientGuid(action.useObject));
        if (action.spell && action.castObject)
            if (const spell = env.worldData.spells.spell(action.spell))
                if (player.knowsSpell(action.spell))
                {
                    SpellTargets t;
                    t.mask = TargetFlags.gameObject;
                    t.gameObject = action.castObject;
                    spells.castSpell(spell, t, false, 0);
                }
        if (action.useItem)
            spells.useInventoryItem(player.inventory.byGuid(action.useItem), action.castTargets, false, action.namedCreature);
    }

    package(dmangos.world) bool hasPendingPlayerSpell()
    {
        if (spells.mindVisionAsked.spell)
            return true;
        if (pendingArrival.spell && pendingArrival.namedCreature)
            return true;
        if (!pendingArrival.spell || !imported!"dmangos.world.objects".isPlayerGuid(pendingArrival.spellTarget))
            return false;
        const spell = env.worldData.spells.spell(pendingArrival.spell);
        return spell !is null && (spells.isPlayerHandoffSpell(*spell) || spells.isMindVision(spell.id));
    }

    /// A cancel relayed before the first tick can still stop the pending spell from starting.
    package(dmangos.world) bool cancelPendingPlayerSpell(uint id)
    {
        if (pendingArrival.spell != id || !hasPendingPlayerSpell())
            return false;
        pendingArrival = ArrivalAction.init;
        return true;
    }

    /**
     * An action at another node's creature (its replica here): the player moves to that node, and
     * does it there (`performArrivalAction`). True if it moved.
     */
    package(dmangos.world) bool actAtReplica(ulong target, ArrivalAction action)
    {
        import dmangos.world.cluster.replication : Replica;

        if (!map.questSpawnVisible(player, target))
            return false;
        auto replica = cast(Replica) map.findObject(target);
        return replica !is null && actAtOwner(replica.owner, target, action);
    }

    package(dmangos.world) bool actAtOwner(ushort owner, ulong target, ArrivalAction action)
    {
        if (!owner || owner == env.node || context.playerRelay is null || !env.canWrite())
            return false;
        if (teleporting != Teleport.none || loggingOut || transferring || dueling.duel !is null || trading.tradeSide !is null)
            return false;
        info!"%s: '%s' acts at %s, which node %s simulates: moving there"(remoteAddress, player.data.name,
            target & 0xFFFF_FFFF, owner);
        return migrateTo(owner, action);
    }

    /**
     * Moves this player's simulation to node `target`: saved here, then loaded there with what its
     * client already has, so the client sees nothing of it. The client stays connected to its home,
     * whose id the state ends with (0: this node, when the player leaves home).
     *
     * False if the player stays: this node may not write, the gateway is out of reach, or this node's database takes
     * none of its writes (`WorldContext.databaseStalled`), so the move stops before it ends a duel, a trade, a
     * channel or a charm, or dismisses the pet.
     *
     * Nothing here waits for the database: the state goes at once, with the number of the newest write queued
     * (`HandoffWrites`), its saves among them. The next node loads the character from the database, so it holds the
     * arrival until this node says those writes are written (`ClusterBridge`, `PlayerMessageKind.writesDone`).
     */
    package(dmangos.world) bool migrateTo(ushort target, ArrivalAction action = ArrivalAction.init)
    {
        if (!env.canWrite())
            return false;
        if (connection.gatewayHome.node && (cluster.gatewayReachable is null || !cluster.gatewayReachable(homeNode)))
            return false;
        if (context.databaseStalled)
            return false;
        dueling.end(DuelEnd.fled); // a forced move (such as draining) ends it for both players
        trading.cancelTrade(true);
        const petControl = pets.prepareHandoff(action.teleportMap == uint.max);
        flushPlayerChanges();
        const progress = player.progress(secondsInWorld());
        env.worldDatabase.saveProgress(progress);
        if (spells.channelSpell !is null && !petControl.guid && !spells.carriesChannelOnHandoff())
            spells.endChannel(true);
        crowdControl.releaseNpcCharm();
        gmActions.savePlayerDetails();
        pets.checkpointSummons();

        if (petControl.guid)
            pets.detachPossessedForHandoff();

        auras.areaOnLeave();
        const camera = spells.takeCameraHandoff();
        const fishing = spells.takeFishingHandoff();
        const ritual = rituals.takeRitualHandoff();
        const summons = pets.takeSummonsOnHandoff();
        import dmangos.plaindata : encode;

        ByteWriter w;
        ubyte[] plain;
        const who = HandoffAccount(account.id, account.username, 0, account.muteTime, player.data.guid);
        encode(plain, who);
        w.putBytes(plain);
        player.movement.write(w);
        // The client numbers the movement orders it is sent (teleports, speed changes) and acknowledges them by
        // number: the next one goes on from there.
        plain = null;
        const carried = HandoffCarried(map.knownTo(player.guid), action, instanceId_, entryMap, entryPoint, address,
            build, moveOrderCounter, player.speeds);
        encode(plain, carried);
        w.putBytes(plain);
        static foreach (part; imported!"std.traits".EnumMembers!Carried)
            writeCarried(part, w, camera, fishing, ritual, summons, petControl);

        info!"%s: '%s' moves to node %s (at map %s %.1f %.1f)"(remoteAddress, player.data.name, target,
            player.data.map, player.position.x, player.position.y);
        death.corpseLeaving();
        context.leaveWorldForMigration(this, target);
        // Every write queued so far, the player's saves and its leaving among them: the next node waits for them.
        plain = null;
        auto writer = context.writer;
        const writes = HandoffWrites(env.node, writer is null ? 0 : writer.mark);
        encode(plain, writes);
        w.putBytes(plain);
        w.put(homeNode); // last: `migrationHome` reads it there
        connection.gatewayCharacter = player.data.guid;
        player = null;
        migratedAt = env.now();
        if (homeNode == 0)
        {
            // The client's session: from now on it relays (set before the state goes, which may arrive at once).
            ownerNode = target;
            state_ = WorldState.elsewhere;
            connection.playing = null; // the connection relays; the character is simulated there
        }
        context.playerRelay.migrate(target, account.id, w.data);
        if (homeNode)
        {
            // Back home, or on to a third node, which the home is told of: this session's part is over.
            if (target != homeNode)
                context.playerRelay.moved(homeNode, account.id, target);
            context.playerRelay.remoteDone(account.id);
            state_ = WorldState.closed;
            connection.playing = null;
        }
        return true;
    }

    /// The writes a `migrateTo` state waits for: those its sender queued before it (`HandoffWrites`).
    package(dmangos.world) static HandoffWrites migrationWrites(const(ubyte)[] state)
    {
        import dmangos.plaindata : decode;

        enum size = ushort.sizeof + ulong.sizeof;
        HandoffWrites writes;
        if (state.length < size + 2)
            return writes;
        const(ubyte)[] tail = state[$ - 2 - size .. $ - 2];
        decode(tail, writes);
        return writes;
    }

    /// The account a `migrateTo` state is for, to make the session on the node it arrives at.
    package(dmangos.world) static WorldAccount migrationAccount(const(ubyte)[] state)
    {
        auto r = ByteReader(state);
        WorldAccount a;
        a.id = r.read!uint;
        a.username = r.readString(r.read!uint);
        r.read!ubyte; // reserved
        a.muteTime = r.read!long;
        return a;
    }

    package(dmangos.world) static uint migrationCharacter(const(ubyte)[] state)
    {
        auto r = ByteReader(state);
        r.read!uint;
        r.readString(r.read!uint);
        r.read!ubyte;
        r.read!long;
        return r.read!uint;
    }

    /// The node holding the client of a `migrateTo` state; 0 if it is the node that sent it.
    package(dmangos.world) static ushort migrationHome(const(ubyte)[] state)
    {
        if (state.length < 2)
            return 0;
        return cast(ushort)(state[$ - 2] | state[$ - 1] << 8);
    }

    /// The player's simulation arrives here (`migrateTo`'s state): false if its character cannot be loaded.
    package(dmangos.world) bool arrive(const(ubyte)[] state)
    {
        import dmangos.plaindata : decode;

        const(ubyte)[] plain = state;
        HandoffAccount who;
        decode(plain, who);
        const guid = who.character;
        auto moving = ByteReader(plain);
        const movement = MovementInfo.read(moving);
        plain = plain[moving.position .. $];
        HandoffCarried carried;
        decode(plain, carried);
        auto r = ByteReader(plain);
        auto known = carried.known;
        auto action = carried.action;
        instanceId_ = carried.instanceId;
        entryMap = carried.entryMap;
        entryPoint = carried.entryPoint;
        carriedAddress = carried.address;
        build = carried.build;
        moveOrderCounter = carried.moveOrderCounter;
        const speeds = carried.speeds;

        import std.typecons : Nullable;

        Nullable!CharacterData loaded;
        if (!readSaved(() { loaded = env.worldDatabase.loadCharacter(guid); }))
            return false; // the database is away: the account is let go (`left`), not held by a half-made session
        if (loaded.isNull || loaded.get.account != account.id)
            return false;
        auto character = loaded.get;
        // Played here: claimed before any save of it (`OwnedBy`).
        env.worldDatabase.claimCharacter(guid, imported!"dmangos.world.core.config".writeStreamOf(env.settings));
        character.position = movement.position;
        // In a dungeon this node hosts: its copy, if this node knows it (its last host saved it);
        // else the one the player is bound to, or a new one (it logged in there on another node).
        if (!dungeons.instanceable(character.map))
            instanceId_ = 0; // not a dungeon: no copy, whatever came along
        else if (context.instanceState(instanceId_) is null)
            instanceId_ = dungeons.instanceFor(guid, character.map);
        refreshGmAccess();
        player = makePlayer(character, false);
        player.movement = movement;
        player.speeds = speeds; // as the client has them; auras loaded below change them as they did there
        readCarried(CarriedRead.beforeWorld, r);
        saveTimer = IntervalTimer(sessionSaveInterval());
        progressSaveTimer = IntervalTimer(env.settings.playerProgressSaveInterval.seconds);
        enteredWorld = env.now();
        migratedAt = env.now();
        ownerNode = 0;
        state_ = WorldState.inWorld;
        connection.playing = this; // in the world from here on
        context.enterWorldMigrated(this, known);
        death.corpseArriving();
        readCarried(CarriedRead.inWorld, r);
        // Its saved records, all at once (`RecordsRead`): it was never offline.
        readRecords(RecordsRead.beforeSpellbook);
        readRecords(RecordsRead.beforeMap);
        readRecords(RecordsRead.inWorld);
        guild.refreshGuildFields();
        talents.applyPassiveSpells();
        readCarried(CarriedRead.afterRecords, r);
        pets.checkpointSummons();
        pendingArrival = action; // done at the first tick here, once the move is complete everywhere
        battlegroundCheckDue = action.teleportMap == uint.max; // not on its way into a copy
        info!"%s: '%s' arrived from another node (map %s at %.1f %.1f)"(remoteAddress, character.name, character.map,
            character.position.x, character.position.y);
        leaveIfUnread();
        return true;
    }

    /**
     * Records of the character that could not be read (`readSaved`): it plays without them, so it must not save
     * over them (`savePlayerDetails` leaves them alone), and it leaves (`leaveIfUnread`), to come back from them.
     */
    package(dmangos.world) bool savedUnread;

    /**
     * Runs a read of the character's saved records, again if the database fails it (a lost connection is made
     * anew), up to three times. False, with `savedUnread`, if every attempt failed. A read fails before it applies
     * anything (its rows come whole), so trying it again applies nothing twice.
     */
    package bool readSaved(scope void delegate() read)
    {
        import dmangos.mysql : DatabaseException;

        foreach (attempt; 0 .. 3)
            try
            {
                read();
                return true;
            }
            catch (DatabaseException error)
            {
                if (attempt == 2)
                    warning!"%s: '%s': could not read the character's saved records: %s"(remoteAddress,
                        account.username, error.msg);
            }
        savedUnread = true;
        return false;
    }

    /// The character entered the world without some of its saved records: it leaves, saving none of them.
    package void leaveIfUnread()
    {
        if (savedUnread && player !is null)
            leave("its saved records could not be read", false);
    }

    private void writeSessionHandoff(ref ByteWriter state)
    {
        state.put(regenTimer.elapsed.total!"msecs");
        state.put(restTimer.elapsed.total!"msecs");
        state.put(zoneTimer.elapsed.total!"msecs");
        state.put(cast(ubyte) player.restType);
        state.put(player.restCountedAt);
        state.put(player.innTrigger);
        state.put(zoneUpdatePending);
        state.put(pendingZone);
        state.put(floodLines);
        state.put(floodTime);
        writeGmSession(state);
    }

    private void readSessionHandoff(ref ByteReader state)
    {
        import core.time : msecs;
        import dmangos.bytes : PacketException;

        const regen = state.read!long, rest = state.read!long, zone = state.read!long;
        const restType = cast(RestType) state.read!ubyte;
        const restCountedAt = state.read!long;
        const inn = state.read!uint;
        if (regen < 0 || rest < 0 || zone < 0 || restType > RestType.max)
            throw new PacketException("invalid player session timer in handoff");
        regenTimer.elapsed = regen.msecs;
        restTimer.elapsed = rest.msecs;
        zoneTimer.elapsed = zone.msecs;
        player.setRestType(restType, restCountedAt, inn);
        zoneUpdatePending = state.read!bool;
        pendingZone = state.read!uint;
        floodLines = state.read!uint;
        floodTime = state.read!long;
        readGmSession(state, false); // as they were there, for this session
        // The old node wrote the gateway's checkpoint of them before the move; with none to keep, nothing is there.
        gmSessionKnown = gmToggles() == 0 && gmTargets.length == 0;
        gmSessionWritten = null;
        gmTogglesWritten = 0;
    }

    // -----------------------------------------------------------------------
    // GM session toggles: carried by a clean handoff, and checkpointed for a gateway's login (docs/CLUSTER.md)
    // -----------------------------------------------------------------------

    /// The toggles, a bit each (`gmToggles`), and what the account's staff role must allow to have each restored.
    private static immutable string[9] gmToggleCapabilities = [
        "testing.cheats", // `.cheat triggerpass`
        "testing.cheats", // `.cheat cooldown`
        "testing.cheats", // `.cheat casttime`
        "testing.cheats", // `.cheat god`
        "testing.cheats", // `.cheat power`
        "staff.presence", // `.invincible` (and `.invisible`'s invincibility)
        "staff.tag",      // the GM tag: `.gm on`, `.gm whisperblock`
        "staff.tag",      // the <GM> flag shown with it: `.gm on`
        "staff.presence", // `.invisible`
    ];
    private enum ubyte gmSessionVersion = 1;
    private string gmSessionWritten;  // a gateway's login: its `dmangos_gm_session` row, as this node last wrote it
    private ushort gmTogglesWritten;  // ditto, the toggles in it
    private bool gmSessionKnown;      // whether the row is known to be that (not yet after a login)

    /// This session's GM toggles, a bit each, in `gmToggleCapabilities`' order.
    private ushort gmToggles() const
    {
        ushort bits;
        void flag(uint bit, bool on)
        {
            if (on)
                bits |= 1 << bit;
        }

        flag(0, triggerpassCheat);
        flag(1, cooldownCheat);
        flag(2, castTimeCheat);
        flag(3, godModeCheat);
        flag(4, powerCheat);
        flag(5, invincible);
        flag(6, player.gmTagOn);
        flag(7, player.hasFlag(PlayerFlags.gm));
        flag(8, player.gmInvisible);
        return bits;
    }

    private void writeGmSession(ref ByteWriter state) const
    {
        state.put(gmToggles());
        state.put(cast(uint) gmTargets.length);
        foreach (guid; gmTargets.byKey)
            state.put(guid);
    }

    /**
     * The toggles `writeGmSession` wrote. `allowedOnly`, only those the account's staff role allows now, and
     * `.gm allowwhispers`' players only with `staff.support`: a checkpoint read back never grants a cheat.
     */
    private void readGmSession(ref ByteReader state, bool allowedOnly)
    {
        import dmangos.bytes : PacketException;

        const bits = state.read!ushort;
        if (bits >> gmToggleCapabilities.length)
            throw new PacketException("unknown GM session toggle");
        bool on(uint bit)
        {
            return (bits & (1 << bit)) && (!allowedOnly || allowsStaff(gmToggleCapabilities[bit]));
        }

        triggerpassCheat = on(0);
        cooldownCheat = on(1);
        castTimeCheat = on(2);
        godModeCheat = on(3);
        powerCheat = on(4);
        invincible = on(5);
        player.gmTagOn = on(6);
        player.setFlag(PlayerFlags.gm, on(7));
        player.gmInvisible = on(8);
        const allowed = state.read!uint;
        if (allowed > state.remaining / ulong.sizeof)
            throw new PacketException("invalid GM whisper list");
        gmTargets = null;
        foreach (_; 0 .. allowed)
        {
            const guid = state.read!ulong;
            if (!allowedOnly || allowsStaff("staff.support"))
                gmTargets[guid] = true;
        }
    }

    /**
     * A gateway's login: its GM toggles, written as they change (checked each tick, the whisper list at each save),
     * so that the login restored from its checkpoint after a crash keeps them (`restoreGmSession`). `full` compares
     * the whole state, not only the toggles.
     */
    package(dmangos.world) void checkpointGmSession(bool full)
    {
        import dmangos.world.instances.scripthost : toHex;

        const home = connection.gatewayHome;
        if (!home.node || player is null)
            return;
        const toggles = gmToggles();
        if (gmSessionKnown && !full && toggles == gmTogglesWritten)
            return;
        string state;
        if (toggles || gmTargets.length)
        {
            ByteWriter checkpoint;
            checkpoint.put(gmSessionVersion);
            checkpoint.put(home.node);
            checkpoint.put(home.incarnation);
            writeGmSession(checkpoint);
            state = toHex(checkpoint.data);
        }
        if (gmSessionKnown && state == gmSessionWritten)
        {
            gmTogglesWritten = toggles;
            return;
        }
        if (!env.canWrite())
            return;
        env.worldDatabase.saveGmSession(player.data.guid, state);
        gmSessionWritten = state;
        gmTogglesWritten = toggles;
        gmSessionKnown = true;
    }

    /**
     * Entering the world: a gateway's login restored after a crash gets the GM toggles its checkpoint holds, as far
     * as the account's staff role allows them now. Before the player is shown: the GM flag and `.invisible` are part
     * of what others see. Any other login starts without, and the first tick writes that.
     */
    package void restoreGmSession(scope const(imported!"dmangos.world.session".GatewayRecoveryCheckpoints)* checkpoints)
    {
        import dmangos.world.instances.scripthost : fromHex;

        gmSessionKnown = false;
        if (checkpoints is null || !checkpoints.gmSession.length)
            return;
        try
        {
            auto state = ByteReader(fromHex(checkpoints.gmSession));
            const home = connection.gatewayHome;
            if (state.read!ubyte == gmSessionVersion && state.read!ushort == home.node
                && state.read!ulong == home.incarnation)
                readGmSession(state, true);
        }
        catch (Exception error)
            warning!"%s: could not restore the GM toggles of '%s': %s"(remoteAddress, player.data.name, error.msg);
    }

    /**
     * Logging out: not while jumping or falling; at once when resting
     * or for accounts with GM permissions; otherwise sitting, stunned, for `logout_delay` seconds.
     */
    @Handles(Opcode.CMSG_LOGOUT_REQUEST, WorldState.inWorld)
    void handleLogoutRequest()
    {
        const cantLogout = player.movement.has(MovementFlags.jumping) || player.movement.has(MovementFlags.fallingFar);
        const instant = player.hasFlag(PlayerFlags.resting) || isStaff || env.settings.logoutDelay == 0;
        send(ServerLogoutResponse(cantLogout ? 1 : 0, instant && !cantLogout ? 1 : 0));
        if (cantLogout)
            return;
        if (instant)
            return completeLogout();
        logoutRequestedAt = env.now();
        loggingOut = true;
        player.setLogoutStun(true);
        deliver(imported!"dmangos.protocol.movement".movementOrder(imported!"dmangos.protocol.movement".MoveOrder.root, player.guid, moveOrderCounter++));
        flushPlayerChanges();
    }

    @Handles(Opcode.CMSG_LOGOUT_CANCEL, WorldState.inWorld)
    void handleLogoutCancel()
    {
        send(ServerLogoutCancelAck());
        if (!loggingOut)
            return;
        loggingOut = false;
        player.setLogoutStun(false);
        deliver(imported!"dmangos.protocol.movement".movementOrder(imported!"dmangos.protocol.movement".MoveOrder.unroot, player.guid, moveOrderCounter++));
        flushPlayerChanges();
    }

    /// The end of a logout: saved, out of the world, and back on the character screen.
    void completeLogout()
    {
        loggingOut = false;
        leaveWorld("logged out", true);
        send(ServerLogoutComplete());
    }

    /**
     * One tick: the logout countdown, regeneration every
     * two seconds, rest, breath and fatigue, the zone check every second, and the periodic save.
     */
    void updateInWorld(Duration elapsed)
    {
        import core.time : seconds;

        if (loggingOut && env.now() - logoutRequestedAt >= env.settings.logoutDelay.seconds)
            return completeLogout();
        if (transferring)
            return;
        const config = env.settings;

        if (pendingArrival != ArrivalAction.init)
            performArrivalAction(pendingArrival);
        if (battlegroundCheckDue)
        {
            battlegroundCheckDue = false;
            battlefield.battlegroundOnLogin(true);
        }
        if (player is null)
            return;
        checkpointGmSession(false); // a toggle just set (by the GM or on the GM) is in the gateway's checkpoint
        updateElevatorPassenger();
        if (player is null)
            return;
        melee.updateMelee(elapsed);
        if (player is null)
            return;
        spells.update(elapsed);
        auras.update(elapsed);
        surroundings.updateMirrorTimers(elapsed);
        if (player is null)
            return;
        enchanting.update(elapsed);
        itemUse.updateItemDurations(elapsed);
        spells.updateAutoRepeat(elapsed);
        auras.updateArea(elapsed);
        pets.updateTotems();
        pets.updateTotemEnchants();
        pets.updateMood(elapsed);
        taxi.update(cast(int) elapsed.total!"msecs");
        player.soberUp(cast(int) elapsed.total!"msecs");
        crowdControl.updateCrowdControl(cast(int) elapsed.total!"msecs");
        classRules.updateReactives(cast(int) elapsed.total!"msecs");
        quests.updateTimed();
        quests.refreshObjects();
        travel.updateRaidReset();
        homebind.update(cast(int) elapsed.total!"msecs");
        dueling.update();
        pvp.update(cast(int) elapsed.total!"msecs");
        death.update(elapsed);
        if (regenTimer.update(elapsed))
        {
            const ms = cast(uint) regenTimer.takeAll().total!"msecs";
            // Only the living regenerate.
            if (player.deathState == DeathState.alive && player.regenerate(ms, config.rateHealth, config.rateMana, config.rateRageLoss, config.rateEnergy,
                    melee.inCombat))
            {
                flushPlayerChanges();
                if (auto group = groups.of(player.guid))
                    group.updatePlayerOutOfRange(this, GroupUpdate.currentHealth | GroupUpdate.currentPower);
            }
        }

        if (restTimer.update(elapsed) && restTimer.consume())
        {
            const now = env.unixTime;
            // Leaving the inn ends the rest.
            if (player.restType == RestType.tavern)
            {
                const inn = env.clientData.areaTriggers.lookup(player.innTrigger);
                const p = player.position;
                if (inn is null || !inn.contains(player.data.map, p.x, p.y, p.z, 0))
                {
                    player.setRestType(RestType.none, now);
                    flushPlayerChanges();
                }
            }
            // Rested XP, counted in steps of 10 seconds.
            if (player.restType != RestType.none && now - player.restCountedAt >= 10)
            {
                player.setRestBonus(player.restBonus + player.computeRest(now - player.restCountedAt,
                    config.rateRestInGame), config.maxPlayerLevel);
                player.restCountedAt = now;
                flushPlayerChanges();
            }
        }

        if (zoneTimer.update(elapsed) && zoneTimer.consume())
        {
            explorer.checkZone();
            zonePvp.check(); // the towers' capture bar, the zones' buffs, the Silithyst (`dmangos.world.events.worldpvp`)
            looting.updateRemoteLootOffers();
            if (const target = migrationTarget())
                if (migrateTo(target))
                    return; // the player is simulated there from now on; otherwise the next check tries again
        }

        // A save starts the interval again: no catching up after a stall. Between full saves, the progress alone.
        if (saveTimer.update(elapsed))
            gmActions.savePlayer();
        else if (env.settings.playerProgressSaveInterval && progressSaveTimer.update(elapsed))
        {
            const progress = player.progress(secondsInWorld());
            env.worldDatabase.saveProgress(progress);
            progressSaveTimer.reset();
        }
    }

    // -----------------------------------------------------------------------
    // Movement
    // -----------------------------------------------------------------------

    @Handles(movementOpcodes, WorldState.inWorld)
    void handleMovement(const MovementInfo movement, Opcode opcode)
    {
        // Possessing a creature (Mind Control, Eyes of the Beast), the client moves it, not the player.
        if (pets.activeMover)
            return moveMover(movement, opcode);
        if (!takeMovement(movement, opcode))
            return;
        // Those who see the player see it move: the same opcode, with the mover's guid and the server's time.
        relayMovement(opcode, movement);
        movedOn(movement, opcode);
    }

    /**
     * `CMSG_MOVE_FALL_RESET`: a jump that hit something on the way up comes down sooner. Taken like any move,
     * but not shown to others: their clients have no handler for it (CMaNGOS).
     */
    @Handles(Opcode.CMSG_MOVE_FALL_RESET, WorldState.inWorld)
    void handleMoveFallReset(const MovementInfo movement)
    {
        if (takeMovement(movement, Opcode.CMSG_MOVE_FALL_RESET))
            movedOn(movement, Opcode.CMSG_MOVE_FALL_RESET);
    }

    /**
     * The first half of taking a client's move (its movement packets, and the acknowledgements that carry one:
     * CMaNGOS `ProcessMovementInfo`): checked, a landing's fall damage, then the player's movement. False if it
     * is not taken (nothing more is done with it). After showing it to others, `movedOn` does the rest.
     */
    package bool takeMovement(const MovementInfo movement, Opcode opcode)
    {
        // In flight, feared or disoriented the server moves the player (the client may still send heartbeats).
        if (taxi.flying || !crowdControl.inControl)
            return false;
        // A position the client cannot be at.
        const p = movement.position;
        if (!env.clientData.isValidMapCoord(player.data.map, p.x, p.y, p.z, p.orientation))
        {
            warning!"%s: '%s' sent an invalid position; disconnecting"(remoteAddress, player.data.name);
            disconnect();
            return false;
        }
        // Until the client confirms a teleport, its movement packets are from before it; a player
        // logging out is rooted.
        if (teleporting != Teleport.none || loggingOut)
            return false;
        // The fall it ends, judged before anything else (`dmangos.world.character.environment`).
        if (opcode == Opcode.MSG_MOVE_FALL_LAND)
            surroundings.landed(movement);
        // On a ship or an elevator the player moves with it: not checked, and checked afresh once off.
        if (movement.has(MovementFlags.onTransport))
            checkpoint = p, checkpointTime = env.now();
        else if (!followsSpellPull(movement, opcode) && !passesSpeedCheck(p))
            return false;
        alignedElevator = 0; // a fresh client position or offset must be checked before following it
        player.movement = movement;
        spells.spellsOnMovement(movement.flags);

        // Moving stands the player up and ends a looping emote.
        if (movement.flags & movingOrTurning)
        {
            if (player.values.getByte!UNIT_FIELD_BYTES_1(0) != standStateStand)
                player.setStandState(standStateStand);
            player.setEmoteState(0);
            flushPlayerChanges();
        }
        return true;
    }

    /// Short, directional speed allowance for an acknowledged pull the server ordered.
    private bool followsSpellPull(const ref MovementInfo motion, Opcode opcode)
    {
        import std.algorithm.comparison : min;
        import std.math : abs;

        if (spellPull.speed == 0)
            return false;
        const now = env.now();
        const elapsed = (now - spellPull.sentAt).total!"msecs" / 1000.0f;
        enum float networkSlackSeconds = 0.5f, positionSlack = 1;
        if (elapsed > spellPull.distance / spellPull.speed + networkSlackSeconds)
        {
            spellPull = typeof(spellPull).init;
            return false;
        }
        const landing = opcode == Opcode.MSG_MOVE_FALL_LAND;
        if (!spellPull.acknowledged || (!landing && !motion.has(MovementFlags.jumping)
            && !motion.has(MovementFlags.fallingFar)))
            return false;
        const dx = motion.position.x - spellPull.start.x, dy = motion.position.y - spellPull.start.y;
        const forward = dx * spellPull.directionX + dy * spellPull.directionY;
        const sideways = dx * spellPull.directionY - dy * spellPull.directionX;
        const limit = min(spellPull.distance, spellPull.speed * (elapsed + networkSlackSeconds));
        if (forward < -positionSlack || forward > limit + positionSlack || abs(sideways) > positionSlack)
            return false;
        checkpoint = motion.position;
        checkpointTime = now;
        if (landing)
            spellPull = typeof(spellPull).init;
        return true;
    }

    /// Shows the player's move to those who see it: `opcode`, its guid, the move at the server's time, then `extra`.
    /// The possessed creature moves where the client says, as those who see it are shown.
    private void moveMover(const MovementInfo movement, Opcode opcode)
    {
        auto creature = cast(Creature) map.findObject(pets.activeMover);
        if (creature is null || !creature.alive)
            return;
        const p = movement.position;
        if (!env.clientData.isValidMapCoord(player.data.map, p.x, p.y, p.z, p.orientation))
            return;
        creature.movement.position = p;
        creature.movement.flags = movement.flags;
        MovementInfo relayed = movement;
        relayed.time = serverTime();
        map.sendToObservers(creature.guid, imported!"dmangos.protocol.movement".movementRelay(opcode, creature.guid, relayed));
        map.objectRelocated(creature);
    }

    /// The client says which unit it moves (as possession begins and ends): the server already knows.
    @Handles(Opcode.CMSG_SET_ACTIVE_MOVER, WorldState.inWorld)
    void handleSetActiveMover()
    {
    }

    package void relayMovement(Opcode opcode, const MovementInfo movement, scope const(ubyte)[] extra = null)
    {
        MovementInfo relayed = movement;
        relayed.time = serverTime();
        map.sendToWatchers(this, imported!"dmangos.protocol.movement".movementRelay(opcode, player.guid, relayed, extra));
    }

    /// Move a passenger between client heartbeats using the same path as the elevator's mesh.
    private void updateElevatorPassenger()
    {
        import core.time : msecs;
        import std.math : abs;
        import dmangos.world.objects : highGuidOf, HighGuid;
        import dmangos.world.objects.transports : passengerPosition;

        auto move = &player.movement;
        if (map is null || teleporting != Teleport.none || !move.has(MovementFlags.onTransport)
            || highGuidOf(move.transportGuid) != HighGuid.gameObject)
        {
            alignedElevator = 0;
            return;
        }

        const offset = move.transportOffset;
        Position elevator, current;
        float maxSpeed;
        if (!offset.isFinite || abs(offset.x) > 100 || abs(offset.y) > 100 || abs(offset.z) > 100
            || !fleet.elevatorPose(map, move.transportGuid, elevator, maxSpeed))
        {
            alignedElevator = 0;
            return;
        }
        passengerPosition(elevator.x, elevator.y, elevator.z, elevator.orientation,
            offset.x, offset.y, offset.z, offset.orientation, current.x, current.y, current.z, current.orientation);
        if (!env.clientData.isValidMapCoord(player.data.map, current.x, current.y, current.z, current.orientation))
            return;

        if (alignedElevator != move.transportGuid)
        {
            // The client may have reported the same offset from a slightly earlier phase of the path.
            const allowance = 5.0f + 0.4f * maxSpeed;
            const p = move.position;
            if (current.distanceSq(p) > allowance ^^ 2)
                return;
            alignedElevator = move.transportGuid;
        }
        if (move.position == current)
            return;

        move.position = current;
        checkpoint = current;
        const now = env.now();
        checkpointTime = now;
        if (now - lastElevatorMotion >= 250.msecs)
        {
            lastElevatorMotion = now;
            relayMovement(imported!"dmangos.protocol.movement".heartbeat, *move);
        }
        movedOn(*move, imported!"dmangos.protocol.movement".heartbeat);
    }

    /// The second half of taking a move (see `takeMovement`): where the player is now, for the map, the group,
    /// its zone and surroundings, and its fall.
    package(dmangos.world) void movedOn(const MovementInfo movement, Opcode opcode)
    {
        const p = movement.position;
        map.relocated(this);
        if (player is null)
            return; // a replica noticed the player and the new node owns it

        // Group members who do not see the player follow it on their map.
        if (distance2d(groupPositionAt, p) >= env.settings.visibilityRelocationLimit)
            if (auto group = groups.of(player.guid))
            {
                groupPositionAt = p;
                group.updatePlayerOutOfRange(this, GroupUpdate.position);
            }
        explorer.afterMove();
        surroundings.trackFall(movement, opcode);
        if (p.z < -500)
            surroundings.fellUnderMap();
    }

    /**
     * Whether the player can reach the reported position at its server-authorized speeds, with
     * the configured tolerance. A rejected move returns the player to the checkpoint.
     */
    bool passesSpeedCheck(Position position)
    {
        import core.time : seconds;
        import std.algorithm.comparison : max;

        // Accounts with permissions skip the speed check.
        if (!env.settings.movementSpeedCheck || isStaff)
            return true;
        const now = env.now();
        const elapsed = (now - checkpointTime).total!"msecs" / 1000.0;
        // This window can include movement before entering or leaving water.
        const fastest = max(player.speeds[MoveType.run], player.speeds[MoveType.swim]);
        const allowed = fastest * env.settings.movementSpeedTolerance * elapsed + env.settings.movementSpeedSlack;
        const moved = distance2d(checkpoint, position);
        if (moved > allowed)
        {
            warning!"%s: '%s' moved %.1f yards in %.1f seconds (at most %.1f allowed); put back"(remoteAddress,
                player.data.name, moved, elapsed, allowed);
            travel.teleportTo(player.data.map, checkpoint);
            return false;
        }
        if (now - checkpointTime >= 2.seconds)
        {
            checkpoint = position;
            checkpointTime = now;
        }
        return true;
    }

    /// Starts the movement check afresh at the player's position: at login and after teleports.
    package(dmangos.world) void resetMovementCheck()
    {
        checkpoint = player.position;
        checkpointTime = env.now();
        groupPositionAt = player.position;
    }

    static float distance2d(Position a, Position b)
    {
        import std.math : sqrt;

        return sqrt(a.distanceSq2d(b));
    }

    // -----------------------------------------------------------------------
    // Queries
    // -----------------------------------------------------------------------

    /// The client asks for a page (a book's, a letter's, a plaque's): it and each page after it, in turn.
    @Handles(Opcode.CMSG_PAGE_TEXT_QUERY, WorldState.inWorld)
    void handlePageTextQuery(const ClientPageTextQuery request)
    {
        uint page = request.page;
        foreach (_; 0 .. 64) // a chain of pages, not a loop
        {
            if (page == 0)
                break;
            import dmangos.protocol.query : pageTextQueryResponse;

            if (const p = page in env.worldData.pageTexts)
            {
                deliver(pageTextQueryResponse(page, p.text, p.next));
                page = p.next;
            }
            else
            {
                deliver(pageTextQueryResponse(page, "Item page missing.", 0));
                page = 0;
            }
        }
    }

    /// The client reads a carried item (one with pages): `SMSG_READ_ITEM_OK` and its guid; none there, not found.
    @Handles(Opcode.CMSG_READ_ITEM, WorldState.inWorld)
    void handleReadItem(const ClientReadItem request)
    {
        import dmangos.world.character.inventory : InventoryResult;

        auto item = player.inventory[request.bag, request.slot];
        if (item is null || item.proto is null || item.proto.details.pageText == 0)
            return bags.sendEquipError(InventoryResult.itemNotFound);
        deliver(imported!"dmangos.protocol.item".readItemOk(item.fullGuid));
    }

    @Handles(Opcode.CMSG_ITEM_QUERY_SINGLE, WorldState.inWorld)
    void handleItemQuery(const ClientItemQuerySingle request)
    {
        send(ServerItemQueryResponse(itemQueryResponse(request.entry, request.entry in env.worldData.items,
            env.worldData.spells)));
    }

    @Handles(Opcode.CMSG_CREATURE_QUERY, WorldState.inWorld)
    void handleCreatureQuery(const ClientObjectQuery request)
    {
        send(ServerCreatureQueryResponse(creatureQueryResponse(request.entry,
            request.entry in env.worldData.creatureTemplates)));
    }

    @Handles(Opcode.CMSG_GAMEOBJECT_QUERY, WorldState.inWorld)
    void handleGameObjectQuery(const ClientObjectQuery request)
    {
        send(ServerGameObjectQueryResponse(gameObjectQueryResponse(request.entry,
            request.entry in env.worldData.gameObjectTemplates)));
    }

    @Handles(Opcode.CMSG_QUERY_TIME, WorldState.inWorld)
    void handleQueryTime()
    {
        send(ServerQueryTimeResponse(cast(uint) env.unixTime));
    }

    @Handles(Opcode.CMSG_PLAYED_TIME, WorldState.inWorld)
    void handlePlayedTime()
    {
        const progress = player.progress(secondsInWorld());
        send(ServerPlayedTime(progress.totalTime, progress.levelTime));
    }

    // -----------------------------------------------------------------------
    // The character's own state
    // -----------------------------------------------------------------------

    /**
     * The client resets the player's dungeons (alone, or its group's as the leader): `SMSG_INSTANCE_RESET`
     * for each reset, `SMSG_INSTANCE_RESET_FAILED` (players still inside) for each that is not.
     */
    @Handles(Opcode.CMSG_RESET_INSTANCES, WorldState.inWorld)
    void handleResetInstances()
    {
        uint[] reset, busy;
        dungeons.resetDungeonsOf(player.guid, reset, busy);
        foreach (mapId; reset)
        {
            deliver(imported!"dmangos.protocol.instance".instanceReset(mapId));
        }
        foreach (mapId; busy)
        {
            enum uint playersInside = 0;
            deliver(imported!"dmangos.protocol.instance".instanceResetFailed(playersInside, mapId));
        }
    }

    // -----------------------------------------------------------------------
    // GM tickets: the player's side
    // -----------------------------------------------------------------------

    /// Says `text` in the GM channel (`gm_client_channel`): to everyone in it, or (`toAll` false) to this player only.
    package(dmangos.world) void ticketChannelSay(string text, bool toAll)
    {
        import dmangos.world.social.channelservice : ChannelOp;

        const channel = env.settings.gmClientChannel;
        if (channel.length == 0)
            return;
        if (toAll)
            context.channelCommand(this, ChannelOp.forcedSay, channel, text);
        else
            deliver(chatPacket(ChatType.CHAT_MSG_CHANNEL, Language.LANG_UNIVERSAL, player.guid,
                text, 0, channel));
    }

    /// The player's open ticket, if any.
    package bool openTicket(uint playerLow, out TicketRecord ticket)
    {
        foreach (t; env.worldDatabase.tickets(false))
            if (t.player == playerLow)
            {
                ticket = t;
                return true;
            }
        return false;
    }

    private void ticketResult(imported!"dmangos.protocol.ticket".TicketAnswer answer, uint result)
    {
        deliver(imported!"dmangos.protocol.ticket".ticketResult(answer, result));
    }

    /**
     * The player asks for help: its pending ticket goes (closed), and a new one is made with its words and
     * where it stands; the GM channel hears of it ("GmTicket:1:id:level:name").
     */
    @Handles(Opcode.CMSG_GMTICKET_CREATE, WorldState.inWorld)
    void handleTicketCreate(const ClientTicketCreate request)
    {
        import std.format : format;

        enum uint createSuccess = 2;
        TicketRecord t;
        t.map = request.map;
        t.x = request.x;
        t.y = request.y;
        t.z = request.z;
        t.text = request.text;
        TicketRecord pending;
        if (openTicket(cast(uint) player.guid, pending))
            env.worldDatabase.closeTicket(pending.id);
        t.player = cast(uint) player.guid;
        t.name = player.data.name;
        t.level = player.data.level;
        t.created = env.unixTime;
        t.id = env.worldDatabase.addTicket(t);
        if (!t.id)
            return;
        ticketResult(imported!"dmangos.protocol.ticket".TicketAnswer.created, createSuccess);
        ticketChannelSay(format!"GmTicket:1:%s:%s:%s"(t.id, t.level, t.name), true);
    }

    /// The player changes its ticket's words; the GM channel hears of it ("GmTicket:7:id").
    @Handles(Opcode.CMSG_GMTICKET_UPDATETEXT, WorldState.inWorld)
    void handleTicketUpdate(const ClientTicketUpdate request)
    {
        import std.format : format;

        enum uint updateSuccess = 4, updateError = 5;
        TicketRecord t;
        if (!openTicket(cast(uint) player.guid, t))
            return ticketResult(imported!"dmangos.protocol.ticket".TicketAnswer.textUpdated, updateError);
        env.worldDatabase.updateTicketText(t.id, request.text, env.unixTime);
        ticketResult(imported!"dmangos.protocol.ticket".TicketAnswer.textUpdated, updateSuccess);
        ticketChannelSay(format!"GmTicket:7:%s"(t.id), true);
    }

    /// The player takes its ticket back; the GM channel hears of it ("GmTicket:6:id").
    @Handles(Opcode.CMSG_GMTICKET_DELETETICKET, WorldState.inWorld)
    void handleTicketDelete()
    {
        import std.format : format;

        enum uint ticketDeleted = 9;
        TicketRecord t;
        const had = openTicket(cast(uint) player.guid, t);
        if (had)
            env.worldDatabase.closeTicket(t.id);
        ticketResult(imported!"dmangos.protocol.ticket".TicketAnswer.deleted, ticketDeleted);
        if (had)
            ticketChannelSay(format!"GmTicket:6:%s"(t.id), true);
    }

    /// The client asks for the player's ticket: its words, and how long it has waited.
    @Handles(Opcode.CMSG_GMTICKET_GETTICKET, WorldState.inWorld)
    void handleTicketGet()
    {
        enum uint hasText = 6, noTicket = 10;
        TicketRecord t;
        if (!openTicket(cast(uint) player.guid, t))
            return ticketResult(imported!"dmangos.protocol.ticket".TicketAnswer.got, noTicket);
        const days = (env.unixTime - t.created) / 86_400.0f;
        deliver(imported!"dmangos.protocol.ticket".ticketText(hasText, t.text, days));
    }

    /// The client asks whether tickets are taken (`.gmTicket toggle`).
    @Handles(Opcode.CMSG_GMTICKET_SYSTEMSTATUS, WorldState.inWorld)
    void handleTicketSystemStatus()
    {
        ticketResult(imported!"dmangos.protocol.ticket".TicketAnswer.systemStatus, tickets.on ? 1 : 0);
    }

    /// Whether the client's settings of `type` are the character's (else the account's): types 1, 3, 5, 6, 7.
    private static bool perCharacterData(uint type) pure nothrow @nogc @safe
    {
        enum uint perCharacterMask = 0xEA;
        return ((1u << type) & perCharacterMask) != 0;
    }

    /// The client saves its settings of a type (zlib-compressed; an empty size erases them).
    @Handles(Opcode.CMSG_UPDATE_ACCOUNT_DATA, WorldState.inWorld)
    void handleUpdateAccountData(const ClientUpdateAccountData request)
    {
        import std.zlib : uncompress;

        const type = request.type, size = request.size;
        if (type >= 8 || size > 0xFFFF)
            return;
        const perCharacter = perCharacterData(type);
        const owner = perCharacter ? cast(uint) player.guid : account.id;
        const(ubyte)[] data;
        if (size)
        {
            try
                data = cast(const(ubyte)[]) uncompress(request.data, size);
            catch (Exception e)
                return;
            // Kept as the text it is, without its final NUL.
            while (data.length && data[$ - 1] == 0)
                data = data[0 .. $ - 1];
        }
        env.worldDatabase.saveAccountData(perCharacter, owner, type, env.unixTime, data);
    }

    /// The client asks for its settings of a type: `SMSG_UPDATE_ACCOUNT_DATA`, compressed.
    @Handles(Opcode.CMSG_REQUEST_ACCOUNT_DATA, WorldState.inWorld)
    void handleRequestAccountData(const ClientRequestAccountData request)
    {
        if (request.type >= 8)
            return;
        const perCharacter = perCharacterData(request.type);
        const owner = perCharacter ? cast(uint) player.guid : account.id;
        const data = env.worldDatabase.accountData(perCharacter, owner, request.type);
        deliver(imported!"dmangos.protocol.client".updateAccountData(request.type, data));
    }

    /// The client asks for an item's name (and its inventory type).
    @Handles(Opcode.CMSG_ITEM_NAME_QUERY, WorldState.inWorld)
    void handleItemNameQuery(const ClientItemNameQuery request)
    {
        const item = request.entry in env.worldData.items;
        if (item is null)
            return;
        deliver(imported!"dmangos.protocol.query".itemNameQueryResponse(request.entry, item.details.name,
            cast(uint) item.inventoryType));
    }

    /// The player's mount rears up: those around see it.
    @Handles(Opcode.CMSG_MOUNTSPECIAL_ANIM, WorldState.inWorld)
    void handleMountSpecialAnim()
    {
        map.sendToWatchers(this, imported!"dmangos.protocol.unit".mountSpecialAnim(player.guid));
    }

    /// The client tells a player who whispered this one that they are ignored (`CHAT_MSG_IGNORED`).
    @Handles(Opcode.CMSG_CHAT_IGNORED, WorldState.inWorld)
    void handleChatIgnored(const ClientGuid request)
    {
        if (auto other = players.onlinePlayer(request.guid))
            if (other.player !is null)
                other.deliver(chatPacket(ChatType.CHAT_MSG_IGNORED, Language.LANG_UNIVERSAL,
                    player.guid, player.data.name));
    }

    /// The client reports a bug or makes a suggestion: kept in `bugreport`.
    @Handles(Opcode.CMSG_BUG, WorldState.inWorld)
    void handleBug(const ClientBug request)
    {
        info!"%s: '%s' %s (%s)"(remoteAddress, player.data.name,
            request.suggestion ? "made a suggestion" : "reported a bug", request.type);
        env.worldDatabase.saveBugReport(request.type, request.content);
    }

    /// The client hides or shows the player's helm, or its cloak.
    @Handles(Opcode.CMSG_TOGGLE_HELM, WorldState.inWorld)
    void handleToggleHelm()
    {
        import dmangos.world.character.player : PlayerFlags;
        import dmangos.world.objects.updatefields : PLAYER_FLAGS;

        player.values.set!PLAYER_FLAGS(player.values.get!PLAYER_FLAGS ^ PlayerFlags.hideHelm);
        flushPlayerChanges();
    }

    /// ditto
    @Handles(Opcode.CMSG_TOGGLE_CLOAK, WorldState.inWorld)
    void handleToggleCloak()
    {
        import dmangos.world.character.player : PlayerFlags;
        import dmangos.world.objects.updatefields : PLAYER_FLAGS;

        player.values.set!PLAYER_FLAGS(player.values.get!PLAYER_FLAGS ^ PlayerFlags.hideCloak);
        flushPlayerChanges();
    }

    /// The client's own emote (only none and the wave are allowed): those who see the player see it.
    @Handles(Opcode.CMSG_EMOTE, WorldState.inWorld)
    void handleEmote(const ClientEmote request)
    {
        import dmangos.world.character.player : DeathState;

        enum uint emoteNone = 0, emoteWave = 3;
        if (player.deathState != DeathState.alive || (request.emote != emoteNone && request.emote != emoteWave))
            return;
        auras.interrupt(AuraInterrupt.animCancels);
        const emote = imported!"dmangos.protocol.packet".packet(ServerEmote(request.emote, player.guid));
        map.sendToWatchers(this, emote, true);
    }

    /// The client inspects a player: one it may not attack, within 28 yards, is shown (`SMSG_INSPECT`).
    @Handles(Opcode.CMSG_INSPECT, WorldState.inWorld)
    void handleInspect(const ClientGuid request)
    {
        import dmangos.world.combat.relations : canAttack;

        auto other = players.onlinePlayer(request.guid);
        if (other is null || other.player is null || other.map !is map)
            return;
        const a = player.position, b = other.player.position;
        if (a.distanceSq(b) > 28.0f ^^ 2)
            return;
        if (env.clientData.teamForRace(player.data.race) != env.clientData.teamForRace(other.player.data.race)
            || (other !is this && canAttack(melee.relatingNow(), other.melee.relatingNow(), env.clientData)))
            return;
        deliver(imported!"dmangos.protocol.unit".inspect(request.guid));
    }

    /**
     * The client unlearns a skill (a profession): one its race and class may unlearn
     * (`SkillRaceClassInfo.dbc`'s flag 0x20) goes, with the spells it taught by itself.
     */
    @Handles(Opcode.CMSG_UNLEARN_SKILL, WorldState.inWorld)
    void handleUnlearnSkill(const ClientUnlearnSkill request)
    {
        enum uint canUnlearn = 0x20;
        if (request.skill == 0 || request.skill > ushort.max || player.skillValue(request.skill)[1] == 0)
            return;
        const raceMask = 1u << (player.data.race - 1), classMask = 1u << (player.data.classId - 1);
        bool may;
        foreach (ref info; env.clientData.skillRaceClassInfos.rows)
            if (info.skillId == request.skill && (info.raceMask == 0 || (info.raceMask & raceMask))
                    && (info.classMask == 0 || (info.classMask & classMask)) && (info.flags & canUnlearn))
                may = true;
        if (!may)
            return;
        player.setSkill(request.skill, 0, 0);
        env.worldDatabase.saveSkill(player.data.guid, request.skill, 0, 0);
        // Every spell of the skill goes, however it was learned (`UpdateSkillTrainedSpells` removing the skill): the
        // profession's own rank spells too, which gives a primary profession's slot back (`unlearn`).
        foreach (ability; env.clientData.abilitiesForSkill(request.skill))
            gmActions.unlearn(ability.spellId);
        flushPlayerChanges();
    }

    @Handles(Opcode.CMSG_STANDSTATECHANGE, WorldState.inWorld)
    void handleStandStateChange(const ClientStandStateChange request)
    {
        enum : uint { stand = 0, sit = 1, sleep = 3, kneel = 8 }
        if (request.state != stand && request.state != sit && request.state != sleep && request.state != kneel)
            return;
        auras.interrupt(AuraInterrupt.animCancels);
        player.setStandState(cast(ubyte) request.state);
        if (request.state == stand)
            auras.interrupt(AuraInterrupt.standingCancels); // food and drink end
        flushPlayerChanges();
        send(ServerStandStateUpdate(cast(ubyte) request.state));
    }

    @Handles(Opcode.CMSG_SET_ACTION_BUTTON, WorldState.inWorld)
    void handleSetActionButton(const ClientSetActionButton request)
    {
        if (request.button >= maxActionButtons)
            return;
        const action = request.packed & 0x00FF_FFFF;
        const type = cast(ubyte)(request.packed >> 24);
        if (request.packed != 0 && !env.worldData.isActionButtonDataValid(CreateAction(request.button, action, type)))
        {
            warning!"%s: '%s' tried to put invalid action %s (type %s) on button %s"(remoteAddress,
                player.data.name, action, type, request.button);
            return;
        }
        player.actionButtons[request.button] = request.packed;
        env.worldDatabase.setActionButton(player.data.guid, request.button, action, type);
    }

    @Handles(Opcode.CMSG_SET_ACTIONBAR_TOGGLES, WorldState.inWorld)
    void handleSetActionBarToggles(const ClientSetActionBarToggles request)
    {
        player.values.setByte!PLAYER_FIELD_BYTES(2, request.toggles);
        player.values.clearChanges(); // the client already shows it
    }

    @Handles(Opcode.CMSG_TUTORIAL_FLAG, WorldState.inWorld)
    void handleTutorialFlag(const ClientTutorialFlag request)
    {
        if (request.flag >= 32 * player.data.tutorials.length)
            return;
        player.data.tutorials[request.flag / 32] |= 1u << (request.flag % 32);
        env.worldDatabase.saveTutorials(account.id, player.data.tutorials);
    }

    /// Marks every tutorial as seen.
    @Handles(Opcode.CMSG_TUTORIAL_CLEAR, WorldState.inWorld)
    void handleTutorialClear()
    {
        player.data.tutorials[] = uint.max;
        env.worldDatabase.saveTutorials(account.id, player.data.tutorials);
    }

    /// Shows every tutorial again.
    @Handles(Opcode.CMSG_TUTORIAL_RESET, WorldState.inWorld)
    void handleTutorialReset()
    {
        player.data.tutorials[] = 0;
        env.worldDatabase.saveTutorials(account.id, player.data.tutorials);
    }

    @Handles(Opcode.CMSG_SET_SELECTION, WorldState.inWorld)
    void handleSetSelection(const ClientSetSelection request)
    {
        if (classRules.reactiveLeft[imported!"dmangos.world.spells.classspells".ClassRules.ReactiveKind.overpower] > 0 && spells.comboTarget && request.guid != spells.comboTarget
                && request.guid != player.values.get!UNIT_FIELD_TARGET)
        {
            classRules.reactiveLeft[imported!"dmangos.world.spells.classspells".ClassRules.ReactiveKind.overpower] = 0;
            spells.clearComboPoints();
        }
        player.setTarget(request.guid); // others see whom the player has targeted
        flushPlayerChanges();
    }

    // -----------------------------------------------------------------------
    // Chat
    // -----------------------------------------------------------------------

    /**
     * A chat message, by its type. The GM parts: flood protection for
     * players without permissions, the moderator's mute, commands in the chat types they are read
     * from, everyone understanding staff with `staff.support`, and the GM tag.
     */
    @Handles(Opcode.CMSG_MESSAGECHAT, WorldState.inWorld)
    void handleMessageChat(const ClientChat chat)
    {
        if (chat.language == Language.LANG_ADDON)
            return; // addon messages are ignored
        const config = env.settings;
        const now = env.unixTime;
        if (!isStaff && config.floodLines && config.floodSeconds)
        {
            if (now >= floodTime)
            {
                floodLines = 0;
                floodTime = now + config.floodSeconds;
            }
            if (++floodLines > config.floodLines)
            {
                if (config.floodMessage)
                    systemMessage(format!("Your message has triggered serverside flood protection. "
                        ~ "You can speak again in %s seconds.")(floodTime - now));
                return;
            }
        }
        switch (chat.type)
        {
        case ChatType.CHAT_MSG_EMOTE, ChatType.CHAT_MSG_SAY, ChatType.CHAT_MSG_YELL, ChatType.CHAT_MSG_WHISPER,
            ChatType.CHAT_MSG_CHANNEL:
            if (account.muteTime && account.muteTime >= now) // `.account mute`
                return systemMessage("Your voice is currently muted by a moderator.");
            break;
        default:
            break;
        }

        // The `c` permission, and with shared chat everyone, are understood by all.
        Language language = chat.language;
        if (allowsStaff("staff.support") || config.allowTwoSideInteractionChat)
            language = Language.LANG_UNIVERSAL;
        else if (config.allowTwoSideInteractionGroup && (chat.type == ChatType.CHAT_MSG_PARTY
            || chat.type == ChatType.CHAT_MSG_RAID || chat.type == ChatType.CHAT_MSG_RAID_LEADER
            || chat.type == ChatType.CHAT_MSG_RAID_WARNING))
            language = Language.LANG_UNIVERSAL;
        else
        {
            // Curse of Tongues: `SPELL_AURA_MOD_LANGUAGE` makes it speak the aura's tongue (CMaNGOS's `HandleMessagechatOpcode`).
            import dmangos.world.spells.ids : AuraType;

            foreach (aura; player.auras.list)
                foreach (i; 0 .. 3)
                    if ((aura.effects & (1 << i)) && aura.type(i) == AuraType.modLanguage)
                        language = cast(Language) aura.misc(i);
        }

        if (chat.type == ChatType.CHAT_MSG_AFK || chat.type == ChatType.CHAT_MSG_DND)
            return setAway(chat.type, chat.text);
        if (chat.text.length == 0)
            return;
        switch (chat.type)
        {
        case ChatType.CHAT_MSG_SAY, ChatType.CHAT_MSG_YELL, ChatType.CHAT_MSG_PARTY, ChatType.CHAT_MSG_RAID,
            ChatType.CHAT_MSG_RAID_LEADER, ChatType.CHAT_MSG_RAID_WARNING, ChatType.CHAT_MSG_GUILD,
            ChatType.CHAT_MSG_OFFICER, ChatType.CHAT_MSG_CHANNEL:
            if (commands.parseCommands(chat.text))
                return;
            break;
        default:
            break;
        }

        switch (chat.type)
        {
        case ChatType.CHAT_MSG_SAY:
            sayAround(chat.type, language, chat.text, config.listenRangeSay);
            break;
        case ChatType.CHAT_MSG_YELL:
            sayAround(chat.type, language, chat.text, config.listenRangeYell);
            break;
        case ChatType.CHAT_MSG_EMOTE:
            sayAround(chat.type, Language.LANG_UNIVERSAL, chat.text, config.listenRangeTextEmote);
            break;
        case ChatType.CHAT_MSG_WHISPER:
            whisper(chat.target, chat.text);
            break;
        case ChatType.CHAT_MSG_PARTY:
            if (auto group = groups.of(player.guid))
                group.broadcast(chatPacket(chat.type, language, player.guid, chat.text,
                    player.chatTag), group.subGroupOf(player.guid));
            break;
        case ChatType.CHAT_MSG_RAID:
        case ChatType.CHAT_MSG_RAID_LEADER:
            auto raid = groups.of(player.guid);
            if (raid is null || !raid.isRaid
                || chat.type == ChatType.CHAT_MSG_RAID_LEADER && !raid.isLeader(player.guid))
                break;
            raid.broadcast(chatPacket(chat.type, language, player.guid, chat.text,
                player.chatTag));
            break;
        case ChatType.CHAT_MSG_RAID_WARNING:
            auto group = groups.of(player.guid);
            if (group is null)
                break;
            if (group.isRaid ? !group.isLeader(player.guid) && !group.isAssistant(player.guid)
                : config.chatRestrictedRaidWarnings)
                break;
            group.broadcast(chatPacket(chat.type, language, player.guid, chat.text,
                player.chatTag));
            break;
        case ChatType.CHAT_MSG_CHANNEL:
        {
            import dmangos.world.data.clientdata : Team;
            import dmangos.world.session.opcodes : languageSkills;

            if (!allowsStaff("staff.support") && !config.allowTwoSideInteractionChat)
            {
                if (chat.language != Language.LANG_UNIVERSAL)
                {
                    const skill = chat.language in languageSkills;
                    if (skill is null)
                        return systemMessage("Unknown language.");
                    if (!player.skillValue(*skill)[1])
                        return systemMessage("You have not learned that language.");
                }
                if (language == Language.LANG_UNIVERSAL)
                    language = env.clientData.teamForRace(player.data.race) == Team.horde
                        ? Language.LANG_ORCISH : Language.LANG_COMMON;
            }
            context.channelCommand(this, ChannelOp.say, chat.channel, chat.text, language);
            break;
        }
        case ChatType.CHAT_MSG_BATTLEGROUND, ChatType.CHAT_MSG_BATTLEGROUND_LEADER:
            if (commands.parseCommands(chat.text))
                return;
            if (auto copy = battlefield.current())
                copy.teamChat(player.guid, chat.type, language, chat.text, player.chatTag);
            break;
        case ChatType.CHAT_MSG_GUILD, ChatType.CHAT_MSG_OFFICER:
            guild.chat(chat.type == ChatType.CHAT_MSG_OFFICER, language, chat.text);
            break;
        default:
            trace!"%s: chat type %s is not supported yet"(remoteAddress, chat.type);
            break;
        }
    }

    /// Who is online, on this node and (in a cluster) on the others.
    @Handles(Opcode.CMSG_WHO, WorldState.inWorld)
    void handleWho(const ClientWho request)
    {
        WhoEntry[] candidates;
        foreach (who; players.onlinePlayers)
        {
            const p = who.character;
            candidates ~= WhoEntry(p.data.name, "", p.data.level, p.data.classId, p.data.race, p.data.zone,
                cast(uint) env.clientData.teamForRace(p.data.race), who.security);
        }
        foreach (ref r; context.remotePlayers)
            candidates ~= WhoEntry(r.entry.name, "", r.entry.level, r.entry.classId, r.entry.race, r.entry.zone,
                cast(uint) env.clientData.teamForRace(r.entry.race), r.entry.security);
        const config = env.settings;
        string areaName(uint zone)
        {
            if (const area = env.clientData.areas.lookup(zone))
                return area.name[0];
            return "";
        }
        deliver(whoList(request, candidates, cast(uint) env.clientData.teamForRace(player.data.race),
            security, config.allowTwoSideWhoList, config.gmLevelInWhoList, config.maxWhoListReturns, &areaName));
    }

    /// Everyone within `range` yards hears it, the speaker included (say, yell, text emotes).
    void sayAround(ChatType type, Language language, string text, float range)
    {
        if (teleporting == Teleport.far)
            return;
        const said = chatPacket(type, language, player.guid, text, player.chatTag);
        auto copy = type == ChatType.CHAT_MSG_EMOTE ? battlefield.current() : null;
        if (copy is null || !copy.crossRealm)
            return map.sendInRange(player.position, range, said);

        // A player emote normally gets its speaker from the name cache. Its emote formatter uses the bare name.
        foreach (who; map.near(player.position, range))
            if (const speaker = copy.foreignChatName(who.character.guid, player.guid))
                who.deliver(chatPacket(ChatType.CHAT_MSG_TEXT_EMOTE, language, player.guid, speaker ~ " " ~ text,
                    player.chatTag));
            else
                who.deliver(said);
    }

    /**
     * A whisper: anyone online, of the same
     * faction unless one of the two has GM permissions; an away or busy player's message comes back.
     * A player whispering a GM with the GM tag on gets an automatic reply instead, unless the GM
     * allowed it (`.gm allowwhispers`).
     */
    void whisper(string to, string text)
    {
        import dmangos.world.session.whisper : deliverWhisper, WhisperFrom;

        const from = WhisperFrom(player.guid, player.data.race, isStaff, player.chatTag);
        import dmangos.world.core.online : OnlinePlayer;
        OnlinePlayer target = players.onlinePlayer(to);
        if (target is null)
            if (auto copy = battlefield.current())
                target = copy.alliedWhisperTarget(player.guid, to);
        if (target !is null)
            return deliverWhisper(target, from, text, env.settings.allowTwoSideInteractionChat,
                (ulong sender) => grouping.sessionOf(target).allowsWhispersFrom(sender),
                (ubyte race) => cast(uint) env.clientData.teamForRace(race), (Opcode op, const(ubyte)[] b) => deliver(op, b));
        // Another node's player: its node checks and delivers, and answers this one.
        const remote = players.remotePlayer(to);
        if (remote is null || cluster.whisperRemote is null)
            return send(ServerChatPlayerNotFound(to));
        cluster.whisperRemote(remote.node, remote.entry.guid, from, text);
    }

    /// Whether this player, a GM with its tag on, hears whispers from `sender` (`.gm allowwhispers`).
    package(dmangos.world) bool allowsWhispersFrom(ulong sender)
    {
        return (sender in gmTargets) !is null;
    }

    /**
     * `/afk` and `/dnd`: set with a message, or
     * the default one; the same command without a message clears it; the two exclude each other.
     */
    void setAway(ChatType type, string message)
    {
        const flag = type == ChatType.CHAT_MSG_AFK ? PlayerFlags.afk : PlayerFlags.dnd;
        const other = flag == PlayerFlags.afk ? PlayerFlags.dnd : PlayerFlags.afk;
        const defaultMessage = flag == PlayerFlags.afk ? "Away from Keyboard" : "Do not Disturb";
        if (player.hasFlag(flag))
        {
            if (message.length == 0)
                player.setFlag(flag, false);
            else
                player.autoReply = message;
        }
        else
        {
            player.autoReply = message.length ? message : defaultMessage;
            player.setFlag(other, false);
            player.setFlag(flag, true);
        }
        flushPlayerChanges();
        if (auto group = groups.of(player.guid))
            group.updatePlayerOutOfRange(this, GroupUpdate.status);
    }

    /// A text emote: the animation for those who see the player, the text for those in range.
    @Handles(Opcode.CMSG_TEXT_EMOTE, WorldState.inWorld)
    void handleTextEmote(const ClientTextEmote request)
    {
        if (teleporting == Teleport.far)
            return;
        enum : uint { oneshotNone = 0, stateSleep = 12, stateSit = 13, stateKneel = 68 }
        const textEntry = env.clientData.emotesText.lookup(request.textEmote);
        if (textEntry is null)
            return;

        // A one-shot animation, or a state that lasts until the player moves.
        const emote = textEntry.emote;
        if (emote != oneshotNone && emote != stateSleep && emote != stateSit && emote != stateKneel)
            auras.interrupt(AuraInterrupt.animCancels);
        if (emote != oneshotNone && emote != stateSleep && emote != stateSit && emote != stateKneel)
            if (const entry = env.clientData.emotes.lookup(emote))
            {
                if (entry.emoteType)
                {
                    player.setEmoteState(emote);
                    flushPlayerChanges();
                }
                else
                    map.sendToWatchers(this, imported!"dmangos.protocol.packet".packet(ServerEmote(emote, player.guid)), true);
            }

        // "<player> waves at <target>." for everyone within the text emote range.
        string targetName;
        auto copy = battlefield.current();
        const crossRealm = copy !is null && copy.crossRealm;
        if (const target = crossRealm ? copy.memberSession(request.target) : players.onlinePlayer(request.target))
            targetName = target.character.data.name;
        else if (auto creature = cast(Creature) map.findObject(request.target))
        {
            targetName = creature.template_.name;
            // Its script hears it.
            if (creature.ai !is null && creature.alive)
                creature.ai.receivedEmote(player.guid, request.textEmote, map);
        }
        const range = env.settings.listenRangeTextEmote;
        import dmangos.protocol.chat : textEmote;

        const basePacket = textEmote(player.guid, request.textEmote, request.emoteNum, targetName);
        if (!crossRealm)
            return map.sendInRange(player.position, range, basePacket);

        // The 1.12 emote packet carries the target's name and the sender's GUID. FrameXML displays a text-emote
        // chat line verbatim, allowing the foreign sender's realm to appear without changing the name cache.
        foreach (who; map.near(player.position, range))
        {
            const viewer = who.character.guid;
            const foreignTarget = copy.foreignChatName(viewer, request.target);
            const name = foreignTarget.length ? foreignTarget : targetName;
            if (const speaker = copy.foreignChatName(viewer, player.guid))
                if (const line = observerEmote(*textEntry, speaker, name, viewer == request.target))
                {
                    who.deliver(chatPacket(ChatType.CHAT_MSG_TEXT_EMOTE,
                        Language.LANG_UNIVERSAL, player.guid, line, player.chatTag));
                    continue;
                }
            who.deliver(foreignTarget.length
                ? textEmote(player.guid, request.textEmote, request.emoteNum, foreignTarget) : basePacket);
        }
    }

    /// How an onlooker or the target sees a built-in emote, from the extracted client strings.
    string observerEmote(const ref EmotesTextEntry entry, string speaker, string target, bool targetsViewer)
    {
        import dmangos.world.instances.battleground : formatServerString;

        enum untargeted = 4, targeted = 0, atYou = 1, femaleOffset = 8;
        string patternFor(size_t index)
        {
            if (player.data.gender != 0)
                if (const female = env.clientData.emotesTextData.lookup(entry.text[index + femaleOffset]))
                    if (const text = female.text)
                        return text;
            if (const row = env.clientData.emotesTextData.lookup(entry.text[index]))
                return row.text;
            return null;
        }

        const index = targetsViewer ? atYou : target.length ? targeted : untargeted;
        auto pattern = patternFor(index);
        if (!pattern.length && index != untargeted)
            pattern = patternFor(untargeted);
        return pattern.length ? formatServerString(pattern, [speaker, target]) : null;
    }
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

version (unittest)
{
    import core.time : MonoTime, seconds;
    import std.algorithm.searching : count;
    import std.typecons : tuple;
    import dmangos.world.tests.testclient;
}

/// Entering the world, playing a little, logging out and disconnecting from the world.
unittest
{
    import std.zlib : uncompress;
    import dmangos.world.objects.movement : MovementInfo, Position;
    import dmangos.world.objects : lowGuid;
    import dmangos.world.character.player : CharacterData, ItemRecord;
    import dmangos.world.character.playercreate : NewSkill, NewSpell;
    import dmangos.world.data.worlddata : CreateAction;

    auto db = newDatabase();
    CharacterData anduin;
    anduin.guid = 7;
    anduin.account = 4;
    anduin.name = "Anduin";
    anduin.race = raceHuman;
    anduin.classId = classWarrior;
    anduin.level = 1;
    anduin.position = Position(-8949.95f, -132.493f, 83.5312f, 0);
    anduin.zone = 12;
    anduin.items = [ItemRecord(0, 15, 100, itemSword, 0, 0, 1, 0, "", 0, "", 0, 20),
        ItemRecord(0, 3, 101, itemShirt, 0, 0, 1, 0, "", 0, "", 0, 0),
        ItemRecord(0, 23, 102, itemHearthstone, 0, 0, 1, 0, "", 0, "", 0, 0)];
    anduin.skills = [NewSkill(skillSwords, 1, 5)];
    anduin.spells = [NewSpell(spellOneHandedSwords, true, false), NewSpell(spellLanguageCommon, true, false)];
    anduin.actions = [CreateAction(0, spellOneHandedSwords, 0)];
    db.loadable[7] = anduin;
    CharacterData stranger = anduin;
    stranger.guid = 50;
    stranger.account = 9;
    db.loadable[50] = stranger;

    auto context = newCreationContext(db);
    auto client = TestClient(new WorldSession(context, "127.0.0.1"), testKey);
    authenticate(client);

    client.write(Opcode.CMSG_PLAYER_LOGIN, ClientPlayerLogin(50));
    assert(client.read()[0].body_ == [ubyte(CharacterLoginFailure.CHAR_LOGIN_NO_CHARACTER)], "not their character");

    client.write(Opcode.CMSG_PLAYER_LOGIN, ClientPlayerLogin(7));
    const login = client.read();
    auto opcodes = opcodesOf(login);
    // Then the creatures and objects around Northshire Abbey, after the login packets.
    assert(opcodes[$ - 1] == Opcode.SMSG_COMPRESSED_UPDATE_OBJECT);
    opcodes = opcodes[0 .. $ - 1];
    with (Opcode)
        assert(opcodes == [SMSG_LOGIN_VERIFY_WORLD, SMSG_ACCOUNT_DATA_TIMES, SMSG_EXPECTED_SPAM_RECORDS,
            SMSG_MESSAGECHAT, SMSG_MESSAGECHAT, SMSG_MESSAGECHAT, SMSG_SET_REST_START, SMSG_BINDPOINTUPDATE,
            SMSG_TUTORIAL_FLAGS, SMSG_INITIAL_SPELLS, SMSG_ACTION_BUTTONS, SMSG_INITIALIZE_FACTIONS,
            SMSG_LOGIN_SETTIMESPEED, SMSG_SET_PROFICIENCY, SMSG_SET_PROFICIENCY, SMSG_COMPRESSED_UPDATE_OBJECT,
            SMSG_FRIEND_LIST, SMSG_IGNORE_LIST, SMSG_INIT_WORLD_STATES, SMSG_WEATHER]);
    assert(client.session.state == WorldState.inWorld && (7 in db.online) !is null);
    assert(db.homeBinds[7].zone == 12, "a character without a home gets its start position");

    auto verify = ByteReader(login[0].body_);
    assert(deserialize!ServerLoginVerifyWorld(verify).x == anduin.position.x);
    auto spellsReader = ByteReader(login[9].body_);
    const book = deserialize!ServerInitialSpells(spellsReader).spells;
    assert(book.canFind(InitialSpell(spellOneHandedSwords)) && book.canFind(InitialSpell(spellPassiveTrainer)),
        "saved spells and the re-learned default ones");
    // The update creates three items and the player.
    const update = cast(const(ubyte)[]) uncompress(login[15].body_[4 .. $]);
    assert(update.length == (login[15].body_[0] | login[15].body_[1] << 8) && update[0] == 4);

    // Movement is remembered.
    MovementInfo step;
    step.position = Position(-8950, -130, 83.5f, 0.5f);
    ByteWriter moveBody;
    step.write(moveBody);
    client.write(Opcode.MSG_MOVE_HEARTBEAT, moveBody.data);
    assert(client.session.character.movement.position == Position(-8950, -130, 83.5f, 0.5f));

    // Queries.
    client.write(Opcode.CMSG_NAME_QUERY, ClientNameQuery(7));
    auto nameReader = ByteReader(client.read()[0].body_);
    const name = deserialize!ServerNameQueryResponse(nameReader);
    assert(name.name == "Anduin" && name.race == raceHuman && name.classId == classWarrior);
    client.write(Opcode.CMSG_ITEM_QUERY_SINGLE, ClientItemQuerySingle(itemSword, 0));
    const item = client.read();
    assert(item[0].opcode == Opcode.SMSG_ITEM_QUERY_SINGLE_RESPONSE && item[0].body_[0 .. 4] == [25, 0, 0, 0]);
    client.write(Opcode.CMSG_ITEM_QUERY_SINGLE, ClientItemQuerySingle(424242, 0));
    assert(client.read()[0].body_.length == 4);

    // Chat comes back to the speaker; sitting down updates the player.
    ByteWriter say;
    say.put(uint(ChatType.CHAT_MSG_SAY));
    say.put(uint(Language.LANG_COMMON));
    say.putCString("hello");
    client.write(Opcode.CMSG_MESSAGECHAT, say.data);
    const heard = client.read();
    assert(heard.length == 1 && heard[0].opcode == Opcode.SMSG_MESSAGECHAT);
    assert(heard[0].body_[$ - 7 .. $] == ['h', 'e', 'l', 'l', 'o', 0, 0]);
    client.write(Opcode.CMSG_STANDSTATECHANGE, ClientStandStateChange(1));
    const sat = client.read();
    // A values block carries the whole 41-word field mask, so it is big enough to be compressed.
    assert(sat.length == 2 && sat[0].opcode == Opcode.SMSG_COMPRESSED_UPDATE_OBJECT && sat[1].body_ == [1]);

    // Settings are saved as they change.
    client.write(Opcode.CMSG_SET_ACTION_BUTTON, ClientSetActionButton(5, spellLanguageCommon));
    assert(db.actionButtonWrites == [[7, 5, spellLanguageCommon, 0]]);
    client.write(Opcode.CMSG_TUTORIAL_FLAG, ClientTutorialFlag(33));
    assert(db.tutorialSaves[4][1] == 2);

    // The character screen's opcodes are not handled in the world.
    client.write(Opcode.CMSG_CHAR_ENUM, null);
    assert(client.read().length == 0);

    // Logging out saves where the character is and returns to the character screen.
    client.write(Opcode.CMSG_LOGOUT_REQUEST, null);
    const logout = client.read();
    assert(logout.length == 2 && logout[0].body_ == [0, 0, 0, 0, 1] && logout[1].opcode == Opcode.SMSG_LOGOUT_COMPLETE);
    assert(client.session.state == WorldState.characterScreen && (7 in db.online) is null);
    assert(db.progressSaves.length == 1 && db.progressSaves[0].position == Position(-8950, -130, 83.5f, 0.5f));
    assert(db.progressSaves[0].cinematic == 1, "the intro is not shown again");

    // Disconnecting from the world saves too.
    client.write(Opcode.CMSG_PLAYER_LOGIN, ClientPlayerLogin(7));
    client.read();
    client.session.disconnected();
    assert(db.progressSaves.length == 2 && (7 in db.online) is null);
    assert(client.session.state == WorldState.closed && context.sessionCount == 0);
}

/// Two players on one map: they see each other, each other's moves, chat and emotes, and part again.
unittest
{
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : emotesFormat, emotesTextFormat;
    import dmangos.world.data.database : WorldAccount;
    import dmangos.world.objects.movement : MovementFlags, MovementInfo, Position;
    import dmangos.world.character.player : CharacterData;

    auto db = newDatabase();
    WorldAccount second = db.accounts["PLAYER"];
    second.id = 5;
    second.username = "SECOND";
    db.accounts["SECOND"] = second;
    foreach (t; [tuple(7u, "Anduin", 4u, classWarrior, 0.0f), tuple(8u, "Jaina", 5u, classMage, 20.0f)])
    {
        const guid = t[0], name = t[1], account = t[2], classId = t[3], x = t[4];
        CharacterData c;
        c.guid = guid;
        c.account = account;
        c.name = name;
        c.race = raceHuman;
        c.classId = classId;
        c.level = 1;
        c.cinematic = 1;
        c.position = Position(x, 0, 0);
        db.loadable[guid] = c;
    }
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    // /wave: text emote 101 plays the one-shot animation 3.
    auto waveText = new uint[emotesTextFormat.length];
    waveText[0] = 101;
    waveText[2] = 3;
    context.client.emotesText = typeof(context.client.emotesText).parse(buildDbc(emotesTextFormat, [waveText]), "");
    context.client.emotes = typeof(context.client.emotes).parse(buildDbc(emotesFormat, [[3u, 0, 0, 0, 0, 0, 0]]), "");

    auto anduin = TestClient(new WorldSession(context, "127.0.0.1"), testKey);
    auto jaina = TestClient(new WorldSession(context, "127.0.0.2"), testKey);
    authenticate(anduin);
    authenticate(jaina, "SECOND");

    // Anduin enters alone; then Jaina, 20 yards away: each is created for the other.
    anduin.write(Opcode.CMSG_PLAYER_LOGIN, ClientPlayerLogin(7));
    assert(opcodesOf(anduin.read()).count(Opcode.SMSG_COMPRESSED_UPDATE_OBJECT) == 1, "only itself");
    jaina.write(Opcode.CMSG_PLAYER_LOGIN, ClientPlayerLogin(8));
    assert(opcodesOf(jaina.read()).count(Opcode.SMSG_COMPRESSED_UPDATE_OBJECT) == 2, "itself, then Anduin");
    assert(opcodesOf(anduin.read()) == [Opcode.SMSG_COMPRESSED_UPDATE_OBJECT], "Jaina appears");
    assert(context.map(0).seeEachOther(7, 8) && context.worldPopulation == 2);

    // Names of online players.
    anduin.write(Opcode.CMSG_NAME_QUERY, ClientNameQuery(8));
    auto nameReader = ByteReader(anduin.read()[0].body_);
    assert(deserialize!ServerNameQueryResponse(nameReader).name == "Jaina");

    // Jaina walks: Anduin sees the same opcode, with her guid in front.
    MovementInfo step;
    step.flags = MovementFlags.forward;
    step.position = Position(25, 0, 0);
    ByteWriter body_;
    step.write(body_);
    jaina.write(Opcode.MSG_MOVE_START_FORWARD, body_.data);
    const moved = anduin.read();
    assert(moved.length == 1 && moved[0].opcode == Opcode.MSG_MOVE_START_FORWARD);
    auto moveReader = ByteReader(moved[0].body_);
    assert(moveReader.readPackedGuid() == 8 && MovementInfo.read(moveReader).position == Position(25, 0, 0));
    assert(jaina.read().length == 0, "the mover is not told about its own move");

    // Say reaches 25 yards (they are 25 apart), whispers reach anyone online.
    ByteWriter say;
    say.put(uint(ChatType.CHAT_MSG_SAY));
    say.put(uint(Language.LANG_COMMON));
    say.putCString("hello");
    jaina.write(Opcode.CMSG_MESSAGECHAT, say.data);
    assert(opcodesOf(anduin.read()) == [Opcode.SMSG_MESSAGECHAT]
        && opcodesOf(jaina.read()) == [Opcode.SMSG_MESSAGECHAT]);
    ByteWriter whisper;
    whisper.put(uint(ChatType.CHAT_MSG_WHISPER));
    whisper.put(uint(Language.LANG_COMMON));
    whisper.putCString("anduin");
    whisper.putCString("psst");
    jaina.write(Opcode.CMSG_MESSAGECHAT, whisper.data);
    assert(anduin.read()[0].body_[0] == ChatType.CHAT_MSG_WHISPER
        && jaina.read()[0].body_[0] == ChatType.CHAT_MSG_WHISPER_INFORM);
    ByteWriter nobody;
    nobody.put(uint(ChatType.CHAT_MSG_WHISPER));
    nobody.put(uint(Language.LANG_COMMON));
    nobody.putCString("Nobody");
    nobody.putCString("hi");
    jaina.write(Opcode.CMSG_MESSAGECHAT, nobody.data);
    assert(opcodesOf(jaina.read()) == [Opcode.SMSG_CHAT_PLAYER_NOT_FOUND]);

    // /wave at Anduin: the animation and the text, for both.
    jaina.write(Opcode.CMSG_TEXT_EMOTE, ClientTextEmote(101, 0, 7));
    assert(opcodesOf(anduin.read()) == [Opcode.SMSG_EMOTE, Opcode.SMSG_TEXT_EMOTE]);
    const own = jaina.read();
    assert(opcodesOf(own) == [Opcode.SMSG_EMOTE, Opcode.SMSG_TEXT_EMOTE]);
    auto emoteReader = ByteReader(own[1].body_);
    assert(deserialize!ServerTextEmote(emoteReader).targetName == "Anduin");

    // Sitting down is a public field: Anduin gets a values block.
    jaina.write(Opcode.CMSG_STANDSTATECHANGE, ClientStandStateChange(1));
    assert(opcodesOf(anduin.read()) == [Opcode.SMSG_COMPRESSED_UPDATE_OBJECT]);
    jaina.read();

    // Walking out of sight and back, taking the time it takes.
    now += 60.seconds;
    step.position = Position(500, 0, 0);
    body_ = ByteWriter.init;
    step.write(body_);
    jaina.write(Opcode.MSG_MOVE_HEARTBEAT, body_.data);
    assert(!context.map(0).seeEachOther(7, 8));
    const lost = anduin.read();
    assert(opcodesOf(lost)[$ - 1] == Opcode.SMSG_UPDATE_OBJECT && lost[$ - 1].body_[5] == 4, "an out-of-range block");
    now += 60.seconds;
    step.position = Position(30, 0, 0);
    body_ = ByteWriter.init;
    step.write(body_);
    jaina.write(Opcode.MSG_MOVE_HEARTBEAT, body_.data);
    assert(context.map(0).seeEachOther(7, 8)
        && opcodesOf(anduin.read()).count(Opcode.SMSG_COMPRESSED_UPDATE_OBJECT) == 1);
    jaina.read();

    // Logging out: Anduin destroys Jaina; disconnecting takes Anduin off the map too.
    jaina.write(Opcode.CMSG_LOGOUT_REQUEST, null);
    const gone = anduin.read();
    assert(opcodesOf(gone) == [Opcode.SMSG_DESTROY_OBJECT] && gone[0].body_ == [8, 0, 0, 0, 0, 0, 0, 0]);
    anduin.session.disconnected();
    assert(context.worldPopulation == 0 && context.map(0).population == 0);
}

/// The update tick: the 20-second logout, regeneration, inns and cities, the periodic save.
unittest
{
    import core.time : Duration, MonoTime, seconds;
    import dmangos.world.character.player : Player, PlayerFlags, RestType;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db, (ref WorldConfig c) { c.logoutDelay = 20; c.playerSaveInterval = 60; });
    auto now = MonoTime.currTime;
    context.clock = () => now;
    void tick(Duration step)
    {
        now += step;
        context.update(now);
    }

    context.data.xpForNextLevel = [0, 400];
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(0, 0, 0));
    auto me = cast(Player) anduin.session.character; // the test changes the player directly
    tick(Duration.zero);

    // Health comes back, faster when sitting; rage drains.
    me.values.set!UNIT_FIELD_HEALTH(10u);
    me.values.set!UNIT_FIELD_POWER1(1, 100u);
    tick(2.seconds);
    const standing = me.values[UNIT_FIELD_HEALTH];
    assert(standing > 10 && me.values[UNIT_FIELD_POWER1 + 1] == 75, "2.5 rage per 2 s");
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_COMPRESSED_UPDATE_OBJECT));

    // Logging out takes 20 seconds, sitting and rooted; cancelling stands up.
    anduin.write(Opcode.CMSG_LOGOUT_REQUEST, null);
    const asked = anduin.read();
    assert(asked[0].opcode == Opcode.SMSG_LOGOUT_RESPONSE && asked[0].body_ == [0, 0, 0, 0, 0]);
    assert(opcodesOf(asked).canFind(Opcode.SMSG_FORCE_MOVE_ROOT) && me.values.getByte!UNIT_FIELD_BYTES_1(0) == 1);
    anduin.write(Opcode.CMSG_LOGOUT_CANCEL, null);
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_FORCE_MOVE_UNROOT)
        && me.values.getByte!UNIT_FIELD_BYTES_1(0) == 0);
    anduin.write(Opcode.CMSG_LOGOUT_REQUEST, null);
    tick(19.seconds);
    assert(anduin.session.state == WorldState.inWorld);
    tick(1.seconds);
    assert(anduin.session.state == WorldState.characterScreen);
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_LOGOUT_COMPLETE));

    // An inn: resting, rested XP every 10 seconds, instant logout; walking out ends it.
    anduin = loggedIn(context, db, 7, "Anduin", Position(innPosition[0], innPosition[1], innPosition[2]));
    me = cast(Player) anduin.session.character;
    anduin.write(Opcode.CMSG_AREATRIGGER, ClientAreaTrigger(triggerInn));
    assert(me.hasFlag(PlayerFlags.resting) && me.restType == RestType.tavern);
    tick(1.seconds);
    tick(3600.seconds); // 400 XP to the next level: 400 / 1152000 per second, 1.25 in an hour
    assert(me.restBonus > 1.2f && me.restBonus < 1.3f && me.values[PLAYER_REST_STATE_EXPERIENCE] == 1);
    me.movement.position.x += 50;
    tick(1.seconds);
    assert(!me.hasFlag(PlayerFlags.resting));

    // A capital rests too.
    anduin.write(Opcode.CMSG_ZONEUPDATE, ClientZoneUpdate(zoneStormwind));
    assert(me.restType == RestType.city);
    anduin.write(Opcode.CMSG_ZONEUPDATE, ClientZoneUpdate(zoneElwynn));
    assert(me.restType == RestType.none);

    // The periodic save, every player_save_interval (60 s here); the hour above made one due already.
    tick(1.seconds);
    const saves = db.progressSaves.length;
    foreach (_; 0 .. 60)
        tick(1.seconds);
    assert(db.progressSaves.length == saves + 1 && db.progressSaves[$ - 1].restBonus == me.restBonus);
}

/// Between full saves, the progress alone is saved every player_progress_save_interval: a crash loses less of it.
unittest
{
    import core.time : Duration, MonoTime, seconds;
    import dmangos.world.character.player : Player;

    auto db = newDatabase();
    auto context = newCreationContext(db, (ref WorldConfig c) {
        c.playerSaveInterval = 900;
        c.playerProgressSaveInterval = 10;
    });
    auto now = MonoTime.currTime;
    context.clock = () => now;
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(0, 0, 0));
    auto me = cast(Player) anduin.session.character;
    context.update(now);
    const progress = db.progressSaves.length;
    db.auraRows.remove(7); // a full save would write them again
    me.movement.position = Position(5, 5, 0);
    foreach (_; 0 .. 11)
    {
        now += 1.seconds;
        context.update(now);
    }
    assert(db.progressSaves.length == progress + 1, "one progress save in ten seconds");
    assert(db.progressSaves[$ - 1].position.x == 5, "where it is now");
    assert(7 !in db.auraRows, "not a full save");
}

/// Entering Northshire: the deputy and the mailbox appear, and the client can ask what they are.
unittest
{
    import dmangos.world.objects : HighGuid, makeGuid;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto anduin = TestClient(new WorldSession(context, "127.0.0.1"), testKey);
    db.loadable[7] = () {
        import dmangos.world.character.player : CharacterData;

        CharacterData c;
        c.guid = 7;
        c.account = 4;
        c.name = "Anduin";
        c.race = raceHuman;
        c.classId = classWarrior;
        c.level = 1;
        c.cinematic = 1;
        c.position = Position(-8949.95f, -132.49f, 83.53f);
        return c;
    }();
    authenticate(anduin);
    anduin.write(Opcode.CMSG_PLAYER_LOGIN, ClientPlayerLogin(7));
    const login = opcodesOf(anduin.read());
    assert(login.count(Opcode.SMSG_COMPRESSED_UPDATE_OBJECT) + login.count(Opcode.SMSG_UPDATE_OBJECT) == 2,
        "the player, then what it sees");
    const deputy = makeGuid(HighGuid.unit, creatureWillem, 79942);
    // Deputy Willem, the mailbox and the trainer, innkeeper and banker by the start position.
    assert(context.map(0).objectCount == 5 && context.map(0).seesObject(7, deputy));

    anduin.write(Opcode.CMSG_CREATURE_QUERY, ClientObjectQuery(creatureWillem, deputy));
    const reply = anduin.read();
    assert(reply[0].opcode == Opcode.SMSG_CREATURE_QUERY_RESPONSE && reply[0].body_[4 .. 18] == "Deputy Willem\0");
    anduin.write(Opcode.CMSG_GAMEOBJECT_QUERY, ClientObjectQuery(32349, 0));
    assert(anduin.read()[0].opcode == Opcode.SMSG_GAMEOBJECT_QUERY_RESPONSE);
    anduin.write(Opcode.CMSG_CREATURE_QUERY, ClientObjectQuery(424242, 0));
    assert(anduin.read()[0].body_ == [0x32, 0x79, 0x06, 0x80]);
}

/// Pages: a query gets the page and each after it; reading a slot without a readable item is refused.
unittest
{
    import std.algorithm.searching : count;
    import dmangos.bytes : ByteWriter;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.data.worlddata : PageText;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    context.data.pageTexts[1] = PageText("Dear sir,", 2);
    context.data.pageTexts[2] = PageText("Yours.", 0);
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    anduin.read();
    ByteWriter w;
    w.put(1u);
    anduin.write(Opcode.CMSG_PAGE_TEXT_QUERY, w.data);
    assert(opcodesOf(anduin.read()).count(Opcode.SMSG_PAGE_TEXT_QUERY_RESPONSE) == 2, "both pages");
    anduin.write(Opcode.CMSG_READ_ITEM, [ubyte(255), ubyte(23)]);
    assert(opcodesOf(anduin.read()) == [Opcode.SMSG_INVENTORY_CHANGE_FAILURE], "nothing to read there");
}

/// Small requests: hiding the helm, the wave, inspecting a friend.
unittest
{
    import std.algorithm.searching : canFind;
    import dmangos.bytes : ByteWriter;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.character.player : PlayerFlags;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields : PLAYER_FLAGS;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    auto jaina = loggedIn(context, db, 8, "Jaina", Position(-8947, -132.49f, 83.53f));
    anduin.read();
    jaina.read();
    anduin.write(Opcode.CMSG_TOGGLE_HELM, null);
    assert(anduin.session.character.values.get!PLAYER_FLAGS & PlayerFlags.hideHelm);
    anduin.write(Opcode.CMSG_TOGGLE_HELM, null);
    assert(!(anduin.session.character.values.get!PLAYER_FLAGS & PlayerFlags.hideHelm), "shown again");
    anduin.read();
    jaina.read();

    ByteWriter wave;
    wave.put(3u);
    anduin.write(Opcode.CMSG_EMOTE, wave.data);
    assert(opcodesOf(jaina.read()).canFind(Opcode.SMSG_EMOTE), "the wave is seen");
    ByteWriter dance;
    dance.put(10u);
    anduin.write(Opcode.CMSG_EMOTE, dance.data);
    assert(!opcodesOf(jaina.read()).canFind(Opcode.SMSG_EMOTE), "only the wave");

    ByteWriter inspect;
    inspect.put(jaina.session.character.guid);
    anduin.write(Opcode.CMSG_INSPECT, inspect.data);
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_INSPECT));

    auto thrall = loggedIn(context, db, 9, "Thrall", anduin.session.character.position, race: raceOrc);
    ByteWriter enemy;
    enemy.put(thrall.session.character.guid);
    anduin.write(Opcode.CMSG_INSPECT, enemy.data);
    assert(!opcodesOf(anduin.read()).canFind(Opcode.SMSG_INSPECT));
}

/// An item's name asked for; a bug report kept; a whisperer told it is ignored.
unittest
{
    import std.algorithm.searching : canFind;
    import dmangos.bytes : ByteWriter;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    auto jaina = loggedIn(context, db, 8, "Jaina", Position(-8947, -132.49f, 83.53f));
    anduin.read();
    jaina.read();
    ByteWriter q;
    q.put(itemSword);
    q.put(0UL);
    anduin.write(Opcode.CMSG_ITEM_NAME_QUERY, q.data);
    auto named = anduin.read();
    assert(named.length == 1 && named[0].opcode == Opcode.SMSG_ITEM_NAME_QUERY_RESPONSE);

    ByteWriter bug;
    bug.put(0u);
    bug.put(6u);
    bug.putCString("crash");
    bug.put(4u);
    bug.putCString("bug");
    anduin.write(Opcode.CMSG_BUG, bug.data);
    assert(db.bugReports == [["bug", "crash"]]);

    ByteWriter ignored;
    ignored.put(jaina.session.character.guid);
    anduin.write(Opcode.CMSG_CHAT_IGNORED, ignored.data);
    assert(opcodesOf(jaina.read()).canFind(Opcode.SMSG_MESSAGECHAT), "she hears she is ignored");
}

/// The client's settings: saved compressed, given back the same.
unittest
{
    import std.zlib : compress, uncompress;
    import dmangos.bytes : ByteReader, ByteWriter;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    anduin.read();
    const text = "MACRO 1 \"Charge\" Ability_Warrior_Charge\n/cast Charge\nEND\n\0";
    ByteWriter up;
    up.put(4u); // the account's macros
    up.put(cast(uint) text.length);
    up.putBytes(compress(text));
    anduin.write(Opcode.CMSG_UPDATE_ACCOUNT_DATA, up.data);
    ByteWriter ask;
    ask.put(4u);
    anduin.write(Opcode.CMSG_REQUEST_ACCOUNT_DATA, ask.data);
    auto back = anduin.read();
    assert(back.length == 1 && back[0].opcode == Opcode.SMSG_UPDATE_ACCOUNT_DATA);
    auto r = ByteReader(back[0].body_);
    assert(r.read!uint == 4);
    const size = r.read!uint;
    assert(cast(string) uncompress(r.readBytes(r.remaining), size) == text[0 .. $ - 1], "the same macros");
}

/// A primary profession unlearned: every spell of its skill goes, its own rank spell too, and its slot comes back.
unittest
{
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : skillLineAbilityFormat, skillLineFormat, skillRaceClassInfoFormat;
    import dmangos.world.spells : SpellChainNode;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.spells.ids : SpellEffect;
    import dmangos.world.tests.testclient;
    import dmangos.world.objects.updatefields : PLAYER_CHARACTER_POINTS2;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    enum uint alchemy = 171, apprentice = 2259, recipe = 2330, professionCategory = 11, canUnlearn = 0x20;
    with (context.client)
    {
        auto line = new uint[skillLineFormat.length];
        line[0] = alchemy;
        line[1] = professionCategory;
        skillLines = typeof(skillLines).parse(buildDbc(skillLineFormat, [line]), "SkillLine.dbc");
        skillRaceClassInfos = typeof(skillRaceClassInfos).parse(buildDbc(skillRaceClassInfoFormat,
            [[1u, alchemy, 0xFF, 0x5DF, canUnlearn, 0, 0, 0]]), "SkillRaceClassInfo.dbc");
        uint[] ability(uint id, uint spell, uint onGetSkill)
        {
            auto r = new uint[skillLineAbilityFormat.length];
            r[0] = id;
            r[1] = alchemy;
            r[2] = spell;
            r[9] = onGetSkill;
            return r;
        }
        skillLineAbilities = typeof(skillLineAbilities).parse(buildDbc(skillLineAbilityFormat,
            [ability(1, apprentice, 0), ability(2, recipe, 1)]), "SkillLineAbility.dbc");
        buildIndexes();
    }
    with (context.data.spells)
    {
        spells[apprentice] = testSpell(apprentice, SpellEffect.dummy, 1, 0);
        spells.edit(apprentice).effect[1] = SpellEffect.skill;
        spells.edit(apprentice).miscValue[1] = alchemy;
        spells[recipe] = testSpell(recipe, SpellEffect.createItem, 1, 0);
        chains[apprentice] = SpellChainNode(0, apprentice, 1, 0);
    }
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    auto me = anduin.session.inWorld;
    me.player.spells ~= [apprentice, recipe];
    me.player.values.set!PLAYER_CHARACTER_POINTS2(1u); // one of the two slots taken
    me.player.setSkill(alchemy, 1, 75);
    anduin.read();

    ByteWriter w;
    w.put(alchemy);
    anduin.write(Opcode.CMSG_UNLEARN_SKILL, w.data);
    assert(!me.player.knowsSpell(apprentice) && !me.player.knowsSpell(recipe), "both spells gone");
    assert(me.player.skillValue(alchemy)[1] == 0);
    assert(me.player.values.get!PLAYER_CHARACTER_POINTS2 == 2, "the slot back");
}
