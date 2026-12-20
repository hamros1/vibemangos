/**
 * A creature's script (docs/SCRIPTING.md): `CreatureAI` is its host (`CreatureHost`), raises its
 * events at the moments of the fight, ticks its schedules, and carries its state when the creature
 * moves to another node. Every action a script asks for goes through what the AI and its spells
 * already do, with their rules. Mixed into `dmangos.world.creatures.ai.CreatureAI`.
 *
 * Here: the script, its state and its events. What it may ask for is in the modules beside this one, one per kind
 * of work, as `CreatureHost` is made of parts.
 */
module dmangos.world.creatures.scripthost;

import std.typecons : Flag, No, Yes;

/// See the module documentation.
mixin template CreatureScripting()
{
    import dmangos.scripting.api;
    import dmangos.bytes : ByteReader, ByteWriter;
    import dmangos.scripting.registry : ScriptHandle, ScriptRuntime;
    import dmangos.scripting.api : MovementDone;

    import dmangos.world.creatures.scripthost.casting : ScriptCasting;
    import dmangos.world.creatures.scripthost.combat : ScriptCombat;
    import dmangos.world.creatures.scripthost.encounter : ScriptEncounter;
    import dmangos.world.creatures.scripthost.motion : ScriptMotion;
    import dmangos.world.creatures.scripthost.objects : ScriptObjects;
    import dmangos.world.creatures.scripthost.players : ScriptPlayers;
    import dmangos.world.creatures.scripthost.search : ScriptSearch;
    import dmangos.world.creatures.scripthost.self : ScriptSelf;
    import dmangos.world.creatures.scripthost.speech : ScriptSpeech;
    import dmangos.world.creatures.scripthost.spells : CreatureSpellScripts;
    import dmangos.world.creatures.scripthost.units : ScriptUnits;
    import dmangos.world.creatures.scripthost.vehicles : ScriptVehicles;
    import dmangos.world.creatures.scripthost.worldevents : ScriptWorldEvents;

    mixin ScriptSelf;
    mixin ScriptMotion;
    mixin ScriptSpeech;
    mixin ScriptCombat;
    mixin ScriptCasting;
    mixin ScriptUnits;
    mixin ScriptSearch;
    mixin ScriptObjects;
    mixin ScriptEncounter;
    mixin ScriptPlayers;
    mixin ScriptVehicles;
    mixin ScriptWorldEvents;
    mixin CreatureSpellScripts;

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
    @property bool scripted() const { return cast(bool) behaviour; }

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
        speakAt(event);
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
        import dmangos.world.creatures.eventai : summonCleanupSignal;

        if (id == summonCleanupSignal)
        {
            if (from && from.guid == me.summon.summoner)
                despawnFor(0);
            return;
        }
        raiseScript(Signal(from, id, value));
        if (world_ !is null)
            world_.wake(me.guid);
    }

    /// A spell script acts on it (`dmangos.world.spells.scriptactions`): through its own script's host, on `map`.
    CreatureHost hostIn()
    {
        return this;
    }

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
        if (script !is null)
            script.forgetSummon(summoned);
        raiseScript(SummonedDied(EntityRef(summoned), EntityRef.init, true));
    }

    package(dmangos.world) void eventAiCorpseRemoved()
    {
        if (script !is null)
            script.corpseRemoved(this);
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
}
