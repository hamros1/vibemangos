/**
 * Netherstorm: the manaforges' emergency shutdown (B'naar 10299/10329, Coruu 10321/10330, Duro 10322/10338, Ara
 * 10323/10365); Commander Dawnforge's orders and Pathaleon's image ("Information Gathering", 10198); Maxx A. Million's
 * walk ("Mark V is Alive!", 10191); Zeppit's warp chaser blood ("Bloody Imp-ossible!", 10924); the Protectorate
 * Demolitionist's disruptor ("Delivering the Message", 10406); the Captured Protectorate Vanguard's escape (10425);
 * Nexus-King Salhadaar and his energy balls (10408); the Void Conduit (10438); the Scrap Reaver X6000 against Negatron
 * ("You, Robot", 10248); the Scrapped Fel Reaver's ambushers ("It's a Fel Reaver, But with Heart", 10309).
 * Captain Saeed's charge and Dimensius are `dmangos.content.netherstormultris`; the Deathblow to the Legion,
 * `dmangos.content.netherstormsocrethar`.
 *
 * Facts from CMaNGOS-tbc's `netherstorm.cpp` (its places, routes, timers and lines), the world DB (texts, paths,
 * spawns, the waypoint scripts of Maxx's path and the vanguard's fight) and 2.4.3's Spell.dbc (each spell cast below
 * is there). Done here, as this engine has them not: an Interrupt Shutdown channel's end failing the shutdown (its
 * caster looks at its own channel at the end), the Protectorate Disruptor breaking a ball's Tesla (35683's dummy;
 * Salhadaar counts his broken balls, as a channel at a creature interrupted here may leave its aura on him).
 * Done otherwise: credit and failure of a shutdown, and Salhadaar's, go to the player and those near on the quest
 * (a script cannot ask who is in a group); a technician whose fight ended walks back to where it came from before it
 * turns to the console again (this engine sends a creature home); Salhadaar's mirror images are cast (CMaNGOS-tbc
 * never casts them, its flag set at the start); Arcanist Ardonis and the image do not turn about (no script call
 * turns another creature); the image goes at the end rather than turning invisible.
 */
module dmangos.content.netherstorm;

import dmangos.scripting;
import std.math : cos, sin;

private enum uint npcGossip = 1, npcQuestGiver = 2, goNoInteract = 0x10;

/// A player's guid is its low part only (`EntityRef.isPlayer`): it fits a signal's value.
private int carry(EntityRef player) { return cast(int) cast(uint) player.guid; }
/// ditto
private EntityRef carried(int value) { return EntityRef(cast(uint) value); }

enum Tag beginShutdown = tag!"netherstorm.begin_shutdown", interruptShutdown = tag!"netherstorm.interrupt_shutdown",
    shutdownAborted = tag!"netherstorm.shutdown_aborted", dawnforgeScene = tag!"netherstorm.dawnforge_scene",
    teslaOn = tag!"netherstorm.tesla_on", teslaDown = tag!"netherstorm.tesla_down",
    teslaRenew = tag!"netherstorm.tesla_renew", disruptorPlaced = tag!"netherstorm.disruptor_placed";

// ---------------------------------------------------------------------------------------------------------------
// The manaforges' emergency shutdown
// ---------------------------------------------------------------------------------------------------------------

/// A manaforge: its console object, the console creature summoned there, the crystal and quests that open it.
private struct Forge
{
    uint object, console, crystal, aldor, scryer;
    Location consoleAt;
    uint waveMs;
    ubyte[3] waves;   /// its wave routes (one picked); Ara: its groups' first routes
    ubyte waveCount;
    ubyte[2] finals;  /// its last routes, thirty seconds before the end
    ubyte finalCount;
}

private immutable Forge[4] forges = [
    { object: 183_770, console: 20_209, crystal: 29_366, aldor: 10_299, scryer: 10_329, // B'naar
      consoleAt: Location(2918.95f, 4189.98f, 164.5f, 0.34f), waveMs: 30_000, waves: [0, 1, 0], waveCount: 2,
      finals: [2, 0], finalCount: 1 },
    { object: 183_956, console: 20_417, crystal: 29_396, aldor: 10_321, scryer: 10_330, // Coruu
      consoleAt: Location(2423.36f, 2755.72f, 135.5f, 2.14f), waveMs: 20_000, waves: [3, 4, 5], waveCount: 3,
      finals: [3, 5], finalCount: 2 },
    { object: 184_311, console: 20_418, crystal: 29_397, aldor: 10_322, scryer: 10_338, // Duro
      consoleAt: Location(2976.48f, 2183.29f, 166.0f, 1.85f), waveMs: 15_000, waves: [6, 7, 8], waveCount: 3,
      finals: [6, 7], finalCount: 2 },
    { object: 184_312, console: 20_440, crystal: 29_411, aldor: 10_323, scryer: 10_365, // Ara
      consoleAt: Location(4013.71f, 4028.76f, 195.0f, 1.25f), waveMs: 15_000, waves: [9, 12, 15], waveCount: 3,
      finals: [0, 0], finalCount: 0 },
];

/// A technician's way to its console: from where it comes, by a point or straight, to where it stops.
private struct Route
{
    Location from, via, to;
    bool direct; /// no `via`
}

private immutable Route[18] routes = [
    // B'naar: from the back of the room by one of two ways; the last from the front.
    { from: Location(2871.506f, 4170.109f, 164.008f), via: Location(2895.987f, 4155.230f, 163.65f),
      to: Location(2927.997f, 4172.454f, 163.194f) },
    { from: Location(2871.506f, 4170.109f, 164.008f), via: Location(2883.564f, 4202.966f, 163.454f),
      to: Location(2908.597f, 4204.297f, 162.495f) },
    { from: Location(2946.52f, 4201.42f, 163.47f), to: Location(2931.257f, 4194.726f, 163.563f), direct: true },
    // Coruu: from the left, behind, the right.
    { from: Location(2391.320f, 2724.3f, 134.493f), to: Location(2419.598f, 2742.209f, 133.186f), direct: true },
    { from: Location(2459.519f, 2738.630f, 133.085f), to: Location(2438.913f, 2748.224f, 134.493f), direct: true },
    { from: Location(2426.102f, 2800.459f, 134.359f), to: Location(2427.665f, 2768.984f, 132.92f), direct: true },
    // Duro: from the back by one of two ways, or from behind.
    { from: Location(2998.085f, 2133.911f, 165.328f), via: Location(3005.962f, 2179.238f, 164.428f),
      to: Location(2989.977f, 2190.82f, 164.047f) },
    { from: Location(2998.085f, 2133.911f, 165.328f), via: Location(2964.918f, 2156.918f, 163.904f),
      to: Location(2966.12f, 2174.327f, 163.292f) },
    { from: Location(2955.571f, 2232.075f, 163.920f), to: Location(2968.885f, 2199.937f, 165.329f), direct: true },
    // Ara: three groups of three (left, right, behind the player).
    { from: Location(4047.705f, 4005.494f, 194.226f), to: Location(4026.788f, 4025.399f, 192.597f), direct: true },
    { from: Location(4051.31f, 4001.424f, 194.023f), to: Location(4028.071f, 4021.542f, 192.526f), direct: true },
    { from: Location(4052.456f, 4005.68f, 194.012f), to: Location(4029.142f, 4027.635f, 193.009f), direct: true },
    { from: Location(3974.354f, 4024.723f, 194.227f), to: Location(4003.378f, 4033.91f, 192.706f), direct: true },
    { from: Location(3969.603f, 4022.106f, 194.227f), to: Location(3999.738f, 4029.533f, 192.384f), direct: true },
    { from: Location(3968.554f, 4025.744f, 193.1f), to: Location(3999.792f, 4035.362f, 193.058f), direct: true },
    { from: Location(4024.814f, 4072.806f, 192.82f), to: Location(4017.536f, 4043.038f, 193.896f), direct: true },
    { from: Location(4027.551f, 4077.417f, 192.82f), to: Location(4021.246f, 4042.021f, 193.919f), direct: true },
    { from: Location(4024.087f, 4078.282f, 192.819f), to: Location(4013.202f, 4043.497f, 193.848f), direct: true },
];

private enum uint sunfuryTechnician = 20_218, araTechnician = 20_438, araEngineer = 20_439, gorklonn = 20_460;
private enum Point : uint { via = 1, console = 2 }

/// The forge of a console object or console creature; forges.length if none.
private size_t forgeOf(uint entry)
{
    foreach (i, ref f; forges)
        if (f.object == entry || f.console == entry)
            return i;
    return forges.length;
}

/// Whether `player` may begin the shutdown: on either quest of the forge, with its crystal.
private bool mayShutDown(ref GameObjectContext go, EntityRef player, const ref Forge f)
{
    return (go.questStatus(player, f.aldor) == QuestProgress.incomplete
        || go.questStatus(player, f.scryer) == QuestProgress.incomplete) && go.hasItem(player, f.crystal);
}

/// A manaforge's control console: with the access crystal and the quest, the player may begin its shutdown; the
/// console then stays in use till it ends.
@gameObject("go_manaforge_control_console")
struct ManaforgeControlObject
{
    void on(ref GameObjectContext go, const ref ObjectUsed e)
    {
        const i = forgeOf(go.self.entry);
        if (i >= forges.length)
            return;
        go.consume();
        if (go.creatureNearby(forges[i].console, 20)) // a shutdown under way
            return;
        GossipMenu menu;
        const may = mayShutDown(go, e.player, forges[i]);
        if (may)
            menu.add(GossipIcon.chat, "<Begin emergency shutdown.>", 1);
        go.sendGossip(e.player, may ? 10_045 : 9922, menu); // the crystal hums / "This crystal-based construct ..."
    }

    void on(ref GameObjectContext go, const ref GossipSelect e)
    {
        const i = forgeOf(go.self.entry);
        if (e.action != 1 || i >= forges.length || !mayShutDown(go, e.player, forges[i])
            || go.creatureNearby(forges[i].console, 20))
            return;
        if (const console = go.summon(forges[i].console, forges[i].consoleAt, 300_000))
        {
            go.objectFlags(go.self, goNoInteract, set: true);
            go.signal(console, beginShutdown, carry(e.player));
        }
    }
}

/**
 * A manaforge's console during its shutdown: two minutes of warnings while technicians come by their routes to
 * interrupt it (one channel finished aborts it); thirty seconds before the end its last ones; done, the console's
 * credit and its going. The player gone, or three minutes past, it goes.
 */
@creature("npc_manaforge_control_console")
struct ManaforgeControlConsole
{
    // own timers: the shutdown's warnings, its waves at the forge's pace, its three-minute safety (CMaNGOS-tbc's).
    enum Step : ubyte { begin, oneMinute, thirtySeconds, tenSeconds, complete, wave, safety }
    Schedule!Step steps;
    EntityRef player;
    EntityRef[32] adds;
    ubyte[32] routeOf;
    ubyte added;
    bool wavesOn, protestSaid, over;

    private ref immutable(Forge) forge(ref CreatureContext me) { return forges[forgeOf(me.entryOf(me.self)) % 4]; }

    void on(ref CreatureContext me, const ref Spawned e) { me.reactState(Reaction.passive); }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == shutdownAborted)
            return abort(me);
        if (e.id != beginShutdown || player)
            return;
        player = carried(e.value);
        steps.after(Step.begin, 3.seconds);
        steps.after(Step.safety, 180.seconds);
        // Those working at B'naar and Coruu turn on the player.
        static immutable uint[2] bnaar = [18_857, 18_852]; // Sunfury Warp-Master, Warp-Engineer
        static immutable uint[1] coruu = [20_136];         // Sunfury Researcher
        const console = me.entryOf(me.self);
        EntityRef[16] found;
        foreach (g; console == 20_209 ? bnaar[] : console == 20_417 ? coruu[] : null)
            foreach (c; found[0 .. me.creaturesNearby(g, 15, found[])])
                me.attack(c, player);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (over)
            return;
        Location at;
        if (step != Step.wave && step != Step.safety && !me.locationOf(player, at))
            return finish(me); // the player gone
        final switch (step)
        {
        case Step.begin:
            me.say(-1_000_211, player); // "Warning! %s emergency shutdown process initiated by $n. ..."
            wavesOn = true;
            steps.after(Step.wave, 1.msecs);
            steps.after(Step.oneMinute, 60.seconds);
            break;
        case Step.oneMinute:
            me.say(-1_000_212); // "Emergency shutdown will complete in one minute."
            steps.after(Step.thirtySeconds, 30.seconds);
            break;
        case Step.thirtySeconds:
            me.say(-1_000_213); // "Emergency shutdown will complete in thirty seconds."
            finalSpawns(me);
            steps.after(Step.tenSeconds, 20.seconds);
            break;
        case Step.tenSeconds:
            me.say(-1_000_214); // "Emergency shutdown will complete in ten seconds."
            wavesOn = false;
            steps.after(Step.complete, 10.seconds);
            break;
        case Step.complete:
            me.say(-1_000_215); // "Emergency shutdown complete."
            me.castSelf(35_031, triggered: true); // Manaforge Disable Visual
            credit(me);
            finish(me);
            break;
        case Step.wave:
            if (!wavesOn)
                return;
            wave(me);
            steps.after(Step.wave, forge(me).waveMs.msecs);
            break;
        case Step.safety: finish(me); break;
        }
    }

    private void send(ref CreatureContext me, uint entry, ubyte route, bool walk = false, float facing = 0)
    {
        Location from = routes[route].from;
        from.orientation = facing;
        const add = me.summon(entry, from, 120_000);
        if (!add)
            return;
        const i = added++ % adds.length;
        adds[i] = add;
        routeOf[i] = route;
        const r = routes[route];
        me.moveCreature(add, r.direct ? r.to : r.via, r.direct ? Point.console : Point.via, run: !walk);
    }

    private void wave(ref CreatureContext me)
    {
        const f = forge(me);
        const pick = f.waves[me.random(f.waveCount)];
        if (f.console != 20_440)
            return send(me, sunfuryTechnician, pick);
        foreach (ubyte k; 0 .. 3) // Ara: a group of three, and maybe an engineer, walking
            send(me, araTechnician, cast(ubyte)(pick + k));
        if (me.random(3) == 0)
            send(me, araEngineer, pick, walk: true);
    }

    private void finalSpawns(ref CreatureContext me)
    {
        const f = forge(me);
        foreach (k; 0 .. f.finalCount)
            send(me, sunfuryTechnician, f.finals[k]);
        if (f.console != 20_440)
            return;
        Location at = routes[15].from;
        at.orientation = 4.44f;
        const chief = me.summon(gorklonn, at, 120_000);
        if (!chief)
            return;
        adds[added++ % adds.length] = chief;
        Location there;
        if (me.locationOf(player, there))
            me.attack(chief, player);
        else
        {
            routeOf[(added - 1) % adds.length] = 15;
            me.moveCreature(chief, routes[15].to, Point.console, run: true);
        }
        me.sayOther(chief, -1_000_476); // "You will not shut my manaforge down, scum!"
    }

    void on(ref CreatureContext me, const ref SummonedArrived e)
    {
        if (over || !me.alive(e.summoned))
            return;
        size_t i = adds.length;
        foreach (k, a; adds)
            if (a == e.summoned)
                i = k;
        if (i == adds.length)
            return;
        if (e.point == Point.via)
            return cast(void) me.moveCreature(e.summoned, routes[routeOf[i]].to, Point.console, run: true);
        if (!protestSaid)
        {
            protestSaid = true;
            // "The naaru's emergency shutdown will disable the manaforge permanently! ..." / "Stop this immediately!"
            me.sayOther(e.summoned, me.random(2) ? -1_000_474 : -1_000_475);
        }
        me.signal(e.summoned, interruptShutdown);
    }

    /// Who is on one of the forge's quests: the player, and those near on it.
    private void forEachOnQuest(ref CreatureContext me, scope void delegate(EntityRef p, uint quest) act)
    {
        const f = forge(me);
        EntityRef[40] near;
        foreach (p; near[0 .. me.playersNear(100, near[])])
        {
            if (me.questStatus(p, f.aldor) == QuestProgress.incomplete)
                act(p, f.aldor);
            else if (me.questStatus(p, f.scryer) == QuestProgress.incomplete)
                act(p, f.scryer);
        }
    }

    private void credit(ref CreatureContext me)
    {
        const console = me.entryOf(me.self);
        forEachOnQuest(me, (p, quest) { me.killCredit(p, console); });
    }

    private void abort(ref CreatureContext me)
    {
        if (over || !player)
            return;
        me.say(-1_000_216); // "Manaforge shutdown aborted. Resuming manaforge activity."
        forEachOnQuest(me, (p, quest) { me.failQuest(p, quest); });
        finish(me);
    }

    private void finish(ref CreatureContext me)
    {
        over = true;
        steps.clear();
        foreach (a; adds)
            if (a)
                me.despawn(a, 100);
        if (const object = me.objectNearby(forge(me).object, 20))
            me.objectUsable(object, usable: true);
        me.despawn(1000);
    }
}

/**
 * A technician, engineer or Chief Engineer Gork'lonn come to stop a shutdown: at the console, it channels Interrupt
 * Shutdown at it, and a channel let run to its end aborts the shutdown. Its fight over, it turns to the console again.
 */
@creature("npc_manaforge_spawn")
struct ManaforgeSpawn
{
    // own timers: a look at its own channel as it is about to end (CMaNGOS-tbc's core sees the channel end).
    enum Step : ubyte { channelEnd }
    Schedule!Step steps;
    EntityRef console;

    private uint spell(ref CreatureContext me)
    {
        const e = me.entryOf(me.self);
        return e == araTechnician || e == araEngineer || e == gorklonn ? 35_176 : 35_016; // Interrupt Shutdown
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id != interruptShutdown)
            return;
        console = e.from;
        channel(me);
    }

    private void channel(ref CreatureContext me)
    {
        me.face(console);
        if (me.castSpell(spell(me), console, triggered: true) == ActionResult.ok)
            steps.after(Step.channelEnd, 11_600.msecs);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (me.hasAura(me.self, spell(me)) && me.alive(console)) // it was not stopped
            me.signal(console, shutdownAborted);
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        if (!console)
            foreach (ref f; forges)
                if (const c = me.creatureNearby(f.console, 80))
                    console = c;
        if (!me.alive(console))
            return;
        if (me.distanceTo(console) < 20)
            return channel(me);
        Location at, here;
        me.locationOf(console, at);
        me.locationOf(me.self, here);
        const dx = here.x - at.x, dy = here.y - at.y, d = me.distanceTo(console);
        me.moveTo(Location(at.x + dx * 15 / d, at.y + dy * 15 / d, here.z), 1);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point == 1 && me.alive(console))
            channel(me);
    }
}

// ---------------------------------------------------------------------------------------------------------------
// Commander Dawnforge's orders
// ---------------------------------------------------------------------------------------------------------------

/// The doorway of Dawnforge's hall: a player in the Sunfury Disguise, on "Information Gathering", sets the scene.
@areaTrigger("at_commander_dawnforge")
struct AtCommanderDawnforge
{
    void on(ref AreaTriggerContext c, const ref TriggerEntered e)
    {
        if (!c.hasAura(e.player, 34_603) || c.questStatus(e.player, 10_198) != QuestProgress.incomplete)
            return;
        if (const d = c.creatureNear(19_831, e.at, 30))
        {
            c.consume();
            c.signal(d, dawnforgeScene, carry(e.player));
        }
    }
}

/**
 * Commander Dawnforge: his orders to Arcanist Ardonis to reinforce Manaforge Duro; Pathaleon the Calculator's image
 * comes, both kneel, the image speaks and goes; their "Yes, my lord" and the player's quest, if still there.
 */
@creature("npc_commander_dawnforge")
struct CommanderDawnforge
{
    enum uint ardonis = 19_830, image = 21_504;
    static immutable Beat[] scene = [
        { at: 4000, say: -1_000_128 }, // "We need you to send reinforcements to Manaforge Duro, Ardonis. ..."
        { at: 20_000, say: -1_000_129, by: ardonis, call: "check" }, // "You cannot be serious! ..."
        { at: 36_000, say: -1_000_130, call: "check" }, // "You will do as ordered. ..."
        { at: 52_000, call: "summonImage" },
        { at: 52_500, say: -1_000_131, by: image, call: "check" }, // "Indeed, it is not a request."
        { at: 58_500, call: "kneel" },
        { at: 66_500, say: -1_000_132, call: "check" }, // "My lord!"
        { at: 74_500, say: -1_000_133, by: image, call: "check" }, // "Duro will be reinforced! ..."
        { at: 86_500, say: -1_000_134, by: image, call: "check" }, // "We've had too many setbacks along the way: ..."
        { at: 102_500, say: -1_000_135, by: image, call: "check" }, // "I am returning to Tempest Keep. ..."
        { at: 112_500, say: -1_000_136 }, // "Yes, my lord." (both of them)
        { at: 112_500, say: -1_000_136, by: ardonis, call: "check" },
        { at: 116_500, call: "rise" },
        { at: 119_500, say: -1_000_137, call: "done" }, // "See to it, Ardonis!"
    ];
    Sequence!(scene, "scene") sequence;
    EntityRef player;

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id != dawnforgeScene || sequence.busy)
            return;
        const a = me.creatureNearby(ardonis, 10);
        if (!a)
            return;
        player = carried(e.value);
        me.face(a);
        me.standState(StandState.stand);
        me.standStateOf(a, StandState.stand);
        sequence.start();
    }

    /// Ardonis, the player and (once called) the image still there; else it is over.
    void check(ref CreatureContext me)
    {
        Location at;
        if (me.creatureNearby(ardonis, 30) && me.locationOf(player, at) && me.distanceTo(player) < 100)
            return;
        sequence.stop();
    }

    void summonImage(ref CreatureContext me)
    {
        me.summon(image, Location(2325.851563f, 2799.534668f, 133.084229f, 6.038996f), 90_000);
        check(me);
    }

    void kneel(ref CreatureContext me)
    {
        const i = me.creatureNearby(image, 30);
        if (!i)
            return sequence.stop();
        me.face(i);
        me.standState(StandState.kneel);
        me.standStateOf(me.creatureNearby(ardonis, 30), StandState.kneel);
    }

    void rise(ref CreatureContext me)
    {
        const a = me.creatureNearby(ardonis, 30);
        me.face(a);
        me.standState(StandState.stand);
        me.standStateOf(a, StandState.stand);
        if (const i = me.creatureNearby(image, 30))
            me.despawn(i);
    }

    void done(ref CreatureContext me)
    {
        Location at;
        if (me.locationOf(player, at))
            me.questEvent(player, 10_198);
        player = EntityRef.init;
    }
}

// ---------------------------------------------------------------------------------------------------------------
// Area 52 and the Protectorate
// ---------------------------------------------------------------------------------------------------------------

/// Maxx A. Million Mk. V: taken on, he walks his path past the three Draenei Machines (the path's own scripts: his
/// and Bot-Specialist Alley's words, his blows at each machine) and back, the quest's event at the end.
@creature("npc_maxx_a_million")
struct MaxxAMillion
{
    enum uint quest = 10_191, path = 19_589;
    // own timers: a look each five seconds that his player is still with him.
    enum Step : ubyte { watch }
    Schedule!Step steps;
    EntityRef player;
    bool walking;

    void on(ref CreatureContext me, const ref Spawned e) { me.emoteState(64); } // (stunned, waiting)

    void on(ref CreatureContext me, const ref QuestAccepted e)
    {
        if (e.quest != quest || walking)
            return;
        walking = true;
        player = e.player;
        me.setFaction(EscortFaction.neutralNeutralPassive);
        me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
        me.npcFlags(0);
        me.emoteState(0);
        me.walkTablePath(path);
        steps.every(Step.watch, 5.seconds);
    }

    void on(ref CreatureContext me, const ref WaypointReached e)
    {
        if (e.path != path || e.point != 58 || !walking)
            return;
        me.groupQuestEvent(player, quest);
        end(me);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (walking && (!me.alive(player) || me.distanceTo(player) > 50))
        {
            me.failQuest(player, quest);
            end(me);
            me.despawn(1000); // (back at his place)
        }
    }

    private void end(ref CreatureContext me)
    {
        walking = false;
        steps.clear();
        me.follow(EntityRef.init); // (his walk stops)
        me.setFaction(Faction.friendly);
        me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
        me.restoreNpcFlags();
        me.emoteState(64);
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        if (walking)
            me.failQuest(player, quest);
    }
}

/// Zeppit: a Warp Chaser its owner killed near it, it gathers the blood (Gather Warp Chaser Blood, to its owner).
@creature("npc_zeppit")
struct Zeppit
{
    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        if (me.owner)
            me.follow(me.owner);
    }

    void on(ref CreatureContext me, const ref OwnerKilledUnit e)
    {
        if (e.victim.entry != 18_884 || me.distanceTo(e.victim) > 10)
            return;
        me.say(-1_000_625); // "%s gathers the warp chaser's blood."
        me.castSpell(39_244, me.owner);
    }
}

/**
 * The Protectorate Demolitionist (Protectorate Demolitionist, 35679): he walks the player to Salhadaar's conduits,
 * plants his disruptor while an archon and two nexus-stalkers fall on him, runs, and is done; he never fights back.
 */
@creature("npc_protectorate_demolitionist")
struct ProtectorateDemolitionist
{
    enum uint quest = 10_406, mark = 35_679;
    Escort escort = { despawnAfterMs: 1000 };
    static immutable Area[] areas = [around("player", 10)];
    Watched!areas watched;
    // own timers: the disruptor's planting (the archon, the stalkers, done) and his going (CMaNGOS-tbc's).
    enum Step : ubyte { archon, stalkers, planted, leave }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        me.castSelf(12_980, triggered: true); // Simple Teleport
        if (me.owner.isPlayer)
            begin(me, me.owner);
    }

    void on(ref CreatureContext me, Arrived!"player" e) { begin(me, e.unit); }

    private void begin(ref CreatureContext me, EntityRef p)
    {
        if (escort.active || escort.finished || !me.hasAura(p, mark)
            || me.questStatus(p, quest) != QuestProgress.incomplete)
            return;
        me.setFaction(1795);
        escort.start(me, p, 0);
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        // "I'm under attack! I repeat, I am under attack!" / "I need to find a new line of work."
        me.say(me.random(2) ? -1_000_892 : -1_000_893);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        const p = escort.player;
        switch (escort.reached(me, e) + 1)
        {
        case 1: me.say(-1_000_891); break; // "Let's do this... Just keep me covered and I'll deliver the package."
        case 4: me.say(-1_000_894); break; // "By the second sun of K'aresh, look at this place! ..."
        case 5: me.say(-1_000_895); break; // "With this much void waste and run-off, a toxic void horror ..."
        case 10: me.say(-1_000_896); break; // "Look there, fleshling! Salhadaar's conduits! ..."
        case 13:
            me.say(-1_000_897); // "Alright, keep me protected while I plant this disruptor. ..."
            escort.paused = true;
            steps.after(Step.archon, 5.seconds);
            break;
        case 14:
            me.say(-1_000_900, p); // "Looks like my work here is done. Report back to the holo-image of Ameer ..."
            escort.paused = true;
            me.face(p);
            me.groupQuestEvent(p, quest);
            steps.after(Step.leave, 6.seconds);
            break;
        default: break;
        }
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.archon:
            if (const a = me.summon(20_458, Location(3875.69f, 2308.72f, 115.80f, 1.48f), 30_000))
            {
                me.castAs(a, 34_427, a, triggered: true); // Ethereal Teleport
                me.attack(a, me.self);
            }
            steps.after(Step.stalkers, 4.seconds);
            break;
        case Step.stalkers:
            static immutable Location[2] at = [Location(3884.06f, 2325.22f, 111.37f, 3.45f),
                Location(3861.54f, 2320.44f, 111.48f, 0.32f)];
            foreach (l; at)
                if (const s = me.summon(20_474, l, 30_000))
                {
                    me.sayOther(s, -1_000_898); // "Protect the conduit! Stop the intruders!"
                    me.attack(s, me.self);
                }
            steps.after(Step.planted, 9.seconds);
            break;
        case Step.planted:
            me.say(-1_000_899); // "Done! Back up! Back up!"
            escort.run = true;
            escort.paused = false;
            break;
        case Step.leave:
            me.castSelf(34_427, triggered: true); // Ethereal Teleport
            me.despawn(1000);
            break;
        }
    }

    void on(ref CreatureContext me, const ref Died e) { escort.fail(me); }
}

/**
 * The Captured Protectorate Vanguard: he offers his quest once he has lived through his fight with the Ethereum
 * Gladiator (the world DB's waypoint scripts); taken on, he walks to the Protectorate Watch Post, the quest's event
 * there, salutes Commander Ameer and teleports away.
 */
@creature("npc_captured_vanguard")
struct CapturedVanguard
{
    enum uint quest = 10_425, gladiator = 20_854, ameer = 20_448;
    static immutable Ability[] abilities = [
        { label: "glaive", spell: 36_500, aim: Aim.victim, first: span(4000, 8000), every: span(5000, 9000) },
        { label: "hamstring", spell: 31_553, aim: Aim.victim, first: span(8000, 13_000), every: span(10_000, 16_000) },
    ];
    Abilities!abilities casts;
    Escort escort = { despawnAfterMs: 1000 };
    bool offerQuest;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.spellList(uint.max);
        offerQuest = true; // (not before he has lived through his fight)
        me.npcFlags(0);
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        if (!offerQuest || escort.active)
            return;
        me.say(-1_000_901); // "Thanks, friend. Will you help me get out of here?"
        me.npcFlags(npcQuestGiver);
        offerQuest = false;
    }

    void on(ref CreatureContext me, const ref QuestAccepted e)
    {
        if (e.quest != quest || escort.active)
            return;
        escort.start(me, e.player, quest);
        me.say(-1_000_902, e.player); // "We're not too far from the Protectorate Watch Post, $n. This way!"
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        switch (escort.reached(me, e) + 1)
        {
        case 16: me.groupQuestEvent(escort.player, quest); break;
        case 17:
            me.say(-1_000_903); // "Commander! This fleshling rescued me!"
            escort.run = true;
            break;
        case 18:
            if (const a = me.creatureNearby(ameer, 5))
                me.say(-1_000_904, a); // "%s salutes Commander Ameer."
            break;
        case 19:
            me.castSelf(34_427, triggered: true); // Ethereal Teleport
            me.despawn(1000);
            break;
        default: break;
        }
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        escort.fail(me);
        if (const g = me.creatureNearby(gladiator, 50))
            me.despawn(g);
    }
}

// ---------------------------------------------------------------------------------------------------------------
// Nexus-King Salhadaar, the Void Conduit
// ---------------------------------------------------------------------------------------------------------------

/// Salaadin's Energy Ball: channels Salaadin's Tesla at Salhadaar; a Protectorate Disruptor placed breaks it, and
/// 65 seconds on, Salhadaar not fighting, it channels again.
@creature("npc_energy_ball")
struct SalaadinsEnergyBall
{
    enum uint salhadaar = 20_454, tesla = 35_515;
    // own timers: its Tesla again 65 seconds after a disruptor (CMaNGOS-tbc's).
    enum Step : ubyte { renew }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.combatMovement(on: false);
        me.reactState(Reaction.passive);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == teslaOn && me.alive(e.from))
            return cast(void) me.castSpell(tesla, e.from, triggered: true);
        if (e.id != disruptorPlaced)
            return;
        me.interrupt();
        if (const s = me.creatureNearby(salhadaar, 100))
            me.signal(s, teslaDown);
        steps.after(Step.renew, 65.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (const s = me.creatureNearby(salhadaar, 100))
            me.signal(s, teslaRenew);
    }
}

/// Placing Protectorate Disruptor (35683): its dummy breaks the energy ball's Tesla.
@spell("spell_placing_protectorate_disruptor") @spellIds(35_683)
struct PlacingProtectorateDisruptor
{
    void on(ref SpellContext s, const ref EffectHit e)
    {
        if (e.target.entry == 20_769)
            s.signal(e.target, disruptorPlaced);
    }
}

/**
 * Nexus-King Salhadaar: held floating by his three energy balls' Tesla; the last one broken, he speaks, and five
 * seconds on grows (Salaadin's Overspark) and fights the nearest player: Gravity Flux, Stasis, and at a quarter his
 * mirror images. A fight given up, he goes (his respawn begins it again).
 */
@creature("npc_salhadaar")
struct NexusKingSalhadaar
{
    enum uint ball = 20_769, image = 21_425, tesla = 35_515, overspark = 35_684, floating = 37_613;
    static immutable Ability[] abilities = [
        { label: "gravityFlux", spell: 36_533, aim: Aim.self, first: span(15_000), every: span(15_000) },
        { label: "stasis", spell: 36_527, aim: Aim.random, first: span(10_000), every: span(22_000) },
    ];
    Abilities!abilities casts;
    // own timers: his look for his balls, his attack five seconds after his words, his images' Overspark.
    enum Step : ubyte { findBalls, attack, images }
    Schedule!Step steps;
    EntityRef[3] balls;
    bool[3] broken;
    bool woken, imaged;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.spellList(uint.max);
        me.removeAura(me.self, overspark);
        me.castSelf(floating, triggered: true); // C_C_O
        me.sheath(Sheath.unarmed);
        steps.after(Step.findBalls, 1.seconds);
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        if (woken)
            me.despawn(); // (his respawn begins it again)
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        foreach (i, b; balls)
            if (b == e.from)
            {
                if (e.id == teslaRenew && !woken && !me.inCombat)
                {
                    broken[i] = false;
                    me.signal(e.from, teslaOn);
                }
                else if (e.id == teslaDown)
                {
                    broken[i] = true;
                    look(me);
                }
            }
    }

    /// The last Tesla broken: he wakes.
    private void look(ref CreatureContext me)
    {
        foreach (i, b; balls)
            if (b && !broken[i] && me.alive(b))
                return;
        if (woken || me.inCombat || steps.pending(Step.attack))
            return;
        me.removeAura(me.self, tesla); // (what is left of the channels' visuals)
        me.removeAura(me.self, floating);
        me.say(-1_000_138); // "Prepare to enter oblivion, meddlers. You have unleashed a god!"
        me.emote(15);
        steps.after(Step.attack, 5.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.findBalls:
            const n = me.creaturesNearby(ball, 50, balls[]);
            foreach (b; balls[0 .. n])
                me.signal(b, teslaOn);
            if (n == 0)
                steps.after(Step.findBalls, 5.seconds);
            break;
        case Step.attack:
            EntityRef[1] near;
            if (me.playersNear(100, near[]) == 0)
                return me.despawn();
            woken = true;
            me.castSelf(overspark, triggered: true);
            me.setFaction(Faction.monster);
            me.unitFlags(UnitFlag.uninteractible, set: false);
            me.attack(near[0]);
            break;
        case Step.images:
            EntityRef[4] found;
            foreach (i; found[0 .. me.creaturesNearby(image, 30, found[])])
            {
                me.castAs(i, overspark, i, triggered: true);
                if (me.victim)
                    me.attack(i, me.victim);
            }
            break;
        }
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (imaged || !e.crossed(25))
            return;
        imaged = true;
        me.castSelf(36_847, triggered: true); // Mirror Image
        me.castSelf(36_848, triggered: true); // Mirror Image
        steps.after(Step.images, 500.msecs);
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        EntityRef[4] found;
        foreach (i; found[0 .. me.creaturesNearby(image, 60, found[])])
            me.despawn(i);
    }
}

/// The Void Conduit atop Ultris: it never moves nor aggroes on sight; ten seconds without a Phase Disruptor, it
/// gives up.
@creature("npc_void_conduit")
struct VoidConduit
{
    // own timers: its ten-second leash after each Dropping Phase Disruptor (CMaNGOS-tbc's).
    enum Step : ubyte { leash }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.combatMovement(on: false);
        me.reactState(Reaction.defensive);
    }

    void on(ref CreatureContext me, const ref SpellHit e)
    {
        if (e.spell == 35_734)
            steps.after(Step.leash, 10.seconds);
    }

    void on(ref CreatureContext me, Step step) { me.evade(); }
}

// ---------------------------------------------------------------------------------------------------------------
// The Proving Grounds and the Scrapped Fel Reaver
// ---------------------------------------------------------------------------------------------------------------

/// The Scrap Reaver X6000 Controller (34630): one controller at a time.
@spell("spell_scrap_reaver_spell")
struct ScrapReaverController
{
    void on(ref SpellContext s, const ref CastChecked e)
    {
        const reaver = e.target ? e.target : s.creatureNearby(e.caster, 19_849, 100);
        if (reaver && s.hasAura(reaver, 34_630))
            s.refuse();
    }
}

/**
 * The Scrap Reaver X6000: the player's to fight Negatron with. Negatron slain, ten seconds on it falls to pieces; the
 * control lost first, or the Proving Grounds left, it falls to pieces at once; five seconds on it goes, and Negatron
 * with it.
 */
@creature("npc_scrap_reaver")
struct ScrapReaver
{
    enum uint negatronEntry = 19_851, control = 34_630, provingGrounds = 3873;
    // own timers: its fall ten seconds after Negatron's, its going five after its fall, a look each second where
    // it is (CMaNGOS-tbc's).
    enum Step : ubyte { area, fall, gone }
    Schedule!Step steps;
    EntityRef negatron;
    bool won, fallen;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.standState(StandState.stand);
        steps.every(Step.area, 1.seconds);
    }

    void on(ref CreatureContext me, const ref KilledUnit e) { slain(me, e.victim); }
    void on(ref CreatureContext me, const ref OwnerKilledUnit e) { slain(me, e.victim); }

    private void slain(ref CreatureContext me, EntityRef victim)
    {
        if (victim.entry != negatronEntry || won)
            return;
        won = true;
        negatron = victim;
        me.reactState(Reaction.passive);
        me.follow(EntityRef.init);
        steps.after(Step.fall, 10.seconds);
    }

    void on(ref CreatureContext me, const ref AuraRemoved e)
    {
        if (e.spell != control || won || fallen)
            return;
        if (me.alive(e.caster))
            fall(me);
        else
            me.despawn();
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.area:
            const area = me.areaId;
            if (me.hasAura(me.self, control) && area && area != provingGrounds)
                fall(me);
            break;
        case Step.fall: fall(me); break;
        case Step.gone:
            me.removeAura(me.self, control);
            if (negatron)
                me.despawn(negatron);
            me.despawn();
            break;
        }
    }

    private void fall(ref CreatureContext me)
    {
        if (fallen)
            return;
        fallen = true;
        me.reactState(Reaction.passive);
        me.follow(EntityRef.init);
        me.standState(StandState.dead);
        me.unitFlags(UnitFlag.uninteractible);
        if (negatron)
            me.say(-1_000_472, negatron); // "The %s, having fought the good fight, falls to pieces."
        steps.cancel(Step.area);
        steps.after(Step.gone, 5.seconds);
    }
}

/**
 * The Scrapped Fel Reaver: its heart started by the Fel Zapper, it stands and takes its blows while a Zaxxis
 * Ambusher comes every 20 seconds from one of four places (one alive from each at a time) at the players about it, for
 * four minutes and on till its fight ends.
 */
@creature("npc_scrapped_fel_reaver")
struct ScrappedFelReaver
{
    enum uint ambusherEntry = 20_287;
    static immutable Location[4] from = [Location(2593.983f, 3946.436f, 137.4138f, 2.5988f),
        Location(2543.813f, 3932.396f, 135.5509f, 1.7615f), Location(2467.507f, 3961.973f, 114.759f, 0.7313f),
        Location(2484.169f, 4042.952f, 131.2856f, 4.7288f)];
    static immutable Location[4] via = [Location(2556.6f, 3969.0f, 131.1f), Location(2539.0f, 3957.3f, 128.1f),
        Location(2496.5f, 3988.0f, 129.1f), Location(2494.6f, 4020.8f, 133.1f)];
    static immutable Location[4] to = [Location(2535.5f, 3992.9f, 137.4f), Location(2527.4f, 3972.7f, 127.8f),
        Location(2510.0f, 3995.9f, 132.2f), Location(2518.7f, 4008.5f, 133.9f)];
    // own timers: an ambusher each 20 seconds, the four minutes, then its end once out of a fight (CMaNGOS-tbc's).
    enum Step : ubyte { ambusher, fourMinutes, end }
    Schedule!Step steps;
    EntityRef[4] ambushers;
    ubyte next;
    bool started;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.combatMovement(on: false);
        me.reactState(Reaction.passive);
        me.melee(on: false);
        me.spellList(uint.max);
        me.unitFlags(UnitFlag.immuneToPlayer);
    }

    void on(ref CreatureContext me, const ref SpellHit e)
    {
        if (e.spell != 35_282 || started) // Fel Zapper
            return;
        started = true;
        me.unitFlags(UnitFlag.immuneToPlayer, set: false);
        me.say(-1_000_473, e.caster); // "The %s's mechanical heart begins to beat softly."
        steps.every(Step.ambusher, 1.msecs, 20.seconds);
        steps.after(Step.fourMinutes, 240.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.ambusher:
            foreach (k; 0 .. 4)
            {
                const i = (next + k) % 4;
                if (me.alive(ambushers[i]))
                    continue;
                ambushers[i] = me.summon(ambusherEntry, from[i], 240_000);
                me.moveCreature(ambushers[i], via[i], 1, run: true);
                next = cast(ubyte)((i + 1) % 4);
                break;
            }
            break;
        case Step.fourMinutes: steps.after(Step.end, 100.seconds); break;
        case Step.end:
            if (me.inCombat)
                return cast(void) steps.after(Step.end, 1.seconds);
            started = false;
            steps.clear();
            me.unitFlags(UnitFlag.immuneToPlayer);
            break;
        }
    }

    void on(ref CreatureContext me, const ref SummonedArrived e)
    {
        foreach (i, a; ambushers)
        {
            if (a != e.summoned)
                continue;
            if (e.point == 1)
                me.moveCreature(a, to[i], 2, run: true);
            else if (const target = me.playerNearby(50)) // (it fights nobody itself: no victim, no threat)
                me.attack(a, target);
        }
    }

    void on(ref CreatureContext me, const ref SummonedDied e)
    {
        foreach (ref a; ambushers)
            if (a == e.summoned) // (dead, or its time up)
                a = EntityRef.init;
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        foreach (a; ambushers)
            if (me.alive(a))
                me.despawn(a);
    }
}
