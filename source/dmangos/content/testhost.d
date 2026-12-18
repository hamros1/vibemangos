/**
 * The one fake creature of the content scripts' tests: a host that writes down what its script asks of it (`log`,
 * one line per action) and answers its questions as the test sets them; and a driver that raises events at a script
 * and ticks it. The other fakes (a dungeon copy, a game object) are in `dmangos.content.testing`.
 *
 * A line names the action, then (if it is not the creature itself that acts) the entry of who does, then what with:
 * "say -1000101", "say 4923 -1000101", "cast 133", "cast hero 133", "attack 3439 hero". A capability nobody's test
 * asks about needs nothing here: `BlackHole` answers with nothing.
 */
module dmangos.content.testhost;

version (unittest):

import std.conv : to;
import std.typecons : BlackHole;
import dmangos.scripting;
import dmangos.scripting.registry : ScriptHandle, ScriptKind, ScriptRuntime;

/// The player of the tests.
enum EntityRef hero = EntityRef(7);

/// A creature of `entry` (spawn `low`), as a guid names it.
EntityRef creatureRef(uint entry, uint low = 1)
{
    return EntityRef(0xF130UL << 48 | ulong(entry) << 24 | low);
}

/// What a fake did, and whether it did a thing.
mixin template Recording()
{
    string[] log; /// one line per action, in order

    /// Whether it did `what` (exactly), since the last `forget`.
    bool did(string what) const
    {
        return times(what) > 0;
    }

    /// How many times it did `what`.
    size_t times(string what) const
    {
        size_t n;
        foreach (line; log)
            n += line == what;
        return n;
    }

    /// Starts afresh.
    void forget()
    {
        log = null;
    }

    private void note(T...)(string what, T with_)
    {
        import std.conv : to;

        foreach (a; with_)
            what ~= " " ~ a.to!string;
        log ~= what;
    }
}

/// See the module documentation.
class TestCreature : BlackHole!CreatureHost
{
    mixin Recording;
    EntityRef me;
    EntityRef player = hero;
    EntityRef victim;             /// whom it fights, whatever `fighting` says; nobody: `player` while `fighting`
    Waypoint[] path;              /// its escort path, and any of the tables'
    bool fighting;
    bool walking;
    uint lastPoint = uint.max;    /// the point of its last `moveTo`
    Location here = Location(1, 2, 3); /// where it stands
    float distance = 5;           /// to anyone
    uint health = 100;
    int mana = -1, maxMana = -1;  /// its mana and most mana (-1: none)
    bool heroicCopy;              /// its dungeon's copy is heroic
    uint faction;
    ubyte sex;
    EntityRef owner;
    uint randomValue;             /// what `random` answers (below its bound)
    uint enemiesPassing;          /// what `enemiesMeeting` answers

    // What it summoned, and the spawn number (above `firstSummon`) of the last.
    uint summons, firstSummon;
    EntityRef[] summoned;

    // Others.
    bool playerAlive = true, othersAlive = true;
    bool[EntityRef] dead;         /// creatures that died
    EntityRef[uint] nearby;       /// the creature or game object near it, by entry
    EntityRef[][uint] crowds;     /// where there are several
    bool heroNear;                /// `playersNearby` finds the hero
    Location[ulong] located;      /// where `locationOf` finds those of these guids
    bool allLocated;              /// and the others: at `elsewhere` (or nowhere)
    Location elsewhere;
    bool[ulong] active;           /// game objects in use
    bool[uint] holidays;          /// the holidays (and game events) on
    bool[uint] auras;             /// on anyone

    // The player's.
    QuestProgress progress = QuestProgress.incomplete; /// of every quest not in `quests`
    QuestProgress[uint] quests;
    uint level = 60;
    uint money;                   /// in copper
    uint[uint] items, skills;
    bool[uint] spells;            /// the spellbook
    Standing[uint] standings;     /// by faction (neutral if not set)
    bool wearing;                 /// an item needing a spell
    const(MenuOption)[] menu;     /// the last menu the script built
    uint menuText;                /// and its text

    this(uint entry = 1, size_t points = 10)
    {
        me = creatureRef(entry);
        pathLength = points;
    }

    /// An escort path of `points` points, a yard apart.
    @property void pathLength(size_t points)
    {
        path = null;
        foreach (i; 0 .. points)
            path ~= Waypoint(Location(i, 0, 0), 0);
    }

    private string named(EntityRef who) const
    {
        return who == player ? "hero" : who.entry.to!string;
    }

    /// `verb` by another creature, as a line says it.
    private ActionResult noteOf(T...)(string verb, EntityRef who, T with_)
    {
        note(verb, named(who), with_);
        return ActionResult.ok;
    }

    private static size_t give(const EntityRef[] from, EntityRef[] found)
    {
        const n = from.length < found.length ? from.length : found.length;
        found[0 .. n] = from[0 .. n];
        return n;
    }

override:
    // Itself.
    EntityRef hostSelf() { return me; }
    Location hostLocation() { return here; }
    uint hostHealthPercent() { return health; }
    ActionResult hostSetOwnHealth(uint) { return ActionResult.notHere; }
    uint hostOwnMaxHealth() { return 100; }
    void hostEquip(uint a, uint b, uint c) { note("equip", a, b, c); }
    void hostRestoreEquipment() { note("equip back"); }
    void hostStandState(StandState s) { note("stand", cast(uint) s); }
    void hostSheath(Sheath s) { note("sheath", cast(uint) s); }
    void hostMount(uint display) { note("mount", display); }
    void hostSetFaction(uint f) { faction = f; note("faction", f); }
    void hostUnitFlags(uint flags, bool set) { note(set ? "flags on" : "flags off", flags); }
    void hostNpcFlags(uint flags) { note("npc flags", flags); }
    void hostRestoreNpcFlags() { note("npc flags back"); }
    void hostDie() { note("die"); }
    void hostDieBeaten() { note("die"); }
    bool hostChangeEntry(uint entry) { note("become", entry); return true; }
    ubyte hostGender() { return sex; }
    void hostDespawn(uint) { note("despawn"); }
    EntityRef hostOwner() { return owner; }
    uint hostRandom(uint below) { return below ? randomValue % below : 0; }

    // Where it, or another creature, goes.
    void hostMoveTo(Location, uint point, bool) { walking = true; lastPoint = point; note("move", point); }
    bool hostMoving() { return walking; }
    bool hostWaypoint(size_t i, out Waypoint w)
    {
        if (i >= path.length)
            return false;
        w = path[i];
        return true;
    }
    size_t hostWaypointCount() { return path.length; }
    bool hostTableWaypoint(uint, size_t i, out Waypoint w) { return hostWaypoint(i, w); }
    size_t hostTableWaypointCount(uint) { return path.length; }
    void hostWalkPath(uint id, bool) { note("path", id); }
    void hostWalkTablePath(uint id, bool) { note("table path", id); }
    void hostWalkScriptPath(uint id, bool) { note("script path", id); }
    void hostWalkTablePathFrom(uint id, uint from, bool) { note("table path", id, "from", from); }
    void hostWander(float radius) { note("wander", radius); }
    void hostFollow(EntityRef leader, float, float) { note(leader ? "follow" : "unfollow"); }
    void hostFace(EntityRef) { note("face"); }
    void hostFaceAngle(float facing) { note("face angle", facing); }
    void hostHoldFacing(bool on) { note("hold facing", on); }
    void hostMovementScript(uint id) { note("movement script", id); }
    ActionResult hostMoveOther(EntityRef c, Location, uint point, bool) { return noteOf("move", c, point); }
    ActionResult hostWalkPathOf(EntityRef c, uint id, bool) { return noteOf("path", c, id); }
    ActionResult hostWalkPathFrom(EntityRef c, uint point, uint id, bool) { return noteOf("path", c, id, "from", point); }
    ActionResult hostPausePathOf(EntityRef c, bool paused) { return noteOf("pause", c, paused); }
    ActionResult hostFollowOf(EntityRef c, EntityRef, float, float) { return noteOf("follow", c); }
    ActionResult hostFaceAngleOf(EntityRef c, float) { return noteOf("face", c); }
    ActionResult hostSendHome(EntityRef c)
    {
        if (c != me)
            return noteOf("home", c);
        note("home");
        return ActionResult.ok;
    }

    // What it, or another creature, says.
    ActionResult hostSay(int entry, EntityRef) { note("say", entry); return ActionResult.ok; }
    ActionResult hostSayOther(EntityRef speaker, int entry, EntityRef) { return noteOf("say", speaker, entry); }
    ActionResult hostSayBroadcast(EntityRef speaker, uint text, EntityRef)
    {
        if (speaker != me)
            return noteOf("text", speaker, text);
        note("text", text);
        return ActionResult.ok;
    }
    ActionResult hostWhisper(uint text, EntityRef) { note("whisper", text); return ActionResult.ok; }
    ActionResult hostYellToZone(EntityRef speaker, uint text) { return noteOf("zone yell", speaker, text); }
    void hostEmote(uint emote) { note("emote", emote); }
    void hostEmoteState(uint emote) { note("emote state", emote); }
    ActionResult hostEmoteOf(EntityRef c, uint emote) { return noteOf("emote", c, emote); }
    void hostPlaySound(uint sound, bool) { note("sound", sound); }

    // Its fight.
    EntityRef hostVictim() { return victim ? victim : fighting ? player : EntityRef.init; }
    EntityRef hostRandomTarget() { return hostVictim(); }
    bool hostInCombat() { return fighting; }
    void hostCombatMovement(bool on) { note("combat movement", on); }
    void hostRangedMode(bool on, float distance) { note("ranged mode", on, distance); }
    void hostMeleeSchool(uint school) { note("melee school", school); }
    void hostMelee(bool on) { note("melee", on); }
    void hostAttackTimePercent(uint percent) { note("attack time", percent); }
    void hostReactState(Reaction r) { note("react", cast(uint) r); }
    void hostDeathPrevention(bool on) { note("death prevention", on); }
    void hostEvade() { fighting = false; note("evade"); }
    ActionResult hostEvadeOf(EntityRef c) { return noteOf("evade", c); }
    ActionResult hostAttackBy(EntityRef attacker, EntityRef target) { return noteOf("attack", attacker, named(target)); }
    float hostThreatOf(EntityRef) { return 0; }
    ActionResult hostAddThreatOf(EntityRef, EntityRef, float) { return ActionResult.notHere; }
    void hostNoThreat(bool on) { note("no threat", on); }
    void hostTauntImmunity(bool on) { note("taunt immunity", on); }
    void hostSchoolImmunity(uint mask, bool on) { note("school immunity", mask, on); }
    uint hostEnemiesMeeting(uint, uint, int) { return enemiesPassing; }
    void hostScriptedCharm(bool on) { note("scripted charm", on); }
    ActionResult hostSendAiEvent(EntityRef c, uint type) { return noteOf("ai event", c, type); }

    // Casts and auras.
    ActionResult hostCast(uint spell, EntityRef, bool) { note("cast", spell); return ActionResult.ok; }
    ActionResult hostCastAs(EntityRef caster, uint spell, EntityRef, bool) { return noteOf("cast", caster, spell); }
    ActionResult hostCastCustomBy(EntityRef, uint, EntityRef, int[3], ubyte) { return ActionResult.notHere; }
    ActionResult hostInterruptOther(EntityRef who) { return noteOf("interrupt", who); }
    ActionResult hostRemoveAura(EntityRef who, uint spell)
    {
        auras.remove(spell);
        if (who != me)
            return noteOf("unaura", who, spell);
        note("unaura", spell);
        return ActionResult.ok;
    }
    ActionResult hostRemoveOwnAura(EntityRef who, uint spell) { return hostRemoveAura(who, spell); }
    bool hostHasAura(EntityRef, uint spell) { return (spell in auras) !is null; }
    uint hostAuraStacks(EntityRef who, uint spell) { return hostHasAura(who, spell); }
    bool hostUnitTest(EntityRef, uint, uint, int) { return true; }

    // Other units.
    uint hostHealthPercentOf(EntityRef) { return 100; }
    int hostPowerOf(EntityRef, ubyte power) { return power == 0 ? mana : -1; }
    int hostMaxPowerOf(EntityRef, ubyte power) { return power == 0 ? maxMana : -1; }
    ActionResult hostSetPowerOf(EntityRef, ubyte power, int value)
    {
        if (power != 0 || maxMana < 0)
            return ActionResult.notAllowed;
        mana = value;
        return ActionResult.ok;
    }
    float hostDistanceTo(EntityRef) { return distance; }
    bool hostAlive(EntityRef who) { return othersAlive && (who == player ? playerAlive : who !in dead); }
    bool hostLocationOf(EntityRef who, out Location at)
    {
        if (auto known = who.guid in located)
            at = *known;
        else if (allLocated && who)
            at = elsewhere;
        else
            return false;
        return true;
    }
    uint hostEntryOf(EntityRef who) { return who.entry; }
    uint hostLevelOf(EntityRef who) { return who == player ? level : 0; }
    ActionResult hostFactionOf(EntityRef c, uint f) { return noteOf("faction", c, f); }
    ActionResult hostUnitFlagsOf(EntityRef c, uint flags, bool set) { return noteOf("flags", c, set ? "on" : "off", flags); }
    ActionResult hostStandStateOf(EntityRef c, StandState s) { return noteOf("stand", c, cast(uint) s); }

    // Who and what is near it.
    EntityRef hostCreatureNearby(uint entry, float) { return nearby.get(entry, EntityRef.init); }
    EntityRef hostObjectNearby(uint entry, float) { return nearby.get(entry, EntityRef.init); }
    size_t hostCreaturesNearby(uint entry, float, EntityRef[] found)
    {
        if (auto crowd = entry in crowds)
            return give(*crowd, found);
        return entry in nearby ? give([nearby[entry]], found) : 0;
    }
    size_t hostObjectsNearby(uint entry, float range, EntityRef[] found) { return hostCreaturesNearby(entry, range, found); }
    EntityRef hostPlayerNearby(float) { return victim; }
    size_t hostPlayersNearby(float, EntityRef[] found) { return heroNear ? give([player], found) : 0; }
    bool hostGameEventActive(uint id, bool) { return (id in holidays) !is null; }

    // What it brings, sends away and uses.
    EntityRef hostSummon(uint entry, Location, uint, EntityRef)
    {
        note("summon", entry);
        summoned ~= creatureRef(entry, firstSummon + ++summons);
        return summoned[$ - 1];
    }
    ActionResult hostDespawnOther(EntityRef c, uint) { return noteOf("despawn", c); }
    void hostPlaceObject(uint entry, Location, uint) { note("object", entry); }
    ActionResult hostUseObject(EntityRef o) { return noteOf("use", o); }
    ActionResult hostUseUpObject(EntityRef o) { return noteOf("use up", o); }
    ActionResult hostObjectUsable(EntityRef, bool usable) { note(usable ? "usable" : "unusable"); return ActionResult.ok; }
    bool hostObjectActive(EntityRef o) { return (o.guid in active) !is null; }
    ActionResult hostResetObject(EntityRef o) { return noteOf("reset", o); }

    // Its dungeon, and the world's events.
    bool hostHeroic() { return heroicCopy; }
    ActionResult hostSignal(EntityRef to, uint id, int value) { return noteOf("signal", to, tagName(id), value); }
    void hostSignalDungeon(uint id, int value) { note("dungeon", tagName(id), value); }
    void hostRelay(int id, EntityRef) { note("relay", id); }
    void hostWarEffortHandIn(uint quest, uint resource) { note("war effort", quest, resource); }
    void hostWarEffortColossus(uint colossus) { note("colossus", colossus); }
    void hostSunsReachHandIn(uint counter, uint count) { note("suns reach", counter, count); }
    void hostWintergraspKill(EntityRef) { note("wintergrasp kill"); }
    void hostZoneUnderAttack(EntityRef) { note("zone under attack"); }

    // Vehicles: none here.
    ActionResult hostRefillVehicleAccessories(EntityRef) { return ActionResult.notHere; }
    ActionResult hostMoveVehicleAccessory(EntityRef, ubyte, ubyte) { return ActionResult.notHere; }
    ActionResult hostBoardVehicle(EntityRef, int) { return ActionResult.notHere; }
    ActionResult hostLeaveVehicle(EntityRef) { return ActionResult.notHere; }

    // Players.
    void hostQuestEvent(EntityRef, uint quest) { note("event", quest); }
    void hostFailQuest(EntityRef, uint quest) { note("fail", quest); }
    QuestProgress hostQuestStatus(EntityRef, uint quest) { return quests.get(quest, progress); }
    void hostGroupQuestEvent(EntityRef, uint quest) { note("group event", quest); }
    void hostGroupKillCredit(EntityRef, uint entry) { note("group credit", entry); }
    void hostGroupFailQuest(EntityRef, uint quest) { note("group fail", quest); }
    void hostKillCredit(EntityRef, uint entry) { note("credit", entry); }
    void hostGossipMenu(EntityRef, uint menu) { note("menu", menu); }
    void hostCloseGossip(EntityRef) { note("close gossip"); }
    void hostSendGossip(EntityRef, uint textId, const(MenuOption)[] options, bool)
    {
        menu = options.dup;
        menuText = textId;
        note("gossip", textId, options.length);
    }
    uint hostItemCount(EntityRef, uint item) { return items.get(item, 0); }
    uint hostGiveItem(EntityRef, uint item, uint count)
    {
        note("give", item);
        items[item] = items.get(item, 0) + count;
        return count;
    }
    uint hostTakeItem(EntityRef, uint item, uint count)
    {
        const carried = items.get(item, 0);
        const taken = count < carried ? count : carried;
        items[item] = carried - taken;
        return taken;
    }
    uint hostSkillOf(EntityRef, uint skill) { return skills.get(skill, 0); }
    bool hostKnowsSpell(EntityRef, uint spell) { return (spell in spells) !is null; }
    Standing hostStandingOf(EntityRef, uint faction) { return standings.get(faction, Standing.neutral); }
    bool hostWearsItemNeeding(EntityRef, uint) { return wearing; }
    bool hostTakeMoney(EntityRef, uint copper)
    {
        if (money < copper)
            return false;
        money -= copper;
        note("pay", copper);
        return true;
    }
    void hostUnlearnSpell(EntityRef, uint spell) { note("unlearn", spell); spells.remove(spell); }
    void hostOpenWindow(EntityRef, NpcWindow window) { note(window.to!string); }
    void hostLearnTitle(EntityRef, uint title) { note("title", title); }
    ActionResult hostTeleportPlayer(EntityRef who, Location) { return noteOf("teleport", who); }
}

/// A script under test: the runtime of `Module`, one creature's script, and its host.
struct Driven(alias Module)
{
    ScriptRuntime runtime;
    ScriptHandle handle;
    TestCreature host;

    /// The script serving `name` in `Module`, on a creature of `entry` with an escort path of `points` points; its
    /// player has no quest yet, and everybody can be located.
    this(string name, uint entry, size_t points = 0)
    {
        this(name, new TestCreature(entry, points));
        host.progress = QuestProgress.none;
        host.firstSummon = 100;
        host.allLocated = true;
        host.elsewhere = Location(10, 20, 30);
    }

    private this(string name, TestCreature host)
    {
        runtime = ScriptRuntime.of!Module();
        handle = runtime.create(ScriptKind.creature, name);
        assert(handle, name ~ " is not served");
        this.host = host;
    }

    /// The script serving `name` in `Module`, on a fresh host.
    static Driven make(string name)
    {
        return Driven(name, new TestCreature);
    }

    /// Raises `event`; whether the script consumed it.
    bool raise(E)(E event)
    {
        auto me = CreatureContext(host);
        runtime.raise(handle, me, event);
        return me.consumed;
    }

    /// `ms` milliseconds pass, in steps of 100.
    void run(int ms)
    {
        auto me = CreatureContext(host);
        for (int left = ms; left > 0; left -= 100)
            runtime.tick(handle, me, left < 100 ? left : 100);
    }

    /// Whether it still has something to do.
    @property bool busy()
    {
        return runtime.busy(handle);
    }

    /// Its escort arrives wherever it was walking, and waits there `ms`: the point reached (0-based).
    uint arrive(int ms = 100)
    {
        const point = host.lastPoint;
        host.walking = false;
        host.lastPoint = uint.max;
        raise(MovementDone(point));
        run(ms);
        return point;
    }

    /// Walks its escort on until it stops moving on (paused, finished or failed), or reaches `until`
    /// (0-based), `ms` passing at each point.
    void walk(uint until = uint.max, int ms = 60_000)
    {
        foreach (_; 0 .. 1000)
        {
            if (host.lastPoint == uint.max)
                return;
            const point = arrive(ms);
            if (point == until)
                return;
        }
    }

    /// Walks its escort path from where it is to point `last` (arriving once at each it set out for, waiting a tick).
    void walkTo(uint last)
    {
        foreach (point; 0 .. last + 1)
        {
            if (!host.did("move " ~ point.to!string) || host.did("arrived " ~ point.to!string))
                continue;
            host.walking = false;
            host.log ~= "arrived " ~ point.to!string;
            raise(MovementDone(point));
            run(100);
        }
    }
}
