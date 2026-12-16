/// Magisters' Terrace: Priestess Delrissa and four of her eight companions.
///
/// Facts from CMaNGOS-tbc's `boss_priestess_delrissa` (her timers, her companions' and their lines) and 2.4.3's
/// Spell.dbc (each spell cast below is there, and each line in `script_text`).
/// - Delrissa: Flash Heal at the most hurt of her side (a quarter down), Renew, Power Word: Shield, Shadow Word: Pain
/// at
///   a player, Dispel Magic, Psychic Scream when one is near. Four of the eight at her side, the same four for her
///   life, back at her side after a wipe. Her words as a player dies and as each companion dies; she cannot die
///   before all four: brought down, she lies feigning death till the last falls.
/// - All of them: their foes' threat shuffled every ten seconds; on heroic Medallion of Immunity out of a stun, fear,
///   polymorph or root each minute. Each companion drinks a Healing Potion at 20%.
/// - Kagani Nightstrike (rogue): Gouge, Kick, Vanish at half (then a caster), Eviscerate, Backstab, Kidney Shot.
///   Ellrys Duskhallow (warlock, at range): Immolate, Shadow Bolt, Seed of Corruption, Curse of Agony, Fear, Death
///   Coil, her imp Fizzle. Eramas Brightblaze (monk): Knockdown, Snap Kick. Yazzai (mage, at range): Polymorph, Frost
///   Nova, Ice Block at half, Blizzard, Ice Lance after Frost Nova, Cone of Cold, Frostbolt, Blink. Warlord Salaris
///   (warrior): Intercept, Disarm, Piercing Howl, Frightening Shout, Hamstring, Mortal Strike, Battle Shout. Garaxxas
///   (hunter, at range): Aimed Shot, Shoot, Concussive Shot, Multi-Shot, Wing Clip, Freezing Trap, his pet Sliver.
///   Apoko (shaman): Earthbind, Fire Nova and Windfury Totems, War Stomp, Purge, Healing Wave, Frost Shock. Zelfan
///   (engineer): Goblin Dragon Gun, Rocket Launch, Recombobulate, High Explosive Sheep, Fel Iron Bomb.
/// (Done in the script, as this world has it not: her death after the last companion's (3617, which 2.4.3 has not);
/// Yazzai's Ice Block, which CMaNGOS-tbc never arms.)
module dmangos.content.magistersdelrissa;

import dmangos.scripting;
import dmangos.content.magistersterrace : delrissa;

enum : uint
{
    kagani = 24_557, ellrys = 24_558, eramas = 24_554, yazzai = 24_561, salaris = 24_559, garaxxas = 24_555,
    apoko = 24_553,
    zelfan = 24_556, sliver = 24_552, fizzle = 24_656,
}
private immutable uint[8] companions = [kagani, ellrys, eramas, yazzai, salaris, garaxxas, apoko, zelfan];
private immutable Location[4] slots = [Location(123.77f, 17.6007f, -19.921f, 4.98f),
    Location(131.731f, 15.0827f, -19.921f, 4.98f), Location(121.563f, 15.6213f, -19.921f, 4.98f),
    Location(129.988f, 17.2355f, -19.921f, 4.98f)];

enum Tag playerSlain = tag!"mgt.player_slain"; /// a companion killed a player (to Delrissa)

/// Each side's foes' threat shuffled: each a random share (CMaNGOS-tbc's `priestess_commonAI` retarget).
private void shuffleThreat(ref CreatureContext me)
{
    EntityRef[40] fighting;
    const count = me.threatList(fighting[]);
    if (count < 2)
        return;
    me.resetThreat();
    foreach (i, who; fighting[0 .. count])
        if (who.isPlayer)
            me.addThreat(who, 1 + me.random(cast(uint)(i + 1) * 100_000));
}

/// Held: stunned, feared, polymorphed or rooted (Medallion of Immunity's use).
private bool held(ref CreatureContext me)
{
    static immutable uint[4] types = [12, 7, 5, 26]; // stun, fear, confuse, root
    foreach (type; types)
        if (me.hasAuraType(me.self, type))
            return true;
    return false;
}

/// The common steps: the shuffle, and on heroic the medallion. `true` if `step` was one of them.
private bool commonStep(S)(ref CreatureContext me, ref Schedule!S steps, S step)
{
    if (step == S.shuffle)
    {
        shuffleThreat(me);
        steps.after(S.shuffle, 10.seconds);
        return true;
    }
    if (step == S.medallion)
    {
        const caught = held(me); // (asked once: the medallion frees it)
        if (caught)
            me.castSelf(46_227, triggered: true); // Medallion of Immunity
        steps.after(S.medallion, caught ? 60.seconds : 1.seconds);
        return true;
    }
    return false;
}

private void commonEngaged(S)(ref CreatureContext me, ref Schedule!S steps)
{
    steps.after(S.shuffle, 5.seconds);
    if (me.heroic)
        steps.after(S.medallion, 1.seconds);
}

// Priestess Delrissa ------------------------------------------------------------------------------------------------

@creature("boss_priestess_delrissa")
struct Delrissa
{
    static immutable Ability[] abilities = [
        { label: "shadowWordPain", spell: 14_032, heroicSpell: 15_654, aim: Aim.randomPlayer, first: span(1000, 2000),
          every: span(5000, 14_000) },
        { label: "dispel", spell: 27_609, aim: Aim.topThreat, first: span(0, 1000), every: span(2000, 4000) },
        { label: "scream", spell: 27_610, aim: Aim.self, first: span(30_000, 32_000), every: span(30_000, 32_000),
          when: check("near") },
    ];
    Abilities!abilities casts;
    // own timers: her heals at her side (no ability's aim is a friend); the shuffle; the medallion on heroic.
    enum Step : ubyte { heal, renew, shield, shuffle, medallion }
    Schedule!Step steps;
    uint[4] chosen; // her four, for her life
    EntityRef[4] side;
    ubyte companionsDead, playersDead;
    bool feigning;

    private void reset(ref CreatureContext me)
    {
        me.spellList(uint.max);
        steps.clear();
        companionsDead = playersDead = 0;
        feigning = false;
        me.deathPrevention(on: true);
        me.unitFlags(UnitFlag.uninteractible, set: false);
        me.removeAura(me.self, 29_266);
        me.reactState(Reaction.aggressive);
        me.combatMovement(on: true);
        me.melee(on: true);
        summonSide(me);
    }
    void on(ref CreatureContext me, const ref Spawned e) { reset(me); }
    void on(ref CreatureContext me, const ref Reset e) { reset(me); }

    /// Four of the eight at her side: chosen once, each one not here summoned again at its place.
    private void summonSide(ref CreatureContext me)
    {
        if (!chosen[0])
        {
            uint[8] pool = companions;
            foreach (i; 0 .. 4)
            {
                const pick = i + me.random(cast(uint)(8 - i));
                chosen[i] = pool[pick];
                pool[pick] = pool[i];
            }
        }
        foreach (i; 0 .. 4)
            if (!side[i] || !me.alive(side[i]))
                side[i] = me.summon(chosen[i], slots[i]);
    }

    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        me.say(-1_585_012); // "Annihilate them."
        steps.after(Step.heal, 0.seconds);
        steps.after(Step.renew, 0.seconds);
        steps.after(Step.shield, 0.seconds);
        commonEngaged(me, steps);
    }

    /// A player within Psychic Scream's reach (8 yards).
    bool near(ref CreatureContext me)
    {
        const who = me.selectTarget(Pick.nearest, PickFilter.player);
        return who && me.distanceTo(who) <= 8;
    }

    /// The most hurt of her side within 40 yards, missing at least `missing` percent.
    private EntityRef hurt(ref CreatureContext me, uint missing)
    {
        EntityRef best;
        uint lowest = 101 - missing;
        foreach (who; side[] ~ me.self)
            if (who && me.alive(who) && (who == me.self || me.distanceTo(who) <= 40))
                if (const percent = me.healthPercentOf(who))
                    if (percent < lowest)
                    {
                        lowest = percent;
                        best = who;
                    }
        return best;
    }

    void on(ref CreatureContext me, Step step)
    {
        if (!me.inCombat || feigning || commonStep(me, steps, step))
            return;
        static immutable uint[3] heals = [17_843, 44_174, 44_175]; // Flash Heal, Renew, Power Word: Shield
        static immutable uint[3] heroicHeals = [17_843, 46_192, 46_193];
        static immutable uint[3] missing = [25, 5, 1];
        static immutable uint[2][3] every = [[2000, 4000], [15_000, 17_000], [15_000, 19_000]];
        const i = step == Step.heal ? 0 : step == Step.renew ? 1 : 2;
        const who = me.casting ? EntityRef.init : hurt(me, missing[i]);
        if (who && me.castSpell(me.heroic ? heroicHeals[i] : heals[i], who) == ActionResult.ok)
            steps.after(step, (every[i][0] + me.random(every[i][1] - every[i][0] + 1)).msecs);
        else
            steps.after(step, 1.seconds);
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        if (feigning || ulong(e.amount) + 1 < me.healthOf(me.self))
            return;
        if (companionsDead >= 4)
            return me.deathPrevention(on: false); // (her last: this blow kills her)
        feigning = true; // till the last of her four falls
        me.interrupt();
        me.castSelf(29_266, triggered: true); // Permanent Feign Death
        me.unitFlags(UnitFlag.uninteractible);
        me.reactState(Reaction.passive);
        me.combatMovement(on: false);
        me.melee(on: false);
    }

    void on(ref CreatureContext me, const ref SummonedDied e)
    {
        foreach (one; side)
            if (one == e.summoned)
            {
                ++companionsDead;
                if (!feigning) // "Oh, the horror!", "Well aren't you lucky?", "Now I'm getting annoyed.", ...
                    me.say(-1_585_012 - companionsDead);
                if (companionsDead >= 4 && feigning)
                {
                    me.deathPrevention(on: false);
                    me.die();
                }
                return;
            }
    }

    void on(ref CreatureContext me, const ref KilledUnit e)
    {
        if (e.victim.isPlayer)
            playerDied(me);
    }
    void on(ref CreatureContext me, const ref Signal e)
    {
        if (e.id == playerSlain)
            playerDied(me);
    }
    private void playerDied(ref CreatureContext me)
    {
        me.say(-1_585_017 - playersDead); // "I call that a good start.", ... "It's been a kick, really."
        playersDead = (playersDead + 1) % 5;
    }

    void on(ref CreatureContext me, const ref Died e)
    {
        me.say(-1_585_022); // "Not what I had... planned."
        me.unitFlags(UnitFlag.uninteractible, set: false);
    }
}

/// A companion's common ways: its potion at 20%, its kills told to Delrissa.
private void companionDamaged(ref CreatureContext me, const ref Damaged e, ref bool potion)
{
    if (!potion && e.crossed(20))
    {
        potion = true;
        me.castSelf(15_503, triggered: true); // Drink Healing Potion
    }
}

private void companionKilled(ref CreatureContext me, const ref KilledUnit e)
{
    if (e.victim.isPlayer)
        if (const her = me.creatureNearby(delrissa, 100))
            me.signal(her, playerSlain);
}

/// Her side within 40 yards: Delrissa and her companions (their heals and Recombobulate).
private size_t sideOf(ref CreatureContext me, EntityRef[] into)
{
    size_t count;
    foreach (entry; companions ~ delrissa)
    {
        EntityRef[2] found;
        foreach (one; found[0 .. me.creaturesNearby(entry, 40, found[])])
            if (count < into.length && me.alive(one))
                into[count++] = one;
    }
    if (count < into.length)
        into[count++] = me.self;
    return count;
}

/// A player within `yards`.
private bool playerWithin(ref CreatureContext me, float yards)
{
    const who = me.selectTarget(Pick.nearest, PickFilter.player);
    return who && me.distanceTo(who) <= yards;
}

// The companions ----------------------------------------------------------------------------------------------------

@creature("npc_kagani_nightstrike")
struct Kagani
{
    static immutable Ability[] abilities = [
        { label: "gouge", spell: 12_540, aim: Aim.victim, first: span(0, 1000), every: span(14_000, 15_000) },
        { label: "kick", spell: 27_613, aim: Aim.victim, first: span(0, 1000), every: span(15_000, 19_000) },
        { label: "eviscerate", spell: 27_611, heroicSpell: 46_189, aim: Aim.victim, first: span(12_000, 13_000),
          every: span(11_000, 15_000) },
        { label: "backstab", spell: 15_657, aim: Aim.victim, first: span(1000, 2000), every: span(6000, 8000) },
        { label: "kidneyShot", spell: 27_615, aim: Aim.victim, first: span(0, 1000), every: span(23_000) },
    ];
    Abilities!abilities casts;
    // own timers: the shuffle; the medallion on heroic; ten seconds unseen after Vanish.
    enum Step : ubyte { shuffle, medallion, vanishEnd }
    Schedule!Step steps;
    bool potion, vanished;

    void on(ref CreatureContext me, const ref Spawned e) { me.spellList(uint.max); }
    void on(ref CreatureContext me, const ref Reset e)
    {
        potion = vanished = false;
        steps.clear();
        me.melee(on: true);
    }
    void on(ref CreatureContext me, const ref EnteredCombat e) { commonEngaged(me, steps); }
    void on(ref CreatureContext me, const ref KilledUnit e) { companionKilled(me, e); }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        companionDamaged(me, e, potion);
        if (!vanished && e.crossed(50))
        {
            vanished = true;
            me.castSelf(44_290, triggered: true); // Vanish
            if (const who = me.selectTarget(Pick.random, PickFilter.player | PickFilter.manaUser)) // then a caster
            {
                me.resetThreat();
                me.addThreat(who, 1000);
                me.attack(who);
            }
            me.melee(on: false);
            steps.after(Step.vanishEnd, 10.seconds);
        }
    }

    void on(ref CreatureContext me, Step step)
    {
        if (!me.inCombat || commonStep(me, steps, step))
            return;
        me.melee(on: true); // (Vanish's end)
    }
}

@creature("npc_ellrys_duskhallow")
struct Ellrys
{
    static immutable Ability[] abilities = [
        { label: "immolate", spell: 44_267, heroicSpell: 46_191, aim: Aim.victim, first: span(8000, 21_000),
          every: span(16_000, 30_000) },
        { label: "shadowBolt", spell: 12_471, heroicSpell: 15_232, aim: Aim.victim, first: span(3000),
          every: span(2400, 3600) },
        { label: "seedOfCorruption", spell: 44_141, aim: Aim.randomPlayer, first: span(1000, 10_000),
          every: span(16_000, 30_000) },
        { label: "curseOfAgony", spell: 14_875, heroicSpell: 46_190, aim: Aim.randomPlayer, first: span(1000, 12_000),
          every: span(9000, 20_000) },
        { label: "fear", spell: 38_595, aim: Aim.randomPlayerNotVictim, first: span(8000, 23_000),
          every: span(18_000, 49_000) },
        { label: "deathCoil", spell: 44_142, aim: Aim.randomPlayer, first: span(8000, 16_000),
          every: span(10_000, 20_000) },
    ];
    Abilities!abilities casts;
    // own timers: the shuffle; the medallion on heroic.
    enum Step : ubyte { shuffle, medallion }
    Schedule!Step steps;
    bool potion;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.spellList(uint.max);
        me.rangedMode(on: true, 25);
        imp(me);
    }
    void on(ref CreatureContext me, const ref Reset e)
    {
        potion = false;
        steps.clear();
        imp(me);
    }
    private void imp(ref CreatureContext me) // Summon Imp: Fizzle, if he is not here
    {
        const him = me.creatureNearby(fizzle, 40);
        if (!him || !me.alive(him))
            me.castSelf(44_163, triggered: true);
    }
    void on(ref CreatureContext me, const ref EnteredCombat e) { commonEngaged(me, steps); }
    void on(ref CreatureContext me, const ref Damaged e) { companionDamaged(me, e, potion); }
    void on(ref CreatureContext me, const ref KilledUnit e) { companionKilled(me, e); }
    void on(ref CreatureContext me, Step step) { if (me.inCombat) commonStep(me, steps, step); }
}

@creature("npc_eramas_brightblaze")
struct Eramas
{
    static immutable Ability[] abilities = [
        { label: "knockdown", spell: 11_428, heroicSpell: 46_183, aim: Aim.victim, first: span(15_000, 16_000),
          every: span(14_000, 18_000) },
        { label: "snapKick", spell: 46_182, aim: Aim.victim, first: span(0, 1000), every: span(12_000, 15_000) },
    ];
    Abilities!abilities casts;
    // own timers: the shuffle; the medallion on heroic.
    enum Step : ubyte { shuffle, medallion }
    Schedule!Step steps;
    bool potion;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.spellList(uint.max);
        me.castSelf(42_459, triggered: true); // Dual Wield
    }
    void on(ref CreatureContext me, const ref Reset e)
    {
        potion = false;
        steps.clear();
        me.castSelf(42_459, triggered: true);
    }
    void on(ref CreatureContext me, const ref EnteredCombat e) { commonEngaged(me, steps); }
    void on(ref CreatureContext me, const ref Damaged e) { companionDamaged(me, e, potion); }
    void on(ref CreatureContext me, const ref KilledUnit e) { companionKilled(me, e); }
    void on(ref CreatureContext me, Step step) { if (me.inCombat) commonStep(me, steps, step); }
}

@creature("npc_yazzai")
struct Yazzai
{
    static immutable Ability[] abilities = [
        { label: "polymorph", spell: 13_323, aim: Aim.randomPlayerNotVictim, first: span(12_000, 22_000),
          every: span(28_000, 44_000) },
        { label: "frostNova", spell: 44_177, aim: Aim.self, first: span(4000, 28_000), every: span(26_000, 34_000),
          when: check("near") },
        { label: "blizzard", spell: 44_178, heroicSpell: 46_195, aim: Aim.randomPlayer, first: span(7000, 8000),
          every: span(13_000, 16_000), when: check("three") },
        { label: "coneOfCold", spell: 12_611, heroicSpell: 38_384, aim: Aim.victim, first: span(1000, 11_000),
          every: span(11_000, 17_000), when: check("near") },
        { label: "frostbolt", spell: 15_043, heroicSpell: 15_530, aim: Aim.victim, first: span(0),
          every: span(2400, 3600) },
        { label: "blink", spell: 14_514, aim: Aim.self, first: span(8000, 24_000), every: span(26_000, 40_000),
          when: check("inReach") },
    ];
    Abilities!abilities casts;
    // own timers: the shuffle; the medallion on heroic; Ice Lance three seconds after Frost Nova.
    enum Step : ubyte { shuffle, medallion, iceLance }
    Schedule!Step steps;
    bool potion, iceBlock;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.spellList(uint.max);
        me.rangedMode(on: true, 25);
    }
    void on(ref CreatureContext me, const ref Reset e)
    {
        potion = iceBlock = false;
        steps.clear();
    }
    void on(ref CreatureContext me, const ref EnteredCombat e) { commonEngaged(me, steps); }
    void on(ref CreatureContext me, const ref KilledUnit e) { companionKilled(me, e); }

    bool near(ref CreatureContext me) { return playerWithin(me, 10); }
    bool inReach(ref CreatureContext me) { return playerWithin(me, 5); }
    bool three(ref CreatureContext me)
    {
        EntityRef[3] fighting;
        return me.threatList(fighting[]) >= 3;
    }

    void on(ref CreatureContext me, const ref Damaged e)
    {
        companionDamaged(me, e, potion);
        if (!iceBlock && e.crossed(50))
        {
            iceBlock = true;
            me.castSelf(27_619, triggered: true); // Ice Block
        }
    }

    void on(ref CreatureContext me, const ref CreatureCastFinished e)
    {
        if (e.spell == 44_177) // Frost Nova
            steps.after(Step.iceLance, 3.seconds);
    }

    void on(ref CreatureContext me, Step step)
    {
        if (!me.inCombat || commonStep(me, steps, step))
            return;
        if (const who = me.selectTarget(Pick.random, PickFilter.player))
            me.castSpell(me.heroic ? 46_194 : 44_176, who); // Ice Lance
    }
}

@creature("npc_warlord_salaris")
struct Salaris
{
    static immutable Ability[] abilities = [
        { label: "intercept", spell: 27_577, aim: Aim.randomPlayerBeyondReach, first: span(500),
          every: span(20_000, 22_000), when: check("noneInReach") },
        { label: "disarm", spell: 27_581, aim: Aim.victim, first: span(4000, 10_000), every: span(60_000, 65_000) },
        { label: "piercingHowl", spell: 23_600, aim: Aim.self, first: span(1000, 5000), every: span(16_000, 24_000),
          when: check("near") },
        { label: "frighteningShout", spell: 19_134, aim: Aim.victim, first: span(6000, 50_000),
          every: span(120_000, 125_000) },
        { label: "hamstring", spell: 27_584, aim: Aim.victim, first: span(3000, 10_000), every: span(4000, 6000) },
        { label: "mortalStrike", spell: 44_268, aim: Aim.victim, first: span(3000, 9000), every: span(6000, 10_000) },
        { label: "battleShout", spell: 27_578, aim: Aim.self, first: span(0), every: span(60_000, 62_000) },
    ];
    Abilities!abilities casts;
    // own timers: the shuffle; the medallion on heroic.
    enum Step : ubyte { shuffle, medallion }
    Schedule!Step steps;
    bool potion;

    void on(ref CreatureContext me, const ref Spawned e) { me.spellList(uint.max); }
    void on(ref CreatureContext me, const ref Reset e)
    {
        potion = false;
        steps.clear();
    }
    bool near(ref CreatureContext me) { return playerWithin(me, 10); }
    bool noneInReach(ref CreatureContext me) { return !playerWithin(me, 5); }
    void on(ref CreatureContext me, const ref EnteredCombat e) { commonEngaged(me, steps); }
    void on(ref CreatureContext me, const ref Damaged e) { companionDamaged(me, e, potion); }
    void on(ref CreatureContext me, const ref KilledUnit e) { companionKilled(me, e); }
    void on(ref CreatureContext me, Step step) { if (me.inCombat) commonStep(me, steps, step); }
}

@creature("npc_garaxxas")
struct Garaxxas
{
    static immutable Ability[] abilities = [
        { label: "aimedShot", spell: 44_271, aim: Aim.randomPlayer, first: span(1000, 2000),
          every: span(15_000, 17_000) },
        { label: "shoot", spell: 15_620, heroicSpell: 22_907, aim: Aim.random, first: span(2500), every: span(2500),
          when: check("apart") },
        { label: "concussiveShot", spell: 27_634, aim: Aim.randomPlayer, first: span(6000, 8000),
          every: span(14_000, 16_000) },
        { label: "multiShot", spell: 31_942, heroicSpell: 44_285, aim: Aim.randomPlayer, first: span(15_000, 30_000),
          every: span(13_000, 17_000) },
        { label: "wingClip", spell: 44_286, aim: Aim.victim, first: span(1000, 2000), every: span(11_000, 12_000),
          when: check("inReach") },
        { label: "freezingTrap", spell: 44_136, aim: Aim.self, first: span(15_000), every: span(15_000, 30_000),
          when: check("inReach") },
    ];
    Abilities!abilities casts;
    // own timers: the shuffle; the medallion on heroic.
    enum Step : ubyte { shuffle, medallion }
    Schedule!Step steps;
    bool potion;

    void on(ref CreatureContext me, const ref Spawned e)
    {
        me.spellList(uint.max);
        me.rangedMode(on: true, 25);
        pet(me);
    }
    void on(ref CreatureContext me, const ref Reset e)
    {
        potion = false;
        steps.clear();
        pet(me);
    }
    private void pet(ref CreatureContext me) // Sliver at his side, if he is not here
    {
        const it = me.creatureNearby(sliver, 40);
        if (it && me.alive(it))
            return;
        Location at;
        me.locationOf(me.self, at);
        me.summon(sliver, Location(at.x + 2, at.y, at.z, at.orientation));
    }
    bool inReach(ref CreatureContext me) { return playerWithin(me, 5); }
    bool apart(ref CreatureContext me) { return !playerWithin(me, 5); }
    void on(ref CreatureContext me, const ref EnteredCombat e) { commonEngaged(me, steps); }
    void on(ref CreatureContext me, const ref Damaged e) { companionDamaged(me, e, potion); }
    void on(ref CreatureContext me, const ref KilledUnit e) { companionKilled(me, e); }
    void on(ref CreatureContext me, Step step) { if (me.inCombat) commonStep(me, steps, step); }
}

@creature("npc_apoko")
struct Apoko
{
    static immutable Ability[] abilities = [
        { label: "earthbindTotem", spell: 15_786, aim: Aim.self, first: span(1000, 2000), every: span(32_000, 37_000) },
        { label: "fireNovaTotem", spell: 44_257, aim: Aim.self, first: span(10_000, 20_000),
          every: span(20_000, 30_000) },
        { label: "windfuryTotem", spell: 27_621, aim: Aim.self, first: span(8000, 17_000),
            every: span(32_000, 37_000) },
        { label: "warStomp", spell: 46_026, aim: Aim.self, first: span(16_000, 19_000), every: span(120_000, 125_000),
          when: check("near") },
        { label: "purge", spell: 27_626, aim: Aim.randomPlayer, first: span(1000, 2000), every: span(7000, 11_000) },
        { label: "frostShock", spell: 21_401, heroicSpell: 46_180, aim: Aim.victim, first: span(2000, 3000),
          every: span(6000, 10_000) },
    ];
    Abilities!abilities casts;
    // own timers: the shuffle; the medallion on heroic; Healing Wave at the most hurt of her side.
    enum Step : ubyte { shuffle, medallion, heal }
    Schedule!Step steps;
    bool potion;

    void on(ref CreatureContext me, const ref Spawned e) { me.spellList(uint.max); }
    void on(ref CreatureContext me, const ref Reset e)
    {
        potion = false;
        steps.clear();
    }
    bool near(ref CreatureContext me) { return playerWithin(me, 8); }
    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        commonEngaged(me, steps);
        steps.after(Step.heal, 0.seconds);
    }
    void on(ref CreatureContext me, const ref Damaged e) { companionDamaged(me, e, potion); }
    void on(ref CreatureContext me, const ref KilledUnit e) { companionKilled(me, e); }

    void on(ref CreatureContext me, Step step)
    {
        if (!me.inCombat || commonStep(me, steps, step))
            return;
        EntityRef[10] side;
        EntityRef hurt;
        uint lowest = 76; // (a quarter down)
        foreach (who; side[0 .. sideOf(me, side[])])
            if (const percent = me.healthPercentOf(who))
                if (percent < lowest)
                {
                    lowest = percent;
                    hurt = who;
                }
        const ok = hurt && !me.casting && me.castSpell(me.heroic ? 46_181 : 44_256, hurt) == ActionResult.ok;
        steps.after(Step.heal, ok ? (4000 + me.random(2001)).msecs : 1.seconds); // Healing Wave
    }
}

@creature("npc_zelfan")
struct Zelfan
{
    static immutable Ability[] abilities = [
        { label: "goblinDragonGun", spell: 44_272, heroicSpell: 46_185, aim: Aim.self, first: span(5000, 6000),
          every: span(5000, 7000), when: check("near") },
        { label: "rocketLaunch", spell: 44_137, heroicSpell: 46_187, aim: Aim.randomPlayer, first: span(14_000, 17_000),
          every: span(43_000, 54_000) },
        { label: "highExplosiveSheep", spell: 44_276, aim: Aim.self, first: span(1000, 2000),
          every: span(17_000, 30_000) },
        { label: "felIronBomb", spell: 46_024, heroicSpell: 46_184, aim: Aim.randomPlayer, first: span(11_000, 33_000),
          every: span(15_000, 48_000) },
    ];
    Abilities!abilities casts;
    // own timers: the shuffle; the medallion on heroic; Recombobulate at a polymorphed one of her side.
    enum Step : ubyte { shuffle, medallion, recombobulate }
    Schedule!Step steps;
    bool potion;

    void on(ref CreatureContext me, const ref Spawned e) { me.spellList(uint.max); }
    void on(ref CreatureContext me, const ref Reset e)
    {
        potion = false;
        steps.clear();
    }
    bool near(ref CreatureContext me) { return playerWithin(me, 10); }
    void on(ref CreatureContext me, const ref EnteredCombat e)
    {
        commonEngaged(me, steps);
        steps.after(Step.recombobulate, (3000 + me.random(7001)).msecs);
    }
    void on(ref CreatureContext me, const ref Damaged e) { companionDamaged(me, e, potion); }
    void on(ref CreatureContext me, const ref KilledUnit e) { companionKilled(me, e); }

    void on(ref CreatureContext me, Step step)
    {
        if (!me.inCombat || commonStep(me, steps, step))
            return;
        EntityRef[10] side;
        foreach (who; side[0 .. sideOf(me, side[])])
            if (me.hasAuraType(who, 5) && me.castSpell(44_274, who) == ActionResult.ok) // (polymorphed) Recombobulate
                return cast(void) steps.after(Step.recombobulate, (22_000 + me.random(27_001)).msecs);
        steps.after(Step.recombobulate, 1.seconds);
    }
}
