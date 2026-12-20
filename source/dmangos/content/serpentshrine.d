/// Serpentshrine Cavern (map 548): Hydross the Unstable, the Lurker Below, Leotheras the Blind, Morogrim Tidewalker,
/// Fathom-Lord Karathress, Lady Vashj.
///
/// Facts from CMaNGOS-tbc's `instance_serpent_shrine` and `boss_hydross_the_unstable` (his spell lists 2121601-3 in
/// the world database), and 2.4.3's Spell.dbc (each spell below is there, and in 3.3.5a's, but for the spawns'
/// summoning spells, 38188-38191 and 38198-38201: server-side, done here by the script).
/// - The instance keeps each fight's state; in 2.4.3 (after 2.3's change) the consoles open nothing and the bridge to
///   Lady Vashj may be raised at once.
/// - Hydross: out of a fight his helpers' Blue Beams hold him. In the Cleansing Field (its helper's aura around his
///   place) he is pure: frost swings, immune to frost, Water Tomb on a player not his victim, a Mark of Hydross every
///   fifteen seconds, each stronger. Leaving it he is corrupted: the beams stop, nature swings, immune to nature, Vile
///   Sludge, the Marks of Corruption. Each change: his threat gone, four spawns of the other kind, the marks from the
///   first. Berserk at ten minutes.
///
/// - A Serpentshrine Parasite comes after one of the players it sets on (its whole copy), and goes once it has
///   struck (CMaNGOS-tbc's `npc_serpentshrine_parasite`; here: a second and a half after reaching its prey, as no
///   event tells a script its creature struck).
/// - The consoles of the bosses are left to the world DB: after 2.3 they open nothing (and nobody can use them).
///
/// Cleansing Field (37935) is the helper's addon aura. Hydross changes form when he gains or loses it in combat,
/// after his current cast finishes.
///
/// In 2.4.3, the pre-pull water elementals walk the imported route past Hydross, where its waypoint script purifies them.
module dmangos.content.serpentshrine;

import core.time : Duration;
import dmangos.clientversion : byVersion;
import dmangos.scripting;

enum : uint
{
    hydross = 21_216, lurker = 21_217, leotheras = 21_215, karathress = 21_214, morogrim = 21_213, vashj = 21_212,
    pureSpawn = 22_035, taintedSpawn = 22_036, beamHelper = 21_933, murloc = 21_920,
    strangePool = 184_956, spellbinder = 21_806, innerDemon = 21_857, tinyTrigger = 21_987, worldTrigger = 15_384,
    enchantedElemental = 21_958, taintedElemental = 22_009, coilfangElite = 22_055, coilfangStrider = 22_056,
    toxicSporebat = 22_140, bridgePart = 184_203, generatorFirst = 185_051,
}

/// The fights, in the order of their states.
enum Fight : ubyte { hydross, lurker, leotheras, karathress, morogrim, vashj }

/// The fight of a creature of `entry`; -1 if none.
int fightOf(uint entry)
{
    switch (entry)
    {
    case hydross: return Fight.hydross;
    case lurker: return Fight.lurker;
    case leotheras: return Fight.leotheras;
    case karathress, 21_964, 21_965, 21_966: return Fight.karathress; // (and his three guards)
    case morogrim: return Fight.morogrim;
    case vashj: return Fight.vashj;
    default: return -1;
    }
}

enum Tag lurkerFished = tag!"serpentshrine.lurker_fished", lurkerFight = tag!"serpentshrine.lurker_fight",
    leotherasFreed = tag!"serpentshrine.leotheras_freed", whirlRetarget = tag!"serpentshrine.whirl_retarget",
    bridgeRaised = tag!"serpentshrine.bridge_raised", generatorUsed = tag!"serpentshrine.generator_used";

@instance("instance_serpent_shrine")
struct Serpentshrine
{
    EncounterState[Fight.max + 1] fights;
    @transient EntityRef pool, leo, lady;
    @transient EntityRef[3] bridge;
    ubyte spellbindersDead; // (Leotheras's: the third frees him)

    void on(ref InstanceContext copy, const ref Restored e)
    {
        foreach (ref fight; fights) // (the Lurker can be fished up again)
            if (fight == EncounterState.inProgress)
                fight = EncounterState.notStarted;
    }

    void on(ref InstanceContext copy, const ref CreatureLoaded e)
    {
        if (e.creature.entry == leotheras)
        {
            enum uint inCombat = 0x0008_0000; // (UNIT_FLAG_IN_COMBAT)
            leo = e.creature;
            // His fight cut short by a restart: he is banished again, and nobody left to free him.
            if (spellbindersDead >= 3 && fights[Fight.leotheras] != EncounterState.done
                && !(copy.unitFlagsOf(leo) & inCombat))
            {
                spellbindersDead = 0;
                copy.respawnKilled(spellbinder);
            }
        }
        else if (e.creature.entry == vashj)
            lady = e.creature;
    }

    void on(ref InstanceContext copy, const ref ObjectLoaded e)
    {
        if (e.object.entry >= bridgePart && e.object.entry < bridgePart + 3)
            bridge[e.object.entry - bridgePart] = e.object;
        if (e.object.entry == strangePool)
        {
            pool = e.object;
            if (fights[Fight.lurker] == EncounterState.done)
                copy.despawnObject(pool);
        }
    }

    /// The Lurker Below fished up from the Strange Pool, which is gone until he is fought again.
    void on(ref InstanceContext copy, const ref Signal e)
    {
        if (e.id == bridgeRaised || e.id == generatorUsed) // (Lady Vashj's)
        {
            if (e.id == bridgeRaised)
                foreach (part; bridge)
                    copy.useObject(part);
            copy.signal(lady, e.id, e.value);
            return;
        }
        const lurkerState = fights[Fight.lurker];
        if (e.id != lurkerFished || lurkerState == EncounterState.done || lurkerState == EncounterState.inProgress)
            return;
        copy.despawnObject(pool);
        copy.summon(lurker, lurkerRises);
        set(copy, Fight.lurker, EncounterState.inProgress);
    }

    void on(ref InstanceContext copy, const ref Asked e)
    {
        const fight = e.id == lurkerFight ? Fight.lurker : fightOf(e.id);
        if (fight >= 0)
            copy.answer(fights[fight]);
    }

    private void set(ref InstanceContext copy, int fight, EncounterState state)
    {
        if (fight < 0 || fights[fight] == EncounterState.done || fights[fight] == state)
            return;
        fights[fight] = state;
    }

    void on(ref InstanceContext copy, const ref CreatureEngaged e)
    {
        set(copy, fightOf(e.creature.entry), EncounterState.inProgress);
    }
    void on(ref InstanceContext copy, const ref CreatureEvaded e)
    {
        set(copy, fightOf(e.creature.entry), EncounterState.failed);
        if (e.creature.entry == leotheras) // (his Spellbinders back, to free him again)
        {
            copy.respawnKilled(spellbinder);
            spellbindersDead = 0;
        }
        if (e.creature.entry == lurker) // (the pool back, for another cast)
            copy.respawnObject(strangePool);
    }
    void on(ref InstanceContext copy, const ref CreatureDied e)
    {
        const entry = e.creature.entry;
        if (entry == spellbinder && ++spellbindersDead == 3)
            copy.signal(leo, leotherasFreed);
        if (entry == hydross || entry == lurker || entry == leotheras || entry == karathress || entry == morogrim
            || entry == vashj)
            set(copy, fightOf(entry), EncounterState.done);
    }
}

private enum uint frost = 1 << 4, nature = 1 << 3, cleansingField = 37_935;
private enum Tag fieldChanged = tag!"serpentshrine.hydross_field_changed";

immutable SpellRule[] spellRules = [{ spell: cleansingField, addonFriendAreaRecipient: hydross }];

@spell("spell_cleansing_field")
struct CleansingField
{
    void on(ref SpellContext spell, const ref AuraApplied e)
    {
        if (e.target.entry == hydross)
            spell.signal(e.target, fieldChanged);
    }

    void on(ref SpellContext spell, const ref AuraEnded e)
    {
        if (e.target.entry == hydross)
            spell.signal(e.target, fieldChanged);
    }
}

@creature("boss_hydross_the_unstable")
struct Hydross
{
    private enum uint summonWaterElemental = 36_459;
    private enum elementalPeriod = byVersion!(0, 20, 0);
    enum Phase : ubyte { pure_, corrupted }
    Phases!Phase phase;
    static immutable Ability[] abilities = [
        { label: "berserk", spell: 27_680, aim: Aim.self, first: span(600_000), every: span(600_000) },
        { label: "waterTomb", spell: 38_235, aim: Aim.randomNotVictim, first: span(7000), every: span(7000),
          phases: inPhases(Phase.pure_) },
        { label: "mark1", spell: 38_215, aim: Aim.self, first: span(15_000), every: span(1_200_000),
          phases: inPhases(Phase.pure_) },
        { label: "mark2", spell: 38_216, aim: Aim.self, first: span(30_000), every: span(1_200_000),
          phases: inPhases(Phase.pure_) },
        { label: "mark3", spell: 38_217, aim: Aim.self, first: span(45_000), every: span(1_200_000),
          phases: inPhases(Phase.pure_) },
        { label: "mark4", spell: 38_218, aim: Aim.self, first: span(60_000), every: span(1_200_000),
          phases: inPhases(Phase.pure_) },
        { label: "mark5", spell: 38_231, aim: Aim.self, first: span(75_000), every: span(1_200_000),
          phases: inPhases(Phase.pure_) },
        { label: "mark6", spell: 40_584, aim: Aim.self, first: span(90_000), every: span(15_000),
          phases: inPhases(Phase.pure_) },
        { label: "vileSludge", spell: 38_246, aim: Aim.randomPlayer, first: span(7000), every: span(15_000),
          phases: inPhases(Phase.corrupted) },
        { label: "corruption1", spell: 38_219, aim: Aim.self, first: span(15_000), every: span(1_200_000),
          phases: inPhases(Phase.corrupted) },
        { label: "corruption2", spell: 38_220, aim: Aim.self, first: span(30_000), every: span(1_200_000),
          phases: inPhases(Phase.corrupted) },
        { label: "corruption3", spell: 38_221, aim: Aim.self, first: span(45_000), every: span(1_200_000),
          phases: inPhases(Phase.corrupted) },
        { label: "corruption4", spell: 38_222, aim: Aim.self, first: span(60_000), every: span(1_200_000),
          phases: inPhases(Phase.corrupted) },
        { label: "corruption5", spell: 38_230, aim: Aim.self, first: span(75_000), every: span(1_200_000),
          phases: inPhases(Phase.corrupted) },
        { label: "corruption6", spell: 40_583, aim: Aim.self, first: span(90_000), every: span(15_000),
          phases: inPhases(Phase.corrupted) },
    ];
    Abilities!abilities casts;
    // own timers: beams and elementals out of combat, and a pending Cleansing Field transition after a cast.
    enum Step : ubyte { beams, field, elemental }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Reset e)
    {
        phase.go(this, me, Phase.pure_);
        becomePure(me);
        steps.clear();
        idleTimers();
    }
    void on(ref CreatureContext me, const ref Spawned e)
    {
        becomePure(me);
        idleTimers();
    }

    private void idleTimers()
    {
        steps.after(Step.beams, 5.seconds);
        static if (elementalPeriod)
            steps.every(Step.elemental, elementalPeriod.seconds);
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.sayText(20_231); // "I cannot allow you to interfere!"
        steps.cancel(Step.elemental);
        steps.after(Step.field, 1.msecs);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == fieldChanged && me.inCombat)
            steps.after(Step.field, 1.msecs);
    }

    void on(ref CreatureContext me, const ref SpellSummoned e)
    {
        if (e.spell == summonWaterElemental)
            me.walkPathOf(e.summoned);
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            me.sayText(phase.now == Phase.corrupted ? 20_233 + me.random(2) : 20_235 + me.random(2));
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        me.sayText(phase.now == Phase.corrupted ? 20_239 : 20_238); // "You... are the disease...", "I am... released."
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.beams:
            if (!me.inCombat)
                beams(me, on: true);
            break;
        case Step.elemental:
            if (!me.inCombat)
                me.castSelf(summonWaterElemental);
            break;
        case Step.field:
            changeForm(me);
            break;
        }
    }

    private void changeForm(ref CreatureContext me)
    {
        if (!me.inCombat)
            return;
        const inField = me.hasAura(me.self, cleansingField);
        if ((phase.now == Phase.pure_) == inField)
            return;
        if (!me.casting)
        {
            if (inField)
                cleanse(me);
            else
                corrupt(me);
        }
        if ((phase.now == Phase.pure_) != inField)
            steps.after(Step.field, 100.msecs);
    }

    /// His helpers channel their Blue Beams at him, or stop.
    private void beams(ref CreatureContext me, bool on)
    {
        EntityRef[4] found;
        foreach (helper; found[0 .. me.creaturesNearby(beamHelper, 80, found[])])
            if (on)
                me.castAs(helper, 38_015, me.self);
            else
                me.interrupt(helper);
    }

    /// Pure: frost swings, frost cannot hurt him, nature can.
    private void becomePure(ref CreatureContext me)
    {
        me.meleeSchool(4);
        me.schoolImmunity(frost, on: true);
        me.schoolImmunity(nature, on: false);
    }

    /// Out of the field: corrupted.
    private void corrupt(ref CreatureContext me)
    {
        if (me.castSelf(37_961) != ActionResult.ok) // Corruption (his corrupted shape)
            return;
        me.sayText(19_606); // "Aaghh, the poison..."
        phase.go(this, me, Phase.corrupted);
        beams(me, on: false);
        me.resetThreat();
        spawns(me, taintedSpawn);
        me.meleeSchool(3);
        me.schoolImmunity(nature, on: true);
        me.schoolImmunity(frost, on: false);
    }

    /// Back in the field: pure again.
    private void cleanse(ref CreatureContext me)
    {
        me.sayText(19_607); // "Better, much better."
        me.removeAura(me.self, 37_961);
        phase.go(this, me, Phase.pure_);
        beams(me, on: true);
        me.resetThreat();
        spawns(me, pureSpawn);
        becomePure(me);
    }

    /// Four spawns of `entry` about him (the server-side spells' own places are not known: a square, six yards out).
    private void spawns(ref CreatureContext me, uint entry)
    {
        import std.math : cos, sin, PI;

        const at = me.location;
        foreach (i; 0 .. 4)
        {
            const angle = at.orientation + PI / 4 + i * PI / 2;
            me.summon(entry, Location(at.x + 6 * cos(angle), at.y + 6 * sin(angle), at.z, at.orientation), 0);
        }
    }
}

/// A spawn of Hydross: it rises (Elemental Spawn-in), and three seconds on fights the zone.
@creature("npc_spawn_of_hydross")
struct SpawnOfHydross
{
    // own timers: its rising before it fights.
    enum Step : ubyte { fight }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.castSelf(25_035, triggered: true); // Elemental Spawn-in
        me.reactState(Reaction.passive);
        steps.after(Step.fight, 3.seconds);
    }
    void on(ref CreatureContext me, Step step)
    {
        me.reactState(Reaction.aggressive);
        me.zoneCombat();
    }
}

/// Morogrim Tidewalker's room: CMaNGOS's leash, west and east of it.
private bool beyondTidewalkerLeash(Location at)
{
    return at.x < 304.12f || at.x > 457.35f;
}

/// Where the Earthquake's murlocs come from (his summoning spells' places in the world database, 37766-39822:
/// six from the north, six from the south).
private immutable Location[12] murlocPlaces = [
    Location(266, -707, -2.91667, 5.34071), Location(260, -712, -2.91667, 5.34071),
    Location(254, -719, -2.91667, 5.34071), Location(260, -704, -2.91667, 5.11381),
    Location(253, -707, -2.91667, 5.2709), Location(250, -708, -2.91667, 5.14872),
    Location(528, -699, -6.91667, 3.9968), Location(534, -706, -6.91667, 3.9968),
    Location(540, -700, -6.91667, 4.32842), Location(535, -695, -6.91667, 4.01426),
    Location(533, -691, -6.91667, 4.31096), Location(529, -691, -6.91667, 4.31096),
];

/// The four Watery Graves, one for each player sent (each its own place).
private immutable uint[4] graves = [37_850, 38_023, 38_024, 38_025];
/// The four Water Globules' summoning spells.
private immutable uint[4] globules = [37_854, 37_858, 37_860, 37_861];

@creature("boss_morogrim_tidewalker")
struct MorogrimTidewalker
{
    enum Phase : ubyte { graves, globules }
    Phases!Phase phase;
    static immutable Ability[] abilities = [
        { label: "earthquake", spell: 37_764, aim: Aim.self, first: span(40_000), every: span(50_000) },
        { label: "tidalWave", spell: 37_730, aim: Aim.self, first: span(10_000, 15_000), every: span(20_000, 25_000) },
    ];
    Abilities!abilities casts;
    // own timers: the Watery Graves (four players sent, each to its own grave, not one spell's targets) and the
    // globules (four summoning spells at once), each with its lines; his room's leash.
    enum Step : ubyte { graves, globules, leash }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Reset e)
    {
        phase.go(this, me, Phase.graves);
        steps.clear();
        doubleAttack(me);
    }
    void on(ref CreatureContext me, const ref Spawned e) { doubleAttack(me); }

    private void doubleAttack(ref CreatureContext me)
    {
        if (!me.hasAura(me.self, 18_943))
            me.castSelf(18_943, triggered: true); // Double Attack
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.sayText(20_931); // "Flood of the deep, take you!"
        steps.after(Step.graves, 30.seconds);
        steps.after(Step.leash, 1.seconds);
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            me.sayText(20_937 + me.random(3));
    }

    void on(ref CreatureContext me, const ref Died e) { me.sayText(20_940); } // "Great currents of... Ageon..."

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (phase.now == Phase.graves && e.after < 25)
        {
            phase.go(this, me, Phase.globules);
            steps.cancel(Step.graves);
            steps.after(Step.globules, 0.seconds);
        }
    }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell != 37_764)
            return;
        me.sayText(20_700); // "The violent earthquake has alerted nearby Murlocs!"
        me.sayText(20_933 + me.random(2));
        foreach (at; murlocPlaces)
            me.summon(murloc, at, 0, me.randomTarget());
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.graves:
            sendToGraves(me);
            steps.after(Step.graves, 30.seconds);
            break;
        case Step.globules:
            me.sayText(20_935 + me.random(2));
            me.sayText(20_703); // "%s summons watery globules!"
            foreach (spell; globules)
                me.castSelf(spell, triggered: true);
            steps.after(Step.globules, 25.seconds);
            break;
        case Step.leash:
            if (beyondTidewalkerLeash(me.location))
                return me.evade();
            steps.after(Step.leash, 1.seconds);
            break;
        }
    }

    /// Up to four players at random, not his victim, each to its own Watery Grave.
    private void sendToGraves(ref CreatureContext me)
    {
        EntityRef[40] near, others;
        size_t n;
        const victim = me.victim;
        foreach (p; near[0 .. me.playersNear(100, near[])])
            if (p != victim)
                others[n++] = p;
        if (n == 0)
            return;
        me.sayText(20_701); // "%s sends his enemies to their watery graves!"
        foreach (grave; graves)
        {
            if (n == 0)
                return;
            const i = me.random(cast(uint) n);
            me.castSpell(grave, others[i], triggered: true);
            others[i] = others[--n];
        }
    }
}

/// A Water Globule: it drifts after a player, a new one every seven to ten seconds, and within five yards of any
/// bursts on it (Freeze) and is gone.
@creature("mob_water_globule")
struct WaterGlobule
{
    // own timers: its new target; its bursting (within five yards).
    enum Step : ubyte { retarget, burst }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.zoneCombat();
        steps.after(Step.retarget, 2.seconds);
        steps.after(Step.burst, 500.msecs);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.retarget:
            EntityRef[40] near;
            const n = me.playersNear(100, near[]);
            if (n > 0)
            {
                me.resetThreat();
                const target = near[me.random(cast(uint) n)];
                me.addThreat(target, 3_000_000);
                me.attack(target);
            }
            steps.after(Step.retarget, (7000 + me.random(3001)).msecs);
            break;
        case Step.burst:
            EntityRef[1] near;
            if (me.playersNear(5, near[]) > 0)
            {
                me.castSpell(37_871, near[0], triggered: true); // Freeze
                me.despawn();
                return;
            }
            steps.after(Step.burst, 500.msecs);
            break;
        }
    }
}

/// Fathom-Lord Karathress's room: CMaNGOS's leash, north and south of it (his and his guards').
private bool beyondKarathressLeash(Location at)
{
    return at.y > -425.0f || at.y < -624.0f;
}

/// Each guard's own room leash, each second.
private mixin template KarathressLeash()
{
    void leashCheck(ref CreatureContext me)
    {
        if (me.inCombat && beyondKarathressLeash(me.location))
            me.evade();
    }
}

@creature("boss_fathomlord_karathress")
struct Karathress
{
    static immutable Ability[] abilities = [
        { label: "cataclysmicBolt", spell: 38_441, aim: Aim.randomManaUser, first: span(10_000), every: span(10_000) },
        { label: "searNova", spell: 38_445, aim: Aim.self, first: span(20_000, 30_000), every: span(20_000, 30_000) },
        { label: "enrage", spell: 24_318, aim: Aim.self, first: span(600_000) },
    ];
    Abilities!abilities casts;
    bool blessed;
    // own timers: his room's leash.
    enum Step : ubyte { leash }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Reset e)
    {
        blessed = false;
        steps.clear();
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.sayText(20_000); // "Guards, attention! We have visitors...."
        steps.after(Step.leash, 1.seconds);
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            me.sayText(20_001 + me.random(3));
    }

    void on(ref CreatureContext me, const ref Died e) { me.sayText(20_004); } // "Her... excellency... awaits."

    /// Under three quarters each living guard stops and blesses him (Blessing of the Tides).
    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (blessed || e.after >= 75)
            return;
        blessed = true;
        bool any;
        foreach (guard; karathressGuards)
        {
            const g = me.creatureNearby(guard, 100);
            if (!g || !me.alive(g))
                continue;
            me.interrupt(g);
            any |= me.castAs(g, 38_449, me.self) == ActionResult.ok;
        }
        if (any)
            me.sayText(19_854); // "Your overconfidence will be your undoing! Guards, lend me your strength!"
    }

    void on(ref CreatureContext me, Step step)
    {
        if (me.inCombat && beyondKarathressLeash(me.location))
            return me.evade();
        steps.after(Step.leash, 1.seconds);
    }
}

private immutable uint[3] karathressGuards = [21_966, 21_965, 21_964]; // Sharkkis, Tidalvess, Caribdis

/// A guard's death: its power on Karathress (an aura casting one of its spells now and then) and his line.
private void guardFalls(ref CreatureContext me, uint power, uint line)
{
    me.castSelf(power, triggered: true);
    const lord = me.creatureNearby(karathress, 100);
    if (lord && me.alive(lord))
        me.sayAs(lord, line);
}

@creature("boss_fathomguard_sharkkis")
struct Sharkkis
{
    static immutable Ability[] abilities = [
        { label: "hurlTrident", spell: 38_374, aim: Aim.randomPlayer, first: span(2500), every: span(5000) },
        { label: "leechingThrow", spell: 29_436, aim: Aim.randomManaUser, first: span(20_000), every: span(20_000) },
        { label: "beastWithin", spell: 38_373, aim: Aim.self, first: span(30_000), every: span(30_000) },
        { label: "multiToss", spell: 38_366, aim: Aim.randomPlayer, first: span(7000, 11_000),
          every: span(7000, 12_000) },
    ];
    Abilities!abilities casts;
    // own timers: his room's leash; his pet (a Fathom Lurker or a Fathom Sporebat), again thirty seconds after it
    // died.
    enum Step : ubyte { leash, pet }
    Schedule!Step steps;
    mixin KarathressLeash;

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        steps.after(Step.leash, 1.seconds);
        steps.after(Step.pet, 10.seconds);
    }
    void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    void on(ref CreatureContext me, const ref Died e) { guardFalls(me, 38_455, 19_643); }
    void on(ref CreatureContext me, const ref SummonedDied e) { steps.after(Step.pet, 30.seconds); }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.leash:
            leashCheck(me);
            steps.after(Step.leash, 1.seconds);
            break;
        case Step.pet:
            if (me.castSelf(me.random(2) ? 38_433 : 38_431) != ActionResult.ok)
                steps.after(Step.pet, 1.seconds);
            break;
        }
    }
}

@creature("boss_fathomguard_tidalvess")
struct Tidalvess
{
    static immutable Ability[] abilities = [
        { label: "frostShock", spell: 38_234, aim: Aim.victim, first: span(25_000), every: span(25_000, 30_000) },
    ];
    Abilities!abilities casts;
    // own timers: his room's leash; a totem of one of the three kinds at random.
    enum Step : ubyte { leash, totem }
    Schedule!Step steps;
    mixin KarathressLeash;

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        steps.after(Step.leash, 1.seconds);
        steps.after(Step.totem, (20_000 + me.random(2001)).msecs);
    }
    void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    void on(ref CreatureContext me, const ref Died e) { guardFalls(me, 38_452, 19_645); }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.leash:
            leashCheck(me);
            steps.after(Step.leash, 1.seconds);
            break;
        case Step.totem:
            static immutable uint[3] totems = [38_236, 38_304, 38_306]; // Spitfire, Earthbind, Poison Cleansing
            if (me.castSelf(totems[me.random(3)]) == ActionResult.ok)
                steps.after(Step.totem, (16_000 + me.random(10_001)).msecs);
            else
                steps.after(Step.totem, 1.seconds);
            break;
        }
    }
}

@creature("boss_fathomguard_caribdis")
struct Caribdis
{
    static immutable Ability[] abilities = [
        { label: "waterBoltVolley", spell: 38_335, aim: Aim.self, first: span(35_000), every: span(30_000) },
        { label: "tidalSurge", spell: 38_358, aim: Aim.self, first: span(15_000, 20_000), every: span(15_000, 20_000) },
        { label: "cyclone", spell: 38_337, aim: Aim.randomPlayer, first: span(10_000, 15_000),
          every: span(45_000, 60_000) },
    ];
    Abilities!abilities casts;
    // own timers: his room's leash; Healing Wave on the first of the four under half.
    enum Step : ubyte { leash, heal }
    Schedule!Step steps;
    mixin KarathressLeash;

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        steps.after(Step.leash, 1.seconds);
        steps.after(Step.heal, 20.seconds);
    }
    void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    void on(ref CreatureContext me, const ref Died e) { guardFalls(me, 38_451, 19_644); }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.leash:
            leashCheck(me);
            steps.after(Step.leash, 1.seconds);
            break;
        case Step.heal:
            static immutable uint[4] healed = [karathress, 21_964, 21_966, 21_965];
            foreach (entry; healed)
            {
                const who = entry == 21_964 ? me.self : me.creatureNearby(entry, 100);
                if (who && me.alive(who) && me.healthPercentOf(who) < 50
                        && me.castSpell(38_330, who) == ActionResult.ok)
                {
                    steps.after(Step.heal, (12_000 + me.random(10_001)).msecs);
                    return;
                }
            }
            steps.after(Step.heal, 1.seconds);
            break;
        }
    }
}

/// Caribdis's Cyclone: its water and its whirling (throwing those it reaches), in the fight at once, after one
/// player and, every ten seconds, another.
@creature("npc_caribdis_cyclone")
struct CaribdisCyclone
{
    // own timers: its next player.
    enum Step : ubyte { pick }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.castSelf(38_464, triggered: true);
        me.castSelf(38_497, triggered: true);
        me.castSelf(38_516, triggered: true);
        me.zoneCombat();
        steps.after(Step.pick, 0.seconds);
    }
    void on(ref CreatureContext me, Step step)
    {
        const target = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim);
        if (target)
        {
            me.addThreat(target, 1_000_000);
            me.attack(target);
        }
        steps.after(Step.pick, 10.seconds);
    }
}

/// Caribdis's Tidal Surge: each it hits is thrown and then frozen (38353's knockback and stuns).
@spell("spell_tidal_surge_caribdis") @spellIds(38_358)
struct TidalSurge
{
    void on(ref SpellContext spell, const ref EffectHit e)
    {
        if (e.effect == 1)
            spell.castSpell(e.target, 38_353, e.target);
    }
}

/// Where the Lurker rises (CMaNGOS's place for him, by the Strange Pool).
private immutable Location lurkerRises = Location(38.4567, -417.324, -18.916666, 2.9496064);

/// The naga that come as the Lurker submerges, and their places (CMaNGOS's): six Coilfang Ambushers and three
/// Coilfang Guardians.
private immutable Location[9] nagaPlaces = [
    Location(99.992676, -275.775, -21.852718), Location(158.81189, -316.7783, -20.568338),
    Location(82.55382, -550.19965, -20.765057), Location(17.01065, -557.4272, -21.487282),
    Location(-14.230728, -549.0762, -21.056725), Location(-1.9712651, -540.2956, -21.792835),
    Location(106.962, -468.5177, -21.63681), Location(65.17899, -340.6617, -21.5217),
    Location(-49.6826, -414.9719, -20.54604),
];

/// The Strange Pool: one cast in ten (CMaNGOS's guess at a catch of five minutes on average) the Lurker rises
/// instead of a fish, if his fight is not won or going on; the pool is gone until he is fought again.
@gameObject("go_strange_pool")
struct StrangePool
{
    void on(ref GameObjectContext it, const ref ObjectUsed e)
    {
        if (it.random(100) >= 10)
            return;
        const state = it.askDungeon(lurkerFight);
        if (state != EncounterState.notStarted && state != EncounterState.failed)
            return;
        it.signalDungeon(lurkerFished);
        it.consume();
    }
}

@creature("boss_the_lurker_below")
struct LurkerBelow
{
    enum Phase : ubyte { rising, up, submerged }
    Phases!Phase phase;
    static immutable Ability[] abilities = [
        { label: "whirl", spell: 37_660, aim: Aim.self, first: span(18_000), every: span(18_000),
          when: check("free"), phases: inPhases(Phase.up) },
        { label: "geyser", spell: 37_478, aim: Aim.randomPlayer, first: span(50_000), every: span(50_000, 60_000),
          when: check("free"), phases: inPhases(Phase.up) },
    ];
    bool spouting; // (his abilities wait, their timers running: CMaNGOS's combat script status)

    bool free(ref CreatureContext me) { return !spouting; }
    Abilities!abilities casts;
    // own timers: rising (two seconds, then the fight), Spout (its turning a 72nd of a circle each fifth of a
    // second for sixteen seconds) and submerging (a minute down, his naga up); Water Bolt while none is in his reach.
    enum Step : ubyte { rise, spout, spoutEnd, submerge, surface, waterBolt }
    Schedule!Step steps;
    uint unreached; // the Water Bolt checks with nobody in his reach, one after another

    void on(ref CreatureContext me, const ref Spawned e)
    {
        phase.go(this, me, Phase.rising);
        me.reactState(Reaction.passive);
        me.combatMovement(on: false);
        me.melee(on: false);
        steps.after(Step.rise, 2.seconds);
    }

    void on(ref CreatureContext me, const ref Evaded e) { me.despawn(); }
    void on(ref CreatureContext me, const ref Died e) {}

    private void fightSteps()
    {
        steps.after(Step.spout, 42.seconds);
        steps.after(Step.submerge, 90.seconds);
        steps.after(Step.waterBolt, 2.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.rise:
            phase.go(this, me, Phase.up);
            me.reactState(Reaction.aggressive);
            me.melee(on: true);
            me.zoneCombat();
            fightSteps();
            break;
        case Step.spout:
            if (phase.now != Phase.up || spouting || me.castSelf(37_431) != ActionResult.ok)
            {
                steps.after(Step.spout, 1.seconds);
                return;
            }
            me.sayText(20_774); // "%s takes a deep breath!"
            spouting = true;
            me.melee(on: false);
            me.holdFacing(on: true);
            steps.after(Step.spoutEnd, 16.seconds);
            steps.after(Step.spout, 45.seconds);
            break;
        case Step.spoutEnd:
            me.removeAura(me.self, 37_429);
            me.removeAura(me.self, 37_430);
            spouting = false;
            me.melee(on: true);
            me.holdFacing(on: false);
            casts.reset!"whirl"(2000);
            break;
        case Step.submerge:
            if (phase.now != Phase.up || spouting)
            {
                steps.after(Step.submerge, 1.seconds);
                return;
            }
            if (me.castSelf(28_819) != ActionResult.ok) // Submerge Visual
            {
                steps.after(Step.submerge, 1.seconds);
                return;
            }
            me.castSelf(34_098, triggered: true); // ClearAllDebuffs
            phase.go(this, me, Phase.submerged);
            foreach (i, at; nagaPlaces)
                me.summon(i < 6 ? 21_865 : 21_873, at, 0, me.randomTarget());
            me.unitFlags(UnitFlag.uninteractible, set: true);
            me.melee(on: false);
            steps.cancel(Step.spout);
            steps.cancel(Step.waterBolt);
            steps.after(Step.surface, 60.seconds);
            break;
        case Step.surface:
            me.removeAura(me.self, 28_819);
            me.unitFlags(UnitFlag.uninteractible, set: false);
            phase.go(this, me, Phase.up);
            me.melee(on: true);
            casts.reset!"whirl"(0);
            casts.reset!"geyser"(50_000);
            steps.after(Step.spout, 2.seconds);
            steps.after(Step.submerge, 120.seconds);
            steps.after(Step.waterBolt, 2.seconds);
            break;
        case Step.waterBolt:
            const victim = me.victim;
            if (spouting)
                unreached = 0;
            else if (victim && me.inMeleeReach(victim))
                unreached = 0;
            else if (++unreached > 1)
            {
                const target = me.selectTarget(Pick.random, PickFilter.player);
                if (target && me.castSpell(37_138, target) == ActionResult.ok)
                {
                    steps.after(Step.waterBolt, 2500.msecs);
                    return;
                }
            }
            steps.after(Step.waterBolt, 500.msecs);
            break;
        }
    }
}

/// Spout (37431): he turns one way or the other, at random.
@spell("spell_lurker_spout_initial") @spellIds(37_431)
struct SpoutInitial
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        it.castSpell(e.target, it.random(2) ? 37_429 : 37_430, e.target);
    }
}

/// Spout's turning (37429 left, 37430 right): each fifth of a second he turns a 72nd of a circle and spouts before
/// him (37433).
@spell("spell_lurker_spout_turning") @spellIds(37_429, 37_430)
struct SpoutTurning
{
    void on(ref SpellContext it, const ref AuraTicked e)
    {
        import std.math : PI;

        it.turn(e.target, (it.spellId == 37_429 ? 2 : -2) * PI / 72);
        it.castSpell(e.target, 37_433, e.target);
    }
}

/// Leotheras's room: CMaNGOS's leash, a box about it.
private bool beyondLeotherasLeash(Location at)
{
    return !(at.x > 290.0f && at.x < 411.0f && at.y > -526.0f && at.y < -299.0f);
}

@creature("boss_leotheras_the_blind")
struct Leotheras
{
    enum Phase : ubyte { human, demon, kneeling, last }
    Phases!Phase phase;
    static immutable Ability[] abilities = [
        { label: "berserk", spell: 27_680, aim: Aim.self, first: span(600_000) },
        { label: "whirlwind", spell: 37_640, aim: Aim.self, first: span(18_000), every: span(32_000),
          phases: inPhases(Phase.human, Phase.last) },
        { label: "chaosBlast", spell: 37_674, aim: Aim.victim, first: span(100), every: span(2000, 3000),
          phases: inPhases(Phase.demon) },
        { label: "insidiousWhisper", spell: 37_676, aim: Aim.self, first: span(20_000), say: 19_597,
          phases: inPhases(Phase.demon), interruptsCurrent: true }, // "We all have our demons...."
    ];
    Abilities!abilities casts;
    bool awake;
    // own timers: his banishment out of a fight; Metamorphosis each minute (and back); kneeling eleven seconds as
    // his demon is torn from him; his room's leash.
    enum Step : ubyte { banish, metamorphosis, rise, leash }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Reset e)
    {
        phase.go(this, me, Phase.human);
        steps.clear();
        awake = false;
        me.reactState(Reaction.passive);
        me.unitFlags(UnitFlag.immuneToPlayer, set: true);
        me.unitFlags(UnitFlag.uninteractible, set: false); // (given up as his demon left him)
        me.standState(StandState.kneel);
        me.melee(on: true);
        me.restoreEquipment();
        me.rangedMode(on: false);
        steps.after(Step.banish, 1.seconds);
    }
    void on(ref CreatureContext me, const ref Spawned e)
    {
        Reset nothing;
        on(me, nothing);
    }

    /// The third Greyheart Spellbinder dead: his banishment ends. A whirl's: his threat gone, a player at random
    /// much hated.
    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == whirlRetarget)
        {
            me.resetThreat();
            const target = me.selectTarget(Pick.random, PickFilter.player);
            if (target)
                me.addThreat(target, 100_000);
            return;
        }
        if (e.id != leotherasFreed || awake)
            return;
        awake = true;
        steps.cancel(Step.banish);
        me.removeAura(me.self, 37_546);
        me.standState(StandState.stand);
        me.unitFlags(UnitFlag.immuneToPlayer, set: false);
        me.reactState(Reaction.aggressive);
        me.sayText(19_596); // "Finally, my banishment ends!"
        me.zoneCombat();
        me.resetThreat();
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        steps.after(Step.metamorphosis, 60.seconds);
        steps.after(Step.leash, 1.seconds);
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            me.sayText((phase.now == Phase.demon ? 19_993 : 19_996) + me.random(3));
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        me.sayText(19_999); // "You cannot kill me, fools! I'll be back..."
        me.castSelf(37_750, triggered: true); // Clear Consuming Madness
    }

    void on(ref CreatureContext me, const ref Evaded e) { me.castSelf(37_750, triggered: true); }

    /// Whirlwind: on a player at random, much hated (CMaNGOS's 100000).
    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell != 37_640)
            return;
        const target = me.selectTarget(Pick.random, PickFilter.player);
        if (target)
            me.addThreat(target, 100_000);
    }

    /// Under 15%: his demon torn from him, he kneels.
    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (e.after >= 15 || phase.now == Phase.kneeling || phase.now == Phase.last)
            return;
        me.removeAura(me.self, 37_640);
        me.sayText(19_501); // "No... no! What have you done? I am the master!..."
        if (phase.now == Phase.demon)
        {
            me.interrupt();
            me.removeAura(me.self, 37_673);
            me.restoreEquipment();
            me.rangedMode(on: false);
            me.resetThreat();
        }
        phase.go(this, me, Phase.kneeling);
        steps.cancel(Step.metamorphosis);
        me.melee(on: false);
        me.combatMovement(on: false);
        me.holdFacing(on: true);
        me.unitFlags(UnitFlag.uninteractible, set: true);
        me.standState(StandState.kneel);
        steps.after(Step.rise, 11.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.banish:
            if (!me.inCombat && !awake)
                me.castSelf(37_546); // Banish
            break;
        case Step.metamorphosis:
            if (phase.now == Phase.human)
                toDemon(me);
            else if (phase.now == Phase.demon)
                toHuman(me);
            steps.after(Step.metamorphosis, 60.seconds);
            break;
        case Step.rise: // his shadow, and he fights on as himself
            me.summon(21_875, me.location, 0, me.victim); // Shadow of Leotheras
            me.unitFlags(UnitFlag.uninteractible, set: false);
            me.standState(StandState.stand);
            me.melee(on: true);
            me.combatMovement(on: true);
            me.holdFacing(on: false);
            phase.go(this, me, Phase.last);
            casts.reset!"whirlwind"(1000 + me.random(9001));
            break;
        case Step.leash:
            if (beyondLeotherasLeash(me.location))
            {
                me.evade();
                return;
            }
            steps.after(Step.leash, 1.seconds);
            break;
        }
    }

    private void toDemon(ref CreatureContext me)
    {
        if (me.castSelf(37_673) != ActionResult.ok) // Metamorphosis
            return;
        me.removeAura(me.self, 37_640);
        me.sayText(19_595); // "Be gone, trifling elf. I am in control now!"
        me.equip(0, 0, 0);
        me.rangedMode(on: true, 35);
        me.resetThreat();
        phase.go(this, me, Phase.demon);
    }

    private void toHuman(ref CreatureContext me)
    {
        me.interrupt();
        me.removeAura(me.self, 37_673);
        me.restoreEquipment();
        me.rangedMode(on: false);
        me.resetThreat();
        phase.go(this, me, Phase.human);
        casts.reset!"whirlwind"(1000 + me.random(9001));
    }
}

/// An inner demon: it fights its player alone (its faction one only its player is set against), Shadow Bolts; its
/// death by its player ends that player's Insidious Whisper.
@creature("npc_inner_demon")
struct InnerDemon
{
    static immutable Ability[] abilities = [
        { label: "shadowBolt", spell: 39_309, aim: Aim.victim, first: span(6100, 8400), every: span(7900, 12_500) },
    ];
    Abilities!abilities casts;
    EntityRef player;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.castSelf(37_716, triggered: true); // Demon Link
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        if (!player)
            player = me.victim;
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        if (player && (e.killer == player || e.killer == me.self))
            me.removeAura(player, 37_676);
    }
}

/// Insidious Whisper (37676): at most four, not his victim, not one he controls; each its inner demon, set against
/// it alone (its own faction, one of five); its time out, Leotheras takes its mind (Consuming Madness).
@spell("spell_insidious_whisper") @spellIds(37_676)
struct InsidiousWhisper
{
    void on(ref SpellContext it, const ref TargetChecked e)
    {
        it.keepAtMost(4);
        if (e.target == it.victimOf(e.caster) || !e.target.isPlayer || !it.playerControlled(e.target))
            it.exclude();
    }

    void on(ref SpellContext it, const ref AuraApplied e)
    {
        if (!e.target.isPlayer)
            return;
        EntityRef[8] demons;
        const n = it.creaturesNearby(e.caster, innerDemon, 150, demons[]) % 5;
        auto at = it.location(e.target);
        at.x += 2;
        const demon = it.summon(innerDemon, at, 0, e.target);
        it.setFaction(demon, 1829 + cast(uint) n);
        it.addThreat(demon, e.target, 50_000);
        it.forceReaction(e.target, 1018 + cast(uint) n, 1, on: true); // (hostile)
        it.setAuraValue(e.target, 37_676, 1018 + cast(int) n);
    }

    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (e.value)
            it.forceReaction(e.target, e.value, 1, on: false);
        if (e.expired && it.inCombat(e.caster))
        {
            it.castSpell(e.caster, 37_749, e.target); // Consuming Madness
            it.modifyThreat(e.caster, e.target, -100);
        }
    }
}

/// Clear Consuming Madness (37750): the whispers end, those whose minds he took die with him, the demons go.
@spell("spell_clear_consuming_madness") @spellIds(37_750)
struct ClearConsumingMadness
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.effect != 1)
            return;
        it.removeAura(e.target, 37_676);
        if (it.hasAura(e.target, 37_749))
        {
            it.removeAura(e.target, 37_749);
            it.damage(e.target, it.health(e.target));
        }
        if (it.hasAura(e.target, 37_716) && !e.target.isPlayer)
            it.despawn(e.target);
    }
}

/// Leotheras's Whirlwind: as it ends his threat is gone (37640); each whirl one in three his threat is gone and a
/// player at random much hated (37641).
@spell("spell_leotheras_whirlwind_aura") @spellIds(37_640)
struct LeotherasWhirlwind
{
    void on(ref SpellContext it, const ref AuraEnded e)
    {
        it.modifyThreat(e.target, EntityRef.init, -100);
    }
}

/// ditto
@spell("spell_leotheras_whirlwind_proc") @spellIds(37_641)
struct LeotherasWhirl
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.effect != 2 || it.random(3) != 0 || !it.hasAura(e.caster, 37_640))
            return;
        it.signal(e.caster, whirlRetarget);
    }
}

// ---------------------------------------------------------------------------------------------------------------------
// Lady Vashj
// ---------------------------------------------------------------------------------------------------------------------

/// Her platform's middle, where she stands for her shield (CMaNGOS's `afMiddlePos`).
private immutable Location vashjMiddle = Location(29.8326f, -923.274f, 42.90189f, 0);
/// Her four Shield Generators (185051-185054), by entry, where they stand.
private immutable Location[4] generatorAt = [
    Location(50.1f, -944.3f, 44.2f, 0), Location(50.1f, -903.3f, 44.2f, 0),
    Location(9.1f, -903.3f, 44.2f, 0), Location(9.1f, -944.3f, 44.2f, 0)];
/// Where the Toxic Spore Bats come from: the first points of their entry's paths 4, 5, 6 (2.4.3 Spell.dbc has not the
/// summoning spells, 38489/38492/38493).
private immutable Location[3] sporebatFrom = [
    Location(136.5f, -720.8f, 128.2f, 0), Location(-117.5f, -740.8f, 128.2f, 0), Location(-15.5f, -710.8f, 210.2f, 0)];

/// The bridge console: the bridge rises, and Lady Vashj speaks once a player comes near.
@gameObject("go_vashj_bridge")
struct VashjBridge
{
    void on(ref GameObjectContext go, const ref ObjectUsed e) { go.signalDungeon(bridgeRaised); }
}

/// A Shield Generator, used with a Tainted Core: its barrier on Lady Vashj ends (as the instance tells her).
@gameObject("go_shield_generator")
struct ShieldGenerator
{
    void on(ref GameObjectContext go, const ref ObjectUsed e) { go.signalDungeon(generatorUsed, go.self.entry); }
}

@creature("boss_lady_vashj")
struct LadyVashj
{
    enum Phase : ubyte { one, toMiddle, two, three }
    Phases!Phase phase;
    static immutable Ability[] abilities = [
        { label: "shockBlast", spell: 38_509, aim: Aim.victim, first: span(1000, 60_000), every: span(10_000, 20_000),
          phases: inPhases(Phase.one, Phase.three) },
        { label: "staticCharge", spell: 38_280, aim: Aim.randomPlayer, first: span(10_000, 25_000),
          every: span(10_000, 30_000), phases: inPhases(Phase.one, Phase.three) },
        { label: "entangle", spell: 38_316, aim: Aim.self, first: span(30_000), every: span(20_000, 30_000),
          when: check("meleeing"), phases: inPhases(Phase.one, Phase.three) },
        { label: "forkedLightning", spell: 38_145, aim: Aim.randomPlayer, first: span(3000, 5000),
          every: span(3000, 6000), phases: inPhases(Phase.two) },
    ];
    Abilities!abilities casts;
    // own timers: her bow (a Multi-Shot after three Shoots, one in four, and her words one in six); her intro once the
    // bridge rises; the waves of her second phase (Enchanted Elementals from each side, an Elite, a Strider, a Tainted
    // Elemental fifty seconds after the last died or went) and the Toxic Spore Bats of her third, faster and faster.
    enum Step : ubyte { intro, bow, enchanted, elite, strider, tainted, taintedGone, sporebat }
    Schedule!Step steps;
    ubyte shots, generatorsDown;
    uint sporebatEvery = 30_000;
    EntityRef tainted;
    EntityRef[32] ring; // the triggers of the outer ring
    ubyte ringSize;

    bool meleeing(ref CreatureContext me) { return me.victim && me.inMeleeReach(me.victim); }

    void on(ref CreatureContext me, const ref Reset e)
    {
        phase.go(this, me, Phase.one);
        steps.clear();
        shots = generatorsDown = 0;
        sporebatEvery = 30_000;
        tainted = EntityRef.init;
        me.combatMovement(on: true);
        me.rangedMode(on: true, 40);
        me.rooted(on: false);
        me.unitFlags(UnitFlag.pacified, set: false);
    }

    void on(ref CreatureContext me, const ref Spawned e)
    {
        Reset nothing;
        on(me, nothing);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == bridgeRaised)
            steps.after(Step.intro, 10.seconds);
        else if (e.id == generatorUsed && phase.now == Phase.two)
            generatorDown(me, e.value);
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.sayText(vashjAggro[me.random(vashjAggro.length)]);
        me.castSelf(39_495, triggered: true); // Remove Tainted Cores
        steps.after(Step.bow, 2.seconds);
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            me.sayText(20_093 + me.random(3)); // "Your time ends now!", "You have failed!", "Be'lemer an-delei!"
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        me.sayText(20_096); // "Lord Illidan, I... I am... sorry."
        clearWaves(me);
    }

    void on(ref CreatureContext me, const ref Evaded e) { clearWaves(me); }

    /// Her waves go with her.
    private void clearWaves(ref CreatureContext me)
    {
        EntityRef[64] found;
        foreach (entry; [enchantedElemental, taintedElemental, coilfangElite, coilfangStrider, toxicSporebat])
            foreach (summoned; found[0 .. me.creaturesNearby(entry, 250, found[])])
                me.despawn(summoned);
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (phase.now != Phase.one || !e.crossed(70))
            return;
        phase.go(this, me, Phase.toMiddle);
        steps.cancel(Step.bow);
        me.combatMovement(on: false);
        me.moveNow(vashjMiddle, 1);
    }

    /// In the middle: her shield, from the four generators' triggers, and her second phase's waves.
    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point != 1 || phase.now != Phase.toMiddle)
            return;
        me.sayText(20_092); // "The time is now! Leave none standing!"
        foreach (i; 0 .. 4)
        {
            const generator = me.objectNearby(185_051 + i, 60);
            if (generator)
                me.objectUsable(generator, usable: true);
        }
        EntityRef[4] triggers;
        foreach (trigger; triggers[0 .. me.creaturesNearby(tinyTrigger, 60, triggers[])])
            me.castAs(trigger, 38_112, me.self); // Magic Barrier
        if (ringSize == 0)
            findRing(me);
        me.rooted(on: true);
        me.unitFlags(UnitFlag.pacified, set: true);
        phase.go(this, me, Phase.two);
        steps.after(Step.enchanted, 10.seconds);
        steps.after(Step.elite, 47.seconds);
        steps.after(Step.strider, 62.seconds);
        steps.after(Step.tainted, 53.seconds);
    }

    void on(ref CreatureContext me, const ref SummonedDied e)
    {
        if (e.summoned != tainted)
            return;
        tainted = EntityRef.init;
        steps.cancel(Step.taintedGone);
        if (phase.now == Phase.two)
            steps.after(Step.tainted, 50.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.intro:
            EntityRef[1] near;
            if (me.playersNear(120, near[]) == 0)
                steps.after(Step.intro, 5.seconds);
            else
                me.sayText(20_085); // "Water... is life..."
            break;
        case Step.bow:
            bow(me);
            steps.after(Step.bow, (2000 + me.random(1001)).msecs);
            break;
        case Step.enchanted: // one from each side
            foreach (side; 0 .. 4)
                summonAtRing(me, enchantedElemental, side);
            steps.after(Step.enchanted, 10.seconds);
            break;
        case Step.elite:
            summonAtRing(me, coilfangElite, -1);
            steps.after(Step.elite, 46.seconds);
            break;
        case Step.strider:
            const strider = summonAtRing(me, coilfangStrider, -1);
            if (strider)
                me.castAs(strider, 38_257, strider, triggered: true); // Panic Periodic
            steps.after(Step.strider, 60.seconds);
            break;
        case Step.tainted:
            tainted = summonAtRing(me, taintedElemental, -1, Pick.random);
            steps.after(Step.taintedGone, 16.seconds);
            break;
        case Step.taintedGone: // gone unkilled, the next in fifty seconds
            const last = tainted;
            tainted = EntityRef.init;
            if (last && me.alive(last))
                me.despawn(last);
            if (phase.now == Phase.two)
                steps.after(Step.tainted, 50.seconds);
            break;
        case Step.sporebat:
            me.summon(toxicSporebat, sporebatFrom[me.random(3)]);
            if (sporebatEvery > 2000)
                sporebatEvery -= 2000;
            steps.after(Step.sporebat, sporebatEvery.msecs);
            break;
        }
    }

    /// Her bow, the victim beyond her reach: Shoot, or after three a Multi-Shot one in four; her words one in six.
    private void bow(ref CreatureContext me)
    {
        if (!me.victim || me.inMeleeReach(me.victim) || me.casting)
            return;
        const multi = shots >= 3 && me.random(4) == 0;
        if (me.castSpell(multi ? 38_310 : 38_295, me.victim) != ActionResult.ok)
            return;
        shots = multi ? 0 : cast(ubyte)(shots + 1);
        if (me.random(6) == 0)
            me.sayText(me.random(2) ? 20_086 : 20_087); // "Straight to the heart!", "Seek your mark!"
    }

    /// A generator used: its trigger's barrier ends, she loses a twentieth of her health; the four down (or the
    /// barrier gone), her third phase.
    private void generatorDown(ref CreatureContext me, int entry)
    {
        const i = entry - 185_051;
        if (i < 0 || i >= 4)
            return;
        const generator = me.objectNearby(entry, 60);
        if (generator)
            me.objectUsable(generator, usable: false);
        EntityRef[4] triggers;
        foreach (trigger; triggers[0 .. me.creaturesNearby(tinyTrigger, 60, triggers[])])
        {
            Location at;
            if (me.locationOf(trigger, at) && distance2(at, generatorAt[i]) < 5 * 5)
                me.interrupt(trigger);
        }
        ++generatorsDown;
        me.setHealthPercent(me.healthPercent > 5 ? me.healthPercent - 5 : 1);
        if (generatorsDown >= 4 || !me.hasAura(me.self, 38_112))
            toPhaseThree(me);
    }

    private void toPhaseThree(ref CreatureContext me)
    {
        me.sayText(20_210); // "You may want to take cover."
        me.rooted(on: false);
        me.unitFlags(UnitFlag.pacified, set: false);
        me.combatMovement(on: true);
        phase.go(this, me, Phase.three);
        foreach (wave; [Step.enchanted, Step.elite, Step.strider, Step.tainted, Step.taintedGone])
            steps.cancel(wave);
        casts.reset!"shockBlast"(1000 + me.random(59_001));
        casts.reset!"staticCharge"(10_000 + me.random(15_001));
        casts.reset!"entangle"(30_000);
        steps.after(Step.bow, 2.seconds);
        steps.after(Step.sporebat, 10.seconds);
        me.resetThreat();
    }

    /// The outer ring's triggers (beyond 75 yards of her), sorted into her four sides by their angle from her.
    private void findRing(ref CreatureContext me)
    {
        EntityRef[64] near;
        foreach (trigger; near[0 .. me.creaturesNearby(worldTrigger, 150, near[])])
        {
            Location at;
            if (ringSize < ring.length && me.locationOf(trigger, at) && distance2(at, me.location) > 75 * 75)
                ring[ringSize++] = trigger;
        }
    }

    /// A creature of `entry` at a trigger of the ring, on `side` (0-3; -1 any); it fights the player `pick` chooses
    /// (nearest), or none for an Enchanted Elemental.
    private EntityRef summonAtRing(ref CreatureContext me, uint entry, int side, Pick pick = Pick.nearest)
    {
        EntityRef[32] onSide;
        size_t n;
        foreach (trigger; ring[0 .. ringSize])
        {
            Location at;
            if (me.locationOf(trigger, at) && (side < 0 || sideOf(me.location, at) == side))
                onSide[n++] = trigger;
        }
        Location at;
        if (n == 0 || !me.locationOf(onSide[me.random(cast(uint) n)], at))
            return EntityRef.init;
        const target = entry == enchantedElemental ? EntityRef.init : me.selectTarget(pick, PickFilter.player);
        return me.summon(entry, at, 0, target);
    }
}

private immutable uint[5] vashjAggro = [20_088, 20_089, 20_091, 20_090, 19_679];

/// The side of `at` from `from`: 0 north (+x), 1 east, 2 south, 3 west, by quarter circles about each.
private int sideOf(Location from, Location at)
{
    import std.math : atan2, PI;

    auto angle = atan2(at.y - from.y, at.x - from.x) * 180 / PI;
    if (angle < 0)
        angle += 360;
    return angle > 315 || angle < 45 ? 0 : angle < 135 ? 1 : angle < 225 ? 2 : 3;
}

private float distance2(Location a, Location b)
{
    return (a.x - b.x) ^^ 2 + (a.y - b.y) ^^ 2;
}

/// An Enchanted Elemental: it goes to Lady Vashj, not fighting; in her reach it gives her Surge.
@creature("mob_enchanted_elemental")
struct EnchantedElemental
{
    // own timers: its look for her each second as it goes (CMaNGOS's `MoveInLineOfSight`).
    enum Step : ubyte { look }
    Schedule!Step steps;
    EntityRef lady;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        lady = me.creatureNearby(vashj, 200);
        if (lady)
            me.follow(lady, 0, 0);
        steps.after(Step.look, 1.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (lady && me.distanceTo(lady) <= 5)
            me.castSelf(38_044, triggered: true); // Surge
        steps.after(Step.look, 1.seconds);
    }
}

/// A Toxic Spore Bat: it drops spores as it flies in on its path (4-6, by where it came from), then about the
/// platform on one of three at random, again and again.
@creature("npc_toxic_sporebat")
struct ToxicSporebat
{
    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        me.castSelf(38_571, triggered: true); // Spore Drop
        Location at = me.location;
        uint path = 4;
        foreach (i, from; sporebatFrom)
            if (distance2(at, from) < 10 * 10)
                path = 4 + cast(uint) i;
        me.walkPath(path);
    }

    void on(ref CreatureContext me, const ref WaypointReached e)
    {
        if (e.path >= 4 && e.point == 8)
            me.walkPath(1 + me.random(3));
    }
}

/// Spore Drop's effect (38573): each it reaches sows Toxic Spores (38574).
@spell("spell_spore_drop_effect") @spellIds(38_573)
struct SporeDropEffect
{
    void on(ref SpellContext it, const ref EffectHit e) { it.castSpell(e.target, 38_574, EntityRef.init); }
}

/// A Serpentshrine Parasite: after one of the players at random; gone once it struck.
@creature("npc_serpentshrine_parasite")
struct SerpentshrineParasite
{
    // own timers: a look every half second for its prey in reach (no event tells it it struck).
    enum Step : ubyte { look }
    Schedule!Step steps;
    bool struck;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.zoneCombat();
        if (const prey = me.selectTarget(Pick.random, PickFilter.player))
            me.fixate(prey);
        steps.every(Step.look, 500.msecs);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (struck || !me.victim || !me.inMeleeReach(me.victim))
            return;
        struck = true;
        steps.clear();
        me.despawn(1500);
    }
}
