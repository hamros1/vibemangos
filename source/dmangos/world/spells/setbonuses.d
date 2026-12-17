/**
 * The set bonuses and relics of 2.4.3 and 3.3.5a that change an amount while the server works it out: a factor on the
 * damage or the healing of one spell, so much more a combo point, a shorter wait. Their auras are dummies whose tooltips
 * alone say what they do (the numbers are each aura's own amount). What a set does when something happens is a script:
 * `dmangos.content.setbonuses`, `setbonuses_wrath`.
 */
module dmangos.world.spells.setbonuses;

import dmangos.clientversion : isTbc, isWotlk;
import dmangos.world.character : Character;
import dmangos.world.combat.unit : UnitRef;
import dmangos.world.spells : SpellInfo;
import dmangos.world.spells.auras : Aura;
import dmangos.world.spells.classspells : ofFamily, SpellFamily;
import dmangos.world.spells.ids : AuraType, SpellEffect;

/// The amount of this player's aura of `spell`; 0 without it.
package int bonusOf(Character me, uint spell, size_t effect = 0)
{
    auto aura = me.state.auras.find(spell);
    return aura is null || !(aura.effects & (1 << effect)) ? 0 : aura.amount[effect];
}

/**
 * What effect `i` of the finishing move `spell` does more for the combo `points` spent: the Slayer's Armor's "Your
 * Eviscerate and Envenom abilities cause $s1 extra damage per combo point", the Idol of Ferocity's on Ferocious Bite, the
 * Idols of Feral Shadows and of Worship's "Increases periodic damage done by Rip by $s1 per combo point" (each tick's).
 */
package int perComboPoint(Character me, const(SpellInfo)* spell, size_t i, uint points)
{
    enum ulong eviscerateAndEnvenom = 0x8_0002_0000, biteAndRip = 0x80_0000;
    enum uint slayers = 37_169, ferocity = 32_410, feralShadows = 34_241, worship = 60_774;
    if (!isTbc || !points)
        return 0;
    int each;
    if (spell.effect[i] == SpellEffect.schoolDamage)
        each = ofFamily(spell, SpellFamily.rogue, eviscerateAndEnvenom) ? bonusOf(me, slayers)
            : ofFamily(spell, SpellFamily.druid, biteAndRip) ? bonusOf(me, ferocity) : 0;
    else if (spell.casting.applyAuraName[i] == AuraType.periodicDamage && ofFamily(spell, SpellFamily.druid, biteAndRip))
        each = bonusOf(me, feralShadows) + bonusOf(me, worship);
    return each * cast(int) points;
}

/**
 * The factor on `spell`'s damage at `target`: Nordrassil Regalia's "Increases your Starfire damage against targets
 * afflicted with Moonfire or Insect Swarm by $s1%"; Scourgelord's Plate's on Death and Decay.
 */
package float damageFactor(Character me, const(SpellInfo)* spell, UnitRef target)
{
    enum ulong starfire = 0x4, moonfireAndSwarm = 0x20_0002;
    enum uint nordrassil = 37_327, scourgelord = 70_650, deathAndDecay = 52_212;
    if (!isTbc || !target)
        return 1;
    if (ofFamily(spell, SpellFamily.druid, starfire))
        if (const percent = bonusOf(me, nordrassil))
            if (auto set = target.auraSet)
                foreach (aura; set.list)
                    if (ofFamily(aura.spell, SpellFamily.druid, moonfireAndSwarm) && aura.has(AuraType.periodicDamage))
                        return 1 + percent / 100.0f;
    return isWotlk && spell.id == deathAndDecay ? 1 + bonusOf(me, scourgelord) / 100.0f : 1;
}

/// The Darkruned Battlegear's "Increases the bonus damage done per disease by $s1% on Blood Strike, Heart Strike,
/// Obliterate, and Scourge Strike": the factor on what a disease adds to them.
package float diseaseShareFactor(Character me)
{
    enum uint darkruned = 64_736;
    return isWotlk ? 1 + bonusOf(me, darkruned) / 100.0f : 1;
}

/**
 * The percent more `spell` heals: the Dreamwalker Garb's "Your Nourish heals an additional $s1% for each of your heal over
 * time effects present on the target" (`hots`), Velen's Raiment's on Prayer of Mending.
 */
package int healPercent(Character me, const(SpellInfo)* spell, uint hots)
{
    enum ulong nourish = 0x200_0000_0000_0000, mending = 0x20_0000_0000;
    enum uint dreamwalker = 60_137, velens = 67_201;
    if (!isWotlk)
        return 0;
    return ofFamily(spell, SpellFamily.druid, nourish) ? bonusOf(me, dreamwalker) * cast(int) hots
        : ofFamily(spell, SpellFamily.priest, mending) ? bonusOf(me, velens) : 0;
}

/// Velen's Raiment's "Increases the shield from your Divine Aegis and the instant healing from your Empowered Renew by
/// $s1%": `amount` with it.
package int velensShare(Character me, long amount)
{
    enum uint velens = 67_202;
    return cast(int)(isWotlk ? amount * (100 + bonusOf(me, velens)) / 100 : amount);
}

/// How many seconds a paladin's Sacred Shield waits between two of its effects: "every $s1 sec instead of every $s2"
/// with the Aegis Regalia (`whose` paladin; nobody: the spell's own six).
package int sacredShieldWait(Character whose)
{
    enum uint aegis = 64_895;
    const seconds = whose is null ? 0 : bonusOf(whose, aegis);
    return seconds > 0 ? seconds : 6;
}

/// Lasherweave's "The healing granted by your Wild Growth spell reduces $s1% less over time": a tick's share of its
/// first amount, `share` without it.
package float wildGrowthShare(Character druid, float share)
{
    enum uint lasherweave = 70_658;
    const less = druid is null || !isWotlk ? 0 : bonusOf(druid, lasherweave);
    return 1 - (1 - share) * (100 - less) / 100;
}

/// The extra attack power on Windfury Weapon's attacks: the Totem of the Astral Winds's and of Splintering's.
package int windfuryBonus(Character me)
{
    enum uint astralWinds = 34_244, splintering = 60_764;
    return bonusOf(me, astralWinds) + bonusOf(me, splintering);
}

/**
 * What a paladin's Blessing of Light's bonus for the healer `me` grows by: "Increases the benefit your Flash of Light spell
 * receives from Blessing of Light by ${$m1/2} and Holy Light spell receives from Blessing of Light by $s1" (38320).
 */
package int blessingOfLightBonus(Character me, bool flash)
{
    enum uint librams = 38_320;
    const more = bonusOf(me, librams);
    return flash ? more / 2 : more;
}

/// The Death Knight's tier 8 damage relic: "Increases the damage done by your Death Coil
/// ability by $s2" (64962; its Frost Strike is a modifier of its data's).
package int deathCoilBonus(Character me)
{
    enum uint relic = 64_962;
    return isWotlk ? bonusOf(me, relic, 1) : 0;
}

/// "Increases the amount healed by your Judgement of Light by $s1" (28775): what `paladin`'s adds, nobody's nothing.
package int judgementOfLightBonus(Character paladin)
{
    enum uint redemption = 28_775;
    return paladin is null || paladin.state is null ? 0 : bonusOf(paladin, redemption);
}

/// The `percent` of effect `i` of `aura`, in hundredths: with a fraction where `me`'s own modifiers give one
/// (Demonic Aegis: "Increases the effectiveness of your ... Fel Armor spells by 30%", 2.6% of a Fel Armor's 2).
package int finePercent(Character me, const Aura aura, size_t i, int percent)
{
    if (!isWotlk || aura.caster != me.state.guid || aura.stacks != 1)
        return percent * 100;
    const fine = me.spells.effectMod(aura.spell, i, aura.spell.simpleValue(i) * 100);
    return fine / 100 == percent ? fine : percent * 100;
}
