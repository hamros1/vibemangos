/**
 * The aura stage of the spell pipeline (docs/SPELLS.md, step 3): a cast's aura on a unit, and each periodic tick of
 * it, done once for whoever cast it.
 *
 * `applyAura` works out an aura's amounts and duration from its caster (rolled, its talents or a pet's owner's, a
 * finisher's combo points, its spell power over time, `SPELLMOD_DOT`), and puts it on its target: a debuff on an
 * enemy (diminished in PvP, broken early by its resistance), a buff on a friend. What an aura then does is the
 * target's own (a player's stats and forms: `aurahandlers.d`; a creature's movement, flags and look: `creature.d`).
 * `periodicTick` is a tick of damage, a drain or a leech, done for its caster whatever it is.
 */
module dmangos.world.spells.auraapplication;

import dmangos.scripting.api : AuraApplied, EntityRef;
import dmangos.world.vehicles.vehicle : boardVehicle, rideByAura;
import std.algorithm.searching : canFind;
import std.typecons : Flag, No, Yes;

import dmangos.protocol.combat : dispelLog, periodicAuraLog;
import dmangos.world.spells.auras : Aura, AuraSet, AuraType, showsExtraDuration, tickKind;
import dmangos.protocol.spell : ExtraAuraDuration, clearExtraAuraInfo, extraAuraInfo;
import dmangos.world.creatures.petrules : petAuraValues;
import dmangos.world.spells.glyphs : devoured, glyphedValues;
import dmangos.world.spells.wotlklanded : polymorphLook;
import dmangos.world.spells.wotlktalents : borrowedTime, shadowAffinity;
import dmangos.world.spells.caster : Caster;
import dmangos.world.spells.ids;
import dmangos.world.spells.namedspells : EarthShield;
import dmangos.world.spells.relics : relicBonus;
import dmangos.world.spells : SpellData, SpellInfo;
import dmangos.world.combat.unit : UnitKind, UnitRef;
import dmangos.world.spells.wotlkclassrules : flameShockDispelled, shieldGone;
import dmangos.clientversion : byVersion, isTbc, isWotlk;
import dmangos.protocol.combat : dispelFailed, spellStealLog;
import dmangos.world.core.map : Map;
import dmangos.world.core.mapworld : MapWorld;
import dmangos.world.creatures.ai : assistThreat;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.instances.alteracassaults : collarSpells;

package(dmangos.world) enum tbcAuraTimers = byVersion!(0, 1, 0);

/// The caster sees the aura's initial duration or its refreshed duration if its slot stayed the same.
package(dmangos.world) void sendCasterAuraTimer(UnitRef caster, ulong target, const Aura aura,
    Flag!"refresh" refresh = No.refresh)
{
    if (caster.session !is null && showsExtraDuration(aura))
        caster.session.deliver(extraAuraInfo(target, ExtraAuraDuration(aura.slot, aura.spell.id, aura.maxDuration,
            aura.duration), refresh));
}

/// The caster's client can forget a duration when the aura is removed.
package(dmangos.world) void clearCasterAuraTimer(Map map, ulong target, const Aura aura)
{
    if (map is null || !showsExtraDuration(aura))
        return;
    if (auto caster = map.unit(aura.caster).session)
        caster.deliver(clearExtraAuraInfo(target, aura.spell.id));
}

/// Whether effect `j` of `spell` is an aura effect among `effects` (bits; 0: all).
bool isAuraEffect(const(SpellInfo)* spell, size_t j, ubyte effects = 0) pure nothrow @nogc @safe
{
    const effect = spell.effect[j];
    return (effect == SpellEffect.applyAura || effect == SpellEffect.applyAreaAuraParty
        || effect == SpellEffect.applyAreaAuraPet || effect == SpellEffect.applyAreaAuraRaid
        || effect == SpellEffect.applyAreaAuraOwner || (isWotlk && effect == SpellEffect.applyAreaAuraFriend))
        && (!effects || (effects & (1 << j)));
}

/**
 * The rank of the helpful aura spell `spell` that one of `level` gets: itself, or the highest below it whose level is at
 * most ten above its own; null if even the first is too high (every core's rule, 1.12's as well: "You cannot cast this on
 * a target of that level" is the client's).
 */
package(dmangos.world) const(SpellInfo)* rankForLevel(const SpellData spells, const(SpellInfo)* spell, uint level)
{
    enum uint above = 10;
    if (spell.isPassive || !spell.casting.spellFamilyName || spell.spellLevel <= level + above)
        return spell;
    if (!spells.rank(spell.id)) // (no ranks: whoever it is cast on)
        return spell;
    for (uint id = spells.prevInChain(spell.id); id; id = spells.prevInChain(id))
        if (const lower = spells.spell(id))
            if (lower.spellLevel <= level + above)
                return lower;
    return null;
}

/// A player's helpful aura `spell` on a player too low for its rank: the rank it gets is put on it instead (none if every
/// one is too high). True if that was so.
private bool lowerRankApplied(ref Caster caster, const(SpellInfo)* spell, UnitRef target, ubyte effects, bool detached)
{
    if (caster.kind != UnitKind.player || target.kind != UnitKind.player || target.combatGuid == caster.guid
            || caster.hostileTo(target))
        return false;
    const fit = rankForLevel(caster.character.env.worldData.spells, spell, target.fighter.level);
    if (fit is spell)
        return false;
    foreach (j; 0 .. 3)
        if (fit !is null && isAuraEffect(fit, j, effects)) // (a lower rank may have fewer effects)
        {
            applyAura(caster, fit, j, target, effects, detached);
            break;
        }
    return true;
}

/// An aura as its caster casts it: its effects' amounts, and how long it lasts.
struct AuraCast
{
    int[3] values;
    int ms;
}

/**
 * The amounts of `spell`'s aura effects among `effects` as `caster` casts them, and their duration: each rolled (or a
 * cast's own) with the caster's modifiers (`Caster.effectAmount`), its class rules' (Rip's and Rupture's attack
 * power), its spell power over time (each tick its coefficient's share), a shield's, and `SPELLMOD_DOT` on
 * damage over time.
 */
AuraCast auraCast(ref Caster caster, const(SpellInfo)* spell, ubyte effects, ulong target = 0)
{
    import dmangos.world.spells.casting : bonusCoefficient, duration;
    import dmangos.world.spells.mixology : mixed;
    import dmangos.world.spells.modifiers : SpellModOp;

    AuraCast a;
    foreach (j; 0 .. 3)
        if (isAuraEffect(spell, j, effects))
            a.values[j] = caster.effectAmount(spell, j);
    if (auto p = caster.character)
    {
        p.classRules.auraValues(spell, a.values); // Rip's and Rupture's attack power, Anti-Magic Shell's cap
        static if (!isTbc) // a Forever realm's Death Mark: its cap and its share by the combo points (`foreverrules`)
            if (p.env.settings.forever)
            {
                import dmangos.world.spells.foreverrules : deathMarkValues;

                deathMarkValues(p.env.clientData, spell.id, p.spells.combo.spending, p.state.stats.attackPower,
                    p.state.chances.critShown, p.state.auras.list, a.values);
            }
    }
    a.ms = caster.modDuration(spell, duration(*spell, caster.lore.clientData, caster.level));
    if (auto p = caster.character)
        mixed(p, spell, a.values, a.ms); // (3.3.5a's Mixology)
    foreach (j; 0 .. 3)
        if (isAuraEffect(spell, j, effects) && spell.casting.amplitude[j] > 0 && a.ms > 0)
        {
            const type = cast(AuraType) spell.casting.applyAuraName[j];
            int done;
            if ((type == AuraType.periodicDamage || type == AuraType.periodicLeech) && spell.casting.school != 0)
                done = caster.spellPower(1 << spell.casting.school) + relicBonus(caster, spell, heal: false, periodic: true);
            else if (type == AuraType.periodicHeal)
                done = caster.healingPower() + relicBonus(caster, spell, heal: true, periodic: true);
            if (done > 0)
                a.values[j] += cast(int)(done * caster.coefficient(spell, j));
        }
    static if (isWotlk)
    {
        glyphedValues(caster, spell, target, a.values);
        petAuraValues(caster.creature, spell, a.values);
    }
    static if (isTbc) // Earth Shield: its heals by its shaman's healing power (3.3.5a's share: TrinityCore's of 379)
        with (EarthShield)
        if (isAuraEffect(spell, 0, effects) && (spell.id == rank1 || spell.id == rank2 || spell.id == rank3
                || isWotlk && (spell.id == rank4 || spell.id == rank5)))
            a.values[0] += cast(int)(caster.healingPower() * (isWotlk ? 0.4762f : caster.coefficient(spell, 0)));
    // A priest's or paladin's absorb uses healing power. A mage's or warlock's uses the spell's school.
    static if (isTbc)
        foreach (j; 0 .. 3)
            if (isAuraEffect(spell, j, effects) && (spell.casting.applyAuraName[j] == AuraType.schoolAbsorb
                    || spell.casting.applyAuraName[j] == AuraType.manaShield))
            {
                enum uint paladin = 10, priest = 6;
                const family = spell.casting.spellFamilyName;
                const done = family == priest || family == paladin ? caster.healingPower()
                    : spell.casting.school ? caster.spellPower(1 << spell.casting.school) : 0;
                if (done > 0)
                    a.values[j] += cast(int)(done * (caster.coefficient(spell, j) + borrowedTime(caster, spell)));
            }
    foreach (j; 0 .. 3)
        if (isAuraEffect(spell, j, effects) && (spell.casting.applyAuraName[j] == AuraType.periodicDamage
                || spell.casting.applyAuraName[j] == AuraType.periodicLeech))
            a.values[j] = caster.spellMod(SpellModOp.dot, spell, a.values[j]);
    return a;
}

/**
 * `SPELL_EFFECT_APPLY_AURA` and the area auras on their caster, at the spell's first aura effect at `target`, for
 * all of them: the aura on its target, with only the aura effects aimed at it (`effects`, bits; 0: all of them:
 * Mind Control's possession on the creature, its dummy on its caster). On an enemy it is a debuff, which may break
 * early (`SPELL_ATTR_HEARTBEAT_RESIST`), diminished on a player by its kind before it when a player or its pet cast
 * it; and it pulls the enemy into the fight.
 */
void applyAura(ref Caster caster, const(SpellInfo)* spell, size_t i, UnitRef target, ubyte effects, bool detached = false)
{
    import dmangos.world.spells.auras : makeAura;
    import dmangos.world.spells.huntermarks : hunterMark;
    import dmangos.world.spells.casting : heartbeatResistChance;
    import dmangos.world.spells.modifiers : SpellModOp;
    import dmangos.world.combat.unit : Blow, dealDamage;
    import dmangos.protocol.updatefields : UNIT_FIELD_RESISTANCES;

    foreach (j; 0 .. i)
        if (isAuraEffect(spell, j, effects))
            return;
    if (!target || !caster || (isWotlk && auraRefused(caster, target, spell)) // (Anti-Magic Shell, Sacred Cleansing)
            || lowerRankApplied(caster, spell, target, effects, detached))
        return;
    const self = target.combatGuid == caster.guid;
    const hostile = !self && caster.hostileTo(target);
    auto a = auraCast(caster, spell, effects, target.combatGuid);
    auto map = caster.map;
    auto p = caster.character;
    uint casterLife;
    if (p !is null && hunterMark(*spell, caster.guid) && !map.world.hunterMarks.readLife(p.state.lowGuid, casterLife))
        return;

    Aura made(int lasts)
    {
        auto aura = hastened(makeAura(spell, caster.guid, caster.level, lasts, hostile ? No.positive : Yes.positive, a.values), p, spell);
        aura.detachedChannel = detached;
        aura.casterLife = casterLife;
        if (aura.charges) // (`SPELLMOD_CHARGES`: Improved Shield Block)
            aura.charges = caster.spellMod(SpellModOp.charges, spell, aura.charges);
        if (effects)
            aura.effects &= effects;
        const school = spell.casting.school;
        if (p !is null && school < 7 && (aura.has(AuraType.periodicDamage) || aura.has(AuraType.periodicLeech)))
        {
            aura.periodicThreat = p.state.damageMods.threat[school] * caster.threatFactor(spell);
            aura.periodicResistanceMod = caster.resistanceModifier(school);
            aura.periodicCasterPvP = p.pvp.isPvP;
        }
        if (hostile)
            aura.setHeartbeatResist(heartbeatResistChance(caster.fighter, target.fighter, *spell,
                caster.targetResistance(target.resistance(spell.casting.school), spell.casting.school),
                caster.hitBonus(spell)), a.ms);
        return aura;
    }
    final switch (target.kind)
    {
    case UnitKind.none:
        return;
    case UnitKind.creature:
    {
        auto creature = target.creature;
        if (!creature.alive)
            return;
        auto aura = made(a.ms);
        transformLook(caster, aura, map);
        bool isNew;
        auto applied = creature.receiveAura(aura, isNew, stacksAtRange(caster, target, spell.id));
        if (applied is null)
            return;
        if (p !is null)
        {
            if (isNew && collarSpells[].canFind(spell.id))
                if (auto copy = p.battlefield.current())
                {
                    import dmangos.world.instances.alterac : AlteracRules;
                    if (auto rules = cast(AlteracRules) copy.rules)
                        rules.collar(copy, p, creature, spell.id);
                }
            if (isNew)
                p.classRules.creatureAuraApplied(creature, applied); // the sting or curse it replaces
            landedBy(p, applied, target, self, isNew ? No.refresh : Yes.refresh);
            map.flushObjectChanges(creature);
            foreach (j; 0 .. 3)
                if (isAuraEffect(spell, j, effects))
                    p.scriptHooks.auraApplied(spell, j, target.combatGuid, a.values[j]);
            takeOver(p, creature, spell, effects, a.values, applied);
            if (p.pets.charmed is creature)
                return;
        }
        else
            creatureAuraLanded(caster, creature, applied, a.values, isNew);
        if (hostile && creature.alive) // an enemy's aura is an attack (it fights back)
        {
            caster.enteredCombat(0);
            dealDamage(caster.unit, target, 0, Blow.spell());
        }
        return;
    }
    case UnitKind.player:
    {
        auto who = target.session;
        if (who.state is null || (hostile && !target.alive))
            return;
        // On an enemy (a duel's opponent; a creature's victim) it is a debuff; a player's or its pet's diminished by
        // those of its kind before it.
        int lasts = hostile ? mechanicDuration(who.state.auras, spell, i, a.ms) : a.ms;
        if (hostile && (caster.kind == UnitKind.player || caster.fighter.playerControlled))
        {
            lasts = who.auras.diminishedDuration(spell, lasts);
            if (lasts == 0 && a.ms > 0)
                return; // immune for now
        }
        auto given = made(lasts);
        if (!receivePlayerAura(caster, target, given, effects))
            return;
        if (given.positive && !hostile && !self && p !is null && spell.effect[i] == SpellEffect.applyAura
            && spell.implicitTargetA[i] == ImplicitTarget.friend)
            who.quests.outsideQuestAid(caster.guid);
        if (p !is null)
            landedBy(p, given, target, self, No.refresh);
        if (!hostile && !self) // a buff on one fighting: those it fights fight its caster too
            assistThreat(map, who.melee.threateners, caster.unit, 0, *spell);
        return;
    }
    }
}

/// A creature's spell script hears each newly applied effect. A ride aura can then seat its caster.
private void creatureAuraLanded(ref Caster caster, Creature target, Aura applied, const ref int[3] values, bool isNew)
{
    if (caster.guid != target.guid)
        caster.map.flushCreature(target);
    caster.map.wake(target.guid);
    if (isNew)
        foreach (j; 0 .. 3)
            if (applied.effects & (1 << j))
                caster.ai.spellScriptEvent(applied.spell, AuraApplied(EntityRef(caster.guid), EntityRef(target.guid),
                    cast(ubyte) j, values[j]));
    rideByAura(caster.creature, target, applied.spell, applied.effects, values, applied);
}

/// A friendly area addon with a named recipient keeps its native aura on its bearer and that creature in reach.
package(dmangos.world) bool installFriendAreaAddon(ref Caster source, const(SpellInfo)* spell)
{
    import dmangos.world.spells.auras : makeAura;
    import dmangos.world.spells.casting : duration;

    if (spell.effect[0] != SpellEffect.applyAreaAuraFriend || !source.lore.scripts.rule(spell.id).addonFriendAreaRecipient)
        return false;
    int[3] values = [source.effectAmount(spell, 0), 0, 0];
    auto aura = makeAura(spell, source.guid, source.level, duration(*spell, source.lore.clientData, source.level),
        Yes.positive, values);
    aura.effects = 1;
    giveFriendAreaAura(source, source.creature, aura);
    return true;
}

/// Gives the source aura in range, or removes a recipient's copy once its source is gone or out of reach.
package(dmangos.world) void updateFriendAreaAddons(ref Caster holder)
{
    import dmangos.world.combat.relations : isFriend;
    import dmangos.world.spells.auras : makeAura;
    import dmangos.world.spells.casting : radius;

    auto creature = holder.creature;
    auto map = holder.map;
    const client = holder.lore.clientData;
    Aura[] ended;
    foreach (aura; creature.auras.list)
    {
        const spell = aura.spell;
        if (spell.effect[0] != SpellEffect.applyAreaAuraFriend || !(aura.effects & 1))
            continue;
        const recipient = holder.lore.scripts.rule(spell.id).addonFriendAreaRecipient;
        if (!recipient)
            continue;
        const reach = radius(*spell, 0, client);
        if (aura.caster == holder.guid)
        {
            foreach (target; map.creaturesNear(holder.position, reach))
                if (target.spawn.entry == recipient && target.guid != holder.guid && target.alive
                    && target.position.distanceSq(holder.position) <= reach * reach
                    && target.auras.find(spell.id, holder.guid) is null && isFriend(holder.relating(), target.ai.relatingOf(), client))
                {
                    auto copy = makeAura(spell, holder.guid, holder.level, aura.duration, Yes.positive, aura.amount);
                    copy.effects = aura.effects;
                    giveFriendAreaAura(holder, target, copy);
                }
        }
        else
        {
            auto source = map.creatureAt(aura.caster);
            if (source is null || !source.alive || source.auras.find(spell.id, aura.caster) is null
                || creature.position.distanceSq(source.position) > reach * reach
                || !isFriend(source.ai.relatingOf(), holder.relating(), client))
                ended ~= aura;
        }
    }
    foreach (aura; ended)
        creature.loseAura(aura);
    if (ended.length)
        map.flushCreature(creature);
}

private void giveFriendAreaAura(ref Caster source, Creature target, Aura aura)
{
    bool isNew;
    if (auto applied = target.receiveAura(aura, isNew))
        creatureAuraLanded(source, target, applied, aura.amount, isNew);
}

/// Adds or refreshes a player's aura, reporting its duration or boarding its caster as the client build requires.
private bool receivePlayerAura(ref Caster caster, UnitRef target, Aura aura, ubyte effects)
{
    import dmangos.world.vehicles.playervehicle : seatByMountAura;

    auto player = target.session;
    static if (tbcAuraTimers)
        const previous = player.state.auras.find(aura.spell.id, aura.caster) !is null;
    if (!player.auras.add(aura, stacksAtRange(caster, target, aura.spell.id)))
        return false;
    static if (tbcAuraTimers)
        if (caster.character !is null)
            sendCasterAuraTimer(caster.unit, target.combatGuid, player.state.auras.find(aura.spell.id, aura.caster),
                previous ? Yes.refresh : No.refresh);
    if (aura.has(AuraType.controlVehicle))
        if (auto applied = player.state.auras.find(aura.spell.id, aura.caster))
            seatByMountAura(caster.character, player, applied);
    return !possessOnLanding(caster.character, player, aura.spell, effects);
}

/**
 * Player `p`'s `aura` landed on `target`: Improved Scorpid Sting's (`dmangos.world.spells.physicalclasses`), and its
 * spell's of one target at a time elsewhere ends (Polymorph).
 */
private void landedBy(P)(P p, Aura aura, UnitRef target, bool self, Flag!"refresh" refresh)
{
    static if (tbcAuraTimers)
        if (target.kind == UnitKind.creature)
            sendCasterAuraTimer(UnitRef.of(p), target.combatGuid, aura, refresh);
    import dmangos.world.spells.foreverhooks : foreverLanded;

    p.physicalClasses.scorpidStingLanded(aura, target);
    foreverLanded(p, aura); // (a Forever realm's Improved Stormstrike)
    if (!self)
        p.classRules.singleTargetLanded(aura.spell, target.combatGuid);
}

/**
 * A charm (Enslave Demon) or a possession (Mind Control, Eyes of the Beast) player `p` landed on `creature`: the
 * creature is the player's. Or (3.3.5a) aura 236: the player rides it, in the seat its amount less one names, or the
 * aura goes.
 */
private void takeOver(P)(P p, Creature creature, const(SpellInfo)* spell, ubyte effects, const int[3] values,
    Aura applied)
{
    foreach (j; 0 .. 3)
        if (isAuraEffect(spell, j, effects))
        {
            const kind = spell.casting.applyAuraName[j];
            if (kind == AuraType.modCharm || kind == AuraType.modPossess || kind == AuraType.modPossessPet)
                return p.pets.takeCharm(creature, spell, kind != AuraType.modCharm);
            if (kind == AuraType.controlVehicle)
            {
                if (!boardVehicle(p, creature, values[j] - 1, spell))
                {
                    creature.loseAura(applied);
                    creature.map.flushCreature(creature);
                }
                return;
            }
        }
}

/// Mind Control on a player: its caster's client takes it over (`Pets.takePlayerPossession`); true if it did.
private bool possessOnLanding(imported!"dmangos.world.character".Character p, imported!"dmangos.world.character".Character who,
    const(SpellInfo)* spell, ubyte effects)
{
    if (p is null || p is who)
        return false;
    foreach (j; 0 .. 3)
        if (isAuraEffect(spell, j, effects) && spell.casting.applyAuraName[j] == AuraType.modPossess)
        {
            p.pets.takePlayerPossession(who, spell);
            return true;
        }
    return false;
}

private uint stacksAtRange(ref Caster caster, UnitRef target, uint spell)
{
    import std.math : sqrt;
    if (caster.lore is null || caster.lore.scripts is null) return 0;
    const byDistance = caster.lore.scripts.rule(spell).auraStacksAtDistance;
    return byDistance is null ? 0 : byDistance(sqrt(caster.position.distanceSq(target.position)));
}

/**
 * A transform's look on a creature (Hex, Polymorph's sheep, the Wondervolt's shapes): the model of its misc value's
 * creature (its first), kept in the aura's amount for the creature to show while it has it (`Creature.refreshLook`;
 * CMaNGOS's `HandleAuraTransform`); a pink pig for a creature not in the data.
 */
private void transformLook(ref Caster caster, Aura aura, Map map)
{
    import dmangos.world.creatures.creature : chooseDisplay;

    enum uint pinkPig = 16358;
    foreach (j; 0 .. 3)
        if ((aura.effects & (1 << j)) && aura.type(j) == AuraType.transform)
        {
            aura.amount[j] = 0;
            if (const misc = aura.misc(j))
            {
                const t = cast(uint) misc in caster.lore.worldData.creatureTemplates;
                aura.amount[j] = polymorphLook(caster.unit, aura.spell, misc,
                    t is null ? pinkPig : cast(int) chooseDisplay(*t, map.random));
            }
        }
}

/// A periodic aura's log (`SMSG_PERIODICAURALOG`) for those who see `target`.
void periodicLog(ref Caster caster, ulong target, const Aura aura, size_t i, uint amount, uint powerOrSchool,
    uint absorbed = 0, float gainMultiplier = 0, uint resisted = 0)
{
    import dmangos.protocol.opcodes : Opcode;

    caster.tellAround(target, periodicAuraLog(target, aura, i, amount, powerOrSchool, absorbed, gainMultiplier, resisted));
}

/// The target's node resolves a player's damage tick when the caster is no longer on this map.
package(dmangos.world) void remotePeriodicCreatureTick(MapWorld world, UnitRef victim,
    Aura aura, size_t i)
{
    import std.algorithm.comparison : max;
    import dmangos.scripting.api : AuraTicked, EntityRef, SpellContext;
    import dmangos.protocol.opcodes : Opcode;

    if (!world.canWrite())
        return;
    if (aura.type(i) == AuraType.periodicManaLeech)
        return remoteManaLeechTick(world, victim, aura, i);
    int amount = aura.amount[i];
    if (aura.period[i] > 0 && aura.maxDuration > 0)
        if (auto handle = world.spellScript(aura.spell.id))
        {
            // AuraTicked's amount calculation (Curse of Agony) needs only the tick and original caster ID.
            SpellContext tick;
            world.scripts.raise(handle, tick, AuraTicked(EntityRef(aura.caster), EntityRef(victim.combatGuid),
                cast(ubyte) i, (aura.maxDuration - aura.duration) / aura.period[i], aura.maxDuration / aura.period[i],
                amount));
            if (tick.amountChanged)
                amount = tick.amount;
        }
    const school = aura.spell.casting.school;
    const damage = creaturePeriodicDamage(victim, aura.spell, aura.casterLevel, cast(uint) max(0, amount),
        max(0, victim.resistance(school) + aura.periodicResistanceMod));
    if (aura.type(i) == AuraType.periodicLeech)
        return remoteLeechTick(world, victim, aura, i, damage);
    victim.map.sendToObservers(victim.combatGuid, periodicAuraLog(victim.combatGuid, aura, i, damage, school));
    world.remoteSpells.dealRemotePeriodicDamage(victim, aura, damage, i);
}

package(dmangos.world) void remoteLeechTick(MapWorld world, UnitRef victim, Aura aura,
    size_t i, uint damage)
{
    import std.algorithm.comparison : min;
    import dmangos.protocol.opcodes : Opcode;
    import dmangos.protocol.spell : nonMeleeDamageLog;

    if (!victim.alive || !world.canWrite() || !channelAuraActive(victim, aura))
        return;
    const school = aura.spell.casting.school;
    const absorbed = victim.absorb(school, damage);
    const log = nonMeleeDamageLog(victim.combatGuid, aura.caster, aura.spell.id, damage, school, absorbed, 0,
        Yes.periodic, 0, No.crit);
    if (victim.kind == UnitKind.player)
        victim.session.auras.tellAround(victim.combatGuid, log);
    else
        victim.map.sendToObservers(victim.combatGuid, log);
    world.remoteSpells.dealRemotePeriodicDamage(victim, aura, damage, i, min(damage, victim.health));
}

package(dmangos.world) void remoteManaLeechTick(MapWorld world, UnitRef victim, Aura aura,
    size_t i)
{
    import std.algorithm.comparison : min;
    import dmangos.world.character : Character;
    import dmangos.world.core.defines : Power;
    import dmangos.protocol.opcodes : Opcode;
    import dmangos.world.spells.damage : changeUnitPower, unitPower;
    import dmangos.protocol.updatefields : UNIT_FIELD_HEALTH;

    const kind = aura.misc(i);
    if (!world.canWrite() || !channelAuraActive(victim, aura) || aura.amount[i] <= 0
        || kind < 0 || kind > Power.happiness)
        return;
    if (auto caster = world.onlinePlayer(aura.caster))
    {
        if (caster.state is null || !caster.state.alive)
            return;
    }
    else if (!world.remoteKillRecipient(aura.caster, victim.map).node)
        return;
    if (auto object = victim.map.findObject(aura.caster))
        if (Map.nodeOf(object) && !object.fields.health)
            return;
    uint available;
    const power = cast(Power) kind;
    if (!unitPower(victim, power, available))
        return;
    const drained = min(cast(uint) aura.amount[i], available);
    Caster absent;
    changeUnitPower(absent, victim, power, -cast(int) drained);
    const factor = aura.spell.casting.multipleValue[i];
    const log = periodicAuraLog(victim.combatGuid, aura, i, drained, power, 0, factor);
    if (victim.kind == UnitKind.player)
        victim.session.auras.tellAround(victim.combatGuid, log);
    else
    {
        victim.map.sendToObservers(victim.combatGuid, log);
        if (victim.creature.ai !is null && drained && factor > 0)
            victim.creature.ai.addRemoteThreat(aura.caster, drained * factor * 0.5f);
    }
    world.remoteSpells.reportPeriodicResult(victim, aura, i, 0, drained);
}

/// A channel's caster must still be channeling it at this target.
package(dmangos.world) bool channelAuraActive(UnitRef victim, Aura aura, bool allowFinalTick = false)
{
    import dmangos.world.objects : UpdateValues;
    import dmangos.protocol.updatefields : UNIT_FIELD_HEALTH;
    import dmangos.world.combat.unit : UnitKind;

    if (!aura.spell.isChannelled || aura.detachedChannel)
        return true;
    if (victim.map is null)
        return false;
    bool channelMatches(const UpdateValues* fields)
    {
        const active = fields.channelSpell;
        return (active == aura.spell.id && fields.channelObject == victim.combatGuid)
            || (allowFinalTick && aura.duration <= 0 && !active);
    }
    if (auto caster = victim.map.unit(aura.caster))
        return caster.alive && (caster.kind == UnitKind.player
            ? caster.session.spells.channel.targetOf(aura.spell) == victim.combatGuid : allowFinalTick && channelMatches(caster.fields));
    if (auto copy = victim.map.observedUnit(aura.caster))
        return (copy.isPlayer || allowFinalTick) && copy.health && channelMatches(copy.seenFields);
    return false;
}

/// 2.x: `aura` of player `p`'s hasted channel ticks as often in its shorter time (`hasteOnDuration`); a Forever
/// realm's Arcane Missiles under Missile Barrage faster (`foreverrules.missileBarragePeriod`).
private Aura hastened(P)(Aura aura, P p, const(SpellInfo)* spell)
{
    import dmangos.world.spells.foreverrules : missileBarragePeriod;

    const haste = p is null ? 1 : p.spells.hasteOnDuration(spell);
    const barrage = p !is null && p.env.settings.forever;
    if (haste != 1 || barrage)
        foreach (j; 0 .. 3)
            if (aura.period[j] > 0)
            {
                const atOnce = aura.periodTimer[j] == 0; // (its first tick at once: `enableAuraEffect`)
                aura.period[j] = cast(int)(aura.period[j] * haste);
                if (barrage)
                    aura.period[j] = missileBarragePeriod(p.state.auras.list, p.env.clientData,
                        spell.casting.spellFamilyName, spell.casting.spellIconId, aura.period[j]);
                aura.periodTimer[j] = atOnce ? 0 : aura.period[j];
            }
    return aura;
}

private uint creaturePeriodicDamage(UnitRef victim, const(SpellInfo)* spell, uint level, uint amount, int resistance)
{
    import dmangos.world.spells.casting : isBinarySpell;

    return periodicDamageTaken(victim, spell, level, amount, resistance, resists: true, binary: isBinarySpell(*spell)).damage;
}

/// A player resolves a creature aura using the caster level and resistance rule recorded for the spell.
package(dmangos.world) auto creatureAppliedTick(UnitRef victim, const Aura aura, uint amount, bool resists)
{
    const school = aura.spell.casting.school;
    const resistance = school > 1 && resists ? victim.resistance(school) : 0;
    return periodicDamageTaken(victim, aura.spell, aura.casterLevel, amount, resistance, resists: resists, binary: false);
}

private auto periodicDamageTaken(UnitRef victim, const(SpellInfo)* spell, uint level, uint amount, int resistance,
    bool resists, bool binary)
{
    import std.random : uniform;
    import dmangos.world.combat : Resisted, armorReducedDamage, partiallyResisted, resilienceReduced;

    const school = spell.casting.school, fighter = victim.fighter;
    auto taken = Resisted(amount, 0);
    if (school == 0 && !spell.isBleed)
        taken.damage = cast(uint) armorReducedDamage(level, fighter.armor, amount);
    else if (school > 1 && resists)
        taken = partiallyResisted(amount, resistance, level, fighter, binary,
            uniform!"[]"(1u, 10_000u, victim.map.random));
    taken.damage = resilienceReduced(taken.damage, fighter, spell.casting.dmgClass);
    return taken;
}

/**
 * A damage over time's tick by the percents on the caster's damage and its victim's damage taken, as a direct
 * hit's are (`Caster.damageFactors`: Shadowform, Curse of Shadow, Blood Frenzy; 2.4.3's Mangle on a bleed).
 */
private uint tickFactors(ref Caster caster, UnitRef victim, const(SpellInfo)* spell, size_t i, uint amount)
{
    import dmangos.world.spells.damage : flatTakenBy;

    const school = spell.casting.school;
    const fighter = flatTakenBy(victim.fighter, school, caster.coefficient(spell, i));
    uint damage = caster.damageFactors(amount, school, fighter);
    if (auto p = caster.character) // (Soul Siphon's share more by the afflictions)
        damage = cast(uint)(damage * p.classRules.soulSiphonFactor(spell, victim));
    if (const victimAuras = victim.auraSet)
    {
        static if (isWotlk)
            damage = cast(uint)(damage * victimAuras.fromCasterFactor(caster.guid, *spell)
                * victimAuras.mechanicTakenFactor(*spell));
        else static if (isTbc)
            damage = cast(uint)(damage * victimAuras.mangleFactor(*spell));
        else // (a Forever realm's 271: Hemorrhage's Rupture and Garrote; its talents': Fire Power, ...)
        {
            import dmangos.world.spells.damage : foreverHitFactor;

            damage = cast(uint)(damage * victimAuras.fromCasterFactor(caster.guid, *spell)
                * foreverHitFactor(caster, *victimAuras, spell));
        }
    }
    return damage;
}

/**
 * A creature's periodic trigger aura on a creature (itself, mostly) ticked: its child spell is cast, beside a cast
 * under way, not cutting it short. Not if a script does that tick itself: its spell's, by `SpellContext.consume`, or
 * its creature's, by a rule (`SpellRule.pulsesOnCreature: false`). A channel at a hostile target pulses there while
 * it holds (`arcaneMissilesTick`).
 *
 * Its bearer casts the child, as both reference cores have it; at an enemy of its choosing by a child that asks for
 * one (Deadly Strike's poison): the channel's target, or its victim. A child asking for one from another's aura is
 * that other's to cast, at the bearer. Fire Blossom's and one of Dark Spin's go at a random hostile player.
 */
private void creatureAuraPulse(ref Caster caster, Creature bearer, Aura aura, size_t i)
{
    import dmangos.world.creatures.eventai : EventTarget, castBesideCurrent, castTriggered;
    import dmangos.world.spells.casting : isArcaneMissilesChannel;

    enum uint fireBlossom = 19636, darkSpin = 30502, darkSpinBolt = 30505;
    enum flags = castTriggered | castBesideCurrent;
    const id = aura.spell.id;
    const rule = caster.lore.scripts.rule(id);
    if (caster.creature is bearer && (isArcaneMissilesChannel(*aura.spell) || rule.channelPulseEffect >= 0))
        return caster.ai.arcaneMissilesTick(aura.spell, i);
    if (rule.channelPulseEffect == cast(int) i && aura.spell.implicitTargetA[i] == ImplicitTarget.enemy)
        return;
    const child = caster.lore.worldData.spells.spell(aura.spell.triggerSpell[i]);
    if (!rule.pulsesOnCreature || child is null || bearer.ai is null)
        return;
    const atEnemy = child.implicitTargetA[0] == ImplicitTarget.enemy;
    if (caster.creature !is bearer)
        return cast(void)(atEnemy ? caster.ai : bearer.ai).castSpell(child, bearer.guid, flags);
    ulong target = caster.guid;
    if (id == fireBlossom || (id == darkSpin && child.id == darkSpinBolt))
        target = caster.ai.moreTargetFor(EventTarget.hostileRandomPlayer, 0, child.id, castTriggered);
    else if (atEnemy)
    {
        const channelled = bearer.values.channelSpell == id ? bearer.values.channelObject : 0;
        target = channelled && channelled != bearer.guid ? channelled : caster.ai.targetFor(EventTarget.hostile, 0);
    }
    if (target)
        caster.ai.castSpell(child, target, flags);
}

/**
 * A periodic effect of `caster`'s aura on a creature ticked (`UnitRef.auraTick`): damage over time hurts it as a
 * spell would (armor; a partial resist, a binary spell's at a tenth; tapping, threat, the kill) and sets off what a
 * tick does; a leech heals its caster, a mana leech gives it power. Its spell's script may make the tick another
 * amount (a player's).
 */
void periodicTick(ref Caster caster, Creature target, Aura aura, size_t i)
{
    if (!target.alive || !caster)
        return;
    periodicTick(caster, caster.map.unitOf(target), aura, i);
}

/**
 * Ditto, on any unit: a player's damage over time on a player too, the tick a creature's is (its script's amount:
 * Curse of Agony's; armor or a partial resist; the caster's procs on it: Nightfall, Vampiric Embrace; Hellfire's on
 * its caster), a player's absorbs taking their share first (audit 2026-12-01, R02 to R04).
 */
void periodicTick(ref Caster caster, UnitRef victim, Aura aura, size_t i)
{
    import std.algorithm.comparison : max, min;
    import dmangos.world.combat.unit : Blow, dealDamage;

    if (!victim || !victim.alive || !caster)
        return;
    // (an amount is one stack's, as every total of an aura's: Lacerate's, Deadly Poison's tick by their stacks)
    int scripted = aura.amount[i] * cast(int) aura.stacks;
    if (auto p = caster.character)
        if (aura.period[i] > 0)
        {
            // (an endless one's, by its count: Absorb Eye of Grillok)
            const ends = aura.maxDuration > 0;
            scripted = p.scriptHooks.auraTick(aura.spell, i, victim.combatGuid,
                ends ? (aura.maxDuration - aura.duration) / aura.period[i] : aura.tickNumber(i),
                ends ? aura.maxDuration / aura.period[i] : 0, aura.amount[i]);
        }
    // (a creature's: the Lurker Below's Spout; an endless one's, by its count: Shadow Pulse, Karazhan's chess pieces'
    // attack timer, Nether Vapor Lightning)
    bool consumed; // (its script did the tick itself)
    if (auto ai = caster.ai)
        if (aura.period[i] > 0)
        {
            const ticks = aura.maxDuration > 0 ? aura.maxDuration / aura.period[i] : 0;
            scripted = ai.auraTickScript(aura.spell, i, victim.combatGuid, aura.tickNumber(i), ticks, scripted,
                consumed);
        }
    const amount = scripted > 0 ? cast(uint) scripted : 0;
    switch (tickKind(aura, i))
    {
    case AuraType.periodicHeal: // (the creature healed itself: `Creature.selfTick`) Improved Mend Pet
        if (auto p = caster.character)
            p.physicalClasses.hunterHealTick(aura, victim);
        break;
    case AuraType.periodicDamage, AuraType.periodicLeech:
        const school = aura.spell.casting.school;
        uint damage = creaturePeriodicDamage(victim, aura.spell, caster.level, tickFactors(caster, victim, aura.spell,
            i, amount), caster.targetResistance(victim.resistance(school), school));
        static if (!isTbc) // (a Forever realm's Death Mark: what it stored, its blows' armor and bonuses already taken)
        {
            import dmangos.world.spells.foreverrules : deathMarkRank;

            if (deathMarkRank(caster.lore.clientData, aura.spell.id))
                damage = amount;
        }
        const ticks = aura.period[i] > 0 && aura.maxDuration > 0 ? aura.maxDuration / aura.period[i] : 0;
        // (its duration is already less by the frame's time, so a late frame's last tick counts one past the end)
        const tick = ticks ? min(ticks, (aura.maxDuration - max(0, aura.duration)) / aura.period[i]) : 0;
        if (caster.auras !is null) // (a Forever realm's Improved Mind Flay: each tick more than the last)
        {
            import dmangos.world.spells.foreverpriest : mindFlayGrowth;

            damage = cast(uint)(damage * mindFlayGrowth(caster.lore.clientData, caster.auras.list, *aura.spell, tick));
        }
        if (auto p = caster.character) // (Dark Inspiration: a Mind Flay channelled to its end)
            p.procs.darkInspiredBy(aura.spell, tick, ticks);
        if (const victimAuras = victim.auraSet) // (Wrack: the warlock's damage over time sooner)
        {
            import dmangos.world.spells.foreverwarlock : wrackHaste;

            const haste = wrackHaste(caster.lore.clientData, victimAuras.list, caster.guid, *aura.spell);
            damage = cast(uint)(damage * (1 + haste));
            if (aura.duration > 0)
                aura.duration = max(1, aura.duration - cast(int)(aura.period[i] * haste));
        }
        if (aura.type(i) == AuraType.periodicLeech)
            return leechTick(caster, victim, aura, i, damage);
        const absorbed = victim.kind == UnitKind.player ? victim.session.auras.absorbIncoming(school, damage) : 0;
        periodicLog(caster, victim.combatGuid, aura, i, damage, school, absorbed);
        if (victim.alive)
        {
            import dmangos.world.spells.modifiers : SpellModOp;

            caster.enteredCombat(damage);
            auto blow = Blow.periodic(school);
            blow.threat = caster.threatFactor(aura.spell);
            static if (!isTbc) // a Forever realm's Death Mark stores a share of it (Garrote's, Rupture's twice)
            {
                import dmangos.world.spells.foreverrules : deathMarkStores;

                deathMarkStores(caster.unit, victim, damage, aura.spell);
            }
            dealDamage(caster.unit, victim, damage, blow);
        }
        caster.damageDealt(aura.spell, victim, No.crit, damage, Yes.periodic); // Nightfall, Vampiric Embrace
        break;
    case AuraType.periodicManaLeech:
        return manaLeechTick(caster, victim, aura, i, amount);
    case AuraType.periodicHealthFunnel:
        return funnelTick(caster, victim, aura, i, amount);
    case AuraType.periodicTriggerSpell:
        if (!consumed && caster.kind == UnitKind.creature && victim.creature !is null)
            creatureAuraPulse(caster, victim.creature, aura, i);
        break;
    case AuraType.periodicTriggerSpellWithValue: // 3.3.5a's Mind Flay: its tick a spell of the aura's value
        triggerWithValue(caster, victim, aura, i, amount);
        break;
    case AuraType.periodicDummy: // 3.3.5a's ticking dummies (`auras.ticksAsDummy`)
        if (auto p = caster.character)
            p.classRules.periodicDummyTick(aura, i, victim);
        break;
    default:
        break;
    }
}

/**
 * A tick of `caster`'s `SPELL_AURA_PERIODIC_TRIGGER_SPELL_WITH_VALUE` (3.3.5a: Mind Flay's, whose triggered spell
 * 58381 has no damage of its own) on `victim`: the caster casts the aura's trigger spell at it, its first value the
 * aura's amount (TrinityCore 3.3.5 `HandlePeriodicTriggerSpellWithValueAuraTick`, the cores' estimate).
 */
void triggerWithValue(ref Caster caster, UnitRef victim, Aura aura, size_t i, uint amount)
{
    import dmangos.world.spells.classspells : CustomValues;

    const triggered = caster.lore.spellInfo(aura.spell.triggerSpell[i]);
    if (triggered is null)
        return;
    const values = CustomValues.first(cast(int) amount);
    if (auto p = caster.character)
        p.classRules.castCustom(triggered.id, victim.combatGuid, values);
    else if (caster.kind == UnitKind.creature && caster.creature.ai !is null)
        caster.creature.ai.castSpell(triggered, victim.combatGuid, imported!"dmangos.world.creatures.eventai".castTriggered,
            values);
}

/**
 * A tick of `caster`'s `SPELL_AURA_PERIODIC_LEECH` (Drain Life, Siphon Life) on `victim`: its damage, logged as a
 * periodic spell hit (`SMSG_SPELLNONMELEEDAMAGELOG`, as CMaNGOS's leech sends), and the caster healed by what it took
 * (at most the victim's health) times the effect's multiplier.
 */
void leechTick(ref Caster caster, UnitRef victim, Aura aura, size_t i, uint damage)
{
    import dmangos.protocol.spell : nonMeleeDamageLog;
    import dmangos.world.spells.damage : SpellHeal, spellHeal;
    import dmangos.world.spells.modifiers : SpellModOp;
    import dmangos.protocol.opcodes : Opcode;
    import dmangos.world.combat.unit : Blow, dealDamage;

    if (!victim || !victim.alive)
        return;
    const school = aura.spell.casting.school;
    const absorbed = victim.absorb(school, damage);
    const health = victim.health;
    const dealt = damage < health ? damage : health;
    caster.tellAround(victim.combatGuid, nonMeleeDamageLog(victim.combatGuid,
        caster.guid, aura.spell.id, damage, school, absorbed, 0, Yes.periodic, 0, No.crit));
    caster.enteredCombat(damage);
    auto blow = Blow.periodic(school);
    if (victim.kind == UnitKind.creature)
        blow.threat = caster.threatFactor(aura.spell);
    dealDamage(caster.unit, victim, damage, blow);
    const factor = aura.spell.casting.multipleValue[i] > 0 ? aura.spell.casting.multipleValue[i] : 1.0f;
    if (caster.alive)
        spellHeal(caster, aura.spell, caster.unit, cast(int)(dealt * caster.spellMod(SpellModOp.multipleValue, aura.spell,
            factor)), SpellHeal(true));
    caster.damageDealt(aura.spell, victim, No.crit, damage, Yes.periodic); // a tick as any damage over time's: Nightfall
}

/**
 * A tick of `caster`'s `SPELL_AURA_PERIODIC_HEALTH_FUNNEL` on `beneficiary` (Blood Siphon: a raider's blood into
 * Hakkar): a leech the other way round, as CMaNGOS's tick has it. The caster takes the amount (logged as a periodic
 * spell hit), and the aura's bearer is healed by what it took (at most the caster's health) times the effect's
 * multiplier.
 */
void funnelTick(ref Caster caster, UnitRef beneficiary, Aura aura, size_t i, uint amount)
{
    import dmangos.protocol.spell : nonMeleeDamageLog;
    import dmangos.world.spells.damage : SpellHeal, spellHeal;
    import dmangos.protocol.opcodes : Opcode;
    import dmangos.world.combat.unit : Blow, dealDamage;

    if (!beneficiary || !beneficiary.alive || !caster.alive || amount == 0)
        return;
    const school = aura.spell.casting.school;
    auto victim = caster.unit;
    const health = victim.health;
    const dealt = amount < health ? amount : health;
    caster.tellAround(victim.combatGuid, nonMeleeDamageLog(victim.combatGuid,
        caster.guid, aura.spell.id, amount, school, 0, 0, Yes.periodic, 0, No.crit));
    dealDamage(victim, victim, dealt, Blow.periodic(school));
    const factor = aura.spell.casting.multipleValue[i] > 0 ? aura.spell.casting.multipleValue[i] : 1.0f;
    if (beneficiary.alive)
        spellHeal(caster, aura.spell, beneficiary, cast(int)(dealt * factor), SpellHeal(true));
}

/**
 * A tick of `caster`'s `SPELL_AURA_PERIODIC_MANA_LEECH` (Drain Mana, Viper Sting) on `victim`: up to its amount of
 * the victim's power of the misc value's kind is drained, logged (`SMSG_PERIODICAURALOG` with the gain multiplier),
 * and the caster gets it times the multiplier if it has that power at all; a creature drained hates it by half the
 * gain (CMaNGOS's `PERIODIC_MANA_LEECH` tick).
 */
void manaLeechTick(ref Caster caster, UnitRef victim, Aura aura, size_t i, uint amount)
{
    import dmangos.world.core.defines : Power;
    import dmangos.world.spells.damage : changeUnitPower, effectMultiplier, unitPower;
    import dmangos.protocol.updatefields : UNIT_FIELD_MAXPOWER1;

    const kind = aura.misc(i);
    uint now;
    if (!victim || !victim.alive || !caster.alive || kind < 0 || kind > Power.happiness
            || !unitPower(victim, cast(Power) kind, now))
        return;
    const power = cast(Power) kind;
    // 3.3.5a's Drain Mana and Viper Sting: "Transfers $m1% of target's maximum mana every $t1 sec ... (up to a maximum
    // of ${$m1*2}% of the caster's maximum mana every $t1 sec)" (Drain Mana's tooltip; Viper Sting's the same shares)
    static if (isWotlk)
        if (aura.spell.casting.spellFamilyName && power == Power.mana)
        {
            import std.algorithm.comparison : min;

            amount = min(victim.fields.maxPower(power) * amount / 100, caster.fields.maxPower(power) * amount * 2 / 100);
        }
    // (2.x's resilience: a drain of mana less)
    const reduced = power == Power.mana
        ? imported!"dmangos.world.combat".resilienceReduced(amount, victim.fighter, aura.spell.casting.dmgClass) : amount;
    const drained = now < reduced ? now : reduced;
    changeUnitPower(caster, victim, power, -cast(int) drained);
    if (auto p = caster.character)
        p.classRules.manaDrained(victim, aura, drained); // Improved Drain Mana
    const gainFactor = caster.fields.maxPower(power) > 0 ? effectMultiplier(caster, aura.spell, i) : 0.0f;
    periodicLog(caster, victim.combatGuid, aura, i, drained, power, 0, gainFactor);
    const gain = cast(int)(drained * gainFactor);
    if (gain <= 0)
        return;
    changeUnitPower(caster, caster.unit, power, gain);
    caster.flush();
    if (auto p = caster.character) // (Mana Feed's share of Drain Mana's)
        if (power == Power.mana)
            p.classRules.manaFeed(gain);
    if (victim.kind == UnitKind.creature && victim.creature.ai !is null)
        victim.creature.ai.addThreat(caster.unit, gain * 0.5f);
}

/// `unit` loses `aura` (a dispel's, a cleanse's), whoever it is.
void loseAuraOf(Map map, UnitRef unit, Aura aura)
{
    final switch (unit.kind)
    {
    case UnitKind.none:
        return;
    case UnitKind.creature:
        unit.creature.loseAura(aura);
        map.flushObjectChanges(unit.creature);
        return;
    case UnitKind.player:
        unit.session.auras.removeAura(aura);
        return;
    }
}

/**
 * 3.3.5a: whether `target` refuses a harmful aura of `spell` (`caster`'s, its enemy's): of a school its `SPELL_AURA_MOD_IMMUNE_AURA_APPLY_SCHOOL`
 * names (267, Anti-Magic Shell: "prevents application of harmful magical effects"), or of a dispel type its
 * `SPELL_AURA_MOD_DEBUFF_RESISTANCE` resists at its chance (178, Sacred Cleansing: "increase the target's
 * resistance to Disease, Magic and Poison by $53659s1%").
 */
private bool auraRefused(ref Caster caster, UnitRef target, const(SpellInfo)* spell)
{
    import std.random : uniform01;

    auto set = target.auraSet;
    if (set is null || target.combatGuid == caster.guid || !caster.hostileTo(target))
        return false;
    foreach (aura; set.list)
        foreach (k; 0 .. 3)
            if (aura.effects & (1 << k))
            {
                if (aura.type(k) == AuraType.modImmuneAuraApplySchool && (aura.misc(k) & (1 << spell.casting.school)))
                    return true;
                if (aura.type(k) == AuraType.modDebuffResistance && spell.casting.dispel
                        && aura.misc(k) == spell.casting.dispel && uniform01(caster.map.random) * 100 < aura.amount[k])
                    return true;
            }
    return false;
}

/**
 * 2.4.3: a harmful aura of `spell`'s effect `i` lasting `ms` on one with `auras`: its mechanic's
 * `MECHANIC_DURATION_MOD` (232, together) and `_NOT_STACK` (234, the strongest) make it shorter or longer (CMaNGOS-tbc
 * `Unit::CalculateAuraDuration`: Iron Will, Hardiness, the racials). 3.3.5a also by its dispel type (245, together:
 * Mage Armor's "the duration of all harmful Magic effects used against you is reduced by $s3%"; 246, the strongest:
 * Master Poisoner's poisons, Pure of Heart's curses, diseases and poisons). 1.12's spells have none of them; a Forever
 * realm's 232 do (Iron Will: "Reduces the duration of Stun and Fear effects inflicted on you by $s1%").
 */
int mechanicDuration(A)(const ref A auras, const(SpellInfo)* spell, size_t i, int ms)
{
    import dmangos.world.spells.ids : AuraType;

    const mechanic = spell.casting.effectMechanic[i] ? spell.casting.effectMechanic[i] : spell.casting.mechanic;
    const dispel = isWotlk ? spell.casting.dispel : 0;
    // (1.12's spells have none of these auras, a Forever realm's do: Iron Will, Unyielding Faith)
    if ((!mechanic && !dispel) || ms <= 0)
        return ms;
    int together, strongest, strongestOfDispel;
    if (mechanic)
        together += auras.totalByMisc(AuraType.mechanicDurationMod, mechanic);
    if (dispel)
        together += auras.totalByMisc(AuraType.modAuraDurationByDispel, dispel);
    foreach (aura; auras.list)
        foreach (k; 0 .. 3)
            if ((aura.effects & (1 << k)) && aura.misc(k) && aura.misc(k) == mechanic && aura.amount[k] < strongest
                    && aura.type(k) == AuraType.mechanicDurationModNotStack)
                strongest = aura.amount[k];
            else if ((aura.effects & (1 << k)) && aura.misc(k) && aura.misc(k) == dispel
                    && aura.amount[k] < strongestOfDispel && aura.type(k) == AuraType.modAuraDurationByDispelNotStack)
                strongestOfDispel = aura.amount[k];
    const percent = 100 + together + strongest + strongestOfDispel;
    return percent <= 0 ? 0 : cast(int)(cast(long) ms * percent / 100);
}

/**
 * `SPELL_EFFECT_DISPEL` (Dispel Magic, Purge, Cleanse, Remove Curse): up to `count` (at least one) of `target`'s
 * auras of the effect's dispel type (all of them: 7), picked at random; magic only the caster's enemy's buffs or its
 * friend's debuffs. `SMSG_SPELLDISPELLOG` names what went.
 */
void dispel(ref Caster caster, const(SpellInfo)* spell, size_t i, UnitRef target, int count)
{
    import std.algorithm.mutation : remove;
    import std.random : uniform;
    import dmangos.bytes : ByteWriter;
    import dmangos.protocol.opcodes : Opcode;

    enum uint dispelMagic = 1, dispelAll = 7;
    if (!target)
        return;
    // Shield Slam: "a 50% chance of dispelling 1 magic effect on the target" (CMaNGOS's `EffectDispel`); 2.4.3's
    // "dispels $s1 magic effect on the target" (its tooltip), always.
    enum uint familyWarrior = 4;
    enum ulong shieldSlam = 0x1_0000_0000;
    if (!isTbc && spell.casting.spellFamilyName == familyWarrior && (spell.casting.spellFamilyFlags & shieldSlam)
            && uniform(0, 2, caster.map.random) == 0)
        return;
    auto auras = target.auraSet;
    if (auras is null)
        return;
    const type = spell.miscValue[i];
    const uint mask = type == dispelAll ? 0b11110 : type < 32 ? 1u << type : 0;
    const friendly = !caster.hostileTo(target);
    Aura[] eligible;
    foreach (aura; auras.list)
    {
        if (aura.passive || !(mask & (1u << aura.spell.casting.dispel)))
            continue;
        if (aura.spell.casting.dispel == dispelMagic && aura.positive == friendly)
            continue;
        eligible ~= aura;
    }
    Aura[] removed;
    uint[] held; // 2.4.3: those that held, told
    foreach (_; 0 .. count > 0 ? count : 1)
    {
        if (eligible.length == 0)
            break;
        const at = uniform(0, eligible.length, caster.map.random);
        auto picked = eligible[at];
        eligible = eligible.remove(at);
        // Its caster's chance that it holds (`SPELLMOD_RESIST_DISPEL_CHANCE`: Contagion, Vile Poisons, Improved
        // Stings, Sanctified Seals): the try is spent all the same.
        if (resistsDispel(caster, picked) || heldByBearer(caster, *auras))
        {
            held ~= picked.spell.id;
            continue;
        }
        removed ~= picked;
    }
    static if (isTbc)
        if (held.length)
            caster.sendAround(dispelFailed(caster.guid, target.combatGuid, spell.id,
                held));
    if (removed.length == 0)
        return;
    uint[] spells;
    foreach (aura; removed)
        spells ~= aura.spell.id;
    caster.sendAround(dispelLog(target.combatGuid, caster.guid, spells, spell.id,
        friendly ? Yes.cleansed : No.cleansed));
    {
        import dmangos.world.spells.foreverhooks : foreverAuraEnded;

        foreach (aura; removed) // (a Forever realm's Bloom, at half)
            foreverAuraEnded(caster.map, target, aura, dispelled: true);
    }
    // Devour Magic: "If an effect is devoured, the Felhunter will be healed for $19658s1" (its tooltip): its rank's
    // heal on the felhunter
    static immutable uint[2][] devours = [[19_505, 19_658], [19_731, 19_732], [19_734, 19_733], [19_736, 19_735],
        [27_276, 27_278], [27_277, 27_279]];
    if (isWotlk)
        devoured(caster, spell);
    else foreach (ref devour; devours)
        if (devour[0] == spell.id && caster.alive)
            if (const heal = caster.lore.worldData.spells.spell(devour[1]))
                caster.castTriggered(heal, caster.guid);
    foreach (aura; removed)
    {
        loseAuraOf(caster.map, target, aura);
        static if (isWotlk) // (Rapture, Lava Flows: dmangos.world.spells.wotlkclassrules)
        {
            shieldGone(caster.map, target, aura);
            flameShockDispelled(caster.map, aura);
        }
        static if (isTbc)
        {
            unstableAfflictionBacklash(caster, aura, target);
            // Lifebloom: "When Lifebloom completes its duration or is dispelled, the target instantly heals themself"
            if (target.kind == UnitKind.player && target.alive)
                target.session.auras.bloom(aura);
        }
    }
}

/**
 * 2.4.3: Unstable Affliction dispelled "will cause $*9;s1 damage to the dispeller and silence them for $31117d" (its
 * tooltip): its warlock, a player here, casts 31117 at the dispeller (a creature's is left). 3.3.5a's Vampiric Touch
 * too: "if the Vampiric Touch is dispelled it will cause $*8;s2 damage to the afflicted target" (64085, by its priest).
 */
private void unstableAfflictionBacklash(ref Caster dispeller, const Aura aura, UnitRef afflicted)
{
    import dmangos.world.spells.classspells : CustomValues;

    enum uint familyWarlock = 5, backlash = 31117, familyPriest = 6, touchBacklash = 64_085;
    enum ulong unstableAffliction = 0x100_0000_0000, vampiricTouch = 0x400_0000_0000;
    static if (isWotlk)
        shadowAffinity(dispeller.map, aura);
    static if (isWotlk)
        if (aura.spell.casting.spellFamilyName == familyPriest && (aura.spell.casting.spellFamilyFlags & vampiricTouch))
        {
            auto priest = dispeller.map.unit(aura.caster);
            if (priest.kind == UnitKind.player && priest.session.state !is null && aura.type(1) == AuraType.periodicDamage)
                priest.session.classRules.castCustom(touchBacklash, afflicted.combatGuid,
                    CustomValues.first(aura.amount[1] * 8));
            return;
        }
    if (aura.spell.casting.spellFamilyName != familyWarlock || !(aura.spell.casting.spellFamilyFlags & unstableAffliction))
        return;
    auto warlock = dispeller.map.unit(aura.caster);
    if (warlock.kind == UnitKind.player && warlock.session.state !is null)
        warlock.session.classRules.castCustom(backlash, dispeller.guid, CustomValues.first(aura.amount[0] * 9));
}

/**
 * 2.4.3's `SPELL_EFFECT_STEAL_BENEFICIAL_BUFF` (Spellsteal: "Steals a beneficial magic effect from the target. This
 * effect lasts a maximum of 2 min."): up to `count` (at least one) of an enemy's magic buffs, picked at random, go from
 * it to the caster, each for what was left of it, at most two minutes. Not those that may not be stolen
 * (`SPELL_ATTR_EX4_NOT_STEALABLE`), nor a passive one; each may hold as against a dispel (`resistsDispel`).
 */
void spellsteal(ref Caster caster, const(SpellInfo)* spell, UnitRef target, int count)
{
    import std.algorithm.mutation : remove;
    import std.random : uniform;
    import dmangos.world.spells.auras : makeAura;

    enum uint dispelMagic = 1, notStealable = 0x40, mostMs = 120_000;
    if (!target || !caster || !caster.hostileTo(target))
        return;
    auto auras = target.auraSet;
    if (auras is null)
        return;
    Aura[] eligible;
    foreach (aura; auras.list)
        if (!aura.passive && aura.positive && aura.spell.casting.dispel == dispelMagic
                && !(aura.spell.casting.attributesEx4 & notStealable))
            eligible ~= aura;
    Aura[] stolen;
    uint[] held;
    foreach (_; 0 .. count > 0 ? count : 1)
    {
        if (eligible.length == 0)
            break;
        const at = uniform(0, eligible.length, caster.map.random);
        auto picked = eligible[at];
        eligible = eligible.remove(at);
        if (!resistsDispel(caster, picked) && !heldByBearer(caster, *auras))
            stolen ~= picked;
        else
            held ~= picked.spell.id;
    }
    if (held.length)
        caster.sendAround(dispelFailed(caster.guid, target.combatGuid, spell.id,
            held));
    if (stolen.length == 0)
        return;
    uint[] spells;
    foreach (aura; stolen)
        spells ~= aura.spell.id;
    caster.sendAround(spellStealLog(target.combatGuid, caster.guid, spell.id,
        spells));
    foreach (aura; stolen)
    {
        const left = aura.duration < 0 || aura.duration > mostMs ? mostMs : aura.duration;
        auto copy = makeAura(aura.spell, caster.guid, caster.level, left, Yes.positive, aura.amount);
        copy.effects = aura.effects;
        loseAuraOf(caster.map, target, aura);
        // Patch 2.4.0: Spellsteal "will no longer overwrite a longer duration buff": the caster's own lasting longer
        // stays (the target's is taken all the same)
        if (auto own = caster.unit.auraSet)
            if (auto mine = own.find(aura.spell.id))
                if (mine.duration < 0 || mine.duration > left)
                    continue;
        final switch (caster.kind)
        {
        case UnitKind.none:
            break;
        case UnitKind.player:
            caster.character.auras.add(copy);
            break;
        case UnitKind.creature:
            bool added;
            caster.creature.receiveAura(copy, added);
            caster.map.flushObjectChanges(caster.creature);
            break;
        }
    }
}

/// Whether `aura` holds against a dispel by `caster`: its own caster's modifier of its spell is the percent chance.
private bool resistsDispel(ref Caster caster, Aura aura)
{
    import std.random : uniform;
    import dmangos.world.spells.modifiers : SpellModOp;

    if (!aura.caster || caster.map is null)
        return false;
    auto owner = Caster(caster.map.unit(aura.caster), caster.lore);
    if (!owner)
        return false;
    const chance = owner.spellMod(SpellModOp.resistDispelChance, aura.spell, 0);
    return chance > 0 && uniform(0, 100, caster.map.random) < chance;
}

/**
 * Whether the bearer of `auras` keeps one dispelled from it by its own resistance to dispels
 * (`MOD_DISPEL_RESIST`, 235: Pain Suppression's "increases resistance to Dispel mechanics by $s2%", its tooltip).
 */
private bool heldByBearer(ref Caster caster, const ref AuraSet auras)
{
    import std.random : uniform;

    // (2.4.3's; in 1.12 only a Forever realm's Pain Suppression has it)
    const chance = auras.total(AuraType.modDispelResist);
    return chance > 0 && uniform(0, 100, caster.map.random) < chance;
}

/// Whether the aura is of mechanic `mechanic` (its spell's, or one of its effects').
bool ofMechanic(const Aura aura, uint mechanic) pure nothrow @nogc @safe
{
    if (aura.spell.casting.mechanic == mechanic)
        return true;
    foreach (j; 0 .. 3)
        if ((aura.effects & (1 << j)) && aura.spell.casting.effectMechanic[j] == mechanic)
            return true;
    return false;
}

/**
 * `SPELL_EFFECT_DISPEL_MECHANIC` (Escape Artist's roots and snares, Polymorph's mount): up to `value` (at least one)
 * of the target's auras of the effect's mechanic go, picked at random (a player's passive ones stay; CMaNGOS's
 * `EffectDispelMechanic`).
 */
void dispelMechanic(ref Caster caster, const(SpellInfo)* spell, size_t i, UnitRef target, int value)
{
    import std.random : uniform;
    import dmangos.world.spells.damage : logExecute;
    import dmangos.world.spells.casting : executeTarget;

    const mechanic = cast(uint) spell.miscValue[i];
    if (mechanic == 0 || !target || !target.alive)
        return;
    auto auras = target.auraSet;
    if (auras is null)
        return;
    auto count = value > 0 ? value : 1;
    Aura[] found;
    foreach (aura; auras.list)
        if ((target.kind != UnitKind.player || !aura.passive) && ofMechanic(aura, mechanic))
            found ~= aura;
    for (; count > 0 && found.length; --count)
    {
        const k = uniform(0, found.length, caster.map.random);
        loseAuraOf(caster.map, target, found[k]);
        found = found[0 .. k] ~ found[k + 1 .. $];
    }
    logExecute(caster, spell, i, executeTarget(target.combatGuid));
}
