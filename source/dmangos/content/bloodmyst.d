/**
 * Bloodmyst Isle: Demolitionist Legoso's demolition of the Vector Coil ("Ending Their World", 9759): his run with the
 * player to the coil, the first charges set, counted down and blown, the coil's fires; Sironas's siphon, the second
 * charges, her fight, and his farewell.
 *
 * Facts from CMaNGOS-tbc's `bloodmyst_isle.cpp` (points, beats, facings, lines), the world DB (his path, the
 * explosives and fires, Sironas's EventAI) and 2.4.3's Spell.dbc. Done differently: the fires of each support are
 * those within 80 (the first) or 88 yards (the second) of where he blows it, which parts the two as CMaNGOS's height
 * test does; Sironas's fall is heard from her AI event (type 5 at her death) and also seen, a second apart.
 */
module dmangos.content.bloodmyst;

import dmangos.scripting;

/**
 * Demolitionist Legoso: walks his path running with the player; at the coil's foot he kneels and sets charges, counts
 * down and blows them, cheers and goes on; at Sironas he sets more, counts down, blows the support, and she fights
 * him; she slain, the quest's event and his words, and he walks on.
 */
@creature("npc_demolitionist_legoso")
struct DemolitionistLegoso
{
    enum uint quest = 9759, sironas = 17_678, explosives1 = 182_088, explosives2 = 182_091;
    enum uint fireLarge = 182_090, fireSmall = 182_089, emoteCheer = 71;

    Escort escort = { despawnAfterMs: 5000 };

    static immutable Beat[] firstCharges = [
        { at: 10_000, call: "keepThemOff" },
        { at: 28_000, say: -1_001_200, call: "chargesSet" }, // "That'll do it! Quickly, take cover!"
    ];
    static immutable Beat[] firstBlast = [
        { at: 1000, say: -1_001_201 }, // "3..."
        { at: 2000, say: -1_001_202 }, // "2..."
        { at: 3000, say: -1_001_203 }, // "1..."
        { at: 5000, call: "blow" },
        { at: 6000, emote: emoteCheer },
        { at: 8000, say: -1_001_204 }, // "Don't get too excited, hero, that was the easy part. ..."
        { at: 14_000, call: "firstFires" },
    ];
    static immutable Beat[] nether = [
        { at: 0, say: -1_001_205 }, // "What in the Nether is that?!?!"
        { at: 3000, call: "beReady" },
    ];
    static immutable Beat[] siphon = [
        { at: 0, say: -1_001_207 }, // "Blessed Light! She's siphoning energy right out of the Vector Coil!"
        // "Cover me, we have to do this quickly. Once I blow the support on this side, ..."
        { at: 5000, say: -1_001_208 },
    ];
    static immutable Beat[] secondCharges = [
        { at: 10_000, say: -1_001_209 }, // "I've almost got it! Just a little more time..."
        { at: 27_000, call: "takeCover" },
        { at: 31_000, call: "secondSet" },
    ];
    static immutable Beat[] secondCount = [
        { at: 1000, say: -1_001_201 }, // "3..."
        { at: 2000, say: -1_001_202 }, // "2..."
        { at: 3000, say: -1_001_203 }, // "1..."
    ];
    static immutable Beat[] sironasFight = [
        { at: 0, say: -1_001_211, call: "blowSupport" }, // "Holy mother of O'ros!"
        { at: 1000, call: "sironasFights" },
    ];
    static immutable Beat[] ending = [
        { at: 5000, say: -1_001_212 }, // "I... I can't believe it's over. You did it! ..."
        { at: 7000, emote: emoteCheer, call: "credit" },
        { at: 14_000, say: -1_001_213 }, // "Get back to Blood Watch. I'll see you there..."
        { at: 19_000, call: "onward" },
    ];
    Sequence!(firstCharges, "firstCharges") charges1;
    Sequence!(firstBlast, "firstBlast") blast1;
    Sequence!(nether, "nether") netherScene;
    Sequence!(siphon, "siphon") siphonScene;
    Sequence!(secondCharges, "secondCharges") charges2;
    Sequence!(secondCount, "secondCount") count2;
    Sequence!(sironasFight, "sironasFight") fight;
    Sequence!(ending, "ending") epilogue;

    // own timers: a look each second whether Sironas still stands, while he waits on her fight.
    enum Step : ubyte { watchSironas }
    Schedule!Step steps;
    EntityRef[5] charges; /// the explosives of the site he works at
    bool fighting, ended;

    void on(ref CreatureContext me, const ref QuestAccepted e)
    {
        if (e.quest != quest || escort.active)
            return;
        fighting = ended = false;
        me.say(-1_000_185, e.player); // "There's no turning back now, $n. Stay close and watch my back."
        me.setFaction(EscortFaction.allianceNeutralActive);
        escort.start(me, e.player, quest, run: true);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        const index = escort.reached(me, e);
        if (index == uint.max)
            return;
        switch (index + 1)
        {
        case 23: me.say(-1_000_186); break; // "There it is! Do you see where the large red crystal is jutting out ..."
        case 24:
            me.say(-1_001_198); // "Cover me!"
            escort.paused = true;
            me.faceAngle(1.334f);
            me.standState(StandState.kneel);
            charges1.start();
            break;
        case 26:
            escort.paused = true;
            me.faceAngle(1.099f);
            blast1.start();
            break;
        case 34:
            me.faceAngle(0.942f);
            netherScene.start();
            break;
        case 36:
            me.faceAngle(0.862f);
            siphonScene.start();
            break;
        case 38:
            escort.paused = true;
            me.faceAngle(5.961f);
            me.standState(StandState.kneel);
            charges2.start();
            break;
        case 39:
            me.faceAngle(5.654f);
            count2.start();
            break;
        case 40:
            escort.paused = true;
            fight.start();
            break;
        default: break;
        }
    }

    // "It won't be much longer, $n. ..."
    void keepThemOff(ref CreatureContext me)
    {
        me.say(-1_001_199, escort.player);
    }
    void beReady(ref CreatureContext me) { me.say(-1_001_206, escort.player); } // "Be ready for anything, $n."
    void takeCover(ref CreatureContext me) { me.say(-1_001_210, escort.player); } // "Take cover and be ready for ..."

    void chargesSet(ref CreatureContext me) { setCharges(me, explosives1); }
    void secondSet(ref CreatureContext me) { setCharges(me, explosives2); }

    private void setCharges(ref CreatureContext me, uint entry)
    {
        escort.paused = false;
        me.standState(StandState.stand);
        me.emoteState(0);
        me.respawnObjectsNear(entry, 10, 300);
        charges[] = EntityRef.init;
        me.objectsNearby(entry, 10, charges[]);
    }

    void blow(ref CreatureContext me)
    {
        foreach (c; charges)
            if (c)
                me.useUpObject(c);
    }

    void firstFires(ref CreatureContext me)
    {
        me.respawnObjectsNear(fireLarge, 80, 300);
        me.respawnObjectsNear(fireSmall, 80, 300);
        escort.paused = false;
    }

    void blowSupport(ref CreatureContext me)
    {
        blow(me);
        if (const s = me.creatureNearby(sironas, 40))
        {
            me.face(s);
            me.interrupt(s);
        }
    }

    void sironasFights(ref CreatureContext me)
    {
        me.respawnObjectsNear(fireLarge, 88, 300);
        me.respawnObjectsNear(fireSmall, 88, 300);
        if (const s = me.creatureNearby(sironas, 40))
        {
            fighting = true;
            me.unitFlagsOf(s, UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
            me.attack(s, me.self);
            steps.every(Step.watchSironas, 1.seconds);
        }
    }

    void on(ref CreatureContext me, const ref AiEvent e)
    {
        if (e.type == 5 && e.from.entry == sironas && !me.alive(e.from))
            sironasFell(me);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (!me.creatureNearby(sironas, 80))
            sironasFell(me);
    }

    private void sironasFell(ref CreatureContext me)
    {
        if (!fighting || ended)
            return;
        ended = true;
        steps.cancel(Step.watchSironas);
        epilogue.start();
    }

    void credit(ref CreatureContext me) { me.groupQuestEvent(escort.player, quest); }
    void onward(ref CreatureContext me) { escort.paused = false; }

    void on(ref CreatureContext me, const ref Died e) { escort.fail(me); }
}

unittest
{
    import dmangos.content.testhost : Driven, creatureRef;

    auto legoso = Driven!(dmangos.content.bloodmyst).make("npc_demolitionist_legoso");
    legoso.host.pathLength = 40;
    legoso.host.objects[182_088] = [creatureRef(182_088, 1), creatureRef(182_088, 2)];
    legoso.raise(QuestAccepted(legoso.host.player, 9759));
    assert(legoso.host.did("say -1000185") && legoso.host.did("faction 231"));
    legoso.walk(23, 100); // (point 24: his first charges)
    legoso.tick(29_000);
    assert(legoso.host.did("say -1001200"));
    legoso.walk(25, 100);
    legoso.tick(15_000);
    assert(legoso.host.did("use up 182088") && legoso.host.did("say -1001204"));
    legoso.walk(37, 100);
    legoso.tick(32_000);
    legoso.host.nearby[17_678] = creatureRef(17_678);
    legoso.walk(39, 2000);
    assert(legoso.host.did("say -1001211") && legoso.host.did("flags of 17678 768"));
    legoso.host.nearby.remove(17_678);
    legoso.tick(21_000);
    assert(legoso.host.did("say -1001212") && legoso.host.did("group event 9759") && legoso.host.did("say -1001213"));
}
