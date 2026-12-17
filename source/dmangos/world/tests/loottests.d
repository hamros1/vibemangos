/**
 * The tests of looting: loot windows, rolls, kill rewards, items stored from loot, and loot across nodes. Moved out of `dmangos.world.character.loothandlers`, which keeps the code.
 */
module dmangos.world.tests.loottests;

version (unittest):

import std.typecons : Flag, No, Yes;
import dmangos.world.core.money : Copper;
import dmangos.world.core.context : WorldContext;
import dmangos.world.core.mapworld : MapWorld;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.character.loot : Loot, LootRule;
import dmangos.world.core.map : Map;
import dmangos.world.session.opcodes : Opcode;
import dmangos.clientversion : isTbc, isWotlk;
import dmangos.protocol.client : ClientOptOutOfLoot;
import dmangos.protocol.loot : lootList;
import dmangos.world.character.corpse : Corpse;
import dmangos.world.data.clientdata : Team;
import dmangos.world.data.database : InstanceChestRecord, InstanceCorpseRecord, PickpocketRecord;
import dmangos.world.character.loothandlers;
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
    auto me = anduin.session.state;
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
    assert(victim.fieldFor(varian.session.state.guid, 0, UNIT_DYNAMIC_FLAGS, flags) == Creature.dynTapped);

    // Varian, beside the corpse, may not loot it.
    varian.write(Opcode.MSG_MOVE_HEARTBEAT, moveTo(Position(-8950, -131.5f, 83.5f)));
    varian.read();
    varian.write(Opcode.CMSG_LOOT, ClientGuid(victim.guid));
    assert(opcodesOf(varian.read()) == [Opcode.SMSG_LOOT_RELEASE_RESPONSE]);

    // Anduin opens it: 10 copper and the jerky.
    anduin.write(Opcode.CMSG_LOOT, ClientGuid(victim.guid));
    auto window = anduin.read();
    assert(opcodesOf(window).canFind(Opcode.SMSG_LOOT_RESPONSE));
    assert(me.values.unitFlags & UnitFlags.looting);
    anduin.write(Opcode.CMSG_LOOT_MONEY, null);
    assert(me.money == money + Copper(10));
    anduin.write(Opcode.CMSG_AUTOSTORE_LOOT_ITEM, ClientLootSlot(0));
    const took = opcodesOf(anduin.read());
    assert(took.canFind(Opcode.SMSG_ITEM_PUSH_RESULT) && took.canFind(Opcode.SMSG_LOOT_REMOVED));
    assert(took.canFind(Opcode.SMSG_LOOT_RELEASE_RESPONSE), "nothing left: the window closes");
    assert(victim.loot is null && victim.fieldFor(me.guid, 0, UNIT_DYNAMIC_FLAGS, victim.values.get!UNIT_DYNAMIC_FLAGS) == 0);
    assert(!(me.values.unitFlags & UnitFlags.looting));
    assert(victim.corpseTimer <= 2 * 60 * 1000, "looted: it goes within two minutes");
}

// A creature that dies of no player's blow (its script's, an escort's) is still the kill of whoever tapped it, unless
// others than players did more than half the work.
unittest
{
    import dmangos.world.combat.unit : Blow, dealDamage, UnitRef;

    foreach (mostlyOthers; [false, true])
    {
        auto db = newDatabase();
        auto context = newCreationContext(db);
        auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
        auto victim = lootableInnkeeper(context);
        auto map = anduin.session.character.map;
        auto me = anduin.session.state;
        dealDamage(map.unit(me.guid), map.unitOf(victim), 1, Blow.spell());
        assert(victim.alive && victim.lootRecipient == me.guid);
        if (mostlyOthers)
            victim.othersDamage = victim.values.maxHealth;
        dealDamage(UnitRef.init, map.unitOf(victim), victim.values.health, Blow.spell());
        assert(!victim.alive);
        assert((victim.loot !is null) == !mostlyOthers && me.values[PLAYER_XP] == (mostlyOthers ? 0 : 50));
    }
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
    first.worldData.loot.creature.add(99, lootRow(itemSword, 100, 0, 1, 1, 0));
    foreach (node; [first, second])
        node.worldData.creatureTemplates.edit(creatureInnkeeper).skinningLootId = 123;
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
    assert(relay.remote.state.inventory.count(itemJerky) == 1 && relay.remote.state.inventory.count(itemSword) == 1);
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
    assert(anduin.session.state.values[PLAYER_XP] == 25 && jaina.session.state.values[PLAYER_XP] == 25);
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
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    context.worldData.loot.item.add(itemJerky, lootRow(itemSword, 100, 0, 1, 1, 0)); // the "clam" holds a sword
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    auto me = cast(PlayerState) anduin.session.state;
    anduin.session.character.storeLoot(itemJerky, 1, 0, No.sendError);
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
    import dmangos.world.character.player : PlayerState;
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
    const state = encodePlayerState(cast(PlayerState) varian.session.state, 0);
    context.leaveWorldForMigration(varian.session.character, 2);
    map.replicaCreated(owner: 2, cell: cellKeyAt(-8945, -132), guid: 9, state);
    assert(context.onlinePlayer(9) is null && map.findObject(9) !is null);
    anduin.read();

    auto victim = lootableInnkeeper(context);
    killIt(anduin, victim, now);
    const me = anduin.session.state;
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
        const remote = jaina.session.state;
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

        corpseNode.worldData.items.edit(itemJerky).details.quality = 2;
        if (!remoteCanUse)
            otherNode.worldData.items.edit(itemJerky).requiredLevel = 10;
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
            assert(relay.remote !is null && jaina.session.character is null);
            relay.remote.update(50.msecs);
            currentMember = successor;
            corpseNode.map(0).replicaCreated(successor.nodeId, cell, remote.guid,
                encodePlayerState(relay.remote.state, 0));
            assert(!opcodesOf(jaina.read()).canFind(Opcode.SMSG_LOOT_START_ROLL), "the original prompt stays open");
        }
        if (scenario == 5)
            moveMember();
        auto roller = currentMember is successor ? relay.remote : jaina.session;
        jaina.write(Opcode.CMSG_LOOT_ROLL, ClientLootRoll(victim.guid, 0, remoteWins ? RollVote.need : RollVote.greed));
        jaina.write(Opcode.CMSG_LOOT_ROLL, ClientLootRoll(victim.guid, 0, RollVote.need));
        assert(loot.rolls.length == 1 && anduin.session.state.inventory.count(itemJerky) == 0
            && roller.state.inventory.count(itemJerky) == 0, "no award before both players vote");

        anduin.write(Opcode.CMSG_LOOT_ROLL, ClientLootRoll(victim.guid, 0, remoteWins ? RollVote.greed : RollVote.need));
        assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_LOOT_ROLL_WON));
        assert(opcodesOf(jaina.read()).canFind(Opcode.SMSG_LOOT_ROLL_WON) == remoteMeetsCondition);
        if (scenario == 6)
        {
            assert(loot.itemInSlot(0).remoteAward == award.roll && !roller.state.inventory.count(itemJerky));
            moveMember();
            roller = relay.remote;
            loot.update();
        }
        assert(loot.rolls.length == 0 && loot.itemInSlot(0).allowed.length == 0);
        assert(anduin.session.state.inventory.count(itemJerky) == (remoteWins ? 0 : 1));
        assert(roller.state.inventory.count(itemJerky) == (remoteWins ? 1 : 0));

        if (remoteWins)
        {
            assert(award.player == 8);
            currentMember.groupRelay.groupLootRollArrived(corpseNode.nodeId, award);
            assert(roller.state.inventory.count(itemJerky) == 1, "a repeated award cannot grant a second item");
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
        first.map(0).replicaCreated(member.nodeId, playerCell, 8, encodePlayerState(jaina.session.state, 0));
        first.worldData.items.edit(itemJerky).details.quality = 2;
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
            assert(jaina.session.state.inventory.count(itemJerky) == 1);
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
        assert(jaina.session.state.inventory.count(itemJerky) == 1 && anduin.session.state.inventory.count(itemJerky) == 0);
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
        corpseNode.worldData.quests.quests[quest.id] = memberNode.worldData.quests.quests[quest.id] = quest;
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
        source.replicaCreated(1, cellKeyAt(start.x, start.y), 8, encodePlayerState(jaina.session.state, 0));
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
        corpseNode.worldData.loot = LootStores.create();
        corpseNode.worldData.loot.creature.add(99, lootRow(itemJerky, -100, 0, 1, 1, 0));
        if (scenario == Scenario.personal)
            corpseNode.worldData.items.edit(itemJerky).flags |= itemFlagMultiDrop;
        if (scenario != Scenario.sharedAlreadyTaken)
            corpseNode.worldData.creatureTemplates.edit(creatureInnkeeper).minLootGold =
                corpseNode.worldData.creatureTemplates.edit(creatureInnkeeper).maxLootGold = 0;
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
            assert(anduin.session.state.inventory.count(itemJerky) == 1);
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
        assert(relay.remote !is null && jaina.session.character is null);
        relay.remote.update(50.msecs);
        assert((bodyOf(jaina.read(), Opcode.SMSG_LOOT_RESPONSE).length != 0) == remoteCanOpen);
        if (scenario == Scenario.abandoned)
            jaina.write(Opcode.CMSG_QUESTLOG_REMOVE_QUEST, [ubyte(0)]);
        jaina.write(Opcode.CMSG_AUTOSTORE_LOOT_ITEM, ClientLootSlot(0));
        const expectedRemote = remoteCanOpen && scenario != Scenario.abandoned ? 1 : 0;
        assert(relay.remote.state.inventory.count(itemJerky) == expectedRemote);
        corpseNode.groupRelay.questLootCheckArrived(1, reply);
        jaina.write(Opcode.CMSG_LOOT, corpse);
        jaina.write(Opcode.CMSG_AUTOSTORE_LOOT_ITEM, ClientLootSlot(0));
        assert(relay.remote.state.inventory.count(itemJerky) == expectedRemote);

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
        encodePlayerState(jaina.session.state, 0));

    GroupLootRoll[] awards, results;
    corpseNode.cluster.sendRemoteGroupLoot = (ushort node, const ref GroupLootRoll message) {
        awards ~= message;
        return true;
    };
    otherNode.cluster.sendRemoteGroupLoot = (ushort node, const ref GroupLootRoll message) {
        results ~= message;
        return true;
    };
    corpseNode.worldData.items.edit(itemJerky).details.quality = 2;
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
    assert(!results.length && !jaina.session.state.inventory.count(itemJerky),
        "the expired award stores nothing when it arrives late");

    const sent = awards.length;
    anduin.write(Opcode.CMSG_LOOT_MASTER_GIVE, assignment);
    assert(awards.length == sent + 1 && awards[$ - 1].roll != awards[0].roll);
    otherNode.groupRelay.groupLootRollArrived(1, awards[$ - 1]);
    assert(results.length == 1 && results[0].stored);
    corpseNode.groupRelay.groupLootRollArrived(2, results[0]);
    assert(jaina.session.state.inventory.count(itemJerky) == 1 && item.allowed.length == 0);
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
            encodePlayerState(jaina.session.state, 0));

        GroupLootRoll[] awards, results;
        corpseNode.cluster.sendRemoteGroupLoot = (ushort node, const ref GroupLootRoll message) {
            awards ~= message;
            return true;
        };
        otherNode.cluster.sendRemoteGroupLoot = (ushort node, const ref GroupLootRoll message) {
            results ~= message;
            return true;
        };
        corpseNode.worldData.items.edit(itemJerky).details.quality = 2;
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
            assert(!jaina.session.state.inventory.count(itemJerky) && !saved);
            assert(item.slotTypeFor(7, loot) == LootSlotType.master, "the master can assign the item again");
        }
        else
        {
            assert(!recorded.error && results[0].stored, "the claim is recorded first: the expiry reads it stored");
            assert(jaina.session.state.inventory.count(itemJerky) == 1 && saved == 1);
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
        encodePlayerState(jaina.session.state, 0));

    GroupLootRoll[] awards;
    corpseNode.cluster.sendRemoteGroupLoot = (ushort node, const ref GroupLootRoll message) {
        awards ~= message;
        return true;
    };
    otherNode.cluster.sendRemoteGroupLoot = (ushort node, const ref GroupLootRoll message) => true;
    corpseNode.worldData.items.edit(itemJerky).details.quality = 2;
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
    assert(!back.session.state.inventory.count(itemJerky));
    recovered.groupRelay.groupLootRollArrived(1, resent);
    assert(results.length == 1 && results[0].stored && db.loadLootAward(key).decided && saved() == 1);
    assert(back.session.state.inventory.count(itemJerky) == 1);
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
            encodePlayerState(jaina.session.state, 0));
        // Online on the same node as the member, but in no group.
        auto varian = loggedIn(otherNode, db, 9, "Varian", nearCorpse);
        corpseNode.map(0).replicaCreated(2, cellKeyAt(nearCorpse.x, nearCorpse.y), 9,
            encodePlayerState(varian.session.state, 0));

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
            corpseNode.worldData.items.edit(itemJerky).details.quality = 2;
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
        assert(results.length == 1 && !results[0].stored && !varian.session.state.inventory.count(itemJerky),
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
        assert(awards.length == 1 && anduin.session.state.inventory.count(itemJerky) == 0,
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
            assert(!results[0].stored && jaina.session.state.inventory.count(itemJerky) == 0);
            assert(item.slotTypeFor(7, loot) == LootSlotType.master, "a failed award leaves the item assignable");
            const error = scenario == Case.full ? LootError.masterInvFull : LootError.masterOther;
            assert(bodyOf(anduin.read(), Opcode.SMSG_LOOT_RESPONSE) == lootError(victim.guid, error).body_);
            if (scenario == Case.full)
            {
                jaina.write(Opcode.CMSG_DESTROYITEM, ClientDestroyItem(inventorySlotBag0, inventorySlotItemStart, 0));
                otherNode.groupRelay.groupLootRollArrived(1, awards[0]);
                assert(results.length == 1 && jaina.session.state.inventory.count(itemJerky) == 0,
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
        assert(anduin.session.state.inventory.count(itemJerky) == (recipient == 7 ? 1 : 0));
        assert(jaina.session.state.inventory.count(itemJerky) == (recipient == 8 ? 1 : 0));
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
            lootNode.editClientData.locks = typeof(lootNode.editClientData.locks).parse(buildDbc(lockFormat, [lockRow]), "Lock.dbc");
            auto spell = testSpell(gather, 33, 26, 0);
            spell.miscValue[0] = 2;
            spell.casting.realPointsPerLevel[0] = 5;
            lootNode.worldData.spells.byId[gather] = spell;
            masterNode.worldData.spells.byId[gather] = spell;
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
        source.replicaCreated(1, cellKeyAt(masterAt.x, masterAt.y), 8, encodePlayerState(jaina.session.state, 0));
        if (recipientIsRemote)
            source.replicaCreated(1, cellKeyAt(start.x, start.y), 9, encodePlayerState(khadgar.session.state, 0));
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
        lootNode.worldData.items.edit(itemJerky).details.quality = 2;

        Loot loot;
        ulong target;
        ubyte[] openChest;
        if (scenario == Scenario.chest)
        {
            enum uint chestEntry = 9002, spawnId = 90002, lootId = 500;
            GameObjectTemplate template_ = {entry: chestEntry, type: GameObjectType.chest, displayId: 2, name: "Chest"};
            template_.data[0] = lock;
            template_.data[1] = lootId;
            lootNode.worldData.gameObjectTemplates[chestEntry] = template_;
            lootNode.worldData.gameObjectSpawns ~= GameObjectSpawn(spawnId, chestEntry, 0, start.x, start.y, start.z);
            lootNode.worldData.loot.gameObject.add(lootId, lootRow(itemJerky, 100, 0, 1, 1, 0));
            auto chest = lootNode.objectFactory.make(lootNode.worldData.gameObjectSpawns[$ - 1]);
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
            assert(khadgar.session.state.inventory.count(itemJerky) == 1 && award.roll == 0);
            continue;
        }
        assert(loot.rule == LootRule.masterLoot && loot.masterStartsRemote && loot.canLoot(8));
        assert(item.slotTypeFor(8, loot) == LootSlotType.master && loot.rolls.length == 0);
        assert(bodyOf(localOpen, Opcode.SMSG_LOOT_MASTER_LIST).length == 0);
        anduin.write(Opcode.CMSG_LOOT_MASTER_GIVE, ClientLootMasterGive(target, 0, 7));
        assert(anduin.session.state.inventory.count(itemJerky) == 0);
        if (scenario == Scenario.localRecipient || scenario == Scenario.remoteRecipient)
        {
            anduin.write(Opcode.CMSG_LOOT_MONEY, null);
            assert(!loot.gold && !loot.lootedForEveryone(), "the item waits for the master after the coins are taken");
        }

        if (scenario == Scenario.chest)
            jaina.write(Opcode.CMSG_CAST_SPELL, openChest);
        else
            jaina.write(Opcode.CMSG_LOOT, ClientGuid(target));
        assert(jaina.session.character is null && relay.remote !is null);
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
            assert(khadgar.session.state.inventory.count(itemJerky) == 0);
            continue;
        }
        jaina.write(Opcode.CMSG_LOOT_MASTER_GIVE, assignment);
        if (recipientIsRemote)
        {
            assert(award.player == 9);
            masterNode.groupRelay.groupLootRollArrived(2, award);
        }
        assert(item.allowed.length == 0);
        assert(anduin.session.state.inventory.count(itemJerky) == 0);
        assert(relay.remote.state.inventory.count(itemJerky) == 0);
        assert(khadgar.session.state.inventory.count(itemJerky) == 1);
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
        foreach (remote; [jaina.session.state, varian.session.state])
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
        with (*corpseNode.worldData.creatureTemplates.edit(creatureInnkeeper))
            minLootGold = maxLootGold = 11;
        const before = anduin.session.state.money, otherBefore = jaina.session.state.money;
        const farBefore = varian.session.state.money;
        killIt(anduin, victim, now);
        assert(victim.loot.remoteMembers.keys == [8UL], "the distant member is outside the loot radius");
        anduin.write(Opcode.CMSG_LOOT, ClientGuid(victim.guid));
        anduin.read();
        jaina.read();
        anduin.write(Opcode.CMSG_LOOT_MONEY, null);
        anduin.write(Opcode.CMSG_LOOT_MONEY, null); // retrying the client request changes nothing
        assert(sent == (delivery == Delivery.offline ? 0 : 1));
        assert(anduin.session.state.money == before + Copper(delivery == Delivery.offline ? 11 : 6));
        assert(jaina.session.state.money == otherBefore + Copper(delivery == Delivery.accepted ? 5 : 0));
        assert(varian.session.state.money == farBefore);
        assert(db.moneySaves[7][0] == anduin.session.state.money.amount);
        if (delivery == Delivery.refused)
        {
            assert(db.pendingLootCoinPlayers() == [8u], "a lost notification keeps the remote share in the database");
            jaina.session.clientGone();
            auto replacement = newCreationContext(db);
            replacement.nodeId = 3;
            replacement.clock = () => now;
            replacement.cluster.sendRemoteLootCoins = (ushort, const ref LootCoinShare) => false;
            jaina = loggedIn(replacement, db, 8, "Jaina", Position(-8945, -132, 83.5f));
            assert(jaina.session.state.money == otherBefore + Copper(5), "the share is paid on entering the world");
            jaina.read();
            now += 1.seconds;
            replacement.update(now);
            assert(jaina.session.state.money == otherBefore + Copper(5));
            assert(!db.pendingLootCoinPlayers().length);
            memberNode = replacement;
        }
        if (delivery != Delivery.offline)
        {
            assert(db.moneySaves[8][0] == jaina.session.state.money.amount);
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
            assert(jaina.session.state.money == otherBefore + Copper(5));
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
    auto purse = context.onlinePlayer(anduin.session.state.guid).state;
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
    assert(anduin.session.state.money == Copper(5) && db.moneySaves[7][0] == 5);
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
        coordinator.map(0).replicaCreated(2, cell, 8, encodePlayerState(jaina.session.state, 0));
        member.map(0).replicaCreated(1, cell, 7, encodePlayerState(anduin.session.state, 0));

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
        coordinator.worldData.creatureTemplates.edit(creatureTrainer).lootId = 99;
        trainer.values.setHealth(0u);
        anduin.session.character.looting.prepareBodyLoot(trainer);
        assert(trainer.loot.currentLooter == 8 && coordinator.groups.of(7).nextLooter == 7);
        assert(trainer.loot.itemInSlot(0).slotTypeFor(7, trainer.loot) == LootSlotType.none);
        assert(trainer.loot.itemInSlot(0).slotTypeFor(8, trainer.loot) == LootSlotType.normal);

        // Jaina cannot put Anduin's first drop in her bag, even by sending its slot directly.
        jaina.write(Opcode.CMSG_LOOT, ClientGuid(first.guid));
        import dmangos.world.character.loothandlers : ClientLootSlot;
        jaina.write(Opcode.CMSG_AUTOSTORE_LOOT_ITEM, ClientLootSlot(0));
        assert(jaina.session.state.inventory.count(itemJerky) == 0 && 7UL in loot.itemInSlot(0).allowed);

        // Anduin clicks the corpse replica and loots on its owner, via the normal migration path.
        auto homeMap = coordinator.map(0);
        homeMap.removeObject(first.guid);
        homeMap.replicaCreated(2, cell, first.guid, encodeState(first, 0));
        anduin.write(Opcode.CMSG_LOOT, ClientGuid(first.guid));
        assert(relay.remote !is null && anduin.session.character is null);
        relay.remote.update(50.msecs);
        assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_LOOT_RESPONSE));
        anduin.write(Opcode.CMSG_AUTOSTORE_LOOT_ITEM, ClientLootSlot(0));
        assert(relay.remote.state.inventory.count(itemJerky) == 1);
        assert(jaina.session.state.inventory.count(itemJerky) == 0 && loot.itemInSlot(0).allowed.length == 0);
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
