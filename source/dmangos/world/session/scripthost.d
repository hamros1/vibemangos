/**
 * The player's session as the host of spell and area trigger scripts (docs/SCRIPTING.md): a spell
 * script runs when a dummy or script effect of the player's spell hits (`EffectHit`), an area
 * trigger script when the player walks into its trigger (`TriggerEntered`); both act through the
 * session, by the rules its own actions follow. Mixed into `dmangos.world.session.Character`.
 */
module dmangos.world.session.scripthost;

import std.typecons : Flag, No, Yes;
import dmangos.world.character.player : DeathState;
import dmangos.world.core.map : Map;
import dmangos.world.spells.auras : Aura;
import dmangos.world.spells.difficulty : hasScriptAura, removeScriptAura;
static import dmangos.world.spells.scriptactions;
import dmangos.world.spells.modifiers : SpellModOp;

/// See the module documentation.
final class ScriptHooks
{
    import dmangos.world.character.death : Death;
    import dmangos.world.gm.actions : GmActions;
    import dmangos.world.creatures.npchandlers : NpcServices;
    import dmangos.world.character.spellbook : Spellbook;
    import dmangos.world.spells.spellhandlers : Spells;
    import dmangos.world.spells.classspells : ClassRules;
    import dmangos.world.character.roles : peer, PlayerPresence;
    import dmangos.world.character : Character;
    import dmangos.scripting.registry : ScriptRuntime;
    import dmangos.scripting.rulebook : RuleBook;
    import dmangos.world.character : PlayerDirectory;
    import dmangos.world.core.context : WorldContext;
    import dmangos.world.core.scriptworld : ScriptWorld;
    import dmangos.world.core.worldenvironment : WorldEnvironment;
    import dmangos.world.spells.remotespells : RemoteSpells;
    import dmangos.world.session : Handles, WorldState;
    import dmangos.bytes;

    private PlayerPresence me;
    private Character character; // the whole player, for what takes it
    // The player's other parts it calls (`handPeers`).
    @peer private
    {
        ClassRules classRules;
        Death death;
        GmActions gmActions;
        NpcServices npcs;
        Spellbook spellbook;
        Spells spells;
    }

    // What it uses of the world, handed at construction.
    private WorldContext context;
    private WorldEnvironment env;
    private PlayerDirectory players;
    private RemoteSpells remoteSpells;
    private ScriptWorld scripting;
    private ScriptRuntime scripts;

    ///
    this(Character me,
         WorldContext context,
         WorldEnvironment env,
         PlayerDirectory players,
         RemoteSpells remoteSpells,
         ScriptWorld scripting,
         ScriptRuntime scripts)
    {
        this.me = me;
        this.character = me;
        this.context = context;
        this.env = env;
        this.players = players;
        this.remoteSpells = remoteSpells;
        this.scripting = scripting;
        this.scripts = scripts;
    }

    import dmangos.scripting.api : ActionResult, AreaTriggerContext, AreaTriggerHost, AuraProcced, CastRefusal,
        EventContext, EventStarted, EffectHit,
        EntityRef, Location, NpcWindow, ProcSpell, QuestProgress, SpellContext, SpellHost, StandState, TriggerEntered;
    import dmangos.scripting.registry : ScriptHandle;
    import dmangos.world.spells : SpellInfo;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import dmangos.protocol.updatefields : UNIT_FIELD_HEALTH;

    private const(SpellInfo)* scriptSpell; // the spell whose script is running

    /**
     * A dummy or script effect `i` of `spell` hit `target`: the spell's script hears of it; true if it
     * consumed the effect (its database script does not run).
     */
    package(dmangos.world) bool spellEffect(const(SpellInfo)* spell, size_t i, ulong target, int value,
        bool triggered = false)
    {
        auto handle = scripting.spellScript(spell.id);
        if (!handle)
            return false;
        const outer = scriptSpell; // (a script's cast runs scripts of its own)
        scriptSpell = spell;
        scope (exit)
            scriptSpell = outer;
        auto c = SpellContext(scriptHost);
        scripts.raise(handle, c, EffectHit(EntityRef(me.state.guid), EntityRef(target), cast(ubyte) i, value,
            EntityRef.init, triggered));
        return c.consumed;
    }

    /// Where this player's cast of `spell` aimed at a place falls, as its script has it (`scriptDestination`).
    package(dmangos.world) void chooseDestination(const(SpellInfo)* spell, ref SpellTargets targets)
    {
        import dmangos.world.objects.movement : Position;
        import dmangos.world.spells.scripthooks : scriptDestination;

        auto at = Position(targets.dest[0], targets.dest[1], targets.dest[2]);
        if (me.map is null || !scripting.spellScript(spell.id) || !scriptDestination(spell, at, (targets.mask
                & TargetFlags.destLocation) != 0, me.state.position, env.clientData, me.map.random, this))
            return;
        targets.mask |= TargetFlags.destLocation;
        targets.dest = [at.x, at.y, at.z];
    }

    /// This player's `spell` falls at `at`: where its script puts it instead (`DestinationChosen`); false if it left it.
    package(dmangos.world) bool destinationScript(const(SpellInfo)* spell, ref Location at)
    {
        import dmangos.scripting.api : DestinationChosen;

        auto handle = scripting.spellScript(spell.id);
        if (!handle)
            return false;
        const outer = scriptSpell;
        scriptSpell = spell;
        scope (exit)
            scriptSpell = outer;
        auto c = SpellContext(scriptHost);
        scripts.raise(handle, c, DestinationChosen(EntityRef(me.state.guid), at));
        if (c.destinationMoved)
            at = c.destination;
        return c.destinationMoved;
    }

    /// A direct damage effect `i` of this player's `spell` is about to strike `target` for `value`: what the spell's
    /// script makes of the amount (`EffectDamage`: Gruul's Shatter, less the farther), or `value` as it is.
    package(dmangos.world) int effectDamageScript(const(SpellInfo)* spell, size_t i, ulong target, int value,
        uint struck = 0)
    {
        import dmangos.scripting.api : EffectDamage;

        auto handle = scripting.spellScript(spell.id);
        if (!handle)
            return value;
        const outer = scriptSpell; // (a script's cast runs scripts of its own)
        scriptSpell = spell;
        scope (exit)
            scriptSpell = outer;
        auto c = SpellContext(scriptHost);
        scripts.raise(handle, c, EffectDamage(EntityRef(me.state.guid), EntityRef(target), cast(ubyte) i, value, struck));
        return c.amountChanged ? c.amount : value;
    }

    /// An aura of this player's `spell` (its effect `i`, of `amount`) went onto `target`: the spell's script hears of it.
    package(dmangos.world) void auraApplied(const(SpellInfo)* spell, size_t i, ulong target, int amount)
    {
        import dmangos.scripting.api : AuraApplied;

        auto handle = scripting.spellScript(spell.id);
        if (!handle)
            return;
        const outer = scriptSpell; // (a script's cast runs scripts of its own)
        scriptSpell = spell;
        scope (exit)
            scriptSpell = outer;
        auto c = SpellContext(scriptHost);
        scripts.raise(handle, c, AuraApplied(EntityRef(me.state.guid), EntityRef(target), cast(ubyte) i, amount));
    }

    /// A periodic effect `i` of this player's aura ticks on `target`: what the tick does, as the
    /// spell's script has it (Curse of Agony's ramp).
    package(dmangos.world) int auraTick(const(SpellInfo)* spell, size_t i, ulong target, uint tick, uint ticks, int amount)
    {
        import dmangos.scripting.api : AuraTicked;

        auto handle = scripting.spellScript(spell.id);
        if (!handle)
            return amount;
        const outer = scriptSpell; // (a script's cast runs scripts of its own)
        scriptSpell = spell;
        scope (exit)
            scriptSpell = outer;
        auto c = SpellContext(scriptHost);
        scripts.raise(handle, c, AuraTicked(EntityRef(me.state.guid), EntityRef(target), cast(ubyte) i, tick,
            ticks, amount));
        return c.amountChanged ? c.amount : amount;
    }

    /**
     * A tick of an aura on this player that its spell's script runs here, whoever cast it: a creature's periodic
     * trigger (Detonate Mana, Frost Blast), any periodic dummy (Brewfest's ram's pace); true if the script did
     * (`SpellContext.consume`), and a trigger's own spell is not cast.
     */
    package(dmangos.world) bool scriptedAuraTick(Aura aura, size_t i)
    {
        return raiseTick(aura, i, aura.amount[i]).consumed;
    }

    /// Ditto, a creature's damage over time on this player: what its spell's script makes of `amount` this tick.
    /// (A player's reaches here too when its caster is on another node: its amount stands.)
    package(dmangos.world) int scriptedTickAmount(Aura aura, size_t i, int amount)
    {
        import dmangos.world.objects : isPlayerGuid;

        return isPlayerGuid(aura.caster) ? amount : raiseTick(aura, i, amount).amount;
    }

    private static struct TickOutcome { bool consumed; int amount; }

    private TickOutcome raiseTick(Aura aura, size_t i, int amount)
    {
        import dmangos.scripting.api : AuraTicked;

        auto handle = scripting.spellScript(aura.spell.id);
        if (!handle || aura.period[i] <= 0)
            return TickOutcome(amount: amount);
        const outer = scriptSpell;
        scriptSpell = aura.spell;
        scope (exit)
            scriptSpell = outer;
        auto c = SpellContext(scriptHost);
        const ticks = aura.maxDuration > 0 ? aura.maxDuration / aura.period[i] : 0;
        scripts.raise(handle, c, AuraTicked(EntityRef(aura.caster), EntityRef(me.state.guid), cast(ubyte) i,
            aura.tickNumber(i), ticks, amount));
        return TickOutcome(c.consumed, c.amountChanged ? c.amount : amount);
    }

    /**
     * Spell scripts of items, quests and the world: `event` (a cast's, an aura's) reaches `spell`'s script, if
     * it has one, around this player; true if the script refused the cast (`CastChecked`), for `refusal`.
     */
    package(dmangos.world) bool spellEvent(E)(const(SpellInfo)* spell, const auto ref E event, out CastRefusal refusal)
    {
        auto handle = scripting.spellScript(spell.id);
        if (!handle)
            return false;
        auto outer = scriptSpell;
        scriptSpell = spell;
        scope (exit)
            scriptSpell = outer;
        auto c = SpellContext(scriptHost);
        scripts.raise(handle, c, event);
        refusal = c.refusal;
        return c.refused;
    }

    /// ditto, but for an event no script refuses.
    package(dmangos.world) void spellEvent(E)(const(SpellInfo)* spell, const auto ref E event)
    {
        CastRefusal refusal;
        spellEvent(spell, event, refusal);
    }

    /// The targets of area effect `i` of this player's `spell` its script keeps (`TargetChecked`): all if it has none,
    /// at random of more than its `keepAtMost`.
    package(dmangos.world) ulong[] pickTargets(const(SpellInfo)* spell, size_t i, ulong[] targets)
    {
        import dmangos.scripting.api : TargetChecked;
        import std.random : randomShuffle;

        auto handle = scripting.spellScript(spell.id);
        if (!handle || targets.length == 0)
            return targets;
        const outer = scriptSpell;
        scriptSpell = spell;
        scope (exit)
            scriptSpell = outer;
        ulong[] kept;
        uint most;
        foreach (guid; targets)
        {
            auto c = SpellContext(scriptHost);
            scripts.raise(handle, c, TargetChecked(EntityRef(me.state.guid), EntityRef(guid), cast(ubyte) i));
            if (c.keptAtMost)
                most = c.keptAtMost;
            if (!c.excluded)
                kept ~= guid;
        }
        if (most && kept.length > most)
            kept = randomShuffle(kept, me.map.random)[0 .. most];
        return kept;
    }

    /// `spell`'s aura on this player procs: whether its script did what the proc does, or `refused` it.
    package(dmangos.world) bool auraProcced(const(SpellInfo)* spell, const AuraProcced event, out bool refused,
        out const(ProcSpell)[] casts)
    {
        auto handle = scripting.spellScript(spell.id);
        if (!handle)
            return false;
        const outer = scriptSpell; // (a script's cast runs scripts of its own)
        scriptSpell = spell;
        scope (exit)
            scriptSpell = outer;
        auto c = SpellContext(scriptHost);
        scripts.raise(handle, c, event);
        refused = c.refused;
        casts = c.procCasts;
        return c.consumed;
    }

    /// Combat done by the player bearing a script's aura (for example Overlord's Brand).
    package(dmangos.world) void auraCombatOutput(scope Aura[] auras, ulong target, uint amount, bool healing)
    {
        import dmangos.scripting.api : AuraCombatOutput, EntityRef;
        import dmangos.world.spells.ids : AuraType;

        Aura[] watching;
        foreach (aura; auras)
            if (aura.has(AuraType.dummy) && scripts.rule(aura.spell.id).observesCombatOutput)
                watching ~= aura;
        foreach (aura; watching)
            spellEvent(aura.spell, AuraCombatOutput(EntityRef(aura.caster), EntityRef(me.state.guid),
                EntityRef(target), amount, healing));
    }

    /// Whether effect `i` of its player's cast of `spell` fails its chance `percent` (`SpellRule.effectChances`): if
    /// so, the spell's script hears `EffectFailed` (Goblin Jumper Cables).
    package(dmangos.world) bool effectFails(const(SpellInfo)* spell, size_t i, ubyte percent)
    {
        import dmangos.scripting.api : EffectFailed;
        import dmangos.world.spells.effects : rollEffectChance;

        if (me.map is null || rollEffectChance(me.map.random, percent))
            return false;
        spellEvent(spell, EffectFailed(EntityRef(me.state.guid), cast(ubyte) i));
        return true;
    }

    /// Scripted event `event` (started by `source`, at `target`) reached its script, around this player: true if the
    /// script consumed it.
    package(dmangos.world) bool eventScript(ScriptHandle handle, uint event, ulong source, ulong target)
    {
        auto c = EventContext(scriptHost);
        scripts.raise(handle, c, EventStarted(event, EntityRef(source), EntityRef(target)));
        return c.consumed;
    }

    /// The player walked into area trigger `id` (at `at`): its script hears of it; true if it consumed it.
    package(dmangos.world) bool areaTrigger(uint id, Location at)
    {
        auto handle = scripting.areaTriggerScript(id);
        if (!handle)
            return false;
        auto c = AreaTriggerContext(scriptHost);
        scripts.raise(handle, c, TriggerEntered(EntityRef(me.state.guid), id, at));
        return c.consumed;
    }


    /// A script gives this player `count` of `entry`: onto stacks first, then free slots, as many as
    /// fit (as a quest's reward is given). How many it got.
    public uint giveItem(uint entry, uint count)
    {
        if (me.state is null || count == 0)
            return 0;
        return gmActions.giveItem(entry, count, Yes.received, No.created); // received, not created: as a quest's (design audit B10)
    }

    /// Where this player stands with `quest` (`UnitRef.questStatusOf`).
    public QuestProgress questStatusOf(uint quest)
    {
        import dmangos.world.character.quests : QuestState;

        if (me.state is null)
            return QuestProgress.none;
        if (auto q = quest in me.state.questStatus)
        {
            if (q.rewarded)
                return QuestProgress.rewarded;
            switch (q.status)
            {
            case QuestState.incomplete:
                return QuestProgress.incomplete;
            case QuestState.complete:
                return QuestProgress.complete;
            case QuestState.failed:
                return QuestProgress.failed;
            default:
                return QuestProgress.none;
            }
        }
        return QuestProgress.none;
    }

    /// The script contexts' side of the session (the interfaces are implemented here, not by the
    /// session class: a mixin's methods come too late for that).
    private final class ScriptHost : SpellHost, AreaTriggerHost
    {
        uint hostSpellId() { return this.outer.hostSpellId(); }
        ActionResult hostCastFrom(EntityRef caster, uint spellId, EntityRef target, bool triggered) { return this.outer.hostCastFrom(caster, spellId, target, triggered); }
        ActionResult hostDamage(EntityRef target, uint amount) { return this.outer.hostDamage(target, amount); }
        ActionResult hostEnergize(EntityRef target, ubyte power, int amount) { return this.outer.hostEnergize(target, power, amount); }
        uint hostHealth(EntityRef who) { return this.outer.hostHealth(who); }
        void hostQuestEvent(EntityRef who, uint quest) { this.outer.hostQuestEvent(who, quest); }
        void hostKillCredit(EntityRef who, uint entry) { this.outer.hostKillCredit(who, entry); }
        EntityRef hostSummonAt(uint entry, Location at, uint despawnMs, EntityRef attack) { return this.outer.hostSummonAt(entry, at, despawnMs, attack); }
        Location hostLocationOf(EntityRef who)
        {
            import dmangos.world.objects.movement : Position;

            Position at;
            if (me.map is null || !me.map.positionOf(who.guid, at))
                return Location.init;
            return Location(at.x, at.y, at.z, at.orientation);
        }
        ActionResult hostPlaceTrap(uint entry, Location at, uint seconds, uint fuseMs)
        {
            import dmangos.world.objects.movement : Position;

            if (me.map is null)
                return ActionResult.notHere;
            return remoteSpells.placeFusedTrap(me.map, entry, Position(at.x, at.y, at.z, at.orientation), seconds, fuseMs)
                ? ActionResult.ok : ActionResult.failed;
        }
        RuleBook hostTriggerRules() { return env.worldData.creatureRules; }
        ActionResult hostSignalCreature(EntityRef to, uint id, int value) { return this.outer.hostSignalCreature(to, id, value); }
        QuestProgress hostQuestStatusOf(EntityRef who, uint quest) { return this.outer.hostQuestStatusOf(who, quest); }
        EntityRef hostCreatureNear(uint entry, Location at, float range) { return this.outer.hostCreatureNear(entry, at, range); }
        void hostSignalDungeon(uint id, int value) { this.outer.hostSignalDungeon(id, value); }
        bool hostHasItem(EntityRef who, uint item) { return this.outer.hostHasItem(who, item); }
        int hostAskDungeon(uint id) { return this.outer.hostAskDungeon(id); }
        void hostLog(string text) { this.outer.hostLog(text); }
        ActionResult hostTeleportPlayer(EntityRef who, Location at) { return this.outer.hostTeleportPlayer(who, at); }
        bool hostHasAura(EntityRef who, uint spell) { return this.outer.hostHasAura(who, spell); }
        ActionResult hostModifyThreat(EntityRef creature, EntityRef target, int percent) { return this.outer.hostModifyThreat(creature, target, percent); }
        // Class spells (`dmangos.world.spells.classspells`):
        ActionResult hostCastCustom(EntityRef caster, uint spellId, EntityRef target, int[3] values, ubyte which) { return this.outer.classRules.hostCastCustom(caster, spellId, target, values, which); }
        ActionResult hostSetPower(EntityRef who, ubyte power, int value) { return this.outer.classRules.hostSetPower(who, power, value); }
        float hostDamageMultiplier(ubyte effect) { return scriptSpell is null || effect > 2 ? 1 : scriptSpell.casting.dmgMultiplier[effect]; }
        uint hostResetCooldowns(EntityRef who, uint family, uint schoolMask, uint except) { return this.outer.classRules.hostResetCooldowns(who, family, schoolMask, except); }
        uint hostResetCooldownsOf(EntityRef who, uint family, ulong familyMask, uint except) { return this.outer.classRules.hostResetCooldownsOf(who, family, familyMask, except); }
        int hostEffectValue(ubyte effect)
        {
            import dmangos.world.spells.casting : effectValue;
            import std.random : uniform01;

            return scriptSpell is null || effect > 2 ? 0
                : effectValue(*scriptSpell, effect, me.state.level, uniform01(me.map.random));
        }
        ActionResult hostCastHighestRank(EntityRef who, uint firstRank, bool resetCooldown) { return this.outer.classRules.hostCastHighestRank(who, firstRank, resetCooldown); }
        int hostAffectingAuraTotal(EntityRef who, ubyte auraType) { return scriptSpell is null ? 0 : this.outer.classRules.affectingAuraTotal(who, scriptSpell, auraType); }
        int hostSpellPower(EntityRef who) { return scriptSpell is null || who.guid != me.state.guid ? 0 : cast(int) spells.spellDamageBonus(scriptSpell, scriptSpell.casting.school); }
        ActionResult hostSetHealth(EntityRef who, uint health)
        {
            if (who.guid != me.state.guid) // a creature's
                return dmangos.world.spells.scriptactions.setCreatureHealth(me.map, who, health);
            if (me.state.deathState != DeathState.alive)
                return ActionResult.notAllowed;
            const most = me.state.values.maxHealth;
            me.state.values.setHealth(health == 0 ? 1 : health > most ? most : health);
            me.flushPlayerChanges();
            return ActionResult.ok;
        }
        // Spell scripts of items, quests and the world (`dmangos.world.spells.scriptactions`):
        private Map scriptWorld() { return me.map; }
        import dmangos.world.spells.scriptactions : SpellScriptActions;
        mixin SpellScriptActions;
        import dmangos.world.spells.scripthooks : SpellScriptHooks;
        mixin SpellScriptHooks;
        void hostKillCreditAt(EntityRef who, uint entry) { this.outer.hostKillCredit(who, entry); }
        ActionResult hostSayAt(EntityRef speaker, int entry, EntityRef target)
        {
            if (speaker.guid == me.state.guid)
                return this.outer.sayAsPlayer(entry, target.guid);
            auto c = me.map is null ? null : me.map.creatureAt(speaker.guid);
            if (c is null || c.ai is null)
                return ActionResult.notHere;
            if (entry > 0) // a `broadcast_text` row
                return c.ai.hostSayBroadcast(speaker, entry, target);
            return c.ai.sayScriptFor(entry, target);
        }


        bool hostLocationOf(EntityRef who, out Location at)
        {
            import dmangos.world.objects.movement : Position;

            Position p;
            if (me.map is null || !me.map.positionOf(who.guid, p))
                return false;
            at = Location(p.x, p.y, p.z, p.orientation);
            return true;
        }

        uint hostHealthPercentOf(EntityRef who)
        {
            if (me.map is null)
                return uint.max;
            auto unit = me.map.unit(who.guid);
            return unit ? unit.healthPercent : uint.max;
        }

        uint hostRespawnObjectsNear(uint entry, Location at, float range, uint seconds)
        {
            return me.map is null ? 0 : context.respawnObjectsNear(me.map, entry, at, range, seconds);
        }

        ActionResult hostAiEvent(EntityRef creature, uint type, EntityRef invoker)
        {
            auto c = me.map is null ? null : me.map.creatureAt(creature.guid);
            if (c is null || c.ai is null || !c.alive)
                return ActionResult.notHere;
            if (c.ai.inCombat)
                return ActionResult.notAllowed;
            c.ai.aiEventFrom(type, c, invoker.guid);
            return ActionResult.ok;
        }

        uint hostCompanionEntry(EntityRef who)
        {
            import dmangos.world.creatures.creature : Creature;

            auto c = sessionHere(who);
            if (c is null || !c.spells.companion || me.map is null)
                return 0;
            auto pet = cast(Creature) me.map.findObject(c.spells.companion);
            return pet is null ? 0 : pet.spawn.entry;
        }

        size_t hostCreaturesNear(Location at, uint entry, float range, EntityRef[] into)
        {
            import dmangos.world.objects.movement : Position;

            size_t n;
            if (me.map !is null)
                foreach (c; me.map.creaturesNear(Position(at.x, at.y, at.z), range))
                    if (c.alive && (entry == 0 || c.spawn.entry == entry) && n < into.length)
                        into[n++] = EntityRef(c.guid);
            return n;
        }

        ActionResult hostRemoveAuraOf(EntityRef who, uint spell)
        {
            if (me.map is null)
                return ActionResult.notHere;
            auto unit = me.map.unit(who.guid);
            if (!unit)
                return ActionResult.notHere;
            unit.removeScriptAura(spell);
            return ActionResult.ok;
        }

        void hostFlagForPvP(EntityRef who)
        {
            if (auto other = sessionHere(who))
            {
                other.pvp.updatePvP(Yes.state);
                other.flushPlayerChanges();
            }
        }

        bool hostUseObjectNear(uint entry, Location at, float range)
        {
            import dmangos.world.objects.gameobject : GameObject, GoLootState;
            import dmangos.world.objects.movement : Position;
            import dmangos.world.objects.scriptrunner : ObjectScripts;

            if (me.map is null)
                return false;
            const guid = ObjectScripts.nearestGameObject(me.map, Position(at.x, at.y, at.z), entry, range);
            auto go = guid ? cast(GameObject) me.map.findObject(guid) : null;
            if (go is null || go.lootState != GoLootState.ready)
                return false;
            go.useDoorOrButton(me.map);
            return true;
        }

        bool hostInCombat(EntityRef who)
        {
            if (auto other = sessionHere(who))
                return other.melee.inCombat;
            auto c = me.map is null ? null : me.map.creatureAt(who.guid);
            return c !is null && c.ai !is null && c.ai.inCombat;
        }
    }

    /// A creature's script opens its goods, its training, the bank or the letters for this player.
    public void openWindow(ulong npc, NpcWindow window)
    {
        npcs.openWindow(npc, window);
    }

    /// This player casts `spell` at `target` (itself if nothing) for a creature's script.
    public ActionResult scriptCast(uint spell, ulong target, bool triggered)
    {
        if (me.state is null)
            return ActionResult.notHere;
        return hostCastFrom(EntityRef(me.state.guid), spell, EntityRef(target), triggered);
    }

    /// A script takes `copper` of this player's money; false (nothing taken) if it has less.
    public bool takeMoney(uint copper)
    {
        import dmangos.world.core.money : Copper;

        if (me.state is null || !me.state.canAfford(Copper(copper)))
            return false;
        me.state.pay(Copper(copper));
        me.flushPlayerChanges();
        return true;
    }

    /// Whether this player wears an item that needs `spell` (`item_template.requiredspell`).
    public bool wearsItemNeeding(uint spell)
    {
        import dmangos.world.core.defines : equipmentSlotEnd;

        if (me.state is null || spell == 0)
            return false;
        foreach (ubyte slot; 0 .. equipmentSlotEnd)
            if (const item = me.state.inventory.equipped(slot))
                if (item.proto.requiredSpell == spell)
                    return true;
        return false;
    }

    /**
     * This player forgets `spell` (a specialization), what a trainer teaches only to those who know it (an
     * armorsmith's own plans: CMaNGOS's `spell_forget_*` lists, each such spell of the trainers'), and the recipes it
     * learned from the items that need it (a plan's or a pattern's learning spell teaches the recipe).
     */
    public void unlearnSpecialization(uint spell)
    {
        import std.algorithm.searching : canFind;
        import dmangos.world.spells.ids : SpellEffect;

        if (me.state is null)
            return;
        spellbook.unlearn(spell);
        foreach (lists; [env.worldData.npcs.trainers, env.worldData.npcs.trainerTemplates])
            foreach (lessons; lists.byValue)
                foreach (ref lesson; lessons)
                    if (spell && lesson.reqAbility[].canFind(spell))
                        spellbook.unlearn(lesson.learnedSpell ? lesson.learnedSpell : lesson.spell);
        foreach (ref item; env.worldData.items)
        {
            if (item.requiredSpell != spell)
                continue;
            foreach (ref use; item.details.spells)
                if (const teaching = use.id ? env.worldData.spells.spell(use.id) : null)
                    foreach (i; 0 .. 3)
                        if (teaching.effect[i] == SpellEffect.learnSpell && teaching.triggerSpell[i])
                            spellbook.unlearn(teaching.triggerSpell[i]);
        }
    }

    /**
     * This player uses item `entry` (at `target`): the item's script hears of it; true
     * if it refused the use (the item's spell is not cast).
     */
    package(dmangos.world) bool itemScript(uint entry, ulong target)
    {
        import dmangos.scripting.api : ItemContext, ItemUsed;

        auto handle = scripting.itemScript(entry);
        if (!handle)
            return false;
        auto c = ItemContext(scriptHost);
        scripts.raise(handle, c, ItemUsed(EntityRef(me.state.guid), entry, EntityRef(target)));
        return c.consumed;
    }

    private ScriptHost scriptHost_;

    private @property ScriptHost scriptHost()
    {
        if (scriptHost_ is null)
            scriptHost_ = new ScriptHost;
        return scriptHost_;
    }

    private Character sessionHere(EntityRef who)
    {
        import dmangos.world.character : Character;

        if (me.state !is null && who.guid == me.state.guid)
            return character;
        auto other = players.onlinePlayer(who.guid);
        return other !is null && other.state !is null && other.map is me.map ? other : null;
    }

    // -----------------------------------------------------------------------
    // `SpellHost` and `AreaTriggerHost`
    // -----------------------------------------------------------------------

    uint hostSpellId()
    {
        return scriptSpell is null ? 0 : scriptSpell.id;
    }

    ActionResult hostCastFrom(EntityRef caster, uint spellId, EntityRef target, bool triggered)
    {
        import dmangos.world.spells.casting : SpellCastResult, SpellTargets, TargetFlags;

        const spell = env.worldData.spells.spell(spellId);
        if (spell is null)
            return ActionResult.failed;
        if (caster.guid == me.state.guid)
        {
            const self = !target || target.guid == me.state.guid;
            const result = spells.castSpell(spell, SpellTargets(self ? TargetFlags.self : TargetFlags.unit,
                self ? me.state.guid : target.guid), triggered ? Yes.triggered : No.triggered, 0);
            return result == SpellCastResult.ok ? ActionResult.ok : ActionResult.notAllowed;
        }
        if (auto creature = me.map.creatureAt(caster.guid))
            return creature.ai.castFor(spellId, target.guid, triggered ? Yes.triggered : No.triggered,
                Yes.besideCurrent);
        return ActionResult.notHere;
    }

    ActionResult hostDamage(EntityRef target, uint amount)
    {
        import dmangos.protocol.spell : nonMeleeDamageLog;

        if (amount == 0)
            return ActionResult.ok;
        const spellId = hostSpellId();
        if (target.guid == me.state.guid)
        {
            // Its own spell's cost in health (Life Tap's: a power cost of health, as CMaNGOS has it, so no damage log
            // and no fight comes of it).
            const health = me.state.values.health;
            if (health == 0)
                return ActionResult.notAllowed;
            if (scriptSpell !is null) // less by its cost modifiers (28830: "Reduces health cost of your Life Tap")
                amount = spells.spellMod(SpellModOp.cost, scriptSpell, amount);
            me.state.values.setHealth(amount >= health ? 0 : health - amount);
            me.flushPlayerChanges();
            if (amount >= health)
                death.playerDied(No.byCreature);
            return ActionResult.ok;
        }
        if (auto other = sessionHere(target))
        {
            {
                import dmangos.world.combat.unit : Blow, dealDamage;

                dealDamage(me.unit, other.unit, amount, Blow.spell());
            }
            return ActionResult.ok;
        }
        if (auto creature = me.map.creatureAt(target.guid))
        {
            if (scriptSpell is null)
                return ActionResult.failed;
            spells.spellDamage(scriptSpell, creature, amount, scriptSpell.casting.school);
            return ActionResult.ok;
        }
        return ActionResult.notHere;
    }

    ActionResult hostEnergize(EntityRef target, ubyte power, int amount)
    {
        import dmangos.protocol.spell : energizeLog;
        import dmangos.world.core.defines : knownPower, Power;

        auto who = sessionHere(target);
        if (who is null)
            return ActionResult.notHere;
        if (!knownPower(power))
            return ActionResult.failed;
        who.state.modifyPower(cast(Power) power, amount);
        if (amount > 0)
            me.map.sendToWatchers(character, energizeLog(target.guid, me.state.guid, hostSpellId(),
                cast(Power) power, amount), Yes.includeSelf);
        who.flushPlayerChanges();
        return ActionResult.ok;
    }

    uint hostHealth(EntityRef who)
    {
        if (auto other = sessionHere(who))
            return other.state.values.health;
        if (auto creature = me.map.creatureAt(who.guid))
            return creature.values.health;
        return 0;
    }

    void hostQuestEvent(EntityRef who, uint quest)
    {
        if (auto other = sessionHere(who))
            other.quests.areaExploredOrEventHappens(quest);
    }

    void hostKillCredit(EntityRef who, uint entry)
    {
        if (auto other = sessionHere(who))
            other.quests.scriptKillCredit(entry, 0);
    }

    EntityRef hostSummonAt(uint entry, Location at, uint despawnMs, EntityRef attack)
    {
        import dmangos.world.creatures.creature : TempSpawnType;
        import dmangos.world.objects.movement : Position;

        auto summoned = context.summonCreature(me.map, entry, Position(at.x, at.y, at.z, at.orientation),
            despawnMs ? TempSpawnType.timedOutOfCombatOrDead : TempSpawnType.dead, despawnMs, me.state.guid);
        if (summoned is null)
            return EntityRef.init;
        if (attack)
            if (auto victim = sessionHere(attack))
                summoned.ai.attackedBy(victim.unit);
        return EntityRef(summoned.guid);
    }

    /// Its player says, yells or emotes the `script_texts` row `entry` (or the `broadcast_text` row, positive) as its
    /// type says (CMaNGOS's `DoScriptText` with a player speaking: the Blackened Urn's "An ancient being awakens in the
    /// distance...", a database script's talk of a player: Call the Headless Horseman's rhyme; a Brewfest barker's call).
    public ActionResult sayAsPlayer(int entry, ulong target)
    {
        import dmangos.protocol.chat : monsterChatPacket;
        import dmangos.protocol.opcodes : ChatType, Language;

        const text = entry > 0 ? cast(uint) entry in env.worldData.npcs.broadcastTexts : scripting.scriptText(entry);
        if (text is null || me.map is null)
            return ActionResult.failed;
        const type = text.chatType == 1 || text.chatType == 6 ? ChatType.CHAT_MSG_MONSTER_YELL
            : text.chatType == 2 || text.chatType == 7 ? ChatType.CHAT_MSG_MONSTER_EMOTE
            : text.chatType == 3 ? ChatType.CHAT_MSG_RAID_BOSS_EMOTE : ChatType.CHAT_MSG_MONSTER_SAY;
        const said = monsterChatPacket(type, me.state.guid, me.state.name, text.text(female: me.state.gender == 1),
            Language.LANG_UNIVERSAL, target);
        me.map.sendInRange(me.state.position, scripting.listenRange(type == ChatType.CHAT_MSG_RAID_BOSS_EMOTE
            ? ChatType.CHAT_MSG_MONSTER_YELL : type), said);
        return ActionResult.ok;
    }

    ActionResult hostSignalCreature(EntityRef to, uint id, int value)
    {
        return scripting.signalCreature(me.map, EntityRef(me.state.guid), to, id, value);
    }

    /// See `AreaTriggerContext.hasItem`.
    bool hostHasItem(EntityRef who, uint item)
    {
        if (auto other = sessionHere(who))
            return other.state.inventory.count(item, false) > 0;
        return false;
    }

    QuestProgress hostQuestStatusOf(EntityRef who, uint quest)
    {
        if (auto other = sessionHere(who))
            return other.scriptHooks.questStatusOf(quest);
        return QuestProgress.none;
    }


    /// See `AreaTriggerContext.teleport`.
    ActionResult hostTeleportPlayer(EntityRef who, Location at)
    {
        import dmangos.world.objects.movement : Position;
        import dmangos.world.combat.unit : UnitKind;

        if (me.map is null)
            return ActionResult.notHere;
        auto unit = me.map.unit(who.guid);
        if (unit.kind != UnitKind.player)
            return ActionResult.notHere;
        unit.session.spellTeleport(me.map.id, Position(at.x, at.y, at.z, at.orientation));
        return ActionResult.ok;
    }

    /// See `AreaTriggerContext.hasAura`.
    bool hostHasAura(EntityRef who, uint spell)
    {
        if (me.map is null)
            return false;
        auto unit = me.map.unit(who.guid);
        return unit && unit.hasScriptAura(spell);
    }

    EntityRef hostCreatureNear(uint entry, Location at, float range)
    {
        import dmangos.world.objects.movement : Position;

        foreach (creature; me.map.creaturesNear(Position(at.x, at.y, at.z), range))
            if (creature.spawn.entry == entry && creature.alive)
                return EntityRef(creature.guid);
        return EntityRef.init;
    }

    ActionResult hostModifyThreat(EntityRef creature, EntityRef target, int percent)
    {
        if (auto c = me.map.creatureAt(creature.guid))
        {
            c.ai.modifyThreatPercent(target.guid, percent);
            return ActionResult.ok;
        }
        return ActionResult.notHere;
    }

    void hostSignalDungeon(uint id, int value)
    {
        if (me.instanceId)
            scripting.signalDungeon(me.instanceId, EntityRef(me.state.guid), id, value);
        else if (me.map !is null) // the continent's script
            scripting.signalWorld(me.map.id, EntityRef(me.state.guid), id, value);
    }

    /// See `AreaTriggerHost.hostAskDungeon`.
    int hostAskDungeon(uint id)
    {
        return me.instanceId ? scripting.askDungeon(me.instanceId, EntityRef(me.state.guid), id) : 0;
    }

    void hostLog(string text)
    {
        import dmangos.log : info;

        info!"script (%s, spell %s): %s"(me.state.name, hostSpellId(), text);
    }
}
