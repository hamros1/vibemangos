/**
 * Fakes for the dungeon scripts' unit tests: a creature and a dungeon copy that write down what
 * their scripts asked of them, in words a test can look for ("door 21099 open", "cast 8283"), and
 * runtimes built from one script module.
 */
module dmangos.content.testing;

version (unittest):

import std.algorithm.searching : canFind;
import std.format : format;

import dmangos.scripting;
import dmangos.scripting.rulebook : RuleBook;
import dmangos.scripting.registry : ScriptHandle, ScriptKind, ScriptRuntime;

/// A creature of `entry` (spawn `spawn`), as a guid names it.
EntityRef creatureRef(uint entry, uint spawn = 1)
{
    return EntityRef(0xF130UL << 48 | ulong(entry) << 24 | spawn);
}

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

/// What a fake did, and whether it did a thing.
mixin template Recording()
{
    string[] did;

    /// Whether it did `what` (exactly), since the last `forget`.
    bool done(string what) const
    {
        return did.canFind(what);
    }

    /// How many times it did `what`.
    size_t times(string what) const
    {
        size_t n;
        foreach (d; did)
            n += d == what;
        return n;
    }

    /// Starts afresh.
    void forget()
    {
        did = null;
    }
}

/// A creature: see the module documentation.
final class TestCreature : CreatureHost
{
    mixin Recording;
    EntityRef me, victim;
    uint health = 100;
    bool fighting, walking;
    Location at;
    float distance = 5;
    bool othersAlive = true;
    Waypoint[] path;
    EntityRef nearby;     /// what `creatureNearby` finds
    uint randomValue;     /// what `random` answers (below its bound)
    QuestProgress progress;

    this(uint entry = 1)
    {
        me = creatureRef(entry);
        victim = playerRef();
    }

    EntityRef hostSelf() { return me; }
    EntityRef hostVictim() { return victim; }
    EntityRef hostVehicleOf(EntityRef) { return EntityRef.init; }
    EntityRef hostPassengerIn(EntityRef, ubyte) { return EntityRef.init; }
    ActionResult hostRefillVehicleAccessories(EntityRef) { return ActionResult.notHere; }
    ActionResult hostMoveVehicleAccessory(EntityRef, ubyte, ubyte) { return ActionResult.notHere; }
    ActionResult hostBoardVehicle(EntityRef, int) { return ActionResult.notHere; }
    ActionResult hostLeaveVehicle(EntityRef) { return ActionResult.notHere; }
    void hostTemplateLetter(EntityRef, uint, uint) {}
    ubyte hostRaceOfPlayer(EntityRef) { return 0; }
    bool hostInWater() { return false; }
    ActionResult hostSetOwnHealth(uint) { return ActionResult.notHere; }
    uint hostOwnMaxHealth() { return 100; }
    void hostSuppressBodyLoot() {}
    uint hostHealthPercent() { return health; }
    bool hostInCombat() { return fighting; }
    bool heroicCopy; /// `hostHeroic`
    uint enemiesPassing; /// `hostEnemiesMeeting`'s answer
    bool hostHeroic() { return heroicCopy; }
    bool hostUnitTest(EntityRef who, uint variable, uint op, int value) { return true; }
    uint hostEnemiesMeeting(uint variable, uint op, int value) { return enemiesPassing; }
    Location hostLocation() { return at; }
    uint hostHealthPercentOf(EntityRef) { return 100; }
    uint hostHealthOf(EntityRef) { return 0; }
    bool hostInMeleeReach(EntityRef) { return false; }
    ActionResult hostCast(uint spell, EntityRef target, bool)
    {
        did ~= format("cast %s", spell);
        return ActionResult.ok;
    }
    ActionResult hostSay(int entry, EntityRef) { did ~= format("say %s", entry); return ActionResult.ok; }
    void hostEquip(uint a, uint b, uint c) { did ~= format("equip %s %s %s", a, b, c); }
    void hostRestoreEquipment() { did ~= "restore equipment"; }
    void hostStandState(StandState s) { did ~= format("stand %s", s); }
    void hostCombatMovement(bool on) { did ~= format("combat movement %s", on); }
    void hostRangedMode(bool on, float distance) { did ~= format("ranged mode %s %s", on, distance); }
    void hostMeleeSchool(uint school) { did ~= format("melee school %s", school); }
    ActionResult hostInterruptOther(EntityRef who) { did ~= format("interrupt %s", who.guid); return ActionResult.ok; }
    void hostFaceAngle(float facing) { did ~= format("face angle %.2f", facing); }
    void hostHoldFacing(bool on) { did ~= format("hold facing %s", on); }
    void hostSchoolImmunity(uint mask, bool on) { did ~= format("school immunity %s %s", mask, on); }
    void hostTauntImmunity(bool on) { did ~= format("taunt immunity %s", on); }
    void hostMelee(bool on) { did ~= format("melee %s", on); }
    EntityRef hostSummon(uint entry, Location, uint, EntityRef)
    {
        did ~= format("summon %s", entry);
        return creatureRef(entry, cast(uint) did.length + 100);
    }
    void hostDespawn(uint) { did ~= "despawn"; }
    ActionResult hostSignal(EntityRef to, uint id, int value)
    {
        did ~= format("signal %s %s", tagName(id), value);
        return ActionResult.ok;
    }
    void hostSignalDungeon(uint id, int value) { did ~= format("dungeon %s %s", tagName(id), value); }
    void hostLog(string) {}
    void hostMoveTo(Location, uint point, bool) { did ~= format("move %s", point); walking = true; }
    bool hostMoving() { return walking; }
    bool hostWaypoint(size_t i, out Waypoint w)
    {
        if (i >= path.length)
            return false;
        w = path[i];
        return true;
    }
    size_t hostWaypointCount() { return path.length; }
    float hostDistanceTo(EntityRef) { return distance; }
    bool hostAlive(EntityRef) { return othersAlive; }
    void hostQuestEvent(EntityRef, uint quest) { did ~= format("quest event %s", quest); }
    void hostFailQuest(EntityRef, uint quest) { did ~= format("quest failed %s", quest); }
    void hostNpcFlags(uint flags) { did ~= format("npc flags %s", flags); }
    void hostRestoreNpcFlags() { did ~= "restore npc flags"; }
    void hostGossipMenu(EntityRef, uint menu) { did ~= format("gossip menu %s", menu); }
    void hostCloseGossip(EntityRef) { did ~= "close gossip"; }
    uint hostRandom(uint below) { return below ? randomValue % below : 0; }
    QuestProgress hostQuestStatus(EntityRef, uint) { return progress; }
    EntityRef hostRandomTarget() { return victim; }
    ActionResult hostSayBroadcast(EntityRef, uint text, EntityRef)
    {
        did ~= format("text %s", text);
        return ActionResult.ok;
    }
    void hostEmote(uint emote) { did ~= format("emote %s", emote); }
    EntityRef hostCreatureNearby(uint, float) { return nearby; }
    ActionResult hostDespawnOther(EntityRef c, uint) { did ~= format("despawn %s", c.entry); return ActionResult.ok; }
    void hostSendGossip(EntityRef, uint, const(MenuOption)[] options, bool)
    {
        did ~= format("gossip %s", options.length);
    }
    void hostSetFaction(uint faction) { did ~= format("faction %s", faction); }
    void hostUnitFlags(uint flags, bool set) { did ~= format("flags +%x -%x", set ? flags : 0, set ? 0 : flags); }
    ActionResult hostAttackBy(EntityRef attacker, EntityRef target)
    {
        did ~= attacker == me ? "attack" : format("attack %s", attacker.entry);
        return ActionResult.ok;
    }
    ActionResult hostRemoveAura(EntityRef who, uint spell)
    {
        did ~= who == me ? format("unaura %s", spell) : format("unaura %s %s", who.entry, spell);
        return ActionResult.ok;
    }
    ActionResult hostRemoveOwnAura(EntityRef who, uint spell) { return hostRemoveAura(who, spell); }
    void hostReactState(Reaction) {}
    void hostEvade() { did ~= "evade"; }
    ActionResult hostMoveOther(EntityRef c, Location, uint point, bool)
    {
        did ~= format("move %s %s", c.entry, point);
        return ActionResult.ok;
    }
    void hostFace(EntityRef) {}
    void hostSheath(Sheath) {}
    void hostMount(uint) {}
    void hostAttackTimePercent(uint percent) { did ~= format("attack time %s", percent); }
    int mana = -1, maxMana = -1; /// its mana and most mana (-1: none)
    int hostPowerOf(EntityRef, ubyte power) { return power == 0 ? mana : -1; }
    int hostMaxPowerOf(EntityRef, ubyte power) { return power == 0 ? maxMana : -1; }
    ActionResult hostSetPowerOf(EntityRef, ubyte power, int value)
    {
        if (power != 0 || maxMana < 0)
            return ActionResult.notAllowed;
        mana = value;
        return ActionResult.ok;
    }
    void hostDie() { did ~= "die"; }
    void hostDieBeaten() { did ~= "die"; }
    EntityRef hostObjectNearby(uint, float) { return EntityRef.init; }
    uint hostRespawnObjectsNear(uint, float, uint) { return 0; }
    ActionResult hostUseObject(EntityRef) { return ActionResult.ok; }
    bool hostHasAuraType(EntityRef, uint, uint) { return false; }
    bool hostHasAura(EntityRef, uint) { return false; }
    uint hostAuraStacks(EntityRef, uint) { return 0; }
    ActionResult hostSayOther(EntityRef speaker, int entry, EntityRef)
    {
        did ~= format("say %s %s", speaker.entry, entry);
        return ActionResult.ok;
    }
    void hostMovementScript(uint) {}
    void hostRelay(int, EntityRef) {}
    void hostFollow(EntityRef, float, float) { did ~= "follow"; }
    void hostDeathPrevention(bool on) { did ~= format("death prevention %s", on); }
    EntityRef hostPlayerNearby(float) { return victim; }
    bool hostSpellDestination(uint, out Location) { return false; }
    bool hostLocationOf(EntityRef, out Location where) { where = at; return true; }
    ActionResult hostFactionOf(EntityRef c, uint f)
    {
        did ~= format("faction %s %s", c.entry, f);
        return ActionResult.ok;
    }
    ActionResult hostStandStateOf(EntityRef, StandState) { return ActionResult.ok; }
    ActionResult hostWalkPathOf(EntityRef, uint, bool) { return ActionResult.ok; }
    ActionResult hostFollowOf(EntityRef, EntityRef, float, float) { return ActionResult.ok; }
    size_t hostPlayersNearby(float, EntityRef[]) { return 0; }
    void hostWalkTablePath(uint, bool) {}
    void hostWalkScriptPath(uint, bool) {}
    void hostWander(float) {}
    ActionResult hostYellToZone(EntityRef, uint) { return ActionResult.ok; }
    uint hostAreaId() { return 0; }
    ActionResult hostWalkPathFrom(EntityRef, uint, uint, bool) { return ActionResult.ok; }
    ActionResult hostPausePathOf(EntityRef, bool) { return ActionResult.ok; }
    ActionResult hostUnitFlagsOf(EntityRef c, uint flags, bool set)
    {
        did ~= format("flags %s +%x -%x", c.entry, set ? flags : 0, set ? 0 : flags);
        return ActionResult.ok;
    }
    ActionResult hostCastAs(EntityRef c, uint spell, EntityRef, bool)
    {
        did ~= format("cast %s %s", c.entry, spell);
        return ActionResult.ok;
    }
    ActionResult hostObjectUsable(EntityRef, bool) { return ActionResult.ok; }
    uint hostEntryOf(EntityRef who) { return who.entry; }
    void hostGroupQuestEvent(EntityRef, uint quest) { did ~= format("quest event %s", quest); }
    bool hostGroupNear(EntityRef, float) { return false; }
    EntityRef hostOwnerOfUnit(EntityRef) { return EntityRef.init; }
    void hostEmoteState(uint emote) { did ~= format("emote state %s", emote); }
    void hostPlaySound(uint sound, bool music) { did ~= format("sound %s %s", sound, music); }
    void hostNoThreat(bool on) { did ~= format("no threat %s", on); }
    void hostScriptedCharm(bool on) { did ~= format("scripted charm %s", on); }
    size_t hostCreaturesNearby(uint, float, EntityRef[]) { return 0; }
    EntityRef hostOwner() { return EntityRef.init; }
    uint hostItemCount(EntityRef, uint) { return 0; }
    uint hostGiveItem(EntityRef, uint, uint) { return 0; }
    uint hostTakeItem(EntityRef, uint, uint) { return 0; }
    bool hostChangeEntry(uint entry) { did ~= format("become %s", entry); return true; }
    void hostKillCredit(EntityRef, uint entry) { did ~= format("credit %s", entry); }

    int hostAskDungeon(uint) { return 0; }
    EntityRef hostSelectTarget(Pick, uint, uint) { return EntityRef.init; }
    size_t hostThreatList(EntityRef[]) { return 0; }
    ActionResult hostModifyThreat(EntityRef, int) { return ActionResult.ok; }
    size_t hostPlayersNear(float, EntityRef[]) { return 0; }
    void hostTeleport(Location) {}
    void hostZoneCombat() {}
    void hostHoldCombat(bool) {}
    bool hostCasting() { return false; }
    void hostInterrupt() {}
    void hostFlying(bool) {}
    void hostDisplay(uint) {}
    void hostArmor(uint) {}
    void hostFixate(EntityRef) {}
    ActionResult hostAddThreatOf(EntityRef, EntityRef, float) { return ActionResult.notHere; }
    ActionResult hostCastCustomBy(EntityRef, uint, EntityRef, int[3], ubyte) { return ActionResult.notHere; }
    void hostSetHealthPercent(EntityRef, uint) {}
    void hostRooted(bool) {}
    void hostAddThreat(EntityRef, float) {}
    void hostMoveNow(Location, uint, bool) {}
    void hostPauseSpellList(bool) {}
    void hostSpellList(uint) {}
    ubyte hostClassOf(EntityRef) { return 0; }

    ActionResult hostTeleportPlayer(EntityRef who, Location)
    {
        did ~= format("teleport %s", who.guid);
        return ActionResult.ok;
    }
    ActionResult hostMovementScriptOf(EntityRef, uint) { return ActionResult.ok; }
    float hostThreatOf(EntityRef) { return 0; }

    uint hostLevelOf(EntityRef) { return 0; }
    uint hostSkillOf(EntityRef, uint) { return 0; }
    bool hostKnowsSpell(EntityRef, uint) { return false; }
    Standing hostStandingOf(EntityRef, uint) { return Standing.neutral; }
    bool hostWearsItemNeeding(EntityRef, uint) { return false; }
    bool hostTakeMoney(EntityRef, uint) { return false; }
    void hostUnlearnSpell(EntityRef, uint) {}
    void hostOpenWindow(EntityRef, NpcWindow) {}
    void hostZoneUnderAttack(EntityRef) {}
    void hostWalkPath(uint pathId, bool run) {}
    ActionResult hostSendHome(EntityRef) { return ActionResult.ok; }
    ActionResult hostSendAiEvent(EntityRef, uint) { return ActionResult.ok; }
    bool hostObjectActive(EntityRef) { return false; }
    void hostPlaceObject(uint, Location, uint) {}
    ActionResult hostResetObject(EntityRef) { return ActionResult.ok; }
    void hostWarEffortHandIn(uint, uint) {}
    void hostWarEffortColossus(uint) {}
    void hostSunsReachHandIn(uint, uint) {}
    void hostLearnTitle(EntityRef, uint) {}
    void hostGroupKillCredit(EntityRef, uint) {}
    void hostGroupFailQuest(EntityRef, uint) {}
    ActionResult hostFaceAngleOf(EntityRef, float) { return ActionResult.ok; }
    bool hostTableWaypoint(uint, size_t, out Waypoint) { return false; }
    size_t hostTableWaypointCount(uint) { return 0; }
    void hostWalkTablePathFrom(uint, uint, bool) {}
    size_t hostObjectsNearby(uint, float, EntityRef[]) { return 0; }
    ActionResult hostUseUpObject(EntityRef) { return ActionResult.ok; }
    ActionResult hostEmoteOf(EntityRef, uint) { return ActionResult.ok; }
    ActionResult hostEvadeOf(EntityRef) { return ActionResult.ok; }
    bool hostGameEventActive(uint, bool) { return false; }
    ubyte hostGender() { return 0; }
    ActionResult hostWhisper(uint text, EntityRef) { did ~= format("whisper %s", text); return ActionResult.ok; }
    void hostWintergraspKill(EntityRef) { did ~= "wintergrasp kill"; }
    RuleBook hostRules() { return null; }
    EntityRef hostWoundedFriend(float, uint) { return EntityRef.init; }
    EntityRef hostNearestUnit(float, bool, bool) { return EntityRef.init; }
    void hostEvadeHome() {}
    uint hostTemplateNpcFlags() { return 0; }
    void hostCallForHelp(float) {}
    bool hostFlee() { return false; }
    void hostNoticePlayers(EntityRef) {}
    void hostPhasesOf(EntityRef, uint) {}
    void hostHealthRegeneration(bool) {}
    void hostCorpseSeconds(uint) {}
    void hostBossFrame(bool, ubyte) {}
}

/// A dungeon copy: see the module documentation.
final class TestInstance : InstanceHost
{
    ActionResult hostBuilding(EntityRef, DestructionState) { return ActionResult.ok; }
    ActionResult hostPlayMovie(EntityRef, uint) { return ActionResult.ok; }
    bool hostAllPlacementsKilled(uint) { return false; }
    bool hostEntryKilled(uint) { return false; }
    bool hostKilled(EntityRef creature) { return (creature.guid in dead) !is null; }
    void hostStartDatabaseEvent(uint event, EntityRef, EntityRef) { did ~= format("event %s", event); }
    void hostRespawnKilled(uint) {}
    void hostRespawnCreature(EntityRef) {}
    ActionResult hostEmote(EntityRef c, uint emote)
    {
        did ~= format("emote %s %s", c.entry, emote);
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
        did ~= format("mount %s %s", creature.entry, display);
        return ActionResult.ok;
    }
    ActionResult hostSetFacing(EntityRef creature, float orientation)
    {
        did ~= format("face %s %.2f", creature.entry, orientation);
        return ActionResult.ok;
    }
    uint hostInstanceId() { return 1; }
    long hostUnixTime() { return 0; }
    ActionResult hostDoor(EntityRef door, bool open)
    {
        did ~= format("door %s %s", door.entry, open ? "open" : "closed");
        return ActionResult.ok;
    }
    ActionResult hostStartElevator(EntityRef elevator)
    {
        did ~= format("start elevator %s", elevator.entry);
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
        did ~= format("signal %s %s %s", to.entry, tagName(id), value);
        return ActionResult.ok;
    }
    uint hostPlayerCount() { return players; }
    void hostLog(string) {}
    void hostSignalObjects(uint, uint, int) {}
    void hostStartTimedAchievements(uint event) { did ~= format("achievement event %s", event); }
    EntityRef hostSummon(uint entry, Location, uint, EntityRef)
    {
        did ~= format("summon %s", entry);
        return creatureRef(entry, 1000 + ++spawned);
    }
    EntityRef hostSummonPhased(uint entry, Location at, uint, uint despawnMs, EntityRef attack)
    {
        return hostSummon(entry, at, despawnMs, attack);
    }
    ActionResult hostSay(EntityRef speaker, int entry, EntityRef)
    {
        did ~= format("say %s %s", speaker.entry, entry);
        return ActionResult.ok;
    }
    ActionResult hostCast(EntityRef caster, uint spell, EntityRef, bool)
    {
        did ~= format("cast %s %s", caster.entry, spell);
        return ActionResult.ok;
    }
    ActionResult hostSetFaction(EntityRef c, uint faction)
    {
        did ~= format("faction %s %s", c.entry, faction);
        return ActionResult.ok;
    }
    void hostBossFrame(EntityRef, bool, ubyte) {}
    ActionResult hostUnitFlags(EntityRef c, uint flags, bool set)
    {
        did ~= format("flags %s +%x -%x", c.entry, set ? flags : 0, set ? 0 : flags);
        return ActionResult.ok;
    }
    ActionResult hostCreaturePhase(EntityRef c, uint phases)
    {
        did ~= format("phase %s %s", c.entry, phases);
        return ActionResult.ok;
    }
    ActionResult hostAttack(EntityRef c, EntityRef)
    {
        did ~= format("attack %s", c.entry);
        return ActionResult.ok;
    }
    ActionResult hostMoveTo(EntityRef c, Location, uint point, bool)
    {
        did ~= format("move %s %s", c.entry, point);
        return ActionResult.ok;
    }
    ActionResult hostDespawn(EntityRef c, uint)
    {
        did ~= format("despawn %s", c.entry);
        return ActionResult.ok;
    }
    ActionResult hostDefeatCreature(EntityRef creature, EntityRef)
    {
        dead[creature.guid] = true;
        did ~= format("defeat %s", creature.entry);
        return ActionResult.ok;
    }
    bool hostAlive(EntityRef c) { return c && c.guid !in dead; }
    uint hostSpawnObjects(uint entry, uint, Location, float)
    {
        did ~= format("spawn objects %s", entry);
        return 1;
    }
    ActionResult hostObjectFlags(EntityRef o, uint set, uint clear)
    {
        did ~= format("object flags %s +%x -%x", o.entry, set, clear);
        return ActionResult.ok;
    }
    uint hostRandom(uint below) { return 0; }
    ActionResult hostRemoveAura(EntityRef c, uint spell)
    {
        did ~= format("unaura %s %s", c.entry, spell);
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
    void hostKillCreditAll(uint entry) { did ~= format("credit %s", entry); }
    void hostCreditSpell(uint spell, EntityRef) { did ~= format("credit spell %s", spell); }
    void hostWorldState(uint state, uint value) { did ~= format("world state %s %s", state, value); }
    ActionResult hostSayText(EntityRef speaker, uint text, EntityRef)
    {
        did ~= format("text %s %s", speaker.entry, text);
        return ActionResult.ok;
    }
    bool hostChangeEntry(EntityRef c, uint entry) { did ~= format("become %s %s", c.entry, entry); return true; }

    ActionResult hostDespawnObject(EntityRef o) { did ~= format("despawn object %s", o.entry); return ActionResult.ok; }
    bool hostRespawnObject(uint, uint) { return false; }
    ActionResult hostUseObject(EntityRef) { return ActionResult.ok; }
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
        did ~= format("path %s %s", c.entry, path);
        return ActionResult.ok;
    }
    ActionResult hostZoneYell(uint entry, int text)
    {
        did ~= format("yell %s %s", entry, text);
        return ActionResult.ok;
    }
    void hostWeather(uint type, float grade) { did ~= format("weather %s", type); }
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
        did ~= format("keep loaded %s %s", c.entry, on);
        return ActionResult.ok;
    }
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

/// Creature script `name` of module `M`, on a fake creature of `entry`.
Running!(M, TestCreature, CreatureContext) runCreature(alias M)(string name, uint entry = 1)
{
    Running!(M, TestCreature, CreatureContext) r;
    r.runtime = ScriptRuntime.of!M();
    r.handle = r.runtime.create(ScriptKind.creature, name);
    assert(r.handle, "no creature script " ~ name);
    r.host = new TestCreature(entry);
    return r;
}
