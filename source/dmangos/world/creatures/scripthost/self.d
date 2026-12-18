/**
 * A creature as its script changes it: health, looks, weapons, flags, faction, its end (`CreatureSelfHost`).
 * Mixed into `dmangos.world.creatures.scripthost.CreatureScripting`.
 */
module dmangos.world.creatures.scripthost.self;

/// See the module documentation.
mixin template ScriptSelf()
{
    import dmangos.scripting.api;

    EntityRef hostSelf() { return EntityRef(me.guid); }

    bool hostInWater()
    {
        import dmangos.vmap.math : Vector3;

        const at = me.position;
        return world_ !is null && world_.waterSurface(Vector3(at.x, at.y, at.z)) > at.z + 0.1f;
    }

    ActionResult hostSetOwnHealth(uint health) { return castHost.hostSetHealth(EntityRef(me.guid), health); }
    uint hostOwnMaxHealth() { return me.values.maxHealth; }

    void hostSuppressBodyLoot()
    {
        if (!me.alive)
            me.suppressBodyLoot = true;
    }

    uint hostHealthPercent()
    {
        return healthPercent();
    }

    Location hostLocation()
    {
        const p = me.position;
        return Location(p.x, p.y, p.z, p.orientation);
    }

    void hostEquip(uint mainHand, uint offHand, uint ranged)
    {
        if (lore is null)
            return;
        foreach (slot, entry; [mainHand, offHand, ranged])
            me.setVirtualItem(slot, lore.virtualItem(entry));
        if (world_ !is null)
            world_.flushCreature(me);
    }

    /// It shows `item` (0: nothing) in `hand` (0 main, 1 off, 2 ranged): a spell script's `wield`.
    package(dmangos.world) void wieldIn(size_t hand, uint item)
    {
        if (lore is null)
            return;
        me.setVirtualItem(hand, lore.virtualItem(item));
        if (world_ !is null)
            world_.flushCreature(me);
    }

    void hostRestoreEquipment()
    {
        foreach (slot; 0 .. 3)
            me.setVirtualItem(slot, me.templateEquipment[slot]);
        if (world_ !is null)
            world_.flushCreature(me);
    }

    void hostStandState(StandState state)
    {
        me.values.setByte!UNIT_FIELD_BYTES_1(0, cast(ubyte) state);
        if (world_ !is null)
            world_.flushCreature(me);
    }

    void hostDespawn(uint delayMs)
    {
        scriptDespawn(delayMs);
    }

    /// Another creature's script has it go in `delayMs`; a dead one's corpse then, if not sooner.
    void despawnFor(uint delayMs)
    {
        if (!me.alive && me.corpseTimer > delayMs)
            me.corpseTimer = delayMs;
        scriptDespawn(delayMs);
        me.map.wake(me.guid);
    }

    void hostLog(string text)
    {
        import dmangos.log : info;

        info!"script %s (%s %s): %s"(behaviourName, me.template_.name, me.spawn.guid, text);
    }

    void hostNpcFlags(uint flags)
    {
        me.values.set!UNIT_NPC_FLAGS(flags);
        if (world_ !is null)
            world_.flushCreature(me);
    }

    void hostRestoreNpcFlags()
    {
        hostNpcFlags(me.template_.npcFlags);
    }

    uint hostRandom(uint below)
    {
        import std.random : uniform;

        if (below == 0)
            return 0;
        return world_ is null ? 0 : uniform(0, below, world_.random);
    }

    void hostSetFaction(uint faction)
    {
        if (world_ !is null)
            scriptFaction(faction);
    }

    void hostUnitFlags(uint flags, bool set)
    {
        if (world_ !is null)
            scriptUnitFlags(me.guid, flags, set);
    }

    void hostSheath(Sheath state)
    {
        if (world_ !is null)
            scriptSheath(cast(uint) state);
    }

    void hostMount(uint display)
    {
        if (world_ !is null)
            scriptMount(0, display);
    }

    void hostDie()
    {
        if (world_ !is null)
            scriptDie();
    }

    void hostDieBeaten()
    {
        import dmangos.world.combat.unit : Blow, dealDamage;

        if (world_ is null || !me.alive)
            return;
        auto tapper = me.lootRecipient ? world_.unit(me.lootRecipient) : UnitRef.init;
        if (tapper)
            dealDamage(tapper, world_.unitOf(me), me.values.health, Blow.spell());
        else
            scriptDie();
    }

    bool hostChangeEntry(uint entry)
    {
        return world_ !is null && scriptUpdateTemplate(entry);
    }

    EntityRef hostOwner()
    {
        return EntityRef(me.petOwner ? me.petOwner : me.summon.summoner);
    }

    void hostDisplay(uint model)
    {
        if (world_ !is null)
            scriptMorph(0, model);
    }

    void hostArmor(uint armor)
    {
        me.scriptArmor(armor);
        if (world_ !is null)
            world_.flushCreature(me);
    }

    uint hostAreaId() { return lore is null ? 0 : lore.zoneAndAreaAt(me.spawn.map, me.position)[1]; }

    ubyte hostGender()
    {
        import dmangos.protocol.updatefields : UNIT_FIELD_BYTES_0;

        return me.values.getByte!UNIT_FIELD_BYTES_0(2);
    }
}
