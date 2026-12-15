/**
 * Aura states (`UNIT_FIELD_AURASTATE`): the flags a unit carries for a while after something happened to it,
 * which the client reads to let a spell be cast at all. A spell's `CasterAuraState` names one the caster must
 * have (Revenge after a dodge, a parry or a block; Judgement while a seal lasts), its `TargetAuraState` one its
 * target must have (Execute below a fifth of its health): the client greys the spell out without it and sends
 * no cast, so the server only keeps the flags right, as CMaNGOS does (`Unit::ModifyAuraState`; it does not
 * check them again at the cast).
 *
 * Who sets which: the health rule here, for every unit as its health changes (`UpdateValues`); the defensive
 * states as a swing is dodged, parried or blocked (`dmangos.world.spells.classspells`, for four seconds: the
 * reactive timers); Judgement's while a seal is on (also there); frozen while a frost root or stun is.
 */
module dmangos.world.spells.aurastate;

/// CMaNGOS's `AuraState` (1.12 has these; 6 is unused, and 7 is the hunter's parry).
enum AuraState : ubyte
{
    defense = 1,             /// AURA_STATE_DEFENSE: it dodged, parried or blocked (Revenge, Overpower's warrior side)
    healthless20Percent = 2, /// AURA_STATE_HEALTHLESS_20_PERCENT: under a fifth of its health (Execute, Hammer of Wrath)
    berserking = 3,          /// AURA_STATE_BERSERKING: the troll's racial, after a crit taken
    frozen = 4,              /// AURA_STATE_FROZEN: rooted or stunned by frost (Shatter)
    judgement = 5,           /// AURA_STATE_JUDGEMENT: a seal is on (Judgement)
    hunterParry = 7,         /// AURA_STATE_HUNTER_PARRY: a hunter parried (Counterattack)
    // 2.4.3's (CMaNGOS-tbc's names; which spells ask for each is Spell.dbc's `CasterAuraState`, `TargetAuraState` and
    // their "not" columns; 1.12's spells ask for none of these):
    victoryRush = 10,        /// AURA_STATE_WARRIOR_VICTORY_RUSH, AURA_STATE_HUNTER_CRIT_STRIKE: Victory Rush, Kill Command
    crit = 11,               /// AURA_STATE_CRIT: Rampage, "only after scoring a critical hit"
    faerieFire = 12,         /// AURA_STATE_FAERIE_FIRE: under Faerie Fire (no stealth, no invisibility)
    healthless35Percent = 13,/// AURA_STATE_HEALTHLESS_35_PERCENT: under 35% of its health (Dirty Deeds, Ardent Defender)
    conflagrate = 14,        /// AURA_STATE_CONFLAGRATE: under the caster's Immolate (Conflagrate)
    swiftmend = 15,          /// AURA_STATE_SWIFTMEND: under a Rejuvenation or Regrowth (Swiftmend)
    deadlyPoison = 16,       /// AURA_STATE_DEADLY_POISON: under the caster's Deadly Poison (Envenom)
    forbearance = 17,        /// AURA_STATE_FORBEARANCE: under Forbearance (no Divine Shield, Avenging Wrath ...)
    weakenedSoul = 18,       /// AURA_STATE_WEAKENED_SOUL: under Weakened Soul (no Power Word: Shield)
    hypothermia = 19,        /// AURA_STATE_HYPOTHERMIA: under Hypothermia (no Ice Block)
}

/**
 * The 2.4.3 state an aura of `spell` (its id, family and family flags, from Spell.dbc) gives the unit it is on, or 0:
 * Faerie Fire (druid 0x400), Immolate (warlock 0x4), Rejuvenation and Regrowth (druid 0x10, 0x40), Deadly Poison
 * (rogue 0x10000), Forbearance (25771), Weakened Soul (6788), Hypothermia (41425).
 */
AuraState stateOfAura(uint id, uint family, ulong flags) pure nothrow @nogc @safe
{
    enum uint mage = 3, warlock = 5, druid = 7, rogue = 8;
    switch (id)
    {
    case 25771: return AuraState.forbearance;
    case 6788: return AuraState.weakenedSoul;
    case 41425: return AuraState.hypothermia;
    default: break;
    }
    if (family == druid && (flags & 0x400))
        return AuraState.faerieFire;
    if (family == warlock && (flags & 0x4))
        return AuraState.conflagrate;
    if (family == druid && (flags & 0x50))
        return AuraState.swiftmend;
    if (family == rogue && (flags & 0x10000))
        return AuraState.deadlyPoison;
    return cast(AuraState) 0;
}

/// Whether the state is the caster's own aura's on the unit (Conflagrate needs its own Immolate, Envenom its poison).
bool stateIsPerCaster(AuraState state) pure nothrow @nogc @safe
{
    return state == AuraState.conflagrate || state == AuraState.deadlyPoison;
}

/**
 * Whether a unit holds `state` for a spell of `caster`: those its field shows (`flags`: `UNIT_FIELD_AURASTATE`), under
 * 35% of its health, or one of its auras' (each a spell's id, family and flags, and its caster) giving it.
 */
bool holdsAuraState(AuraState state, uint flags, uint health, uint maxHealth, const(uint)[] auraIds,
    const(uint)[] families, const(ulong)[] familyFlags, const(ulong)[] casters, ulong caster) pure nothrow @nogc @safe
{
    if (state == AuraState.healthless35Percent)
        return health > 0 && health < maxHealth * 0.35f;
    if (flags & auraStateFlag(state)) // a state set in the field (a script's: Fel Rage's Hypothermia)
        return true;
    if (state < AuraState.faerieFire || state > AuraState.hypothermia)
        return (flags & auraStateFlag(state)) != 0;
    foreach (i, id; auraIds)
        if (stateOfAura(id, families[i], familyFlags[i]) == state && (!stateIsPerCaster(state) || casters[i] == caster))
            return true;
    return false;
}

/// The state's bit in `UNIT_FIELD_AURASTATE` (`convertEnumToFlag`: state n is bit n - 1).
uint auraStateFlag(AuraState state) pure nothrow @nogc @safe
{
    return 1u << (state - 1);
}

/// `flags` with `state` on or off.
uint withAuraState(uint flags, AuraState state, bool on) pure nothrow @nogc @safe
{
    return on ? flags | auraStateFlag(state) : flags & ~auraStateFlag(state);
}

/// Whether `health` of `maxHealth` is under a fifth (alive: a dead unit has no such state).
bool healthless20Percent(uint health, uint maxHealth) pure nothrow @nogc @safe
{
    return health > 0 && health < maxHealth * 0.20f;
}

///
unittest
{
    assert(auraStateFlag(AuraState.defense) == 1 && auraStateFlag(AuraState.judgement) == 0x10);
    assert(withAuraState(0, AuraState.healthless20Percent, true) == 2);
    assert(withAuraState(3, AuraState.defense, false) == 2);
    assert(healthless20Percent(19, 100) && !healthless20Percent(20, 100) && !healthless20Percent(0, 100));
}

unittest
{
    // Immolate (348) of caster 7 on a unit: Conflagrate's state for 7, not for 8; a Rejuvenation's for anyone
    const uint[] ids = [348, 774];
    const uint[] families = [5, 7];
    const ulong[] flags = [0x4, 0x10], casters = [7, 9];
    assert(holdsAuraState(AuraState.conflagrate, 0, 50, 100, ids, families, flags, casters, 7));
    assert(!holdsAuraState(AuraState.conflagrate, 0, 50, 100, ids, families, flags, casters, 8));
    assert(holdsAuraState(AuraState.swiftmend, 0, 50, 100, ids, families, flags, casters, 8));
    assert(!holdsAuraState(AuraState.deadlyPoison, 0, 50, 100, ids, families, flags, casters, 7));
    assert(holdsAuraState(AuraState.healthless35Percent, 0, 34, 100, null, null, null, null, 0));
    assert(holdsAuraState(AuraState.crit, auraStateFlag(AuraState.crit), 100, 100, null, null, null, null, 0));
    assert(stateOfAura(25771, 10, 0) == AuraState.forbearance && stateOfAura(1, 0, 0) == 0);
    // a state a script set in the field holds, whatever the auras (Fel Rage 3's Hypothermia)
    assert(holdsAuraState(AuraState.hypothermia, auraStateFlag(AuraState.hypothermia), 100, 100, null, null, null, null, 0));
    assert(!holdsAuraState(AuraState.hypothermia, 0, 100, 100, null, null, null, null, 0));
}
