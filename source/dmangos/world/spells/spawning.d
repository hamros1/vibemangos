/**
 * What a spell puts into the world, whoever casts it (docs/SPELLS.md, step 4): game objects standing by the caster.
 * A player's pets, guardians, companions and totems keep their owner's bookkeeping in `pethandlers.d` and
 * `guardians.d`; what needs no more than a caster is here.
 */
module dmangos.world.spells.spawning;

import std.typecons : Flag, No, Yes;

import dmangos.world.spells.caster : Caster;
import dmangos.world.objects.movement : Position;
import dmangos.world.spells.casting : SpellTargets;
import dmangos.world.spells : SpellEffect, SpellInfo;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.creatures.guardians : guardianFollowAngle, guardianFollowDistance;
import dmangos.world.creatures.motion : FollowMovement;
import dmangos.world.core.map : Map;
import dmangos.world.data.clientdata : ClientData;

/// `creature` begins to cast `spell` on `map`: it stands still, and one it spawns in with (Birth) keeps it out of every
/// fight until it has (`SpellEffect.spawn` ends that).
package(dmangos.world) void castBegins(Creature creature, Map map, const(SpellInfo)* spell)
{
    import dmangos.world.core.defines : UnitFlags;
    import dmangos.world.creatures.motion : stopMoving;
    import dmangos.world.objects.updatefields : UNIT_FIELD_FLAGS;

    map.wake(creature.guid);
    if (!creature.spline.finalized)
        stopMoving(creature, map);
    if (spell.hasEffect(SpellEffect.spawn))
        creature.values.addFlags!UNIT_FIELD_FLAGS(UnitFlags.spawning);
}

/// `creature`'s cast of `spell` was cut short: if it was its spawning in, it may be fought now.
package(dmangos.world) void spawnGivenUp(Creature creature, const(SpellInfo)* spell)
{
    import dmangos.world.core.defines : UnitFlags;
    import dmangos.world.objects.updatefields : UNIT_FIELD_FLAGS;

    if (spell.hasEffect(SpellEffect.spawn))
        creature.values.removeFlags!UNIT_FIELD_FLAGS(UnitFlags.spawning);
}

/**
 * How many creatures a summon of `value` makes. No spell makes more than 18 (Summon Vekniss Borer); a greater value is
 * something else of the one summoned: 3.3.5a's vehicles have there the spell they are ridden with (Arthas 2: 61,623),
 * totems their health.
 */
int summonCount(int value) pure nothrow @nogc @safe
{
    enum int most = 20;
    return value > 0 && value <= most ? value : 1;
}

unittest
{
    assert(summonCount(18) == 18 && summonCount(0) == 1 && summonCount(-1) == 1 && summonCount(61_623) == 1);
}

/**
 * `SPELL_EFFECT_SUMMON_OBJECT_WILD` (and a creature's `TRANS_DOOR`): game object `spell.miscValue[i]` at the
 * destination or a yard before the caster on the ground, for the spell's duration (its object without an owner:
 * CMaNGOS's `EffectSummonObjectWild`, `EffectTransmitted`).
 */
void summonWildObject(ref Caster caster, const(SpellInfo)* spell, size_t i, const ref SpellTargets targets)
{
    auto context = caster.lore;
    const entry = cast(uint) spell.miscValue[i];
    if (entry !in context.worldData.gameObjectTemplates)
        return;
    context.placeWildGameObject(caster.map, entry, wildSpellObjectDestination(caster, spell, targets),
        wildObjectDuration(caster, spell));
}

/// A creature throwing a trap at its opponent retains ownership so the party the
/// trap freezes is hostile to its caster. Other transmitted objects use their usual placement.
void summonTransmittedObject(ref Caster caster, const(SpellInfo)* spell, size_t i, const ref SpellTargets targets)
{
    import dmangos.world.objects.gameobject : GameObjectType;
    import dmangos.world.spells.ids : ImplicitTarget;

    const entry = cast(uint)spell.miscValue[i];
    const go = entry in caster.lore.worldData.gameObjectTemplates;
    if (go !is null && go.type == GameObjectType.trap && spell.implicitTargetA[i] == ImplicitTarget.enemy)
    {
        if (auto victim = caster.map.unit(targets.unit))
            caster.lore.summonCreatureTrap(caster.map, caster.creature, entry, victim.position, wildObjectDuration(caster,spell));
        return;
    }
    summonWildObject(caster,spell,i,targets);
}

/// A creature's `SPELL_EFFECT_SUMMON_OBJECT_SLOT1` .. 4: its trap ahead of it, or at the cast's destination.
void summonCreatureTrap(ref Caster caster, const(SpellInfo)* spell, size_t i, const ref SpellTargets targets)
{
    auto creature = caster.creature;
    if (creature is null)
        return;
    caster.lore.summonCreatureTrap(caster.map, creature, cast(uint) spell.miscValue[i],
        wildObjectDestination(caster, targets), wildObjectDuration(caster, spell));
}

package(dmangos.world) enum OutdoorObjectCast { ordinary, committed, failed }

/// Saves an immediate object-only spell's placement before its cast success goes to the client.
package(dmangos.world) OutdoorObjectCast commitWildObjectCast(ref Caster caster, const(SpellInfo)* spell, const ref SpellTargets targets)
{
    const entry = cast(uint) spell.miscValue[0];
    const seconds = wildObjectDuration(caster, spell);
    if (!caster.lore.usesOutdoorObjectQueue(caster.map, entry, seconds))
        return OutdoorObjectCast.ordinary;
    return caster.lore.queueOutdoorObject(caster.map, entry, wildSpellObjectDestination(caster, spell, targets), seconds)
        ? OutdoorObjectCast.committed : OutdoorObjectCast.failed;
}

private Position wildSpellObjectDestination(ref Caster caster, const(SpellInfo)* spell, const ref SpellTargets targets)
{
    auto at = wildObjectDestination(caster, targets);
    const offset = caster.lore.scripts.rule(spell.id).wildObjectOffset;
    at.x += offset[0];
    at.y += offset[1];
    at.z += offset[2];
    return at;
}

private Position wildObjectDestination(ref Caster caster, const ref SpellTargets targets)
{
    import std.math : cos, sin;
    import dmangos.world.spells.casting : TargetFlags;

    const me = caster.position;
    auto at = Position(me.x + cos(me.orientation), me.y + sin(me.orientation), me.z, me.orientation);
    if (targets.mask & TargetFlags.destLocation)
        at = Position(targets.dest[0], targets.dest[1], targets.dest[2], me.orientation);
    else
    {
        const ground = caster.map.groundHeight(at.x, at.y, me.z + 2, No.swim);
        if (ground > -100_000 && (ground - at.z) ^^ 2 < 25)
            at.z = ground;
    }
    return at;
}

private uint wildObjectDuration(ref Caster caster, const(SpellInfo)* spell)
{
    import dmangos.world.spells.casting : duration;

    const ms = caster.modDuration(spell, duration(*spell, caster.lore.clientData, caster.level));
    return ms > 0 ? cast(uint)(ms / 1000) : 0;
}

/**
 * `SPELL_EFFECT_SUMMON_TOTEM` (and its four slots, `slot` 0 to 3; `uint.max`: none): the effect's creature two yards
 * from the caster (its slot's side), of its faction and level, its health the effect's value, for the spell's
 * duration, standing and casting (CMaNGOS's `EffectSummonTotem`). One whose spell takes no time to cast holds that
 * spell's aura on itself, whence it reaches its owner's party (`dmangos.world.spells.aurahandlers`); one whose spell takes
 * time casts it at its owner's enemies (`totemsAct`). Returns it; null if it could not be made.
 */
Creature summonTotem(ref Caster caster, const(SpellInfo)* spell, size_t i,
    int value, uint slot)
{
    import std.algorithm.comparison : max;
    import std.math : cos, PI, sin;
    import dmangos.world.spells.auras : makeAura;
    import dmangos.world.creatures.creature : TempSpawnType;
    import dmangos.world.creatures.ai : ReactState;
    import dmangos.world.core.defines : UnitFlags;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.spells.casting : castTime, duration, effectValue;
    import dmangos.world.spells.modifiers : SpellModOp;
    import dmangos.world.objects.updatefields;

    auto context = caster.lore;
    auto map = caster.map;
    const entry = cast(uint) spell.miscValue[i];
    if (entry !in context.worldData.creatureTemplates)
        return null;
    const me = caster.position;
    const angle = slot != uint.max ? PI / 4 - slot * PI / 2 : 0;
    const o = me.orientation + angle;
    auto at = Position(me.x + 2 * cos(o), me.y + 2 * sin(o), me.z, me.orientation);
    const ground = map.groundHeight(at.x, at.y, at.z + 2, No.swim);
    if (ground > -100_000 && (ground - at.z) ^^ 2 < 25)
        at.z = ground;
    const level = caster.level;
    const ms = caster.modDuration(spell, duration(*spell, context.clientData, level)); // (Improved Fire Totems)
    auto totem = context.summonCreature(map, entry, at, ms > 0 ? TempSpawnType.timedOrDead : TempSpawnType.dead,
        ms > 0 ? ms : 0, caster.guid);
    if (totem is null)
        return null;
    ref v = totem.values;
    const faction = caster.fields.factionTemplate;
    v.setFactionTemplate(faction);
    totem.factionTemplate = context.clientData.factionTemplates.lookup(faction);
    v.setLevel(level);
    if (value > 0)
    {
        v.setMaxHealth(cast(uint) value);
        v.setHealth(cast(uint) value);
    }
    v.set!UNIT_CREATED_BY_SPELL(spell.id);
    v.set!UNIT_FIELD_SUMMONEDBY(caster.guid);
    v.set!UNIT_FIELD_CREATEDBY(caster.guid);
    if (caster.kind == imported!"dmangos.world.combat.unit".UnitKind.player) // a player's is player-controlled (PvP)
        v.addFlags!UNIT_FIELD_FLAGS(UnitFlags.playerControlled);
    totem.totemOwner = caster.guid;
    totem.ai.react = ReactState.passive; // it stands and casts; it does not fight
    totem.ai.scriptMelee(on: false);
    totem.ai.scriptCombatMovement(on: false);
    if (const s = entry in context.worldData.pets.controlSpells)
        if (const info = context.worldData.spells.spell((*s)[0]))
        {
            totem.totemSpell = (*s)[0];
            totem.totemActive = castTime(*info, context.clientData, level) > 0;
            // (from 2.4.3 on the elemental's summon is read as a guardian's: `legacySummonEffect`)
            if (!totem.totemActive && !info.hasEffect(SpellEffect.summon) && !info.hasEffect(SpellEffect.summonGuardian))
            {
                // Its aura on itself, whence it reaches the party.
                int[3] amounts;
                foreach (j; 0 .. 3)
                    amounts[j] = caster.character !is null // (Enhancing Totems)
                        ? caster.character.spells.effectMod(info, j, effectValue(*info, j, level, 0))
                        : effectValue(*info, j, level, 0);
                auto aura = makeAura(info, totem.guid, level, -1, Yes.positive, amounts);
                // Its first tick: sooner by the owner's talents (Improved Fire Totems: Fire Nova Totem's nova).
                foreach (j; 0 .. 3)
                    if (aura.period[j] > 0)
                        aura.period[j] = aura.periodTimer[j] = max(1, caster.spellMod(SpellModOp.activationTime, info,
                            aura.period[j]));
                bool isNew;
                totem.auras.apply(aura, totem.values, isNew);
            }
            // An elemental totem's spell calls its elemental: "calls forth a greater fire elemental to rain
            // destruction on the caster's enemies" (Fire Elemental Totem's tooltip; the Earth's "to protect the
            // caster"): its owner's guardian at the totem, for the spell's time.
            import dmangos.world.spells.casting : TargetFlags;

            foreach (j; 0 .. 3)
                if ((info.effect[j] == SpellEffect.summon || info.effect[j] == SpellEffect.summonGuardian)
                    && caster.character !is null)
                {
                    auto there = SpellTargets(TargetFlags.destLocation, 0);
                    there.dest = [totem.position.x, totem.position.y, totem.position.z];
                    auto called = caster.character.guardians.summonGuardianEffect(info, j, 1, there, triggered: true, 0,
                        summonOne: false);
                    foreach (elemental; called) // (it stays by the totem, not by the shaman)
                        elemental.generator = new FollowMovement(totem.guid, guardianFollowDistance, guardianFollowAngle);
                }
        }
    map.flushObjectChanges(totem);
    return totem;
}

/**
 * Each tick: each active totem of `owner`'s (one whose spell takes time to cast: Searing Totem) casts its spell at
 * the nearest enemy within range. A player's totem only helps fights its owner or group has already joined.
 */
void totemsAct(ref Caster owner, Creature[] totems)
{
    import std.algorithm.searching : any;
    import dmangos.world.spells.casting : range;
    import dmangos.world.combat.unit : UnitKind, UnitRef;

    auto map = owner.map;
    auto context = owner.lore;
    const ownerGuid = owner.guid;
    auto group = owner.kind == UnitKind.player ? context.groups.of(ownerGuid) : null;
    bool fightingOwnerOrGroup(ulong guid)
    {
        if (guid == ownerGuid)
            return true;
        if (auto helper = map.creatureAt(guid))
        {
            guid = helper.petOwner ? helper.petOwner : helper.guardianOwner;
            if (guid == ownerGuid)
                return true;
        }
        return group !is null && group.isMember(guid);
    }
    foreach (totem; totems)
    {
        if (!totem.alive || !totem.totemActive || totem.ai is null || totem.ai.castingNow)
            continue;
        const info = context.worldData.spells.spell(totem.totemSpell);
        if (info is null)
            continue;
        const reach = range(*info, context.clientData)[1];
        ulong nearest;
        float best = reach * reach;
        void consider(UnitRef u)
        {
            const p = u.position;
            const d = p.distanceSq2d(totem.position);
            if (d <= best && u.alive && owner.hostileTo(u))
            {
                best = d;
                nearest = u.combatGuid;
            }
        }
        foreach (c; map.creaturesNear(totem.position, reach))
            if (c.alive && c !is totem && !c.totemOwner && c.petOwner != ownerGuid && c.ai !is null)
            {
                const threat = c.ai.threatList;
                if (owner.kind == UnitKind.player && !any!fightingOwnerOrGroup(threat.byKey))
                    continue;
                consider(map.unitOf(c));
            }
        // At the players it may fight too: a creature's at those it fights, a player's (Searing Totem: "Summons a
        // Searing Totem ... that repeatedly attacks an enemy within $3606r1 yards") at its owner's enemies it sees
        foreach (u; map.playersNear(totem.position, reach))
            if (owner.kind == UnitKind.creature || !u.fighter.stealthed)
                consider(u);
        if (nearest)
            totem.ai.castSpell(info, nearest, 0);
    }
}

/**
 * Grounding Totem: "will redirect one harmful spell cast on a nearby party member to itself, destroying the totem.
 * Will not redirect area of effect spells" (8177's tooltip). Where `caster`'s `spell`, aimed at `target`, goes: to the
 * totem whose `SPELL_AURA_SPELL_MAGNET` (8178, which it gives its party) `target` has, for a harmful magic spell of
 * one target (the totem then stops giving it, and goes once the spell has reached it, `landsInMs` on); else `target`.
 */
ulong groundedAt(Caster caster, const(SpellInfo)* spell, ulong target, int landsInMs)
{
    import dmangos.world.spells.auraapplication : loseAuraOf;
    import dmangos.world.spells.auras : AuraType;
    import dmangos.world.spells.targeting : SpellTargeting;

    enum uint magic = 1;
    if (!target || target == caster.guid || spell.casting.dmgClass != magic)
        return target;
    foreach (i; 0 .. 3)
        if (spell.effect[i] && (SpellTargeting.isAreaTargetKind(spell.implicitTargetA[i])
                || SpellTargeting.isAreaTargetKind(spell.casting.implicitTargetB[i])))
            return target;
    auto victim = caster.map.unit(target);
    if (!victim || !victim.alive || !caster.hostileTo(victim) || victim.auraSet is null)
        return target;
    foreach (magnet; victim.auraSet.list)
        if (magnet.has(AuraType.spellMagnet))
        {
            auto totem = caster.map.creatureAt(magnet.caster);
            if (totem is null || !totem.alive || !totem.totemOwner || totem.guid == caster.guid)
                continue;
            loseAuraOf(caster.map, victim, magnet);
            foreach (own; totem.auras.list.dup) // its pulse and its party's magnet: no second spell
                totem.loseAura(own);
            if (totem.summon.timed)
                totem.summon.timer = landsInMs + 500;
            caster.map.wake(totem.guid);
            return totem.guid;
        }
    return target;
}

/**
 * The radius of effect `i` of `spell`, cast by `caster` on `map`: a player's totem's as its owner's talents make it
 * (`SPELLMOD_RADIUS`: Totemic Mastery, "The radius of your totems that affect friendly targets is increased to 30
 * yards").
 */
float totemRadius(Creature caster, Map map, const(SpellInfo)* spell, size_t i, const ClientData client,
    bool useRange = false)
{
    import dmangos.world.combat.unit : UnitKind;
    import dmangos.world.spells.casting : radius, range;
    import dmangos.world.spells.modifiers : SpellModOp;

    const r = useRange && !spell.casting.radiusIndex[i] ? range(*spell, client)[1] : radius(*spell, i, client);
    if (caster.totemOwner)
        if (auto player = map.unit(caster.totemOwner))
            if (player.kind == UnitKind.player && player.session !is null)
                return player.session.spells.spellMod(SpellModOp.radius, spell, r);
    return r;
}

/**
 * Whether effect `i` of `spell`, cast by `caster` (a player's totem or pet) on `map`, is a party's
 * (`TARGET_ALL_PARTY_AROUND_CASTER`, `TARGET_ALL_PARTY`): then `found` is its owner's party within the radius
 * around it (Mana Tide, Tremor, Poison and Disease Cleansing Totems).
 */
bool ownersParty(Creature caster, Map map, const(SpellInfo)* spell, size_t i, const ClientData client,
    out ulong[] found)
{
    import std.algorithm.comparison : among;
    import dmangos.world.combat.unit : UnitKind;
    import dmangos.world.spells.ids : ImplicitTarget;

    alias T = ImplicitTarget;
    const a = spell.implicitTargetA[i], b = spell.casting.implicitTargetB[i];
    const owner = caster.totemOwner ? caster.totemOwner : caster.petOwner;
    if (!owner || !(a.among(T.partyInRange, T.partyAroundSource) || b.among(T.partyInRange, T.partyAroundSource)))
        return false;
    auto player = map.unit(owner);
    if (!player || player.kind != UnitKind.player || player.session is null)
        return false;
    found = player.session.classRules.partyAround(caster.position, totemRadius(caster, map, spell, i, client));
    return true;
}
