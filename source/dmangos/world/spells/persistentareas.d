/**
 * Persistent area auras (`SPELL_EFFECT_PERSISTENT_AREA_AURA`: Blizzard, Rain of Fire, Flamestrike's burning ground,
 * a boss's poison cloud), whoever casts them (docs/SPELLS.md, step 4).
 *
 * The spot is a `DynamicObject` the clients see; its caster keeps the list of its spots (a player's
 * `SpellHandlers`, a creature's `CreatureCasting`) and ticks them through `updatePersistentAreas`: each period the
 * enemies of the caster inside take the tick's damage, or (another aura: Flare's, a slow) have its aura for as long
 * as they stay (CMaNGOS's `PersistentAreaAura`).
 */
module dmangos.world.spells.persistentareas;

import std.typecons : Flag, No, Yes;

import dmangos.world.spells.caster : Caster;
import dmangos.world.objects.dynobject : DynamicObject;
import dmangos.world.objects.movement : Position;
import dmangos.world.spells.casting : SpellTargets;
import dmangos.world.spells : SpellInfo;
import dmangos.world.spells.relics : relicBonus;
import dmangos.world.combat.unit : UnitRef;
import dmangos.bytes : ByteReader;
import dmangos.world.core.map : Map;

/// Persistent effects that strike directly on each area tick.
bool damagingGroundEffect(const ref SpellInfo spell, size_t effect)
{
    import dmangos.world.spells.auras : AuraType;

    const type = spell.casting.applyAuraName[effect];
    return type == 0 || type == AuraType.periodicDamage;
}

bool withinGroundArea(Position target, Position center, float radius)
{
    return radius > 0 && target.distanceSq2d(center)
        + (target.z - center.z) ^^ 2 <= radius ^^ 2;
}

void hitGroundTarget(ref Caster caster, const(SpellInfo)* spell, UnitRef target, uint damage)
{
    import dmangos.world.spells.damage : spellDamage, SpellDamage;

    spellDamage(caster, spell, target, damage, spell.casting.school, SpellDamage(false, -1, true));
    if (auto player = caster.character)
        player.classRules.areaTick(spell, target);
}

/// Damage is delivered by the ground timer. Its hidden target aura occupies one
/// debuff slot without scheduling a second damage tick.
bool admitGroundDamage(UnitRef target, const(SpellInfo)* spell, ulong caster, uint level, int remaining)
{
    import dmangos.world.spells.auras : hiddenTargetDebuff, makeAura;
    import dmangos.world.combat.unit : UnitKind;

    if (!hiddenTargetDebuff(*spell))
        return true;
    if (auto active = target.auraSet.find(spell.id, caster))
    {
        active.duration = remaining;
        return true;
    }
    auto marker = makeAura(spell, caster, level, remaining, No.positive, [0, 0, 0]);
    marker.detachedChannel = true;
    marker.effects = 0;
    if (target.kind == UnitKind.player)
        return target.session.auras.add(marker);
    bool added;
    return target.creature.receiveAura(marker, added) !is null;
}

/// A remote ground aura is renewed without adding stacks or rerunning application effects.
bool refreshGroundAura(UnitRef victim, const(SpellInfo)* spell, size_t effect, ulong caster, uint level,
    int remaining, const int[3] values, Flag!"ticksOnTarget" ticksOnTarget = No.ticksOnTarget)
{
    import dmangos.world.combat.unit : UnitKind;

    if (remaining <= 0)
        return false;
    foreach (aura; victim.auraSet.list)
        if (aura.spell is spell && aura.caster == caster && (aura.effects & (1 << effect)))
        {
            if (!ticksOnTarget || aura.duration < remaining)
            {
                aura.duration = remaining;
                if (victim.kind == UnitKind.player && !ticksOnTarget)
                    victim.session.auras.sendDuration(aura);
            }
            return false;
        }
    auto aura = makeGroundAura(spell, effect, caster, level, remaining, values, ticksOnTarget);
    if (victim.kind == UnitKind.player)
    {
        return victim.session.auras.add(aura);
    }
    else
    {
        bool added;
        victim.creature.receiveAura(aura, added);
        victim.map.flushObjectChanges(victim.creature);
        return added;
    }
}

private auto makeGroundAura(const(SpellInfo)* spell, size_t effect, ulong caster, uint level,
    int remaining, const int[3] values, Flag!"ticksOnTarget" ticksOnTarget = No.ticksOnTarget)
{
    import dmangos.world.spells.auras : enableAuraEffect, makeAura;
    import dmangos.world.spells.ids : SpellEffect;

    auto aura = makeAura(spell, caster, level, remaining, No.positive, values);
    aura.effects = 0;
    const area = spell.effect[effect];
    foreach (i, kind; spell.effect)
        if (kind == area && (ticksOnTarget || area == SpellEffect.applyAreaAuraEnemy || !damagingGroundEffect(*spell, i))
            && spell.casting.radiusIndex[i] == spell.casting.radiusIndex[effect])
            enableAuraEffect(aura, i, values[i]);
    aura.detachedChannel = true;
    return aura;
}

/// A persistent area aura's spot under way.
struct PersistentArea
{
    DynamicObject spot;
    const(SpellInfo)* spell;
    size_t effect;
    int value;      /// each tick's damage
    int amplitude;  /// ms between ticks
    int timer;      /// ms to the next tick
    int left;       /// ms it lasts yet
    bool ticksOnTarget; /// from the spell rule, also when a ground object is restored
    bool[ulong] holding; /// those its aura is on: till they leave it, or it ends
}

/// Record active ground objects and their timers for their caster's next owner.
package(dmangos.world) void writeGroundAreas(const(PersistentArea)[] areas, ref imported!"dmangos.bytes".ByteWriter writer)
{
    import dmangos.serialization : serialize;
    import dmangos.world.objects : counterOf;

    writer.put(cast(uint) areas.length);
    foreach (ref area; areas)
    {
        writer.put(counterOf(area.spot.guid));
        writer.put(area.spell.id);
        writer.put(cast(ubyte) area.effect);
        writer.put(area.spot.radius);
        serialize(writer, area.spot.position);
        writer.put(area.value);
        writer.put(area.amplitude);
        writer.put(area.timer);
        writer.put(area.left);
        writer.put(cast(uint) area.holding.length);
        foreach (guid, _; area.holding)
            writer.put(guid);
    }
}

/// Remove the old caster's objects while their effects continue under the new owner.
package(dmangos.world) void detachGroundAreas(Map map, ref PersistentArea[] areas)
{
    foreach (ref area; areas)
        map.removeObject(area.spot.guid);
    areas = null;
}

/// Recreate ground objects with their original GUID, duration and next tick time.
package(dmangos.world) PersistentArea[] readGroundAreas(ref Caster caster, ref ByteReader reader,
    int elapsed = 0)
{
    import dmangos.serialization : deserialize;
    import dmangos.world.spells.ids : SpellEffect;

    PersistentArea[] areas;
    foreach (_; 0 .. reader.read!uint)
    {
        const counter = reader.read!uint;
        const spell = caster.lore.spellInfo(reader.read!uint);
        const effect = reader.read!ubyte;
        const radius = reader.read!float;
        const at = deserialize!Position(reader);
        const value = reader.read!int, amplitude = reader.read!int, timer = reader.read!int, left = reader.read!int;
        const holders = reader.read!uint;
        reader.ensureAvailable(cast(size_t) holders * ulong.sizeof);
        const ticksOnTarget = spell !is null && caster.lore.scriptRuntime.rule(spell.id).groundTicksOnTarget;
        if (spell is null || effect >= spell.effect.length || spell.effect[effect] != SpellEffect.persistentAreaAura
            || amplitude <= 0 || timer <= 0 || left <= elapsed || !(radius > 0)
            || (ticksOnTarget && damagingGroundEffect(*spell, effect)))
        {
            reader.readBytes(cast(size_t) holders * ulong.sizeof);
            continue;
        }
        auto spot = new DynamicObject(counter, caster.guid, spell.id, effect, radius, at);
        const nextTick = elapsed < timer ? timer - elapsed : amplitude - (elapsed - timer) % amplitude;
        auto area = PersistentArea(spot, spell, effect, value, amplitude, nextTick, left - elapsed, ticksOnTarget);
        foreach (j; 0 .. holders)
            area.holding[reader.read!ulong] = true;
        caster.map.addObject(spot);
        caster.map.observeGroundArea(spot, radius);
        areas ~= area;
    }
    return areas;
}

/**
 * The spot of effect `i` of `spell` (its radius and duration by the caster's modifiers) at the cast's destination,
 * or where the caster stands; added to `areas`.
 */
void makePersistentArea(ref Caster caster, ref PersistentArea[] areas, const(SpellInfo)* spell, size_t i,
    const ref SpellTargets targets, int value)
{
    import dmangos.world.spells.casting : duration, radius, TargetFlags;
    import dmangos.world.spells.modifiers : SpellModOp;

    auto lore = caster.lore;
    const ticksOnTarget = lore.scriptRuntime.rule(spell.id).groundTicksOnTarget;
    if (ticksOnTarget && damagingGroundEffect(*spell, i))
        return; // the paired non-damaging ground effect carries both effects on each occupant
    const r = caster.spellMod(SpellModOp.radius, spell, radius(*spell, i, lore.clientData)),
        ms = caster.modDuration(spell, duration(*spell, lore.clientData, caster.level));
    if (r <= 0 || ms <= 0)
        return;
    Position at = caster.position;
    if (targets.mask & TargetFlags.destLocation)
        at = Position(targets.dest[0], targets.dest[1], targets.dest[2], at.orientation);
    auto spot = new DynamicObject(lore.nextTemporaryCounter(), caster.guid, spell.id, i, r, at);
    caster.map.addObject(spot);
    caster.map.observeGroundArea(spot, r);
    int amplitude = spell.casting.amplitude[i] > 0 ? spell.casting.amplitude[i] : 1000;
    if (auto p = caster.character) // 2.x: a hasted Blizzard ticks as often in its shorter time (`hasteOnDuration`)
        amplitude = cast(int)(amplitude * p.spells.hasteOnDuration(spell));
    areas ~= PersistentArea(spot, spell, i, value, amplitude, ticksOnTarget ? 1 : amplitude, ms, ticksOnTarget);
}

/// A persistent area's aura amounts: its own effect's (the spot's value), the others' as cast.
private int[3] areaAuraValues(ref Caster caster, const ref PersistentArea area)
{
    import std.random : uniform01;
    import dmangos.world.spells.casting : effectValue;

    int[3] values;
    foreach (j; 0 .. 3)
        values[j] = j == area.effect ? area.value
            : effectValue(*area.spell, j, caster.level, uniform01(caster.map.random));
    return values;
}

/**
 * A persistent area's tick of damage (Blizzard's, Rain of Fire's): its value, the caster's spell power by the
 * tick's coefficient (`bonusCoefficient`), the damage over time modifiers on both (`SPELLMOD_DOT`: Piercing Ice).
 */
private uint areaTick(ref Caster caster, const ref PersistentArea area)
{
    import dmangos.world.spells.casting : bonusCoefficient;
    import dmangos.world.spells.modifiers : SpellModOp;

    int tick = area.value;
    const school = area.spell.casting.school;
    if (school != 0)
        if (const done = caster.spellPower(1 << school) + relicBonus(caster, area.spell, heal: false, periodic: true))
            if (done > 0)
                tick += cast(int)(done * caster.coefficient(area.spell, area.effect));
    tick = caster.spellMod(SpellModOp.dot, area.spell, tick);
    return tick > 0 ? tick : 0;
}

private void tickReplicas(ref Caster caster, const ref PersistentArea area, bool hurts, uint damage, int holdMs)
{
    import dmangos.cluster.protocol : AreaDamage;
    import dmangos.world.spells.auras : AuraType;
    import dmangos.world.combat : creatureTypeHumanoid, creatureTypes;
    import dmangos.world.combat.relations : canAttack;
    import dmangos.world.spells.modifiers : SpellModOp;
    import dmangos.world.combat.unit : UnitRef, combatRelations;
    import dmangos.protocol.updatefields : OBJECT_FIELD_ENTRY, TypeId;

    auto lore = caster.lore;
    const at = area.spot.position;
    const spell = area.spell;
    const school = spell.casting.school;
    if (!lore.canWrite() || school >= 7 || (!hurts && holdMs <= 0))
        return;
    AreaDamage tick = AreaDamage(caster: caster.guid, spell: spell.id, effect: cast(ubyte) area.effect,
        map: caster.map.id, instance: caster.map.instanceId, x: at.x, y: at.y, z: at.z,
        radius: area.spot.radius, casterLevel: caster.level, amount: 0, groundTick: true, groundAmount: damage, auraMs: holdMs);
    if (hurts)
    {
        tick.threatFactor = caster.threatFactor(spell);
        tick.resistanceModifier = school == 0 ? cast(int) caster.fighter.armorIgnored
            : caster.resistanceModifier(school);
    }
    else
    {
        tick.auraValues = areaAuraValues(caster, area);
    }
    const from = caster.relating();
    foreach (other; caster.map.observedUnitsNear(at, tick.radius))
    {
        if (other.node == lore.node || !other.alive || !canAttack(from, other.combatRelations(lore.clientData), lore.clientData))
            continue;
        if (hurts)
        {
            if (auto player = caster.character)
            {
                uint type = creatureTypeHumanoid;
                if (other.isCreature)
                    if (const proto = other.entry in lore.worldData.creatureTemplates)
                        type = proto.creatureType;
                const mods = &player.state.damageMods;
                tick.amount = damage * mods.school[school] * (type < creatureTypes ? mods.versus[type] : 1);
            }
            else
                tick.amount = damage * caster.auras.multiplier(AuraType.modDamagePercentDone,
                    (int mask) => (mask & (1 << school)) != 0, -1);
        }
        tick.target = other.combatGuid;
        tick.sequence = lore.nextGameplaySequence();
        caster.map.holdCasterReplica(caster.guid, other.node, cast(uint) area.amplitude + 5_000);
        lore.cluster.sendAreaDamage(other.node, tick);
    }
}

/// Apply a ground aura on entry, preserving each target's periodic timer across overlapping areas of this caster.
private void updateGroundAuraOccupants(ref Caster caster, const(PersistentArea)[] areas, size_t index,
    ref PersistentArea area, int diff)
{
    import std.algorithm.comparison : min;

    area.left -= diff;
    bool[ulong] present;
    if (area.left > 0)
    {
        const at = area.spot.position, r = area.spot.radius;
        void observe(UnitRef unit)
        {
            if (!unit.alive || !withinGroundArea(unit.position, at, r) || !caster.hostileTo(unit))
                return;
            present[unit.combatGuid] = true;
            if (auto aura = unit.auraSet.find(area.spell.id, caster.guid))
            {
                if (aura.duration < area.left)
                    aura.duration = area.left;
                return;
            }
            refreshGroundAura(unit, area.spell, area.effect, caster.guid, caster.level, area.left,
                areaAuraValues(caster, area), Yes.ticksOnTarget);
        }
        foreach (unit; caster.map.playersNear(at, r))
            observe(unit);
        foreach (creature; caster.map.creaturesNear(at, r))
            if (creature.guid != caster.guid && creature.ai !is null)
                observe(caster.map.unitOf(creature));
        if (caster.lore.cluster.sendAreaDamage !is null && (area.timer -= diff) <= 0)
        {
            enum remoteUpdateMs = 100;
            area.timer = remoteUpdateMs;
            const grace = remoteUpdateMs + 2 * cast(int) caster.lore.settings.updateIntervalMs;
            tickReplicas(caster, area, hurts: false, damage: 0, holdMs: min(area.left, grace));
        }
    }
    foreach (guid; area.holding.byKey)
    {
        if (guid in present)
            continue;
        auto unit = caster.map.unit(guid);
        bool covered;
        if (unit.alive)
            foreach (other, ref patch; areas)
                if (other != index && patch.left > 0 && patch.spell is area.spell
                    && withinGroundArea(unit.position, patch.spot.position, patch.spot.radius))
                {
                    covered = true;
                    break;
                }
        if (!covered)
            loseAreaAura(caster, guid, area.spell);
    }
    area.holding = present;
}

/// The spots' ticks and ends.
void updatePersistentAreas(ref Caster caster, ref PersistentArea[] areas, int diff)
{
    import std.algorithm.comparison : min;
    import dmangos.world.combat.unit : Blow, dealDamage, UnitKind;

    auto map = caster.map;
    const clustered = caster.lore.cluster.sendAreaDamage !is null;
    foreach_reverse (k, ref area; areas)
    {
        if (area.ticksOnTarget)
        {
            updateGroundAuraOccupants(caster, areas, k, area, diff);
            if (area.left <= 0)
            {
                map.removeObject(area.spot.guid);
                areas = areas[0 .. k] ~ areas[k + 1 .. $];
            }
            continue;
        }
        area.timer -= min(diff, area.left);
        area.left -= diff;
        while (area.timer <= 0)
        {
            area.timer += area.amplitude;
            const r = area.spot.radius;
            const at = area.spot.position;
            // Damage over time hurts; another aura (Flare's, a slow) is on those inside for what the area has
            // left, until they leave it.
            const hurts = damagingGroundEffect(*area.spell, area.effect);
            const damage = hurts ? areaTick(caster, area) : 0;
            // Renewal tolerates two world updates of delivery jitter. Expiry bounds the aura even
            // if the victim moves to a node outside the caster's view, or the caster vanishes.
            const grace = 2 * cast(long) caster.lore.settings.updateIntervalMs;
            const holdMs = clustered ? cast(int) min(area.left, area.amplitude + grace)
                : area.left > area.amplitude ? area.left : area.amplitude;
            bool[ulong] inArea;
            void reach(UnitRef unit)
            {
                if (!unit.alive || !withinGroundArea(unit.position, at, r) || !caster.hostileTo(unit))
                    return;
                if (hurts)
                {
                    import dmangos.world.spells.auras : hiddenTargetDebuff;

                    if (hiddenTargetDebuff(*area.spell))
                    {
                        if (!admitGroundDamage(unit, area.spell, caster.guid, caster.level, holdMs > 0 ? holdMs : 1))
                            return;
                        area.holding[unit.combatGuid] = true;
                        inArea[unit.combatGuid] = true;
                    }
                    hitGroundTarget(caster, area.spell, unit, damage);
                    return;
                }
                const guid = unit.combatGuid;
                inArea[guid] = true;
                if (clustered)
                {
                    area.holding[guid] = true;
                    if (refreshGroundAura(unit, area.spell, area.effect, caster.guid, caster.level, holdMs,
                        areaAuraValues(caster, area)) && unit.kind == UnitKind.creature)
                    {
                        groundAuraLanded(caster, area.spell, area.effect, guid, areaAuraValues(caster, area));
                        caster.enteredCombat(0);
                        dealDamage(caster.unit, unit, 0, Blow.spell());
                    }
                    return;
                }
                if (guid in area.holding)
                    return;
                area.holding[guid] = true;
                auto aura = makeGroundAura(area.spell, area.effect, caster.guid, caster.level, holdMs,
                    areaAuraValues(caster, area));
                final switch (unit.kind)
                {
                case UnitKind.none:
                    break;
                case UnitKind.creature:
                    bool isNew;
                    unit.creature.receiveAura(aura, isNew);
                    map.flushObjectChanges(unit.creature);
                    if (isNew) // an attack: it fights back
                    {
                        groundAuraLanded(caster, area.spell, area.effect, guid, areaAuraValues(caster, area));
                        caster.enteredCombat(0);
                        dealDamage(caster.unit, unit, 0, Blow.spell());
                    }
                    break;
                case UnitKind.player:
                    unit.session.auras.add(aura);
                    break;
                }
            }
            foreach (creature; map.creaturesNear(at, r))
                if (creature.guid != caster.guid && creature.ai !is null)
                    reach(map.unitOf(creature));
            foreach (u; map.playersNear(at, r)) // players it may fight (a duel's opponent, world PvP, a creature's foes)
                reach(u);
            if (clustered)
                tickReplicas(caster, area, hurts, damage, holdMs);
            foreach (guid; area.holding.keys) // those who left it lose it
                if (guid !in inArea)
                {
                    loseAreaAura(caster, guid, area.spell);
                    area.holding.remove(guid);
                }
        }
        if (area.left <= 0)
        {
            foreach (guid; area.holding.keys)
                loseAreaAura(caster, guid, area.spell);
            map.removeObject(area.spot.guid);
            areas = areas[0 .. k] ~ areas[k + 1 .. $];
        }
    }
}

/// `guid` loses `caster`'s aura of the persistent area of `spell`.
private void loseAreaAura(ref Caster caster, ulong guid, const(SpellInfo)* spell)
{
    import dmangos.world.combat.unit : UnitKind;

    auto unit = caster.map.unit(guid);
    final switch (unit.kind)
    {
    case UnitKind.none:
        return;
    case UnitKind.creature:
        if (auto aura = unit.creature.auras.find(spell.id, caster.guid))
        {
            unit.creature.loseAura(aura);
            caster.map.flushCreature(unit.creature);
        }
        return;
    case UnitKind.player:
        if (auto aura = unit.session.state.auras.find(spell.id, caster.guid))
            unit.session.auras.removeAura(aura);
        return;
    }
}

/// Every spot of `areas` goes (its caster left, died, or stopped channelling them: `spell`, if not null).
void endPersistentAreas(ref Caster caster, ref PersistentArea[] areas, const(SpellInfo)* spell = null)
{
    foreach_reverse (k, ref area; areas)
        if (spell is null || area.spell is spell)
        {
            foreach (guid; area.holding.keys)
                loseAreaAura(caster, guid, area.spell);
            caster.map.removeObject(area.spot.guid);
            areas = areas[0 .. k] ~ areas[k + 1 .. $];
        }
}

/// A ground channel keeps its tick count when its victim changes owners, including a tick already on the wire.
unittest
{
    import core.time : MonoTime, msecs;
    import std.format : format;
    import dmangos.bytes : ByteWriter, floatBits;
    import dmangos.cluster.protocol : AreaDamage, decode;
    import dmangos.dbc : buildDbc;
    import dmangos.serialization : serialize;
    import dmangos.world.data.clientdata : chrRacesFormat, factionTemplateFormat, spellDurationFormat, spellRadiusFormat;
    import dmangos.grid : cellKeyAt;
    import dmangos.world.session.inworld : ArrivalAction;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.character.playercreate : NewSpell;
    import dmangos.world.cluster.replication : encodePlayerState;
    import dmangos.world.spells.casting : TargetFlags;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.spells.ids : AuraType, ImplicitTarget, SpellEffect;
    import dmangos.world.tests.testclient;
    import dmangos.protocol.updatefields : UNIT_CHANNEL_SPELL, UNIT_FIELD_HEALTH, UNIT_FIELD_MAXHEALTH;

    auto db = newDatabase();
    auto oldOwner = newCreationContext(db), casterNode = newCreationContext(db);
    auto relay = new TestPlayerRelay(oldOwner, casterNode);
    auto now = MonoTime.currTime;
    oldOwner.clock = casterNode.clock = () => now;
    enum uint rain = 95710, slow = 95711, amplitude = 1000, duration = 5000;
    uint[chrRacesFormat.length] human, orc;
    human[0] = raceHuman;
    human[2] = human[8] = 7;
    orc[0] = raceOrc;
    orc[2] = orc[8] = 1;
    foreach (node; [oldOwner, casterNode])
    {
        node.editClientData.races = typeof(node.editClientData.races).parse(buildDbc(chrRacesFormat, [human[], orc[]]), "ChrRaces.dbc");
        node.editClientData.factionTemplates = typeof(node.editClientData.factionTemplates).parse(buildDbc(factionTemplateFormat,
            [[7u, 1, 0, 2, 2, 4, 0, 0, 0, 0, 0, 0, 0, 0], [1u, 2, 0, 4, 4, 2, 0, 0, 0, 0, 0, 0, 0, 0]]),
            "FactionTemplate.dbc");
        node.editClientData.spellRadii = typeof(node.editClientData.spellRadii).parse(buildDbc(spellRadiusFormat,
            [[1u, floatBits(12), 0, 0]]), "SpellRadius.dbc");
        node.editClientData.spellDurations = typeof(node.editClientData.spellDurations).parse(buildDbc(spellDurationFormat,
            [[1u, duration, 0, duration]]), "SpellDuration.dbc");
        auto damage = testSpell(rain, SpellEffect.persistentAreaAura, ImplicitTarget.caster, 10);
        damage.attributesEx |= 0x04; // channeled
        damage.casting.school = 1; // holy here so resistance cannot make tick counts ambiguous
        damage.casting.durationIndex = 1;
        damage.casting.radiusIndex[0] = 1;
        damage.casting.amplitude[0] = amplitude;
        damage.casting.applyAuraName[0] = AuraType.periodicDamage;
        node.worldData.spells.byId[rain] = damage;
        auto chill = damage;
        chill.id = slow;
        chill.basePoints[0] = -41;
        chill.casting.applyAuraName[0] = AuraType.modDecreaseSpeed;
        chill.casting.stackAmount = 3;
        node.worldData.spells.byId[slow] = chill;
    }
    const center = Position(100, 100, 40);
    const inside = Position(105, 100, 40), outside = Position(120, 100, 40);
    auto caster = loggedIn(casterNode, db, 7, "Anduin", center, characterLevel: 20, setup: (ref c) {
        c.spells = [NewSpell(rain, true), NewSpell(slow, true)];
    });
    auto target = loggedIn(oldOwner, db, 8, "Thrall", inside, race: raceOrc, characterLevel: 20);
    auto victim = cast(PlayerState) target.session.state;
    const startingHealth = victim.values.maxHealth;
    victim.values.setHealth(startingHealth);
    target.write(Opcode.CMSG_TOGGLE_PVP, [ubyte(1)]);
    auto source = cast(PlayerState) caster.session.state;
    oldOwner.map(0).replicaCreated(casterNode.nodeId, cellKeyAt(center.x, center.y), source.guid,
        encodePlayerState(source, 0));
    casterNode.map(0).replicaCreated(oldOwner.nodeId, cellKeyAt(inside.x, inside.y), victim.guid,
        encodePlayerState(victim, 0));

    AreaDamage[] requests, replies;
    AreaDamage throughWire(const ref AreaDamage tick)
    {
        ByteWriter payload;
        serialize(payload, tick);
        return decode!AreaDamage(payload.data);
    }
    casterNode.cluster.sendAreaDamage = (ushort peer, const ref AreaDamage message) {
        assert(peer == oldOwner.nodeId && message.groundTick && !message.reply);
        requests ~= throughWire(message);
        return true;
    };
    oldOwner.cluster.sendAreaDamage = (ushort peer, const ref AreaDamage message) {
        assert(peer == casterNode.nodeId && message.groundTick && message.reply);
        replies ~= throughWire(message);
        return true;
    };
    void castGround(uint spell)
    {
        ByteWriter w;
        w.put(spell);
        SpellTargets(TargetFlags.self, 0).write(w);
        caster.write(Opcode.CMSG_CAST_SPELL, w.data);
        assert(source.values.get!UNIT_CHANNEL_SPELL == spell);
    }
    void tick()
    {
        now += amplitude.msecs;
        caster.session.update(amplitude.msecs);
    }
    void cancelGround(uint spell)
    {
        ByteWriter w;
        w.put(spell);
        caster.write(Opcode.CMSG_CANCEL_CHANNELLING, w.data);
    }
    castGround(slow);
    tick();
    assert(requests.length == 1);
    oldOwner.remoteSpells.areaDamageArrived(casterNode.nodeId, requests[$ - 1]);
    auto aura = victim.auras.find(slow);
    assert(aura !is null, format!"the remote aura landed: %s"(requests[$ - 1]));
    assert(aura.amount[0] < 0 && aura.stacks == 1, format!"slow amount %s, stack count %s"(aura.amount[0], aura.stacks));
    tick();
    oldOwner.remoteSpells.areaDamageArrived(casterNode.nodeId, requests[$ - 1]);
    assert(victim.auras.find(slow) is aura && aura.stacks == 1, "renewal keeps the same aura and stack count");
    victim.movement.position = outside;
    tick();
    oldOwner.remoteSpells.areaDamageArrived(casterNode.nodeId, requests[$ - 1]); // the caster still sees the older position
    target.session.update((amplitude + 200).msecs);
    assert(victim.auras.find(slow) is null, "a departed target is never renewed");
    cancelGround(slow);
    victim.movement.position = inside;
    requests = null;

    castGround(rain);
    tick();
    assert(requests.length == 1);
    foreach (_; 0 .. 2)
        oldOwner.remoteSpells.areaDamageArrived(casterNode.nodeId, requests[0]);
    assert(victim.values.health == startingHealth - 10 && replies.length == 1);
    casterNode.remoteSpells.areaDamageArrived(oldOwner.nodeId, replies[0]);

    tick();
    assert(requests.length == 2);
    // The in-memory database records progress writes separately from its login fixtures.
    db.loadable[8].health = startingHealth - 10;
    assert(target.session.character.actAtReplica(source.guid, ArrivalAction.init));
    assert(db.progressSaves[$ - 1].health == startingHealth - 10);
    assert(relay.remote !is null && relay.remote.state !is null);
    auto migrated = cast(PlayerState) relay.remote.state;
    assert(migrated.values.health == startingHealth - 10, "handoff keeps damage already applied");
    foreach (_; 0 .. 2)
        oldOwner.remoteSpells.areaDamageArrived(casterNode.nodeId, requests[1]);
    assert(replies.length == 2 && replies[1].redirectOwner == casterNode.nodeId);
    foreach (_; 0 .. 2)
        casterNode.remoteSpells.areaDamageArrived(oldOwner.nodeId, replies[1]);
    assert(migrated.values.health == startingHealth - 20, "the in-flight tick follows its victim exactly once");
    tick();
    assert(migrated.values.health == startingHealth - 30 && requests.length == 2, "the next tick is local only");
    cancelGround(rain);
    tick();
    assert(migrated.values.health == startingHealth - 30 && requests.length == 2, "cancelling stops ticking");
}

/// The aura of a persistent area fell on a creature that just came into it: its spell's script hears (`AuraApplied`).
private void groundAuraLanded(ref Caster caster, const(SpellInfo)* spell, size_t effect, ulong target,
    const int[3] values)
{
    import dmangos.scripting.api : AuraApplied, EntityRef;

    if (auto p = caster.character)
        p.scriptHooks.auraApplied(spell, effect, target, values[effect]);
    else if (caster.ai !is null)
        caster.ai.spellScriptEvent(spell, AuraApplied(EntityRef(caster.guid), EntityRef(target), cast(ubyte) effect,
            values[effect]));
}
