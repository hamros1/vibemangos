/**
 * 3.3.5a: a Death Knight's six runes (two blood, two unholy, two frost), spent by its spells (`SpellRuneCost.dbc`) and
 * ready again ten seconds later, all of them at once (3.3.5a's client: `CGRuneInfo`, baaronz/decomp RuneInfo.cpp).
 *
 * A spell's cost is checked as the client checks it (`CGRuneInfo::HasRunesForSpell`): each type's shortfall summed,
 * then covered by death runes. The runes spent are the first ready of each type, then death runes (TrinityCore
 * 3.3.5's `Spell::TakeRunePower`). A spell that misses its target gives no runic power, and its runes are ready
 * again in 1.5 seconds (TrinityCore's `RUNE_MISS_COOLDOWN`). Aura 249 (`SPELL_AURA_CONVERT_RUNE`: Blood Tap's, the
 * only one in 3.3.5a's data) makes ready runes death runes while it lasts, spent or not (TrinityCore's
 * `RestoreBaseRune` keeps a rune a live, non-passive aura converted). Left: the talents that make spent runes death
 * runes (Death Rune Mastery, Reaping, Blood of the North: procs in TrinityCore's `HandleAuraProc`).
 */
module dmangos.world.character.runes;

import dmangos.protocol.spell : SpellRunes;
import dmangos.world.data.clientdata : SpellRuneCostEntry;

/// Whether `player` has the runes of `cost` (none: true).
bool affordsRunes(P)(P player, const(SpellRuneCostEntry)* cost)
{
    return cost is null || player.runes.canPay(cost.runes);
}

/**
 * Spell cost `costId` (`SpellRuneCost.dbc`) paid by `player`: its runes spent and, unless `target` is among the
 * `results` missed, its runic power given; the runes spent, for the spell go.
 */
SpellRunes payRuneCost(P, D, R)(P player, D clientData, uint costId, const R[] results, ulong target)
{
    import dmangos.world.spells.casting : SpellMissInfo;
    import std.algorithm.searching : any;

    const cost = clientData.spellRuneCosts.lookup(costId);
    const missed = results.any!(r => r.guid == target && r.miss != SpellMissInfo.none);
    import dmangos.world.core.defines : Power, runicPower;

    SpellRunes shown;
    if (cost is null)
        return shown;
    if (cost.runes != [0, 0, 0] && player.runes.canPay(cost.runes))
    {
        shown.shown = true;
        player.runes.pay(cost.runes, shown.before, shown.after, missed);
        foreach (i, ref progress; shown.progress)
            progress = player.runes.progress(i);
    }
    if (cost.runicPowerGain && !missed)
        player.modifyPower(cast(Power) runicPower, cast(int) cost.runicPowerGain);
    return shown;
}

/// Aura 249 of `aura` on or off player `me`: its runes made death runes, or turned back, and the client told (3.3.5a).
void convertRunesByAura(C, A)(C me, A aura, bool apply)
{
    import dmangos.clientversion : isWotlk;
    import dmangos.protocol.spell : convertRune;
    import dmangos.world.spells.ids : AuraType;

    static if (isWotlk)
    foreach (i; 0 .. 3)
        if (aura.effects & (1 << i) && aura.type(i) == AuraType.convertRune)
            foreach (rune; me.state.runes.convertByAura(aura.spell.id, cast(ubyte) aura.misc(i),
                    cast(ubyte) aura.spell.casting.miscValueB[i], aura.amount[i] > 0 ? aura.amount[i] : 1, apply))
                me.deliver(convertRune(rune, me.state.runes.type[rune]));
}

/// A Death Knight's runes: each one's type and the milliseconds till it is ready.
struct Runes
{
    enum size_t count = 6;               ///
    enum uint refreshMs = 10_000;        /// a rune's refresh (`PLAYER_RUNE_REGEN_1`: 0.1 a second)
    enum uint missedMs = 1500;           /// a missed spell's runes' (`RUNE_MISS_COOLDOWN`)
    enum ubyte blood = 0, unholy = 1, frost = 2, death = 3; /// the types (`RuneType`)

    ubyte[count] type = [blood, blood, unholy, unholy, frost, frost]; ///
    ubyte[count] base = [blood, blood, unholy, unholy, frost, frost]; /// each one's own type
    uint[count] leftMs;                  /// 0: ready
    uint[count] convertedBy;             /// the aura (its spell) that made a rune another type; 0: none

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
    void pay(const uint[3] cost, out ubyte before, out ubyte after, bool missed = false)
    {
        const spentMs = missed ? missedMs : refreshMs;
        before = readyMask();
        uint short_;
        foreach (t; 0 .. 3)
        {
            uint need = cost[t];
            foreach (i; 0 .. count)
                if (need && type[i] == t && leftMs[i] == 0)
                {
                    leftMs[i] = spentMs;
                    --need;
                }
            short_ += need;
        }
        foreach (i; 0 .. count)
            if (short_ && type[i] == death && leftMs[i] == 0)
            {
                leftMs[i] = spentMs;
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

    /**
     * Aura 249 of spell `aura`: on, up to `n` ready runes of type `from` made `to`; off, those it made turned back.
     * The runes whose type changed (`SMSG_CONVERT_RUNE` each).
     */
    ubyte[] convertByAura(uint aura, ubyte from, ubyte to, uint n, bool apply)
    {
        ubyte[] changed;
        foreach (ubyte i; 0 .. count)
            if (apply ? n && type[i] == from && leftMs[i] == 0 && !convertedBy[i] : convertedBy[i] == aura)
            {
                type[i] = apply ? to : base[i];
                convertedBy[i] = apply ? aura : 0;
                changed ~= i;
                if (apply)
                    --n;
            }
        return changed;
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
    r.type[1] = Runes.blood;
    // Blood Tap: a ready blood rune made a death rune, kept one when spent, turned back when the aura goes
    assert(r.convertByAura(45_529, Runes.blood, Runes.death, 1, true) == [0] && r.type[0] == Runes.death);
    r.pay([0, 0, 1], before, after, true); // missed: the frost rune back in 1.5 s
    assert(r.leftMs[4] == Runes.missedMs && r.progress(4) == 216);
    r.pay([1, 0, 0], before, after); // a blood rune, the death rune kept for a shortfall
    assert(r.type[0] == Runes.death && r.leftMs[1] == Runes.refreshMs);
    assert(r.convertByAura(45_529, 0, 0, 0, false) == [0] && r.type[0] == Runes.blood);
}
