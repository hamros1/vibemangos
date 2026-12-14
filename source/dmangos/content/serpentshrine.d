/// Serpentshrine Cavern (map 548): Hydross the Unstable.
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
/// The Cleansing Field is its helper's area aura on friends (37935, by its addon), which the core does not yet put on
/// others: Hydross is in it within its 20 yards of the helper.
///
/// Left out: the water elementals summoned around him before a fight (their purification is the world database's;
/// summoned alone every twenty seconds they would gather, hostile, for an hour and more).
module dmangos.content.serpentshrine;

import core.time : Duration;
import dmangos.scripting;

enum : uint
{
    hydross = 21216, lurker = 21217, leotheras = 21215, karathress = 21214, morogrim = 21213, vashj = 21212,
    pureSpawn = 22035, taintedSpawn = 22036, beamHelper = 21933, fieldHelper = 21934,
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
    case karathress, 21964, 21965, 21966: return Fight.karathress; // (and his three guards)
    case morogrim: return Fight.morogrim;
    case vashj: return Fight.vashj;
    default: return -1;
    }
}

@instance("instance_serpent_shrine")
struct Serpentshrine
{
    EncounterState[Fight.max + 1] fights;

    void on(ref InstanceContext copy, const ref Asked e)
    {
        const fight = fightOf(e.id);
        if (fight >= 0)
            copy.answer(fights[fight]);
    }

    private void set(ref InstanceContext copy, int fight, EncounterState state)
    {
        if (fight < 0 || fights[fight] == EncounterState.done || fights[fight] == state)
            return;
        fights[fight] = state;
        copy.checkpoint();
    }

    void on(ref InstanceContext copy, const ref CreatureEngaged e)
    {
        set(copy, fightOf(e.creature.entry), EncounterState.inProgress);
    }
    void on(ref InstanceContext copy, const ref CreatureEvaded e)
    {
        set(copy, fightOf(e.creature.entry), EncounterState.failed);
    }
    void on(ref InstanceContext copy, const ref CreatureDied e)
    {
        const entry = e.creature.entry;
        if (entry == hydross || entry == lurker || entry == leotheras || entry == karathress || entry == morogrim
            || entry == vashj)
            set(copy, fightOf(entry), EncounterState.done);
    }
}

private enum uint frost = 1 << 4, nature = 1 << 3;

@creature("boss_hydross_the_unstable")
struct Hydross
{
    enum Phase : ubyte { pure_, corrupted }
    Phases!Phase phase;
    static immutable Ability[] abilities = [
        { label: "berserk", spell: 27680, aim: Aim.self, first: span(600_000), every: span(600_000) },
        { label: "waterTomb", spell: 38235, aim: Aim.randomNotVictim, first: span(7000), every: span(7000),
          phases: inPhases(Phase.pure_) },
        { label: "mark1", spell: 38215, aim: Aim.self, first: span(15_000), every: span(1_200_000),
          phases: inPhases(Phase.pure_) },
        { label: "mark2", spell: 38216, aim: Aim.self, first: span(30_000), every: span(1_200_000),
          phases: inPhases(Phase.pure_) },
        { label: "mark3", spell: 38217, aim: Aim.self, first: span(45_000), every: span(1_200_000),
          phases: inPhases(Phase.pure_) },
        { label: "mark4", spell: 38218, aim: Aim.self, first: span(60_000), every: span(1_200_000),
          phases: inPhases(Phase.pure_) },
        { label: "mark5", spell: 38231, aim: Aim.self, first: span(75_000), every: span(1_200_000),
          phases: inPhases(Phase.pure_) },
        { label: "mark6", spell: 40584, aim: Aim.self, first: span(90_000), every: span(15_000),
          phases: inPhases(Phase.pure_) },
        { label: "vileSludge", spell: 38246, aim: Aim.randomPlayer, first: span(7000), every: span(15_000),
          phases: inPhases(Phase.corrupted) },
        { label: "corruption1", spell: 38219, aim: Aim.self, first: span(15_000), every: span(1_200_000),
          phases: inPhases(Phase.corrupted) },
        { label: "corruption2", spell: 38220, aim: Aim.self, first: span(30_000), every: span(1_200_000),
          phases: inPhases(Phase.corrupted) },
        { label: "corruption3", spell: 38221, aim: Aim.self, first: span(45_000), every: span(1_200_000),
          phases: inPhases(Phase.corrupted) },
        { label: "corruption4", spell: 38222, aim: Aim.self, first: span(60_000), every: span(1_200_000),
          phases: inPhases(Phase.corrupted) },
        { label: "corruption5", spell: 38230, aim: Aim.self, first: span(75_000), every: span(1_200_000),
          phases: inPhases(Phase.corrupted) },
        { label: "corruption6", spell: 40583, aim: Aim.self, first: span(90_000), every: span(15_000),
          phases: inPhases(Phase.corrupted) },
    ];
    Abilities!abilities casts;
    // own timers: his helpers' beams out of a fight; whether the Cleansing Field's aura is on him (its going and
    // coming are his changes).
    enum Step : ubyte { beams, field }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Reset e)
    {
        phase.go(this, me, Phase.pure_);
        becomePure(me);
        steps.clear();
        steps.after(Step.beams, 5.seconds);
    }
    void on(ref CreatureContext me, const ref Spawned e) { steps.after(Step.beams, 5.seconds); }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.sayText(20231); // "I cannot allow you to interfere!"
        steps.after(Step.field, 1.seconds);
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            me.sayText(phase.now == Phase.corrupted ? 20233 + me.random(2) : 20235 + me.random(2));
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        me.sayText(phase.now == Phase.corrupted ? 20239 : 20238); // "You... are the disease...", "I am... released."
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.beams:
            if (!me.inCombat)
                beams(me, on: true);
            break;
        case Step.field:
            if (!me.inCombat)
                return;
            // Cleansing Field: its helper's area aura on friends, 20 yards (its radius) about it
            const inField = me.creatureNearby(fieldHelper, 20) != EntityRef.init;
            if (phase.now == Phase.pure_ && !inField)
                corrupt(me);
            else if (phase.now == Phase.corrupted && inField)
                cleanse(me);
            steps.after(Step.field, 500.msecs);
            break;
        }
    }

    /// His helpers channel their Blue Beams at him, or stop.
    private void beams(ref CreatureContext me, bool on)
    {
        EntityRef[4] found;
        foreach (helper; found[0 .. me.creaturesNearby(beamHelper, 80, found[])])
            if (on)
                me.castAs(helper, 38015, me.self);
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
        if (me.castSelf(37961) != ActionResult.ok) // Corruption (his corrupted shape)
            return;
        me.sayText(19606); // "Aaghh, the poison..."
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
        me.sayText(19607); // "Better, much better."
        me.removeAura(me.self, 37961);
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
        me.castSelf(25035, triggered: true); // Elemental Spawn-in
        me.reactState(Reaction.passive);
        steps.after(Step.fight, 3.seconds);
    }
    void on(ref CreatureContext me, Step step)
    {
        me.reactState(Reaction.aggressive);
        me.zoneCombat();
    }
}
