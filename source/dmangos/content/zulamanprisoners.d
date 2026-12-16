/// Zul'Aman (map 568): its prisoners (Tanzar, Kraz, Ashli, Harkor) and its Forest Frogs.
///
/// Facts from CMaNGOS-tbc's `npc_tanzar`, `npc_kraz`, `npc_ashli`, `npc_harkor` and `npc_forest_frog` (their walks
/// in world fix 0009, their steps' times), 2.4.3's Spell.dbc (each spell below is there) and broadcast_text (each
/// line).
/// - Each prisoner calls for help once its captor died in the run (in turn, every half to a whole minute). Freed (its
///   option once its captor died), it kicks its cage open, walks, finds its things (Tanzar picks his trunk's lock,
///   Kraz blows his chest open, Ashli's fireballs smash her vases, Harkor bursts his crates: coins about), gives its
///   thanks and its gossip again. After Zul'jin's death three of them go to his terrace.
/// - A Forest Frog freed of the curse (Remove Amani Curse): one in fifty times a Mojo leaps into the freer's pocket;
///   else one of ten, or one of the two vendors (one in ten each, once a copy each), who thanks the freer in four
///   lines, gives its gift and leaves (a vendor stays five minutes).
module dmangos.content.zulamanprisoners;

import core.time : Duration;
import dmangos.scripting;
import dmangos.content.zulaman : Hostage, hostageCalls, hostageFreed, hostageGift, freedMask, toTerrace, vendorFreed,
    invisMan, nalorakk, janalai, halazzi, akilzon;

private enum uint goldCoins = 186_633, goldCoins2 = 186_634;

/// What a prisoner is: its captor, cage, texts and calls for help.
private struct CaptiveData
{
    Hostage which;
    uint captor, cage, greeting, thanked;
    uint[4] calls;
    uint firstCall; // milliseconds
    string freeOption, askOption;
    uint askText;
}

/// What every prisoner does alike: its calls, its options, its freeing.
private struct Captive
{
    ubyte called;
    bool started, completed;

    bool freeable(ref CreatureContext me, const ref CaptiveData data)
    {
        return !started && me.askDungeon(data.captor) == EncounterState.done
            && !(me.askDungeon(freedMask) & (1 << data.which));
    }

    void hello(ref CreatureContext me, const ref CaptiveData data, EntityRef player)
    {
        me.consume();
        GossipMenu menu;
        if (completed)
        {
            menu.add(GossipIcon.chat, data.askOption, 101);
            return me.sendGossip(player, data.thanked, menu);
        }
        if (freeable(me, data))
            menu.add(GossipIcon.chat, data.freeOption, 100);
        me.sendGossip(player, data.greeting, menu);
    }

    /// Its option chosen: true if it is freed now.
    bool select(ref CreatureContext me, const ref CaptiveData data, const ref GossipSelect e)
    {
        me.consume();
        if (e.action == 101)
        {
            GossipMenu none;
            me.sendGossip(e.player, data.askText, none);
            return false;
        }
        me.closeGossip(e.player);
        if (e.action != 100 || !freeable(me, data))
            return false;
        started = true;
        me.signalDungeon(hostageFreed, data.which);
        me.npcFlags(0);
        if (const cageRef = me.objectNearby(data.cage, 20))
            me.useObject(cageRef);
        me.emote(46); // kick
        return true;
    }

    /// The next of its calls; whether another is to come.
    bool call(ref CreatureContext me, const ref CaptiveData data)
    {
        const count = data.calls[3] ? 4 : 3;
        if (started || called >= count)
            return false;
        me.sayText(data.calls[called++]);
        return called < count;
    }

    /// Done: its gossip again.
    void finish(ref CreatureContext me)
    {
        completed = true;
        me.restoreNpcFlags();
    }
}

/// The steps of a prisoner's scene: each `after` the last.
private mixin template Scenes()
{
    // own timers: its calls for help, its walk's delay, and the steps of its scenes at its points.
    enum Step : ubyte { call, walk, scene }
    Schedule!Step steps;
    uint scene, stage;

    void on(ref CreatureContext me, const ref GossipHello e) { captive.hello(me, data, e.player); }

    void on(ref CreatureContext me, const ref GossipSelect e)
    {
        if (captive.select(me, data, e))
            steps.after(Step.walk, walkDelay.msecs);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == hostageCalls)
            steps.after(Step.call, data.firstCall.msecs);
        else if (e.id == toTerrace)
        {
            me.teleport(terrace);
            scene = 200;
            stage = 0;
            steps.after(Step.walk, 1.seconds);
        }
    }

    void on(ref CreatureContext me, const ref WaypointReached e)
    {
        scene = (e.path == 2 ? 200 : 0) + e.point;
        stage = 0;
        play(me);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.call:
            if (captive.call(me, data))
                steps.after(Step.call, (30_000 + me.random(30_001)).msecs);
            break;
        case Step.walk:
            if (scene == 200)
                me.walkPath(2, run: true);
            else
            {
                me.walkPath(1, run: runs);
                started(me);
            }
            break;
        case Step.scene:
            ++stage;
            play(me);
            break;
        }
    }

    /// The next step of the scene in `delay` milliseconds.
    private void next(uint delay) { steps.after(Step.scene, delay.msecs); }

    /// Gold coins about, from where its things were.
    private void coins(ref CreatureContext me, float range)
    {
        me.respawnObjectsNear(goldCoins, range, 7 * 24 * 3600);
        me.respawnObjectsNear(goldCoins2, range, 7 * 24 * 3600);
    }
}

@creature("npc_tanzar")
struct Tanzar
{
    static immutable CaptiveData data = CaptiveData(Hostage.tanzar, nalorakk, 187_377, 11_279, 11_283,
        [23_011, 23_010, 23_012, 23_014], 15_000,
        "Nalorakk is dead, you're free to go.", "You're welcome... Now tell us what's going on here!", 11_289);
    Captive captive;
    enum walkDelay = 1000;
    enum runs = false;
    static immutable Location terrace = Location(129.8052f, 807.7782f, 33.37591f, 4.7f);
    mixin Scenes;

    private void started(ref CreatureContext me) {}

    private void play(ref CreatureContext me)
    {
        switch (scene * 10 + stage)
        {
        case 20: return next(2000);
        case 21:
            me.sayText(23_027); // "Wahoo! Tanzar be free!"
            return next(6000);
        case 22: return cast(void) me.sayText(23_031); // "What luck! Here be one of Tanzar's things...."
        case 40: return next(1000);
        case 41:
            me.emoteState(69); // use standing
            return next(7000);
        case 42:
            // "Hrmm... left, right, wiggle, press....", "A little deeper..."
            me.sayText(me.random(2) ? 23_034 : 23_035);
            return next(6000);
        case 43:
            me.emoteState(0);
            me.sayText(23_032); // "There now. It be a gift to you, to celebrate Tanzar's great escape!"
            return me.signalDungeon(hostageGift, Hostage.tanzar);
        case 60: return next(1000);
        case 61:
            me.faceAngle(1.500983f);
            me.emote(4); // cheer
            return captive.finish(me);
        case 530: return next(5000);
        case 531:
            me.emote(21); // applaud
            me.playSound(6402);
            return next(6000);
        case 532: return me.emote(11); // laugh
        case 550: return me.emoteState(10); // dance
        case 2130: return next(2000);
        case 2131:
            me.emote(21);
            me.playSound(6402);
            return next(6000);
        case 2132: return me.emote(4);
        case 2150: return cast(void) me.respawnObjectsNear(186_865, 30); // Amani Drum
        default:
        }
    }
}

@creature("npc_kraz")
struct Kraz
{
    static immutable CaptiveData data = CaptiveData(Hostage.kraz, janalai, 187_379, 11_596, 11_602,
        [23_051, 23_050, 23_049, 0], 15_000,
        "We've killed your captors. You're free to go.", "What happened to you, orc?", 11_604);
    Captive captive;
    enum walkDelay = 2000;
    enum runs = false;
    static immutable Location terrace = Location.init;
    mixin Scenes;

    private void started(ref CreatureContext me) {}

    private void play(ref CreatureContext me)
    {
        switch (scene * 10 + stage)
        {
        case 20: return next(2000);
        case 21:
            me.faceAngle(3.822271f);
            me.sayText(23_048); // "Kraz lives!"
            return next(5000);
        case 22: return cast(void) me.sayText(23_115); // "Now, where have they put Kraz's things?"
        case 60: return next(1000);
        case 61:
            me.emoteState(69);
            return next(7000);
        case 62:
            me.sayText(23_110); // "Stand clear...."
            return next(1000);
        case 63: return me.emoteState(0);
        case 80: return next(1000);
        case 81:
            me.standState(StandState.kneel);
            return next(6000);
        case 82: // the charge at his chest
            if (const charge = me.creatureNearby(invisMan, 20))
                me.castAs(charge, 43_418, charge, triggered: true); // Explosive Charge
            coins(me, 25);
            me.signalDungeon(hostageGift, Hostage.kraz);
            return next(1000);
        case 83: return me.standState(StandState.stand);
        case 120: return next(1000);
        case 121:
            me.faceAngle(3.857178f);
            me.sayText(23_111); // "Please, friends, accept this offering with Kraz's thanks."
            return captive.finish(me);
        default:
        }
    }
}

@creature("npc_ashli")
struct Ashli
{
    static immutable CaptiveData data = CaptiveData(Hostage.ashli, halazzi, 187_380, 11_907, 11_582,
        [23_156, 23_158, 23_159, 23_160], 10_000,
        "It's safe, little gnome. You can come out now.",
        "How'd a perky little gnome like you get caught up in a mess like this?", 11_584);
    Captive captive;
    enum walkDelay = 2000;
    enum runs = true;
    static immutable Location terrace = Location(137.0035f, 814.2776f, 33.37591f, 4.7f);
    mixin Scenes;

    private void started(ref CreatureContext me)
    {
        scene = 1;
        stage = 0;
        next(1000);
    }

    /// A fireball at her things: a vase smashed, coins about.
    private void fireball(ref CreatureContext me, uint spell)
    {
        if (const target = me.creatureNearby(invisMan, 20))
            me.castSpell(spell, target, triggered: true);
        coins(me, 20);
        me.signalDungeon(hostageGift, Hostage.ashli);
    }

    private void play(ref CreatureContext me)
    {
        switch (scene * 10 + stage)
        {
        case 10: return next(2000);
        case 11: return me.emote(11); // laugh
        case 20: return next(1000);
        case 21: return cast(void) me.sayText(23_184); // "Weeee! I'm alive, I'm alive, I'm alive! ..."
        case 80: return next(3000);
        case 81:
            me.sayText(23_185); // "Hmm, maybe it's this one - oh by the way, ..."
            return next(2000);
        case 82:
            fireball(me, 43_515); // Ashli's Fireball
            return next(7000);
        case 83: return me.emote(11);
        case 140: return next(1000);
        case 141:
            me.faceAngle(0.9773844f);
            fireball(me, 43_520); // Ashli's Fireball 01
            return next(7000);
        case 142:
            me.sayText(23_206); // "Nope, not in that one either - ..."
            return next(4000);
        case 143: return me.emote(11);
        case 220: return next(2000);
        case 221:
            fireball(me, 43_525); // Ashli's Fireball 02
            return next(7000);
        case 222: return cast(void) me.sayText(23_207); // "There's my bag! ..."
        case 240: return next(1000);
        case 241:
            me.faceAngle(6.230825f);
            return captive.finish(me);
        case 2140: return next(2000);
        case 2141:
            me.emote(5); // exclamation
            me.playSound(6120);
            return next(8000);
        case 2142:
            me.emote(21);
            return me.playSound(2847);
        default:
        }
    }
}

@creature("npc_harkor")
struct Harkor
{
    static immutable CaptiveData data = CaptiveData(Hostage.harkor, akilzon, 187_378, 11_578, 11_851,
        [22_967, 22_966, 22_968, 22_969], 15_000,
        "The coast is clear. You're free!", "So, how does a dwarf like you end up in a place like this?", 11_580);
    Captive captive;
    enum walkDelay = 2000;
    enum runs = false;
    static immutable Location terrace = Location(130.8155f, 809.079f, 33.37591f, 4.7f);
    mixin Scenes;

    private void started(ref CreatureContext me) {}

    private void play(ref CreatureContext me)
    {
        switch (scene * 10 + stage)
        {
        case 10: return next(1000);
        case 11:
            me.sayText(22_994); // "Ahh, freedom!"
            return next(3000);
        case 12: return cast(void) me.sayText(22_995); // "A'course it only be fair that I reward yeh ..."
        case 30: return next(1000);
        case 31:
            me.emote(16); // kneel
            return next(2000);
        case 32: return me.restoreEquipment(); // his hammer
        case 40: return next(1000);
        case 41, 42, 43: // his crates burst, three times
            me.faceAngle(0.9943876f);
            if (const crate = me.creatureNearby(invisMan, 20))
                me.castSpell(43_255, crate, triggered: true); // Crate Burst
            if (stage < 43)
                return next(1000);
            me.playSound(677);
            coins(me, 25);
            return me.signalDungeon(hostageGift, Hostage.harkor);
        case 50: return next(1000);
        case 51:
            me.faceAngle(6.073746f);
            me.sayText(22_996); // "Don't be shy, now. Help yerselves. ..."
            me.sheath(Sheath.unarmed);
            return next(1000);
        case 52: return captive.finish(me);
        case 2120: return next(1000);
        case 2121, 2122, 2123:
            me.emote(stage == 3 ? 21 : 4); // cheer, cheer, applaud
            me.playSound(stage == 3 ? 6113 : 2725);
            if (stage < 3)
                return next(stage == 1 ? 4000 : 3000);
            return;
        case 2160: return next(1000);
        case 2161:
            me.emoteState(69);
            return next(4000);
        case 2162:
            me.emoteState(0);
            return cast(void) me.respawnObjectsNear(186_748, 30); // Harkor's Brew Keg
        default:
        }
    }
}

// Forest Frogs ------------------------------------------------------------------------------------------------------

/// Those a frog may be: entry, its gift's spell (none: a vendor), its four lines.
private struct Freed
{
    uint entry, gift;
    uint[4] lines;
}

private immutable Freed[12] freedOnes = [
    Freed(24_397, 43_756, [23_346, 23_347, 23_369, 23_348]), // Mannuth
    Freed(24_403, 43_825, [23_373, 23_374, 23_375, 23_376]), // Deez
    Freed(24_404, 43_824, [23_379, 23_380, 23_381, 23_382]), // Galathryn
    Freed(24_405, 43_826, [23_383, 23_384, 23_385, 23_386]), // Adarrah
    Freed(24_406, 43_774, [23_391, 23_392, 23_393, 23_394]), // Fudgerick
    Freed(24_407, 43_774, [23_387, 23_388, 23_389, 23_390]), // Darwen
    Freed(24_445, 43_835, [23_411, 23_412, 23_413, 23_414]), // Mitzi
    Freed(24_448, 43_835, [23_417, 23_418, 23_419, 23_420]), // Christian
    Freed(24_453, 43_835, [23_421, 23_422, 23_423, 23_424]), // Brennan
    Freed(24_455, 43_835, [23_425, 23_426, 23_427, 23_428]), // Hollee
    Freed(24_408, 0, [23_401, 23_402, 23_403, 23_404]),     // Gunter, a vendor
    Freed(24_409, 0, [23_405, 23_406, 23_407, 23_408]),     // Kyren, a vendor
];

@creature("npc_forest_frog")
struct ForestFrog
{
    EntityRef freer;
    byte who = -1; // in `freedOnes`; -1: still a frog
    bool mojo;
    // own timers: the steps of its thanks.
    enum Step : ubyte { line }
    Schedule!Step steps;
    ubyte stage;

    void on(ref CreatureContext me, const ref SpellHit e)
    {
        if (e.spell != 43_732 || who >= 0 || mojo || !e.caster.isPlayer) // Remove Amani Curse
            return;
        freer = e.caster;
        me.playSound(8353);
        me.face(freer);
        if (me.random(50) == 0)
        {
            mojo = true;
            me.sayText(23_485, freer); // "Mojo leaps into $n's pocket!"
            me.castSpell(43_923, freer, triggered: true); // Push Mojo
            Location at;
            if (me.locationOf(freer, at))
                me.moveNow(at, 1, run: false);
            return;
        }
        who = cast(byte) me.random(10);
        const vendors = me.askDungeon(vendorFreed);
        foreach (byte v; 0 .. 2)
            if (!(vendors & (1 << v)) && me.random(10) == 0)
                who = cast(byte)(10 + v);
        if (who >= 10)
            me.signalDungeon(vendorFreed, 1 << (who - 10));
        me.changeEntry(freedOnes[who].entry);
        stage = 0;
        steps.after(Step.line, 3.seconds);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point == 1)
            me.despawn(1000);
    }

    void on(ref CreatureContext me, Step step)
    {
        const ref one = freedOnes[who];
        const vendor = one.gift == 0;
        final switch (stage++)
        {
        case 0:
            me.sayText(one.lines[0], freer);
            return cast(void) steps.after(Step.line, (4000 + me.random(1001)).msecs);
        case 1:
            if (!vendor)
            {
                me.emote(16); // kneel
                me.castSelf(one.gift, triggered: true);
            }
            me.sayText(one.lines[1], freer);
            return cast(void) steps.after(Step.line, (6000 + me.random(1001)).msecs);
        case 2:
            me.sayText(one.lines[2], freer);
            return cast(void) steps.after(Step.line, (vendor ? 300_000 : 6000).msecs);
        case 3:
            me.emote(3); // wave
            me.sayText(one.lines[3], freer);
            return cast(void) steps.after(Step.line, 2.seconds);
        case 4: // away, to the water's edge (by the pond it is at)
            if (one.entry == 24_405)
                me.castSelf(34_189, triggered: true); // Adarrah's Stealth
            Location at;
            me.locationOf(me.self, at);
            me.moveNow(at.y > 1290 ? Location(118.2742f, 1400.657f, -9.118711f)
                : Location(114.3155f, 1244.244f, -20.97606f), 1, run: false);
            return;
        }
    }
}
