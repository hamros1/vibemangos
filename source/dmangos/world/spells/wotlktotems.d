/**
 * 3.3.5a's shaman totems where their spells are dummies or their talents' parts are (3.3.5a Spell.dbc, the tooltips;
 * class-spells-audit-2026-12-10.md, shaman):
 * $(UL
 * $(LI Healing Stream Totem: its tick (52041 at rank 1, "Heals nearby group members within $5394a1 yards") is a dummy
 *   at the totem's party, heal 52042 for its amount; Restorative Totems: "increases the amount healed by your Healing
 *   Stream Totem by $s2%" (`healingStreamTick`).)
 * $(LI Earthbind Totem: Storm, Earth and Fire: "your Earthbind Totem also has a $s2% chance to root targets for
 *   $64695d when cast"; Earthen Power: "Your Earthbind Totem's pulses have a $s1% chance to also remove all snare
 *   effects from you and nearby friendly targets" (59566) (`earthbindPulse`).)
 * )
 */
module dmangos.world.spells.wotlktotems;

import dmangos.clientversion : isWotlk;
import dmangos.world.spells : SpellInfo;
import dmangos.world.spells.caster : Caster;
import dmangos.world.spells.classspells : ofFamily, SpellFamily;

private enum ulong healingStream = 0x2000, earthbind = 0x1_0000_0000;
private enum uint tidePulse = 39_610, tideMana = 39_609;
private enum uint streamHeal = 52_042, earthgrab = 64_695, earthenPower = 59_566;
private immutable uint[] restorativeTotems = [16_187, 16_205, 16_206], stormEarthAndFire = [51_483, 51_485, 51_486],
    earthenPowerRanks = [51_523, 51_524], glyphOfHealingStream = [55_456], glyphOfManaTide = [55_441],
    manaTideTotem = [16_191];

/// The amount of the first of `auras` whose spell is one of `ranks`, effect `i` (0: none).
private int talentAmount(A)(const A[] auras, const uint[] ranks, size_t i)
{
    import std.algorithm.searching : canFind;

    foreach (aura; auras)
        if (ranks.canFind(aura.spell.id))
            return aura.amount[i];
    return 0;
}

/// Mana Tide Totem's pulse (39610, a dummy at each of its party): "restores $16191s1% of total mana" (the totem's own
/// aura's amount, 6), and its glyph's "additional $55441s1%", by 39609. Always one.
private bool manaTide(ref Caster caster, ulong target)
{
    import dmangos.world.core.defines : Power;
    import dmangos.world.creatures.eventai : castTriggered;
    import dmangos.world.spells.classspells : CustomValues;

    auto totem = caster.creature;
    auto who = caster.map.unit(target);
    const mana = caster.lore.worldData.spells.spell(tideMana), tide = caster.lore.worldData.spells.spell(manaTideTotem[0]);
    if (mana is null || tide is null || !who || !who.fields.maxPower(Power.mana))
        return true;
    int percent = tide.simpleValue(0);
    if (auto owner = caster.map.unit(totem.totemOwner))
        if (owner.session !is null && owner.session.state !is null)
            percent += talentAmount(owner.session.state.auras.list, glyphOfManaTide, 0);
    totem.ai.castSpell(mana, target, castTriggered,
        CustomValues.first(cast(int)(cast(long) who.fields.maxPower(Power.mana) * percent / 100)));
    return true;
}

/// A totem's dummy effect `i` of `spell` at `target` for `value`: Healing Stream's heal, by its owner's Restorative
/// Totems. Whether it was one.
bool healingStreamTick(ref Caster caster, const(SpellInfo)* spell, ulong target, int value)
{
    import dmangos.world.creatures.eventai : castTriggered;
    import dmangos.world.spells.classspells : CustomValues;

    auto totem = caster.creature;
    if (isWotlk && totem !is null && totem.totemOwner && spell.id == tidePulse)
        return manaTide(caster, target);
    if (!isWotlk || totem is null || !totem.totemOwner || !ofFamily(spell, SpellFamily.shaman, healingStream))
        return false;
    const heal = caster.lore.worldData.spells.spell(streamHeal);
    if (heal is null || !target)
        return true;
    int more;
    if (auto owner = caster.map.unit(totem.totemOwner))
        if (owner.session !is null && owner.session.state !is null)
        {
            more = talentAmount(owner.session.state.auras.list, restorativeTotems, 1);
            more += talentAmount(owner.session.state.auras.list, glyphOfHealingStream, 0);
        }
    totem.ai.castSpell(heal, target, castTriggered, CustomValues.first(value * (100 + more) / 100));
    return true;
}

/**
 * A totem's pulse of `pulse` (`first`: as the totem stands), its owner's `ownerAuras`: Earthbind's root by Storm,
 * Earth and Fire at the first, the snares' removal by Earthen Power at each (`spells`: the world's).
 */
void earthbindPulse(T, A, S)(T totem, const(SpellInfo)* pulse, const A[] ownerAuras, const S spells, bool first)
{
    import std.random : uniform01;
    import dmangos.world.creatures.eventai : castTriggered;

    if (!isWotlk || pulse is null || !ofFamily(pulse, SpellFamily.shaman, earthbind))
        return;
    const chance = first ? talentAmount(ownerAuras, stormEarthAndFire, 1)
        : talentAmount(ownerAuras, earthenPowerRanks, 0);
    if (chance <= 0 || uniform01(totem.map.random) * 100 >= chance)
        return;
    if (const spell = spells.spell(first ? earthgrab : earthenPower))
        totem.ai.castSpell(spell, totem.guid, castTriggered);
}

unittest
{
    static struct Spell { uint id; }
    static struct Aura { const(Spell)* spell; int[3] amount; }
    auto rank2 = new Spell(16_205), other = new Spell(1);
    const auras = [Aura(other, [5, 5, 5]), Aura(rank2, [12, 30, 0])];
    assert(talentAmount(auras, restorativeTotems, 1) == 30 && talentAmount(auras, stormEarthAndFire, 1) == 0);
}

/**
 * Stoneclaw Totem stands, `me`'s: its second spell (55328 at its first rank, 58591 at its last: a script effect at its
 * shaman) shields each of the shaman's totems by 55277 for its amount; Glyph of Stoneclaw Totem "also places a damage
 * absorb shield on you, equal to $63298s1 times the strength of the shield it places on your totems".
 */
void stoneclawShields(P, T)(P me, T totem)
{
    import dmangos.world.spells.classspells : CustomValues;
    import dmangos.world.spells.ids : SpellEffect;

    enum uint shield = 55_277, glyph = 63_298;
    static if (isWotlk)
    {
        const controls = totem.template_.entry in me.env.worldData.pets.controlSpells;
        const shields = controls is null ? null : me.env.worldData.spells.spell((*controls)[1]);
        if (shields is null || !stoneclaws(shields.id) || shields.effect[0] != SpellEffect.scriptEffect)
            return;
        const amount = shields.simpleValue(0);
        foreach (other; me.pets.ownTotems())
            me.classRules.castCustom(shield, other.guid, CustomValues.first(amount));
        if (auto worn = me.state.auras.find(glyph))
            me.classRules.castCustom(shield, me.state.guid, CustomValues.first(amount * worn.amount[0]));
    }
}

/// Whether `spell` is Stoneclaw Totem's shields (55278, 55328 on, 58589 on: its ten ranks).
private bool stoneclaws(uint spell) pure nothrow @nogc @safe
{
    switch (spell)
    {
    case 55_278, 55_328, 55_329, 55_330, 55_332, 55_333, 55_335, 58_589, 58_590, 58_591: return true;
    default: return false;
    }
}
