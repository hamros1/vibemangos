/// Select the creatures and game objects named by spell_script_target.
module dmangos.world.spells.scripttargets;

import std.typecons : Flag, No, Yes;

import std.algorithm.comparison : max;
import std.algorithm.searching : canFind;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.core.map : Map;
import dmangos.world.objects.gameobject : GameObjectAction;
import dmangos.world.core.map : Map, MapObject;
import dmangos.world.objects.movement : Position;
import dmangos.world.spells.casting : radius, range, SpellTargets, TargetFlags;
import dmangos.world.spells.damage : namedCreatureShape;
import dmangos.world.spells.ids : ImplicitTarget, SpellEffect;
import dmangos.world.spells : SpellInfo;
import dmangos.world.combat.unit : UnitRef;
import dmangos.world.data.worlddata : SpellScriptObject, SpellTarget, WorldData;

/// The unit an area spell spares: Intimidating Shout's selected enemy cowers, only the surrounding enemies flee.
package(dmangos.world) ulong excludedAreaTarget(uint spell, size_t effect, ulong primary) pure nothrow @nogc @safe
{
    import std.algorithm.comparison : among;

    enum uint intimidatingShout = 5246;
    enum uint seedExplosion = 27_285, seedExplosionRank2 = 47_833, seedExplosionRank3 = 47_834; // 3.3.5a's ranks
    // Intimidating Shout's fear spares its target; Seed of Corruption's explosion "all other enemies" (its tooltip)
    return (spell == intimidatingShout && effect != 0) || spell.among(seedExplosion, seedExplosionRank2, seedExplosionRank3)
        ? primary : 0;
}

/// Activate-object animation slots 0 through 3 are encoded as actions 1 through 4.
private enum uint firstObjectAnimation = 1, lastObjectAnimation = 4;

/// Onyxia's Eruption uses the disturb action to animate a crack in the floor.
package int namedGameObjectAnimation(const ref SpellInfo spell, size_t effect) pure nothrow @nogc @safe
{
    const action = spell.miscValue[effect];
    if (action >= firstObjectAnimation && action <= lastObjectAnimation)
        return cast(int)(action - firstObjectAnimation);
    enum uint eruption = 17731, disturb = 5;
    return spell.id == eruption && action == disturb ? 0 : -1;
}

package ImplicitTarget namedGameObjectShape(const ref SpellInfo spell, size_t effect) pure nothrow @nogc @safe
{
    import std.algorithm.comparison : among;

    if (effect >= spell.effect.length || spell.effect[effect] != SpellEffect.activateObject
        || (spell.casting.speed > 0 && namedGameObjectAnimation(spell, effect) < 0) || spell.isChannelled)
        return ImplicitTarget.none;
    const action = cast(GameObjectAction) spell.miscValue[effect];
    // Disturb sets off a trap (or uses a button); open uses a door, a button or a goober; despawn takes it away.
    if (namedGameObjectAnimation(spell, effect) < 0
        && !action.among(GameObjectAction.disturb, GameObjectAction.unlock, GameObjectAction.lock, GameObjectAction.open,
            GameObjectAction.openAndUnlock, GameObjectAction.close, GameObjectAction.destroy, GameObjectAction.rebuild,
            GameObjectAction.despawn, GameObjectAction.makeInert, GameObjectAction.closeAndLock))
        return ImplicitTarget.none;
    const a = spell.implicitTargetA[effect], b = spell.casting.implicitTargetB[effect];
    if (a == ImplicitTarget.gameobjectScriptNearCaster && b == ImplicitTarget.none)
        return a;
    if (a == ImplicitTarget.casterSource && b == ImplicitTarget.enumGameobjectsScriptAoeAtSrcLoc)
        return b;
    if ((a == ImplicitTarget.locationCasterDest || a == ImplicitTarget.database)
        && b == ImplicitTarget.enumGameobjectsScriptAoeAtDestLoc)
        return b;
    return ImplicitTarget.none;
}

/**
 * The shape of 3.3.5a's siege effects (`SPELL_EFFECT_WMO_DAMAGE`, `_WMO_REPAIR`, `_WMO_CHANGE`): the destructible
 * buildings around the caster or the spot it chose (3.3.5a Spell.dbc: an area of game objects, 51 or 52, in one of
 * the effect's targets); none for another effect.
 */
package ImplicitTarget buildingShape(const ref SpellInfo spell, size_t effect) pure nothrow @nogc @safe
{
    import std.algorithm.comparison : among;

    if (effect >= spell.effect.length || !spell.effect[effect].among(SpellEffect.gameObjectDamage,
        SpellEffect.gameObjectRepair, SpellEffect.gameObjectSetDestructionState))
        return ImplicitTarget.none;
    foreach (target; [spell.casting.implicitTargetB[effect], spell.implicitTargetA[effect]])
        if (target.among(ImplicitTarget.enumGameobjectsScriptAoeAtSrcLoc, ImplicitTarget.enumGameobjectsScriptAoeAtDestLoc))
            return target;
    return ImplicitTarget.none;
}

package bool namedGameObjectEntry(const(SpellScriptObject)[] entries, size_t effect, uint entry)
{
    foreach (ref row; entries)
        if (row.entry == entry && !(row.inverseEffectMask & (1U << effect)))
            return true;
    return false;
}

/// The destructible buildings within `reach` of `center` (measured by their models' boxes, `withinModel`), nearest
/// first, at most `maxTargets` (0: all); those of another node's region too if `acrossNodes`.
package ulong[] buildingsInArea(Map map, Position center, float reach, const ClientData client, bool acrossNodes,
    uint maxTargets)
{
    import std.algorithm.sorting : sort;
    import std.math : isFinite;
    import dmangos.world.cluster.replication : Replica;
    import dmangos.world.objects.buildings : buildingReaches;

    enum float largest = 60; // the half-width of the largest building's box (a keep's tower: 42 yards)
    MapObject[] found;
    if (!isFinite(reach) || reach <= 0 || client is null)
        return null;
    foreach (object; map.objectsNear(center, reach + largest))
    {
        if ((acrossNodes || (cast(Replica) object) is null)
            && buildingReaches(object.fields, object.position, client, center, reach))
            found ~= object;
    }
    found.sort!((a, b) {
        const left = distanceSquared(center, a.position), right = distanceSquared(center, b.position);
        return left < right || (left == right && a.guid < b.guid);
    });
    if (maxTargets && found.length > maxTargets)
        found = found[0 .. maxTargets];
    ulong[] targets;
    foreach (object; found)
        targets ~= object.guid;
    return targets;
}

package(dmangos.world) MapObject nearestNamedGameObject(Map map, Position center, float reach, size_t effect,
    const(SpellScriptObject)[] entries, bool acrossNodes, scope bool delegate(ulong) visible = null)
{
    import std.math : isFinite;
    import dmangos.world.cluster.replication : Replica;
    import dmangos.world.objects.updatefields : OBJECT_FIELD_ENTRY, TypeId;

    MapObject nearest;
    if (!entries.length || !isFinite(reach) || reach <= 0)
        return nearest;
    float best = reach ^^ 2;
    foreach (object; map.objectsNear(center, reach))
    {
        if (object.fields.type != TypeId.gameObject || (!acrossNodes && (cast(Replica) object) !is null)
            || !namedGameObjectEntry(entries, effect, object.fields.get!OBJECT_FIELD_ENTRY)
            || (visible !is null && !visible(object.guid)))
            continue;
        const squared = distanceSquared(center, object.position);
        if (squared < best || (squared == best && (nearest is null || object.guid < nearest.guid)))
        {
            best = squared;
            nearest = object;
        }
    }
    return nearest;
}

package ulong[] namedGameObjectsInArea(Map map, Position center, float reach, size_t effect,
    const(SpellScriptObject)[] entries, bool acrossNodes, uint maxTargets, scope bool delegate(ulong) visible = null)
{
    import std.algorithm.sorting : sort;
    import std.math : isFinite;
    import dmangos.world.cluster.replication : Replica;
    import dmangos.world.objects.updatefields : OBJECT_FIELD_ENTRY, TypeId;

    ulong[] targets;
    if (!entries.length || !isFinite(reach) || reach <= 0)
        return targets;
    MapObject[] found;
    foreach (object; map.objectsNear(center, reach))
        if (object.fields.type == TypeId.gameObject && (acrossNodes || (cast(Replica) object) is null)
            && namedGameObjectEntry(entries, effect, object.fields.get!OBJECT_FIELD_ENTRY)
            && (visible is null || visible(object.guid))
            && distanceSquared(center, object.position) <= reach ^^ 2)
            found ~= object;
    if (maxTargets && found.length > maxTargets)
    {
        found.sort!((a, b) {
            const left = distanceSquared(center, a.position), right = distanceSquared(center, b.position);
            return left < right || (left == right && a.guid < b.guid);
        });
        found = found[0 .. maxTargets];
    }
    foreach (object; found)
        targets ~= object.guid;
    return targets;
}

package(dmangos.world) float namedCreatureRange(const ref SpellInfo spell, const ClientData client)
{
    return max(5.0f, range(spell, client)[1]);
}

/// A nearest target uses the spell's range, an area uses the effect's radius.
package(dmangos.world) float namedCreatureRadius(const ref SpellInfo spell, size_t effect, const ClientData client)
{
    return namedCreatureShape(spell, effect) == ImplicitTarget.unitScriptNearCaster
        ? namedCreatureRange(spell, client) : radius(spell, effect, client);
}

/// The center of a named area, including any destination specified by the spell or its cast.
package(dmangos.world) bool namedCreatureCenter(const ref SpellInfo spell, size_t effect, const ClientData client, uint map,
    Position caster, const(SpellTarget)* database, const(SpellTargets)* targets, out Position center)
{
    center = caster;
    if (namedCreatureShape(spell, effect) != ImplicitTarget.enumUnitsScriptAoeAtDestLoc)
        return true;
    if (spell.implicitTargetA[effect] == ImplicitTarget.database)
    {
        if (database is null || database.map != map)
            return false;
        center = database.at;
    }
    else if (targets !is null && targets.mask & TargetFlags.destLocation)
    {
        center = Position(targets.dest[0], targets.dest[1], targets.dest[2], caster.orientation);
        const dist = distanceSquared(center, caster);
        const reach = range(spell, client);
        if (!(dist >= reach[0] ^^ 2 && dist <= reach[1] ^^ 2))
            return false;
    }
    return client.isValidMapCoord(map, center.x, center.y, center.z, center.orientation);
}

/// A creature's spell script can select nearby targets for an effect resolved on this node.
package(dmangos.world) ulong[] localScriptDestinationTargets(Map map, Position caster, const ClientData client,
    const WorldData data, const ref SpellInfo spell, size_t effect, const SpellTargets aim, const(uint)[] entries,
    bool scripted)
{
    const shape = namedCreatureShape(spell, effect);
    if ((!entries.length && !scripted) || shape != ImplicitTarget.enumUnitsScriptAoeAtDestLoc)
        return null;
    const database = spell.id in data.spellTargets;
    const usesAim = spell.implicitTargetA[effect] != ImplicitTarget.locationCasterDest;
    Position center;
    if (!namedCreatureCenter(spell, effect, client, map.id, caster, database, usesAim ? &aim : null, center))
        return null;
    const reach = radius(spell, effect, client);
    const dead = data.spellScriptDeadTargets.get(spell.id, null);
    ulong[] reached;
    if (!entries.length)
    {
        foreach (unit; map.playersNear(center, reach))
            if (unit.alive)
                reached ~= unit.combatGuid;
        foreach (unit; map.creaturesNear(center, reach))
            if (unit.alive)
                reached ~= unit.guid;
        return reached;
    }
    foreach (unit; namedCreaturesInArea(map, center, reach, entries, acrossNodes: false,
        maxTargets: spell.casting.maxAffectedTargets, shape: shape, cone: 0, dead: dead))
        reached ~= unit.combatGuid;
    return reached;
}

/**
 * How wide spell `spell`'s cone is, in degrees (`spell_cone`, by its first rank; negative: behind the caster): every
 * cone a spell targets, a player's (Cone of Cold) or a creature's (a breath), is this wide. Classic's default is a
 * 60-degree cone in front.
 */
package(dmangos.world) int spellCone(const WorldData data, uint spell)
{
    if (data is null)
        return 60;
    const rank = spell in data.spells.chains;
    const degrees = data.spellConeDegrees.get(rank is null || !rank.first ? spell : rank.first, 60);
    return degrees >= -360 && degrees <= 360 ? degrees : 60;
}

/// Whether `target` is in the cone of `degrees` (`spellCone`) the caster at `origin` faces.
package(dmangos.world) bool inSpellCone(Position origin, Position target, int degrees)
{
    import std.math : PI;
    import dmangos.world.combat : hasInArc;

    if (!origin.isFinite)
        return false;
    if (degrees < 0)
    {
        origin.orientation += PI;
        degrees = -degrees;
    }
    return degrees >= 360 || hasInArc(origin, target, degrees * PI / 180);
}

/// The template used to select and validate a named creature.
package(dmangos.world) uint namedCreatureEntry(UnitRef candidate)
{
    import dmangos.world.objects.updatefields : OBJECT_FIELD_ENTRY;

    return candidate.replica is null ? candidate.creature.spawn.entry : candidate.replica.fields.get!OBJECT_FIELD_ENTRY;
}

/// Select across the caster's owned and observed creatures, sharing any target limit between them.
package(dmangos.world) UnitRef[] namedCreaturesInArea(Map map, Position center, float reach, const(uint)[] entries,
    bool acrossNodes, uint maxTargets, ImplicitTarget shape, int cone, scope bool delegate(ulong) visible = null,
    const(bool[uint]) dead = null)
{
    import std.algorithm.sorting : sort;

    UnitRef[] targets;
    visitNamedCreatures(map, center, reach, entries, dead, 0, acrossNodes, (UnitRef candidate, float) {
        if ((visible is null || visible(candidate.combatGuid))
            && (shape != ImplicitTarget.enumUnitsScriptInCone60 || inSpellCone(center, candidate.position, cone)))
            targets ~= candidate;
    });
    if (maxTargets && targets.length > maxTargets)
    {
        targets.sort!((a, b) {
            const left = distanceSquared(a.position, center), right = distanceSquared(b.position, center);
            return left < right || (left == right && a.combatGuid < b.combatGuid);
        });
        targets = targets[0 .. maxTargets];
    }
    return targets;
}

/// Compare owned and observed creatures by distance, with a stable tie break.
package(dmangos.world) UnitRef nearestNamedCreature(Map map, Position center, float reach, const(uint)[] entries,
    ulong caster, bool acrossNodes, scope bool delegate(ulong) visible = null, const(bool[uint]) dead = null)
{
    UnitRef nearest;
    float best = reach ^^ 2;
    visitNamedCreatures(map, center, reach, entries, dead, caster, acrossNodes, (UnitRef candidate, float dist) {
        if ((visible is null || visible(candidate.combatGuid))
            && (dist < best || (dist == best && (!nearest || candidate.combatGuid < nearest.combatGuid))))
        {
            best = dist;
            nearest = candidate;
        }
    });
    return nearest;
}

/// The caster's own target, when it is a living creature of `entries` within `reach` of `center` (CMaNGOS's
/// `CheckScriptTargeting`: Karazhan's chess status bar lights each side stalker in turn); else the nearest of them.
package(dmangos.world) UnitRef namedNearCaster(Map map, ulong target, ulong caster, Position center, float reach,
    const(uint)[] entries, bool acrossNodes, const(bool[uint]) dead = null)
{
    import dmangos.world.combat.unit : UnitKind;

    if (target && target != caster && map !is null)
        if (auto own = map.unit(target))
            if (own.kind == UnitKind.creature && own.alive && entries.canFind(namedCreatureEntry(own))
                && own.position.distanceSq(center) <= reach ^^ 2)
                return own;
    return nearestNamedCreature(map, center, reach, entries, caster, acrossNodes, null, dead);
}

private float distanceSquared(Position a, Position b)
{
    return a.distanceSq(b);
}

/// The creatures of `entries` within `reach` of `center`: living ones, but dead ones of the entries in `dead` (a spell
/// meant for a corpse, `spell_script_target` type 2).
private void visitNamedCreatures(Map map, Position center, float reach, const(uint)[] entries, const(bool[uint]) dead,
    ulong exclude, bool acrossNodes, scope void delegate(UnitRef, float) visit)
{
    import std.math : isFinite;
    import dmangos.world.cluster.replication : Replica;
    import dmangos.world.objects.updatefields : OBJECT_FIELD_ENTRY, TypeId;

    if (!entries.length || !isFinite(reach) || reach <= 0)
        return;
    const limit = reach ^^ 2;
    void consider(UnitRef candidate, uint entry)
    {
        if (candidate.combatGuid == exclude || !entries.canFind(entry) || candidate.alive == ((entry in dead) !is null))
            return;
        const dist = distanceSquared(candidate.position, center);
        if (dist <= limit)
            visit(candidate, dist);
    }
    foreach (creature; map.creaturesNear(center, reach))
        consider(map.unitOf(creature), creature.spawn.entry);
    if (acrossNodes)
        if (map !is null)
            foreach (object; map.objectsNear(center, reach))
                if (auto copy = cast(Replica) object)
                    if (copy.fields.type == TypeId.unit)
                        consider(UnitRef.observed(copy, map), copy.fields.get!OBJECT_FIELD_ENTRY);
}

/// How far `creature`'s body reaches towards an area: its combat reach; nothing for a player's pet, guardian or totem.
private float bodyOf(C)(const C creature)
{
    const fighter = creature.fighter;
    return fighter.playerControlled ? 0 : fighter.combatReach;
}

/// The creatures within `reach` of `center` that spell `spell` names (`named`: living, or dead where its row says so); every
/// unit there if it names none.
package(dmangos.world) ulong[] namedOrAll(Map map, Position center, float reach, const(uint)[] named,
    const WorldData data, uint spell)
{
    const dead = data.spellScriptDeadTargets.get(spell, null);
    ulong[] found;
    foreach (other; map.creaturesNear(center, reach))
        if (!named.length || (named.canFind(other.spawn.entry) && other.alive == !(other.spawn.entry in dead)))
            found ~= other.guid;
    if (!named.length)
        foreach (other; map.playersNear(center, reach))
            found ~= other.combatGuid;
    return found;
}

/**
 * The units of an area, any caster's: the players and then the creatures on `map` within `r` yards of `center` (and,
 * for a cone, in the cone of `coneDegrees` the caster at `coneFrom` faces), not `excluded`, that `takes` (who the
 * caster's spell is for: its enemies, its friends). The caller limits them (`mostAffected`). A creature no player owns is
 * reached at the edge of its body, a player at its middle (VMaNGOS's measure on Classic: an area reaches further to a
 * creature than to a player).
 */
package(dmangos.world) ulong[] unitsInArea(Map map, Position center, float r, bool cone, int coneDegrees, Position coneFrom,
    ulong excluded, scope bool delegate(UnitRef) takes)
{
    enum float widest = 20; // (no creature's combat reach is looked for beyond it)
    bool inside(Position p, float body_ = 0)
    {
        return p.distanceSq(center) <= (r + body_) ^^ 2
            && (!cone || inSpellCone(coneFrom, p, coneDegrees));
    }
    ulong[] found;
    foreach (unit; map.playersNear(center, r))
        if (unit.combatGuid != excluded && inside(unit.position) && takes(unit))
            found ~= unit.combatGuid;
    foreach (creature; map.creaturesNear(center, r + widest))
        if (creature.guid != excluded && inside(creature.position, bodyOf(creature)) && takes(map.unitOf(creature)))
            found ~= creature.guid;
    return found;
}

/**
 * A chained spell's targets from `first` (Chain Lightning, Chain Heal), any caster's: `first`, then up to `count`
 * more, each the nearest unit within the jump's reach (`spellJumpRadius`) of the one before that `takes` and that
 * was not struck yet, or (`mostHurt`: a heal's chain) the most hurt such unit. Here only: another node's units are
 * the player's chain's own to reach.
 */
package(dmangos.world) ulong[] chainFrom(Map map, ulong first, uint count, bool mostHurt, scope bool delegate(UnitRef) takes)
{
    import dmangos.world.spells.damage : spellJumpRadius;
    import dmangos.world.objects.updatefields : UNIT_FIELD_HEALTH, UNIT_FIELD_MAXHEALTH;

    auto start = map.unit(first);
    if (!start)
        return null;
    ulong[] chain = [first];
    bool[ulong] taken = [first: true];
    auto at = start.position;
    foreach (_; 0 .. count)
    {
        ulong next;
        Position nextAt;
        float nearest = spellJumpRadius ^^ 2;
        uint mostMissing;
        void consider(UnitRef u)
        {
            const p = u.position;
            const d = p.distanceSq(at);
            if (d > spellJumpRadius ^^ 2 || u.combatGuid in taken || !takes(u))
                return;
            if (mostHurt)
            {
                const f = u.fields;
                const missing = f.maxHealth - f.health;
                if (missing <= mostMissing)
                    return;
                mostMissing = missing;
            }
            else if (d > nearest)
                return;
            else
                nearest = d;
            next = u.combatGuid;
            nextAt = p;
        }
        foreach (unit; map.playersNear(at, spellJumpRadius))
            consider(unit);
        foreach (creature; map.creaturesNear(at, spellJumpRadius))
            consider(map.unitOf(creature));
        if (!next)
            break;
        chain ~= next;
        taken[next] = true;
        at = nextAt;
    }
    return chain;
}

/**
 * At most `most` of an area's targets `found` (the spell's `MaxAffectedTargets`: "up to 5 total nearby enemies",
 * Thunder Clap's "up to 4 targets"; 0: no limit), any caster's: the one aimed at (`aimed`) among them, then the
 * nearest to `center`, the same for each of its effects.
 */
package(dmangos.world) ulong[] mostAffected(Map map, ulong[] found, uint most, ulong aimed, Position center)
{
    import std.algorithm.sorting : sort;

    if (!most || found.length <= most)
        return found;
    double away(ulong guid)
    {
        if (guid == aimed)
            return -1;
        const u = map.unit(guid);
        const object = u ? null : map.findObject(guid);
        if (!u && object is null)
            return double.infinity;
        const p = u ? u.position : object.position;
        return p.distanceSq(center);
    }
    found.sort!((x, y) => away(x) < away(y) || (away(x) == away(y) && x < y));
    return found[0 .. most];
}
