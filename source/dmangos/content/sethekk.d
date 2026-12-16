/// Build 8606, the imported Sethekk Halls and the February 2007 Ten Ton Hammer guide.
module dmangos.content.sethekk;
import core.time : Duration;
import dmangos.scripting;
import dmangos.scripting.encounter : where, retry;
import dmangos.scripting.phases : noMoves;

private enum
    : uint { syth = 18_472, ikiss = 18_473, anzu = 23_035, brood = 23_132, claw = 185_554, door = 183_398,
    coffer = 187_372 }
private enum bosses = [syth, ikiss, anzu];
private enum spirits = [23_134u, 23_135u, 23_136u];
private bool elemental(uint id) { return id >= 19_203 && id <= 19_206; }

@instance("instance_sethekk_halls")
struct Sethekk
{
    EncounterState[3] fights;
    @transient EntityRef kingDoor, kingCoffer, ravensClaw, raven, summoningSyth;
    @transient EntityRef[] elementals, ritualActors;
    void on(ref InstanceContext c, const ref Asked e)
    {
        foreach (i, b; bosses) if (b == e.id) c.answer(fights[i]);
    }
    void on(ref InstanceContext c, const ref ObjectLoaded e)
    {
        if (e.object.entry == door) kingDoor = e.object;
        else if (e.object.entry == coffer) kingCoffer = e.object;
        else if (e.object.entry == claw) ravensClaw = e.object;
        else return;
        applyObjects(c);
    }
    private void applyObjects(ref InstanceContext c)
    {
        const open = fights[1] == EncounterState.done;
        if (kingDoor) c.door(kingDoor, open);
        if (kingCoffer) c.objectFlags(kingCoffer, open ? 0 : ObjectFlag.noInteract, open ? ObjectFlag.noInteract : 0);
    }
    void on(ref InstanceContext c, const ref EventHappened e)
    {
        if (e.event != 14_797 || !c.heroic || !ravensClaw || !e.source.isPlayer || raven
            || fights[2] == EncounterState.done) return;
        Location at;
        if (!c.locationOf(ravensClaw, at)) return;
        raven = c.summon(anzu, at);
        c.consume();
    }
    void on(ref InstanceContext c, const ref CreatureLoaded e)
    {
        if (e.creature.entry == syth) summoningSyth = e.creature;
        if (!e.summoned) return;
        const id = e.creature.entry;
        if (elemental(id))
        {
            elementals ~= e.creature;
            if (summoningSyth)
                if (auto target = c.victimOf(summoningSyth)) c.attack(e.creature, target);
        }
        if (id == brood || (id >= spirits[0] && id <= spirits[2])) ritualActors ~= e.creature;
    }
    private void state(ref InstanceContext c, uint id, EncounterState value)
    {
        foreach (i, b; bosses)
        {
            if (id != b || fights[i] == EncounterState.done) continue;
            fights[i] = value;
            if (value != EncounterState.inProgress)
            {
                if (b == syth) { foreach (a; elementals) c.despawn(a); elementals = null; }
                if (b == anzu)
                {
                    foreach (a; ritualActors) c.despawn(a);
                    ritualActors = null;
                    if (value == EncounterState.failed && raven) c.despawn(raven);
                    raven = EntityRef.init;
                }
            }
            applyObjects(c);
            c.checkpoint();
        }
    }
    void on(ref InstanceContext c, const ref CreatureEngaged e)
    {
        state(c, e.creature.entry, EncounterState.inProgress);
    }
    void on(ref InstanceContext c, const ref CreatureDied e) { state(c, e.creature.entry, EncounterState.done); }
    void on(ref InstanceContext c, const ref CreatureEvaded e) { state(c, e.creature.entry, EncounterState.failed); }
    void on(ref InstanceContext c, const ref Restored e)
    {
        foreach (i, b; bosses) if (fights[i] == EncounterState.inProgress)
            state(c, b, c.entryKilled(b) ? EncounterState.done : EncounterState.failed);
        applyObjects(c);
    }
}

@tunables("boss_darkweaver_syth")
struct SythNumbers
{
    @source("Ten Ton Hammer, February 2007: a wave for every quarter of health lost") uint waveHealthStep = 25;
}
@creature("boss_darkweaver_syth")
struct Syth
{
    uint waves;
    void on(ref CreatureContext me, const ref EnteredCombat e) { me.sayText(17_734 + me.random(3)); }
    void on(ref CreatureContext me, const ref Damaged e)
    {
        const spacing = tuned!SythNumbers.waveHealthStep;
        if (!spacing || spacing >= 100 || !e.after) return;
        while (waves < 3 && (waves + 1) * spacing <= 100 - e.after)
        {
            ++waves;
            me.sayText(17_733);
            foreach (spell; [33_537u, 33_538u, 33_539u, 33_540u]) me.castSelf(spell, triggered: true);
        }
    }
    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer) me.sayText(17_737 + me.random(2));
    }
    void on(ref CreatureContext me, const ref Died e) { me.sayText(17_739); }
    void on(ref CreatureContext me, const ref Evaded e) { waves = 0; }
}

@tunables("boss_talon_king_ikiss")
struct IkissNumbers
{
    @source("ScriptDev2 estimates for the three blink thresholds") uint firstBlink = 80;
    @source("ScriptDev2 estimate") uint secondBlink = 50;
    @source("ScriptDev2 estimate") uint thirdBlink = 25;
    @source("ScriptDev2 estimate for the mana shield") uint shieldHealth = 15;
    @source("ScriptDev2 timing estimate before casting the explosion") Duration explosionDelay = 2500.msecs;
}

@creature("boss_talon_king_ikiss")
struct Ikiss
{
    enum Phase : ubyte { ground, blink }
    // own timers: Blink chains a teleport, an explosion, and its follow-up while ground abilities pause.
    enum Step : ubyte { blink, explosion, resume, followUp }
    static immutable Area[] areas = [around("greeting", 45, once: true)];
    static immutable Ability[] abilities = [
        { label: "volley", spell: 35_059, heroicSpell: 40_424, aim: Aim.self,
          first: span(10_000), every: span(10_000), phases: inPhases(Phase.ground) },
        { label: "polymorph", spell: 38_245, heroicSpell: 43_309, aim: Aim.randomNotVictim,
          first: span(12_000), every: span(12_000), phases: inPhases(Phase.ground) },
        { label: "slow", spell: 35_032, aim: Aim.self, first: span(17_000), every: span(17_000),
          when: heroicOnly(), phases: inPhases(Phase.ground) },
        { label: "shield", spell: 38_151, aim: Aim.self, when: check("needsShield"),
          phases: inPhases(Phase.ground) },
    ];
    Watched!areas watched;
    Phases!Phase phase;
    Abilities!abilities casts;
    Schedule!Step steps;
    uint crossed, completed;
    bool shielded;
    EntityRef destination;

    void on(ref CreatureContext me, Arrived!"greeting" e) { me.sayText(17_769); }
    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.sayText([17_765u, 17_767u, 17_768u][me.random(3)]);
    }

    bool needsShield(ref CreatureContext me)
    {
        const health = me.healthPercent;
        return !shielded && health && health <= tuned!IkissNumbers.shieldHealth;
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (!e.after) return;
        auto n = tuned!IkissNumbers;
        auto at = [n.firstBlink, n.secondBlink, n.thirdBlink];
        while (crossed < at.length && e.after <= at[crossed]) ++crossed;
        if (crossed > completed && phase == Phase.ground && !steps.pending(Step.blink))
            steps.after(Step.blink, 100.msecs);
    }

    void on(ref CreatureContext me, Entered!(Phase.blink) e)
    {
        me.interrupt();
        me.castSelf(38_194, triggered: true);
        me.teleport(where(me, destination));
        me.sayText(19_738);
        me.combatMovement(on: false);
        ++completed;
        steps.after(Step.explosion, tuned!IkissNumbers.explosionDelay);
    }

    void on(ref CreatureContext me, Left!(Phase.blink) e) { me.combatMovement(on: true); }

    void on(ref CreatureContext me, Step step)
    {
        if (!me.inCombat) return;
        final switch (step)
        {
        case Step.blink:
            destination = me.selectTarget(Pick.random, PickFilter.player);
            if (!destination) { steps.after(step, retry); return; }
            phase.go(this, me, Phase.blink);
            return;
        case Step.explosion:
            me.castSelf(9438, triggered: true);
            if (me.castSelf(me.heroic ? 40_425 : 38_197) != ActionResult.ok) { steps.after(step, retry); return; }
            steps.after(Step.resume, retry);
            return;
        case Step.resume:
            if (me.casting) { steps.after(step, retry); return; }
            finishBlink(me);
            return;
        case Step.followUp:
            if (phase == Phase.ground && me.castSelf(me.heroic ? 40_424 : 35_059) != ActionResult.ok)
                steps.after(step, retry);
            return;
        }
    }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell == 38_151) shielded = true;
        if (e.spell == 38_197 || e.spell == 40_425) finishBlink(me);
    }

    private void finishBlink(ref CreatureContext me)
    {
        if (phase != Phase.blink) return;
        steps.cancel(Step.resume); // (left pending, it would end the next blink)
        phase.go(this, me, Phase.ground);
        steps.after(Step.followUp, 100.msecs);
        if (crossed > completed) steps.after(Step.blink, 100.msecs);
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer) me.sayText(17_763 + me.random(2));
    }
    void on(ref CreatureContext me, const ref Died e) { steps.clear(); me.sayText(17_762); }
    void on(ref CreatureContext me, const ref Evaded e)
    {
        steps.clear();
        crossed = completed = 0;
        shielded = false;
        phase.go(this, me, Phase.ground);
    }
}

immutable SpellRule[] spellRules = [SpellRule(38_197, areaSeenFromCenter: true),
    SpellRule(40_425, areaSeenFromCenter: true),
    SpellRule(40_305, burnsOwnPowerPerDamage: true)]; // Spell Bomb tooltip: twice the damage in mana.

@tunables("boss_anzu")
struct AnzuNumbers
{
    @source("Giddy Gamer January 2008 places the brood phases at 66 and 33 percent; ScriptDev2 uses 70 and 30")
    uint firstBrood = 66;
    @source("Giddy Gamer January 2008: second brood at 33 percent") uint secondBrood = 33;
    @source("ScriptDev2 cross-check: six brood per wave") uint broodCount = 6;
    @source("estimate for the brood's landing distance from the ritual") float landingRadius = 15;
}

@creature("boss_anzu")
struct RavenGod
{
    enum Phase : ubyte { materializing, fighting, banished }
    static immutable Move!Phase[] moves = [
        { from: Phase.fighting, to: Phase.banished, when: check("broodDue") },
        { from: Phase.banished, to: Phase.fighting, when: check("banishEnded") },
    ];
    // ScriptDev2 timing estimates for the ritual's second line and materialization.
    static immutable Beat[] introduction = [
        { text: 20_797, spell: 37_816 },
        { at: 5000, text: 20_799 },
        { at: 10_000, call: "materialize" },
    ];
    Phases!(Phase, moves, false) phase;
    Sequence!introduction intro;
    uint crossed, waves;
    EntityRef[] currentBrood;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        intro.start();
        // Three alcoves in the ritual chamber. Positions rounded from the ScriptDev2 placement.
        static immutable perches = [Location(-96.5, 304.2, 26.5, 5.2), Location(-72.3, 290.9, 26.5, 3.3),
            Location(-99.6, 276.7, 26.8, 0.75)];
        foreach (i, spirit; spirits) me.summon(spirit, perches[i]);
    }

    void materialize(ref CreatureContext me)
    {
        me.unitFlags(UnitFlag.immuneToPlayer | UnitFlag.immuneToNpc, set: false);
        me.removeAura(me.self, 37_816);
        phase.go(this, me, Phase.fighting);
    }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell == 40_303 && e.target.isPlayer) me.sayText(21_015 + me.random(3), e.target);
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        auto n = tuned!AnzuNumbers;
        if (!e.after) return;
        if (e.after <= n.firstBrood && !crossed) crossed = 1;
        if (e.after <= n.secondBrood) crossed = 2;
    }

    bool broodDue(ref CreatureContext me) { return crossed > waves; }
    bool banishEnded(ref CreatureContext me) { return !me.hasAura(me.self, 42_354); }

    void on(ref CreatureContext me, Entered!(Phase.banished) e)
    {
        import std.math : cos, sin, PI;

        if (me.castSelf(42_354, triggered: true) != ActionResult.ok) return;
        me.sayText(20_991);
        ++waves;
        currentBrood = null;
        auto n = tuned!AnzuNumbers;
        foreach (i; 0 .. n.broodCount)
        {
            auto at = me.location;
            const angle = 2 * PI * i / n.broodCount;
            at.x += cast(float) cos(angle) * n.landingRadius;
            at.y += cast(float) sin(angle) * n.landingRadius;
            auto bird = me.summon(brood, at, 0, me.selectTarget(Pick.random, PickFilter.player));
            if (bird) currentBrood ~= bird;
        }
        if (!currentBrood.length) me.removeAura(me.self, 42_354);
    }

    void on(ref CreatureContext me, const ref SummonedDied e)
    {
        foreach (i, bird; currentBrood)
            if (bird == e.summoned)
            {
                currentBrood[i] = currentBrood[$-1];
                --currentBrood.length;
                if (!currentBrood.length) me.removeAura(me.self, 42_354);
                break;
            }
    }
}

@creature("npc_anzu_bird_spirit")
struct BirdSpirit
{
    enum Phase : ubyte { stone, awake }
    // own timers: The spirit needs to check for druid HoTs and refresh its blessing outside combat.
    enum Step : ubyte { checkHeal }
    Phases!(Phase, noMoves!Phase, false) phase;
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        petrify(me);
        steps.after(Step.checkHeal, retry);
    }

    private void petrify(ref CreatureContext me)
    {
        me.castSelf(40_308, triggered: true);
        me.sayText(20_980);
    }

    void on(ref CreatureContext me, Entered!(Phase.stone) e) { petrify(me); }
    void on(ref CreatureContext me, Left!(Phase.stone) e) { me.removeAura(me.self, 40_308); }

    void on(ref CreatureContext me, Step step)
    {
        enum periodicHeal = 8, druidFamily = 7; // Effect aura type and spell family in build 8606.
        const healed = me.hasAuraType(me.self, periodicHeal, druidFamily);
        phase.go(this, me, healed ? Phase.awake : Phase.stone);
        const blessing = [40_237u, 40_241u, 40_240u][me.self.entry - spirits[0]];
        if (healed)
            me.castSelf(blessing, triggered: true);
        steps.after(step, healed ? 6.seconds : retry);
    }
}

/// Summon the Raven God (`event_spell_summon_raven_god`, the Raven Stone's event): the dungeon's script brings Anzu
/// (`EventHappened`); the event's own script lets it through to it (CMaNGOS-tbc's `sethekk_halls`).
@scriptedEvent("event_spell_summon_raven_god")
struct SummonRavenGod
{
    void on(ref EventContext c, const ref EventStarted e) {}
}
