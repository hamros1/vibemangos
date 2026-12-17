/**
 * 3.3.5a's spells, talents and glyphs whose second half the client's data leaves to the server: what follows a cast
 * that landed, an effect that a glyph takes away, a tick that looks at its bearer. (Spell.dbc's tooltips are quoted
 * where they are done; `dmangos.world.spells.wotlkclassprocs` has the procs.)
 */
module dmangos.world.spells.wotlklanded;

import dmangos.clientversion : isWotlk;
import dmangos.world.character : Character;
import dmangos.world.combat.unit : UnitKind, UnitRef;
import dmangos.world.core.map : Map;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.objects.movement : Position;
import dmangos.world.spells : SpellInfo;
import dmangos.world.spells.auras : Aura;
import dmangos.world.spells.classspells : CustomValues, ofFamily, SpellFamily;
import dmangos.world.spells.glyphs : glyph, glyphed;
import dmangos.world.spells.ids : AuraType, SpellEffect;

private enum ulong word2 = 1UL << 32;
private enum ulong layOnHands = 0x8000, bloodBoil = 0x4_0000, howlingBlast = 0x2 * word2;

/// `me`'s `spell` reached `landed`: what follows.
package void landedRules(Character me, const(SpellInfo)* spell, const(ulong)[] landed)
{
    enum uint divinity = 54_939, divinityMana = 54_986, boiled = 65_658;
    if (ofFamily(spell, SpellFamily.paladin, layOnHands) && glyphed(me, divinity))
    {
        // "also grants you as much mana as it grants your target"
        if (spell.effect[1] == SpellEffect.energize && landed[0] != me.state.guid)
        {
            const mana = me.spells.effectMod(spell, 1, spell.simpleValue(1));
            me.classRules.castCustom(divinityMana, me.state.guid, CustomValues([0, mana, 0], 0b10));
        }
    }
    else if (ofFamily(spell, SpellFamily.deathKnight, bloodBoil)) // (its runic power, once a cast)
        me.classRules.castCustom(boiled, me.state.guid);
}

/// Whether a glyph of `me`'s takes effect `i` away from its `spell`: Fireball "removes the damage over time effect",
/// Frostbolt "the slowing effect"; Blast Wave, Thunderstorm and Typhoon "no longer knock enemies back".
package bool glyphedAway(Character me, const(SpellInfo)* spell, size_t i)
{
    enum uint fireball = 56_368, frostbolt = 56_370, blastWave = 62_126, thunderstorm = 62_132, typhoon = 62_135;
    if (!isWotlk)
        return false;
    const type = spell.casting.applyAuraName[i];
    if (type == AuraType.periodicDamage)
        return ofFamily(spell, SpellFamily.mage, 0x1) && glyphed(me, fireball);
    if (type == AuraType.modDecreaseSpeed)
        return ofFamily(spell, SpellFamily.mage, 0x20) && glyphed(me, frostbolt);
    if (spell.effect[i] != SpellEffect.knockBack)
        return false;
    return (ofFamily(spell, SpellFamily.mage, 0x40 * word2) && glyphed(me, blastWave))
        || (ofFamily(spell, SpellFamily.shaman, 0x2000 * word2) && glyphed(me, thunderstorm))
        || (ofFamily(spell, SpellFamily.druid, 0x100_0000 * word2) && glyphed(me, typhoon));
}

/// `me`'s `spell` stopped at an immunity of `target`'s: Deep Freeze "Deals ... damage to targets permanently immune to
/// stuns" (71757), creatures of no player.
package void stoppedByImmunity(Character me, const(SpellInfo)* spell, size_t i, UnitRef target)
{
    enum uint deepFreeze = 44_572, freezeDamage = 71_757;
    if (isWotlk && me !is null && spell.id == deepFreeze && i == 0 && target.kind == UnitKind.creature && target.alive
            && !target.creature.guardianOwner && target.creature.petData is null)
        me.classRules.castCustom(freezeDamage, target.combatGuid);
}

/// `me` (if a player) taunted `target`, who fought another, by `spell`: Hand of Reckoning's "If the target is not targeting
/// you, it takes ${1+0.5*$AP} Holy damage" (its tooltip).
package void taunted(Character me, const(SpellInfo)* spell, ulong target)
{
    enum uint handOfReckoning = 62_124, reckoning = 67_485;
    if (isWotlk && me !is null && spell.id == handOfReckoning)
        me.classRules.castCustom(reckoning, target, CustomValues.first(1 + me.state.stats.attackPower / 2));
}

/// Escape Artist (3.3.5a's is a script effect): "Escape the effects of any immobilization or movement speed reduction
/// effect". True if `spell` is it.
package bool escapeArtist(Character me, const(SpellInfo)* spell)
{
    enum uint escape = 20_589;
    if (spell.id != escape)
        return false;
    foreach (aura; me.state.auras.list.dup)
        if (!aura.passive && !aura.positive && (aura.has(AuraType.modRoot) || aura.has(AuraType.modDecreaseSpeed)))
            me.auras.removeAura(aura);
    return true;
}

/// The look of Polymorph: Sheep by the Glyph of the Penguin: its model instead of `model`.
package int polymorphLook(UnitRef caster, const(SpellInfo)* spell, int creature, int model)
{
    enum uint penguin = 52_648;
    enum int sheep = 16_372, penguinModel = 26_452;
    if (!isWotlk || creature != sheep || caster.kind != UnitKind.player || caster.session.state is null
            || !ofFamily(spell, SpellFamily.mage))
        return model;
    return glyphed(caster.session, penguin) ? penguinModel : model;
}

/**
 * A tick of `me`'s own aura whose trigger is the Dummy Trigger: the shaman's sets. Totemic Mastery: "Whenever you have an
 * air totem, an earth totem, a fire totem, and a water totem active at the same time" (38437 for 5 s at each tick);
 * Lightning Shield's mana (28820) goes with the shield. True if it was one of these.
 */
package(dmangos.world) bool totemTick(Character me, Aura aura)
{
    enum uint totemicMastery = 38_443, mastered = 38_437, shieldMana = 28_820, allTotems = 4;
    enum ulong lightningShield = 0x400;
    switch (aura.spell.id)
    {
    case totemicMastery:
        if (me.pets.ownTotems().length >= allTotems)
            me.classRules.castCustom(mastered, me.state.guid);
        return true;
    case shieldMana:
        bool shielded;
        foreach (other; me.state.auras.list)
            shielded |= ofFamily(other.spell, SpellFamily.shaman, lightningShield);
        if (!shielded)
            me.auras.removeAura(aura);
        return true;
    default:
        return false;
    }
}

/**
 * The druid's healing set (70664): "Each time your Rejuvenation spell heals a target, it has a $h% chance to jump to a
 * new target at full duration": a tick of `amount` of `aura` on `holder`, at a hurt group member near it that has none
 * of the druid's, as 70691.
 */
package(dmangos.world) void rejuvenationJumps(Aura aura, UnitRef holder)
{
    import std.random : uniform, uniform01;
    import dmangos.world.spells.auraapplication : applyAura;
    import dmangos.world.spells.caster : Caster;
    import dmangos.world.spells.casting : radius;
    import dmangos.world.spells.glyphs : auraOn;

    enum uint set = 70_664, jumped = 70_691;
    enum ulong rejuvenation = 0x10;
    if (!isWotlk || !ofFamily(aura.spell, SpellFamily.druid, rejuvenation))
        return;
    auto druid = cast(Character) holder.map.find(aura.caster);
    if (druid is null || druid.state is null)
        return;
    auto worn = druid.state.auras.find(set);
    const spell = druid.env.worldData.spells.spell(jumped);
    if (worn is null || spell is null || uniform01(druid.map.random) * 100 >= worn.spell.casting.procChance)
        return;
    const reach = radius(*spell, 0, druid.env.clientData);
    auto caster = Caster.of(druid);
    UnitRef[] hurt;
    void consider(ulong guid)
    {
        auto who = druid.map.unit(guid);
        if (who && who != holder && who.alive && who.healthPercent < 100
                && who.position.distanceSq(holder.position) <= reach * reach
                && auraOn(druid, who, SpellFamily.druid, rejuvenation) is null)
            hurt ~= who;
    }

    if (auto group = caster.lore.groups.of(druid.state.guid))
        foreach (ref slot; group.members)
            consider(slot.guid);
    else
        consider(druid.state.guid);
    if (!hurt.length)
        return;
    const outer = druid.classRules.swapCustom(CustomValues.first(aura.amount[0]));
    scope (exit)
        druid.classRules.effectCustom = outer;
    applyAura(caster, spell, 0, hurt[uniform(0, hurt.length, druid.map.random)], 0);
}

/// Roar of Sacrifice: "$s2% of all damage taken by that target is also taken by the pet" (as 67481).
package(dmangos.world) void roarOfSacrifice(Character me, uint school, uint damage)
{
    import dmangos.world.combat.unit : Blow, dealDamage;

    enum uint roar = 53_480;
    if (!isWotlk || !damage)
        return;
    auto aura = me.state.auras.find(roar);
    auto pet = aura is null ? UnitRef.init : me.map.unit(aura.caster);
    const share = aura is null ? 0 : cast(uint)(ulong(damage) * aura.spell.simpleValue(1) / 100);
    if (pet && pet.alive && share)
        dealDamage(UnitRef.init, pet, share, Blow.spell(school));
}

/**
 * Divine Sacrifice: what `aura` may yet take of `share` for its paladin: "up to a maximum of $s3% of the Paladin's health
 * times the number of party members". (What it took is kept on the paladin's own aura.)
 */
package(dmangos.world) uint sacrificeTakes(const Aura aura, UnitRef paladin, uint share)
{
    import dmangos.world.spells.caster : Caster;

    auto own = sacrificeOf(aura, paladin);
    if (own is null)
        return share;
    auto group = Caster.of(paladin.session).lore.groups.of(paladin.combatGuid);
    const most = cast(long) paladin.fields.maxHealth * own.spell.simpleValue(2) / 100
        * (group is null ? 1 : group.members.length);
    const left = most - own.scriptValue;
    return left <= 0 ? 0 : share < left ? share : cast(uint) left;
}

/// `paladin` took `share` by its Divine Sacrifice `aura`: "Damage which reduces the Paladin below $s2% health will break
/// the effect", as does its end.
package(dmangos.world) void sacrificeTaken(const Aura aura, UnitRef paladin, uint share, bool all)
{
    auto own = sacrificeOf(aura, paladin);
    if (own is null)
        return;
    own.scriptValue += share;
    if (all || !paladin.alive || paladin.healthPercent < own.spell.simpleValue(1))
        paladin.session.auras.removeAura(own);
}

private Aura sacrificeOf(const Aura aura, UnitRef paladin)
{
    enum uint divineSacrifice = 64_205;
    return !isWotlk || aura.spell.id != divineSacrifice || paladin.kind != UnitKind.player
        || paladin.session.state is null ? null : paladin.session.state.auras.find(divineSacrifice);
}

/**
 * `unit` is thrown from `from` by a knockback of `horizontal` and `vertical` yards a second: a player by its client, a
 * creature (3.3.5a) to where its flight ends, or as far on the way as it can see. Not a boss, nor one that its script, a seat, a root or a totem's
 * post holds (one immune to the effect: `applyEffect`).
 */
package void thrownBack(UnitRef unit, Map map, Position from, float horizontal, float vertical)
{
    import std.math : atan2, cos, sin;
    import dmangos.world.core.terrain : invalidHeight;
    import dmangos.world.creatures.motion : toss;
    import dmangos.world.objects.movement : jumpGravity;
    import std.typecons : No;

    if (unit.kind == UnitKind.player)
        unit.session.knockedBack(from, horizontal, vertical);
    if (!isWotlk || unit.kind != UnitKind.creature)
        return;
    auto creature = unit.creature;
    enum uint worldBoss = 3;
    if (!creature.alive || creature.template_.rank == worldBoss || creature.scriptRooted || creature.seated
            || creature.ridingPlatform || creature.totemOwner || creature.auras.has(AuraType.modRoot)
            || creature.flyingMovement || horizontal <= 0 || vertical <= 0)
        return;
    const at = creature.spline.finalized ? creature.position : creature.spline.position;
    const angle = atan2(at.y - from.y, at.x - from.x), reach = 2 * vertical / jumpGravity * horizontal;
    foreach (part; [1.0f, 0.75f, 0.5f, 0.25f])
    {
        Position end = at;
        end.x += cos(angle) * reach * part;
        end.y += sin(angle) * reach * part;
        const ground = map.groundHeight(end.x, end.y, at.z + 5, No.swim);
        if (ground > invalidHeight)
            end.z = ground;
        enum float drop = 10;
        if (end.z < at.z - drop || end.z > at.z + drop || !map.inLineOfSight(at, end))
            continue;
        toss(creature, map, end, horizontal);
        creature.thrown = true;
        return;
    }
}

/// Whether another than Vigilance gives `me` its 3% less damage taken (68066): Blessing of Sanctuary, Renewed Hope.
package bool guardedOtherwise(Character me)
{
    foreach (other; [20_911u, 25_899, 63_944])
        if (me.state.auras.find(other) !is null)
            return true;
    return false;
}

/// The Northrend engineers' potion injectors: "Increased effect for engineers!": a quarter more (both MaNGOS cores).
package int injected(Character me, const(SpellInfo)* spell, int value)
{
    enum uint engineering = 202;
    if (!isWotlk || spell.id < 67_486 || spell.id > 67_490 || spell.id == 67_488)
        return value;
    return me.state.skillValue(engineering)[0] ? value + value / 4 : value;
}
