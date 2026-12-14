/// Tempest Keep: The Eye (map 550): Al'ar, Void Reaver, High Astromancer Solarian.
///
/// Facts from CMaNGOS-tbc's `instance_the_eye` and `boss_void_reaver`, and 2.4.3's Spell.dbc (each spell below is
/// there) and broadcast_text (each line).
/// - The instance keeps each fight. Since 2.4.0 its doors stand open whoever has fallen.
/// - Al'ar (post-2.1): to his first platform as he is pulled, and every 30-35 seconds to the next, an Ember of Al'ar
///   left behind each time (after the first), or now and then above the hall's middle for Flame Quills and then to
///   the first platform or the last; Flame Buffet while none is in his reach. His first death is prevented: Ember
///   Blast, to the middle, and ten seconds on Rebirth, his second phase: Melt Armor, Charge at a player not his
///   victim, Flame Patches under players, Dive Bomb every 50-60 seconds (above the middle, a fire ball, onto a
///   player, two Embers where he falls), Berserk at ten minutes. Each Ember's death takes a fiftieth of his health.
/// - Void Reaver: Pounding every 14 seconds (one of two lines); an Arcane Orb every 3 seconds at a player beyond 18
///   yards of him (any player if none); Knock Away every 30 seconds; Berserk at ten minutes; his room's leash 105
///   yards from its middle. His immunities are the database's (`creature_immunity`).
module dmangos.content.theeye;

import dmangos.scripting;

enum : uint
{
    alar = 19514, solarian = 18805, voidReaver = 19516, kaelthas = 19622, emberOfAlar = 19551,
    spotlight = 18928, solariumAgent = 18925, solariumPriest = 18806,
}

enum Tag emberBurst = tag!"theeye.ember_burst";

enum Fight : ubyte { alar, solarian, voidReaver, kaelthas }

/// The fight of a creature of `entry`; -1 if none.
int fightOf(uint entry)
{
    switch (entry)
    {
    case alar: return Fight.alar;
    case solarian: return Fight.solarian;
    case voidReaver: return Fight.voidReaver;
    case kaelthas: return Fight.kaelthas;
    default: return -1;
    }
}

@instance("instance_the_eye")
struct TheEye
{
    EncounterState[Fight.max + 1] fights;
    @transient EntityRef alarRef;

    void on(ref InstanceContext copy, const ref CreatureLoaded e)
    {
        if (e.creature.entry == alar)
            alarRef = e.creature;
    }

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
        if (e.creature.entry == emberOfAlar)
            copy.signal(alarRef, emberBurst);
        set(copy, fightOf(e.creature.entry), EncounterState.done);
    }
}

@creature("boss_void_reaver")
struct VoidReaver
{
    static immutable Ability[] abilities = [
        { label: "berserk", spell: 26662, aim: Aim.self, first: span(600_000) },
        { label: "pounding", spell: 34162, aim: Aim.self, first: span(12_000), every: span(14_000) },
        { label: "knockAway", spell: 25778, aim: Aim.victim, first: span(30_000), every: span(30_000) },
    ];
    Abilities!abilities casts;
    // own timers: his Arcane Orb's aim (a player beyond 18 yards, else any); his room's leash.
    enum Step : ubyte { arcaneOrb, leash }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.sayText(20906); // "Alert! You are marked for extermination."
        steps.after(Step.arcaneOrb, 3.seconds);
        steps.after(Step.leash, 1.seconds);
    }

    void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            me.sayText(20908 + me.random(3));
    }

    void on(ref CreatureContext me, const ref Died e) { me.sayText(20907); } // "Systems... shutting... d-o-w-n..."

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell == 34162)
            me.sayText(me.random(2) ? 20911 : 20912);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.arcaneOrb:
            arcaneOrb(me);
            steps.after(Step.arcaneOrb, 3.seconds);
            break;
        case Step.leash:
            const at = me.location;
            if ((at.x - 432.59f) ^^ 2 + (at.y - 371.93f) ^^ 2 > 105.0f ^^ 2)
                me.evade();
            else
                steps.after(Step.leash, 1.seconds);
            break;
        }
    }

    private void arcaneOrb(ref CreatureContext me)
    {
        EntityRef[40] fighting, far;
        size_t n;
        foreach (who; fighting[0 .. me.threatList(fighting[])])
            if (who.isPlayer && me.distanceTo(who) > 18)
                far[n++] = who;
        const target = n ? far[me.random(cast(uint) n)] : me.selectTarget(Pick.random, PickFilter.player);
        if (target != EntityRef.init)
            me.castSpell(34172, target, triggered: true); // Arcane Orb
    }
}

// ---------------------------------------------------------------------------------------------------------------------
// Al'ar
// ---------------------------------------------------------------------------------------------------------------------

/// His four platforms, left to right from the entrance (post-2.1), and the hall's middle: above it for Flame Quills,
/// on the ground to rise again, above it to dive.
private immutable Location[4] alarPlatforms = [
    Location(335.5587f, 58.56138f, 18.30103f, 0), Location(387.8628f, 32.18992f, 20.23814f, 0),
    Location(388.777f, -32.10653f, 20.26319f, 0), Location(333.6099f, -60.69928f, 18.01521f, 0)];
private immutable Location alarQuills = Location(330.3943f, -2.02203f, 42.4762f, 0);
private immutable Location alarRebirth = Location(333.589f, -0.768249f, -2.38949f, 0);
private immutable Location alarDive = Location(329.9976f, -0.2719078f, 42.42101f, 0);

@creature("boss_alar")
struct Alar
{
    enum Phase : ubyte { one, quills, reborn, two, diving }
    Phases!Phase phase;
    static immutable Ability[] abilities = [
        { label: "berserk", spell: 26662, aim: Aim.self, first: span(600_000), every: span(600_000),
          phases: inPhases(Phase.two) },
        { label: "meltArmor", spell: 35410, aim: Aim.victim, first: span(10_000), every: span(60_000),
          phases: inPhases(Phase.two) },
        { label: "charge", spell: 35412, aim: Aim.randomNotVictim, first: span(25_000, 30_000),
          every: span(25_000, 30_000), phases: inPhases(Phase.two) },
    ];
    Abilities!abilities casts;
    // own timers: his platform moves each 30-35 seconds (or Flame Quills); Flame Buffet while none is in his reach;
    // his rebirth; his second phase's Flame Patches and Dive Bomb (2.4.3 Spell.dbc has not the spells CMaNGOS-tbc's
    // own table adds for his flight, his embers, his Flame Ring: here they are done directly).
    enum Step : ubyte { platform, buffet, rise, reborn, flamePatch, diveBomb, diveStrike, diveRebirth, diveDone }
    Schedule!Step steps;
    ubyte platform, unreached;
    bool firstPlatform = true;

    void on(ref CreatureContext me, const ref Reset e)
    {
        phase.go(this, me, Phase.one);
        steps.clear();
        platform = 0;
        firstPlatform = true;
        me.combatMovement(on: false);
        me.deathPrevention(on: true);
        me.melee(on: true);
        me.display(0);
        me.unitFlags(UnitFlag.uninteractible, set: false);
        me.flying(on: true);
        me.reactState(Reaction.aggressive);
    }

    void on(ref CreatureContext me, const ref Spawned e)
    {
        Reset nothing;
        on(me, nothing);
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.moveNow(alarPlatforms[0], 1);
        steps.after(Step.platform, 30.seconds);
        steps.after(Step.buffet, 500.msecs);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point == 2) // above the middle
            me.castSelf(34229); // Flame Quills
        else if (e.point == 0) // on the ground in the middle: he rises again in ten seconds
            steps.after(Step.rise, 10.seconds);
        else if (e.point == 3 && me.castSelf(35367) == ActionResult.ok) // Dive Bomb's fire ball
        {
            me.display(14501);
            me.unitFlags(UnitFlag.uninteractible, set: true);
            steps.after(Step.diveStrike, 5.seconds);
        }
    }

    /// Flame Quills over: to the first platform or the last.
    void on(ref CreatureContext me, const ref AuraRemoved e)
    {
        if (e.spell != 34229 || phase.now != Phase.quills)
            return;
        phase.go(this, me, Phase.one);
        platform = me.random(2) ? 0 : 3;
        toPlatform(me, ember: false);
        firstPlatform = true;
    }

    /// His first death prevented: Ember Blast, and to the middle to rise again.
    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (e.after > 0 || (phase.now != Phase.one && phase.now != Phase.quills))
            return;
        phase.go(this, me, Phase.reborn);
        steps.clear();
        me.interrupt();
        me.removeAura(me.self, 34229);
        me.unitFlags(UnitFlag.uninteractible, set: true);
        me.standState(StandState.dead);
        me.melee(on: false);
        me.reactState(Reaction.passive);
        me.castSelf(34098, triggered: true); // its debuffs gone
        me.castSelf(34341, triggered: true); // Ember Blast
        me.moveNow(alarRebirth, 0);
    }

    /// An Ember of Al'ar died: a fiftieth of his health with it (the Ember Blast's, CMaNGOS-tbc's 41910).
    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == emberBurst && me.healthPercent > 2)
            me.setHealthPercent(me.healthPercent - 2);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.platform:
            if (phase.now != Phase.one)
                break;
            if (!firstPlatform && me.random(2) == 0)
            {
                phase.go(this, me, Phase.quills);
                me.moveNow(alarQuills, 2);
            }
            else
                toPlatform(me, ember: true);
            break;
        case Step.buffet: // none in his reach for two looks: Flame Buffet
            int wait = 500;
            if (me.victim != EntityRef.init && me.inMeleeReach(me.victim))
                unreached = 0;
            else if (++unreached > 1 && me.castSelf(34121) == ActionResult.ok)
                wait = 2500;
            steps.after(Step.buffet, wait.msecs);
            break;
        case Step.rise:
            me.removeAura(me.self, 34341);
            me.unitFlags(UnitFlag.uninteractible, set: false);
            me.standState(StandState.stand);
            me.castSelf(34342); // Rebirth
            steps.after(Step.reborn, 4.seconds);
            break;
        case Step.reborn:
            me.resetThreat();
            me.deathPrevention(on: false);
            me.reactState(Reaction.aggressive);
            me.melee(on: true);
            me.flying(on: false);
            me.combatMovement(on: true);
            phase.go(this, me, Phase.two);
            steps.after(Step.flamePatch, (12_000 + me.random(5001)).msecs);
            steps.after(Step.diveBomb, 30.seconds);
            break;
        case Step.flamePatch: // Flame Ring: a Flame Patch under a player
            const target = me.selectTarget(Pick.random, PickFilter.player);
            Location at;
            if (target != EntityRef.init && me.locationOf(target, at))
            {
                const patch = me.summon(20602, at, 120_000);
                if (patch != EntityRef.init)
                    me.castAs(patch, 35380, patch, triggered: true);
            }
            steps.after(Step.flamePatch, (12_000 + me.random(5001)).msecs);
            break;
        case Step.diveBomb:
            if (phase.now != Phase.two)
                break;
            phase.go(this, me, Phase.diving);
            casts.reset!"charge"(25_000 + me.random(5001));
            me.combatMovement(on: false);
            me.melee(on: false);
            me.flying(on: true);
            me.deathPrevention(on: true);
            me.moveNow(alarDive, 3);
            steps.after(Step.diveBomb, (50_000 + me.random(10_001)).msecs);
            break;
        case Step.diveStrike: // at a player, and there at once
            const target = me.selectTarget(Pick.random, PickFilter.player);
            Location at;
            if (target != EntityRef.init && me.locationOf(target, at))
            {
                me.castSpell(35181, target); // Dive Bomb
                me.teleport(at);
            }
            me.removeAura(me.self, 35367);
            steps.after(Step.diveRebirth, 3.seconds);
            break;
        case Step.diveRebirth: // a phoenix again, and two Embers where he fell
            me.castSelf(35369); // Rebirth
            me.display(0);
            foreach (_; 0 .. 2)
                me.summon(emberOfAlar, me.location);
            steps.after(Step.diveDone, 2500.msecs);
            break;
        case Step.diveDone:
            me.unitFlags(UnitFlag.uninteractible, set: false);
            me.flying(on: false);
            me.combatMovement(on: true);
            me.melee(on: true);
            me.deathPrevention(on: false);
            phase.go(this, me, Phase.two);
            break;
        }
    }

    /// To the next platform (with an Ember of Al'ar left behind, after the first); thirty to thirty-five seconds
    /// there.
    private void toPlatform(ref CreatureContext me, bool ember)
    {
        if (ember)
            me.summon(emberOfAlar, me.location);
        firstPlatform = false;
        me.moveNow(alarPlatforms[platform], 1);
        platform = cast(ubyte)((platform + 1) % alarPlatforms.length);
        steps.after(Step.platform, (30_000 + me.random(5001)).msecs);
    }
}

/// Flame Quills (34229): each second, its 24 quills (34269-34289, 34314-34316, as CMaNGOS-tbc's aura code casts).
@spell("spell_alar_flame_quills") @spellIds(34229)
struct FlameQuills
{
    void on(ref SpellContext it, const ref AuraTicked e)
    {
        foreach (quill; 34_269 .. 34_290)
            it.castSpell(e.target, quill, e.target);
        foreach (quill; 34_314 .. 34_317)
            it.castSpell(e.target, quill, e.target);
    }
}

// ---------------------------------------------------------------------------------------------------------------------
// High Astromancer Solarian
// ---------------------------------------------------------------------------------------------------------------------

private immutable Location solarianCentre = Location(432.909f, -373.424f, 17.9608f, 1.06421f);
/// The Astromancer Split's summons of a spotlight: a small one of four, a large one of the first four, one of the last.
private immutable uint[4] smallSplits = [33352, 33353, 33354, 33355];
private immutable uint[8] largeSplits = [33189, 33281, 33282, 33347, 33348, 33349, 33350, 33351];

@creature("boss_high_astromancer_solarian")
struct Solarian
{
    enum Phase : ubyte { normal, split, voidPhase }
    Phases!Phase phase;
    static immutable Ability[] abilities = [
        { label: "wrath", spell: 42783, aim: Aim.randomPlayerNotVictim, first: span(25_000, 30_000),
          every: span(12_000, 18_000), phases: inPhases(Phase.normal) },
        { label: "blindingLight", spell: 33009, aim: Aim.self, first: span(30_000), every: span(30_000),
          phases: inPhases(Phase.normal) },
        { label: "fear", spell: 34322, aim: Aim.self, first: span(20_000), every: span(20_000),
          phases: inPhases(Phase.voidPhase) },
        { label: "voidBolt", spell: 39329, aim: Aim.victim, first: span(10_000), every: span(10_000),
          phases: inPhases(Phase.voidPhase) },
    ];
    Abilities!abilities casts;
    // own timers: her Arcane Missiles at a player without the Wrath on, every 3-3.5 seconds; the split's steps
    // (2.4.3 Spell.dbc has not the spells that summon her agents and priests: here they are summoned directly).
    enum Step : ubyte { missiles, split, vanish, agents, priests, voidRise }
    Schedule!Step steps;
    EntityRef[3] spotlights;
    ubyte spotlightCount;

    void on(ref CreatureContext me, const ref Reset e)
    {
        phase.go(this, me, Phase.normal);
        steps.clear();
        spotlightCount = 0;
        show(me, on: true);
        me.armor(0);
        me.combatMovement(on: true);
        me.melee(on: true);
        static immutable uint[3] adds = [spotlight, solariumAgent, solariumPriest];
        foreach (entry; adds)
        {
            EntityRef[16] found;
            foreach (add; found[0 .. me.creaturesNearby(entry, 100, found[])])
                if (entry != spotlight || me.distanceTo(add) > 2) // (not the room's own spotlight)
                    me.despawn(add);
        }
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.sayText(20849);
        steps.after(Step.missiles, 0.msecs);
        steps.after(Step.split, 50.seconds);
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            me.sayText(20851 + me.random(3));
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        me.sayText(20850);
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (phase.now == Phase.voidPhase || !e.crossed(20))
            return;
        phase.go(this, me, Phase.voidPhase);
        steps.clear();
        show(me, on: true);
        me.interrupt();
        me.castSelf(39117, triggered: true); // Solarian Transform
        me.sayText(20372);
        me.combatMovement(on: false);
        me.melee(on: false);
        me.armor(31_000);
        steps.after(Step.voidRise, 2.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.missiles: // at a player without the Wrath on
            int wait = 500;
            EntityRef[40] found;
            foreach (target; found[0 .. me.threatList(found[])])
                if (target.isPlayer && !me.hasAura(target, 42783)
                    && me.castSpell(33031, target) == ActionResult.ok)
                {
                    wait = 3000 + me.random(501);
                    break;
                }
            steps.after(Step.missiles, wait.msecs);
            break;
        case Step.split: // to the room's middle, gone a second on
            phase.go(this, me, Phase.split);
            me.combatMovement(on: false);
            me.melee(on: false);
            me.interrupt();
            me.teleport(solarianCentre);
            steps.after(Step.vanish, 1.seconds);
            break;
        case Step.vanish: // three spotlights; she is gone
            me.castSelf(smallSplits[me.random(4)], triggered: true);
            me.castSelf(largeSplits[me.random(4)], triggered: true);
            me.castSelf(largeSplits[4 + me.random(4)], triggered: true);
            show(me, on: false);
            me.sayText(me.random(2) ? 20854 : 20855);
            steps.after(Step.agents, 5.seconds);
            break;
        case Step.agents: // four Solarium Agents at each spotlight
            EntityRef[8] lights;
            spotlightCount = 0;
            foreach (light; lights[0 .. me.creaturesNearby(spotlight, 60, lights[])])
                if (me.distanceTo(light) > 2 && spotlightCount < spotlights.length) // (not the room's own)
                {
                    spotlights[spotlightCount++] = light;
                    me.castAs(light, 25824, light, triggered: true); // Spotlight
                }
            foreach (light; spotlights[0 .. spotlightCount])
                foreach (_; 0 .. 4)
                    summonAt(me, solariumAgent, light);
            steps.after(Step.priests, 16.seconds);
            break;
        case Step.priests: // a Solarium Priest at two of them, and she at the third
            ubyte her = cast(ubyte) me.random(spotlightCount ? spotlightCount : 1);
            foreach (i, light; spotlights[0 .. spotlightCount])
            {
                Location at;
                if (i == her)
                {
                    if (me.locationOf(light, at))
                        me.teleport(at);
                }
                else
                    summonAt(me, solariumPriest, light);
            }
            foreach (light; spotlights[0 .. spotlightCount])
                me.despawn(light);
            spotlightCount = 0;
            show(me, on: true);
            phase.go(this, me, Phase.normal);
            me.combatMovement(on: true);
            me.melee(on: true);
            casts.reset!"blindingLight"(30_000);
            casts.reset!"wrath"(20_000 + me.random(5001));
            steps.after(Step.missiles, 0.msecs);
            steps.after(Step.split, 70.seconds);
            break;
        case Step.voidRise:
            me.sayText(20373);
            me.combatMovement(on: true);
            me.melee(on: true);
            break;
        }
    }

    /// A summon at a spotlight, at a random player.
    private void summonAt(ref CreatureContext me, uint entry, EntityRef light)
    {
        Location at;
        if (!me.locationOf(light, at))
            return;
        const target = me.selectTarget(Pick.random, PickFilter.player);
        const add = me.summon(entry, at, 0, target);
        if (add && target)
            me.addThreat(add, target, 100_000);
    }

    /// Her split: no more seen (the spotlights' unseen model), nor to be reached.
    private void show(ref CreatureContext me, bool on)
    {
        me.display(on ? 0 : 11686);
        me.unitFlags(UnitFlag.uninteractible, set: !on);
    }
}

@creature("mob_solarium_priest")
struct SolariumPriest
{
    static immutable Ability[] abilities = [
        { label: "torrent", spell: 33390, aim: Aim.self, first: span(15_000), every: span(13_000) },
        { label: "smite", spell: 25054, aim: Aim.randomPlayer, first: span(1), every: span(4000) },
    ];
    Abilities!abilities casts;
    // own timers: Great Heal on the most hurt of hers within 50 yards, missing at least half (no ability's aim is a
    // friend).
    enum Step : ubyte { heal }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        steps.after(Step.heal, 9.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        EntityRef hurt;
        uint lowest = 50;
        static immutable uint[3] theirs = [solarian, solariumAgent, solariumPriest];
        foreach (entry; theirs)
        {
            EntityRef[24] found;
            foreach (who; found[0 .. me.creaturesNearby(entry, 50, found[])])
            {
                const percent = me.healthPercentOf(who);
                if (percent > 0 && percent < lowest)
                {
                    lowest = percent;
                    hurt = who;
                }
            }
        }
        if (hurt && me.castSpell(33387, hurt) == ActionResult.ok)
            steps.after(Step.heal, 9.seconds);
        else
            steps.after(Step.heal, 1.seconds);
    }
}

/// Wrath of the Astromancer (42783): run out, its blast (42787) about whoever bore it.
@spell("spell_wrath_of_the_astromancer") @spellIds(42783)
struct WrathOfTheAstromancer
{
    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (e.expired)
            it.castSpell(e.target, 42787, e.target);
    }
}
