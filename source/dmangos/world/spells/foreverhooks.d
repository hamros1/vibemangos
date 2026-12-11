/**
 * Where a Forever realm's class rules (`foreverdruid`, `forevershaman`: the rules themselves) meet the game: a dummy
 * that strikes (Lacerate), a totem put down (Earthbound), an aura landed (Improved Stormstrike), a swing defended
 * (Improved Stormstrike's reset), a heal over time's end (Bloom). Each does nothing off a Forever realm.
 */
module dmangos.world.spells.foreverhooks;

import std.random : uniform;
import dmangos.world.character : Character;
import dmangos.world.combat : AttackType, MeleeHitOutcome, weaponDamage;
import dmangos.world.combat.unit : UnitRef;
import dmangos.world.core.map : Map;
import dmangos.world.spells : SpellInfo;
import dmangos.world.spells.auras : Aura;
import dmangos.world.spells.caster : Caster;

/// Player `p`'s dummy effect `i` of `spell` at `target`, of `value`: Lacerate's blow. Whether it was one.
bool foreverDummy(Character p, const(SpellInfo)* spell, size_t i, ulong target, int value)
{
    import dmangos.world.spells.foreverdruid : isLacerate, lacerateBlow;

    if (p is null || !p.env.settings.forever || !isLacerate(*spell))
        return false;
    auto creature = p.map.creatureAt(target);
    if (creature is null || !creature.alive)
        return true;
    uint stacks;
    foreach (aura; creature.auras.list)
        if (aura.spell.id == spell.id && aura.caster == p.state.guid)
            stacks = aura.stacks;
    const weapon = weaponDamage(p.state.fighter, AttackType.mainHand, p.map.random);
    if (const blow = lacerateBlow(p.env.clientData, *spell, value, stacks, weapon))
        p.spells.spellDamage(spell, creature, blow, spell.casting.school, withBonus: false);
    return true;
}

/// Player `p` put down `spell`'s totem: Earthbound's root at the enemies near.
void foreverTotemDown(Character p, const(SpellInfo)* spell)
{
    import dmangos.world.spells.forevershaman : earthbound, earthboundRoot;

    if (p !is null && p.env.settings.forever && earthbound(p.env.clientData, p.state.auras.list, *spell))
        p.classRules.castCustom(p.env.clientData.foreverSpell(earthboundRoot), p.state.guid);
}

/// Player `p`'s `aura` landed: Improved Stormstrike's buff as Stormstrike does.
void foreverLanded(Character p, const Aura aura)
{
    import dmangos.world.spells.forevershaman : improvedStormstrikeBuff, stormstrikeBuffs;

    if (p.env.settings.forever && stormstrikeBuffs(p.env.clientData, p.state.auras.list, aura.spell.id,
            uniform(0, 100, p.map.random)))
        p.classRules.castCustom(p.env.clientData.foreverSpell(improvedStormstrikeBuff), p.state.guid);
}

/// A swing at player `p` had `outcome`: Improved Stormstrike's reset on a dodge or a parry.
void foreverDefended(Character p, MeleeHitOutcome outcome)
{
    import dmangos.world.spells.forevershaman : stormstrike, stormstrikeResets;

    if ((outcome == MeleeHitOutcome.dodge || outcome == MeleeHitOutcome.parry) && p.env.settings.forever
        && stormstrikeResets(p.env.clientData, p.state.auras.list, uniform(0, 100, p.map.random)))
        p.spells.cooldowns.clear(stormstrike);
}

/// `aura` on `target` ended, `dispelled` or run out: Bloom's heal by its druid, of a share of the druid's Spirit.
void foreverAuraEnded(Map map, UnitRef target, const Aura aura, bool dispelled)
{
    import dmangos.world.character.stats : Stat;
    import dmangos.world.spells.damage : spellHeal, SpellHeal;
    import dmangos.world.spells.foreverdruid : bloomPercent;

    if (map is null || !target || !target.alive)
        return;
    auto druid = cast(Character) map.find(aura.caster);
    if (druid is null || druid.state is null || !druid.state.alive || !druid.env.settings.forever)
        return;
    const percent = bloomPercent(druid.env.clientData, druid.state.auras.list, *aura.spell, dispelled);
    const heal = cast(int)(druid.state.stats.stats[Stat.spirit] * percent / 100);
    auto caster = Caster.of(druid);
    if (heal > 0)
        spellHeal(caster, aura.spell, target, heal, SpellHeal(plain: true));
}
