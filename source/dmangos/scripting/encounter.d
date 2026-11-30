/**
 * What the raid scripts share (docs/SCRIPTING.md): an entity's place, a random interval, the delay before a failed
 * cast is tried again. They were copied into each raid's module (design audit B3).
 */
module dmangos.scripting.encounter;

import core.time : Duration, msecs;

import dmangos.scripting.api : CreatureContext, EntityRef, Location;

/// Where `who` is, as `ctx` sees it (`Location.init` if it is not here).
Location where(C)(ref C ctx, EntityRef who)
{
    Location at;
    ctx.locationOf(who, at);
    return at;
}

/// A random length between `low` and `high` milliseconds.
Duration between(ref CreatureContext me, uint low, uint high)
{
    return (low + me.random(high - low + 1)).msecs;
}

/// A step whose cast failed is tried again this soon.
enum retry = 400.msecs;
