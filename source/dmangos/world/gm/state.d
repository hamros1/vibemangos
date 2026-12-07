/// What a game master's commands keep between one command and the next.
module dmangos.world.gm.state;

import std.typecons : Nullable;
import dmangos.world.gm.admin : SummonOffer;
import dmangos.world.creatures.motion : MotionType, WaypointNode;
import dmangos.world.data.worlddata : SpellListEntry;

/// The scratch state of the commands' tools, one per player (`Character.gmState`): none of it is saved.
struct GmState
{
    // `.wp`: the waypoint path being drafted (`dmangos.world.gm.waypoint`).
    uint waypointSpawn;           /// the spawn the draft is for; 0: none
    MotionType waypointMode;      /// looped or linear
    WaypointNode[] waypointDraft; /// its points, in order

    /// `.summon`: the offer made to a player on another node, until it is answered (`dmangos.world.gm.admin`).
    Nullable!SummonOffer summonOffer;

    uint formationLeader;         /// the spawn `.npc formation-add` links followers to

    ulong selectedObject;         /// the game object `.gobject select` chose; 0: none

    // `.debug ai-test` (`dmangos.world.gm.content`).
    ulong testingCreature;        /// the creature under test
    SpellListEntry[] testSpells;  /// its combat spells
    size_t nextTestSpell;         /// the next of them to try
}
