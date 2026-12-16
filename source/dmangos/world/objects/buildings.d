/**
 * 3.3.5a's destructible buildings (game object type 33: a siege's walls, towers and gates).
 *
 * A building takes hits: its template's data 0 while intact and data 5 while damaged, their sum its health. Below
 * the damaged hits it is damaged, at none destroyed; mended to whole it is intact again, and it may be rebuilt
 * whole. Each state shows its own model (`DestructibleModelData.dbc`, data 18: columns 3, 7 and 11, the damaged,
 * destroyed and rebuilding WMOs; the intact one is the template's), and the client's flags say damaged (0x200) or
 * destroyed (0x400); its health bar is `GAMEOBJECT_ANIMPROGRESS`, 255 whole. Each change of state sets off the
 * template's event (data 9 damaged, 14 destroyed, 19 rebuilding). A destroyed building no longer blocks the way.
 * The hits come from spells: `SPELL_EFFECT_WMO_DAMAGE` (87), `_WMO_REPAIR` (88) and `_WMO_CHANGE` (89, to the state
 * its misc value names), at the buildings in an area (`TARGET_GAMEOBJECT_DEST_AREA`, 52; 3.3.5a Spell.dbc: the
 * siege vehicles' Ram, Boulder, Cannon and the like). The layouts are TrinityCore 3.3.5's `GameObjectTemplate::
 * building` (facts), checked against the data: Wintergrasp's walls take 50,000 and 50,000 hits, model 31.
 */
module dmangos.world.objects.buildings;

import dmangos.world.data.clientdata : ClientData, GameObjectDisplayEntry;
import dmangos.world.objects.gameobject : GameObject, GameObjectType;
import dmangos.world.objects : UpdateValues;
import dmangos.world.objects.movement : Position;
import dmangos.world.objects.updatefields;

/// A building's state.
enum BuildingState : ubyte
{
    intact,
    damaged,
    destroyed,
    rebuilding,
}

/// The client's game object flags for a damaged and a destroyed building.
enum uint goFlagDamaged = 0x200, goFlagDestroyed = 0x400;

/// `GO_FLAG_NOT_SELECTABLE`: the client will not let it be clicked.
enum uint goFlagNotSelectable = 0x10;

/// `object` may be clicked (its flag cleared), or not. Whether that changed it.
bool setSelectable(GameObject object, bool selectable)
{
    const flags = object.values.get!GAMEOBJECT_FLAGS;
    const want = selectable ? flags & ~goFlagNotSelectable : flags | goFlagNotSelectable;
    if (want == flags)
        return false;
    object.values.set!GAMEOBJECT_FLAGS(want);
    return true;
}

/// What a building's template says (its data).
struct BuildingRules
{
    uint intactHits, damagedHits;
    uint damagedEvent, destroyedEvent, rebuildingEvent;
    uint model; /// `DestructibleModelData.dbc`

    /// Its health whole.
    uint health() const pure nothrow @nogc @safe
    {
        return intactHits + damagedHits;
    }

    /// The state `health` puts it in, from `was` (whole again: intact; between, as it was unless it falls below the
    /// damaged hits).
    BuildingState stateAt(uint health, BuildingState was) const pure nothrow @nogc @safe
    {
        if (health == 0)
            return BuildingState.destroyed;
        if (health <= damagedHits)
            return BuildingState.damaged;
        if (health >= this.health)
            return BuildingState.intact;
        return was == BuildingState.destroyed ? BuildingState.damaged : was;
    }

    /// The event its new state `state` sets off (0: none).
    uint eventOf(BuildingState state) const pure nothrow @nogc @safe
    {
        final switch (state)
        {
        case BuildingState.intact: return 0;
        case BuildingState.damaged: return damagedEvent;
        case BuildingState.destroyed: return destroyedEvent;
        case BuildingState.rebuilding: return rebuildingEvent;
        }
    }
}

/// Whether the object of `fields` at `at` is a destructible building that `center` is within `reach` of (by its
/// model's box, or its place if it has none).
bool buildingReaches(const ref UpdateValues fields, Position at, const ClientData client, Position center, float reach)
{
    if (fields.type != TypeId.gameObject || fields.get!GAMEOBJECT_TYPE_ID != GameObjectType.destructibleBuilding)
        return false;
    const box = client.gameObjectDisplays.lookup(fields.get!GAMEOBJECT_DISPLAYID);
    const scale = fields.get!OBJECT_FIELD_SCALE_X;
    if (box is null)
        return (at.x - center.x) ^^ 2 + (at.y - center.y) ^^ 2 + (at.z - center.z) ^^ 2 <= reach ^^ 2;
    return withinModel(*box, at, scale > 0 ? scale : 1, center, reach);
}

/// `object`'s rules, if it is a building.
bool buildingRules(const GameObject object, out BuildingRules rules)
{
    if (object.type != GameObjectType.destructibleBuilding)
        return false;
    const data = object.template_.data;
    rules = BuildingRules(data[0], data[5], data[9], data[14], data[19], data[18]);
    return true;
}

/**
 * Whether `point` is within `reach` of the model `box` of an object at `at` (turned by its orientation, grown by
 * `scale`): the client's `CGGameObject_C_TypeBase::CheckRange` (3.3.5a decomp), and how far a siege's blow reaches a
 * wall thirty yards long.
 */
bool withinModel(const ref GameObjectDisplayEntry box, Position at, float scale, Position point, float reach)
    pure nothrow @nogc @safe
{
    import std.math : cos, sin;

    const dx = point.x - at.x, dy = point.y - at.y, o = at.orientation;
    const float[3] local = [dx * cos(o) + dy * sin(o), -dx * sin(o) + dy * cos(o), point.z - at.z];
    foreach (k; 0 .. 3)
        if (local[k] < box.boxMin[k] * scale - reach || local[k] > box.boxMax[k] * scale + reach)
            return false;
    return true;
}

/**
 * `change` to `object`'s health (less than 0: damage; more: repair): its bar, and if that moves it to another state,
 * the state (its model and flags). The event that state sets off, or 0; `changed`: whether the state changed.
 * Nothing for a building already destroyed (damage) or one not a building.
 */
uint hitBuilding(GameObject object, int change, const ClientData client, out bool changed)
{
    BuildingRules rules;
    if (!buildingRules(object, rules) || !rules.health || change == 0 || (change < 0 && object.buildingHealth == 0))
        return 0;
    const health = cast(long) object.buildingHealth + change;
    object.buildingHealth = health <= 0 ? 0 : health >= rules.health ? rules.health : cast(uint) health;
    object.values.set!GAMEOBJECT_ANIMPROGRESS(cast(ubyte)(cast(ulong) object.buildingHealth * 255 / rules.health));
    const state = rules.stateAt(object.buildingHealth, cast(BuildingState) object.buildingState);
    if (state == object.buildingState)
        return 0;
    changed = true;
    return setBuildingState(object, state, client, setHealth: false);
}

/**
 * `object` put in `state` (`SPELL_EFFECT_WMO_CHANGE`, a battle's reset): its model and flags, and with `setHealth`
 * the health that state has (intact and rebuilding whole, damaged at the damaged hits, destroyed none). The event
 * it sets off, or 0.
 */
uint setBuildingState(GameObject object, BuildingState state, const ClientData client, bool setHealth)
{
    BuildingRules rules;
    if (!buildingRules(object, rules))
        return 0;
    object.buildingState = state;
    uint display = object.template_.displayId;
    if (const model = client.destructibleModels.lookup(rules.model))
    {
        const shown = [0u, model.damagedDisplay, model.destroyedDisplay, model.rebuildingDisplay][state];
        if (shown)
            display = shown;
    }
    object.values.set!GAMEOBJECT_DISPLAYID(display);
    auto flags = object.values.get!GAMEOBJECT_FLAGS & ~(goFlagDamaged | goFlagDestroyed);
    if (state == BuildingState.damaged)
        flags |= goFlagDamaged;
    else if (state == BuildingState.destroyed)
        flags |= goFlagDestroyed;
    object.values.set!GAMEOBJECT_FLAGS(flags);
    if (setHealth)
    {
        object.buildingHealth = state == BuildingState.destroyed ? 0
            : state == BuildingState.damaged ? rules.damagedHits : rules.health;
        const progress = rules.health ? cast(ubyte)(cast(ulong) object.buildingHealth * 255 / rules.health)
            : state == BuildingState.destroyed ? 0 : 255;
        object.values.set!GAMEOBJECT_ANIMPROGRESS(cast(ubyte) progress);
    }
    return rules.eventOf(state);
}

unittest
{
    const rules = BuildingRules(50_000, 50_000, 19896, 19910, 0, 31);
    assert(rules.health == 100_000);
    assert(rules.stateAt(60_000, BuildingState.intact) == BuildingState.intact);
    assert(rules.stateAt(50_000, BuildingState.intact) == BuildingState.damaged);
    assert(rules.stateAt(0, BuildingState.damaged) == BuildingState.destroyed);
    assert(rules.stateAt(70_000, BuildingState.damaged) == BuildingState.damaged, "half mended: still damaged");
    assert(rules.stateAt(100_000, BuildingState.damaged) == BuildingState.intact);
    assert(rules.eventOf(BuildingState.destroyed) == 19910 && rules.eventOf(BuildingState.intact) == 0);

    // a wall (`WG_Wall01.wmo`'s box) turned a quarter: along y now, 14 yards each way
    const wall = GameObjectDisplayEntry(7877, [-14.3f, -5.7f, -1.6f], [14.2f, 5.7f, 30]);
    import std.math : PI;
    const at = Position(100, 100, 10, PI / 2);
    assert(withinModel(wall, at, 1, Position(103, 112, 12), 3), "along the wall, beside it");
    assert(!withinModel(wall, at, 1, Position(112, 100, 12), 3), "past its thickness");
    assert(withinModel(wall, at, 1, Position(108, 100, 12), 3));
}
