/**
 * What the GM command handlers do to players, shared by the handler groups
 * (`gmstaff`, `gmworld`, `gmadmin`, `gmdebug`): levels, speeds, spells,
 * skills, items, saving, teleports, and messages to everyone. Mixed into
 * `dmangos.world.character.Character`; a handler calls them on the session of
 * the player it acts on.
 */
module dmangos.world.gm.actions;

import std.typecons : Flag, No, Yes;

import dmangos.clientversion : isWotlk;
import dmangos.protocol.movement : MoveOrder, movementOrder;
import dmangos.protocol.packet : Packet;
import dmangos.world.character.records : SaveOccasion;
import dmangos.world.character.talenthandlers : Talents;

/// See the module documentation.
final class GmActions
{
    import dmangos.world.character.itemhandlers : Bags;
    import dmangos.world.gm.gmsession : GmSession;
    import dmangos.world.character.moveorders : MoveOrders;
    import dmangos.world.session.movementhandlers : PlayerMovement;
    import dmangos.world.creatures.pethandlers : Pets;
    import dmangos.world.character.roles : peer, PlayerInWorld;
    import dmangos.world.character : Character;
    import dmangos.world.core.context : WorldContext;
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    import dmangos.world.social.group : Groups;
    import dmangos.world.session : Handles, WorldState;
    import dmangos.bytes;

    private PlayerInWorld me;
    private Character character; // the whole player, for what takes it
    // The player's other parts it calls (`handPeers`).
    @peer private
    {
        Bags bags;
        GmSession gmSession;
        MoveOrders moveOrders;
        PlayerMovement movement;
        Pets pets;
    }

    // What it uses of the world, handed at construction.
    private WorldContext context;
    private WorldEnvironment env;
    private Groups groups;
    private Talents talents; // the player's (3.3.5a: told of a level)

    ///
    this(Character me, WorldContext context, WorldEnvironment env, Groups groups,
        Talents talents)
    {
        this.me = me;
        this.character = me;
        this.context = context;
        this.env = env;
        this.groups = groups;
        this.talents = talents;
    }

    import dmangos.bytes : ByteWriter;
    import dmangos.world.social.group : GroupUpdate;
    import dmangos.world.core.map : packetBody;
    import dmangos.world.objects.movement : MovementInfo, MoveType;
    import dmangos.protocol.opcodes;
    import dmangos.world.session.packets;
    import dmangos.world.character.playercreate : NewSkill, NewSpell;
    import dmangos.protocol.chat : chatPacket;
    import dmangos.protocol.updatefields;

package(dmangos.world):
    /// The player at `level`: the new level's stats, `SMSG_LEVELUP_INFO`, and the group told.
    package(dmangos.world) void applyLevel(uint level)
    {
        const changed = level != me.state.level;
        const skillsBefore = me.state.skillList();
        const info = me.state.changeLevel(level, env.worldData, env.clientData);
        saveSkillsChanged(skillsBefore); // the level's new skill caps (weapons, Defense) kept past a relog
        if (changed)
            me.state.restartLevelTime(me.secondsInWorld()); // the time played at this level starts again
        me.send(info);
        if (changed)
            levelRewardLetter(level);
        me.flushPlayerChanges();
        static if (isWotlk)
            talents.sendTalentsInfo(); // the points the level brought (3.3.5a's frame reads them only there)
        pets.ownerLevelChanged();
        if (auto group = groups.of(me.state.guid))
            group.updatePlayerOutOfRange(character, GroupUpdate.level | GroupUpdate.currentHealth | GroupUpdate.maxHealth
                | GroupUpdate.powerType);
    }

    /**
     * At a new level, the letter `mail_level_reward` has for it and the player's race (`Player::GiveLevel`). Only
     * a template the client knows is sent (`ObjectMgr::LoadMailLevelRewards` drops the others): the rows of the
     * classic database are TBC's riding letters, which a 1.12 client has no template for.
     */
    void levelRewardLetter(uint level)
    {
        const raceMask = 1u << (me.state.race - 1);
        foreach (const ref reward; env.worldData.levelRewardMails.get(level, null))
            if ((reward.raceMask & raceMask) && env.clientData.mailTemplates.lookup(reward.mailTemplate) !is null)
            {
                context.templateLetter(reward.mailTemplate, reward.sender, me.state.lowGuid);
                break; // one letter a level (`GetMailLevelReward`)
            }
    }

    /// `.modify speed`: the run, swim and run-back speeds; the player is told with
    /// forced changes, those around it with moves. Swimming backwards keeps its speed.
    package void applySpeed(float speed)
    {
        me.state.speeds[MoveType.run] = speed;
        me.state.speeds[MoveType.swim] = speed;
        me.state.speeds[MoveType.runBack] = speed;
        import dmangos.protocol.movement : forceSpeedChange, speedSet;

        foreach (type; [MoveType.run, MoveType.swim, MoveType.runBack])
            me.deliver(forceSpeedChange(type, me.state.guid, moveOrders.counter++, speed));
        if (!me.transferring)
            foreach (type; [MoveType.run, MoveType.swim, MoveType.runBack])
            {
                MovementInfo now = me.state.movement;
                now.time = me.serverTime();
                me.map.sendToWatchers(character, speedSet(type, me.state.guid, now, speed));
            }
        movement.resetMovementCheck();
    }

    /// An order that only names the player: root, unroot, water walk, land walk.
    package(dmangos.world) void sendMovementOrder(MoveOrder order)
    {
        me.deliver(movementOrder(order, me.state.guid, moveOrders.counter++));
    }

    /// The rows of the skills not as they were `before` (`skillList`'s: id, value, maximum) saved.
    void saveSkillsChanged(const uint[3][] before)
    {
        import std.algorithm.searching : canFind;

        foreach (skill; me.state.skillList())
            if (!before.canFind(skill))
            {
                env.worldDatabase.saveSkill(me.state.lowGuid, skill[0], skill[1], skill[2]);
                me.state.recordSkillRow(NewSkill(skill[0], skill[1], skill[2]));
            }
    }

    /// A skill's value and maximum set, and its row saved; a maximum of 0 removes the skill.
    package(dmangos.world) bool applySkill(uint skill, ushort value, ushort maximum)
    {
        if (!me.state.setSkill(skill, value, maximum))
            return false;
        me.flushPlayerChanges();
        env.worldDatabase.saveSkill(me.state.lowGuid, skill, value, maximum);
        me.state.recordSkillRow(NewSkill(skill, value, maximum));
        return true;
    }

    /**
     * An item given: `count` of `entry` carried, onto stacks first, then into free slots; as many as the item's
     * limit and the room allow. Returns how many were given. The client's line (`SMSG_ITEM_PUSH_RESULT`) is a
     * GM's gift by default ("You create"); a quest's item is `received` and not `created`, a spell's both.
     */
    package(dmangos.world) uint giveItem(uint entry, uint count, Flag!"received" received = No.received,
        Flag!"created" created = Yes.created, Flag!"showInChat" showInChat = Yes.showInChat, ulong creator = 0)
    {
        import dmangos.world.character.inventory : InventoryResult, ItemPosCount;
        import dmangos.world.core.defines : nullBag, nullSlot;

        ItemPosCount[] dest;
        uint noSpace;
        if (me.state.inventory.canStoreNew(nullBag, nullSlot, dest, entry, count, &noSpace) != InventoryResult.ok)
            count -= noSpace; // what fits is still placed in `dest`
        if (count == 0 || dest.length == 0)
            return 0;
        auto item = me.state.inventory.storeNew(dest, entry, creator: creator);
        if (item is null)
            return 0;
        bags.sendNewItem(item, count, received, created, showInChat);
        me.flushInventory();
        return count;
    }

    /// Takes up to `count` of `entry` away, the backpack first. Returns how many.
    package(dmangos.world) uint takeItem(uint entry, uint count)
    {
        const left = me.state.inventory.destroyCount(entry, count);
        me.flushInventory();
        return count - left;
    }

    /// The player saved, as far as this server saves.
    package(dmangos.world) void savePlayer()
    {
        const progress = me.state.progress(me.secondsInWorld());
        env.worldDatabase.saveProgress(progress);
        savePlayerDetails();
        if (env.settings.cluster.enabled)
            pets.checkpointPet();
        pets.checkpointSummons();
        character.saveTimer.reset();
        character.progressSaveTimer.reset();
    }

    /// The separate player records needed for a periodic save or a handoff.
    package(dmangos.world) void savePlayerDetails()
    {
        gmSession.checkpointGmSession(full: true);
        if (character.savedUnread)
            return; // what is in memory lacks records it could not read: the saved ones stay (`readSaved`)
        character.saveRecords(SaveOccasion.periodic);
    }

    /// A system message to everyone in the world.
    package void sendWorldText(string text)
    {
        toEveryone(chatPacket(ChatType.CHAT_MSG_SYSTEM, Language.LANG_UNIVERSAL, 0, text));
    }

    /// A system message to staff announcement recipients.
    package void sendGmWorldText(string text)
    {
        context.toEveryone(chatPacket(ChatType.CHAT_MSG_SYSTEM, Language.LANG_UNIVERSAL, 0,
            text), true);
    }

    /// `SMSG_AREA_TRIGGER_MESSAGE` to everyone, in the middle of the screen.
    package void sendWorldWideScreenText(string text)
    {
        toEveryone(imported!"dmangos.protocol.packet".packet(ServerAreaTriggerMessage(text)));
    }

    /// Sends a body to everyone in the world, on every node.
    package void toEveryone(Opcode opcode, const(ubyte)[] body_)
    {
        context.toEveryone(opcode, body_);
    }

    /// ditto, a packet of `dmangos.protocol`
    package void toEveryone(const Packet packet)
    {
        context.toEveryone(packet);
    }
}
