/**
 * The scripts of a creature's own spells, and the host they act through (`SpellHost`).
 * Mixed into `dmangos.world.creatures.scripthost.CreatureScripting`.
 */
module dmangos.world.creatures.scripthost.spells;

/// See the module documentation.
mixin template CreatureSpellScripts()
{
    import dmangos.scripting.api;
    import dmangos.world.core.map : Map;
    import dmangos.scripting.registry : ScriptHandle;
    import dmangos.world.creatures.eventai : castTriggered;
    import dmangos.scripting.api : SpellHost;
    import dmangos.world.spells : SpellInfo;
    import dmangos.world.spells.casting : SpellTargets;
    static import dmangos.world.spells.scriptactions;

    private const(SpellInfo)* scriptSpell; // its spell whose script is running

    /// A dummy or script effect `i` of its spell hit `target`: the spell's script hears of it.
    package(dmangos.world) void spellEffectScript(const(SpellInfo)* spell, size_t i, ulong target, int value,
        bool triggered = false, const(SpellTargets)* targets = null)
    {
        import dmangos.scripting.api : EffectHit, SpellContext;
        import dmangos.world.spells.casting : TargetFlags;

        if (lore is null)
            return;
        auto handle = lore.spellScript(spell.id);
        if (!handle)
            return;
        auto outer = scriptSpell;
        scriptSpell = spell;
        scope (exit)
            scriptSpell = outer;
        auto c = SpellContext(castHost);
        const aimed = targets !is null && (targets.mask & TargetFlags.destLocation) != 0;
        const aim = aimed ? Location(targets.dest[0], targets.dest[1], targets.dest[2]) : Location.init;
        lore.scriptRuntime.raise(handle, c, EffectHit(EntityRef(me.guid), EntityRef(target), cast(ubyte) i, value,
            EntityRef(me.deathKiller), triggered, aimed, aim));
    }

    /// Its `spell` falls at `at`: where its script puts it instead (`DestinationChosen`); false if it left it.
    package(dmangos.world) bool destinationScript(const(SpellInfo)* spell, ref Location at)
    {
        import dmangos.scripting.api : DestinationChosen, SpellContext;

        auto handle = lore is null || world_ is null ? ScriptHandle.init : lore.spellScript(spell.id);
        if (!handle)
            return false;
        auto outer = scriptSpell;
        scriptSpell = spell;
        scope (exit)
            scriptSpell = outer;
        auto c = SpellContext(castHost);
        lore.scriptRuntime.raise(handle, c, DestinationChosen(EntityRef(me.guid), at));
        if (c.destinationMoved)
            at = c.destination;
        return c.destinationMoved;
    }

    /// Its `spell` is about to be cast at `target` at its possessor's order: why its script refuses it (`CastChecked`:
    /// a possessed demon's Charged Crystal Focus), or 0.
    package(dmangos.world) ubyte castCheckScript(const(SpellInfo)* spell, ulong target)
    {
        import dmangos.scripting.api : CastChecked, SpellContext;

        auto handle = lore is null ? ScriptHandle.init : lore.spellScript(spell.id);
        if (!handle)
            return 0;
        auto outer = scriptSpell;
        scriptSpell = spell;
        scope (exit)
            scriptSpell = outer;
        auto c = SpellContext(castHost);
        lore.scriptRuntime.raise(handle, c, CastChecked(EntityRef(me.guid), EntityRef(target)));
        return c.refused ? c.refusal : 0;
    }

    /// A direct damage effect `i` of its `spell` is about to strike `target` for `value`: what its script makes of
    /// the amount (`EffectDamage`), or `value` as it is.
    package(dmangos.world) int effectDamageScript(const(SpellInfo)* spell, size_t i, ulong target, int value,
        uint struck = 0)
    {
        import dmangos.scripting.api : EffectDamage, SpellContext;

        auto handle = lore is null ? ScriptHandle.init : lore.spellScript(spell.id);
        if (!handle)
            return value;
        auto outer = scriptSpell;
        scriptSpell = spell;
        scope (exit)
            scriptSpell = outer;
        auto c = SpellContext(castHost);
        lore.scriptRuntime.raise(handle, c, EffectDamage(EntityRef(me.guid), EntityRef(target), cast(ubyte) i, value, struck));
        return c.amountChanged ? c.amount : value;
    }

    /// A periodic effect `i` of its `spell`'s aura on `target` ticks, the `tick`th of `ticks`: what its script makes
    /// of the amount (`AuraTicked`: the Lurker's Spout turning him), or `amount`; `consumed`: it did the tick itself.
    package(dmangos.world) int auraTickScript(const(SpellInfo)* spell, size_t i, ulong target, uint tick, uint ticks,
        int amount, out bool consumed)
    {
        import dmangos.scripting.api : AuraTicked, SpellContext;

        auto handle = lore is null || me.map is null ? ScriptHandle.init : lore.spellScript(spell.id);
        if (!handle)
            return amount;
        auto outer = scriptSpell;
        scriptSpell = spell;
        scope (exit)
            scriptSpell = outer;
        auto c = SpellContext(castHost);
        lore.scriptRuntime.raise(handle, c, AuraTicked(EntityRef(me.guid), EntityRef(target), cast(ubyte) i, tick,
            ticks, amount));
        consumed = c.consumed;
        return c.amountChanged ? c.amount : amount;
    }

    /// A spell's script can opt in to an aura end notification when a creature dies.
    package bool notifiesAuraEndOnDeath(uint spell)
    {
        if (lore !is null)
            if (auto runtime = lore.scriptRuntime)
                return runtime.rule(spell).notifiesOnCreatureDeath;
        return false;
    }

    /// Spell scripts of items, quests and the world: `event` (an aura's) reaches `spell`'s script, if it has one,
    /// with this creature its host, acting on its map.
    package(dmangos.world) void spellScriptEvent(E)(const(SpellInfo)* spell, const auto ref E event)
    {
        import dmangos.scripting.api : SpellContext;

        if (lore is null || me.map is null)
            return;
        auto handle = lore.spellScript(spell.id);
        if (!handle)
            return;
        auto outer = scriptSpell;
        scriptSpell = spell;
        scope (exit)
            scriptSpell = outer;
        auto c = SpellContext(castHost);
        lore.scriptRuntime.raise(handle, c, event);
    }

    /**
     * The targets of effect `i` of its spell its script keeps (`TargetChecked`): all if the spell has none. Of more
     * than its `keepAtMost`, those an earlier effect of the cast reached (`earlier`) first, then others at random: one
     * cast's limit holds for all its effects.
     */
    package(dmangos.world) ulong[] scriptPicked(const(SpellInfo)* spell, size_t i, ulong[] targets,
        const bool[ulong] earlier = null)
    {
        import dmangos.scripting.api : SpellContext, TargetChecked;

        auto handle = lore is null ? ScriptHandle.init : lore.spellScript(spell.id);
        if (!handle || targets.length == 0)
            return targets;
        auto outer = scriptSpell;
        scriptSpell = spell;
        scope (exit)
            scriptSpell = outer;
        ulong[] kept;
        uint most; // a handler's `keepAtMost`
        foreach (guid; targets)
        {
            auto c = SpellContext(castHost);
            lore.scriptRuntime.raise(handle, c, TargetChecked(EntityRef(me.guid), EntityRef(guid), cast(ubyte) i));
            if (c.keptAtMost)
                most = c.keptAtMost;
            if (!c.excluded)
                kept ~= guid;
        }
        if (most && kept.length > most) // that many of them, at random
        {
            import std.algorithm.sorting : partition;
            import std.random : randomShuffle;

            randomShuffle(kept);
            partition!(guid => (guid in earlier) !is null)(kept);
            kept = kept[0 .. most];
        }
        return kept;
    }

    private final class CastHost : SpellHost
    {
        import dmangos.world.spells.classspells : CustomValues;

        uint hostSpellId() { return scriptSpell is null ? 0 : scriptSpell.id; }
        ActionResult hostCastFrom(EntityRef caster, uint spellId, EntityRef target, bool triggered)
        {
            if (caster.guid == me.guid)
                return triggered ? castBeside(spellId, target) : hostCast(spellId, target, triggered: false);
            if (world_ !is null)
            {
                if (auto other = world_.creatureAt(caster.guid))
                    return other.ai.castFor(spellId, target.guid, triggered ? Yes.triggered : No.triggered);
                // A player its spell made cast one back (Blood Siphon's: the raider's blood into Hakkar).
                auto unit = world_.unit(caster.guid);
                if (unit.kind == imported!"dmangos.world.combat.unit".UnitKind.player)
                {
                    if (!unit.alive)
                        return ActionResult.notAllowed;
                    if (!triggered) // as the player's own cast: it takes the reagents (Envision Drakuru's elixirs)
                        return unit.session.scriptHooks.scriptCast(spellId, target.guid, triggered: false);
                    unit.session.spells.castTriggeredAt(spellId, target.guid);
                    return ActionResult.ok;
                }
            }
            return ActionResult.notHere;
        }
        /// What one of its spells sets off (an aura's tick, say) leaves the cast it has under way alone.
        private ActionResult castBeside(uint spellId, EntityRef target, CustomValues custom = CustomValues.init)
        {
            import dmangos.world.creatures.eventai : castBesideCurrent;

            if (world_ is null || lore is null || (target.guid != me.guid && !world_.unit(target.guid)))
                return ActionResult.notHere;
            const spell = lore.spellInfo(spellId);
            if (spell is null)
                return ActionResult.failed;
            return castSpell(spell, target.guid, castTriggered | castBesideCurrent, custom)
                ? ActionResult.ok : ActionResult.notAllowed;
        }
        ActionResult hostDamage(EntityRef target, uint amount)
        {
            if (world_ is null || scriptSpell is null || !world_.unit(target.guid))
                return ActionResult.notHere;
            spellDamageTo(scriptSpell, target.guid, amount, scriptSpell.casting.school);
            return ActionResult.ok;
        }
        ActionResult hostEnergize(EntityRef, ubyte, int) { return ActionResult.failed; }
        uint hostHealth(EntityRef who)
        {
            return world_ is null ? 0 : world_.unit(who.guid).health;
        }
        void hostQuestEvent(EntityRef player, uint quest) { this.outer.hostQuestEvent(player, quest); }
        void hostKillCredit(EntityRef player, uint entry)
        {
            if (world_ !is null)
                if (auto other = world_.unit(player.guid))
                    other.killCreditFrom(entry, me.guid);
        }
        EntityRef hostSummonAt(uint entry, Location at, uint despawnMs, EntityRef attack)
        {
            return hostSummon(entry, at, despawnMs, attack);
        }
        Location hostLocationOf(EntityRef who)
        {
            Position at;
            if (world_ is null || !world_.positionOf(who.guid, at))
                return Location.init;
            return Location(at.x, at.y, at.z, at.orientation);
        }
        ActionResult hostPlaceTrap(uint entry, Location at, uint seconds, uint fuseMs)
        {
            if (lore is null || world_ is null)
                return ActionResult.notHere;
            return lore.remoteSpells.placeFusedTrap(world_, entry, Position(at.x, at.y, at.z, at.orientation), seconds, fuseMs)
                ? ActionResult.ok : ActionResult.failed;
        }
        ActionResult hostSignalCreature(EntityRef to, uint id, int value) { return hostSignal(to, id, value); }
        void hostLog(string text) { this.outer.hostLog(text); }
        ActionResult hostModifyThreat(EntityRef creature, EntityRef target, int percent)
        {
            if (creature.guid == me.guid)
            {
                modifyThreatPercent(target.guid, percent);
                return ActionResult.ok;
            }
            if (world_ !is null)
                if (auto other = world_.creatureAt(creature.guid))
                {
                    other.ai.modifyThreatPercent(target.guid, percent);
                    return ActionResult.ok;
                }
            return ActionResult.notHere;
        }
        ActionResult hostCastCustom(EntityRef caster, uint spellId, EntityRef target, int[3] values, ubyte which)
        {
            if (caster.guid != me.guid)
                return this.outer.hostCastCustomBy(caster, spellId, target, values, which);
            return castBeside(spellId, target, CustomValues(values, which));
        }
        ActionResult hostSetPower(EntityRef who, ubyte power, int value)
        {
            return who.isPlayer ? ActionResult.notAllowed : hostSetPowerOf(who, power, value);
        }
        float hostDamageMultiplier(ubyte effect) { return scriptSpell is null || effect > 2 ? 1 : scriptSpell.casting.dmgMultiplier[effect]; }
        uint hostResetCooldowns(EntityRef, uint, uint, uint) { return 0; }
        uint hostResetCooldownsOf(EntityRef, uint, ulong, uint) { return 0; }
        int hostEffectValue(ubyte effect)
        {
            import dmangos.world.spells.casting : effectValue;

            return scriptSpell is null || effect > 2 ? 0
                : effectValue(*scriptSpell, effect, me.values.level, 0.5f);
        }
        int hostAffectingAuraTotal(EntityRef, ubyte) { return 0; }
        int hostSpellPower(EntityRef) { return 0; }
        ActionResult hostCastHighestRank(EntityRef, uint, bool) { return ActionResult.failed; }

        // (a player's health is set where its spells' events are raised: its own session's host)
        ActionResult hostSetHealth(EntityRef who, uint health)
        {
            return who.isPlayer ? ActionResult.notAllowed
                : dmangos.world.spells.scriptactions.setCreatureHealth(world_, who, health);
        }
        // Spell scripts of items, quests and the world (`dmangos.world.spells.scriptactions`):
        private Map scriptWorld() { return world_; }
        import dmangos.world.spells.scriptactions : SpellScriptActions;
        mixin SpellScriptActions;
        import dmangos.world.spells.scripthooks : SpellScriptHooks;
        mixin SpellScriptHooks;
    }

    private CastHost castHost_;

    private @property CastHost castHost()
    {
        if (castHost_ is null)
            castHost_ = new CastHost;
        return castHost_;
    }
}
