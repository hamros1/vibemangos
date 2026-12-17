/**
 * A creature's script (docs/SCRIPTING.md): `CreatureAI` is its host (`CreatureHost`), raises its
 * events at the moments of the fight, ticks its schedules, and carries its state when the creature
 * moves to another node. Every action a script asks for goes through what the AI and its spells
 * already do, with their rules. Mixed into `dmangos.world.creatures.ai.CreatureAI`.
 */
module dmangos.world.creatures.scripthost;

import std.typecons : Flag, No, Yes;

/// See the module documentation.
mixin template CreatureScripting()
{
    import dmangos.world.core.map : Map;
    import dmangos.bytes : ByteReader, ByteWriter;
    import dmangos.scripting.api;
    import dmangos.scripting.registry : ScriptHandle, ScriptRuntime;
    import dmangos.world.creatures.eventai : castTriggered;
    import dmangos.scripting.api : MenuOption, MovementDone, QuestProgress, SpellHost, Waypoint;
    import dmangos.world.spells : SpellInfo;
    import dmangos.world.spells.difficulty : auraIds;
    import dmangos.world.spells.casting : SpellTargets;
    static import dmangos.world.spells.scriptactions;

    private
    {
        ScriptRuntime scripts_;   // the server's scripts; null if this creature has none
        ScriptHandle behaviour;   // its script's state
        bool spawnRaised;         // `Spawned` was raised
    }

    private enum BehaviourFlags : ubyte
    {
        spawned = 1,
        noChase = 2,
        noMelee = 4,
        forceMelee = 8,
        reactionOverride = 16,
        held = 128, /// a second byte follows: `HeldFlags`
    }
    private enum uint reactionShift = 5, reactionMask = 3;

    /// What its script holds it to (`scriptImmobilized`, `scriptDeathPrevention`), in the byte after the flags.
    private enum HeldFlags : ubyte
    {
        rooted = 1,
        rootedForFight = 2,
        deathPrevention = 4,
        spellListPaused = 8,
        tauntImmune = 16,
        combatHeld = 32,
        stoodBefore = 64,  /// it did not chase when the fight began
        idleBefore = 128,  /// ditto, nor swing
    }

    /// Its script: `name` of `runtime` (no script if none serves it).
    void setBehaviour(ScriptRuntime runtime, string name)
    {
        import dmangos.scripting.registry : ScriptKind;

        if (runtime is null || !runtime.serves(ScriptKind.creature, name))
            return;
        scripts_ = runtime;
        behaviour = runtime.create(ScriptKind.creature, name);
    }

    /// Its script for a game master (`.debug script`): name, struct, fields; null if it has none.
    string[] inspectScript()
    {
        return scripts_ is null ? null : scripts_.inspect(behaviour);
    }

    /// Whether it has a script.
    @property bool scripted() const
    {
        return cast(bool) behaviour;
    }

    /// The `ScriptName` of its script; null if it has none.
    @property string behaviourName() const
    {
        return scripts_ is null ? null : scripts_.nameOf(behaviour);
    }

    /// It has left the world for good (gone, or moved to another node): its script's state goes.
    void releaseBehaviour()
    {
        if (persistentAreas_.length)
        {
            import dmangos.world.spells.persistentareas : endPersistentAreas;

            auto caster = spellCaster();
            endPersistentAreas(caster, persistentAreas_);
        }
        if (scripts_ !is null)
            scripts_.destroy(behaviour);
    }

    /// Its script's state, for the node it moves to (`Creature.saveState`).
    void saveBehaviour(ref ByteWriter w)
    {
        ByteWriter state;
        if (scripts_ !is null)
            scripts_.save(behaviour, state);
        // The existing spawn byte was 0 or 1 on older checkpoints.
        ubyte flags = spawnRaised ? BehaviourFlags.spawned : 0;
        if (spawnRaised || !behaviour)
        {
            if (!combatMovement_)
                flags |= BehaviourFlags.noChase;
            const defaultMelee = !(me.template_.staticFlags1 & staticFlagNoMeleeFlee);
            if (meleeEnabled != defaultMelee)
                flags |= meleeEnabled ? BehaviourFlags.forceMelee : BehaviourFlags.noMelee;
            if (react != defaultReaction)
                flags |= cast(ubyte)(BehaviourFlags.reactionOverride | (cast(uint) react << reactionShift));
        }
        // Older checkpoints have no second byte (the flags' top bit clear): nothing held.
        ubyte held;
        if (me.scriptRooted)
            held |= HeldFlags.rooted;
        if (rootedForFight)
            held |= HeldFlags.rootedForFight;
        if (deathPrevention)
            held |= HeldFlags.deathPrevention;
        if (spellListPaused)
            held |= HeldFlags.spellListPaused;
        if (me.scriptTauntImmune)
            held |= HeldFlags.tauntImmune;
        if (combatHeld)
            held |= HeldFlags.combatHeld;
        if (inCombat_ && !chasedBefore)
            held |= HeldFlags.stoodBefore;
        if (inCombat_ && !swungBefore)
            held |= HeldFlags.idleBefore;
        if (held)
            flags |= BehaviourFlags.held;
        w.put(flags);
        if (held)
            w.put(held);
        w.put(cast(uint) state.length);
        w.putBytes(state.data);
    }

    /// Reads what `saveBehaviour` wrote; a state of another layout leaves the script fresh.
    void loadBehaviour(ref ByteReader r)
    {
        const flags = r.read!ubyte;
        spawnRaised = (flags & BehaviourFlags.spawned) != 0;
        combatMovement_ = !(flags & BehaviourFlags.noChase);
        if (flags & (BehaviourFlags.noMelee | BehaviourFlags.forceMelee))
            meleeEnabled = (flags & BehaviourFlags.forceMelee) != 0;
        if (flags & BehaviourFlags.reactionOverride)
        {
            const savedReaction = (flags >> reactionShift) & reactionMask;
            if (savedReaction <= typeof(react).max)
                react = cast(typeof(react)) savedReaction;
        }
        if (flags & BehaviourFlags.held)
        {
            const held = r.read!ubyte;
            me.scriptRooted = (held & HeldFlags.rooted) != 0;
            rootedForFight = (held & HeldFlags.rootedForFight) != 0;
            deathPrevention = (held & HeldFlags.deathPrevention) != 0;
            spellListPaused = (held & HeldFlags.spellListPaused) != 0;
            me.scriptTauntImmune = (held & HeldFlags.tauntImmune) != 0;
            combatHeld = (held & HeldFlags.combatHeld) != 0;
            chasedBefore = !(held & HeldFlags.stoodBefore);
            swungBefore = !(held & HeldFlags.idleBefore);
        }
        auto state = ByteReader(r.readBytes(r.read!uint));
        if (scripts_ !is null && state.remaining && !scripts_.load(behaviour, state))
        {
            import dmangos.log : warning;

            warning!"script %s of creature %s: its state from the last node has another layout; it starts afresh"(
                behaviourName, me.spawn.guid);
        }
    }

    /// Raises `event` for its script (after `Spawned`, the first time).
    package void raiseScript(E)(const E event)
    {
        if (!behaviour)
            return;
        auto context = CreatureContext(this);
        if (!spawnRaised)
        {
            spawnRaised = true;
            scripts_.raise(behaviour, context, Spawned());
        }
        static if (!is(E == Spawned))
            scripts_.raise(behaviour, context, event);
        checkpointQuestActor(is(E == MovementDone) || is(E == Died) || is(E == SummonedDied));
    }

    /// Its script's schedules, `diff` milliseconds on.
    private void tickBehaviour(int diff)
    {
        if (!behaviour)
            return;
        auto context = CreatureContext(this);
        if (!spawnRaised)
        {
            spawnRaised = true;
            scripts_.raise(behaviour, context, Spawned());
        }
        scripts_.tick(behaviour, context, diff);
        checkpointQuestActor(false);
    }

    /// Whether its script has steps pending: it must tick even out of combat.
    private @property bool behaviourBusy() const
    {
        return behaviour && (cast() scripts_).busy(behaviour); // reads only
    }

    package(dmangos.world) ulong questActorPlayer() const
    {
        return behaviour ? (cast() scripts_).questActorPlayer(behaviour) : 0;
    }

    private void checkpointQuestActor(bool immediate)
    {

        if (auto map = world_)
            if (map.world !is null)
                map.world.questActorChanged(map, me, questActorPlayer(), immediate);
    }

    /// Raises `event` from outside its own moments (a player's gossip, a quest): its world as given.
    /// Whether the script consumed it (`CreatureContext.consume`).
    bool raiseFrom(E)(const E event)
    {
        if (!behaviour)
            return false;
        auto context = CreatureContext(this);
        if (!spawnRaised)
        {
            spawnRaised = true;
            scripts_.raise(behaviour, context, Spawned());
        }
        scripts_.raise(behaviour, context, event);
        checkpointQuestActor(true);
        if (world_ !is null)
            world_.wake(me.guid);
        return context.consumed;
    }

    /// It reached point `point` of its path `path`.
    package void scriptWaypointReached(uint path, uint point)
    {
        import dmangos.scripting.api : WaypointReached;

        raiseScript(WaypointReached(path, point));
    }

    /// Its `moveTo` arrived.
    private void movementArrived(uint point)
    {
        raiseScript(MovementDone(point));
    }

    package void scriptPointArrived(uint point, ulong orderedBy)
    {
        movementArrived(point);
        if (orderedBy)
            tellArrival(orderedBy, point);
    }

    /// A `Signal` from another script.
    void signalled(EntityRef from, uint id, int value)
    {
        raiseScript(Signal(from, id, value));
        if (world_ !is null)
            world_.wake(me.guid);
    }

    // -----------------------------------------------------------------------
    // `CreatureHost`
    // -----------------------------------------------------------------------

    EntityRef hostSelf()
    {
        return EntityRef(me.guid);
    }

    EntityRef hostVictim()
    {
        return EntityRef(victim);
    }

    EntityRef hostVehicleOf(EntityRef rider)
    {
        return castHost.hostVehicleOf(rider);
    }

    EntityRef hostPassengerIn(EntityRef vehicle, ubyte seat)
    {
        return castHost.hostPassengerIn(vehicle, seat);
    }

    ActionResult hostRefillVehicleAccessories(EntityRef vehicle)
    {
        import dmangos.world.vehicles.vehicle : seatAccessories;

        if (world_ is null)
            return ActionResult.notHere;
        if (auto carrier = world_.creatureAt(vehicle.guid))
            if (carrier.alive && carrier.vehicleId)
            {
                seatAccessories(carrier);
                return ActionResult.ok;
            }
        return ActionResult.notHere;
    }

    ActionResult hostMoveVehicleAccessory(EntityRef vehicle, ubyte from, ubyte to)
    {
        import dmangos.world.vehicles.vehicle : moveAccessory;

        auto carrier = world_ is null ? null : world_.creatureAt(vehicle.guid);
        if (carrier is null)
            return ActionResult.notHere;
        return moveAccessory(carrier, from, to) ? ActionResult.ok : ActionResult.notAllowed;
    }

    ActionResult hostBoardVehicle(EntityRef vehicle, int seat)
    {
        import dmangos.world.vehicles.vehicle : seatCreature;

        auto carrier = world_ is null ? null : world_.creatureAt(vehicle.guid);
        if (carrier is null || carrier.ai is null)
            return ActionResult.notHere;
        return seatCreature(carrier, me, seat) ? ActionResult.ok : ActionResult.notAllowed;
    }

    ActionResult hostLeaveVehicle(EntityRef rider) { return castHost.hostLeaveVehicle(rider); }

    void hostTemplateLetter(EntityRef player, uint mailTemplate, uint delaySeconds)
    {
        if (lore !is null)
            if (auto session = playerSession(player))
                lore.templateLetter(mailTemplate, me.template_.entry, session.state.lowGuid, 0, delaySeconds);
    }

    ubyte hostRaceOfPlayer(EntityRef who)
    {
        auto session = playerSession(who);
        return session is null ? 0 : session.state.race;
    }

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

    bool hostInCombat()
    {
        return inCombat_;
    }

    bool hostHeroic()
    {
        return world_ !is null && world_.heroic;
    }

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

    uint hostEnemiesMeeting(uint variable, uint op, int value)
    {
        import dmangos.world.data.worlddata : UnitCondition;

        if (world_ is null)
            return 0;
        UnitCondition test;
        test.variable[0] = variable, test.op[0] = op, test.value[0] = value;
        uint n;
        foreach (guid; threat.byKey)
            if (auto unit = world_.unit(guid))
                if (unit.alive && test.holds((v, t, out x) => conditionVariable(unit, v, t, x)))
                    ++n;
        return n;
    }

    Location hostLocation()
    {
        const p = me.position;
        return Location(p.x, p.y, p.z, p.orientation);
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

    bool hostInMeleeReach(EntityRef who)
    {
        if (world_ is null)
            return false;
        auto target = world_.unit(who.guid);
        return target && target.alive && !target.untouchable && canReachWithMelee(me.fighter, target.fighter);
    }

    ActionResult hostCast(uint spellId, EntityRef target, bool triggered)
    {
        if (lore is null || world_ is null)
            return ActionResult.notHere;
        const spell = lore.spellInfo(spellId);
        if (spell is null)
            return ActionResult.failed;
        if (target.guid != me.guid && world_.creatureAt(target.guid) is null && !world_.unit(target.guid))
            return ActionResult.notHere;
        return castSpell(spell, target.guid, triggered ? castTriggered : 0) ? ActionResult.ok : ActionResult.notAllowed;
    }

    ActionResult hostSay(int entry, EntityRef target)
    {
        if (lore is null || world_ is null)
            return ActionResult.notHere;
        const text = lore.scriptText(entry);
        if (text is null)
            return ActionResult.failed;
        speak(text, target.guid);
        if (const sound = lore.scriptTextSound(entry))
            scriptSound(sound);
        return ActionResult.ok;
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

    void hostRangedMode(bool on, float distance)
    {
        scriptRangedMode(on, distance);
    }

    void hostHoldFacing(bool on)
    {
        facingHeld = on;
        me.values.setTarget(on ? 0UL : victim);
    }

    void hostFaceAngle(float facing)
    {
        import std.math : PI;

        if (world_ is null)
            return;
        while (facing < 0)
            facing += 2 * PI;
        while (facing >= 2 * PI)
            facing -= 2 * PI;
        scriptFaceTo(facing);
    }

    ActionResult hostInterruptOther(EntityRef who)
    {
        return dmangos.world.spells.scriptactions.interruptCast(world_, who);
    }

    void hostMeleeSchool(uint school)
    {
        me.scriptMeleeSchool = school;
    }

    void hostSchoolImmunity(uint schoolMask, bool on)
    {
        me.scriptSchoolImmune = on ? me.scriptSchoolImmune | schoolMask : me.scriptSchoolImmune & ~schoolMask;
    }

    void hostTauntImmunity(bool on) { me.scriptTauntImmune = on; }

    void hostCombatMovement(bool on)
    {
        if (world_ !is null)
            scriptCombatMovement(on);
        else
            combatMovement_ = on;
    }

    void hostMelee(bool on)
    {
        if (world_ !is null)
            scriptMelee(on);
        else
            meleeEnabled = on;
    }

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

    void hostDespawn(uint delayMs)
    {
        scriptDespawn(delayMs);
    }

    ActionResult hostSignal(EntityRef to, uint id, int value)
    {
        if (world_ is null || lore is null)
            return ActionResult.notHere;
        return lore.signalCreature(world_, EntityRef(me.guid), to, id, value);
    }

    // -----------------------------------------------------------------------
    // Its own spells' scripts (`SpellHost`, through `castHost`)
    // -----------------------------------------------------------------------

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
    /// of the amount (`AuraTicked`: the Lurker Below's Spout turning him), or `amount` as it is.
    package(dmangos.world) int auraTickScript(const(SpellInfo)* spell, size_t i, ulong target, uint tick, uint ticks,
        int amount)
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

    /// A spell script acts on it (`dmangos.world.spells.scriptactions`): through its own script's host, on `map`.
    CreatureHost hostIn()
    {
        return this;
    }

    /// A spell script has it cast `spellId` at `target`.
    ActionResult castFor(uint spellId, ulong target, Flag!"triggered" triggered)
    {
        return hostCast(spellId, EntityRef(target), triggered);
    }

    QuestProgress hostQuestStatus(EntityRef player, uint quest)
    {
        if (world_ !is null)
            if (auto other = world_.unit(player.guid))
                return other.questStatusOf(quest);
        return QuestProgress.none;
    }

    ActionResult hostSayBroadcast(EntityRef speaker, uint text, EntityRef target)
    {
        if (lore is null || world_ is null || lore.broadcastText(text) is null)
            return ActionResult.failed;
        if (speaker.guid == me.guid)
        {
            scriptText(text, target.guid);
            return ActionResult.ok;
        }
        auto other = world_.creatureAt(speaker.guid);
        if (other is null)
            return ActionResult.notHere;
        other.ai.sayFor(text, target.guid);
        return ActionResult.ok;
    }

    /// Another creature's script has it say `broadcast_text` `text`.
    void sayFor(uint text, ulong target)
    {
        scriptText(text, target);
    }

    void hostEmote(uint emote)
    {
        if (world_ !is null)
            scriptEmote(emote);
    }

    EntityRef hostCreatureNearby(uint entry, float range)
    {
        if (world_ is null)
            return EntityRef.init;
        foreach (other; world_.creaturesNear(me.position, range))
            if (other !is me && other.spawn.entry == entry && other.alive)
                return EntityRef(other.guid);
        return EntityRef.init;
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

    /// Another creature's script has it go in `delayMs`; a dead one's corpse then, if not sooner.
    void despawnFor(uint delayMs)
    {
        if (!me.alive && me.corpseTimer > delayMs)
            me.corpseTimer = delayMs;
        scriptDespawn(delayMs);
        me.map.wake(me.guid);
    }

    EntityRef hostRandomTarget()
    {
        import std.random : uniform;

        if (threat.length == 0 || world_ is null)
            return EntityRef.init;
        const who = threat.keys;
        return EntityRef(who[uniform(0, who.length, world_.random)]);
    }

    void hostSendGossip(EntityRef player, uint textId, const(MenuOption)[] options, bool withQuests)
    {
        if (world_ !is null)
            if (auto other = world_.unit(player.guid))
                other.showScriptGossip(me.guid, textId, options, withQuests);
    }

    void hostSignalDungeon(uint id, int value)
    {
        if (lore !is null && me.instanceId)
            lore.signalDungeon(me.instanceId, EntityRef(me.guid), id, value);
        else if (lore !is null && world_ !is null) // its continent's script
            lore.signalWorldMap(world_, EntityRef(me.guid), id, value);
    }

    void hostLog(string text)
    {
        import dmangos.log : info;

        info!"script %s (%s %s): %s"(behaviourName, me.template_.name, me.spawn.guid, text);
    }

    void hostMoveTo(Location at, uint point, bool run)
    {
        moveOrdered(at, point, run, 0);
    }

    /// `hostMoveTo`, for itself or for creature `orderedBy`'s script, which hears of the arrival.
    private void moveOrdered(Location at, uint point, bool run, ulong orderedBy)
    {
        import dmangos.vmap.math : Vector3;
        import dmangos.world.creatures.motion : PointMovement;

        auto move = new PointMovement(Vector3(at.x, at.y, at.z), at.orientation, !run, null);
        move.notifyScript = true;
        move.arrivalPoint = point;
        move.orderedBy = orderedBy;
        if (inCombat_ || evadingHome)
        {
            outOfCombat = move; // where it goes once home from the fight
            return;
        }
        me.generator = move;
        if (world_ !is null)
        {
            move.initialize(me, world_);
            world_.wake(me.guid);
        }
    }

    bool hostMoving()
    {
        import dmangos.world.creatures.motion : PointMovement;

        return !me.spline.finalized || cast(PointMovement) me.generator !is null
            || cast(PointMovement) outOfCombat !is null;
    }

    bool hostWaypoint(size_t index, out Waypoint point)
    {
        const path = lore is null ? null : lore.escortPath(me.spawn.entry);
        if (index >= path.length)
            return false;
        point = path[index];
        return true;
    }

    size_t hostWaypointCount()
    {
        return lore is null ? 0 : lore.escortPath(me.spawn.entry).length;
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

    uint hostRandom(uint below)
    {
        import std.random : uniform;

        if (below == 0)
            return 0;
        return world_ is null ? 0 : uniform(0, below, world_.random);
    }

    // -----------------------------------------------------------------------
    // Eastern Kingdoms scripts: `CreatureHost`
    // -----------------------------------------------------------------------

    /// A creature it summoned died: its script hears of it.
    package void summonedDied(EntityRef summoned, EntityRef killer)
    {
        raiseScript(SummonedDied(summoned, killer));
        if (script !is null && world_ !is null) // `EVENT_T_SUMMONED_JUST_DIED`
            if (auto c = world_.creatureAt(summoned.guid))
                script.summonedDied(this, summoned.guid, c.template_.entry);
        if (world_ !is null)
            world_.wake(me.guid);
    }

    /// A creature it summoned went away alive, its time up: its script hears of it.
    package void summonedGone(ulong summoned)
    {
        raiseScript(SummonedDied(EntityRef(summoned), EntityRef.init, true));
    }

    /// It goes from the world alive, its time up or taken away by its owner: its script hears of it (`Unsummoned`).
    package(dmangos.world) void unsummoned()
    {
        import dmangos.scripting.api : Unsummoned;

        if (me.alive && behaviour && scripts_.handles!Unsummoned(behaviour))
            raiseScript(Unsummoned());
    }

    /// It arrived where creature `orderedBy`'s script sent it: that script hears of it.
    private void tellArrival(ulong orderedBy, uint point)
    {
        if (world_ is null)
            return;
        auto orderer = world_.creatureAt(orderedBy);
        if (orderer is null || orderer.ai is null)
            return;
        orderer.ai.raiseScript(SummonedArrived(EntityRef(me.guid), point));
        world_.wake(orderedBy);
    }

    /// A stealthed unit is near enough to alert it, not to be seen: its script hears of it.
    package void stealthAlert(UnitRef who)
    {
        if (behaviour && scripts_.handles!StealthAlert(behaviour))
            raiseScript(StealthAlert(EntityRef(who.combatGuid)));
    }

    /// A player (or pet) came into its sight: its script hears of it.
    package void unitInSight(UnitRef who)
    {
        import dmangos.scripting.registry : ScriptKind;

        if (behaviour && scripts_.handles!UnitInSight(behaviour))
            raiseScript(UnitInSight(EntityRef(who.combatGuid)));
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

    void hostReactState(Reaction state)
    {
        scriptReactState(cast(uint) state);
    }

    void hostDeathPrevention(bool on)
    {
        scriptDeathPrevention(on);
    }

    void hostHoldCombat(bool on)
    {
        combatHeld = on;
    }

    void hostEvade()
    {
        if (world_ !is null)
            scriptEvade();
    }

    ActionResult hostAttackBy(EntityRef attacker, EntityRef target)
    {
        if (world_ is null)
            return ActionResult.notHere;
        auto victim_ = world_.unit(target.guid);
        if (!victim_ || !victim_.alive)
            return ActionResult.notHere;
        if (attacker.guid == me.guid)
        {
            if (!me.alive)
                return ActionResult.notAllowed;
            attackStart(victim_);
            return ActionResult.ok;
        }
        auto other = world_.creatureAt(attacker.guid);
        if (other is null || other.ai is null)
            return ActionResult.notHere;
        if (!other.alive)
            return ActionResult.notAllowed;
        other.ai.attackStart(victim_);
        return ActionResult.ok;
    }

    ActionResult hostMoveOther(EntityRef creature, Location at, uint point, bool run)
    {
        if (world_ is null)
            return ActionResult.notHere;
        if (creature.guid == me.guid)
        {
            hostMoveTo(at, point, run);
            return ActionResult.ok;
        }
        auto other = world_.creatureAt(creature.guid);
        if (other is null || other.ai is null)
            return ActionResult.notHere;
        if (!other.alive)
            return ActionResult.notAllowed;
        other.ai.moveOrdered(at, point, run, other.summon.summoner == me.guid ? me.guid : 0);
        return ActionResult.ok;
    }

    void hostFace(EntityRef target)
    {
        if (world_ !is null)
            scriptFace(target.guid, false);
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

    void hostAttackTimePercent(uint percent)
    {
        me.scriptAttackTimePercent = percent == 0 ? 100 : percent; // (its next update sets the field)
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

    uint hostRespawnObjectsNear(uint entry, float range, uint seconds)
    {
        if (world_ is null || lore is null)
            return 0;
        const at = me.position;
        return lore.respawnObjectsNear(world_, entry, Location(at.x, at.y, at.z), range, seconds);
    }

    EntityRef hostObjectNearby(uint entry, float range)
    {
        if (world_ is null || lore is null)
            return EntityRef.init;
        return EntityRef(lore.objectScripts.gameObjectNear(world_, me.position, entry, range));
    }

    ActionResult hostUseObject(EntityRef object)
    {
        if (world_ is null || lore is null)
            return ActionResult.notHere;
        return lore.objectScripts.useGameObject(world_, object.guid);
    }

    /// Remove a scripted aura, including one the creature has been renewing on nearby enemies.
    void scriptRemoveAura(ulong target, uint spell)
    {
        if (auto creature = target == me.guid ? me : world_.creatureAt(target))
        {
            static if (isWotlk)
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


    float hostThreatOf(EntityRef who)
    {
        return threatOf(who.guid);
    }

    ActionResult hostMovementScriptOf(EntityRef who, uint id)
    {
        if (world_ is null || id == 0)
            return ActionResult.notHere;
        auto creature = who.guid == me.guid ? me : world_.creatureAt(who.guid);
        if (creature is null)
            return ActionResult.notHere;
        world_.waypointScript(creature, id);
        return ActionResult.ok;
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

    ActionResult hostSayOther(EntityRef speaker, int entry, EntityRef target)
    {
        if (speaker.guid == me.guid)
            return hostSay(entry, target);
        auto other = world_ is null ? null : world_.creatureAt(speaker.guid);
        if (other is null || other.ai is null)
            return ActionResult.notHere;
        return other.ai.hostSay(entry, target);
    }

    void hostMovementScript(uint id)
    {
        if (world_ !is null && id)
            world_.waypointScript(me, id);
    }

    void hostRelay(int id, EntityRef target)
    {
        if (world_ !is null)
            scriptRelay(id, target.guid);
    }

    void hostKillCredit(EntityRef player, uint entry)
    {
        if (world_ !is null)
            if (auto other = world_.unit(player.guid))
                other.killCreditFrom(entry, me.guid);
    }

    /// Something else's script (an area trigger's) has it say `script_texts` row `entry`.
    ActionResult sayScriptFor(int entry, EntityRef target)
    {
        return hostSay(entry, target);
    }

    // -----------------------------------------------------------------------
    // Kalimdor scripts: `CreatureHost`
    // -----------------------------------------------------------------------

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

    ActionResult hostFollowOf(EntityRef creature, EntityRef leader, float distance, float angle)
    {
        auto who = scriptCreature(creature);
        if (who is null || !who.alive)
            return ActionResult.notHere;
        who.ai.hostFollow(leader, distance, angle);
        return ActionResult.ok;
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

    ActionResult hostWalkPathOf(EntityRef creature, uint pathId, bool run)
    {
        auto who = scriptCreature(creature);
        if (who is null || !who.alive)
            return ActionResult.notHere;
        who.ai.hostWalkPath(pathId, run);
        return ActionResult.ok;
    }

    ActionResult hostSendAiEvent(EntityRef creature, uint type)
    {
        auto who = scriptCreature(creature);
        if (who is null || who is me || who.ai is null || !who.alive)
            return ActionResult.notHere;
        who.ai.aiEventFrom(type, me, me.guid);
        return ActionResult.ok;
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

    ActionResult hostWalkPathFrom(EntityRef creature, uint point, uint pathId, bool run)
    {
        auto who = scriptCreature(creature);
        if (who is null || !who.alive)
            return ActionResult.notHere;
        who.ai.scriptWalkPath(pathId, run, point, byEntry: true);
        return ActionResult.ok;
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

    ActionResult hostFaceAngleOf(EntityRef creature, float facing)
    {
        auto who = scriptCreature(creature);
        if (who is null || !who.alive || who.ai is null)
            return ActionResult.notHere;
        if (who.ai.inCombat)
            return ActionResult.notAllowed;
        who.ai.hostFaceAngle(facing);
        return ActionResult.ok;
    }

    bool hostTableWaypoint(uint path, size_t index, out Waypoint point)
    {
        const nodes = lore is null || lore.worldData.waypoints is null ? null : lore.worldData.waypoints.path(path);
        if (index >= nodes.length)
            return false;
        const n = nodes[index];
        point = Waypoint(Location(n.x, n.y, n.z, n.orientation), n.delay, n.scriptId);
        return true;
    }

    size_t hostTableWaypointCount(uint path)
    {
        return lore is null || lore.worldData.waypoints is null ? 0 : lore.worldData.waypoints.path(path).length;
    }

    void hostWalkTablePathFrom(uint pathId, uint from, bool run)
    {
        scriptWalkPath(pathId, run, from, byEntry: false, fromTable: true);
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

    ActionResult hostEmoteOf(EntityRef creature, uint emote)
    {
        auto who = scriptCreature(creature);
        if (who is null || !who.alive || who.ai is null)
            return ActionResult.notHere;
        who.ai.scriptEmote(emote);
        return ActionResult.ok;
    }

    ActionResult hostEvadeOf(EntityRef creature)
    {
        auto who = scriptCreature(creature);
        if (who is null || !who.alive || who.ai is null)
            return ActionResult.notHere;
        who.ai.scriptEvade();
        return ActionResult.ok;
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

    ActionResult hostPausePathOf(EntityRef creature, bool paused)
    {
        import dmangos.world.creatures.motion : WaypointMovement;

        auto who = scriptCreature(creature);
        if (who is null || world_ is null)
            return ActionResult.notHere;
        auto path = cast(WaypointMovement) who.generator;
        if (path is null)
            path = cast(WaypointMovement) who.ai.outOfCombat; // (it fights: its path once home)
        if (path is null)
            return ActionResult.notAllowed;
        path.paused = paused;
        world_.wake(who.guid);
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

    void hostFollow(EntityRef leader, float distance, float angle)
    {
        import dmangos.world.creatures.motion : FollowMovement, idleMovement;

        MovementGenerator next = leader ? new FollowMovement(leader.guid, distance, angle) : idleMovement();
        if (inCombat_ || evadingHome)
        {
            outOfCombat = next; // how it moves once home from the fight
            return;
        }
        me.generator = next;
        if (world_ !is null)
        {
            if (!leader)
                stopMoving(me, world_);
            next.initialize(me, world_);
            world_.wake(me.guid);
        }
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

    ActionResult hostObjectUsable(EntityRef object, bool usable)
    {
        import dmangos.world.objects.updatefields : GAMEOBJECT_FLAGS;

        enum uint goFlagNoInteract = 0x10;
        auto go = world_ is null ? null : world_.gameObjectAt(object.guid);
        if (go is null)
            return ActionResult.notHere;
        const flags = go.values.get!GAMEOBJECT_FLAGS;
        go.values.set!GAMEOBJECT_FLAGS(usable ? flags & ~goFlagNoInteract : flags | goFlagNoInteract);
        world_.flushGameObject(go);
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

    bool hostGroupNear(EntityRef player, float range)
    {
        if (world_ is null || lore is null)
            return false;
        foreach (other; world_.playersNear(me.position, range))
            if (other.combatGuid != player.guid && other.alive && lore.sameGroup(player.guid, other.combatGuid))
                return true;
        return false;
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

    bool hostLocationOf(EntityRef who, out Location at)
    {
        Position p;
        if (world_ is null || !world_.positionOf(who.guid, p))
            return false;
        at = Location(p.x, p.y, p.z, p.orientation);
        return true;
    }

    void hostNoThreat(bool on)
    {
        noThreat = on;
    }

    void hostScriptedCharm(bool on)
    {
        scriptedCharm = on;
    }

    void hostPlaySound(uint sound, bool music)
    {
        import dmangos.protocol.worldstate : playMusic, playSound;

        if (world_ !is null)
            world_.sendToObservers(me.guid, music ? playMusic(sound) : playSound(sound));
    }

    void hostEmoteState(uint emote)
    {
        import dmangos.world.objects.updatefields : UNIT_NPC_EMOTESTATE;

        me.values.set!UNIT_NPC_EMOTESTATE(emote);
        if (world_ !is null)
            world_.flushCreature(me);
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

    EntityRef hostOwner()
    {
        return EntityRef(me.petOwner ? me.petOwner : me.summon.summoner);
    }

    EntityRef hostOwnerOfUnit(EntityRef who)
    {
        auto c = world_ is null ? null : world_.creatureAt(who.guid);
        return c is null || c.ai is null ? EntityRef.init : c.ai.hostOwner();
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

    // Dungeon scripts:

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

    // -----------------------------------------------------------------------
    // -----------------------------------------------------------------------

    int hostAskDungeon(uint id)
    {
        if (lore is null)
            return 0;
        if (!me.instanceId) // its continent's script
            return world_ is null ? 0 : lore.askWorld(world_.id, EntityRef(me.guid), id);
        return lore.askDungeon(me.instanceId, EntityRef(me.guid), id);
    }

    EntityRef hostSelectTarget(Pick pick, uint filter, uint skip)
    {
        import std.algorithm.sorting : sort;
        import std.random : uniform;
        import dmangos.world.core.defines : Power;
        import dmangos.world.combat.unit : UnitKind;

        if (world_ is null || threat.length == 0)
            return EntityRef.init;
        const self = me.fighter;
        ulong[] list;
        foreach (guid, _; threat)
        {
            auto who = world_.unit(guid);
            if (!who || !who.alive || who.untouchable)
                continue;
            const isPlayer = who.kind == UnitKind.player;
            if ((filter & PickFilter.player) && !isPlayer)
                continue;
            if ((filter & PickFilter.notVictim) && guid == victim)
                continue;
            if (filter & (PickFilter.manaUser | PickFilter.notManaUser))
            {
                const mana = isPlayer ? who.session.state.powerType == Power.mana
                    : who.creature.values.maxMana > 0;
                if (((filter & PickFilter.manaUser) && !mana) || ((filter & PickFilter.notManaUser) && mana))
                    continue;
            }
            if (filter & (PickFilter.inMelee | PickFilter.notInMelee))
            {
                const near = canReachWithMelee(self, who.fighter);
                if (((filter & PickFilter.inMelee) && !near) || ((filter & PickFilter.notInMelee) && near))
                    continue;
            }
            list ~= guid;
        }
        float distance(ulong guid)
        {
            Position at;
            if (!world_.positionOf(guid, at))
                return float.infinity;
            return at.distanceSq(me.position);
        }
        final switch (pick)
        {
        case Pick.random, Pick.topThreat, Pick.bottomThreat:
            list.sort!((a, b) => threat[a] > threat[b] || (threat[a] == threat[b] && a < b));
            break;
        case Pick.nearest:
            list.sort!((a, b) => distance(a) < distance(b));
            break;
        case Pick.farthest:
            list.sort!((a, b) => distance(a) > distance(b));
            break;
        }
        if (skip >= list.length)
            return EntityRef.init;
        final switch (pick)
        {
        case Pick.random:
            return EntityRef(list[uniform(skip, list.length, world_.random)]);
        case Pick.topThreat, Pick.nearest, Pick.farthest:
            return EntityRef(list[skip]);
        case Pick.bottomThreat:
            return EntityRef(list[$ - 1 - skip]);
        }
    }

    size_t hostThreatList(EntityRef[] into)
    {
        import std.algorithm.sorting : sort;

        auto list = threat.keys;
        list.sort!((a, b) => threat[a] > threat[b] || (threat[a] == threat[b] && a < b));
        size_t n;
        foreach (guid; list)
            if (n < into.length)
                into[n++] = EntityRef(guid);
        return n;
    }

    ActionResult hostModifyThreat(EntityRef target, int percent)
    {
        if (!target)
        {
            foreach (guid, ref amount; threat)
                amount = percent <= -100 ? 0 : amount * (100 + percent) / 100.0f;
            return ActionResult.ok;
        }
        if (target.guid !in threat)
            return ActionResult.notHere;
        modifyThreatPercent(target.guid, percent);
        return ActionResult.ok;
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

    void hostTeleport(Location at)
    {
        import dmangos.world.creatures.motion : stopMoving;
        import dmangos.protocol.movement : monsterStop;

        if (world_ is null)
            return;
        stopMoving(me, world_);
        me.movement.position = Position(at.x, at.y, at.z, at.orientation);
        world_.sendToObservers(me.guid, monsterStop(me.guid, me.position, me.spline.id));
        if (auto map = world_)
            map.objectRelocated(me);
    }




    void hostZoneCombat()
    {
        if (world_ !is null)
            scriptZoneCombatPulse();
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


    /// It turns to `facing` (radians), where it stands (CMaNGOS's `SetFacingTo`).
    void scriptFaceTo(float facing)
    {
        import dmangos.vmap.math : Vector3;
        import dmangos.world.creatures.motion : launch;
        import std.typecons : Yes;

        const p = me.position;
        launch(me, world_, [Vector3(p.x, p.y, p.z), Vector3(p.x, p.y, p.z)], Yes.walk, facing);
    }

    void hostFlying(bool on)
    {
        import dmangos.world.creatures.motion : fallToGround;
        import dmangos.world.objects.movement : MovementFlags;

        const wasFlying = me.flyingMovement;
        me.scriptFlying = on;
        if (on)
            me.movement.flags |= MovementFlags.levitating;
        else
        {
            me.movement.flags &= ~MovementFlags.levitating;
            if (wasFlying && world_ !is null)
                fallToGround(me, world_);
        }
    }

    void hostDisplay(uint model)
    {
        if (world_ !is null)
            scriptMorph(0, model);
    }

    ActionResult hostAddThreatOf(EntityRef creature, EntityRef target, float amount)
    {
        return castHost.hostAddThreat(creature, target, amount);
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

    void hostFixate(EntityRef who) { fixated = who.guid; }

    void hostArmor(uint armor)
    {
        me.scriptArmor(armor);
        if (world_ !is null)
            world_.flushCreature(me);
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


    void hostRooted(bool on)
    {
        if (world_ !is null)
            scriptImmobilized(on, combatOnly: true);
        else
            me.scriptRooted = on;
    }


    void hostMoveNow(Location at, uint point, bool run)
    {
        import dmangos.vmap.math : Vector3;
        import dmangos.world.creatures.motion : PointMovement;

        if (evadingHome || !me.alive)
            return;
        if (!inCombat_)
            return hostMoveTo(at, point, run);
        auto move = new PointMovement(Vector3(at.x, at.y, at.z), at.orientation, !run, null);
        move.notifyScript = true;
        move.arrivalPoint = point;
        me.generator = move;
        if (world_ !is null)
        {
            move.initialize(me, world_);
            world_.wake(me.guid);
        }
    }

    void hostPauseSpellList(bool on) { spellListPaused = on; }

    void hostSpellList(uint id)
    {
        chooseSpellList(id);
    }

    ubyte hostClassOf(EntityRef who)
    {
        import dmangos.world.combat.unit : UnitKind;

        if (world_ is null || !who.isPlayer)
            return 0;
        auto unit = world_.unit(who.guid);
        return unit && unit.kind == UnitKind.player ? unit.session.state.values.getByte!UNIT_FIELD_BYTES_0(1) : 0;
    }

    void hostAddThreat(EntityRef who, float amount)
    {
        if (world_ is null || !me.alive)
            return;
        if (auto other = world_.unit(who.guid))
            addThreat(other, amount);
    }

    // -----------------------------------------------------------------------
    // `CreatureHost`
    // -----------------------------------------------------------------------

    /// The session of a player on its map; null if `who` is no player here.
    private auto playerSession(EntityRef who)
    {
        import dmangos.world.combat.unit : UnitKind;

        if (world_ is null || !who.isPlayer)
            return null;
        auto unit = world_.unit(who.guid);
        return unit && unit.kind == UnitKind.player && unit.session.state !is null ? unit.session : null;
    }

    uint hostLevelOf(EntityRef who)
    {
        import dmangos.world.objects.updatefields : UNIT_FIELD_LEVEL;

        if (who.guid == me.guid)
            return me.values.level;
        if (auto session = playerSession(who))
            return session.state.values.level;
        if (auto c = world_ is null ? null : world_.creatureAt(who.guid))
            return c.values.level;
        return 0;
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
        auto session = playerSession(player);
        if (session is null)
            return;
        final switch (window)
        {
        case NpcWindow.vendor:
            session.scriptHooks.openWindow(me.guid, false);
            break;
        case NpcWindow.trainer:
            session.scriptHooks.openWindow(me.guid, true);
            break;
        }
    }

    void hostWalkPath(uint pathId, bool run) { scriptWalkPath(pathId, run, 0, byEntry: false); }

    void hostWalkTablePath(uint pathId, bool run) { scriptWalkPath(pathId, run, 0, byEntry: false, fromTable: true); }

    void hostWalkScriptPath(uint pathId, bool run) { scriptWalkPath(pathId, run, 0, byEntry: true, fromScript: true); }

    void hostWander(float radius) { scriptChangeMovement(1, cast(int) radius, asDefault: true); }

    ActionResult hostYellToZone(EntityRef speaker, uint text)
    {
        import dmangos.protocol.chat : monsterChatPacket;
        import dmangos.protocol.worldstate : playSound;
        import dmangos.world.session.opcodes : ChatType;

        const said = lore is null || world_ is null ? null : lore.broadcastText(text);
        auto who = speaker.guid == me.guid ? me : said is null ? null : world_.creatureAt(speaker.guid);
        if (said is null || who is null)
            return ActionResult.notHere;
        const zone = lore.zoneAndAreaAt(who.spawn.map, who.position)[0];
        const packet = monsterChatPacket(ChatType.CHAT_MSG_MONSTER_YELL, who.guid, who.template_.name,
            said.text(female: false));
        foreach (player; world_.playersNow()) // the copy, or on a continent the players in its zone
            if (me.instanceId || (player.state !is null && player.state.zone == zone))
            {
                player.deliver(packet);
                if (said.sound)
                    player.deliver(playSound(said.sound));
            }
        return ActionResult.ok;
    }

    uint hostAreaId() { return lore is null ? 0 : lore.zoneAndAreaAt(me.spawn.map, me.position)[1]; }

    /// Its path `pathId` (`hostWalkPath`; `byEntry`: its entry's, not its spawn's own; `fromTable`: the `waypoint_path`
    /// path of that id, no creature's; `fromScript`: its entry's `script_waypoint` path), heading first for its point
    /// `from` (0: its first).
    package void scriptWalkPath(uint pathId, bool run, uint from, bool byEntry, bool fromTable = false,
        bool fromScript = false)
    {
        import dmangos.world.creatures.motion : WaypointGait, WaypointMovement, WaypointNode;

        const store = lore is null ? null : lore.worldData.waypoints;
        const(WaypointNode)[] path = lore is null ? null : fromScript
            ? (store is null ? null : store.scriptPath(me.spawn.entry, pathId)) : !fromTable
            ? lore.creaturePath(me.spawn.entry, byEntry ? 0 : me.spawn.guid, pathId)
            : store is null ? null : store.path(pathId);
        if (path.length == 0)
            return;
        if (run)
        {
            auto running = path.dup;
            foreach (ref node; running)
                if (node.gait == WaypointGait.default_)
                    node.gait = WaypointGait.run;
            path = running;
        }
        auto next = new WaypointMovement(path, linear: false, pathId);
        if (from)
            next.startAt(from);
        if (inCombat_ || evadingHome)
        {
            outOfCombat = next; // once home from the fight
            return;
        }
        me.generator = next;
        if (world_ !is null)
        {
            next.initialize(me, world_);
            world_.wake(me.guid);
        }
    }

    ActionResult hostSendHome(EntityRef creature)
    {
        auto c = creature.guid == me.guid ? me : scriptCreature(creature);
        if (c is null || !c.alive || lore is null || world_ is null)
            return ActionResult.notHere;
        if (c.ai.inCombat)
            return ActionResult.notAllowed;
        lore.sendCreatureHome(world_, c);
        return ActionResult.ok;
    }

    void hostZoneUnderAttack(EntityRef attacker)
    {
        if (lore !is null && world_ !is null)
            lore.zoneUnderAttack(world_, me, attacker.guid);
    }

    bool hostDisruptEngineer(EntityRef who)
    {
        auto session = playerSession(who);
        if (me.template_.entry != 16230 || !me.alive || session is null) return false;
        const spell = lore.spellInfo(31315);
        if (spell is null) return false;
        const rune = spell.reagents[0], count = spell.casting.reagentCount[0];
        if (rune <= 0 || !count || session.state.inventory.count(rune) < count) return false;
        if (session.scriptHooks.scriptCast(spell.id, me.guid, true) != ActionResult.ok) return false;
        session.gmActions.takeItem(rune, count);
        if (auto map = world_)
            if (const shield = hostObjectNearby(181142, 3))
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

    // The war effort:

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

    void hostLearnTitle(EntityRef player, uint title)
    {
        if (auto session = playerSession(player))
            if (const row = session.env.clientData.charTitles.lookup(title))
                session.honor.learnTitle(row.bitIndex);
    }

    bool hostGameEventActive(uint id, bool holiday)
    {
        if (lore is null || lore.worldData.npcs is null)
            return false;
        const conditions = lore.worldData.npcs.conditions;
        auto active = holiday ? conditions.holidayActive : conditions.eventActive;
        return active !is null && active(id);
    }

    ubyte hostGender()
    {
        import dmangos.world.objects.updatefields : UNIT_FIELD_BYTES_0;

        return me.values.getByte!UNIT_FIELD_BYTES_0(2);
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

    ActionResult hostWhisper(uint text, EntityRef player)
    {
        import dmangos.protocol.chat : monsterChatPacket;
        import dmangos.world.session.opcodes : ChatType, Language;

        const row = lore is null || world_ is null ? null : lore.broadcastText(text);
        if (row is null)
            return ActionResult.failed;
        auto other = world_.unit(player.guid);
        if (!other)
            return ActionResult.notHere;
        other.tell(monsterChatPacket(ChatType.CHAT_MSG_MONSTER_WHISPER, me.guid, me.template_.name, row.text(female: false),
            Language.LANG_UNIVERSAL, player.guid));
        return ActionResult.ok;
    }
}
