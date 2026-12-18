/**
 * Who and what a creature's script finds near it (`CreatureSearchHost`).
 * Mixed into `dmangos.world.creatures.scripthost.CreatureScripting`.
 */
module dmangos.world.creatures.scripthost.search;

/// See the module documentation.
mixin template ScriptSearch()
{
    import dmangos.scripting.api;

    EntityRef hostCreatureNearby(uint entry, float range)
    {
        if (world_ is null)
            return EntityRef.init;
        foreach (other; world_.creaturesNear(me.position, range))
            if (other !is me && other.spawn.entry == entry && other.alive)
                return EntityRef(other.guid);
        return EntityRef.init;
    }

    EntityRef hostObjectNearby(uint entry, float range)
    {
        if (world_ is null || lore is null)
            return EntityRef.init;
        return EntityRef(lore.objectScripts.gameObjectNear(world_, me.position, entry, range));
    }

    size_t hostPlayersNearby(float range, EntityRef[] found)
    {
        if (world_ is null)
            return 0;
        size_t n;
        foreach (player; world_.playersNear(me.position, range))
            if (n < found.length && player.alive && !player.untouchable)
                found[n++] = EntityRef(player.combatGuid);
        return n;
    }

    size_t hostObjectsNearby(uint entry, float range, EntityRef[] found)
    {
        import dmangos.world.objects.gameobject : GameObject;

        if (world_ is null)
            return 0;
        size_t n;
        foreach (o; world_.objectsNear(me.position, range))
            if (auto g = cast(GameObject) o)
                if (n < found.length && g.template_.entry == entry && g.position.distanceSq(me.position) <= range * range)
                    found[n++] = EntityRef(g.guid);
        return n;
    }

    bool hostGroupNear(EntityRef player, float range)
    {
        if (world_ is null || lore is null)
            return false;
        foreach (other; world_.playersNear(me.position, range))
            if (other.combatGuid != player.guid && other.alive && lore.sameGroup(player.guid, other.combatGuid))
                return true;
        return false;
    }

    size_t hostCreaturesNearby(uint entry, float range, EntityRef[] found)
    {
        if (world_ is null)
            return 0;
        size_t n;
        foreach (other; world_.creaturesNear(me.position, range))
            if (n < found.length && other !is me && other.spawn.entry == entry && other.alive)
                found[n++] = EntityRef(other.guid);
        return n;
    }

    EntityRef hostPlayerNearby(float range)
    {
        if (world_ is null)
            return EntityRef.init;
        const here = me.position;
        UnitRef best;
        float bestDistance = float.infinity;
        foreach (player; world_.playersNear(here, range))
        {
            if (!player.alive || player.untouchable)
                continue;
            Position at;
            if (!world_.positionOf(player.combatGuid, at))
                continue;
            const d = at.distanceSq(here);
            if (d < bestDistance)
            {
                bestDistance = d;
                best = player;
            }
        }
        return best ? EntityRef(best.combatGuid) : EntityRef.init;
    }

    size_t hostPlayersNear(float range, EntityRef[] into)
    {
        if (world_ is null)
            return 0;
        size_t n;
        foreach (p; world_.playersNear(me.position, range))
            if (p.alive && n < into.length)
                into[n++] = EntityRef(p.combatGuid);
        return n;
    }

    bool hostGameEventActive(uint id, bool holiday)
    {
        if (lore is null || lore.worldData.npcs is null)
            return false;
        const conditions = lore.worldData.npcs.conditions;
        auto active = holiday ? conditions.holidayActive : conditions.eventActive;
        return active !is null && active(id);
    }
}
