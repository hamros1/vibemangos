/// Karazhan's middle floors: the Curator (the Menagerie), Terestian Illhoof (the Repository) and the Shade of Aran
/// (the Guardian's Library).
///
/// Facts from CMaNGOS-tbc's `boss_curator`, `boss_terestian_illhoof` and `boss_shade_of_aran`, checked against
/// OregonCore's, and 2.4.3's Spell.dbc (each spell below is there, and in 3.3.5a's). Their helpers' own behaviour is
/// the DB's event AI (the flares turn on the room a second after they come, the Fiendish Portal calls an imp every
/// five seconds, Kil'rek casts Broken Pact on his master as he dies); Terestian's Sacrifice and Shadow Bolt are his
/// spell list's (1568801).
/// - The Curator: an Astral Flare every 11 seconds (a line one time in two), Hateful Bolt at the second on his
///   threat list every 15 seconds, Evocation when his mana is spent, Arcane Infusion below 15% (no more flares,
///   Hateful Bolt every 7 seconds), Astral Deconstruction after ten minutes.
/// - Terestian: Kil'rek beside him; Kil'rek dead, he takes Broken Pact and Kil'rek comes back 45 seconds later.
///   Sacrifice chains a player (the Demon Chains); breaking the chains frees the player, the Sacrifice's end takes
///   the chains. His two Fiendish Portals at 10 seconds, Berserk after ten minutes.
/// - Aran: Frostbolt, Fireball and Arcane Missiles at random players, Counterspell and Chains of Ice; every 30
///   seconds he blinks to the room's middle for one of three great spells, never the same twice in a row: Flame
///   Wreath, a Blizzard circling the room, or a Massive Magnetic Pull, Mass Slow and Arcane Explosion. Below 20% mana,
///   once, he polymorphs the room, conjures water and drinks (hit while drinking, a mana potion instead), then
///   stands with a Pyroblast. Below 40% health, his water elementals; after twelve minutes, his shadow joins in.
///
/// Approximations: the Curator's Summon Astral Flare (30236-30241) is a CMaNGOS server-side spell in neither client,
/// so he places the flares himself, each costing him a tenth of his mana as CMaNGOS's spell does; Aran's line for a
/// player with Atiesh is left out, and his shadow is the one Teleport Center the DB has.
module dmangos.content.karazhanlibrary;

import core.time : Duration;
import dmangos.scripting;

enum Tag aranTimeOver = tag!"karazhan.aran_time_over", kilrekDied = tag!"karazhan.kilrek_died",
    chainsBroken = tag!"karazhan.chains_broken";

enum : uint
{
    kilrek = 17_229, demonChains = 17_248, waterElemental = 17_167, teleportCenter = 17_176, shadowOfAran = 18_254,
    blizzardMover = 17_161,
}
/// The four Astral Flares (each corner's, in CMaNGOS's spells).
immutable uint[4] astralFlares = [17_096, 19_781, 19_782, 19_783];

private enum uint manaPercent = 13, below = 3; // `unitTest`'s variable and comparison

// ---------------------------------------------------------------------------------------------------------------
// The Curator
// ---------------------------------------------------------------------------------------------------------------

@creature("boss_curator")
struct Curator
{
    static immutable Ability[] abilities = [
        { label: "bolt", spell: 30_383, aim: Aim.secondThreat, first: span(15_000), every: span(15_000),
          when: check("calm") },
        { label: "infusedBolt", spell: 30_383, aim: Aim.secondThreat, first: span(7000), every: span(7000),
          when: check("infused") },
        { label: "infusion", spell: 30_403, aim: Aim.self, when: healthBelow(15), say: 15_060 },
        { label: "deconstruction", spell: 30_407, aim: Aim.self, first: span(600_000) },
    ];
    Abilities!abilities casts;
    // own timers: the flares (their spells are in neither client, so no ability can cast them).
    enum Step : ubyte { flare }
    Schedule!Step steps;
    bool infusedNow;
    int purse = -1; /// his mana since his last Evocation (-1: as he has it)

    bool calm(ref CreatureContext me) { return !infusedNow; }
    bool infused(ref CreatureContext me) { return infusedNow; }

    void on(ref CreatureContext me, const ref Reset e)
    {
        infusedNow = false;
        purse = -1;
        steps.clear();
    }
    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.sayText(15_055); // "The Menagerie is for guests only."
        steps.after(Step.flare, 11.seconds);
    }
    void on(ref CreatureContext me, Step step)
    {
        if (infusedNow)
            return;
        // His mana in the fight comes back by Evocation alone: ten flares, then Evocation, about every 110 seconds
        // (2.x guides), whatever a caster's own regeneration would give back between them.
        const most = me.maxPower(me.self, Power.mana), cost = most / 10;
        if (purse < 0)
            purse = me.power(me.self, Power.mana);
        const mana = purse;
        if (most > 0 && mana < cost) // his mana spent: "supposed to happen right away not on next oom" (CMaNGOS)
        {
            purse = -1; // (full again after it)
            if (me.castSelf(30_254) == ActionResult.ok) // Evocation (20 seconds)
            {
                me.sayText(15_059);
                steps.after(Step.flare, 20.seconds);
                return;
            }
        }
        static immutable float[2][4] corners = [[6, 6], [6, -6], [-6, 6], [-6, -6]];
        const corner = me.random(4);
        auto at = me.location;
        at.x += corners[corner][0];
        at.y += corners[corner][1];
        if (const flare = me.summon(astralFlares[corner], at))
        {
            if (most > 0)
            {
                purse = mana - cost; // the flare's cost
                me.setPower(me.self, Power.mana, purse);
            }
            if (me.random(2))
                me.sayText(me.random(2) ? 15_337 : 15_338);
            me.castAs(flare, 30_234, flare, triggered: true); // Astral Flare Passive
            me.castAs(flare, 30_237, flare, triggered: true); // its visual
            if (const victim = me.selectTarget(Pick.random, PickFilter.player))
                me.attack(flare, victim);
        }
        steps.after(Step.flare, 11.seconds);
    }
    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell == 30_403) // Arcane Infusion
            infusedNow = true;
    }
    void on(ref CreatureContext me, const ref KilledUnit e) { me.sayText(me.random(2) ? 15_335 : 15_336); }
    void on(ref CreatureContext me, const ref Died e) { me.sayText(15_057); }
}

// ---------------------------------------------------------------------------------------------------------------
// Terestian Illhoof
// ---------------------------------------------------------------------------------------------------------------

@creature("boss_terestian_illhoof")
struct Terestian
{
    static immutable Ability[] abilities = [
        { label: "portal", spell: 30_171, aim: Aim.self, first: span(10_000) },
        { label: "berserk", spell: 32_965, aim: Aim.self, first: span(600_000) },
    ];
    Abilities!abilities casts;
    // own timers: Kil'rek's return after his death (no cast of the script's choosing).
    enum Step : ubyte { kilrekBack }
    Schedule!Step steps;
    EntityRef sacrificed;

    void on(ref CreatureContext me, const ref Reset e)
    {
        steps.clear(); // (a wipe brings Kil'rek back: the dungeon's script)
        sacrificed = EntityRef.init;
        if (!me.creatureNearby(kilrek, 60))
            me.castSelf(30_066);
    }
    void on(ref CreatureContext me, const ref EnteredCombat e) { me.sayText(15_141); }
    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        switch (e.spell)
        {
        case 30_115: // Sacrifice: the chains that hold the player
            sacrificed = e.target;
            me.castSelf(30_120, triggered: true);
            me.sayText(me.random(2) ? 15_147 : 15_148);
            break;
        case 30_171: // the first portal, and the second at once
            me.sayText(me.random(2) ? 15_150 : 15_151);
            me.castSelf(30_179, triggered: true);
            break;
        default:
            break;
        }
    }
    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == kilrekDied)
            steps.after(Step.kilrekBack, 45.seconds);
        else if (e.id == chainsBroken && sacrificed)
        {
            me.removeAura(sacrificed, 30_115);
            sacrificed = EntityRef.init;
        }
    }
    void on(ref CreatureContext me, Step step)
    {
        me.castSelf(30_066, triggered: true); // Summon Imp: Kil'rek
        me.removeAura(me.self, 30_065);         // Broken Pact
    }
    void on(ref CreatureContext me, const ref KilledUnit e) { me.sayText(me.random(2) ? 15_145 : 15_146); }
    void on(ref CreatureContext me, const ref Died e) { me.sayText(15_137); }
}

/// Sacrifice (30115) ends: the chains that held the player go.
@spell("spell_sacrifice") @spellIds(30_115)
struct Sacrifice
{
    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (const chains = it.creatureNearby(e.caster, demonChains, 100))
            it.despawn(chains);
    }
}

// ---------------------------------------------------------------------------------------------------------------
// The Shade of Aran
// ---------------------------------------------------------------------------------------------------------------

@creature("boss_shade_of_aran")
struct ShadeOfAran
{
    static immutable Ability[] abilities = [
        { label: "frostbolt", spell: 29_954, aim: Aim.randomPlayer, every: span(3000, 6000), when: check("free") },
        { label: "fireball", spell: 29_953, aim: Aim.randomPlayer, first: span(1500), every: span(3000, 6000),
          when: check("free") },
        { label: "missiles", spell: 29_955, aim: Aim.randomPlayer, first: span(3000), every: span(7000, 10_000),
          when: check("free") },
        { label: "counterspell", spell: 29_961, aim: Aim.self, first: span(5000), every: span(5000, 20_000),
          when: check("free") },
        { label: "chains", spell: 29_991, aim: Aim.randomPlayer, first: span(10_000), every: span(5000, 20_000),
          when: check("free") },
        { label: "polymorph", spell: 29_963, aim: Aim.self, when: check("thirsty"), say: 13_514 },
        { label: "potion", spell: 32_453, aim: Aim.self, every: span(10_000), when: check("dry") },
    ];
    Abilities!abilities casts;
    // own timers: his great spell each 30 seconds (one of three, a blink first), his drinking's stages and the
    // twelve minutes before his shadow comes (sequences of casts no single ability is).
    enum Step : ubyte { great, water, drink, stand, pyroblast, timeOver }
    Schedule!Step steps;
    ubyte lastGreat = 3;
    bool drinking, sipping, elementals;

    bool free(ref CreatureContext me) { return !drinking; }
    bool thirsty(ref CreatureContext me) { return !drinking && me.unitTest(me.self, manaPercent, below, 20); }
    bool dry(ref CreatureContext me) { return me.unitTest(me.self, manaPercent, below, 3); }

    void on(ref CreatureContext me, const ref Reset e)
    {
        drinking = sipping = elementals = false;
        lastGreat = 3;
        steps.clear();
        me.combatMovement(on: true);
        me.melee(on: true);
        me.standState(StandState.stand);
    }
    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        static immutable uint[3] lines = [13_529, 15_353, 13_530];
        me.sayText(lines[me.random(3)]);
        steps.after(Step.great, (5000 + me.random(5000)).msecs);
        steps.after(Step.timeOver, 720.seconds);
    }
    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (elementals || !e.crossed(40))
            return;
        elementals = true;
        foreach (summon; [29_962u, 37_051, 37_052, 37_053])
            me.castSelf(summon, triggered: true);
        me.sayText(13_513); // "I'm not finished yet! ..."
    }
    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell != 29_963) // Mass Polymorph: he drinks
            return;
        drinking = true;
        me.castSelf(29_970, triggered: true); // Dispel Blizzard
        me.combatMovement(on: false);
        me.melee(on: false);
        steps.after(Step.water, 2.seconds);
    }
    void on(ref CreatureContext me, const ref AuraRemoved e)
    {
        if (e.spell != 30_024 || !sipping) // his Drink broken: a mana potion instead
            return;
        sipping = false;
        me.castSelf(32_453, triggered: true);
        me.standState(StandState.stand);
        steps.cancel(Step.stand);
        steps.after(Step.pyroblast, 1.seconds);
    }
    void on(ref CreatureContext me, Step step)
    {
        final switch (step)
        {
        case Step.great:
            return greatSpell(me);
        case Step.water:
            me.castSelf(29_975); // Conjure Water
            steps.after(Step.drink, 2.seconds);
            return;
        case Step.drink:
            me.castSelf(30_024); // Drink
            me.standState(StandState.sit);
            sipping = true;
            steps.after(Step.stand, 5.seconds);
            return;
        case Step.stand:
            sipping = false;
            me.removeAura(me.self, 30_024);
            me.standState(StandState.stand);
            steps.after(Step.pyroblast, 1.seconds);
            return;
        case Step.pyroblast:
            me.castSelf(29_978); // Pyroblast
            drinking = false;
            me.combatMovement(on: true);
            me.melee(on: true);
            return;
        case Step.timeOver:
            me.sayText(13_569); // "You've wasted enough of my time..."
            me.signalDungeon(aranTimeOver);
            return;
        }
    }
    /// A blink to the middle, then a great spell other than the last.
    private void greatSpell(ref CreatureContext me)
    {
        steps.after(Step.great, 30.seconds);
        if (drinking)
            return;
        ubyte which = cast(ubyte) me.random(3);
        if (which == lastGreat)
            which = cast(ubyte)((which + 1 + me.random(2)) % 3);
        lastGreat = which;
        me.interrupt(); // (a bolt half cast gives way)
        me.castSelf(29_967, triggered: true); // Blink
        switch (which)
        {
        case 0:
            if (me.castSelf(30_004) == ActionResult.ok) // Flame Wreath
                me.sayText(me.random(2) ? 13_519 : 13_520);
            break;
        case 1:
            if (me.castSelf(29_969) == ActionResult.ok) // Summon Blizzard
                me.sayText(me.random(2) ? 13_522 : 13_523);
            break;
        default:
            me.castSelf(29_979, triggered: true); // Massive Magnetic Pull
            me.sayText(me.random(2) ? 13_517 : 13_518);
            me.castSelf(30_035, triggered: true); // Mass Slow
            if (me.castSelf(29_973) == ActionResult.ok) // Arcane Explosion
                me.sayText(13_515);
            break;
        }
    }
    void on(ref CreatureContext me, const ref KilledUnit e) { me.sayText(me.random(2) ? 13_526 : 13_527); }
    void on(ref CreatureContext me, const ref Died e) { me.sayText(15_345); }
}

/// Summon Blizzard (29969) on the Blizzard that circles the room: it casts the Circular Blizzard.
@spell("spell_summon_blizzard") @spellIds(29_969)
struct SummonBlizzard
{
    void on(ref SpellContext it, const ref EffectHit e) { it.castSpell(e.target, 29_952, EntityRef.init); }
}

/// Dispel Blizzard (29970): the Circular Blizzard stops.
@spell("spell_dispel_blizzard") @spellIds(29_970)
struct DispelBlizzard
{
    void on(ref SpellContext it, const ref EffectHit e) { it.removeAura(e.target, 29_952); }
}

/// Massive Magnetic Pull (29979): each one hit is pulled to Aran (Magnetic Pull, 30010).
@spell("spell_massive_magnetic_pull") @spellIds(29_979)
struct MassiveMagneticPull
{
    void on(ref SpellContext it, const ref EffectHit e) { it.castSpell(e.caster, 30_010, e.target); }
}

/// Flame Wreath (30004): each player hit stands in a wreath (29946).
@spell("spell_flame_wreath") @spellIds(30_004)
struct FlameWreath
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.target.isPlayer)
            it.castSpell(e.caster, 29_946, e.target);
    }
}

/// The wreath's Explosion (29949): the wreath that went off is gone.
@spell("spell_flame_wreath_explosion") @spellIds(29_949)
struct FlameWreathExplosion
{
    void on(ref SpellContext it, const ref EffectHit e) { it.removeAura(e.caster, 29_947); }
}
