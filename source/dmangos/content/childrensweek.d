/**
 * Children's Week in Outland (2.4.3): the Blood Elf (Salandria, 22817) and Draenei (Dornaa, 22818) orphans that
 * follow the players who took them, at the places their quests take them.
 *
 * Facts from CMaNGOS-tbc's `childrens_week_tbc.cpp` (the places' triggers and their quests, each visit's order, its
 * pauses and points, who says what), the world DB (the lines; the soldiers' and adventurer's paths in
 * `creature_def_waypoint`) and 2.4.3's Spell.dbc (each spell cast below is there).
 * - Within 20 yards of one of its quests' triggers, its owner on that quest (not yet done), the quest's event is done
 *   and the child plays its visit: the Dark Portal (a soldier of its side comes and speaks, and goes back
 *   through), the Caverns of Time (Zaladormu woken, his Warden come, his judgement), Sporeggar (Hch'uu met), the
 *   Throne of the Elements (too close to the fire), the Silvermoon concert (Spotlight, the band's cheers), Auchindoun
 *   (the meeting stone, Ritual of Summoning and the adventurer who comes and leaves), Aeris Landing (Jheel and
 *   Gezhe), the Seat of the Naaru (O'ros's blessing), the Exodar's Farseer Nobundo (his pause, the elements called);
 *   then it follows its owner again.
 * Done differently: the Dark Portal's soldier and Auchindoun's adventurer are summoned by the child (their spells'
 * summoning chains, a periodic trigger and a summoning portal, are not followed); some lines CMaNGOS has the child say
 * are its friends' (Jheel's, Gezhe's), and Sporeggar's last is its own last line, not the third again. Not done: the
 * soldier's
 * roars (no script call has another creature emote), Jheel's and Hch'uu's talking and turning; the Farseer's elementals
 * (their spells, 39607 to 39612, are not in 2.4.3's Spell.dbc); the old Silvermoon quest.
 */
module dmangos.content.childrensweek;

import dmangos.scripting;

private enum uint bloodElfChild = 22_817, jheel = 22_836, gezhe = 18_265, farseer = 17_204, zaladormu = 19_934,
    warden = 19_951, hchuu = 22_823, meetingStone = 184_458, adventurer = 23_133, triggerLvl70Etc = 26_400;

/// What a beat of a visit does beside its words.
private enum Act : ubyte
{
    none,
    run,          /// runs to its point, the next beat on arrival
    walk,         /// ditto, walking
    toStone,      /// runs to Auchindoun's meeting stone, ditto
    toOwner,      /// runs back to its owner, ditto
    toFarseer,    /// runs to Farseer Nobundo and pauses his round, ditto
    summonSoldier,/// a soldier of its side by the Dark Portal
    soldierIn,    /// the soldier steps up
    soldierRoar,  /// the soldier's roar (no call makes another creature emote: a pause)
    soldierOut,   /// the soldier goes back through, gone in two minutes
    faceFriend,   /// it faces the friend the beat's speaker names
    wardenComes,  /// the Warden of Time runs to it
    wakeDragon,   /// Zaladormu stands
    wardenHome,   /// the Warden goes back
    sleepDragon,  /// Zaladormu sleeps again
    talking,      /// it talks (its emote state)
    quiet,        /// it stops
    spotlight,    /// Spotlight
    cheer,        /// the band's cheer
    ritual,       /// the portal and Ritual of Summoning: the adventurer comes
    adventurerOut,/// the adventurer leaves
    blessing,     /// O'ros's blessing, on it and its owner
    callElements, /// its words only (the spells are not in 2.4.3)
    resumeFarseer,/// the Farseer's round again
}

/// A beat of a visit: its words (by `by`, a creature within 50 yards, or the child; whispered to the owner with
/// `toOwner`), what it does, the milliseconds to the next (none after a move: its arrival).
private struct Step
{
    int say;
    uint by;
    bool toOwner;
    Act act;
    uint wait;
    Location at;
}

/// A visit: its trigger, the quests (the Alliance's and the Horde's, 0 if only one side has it) and its beats.
private struct Visit
{
    uint trigger, allianceQuest, hordeQuest, delay;
    immutable(Step)[] steps;
}

private static immutable Visit[] visits = [
    // The Dark Portal: "By the Light!" / "Whoa, no way!"; the gape; "For our children ...!" / "For the younglings! ..."
    { 22_833, 10_952, 10_951, 1000, [
        { by: 2, act: Act.run, at: Location(-248.75f, 959.57f, 84.36f) },
        { by: 2, act: Act.summonSoldier, wait: 3500 }, { act: Act.soldierIn, wait: 8000 }, { wait: 1500 },
        { by: 1, wait: 1000 }, { act: Act.soldierRoar, wait: 2500 }, { act: Act.soldierOut } ] },
    // The Caverns of Time: the jaw nearly hits the ground; "WAIT!"; "Wow, he's a big one! ..." / "Okay, I like! ...";
    // "This girl has done nothing, ..."; "Go in peace, child."; "Scary!"
    { 22_872, 10_962, 10_963, 3000, [
        { by: 2, act: Act.faceFriend, wait: 5000 }, { act: Act.wardenComes, wait: 2000 },
        { act: Act.wakeDragon, wait: 500 }, { say: -1_015_169, by: zaladormu, wait: 1000 },
        { by: 2, toOwner: true, wait: 3000 }, { say: -1_015_170, by: zaladormu, act: Act.wardenHome, wait: 5000 },
        { say: -1_015_171, by: zaladormu, wait: 5000 }, { by: 2, toOwner: true, act: Act.sleepDragon, wait: 1000 } ] },
    // Sporeggar: "Hch'uu!!!"; "Salandria?  Salandria!!!"; the two catch up; "Thank you for bringing me here ..."
    { 22_829, 0, 10_945, 1000, [
        { say: -1_015_175, act: Act.run, at: Location(215.63f, 8507.51f, 24.27f) },
        { by: hchuu, act: Act.faceFriend, wait: 2000 }, { say: -1_015_176, by: hchuu, wait: 1000 },
        { say: -1_015_177, act: Act.talking, wait: 18_000 }, { say: -1_015_178, toOwner: true, act: Act.quiet } ] },
    // The Throne of the Elements: "Hah, it's true! ..."; "Ow!  Hot!!"; "Heh, I got a little too close. ..."
    { 22_839, 0, 10_953, 1000, [
        { say: -1_015_179, toOwner: true, act: Act.run, at: Location(-716.19f, 6943.26f, 32.34f) },
        { say: -1_015_180, act: Act.toOwner }, { say: -1_015_181, toOwner: true } ] },
    // Silvermoon's concert: "Hello sir, I'm ready to rock!"; the waved hands; "Hey guys, I'm your biggest fan! ...";
    // "Check this out guys! ..."; the air guitar
    { triggerLvl70Etc, 0, 11_975, 1000, [
        { act: Act.run, at: Location(9495.88f, -7328.12f, 14.37f) }, { say: -1_015_182, wait: 5000 },
        { act: Act.run, at: Location(9507.84f, -7324.84f, 14.12f) }, { say: -1_015_183, wait: 1500 },
        { say: -1_015_184, wait: 4000 }, { say: -1_015_185, wait: 3500 }, { say: -1_015_186, wait: 1500 },
        { act: Act.spotlight, wait: 1500 }, { act: Act.cheer, wait: 5500 }, { act: Act.cheer, wait: 1500 } ] },
    // Auchindoun: "Oh wow!"; the stone examined; "Is this where all of the adventurers come from? ..."; "Thank you for
    // the summon, little one. ..."; "The next person who asks me for a potion ..."; "That was neat!"
    { 22_831, 10_950, 0, 1500, [
        { say: -1_015_187, act: Act.toStone }, { say: -1_015_144, wait: 1500 },
        { say: -1_015_145, toOwner: true, act: Act.ritual, wait: 1500 },
            { say: -1_015_146, by: adventurer, wait: 3500 },
        { act: Act.adventurerOut, wait: 2500 }, { say: -1_015_147, by: adventurer, wait: 2000 },
        { say: -1_015_148, toOwner: true, wait: 1000 } ] },
    // Aeris Landing: "Jheel!!!"; "Dornaa!!!"; the hug; "See you soon, big brother!"; "Back to your studies, boy!";
    // "Yes, sir."; "I hope that Jheel will be able to come back ..."
    { 22_838, 10_954, 0, 1000, [
        { say: -1_015_149, act: Act.run, at: Location(-2080.98f, 8555.51f, 23.48f) },
        { say: -1_015_150, by: jheel, wait: 3000 }, { say: -1_015_151, act: Act.talking, wait: 16_500 },
        { say: -1_015_152, wait: 2500 }, { say: -1_015_153, by: gezhe, wait: 2500 },
            { say: -1_015_154, by: jheel, wait: 2500 },
        { say: -1_015_155, toOwner: true, act: Act.quiet, wait: 1000 } ] },
    // The Seat of the Naaru: the blessing by O'ros; "O'ros says that he wants to talk with you."; "Tee hee, ..."
    { 22_851, 10_956, 0, 1000, [
        { say: -1_015_156, act: Act.walk, at: Location(-3895.90f, -11662.84f, -303.94f) },
        { act: Act.blessing, wait: 5500 }, { say: -1_015_157, toOwner: true, wait: 15_000 },
            { say: -1_015_158, wait: 1000 } ] },
    // The Farseer: "You're the man from my dream!"; "Indeed I am, child. ..."; "You mean, I can do it here, too?";
    // "Try."; the elements summoned; "I did it, I did it!!!"; "Amazing, Dornaa.  Truly amazing!"
    { 22_905, 10_968, 0, 1000, [
        { act: Act.toFarseer }, { say: -1_015_159, by: 0, act: Act.faceFriend, wait: 4000 },
        { say: -1_015_160, by: farseer, wait: 5500 }, { say: -1_015_161, wait: 5500 },
            { say: -1_015_162, by: farseer, wait: 5500 },
        { say: -1_015_163, act: Act.callElements, wait: 3000 }, { say: -1_015_164, wait: 500 },
        { say: -1_015_165, by: farseer, wait: 11_000 }, { act: Act.resumeFarseer } ] },
];

/// The Dark Portal's and the Caverns' lines by side (the Alliance's, the Horde's): `by: 1` the soldier's, `by: 2`
/// the child's.
private static immutable int[2][3] portalLines = [[-1_015_138, -1_015_141], [-1_015_139, -1_015_142],
    [-1_015_140, -1_015_143]];
private static immutable int[2][3] cavernsLines = [[-1_015_166, -1_015_172], [-1_015_167, -1_015_173],
    [-1_015_168, -1_015_174]];

/// An Outland orphan of Children's Week (see the module's comment).
@creature("npc_child_tbc")
struct ChildTbc
{
    // own timers: its look about for its quests' places each second, and its visits' pauses.
    enum Beat : ubyte { look, next }
    Schedule!Beat steps;
    size_t visit = size_t.max; /// the visit playing
    ubyte step, portalLine, cavernsLine;
    EntityRef friend; /// the soldier or the adventurer it brought

    void on(ref CreatureContext me, const ref Spawned e) { steps.every(Beat.look, 1.seconds); }

    private bool horde(ref CreatureContext me) { return me.self.entry == bloodElfChild; }

    void on(ref CreatureContext me, Beat beat)
    {
        if (beat == Beat.next)
            return play(me);
        if (visit != size_t.max)
            return;
        const owner = me.owner;
        if (!owner.isPlayer)
            return;
        foreach (i, ref v; visits)
        {
            const quest = horde(me) ? v.hordeQuest : v.allianceQuest;
            if (!quest || !me.creatureNearby(v.trigger, 20) || me.questStatus(owner, quest) != QuestProgress.incomplete)
                continue;
            me.questEvent(owner, quest);
            visit = i;
            step = portalLine = cavernsLine = 0;
            steps.after(Beat.next, v.delay.msecs);
            return;
        }
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (visit != size_t.max && e.point == 1)
            steps.after(Beat.next, 1.msecs);
    }

    /// The visit's next beat.
    private void play(ref CreatureContext me)
    {
        const v = visits[visit];
        if (step >= v.steps.length)
        {
            visit = size_t.max;
            me.follow(me.owner);
            return;
        }
        const s = v.steps[step++];
        speak(me, s);
        if (!act(me, s))
            steps.after(Beat.next, (s.wait ? s.wait : 1).msecs);
    }

    /// The beat's words, by whoever says them.
    private void speak(ref CreatureContext me, const ref Step s)
    {
        const owner = s.toOwner ? me.owner : EntityRef.init;
        const side = horde(me) ? 1 : 0;
        if (s.by == 1) // the soldier
        {
            if (friend)
                me.sayOther(friend, portalLines[portalLine++][side]);
            return;
        }
        if (s.by == 2) // the child's line by side
        {
            const lines = visits[visit].trigger == 22_833 ? portalLines : cavernsLines;
            me.say(lines[visits[visit].trigger == 22_833 ? portalLine++ : cavernsLine++][side], owner);
            return;
        }
        if (!s.say)
            return;
        if (!s.by)
            return cast(void) me.say(s.say, owner);
        const speaker = s.by == adventurer ? friend : me.creatureNearby(s.by, 50);
        if (speaker)
            me.sayOther(speaker, s.say, owner);
    }

    /// What the beat does; true if it moves (the next beat on arrival).
    private bool act(ref CreatureContext me, const ref Step s)
    {
        Location at;
        final switch (s.act)
        {
        case Act.none:
            return false;
        case Act.run, Act.walk:
            me.moveTo(s.at, 1, run: s.act == Act.run);
            return true;
        case Act.toStone:
            const stone = me.objectNearby(meetingStone, 30);
            if (!stone || !me.locationOf(stone, at))
                return false;
            me.moveTo(Location(at.x + 5, at.y, at.z), 1, run: true);
            return true;
        case Act.toOwner:
            if (!me.locationOf(me.owner, at))
                return false;
            me.moveTo(at, 1, run: true);
            return true;
        case Act.toFarseer:
            const nobundo = me.creatureNearby(farseer, 100);
            if (!nobundo || !me.locationOf(nobundo, at))
                return false;
            me.pausePathOf(nobundo, paused: true);
            me.moveTo(at, 1, run: true);
            return true;
        case Act.summonSoldier:
            friend = me.summon(horde(me) ? 23_171 : 23_170, Location(-249.9f, 957, 84.4f), 180_000);
            break;
        case Act.soldierIn:
            if (friend)
                me.walkPathOf(friend, 1, run: true);
            break;
        case Act.soldierRoar:
            break;
        case Act.soldierOut:
            if (friend)
            {
                me.walkPathOf(friend, 2, run: true);
                me.despawn(friend, 120_000);
            }
            break;
        case Act.faceFriend:
            const v = visits[visit].trigger;
            const who = me.creatureNearby(v == 22_872 ? zaladormu : v == 22_829 ? hchuu : farseer, 50);
            if (who)
                me.face(who);
            break;
        case Act.wardenComes:
            if (const w = me.creatureNearby(warden, 50))
                me.moveCreature(w, me.location, 1, run: true);
            break;
        case Act.wakeDragon, Act.sleepDragon:
            if (const z = me.creatureNearby(zaladormu, 50))
                me.standStateOf(z, s.act == Act.wakeDragon ? StandState.stand : StandState.sleep);
            break;
        case Act.wardenHome:
            if (const w = me.creatureNearby(warden, 50))
                me.sendHome(w);
            break;
        case Act.talking, Act.quiet:
            me.emoteState(s.act == Act.talking ? 1 : 0);
            break;
        case Act.spotlight:
            me.castSelf(46_975);
            break;
        case Act.cheer:
            if (const trigger = me.creatureNearby(triggerLvl70Etc, 40))
                me.castSpell(46_974, trigger);
            break;
        case Act.ritual:
            me.castSelf(40_235); // OCW Auchindoun Summon Portal
            me.castSelf(40_335); // Ritual of Summoning
            at = me.location;
            friend = me.summon(adventurer, Location(at.x + 3, at.y + 3, at.z), 120_000);
            if (friend)
            {
                me.castAs(friend, 40_337, me.self); // Adventurer's Arrival
                me.face(friend);
            }
            break;
        case Act.adventurerOut:
            if (friend)
                me.walkPathOf(friend, 1, run: true);
            break;
        case Act.blessing:
            me.castSelf(39_542); // Blessing of O'ros
            me.castSpell(39_826, me.owner);
            break;
        case Act.callElements:
            break;
        case Act.resumeFarseer:
            if (const nobundo = me.creatureNearby(farseer, 100))
                me.pausePathOf(nobundo, paused: false);
            break;
        }
        return false;
    }
}

unittest
{
    import dmangos.content.testhost : Driven;

    // Salandria at the Throne of the Elements: nothing without her owner; with one on the quest, the visit.
    auto c = Driven!(dmangos.content.childrensweek).make("npc_child_tbc");
    c.host.nearby[22_839] = EntityRef(0xF130_0000_0000_0001 | (ulong(22_839) << 24));
    c.raise(Spawned());
    c.tick(1000);
    assert(!c.host.did("say -1015179"), "nobody's child");
    c.host.me = EntityRef(0xF130_0000_0000_0001 | (ulong(bloodElfChild) << 24));
    c.host.owner = c.host.player;
    c.tick(2100);
    assert(c.host.did("say -1015179"), "the visit begins");
}
