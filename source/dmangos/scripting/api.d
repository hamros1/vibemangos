/**
 * What scripts see of the world: entity handles, the events each kind of script is told of, and
 * the context through which it acts.
 *
 * A script never holds an object: it holds `EntityRef`s (guids, stable on every node and across
 * moves between nodes) and asks its context to act on them. The context resolves a guid at the
 * moment of the call, on this node, and answers with an `ActionResult` when the entity is not here
 * or the action is not allowed; every action goes through the same rules as a player's. The core
 * implements the *host* interfaces below; the framework never imports the core.
 */
module dmangos.scripting.api;

import dmangos.clientversion : isTbc;
import dmangos.scripting.rulebook : RuleBook;

// ---------------------------------------------------------------------------
// Handles and values
// ---------------------------------------------------------------------------

/// An entity, by guid. Holding one is always safe: it is resolved only when used.
struct EntityRef
{
    ulong guid;

    /// Whether it names anything.
    bool opCast(T : bool)() const pure nothrow @nogc @safe
    {
        return guid != 0;
    }

    /// What kind of entity it is (the guid's high part).
    @property bool isPlayer() const pure nothrow @nogc @safe
    {
        return guid != 0 && guid >> 48 == 0;
    }

    /// ditto
    @property bool isCreature() const pure nothrow @nogc @safe
    {
        const kind = guid >> 48;
        return kind == 0xF130 || kind == 0xF150;
    }

    /// ditto
    @property bool isGameObject() const pure nothrow @nogc @safe
    {
        return guid >> 48 == 0xF110;
    }

    /// The entry (template) of a creature or game object; 0 for a player.
    @property uint entry() const pure nothrow @nogc @safe
    {
        return isPlayer ? 0 : cast(uint)(guid >> 24) & 0xFF_FFFF;
    }
}

/// A place on the entity's map.
struct Location
{
    float x = 0, y = 0, z = 0, orientation = 0;

    /// The square of the distance to `other` (compared with a range squared: no square root).
    float distanceSq(const Location other) const pure nothrow @nogc @safe
    {
        return (x - other.x) ^^ 2 + (y - other.y) ^^ 2 + (z - other.z) ^^ 2;
    }

    /// ditto, on the ground (heights left out).
    float distanceSq2d(const Location other) const pure nothrow @nogc @safe
    {
        return (x - other.x) ^^ 2 + (y - other.y) ^^ 2;
    }
}

/// How an action went.
enum ActionResult : ubyte
{
    ok,
    notHere,    /// the entity is not on this node (not loaded, gone, or another node's)
    notAllowed, /// the rules forbid it (out of range, dead, not hostile, a spell it cannot cast now)
    failed,     /// it could not be done (no such spell, no room)
}

/// Where a player stands with a quest.
enum QuestProgress : ubyte
{
    none,       /// not taken (or abandoned)
    incomplete, /// under way
    complete,   /// its objectives done, not yet handed in
    failed,
    rewarded,   /// handed in
}

/// `GossipOptionIcon`
enum GossipIcon : ubyte
{
    chat = 0,
    vendor = 1,
    taxi = 2,
    trainer = 3,
    interact = 4,
}

/// An option of a gossip menu a script builds.
struct MenuOption
{
    GossipIcon icon;
    string text;
    uint action; /// what `GossipSelect.action` says when it is chosen
}

/// A gossip menu a script builds: up to 16 options, kept on the stack.
struct GossipMenu
{
    private MenuOption[16] options_;
    private ubyte count;

    /// Adds an option (beyond 16: ignored).
    ref GossipMenu add(GossipIcon icon, string text, uint action) return
    {
        if (count < options_.length)
            options_[count++] = MenuOption(icon, text, action);
        return this;
    }

    /// The options added.
    const(MenuOption)[] options() const return
    {
        return options_[0 .. count];
    }
}

/// `UnitStandStateType`, as far as scripts use it.
enum StandState : ubyte
{
    stand = 0,
    sit = 1,
    sleep = 3,
    dead = 7,
    kneel = 8,
    custom = 9, /// UNIT_STAND_STATE_CUSTOM: under the ground (a burster worm's Submerged)
}


/// How a creature reacts to others (`ReactStates`).
enum Reaction : ubyte
{
    passive,    /// never fights
    defensive,  /// fights back
    aggressive, /// also attacks on sight
}

/// `SheathState`: its weapons put away, or drawn.
enum Sheath : ubyte
{
    unarmed = 0,
    melee = 1,
    ranged = 2,
}

// ---------------------------------------------------------------------------
// Creature scripts (`@creature`, bound by `creature_template.ScriptName`); their first events in
// `dmangos.scripting.creatureevents`
// ---------------------------------------------------------------------------

public import dmangos.scripting.creatureevents;

/// `UnitFlags` a script sets or clears (`CreatureContext.unitFlags`).
enum UnitFlag : uint
{
    notAttackable = 0x0000_0002,
    immuneToPlayer = 0x0000_0100,
    immuneToNpc = 0x0000_0200,
    untargetable = 0x0001_0000,
    pacified = 0x0002_0000, /// Raid scripts
    stunned = 0x0004_0000,  /// Raid scripts
    uninteractible = 0x0200_0000,
}

/// NPC flags a script sets (`CreatureContext.npcFlags`): each version's own bits (2.4.3 moved the vendor's).
enum NpcFlags : uint { gossip = 0x1, questGiver = 0x2, vendor = isTbc ? 0x80 : 0x4 }

/// Plain factions (`FactionTemplate`): hostile to all players, the same but to each other's kind, friendly to all.
enum Faction : uint { monster = 14, hostile = 16, friendly = 35 }

/// Factions (`FactionTemplate`) escorted creatures take on their way (`FACTION_ESCORT_*`): the
/// side (alliance, horde, neutral) whose creatures are friendly, and whether those of the surroundings
/// hostile to them attack them on sight (active) or not (passive).
enum EscortFaction : uint
{
    allianceNeutralPassive = 10,
    hordeNeutralPassive = 33,
    neutralNeutralPassive = 113,
    allianceNeutralActive = 231,
    hordeNeutralActive = 232,
    neutralNeutralActive = 250,
    neutralFriendPassive = 290,
    neutralFriendActive = 495,
    alliancePassive = 774,
    hordePassive = 775,
}

/// A point of a creature's escort path (`script_waypoint`).
struct Waypoint
{
    Location at;
    uint waitMs; /// how long it stays there
    uint scriptId; /// its `dbscripts_on_creature_movement` script (0: none)
}

/// A creature it summoned died (`SummonedCreatureJustDied`), or went away alive, its time up
/// (`SummonedCreatureDespawn`; `gone`).
struct SummonedDied
{
    EntityRef summoned;
    EntityRef killer;
    bool gone; /// it did not die: its summoned time was up
}

/// A creature it summoned and sent somewhere (`CreatureContext.moveCreature`) arrived at `point`
/// (`SummonedMovementInform`).
struct SummonedArrived
{
    EntityRef summoned;
    uint point;
}

/// A player (or a pet) came into its sight (`MoveInLineOfSight`), before it decides whether to attack.
struct UnitInSight
{
    EntityRef unit;
}

/// A stealthed unit came near enough to put it on its guard, not near enough to be seen (CMaNGOS's
/// `AI_EVENT_...` stealth alert: a lookout turns and calls out).
struct StealthAlert
{
    EntityRef unit;
}

/// A player made a text emote (`TextEmotes`: 34 chicken, 21 cheer, 101 wave, ...) at it (`ReceiveEmote`).
struct EmoteReceived
{
    EntityRef player;
    uint textEmote;
}

/// The core's side of a creature script's context (`CreatureAI` implements it).
interface CreatureHost
{
    EntityRef hostSelf();
    EntityRef hostVictim();
    EntityRef hostVehicleOf(EntityRef rider);
    EntityRef hostPassengerIn(EntityRef vehicle, ubyte seat);
    ActionResult hostRefillVehicleAccessories(EntityRef vehicle);
    ActionResult hostMoveVehicleAccessory(EntityRef vehicle, ubyte from, ubyte to);
    ActionResult hostBoardVehicle(EntityRef vehicle, int seat);
    ActionResult hostLeaveVehicle(EntityRef rider);
    void hostTemplateLetter(EntityRef player, uint mailTemplate, uint delaySeconds);
    ubyte hostRaceOfPlayer(EntityRef who);
    bool hostInWater();
    ActionResult hostSetOwnHealth(uint health);
    uint hostOwnMaxHealth();
    void hostSuppressBodyLoot();
    uint hostHealthPercent();
    bool hostInCombat();
    bool hostHeroic();
    bool hostUnitTest(EntityRef who, uint variable, uint op, int value);
    uint hostEnemiesMeeting(uint variable, uint op, int value);
    Location hostLocation();
    uint hostHealthPercentOf(EntityRef who);
    uint hostHealthOf(EntityRef who);
    bool hostInMeleeReach(EntityRef who);
    ActionResult hostCast(uint spell, EntityRef target, bool triggered);
    ActionResult hostSay(int textEntry, EntityRef target);
    void hostEquip(uint mainHand, uint offHand, uint ranged);
    void hostRestoreEquipment();
    void hostStandState(StandState state);
    void hostCombatMovement(bool on);
    void hostRangedMode(bool on, float distance);
    void hostMeleeSchool(uint school);
    ActionResult hostInterruptOther(EntityRef who);
    void hostFaceAngle(float facing);
    void hostHoldFacing(bool on);
    void hostSchoolImmunity(uint schoolMask, bool on);
    void hostTauntImmunity(bool on);
    void hostMelee(bool on);
    EntityRef hostSummon(uint entry, Location at, uint despawnMs, EntityRef attack);
    void hostDespawn(uint delayMs);
    ActionResult hostSignal(EntityRef to, uint id, int value);
    void hostSignalDungeon(uint id, int value);
    void hostLog(string text);
    void hostMoveTo(Location at, uint point, bool run);
    bool hostMoving();
    bool hostWaypoint(size_t index, out Waypoint point);
    size_t hostWaypointCount();
    float hostDistanceTo(EntityRef who);
    bool hostAlive(EntityRef who);
    void hostQuestEvent(EntityRef player, uint quest);
    void hostFailQuest(EntityRef player, uint quest);
    void hostNpcFlags(uint flags);
    void hostRestoreNpcFlags();
    void hostGossipMenu(EntityRef player, uint menu);
    void hostCloseGossip(EntityRef player);
    uint hostRandom(uint below);
    QuestProgress hostQuestStatus(EntityRef player, uint quest);
    EntityRef hostRandomTarget();
    ActionResult hostSayBroadcast(EntityRef speaker, uint text, EntityRef target);
    void hostEmote(uint emote);
    EntityRef hostCreatureNearby(uint entry, float range);
    ActionResult hostDespawnOther(EntityRef creature, uint delayMs);
    void hostSendGossip(EntityRef player, uint textId, const(MenuOption)[] options, bool withQuests);

    void hostSetFaction(uint faction);
    void hostUnitFlags(uint flags, bool set);
    void hostReactState(Reaction state);
    void hostDeathPrevention(bool on);
    void hostHoldCombat(bool on);
    void hostEvade();
    ActionResult hostAttackBy(EntityRef attacker, EntityRef target);
    ActionResult hostMoveOther(EntityRef creature, Location at, uint point, bool run);
    void hostFace(EntityRef target);
    void hostSheath(Sheath state);
    void hostMount(uint display);
    void hostAttackTimePercent(uint percent);
    int hostPowerOf(EntityRef who, ubyte power);
    int hostMaxPowerOf(EntityRef who, ubyte power);
    ActionResult hostSetPowerOf(EntityRef who, ubyte power, int value);
    void hostDie();
    void hostDieBeaten();
    bool hostChangeEntry(uint entry);
    EntityRef hostObjectNearby(uint entry, float range);
    ActionResult hostUseObject(EntityRef object);
    uint hostRespawnObjectsNear(uint entry, float range, uint seconds);
    ActionResult hostRemoveAura(EntityRef who, uint spell);
    ActionResult hostRemoveOwnAura(EntityRef who, uint spell);
    bool hostHasAura(EntityRef who, uint spell);
    uint hostAuraStacks(EntityRef who, uint spell);
    bool hostHasAuraType(EntityRef who, uint type, uint family);
    ActionResult hostSayOther(EntityRef speaker, int entry, EntityRef target);
    void hostMovementScript(uint id);
    void hostRelay(int id, EntityRef target);
    void hostKillCredit(EntityRef player, uint entry);
    ActionResult hostFactionOf(EntityRef creature, uint faction);
    ActionResult hostUnitFlagsOf(EntityRef creature, uint flags, bool set);
    ActionResult hostStandStateOf(EntityRef creature, StandState state);
    ActionResult hostWalkPathOf(EntityRef creature, uint pathId, bool run);
    ActionResult hostFollowOf(EntityRef creature, EntityRef leader, float distance, float angle);
    size_t hostPlayersNearby(float range, EntityRef[] found);
    ActionResult hostWalkPathFrom(EntityRef creature, uint point, uint pathId, bool run);
    ActionResult hostPausePathOf(EntityRef creature, bool paused);
    void hostFollow(EntityRef leader, float distance, float angle);
    ActionResult hostCastAs(EntityRef caster, uint spell, EntityRef target, bool triggered);
    ActionResult hostObjectUsable(EntityRef object, bool usable);
    uint hostEntryOf(EntityRef who);
    void hostGroupQuestEvent(EntityRef player, uint quest);
    bool hostGroupNear(EntityRef player, float range);
    bool hostLocationOf(EntityRef who, out Location at);
    bool hostSpellDestination(uint spell, out Location at);
    void hostEmoteState(uint emote);
    void hostPlaySound(uint sound, bool music);
    void hostNoThreat(bool on);
    void hostScriptedCharm(bool on);
    size_t hostCreaturesNearby(uint entry, float range, EntityRef[] found);
    EntityRef hostOwner();
    EntityRef hostOwnerOfUnit(EntityRef who);
    uint hostItemCount(EntityRef player, uint item);
    uint hostGiveItem(EntityRef player, uint item, uint count);
    uint hostTakeItem(EntityRef player, uint item, uint count);
    // Dungeon scripts:
    EntityRef hostPlayerNearby(float range);

    int hostAskDungeon(uint id);
    EntityRef hostSelectTarget(Pick pick, uint filter, uint skip);
    size_t hostThreatList(EntityRef[] into);
    ActionResult hostModifyThreat(EntityRef target, int percent);
    size_t hostPlayersNear(float range, EntityRef[] into);
    void hostTeleport(Location at);
    void hostZoneCombat();
    bool hostCasting();
    void hostInterrupt();
    void hostFlying(bool on);
    void hostDisplay(uint model);
    void hostArmor(uint armor);
    void hostFixate(EntityRef who);
    ActionResult hostAddThreatOf(EntityRef creature, EntityRef target, float amount);
    ActionResult hostCastCustomBy(EntityRef caster, uint spell, EntityRef target, int[3] values, ubyte which);
    void hostSetHealthPercent(EntityRef who, uint percent);
    void hostRooted(bool on);
    void hostAddThreat(EntityRef who, float amount);
    void hostMoveNow(Location at, uint point, bool run);
    void hostSpellList(uint id);
    void hostPauseSpellList(bool on);
    ubyte hostClassOf(EntityRef who);

    ActionResult hostTeleportPlayer(EntityRef player, Location at);
    ActionResult hostMovementScriptOf(EntityRef creature, uint id);
    float hostThreatOf(EntityRef who);

    uint hostLevelOf(EntityRef who);
    uint hostSkillOf(EntityRef player, uint skill);
    bool hostKnowsSpell(EntityRef player, uint spell);
    Standing hostStandingOf(EntityRef player, uint faction);
    bool hostWearsItemNeeding(EntityRef player, uint spell);
    bool hostTakeMoney(EntityRef player, uint copper);
    void hostUnlearnSpell(EntityRef player, uint spell);
    void hostOpenWindow(EntityRef player, NpcWindow window);
    void hostZoneUnderAttack(EntityRef attacker);
    void hostWalkPath(uint pathId, bool run);
    void hostWalkTablePath(uint pathId, bool run);
    void hostWalkScriptPath(uint pathId, bool run);
    void hostWander(float radius);
    ActionResult hostYellToZone(EntityRef speaker, uint text);
    uint hostAreaId();
    ActionResult hostSendHome(EntityRef creature);
    ActionResult hostSendAiEvent(EntityRef creature, uint type);
    bool hostObjectActive(EntityRef object);
    ActionResult hostResetObject(EntityRef object);
    void hostPlaceObject(uint entry, Location at, uint seconds);

    // The war effort:
    void hostWarEffortHandIn(uint quest, uint resource);
    void hostWarEffortColossus(uint colossus);
    void hostSunsReachHandIn(uint counter, uint count);
    void hostLearnTitle(EntityRef player, uint title);
    void hostGroupKillCredit(EntityRef player, uint entry);
    void hostGroupFailQuest(EntityRef player, uint quest);
    ActionResult hostFaceAngleOf(EntityRef creature, float facing);
    bool hostTableWaypoint(uint path, size_t index, out Waypoint point);
    size_t hostTableWaypointCount(uint path);
    void hostWalkTablePathFrom(uint pathId, uint from, bool run);
    size_t hostObjectsNearby(uint entry, float range, EntityRef[] found);
    ActionResult hostUseUpObject(EntityRef object);
    ActionResult hostEmoteOf(EntityRef creature, uint emote);
    ActionResult hostEvadeOf(EntityRef creature);
    bool hostGameEventActive(uint id, bool holiday);
    ubyte hostGender();
    ActionResult hostWhisper(uint text, EntityRef player);
    void hostWintergraspKill(EntityRef killer);
    RuleBook hostRules();
    EntityRef hostWoundedFriend(float range, uint percent);
    EntityRef hostNearestUnit(float range, bool enemy, bool playersOnly);
    void hostEvadeHome();
    uint hostTemplateNpcFlags();
    void hostCallForHelp(float range);
    bool hostFlee();
    void hostNoticePlayers(EntityRef creature);
    void hostPhasesOf(EntityRef creature, uint phases);
    void hostHealthRegeneration(bool on);
    void hostCorpseSeconds(uint seconds);
    void hostBossFrame(bool shown, ubyte order);
}

/// Where a player stands with a faction (`ReputationRank`).
enum Standing : ubyte
{
    hated,
    hostile,
    unfriendly,
    neutral,
    friendly,
    honored,
    revered,
    exalted,
}

/// A window of an NPC's service a script opens for a player (`CreatureContext.openWindow`).
enum NpcWindow : ubyte
{
    vendor,  /// its goods (`SEND_VENDORLIST`)
    trainer, /// its training (`SEND_TRAINERLIST`)
    bank,    /// the player's bank (it must be a banker)
    mailbox, /// 3.3.5a: the player's letters
}

/**
 * A creature script's handle on its creature and the world, for the length of one handler. It
 * cannot be copied or kept: what persists is the script's own state.
 */
interface ScourgeCampHost
{
    bool hostDisruptEngineer(EntityRef player);
    long hostInvasionCampaign(out uint generation);
    void hostCampDefeated(long campaign, uint generation);
}

struct CreatureContext
{
    bool disruptEngineer(EntityRef player)
    {
        auto camp = cast(ScourgeCampHost) host;
        return camp !is null && camp.hostDisruptEngineer(player);
    }
    long invasionCampaign(out uint generation)
    {
        auto camp = cast(ScourgeCampHost) host;
        return camp is null ? 0 : camp.hostInvasionCampaign(generation);
    }
    void campDefeated(long campaign, uint generation)
    {
        if (auto camp = cast(ScourgeCampHost) host)
            camp.hostCampDefeated(campaign, generation);
    }
    private CreatureHost host;
    private bool consumed_;

    @disable this(this);

    /// The core makes one around its creature.
    this(CreatureHost host) pure nothrow @nogc @safe
    {
        this.host = host;
    }

    /// The creature itself.
    @property EntityRef self() { return host.hostSelf(); }

    /// Whom it fights; nothing when it does not.
    @property EntityRef victim() { return host.hostVictim(); }

    /// Its health in percent.
    @property uint healthPercent() { return host.hostHealthPercent(); }

    /// Whether it is fighting.
    @property bool inCombat() { return host.hostInCombat(); }

    /// Whether its copy of the dungeon is heroic.
    @property bool heroic() { return host.hostHeroic(); }

    /// Whether `who` passes a test of the database spell lists' (`dmangos.scripting.abilities.UnitTest`): variable,
    /// comparison, value. A variable the server does not know passes.
    bool unitTest(EntityRef who, uint variable, uint op, int value) { return host.hostUnitTest(who, variable, op, value); }

    /// How many living units of its threat list pass that test.
    uint enemiesMeeting(uint variable, uint op, int value) { return host.hostEnemiesMeeting(variable, op, value); }

    /// Where it is.
    @property Location location() { return host.hostLocation(); }

    /// Another unit's health in percent; uint.max if it is not here.
    uint healthPercentOf(EntityRef who) { return host.hostHealthPercentOf(who); }

    /// Another unit's current HP. Absent units have zero HP.
    uint healthOf(EntityRef who) { return host.hostHealthOf(who); }

    /// Whether the creature can reach this unit with a melee swing.
    bool inMeleeReach(EntityRef who) { return host.hostInMeleeReach(who); }

    /// Casts `spell` at `target` (by default its victim), as its spells are cast: range, line of
    /// sight, power and the spell's own rules apply. `triggered`: no cast time, no cost.
    ActionResult castSpell(uint spell, EntityRef target = EntityRef.init, bool triggered = false)
    {
        return host.hostCast(spell, target ? target : host.hostVictim(), triggered);
    }

    /// Casts `spell` at itself.
    ActionResult castSelf(uint spell, bool triggered = false)
    {
        return host.hostCast(spell, host.hostSelf(), triggered);
    }

    /// Says (yells, emotes: as the row says) the `script_texts` row `entry` (negative), with its sound and emote.
    ActionResult say(int entry, EntityRef target = EntityRef.init) { return host.hostSay(entry, target); }

    /// Holds these items (item entries; 0: nothing in that hand).
    void equip(uint mainHand, uint offHand = 0, uint ranged = 0) { host.hostEquip(mainHand, offHand, ranged); }

    /// Holds what its template gives it again.
    void restoreEquipment() { host.hostRestoreEquipment(); }

    /// Stands, sits, kneels.
    void standState(StandState state) { host.hostStandState(state); }

    /// Another creature here stands, sits, kneels (Kil'jaeden's end: the soldiers kneeling before Velen).
    ActionResult standStateOf(EntityRef creature, StandState state) { return host.hostStandStateOf(creature, state); }

    /// Whether it follows its victim in a fight.
    void combatMovement(bool on) { host.hostCombatMovement(on); }

    /// Whether it keeps `distance` yards from its victim to cast, closing in only when it cannot (CMaNGOS's
    /// `SetRangedMode`: Kiggler the Crazed, Krosh Firehand); off again, it follows its victim close. Kept through
    /// its evades.
    void rangedMode(bool on, float distance = 0) { host.hostRangedMode(on, distance); }

    /// Its swings strike with `school` (`SpellSchools`: 0 physical, 4 frost, 3 nature, ...) until it respawns
    /// (Hydross the Unstable: frost, corrupted nature).
    void meleeSchool(uint school) { host.hostMeleeSchool(school); }

    /// It becomes immune to the schools of `schoolMask` (bit `1 << school`), or no longer, beside its template's,
    /// until it respawns (`ApplySpellImmune` by school: Hydross's forms).
    void schoolImmunity(uint schoolMask, bool on) { host.hostSchoolImmunity(schoolMask, on); }

    /// It becomes immune to effects and auras that force it to attack the caster.
    void tauntImmunity(bool on) { host.hostTauntImmunity(on); }

    /// Whether it swings at its victim.
    void melee(bool on) { host.hostMelee(on); }

    /// A creature of `entry` at `at` (its own place if zero), gone after `despawnMs` (0: when it dies),
    /// attacking `attack`; nothing if it could not be made.
    EntityRef summon(uint entry, Location at = Location.init, uint despawnMs = 0, EntityRef attack = EntityRef.init)
    {
        return host.hostSummon(entry, at, despawnMs, attack);
    }

    /// Goes away (to come back after its respawn time) in `delayMs`.
    void despawn(uint delayMs = 0) { host.hostDespawn(delayMs); }

    /// A `Signal` for another creature's script, or a game object's.
    ActionResult signal(EntityRef to, uint id, int value = 0) { return host.hostSignal(to, id, value); }

    /// A `Signal` for its dungeon's script (outside a dungeon: its continent's world map script, if any).
    void signalDungeon(uint id, int value = 0) { host.hostSignalDungeon(id, value); }

    /// A line in the server's log, naming the creature.
    void log(string text) { host.hostLog(text); }

    /// Walks (runs) to `at` in a straight line; `MovementDone(point)` follows on arrival. A fight
    /// interrupts it; once home from the fight it goes on there.
    void moveTo(Location at, uint point, bool run = false) { host.hostMoveTo(at, point, run); }

    /// Whether it is on its way somewhere (a `moveTo`, or a path of its own).
    @property bool moving() { return host.hostMoving(); }

    /// Point `index` of its escort path (`script_waypoint`); false past the end.
    bool waypoint(size_t index, out Waypoint point) { return host.hostWaypoint(index, point); }

    /// How many points its escort path has.
    @property size_t waypointCount() { return host.hostWaypointCount(); }
    /// Point `index` of path `path` of `waypoint_path` (0: its escort path, as `waypoint`); false past the end.
    bool waypointOf(uint path, size_t index, out Waypoint point)
        { return path ? host.hostTableWaypoint(path, index, point) : host.hostWaypoint(index, point); }
    /// How many points path `path` of `waypoint_path` has (0: its escort path's).
    size_t waypointCountOf(uint path) { return path ? host.hostTableWaypointCount(path) : host.hostWaypointCount(); }

    /// Yards to another entity on its map (seen here, if another node simulates it); infinity if not.
    float distanceTo(EntityRef who) { return host.hostDistanceTo(who); }

    /// Whether a unit is alive. One not here is not in a dungeon (it is gone), but counts as alive on a continent,
    /// where another node may have it; nobody (an empty reference) never is.
    bool alive(EntityRef who) { return host.hostAlive(who); }

    /// `AreaExploredOrEventHappens`: the event quest `quest` waits for happened for `player`.
    void questEvent(EntityRef player, uint quest) { host.hostQuestEvent(player, quest); }

    /// `FailQuest`: `player`'s quest under way fails.
    void failQuest(EntityRef player, uint quest) { host.hostFailQuest(player, quest); }

    /// Its NPC flags (gossip, quest giver, ...), until `restoreNpcFlags`.
    void npcFlags(uint flags) { host.hostNpcFlags(flags); }

    /// Its template's NPC flags again.
    void restoreNpcFlags() { host.hostRestoreNpcFlags(); }

    /// Shows `player` the `gossip_menu` `menu` from it.
    void gossipMenu(EntityRef player, uint menu) { host.hostGossipMenu(player, menu); }

    /// Closes `player`'s gossip window.
    void closeGossip(EntityRef player) { host.hostCloseGossip(player); }

    /// Shows `player` a menu the script built, under `npc_text` `textId` (0: its usual greeting; with its quests, by default);
    /// the option chosen comes back as `GossipSelect` with its action.
    void sendGossip(EntityRef player, uint textId, const ref GossipMenu menu, bool withQuests = true)
    {
        host.hostSendGossip(player, textId, menu.options, withQuests);
    }

    /// Where `player` stands with `quest`.
    QuestProgress questStatus(EntityRef player, uint quest) { return host.hostQuestStatus(player, quest); }

    /// One of those it fights (its threat list), at random; nothing if it fights nobody.
    EntityRef randomTarget() { return host.hostRandomTarget(); }

    /// Says (yells, emotes: as the row says) the `broadcast_text` row `text`.
    ActionResult sayText(uint text, EntityRef target = EntityRef.init)
    {
        return host.hostSayBroadcast(host.hostSelf(), text, target);
    }

    /// Says one of these `broadcast_text` rows, at random.
    ActionResult sayOneOf(const uint[] texts...)
    {
        return sayText(texts[random(cast(uint) texts.length)]);
    }

    /// Another creature here says `broadcast_text` row `text` (a scene with two speakers).
    ActionResult sayAs(EntityRef speaker, uint text, EntityRef target = EntityRef.init)
    {
        return host.hostSayBroadcast(speaker, text, target);
    }

    /// Plays emote `emote` (`Emotes`: 1 talk, 25 point, ...).
    void emote(uint emote) { host.hostEmote(emote); }

    /// A living creature of `entry` within `range` yards of it; nothing if none.
    EntityRef creatureNearby(uint entry, float range) { return host.hostCreatureNearby(entry, range); }

    /// Another creature here goes away (to come back after its respawn time) in `delayMs`.
    ActionResult despawn(EntityRef creature, uint delayMs = 0) { return host.hostDespawnOther(creature, delayMs); }

    /// A random number below `below` (from the map's generator).
    uint random(uint below) { return host.hostRandom(below); }

    /// For `GossipHello` and `GossipSelect`: the script answered; the usual menu or action does not follow.
    void consume() { consumed_ = true; }

    /// Whether a handler called `consume`.
    @property bool consumed() const { return consumed_; }


    /// Its faction (`FactionTemplate.dbc`), until it respawns; 0: its template's again.
    void setFaction(uint faction) { host.hostSetFaction(faction); }

    /// Sets (or clears) unit flags (`UnitFlags`: 0x100 immune to players, 0x200 immune to creatures,
    /// 0x2000000 not interactible).
    void unitFlags(uint flags, bool set = true) { host.hostUnitFlags(flags, set); }

    /// Whether it attacks on sight, only fights back, or never fights.
    void reactState(Reaction state) { host.hostReactState(state); }

    /// While on, a blow that would kill it leaves it at 1 health (`Damaged` still says it).
    void deathPrevention(bool on) { host.hostDeathPrevention(on); }

    /// Keep a scripted fight active while its players are temporarily all dead or away.
    void holdCombat(bool on) { host.hostHoldCombat(on); }

    /// Gives up its fight and goes back where it started it (`Evaded`, then `Reset` there).
    void evade() { host.hostEvade(); }

    /// It (or another creature here, `attacker`) attacks `target`.
    ActionResult attack(EntityRef target) { return host.hostAttackBy(host.hostSelf(), target); }

    /// ditto
    ActionResult attack(EntityRef attacker, EntityRef target) { return host.hostAttackBy(attacker, target); }

    /// Another creature here walks (runs) to `at`; if it is one this creature summoned, its arrival comes
    /// back to this script as `SummonedArrived(point)`.
    ActionResult moveCreature(EntityRef creature, Location at, uint point, bool run = false)
    {
        return host.hostMoveOther(creature, at, point, run);
    }

    /// Turns to face `target`.
    void face(EntityRef target) { host.hostFace(target); }

    /// It turns to `facing` (radians, as `Location.orientation`), where it stands.
    void faceAngle(float facing) { host.hostFaceAngle(facing); }
    /// Another creature here plays emote `emote`; gives up its fight and goes home (`CombatStop`, a spar's end).
    ActionResult emoteOf(EntityRef creature, uint emote) { return host.hostEmoteOf(creature, emote); }
    ActionResult evadeOf(EntityRef creature) { return host.hostEvadeOf(creature); } /// ditto
    /// Another creature here not fighting turns to `facing` (radians).
    ActionResult faceAngleOf(EntityRef creature, float facing) { return host.hostFaceAngleOf(creature, facing); }

    /// In a fight it keeps its facing and shows no target (`on`: the Lurker Below's Spout, his spell turning him),
    /// or faces its victim again; let go by itself as it leaves the fight.
    void holdFacing(bool on) { host.hostHoldFacing(on); }

    /// Draws its weapons (or puts them away).
    void sheath(Sheath state) { host.hostSheath(state); }

    /// Rides model `display`; 0: off its mount.
    void mount(uint display) { host.hostMount(display); }

    /// Swings at `percent` of its own attack time: 100 its own (Malchezaar's axes: 67, half again as fast).
    void attackTimePercent(uint percent) { host.hostAttackTimePercent(percent); }

    /// A unit's power of a kind; -1 if it has none of it or is not here.
    int power(EntityRef who, Power kind) { return host.hostPowerOf(who, kind); }

    /// A unit's most power of a kind; -1 if it has none of it or is not here.
    int maxPower(EntityRef who, Power kind) { return host.hostMaxPowerOf(who, kind); }

    /// A unit's power of a kind becomes `value` (at most its most; a cost no client spell takes, the Curator's
    /// flares).
    ActionResult setPower(EntityRef who, Power kind, int value) { return host.hostSetPowerOf(who, kind, value); }

    /// Dies, nobody's kill.
    void die() { host.hostDie(); }

    /// Dies, the kill of those who fought it (whoever tapped it: its loot, their credit); nobody's if none did.
    void dieBeaten() { host.hostDieBeaten(); }

    /// Becomes a creature of `entry` (its name, model, faction, level); false if there is no such entry.
    bool changeEntry(uint entry) { return host.hostChangeEntry(entry); }

    /// A game object of `entry` within `range` yards of it; nothing if none.
    EntityRef objectNearby(uint entry, float range) { return host.hostObjectNearby(entry, range); }

    /// Uses a door, button or cage near it: open for the object's own time, then closed again.
    ActionResult useObject(EntityRef object) { return host.hostUseObject(object); }
    /// The game objects of `entry` within `range` yards, as many as `found` holds; how many were put there.
    size_t objectsNearby(uint entry, float range, EntityRef[] found) { return host.hostObjectsNearby(entry, range, found); }
    /// A game object here plays its custom animation and goes until its respawn (a charge set off).
    ActionResult useUpObject(EntityRef object) { return host.hostUseUpObject(object); }

    /// The game objects of `entry` within `range` yards of it that are not there (used up, or not there by
    /// default: a scene's smoke and fire) come back for `seconds` (0: until their own respawn time says); how many.
    uint respawnObjectsNear(uint entry, float range, uint seconds = 0)
    {
        return host.hostRespawnObjectsNear(entry, range, seconds);
    }

    /// `spell`'s aura goes from `who` (itself, another creature here, a player).
    ActionResult removeAura(EntityRef who, uint spell) { return host.hostRemoveAura(who, spell); }

    /// Remove this creature's application of a spell while keeping the other casters' applications.
    ActionResult removeOwnAura(EntityRef who, uint spell) { return host.hostRemoveOwnAura(who, spell); }

    /// Whether `who` (itself, another creature or a player here) has `spell`'s aura.
    bool hasAura(EntityRef who, uint spell) { return host.hostHasAura(who, spell); }

    /// The largest stack of `spell` on `who`, or zero.
    uint auraStacks(EntityRef who, uint spell) { return host.hostAuraStacks(who, spell); }

    /// Whether an applied aura effect matches its client type and, optionally, spell family.
    bool hasAuraType(EntityRef who, uint type, uint family = 0) { return host.hostHasAuraType(who, type, family); }

    /// Runs `dbscripts_on_creature_movement` script `id` on it (as a waypoint's script runs).
    void movementScript(uint id) { host.hostMovementScript(id); }

    /// Starts `dbscripts_on_relay` script `id` (negative: one of relay group -`id`) on it, with `target`.
    void relay(int id, EntityRef target = EntityRef.init) { host.hostRelay(id, target); }

    /// `KilledMonsterCredit` (or `TalkedToCreature`) of `entry` for `player`.
    void killCredit(EntityRef player, uint entry) { host.hostKillCredit(player, entry); }
    /// ditto, for `player` and the members of its group near it (`RewardPlayerAndGroupAtEventCredit`).
    void groupKillCredit(EntityRef player, uint entry) { host.hostGroupKillCredit(player, entry); }
    /// `FailQuest` for `player` and the members of its group near it (a caravan lost).
    void groupFailQuest(EntityRef player, uint quest) { host.hostGroupFailQuest(player, quest); }

    /// Another creature here says the `script_texts` row `entry` (negative), with its sound and emote.
    ActionResult sayOther(EntityRef speaker, int entry, EntityRef target = EntityRef.init)
    {
        return host.hostSayOther(speaker, entry, target);
    }


    /// Its dungeon script's answer to question `id` (`Asked`), on a continent its world map script's; 0 unanswered.
    int askDungeon(uint id) { return host.hostAskDungeon(id); }

    /// One of those it fights, picked by `pick` among those `filter` (`PickFilter` bits) lets through,
    /// the first `skip` passed over (the second most hated: `Pick.topThreat`, skip 1); nothing if none.
    EntityRef selectTarget(Pick pick, uint filter = 0, uint skip = 0) { return host.hostSelectTarget(pick, filter, skip); }

    /// Those it fights (its threat list), most hated first, as many as `into` holds; how many were written.
    size_t threatList(EntityRef[] into) { return host.hostThreatList(into); }

    /// The creature vehicle that carries `rider` on this map.
    EntityRef vehicleOf(EntityRef rider) { return host.hostVehicleOf(rider); }

    /// The unit occupying `seat` in the creature vehicle, or nothing if the seat is free.
    EntityRef passengerIn(EntityRef vehicle, ubyte seat) { return host.hostPassengerIn(vehicle, seat); }

    /// Spawn this vehicle's database accessories in any seat that no longer has one.
    ActionResult refillVehicleAccessories(EntityRef vehicle) { return host.hostRefillVehicleAccessories(vehicle); }

    /// Moves an accessory between two seats of its vehicle, keeping the accessory's health and auras.
    ActionResult moveVehicleAccessory(EntityRef vehicle, ubyte from, ubyte to)
    {
        return host.hostMoveVehicleAccessory(vehicle, from, to);
    }

    /// It takes seat `seat` of `vehicle` (negative: any free one) and rides along (a rescued prisoner on a drake).
    ActionResult boardVehicle(EntityRef vehicle, int seat = -1) { return host.hostBoardVehicle(vehicle, seat); }

    /// `rider` (it itself by default; a player or a creature) gets out of the vehicle it rides; a creature falls to the
    /// ground from a flying one.
    ActionResult leaveVehicle(EntityRef rider = EntityRef.init)
    {
        return host.hostLeaveVehicle(rider ? rider : host.hostSelf());
    }

    /// `player` gets a letter of `MailTemplate.dbc` from it, with what its mail loot gives, `delaySeconds` from now.
    void templateLetter(EntityRef player, uint mailTemplate, uint delaySeconds = 0)
    {
        host.hostTemplateLetter(player, mailTemplate, delaySeconds);
    }

    /// A player's race (`Races`: 1 human .. 11 draenei); 0 for anyone else.
    ubyte raceOf(EntityRef who) { return host.hostRaceOfPlayer(who); }

    /// The creature is standing below the surface of a body of water on the map.
    bool inWater() { return host.hostInWater(); }

    /// Set its current health to an amount, such as damage carried over from a separate encounter actor.
    ActionResult setOwnHealth(uint health) { return host.hostSetOwnHealth(health); }

    /// Its maximum health in points, including applied auras.
    uint maxHealth() { return host.hostOwnMaxHealth(); }

    /// Skip loot for this death when other members of the encounter are still alive.
    void suppressBodyLoot() { host.hostSuppressBodyLoot(); }

    /// `target`'s threat on it changes by `percent` (-100: none left; it stays on the list).
    ActionResult modifyThreat(EntityRef target, int percent) { return host.hostModifyThreat(target, percent); }

    /// Everyone's threat on it gone (`DoResetThreat`).
    void resetThreat() { host.hostModifyThreat(EntityRef.init, -100); }

    /// The living players within `range` yards, as many as `into` holds.
    size_t playersNear(float range, EntityRef[] into) { return host.hostPlayersNear(range, into); }

    /// It is at `at` at once (`NearTeleportTo`), on its map.
    void teleport(Location at) { host.hostTeleport(at); }

    /// In a dungeon: every living player of the copy joins its fight (`DoZoneInCombat`).
    void zoneCombat() { host.hostZoneCombat(); }

    /// Whether it is casting a spell.
    @property bool casting() { return host.hostCasting(); }

    /// Its spell being cast is stopped.
    void interrupt() { host.hostInterrupt(); }

    /// Another unit here stops its cast and channel (Hydross's beam helpers, as he is corrupted).
    ActionResult interrupt(EntityRef who) { return host.hostInterruptOther(who); }



    /// Another creature here takes faction `faction` (0: its template's).
    ActionResult setFactionOf(EntityRef creature, uint faction) { return host.hostFactionOf(creature, faction); }

    /// Sets (or clears) unit flags of another creature here.
    ActionResult unitFlagsOf(EntityRef creature, uint flags, bool set = true)
    {
        return host.hostUnitFlagsOf(creature, flags, set);
    }

    /// Follows `leader` (a player or a creature), `distance` yards off at `angle` radians from its facing;
    /// nothing: stops following and stands.
    void follow(EntityRef leader, float distance = 2.5f, float angle = 1.5708f)
    {
        host.hostFollow(leader, distance, angle);
    }

    /// Another creature here casts `spell` at `target`.
    ActionResult castAs(EntityRef caster, uint spell, EntityRef target, bool triggered = false)
    {
        return host.hostCastAs(caster, spell, target, triggered);
    }

    /// It flies (`moveTo` flies it, and it hovers where it stops), or walks again.
    void flying(bool on) { host.hostFlying(on); }

    /// It looks like model `model` (0: its own again).
    void display(uint model) { host.hostDisplay(model); }

    /// Its victim is `who` whatever the threat, while `who` is on its threat list (`FixateTarget`; none: as the
    /// threat says again).
    void fixate(EntityRef who) { host.hostFixate(who); }

    /// Its armor is `armor` beside what its auras add (0: its own again).
    void armor(uint armor) { host.hostArmor(armor); }

    /// A creature's health (its own by default) set to `percent` of its most.
    void setHealthPercent(uint percent, EntityRef who = EntityRef.init)
    {
        host.hostSetHealthPercent(who ? who : host.hostSelf(), percent);
    }

    /// Held in place (it still turns and casts), or free to move again.
    void rooted(bool on) { host.hostRooted(on); }

    /// Threat of `who` (a unit here) on it, added (its list takes it in if it was not there).
    void addThreat(EntityRef who, float amount) { host.hostAddThreat(who, amount); }

    /// `target` is on another creature's threat list, by `amount` more (Solarian's agents at their player).
    ActionResult addThreat(EntityRef creature, EntityRef target, float amount)
    {
        return host.hostAddThreatOf(creature, target, amount);
    }

    /// `CastCustomSpell`: `caster` (it, or a unit near) casts `spell` at `target`, triggered, its effects' amounts
    /// the given ones (`values[i]` for each effect `i` with its bit in `which`): the Essence of Desire's blows back.
    ActionResult castCustom(EntityRef caster, uint spell, EntityRef target, int[3] values, ubyte which = 1)
    {
        return host.hostCastCustomBy(caster, spell, target, values, which);
    }

    /// As `moveTo`, but at once even in a fight (turn its combat movement off first, or it chases its
    /// victim again): a dragon taking to the air, a boss going to its place.
    void moveNow(Location at, uint point, bool run = true) { host.hostMoveNow(at, point, run); }

    /// The spells it casts by itself in a fight: `creature_spell_list` `id` from now (0: its template's).
    void spellList(uint id) { host.hostSpellList(id); }

    /// Holds casts from the creature's database spell list while its cooldowns keep running.
    void pauseSpellList(bool on) { host.hostPauseSpellList(on); }

    /// A player's class (`Classes`: 1 warrior .. 11 druid); 0 for anyone else.
    ubyte classOf(EntityRef who) { return host.hostClassOf(who); }

    /// Whether players may use a game object here (`GO_FLAG_NO_INTERACT` cleared or set).
    ActionResult objectUsable(EntityRef object, bool usable) { return host.hostObjectUsable(object, usable); }

    /// The entry of a creature or object here (its current one, after a `changeEntry`); 0 if not here.
    uint entryOf(EntityRef who) { return host.hostEntryOf(who); }

    /// `RewardPlayerAndGroupAtEventExplored`: the event of `quest` for `player` and the members of its group
    /// near it (within 100 yards of the creature).
    void groupQuestEvent(EntityRef player, uint quest) { host.hostGroupQuestEvent(player, quest); }

    /// Whether a living player of `player`'s group, other than `player`, is within `range` of the creature.
    bool groupNear(EntityRef player, float range) { return host.hostGroupNear(player, range); }

    /// Where another unit or object on its map is; false if it is not seen here.
    bool locationOf(EntityRef who, out Location at) { return host.hostLocationOf(who, at); }

    /// The spell's destination from the world database, when it is on this map.
    bool spellDestination(uint spell, out Location at) { return host.hostSpellDestination(spell, at); }

    /// The emote it keeps playing (`EMOTE_STATE_*`: 234 chopping wood, 173 working; 0: none).
    void emoteState(uint emote) { host.hostEmoteState(emote); }

    /// Plays sound `sound` (`SoundEntries.dbc`) from it for the players who see it; `music`: as music
    /// (CMaNGOS's `PlayMusic`), else as a sound (`PlayDirectSound`).
    void playSound(uint sound, bool music = false) { host.hostPlaySound(sound, music); }

    /// What it does is no threat to those it fights: on their threat lists, at none (CMaNGOS's
    /// `SetNoThreatState`; an ally fighting beside the players, its foe on them).
    void noThreat(bool on) { host.hostNoThreat(on); }

    /// Charmed by a player, it neither fights nor follows as a pet: its script goes on moving it (CMaNGOS's
    /// `CanHandleCharm`: Karazhan's chess pieces).
    void scriptedCharm(bool on) { host.hostScriptedCharm(on); }

    /// The living creatures of `entry` within `range` yards, as many as `found` holds; how many were put there.
    size_t creaturesNearby(uint entry, float range, EntityRef[] found) { return host.hostCreaturesNearby(entry, range, found); }

    /// Whose it is: the player whose pet it is, or whoever summoned it; nothing for a creature of its own.
    @property EntityRef owner() { return host.hostOwner(); }

    /// ditto, of another creature here (who a killer's blow counts for).
    EntityRef ownerOf(EntityRef who) { return host.hostOwnerOfUnit(who); }

    /// How many of `item` a player here carries (its bank not counted).
    uint itemCount(EntityRef player, uint item) { return host.hostItemCount(player, item); }

    /// Gives a player here `count` of `item`, into its bags as far as they hold; how many it got.
    uint giveItem(EntityRef player, uint item, uint count = 1) { return host.hostGiveItem(player, item, count); }

    /// Takes up to `count` of `item` from the player's carried bags. Returns how many it took.
    uint takeItem(EntityRef player, uint item, uint count = 1) { return host.hostTakeItem(player, item, count); }
    // Dungeon scripts:

    /// The nearest living player within `range` yards that may be attacked; nothing if none.
    EntityRef playerNearby(float range) { return host.hostPlayerNearby(range); }


    /// `player` (or a creature here) is at `at` at once, on this map (C'Thun swallowing a player).
    ActionResult teleport(EntityRef player, Location at) { return host.hostTeleportPlayer(player, at); }

    /// Runs `dbscripts_on_creature_movement` script `id` on another creature here (as its waypoint's script
    /// runs: a summoned imp walked along its path by this script).
    ActionResult movementScript(EntityRef creature, uint id) { return host.hostMovementScriptOf(creature, id); }

    /// `who`'s threat on it (0 if `who` is not on its threat list).
    float threatOf(EntityRef who) { return host.hostThreatOf(who); }


    /// A unit's level (a player's or a creature's here); 0 if it is not here.
    uint levelOf(EntityRef who) { return host.hostLevelOf(who); }

    /// A player's value in skill `skill` (`SkillLine`: 164 blacksmithing, 165 leatherworking), without
    /// what auras and items add; 0 if it does not have the skill (or is not here).
    uint skillOf(EntityRef player, uint skill) { return host.hostSkillOf(player, skill); }

    /// Whether a player here knows `spell` (its spellbook: a profession's specialization, a recipe).
    bool knowsSpell(EntityRef player, uint spell) { return host.hostKnowsSpell(player, spell); }

    /// Where a player stands with `faction` (`Faction.dbc`); hated if it is not here.
    Standing standingOf(EntityRef player, uint faction) { return host.hostStandingOf(player, faction); }

    /// Whether a player wears an item that needs `spell` to be worn (`item_template.requiredspell`).
    bool wearsItemNeeding(EntityRef player, uint spell) { return host.hostWearsItemNeeding(player, spell); }

    /// Takes `copper` from a player's money; false (and nothing taken) if it has less, or is not here.
    bool takeMoney(EntityRef player, uint copper) { return host.hostTakeMoney(player, copper); }

    /// A player forgets `spell`, and the recipes taught by the items that need it (a specialization's).
    void unlearnSpell(EntityRef player, uint spell) { host.hostUnlearnSpell(player, spell); }

    /// Opens a window of its services for a player (its goods, its training), as its menu's option would.
    void openWindow(EntityRef player, NpcWindow window) { host.hostOpenWindow(player, window); }

    /// Its zone is under attack by `attacker` (a player, or a pet): the players of its side are told
    /// (`SMSG_ZONE_UNDER_ATTACK`, the defense channels).
    void zoneUnderAttack(EntityRef attacker) { host.hostZoneUnderAttack(attacker); }

    /// Walks its waypoint path (`creature_movement`, or its entry's `creature_movement_template`), as a
    /// creature spawned to do so does (`MoveWaypoint`); nothing if it has none. `pathId`: its entry's
    /// path of that id instead (`creature_movement_template.PathId`). `run`: it runs where its points do not
    /// say how to go (CMaNGOS's `SetWalk(false)` before `MoveWaypoint`).
    void walkPath(uint pathId = 0, bool run = false) { host.hostWalkPath(pathId, run); }
    /// ditto, path `pathId` of `waypoint_path`: one no creature's own (Maxx A. Million's).
    void walkTablePath(uint pathId, bool run = false) { host.hostWalkTablePath(pathId, run); }
    /// ditto, its entry's `script_waypoint` path `pathId` (CMaNGOS's `PATH_FROM_EXTERNAL`: the Shade's flights).
    void walkScriptPath(uint pathId, bool run = false) { host.hostWalkScriptPath(pathId, run); }
    /// It wanders within `radius` yards of where it stands (`MoveRandomAroundPoint`).
    void wander(float radius) { host.hostWander(radius); }
    /// `speaker` (it, or a creature here) yells `broadcast_text` row `text` to its whole zone (`CHAT_TYPE_ZONE_YELL`).
    ActionResult yellToZone(EntityRef speaker, uint text) { return host.hostYellToZone(speaker, text); }
    /// ditto, heading first for its point `from` (a caravan back on its round where its escort left it).
    void walkTablePathFrom(uint pathId, uint from, bool run = false) { host.hostWalkTablePathFrom(pathId, from, run); }
    @property uint areaId() { return host.hostAreaId(); } /// The area (`AreaTable.dbc`) it is in; 0 if unknown.

    /// As `walkPath`, for another creature (one it summoned: a gryphon on one of its entry's paths).
    ActionResult walkPathOf(EntityRef c, uint pathId = 0, bool run = false)
        { return host.hostWalkPathOf(c, pathId, run); }

    /// As `follow`, for another creature: it follows `leader` (its escort's researchers in a ring about it).
    ActionResult followOf(EntityRef c, EntityRef leader, float distance = 2.5f, float angle = 1.5708f)
        { return host.hostFollowOf(c, leader, distance, angle); }

    /// The living players within `range` yards, as many as `found` holds; how many were put there.
    size_t playersNearby(float range, EntityRef[] found) { return host.hostPlayersNearby(range, found); }

    /// ditto, its entry's path (not the spawn's own), heading first for its point `point` (`SetNextWaypoint`).
    ActionResult walkPathFrom(EntityRef creature, uint point, uint pathId = 0, bool run = false)
    {
        return host.hostWalkPathFrom(creature, point, pathId, run);
    }

    /// Another creature here stands where it is on its path, or walks on from there (`pauseWaypoints`).
    ActionResult pausePathOf(EntityRef creature, bool paused) { return host.hostPausePathOf(creature, paused); }

    /// It (or another creature here) not fighting goes back where it belongs, and moves as it did
    /// before (`EnterEvadeMode` out of a fight, `MoveTargetedHome`).
    ActionResult sendHome(EntityRef creature = EntityRef.init) { return host.hostSendHome(creature ? creature : host.hostSelf()); }
    /// Another creature (its `creature_ai_scripts`) hears AI event `type` from it, the invoker too (`SendAIEvent`).
    ActionResult aiEvent(EntityRef creature, uint type) { return host.hostSendAiEvent(creature, type); }
    /// Whether a game object here is in use (a goober or button used, its time not out: `GO_ACTIVATED`).
    bool objectActive(EntityRef object) { return host.hostObjectActive(object); }
    /// A game object here in use goes back as it was now (`ResetDoorOrButton`: an obelisk used).
    ActionResult resetObject(EntityRef object) { return host.hostResetObject(object); }
    /// A game object of `entry` placed at `at`, gone after `seconds` (`SummonGameObject`: a fire, a chest).
    void summonObject(uint entry, Location at, uint seconds) { host.hostPlaceObject(entry, at, seconds); }

    // The war effort (the server-wide state that opens Ahn'Qiraj, `dmangos.world.events.wareffort`):

    /**
     * What quest `quest` asked for (its first required item's count) was handed in, and counts for the war
     * effort as `resource` (`AQResources`' order: 0 Peacebloom .. 29 the Horde's Runecloth Bandages), while
     * the effort gathers. It counts once, server-wide, wherever the effort's state is kept.
     */
    void warEffortHandIn(uint quest, uint resource) { host.hostWarEffortHandIn(quest, resource); }

    /// A Colossus of Silithus fell (0 Ashi, 1 Regal, 2 Zora): the war effort remembers it, server-wide.
    void warEffortColossusFell(uint colossus) { host.hostWarEffortColossus(colossus); }
    /// 2.4.3: `count` turn-ins for the Sun's Reach reclamation's counter `counter` (`dmangos.world.events.sunsreach`:
    /// 0 Erratic Behavior .. 9 A Charitable Donation), counted once realm-wide while its phase or work is open.
    void sunsReachHandIn(uint counter, uint count) { host.hostSunsReachHandIn(counter, count); }
    /// `player` learns title `title` (a `CharTitles` row: 53, Champion of the Naaru), and is told.
    void learnTitle(EntityRef player, uint title) { host.hostLearnTitle(player, title); }
    /// Whether a game event of holiday `holiday` (`Holidays.dbc`: 324 Hallow's End, 372 Brewfest) is on now.
    bool holidayActive(uint holiday) { return host.hostGameEventActive(holiday, holiday: true); }
    /// Whether game event `id` (`game_event`: one of no holiday, the Spirit of Competition) is on now.
    bool gameEventActive(uint id) { return host.hostGameEventActive(id, holiday: false); }
    /// Its own sex, as its model has it: 0 male, 1 female, 2 none.
    @property ubyte gender() { return host.hostGender(); }
    /// Whispers `broadcast_text` row `text` to `player`, whatever the row's own chat type (a companion's words).
    ActionResult whisperText(uint text, EntityRef player) { return host.hostWhisper(text, player); }
    /// 3.3.5a: its death by `killer` is a kill in Wintergrasp's battle for those of `killer`'s side within 40 yards.
    void wintergraspKill(EntityRef killer) { host.hostWintergraspKill(killer); }
    /// The database's creature rules (`dmangos.scripting.rulebook`); null where there are none.
    @property RuleBook rules() { return host.hostRules(); }
    /// The creature it is friends with and fights beside, within `range`, with the least health: `percent` or less.
    EntityRef woundedFriend(float range, uint percent) { return host.hostWoundedFriend(range, percent); }
    /// The nearest it is hostile to and may attack within `range` (players only, or creatures too), fighting yet or not.
    EntityRef nearestEnemy(float range, bool playersOnly = false) { return host.hostNearestUnit(range, enemy: true, playersOnly: playersOnly); }
    /// The nearest friendly to it within `range` (players only, or creatures too), itself left out.
    EntityRef nearestFriend(float range, bool playersOnly = false) { return host.hostNearestUnit(range, enemy: false, playersOnly: playersOnly); }
    /// Not fighting: home as after a fight, heeding nothing on the way, and there `Reset` and the reached-home rules
    /// (TrinityCore's `EnterEvadeMode` out of a fight ends in `JustReachedHome`: Overlord Agmar after Roanauk's oath).
    void evadeHome() { host.hostEvadeHome(); }
    /// The NPC flags its template gives it.
    @property uint templateNpcFlags() { return host.hostTemplateNpcFlags(); }
    /// Those within `range` that would fight beside it join its fight.
    void callForHelp(float range) { host.hostCallForHelp(range); }
    /// It runs from its fight to fetch help; whether it could.
    bool flee() { return host.hostFlee(); }
    /// A creature here looks about it, as one just come does: it attacks a player near whom it would on sight.
    void noticePlayers(EntityRef creature) { host.hostNoticePlayers(creature); }
    /// 3.3.5a: a creature here is in `phases` from now on.
    void phasesOf(EntityRef creature, uint phases) { host.hostPhasesOf(creature, phases); }
    /// Whether its health comes back out of combat.
    void healthRegeneration(bool on) { host.hostHealthRegeneration(on); }
    /// Its corpse stays `seconds` rather than what its rank gives (at most nine tenths of its respawn time still).
    void corpseSeconds(uint seconds) { host.hostCorpseSeconds(seconds); }
    /// 3.3.5a: its boss frame, the `order`th, comes up beside the screen of those who see it, or goes.
    void bossFrame(bool shown, ubyte order = 0) { host.hostBossFrame(shown, order); }
}

// ---------------------------------------------------------------------------
// Game object scripts (`@gameObject`, bound by `gameobject_template.ScriptName`)
// ---------------------------------------------------------------------------

/// A player used it (`GOUse`). `GameObjectContext.consume` keeps the usual use from following.
struct ObjectUsed
{
    EntityRef player;
    uint castItem; /// item entry when the object was opened by an item's spell
    uint spell; /// a spell that activated this object by name, or zero for direct use
}

/// The core's side of a game object script's context.
interface GameObjectHost
{
    EntityRef hostSelf();
    void hostDoor(bool open);
    void hostSignalDungeon(uint id, int value);
    void hostLog(string text);

    QuestProgress hostQuestStatus(EntityRef player, uint quest);
    void hostQuestEvent(EntityRef player, uint quest);
    EntityRef hostObjectNearby(uint entry, float range);
    ActionResult hostObjectOpen(EntityRef object, bool open);
    ActionResult hostObjectFlags(EntityRef object, uint flags, bool set);
    EntityRef hostCreatureNearby(uint entry, float range);
    EntityRef hostSummon(uint entry, Location at, uint despawnMs, EntityRef attack);
    EntityRef hostSummonObject(uint entry, Location at, uint despawnSeconds);
    ActionResult hostSayAs(EntityRef speaker, uint text, EntityRef target);
    void hostKillCredit(EntityRef player, uint entry);
    Location hostObjectLocation();
    ActionResult hostObjectSignal(EntityRef to, uint id, int value);
    ActionResult hostObjectCast(EntityRef caster, uint spell, EntityRef target);
    ActionResult hostObjectCastAs(EntityRef caster, uint spell, EntityRef target, bool triggered);
    size_t hostObjectCreaturesNear(uint entry, float range, EntityRef[] found);

    int hostAskDungeon(uint id);
    void hostPulseTrap();

    void hostCustomAnim();
    void hostPlaySound(uint sound, bool music);
    ActionResult hostMoveCreature(EntityRef creature, Location at, uint point, bool run);
    ActionResult hostSendHome(EntityRef creature);
    bool hostHasItem(EntityRef player, uint item);
    bool hostHasAura(EntityRef who, uint spell);
    uint hostRandom(uint below);
    uint hostMinuteOfDay();
    uint hostAreaId();

    // The war effort:
    uint hostWarEffortPhase();
    void hostWarEffortGong(EntityRef player);
    ActionResult hostZoneNotice(uint text);
    void hostSendGossip(EntityRef player, uint textId, const(MenuOption)[] options);
    void hostUsedUp();
    void hostArtKit(uint kit);
    ActionResult hostObjectAttack(EntityRef creature, EntityRef victim);
    ActionResult hostObjectEmote(EntityRef creature, uint emote);
    bool hostGameEventActive(uint id, bool holiday);
    void hostAuraAround(uint spell);
    void hostPlayMusicBySide(uint alliance, uint horde);
    RuleBook hostObjectRules();
}


/**
 * A unit (a player) comes within reach of it, a trap, and sets it off (`pTrapSearching`): the trap's
 * spell follows unless `GameObjectContext.consume` keeps it from springing for this unit.
 */
struct TrapSprung
{
    EntityRef unit;
}

/// A player successfully disarmed a trap. The script can consume its usual removal.
struct TrapDisarmed
{
    EntityRef player;
}

/// Its loot is done with (a chest emptied or closed for good, `GO_JUST_DEACTIVATED`); `player` one who opened it.
struct Looted { EntityRef player; }

/// A game object script's handle on its object, for the length of one handler.
struct GameObjectContext
{
    private GameObjectHost host;
    private bool consumed_;

    @disable this(this);

    /// The core makes one around its object.
    this(GameObjectHost host) pure nothrow @nogc @safe
    {
        this.host = host;
    }

    /// The object itself.
    @property EntityRef self() { return host.hostSelf(); }

    /// Opens or closes it (a door, a goober), for good.
    void open(bool open) { host.hostDoor(open); }

    /// A `Signal` for its dungeon's script (nothing outside a dungeon).
    void signalDungeon(uint id, int value = 0) { host.hostSignalDungeon(id, value); }

    /// A line in the server's log, naming the object.
    void log(string text) { host.hostLog(text); }

    /// The script handled the use; the usual use does not follow.
    void consume() { consumed_ = true; }

    /// Whether a handler called `consume`.
    @property bool consumed() const { return consumed_; }


    /// Where `player` stands with `quest`.
    QuestProgress questStatus(EntityRef player, uint quest) { return host.hostQuestStatus(player, quest); }

    /// `AreaExploredOrEventHappens` for `player`.
    void questEvent(EntityRef player, uint quest) { host.hostQuestEvent(player, quest); }

    /// Another game object of `entry` within `range` yards of it; nothing if none.
    EntityRef objectNearby(uint entry, float range) { return host.hostObjectNearby(entry, range); }

    /// Opens or closes another game object here (itself too), for good.
    ActionResult open(EntityRef object, bool open) { return host.hostObjectOpen(object, open); }

    /// Sets (or clears) a game object's flags (`GameObjectFlags`: 0x1 in use, 0x2 locked, 0x4 needs a
    /// condition to be used, 0x10 not selectable).
    ActionResult objectFlags(EntityRef object, uint flags, bool set) { return host.hostObjectFlags(object, flags, set); }

    /// A living creature of `entry` within `range` yards of it; nothing if none.
    EntityRef creatureNearby(uint entry, float range) { return host.hostCreatureNearby(entry, range); }

    /// A creature of `entry` at `at` (zero: at the object), gone after `despawnMs` out of combat (0: when
    /// it dies), attacking `attack`.
    EntityRef summon(uint entry, Location at = Location.init, uint despawnMs = 0, EntityRef attack = EntityRef.init)
    {
        return host.hostSummon(entry, at, despawnMs, attack);
    }

    /// A temporary game object at `at`, removed after `despawnSeconds`.
    EntityRef summonObject(uint entry, Location at, uint despawnSeconds)
    {
        return host.hostSummonObject(entry, at, despawnSeconds);
    }

    /// A creature here says `broadcast_text` row `text`.
    ActionResult sayAs(EntityRef speaker, uint text, EntityRef target = EntityRef.init)
    {
        return host.hostSayAs(speaker, text, target);
    }

    /// `KilledMonsterCredit` of `entry` for `player`.
    void killCredit(EntityRef player, uint entry) { host.hostKillCredit(player, entry); }


    /// Where it is.
    @property Location location() { return host.hostObjectLocation(); }

    /// A `Signal` for a creature's script (on another node: sent there).
    ActionResult signal(EntityRef to, uint id, int value = 0) { return host.hostObjectSignal(to, id, value); }

    /// `caster` (the player using it, or a creature here) casts `spell` at `target`, triggered.
    ActionResult castSpell(EntityRef caster, uint spell, EntityRef target)
    {
        return host.hostObjectCast(caster, spell, target);
    }

    /// ditto, `triggered` or not: untriggered, as by the caster's own hand, with its time, its cost and its channel
    /// (a Manticron Cube's user, channelling Shadow Grasp).
    ActionResult castSpell(EntityRef caster, uint spell, EntityRef target, bool triggered)
    {
        return host.hostObjectCastAs(caster, spell, target, triggered);
    }

    /// The living creatures of `entry` within `range` yards of it, as many as `found` holds; how many were put there.
    size_t creaturesNearby(uint entry, float range, EntityRef[] found)
    {
        return host.hostObjectCreaturesNear(entry, range, found);
    }

    /// Its dungeon script's answer to question `id` (`Asked`), on a continent its world map script's; 0 unanswered.
    int askDungeon(uint id) { return host.hostAskDungeon(id); }

    /// Apply this trap's area aura to eligible players within the spell's radius.
    void pulseTrap() { host.hostPulseTrap(); }


    /// Plays its custom animation for those who see it (a lightning bolt's flash).
    void customAnim() { host.hostCustomAnim(); }

    /// Plays sound `sound` (`SoundEntries.dbc`) from it for the players who see it; `music`: as music
    /// (`SMSG_PLAY_MUSIC`), which the client fades with its music volume.
    void playSound(uint sound, bool music = false) { host.hostPlaySound(sound, music); }

    /// A creature here runs (walks) to `at`; one fighting is not distracted (`notAllowed`).
    ActionResult moveCreature(EntityRef creature, Location at, uint point = 0, bool run = true)
    {
        return host.hostMoveCreature(creature, at, point, run);
    }

    /// A creature here not fighting goes back where it belongs (`EnterEvadeMode`).
    ActionResult sendHome(EntityRef creature) { return host.hostSendHome(creature); }

    /// Whether a player here carries `item` (its bank not counted).
    bool hasItem(EntityRef player, uint item) { return host.hostHasItem(player, item); }

    /// Whether a unit here has `spell`'s aura (a Manticron Cube's user, Mind Exhaustion).
    bool hasAura(EntityRef who, uint spell) { return host.hostHasAura(who, spell); }

    /// A random number below `below`.
    uint random(uint below) { return host.hostRandom(below); }

    /// The server's local time of day, in minutes since midnight (the bells toll the hours).
    @property uint minuteOfDay() { return host.hostMinuteOfDay(); }

    /// The area (`AreaTable.dbc`) it stands in, as the map's terrain has it; 0 if unknown.
    @property uint areaId() { return host.hostAreaId(); }

    // The war effort (`dmangos.world.events.wareffort`):

    /**
     * The war effort's phase as this server last heard it: 0 not begun, 1 gathering, 2 carrying the
     * supplies, 3 the gong's time, 4 the ten-hour war, 5 done.
     */
    @property uint warEffortPhase() { return host.hostWarEffortPhase(); }

    /// `player` rang the Scarab Gong: the ten-hour war begins, if it is the gong's time (once, server-wide).
    void warEffortGong(EntityRef player) { host.hostWarEffortGong(player); }

    /// `broadcast_text` row `text` as a notice (`CHAT_MSG_BG_SYSTEM_NEUTRAL`) to the players in its zone.
    ActionResult zoneNotice(uint text) { return host.hostZoneNotice(text); }

    /// A menu of its own to `player` under `npc_text` `textId` (`ObjectUsed`, consumed); a choice is `GossipSelect`.
    void sendGossip(EntityRef player, uint textId, const ref GossipMenu menu) { host.hostSendGossip(player, textId, menu.options); }
    /// It goes now, back after its spawn's respawn time (a used-up egg: `SetForcedDespawn`).
    void usedUp() { host.hostUsedUp(); }
    /// Its look (`GameObjectArtKit.dbc`: a Midsummer bonfire lit, 121, or stamped out), for those who see it.
    void artKit(uint kit) { host.hostArtKit(kit); }
    /// A creature here not fighting attacks `victim`; plays emote `emote`.
    ActionResult attack(EntityRef creature, EntityRef victim) { return host.hostObjectAttack(creature, victim); }
    ActionResult emote(EntityRef creature, uint emote) { return host.hostObjectEmote(creature, emote); } /// ditto
    /// Whether a game event of holiday `holiday` (`Holidays.dbc`: 341 the Fire Festival) is on now.
    bool holidayActive(uint holiday) { return host.hostGameEventActive(holiday, holiday: true); }
    /// `spell`'s aura from it on the players within the spell's radius of it, as its trap's (an Air Bubbles fissure).
    void auraAround(uint spell) { host.hostAuraAround(spell); }
    /// Plays music `alliance` to the Alliance's players who see it, and `horde` to the Horde's.
    void playMusicBySide(uint alliance, uint horde) { host.hostPlayMusicBySide(alliance, horde); }
    /// The database's rules (`dmangos.scripting.rulebook`); null where there are none.
    @property RuleBook rules() { return host.hostObjectRules(); }
}

public import dmangos.scripting.instancecontext;

unittest
{
    const creature = EntityRef(0xF130_0002_8600_0123); // entry 646 (0x286), spawn 0x123
    assert(creature.isCreature && !creature.isPlayer && creature.entry == 646);
    assert(EntityRef(7).isPlayer && EntityRef(7).entry == 0 && !EntityRef.init);
    assert(Damaged(EntityRef.init, 10, 70, 60).crossed(66) && !Damaged(EntityRef.init, 10, 66, 60).crossed(66));
}

// ---------------------------------------------------------------------------
// Spell rules: what the server must know of a spell that its data does not say
// ---------------------------------------------------------------------------

/**
 * A rule the server keeps for one spell, declared by the script module that owns the spell: a module-level
 * `immutable SpellRule[] spellRules`, found at compile time with the module's scripts and asked for with
 * `ScriptRuntime.rule`. The server's own code names no boss's spell: it asks what the spell's rule says.
 */
struct SpellRule
{
    uint spell;

    /**
     * A player's aura of it is part of its raid's crash checkpoint (docs/CLUSTER.md): saved as it lands and changes,
     * and given back when the raid is restored (Sapphiron's Life Drain, a Horseman's mark, Chromaggus' afflictions).
     */
    bool keptThroughCrash;

    /// Such an aura waits with its fight: a crash's outage, which the fight's timers do not count, is not taken
    /// from its time either (Sapphiron's Icebolt, Kel'Thuzad's Frost Blast).
    bool pausesWithFight;

    /// Each of its ticks is saved with the checkpoint, so that a crash between two keeps the damage done and the
    /// ticks left (Frost Blast: a few seconds of heavy damage).
    bool savedEachTick;

    /// Its area effect, cast for a player by a script with amounts of its own, is at the player's friends around
    /// it and not the player (Kel'Thuzad's Detonate Mana: the mana lost burns the others near).
    bool harmsFriendsAround;

    /// A creature's area of it reaches only those its centre sees (line of sight, and stealth the caster detects);
    /// at a database target its centre is the spell's `spell_target_position` (Sapphiron's Frost Breath).
    bool areaSeenFromCenter;

    /// A self-inflicted power burn whose base points are damage and whose multiplier is power lost per damage.
    bool burnsOwnPowerPerDamage;

    /// A creature's area of it reaches one of those in it, at random (Kurinnaxx's Sand Trap: one player).
    bool areaOneAtRandom;

    /// Its effect at a game object the spell names (`spell_script_target`) uses that object as its caster would,
    /// the object's scripts to decide what it does (Razorgore's Destroy Egg: an egg he breaks).
    bool usesNamedObject;

    /// A summon in this spell starts at the same named game object that its other effect activates.
    bool summonAtNamedObject;

    /// The offset in world coordinates of the game object this spell summons.
    float[3] wildObjectOffset = [0, 0, 0];

    /// Each effect's chance in percent, rolled once when the cast picks its targets.
    ubyte[3] effectChances = [100, 100, 100];

    /// Each effect's reach in yards for the game objects the spell names (`spell_script_target`), where its data's
    /// does not serve (0: the data's): the Beacon Torch's tower marks within ten yards (CMaNGOS's `OnRadiusCalculate`).
    float[3] effectRadius = [0, 0, 0];

    /// The caster aura effect that pulses a creature's channel at a hostile target.
    byte channelPulseEffect = -1;

    /// Face the channel target at the start and an active taunter on each pulse.
    bool facesTaunter;

    /// A spell whose stack count depends on distance sets it again on every application.
    uint function(float yards) auraStacksAtDistance;

    /// An NPC's single-target charm gives it control of a player, as an area charm does.
    bool npcCharmControlsPlayer;

    /// A creature's periodic trigger aura of it, on itself or another creature, casts its trigger spell each tick.
    /// False where the creature's script casts that spell at its own times (Muru's Darkness), so that it does not come
    /// twice; a spell's script that does a tick itself says so with `SpellContext.consume`.
    bool pulsesOnCreature = true;

    /// A creature's weapon effect also runs its damage script with the number of selected targets.
    bool adjustsWeaponDamage;

    /// A player casts the summon while the creature keeps its own faction and behavior.
    bool summonsWildCreature;

    /// The aura spends one point of mana per damage absorbed, until mana runs out.
    bool absorbsDamageWithMana;

    /// A player-driven vehicle pays this spell's energy cost from its own power.
    bool paysVehicleEnergy;

    /// Amount added to each vehicle finisher effect for each point after the first.
    int[3] vehicleComboBonusBeyondFirst;

    /// An opening spell requires the object to be selectable when it resolves.
    bool requiresUsableObject;

    /// Effects whose explicit unit target was selected by a script, even when the data describes an area.
    ubyte explicitTargetEffects;

    /// Also raise AuraEnded when the spell's bearer is a creature that dies.
    bool notifiesOnCreatureDeath;

    /// A dummy aura on a player sees the damage or healing that player produces.
    bool observesCombatOutput;
}

/**
 * A rule the server keeps for one quest, declared by the script module that owns the quest: a module-level
 * `immutable QuestRule[] questRules`, found with the module's scripts and listed by `ScriptRuntime.questRules`.
 */
struct QuestRule
{
    uint quest;

    /**
     * While the quest is under way, another player's direct help to its player (a heal, a helpful aura) is told
     * to the creature of entry `aidWatcher` near the player, as `Signal` `aidSignal` from the player: the quest's
     * own script decides what follows (Eris Havenfire fails "The Balance of Light and Shadow").
     */
    uint aidWatcher;
    uint aidSignal; /// ditto
}

// ---------------------------------------------------------------------------
// Spell scripts (`@spell`, bound by `spell_scripts.ScriptName`), one per spell
// ---------------------------------------------------------------------------

// Their events: `dmangos.scripting.spellevents`.
public import dmangos.scripting.spellevents;

/// The core's side of a spell script's context (the caster's session, or creature, implements it).
interface SpellHost
{
    uint hostSpellId();
    ActionResult hostCastFrom(EntityRef caster, uint spell, EntityRef target, bool triggered);
    ActionResult hostDamage(EntityRef target, uint amount);
    ActionResult hostEnergize(EntityRef target, ubyte power, int amount);
    uint hostHealth(EntityRef who);
    uint hostMaxHealth(EntityRef who);
    uint hostBaseHealth(EntityRef who);
    bool hostPlayerControlled(EntityRef who);
    void hostQuestEvent(EntityRef player, uint quest);
    void hostKillCredit(EntityRef player, uint entry);
    EntityRef hostSummonAt(uint entry, Location at, uint despawnMs, EntityRef attack);
    Location hostLocationOf(EntityRef who);
    ActionResult hostPlaceTrap(uint entry, Location at, uint seconds, uint fuseMs);
    ActionResult hostSignalCreature(EntityRef to, uint id, int value);
    void hostLog(string text);
    ActionResult hostModifyThreat(EntityRef creature, EntityRef target, int percent);

    // Spell scripts of items, quests and the world:
    uint hostRandom(uint below);
    ActionResult hostAddThreat(EntityRef creature, EntityRef target, float amount);
    ActionResult hostSay(EntityRef speaker, int textEntry, EntityRef target);
    ActionResult hostPlayVisual(EntityRef who, uint kit);
    ActionResult hostPlayEmote(EntityRef who, uint emote);
    size_t hostEnemiesNear(EntityRef of, float range, EntityRef[] into);
    size_t hostPlayersAround(EntityRef of, float range, EntityRef[] into);
    EntityRef hostCreatureNearby(EntityRef of, uint entry, float range);
    EntityRef hostVehicleOf(EntityRef rider);
    EntityRef hostPassengerIn(EntityRef vehicle, ubyte seat);
    ActionResult hostLeapFromVehicle(EntityRef player, Location at, float speed);
    ActionResult hostSeatCreature(EntityRef rider, EntityRef vehicle, int seat);
    ActionResult hostLeaveVehicle(EntityRef rider);
    ActionResult hostAttack(EntityRef creature, EntityRef victim);
    bool hostInCombat(EntityRef who);
    ActionResult hostUnitFlags(EntityRef creature, uint flags, bool set);
    ActionResult hostRooted(EntityRef creature, bool on);
    ActionResult hostArmed(EntityRef creature, bool armed);
    ActionResult hostRemoveAura(EntityRef who, uint spell);
    int hostPower(EntityRef who, ubyte power);
    uint hostNativeDisplay(EntityRef who);
    ActionResult hostTransformModel(EntityRef who, uint model);
    ActionResult hostSayBroadcast(EntityRef speaker, uint text, EntityRef target);
    bool hostHasAura(EntityRef who, uint spell);
    ubyte hostRaceOf(EntityRef who);
    ubyte hostGenderOf(EntityRef who);
    ActionResult hostPlaySound(EntityRef player, uint sound);
    ActionResult hostDespawn(EntityRef creature, uint delayMs);
    // Class spells:
    ActionResult hostCastCustom(EntityRef caster, uint spell, EntityRef target, int[3] values, ubyte which);
    ActionResult hostSetPower(EntityRef who, ubyte power, int value);
    float hostDamageMultiplier(ubyte effect);
    uint hostResetCooldowns(EntityRef who, uint family, uint schoolMask, uint except);
    uint hostResetCooldownsOf(EntityRef who, uint family, ulong familyMask, uint except);
    int hostEffectValue(ubyte effect);
    int hostAffectingAuraTotal(EntityRef who, ubyte auraType);
    int hostSpellPower(EntityRef who);
    ActionResult hostCastHighestRank(EntityRef who, uint firstRank, bool resetCooldown);
    ActionResult hostSetHealth(EntityRef who, uint health);
    ActionResult hostSetAuraValue(EntityRef who, uint spell, int value);
    int hostAuraValue(EntityRef who, uint spell);
    EntityRef hostVictimOf(EntityRef creature);
    ActionResult hostKnockBack(EntityRef who, float angle, float speed, float vertical);
    ActionResult hostTurn(EntityRef who, float by);
    ActionResult hostCastAt(EntityRef caster, uint spell, Location at);
    ActionResult hostWhisperFrom(EntityRef speaker, uint text, EntityRef player);
    ActionResult hostForceReaction(EntityRef player, uint faction, ubyte rank, bool on);
    ActionResult hostSetFactionOf(EntityRef creature, uint faction);
    size_t hostCreaturesNearby(EntityRef of, uint entry, float range, EntityRef[] into);
    uint hostAuraCount(EntityRef who, uint spell);
    ActionResult hostInterruptOf(EntityRef who);
    ActionResult hostSetMaxHealth(EntityRef creature, uint health);
    int hostMaxPower(EntityRef who, ubyte power);
    uint hostRaidShipEntry(EntityRef player);
    bool hostChangeEntryOf(EntityRef creature, uint entry);
    ActionResult hostAiEventOf(EntityRef creature, uint type, EntityRef invoker);
    ActionResult hostStandStateOf(EntityRef creature, StandState state);
    ubyte hostClassOfUnit(EntityRef who);
    uint[2] hostZoneAndAreaOf(EntityRef who);
    ActionResult hostFixateOn(EntityRef creature, EntityRef who);
    ActionResult hostSignalDungeonFrom(EntityRef from, uint id, int value);
    EntityRef hostOwnerOf(EntityRef creature);
    ActionResult hostPossessSpellSet(EntityRef creature, uint set);
    uint hostItemCount(EntityRef player, uint item);
    bool hostFrozen(EntityRef who);
    EntityRef hostTotemOf(EntityRef player, ubyte slot);
    EntityRef hostSightOf(EntityRef player);
    ActionResult hostSeeFrom(EntityRef player, EntityRef eye);
    ActionResult hostSetAuraStacks(EntityRef who, uint spell, uint stacks);
    ActionResult hostSetAuraAmount(EntityRef who, uint spell, ubyte effect, int amount);
    ActionResult hostExtendAura(EntityRef who, uint spell, int ms);
    QuestProgress hostQuestOf(EntityRef player, uint quest);
    float hostDismount(EntityRef player);
    bool hostMounted(EntityRef player);
    bool hostFliesMounted(EntityRef player);
    ActionResult hostInebriate(EntityRef player, int points);
    ActionResult hostSetDisplay(EntityRef who, uint model);
    ActionResult hostRelayOn(EntityRef creature, int id, EntityRef target);
    EntityRef hostCharmOf(EntityRef player);
    uint hostLevelOfUnit(EntityRef who);
    ActionResult hostSetLevelOf(EntityRef creature, uint level);
    ActionResult hostFollowsOwner(EntityRef creature, bool on);
    uint hostEquippedItem(EntityRef player, ubyte slot);
    ActionResult hostWield(EntityRef creature, ubyte hand, uint item);
    ActionResult hostSetAuraLocation(EntityRef who, uint spell, Location at);
    bool hostAuraLocation(EntityRef who, uint spell, out Location at);
    uint hostAuraStacks(EntityRef who, uint spell);
    ActionResult hostSendHomeOf(EntityRef creature);
    ActionResult hostMarkUsed(EntityRef creature, uint spell);
    bool hostUsedBy(EntityRef creature, uint spell);
    ActionResult hostUnitFlags2Of(EntityRef who, uint flags, bool set);
    ActionResult hostAuraStateOf(EntityRef who, ubyte state, bool on);
    ActionResult hostWatchUnseen(EntityRef creature, bool on);
    size_t hostThreatListOf(EntityRef creature, EntityRef[] into);
    bool hostHeroicMap();
    int hostStat(EntityRef player, Stat stat);
    ubyte hostReputationRank(EntityRef player, uint faction);
    ActionResult hostRaiseReputation(EntityRef player, uint faction, int standing);
    uint hostRandomRoll(EntityRef player, uint low, uint high);
    uint hostGiveItem(EntityRef player, uint item, uint count);
    uint hostTakeItem(EntityRef player, uint item, uint count);
    int hostAuraAmount(EntityRef who, uint spell, ubyte effect);
    ActionResult hostHarvest(EntityRef player, EntityRef creature);
    bool hostDiscovers(EntityRef player, bool learn);
    int hostCostOf(EntityRef player, uint spell);
    int hostPeriodicLeft(EntityRef who, uint spell, EntityRef by);
    ActionResult hostStrengthenTicks(EntityRef who, EntityRef by, uint family, ulong familyMask, int percent);
    ActionResult hostShortenCooldown(EntityRef player, uint spell, uint ms);
    uint hostBlockValue(EntityRef player);
    uint hostBaseMana(EntityRef player);
    void hostReplenish(EntityRef player);
}

/// `Stats`, as scripts use them.
enum Stat : ubyte
{
    strength = 0,
    agility = 1,
    stamina = 2,
    intellect = 3,
    spirit = 4,
}

/// `Powers`, as scripts use them.
enum Power : ubyte
{
    mana = 0,
    rage = 1,
    focus = 2,
    energy = 3,
}

/// A cast a proc asked for (`SpellContext.castProc`): its first effect's amount its own or, if `given`, `amount`.
struct ProcSpell
{
    uint spell;
    EntityRef target;
    int amount;
    bool given;
}

/// A spell script's handle on the cast, for the length of one handler.
struct SpellContext
{
    private SpellHost host;
    private bool consumed_;
    private bool amountSet;
    private int amount_;
    private bool refused_;
    private CastRefusal refusal_;
    private bool excluded_;
    private uint keepAtMost_;
    private bool destinationMoved_;
    private Location destination_;
    private ProcSpell[] procCasts_;

    @disable this(this);

    /// The core makes one around a cast.
    this(SpellHost host) pure nothrow @nogc @safe
    {
        this.host = host;
    }

    /// The spell.
    @property uint spellId() { return host.hostSpellId(); }

    /// `caster` (the spell's caster, or a creature it controls here) casts `spell` at `target`.
    ActionResult castSpell(EntityRef caster, uint spell, EntityRef target, bool triggered = true)
    {
        return host.hostCastFrom(caster, spell, target, triggered);
    }

    /// Damage to `target` (`DealDamage`), shown as the spell's.
    ActionResult damage(EntityRef target, uint amount) { return host.hostDamage(target, amount); }

    /// Power for `target`, shown as the spell's (negative: taken).
    ActionResult energize(EntityRef target, Power power, int amount) { return host.hostEnergize(target, power, amount); }

    /// A unit's health; 0 if it is not here.
    uint health(EntityRef who) { return host.hostHealth(who); }
    uint maxHealth(EntityRef who) { return host.hostMaxHealth(who); }

    /// The health `who` has by its class and level alone, without stamina and gear; 0 if it is not here.
    uint baseHealth(EntityRef who) { return host.hostBaseHealth(who); }
    bool playerControlled(EntityRef who) { return host.hostPlayerControlled(who); }

    /// `AreaExploredOrEventHappens` for `player`.
    void questEvent(EntityRef player, uint quest) { host.hostQuestEvent(player, quest); }

    /// `KilledMonsterCredit` of `entry` for `player`.
    void killCredit(EntityRef player, uint entry) { host.hostKillCredit(player, entry); }

    /// Where `who` is; nothing (all zeros) if it is not here.
    Location location(EntityRef who) { return host.hostLocationOf(who); }

    /// A trap (game object `entry`) at `at` for `seconds`, set to spring by itself after `fuseMs` (0: when stepped on).
    ActionResult placeTrap(uint entry, Location at, uint seconds, uint fuseMs = 0)
    {
        return host.hostPlaceTrap(entry, at, seconds, fuseMs);
    }

    /// A creature of `entry` at `at` (zero: near the caster), gone after `despawnMs` (0: when it dies).
    EntityRef summon(uint entry, Location at = Location.init, uint despawnMs = 0, EntityRef attack = EntityRef.init)
    {
        return host.hostSummonAt(entry, at, despawnMs, attack);
    }

    /// A `Signal` for a creature's script (on another node: sent there).
    ActionResult signal(EntityRef to, uint id, int value = 0) { return host.hostSignalCreature(to, id, value); }

    /// A line in the server's log.
    void log(string text) { host.hostLog(text); }

    /// `ModifyThreatPercent`: `target`'s threat on `creature` changes by `percent` (-100: none left); no `target`:
    /// everyone's (`modifyAllThreatPercent`: Blink's).
    ActionResult modifyThreat(EntityRef creature, EntityRef target, int percent)
    {
        return host.hostModifyThreat(creature, target, percent);
    }

    // Spell scripts of items, quests and the world:

    /// A number below `below` (0 if it is 0), from the map's dice.
    uint random(uint below) { return host.hostRandom(below); }

    /// `AddThreat`: `target` is on `creature`'s threat list, by `amount` more (0: just on it).
    ActionResult addThreat(EntityRef creature, EntityRef target, float amount = 0)
    {
        return host.hostAddThreat(creature, target, amount);
    }

    /// A creature, or the player of the script, says the `script_texts` row `entry` (negative; positive: the
    /// `broadcast_text`), with a creature's sound and emote, at `target`.
    ActionResult say(EntityRef speaker, int entry, EntityRef target = EntityRef.init)
    {
        return host.hostSay(speaker, entry, target);
    }

    /// `SMSG_PLAY_SPELL_VISUAL`: visual kit `kit` (`SpellVisualKit.dbc`) on a unit, for all who see it.
    ActionResult playVisual(EntityRef who, uint kit) { return host.hostPlayVisual(who, kit); }

    /// Emote `emote` (`Emotes.dbc`) on a unit, a player too, for all who see it.
    ActionResult playEmote(EntityRef who, uint emote) { return host.hostPlayEmote(who, emote); }

    /// The living creatures within `range` yards of `of` that are its enemies (critters not), as many as
    /// `into` holds.
    size_t enemiesNear(EntityRef of, float range, EntityRef[] into) { return host.hostEnemiesNear(of, range, into); }

    /// The living players within `range` yards of `of`, as many as `into` holds (Gurtogg Bloodboil's Bloodboil on
    /// the farthest five).
    size_t playersNear(EntityRef of, float range, EntityRef[] into) { return host.hostPlayersAround(of, range, into); }

    /// The nearest living creature of `entry` within `range` yards of creature `of` (a whistle's target, and the
    /// boar that hears it); none if there is none, or `of` is not a creature here.
    EntityRef creatureNearby(EntityRef of, uint entry, float range) { return host.hostCreatureNearby(of, entry, range); }

    /// The vehicle a rider occupies, or nothing if not aboard.
    EntityRef vehicleOf(EntityRef rider) { return host.hostVehicleOf(rider); }
    /// The rider in this numbered seat, or nothing if it is empty.
    EntityRef passengerIn(EntityRef vehicle, ubyte seat) { return host.hostPassengerIn(vehicle, seat); }
    /// Creature `rider` takes seat `seat` of `vehicle` (negative: any free one) and rides along (a giant's catch).
    ActionResult boardVehicle(EntityRef rider, EntityRef vehicle, int seat = -1)
    {
        return host.hostSeatCreature(rider, vehicle, seat);
    }
    /// `rider` (a player or a creature) gets out of the vehicle it rides; a creature falls to the ground from a flying
    /// one.
    ActionResult leaveVehicle(EntityRef rider) { return host.hostLeaveVehicle(rider); }
    /// Throws `player` (or a creature) off their current vehicle toward a point on the same map, at `speed` yards a
    /// second along the ground.
    ActionResult leapFromVehicle(EntityRef player, Location at, float speed)
    {
        return host.hostLeapFromVehicle(player, at, speed);
    }

    /// A creature attacks `victim` (`AttackStart`).
    ActionResult attack(EntityRef creature, EntityRef victim) { return host.hostAttack(creature, victim); }

    /// Whether a unit is fighting.
    bool inCombat(EntityRef who) { return host.hostInCombat(who); }

    /// Sets (or clears) a creature's `UnitFlag`s.
    ActionResult unitFlags(EntityRef creature, uint flags, bool set = true)
    {
        return host.hostUnitFlags(creature, flags, set);
    }

    /// A creature is held where it stands (`UNIT_STAT_ROOT`), or let go.
    ActionResult rooted(EntityRef creature, bool on) { return host.hostRooted(creature, on); }

    /// A creature's hands are empty (`LoadEquipment(0)`), or hold its own equipment again.
    ActionResult armed(EntityRef creature, bool armed) { return host.hostArmed(creature, armed); }

    /// A unit's aura of `spell` goes.
    ActionResult removeAura(EntityRef who, uint spell) { return host.hostRemoveAura(who, spell); }

    /// A unit's power of a kind; -1 if it has none of it (a warrior's mana) or is not here.
    int power(EntityRef who, Power kind) { return host.hostPower(who, kind); }
    /// A unit's most power of a kind; -1 if it has none of it or is not here (Mark of Kazzak's share).
    int maxPower(EntityRef who, Power kind) { return host.hostMaxPower(who, kind); }

    /// The entry of the raid ship a player is aboard, or zero when ashore.
    uint raidShipEntry(EntityRef player) { return host.hostRaidShipEntry(player); }

    /// A unit's own model (`UNIT_FIELD_NATIVEDISPLAYID`); 0 if it is not here.
    uint nativeDisplay(EntityRef who) { return host.hostNativeDisplay(who); }

    /// For the spell's transform aura on `who` (one of no creature's): it shows `model` (the Orb of Deception's).
    ActionResult transformModel(EntityRef who, uint model) { return host.hostTransformModel(who, model); }

    /// A creature says `broadcast_text` `text` (its sound and emote too), at `target`.
    ActionResult sayBroadcast(EntityRef speaker, uint text, EntityRef target = EntityRef.init)
    {
        return host.hostSayBroadcast(speaker, text, target);
    }

    /// Whether a unit here has `spell`'s aura.
    bool hasAura(EntityRef who, uint spell) { return host.hostHasAura(who, spell); }

    /// How many auras of `spell` `who` has, one from each caster (Magtheridon caged by five Shadow Grasps).
    uint auraCount(EntityRef who, uint spell) { return host.hostAuraCount(who, spell); }

    /// `who`'s cast or channel stops (a cube's trigger, its player's grasp gone).
    ActionResult interrupt(EntityRef who) { return host.hostInterruptOf(who); }

    /// A player's race (`Races`: 1 human ... 8 troll); 0 for anything else.
    ubyte raceOf(EntityRef who) { return host.hostRaceOf(who); }

    /// A player's sex: 0 male, 1 female (`Gender`); 2 for anything else.
    ubyte genderOf(EntityRef who) { return host.hostGenderOf(who); }

    /// `SMSG_PLAY_SOUND` for a player alone (`PlayDirectSound` to it).
    ActionResult playSound(EntityRef player, uint sound) { return host.hostPlaySound(player, sound); }

    /// A creature goes after `delayMs` (`ForcedDespawn`).
    ActionResult despawn(EntityRef creature, uint delayMs = 0) { return host.hostDespawn(creature, delayMs); }
    /// A creature becomes one of `entry` (`UpdateEntry`: a Helboar given the antidote, an owlkin, a murloc); whether it did.
    bool changeEntry(EntityRef creature, uint entry) { return host.hostChangeEntryOf(creature, entry); }
    /// A creature (its `creature_ai_scripts`, and its script's `AiEvent`) hears AI event `type`, by `invoker`.
    ActionResult aiEvent(EntityRef creature, uint type, EntityRef invoker = EntityRef.init)
    {
        return host.hostAiEventOf(creature, type, invoker);
    }
    /// A `Signal` from a local player or creature for the script of its dungeon or continent.
    ActionResult signalDungeon(EntityRef from, uint id, int value = 0) { return host.hostSignalDungeonFrom(from, id, value); }
    /// Who owns or controls a creature (the player possessing a demon); nothing if none or not here.
    EntityRef ownerOf(EntityRef creature) { return host.hostOwnerOf(creature); }
    /// A creature a player possesses takes its control spells' set `set` (`creature_def_spells`) as its bar.
    ActionResult possessSpellSet(EntityRef creature, uint set) { return host.hostPossessSpellSet(creature, set); }
    /// How many of `item` player `player` carries.
    uint itemCount(EntityRef player, uint item) { return host.hostItemCount(player, item); }
    /// Gives a player `count` of `item`, as its bags have room: how many it got (the fish in Anuniaq's Net).
    uint giveItem(EntityRef player, uint item, uint count = 1) { return host.hostGiveItem(player, item, count); }
    /// Takes up to `count` of an item from a player's bags; how many it had (a bomb gone off in its pack).
    uint takeItem(EntityRef player, uint item, uint count = 1) { return host.hostTakeItem(player, item, count); }
    /// Whether a unit is frozen: rooted or stunned by frost (`isFrozen`: the Shivan's Iceblast).
    bool frozen(EntityRef who) { return host.hostFrozen(who); }
    /// A player's totem in `slot` (0 fire, 1 earth, 2 water, 3 air); nothing if none.
    EntityRef totemOf(EntityRef player, ubyte slot) { return host.hostTotemOf(player, slot); }
    /// Whence a player sees (`PLAYER_FARSIGHT`); nothing: from itself.
    EntityRef sightOf(EntityRef player) { return host.hostSightOf(player); }
    /// A player sees from `eye` (a unit or object near), or (nothing) from itself again; `notAllowed` while a channel
    /// of its holds its sight (Far Sight, Eyes of the Beast).
    ActionResult seeFrom(EntityRef player, EntityRef eye = EntityRef.init) { return host.hostSeeFrom(player, eye); }
    /// `who`'s aura of `spell` takes `stacks` (at most the spell's most); none: it goes.
    ActionResult setAuraStacks(EntityRef who, uint spell, uint stacks)
    {
        return host.hostSetAuraStacks(who, spell, stacks);
    }
    /// `who`'s aura of `spell` lasts `ms` longer (its whole time too, if it passes it: a relay race's ram).
    ActionResult extendAura(EntityRef who, uint spell, int ms) { return host.hostExtendAura(who, spell, ms); }
    /// Where `player` stands with `quest` (`IsCurrentQuest`'s: `incomplete` is under way).
    QuestProgress questStatus(EntityRef player, uint quest) { return host.hostQuestOf(player, quest); }
    /// A player leaves its mount (each mounting aura goes): its run speed on it over its base (2: twice as fast); 0 if
    /// it rode nothing.
    float dismount(EntityRef player) { return host.hostDismount(player); }

    /// Whether a player rides a mount.
    bool mounted(EntityRef player) { return host.hostMounted(player); }

    /// Whether a player rides a mount that flies (its aura of mounted flight speed, 207).
    bool fliesMounted(EntityRef player) { return host.hostFliesMounted(player); }
    /// A player more drunk by `points` (`SPELL_EFFECT_INEBRIATE`'s), less if negative, never below sober.
    ActionResult inebriate(EntityRef player, int points) { return host.hostInebriate(player, points); }
    /// A unit shows model `model` (`SetDisplayId`); 0: its own again.
    ActionResult setDisplay(EntityRef who, uint model) { return host.hostSetDisplay(who, model); }
    /// `dbscripts_on_relay` script `id` starts on a creature here, with `target` (the Stormcrow's flight's whispers).
    ActionResult relay(EntityRef creature, int id, EntityRef target) { return host.hostRelayOn(creature, id, target); }
    /// The creature a player possesses or charms (a coaxed marmot); nothing if none or not here.
    EntityRef charmOf(EntityRef player) { return host.hostCharmOf(player); }
    /// A unit's level; 0 if it is not here.
    uint levelOf(EntityRef who) { return host.hostLevelOfUnit(who); }
    /// A creature's level becomes `level` (a Compact Harvest Reaper of its maker's).
    ActionResult setLevel(EntityRef creature, uint level) { return host.hostSetLevelOf(creature, level); }
    /// A summoned creature follows its summoner, or stays where it came (`SetFollowMovement`: a land mine).
    ActionResult followsOwner(EntityRef creature, bool on) { return host.hostFollowsOwner(creature, on); }
    /// The item a player wears in equipment slot `slot` (`EquipmentSlots`: 15 main hand, 16 off hand or shield); 0 if none.
    uint equippedItem(EntityRef player, ubyte slot) { return host.hostEquippedItem(player, slot); }
    /// A creature shows `item` (0: nothing) in `hand` (0 main, 1 off, 2 ranged), until it resets.
    ActionResult wield(EntityRef creature, ubyte hand, uint item) { return host.hostWield(creature, hand, item); }
    /// The aura of `spell` on `who` keeps place `at` for the spell's script, read back by `auraLocation` (not saved).
    ActionResult setAuraLocation(EntityRef who, uint spell, Location at) { return host.hostSetAuraLocation(who, spell, at); }
    /// ditto; false if it keeps none, or is not there.
    bool auraLocation(EntityRef who, uint spell, out Location at) { return host.hostAuraLocation(who, spell, at); }
    /// How many stacks of `spell`'s aura `who` has (the most of any caster's); 0 if none.
    uint auraStacks(EntityRef who, uint spell) { return host.hostAuraStacks(who, spell); }
    /// A creature goes back to where it belongs (`MoveTargetedHome`: a convert whose fear ended out of a fight).
    ActionResult sendHome(EntityRef creature) { return host.hostSendHomeOf(creature); }
    /// A creature (a corpse too) is marked used by `spell` (Use Corpse), for as long as it is there: `usedBy`.
    ActionResult markUsed(EntityRef creature, uint spell) { return host.hostMarkUsed(creature, spell); }
    /// ditto: whether it is (a corpse raised once).
    bool usedBy(EntityRef creature, uint spell) { return host.hostUsedBy(creature, spell); }
    /// Sets (or clears) a unit's `UNIT_FIELD_FLAGS_2` flags (2.4.3 and later: 1 the client's fade-in skipped);
    /// `notAllowed` in 1.12, which has none.
    ActionResult unitFlags2(EntityRef who, uint flags, bool set = true) { return host.hostUnitFlags2Of(who, flags, set); }
    /// A unit's aura state `state` (`AuraState`: 5 Hypothermia...) is set or cleared, as an aura's own.
    ActionResult auraState(EntityRef who, ubyte state, bool on) { return host.hostAuraStateOf(who, state, on); }
    /// An unseen creature (Greater Invisibility) looks about it each second for those it would fight on sight, whom it
    /// cannot otherwise notice while they do not see it; or no longer.
    ActionResult watchUnseen(EntityRef creature, bool on) { return host.hostWatchUnseen(creature, on); }
    /// Those on a creature's threat list, most hated first, as many as `into` holds.
    size_t threatListOf(EntityRef creature, EntityRef[] into) { return host.hostThreatListOf(creature, into); }
    /// Whether the cast is in a heroic dungeon (the Coilfang Enchantress's heroic Lightning Cloud).
    @property bool heroic() { return host.hostHeroicMap(); }

    /// For `DestinationChosen`: the spell's destination is `at` instead.
    void moveDestination(Location at)
    {
        destinationMoved_ = true;
        destination_ = at;
    }
    /// Whether a handler moved the destination, and where.
    @property bool destinationMoved() const { return destinationMoved_; }
    /// ditto
    @property Location destination() const { return destination_; }

    /// For `TargetChecked`: the effect passes this target over.
    void exclude() { excluded_ = true; }

    /// Whether a handler excluded the target.
    @property bool excluded() const { return excluded_; }

    /// For `TargetChecked`: of the targets not excluded, the effect takes at most `count`, at random (CMaNGOS's
    /// `SetMaxAffectedTargets`, where the client sets none: Enfeeble's five).
    void keepAtMost(uint count) { keepAtMost_ = count; }

    /// The unit a creature fights now (none if it is not here or fights nobody): Enfeeble passes its caster's over.
    /// A player's: whom the player has selected.
    EntityRef victimOf(EntityRef creature) { return host.hostVictimOf(creature); }

    /// The most targets a handler kept (0: no limit).
    @property uint keptAtMost() const { return keepAtMost_; }

    /// A unit's health becomes `health` (at least 1, at most its most): Enfeeble's one, and back after.
    ActionResult setHealth(EntityRef who, uint health) { return host.hostSetHealth(who, health); }

    /// A creature's most health becomes `health` (at least 1), its health no more than it: Empyreal Balance's quarter
    /// of the Illidari Council's.
    ActionResult setMaxHealth(EntityRef creature, uint health) { return host.hostSetMaxHealth(creature, health); }

    /// Effect `effect` of `who`'s aura of `spell` takes `amount` from now on (a slow that grows with each tick).
    ActionResult setAuraAmount(EntityRef who, uint spell, ubyte effect, int amount)
    {
        return host.hostSetAuraAmount(who, spell, effect, amount);
    }

    /// The aura of `spell` on `who` keeps `value` for the spell's script, given back by `AuraEnded.value` (not
    /// saved: an aura of seconds; Enfeeble's health before it).
    ActionResult setAuraValue(EntityRef who, uint spell, int value) { return host.hostSetAuraValue(who, spell, value); }
    /// ditto: what it keeps, through a new cast of the spell on `who` as well; 0 if nothing.
    int auraValue(EntityRef who, uint spell) { return host.hostAuraValue(who, spell); }

    /// `who`, a player, is thrown along `angle` (radians), `speed` yards a second and `vertical` up (Gruul's Ground
    /// Slam: each its own way); `notAllowed` for any other.
    ActionResult knockBack(EntityRef who, float angle, float speed, float vertical)
    {
        return host.hostKnockBack(who, angle, speed, vertical);
    }

    /// `caster` (a player or a creature here) casts `spell` at the place `at`, triggered (a cannon's shell where it is
    /// aimed).
    ActionResult castAt(EntityRef caster, uint spell, Location at) { return host.hostCastAt(caster, spell, at); }

    /// `speaker` (a creature here, or `player` itself: its own thought) whispers `broadcast_text` `text` to `player`.
    ActionResult whisper(EntityRef speaker, uint text, EntityRef player)
    {
        return host.hostWhisperFrom(speaker, text, player);
    }

    /// `who`, a creature, turns `by` radians where it stands (counterclockwise; the Lurker Below's Spout: a 72nd
    /// of a circle each tick); `notAllowed` for any other.
    ActionResult turn(EntityRef who, float by) { return host.hostTurn(who, by); }

    /// `player` takes `rank` (`ReputationRank`: 1 hostile) towards `faction`, whatever its standing, or no longer
    /// (`SPELL_AURA_FORCE_REACTION`'s way: Leotheras's inner demons, each set against its player alone).
    ActionResult forceReaction(EntityRef player, uint faction, ubyte rank, bool on)
    {
        return host.hostForceReaction(player, faction, rank, on);
    }

    /// A creature takes faction template `faction`.
    ActionResult setFaction(EntityRef creature, uint faction) { return host.hostSetFactionOf(creature, faction); }

    /// A player's class (`Classes`); 0 if not a player.
    ubyte classOf(EntityRef who) { return host.hostClassOfUnit(who); }

    /// The living creatures of `entry` within `range` of the unit `of`, into `into`: how many.
    size_t creaturesNearby(EntityRef of, uint entry, float range, EntityRef[] into)
    {
        return host.hostCreaturesNearby(of, entry, range, into);
    }

    /// For `CastChecked`: the cast fails, for `reason`.
    void refuse(CastRefusal reason = CastRefusal.badTargets)
    {
        refused_ = true;
        refusal_ = reason;
    }

    /// Whether a handler refused the cast, and why.
    @property bool refused() const { return refused_; }
    /// ditto
    @property CastRefusal refusal() const { return refusal_; }

    // Class spells:

    /**
     * `CastCustomSpell`: `caster` casts `spell` at `target`, triggered, its effects' amounts the given ones (`values[i]`
     * for each effect `i` with its bit in `which`; the rest as the spell has them).
     */
    ActionResult castCustom(EntityRef caster, uint spell, EntityRef target, int[3] values, ubyte which = 1)
    {
        return host.hostCastCustom(caster, spell, target, values, which);
    }

    /// For `AuraProcced` on a player: the aura procs, and the player casts `spell` at `target` for it, triggered, once
    /// every aura's proc is decided (a charge and the cooldown are spent: `consume`).
    void castProc(uint spell, EntityRef target)
    {
        consume();
        procCasts_ ~= ProcSpell(spell, target);
    }

    /// ditto, its first effect's amount `amount`.
    void castProc(uint spell, EntityRef target, int amount)
    {
        consume();
        procCasts_ ~= ProcSpell(spell, target, amount, given: true);
    }

    /// The casts `castProc` asked for.
    @property const(ProcSpell)[] procCasts() const { return procCasts_; }

    /// A player's block value (its strength's alone without a shield); 0 if it is not here.
    uint blockValue(EntityRef player) { return host.hostBlockValue(player); }

    /// A player's base mana.
    uint baseMana(EntityRef player) { return host.hostBaseMana(player); }

    /// 3.3.5a's Replenishment, for up to ten of `player`'s group.
    void replenish(EntityRef player) { host.hostReplenish(player); }

    /// A unit's power of a kind set to `value` (`SetPower`).
    ActionResult setPower(EntityRef who, Power kind, int value) { return host.hostSetPower(who, kind, value); }

    /// The spell's `DmgMultiplier` of an effect (what each point of rage is worth to Execute).
    float damageMultiplier(ubyte effect) { return host.hostDamageMultiplier(effect); }

    /**
     * `RemoveSomeCooldown`: the player's cooldowns end on its spells of `family` (`SpellFamilyName`) that have
     * one, of a school in `schoolMask` (0: any), but `except`. How many ended.
     */
    uint resetCooldowns(EntityRef who, uint family, uint schoolMask = 0, uint except = 0)
    {
        return host.hostResetCooldowns(who, family, schoolMask, except);
    }

    /// As `resetCooldowns`, of the spells of `family` with a flag of `familyMask` (`SpellFamilyFlags`) only.
    uint resetCooldownsOf(EntityRef who, uint family, ulong familyMask, uint except = 0)
    {
        return host.hostResetCooldownsOf(who, family, familyMask, except);
    }

    /// An amount of the spell's effect `effect`, rolled at its caster's level (`CalculateSpellEffectValue`).
    int effectValue(ubyte effect) { return host.hostEffectValue(effect); }

    /**
     * The amounts summed of `who`'s auras of `auraType` (an `AuraType` number) that affect the spell (their spell
     * mask has it: Improved Life Tap's dummy).
     */
    int affectingAuraTotal(EntityRef who, ubyte auraType) { return host.hostAffectingAuraTotal(who, auraType); }

    /// `who` casts the highest rank it knows of the chain of `firstRank` at itself (its cooldown ended first, if
    /// `resetCooldown`): Vanish's Stealth.
    ActionResult castHighestRank(EntityRef who, uint firstRank, bool resetCooldown = true)
    {
        return host.hostCastHighestRank(who, firstRank, resetCooldown);
    }

    /// What `who`'s spell power adds to the spell (`SpellDamageBonusDone`, by its cast time).
    int spellPower(EntityRef who) { return host.hostSpellPower(who); }

    /// A creature's stand state becomes `state` (`SetStandState`: Submerged's, Stand's).
    ActionResult standState(EntityRef creature, StandState state) { return host.hostStandStateOf(creature, state); }
    /// The zone and the area (`AreaTable.dbc`) `who` is in; zeros if not known.
    uint[2] zoneAndAreaOf(EntityRef who) { return host.hostZoneAndAreaOf(who); }
    /// A creature goes only for `who` (`FixateTarget`: the Big Bad Wolf on Red Riding Hood); nobody: free again.
    ActionResult fixate(EntityRef creature, EntityRef who) { return host.hostFixateOn(creature, who); }

    /// A stat of a player with all that changes it; 0 if it is not here.
    int stat(EntityRef player, Stat stat) { return host.hostStat(player, stat); }
    /// A player's rank with `faction` (`ReputationRank`: 7 exalted); 0 if it is not here.
    ubyte reputationRank(EntityRef player, uint faction) { return host.hostReputationRank(player, faction); }
    /// A player's standing with `faction` becomes `standing` (9000: honored), unless it is higher; the factions related
    /// to it take their share.
    ActionResult raiseReputation(EntityRef player, uint faction, int standing)
    {
        return host.hostRaiseReputation(player, faction, standing);
    }
    /// A player rolls from `low` to `high`, shown to it and its group as `/roll`'s: the number; 0 if it is not here.
    uint randomRoll(EntityRef player, uint low, uint high) { return host.hostRandomRoll(player, low, high); }

    /// What is left of effect `effect` of `who`'s aura of `spell` (an absorb's points); 0 if it has none.
    int auraAmount(EntityRef who, uint spell, ubyte effect = 0) { return host.hostAuraAmount(who, spell, effect); }
    /// What `spell` costs a player to cast now, with all that changes it; 0 if it is not here.
    int costOf(EntityRef player, uint spell) { return host.hostCostOf(player, spell); }
    /// What `by`'s aura of `spell` on `who` has still to do over its ticks left: a set bonus's damage over time adds it
    /// to the next one's. 0 if there is none.
    int periodicLeft(EntityRef who, uint spell, EntityRef by) { return host.hostPeriodicLeft(who, spell, by); }
    /// Each tick of `by`'s damage or healing over time on `who`, of the spells of `family` (`SpellFamilyName`) with a flag
    /// of `familyMask`, does `percent` more from now on; `failed` if it has none there.
    ActionResult strengthenTicks(EntityRef who, EntityRef by, uint family, ulong familyMask, int percent)
    {
        return host.hostStrengthenTicks(who, by, family, familyMask, percent);
    }
    /// A player's cooldown of `spell` ends `ms` sooner; `failed` if it has none running.
    ActionResult shortenCooldown(EntityRef player, uint spell, uint ms)
    {
        return host.hostShortenCooldown(player, spell, ms);
    }
    /// What a skinner would find on `creature` (its `skinning_loot_id`) goes into `player`'s bags: a gas cloud's motes.
    ActionResult harvest(EntityRef player, EntityRef creature) { return host.hostHarvest(player, creature); }
    /// Whether the spell has a recipe left for `player` to discover (`skill_discovery`).
    bool canDiscover(EntityRef player) { return host.hostDiscovers(player, learn: false); }
    /// `player` learns one of those, at random; false if it knows them all.
    bool discover(EntityRef player) { return host.hostDiscovers(player, learn: true); }

    /// For `AuraTicked`: what this tick does instead.
    void setAmount(int amount)
    {
        amountSet = true;
        amount_ = amount;
    }

    /// Whether a handler set the amount, and to what.
    @property bool amountChanged() const { return amountSet; }
    /// ditto
    @property int amount() const { return amount_; }

    /// The script did what the effect does; the spell's database script does not run.
    void consume() { consumed_ = true; }

    /// Whether a handler called `consume`.
    @property bool consumed() const { return consumed_; }
}

// ---------------------------------------------------------------------------
// Area trigger scripts (`@areaTrigger`, bound by `scripted_areatrigger`), one per trigger: in
// `dmangos.scripting.triggercontext`
// ---------------------------------------------------------------------------

public import dmangos.scripting.triggercontext;

// ---------------------------------------------------------------------------
// World map scripts (`@world`, bound by `world_template.ScriptName`), one per continent
// ---------------------------------------------------------------------------

/**
 * A world map script's handle on its continent (as much of it as this node simulates): what a dungeon
 * script can do in its copy. It hears the continent's creatures die, the signals of the scripts on it
 * (`signalDungeon` there), questions, and its own steps; it keeps nothing across a restart.
 */
struct WorldMapContext
{
    InstanceContext inner; /// what it can do (a dungeon script's abilities, on the continent)
    alias inner this;

    @disable this(this);

    /// The core makes one around a continent's map.
    this(InstanceHost host) pure nothrow @nogc @safe
    {
        inner = InstanceContext(host);
    }
}

// ---------------------------------------------------------------------------
// Item scripts (`@item`, bound by `item_template.ScriptName`), one per item
// ---------------------------------------------------------------------------

/// A player uses item `item` (its spell about to be cast at `target`): `ItemContext.consume` makes the
/// use fail (the cast does not start, the item stays), as a script refusing it does (`pItemUse`).
struct ItemUsed
{
    EntityRef player;
    uint item;
    EntityRef target;
}

/// An item script's handle: what an area trigger's script can do, around the player using the item.
struct ItemContext
{
    AreaTriggerContext inner; /// what it can do (an area trigger script's abilities)
    alias inner this;

    @disable this(this);

    /// The core makes one around the player using the item.
    this(AreaTriggerHost host) pure nothrow @nogc @safe
    {
        inner = AreaTriggerContext(host);
    }
}

// ---------------------------------------------------------------------------
// Questions to a dungeon, players arriving, picking targets, flags
// ---------------------------------------------------------------------------

/// A script asks its dungeon's script question `id` (`CreatureContext.askDungeon`), which answers with
/// `InstanceContext.answer`. Asking changes nothing.
struct Asked
{
    EntityRef from;
    uint id;
}

/// A database condition of type INSTANCE_SCRIPT. The script answers with 1 when it holds (for `player`, if any).
struct InstanceCondition
{
    uint id;
    EntityRef player;
}

/// A player came into the copy (entered it, logged in there, or was carried there).
struct PlayerEntered
{
    EntityRef player;
}

/// A ship of this copy reached a stop with an arrival event in TaxiPathNode.dbc.
struct ShipArrived
{
    EntityRef ship;
    uint arrival;
}

/// A player of the copy died (ScriptDev's `OnPlayerDeath`).
struct PlayerDied
{
    EntityRef player;
}

/// A player used a game object of the copy (before the object's own script and its usual use).
struct ObjectUsedHere
{
    EntityRef object;
    EntityRef player;
}

/// How `CreatureContext.selectTarget` picks among those it fights.
enum Pick : ubyte
{
    random,       /// any of them
    topThreat,    /// the most hated (`skip` 1: the second, ...)
    bottomThreat, /// the least hated
    nearest,
    farthest,
}

/// What a target `selectTarget` picks must be: bits, any together.
enum PickFilter : uint
{
    none = 0,
    player = 1,      /// a player (not a pet or a creature)
    notVictim = 2,   /// not its victim
    manaUser = 4,    /// with mana
    notManaUser = 8, /// without mana
    inMelee = 16,    /// within its melee reach
    notInMelee = 32, /// beyond it
}

/// Where an encounter of a dungeon stands (CMaNGOS's instance data values).
enum EncounterState : ubyte
{
    notStarted = 0,
    inProgress = 1,
    failed = 2,
    done = 3,
    special = 4,
}
