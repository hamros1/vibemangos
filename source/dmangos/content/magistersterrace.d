/// Magisters' Terrace (map 585): the copy, Selin Fireheart and his Fel Crystals, Vexallus and his Pure Energy, and
/// Kalecgos at the Scrying Orb.
///
/// Facts from CMaNGOS-tbc's `instance_magisters_terrace`, `boss_selin_fireheart`, `boss_vexallus` and `npc_kalecgos`
/// (their timers, lines and doors), the world DB (the Scrying Orb's event, the crystals' and Selin's spell targets,
/// the creature links) and 2.4.3's Spell.dbc (each spell cast below is there, and each line in `script_text`).
/// - The copy: its four fights saved; the Assembly Chamber Door shut while Selin fights; Selin's, Vexallus's and
///   Delrissa's doors open at their deaths; the Asylum Door shut while Kael'thas fights; the Escape to the Isle of
///   Quel'Danas usable at his death. Selin's fight lost: his crystals back, out of reach, channelling into him.
/// - Selin: Fel Explosion whenever his mana allows; with too little, Drain Life (and on heroic Drain Mana); from 15-25
///   seconds he runs to the nearest Fel Crystal (his words), drains it (Fel Crystal Dummy: the crystal in reach, its
/// Mana Rage into him); a full Mana Rage empowers him (his words) and the crystal dies, a broken one does not; the next
///   crystal 40-55 seconds on (30-40 on heroic). He leaves the fight west of his chamber.
/// - Vexallus: Chain Lightning, Arcane Shock; at 85, 70, 55, 40 and 25% Pure Energy (one, two on heroic) with his
/// words;
///   at 20% Overload. Each Pure Energy chases a player, pulsing; struck down it feeds back on its slayer (Energy
///   Feedback) and fades. His death clears the feedback.
/// - Kalecgos: a minute after the Scrying Orb is first used, he flies to the orb's terrace (his words to all), lands,
///   the orb's credit goes to those there, and he takes his human shape.
/// (Done in the script, as this world has it not: Kalecgos's flight (no path in the world DB) and his human shape (no
/// spawn); the crystal's death after a full Mana Rage (29878, which 2.4.3 has not); Energy Feedback's shrinking and
/// end, and Clear Energy Feedback's.)
module dmangos.content.magistersterrace;

import dmangos.scripting;

enum : uint
{
    selin = 24_723, felCrystal = 24_722, vexallus = 24_744, pureEnergy = 24_745, delrissa = 24_560, kaelthas = 24_664,
    kalecgosDragon = 24_844, kalecgosHuman = 24_848, orbBunny = 25_042,
    assemblyDoor = 188_065, selinDoor = 187_979, vexallusDoor = 187_896, delrissaDoor = 187_770, asylumDoor = 188_064,
    escapeOrb = 188_173,
}

/// The copy's fights, in order.
enum MagistersEncounter : ubyte { selin, vexallus, delrissa, kaelthas }

/// Questions to the copy (`Asked`).
enum MagistersQuestion : uint { fight = 1 } /// the state of fight `value`... (asked as `fight + index`)

enum Tag crystalSpent = tag!"mgt.crystal_spent"; /// its Mana Rage done in full (to the crystal: it dies)

/// The fight of a boss's entry.
MagistersEncounter fightOf(uint entry)
{
    switch (entry)
    {
    case selin: return MagistersEncounter.selin;
    case vexallus: return MagistersEncounter.vexallus;
    case delrissa: return MagistersEncounter.delrissa;
    case kaelthas: return MagistersEncounter.kaelthas;
    default: return cast(MagistersEncounter) ubyte.max;
    }
}

private immutable landing = Location(200.36f, -270.77f, -8.73f, 0.01f); // Kalecgos's, by the orb

@instance("instance_magisters_terrace")
struct MagistersCopy
{
    EncounterState[4] fights;

    @transient EntityRef selinRef, kaelRef, kalecgosRef, bunnyRef;
    @transient EntityRef[5] crystals;
    @transient EntityRef[uint] doors; // by entry
    @transient bool orbUsed;
    // own timers: Kalecgos's flight (a look each second for his arrival) and his landing's beats; Kael'thas back half
    // a minute after a wipe.
    enum Step : ubyte { kalecgosFlies, kalecgosArrives, land, credit, human, kaelBack }
    Schedule!Step steps;

    private bool done(MagistersEncounter f) const { return fights[f] == EncounterState.done; }

    void on(ref InstanceContext copy, const ref Restored e)
    {
        if (fights[MagistersEncounter.selin] == EncounterState.inProgress)
            copy.respawnKilled(felCrystal);
        foreach (ref fight; fights)
            if (fight == EncounterState.inProgress)
                fight = EncounterState.notStarted;
    }

    void on(ref InstanceContext copy, const ref Asked e)
    {
        if (e.id >= MagistersQuestion.fight && e.id < MagistersQuestion.fight + fights.length)
            copy.answer(fights[e.id - MagistersQuestion.fight]);
    }

    void on(ref InstanceContext copy, const ref CreatureLoaded e)
    {
        switch (e.creature.entry)
        {
        case selin: selinRef = e.creature; break;
        case kaelthas: kaelRef = e.creature; break;
        case orbBunny: bunnyRef = e.creature; break;
        case felCrystal:
            foreach (ref one; crystals)
                if (!one || one == e.creature)
                {
                    one = e.creature;
                    break;
                }
            break;
        case kalecgosDragon: // summoned by the Scrying Orb's event
            kalecgosRef = e.creature;
            copy.say(e.creature, -1_585_032); // "Be still, mortals, and hearken to my words."
            copy.moveTo(e.creature, Location(185.0f, -340.0f, 8.0f, 1.2f), 0, run: true);
            steps.after(Step.kalecgosFlies, 1.seconds);
            break;
        default:
        }
    }

    void on(ref InstanceContext copy, const ref ObjectLoaded e)
    {
        switch (e.object.entry)
        {
        case assemblyDoor, selinDoor, vexallusDoor, delrissaDoor, asylumDoor, escapeOrb:
            doors[e.object.entry] = e.object;
            setDoors(copy);
            break;
        default:
        }
    }

    private void setDoors(ref InstanceContext copy)
    {
        void door(uint entry, bool open)
        {
            if (auto found = entry in doors)
                copy.door(*found, open);
        }
        door(assemblyDoor, fights[MagistersEncounter.selin] != EncounterState.inProgress);
        door(selinDoor, done(MagistersEncounter.selin));
        door(vexallusDoor, done(MagistersEncounter.vexallus));
        door(delrissaDoor, done(MagistersEncounter.delrissa));
        door(asylumDoor, fights[MagistersEncounter.kaelthas] != EncounterState.inProgress);
        if (auto orb = escapeOrb in doors) // usable once Kael'thas died
        {
            const ready = done(MagistersEncounter.kaelthas);
            copy.objectFlags(*orb, ready ? 0 : ObjectFlag.noInteract, ready ? ObjectFlag.noInteract : 0);
            if (ready)
                copy.door(*orb, open: true);
        }
    }

    private void setFight(ref InstanceContext copy, MagistersEncounter f, EncounterState state)
    {
        fights[f] = state;
        setDoors(copy);
        if (state == EncounterState.done)
            copy.checkpoint();
    }

    void on(ref InstanceContext copy, const ref CreatureEngaged e)
    {
        const f = fightOf(e.creature.entry);
        if (f > MagistersEncounter.max || done(f) || fights[f] == EncounterState.inProgress)
            return;
        setFight(copy, f, EncounterState.inProgress);
        if (f == MagistersEncounter.selin)
            foreach (one; crystals) // their channels into him stop
                if (one && copy.alive(one))
                    copy.removeAura(one, 44_355);
    }

    void on(ref InstanceContext copy, const ref CreatureEvaded e)
    {
        const f = fightOf(e.creature.entry);
        if (f > MagistersEncounter.max || fights[f] != EncounterState.inProgress)
            return;
        setFight(copy, f, EncounterState.failed);
        if (f == MagistersEncounter.selin)
            resetCrystals(copy);
        if (f == MagistersEncounter.kaelthas)
            steps.after(Step.kaelBack, 30.seconds);
    }

    void on(ref InstanceContext copy, const ref CreatureDied e)
    {
        const f = fightOf(e.creature.entry);
        if (f > MagistersEncounter.max || done(f))
            return;
        setFight(copy, f, EncounterState.done);
    }

    /// Selin's fight lost: his crystals back, out of reach, channelling into him.
    private void resetCrystals(ref InstanceContext copy)
    {
        foreach (one; crystals)
        {
            if (!one)
                continue;
            if (!copy.alive(one))
                copy.respawnCreature(one);
            copy.unitFlags(one, UnitFlag.uninteractible);
            if (selinRef)
                copy.castSpell(one, 44_355, selinRef); // Fel Crystal Visual
        }
    }

    /// The Scrying Orb's event: its database script (Kalecgos a minute on) once in a copy.
    void on(ref InstanceContext copy, const ref EventHappened e)
    {
        if (e.event != 16_547)
            return;
        if (orbUsed)
            copy.consume();
        orbUsed = true;
    }

    void on(ref InstanceContext copy, Step step)
    {
        if (step == Step.kaelBack)
            return cast(void)(kaelRef && copy.respawnCreature(kaelRef));
        if (!kalecgosRef)
            return;
        final switch (step)
        {
        case Step.kalecgosFlies: // over the stairs, then down to the orb's terrace
            Location at;
            if (copy.locationOf(kalecgosRef, at) && (at.x - 185) ^^ 2 + (at.y + 340) ^^ 2 < 9)
            {
                copy.moveTo(kalecgosRef, landing, 0, run: true);
                steps.after(Step.kalecgosArrives, 1.seconds);
            }
            else
                steps.after(Step.kalecgosFlies, 1.seconds);
            break;
        case Step.kalecgosArrives:
            Location at;
            if (copy.locationOf(kalecgosRef, at) && at.distanceSq(landing) < 9)
                steps.after(Step.land, 0.seconds);
            else
                steps.after(Step.kalecgosArrives, 1.seconds);
            break;
        case Step.land:
            copy.setFacing(kalecgosRef, landing.orientation);
            copy.castSpell(kalecgosRef, 44_762); // Camera Shake - Med
            steps.after(Step.credit, 1500.msecs);
            break;
        case Step.credit:
            if (bunnyRef)
                copy.castSpell(bunnyRef, 46_307); // Scrying Orb Kill Credit
            copy.castSpell(kalecgosRef, 24_085); // Transform Visual
            copy.despawn(kalecgosRef, 1500);
            steps.after(Step.human, 1000.msecs);
            break;
        case Step.human:
            copy.summon(kalecgosHuman, landing);
            kalecgosRef = EntityRef.init;
            break;
        case Step.kaelBack: break;
        }
    }
}

// Selin Fireheart ---------------------------------------------------------------------------------------------------

@creature("boss_selin_fireheart")
struct Selin
{
    static immutable Ability[] abilities = [
        { label: "felExplosion", spell: 44_314, aim: Aim.self, first: span(2100), every: span(2000),
          when: check("free") },
        { label: "drainLife", spell: 44_294, heroicSpell: 46_155, aim: Aim.randomPlayer, first: span(30_000, 45_000),
          every: span(12_000, 22_000), when: check("lowOnMana") },
        { label: "drainMana", spell: 46_153, aim: Aim.randomManaUser, first: span(10_000),
          every: span(17_500, 25_000), when: check("lowOnManaHeroic") },
    ];
    Abilities!abilities casts;
    // own timers: his run to a crystal (15-25 seconds into the fight, then 40-55 after each Mana Rage, 30-40 on
    // heroic); a look each second for his leash (west of his chamber).
    enum Step : ubyte { drainCrystal, leash }
    Schedule!Step steps;
    EntityRef crystal; // the one he drains
    bool empowered, draining;

    private void reset(ref CreatureContext me)
    {
        me.spellList(uint.max);
        steps.clear();
        crystal = EntityRef.init;
        empowered = draining = false;
        me.melee(on: true);
        me.combatMovement(on: true);
        me.castSelf(42_459, triggered: true); // Dual Wield
        me.emoteState(64); // (slumped, his crystals channelling into him)
    }
    void on(ref CreatureContext me, const ref Spawned e) { reset(me); }
    void on(ref CreatureContext me, const ref Reset e) { reset(me); }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.say(-1_585_000); // "You only waste my time!"
        me.emoteState(0);
        steps.after(Step.drainCrystal, (15_000 + me.random(10_001)).msecs);
        steps.after(Step.leash, 1.seconds);
    }

    void on(ref CreatureContext me, const ref Evaded e) { me.setPower(me.self, Power.mana, 0); }

    /// Not running to or draining a crystal.
    bool free(ref CreatureContext me) { return !draining; }

    /// Too little mana for Fel Explosion (its cost, 3231).
    bool lowOnMana(ref CreatureContext me) { return !draining && me.power(me.self, Power.mana) < 3231; }

    /// ditto, on heroic.
    bool lowOnManaHeroic(ref CreatureContext me) { return me.heroic && lowOnMana(me); }

    void on(ref CreatureContext me, Step step)
    {
        if (!me.inCombat)
            return;
        final switch (step)
        {
        case Step.leash:
            Location at;
            me.locationOf(me.self, at);
            if (at.x < 214)
                return me.evade();
            steps.after(Step.leash, 1.seconds);
            break;
        case Step.drainCrystal:
            if (me.casting)
                return cast(void) steps.after(Step.drainCrystal, 1.seconds);
            crystal = nearestCrystal(me);
            if (!crystal)
                return cast(void) steps.after(Step.drainCrystal, 5.seconds);
            // "No... more, I must have more!!", "My hunger knows no bounds!"
            me.say(me.random(2) ? -1_585_005 : -1_585_001);
            draining = true;
            me.melee(on: false);
            me.combatMovement(on: false); // (his own way, not his victim's)
            Location at;
            me.locationOf(crystal, at);
            me.moveNow(at, 1, run: true);
            break;
        }
    }

    private EntityRef nearestCrystal(ref CreatureContext me)
    {
        EntityRef[8] found;
        EntityRef best;
        float bestSq = float.max;
        Location mine, theirs;
        me.locationOf(me.self, mine);
        foreach (one; found[0 .. me.creaturesNearby(felCrystal, 60, found[])])
            if (me.alive(one) && me.locationOf(one, theirs) && mine.distanceSq(theirs) < bestSq)
            {
                best = one;
                bestSq = mine.distanceSq(theirs);
            }
        return best;
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point != 1 || !draining)
            return;
        me.melee(on: true);
        me.combatMovement(on: true);
        if (crystal && me.castSpell(44_329, crystal) == ActionResult.ok) // Fel Crystal Dummy
            me.say(-1_585_006); // "%s begins to channel from the nearby Fel Crystal. Destroy it!"
        else
            endDrain(me);
    }

    /// Mana Rage's end: a crystal still alive gave it in full (his words, and the crystal dies); either way, the next.
    void on(ref CreatureContext me, const ref AuraRemoved e)
    {
        if (e.spell != 44_320)
            return;
        if (crystal && me.alive(crystal))
        {
            me.say(-1_585_002); // "Yes!! I am a god!"
            empowered = true;
            me.signal(crystal, crystalSpent);
        }
        endDrain(me);
    }

    private void endDrain(ref CreatureContext me)
    {
        draining = false;
        crystal = EntityRef.init;
        steps.after(Step.drainCrystal, me.heroic ? (30_000 + me.random(10_001)).msecs
            : (40_000 + me.random(15_001)).msecs);
        if (const victim = me.victim)
            me.attack(victim);
    }

    /// His crystals die with him (the world DB's link, `selfKillOnDeath`).
    void on(ref CreatureContext me, const ref Died e)
    {
        EntityRef[8] found;
        foreach (one; found[0 .. me.creaturesNearby(felCrystal, 80, found[])])
            me.signal(one, crystalSpent);
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer) // "I am invincible!", "Enough distractions!"
            me.say(empowered ? -1_585_004 : -1_585_003);
    }
}

/// A Fel Crystal: still, channelling into Selin; drained, in reach and its Mana Rage into him; spent, it dies.
@creature("mob_fel_crystal")
struct FelCrystal
{
    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        me.combatMovement(on: false);
        me.melee(on: false);
        if (const him = me.creatureNearby(selin, 60))
            me.castSpell(44_355, him, triggered: true); // Fel Crystal Visual
    }

    void on(ref CreatureContext me, const ref SpellHit e)
    {
        if (e.spell != 44_329) // Fel Crystal Dummy
            return;
        me.unitFlags(UnitFlag.uninteractible, set: false);
        me.removeAura(me.self, 44_355);
        if (const him = me.creatureNearby(selin, 30))
            me.castSpell(44_320, him, triggered: true); // Mana Rage
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == crystalSpent)
            me.die();
    }
}

// Vexallus ----------------------------------------------------------------------------------------------------------

@creature("boss_vexallus")
struct Vexallus
{
    static immutable Ability[] abilities = [
        { label: "chainLightning", spell: 44_318, heroicSpell: 46_380, aim: Aim.randomPlayer, first: span(8000, 16_000),
          every: span(8000) },
        { label: "arcaneShock", spell: 44_319, heroicSpell: 46_381, aim: Aim.randomPlayer, first: span(25_000, 30_000),
          every: span(8000) },
    ];
    Abilities!abilities casts;
    ubyte threshold = 85; // his next Pure Energy's health
    bool overloaded;

    private void reset(ref CreatureContext me)
    {
        me.spellList(uint.max);
        threshold = 85;
        overloaded = false;
        despawnSparks(me);
    }
    void on(ref CreatureContext me, const ref Spawned e) { reset(me); }
    void on(ref CreatureContext me, const ref Reset e) { reset(me); }

    void on(ref CreatureContext me, const ref EnteredCombat e) { me.say(-1_585_007); } // "Drain... life!"

    void on(ref CreatureContext me, const ref Damaged e)
    {
        while (threshold >= 25 && e.crossed(threshold))
        {
            threshold -= 15;
            me.say(-1_585_008); // "Un...con...tainable."
            me.say(-1_585_011); // "Vexallus discharges pure energy!"
            if (me.heroic)
            {
                me.castSelf(46_154, triggered: true); // Summon Pure Energy (two)
                me.castSelf(46_159, triggered: true);
            }
            else
                me.castSelf(44_322, triggered: true);
        }
        if (!overloaded && e.crossed(20))
        {
            overloaded = true;
            me.castSelf(44_352, triggered: true); // Overload
            me.say(-1_585_009); // "Un...leash."
            me.say(-1_585_031); // "Vexallus overloads!"
        }
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            me.say(-1_585_010); // "Con...sume."
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        me.castSelf(47_108, triggered: true); // Clear Energy Feedback
        despawnSparks(me);
    }

    private void despawnSparks(ref CreatureContext me)
    {
        EntityRef[16] found;
        foreach (one; found[0 .. me.creaturesNearby(pureEnergy, 150, found[])])
            me.despawn(one);
    }
}

/// Pure Energy: chases a player, pulsing; struck down, it feeds back on its slayer and fades.
@creature("mob_pure_energy")
struct PureEnergy
{
    bool spent;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.deathPrevention(on: true);
        me.melee(on: false);
        me.castSelf(46_156, triggered: true); // Energy Bolt Periodic
        me.castSelf(44_326, triggered: true); // Pure Energy Passive
        me.zoneCombat();
        if (const who = me.selectTarget(Pick.random, PickFilter.player))
        {
            me.addThreat(who, 1_000_000);
            me.attack(who);
        }
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (spent || ulong(e.amount) + 1 < me.healthOf(me.self))
            return;
        spent = true; // (its slayer's feedback, and it fades)
        me.removeAura(me.self, 46_156);
        me.combatMovement(on: false);
        me.reactState(Reaction.passive);
        me.unitFlags(UnitFlag.uninteractible);
        if (e.attacker)
        {
            me.castSpell(44_328, e.attacker, triggered: true); // Energy Feedback (its channel)
            me.castAs(e.attacker, 44_335, e.attacker, triggered: true); // Energy Feedback
        }
        me.despawn(5000);
    }
}

/// Energy Feedback's channel (44328): the Pure Energy shrinks each second.
@spell("spell_energy_feedback_channel") @spellIds(44_328)
struct EnergyFeedbackChannel
{
    void on(ref SpellContext s, const ref AuraTicked e) { s.castSpell(e.caster, 44_339, e.caster); } // (shrink)
}

/// Clear Energy Feedback (47108): Energy Feedback off each it reaches.
@spell("spell_clear_energy_feedback") @spellIds(47_108)
struct ClearEnergyFeedback
{
    void on(ref SpellContext s, const ref EffectHit e) { s.removeAura(e.target, 44_335); }
}
