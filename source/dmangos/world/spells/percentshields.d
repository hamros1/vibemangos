/**
 * 3.3.5a's school absorbs whose amount is a share of the damage, not points (docs/wotlk-survey/
 * class-spells-audit-2026-12-10.md, C7). Their tooltips:
 * $(UL
 * $(LI Anti-Magic Shell (48707): "absorbing $48707s1% of the damage dealt by harmful spells (up to a maximum of $s2%
 *   of the Death Knight's health) ... Damage absorbed by Anti-Magic Shell energizes the Death Knight with additional
 *   runic power": the cap is its second effect's amount, made a share of the maximum health as it goes on
 *   (`antiMagicShellCap`); the runic power a fifth of what it took, by 49088 (how much: TrinityCore 3.3.5's, the
 *   tooltip says none).)
 * $(LI Anti-Magic Zone (50461): "reduces spell damage done to party or raid members inside it by $50461s1% ... until
 *   it absorbs ${$51052m1+2*$AP}": its share, each member's aura up to 51052's amount (the attack power's part not
 *   known where the zone casts it).)
 * $(LI Will of the Necropolis (52284 to 52286): "Damage that would take you below $s1% health or taken while you
 *   are at $s1% health is reduced by $52284s1%" (its talent's tooltip, 35%): the whole blow's share.)
 * $(LI Ardent Defender (31850 to 31852): "Damage that takes you below 35% health is reduced by $s1%. In addition,
 *   attacks which would otherwise kill you cause you to be healed by up to $s2% of your maximum health (amount healed
 *   based on defense). This healing effect cannot occur more often than once every $66233d": the part of the blow
 *   below 35% (all of it once below); a killing blow taken whole and the paladin healed (66235) by its share times
 *   the defense over the level's most plus 140 (TrinityCore 3.3.5's reading of "based on defense"), 66233 its
 *   wait.)
 * $(LI Astral Shift (51474, 51478, 51479): "When stunned, feared or silenced you shift into the Astral Plane reducing all
 *   damage taken by $s1%"; Nerves of Steel (31130, 31131), so while stunned
 *   or feared; Primal Tenacity (33851, 33852, 33957): "reduces all damage taken while stunned by $s2% while in
 *   cat form"; a moonkin's (69366): as much while stunned; Spell Deflection (49145, 49495, 49497): "a chance equal to your
 *   Parry chance of taking $s1% less damage from a direct damage spell" (here from its ticks too).)
 * $(LI Guardian Spirit (47788): nothing of a blow but a killing one: `dmangos.world.spells.glyphs.guardianSpirit`.))
 */
module dmangos.world.spells.percentshields;

import dmangos.world.combat.unit : UnitKind, UnitRef;
import dmangos.world.core.defines : UnitFlags;
import dmangos.world.spells.auras : Aura;
import dmangos.world.spells : SpellInfo;

/// The kinds.
enum PercentShield : ubyte
{
    none, antiMagicShell, antiMagicZone, willOfTheNecropolis, ardentDefender, astralShift, nervesOfSteel, whileStunned,
    spellDeflection, guardianSpirit,
}

/// A school absorb's kind (none: it absorbs points).
PercentShield percentShieldOf(const(SpellInfo)* spell) pure nothrow @nogc @safe
{
    import dmangos.clientversion : isWotlk;

    if (!isWotlk)
        return PercentShield.none;
    switch (spell.id)
    {
    case 48_707: return PercentShield.antiMagicShell;
    case 50_461: return PercentShield.antiMagicZone;
    case 52_284, 52_285, 52_286: return PercentShield.willOfTheNecropolis;
    case 31_850, 31_851, 31_852: return PercentShield.ardentDefender;
    case 51_474, 51_478, 51_479: return PercentShield.astralShift;
    case 31_130, 31_131: return PercentShield.nervesOfSteel;
    case 33_851, 33_852, 33_957, 69_366: return PercentShield.whileStunned;
    case 49_145, 49_495, 49_497: return PercentShield.spellDeflection;
    case 47_788: return PercentShield.guardianSpirit;
    default: return PercentShield.none;
    }
}

/// Whether `unit` is a druid in cat form.
private bool inCatForm(UnitRef unit)
{
    enum uint catForm = 768;
    return unit.kind == UnitKind.player && unit.session.state.auras.find(catForm) !is null;
}

/// Anti-Magic Shell's cap as it goes on: its second effect's share (`percent`) of the Death Knight's health.
int antiMagicShellCap(uint maxHealth, int percent) pure nothrow @nogc @safe
{
    return cast(int)(cast(long) maxHealth * percent / 100);
}

/**
 * What effect `i` of `aura` (a percent shield of `kind`) on `unit` takes of `damage`; `spent` when it is used up.
 * Its runic power, heal and wait go with it.
 */
uint percentShieldTake(PercentShield kind, UnitRef unit, Aura aura, size_t i, uint damage, ref bool spent)
{
    import dmangos.world.spells.classspells : CustomValues;

    enum uint runicPower = 49_088, ardentHeal = 66_235, ardentWait = 66_233;
    enum zoneCap = 10_000; // (51052's first amount, Spell.dbc: its "$51052m1")
    auto values = unit.fields;
    const health = values.health, most = values.maxHealth;
    const share = aura.amount[i];
    final switch (kind)
    {
    case PercentShield.none, PercentShield.guardianSpirit:
        return 0;
    case PercentShield.astralShift:
        enum shifting = UnitFlags.stunned | UnitFlags.fleeing | UnitFlags.silenced;
        return values.unitFlags & shifting ? cast(uint)(cast(long) damage * share / 100) : 0;
    case PercentShield.nervesOfSteel:
        return values.unitFlags & (UnitFlags.stunned | UnitFlags.fleeing)
            ? cast(uint)(cast(long) damage * share / 100) : 0;
    case PercentShield.whileStunned: // (a talent in cat form only; the moonkin's passive goes with its form)
        enum uint moonkin = 69_366;
        return (values.unitFlags & UnitFlags.stunned) && (aura.spell.id == moonkin || inCatForm(unit))
            ? cast(uint)(cast(long) damage * share / 100) : 0;
    case PercentShield.spellDeflection:
    {
        import std.random : uniform01;

        return unit.kind == UnitKind.player && uniform01(unit.map.random) * 100 < unit.session.state.chances.parry
            ? cast(uint)(cast(long) damage * share / 100) : 0;
    }
    case PercentShield.antiMagicShell, PercentShield.antiMagicZone:
        enum cap = 1; // (the effect whose amount holds what is left: Anti-Magic Shell's second; the zone has one)
        if (kind == PercentShield.antiMagicZone && aura.amount[cap] == 0)
            aura.amount[cap] = zoneCap;
        uint take = cast(uint)(cast(long) damage * share / 100);
        if (take > aura.amount[cap])
            take = aura.amount[cap] > 0 ? aura.amount[cap] : 0;
        aura.amount[cap] -= take;
        spent = aura.amount[cap] <= 0;
        if (kind == PercentShield.antiMagicShell && take && unit.kind == UnitKind.player)
            unit.session.classRules.castCustom(runicPower, unit.combatGuid, CustomValues.first(take / 5));
        return take;
    case PercentShield.willOfTheNecropolis:
        enum below = 35;
        return cast(long) health - damage < cast(long) most * below / 100 ? cast(uint)(cast(long) damage * share / 100)
            : 0;
    case PercentShield.ardentDefender:
        enum below = 35;
        const allowed = cast(long) most * below / 100, left = cast(long) health - damage;
        if (left <= 0 && unit.kind == UnitKind.player && unit.session.state.auras.find(ardentWait) is null)
        {
            import std.math : lround;

            const fighter = unit.fighter;
            const needed = fighter.defenseSkillMax + 140.0f;
            const factor = needed > 0 && fighter.defenseSkill < needed ? fighter.defenseSkill / needed : 1.0f;
            const heal = cast(int)(cast(long) most * lround(aura.amount[1] * factor) / 100);
            auto rules = unit.session.classRules;
            rules.castCustom(ardentHeal, unit.combatGuid, CustomValues.first(heal));
            rules.castCustom(ardentWait, unit.combatGuid);
            return damage;
        }
        if (left >= allowed)
            return 0;
        const reduced = health < allowed ? damage : cast(uint)(allowed - left);
        return cast(uint)(cast(long) reduced * share / 100);
    }
}
