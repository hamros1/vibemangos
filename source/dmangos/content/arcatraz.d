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
///
/// Dalliah the Doomsayer and Wrath-Scryer Soccothrates, after CMaNGOS-tbc's `boss_dalliah`, `boss_soccothrates` and
/// `instance_arcatraz` (their lines, timers and places), the world DB (their spell lists, which cast their spells) and
/// 2.4.3's Spell.dbc:
/// - The copy: Containment Core Security Field Beta opens at Dalliah's death, Alpha at Soccothrates's; Soccothrates
///   taunts five seconds after Dalliah is pulled and after she dies, while he lives.
/// - Soccothrates as a player first comes within 75 yards: his and Dalliah's quarrel, then each to the place they
///   fight at. Fel Immolation about him; as he is pulled his felfires go back to their place; two seconds after each
///   Knock Away a player marked (Charge Targeting, his words), the six felfires lined up between them, and his
///   Charge along the line, each felfire then lit (Felfire).
/// - Dalliah: Double Attack; her words (the pull, Whirlwind, her Heal after each Whirlwind, a player slain, her
///   death); below 25% Soccothrates's taunt, while he lives.
/// - The Arcatraz Defenders: Flaming Weapon at their foes, Protean Subdual at a Protean Horror or Nightmare (never a
///   player).
/// (Done here: Felfire Line Up's and Charge's effects on the felfires (CMaNGOS's spell scripts), Whirlwind's end
/// calling the Heal. The Charge follows the line-up at once (CMaNGOS: at Knock Away's aura's end; the mark it charges
/// lasts but a moment). Not done: the felfires' fires put out when the fight ends.)
module dmangos.content.arcatraz;

import dmangos.scripting;
import dmangos.scripting.encounter : between;
import dmangos.scripting.state : appended;

private enum : uint
{
    mellichar = 20_904, millhouse = 20_977, skyriss = 20_912,
    trickster = 20_905, phaseHunter = 20_906, akkiris = 20_908, sulfuron = 20_909, twilightDrakonaar = 20_910,
    blackwingDrakonaar = 20_911,
    sealSphere = 184_802, podAlpha = 183_961, podBeta = 183_963, podDelta = 183_964, podGamma = 183_962,
    podOmega = 183_965,
    trialOfTenacity = 10_886, // heroic: "Trial of the Naaru: Tenacity", done as Skyriss dies
}
private enum Tag say = tag!"arcatraz.say", start = tag!"arcatraz.start", slain = tag!"arcatraz.slain",
    introduced = tag!"arcatraz.millhouse_introduced", won = tag!"arcatraz.won";
private enum : uint
{
    targetAlpha = 36_856, targetBeta = 36_854, targetDelta = 36_857, targetGamma = 36_858, targetOmega = 36_852,
    simpleTeleport = 12_980, mindRend = 36_859, bubble = 36_849,
}

/// Where each pod's prisoner stands (CMaNGOS-tbc `aSummonPosition`).
private immutable Location[5] cells = [Location(478.326, -148.505, 42.56, 3.19),
    Location(413.292, -148.378, 42.56, 6.27),
    Location(420.179, -174.396, 42.58, 0.02), Location(471.795, -174.58, 42.58, 3.06),
    Location(445.763, -191.639, 44.64, 1.60)];
private enum roomCenter = Location(445.8804, -158.7055, 43.06898);

private enum : uint
{
    dalliah = 20_885, soccothrates = 20_886, felfire = 20_978, chargeTarget = 21_030, fieldAlpha = 184_318,
    fieldBeta = 184_319,
}
private enum Tag toPlaces = tag!"arcatraz.to_places";
/// Where Dalliah and Soccothrates fight (CMaNGOS-tbc's `aDalliahStartPos`, `aSoccotharesStartPos`).
private immutable dalliahPlace = Location(118.6038, 96.84682, 22.44115, 1.012),
    soccothratesPlace = Location(122.1035, 192.7203, 22.44115, 5.235);
/// The Wrath-Scryer's felfires' place (the world DB's six, a yard apart at most).
private immutable felfireHome = Location(117.86, 198.15, 22.5245);

/// The copy's fights beside the prison's.
enum ArcatrazEncounter : ubyte { dalliah, soccothrates }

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
    @appended EncounterState[2] fights;
    // own timers: Soccothrates's taunts five seconds after Dalliah's pull and death (CMaNGOS's dialogue).
    enum Taunt : ubyte { afterPull, afterDeath }
    @appended Schedule!Taunt taunts;
    @transient EntityRef dalliahRef, soccothratesRef;
    @transient EntityRef[2] fields;

    private void setFields(ref InstanceContext copy)
    {
        if (fields[0])
            copy.door(fields[0], open: fights[ArcatrazEncounter.soccothrates] == EncounterState.done);
        if (fields[1])
            copy.door(fields[1], open: fights[ArcatrazEncounter.dalliah] == EncounterState.done);
    }

    private void setFight(ref InstanceContext copy, uint entry, EncounterState state)
    {
        if (entry != dalliah && entry != soccothrates)
            return;
        const i = entry == dalliah ? ArcatrazEncounter.dalliah : ArcatrazEncounter.soccothrates;
        if (fights[i] == EncounterState.done)
            return;
        fights[i] = state;
        const soccothratesLives = fights[ArcatrazEncounter.soccothrates] != EncounterState.done;
        if (entry == dalliah && soccothratesLives && state == EncounterState.inProgress)
            taunts.after(Taunt.afterPull, 5.seconds);
        else if (entry == dalliah && soccothratesLives && state == EncounterState.done)
            taunts.after(Taunt.afterDeath, 5.seconds);
        setFields(copy);
        copy.checkpoint();
    }

    void on(ref InstanceContext copy, Taunt taunt)
    {
        if (!soccothratesRef || !copy.alive(soccothratesRef))
            return;
        if (taunt == Taunt.afterPull)
            copy.sayText(soccothratesRef, 19_968); // "Have you come to kill Dalliah? Can I watch?"
        else
            copy.sayText(soccothratesRef, 19_977); // "Finally! Well done!"
    }

    void on(ref InstanceContext copy, const ref CreatureEngaged e)
    {
        setFight(copy, e.creature.entry, EncounterState.inProgress);
    }

    void on(ref InstanceContext copy, const ref Restored e)
    {
        if (copy.entryKilled(skyriss))
            prison = EncounterState.done;
        else if (prison == EncounterState.inProgress)
            prison = EncounterState.notStarted;
        if (prison != EncounterState.done)
        {
            steps.clear();
            copy.respawnKilled(mellichar); // (he dies as Skyriss's fight begins: nobody else can begin it again)
        }
        foreach (ref fight; fights)
            if (fight == EncounterState.inProgress)
                fight = EncounterState.notStarted;
    }

    void on(ref InstanceContext copy, const ref CreatureLoaded e)
    {
        if (e.creature.entry == mellichar)
            warden = e.creature;
        else if (e.creature.entry == dalliah)
            dalliahRef = e.creature;
        else if (e.creature.entry == soccothrates)
            soccothratesRef = e.creature;
    }

    void on(ref InstanceContext copy, const ref ObjectLoaded e)
    {
        switch (e.object.entry)
        {
        case sealSphere, podAlpha, podBeta, podDelta, podGamma, podOmega:
            objects[e.object.entry] = e.object;
            break;
        case fieldAlpha, fieldBeta:
            fields[e.object.entry - fieldAlpha] = e.object;
            setFields(copy);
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
            speak(copy, warden, 19_103);
            steps.after(Step.intro2, 22.seconds);
        }
        else if (e.id == introduced && prison == EncounterState.inProgress && pod == 2)
        {
            speak(copy, warden, 19_109);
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
            speak(copy, warden, 19_104);
            steps.after(Step.alpha, 7.seconds);
            break;
        case Step.alpha:
            openPod(copy, 1, targetAlpha, podAlpha, Step.release1);
            break;
        case Step.release1:
            speak(copy, warden, 19_106);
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
            speak(copy, boss, 19_112);
            steps.after(Step.welcome, 25.seconds);
            break;
        case Step.welcome:
            speak(copy, warden, 19_114);
            copy.castSpell(boss, mindRend, warden);
            steps.after(Step.aggro, 3.seconds);
            break;
        case Step.aggro:
            speak(copy, boss, 19_113);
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
        setFight(copy, e.creature.entry, EncounterState.done);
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
            speak(copy, warden, 19_107);
            steps.after(Step.beta, 7.seconds);
            break;
        case 3:
            speak(copy, warden, 19_110);
            steps.after(Step.gamma, 7.seconds);
            break;
        case 4:
            speak(copy, warden, 19_111);
            steps.after(Step.omega, 8.seconds);
            break;
        default:
            break;
        }
    }

    void on(ref InstanceContext copy, const ref CreatureEvaded e)
    {
        setFight(copy, e.creature.entry, EncounterState.failed);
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
    Schedule!Step steps;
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
        steps.after(Step.fireBlast, between(me, 6000, 14_000));
        steps.after(Step.coneOfCold, between(me, 7000, 12_000));
        steps.after(Step.arcaneMissiles, between(me, 5000, 8000));
    }

    void on(ref CreatureContext me, Step step)
    {
        if (step >= Step.pyroblast)
            return fight(me, step);
        static immutable uint[Step.center] lines = [19_108, 0, 19_116, 19_117, 19_119, 0, 19_120, 19_121];
        // water, intellect, ice armor, drink
        static immutable uint[Step.center] spells = [0, 0, 0, 36_879, 36_880, 36_881, 30_024, 0];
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
            if (me.castSpell(33_975, victim) == ActionResult.ok)
                me.sayText(19_826);
            steps.after(step, 40.seconds);
            break;
        case Step.fireball:
            me.castSpell(14_034, victim);
            steps.after(step, 4.seconds);
            break;
        case Step.frostbolt:
            me.castSpell(15_497, victim);
            steps.after(step, between(me, 4000, 6000));
            break;
        case Step.fireBlast:
            me.castSpell(13_341, victim);
            steps.after(step, between(me, 5000, 16_000));
            break;
        case Step.coneOfCold:
            me.castSelf(12_611);
            steps.after(step, between(me, 7000, 12_000));
            break;
        case Step.arcaneMissiles:
            me.castSpell(33_833, victim);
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
            me.sayText(19_828);
        }
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id != won)
            return;
        me.sayText(19_146); // "Who's bad? Who's bad? That's right: we bad!"
        if (!me.heroic)
            return;
        EntityRef[40] found;
        foreach (player; found[0 .. me.playersNear(200, found[])])
            me.questEvent(player, trialOfTenacity);
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            me.sayText(me.random(2) ? 19_824 : 19_825);
    }

    void on(ref CreatureContext me, const ref Died e) { me.sayText(19_829); }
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
            image66 = image(me, 36_931); // summons 21466
        if (!image33 && e.after <= 33)
            image33 = image(me, 36_932); // summons 21467
    }

    private static bool image(ref CreatureContext me, uint spell)
    {
        me.castSelf(spell, triggered: true);
        me.castSelf(36_937, triggered: true); // the blink's visual
        me.sayText(19_821);
        return true;
    }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell == 39_415) // Fear
            me.sayText(me.random(2) ? 19_818 : 19_819);
        else if (e.spell == 37_162 || e.spell == 39_019) // Domination
            me.sayText(me.random(2) ? 19_816 : 19_817);
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            me.sayText(me.random(2) ? 19_813 : 19_814);
    }

    void on(ref CreatureContext me, const ref Reset e) { image66 = image33 = false; }
    void on(ref CreatureContext me, const ref Died e) { me.sayText(19_815); }
}

/// Dalliah the Doomsayer: her words, her Heal after each Whirlwind, Soccothrates's taunt below 25%; her spells are her
/// spell list's.
@creature("boss_dalliah")
struct Dalliah
{
    void on(ref CreatureContext me, const ref Spawned e) { doubleAttack(me); }
    void on(ref CreatureContext me, const ref Reset e) { doubleAttack(me); }

    private void doubleAttack(ref CreatureContext me)
    {
        if (!me.hasAura(me.self, 19_818))
            me.castSelf(19_818, triggered: true); // Double Attack
    }

    void on(ref CreatureContext me, const ref EnteredCombat e) { me.sayText(19_978); } // "It is unwise to anger me!"

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (!e.crossed(25))
            return;
        static immutable uint[3] taunts = [
            19_975, // "This may be the end for you, Dalliah. What a shame that would be."
            19_974, // "Having problems, Dalliah? How nice."
            19_976, // "I suggest a new strategy: you draw their attacks while I gather reinforcements."
        ];
        if (const him = me.creatureNearby(soccothrates, 200))
            me.sayAs(him, taunts[me.random(3)]);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == toPlaces && !me.inCombat)
            me.moveTo(dalliahPlace, 1);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point == 1)
            me.faceAngle(dalliahPlace.orientation);
    }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell == 36_142) // Whirlwind
            me.sayText(me.random(2) ? 19_983 : 19_982); // "I'll cut you to pieces!", "Reap the whirlwind!"
        else if (e.spell == 36_144 || e.spell == 39_013) // Heal
            me.sayText(me.random(2) ? 19_984 : 19_985); // "That is much better.", "Ahh... just what I needed."
    }

    void on(ref CreatureContext me, const ref AuraRemoved e)
    {
        if (e.spell != 36_142 || !me.inCombat) // her Whirlwind's end: her Heal
            return;
        me.interrupt();
        me.castSelf(me.heroic ? 39_013 : 36_144);
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        // "Completely ineffective. Just like someone else I know.", "You chose the wrong opponent."
        if (e.victim.isPlayer)
            me.sayText(me.random(2) ? 19_980 : 19_981);
    }

    void on(ref CreatureContext me, const ref Died e) { me.sayText(19_986); } // "Now I'm really angry."
}

/// Wrath-Scryer Soccothrates: his quarrel with Dalliah, Fel Immolation, the felfires and his Charge; his other
/// spells are his spell list's.
@creature("boss_soccothrates")
struct Soccothrates
{
    static immutable Area[] areas = [around("intro", 75, once: true, outOfCombat: true)];
    Watched!areas watched;
    static immutable Beat[] quarrel = [
        { at: 0, text: 20_051 }, // "Did you call on me?"
        { at: 3000, text: 20_055, by: dalliah }, // "Why would I call on you?"
        { at: 5000, text: 20_052 }, // "To do your heavy lifting, most likely."
        // "When I need someone to prance around like an overstuffed peacock, ..."
        { at: 9000, text: 20_056, by: dalliah },
        { at: 14_000, text: 20_053 }, // "Then I'll commit myself to ignoring you."
        { at: 17_000, text: 20_057, by: dalliah }, // "What would you know about commitment, sheet-sah?"
        // "You're the one who should be-- Wait, we have company..."
        { at: 20_000, text: 20_054, call: "toTheirPlaces" },
    ];
    Sequence!(quarrel, "quarrel") scene;
    // own timers: the line-up two seconds after Knock Away (the Charge with it, or a little later if he is busy).
    enum Step : ubyte { lineUp, charge }
    Schedule!Step steps;
    EntityRef marked; // the Charge Target
    Location markedAt;
    ubyte tries;

    void on(ref CreatureContext me, const ref Spawned e) { immolation(me); }
    void on(ref CreatureContext me, const ref Reset e) { immolation(me); }

    private void immolation(ref CreatureContext me)
    {
        steps.clear();
        me.combatMovement(on: true);
        const spell = me.heroic ? 39_007 : 36_051; // Fel Immolation
        if (!me.hasAura(me.self, spell))
            me.castSelf(spell, triggered: true);
    }

    void on(ref CreatureContext me, Arrived!"intro" e) { scene.start(); }

    void toTheirPlaces(ref CreatureContext me)
    {
        me.moveTo(soccothratesPlace, 1);
        if (const her = me.creatureNearby(dalliah, 200))
            me.signal(her, toPlaces);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point == 1)
            me.faceAngle(soccothratesPlace.orientation);
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.sayText(19_967); // "At last, a target for my frustrations!"
        EntityRef[8] fires;
        foreach (one; fires[0 .. me.creaturesNearby(felfire, 150, fires[])])
            me.teleport(one, felfireHome);
    }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell == 36_512) // Knock Away
        {
            tries = 0;
            steps.after(Step.lineUp, 2.seconds);
        }
        else if (e.spell == 35_754) // Charge: each felfire on the line lit
        {
            EntityRef[8] fires;
            foreach (one; fires[0 .. me.creaturesNearby(felfire, 150, fires[])])
                me.castAs(one, 35_769, one); // Felfire
            if (marked)
                me.despawn(marked, 1000);
            marked = EntityRef.init;
        }
    }

    void on(ref CreatureContext me, Step step)
    {
        if (!me.inCombat)
            return;
        if (step == Step.lineUp)
            return lineUp(me);
        if (!marked)
            marked = me.creatureNearby(chargeTarget, 80);
        if (!marked && tries < 4) // the mark not yet down: a little later
        {
            ++tries;
            steps.after(Step.charge, 250.msecs);
            return;
        }
        if (!marked) // (no mark came of it: his own at the place marked)
            marked = me.summon(chargeTarget, markedAt, 5000);
        if (!marked)
            return;
        if (me.castSpell(35_754, marked) != ActionResult.ok && ++tries < 6) // Charge; busy: a little later
            steps.after(Step.charge, 500.msecs);
    }

    /// Charge Targeting at a random player (its mark summoned there), his words, and the six felfires lined up
    /// evenly between him and the mark (Felfire Line Up).
    private void lineUp(ref CreatureContext me)
    {
        const target = me.selectTarget(Pick.random, PickFilter.player);
        Location to;
        if (!target || !me.locationOf(target, to))
            return;
        if (me.castSpell(36_038, target, triggered: true) != ActionResult.ok)
        {
            if (++tries < 6) // busy: a little later
                steps.after(Step.lineUp, 500.msecs);
            return;
        }
        tries = 0;
        // "On guard!", "Defend yourself, for all the good it will do...."
        me.sayText(me.random(2) ? 19_971 : 19_972, target);
        const from = me.location;
        EntityRef[8] fires;
        uint k;
        foreach (one; fires[0 .. me.creaturesNearby(felfire, 150, fires[])])
        {
            ++k;
            const at = Location(from.x + (to.x - from.x) * k / 7, from.y + (to.y - from.y) * k / 7, from.z,
                from.orientation);
            me.teleport(one, at);
        }
        marked = me.creatureNearby(chargeTarget, 80); // (its mark lasts but a moment: the Charge at once)
        markedAt = to;
        tries = 0;
        on(me, Step.charge);
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            me.sayText(19_969); // "Yes, that was quite satisfying."
    }

    void on(ref CreatureContext me, const ref Died e) { me.sayText(19_973); } // "Knew this was... the only way out."
}

/// An Arcatraz Defender: Flaming Weapon at its foe, and Protean Subdual at a Protean Horror or Nightmare, never at a
/// player (CMaNGOS-tbc's `npc_arcatraz_defender`).
@creature("npc_arcatraz_defender")
struct ArcatrazDefender
{
    static immutable Ability[] abilities = [
        { label: "flamingWeapon", spell: 36_601, heroicSpell: 38_804, first: span(3000, 6000),
            every: span(3000, 6000) },
        { label: "subdual", spell: 36_288, heroicSpell: 40_449, first: span(2000), every: span(2000, 3000),
          when: check("victimNotPlayer") },
    ];
    Abilities!abilities casts;

    bool victimNotPlayer(ref CreatureContext me) { return me.victim && !me.victim.isPlayer; }
}
