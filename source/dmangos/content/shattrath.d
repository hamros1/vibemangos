/**
 * Shattrath City and Terokkar Forest: A'dal's rewards (the Champion of the Naaru, Kael'thas's fall); "Dirty" Larry and
 * his two thugs ("What Book? I Don't See Any Book.", 10231); Khadgar's Servant's tour of the city ("City of Light",
 * 10211); Sal'salabim's fight ("The Lexicon Demonica", 10004); the Monstrous Kaliri Eggs of Skettis ("Fires Over
 * Skettis", 11008).
 *
 * Facts from CMaNGOS-tbc's `shattrath_city.cpp` and `terokkar_forest.cpp` (their steps, timers and lines), the world DB
 * (the servant's path `script_waypoint` 19685 and its waits, A'dal's relay 10061, the gossip menus 8033 and 7725,
 * Sal'salabim's spell list, texts) and 2.4.3's CharTitles.dbc (53, Champion of the Naaru).
 * Not done: A'dal's Song of Battle for the city after Kael'thas's fall (a world state this engine has not); his relay's
 * words and Kael'thas's image are the world DB's.
 */
module dmangos.content.shattrath;

import dmangos.scripting;

/// A'dal: the Champion of the Naaru for the trial of Magtheridon with the Cudgel of Kar'desh done; Kael'thas's fall
/// told (his relay: his words, the Mark of Kael'thas, Kael'thas's image).
@creature("npc_adal")
struct Adal
{
    enum uint trialOfMagtheridon = 10_888, cudgelOfKardesh = 10_901, verdantSphere = 11_007;
    enum uint championOfTheNaaru = 53, relayKaelthasFalls = 10_061;

    void on(ref CreatureContext me, const ref QuestRewarded e)
    {
        if (e.quest == trialOfMagtheridon)
        {
            const cudgel = me.questStatus(e.player, cudgelOfKardesh);
            if (cudgel == QuestProgress.complete || cudgel == QuestProgress.rewarded)
                me.learnTitle(e.player, championOfTheNaaru);
        }
        else if (e.quest == verdantSphere)
            me.relay(relayKaelthasFalls, e.player);
    }
}

/// "Dirty" Larry: asked for the book, he and his two thugs (Creepjack, Malone) count to three and fight the player;
/// brought down, they give up (his words, the quest's credit) and go home.
@creature("npc_dirty_larry")
struct DirtyLarry
{
    enum uint quest = 10_231, creepjack = 19_726, malone = 19_725;
    // own timers: his count to three and the thugs' knuckles, a step at a time with its pause.
    enum Step : ubyte { start, knuckles, count, one, two, attack, fight }
    Schedule!Step steps;
    EntityRef player, creepjackRef, maloneRef;
    bool event, fighting;

    private void reset(ref CreatureContext me)
    {
        steps.clear();
        event = fighting = false;
        player = creepjackRef = maloneRef = EntityRef.init;
        me.restoreNpcFlags();
        me.unitFlags(UnitFlag.immuneToPlayer);
        me.reactState(Reaction.defensive);
        me.deathPrevention(on: true); // (never killed: brought down, he gives up)
    }

    void on(ref CreatureContext me, const ref Spawned e) { reset(me); }
    void on(ref CreatureContext me, const ref Reset e)
    {
        thugs(me, immune: true, home: false); // (he may have won)
        reset(me);
    }

    /// Nobody left to fight: all as before.
    private void callOff(ref CreatureContext me)
    {
        thugs(me, immune: true, home: true);
        reset(me);
        me.sendHome(); // (facing as he stood)
    }

    void on(ref CreatureContext me, const ref GossipHello e)
    {
        me.consume();
        GossipMenu menu;
        if (!event && me.questStatus(e.player, quest) == QuestProgress.incomplete)
            menu.add(GossipIcon.chat, "Ezekiel said that you might have a certain book...", 1); // (broadcast 17365)
        me.sendGossip(e.player, 9920, menu);
    }

    void on(ref CreatureContext me, const ref GossipSelect e)
    {
        me.consume();
        me.closeGossip(e.player);
        if (e.action != 1 || event)
            return;
        event = true;
        player = e.player;
        me.npcFlags(0);
        me.face(player);
        creepjackRef = me.creatureNearby(creepjack, 20);
        maloneRef = me.creatureNearby(malone, 20);
        steps.after(Step.start, 1.seconds);
    }

    /// Both thugs: their immunity to players set or cleared; sent home, if `home`.
    private void thugs(ref CreatureContext me, bool immune, bool home)
    {
        foreach (thug; [creepjackRef, maloneRef])
        {
            if (!thug)
                continue;
            me.unitFlagsOf(thug, UnitFlag.immuneToPlayer, set: immune);
            if (home && me.alive(thug))
                me.sendHome(thug);
        }
    }

    void on(ref CreatureContext me, Step step)
    {
        Location at;
        if (!me.locationOf(player, at))
            return callOff(me);
        final switch (step)
        {
        case Step.start:
            thugs(me, immune: false, home: false);
            foreach (thug; [creepjackRef, maloneRef])
                if (thug)
                    me.standStateOf(thug, StandState.stand);
            me.say(-1_000_274, player); // "Time to teach you a lesson in manners, little $g boy:girl;!"
            steps.after(Step.knuckles, 2.seconds);
            break;
        case Step.knuckles:
            foreach (thug; [maloneRef, creepjackRef])
                if (thug)
                    me.sayOther(thug, -1_001_242, player); // "%s cracks his knuckles."
            steps.after(Step.count, 2.seconds);
            break;
        case Step.count:
            me.say(-1_000_275, player); // "Now I'm gonna give you to the count of '3' to get out of here ..."
            steps.after(Step.one, 5.seconds);
            break;
        case Step.one:
            me.say(-1_000_276, player); // "1..."
            steps.after(Step.two, 2.seconds);
            break;
        case Step.two:
            me.say(-1_000_277, player); // "2..."
            steps.after(Step.attack, 2.seconds);
            break;
        case Step.attack:
            me.say(-1_000_278, player); // "Time to meet your maker!"
            steps.after(Step.fight, 2.seconds);
            break;
        case Step.fight:
            if (!me.alive(player))
                return callOff(me);
            fighting = true;
            me.unitFlags(UnitFlag.immuneToPlayer, set: false);
            me.reactState(Reaction.aggressive);
            me.attack(player);
            thugs(me, immune: false, home: false);
            foreach (thug; [maloneRef, creepjackRef])
                if (thug)
                    me.attack(thug, player);
            break;
        }
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (!event || !fighting || ulong(e.amount) + 1 < me.healthOf(me.self))
            return;
        fighting = false;
        me.unitFlags(UnitFlag.immuneToPlayer);
        me.reactState(Reaction.passive);
        me.say(-1_000_279, player); // "Alright, we give up! Don't hurt us!"
        me.groupQuestEvent(player, quest);
        thugs(me, immune: true, home: true);
        me.evade();
    }
}

/// Khadgar's Servant: called by Khadgar for "City of Light", it shows its player the city: at six places it stops and
/// tells of it, the last A'dal's terrace (the quest's credit); those it passes greet them.
@creature("npc_khadgars_servant")
struct KhadgarsServant
{
    enum uint quest = 10_211, khadgar = 18_166, shanir = 18_597, izzard = 18_622, adyria = 18_596;
    enum uint haggard = 19_684, anchorite = 19_142, arcanist = 18_547;
    /// Its stops (`script_waypoint` points, from 1) and the lines it says at each, 7.5 seconds apart.
    static immutable uint[6] stops = [7, 26, 52, 65, 76, 77];
    static immutable int[][6] talks = [
        [-1_000_235, -1_000_236, -1_000_237, -1_000_238], // "Shattrath was once the draenei capital ...", ...
        [-1_000_239, -1_000_240, -1_000_241],             // "The Sha'tar, or "born from light" ...", ...
        [-1_000_242, -1_000_243, -1_000_244, -1_000_245], // "It wouldn't be long, however, before ...", ...
        [-1_000_246, -1_000_247],                         // "The defection of Voren'thal ...", ...
        [-1_000_248, -1_000_249, -1_000_250, -1_000_251], // "The Aldor are followers of the Light ...", ...
        [-1_000_252, -1_000_253, -1_000_254, -1_000_255], // "There he continues to wage war ...", ...
    ];
    Escort escort = { despawnAfterMs: 5000 };
    // own timers: Khadgar's word and its own before it sets off; its lines at a stop, 7.5 seconds apart.
    // own sight: those it passes (an Anchorite, an Arcanist, Haggard) greet its player, at most every 7.5 seconds.
    enum Step : ubyte { khadgarSpeaks, servantSpeaks, setOff, talk, look }
    Schedule!Step steps;
    ubyte stop = ubyte.max, line;
    bool stopped;
    int greetedAgo = 7500;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        steps.after(Step.khadgarSpeaks, 2.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.khadgarSpeaks:
            if (const k = me.creatureNearby(khadgar, 10))
                me.sayOther(k, -1_000_489); // "Show our guest around Shattrath, will you? ..."
            steps.after(Step.servantSpeaks, 3.seconds);
            break;
        case Step.servantSpeaks:
            me.say(-1_000_234); // "Follow me, stranger. This won't take long."
            steps.after(Step.setOff, 4.seconds);
            break;
        case Step.setOff:
            if (me.owner.isPlayer)
                escort.start(me, me.owner, 0);
            steps.after(Step.look, 1.seconds);
            break;
        case Step.talk: talk(me); break;
        case Step.look:
            greet(me);
            if (escort.active)
                steps.after(Step.look, 1.seconds);
            break;
        }
    }

    /// The next line at its stop; after the last, on its way (at A'dal, the quest's credit).
    private void talk(ref CreatureContext me)
    {
        const p = escort.player;
        if (stop >= talks.length || !escort.active)
            return;
        if (stop == 1 && line == 0)
            if (const s = me.creatureNearby(shanir, 15))
                me.sayOther(s, -1_000_490, p); // "A newcomer to Shattrath! Make sure to drop by later. ..."
        me.say(talks[stop][line], p);
        if (++line < talks[stop].length)
        {
            steps.after(Step.talk, 7500.msecs);
            return;
        }
        if (stop == talks.length - 1)
            me.questEvent(p, quest);
        escort.paused = false;
    }

    /// A passer-by greets its player.
    private void greet(ref CreatureContext me)
    {
        greetedAgo += 1000;
        if (greetedAgo < 7500 || !escort.active)
            return;
        static immutable uint[3] who = [haggard, anchorite, arcanist];
        static immutable int[3] says = [-1_000_495, -1_000_493, -1_000_494]; // "Khadgar himself is showing you ..."...
        foreach (i, entry; who)
            if (const c = me.creatureNearby(entry, 10))
            {
                me.sayOther(c, says[i], escort.player);
                greetedAgo = 0;
                return;
            }
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        const point = escort.reached(me, e) + 1;
        switch (point)
        {
        case 36:
            if (const c = me.creatureNearby(izzard, 10))
                me.sayOther(c, -1_000_491); // "Be mindful of what you say, this one's being shown around by ..."
            break;
        case 37:
            if (const c = me.creatureNearby(adyria, 10))
                me.sayOther(c, -1_000_492); // "Are you joking? I'm a Scryer, I always watch what I say. ..."
            break;
        default:
            foreach (i, at; stops)
                if (at == point)
                {
                    escort.paused = true;
                    steps.after(Step.talk, (stopped ? 7500 : 2500).msecs);
                    stopped = true;
                    stop = cast(ubyte) i;
                    line = 0;
                }
            break;
        }
    }
}

/// Sal'salabim: asked by a player sent by Altruis (the world DB's menu 7725), he fights; below 20% he yields (the
/// quest's credit, for the group) and goes home. His Magnetic Pull is his spell list's.
@creature("npc_salsalabim")
struct Salsalabim
{
    enum uint quest = 10_004, ownFaction = 35, hostileFaction = 90;
    bool fighting;

    void on(ref CreatureContext me, const ref Spawned e) { me.deathPrevention(on: true); }

    void on(ref CreatureContext me, const ref EnteredCombat e) { me.deathPrevention(on: true); }

    void on(ref CreatureContext me, const ref GossipSelect e)
    {
        if (e.menu != 7725 || e.option != 0)
            return;
        me.consume();
        me.closeGossip(e.player);
        fighting = true;
        me.setFaction(hostileFaction);
        me.attack(e.player);
        me.say(-1_015_104, e.player); // "[Demonic] Ka kalix!"
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (!fighting || !e.attacker.isPlayer || e.after >= 20)
            return;
        fighting = false;
        me.groupQuestEvent(e.attacker, quest);
        me.setFaction(ownFaction);
        me.evade();
    }

    void on(ref CreatureContext me, const ref Evaded e)
    {
        fighting = false;
        me.setFaction(ownFaction);
    }
}

/// A Monstrous Kaliri Egg: used, it goes, back after its spawn's respawn time.
@gameObject("go_monstrous_kaliri_egg")
struct MonstrousKaliriEgg
{
    void on(ref GameObjectContext go, const ref ObjectUsed e) { go.usedUp(); }
}
