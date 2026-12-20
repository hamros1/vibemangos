/// Zul'Aman (map 568): Hex Lord Malacrass and Zul'jin.
///
/// Facts from CMaNGOS-tbc's `boss_malacrass` and `boss_zuljin` (their timers, choices and tables, with its spell code
/// for Siphon Soul and Lynx Rush), 2.4.3's Spell.dbc (each spell below is there) and broadcast_text (each line; one is
/// script_text's).
/// - The Hex Lord: Spirit Bolts (his words) at 30 seconds, then each 30; as they end Siphon Soul (his words) on a
///   player, whose class's three spells he takes until his next bolts (a warrior's Spell Reflection, Whirlwind and
///   Mortal Strike, a priest's Mind Control, Heal and Psychic Scream, ...: CMaNGOS-tbc's table, on himself, his
///   victim, a player, a player not his victim or the most hurt of his own); Drain Power (his words) from 80%, each
///   30 seconds; one of his four dying, his words; beyond his hall he goes home.
/// - Zul'jin: as a troll Whirlwind and Grievous Throw (at one without it); at 80%, 60%, 40% and 20% he goes to the
///   middle (his words), drains the next of the four spirits (its essence, his emote) and takes its shape: the bear
///   (Creeping Paralysis, Overpower), the eagle (still, Energy Storm, four Feather Vortices at the raid), the lynx
///   (Claw Rage at one not his victim, Lynx Rush: ten charges), the dragonhawk (Flame Whirl, Pillar of Fire and its
///   column, Flame Breath); a spirit drained lies still. His death: his words, the spirits fade. Beyond his terrace he
///   goes home.
/// The Hex Lord's disarm immunity against classes other than warriors and rogues remains open. The script handles
/// Siphon Soul's target, the Eagle's Energy Storm zaps and Lynx Rush's charges.
module dmangos.content.zulamanzuljin;

import core.time : Duration;
import dmangos.scripting;
import dmangos.content.zulaman : addDied;

// Hex Lord Malacrass -------------------------------------------------------------------------------------------------

/// Whom a stolen spell is cast at.
private enum Steal : ubyte { self, victim, random, notVictim, friendly }

/// A stolen spell: the spell, at whom, first (ms; uint.max: 1-25 seconds), then each (ms).
private struct Stolen
{
    uint spell;
    Steal at;
    uint first, every;
}

/// By class (CMaNGOS-tbc's table; death knights are not of 2.4.3).
private immutable Stolen[3][12] stolen = [
    [Stolen.init, Stolen.init, Stolen.init],
    [Stolen(43_443, Steal.self, 7000, 15_000), Stolen(43_442, Steal.self, 7000, 15_000), // warrior
     Stolen(43_441, Steal.victim, 6000, 15_000)],
    [Stolen(43_429, Steal.self, 13_000, 30_000), Stolen(43_451, Steal.friendly, 10_000, 12_000), // paladin
     Stolen(43_430, Steal.self, 13_000, 30_000)],
    [Stolen(43_444, Steal.self, uint.max, 30_000), Stolen(43_447, Steal.self, uint.max, 30_000), // hunter
     Stolen(43_449, Steal.self, uint.max, 30_000)],
    [Stolen(39_665, Steal.victim, 6000, 15_000), Stolen(43_547, Steal.self, 0, 30_000), // rogue
     Stolen(43_433, Steal.notVictim, 7000, 15_000)],
    [Stolen(43_550, Steal.self, 11_000, 12_000), Stolen(41_372, Steal.friendly, 10_000, 12_000), // priest
     Stolen(43_432, Steal.random, 12_000, 12_000)],
    [Stolen.init, Stolen.init, Stolen.init],
    [Stolen(43_436, Steal.self, 12_000, 30_000), Stolen(43_435, Steal.random, 11_000, 12_000), // shaman
     Stolen(43_548, Steal.friendly, 10_000, 12_000)],
    [Stolen(43_426, Steal.self, 2000, 10_000), Stolen(43_427, Steal.random, 2000, 10_000), // mage
     Stolen(43_428, Steal.random, 2000, 4000)],
    [Stolen(43_439, Steal.random, 11_000, 11_000), Stolen(43_440, Steal.random, 6000, 5000), // warlock
     Stolen(35_183, Steal.random, 10_000, 11_000)],
    [Stolen.init, Stolen.init, Stolen.init],
    [Stolen(43_421, Steal.friendly, 10_000, 12_000), Stolen(43_420, Steal.self, 0, 40_000), // druid
     Stolen(43_545, Steal.random, 4000, 4000)],
];

@creature("boss_malacrass")
struct Malacrass
{
    static immutable Ability[] abilities = [
        { label: "drainPower", spell: 44_131, aim: Aim.self, first: span(0), every: span(30_000), say: 23_596,
          when: healthBelow(80) },
    ];
    Abilities!abilities casts;
    ubyte soulClass; // the class whose spells he took
    // own timers: Spirit Bolts and Siphon Soul in turn; the three stolen spells.
    enum Step : ubyte { bolts, siphon, steal0, steal1, steal2, leash }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.sayText(23_591); // "Da shadow gonna fall on you...."
        steps.after(Step.bolts, 30.seconds);
        steps.after(Step.leash, 1.seconds);
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        soulClass = 0;
        steps.clear();
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            me.sayText(me.random(2) ? 23_594 : 23_593); // "Dis a nightmare ...", "Azzaga choogo zinn!"
    }

    void on(ref CreatureContext me, const ref Died e) { me.sayText(23_601); } // "Dis not... da end for me!"

    void on(ref CreatureContext me, const ref Signal e)
    {
        static immutable uint[3] words = [23_598, 23_599, 23_600]; // "It not gonna make no difference." ...
        if (e.id == addDied)
            me.sayText(words[me.random(3)]);
    }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell != 43_498) // Siphon Soul: a player's soul, his class's spells
            return;
        const who = me.selectTarget(Pick.random, PickFilter.player);
        if (!who)
            return;
        me.castSpell(43_501, who, triggered: true); // Siphon Soul (its channel)
        soulClass = me.classOf(who);
        if (soulClass >= stolen.length || !stolen[soulClass][0].spell)
            return;
        foreach (i; 0 .. 3)
        {
            const planned = stolen[soulClass][i].first;
            const first = planned == uint.max ? 1000 + me.random(24_001) : planned;
            steps.after(cast(Step)(Step.steal0 + i), first.msecs);
        }
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.bolts:
            if (me.castSelf(43_383) == ActionResult.ok) // Spirit Bolts
            {
                me.sayText(23_597); // "Your soul gonna bleed!"
                foreach (s; Step.steal0 .. Step.leash)
                    steps.cancel(s);
                steps.after(Step.siphon, 10.seconds);
            }
            else
                steps.after(Step.bolts, 1.seconds);
            break;
        case Step.siphon:
            if (me.castSelf(43_498, triggered: true) == ActionResult.ok)
                me.sayText(23_595); // "Your will belong ta me now!"
            steps.after(Step.bolts, 30.seconds);
            break;
        case Step.steal0, Step.steal1, Step.steal2:
            steal(me, step - Step.steal0);
            break;
        case Step.leash:
            Location at;
            if (me.locationOf(me.self, at) && at.y > 1025)
                return me.evade();
            steps.after(Step.leash, 1.seconds);
            break;
        }
    }

    /// The `i`th spell of the soul he took.
    private void steal(ref CreatureContext me, uint i)
    {
        const ref one = stolen[soulClass][i];
        EntityRef target;
        final switch (one.at)
        {
        case Steal.self: target = me.self; break;
        case Steal.victim: target = me.victim; break;
        case Steal.random: target = me.selectTarget(Pick.random, PickFilter.player); break;
        case Steal.notVictim: target = me.selectTarget(Pick.random, PickFilter.player | PickFilter.notVictim); break;
        case Steal.friendly: target = mostHurt(me); break;
        }
        if (target)
            me.castSpell(one.spell, target);
        steps.after(cast(Step)(Step.steal0 + i), one.every.msecs);
    }

    /// The most hurt of his own within 50 yards, he too.
    private EntityRef mostHurt(ref CreatureContext me)
    {
        EntityRef best = me.self;
        uint lowest = me.healthPercentOf(me.self);
        foreach (entry; 24_240 .. 24_248)
        {
            EntityRef[2] found;
            foreach (one; found[0 .. me.creaturesNearby(entry, 50, found[])])
                if (me.healthPercentOf(one) < lowest)
                {
                    lowest = me.healthPercentOf(one);
                    best = one;
                }
        }
        return best;
    }
}

// Zul'jin ------------------------------------------------------------------------------------------------------------

private enum uint featherVortex = 24_136, energyStorm = 43_983, zapVortex = 42_577, zapPlayer = 43_137;

/// Energy Storm asks the nearest Feather Vortex to zap a player when their mana spell finishes.
@spell("spell_zuljin_energy_storm") @tbcSpellIds(energyStorm)
struct EnergyStorm
{
    void on(ref SpellContext s, const ref AuraProcced e)
    {
        if (s.spellIs(e.spell, SpellTrait.costsMana) && s.spellIs(e.spell, SpellTrait.costs))
            s.castProc(zapVortex, e.target);
        else
            s.refuse();
    }
}

@spell("spell_zuljin_zap") @tbcSpellIds(zapVortex)
struct Zap
{
    void on(ref SpellContext s, const ref EffectHit e)
    {
        if (e.target.entry == featherVortex && e.caster.isPlayer)
            s.castSpell(e.target, zapPlayer, e.caster, triggered: false);
        s.consume();
    }
}

/// His shapes after the troll: their spells, his words, his emote, the spirit he drains.
private struct Shape
{
    uint spell, words, emote, spirit;
}

private immutable Shape[5] shapes = [Shape.init,
    Shape(42_594, 23_175, 22_410, 23_878), // bear
    Shape(42_606, 23_176, 22_432, 23_880), // eagle
    Shape(42_607, 23_177, 22_433, 23_877), // lynx
    Shape(42_608, 23_178, 22_435, 23_879), // dragonhawk
];
private immutable Location zuljinMiddle = Location(120.172f, 706.444f, 45.11137f);

@creature("boss_zuljin")
struct Zuljin
{
    enum Phase : ubyte { troll, bear, eagle, lynx, dragonhawk }
    Phases!Phase phase;
    static immutable Ability[] abilities = [
        { label: "whirlwind", spell: 17_207, aim: Aim.self, first: span(7000), every: span(15_000, 20_000),
          phases: inPhases(Phase.troll), when: check("fighting") },
        { label: "grievousThrow", spell: 43_093, aim: Aim.randomPlayer, first: span(8000), every: span(10_000),
          phases: inPhases(Phase.troll), when: check("fighting") },
        { label: "creepingParalysis", spell: 43_095, aim: Aim.self, first: span(0), every: span(27_000),
          phases: inPhases(Phase.bear), when: check("fighting") },
        { label: "overpower", spell: 43_456, aim: Aim.victim, first: span(5000), every: span(12_000, 16_000),
          phases: inPhases(Phase.bear), when: check("fighting") },
        { label: "clawRage", spell: 42_583, aim: Aim.randomPlayerNotVictim, first: span(5000),
          every: span(15_000, 20_000), phases: inPhases(Phase.lynx), when: check("fighting") },
        { label: "lynxRush", spell: 43_152, aim: Aim.self, first: span(15_000), every: span(20_000, 25_000),
          phases: inPhases(Phase.lynx), when: check("fighting") },
        { label: "flameWhirl", spell: 43_213, aim: Aim.self, first: span(7000), every: span(15_000),
          phases: inPhases(Phase.dragonhawk), when: check("fighting") },
        { label: "pillarOfFire", spell: 43_216, aim: Aim.randomPlayer, first: span(7000), every: span(10_000),
          phases: inPhases(Phase.dragonhawk), when: check("fighting") },
        { label: "flameBreath", spell: 43_215, aim: Aim.victim, first: span(15_000), every: span(15_000),
          phases: inPhases(Phase.dragonhawk), when: check("fighting") },
    ];
    Abilities!abilities casts;
    ubyte nextAt = 80; // the health he changes at next
    bool changing;
    ubyte rushes;
    EntityRef[4] vortices;
    // own timers: his shape three seconds after the spirit's essence; Lynx Rush's charges; a look at his terrace.
    enum Step : ubyte { shape, rush, leash }
    Schedule!Step steps;

    bool fighting(ref CreatureContext me) { return !changing; }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.say(-1_568_057); // "Nobody badduh dan me!"
        steps.after(Step.leash, 1.seconds);
    }

    void on(ref CreatureContext me, const ref Reset e)
    {
        nextAt = 80;
        changing = false;
        me.unitFlags(UnitFlag.stunned, set: false);
        me.restoreEquipment();
        me.combatMovement(on: true);
        me.melee(on: true);
        dropVortices(me);
        foreach (shape; shapes[1 .. $])
            if (const spirit = me.creatureNearby(shape.spirit, 100))
                me.removeAura(spirit, 42_520);
        steps.clear();
    }

    private void dropVortices(ref CreatureContext me)
    {
        me.removeAura(me.self, energyStorm);
        EntityRef[8] found;
        foreach (one; found[0 .. me.creaturesNearby(featherVortex, 150, found[])])
            me.despawn(one);
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            me.sayText(me.random(2) ? 23_182 : 23_181); // "Da Amani di chuka!", "Lot more going to fall like you."
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        me.sayText(23_183); // "Mebbe me fall... but da Amani empire... never going to die."
        me.castSelf(42_567, triggered: true); // Cosmetic Incinerate Blue: at the spirits
        foreach (shape; shapes[1 .. $])
            if (const spirit = me.creatureNearby(shape.spirit, 100))
            {
                me.sayAs(spirit, 23_604); // "%s shimmers and begins to fade away..."
                me.removeAura(spirit, 42_520);
            }
        dropVortices(me);
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (changing || phase == Phase.dragonhawk || e.after >= nextAt)
            return;
        if (me.hasAura(me.self, 43_152) || me.hasAura(me.self, 43_149)) // in Lynx Rush or Claw Rage
            return;
        change(me);
    }

    /// To the middle for the next spirit (his words), the shape he had gone.
    private void change(ref CreatureContext me)
    {
        changing = true;
        nextAt -= 20;
        if (phase == Phase.eagle)
        {
            dropVortices(me);
            me.unitFlags(UnitFlag.stunned, set: false);
        }
        me.combatMovement(on: false);
        me.melee(on: false);
        me.sayText(shapes[phase.now + 1].words);
        if (phase != Phase.troll)
        {
            me.removeAura(me.self, shapes[phase.now].spell);
            if (const spirit = me.creatureNearby(shapes[phase.now].spirit, 100))
            {
                me.interrupt(spirit);
                me.castAs(spirit, 42_520, spirit, triggered: true); // Spirit Drained
            }
        }
        me.moveNow(zuljinMiddle, 1, run: true);
    }

    void on(ref CreatureContext me, const ref MovementDone e)
    {
        if (e.point != 1 || !changing)
            return;
        phase.go(this, me, cast(Phase)(phase.now + 1));
        if (const spirit = me.creatureNearby(shapes[phase.now].spirit, 100))
        {
            me.face(spirit);
            me.castAs(spirit, 42_542, me.self, triggered: true); // Spirit Drain
        }
        else
            steps.after(Step.shape, 3.seconds);
    }

    void on(ref CreatureContext me, const ref SpellHit e)
    {
        if (e.spell == 42_542 && changing) // the spirit's essence
        {
            me.sayText(shapes[phase.now].emote);
            steps.after(Step.shape, 3.seconds);
        }
    }

    /// His new shape, and to it.
    private void takeShape(ref CreatureContext me)
    {
        me.castSelf(shapes[phase.now].spell, triggered: true);
        if (phase == Phase.eagle)
        {
            me.castSelf(energyStorm, triggered: true);
            Location at;
            me.locationOf(me.self, at);
            foreach (i, ref one; vortices) // Summon Cyclone: four Feather Vortices about him
            {
                import std.math : cos, sin;

                one = me.summon(featherVortex, Location(at.x + 5 * cos(i * 1.5708f), at.y + 5 * sin(i * 1.5708f),
                    at.z));
            }
            me.unitFlags(UnitFlag.stunned);
        }
        else
        {
            me.combatMovement(on: true);
            me.melee(on: true);
            if (phase == Phase.bear)
                me.equip(0);
        }
        me.resetThreat();
        changing = false;
    }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell == 43_152) // Lynx Rush: ten charges in all
        {
            rushes = 0;
            steps.after(Step.rush, 1200.msecs);
        }
    }

    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.shape: return takeShape(me);
        case Step.rush:
            if (const who = me.selectTarget(Pick.random, PickFilter.player))
                me.castSpell(43_153, who, triggered: true); // Lynx Rush (a charge)
            if (++rushes < 9)
                return cast(void) steps.after(Step.rush, 1200.msecs);
            me.removeAura(me.self, 43_152);
            break;
        case Step.leash:
            Location at;
            if (me.locationOf(me.self, at) && at.y > 734)
                return me.evade();
            steps.after(Step.leash, 1.seconds);
            break;
        }
    }
}

@creature("npc_feather_vortex")
struct FeatherVortex
{
    // own timers: its cyclone 1.5 seconds after it comes; a new player at random every four seconds.
    enum Step : ubyte { cyclone, chase }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.melee(on: false);
        me.castSelf(24_780, triggered: true); // Dream Fog
        me.zoneCombat();
        steps.after(Step.cyclone, 1500.msecs);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (step == Step.cyclone)
        {
            me.castSelf(43_119, triggered: true); // Cyclone Visual
            me.castSelf(43_120, triggered: true); // Cyclone
            me.castSelf(43_457, triggered: true); // Ball of Energy
        }
        if (const who = me.selectTarget(Pick.random, PickFilter.player))
        {
            me.resetThreat();
            me.addThreat(who, 1_000_000);
            me.attack(who);
        }
        steps.after(Step.chase, 4.seconds);
    }
}

@creature("npc_column_of_fire")
struct ColumnOfFire
{
    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.combatMovement(on: false);
        me.reactState(Reaction.passive);
        me.castSelf(43_218, triggered: true); // Pillar of Fire (its burning)
        me.castSelf(40_031, triggered: true); // Birth
    }
}
