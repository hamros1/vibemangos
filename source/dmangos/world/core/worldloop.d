/// The running simulation as the realm's server loop sees it.
module dmangos.world.core.worldloop;

import core.time : MonoTime;

/// One world to tick, drain and count objects in.
interface WorldLoop
{
    /// Advances the simulation and reports whether the realm should stop.
    bool update(MonoTime now);

    /// Begins handing departing regions and players to other nodes.
    void startDraining();

    /// Whether the scheduled shutdown restarts the server.
    bool needsRestart() const;

    /// The objects in this world's maps.
    @property size_t objectCount() const;

    /// The objects currently ticking.
    @property size_t tickingCount() const;
}
