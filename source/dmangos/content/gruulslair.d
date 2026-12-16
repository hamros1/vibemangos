/// Gruul's Lair (map 565): High King Maulgar and his council, and Gruul the Dragonkiller.
///
/// Facts from CMaNGOS-tbc's `instance_gruuls_lair`, `boss_high_king_maulgar` and `boss_gruul` (with its spell code
/// for Ground Slam and Shatter), and 2.4.3's Spell.dbc (each spell below is there, and in 3.3.5a's). The council
/// fights, gives up and comes back together by the DB's spawn links.
/// - Maulgar: Arcing Smash, Mighty Blow, Whirlwind; below 50% Flurry, then Berserker Charge at a player not his
///   victim and Intimidating Roar; a line as each of his council falls.
/// - Krosh Firehand: Spell Shield, Greater Fireball, Blast Wave when one is near. Olm the Summoner: Dark Decay, Death
///   Coil, his Wild Fel Stalkers. Kiggler the Crazed: Greater Polymorph, Lightning Bolt, Arcane Shock, Arcane
///   Explosion when one is near. Blindeye the Seer: Greater Power Word: Shield with Prayer of Healing, Heal on the
///   most hurt of the council. Kiggler keeps 35 yards from his victim and Krosh 30, to cast; Kiggler's Arcane
///   Explosion throws those near and takes three quarters of their threat (CMaNGOS's own, for a core that cannot).
/// - Maulgar's death opens the way to Gruul, whose door closes while he fights.
/// - Gruul: Growth every 30 seconds; Cave In under a player; Hurtful Strike at the most hated in reach after his
///   victim; Reverberation from 115 seconds; Ground Slam (from 35-40 seconds, then every 70-80): each thrown its own
///   way and slowed by Gronn Lord's Grasp, five stacks of which turn one to stone; he looks about, and as he stops,
///   Shatter: each stoned player bursts on those near, the nearer the harder.
module dmangos.content.gruulslair;

import core.time : Duration;
import dmangos.scripting;
import std.algorithm.searching : canFind;

enum : uint
{
    maulgar = 18_831, krosh = 18_832, olm = 18_834, kiggler = 18_835, blindeye = 18_836, gruul = 19_044,
    gronnDoor = 183_817, gruulsDoor = 184_662,
}
private immutable uint[4] council = [krosh, olm, kiggler, blindeye];

enum Tag councilFell = tag!"gruulslair.council_fell";

@instance("instance_gruuls_lair")
struct GruulsLair
{
    EncounterState maulgarFight, gruulFight;
    @transient EntityRef maulgarRef, gronnDoorRef, gruulsDoorRef;

    void on(ref InstanceContext copy, const ref Restored e)
    {
        if (maulgarFight == EncounterState.inProgress)
            maulgarFight = EncounterState.notStarted;
        if (gruulFight == EncounterState.inProgress) // (or his door stays shut on him)
            gruulFight = EncounterState.notStarted;
    }

    void on(ref InstanceContext copy, const ref CreatureLoaded e)
    {
        if (e.creature.entry == maulgar)
            maulgarRef = e.creature;
    }

    void on(ref InstanceContext copy, const ref ObjectLoaded e)
    {
        if (e.object.entry == gronnDoor)
        {
            gronnDoorRef = e.object;
            copy.door(e.object, open: maulgarFight == EncounterState.done);
        }
        else if (e.object.entry == gruulsDoor)
        {
            gruulsDoorRef = e.object;
            copy.door(e.object, open: gruulFight != EncounterState.inProgress);
        }
    }

    void on(ref InstanceContext copy, const ref Asked e)
    {
        if (e.id == maulgar)
            copy.answer(maulgarFight);
        else if (e.id == gruul)
            copy.answer(gruulFight);
    }

    private void set(ref InstanceContext copy, uint entry, EncounterState state)
    {
        if (entry == maulgar || council[].canFind(entry))
        {
            if (maulgarFight == EncounterState.done || maulgarFight == state)
                return;
            maulgarFight = state;
            if (gronnDoorRef)
                copy.door(gronnDoorRef, open: state == EncounterState.done);
        }
        else if (entry == gruul)
        {
            if (gruulFight == state)
                return;
            gruulFight = state;
            if (gruulsDoorRef)
                copy.door(gruulsDoorRef, open: state != EncounterState.inProgress);
        }
        else
            return;
        copy.checkpoint();
    }

    void on(ref InstanceContext copy, const ref CreatureEngaged e)
    {
        set(copy, e.creature.entry, EncounterState.inProgress);
    }
    void on(ref InstanceContext copy, const ref CreatureEvaded e)
    {
        set(copy, e.creature.entry, EncounterState.failed);
    }
    void on(ref InstanceContext copy, const ref CreatureDied e)
    {
        if (council[].canFind(e.creature.entry))
        {
            if (maulgarRef && copy.alive(maulgarRef))
                copy.signal(maulgarRef, councilFell);
            return;
        }
        if (e.creature.entry == maulgar || e.creature.entry == gruul)
            set(copy, e.creature.entry, EncounterState.done);
    }
}

@creature("boss_high_king_maulgar")
struct Maulgar
{
    enum Phase : ubyte { first, flurry }
    static immutable Move!Phase[] moves = [{ from: Phase.first, to: Phase.flurry, when: healthBelow(50) }];
    Phases!(Phase, moves) phase;
    static immutable Ability[] abilities = [
        { label: "arcingSmash", spell: 39_144, aim: Aim.self, first: span(8000, 14_000), every: span(8000, 12_000) },
        { label: "mightyBlow", spell: 33_230, aim: Aim.victim, first: span(15_000, 25_000),
          every: span(20_000, 35_000) },
        { label: "whirlwind", spell: 33_238, aim: Aim.self, first: span(30_000), every: span(30_000, 40_000) },
        { label: "charge", spell: 26_561, aim: Aim.randomNotVictim, first: span(2000), every: span(14_000, 20_000),
          phases: inPhases(Phase.flurry) },
        { label: "fear", spell: 16_508, aim: Aim.victim, first: span(10_000, 25_000), every: span(20_000, 35_000),
          phases: inPhases(Phase.flurry) },
    ];
    Abilities!abilities casts;
    ubyte councilDead;

    void on(ref CreatureContext me, const ref Reset e) { councilDead = 0; }
    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.sayText(20_066); // "Gronn are the real power in Outland!"
    }
    void on(ref CreatureContext me, Entered!(Phase.flurry) e)
    {
        me.castSelf(33_232, triggered: true); // Flurry
        me.sayText(20_067); // "You will not defeat the hand of Gruul!"
    }
    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            me.sayText(20_072 + me.random(3));
    }
    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == councilFell && councilDead < 4)
            me.sayText(20_068 + councilDead++); // "You won't kill next one so easy." ...
    }
    void on(ref CreatureContext me, const ref Died e) { me.sayText(20_075); } // "Gruul... will crush you."
}

@creature("boss_krosh_firehand")
struct Krosh
{
    static immutable Ability[] abilities = [
        { label: "spellShield", spell: 33_054, aim: Aim.self, first: span(1000), every: span(30_000) },
        { label: "fireball", spell: 33_051, aim: Aim.victim, first: span(12_000), every: span(3200) },
        { label: "blastWave", spell: 33_061, aim: Aim.self, first: span(4000), every: span(6000),
          when: check("near") },
    ];
    Abilities!abilities casts;

    void on(ref CreatureContext me, const ref Spawned e) { me.rangedMode(on: true, 30); }

    /// A player within Blast Wave's reach (CMaNGOS's nearest, by the spell's radius).
    bool near(ref CreatureContext me)
    {
        const who = me.selectTarget(Pick.nearest, PickFilter.player);
        return who && me.distanceTo(who) <= 15;
    }
}

@creature("boss_olm_the_summoner")
struct Olm
{
    static immutable Ability[] abilities = [
        { label: "darkDecay", spell: 33_129, aim: Aim.victim, first: span(18_000), every: span(5000) },
        { label: "deathCoil", spell: 33_130, aim: Aim.victim, first: span(14_000), every: span(8000, 13_000) },
        { label: "felStalker", spell: 33_131, aim: Aim.self, first: span(10_000), every: span(25_000, 35_000) },
    ];
    Abilities!abilities casts;
}

@creature("boss_kiggler_the_crazed")
struct Kiggler
{
    static immutable Ability[] abilities = [
        { label: "polymorph", spell: 33_173, aim: Aim.victim, first: span(5000), every: span(11_000) },
        { label: "arcaneExplosion", spell: 33_237, aim: Aim.self, first: span(30_000), every: span(30_000),
          when: check("near") },
        { label: "arcaneShock", spell: 33_175, aim: Aim.victim, first: span(20_000), every: span(15_000, 20_000) },
        { label: "lightningBolt", spell: 36_152, aim: Aim.victim, first: span(0), every: span(2000, 3000) },
    ];
    Abilities!abilities casts;

    void on(ref CreatureContext me, const ref Spawned e) { me.rangedMode(on: true, 35); }

    /// His Arcane Explosion's throw takes three quarters of the threat of each player it reached (its 10 yards).
    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell != 33_237)
            return;
        EntityRef[40] fighting;
        foreach (who; fighting[0 .. me.threatList(fighting[])])
            if (who.isPlayer && me.distanceTo(who) <= 10)
                me.modifyThreat(who, -75);
    }

    /// A player within Arcane Explosion's reach.
    bool near(ref CreatureContext me)
    {
        const who = me.selectTarget(Pick.nearest, PickFilter.player);
        return who && me.distanceTo(who) <= 10;
    }
}

@creature("boss_blindeye_the_seer")
struct Blindeye
{
    static immutable Ability[] abilities = [
        { label: "shield", spell: 33_147, aim: Aim.self, first: span(30_000), every: span(30_000, 40_000) },
    ];
    Abilities!abilities casts;
    // own timers: Heal, on the most hurt of the council (no ability's aim is a friend).
    enum Step : ubyte { heal }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        steps.after(Step.heal, (25_000 + me.random(15_001)).msecs);
    }
    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell == 33_147) // with his shield, Prayer of Healing
            me.castSelf(33_152);
    }
    void on(ref CreatureContext me, Step step)
    {
        EntityRef hurt;
        uint lowest = 50; // (CMaNGOS's `DoSelectLowestHpFriendly(50)`: those missing at least half)
        static immutable uint[5] all = [maulgar, krosh, olm, kiggler, blindeye];
        foreach (entry; all)
        {
            const who = entry == blindeye ? me.self : me.creatureNearby(entry, 50);
            const percent = who ? me.healthPercentOf(who) : 0;
            if (percent > 0 && percent < lowest)
            {
                lowest = percent;
                hurt = who;
            }
        }
        if (hurt && me.castSpell(33_144, hurt) == ActionResult.ok)
            steps.after(Step.heal, (15_000 + me.random(25_001)).msecs);
        else
            steps.after(Step.heal, 2.seconds);
    }
}

@creature("boss_gruul")
struct Gruul
{
    static immutable Ability[] abilities = [
        { label: "growth", spell: 36_300, aim: Aim.self, first: span(30_000), every: span(30_000), say: 18_790 },
        { label: "caveIn", spell: 36_240, aim: Aim.randomPlayer, first: span(10_000), every: span(8500) },
        { label: "reverberation", spell: 36_297, aim: Aim.self, first: span(115_000), every: span(35_000, 45_000) },
    ];
    Abilities!abilities casts;
    // own timers: Ground Slam and the Shatter it leads to, and Hurtful Strike's target (the most hated in reach
    // after his victim: no ability's aim).
    enum Step : ubyte { slam, lookAround, shatter, hurtful }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.say(-1_565_010); // "Come.... and die."
        steps.after(Step.slam, (35_000 + me.random(5001)).msecs);
        steps.after(Step.hurtful, 6.seconds);
    }
    void on(ref CreatureContext me, const ref Reset e) { steps.clear(); }
    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            me.sayText(20_121 + me.random(3));
    }
    void on(ref CreatureContext me, const ref Died e) { me.say(-1_565_018); } // "Aaargh..."

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.slam:
            if (me.castSelf(39_188) != ActionResult.ok) // (Ground Slam's dummy, then the slam: a second's cast)
            {
                steps.after(Step.slam, 1.seconds);
                return;
            }
            me.castSelf(33_525, triggered: false);
            me.say(me.random(2) ? -1_565_011 : -1_565_012); // "Scurry.", "No escape."
            steps.after(Step.lookAround, 1100.msecs);
            steps.after(Step.slam, (70_000 + me.random(10_001)).msecs);
            break;
        case Step.lookAround: // as the slam lands, he looks about, unmoving, ten seconds
            me.castSelf(33_965, triggered: true);
            steps.after(Step.shatter, 10.seconds);
            break;
        case Step.shatter:
            if (me.castSelf(33_654) == ActionResult.ok)
            {
                me.sayText(14_029); // "%s roars!"
                me.say(me.random(2) ? -1_565_013 : -1_565_014); // "Stay.", "Beg for life."
            }
            else
                steps.after(Step.shatter, 1.seconds);
            break;
        case Step.hurtful:
            hurtfulStrike(me);
            steps.after(Step.hurtful, 8.seconds);
            break;
        }
    }

    /// Hurtful Strike (33813) at the most hated player in his reach after his victim, else his victim (CMaNGOS's
    /// Hurtful Strike Primer).
    private void hurtfulStrike(ref CreatureContext me)
    {
        const victim = me.victim;
        EntityRef[40] fighting;
        EntityRef target = victim;
        float most = -1;
        foreach (who; fighting[0 .. me.threatList(fighting[])])
        {
            if (!who.isPlayer || who == victim || !me.inMeleeReach(who))
                continue;
            const threat = me.threatOf(who);
            if (threat > most)
            {
                most = threat;
                target = who;
            }
        }
        if (target)
            me.castSpell(33_813, target, triggered: true);
    }
}

/// Ground Slam (33525): each player hit is thrown its own way (CMaNGOS: a random angle, 15 yards a second, 15-24 up).
@spell("spell_ground_slam_gruul") @spellIds(33_525)
struct GroundSlam
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        import std.math : PI;

        if (e.effect == 1 && e.target.isPlayer)
            it.knockBack(e.target, it.random(3600) * cast(float) PI / 1800, 15, 15 + it.random(10));
    }
}

/// Gronn Lord's Grasp (33572): at five stacks, Stoned.
@spell("spell_gronn_lords_grasp") @spellIds(33_572)
struct GronnLordsGrasp
{
    void on(ref SpellContext it, const ref AuraStacked e)
    {
        if (e.stacks >= 5 && !it.hasAura(e.target, 33_652))
            it.castSpell(e.target, 33_652, e.target);
    }
}

/// Shatter (33654): each stoned player bursts (33671) on those near; the grasp and the stone go.
@spell("spell_shatter_gruul") @spellIds(33_654)
struct Shatter
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.effect != 0)
            return;
        if (e.target.isPlayer && it.hasAura(e.target, 33_652))
            it.castSpell(e.target, 33_671, e.target);
        it.removeAura(e.target, 33_572);
        it.removeAura(e.target, 33_652);
    }
}

/// Shatter's burst (33671): less the farther from the stoned player, nothing at 20 yards (CMaNGOS's
/// `(20 - distance) * damage / 20`).
@spell("spell_shatter_burst_gruul") @spellIds(33_671)
struct ShatterBurst
{
    void on(ref SpellContext it, const ref EffectDamage e)
    {
        import std.math : sqrt;

        const from = it.location(e.caster), to = it.location(e.target);
        const distance = sqrt((from.x - to.x) ^^ 2 + (from.y - to.y) ^^ 2 + (from.z - to.z) ^^ 2);
        it.setAmount(distance >= 20 ? 0 : cast(int) ((20 - distance) * e.value / 20));
    }
}
