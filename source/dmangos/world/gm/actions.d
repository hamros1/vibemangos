/**
 * What the GM command handlers do to players, shared by the handler groups
 * (`gmstaff`, `gmworld`, `gmadmin`, `gmdebug`): levels, speeds, spells,
 * skills, items, saving, teleports, and messages to everyone. Mixed into
 * `dmangos.world.character.Character`; a handler calls them on the session of
 * the player it acts on.
 */
module dmangos.world.gm.actions;

/// See the module documentation.
final class GmActions
{
    import dmangos.world.character : Character;
    import dmangos.world.core.context : WorldContext;
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    import dmangos.world.social.group : Groups;
    import dmangos.world.session : Handles, WorldState;
    import dmangos.bytes;

    private Character me;

    // What it uses of the world, handed at construction.
    private WorldContext context;
    private WorldEnvironment env;
    private Groups groups;
    private imported!"dmangos.world.character.talenthandlers".Talents talents; // the player's (3.3.5a: told of a level)

    ///
    this(Character me, WorldContext context, WorldEnvironment env, Groups groups,
        imported!"dmangos.world.character.talenthandlers".Talents talents)
    {
        this.me = me;
        this.context = context;
        this.env = env;
        this.groups = groups;
        this.talents = talents;
    }

    import dmangos.bytes : ByteWriter;
    import dmangos.world.social.group : GroupUpdate;
    import dmangos.world.core.map : packetBody;
    import dmangos.world.objects.movement : MovementInfo, MoveType;
    import dmangos.world.session.opcodes;
    import dmangos.world.session.packets;
    import dmangos.world.character.playercreate : NewSkill, NewSpell;
    import dmangos.protocol.chat : chatPacket;
    import dmangos.world.objects.updatefields;

package(dmangos.world):
    /// The player at `level`: the new level's stats, `SMSG_LEVELUP_INFO`, and the group told.
    package(dmangos.world) void applyLevel(uint level)
    {
        const changed = level != me.player.data.level;
        const info = me.player.changeLevel(level, env.worldData, env.clientData);
        if (changed)
            me.player.restartLevelTime(me.secondsInWorld()); // the time played at this level starts again
        me.send(info);
        if (changed)
            levelRewardLetter(level);
        me.flushPlayerChanges();
        static if (imported!"dmangos.clientversion".isWotlk)
            talents.sendTalentsInfo(); // the points the level brought (3.3.5a's frame reads them only there)
        me.pets.ownerLevelChanged();
        if (auto group = groups.of(me.player.guid))
            group.updatePlayerOutOfRange(me, GroupUpdate.level | GroupUpdate.currentHealth | GroupUpdate.maxHealth
                | GroupUpdate.powerType);
    }

    /**
     * At a new level, the letter `mail_level_reward` has for it and the player's race (`Player::GiveLevel`). Only
     * a template the client knows is sent (`ObjectMgr::LoadMailLevelRewards` drops the others): the rows of the
     * classic database are TBC's riding letters, which a 1.12 client has no template for.
     */
    void levelRewardLetter(uint level)
    {
        const raceMask = 1u << (me.player.data.race - 1);
        foreach (const ref reward; env.worldData.levelRewardMails.get(level, null))
            if ((reward.raceMask & raceMask) && env.clientData.mailTemplates.lookup(reward.mailTemplate) !is null)
            {
                context.templateLetter(reward.mailTemplate, reward.sender, me.player.data.guid);
                break; // one letter a level (`GetMailLevelReward`)
            }
    }

    /// `.modify speed`: the run, swim and run-back speeds; the player is told with
    /// forced changes, those around it with moves. Swimming backwards keeps its speed.
    package void applySpeed(float speed)
    {
        me.player.speeds[MoveType.run] = speed;
        me.player.speeds[MoveType.swim] = speed;
        me.player.speeds[MoveType.runBack] = speed;
        import dmangos.protocol.movement : forceSpeedChange, speedSet;

        foreach (type; [MoveType.run, MoveType.swim, MoveType.runBack])
            me.deliver(forceSpeedChange(type, me.player.guid, me.moveOrders.counter++, speed));
        if (!me.transferring)
            foreach (type; [MoveType.run, MoveType.swim, MoveType.runBack])
            {
                MovementInfo now = me.player.movement;
                now.time = me.serverTime();
                me.map.sendToWatchers(me, speedSet(type, me.player.guid, now, speed));
            }
        me.movement.resetMovementCheck();
    }

    /// An order that only names the player: root, unroot, water walk, land walk.
    package(dmangos.world) void sendMovementOrder(imported!"dmangos.protocol.movement".MoveOrder order)
    {
        me.deliver(imported!"dmangos.protocol.movement".movementOrder(order, me.player.guid, me.moveOrders.counter++));
    }

    /// A spell learned by a GM's command: the spellbook, `SMSG_LEARNED_SPELL`, and `character_spell`.
    package(dmangos.world) bool learn(uint spell)
    {
        if (me.player.knowsSpell(spell) || env.worldData.spells.spell(spell) is null)
            return false;
        me.player.spells ~= spell;
        me.send(ServerLearnedSpell(spell));
        env.worldDatabase.saveSpell(me.player.data.guid, spell, true, false);
        me.player.recordSpellRow(NewSpell(spell, true, false));
        // A primary profession takes one of the free slots, while there is one (`Player::learnSpell`).
        const free = me.player.values.get!PLAYER_CHARACTER_POINTS2;
        if (free && me.npcs.isPrimaryProfessionFirstRank(spell))
            me.player.values.set!PLAYER_CHARACTER_POINTS2(free - 1);
        return true;
    }

    /// A spell forgotten. A spell taught by default comes back at the next login.
    package(dmangos.world) bool unlearn(uint spell)
    {
        import std.algorithm.mutation : remove;

        if (!me.player.knowsSpell(spell))
            return false;
        me.player.spells = me.player.spells.remove!(id => id == spell);
        me.send(ServerRemovedSpell(cast(ushort) spell));
        env.worldDatabase.deleteSpell(me.player.data.guid, spell);
        me.player.forgetSpellRow(spell);
        // A primary profession forgotten gives its slot back, up to the most (`Player::removeSpell`).
        if (me.npcs.isPrimaryProfessionFirstRank(spell))
        {
            const settings = context.creationSettings;
            const most = cast(uint) me.security < settings.gmIgnoreMaxPrimarySkills ? settings.maxPrimaryTradeSkill : 10;
            const free = me.player.values.get!PLAYER_CHARACTER_POINTS2 + 1;
            if (free <= most)
                me.player.values.set!PLAYER_CHARACTER_POINTS2(free);
        }
        return true;
    }

    /// A skill's value and maximum set, and its row saved; a maximum of 0 removes the skill.
    package(dmangos.world) bool applySkill(uint skill, ushort value, ushort maximum)
    {
        if (!me.player.setSkill(skill, value, maximum))
            return false;
        me.flushPlayerChanges();
        env.worldDatabase.saveSkill(me.player.data.guid, skill, value, maximum);
        me.player.recordSkillRow(NewSkill(skill, value, maximum));
        return true;
    }

    /**
     * An item given: `count` of `entry` carried, onto stacks first, then into free slots; as many as the item's
     * limit and the room allow. Returns how many were given. The client's line (`SMSG_ITEM_PUSH_RESULT`) is a
     * GM's gift by default ("You create"); a quest's item is `received` and not `created`, a spell's both.
     */
    package(dmangos.world) uint giveItem(uint entry, uint count, bool received = false, bool created = true, bool showInChat = true,
        ulong creator = 0)
    {
        import dmangos.world.character.inventory : InventoryResult, ItemPosCount;
        import dmangos.world.core.defines : nullBag, nullSlot;

        ItemPosCount[] dest;
        uint noSpace;
        if (me.player.inventory.canStoreNew(nullBag, nullSlot, dest, entry, count, &noSpace) != InventoryResult.ok)
            count -= noSpace; // what fits is still placed in `dest`
        if (count == 0 || dest.length == 0)
            return 0;
        auto item = me.player.inventory.storeNew(dest, entry, creator: creator);
        if (item is null)
            return 0;
        me.bags.sendNewItem(item, count, received, created, showInChat);
        me.flushInventory();
        return count;
    }

    /// Takes up to `count` of `entry` away, the backpack first. Returns how many.
    package(dmangos.world) uint takeItem(uint entry, uint count)
    {
        const left = me.player.inventory.destroyCount(entry, count);
        me.flushInventory();
        return count - left;
    }

    /// The player saved, as far as this server saves.
    package(dmangos.world) void savePlayer()
    {
        const progress = me.player.progress(me.secondsInWorld());
        env.worldDatabase.saveProgress(progress);
        savePlayerDetails();
        if (env.settings.cluster.enabled)
            me.pets.checkpointPet();
        me.pets.checkpointSummons();
        me.saveTimer.reset();
        me.progressSaveTimer.reset();
    }

    /// The separate player records needed for a periodic save or a handoff.
    package(dmangos.world) void savePlayerDetails()
    {
        me.gmSession.checkpointGmSession(true);
        if (me.savedUnread)
            return; // what is in memory lacks records it could not read: the saved ones stay (`readSaved`)
        me.saveRecords(imported!"dmangos.world.character.records".SaveOccasion.periodic);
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
    package void toEveryone(const imported!"dmangos.protocol.packet".Packet packet)
    {
        context.toEveryone(packet);
    }
}
