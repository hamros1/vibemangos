/**
 * What area trigger and event scripts see (`dmangos.scripting.api`'s part about them, split off for its length):
 * their events, their host and their context.
 */
module dmangos.scripting.triggercontext;

import dmangos.scripting.api;
import dmangos.scripting.rulebook : RuleBook;

// ---------------------------------------------------------------------------
// Area trigger scripts (`@areaTrigger`, bound by `scripted_areatrigger`), one per trigger
// ---------------------------------------------------------------------------

/**
 * A scripted event began (`scripted_event_id`): a spell's `SEND_EVENT` or a game object's event, started by
 * `source` (the caster, the object's user) at `target`. `consume` keeps its database script from following.
 */
struct EventStarted
{
    uint event;
    EntityRef source, target;
}

/// An event script's handle: what an area trigger's script can do, around the player who started it.
struct EventContext
{
    AreaTriggerContext inner; /// what it can do (an area trigger script's abilities)
    alias inner this;

    @disable this(this);

    /// The core makes one around the player who started the event, or is its target.
    this(AreaTriggerHost host) pure nothrow @nogc @safe
    {
        inner = AreaTriggerContext(host);
    }
}

/// A player walked into area trigger `trigger`, whose centre is `at`. `consume` keeps the trigger's
/// usual effects (its teleport, its quest) from following.
struct TriggerEntered
{
    EntityRef player;
    uint trigger;
    Location at;
}

/// The core's side of an area trigger script's context (the player's session implements it).
interface AreaTriggerHost
{
    QuestProgress hostQuestStatusOf(EntityRef player, uint quest);
    void hostQuestEvent(EntityRef player, uint quest);
    EntityRef hostSummonAt(uint entry, Location at, uint despawnMs, EntityRef attack);
    EntityRef hostCreatureNear(uint entry, Location at, float range);
    ActionResult hostCastFrom(EntityRef caster, uint spell, EntityRef target, bool triggered);
    void hostSignalDungeon(uint id, int value);
    void hostLog(string text);

    void hostKillCreditAt(EntityRef player, uint entry);
    ActionResult hostSayAt(EntityRef speaker, int entry, EntityRef target);
    ActionResult hostSignalCreature(EntityRef to, uint id, int value);
    // Dungeon scripts:
    bool hostHasItem(EntityRef player, uint item);

    int hostAskDungeon(uint id);

    ActionResult hostTeleportPlayer(EntityRef player, Location at);
    bool hostHasAura(EntityRef who, uint spell);

    bool hostLocationOf(EntityRef who, out Location at);
    uint hostHealthPercentOf(EntityRef who);
    uint hostRespawnObjectsNear(uint entry, Location at, float range, uint seconds);
    void hostFlagForPvP(EntityRef player);
    ActionResult hostAiEvent(EntityRef creature, uint type, EntityRef invoker);
    size_t hostCreaturesNear(Location at, uint entry, float range, EntityRef[] into);

    // World events:
    uint hostCompanionEntry(EntityRef player);
    bool hostUseObjectNear(uint entry, Location at, float range);
    bool hostInCombat(EntityRef who);
    ActionResult hostRemoveAuraOf(EntityRef who, uint spell);
    ActionResult hostAttack(EntityRef creature, EntityRef victim);
    ActionResult hostSetDisplay(EntityRef who, uint model);
    RuleBook hostTriggerRules();
}

/// An area trigger script's handle, for the length of one handler.
struct AreaTriggerContext
{
    private AreaTriggerHost host;
    private bool consumed_;

    @disable this(this);

    /// The core makes one around the player who walked in.
    this(AreaTriggerHost host) pure nothrow @nogc @safe
    {
        this.host = host;
    }

    /// Where `player` stands with `quest`.
    QuestProgress questStatus(EntityRef player, uint quest) { return host.hostQuestStatusOf(player, quest); }
    /// A unit shows model `model` (`SetDisplayId`); 0: its own again (the Stormcrow's flight over).
    ActionResult setDisplay(EntityRef who, uint model) { return host.hostSetDisplay(who, model); }

    /// `AreaExploredOrEventHappens` for `player`.
    /// The creature entry of the player's companion (a mini-pet) out, 0 if none.
    uint companionEntry(EntityRef player) { return host.hostCompanionEntry(player); }
    /// A creature here attacks `victim` (a shark already lurking).
    ActionResult attack(EntityRef creature, EntityRef victim) { return host.hostAttack(creature, victim); }
    void questEvent(EntityRef player, uint quest) { host.hostQuestEvent(player, quest); }

    /// A creature of `entry` at `at`, gone after `despawnMs` out of combat (0: when it dies), attacking `attack`.
    EntityRef summon(uint entry, Location at, uint despawnMs = 0, EntityRef attack = EntityRef.init)
    {
        return host.hostSummonAt(entry, at, despawnMs, attack);
    }

    /// A living creature of `entry` within `range` yards of `at`; nothing if none.
    EntityRef creatureNear(uint entry, Location at, float range) { return host.hostCreatureNear(entry, at, range); }

    /// `caster` (the player, or a creature here) casts `spell` at `target`.
    ActionResult castSpell(EntityRef caster, uint spell, EntityRef target, bool triggered = true)
    {
        return host.hostCastFrom(caster, spell, target, triggered);
    }

    /// A `Signal` for the dungeon's script, if the trigger is in a dungeon copy.
    void signalDungeon(uint id, int value = 0) { host.hostSignalDungeon(id, value); }

    /// A line in the server's log.
    void log(string text) { host.hostLog(text); }

    // Dungeon scripts:

    /// Whether `player` carries item `item` (a key, a seal; the bank does not count).
    bool hasItem(EntityRef player, uint item) { return host.hostHasItem(player, item); }

    /// The script handled the trigger; its usual effects do not follow.
    void consume() { consumed_ = true; }

    /// Whether a handler called `consume`.
    @property bool consumed() const { return consumed_; }


    /// `KilledMonsterCredit` of `entry` for `player`.
    void killCredit(EntityRef player, uint entry) { host.hostKillCreditAt(player, entry); }

    /// A creature here says the `script_texts` row `entry` (negative) or `broadcast_text` row (positive).
    ActionResult say(EntityRef speaker, int entry, EntityRef target = EntityRef.init)
    {
        return host.hostSayAt(speaker, entry, target);
    }

    /// A `Signal` for a creature's script (on another node: sent there).
    ActionResult signal(EntityRef to, uint id, int value = 0) { return host.hostSignalCreature(to, id, value); }


    /// The dungeon script's answer to question `id` (`Asked`); 0 outside a dungeon copy.
    int askDungeon(uint id) { return host.hostAskDungeon(id); }


    /// `player` is at `at` at once, on this map (out of C'Thun's stomach).
    ActionResult teleport(EntityRef player, Location at) { return host.hostTeleportPlayer(player, at); }

    /// Whether `who` (a player or a creature here) has `spell`'s aura.
    bool hasAura(EntityRef who, uint spell) { return host.hostHasAura(who, spell); }
    /// `who` (a player or a creature here) loses `spell`'s aura (a relay race's mark, reached).
    ActionResult removeAura(EntityRef who, uint spell) { return host.hostRemoveAuraOf(who, spell); }


    /// Where a unit or object on the player's map is; false if it is not seen here.
    bool locationOf(EntityRef who, out Location at) { return host.hostLocationOf(who, at); }

    /// A unit's health in percent; uint.max if it is not here.
    uint healthPercentOf(EntityRef who) { return host.hostHealthPercentOf(who); }

    /// The game objects of `entry` within `range` yards of `at` that were taken away (used up, not there
    /// by default) come back for `seconds` (0: until their own respawn time says); how many came.
    uint respawnObjectsNear(uint entry, Location at, float range, uint seconds = 0)
    {
        return host.hostRespawnObjectsNear(entry, at, range, seconds);
    }

    /// A player is flagged for PvP (`UpdatePvP(true)`), as attacking an enemy would flag it.
    void flagForPvP(EntityRef player) { host.hostFlagForPvP(player); }

    /// A creature here (one run by its `creature_ai_scripts`) receives AI event `type` (`AIEventType`: 5 is
    /// `AI_EVENT_CUSTOM_EVENTAI_A`) from itself, `invoker` its cause (`SendAIEvent`).
    ActionResult aiEvent(EntityRef creature, uint type, EntityRef invoker) { return host.hostAiEvent(creature, type, invoker); }

    /// The living creatures of `entry` (0: any) within `range` yards of `at`, as many as `into` holds.
    size_t creaturesNear(Location at, uint entry, float range, EntityRef[] into)
    {
        return host.hostCreaturesNear(at, entry, range, into);
    }

    /// A door or button of `entry` within `range` yards of `at`, if ready, opens for its own time
    /// (`UseDoorOrButton`: a waterfall parting); whether one did.
    bool useObjectNear(uint entry, Location at, float range) { return host.hostUseObjectNear(entry, at, range); }

    /// Whether `who` (a player or a creature here) is fighting.
    bool inCombat(EntityRef who) { return host.hostInCombat(who); }

    /// The database's rules (`dmangos.scripting.rulebook`); null where there are none.
    @property RuleBook rules() { return host.hostTriggerRules(); }
}
