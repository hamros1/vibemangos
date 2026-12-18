/**
 * World events a creature's script reports to, the Scourge Invasion's camps too (`CreatureWorldEventHost`,
 * `ScourgeCampHost`).
 * Mixed into `dmangos.world.creatures.scripthost.CreatureScripting`.
 */
module dmangos.world.creatures.scripthost.worldevents;

/// See the module documentation.
mixin template ScriptWorldEvents()
{
    import dmangos.scripting.api;
    import dmangos.world.events.scourgelayout : cultistEngineer, summonerShield;

    void hostZoneUnderAttack(EntityRef attacker)
    {
        if (lore !is null && world_ !is null)
            lore.zoneUnderAttack(world_, me, attacker.guid);
    }

    bool hostDisruptEngineer(EntityRef who)
    {
        auto session = playerSession(who);
        if (me.template_.entry != cultistEngineer || !me.alive || session is null) return false;
        const spell = lore.spellInfo(31315);
        if (spell is null) return false;
        const rune = spell.reagents[0], count = spell.casting.reagentCount[0];
        if (rune <= 0 || !count || session.state.inventory.count(rune) < count) return false;
        if (session.scriptHooks.scriptCast(spell.id, me.guid, true) != ActionResult.ok) return false;
        session.gmActions.takeItem(rune, count);
        if (auto map = world_)
            if (const shield = hostObjectNearby(summonerShield, 3))
                map.removeObject(shield.guid);
        return true;
    }

    long hostInvasionCampaign(out uint generation)
    {
        import dmangos.world.core.context : WorldContext;
        auto context = lore;
        if (context is null || context.invasionHere.invasionLayout is null || world_ is null) return 0;
        const site = context.invasionHere.invasionLayout.nearest(context.invasionHere.invasionLayout.camps, me.spawn.map, me.position);
        if (site is null || !site.present(context.invasionHere.invasion)) return 0;
        generation = context.invasionHere.invasion.zones[site.zone].generation;
        return context.invasionHere.invasion.campaign;
    }

    void hostCampDefeated(long campaign, uint generation)
    {
        import dmangos.world.core.context : WorldContext;
        import dmangos.world.events.scourge : InvasionHost;
        auto context = lore;
        if (!campaign || context is null || context.invasionHere.invasionLayout is null) return;
        const site = context.invasionHere.invasionLayout.nearest(context.invasionHere.invasionLayout.camps, me.spawn.map, me.position);
        if (site is null) return;
        auto event = site.stamp(context.invasionHere.invasion);
        event.campaign = campaign;
        event.generation = generation;
        context.services.call!(InvasionHost.defeated)(event);
    }

    void hostWarEffortHandIn(uint quest, uint resource)
    {
        if (lore !is null)
            lore.warEffortHere.warEffortHandIn(quest, resource);
    }

    void hostWarEffortColossus(uint colossus)
    {
        if (lore !is null)
            lore.warEffortHere.warEffortColossusFell(colossus);
    }

    void hostSunsReachHandIn(uint counter, uint count)
    {
        import dmangos.world.events.sunsreach : sunsReachHandIn;

        if (lore !is null)
            sunsReachHandIn(lore.services, counter, count);
    }

    void hostWintergraspKill(EntityRef killer)
    {
        enum float nearTheKill = 40;

        auto slayer = playerSession(killer);
        if (!isWotlk || slayer is null || world_ is null)
            return;
        foreach (unit; world_.playersNear(me.position, nearTheKill))
            if (auto ally = playerSession(EntityRef(unit.combatGuid)))
                if (ally.zonePvp.team == slayer.zonePvp.team && ally.honor.honorableKilled !is null)
                    ally.honor.honorableKilled();
    }
}
