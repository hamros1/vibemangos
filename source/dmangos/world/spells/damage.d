/**
 * What a spell does to a unit's health and power, whoever casts it and whoever it reaches (docs/SPELLS.md, step 2):
 * spell damage, heals, power given, burnt or drained, health leeched.
 *
 * Each is written once over a `Caster` (a player, a creature, a pet, a totem) and a `UnitRef`: the caster's numbers
 * (its spell power, crit, modifiers: `Caster`'s hooks) and the victim's (its auras, armor, resistances, shields)
 * meet here, the combat log is told, and the blow goes the one way damage goes (`dealDamage`).
 */
module dmangos.world.spells.damage;

import std.typecons : Flag, No, Yes;

import dmangos.cluster.protocol : AreaDamage, PartyHeal;
import dmangos.world.spells.caster : Caster;
import dmangos.world.spells.glyphs : snakeTrapFactor;
import dmangos.world.combat : Fighter, Immunities;
import dmangos.world.objects.movement : Position;
import dmangos.world.spells.ids;
import dmangos.world.spells : SpellInfo;
import dmangos.world.combat.unit : UnitKind, UnitRef;
import dmangos.clientversion : isTbc, isWotlk;
import dmangos.world.combat : resilienceCritFactor, resilienceReduced, resilientAgainst;
import dmangos.world.combat : MeleeDamage, MeleeHitOutcome, VictimState;
import dmangos.world.spells.casting : isNextMeleeSwingSpell, SpellMissInfo;
import dmangos.world.creatures.ai : assistThreat;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.objects : isPlayerGuid;
import dmangos.world.spells.auras : AuraSet;
import dmangos.world.spells.classspells : ClassRules;
import dmangos.world.spells.wotlkclassrules : healingFromCaster;
import dmangos.world.spells.ids : AuraType;
import dmangos.world.core.defines : Power;

enum float spellJumpRadius = 10;

/// The spell's multiplier applied once per jump, before the recipient's modifiers.
struct SpellBounce
{
    float multiplier = 1;
    uint index;

    uint scale(uint amount) const
    {
        if (!index || !(multiplier > 0))
            return amount;
        float scaled = amount;
        foreach (_; 0 .. index)
            scaled *= multiplier;
        return cast(uint) scaled;
    }
}

/// How a spell's damage comes.
struct SpellDamage
{
    bool withBonus = true; /// the caster's spell power by the spell's coefficient
    int modOp = -1;        /// a `SpellModOp` its modifiers apply as (`SPELLMOD_DAMAGE`); -1: none
    bool periodic;         /// a tick (a persistent area's, a drain's): never crits, and sets off what a tick does
    bool weaponRolled;     /// a creature's weapon ability: its melee roll made it already (armor, crit)
    SpellBounce bounce;
    float factor = 1;      /// the class rules' factor on the whole, spell power in (Ice Lance's, Molten Fury's)
}

/// `SPELL_ATTR_EX2_CANT_CRIT`.
enum uint spellAttrEx2CantCrit = 0x20000000;

/**
 * `victim` with its flat damage taken of `school` by `coefficient`, the share of the spell's power its hit has: 2.4.3's
 * Judgement of the Crusader "increasing Holy damage taken by up to $21183s1" (the seal's tooltip), as spell power
 * counts (a quick spell's or a tick's less).
 */
Fighter flatTakenBy(Fighter victim, uint school, float coefficient) pure nothrow @nogc @safe
{
    static if (isTbc && !isWotlk)
        if (school < 7 && victim.damageTakenFlat[school] > 0 && coefficient >= 0 && coefficient < 1)
            victim.damageTakenFlat[school] = cast(int)(victim.damageTakenFlat[school] * coefficient);
    return victim;
}

/// The coefficient (`bonusCoefficient`) of `spell`'s direct damage effect (`heal`: its heal), its first.
float directCoefficient(ref Caster caster, const(SpellInfo)* spell, bool heal)
{
    import std.algorithm.searching : canFind;

    static if (!isWotlk)
    {
        // Blizzard's 1.12 change specified 80% for Life Tap rank 3 onward. Live 2.3 tests measured the same share,
        // and the proposed 2.4 change was reverted. Its dummy effect uses this bonus for both health and mana.
        static immutable uint[] scaledLifeTap = [1456, 11687, 11688, 11689, 27222];
        if (!heal && scaledLifeTap.canFind(spell.id))
            return 0.8f;
    }
    foreach (i; 0 .. 3)
        if (heal ? spell.effect[i] == SpellEffect.heal
            : (spell.effect[i] == SpellEffect.schoolDamage || spell.effect[i] == SpellEffect.healthLeech))
            return caster.coefficient(spell, i);
    return 0;
}

/**
 * A spell that crits for sure: 3.3.5a's Lava Burst at a target with the caster's Flame Shock ("If your Flame Shock is
 * on the target, Lava Burst will deal a critical strike": its tooltip).
 */
private bool surelyCrits(const ref SpellInfo spell, const(AuraSet)* victimAuras,
    ulong caster)
{
    static if (isWotlk)
    {
        enum uint shaman = 11;
        enum ulong flameShock = 0x1000_0000, lavaBurst = 0x1000_0000_0000; // (its second word's 0x1000)
        if (victimAuras is null || spell.casting.spellFamilyName != shaman || !(spell.casting.spellFamilyFlags & lavaBurst))
            return false;
        foreach (aura; victimAuras.list)
            if (aura.caster == caster && aura.spell.casting.spellFamilyName == shaman
                    && (aura.spell.casting.spellFamilyFlags & flameShock))
                return true;
    }
    return false;
}

/**
 * The damage bonus of a direct spell: the caster's spell power for the spell's school times its damage effect's
 * coefficient (`bonusCoefficient`). Physical spells get none.
 */
uint spellDamageBonus(ref Caster caster, const(SpellInfo)* spell, uint school)
{
    if (school == 0 || school >= 7)
        return 0;
    import dmangos.world.spells.foreverrules : arcaneWrathPower;

    int done = caster.spellPower(1 << school) + relicBonus(caster, spell, heal: false);
    if (auto p = caster.character) // (a Forever realm's Arcane Wrath: its share of the caster's mana)
        done += arcaneWrathPower(p.env.clientData, spell.casting.spellFamilyName, spell.casting.spellIconId,
            spell.simpleValue(1), p.state.values.maxPower(0));
    return done <= 0 ? 0 : cast(uint)(done * directCoefficient(caster, spell, heal: false));
}

/// The healing bonus: the caster's healing power times its heal's coefficient.
uint healingBonus(ref Caster caster, const(SpellInfo)* spell)
{
    const done = caster.healingPower() + relicBonus(caster, spell, heal: true);
    return done <= 0 ? 0 : cast(uint)(done * directCoefficient(caster, spell, heal: true));
}

/// The relics' spells whose aura adds to the spell power of the spells it affects (`spell_affect`, else its
/// `EffectItemType`), as healing (`spell_increased_healing_done_dummy`: Totem of Life, Libram of Divinity) or damage
/// (`spell_increased_spell_damage_done_dummy`: Totem of Rage).
private immutable uint[] relicHealing = [27855, 28851, 28853, 28856], relicDamage = [27859, 28857];

/**
 * What `caster`'s relics add to the power `spell` is cast with (CMaNGOS's `SCRIPT_LOCATION_SPELL_DAMAGE_DONE` and
 * `_HEALING_DONE` auras: their amount to its "advertised benefit", before the coefficient), for a spell of the
 * relic's class whose family flags its mask names. A mask of none (28857's) affects nothing, as there.
 */
int relicBonus(ref Caster caster, const(SpellInfo)* spell, bool heal)
{
    import std.algorithm.searching : canFind;
    import dmangos.world.spells.procs : affectMaskOf;

    auto auras = caster.unit.auraSet;
    if (auras is null || !spell.casting.spellFamilyFlags)
        return 0;
    const ids = heal ? relicHealing : relicDamage;
    int bonus;
    foreach (aura; auras.list)
        if (ids.canFind(aura.spell.id) && aura.spell.casting.spellFamilyName == spell.casting.spellFamilyName
                && (affectMaskOf(aura.spell, 0) & spell.casting.spellFamilyFlags))
            bonus += aura.amount[0];
    return bonus;
}

/// The crit chance more of a spell of `school` at the bearer of `auras` (`MOD_ATTACKER_SPELL_CRIT_CHANCE`, of the
/// schools of its misc value: Winter's Chill's frost only).
float spellCritTaken(A)(const ref A auras, uint school)
{
    import dmangos.world.spells.auras : AuraType;

    return school < 7 ? auras.totalByMiscMask(AuraType.modAttackerSpellCritChance, 1 << school) : 0;
}

/// The victim's spell damage multiplier for a weapon ability that has already rolled its attack.
package uint weaponRolledAmount(uint damage, uint school, const ref Fighter target)
{
    return school < 7 ? cast(uint)(damage * target.damageTaken[school]) : damage;
}

/**
 * `damage` of `school` (an index) from `caster`'s `spell` to `victim`, as `how` says it comes: the caster's spell
 * power and modifiers, the auras of both, a crit, armor (physical) or a partial resist (not holy, not a binary spell),
 * the victim's shields; the combat log (`SMSG_SPELLNONMELEEDAMAGELOG`), the blow (`dealDamage`: threat, tapping,
 * death), and the procs. Returns the damage dealt.
 */
uint spellDamage(ref Caster caster, const(SpellInfo)* spell, UnitRef victim, uint damage, uint school,
    SpellDamage how = SpellDamage.init)
{
    import std.random : uniform, uniform01;
    import dmangos.world.combat : armorAgainst, armorReducedDamage, partiallyResisted;
    import dmangos.world.creatures.ai : spellAttrEx2NoInitialThreat;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.spells.casting : isBinarySpell;
    import dmangos.protocol.spell : nonMeleeDamageLog;
    import dmangos.world.spells.modifiers : SpellModOp;
    import dmangos.world.combat.unit : Blow, dealDamage;

    if (!victim || !caster)
        return 0;
    auto map = caster.map;
    // Physical, untyped damage explicitly exempt from both sides' modifiers carries the
    // scripted amount to the target. Decimate (28375) uses this combination.
    const fixedAmount = school == 0 && spell.casting.dmgClass == DamageClass.none
        && (spell.casting.attributesEx3 & 0x20000000) && (spell.casting.attributesEx4 & 0x100);
    if (how.withBonus && !fixedAmount)
    {
        import dmangos.world.spells.foreverrules : summonHawkPower, wintersChillPower;

        damage += spellDamageBonus(caster, spell, school); // (and a Forever realm's Winter's Chill on Cone of Cold)
        if (auto p = caster.character) // (a Forever realm's Summon Hawk: its dive by ranged attack power)
            damage += summonHawkPower(caster.lore.clientData, spell.id, p.state.stats.rangedAttackPower);
        if (const victimAuras = victim.auraSet)
            damage += wintersChillPower(caster.lore.clientData, *spell, victimAuras.list, caster.guid,
                caster.spellPower(1 << school));
    }
    if (how.modOp >= 0 && !fixedAmount)
        damage = caster.spellMod(cast(SpellModOp) how.modOp, spell, damage);
    damage = how.bounce.scale(damage);
    if (how.factor != 1)
        damage = cast(uint)(damage * how.factor);
    const target = victim.fighter;
    bool crit, convertedCrit;
    uint resisted;
    if (how.weaponRolled)
        damage = weaponRolledAmount(damage, school, target);
    else if (!fixedAmount)
    {
        const taking = flatTakenBy(target, school, directCoefficient(caster, spell, heal: false));
        damage = caster.damageFactors(damage, school, taking);
        const victimAuras = victim.auraSet;
        static if (isWotlk) // Haunt's, Noxious Stings' (aura 271); Mangle's (255); Feint's (229, at an area spell)
        {
            if (victimAuras !is null)
                damage = cast(uint)(damage * victimAuras.fromCasterFactor(caster.guid, *spell)
                    * victimAuras.mechanicTakenFactor(*spell) * areaFactor(caster, spell, victim, school));
            if (!how.periodic) // (a pet's special attack under Kill Command: dmangos.world.spells.wotlkclassrules)
            {
                import dmangos.world.spells.wotlkclassrules : fireAndBrimstoneFactor, killCommandFactor;

                damage = cast(uint)(damage * killCommandFactor(caster) * fireAndBrimstoneFactor(caster, spell, victim));
            }
        }
        else static if (isTbc) // (2.4.3's Mangle on a bleed; Blessed Life's half)
        {
            if (victimAuras !is null)
                damage = cast(uint)(damage * victimAuras.mangleFactor(*spell));
            if (target.halvedChance > 0 && uniform01(map.random) * 100 < target.halvedChance)
                damage /= 2;
        }
        else if (victimAuras !is null) // (a Forever realm's 271: Winter's Chill's, Stormstrike's; its talents';
            damage = cast(uint)(damage * victimAuras.fromCasterFactor(caster.guid, *spell) // Avoidance's 229)
                * foreverHitFactor(caster, *victimAuras, spell) * areaFactor(caster, spell, victim, school));
        static if (isWotlk || !isTbc) // (Stormstrike's charges: 3.3.5a's, and a Forever realm's)
            if (victimAuras !is null)
                victim.spendFromCasterCharges(caster.guid, *spell);
        const weapon = Caster.weaponCrit(spell);
        const victimCrit = (victimAuras is null || weapon ? 0 : spellCritTaken(*victimAuras, school)) // Winter's Chill
            + foreverCritMore(caster, spell, victim);
        const resilience = weapon ? 0 : target.resilience[2]; // (2.4.3's: crit less often, less; a weapon's: its roll)
        // (3.3.5a: one over time may crit by the caster's `abilityPeriodicCrit`: Shadowform's SW:P, Pandemic's)
        static if (isWotlk)
            const periodicCrits = how.periodic && caster.unit.auraSet !is null
                && caster.unit.auraSet.affecting(AuraType.abilityPeriodicCrit, *spell);
        else
            enum periodicCrits = false;
        const mayCrit = (!how.periodic || periodicCrits) && !(spell.attributesEx2 & spellAttrEx2CantCrit);
        const roll = mayCrit ? uniform01(map.random) * 100 : 100, odds = caster.critChance(spell, victim) + victimCrit;
        crit = mayCrit && (roll < odds - resilience || surelyCrits(*spell, victimAuras, caster.guid));
        convertedCrit = mayCrit && !crit && resilience > 0 && roll < odds; // (patch 2.0.7)
        if (crit)
        {
            // (2.4.3's `MOD_ATTACKER_SPELL_CRIT_DAMAGE`, 205: a spell's crit on the target that percent more, by school)
            const taken = victimAuras is null || weapon ? 0
                : victimAuras.totalByMiscMask(AuraType.modAttackerSpellCritDamage,
                    1 << school);
            damage = cast(uint)(caster.critDamage(spell, damage, target.creatureType)
                * resilienceCritFactor(resilience) * (1 + taken / 100.0f));
        }
        if (school == 0)
            damage = cast(uint) armorReducedDamage(caster.level, armorAgainst(caster.fighter, target), damage);
        else if (school != 1 && !isBinarySpell(*spell)) // holy: no resistance; a binary spell: all or nothing
        {
            const r = partiallyResisted(damage, caster.targetResistance(victim.resistance(school), school), caster.level,
                target, binary: false, uniform!"[]"(1u, 10000u, map.random));
            damage = r.damage;
            resisted = r.resisted;
        }
    }
    damage = how.periodic ? damage : resilientAgainst(damage, caster.fighter, victim.fighter, spell.casting.dmgClass);
    const absorbed = isWotlk && unabsorbable(caster, spell) ? 0 : victim.absorb(school, damage, caster.guid); // shields
    caster.sendAround(nonMeleeDamageLog(target: victim.combatGuid,
        attacker: caster.guid, spell.id, damage, school, absorbed, resisted, No.periodic, 0, crit ? Yes.crit : No.crit,
        victim.health));
    if (victim.alive)
    {
        auto blow = how.periodic ? Blow.periodic(school) : Blow.spell(school, crit);
        blow.convertedCrit = convertedCrit;
        blow.by = spell;
        enum uint unholyAuraPulse = 17466, baronRivendare = 10440;
        blow.suppressCombat = spell.id == unholyAuraPulse && caster.creature !is null
            && caster.creature.spawn.entry == baronRivendare && (spell.attributesEx2 & spellAttrEx2NoInitialThreat);
        if (!blow.suppressCombat)
            caster.enteredCombat(damage);
        blow.threat = caster.threatFactor(spell); // (`SPELLMOD_THREAT`: Shadow Affinity)
        dealDamage(caster.unit, victim, damage, blow);
    }
    caster.damageDealt(spell, victim, crit ? Yes.crit : No.crit, damage, how.periodic ? Yes.periodic : No.periodic);
    return damage;
}

/**
 * A Forever realm's talents as player `caster`'s `spell` dealt `damage` to `victim` (`Caster.damageDealt`): Dark
 * Inspiration's buff (Mind Blast), Demonic Energies' heal of the pet, Bane of Havoc's share to the cursed target.
 */
void foreverDamageDone(ref Caster caster, const(SpellInfo)* spell, UnitRef victim, uint damage,
    Flag!"periodic" periodic)
{
    import dmangos.world.spells.foreverwarlock : baneOfHavoc, demonicEnergiesShare, havocShare, isHavoc;

    auto p = caster.character;
    if (p is null || !p.env.settings.forever)
        return;
    const client = caster.lore.clientData;
    if (!periodic)
        p.procs.darkInspiredBy(spell, 0, 0);
    if (!damage)
        return;
    import dmangos.world.spells.classspells : CustomValues;
    import dmangos.world.spells.foreverpaladin : lightsFury, sealOfFuryShield;

    if (const absorb = sealOfFuryShield(client, p.state.auras.list, caster.guid, spell.id, damage,
            p.state.fighter.canBlock)) // (Seal of Fury's shield, a shield on)
        p.classRules.castCustom(client.foreverSpell(lightsFury), caster.guid, CustomValues.first(absorb));
    auto pet = p.pets.ownPet;
    if (const heal = pet is null || !pet.alive ? 0 : demonicEnergiesShare(client, p.state.auras.list, 0, damage))
        spellHeal(caster, spell, caster.map.unitOf(pet), heal, SpellHeal(plain: true));
    const cursed = p.classRules.singleTargetOf(client.foreverSpell(baneOfHavoc));
    if (!cursed || cursed == victim.combatGuid || isHavoc(client, spell.id))
        return;
    auto other = caster.map.creatureAt(cursed);
    if (other is null || !other.alive)
        return;
    foreach (aura; other.auras.list)
        if (aura.caster == caster.guid && isHavoc(client, aura.spell.id))
        {
            if (const share = havocShare(client, spell.id, aura.amount[0], damage))
                p.spells.spellDamage(aura.spell, other, share, aura.spell.casting.school, withBonus: false,
                    periodic: true);
            return;
        }
}

/// A Forever realm's talents' factor on a hit or a tick by `caster` at a target of `victimAuras`: Fire Power, Power
/// in Light, Consecrated Ground; and Incinerate's under an Immolate.
float foreverHitFactor(ref Caster caster, const ref AuraSet victimAuras, const(SpellInfo)* spell)
{
    import dmangos.world.spells.foreverpaladin : consecratedGroundFactor;
    import dmangos.world.spells.foreverpriest : powerInLightFactor;
    import dmangos.world.spells.foreverrules : firePowerFactor;
    import dmangos.world.spells.foreverwarlock : incinerateFactor;

    if (caster.auras is null)
        return 1;
    const client = caster.lore.clientData;
    return firePowerFactor(client, caster.auras.list, victimAuras.list, caster.guid, *spell)
        * powerInLightFactor(client, caster.auras.list, victimAuras.list, caster.guid, *spell)
        * consecratedGroundFactor(client, caster.auras.list, victimAuras.list, caster.guid, *spell)
        * incinerateFactor(client, victimAuras.list, *spell);
}

/// A Forever realm's talents' crit chance more for `spell` at `victim`: Early Demise (Shadow Word: Death on the
/// wounded).
private float foreverCritMore(ref Caster caster, const(SpellInfo)* spell, UnitRef victim)
{
    import dmangos.world.spells.foreverpriest : earlyDemiseCrit;

    return caster.auras is null ? 0
        : earlyDemiseCrit(caster.lore.clientData, caster.auras.list, *spell, victim.healthPercent);
}

private bool isDirectMagicDamageEffect(const ref SpellInfo spell, size_t i)
{
    return i < spell.effect.length && spell.effect[i] == SpellEffect.schoolDamage
        && spell.casting.school > 0 && spell.casting.school < 7
        && (spell.casting.dmgClass == DamageClass.magic || spell.casting.dmgClass == DamageClass.none);
}

private bool instantaneous(const ref SpellInfo spell)
{
    return !spell.isChannelled && spell.casting.speed <= 0;
}

/// The instant magical area effects that can be split between nodes.
bool isHostileAreaEffect(const ref SpellInfo spell, size_t i)
{
    import std.algorithm.searching : count;

    if (!instantaneous(spell) || !isDirectMagicDamageEffect(spell, i) || spell.effect[].count(SpellEffect.schoolDamage) != 1
        || spell.casting.chainTarget[i] > 1)
        return false;
    const a = spell.implicitTargetA[i], b = spell.casting.implicitTargetB[i];
    return b == ImplicitTarget.enemiesAroundSource
        || (b == ImplicitTarget.none && a == ImplicitTarget.enemiesAroundSource);
}

/// A magical hit that selects successive hostile targets, as Chain Lightning does.
bool isHostileChainEffect(const ref SpellInfo spell, size_t i)
{
    import std.algorithm.searching : count;

    return !spell.isChannelled && isDirectMagicDamageEffect(spell, i)
        && spell.effect[].count(SpellEffect.none) == spell.effect.length - 1
        && spell.implicitTargetA[i] == ImplicitTarget.enemy && spell.casting.implicitTargetB[i] == ImplicitTarget.none
        && spell.casting.chainTarget[i] > 1;
}

/// The explicit target of a proc sent to the node that simulates it.
bool isTargetedProcEffect(const ref SpellInfo spell, size_t i)
{
    if (i >= spell.effect.length || spell.casting.implicitTargetB[i] != ImplicitTarget.none
        || spell.casting.chainTarget[i] > 1)
        return false;
    const target = spell.implicitTargetA[i];
    if (target != ImplicitTarget.enemy && target != ImplicitTarget.friend && target != ImplicitTarget.unit
        && target != ImplicitTarget.unitRaid)
        return false;
    const effect = spell.effect[i];
    if (effect == SpellEffect.applyAura)
    {
        const mask = remoteTargetAuraEffects(spell, i);
        return mask && (mask & ((1 << i) - 1)) == 0;
    }
    return effect == SpellEffect.heal || isDirectMagicDamageEffect(spell, i);
}

/// Aura effects sharing a single explicit target and therefore one duration, slot and application.
package(dmangos.world) enum uint crystalPrison = 23015, crystalPrisonCompletion = 23019, crystalPrisonConjure = 23022;

ubyte remoteTargetAuraEffects(const ref SpellInfo spell, size_t first)
{
    const target = spell.implicitTargetA[first];
    const secondary = spell.casting.implicitTargetB[first];
    ubyte mask;
    foreach (i, effect; spell.effect)
    {
        if (effect != SpellEffect.applyAura || spell.implicitTargetA[i] != target
            || (spell.casting.implicitTargetB[i] != secondary && spell.id != crystalPrison)
            || spell.casting.chainTarget[i] > 1)
            continue;
        const aura = spell.casting.applyAuraName[i];
        if (aura == AuraType.modPossess || aura == AuraType.modPossessPet || aura == AuraType.modCharm)
            return 0;
        mask |= cast(ubyte)(1 << i);
    }
    return mask;
}

/// Keep the aura effects that the recipient can receive after the spell hits.
package ubyte unblockedAuraEffects(const ref SpellInfo spell, ubyte effects, const ref Immunities immune)
{
    if (!spell.ignoresImmunities && immune.any)
        foreach (i; 0 .. spell.effect.length)
            if ((effects & (1 << i)) && immune.toEffect(SpellEffect.applyAura, spell.casting.effectMechanic[i],
                spell.casting.applyAuraName[i]))
                effects &= cast(ubyte) ~(1 << i);
    return effects;
}

/// The hostile effect of a regular remote creature cast.
bool isCreatureTargetEffect(const ref SpellInfo spell, size_t i)
{
    return isTargetedProcEffect(spell, i) && (spell.implicitTargetA[i] == ImplicitTarget.enemy
        || spell.effect[i] == SpellEffect.schoolDamage) && spell.effect[i] != SpellEffect.heal;
}

/// The position or area used for a spell selecting creatures by database entry.
package(dmangos.world) ImplicitTarget namedCreatureShape(const ref SpellInfo spell, size_t i)
{
    const a = spell.implicitTargetA[i], b = spell.casting.implicitTargetB[i];
    with (ImplicitTarget)
    {
        if (b == none && (a == unitScriptNearCaster || a == enumUnitsScriptAoeAtSrcLoc || a == enumUnitsScriptInCone60))
            return a;
        if (a == casterSource && b == enumUnitsScriptAoeAtSrcLoc)
            return b;
        if ((a == database || a == locationCasterDest || (isWotlk && a == locationUnitPosition))
            && b == enumUnitsScriptAoeAtDestLoc)
            return b;
        return none;
    }
}

/// Whether this effect can run a database spell script.
package(dmangos.world) bool databaseSpellEffect(SpellEffect effect)
{
    return effect == SpellEffect.dummy || effect == SpellEffect.scriptEffect;
}

/// The first effect in a spell arriving at its named creature.
package(dmangos.world) size_t namedCreatureEffect(const ref SpellInfo spell)
{
    import dmangos.world.spells.classspells : SpellFamily;

    if (spell.isChannelled)
        return noEffect; // channels need their own lifetime and interrupt routing
    size_t first = noEffect;
    foreach (i, effect; spell.effect)
    {
        if (effect == SpellEffect.none)
            continue;
        if (spell.implicitTargetA[i] == ImplicitTarget.caster
            && spell.casting.implicitTargetB[i] == ImplicitTarget.none)
            continue;
        const shape = namedCreatureShape(spell, i);
        if (shape == ImplicitTarget.none || spell.casting.chainTarget[i] > 1 || spell.casting.school >= 7)
            return noEffect;
        if (first != noEffect && (spell.implicitTargetA[i] != spell.implicitTargetA[first]
            || spell.casting.implicitTargetB[i] != spell.casting.implicitTargetB[first]
            || (shape != ImplicitTarget.unitScriptNearCaster
                && spell.casting.radiusIndex[i] != spell.casting.radiusIndex[first])))
            return noEffect;
        if (effect == SpellEffect.applyAura)
        {
            if (!remoteTargetAuraEffects(spell, i) || (first != noEffect
                && spell.effect[first] != SpellEffect.applyAura && spell.effect[first] != SpellEffect.schoolDamage))
                return noEffect;
        }
        else if (first != noEffect || (effect != SpellEffect.heal && !isDirectMagicDamageEffect(spell, i)
            && !(databaseSpellEffect(effect) && spell.casting.spellFamilyName == SpellFamily.generic)))
            return noEffect;
        if (first == noEffect)
            first = i;
    }
    return first;
}

/// Drains whose entire channel aura can run on one hostile target.
package(dmangos.world) bool isRemoteLeechChannel(const ref SpellInfo spell)
{
    if (!spell.isChannelled || spell.casting.speed > 0)
        return false;
    bool drains;
    foreach (i, effect; spell.effect)
    {
        if (effect == SpellEffect.none)
            continue;
        const aura = spell.casting.applyAuraName[i];
        if (effect != SpellEffect.applyAura || spell.implicitTargetA[i] != ImplicitTarget.enemy
            || spell.casting.implicitTargetB[i] != ImplicitTarget.none || spell.casting.chainTarget[i] > 1
            || (aura != AuraType.periodicLeech && aura != AuraType.periodicManaLeech))
            return false;
        drains = true;
    }
    return drains;
}

/// Known named dummy auras that only show a channel and need no effect on its caster (30166, 30207: the Shadow
/// Grasps of Magtheridon's cube triggers and channelers; 38015: the Blue Beams on Hydross the Unstable).
package bool namedCreatureVisual(uint spell) pure nothrow @nogc @safe
{
    import std.algorithm.comparison : among;

    return spell.among(12623u, 12774u, 15281u, 23018u, 23642u, 24217u, 28078u, 30166u, 30207u, 38015u) != 0;
}

/// Keep the target visual for this long without a renewal from the caster.
package(dmangos.world) enum namedVisualLifetimeMs = 2_500;
package(dmangos.world) enum namedVisualRenewalMs = 1_000;

/// These channels run until the caster aborts, dies or loses the target.
package(dmangos.world) bool permanentNamedCreatureVisual(uint spell) pure nothrow @nogc @safe
{
    enum uint heartOfHakkarRitualVisual = 24217; // "Quest - Heart of Hakkar, Ritual Cast Visual": it ends
    return spell != heartOfHakkarRitualVisual && namedCreatureVisual(spell);
}

/// A named-target aura whose effects can all run on the same creature.
package(dmangos.world) size_t namedCreatureChannelEffect(const ref SpellInfo spell)
{
    import std.algorithm.comparison : among;

    if (!spell.isChannelled)
        return noEffect;
    // The prison's three effects share the Doomguard Commander. The periodic aura
    // carries the channel token, the immunity shares its hit, and the opening effect adds threat.
    if (spell.id == crystalPrison && spell.effect == [SpellEffect.threat, SpellEffect.applyAura, SpellEffect.applyAura]
        && spell.implicitTargetA[] == [ImplicitTarget.unitScriptNearCaster, ImplicitTarget.unitScriptNearCaster,
            ImplicitTarget.unitScriptNearCaster]
        && spell.triggerSpell[1] == crystalPrisonCompletion && spell.casting.applyAuraName[1] == AuraType.periodicTriggerSpell
        && spell.casting.applyAuraName[2] == AuraType.stateImmunity)
        return 1;
    size_t first = noEffect;
    bool finish, threat;
    foreach (i, effect; spell.effect)
    {
        if (effect == SpellEffect.none)
            continue;
        if (effect != SpellEffect.applyAura || spell.casting.chainTarget[i] > 1
            || namedCreatureShape(spell, i) != ImplicitTarget.unitScriptNearCaster)
            return noEffect;
        const aura = spell.casting.applyAuraName[i];
        if (aura == AuraType.modThreat)
            threat = true;
        else if (aura == AuraType.periodicTriggerSpell)
        {
            if (spell.triggerSpell[i])
            {
                if (finish || !spell.casting.amplitude[i])
                    return noEffect;
                finish = true;
            }
        }
        else if (!(aura == AuraType.dummy && namedCreatureVisual(spell.id))
            && !aura.among(AuraType.periodicHeal, AuraType.modDamageDone, AuraType.modMeleeHaste, AuraType.modScale))
            return noEffect;
        if (first == noEffect)
            first = i;
    }
    return threat && !finish ? noEffect : first;
}

/// The potential completion effect. The world also checks its timing and the child spell.
package(dmangos.world) size_t namedChannelTriggerEffect(const ref SpellInfo spell)
{
    foreach (i, trigger; spell.triggerSpell)
        if (trigger && spell.effect[i] == SpellEffect.applyAura
            && spell.casting.applyAuraName[i] == AuraType.periodicTriggerSpell)
            return i;
    return noEffect;
}

unittest
{
    SpellInfo channel;
    channel.attributesEx = 0x04;
    channel.effect[0] = SpellEffect.applyAura;
    channel.implicitTargetA[0] = ImplicitTarget.unitScriptNearCaster;
    channel.casting.applyAuraName[0] = AuraType.dummy;
    assert(namedCreatureChannelEffect(channel) == noEffect);
    channel.casting.applyAuraName[0] = AuraType.periodicTriggerSpell;
    assert(namedCreatureChannelEffect(channel) == 0);
    channel.triggerSpell[0] = 1;
    assert(namedCreatureChannelEffect(channel) == noEffect);
    channel.casting.amplitude[0] = 2000;
    assert(namedCreatureChannelEffect(channel) == 0 && namedChannelTriggerEffect(channel) == 0);
    channel.casting.applyAuraName[0] = AuraType.periodicHeal;
    assert(namedCreatureChannelEffect(channel) == 0);
    channel.triggerSpell[0] = 0;
    channel.effect[1] = SpellEffect.applyAura;
    channel.implicitTargetA[1] = ImplicitTarget.unitScriptNearCaster;
    channel.casting.applyAuraName[1] = AuraType.modMeleeHaste;
    assert(namedCreatureChannelEffect(channel) == 0 && remoteTargetAuraEffects(channel, 0) == 0b011);
    channel.implicitTargetA[1] = ImplicitTarget.caster;
    assert(namedCreatureChannelEffect(channel) == noEffect);
}

package(dmangos.world) ImplicitTarget creatureAreaShape(const ref SpellInfo spell, size_t i)
{
    import std.algorithm.comparison : among;

    if (i >= spell.effect.length || spell.casting.chainTarget[i] > 1)
        return ImplicitTarget.none;
    const a = spell.implicitTargetA[i], b = spell.casting.implicitTargetB[i];
    with (ImplicitTarget)
    {
        const shape = b.among(enemiesAroundSource, enemiesAroundDest) ? b
            : a.among(enemiesAroundSource, enemiesAroundDest, enemiesInCone) ? a
            : a == enumUnitsEnemyInCone54 ? enemiesInCone : none; // its cone as the other's
        if (shape == none)
            return none;
        if (isDirectMagicDamageEffect(spell, i))
            return shape;
        if (spell.effect[i] == SpellEffect.applyAura)
        {
            const effects = remoteTargetAuraEffects(spell, i);
            if (effects && !(effects & ((1 << i) - 1)))
                return shape;
        }
        return none;
    }
}

/// Creature spell range includes both units' combat reaches at its outer edge.
bool creatureTargetInRange(const(SpellInfo)* spell, const imported!"dmangos.world.combat".Fighter caster,
    const imported!"dmangos.world.combat".Fighter target, const ClientData client)
{
    import dmangos.world.spells.casting : range, SpellCastResult;

    import dmangos.world.spells.casting : rangeFlags;

    const r = range(*spell, client);
    const a = caster.position, b = target.position;
    const distance = (a.distanceSq(b)) ^^ 0.5f;
    return spellRangeResult(*spell, r[0], r[1], distance, caster.combatReach, target.combatReach,
        rangeFlags(*spell, client)) == SpellCastResult.ok;
}

/**
 * Whether a caster `distance` yards from its target is in reach of `spell` (between `minRange` and `maxRange`, the
 * spell's range after the caster's modifiers), any caster's, as the client reckons it (the 3.3.5a client's
 * `Spell_C_GetMinMaxRange`, baaronz/decomp; CMaNGOS-classic's `GetMinMaxRange` alike), by its `SpellRange.dbc` row's
 * `rangeFlags`:
 * $(UL
 *   $(LI a melee row (flag 1) reaches as far as a melee swing: the two combat reaches and 4/3, 5 yards at least, its
 *        own distances not counted;)
 *   $(LI a ranged row (flag 2: 2.4.3's ranged weapons and hunter shots) has that melee reach and its own minimum as
 *        its minimum, and its maximum and the two reaches as its maximum;)
 *   $(LI any other row is measured between the units' edges: the two reaches added to its maximum, and to its minimum
 *        if it has one (1.12's hunter shots: 8 yards, 11 between two players: docs/FORMULAS.md, "Spell range").))
 * Both units moving and neither walking (`bothMoving`), a melee row's or a player target's maximum is 8/3 yards
 * longer. `outOfRange`, `tooClose`, or `ok`.
 */
imported!"dmangos.world.spells.casting".SpellCastResult spellRangeResult(const ref SpellInfo spell, float minRange,
    float maxRange, float distance, float ownReach, float targetReach, uint rangeFlags = 0, bool bothMoving = false,
    bool targetIsPlayer = false) pure nothrow @nogc @safe
{
    import dmangos.world.spells.casting : SpellCastResult;

    enum uint rangeMelee = 1, rangeRanged = 2;
    const meleeReach = ownReach + targetReach + 4.0f / 3 > 5 ? ownReach + targetReach + 4.0f / 3 : 5;
    float least, most;
    if (rangeFlags & rangeMelee)
    {
        least = 0;
        most = meleeReach;
    }
    else if (rangeFlags & rangeRanged)
    {
        least = meleeReach + minRange;
        most = maxRange + ownReach + targetReach;
    }
    else
    {
        least = minRange > 0 ? minRange + ownReach + targetReach : 0;
        most = maxRange + ownReach + targetReach;
    }
    if (bothMoving && ((rangeFlags & rangeMelee) || targetIsPlayer))
        most += 8.0f / 3;
    if (distance > most)
        return SpellCastResult.outOfRange;
    if (least > 0 && distance < least)
        return SpellCastResult.tooClose;
    return SpellCastResult.ok;
}

// A spell's range is measured between the units' edges, at both ends: a hunter's shot (8 to 35 yards) between two
// players (1.5 yards' reach each) reaches from 11 to 38 yards, so the dead zone past a 5-yard swing is 5 to 11.
unittest
{
    import dmangos.world.spells.casting : SpellCastResult;

    SpellInfo shot;
    assert(spellRangeResult(shot, 8, 35, 10.9f, 1.5f, 1.5f) == SpellCastResult.tooClose);
    assert(spellRangeResult(shot, 8, 35, 11.1f, 1.5f, 1.5f) == SpellCastResult.ok);
    assert(spellRangeResult(shot, 8, 35, 37.9f, 1.5f, 1.5f) == SpellCastResult.ok);
    assert(spellRangeResult(shot, 8, 35, 38.1f, 1.5f, 1.5f) == SpellCastResult.outOfRange);
    // 2.4.3's ranged row (flag 2, its minimum 0): the melee reach is its minimum (5 yards between two players).
    assert(spellRangeResult(shot, 0, 35, 4.9f, 1.5f, 1.5f, 2) == SpellCastResult.tooClose);
    assert(spellRangeResult(shot, 0, 35, 5.1f, 1.5f, 1.5f, 2) == SpellCastResult.ok);
    // A melee row (flag 1): a swing's reach, whatever its own distances say (Taunt's 5: not 8 yards).
    assert(spellRangeResult(shot, 0, 5, 5.1f, 1.5f, 1.5f, 1) == SpellCastResult.outOfRange);
    assert(spellRangeResult(shot, 0, 5, 5.1f, 1.5f, 1.5f, 1, true) == SpellCastResult.ok, "both running: 8/3 more");
}

/// Resolve a remote hit using the recipient's current combat stats and auras.
/// Whether `spell` deals its damage in an area (an effect of damage at targets picked around a point or in a cone).
private bool areaDamage(const(SpellInfo)* spell)
{
    import dmangos.world.spells.targeting : SpellTargeting;

    foreach (i; 0 .. 3)
        if ((spell.effect[i] == SpellEffect.schoolDamage || spell.effect[i] == SpellEffect.weaponDamage)
                && (SpellTargeting.isAreaTargetKind(spell.implicitTargetA[i])
                    || SpellTargeting.isAreaTargetKind(spell.casting.implicitTargetB[i])))
            return true;
    return false;
}

/**
 * 3.3.5a's area damage cap: an area spell's damage at each of more than 10 targets, `hit`, is 10 / `hit` of it (patch
 * 3.3.0: "the game now caps the total damage done at a value equal to the damage the spell would do if it hit 10
 * targets"); 1 before, and for a spell of one target.
 */
float areaCapFactor(const(SpellInfo)* spell, uint hit)
{
    enum uint cap = 10;
    return isWotlk && hit > cap && areaDamage(spell) ? float(cap) / hit : 1;
}

static if (isWotlk) unittest
{
    SpellInfo blast;
    blast.effect[0] = SpellEffect.schoolDamage;
    blast.implicitTargetA[0] = cast(ImplicitTarget) 22; // TARGET_SRC_CASTER, with 15: enemies around the caster
    blast.casting.implicitTargetB[0] = cast(ImplicitTarget) 15;
    assert(areaCapFactor(&blast, 10) == 1);
    assert(areaCapFactor(&blast, 20) == 0.5f, "the patch notes' 20 targets: half each");
    SpellInfo bolt;
    bolt.effect[0] = SpellEffect.schoolDamage;
    bolt.implicitTargetA[0] = cast(ImplicitTarget) 6; // TARGET_UNIT_TARGET_ENEMY
    assert(areaCapFactor(&bolt, 20) == 1);
}

/**
 * 3.3.5a's `SPELL_AURA_MOD_AOE_DAMAGE_AVOIDANCE` (229) on `victim`: the factor on area damage of `school` (Feint:
 * "reduces the damage you take from area of effect attacks by $s2%"); and from a creature (`fromCreature`: not a
 * player's nor its pet's), `SPELL_AURA_MOD_CREATURE_AOE_DAMAGE_AVOIDANCE` (310: the pets' Avoidance, "Reduces the
 * damage your pet takes from creature area of effect attacks by an additional $s1%").
 */
private float areaTakenFactor(UnitRef victim, uint school, bool fromCreature)
{
    auto set = victim.auraSet;
    if (set is null)
        return 1;
    bool ofSchool(int mask) { return (mask & (1 << school)) != 0; }
    return set.multiplier(AuraType.modAoeDamageAvoidance, &ofSchool)
        * (fromCreature ? set.multiplier(AuraType.modCreatureAoeDamageAvoidance, &ofSchool) : 1);
}

/// `areaTakenFactor` for `spell` of `caster`'s at `victim`, if it is an area spell (1 if not).
private float areaFactor(ref Caster caster, const(SpellInfo)* spell, UnitRef victim, uint school)
{
    const ownCreature = caster.kind == UnitKind.creature && !caster.creature.petOwner; // (no pet, totem, guardian)
    return areaDamage(spell) ? areaTakenFactor(victim, school, ownCreature) * snakeTrapFactor(victim) : 1;
}

void rollRemoteAreaDamage(ref AreaDamage hit, const(SpellInfo)* spell, UnitRef victim)
{
    import std.algorithm.comparison : max;
    import std.random : uniform, uniform01;
    import dmangos.world.character : Character;
    import dmangos.world.combat : armorAgainst, armorReducedDamage, Fighter, partiallyResisted;
    import dmangos.world.spells.casting : isBinarySpell, rollSpellHit, SpellMissInfo;

    const school = spell.casting.school;
    auto target = victim.fighter;
    const immune = target.immune;
    if (!hit.groundTick && !spell.ignoresImmunities
        && (immune.toSpell(school, spell.casting.dispel, spell.casting.mechanic)
            || immune.toEffect(SpellEffect.schoolDamage, spell.casting.effectMechanic[hit.effect],
                spell.casting.applyAuraName[hit.effect])))
    {
        hit.miss = SpellMissInfo.immune;
        return;
    }
    const resistance = max(0, victim.resistance(school) + hit.resistanceModifier);
    auto rng = &victim.map.random();
    if (!hit.groundTick && !hit.alwaysHits)
    {
        const isPlayer = isPlayerGuid(hit.caster);
        const caster = Fighter(guid: hit.caster, player: isPlayer, playerControlled: isPlayer, level: hit.casterLevel);
        hit.miss = rollSpellHit(caster, target, *spell, resistance, hit.hitBonus, *rng);
        if (hit.miss)
            return;
    }
    if (!hit.groundTick)
        victim.hostileSpellLanded();
    target = victim.fighter;
    uint damage = cast(uint) max(0, (hit.amount + target.damageTakenFlat[school]) * target.damageTaken[school]
        * (isWotlk ? areaTakenFactor(victim, school, hit.creatureCast || hit.creatureArea) : 1));
    const frozenBonus = ClassRules.frozenForSpellCrit(victim) ? hit.frozenCritBonus : 0;
    hit.critical = !hit.groundTick && !(spell.attributesEx2 & spellAttrEx2CantCrit)
        && uniform01(*rng) * 100 < hit.critChance + frozenBonus + spellCritTaken(*victim.auraSet, school);
    if (hit.critical)
        damage += cast(uint) max(0, damage / 2 * hit.critBonusFactor + hit.critBonusFlat);
    if (hit.groundTick && school == 0)
    {
        const source = Fighter(armorIgnored: cast(uint) max(0, hit.resistanceModifier));
        damage = cast(uint) armorReducedDamage(hit.casterLevel, armorAgainst(source, target), damage);
    }
    else if (school > 1 && !isBinarySpell(*spell))
    {
        const reduced = partiallyResisted(damage, resistance, hit.casterLevel, target, binary: false,
            uniform!"[]"(1u, 10000u, *rng));
        damage = reduced.damage;
        hit.resisted = reduced.resisted;
    }
    hit.absorbed = victim.absorb(school, damage);
    hit.damage = damage;
}

/// How a heal comes.
struct SpellHeal
{
    bool plain; /// no healing power, no crit, no class rules, procs nor threat: a leech's (CMaNGOS's `DealHeal`)
    SpellBounce bounce;
}

/// A direct heal that selects successive friendly targets, as Chain Heal does.
bool isChainHealEffect(const ref SpellInfo spell, size_t i)
{
    import std.algorithm.searching : count;

    return i < spell.effect.length && spell.effect[i] == SpellEffect.heal
        && spell.effect[].count(SpellEffect.none) == spell.effect.length - 1
        && spell.implicitTargetA[i] == ImplicitTarget.unitFriendChainHeal
        && spell.casting.implicitTargetB[i] == ImplicitTarget.none && spell.casting.chainTarget[i] > 1
        && spell.casting.speed == 0 && !spell.isChannelled;
}

/// A direct party heal is centered on the caster and selects their own party or raid subgroup.
bool isPartyHealEffect(const ref SpellInfo spell, size_t i)
{
    import std.algorithm.comparison : among;
    import dmangos.world.spells.ids : ImplicitTarget, SpellEffect;

    if (i >= spell.effect.length || spell.effect[i] != SpellEffect.heal || spell.isChannelled
        || spell.casting.speed > 0 || spell.casting.chainTarget[i] > 1)
        return false;
    with (ImplicitTarget)
    {
        const a = spell.implicitTargetA[i], b = spell.casting.implicitTargetB[i];
        return b.among(partyAroundSource, partyInRange, party)
            || (b == none && a.among(partyAroundSource, partyInRange, party));
    }
}

bool withinPartyHealRadius(const ref PartyHeal heal, Position target)
{
    return heal.radius > 0
        && ((target.x - heal.x) ^^ 2 + (target.y - heal.y) ^^ 2 + (target.z - heal.z) ^^ 2 <= heal.radius ^^ 2);
}

/// Roll the caster's part of a heal, before the recipient's own modifiers and health cap.
/// 3.3.5a's `SPELL_AURA_IGNORE_ABSORB` (195): whether an aura of `caster`'s takes `spell` past every absorb (Chaos
/// Bolt: "pierces through all absorption effects", its passive 58284).
private bool unabsorbable(ref Caster caster, const(SpellInfo)* spell)
{
    import dmangos.world.spells.auras : AuraType;
    import dmangos.world.spells.checks : maskAuraOver;

    if (auto all = caster.auras)
        foreach (aura; all.list)
            foreach (k; 0 .. 3)
                if (maskAuraOver(aura, k, AuraType.ignoreAbsorb, spell))
                    return true;
    return false;
}

uint rollHealing(ref Caster caster, const(SpellInfo)* spell, int value, out bool critical,
    SpellBounce bounce = SpellBounce.init)
{
    import std.random : uniform01;
    import dmangos.world.spells.auras : AuraType;

    value += healingBonus(caster, spell);
    value = cast(int)(value * caster.auras.multiplier(AuraType.modHealingDonePercent));
    critical = !(spell.attributesEx2 & spellAttrEx2CantCrit) && uniform01(caster.map.random) * 100 < caster.spellCritChance(spell);
    // 3.3.5a's `SPELL_AURA_MOD_CRITICAL_HEALING_AMOUNT` (50; 1.12's block skill): "increases the critical effect of
    // your healing spells by $s2%" (Touched by the Light) on the crit's whole
    enum criticalHealingAmount = cast(AuraType) 50;
    const amount = !critical ? value : isWotlk ? value * 1.5f * caster.auras.multiplier(criticalHealingAmount) : value * 3 / 2;
    return bounce.scale(cast(uint) amount);
}

/// Apply the recipient's healing modifiers and health cap. Returns the amount for the heal log.
uint applyHealAmount(const(SpellInfo)* spell, UnitRef target, uint amount, out uint restored, uint* absorbed = null)
{
    import std.algorithm.comparison : min;
    import dmangos.world.objects.updatefields : UNIT_FIELD_HEALTH, UNIT_FIELD_MAXHEALTH;

    uint taken = target.auraSet.healingTaken(amount, spell.casting.school);
    const spent = target.absorbHealing(spell.casting.school, taken);
    if (absorbed !is null)
        *absorbed = spent;
    auto fields = target.fields;
    const health = fields.health, maxHealth = fields.maxHealth;
    if (health < maxHealth)
    {
        restored = min(taken, maxHealth - health);
        fields.setHealth(health + restored);
    }
    return taken;
}

/**
 * `value` of health back to `target` from `caster`'s `spell`: the caster's class rules (a player's: Swiftmend,
 * Blessing of Light), its healing power and `MOD_HEALING_DONE_PERCENT`, a crit half again, what heals the target
 * less (`healingTaken`: Mortal Strike), never past its maximum; the heal log, the procs, and its threat on those the
 * target fights. A dead target is not healed. Returns the health it got.
 */
uint spellHeal(ref Caster caster, const(SpellInfo)* spell, UnitRef target, int value, SpellHeal how = SpellHeal.init)
{
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.protocol.spell : healLog;
    import dmangos.world.spells.modifiers : SpellModOp;
    import dmangos.world.objects.updatefields : UNIT_FIELD_HEALTH, UNIT_FIELD_MAXHEALTH;

    if (value <= 0 || !target || !caster)
        return 0;
    auto fields = target.fields;
    auto auras = target.auraSet;
    if (fields is null || auras is null || fields.health == 0)
        return 0;
    const self = target.combatGuid == caster.guid;
    auto p = caster.character;
    bool crit;
    uint rolled = cast(uint) value;
    if (!how.plain)
    {
        if (p !is null && target.kind == UnitKind.player && !self)
            p.pvp.pvpAssisted(target.session);
        if (p !is null)
            value = p.classRules.classHeal(spell, target, value); // Swiftmend, Blessing of Light, Healing Way
        static if (isWotlk) // (Grace: dmangos.world.spells.wotlkclassrules)
            value = healingFromCaster(target, caster.guid, value);
        rolled = rollHealing(caster, spell, value, crit, how.bounce);
        if (p !is null && p.env.settings.forever) // (a Forever realm's Riptide: the whole heal, its bonus too)
        {
            import dmangos.world.spells.forevershaman : riptideFactor;

            rolled = cast(uint)(rolled * riptideFactor(p.env.clientData, auras.list, caster.guid, *spell,
                direct: how.bounce.index == 0));
        }
    }
    uint healed, absorbed;
    const amount = applyHealAmount(spell, target, rolled, healed, &absorbed);
    static if (isWotlk)
    {
        import dmangos.world.combat.unit : reportAuraCombatOutput;

        reportAuraCombatOutput(caster.unit, target, healed, healing: true);
    }
    if (healed && target.creature !is null && target.creature.ai !is null)
        target.creature.ai.healedBy(spell.id, healed);
    caster.sendAround(healLog(target: target.combatGuid, caster: caster.guid, spell.id, amount,
        crit, absorbed));
    flushUnit(caster, target);
    if (how.plain)
        return healed;
    import dmangos.world.spells.procs : ProcEx, ProcHit, spellProcFlags;

    const hit = ProcHit(spell, crit ? ProcEx.criticalHit : ProcEx.normalHit, amount, 0, amount != 0);
    final switch (caster.kind)
    {
    case UnitKind.none:
        break;
    case UnitKind.player:
        p.auras.procAuras(spellProcFlags(*spell, Yes.positive, No.victim), target, hit);
        if (!self) // (a Forever realm's Holy Binding: Flash Heal on another heals its priest, with no threat)
        {
            import dmangos.world.spells.foreverpriest : holyBindingShare;

            if (const share = holyBindingShare(caster.lore.clientData, p.state.auras.list, *spell, amount))
                spellHeal(caster, spell, caster.unit, share, SpellHeal(plain: true));
        }
        static if (isWotlk) // (Beacon of Light, Tidal Force: dmangos.world.spells.wotlkclassrules)
            p.classRules.healDone(spell, target, amount, crit);
        break;
    case UnitKind.creature:
        caster.ai.procAuras(spellProcFlags(*spell, Yes.positive, No.victim), target, hit); // a pet's
        break;
    }
    // Its threat, less by the healer's talents (Healing Grace, Subtlety, Improved Tranquility), on those fighting the
    // player it healed.
    if (target.kind == UnitKind.player)
    {
        const threat = caster.spellMod(SpellModOp.threat, spell, cast(int) healed);
        assistThreat(caster.map, target.session.melee.threateners, caster.unit,
            threat > 0 ? threat : 0, *spell);
        if (!self && healed) // (Spiritual Attunement)
            target.session.classRules.healedByOther(healed);
    }
    return healed;
}

/// A player's heal-over-time tick counts as healing output and assists the recipient against its attackers.
package(dmangos.world) void periodicHealThreat(UnitRef healer, UnitRef recipient, const(SpellInfo)* spell, int effective)
{
    import dmangos.world.spells.modifiers : SpellModOp;

    static if (isWotlk)
    {
        import dmangos.world.combat.unit : reportAuraCombatOutput;

        if (effective > 0)
            reportAuraCombatOutput(healer, recipient, cast(uint)effective, healing: true);
    }
    const threat = healer.kind == UnitKind.player
        ? healer.session.spells.spellMod(SpellModOp.threat, spell, effective) : effective;
    assistThreat(recipient.map, recipient.session.melee.threateners, healer, threat > 0 ? threat : 0, *spell);
}

/// What changed in `unit`'s fields, to those who see it (the caster's own wait for the end of its cast).
private void flushUnit(ref Caster caster, UnitRef unit)
{
    if (unit.combatGuid == caster.guid)
        return;
    final switch (unit.kind)
    {
    case UnitKind.none:
        return;
    case UnitKind.player:
        return unit.session.flushPlayerChanges();
    case UnitKind.creature:
        return unit.map.flushCreature(unit.creature);
    }
}

/// A unit's power of `power` now, and whether that is its power at all (a warrior has no mana; happiness is a pet's).
bool unitPower(UnitRef who, Power power, out uint now)
{
    import dmangos.world.core.defines : Power;
    import dmangos.world.objects.updatefields : UNIT_FIELD_BYTES_0, UNIT_FIELD_POWER1;

    auto fields = who.fields;
    if (fields is null)
        return false;
    now = fields.power(power);
    return power == Power.happiness || fields.getByte!UNIT_FIELD_BYTES_0(3) == power;
}

/// Gives (`amount` > 0) or takes a unit's `power`, within none and its maximum.
void changeUnitPower(ref Caster caster, UnitRef who, Power power, int amount)
{
    import dmangos.world.objects.updatefields : UNIT_FIELD_MAXPOWER1, UNIT_FIELD_POWER1;

    final switch (who.kind)
    {
    case UnitKind.none:
        return;
    case UnitKind.player:
        who.session.state.modifyPower(power, amount);
        break;
    case UnitKind.creature:
        ref v = who.creature.values;
        const now = cast(long) v.power(power) + amount, top = v.maxPower(power);
        v.setPower(power, cast(uint)(now < 0 ? 0 : now > top ? top : now));
        break;
    }
    flushUnit(caster, who);
}

/// `SPELL_EFFECT_ENERGIZE`: `value` of the effect's power (`EffectMiscValue`) to `target`, logged.
void energize(ref Caster caster, const(SpellInfo)* spell, size_t i, UnitRef target, int value)
{
    import dmangos.world.core.defines : Power;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.protocol.spell : energizeLog;

    if (value <= 0 || !target || !target.alive || spell.miscValue[i] < 0 || spell.miscValue[i] > Power.happiness)
        return;
    const power = cast(Power) spell.miscValue[i];
    changeUnitPower(caster, target, power, value);
    caster.sendAround(energizeLog(target.combatGuid, caster.guid, spell.id, power, value));
    enum uint lifeTapMana = 31_818;
    if (auto p = caster.character) // (Mana Feed's share of Life Tap's; a Forever realm's Demonic Energies')
        if (spell.id == lifeTapMana && power == Power.mana)
        {
            p.classRules.manaFeed(value);
            import dmangos.world.spells.foreverwarlock : demonicEnergiesShare;

            auto pet = p.pets.ownPet;
            const share = pet is null || !pet.alive || !p.env.settings.forever ? 0
                : demonicEnergiesShare(caster.lore.clientData, p.state.auras.list, 1, value);
            if (share > 0)
                energizeBy(caster, spell, caster.map.unitOf(pet), power, share);
        }
}

/// `value` of `power` given `target` by `caster`'s `spell`, shown as an energize (a rule's, with no spell of its own).
void energizeBy(ref Caster caster, const(SpellInfo)* spell, UnitRef target,
    Power power, int value)
{
    import dmangos.protocol.spell : energizeLog;

    if (value <= 0 || !target || !target.alive)
        return;
    changeUnitPower(caster, target, power, value);
    caster.sendAround(energizeLog(target.combatGuid, caster.guid, spell.id, power, value));
}

/// The effect's multiplier (`EffectMultipleValue`) as the caster's talents make it (`SPELLMOD_MULTIPLE_VALUE`).
float effectMultiplier(ref Caster caster, const(SpellInfo)* spell, size_t i)
{
    import dmangos.world.spells.modifiers : SpellModOp;

    return caster.spellMod(SpellModOp.multipleValue, spell, spell.casting.multipleValue[i]);
}

/**
 * Whether `caster`'s spell may hurt `victim`, once it has reached it: a player's a creature or an enemy (a duel's
 * opponent, world PvP); a creature's whatever its targets are (Harvest Swarm's leech of a scripted creature).
 */
bool mayHurt(ref Caster caster, UnitRef victim)
{
    if (!victim)
        return false;
    final switch (caster.kind)
    {
    case UnitKind.none: return false;
    case UnitKind.player: return victim.kind == UnitKind.creature || caster.hostileTo(victim);
    case UnitKind.creature: return true;
    }
}

/// The combat log's line of effect `i` of `spell` on its target (`targetData`: `executeTarget`).
void logExecute(ref Caster caster, const(SpellInfo)* spell, size_t i, const(ubyte)[] targetData)
{
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.protocol.spell : executeLog;

    caster.sendAround(executeLog(caster.guid, spell.id, cast(uint) spell.effect[i],
        targetData));
}

/**
 * `SPELL_EFFECT_POWER_BURN` (Mana Burn): up to `value` of the target's power of the effect's kind is burned
 * away, and the target takes the burned amount times the effect's multiplier as the spell's damage (with no
 * spell power: CMaNGOS's `EffectPowerBurn`). A target of another power is not touched.
 */
void powerBurn(ref Caster caster, const(SpellInfo)* spell, size_t i, UnitRef victim, int value)
{
    import dmangos.world.core.defines : Power;

    const kind = spell.miscValue[i];
    uint now;
    if (kind < 0 || kind > Power.happiness || value <= 0 || !victim || !victim.alive
            || !unitPower(victim, cast(Power) kind, now))
        return;
    const multiplier = effectMultiplier(caster, spell, i);
    if (caster.guid == victim.combatGuid && caster.lore.scripts.rule(spell.id).burnsOwnPowerPerDamage && multiplier > 0)
    {
        import std.algorithm.comparison : min;
        const lost = min(now, cast(uint)(value * multiplier));
        changeUnitPower(caster, victim, cast(Power) kind, -cast(int)lost);
        spellDamage(caster, spell, victim, cast(uint)(lost / multiplier), spell.casting.school, SpellDamage(false));
        return;
    }
    // (2.x's resilience: a burn of mana less)
    const reduced = kind == Power.mana ? resilienceReduced(cast(uint) value,
        victim.fighter, spell.casting.dmgClass) : cast(uint) value;
    const burned = now < reduced ? now : reduced;
    changeUnitPower(caster, victim, cast(Power) kind, -cast(int) burned);
    const damage = cast(uint)(burned * multiplier);
    if (victim.combatGuid != caster.guid && mayHurt(caster, victim))
        spellDamage(caster, spell, victim, damage, spell.casting.school, SpellDamage(false));
}

/**
 * `SPELL_EFFECT_POWER_DRAIN` (Dark Pact, Drain Mana's kind at once): up to `value` of the target's power of the
 * effect's kind goes to the caster, times the effect's multiplier if that is the caster's power too
 * (`SMSG_SPELLENERGIZELOG`), and the combat log says how much was drained (CMaNGOS's `EffectPowerDrain`).
 */
void powerDrain(ref Caster caster, const(SpellInfo)* spell, size_t i, UnitRef victim, int value)
{
    import dmangos.world.core.defines : Power;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.spells.casting : executeTarget;
    import dmangos.protocol.spell : energizeLog;

    const kind = spell.miscValue[i];
    uint now;
    if (kind < 0 || kind > Power.happiness || value < 0 || !victim || !victim.alive
            || !unitPower(victim, cast(Power) kind, now))
        return;
    const power = cast(Power) kind;
    const reduced = power == Power.mana ? resilienceReduced(cast(uint) value,
        victim.fighter, spell.casting.dmgClass) : cast(uint) value; // (2.x's resilience)
    const drained = now < reduced ? now : reduced;
    changeUnitPower(caster, victim, power, -cast(int) drained);
    const gainFactor = caster.powerType == power && victim.combatGuid != caster.guid ? effectMultiplier(caster, spell, i)
        : 1.0f;
    logExecute(caster, spell, i, executeTarget(victim.combatGuid, drained, cast(uint) power, gainFactor));
    if (const gain = cast(int)(drained * gainFactor))
    {
        auto self = caster.unit;
        changeUnitPower(caster, self, power, gain);
        caster.sendAround(energizeLog(caster.guid, caster.guid, spell.id, power, gain));
        caster.flush();
    }
}

/**
 * `SPELL_EFFECT_HEALTH_LEECH` (Death Coil): the spell's damage to the target (at most what health it has), and the
 * caster healed by it times the effect's multiplier (CMaNGOS's `EffectHealthLeech`).
 */
void healthLeech(ref Caster caster, const(SpellInfo)* spell, size_t i, UnitRef victim, int value)
{
    if (value < 0 || !victim || !victim.alive || victim.combatGuid == caster.guid)
        return;
    const health = victim.health;
    uint dealt = mayHurt(caster, victim) ? spellDamage(caster, spell, victim, cast(uint) value, spell.casting.school) : 0;
    if (dealt > health)
        dealt = health;
    if (caster.alive)
        spellHeal(caster, spell, caster.unit, cast(int)(dealt * effectMultiplier(caster, spell, i)), SpellHeal(true));
}

/**
 * `SPELL_EFFECT_HEAL_MAX_HEALTH` (Lay on Hands): the target healed by the caster's maximum health, its heal logged,
 * its procs (Improved Lay on Hands' armor on its target) (CMaNGOS's `EffectHealMaxHealth`).
 */
void healMaxHealth(ref Caster caster, const(SpellInfo)* spell, UnitRef target)
{
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.spells.procs : ProcEx, ProcHit, spellProcFlags;
    import dmangos.protocol.spell : healLog;
    import dmangos.world.objects.updatefields : UNIT_FIELD_HEALTH, UNIT_FIELD_MAXHEALTH;

    auto v = target.fields;
    if (v is null || v.health == 0)
        return;
    const amount = caster.fields.maxHealth;
    const health = v.health, maxHealth = v.maxHealth;
    v.setHealth(health + amount > maxHealth ? maxHealth : health + amount);
    static if (isWotlk)
    {
        import dmangos.world.combat.unit : reportAuraCombatOutput;

        if (v.health > health)
            reportAuraCombatOutput(caster.unit, target, v.health - health, healing: true);
    }
    auto p = caster.character;
    if (p !is null && target.kind == UnitKind.player && target.combatGuid != caster.guid)
        p.pvp.pvpAssisted(target.session);
    caster.sendAround(healLog(target.combatGuid, caster.guid, spell.id, amount, crit: false));
    if (target.kind == UnitKind.player)
        target.session.flushPlayerChanges();
    else
        flushUnit(caster, target);
    const hit = ProcHit(spell, ProcEx.normalHit, amount, 0, true);
    if (p !is null)
        p.auras.procAuras(spellProcFlags(*spell, Yes.positive, No.victim), target, hit);
    else
        caster.ai.procAuras(spellProcFlags(*spell, Yes.positive, No.victim), target, hit);
}

/// A next-swing spell with one weapon effect, aimed at one enemy or a chain of enemies.
package(dmangos.world) int nextWeaponSwingEffect(const ref SpellInfo spell)
{
    import std.algorithm.comparison : among;

    if (!isNextMeleeSwingSpell(spell))
        return -1;
    int weapon = -1;
    foreach (i, effect; spell.effect)
    {
        if (effect == SpellEffect.none)
            continue;
        if (weapon >= 0 || !isWeaponDamage(effect)
            || spell.implicitTargetA[i] != ImplicitTarget.enemy
            || spell.casting.implicitTargetB[i] != ImplicitTarget.none)
            return -1;
        weapon = cast(int) i;
    }
    return weapon;
}

package(dmangos.world) SpellMissInfo weaponSpellMiss(const ref MeleeDamage hit)
{
    if (hit.targetState == VictimState.isImmune)
        return SpellMissInfo.immune;
    switch (hit.outcome)
    {
    case MeleeHitOutcome.miss: return SpellMissInfo.miss;
    case MeleeHitOutcome.dodge: return SpellMissInfo.dodge;
    case MeleeHitOutcome.parry: return SpellMissInfo.parry;
    case MeleeHitOutcome.evade: return SpellMissInfo.evade;
    default: return SpellMissInfo.none;
    }
}

/// A creature's rolled weapon damage, plus the effect's bonus or as a percentage of the roll.
package(dmangos.world) uint creatureWeaponSpellDamage(SpellEffect effect, uint damage, int value, uint level, uint armor)
{
    import dmangos.world.combat : armorReducedDamage;

    if (effect == SpellEffect.weaponPercentDamage)
        return cast(uint)(damage * (value > 0 ? value : 0) / 100.0f);
    return damage + (value > 0 ? cast(uint) armorReducedDamage(level, armor, value) : 0);
}
