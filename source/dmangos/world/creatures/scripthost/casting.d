/**
 * The casts and auras a creature's script asks for (`CreatureCastingHost`).
 * Mixed into `dmangos.world.creatures.scripthost.CreatureScripting`.
 */
module dmangos.world.creatures.scripthost.casting;

/// See the module documentation.
mixin template ScriptCasting()
{
    import dmangos.clientversion : isTbc;
    import dmangos.scripting.api;
    import dmangos.world.creatures.eventai : castBesideCurrent, castTriggered;
    import dmangos.world.spells.difficulty : auraIds;
    static import dmangos.world.spells.scriptactions;

    bool hostUnitTest(EntityRef who, uint variable, uint op, int value)
    {
        import dmangos.world.data.worlddata : UnitCondition;

        if (world_ is null)
            return false;
        auto unit = world_.unit(who.guid);
        if (!unit)
            return false;
        UnitCondition test;
        test.variable[0] = variable, test.op[0] = op, test.value[0] = value;
        return test.holds((v, t, out x) => conditionVariable(unit, v, t, x));
    }

    ActionResult hostCast(uint spellId, EntityRef target, bool triggered)
    {
        return castFor(spellId, target.guid, triggered ? Yes.triggered : No.triggered);
    }

    /// A spell script has it cast `spellId` at `target`.
    ActionResult castFor(uint spellId, ulong target, Flag!"triggered" triggered,
        Flag!"besideCurrent" besideCurrent = No.besideCurrent)
    {
        if (lore is null || world_ is null)
            return ActionResult.notHere;
        const spell = lore.spellInfo(spellId);
        if (spell is null)
            return ActionResult.failed;
        if (target != me.guid && world_.creatureAt(target) is null && !world_.unit(target))
            return ActionResult.notHere;
        const flags = triggered ? castTriggered | (besideCurrent ? castBesideCurrent : 0) : 0;
        return castSpell(spell, target, flags) ? ActionResult.ok : ActionResult.notAllowed;
    }

    ActionResult hostInterruptOther(EntityRef who)
    {
        return dmangos.world.spells.scriptactions.interruptCast(world_, who);
    }

    /// Remove a scripted aura, including one the creature has been renewing on nearby enemies.
    void scriptRemoveAura(ulong target, uint spell)
    {
        if (auto creature = target == me.guid ? me : world_.creatureAt(target))
        {
            static if (isTbc)
                if (creature.ai !is null)
                    creature.ai.enemyAreas.release(spell);
            if (auto aura = creature.auras.find(spell))
            {
                creature.loseAura(aura);
                world_.flushCreature(creature);
            }
        }
        else if (auto other = world_.unit(target))
            other.auraRemovedBy(spell);
    }

    ActionResult hostRemoveAura(EntityRef who, uint spell)
    {
        if (world_ is null)
            return ActionResult.notHere;
        if (who.guid != me.guid && !world_.unit(who.guid))
            return ActionResult.notHere;
        const ids = auraIds(lore, world_, spell);
        foreach (id; ids[0 .. ids[0] == ids[1] ? 1 : 2])
            scriptRemoveAura(who.guid, id);
        return ActionResult.ok;
    }

    ActionResult hostRemoveOwnAura(EntityRef who, uint spell)
    {
        if (world_ is null)
            return ActionResult.notHere;
        if (auto unit = world_.unit(who.guid))
        {
            foreach (id; auraIds(lore, world_, spell))
                unit.auraRemovedBy(id, me.guid);
            return ActionResult.ok;
        }
        return ActionResult.notHere;
    }

    bool hostHasAuraType(EntityRef who, uint type, uint family)
    {
        import dmangos.world.spells.ids : AuraType;
        auto auras = who.guid == me.guid ? &me.auras : world_ is null ? null : world_.unit(who.guid).auraSet;
        return auras !is null && auras.has(cast(AuraType) type, family);
    }

    bool hostHasAura(EntityRef who, uint spell)
    {
        const ids = auraIds(lore, world_, spell);
        return hasAuraOf(who, ids[0]) || (ids[1] != ids[0] && hasAuraOf(who, ids[1]));
    }

    private bool hasAuraOf(EntityRef who, uint spell)
    {
        if (who.guid == me.guid)
            return me.auras.find(spell) !is null;
        if (world_ !is null)
        {
            if (auto other = world_.creatureAt(who.guid))
                return other.auras.find(spell) !is null;
            if (auto unit = world_.unit(who.guid)) // a player
                return unit.hasAuraOf(spell);
        }
        return false;
    }

    uint hostAuraStacks(EntityRef who, uint spell)
    {
        import dmangos.world.spells.scripthooks : auraStacks;

        return auraStacks(world_, who, spell);
    }

    ActionResult hostCastAs(EntityRef caster, uint spell, EntityRef target, bool triggered)
    {
        if (caster.guid == me.guid)
            return hostCast(spell, target, triggered);
        // A player here casts it (a mark on the one it killed, a lesson it learns).
        if (caster.isPlayer)
        {
            auto session = playerSession(caster);
            return session is null ? ActionResult.notHere : session.scriptHooks.scriptCast(spell, target.guid, triggered);
        }
        auto who = scriptCreature(caster);
        if (who is null)
            return ActionResult.notHere;
        return who.ai.castFor(spell, target.guid, triggered ? Yes.triggered : No.triggered);
    }

    bool hostSpellDestination(uint spell, out Location at)
    {
        if (lore is null || world_ is null)
            return false;
        const fixed = spell in lore.worldData.spellTargets;
        if (fixed is null || fixed.map != world_.id)
            return false;
        at = Location(fixed.at.x, fixed.at.y, fixed.at.z, fixed.at.orientation);
        return true;
    }

    bool hostCasting()
    {
        return castingNow;
    }

    void hostInterrupt()
    {
        if (world_ !is null)
            interruptCast();
    }

    ActionResult hostCastCustomBy(EntityRef caster, uint spell, EntityRef target, int[3] values, ubyte which)
    {
        import dmangos.world.combat.unit : UnitKind;
        import dmangos.world.spells.casting : SpellCastResult;
        import dmangos.world.spells.classspells : CustomValues;

        if (caster.guid == me.guid)
            return castHost.hostCastCustom(caster, spell, target, values, which);
        if (world_ is null) // a player here (the Essence of Desire's blow back on its striker)
            return ActionResult.notHere;
        auto unit = world_.unit(caster.guid);
        if (unit.kind != UnitKind.player || !world_.unit(target.guid))
            return ActionResult.notHere;
        return unit.session.classRules.castCustom(spell, target.guid, CustomValues(values, which)) == SpellCastResult.ok
            ? ActionResult.ok : ActionResult.notAllowed;
    }

    void hostPauseSpellList(bool on) { spellListPaused = on; }

    void hostSpellList(uint id)
    {
        chooseSpellList(id);
    }
}
