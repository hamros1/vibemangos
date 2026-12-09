/**
 * 3.3.5a: a Death Knight's six runes (two blood, two unholy, two frost), spent by its spells (`SpellRuneCost.dbc`) and
 * ready again ten seconds later, all of them at once (3.3.5a's client: `CGRuneInfo`, baaronz/decomp RuneInfo.cpp).
 *
 * A spell's cost is checked as the client checks it (`CGRuneInfo::HasRunesForSpell`): each type's shortfall summed,
 * then covered by death runes. The runes spent are the first ready of each type, then death runes (TrinityCore
 * 3.3.5's `Spell::TakeRunePower`). A spell that misses its target gives no runic power, and its runes are ready
 * again in 1.5 seconds (TrinityCore's `RUNE_MISS_COOLDOWN`). Aura 249 (`SPELL_AURA_CONVERT_RUNE`: Blood Tap's, the
 * only one in 3.3.5a's data) makes ready runes death runes while it lasts, spent or not (TrinityCore's
 * `RestoreBaseRune` keeps a rune a live, non-passive aura converted). The talents Reaping, Blood of the North and
 * Death Rune Mastery (aura 226, a 30-second period) make the runes a strike just spent death runes (`runeTalentProc`);
 * a passive aura's death rune turns back when spent on a hit, or as the period ends (TrinityCore's
 * `HandlePeriodicDummyAuraTick`): 30 seconds after the aura's latest proc.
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
SpellRunes payRuneCost(C, D, R)(C me, D clientData, uint costId, const R[] results, ulong target)
{
    auto player = me.state;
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
        tellConverted(me, player.runes.pay(cost.runes, shown.before, shown.after, missed));
        foreach (i, ref progress; shown.progress)
            progress = player.runes.progress(i);
    }
    if (cost.runicPowerGain && !missed)
        player.modifyPower(cast(Power) runicPower, cast(int) cost.runicPowerGain);
    return shown;
}

/**
 * `aura` on or off player `me` (3.3.5a): aura 249's runes made death runes, or turned back, and the client told; a
 * presence's or a rune refresh aura's changes (`presenceChanged`, `refreshRates`).
 */
void convertRunesByAura(C, A)(C me, A aura, bool apply)
{
    import dmangos.clientversion : isWotlk;
    import dmangos.protocol.spell : convertRune;
    import dmangos.world.spells.ids : AuraType;

    static if (isWotlk)
    {
        foreach (i; 0 .. 3)
            if (apply && aura.effects & (1 << i) && aura.type(i) == AuraType.convertRune)
                tellConverted(me, me.state.runes.convertByAura(aura.spell.id, cast(ubyte) aura.misc(i),
                    cast(ubyte) aura.spell.casting.miscValueB[i], aura.amount[i] > 0 ? aura.amount[i] : 1));
        if (!apply) // (Blood Tap's, a talent's)
            tellConverted(me, me.state.runes.revert(aura.spell.id));
        presenceChanged(me, aura.spell.id);
        foreach (i; 0 .. 3)
            if (aura.effects & (1 << i) && aura.type(i) == AuraType.modPowerRegenPercent && aura.misc(i) == runePower)
                return refreshRates(me);
    }
}

private enum uint runePower = 5; // (`POWER_RUNE`)

/**
 * Each rune type's refresh (`Runes.refreshOf`) by the player's auras 110 of rune power, the type their second misc
 * value, each `amount`% shorter (TrinityCore 3.3.5's `GetRuneTypeBaseCooldown`: Improved Unholy Presence's "your
 * runes finish their cooldowns $s2% faster"), and the client's refresh rates (`PLAYER_RUNE_REGEN_1`) with them.
 */
void refreshRates(C)(C me)
{
    import dmangos.world.spells.ids : AuraType;

    float[3] factor = 1;
    foreach (aura; me.state.auras.list)
        foreach (i; 0 .. 3)
            if (aura.effects & (1 << i) && aura.type(i) == AuraType.modPowerRegenPercent && aura.misc(i) == runePower)
                if (aura.spell.casting.miscValueB[i] < 3)
                    factor[aura.spell.casting.miscValueB[i]] *= 1 - aura.amount[i] / 100.0f;
    foreach (t; 0 .. 3)
    {
        me.state.runes.refreshOf[t] = cast(uint)(Runes.refreshMs * (factor[t] > 0 ? factor[t] : 0.01f));
        me.state.values.setRuneRefreshRate(t, 1000.0f / me.state.runes.refreshOf[t]);
    }
}

/**
 * A presence or Improved Unholy Presence (`spell`) on or off: Unholy Presence's movement speed (49772: "movement speed
 * by $49772s1%", its tooltip) while in it, or with the talent in Blood or Frost Presence at its first value ("you
 * retain $s1% increased movement speed from Unholy Presence"); and in Unholy Presence, the talent's faster runes
 * (63622, each rune type's at its second value: "your runes finish their cooldowns $s2% faster in Unholy Presence").
 * The two are cast anew, as the presence is now.
 */
void presenceChanged(C)(C me, uint spell)
{
    import std.algorithm.comparison : among;
    import dmangos.world.spells.casting : effectValue;
    import dmangos.world.spells.classspells : CustomValues;

    enum uint bloodPresence = 48266, frostPresence = 48263, unholyPresence = 48265, unholySpeed = 49772,
        fasterRunes = 63622, talentRank1 = 50391, talentRank2 = 50392;
    if (!spell.among(bloodPresence, frostPresence, unholyPresence, talentRank1, talentRank2))
        return;
    foreach (aura; me.state.auras.list.dup)
        if (aura.spell.id == unholySpeed || aura.spell.id == fasterRunes)
            me.auras.removeAura(aura);
    auto talent = me.state.auras.find(talentRank2);
    talent = talent is null ? me.state.auras.find(talentRank1) : talent;
    const guid = me.state.guid;
    if (me.state.auras.find(unholyPresence) !is null)
    {
        me.classRules.castCustom(unholySpeed, guid);
        if (talent !is null)
        {
            const faster = effectValue(*talent.spell, 1, me.state.level, 0);
            me.classRules.castCustom(fasterRunes, guid, CustomValues([faster, faster, faster], 0b111));
        }
    }
    else if (talent !is null && (me.state.auras.find(bloodPresence) || me.state.auras.find(frostPresence)))
        me.classRules.castCustom(unholySpeed, guid, CustomValues.first(effectValue(*talent.spell, 0, me.state.level, 0)));
}

/// The client told of the runes of `mask` (a bit each) whose type changed (`SMSG_CONVERT_RUNE` each).
void tellConverted(C)(C me, ubyte mask)
{
    import dmangos.protocol.spell : convertRune;

    foreach (ubyte i; 0 .. Runes.count)
        if (mask & (1 << i))
            me.deliver(convertRune(i, me.state.runes.type[i]));
}

/**
 * Aura 226 of a Death Knight's talent procced on `hit` (its chance rolled): Reaping and Blood of the North make the
 * blood rune Blood Strike or Pestilence just spent a death rune, Death Rune Mastery the two others Death Strike or
 * Obliterate did (TrinityCore 3.3.5's `HandleAuraProc` by icon, its `spell_proc` masks); none from a death rune spent.
 * True if a rune changed.
 */
bool runeTalentProc(C, A, H)(C me, A aura, const ref H hit)
{
    import dmangos.clientversion : isWotlk;

    static if (isWotlk)
    {
        import dmangos.world.spells.classspells : ofFamily, SpellFamily;

        enum uint reapingIcon = 22, bloodOfTheNorthIcon = 3041, deathRuneMasteryIcon = 2622;
        enum ulong bloodStrikePestilence = 0x0001_0000_0040_0000, deathStrikeObliterate = 0x0002_0000_0000_0010;
        const icon = aura.spell.casting.spellIconId;
        const mastery = icon == deathRuneMasteryIcon;
        if (hit.spell is null || !(mastery || icon == reapingIcon || icon == bloodOfTheNorthIcon)
                || !ofFamily(hit.spell, SpellFamily.deathKnight, mastery ? deathStrikeObliterate : bloodStrikePestilence))
            return false;
        const changed = me.state.runes.convertSpent(aura.spell.id, mastery, mastery ? 2 : 1);
        tellConverted(me, changed);
        return changed != 0;
    }
    else
        return false;
}

/// A Death Knight's runes: each one's type and the milliseconds till it is ready.
struct Runes
{
    enum size_t count = 6;               ///
    enum uint refreshMs = 10_000;        /// a rune's refresh (`PLAYER_RUNE_REGEN_1`: 0.1 a second)
    enum uint missedMs = 1500;           /// a missed spell's runes' (`RUNE_MISS_COOLDOWN`)
    enum ubyte blood = 0, unholy = 1, frost = 2, death = 3; /// the types (`RuneType`)

    /// Each base type's refresh, shorter by aura 110's rune part (`refreshRates`: Improved Unholy Presence).
    uint[3] refreshOf = [refreshMs, refreshMs, refreshMs];

    ubyte[count] type = [blood, blood, unholy, unholy, frost, frost]; ///
    ubyte[count] base = [blood, blood, unholy, unholy, frost, frost]; /// each one's own type
    uint[count] leftMs;                  /// 0: ready
    uint[count] convertedBy;             /// the aura (its spell) that made a rune another type; 0: none
    uint[count] revertMs;                /// a talent's death rune: till it turns back (0: kept while its aura lasts)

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
        const full = refreshOf[base[i]];
        return cast(ubyte)((full - (leftMs[i] > full ? full : leftMs[i])) * 255 / full);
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

    /// Spends a cost (`canPay` first): the ready runes before and after; the talents' death runes spent on a hit
    /// turned back (returned, a bit each).
    ubyte pay(const uint[3] cost, out ubyte before, out ubyte after, bool missed = false)
    {
        ubyte reverted;
        before = readyMask();
        uint short_;
        foreach (t; 0 .. 3)
        {
            uint need = cost[t];
            foreach (i; 0 .. count)
                if (need && type[i] == t && leftMs[i] == 0)
                {
                    leftMs[i] = missed ? missedMs : refreshOf[base[i]];
                    --need;
                }
            short_ += need;
        }
        foreach (i; 0 .. count)
            if (short_ && type[i] == death && leftMs[i] == 0)
            {
                leftMs[i] = missed ? missedMs : refreshOf[base[i]];
                --short_;
                if (revertMs[i] && !missed)
                    reverted |= turnBack(cast(ubyte) i);
            }
        after = readyMask();
        return reverted;
    }

    /// The refreshes go on by `elapsedMs`; the talents' death runes whose time is up turn back (returned, a bit each).
    ubyte update(uint elapsedMs)
    {
        ubyte reverted;
        foreach (ubyte i; 0 .. count)
        {
            leftMs[i] = leftMs[i] > elapsedMs ? leftMs[i] - elapsedMs : 0;
            if (revertMs[i])
            {
                revertMs[i] = revertMs[i] > elapsedMs ? revertMs[i] - elapsedMs : 0;
                if (!revertMs[i])
                    reverted |= turnBack(i);
            }
        }
        return reverted;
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

    /// Aura 249 of spell `aura`: up to `n` ready runes of type `from` made `to` (returned, a bit each).
    ubyte convertByAura(uint aura, ubyte from, ubyte to, uint n)
    {
        ubyte changed;
        foreach (ubyte i; 0 .. count)
            if (n && type[i] == from && leftMs[i] == 0 && !convertedBy[i])
            {
                type[i] = to;
                convertedBy[i] = aura;
                changed |= 1 << i;
                --n;
            }
        return changed;
    }

    /**
     * A talent's proc (aura `aura`): up to `n` runes just spent (blood ones, or with `notBlood` the others; not death
     * runes) made death runes for 30 seconds, and its earlier ones' time begun again (returned, a bit each).
     */
    ubyte convertSpent(uint aura, bool notBlood, uint n)
    {
        enum uint periodMs = 30_000;
        ubyte changed;
        foreach (ubyte i; 0 .. count)
        {
            if (convertedBy[i] == aura && revertMs[i])
                revertMs[i] = periodMs;
            else if (n && type[i] != death && (base[i] == blood) != notBlood && leftMs[i] == refreshMs)
            {
                type[i] = death;
                convertedBy[i] = aura;
                revertMs[i] = periodMs;
                changed |= 1 << i;
                --n;
            }
        }
        return changed;
    }

    /// The runes aura `aura` made another type turned back (returned, a bit each).
    ubyte revert(uint aura)
    {
        ubyte changed;
        foreach (ubyte i; 0 .. count)
            if (aura && convertedBy[i] == aura)
                changed |= turnBack(i);
        return changed;
    }

    private ubyte turnBack(ubyte i)
    {
        type[i] = base[i];
        convertedBy[i] = revertMs[i] = 0;
        return cast(ubyte)(1 << i);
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
    assert(r.convertByAura(45_529, Runes.blood, Runes.death, 1) == 1 && r.type[0] == Runes.death);
    r.pay([0, 0, 1], before, after, true); // missed: the frost rune back in 1.5 s
    assert(r.leftMs[4] == Runes.missedMs && r.progress(4) == 216);
    r.pay([1, 0, 0], before, after); // a blood rune, the death rune kept for a shortfall
    assert(r.type[0] == Runes.death && r.leftMs[1] == Runes.refreshMs);
    assert(r.revert(45_529) == 1 && r.type[0] == Runes.blood);
    // Death Rune Mastery: Obliterate's frost and unholy runes made death runes, turned back when spent or in 30 s
    r = Runes.init;
    r.pay([0, 1, 1], before, after);
    assert(r.convertSpent(50_034, true, 2) == 0b10100 && r.type[2] == Runes.death && r.type[4] == Runes.death);
    r.update(10_000);
    assert(r.pay([1, 2, 0], before, after) == 0b100 && r.type[2] == Runes.unholy && r.type[4] == Runes.death);
    assert(r.update(20_000) == 0b10000 && r.type[4] == Runes.frost);
}
