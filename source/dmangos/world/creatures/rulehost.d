/// What a script that lives by the database's rules (`dmangos.scripting.ruledriven`) asks of its creature. Mixed into
/// `dmangos.world.creatures.ai.CreatureAI`, beside `CreatureScripting`.
module dmangos.world.creatures.rulehost;

/// See the module documentation.
mixin template RuleHosting()
{
    import dmangos.scripting.api : EntityRef;
    import dmangos.scripting.rulebook : RuleBook;

    RuleBook hostRules()
    {
        return lore is null ? null : lore.worldData.creatureRules;
    }

    EntityRef hostWoundedFriend(float range, uint percent)
    {
        bool selectedChannelTarget;
        if (world_ is null || percent >= 100)
            return EntityRef.init;
        return EntityRef(lowestHpFriendly(range, 99 - percent, percent: true, null, selectedChannelTarget));
    }

    uint hostTemplateNpcFlags()
    {
        return me.template_.npcFlags;
    }

    void hostCallForHelp(float range)
    {
        if (world_ !is null)
            scriptCallForHelp(range);
    }

    bool hostFlee()
    {
        return world_ !is null && scriptFlee();
    }

    void hostNoticePlayers(EntityRef creature)
    {
        auto who = world_ is null ? null : world_.creatureAt(creature.guid);
        if (who !is null && who.ai !is null)
            who.ai.noticePlayersNear();
    }

    /// Each living player near, as if they came into sight.
    package(dmangos.world) void noticePlayersNear()
    {
        import dmangos.world.core.map : Map;

        if (inCombat_ || evadingHome || me.map is null)
            return;
        foreach (player; me.map.playersNear(me.position, Map.noticeDistance))
            if (me.alive && !inCombat_ && player.alive)
                moveInLineOfSight(player);
    }
}
