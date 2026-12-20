/**
 * The events a creature's script is told of (`dmangos.scripting.api`'s first part, split off for its length; the
 * rest of a creature's events, about its summons, sight and escorts, stay there beside what they use).
 */
module dmangos.scripting.creatureevents;

import dmangos.scripting.api : EntityRef;

/// It has just come into the world (spawned, respawned), before anything else happens to it.
struct Spawned
{
}

/// It is back home after a fight it gave up (`Reset`): put its state back as it was.
struct Reset
{
}

/// It started fighting `enemy` (`Aggro`, `JustEngagedWith`).
struct EnteredCombat
{
    EntityRef enemy;
}

/// A player used the creature's spell-click action. Consume it to supply scripted behavior.
struct SpellClicked
{
    EntityRef player;
}

/// A player entered or left one of this vehicle's seats.
struct VehiclePassengerChanged
{
    EntityRef player;
    ubyte seat;
    bool boarded;
}

/// It was hurt: `amount`, its health going from `before` to `after` percent.
struct Damaged
{
    EntityRef attacker;
    uint amount;
    ubyte before, after;

    /// Whether this blow took it to `percent` or below (from above it).
    bool crossed(ubyte percent) const pure nothrow @nogc @safe
    {
        return before > percent && after <= percent;
    }
}

/// It killed `victim` (`KilledUnit`).
struct KilledUnit
{
    EntityRef victim;
}

/// Its owner (a player whose guardian, companion or charmed creature it is) killed `victim` (`OwnerKilledUnit`).
struct OwnerKilledUnit { EntityRef victim; }

/// It died, its last enemy `killer` (`JustDied`).
struct Died
{
    EntityRef killer;
}

/// It gave up the fight and goes home (`EnterEvadeMode`).
struct Evaded
{
}

/// `caster`'s spell `spell` hit it (`SpellHit`).
struct SpellHit
{
    EntityRef caster;
    uint spell;
    uint schoolMask; /// the schools it struck with (`SpellSchoolMask`: 1 physical, 4 fire, 8 nature, 16 frost, ...)
}

/// A spell of this creature's own hit `target`, its effects done.
struct SpellHitTarget
{
    EntityRef target;
    uint spell;
}

/// This creature's spell dealt direct damage after mitigation and absorbs, including a killing hit.
struct DirectSpellDamage
{
    EntityRef target;
    uint spell;
    uint amount;
}

/// This creature finished a cast and resolved its spell effects.
struct CreatureCastFinished
{
    uint spell;
    EntityRef target; /// The unit selected when this cast began.
}

/// A spell landed and restored some of this creature's health.
struct CreatureHealed
{
    uint spell;
    uint amount; /// the health it restored
}

/// Its aura of `spell`, from `caster`, went: it ran out, was dispelled or cancelled, or a script took it away
/// (not when it died).
struct AuraRemoved
{
    EntityRef caster;
    uint spell;
}

/// Its spell `spell` summoned `summoned` (CMaNGOS's `JustSummoned`, for a spell's creatures: Ahune's minions, the
/// Headless Horseman's pumpkins); a creature it makes with `summon` it knows already.
struct SpellSummoned { EntityRef summoned; uint spell; }

/// Another creature's AI event (`SendAIEvent`, a database script's command 35): `type` its `AIEventType` (0 died),
/// `invoker` its cause (a player at an area trigger), if any.
struct AiEvent { EntityRef from; uint type; EntityRef invoker; }

/// A message from another script (`from`: a creature, or nothing for its dungeon's script).
struct Signal
{
    EntityRef from;
    uint id;
    int value;
}

/// It reached point `point` of its waypoint path `path` (`walkPath`; CMaNGOS's `MovementInform` of a path).
struct WaypointReached
{
    uint path;
    uint point;
}

/// It arrived at the point of its `moveTo` numbered `point`.
struct MovementDone
{
    uint point;
}

/// A player spoke to it (`GossipHello`). `CreatureContext.consume` keeps its usual menu from showing.
struct GossipHello
{
    EntityRef player;
}

/// A player chose option `option` of gossip menu `menu` (`GossipSelect`); `consume` keeps the usual action.
struct GossipSelect
{
    EntityRef player;
    uint menu;   /// the `gossip_menu` shown; 0 for a menu the script built
    uint option; /// the option's `gossip_menu_option.id`; a script's menu: its place
    uint action; /// a script's menu: the option's action
}

/// A player took quest `quest` from it.
struct QuestAccepted
{
    EntityRef player;
    uint quest;
}

/// A player was rewarded for quest `quest` by it.
struct QuestRewarded
{
    EntityRef player;
    uint quest;
}

/// It went from the world alive (CMaNGOS's `OnUnsummon`): its summoned time ran out, or its owner took it away (a
/// totem replaced, called back, or gone with its shaman). Not when it moves to another node.
struct Unsummoned
{
}
