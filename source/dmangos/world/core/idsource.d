/**
 * Where the world's new ids come from: guids for items and players, mail ids, temporary creatures' counters, and
 * the sequence of gameplay events a crash checkpoint is ordered by. The role a part takes to make something new
 * instead of the whole world context (docs/ARCHITECTURE.md, "Dependencies"); `WorldContext` implements it, from its
 * own counters or, in a cluster, the coordinator's blocks of ids.
 */
module dmangos.world.core.idsource;

import dmangos.cluster.ownership : IdKind;

/// See the module documentation.
interface IdSource
{
    /// The next item guid; throws if a cluster member has none.
    uint nextItemGuid();

    /// The next mail id; throws if a cluster member has none.
    uint nextMailId();

    /// An id of `kind`, if one is at hand.
    bool takeId(IdKind kind, out uint id);

    /// The next counter of a temporary creature or object this node makes.
    uint nextTemporaryCounter();

    /// The next number of the gameplay events a crash checkpoint is ordered by.
    ulong nextGameplaySequence();

    /// The player guid of the character `local` (its low guid).
    ulong playerGuid(uint local) const;
}
