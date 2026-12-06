/**
 * Killing for experience and loot: tapping, the rewards of a kill, who may loot a corpse, and the
 * loot opcodes: `Looting`, a part of `dmangos.world.character.Character` (`Character.looting`).
 *
 * The first player to hurt a creature taps it: it and its group get the experience and the loot.
 * A group shares the experience by level among its members near the kill (74 yards), with a bonus
 * for its size; a member more than the grey level above the creature gets none. The loot goes by
 * the group's loot method (`dmangos.world.character.loot`).
 */
module dmangos.world.character.loothandlers;


import dmangos.world.core.money : Copper;
import dmangos.world.core.context : WorldContext;
import dmangos.world.core.mapworld : MapWorld;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.character.loot : Loot, LootRule;
import dmangos.world.core.map : Map;
import dmangos.world.session.opcodes : Opcode;

/// Supply cluster delivery on the map that currently owns this loot.
package(dmangos.world) void bindLootDelivery(MapWorld world, Map map, Loot loot, bool rolls, bool master)
{
    import dmangos.cluster.protocol : GroupLootRoll, LootCoinShare;
    import dmangos.log : warning;
    import dmangos.mysql : DatabaseException;
    import dmangos.world.data.database : LootAwardKey, LootAwardResult, LootCoinCredit;
    import dmangos.world.character.loot : CoinPayout;
    import dmangos.world.objects : lowGuid;
    import dmangos.world.cluster.replication : Replica;
    import dmangos.world.objects.updatefields : TypeId;

    const crossNodeRolls = rolls && world.cluster.sendRemoteGroupLoot !is null && world.cluster.deliverRemote !is null;
    const crossNodeMaster = master && world.cluster.sendRemoteGroupLoot !is null;
    const canResumeOutdoorRoll = !map.instanceId && loot.checkpoint !is null;
    if ((loot.remoteMembers.length || canResumeOutdoorRoll) && (crossNodeRolls || crossNodeMaster))
    {
        loot.rollMap = map.id;
        loot.nextRoll = &world.nextGameplaySequence;
        loot.sendRemoteRoll = (ushort node, const ref GroupLootRoll message) {
            if (node != world.node)
                return world.cluster.sendRemoteGroupLoot(node, message);
            world.groupRelay.groupLootRollArrived(node, message);
            return true;
        };
        loot.localAwardNode = world.node;
        loot.loadRemoteAward = (const ref LootAwardKey key) {
            try
            {
                return world.worldDatabase.loadLootAward(key);
            }
            catch (DatabaseException error)
            {
                warning!"group loot award %s could not be checked yet: %s"(key.token, error.msg);
                return LootAwardResult.init;
            }
        };
        loot.expireRemoteAward = (const ref LootAwardKey key) {
            import dmangos.world.character.inventory : InventoryResult;

            try
            {
                // A recipient's claim keeps the award while its item may still be written: the row stays claimed,
                // and the award is sent again.
                world.worldDatabase.expireLootAward(key, world.unixTime);
                return world.worldDatabase.loadLootAward(key);
            }
            catch (DatabaseException error)
            {
                warning!"group loot award %s could not be expired yet: %s"(key.token, error.msg);
                return LootAwardResult.init;
            }
        };
        loot.remoteMemberNode = (ulong guid) {
            if (auto player = cast(Replica) map.findObject(guid))
                if (player.fields.type == TypeId.player && player.owner != world.node)
                    return player.owner;
            const route = world.remoteKillRecipient(guid, map).node;
            return cast(ushort)(route == world.node ? 0 : route);
        };
        if (crossNodeRolls)
            loot.tellRemoteRoller = (ushort node, ulong guid, Opcode opcode, const(ubyte)[] body_) {
                world.cluster.deliverRemote(node, guid, cast(ushort) opcode, body_);
            };
    }
    const remoteCoins = !map.instanceId && world.node && world.cluster.sendRemoteLootCoins !is null && world.cluster.canSendLootCoins !is null;
    if (loot.checkpoint !is null || remoteCoins)
    {
        if (remoteCoins)
            loot.coinNode = (ulong guid) {
                if (auto remote = cast(Replica) map.findObject(guid))
                    if (remote.fields.type == TypeId.player && remote.owner != world.node
                        && world.cluster.canSendLootCoins(remote.owner))
                        return remote.owner;
                return ushort(0);
            };
        loot.coinIssuer = world.node ? world.node : 1;
        loot.nextCoinPayout = &world.nextGameplaySequence;
        loot.saveCoinPayout = (const ref CoinPayout payout) {
            LootCoinCredit[] shares;
            foreach (ref recipient; payout.recipients)
                if (recipient.copper && world.playerGuid(lowGuid(recipient.guid)) == recipient.guid)
                    shares ~= LootCoinCredit(lowGuid(recipient.guid), recipient.copper);
            try
            {
                return world.worldDatabase.saveLootCoinSplit(payout.issuer, payout.token, shares);
            }
            catch (DatabaseException error)
            {
                warning!"group coin split %s could not be saved yet: %s"(payout.token, error.msg);
                return false;
            }
        };
        loot.notifyCoinRecipients = (const ref CoinPayout payout) {
            foreach (ref recipient; payout.recipients)
                if (recipient.copper)
                {
                    if (world.onlinePlayer(recipient.guid) !is null)
                        world.groupRelay.redeemLootCoinShare(lowGuid(recipient.guid));
                    else if (recipient.node && world.cluster.sendRemoteLootCoins !is null)
                    {
                        const message = LootCoinShare(payout.token, recipient.guid, map.id, recipient.copper);
                        world.cluster.sendRemoteLootCoins(recipient.node, message);
                    }
                }
        };
    }
}

/// Rebind a creature's loot to its local viewers and preserve the type's completion behavior.
package(dmangos.world) void bindCreatureLoot(MapWorld world, Map map, Creature creature, Loot loot)
{
    import dmangos.world.character : Character;
    import dmangos.world.character.loot : ClientLootType, Looter;

    const exclusive = loot.clientType == ClientLootType.pickpocketing;
    const skin = exclusive && creature.skinned, pocket = exclusive && !skin;
    loot.find = (ulong guid) {
        auto session = world.onlinePlayer(guid);
        if (session is null || session.currentMap !is map || ((pocket || skin) && guid !in loot.owners))
            return null;
        return cast(Looter) session;
    };
    loot.clock = () => world.unixTime;
    if (pocket)
    {
        loot.lootedForAll = () {
            creature.pocketsEmptied = true;
            creature.pocketsRestockAt = world.unixTime + world.settings.creaturePickpocketRestockDelay;
        };
        if (world.deadCreatures.canCheckpointPickpocket(creature))
        {
            loot.changed = () {
                if (creature.alive && creature.loot is loot)
                    world.worldDatabase.savePickpocket(world.deadCreatures.checkpointPickpocket(creature));
            };
            loot.checkpoint = () {
                loot.changed();
                return world.settleWrites();
            };
            loot.storeReward = (Looter looter, imported!"dmangos.world.character.loot".LootItem item, bool sendError) {
                auto player = cast(Character) looter;
                return player.looting.storeLootItem(item.itemId, item.count, item.randomPropertyId, sendError,
                    pocketCheckpoint: () => world.deadCreatures.checkpointPickpocket(creature, item, looter.looterGuid));
            };
            bindLootDelivery(world, map, loot, false, false);
        }
        return;
    }
    if (world.deadCreatures.canCheckpointCorpse(creature))
    {
        loot.checkpoint = () {
            world.deadCreatures.saveCorpseLoot(creature);
            return world.settleWrites();
        };
        loot.storeReward = (Looter looter, imported!"dmangos.world.character.loot".LootItem item, bool sendError) {
            auto player = cast(Character) looter;
            return player.looting.storeLootItem(item.itemId, item.count, item.randomPropertyId, sendError,
                corpseCheckpoint: () => world.deadCreatures.checkpointCorpse(creature, item, looter.looterGuid));
        };
    }
    loot.changed = () {
        world.deadCreatures.saveCorpseLoot(creature);
        map.refreshViewers(creature);
        if (!skin && loot.replicatesLootView)
            map.refreshReplicaLootView(creature);
    };
    loot.lootedForAll = () {
        if (skin)
        {
            creature.loot = null;
            creature.corpseTimer = 1;
        }
        else
        {
            creature.lootedOut();
            map.flushObjectChanges(creature);
        }
        map.refreshViewers(creature);
    };
}

/// See the module documentation.
final class Looting
{
    import dmangos.world.character : Character, PlayerDirectory;
    import dmangos.world.cluster.hooks : ClusterHooks;
    import dmangos.world.core.context : WorldContext;
    import dmangos.world.core.map : MapDirectory;
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    import dmangos.world.creatures.deaths : DeadCreatures;
    import dmangos.world.social.group : Groups;
    import dmangos.world.session : Handles, WorldState;
    import dmangos.bytes;
    import dmangos.world.spells.auras : AuraInterrupt;

    private Character me;

    // What it uses of the world, handed at construction.
    private ClusterHooks cluster;
    private WorldContext context;
    private DeadCreatures deadCreatures;
    private WorldEnvironment env;
    private Groups groups;
    private MapDirectory maps;
    private PlayerDirectory players;

    ///
    this(Character me,
         ClusterHooks cluster,
         WorldContext context,
         DeadCreatures deadCreatures,
         WorldEnvironment env,
         Groups groups,
         MapDirectory maps,
         PlayerDirectory players)
    {
        this.me = me;
        this.cluster = cluster;
        this.context = context;
        this.deadCreatures = deadCreatures;
        this.env = env;
        this.groups = groups;
        this.maps = maps;
        this.players = players;
    }

    import dmangos.protocol.loot : ClientOpenItem, lootError, lootReleaseResponse, lootStartRoll;
    import dmangos.protocol.combat : partyKillLog;
    import dmangos.world.core.money : Copper;
    import std.algorithm.comparison : max;
    import dmangos.log : info;
    import dmangos.world.core.context : WorldContext;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.core.defines : ItemClass, nullBag, nullSlot, UnitFlags;
    import dmangos.world.character.experience;
    import dmangos.world.character.inventory : EquipError, InventoryResult, Item, ItemPosCount;
    import dmangos.world.data.database : LootAwardKey;
    import dmangos.world.character.loot;
    import dmangos.world.session.inworld : ArrivalAction;
    import dmangos.world.character.loothandlers : ClientLootMasterGive, ClientLootRoll, ClientLootSlot;
    import dmangos.cluster.protocol : GroupLootRoll;
    import dmangos.world.core.map : Map, packetBody;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes;
    import dmangos.world.session.packets : ClientGuid, ServerItemPushResult;
    import dmangos.world.character.player : DeathState;
    import dmangos.world.objects.updatefields;

    package(dmangos.world) ulong lootTarget; // the loot whose window is open

package(dmangos.world):

    /// The loot `guid` holds on this map (a creature's corpse, an open chest); null if none.
    package(dmangos.world) Loot lootOf(ulong guid)
    {
        import dmangos.world.objects.gameobject : GameObject;

        if (auto creature = cast(Creature) me.map.findObject(guid))
            return creature.loot;
        if (auto bones = cast(imported!"dmangos.world.character.corpse".Corpse) me.map.findObject(guid))
            return bones.loot;
        if (auto go = cast(GameObject) me.map.findObject(guid))
            return go.loot;
        if (auto loot = guid in itemLoots)
            return *loot;
        return null;
    }

    /// The loot of the items this player opened and has not emptied, by item guid.
    package Loot[ulong] itemLoots;

    /**
     * The client opens a lootable item in the bags (not locked, or unlocked, and the
     * player's level enough), its loot (`item_loot_template`, its money) shown; emptied, it is gone.
     */
    @Handles(Opcode.CMSG_OPEN_ITEM, WorldState.inWorld)
    void handleOpenItem(const ClientOpenItem request)
    {
        import dmangos.world.character.inventory : itemDynFlagUnlocked;
        import dmangos.world.character : Character;

        auto item = me.player.inventory[request.bag, request.slot];
        if (item is null)
            return me.bags.sendEquipError(InventoryResult.itemNotFound);
        const proto = item.entry in env.worldData.items;
        if (proto is null)
            return me.bags.sendEquipError(InventoryResult.itemNotFound);
        if (proto.requiredLevel > me.player.data.level)
            return me.bags.sendEquipError(EquipError(InventoryResult.lootCantLootThatNow, item));
        // A lock that needs picking (a `Lock.dbc` skill) stays shut.
        if (proto.details.lockId && !(item.values[ITEM_FIELD_FLAGS] & itemDynFlagUnlocked))
        {
            const lock = env.clientData.locks.lookup(proto.details.lockId);
            if (lock is null || lock.skill[0] || lock.skill[1])
                return me.bags.sendEquipError(EquipError(InventoryResult.itemLocked, item));
        }
        // A gift: unwrapped, what was in it (`character_gifts`) back as it was.
        {
            import dmangos.world.character.inventory : itemDynFlagWrapped, ItemState;

            if (item.values[ITEM_FIELD_FLAGS] & itemDynFlagWrapped)
            {
                uint entry, flags;
                const inside = env.worldDatabase.loadGift(item.guid, entry, flags) ? entry in env.worldData.items : null;
                if (inside is null)
                {
                    me.player.inventory.destroy(item.bagSlot, item.slot); // nothing known inside
                    env.worldDatabase.deleteGift(item.guid);
                    return me.flushInventory();
                }
                item.changeEntry(inside);
                item.values.set!ITEM_FIELD_GIFTCREATOR(0UL);
                item.values.set!ITEM_FIELD_FLAGS(flags);
                me.player.inventory.setState(item, ItemState.changed);
                env.worldDatabase.deleteGift(item.guid);
                return me.flushInventory();
            }
        }
        showItemLoot(item);
    }

    /**
     * An item's own loot (`item_loot_template`, its money) shown to the player: an item opened, or a
     * lockbox picked open; emptied, the item is destroyed. `disenchanting`: what it disenchants into
     * (`disenchant_loot_template` by its `DisenchantID`) instead, which is temporary: released, what is left
     * goes into the bags (lost where it does not fit) and the item is destroyed all the same (CMaNGOS
     * `Loot::Release`, `LOOT_DISENCHANTING`).
     */
    /**
     * 3.3.5a: a spell's own loot (`spell_loot_template` by its id: a created random item, a research's discovery)
     * straight into the bags, what does not fit lost (TrinityCore 3.3.5 `Player::AutoStoreLoot`, the cores' way).
     * Whether the spell has one.
     */
    package(dmangos.world) bool storeSpellLoot(uint spellId)
    {
        static if (imported!"dmangos.clientversion".isWotlk)
        {
            const template_ = env.worldData.loot.spell[spellId];
            if (template_ is null)
                return false;
            auto self = me;
            auto loot = new Loot(me.player.guid, (ulong who) => who == self.player.guid ? cast(Looter) self : null);
            loot.owners[me.player.guid] = true;
            bool meets(uint condition)
            {
                return me.npcs.conditionMet(condition);
            }

            bool allowed(ulong, const LootItem it)
            {
                return it.quest ? me.quests.hasForItem(it.itemId) : it.condition == 0 || me.npcs.conditionMet(it.condition);
            }

            loot.fill(template_, env.worldData.loot, env.worldData.items, me.map.random, &meets, &allowed);
            foreach (it; loot.items)
                if (me.player.guid in it.allowed)
                    storeLoot(it.itemId, it.count, it.randomPropertyId, true);
            return true;
        }
        else
            return false;
    }

    package void showItemLoot(Item item, bool disenchanting = false, bool prospecting = false, bool milling = false)
    {
        const proto = item.proto;
        const guid = item.fullGuid;
        auto loot = itemLoots.get(guid, null);
        disenchanting |= prospecting || milling; // (2.4.3's prospecting, 3.3.5a's milling: as disenchanting, five used up)
        if (loot !is null && disenchanting)
        {
            loot.lootedForAll = null; // another kind of loot: made again
            itemLoots.remove(guid);
            loot = null;
        }
        if (loot is null)
        {
            auto self = me;
            loot = new Loot(guid, (ulong who) => who == self.player.guid ? cast(Looter) self : null);
            loot.clock = () => env.unixTime;
            loot.clientType = ClientLootType.pickpocketing;
            loot.owners[me.player.guid] = true;
            loot.currentLooter = me.player.guid;
            loot.rule = LootRule.notGroup;
            const lootTemplate = milling ? env.worldData.loot.milling[item.entry]
                : prospecting ? env.worldData.loot.prospecting[item.entry]
                : disenchanting ? env.worldData.loot.disenchant[proto.details.disenchantId]
                : env.worldData.loot.item[item.entry];
            if (const template_ = lootTemplate)
            {
                bool meets(uint condition)
                {
                    return me.npcs.conditionMet(condition);
                }

                bool allowed(ulong, const LootItem it)
                {
                    if (it.quest)
                        return me.quests.hasForItem(it.itemId);
                    return it.condition == 0 || me.npcs.conditionMet(it.condition);
                }

                loot.fill(template_, env.worldData.loot, env.worldData.items, me.map.random, &meets, &allowed);
            }
            if (disenchanting)
                loot.beforeRelease = (Looter looter) {
                    foreach (it; loot.items)
                        if (it.slotTypeFor(looter.looterGuid, loot) != LootSlotType.none)
                            looter.storeLoot(it.itemId, it.count, it.randomPropertyId, true);
                    loot.items = null; // what did not fit is lost
                };
            else
                loot.generateMoney(proto.details.minMoneyLoot, proto.details.maxMoneyLoot, me.map.random);
            // An item's loot released: emptied, the item is destroyed.
            loot.lootedForAll = () {
                itemLoots.remove(guid);
                if (auto still = me.trading.itemByGuid(guid))
                {
                    if (prospecting || milling)
                    {
                        uint used = 5;
                        me.player.inventory.destroyCount(still, used);
                    }
                    else
                        me.player.inventory.destroy(still.bagSlot, still.slot);
                    me.flushInventory(true);
                }
            };
            itemLoots[guid] = loot;
        }
        if (lootTarget && lootTarget != guid)
            if (auto other = lootOf(lootTarget))
                other.release(me);
        loot.showContentTo(me);
    }

    /// `SMSG_LOOT_RESPONSE` with an error: the window does not open.
    void sendLootError(ulong guid, LootError error)
    {
        me.deliver(lootError(guid, error));
    }

    /// The client loots: the window opens on a corpse in reach, if there is something for this player.
    @Handles(Opcode.CMSG_LOOT, WorldState.inWorld)
    void handleLoot(const ClientGuid request)
    {
        if (me.player.deathState != DeathState.alive || me.transferring || !me.map.questSpawnVisible(me.player, request.guid))
            return;
        if (me.player.values.getByte!UNIT_FIELD_BYTES_1(0) != 0)
            return sendLootError(request.guid, LootError.notStanding);
        // Bones whose insignia this player took (`removedInsignia`).
        if (auto bones = cast(imported!"dmangos.world.character.corpse".Corpse) me.map.findObject(request.guid))
        {
            const a = me.player.position, b = bones.position;
            if (a.distanceSq(b) > 10.0f ^^ 2)
                return sendLootError(request.guid, LootError.tooFar);
            if (bones.loot is null)
            {
                return me.deliver(lootReleaseResponse(request.guid));
            }
            if (lootTarget && lootTarget != request.guid)
                if (auto other = lootOf(lootTarget))
                    other.release(me);
            me.auras.interrupt(AuraInterrupt.looting);
            return bones.loot.showContentTo(me);
        }
        auto creature = cast(Creature) me.map.findObject(request.guid);
        if (creature is null)
        {
            me.actAtReplica(request.guid, ArrivalAction(0, 0, 0, request.guid)); // the corpse is another node's
            return;
        }
        const range = max(5.0f, creature.values.get!UNIT_FIELD_COMBATREACH + 4.0f / 3
            + me.player.values.get!UNIT_FIELD_COMBATREACH);
        const a = me.player.position, b = creature.position;
        if (a.distanceSq(b) > range ^^ 2)
            return sendLootError(request.guid, LootError.tooFar);
        if (creature.alive || creature.loot is null)
        {
            return me.deliver(lootReleaseResponse(request.guid));
        }
        if (lootTarget && lootTarget != request.guid)
            if (auto other = lootOf(lootTarget))
                other.release(me);
        me.auras.interrupt(AuraInterrupt.looting); // CMaNGOS's `DoLoot`
        recheckQuestLoot(creature.loot);
        recheckRemoteMasterLoot(creature.loot);
        creature.inspectingLoot();
        creature.loot.showContentTo(me);
        deadCreatures.saveCorpseLoot(creature);
    }

    /// The client takes the money from the open window.
    @Handles(Opcode.CMSG_LOOT_MONEY, WorldState.inWorld)
    void handleLootMoney()
    {
        if (auto loot = lootTarget ? lootOf(lootTarget) : null)
            loot.sendGold(me);
    }

    /// The client takes an item from the open window into the bags.
    @Handles(Opcode.CMSG_AUTOSTORE_LOOT_ITEM, WorldState.inWorld)
    void handleAutostoreLootItem(const ClientLootSlot request)
    {
        auto loot = lootTarget ? lootOf(lootTarget) : null;
        if (loot is null)
            return;
        auto item = loot.itemInSlot(request.slot);
        if (item is null)
        {
            me.bags.sendEquipError(InventoryResult.itemNotFound);
            return loot.release(me);
        }
        if (item.quest)
            recheckQuestLoot(loot);
        const type = item.slotTypeFor(me.player.guid, loot);
        if (item.blocked || type == LootSlotType.none
            || (type == LootSlotType.master && item.condition && !me.npcs.conditionMet(item.condition)))
            return loot.release(me);
        loot.sendItem(me, item);
    }

    /// At the corpse, the player's current quest log is authoritative, even after a handoff.
    void recheckQuestLoot(Loot loot)
    {
        import dmangos.world.character : Character;

        bool changed = loot.recheckQuestLooter(me.player.guid, (const LootItem item) => me.quests.hasForItem(item.itemId));
        if (loot.currentLooter && loot.currentLooter != me.player.guid)
            if (auto current = cast(Character) loot.find(loot.currentLooter))
                changed |= loot.recheckQuestLooter(current.looterGuid,
                    (const LootItem item) => current.quests.hasForItem(item.itemId));
        if (changed && loot.changed !is null)
            loot.changed();
    }

    /// The master's item conditions can be checked locally once their simulation arrives.
    void recheckRemoteMasterLoot(Loot loot)
    {
        if (loot.masterStartsRemote && me.player.guid == loot.masterLooter)
            loot.checkMasterConditions(&me.npcs.conditionMet);
    }

    /// The client closes the loot window.
    @Handles(Opcode.CMSG_LOOT_RELEASE, WorldState.inWorld)
    void handleLootRelease(const ClientGuid request)
    {
        if (auto loot = lootOf(request.guid))
            return loot.release(me);
        if (lootTarget == request.guid)
            lootWindow(request.guid, false);
    }

    /// The master looter hands an item to a member who may have it.
    @Handles(Opcode.CMSG_LOOT_MASTER_GIVE, WorldState.inWorld)
    void handleLootMasterGive(const ClientLootMasterGive request)
    {
        import dmangos.world.character : Character;

        auto loot = lootOf(request.loot);
        if (loot is null)
            return;
        if (loot.rule != LootRule.masterLoot || me.player.guid != loot.masterLooter)
            return sendLootError(request.loot, LootError.didntKill);
        auto item = loot.itemInSlot(request.slot);
        if (item is null)
            return me.bags.sendEquipError(InventoryResult.itemNotFound);
        if (item.remoteAward || item.slotTypeFor(me.player.guid, loot) != LootSlotType.master
            || (item.condition && !me.npcs.conditionMet(item.condition)))
            return sendLootError(request.loot, LootError.masterOther);
        if (auto target = cast(Character) loot.find(request.target))
        {
            if ((request.target in item.allowed || request.target in loot.remoteMembers)
                && (!item.condition || target.npcs.conditionMet(item.condition)))
            {
                item.blocked = false;
                return loot.notifyMasterAwardError(loot.sendItem(target, item, false));
            }
            return sendLootError(request.loot, LootError.masterOther);
        }
        if (!loot.sendRemoteMasterAward(request.target, item))
            sendLootError(request.loot, LootError.masterOther);
    }

    /// The client rolls on an item: need, greed or pass.
    @Handles(Opcode.CMSG_LOOT_ROLL, WorldState.inWorld)
    void handleLootRoll(const ClientLootRoll request)
    {
        if (request.vote > (imported!"dmangos.clientversion".isWotlk ? RollVote.disenchant : RollVote.greed))
            return;
        if (auto loot = lootOf(request.loot))
        {
            loot.vote(me, request.slot, cast(RollVote) request.vote);
            return;
        }
        if (auto offer = RemoteLootKey(request.loot, request.slot) in remoteLootOffers)
            voteOnRemoteLoot(*offer, cast(RollVote) request.vote);
    }

    static struct RemoteLootKey
    {
        ulong target;
        uint slot;
    }

    static struct RemoteLootOffer
    {
        GroupLootRoll message;
        ushort node;
        long expires;
        bool voted;
        bool awardHandled;
    }

    RemoteLootOffer[RemoteLootKey] remoteLootOffers;

    private static struct RemoteLootHandoff
    {
        import dmangos.serialization : LengthPrefix;

        @LengthPrefix!ushort RemoteLootOffer[] offers;
    }

    void writeRemoteLootHandoff(ref ByteWriter writer)
    {
        import dmangos.serialization : serialize;

        RemoteLootHandoff snapshot;
        const now = env.unixTime;
        foreach (ref offer; remoteLootOffers)
            if (offer.expires >= now && offer.message.map == me.map.id)
                snapshot.offers ~= offer;
        serialize(writer, snapshot);
    }

    void readRemoteLootHandoff(ref ByteReader reader)
    {
        import dmangos.serialization : deserialize;

        const snapshot = deserialize!RemoteLootHandoff(reader);
        const now = env.unixTime;
        foreach (ref offer; snapshot.offers)
            if (offer.expires >= now && offer.node && offer.message.roll && offer.message.map == me.map.id
                && offer.message.player == me.player.guid && offer.message.slot < maxLootItems)
                remoteLootOffers[RemoteLootKey(offer.message.loot, offer.message.slot)] = offer;
    }

    /// The owner of the visible copy may change while a roll prompt is still open.
    private ushort remoteLootOwner(ulong target)
    {
        import dmangos.world.cluster.replication : Replica;

        if (auto replica = cast(Replica) me.map.findObject(target))
            if (replica.owner != env.node && (replica.fields.type == TypeId.unit
                || replica.fields.type == TypeId.gameObject))
                return replica.owner;
        return 0;
    }

    private bool sendRemoteLootVote(ref RemoteLootOffer offer, ushort node)
    {
        auto message = offer.message;
        message.action = GroupLootRoll.Action.vote;
        const previous = offer.node;
        offer.node = node;
        if (cluster.sendRemoteGroupLoot !is null && cluster.sendRemoteGroupLoot(node, message))
            return true;
        offer.node = previous;
        return false;
    }

    /// Replay a recorded vote to a new loot owner. The original roll token makes replays harmless.
    void updateRemoteLootOffers()
    {
        if (!remoteLootOffers.length)
            return;
        const now = env.unixTime;
        RemoteLootKey[] expired;
        foreach (key, ref offer; remoteLootOffers)
        {
            if (offer.expires < now || offer.message.map != me.map.id)
            {
                expired ~= key;
                continue;
            }
            if (offer.voted && !offer.awardHandled)
                if (const owner = remoteLootOwner(key.target))
                    if (owner != offer.node)
                        sendRemoteLootVote(offer, owner);
        }
        foreach (key; expired)
            remoteLootOffers.remove(key);
    }

    void voteOnRemoteLoot(ref RemoteLootOffer offer, RollVote vote)
    {
        if (offer.voted || offer.expires < env.unixTime)
            return;
        if (offer.message.condition && !me.npcs.conditionMet(offer.message.condition))
            vote = RollVote.notValid;
        else if (offer.message.needBeforeGreed && vote != RollVote.pass && !canUseItem(offer.message.item))
            vote = RollVote.pass;
        offer.message.choice = vote;
        offer.voted = true; // an award can come back synchronously in memory
        const owner = remoteLootOwner(offer.message.loot);
        if (!sendRemoteLootVote(offer, owner ? owner : offer.node))
            offer.voted = false;
    }

    package(dmangos.world) void offerRemoteLoot(ushort node, const ref GroupLootRoll message)
    {
        foreach (key; remoteLootOffers.keys)
            if (remoteLootOffers[key].expires < env.unixTime)
                remoteLootOffers.remove(key);
        const key = RemoteLootKey(message.loot, message.slot);
        if (auto previous = key in remoteLootOffers)
        {
            if (previous.message.roll == message.roll)
            {
                if (previous.node != node && remoteLootOwner(message.loot) == node)
                {
                    if (!previous.voted)
                        previous.node = node;
                    else if (!previous.awardHandled)
                        sendRemoteLootVote(*previous, node);
                }
                return;
            }
            if (previous.node == node && previous.message.roll > message.roll)
                return;
        }
        remoteLootOffers[key] = RemoteLootOffer(message, node, env.unixTime + lootRollSeconds + 30);
        if ((message.condition && !me.npcs.conditionMet(message.condition))
            || (message.needBeforeGreed && !canUseItem(message.item)))
            voteOnRemoteLoot(remoteLootOffers[key], RollVote.pass);
        else
            me.deliver(lootStartRoll(message.loot, message.slot, message.item,
                message.randomProperty, map: me.player.data.map));
    }

    package(dmangos.world) bool acceptRemoteLootAward(ushort node, const ref GroupLootRoll message, bool localDrop)
    {
        auto offer = RemoteLootKey(message.loot, message.slot) in remoteLootOffers;
        // After a crash the original prompt can be gone. A current owner can finish its award.
        if (offer is null || offer.expires < env.unixTime)
            return localDrop || remoteLootOwner(message.loot) == node;
        if ((offer.node != node && remoteLootOwner(message.loot) != node && !localDrop)
            || offer.message.roll != message.roll || !offer.voted
            || (offer.message.choice != RollVote.need && offer.message.choice != RollVote.greed)
            || offer.awardHandled
            || offer.message.item != message.item || offer.message.count != message.count
            || offer.message.randomProperty != message.randomProperty)
            return false;
        offer.awardHandled = true;
        return true;
    }

    // -----------------------------------------------------------------------
    // The kill
    // -----------------------------------------------------------------------

    /// The first player to hurt a creature taps it, for itself and its group.
    public void tapCreature(Creature victim)
    {
        if (victim.lootRecipient)
            return;
        auto group = groups.of(me.player.guid);
        victim.setLootRecipient(me.player.guid, group is null ? 0 : group.id);
    }

    /**
     * The rewards of a kill: the player who tapped the creature
     * (or this one) and its group get the experience, and the loot is made for them.
     */
    void rewardKill(Creature victim)
    {
        import dmangos.world.character : Character;

        if (victim.lootRecipient && players.onlinePlayer(victim.lootRecipient) is null
            && cluster.killShareElsewhere !is null)
        {
            import dmangos.world.cluster.replication : Replica;

            if (cast(Replica) me.map.findObject(victim.lootRecipient))
                return rewardCreatureKillFor(context, me.map, victim, victim.lootRecipient);
        }
        auto tapper = players.onlinePlayer(victim.lootRecipient);
        if (tapper is null || tapper.map !is me.map)
            tapper = me;
        if (victim.lootRecipient == 0)
            tapCreature(victim);
        // The killing blow, in the combat log (`PARTY_KILL`): to the killer and its group near the kill, when it
        // is the tapper's or of the tapper's group (CMaNGOS's `Unit::Kill`).
        {
            auto group = groups.of(me.player.guid);
            if (tapper is me || (group !is null && group is groups.of(tapper.player.guid)))
            {
                const kill = partyKillLog(me.player.guid, victim.guid);
                me.deliver(kill);
                if (group !is null)
                    foreach (ref slot; group.members)
                        if (slot.guid != me.player.guid)
                            if (auto member = players.onlinePlayer(slot.guid))
                                if (member.map is me.map && member.looting.atGroupRewardDistance(victim))
                                    member.deliver(kill);
            }
        }
        tapper.looting.rewardAtKill(victim);
        tapper.looting.prepareBodyLoot(victim);
        me.map.flushObjectChanges(victim);
        me.map.refreshViewers(victim);
    }

    /// The experience of a kill, for the player alone or shared by its group.
    package(dmangos.world) void rewardAtKill(Creature victim)
    {
        rewardCreatureExperience(context, me.map, victim, me.player.guid);
    }

    /// Another node's kill, shared with this player in its group (`KillShare`).
    package(dmangos.world) void killShared(const ref imported!"dmangos.cluster.protocol".KillShare share)
    {
        import dmangos.world.character.experience : KillPlace, KillValue;

        me.quests.killedMonster(share.entry, share.victim);
        if (share.reputationRate > 0)
            me.reputations.rewardKillReputation(share.entry, share.level, share.reputationRate);
        if (share.petShare > 0) // its pet's, before it perhaps passes its pet's level
            me.pets.gainsKillXp(KillValue(share.level, share.elite, cast(KillPlace) share.place, share.multiplier),
                share.petShare, share.petHalved);
        if (share.xp)
            me.explorer.giveXP(share.xp, share.victim, share.rate);
        me.flushPlayerChanges();
    }

    /// What the experience of a kill needs to know of `victim`.
    KillValue killValue(const Creature victim)
    {
        return killValueAt(context, me.map, victim);
    }

    /// Whether this player shares a group kill: on the kill's map, and within 74 yards of it (anywhere in a dungeon).
    package bool atGroupRewardDistance(const Creature victim)
    {
        return atGroupRewardDistance(maps.existingMap(victim.spawn.map, victim.instanceId), victim.position);
    }

    /// ditto, for a place on a map
    package bool atGroupRewardDistance(const Map there, Position b)
    {
        if (me.map !is there || me.transferring)
            return false;
        if (const entry = env.clientData.maps.lookup(me.map.id))
            if (entry.isDungeon)
                return true;
        const a = me.player.position;
        return a.distanceSq(b) <= groupXpDistance ^^ 2;
    }

    /**
     * A corpse's loot: who may
     * loot (this player, or its group's members near the kill or fighting it, by the group's method,
     * the round-robin turn moving on), and what there is.
     */
    package void prepareBodyLoot(Creature victim)
    {
        prepareBodyLootFor(context, me.map, victim, me.player.guid);
    }

    /// Who may loot: for loot at `at`, the members within reach of it (`setLootRightsFor`).
    package(dmangos.world) void setLootRights(Loot loot, Position at)
    {
        setLootRightsFor(context, me.map, me.player.guid, loot, at);
    }

    // -----------------------------------------------------------------------
    // The looter
    // -----------------------------------------------------------------------

    /// See `Looter.storeLoot`: the item stored, everyone in the group told.
    public uint storeLoot(uint entry, uint count, int randomPropertyId, bool sendError)
    {
        return storeLootItem(entry, count, randomPropertyId, sendError);
    }

    /// Whether `storeLootItem` finds room for the item, without storing it.
    package(dmangos.world) uint lootItemFits(uint entry, uint count, bool sendError)
    {
        ItemPosCount[] dest;
        const result = me.player.inventory.canStoreNew(nullBag, nullSlot, dest, entry, count);
        if (result != InventoryResult.ok && sendError)
            me.bags.sendEquipError(EquipError(result, null, null, 0, entry));
        return result;
    }

    package(dmangos.world) uint storeLootItem(uint entry, uint count, int randomPropertyId, bool sendError,
        scope imported!"dmangos.world.data.database".InstanceChestRecord delegate() checkpoint = null,
        const LootAwardKey award = LootAwardKey.init,
        scope imported!"dmangos.world.data.database".InstanceCorpseRecord delegate() corpseCheckpoint = null,
        scope imported!"dmangos.world.data.database".PickpocketRecord delegate() pocketCheckpoint = null)
    {
        ItemPosCount[] dest;
        const result = me.player.inventory.canStoreNew(nullBag, nullSlot, dest, entry, count);
        if (result != InventoryResult.ok)
        {
            if (sendError)
                me.bags.sendEquipError(EquipError(result, null, null, 0, entry));
            return result;
        }
        auto item = me.player.inventory.storeNew(dest, entry, randomPropertyId); // (a suffix's negative too)
        if (item is null)
            return InventoryResult.itemNotFound;
        auto pushed = ServerItemPushResult(me.player.guid, 0, 0, 1, item.bagSlot, item.count == count ? item.slot
            : uint.max, item.entry, 0, cast(int) item.values[ITEM_FIELD_RANDOM_PROPERTIES_ID], count);
        static if (imported!"dmangos.clientversion".isTbc)
            pushed.countHeld = me.player.inventory.count(item.entry);
        if (auto group = groups.of(me.player.guid))
            group.broadcast(imported!"dmangos.protocol.packet".packet(pushed));
        else
            me.send(pushed);
        me.flushInventory(false, checkpoint is null ? imported!"dmangos.world.data.database".InstanceChestRecord.init
            : checkpoint(), award, corpse: corpseCheckpoint is null
                ? imported!"dmangos.world.data.database".InstanceCorpseRecord.init : corpseCheckpoint(),
            pocket: pocketCheckpoint is null ? imported!"dmangos.world.data.database".PickpocketRecord.init : pocketCheckpoint());
        return InventoryResult.ok;
    }

    /// See `Looter.receiveMoney`.
    public void receiveMoney(uint copper)
    {
        me.player.receive(Copper(copper));
        me.flushInventory(true);
    }

    /// 2.4.3: the player passes on every roll, for this session (the cores' `m_PassOnGroupLoot`).
    package(dmangos.world) bool passOnLoot;

    /// 2.4.3's "Pass on Loot" (`CMSG_OPT_OUT_OF_LOOT`: whether, a uint).
    @Handles(Opcode.CMSG_OPT_OUT_OF_LOOT, WorldState.inWorld)
    void handleOptOutOfLoot(const imported!"dmangos.protocol.client".ClientOptOutOfLoot request)
    {
        static if (imported!"dmangos.clientversion".isTbc)
            passOnLoot = request.optOut != 0;
    }

    /// See `Looter.canUseItem`.
    public bool canUseItem(uint entry)
    {
        import dmangos.world.character.inventory : itemSkill, itemSubclassWeaponFist, skillFistWeapons;

        // Need before greed's "can't use": the item's own requirements, and its weapon or armor skill (a mage
        // and mail; docs/FORMULAS.md "Group loot").
        const proto = entry in env.worldData.items;
        if (proto is null || me.player.inventory.canUse(proto) != InventoryResult.ok)
            return false;
        const skill = proto.itemClass == ItemClass.weapon && proto.subClass == itemSubclassWeaponFist
            ? skillFistWeapons : itemSkill(proto);
        return skill == 0 || me.player.skillRank(skill) != 0;
    }

    /// See `Looter.mayDisenchant`.
    public bool mayDisenchant(uint entry)
    {
        enum uint skillEnchanting = 333;
        const proto = entry in env.worldData.items;
        return proto !is null && proto.details.disenchantId && proto.details.requiredDisenchantSkill >= 0
            && env.worldData.loot.disenchant[proto.details.disenchantId] !is null
            && me.player.skillValue(skillEnchanting)[0] >= proto.details.requiredDisenchantSkill;
    }

    /// See `Looter.receiveDisenchanted`: what the item disenchants into, into the bags (what does not fit is lost).
    public void receiveDisenchanted(uint entry)
    {
        const proto = entry in env.worldData.items;
        if (proto is null || !proto.details.disenchantId)
            return;
        const template_ = env.worldData.loot.disenchant[proto.details.disenchantId];
        if (template_ is null)
            return;
        auto self = me;
        auto loot = new Loot(me.player.guid, (ulong who) => who == self.player.guid ? cast(Looter) self : null);
        loot.owners[me.player.guid] = true;
        bool meets(uint condition)
        {
            return me.npcs.conditionMet(condition);
        }

        bool allowed(ulong, const LootItem it)
        {
            return !it.quest && (it.condition == 0 || me.npcs.conditionMet(it.condition));
        }

        loot.fill(template_, env.worldData.loot, env.worldData.items, me.map.random, &meets, &allowed);
        foreach (it; loot.items)
            storeLoot(it.itemId, it.count, it.randomPropertyId, true);
    }

    /// See `Looter.lootWindow`: the player starts looting (`UNIT_FLAG_LOOTING`), or stops.
    public void lootWindow(ulong target, bool open)
    {
        const flags = me.player.values.get!UNIT_FIELD_FLAGS;
        if (open)
        {
            lootTarget = target;
            me.player.values.set!UNIT_FIELD_FLAGS(flags | UnitFlags.looting);
        }
        else
        {
            if (lootTarget == target)
                lootTarget = 0;
            me.player.values.set!UNIT_FIELD_FLAGS(flags & ~UnitFlags.looting);
        }
        me.flushPlayerChanges();
    }

    /// Leaving the map (logging out, a far teleport): an open loot window is let go.
    void releaseLootOnLeave()
    {
        if (lootTarget == 0)
            return;
        if (auto loot = lootOf(lootTarget))
            loot.release(me);
        lootTarget = 0;
    }
}

// The kill-reward and loot-rights steps, shared by a player's kill and one another node resolved
// (`RemoteSpells`): they take the world (`MapWorld`) and the map, not a player.

private
{
    import dmangos.world.core.defines : UnitFlags;
    import dmangos.world.character.experience;
    import dmangos.world.character.loot;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.character.player : DeathState;
    import dmangos.world.objects.updatefields;
}

package KillValue killValueAt(imported!"dmangos.world.core.worldenvironment".WorldEnvironment env, Map map, const Creature victim)
{
    enum uint critter = 8, noXp = 0x2; // the critter creature type; the static flag for no experience
    enum uint rankNormal = 0, rankRare = 4;
    const t = victim.template_;
    KillValue value;
    value.level = victim.values.get!UNIT_FIELD_LEVEL;
    value.elite = t.rank != rankNormal && t.rank != rankRare;
    if (const entry = env.clientData.maps.lookup(map.id))
    {
        value.place = entry.isRaid ? KillPlace.raid : entry.isDungeon ? KillPlace.dungeon : KillPlace.world;
        // (by the zone: the Blood Elf and Draenei lands on map 530 are Azeroth's, CMaNGOS-tbc `GetContentLevelsForMapAndZone`)
        if (entry.expansion >= 1)
            value.expansion = cast(ubyte) env.clientData.contentExpansion(map.id, map.zoneAt(victim.position));
    }
    value.multiplier = t.experienceMultiplier;
    value.noXp = t.creatureType == critter || (t.staticFlags1 & noXp) != 0;
    return value;
}

package(dmangos.world) void rewardCreatureKillFor(MapWorld world, Map map, Creature victim, ulong tapper)
{
    rewardCreatureExperience(world, map, victim, tapper);
    prepareBodyLootFor(world, map, victim, tapper);
    map.flushObjectChanges(victim);
    map.refreshViewers(victim);
}

/// A kill's credit to a player: its quests', and 3.3.5a's achievements'.
private void creditKill(imported!"dmangos.world.character".Character player, uint entry, ulong victim, bool heroic)
{
    player.quests.killedMonster(entry, victim);
    static if (imported!"dmangos.clientversion".isWotlk)
        player.achievements.killed(entry, heroic);
}

package void rewardCreatureExperience(MapWorld world, Map map, Creature victim, ulong tapper)
{
    import dmangos.cluster.protocol : KillShare;
    import dmangos.world.cluster.replication : Replica;
    import dmangos.world.character : Character;

    const value = killValueAt(world, map, victim);
    auto group = world.groups.of(tapper);
    if (group is null)
    {
        if (auto local = world.onlinePlayer(tapper))
        {
            local.reputations.rewardKillReputation(victim, 1);
            local.honor.rewardForCreature(victim);
            creditKill(local, victim.template_.entry, victim.guid, map.heroic);
            const xp = killGain(local.player.data.level, value);
            // The pet's, of its level, before its owner perhaps passes its level; only for a kill that gives its
            // owner experience: "the Hunter must still kill creatures from which he/she will gain experience"
            // (patch 1.7.0; docs/research/rules-verification.md, 472 and 475).
            if (xp)
                local.pets.gainsKillXp(value);
            return local.explorer.giveXP(xp, victim.guid, 1.0f);
        }
        if (world.cluster.killShareElsewhere !is null)
        {
            const owner = world.remoteKillRecipient(tapper, map);
            if (owner.node)
            {
                const xp = killGain(owner.level, value);
                auto share = KillShare(tapper, victim.guid, victim.template_.entry, value.level, xp, 1, 1);
                if (xp) // as here: the pet only for a kill that gives its owner experience
                    share.withPetValue(value, 1, false);
                world.cluster.killShareElsewhere(owner.node, share);
            }
        }
        return;
    }
    // The members near the kill: here, or (in a cluster) simulated by another node whose replica is here.
    static struct Near
    {
        Character here;  // null: on node `node`
        ulong guid;
        ushort node;
        uint level;
        bool alive;
        float reputationRate = 0;
        uint xp;
        float rate = 1;
        float share = 0; // of the kill's experience: its pet's share too
    }
    Near[] members;
    foreach (ref slot; group.members)
    {
        if (auto member = world.onlinePlayer(slot.guid))
        {
            if (member.looting.atGroupRewardDistance(victim))
                members ~= Near(member, slot.guid, 0, member.player.data.level,
                    member.player.deathState == DeathState.alive);
        }
        else if (world.cluster.killShareElsewhere !is null)
            if (auto replica = cast(Replica) map.findObject(slot.guid))
            {
                const p = replica.position, v = victim.position;
                const dungeon_ = world.clientData.maps.lookup(map.id) !is null && world.clientData.maps.lookup(map.id).isDungeon;
                if (dungeon_ || p.distanceSq(v) <= groupXpDistance ^^ 2)
                    members ~= Near(null, slot.guid, replica.owner, replica.fields().get!UNIT_FIELD_LEVEL,
                        replica.fields().get!UNIT_FIELD_HEALTH > 0);
            }
    }
    // The living members near the kill, their levels added up, the highest and the highest not grey.
    uint sumLevel, nearCount;
    Near* highest, highestNotGray;
    foreach (ref m; members)
    {
        if (!m.alive)
            continue;
        ++nearCount;
        sumLevel += m.level;
        if (highest is null || highest.level < m.level)
            highest = &m;
        if (!isGray(m.level, victim.values.get!UNIT_FIELD_LEVEL)
            && (highestNotGray is null || highestNotGray.level < m.level))
            highestNotGray = &m;
    }
    // The reputation: all of it to each, as alone (docs/FORMULAS.md, "Reputation").
    foreach (ref m; members)
        if (m.alive)
            m.reputationRate = 1;
    if (highest !is null && highestNotGray !is null)
    {
        import std.math : round;

        const xp = killGain(highestNotGray.level, value);
        const rate = groupRate(nearCount);
        // The experience: each a share by its level; members above the highest not grey get none.
        foreach (ref m; members)
        {
            if (!m.alive || m.level > highestNotGray.level)
                continue;
            const share = rate * m.level / sumLevel;
            const memberXp = highest is highestNotGray ? xp * share : xp * share * 0.5f + 1.0f;
            m.xp = cast(uint) round(memberXp);
            m.rate = rate;
            m.share = share;
        }
    }
    const entry = victim.template_.entry, level = victim.values.get!UNIT_FIELD_LEVEL;
    // Every member near the kill gets the kill's quest credit, its reputation, its experience.
    foreach (ref m; members)
    {
        if (m.here !is null)
        {
            creditKill(m.here, entry, victim.guid, map.heroic);
            if (m.alive)
                m.here.honor.rewardForCreature(victim);
            if (m.reputationRate > 0)
                m.here.reputations.rewardKillReputation(victim, m.reputationRate);
            if (m.xp)
            {
                // Its pet: the experience of the pet's level, by the member's share (CMaNGOS's
                // `RewardGroupAtKill_helper`, which applies the share twice: once here).
                m.here.pets.gainsKillXp(value, m.share, highest !is highestNotGray);
                m.here.explorer.giveXP(m.xp, victim.guid, m.rate);
            }
        }
        else
        {
            KillShare share = {target: m.guid, victim: victim.guid, entry: entry, level: level, xp: m.xp,
                rate: m.rate, reputationRate: m.reputationRate};
            if (m.xp)
                share.withPetValue(value, m.share, highest !is highestNotGray);
            world.cluster.killShareElsewhere(m.node, share);
        }
    }
}

package void prepareBodyLootFor(MapWorld world, Map map, Creature victim, ulong tapper)
{
    import dmangos.world.character : Character;
    import dmangos.world.character.loothandlers : bindCreatureLoot, bindLootDelivery;

    enum uint noLoot = 0x4; // the static flag for no loot
    const t = victim.template_;
    if (t.staticFlags1 & noLoot)
        return lootedOutNow(world, map, victim);
    auto loot = new Loot(victim.guid, null);
    bindCreatureLoot(world, map, victim, loot);
    setLootRightsFor(world, map, tapper, loot, victim.position);

    const(LootTemplate) template_ = t.lootId ? world.worldData.loot.creature[t.lootId] : null;
    if (template_ is null && t.maxLootGold == 0)
        return lootedOutNow(world, map, victim);
    if (template_ !is null)
    {
        bool meets(uint condition)
        {
            return world.conditionMet(condition, tapper);
        }

        bool allowed(ulong guid, const LootItem item)
        {
            // (3.3.5a: one side's own item to that side's only: the cores' estimate, TrinityCore 3.3.5's
            // `LootItem::AllowedForPlayer`)
            if (const proto = item.itemId in world.worldData.items)
                if (proto.flags2)
                    if (auto owner = world.onlinePlayer(guid))
                        if (!proto.sideAllows(world.clientData.teamForRace(owner.player.data.race)
                                == imported!"dmangos.world.data.clientdata".Team.alliance))
                            return false;
            if (item.quest)
            {
                // A quest item: only for one whose quest still asks for it.
                auto owner = world.onlinePlayer(guid);
                return owner !is null && owner.quests.hasForItem(item.itemId);
            }
            if (item.condition == 0)
                return true;
            auto owner = world.onlinePlayer(guid);
            return owner !is null && owner.npcs.conditionMet(item.condition);
        }

        loot.fill(template_, world.worldData.loot, world.worldData.items, map.random, &meets, &allowed);
    }
    loot.generateMoney(t.minLootGold, t.maxLootGold, map.random);
    if (!loot.lootedForEveryone() && victim.retainSummonedLootCorpse())
    {
        bindCreatureLoot(world, map, victim, loot);
        bindLootDelivery(world, map, loot, loot.rule == LootRule.groupLoot || loot.rule == LootRule.needBeforeGreed,
            loot.rule == LootRule.masterLoot);
    }
    victim.loot = loot;
    loot.beginQuestLootChecks(map.id, &world.nextGameplaySequence, world.cluster.sendQuestLootCheck);
    if (victim.loot !is null && loot.lootedForEveryone())
        lootedOutNow(world, map, victim);
    else if (victim.loot !is null)
    {
        world.deadCreatures.saveNewCorpse(victim);
        if (loot.replicatesLootView)
            map.refreshReplicaLootView(victim);
    }
}

/// Nothing (more) to loot from `victim`: skinnable if it has a skin, its viewers told.
package void lootedOutNow(MapWorld world, Map map, Creature victim)
{
    victim.lootedOut();
    if (victim.skinnable)
        world.deadCreatures.saveNewCorpse(victim);
    map.flushObjectChanges(victim);
}

/**
 * Who may loot `loot`, at `at`: the tapper's group's members within its reward distance of it, by the group's method.
 * A member out of reach has no part, though it fought: "will not receive a share of any gold" and cannot roll (WoWWiki
 * "Party", 2006-11; docs/research/rules-verification.md, 559).
 */
package void setLootRightsFor(MapWorld world, Map map, ulong tapper, Loot loot, Position at)
{
    import dmangos.world.character : Character;
    import dmangos.world.social.groupservice : LootTurnHost, LootTurnReply, LootTurnRequest;
    import dmangos.world.character.loothandlers : bindLootDelivery;
    import dmangos.world.cluster.replication : Replica;

    auto group = world.groups.of(tapper);
    if (group is null)
    {
        loot.owners[tapper] = true;
        loot.currentLooter = tapper;
        loot.rule = LootRule.notGroup;
        const owner = world.remoteKillRecipient(tapper, map).node;
        if (owner && owner != world.node)
        {
            loot.remoteTapper = tapper;
            if (world.cluster.sendQuestLootCheck !is null)
                loot.remoteMembers[tapper] = owner;
        }
        if (loot.checkpoint !is null)
            bindLootDelivery(world, map, loot, false, false);
        return;
    }
    loot.rule = cast(LootRule) group.lootMethod;
    loot.threshold = group.lootThreshold;
    const crossNodeRolls = world.cluster.sendRemoteGroupLoot !is null && world.cluster.deliverRemote !is null
        && (loot.rule == LootRule.groupLoot || loot.rule == LootRule.needBeforeGreed);
    const crossNodeMaster = loot.rule == LootRule.masterLoot && world.cluster.sendRemoteGroupLoot !is null;
    const crossNodeCoins = world.cluster.sendRemoteLootCoins !is null && world.cluster.canSendLootCoins !is null;
    const rotates = loot.rule == LootRule.roundRobin || loot.rule == LootRule.groupLoot
        || loot.rule == LootRule.needBeforeGreed;
    foreach (ref member; group.members)
    {
        const guid = member.guid;
        auto looter = world.onlinePlayer(guid);
        if (looter is null)
        {
            if (rotates || crossNodeCoins || crossNodeMaster || world.cluster.sendQuestLootCheck !is null)
                if (auto remote = cast(Replica) map.findObject(guid))
                {
                    const b = remote.position;
                    if (remote.fields.type == TypeId.player && remote.owner != world.node
                        && at.distanceSq(b) <= groupXpDistance ^^ 2)
                        loot.remoteMembers[guid] = remote.owner;
                }
            continue;
        }
        if (looter.looting.atGroupRewardDistance(map, at))
            loot.owners[guid] = true;
    }
    if (loot.rule == LootRule.masterLoot)
    {
        loot.masterLooter = group.looter;
        loot.masterStartsRemote = crossNodeMaster && group.looter in loot.remoteMembers;
        if (loot.masterStartsRemote)
            loot.owners[group.looter] = true;
        if (group.looter !in loot.owners)
            loot.rule = LootRule.groupLoot;
    }
    const remoteMasterAwards = crossNodeMaster && loot.rule == LootRule.masterLoot && loot.remoteMembers.length;
    bindLootDelivery(world, map, loot, crossNodeRolls, remoteMasterAwards);
    if (rotates)
    {
        auto eligible = loot.owners.keys ~ loot.remoteMembers.keys;
        if (eligible.length > 1)
        {
            loot.remoteTurns = loot.remoteMembers.length != 0;
            loot.waitForTurn(tapper);
            auto request = LootTurnRequest(group.id, tapper, eligible, world.node,
                world.nextGameplaySequence(), world.unixTime);
            world.services.call!(LootTurnHost.take)(request,
                (LootTurnReply turn) { loot.finishTurn(turn.looter); announceLooters(loot); });
            return;
        }
    }
    else if (loot.owners.length > 1 && loot.rule != LootRule.freeForAll)
    {
        loot.currentLooter = group.takeLootTurn(loot.owners.keys);
        return announceLooters(loot);
    }
    else if (remoteMasterAwards)
    {
        loot.currentLooter = loot.masterLooter;
        return announceLooters(loot);
    }
    loot.currentLooter = tapper;
    loot.owners[tapper] = true;
    loot.rule = LootRule.notGroup;
}

/// 2.4.3: a group's corpse tells its looters who loots it (`SMSG_LOOT_LIST`); not free for all, nor one looter's.
private void announceLooters(Loot loot)
{
    static if (imported!"dmangos.clientversion".isTbc)
    {
        if (loot.rule == LootRule.freeForAll || loot.rule == LootRule.notGroup || loot.find is null)
            return;
        const packet = imported!"dmangos.protocol.loot".lootList(loot.target,
            loot.rule == LootRule.masterLoot ? loot.masterLooter : 0, loot.currentLooter);
        foreach (guid; loot.owners.byKey)
            if (auto looter = loot.find(guid))
                looter.deliver(packet);
    }
}

/// `CMSG_AUTOSTORE_LOOT_ITEM`
struct ClientLootSlot
{
    ubyte slot;
}

/// `CMSG_LOOT_MASTER_GIVE`
struct ClientLootMasterGive
{
    ulong loot;
    ubyte slot;
    ulong target;
}

/// `CMSG_LOOT_ROLL`
struct ClientLootRoll
{
    ulong loot;
    uint slot;
    ubyte vote;
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

version (unittest)
{
    import core.time : MonoTime, msecs, seconds;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.core.context : WorldContext;
    import dmangos.world.core.defines : UnitFlags;
    import dmangos.world.core.map : Map;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.session.opcodes;
    import dmangos.world.session.packets : ClientGuid;
    import dmangos.world.cluster.replication : Replicator;
    import dmangos.world.character.teleport : moveTo;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    /// Replicates loot sources from the owner (node 2) to the player's node.
    final class LootReplicaLink : Replicator
    {
        Map viewer;
        void create(ushort, uint, ulong cell, ulong guid, const(ubyte)[] state, ulong ownership)
        {
            viewer.replicaCreated(2, cell, guid, state);
        }
        void values(ushort, uint, ulong guid, const(ubyte)[] slots) { viewer.replicaValues(2, guid, slots); }
        void move(ushort, uint, ulong guid, ushort opcode, const(ubyte)[] body_, const(ubyte)[] motion)
        {
            viewer.replicaMoved(2, guid, opcode, body_, motion);
        }
        void remove(ushort, uint, ulong guid) { viewer.replicaRemoved(2, guid); }
        void inRange(ushort, uint, Position, float, ushort, const(ubyte)[]) {}
    }

    /// The innkeeper made a level 1 creature of 30 health that drops 10 copper and jerky.
    Creature lootableInnkeeper(WorldContext context, uint condition = 0)
    {
        import dmangos.world.character.loot : lootRow, LootStore, LootStores;

        context.worldData.loot = LootStores.create();
        context.worldData.loot.creature.add(99, lootRow(itemJerky, 100, 0, 1, 1, condition));
        auto t = context.worldData.creatureTemplates.edit(creatureInnkeeper);
        t.lootId = 99;
        t.minLootGold = t.maxLootGold = 10;
        auto victim = cast(Creature) context.map(0).findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
        victim.values.set!UNIT_FIELD_LEVEL(1u);
        victim.values.set!UNIT_FIELD_HEALTH(30u);
        return victim;
    }

    /// Swings at `victim` until it dies.
    void killIt(ref TestClient client, Creature victim, ref MonoTime now)
    {
        client.write(Opcode.CMSG_ATTACKSWING, ClientGuid(victim.guid));
        foreach (_; 0 .. 200)
        {
            now += 2.seconds;
            client.session.update(2000.msecs);
            if (!victim.alive)
                break;
        }
        assert(!victim.alive);
    }
}

/**
 * Killing a creature: the experience, its corpse lootable by its killer only, the money and the item
 * taken; then nothing is left and it is no longer lootable.
 */
unittest
{
    import std.algorithm.searching : canFind;
    import dmangos.world.core.context : WorldContext;
    import dmangos.world.character.loot : LootStatus;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
    auto varian = loggedIn(context, db, 9, "Varian", Position(-8945, -132, 83.5f));
    anduin.read();
    varian.read();
    auto victim = lootableInnkeeper(context);
    auto me = anduin.session.character;
    const money = me.money;

    (cast() me).setSkill(162, 1, 5); // unarmed, as a new character has it
    const unarmedBefore = me.skillValue(162)[0];
    killIt(anduin, victim, now);
    auto after = anduin.read();
    // The swings taught it: far below its maximum, a skill rises nearly every time.
    assert(me.skillValue(162)[0] > unarmedBefore && 162 in db.skillRows.get(7, null), "unarmed skill gained and saved");
    assert(opcodesOf(after).canFind(Opcode.SMSG_LOG_XPGAIN));
    assert(me.values[PLAYER_XP] == 50, "a level 1 creature is worth 50 to level 1");
    assert(victim.loot !is null && victim.lootRecipient == me.guid);
    // Its killer sees it lootable and not tapped; Varian, tapped and not lootable.
    const flags = victim.values.get!UNIT_DYNAMIC_FLAGS;
    assert(victim.fieldFor(7 | 0UL, 0, UNIT_DYNAMIC_FLAGS, flags) == Creature.dynLootable);
    assert(victim.fieldFor(varian.session.character.guid, 0, UNIT_DYNAMIC_FLAGS, flags) == Creature.dynTapped);

    // Varian, beside the corpse, may not loot it.
    varian.write(Opcode.MSG_MOVE_HEARTBEAT, moveTo(Position(-8950, -131.5f, 83.5f)));
    varian.read();
    varian.write(Opcode.CMSG_LOOT, ClientGuid(victim.guid));
    assert(opcodesOf(varian.read()) == [Opcode.SMSG_LOOT_RELEASE_RESPONSE]);

    // Anduin opens it: 10 copper and the jerky.
    anduin.write(Opcode.CMSG_LOOT, ClientGuid(victim.guid));
    auto window = anduin.read();
    assert(opcodesOf(window).canFind(Opcode.SMSG_LOOT_RESPONSE));
    assert(me.values.get!UNIT_FIELD_FLAGS & UnitFlags.looting);
    anduin.write(Opcode.CMSG_LOOT_MONEY, null);
    assert(me.money == money + Copper(10));
    anduin.write(Opcode.CMSG_AUTOSTORE_LOOT_ITEM, ClientLootSlot(0));
    const took = opcodesOf(anduin.read());
    assert(took.canFind(Opcode.SMSG_ITEM_PUSH_RESULT) && took.canFind(Opcode.SMSG_LOOT_REMOVED));
    assert(took.canFind(Opcode.SMSG_LOOT_RELEASE_RESPONSE), "nothing left: the window closes");
    assert(victim.loot is null && victim.fieldFor(me.guid, 0, UNIT_DYNAMIC_FLAGS, victim.values.get!UNIT_DYNAMIC_FLAGS) == 0);
    assert(!(me.values.get!UNIT_FIELD_FLAGS & UnitFlags.looting));
    assert(victim.corpseTimer <= 2 * 60 * 1000, "looted: it goes within two minutes");
}

// A spent coin share and item stay spent when the corpse's region changes owners.
unittest
{
    import dmangos.cluster.regions : CellRect, Region, RegionState;
    import dmangos.world.core.grid : cellCoordinate;
    import dmangos.world.character.loot : lootRow;

    auto db = newDatabase();
    auto first = newCreationContext(db), second = newCreationContext(db);
    auto relay = new TestPlayerRelay(first, second);
    second.next.item = 10_000;
    auto now = MonoTime.currTime;
    first.clock = second.clock = () => now;
    const point = Position(-8949.95f, -132.49f, 83.53f, 1.97f);
    auto client = loggedIn(first, db, 7, "Anduin", point);
    auto victim = lootableInnkeeper(first);
    first.data.loot.creature.add(99, lootRow(itemSword, 100, 0, 1, 1, 0));
    foreach (node; [first, second])
        node.data.creatureTemplates.edit(creatureInnkeeper).skinningLootId = 123;
    killIt(client, victim, now);
    client.read();
    const corpse = ClientGuid(victim.guid);
    client.write(Opcode.CMSG_LOOT, corpse);
    assert(opcodesOf(client.read()).canFind(Opcode.SMSG_LOOT_RESPONSE));
    client.write(Opcode.CMSG_LOOT_MONEY, null);
    client.write(Opcode.CMSG_AUTOSTORE_LOOT_ITEM, ClientLootSlot(0));
    assert(opcodesOf(client.read()).canFind(Opcode.SMSG_ITEM_PUSH_RESULT));
    assert(victim.loot.gold == 0 && victim.loot.items[0].itemId == itemJerky && !victim.loot.items[0].allowed.length);
    victim.corpseTimer = 12_000;
    const respawn = victim.respawnAt;

    const x = cellCoordinate(victim.spawn.x), y = cellCoordinate(victim.spawn.y);
    Region region = Region(1, 0, CellRect(x, y, x + 1, y + 1), 1, 1, RegionState.revoking, 2);
    ubyte[][uint] leaving, unused;
    first.recovery.regionsChanged(null, [region], null, leaving);
    assert(first.map(0).isReplica(victim.guid) && opcodesOf(client.read()).canFind(Opcode.SMSG_LOOT_RELEASE_RESPONSE));
    now += 2.seconds;
    region.owner = 2;
    region.state = RegionState.granted;
    region.next = 0;
    second.recovery.regionsChanged([region], null, [region.id: cast(const(ubyte)[]) leaving[region.id]], unused);
    auto restored = cast(Creature) second.map(0).findObject(victim.guid);
    assert(restored !is null && !restored.alive && restored.loot.canLoot(7));
    assert(restored.corpseTimer >= 9950 && restored.corpseTimer <= 10050 && restored.respawnAt == respawn);
    assert(restored.loot.gold == 0 && restored.loot.items[0].allowed.length == 0);

    // The memory database's load fixture is separate from its write log.
    foreach (guid, ref item; db.itemRows)
        if (db.itemOwners[guid] == 7)
            db.loadable[7].items ~= item;
    client.write(Opcode.CMSG_LOOT, corpse);
    assert(relay.remote !is null);
    relay.remote.update(50.msecs);
    assert(opcodesOf(client.read()).canFind(Opcode.SMSG_LOOT_RESPONSE));
    client.write(Opcode.CMSG_LOOT_MONEY, null);
    assert(!opcodesOf(client.read()).canFind(Opcode.SMSG_LOOT_MONEY_NOTIFY));
    client.write(Opcode.CMSG_AUTOSTORE_LOOT_ITEM, ClientLootSlot(1));
    assert(opcodesOf(client.read()).canFind(Opcode.SMSG_ITEM_PUSH_RESULT));
    assert(restored.loot is null && restored.skinnable);
    assert(relay.remote.character.inventory.count(itemJerky) == 1 && relay.remote.character.inventory.count(itemSword) == 1);
}

/// A group: the experience shared by level, with the bonus for its size only from three on; round robin's turn.
unittest
{
    import dmangos.world.core.context : WorldContext;
    import dmangos.world.social.group : LootMethod;
    import dmangos.world.character.loot : LootRule;
    import dmangos.world.session.packets : ClientGroupName;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
    auto jaina = loggedIn(context, db, 8, "Jaina", Position(-8940, -132, 83.5f));
    anduin.read();
    jaina.read();
    anduin.write(Opcode.CMSG_GROUP_INVITE, ClientGroupName("jaina"));
    jaina.write(Opcode.CMSG_GROUP_ACCEPT, null);
    auto group = context.groups.of(7);
    assert(group !is null);
    group.lootMethod = LootMethod.roundRobin;
    anduin.read();
    jaina.read();
    auto victim = lootableInnkeeper(context);

    killIt(anduin, victim, now);
    // Two of level 1: 50 * 1/2 each.
    assert(anduin.session.character.values[PLAYER_XP] == 25 && jaina.session.character.values[PLAYER_XP] == 25);
    auto loot = victim.loot;
    assert(loot !is null && loot.rule == LootRule.roundRobin && loot.owners.length == 2);
    // The current looter alone may loot; the turn moves on to the other.
    import dmangos.world.character.loot : LootSlotType;

    const first = loot.currentLooter, other = first == 7 ? 8UL : 7UL;
    assert(loot.items[0].slotTypeFor(first, loot) == LootSlotType.normal);
    assert(loot.items[0].slotTypeFor(other, loot) == LootSlotType.none, "not its turn");
    assert(loot.canLoot(other), "the money is everyone's");
    assert(group.nextLooter == other);
}

/// An item with loot (a clam) opened: its loot shown as a pickpocket's; emptied, the item is gone.
unittest
{
    import dmangos.bytes : ByteWriter;
    import dmangos.world.character.inventory : Item;
    import dmangos.world.character.loot : lootRow;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes;
    import dmangos.world.character.player : Player;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    context.worldData.loot.item.add(itemJerky, lootRow(itemSword, 100, 0, 1, 1, 0)); // the "clam" holds a sword
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    auto me = cast(Player) anduin.session.character;
    anduin.session.inWorld.storeLoot(itemJerky, 1, 0, false);
    anduin.read();
    Item clam;
    foreach (item; me.inventory.all())
        if (item.entry == itemJerky)
            clam = item;
    ByteWriter open;
    open.put(clam.bagSlot);
    open.put(clam.slot);
    anduin.write(Opcode.CMSG_OPEN_ITEM, open.data);
    auto got = anduin.read();
    assert(got.length && got[$ - 1].opcode == Opcode.SMSG_LOOT_RESPONSE && got[$ - 1].body_[8] == 2, "a pickpocket's window");
    ByteWriter take;
    take.put(ubyte(0));
    anduin.write(Opcode.CMSG_AUTOSTORE_LOOT_ITEM, take.data);
    assert(me.inventory.count(itemSword) == 1 && me.inventory.count(itemJerky) == 0, "the sword, and no clam");
}

/**
 * A group member another node simulates (its replica here, near the kill) gets its share: the kill
 * is shared by the two, and that member's half goes to its node as a `KillShare`.
 */
unittest
{
    import std.algorithm.searching : canFind;
    import dmangos.cluster.protocol : KillShare;
    import dmangos.world.core.grid : cellKeyAt;
    import dmangos.world.session.packets : ClientGroupName;
    import dmangos.world.character.player : Player;
    import dmangos.world.cluster.replication : encodePlayerState;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    ushort sentTo;
    KillShare[] shares;
    context.cluster.killShareElsewhere = (ushort node, const ref KillShare share) { sentTo = node; shares ~= share; };
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
    auto varian = loggedIn(context, db, 9, "Varian", Position(-8945, -132, 83.5f));
    anduin.write(Opcode.CMSG_GROUP_INVITE, ClientGroupName("varian"));
    varian.write(Opcode.CMSG_GROUP_ACCEPT, null);
    assert(context.groups.of(9) !is null);
    // Varian goes to node 2 (leaves this node's world); its replica stays near.
    auto map = context.map(0);
    const state = encodePlayerState(cast(Player) varian.session.character, 0);
    context.leaveWorldForMigration(varian.session.inWorld, 2);
    map.replicaCreated(owner: 2, cell: cellKeyAt(-8945, -132), guid: 9, state);
    assert(context.onlinePlayer(9) is null && map.findObject(9) !is null);
    anduin.read();

    auto victim = lootableInnkeeper(context);
    killIt(anduin, victim, now);
    const me = anduin.session.character;
    assert(shares.length == 1 && sentTo == 2, "Varian's share, to its node");
    const share = shares[0];
    assert(share.target == 9 && share.victim == victim.guid && share.entry == creatureInnkeeper);
    assert(share.xp > 0 && share.xp == me.values[PLAYER_XP], "halves of a level 1 creature, alike");
    assert(share.reputationRate == 1, "all of the reputation to each");
}

// Both clients vote on the corpse's node, but only the winner's inventory is changed.
unittest
{
    import dmangos.cluster.protocol : GroupLootRoll;
    import dmangos.world.character : Character;
    import dmangos.world.character.store : GroupRecord, GroupMemberRecord;
    import dmangos.world.core.grid : cellKeyAt;
    import dmangos.world.social.group : LootMethod;
    import dmangos.world.character.loot : RollVote;
    import dmangos.world.cluster.replication : encodePlayerState;

    foreach (scenario; 0 .. 7)
    {
        const moving = scenario >= 5;
        bool loseDelivery = scenario == 6;
        const conditioned = scenario == 3 || scenario == 4;
        const method = scenario == 0 || conditioned || moving ? LootMethod.groupLoot : LootMethod.needBeforeGreed;
        const remoteCanUse = scenario != 2;
        const remoteMeetsCondition = scenario != 3;
        const remoteWins = scenario == 0 || scenario == 4 || moving;
        auto db = newDatabase();
        GroupRecord party;
        party.id = 1;
        party.leader = 7;
        party.leaderName = "Anduin";
        party.lootMethod = method;
        party.lootThreshold = 2;
        party.members = [GroupMemberRecord(7, "Anduin"), GroupMemberRecord(8, "Jaina")];
        db.groups[party.id] = party;
        auto corpseNode = newCreationContext(db), otherNode = newCreationContext(db);
        corpseNode.nodeId = moving ? 3 : 1;
        otherNode.nodeId = 2;
        otherNode.cluster.ownsCell = (uint, ulong) => false;
        auto now = MonoTime.currTime;
        corpseNode.clock = otherNode.clock = () => now;
        WorldContext successor;
        TestPlayerRelay relay;
        if (moving)
        {
            successor = newCreationContext(db);
            successor.cluster.ownsCell = (uint, ulong) => false;
            successor.clock = () => now;
            relay = new TestPlayerRelay(otherNode, successor);
        }
        WorldContext currentMember = otherNode;
        auto anduin = loggedIn(corpseNode, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f),
            characterLevel: conditioned ? 10 : 1);
        auto jaina = loggedIn(otherNode, db, 8, "Jaina", Position(-8945, -132, 83.5f),
            characterLevel: conditioned && remoteMeetsCondition ? 10 : 1);
        const remote = jaina.session.character;
        const p = remote.position;
        const cell = cellKeyAt(p.x, p.y);
        corpseNode.map(0).replicaCreated(otherNode.nodeId, cell, remote.guid, encodePlayerState(remote, 0));
        assert(corpseNode.onlinePlayer(remote.guid) is null && otherNode.onlinePlayer(7) is null);

        GroupLootRoll award;
        corpseNode.cluster.sendRemoteGroupLoot = (ushort node, const ref GroupLootRoll message) {
            assert(node == currentMember.nodeId);
            if (message.action == GroupLootRoll.Action.award)
            {
                award = message;
                if (loseDelivery)
                {
                    loseDelivery = false;
                    return true;
                }
            }
            currentMember.groupRelay.groupLootRollArrived(corpseNode.nodeId, message);
            return true;
        };
        otherNode.cluster.sendRemoteGroupLoot = (ushort node, const ref GroupLootRoll message) {
            assert(node == corpseNode.nodeId);
            corpseNode.groupRelay.groupLootRollArrived(otherNode.nodeId, message);
            return true;
        };
        if (moving)
            successor.cluster.sendRemoteGroupLoot = (ushort node, const ref GroupLootRoll message) {
                assert(node == corpseNode.nodeId);
                corpseNode.groupRelay.groupLootRollArrived(successor.nodeId, message);
                return true;
            };
        corpseNode.cluster.deliverRemote = (ushort node, ulong guid, ushort opcode, const(ubyte)[] body_) {
            assert(node == currentMember.nodeId);
            if (auto player = currentMember.onlinePlayer(guid))
                player.deliver(cast(Opcode) opcode, body_);
        };

        corpseNode.data.items.edit(itemJerky).details.quality = 2;
        if (!remoteCanUse)
            otherNode.data.items.edit(itemJerky).requiredLevel = 10;
        auto victim = lootableInnkeeper(corpseNode, conditioned ? 50 : 0); // fixture condition: level 10+
        killIt(anduin, victim, now);
        auto loot = victim.loot;
        assert(loot.remoteMembers[8] == otherNode.nodeId && loot.itemInSlot(0).blocked);
        anduin.write(Opcode.CMSG_LOOT, ClientGuid(victim.guid));
        assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_LOOT_START_ROLL));
        assert(opcodesOf(jaina.read()).canFind(Opcode.SMSG_LOOT_START_ROLL) == (remoteCanUse && remoteMeetsCondition),
            "the remote node checks the loot condition and Need Before Greed usability");

        void moveMember()
        {
            otherNode.cluster.regionOwnerAround = (uint, Position, float) => successor.nodeId;
            now += 2.seconds;
            jaina.session.update(2000.msecs);
            assert(relay.remote !is null && jaina.session.inWorld is null);
            relay.remote.update(50.msecs);
            currentMember = successor;
            corpseNode.map(0).replicaCreated(successor.nodeId, cell, remote.guid,
                encodePlayerState(relay.remote.character, 0));
            assert(!opcodesOf(jaina.read()).canFind(Opcode.SMSG_LOOT_START_ROLL), "the original prompt stays open");
        }
        if (scenario == 5)
            moveMember();
        auto roller = currentMember is successor ? relay.remote : jaina.session;
        jaina.write(Opcode.CMSG_LOOT_ROLL, ClientLootRoll(victim.guid, 0, remoteWins ? RollVote.need : RollVote.greed));
        jaina.write(Opcode.CMSG_LOOT_ROLL, ClientLootRoll(victim.guid, 0, RollVote.need));
        assert(loot.rolls.length == 1 && anduin.session.character.inventory.count(itemJerky) == 0
            && roller.character.inventory.count(itemJerky) == 0, "no award before both players vote");

        anduin.write(Opcode.CMSG_LOOT_ROLL, ClientLootRoll(victim.guid, 0, remoteWins ? RollVote.greed : RollVote.need));
        assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_LOOT_ROLL_WON));
        assert(opcodesOf(jaina.read()).canFind(Opcode.SMSG_LOOT_ROLL_WON) == remoteMeetsCondition);
        if (scenario == 6)
        {
            assert(loot.itemInSlot(0).remoteAward == award.roll && !roller.character.inventory.count(itemJerky));
            moveMember();
            roller = relay.remote;
            loot.update();
        }
        assert(loot.rolls.length == 0 && loot.itemInSlot(0).allowed.length == 0);
        assert(anduin.session.character.inventory.count(itemJerky) == (remoteWins ? 0 : 1));
        assert(roller.character.inventory.count(itemJerky) == (remoteWins ? 1 : 0));

        if (remoteWins)
        {
            assert(award.player == 8);
            currentMember.groupRelay.groupLootRollArrived(corpseNode.nodeId, award);
            assert(roller.character.inventory.count(itemJerky) == 1, "a repeated award cannot grant a second item");
        }
        else
            assert(!award.roll, "a local win never issues a remote award");
        size_t saved;
        foreach (guid, ref row; db.itemRows)
            if (row.entry == itemJerky)
            {
                ++saved;
                assert(db.itemOwners[guid] == (remoteWins ? 8 : 7));
            }
        assert(saved == 1, "exactly one item is saved, for the winner");
    }
}

// The corpse can move before a remote vote, or while the original vote is on its way to the old owner.
unittest
{
    import dmangos.cluster.protocol : GroupLootRoll;
    import dmangos.cluster.regions : CellRect, Region, RegionState;
    import dmangos.world.character : Character;
    import dmangos.world.character.store : GroupRecord, GroupMemberRecord;
    import dmangos.world.core.grid : cellCoordinate, cellKeyAt;
    import dmangos.world.social.group : LootMethod;
    import dmangos.world.character.loot : RollVote;
    import dmangos.world.cluster.replication : encodePlayerState, encodeState;

    enum Case { voteAfterMove, delayedVote, lostConfirmation }
    foreach (scenario; [Case.voteAfterMove, Case.delayedVote, Case.lostConfirmation])
    {
        const inFlight = scenario == Case.delayedVote, lostConfirmation = scenario == Case.lostConfirmation;
        auto db = newDatabase();
        GroupRecord party = {id: 1, leader: 7, leaderName: "Anduin", lootMethod: LootMethod.groupLoot,
            lootThreshold: 2, members: [GroupMemberRecord(7, "Anduin"), GroupMemberRecord(8, "Jaina")]};
        db.groups[party.id] = party;
        auto first = newCreationContext(db), member = newCreationContext(db), successor = newCreationContext(db);
        first.nodeId = 1;
        member.nodeId = 2;
        successor.nodeId = 3;
        member.cluster.ownsCell = (uint, ulong) => false;
        auto now = MonoTime.currTime;
        first.clock = member.clock = successor.clock = () => now;
        const point = Position(-8949.95f, -132.49f, 83.53f, 1.97f);
        auto anduin = loggedIn(first, db, 7, "Anduin", point);
        auto jaina = loggedIn(member, db, 8, "Jaina", point);
        const playerCell = cellKeyAt(point.x, point.y);
        first.map(0).replicaCreated(member.nodeId, playerCell, 8, encodePlayerState(jaina.session.character, 0));
        first.data.items.edit(itemJerky).details.quality = 2;
        auto victim = lootableInnkeeper(first);
        GroupLootRoll pending, awarded;
        first.cluster.sendRemoteGroupLoot = (ushort peer, const ref GroupLootRoll message) {
            assert(peer == member.nodeId);
            if (message.action == GroupLootRoll.Action.award)
            {
                assert(lostConfirmation);
                awarded = message;
            }
            else
                assert(message.action == GroupLootRoll.Action.offer);
            member.groupRelay.groupLootRollArrived(first.nodeId, message);
            return true;
        };
        successor.cluster.sendRemoteGroupLoot = (ushort peer, const ref GroupLootRoll message) {
            assert(peer == member.nodeId && message.action == GroupLootRoll.Action.award);
            awarded = message;
            member.groupRelay.groupLootRollArrived(successor.nodeId, message);
            return true;
        };
        member.cluster.sendRemoteGroupLoot = (ushort peer, const ref GroupLootRoll message) {
            if (peer == first.nodeId)
            {
                if (lostConfirmation)
                {
                    if (message.action == GroupLootRoll.Action.vote)
                        first.groupRelay.groupLootRollArrived(member.nodeId, message);
                    else
                        assert(message.action == GroupLootRoll.Action.result && message.stored);
                    // The original confirmation is dropped after the award was saved.
                }
                else
                {
                    assert(inFlight && message.action == GroupLootRoll.Action.vote);
                    pending = message;
                }
            }
            else
            {
                assert(peer == successor.nodeId);
                successor.groupRelay.groupLootRollArrived(member.nodeId, message);
            }
            return true;
        };
        first.cluster.deliverRemote = successor.cluster.deliverRemote = (ushort peer, ulong guid, ushort opcode, const(ubyte)[] body_) {
            if (auto session = member.onlinePlayer(guid))
                session.deliver(cast(Opcode) opcode, body_);
        };
        killIt(anduin, victim, now);
        anduin.write(Opcode.CMSG_LOOT, ClientGuid(victim.guid));
        assert(opcodesOf(jaina.read()).canFind(Opcode.SMSG_LOOT_START_ROLL));
        anduin.write(Opcode.CMSG_LOOT_ROLL, ClientLootRoll(victim.guid, 0, RollVote.greed));
        if (inFlight)
        {
            jaina.write(Opcode.CMSG_LOOT_ROLL, ClientLootRoll(victim.guid, 0, RollVote.need));
            assert(pending.roll && !awarded.roll);
        }
        else if (lostConfirmation)
        {
            jaina.write(Opcode.CMSG_LOOT_ROLL, ClientLootRoll(victim.guid, 0, RollVote.need));
            assert(awarded.roll && victim.loot.itemInSlot(0).remoteAward == awarded.roll);
            assert(jaina.session.character.inventory.count(itemJerky) == 1);
            assert(opcodesOf(jaina.read()).canFind(Opcode.SMSG_LOOT_ROLL_WON));
        }

        const x = cellCoordinate(victim.spawn.x), y = cellCoordinate(victim.spawn.y);
        Region region = Region(1, 0, CellRect(x, y, x + 1, y + 1), 1, 1, RegionState.revoking, 3);
        ubyte[][uint] leaving, unused;
        first.recovery.regionsChanged(null, [region], null, leaving);
        if (inFlight)
            first.groupRelay.groupLootRollArrived(member.nodeId, pending);
        region.owner = successor.nodeId;
        region.state = RegionState.granted;
        region.next = 0;
        successor.recovery.regionsChanged([region], null, [region.id: cast(const(ubyte)[]) leaving[region.id]], unused);
        auto copy = successor.map(0).creatureAt(victim.guid);
        assert(copy !is null && copy.loot !is null && copy.loot.rolls.length == (lostConfirmation ? 0 : 1));
        auto loot = copy.loot;
        member.map(0).replicaCreated(successor.nodeId, cellKeyAt(copy.position.x, copy.position.y), copy.guid,
            encodeState(copy, 0));
        jaina.read();
        if (lostConfirmation)
            loot.update();
        else if (inFlight)
        {
            now += 2.seconds;
            jaina.session.update(2000.msecs);
        }
        else
            jaina.write(Opcode.CMSG_LOOT_ROLL, ClientLootRoll(copy.guid, 0, RollVote.need));
        const packets = opcodesOf(jaina.read());
        assert(packets.canFind(Opcode.SMSG_LOOT_ROLL_WON) == !lostConfirmation
            && !packets.canFind(Opcode.SMSG_LOOT_START_ROLL));
        assert(awarded.roll && awarded.player == 8 && loot.itemInSlot(0).allowed.length == 0);
        member.groupRelay.groupLootRollArrived(successor.nodeId, awarded);
        assert(jaina.session.character.inventory.count(itemJerky) == 1 && anduin.session.character.inventory.count(itemJerky) == 0);
    }
}

// Quest loot survives the player's handoff, with one claim for a shared slot or for each multi-drop recipient.
unittest
{
    import dmangos.cluster.protocol : QuestLootCheck;
    import dmangos.world.character.store : GroupRecord, GroupMemberRecord;
    import dmangos.world.core.grid : cellKeyAt;
    import dmangos.world.social.group : LootMethod;
    import dmangos.world.character.loot : itemFlagMultiDrop, lootRow, LootStores;
    import dmangos.world.character.quests : Quest, QuestState, QuestStatus;
    import dmangos.world.cluster.replication : encodePlayerState;

    enum Scenario { sharedTurn, sharedFallback, sharedAlreadyTaken, personal, noQuest, abandoned }
    foreach (scenario; [Scenario.sharedTurn, Scenario.sharedFallback, Scenario.sharedAlreadyTaken,
        Scenario.personal, Scenario.noQuest, Scenario.abandoned])
    {
        const localNeeds = scenario != Scenario.sharedFallback && scenario != Scenario.abandoned;
        auto db = newDatabase();
        GroupRecord party;
        party.id = 1;
        party.leader = 7;
        party.leaderName = "Anduin";
        party.lootMethod = LootMethod.roundRobin;
        party.members = [GroupMemberRecord(7, "Anduin"), GroupMemberRecord(8, "Jaina")];
        db.groups[party.id] = party;
        auto memberNode = newCreationContext(db), corpseNode = newCreationContext(db);
        auto relay = new TestPlayerRelay(memberNode, corpseNode);
        memberNode.cluster.ownsCell = (uint, ulong) => false;
        auto now = MonoTime.currTime;
        corpseNode.clock = memberNode.clock = () => now;
        Quest quest;
        quest.id = 9300;
        quest.reqItemId[0] = itemJerky;
        quest.reqItemCount[0] = 3; // taking one still leaves both players eligible for a different drop
        corpseNode.data.quests.quests[quest.id] = memberNode.data.quests.quests[quest.id] = quest;
        const start = Position(-8949.95f, -132.49f, 83.53f, 1.97f);
        auto anduin = loggedIn(corpseNode, db, 7, "Anduin", start, setup: (ref c) {
            if (localNeeds)
                c.quests = [QuestStatus(quest.id, QuestState.incomplete)];
        });
        auto jaina = loggedIn(memberNode, db, 8, "Jaina", start, setup: (ref c) {
            if (scenario != Scenario.noQuest)
                c.quests = [QuestStatus(quest.id, QuestState.incomplete)];
        });
        auto source = corpseNode.map(0);
        source.replicaCreated(1, cellKeyAt(start.x, start.y), 8, encodePlayerState(jaina.session.character, 0));
        auto wire = new LootReplicaLink;
        wire.viewer = memberNode.map(0);
        source.replicator = wire;
        if (scenario == Scenario.sharedTurn)
            corpseNode.groups.of(7).nextLooter = 8;

        QuestLootCheck request, reply;
        corpseNode.cluster.sendQuestLootCheck = (ushort peer, const ref QuestLootCheck check) {
            assert(peer == 1 && !check.reply);
            request = QuestLootCheck(check.map, check.loot, check.player, check.sequence, false, 0, check.items.dup);
            return true;
        };
        memberNode.cluster.sendQuestLootCheck = (ushort peer, const ref QuestLootCheck check) {
            assert(peer == 2 && check.reply);
            reply = QuestLootCheck(check.map, check.loot, check.player, check.sequence, true, check.eligible);
            return true;
        };
        auto victim = lootableInnkeeper(corpseNode);
        corpseNode.data.loot = LootStores.create();
        corpseNode.data.loot.creature.add(99, lootRow(itemJerky, -100, 0, 1, 1, 0));
        if (scenario == Scenario.personal)
            corpseNode.data.items.edit(itemJerky).flags |= itemFlagMultiDrop;
        if (scenario != Scenario.sharedAlreadyTaken)
            corpseNode.data.creatureTemplates.edit(creatureInnkeeper).minLootGold =
                corpseNode.data.creatureTemplates.edit(creatureInnkeeper).maxLootGold = 0;
        const cell = cellKeyAt(victim.position.x, victim.position.y);
        source.peerInterest(1, [cell], null);
        jaina.read();

        killIt(anduin, victim, now);
        auto loot = victim.loot;
        assert(loot !is null && request.player == 8 && request.items[0] == itemJerky);
        assert(!loot.canLoot(8), "a pending quest check cannot expose a loot slot");
        if (scenario == Scenario.sharedTurn)
            assert(loot.currentLooter == 8 && !loot.canLoot(7), "the remote player's turn is reserved");

        const corpse = ClientGuid(victim.guid);
        if (scenario == Scenario.personal || scenario == Scenario.sharedAlreadyTaken)
        {
            anduin.write(Opcode.CMSG_LOOT, corpse);
            anduin.write(Opcode.CMSG_AUTOSTORE_LOOT_ITEM, ClientLootSlot(0));
            assert(anduin.session.character.inventory.count(itemJerky) == 1);
        }
        memberNode.groupRelay.questLootCheckArrived(2, request);
        assert(reply.eligible == (scenario == Scenario.noQuest ? 0 : 1));
        corpseNode.groupRelay.questLootCheckArrived(3, reply);
        assert(!loot.canLoot(8), "only the checked player's node can confirm eligibility");
        corpseNode.groupRelay.questLootCheckArrived(1, reply);
        const remoteCanOpen = scenario != Scenario.noQuest && scenario != Scenario.sharedAlreadyTaken;
        assert(loot.canLoot(8) == remoteCanOpen);
        jaina.read();
        assert(((jaina.view.fields[victim.guid].get(UNIT_DYNAMIC_FLAGS, 0) & Creature.dynLootable) != 0)
            == remoteCanOpen, "the replica shows the quest loot cursor to eligible players");

        jaina.write(Opcode.CMSG_LOOT, corpse);
        assert(relay.remote !is null && jaina.session.inWorld is null);
        relay.remote.update(50.msecs);
        assert((bodyOf(jaina.read(), Opcode.SMSG_LOOT_RESPONSE).length != 0) == remoteCanOpen);
        if (scenario == Scenario.abandoned)
            jaina.write(Opcode.CMSG_QUESTLOG_REMOVE_QUEST, [ubyte(0)]);
        jaina.write(Opcode.CMSG_AUTOSTORE_LOOT_ITEM, ClientLootSlot(0));
        const expectedRemote = remoteCanOpen && scenario != Scenario.abandoned ? 1 : 0;
        assert(relay.remote.character.inventory.count(itemJerky) == expectedRemote);
        corpseNode.groupRelay.questLootCheckArrived(1, reply);
        jaina.write(Opcode.CMSG_LOOT, corpse);
        jaina.write(Opcode.CMSG_AUTOSTORE_LOOT_ITEM, ClientLootSlot(0));
        assert(relay.remote.character.inventory.count(itemJerky) == expectedRemote);

        size_t[uint] saved;
        foreach (guid, ref row; db.itemRows)
            if (row.entry == itemJerky)
                saved[db.itemOwners[guid]] += row.count;
        assert(saved.get(7, 0) == ((scenario == Scenario.personal || scenario == Scenario.sharedAlreadyTaken) ? 1 : 0));
        assert(saved.get(8, 0) == expectedRemote);
    }
}

// A remote master award nobody answers is refused under its token after a while: the slot can be assigned
// again, and the original award arriving late stores nothing.
unittest
{
    import dmangos.cluster.protocol : GroupLootRoll;
    import dmangos.world.character.store : GroupRecord, GroupMemberRecord;
    import dmangos.world.core.grid : cellKeyAt;
    import dmangos.world.social.group : LootMethod;
    import dmangos.world.character.loot : LootSlotType, lootAwardKey, remoteAwardSeconds;
    import dmangos.world.cluster.replication : encodePlayerState;

    auto db = newDatabase();
    GroupRecord party;
    party.id = 1;
    party.leader = party.looter = 7;
    party.leaderName = "Anduin";
    party.lootMethod = LootMethod.masterLoot;
    party.lootThreshold = 2;
    party.members = [GroupMemberRecord(7, "Anduin"), GroupMemberRecord(8, "Jaina")];
    db.groups[party.id] = party;
    auto corpseNode = newCreationContext(db), otherNode = newCreationContext(db);
    corpseNode.nodeId = 1;
    otherNode.nodeId = 2;
    otherNode.cluster.ownsCell = (uint, ulong) => false;
    auto now = MonoTime.currTime;
    corpseNode.clock = otherNode.clock = () => now;
    auto anduin = loggedIn(corpseNode, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
    const nearCorpse = Position(-8945, -132, 83.5f);
    auto jaina = loggedIn(otherNode, db, 8, "Jaina", nearCorpse);
    corpseNode.map(0).replicaCreated(2, cellKeyAt(nearCorpse.x, nearCorpse.y), 8,
        encodePlayerState(jaina.session.character, 0));

    GroupLootRoll[] awards, results;
    corpseNode.cluster.sendRemoteGroupLoot = (ushort node, const ref GroupLootRoll message) {
        awards ~= message;
        return true;
    };
    otherNode.cluster.sendRemoteGroupLoot = (ushort node, const ref GroupLootRoll message) {
        results ~= message;
        return true;
    };
    corpseNode.data.items.edit(itemJerky).details.quality = 2;
    auto victim = lootableInnkeeper(corpseNode);
    killIt(anduin, victim, now);
    auto loot = victim.loot;
    auto item = loot.itemInSlot(0);
    anduin.write(Opcode.CMSG_LOOT, ClientGuid(victim.guid));
    anduin.read();
    const assignment = ClientLootMasterGive(victim.guid, 0, 8);
    anduin.write(Opcode.CMSG_LOOT_MASTER_GIVE, assignment);
    assert(awards.length == 1 && item.remoteAward == awards[0].roll);

    loot.update(); // the award is resent, and its deadline starts
    assert(awards.length == 2 && item.remoteAward && item.blocked);
    now += (remoteAwardSeconds - 1).seconds;
    loot.update();
    assert(item.remoteAward, "still waiting before the deadline");
    now += 2.seconds;
    loot.update();
    assert(!item.remoteAward && !item.blocked && item.slotTypeFor(7, loot) == LootSlotType.master,
        "an unanswered award unlocks the slot for the master");
    const expiredKey = lootAwardKey(awards[0]);
    const expired = db.loadLootAward(expiredKey);
    assert(expired.recorded && expired.error);

    otherNode.groupRelay.groupLootRollArrived(1, awards[0]);
    assert(!results.length && !jaina.session.character.inventory.count(itemJerky),
        "the expired award stores nothing when it arrives late");

    const sent = awards.length;
    anduin.write(Opcode.CMSG_LOOT_MASTER_GIVE, assignment);
    assert(awards.length == sent + 1 && awards[$ - 1].roll != awards[0].roll);
    otherNode.groupRelay.groupLootRollArrived(1, awards[$ - 1]);
    assert(results.length == 1 && results[0].stored);
    corpseNode.groupRelay.groupLootRollArrived(2, results[0]);
    assert(jaina.session.character.inventory.count(itemJerky) == 1 && item.allowed.length == 0);
}

// The award's expiry and its late delivery race: whichever records the token first decides. The expiry first, the
// recipient's node stores nothing; the recipient's claim first, the expiry reads it stored and the item is theirs.
unittest
{
    import dmangos.cluster.protocol : GroupLootRoll;
    import dmangos.world.character.store : GroupRecord, GroupMemberRecord;
    import dmangos.world.data.database : LootAwardKey, WorldDatabase;
    import dmangos.world.core.grid : cellKeyAt;
    import dmangos.world.social.group : LootMethod;
    import dmangos.world.character.loot : LootSlotType, lootAwardKey, remoteAwardSeconds;
    import dmangos.world.cluster.replication : encodePlayerState;
    import std.typecons : AutoImplement;

    // The loot's node runs while the recipient's node takes the token.
    static abstract class ExpiresDuringClaim : WorldDatabase
    {
        WorldDatabase inner;
        bool expiryFirst;
        void delegate() expire;

        this(WorldDatabase inner) { this.inner = inner; }

        override bool claimLootAward(const ref LootAwardKey key, long now)
        {
            if (expiryFirst)
                expire();
            const claimed = inner.claimLootAward(key, now);
            if (!expiryFirst)
                expire();
            return claimed;
        }
    }

    enum string forward(C, alias method) = "return inner." ~ __traits(identifier, method) ~ "(args);";
    alias Racing = AutoImplement!(ExpiresDuringClaim, forward);
    foreach (expiryFirst; [true, false])
    {
        auto db = newDatabase();
        GroupRecord party;
        party.id = 1;
        party.leader = party.looter = 7;
        party.leaderName = "Anduin";
        party.lootMethod = LootMethod.masterLoot;
        party.lootThreshold = 2;
        party.members = [GroupMemberRecord(7, "Anduin"), GroupMemberRecord(8, "Jaina")];
        db.groups[party.id] = party;
        auto corpseNode = newCreationContext(db), otherNode = newCreationContext(db);
        corpseNode.nodeId = 1;
        otherNode.nodeId = 2;
        otherNode.cluster.ownsCell = (uint, ulong) => false;
        auto now = MonoTime.currTime;
        corpseNode.clock = otherNode.clock = () => now;
        auto anduin = loggedIn(corpseNode, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
        const nearCorpse = Position(-8945, -132, 83.5f);
        auto jaina = loggedIn(otherNode, db, 8, "Jaina", nearCorpse);
        corpseNode.map(0).replicaCreated(2, cellKeyAt(nearCorpse.x, nearCorpse.y), 8,
            encodePlayerState(jaina.session.character, 0));

        GroupLootRoll[] awards, results;
        corpseNode.cluster.sendRemoteGroupLoot = (ushort node, const ref GroupLootRoll message) {
            awards ~= message;
            return true;
        };
        otherNode.cluster.sendRemoteGroupLoot = (ushort node, const ref GroupLootRoll message) {
            results ~= message;
            return true;
        };
        corpseNode.data.items.edit(itemJerky).details.quality = 2;
        auto victim = lootableInnkeeper(corpseNode);
        killIt(anduin, victim, now);
        auto loot = victim.loot;
        auto item = loot.itemInSlot(0);
        anduin.write(Opcode.CMSG_LOOT, ClientGuid(victim.guid));
        anduin.read();
        anduin.write(Opcode.CMSG_LOOT_MASTER_GIVE, ClientLootMasterGive(victim.guid, 0, 8));
        assert(awards.length == 1);
        loot.update(); // the deadline starts
        now += (remoteAwardSeconds + 1).seconds;

        auto racing = new Racing(db);
        racing.expiryFirst = expiryFirst;
        racing.expire = () => loot.update();
        otherNode.database = racing;
        otherNode.groupRelay.groupLootRollArrived(1, awards[0]);
        now += 3.seconds;
        loot.update(); // a claim found by the expiry is no outcome: the loot's node reads the stored row now

        const key = lootAwardKey(awards[0]);
        const recorded = db.loadLootAward(key);
        size_t saved;
        foreach (guid, ref row; db.itemRows)
            if (row.entry == itemJerky && db.itemOwners[guid] == 8)
                saved += row.count;
        assert(!item.remoteAward && results.length == 1 && recorded.decided);
        if (expiryFirst)
        {
            assert(recorded.error && !results[0].stored, "the refusal is recorded first: nothing is stored");
            assert(!jaina.session.character.inventory.count(itemJerky) && !saved);
            assert(item.slotTypeFor(7, loot) == LootSlotType.master, "the master can assign the item again");
        }
        else
        {
            assert(!recorded.error && results[0].stored, "the claim is recorded first: the expiry reads it stored");
            assert(jaina.session.character.inventory.count(itemJerky) == 1 && saved == 1);
            assert(!item.allowed.length, "the item is delivered, not assignable again");
        }
    }
}

// The recipient's worker claims the award and dies before the item's write: the claim alone is no outcome. The
// loot's node keeps the award and sends it again; the recipient, back from its last save, stores it under its own
// claim, exactly once.
unittest
{
    import dmangos.cluster.protocol : GroupLootRoll;
    import dmangos.world.character.store : GroupRecord, GroupMemberRecord;
    import dmangos.world.data.database : LootAwardKey, WorldDatabase;
    import dmangos.world.core.grid : cellKeyAt;
    import dmangos.world.social.group : LootMethod;
    import dmangos.world.character.inventory : ItemChange;
    import dmangos.world.character.loot : lootAwardKey, remoteAwardSeconds;
    import dmangos.world.cluster.replication : encodePlayerState;
    import std.typecons : AutoImplement;

    // The worker dies with the item's write still queued: it never reaches the database.
    static abstract class LosesTheStore : WorldDatabase
    {
        WorldDatabase inner;

        this(WorldDatabase inner) { this.inner = inner; }

        override void saveLootAward(const ref LootAwardKey key, ubyte error, long now, uint money, uint playerBytes2,
            const(ItemChange)[] changes)
        {
            if (error)
                inner.saveLootAward(key, error, now, money, playerBytes2, changes);
        }
    }

    enum string forward(C, alias method) = "return inner." ~ __traits(identifier, method) ~ "(args);";
    alias Crashing = AutoImplement!(LosesTheStore, forward);
    auto db = newDatabase();
    GroupRecord party;
    party.id = 1;
    party.leader = party.looter = 7;
    party.leaderName = "Anduin";
    party.lootMethod = LootMethod.masterLoot;
    party.lootThreshold = 2;
    party.members = [GroupMemberRecord(7, "Anduin"), GroupMemberRecord(8, "Jaina")];
    db.groups[party.id] = party;
    auto corpseNode = newCreationContext(db), otherNode = newCreationContext(db);
    corpseNode.nodeId = 1;
    otherNode.nodeId = 2;
    otherNode.cluster.ownsCell = (uint, ulong) => false;
    auto now = MonoTime.currTime;
    corpseNode.clock = otherNode.clock = () => now;
    auto anduin = loggedIn(corpseNode, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
    const nearCorpse = Position(-8945, -132, 83.5f);
    auto jaina = loggedIn(otherNode, db, 8, "Jaina", nearCorpse);
    corpseNode.map(0).replicaCreated(2, cellKeyAt(nearCorpse.x, nearCorpse.y), 8,
        encodePlayerState(jaina.session.character, 0));

    GroupLootRoll[] awards;
    corpseNode.cluster.sendRemoteGroupLoot = (ushort node, const ref GroupLootRoll message) {
        awards ~= message;
        return true;
    };
    otherNode.cluster.sendRemoteGroupLoot = (ushort node, const ref GroupLootRoll message) => true;
    corpseNode.data.items.edit(itemJerky).details.quality = 2;
    auto victim = lootableInnkeeper(corpseNode);
    killIt(anduin, victim, now);
    auto loot = victim.loot;
    auto item = loot.itemInSlot(0);
    anduin.write(Opcode.CMSG_LOOT, ClientGuid(victim.guid));
    anduin.read();
    anduin.write(Opcode.CMSG_LOOT_MASTER_GIVE, ClientLootMasterGive(victim.guid, 0, 8));
    assert(awards.length == 1);

    size_t saved()
    {
        size_t count;
        foreach (guid, ref row; db.itemRows)
            if (row.entry == itemJerky && db.itemOwners[guid] == 8)
                count += row.count;
        return count;
    }

    otherNode.database = new Crashing(db);
    otherNode.groupRelay.groupLootRollArrived(1, awards[0]);
    const key = lootAwardKey(awards[0]);
    assert(db.loadLootAward(key).claimed && !saved(), "claimed, and the item's write is lost");

    // The loot's node waits past its deadline: the claim is the recipient's, so the award is neither stored nor
    // expired, and it is sent again.
    loot.update();
    now += (remoteAwardSeconds + 1).seconds;
    loot.update();
    assert(item.remoteAward && db.loadLootAward(key).claimed, "a claim alone does not take the item from the loot");
    const resent = awards[$ - 1];

    // The recipient is back from its last save on a new worker; the award stores the item there, under its claim.
    auto recovered = newCreationContext(db);
    recovered.nodeId = 2;
    recovered.cluster.ownsCell = (uint, ulong) => false;
    recovered.clock = () => now;
    GroupLootRoll[] results;
    recovered.cluster.sendRemoteGroupLoot = (ushort node, const ref GroupLootRoll message) {
        results ~= message;
        return true;
    };
    auto back = loggedIn(recovered, db, 8, "Jaina", nearCorpse);
    assert(!back.session.character.inventory.count(itemJerky));
    recovered.groupRelay.groupLootRollArrived(1, resent);
    assert(results.length == 1 && results[0].stored && db.loadLootAward(key).decided && saved() == 1);
    assert(back.session.character.inventory.count(itemJerky) == 1);
    recovered.groupRelay.groupLootRollArrived(1, resent);
    assert(results.length == 1 && saved() == 1, "a late copy of the award stores nothing more");
    now += 3.seconds;
    loot.update();
    assert(!item.remoteAward && !item.allowed.length, "the loot's node reads the stored row: the item is delivered");
}

// The master sees the remote recipient and can assign a shared slot exactly once.
unittest
{
    import dmangos.bytes : ByteReader;
    import dmangos.cluster.protocol : GroupLootRoll;
    import dmangos.world.character.store : GroupRecord, GroupMemberRecord;
    import dmangos.world.core.defines : inventorySlotBag0, inventorySlotItemStart, inventorySlotItemEnd;
    import dmangos.world.core.grid : cellKeyAt;
    import dmangos.world.social.group : LootMethod;
    import dmangos.world.character.inventory : ItemRecord;
    import dmangos.world.character.loot : LootError, LootSlotType;
    import dmangos.protocol.loot : lootError;
    import dmangos.world.session.packets : ClientDestroyItem;
    import dmangos.world.cluster.replication : encodePlayerState;

    enum Case { success, full, conditioned, belowThreshold }
    foreach (scenario; [Case.success, Case.full, Case.conditioned, Case.belowThreshold])
    {
        auto db = newDatabase();
        GroupRecord party;
        party.id = 1;
        party.leader = party.looter = 7;
        party.leaderName = "Anduin";
        party.lootMethod = LootMethod.masterLoot;
        party.lootThreshold = 2;
        party.members = [GroupMemberRecord(7, "Anduin"), GroupMemberRecord(8, "Jaina")];
        db.groups[party.id] = party;
        auto corpseNode = newCreationContext(db), otherNode = newCreationContext(db);
        corpseNode.nodeId = 1;
        otherNode.nodeId = 2;
        otherNode.cluster.ownsCell = (uint, ulong) => false;
        auto now = MonoTime.currTime;
        corpseNode.clock = otherNode.clock = () => now;
        auto anduin = loggedIn(corpseNode, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f),
            characterLevel: scenario == Case.conditioned ? 10 : 1);
        const nearCorpse = Position(-8945, -132, 83.5f);
        auto jaina = loggedIn(otherNode, db, 8, "Jaina", nearCorpse, setup: (ref character) {
            if (scenario == Case.full)
                foreach (ubyte slot; inventorySlotItemStart .. inventorySlotItemEnd)
                    character.items ~= ItemRecord(0, slot, 100u + slot, itemShirt, 0, 0, 1);
        });
        corpseNode.map(0).replicaCreated(2, cellKeyAt(nearCorpse.x, nearCorpse.y), 8,
            encodePlayerState(jaina.session.character, 0));
        // Online on the same node as the member, but in no group.
        auto varian = loggedIn(otherNode, db, 9, "Varian", nearCorpse);
        corpseNode.map(0).replicaCreated(2, cellKeyAt(nearCorpse.x, nearCorpse.y), 9,
            encodePlayerState(varian.session.character, 0));

        GroupLootRoll[] awards, results;
        corpseNode.cluster.sendRemoteGroupLoot = (ushort node, const ref GroupLootRoll message) {
            assert(node == 2 && message.action == GroupLootRoll.Action.masterAward);
            awards ~= message;
            return true;
        };
        otherNode.cluster.sendRemoteGroupLoot = (ushort node, const ref GroupLootRoll message) {
            assert(node == 1 && message.action == GroupLootRoll.Action.result);
            results ~= message;
            return true;
        };

        if (scenario != Case.belowThreshold)
            corpseNode.data.items.edit(itemJerky).details.quality = 2;
        auto victim = lootableInnkeeper(corpseNode, scenario == Case.conditioned ? 50 : 0);
        killIt(anduin, victim, now);
        auto loot = victim.loot;
        auto item = loot.itemInSlot(0);
        anduin.write(Opcode.CMSG_LOOT, ClientGuid(victim.guid));
        auto roster = ByteReader(bodyOf(anduin.read(), Opcode.SMSG_LOOT_MASTER_LIST));
        assert(roster.read!ubyte == 2 && roster.read!ulong == 7 && roster.read!ulong == 8);
        anduin.write(Opcode.CMSG_LOOT_MASTER_GIVE, ClientLootMasterGive(victim.guid, 0, 9));
        assert(awards.length == 0 && !item.remoteAward, "a non-member cannot receive the item");
        const stray = GroupLootRoll(GroupLootRoll.Action.masterAward, 0, victim.guid, 9, 12_345, 0, itemJerky, 1);
        otherNode.groupRelay.groupLootRollArrived(1, stray);
        assert(results.length == 1 && !results[0].stored && !varian.session.character.inventory.count(itemJerky),
            "the recipient's node refuses a master award for a player in no group");
        results = null;

        const assignment = ClientLootMasterGive(victim.guid, 0, 8);
        anduin.write(Opcode.CMSG_LOOT_MASTER_GIVE, assignment);
        if (scenario == Case.belowThreshold)
        {
            assert(awards.length == 0 && item.slotTypeFor(7, loot) == LootSlotType.normal);
            continue;
        }
        assert(awards.length == 1 && item.blocked && item.remoteMasterTarget == 8);
        anduin.write(Opcode.CMSG_LOOT_MASTER_GIVE, ClientLootMasterGive(victim.guid, 0, 7));
        anduin.write(Opcode.CMSG_LOOT_MASTER_GIVE, assignment);
        assert(awards.length == 1 && anduin.session.character.inventory.count(itemJerky) == 0,
            "the pending slot cannot be assigned again");
        anduin.read();

        otherNode.groupRelay.groupLootRollArrived(1, awards[0]);
        otherNode.groupRelay.groupLootRollArrived(1, awards[0]);
        assert(results.length == 1);
        corpseNode.groupRelay.groupLootRollArrived(3, results[0]);
        assert(item.blocked, "only the recipient's node can confirm the award");
        corpseNode.groupRelay.groupLootRollArrived(2, results[0]);
        assert(!item.remoteAward && !item.blocked);

        if (scenario == Case.full || scenario == Case.conditioned)
        {
            assert(!results[0].stored && jaina.session.character.inventory.count(itemJerky) == 0);
            assert(item.slotTypeFor(7, loot) == LootSlotType.master, "a failed award leaves the item assignable");
            const error = scenario == Case.full ? LootError.masterInvFull : LootError.masterOther;
            assert(bodyOf(anduin.read(), Opcode.SMSG_LOOT_RESPONSE) == lootError(victim.guid, error).body_);
            if (scenario == Case.full)
            {
                jaina.write(Opcode.CMSG_DESTROYITEM, ClientDestroyItem(inventorySlotBag0, inventorySlotItemStart,
                    0, [0, 0, 0]));
                otherNode.groupRelay.groupLootRollArrived(1, awards[0]);
                assert(results.length == 1 && jaina.session.character.inventory.count(itemJerky) == 0,
                    "replaying a rejected award after freeing a slot cannot grant an item");
                anduin.write(Opcode.CMSG_LOOT_MASTER_GIVE, assignment);
                assert(awards.length == 2 && awards[1].roll > awards[0].roll);
                corpseNode.groupRelay.groupLootRollArrived(2, results[0]);
                assert(item.blocked, "a previous rejection cannot unlock a new award");
                otherNode.groupRelay.groupLootRollArrived(1, awards[1]);
                assert(results.length == 2 && results[1].stored);
                corpseNode.groupRelay.groupLootRollArrived(2, results[1]);
            }
            else
                anduin.write(Opcode.CMSG_LOOT_MASTER_GIVE, ClientLootMasterGive(victim.guid, 0, 7));
        }

        anduin.write(Opcode.CMSG_LOOT_MASTER_GIVE, assignment);
        corpseNode.groupRelay.groupLootRollArrived(2, results[$ - 1]);
        assert(awards.length == (scenario == Case.full ? 2 : 1) && item.allowed.length == 0);
        const recipient = scenario == Case.conditioned ? 7 : 8;
        assert(anduin.session.character.inventory.count(itemJerky) == (recipient == 7 ? 1 : 0));
        assert(jaina.session.character.inventory.count(itemJerky) == (recipient == 8 ? 1 : 0));
        assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_LOOT_REMOVED));
        size_t saved;
        foreach (guid, ref row; db.itemRows)
            if (row.entry == itemJerky)
            {
                ++saved;
                assert(db.itemOwners[guid] == recipient);
            }
        assert(saved == 1, "exactly one item is saved, for the chosen eligible recipient");
    }
}

// Master Loot survives the designated master's handoff, even if another member opened the loot first.
unittest
{
    import std.algorithm.sorting : sort;
    import dmangos.bytes : ByteReader, ByteWriter;
    import dmangos.cluster.protocol : GroupLootRoll;
    import dmangos.dbc : buildDbc;
    import dmangos.world.character.store : GroupRecord, GroupMemberRecord;
    import dmangos.world.data.clientdata : lockFormat;
    import dmangos.world.objects.gameobject : GameObjectSpawn, GameObjectTemplate, GameObjectType;
    import dmangos.world.core.grid : cellKeyAt;
    import dmangos.world.social.group : LootMethod;
    import dmangos.world.character.loot : Loot, LootRule, LootSlotType, RollVote, lootRow;
    import dmangos.world.character.player : CharacterData;
    import dmangos.world.character.playercreate : NewSkill, NewSpell;
    import dmangos.world.cluster.replication : encodePlayerState, encodeState;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import dmangos.world.spells.spellhandlers : testSpell;

    enum Scenario { localRecipient, remoteRecipient, outOfRange, chest, masterFailsCondition }
    foreach (scenario; [Scenario.localRecipient, Scenario.remoteRecipient, Scenario.outOfRange,
        Scenario.chest, Scenario.masterFailsCondition])
    {
        auto db = newDatabase();
        GroupRecord party;
        party.id = 1;
        party.leader = 7;
        party.leaderName = "Anduin";
        party.looter = 8;
        party.lootMethod = LootMethod.masterLoot;
        party.lootThreshold = 2;
        party.members = [GroupMemberRecord(7, "Anduin"), GroupMemberRecord(8, "Jaina"),
            GroupMemberRecord(9, "Khadgar")];
        db.groups[party.id] = party;
        auto masterNode = newCreationContext(db), lootNode = newCreationContext(db);
        auto relay = new TestPlayerRelay(masterNode, lootNode);
        masterNode.cluster.ownsCell = (uint, ulong) => false;
        auto now = MonoTime.currTime;
        masterNode.clock = lootNode.clock = () => now;
        const start = Position(-8949.95f, -132.49f, 83.53f, 1.97f);
        Position masterAt = start;
        if (scenario == Scenario.outOfRange)
            masterAt.x += 80;

        enum uint gather = 2366, herbalism = 182, lock = 99;
        if (scenario == Scenario.chest)
        {
            auto lockRow = new uint[lockFormat.length];
            lockRow[0] = lock;
            lockRow[1] = 2; // skill key
            lockRow[9] = 2; // herbalism
            lootNode.client.locks = typeof(lootNode.client.locks).parse(buildDbc(lockFormat, [lockRow]), "Lock.dbc");
            auto spell = testSpell(gather, 33, 26, 0);
            spell.miscValue[0] = 2;
            spell.casting.realPointsPerLevel[0] = 5;
            lootNode.data.spells.spells[gather] = spell;
            masterNode.data.spells.spells[gather] = spell;
        }
        void teachGathering(ref CharacterData c)
        {
            if (scenario == Scenario.chest)
            {
                c.skills = [NewSkill(herbalism, 1, 75)];
                c.spells = [NewSpell(gather, true)];
            }
        }
        auto anduin = loggedIn(lootNode, db, 7, "Anduin", start,
            characterLevel: scenario == Scenario.masterFailsCondition ? 10 : 1, setup: &teachGathering);
        auto jaina = loggedIn(masterNode, db, 8, "Jaina", masterAt, setup: &teachGathering);
        const recipientIsRemote = scenario == Scenario.remoteRecipient;
        auto khadgar = loggedIn(recipientIsRemote ? masterNode : lootNode, db, 9, "Khadgar", start);
        auto source = lootNode.map(0);
        source.replicaCreated(1, cellKeyAt(masterAt.x, masterAt.y), 8, encodePlayerState(jaina.session.character, 0));
        if (recipientIsRemote)
            source.replicaCreated(1, cellKeyAt(start.x, start.y), 9, encodePlayerState(khadgar.session.character, 0));
        auto wire = new LootReplicaLink;
        wire.viewer = masterNode.map(0);
        source.replicator = wire;

        GroupLootRoll award;
        lootNode.cluster.sendRemoteGroupLoot = (ushort peer, const ref GroupLootRoll message) {
            assert(peer == 1 && message.action == GroupLootRoll.Action.masterAward);
            award = message;
            masterNode.groupRelay.groupLootRollArrived(2, message);
            return true;
        };
        masterNode.cluster.sendRemoteGroupLoot = (ushort peer, const ref GroupLootRoll message) {
            assert(peer == 2 && message.action == GroupLootRoll.Action.result);
            lootNode.groupRelay.groupLootRollArrived(1, message);
            return true;
        };
        lootNode.data.items.edit(itemJerky).details.quality = 2;

        Loot loot;
        ulong target;
        ubyte[] openChest;
        if (scenario == Scenario.chest)
        {
            enum uint chestEntry = 9002, spawnId = 90002, lootId = 500;
            GameObjectTemplate template_ = {entry: chestEntry, type: GameObjectType.chest, displayId: 2, name: "Chest"};
            template_.data[0] = lock;
            template_.data[1] = lootId;
            lootNode.data.gameObjectTemplates[chestEntry] = template_;
            lootNode.data.gameObjectSpawns ~= GameObjectSpawn(spawnId, chestEntry, 0, start.x, start.y, start.z);
            lootNode.data.loot.gameObject.add(lootId, lootRow(itemJerky, 100, 0, 1, 1, 0));
            auto chest = lootNode.objectFactory.make(lootNode.data.gameObjectSpawns[$ - 1]);
            source.addObject(chest);
            target = chest.guid;
            wire.viewer.replicaCreated(2, cellKeyAt(start.x, start.y), target, encodeState(chest, 0));
            ByteWriter packet;
            packet.put(gather);
            auto targets = SpellTargets(TargetFlags.gameObject);
            targets.gameObject = target;
            targets.write(packet);
            openChest = packet.data.dup;
            anduin.write(Opcode.CMSG_CAST_SPELL, openChest);
            loot = chest.loot;
        }
        else
        {
            auto victim = lootableInnkeeper(lootNode, scenario == Scenario.masterFailsCondition ? 50 : 0);
            source.peerInterest(1, [cellKeyAt(victim.position.x, victim.position.y)], null);
            killIt(anduin, victim, now);
            target = victim.guid;
            loot = victim.loot;
            jaina.read();
            if (scenario != Scenario.outOfRange)
                assert(jaina.view.fields[target].get(UNIT_DYNAMIC_FLAGS, 0) & Creature.dynLootable,
                    "the master sees the cursor on the corpse replica");
            anduin.write(Opcode.CMSG_LOOT, ClientGuid(target));
        }
        assert(loot !is null);
        auto item = loot.itemInSlot(0);
        const localOpen = anduin.read();
        if (scenario == Scenario.outOfRange)
        {
            assert(loot.rule == LootRule.groupLoot && !loot.canLoot(8));
            assert(bodyOf(localOpen, Opcode.SMSG_LOOT_START_ROLL).length != 0);
            anduin.write(Opcode.CMSG_LOOT_ROLL, ClientLootRoll(target, 0, RollVote.greed));
            khadgar.write(Opcode.CMSG_LOOT_ROLL, ClientLootRoll(target, 0, RollVote.need));
            assert(khadgar.session.character.inventory.count(itemJerky) == 1 && award.roll == 0);
            continue;
        }
        assert(loot.rule == LootRule.masterLoot && loot.masterStartsRemote && loot.canLoot(8));
        assert(item.slotTypeFor(8, loot) == LootSlotType.master && loot.rolls.length == 0);
        assert(bodyOf(localOpen, Opcode.SMSG_LOOT_MASTER_LIST).length == 0);
        anduin.write(Opcode.CMSG_LOOT_MASTER_GIVE, ClientLootMasterGive(target, 0, 7));
        assert(anduin.session.character.inventory.count(itemJerky) == 0);
        if (scenario == Scenario.localRecipient || scenario == Scenario.remoteRecipient)
        {
            anduin.write(Opcode.CMSG_LOOT_MONEY, null);
            assert(!loot.gold && !loot.lootedForEveryone(), "the item waits for the master after the coins are taken");
        }

        if (scenario == Scenario.chest)
            jaina.write(Opcode.CMSG_CAST_SPELL, openChest);
        else
            jaina.write(Opcode.CMSG_LOOT, ClientGuid(target));
        assert(jaina.session.inWorld is null && relay.remote !is null);
        relay.remote.update(50.msecs);
        const packets = jaina.read();
        auto roster = ByteReader(bodyOf(packets, Opcode.SMSG_LOOT_MASTER_LIST));
        ulong[] recipients;
        foreach (_; 0 .. roster.read!ubyte)
            recipients ~= roster.read!ulong;
        recipients.sort();
        assert(recipients == [7UL, 8UL, 9UL], "the recipient list arrives on opening, with no duplicate master");
        const assignment = ClientLootMasterGive(target, 0, 9);
        jaina.write(Opcode.CMSG_LOOT_MASTER_GIVE, assignment);
        if (scenario == Scenario.masterFailsCondition)
        {
            assert(item.slotTypeFor(8, loot) == LootSlotType.none && item.blocked);
            assert(khadgar.session.character.inventory.count(itemJerky) == 0);
            continue;
        }
        jaina.write(Opcode.CMSG_LOOT_MASTER_GIVE, assignment);
        if (recipientIsRemote)
        {
            assert(award.player == 9);
            masterNode.groupRelay.groupLootRollArrived(2, award);
        }
        assert(item.allowed.length == 0);
        assert(anduin.session.character.inventory.count(itemJerky) == 0);
        assert(relay.remote.character.inventory.count(itemJerky) == 0);
        assert(khadgar.session.character.inventory.count(itemJerky) == 1);
        size_t saved;
        foreach (guid, ref row; db.itemRows)
            if (row.entry == itemJerky)
            {
                assert(db.itemOwners[guid] == 9);
                saved += row.count;
            }
        assert(saved == 1);
    }
}

// All the copper is allocated once, including an odd copper and a repeated remote credit.
unittest
{
    import dmangos.cluster.protocol : LootCoinShare;
    import dmangos.world.character.store : GroupRecord, GroupMemberRecord;
    import dmangos.world.core.grid : cellKeyAt;
    import dmangos.world.social.group : LootMethod;
    import dmangos.world.cluster.replication : encodePlayerState;

    enum Delivery { accepted, offline, refused }
    foreach (delivery; [Delivery.accepted, Delivery.offline, Delivery.refused])
    {
        auto db = newDatabase();
        GroupRecord party;
        party.id = 1;
        party.leader = 7;
        party.leaderName = "Anduin";
        party.lootMethod = LootMethod.roundRobin;
        party.lootThreshold = 2;
        party.members = [GroupMemberRecord(7, "Anduin"), GroupMemberRecord(8, "Jaina"),
            GroupMemberRecord(9, "Varian")];
        db.groups[party.id] = party;
        auto corpseNode = newCreationContext(db), memberNode = newCreationContext(db);
        corpseNode.nodeId = 1;
        memberNode.nodeId = 2;
        memberNode.cluster.ownsCell = (uint, ulong) => false;
        auto now = MonoTime.currTime;
        corpseNode.clock = memberNode.clock = () => now;
        auto anduin = loggedIn(corpseNode, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
        auto jaina = loggedIn(memberNode, db, 8, "Jaina", Position(-8945, -132, 83.5f));
        auto varian = loggedIn(memberNode, db, 9, "Varian", Position(-8868, -132, 83.5f));
        foreach (remote; [jaina.session.character, varian.session.character])
        {
            const p = remote.position;
            corpseNode.map(0).replicaCreated(2, cellKeyAt(p.x, p.y), remote.guid, encodePlayerState(remote, 0));
        }

        size_t sent;
        LootCoinShare paid;
        corpseNode.cluster.canSendLootCoins = (ushort node) => node == 2 && delivery != Delivery.offline;
        corpseNode.cluster.sendRemoteLootCoins = (ushort node, const ref LootCoinShare message) {
            assert(node == 2 && message.player == 8 && message.copper == 5);
            ++sent;
            paid = message;
            if (delivery == Delivery.refused)
                return false;
            memberNode.groupRelay.lootCoinShareArrived(1, message);
            memberNode.groupRelay.lootCoinShareArrived(1, message);
            return true;
        };
        auto victim = lootableInnkeeper(corpseNode);
        with (*corpseNode.data.creatureTemplates.edit(creatureInnkeeper))
            minLootGold = maxLootGold = 11;
        const before = anduin.session.character.money, otherBefore = jaina.session.character.money;
        const farBefore = varian.session.character.money;
        killIt(anduin, victim, now);
        assert(victim.loot.remoteMembers.keys == [8UL], "the distant member is outside the loot radius");
        anduin.write(Opcode.CMSG_LOOT, ClientGuid(victim.guid));
        anduin.read();
        jaina.read();
        anduin.write(Opcode.CMSG_LOOT_MONEY, null);
        anduin.write(Opcode.CMSG_LOOT_MONEY, null); // retrying the client request changes nothing
        assert(sent == (delivery == Delivery.offline ? 0 : 1));
        assert(anduin.session.character.money == before + Copper(delivery == Delivery.offline ? 11 : 6));
        assert(jaina.session.character.money == otherBefore + Copper(delivery == Delivery.accepted ? 5 : 0));
        assert(varian.session.character.money == farBefore);
        assert(db.moneySaves[7][0] == anduin.session.character.money.amount);
        if (delivery == Delivery.refused)
        {
            assert(db.pendingLootCoinPlayers() == [8u], "a lost notification keeps the remote share in the database");
            jaina.session.clientGone();
            auto replacement = newCreationContext(db);
            replacement.nodeId = 3;
            replacement.clock = () => now;
            replacement.cluster.sendRemoteLootCoins = (ushort, const ref LootCoinShare) => false;
            jaina = loggedIn(replacement, db, 8, "Jaina", Position(-8945, -132, 83.5f));
            assert(jaina.session.character.money == otherBefore + Copper(5), "the share is paid on entering the world");
            jaina.read();
            now += 1.seconds;
            replacement.update(now);
            assert(jaina.session.character.money == otherBefore + Copper(5));
            assert(!db.pendingLootCoinPlayers().length);
            memberNode = replacement;
        }
        if (delivery != Delivery.offline)
        {
            assert(db.moneySaves[8][0] == jaina.session.character.money.amount);
            auto packets = jaina.read();
            size_t notifications;
            foreach (packet; packets)
                if (packet.opcode == Opcode.SMSG_LOOT_MONEY_NOTIFY)
                {
                    ++notifications;
                    assert(ByteReader(packet.body_).read!uint == 5);
                }
            // A share paid on entering the world was announced with the login packets.
            assert(notifications == (delivery == Delivery.refused ? 0 : 1),
                "a replay neither credits coins nor repeats the notification");
            memberNode.groupRelay.lootCoinShareArrived(1, paid);
            assert(jaina.session.character.money == otherBefore + Copper(5));
        }
    }
}

// A group coin credit is added to the live purse: money the session spent but has not saved stays spent.
unittest
{
    import dmangos.world.data.database : LootCoinCredit;
    import dmangos.world.objects.updatefields : PLAYER_FIELD_COINAGE;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
    anduin.read();
    auto purse = context.onlinePlayer(anduin.session.character.guid).player;
    purse.values.set!PLAYER_FIELD_COINAGE(1000);
    db.saveInventory(7, 1000, purse.values[PLAYER_BYTES_2], null);
    purse.pay(Copper(400)); // a taxi fare, say: only the field changes until the next save
    db.saveLootCoinSplit(1, 77, [LootCoinCredit(7, 5)]);
    context.groupRelay.redeemLootCoinShare(7);
    assert(purse.money == Copper(605), "the stale saved purse would have refunded the fare");
    assert(db.moneySaves[7][0] == 605);
    assert(!db.pendingLootCoinPlayers().length);
    context.groupRelay.redeemLootCoinShare(7);
    assert(purse.money == Copper(605) && db.moneySaves[7][0] == 605, "a credit is paid once");
}

// A group coin credit left for a character who was offline is paid when it enters the world.
unittest
{
    import dmangos.world.data.database : LootCoinCredit;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    assert(context.cluster.sendRemoteLootCoins is null, "a node that does not poll for credits");
    db.saveLootCoinSplit(1, 77, [LootCoinCredit(7, 5)]);
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
    assert(anduin.session.character.money == Copper(5) && db.moneySaves[7][0] == 5);
    assert(!db.pendingLootCoinPlayers().length);
}

// Two corpses made on different nodes share the coordinator's rotation.
unittest
{
    import dmangos.cluster.protocol : ServiceCall, ServiceReply;
    import dmangos.cluster.services : ServiceKind;
    import dmangos.world.character.store : GroupRecord, GroupMemberRecord;
    import dmangos.world.core.grid : cellKeyAt;
    import dmangos.world.social.group : LootMethod;
    import dmangos.world.character.loot : LootSlotType;
    import dmangos.world.cluster.replication : encodePlayerState, encodeState;

    foreach (method; [LootMethod.roundRobin, LootMethod.groupLoot])
    {
        auto db = newDatabase();
        GroupRecord party;
        party.id = 1;
        party.leader = 7;
        party.leaderName = "Anduin";
        party.lootMethod = method;
        party.lootThreshold = 2;
        party.members = [GroupMemberRecord(7, "Anduin"), GroupMemberRecord(8, "Jaina")];
        db.groups[party.id] = party;
        auto coordinator = newCreationContext(db), member = newCreationContext(db);
        auto now = MonoTime.currTime;
        coordinator.clock = member.clock = () => now;
        auto relay = new TestPlayerRelay(coordinator, member);
        coordinator.services.self = 1;
        member.services.self = 2;
        ulong callerIncarnation = 1;
        coordinator.services.peerIncarnation = (ushort) => callerIncarnation;
        member.services.release(ServiceKind.lootTurns);
        member.services.placement = (ServiceKind kind) => kind == ServiceKind.lootTurns ? ushort(1) : ushort(0);
        ServiceCall[] pending;
        member.services.sendCall = (ushort node, const ref ServiceCall call) {
            assert(node == 1);
            pending ~= ServiceCall(call.kind, call.call, call.origin, call.sequence, call.request.dup);
            return true;
        };
        coordinator.services.sendReply = (ushort node, const ref ServiceReply reply) {
            assert(node == 2);
            member.services.receiveReply(1, reply);
            return true;
        };

        const start = Position(-8949.95f, -132.49f, 83.53f, 1.97f);
        auto anduin = loggedIn(coordinator, db, 7, "Anduin", start);
        auto jaina = loggedIn(member, db, 8, "Jaina", start);
        const cell = cellKeyAt(start.x, start.y);
        coordinator.map(0).replicaCreated(2, cell, 8, encodePlayerState(jaina.session.character, 0));
        member.map(0).replicaCreated(1, cell, 7, encodePlayerState(anduin.session.character, 0));

        auto first = lootableInnkeeper(member);
        killIt(jaina, first, now);
        auto loot = first.loot;
        assert(pending.length == 1 && loot !is null);
        assert(loot.itemInSlot(0).slotTypeFor(7, loot) == LootSlotType.none
            && loot.itemInSlot(0).slotTypeFor(8, loot) == LootSlotType.none, "the item waits for the coordinator");
        // The local player can open for copper, but closing that window must not release the pending item.
        jaina.write(Opcode.CMSG_LOOT, ClientGuid(first.guid));
        jaina.write(Opcode.CMSG_LOOT_RELEASE, ClientGuid(first.guid));
        coordinator.services.receiveCall(2, pending[0]);
        coordinator.services.receiveCall(2, pending[0]); // a retry must not advance the cursor twice
        assert(loot.currentLooter == 7 && coordinator.groups.of(7).nextLooter == 8);
        assert(loot.itemInSlot(0).slotTypeFor(8, loot) == LootSlotType.none);

        // The next drop is made on the coordinator itself, with Jaina still simulated by node 2.
        lootableInnkeeper(coordinator); // gives the coordinator a loot template for the trainer too
        auto trainer = cast(Creature) coordinator.map(0).findObject(makeGuid(HighGuid.unit, creatureTrainer, trainerSpawn));
        coordinator.data.creatureTemplates.edit(creatureTrainer).lootId = 99;
        trainer.values.set!UNIT_FIELD_HEALTH(0u);
        anduin.session.inWorld.looting.prepareBodyLoot(trainer);
        assert(trainer.loot.currentLooter == 8 && coordinator.groups.of(7).nextLooter == 7);
        assert(trainer.loot.itemInSlot(0).slotTypeFor(7, trainer.loot) == LootSlotType.none);
        assert(trainer.loot.itemInSlot(0).slotTypeFor(8, trainer.loot) == LootSlotType.normal);

        // Jaina cannot put Anduin's first drop in her bag, even by sending its slot directly.
        jaina.write(Opcode.CMSG_LOOT, ClientGuid(first.guid));
        import dmangos.world.character.loothandlers : ClientLootSlot;
        jaina.write(Opcode.CMSG_AUTOSTORE_LOOT_ITEM, ClientLootSlot(0));
        assert(jaina.session.character.inventory.count(itemJerky) == 0 && 7UL in loot.itemInSlot(0).allowed);

        // Anduin clicks the corpse replica and loots on its owner, via the normal migration path.
        auto homeMap = coordinator.map(0);
        homeMap.removeObject(first.guid);
        homeMap.replicaCreated(2, cell, first.guid, encodeState(first, 0));
        anduin.write(Opcode.CMSG_LOOT, ClientGuid(first.guid));
        assert(relay.remote !is null && anduin.session.inWorld is null);
        relay.remote.update(50.msecs);
        assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_LOOT_RESPONSE));
        anduin.write(Opcode.CMSG_AUTOSTORE_LOOT_ITEM, ClientLootSlot(0));
        assert(relay.remote.character.inventory.count(itemJerky) == 1);
        assert(jaina.session.character.inventory.count(itemJerky) == 0 && loot.itemInSlot(0).allowed.length == 0);
        size_t saved;
        foreach (guid, ref row; db.itemRows)
            if (row.entry == itemJerky)
            {
                ++saved;
                assert(db.itemOwners[guid] == 7);
            }
        assert(saved == 1);
        ++callerIncarnation;
        coordinator.services.receiveCall(2, pending[0]); // a restarted node can reuse a call number
        assert(coordinator.groups.of(7).nextLooter == 8);
    }
}
