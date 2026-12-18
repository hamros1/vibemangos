/**
 * 3.3.5a's glyphs whose spell is a dummy (Spell.dbc: its amounts and its tooltip, no effect of its own): each is an aura
 * on its player (`PlayerAuras.find`), and what it says is done here, by its amounts. Their tooltips are quoted where they
 * are done; what a glyph casts is the helper spell of its name. Guardian Spirit's rescue too.
 *
 * Not here: the glyphs that are spell modifiers or name a spell to trigger (done as any aura), and those of looks.
 */
module dmangos.world.spells.glyphs;

import dmangos.clientversion : isWotlk;
import dmangos.world.character : Character;
import dmangos.scripting : EntityRef;
import dmangos.world.combat.unit : UnitKind, UnitRef;
import dmangos.world.core.defines : Power;
import dmangos.world.spells : SpellInfo;
import dmangos.world.spells.auras : Aura, AuraType;
import dmangos.world.spells.classspells : CustomValues, ofFamily, SpellFamily;
import dmangos.world.spells.setbonuses : bonusOf, healPercent;
import dmangos.world.spells.wotlklanded : landedRules;
import dmangos.world.spells.wotlkmarks : leaveMarks;
import dmangos.world.spells.wotlktalents : talentsLanded;

/// The amount of `me`'s `glyph` (its effect `i`); 0 without it.
package int glyph(Character me, uint glyph, size_t i = 0)
{
    auto worn = me.state.auras.find(glyph);
    return worn is null ? 0 : worn.amount[i];
}

/// `me`'s own aura of `family` with a flag of `mask` (of `third`, the third word) on `target`, or anyone's.
package Aura auraOn(Character me, UnitRef target, SpellFamily family, ulong mask, uint third = 0, bool own = true)
{
    if (auto set = target ? target.auraSet : null)
        foreach (aura; set.list)
            if ((!own || aura.caster == me.state.guid) && ofFamily(aura.spell, family)
                    && ((aura.spell.casting.spellFamilyFlags & mask) || (aura.spell.casting.spellFamilyFlags3 & third)))
                return aura;
    return null;
}

/// Whether `target` has an aura with an effect of one of `types`.
private bool under(UnitRef target, const(AuraType)[] types...)
{
    if (auto set = target ? target.auraSet : null)
        foreach (aura; set.list)
            foreach (type; types)
                if (aura.has(type))
                    return true;
    return false;
}

/// The glyphs' factor on the whole damage of `me`'s `spell` at `target`.
package float glyphDamage(Character me, const(SpellInfo)* spell, UnitRef target)
{
    if (!isWotlk || !target)
        return 1;
    const flags = spell.casting.spellFamilyFlags;
    int percent;
    switch (cast(SpellFamily) spell.casting.spellFamilyName)
    {
    case SpellFamily.priest:
        enum uint mindFlay = 58_381;
        if (flags & 0x2_0000_0000) // Shadow Word: Death: "Targets below $55682s1% health take an additional $s2% damage"
            percent = target.healthPercent < glyph(me, 55_682) ? glyph(me, 55_682, 1) : 0;
        else if (spell.id == mindFlay) // "when your target is afflicted with Shadow Word: Pain"
            percent = auraOn(me, target, SpellFamily.priest, 0x8000) ? glyph(me, 55_687) : 0;
        else if (flags & 0x80) // Smite: "against targets afflicted by Holy Fire"
            percent = auraOn(me, target, SpellFamily.priest, 0x10_0000) ? glyph(me, 55_692) : 0;
        break;
    case SpellFamily.hunter:
        if (flags & 0x1_0000_0000) // Steady Shot: "when your target is afflicted with Serpent Sting"
            percent = auraOn(me, target, SpellFamily.hunter, 0x4000) ? glyph(me, 56_826) : 0;
        break;
    case SpellFamily.mage: // Ice Lance: "$56377s1 times damage against frozen targets higher level than you instead of
        enum uint iceLanceIcon = 186;                                                                    // triple"
        import dmangos.world.spells.classspells : ClassRules;

        if ((flags & 0x2_0000) && spell.casting.spellIconId == iceLanceIcon && target.seenFields.level > me.state.level
                && (ClassRules.frozenForSpellCrit(target) || me.classRules.fingersOfFrost(spell)))
            if (const times = glyph(me, 56_377))
                return times / 3.0f;
        break;
    case SpellFamily.deathKnight:
        if (flags & 0x40_0000) // Blood Strike: "an additional 20% damage to snared targets"
            percent = glyphed(me, 59_332) && under(target, AuraType.modDecreaseSpeed) ? 20 : 0;
        else if (flags & 0x10) // Death Strike: "by $59336s1% for every $59336s1 runic power ... (up to ... $59336s2%)"
            percent = deathStrikePercent(me);
        else if (flags & 0x1) // Plague Strike
            percent = glyph(me, 58_657);
        break;
    default:
        break;
    }
    return 1 + percent / 100.0f;
}

/// Whether `me` wears `glyph` (one whose amount is nothing).
package bool glyphed(Character me, uint glyph) { return me.state.auras.find(glyph) !is null; }

/// Glyph of Death Strike's share: a percent for each runic power held, 25 at most (its tooltip's $s2, by its record).
private int deathStrikePercent(Character me)
{
    enum uint deathStrike = 59_336;
    enum runicPower = cast(Power) 6, inTenths = 10;
    auto worn = me.state.auras.find(deathStrike);
    if (worn is null)
        return 0;
    const held = cast(int)(me.state.values.power(runicPower) / inTenths), most = worn.spell.simpleValue(1);
    return held < most || most <= 0 ? held * worn.amount[0] : most;
}

/// The amount of glyph `id` on the player who cast `aura`, if here (Earth Shield's, on another than its shaman).
package int glyphOfCaster(Character me, Aura aura, uint id)
{
    if (!isWotlk)
        return 0;
    auto caster = me.map.unit(aura.caster);
    if (!caster || caster.session is null || caster.session.state is null)
        return 0;
    auto worn = caster.session.state.auras.find(id);
    return worn is null ? 0 : worn.amount[0];
}

/// What the glyphs add to `spell`'s chance of a critical strike at `target`.
package float glyphCrit(Character me, const(SpellInfo)* spell, UnitRef target)
{
    if (!isWotlk || !target)
        return 0;
    if (ofFamily(spell, SpellFamily.warlock, 0x80)) // Shadowburn: "when the target is below 35% health"
        return target.healthPercent < 35 ? glyph(me, 56_229) : 0;
    enum uint fireBlastIcon = 12; // "when the target is stunned or incapacitated"
    if (ofFamily(spell, SpellFamily.mage, 0x2) && spell.casting.spellIconId == fireBlastIcon)
        return under(target, AuraType.modStun, AuraType.modConfuse) ? glyph(me, 56_369) : 0;
    if (ofFamily(spell, SpellFamily.hunter, 0x2_0000)) // Aimed Shot: "While your Trueshot Aura is active"
    {
        enum uint trueshotAura = 19_506;
        return me.state.auras.find(trueshotAura) ? glyph(me, 56_842) : 0;
    }
    return ofFamily(spell, SpellFamily.warrior, 0x100_0000_0000) ? glyph(me, 58_382) : 0; // Victory Rush
}

/// `value` healed by `me`'s `spell` at `target`, with its glyphs' more.
package int glyphHeal(Character me, const(SpellInfo)* spell, UnitRef target, int value)
{
    if (!isWotlk || !target)
        return value;
    enum ulong rejuvenation = 0x10, regrowth = 0x40, lifebloom = 0x10_0000_0000, wildGrowth = 0x400_0000_0000_0000;
    int percent;
    uint hots;
    if (ofFamily(spell, SpellFamily.druid, regrowth)) // "if your Regrowth effect is still active on the target"
        percent = auraOn(me, target, SpellFamily.druid, regrowth) ? glyph(me, 54_743) : 0;
    else if (ofFamily(spell, SpellFamily.druid, 0x200_0000_0000_0000)) // Nourish: "for each of your heal over time
    {                                                                   // effects present on the target"
        foreach (hot; [rejuvenation, regrowth, lifebloom, wildGrowth])
            hots += auraOn(me, target, SpellFamily.druid, hot) ? 1 : 0;
        percent = hots * glyph(me, 62_971);
    }
    else if (ofFamily(spell, SpellFamily.shaman, 0x80)) // Lesser Healing Wave: "if ... also affected by Earth Shield"
        percent = auraOn(me, target, SpellFamily.shaman, 0x400_0000_0000, own: false) ? glyph(me, 55_438) : 0;
    percent += healPercent(me, spell, hots);
    return percent ? cast(int)(cast(long) value * (100 + percent) / 100) : value;
}

/// A tick of `healer`'s `spell` heals `target` for `value`: so much with Test of Faith; Glyph of Rejuvenation's "While your Rejuvenation targets are
/// below 50% health, you will heal them for an additional $s1% health" (54755).
package int glyphTick(Character healer, const(SpellInfo)* spell, UnitRef target, int value)
{
    enum uint more = 54_755;
    value = healer.classRules.testOfFaith(target, value);
    if (isWotlk && value > 0 && target && target.healthPercent < 50 && ofFamily(spell, SpellFamily.druid, 0x10))
        if (const percent = glyph(healer, 54_754))
            healer.classRules.castCustom(more, target.combatGuid, CustomValues.first(value * percent / 100));
    if (isWotlk && ofFamily(spell, SpellFamily.priest) && (spell.casting.spellFamilyFlags3 & 0x4000)) // "Increases the
        value = cast(int)(cast(long) value * (100 + glyph(healer, 55_673)) / 100);         // amount healed by your Lightwell"
    return value;
}

/// `me`'s `spell` healed `target` for `amount`: what its glyphs heal with it.
package void glyphHealed(Character me, const(SpellInfo)* spell, UnitRef target, uint amount)
{
    if (!isWotlk || !amount || !target)
        return;
    void share(uint worn, uint heals, ulong at, uint parts = 1)
    {
        if (const percent = glyph(me, worn))
            me.classRules.castCustom(heals, at, CustomValues.first(cast(int)(cast(long) amount * percent / 100 / parts)));
    }

    if (ofFamily(spell, SpellFamily.paladin, 0x8000_0000)) // Holy Light: "to up to 5 friendly targets within ... yards"
        share(54_937, 54_968, target.combatGuid);
    else if (ofFamily(spell, SpellFamily.priest, 0x200)) // Prayer of Healing: "of its initial heal over 6 sec": two ticks
        share(55_680, 56_161, target.combatGuid, 2);
    else if (ofFamily(spell, SpellFamily.shaman, 0x40) && target.combatGuid != me.state.guid) // Healing Wave: "also
        share(55_440, 55_533, me.state.guid);                                        // heals you ... someone else"
}

/**
 * `me`'s own aura of `family` and `mask` on `target` lasts `glyph`'s seconds longer, up to `mostTimes` so since it went
 * on: Shred and Rip, Starfire and Moonfire, Backstab and Rupture, Scourge Strike and the diseases.
 */
private void lengthen(Character me, UnitRef target, int seconds, SpellFamily family, ulong mask, uint third = 0)
{
    enum mostTimes = 3;
    if (seconds <= 0)
        return;
    if (auto set = target ? target.auraSet : null)
        foreach (aura; set.list)
        {
            if (aura.caster != me.state.guid || aura.duration <= 0 || !ofFamily(aura.spell, family)
                    || !aura.has(AuraType.periodicDamage)
                    || !((aura.spell.casting.spellFamilyFlags & mask) || (aura.spell.casting.spellFamilyFlags3 & third)))
                continue;
            if (aura.maxDuration != aura.lengthenedTo) // (it went on anew since)
                aura.lengthened = 0;
            if (aura.lengthened >= mostTimes)
                continue;
            ++aura.lengthened;
            aura.duration += seconds * 1000;
            aura.maxDuration += seconds * 1000;
            aura.lengthenedTo = aura.maxDuration;
            if (target.kind == UnitKind.player)
                target.session.auras.sendDuration(aura);
        }
}

/// `me`'s `spell` was done, and reached `landed`: what its glyphs do with it.
package void glyphsLanded(Character me, const(SpellInfo)* spell, const(ulong)[] landed)
{
    if (!isWotlk || !landed.length || me.map is null)
        return;
    auto target = me.map.unit(landed[0]);
    talentsLanded(me, spell, target);
    leaveMarks(me, spell, landed);
    landedRules(me, spell, landed);
    switch (cast(SpellFamily) spell.casting.spellFamilyName)
    {
    case SpellFamily.druid: return druidGlyphs(me, spell, target);
    case SpellFamily.mage: return mageGlyphs(me, spell, target);
    case SpellFamily.priest: return priestGlyphs(me, spell, target);
    case SpellFamily.warrior: return warriorGlyphs(me, spell, target);
    case SpellFamily.shaman: return totemOfWrath(me, spell);
    case SpellFamily.paladin: // Blessing of Might, of Wisdom: longer "when cast on yourself"
        if (spell.casting.spellFamilyFlags & 0x2)
            longerOnSelf(me, spell, target, glyph(me, 57_958));
        else if (spell.casting.spellFamilyFlags & 0x1_0000)
            longerOnSelf(me, spell, target, glyph(me, 57_979));
        break;
    case SpellFamily.rogue: // Backstab: Rupture longer
        enum uint backstabIcon = 243;
        if ((spell.casting.spellFamilyFlags & 0x4) && spell.casting.spellIconId == backstabIcon)
            lengthen(me, target, glyph(me, 56_800), SpellFamily.rogue, 0x10_0000);
        break;
    case SpellFamily.deathKnight: // Scourge Strike: "increases the duration of your diseases on the target"
        if (spell.casting.spellFamilyFlags & 0x800_0000_0000_0000)
            lengthen(me, target, glyph(me, 58_642), SpellFamily.deathKnight, 0, 0x2);
        break;
    case SpellFamily.hunter:
        hunterGlyphs(me, spell, target);
        break;
    case SpellFamily.warlock: // Shadowflame: a slow on its victims; Life Tap, Dark Pact: "$63321s1% of your Spirit as
        enum uint slow = 63_311, spirit = 63_321; // spell power"
        if ((spell.casting.spellFamilyFlags & 0x1_0000_0000_0000) && glyphed(me, 63_310))
            foreach (guid; landed)
                me.classRules.castCustom(slow, guid);
        if ((spell.casting.spellFamilyFlags & (0x4_0000 | 0x8000_0000)) && glyphed(me, 63_320))
            me.classRules.castCustom(spirit, me.state.guid);
        break;
    default:
        break;
    }
}

/// A blessing or Thorns on `me` by its own hand lasts `minutes` longer.
private void longerOnSelf(Character me, const(SpellInfo)* spell, UnitRef target, int minutes)
{
    if (minutes <= 0 || target.combatGuid != me.state.guid)
        return;
    if (auto aura = me.state.auras.find(spell.id))
        if (aura.caster == me.state.guid && aura.duration > 0 && aura.duration == aura.maxDuration)
        {
            aura.maxDuration = aura.duration += minutes * 60_000;
            me.auras.sendDuration(aura);
        }
}

private void druidGlyphs(Character me, const(SpellInfo)* spell, UnitRef target)
{
    const flags = spell.casting.spellFamilyFlags;
    enum uint noFleeing = 54_820;
    if ((flags & 0x1000) && glyphed(me, 54_821) && target && target.kind == UnitKind.creature) // Rake: "prevents targets
        me.classRules.castCustom(noFleeing, target.combatGuid);                                // from fleeing"
    if (flags & 0x8000) // Shred: Rip "up to a maximum of $54815s2 sec"
        lengthen(me, target, glyph(me, 54_815), SpellFamily.druid, 0x80_0000);
    else if (flags & 0x4) // Starfire: Moonfire
        lengthen(me, target, glyph(me, 54_845), SpellFamily.druid, 0x2);
    else if (flags & 0x100) // Thorns
        longerOnSelf(me, spell, target, glyph(me, 57_862));
    else if (flags & 0x4_0000_0000_0000) // Barkskin: "the chance you'll be critically hit by melee attacks"
    {
        enum uint bark = 63_058;
        if (glyphed(me, 63_057))
            me.classRules.castCustom(bark, me.state.guid);
    }
    else if (flags & 0x1000_0000_0000) // Innervate: "$54832s1% of ... base mana pool over $54833d"
    {
        enum uint regains = 54_833, ticks = 10;
        if (const percent = glyph(me, 54_832))
            me.classRules.castCustom(regains, me.state.guid,
                CustomValues.first(cast(int)(me.state.stats.baseMana * percent / 100 / ticks)));
    }
}

private void mageGlyphs(Character me, const(SpellInfo)* spell, UnitRef target)
{
    enum uint mirrorImages = 58_832, fourthImage = 65_047;
    if (spell.id == mirrorImages && glyphed(me, 63_093)) // "now creates a 4th copy"
        me.classRules.castCustom(fourthImage, me.state.guid);
    enum uint iceBlock = 45_438, icyVeins = 12_472;
    if (spell.id == iceBlock && glyphed(me, 56_372)) // "Your Frost Nova cooldown is now reset"
        me.classRules.hostResetCooldownsOf(EntityRef(me.state.guid), SpellFamily.mage, 0x40, 0);
    else if (spell.id == icyVeins && glyphed(me, 56_374)) // "removes all movement slowing and cast time slowing effects"
        removeAuras(me, me.unit, (aura) {
            foreach (i; 0 .. 3)
                if ((aura.effects & (1 << i)) && (aura.type(i) == AuraType.modDecreaseSpeed
                        || aura.type(i) == AuraType.hasteSpells && aura.amount[i] < 0))
                    return true;
            return false;
        });
    else if (ofFamily(spell, SpellFamily.mage, 0x100_0000) && glyphed(me, 56_375)) // Polymorph: "removes all damage
        removeDamageOverTime(me, target); // over time effects"
}

/// `unit` loses each aura `which` names.
package void removeAuras(Character me, UnitRef unit, scope bool delegate(Aura) which)
{
    import dmangos.world.spells.auraapplication : loseAuraOf;

    if (auto set = unit ? unit.auraSet : null)
        foreach (aura; set.list.dup)
            if (!aura.passive && which(aura))
                loseAuraOf(me.map, unit, aura);
}

private void priestGlyphs(Character me, const(SpellInfo)* spell, UnitRef target)
{
    enum uint dispelMagicIcon = 74, dispelHeals = 56_131, shieldHeals = 56_160;
    if ((spell.casting.spellFamilyFlags & 0x1_0000_0000) && spell.casting.spellIconId == dispelMagicIcon)
    {
        if (const percent = glyph(me, 55_677)) // Dispel Magic: "heals your target for $55677s1% of maximum health"
            if (target && !me.classRules.hostileTo(target))
                me.classRules.castCustom(dispelHeals, target.combatGuid,
                    CustomValues.first(cast(int)(cast(long) target.seenFields.maxHealth * percent / 100)));
    }
    else if (spell.casting.spellFamilyFlags & 0x1) // Power Word: Shield: "$55672s1% of the absorption amount"
        if (const percent = glyph(me, 55_672))
            if (auto shield = auraOn(me, target, SpellFamily.priest, 0x1))
                me.classRules.castCustom(shieldHeals, target.combatGuid, CustomValues.first(shield.amount[0] * percent / 100));
}

private void warriorGlyphs(Character me, const(SpellInfo)* spell, UnitRef target)
{
    enum uint blocking = 58_374, sunderArmor = 58_567;
    if (spell.casting.spellFamilyFlags & 0x200_0000_0000) // Shield Slam: "Increases your block value"
    {
        if (glyphed(me, 58_375))
            me.classRules.castCustom(blocking, me.state.guid);
    }
    else if (spell.casting.spellFamilyFlags & 0x40_0000_0000) // Devastate: "two stacks of Sunder Armor" (one its own)
        if (glyphed(me, 58_388) && target)
            me.classRules.castCustom(sunderArmor, target.combatGuid);
}

private void hunterGlyphs(Character me, const(SpellInfo)* spell, UnitRef target)
{
    enum uint petHappiness = 57_894;
    if (spell.casting.spellFamilyFlags & 0x800) // Arcane Shot: "$56841s1% of its mana cost if the target has one of your
    {                                           // Stings active on it"
        if (const percent = glyph(me, 56_841))
            if (auraOn(me, target, SpellFamily.hunter, 0x1080_0000_C000))
                me.state.modifyPower(Power.mana, me.spells.costOf(*spell) * percent / 100);
    }
    else if (ofFamily(spell, SpellFamily.hunter, 0x80_0000) && glyphed(me, 57_870) && target) // Mend Pet: its happiness
        me.classRules.castCustom(petHappiness, target.combatGuid);
}

/// Glyph of Totem of Wrath: "you gain $63280s1% of the totem's bonus spell power for $63283d", by the totem's rank.
private void totemOfWrath(Character me, const(SpellInfo)* spell)
{
    enum uint power = 63_283;
    static immutable uint[2][] ranks = [[30_706, 100], [57_720, 120], [57_721, 140], [57_722, 280]]; // (57658 and on)
    if (const percent = glyph(me, 63_280))
        foreach (rank; ranks)
            if (rank[0] == spell.id)
            {
                const share = rank[1] * percent / 100;
                me.classRules.castCustom(power, me.state.guid, CustomValues([share, share, 0], 0b11));
            }
}

/**
 * Guardian Spirit: it "prevents the target from dying by sacrificing itself. This sacrifice terminates the effect but
 * heals the target of $47788s2% of their maximum health" (its tooltip; 48153 the heal): what is left of `damage` about
 * to hit `me`.
 */
package uint guardianSpirit(Character me, uint damage)
{
    enum uint spirit = 47_788, heals = 48_153;
    if (!isWotlk || damage < me.state.values.health)
        return damage;
    auto aura = me.state.auras.find(spirit);
    if (aura is null)
        return damage;
    const healed = cast(int)(cast(long) me.state.values.maxHealth * aura.spell.simpleValue(1) / 100);
    me.auras.removeAura(aura);
    me.classRules.castCustom(heals, me.state.guid, CustomValues.first(healed));
    return 0;
}

/// Guardian Spirit ran out on `holder`, unspent: "the cooldown is reset to ${$63231m1/60} min" with its priest's glyph.
package void guardianSpiritRanOut(Character holder, const Aura aura)
{
    enum uint spirit = 47_788;
    if (aura.spell.id != spirit || holder.map is null)
        return;
    if (auto priest = cast(Character) holder.map.find(aura.caster))
        if (priest.state !is null && !priest.spells.cooldowns.ready(spirit))
            if (const seconds = glyph(priest, 63_231))
                priest.spells.cooldowns.set(spirit, seconds * 1000);
}

/// What Glyph of Drain Soul adds to a Soul Shard of `aura`'s: "occasionally creates an additional soul shard" (how often:
/// its record's misc value, 12 percent).
int moreSoulShards(Character warlock, const Aura aura)
{
    import std.random : uniform01;

    enum ulong drainSoul = 0x4000;
    if (!isWotlk || !ofFamily(aura.spell, SpellFamily.warlock, drainSoul))
        return 0;
    auto worn = warlock.state.auras.find(58_070);
    return worn !is null && uniform01(warlock.map.random) * 100 < worn.misc(0) ? 1 : 0;
}

/// Glyph of Sunder Armor: "Your Sunder Armor ability affects a second nearby target": the targets it gives `spell`
/// (Sunder Armor itself, 7386, which casts its debuff at each).
package int sunderTargets(Character me, const(SpellInfo)* spell)
{
    enum uint sunderArmor = 7386;
    return isWotlk && spell.id == sunderArmor ? glyph(me, 58_387) : 0;
}

/// Whether `spell` may be cast stunned only with a glyph `me` lacks: "Allows Pain Suppression to be cast while stunned"
/// (the spell's own attribute says it may; the glyph's that it needs it).
package bool needsGlyphStunned(Character me, const(SpellInfo)* spell)
{
    enum uint painSuppression = 33_206;
    return isWotlk && spell.id == painSuppression && !glyphed(me, 63_248);
}

/// What Glyph of Vigilance adds to the threat `spell` sends to the warrior `target`: "an additional $63326s1%".
package int glyphOfVigilance(M)(M map, const(SpellInfo)* spell, ulong target)
{
    enum uint vigilanceThreat = 59_665;
    if (!isWotlk || spell.id != vigilanceThreat)
        return 0;
    auto warrior = cast(Character) map.find(target);
    return warrior is null || warrior.state is null ? 0 : glyph(warrior, 63_326);
}

/// The hunter `me`'s Freezing Trap (or Arrow) went from `target`: Glyph of Freezing Trap's slow, "When your Freezing Trap
/// breaks, the victim's movement speed is reduced by $61394s1% for $61394d" (on the victim by itself: its target).
package void freezingTrapBroke(Character me, UnitRef target, const Aura trap)
{
    import dmangos.world.spells.auraapplication : applyAura;
    import dmangos.world.spells.caster : Caster;

    enum uint slow = 61_394;
    if (!target || !target.alive || !ofFamily(trap.spell, SpellFamily.hunter, 0x8) || !trap.has(AuraType.modStun)
            || !glyphed(me, 56_845))
        return;
    if (const spell = me.env.worldData.spells.spell(slow))
    {
        auto caster = Caster.of(me);
        applyAura(caster, spell, 0, target, 1);
    }
}

/// The glyphs' changes of `spell`'s `values` as its auras go on `target`: Glyph of Salvation's "When you cast Hand of
/// Salvation on yourself, it also reduces damage taken by $63225s1%" (its second effect, 0 without it).
package void glyphedValues(C)(ref C caster, const(SpellInfo)* spell, ulong target, ref int[3] values)
{
    enum uint handOfSalvation = 1038;
    if (spell.id == handOfSalvation && target == caster.guid)
        if (auto me = caster.character)
            values[1] -= glyph(me, 63_225);
}

/**
 * Aspect of the Viper: "causing ranged and melee attacks to regenerate mana" (34074's tooltip; "Mana gained is based on
 * the speed of your ranged weapon", 34075's): a percent of all its mana for each second of that speed (TrinityCore
 * 3.3.5's share: no client data says), and its glyph's "amount of mana gained from attacks ... by $56851s1%".
 */
package bool aspectOfTheViper(C)(Character me, const Aura aura, ref C[] casts)
{
    enum uint viper = 34_074, regains = 34_075;
    if (aura.spell.id != viper)
        return false;
    const most = me.state.values.maxPower(Power.mana);
    const mana = most * (me.state.stats.attackTime[2] / 1000.0f) / 100 * (100 + glyph(me, 56_851)) / 100
        * (100 + bonusOf(me, 38_390)) / 100; // (38390: "Increases the mana you gain from your Aspect of the Viper by $s1%")
    casts ~= C(regains, me.state.guid, CustomValues.first(cast(int) mana));
    return true;
}

/// What the warlock `me`'s glyphs add to its demon `entry`: "Increases your Voidwalker's total Stamina by $56247s1%",
/// "Increases the Felguard's total attack power by $56246s1%".
void demonGlyphs(Character me, uint entry, out int stamina, out int attack)
{
    enum uint voidwalker = 1860, felguard = 17_252;
    if (entry == voidwalker)
        stamina = glyph(me, 56_247);
    else if (entry == felguard)
        attack = glyph(me, 56_246);
}

/// Glyph of Shadowfiend: "Receive $58227s1% of your maximum mana if your Shadowfiend dies from damage" (`fallen`: the
/// entry of the pet of `me` that did).
void shadowfiendFell(Character me, uint fallen)
{
    enum uint npcShadowfiend = 19_668, glyphOfShadowfiend = 58_228, mana = 58_227;
    if (isWotlk && fallen == npcShadowfiend && glyphed(me, glyphOfShadowfiend))
        me.spells.castTriggeredAt(mana, me.state.guid);
}

/// Glyph of Succubus: "Your Succubus's Seduction ability also removes all damage over time effects from the target".
void seductionCleanses(Character me, UnitRef target)
{
    if (me.state !is null && target && glyphed(me, 56_250))
        removeDamageOverTime(me, target);
}

/// `target` loses its damage over time (Glyphs of Polymorph and of Succubus), not Shadow Word: Death's.
private void removeDamageOverTime(Character me, UnitRef target)
{
    enum uint shadowWordDeath = 32_409;
    removeAuras(me, target, (aura) => aura.spell.id != shadowWordDeath && (aura.has(AuraType.periodicDamage)
        || aura.has(AuraType.periodicDamagePercent) || aura.has(AuraType.periodicLeech)));
}

/**
 * 3.3.5a's Devour Magic devoured an effect: "the Felhunter will be healed for $s2" (its tooltip; by 19658, the rank's
 * amount), and Glyph of Felhunter's "you will also be healed for that amount".
 */
void devoured(C)(ref C caster, const(SpellInfo)* spell)
{
    import dmangos.world.creatures.eventai : castTriggered;

    enum uint heals = 19_658;
    static immutable uint[] ranks = [19_505, 19_731, 19_734, 19_736, 27_276, 27_277, 48_011];
    auto hunter = caster.creature;
    bool ofIts;
    foreach (rank; ranks)
        ofIts |= rank == spell.id;
    if (!ofIts || hunter is null || !hunter.alive)
        return;
    const amount = CustomValues.first(spell.simpleValue(1));
    hunter.ai.castSpell(caster.lore.worldData.spells.spell(heals), hunter.guid, castTriggered, amount);
    if (auto owner = cast(Character) caster.map.find(hunter.petOwner))
        if (owner.state !is null && glyphed(owner, 56_249))
            owner.classRules.castCustom(heals, owner.state.guid, amount);
}

/// The factor on area damage at `victim` by Glyph of Snake Trap: "Snakes from your Snake Trap take $56849s1% reduced
/// damage from area of effect spells".
package float snakeTrapFactor(UnitRef victim)
{
    enum uint venomousSnake = 19_833, viper = 19_921;
    if (!isWotlk || victim.kind != UnitKind.creature || !victim.creature.guardianOwner
            || victim.creature.template_.entry != venomousSnake && victim.creature.template_.entry != viper)
        return 1;
    auto hunter = cast(Character) victim.map.find(victim.creature.guardianOwner);
    return hunter is null || hunter.state is null ? 1 : 1 - glyph(hunter, 56_849) / 100.0f;
}
