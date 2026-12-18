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

import std.typecons : Flag, No, Yes;
import std.algorithm.comparison : max, min;

import dmangos.world.core.classicchanges : ClassicChanges;
import dmangos.world.character.legacy : legacyKill;
import dmangos.world.core.money : Copper;
import dmangos.world.core.mapworld : MapWorld;
import dmangos.world.instances.titanrunes : titanRuneDrop;
import dmangos.world.social.dungeonfinder : dungeonFinderKill;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.creatures.factory : commonEntry;
import dmangos.world.character.loot : Loot, LootRule;
import dmangos.world.character.achievements : CountedOn;
import dmangos.world.combat.unit : UnitRef;
import dmangos.world.core.map : Map;
import dmangos.protocol.opcodes : Opcode;
import dmangos.clientversion : isTbc, isWotlk;
import dmangos.protocol.client : ClientOptOutOfLoot;
import dmangos.protocol.loot : lootList;
import dmangos.world.character.corpse : Corpse;
import dmangos.world.character : InventorySave, PlainSave;
import dmangos.world.data.clientdata : Team;
import dmangos.world.data.database : InstanceChestRecord, InstanceCorpseRecord, PickpocketRecord;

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
    import dmangos.protocol.updatefields : TypeId;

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
            loot.storeReward = (Looter looter, imported!"dmangos.world.character.loot".LootItem item, Flag!"sendError" sendError) {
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
        loot.storeReward = (Looter looter, imported!"dmangos.world.character.loot".LootItem item, Flag!"sendError" sendError) {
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

/// What an item's loot is: what it holds, or what a profession breaks it into.
enum ItemLootKind
{
    contents,
    disenchanting,
    prospecting, /// 2.4.3's: as disenchanting, five ore used up
    milling,     /// 3.3.5a's: as prospecting, with herbs
}

/// See the module documentation.
final class Looting
{
    import dmangos.world.spells.aurahandlers : PlayerAuras;
    import dmangos.world.character.itemhandlers : Bags;
    import dmangos.world.character.exploration : Explorer;
    import dmangos.world.creatures.npchandlers : NpcServices;
    import dmangos.world.creatures.pethandlers : Pets;
    import dmangos.world.character.questhandlers : QuestLog;
    import dmangos.world.character.reputationhandlers : Reputations;
    import dmangos.world.social.tradehandlers : Trading;
    import dmangos.world.character.roles : peer, PlayerSelf;
    import dmangos.world.character : Character, PlayerDirectory;
    import dmangos.world.cluster.hooks : ClusterHooks;
    import dmangos.world.core.map : MapDirectory;
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    import dmangos.world.creatures.deaths : DeadCreatures;
    import dmangos.world.social.group : Groups;
    import dmangos.world.session : Handles, WorldState;
    import dmangos.bytes;
    import dmangos.world.spells.auras : AuraInterrupt;

    private PlayerSelf me;
    private Character character; // the whole player, for what takes it
    // The player's other parts it calls (`handPeers`).
    @peer private
    {
        PlayerAuras auras;
        Bags bags;
        Explorer explorer;
        NpcServices npcs;
        Pets pets;
        QuestLog quests;
        Reputations reputations;
        Trading trading;
    }

    // What it uses of the world, handed at construction.
    private ClusterHooks cluster;
    private MapWorld context;
    private DeadCreatures deadCreatures;
    private WorldEnvironment env;
    private Groups groups;
    private MapDirectory maps;
    private PlayerDirectory players;
    private Item lastLooted; /// the last item `storeLootItem` stored (raid loot trading)
    private long[] pickpockets; /// when it pickpocketed, in the last hour (`classic_changes.pickpockets_per_hour`)

    ///
    this(Character me,
         ClusterHooks cluster,
         MapWorld context,
         DeadCreatures deadCreatures,
         WorldEnvironment env,
         Groups groups,
         MapDirectory maps,
         PlayerDirectory players)
    {
        this.me = me;
        this.character = me;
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
    import dmangos.protocol.opcodes;
    import dmangos.world.session.packets : ClientGuid, ServerItemPushResult;
    import dmangos.world.character.player : DeathState;
    import dmangos.protocol.updatefields;

    package(dmangos.world) ulong lootTarget; // the loot whose window is open

package(dmangos.world):

    /// The loot `guid` holds on this map (a creature's corpse, an open chest); null if none.
    package(dmangos.world) Loot lootOf(ulong guid)
    {
        import dmangos.world.objects.gameobject : GameObject;

        if (auto creature = cast(Creature) me.map.findObject(guid))
            return creature.loot;
        if (auto bones = cast(Corpse) me.map.findObject(guid))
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

        auto item = me.state.inventory[request.bag, request.slot];
        if (item is null)
            return bags.sendEquipError(InventoryResult.itemNotFound);
        const proto = item.entry in env.worldData.items;
        if (proto is null)
            return bags.sendEquipError(InventoryResult.itemNotFound);
        if (proto.requiredLevel > me.state.level)
            return bags.sendEquipError(EquipError(InventoryResult.lootCantLootThatNow, item));
        // A lock that needs picking (a `Lock.dbc` skill) stays shut.
        if (proto.details.lockId && !(item.values[ITEM_FIELD_FLAGS] & itemDynFlagUnlocked))
        {
            const lock = env.clientData.locks.lookup(proto.details.lockId);
            if (lock is null || lock.skill[0] || lock.skill[1])
                return bags.sendEquipError(EquipError(InventoryResult.itemLocked, item));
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
                    me.state.inventory.destroy(item.bagSlot, item.slot); // nothing known inside
                    env.worldDatabase.deleteGift(item.guid);
                    return me.flushInventory();
                }
                item.changeEntry(inside);
                item.values.set!ITEM_FIELD_GIFTCREATOR(0UL);
                item.values.set!ITEM_FIELD_FLAGS(flags);
                me.state.inventory.setState(item, ItemState.changed);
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
        static if (isWotlk)
            return storeOwnLoot(env.worldData.loot.spell[spellId]);
        else
            return false;
    }

    /// The loot `skinningLootId` of a creature gathered without a corpse (3.3.5a's extracted gas) into the bags.
    package(dmangos.world) bool storeSkin(uint skinningLootId)
    {
        return skinningLootId && storeOwnLoot(env.worldData.loot.skinning[skinningLootId]);
    }

    /// `template_` rolled for this player alone, straight into the bags, what does not fit lost; false if none.
    private bool storeOwnLoot(T)(T template_)
    {
        if (template_ is null)
            return false;
        auto self = character;
        auto loot = new Loot(me.state.guid, (ulong who) => who == self.state.guid ? cast(Looter) self : null);
        loot.owners[me.state.guid] = true;
        bool meets(uint condition)
        {
            return npcs.conditionMet(condition);
        }

        bool allowed(ulong, const LootItem it)
        {
            return it.quest ? quests.hasForItem(it.itemId) : it.condition == 0 || npcs.conditionMet(it.condition);
        }

        loot.fill(template_, env.worldData.loot, env.worldData.items, me.map.random, &meets, &allowed);
        foreach (it; loot.items)
            if (me.state.guid in it.allowed)
                storeLoot(it.itemId, it.count, it.randomPropertyId, Yes.sendError);
        return true;
    }

    /// Pickpockets `target` (`pick`), within the Classic realms' hourly cap (`classic_changes.pickpockets_per_hour`).
    package(dmangos.world) void pickPocket(ulong target, void delegate(ulong) pick)
    {
        import std.algorithm.iteration : filter;
        import std.array : array;

        if (const cap = env.settings.classicChanges.pickpocketsPerHour)
        {
            const now = env.unixTime;
            pickpockets = pickpockets.filter!(at => at > now - 3600).array;
            enum ubyte lootErrorAlreadyPickpocketed = 15;
            if (pickpockets.length >= cap)
                return sendLootError(target, cast(LootError) lootErrorAlreadyPickpocketed);
            pickpockets ~= now;
        }
        pick(target);
    }

    package void showItemLoot(Item item, ItemLootKind kind = ItemLootKind.contents)
    {
        const proto = item.proto;
        const guid = item.fullGuid;
        auto loot = itemLoots.get(guid, null);
        const prospecting = kind == ItemLootKind.prospecting, milling = kind == ItemLootKind.milling;
        const disenchanting = kind != ItemLootKind.contents; // prospecting and milling are as disenchanting
        if (loot !is null && disenchanting)
        {
            loot.lootedForAll = null; // another kind of loot: made again
            itemLoots.remove(guid);
            loot = null;
        }
        if (loot is null)
        {
            auto self = character;
            loot = new Loot(guid, (ulong who) => who == self.state.guid ? cast(Looter) self : null);
            loot.clock = () => env.unixTime;
            loot.clientType = ClientLootType.pickpocketing;
            loot.owners[me.state.guid] = true;
            loot.currentLooter = me.state.guid;
            loot.rule = LootRule.notGroup;
            const lootTemplate = milling ? env.worldData.loot.milling[item.entry]
                : prospecting ? env.worldData.loot.prospecting[item.entry]
                : disenchanting ? env.worldData.loot.disenchant[proto.details.disenchantId]
                : env.worldData.loot.item[item.entry];
            if (const template_ = lootTemplate)
            {
                bool meets(uint condition)
                {
                    return npcs.conditionMet(condition);
                }

                bool allowed(ulong, const LootItem it)
                {
                    if (it.quest)
                        return quests.hasForItem(it.itemId);
                    return it.condition == 0 || npcs.conditionMet(it.condition);
                }

                loot.fill(template_, env.worldData.loot, env.worldData.items, me.map.random, &meets, &allowed);
            }
            if (disenchanting)
                loot.beforeRelease = (Looter looter) {
                    foreach (it; loot.items)
                        if (it.slotTypeFor(looter.looterGuid, loot) != LootSlotType.none)
                            looter.storeLoot(it.itemId, it.count, it.randomPropertyId, Yes.sendError);
                    loot.items = null; // what did not fit is lost
                };
            else
                loot.generateMoney(proto.details.minMoneyLoot, proto.details.maxMoneyLoot, me.map.random);
            // An item's loot released: emptied, the item is destroyed.
            loot.lootedForAll = () {
                itemLoots.remove(guid);
                if (auto still = trading.itemByGuid(guid))
                {
                    if (prospecting || milling)
                    {
                        uint used = 5;
                        me.state.inventory.destroyCount(still, used);
                    }
                    else
                        me.state.inventory.destroy(still.bagSlot, still.slot);
                    me.flushInventory(Yes.moneyChanged);
                }
            };
            itemLoots[guid] = loot;
        }
        if (lootTarget && lootTarget != guid)
            if (auto other = lootOf(lootTarget))
                other.release(character);
        loot.showContentTo(character);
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
        if (me.state.deathState != DeathState.alive || me.transferring || !me.map.questSpawnVisible(me.state, request.guid))
            return;
        if (me.state.values.getByte!UNIT_FIELD_BYTES_1(0) != 0)
            return sendLootError(request.guid, LootError.notStanding);
        // Bones whose insignia this player took (`removedInsignia`).
        if (auto bones = cast(Corpse) me.map.findObject(request.guid))
        {
            const a = me.state.position, b = bones.position;
            if (a.distanceSq(b) > 10.0f ^^ 2)
                return sendLootError(request.guid, LootError.tooFar);
            if (bones.loot is null)
            {
                return me.deliver(lootReleaseResponse(request.guid));
            }
            if (lootTarget && lootTarget != request.guid)
                if (auto other = lootOf(lootTarget))
                    other.release(character);
            auras.interrupt(AuraInterrupt.looting);
            return bones.loot.showContentTo(character);
        }
        auto creature = cast(Creature) me.map.findObject(request.guid);
        if (creature is null)
        {
            me.actAtReplica(request.guid, ArrivalAction(0, 0, 0, request.guid)); // the corpse is another node's
            return;
        }
        const range = max(5.0f, creature.values.get!UNIT_FIELD_COMBATREACH + 4.0f / 3
            + me.state.values.get!UNIT_FIELD_COMBATREACH);
        const a = me.state.position, b = creature.position;
        if (a.distanceSq(b) > range ^^ 2)
            return sendLootError(request.guid, LootError.tooFar);
        if (creature.alive || creature.loot is null)
        {
            return me.deliver(lootReleaseResponse(request.guid));
        }
        if (lootTarget && lootTarget != request.guid)
            if (auto other = lootOf(lootTarget))
                other.release(character);
        auras.interrupt(AuraInterrupt.looting); // CMaNGOS's `DoLoot`
        recheckQuestLoot(creature.loot);
        recheckRemoteMasterLoot(creature.loot);
        creature.inspectingLoot();
        creature.loot.showContentTo(character);
        deadCreatures.saveCorpseLoot(creature);
    }

    /// The client takes the money from the open window.
    @Handles(Opcode.CMSG_LOOT_MONEY, WorldState.inWorld)
    void handleLootMoney()
    {
        if (auto loot = lootTarget ? lootOf(lootTarget) : null)
            loot.sendGold(character);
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
            bags.sendEquipError(InventoryResult.itemNotFound);
            return loot.release(character);
        }
        if (item.quest)
            recheckQuestLoot(loot);
        const type = item.slotTypeFor(me.state.guid, loot);
        if (item.blocked || type == LootSlotType.none
            || (type == LootSlotType.master && item.condition && !npcs.conditionMet(item.condition)))
            return loot.release(character);
        loot.sendItem(character, item);
    }

    /// At the corpse, the player's current quest log is authoritative, even after a handoff.
    void recheckQuestLoot(Loot loot)
    {
        import dmangos.world.character : Character;

        bool changed = loot.recheckQuestLooter(me.state.guid, (const LootItem item) => quests.hasForItem(item.itemId));
        if (loot.currentLooter && loot.currentLooter != me.state.guid)
            if (auto current = cast(Character) loot.find(loot.currentLooter))
                changed |= loot.recheckQuestLooter(current.looterGuid,
                    (const LootItem item) => current.quests.hasForItem(item.itemId));
        if (changed && loot.changed !is null)
            loot.changed();
    }

    /// The master's item conditions can be checked locally once their simulation arrives.
    void recheckRemoteMasterLoot(Loot loot)
    {
        if (loot.masterStartsRemote && me.state.guid == loot.masterLooter)
            loot.checkMasterConditions(&npcs.conditionMet);
    }

    /// The client closes the loot window.
    @Handles(Opcode.CMSG_LOOT_RELEASE, WorldState.inWorld)
    void handleLootRelease(const ClientGuid request)
    {
        if (auto loot = lootOf(request.guid))
            return loot.release(character);
        if (lootTarget == request.guid)
            lootWindow(request.guid, open: false);
    }

    /// The master looter hands an item to a member who may have it.
    @Handles(Opcode.CMSG_LOOT_MASTER_GIVE, WorldState.inWorld)
    void handleLootMasterGive(const ClientLootMasterGive request)
    {
        import dmangos.world.character : Character;

        auto loot = lootOf(request.loot);
        if (loot is null)
            return;
        if (loot.rule != LootRule.masterLoot || me.state.guid != loot.masterLooter)
            return sendLootError(request.loot, LootError.didntKill);
        auto item = loot.itemInSlot(request.slot);
        if (item is null)
            return bags.sendEquipError(InventoryResult.itemNotFound);
        if (item.remoteAward || item.slotTypeFor(me.state.guid, loot) != LootSlotType.master
            || (item.condition && !npcs.conditionMet(item.condition)))
            return sendLootError(request.loot, LootError.masterOther);
        if (auto target = cast(Character) loot.find(request.target))
        {
            if ((request.target in item.allowed || request.target in loot.remoteMembers)
                && (!item.condition || target.npcs.conditionMet(item.condition)))
            {
                item.blocked = false;
                return loot.notifyMasterAwardError(loot.sendItem(target, item, No.sendError));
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
        if (request.vote > (isWotlk ? RollVote.disenchant : RollVote.greed))
            return;
        const asked = cast(RollVote) request.vote;
        if (auto loot = lootOf(request.loot))
        {
            loot.vote(character, request.slot, mayNeed(asked, loot.rollItem(request.slot),
                loot.rule == LootRule.needBeforeGreed));
            return;
        }
        if (auto offer = RemoteLootKey(request.loot, request.slot) in remoteLootOffers)
            voteOnRemoteLoot(*offer, mayNeed(asked, offer.message.item, offer.message.needBeforeGreed));
    }

    /// 3.3.5a: a need for an item only greeded for is a greed (patch 3.3.3: "can no longer roll Need on Frozen Orb"s;
    /// its `Flags2` 0x100, TrinityCore 3.3.5's `ITEM_FLAG2_CAN_ONLY_ROLL_GREED`; none before 3.3.5a's data).
    /// Under 3.3.5a's need before greed (`needBeforeGreed`), a need for what the player may not need
    /// (`mayNeedItem`) is a greed too.
    private RollVote mayNeed(RollVote vote, uint item, bool needBeforeGreed)
    {
        enum uint canOnlyRollGreed = 0x100;
        if (vote == RollVote.need)
            if (const proto = item in env.worldData.items)
                if (proto.flags2 & canOnlyRollGreed || (isWotlk && needBeforeGreed && !mayNeedItem(item)))
                    return RollVote.greed;
        return vote;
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
                && offer.message.player == me.state.guid && offer.message.slot < maxLootItems)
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
        if (offer.message.condition && !npcs.conditionMet(offer.message.condition))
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
        if ((message.condition && !npcs.conditionMet(message.condition))
            || (!isWotlk && message.needBeforeGreed && !canUseItem(message.item)))
            voteOnRemoteLoot(remoteLootOffers[key], RollVote.pass);
        else
            me.deliver(lootStartRoll(message.loot, message.slot, message.item,
                message.randomProperty, map: me.state.mapId,
                need: !message.needBeforeGreed || mayNeedItem(message.item)));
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
        auto group = groups.of(me.state.guid);
        victim.setLootRecipient(me.state.guid, group is null ? 0 : group.id);
        // A boosting group's dungeon creature ignores crowd control and slows (the Classic realms')
        if (group is null || !env.settings.classicChanges.boostCrowdControlImmunity)
            return;
        const entry = env.clientData.maps.lookup(me.map.id);
        if (entry is null || !entry.isDungeon)
            return;
        uint lowest = uint.max, highest;
        foreach (ref slot; group.members)
            if (auto member = players.onlinePlayer(slot.guid))
                if (member.map is me.map)
                {
                    lowest = min(lowest, member.state.level);
                    highest = max(highest, member.state.level);
                }
        if (highest >= lowest && env.settings.classicChanges.boostedCreature(highest - lowest))
            victim.boostImmuneMask = ClassicChanges.boostImmuneMechanics;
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
            tapper = character;
        if (victim.lootRecipient == 0)
            tapCreature(victim);
        // The killing blow, in the combat log (`PARTY_KILL`): to the killer and its group near the kill, when it
        // is the tapper's or of the tapper's group (CMaNGOS's `Unit::Kill`).
        {
            auto group = groups.of(me.state.guid);
            if (tapper is character || (group !is null && group is groups.of(tapper.state.guid)))
            {
                const kill = partyKillLog(me.state.guid, victim.guid);
                me.deliver(kill);
                if (group !is null)
                    foreach (ref slot; group.members)
                        if (slot.guid != me.state.guid)
                            if (auto member = players.onlinePlayer(slot.guid))
                                if (member.map is me.map && member.looting.atGroupRewardDistance(victim))
                                    member.deliver(kill);
            }
        }
        tapper.looting.rewardAtKill(victim);
        static if (isWotlk) // (the last boss of a Dungeon Finder group's dungeon: its reward)
            dungeonFinderKill(context, me.map, commonEntry(context.worldData, victim), tapper.state.guid);
        tapper.looting.prepareBodyLoot(victim);
        me.map.flushObjectChanges(victim);
        me.map.refreshViewers(victim);
    }

    /// The experience of a kill, for the player alone or shared by its group.
    package(dmangos.world) void rewardAtKill(Creature victim)
    {
        rewardCreatureExperience(context, me.map, victim, me.state.guid);
    }

    /// Another node's kill, shared with this player in its group (`KillShare`).
    package(dmangos.world) void killShared(const ref imported!"dmangos.cluster.protocol".KillShare share)
    {
        import dmangos.world.character.experience : KillPlace, KillValue;

        quests.killedMonster(share.entry, share.victim);
        if (share.reputationRate > 0)
            reputations.rewardKillReputation(share.entry, share.level, share.reputationRate);
        if (share.petShare > 0) // its pet's, before it perhaps passes its pet's level
            pets.gainsKillXp(KillValue(share.level, share.elite, cast(KillPlace) share.place, share.multiplier),
                share.petShare, share.petHalved);
        if (share.xp)
            explorer.giveXP(share.xp, share.victim, share.rate);
        me.flushPlayerChanges();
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
        const a = me.state.position;
        return a.distanceSq(b) <= groupXpDistance ^^ 2;
    }

    /**
     * A corpse's loot: who may
     * loot (this player, or its group's members near the kill or fighting it, by the group's method,
     * the round-robin turn moving on), and what there is.
     */
    package(dmangos.world) void prepareBodyLoot(Creature victim)
    {
        prepareBodyLootFor(context, me.map, victim, me.state.guid);
    }

    /// Who may loot: for loot at `at`, the members within reach of it (`setLootRightsFor`).
    package(dmangos.world) void setLootRights(Loot loot, Position at)
    {
        setLootRightsFor(context, me.map, me.state.guid, loot, at);
    }

    // -----------------------------------------------------------------------
    // The looter
    // -----------------------------------------------------------------------

    /// See `Looter.storeLoot`: the item stored, everyone in the group told.
    public uint storeLoot(uint entry, uint count, int randomPropertyId, Flag!"sendError" sendError)
    {
        return storeLootItem(entry, count, randomPropertyId, sendError);
    }

    /// Whether `storeLootItem` finds room for the item, without storing it.
    package(dmangos.world) uint lootItemFits(uint entry, uint count, bool sendError)
    {
        ItemPosCount[] dest;
        const result = me.state.inventory.canStoreNew(nullBag, nullSlot, dest, entry, count);
        if (result != InventoryResult.ok && sendError)
            bags.sendEquipError(EquipError(result, null, null, 0, entry));
        return result;
    }

    package(dmangos.world) uint storeLootItem(uint entry, uint count, int randomPropertyId, bool sendError,
        scope InstanceChestRecord delegate() checkpoint = null,
        const LootAwardKey award = LootAwardKey.init,
        scope InstanceCorpseRecord delegate() corpseCheckpoint = null,
        scope PickpocketRecord delegate() pocketCheckpoint = null)
    {
        ItemPosCount[] dest;
        const result = me.state.inventory.canStoreNew(nullBag, nullSlot, dest, entry, count);
        if (result != InventoryResult.ok)
        {
            if (sendError)
                bags.sendEquipError(EquipError(result, null, null, 0, entry));
            return result;
        }
        auto item = me.state.inventory.storeNew(dest, entry, randomPropertyId); // (a suffix's negative too)
        if (item is null)
            return InventoryResult.itemNotFound;
        lastLooted = item;
        auto pushed = ServerItemPushResult(me.state.guid, 0, 0, 1, item.bagSlot, item.count == count ? item.slot
            : uint.max, item.entry, 0, cast(int) item.values[ITEM_FIELD_RANDOM_PROPERTIES_ID], count);
        static if (isTbc)
            pushed.countHeld = me.state.inventory.count(item.entry);
        if (auto group = groups.of(me.state.guid))
            group.broadcast(imported!"dmangos.protocol.packet".packet(pushed));
        else
            me.send(pushed);
        // Saved with the first of these it came from: an instance chest, a corpse, a pickpocketed creature, a roll.
        const chest = checkpoint is null ? InstanceChestRecord.init : checkpoint();
        const corpse = corpseCheckpoint is null ? InstanceCorpseRecord.init : corpseCheckpoint();
        const pocket = pocketCheckpoint is null ? PickpocketRecord.init : pocketCheckpoint();
        me.flushInventory(chest.spawn ? InventorySave(chest) : corpse.spawn ? InventorySave(corpse)
            : pocket.spawn ? InventorySave(pocket) : award.token ? InventorySave(award) : InventorySave(PlainSave()));
        return InventoryResult.ok;
    }

    /// See `Looter.lootTradeable`: in a dungeon or raid, under `classic_changes.raid_loot_trading`, for two hours.
    public void lootTradeable(uint entry, const(ulong)[] eligible)
    {
        import std.algorithm.iteration : filter;
        import std.array : array;
        import dmangos.world.character.inventory : bindWhenPickedUp;

        enum long twoHours = 2 * 3600;
        auto item = lastLooted;
        lastLooted = null;
        if (item is null || item.entry != entry || item.proto.bonding != bindWhenPickedUp
            || !env.settings.classicChanges.raidLootTrading)
            return;
        const entry_ = env.clientData.maps.lookup(me.state.mapId);
        if (entry_ is null || !entry_.isDungeon)
            return;
        const self = me.state.guid;
        item.openLootTrade(env.unixTime + twoHours, eligible.filter!(guid => guid != self).array);
        me.flushInventory();
    }

    /// See `Looter.receiveMoney`.
    public void receiveMoney(uint copper)
    {
        me.state.receive(Copper(copper));
        me.flushInventory(Yes.moneyChanged);
    }

    /// 2.4.3: the player passes on every roll, for this session (the cores' `m_PassOnGroupLoot`).
    package(dmangos.world) bool passOnLoot;

    /// 2.4.3's "Pass on Loot" (`CMSG_OPT_OUT_OF_LOOT`: whether, a uint).
    @Handles(Opcode.CMSG_OPT_OUT_OF_LOOT, WorldState.inWorld)
    void handleOptOutOfLoot(const ClientOptOutOfLoot request)
    {
        static if (isTbc)
            passOnLoot = request.optOut != 0;
    }

    /// See `Looter.canUseItem`.
    public bool canUseItem(uint entry)
    {
        import dmangos.world.character.inventory : itemSkill, itemSubclassWeaponFist, skillFistWeapons;

        // Need before greed's "can't use": the item's own requirements, and its weapon or armor skill (a mage
        // and mail; docs/FORMULAS.md "Group loot").
        const proto = entry in env.worldData.items;
        if (proto is null || me.state.inventory.canUse(proto) != InventoryResult.ok)
            return false;
        const skill = proto.itemClass == ItemClass.weapon && proto.subClass == itemSubclassWeaponFist
            ? skillFistWeapons : itemSkill(proto);
        return skill == 0 || me.state.skillRank(skill) != 0;
    }

    /**
     * Whether need before greed lets the player need `entry`: 3.3.5a's rules (patch 3.3.0: "the class must be able
     * to equip the item, pure melee will be unable to roll on spell power items, and classes are limited to their
     * dominant armor type"; TrinityCore issue 24946), where all may greed; before, one who can use it (the rest pass).
     */
    public bool mayNeedItem(uint entry)
    {
        if (!canUseItem(entry))
            return false;
        static if (isWotlk)
        {
            import dmangos.world.character.loot : needableBy;

            return needableBy(me.state.classId, *(entry in env.worldData.items));
        }
        else
            return true;
    }

    /// See `Looter.mayDisenchant`.
    public bool mayDisenchant(uint entry)
    {
        enum uint skillEnchanting = 333;
        const proto = entry in env.worldData.items;
        return proto !is null && proto.details.disenchantId && proto.details.requiredDisenchantSkill >= 0
            && env.worldData.loot.disenchant[proto.details.disenchantId] !is null
            && me.state.skillValue(skillEnchanting)[0] >= proto.details.requiredDisenchantSkill;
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
        auto self = character;
        auto loot = new Loot(me.state.guid, (ulong who) => who == self.state.guid ? cast(Looter) self : null);
        loot.owners[me.state.guid] = true;
        bool meets(uint condition)
        {
            return npcs.conditionMet(condition);
        }

        bool allowed(ulong, const LootItem it)
        {
            return !it.quest && (it.condition == 0 || npcs.conditionMet(it.condition));
        }

        loot.fill(template_, env.worldData.loot, env.worldData.items, me.map.random, &meets, &allowed);
        foreach (it; loot.items)
            storeLoot(it.itemId, it.count, it.randomPropertyId, Yes.sendError);
    }

    /// See `Looter.lootWindow`: the player starts looting (`UNIT_FLAG_LOOTING`), or stops.
    public void lootWindow(ulong target, bool open)
    {
        const flags = me.state.values.unitFlags;
        if (open)
        {
            lootTarget = target;
            me.state.values.set!UNIT_FIELD_FLAGS(flags | UnitFlags.looting);
        }
        else
        {
            if (lootTarget == target)
                lootTarget = 0;
            me.state.values.set!UNIT_FIELD_FLAGS(flags & ~UnitFlags.looting);
        }
        me.flushPlayerChanges();
    }

    /// Leaving the map (logging out, a far teleport): an open loot window is let go.
    void releaseLootOnLeave()
    {
        if (lootTarget == 0)
            return;
        if (auto loot = lootOf(lootTarget))
            loot.release(character);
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
    import dmangos.protocol.updatefields;
}

package KillValue killValueAt(imported!"dmangos.world.core.worldenvironment".WorldEnvironment env, Map map, const Creature victim)
{
    enum uint critter = 8, noXp = 0x2; // the critter creature type; the static flag for no experience
    enum uint rankNormal = 0, rankRare = 4;
    const t = victim.template_;
    KillValue value;
    value.level = victim.values.level;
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
    static if (isWotlk) // (the last boss of a Dungeon Finder group's dungeon: its reward)
        dungeonFinderKill(world, map, commonEntry(world.worldData, victim), tapper);
    prepareBodyLootFor(world, map, victim, tapper);
    map.flushObjectChanges(victim);
    map.refreshViewers(victim);
}

/// A kill's credit to a player: its quests', and 3.3.5a's achievements'.
private void creditKill(imported!"dmangos.world.character".Character player, uint entry, const Creature victim,
    bool heroic)
{
    player.quests.killedMonster(entry, victim.guid, victim.template_.entry);
    legacyKill(player, entry); // (a Forever realm's Legacy Challenges)
    static if (isWotlk)
        player.achievements.killed(entry, heroic,
            CountedOn(player.map is null ? UnitRef.init : player.map.unit(victim.guid)));
}

/// The Classic realms' dungeon boosting (`classic_changes.boost_xp_level_gap`): the share of a kill's experience on
/// `map` a member `below` levels under its group's highest keeps.
private float boostedShare(MapWorld world, const Map map, uint below)
{
    const entry = world.clientData.maps.lookup(map.id);
    return entry !is null && entry.isDungeon ? world.settings.classicChanges.boostedXpShare(below) : 1;
}

/**
 * Hardcore: a kill in a dungeon gives a group none of its experience when it is grey to a member of the highest level
 * there, `highestLevel` (above `highestNotGray`, the highest it is not grey to): "level 60 players may never enter
 * lower-level dungeons with players below level 60 ... the creatures give trivial experience to the rest of the
 * group" (patch 1.14.4).
 */
private bool trivial(MapWorld world, uint mapId, uint highestLevel, uint highestNotGray)
{
    const entry = world.clientData.maps.lookup(mapId);
    return world.settings.hardcore && highestNotGray < highestLevel && highestLevel >= world.settings.maxPlayerLevel
        && entry !is null && entry.isDungeon && !entry.isRaid;
}

/// Only on a Hardcore realm, in a dungeon not a raid, for a kill grey to a member of the highest level.
unittest
{
    import dmangos.world.core.config : WorldConfig;
    import dmangos.world.tests.testclient : newCreationContext, newDatabase;
    import dmangos.world.tests.testdata : mapDeadmines, mapEasternKingdoms, mapMoltenCore;

    auto rule = newCreationContext(newDatabase(), (ref WorldConfig settings) { settings.hardcore = true; });
    assert(trivial(rule, mapDeadmines, 60, 40));
    assert(!trivial(rule, mapDeadmines, 59, 40), "below 60");
    assert(!trivial(rule, mapDeadmines, 60, 60), "not grey to the 60");
    assert(!trivial(rule, mapMoltenCore, 60, 40), "a raid");
    assert(!trivial(rule, mapEasternKingdoms, 60, 40), "the open world");
    assert(!trivial(newCreationContext(newDatabase()), mapDeadmines, 60, 40), "Hardcore's only");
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
            creditKill(local, commonEntry(world.worldData, victim), victim, map.heroic);
            const xp = killGain(local.state.level, value);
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
                    share.withPetValue(value, 1, halved: false);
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
                members ~= Near(member, slot.guid, 0, member.state.level,
                    member.state.deathState == DeathState.alive);
        }
        else if (world.cluster.killShareElsewhere !is null)
            if (auto replica = cast(Replica) map.findObject(slot.guid))
            {
                const p = replica.position, v = victim.position;
                const dungeon_ = world.clientData.maps.lookup(map.id) !is null && world.clientData.maps.lookup(map.id).isDungeon;
                if (dungeon_ || p.distanceSq(v) <= groupXpDistance ^^ 2)
                    members ~= Near(null, slot.guid, replica.owner, replica.fields().level,
                        replica.fields().health > 0);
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
        if (!isGray(m.level, victim.values.level)
            && (highestNotGray is null || highestNotGray.level < m.level))
            highestNotGray = &m;
    }
    // The reputation: all of it to each, as alone (docs/FORMULAS.md, "Reputation").
    foreach (ref m; members)
        if (m.alive)
            m.reputationRate = 1;
    if (highest !is null && highestNotGray !is null && !trivial(world, map.id, highest.level, highestNotGray.level))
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
            m.xp = cast(uint) round(memberXp * boostedShare(world, map, highest.level - m.level));
            m.rate = rate;
            m.share = share;
        }
    }
    const entry = commonEntry(world.worldData, victim), level = victim.values.level;
    // Every member near the kill gets the kill's quest credit, its reputation, its experience.
    foreach (ref m; members)
    {
        if (m.here !is null)
        {
            creditKill(m.here, entry, victim, map.heroic);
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
            KillShare share = {target: m.guid, victim: victim.guid, entry: victim.template_.entry,
                level: level, xp: m.xp, rate: m.rate, reputationRate: m.reputationRate};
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
    if (victim.suppressBodyLoot || (t.staticFlags1 & noLoot))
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
                        if (!proto.sideAllows(world.clientData.teamForRace(owner.state.race)
                                == Team.alliance))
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
        titanRuneDrop(world.worldData, map, victim, loot, &meets, &allowed); // (3.3.5a's Titan Rune dungeons)
        static if (isWotlk)
            shareBadges(world, map, loot);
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

/**
 * 3.3.5a: patch 3.1.0's "Badges and Emblems looted off of any dungeon bosses by a member of the party or raid will
 * automatically be given to all eligible party or raid members" ("must still be inside the instance"; MaNGOS R2
 * issue 607): each of a dungeon's drop goes at once to each with loot rights here; one who has no room for it may
 * still loot it.
 */
private void shareBadges(MapWorld world, Map map, Loot loot)
{
    import std.algorithm.mutation : remove;
    import std.algorithm.searching : canFind;
    import std.typecons : No;

    static immutable uint[] badges = [29_434, 40_752, 40_753, 45_624, 47_241, 49_426]; // (Justice; Heroism .. Frost)
    const entry = world.clientData.maps.lookup(map.id);
    if (entry is null || !(entry.isDungeon || entry.isRaid) || !loot.items.canFind!(i => badges.canFind(i.itemId)))
        return;
    foreach_reverse (n, item; loot.items)
    {
        if (!badges.canFind(item.itemId))
            continue;
        bool[ulong] left;
        foreach (guid, _; loot.owners)
        {
            auto member = world.onlinePlayer(guid);
            if (member !is null && member.map is map && member.storeLoot(item.itemId, item.count, 0, No.sendError) != 0)
                left[guid] = true; // (not here: none for it)
        }
        if (left.length)
            item.allowed = left;
        else
            loot.items = loot.items.remove(n);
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
    static if (isTbc)
    {
        if (loot.rule == LootRule.freeForAll || loot.rule == LootRule.notGroup || loot.find is null)
            return;
        const packet = lootList(loot.target,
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
    import dmangos.protocol.opcodes;
    import dmangos.world.session.packets : ClientGuid;
    import dmangos.world.cluster.replication : Replicator;
    import dmangos.world.character.teleport : moveTo;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.protocol.updatefields;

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
        victim.values.setLevel(1u);
        victim.values.setHealth(30u);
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
