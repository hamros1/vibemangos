/// Tempest Keep: The Eye (map 550): Al'ar, Void Reaver, High Astromancer Solarian, Kael'thas Sunstrider.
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
/// - High Astromancer Solarian: Arcane Missiles at a player without Wrath of the Astromancer; the Wrath at a player
///   not her victim, its blast about the bearer as it runs out; Blinding Light every 30 seconds. At 50 seconds and
///   every 70 her split: to the room's middle, gone, three spotlights, four Solarium Agents at each five seconds on,
///   sixteen on two Solarium Priests and she at the third. Under 20% her void form (31000 armor): Psychic Scream,
///   Void Bolt. (2.4.3 has not the spells that summon her agents and priests: summoned directly.)
/// - Kael'thas Sunstrider (post-2.1): pulled, his words, and his four advisors in turn (Thaladred, Sanguinar,
///   Capernian, Telonicus), each after its line, the next once the last lies as dead (their first deaths are
///   prevented); his seven weapons for two minutes; his Resurrection raises the four for good; three minutes on, or
///   three seconds after the last of them dies, he fights: Fireball, Shock Barrier and three Pyroblasts at his victim,
///   Mind Control on up to three, Phoenix, Arcane Disruption, Flame Strike under a player. Under half: to the middle,
///   his power gathers (three glows), up into the air, the explosion (his statues and the window), full power, down
///   again; then Gravity Lapse every minute (each player thrown up, floating, 35 seconds of Nether Vapor and Nether
///   Beam), with Fireball, Phoenix, Arcane Disruption and Flame Strike. Lines and timers as CMaNGOS-tbc's script and
///   spell lists. The Nether Vapor's lightning each half second (its Nether Vapor Lightning's tick: Astral Storm);
///   differently, at the vapor itself, not at a spot within ten yards of it (a spell script casts at units here).
module dmangos.content.theeye;

import dmangos.scripting;

enum : uint
{
    alar = 19_514, solarian = 18_805, voidReaver = 19_516, kaelthas = 19_622, emberOfAlar = 19_551,
    spotlight = 18_928, solariumAgent = 18_925, solariumPriest = 18_806,
    thaladred = 20_064, sanguinar = 20_060, capernian = 20_062, telonicus = 20_063,
}

enum Tag emberBurst = tag!"theeye.ember_burst";
enum Tag advisorWake = tag!"theeye.advisor_wake";     /// Kael'thas sends an advisor in
enum Tag advisorDown = tag!"theeye.advisor_down";     /// an advisor's first death, prevented (its entry)
enum Tag advisorDied = tag!"theeye.advisor_died";     /// an advisor died for good (its entry)
private enum Tag surrenderWeapons = tag!"theeye.surrender_weapons"; /// whose enchanted weapons go (its guid)
enum Tag advisorEvaded = tag!"theeye.advisor_evaded"; /// an advisor gave up the fight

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
    @transient EntityRef alarRef, kaelRef;

    void on(ref InstanceContext copy, const ref CreatureLoaded e)
    {
        if (e.creature.entry == alar)
            alarRef = e.creature;
        else if (e.creature.entry == kaelthas)
            kaelRef = e.creature;
    }

    /// His advisors' news, for Kael'thas.
    void on(ref InstanceContext copy, const ref Signal e)
    {
        if (e.id == advisorDown || e.id == advisorDied || e.id == advisorEvaded)
            copy.signal(kaelRef, e.id, e.value);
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
        if (e.creature.entry == kaelthas)
        {
            foreach (entry; Kaelthas.advisors) // his advisors back for the next try
                copy.respawnKilled(entry);
            EntityRef[40] raid;
            foreach (player; raid[0 .. copy.players(raid[])]) // and the weapons they brought out of the raid's bags
                copy.signal(kaelRef, surrenderWeapons, cast(int) player.guid);
        }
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
        { label: "berserk", spell: 26_662, aim: Aim.self, first: span(600_000) },
        { label: "pounding", spell: 34_162, aim: Aim.self, first: span(12_000), every: span(14_000) },
        { label: "knockAway", spell: 25_778, aim: Aim.victim, first: span(30_000), every: span(30_000) },
    ];
    Abilities!abilities casts;
    // own timers: his Arcane Orb's aim (a player beyond 18 yards, else any); his room's leash.
    enum Step : ubyte { arcaneOrb, leash }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.sayText(20_906); // "Alert! You are marked for extermination."
        steps.after(Step.arcaneOrb, 3.seconds);
        steps.after(Step.leash, 1.seconds);
    }

    void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            me.sayText(20_908 + me.random(3));
    }

    void on(ref CreatureContext me, const ref Died e) { me.sayText(20_907); } // "Systems... shutting... d-o-w-n..."

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell == 34_162)
            me.sayText(me.random(2) ? 20_911 : 20_912);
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
        if (target)
            me.castSpell(34_172, target, triggered: true); // Arcane Orb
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
        { label: "berserk", spell: 26_662, aim: Aim.self, first: span(600_000), every: span(600_000),
          phases: inPhases(Phase.two) },
        { label: "meltArmor", spell: 35_410, aim: Aim.victim, first: span(10_000), every: span(60_000),
          phases: inPhases(Phase.two) },
        { label: "charge", spell: 35_412, aim: Aim.randomNotVictim, first: span(25_000, 30_000),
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
        me.standState(StandState.stand); // (given up as he lay dead)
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
        platform = 1; // (the next)
        steps.after(Step.platform, 30.seconds);
        steps.after(Step.buffet, 500.msecs);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point == 2) // above the middle
            me.castSelf(34_229); // Flame Quills
        else if (e.point == 0) // on the ground in the middle: he rises again in ten seconds
            steps.after(Step.rise, 10.seconds);
        else if (e.point == 3 && me.castSelf(35_367) == ActionResult.ok) // Dive Bomb's fire ball
        {
            me.display(14_501);
            me.unitFlags(UnitFlag.uninteractible, set: true);
            steps.after(Step.diveStrike, 5.seconds);
        }
    }

    /// Flame Quills over: to the first platform or the last.
    void on(ref CreatureContext me, const ref AuraRemoved e)
    {
        if (e.spell != 34_229 || phase.now != Phase.quills)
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
        me.removeAura(me.self, 34_229);
        me.unitFlags(UnitFlag.uninteractible, set: true);
        me.standState(StandState.dead);
        me.melee(on: false);
        me.reactState(Reaction.passive);
        me.castSelf(34_098, triggered: true); // its debuffs gone
        me.castSelf(34_341, triggered: true); // Ember Blast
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
            if (me.victim && me.inMeleeReach(me.victim))
                unreached = 0;
            else if (++unreached > 1 && me.castSelf(34_121) == ActionResult.ok)
                wait = 2500;
            steps.after(Step.buffet, wait.msecs);
            break;
        case Step.rise:
            me.removeAura(me.self, 34_341);
            me.unitFlags(UnitFlag.uninteractible, set: false);
            me.standState(StandState.stand);
            me.castSelf(34_342); // Rebirth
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
            if (target && me.locationOf(target, at))
            {
                const patch = me.summon(20_602, at, 120_000);
                if (patch)
                    me.castAs(patch, 35_380, patch, triggered: true);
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
            if (target && me.locationOf(target, at))
            {
                me.castSpell(35_181, target); // Dive Bomb
                me.teleport(at);
            }
            me.removeAura(me.self, 35_367);
            steps.after(Step.diveRebirth, 3.seconds);
            break;
        case Step.diveRebirth: // a phoenix again, and two Embers where he fell
            me.castSelf(35_369); // Rebirth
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
@spell("spell_alar_flame_quills") @spellIds(34_229)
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
private immutable uint[4] smallSplits = [33_352, 33_353, 33_354, 33_355];
private immutable uint[8] largeSplits = [33_189, 33_281, 33_282, 33_347, 33_348, 33_349, 33_350, 33_351];

@creature("boss_high_astromancer_solarian")
struct Solarian
{
    enum Phase : ubyte { normal, split, voidPhase }
    Phases!Phase phase;
    static immutable Ability[] abilities = [
        { label: "wrath", spell: 42_783, aim: Aim.randomPlayerNotVictim, first: span(25_000, 30_000),
          every: span(12_000, 18_000), phases: inPhases(Phase.normal) },
        { label: "blindingLight", spell: 33_009, aim: Aim.self, first: span(30_000), every: span(30_000),
          phases: inPhases(Phase.normal) },
        { label: "fear", spell: 34_322, aim: Aim.self, first: span(20_000), every: span(20_000),
          phases: inPhases(Phase.voidPhase) },
        { label: "voidBolt", spell: 39_329, aim: Aim.victim, first: span(10_000), every: span(10_000),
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
        me.sayText(20_849);
        steps.after(Step.missiles, 0.msecs);
        steps.after(Step.split, 50.seconds);
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            me.sayText(20_851 + me.random(3));
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        me.sayText(20_850);
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (phase.now == Phase.voidPhase || !e.crossed(20))
            return;
        phase.go(this, me, Phase.voidPhase);
        steps.clear();
        show(me, on: true);
        me.interrupt();
        me.castSelf(39_117, triggered: true); // Solarian Transform
        me.sayText(20_372);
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
                if (target.isPlayer && !me.hasAura(target, 42_783)
                    && me.castSpell(33_031, target) == ActionResult.ok)
                {
                    wait = 3000 + me.random(501);
                    break;
                }
            steps.after(Step.missiles, wait.msecs);
            break;
        case Step.split: // to the room's middle, gone a second on
            phase.go(this, me, Phase.split);
            steps.cancel(Step.missiles);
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
            me.sayText(me.random(2) ? 20_854 : 20_855);
            steps.after(Step.agents, 5.seconds);
            break;
        case Step.agents: // four Solarium Agents at each spotlight
            EntityRef[8] lights;
            spotlightCount = 0;
            foreach (light; lights[0 .. me.creaturesNearby(spotlight, 60, lights[])])
                if (me.distanceTo(light) > 2 && spotlightCount < spotlights.length) // (not the room's own)
                {
                    spotlights[spotlightCount++] = light;
                    me.castAs(light, 25_824, light, triggered: true); // Spotlight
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
            me.sayText(20_373);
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
        me.display(on ? 0 : 11_686);
        me.unitFlags(UnitFlag.uninteractible, set: !on);
    }
}

@creature("mob_solarium_priest")
struct SolariumPriest
{
    static immutable Ability[] abilities = [
        { label: "torrent", spell: 33_390, aim: Aim.self, first: span(15_000), every: span(13_000) },
        { label: "smite", spell: 25_054, aim: Aim.randomPlayer, first: span(1), every: span(4000) },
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
        if (hurt && me.castSpell(33_387, hurt) == ActionResult.ok)
            steps.after(Step.heal, 9.seconds);
        else
            steps.after(Step.heal, 1.seconds);
    }
}

/// Wrath of the Astromancer (42783): run out, its blast (42787) about whoever bore it.
@spell("spell_wrath_of_the_astromancer") @spellIds(42_783)
struct WrathOfTheAstromancer
{
    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (e.expired)
            it.castSpell(e.target, 42_787, e.target);
    }
}

// ---------------------------------------------------------------------------------------------------------------------
// Kael'thas Sunstrider and his advisors
// ---------------------------------------------------------------------------------------------------------------------

private immutable Location kaelCentre = Location(796.641f, -0.588817f, 48.72847f, 0);
private immutable Location kaelFlight = Location(795.007f, -0.471827f, 75.0f, 0);
private immutable Location kaelLand = Location(792.419f, -0.504778f, 50.0505f, 0);
/// The seven weapons he summons (Netherstrand Longbow ... Staff of Disintegration).
private immutable uint[7] kaelWeapons = [21_268, 21_269, 21_270, 21_271, 21_272, 21_273, 21_274];

/// What his advisors share: held from the players until he sends each in; their first death prevented (Permanent
/// Feign Death, then lying there) until his Resurrection raises them two seconds on, for good.
mixin template KaelAdvisor()
{
    enum Phase : ubyte { fighting, down }
    Phases!Phase phase;
    // own timers: back up two seconds after his Resurrection.
    enum Step : ubyte { rise }
    Schedule!Step steps;
    bool raised;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        Reset nothing;
        on(me, nothing);
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        phase.go(this, me, Phase.fighting);
        steps.clear();
        raised = false;
        me.standState(StandState.stand);
        me.unitFlags(UnitFlag.immuneToPlayer, set: true);
        me.unitFlags(UnitFlag.uninteractible, set: false);
        me.combatMovement(on: true);
        me.melee(on: true);
        me.deathPrevention(on: true);
        static if (__traits(hasMember, typeof(this), "prepare"))
            prepare(me);
    }

    void on(ref CreatureContext me, const ref EnteredCombat e) { me.sayText(aggroLine); }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        static if (__traits(hasMember, typeof(this), "castFinished"))
            castFinished(me, e.spell);
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        me.sayText(deathLine);
        me.signalDungeon(advisorDied, me.self.entry);
    }

    void on(ref CreatureContext me, const ref Evaded e) { me.signalDungeon(advisorEvaded, me.self.entry); }

    /// Sent in: at the players.
    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id != advisorWake)
            return;
        me.unitFlags(UnitFlag.immuneToPlayer, set: false);
        me.zoneCombat();
        const nearest = me.selectTarget(Pick.nearest, PickFilter.player);
        if (nearest)
            me.attack(nearest);
    }

    /// The first death prevented: lying as dead, and he is told.
    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (e.after > 0 || raised || phase.now == Phase.down)
            return;
        phase.go(this, me, Phase.down);
        me.interrupt();
        me.unitFlags(UnitFlag.uninteractible, set: true);
        me.melee(on: false);
        me.combatMovement(on: false);
        me.castSelf(29_266, triggered: true); // Permanent Feign Death
        me.signalDungeon(advisorDown, me.self.entry);
    }

    void on(ref CreatureContext me, const ref SpellHit e)
    {
        if (e.spell != 36_450 || e.caster.entry != kaelthas) // Resurrection
            return;
        me.removeAura(me.self, 29_266);
        me.standState(StandState.stand);
        steps.after(Step.rise, 2.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        raised = true;
        me.unitFlags(UnitFlag.uninteractible, set: false);
        me.unitFlags(UnitFlag.immuneToPlayer, set: false);
        me.melee(on: true);
        me.combatMovement(on: true);
        me.reactState(Reaction.aggressive);
        me.resetThreat();
        me.deathPrevention(on: false);
        phase.go(this, me, Phase.fighting);
        me.zoneCombat();
    }
}

@creature("boss_thaladred_the_darkener")
struct Thaladred
{
    mixin KaelAdvisor;
    enum int aggroLine = 20_905, deathLine = 20_904;
    static immutable Ability[] abilities = [
        { label: "gaze", spell: 40_373, aim: Aim.self, first: span(1), every: span(8000, 18_000), triggered: true,
          phases: inPhases(Phase.fighting) },
        { label: "rend", spell: 36_965, aim: Aim.victim, first: span(4000, 8000), every: span(7000, 12_000),
          phases: inPhases(Phase.fighting) },
        { label: "silence", spell: 30_225, aim: Aim.self, first: span(5000), every: span(7000, 13_000),
          phases: inPhases(Phase.fighting) },
        { label: "psychicBlow", spell: 36_966, aim: Aim.victim, first: span(25_000), every: span(20_000, 25_000),
          phases: inPhases(Phase.fighting) },
    ];
    Abilities!abilities casts;

    /// His gaze (Trigger Creature Special): on a player, all else forgotten.
    void castFinished(ref CreatureContext me, uint spell)
    {
        if (spell != 40_373)
            return;
        const target = me.selectTarget(Pick.random, PickFilter.player);
        if (!target)
            return;
        me.resetThreat();
        me.addThreat(target, 1_000_000);
        me.sayText(11_074, target);
    }
}

@creature("boss_lord_sanguinar")
struct Sanguinar
{
    mixin KaelAdvisor;
    enum int aggroLine = 20_859, deathLine = 20_858;
    static immutable Ability[] abilities = [
        { label: "roar", spell: 44_863, aim: Aim.self, first: span(10_000), every: span(30_000),
          phases: inPhases(Phase.fighting) },
    ];
    Abilities!abilities casts;

    void prepare(ref CreatureContext me)
    {
        if (!me.hasAura(me.self, 8876))
            me.castSelf(8876, triggered: true); // Thrash
    }
}

@creature("boss_grand_astromancer_capernian")
struct Capernian
{
    mixin KaelAdvisor;
    enum int aggroLine = 20_847, deathLine = 20_848;
    static immutable Ability[] abilities = [
        { label: "conflagration", spell: 37_018, aim: Aim.randomPlayer, first: span(20_000),
            every: span(16_000, 18_000),
          phases: inPhases(Phase.fighting) },
        { label: "arcaneBurst", spell: 36_970, aim: Aim.self, first: span(5000), every: span(4000, 6000),
          when: enemiesWithin(10), phases: inPhases(Phase.fighting) },
        { label: "fireball", spell: 36_971, aim: Aim.victim, first: span(1), every: span(500),
          phases: inPhases(Phase.fighting) },
    ];
    Abilities!abilities casts;

    void prepare(ref CreatureContext me) { me.rangedMode(on: true, 30); }
}

@creature("boss_master_engineer_telonicus")
struct Telonicus
{
    mixin KaelAdvisor;
    enum int aggroLine = 20_860, deathLine = 20_861;
    static immutable Ability[] abilities = [
        { label: "bomb", spell: 37_036, aim: Aim.victim, first: span(4000), every: span(4000, 5000),
          phases: inPhases(Phase.fighting) },
        { label: "remoteToy", spell: 37_027, aim: Aim.randomPlayer, first: span(5000), every: span(10_000, 15_000),
          when: targetLacks(37_027), phases: inPhases(Phase.fighting) },
    ];
    Abilities!abilities casts;

    void prepare(ref CreatureContext me) { me.rangedMode(on: true, 25); }
}

@creature("boss_kaelthas")
struct Kaelthas
{
    enum Phase : ubyte { none, advisors, weapons, allAdvisors, solo, transition, ground, gravity }
    Phases!Phase phase;
    static immutable Ability[] abilities = [
        { label: "shockBarrier", spell: 36_815, aim: Aim.self, first: span(60_000), every: span(60_000),
          phases: inPhases(Phase.solo) },
        { label: "mindControl", spell: 36_797, aim: Aim.self, first: span(40_000), every: span(30_000),
          phases: inPhases(Phase.solo) },
        { label: "phoenix", spell: 36_723, aim: Aim.self, first: span(50_000), every: span(60_000),
          phases: inPhases(Phase.solo, Phase.ground) },
        { label: "disruption", spell: 36_834, aim: Aim.self, first: span(45_000), every: span(60_000),
          phases: inPhases(Phase.solo, Phase.ground) },
        { label: "gravityLapse", spell: 35_941, aim: Aim.self, first: span(10_000), every: span(60_000),
          phases: inPhases(Phase.ground) },
        { label: "gravityBarrier", spell: 36_815, aim: Aim.self, first: span(10_000), every: span(10_000),
          phases: inPhases(Phase.gravity) },
        { label: "netherVapor", spell: 35_865, aim: Aim.self, first: span(5000), every: span(60_000),
          phases: inPhases(Phase.gravity) },
        { label: "netherBeam", spell: 35_869, aim: Aim.self, first: span(8000), every: span(2000, 4000),
          phases: inPhases(Phase.gravity) },
        // (his filler, last: the others first whenever they are ready)
        { label: "fireball", spell: 36_805, aim: Aim.victim, first: span(1), every: span(500),
          phases: inPhases(Phase.solo, Phase.ground) },
    ];
    Abilities!abilities casts;
    // own timers: the advisors sent in one by one, the weapons, their rising and his own entry; Pyroblast thrice
    // after each Shock Barrier; Flame Strike under a player (its trigger summoned here, as Al'ar's patches); his
    // flight at half health; Gravity Lapse's 35 seconds and the players thrown up (the spell's targets are a
    // script's).
    enum Step : ubyte { advisor, weaponsAttack, weaponsEnd, raise, solo, pyroblast, flameStrike, transition,
        lapseEnd }
    Schedule!Step steps;
    ubyte subphase, pyroblasts, transitionStage, advisorsAlive;

    static immutable uint[4] advisors = [thaladred, sanguinar, capernian, telonicus];
    static immutable int[4] advisorIntro = [19_006, 19_003, 19_004, 19_005];
    static immutable uint[4] advisorWait = [7000, 12_500, 7000, 8400];

    void on(ref CreatureContext me, const ref Spawned e)
    {
        Reset nothing;
        on(me, nothing);
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        phase.go(this, me, Phase.none);
        steps.clear();
        subphase = transitionStage = 0;
        advisorsAlive = 4;
        me.combatMovement(on: true);
        me.melee(on: true);
        me.flying(on: false);
        me.rooted(on: false);
        me.unitFlags(UnitFlag.uninteractible, set: false);
        clearSummons(me);
    }

    /// Pulled: his words, his advisors' turn; he is held from the fight.
    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        if (phase.now != Phase.none)
            return;
        me.sayText(20_195);
        phase.go(this, me, Phase.advisors);
        me.combatMovement(on: false);
        me.melee(on: false);
        me.unitFlags(UnitFlag.uninteractible, set: true);
        me.zoneCombat();
        steps.after(Step.advisor, 23.seconds);
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            me.sayText(20_204 + me.random(3));
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        me.sayText(20_207);
        EntityRef[40] raid;
        foreach (player; raid[0 .. me.playersNear(200, raid[])])
            disarm(me, player);
        clearSummons(me);
    }

    /// The weapons his advisors' arms left (Warp Slicer to the Bundle of Nether Spikes) vanish with the fight.
    private void disarm(ref CreatureContext me, EntityRef player)
    {
        static immutable uint[9] enchanted = [30_311, 30_312, 30_313, 30_314, 30_316, 30_317, 30_318, 30_319, 30_320];
        foreach (item; enchanted)
            if (const count = me.itemCount(player, item))
                me.takeItem(player, item, count);
    }

    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == advisorDown && phase.now == Phase.advisors)
            steps.after(Step.advisor, (e.value == telonicus ? 3000 : 1000).msecs);
        else if (e.id == advisorDied && advisorsAlive && --advisorsAlive == 0 && phase.now == Phase.allAdvisors)
            steps.after(Step.solo, 3.seconds);
        else if (e.id == advisorEvaded)
            me.evade();
        else if (e.id == surrenderWeapons)
            disarm(me, EntityRef(cast(uint) e.value));
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (phase.now == Phase.solo && e.crossed(50))
        {
            phase.go(this, me, Phase.transition);
            steps.clear();
            me.interrupt();
            me.combatMovement(on: false);
            me.melee(on: false);
            me.moveNow(kaelCentre, 1);
        }
    }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        switch (e.spell)
        {
        case 36_815: // Shock Barrier: three Pyroblasts
            if (phase.now == Phase.solo)
            {
                pyroblasts = 0;
                steps.after(Step.pyroblast, 1.msecs);
            }
            break;
        case 36_797: me.sayText(me.random(2) ? 20_202 : 18_259); break; // Mind Control
        case 36_723: me.sayText(me.random(2) ? 20_201 : 20_200); break; // Phoenix
        case 35_941: // Gravity Lapse: each player thrown up; 35 seconds of it
            gravityLapse(me);
            break;
        case 35_865: // Summon Nether Vapor: its four summons
            foreach (spell; 35_861 .. 35_865)
                me.castSelf(spell, triggered: true);
            break;
        case 35_869: // Nether Beam: its bolt at up to five players
            netherBeam(me);
            break;
        default: break;
        }
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point == 1) // in the middle: his words; the power gathers
        {
            me.sayText(20_208);
            me.unitFlags(UnitFlag.uninteractible, set: true);
            transitionStage = 0;
            steps.after(Step.transition, 2.seconds);
        }
        else if (e.point == 3) // landed: the fight again
        {
            me.flying(on: false);
            me.unitFlags(UnitFlag.uninteractible, set: false);
            me.interrupt(); // (what he channeled aloft)
            me.removeAura(me.self, 36_187);
            me.combatMovement(on: true);
            me.melee(on: true);
            phase.go(this, me, Phase.ground);
            steps.after(Step.flameStrike, 30.seconds);
        }
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.advisor: advisorStep(me); break;
        case Step.weaponsAttack: // the weapons at the players
            EntityRef[4] found;
            foreach (entry; kaelWeapons)
                foreach (weapon; found[0 .. me.creaturesNearby(entry, 80, found[])])
                {
                    const target = me.selectTarget(Pick.random, PickFilter.player);
                    if (target)
                        me.attack(weapon, target);
                }
            break;
        case Step.weaponsEnd: // all his advisors again
            me.sayText(19_060);
            phase.go(this, me, Phase.allAdvisors);
            steps.after(Step.raise, 6.seconds);
            break;
        case Step.raise:
            me.castSelf(36_450); // Resurrection
            steps.after(Step.solo, 180.seconds);
            break;
        case Step.solo: // he takes matters into his own hands
            if (phase.now != Phase.allAdvisors)
                break;
            me.sayText(19_195);
            me.unitFlags(UnitFlag.uninteractible, set: false);
            me.resetThreat();
            me.combatMovement(on: true);
            me.melee(on: true);
            phase.go(this, me, Phase.solo);
            steps.after(Step.flameStrike, 30.seconds);
            break;
        case Step.pyroblast:
            if (me.castSpell(36_819, me.victim) == ActionResult.ok)
            {
                me.sayText(20_775);
                if (++pyroblasts < 3)
                    steps.after(Step.pyroblast, 4500.msecs);
            }
            else
                steps.after(Step.pyroblast, 500.msecs);
            break;
        case Step.flameStrike: // a Flame Strike under a player
            const target = me.selectTarget(Pick.random, PickFilter.player);
            Location at;
            if (target && me.locationOf(target, at))
            {
                const trigger = me.summon(21_369, at, 20_000);
                if (trigger)
                    me.castAs(trigger, 36_730, trigger, triggered: true);
            }
            steps.after(Step.flameStrike, (phase.now == Phase.solo ? 30 : 60).seconds);
            break;
        case Step.transition: transitionStep(me); break;
        case Step.lapseEnd:
            me.rooted(on: false);
            me.melee(on: true);
            me.combatMovement(on: true);
            EntityRef[8] vapors;
            foreach (vapor; vapors[0 .. me.creaturesNearby(21_002, 100, vapors[])])
                me.despawn(vapor);
            phase.go(this, me, Phase.ground);
            casts.reset!"gravityLapse"(54_000);
            casts.reset!"phoenix"(30_000 + me.random(5001));
            casts.reset!"disruption"(20_000 + me.random(5001));
            break;
        }
    }

    /// His words for each advisor, and each sent in; then his weapons.
    private void advisorStep(ref CreatureContext me)
    {
        if (phase.now != Phase.advisors)
            return;
        const i = subphase / 2;
        if (subphase == 8)
        {
            me.sayText(19_053);
            foreach (spell; 36_958 .. 36_965) // Summon Weapon A-G
                me.castSelf(spell, triggered: true);
            phase.go(this, me, Phase.weapons);
            steps.after(Step.weaponsAttack, 2.seconds);
            steps.after(Step.weaponsEnd, 120.seconds);
        }
        else if (subphase % 2 == 0)
        {
            me.sayText(advisorIntro[i]);
            steps.after(Step.advisor, advisorWait[i].msecs);
        }
        else
        {
            const advisor = me.creatureNearby(advisors[i], 100);
            if (advisor)
                me.signal(advisor, advisorWake);
        }
        ++subphase;
    }

    static immutable uint[3] netherbeamGlows = [36_364, 36_370, 36_371];

    /// His flight: the power gathered (its glows), up, the explosion, full power, down.
    private void transitionStep(ref CreatureContext me)
    {
        switch (transitionStage++)
        {
        case 0:
            me.castSelf(36_091, triggered: true); // Kael Gaining Power
            steps.after(Step.transition, 1.seconds);
            break;
        case 1:
            me.flying(on: true);
            me.moveNow(kaelFlight, 2);
            steps.after(Step.transition, 3.seconds);
            break;
        case 2, 3, 4:
            // Gaining Power's beats, every four seconds (its period; the aura, without end, reaches no script here):
            // the three Netherbeam glows, each in place of the last.
            if (transitionStage > 3)
                me.removeAura(me.self, netherbeamGlows[transitionStage - 4]);
            me.castSelf(netherbeamGlows[transitionStage - 3], triggered: true);
            steps.after(Step.transition, transitionStage == 5 ? 5.seconds : 4.seconds);
            break;
        case 5:
            me.removeAura(me.self, 36_091);
            me.castSelf(36_092, triggered: true); // Kael Explodes (its stun and floating: `spell_kael_explodes`)
            static immutable uint[3] statues = [184_597, 184_596, 184_069];
            foreach (entry; statues)
            {
                const statue = me.objectNearby(entry, 120);
                if (statue)
                    me.useObject(statue);
            }
            steps.after(Step.transition, 13_500.msecs);
            break;
        case 6:
            static immutable uint[3] spent = [36_185, 36_550, 36_371]; // Kael Stunned, Floating Drowned, the last glow
            foreach (aura; spent)
                me.removeAura(me.self, aura);
            me.castSelf(36_187, triggered: true); // Kael Full Power
            steps.after(Step.transition, 3500.msecs);
            break;
        default:
            me.moveNow(kaelLand, 3);
            break;
        }
    }

    /// Each player near thrown up into the air, its own spot (Gravity Lapse's teleports, 35966-35990), floating;
    /// his phoenixes banished; he is held in place 35 seconds.
    private void gravityLapse(ref CreatureContext me)
    {
        me.sayText(me.random(2) ? 20_198 : 20_199);
        me.castSelf(36_815, triggered: true); // Shock Barrier
        me.castSelf(40_370, triggered: true); // Banish (his phoenixes)
        EntityRef[40] found;
        uint n;
        foreach (player; found[0 .. me.threatList(found[])])
            if (player.isPlayer && n < 25)
            {
                me.castSpell(35_966 + n++, player, triggered: true);
                me.castAs(player, 34_480, player, triggered: true); // its knockback
                me.castAs(player, 39_432, player, triggered: true); // its flight
            }
        me.rooted(on: true);
        me.melee(on: false);
        me.combatMovement(on: false);
        phase.go(this, me, Phase.gravity);
        steps.after(Step.lapseEnd, 35.seconds);
    }

    /// Nether Beam's bolts (35873) at up to five of the players he fights, chosen at random.
    private void netherBeam(ref CreatureContext me)
    {
        EntityRef[40] found;
        EntityRef[5] chosen;
        uint n;
        foreach (who; found[0 .. me.threatList(found[])])
            if (who.isPlayer)
            {
                const slot = n < chosen.length ? n : me.random(n + 1);
                if (slot < chosen.length)
                    chosen[slot] = who;
                ++n;
            }
        foreach (who; chosen[0 .. n < chosen.length ? n : chosen.length])
            me.castSpell(35_873, who, triggered: true);
    }

    /// His summons gone: the weapons, phoenixes, Flame Strikes, Nether Vapor.
    private void clearSummons(ref CreatureContext me)
    {
        static immutable uint[5] others = [21_362, 21_364, 21_369, 21_002, 0];
        EntityRef[8] found;
        foreach (entry; kaelWeapons[] ~ others[0 .. 4])
            foreach (add; found[0 .. me.creaturesNearby(entry, 150, found[])])
                me.despawn(add);
    }
}

/// Kael'thas's Mind Control (36797): up to three players near, never his victim (CMaNGOS-tbc's three); each charmed
/// also takes its other half (36798). (The world DB names it `spell_mind_control_kaelthas`.)
@spell("spell_kaelthas_mind_control", "spell_mind_control_kaelthas") @spellIds(36_797)
struct KaelMindControl
{
    void on(ref SpellContext it, const ref TargetChecked e)
    {
        it.keepAtMost(3);
        if (!e.target.isPlayer || e.target == it.victimOf(e.caster))
            it.exclude();
    }

    void on(ref SpellContext it, const ref AuraApplied e)
    {
        it.castSpell(e.target, 36_798, e.target, triggered: true);
    }

    void on(ref SpellContext it, const ref AuraEnded e)
    {
        it.removeAura(e.target, 36_798);
    }
}

/// His Pyroblast (36819): only at his victim. (The world DB names it `spell_pyroblast_kael`.)
@spell("spell_kaelthas_pyroblast", "spell_pyroblast_kael") @spellIds(36_819)
struct KaelPyroblast
{
    void on(ref SpellContext it, const ref TargetChecked e)
    {
        const victim = it.victimOf(e.caster);
        if (victim && e.target != victim)
            it.exclude();
    }
}

/// Flame Strike's mark (36730) run out: the strike (36731), the trigger gone ten seconds on.
@spell("spell_kaelthas_flame_strike", "spell_flame_strike_kael") @spellIds(36_730)
struct KaelFlameStrike
{
    void on(ref SpellContext it, const ref AuraEnded e)
    {
        it.castSpell(e.target, 36_731, e.target, triggered: true);
        it.despawn(e.target, 10_000);
    }
}

/// Nether Vapor Lightning (45960), the vapor's own: its lightning (Astral Storm, 45959) at each tick.
@spell("spell_nether_vapor_lightning")
struct NetherVaporLightning
{
    void on(ref SpellContext it, const ref AuraTicked e) { it.castSpell(e.target, 45_959, e.target); }
}

/// A Nether Vapor (Gravity Lapse's): passive, its damage and its lightning about it.
@creature("npc_nether_vapor")
struct NetherVapor
{
    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.reactState(Reaction.passive);
        me.castSelf(35_858, triggered: true); // Nether Vapor (its damage)
        me.castSelf(35_879, triggered: true);
        me.castSelf(45_960, triggered: true); // Nether Vapor Lightning
    }
}
