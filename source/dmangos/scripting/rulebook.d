/**
 * A creature's rules, as the world database keeps them (`creature_rule`): when something happens (`RuleEvent`), do
 * something (`RuleAction`) to someone (`RuleTarget`). The numbers and their meanings are those of TrinityCore's
 * `smart_scripts`, where Northrend's rows come from. `dmangos.scripting.ruledriven` runs them; the server reads them.
 */
module dmangos.scripting.rulebook;

import dmangos.scripting.api : Location;

/// What a rule waits for; in brackets its numbers (`CreatureRule.when`).
enum RuleEvent : ubyte
{
    inCombat = 0,         /// every so often in a fight (first from, first to, again from, again to)
    outOfCombat = 1,      /// ditto out of one
    health = 2,           /// its health between (percent, percent; again from, again to)
    mana = 3,             /// ditto mana
    aggro = 4,
    killed = 5,           /// it killed someone (again from, again to, players only, creature)
    died = 6,
    evaded = 7,
    spellHit = 8,         /// (spell, school mask, again from, again to)
    victimDistance = 9,   /// (nearest, farthest, again from, again to)
    unitSeen = 10,        /// a player near, out of combat (friendly only, range, again from, again to)
    respawned = 11,
    victimHealth = 12,    /// its victim's health between (percent, percent; again from, again to), in a fight
    victimCasting = 13,   /// (again from, again to, spell)
    friendLacksBuff = 16, /// (spell, radius, again from, again to)
    summonedOne = 17,     /// (creature, again from, again to)
    victimMana = 18,      /// as `victimHealth`, its mana
    questAccepted = 19,   /// (quest)
    questRewarded = 20,   /// (quest)
    reachedHome = 21,
    emote = 22,           /// (text emote, again from, again to)
    hasAura = 23,         /// (spell, stacks, again from, again to)
    victimHasAura = 24,   /// ditto its victim
    reset = 25,           /// it came, or a fight is over
    seenInCombat = 26,    /// as `unitSeen`, in a fight
    boarded = 27,         /// (again from, again to)
    unboarded = 28,       /// ditto
    damaged = 32,         /// (least, most, again from, again to)
    movementDone = 34,    /// (kind of movement, point)
    spellHitOther = 31,   /// its own spell hit someone (spell, school mask, again from, again to)
    summonGone = 35,      /// (creature)
    started = 37,
    dataSet = 38,         /// (field, value, again from, again to)
    waypoint = 40,        /// (point, path)
    triggerEntered = 46,  /// an area trigger's (the trigger)
    textOver = 52,        /// (text group, creature)
    summoned = 54,        /// by someone
    pathPaused = 55,
    pathResumed = 56,
    pathStopped = 57,
    pathEnded = 58,       /// (point, path)
    timer = 59,           /// one set by `setTimer` (its number)
    always = 60,          /// every so often (as `inCombat`)
    link = 61,            /// only after the rule that links to it
    gossipChosen = 62,    /// (menu, option)
    created = 63,
    gossipOpened = 64,
    followDone = 65,
    objectState = 70,     /// a game object's (2: it was used, 3: its loot is taken)
    clicked = 73,         /// a player used its spell click
    friendHealth = 74,    /// a friend's health between (percent, percent, again from, again to)
    creatureNear = 75,    /// (-, creature, distance, again)
    objectNear = 76,      /// (-, object, distance, again)
    counterSet = 77,      /// (counter, value)
    summonDied = 82,      /// (creature)
    castDone = 83,        /// (spell)
    auraRemoved = 90,     /// (spell)
}

/// What a rule does; in brackets its numbers (`CreatureRule.what`).
enum RuleAction : ubyte
{
    none = 0,
    talk = 1,             /// (text group, ms until `textOver`, the target hears it rather than speaks)
    faction = 2,          /// (faction; 0 its own)
    morph = 3,            /// (creature, model; both 0: its own shape)
    sound = 4,            /// (sound)
    emote = 5,            /// (emote)
    failQuest = 6,        /// (quest)
    react = 8,            /// (reaction)
    useObject = 9,
    randomEmote = 10,     /// (up to six)
    castSpell = 11,       /// (spell, flags)
    summon = 12,          /// (creature, kind of stay, ms, attack the invoker)
    threat = 13,          /// (percent)
    threatAll = 14,       /// (percent)
    questEvent = 15,      /// (quest)
    emoteState = 17,      /// (emote)
    unitFlags = 18,       /// (flags) set on its targets
    dropUnitFlags = 19,   /// (flags) taken off them
    autoAttack = 20,      /// (on)
    combatMovement = 21,  /// (on)
    setPhase = 22,        /// (phase)
    addPhase = 23,        /// (more, less)
    evade = 24,
    flee = 25,
    groupQuestEvent = 26, /// (quest)
    stopCombat = 27,
    removeAura = 28,      /// (spell; 0 all)
    follow = 29,          /// (yards, angle, creature where it ends, credit, kind of credit)
    randomPhase = 30,     /// (up to six)
    randomPhaseRange = 31, /// (from, to)
    resetObject = 32,
    killCredit = 33,      /// (creature)
    dungeonData = 34,     /// (field, value)
    changeEntry = 36,     /// (creature)
    die = 37,
    zoneCombat = 38,
    sheath = 40,          /// (state)
    despawn = 41,         /// (ms)
    callForHelp = 39,     /// (yards)
    keepAlive = 42,       /// (health it does not fall below; 0: mortal again)
    mount = 43,           /// (creature, model)
    setData = 45,         /// (field, value)
    stopAttack = 46,
    visible = 47,         /// (on)
    attack = 49,
    summonObject = 50,    /// (object, seconds)
    kill = 51,
    walkPath = 53,        /// (run, path, again and again, quest, despawn after ms)
    pausePath = 54,       /// (ms)
    stopPath = 55,        /// (despawn after ms, quest, failed)
    giveItem = 56,        /// (item, count)
    takeItem = 57,        /// (item, count)
    run = 59,             /// (on)
    fly = 60,             /// (on)
    teleport = 62,        /// (map)
    counter = 63,         /// (counter, value, set rather than added)
    keepTargets = 64,     /// (number)
    resumePath = 65,
    face = 66,
    setTimer = 67,        /// (number, first from, first to, again from, again to, chance)
    moveTo = 69,          /// (point)
    respawnObject = 70,
    equip = 71,           /// (equipment, slots, items)
    closeGossip = 72,
    fireTimer = 73,       /// (number)
    dropTimer = 74,       /// (number)
    startOver = 78,
    rangedMode = 79,      /// (yards)
    runList = 80,         /// (list)
    npcFlags = 81,        /// (flags)
    addNpcFlags = 82,     /// (flags)
    dropNpcFlags = 83,    /// (flags)
    simpleTalk = 84,      /// (text group)
    castOnSelf = 85,      /// the target casts at itself (spell, flags)
    castByOthers = 86,    /// (spell, flags, whose: target kind and its numbers)
    runRandomList = 87,   /// (up to six lists)
    runListInRange = 88,  /// (from, to)
    wander = 89,          /// (yards)
    bytesOn = 90,         /// (value, which: 0 the stand state)
    bytesOff = 91,        /// ditto
    interrupt = 92,
    jump = 97,            /// (speed, height)
    openMenu = 98,        /// (menu)
    shareTargets = 100,   /// (number)
    setHome = 101,
    root = 103,           /// (on)
    summonGroup = 107,    /// (group)
    setPower = 108,       /// (power, amount)
    moveBy = 114,
    randomSound = 115,    /// (up to five)
    noEvade = 117,        /// (on)
    addThreat = 123,      /// (more, less)
    equipment = 124,      /// (number)
    fireRandomTimer = 125, /// (from, to)
    pauseMovement = 127,  /// (slot, ms)
    phases = 44,          /// 3.3.5a's (phase mask)
    healthRegeneration = 102, /// (on)
    corpseTime = 116,     /// (seconds)
    invokerCasts = 134,   /// (spell, flags)
    healthPercent = 142,  /// (percent)
    immuneToPlayers = 144, /// (on)
    immuneToNpcs = 145,   /// (on)
    uninteractible = 146, /// (on)
    activateObject = 147,
}

/// Whom a rule does it to; in brackets its numbers (`CreatureRule.whom`).
enum RuleTarget : ubyte
{
    none = 0,
    self = 1,
    victim = 2,
    secondAggro = 3,
    lastAggro = 4,
    random = 5,
    randomNotVictim = 6,
    invoker = 7,            /// who caused the event
    place = 8,              /// the rule's point
    creaturesInRange = 9,   /// (creature, nearest, farthest)
    creature = 10,          /// a placed one (-, creature)
    creaturesNear = 11,     /// (creature, farthest)
    kept = 12,              /// those of `keepTargets` (number)
    objectsInRange = 13,    /// (object, nearest, farthest)
    object = 14,            /// a placed one (-, object)
    objectsNear = 15,       /// (object, farthest)
    invokerGroup = 16,
    playersInRange = 17,    /// (nearest, farthest)
    playersNear = 18,       /// (farthest)
    closestCreature = 19,   /// (creature, farthest)
    closestObject = 20,     /// (object, farthest)
    closestPlayer = 21,     /// (farthest)
    invokersVehicle = 22,
    owner = 23,             /// its owner, or who summoned it
    enemies = 24,
    closestEnemy = 25,      /// (farthest)
    closestFriend = 26,     /// (farthest)
    tappers = 27,           /// the players its death counts for
    farthest = 28,          /// (farthest)
    passengers = 29,        /// (seat mask; 0 all)
}

/// A term a rule also needs (TrinityCore's condition of a rule). Those of one `alternative` hold together; any
/// alternative will do.
struct RuleCondition
{
    ubyte alternative;
    ubyte kind;      /// TrinityCore's `ConditionTypes`
    bool ofSelf;     /// it asks about the creature, not about who caused the event
    bool negative;
    uint[3] values;
}

/// One rule.
struct CreatureRule
{
    /// Its flags: it happens once until the next reset; a reset leaves it alone; a cast that does not go, or a flight
    /// that does not start, is tried again half a second on, its pause and the rules it links to waiting for it
    /// (EventAI's combat action).
    enum uint once = 0x1, keptThroughReset = 0x100, untilDone = 0x1000;

    uint id;
    uint link;       /// the rule done after it (0: none)
    RuleEvent event;
    RuleAction action;
    RuleTarget target;
    ubyte chance = 100;
    uint phases;     /// the phases it runs in, one bit each from phase 1; 0: all
    uint flags;
    uint[5] when;
    uint[6] what;
    uint[4] whom;
    Location at;
    const(RuleCondition)[] conditions;
    package(dmangos) bool eventAiCast; /// A translated EventAI cast, with its original flags.
}

/// A creature that can perform a cast from its EventAI rows.
package(dmangos) interface EventAiCastingHost
{
    bool scriptCast(uint spell, ulong target, uint flags, bool selectedChannelTarget = false);
}

/// What the server read of them.
interface RuleBook
{
    /// The rules of a placed creature, in their order: its own if that spawn has any, else its kind's.
    const(CreatureRule)[] rulesOf(uint creature, uint spawn);
    /// The rules of area trigger `id`, and of a kind of game object.
    const(CreatureRule)[] trigger(uint id);
    const(CreatureRule)[] object(uint entry); /// ditto
    /// The steps of list `id`, one after another: each `when[0]` to `when[1]` ms after the one before.
    const(CreatureRule)[] list(uint id);
    /// The creatures of kind `creature`'s summoned group `group`: a `summon` each.
    const(CreatureRule)[] group(uint creature, uint group);
    /// The broadcast texts of `creature`'s text group `group`: it says any one.
    const(uint)[] lines(uint creature, uint group);
}
