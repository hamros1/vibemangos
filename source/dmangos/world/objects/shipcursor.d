/// A separate path clock for each raid copy. Both ends of a leg are real stops in TaxiPathNode.dbc.
module dmangos.world.objects.shipcursor;

import std.typecons : Flag, No;

package(dmangos.world) struct ShipCursor
{
    private uint period;
    private uint from, destination, began, travel;
    private bool sailing;

    this(uint pathPeriod, uint initialStop)
    {
        assert(pathPeriod > 0);
        period = pathPeriod;
        destination = initialStop % period;
    }

    /// Begin from the current stop. The map can keep multiple copies of the same route at different stops.
    /// `round`: to the same stop once around.
    bool depart(uint clock, uint nextStop, Flag!"round" round = No.round)
    {
        if (sailing || nextStop >= period || (nextStop == destination && !round))
            return false;
        from = destination;
        destination = nextStop;
        began = clock;
        travel = nextStop > from ? nextStop - from : period - from + nextStop;
        sailing = true;
        return true;
    }

    /// Reports each berth once. Unsigned subtraction tolerates the shared transport clock wrapping.
    bool docked(uint clock)
    {
        if (!sailing || clock - began < travel)
            return false;
        sailing = false;
        return true;
    }

    uint phase(uint clock) const
    {
        if (!sailing || clock - began >= travel)
            return destination;
        const progress = cast(ulong) from + (clock - began);
        return cast(uint)(progress % period);
    }
}

unittest
{
    auto one = ShipCursor(10_000, 7000);
    auto another = ShipCursor(10_000, 2000);
    const clock = uint.max - 500;
    assert(one.depart(clock, 2000));
    assert(one.phase(clock + 3500) == 500 && another.phase(clock + 3500) == 2000);
    assert(!one.docked(clock + 4500));
    assert(one.docked(clock + 5000) && one.phase(clock + 5000) == 2000);
    assert(!one.docked(clock + 5001));
}
