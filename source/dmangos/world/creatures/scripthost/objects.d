/**
 * The creatures and game objects a script brings, sends away and uses (`CreatureSummonHost`,
 * `CreatureObjectHost`).
 * Mixed into `dmangos.world.creatures.scripthost.CreatureScripting`.
 */
module dmangos.world.creatures.scripthost.objects;

/// See the module documentation.
mixin template ScriptObjects()
{
    import dmangos.scripting.api;

    EntityRef hostSummon(uint entry, Location at, uint despawnMs, EntityRef attack)
    {
        import dmangos.world.creatures.creature : TempSpawnType;

        if (lore is null || world_ is null)
            return EntityRef.init;
        auto summoned = lore.summon(world_, entry, Position(at.x, at.y, at.z, at.orientation),
            despawnMs ? TempSpawnType.timedOutOfCombatOrDead : TempSpawnType.dead, despawnMs, me.guid);
        if (summoned is null)
            return EntityRef.init;
        if (attack)
            if (auto victim = world_.unit(attack.guid))
                summoned.ai.attackStart(victim);
        return EntityRef(summoned.guid);
    }

    ActionResult hostDespawnOther(EntityRef creature, uint delayMs)
    {
        if (creature.guid == me.guid)
            scriptDespawn(delayMs);
        else if (auto other = world_ is null ? null : world_.creatureAt(creature.guid))
            other.ai.despawnFor(delayMs);
        else
            return ActionResult.notHere;
        return ActionResult.ok;
    }

    uint hostRespawnObjectsNear(uint entry, float range, uint seconds)
    {
        if (world_ is null || lore is null)
            return 0;
        const at = me.position;
        return lore.respawnObjectsNear(world_, entry, Location(at.x, at.y, at.z), range, seconds);
    }

    ActionResult hostUseObject(EntityRef object)
    {
        if (world_ is null || lore is null)
            return ActionResult.notHere;
        return lore.objectScripts.useGameObject(world_, object.guid);
    }

    bool hostObjectActive(EntityRef object)
    {
        import dmangos.world.objects.gameobject : GoLootState, goStateReady;

        auto go = world_ is null ? null : world_.gameObjectAt(object.guid);
        return go !is null && go.lootState == GoLootState.activated && go.goState != goStateReady;
    }

    ActionResult hostResetObject(EntityRef object)
    {
        import dmangos.world.objects.gameobject : GoLootState;

        auto go = world_ is null ? null : world_.gameObjectAt(object.guid);
        if (go is null)
            return ActionResult.notHere;
        if (go.lootState == GoLootState.activated)
        {
            go.restoreTimer = 1; // (its time up at its next tick)
            world_.wake(go.guid);
        }
        return ActionResult.ok;
    }

    void hostPlaceObject(uint entry, Location at, uint seconds)
    {
        import dmangos.world.objects.movement : Position;

        if (world_ !is null && lore !is null)
            lore.placeWildGameObject(world_, entry, Position(at.x, at.y, at.z, at.orientation), seconds);
    }

    ActionResult hostUseUpObject(EntityRef object)
    {
        import dmangos.protocol.gameobject : gameObjectAnimation;

        auto go = world_ is null ? null : world_.gameObjectAt(object.guid);
        if (go is null)
            return ActionResult.notHere;
        world_.sendToObservers(go.guid, gameObjectAnimation(go.guid, 0));
        world_.gameObjectUsedUp(go);
        return ActionResult.ok;
    }

    ActionResult hostObjectUsable(EntityRef object, bool usable)
    {
        import dmangos.protocol.updatefields : GAMEOBJECT_FLAGS;

        enum uint goFlagNoInteract = 0x10;
        auto go = world_ is null ? null : world_.gameObjectAt(object.guid);
        if (go is null)
            return ActionResult.notHere;
        const flags = go.values.get!GAMEOBJECT_FLAGS;
        go.values.set!GAMEOBJECT_FLAGS(usable ? flags & ~goFlagNoInteract : flags | goFlagNoInteract);
        world_.flushGameObject(go);
        return ActionResult.ok;
    }
}
