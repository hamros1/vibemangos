/// The units a creature's spell effect reaches (`reachedBy`): its party's, a cleave's, its enemies or friends in an
/// area or cone, the creatures a script names, its master, itself, a chain from its target, or its target.
module dmangos.world.creatures.casttargets;

mixin template CreatureCastTargets()
{
    import dmangos.clientversion : isWotlk;
    import dmangos.world.combat.relations : canAttack;
    import dmangos.world.combat.unit : UnitKind, UnitRef;
    import dmangos.world.spells : SpellInfo;
    import dmangos.world.spells.casting : radius;
    import dmangos.world.spells.damage : namedCreatureShape, nextWeaponSwingEffect;
    import dmangos.world.spells.ids : ImplicitTarget;
    import dmangos.world.spells.spawning : ownersParty, totemRadius;

    /// The implicit targets the creature resolves: the caster, enemies in an area or cone, or the target.
    /// The units effect `i` of `spell` at `target` reaches: a player's totem's or pet's party
    /// (`dmangos.world.spells.spawning.ownersParty`), else those `targetsFor` finds.
    private ulong[] reachedBy(const(SpellInfo)* spell, size_t i, ulong target)
    {
        ulong[] party;
        return ownersParty(me, world_, spell, i, lore.clientData, party) ? party : targetsFor(spell, i, target);
    }

    private ulong[] targetsFor(const(SpellInfo)* spell, size_t i, ulong target)
    {
        ulong[] targets;
        if (cleaveTargets(spell, i, target, targets) || enemiesAround(spell, i, target, targets)
            || friendsAround(spell, i, target, targets) || scriptTargets(spell, i, target, targets))
            return targets;
        const a = spell.implicitTargetA[i];
        // Its master (`TARGET_UNIT_CASTER_MASTER`: a voidwalker's Sacrifice shields its warlock).
        if (a == ImplicitTarget.unitCasterMaster)
        {
            const master = me.petOwner ? me.petOwner : me.guardianOwner ? me.guardianOwner : me.totemOwner;
            return master ? [master] : null;
        }
        if (a == ImplicitTarget.caster || target == 0)
            return [me.guid];
        if (chainTargets(spell, i, target, targets))
            return targets;
        return [target];
    }

    /// `targetsFor`'s step for a next swing that cleaves: the units it reaches beside its target.
    private bool cleaveTargets(const(SpellInfo)* spell, size_t i, ulong target, out ulong[] targets)
    {
        if (spell.casting.chainTarget[i] > 1 && nextWeaponSwingEffect(*spell) == i)
            if (auto primary = world_.unit(target))
            {
                foreach (other; swingTargets(primary, spell.casting.chainTarget[i], includeReplicas: false))
                    targets ~= other.combatGuid;
                return true;
            }
        return false;
    }

    /// `targetsFor`'s step for its enemies in an area or a cone.
    private bool enemiesAround(const(SpellInfo)* spell, size_t i, ulong target, out ulong[] targets)
    {
        import dmangos.world.spells : needsLineOfSight;
        import dmangos.world.spells.scripttargets : excludedAreaTarget;

        const a = spell.implicitTargetA[i], b = spell.casting.implicitTargetB[i];
        // Its enemies in an area: around its source or a destination, or around itself
        // (`TARGET_ENUM_UNITS_ENEMY_WITHIN_CASTER_RANGE`: Walking Bomb's explosion, CMaNGOS's `PUSH_SELF_CENTER`).
        // (Without a radius it names no area: Sand Storms' summons come as before.)
        const aroundItself = a == ImplicitTarget.enumUnitsEnemyWithinCasterRange && spell.casting.radiusIndex[i] != 0;
        const area = aroundItself || a == ImplicitTarget.enemiesAroundSource || a == ImplicitTarget.enemiesAroundDest
            || b == ImplicitTarget.enemiesAroundSource || b == ImplicitTarget.enemiesAroundDest;
        // A cone in front (`TARGET_UNIT_CONE_ENEMY`, `TARGET_ENUM_UNITS_ENEMY_IN_CONE_54`: Magmadar's Lava Breath).
        const cone = a == ImplicitTarget.enemiesInCone || a == ImplicitTarget.enumUnitsEnemyInCone54;
        import dmangos.world.spells.scripttargets : inSpellCone, spellCone;
        const coneDegrees = spellCone(lore is null ? null : lore.worldData, spell.id);
        if (area || cone)
        {
            // Around its target, unless at its own place: itself, its source, or the destination at itself (target 18,
            // `TARGET_LOCATION_CASTER_DEST`: a creature's cast at a unit gives none, so CMaNGOS sets it at the caster).
            auto center = castCenter();
            if (area && !aroundItself && a != ImplicitTarget.casterSource && a != ImplicitTarget.caster
                    && a != ImplicitTarget.locationCasterDest && target != me.guid)
                if (auto other = world_.unit(target))
                    center = other.position;
            import dmangos.world.combat : detects;
            const rule = lore is null ? typeof(lore.scripts.rule(0)).init : lore.scripts.rule(spell.id);
            // At its place in the database (`TARGET_LOCATION_DATABASE`, `spell_target_position`), on this map: Onyxia's
            // Deep Breath, each Breath of it at the next point across her lair; Frost Breath's spot below Sapphiron.
            if (a == ImplicitTarget.database && lore !is null)
                if (const fixed = spell.id in lore.worldData.spellTargets)
                    if (fixed.map == world_.id)
                        center = fixed.at;
            import dmangos.world.spells.scripttargets : mostAffected, unitsInArea;

            const r = rule.effectRadius[i] > 0 ? rule.effectRadius[i]
                : totemRadius(me, world_, spell, i, lore.clientData, useRange: isWotlk && area);
            // Its enemies there include creatures the caster may fight (Magma Totem, or a gorilla's Thunderstomp).
            // Not one creature's area at another of the world's: an escort's fight (Isillien's Mana Burn at Taelan) is
            // scripted as it is.
            bool enemy(UnitRef u)
            {
                if (!u.alive)
                    return false;
                if (u.kind == UnitKind.creature)
                {
                    auto other = u.creature;
                    if (other is me || other.ai is null || !canAttack(relating, other.ai.relatingOf, me.client) || !(me.petOwner
                        || me.guardianOwner || (me.totemOwner ? !other.totemOwner : other.ai.relatingOf.playerControlled)))
                        return false;
                }
                else if (!canAttack(relating, u.relating, me.client))
                    return false;
                // Only what its centre sees (Ex2 0x4: anything); for some, what it detects (Frost Breath, ice blocks).
                const f = u.fighter, seen = needsLineOfSight(*spell) || rule.areaSeenFromCenter;
                return (!seen || world_.inLineOfSight(center, u.position))
                    && (!rule.areaSeenFromCenter || !f.stealthed || detects(me.fighter, f, r));
            }
            auto found = unitsInArea(world_, center, r, cone, coneDegrees, me.position,
                excludedAreaTarget(spell.id, i, target), &enemy);
            const size_t randomPlayerLimit = rule.areaOneAtRandom ? 1 : rule.areaRandomPlayerLimit;
            if (randomPlayerLimit)
            {
                import std.algorithm.iteration : filter;
                import std.array : array;
                import std.random : partialShuffle;

                auto players = found.filter!(g => world_.unit(g).kind == UnitKind.player).array;
                targets = players.length <= randomPlayerLimit ? players
                    : partialShuffle(players, randomPlayerLimit, world_.random)[0 .. randomPlayerLimit];
                return true;
            }
            targets = mostAffected(world_, found, spell.casting.maxAffectedTargets, target, center);
            return true;
        }
        return false;
    }

    /// `targetsFor`'s step for its friends in an area.
    private bool friendsAround(const(SpellInfo)* spell, size_t i, ulong target, out ulong[] targets)
    {
        import dmangos.world.spells : needsLineOfSight;

        const a = spell.implicitTargetA[i], b = spell.casting.implicitTargetB[i];
        // Its friends around it or the destination (`TARGET_ENUM_UNITS_FRIEND_AOE_AT_SRC_LOC`, `_DEST_LOC`: a Battle
        // Command, a Frenzied Command): every creature there that is not its enemy (as a creature's heal picks its
        // friends) and every player friendly to it, itself too, at most as many as the
        // spell says (CMaNGOS's `SPELL_TARGETS_ASSISTABLE`). A party of its own it has none: a party spell is its own.
        {
            import std.algorithm.comparison : among;
            import dmangos.world.combat.relations : isEnemy, isFriend;
            import dmangos.world.spells.scripttargets : mostAffected;

            with (ImplicitTarget)
            {
                const friends = a.among(friendsAroundSource, friendsAroundDest) || b.among(friendsAroundSource,
                    friendsAroundDest);
                const atDest = a == friendsAroundDest || b == friendsAroundDest;
                const r = friends ? radius(*spell, i, lore.clientData) : 0;
                if (friends && r > 0)
                {
                    auto center = me.position;
                    if (atDest && a != locationCasterDest && target != me.guid) // (at itself: as for its enemies)
                        if (auto other = world_.unit(target))
                            center = other.position;
                    import dmangos.world.spells.scripttargets : unitsInArea;

                    bool friend(UnitRef u)
                    {
                        if (!u.alive || (needsLineOfSight(*spell) && !world_.inLineOfSight(center, u.position)))
                            return false;
                        if (u.kind == UnitKind.creature)
                            return u.creature is me
                                || (u.creature.ai !is null && !isEnemy(relating, u.creature.ai.relatingOf, me.client));
                        return isFriend(relating, u.relating, me.client);
                    }
                    auto found = unitsInArea(world_, center, r, cone: false, 0, me.position, 0, &friend);
                    targets = mostAffected(world_, found, spell.casting.maxAffectedTargets, target, center);
                    return true;
                }
            }
        }
        return false;
    }

    /// `targetsFor`'s step for the units `spell_script_target` names, or a script picks from.
    private bool scriptTargets(const(SpellInfo)* spell, size_t i, ulong target, out ulong[] targets)
    {
        import dmangos.world.spells.scripttargets : localScriptDestinationTargets;

        const a = spell.implicitTargetA[i], b = spell.casting.implicitTargetB[i];
        // A script's area around the caster (`TARGET_ENUM_UNITS_SCRIPT_AOE_AT_SRC_LOC`): the creatures there that
        // `spell_script_target` names, living or (type 2) dead, or (it names none) every unit there, the caster too,
        // which its script picks from (CMaNGOS's `SPELL_TARGETS_ALL`). Without either, its target as before.
        import dmangos.world.spells.scripttargets : namedOrAll;

        const named = lore.spellScriptTargets(spell.id, i);
        if (!named.length && lore.spellScriptTargets(spell.id).length
            && namedCreatureShape(*spell, i) != ImplicitTarget.none)
            return true;
        if ((a == ImplicitTarget.enumUnitsScriptAoeAtSrcLoc || b == ImplicitTarget.enumUnitsScriptAoeAtSrcLoc)
            && (named.length || lore.spellScript(spell.id)))
        {
            targets = namedOrAll(world_, me.position, radius(*spell, i, lore.clientData), named, lore.worldData, spell.id);
            return true;
        }
        // Aimed at a place, the area around it alone (a vehicle's Fiery Harpoon, and what lands of it).
        if (isWotlk && a == ImplicitTarget.enumUnitsScriptAoeAtDestLoc && b == ImplicitTarget.none && named.length
            && !aimedAt.isNull)
        {
            targets = namedOrAll(world_, aimedAt.get, radius(*spell, i, lore.clientData), named, lore.worldData, spell.id);
            return true;
        }
        if (b == ImplicitTarget.enumUnitsScriptAoeAtDestLoc && (isWotlk || !named.length))
        {
            targets = isWotlk ? localScriptDestinationTargets(world_, me.position, lore.clientData, lore.worldData,
                *spell, i, targetsOf(target), named, cast(bool) lore.spellScript(spell.id)) : null;
            return true;
        }
        // `TARGET_UNIT_SCRIPT_NEAR_CASTER` is the nearest living creature
        // `spell_script_target` names within the spell's range, as a player's cast has it: a Nightmare
        // Suppressor's Suppression reaches the Shade of Hakkar, not itself. None near, the caster as before.
        if (a == ImplicitTarget.unitScriptNearCaster && named.length)
        {
            import dmangos.world.spells.scripttargets : namedCreatureRange, nearestNamedCreature;

            if (auto other = nearestNamedCreature(world_, me.position, namedCreatureRange(*spell, lore.clientData),
                named, me.guid, acrossNodes: false, null, lore.worldData.spellScriptDeadTargets.get(spell.id, null)))
            {
                targets = [other.combatGuid];
                return true;
            }
        }
        return false;
    }

    /// `targetsFor`'s step for a chain from its target.
    private bool chainTargets(const(SpellInfo)* spell, size_t i, ulong target, out ulong[] targets)
    {
        const a = spell.implicitTargetA[i];
        // A chain from its target (Chain Lightning; Chain Heal at the most hurt friends), as a player's chain jumps:
        // at its enemies, the players and what they control; at its friends, as its friends' areas take them.
        if (spell.casting.chainTarget[i] > 1 && target != me.guid
            && (a == ImplicitTarget.enemy || a == ImplicitTarget.unitFriendChainHeal))
        {
            import dmangos.world.combat.relations : isEnemy, isFriend;
            import dmangos.world.spells.scripttargets : chainFrom;

            const hostile = a == ImplicitTarget.enemy;
            bool takes(UnitRef u)
            {
                if (!u.alive || u.combatGuid == me.guid)
                    return false;
                if (u.kind == UnitKind.creature)
                {
                    auto other = u.creature;
                    if (other.ai is null)
                        return false;
                    return hostile ? other.ai.relatingOf.playerControlled && canAttack(relating, other.ai.relatingOf,
                        me.client) : !isEnemy(relating, other.ai.relatingOf, me.client);
                }
                return hostile ? canAttack(relating, u.relating, me.client) : isFriend(relating, u.relating, me.client);
            }
            if (auto chain = chainFrom(world_, target, spell.casting.chainTarget[i] - 1, !hostile, &takes))
            {
                targets = chain;
                return true;
            }
        }
        return false;
    }
}
