/**
 * Players, as a creature's script deals with them: quests, gossip, items, money (`CreaturePlayerHost`).
 * Mixed into `dmangos.world.creatures.scripthost.CreatureScripting`.
 */
module dmangos.world.creatures.scripthost.players;

/// See the module documentation.
mixin template ScriptPlayers()
{
    import dmangos.scripting.api;
    import dmangos.scripting.api : MenuOption, QuestProgress;

    void hostTemplateLetter(EntityRef player, uint mailTemplate, uint delaySeconds)
    {
        if (lore !is null)
            if (auto session = playerSession(player))
                lore.templateLetter(mailTemplate, me.template_.entry, session.state.lowGuid, 0, delaySeconds);
    }

    QuestProgress hostQuestStatus(EntityRef player, uint quest)
    {
        if (world_ !is null)
            if (auto other = world_.unit(player.guid))
                return other.questStatusOf(quest);
        return QuestProgress.none;
    }

    void hostSendGossip(EntityRef player, uint textId, const(MenuOption)[] options, bool withQuests)
    {
        if (world_ !is null)
            if (auto other = world_.unit(player.guid))
                other.showScriptGossip(me.guid, textId, options, withQuests);
    }

    void hostQuestEvent(EntityRef player, uint quest)
    {
        if (world_ !is null)
            if (auto other = world_.unit(player.guid))
                other.questEventHappened(quest);
    }

    void hostFailQuest(EntityRef player, uint quest)
    {
        if (world_ !is null)
            if (auto other = world_.unit(player.guid))
                other.questFailedBy(quest);
    }

    void hostGossipMenu(EntityRef player, uint menu)
    {
        if (world_ !is null)
            if (auto other = world_.unit(player.guid))
                other.showGossip(me.guid, menu);
    }

    void hostCloseGossip(EntityRef player)
    {
        if (world_ !is null)
            if (auto other = world_.unit(player.guid))
                other.closeGossip();
    }

    ActionResult hostTeleportPlayer(EntityRef who, Location at)
    {
        import dmangos.world.combat.unit : UnitKind;

        auto map = world_;
        if (map is null)
            return ActionResult.notHere;
        auto unit = world_.unit(who.guid);
        if (unit.kind == UnitKind.creature && unit.creature !is null)
        {
            // A creature here is put there at once, as its own `hostTeleport` puts itself (Soccothrates's felfires).
            import dmangos.world.creatures.motion : stopMoving;
            import dmangos.protocol.movement : monsterStop;

            auto other = unit.creature;
            stopMoving(other, map);
            other.movement.position = Position(at.x, at.y, at.z, at.orientation);
            map.sendToObservers(other.guid, monsterStop(other.guid, other.position, other.spline.id));
            map.objectRelocated(other);
            return ActionResult.ok;
        }
        if (unit.kind != UnitKind.player)
            return ActionResult.notHere;
        unit.session.spellTeleport(map.id, Position(at.x, at.y, at.z, at.orientation));
        return ActionResult.ok;
    }

    void hostKillCredit(EntityRef player, uint entry)
    {
        if (world_ !is null)
            if (auto other = world_.unit(player.guid))
                other.killCreditFrom(entry, me.guid);
    }

    void hostGroupKillCredit(EntityRef player, uint entry)
    {
        if (world_ is null || lore is null)
            return;
        if (auto leader = world_.unit(player.guid))
            leader.killCreditFrom(entry, me.guid);
        foreach (other; world_.playersNear(me.position, 100))
            if (other.combatGuid != player.guid && other.alive && lore.sameGroup(player.guid, other.combatGuid))
                other.killCreditFrom(entry, me.guid);
    }

    void hostGroupFailQuest(EntityRef player, uint quest)
    {
        if (world_ is null || lore is null)
            return;
        if (auto leader = world_.unit(player.guid))
            leader.questFailedBy(quest);
        foreach (other; world_.playersNear(me.position, 100))
            if (other.combatGuid != player.guid && other.alive && lore.sameGroup(player.guid, other.combatGuid))
                other.questFailedBy(quest);
    }

    void hostGroupQuestEvent(EntityRef player, uint quest)
    {
        if (world_ is null || lore is null)
            return;
        if (auto leader = world_.unit(player.guid))
            leader.questEventHappened(quest);
        foreach (other; world_.playersNear(me.position, 100))
            if (other.combatGuid != player.guid && other.alive && lore.sameGroup(player.guid, other.combatGuid))
                other.questEventHappened(quest);
    }

    uint hostItemCount(EntityRef player, uint item)
    {
        import dmangos.world.combat.unit : UnitKind;

        auto unit = world_ is null ? UnitRef.init : world_.unit(player.guid);
        if (!unit || unit.kind != UnitKind.player || unit.session.state is null)
            return 0;
        return unit.session.state.inventory.count(item);
    }

    uint hostGiveItem(EntityRef player, uint item, uint count)
    {
        import dmangos.world.combat.unit : UnitKind;

        auto unit = world_ is null ? UnitRef.init : world_.unit(player.guid);
        if (!unit || unit.kind != UnitKind.player || unit.session.state is null || count == 0)
            return 0;
        return unit.session.scriptHooks.giveItem(item, count);
    }

    uint hostTakeItem(EntityRef player, uint item, uint count)
    {
        auto session = playerSession(player);
        return session is null || !count ? 0 : session.gmActions.takeItem(item, count);
    }

    /// The session of a player on its map; null if `who` is no player here.
    private auto playerSession(EntityRef who)
    {
        import dmangos.world.combat.unit : UnitKind;

        if (world_ is null || !who.isPlayer)
            return null;
        auto unit = world_.unit(who.guid);
        return unit && unit.kind == UnitKind.player && unit.session.state !is null ? unit.session : null;
    }

    uint hostSkillOf(EntityRef player, uint skill)
    {
        auto session = playerSession(player);
        return session is null ? 0 : session.state.skillValue(skill)[0];
    }

    bool hostKnowsSpell(EntityRef player, uint spell)
    {
        auto session = playerSession(player);
        return session !is null && session.state.knowsSpell(spell);
    }

    Standing hostStandingOf(EntityRef player, uint faction)
    {
        auto session = playerSession(player);
        return session is null || session.state.reputation is null ? Standing.hated
            : cast(Standing) session.state.reputation.rankWith(faction);
    }

    bool hostWearsItemNeeding(EntityRef player, uint spell)
    {
        auto session = playerSession(player);
        return session !is null && session.scriptHooks.wearsItemNeeding(spell);
    }

    bool hostTakeMoney(EntityRef player, uint copper)
    {
        auto session = playerSession(player);
        return session !is null && session.scriptHooks.takeMoney(copper);
    }

    void hostUnlearnSpell(EntityRef player, uint spell)
    {
        if (auto session = playerSession(player))
            session.scriptHooks.unlearnSpecialization(spell);
    }

    void hostOpenWindow(EntityRef player, NpcWindow window)
    {
        if (auto session = playerSession(player))
            session.scriptHooks.openWindow(me.guid, window);
    }

    void hostLearnTitle(EntityRef player, uint title)
    {
        if (auto session = playerSession(player))
            if (const row = session.env.clientData.charTitles.lookup(title))
                session.honor.learnTitle(row.bitIndex);
    }
}
