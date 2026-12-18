/**
 * Desolace: the old kodos tamed with the Kodo Kombobulator and led to Smeed Scrabblescrew ("Kodo
 * Roundup", 5561); the escorts of Dalinda Malem ("Return to Vahlarriel", 1440) and Melizza
 * Brimbuzzle out of the Maraudine camp ("Get Me Out of Here!", 6132); the Gizelton caravan guarded on its
 * roads ("Bodyguard for Hire", 5821; "Gizelton Caravan", 5943); and the Magram spectres.
 */
module dmangos.content.desolace;

import dmangos.scripting;

/**
 * An aged, dying or ancient kodo: the Kodo Kombobulator tames it, and it follows the player; at
 * Smeed's it stops, and the player talking to it there is the quest's credit. A minute later it goes.
 */
@creature("npc_aged_dying_ancient_kodo")
struct AgedDyingAncientKodo
{
    enum uint questKodoRoundup = 5561, smeed = 11_596, tamedKodo = 11_627, gossipFlag = 1;
    enum : uint { spellKombobulator = 18_153, spellKomboPlayerBuff = 18_172, spellKomboDespawnBuff = 18_377 }
    enum int saySmeedHome1 = -1_000_348; /// to -1000350, said by Smeed

    enum Step : ubyte { look, leave }
    Schedule!Step steps;
    EntityRef tamer;
    bool home, talked;

    void on(ref CreatureContext me, const ref SpellHit e)
    {
        if (e.spell != spellKombobulator || !e.caster.isPlayer || tamer)
            return;
        tamer = e.caster;
        me.castSpell(spellKomboPlayerBuff, e.caster, triggered: true);
        me.changeEntry(tamedKodo);
        me.castSelf(spellKomboDespawnBuff, triggered: true);
        me.follow(e.caster);
        steps.every(Step.look, 1.seconds);
        steps.after(Step.leave, 300.seconds); // Kodo Kombobulator Despawn's (18377) time, if never brought home
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.look:
            if (home || me.inCombat)
                break;
            if (const smeedRef = me.creatureNearby(smeed, 10))
            {
                home = true;
                me.sayOther(smeedRef, saySmeedHome1 - cast(int) me.random(3));
                me.follow(EntityRef.init);
                me.npcFlags(gossipFlag);
                steps.cancel(Step.look);
                steps.after(Step.leave, 60.seconds);
            }
            break;
        case Step.leave:
            if (me.inCombat)
                return cast(void) steps.after(Step.leave, 5.seconds);
            me.despawn(1); // back as a wild kodo
            break;
        }
    }

    void on(ref CreatureContext me, const ref GossipHello e)
    {
        if (!home || talked || e.player != tamer)
            return;
        talked = true;
        me.killCredit(e.player, tamedKodo); // the quest's "talk to" objective
        me.removeAura(e.player, spellKomboPlayerBuff);
        steps.after(Step.leave, 10.seconds);
    }
}

/// Dalinda Malem: led out of Thunder Axe Fortress (`script_waypoint` 5644).
@creature("npc_dalinda_malem")
struct DalindaMalem
{
    enum uint questReturnToVahlarriel = 1440;

    Escort escort = { despawnAfterMs: 1000 };

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.standState(StandState.kneel);
    }

    void on(ref CreatureContext me, const ref QuestAccepted e)
    {
        if (e.quest != questReturnToVahlarriel || escort.active)
            return;
        me.setFaction(EscortFaction.allianceNeutralPassive);
        me.unitFlags(UnitFlag.immuneToNpc, set: false);
        me.standState(StandState.stand);
        escort.start(me, e.player, e.quest);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (escort.reached(me, e) + 1 == 18)
            me.groupQuestEvent(escort.player, questReturnToVahlarriel);
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        escort.fail(me);
    }
}

/**
 * Melizza Brimbuzzle: out of her cage and through the Maraudine, who come after her twice; free at
 * the twelfth point (the quest), she runs on and tells of it at the end of her path, Hornizz
 * answering.
 */
@creature("npc_melizza_brimbuzzle")
struct MelizzaBrimbuzzle
{
    enum uint questGetMeOut = 6132, cage = 177_706, hornizz = 6019;
    enum : uint { maraudineMarauder = 4659, maraudineBonepaw = 4660, maraudineWrangler = 4655 }
    enum : int
    {
        sayStart = -1_000_784, sayFinish = -1_000_785, say1 = -1_000_786, say2 = -1_000_787, say3 = -1_000_788,
        sayHornizz1 = -1_010_030, sayHornizz2 = -1_010_031,
    }

    private static immutable Location[2] marauderAt = [Location(-1291.492f, 2644.650f, 111.556f),
        Location(-1306.730f, 2675.163f, 111.561f)];
    private static immutable wranglerAt = Location(-1393.194f, 2429.465f, 88.689f);

    enum Step : ubyte { free }
    Schedule!Step steps;
    // At the last point: his thanks, then on to Hornizz, who answers.
    static immutable Beat[] ending = [
        { at: 2000, say: say1 },
        { at: 6000, say: say2 },
        { at: 11_000, say: say3 },
        { at: 15_000, call: "onward" },
        { at: 21_000, say: sayHornizz1, by: hornizz },
        { at: 31_000, say: sayHornizz2, by: hornizz },
    ];
    Sequence!(ending, "ending") scene;
    void onward(ref CreatureContext me) { escort.paused = false; }
    Escort escort = { despawnAfterMs: 1000 };

    void on(ref CreatureContext me, const ref QuestAccepted e)
    {
        if (e.quest != questGetMeOut || escort.active)
            return;
        escort.start(me, e.player, e.quest);
        if (const cageRef = me.objectNearby(cage, 5))
            me.useObject(cageRef);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        const point = escort.reached(me, e);
        if (point == uint.max)
            return;
        switch (point + 1)
        {
        case 1:
            me.say(sayStart, escort.player);
            me.setFaction(EscortFaction.neutralNeutralPassive);
            break;
        case 4:
            foreach (at; marauderAt)
                foreach (_; 0 .. 2)
                    me.attack(me.summon(maraudineMarauder, near(me, at, 7)), me.self);
            break;
        case 9:
            foreach (_; 0 .. 3)
            {
                me.attack(me.summon(maraudineBonepaw, near(me, wranglerAt, 10)), me.self);
                me.attack(me.summon(maraudineWrangler, near(me, wranglerAt, 10)), me.self);
            }
            break;
        case 12:
            escort.paused = true;
            steps.after(Step.free, 1.seconds);
            break;
        case 19:
            escort.paused = true;
            scene.start();
            break;
        default:
            break;
        }
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.free:
            me.say(sayFinish, escort.player);
            me.groupQuestEvent(escort.player, questGetMeOut);
            me.setFaction(0);
            escort.run = true;
            escort.paused = false;
            break;
        }
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        escort.fail(me);
        steps.clear();
        scene.stop();
    }

    private static Location near(ref CreatureContext me, Location at, int radius)
    {
        const span = 2 * radius + 1;
        return Location(at.x + (cast(int) me.random(span) - radius), at.y + (cast(int) me.random(span) - radius), at.z);
    }
}

/// Rigger Gizelton's word to Cork: "Gizelton Caravan" was taken from him.
enum Tag caravanQuestTaken = tag!"desolace.caravan_quest_taken";

/**
 * Cork Gizelton, at the head of the Gizelton caravan on its round of Desolace (`waypoint_path` 19019, his
 * formation's path; Rigger and the two kodos follow him). "Bodyguard for Hire" (5821) taken from him, or
 * "Gizelton Caravan" (5943) from Rigger, he leads the caravan along that quest's road (`waypoint_path` 11625, or
 * 11626 for Rigger's); at its end the quest's event for the player and the group, and the caravan goes on with its
 * round from the road's end (point 33, or 100). One of the caravan dead, the quests fail for the player and the
 * group once he is out of his fight, or a minute on, and the caravan goes (back at its respawn); the player lost
 * fails the escort as any.
 *
 * Facts from CMaNGOS's `desolace.cpp` (the paths, the points to go on from, the minute) and the world DB. His own:
 * the caravan watched each second (CMaNGOS hears of a death from the creature group), his own fight for the
 * group's, the player who took Rigger's quest found near Cork, and the round walked as its points say (CMaNGOS
 * runs it).
 */
@creature("npc_cork_gizelton")
struct CorkGizelton
{
    enum uint questBodyguard = 5821, questCaravan = 5943, rigger = 11_626, kodo = 11_564, roundPath = 19_019,
        northRoad = 11_625, southRoad = 11_626, roundAfterNorth = 33, roundAfterSouth = 100;

    // own timers: the caravan watched for a death each second; a minute's grace after one.
    enum Step : ubyte { watch, giveUp }
    Schedule!Step steps;
    Escort escort;
    EntityRef[3] caravan; /// Rigger and the kodos
    bool leading, failing;

    void on(ref CreatureContext me, const ref QuestAccepted e)
    {
        if (e.quest == questBodyguard)
            lead(me, e.player, e.quest, northRoad);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id != caravanQuestTaken)
            return;
        EntityRef[8] near;
        foreach (p; near[0 .. me.playersNearby(40, near[])])
            if (me.questStatus(p, questCaravan) == QuestProgress.incomplete)
                return lead(me, p, questCaravan, southRoad);
    }

    private void lead(ref CreatureContext me, EntityRef player, uint quest, uint road)
    {
        if (leading)
            return;
        leading = true;
        failing = false;
        caravan = caravan.init;
        me.creaturesNearby(rigger, 40, caravan[0 .. 1]);
        me.creaturesNearby(kodo, 40, caravan[1 .. 3]);
        escort.path = road;
        escort.start(me, player, quest);
        steps.every(Step.watch, 1.seconds);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        const index = escort.reached(me, e);
        if (index == uint.max || index + 1 < me.waypointCountOf(escort.path))
            return;
        // The road's end: the quest's event, and the caravan back on its round.
        me.groupQuestEvent(escort.player, escort.quest);
        me.walkTablePathFrom(roundPath, escort.path == northRoad ? roundAfterNorth : roundAfterSouth);
        escort.active = false;
        escort.finished = true;
        me.restoreNpcFlags();
        leading = false;
        steps.clear();
    }

    void on(ref CreatureContext me, Step step)
    {
        if (step == Step.giveUp)
            return lost(me);
        if (!escort.active)
            return leading && !escort.finished ? lost(me) : steps.clear(); // the player lost: the escort failed
        if (failing)
        {
            if (!me.inCombat)
                lost(me);
            return;
        }
        foreach (c; caravan)
            if (c && !me.alive(c))
            {
                failing = true;
                steps.after(Step.giveUp, 60.seconds);
                return;
            }
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        if (leading)
            lost(me);
    }

    /// The caravan lost: both quests fail for the player and the group, and the caravan goes.
    private void lost(ref CreatureContext me)
    {
        if (escort.player)
        {
            me.groupFailQuest(escort.player, questBodyguard);
            me.groupFailQuest(escort.player, questCaravan);
        }
        escort.active = false;
        leading = failing = false;
        steps.clear();
        foreach (c; caravan)
            if (c)
                me.despawn(c);
        me.despawn();
    }
}

/// Rigger Gizelton: "Gizelton Caravan" taken from him, Cork leads the caravan for it.
@creature("npc_rigger_gizelton")
struct RiggerGizelton
{
    void on(ref CreatureContext me, const ref QuestAccepted e)
    {
        if (e.quest == CorkGizelton.questCaravan)
            me.signal(me.creatureNearby(11_625, 100), caravanQuestTaken); // Cork Gizelton
    }
}

/// A Magram spectre: rises with its glow and a moan; in a fight, the Curse of Magrami once.
@creature("npc_magrami_spectre")
struct MagramiSpectre
{
    enum : uint { spellCurse = 18_159, spellGhostSpawnIn = 17_321, spellBlueAura = 17_327, spellGreenAura = 18_951,
        spellChillingTouch = 18_146, factionHostile = 16 }
    enum int sayEmote1 = -1_001_226;

    enum Step : ubyte { curse }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.castSelf(spellGhostSpawnIn);
        me.castSelf(spellBlueAura);
        me.castSelf(spellChillingTouch);
        me.say(sayEmote1 - cast(int) me.random(2));
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        steps.after(Step.curse, 4.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (me.inCombat)
            me.castSpell(spellCurse);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point != 1)
            return;
        me.removeAura(me.self, spellBlueAura);
        me.castSelf(spellGreenAura);
        me.setFaction(factionHostile);
    }
}

unittest
{
    import dmangos.content.testing;
    alias self = dmangos.content.desolace;

    // A kodo tamed, led to Smeed, talked to: the credit, and it goes.
    auto k = Driven!self("npc_aged_dying_ancient_kodo", 4700);
    k.raise(SpellHit(hero, AgedDyingAncientKodo.spellKombobulator));
    assert(k.host.did("become 11627") && k.host.did("follow"));
    k.raise(GossipHello(hero));
    assert(!k.host.did("credit 11627"), "not before Smeed's");
    k.host.nearby[AgedDyingAncientKodo.smeed] = creatureRef(AgedDyingAncientKodo.smeed);
    k.run(1000);
    assert(k.host.did("npc flags 1") && k.host.did("unfollow"));
    k.raise(GossipHello(hero));
    assert(k.host.did("credit 11627"));
    k.run(10_000);
    assert(k.host.did("despawn"));

    // Melizza: out of the cage, ambushed, free at twelve; the tale at nineteen.
    auto m = Driven!self("npc_melizza_brimbuzzle", 12_277, 24);
    m.host.nearby[MelizzaBrimbuzzle.cage] = EntityRef(0xF110_0000_0000_0002);
    m.raise(QuestAccepted(hero, MelizzaBrimbuzzle.questGetMeOut));
    m.walkTo(11);
    assert(m.host.summons == 10 && m.host.did("faction 113"));
    m.run(1000);
    assert(m.host.did("group event 6132") && m.host.did("faction 0"));
    m.run(100);
    m.walkTo(18);
    m.run(15_200);
    assert(m.host.did("say -1000788") && m.host.did("move 19"));

    // The caravan: Cork leads it on Rigger's quest; at the road's end the event, and its round again.
    auto cork = Driven!self("npc_cork_gizelton", CorkGizelton.northRoad, 3);
    cork.host.nearby[CorkGizelton.rigger] = creatureRef(CorkGizelton.rigger);
    cork.host.heroNear = true;
    cork.host.quests[CorkGizelton.questCaravan] = QuestProgress.incomplete;
    cork.raise(Signal(creatureRef(CorkGizelton.rigger), caravanQuestTaken));
    cork.walkTo(2);
    assert(cork.host.did("group event 5943") && cork.host.did("table path 19019 from 100") && !cork.busy);

    // Rigger dead on the road: once Cork is out of his fight, both quests fail and the caravan goes.
    auto lost = Driven!self("npc_cork_gizelton", CorkGizelton.northRoad, 3);
    lost.host.nearby[CorkGizelton.rigger] = creatureRef(CorkGizelton.rigger);
    lost.raise(QuestAccepted(hero, CorkGizelton.questBodyguard));
    lost.host.dead[creatureRef(CorkGizelton.rigger)] = true;
    lost.run(2100);
    assert(lost.host.did("group fail 5821") && lost.host.did("despawn 11626") && lost.host.did("despawn"));
}
