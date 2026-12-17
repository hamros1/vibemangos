/**
 * The spell groups (`spell_group`, `spell_group_spell`): spells of one kind, and how they stack on a unit. 2.4.3's
 * (TBC-DB's) have rules 1 (one of the group a unit) and 2 (one from each caster); 3.3.5a's adds TrinityCore 3.3.5's
 * 3.0.2 categories ("similar effects no longer stack"), which also have rules 3 (only the highest of the same effect
 * counts) and 4 (only the highest counts), and hold one another: a negative member is a group, its spells members
 * too, and two spells in one inner group follow its rule, not the outer one's (TrinityCore 3.3.5
 * `SpellMgr::CheckSpellGroupStackRules`).
 *
 * A group's members are first ranks; a spell's other ranks are members with them. Rules 3 and 4 tag the spells'
 * effects (`SpellInfo.highestOnlyGroup`), so a unit's auras count only the highest of each such group's effects
 * (`dmangos.world.spells.auras`). Approximation: rule 4 refuses a weaker spell where one of the group is on in the
 * original; here it goes on but adds nothing, and a stronger one replaces a weaker.
 */
module dmangos.world.spells.spellgroups;

import dmangos.world.spells : SpellData, SpellInfo;
import dmangos.world.spells.auras : Aura;
import dmangos.world.spells.ids : AuraType;

/// What the groups' rows say, for the stacking checks.
struct SpellGroups
{
    uint[][uint] groupsOf;  /// each first-rank spell's groups, the outer ones of an inner group's too
    ubyte[uint] rules;      /// each group's rule (0: none of its own)
    uint[][uint] innerOf;   /// each group's inner groups

    /// The groups of spell `id` (of first rank `first`): its own and its first rank's.
    const(uint)[] of(uint id, uint first) const
    {
        const own = groupsOf.get(id, null);
        return first == id || first !in groupsOf ? own : own ~ groupsOf[first];
    }

    /**
     * The rule two spells (and their first ranks) stack by: of the groups they share, leaving out one both are in only through
     * an inner group they share, the lowest numbered with a rule (TrinityCore's); 0 if none.
     */
    ubyte ruleBetween(uint a, uint aFirst, uint b, uint bFirst) const
    {
        import std.algorithm.searching : canFind;
        import std.algorithm.sorting : sort;

        const ofA = of(a, aFirst), ofB = of(b, bFirst);
        uint[] shared_;
        foreach (g; ofA)
            if (ofB.canFind(g) && !innerOf.get(g, null).canFind!(c => ofA.canFind(c) && ofB.canFind(c)))
                shared_ ~= g;
        foreach (g; shared_.sort)
            if (const rule = rules.get(g, 0))
                return rule;
        return 0;
    }
}

/**
 * Whether `other` goes for `aura`, just on, by the groups they share (`SpellGroups.ruleBetween`; `firstRank` gives a
 * spell's first rank, 0 for none): any caster's for a group of one a unit (rule 1), the same caster's for one from
 * each (rule 2), and (rule 4) one no stronger than it (the greater amount of an aura type both have). Not two of the
 * same spell (a refresh). Rule 3 replaces nothing: both stay, and only the highest counts. So do two helpful ones of rule
 * 4 when the one before does something the new one does not (Mark of the Wild under a Scroll of Agility), and two as
 * strong as each other when the one before lasts longer.
 */
bool groupReplaces(const ref SpellGroups groups, const Aura aura, const Aura other, scope uint delegate(uint) firstRank)
{
    if (groups.groupsOf.length == 0 || aura.spell.id == other.spell.id)
        return false;
    uint firstOf(uint id)
    {
        const first = firstRank(id);
        return first ? first : id;
    }
    switch (groups.ruleBetween(aura.spell.id, firstOf(aura.spell.id), other.spell.id, firstOf(other.spell.id)))
    {
    case 1:
        return true;
    case 2:
        return other.caster == aura.caster;
    case 4:
        const ours = strength(aura, other), theirs = strength(other, aura);
        if (aura.positive && other.positive && !doesAllOf(aura, other))
            return false;
        return ours > theirs || (ours == theirs && !(aura.positive && lastsLonger(other, aura)));
    default:
        return false;
    }
}

/// Whether `aura` has an effect for each of `other`'s: of its type, and for all it is for (a stat: all of them are -1).
private bool doesAllOf(const Aura aura, const Aura other)
{
    foreach (j; 0 .. 3)
    {
        if (!(other.effects & (1 << j)) || other.type(j) == AuraType.dummy)
            continue;
        bool has;
        foreach (i; 0 .. 3)
            has |= (aura.effects & (1 << i)) && aura.type(i) == other.type(j)
                && (other.type(j) != AuraType.modStat || aura.misc(i) < 0 || aura.misc(i) == other.misc(j));
        if (!has)
            return false;
    }
    return true;
}

/// Whether `a` has more time left than `b` (-1: for good).
private bool lastsLonger(const Aura a, const Aura b)
{
    return b.duration >= 0 && (a.duration < 0 || a.duration > b.duration);
}

/// The greatest amount of `aura`'s effects of an aura type `other` has too (TrinityCore's comparison, by type).
private int strength(const Aura aura, const Aura other)
{
    import std.math : abs;

    int greatest;
    foreach (i; 0 .. 3)
        if (aura.effects & (1 << i))
            foreach (j; 0 .. 3)
                if ((other.effects & (1 << j)) && other.type(j) == aura.type(i))
                {
                    const amount = abs(aura.amount[i] * cast(int) aura.stacks);
                    if (amount > greatest)
                        greatest = amount;
                }
    return greatest;
}

/**
 * The groups from `groupRows` (id, rule) and `memberRows` (group, member: a spell, or a group's negated number), with
 * the spells' effects tagged for rules 3 and 4 in `spells` (every rank). `excluded` groups are left out.
 */
SpellGroups loadSpellGroups(const(uint[2])[] groupRows, const(int[2])[] memberRows, SpellData spells,
    const(uint)[] excluded = null)
{
    import std.algorithm.searching : canFind;

    SpellGroups groups;
    foreach (row; groupRows)
        if (!excluded.canFind(row[0]))
            groups.rules[row[0]] = cast(ubyte) row[1];
    uint[][uint] direct, outerOf;
    foreach (row; memberRows)
        if (cast(uint) row[0] in groups.rules)
        {
            if (row[1] < 0 && cast(uint) -row[1] in groups.rules)
            {
                groups.innerOf[row[0]] ~= cast(uint) -row[1];
                outerOf[cast(uint) -row[1]] ~= cast(uint) row[0];
            }
            else if (row[1] > 0)
                direct[row[0]] ~= cast(uint) row[1];
        }
    // A spell is in its groups and in every group holding one of them.
    foreach (g, spellsOf; direct)
    {
        uint[] reach = [g];
        for (size_t i; i < reach.length; ++i)
            foreach (outer; outerOf.get(reach[i], null))
                if (!reach.canFind(outer))
                    reach ~= outer;
        foreach (spell; spellsOf)
            foreach (r; reach)
                if (!groups.groupsOf.get(spell, null).canFind(r))
                    groups.groupsOf[spell] ~= r;
    }
    tagHighestOnly(groups, direct, spells);
    return groups;
}

/// Every spell of group `g`, its inner groups' too.
private uint[] spellsIn(const ref SpellGroups groups, const uint[][uint] direct, uint g)
{
    uint[] all = direct.get(g, null).dup;
    foreach (inner; groups.innerOf.get(g, null))
        if (inner != g)
            all ~= spellsIn(groups, direct, inner);
    return all;
}

/**
 * Rule 3 tags the effects of its group's aura type (the commonest among its spells', melee and ranged haste as one:
 * TrinityCore's `LoadSpellGroupStackRules`); rule 4 every aura effect, with the inner group a spell is in as its part.
 * A spell keeps the first group that tags an effect. Every rank of a member is tagged as it is.
 */
private void tagHighestOnly(const ref SpellGroups groups, const uint[][uint] direct, SpellData spells)
{
    import std.algorithm.sorting : sort;

    static immutable haste = [AuraType.modMeleeHaste, AuraType.modMeleeRangedHaste, AuraType.modRangedHaste];
    static AuraType kind(AuraType t) => haste[].canFindType(t) ? haste[0] : t;
    ushort[2][3][uint] tags; // first rank -> per effect (group, part)
    foreach (g; groups.rules.keys.sort)
    {
        const rule = groups.rules[g];
        if ((rule != 3 && rule != 4) || g > ushort.max)
            continue;
        const members = spellsIn(groups, direct, g);
        bool[AuraType] types;
        if (rule == 3)
        {
            uint[AuraType] count;
            foreach (id; members)
                if (const s = spells.spell(id))
                    foreach (i; 0 .. 3)
                        if (s.casting.applyAuraName[i])
                            ++count[kind(s.casting.applyAuraName[i])];
            AuraType commonest;
            uint most;
            foreach (t, n; count)
                if (n > most || (n == most && t < commonest))
                    commonest = t, most = n;
            if (most == 0)
                continue;
            if (commonest == haste[0])
                foreach (t; haste)
                    types[t] = true;
            else
                types[commonest] = true;
        }
        foreach (id; members)
            if (const s = spells.spell(id))
                foreach (i; 0 .. 3)
                {
                    const t = s.casting.applyAuraName[i];
                    if (!t || (rule == 3 && t !in types))
                        continue;
                    auto tag = &tags.require(id, (ushort[2][3]).init)[i];
                    // An outer group of rule 4 takes over its inner groups' tags: the highest of all of it counts.
                    if ((*tag)[0] && !(rule == 4 && groups.innerOf.get(g, null).canFindId((*tag)[0])))
                        continue;
                    (*tag)[0] = cast(ushort) g;
                    (*tag)[1] = 0;
                    if (rule == 4) // two of an inner group without a rule both count (TrinityCore: the inner's rule)
                        foreach (inner; groups.innerOf.get(g, null))
                            if (direct.get(inner, null).canFindId(id) && groups.rules.get(inner, 0) == 0
                                    && inner <= ushort.max)
                                (*tag)[1] = cast(ushort) inner;
                }
    }
    if (tags.length == 0)
        return;
    foreach (id; spells.byId.byKey)
    {
        const first = id in spells.chains ? (spells.chains[id].first ? spells.chains[id].first : id) : id;
        auto t = id in tags;
        if (t is null)
            t = first in tags;
        if (t is null)
            continue;
        auto s = spells.edit(id);
        foreach (i; 0 .. 3)
        {
            s.highestOnlyGroup[i] = (*t)[i][0];
            s.highestOnlyPart[i] = (*t)[i][1];
        }
    }
}

private bool canFindType(const(AuraType)[] list, AuraType t) pure nothrow @nogc @safe
{
    foreach (x; list)
        if (x == t)
            return true;
    return false;
}

private bool canFindId(const(uint)[] list, uint id) pure nothrow @nogc @safe
{
    foreach (x; list)
        if (x == id)
            return true;
    return false;
}

// TrinityCore's nesting: 1010 (rule 2) holds 1006 (rule 1) and 1007 (no rule). Two spells of 1006 follow its rule
// 1; one of 1006 and one of 1007 the outer 2; two of 1007 none (the outer one is left out for them).
unittest
{
    SpellGroups g;
    g.rules = [1010: 2, 1006: 1, 1007: 0];
    g.innerOf = [1010: [1006u, 1007]];
    g.groupsOf = [1: [1006u, 1010], 2: [1006u, 1010], 3: [1007u, 1010], 4: [1007u, 1010]];
    assert(g.ruleBetween(1, 1, 2, 2) == 1);
    assert(g.ruleBetween(1, 1, 3, 3) == 2);
    assert(g.ruleBetween(3, 3, 4, 4) == 0);
    assert(g.ruleBetween(5, 5, 1, 1) == 0, "a spell of no group");
    assert(g.ruleBetween(9, 1, 3, 3) == 2, "a higher rank, by its first");
}

// Rule 4: a stronger Scroll of Agility does not take the Mark of the Wild away, whose armor and other stats it lacks; the
// Mark takes a scroll; of two as strong, the one that lasts longer stays.
unittest
{
    SpellInfo markSpell, scrollSpell, giftSpell;
    markSpell.id = 1, scrollSpell.id = 2, giftSpell.id = 3;
    Aura made(return ref SpellInfo spell, AuraType[2] types, int[2] misc, int amount, int duration)
    {
        auto aura = new Aura;
        foreach (i; 0 .. 2)
        {
            spell.casting.applyAuraName[i] = types[i];
            spell.miscValue[i] = misc[i];
            if (types[i] != AuraType.none)
                aura.effects |= 1 << i;
        }
        aura.spell = &spell;
        aura.positive = true;
        aura.amount = [amount, amount, 0];
        aura.duration = duration;
        return aura;
    }
    SpellGroups g;
    g.rules = [10: 4];
    g.groupsOf = [1: [10u], 2: [10u], 3: [10u]];
    auto mark = made(markSpell, [AuraType.modStat, AuraType.modResistance], [-1, 1], 37, 1000);
    auto scroll = made(scrollSpell, [AuraType.modStat, AuraType.none], [1, 0], 50, 1000);
    auto gift = made(giftSpell, [AuraType.modStat, AuraType.modResistance], [-1, 1], 37, 2000);
    bool replaces(Aura a, Aura b) { return groupReplaces(g, a, b, (uint id) => 0); }
    assert(!replaces(scroll, mark));
    scroll.amount[0] = 20;
    assert(replaces(mark, scroll));
    assert(replaces(gift, mark) && !replaces(mark, gift));
}
