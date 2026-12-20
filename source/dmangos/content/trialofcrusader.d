/// The Coliseum's round order, arena doors and heroic attempt count.
module dmangos.content.trialofcrusader;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;
import dmangos.scripting.state : appended;
import std.algorithm.searching : canFind;

static if (isWotlk)
{
    package enum Tag trialMode = tag!"trial.mode", trialRound = tag!"trial.round";
    package enum Tag trialState = tag!"trial.state", trialAttempts = tag!"trial.attempts";
    package enum Tag beginTrial = tag!"trial.ready", trialTeam = tag!"trial.horde";
    private enum uint hostEntry = 34_816, heroicHost = 35_909, wilfred = 35_458, lichKing = 16_980;
    private enum uint gormok = 34_796, acidmaw = 35_144, dreadscale = 34_799, icehowl = 34_797;
    private enum uint jaraxxus = 34_780, champions = 34_781, darkbane = 34_496, lightbane = 34_497, anubarak = 34_564;
    private enum uint mainGate = 195_647, entrance = 195_648, eastGate = 195_649, westGate = 195_650;
    private enum uint floor = 195_527, webDoor = 195_485;
    private enum uint floorKnockup = 68_193, floorNova = 68_198, corpseTeleport = 69_016;
    private enum uint triesShown = 4390, triesRemaining = 4389;
    private enum ubyte heroicTen = 2;
    private enum uint[4] championsCaches = [195_631, 195_632, 195_633, 195_635];
    private enum uint[8] tribute = [195_668, 195_667, 195_666, 195_665, 195_672, 195_671, 195_670, 195_669];
    private immutable Location arena = Location(563.67f, 139.57f, 393.84f, 4.71f);
    private immutable Location mainEntrance = Location(563.55f, 193.0f, 395.08f, 4.71f);

    // Daelo's September 2009 Dedicated Insanity rules: 245 gear from 10-player Trial, the Emblem of Triumph
    // vendors (including 245 tier bought with a Trophy from a 10-player chest), and BoE items are allowed.
    // These inclusive ranges cover the individual equipment records in those 10-player loot and vendor pools.
    // https://www.bluetracker.gg/wow/topic/us-en/19820876298-a-tribute-to-dedicated-insanity/
    private immutable uint[2][] tenPlayerGear = [
        [47_915, 47_935], [47_937, 47_979], [47_988, 48_028], [48_030, 48_030], [48_032, 48_032], [48_034, 48_034],
        [48_036, 48_036], [48_038, 48_056], [48_693, 48_693], [48_695, 48_695], [48_697, 48_697], [48_699, 48_699],
        [48_701, 48_701], [48_703, 48_703], [48_705, 48_705], [48_708, 48_714], [49_233, 49_234], [49_237, 49_238],
    ];
    private immutable uint[2][] triumphGear = [
        [47_658, 47_662], [47_664, 47_668], [47_670, 47_675], [47_677, 47_678], [47_681, 47_682], [47_684, 47_699],
        [47_701, 47_702], [47_704, 47_710], [47_712, 47_716], [47_729, 47_735], [47_753, 47_757], [47_768, 47_772],
        [47_778, 47_782], [47_803, 47_807], [47_983, 47_987], [48_062, 48_066], [48_077, 48_081], [48_092, 48_096],
        [48_133, 48_137], [48_148, 48_152], [48_163, 48_167], [48_178, 48_182], [48_193, 48_197], [48_208, 48_212],
        [48_223, 48_227], [48_238, 48_242], [48_255, 48_259], [48_270, 48_274], [48_285, 48_289], [48_300, 48_304],
        [48_316, 48_320], [48_331, 48_335], [48_346, 48_350], [48_361, 48_365], [48_376, 48_380], [48_391, 48_395],
        [48_430, 48_430], [48_446, 48_446], [48_450, 48_450], [48_452, 48_452], [48_454, 48_454], [48_461, 48_465],
        [48_481, 48_485], [48_496, 48_500], [48_538, 48_542], [48_553, 48_557], [48_575, 48_579], [48_590, 48_594],
        [48_607, 48_611], [48_622, 48_626], [48_637, 48_641], [48_657, 48_661], [48_722, 48_722], [48_724, 48_724],
    ];
    private enum uint firstTributeCloak = 48_666, lastTributeCloak = 48_675;
    private enum DedicatedGear : ubyte { unchecked, eligible, ineligible }

    private bool dedicatedItem(WornItem item)
    {
        import std.algorithm.searching : any;

        if (item.itemLevel < 245)
            return true;
        if (item.itemLevel == 245)
            return item.bindsOnEquip || tenPlayerGear.any!(r => r[0] <= item.entry && item.entry <= r[1])
                || triumphGear.any!(r => r[0] <= item.entry && item.entry <= r[1]);
        return item.itemLevel == 258 && firstTributeCloak <= item.entry && item.entry <= lastTributeCloak;
    }

    private enum uint tirion = 34_996, varian = 34_990, garrosh = 34_995;

    immutable VoiceRule[] voiceRules = [
        VoiceRule(jaraxxus, aggro: [35_731], kill: [35_732, 35_733], death: [35_734]),
        VoiceRule(darkbane, aggro: [35_738], kill: [35_739, 35_740], death: [35_741]),
        VoiceRule(lightbane, aggro: [35_738], kill: [35_739, 35_740], death: [35_741]),
        VoiceRule(anubarak, aggro: [35_751], kill: [35_752, 35_753], death: [35_754]),
    ];

    /// Before the first fight of each round; a raid that comes back to it waits no more. The leaders speak for their
    /// side: the raid's own of the beasts, the other side's of the champions he sends.
    private immutable SpokenLine[] beastsCalled = [
        SpokenLine(0, tirion, 35_708),          // "Welcome, champions! You have heard the call of the Argent Crusade ..."
        SpokenLine(24_000, tirion, 35_710),     // "Hailing from the deepest, darkest caverns of the Storm Peaks, ..."
        SpokenLine(34_000, varian, 35_693, 1),  // "Your beasts will be no match for my champions, Tirion!"
        SpokenLine(34_000, garrosh, 35_707, 2), // "I've seen more worthy challenges in the Ring of Blood. ..."
    ];
    private immutable SpokenLine[] demonCalled = [
        SpokenLine(0, tirion, 35_715),          // "Grand Warlock Wilfred Fizzlebang will summon forth ..."
        SpokenLine(12_000, wilfred, 35_726),    // "Thank you, Highlord. Now, challengers, I will begin the ritual ..."
        SpokenLine(23_000, wilfred, 35_727),    // "Prepare for oblivion!"
        SpokenLine(34_000, wilfred, 35_728),    // "A-HA! I've done it! Behold the absolute power ..."
        SpokenLine(44_000, jaraxxus, 35_730),   // "Trifling gnome! Your arrogance will be your undoing!"
        SpokenLine(50_000, wilfred, 35_729),    // "But I'm in charge here..."
        SpokenLine(56_000, tirion, 35_716),     // "Quickly, heroes, destroy the demon lord ..."
    ];
    private immutable SpokenLine[] championsCalled = [
        SpokenLine(0, tirion, 35_719),          // "The next battle will be against the Argent Crusade's most powerful ..."
        SpokenLine(9000, garrosh, 35_703, 1),   // "The Horde demands justice! We challenge the Alliance. ..."
        SpokenLine(9000, varian, 35_690, 2),    // "Our honor has been besmirched! ..."
        SpokenLine(26_000, tirion, 35_720),     // "Very well. I will allow it. Fight with honor!"
        SpokenLine(30_000, garrosh, 35_701, 1), // "Show them no mercy, Horde champions! LOK'TAR OGAR!"
        SpokenLine(30_000, varian, 35_689, 2),  // "Fight for the glory of the Alliance, heroes! ..."
    ];
    private immutable SpokenLine[] twinsCalled = [
        SpokenLine(0, tirion, 35_722),          // "Only by working together will you overcome the final challenge. ..."
        SpokenLine(17_000, tirion, 35_709),     // "Let the games begin!"
    ];
    private immutable SpokenLine[] kingCalls = [
        SpokenLine(0, tirion, 35_723),          // "A mighty blow has been dealt to the Lich King! ..."
        SpokenLine(19_000, lichKing, 35_747),   // "You will have your challenge, Fordring."
        SpokenLine(26_000, tirion, 35_724),     // "Arthas! You are hopelessly outnumbered! ..."
        SpokenLine(33_000, lichKing, 35_748),   // "The Nerubians built an empire beneath the frozen wastes ..."
        SpokenLine(49_000, lichKing, 35_749),   // "The souls of your fallen champions will be mine, Fordring."
    ];
    private immutable SpokenLine[] beastsWon = [SpokenLine(0, tirion, 35_713)]; // "The monstrous menagerie ..."
    private immutable SpokenLine[] beastsLost = [SpokenLine(0, tirion, 35_714)]; // "Tragic... They fought valiantly, ..."
    private immutable SpokenLine[] demonWon = [
        SpokenLine(7000, tirion, 35_717),       // "The loss of Wilfred Fizzlebang, while unfortunate, ..."
        SpokenLine(21_000, garrosh, 35_699),    // "Treacherous Alliance dogs! You summon a demon lord ..."
        SpokenLine(31_000, varian, 35_688),     // "The Alliance doesn't need the help of a demon lord ..."
        SpokenLine(40_000, tirion, 35_718),     // "Everyone calm down! Compose yourselves! ..."
    ];
    private immutable SpokenLine[] championsWon = [
        SpokenLine(0, varian, 35_691, 1),       // "GLORY TO THE ALLIANCE!"
        SpokenLine(0, garrosh, 35_705, 2),      // "That was just a taste of what the future brings. FOR THE HORDE!"
        SpokenLine(7000, tirion, 35_721),       // "A shallow and tragic victory. ..."
    ];
    private immutable SpokenLine[] twinsFell = [
        SpokenLine(5000, varian, 35_692, 1),    // "Not even the Lich King's most powerful minions can stand ..."
        SpokenLine(5000, garrosh, 35_706, 2),   // "Do you still question the might of the Horde, paladin? ..."
    ];

    package enum Round : ubyte { beasts, demon, champions, twins, anubarak, complete }
    package enum Tag championWon = tag!"trial.champions_win", championWiped = tag!"trial.champions_wipe";
    package enum Tag beastsDefeated = tag!"trial.beasts_defeated";
    private enum uint berserk = 26_662;
    package enum Tag twinsWon = tag!"trial.twins_win", anubEngaged = tag!"trial.anub_engaged";
    package enum Tag anubReset = tag!"trial.anub_reset", championKilled = tag!"trial.champion_killed";
    package enum Tag championFell = tag!"trial.champion_fell", twinFell = tag!"trial.twin_fell",
        mistressesLeft = tag!"trial.mistresses_left"; // (as their lord dies)
    private enum uint snobold = 34_800, scarab = 34_605;
    private enum uint championsCredit = 68_184, swiftCredit = 68_620, wormsCredit = 68_523, twinsTimed = 21_853;
    private enum uint[2] scarabCredit = [68_186, 68_515];

    @instance("wrath_trial_of_the_crusader")
    struct Trial
    {
        enum Step : ubyte { wave, worms, icehowl, watch, summonDemon, beginDemon, openFloor, speak, berserk, tooLate }
        private Round next;
        private ubyte attempts = 50;
        private bool teamChosen, horde;
        private bool floorOpen;
        @transient Schedule!Step steps;
        @transient EncounterState state;
        @transient EntityRef ramsey, main, north, east, west, ground, web, anub, vision;
        @transient EntityRef[] opponents, company; // company: who speaks
        @transient EntityRef demon, summoner;
        @transient Speech speech;
        @transient ubyte called; // the rounds whose opening has been spoken
        @transient ubyte released, fallen;
        @appended bool raiderFell; // in a boss's fight
        @appended DedicatedGear dedicatedGear;
        @transient EntityRef[] snobolds;
        @transient bool firstFell, inTime; // the first champion, or worm; and the others are in time
        @transient int sparedMinions; // snobolds at Icehowl's death, mistresses at Jaraxxus'
        @transient bool below, beastsRage; // beastsRage: the round has lasted too long

        void on(ref InstanceContext copy, const ref Restored e)
        {
            if (next == Round.complete)
                state = EncounterState.done;
            updateDisplay(copy);
        }

        void on(ref InstanceContext copy, const ref PlayerEntered e)
        {
            if (!teamChosen)
            {
                horde = copy.horde(e.player);
                teamChosen = true;
            }
            updateDisplay(copy);
            if (state == EncounterState.inProgress)
                checkDedicatedGear(copy);
        }

        private void speak(immutable(SpokenLine)[] scene)
        {
            steps.after(Step.speak, speech.begin(scene, horde ? 2 : 1));
        }

        void on(ref InstanceContext copy, const ref CreatureLoaded e)
        {
            if ([tirion, varian, garrosh, wilfred, jaraxxus, lichKing].canFind(e.creature.entry))
            {
                foreach (ref one; company)
                    if (one.entry == e.creature.entry)
                        one = EntityRef.init;
                company ~= e.creature;
            }
            if (e.creature.entry == snobold && state == EncounterState.inProgress)
                snobolds ~= e.creature;
            if (e.creature.entry == hostEntry || e.creature.entry == heroicHost)
                ramsey = e.creature;
            else if (e.creature.entry == lichKing)
                vision = e.creature;
            else if (e.creature.entry == anubarak && !e.summoned)
            {
                anub = e.creature;
                copy.unitFlags(anub, UnitFlag.immuneToPlayer, set: next != Round.anubarak || !floorOpen || !attempts);
            }
        }

        void on(ref InstanceContext copy, const ref ObjectLoaded e)
        {
            switch (e.object.entry)
            {
            case mainGate: main = e.object; break;
            case entrance: north = e.object; break;
            case eastGate: east = e.object; break;
            case westGate: west = e.object; break;
            case floor: ground = e.object; break;
            case webDoor: web = e.object; break;
            default:
                const current = e.object.entry;
                if ((championsCaches[].canFind(current)
                    && (next <= Round.champions || current != championsCaches[copy.difficulty]))
                    || (tribute[].canFind(current) && (next != Round.complete || current != trophy(copy.difficulty))))
                    copy.despawnObject(e.object);
                return;
            }
            updateDoors(copy);
        }

        void on(ref InstanceContext copy, const ref Signal e)
        {
            if (e.id == beginTrial && e.from == ramsey)
            {
                if (state == EncounterState.notStarted && next < Round.complete && attempts)
                    begin(copy);
            }
            else if (e.id == championWon && e.from.entry == champions && next == Round.champions)
                victory(copy);
            else if (e.id == championFell && next == Round.champions)
            {
                if (!firstFell)
                {
                    firstFell = inTime = true;
                    steps.after(Step.tooLate, 60.seconds);
                }
            }
            else if (e.id == mistressesLeft && next == Round.demon)
                sparedMinions = e.value;
            else if (e.id == twinFell && next == Round.twins)
                copy.defeatCreature(sisterOf(e.from), copy.anyPlayer());
            else if (e.id == championKilled && state == EncounterState.inProgress)
                mock(copy);
            else if (e.id == championWiped && e.from.entry == champions && next == Round.champions)
                reset(copy);
            else if (e.id == twinsWon && (e.from.entry == lightbane || e.from.entry == darkbane) && next == Round.twins)
                victory(copy);
            else if (e.id == anubEngaged && e.from == anub && next == Round.anubarak && floorOpen && attempts)
            {
                below = true;
                state = EncounterState.inProgress;
                checkDedicatedGear(copy);
                updateDoors(copy);
                steps.every(Step.watch, 2.seconds);
            }
        }

        /// The other side's leader enjoys a raider's fall: "Hardly a challenge." and the like.
        private void mock(ref InstanceContext copy)
        {
            enum uint[4] varianScoffs = [35_685, 35_684, 35_687, 35_686], garroshScoffs = [35_694, 35_696, 35_697, 35_698];
            const pick = copy.random(4);
            foreach (one; company)
                if (one.entry == (horde ? varian : garrosh))
                    copy.sayText(one, horde ? varianScoffs[pick] : garroshScoffs[pick]);
        }

        void on(ref InstanceContext copy, const ref CreatureDied e)
        {
            if (state != EncounterState.inProgress)
                return;
            const entry = e.creature.entry;
            switch (next)
            {
            case Round.beasts: beastDied(copy, entry); break;
            case Round.demon:
                if (entry == jaraxxus)
                    victory(copy);
                break;
            case Round.anubarak:
                if (entry == scarab)
                    copy.creditSpell(scarabCredit[copy.difficulty & 1], e.creature);
                else if (e.creature == anub)
                    victory(copy);
                break;
            default:
                break;
            }
        }

        private void beastDied(ref InstanceContext copy, uint entry)
        {
            foreach (i, beast; [gormok, acidmaw, dreadscale, icehowl])
                if (entry == beast)
                {
                    fallen |= cast(ubyte)(1u << i);
                    if (i == 0 && !(released & 2))
                        steps.after(Step.worms, 8.seconds);
                    if (i == 1 || i == 2)
                        wormDied(copy);
                    if (i == 3)
                        foreach (one; snobolds)
                            sparedMinions += copy.alive(one);
                    if ((fallen & 6) == 6 && !(released & 4))
                        steps.after(Step.icehowl, 8.seconds);
                    if (fallen == 15)
                        victory(copy);
                    return;
                }
        }

        /// "Defeat Acidmaw and Dreadscale within 10 seconds of each other".
        private void wormDied(ref InstanceContext copy)
        {
            if (!firstFell)
            {
                firstFell = inTime = true;
                steps.after(Step.tooLate, 10.seconds);
            }
            else if (inTime)
                copy.creditSpell(wormsCredit, copy.anyPlayer());
        }

        private EntityRef sisterOf(EntityRef twin) const
        {
            foreach (one; opponents)
                if (one != twin && (one.entry == lightbane || one.entry == darkbane))
                    return one;
            return EntityRef.init;
        }

        private void begin(ref InstanceContext copy)
        {
            if (next == Round.anubarak)
            {
                if (!floorOpen && !steps.pending(Step.openFloor))
                {
                    speak(kingCalls);
                    steps.after(Step.openFloor, 47.seconds);
                }
                return;
            }
            state = EncounterState.inProgress;
            checkDedicatedGear(copy);
            updateDoors(copy);
            steps.every(Step.watch, 2.seconds);
            snobolds = null;
            sparedMinions = 0;
            firstFell = inTime = false;
            const first = !(called & (1u << next));
            called |= cast(ubyte)(1u << next);
            if (!first)
            {
                steps.after(Step.wave, 4.seconds);
                return;
            }
            final switch (next)
            {
            case Round.beasts: speak(beastsCalled); steps.after(Step.wave, 36.seconds); break;
            case Round.demon: speak(demonCalled); steps.after(Step.wave, 7.seconds); break;
            case Round.champions: speak(championsCalled); steps.after(Step.wave, 33.seconds); break;
            case Round.twins: speak(twinsCalled); steps.after(Step.wave, 20.seconds); break;
            case Round.anubarak, Round.complete: break;
            }
        }

        private EntityRef summonOpponent(ref InstanceContext copy, uint entry, Location at)
        {
            const creature = copy.summon(entry, at);
            if (creature)
            {
                opponents ~= creature;
                copy.unitFlags(creature, UnitFlag.uninteractible | UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc,
                    set: false);
            }
            return creature;
        }

        private void send(ref InstanceContext copy, uint entry, Location at)
        {
            if (const creature = summonOpponent(copy, entry, at))
            {
                if (const target = copy.anyPlayer())
                    copy.attack(creature, target);
                if (beastsRage)
                    copy.castSpell(creature, berserk, creature);
            }
        }

        void on(ref InstanceContext copy, Step step)
        {
            final switch (step)
            {
            case Step.wave:
                if (next == Round.beasts)
                {
                    released = 1;
                    beastsRage = false;
                    send(copy, gormok, mainEntrance);
                    steps.after(Step.berserk, (copy.difficulty & 2) ? 9 * 60.seconds : 15 * 60.seconds);
                    if (copy.difficulty & 2)
                        steps.after(Step.worms, 150.seconds);
                }
                else if (next == Round.demon)
                {
                    if (!speech.busy) // he has been called before
                    {
                        send(copy, jaraxxus, mainEntrance);
                        break;
                    }
                    summoner = copy.summon(wilfred, mainEntrance, 60_000);
                    if (summoner)
                    {
                        opponents ~= summoner;
                        copy.moveTo(summoner, arena, 1);
                    }
                    steps.after(Step.summonDemon, 27.seconds);
                    steps.after(Step.beginDemon, 50.seconds);
                }
                else if (next == Round.champions)
                {
                    if (const controller = copy.summon(champions, arena))
                        opponents ~= controller;
                }
                else if (next == Round.twins)
                {
                    const light = summonOpponent(copy, lightbane, arena);
                    const dark = summonOpponent(copy, darkbane, mainEntrance);
                    copy.startTimedAchievements(twinsTimed);
                    if (const target = copy.anyPlayer())
                    {
                        copy.attack(light, target);
                        copy.attack(dark, target);
                    }
                }
                updateDoors(copy);
                break;
            case Step.worms:
                released |= 2;
                announce(copy, 35_711); // "Steel yourselves, heroes, for the twin terrors, Acidmaw and Dreadscale, ..."
                send(copy, dreadscale, mainEntrance);
                Location at = arena;
                at.x -= 17;
                send(copy, acidmaw, at);
                if (copy.difficulty & 2)
                    steps.after(Step.icehowl, 174.seconds);
                break;
            case Step.icehowl:
                released |= 4;
                announce(copy, 35_712); // "The air itself freezes with the introduction of our next combatant, Icehowl! ..."
                send(copy, icehowl, mainEntrance);
                break;
            case Step.watch:
                watch(copy);
                break;
            case Step.summonDemon:
                demon = summonOpponent(copy, jaraxxus, mainEntrance);
                if (demon)
                    copy.unitFlags(demon, UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
                break;
            case Step.beginDemon:
                if (summoner)
                    copy.despawn(summoner);
                summoner = EntityRef.init;
                if (!demon)
                    demon = summonOpponent(copy, jaraxxus, mainEntrance);
                copy.unitFlags(demon, UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
                copy.attack(demon, copy.anyPlayer());
                demon = EntityRef.init;
                break;
            case Step.speak:
                if (const pause = speech.speak(copy, company))
                    steps.after(Step.speak, pause.msecs);
                break;
            case Step.openFloor:
                breakFloor(copy);
                break;
            case Step.berserk:
                // All the beasts at once, and those still to come.
                beastsRage = true;
                foreach (beast; opponents)
                    if (copy.alive(beast))
                        copy.castSpell(beast, berserk, beast);
                break;
            case Step.tooLate: inTime = false; break;
            }
        }

        private void announce(ref InstanceContext copy, uint text)
        {
            foreach (one; company)
                if (one.entry == tirion)
                    copy.sayText(one, text);
        }

        private void breakFloor(ref InstanceContext copy)
        {
            if (vision)
            {
                copy.castSpell(vision, floorNova);
                copy.castSpell(vision, floorKnockup);
            }
            EntityRef[25] raid;
            foreach (player; raid[0 .. copy.players(raid[])])
                if (!copy.alive(player))
                    copy.teleportToSpellDestination(player, corpseTeleport);
            floorOpen = true;
            updateDoors(copy);
            if (anub)
                copy.unitFlags(anub, UnitFlag.immuneToPlayer, set: false);
            copy.checkpoint();
        }

        private void watch(ref InstanceContext copy)
        {
            EntityRef[25] raid;
            foreach (player; raid[0 .. copy.players(raid[])])
            {
                Location at;
                if (copy.alive(player) && copy.locationOf(player, at)
                    && (below ? at.z < 200 : at.z > 385 && at.distanceSq2d(arena) < 70 * 70))
                    return;
            }
            reset(copy);
        }

        private void reset(ref InstanceContext copy)
        {
            if (state != EncounterState.inProgress)
                return;
            state = EncounterState.notStarted;
            if ((copy.difficulty & 2) && attempts)
                --attempts;
            foreach (actor; opponents)
                copy.despawn(actor);
            opponents = null;
            released = fallen = 0;
            if (below && anub)
            {
                copy.signal(anub, anubReset);
                copy.unitFlags(anub, UnitFlag.immuneToPlayer, set: attempts == 0);
            }
            below = beastsRage = false;
            demon = summoner = EntityRef.init;
            steps.clear();
            if (next == Round.beasts)
                speak(beastsLost);
            updateDisplay(copy);
            updateDoors(copy);
            copy.checkpoint();
        }

        private void victory(ref InstanceContext copy)
        {
            steps.clear();
            beastsRage = false;
            const cleared = next;
            next = cast(Round)(next + 1);
            final switch (cleared)
            {
            case Round.beasts: speak(beastsWon); break;
            case Round.demon: speak(demonWon); break;
            case Round.champions: speak(championsWon); break;
            case Round.twins: speak(twinsFell); break;
            case Round.anubarak, Round.complete: break;
            }
            copy.completeEncounter(cast(ubyte)cleared);
            copy.bindPlayers();
            state = next == Round.complete ? EncounterState.done : EncounterState.notStarted;
            opponents = null;
            if (cleared == Round.champions)
            {
                copy.creditSpell(championsCredit, copy.anyPlayer());
                if (inTime)
                    copy.creditSpell(swiftCredit, copy.anyPlayer());
                copy.respawnObject(championsCaches[copy.difficulty], 604_800);
            }
            if (cleared == Round.anubarak && (copy.difficulty & 2))
                copy.respawnObject(trophy(copy.difficulty), 604_800);
            updateDoors(copy);
        }

        void on(ref InstanceContext copy, const ref PlayerDied e)
        {
            if (state == EncounterState.inProgress && !raiderFell)
            {
                raiderFell = true;
            }
        }

        /// The first round starts a tracked lockout. Gear worn in every round counts, including by late arrivals.
        private void checkDedicatedGear(ref InstanceContext copy)
        {
            if (copy.difficulty != heroicTen || dedicatedGear == DedicatedGear.ineligible)
                return;
            if (dedicatedGear == DedicatedGear.unchecked && next != Round.beasts)
                return; // picks up old saves without claiming gear history for completed rounds
            const checked = copy.anyWornItem(item => !dedicatedItem(item)) ? DedicatedGear.ineligible : DedicatedGear.eligible;
            if (checked != dedicatedGear)
            {
                dedicatedGear = checked;
                copy.checkpoint();
            }
        }

        void on(ref InstanceContext copy, const ref PlayerEquipped e)
        {
            if (state == EncounterState.inProgress && dedicatedGear == DedicatedGear.eligible && !dedicatedItem(e.item))
            {
                dedicatedGear = DedicatedGear.ineligible;
                copy.checkpoint();
            }
        }

        /// Minions left alive at a boss's death, and the attempts and gear used by the raid.
        void on(ref InstanceContext copy, const ref InstanceCondition e)
        {
            switch (e.id)
            {
            case 11_779, 11_802: copy.answer(sparedMinions >= 2); break;             // Upper Back Pain, 10 players
            case 11_780, 11_801: copy.answer(sparedMinions >= 4); break;             // and 25
            case 11_838, 11_839, 11_861, 11_862: copy.answer(sparedMinions >= 2); break; // Three Sixty Pain Spike
            case 12_338, 12_339, 12_340, 12_344, 12_345, 12_346: copy.answer(attempts >= 25); break; // ... to Skill
            case 12_341, 12_342, 12_347, 12_348: copy.answer(attempts >= 45); break; // ... to Mad Skill
            case 12_343, 12_349, 12_350: copy.answer(attempts >= 50); break;         // ... to Insanity, realm first
            case 12_358, 12_359: copy.answer(attempts >= 50 && !raiderFell); break;  // ... to Immortality
            case 12_360: copy.answer(attempts == 50 && dedicatedGear == DedicatedGear.eligible); break;
            default: break;
            }
        }

        private uint trophy(uint mode) const
        {
            const rank = attempts >= 50 ? 3 : attempts >= 45 ? 2 : attempts >= 25 ? 1 : 0;
            return tribute[rank + ((mode & 1) ? 4 : 0)];
        }

        private void updateDisplay(ref InstanceContext copy)
        {
            copy.worldState(triesShown, (copy.difficulty & 2) != 0);
            copy.worldState(triesRemaining, attempts);
        }

        private void updateDoors(ref InstanceContext copy)
        {
            const idle = state != EncounterState.inProgress;
            foreach (door; [north, east, west])
                if (door)
                    copy.door(door, idle);
            if (main)
                copy.door(main, idle);
            if (ground && floorOpen)
                copy.building(ground, DestructionState.damaged);
            if (web)
                copy.door(web, !below || idle);
        }

        void on(ref InstanceContext copy, const ref Asked e)
        {
            switch (e.id)
            {
            case trialMode: copy.answer(copy.difficulty); break;
            case trialRound: copy.answer(next); break;
            case trialState: copy.answer(state); break;
            case trialAttempts: copy.answer(attempts); break;
            case trialTeam: copy.answer(horde); break;
            default: break;
            }
        }
    }

    @creature("npc_wrath_barrett_ramsey")
    struct Ramsey
    {
        void on(ref CreatureContext me, const ref GossipHello e)
        {
            me.consume();
            if (me.askDungeon(trialState) != EncounterState.notStarted || !me.askDungeon(trialAttempts))
                return;
            enum string[5] round = ["The Northrend Beasts", "Lord Jaraxxus", "The Faction Champions",
                "The Val'kyr Twins", "The descent"];
            const next = me.askDungeon(trialRound);
            if (next < 0 || next >= round.length)
                return;
            GossipMenu menu;
            menu.add(GossipIcon.chat, round[next], beginTrial);
            me.sendGossip(e.player, 68, menu, withQuests: false);
        }

        void on(ref CreatureContext me, const ref GossipSelect e)
        {
            me.consume();
            if (e.action == beginTrial)
            {
                me.closeGossip(e.player);
                me.signalDungeon(beginTrial);
            }
        }
    }
}
