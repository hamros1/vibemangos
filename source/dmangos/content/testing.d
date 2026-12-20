/**
 * Fakes for the content scripts' unit tests: a dungeon copy and a game object that write down what
 * their scripts asked of them, in words a test can look for ("door 21099 open", "cast 8283"), and
 * runtimes built from one script module. The fake creature is in `dmangos.content.testhost`.
 */
module dmangos.content.testing;

version (unittest):

import std.conv : to;
import std.format : format;

public import dmangos.content.testhost;
import dmangos.scripting;
import dmangos.scripting.rulebook : RuleBook;
import dmangos.scripting.registry : ScriptHandle, ScriptKind, ScriptRuntime;

/// A game object of `entry` (spawn `spawn`).
EntityRef objectRef(uint entry, uint spawn = 1)
{
    return EntityRef(0xF110UL << 48 | ulong(entry) << 24 | spawn);
}

/// A player.
EntityRef playerRef(uint guid = 7)
{
    return EntityRef(guid);
}

/// A dungeon copy: see the module documentation.
final class TestInstance : InstanceHost
{
    ActionResult hostBuilding(EntityRef, DestructionState) { return ActionResult.ok; }
    ActionResult hostPlayMovie(EntityRef, uint) { return ActionResult.ok; }
    bool hostAllPlacementsKilled(uint) { return false; }
    bool hostEntryKilled(uint) { return false; }
    bool hostKilled(EntityRef creature) { return (creature.guid in dead) !is null; }
    void hostStartDatabaseEvent(uint event, EntityRef, EntityRef) { log ~= format("event %s", event); }
    void hostRespawnKilled(uint) {}
    void hostRespawnCreature(EntityRef) {}
    ActionResult hostEmote(EntityRef c, uint emote)
    {
        log ~= format("emote %s %s", c.entry, emote);
        return ActionResult.ok;
    }
    mixin Recording;
    bool[ulong] dead; /// creatures that are not alive
    uint players = 1;
    uint spawned;     /// summons so far (their spawn numbers)

    uint hostMapId() { return 0; }
    void hostLoadCell(Location) {}
    ActionResult hostMountCreature(EntityRef creature, uint display)
    {
        log ~= format("mount %s %s", creature.entry, display);
        return ActionResult.ok;
    }
    ActionResult hostSetFacing(EntityRef creature, float orientation)
    {
        log ~= format("face %s %.2f", creature.entry, orientation);
        return ActionResult.ok;
    }
    uint hostInstanceId() { return 1; }
    void hostChannelRitual(EntityRef player, EntityRef object) {}
    long hostUnixTime() { return 0; }
    uint hostOutdoorPvpState(uint) { return 0; }
    bool hostCreatureFighting(EntityRef) { return false; }
    ActionResult hostDoor(EntityRef door, bool open)
    {
        log ~= format("door %s %s", door.entry, open ? "open" : "closed");
        return ActionResult.ok;
    }
    ActionResult hostStartElevator(EntityRef elevator)
    {
        log ~= format("start elevator %s", elevator.entry);
        return ActionResult.ok;
    }
    EntityRef hostCreateShip(uint, uint) { return EntityRef.init; }
    bool hostSailShip(EntityRef, uint) { return false; }
    ActionResult hostRemoveShip(EntityRef) { return ActionResult.notHere; }
    EntityRef[] hostDeckCrew(EntityRef, const(uint)[]) { return null; }
    EntityRef hostSummonOnDeck(EntityRef, uint, Location) { return EntityRef.init; }
    ActionResult hostLandOnDeck(EntityRef, EntityRef, Location) { return ActionResult.notHere; }
    bool hostDeckPosition(EntityRef, Location, out Location) { return false; }
    ActionResult hostTeleportToSpellDestination(EntityRef, uint) { return ActionResult.notHere; }
    ActionResult hostSignal(EntityRef to, uint id, int value)
    {
        log ~= format("signal %s %s %s", to.entry, tagName(id), value);
        return ActionResult.ok;
    }
    uint hostPlayerCount() { return players; }
    void hostLog(string) {}
    void hostSignalObjects(uint, uint, int) {}
    void hostStartTimedAchievements(uint event) { log ~= format("achievement event %s", event); }
    EntityRef hostSummon(uint entry, Location, uint, EntityRef)
    {
        log ~= format("summon %s", entry);
        return creatureRef(entry, 1000 + ++spawned);
    }
    EntityRef hostSummonPhased(uint entry, Location at, uint, uint despawnMs, EntityRef attack)
    {
        return hostSummon(entry, at, despawnMs, attack);
    }
    ActionResult hostSay(EntityRef speaker, int entry, EntityRef)
    {
        log ~= format("say %s %s", speaker.entry, entry);
        return ActionResult.ok;
    }
    ActionResult hostCast(EntityRef caster, uint spell, EntityRef, bool)
    {
        log ~= format("cast %s %s", caster.entry, spell);
        return ActionResult.ok;
    }
    ActionResult hostSetFaction(EntityRef c, uint faction)
    {
        log ~= format("faction %s %s", c.entry, faction);
        return ActionResult.ok;
    }
    void hostBossFrame(EntityRef, bool, ubyte) {}
    ActionResult hostUnitFlags(EntityRef c, uint flags, bool set)
    {
        log ~= format("flags %s +%x -%x", c.entry, set ? flags : 0, set ? 0 : flags);
        return ActionResult.ok;
    }
    ActionResult hostCreaturePhase(EntityRef c, uint phases)
    {
        log ~= format("phase %s %s", c.entry, phases);
        return ActionResult.ok;
    }
    ActionResult hostAttack(EntityRef c, EntityRef)
    {
        log ~= format("attack %s", c.entry);
        return ActionResult.ok;
    }
    ActionResult hostMoveTo(EntityRef c, Location, uint point, bool)
    {
        log ~= format("move %s %s", c.entry, point);
        return ActionResult.ok;
    }
    ActionResult hostDespawn(EntityRef c, uint)
    {
        log ~= format("despawn %s", c.entry);
        return ActionResult.ok;
    }
    ActionResult hostDefeatCreature(EntityRef creature, EntityRef)
    {
        dead[creature.guid] = true;
        log ~= format("defeat %s", creature.entry);
        return ActionResult.ok;
    }
    bool hostAlive(EntityRef c) { return c && c.guid !in dead; }
    uint hostSpawnObjects(uint entry, uint, Location, float)
    {
        log ~= format("spawn objects %s", entry);
        return 1;
    }
    ActionResult hostObjectFlags(EntityRef o, uint set, uint clear)
    {
        log ~= format("object flags %s +%x -%x", o.entry, set, clear);
        return ActionResult.ok;
    }
    uint hostRandom(uint below) { return 0; }
    ActionResult hostRemoveAura(EntityRef c, uint spell)
    {
        log ~= format("unaura %s %s", c.entry, spell);
        return ActionResult.ok;
    }
    EntityRef fought = EntityRef(7); /// whom every creature fights
    EntityRef hostVictimOf(EntityRef) { return fought; }
    uint hostUnitFlagsOf(EntityRef) { return 0; }
    Location[ulong] places; /// where `locate` finds entities (anything else: at the origin)
    bool hostLocationOf(EntityRef who, out Location at)
    {
        if (auto p = who.guid in places)
            at = *p;
        return true;
    }
    EntityRef hostAnyPlayer() { return players ? EntityRef(7) : EntityRef.init; }
    void hostKillCreditAll(uint entry) { log ~= format("credit %s", entry); }
    void hostCreditSpell(uint spell, EntityRef) { log ~= format("credit spell %s", spell); }
    void hostWorldState(uint state, uint value) { log ~= format("world state %s %s", state, value); }
    ActionResult hostSayText(EntityRef speaker, uint text, EntityRef)
    {
        log ~= format("text %s %s", speaker.entry, text);
        return ActionResult.ok;
    }
    bool hostChangeEntry(EntityRef c, uint entry) { log ~= format("become %s %s", c.entry, entry); return true; }

    ActionResult hostDespawnObject(EntityRef o) { log ~= format("despawn object %s", o.entry); return ActionResult.ok; }
    bool hostRespawnObject(uint, uint) { return false; }
    ActionResult hostUseObject(EntityRef) { return ActionResult.ok; }
    EquippedItemLevels hostEquippedItemLevels() { return EquippedItemLevels.init; }
    bool hostAnyWornItem(scope bool delegate(WornItem) predicate) { return false; }

    size_t hostPlayers(EntityRef[] into)
    {
        if (!players || into.length == 0)
            return 0;
        into[0] = EntityRef(7); // the player of `hostAnyPlayer`
        return 1;
    }
    ActionResult hostZoneCombat(EntityRef) { return ActionResult.ok; }
    EntityRef hostSummonObject(uint, Location, uint) { return EntityRef.init; }
    EntityRef[] near; /// what `creaturesNear` finds (those of the entry asked for)
    size_t hostCreaturesNear(Location, uint entry, float, EntityRef[] into)
    {
        size_t n;
        foreach (c; near)
            if ((!entry || c.entry == entry) && n < into.length)
                into[n++] = c;
        return n;
    }
    bool[ulong] aurasOn; /// creatures `hasAura` finds an aura on (any spell)
    bool hostHasAura(EntityRef c, uint) { return (c.guid in aurasOn) !is null; }
    ActionResult hostWalkPath(EntityRef c, uint path, bool run)
    {
        log ~= format("path %s %s", c.entry, path);
        return ActionResult.ok;
    }

    EntityRef hostSummonOnPath(uint entry, uint path, uint despawnMs, bool run)
    {
        return hostSummon(entry, Location.init, despawnMs, EntityRef.init);
    }
    ActionResult hostZoneYell(uint entry, int text)
    {
        log ~= format("yell %s %s", entry, text);
        return ActionResult.ok;
    }
    void hostWeather(uint type, float grade) { log ~= format("weather %s", type); }
    bool hostHorde(EntityRef player) { return false; }
    bool[uint] events; /// game events on (`hostGameEventActive`)
    uint minute;       /// `hostMinuteOfDay`
    bool hostGameEventActive(uint event) { return (event in events) !is null; }
    uint hostMinuteOfDay() { return minute; }
    EntityRef[ulong] owners; /// who `ownerOf` says owns a creature
    EntityRef hostOwnerOf(EntityRef c) { return owners.get(c.guid, EntityRef.init); }
    EntityRef hostVehicleOf(EntityRef) { return EntityRef.init; }
    int hostResistance(EntityRef, uint) { return 0; }
    ActionResult hostKeepLoaded(EntityRef c, bool on)
    {
        log ~= format("keep loaded %s %s", c.entry, on);
        return ActionResult.ok;
    }
}

/// A game object: see the module documentation.
final class TestObject : GameObjectHost
{
    mixin Recording;
    EntityRef self_;
    QuestProgress[uint] quests;
    EntityRef[uint] nearby;

    this(uint entry)
    {
        self_ = objectRef(entry);
    }

    EntityRef hostSelf() { return self_; }
    void hostDoor(bool open) { log ~= open ? "open" : "close"; }
    void hostSignalDungeon(uint, int) {}
    void hostLog(string) {}
    Location hostObjectLocation() { return Location(1, 2, 3); }
    QuestProgress hostQuestStatus(EntityRef, uint quest) { return quests.get(quest, QuestProgress.none); }
    void hostQuestEvent(EntityRef, uint quest) { log ~= "event " ~ quest.to!string; }
    void hostKillCredit(EntityRef, uint entry) { log ~= "credit " ~ entry.to!string; }
    EntityRef hostSummon(uint entry, Location, uint, EntityRef)
    {
        log ~= "summon " ~ entry.to!string;
        return creatureRef(entry, 100);
    }
    EntityRef hostSummonObject(uint, Location, uint) { return EntityRef.init; }
    EntityRef hostCreatureNearby(uint entry, float) { return nearby.get(entry, EntityRef.init); }
    ActionResult hostObjectSignal(EntityRef to, uint id, int)
    {
        log ~= "signal " ~ to.entry.to!string ~ " " ~ tagName(id);
        return ActionResult.ok;
    }
    EntityRef hostObjectNearby(uint, float) { return EntityRef.init; }
    uint hostRespawnObjectsNear(uint, float, uint) { return 0; }
    ActionResult hostObjectOpen(EntityRef, bool open) { log ~= open ? "open" : "close"; return ActionResult.ok; }
    ActionResult hostObjectFlags(EntityRef, uint flags, bool set)
    {
        log ~= (set ? "flags+ " : "flags- ") ~ flags.to!string;
        return ActionResult.ok;
    }
    ActionResult hostSayAs(EntityRef, uint, EntityRef) { return ActionResult.ok; }
    size_t hostObjectCreaturesNear(uint entry, float, EntityRef[] found)
    {
        if (found.length == 0 || entry !in nearby)
            return 0;
        found[0] = nearby[entry];
        return 1;
    }
    ActionResult hostObjectCastAs(EntityRef caster, uint spell, EntityRef target, bool)
    {
        return hostObjectCast(caster, spell, target);
    }
    ActionResult hostObjectCast(EntityRef, uint spell, EntityRef)
    {
        log ~= "cast " ~ spell.to!string;
        return ActionResult.ok;
    }

    int hostAskDungeon(uint) { return 0; }
    void hostPulseTrap() { log ~= "pulse trap"; }

    bool[uint] items;   /// what the hero carries
    uint minute;        /// the time of day
    uint area;          /// where it stands
    uint randomValue;
    void hostCustomAnim() { log ~= "anim"; }
    ActionResult hostObjectAttack(EntityRef c, EntityRef)
    {
        log ~= "attack " ~ c.entry.to!string;
        return ActionResult.ok;
    }
    ActionResult hostObjectEmote(EntityRef c, uint e) { log ~= "emote " ~ c.entry.to!string; return ActionResult.ok; }
    void hostPlaySound(uint sound, bool music) { log ~= (music ? "music " : "sound ") ~ sound.to!string; }
    ActionResult hostMoveCreature(EntityRef c, Location, uint, bool)
    {
        log ~= "move " ~ c.entry.to!string;
        return ActionResult.ok;
    }
    ActionResult hostSendHome(EntityRef c)
    {
        log ~= "home " ~ c.entry.to!string;
        return ActionResult.ok;
    }
    bool hostHasItem(EntityRef, uint item) { return (item in items) !is null; }
    bool hostHasAura(EntityRef, uint) { return false; }
    uint hostRandom(uint below) { return below ? randomValue % below : 0; }
    uint hostMinuteOfDay() { return minute; }
    uint hostSecondOfDay() { return minute * 60; }
    uint hostAreaId() { return area; }
    ubyte gameEventStage = 1;
    ubyte hostGameEventStage() { return gameEventStage; }
    size_t hostObjectSummonsNear(uint entry, float range, EntityRef[] found)
    {
        return hostObjectCreaturesNear(entry, range, found);
    }
    uint warEffortPhase;        /// the war effort's phase, as heard
    uint hostWarEffortPhase() { return warEffortPhase; }
    void hostWarEffortGong(EntityRef player) { log ~= "gong"; }
    void hostUsedUp() { log ~= "used up"; }
    void hostArtKit(uint kit) { log ~= "art kit " ~ kit.to!string; }
    bool[uint] holidays; /// the holidays on (`hostGameEventActive`)
    bool hostGameEventActive(uint id, bool) { return (id in holidays) !is null; }
    void hostAuraAround(uint spell) { log ~= "aura around " ~ spell.to!string; }
    void hostMaintainAuraAround(bool active) { log ~= format("maintain aura %s", active); }
    RuleBook hostObjectRules() { return null; }

    void hostPlayMusicBySide(uint alliance, uint horde)
    {
        log ~= "music " ~ alliance.to!string ~ " " ~ horde.to!string;
    }
    ActionResult hostZoneNotice(uint text)
    {
        log ~= "notice " ~ text.to!string;
        return ActionResult.ok;
    }
    void hostSendGossip(EntityRef, uint text, const(MenuOption)[] options)
    {
        log ~= "gossip " ~ text.to!string ~ " " ~ options.length.to!string;
    }
}

/// A game object script of `Module` on a fake one, and the means to drive it.
struct DrivenObject(alias Module)
{
    ScriptRuntime runtime;
    ScriptHandle handle;
    TestObject host;

    this(string name, uint entry)
    {
        runtime = ScriptRuntime.of!Module();
        host = new TestObject(entry);
        handle = runtime.create(ScriptKind.gameObject, name);
        assert(handle, name ~ " is not served");
    }

    /// Raises `event`; whether the script consumed it.
    bool raise(E)(E event)
    {
        auto it = GameObjectContext(host);
        runtime.raise(handle, it, event);
        return it.consumed;
    }

    /// `ms` milliseconds pass, in ticks of 100.
    void run(int ms)
    {
        auto it = GameObjectContext(host);
        for (; ms > 0; ms -= 100)
            runtime.tick(handle, it, 100);
    }

    /// Whether it still has something to do.
    @property bool busy()
    {
        return runtime.busy(handle);
    }
}

/// `hero` uses game object script `name` of `Module` on `host`; whether the script consumed the use.
bool use(alias Module)(string name, TestObject host)
{
    auto runtime = ScriptRuntime.of!Module();
    auto h = runtime.create(ScriptKind.gameObject, name);
    assert(h, name ~ " is not served");
    auto it = GameObjectContext(host);
    runtime.raise(h, it, ObjectUsed(hero));
    return it.consumed;
}

/// A script of module `M` with its fake, run as the server runs it (through a `ScriptRuntime`).
struct Running(alias M, Host, Context)
{
    ScriptRuntime runtime;
    ScriptHandle handle;
    Host host;

    /// Raises `event`; whether a handler consumed it (for contexts that can be).
    bool raise(E)(E event)
    {
        auto context = Context(host);
        runtime.raise(handle, context, event);
        static if (__traits(hasMember, Context, "consumed"))
            return context.consumed;
        else
            return false;
    }

    /// `ms` milliseconds pass, in steps of a quarter second.
    void run(int ms)
    {
        for (int left = ms; left > 0; left -= 250)
        {
            auto context = Context(host);
            runtime.tick(handle, context, left < 250 ? left : 250);
        }
    }

    /// Its state, as saved.
    S state(S)()
    {
        import dmangos.bytes : ByteReader, ByteWriter;
        import dmangos.scripting.state : loadScript;

        ByteWriter w;
        runtime.save(handle, w);
        S s;
        auto r = ByteReader(w.data);
        assert(loadScript(s, r));
        return s;
    }
}

/// Dungeon script `name` of module `M`, on a fake copy.
Running!(M, TestInstance, InstanceContext) runInstance(alias M)(string name)
{
    Running!(M, TestInstance, InstanceContext) r;
    r.runtime = ScriptRuntime.of!M();
    r.handle = r.runtime.create(ScriptKind.instance, name);
    assert(r.handle, "no dungeon script " ~ name);
    r.host = new TestInstance;
    return r;
}

/// Creature script `name` of module `M`, on a fake creature of `entry`: it fights a player, who has no quest, and has no
/// path.
Running!(M, TestCreature, CreatureContext) runCreature(alias M)(string name, uint entry = 1)
{
    Running!(M, TestCreature, CreatureContext) r;
    r.runtime = ScriptRuntime.of!M();
    r.handle = r.runtime.create(ScriptKind.creature, name);
    assert(r.handle, "no creature script " ~ name);
    r.host = new TestCreature(entry, 0);
    r.host.progress = QuestProgress.none;
    r.host.victim = playerRef;
    r.host.here = Location.init;
    r.host.firstSummon = 100;
    r.host.allLocated = true; // (at its own place)
    return r;
}
