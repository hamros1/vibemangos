/// The Mechanar (map 554): the bridge before Pathaleon the Calculator, and Pathaleon himself.
///
/// The bridge, after CMaNGOS-tbc's `instance_mechanar` (the only core that has it: OregonCore and TrinityCore 3.3.5
/// place Pathaleon on the bridge's end instead): a player on the bridge's first stair brings three waves of Pathaleon's
/// servants, each as the one before dies; one past its turn brings three more; then Pathaleon comes ("I have been
/// waiting for you!") and joins the fight thirty seconds later. Each servant comes with Ethereal Teleport's flash.
/// Back in a copy whose bridge was won, Pathaleon is there again until he dies.
///
/// Pathaleon's spells are his imported spell list; his speech is broadcast text. 2.4.3's client has no Summon
/// Nether Wraiths (35284, the list's), so he casts its three summons himself (35285, 35287, 35288: CMaNGOS's
/// `SummonNetherWraiths`) on the list's timers; at Enrage the wraiths die (CMaNGOS: Suicide, 35301), each in a
/// Detonation.
///
/// The copy's doors, after CMaNGOS-tbc's `instance_mechanar`: each Moarg door open once its gatewatcher (Gyro-Kill,
/// Iron-Hand) died; the Nethermancer's door shut while Sepethrea fights.
///
/// Mechano-Lord Capacitus and Nethermancer Sepethrea, after CMaNGOS-tbc's `boss_mechano_lord_capacitus` and
/// `boss_nethermancer_sepethrea` (their timers and lines) and 2.4.3's Spell.dbc; their spells are their spell lists'.
/// - Capacitus: his words (at the pull, a player slain, his shields, his death); a Nether Charge at one of four places
///   about him every few seconds (sooner on normal). A charge wanders ten seconds, then pulses three times two seconds
///   apart and detonates. Heroic Polarity Shift gives each player struck a Positive or a Negative Charge, turn about.
/// - Sepethrea: her words; Frost Attack and her Raging Flames as she is pulled, the whole copy in her fight; her Arcane
///   Blast halves its target's threat, Dragon's Breath now and then with her words. Each flame chases one player of
///   hers, and another each time its Inferno ends.
/// (Done in the script, as 2.4.3's client has them not: the four Summon Nether Charge spells (35153, 35904-35906: the
/// charge summoned at the place), Frost Attack's server-side 45196 (its 45195 cast), the charge's pulses and its
/// Nether Detonation at its timer's end (a creature's own periodic aura). Not done: the flames' own aura 35281, which
/// 2.4.3 has not; Sepethrea's leash at the room's door.)
module dmangos.content.mechanar;

import dmangos.scripting;
import dmangos.scripting.encounter : between;
import dmangos.scripting.state : appended;

private enum : uint
{
    sepethrea = 19_221, pathaleon = 19_220, astromage = 19_168, physician = 20_990, centurion = 19_510,
    engineer = 20_988, netherbinder = 20_059, destroyer = 19_735, wraith = 21_062,
}
private enum Tag pathaleonIntro = tag!"mechanar.pathaleon_intro", suicide = tag!"mechanar.suicide";
private enum : uint
{
    capacitus = 19_219, gyroKill = 19_218, ironHand = 19_710, netherCharge = 20_405,
    moargDoor1 = 184_632, moargDoor2 = 184_322, nethermancerDoor = 184_449,
}

/// The copy's saved fights beside the bridge's.
enum MechanarEncounter : ubyte { gyroKill, ironHand, capacitus, sepethrea }
private enum uint etherealTeleport = 34_427;

private struct Arrival
{
    uint entry;
    Location at;
}

/// The bridge's seven groups (CMaNGOS-tbc `aBridgeEventLocs`): three waves, three more, then Pathaleon.
private immutable Arrival[][7] bridgeWaves = [
    [Arrival(astromage, Location(243.9323, -24.53621, 26.3284)),
    Arrival(astromage, Location(240.5847, -21.25438, 26.3284)),
        Arrival(physician, Location(238.4178, -25.92982, 26.3284)),
            Arrival(centurion, Location(237.1122, -19.14261, 26.3284))],
    [Arrival(destroyer, Location(199.945, -22.85885, 24.95783))],
    [Arrival(engineer, Location(179.8642, -25.84609, 24.8745)),
    Arrival(engineer, Location(181.9983, -17.56084, 24.8745)),
        Arrival(physician, Location(183.4078, -22.46612, 24.8745))],
    [Arrival(engineer, Location(141.0496, 37.86048, 24.87399, 4.65)),
    Arrival(astromage, Location(137.6626, 34.89631, 24.8742, 4.65)),
        Arrival(physician, Location(135.3587, 38.03816, 24.87417, 4.65))],
    [Arrival(destroyer, Location(137.8275, 53.18128, 24.95783, 4.65))],
    [Arrival(physician, Location(134.3062, 109.1506, 26.45663, 4.65)),
    Arrival(astromage, Location(135.3307, 99.96439, 26.45663, 4.65)),
        Arrival(netherbinder, Location(141.3976, 102.7863, 26.45663, 4.65)),
            Arrival(engineer, Location(140.8281, 112.0363, 26.45663, 4.65))],
    [Arrival(pathaleon, Location(139.5425, 149.3192, 25.65904, 4.63))],
];

/// Whether a player at `at` sets off the bridge's waves `wave` (0: its first stair; 3: past its turn).
private bool startsWaves(uint wave, Location at)
{
    if (wave == 0)
        return at.z > 26.3 && at.y < -12 && at.x < 270;
    return wave == 3 && at.z > 24.5 && at.y > 2.5 && at.x < 155;
}

@instance("instance_mechanar")
struct Mechanar
{
    enum Step : ubyte { watch, engage }
    Schedule!Step steps;
    EncounterState bridge, calculator;
    @appended EncounterState[4] fights;
    @transient EntityRef[uint] doors; // by entry
    @transient uint wave; // the next group (a restart begins the bridge again, as CMaNGOS's does)
    @transient EntityRef[] servants;
    @transient EntityRef boss;

    void on(ref InstanceContext copy, const ref Restored e)
    {
        if (calculator != EncounterState.done && copy.entryKilled(pathaleon))
            calculator = EncounterState.done;
        if (bridge == EncounterState.inProgress)
            bridge = EncounterState.notStarted;
        foreach (ref fight; fights)
            if (fight == EncounterState.inProgress)
                fight = EncounterState.notStarted;
        watch(copy);
    }

    private static int fightOf(uint entry)
    {
        switch (entry)
        {
        case gyroKill: return MechanarEncounter.gyroKill;
        case ironHand: return MechanarEncounter.ironHand;
        case capacitus: return MechanarEncounter.capacitus;
        case sepethrea: return MechanarEncounter.sepethrea;
        default: return -1;
        }
    }

    private void setDoors(ref InstanceContext copy)
    {
        void door(uint entry, bool open)
        {
            if (auto found = entry in doors)
                copy.door(*found, open);
        }
        door(moargDoor1, fights[MechanarEncounter.gyroKill] == EncounterState.done);
        door(moargDoor2, fights[MechanarEncounter.ironHand] == EncounterState.done);
        door(nethermancerDoor, fights[MechanarEncounter.sepethrea] != EncounterState.inProgress);
    }

    private void setFight(ref InstanceContext copy, uint entry, EncounterState state)
    {
        const i = fightOf(entry);
        if (i < 0 || fights[i] == EncounterState.done)
            return;
        fights[i] = state;
        setDoors(copy);
        copy.checkpoint();
    }

    void on(ref InstanceContext copy, const ref ObjectLoaded e)
    {
        switch (e.object.entry)
        {
        case moargDoor1, moargDoor2, nethermancerDoor:
            doors[e.object.entry] = e.object;
            setDoors(copy);
            break;
        default:
        }
    }

    void on(ref InstanceContext copy, const ref CreatureEngaged e)
    {
        setFight(copy, e.creature.entry, EncounterState.inProgress);
    }

    void on(ref InstanceContext copy, const ref CreatureEvaded e)
    {
        setFight(copy, e.creature.entry, EncounterState.failed);
    }

    void on(ref InstanceContext copy, const ref PlayerEntered e)
    {
        if (bridge == EncounterState.done && calculator != EncounterState.done && !copy.alive(boss))
            boss = copy.summon(pathaleon, bridgeWaves[6][0].at);
        watch(copy);
    }

    private void watch(ref InstanceContext copy)
    {
        if (bridge != EncounterState.done && (wave == 0 || wave == 3) && !steps.pending(Step.watch))
            steps.after(Step.watch, 2.seconds);
    }

    void on(ref InstanceContext copy, Step step)
    {
        if (step == Step.engage)
        {
            if (copy.alive(boss))
                copy.zoneCombat(boss);
            return;
        }
        if (bridge == EncounterState.done || (wave != 0 && wave != 3) || servants.length)
            return;
        EntityRef[40] found;
        foreach (player; found[0 .. copy.players(found[])])
        {
            Location at;
            if (copy.locationOf(player, at) && startsWaves(wave, at))
                return nextWave(copy);
        }
        steps.after(Step.watch, 2.seconds);
    }

    private void nextWave(ref InstanceContext copy)
    {
        if (wave >= bridgeWaves.length)
            return;
        foreach (arrival; bridgeWaves[wave])
        {
            auto summoned = copy.summon(arrival.entry, arrival.at);
            if (!summoned)
                continue;
            copy.castSpell(summoned, etherealTeleport);
            if (arrival.entry == pathaleon)
            {
                boss = summoned;
                bridge = EncounterState.done;
                copy.signal(boss, pathaleonIntro);
                steps.after(Step.engage, 30.seconds);
                copy.checkpoint();
            }
            else
            {
                servants ~= summoned;
                copy.zoneCombat(summoned);
            }
        }
        if (wave == 0)
            bridge = EncounterState.inProgress;
        ++wave;
    }

    void on(ref InstanceContext copy, const ref CreatureDied e)
    {
        setFight(copy, e.creature.entry, EncounterState.done);
        if (e.creature.entry == pathaleon)
        {
            calculator = EncounterState.done;
            copy.checkpoint();
            return;
        }
        foreach (i, servant; servants)
            if (servant == e.creature)
            {
                servants = servants[0 .. i] ~ servants[i + 1 .. $];
                if (servants.length == 0)
                {
                    if (wave == 3)
                        watch(copy); // the second half waits for a player past the turn
                    else
                        nextWave(copy);
                }
                return;
            }
    }
}

@creature("boss_pathaleon_the_calculator")
struct Pathaleon
{
    // own timers: the wraiths' summons stand in for spell-list row 35284, a spell 2.4.3's client lacks, on its timers
    enum Step : ubyte { wraiths }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == pathaleonIntro)
            me.sayText(19_059); // "I have been waiting for you!"
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.sayText(20_041);
        steps.after(Step.wraiths, between(me, 12_000, 23_000));
    }

    void on(ref CreatureContext me, Step step)
    {
        if (me.healthPercent <= 20)
            return;
        foreach (spell; [35_285u, 35_287, 35_288])
            me.castSelf(spell, triggered: true);
        me.sayText(18_717);
        steps.after(Step.wraiths, between(me, 45_000, 50_000));
    }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell == 35_280) // Domination
            me.sayText(me.random(2) ? 18_716 : 20_040);
        else if (e.spell == 36_992) // Enrage: the wraiths go
        {
            EntityRef[16] found;
            foreach (w; found[0 .. me.creaturesNearby(wraith, 100, found[])])
                me.signal(w, suicide); // 35301, an area instakill aimed at them: each dies, and detonates
            me.sayText(18_725);
        }
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            me.sayText(me.random(2) ? 20_042 : 20_043);
    }

    void on(ref CreatureContext me, const ref Evaded e) { steps.clear(); }
    void on(ref CreatureContext me, const ref Died e) { steps.clear(); me.sayText(20_044); }
}

/// A Nether Wraith: Detonation as it dies (CMaNGOS-tbc's `mob_nether_wraith`); Arcane Bolt is its spell list's.
@creature("mob_nether_wraith")
struct NetherWraith
{
    void on(ref CreatureContext me, const ref Died e) { me.castSelf(35_058, triggered: true); }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == suicide)
            me.die();
    }
}

/// Mechano-Lord Capacitus: his words, and his Nether Charges; his spells are his spell list's.
@creature("boss_mechano_lord_capacitus")
struct Capacitus
{
    // own timers: a Nether Charge at a random one of four places every few seconds (CMaNGOS's summon timer).
    enum Step : ubyte { charge }
    Schedule!Step steps;
    EntityRef[16] charges;

    private void clear(ref CreatureContext me)
    {
        steps.clear();
        foreach (ref one; charges)
        {
            if (one)
                me.despawn(one);
            one = EntityRef.init;
        }
    }

    void on(ref CreatureContext me, const ref Reset e) { clear(me); }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.sayText(19_952); // "You should split while you can."
        steps.after(Step.charge, me.heroic ? between(me, 9000, 11_000) : between(me, 2000, 5000));
    }

    void on(ref CreatureContext me, Step step)
    {
        if (!me.inCombat)
            return;
        // The four summons (north-east, north-west, south-east, south-west of him; not in 2.4.3's client).
        static immutable float[2][4] corners = [[8, -8], [8, 8], [-8, -8], [-8, 8]];
        const corner = corners[me.random(4)];
        auto at = me.location;
        at.x += corner[0];
        at.y += corner[1];
        if (auto charge = me.summon(netherCharge, at))
            foreach (ref slot; charges)
                if (!slot || !me.alive(slot))
                {
                    slot = charge;
                    break;
                }
        steps.after(Step.charge, me.heroic ? between(me, 2000, 20_000) : between(me, 2000, 15_000));
    }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell == 35_158 || e.spell == 35_159) // Reflective Magic Shield, Reflective Damage Shield
            // "Think you can hurt me, huh? ...", "Go ahead, gimme your best shot..."
            me.sayText(me.random(2) ? 19_955 : 19_956);
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            me.sayText(me.random(2) ? 19_953 : 19_954); // "Can't say I didn't warn you!", "Damn, I'm good!"
    }

    void on(ref CreatureContext me, const ref Evaded e) { clear(me); }

    void on(ref CreatureContext me, const ref Died e)
    {
        me.sayText(19_957); // "Bully!"
        clear(me);
    }
}

/// A Nether Charge: it wanders ten seconds, pulses three times two seconds apart, then detonates (Nether Charge
/// Passive's ticks five to seven, and Nether Charge Timer's end, done here).
@creature("mob_nether_charge")
struct NetherCharge
{
    // own timers: its wander, its pulses and its detonation (its own auras' beats, which a creature's own do not run).
    enum Step : ubyte { wander, settle, pulse, detonate }
    Schedule!Step steps;
    bool settled;
    ubyte pulses;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        me.melee(on: false);
        me.castSelf(35_150, triggered: true); // Nether Charge Passive
        steps.after(Step.wander, 0.seconds);
        steps.after(Step.settle, 10.seconds);
        steps.after(Step.pulse, 10.seconds);
        steps.after(Step.detonate, 16_500.msecs);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (!settled)
            steps.after(Step.wander, between(me, 0, 2000));
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.wander:
            if (settled)
                break;
            auto at = me.location;
            at.x += cast(float) me.random(15) - 7;
            at.y += cast(float) me.random(15) - 7;
            me.moveTo(at, 1);
            break;
        case Step.settle:
            settled = true;
            me.moveTo(me.location, 2);
            break;
        case Step.pulse:
            me.castSelf(35_151, triggered: true); // Nether Charge Pulse
            if (++pulses < 3)
                steps.after(Step.pulse, 2.seconds);
            break;
        case Step.detonate:
            me.castSelf(35_152, triggered: true); // Nether Detonation
            me.despawn(1000);
            break;
        }
    }
}

/// Polarity Shift (heroic Capacitus): each player struck loses his charge and takes a Positive or a Negative one, turn
/// about (the first of a cast at random in CMaNGOS; here they alternate across hits).
@spell("spell_polarity_shift_capacitus") @spellIds(39_096)
struct PolarityShift
{
    bool positiveNext;

    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (!e.target.isPlayer)
            return;
        it.removeAura(e.target, 39_088);
        it.removeAura(e.target, 39_091);
        it.castSpell(e.caster, positiveNext ? 39_088 : 39_091, e.target); // Positive Charge, Negative Charge
        positiveNext = !positiveNext;
    }
}

/// Nethermancer Sepethrea: her words, Frost Attack and her flames at the pull, the threat her Arcane Blast takes;
/// her spells are her spell list's.
@creature("boss_nethermancer_sepethrea")
struct Sepethrea
{
    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.zoneCombat();
        me.sayText(19_959); // "Don't value your life very much, do you?"
        if (!me.hasAura(me.self, 45_195))
            me.castSelf(45_195, triggered: true); // Frost Attack (45196, server-side, casts it)
        me.castSelf(me.heroic ? 39_084 : 35_275); // Summon Raging Flames
    }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell == 35_314 && e.target) // Arcane Blast: half its target's threat gone
            me.modifyThreat(e.target, -50);
        else if (e.spell == 35_250 && me.random(2)) // Dragon's Breath
            me.sayText(me.random(2) ? 19_963 : 19_964); // "Think you can take the heat?", "Anar'endal dracon!"
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            me.sayText(me.random(2) ? 19_961 : 19_962); // "And don't come back!", "Endala finel endal!"
    }

    void on(ref CreatureContext me, const ref Died e) { me.sayText(19_966); } // "Anu... bala belore...alon."
}

/// A Raging Flame of Sepethrea's: it chases one of her players, and another each time its Inferno ends.
@creature("npc_raging_flames")
struct RagingFlames
{
    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.castSelf(18_950, triggered: true); // Invisibility and Stealth Detection
        me.zoneCombat();
    }

    private void chase(ref CreatureContext me)
    {
        me.resetThreat();
        if (auto who = me.selectTarget(Pick.random, PickFilter.player))
        {
            me.addThreat(who, 1_000_000);
            me.fixate(who);
        }
    }

    void on(ref CreatureContext me, const ref EnteredCombat e) { chase(me); }

    void on(ref CreatureContext me, const ref AuraRemoved e)
    {
        if (e.spell == 35_268 || e.spell == 39_346) // Inferno
            chase(me);
    }
}
