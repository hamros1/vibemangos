/**
 * What a creature's script asks of other units, and sets on them (`CreatureUnitsHost`).
 * Mixed into `dmangos.world.creatures.scripthost.CreatureScripting`.
 */
module dmangos.world.creatures.scripthost.units;

/// See the module documentation.
mixin template ScriptUnits()
{
    import dmangos.scripting.api;
    static import dmangos.world.spells.scriptactions;

    ubyte hostRaceOfPlayer(EntityRef who)
    {
        auto session = playerSession(who);
        return session is null ? 0 : session.state.race;
    }

    uint hostHealthPercentOf(EntityRef who)
    {
        if (world_ is null)
            return uint.max;
        if (who.guid == me.guid)
            return healthPercent();
        if (auto other = world_.creatureAt(who.guid))
            return other.ai.healthPercent();
        if (auto player = world_.unit(who.guid))
            return player.healthPercent();
        return uint.max;
    }

    uint hostHealthOf(EntityRef who)
    {
        return world_ is null ? 0 : world_.unit(who.guid).health;
    }

    float hostDistanceTo(EntityRef who)
    {
        Position there;
        if (world_ is null || !world_.positionOf(who.guid, there))
            return float.infinity;
        const here = me.position;
        return sqrt(here.distanceSq(there));
    }

    bool hostAlive(EntityRef who)
    {
        if (world_ is null)
            return true;
        if (auto creature = world_.creatureAt(who.guid))
            return creature.alive;
        if (auto player = world_.unit(who.guid))
            return player.alive;
        // A dungeon's copy is whole on this node: what is not here is gone. On a continent it may be on another node.
        return who && !world_.instanceId;
    }

    int hostPowerOf(EntityRef who, ubyte power)
    {
        return dmangos.world.spells.scriptactions.power(world_, who.guid ? who : EntityRef(me.guid), power);
    }

    int hostMaxPowerOf(EntityRef who, ubyte power)
    {
        return dmangos.world.spells.scriptactions.maxPower(world_, who.guid ? who : EntityRef(me.guid), power);
    }

    ActionResult hostSetPowerOf(EntityRef who, ubyte power, int value)
    {
        // Its own mana lowered is mana spent, as a spell's cost: none comes back for five seconds (`regenerate`).
        if ((!who.guid || who.guid == me.guid) && power == 0 && value < cast(int) me.values.mana)
            manaUsedAgo = 0;
        return dmangos.world.spells.scriptactions.setCreaturePower(world_, who.guid ? who : EntityRef(me.guid), power,
            value);
    }

    /// Itself or another creature here, bound to its world; null if not here.
    private Creature scriptCreature(EntityRef who)
    {
        if (who.guid == me.guid)
            return me;
        if (world_ is null)
            return null;
        auto other = world_.creatureAt(who.guid);
        return other;
    }

    ActionResult hostFactionOf(EntityRef creature, uint faction)
    {
        auto who = scriptCreature(creature);
        if (who is null || world_ is null)
            return ActionResult.notHere;
        who.ai.scriptFaction(faction);
        return ActionResult.ok;
    }

    ActionResult hostStandStateOf(EntityRef creature, StandState state)
    {
        auto who = scriptCreature(creature);
        if (who is null || world_ is null)
            return ActionResult.notHere;
        who.values.setByte!UNIT_FIELD_BYTES_1(0, cast(ubyte) state);
        world_.flushCreature(who);
        return ActionResult.ok;
    }

    ActionResult hostUnitFlagsOf(EntityRef creature, uint flags, bool set)
    {
        auto who = scriptCreature(creature);
        if (who is null || world_ is null)
            return ActionResult.notHere;
        scriptUnitFlags(who.guid, flags, set);
        return ActionResult.ok;
    }

    uint hostEntryOf(EntityRef who)
    {
        if (who.guid == me.guid)
            return me.template_.entry;
        if (world_ is null)
            return 0;
        if (auto c = world_.creatureAt(who.guid))
            return c.template_.entry;
        if (auto go = world_.gameObjectAt(who.guid))
            return go.template_.entry;
        return 0;
    }

    bool hostLocationOf(EntityRef who, out Location at)
    {
        Position p;
        if (world_ is null || !world_.positionOf(who.guid, p))
            return false;
        at = Location(p.x, p.y, p.z, p.orientation);
        return true;
    }

    EntityRef hostOwnerOfUnit(EntityRef who)
    {
        auto c = world_ is null ? null : world_.creatureAt(who.guid);
        return c is null || c.ai is null ? EntityRef.init : c.ai.hostOwner();
    }

    void hostSetHealthPercent(EntityRef who, uint percent)
    {
        auto c = who.guid == me.guid ? me : world_ is null ? null : world_.creatureAt(who.guid);
        if (c is null || !c.alive)
            return;
        const most = c.values.maxHealth;
        auto health = cast(uint)(ulong(most) * (percent > 100 ? 100 : percent) / 100);
        c.values.setHealth(health ? health : 1);
        if (world_ !is null)
            world_.flushCreature(c);
    }

    ubyte hostClassOf(EntityRef who)
    {
        import dmangos.world.combat.unit : UnitKind;

        if (world_ is null || !who.isPlayer)
            return 0;
        auto unit = world_.unit(who.guid);
        return unit && unit.kind == UnitKind.player ? unit.session.state.values.getByte!UNIT_FIELD_BYTES_0(1) : 0;
    }

    uint hostLevelOf(EntityRef who)
    {
        import dmangos.protocol.updatefields : UNIT_FIELD_LEVEL;

        if (who.guid == me.guid)
            return me.values.level;
        if (auto session = playerSession(who))
            return session.state.values.level;
        if (auto c = world_ is null ? null : world_.creatureAt(who.guid))
            return c.values.level;
        return 0;
    }
}
