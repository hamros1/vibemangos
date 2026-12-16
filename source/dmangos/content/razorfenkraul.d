/**
 * Razorfen Kraul (map 47): the ward around Agathelos, which falls when the last Death's Head Ward
 * Keeper dies (and stays down for the copy's life), Willix the Importer, who is escorted out of
 * the kraul for "Willix the Importer" (quest 1144), two Raging Agamar charging him twice on the way,
 * the Snufflenose Gopher, who digs up the Blueleaf Tubers near it when commanded ("Blueleaf
 * Tubers", quest 1221), and Left for Dead.
 */
module dmangos.content.razorfenkraul;

import dmangos.scripting;

/// Creatures and objects of the kraul.
enum : uint
{
    wardKeeper = 4625,
    willix = 4508,
    ragingAgamar = 4514,
    snufflenoseGopher = 4781,
    agathelosWard = 21_099,
    blueleafTuber = 20_920,
}

/// What the kraul remembers: whether the ward is down (`instance.data`).
@instance("instance_razorfen_kraul")
struct RazorfenKraul
{
    bool wardDown;
    Pack!8 keepers;               /// the keepers, as they load; the last one's death drops the ward
    @transient EntityRef ward;

    void on(ref InstanceContext kraul, const ref ObjectLoaded e)
    {
        if (e.object.entry == agathelosWard)
        {
            ward = e.object;
            if (wardDown)
                kraul.door(e.object, true);
        }
    }

    void on(ref InstanceContext kraul, const ref CreatureLoaded e)
    {
        if (e.creature.entry == wardKeeper)
            keepers.add(e.creature);
    }

    struct Signals

    {

        enum Tag gopherSniffs = tag!"razorfenkraul.razorfen_kraul.gopher_sniffs";

    }

    /// The gopher, commanded, digs up the tubers around it (they go again after five minutes).
    void on(ref InstanceContext kraul, const ref Signal e)
    {
        Location at;
        if (e.id == Signals.gopherSniffs && e.from && kraul.locationOf(e.from, at))
            kraul.spawnObjects(blueleafTuber, 300, at, 20);
    }

    void on(ref InstanceContext kraul, const ref CreatureDied e)
    {
        if (e.creature.entry != wardKeeper || wardDown)
            return;
        keepers.died(e.creature);
        if (keepers.allDead)
        {
            wardDown = true;
            kraul.log("the last ward keeper fell: Agathelos's ward is down");
            if (ward)
                kraul.door(ward, true);
        }
    }
}

/// `FactionTemplate`s an escorted creature takes (`FACTION_ESCORT_*`).
enum : uint
{
    escortNeutralPassive = 113,
    escortNeutralActive = 250,
}

/// Willix the Importer: see the module documentation.
@creature("npc_willix_the_importer")
struct Willix
{
    enum uint quest = 1144;
    enum : int
    {
        sayReady = -1_047_000, say1 = -1_047_001, say2 = -1_047_002, say3 = -1_047_003, say4 = -1_047_004,
        say5 = -1_047_005, say6 = -1_047_006, say7 = -1_047_007, sayEnd = -1_047_008, sayAggro1 = -1_047_009,
    }

    /// Where the boars come from: two on the path, two at its end.
    static immutable Location[4] boars = [
        Location(2151.420f, 1733.18f, 52.10f), Location(2144.463f, 1726.89f, 51.93f),
        Location(1956.433f, 1597.97f, 81.75f), Location(1958.971f, 1599.01f, 81.44f),
    ];

    enum uint restPoint = 45; /// where he rests out of the kraul (from 0)

    enum Step : ubyte { watch }
    Schedule!Step steps;
    Escort escort;
    Location home; /// where he set off from

    void on(ref CreatureContext me, const ref QuestAccepted e)
    {
        if (e.quest != quest || escort.active)
            return;
        home = me.location;
        escort.start(me, e.player, quest);
        steps.every(Step.watch, 1.seconds);
        me.say(sayReady, e.player);
        me.setFaction(escortNeutralPassive);
    }

    /// Left alone on the way, he is back where he may be asked again.
    void on(ref CreatureContext me, Step step)
    {
        if (escort.active || me.inCombat)
            return;
        steps.clear();
        if (escort.point >= restPoint)
            return;
        me.setFaction(0);
        me.teleport(home);
        me.sendHome();
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        const pick = me.random(7); // not always said
        if (pick < 4)
            me.say(sayAggro1 - cast(int) pick, e.enemy);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        // The database's points count from 1.
        switch (escort.reached(me, e) + 1)
        {
        case 3: me.say(say1); break;
        case 7: me.say(say2); break;
        case 10: me.say(say3); break;
        case 15:
            me.say(say4);
            me.summon(ragingAgamar, boars[0], 25_000, me.self);
            me.summon(ragingAgamar, boars[1], 25_000, me.self);
            break;
        case 26: me.say(say5); break;
        case 34: me.say(say6); break;
        case 45:
            me.say(say7);
            me.summon(ragingAgamar, boars[2], 25_000, me.self);
            me.summon(ragingAgamar, boars[3], 25_000, me.self);
            break;
        case 46:
            me.say(sayEnd);
            me.groupQuestEvent(escort.player, quest);
            escort.paused = true; // he rests here, a quest giver again
            me.restoreNpcFlags();
            break;
        default:
            break;
        }
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        escort.fail(me);
        steps.clear();
    }

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.setFaction(0);
    }
}

/// The Snufflenose Gopher: its owner's Snufflenose Command sets it sniffing out the tubers nearby.
@creature("npc_snufflenose_gopher")
struct SnufflenoseGopher
{
    enum uint snufflenoseCommand = 8283;

    void on(ref CreatureContext me, const ref SpellHit e)
    {
        if (e.spell == snufflenoseCommand)
            me.signalDungeon(RazorfenKraul.Signals.gopherSniffs);
    }
}

/// Left for Dead: who is struck by it falls as if dead (its second spell, cast on the target).
@spell("spell_left_for_dead")
struct LeftForDead
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.target)
            it.castSpell(e.target, 8359, e.target);
    }
}

unittest
{
    import dmangos.content.testing;

    alias self = dmangos.content.razorfenkraul;
    auto kraul = runInstance!self("instance_razorfen_kraul");
    kraul.raise(ObjectLoaded(objectRef(agathelosWard)));
    kraul.raise(CreatureLoaded(creatureRef(wardKeeper, 1)));
    kraul.raise(CreatureLoaded(creatureRef(wardKeeper, 2)));
    kraul.raise(CreatureDied(creatureRef(wardKeeper, 1)));
    assert(!kraul.host.done("door 21099 open"), "one keeper still stands");
    kraul.raise(CreatureDied(creatureRef(wardKeeper, 2)));
    assert(kraul.host.done("door 21099 open"));
    // A restart: the ward loads down.
    kraul.host.forget();
    kraul.raise(ObjectLoaded(objectRef(agathelosWard)));
    assert(kraul.host.done("door 21099 open") && kraul.state!RazorfenKraul.wardDown);

    auto willix = runCreature!self("npc_willix_the_importer", self.willix);
    foreach (i; 0 .. 47)
        willix.host.path ~= Waypoint(Location(i, 0, 0));
    willix.raise(QuestAccepted(playerRef, Willix.quest));
    assert(willix.host.done("faction 113") && willix.host.done("move 0"));
    foreach (point; 0 .. 46)
    {
        willix.host.walking = false;
        willix.raise(MovementDone(point));
        willix.run(250);
    }
    assert(willix.host.times("summon 4514") == 4 && willix.host.done("quest event 1144"));
    assert(!willix.host.done("move 46"), "he rests at the end");
    willix.host.distance = 200;
    willix.run(3000);
    assert(!willix.host.done("faction 0"), "left there, he stays");

    auto lost = runCreature!self("npc_willix_the_importer", self.willix);
    foreach (i; 0 .. 47)
        lost.host.path ~= Waypoint(Location(i, 0, 0));
    lost.raise(QuestAccepted(playerRef, Willix.quest));
    lost.host.distance = 200;
    lost.run(3000);
    assert(lost.host.done("quest failed 1144") && lost.host.done("faction 0"), "left on the way, he goes back");
}
