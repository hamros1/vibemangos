/// The Arcatraz (map 552): Warden Mellichar's prison event, and Harbinger Skyriss.
///
/// The event, after CMaNGOS-tbc's `instance_arcatraz` and its Mellichar and Millhouse scripts (the only core that has
/// it; OregonCore and TrinityCore 3.3.5 leave Skyriss unspawned or static):
/// - A player who comes to Mellichar starts it: his sphere goes up and he opens the prison's pods one by one,
///   each with his own line and his targeting beam.
/// - Pod one: a Blazing Trickster or a Phase-Hunter. Pod two: Millhouse Manastorm, who joins the players.
///   Pod three: Akkiris Lightning-Waker or Sulfuron Magma-Thrower. Pod four: a Twilight or Blackwing Drakonaar.
/// - Each hostile prisoner's death opens the next pod; Millhouse's introduction does too.
/// - The last pod frees Harbinger Skyriss, who kills Mellichar and fights.
/// - A prisoner or Skyriss leaving the fight undoes it all; Mellichar is back a minute later.
///
/// Speech is broadcast text, which only a creature can say: the instance signals the speaker with the text.
/// Approximation: Skyriss's images are left to their summon spells.
module dmangos.content.arcatraz;

import dmangos.scripting;
import dmangos.scripting.encounter : between;

private enum : uint
{
    mellichar = 20904, millhouse = 20977, skyriss = 20912,
    trickster = 20905, phaseHunter = 20906, akkiris = 20908, sulfuron = 20909, twilightDrakonaar = 20910,
    blackwingDrakonaar = 20911,
    sealSphere = 184802, podAlpha = 183961, podBeta = 183963, podDelta = 183964, podGamma = 183962, podOmega = 183965,
    trialOfTenacity = 10886, // heroic: "Trial of the Naaru: Tenacity", done as Skyriss dies
}
private enum Tag say = tag!"arcatraz.say", start = tag!"arcatraz.start", slain = tag!"arcatraz.slain",
    introduced = tag!"arcatraz.millhouse_introduced", won = tag!"arcatraz.won";
private enum : uint
{
    targetAlpha = 36856, targetBeta = 36854, targetDelta = 36857, targetGamma = 36858, targetOmega = 36852,
    simpleTeleport = 12980, mindRend = 36859, bubble = 36849,
}

/// Where each pod's prisoner stands (CMaNGOS-tbc `aSummonPosition`).
private immutable Location[5] cells = [Location(478.326, -148.505, 42.56, 3.19), Location(413.292, -148.378, 42.56, 6.27),
    Location(420.179, -174.396, 42.58, 0.02), Location(471.795, -174.58, 42.58, 3.06), Location(445.763, -191.639, 44.64, 1.60)];
private enum roomCenter = Location(445.8804, -158.7055, 43.06898);

@instance("instance_arcatraz")
struct Arcatraz
{
    enum Step : ubyte
    {
        intro2, alpha, release1, beta, freeMillhouse, delta, release3, gamma, release4, omega, harbinger, welcome,
        aggro, wardenBack,
    }
    Schedule!(Step, 4) steps;
    EncounterState prison;
    @transient EntityRef warden, boss, gnome, prisoner;
    @transient EntityRef[uint] objects;
    @transient uint pod; // the last pod opened (1-5)

    void on(ref InstanceContext copy, const ref Restored e)
    {
        if (copy.entryKilled(skyriss))
            prison = EncounterState.done;
        else if (prison == EncounterState.inProgress)
            prison = EncounterState.notStarted;
    }

    void on(ref InstanceContext copy, const ref CreatureLoaded e)
    {
        if (e.creature.entry == mellichar)
            warden = e.creature;
    }

    void on(ref InstanceContext copy, const ref ObjectLoaded e)
    {
        switch (e.object.entry)
        {
        case sealSphere, podAlpha, podBeta, podDelta, podGamma, podOmega:
            objects[e.object.entry] = e.object;
            break;
        default:
            break;
        }
    }

    private void speak(ref InstanceContext copy, EntityRef speaker, uint text)
    {
        copy.signal(speaker, say, cast(int) text);
    }

    private void use(ref InstanceContext copy, uint entry)
    {
        if (auto object = entry in objects)
            copy.useObject(*object);
    }

    private void release(ref InstanceContext copy, uint entry, uint cell)
    {
        prisoner = copy.summon(entry, cells[cell], 0, copy.anyPlayer());
        if (prisoner)
            copy.castSpell(prisoner, simpleTeleport);
    }

    void on(ref InstanceContext copy, const ref Signal e)
    {
        if (e.id == start && (prison == EncounterState.notStarted || prison == EncounterState.failed))
        {
            prison = EncounterState.inProgress;
            pod = 0;
            use(copy, sealSphere);
            speak(copy, warden, 19103);
            steps.after(Step.intro2, 22.seconds);
        }
        else if (e.id == introduced && prison == EncounterState.inProgress && pod == 2)
        {
            speak(copy, warden, 19109);
            steps.after(Step.delta, 7.seconds);
        }
    }

    void on(ref InstanceContext copy, Step step)
    {
        if (step == Step.wardenBack)
            return copy.respawnCreature(warden);
        if (prison != EncounterState.inProgress)
            return;
        final switch (step)
        {
        case Step.intro2:
            speak(copy, warden, 19104);
            steps.after(Step.alpha, 7.seconds);
            break;
        case Step.alpha:
            openPod(copy, 1, targetAlpha, podAlpha, Step.release1);
            break;
        case Step.release1:
            speak(copy, warden, 19106);
            release(copy, copy.random(2) ? trickster : phaseHunter, 0);
            break;
        case Step.beta:
            openPod(copy, 2, targetBeta, podBeta, Step.freeMillhouse);
            break;
        case Step.freeMillhouse:
            gnome = copy.summon(millhouse, cells[1]);
            if (gnome)
                copy.castSpell(gnome, simpleTeleport);
            break;
        case Step.delta:
            openPod(copy, 3, targetDelta, podDelta, Step.release3);
            break;
        case Step.release3:
            release(copy, copy.random(2) ? akkiris : sulfuron, 2);
            copy.castSpell(warden, targetOmega);
            faceCell(copy, 4); // the boss's pod
            break;
        case Step.gamma:
            openPod(copy, 4, targetGamma, podGamma, Step.release4);
            break;
        case Step.release4:
            release(copy, copy.random(2) ? twilightDrakonaar : blackwingDrakonaar, 3);
            copy.castSpell(warden, targetOmega);
            faceCell(copy, 4); // the boss's pod
            break;
        case Step.omega:
            pod = 5;
            use(copy, podOmega);
            steps.after(Step.harbinger, 5.seconds);
            break;
        case Step.harbinger:
            boss = copy.summon(skyriss, cells[4]);
            if (!boss)
                return;
            copy.unitFlags(boss, UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
            copy.castSpell(boss, simpleTeleport);
            speak(copy, boss, 19112);
            steps.after(Step.welcome, 25.seconds);
            break;
        case Step.welcome:
            speak(copy, warden, 19114);
            copy.castSpell(boss, mindRend, warden);
            steps.after(Step.aggro, 3.seconds);
            break;
        case Step.aggro:
            speak(copy, boss, 19113);
            copy.unitFlags(boss, UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
            copy.signal(warden, slain); // Quiet Suicide (3617), a spell 2.4.3's client does not have
            use(copy, sealSphere);
            copy.attack(boss, copy.anyPlayer());
            break;
        case Step.wardenBack:
            break;
        }
    }

    /// Mellichar turns to the pod of `cell` (CMaNGOS's `SetFacingToObject`, at each pod's trigger).
    private void faceCell(ref InstanceContext copy, uint cell)
    {
        import std.math : atan2;

        Location at;
        if (warden && copy.locationOf(warden, at))
            copy.setFacing(warden, atan2(cells[cell].y - at.y, cells[cell].x - at.x));
    }

    private void openPod(ref InstanceContext copy, uint number, uint beam, uint object, Step next)
    {
        pod = number;
        faceCell(copy, number - 1);
        copy.castSpell(warden, beam);
        use(copy, object);
        steps.after(next, 7.seconds);
    }

    void on(ref InstanceContext copy, const ref CreatureDied e)
    {
        if (e.creature == boss && boss)
        {
            prison = EncounterState.done;
            copy.signal(gnome, won);
            copy.checkpoint();
            return;
        }
        if (e.creature != prisoner || prison != EncounterState.inProgress)
            return;
        prisoner = EntityRef.init;
        switch (pod)
        {
        case 1:
            speak(copy, warden, 19107);
            steps.after(Step.beta, 7.seconds);
            break;
        case 3:
            speak(copy, warden, 19110);
            steps.after(Step.gamma, 7.seconds);
            break;
        case 4:
            speak(copy, warden, 19111);
            steps.after(Step.omega, 8.seconds);
            break;
        default:
            break;
        }
    }

    void on(ref InstanceContext copy, const ref CreatureEvaded e)
    {
        if (prison != EncounterState.inProgress || !e.creature || (e.creature != prisoner && e.creature != boss))
            return;
        // Undone: the prisoners and Skyriss gone, the pods and the sphere back, Mellichar again in a minute.
        prison = EncounterState.failed;
        steps.clear();
        foreach (summoned; [prisoner, gnome, boss])
            if (summoned)
                copy.despawn(summoned);
        prisoner = gnome = boss = EntityRef.init;
        foreach (object; objects)
            copy.door(object, open: false);
        copy.despawn(warden);
        steps.after(Step.wardenBack, 60.seconds);
    }
}

/// Warden Mellichar: the pods' beam until a player comes; then his bubble, out of reach, and the event begins.
@creature("npc_warden_mellichar")
struct Mellichar
{
    // own timers: the idle beam at the boss pod five seconds after he appears (CMaNGOS-tbc's intro timer)
    enum Step : ubyte { idleBeam }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.combatMovement(on: false);
        steps.after(Step.idleBeam, 5.seconds);
    }

    void on(ref CreatureContext me, Step step) { me.castSelf(targetOmega); }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.interrupt();
        me.castSelf(bubble);
        me.unitFlags(UnitFlag.immuneToPlayer);
        me.reactState(Reaction.passive);
        me.signalDungeon(start);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == say)
            me.sayText(cast(uint) e.value);
        else if (e.id == slain)
            me.die();
    }
}

/// Millhouse Manastorm: freed from pod two, he talks, drinks and buffs, then joins the fight in the room's middle.
@creature("npc_millhouse_manastorm")
struct Millhouse
{
    // own timers: his spells are his script's, no spell list (CMaNGOS-tbc's npc_millhouse_manastorm timers)
    enum Step : ubyte
    {
        intro1, introduced, intro2, water, buffs, iceArmor, drink, ready, center,
        pyroblast, fireball, frostbolt, fireBlast, coneOfCold, arcaneMissiles,
    }
    Schedule!(Step, 16) steps;
    bool lowHealth;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc);
        steps.after(Step.intro1, 2.seconds);
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        lowHealth = false;
        steps.after(Step.pyroblast, between(me, 6000, 9000));
        steps.after(Step.fireball, between(me, 2500, 4000));
        steps.after(Step.frostbolt, between(me, 3000, 5000));
        steps.after(Step.fireBlast, between(me, 6000, 14000));
        steps.after(Step.coneOfCold, between(me, 7000, 12000));
        steps.after(Step.arcaneMissiles, between(me, 5000, 8000));
    }

    void on(ref CreatureContext me, Step step)
    {
        if (step >= Step.pyroblast)
            return fight(me, step);
        static immutable uint[Step.center] lines = [19108, 0, 19116, 19117, 19119, 0, 19120, 19121];
        static immutable uint[Step.center] spells = [0, 0, 0, 36879, 36880, 36881, 30024, 0]; // water, intellect, ice armor, drink
        static immutable uint[Step.center] waits = [10_000, 10_000, 18_000, 7000, 6000, 1000, 7000, 6000];
        if (step == Step.center)
        {
            me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
            me.standState(StandState.stand);
            me.moveTo(roomCenter, 1, run: true);
            return;
        }
        if (lines[step])
            me.sayText(lines[step]);
        if (spells[step])
            me.castSelf(spells[step]);
        if (step == Step.introduced)
            me.signalDungeon(introduced);
        steps.after(cast(Step)(step + 1), waits[step].msecs);
    }

    private void fight(ref CreatureContext me, Step step)
    {
        if (!me.inCombat)
            return;
        const victim = me.victim;
        final switch (step)
        {
        case Step.pyroblast:
            if (me.castSpell(33975, victim) == ActionResult.ok)
                me.sayText(19826);
            steps.after(step, 40.seconds);
            break;
        case Step.fireball:
            me.castSpell(14034, victim);
            steps.after(step, 4.seconds);
            break;
        case Step.frostbolt:
            me.castSpell(15497, victim);
            steps.after(step, between(me, 4000, 6000));
            break;
        case Step.fireBlast:
            me.castSpell(13341, victim);
            steps.after(step, between(me, 5000, 16000));
            break;
        case Step.coneOfCold:
            me.castSelf(12611);
            steps.after(step, between(me, 7000, 12000));
            break;
        case Step.arcaneMissiles:
            me.castSpell(33833, victim);
            steps.after(step, between(me, 5000, 8000));
            break;
        case Step.intro1, Step.introduced, Step.intro2, Step.water, Step.buffs, Step.iceArmor, Step.drink,
                Step.ready, Step.center:
            break;
        }
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (!lowHealth && e.after < 20)
        {
            lowHealth = true;
            me.sayText(19828);
        }
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id != won)
            return;
        me.sayText(19146); // "Who's bad? Who's bad? That's right: we bad!"
        if (!me.heroic)
            return;
        EntityRef[40] found;
        foreach (player; found[0 .. me.playersNear(200, found[])])
            me.questEvent(player, trialOfTenacity);
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            me.sayText(me.random(2) ? 19824 : 19825);
    }

    void on(ref CreatureContext me, const ref Died e) { me.sayText(19829); }
}

/// Harbinger Skyriss: his images at two thirds and a third of his health, and his speech, on his imported spell list.
@creature("boss_harbinger_skyriss")
struct Skyriss
{
    bool image66, image33;

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == say)
            me.sayText(cast(uint) e.value);
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (!image66 && e.after <= 66)
            image66 = image(me, 36931); // summons 21466
        if (!image33 && e.after <= 33)
            image33 = image(me, 36932); // summons 21467
    }

    private static bool image(ref CreatureContext me, uint spell)
    {
        me.castSelf(spell, triggered: true);
        me.castSelf(36937, triggered: true); // the blink's visual
        me.sayText(19821);
        return true;
    }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell == 39415) // Fear
            me.sayText(me.random(2) ? 19818 : 19819);
        else if (e.spell == 37162 || e.spell == 39019) // Domination
            me.sayText(me.random(2) ? 19816 : 19817);
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            me.sayText(me.random(2) ? 19813 : 19814);
    }

    void on(ref CreatureContext me, const ref Reset e) { image66 = image33 = false; }
    void on(ref CreatureContext me, const ref Died e) { me.sayText(19815); }
}
