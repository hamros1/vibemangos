/// A creature's trap and vehicle spell destinations.
module dmangos.world.creatures.castaim;

mixin template CreatureCastAim()
{
    import std.typecons : Nullable, Yes;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.spells : SpellInfo;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import dmangos.world.creatures.eventai : castTriggered;

    private Nullable!Position castAim; // a timed spell's destination, saved while it casts

    private SpellTargets targetsOf(ulong target)
    {
        SpellTargets t;
        if (target != me.guid)
        {
            t.mask = TargetFlags.unit;
            t.unit = target;
        }
        if (!aimedAt.isNull) // Vehicles send and use the same destination.
        {
            t.mask |= TargetFlags.destLocation;
            t.dest = [aimedAt.get.x, aimedAt.get.y, aimedAt.get.z];
        }
        return t;
    }

    // Instant effects of a creature-owned trap originate at the trap, even if its owner moved.
    private Nullable!Position trapOrigin;

    package(dmangos.world) void springTrap(uint spell, ulong target, Position at)
    {
        auto previous = trapOrigin;
        trapOrigin = at;
        scope(exit) trapOrigin = previous;
        castFor(spell,target,Yes.triggered);
    }

    // A spot its cast is aimed at (a siege vehicle's shot, where it lands): the center of its areas, its destination.
    private Nullable!Position aimedAt;

    /// It casts `spell` at the driver's aim or a missile's landing spot. `triggered`: no cost or cooldown.
    package(dmangos.world) bool castAimed(const(SpellInfo)* spell, Position at, bool triggered)
    {
        auto previous = aimedAt;
        aimedAt = at;
        scope(exit) aimedAt = previous;
        return castSpell(spell, 0, triggered ? castTriggered : 0);
    }

    /// Where its cast is about: a trap's place, the spot aimed at, or itself.
    private Position castCenter()
    {
        return !trapOrigin.isNull ? trapOrigin.get : !aimedAt.isNull ? aimedAt.get : me.position;
    }
}
