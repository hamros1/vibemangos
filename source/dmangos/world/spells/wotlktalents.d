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
        if (auto noxious = talent(me, 53_295, 53_296, 53_297)) // Noxious Stings: "all damage done by you on targets
            if (auraOn(me, target, SpellFamily.hunter, 0x4000)) // afflicted by your Serpent Sting by $s1%"
                percent += noxious.amount[0];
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

/// Pain and Suffering: "reduces the damage you take from your own Shadow Word: Death by $s2%": what is left of `damage`.
package int painAndSuffering(Character me, uint damage)
{
    auto known = isWotlk ? talent(me, 47_580, 47_581, 47_582) : null;
    return cast(int)(known is null ? damage : damage * (100L + known.amount[1]) / 100); // (its amount negative)
}

/// Impurity: "Your spells receive an additional $49638s1% benefit from your attack power": its factor for `spell`.
package float impurity(Character me, const(SpellInfo)* spell)
{
    import dmangos.world.spells.modifiers : affects;

    enum uint magic = 1; // (`DmgClass`: not its strikes)
    if (!isWotlk || !ofFamily(spell, SpellFamily.deathKnight) || spell.casting.dmgClass != magic)
        return 1;
    foreach (rank; [49_638u, 49_636, 49_635, 49_633, 49_220])
        if (me.state.knowsSpell(rank))
            if (const known = me.env.worldData.spells.spell(rank))
                return 1 + known.simpleValue(0) / 100.0f;
    return 1;
}

/// Borrowed Time: "increases the amount absorbed by your Power Word: Shield equal to $s2% of your spell power": more of
/// the coefficient of `spell`.
package float borrowedTime(C)(ref C caster, const(SpellInfo)* spell)
{
    if (!isWotlk || !ofFamily(spell, SpellFamily.priest, 0x1))
        return 0;
    auto me = caster.character;
    auto known = me is null ? null : talent(me, 52_795, 52_797, 52_798, 52_799, 52_800);
    return known is null ? 0 : known.amount[1] / 100.0f;
}

/// Focus Magic's holder struck critically with a spell: "the caster's chance to critically hit with spells is increased
/// by $54648s1% for $54648d" (its mage's).
package bool focusMagic(H, C)(const Aura aura, const ref H hit, ref C[] casts)
{
    import dmangos.world.spells.procs : ProcEx;

    enum uint focus = 54_646, focused = 54_648;
    if (aura.spell.id != focus || hit.spell is null || !(hit.procEx & ProcEx.criticalHit))
        return false;
    casts ~= C(focused, aura.caster);
    return true;
}

/// Shadow Affinity: "you receive $s2% of your base mana when your Shadow Word: Pain or Vampiric Touch spells are
/// dispelled": `aura` was, its priest here.
package void shadowAffinity(M)(M map, const Aura aura)
{
    import dmangos.world.spells.classspells : CustomValues;

    enum uint regains = 64_103;
    if (!ofFamily(aura.spell, SpellFamily.priest, 0x8000 | 0x400_0000_0000))
        return;
    auto priest = cast(Character) map.find(aura.caster);
    if (priest is null || priest.state is null || !priest.state.alive)
        return;
    if (auto known = talent(priest, 15_318, 15_272, 15_320))
        priest.classRules.castCustom(regains, priest.state.guid,
            CustomValues.first(cast(int)(priest.state.stats.baseMana * known.amount[1] / 100)));
}

/// Piercing Shots: "Your critical Aimed, Steady and Chimera Shots cause the target to bleed for $s1% of the damage dealt
/// over $63468d" (its trigger none in the data; which shots, `wotlkprocs.familyProcs`). False: not its aura, or nothing
/// dealt.
package bool piercingShots(H, C)(Character me, const Aura aura, const ref H hit, ref C cast_)
{
    import dmangos.world.spells.classspells : CustomValues;

    enum uint bleed = 63_468, seconds = 8; // (a tick each)
    if (aura.spell.id != 53_234 && aura.spell.id != 53_237 && aura.spell.id != 53_238 || !hit.damage)
        return false;
    cast_.spell = bleed;
    cast_.custom = CustomValues.first(cast(int)(cast(long) hit.damage * aura.amount[0] / 100 / seconds));
    return true;
}
