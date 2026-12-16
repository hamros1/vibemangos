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

    // CAST_FORCE_TARGET_SELF: the target casts the spell on itself, such as a captain's Mark of Detonation.
    private auto forceTargetCast(const(SpellInfo)* spell, ulong target, uint flags)
    {
        import dmangos.world.combat.unit : UnitKind;
        import dmangos.world.creatures.eventai : castAuraNotPresent;
        import dmangos.world.spells.casting : SpellCastResult;

        auto other = world_.unit(target);
        if (!other || !other.alive)
            return SpellCastResult.badTargets;
        if ((flags & castAuraNotPresent) && other.hasAuraOf(spell.id))
            return SpellCastResult.dontReport;
        if (other.kind == UnitKind.player)
        {
            other.session.spells.castForcedOnSelf(spell.id);
            return SpellCastResult.ok;
        }
        auto creature = world_.creatureAt(target);
        if (creature is null || creature.ai is null)
            return SpellCastResult.badTargets;
        return creature.ai.castFor(spell.id, target, Yes.triggered) == ActionResult.ok
            ? SpellCastResult.ok : creature.ai.castRefusal;
    }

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

    /// The spell `id` aimed at `at`, triggered, for a script; whether it went.
    package(dmangos.world) bool castAimed(uint id, Position at)
    {
        const spell = lore is null ? null : lore.spellInfo(id);
        return spell !is null && castAimed(spell, at, triggered: true);
    }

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
