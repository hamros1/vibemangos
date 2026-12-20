/// The events and context of a dungeon script, with the operations the server provides.
module dmangos.scripting.instancecontext;

import dmangos.scripting.api;

// ---------------------------------------------------------------------------
// Dungeon scripts (`@instance`, bound by `instance_template.ScriptName`), one per copy
// ---------------------------------------------------------------------------

/// A creature of the copy came into the world (its cell loaded, or it respawned).
struct CreatureLoaded
{
    EntityRef creature;
    bool summoned;
}

/// A game object of the copy came into the world.
struct ObjectLoaded
{
    EntityRef object;
}

/// A creature of the copy died.
struct CreatureDied
{
    EntityRef creature;
    EntityRef killer;
    bool summoned; /// it was summoned (a script's, a spell's), not a spawn of the map's
}

// Dungeon scripts:

/// A creature of the copy started fighting `enemy` (a boss pulled: its encounter begins).
struct CreatureEngaged
{
    EntityRef creature;
    EntityRef enemy;
}

/// A creature of the copy gave up its fight and goes home (a wipe).
struct CreatureEvaded
{
    EntityRef creature;
}

/// Scripted event `event` happened in the copy (`scripted_event_id`): a spell's `SEND_EVENT`, or a
/// goober's event, `source` (a player) using `target` (a game object, or nothing).
struct EventHappened
{
    uint event;
    EntityRef source;
    EntityRef target;
}

/**
 * The copy's script was made again from its saved state (`instance.data`): the server restarted, or
 * the copy was unloaded and is entered again. Raised once, before any of its creatures or objects
 * load. What was under way when the state was saved is not any more (its creatures, summons and
 * timers went with the old world): an encounter in progress starts again from the beginning, as
 * ScriptDev's `Load` turns `IN_PROGRESS` into `NOT_STARTED`. Not raised for a copy that arrives
 * from another node with its creatures (their fights go on there).
 */
struct Restored
{
}

/// Highest base item levels worn in the instance, grouped by equipment slot.
struct EquippedItemLevels
{
    uint armor; /// Armor, jewelry, and other gear outside the hands and ranged slots. Shirts and tabards are ignored.
    uint weapons; /// Main hand, off hand, and ranged slots, including shields and relics.
}

/// A worn item's template data, before enchantments or transmog.
struct WornItem
{
    uint entry, itemLevel;
    bool bindsOnEquip;
}

/// The player successfully equipped an item in an equipment slot.
struct PlayerEquipped
{
    EntityRef player;
    WornItem item;
}

/// The core's side of a dungeon script's context.
interface InstanceHost
{
    ActionResult hostMountCreature(EntityRef creature, uint display);
    ActionResult hostSetFacing(EntityRef creature, float orientation);
    uint hostMapId();
    void hostLoadCell(Location at);
    uint hostInstanceId();
    long hostUnixTime();
    uint hostOutdoorPvpState(uint id);
    bool hostCreatureFighting(EntityRef creature);
    void hostStartTimedAchievements(uint event);
    ActionResult hostDoor(EntityRef door, bool open);
    ActionResult hostBuilding(EntityRef object, DestructionState state);
    ActionResult hostPlayMovie(EntityRef player, uint movie);
    ActionResult hostStartElevator(EntityRef object);
    EntityRef hostCreateShip(uint entry, uint arrival);
    bool hostSailShip(EntityRef ship, uint arrival);
    ActionResult hostRemoveShip(EntityRef ship);
    EntityRef[] hostDeckCrew(EntityRef ship, const(uint)[] entries);
    EntityRef hostSummonOnDeck(EntityRef ship, uint entry, Location at);
    ActionResult hostLandOnDeck(EntityRef ship, EntityRef player, Location at);
    bool hostDeckPosition(EntityRef ship, Location offset, out Location at);
    ActionResult hostTeleportToSpellDestination(EntityRef player, uint spell);
    ActionResult hostSignal(EntityRef to, uint id, int value);
    uint hostPlayerCount();
    void hostLog(string text);
    // Dungeon scripts:
    void hostSignalObjects(uint entry, uint id, int value);
    EntityRef hostSummon(uint entry, Location at, uint despawnMs, EntityRef attack);
    EntityRef hostSummonPhased(uint entry, Location at, uint phases, uint despawnMs, EntityRef attack);
    ActionResult hostSay(EntityRef speaker, int textEntry, EntityRef target);
    ActionResult hostCast(EntityRef caster, uint spell, EntityRef target, bool triggered);
    ActionResult hostSetFaction(EntityRef creature, uint faction);
    ActionResult hostUnitFlags(EntityRef creature, uint flags, bool set);
    void hostBossFrame(EntityRef creature, bool shown, ubyte order);
    ActionResult hostCreaturePhase(EntityRef creature, uint phases);
    ActionResult hostAttack(EntityRef creature, EntityRef target);
    ActionResult hostMoveTo(EntityRef creature, Location at, uint point, bool run);
    ActionResult hostDespawn(EntityRef creature, uint delayMs);
    ActionResult hostDefeatCreature(EntityRef creature, EntityRef creditedPlayer);
    bool hostAlive(EntityRef creature);
    uint hostSpawnObjects(uint entry, uint despawnSeconds, Location near, float range);
    ActionResult hostObjectFlags(EntityRef object, uint set, uint clear);
    uint hostRandom(uint below);
    ActionResult hostRemoveAura(EntityRef creature, uint spell);
    EntityRef hostVictimOf(EntityRef creature);
    uint hostUnitFlagsOf(EntityRef creature);
    bool hostLocationOf(EntityRef who, out Location at);
    EntityRef hostAnyPlayer();
    void hostKillCreditAll(uint entry);
    void hostCreditSpell(uint spell, EntityRef from);
    void hostWorldState(uint state, uint value);
    ActionResult hostSayText(EntityRef speaker, uint text, EntityRef target);
    bool hostChangeEntry(EntityRef creature, uint entry);
    ActionResult hostDespawnObject(EntityRef object);
    bool hostRespawnObject(uint entry, uint seconds);
    ActionResult hostUseObject(EntityRef object);
    void hostChannelRitual(EntityRef player, EntityRef object);
    size_t hostPlayers(EntityRef[] into);
    EquippedItemLevels hostEquippedItemLevels();
    bool hostAnyWornItem(scope bool delegate(WornItem) predicate);
    ActionResult hostZoneCombat(EntityRef creature);
    EntityRef hostSummonObject(uint entry, Location at, uint seconds);
    size_t hostCreaturesNear(Location at, uint entry, float range, EntityRef[] into);
    ActionResult hostWalkPath(EntityRef creature, uint pathId, bool run);
    EntityRef hostSummonOnPath(uint entry, uint pathId, uint despawnMs, bool run);
    ActionResult hostZoneYell(uint entry, int text);
    void hostWeather(uint type, float grade);
    bool hostHasAura(EntityRef creature, uint spell);
    bool hostEntryKilled(uint entry);
    bool hostAllPlacementsKilled(uint entry);
    bool hostKilled(EntityRef creature);
    void hostStartDatabaseEvent(uint event, EntityRef source, EntityRef target);
    void hostRespawnKilled(uint entry);
    void hostRespawnCreature(EntityRef creature);
    bool hostHorde(EntityRef player);
    ActionResult hostEmote(EntityRef creature, uint emote);
    bool hostGameEventActive(uint event);
    uint hostMinuteOfDay();
    EntityRef hostOwnerOf(EntityRef creature);
    EntityRef hostVehicleOf(EntityRef rider);
    int hostResistance(EntityRef who, uint school);
    ActionResult hostKeepLoaded(EntityRef creature, bool on);
}

/// `GameObjectFlags`, as dungeon scripts set and clear them (`InstanceContext.objectFlags`).
enum ObjectFlag : uint
{
    inUse = 0x01,      /// in use: nobody else can use it now
    locked = 0x02,     /// it needs a key (a door opened by a script only)
    noInteract = 0x10, /// nobody can use it (a gong after the waves it called)
}

/// The state of a 3.3.5a destructible game object, including raid platforms that have no siege health.
enum DestructionState : ubyte { intact, damaged, destroyed, rebuilding }

/// A dungeon script's handle on its copy, for the length of one handler.
struct InstanceContext
{
    private InstanceHost host;
    package(dmangos) bool heroic; /// The legacy heroic check used by existing scripts.
    package(dmangos) ubyte difficulty_;
    private bool checkpoint_, waitForPlayer_;
    private uint completed_;
    package(dmangos) bool bindRequested; /// This event starts the copy's lockout.
    private EntityRef[] summons_, releasedActors_;
    private const(EntityRef)[] savedSummons_;

    @disable this(this);

    /// The core makes one around a copy.
    this(InstanceHost host) pure nothrow @nogc @safe
    {
        this.host = host;
    }

    /// The dungeon's map and this copy's id.
    @property uint mapId() { return host.hostMapId(); }
    /// ditto
    @property uint instanceId() { return host.hostInstanceId(); }

    /// UTC Unix seconds for an instance deadline that continues while the copy is unloaded.
    @property long unixTime() { return host.hostUnixTime(); }

    /// An outdoor PvP world state supplied by the service that owns the battle.
    uint outdoorPvpState(uint id) { return host.hostOutdoorPvpState(id); }

    /// Whether a creature is still in combat, including while it has no current victim.
    bool fighting(EntityRef creature) { return host.hostCreatureFighting(creature); }

    /// The copy's mode as stored in MapDifficulty.dbc. A Wrath raid uses 0/1 for 10/25 normal and 2/3 for heroic.
    @property ubyte difficulty() const pure nothrow @nogc @safe { return difficulty_; }

    /// Opens or closes a door (it stays so).
    ActionResult door(EntityRef door, bool open) { return host.hostDoor(door, open); }

    /// Releases a paused elevator to run on its client animation.
    ActionResult startElevator(EntityRef object) { return host.hostStartElevator(object); }

    /// Put a transport at an arrival in its TaxiPathNode route, on this copy only.
    EntityRef createShip(uint entry, uint arrival) { return host.hostCreateShip(entry, arrival); }

    /// Sail from the current stop to the next requested arrival in the route.
    bool sailShip(EntityRef ship, uint arrival) { return host.hostSailShip(ship, arrival); }

    /// Remove a ship and its remaining attached crew from this copy.
    ActionResult removeShip(EntityRef ship) { return host.hostRemoveShip(ship); }

    /// Summon the named placements from this ship's interior map for this raid difficulty.
    EntityRef[] deckCrew(EntityRef ship, const(uint)[] entries) { return host.hostDeckCrew(ship, entries); }

    /// Summon a creature at a position relative to the deck.
    EntityRef summonOnDeck(EntityRef ship, uint entry, Location at) { return host.hostSummonOnDeck(ship, entry, at); }

    /// Return a player to a position on the deck, preserving the ship as their transport.
    ActionResult landOnDeck(EntityRef ship, EntityRef player, Location at)
    {
        return host.hostLandOnDeck(ship, player, at);
    }

    /// Convert a deck-relative position to this copy's world coordinates.
    bool deckPosition(EntityRef ship, Location offset, out Location at)
    {
        return host.hostDeckPosition(ship, offset, at);
    }

    /// Move a player to a spell's fixed world-data destination in the current copy.
    ActionResult teleportToSpellDestination(EntityRef player, uint spell)
    {
        return host.hostTeleportToSpellDestination(player, spell);
    }

    /// A `Signal` for a creature's (or game object's) script in the copy.
    ActionResult signal(EntityRef to, uint id, int value = 0) { return host.hostSignal(to, id, value); }

    /// A `Signal` for every loaded game object of `entry` in the copy.
    void signalObjects(uint entry, uint id, int value = 0) { host.hostSignalObjects(entry, id, value); }

    /// The players in the copy.
    @property uint playerCount() { return host.hostPlayerCount(); }

    /// A line in the server's log, naming the copy.
    void log(string text) { host.hostLog(text); }

    /// Make this handler's saved state durable before continuing on a cluster worker.
    void checkpoint() { checkpoint_ = true; }
    package(dmangos) @property bool checkpointRequested() const { return checkpoint_; }

    /// Begin the raid or heroic lockout for everyone currently in the copy.
    void bindPlayers() { bindRequested = true; }

    /**
     * Achievement event `event` for every player in the copy: the timed criteria it starts (their timer's start event,
     * kind 1) count from now, and those that count only after it (a fight's begin, kind 13) may. Named again, a fight's
     * time (a minute or more) starts anew, and a shorter window that still runs goes on.
     */
    void startTimedAchievements(uint event) { host.hostStartTimedAchievements(event); }

    /// Mark a DungeonEncounter.dbc bit for a scripted completion without a permanent spawn death.
    void completeEncounter(ubyte bit)
    {
        if (bit < 32)
        {
            completed_ |= 1u << bit;
            checkpoint();
        }
    }

    package(dmangos) @property uint completedEncounters() const { return completed_; }

    /// On restoration, hold the saved timers until the first player comes back.
    void waitForPlayer() { waitForPlayer_ = true; }
    package(dmangos) @property bool waitingForPlayer() const { return waitForPlayer_; }

    /// Include a living encounter creature in the copy's durable checkpoints.
    void checkpointCreature(EntityRef creature)
    {
        summons_ ~= creature;
        checkpoint();
    }

    /// Include a spawned encounter object, with its current state and removal deadline.
    void checkpointObject(EntityRef object)
    {
        summons_ ~= object;
        checkpoint();
    }

    /// Stop saving an encounter creature or object after its temporary state ends.
    void releaseCheckpointActor(EntityRef actor)
    {
        releasedActors_ ~= actor;
        checkpoint();
    }

    private const(uint)[] databaseScripts_;
    private bool changedDatabaseScripts_;

    /// Keep the pending steps of these database script IDs with the encounter checkpoint.
    void checkpointDatabaseScripts(const(uint)[] scripts)
    {
        databaseScripts_ = scripts.dup;
        changedDatabaseScripts_ = true;
        checkpoint();
    }

    /// Take over an event's default database steps so they can be saved with this handler's state.
    void checkpointEvent(const ref EventHappened event)
    {
        host.hostStartDatabaseEvent(event.event, event.source, event.target);
        consume();
        checkpoint();
    }

    package(dmangos) @property bool changedDatabaseScripts() const { return changedDatabaseScripts_; }
    package(dmangos) @property const(uint)[] databaseScripts() const { return databaseScripts_; }

    /// Whether this creature was included in the checkpoint being restored.
    bool hasSavedCreature(EntityRef creature) const
    {
        foreach (saved; savedSummons_)
            if (saved == creature)
                return true;
        return false;
    }

    /// Finds a checkpointed creature type before the copy has loaded its spawns.
    bool hasSavedCreature(uint entry) const
    {
        foreach (saved; savedSummons_)
            if (saved.isCreature && saved.entry == entry)
                return true;
        return false;
    }

    /// Finds a checkpointed game object type before the copy has loaded its spawns.
    bool hasSavedGameObject(uint entry) const
    {
        foreach (saved; savedSummons_)
            if (saved.isGameObject && saved.entry == entry)
                return true;
        return false;
    }

    package(dmangos) @property EntityRef[] checkpointSummons() { return summons_; }
    package(dmangos) @property EntityRef[] releasedCheckpointActors() { return releasedActors_; }
    package(dmangos) @property void savedSummons(const(EntityRef)[] creatures) { savedSummons_ = creatures; }


    private bool answered_;
    private int answer_;

    /// For `Asked`: the answer.
    void answer(int value)
    {
        answered_ = true;
        answer_ = value;
    }

    /// Whether a handler answered, and what.
    @property bool answered() const { return answered_; }
    /// ditto
    @property int answerGiven() const { return answer_; }

    /// A game object goes (it comes back when its cell loads again).
    ActionResult despawnObject(EntityRef object) { return host.hostDespawnObject(object); }

    /// Set a building's model and collision and fire its database event for the new state.
    ActionResult building(EntityRef object, DestructionState state) { return host.hostBuilding(object, state); }

    /// Start a cinematic movie named by the 3.3.5a client's Movie.dbc.
    ActionResult playMovie(EntityRef player, uint movie) { return host.hostPlayMovie(player, movie); }

    /// The game object of `entry` the copy's map has a spawn of (one not there by default) appears, for
    /// `seconds` (0: for good); false if there is no such spawn.
    bool respawnObject(uint entry, uint seconds = 0) { return host.hostRespawnObject(entry, seconds); }

    /// A door or button is used: it opens (or closes), and goes back by itself after its time.
    ActionResult useObject(EntityRef object) { return host.hostUseObject(object); }

    /// Join a placed ritual that counts only players still channeling at it.
    void channelRitual(EntityRef player, EntityRef object) { host.hostChannelRitual(player, object); }

    /// The players in the copy, as many as `into` holds.
    size_t players(EntityRef[] into) { return host.hostPlayers(into); }

    /// The highest base item levels worn by any player in this copy.
    EquippedItemLevels equippedItemLevels() { return host.hostEquippedItemLevels(); }

    /// Whether a player in the copy is wearing an item that matches `predicate`.
    bool anyWornItem(scope bool delegate(WornItem) predicate) { return host.hostAnyWornItem(predicate); }


    // Dungeon scripts:

    /// A creature of `entry` at `at`, gone after `despawnMs` out of combat (0: when it dies), attacking
    /// `attack`; nothing if it could not be made.
    EntityRef summon(uint entry, Location at, uint despawnMs = 0, EntityRef attack = EntityRef.init)
    {
        return host.hostSummon(entry, at, despawnMs, attack);
    }

    /// A temporary creature visible to players in at least one of the given 3.3.5a phases.
    EntityRef summonPhased(uint entry, Location at, uint phases, uint despawnMs = 0, EntityRef attack = EntityRef.init)
    {
        return host.hostSummonPhased(entry, at, phases, despawnMs, attack);
    }

    /// A creature of the copy says (yells, emotes) the `script_texts` row `entry` (negative).
    ActionResult say(EntityRef speaker, int entry, EntityRef target = EntityRef.init)
    {
        return host.hostSay(speaker, entry, target);
    }

    /// A creature of the copy casts `spell` at `target` (itself if nothing).
    ActionResult castSpell(EntityRef caster, uint spell, EntityRef target = EntityRef.init, bool triggered = true)
    {
        return host.hostCast(caster, spell, target ? target : caster, triggered);
    }

    /// A creature's faction, until it respawns (0: its template's again).
    ActionResult setFaction(EntityRef creature, uint faction) { return host.hostSetFaction(creature, faction); }

    /// Sets (or clears) a creature's `UnitFlag`s.
    ActionResult unitFlags(EntityRef creature, uint flags, bool set = true)
    {
        return host.hostUnitFlags(creature, flags, set);
    }

    /// Override which 3.3.5a phases can see and fight this creature in the current copy.
    ActionResult creaturePhase(EntityRef creature, uint phases) { return host.hostCreaturePhase(creature, phases); }

    /// A creature attacks `target`.
    ActionResult attack(EntityRef creature, EntityRef target) { return host.hostAttack(creature, target); }

    /// A creature walks (runs) to `at`; its script hears `MovementDone(point)` on arrival.
    ActionResult moveTo(EntityRef creature, Location at, uint point = 0, bool run = false)
    {
        return host.hostMoveTo(creature, at, point, run);
    }

    /// A creature goes away (to come back after its respawn time; a summon for good) in `delayMs`.
    ActionResult despawn(EntityRef creature, uint delayMs = 0) { return host.hostDespawn(creature, delayMs); }

    /// End a linked encounter creature's fight through its normal death and award its kill to a player in this copy.
    ActionResult defeatCreature(EntityRef creature, EntityRef creditedPlayer)
    {
        return host.hostDefeatCreature(creature, creditedPlayer);
    }

    /// Whether a creature (or player) of the copy is alive (one not here counts as dead).
    bool alive(EntityRef creature) { return host.hostAlive(creature); }

    /// Every game object of `entry` of the dungeon (within `range` yards of `near`, if a range is
    /// given) not in the world is put there (a chest, a rocket); one not there by default goes again
    /// after `despawnSeconds`. How many came.
    uint spawnObjects(uint entry, uint despawnSeconds = 3600, Location near = Location.init, float range = 0)
    {
        return host.hostSpawnObjects(entry, despawnSeconds, near, range);
    }

    /// Sets a game object's `ObjectFlag`s `set` and clears those of `clear`.
    ActionResult objectFlags(EntityRef object, uint set, uint clear = 0)
    {
        return host.hostObjectFlags(object, set, clear);
    }

    /// A creature of the copy fights every living player in it (`SetInCombatWithZone`).
    ActionResult zoneCombat(EntityRef creature) { return host.hostZoneCombat(creature); }

    /// A creature of the copy rides model `display`; 0: off its mount (Captain Skarloc on his horse).
    ActionResult mount(EntityRef creature, uint display) { return host.hostMountCreature(creature, display); }

    /// A creature of the copy turns to `orientation` (radians; CMaNGOS's `SetFacingTo`: Mellichar to each pod).
    ActionResult setFacing(EntityRef creature, float orientation) { return host.hostSetFacing(creature, orientation); }

    /// A random number below `below`.
    uint random(uint below) { return host.hostRandom(below); }

    /// For `EventHappened`: the script handled the event; its database script does not run.
    void consume() { consumed_ = true; }

    /// Whether a handler called `consume`.
    @property bool consumed() const { return consumed_; }

    private bool consumed_;

    /// Takes the auras of `spell` off a creature (a statue's stone skin) or a player (Kalecgos's spectral realm).
    ActionResult removeAura(EntityRef creature, uint spell) { return host.hostRemoveAura(creature, spell); }

    /// Whom a creature fights; nothing if it does not (or is not here).
    EntityRef victimOf(EntityRef creature) { return host.hostVictimOf(creature); }

    /// A creature's current `UnitFlag`s, or zero if it is not here.
    uint unitFlagsOf(EntityRef creature) { return host.hostUnitFlagsOf(creature); }
    /// 3.3.5a: `creature`'s boss frame, the `order`th, comes up beside the screen of those who see it, or goes.
    void bossFrame(EntityRef creature, bool shown, ubyte order = 0) { host.hostBossFrame(creature, shown, order); }

    /// Where an entity of the copy is; false if it is not here.
    bool locationOf(EntityRef who, out Location at) { return host.hostLocationOf(who, at); }

    /// A living player of the copy that may be attacked (the first found); nothing if none.
    EntityRef anyPlayer() { return host.hostAnyPlayer(); }

    /// `KilledMonsterCredit` of `entry` for every player of the copy (whose quests want it).
    void killCreditAll(uint entry) { host.hostKillCreditAll(entry); }

    /**
     * 3.3.5a: every player of the copy, dead or far off too, counts as struck by `spell`, cast by `from`: the spells by
     * which an encounter's end is told to achievements and the Dungeon Finder, which only the client's achievement
     * data names (most are not in its Spell.dbc). Nothing is cast.
     */
    void creditSpell(uint spell, EntityRef from = EntityRef.init) { host.hostCreditSpell(spell, from); }

    /// World state `state` of the copy is `value` (`DoUpdateWorldState`: an event's frame, its counters), for
    /// its players now and those who come in.
    void worldState(uint state, uint value) { host.hostWorldState(state, value); }

    /// A creature of the copy says `broadcast_text` row `text` (its sound and emote too), at `target`.
    ActionResult sayText(EntityRef speaker, uint text, EntityRef target = EntityRef.init)
    {
        return host.hostSayText(speaker, text, target);
    }

    /// A creature of the copy becomes a creature of `entry` (Old Ironbark redeemed); false if it cannot.
    bool changeEntry(EntityRef creature, uint entry) { return host.hostChangeEntry(creature, entry); }

    /// A game object of `entry` at `at` in the copy (none of the map's spawns), gone after `seconds`
    /// (0: when the copy goes); nothing if there is no such object.
    EntityRef summonObject(uint entry, Location at, uint seconds = 0) { return host.hostSummonObject(entry, at, seconds); }

    /// The living creatures of `entry` (0: any) within `range` yards of `at`, as many as `into` holds.
    size_t creaturesNear(Location at, uint entry, float range, EntityRef[] into)
    {
        return host.hostCreaturesNear(at, entry, range, into);
    }

    /// Loads the copy's local cell at `at` so a script can reach placements outside the players' active cells.
    void loadCell(Location at) { host.hostLoadCell(at); }

    /// A creature of the copy walks its entry's waypoint path `pathId` (`creature_movement_template`), its
    /// points' scripts run as it reaches them (`MoveWaypoint`: a suppressor from its door to the shade); `run`: it runs
    /// where its points do not say how to go (a Hyjal wave).
    ActionResult walkPath(EntityRef creature, uint pathId, bool run = false)
    {
        return host.hostWalkPath(creature, pathId, run);
    }

    /// Summon a creature at the first point of its entry's path and start walking it.
    EntityRef summonOnPath(uint entry, uint pathId, uint despawnMs, bool run = false)
    {
        return host.hostSummonOnPath(entry, pathId, despawnMs, run);
    }

    /// `broadcast_text` row `text` (negative: `script_texts` row) yelled to the whole copy in the name of creature
    /// `entry`, which need not be here (CMaNGOS's `DoOrSimulateScriptTextForMap`: Zul'Aman's Hex Lord on the
    /// prisoners' fate before he is seen), its sound to each player.
    ActionResult zoneYell(uint entry, int text) { return host.hostZoneYell(entry, text); }

    /// The copy's weather for each player in it: `type` 0 fine, 1 rain, 2 snow, 3 storm, at `grade` 0-1 (Akil'zon's
    /// storm). Players entering later see the zone's own.
    void weather(uint type, float grade) { host.hostWeather(type, grade); }

    /// Whether a creature of the copy has an aura of `spell` (false if it is not here).
    bool hasAura(EntityRef creature, uint spell) { return host.hostHasAura(creature, spell); }

    /// Whether player `player` of the copy is of the Horde (by race; false if not here).
    bool horde(EntityRef player) { return host.hostHorde(player); }

    /// Whether a permanent spawn of this entry died in this copy.
    bool entryKilled(uint entry) { return host.hostEntryKilled(entry); }

    /// Whether all permanent placements of an entry on this difficulty have a kill record in this copy.
    bool allPlacementsKilled(uint entry) { return host.hostAllPlacementsKilled(entry); }

    /**
     * Whether this permanent spawn of the copy (not a summon) died in it. Its death can reach the database before the
     * checkpoint that counts it: `Restored` checks what the script remembers as alive against it.
     */
    bool killed(EntityRef creature) { return host.hostKilled(creature); }

    /// Restores this entry's killed spawns in the current copy.
    void respawnKilled(uint entry) { host.hostRespawnKilled(entry); }

    /// Revives one dead permanent placement while leaving other creatures of its template alone.
    void respawnCreature(EntityRef creature) { host.hostRespawnCreature(creature); }
    /// A creature of the copy plays emote `emote` (`Emotes`: 20 beg; Old Hillsbrad's beggars).
    ActionResult emote(EntityRef creature, uint emote) { return host.hostEmote(creature, emote); }
    /// Whether game event `event` (`game_event`: 12 Hallow's End) is on now.
    bool gameEventActive(uint event) { return host.hostGameEventActive(event); }
    /// The server's local time of day, in minutes since midnight (the Shade's hours, Bash'ir Landing's raids).
    @property uint minuteOfDay() { return host.hostMinuteOfDay(); }
    /// Who owns or controls a creature of the copy (the player possessing a demon); nothing if none or not here.
    EntityRef ownerOf(EntityRef creature) { return host.hostOwnerOf(creature); }
    /// The vehicle `rider` sits in; nothing if none.
    EntityRef vehicleOf(EntityRef rider) { return host.hostVehicleOf(rider); }
    /// The resistance of a creature or player to school `school` (an index; 0 is armor).
    int resistance(EntityRef who, uint school) { return host.hostResistance(who, school); }
    /// A creature keeps its cell loaded with no player near (`SetActiveObjectState`: Bash'ir's apprentice, whose
    /// outpost the Skyguard leave from).
    ActionResult keepLoaded(EntityRef creature, bool on) { return host.hostKeepLoaded(creature, on); }
}
