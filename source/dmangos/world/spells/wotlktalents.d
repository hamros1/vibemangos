/**
 * 3.3.5a's talents whose effect is an override class script or a dummy (Spell.dbc names neither what it does nor to
 * what): Twisted Faith, Marked for Death, Death's Embrace, Renewed Hope, Arcane Potency, Improved Shadowform, Body and
 * Soul, Warbringer. Their tooltips are quoted where they are done; those that were here before are
 * `dmangos.world.spells.wotlkclassrules`'s, the glyphs `dmangos.world.spells.glyphs`'s.
 */
module dmangos.world.spells.wotlktalents;

import std.random : uniform01;

import dmangos.clientversion : isWotlk;
import dmangos.world.character : Character;
import dmangos.world.combat.unit : UnitRef;
import dmangos.world.spells : SpellInfo;
import dmangos.world.spells.auras : Aura, AuraType;
import dmangos.world.spells.classspells : ofFamily, SpellFamily;
import dmangos.world.spells.glyphs : auraOn, glyphCrit, glyphDamage, removeAuras;
import dmangos.world.spells.modifiers : affects;

/// `me`'s talent of `ranks`; null without it.
private Aura talent(Character me, const(uint)[] ranks...)
{
    foreach (rank; ranks)
        if (auto known = me.state.auras.find(rank))
            return known;
    return null;
}

/// The talents' and the glyphs' factor on the whole damage of `me`'s `spell` at `target`.
package float talentsAndGlyphs(Character me, const(SpellInfo)* spell, UnitRef target)
{
    if (!isWotlk || !target)
        return 1;
    int percent;
    switch (cast(SpellFamily) spell.casting.spellFamilyName)
    {
    case SpellFamily.priest: // Twisted Faith: "your Mind Flay and Mind Blast ... if your target is afflicted by your
        enum uint mindFlay = 58_381; // Shadow Word: Pain"
        if (spell.id == mindFlay || ofFamily(spell, SpellFamily.priest, 0x2000))
            if (auto faith = talent(me, 47_573, 47_577, 47_578, 51_166, 51_167))
                percent = auraOn(me, target, SpellFamily.priest, 0x8000) ? faith.amount[1] : 0;
        break;
    case SpellFamily.hunter: // Marked for Death: "your shots ... on marked targets"
        if (auto marked = talent(me, 53_241, 53_243, 53_244, 53_245, 53_246))
            if (affects(marked, 0, *spell) && auraOn(me, target, SpellFamily.hunter, 0x400, own: false))
                percent = marked.amount[0];
        break;
    case SpellFamily.warlock: // Death's Embrace: "your Shadow spells ... when your target is at or below 35% health"
        if (auto embrace = deathsEmbrace(me))
            percent = target.healthPercent <= 35 && affects(embrace, 1, *spell) ? embrace.amount[1] : 0;
        break;
    default:
        break;
    }
    return (1 + percent / 100.0f) * glyphDamage(me, spell, target);
}

private Aura deathsEmbrace(Character me) { return talent(me, 47_198, 47_199, 47_200); }

/// Death's Embrace on Drain Life: "Increases the amount drained ... while your health is at or below 20% health".
package float drainedMore(Character me, const(SpellInfo)* spell)
{
    if (!isWotlk || !ofFamily(spell, SpellFamily.warlock, 0x8) || me.unit.healthPercent > 20)
        return 1;
    auto embrace = deathsEmbrace(me);
    return embrace is null ? 1 : 1 + embrace.amount[0] / 100.0f;
}

/// What the talents and the glyphs add to `spell`'s chance of a critical strike at `target`: Renewed Hope's "on targets
/// afflicted by the Weakened Soul effect".
package float critOfTalentsAndGlyphs(Character me, const(SpellInfo)* spell, UnitRef target)
{
    enum uint weakenedSoul = 6788;
    if (!isWotlk || !target)
        return 0;
    if (ofFamily(spell, SpellFamily.priest))
        if (auto hope = talent(me, 57_470, 57_472))
            if (affects(hope, 0, *spell) && target.auraSet !is null && target.auraSet.find(weakenedSoul))
                return hope.amount[0];
    return glyphCrit(me, spell, target);
}

/// `me`'s `spell` was done, at `target` first: what its talents do with it.
package void talentsLanded(Character me, const(SpellInfo)* spell, UnitRef target)
{
    enum uint clearcasting = 12_536, presenceOfMind = 12_043, fade = 586, abolishDisease = 552, intervene = 3411;
    enum uint shadowform = 15_473, cleansesPoison = 64_136;
    bool rolls(int chance) { return uniform01(me.map.random) * 100 < chance; }

    static bool impairs(Aura aura)
    {
        return !aura.positive && (aura.has(AuraType.modDecreaseSpeed) || aura.has(AuraType.modRoot));
    }

    switch (spell.id)
    {
    case clearcasting, presenceOfMind: // Arcane Potency: "the critical strike chance of your next damaging spell"
        if (me.state.auras.find(31_572))
            me.classRules.castCustom(57_531, me.state.guid);
        else if (me.state.auras.find(31_571))
            me.classRules.castCustom(57_529, me.state.guid);
        break;
    case fade: // Improved Shadowform: "a $s1% chance to remove all movement impairing effects when used while in
        if (auto better = talent(me, 47_569, 47_570)) // Shadowform"
            if (me.state.auras.find(shadowform) && rolls(better.amount[0]))
                removeAuras(me, me.unit, (aura) => impairs(aura));
        break;
    case abolishDisease: // Body and Soul: "a $s2% chance when you cast Abolish Disease on yourself to also cleanse 1
        if (auto body_ = talent(me, 64_127, 64_129)) // poison effect"
            if (target && target.combatGuid == me.state.guid && rolls(body_.amount[1]))
                me.classRules.castCustom(cleansesPoison, me.state.guid);
        break;
    case intervene: // Warbringer: "your Intervene ability will remove all movement impairing effects"
        if (me.state.auras.find(57_499))
            removeAuras(me, me.unit, (aura) => impairs(aura));
        break;
    default:
        break;
    }
}
