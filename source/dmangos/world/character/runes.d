/**
 * 3.3.5a: a Death Knight's six runes (two blood, two unholy, two frost), spent by its spells (`SpellRuneCost.dbc`) and
 * ready again ten seconds later, all of them at once (3.3.5a's client: `CGRuneInfo`, baaronz/decomp RuneInfo.cpp).
 *
 * A spell's cost is checked as the client checks it (`CGRuneInfo::HasRunesForSpell`): each type's shortfall summed,
 * then covered by death runes. The runes spent are the first ready of each type, then death runes (TrinityCore
 * 3.3.5's `Spell::TakeRunePower`). Approximations: a missed spell's runes take the full ten seconds (TrinityCore:
 * 1.5 s), and no aura turns a rune into a death rune yet (aura 249: Blood Tap, Death Rune Mastery, Reaping).
 */
module dmangos.world.character.runes;

import dmangos.protocol.spell : SpellRunes;
import dmangos.world.data.clientdata : SpellRuneCostEntry;

/// Whether `player` has the runes of `cost` (none: true).
bool affordsRunes(P)(P player, const(SpellRuneCostEntry)* cost)
{
    return cost is null || player.runes.canPay(cost.runes);
}

/// `cost` paid by `player`: its runes spent and its runic power given; the runes spent, for the spell go.
SpellRunes payRuneCost(P)(P player, const(SpellRuneCostEntry)* cost)
{
    import dmangos.world.core.defines : Power, runicPower;

    SpellRunes shown;
    if (cost is null)
        return shown;
    if (cost.runes != [0, 0, 0] && player.runes.canPay(cost.runes))
    {
        shown.shown = true;
        player.runes.pay(cost.runes, shown.before, shown.after);
        foreach (i, ref progress; shown.progress)
            progress = player.runes.progress(i);
    }
    if (cost.runicPowerGain)
        player.modifyPower(cast(Power) runicPower, cast(int) cost.runicPowerGain);
    return shown;
}

/// A Death Knight's runes: each one's type and the milliseconds till it is ready.
struct Runes
{
    enum size_t count = 6;               ///
    enum uint refreshMs = 10_000;        /// a rune's refresh (`PLAYER_RUNE_REGEN_1`: 0.1 a second)
    enum ubyte blood = 0, unholy = 1, frost = 2, death = 3; /// the types (`RuneType`)

    ubyte[count] type = [blood, blood, unholy, unholy, frost, frost]; ///
    uint[count] leftMs;                  /// 0: ready

    /// The ready runes, a bit each (the spell packets' masks).
    ubyte readyMask() const
    {
        ubyte mask;
        foreach (i; 0 .. count)
            if (leftMs[i] == 0)
                mask |= 1 << i;
        return mask;
    }

    /// How far rune `i`'s refresh is, out of 255 (the packets' byte: 255 ready).
    ubyte progress(size_t i) const
    {
        return cast(ubyte)((refreshMs - (leftMs[i] > refreshMs ? refreshMs : leftMs[i])) * 255 / refreshMs);
    }

    /// Whether a cost of blood, unholy and frost runes can be paid.
    bool canPay(const uint[3] cost) const
    {
        uint short_;
        foreach (t; 0 .. 3)
        {
            const have = ready(cast(ubyte) t);
            if (have < cost[t])
                short_ += cost[t] - have;
        }
        return short_ <= ready(death);
    }

    /// Spends a cost (`canPay` first): the ready runes before and after.
    void pay(const uint[3] cost, out ubyte before, out ubyte after)
    {
        before = readyMask();
        uint short_;
        foreach (t; 0 .. 3)
        {
            uint need = cost[t];
            foreach (i; 0 .. count)
                if (need && type[i] == t && leftMs[i] == 0)
                {
                    leftMs[i] = refreshMs;
                    --need;
                }
            short_ += need;
        }
        foreach (i; 0 .. count)
            if (short_ && type[i] == death && leftMs[i] == 0)
            {
                leftMs[i] = refreshMs;
                --short_;
            }
        after = readyMask();
    }

    /// The refreshes go on by `elapsedMs`.
    void update(uint elapsedMs)
    {
        foreach (ref left; leftMs)
            left = left > elapsedMs ? left - elapsedMs : 0;
    }

    /**
     * Up to `n` refreshing runes of type `runeType` made ready (effect 146, `SPELL_EFFECT_ACTIVATE_RUNE`: Blood Tap,
     * Empower Rune Weapon's three): the runes made ready, a bit each (`SMSG_ADD_RUNE_POWER`).
     */
    uint activate(ubyte runeType, uint n)
    {
        uint mask;
        foreach (i; 0 .. count)
            if (n && type[i] == runeType && leftMs[i])
            {
                leftMs[i] = 0;
                mask |= 1u << i;
                --n;
            }
        return mask;
    }

    private uint ready(ubyte t) const
    {
        uint n;
        foreach (i; 0 .. count)
            if (type[i] == t && leftMs[i] == 0)
                ++n;
        return n;
    }
}

unittest
{
    Runes r;
    assert(r.readyMask == 0x3F && r.canPay([2, 2, 2]) && !r.canPay([3, 0, 0]));
    ubyte before, after;
    r.pay([0, 1, 1], before, after); // Obliterate: the first unholy and frost
    assert(before == 0x3F && after == 0b101011 && r.progress(2) == 0 && r.progress(0) == 255);
    r.update(5000);
    assert(r.progress(2) == 127 && r.readyMask == 0b101011);
    r.type[1] = Runes.death; // a death rune covers a shortfall of any type
    assert(r.canPay([1, 2, 0]) && !r.canPay([2, 2, 0]));
    r.pay([1, 2, 0], before, after);
    assert(after == 0b100000);
    assert(r.activate(Runes.unholy, 1) == 0b100 && r.readyMask == 0b100100);
    r.update(10_000);
    assert(r.readyMask == 0x3F);
}
