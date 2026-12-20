/**
 * Teleports: ordering one, the client's acknowledgements, area triggers and
 * the client's world teleport.
 *
 * A teleport on the same map is "near": the server sends
 * `MSG_MOVE_TELEPORT_ACK` with the new position, the player is at the
 * destination from then on, and the client answers with the same opcode
 * once it has moved there. A teleport to another map is "far":
 * `SMSG_TRANSFER_PENDING` starts the loading screen, the player leaves its
 * map, `SMSG_NEW_WORLD` names the destination, and the client answers
 * `MSG_MOVE_WORLDPORT_ACK` when it has loaded it. The server then sends the
 * packets of a login again (the client forgets every object on a world
 * change) and puts the player on the new map.
 *
 * Between the order and the answer, movement packets are ignored.
 * Logging out halfway saves the
 * destination.
 *
 * There is one map per map id, so a dungeon is shared by everyone who
 * enters it; instances per group come with instance binds.
 */
module dmangos.world.character.teleport;

import dmangos.world.spells.foreverworld : worldBuffsTakenEntering;
import dmangos.world.vehicles.vehicle : dismissFromVehicle;
import dmangos.world.vehicles.playervehicle : clearMountedPassengers;
import std.typecons : Flag, No, Yes;

import dmangos.clientversion : isTbc, isWotlk;
import dmangos.world.social.dungeonfinder : luckOfTheDraw;
import dmangos.protocol.instance : instanceLockWarning, instanceSaveCreated, raidInstanceMessage;
import dmangos.protocol.packet : ClientByte;
import dmangos.protocol.movement : teleportAck, teleportSeen;
import dmangos.protocol.teleport : transferAbortedDifficulty;
import dmangos.world.data.clientdata : MapType;

/// A teleport onto a ship. A far teleport names the ship on the loading screen.
struct ShipCrossing
{
    ulong ship;
    uint shipEntry;
    imported!"dmangos.world.objects.movement".Position offset;
    uint phase; /// Where the ship is in its route for a teleport onto its deck.
}

/// Which teleport is waiting for the client's answer.
enum Teleport
{
    none,
    near, /// `MSG_MOVE_TELEPORT_ACK` expected
    far,  /// `MSG_MOVE_WORLDPORT_ACK` expected
}

/// Why an area trigger, or a map entrance, does not let a player through.
enum AreaLockStatus
{
    ok,
    tooLowLevel,
    raidLocked,
    missingItem,
    questNotCompleted,
    pvpRank,
    notAllowed,   /// a condition this server cannot check yet
    unknownError,
    missingDifficulty, /// 2.4.3: heroic difficulty in a dungeon without one
    missingHeroicKey,  /// 2.4.3: no heroic key
    missingRiding,     /// 2.4.3 under `classic_changes.dungeon_entry_rules`: no Expert Riding
    notOpenYet,        /// 2.4.3 under `classic_changes.content_phase`: a later phase's
}

/// See the module documentation.
final class Travel
{
    import dmangos.world.spells.aurahandlers : PlayerAuras;
    import dmangos.world.instances.battlefield : Battlefield;
    import dmangos.world.gm.gmsession : GmSession;
    import dmangos.world.character.homebind : Homebind;
    import dmangos.world.combat.honor : Honor;
    import dmangos.world.character.mounting : Mounting;
    import dmangos.world.character.moveorders : MoveOrders;
    import dmangos.world.session.movementhandlers : PlayerMovement;
    import dmangos.world.creatures.npchandlers : NpcServices;
    import dmangos.world.creatures.pethandlers : Pets;
    import dmangos.world.combat.pvp : PvP;
    import dmangos.world.character.questhandlers : QuestLog;
    import dmangos.world.session.scripthost : ScriptHooks;
    import dmangos.world.character.environment : Surroundings;
    import dmangos.world.events.zonepvp : ZonePvp;
    import dmangos.world.character.roles : peer, PlayerSelf;
    import dmangos.world.session.inworld : Leaving;
    import core.time : MonoTime, seconds;









    import dmangos.world.spells.auras : AuraInterrupt;
    import dmangos.world.character : Character;
    import dmangos.world.cluster.hooks : ClusterHooks;
    import dmangos.world.core.context : WorldContext;
    import dmangos.world.core.map : MapDirectory;
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    import dmangos.world.instances.battleground : Battlegrounds;
    import dmangos.world.instances.dungeons : Dungeons;
    import dmangos.world.social.group : Groups;
    import dmangos.world.session : Handles, WorldState;
    import dmangos.bytes;

    private PlayerSelf me;
    private Character character; // the whole player, for what takes it
    // The player's other parts it calls (`handPeers`).
    @peer private
    {
        PlayerAuras auras;
        Battlefield battlefield;
        GmSession gmSession;
        Homebind homebind;
        Honor honor;
        Mounting mounting;
        MoveOrders moveOrders;
        PlayerMovement movement;
        NpcServices npcs;
        Pets pets;
        PvP pvp;
        QuestLog quests;
        ScriptHooks scriptHooks;
        Surroundings surroundings;
        ZonePvp zonePvp;
    }

    // What it uses of the world, handed at construction.
    private Battlegrounds battlegrounds;
    private ClusterHooks cluster;
    private WorldContext context;
    private Dungeons dungeons;
    private WorldEnvironment env;
    private Groups groups;
    private MapDirectory maps;

    package(dmangos.world) Teleport teleporting; /// the teleport under way: its destination and state
    private MonoTime dungeonEntryAsked; // a dungeon's host was asked whether it may go in, then
    private uint nearTeleportsUnanswered; // near teleports ordered and not yet acknowledged (each is, in order)

    ///
    this(Character me,
         Battlegrounds battlegrounds,
         ClusterHooks cluster,
         WorldContext context,
         Dungeons dungeons,
         WorldEnvironment env,
         Groups groups,
         MapDirectory maps)
    {
        this.me = me;
        this.character = me;
        this.battlegrounds = battlegrounds;
        this.cluster = cluster;
        this.context = context;
        this.dungeons = dungeons;
        this.env = env;
        this.groups = groups;
        this.maps = maps;
    }

    import std.algorithm.comparison : among;
    import std.format : format;
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.protocol.teleport : transferAborted, transferPendingByShip;
    import dmangos.log;
    import dmangos.world.data.clientdata : MapEntry;
    import dmangos.world.social.group : GroupUpdate;
    import dmangos.world.core.map : packetBody;
    import dmangos.world.objects.movement : MovementFlags, MovementInfo, Position;
    import dmangos.world.character.player : DeathState;
    import dmangos.world.character.quests : QuestState;
    import dmangos.protocol.opcodes;
    import dmangos.world.session.packets;
    import dmangos.world.character.player : RestType;
    import dmangos.world.character.teleport : AreaLockStatus, ShipCrossing, Teleport;
    import dmangos.world.data.worlddata : AreaTriggerTeleport;

package(dmangos.world):
    /**
     * The ship the player is on (its movement says so) crosses to map `mapId`, arriving at `shipAt`: the
     * player goes with it, at the same place aboard. The loading screen names the ship, and the player is
     * on it when it arrives.
     */
    public void rideShipAcross(uint mapId, Position shipAt, ulong shipGuid, uint shipEntry)
    {
        import dmangos.world.objects.transports : passengerPosition;

        const offset = me.state.movement.transportOffset;
        float x, y, z, o;
        passengerPosition(shipAt.x, shipAt.y, shipAt.z, shipAt.orientation, offset.x, offset.y, offset.z,
            offset.orientation, x, y, z, o);
        const crossing = ShipCrossing(shipGuid, shipEntry, offset);
        if (!teleportTo(mapId, Position(x, y, z, o), checked: Yes.checked, crossing: &crossing))
            warning!"%s: '%s' could not cross on ship %s to map %s"(me.remoteAddress, me.state.name, shipEntry, mapId);
    }

    /**
     * Teleports the player: false if the destination is not valid or the player may not enter the
     * map. `trigger` is the area trigger walked into, if any; a teleport to another map without one
     * is checked against that map's entrance. `toInstance` is the dungeon copy to go into (a GM
     * appearing to a player there); by default the player's own (`instanceFor`). `checked`: the
     * entrance was checked on the node the player came from (it moved here to go in).
     *
     * In a cluster, a dungeon another node hosts is entered there: the player moves to that node
     * first (`migrateTo`), which teleports it into its copy.
     */
    package(dmangos.world) bool teleportTo(uint mapId, Position destination, const(AreaTriggerTeleport)* trigger = null,
        uint toInstance = uint.max, Flag!"checked" checked = No.checked,
        Flag!"requiresLiveBattleground" requiresLiveBattleground = No.requiresLiveBattleground,
        const(ShipCrossing)* crossing = null)
    {
        if (!mayGo(mapId, destination, trigger, toInstance, checked))
            return false;
        dismissFromVehicle(character); // 3.3.5a: out of its vehicle first
        clearMountedPassengers(character);
        const mapEntry = env.clientData.maps.lookup(mapId);
        // Five new dungeon or raid copies an hour (`WorldContext.instanceLimitReached`), game masters aside.
        const entersCopy = dungeons.instanceable(mapId) && !mapEntry.isBattleground
            && (me.state.mapId != mapId || (toInstance != uint.max && toInstance != me.instanceId))
            && !me.allowsStaff("staff.game_master");
        if (dungeons.instanceable(mapId) && !dungeons.hostsDungeon(mapId))
            return enterOnHost(mapId, destination, toInstance, requiresLiveBattleground);

        // A backfill invite to a battle already underway can never create a fresh copy after a crash.
        if ((mapEntry.isBattleground && dungeons.hostsDungeon(mapId) && !battlegrounds.mapReady(mapId))
            || (requiresLiveBattleground && battlegrounds.find(toInstance) is null))
        {
            battlefield.refusedBattlegroundEntry(toInstance);
            return refuse(mapId);
        }

        // Another node's ground on another map (a hearthstone, a graveyard, a GM's port): the player
        // moves there first and is teleported there, so the client never sees a world this node does
        // not simulate.
        if (me.state.mapId != mapId && !checked && cluster.regionOwnerAround !is null && context.playerRelay !is null
            && env.canWrite() && !me.transferring)
        {
            const owner = cluster.regionOwnerAround(mapId, destination, 0);
            if (owner && owner != env.node)
                return moveToOwner(owner, mapId, destination, toInstance);
        }

        // A raid's lockout: bound to another copy than the group's, or than the one it is taken to (a summons), it does
        // not go in.
        if (me.state.mapId != mapId && (toInstance == uint.max ? dungeons.lockedOutOfGroupRaid(me.state.guid, mapId)
                : !me.allowsStaff("staff.game_master") && dungeons.lockedOutOfCopy(me.state.guid, mapId, toInstance)))
            return refuse(mapId);

        // The client goes on with no movement flags. Another copy of the same dungeon is another map.
        me.state.movement.flags = 0;
        uint instance;
        if (!pickInstance(mapId, toInstance, entersCopy, instance))
            return false;
        moveOrders.spellPull = typeof(moveOrders.spellPull).init;
        if (me.state.mapId == mapId && instance == me.instanceId)
        {
            if (crossing !is null)
            {
                auto movement = &me.state.movement;
                movement.flags = MovementFlags.onTransport;
                movement.transportGuid = crossing.ship;
                movement.transportOffset = crossing.offset;
                movement.transportTime = crossing.phase;
                movement.transportSeat = 255;
            }
            teleportNear(destination);
        }
        else
            teleportFar(mapId, destination, *mapEntry, instance, toInstance, crossing);
        info!"%s: '%s' teleported to map %s (%.1f, %.1f, %.1f)"(me.remoteAddress, me.state.name, mapId, destination.x,
            destination.y, destination.z);
        return true;
    }

    /// The client told the teleport is aborted (`SMSG_TRANSFER_ABORTED`, by default "not found"); false.
    private bool refuse(uint mapId, TransferAbortReason reason = TransferAbortReason.TRANSFER_ABORT_NOT_FOUND)
    {
        me.deliver(transferAborted(reason, mapId));
        return false;
    }

    /**
     * `teleportTo`'s checks: a valid place, a battleground's map only into the player's copy (leaving its copy for
     * another map), and the entrance's requirements (`trigger`, the map's own entrance if none and not `checked`);
     * `toInstance` the battleground's copy if it was none.
     */
    private bool mayGo(uint mapId, Position destination, ref const(AreaTriggerTeleport)* trigger, ref uint toInstance,
        bool checked)
    {

        const client = env.clientData;
        if (!client.isValidMapCoord(mapId, destination.x, destination.y, destination.z, destination.orientation))
        {
            warning!"%s: '%s' cannot be teleported to map %s (%.1f, %.1f, %.1f): not a valid position"(me.remoteAddress,
                me.state.name, mapId, destination.x, destination.y, destination.z);
            return false;
        }
        const mapEntry = client.maps.lookup(mapId);
        // A battleground's map only into the copy the queue sent the player to (game
        // masters also into the copy of a player they go to).
        if (mapEntry.isBattleground)
        {
            const mine = battlefield.battleground_.instance && (toInstance == uint.max || toInstance == battlefield.battleground_.instance);
            if (!mine && !(toInstance != uint.max && me.allowsStaff("staff.game_master")))
                return false;
            if (toInstance == uint.max)
                toInstance = battlefield.battleground_.instance;
        }
        // Leaving a battleground's map for another: out of the copy.
        if (me.state.mapId != mapId && battlefield.battleground_.instance && client.maps.lookup(me.state.mapId) !is null
            && client.maps.lookup(me.state.mapId).isBattleground)
            battlefield.leave(No.teleport);

        if (me.state.mapId != mapId && trigger is null && !checked)
            trigger = env.worldData.mapEntranceTrigger(mapId, client);
        if (trigger !is null)
        {
            uint requirement;
            const status = lockStatus(*trigger, mapEntry, requirement);
            if (status != AreaLockStatus.ok)
            {
                sendLockStatus(*trigger, status, requirement);
                return false;
            }
        }
        return true;
    }

    /**
     * A dungeon another node hosts: the player moves to that node, which teleports it into its copy; asked first
     * where the host decides (`askDungeonEntry`: a lockout, a full copy). True if it is on its way (or asked).
     */
    private bool enterOnHost(uint mapId, Position destination, uint toInstance, bool requiresLiveBattleground)
    {
        import dmangos.world.session.inworld : ArrivalAction;

        const host = dungeons.dungeonHost(mapId);
        if (host == 0 || context.playerRelay is null || !env.canWrite() || me.transferring)
        {
            // nobody hosts it this moment (its node is changing)
            return refuse(mapId);
        }
        ArrivalAction action;
        action.teleportMap = mapId;
        action.teleportTo = destination;
        action.teleportInstance = toInstance;
        action.requiresLiveBattleground = requiresLiveBattleground;
        if (dungeons.askDungeonEntry is null)
        {
            if (character.migrateTo(host, action))
                return true;
            return refuse(mapId); // the database holds the move up
        }
        // The host decides (a lockout, a full copy): asked first, the player only moves to go in.
        if (dungeonEntryAsked != MonoTime.init && env.now() - dungeonEntryAsked < 5.seconds)
            return false; // one question at a time
        dungeonEntryAsked = env.now();
        const asked = me.state.guid;
        dungeons.askDungeonEntry(host, me.state.guid, mapId, toInstance, me.allowsStaff("staff.game_master"),
            (ubyte abort) {
                dungeonEntryAsked = MonoTime.init;
                if (me.state is null || me.state.guid != asked || character.state_ != WorldState.inWorld || me.transferring
                    || teleporting != Teleport.none)
                    return;
                if (abort)
                    return me.deliver(transferAborted(cast(TransferAbortReason) abort, mapId));
                // The node that said yes still hosts it: the copy it decided for is the one the player goes to (audit
                // 2026-12-01, cluster finding 13).
                if (dungeons.dungeonHost(mapId) != host)
                    return me.deliver(transferAborted(TransferAbortReason.TRANSFER_ABORT_NOT_FOUND, mapId));
                info!"%s: '%s' goes into map %s, which node %s hosts: moving there"(me.remoteAddress,
                    me.state.name, mapId, host);
                if (!character.migrateTo(host, action))
                    me.deliver(transferAborted(TransferAbortReason.TRANSFER_ABORT_NOT_FOUND, mapId));
            });
        return true;
    }

    /// Another node simulates where the player goes: it moves there first. True if it is on its way.
    private bool moveToOwner(ushort owner, uint mapId, Position destination, uint toInstance)
    {
        import dmangos.world.session.inworld : ArrivalAction;

        ArrivalAction action;
        action.teleportMap = mapId;
        action.teleportTo = destination;
        action.teleportInstance = toInstance;
        info!"%s: '%s' goes to map %s, where node %s simulates: moving there"(me.remoteAddress, me.state.name,
            mapId, owner);
        if (character.migrateTo(owner, action))
            return true;
        return refuse(mapId); // the database holds the move up
    }

    /**
     * The copy the player goes into (`instance`): the one asked for, its own on this map, or its bound one (a new one
     * if none); false (the client told) if that copy is full or the player has entered too many copies this hour.
     */
    private bool pickInstance(uint mapId, uint toInstance, bool entersCopy, out uint instance)
    {
        instance = toInstance;
        if (instance == uint.max && me.state.mapId == mapId)
            instance = me.instanceId;
        uint known;
        if (dungeons.instanceable(mapId))
            known = instance != uint.max ? instance : dungeons.boundInstance(me.state.guid, mapId);
        if (known && (me.state.mapId != mapId || known != me.instanceId) && !me.allowsStaff("staff.game_master"))
            if (const most = dungeons.maxPlayersOf(mapId, known))
                if (auto there = maps.existingMap(mapId, known))
                    if (there.population >= most)
                        return refuse(mapId, TransferAbortReason.TRANSFER_ABORT_MAX_PLAYERS);
        bool tooManyCopies()
        {
            return refuse(mapId, TransferAbortReason.TRANSFER_ABORT_TOO_MANY_INSTANCES);
        }

        bool admit(uint copy)
        {
            if (entersCopy && !dungeons.enteredInstance(me.account.id, copy))
                return tooManyCopies();
            return true;
        }
        if (instance == uint.max)
        {
            if (entersCopy && !known && dungeons.instanceLimitReached(me.account.id, 0))
                return tooManyCopies(); // avoid allocating an ID when all five slots are occupied
            instance = dungeons.instanceFor(me.state.guid, mapId, &admit);
            if (entersCopy && !instance)
                return false;
        }
        else if (entersCopy && (!instance || !admit(instance)))
            return false;
        return true;
    }

    /// A teleport on the same map and copy: the client acknowledges it, the others see the jump.
    private void teleportNear(Position destination)
    {
        nearTeleportsUnanswered = teleporting == Teleport.near ? nearTeleportsUnanswered + 1 : 1;
        teleporting = Teleport.near;
        me.state.movement.position = destination;
        MovementInfo order = me.state.movement;
        order.time = env.serverTime();
        me.deliver(teleportAck(me.state.guid, moveOrders.counter++, order));

        // The others see the jump; then visibility at the new place.
        me.map.sendToWatchers(character, teleportSeen(me.state.guid, order));
        me.map.relocated(character);
        // Its pet, its guardians and its companion come along.
        pets.onNearTeleport(destination);
    }

    /// 3.3.5a: whether the player is on its way to purify Quel'Delar: the Sunwell then takes it alone, without a raid
    /// (patch 3.3.0's quest "Halls of Reflection" line; TrinityCore issue 29806).
    private bool purifiesQuelDelar(uint mapId)
    {
        import dmangos.world.character.quests : QuestState;

        enum uint mapSunwell = 580;
        if (!isWotlk || mapId != mapSunwell)
            return false;
        foreach (uint quest; [24_553, 24_564, 24_594, 24_595, 24_596, 24_598])
            if (quests.questState(quest) == QuestState.incomplete)
                return true;
        return false;
    }

    /// A teleport to another map or copy: the player leaves its map, and the client loads the new world.
    private void teleportFar(uint mapId, Position destination, const ref MapEntry mapEntry, uint instance, uint toInstance,
        const(ShipCrossing)* crossing)
    {
        me.state.setTarget(0);
        character.leaveMap(Leaving.farTeleport);
        me.flushPlayerChanges();
        if (crossing !is null)
        {
            // The loading screen of a crossing: the ship and the map it leaves.
            me.deliver(transferPendingByShip(mapId, crossing.shipEntry, me.state.mapId));
        }
        else
            me.send(ServerTransferPending(mapId));
        auras.interrupt(AuraInterrupt.leaveWorld | AuraInterrupt.moving | AuraInterrupt.turning);
        me.map.remove(character);
        // From here on the character is saved at its destination (a dungeon: its instance).
        teleporting = Teleport.far;
        // Where it was before going into an instance, for `.instance exit`.
        if (instance && me.instanceId == 0)
        {
            character.entryMap = me.state.mapId;
            character.entryPoint = me.state.position;
        }
        character.instanceId_ = instance;
        if (mapEntry.isBattleground && instance == battlefield.battleground_.instance) // the copy starts with its first player
        {
            import dmangos.world.instances.bgqueue : battlegroundOfMap;

            battlegrounds.open(instance, battlegroundOfMap(mapId));
        }
        lockAsked = 0;
        if (toInstance != uint.max && !me.allowsStaff("staff.game_master"))
        {
            // 3.3.5a: a copy others have won encounters in asks first (`handleInstanceLockResponse`).
            if (dungeons.asksBeforeBinding(me.state.guid, mapId, instance))
                lockAsked = instance;
            else
                dungeons.bindOnEntering(me.state.guid, mapId, instance);
        }
        me.state.data.map = mapId;
        me.state.movement.position = destination;
        if (crossing !is null)
        {
            // Aboard: the new world gives the place on the ship, and the player stays on it.
            const aboard = crossing.offset;
            me.state.movement.flags = MovementFlags.onTransport;
            me.state.movement.transportGuid = crossing.ship;
            me.state.movement.transportOffset = aboard;
            me.send(ServerNewWorld(mapId, aboard.x, aboard.y, aboard.z, aboard.orientation));
        }
        else
            me.send(ServerNewWorld(mapId, destination.x, destination.y, destination.z, destination.orientation));
    }

    /// The account's attunements (`classic_changes.account_attunements`): what its characters finished and hold, at login.
    private bool[uint] accountQuests, accountItems;

    /// Reads the account's attunements, when the realm shares them (at login).
    package(dmangos.world) void readAccountAttunements()
    {
        accountQuests = accountItems = null;
        if (!env.settings.classicChanges.accountAttunements)
            return;
        foreach (quest; env.worldDatabase.accountRewardedQuests(me.state.accountId))
            accountQuests[quest] = true;
        foreach (item; env.worldDatabase.accountItems(me.state.accountId))
            accountItems[item] = true;
    }

    /// Whether the player, or (`classic_changes.account_attunements`) another of its account's characters, has `item`.
    private bool attunedBy(uint item)
    {
        return me.state.hasItem(item) || item in accountItems;
    }

    /// Whether the player, or another of its account's characters (ditto), finished `quest`.
    private bool attunedByQuest(uint quest)
    {
        return quest in me.state.data.rewardedQuests || quest in accountQuests;
    }

    /// Whether the player may pass an area trigger into a map, and if not, why (and the level, item or quest needed).
    AreaLockStatus lockStatus(const ref AreaTriggerTeleport trigger, const(MapEntry)* mapEntry, out uint requirement)
    {
        if (mapEntry is null)
            return AreaLockStatus.unknownError;
        if (gmSession.triggerpassCheat) // only `.cheat triggerpass` skips the requirements
            return AreaLockStatus.ok;
        if (me.state.level < trigger.requiredLevel && !env.settings.instanceIgnoreLevel)
        {
            requirement = trigger.requiredLevel;
            return AreaLockStatus.tooLowLevel;
        }
        const classicEntry = classicDungeonEntry(trigger.targetMap, requirement);
        if (classicEntry != AreaLockStatus.ok)
            return classicEntry;
        // 2.4.3's heroic difficulty: only in The Burning Crusade's dungeons, at 70, with a heroic key and its own
        // quest (CMaNGOS-tbc `Player::GetAreaTriggerLockStatus`).
        static if (isTbc)
        {
            const heroic = mapEntry.mapType == MapType.instance
                && dungeons.difficultyOf(me.state.guid) != 0;
            // 3.3.5a: Northrend's dungeons too, at 80 (TrinityCore 3.3.5's `access_requirement`: 70 for The Burning
            // Crusade's heroics, 80 for Wrath's)
            enum uint lastExpansion = isWotlk ? 2 : 1;
            if (heroic && (mapEntry.expansion == 0 || mapEntry.expansion > lastExpansion))
                return AreaLockStatus.missingDifficulty;
            const heroicLevel = mapEntry.expansion == 2 ? 80u : 70u;
            if (heroic && me.state.level < heroicLevel && !env.settings.instanceIgnoreLevel)
            {
                requirement = heroicLevel;
                return AreaLockStatus.tooLowLevel;
            }
        }
        else
            enum heroic = false;
        if (mapEntry.isRaid && !env.settings.instanceIgnoreRaid)
        {
            auto group = groups.of(me.state.guid);
            if ((group is null || !group.isRaid) && !purifiesQuelDelar(trigger.targetMap))
                return AreaLockStatus.raidLocked;
        }
        // Either of the two items will do; the first missing one is reported.
        if (trigger.requiredItem)
        {
            if (!attunedBy(trigger.requiredItem)
                && (!trigger.requiredItem2 || !attunedBy(trigger.requiredItem2)))
            {
                requirement = trigger.requiredItem;
                return AreaLockStatus.missingItem;
            }
        }
        else if (trigger.requiredItem2 && !attunedBy(trigger.requiredItem2))
        {
            requirement = trigger.requiredItem2;
            return AreaLockStatus.missingItem;
        }
        if (heroic && (trigger.heroicKey || trigger.heroicKey2)
            && !(trigger.heroicKey && attunedBy(trigger.heroicKey))
            && !(trigger.heroicKey2 && attunedBy(trigger.heroicKey2)))
        {
            requirement = trigger.heroicKey ? trigger.heroicKey : trigger.heroicKey2;
            return AreaLockStatus.missingHeroicKey;
        }
        const quest = heroic ? trigger.requiredQuestHeroic : trigger.requiredQuest;
        if (quest && !attunedByQuest(quest))
        {
            requirement = quest;
            return AreaLockStatus.questNotCompleted;
        }
        // The Hall of Champions and the Hall of Legends take a visual rank of 6.
        enum uint championsHall = 2532, hallOfLegends = 2527;
        if ((trigger.id == championsHall || trigger.id == hallOfLegends) && honor.honorRank.visualRank < 6)
            return AreaLockStatus.pvpRank;
        return AreaLockStatus.ok;
    }

    /**
     * 2.4.3 under `classic_changes.dungeon_entry_rules`: level 65 for the Shattered Halls and the Steamvault, Expert
     * Riding (225) for the Botanica, the Mechanar and the Arcatraz; under `content_phase`, nothing of a later phase.
     */
    private AreaLockStatus classicDungeonEntry(uint map, out uint requirement)
    {
        import std.algorithm.comparison : among;
        import dmangos.world.character.moveorders : ridingSkill;

        enum uint shatteredHalls = 540, steamvault = 545, arcatraz = 552, botanica = 553, mechanar = 554;
        enum uint level = 65, expertRiding = 225;
        if (!env.settings.classicChanges.phaseOpens(map))
            return AreaLockStatus.notOpenYet;
        if (!env.settings.classicChanges.dungeonEntryRules || env.settings.instanceIgnoreLevel)
            return AreaLockStatus.ok;
        if (map.among(shatteredHalls, steamvault) && me.state.level < level)
        {
            requirement = level;
            return AreaLockStatus.tooLowLevel;
        }
        if (map.among(arcatraz, botanica, mechanar) && me.state.skillValue(ridingSkill)[0] < expertRiding)
            return AreaLockStatus.missingRiding;
        return AreaLockStatus.ok;
    }

    /// Tells the player why it may not pass, in an area trigger message, for the reasons that have one.
    void sendLockStatus(const ref AreaTriggerTeleport trigger, AreaLockStatus status, uint requirement)
    {
        const ownText = status.among(AreaLockStatus.tooLowLevel, AreaLockStatus.questNotCompleted,
            AreaLockStatus.raidLocked, AreaLockStatus.pvpRank) != 0;
        if (ownText && trigger.failedText.length)
            return me.send(ServerAreaTriggerMessage(formatRequirement(trigger.failedText, requirement)));
        switch (status)
        {
        case AreaLockStatus.missingDifficulty, AreaLockStatus.missingHeroicKey:
            me.deliver(transferAbortedDifficulty(trigger.targetMap,
                cast(ubyte) dungeons.difficultyOf(me.state.guid)));
            break;
        case AreaLockStatus.tooLowLevel:
            me.send(ServerAreaTriggerMessage(format!"You must be at least level %s to enter."(requirement)));
            break;
        case AreaLockStatus.missingRiding:
            me.send(ServerAreaTriggerMessage("You must know Expert Riding to enter."));
            break;
        case AreaLockStatus.notOpenYet:
            me.send(ServerAreaTriggerMessage("This instance is not open yet."));
            break;
        case AreaLockStatus.missingItem:
            const item = requirement in env.worldData.items;
            me.send(ServerAreaTriggerMessage(format!"You must be at least level %s and have item %s to enter."(
                trigger.requiredLevel, item is null ? "?" : item.details.name)));
            break;
        default:
            break; // nothing is sent for the others
        }
    }

    /// An area trigger message's text with its requirement: the text is a printf format with at most one number.
    static string formatRequirement(string text, uint requirement)
    {
        import std.array : replace;
        import std.conv : to;

        return text.replace("%u", requirement.to!string).replace("%d", requirement.to!string);
    }

    /// The client has loaded the new map.
    @Handles(Opcode.MSG_MOVE_WORLDPORT_ACK, WorldState.inWorld)
    void handleWorldportAck()
    {
        if (teleporting != Teleport.far)
            return;
        teleporting = Teleport.none;
        auras.interrupt(AuraInterrupt.enterWorld);
        character.sendInitialPacketsBeforeAddToMap();
        character.showShipsHere(); // before the player's own create block, as at login
        const self = me.state.createForSelf(env.serverTime());
        character.sendUpdate(self);
        me.state.inventory.markAllSent();
        me.map.add(character, true);
        character.sendInitialPacketsAfterAddToMap();
        movement.resetMovementCheck();
        surroundings.startFallAt(me.state.position.z);
        mounting.dismountOnArrival(); // a dungeon without mounts
        homebind.instanceValidityOnArrival(); // out of a dungeon: welcome again (`dmangos.world.character.homebind`)
        pets.onArrival();
        foreach (buff; worldBuffsTakenEntering(env.clientData, me.state.mapId)) // (WoW Forever's raids)
            if (auto aura = me.state.auras.find(buff))
                auras.removeAura(aura);
        pvp.pvpArrived();
        battlefield.battlegroundArrived();
        raidArrived();
        static if (isWotlk)
            luckOfTheDraw(character, groups.of(me.state.guid), env.clientData,
                env.worldData);
        if (auto group = groups.of(me.state.guid))
            group.updatePlayerOutOfRange(character, GroupUpdate.full);
    }

    private uint raidWarned; /// the last of a raid's reset warnings sent (seconds before it), in this copy
    private uint raidWarnedIn;

    /// `SMSG_RAID_INSTANCE_MESSAGE`: 4 welcome (more than an hour left), 1 hours, 2 minutes, 3 minutes: leave.
    private void sendRaidMessage(long left)
    {
        const kind = left > 3600 ? 4 : left > 900 ? 1 : left > 300 ? 2 : 3;
        me.deliver(raidInstanceMessage(kind, me.state.mapId,
            cast(uint)(left > 0 ? left : 0)));
    }

    private uint lockAsked; /// 3.3.5a: the copy it was asked to be saved to (0: none), till ...
    private long lockUntil; /// ... then (Unix time; 0 till it arrives), when it is

    /// In a raid copy: welcomed with the time to its reset as it arrives (3.3.5a: asked first, if asked).
    private void raidArrived()
    {
        enum uint lockSeconds = 60;
        if (lockAsked && lockAsked == me.instanceId)
        {
            lockUntil = env.unixTime + lockSeconds;
            me.deliver(instanceLockWarning(lockSeconds * 1000, dungeons.encountersDone(lockAsked), extending: false));
        }
        const left = dungeons.instanceResetAt(me.instanceId) - env.unixTime;
        if (me.instanceId == 0 || dungeons.instanceResetAt(me.instanceId) == 0)
            return;
        raidWarnedIn = me.instanceId;
        raidWarned = uint.max;
        sendRaidMessage(left);
    }

    /**
     * In a raid copy as its reset comes: warned an hour, 15, 5 and 1 minute(s) before; at the reset it is
     * sent to its home (the copy, empty, resets).
     */
    package void updateRaidReset()
    {
        if (me.instanceId == 0 || teleporting != Teleport.none)
            return;
        if (lockAsked && lockAsked != me.instanceId)
            lockAsked = 0;
        else if (lockAsked && lockUntil && env.unixTime >= lockUntil)
            answerLock(accept: true); // (the time out: "You will be saved to this instance in ...")
        const at = dungeons.instanceResetAt(me.instanceId);
        if (at == 0)
            return;
        if (raidWarnedIn != me.instanceId)
        {
            raidWarnedIn = me.instanceId;
            raidWarned = uint.max;
        }
        const left = at - env.unixTime;
        if (left <= 0)
            return cast(void) teleportHome();
        foreach (mark; [3600u, 900, 300, 60])
            if (left <= mark && mark < raidWarned)
            {
                raidWarned = mark;
                sendRaidMessage(left);
                break;
            }
    }

    /// The client has arrived at a near teleport's destination.
    @Handles(Opcode.MSG_MOVE_TELEPORT_ACK, WorldState.inWorld)
    void handleTeleportAck(const ClientTeleportAck ack)
    {
        // Each teleport is acknowledged, in order (the 3.3.5a client's `OnTeleportAck` queues them, baaronz/decomp):
        // an earlier one's answer does not end the wait for the last.
        if (teleporting != Teleport.near || ack.guid != me.state.guid)
            return;
        if (nearTeleportsUnanswered > 1)
        {
            --nearTeleportsUnanswered;
            return;
        }
        nearTeleportsUnanswered = 0;
        teleporting = Teleport.none;
        movement.resetMovementCheck();
        surroundings.startFallAt(me.state.position.z);
        pvp.pvpArrived();
        if (auto group = groups.of(me.state.guid))
            group.updatePlayerOutOfRange(character, GroupUpdate.position);
    }

    /// The player walked into an area trigger: an instance portal, or another trigger that teleports.
    @Handles(Opcode.CMSG_AREATRIGGER, WorldState.inWorld)
    void handleAreaTrigger(const ClientAreaTrigger request)
    {
        if (teleporting != Teleport.none)
            return;
        const entry = env.clientData.areaTriggers.lookup(request.id);
        if (entry is null)
            return trace!"%s: unknown area trigger %s"(me.remoteAddress, request.id);
        enum float delta = 5; // the safe radius
        const p = me.state.position;
        if (!entry.contains(me.state.mapId, p.x, p.y, p.z, delta))
            return trace!"%s: '%s' is too far from area trigger %s"(me.remoteAddress, me.state.name, request.id);

        // A battleground's own triggers (its flag rooms, exit portals) first.
        if (auto copy = battlefield.current())
            if (copy.paused || copy.rules.areaTrigger(copy, me.state.guid, request.id))
                return;
        // World PvP's (Silithus's camps, where Silithyst is turned in).
        if (zonePvp.areaTrigger(request.id))
            return;

        // Its script first (`scripted_areatrigger`): it may handle the trigger itself.
        {
            import dmangos.scripting.api : Location;

            if (scriptHooks.areaTrigger(request.id, Location(entry.x, entry.y, entry.z)))
                return;
        }

        // The place a quest under way asks for.
        if (const quest = request.id in env.worldData.quests.triggerQuests)
            if (me.state.deathState == DeathState.alive && quests.questState(*quest) == QuestState.incomplete)
                quests.areaExploredOrEventHappens(*quest);

        // An inn: rested XP while inside (a city's rest wins). Area trigger scripts are not handled yet.
        if (request.id in env.worldData.taverns)
        {
            if (me.state.restType != RestType.city)
            {
                me.state.setRestType(RestType.tavern, env.unixTime, request.id);
                me.flushPlayerChanges();
            }
            return;
        }
        const trigger = request.id in env.worldData.areaTriggers;
        if (trigger is null)
            return;
        if (trigger.conditionId && !gmSession.triggerpassCheat && !npcs.conditionMet(trigger.conditionId))
        {
            if (trigger.failedText.length)
                me.send(ServerAreaTriggerMessage(trigger.failedText));
            return;
        }
        teleportTo(trigger.targetMap, Position(trigger.x, trigger.y, trigger.z, trigger.orientation), trigger);
    }

    /// The client's `worldport` command.
    @Handles(Opcode.CMSG_WORLD_TELEPORT, WorldState.inWorld)
    void handleWorldTeleport(const ClientWorldTeleport request)
    {
        if (!me.allowsStaff("staff.admin"))
            return me.sendNotification("You do not have permission to use this command.");
        teleportTo(request.map, Position(request.x, request.y, request.z, request.orientation));
    }

    /// The teleport GM commands use: nothing happens while a teleport is under way.
    package(dmangos.world) bool commandTeleport(uint mapId, Position destination, uint toInstance = uint.max)
    {
        if (teleporting != Teleport.none)
            return false;
        return teleportTo(mapId, destination, null, toInstance);
    }

    /**
     * 3.3.5a: the player answers the lock warning (`CMSG_INSTANCE_LOCK_RESPONSE`, `u8` accept): saved to the copy
     * (`SMSG_INSTANCE_SAVE_CREATED`, which clears the client's lock timer: baaronz/decomp
     * `Packet_SMSG_INSTANCE_SAVE_CREATED`), or out of it the way it came in.
     */
    static if (isWotlk)
    @Handles(Opcode.CMSG_INSTANCE_LOCK_RESPONSE, WorldState.inWorld)
    void handleInstanceLockResponse(const ClientByte answer)
    {
        if (lockAsked && lockAsked == me.instanceId && teleporting == Teleport.none)
            answerLock(answer.value != 0);
    }

    private void answerLock(bool accept)
    {
        const copy = lockAsked;
        lockAsked = 0;
        if (!accept)
            return cast(void) leaveInstance();
        dungeons.bindOnEntering(me.state.guid, me.state.mapId, copy);
        me.deliver(instanceSaveCreated());
    }

    /// Out of its instance, back to where it was before it went in, or else home (the Dungeon Finder's way out).
    package(dmangos.world) bool leaveInstance()
    {
        if (character.entryMap != uint.max)
            return commandTeleport(character.entryMap, character.entryPoint);
        return teleportHome();
    }

    // To the home bind.
    private bool teleportHome()
    {
        const home = me.state.data.homeBind;
        return commandTeleport(home.map, Position(home.x, home.y, home.z, me.state.position.orientation));
    }
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

version (unittest)
{
    import core.time : MonoTime, seconds;
    import dmangos.world.tests.testclient;

    /// A movement packet body at `position`.
    ubyte[] moveTo(Position position, uint flags = 0)
    {
        MovementInfo step;
        step.flags = flags;
        step.position = position;
        ByteWriter w;
        step.write(w);
        return w.data.dup;
    }
}

/// A command's near teleport: the order, movement ignored until the answer, then the arrival.
unittest
{
    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto gm = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.gameMaster);
    auto watcher = loggedIn(context, db, 8, "Jaina", Position(-8940, -132, 83.5f));
    gm.read();

    gm.write(Opcode.CMSG_MESSAGECHAT, chatBody(ChatType.CHAT_MSG_SAY, ".worldport 0 -9464 62 56"));
    const order = gm.read();
    assert(opcodesOf(order) == [Opcode.MSG_MOVE_TELEPORT_ACK, Opcode.SMSG_UPDATE_OBJECT],
        "the order; Jaina is out of sight");
    auto reader = ByteReader(order[0].body_);
    assert(reader.readPackedGuid() == 7 && reader.read!uint == 0);
    assert(MovementInfo.read(reader).position == Position(-9464, 62, 56, 0));
    assert(opcodesOf(watcher.read()) == [Opcode.MSG_MOVE_TELEPORT, Opcode.SMSG_UPDATE_OBJECT]);
    assert(!context.map(0).seeEachOther(7, 8) && gm.session.state.position.x == -9464);

    // A move from before the teleport is ignored; the answer ends it.
    gm.write(Opcode.MSG_MOVE_HEARTBEAT, moveTo(Position(-8949, -132, 83.5f)));
    assert(gm.session.state.position.x == -9464);
    gm.write(Opcode.MSG_MOVE_TELEPORT_ACK, ClientTeleportAck(7, 0, 0));
    gm.write(Opcode.MSG_MOVE_HEARTBEAT, moveTo(Position(-9463, 62, 56)));
    assert(gm.session.state.position.x == -9463);

    // And back.
    gm.write(Opcode.CMSG_MESSAGECHAT, chatBody(ChatType.CHAT_MSG_SAY, ".worldport 0 -8949.95 -132.49 83.53"));
    assert(gm.read()[0].opcode == Opcode.MSG_MOVE_TELEPORT_ACK && gm.session.state.position.x == -8949.95f);
}

/// `.recall port` to another map: the loading screen, the world change, and the world packets again.
unittest
{
    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto gm = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.gameMaster);
    auto watcher = loggedIn(context, db, 8, "Jaina", Position(-8940, -132, 83.5f));
    gm.read();

    gm.write(Opcode.CMSG_MESSAGECHAT, chatBody(ChatType.CHAT_MSG_SAY, ".recall port orgrim"));
    const transfer = gm.read();
    assert(opcodesOf(transfer) == [Opcode.SMSG_TRANSFER_PENDING, Opcode.SMSG_NEW_WORLD]);
    auto reader = ByteReader(transfer[1].body_);
    const newWorld = deserialize!ServerNewWorld(reader);
    assert(newWorld.map == mapKalimdor && newWorld.x == 1629);
    assert(opcodesOf(watcher.read()) == [Opcode.SMSG_DESTROY_OBJECT], "gone from the old map");
    assert(gm.session.character.transferring && context.map(0).population == 1 && context.map(1).population == 0);

    // Logging out now would save the destination.
    assert(gm.session.state.progress(0).map == mapKalimdor);

    gm.write(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
    const arrival = opcodesOf(gm.read());
    with (Opcode)
        assert(arrival == [SMSG_SET_REST_START, SMSG_BINDPOINTUPDATE, SMSG_TUTORIAL_FLAGS, SMSG_INITIAL_SPELLS,
            SMSG_ACTION_BUTTONS, SMSG_INITIALIZE_FACTIONS, SMSG_LOGIN_SETTIMESPEED, SMSG_COMPRESSED_UPDATE_OBJECT,
            SMSG_FRIEND_LIST, SMSG_IGNORE_LIST, SMSG_INIT_WORLD_STATES, SMSG_WEATHER, SMSG_UPDATE_INSTANCE_OWNERSHIP]);
    assert(!gm.session.character.transferring && context.map(1).population == 1);

    // `.worldport` brings Anduin back, and Jaina sees him again.
    gm.write(Opcode.CMSG_MESSAGECHAT, chatBody(ChatType.CHAT_MSG_SAY, ".worldport 0 -8949.95 -132.49 83.53"));
    gm.read();
    gm.write(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
    gm.read();
    assert(context.map(0).seeEachOther(7, 8) && opcodesOf(watcher.read()) == [Opcode.SMSG_COMPRESSED_UPDATE_OBJECT]);
}

/// The Deadmines entrance: too low a level gets the trigger's message; level 10 enters the dungeon.
unittest
{
    auto db = newDatabase();
    auto context = newCreationContext(db);
    const at = Position(deadminesEntrance[0], deadminesEntrance[1], deadminesEntrance[2]);
    auto novice = loggedIn(context, db, 7, "Anduin", at);
    auto veteran = loggedIn(context, db, 8, "Jaina", at, AccountLevel.player, raceHuman, mapEasternKingdoms, 10);
    novice.read();

    novice.write(Opcode.CMSG_AREATRIGGER, ClientAreaTrigger(triggerDeadmines));
    const refused = novice.read();
    assert(opcodesOf(refused) == [Opcode.SMSG_AREA_TRIGGER_MESSAGE]);
    auto reader = ByteReader(refused[0].body_);
    assert(deserialize!ServerAreaTriggerMessage(reader).text == "You must be at least level 10 to enter.");

    // A trigger the player is not near does nothing.
    veteran.write(Opcode.CMSG_AREATRIGGER, ClientAreaTrigger(999));
    assert(veteran.read().length == 0);
    veteran.write(Opcode.CMSG_AREATRIGGER, ClientAreaTrigger(triggerDeadmines));
    assert(opcodesOf(veteran.read()) == [Opcode.SMSG_TRANSFER_PENDING, Opcode.SMSG_NEW_WORLD]);
    veteran.write(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
    const instance = veteran.session.character.instanceId;
    assert(instance != 0 && context.map(mapDeadmines, instance).population == 1, "in an instance of its own");

    assert(opcodesOf(novice.read()) == [Opcode.SMSG_DESTROY_OBJECT], "Jaina left the map");

    // `worldport` is an administrator's.
    novice.write(Opcode.CMSG_WORLD_TELEPORT, ClientWorldTeleport(0, mapMoltenCore, 1, 2, 3, 0));
    assert(opcodesOf(novice.read()) == [Opcode.SMSG_NOTIFICATION], "not an administrator");
}

/// The movement check: running is fine, a jump across the map is put back.
unittest
{
    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    auto runner = loggedIn(context, db, 7, "Anduin", Position(0, 0, 0));

    now += 3.seconds;
    runner.write(Opcode.MSG_MOVE_HEARTBEAT, moveTo(Position(20, 0, 0), MovementFlags.forward));
    assert(runner.session.state.position.x == 20 && runner.read().length == 0, "20 yards in 3 s: fine");

    runner.write(Opcode.MSG_MOVE_HEARTBEAT, moveTo(Position(400, 0, 0), MovementFlags.forward));
    const caught = runner.read();
    assert(opcodesOf(caught) == [Opcode.MSG_MOVE_TELEPORT_ACK] && runner.session.state.position.x == 20);
    runner.write(Opcode.MSG_MOVE_TELEPORT_ACK, ClientTeleportAck(7, 0, 0));

    // Game masters are not checked.
    auto gm = loggedIn(context, db, 8, "Jaina", Position(0, 0, 0), AccountLevel.gameMaster);
    gm.write(Opcode.MSG_MOVE_HEARTBEAT, moveTo(Position(4000, 0, 0)));
    assert(gm.session.state.position.x == 4000);
}

/**
 * Dungeon instances: two players on their own get a copy each; a group shares its leader's; a
 * creature killed in one copy is alive in the other; an empty copy goes after its unload delay,
 * and with it the binds to it.
 */
unittest
{
    import dmangos.world.creatures.creature : Creature, CreatureSpawn;
    import dmangos.world.session.packets : ClientGroupName;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    context.config.instanceUnloadDelay = 60;
    const at = Position(deadminesEntrance[0], deadminesEntrance[1], deadminesEntrance[2]);
    auto anduin = loggedIn(context, db, 7, "Anduin", at, AccountLevel.player, raceHuman, mapEasternKingdoms, 10);
    auto jaina = loggedIn(context, db, 8, "Jaina", at, AccountLevel.player, raceHuman, mapEasternKingdoms, 10);
    auto varian = loggedIn(context, db, 9, "Varian", at, AccountLevel.player, raceHuman, mapEasternKingdoms, 10);
    assert(context.dungeons.instanceable(mapDeadmines) && !context.dungeons.instanceable(mapEasternKingdoms));

    const mine = context.dungeons.instanceFor(7, mapDeadmines), hers = context.dungeons.instanceFor(8, mapDeadmines);
    assert(mine && hers && mine != hers, "alone: a copy each");
    assert(context.dungeons.instanceFor(7, mapDeadmines) == mine, "bound to it");

    // A group: Varian joins Jaina's and goes where her group is bound (she was bound before the group).
    jaina.write(Opcode.CMSG_GROUP_INVITE, ClientGroupName("varian"));
    varian.write(Opcode.CMSG_GROUP_ACCEPT, null);
    assert(context.groups.of(9) !is null);
    // The group is bound by its first member to go in after it formed.
    jaina.session.character.travel.teleportTo(mapDeadmines, Position(-16, -383, 61));
    jaina.write(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
    const groupCopy = jaina.session.character.instanceId;
    assert(context.dungeons.instanceFor(9, mapDeadmines) == groupCopy, "the group's copy");

    // A creature of the dungeon killed in one copy lives in the other.
    CreatureSpawn defias = {guid: 79999, entry: creatureInnkeeper, map: mapDeadmines, x: -16, y: -383, z: 61};
    auto inCopy = context.map(mapDeadmines, groupCopy), inMine = context.map(mapDeadmines, mine);
    auto a = context.creatureFactory.make(&defias), b = context.creatureFactory.make(&defias);
    a.instanceId = groupCopy;
    b.instanceId = mine;
    inCopy.addObject(a);
    inMine.addObject(b);
    a.die(inCopy, context.unixTime);
    context.deadCreatures.creatureDied(a);
    assert(b.alive && a.guid == b.guid, "the same spawn, two copies");

    // Everyone out of Anduin's copy (he was never in it): it goes after a minute, and his bind with it.
    const count = context.dungeons.instanceCount;
    now += 30.seconds;
    context.update(now);
    now += 31.seconds;
    context.update(now);
    now += 31.seconds;
    context.update(now);
    assert(context.dungeons.instanceCount < count && context.existingMap(mapDeadmines, mine) is null, "reset");
    assert(context.existingMap(mapDeadmines, groupCopy) !is null, "Jaina's group's copy is in use");
    const again = context.dungeons.instanceFor(7, mapDeadmines);
    assert(again != mine && again != groupCopy, "a fresh copy next time");

    // A full copy: no way in (here a limit of one, Jaina in it).
    context.worldData.instanceMaxPlayers[mapDeadmines] = 1;
    varian.read();
    assert(!varian.session.character.travel.commandTeleport(mapDeadmines, Position(-16, -381, 61), groupCopy), "full");
    assert(opcodesOf(varian.read()) == [Opcode.SMSG_TRANSFER_ABORTED]);
    context.worldData.instanceMaxPlayers[mapDeadmines] = 10;

    // Taken into another's copy (a GM's `.appear`): there, and they see each other.
    anduin.session.character.travel.commandTeleport(mapDeadmines, Position(-16, -382, 61), groupCopy);
    anduin.write(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
    assert(anduin.session.character.instanceId == groupCopy && context.seeEachOther(7, 8));
    assert(!context.seeEachOther(7, 9), "Varian is still outside");
}

/**
 * Instances saved: a raid copy, its binds and its dead come back after a restart, its lockout with
 * them; a player bound to one raid copy cannot follow a group bound to another.
 */
unittest
{
    import dmangos.world.creatures.creature : Creature, CreatureSpawn;
    import dmangos.world.session.packets : ClientGroupName;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    const at = Position(-8949.95f, -132.49f, 83.53f);
    auto anduin = loggedIn(context, db, 7, "Anduin", at, AccountLevel.player, raceHuman, mapEasternKingdoms, 60);
    auto jaina = loggedIn(context, db, 8, "Jaina", at, AccountLevel.player, raceHuman, mapEasternKingdoms, 60);

    const his = context.dungeons.instanceFor(7, mapMoltenCore), hers = context.dungeons.instanceFor(8, mapMoltenCore);
    assert(his && hers && his != hers);
    CreatureSpawn rager = {guid: 56000, entry: creatureInnkeeper, map: mapMoltenCore, x: 1, y: 1, z: 1};
    auto creature = context.creatureFactory.make(&rager);
    creature.instanceId = his;
    context.map(mapMoltenCore, his).addObject(creature);
    creature.die(context.map(mapMoltenCore, his), context.unixTime);
    context.deadCreatures.creatureDied(creature);
    assert(context.dungeons.deadInInstance(his, 56000));

    // Grouped under Jaina, whose copy the group is bound to: Anduin is locked to his own.
    jaina.write(Opcode.CMSG_GROUP_INVITE, ClientGroupName("anduin"));
    anduin.write(Opcode.CMSG_GROUP_ACCEPT, null);
    assert(context.dungeons.instanceFor(8, mapMoltenCore) == hers);
    assert(context.dungeons.lockedOutOfGroupRaid(7, mapMoltenCore) && !context.dungeons.lockedOutOfGroupRaid(8, mapMoltenCore));
    context.config.instanceIgnoreRaid = true; // a party may enter, for the test
    anduin.read();
    assert(!anduin.session.character.travel.commandTeleport(mapMoltenCore, Position(1, 1, 1)), "locked out");
    assert(opcodesOf(anduin.read()) == [Opcode.SMSG_TRANSFER_ABORTED]);
    // Nor taken into hers (a summons: TrinityCore issue 20568); she goes into her own.
    assert(!anduin.session.character.travel.teleportTo(mapMoltenCore, Position(1, 1, 1), null, hers), "summoned");
    assert(opcodesOf(anduin.read()) == [Opcode.SMSG_TRANSFER_ABORTED]);
    assert(!context.dungeons.lockedOutOfCopy(8, mapMoltenCore, hers));
    assert(context.dungeons.lockedOutOfCopy(7, mapMoltenCore, hers));

    // A restart: the copies, binds and dead are read back.
    auto again = newCreationContext(db);
    assert(again.dungeons.instanceCount == 2);
    assert(again.dungeons.instanceFor(7, mapMoltenCore) == his, "his lockout");
    assert(again.dungeons.deadInInstance(his, 56000), "its dead stay dead");
}

/**
 * Dungeons in a cluster (docs/CLUSTER.md): node 2 hosts the Deadmines, node 1 the ground
 * outside. A player on node 1 going in moves to node 2 first and gets its copy there, with an id of
 * the cluster's; another player sent into that copy (as `.appear` and `.summon` do) joins it there;
 * `.instance exit` brings the first out, and on node 1's ground it moves back home. A player saved
 * in the dungeon logging in on node 1 goes to node 2, into the copy it is bound to.
 */
unittest
{
    import std.format : format;
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.world.core.context : PlayerRelay, WorldContext;
    import dmangos.world.character : Character;
    import dmangos.world.session : WorldSession, WorldState;

    auto db = newDatabase();
    WorldContext[ushort] nodes = [1: newCreationContext(db), 2: newCreationContext(db)];
    auto now = MonoTime.currTime;
    foreach (id, node; nodes)
    {
        node.nodeId = id;
        node.clock = () => now;
        node.cluster.regionOwnerAround = (uint m, Position, float) => m == mapDeadmines ? ushort(2) : ushort(1);
    }

    static final class Mesh
    {
        WorldContext[ushort] nodes;
        WorldSession[uint][ushort] remotes; // node -> account -> owner-side session
        string[] log;
    }
    static final class Relay : PlayerRelay
    {
        Mesh mesh;
        ushort self;
        this(Mesh mesh, ushort self) { this.mesh = mesh; this.self = self; }
        void toHome(ushort home, uint account, ushort opcode, const(ubyte)[] body_)
        {
            mesh.nodes[home].sessions.sessionOf(account).fromOwner(opcode, body_);
        }
        void toOwner(ushort owner, uint account, ushort opcode, const(ubyte)[] body_)
        {
            if (auto s = account in mesh.remotes.require(owner, null))
                s.fromHome(opcode, body_);
        }
        void disconnect(ushort owner, uint account) { mesh.remotes[owner][account].clientGone(); }
        void migrate(ushort target, uint account, const(ubyte)[] state)
        {
            mesh.log ~= format!"migrate %s->%s"(self, target);
            if (auto home = mesh.nodes[target].sessions.sessionOf(account))
                if (home.worldState == WorldState.elsewhere)
                {
                    assert(home.arrive(state));
                    return;
                }
            const homeNode = Character.migrationHome(state);
            auto session = new WorldSession(mesh.nodes[target], Character.migrationAccount(state),
                homeNode ? homeNode : self);
            mesh.remotes.require(target, null)[account] = session;
            assert(session.arrive(state));
        }
        void left(ushort home, uint account, bool toCharacterScreen)
        {
            mesh.nodes[home].sessions.sessionOf(account).ownerLeft(toCharacterScreen);
        }
        void remoteDone(uint account) { mesh.remotes[self].remove(account); }
        void moved(ushort home, uint account, ushort next)
        {
            mesh.nodes[home].sessions.sessionOf(account).ownerMoved(next);
        }
    }
    auto mesh = new Mesh;
    mesh.nodes = nodes;
    foreach (id, node; nodes)
        node.playerRelay = new Relay(mesh, id);
    assert(nodes[2].dungeons.hostsDungeon(mapDeadmines) && !nodes[1].dungeons.hostsDungeon(mapDeadmines));
    assert(nodes[1].dungeons.instanceFor(7, mapDeadmines) == 0, "node 1 does not choose copies of node 2's dungeon");

    const outside = Position(deadminesEntrance[0], deadminesEntrance[1], deadminesEntrance[2]);
    auto anduin = loggedIn(nodes[1], db, 7, "Anduin", outside, AccountLevel.administrator, raceHuman,
        mapEasternKingdoms, 60);
    auto jaina = loggedIn(nodes[1], db, 8, "Jaina", outside, AccountLevel.player, raceHuman, mapEasternKingdoms, 60);
    anduin.read();
    jaina.read();
    const anduinAccount = db.loadable[7].account, jainaAccount = db.loadable[8].account;

    // In: node 1 sends Anduin to node 2, which teleports him into a copy of its own making.
    anduin.say(".worldport 36 -16 -383 61");
    assert(mesh.log == ["migrate 1->2"] && anduin.session.worldState == WorldState.elsewhere);
    auto there = mesh.remotes[2][anduinAccount];
    there.update(1.seconds); // the arrival: the teleport, its packets through node 1 to the client
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_NEW_WORLD));
    anduin.write(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
    const copy = there.character.instanceId;
    assert(copy && nodes[2].dungeons.instanceMap(copy).population == 1 && nodes[1].dungeons.instanceCount == 0);
    assert(db.loadInstances().instances.canFind!(r => r.id == copy && r.map == mapDeadmines), "saved");

    // The host is asked first: with the copy full, Jaina does not move at all, and is told why.
    nodes[1].dungeons.askDungeonEntry = (ushort host, ulong player, uint map, uint instance, bool gm, void delegate(ubyte) then)
        => then(nodes[host].dungeons.dungeonEntryProblem(player, map, instance, gm));
    nodes[2].worldData.instanceMaxPlayers[mapDeadmines] = 1;
    jaina.read();
    jaina.session.character.travel.commandTeleport(mapDeadmines, Position(-16, -381, 61), copy);
    assert(mesh.log == ["migrate 1->2"] && jaina.session.worldState == WorldState.inWorld, "turned away where she is");
    assert(opcodesOf(jaina.read()).canFind(Opcode.SMSG_TRANSFER_ABORTED));
    nodes[2].worldData.instanceMaxPlayers[mapDeadmines] = 10;
    now += 6.seconds;

    // The host changes while its yes is on its way: that yes lets no one in (audit 2026-12-01, cluster finding 13).
    {
        auto ask = nodes[1].dungeons.askDungeonEntry;
        auto hosts = nodes[1].cluster.regionOwnerAround;
        void delegate(ubyte) answer;
        nodes[1].dungeons.askDungeonEntry = (ushort, ulong, uint, uint, bool, void delegate(ubyte) then) {
            answer = then;
        };
        jaina.read();
        jaina.session.character.travel.commandTeleport(mapDeadmines, Position(-16, -381, 61), copy);
        assert(answer !is null);
        nodes[1].cluster.regionOwnerAround = (uint m, Position, float) => m == mapDeadmines ? ushort(3) : ushort(1);
        answer(0);
        assert(mesh.log == ["migrate 1->2"] && jaina.session.worldState == WorldState.inWorld, "not to the old host");
        assert(opcodesOf(jaina.read()).canFind(Opcode.SMSG_TRANSFER_ABORTED));
        nodes[1].cluster.regionOwnerAround = hosts;
        nodes[1].dungeons.askDungeonEntry = ask;
        now += 6.seconds;
    }

    // Four previous entries on node 1. The full-copy refusal consumed no slot.
    foreach (prior; 1001u .. 1005u)
        assert(nodes[1].dungeons.enteredInstance(jainaAccount, prior));
    // Jaina is sent into Anduin's copy: she moves to node 2 and goes into that one.
    jaina.session.character.travel.commandTeleport(mapDeadmines, Position(-16, -381, 61), copy);
    auto hers = mesh.remotes[2][jainaAccount];
    hers.update(1.seconds);
    jaina.write(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
    assert(hers.character.instanceId == copy && nodes[2].dungeons.instanceMap(copy).population == 2);
    assert(nodes[2].seeEachOther(7, 8));
    assert(nodes[1].dungeons.instanceLimitReached(jainaAccount, 1005) && !nodes[1].dungeons.instanceLimitReached(jainaAccount, copy),
        "the host charged the shared account exactly once for the actual destination copy");

    // Out: Anduin goes back where he came in from, on node 1's ground: he moves home first and is
    // teleported there.
    anduin.say(".instance exit");
    assert(mesh.log[$ - 1] == "migrate 2->1" && anduin.session.worldState == WorldState.inWorld);
    anduin.session.update(1.seconds); // the arrival: the teleport
    anduin.write(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
    assert(anduin.session.state.mapId == mapEasternKingdoms);

    // `.instance info` of the copy from node 1: sent to node 2, which hosts it, and answered from there.
    {
        import dmangos.cluster.protocol : GmRemote;
        import dmangos.world.gm.instance : describeInstance;
        import dmangos.world.gm.targets : GmRemoteOp, GmSink;

        GmRemote asked;
        ushort askedNode;
        nodes[1].cluster.gmRemote = (ushort node, const ref GmRemote m) { askedNode = node; asked = m; };
        anduin.read();
        anduin.say(format!".instance info %s"(copy));
        assert(askedNode == 2 && asked.op == GmRemoteOp.instanceInfo && asked.instance == copy);
        string[] lines;
        describeInstance(nodes[2], nodes[2].dungeons, copy, GmSink((string text) { lines ~= text; }));
        assert(lines.length >= 5 && lines[0].canFind("Instance ID:") && lines[2].canFind("Non-Raid"), "node 2 answers");
        nodes[1].cluster.gmRemote = null;
    }
    assert(anduin.session.character.instanceId == 0 && nodes[1].onlinePlayer(anduin.session.state.guid) !is null);

    // Jaina logs out in the dungeon; logging in again on node 1, she goes to node 2, into her copy.
    jaina.write(Opcode.CMSG_LOGOUT_REQUEST, null);
    now += 30.seconds;
    hers.update(30.seconds);
    assert(jaina.session.worldState == WorldState.characterScreen);
    db.moveOfflineCharacter(8, mapDeadmines, -16, -381, 61, 1581); // as she was saved (the memory database keeps no progress)
    jaina.write(Opcode.CMSG_PLAYER_LOGIN, ClientPlayerLogin(8));
    jaina.read();
    assert(jaina.session.worldState == WorldState.elsewhere && jaina.session.character is null,
        "node 1 has no copy for her: she is simulated on node 2");
    jaina.session.update(1.seconds);
    assert(mesh.log[$ - 1] == "migrate 1->2");
    assert(mesh.remotes[2][jainaAccount].character.instanceId == copy, "the copy she is bound to");
}

/**
 * A dungeon's region moving to another node (a rebalance, a takeover): the new host reads the copies,
 * binds and dead the last host saved, and goes on with ids above them; the last host forgets them
 * (from memory: the rows are the new host's now).
 */
unittest
{
    import dmangos.cluster.regions : Region;

    auto db = newDatabase();
    auto a = newCreationContext(db), b = newCreationContext(db);
    auto now = MonoTime.currTime;
    ushort host = 1;
    a.nodeId = 1;
    b.nodeId = 2;
    foreach (n; [a, b])
    {
        n.clock = () => now;
        n.cluster.regionOwnerAround = (uint, Position, float) => host;
    }
    const copy = a.dungeons.instanceFor(7, mapDeadmines);
    assert(copy && b.dungeons.instanceFor(7, mapDeadmines) == 0, "node 2 does not host it");
    db.saveInstanceRespawn(gameObject: false, 79999, copy, 0); // a creature killed there

    // A creature of the copy, loaded and hurt on node 1.
    import dmangos.scripting.api : Location;
    import dmangos.world.creatures.creature : CreatureSpawn;
    import dmangos.world.creatures.motion : PointMovement, WaypointMovement, WaypointNode;
    import dmangos.protocol.updatefields : UNIT_FIELD_HEALTH;

    CreatureSpawn defias = {guid: 79998, entry: creatureInnkeeper, map: mapDeadmines, x: -16, y: -383, z: 61};
    a.worldData.creatureSpawns ~= defias;
    b.worldData.creatureSpawns ~= defias;
    foreach (node; [a, b])
        node.worldData.waypoints.addEntryNode(defias.entry, 1, WaypointNode(1, -10, -380, 61));
    auto inCopy = a.map(mapDeadmines, copy);
    auto hurt = a.creatureFactory.make(&a.worldData.creatureSpawns[$ - 1]);
    hurt.instanceId = copy;
    hurt.values.setHealth(7u);
    inCopy.addObject(hurt);
    hurt.ai.hostWalkPath(1, run: false);
    auto opponentSpawn = defias;
    opponentSpawn.guid += 2;
    opponentSpawn.x += 2;
    a.worldData.creatureSpawns ~= opponentSpawn;
    b.worldData.creatureSpawns ~= opponentSpawn;
    auto opponent = a.creatureFactory.make(&opponentSpawn);
    opponent.instanceId = copy;
    inCopy.addObject(opponent);
    hurt.ai.attackedBy(inCopy.unit(opponent.guid));
    assert(hurt.ai.inCombat, "the route was suspended by combat");
    hurt.ai.hostMoveNow(Location(-24, -384, 61), 82, true);
    assert(cast(PointMovement) hurt.generator !is null && !hurt.spline.finalized);

    host = 2;
    ubyte[][uint] leaving;
    auto dungeon = [Region(40, mapDeadmines)];
    auto moving = dungeon.dup;
    moving[0].next = 2;
    a.recovery.regionsChanged(null, moving, null, leaving);
    const(ubyte)[][uint] arriving;
    foreach (id, bytes; leaving)
        arriving[id] = bytes;
    b.recovery.regionsChanged(dungeon, null, arriving, leaving);
    import dmangos.world.creatures.creature : Creature;

    auto there = b.dungeons.instanceMap(copy);
    assert(there !is null, "the copy came along");
    auto same = cast(Creature) there.findObject(hurt.guid);
    assert(same !is null && same.instanceId == copy && same.values.health == 7, "as it was");
    assert(same.ai.inCombat && cast(const WaypointMovement) same.ai.movementAfterCombat() !is null,
        "combat still holds the scripted route for when the creature goes home");
    auto activeMove = cast(PointMovement) same.generator;
    assert(activeMove !is null && activeMove.notifyScript && activeMove.arrivalPoint == 82);
    assert(same.spline.path == hurt.spline.path && same.spline.timePassed == hurt.spline.timePassed);
    assert(b.dungeons.instanceFor(7, mapDeadmines) == copy, "the bind, as saved");
    assert(b.dungeons.deadInInstance(copy, 79999), "its dead stay dead");
    const another = b.dungeons.instanceFor(8, mapDeadmines);
    assert(another && another > copy, "new ids above the saved ones");
    assert(a.instanceState(copy) is null, "node 1 forgot it");
    assert(db.loadInstances().instances.length == 2, "and deleted nothing");
}

/// Resetting one's dungeons: an empty copy goes (and the bind with it); one with the player inside does not.
unittest
{
    import std.algorithm.searching : canFind;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    const at = Position(deadminesEntrance[0], deadminesEntrance[1], deadminesEntrance[2]);
    auto anduin = loggedIn(context, db, 7, "Anduin", at, AccountLevel.player, raceHuman, mapEasternKingdoms, 10);
    anduin.read();
    const first = context.dungeons.instanceFor(7, mapDeadmines);
    anduin.write(Opcode.CMSG_RESET_INSTANCES, null);
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_INSTANCE_RESET), "reset");
    assert(context.dungeons.instanceFor(7, mapDeadmines) != first, "a new copy next time");

    anduin.session.character.travel.teleportTo(mapDeadmines, Position(-16, -383, 61));
    anduin.write(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
    anduin.read();
    anduin.write(Opcode.CMSG_RESET_INSTANCES, null);
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_INSTANCE_RESET_FAILED), "not while inside");
}

/// A raid's copies reset all together at fixed times: welcomed with the time left, warned before, sent home at it.
unittest
{
    import core.time : minutes;
    import dmangos.world.core.context : WorldContext;

    // The schedule: the first a period after today at the hour, then a period on from the last.
    enum long day = 86_400;
    const now = 20_000 * day + 10 * 3600; // 10:00
    assert(imported!"dmangos.world.instances.dungeons".Dungeons.nextRaidReset(0, now, 7, 4) == 20_007 * day + 4 * 3600);
    assert(imported!"dmangos.world.instances.dungeons".Dungeons.nextRaidReset(20_000 * day + 4 * 3600, now, 7, 4) == 20_007 * day + 4 * 3600,
        "this morning's past: a week on");
    assert(imported!"dmangos.world.instances.dungeons".Dungeons.nextRaidReset(19_990 * day + 4 * 3600, now, 3, 4) == 20_002 * day + 4 * 3600, "missed ones skipped");

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto clock = MonoTime.currTime;
    context.clock = () => clock;
    const reset = context.dungeons.raidResetAt(mapMoltenCore);
    assert(reset > context.unixTime && db.loadRaidResets()[mapMoltenCore] == reset, "kept in instance_reset");

    auto ragna = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.administrator);
    ragna.read();
    ragna.write(Opcode.CMSG_WORLD_TELEPORT, ClientWorldTeleport(0, mapMoltenCore, 1, 2, 3, 0));
    ragna.read();
    ragna.write(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
    const copy = ragna.session.character.instanceId;
    assert(copy && context.dungeons.instanceResetAt(copy) == reset, "its copy resets with the raid");
    const welcome = bodyOf(ragna.read(), Opcode.SMSG_RAID_INSTANCE_MESSAGE);
    assert(welcome.length == 12 && ByteReader(welcome).read!uint == 4, "welcomed");

    // An hour before: the warning in hours; a minute before: leave.
    clock += (reset - context.unixTime - 3500).seconds;
    ragna.session.update(1.seconds);
    auto warned = bodyOf(ragna.read(), Opcode.SMSG_RAID_INSTANCE_MESSAGE);
    assert(warned.length == 12 && ByteReader(warned).read!uint == 1, "hours");
    ragna.session.update(1.seconds);
    assert(bodyOf(ragna.read(), Opcode.SMSG_RAID_INSTANCE_MESSAGE).length == 0, "once");
    clock += (reset - context.unixTime - 50).seconds;
    ragna.session.update(1.seconds);
    warned = bodyOf(ragna.read(), Opcode.SMSG_RAID_INSTANCE_MESSAGE);
    assert(warned.length == 12 && ByteReader(warned).read!uint == 3, "a minute: leave");

    // The reset: sent home; the copy, empty, goes.
    clock += 60.seconds;
    ragna.session.update(1.seconds);
    assert(opcodesOf(ragna.read()).canFind(Opcode.SMSG_TRANSFER_PENDING), "sent home");
    ragna.write(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
    assert(ragna.session.state.mapId == mapEasternKingdoms);
    context.update(clock);
    context.update(clock + 1.seconds);
    assert(context.dungeons.instanceResetAt(copy) == 0, "the copy reset");
    assert(context.dungeons.raidResetAt(mapMoltenCore) > reset, "the next one");
}

/**
 * Hardcore's dungeon lockout: a copy a player below level 60 is bound to stays a day, empty or not, its player held
 * to it and unable to reset it; a level 60 player's copy goes when empty, as anywhere.
 */
unittest
{
    import dmangos.world.core.config : WorldConfig;

    auto db = newDatabase();
    auto context = newCreationContext(db, (ref WorldConfig settings) { settings.hardcore = true; });
    auto now = MonoTime.currTime;
    context.clock = () => now;
    context.config.instanceUnloadDelay = 60;
    const at = Position(deadminesEntrance[0], deadminesEntrance[1], deadminesEntrance[2]);
    auto anduin = loggedIn(context, db, 7, "Anduin", at, AccountLevel.player, raceHuman, mapEasternKingdoms, 10);
    auto jaina = loggedIn(context, db, 8, "Jaina", at, AccountLevel.player, raceHuman, mapEasternKingdoms, 60);
    const his = context.dungeons.instanceFor(7, mapDeadmines), hers = context.dungeons.instanceFor(8, mapDeadmines);
    assert(his && hers && his != hers);
    foreach (_; 0 .. 4)
    {
        now += 31.seconds;
        context.update(now);
    }
    assert(context.dungeons.instanceFor(7, mapDeadmines) == his, "held to his copy");
    uint[] reset, busy;
    context.dungeons.resetDungeonsOf(7, reset, busy);
    assert(reset.length == 0 && context.dungeons.instanceFor(7, mapDeadmines) == his, "not his to reset");
    const again = context.dungeons.instanceFor(8, mapDeadmines);
    assert(again != hers, "level 60: a fresh copy");
}
