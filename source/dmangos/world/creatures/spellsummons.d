/**
 * A creature's summons by its spells (`SPELL_EFFECT_SUMMON`, `_SUMMON_WILD`, `_SUMMON_GUARDIAN`, `_SUMMON_DEMON`):
 * where each comes, for how long, fighting its summoner's victim; its spell's script told (`SummonMade`). Mixed into
 * `dmangos.world.creatures.ai.CreatureAI` beside `dmangos.world.creatures.casting`.
 */
module dmangos.world.creatures.spellsummons;

/// See the module documentation.
mixin template CreatureSpellSummons()
{
    import dmangos.clientversion : isTbc;
    import dmangos.scripting.api : EntityRef, SpellSummoned, SummonMade;
    import dmangos.world.combat.unit : UnitRef;
    import dmangos.world.core.defines : UnitFlags;
    import dmangos.world.creatures.creature : TempSpawnType;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.spells : SpellInfo;
    import dmangos.world.spells.casting : duration, radius, SpellTargets, TargetFlags;
    import dmangos.world.spells.ids : ImplicitTarget, SpellEffect;
    import dmangos.world.spells.spawning : summonCount;
    import std.algorithm.comparison : min;
    import std.math : cos, PI, sin;
    import std.random : uniform01;

    /**
     * `SPELL_EFFECT_SUMMON`, `_SUMMON_WILD`, `_SUMMON_GUARDIAN`: the creature of the effect's misc value (several for
     * a wild summon's value, at most five) beside the caster, for the spell's duration, fighting its victim. A spell
     * aimed at a place puts the first there: its destination, or its target's position (Kel'Thuzad's Shadow Fissure,
     * `TARGET_LOCATION_CASTER_TARGET_POSITION`). One no unit may touch (`UNIT_FLAG_NOT_SELECTABLE`: the fissure, which
     * erupts on an out-of-combat timer) does not fight.
     */
    package(dmangos.world) void summonBySpell(const(SpellInfo)* spell, size_t i, int value,
        const SpellTargets targets = SpellTargets.init)
    {
        const entry = cast(uint) spell.miscValue[i];
        if (entry == 0 || lore is null || world_ is null)
            return;
        // A demon (`SPELL_EFFECT_SUMMON_DEMON`, Inferno's Infernal): as many as its value, of the caster's level, for
        // an hour or until it dies (`EffectSummonDemon`).
        const demon = spell.effect[i] == SpellEffect.summonDemon;
        if (demon && value <= 0)
            return;
        const count = (spell.effect[i] == SpellEffect.summonWild || demon) && value > 1
            ? min(summonCount(value), 5) : 1; // (a value that names a ride is one)
        const ms = demon ? 3_600_000 : duration(*spell, lore.clientData, me.values.level);
        auto victim = world_.unit(currentVictim);
        bool placed;
        Position place;
        if (targets.mask & TargetFlags.destLocation)
        {
            place = Position(targets.dest[0], targets.dest[1], targets.dest[2], me.position.orientation);
            placed = true;
        }
        else if (isTbc && spell.implicitTargetA[i] == ImplicitTarget.database)
        {
            if (const fixed = spell.id in lore.worldData.spellTargets)
                if (fixed.map == world_.id)
                {
                    place = fixed.at;
                    placed = true;
                }
        }
        else if (spell.implicitTargetA[i] == ImplicitTarget.locationCasterTargetPosition && targets.unit)
            if (auto aimed = world_.unit(targets.unit))
            {
                place = aimed.position;
                placed = true;
            }
        // Where it comes about the caster (CMaNGOS's `SetTargetMap`): to its left (`TARGET_LOCATION_UNIT_MINION_POSITION`,
        // or none said), ahead, behind or to a side as the target says, at the effect's radius (3 yards if none).
        // (The radius is the distance for those only: another's is its area's, not where it comes.)
        float side = PI / 2;
        bool relative = true;
        with (ImplicitTarget) switch (spell.implicitTargetA[i])
        {
        case locationUnitMinionPosition, locationCasterLeft: break;
        case locationCasterFront: side = 0; break;
        case locationCasterFrontLeft: side = PI / 4; break;
        case locationCasterBackLeft: side = PI * 3 / 4; break;
        case locationCasterBack: side = PI; break;
        case locationCasterBackRight: side = PI * 5 / 4; break;
        case locationCasterRight: side = -PI / 2; break;
        case locationCasterFrontRight: side = PI * 7 / 4; break;
        default: relative = false; break;
        }
        const reach = relative && spell.casting.radiusIndex[i] ? radius(*spell, i, lore.clientData) : 0;
        const away = reach > 0 ? reach : 3;
        foreach (n; 0 .. count)
        {
            const offset = spell.circleSummons & (1 << i) ? uniform01(world_.random) * 2 * PI : side;
            const angle = me.position.orientation + offset + n * 2 * PI / count;
            auto at = me.position;
            at.x += away * cos(angle);
            at.y += away * sin(angle);
            if (placed && n == 0)
                at = place;
            summonSpellCreature(spell, entry, at, demon, ms, victim);
        }
    }

    private void summonSpellCreature(const(SpellInfo)* spell, uint entry, Position at, bool demon, int ms, UnitRef victim)
    {
        const proto = entry in lore.worldData.creatureTemplates;
        const totem = isTbc && proto !is null && proto.creatureType == 11;
        const lifetime = (demon || totem) && ms > 0 ? TempSpawnType.timedOrDead
            : ms > 0 ? TempSpawnType.timedOutOfCombatOrDead : TempSpawnType.dead;
        auto summoned = lore.summon(world_, entry, at, lifetime, ms > 0 ? ms : 0, me.guid);
        if (summoned is null) return;
        if (demon) summoned.values.setLevel(me.values.level);
        if (totem)
        {
            summoned.scriptRooted = true;
            summoned.ai.hostMelee(on: false);
        }
        if (victim && !(summoned.values.unitFlags & UnitFlags.uninteractible))
            summoned.ai.attackStart(victim);
        if (summoned.alive) // its spell's script hears of it (`OnSummon`: a Compact Harvest Reaper of its maker's level)
            spellScriptEvent(spell, SummonMade(EntityRef(me.guid), EntityRef(summoned.guid)));
        if (behaviour && scripts_.handles!SpellSummoned(behaviour)) // and its own script (the Horseman's pumpkins)
            raiseScript(SpellSummoned(EntityRef(summoned.guid), spell.id));
    }
}
