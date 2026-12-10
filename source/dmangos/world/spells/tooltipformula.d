/**
 * 3.3.5a: the attack power a class spell adds, read from its own tooltip (docs/wotlk-survey/
 * class-spells-audit-2026-12-10.md, C1).
 *
 * Spell.dbc's descriptions give each such amount as a formula: Arcane Shot "${$RAP*0.15+$m1}", Garrote
 * "${($m1+$AP*0.07)*6} damage over $d", Eviscerate a minimum and a maximum for each combo point, Rend "$o1 plus an
 * additional ${0.2*5*(($MWB+$mwb)/2+$AP/14*$MWS)}". SpellDescriptionVariables.dbc holds the named parts some use
 * (`$<mult>`, `$<dur>`). The client shows these numbers to the player; the server takes the same formulas as the
 * amount, so the two agree.
 *
 * $(UL
 * $(LI Only formulas with the attack power (`$AP`, `$RAP`) in them are taken, of the class families.)
 * $(LI A formula belongs to the effect its own spell's value names (`$m1`, `$s2`, `$o1`) when that effect deals or
 *   heals an amount; else to its spell's first such effect; else to the spell its values name (Volley's
 *   `$42243m1`); else to the first other spell its description names with such an effect (Seal of Vengeance's
 *   `$31803d`). A spell's own description is taken before another's that names it.)
 * $(LI The parts a talent or glyph changes (`$?s14162[..][..]` in a variable) are taken without it: the talents and
 *   glyphs are the server's own modifiers already.)
 * $(LI Spell power in a formula (`$SPH`) counts only where its effect has no `EffectBonusMultiplier`; where it has,
 *   the cast adds the spell power by that.)
 * )
 */
module dmangos.world.spells.tooltipformula;


/// A caster's number a formula reads.
enum Stat : ubyte
{
    attackPower,       /// `$AP`
    rangedAttackPower, /// `$RAP`
    spellPower,        /// `$SP`, `$SPH`, `$SPS` ..: the spell power of the effect's school
    weaponSpeed,       /// `$MWS`: the main hand's, in seconds
    weaponBaseMax,     /// `$MWB`
    weaponBaseMin,     /// `$mwb`
    weaponMax,         /// `$MW`: with the attack power
    weaponMin,         /// `$mw`
    hands,             /// `$HND`: 1 for a one-hand weapon, 2 for a two-hand one
    level,             /// `$PL`, `$pl`
    comboPoints,       /// a finishing move's combo points (no token: the formula's place in its description)
}

/// What a step of a formula does.
enum Op : ubyte
{
    number, value, stat, add, sub, mul, div, neg, cond, eq, gt, lt, ge, le, max, min, floor,
}

/// A step of a formula, in postfix order.
struct Term
{
    Op op;
    char letter;  /// a value's: m, M, s, o, b, d, f, t, a, h, n, u, x, e
    ubyte effect; /// a value's effect, 0 to 2
    Stat stat;
    uint spell;   /// a value's spell; 0 for the description's own
    double number = 0;
}

/// The formulas of one spell effect, in their description's order.
struct Binding
{
    Term[] terms;         /// its formulas, one after another
    uint[] ends;          /// where each ends in `terms`
    bool[] rangeWithNext; /// the formula and the next are the low and high ends of one amount (Eviscerate's)
    bool[] comboLine;     /// the formula reads its effect's `$b`: one of a finishing move's lines by combo point
    uint source;          /// the spell whose description they are
    uint last;            /// the place in its description of its last formula, plus 1

    /// How many formulas it has.
    size_t count() const pure nothrow @nogc @safe
    {
        return ends.length;
    }

    /// Its formula `k`.
    const(Term)[] formula(size_t k) const pure nothrow @nogc @safe
    {
        return terms[k ? ends[k - 1] : 0 .. ends[k]];
    }

    /// Adds a formula.
    void add(const(Term)[] f, bool comboLine) pure @safe
    {
        terms ~= f;
        ends ~= cast(uint) terms.length;
        rangeWithNext ~= false;
        this.comboLine ~= comboLine;
    }
}

/// The values a formula reads: the caster's, and the spells'.
struct FormulaEnv
{
    /// a spell's value (`spell` 0: the description's own)
    double delegate(uint spell, char letter, size_t effect) value;
    /// the caster's number
    double delegate(Stat) stat;
}

/// A formula's amount; NaN if it divides by zero or reads nothing it knows.
double evaluate(const(Term)[] formula, scope ref const FormulaEnv env)
{
    import std.math : floor;

    double[16] stack;
    size_t top;
    foreach (ref t; formula)
    {
        if (top >= stack.length)
            return double.nan;
        double b = top ? stack[top - 1] : 0, a = top > 1 ? stack[top - 2] : 0;
        final switch (t.op)
        {
        case Op.number: stack[top++] = t.number; break;
        case Op.value: stack[top++] = env.value(t.spell, t.letter, t.effect); break;
        case Op.stat: stack[top++] = env.stat(t.stat); break;
        case Op.neg: stack[top - 1] = -b; break;
        case Op.floor: stack[top - 1] = floor(b); break;
        case Op.add: stack[--top - 1] = a + b; break;
        case Op.sub: stack[--top - 1] = a - b; break;
        case Op.mul: stack[--top - 1] = a * b; break;
        case Op.div: stack[--top - 1] = b == 0 ? double.nan : a / b; break;
        case Op.eq: stack[--top - 1] = a == b; break;
        case Op.gt: stack[--top - 1] = a > b; break;
        case Op.lt: stack[--top - 1] = a < b; break;
        case Op.ge: stack[--top - 1] = a >= b; break;
        case Op.le: stack[--top - 1] = a <= b; break;
        case Op.max: stack[--top - 1] = a > b ? a : b; break;
        case Op.min: stack[--top - 1] = a < b ? a : b; break;
        case Op.cond:
            top -= 2;
            stack[top - 1] = stack[top - 1] != 0 ? stack[top] : stack[top + 1];
            break;
        }
    }
    return top == 1 ? stack[0] : double.nan;
}

/// The `${...}` expressions of a description, in order (their braces matched).
string[] expressionsOf(string text) pure @safe
{
    string[] gaps;
    return expressionsOf(text, gaps);
}

/// ditto; `gaps` the text after each (to the next, or the end)
string[] expressionsOf(string text, out string[] gaps) pure @safe
{
    string[] found;
    size_t i, after;
    while (i + 1 < text.length)
    {
        if (text[i] != '$' || text[i + 1] != '{')
        {
            ++i;
            continue;
        }
        int depth;
        size_t k = i + 1;
        for (; k < text.length; ++k)
            if (text[k] == '{')
                ++depth;
            else if (text[k] == '}' && --depth == 0)
                break;
        if (k >= text.length)
            break;
        if (found.length)
            gaps ~= text[after .. i];
        found ~= text[i + 2 .. k];
        i = after = k + 1;
    }
    if (found.length)
        gaps ~= text[after .. $];
    return found;
}

/**
 * A description variables row's variables (SpellDescriptionVariables.dbc: `$name=...` lines), each as the
 * expression it stands for without any talent or glyph: a condition's last choice (`$?s14162[${1.07}][${1.0}]` is
 * `1.0`).
 */
string[string] variablesOf(string text) pure @safe
{
    import std.string : indexOf, lineSplitter, strip;

    string[string] vars;
    foreach (line; text.lineSplitter)
    {
        line = line.strip;
        const eq = line.indexOf('=');
        if (line.length < 3 || line[0] != '$' || eq < 2)
            continue;
        string rest = line[eq + 1 .. $].strip;
        if (rest.length > 1 && rest[0] == '$' && rest[1] == '?')
        {
            // the last [..] group, its brackets matched
            if (rest[$ - 1] != ']')
                continue;
            int depth;
            size_t k = rest.length - 1;
            for (;; --k)
            {
                if (rest[k] == ']')
                    ++depth;
                else if (rest[k] == '[' && --depth == 0)
                    break;
                if (k == 0)
                    break;
            }
            rest = rest[k + 1 .. $ - 1];
        }
        const inner = expressionsOf(rest);
        vars[line[1 .. eq]] = inner.length == 1 && rest.length > 2 && rest[0 .. 2] == "${" ? inner[0] : rest;
    }
    return vars;
}

/// An expression as a formula, its variables put in; null if it has anything not known.
Term[] parseFormula(string text, const string[string] vars) @safe
{
    auto p = Parser(text, vars);
    Term[] output;
    if (!p.expression(output) || p.at < text.length)
        return null;
    return output;
}

private struct Parser
{
    string text;
    const(string[string]) vars;
    size_t at;
    int depth;

    void skip() @safe
    {
        while (at < text.length && (text[at] == ' ' || text[at] == '\t'))
            ++at;
    }

    bool peek(char c) @safe
    {
        skip();
        return at < text.length && text[at] == c;
    }

    bool expression(ref Term[] o) @safe
    {
        if (!product(o))
            return false;
        while (peek('+') || peek('-'))
        {
            const op = text[at++] == '+' ? Op.add : Op.sub;
            if (!product(o))
                return false;
            o ~= Term(op);
        }
        return true;
    }

    bool product(ref Term[] o) @safe
    {
        if (!unary(o))
            return false;
        while (peek('*') || peek('/'))
        {
            const op = text[at++] == '*' ? Op.mul : Op.div;
            if (!unary(o))
                return false;
            o ~= Term(op);
        }
        return true;
    }

    bool unary(ref Term[] o) @safe
    {
        if (peek('-'))
        {
            ++at;
            if (!unary(o))
                return false;
            o ~= Term(Op.neg);
            return true;
        }
        return primary(o);
    }

    bool primary(ref Term[] o) @safe
    {
        import std.ascii : isAlpha, isDigit;
        import std.conv : to;

        skip();
        if (at >= text.length)
            return false;
        const c = text[at];
        if (c == '(')
        {
            ++at;
            if (!expression(o) || !peek(')'))
                return false;
            ++at;
            return true;
        }
        if (isDigit(c) || c == '.')
        {
            const start = at;
            while (at < text.length && (isDigit(text[at]) || text[at] == '.'))
                ++at;
            try
                o ~= Term(Op.number, 0, 0, Stat.init, 0, text[start .. at].to!double);
            catch (Exception)
                return false;
            return true;
        }
        if (c != '$' || at + 1 >= text.length)
            return false;
        ++at;
        if (text[at] == '<')
        {
            const close = indexFrom(text, '>', at);
            if (close < 0 || depth > 8)
                return false;
            const name = text[at + 1 .. close];
            at = close + 1;
            auto body_ = name in vars;
            if (body_ is null)
                return false;
            auto inner = Parser(*body_, vars, 0, depth + 1);
            if (!inner.expression(o) || inner.at < body_.length)
                return false;
            return true;
        }
        uint spell;
        const digitsAt = at;
        while (at < text.length && isDigit(text[at]))
            ++at;
        if (at > digitsAt)
        {
            try
                spell = text[digitsAt .. at].to!uint;
            catch (Exception)
                return false;
        }
        const lettersAt = at;
        while (at < text.length && isAlpha(text[at]))
            ++at;
        const word = text[lettersAt .. at];
        if (word.length == 0)
            return false;
        // a function: $cond(a,b,c), $eq(a,b), ...
        if (spell == 0 && peek('('))
        {
            static immutable string[] names = ["cond", "eq", "gt", "lt", "gte", "lte", "max", "min", "floor"];
            static immutable Op[] ops = [Op.cond, Op.eq, Op.gt, Op.lt, Op.ge, Op.le, Op.max, Op.min, Op.floor];
            static immutable ubyte[] arity = [3, 2, 2, 2, 2, 2, 2, 2, 1];
            foreach (k, n; names)
                if (n == word)
                {
                    ++at;
                    foreach (a; 0 .. arity[k])
                    {
                        if (a && !(peek(',') && ++at))
                            return false;
                        if (!expression(o))
                            return false;
                    }
                    if (!peek(')'))
                        return false;
                    ++at;
                    o ~= Term(ops[k]);
                    return true;
                }
            return false;
        }
        // a spell's value: m1, M2, s1, o1, b1, d ...
        if (word.length == 1 && at < text.length && text[at] >= '1' && text[at] <= '3')
        {
            o ~= Term(Op.value, word[0], cast(ubyte)(text[at] - '1'), Stat.init, spell);
            ++at;
            return true;
        }
        if (word == "d" || word == "t" || word == "a" || word == "h" || word == "n" || word == "u")
        {
            o ~= Term(Op.value, word[0], 0, Stat.init, spell);
            return true;
        }
        if (spell)
            return false;
        Stat s;
        switch (word)
        {
        case "AP": s = Stat.attackPower; break;
        case "RAP": s = Stat.rangedAttackPower; break;
        case "SP", "SPH", "SPS", "SPFR", "SPFI", "SPN", "SPA", "sp", "sph": s = Stat.spellPower; break;
        case "MWS": s = Stat.weaponSpeed; break;
        case "MWB": s = Stat.weaponBaseMax; break;
        case "mwb": s = Stat.weaponBaseMin; break;
        case "MW": s = Stat.weaponMax; break;
        case "mw": s = Stat.weaponMin; break;
        case "HND": s = Stat.hands; break;
        case "PL", "pl": s = Stat.level; break;
        default: return false;
        }
        o ~= Term(Op.stat, 0, 0, s);
        return true;
    }
}

private ptrdiff_t indexFrom(string text, char c, size_t from) pure @safe
{
    foreach (k; from .. text.length)
        if (text[k] == c)
            return k;
    return -1;
}

/// Whether a formula reads the attack power.
bool readsAttackPower(const(Term)[] formula) pure nothrow @nogc @safe
{
    foreach (ref t; formula)
        if (t.op == Op.stat && (t.stat == Stat.attackPower || t.stat == Stat.rangedAttackPower))
            return true;
    return false;
}

/// Whether a formula reads its own spell's effect `effect` by a letter of `letters`.
bool readsOwn(const(Term)[] formula, size_t effect, string letters) pure nothrow @nogc @safe
{
    foreach (ref t; formula)
        if (t.op == Op.value && t.spell == 0 && t.effect == effect)
            foreach (l; letters)
                if (t.letter == l)
                    return true;
    return false;
}

/// Whether two expressions, `gap` between them, are the low and high ends of one amount ("${..}-${..}",
/// "${..} to ${..}"; the high one names a maximum, `$M1`).
bool isRange(string gap, string high) pure @safe
{
    import std.algorithm.searching : canFind;
    import std.string : strip;

    // (a format's digits may lead: "}.2 to ${")
    size_t k;
    while (k < gap.length && (gap[k] == '.' || (gap[k] >= '0' && gap[k] <= '9')))
        ++k;
    const between = gap[k .. $].strip;
    foreach (k2; 0 .. high.length) // (a maximum: `$M1`, `$13812M1`, `$MW`)
        if (high[k2] == '$')
        {
            size_t j = k2 + 1;
            while (j < high.length && high[j] >= '0' && high[j] <= '9')
                ++j;
            if (j < high.length && high[j] == 'M')
                return between == "-" || between == "to";
        }
    return false;
}

/// The rows a description gives: one spell's id, family, description and variables row.
struct SpellText
{
    uint id;
    uint family;
    string description;
    uint variables;
}

/// What a formula's target effect must be: one that deals or heals an amount (`deals` says, by spell and effect).
alias DealsAmount = bool delegate(uint spell, size_t effect);

/**
 * The formulas with the attack power in them, of the class families' descriptions (`texts`), each on its effect
 * (the module's documentation); keyed by `spell * 4 + effect`. `variables` maps a variables row's id to its text.
 */
Binding[uint] bindFormulas(const(SpellText)[] texts, const string[uint] variables, scope DealsAmount deals,
    out size_t unread)
{
    import std.algorithm.searching : canFind;

    static immutable uint[] classFamilies = [3, 4, 5, 6, 7, 8, 9, 10, 11, 15];
    Binding[uint] bound;
    foreach (ref text; texts)
    {
        if (!classFamilies.canFind(text.family) || !text.description.canFind("AP"))
            continue;
        string[string] vars;
        if (auto v = text.variables in variables)
            vars = variablesOf(*v);
        string[] gaps;
        const sources = expressionsOf(text.description, gaps);
        foreach (n, source; sources)
        {
            auto formula = parseFormula(source, vars);
            if (formula is null)
            {
                if (source.canFind("AP"))
                    ++unread;
                continue;
            }
            if (!readsAttackPower(formula))
                continue;
            uint spell;
            size_t effect = 3;
            // its own effect
            foreach (ref t; formula)
                if (t.op == Op.value && t.spell == 0 && "mMsob".canFind(t.letter) && deals(text.id, t.effect))
                {
                    spell = text.id;
                    effect = t.effect;
                    break;
                }
            foreach (e; 0 .. 3)
                if (effect == 3 && deals(text.id, e))
                {
                    spell = text.id;
                    effect = e;
                }
            // a spell its values name
            foreach (ref t; formula)
                if (effect == 3 && t.op == Op.value && t.spell && "mMsob".canFind(t.letter) && deals(t.spell, t.effect))
                {
                    spell = t.spell;
                    effect = t.effect;
                }
            if (effect == 3)
                foreach (other; namedSpells(text.description))
                    foreach (e; 0 .. 3)
                        if (effect == 3 && other != text.id && deals(other, e))
                        {
                            spell = other;
                            effect = e;
                        }
            if (effect == 3)
                continue;
            if (spell != text.id)
                foreach (ref t; formula) // (its own values its own spell's, but for an effect without an amount: the
                    if (t.op == Op.value && t.spell == 0) // other's (Blood Plague's passive's `$m1`))
                        t.spell = t.letter == 'd' || deals(text.id, t.effect) ? text.id : spell;
            const key = spell * 4 + cast(uint) effect;
            auto b = key in bound;
            if (b !is null && b.source != text.id)
            {
                if (b.source == spell || text.id != spell)
                    continue; // (the effect's own spell's description first, else the first that names it)
                *b = Binding.init;
            }
            if (b is null)
            {
                bound[key] = Binding.init;
                b = key in bound;
            }
            b.source = text.id;
            if (b.count && b.last == n)
                b.rangeWithNext[$ - 1] = isRange(gaps[n - 1], source);
            b.last = cast(uint) n + 1;
            b.add(formula, readsOwn(formula, effect, "b"));
        }
    }
    return bound;
}

/// The spell ids a description names (`$31803d`, `$42243m1`), in order.
private uint[] namedSpells(string text) pure @safe
{
    import std.ascii : isDigit;
    import std.conv : to;

    uint[] ids;
    foreach (i; 0 .. text.length)
        if (text[i] == '$' && i + 1 < text.length && isDigit(text[i + 1]))
        {
            size_t k = i + 1;
            while (k < text.length && isDigit(text[k]))
                ++k;
            if (k < text.length && k - i < 8)
                ids ~= text[i + 1 .. k].to!uint;
        }
    return ids;
}

/// The formula for an amount among a binding's: by the combo points a finishing move spends (its description's
/// lines that read `$b`, one or a range a point), else its first other; the second index is the range's high end, or
/// the same.
size_t[2] formulaFor(const ref Binding b, uint comboPoints) pure nothrow @nogc @safe
{
    size_t[8] lines;
    size_t count;
    for (size_t k = 0; k < b.count; ++k)
    {
        if (b.comboLine[k] && count < lines.length)
            lines[count++] = k;
        if (b.rangeWithNext[k])
            ++k;
    }
    size_t pick = 0;
    if (comboPoints && count)
        pick = lines[(comboPoints > count ? count : comboPoints) - 1];
    else
        while (pick + 1 < b.count && b.comboLine[pick])
            ++pick;
    return [pick, b.rangeWithNext[pick] && pick + 1 < b.count ? pick + 1 : pick];
}

unittest
{
    import std.math : isClose;

    double ap = 1000, rap = 2000;
    double[3] own = [10, 20, 30];
    FormulaEnv env;
    env.value = (uint spell, char letter, size_t effect) => letter == 'd' ? 15.0 : own[effect];
    env.stat = (Stat s) => s == Stat.attackPower ? ap : s == Stat.rangedAttackPower ? rap : 0.0;
    string[string] none;
    // Arcane Shot, Garrote, Serpent Sting, Exorcism
    assert(isClose(evaluate(parseFormula("$RAP*0.15+$m1", none), env), 310));
    assert(isClose(evaluate(parseFormula("($m1+$AP*0.07)*6", none), env), 480));
    assert(isClose(evaluate(parseFormula("$RAP*0.2+$m1*$d/3", none), env), 450));
    assert(isClose(evaluate(parseFormula("$m1+0.15*$SPH+0.15*$AP", none), env), 160));
    // a variable without its talent; a function
    const vars = variablesOf("$mult1=$?s14162[${1.07}][${1.0}]\r\n$mult2=$?s14163[${1.14}][${$<mult1>}]\r\n$dur=$?s54818[${8}][${6}]");
    assert(vars["mult1"] == "1.0" && vars["mult2"] == "$<mult1>" && vars["dur"] == "6");
    assert(isClose(evaluate(parseFormula("($m1+$AP*0.01)*$<dur>*$<mult2>", vars), env), 120));
    assert(evaluate(parseFormula("$cond($eq($HND,1),1,2)+$max(3,$m2)", none), env) == 22);
    assert(parseFormula("$m1+$XYZ", none) is null && parseFormula("($m1", none) is null);
    assert(expressionsOf("for ${$m1+1}-${$M1+1}.2 and $?s1[${2}][${3}]") == ["$m1+1", "$M1+1", "2", "3"]);
    assert(isRange("-", "$M1+(($b1*1)+$AP*0.07)") && isRange(".2 to ", "$M1+0.15*$AP") && isRange(" to ", "$13812M1"));
    assert(!isRange(" damage    2 points: ", "$m1+$AP") && !isRange("-", "$m1"));
}

/// Spell.dbc's columns a description needs (3.3.5a, 234 fields): id, `Description_lang` (enUS), `SpellClassSet`,
/// `SpellDescriptionVariableID`.
private struct SpellTextRow
{
    uint id;
    string description;
    uint family;
    uint variables;
}

private struct VariablesRow
{
    uint id;
    string text;
}

/// The bound formulas of the client data in `directory` (Spell.dbc, SpellDescriptionVariables.dbc).
Binding[uint] loadFormulas(string directory, scope DealsAmount deals, out size_t unread)
{
    import std.array : replicate;
    import std.path : buildPath;
    import dmangos.dbc : DbcStore;

    enum spellFormat = "n" ~ "x".replicate(169) ~ "s" ~ "x".replicate(37) ~ "i" ~ "x".replicate(23) ~ "ix";
    static assert(spellFormat.length == 234);
    auto spells = DbcStore!(SpellTextRow, spellFormat).load(buildPath(directory, "Spell.dbc"));
    auto rows = DbcStore!(VariablesRow, "ns").load(buildPath(directory, "SpellDescriptionVariables.dbc"));
    string[uint] variables;
    foreach (ref row; rows.rows)
        variables[row.id] = row.text;
    SpellText[] texts;
    foreach (ref row; spells.rows)
        texts ~= SpellText(row.id, row.family, row.description, row.variables);
    return bindFormulas(texts, variables, deals, unread);
}

/**
 * Effect `i` of `spell`'s amount by its formula (`b`): `rolled` its own rolled value, without combo points;
 * `comboPoints` a finishing move's; `roll` where in a range (0 to 1); `ticks` an aura's (0: not periodic: the formula
 * is the amount; else it is the whole duration's, taken a tick at a time); `weaponFactor` a weapon blow's percentage
 * (the formula has it in: Kill Shot's "$s2% weapon damage plus ${$RAP*0.40+$m1*2}"), 1 else. NaN: the rolled value.
 */
double formulaAmount(const ref Binding b, uint spell, size_t i, double rolled, uint comboPoints, double roll,
    int ticks, double weaponFactor, scope double delegate(uint, char, size_t) values, scope double delegate(Stat) stats)
{
    import std.math : isNaN;

    double own = rolled;
    FormulaEnv env;
    env.value = (uint s, char letter, size_t e) {
        s = s ? s : spell;
        return s == spell && e == i && (letter == 'm' || letter == 'M' || letter == 's') ? own : values(s, letter, e);
    };
    env.stat = (Stat s) => s == Stat.comboPoints ? comboPoints : stats(s);
    const pick = formulaFor(b, comboPoints);
    double amount()
    {
        const low = evaluate(b.formula(pick[0]), env);
        const high = pick[1] == pick[0] ? low : evaluate(b.formula(pick[1]), env);
        return low + (high - low) * roll;
    }
    double v = amount();
    if (isNaN(v))
        return double.nan;
    // An aura's: a whole duration's (Garrote's "${($m1+$AP*0.07)*6} damage over $d": its value by the ticks, 1.5 or
    // more), or a tick's (Blood Plague's passive's "${$m1*1.15+$AP*0.055*1.15} Shadow damage every 3 sec"), or an
    // addition to the whole (Rend's "$o1 plus an additional ${..}": no value in it).
    if (ticks > 0)
    {
        own = rolled + 1;
        const k = amount() - v;
        v = k >= 1.5 ? v / k : k > 0.01 ? v : rolled + v / ticks;
    }
    return weaponFactor > 0 ? v / weaponFactor : v;
}

unittest
{
    import std.math : isClose;

    // Garrote: "${($m1+$AP*0.07)*6} damage over $d", a tick of 6
    string[string] none;
    Binding garrote;
    garrote.add(parseFormula("($m1+$AP*0.07)*6", none), false);
    double values(uint, char, size_t) { return 0; }
    double stats(Stat s) { return s == Stat.attackPower ? 1000 : 0; }
    assert(isClose(formulaAmount(garrote, 703, 0, 20, 0, 0, 6, 1, &values, &stats), 90));
    // Rend: "$o1 plus an additional ${..}" over 5 ticks: the tick plus a fifth
    Binding rend;
    rend.add(parseFormula("0.2*5*$AP/14", none), false);
    assert(cast(int) formulaAmount(rend, 772, 0, 10, 0, 0, 5, 1, &values, &stats) == 24);
    // Eviscerate's ranges by combo point: 3 points, the middle of 0.09 to 0.21
    Binding evis;
    foreach (p; 1 .. 6)
    {
        import std.format : format;
        evis.add(parseFormula(format!"$m1+$b1*%s+$AP*%s"(p, 0.03 * p), none), true);
        evis.rangeWithNext[$ - 1] = true;
        evis.add(parseFormula(format!"$M1+$b1*%s+$AP*%s"(p, 0.07 * p), none), true);
    }
    assert(cast(int) formulaAmount(evis, 2098, 0, 100, 3, 0.5, 0, 1, &values, &stats) == 250);
    // Blood Plague's tick
    Binding plague;
    plague.add(parseFormula("$m1*1.15+$AP*0.055*1.15", none), false);
    assert(isClose(formulaAmount(plague, 55078, 0, 20, 0, 0, 5, 1, &values, &stats), 86.25));
    // Kill Shot: the formula has the 200% in it
    Binding kill;
    kill.add(parseFormula("$RAP*0.40+$m1*2", none), false);
    double ranged(Stat s) { return s == Stat.rangedAttackPower ? 1000 : 0; }
    assert(isClose(formulaAmount(kill, 53351, 0, 100, 0, 0, 0, 2, &values, &ranged), 300));
}
