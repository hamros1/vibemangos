/**
 * The auras a unit shows in 3.3.5a, where they are no fields: a list by slot, kept with the unit's fields
 * (`UpdateValues`), told with them (`dmangos.protocol.update`) and to the nodes that hold a replica, as numbered words
 * past the fields.
 */
module dmangos.world.objects.shownauras;

import core.time : MonoTime;

enum size_t shownAuraSlots = 255; /// as `dmangos.world.spells.auras.maxAuras`: any byte but 0xFF (no slot)
enum ushort firstAuraWord = 0x8000; /// the number of the first slot's first word
enum size_t wordsPerAura = 6; /// spell; flags, level and stack; caster (2); longest and remaining time

/// The flags of `SMSG_AURA_UPDATE` (the 3.3.5a client's `OnAuraUpdate`; TrinityCore 3.3.5 `AuraFlags`).
enum uint auraShownEffects = 0x07, auraShownSelfCast = 0x08, auraShownPositive = 0x10, auraShownTimed = 0x20,
    auraShownNegative = 0x80;

/// One slot; no spell: empty.
struct ShownAura
{
    uint spell;
    ubyte flags, level, stack;
    ulong caster;
    int longest;   /// milliseconds
    long endsAt;   /// on `nowMs`'s clock

    /// What is left of it, in milliseconds.
    int remaining() const nothrow @nogc @safe
    {
        const left = endsAt - nowMs;
        return left < 0 ? 0 : left > longest ? longest : cast(int) left;
    }

    /// Its words, as a replica's node gets them.
    uint[wordsPerAura] words() const nothrow @nogc @safe
    {
        return [spell, flags | level << 8 | stack << 16, cast(uint) caster, cast(uint)(caster >> 32), longest, remaining];
    }

    /// Takes word `i`.
    void setWord(size_t i, uint value) nothrow @nogc @safe
    {
        final switch (i)
        {
        case 0: spell = value; break;
        case 1:
            flags = value & 0xFF;
            level = value >> 8 & 0xFF;
            stack = value >> 16 & 0xFF;
            break;
        case 2: caster = (caster & ~ulong(uint.max)) | value; break;
        case 3: caster = (caster & uint.max) | ulong(value) << 32; break;
        case 4: longest = value; break;
        case 5: endsAt = nowMs + cast(int) value; break;
        }
    }
}

/// The time in milliseconds.
long nowMs() nothrow @nogc @safe
{
    return MonoTime.currTime.ticks / (MonoTime.ticksPerSecond / 1000);
}

/// A unit's.
struct ShownAuras
{
    private ShownAura[] slots; // up to the highest slot used; none until the first
    private ulong[(shownAuraSlots + 63) / 64] changed;

    ///
    bool empty() const pure nothrow @nogc @safe
    {
        foreach (ref s; slots)
            if (s.spell)
                return false;
        return true;
    }

    /// Slot `i`.
    ShownAura opIndex(size_t i) const pure nothrow @nogc @safe
    {
        return i < slots.length ? slots[i] : ShownAura.init;
    }

    /// Slot `i` becomes `aura`.
    void set(size_t i, ShownAura aura) nothrow @safe
    in (i < shownAuraSlots)
    {
        own(i);
        slots[i] = aura;
        changed[i / 64] |= 1UL << i % 64;
    }

    /// Word `number` (from `firstAuraWord`) of a replica becomes `value`; another number is ignored.
    void setWord(size_t number, uint value) nothrow @safe
    {
        if (number < firstAuraWord || number >= firstAuraWord + shownAuraSlots * wordsPerAura)
            return;
        const at = number - firstAuraWord, i = at / wordsPerAura;
        own(i);
        slots[i].setWord(at % wordsPerAura, value);
        changed[i / 64] |= 1UL << i % 64;
    }

    /// Whether slot `i` changed since `clearChanges`.
    bool slotChanged(size_t i) const pure nothrow @nogc @safe
    {
        return i < shownAuraSlots && (changed[i / 64] >> i % 64 & 1) != 0;
    }

    ///
    @property bool hasChanges() const pure nothrow @nogc @safe
    {
        foreach (word; changed)
            if (word)
                return true;
        return false;
    }

    ///
    void clearChanges() pure nothrow @nogc @safe
    {
        changed[] = 0;
    }

    private void own(size_t i) pure nothrow @safe
    {
        if (i >= slots.length)
            slots.length = i + 1;
    }
}

unittest
{
    ShownAuras a, b;
    assert(a.empty && !a.hasChanges);
    a.set(3, ShownAura(1243, 0x31, 60, 1, 0xF130_0000_0000_0007, 60_000, nowMs + 30_000));
    assert(a.slotChanged(3) && !a.slotChanged(2));
    foreach (i, word; a[3].words)
        b.setWord(firstAuraWord + 3 * wordsPerAura + i, word);
    assert(b[3].spell == 1243 && b[3].flags == 0x31 && b[3].level == 60 && b[3].stack == 1);
    assert(b[3].caster == 0xF130_0000_0000_0007 && b[3].longest == 60_000);
    // A raid boss's 200th debuff (3.3.5a: any slot up to 254).
    a.clearChanges();
    a.set(200, ShownAura(1243));
    assert(a.slotChanged(200) && !a.slotChanged(3) && a[200].spell == 1243 && a[254].spell == 0);
    assert(b[3].remaining > 29_000 && b[3].remaining <= 30_000);
    b.setWord(5, 1);
    b.set(3, ShownAura.init);
    assert(b.empty);
}
