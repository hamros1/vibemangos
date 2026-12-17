/**
 * The passives the class rules give in some forms, which no spell of the form's names: a 2.4.3 warrior's stances,
 * a druid's talents' and forms'. Kept on and off with the form by
 * `dmangos.world.character.talenthandlers.refreshFormBoundPassives`.
 */
module dmangos.world.spells.formpassives;

import dmangos.clientversion : isTbc, isWotlk;
import dmangos.world.character : Character;
import dmangos.world.core.defines : PlayerClass;
import dmangos.world.core.worldenvironment : WorldEnvironment;
import dmangos.world.objects.updatefields : UNIT_FIELD_STAT0;

/**
 * From 2.0.1 a warrior's stance is only its form (71, 2457 and 2458 apply nothing else); what each does is a
 * passive the form names nowhere (`SpellShapeshiftForm.dbc` gives forms 17-19 no spells): Battle Stance Passive
 * (21156: 20% less threat), Defensive Stance Passive (7376: 10% less damage taken and done, 30% more threat),
 * Berserker Stance Passive (7381: 3% crit, 10% more damage taken, 20% less threat). Each while its stance is held.
 */
private FormPassive[] stancePassives(Character me, WorldEnvironment env)
{
    static immutable uint[3][] stances = [[2457, 21156, 17], [71, 7376, 18], [2458, 7381, 19]];
    FormPassive[] passives;
    foreach (s; stances)
        if (const passive = env.worldData.spells.spell(s[1]))
            passives ~= FormPassive(s[1], me.state.knowsSpell(s[0]),
                [passive.simpleValue(0), passive.simpleValue(1), passive.simpleValue(2)], 1u << (s[2] - 1));
    return passives;
}

/// A passive a class rule gives in some forms: its spell, whether it is had, its amounts, its forms (0: its `Stances`).
struct FormPassive
{
    uint spell;
    bool known;
    int[3] values;
    uint forms;
    bool unshifted; /// out of every form too
}

static if (isWotlk)
/// 3.3.5a's: Shadowform's (49868: "reduces all damage ... threat", a tick's crits; 71167: haste for its periodic
/// spells), Ghost Wolf's (67116).
private FormPassive[] shiftedPassives(Character me, WorldEnvironment env, uint shifts, uint form, const(uint)[] passives...)
{
    FormPassive[] all;
    foreach (id; passives)
        if (const p = env.worldData.spells.spell(id))
            all ~= FormPassive(id, me.state.knowsSpell(shifts), [p.simpleValue(0), p.simpleValue(1), p.simpleValue(2)],
                1u << (form - 1));
    return all;
}

/**
 * The passives a druid's talents give in its forms (their own spells are dummies), Moonkin Form's party aura and
 * Bear Form's threat: Leader of the Pack's party aura
 * (17007: 24932, 3% crit), Predatory Strikes' attack power (16972, 16974, 16975: 24868, by 50, 100, 150% of the
 * druid's level; the tooltip: "Increases your melee attack power in Cat, Bear and Dire Bear Forms by 150% of your
 * level").
 */
package(dmangos.world) FormPassive[] formPassivesOf(Character me, WorldEnvironment env)
{
    static if (isTbc)
        if (me.state.classId == PlayerClass.warrior)
            return stancePassives(me, env);
    static if (isWotlk)
    {
        if (me.state.classId == PlayerClass.priest)
            return shiftedPassives(me, env, 15_473, 28, 49_868, 71_167);
        if (me.state.classId == PlayerClass.shaman)
            return shiftedPassives(me, env, 2645, 16, 67_116);
    }
    if (me.state.classId != PlayerClass.druid)
        return null;
    enum uint leaderOfThePack = 17007, packAura = 24932, predatoryStrikesAttackPower = 24868, bearThreat = 21178;
    enum uint bearForms = 1u << (5 - 1) | 1u << (8 - 1);
    static immutable uint[] predatoryStrikes = [16972, 16974, 16975];
    FormPassive[] passives;
    if (const pack = env.worldData.spells.spell(packAura))
        passives ~= FormPassive(packAura, me.state.knowsSpell(leaderOfThePack), [pack.simpleValue(0), 0,
            me.spells.effectMod(pack, 2, 0)]); // (a set's critical strike rating)
    int share;
    foreach (rank; predatoryStrikes)
        if (me.state.knowsSpell(rank))
            if (const talent = env.worldData.spells.spell(rank))
                share = talent.simpleValue(0);
    passives ~= FormPassive(predatoryStrikesAttackPower, !isWotlk && share != 0, // (3.3.5a: `feralTalents`)
        [cast(int)(me.state.level * share / 100), 0, 0]);
    // Heart of the Wild's forms (its tooltip: "while in Bear or Dire Bear Form your Stamina is increased by 20% and
    // while in Cat Form your Strength"): its effects of no amount, 24899 and 24900, by the talent's.
    static immutable uint[] heartOfTheWild = [17003, 17004, 17005, 17006, 24894];
    enum uint heartBear = 24899, heartCat = 24900;
    int bear, cat;
    foreach (rank; heartOfTheWild)
        if (me.state.knowsSpell(rank))
            if (const talent = env.worldData.spells.spell(rank))
            {
                // 2.4.3's tooltip: the bear's Stamina by `$s1%` (its Intellect's), the cat's attack power by `$s2%`
                bear = talent.simpleValue(0);
                cat = talent.simpleValue(isTbc ? 1 : 0);
            }
    passives ~= FormPassive(heartBear, !isWotlk && bear != 0, [bear, 0, 0]); // (3.3.5a: `feralTalents`)
    passives ~= FormPassive(heartCat, !isWotlk && cat != 0, [cat, 0, 0]);
    // Travel Form's speed (5419, of no `Stances`): Travel Form's.
    enum uint travelSpeed = 5419;
    if (const travel = env.worldData.spells.spell(travelSpeed))
        passives ~= FormPassive(travelSpeed, me.state.knowsSpell(travelSpeed), [travel.simpleValue(0), 0, 0], 1u << (3 - 1));
    // 2.4.3: Flight Form's and Swift Flight Form's speeds and their pacify (33948 and 34764, 40121 and 40122, of no
    // `Stances` and taught by nothing: the forms' tooltips give "$33948s2%", "$40121s2%"), in forms 29 and 27.
    static if (isTbc)
    {
        static immutable uint[2][2] flightPassives = [[33948, 34764], [40121, 40122]];
        static immutable uint[2] flightForms = [33943, 40120];
        static immutable ubyte[2] flightFormIds = [29, 27];
        foreach (k; 0 .. 2)
            foreach (passive; flightPassives[k])
                if (const p = env.worldData.spells.spell(passive))
                    passives ~= FormPassive(passive, me.state.knowsSpell(flightForms[k]),
                        [p.simpleValue(0), p.simpleValue(1), p.simpleValue(2)], 1u << (flightFormIds[k] - 1));
    }
    // Tree of Life: "you increase healing received by $5420s1% of your total Spirit for all party members within 45
    // yards" (its tooltip): its party aura 34123, of the spirit as the form is taken, in form 2. 3.3.5a's: "increase
    // healing received by $34123s1% for all party and raid members", 34123's own amount, and 5420's 20% less mana.
    static if (isWotlk)
    {
        // Metamorphosis (form 22): its passives, which no spell names (54817: Demon Charge's and Immolation Aura's
        // costs; 54879: "reduces the chance you'll be critically hit by melee attacks by $54879s1%", and the warlock's
        // spells cast in it, `SPELL_AURA_MOD_IGNORE_SHAPESHIFT` over its whole family).
        enum uint metamorphosis = 47_241;
        foreach (passive; [54_817u, 54_879])
            if (const p = env.worldData.spells.spell(passive))
                passives ~= FormPassive(passive, me.state.knowsSpell(metamorphosis),
                    [p.simpleValue(0), p.simpleValue(1), p.simpleValue(2)], 1u << (22 - 1));
        // Improved Moonkin Form: "Your Moonkin Aura also causes affected targets to gain $50170s1% haste" (its
        // tooltip, by rank 50170, 50171, 50172: party area auras of their own) in Moonkin Form (31).
        static immutable uint[2][] improvedMoonkin = [[48_384, 50_170], [48_395, 50_171], [48_396, 50_172]];
        foreach (rank; improvedMoonkin)
            if (const p = env.worldData.spells.spell(rank[1]))
                passives ~= FormPassive(rank[1], me.state.knowsSpell(rank[0]),
                    [p.simpleValue(0), p.simpleValue(1), p.simpleValue(2)], 1u << (31 - 1));
        passives ~= shiftedPassives(me, env, 24_858, 31, 69_366); // Moonkin Form's own (Passive)
        // Improved Barkskin: "$s2% additional armor contribution from cloth and leather items while in Travel Form or
        // while not shapeshifted" (66530, its amount the talent's)
        enum uint barkskin = 66_530;
        if (const p = env.worldData.spells.spell(barkskin))
            passives ~= FormPassive(barkskin, me.state.knowsSpell(63_410) || me.state.knowsSpell(63_411),
                [me.spells.effectMod(p, 0, 0), 0, 0], 1u << (3 - 1), unshifted: true);
        enum uint treeOfLife = 33_891;
        foreach (passive; [34_123u, 5420])
            if (const p = env.worldData.spells.spell(passive))
                passives ~= FormPassive(passive, me.state.knowsSpell(treeOfLife),
                    [p.simpleValue(0), p.simpleValue(1), p.simpleValue(2)], 1u << (2 - 1));
    }
    else static if (isTbc)
    {
        enum uint treeOfLife = 33891, treeAura = 34123, treeShare = 5420;
        import dmangos.world.core.defines : Stat;
        import dmangos.world.spells.setbonuses : bonusOf;

        if (const tree = env.worldData.spells.spell(treeShare))
            passives ~= FormPassive(treeAura, me.state.knowsSpell(treeOfLife), [cast(int)(me.state.values.get!UNIT_FIELD_STAT0(
                Stat.spirit) * tree.simpleValue(0) / 100) + bonusOf(me, 39_926), 0, 0], 1u << (2 - 1)); // (39926: Improved
                // Party Auras, "Increases the healing granted by the Tree of Life form aura by $s1")
    }
    // Moonkin Aura (24907: the party's 3% spell crit), which a druid learns with its Balance skill, not passive.
    enum uint moonkinAura = 24907;
    if (const aura = env.worldData.spells.spell(moonkinAura))
        passives ~= FormPassive(moonkinAura, me.state.knowsSpell(moonkinAura), [aura.simpleValue(0),
            me.spells.effectMod(aura, 1, 0), 0]);
    // Bear Form (Passive2)'s 30% more threat, of no `Stances`: the bear forms' (Feral Instinct adds to it).
    if (const threat = env.worldData.spells.spell(bearThreat))
        passives ~= FormPassive(bearThreat, me.state.knowsSpell(bearThreat), [me.spells.effectMod(threat, 0, threat.simpleValue(0)),
            0, 0], bearForms);
    return passives;
}
