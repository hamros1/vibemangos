/**
 * A creature's script and its dungeon: signals, questions, relays (`CreatureEncounterHost`).
 * Mixed into `dmangos.world.creatures.scripthost.CreatureScripting`.
 */
module dmangos.world.creatures.scripthost.encounter;

/// See the module documentation.
mixin template ScriptEncounter()
{
    import dmangos.scripting.api;

    bool hostHeroic()
    {
        return world_ !is null && world_.heroic;
    }

    ActionResult hostSignal(EntityRef to, uint id, int value)
    {
        if (world_ is null || lore is null)
            return ActionResult.notHere;
        return lore.signalCreature(world_, EntityRef(me.guid), to, id, value);
    }

    void hostSignalDungeon(uint id, int value)
    {
        if (lore !is null && me.instanceId)
            lore.signalDungeon(me.instanceId, EntityRef(me.guid), id, value);
        else if (lore !is null && world_ !is null) // its continent's script
            lore.signalWorldMap(world_, EntityRef(me.guid), id, value);
    }

    void hostRelay(int id, EntityRef target)
    {
        if (world_ !is null)
            scriptRelay(id, target.guid);
    }

    int hostAskDungeon(uint id)
    {
        if (lore is null)
            return 0;
        if (!me.instanceId) // its continent's script
            return world_ is null ? 0 : lore.askWorld(world_.id, EntityRef(me.guid), id);
        return lore.askDungeon(me.instanceId, EntityRef(me.guid), id);
    }
}
