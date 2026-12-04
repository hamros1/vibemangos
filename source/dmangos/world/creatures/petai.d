/**
 * The pet's AI, mixed into `dmangos.world.creatures.ai.CreatureAI`: a creature
 * with an owner (`Creature.petOwner`) runs `petUpdate` instead of a creature's fight. It has no
 * threat list and never evades. It attacks what its owner tells it to (`petAttack`), and unless
 * passive it also attacks what attacks it or its owner, or what its owner attacks
 * (`petAssist`). When its victim is dead or gone it goes back to its owner, following at a
 * yard and a half to its left (`petFollowDistance`, `petFollowAngle`), or to where it was told to stay.
 * The imp casts from 25 yards and does not melee. On 1.12.1, a player-ordered attack spell can open
 * the fight once the pet reaches its target. A hunter pet can also use its enabled mobility spells on approach.
 */
module dmangos.world.creatures.petai;

import dmangos.protocol.combat : attackStartPacket;
/// Where a pet follows: a yard and a half, a quarter turn left of the owner.
enum float petFollowDistance = 1.5f;
/// ditto
enum float petFollowAngle = 1.5707964f;

/// `SPELL_ATTR_EX_NO_AUTOCAST_AI`
enum uint spellAttrExNoAutocast = 0x0002_0000;

/// `SMSG_SPELL_COOLDOWN` for a pet's spell: the pet, the spell, its recovery time in milliseconds.
unittest
{
    import dmangos.protocol.pet : petSpellCooldown;

    assert(petSpellCooldown(0x42, 3110, 1600).body_ == [0x42, 0, 0, 0, 0, 0, 0, 0, 0x26, 0x0C, 0, 0, 0x40, 0x06, 0, 0]);
}

/// Neither passive nor marked not to be autocast.
bool isAutocastable(const ref imported!"dmangos.world.spells".SpellInfo spell) pure nothrow @nogc @safe
{
    return !spell.isPassive && !(spell.attributesEx & spellAttrExNoAutocast);
}

/// Whether a command started a cast, started moving into range, or was refused.
enum PetSpellOrder { refused, started, approaching }

/// See the module documentation.
mixin template PetBehaviour()
{
    import std.math : cos, sin, PI;
    import dmangos.world.creatures.motion : followDestination, launchFollowPath, launchHabitatPath, stopMoving;
    import dmangos.world.objects.movement : MovementFlags, Position;
    import dmangos.world.creatures.pet : ActiveState, CommandState, PetState, PetType;
    import dmangos.world.creatures.petai : isAutocastable, petFollowAngle, petFollowDistance, PetSpellOrder;
    import dmangos.world.combat : canReachWithMelee;
    import dmangos.world.combat.relations : canAttack;
    import dmangos.world.spells : ImplicitTarget, SpellEffect, SpellInfo;
    import dmangos.world.spells.casting : SpellCastResult;
    import dmangos.world.combat.unit : combatRelations;

    /// Its spells' cooldowns left, in milliseconds (saved with the pet).
    int[uint] petCooldowns;
    /// Its spell categories' cooldowns left, in milliseconds: most pet spells have only their category's (Bite:
    /// RecoveryTime 0, category 19, 10 s), and spells of one category wait together (Growl and Cower, 82).
    int[uint] petCategoryCooldowns;

    /// Whether `info` is off its cooldown and its category's (`WorldObject::IsSpellReady`).
    bool petSpellReady(const(SpellInfo)* info) const
    {
        return info.id !in petCooldowns && (!info.category || info.category !in petCategoryCooldowns);
    }

    private
    {
        Position followedTo;        // where the owner was when it last set off after it
        int lookTimer;              // until an aggressive pet next looks around
        int missingVictim;          // a tracked target may briefly disappear during a node handoff
        uint orderedOpener;          // the spell to use when the current victim comes within range
        uint chargePath;             // the spline launched by a pet's Charge
    }

    /// The imp's way: it casts from `distance` and never melees.
    void petRangedAttacker(float distance)
    {
        meleeEnabled = false;
        rangedMode_ = true;
        chaseDistance_ = distance;
    }

    /// Its pet state (`Creature.petData`).
    @property PetState pet()
    {
        return me.petData;
    }

    /// Attacks `who`, chasing it (or casting from afar, the imp).
    void petAttack(UnitRef who, Map world)
    {
        world_ = world;
        if (!me.alive || !who || who.combatGuid == me.guid)
            return;
        if (victim == who.combatGuid)
            return;
        cancelPetOpener(world);
        if (victim)
            meleeStop(world);
        victim = who.combatGuid;
        missingVictim = 0;
        me.values.set!UNIT_FIELD_TARGET(victim);
        if (!inCombat_)
        {
            inCombat_ = true;
            me.values.set!UNIT_FIELD_FLAGS(me.values.get!UNIT_FIELD_FLAGS | UnitFlags.inCombat);
        }
        if (meleeEnabled && !meleeAttacking)
        {
            meleeAttacking = true;
            world.sendToObservers(me.guid, attackStartPacket(me.guid, victim));
        }
        chasedTo = Position.init;
        world.flushCreature(me);
        world.wake(me.guid);
    }

    /// It stops fighting and goes back to its owner (or its place).
    void petStopAttack(Map world)
    {
        world_ = world;
        interruptCast();
        cancelPetOpener(world);
        meleeStop(world);
        victim = 0;
        missingVictim = 0;
        inCombat_ = false;
        me.values.set!UNIT_FIELD_TARGET(0UL);
        me.values.set!UNIT_FIELD_FLAGS(me.values.get!UNIT_FIELD_FLAGS & ~UnitFlags.inCombat);
        followedTo = Position.init;
        world.flushCreature(me);
    }

    /// Its owner was attacked, its owner attacked, or it was attacked: unless passive, staying out of
    /// it, or already fighting, it attacks.
    void petAssist(UnitRef enemy, Map world)
    {
        if (react == ReactState.passive || victim || !me.alive || !enemy)
            return;
        if (!enemy.alive || !canAttack(relating, enemy.combatRelations(me.client), me.client))
            return;
        petAttack(enemy, world);
    }

    /// The pet's tick: its fight, its spells, following or staying.
    void petUpdate(Map world, int diff)
    {
        world_ = world;
        attackTimer = attackTimer > diff ? attackTimer - diff : 0;
        foreach (spell; petCooldowns.keys)
            if ((petCooldowns[spell] -= diff) <= 0)
                petCooldowns.remove(spell);
        foreach (category; petCategoryCooldowns.keys)
            if ((petCategoryCooldowns[category] -= diff) <= 0)
                petCategoryCooldowns.remove(category);
        updateCasting(diff);
        regenerateFocus(world, diff); // (in combat too: the rest of `regenerate` is out of it)
        // Finishing a cast can release possession (the last Black Dragon Egg).
        if (!me.alive || me.petData is null)
            return;
        // The client's active mover is under direct possession. Only an ordered melee swing
        // and an already-started cast continue while the client drives the creature.
        if (petDirectlyControlled(world))
        {
            orderedOpener = 0;
            if (victim && casting_ is null)
                if (auto target = combatTarget(world, victim))
                    if (target.alive && canAttack(relating, target.combatRelations(me.client), me.client))
                        meleeAttackIfReady(target, world);
            return;
        }
        if (victim)
        {
            auto target = combatTarget(world, victim);
            if (!target && remoteMeleeMap(world) !is null && (missingVictim += diff) < 2000)
                return;
            if (!target || !target.alive || target.untouchable
                || !canAttack(relating, target.combatRelations(me.client), me.client))
                petStopAttack(world);
            else
            {
                return petFight(target, world);
            }
        }
        if (petCharging())
            return;
        regenerate(world, diff);
        if (react == ReactState.aggressive && pet.command != CommandState.stay && (lookTimer -= diff) <= 0)
        {
            lookTimer = 1000;
            if (petLookAround(world))
                return;
        }
        Position owner;
        if (!world.positionOf(me.petOwner, owner))
            return;
        if (pet.command == CommandState.stay)
            return petHoldStay(world);
        petFollow(owner, world);
    }

    private bool petDirectlyControlled(Map world)
    {
        if (auto controller = world.unit(me.petOwner))
            return controller.session !is null && controller.session.pets.activeMover == me.guid;
        return false;
    }

    private void petFight(UnitRef target, Map world)
    {
        missingVictim = 0;
        if (casting_ !is null)
        {
            me.movement.position.orientation = angleTo(me.position, target.position);
            return;
        }
        if (petCharging())
            return;
        if (target.replica is null)
        {
            if (orderedOpener)
                castOrderedOpener(target, world);
            else if (!petMobilityOpener(target, world))
                petAutocast(world);
        }
        else
            orderedOpener = 0;
        if (casting_ !is null || petCharging())
            return;
        chase(target, world);
        if (!orderedOpener)
            meleeAttackIfReady(target, world);
    }

    private bool petCharging() const
    {
        return chargePath && !me.spline.finalized && me.spline.id == chargePath;
    }

    private void cancelPetOpener(Map world)
    {
        orderedOpener = 0;
        if (petCharging())
            stopMoving(me, world);
        chargePath = 0;
    }

    /**
     * An aggressive pet looks around: the nearest enemy (not a civilian) within its
     * attack distance and in sight. Whether it found one.
     */
    private bool petLookAround(Map world)
    {
        import dmangos.world.combat.relations : isEnemy;

        Creature best;
        float bestDistance = float.max;
        foreach (other; world.creaturesNear(me.position, 45))
        {
            if (other is me || !other.alive || other.petOwner || other.template_.civilian || other.ai is null)
                continue;
            const otherRelating = other.ai.relatingOf;
            if (!canAttack(relating, otherRelating, me.client) || !isEnemy(relating, otherRelating, me.client))
                continue;
            const distance = moved(me.position, other.position);
            if (distance > other.ai.attackDistanceTo(me.fighter) || distance >= bestDistance)
                continue;
            if (!world.inLineOfSight(me.position, other.position))
                continue;
            best = other;
            bestDistance = distance;
        }
        if (best is null)
            return false;
        petAttack(world.unitOf(best), world);
        return victim != 0;
    }

    /**
     * A spell its owner tells it to cast (`CMSG_PET_ACTION`, `CMSG_PET_CAST_SPELL`) at `target` (0: its
     * victim, or itself). An offensive opener can send the pet into range to cast it.
     */
    PetSpellOrder petCastByCommand(const(SpellInfo)* info, ulong target, Map world)
    {
        world_ = world;
        if (info is null || !petSpellReady(info) || !me.alive)
            return PetSpellOrder.refused;
        static if (!imported!"dmangos.clientversion".isTbc)
            if (!target && isOrderedOpener(*info))
                target = victim;
        UnitRef enemy;
        if (target && target != me.guid)
        {
            enemy = world.unit(target);
            if (!enemy)
                if (auto creature = world.creatureAt(target))
                    if (creature.petOwner != me.petOwner)
                        enemy = world.unitOf(creature);
            if (cast(bool) enemy && !canAttack(relating, enemy.relating, me.client))
                enemy = UnitRef.init;
        }
        static if (!imported!"dmangos.clientversion".isTbc)
        {
            if (petMobility(*info) == PetMobility.speed)
                target = me.guid;
            else if (enemy && enemy.alive && enemy.replica is null && isOrderedOpener(*info)
                && !petDirectlyControlled(world))
                return orderOpener(info, enemy, world);
        }
        if (!usePetSpell(info, target, world))
            return PetSpellOrder.refused;
        if (enemy && target != me.guid && victim != enemy.combatGuid && react != ReactState.passive)
            petAttack(enemy, world);
        orderedOpener = 0;
        return PetSpellOrder.started;
    }

    private static bool isOrderedOpener(const ref SpellInfo info)
    {
        import std.algorithm.searching : canFind;

        return info.implicitTargetA[].canFind(ImplicitTarget.enemy)
            || info.casting.implicitTargetB[].canFind(ImplicitTarget.enemy);
    }

    private PetSpellOrder orderOpener(const(SpellInfo)* info, UnitRef enemy, Map world)
    {
        orderedOpener = 0;
        if (tryOrderedOpener(info, enemy, world))
        {
            if (victim != enemy.combatGuid && react != ReactState.passive)
                petAttack(enemy, world);
            return PetSpellOrder.started;
        }
        if (react == ReactState.passive || !canApproachForOpener())
            return PetSpellOrder.refused;
        petAttack(enemy, world);
        orderedOpener = info.id;
        return PetSpellOrder.approaching;
    }

    private void castOrderedOpener(UnitRef target, Map world)
    {
        const info = lore is null ? null : lore.spellInfo(orderedOpener);
        if (info is null || !pet.knows(orderedOpener) || !petSpellReady(info))
        {
            orderedOpener = 0;
            return;
        }
        const started = tryOrderedOpener(info, target, world);
        if (!started && canApproachForOpener())
            return;
        orderedOpener = 0;
        if (started)
            teachFromPetSpell(info.id, world);
        else if (auto owner = world.unit(me.petOwner))
            owner.tell(imported!"dmangos.protocol.spell".petCastFailed(info.id, castRefusal, info));
    }

    private bool tryOrderedOpener(const(SpellInfo)* info, UnitRef target, Map world)
    {
        if (!world.inLineOfSight(me.position, target.position))
        {
            castRefusal = SpellCastResult.lineOfSight;
            return false;
        }
        if (usePetSpell(info, target.combatGuid, world))
            return true;
        if (castRefusal == SpellCastResult.outOfRange
            && creatureRangeResult(info, target.combatGuid) == SpellCastResult.tooClose)
            castRefusal = SpellCastResult.tooClose;
        return false;
    }

    private bool canApproachForOpener() const
    {
        return combatMovement_ && (castRefusal == SpellCastResult.outOfRange || castRefusal == SpellCastResult.lineOfSight);
    }

    private bool usePetSpell(const(SpellInfo)* info, ulong target, Map world)
    {
        const before = me.spline.id;
        if (!castSpell(info, target, 0))
            return false;
        static if (!imported!"dmangos.clientversion".isTbc)
            if (info.hasEffect(SpellEffect.charge) && me.spline.showable && me.spline.id != before)
                chargePath = me.spline.id;
        startPetCooldown(info, world);
        return true;
    }

    /**
     * Its cooldown for `info` begins; its owner's bar shows it (`Creature::AddCooldown`: `SMSG_SPELL_COOLDOWN` with
     * the pet, the spell and its recovery time).
     */
    private void startPetCooldown(const(SpellInfo)* info, Map world)
    {

        int recovery = info.recoveryTime, categoryRecovery = info.categoryRecoveryTime;
        if (auto modOwner = petModOwner()) // its owner's talents (Improved Lash of Pain)
        {
            import dmangos.world.spells.modifiers : SpellModOp;

            recovery = modOwner.petAuras.spellMod(SpellModOp.cooldown, info, recovery, me);
            categoryRecovery = modOwner.petAuras.spellMod(SpellModOp.cooldown, info, categoryRecovery, me);
        }
        const cooldown = recovery > categoryRecovery ? recovery : categoryRecovery;
        if (cooldown <= 0)
            return;
        petCooldowns[info.id] = cooldown;
        if (info.category && categoryRecovery > 0)
            petCategoryCooldowns[info.category] = categoryRecovery;
        if (auto owner = world.unit(me.petOwner))
            owner.tell(imported!"dmangos.protocol.pet".petSpellCooldown(me.guid, info.id, recovery > 0 ? recovery : 0));
    }

    private enum PetMobility { none, charge, speed }

    private static PetMobility petMobility(const ref SpellInfo info)
    {
        // Dash and Dive's castable ranks in the 1.12.1 Spell.dbc (the teaching spells have different IDs).
        switch (info.id)
        {
        case 23099, 23109, 23110, 23145, 23147, 23148:
            return PetMobility.speed;
        default:
            return info.hasEffect(SpellEffect.charge) ? PetMobility.charge : PetMobility.none;
        }
    }

    private bool petMobilityOpener(UnitRef target, Map world)
    {
        static if (imported!"dmangos.clientversion".isTbc)
            return false;
        else
        {
            // Blizzard 1.7.0 notes: smarter Dash/Dive usage. A speed boost is useful while closing to melee.
            if (pet.type != PetType.hunter || !combatMovement_ || me.immobilized
                || canReachWithMelee(me.fighter, target.fighter) || !world.inLineOfSight(me.position, target.position))
                return false;
            return petAutocast(world, PetMobility.charge) || petAutocast(world, PetMobility.speed);
        }
    }

    /// The spells it casts by itself, when ready.
    private bool petAutocast(Map world, PetMobility use = PetMobility.none)
    {
        if (lore is null)
            return false;
        foreach (s; pet.spells)
        {
            if (s.active != ActiveState.enabled)
                continue;
            const info = lore.spellInfo(s.spell);
            if (info is null || !petSpellReady(info) || !isAutocastable(*info))
                continue;
            static if (!imported!"dmangos.clientversion".isTbc)
                if (pet.type == PetType.hunter && petMobility(*info) != use)
                    continue;
            const target = use == PetMobility.speed ? me.guid : victim;
            if (target == me.guid && me.auras.find(info.id) !is null)
                continue;
            if (usePetSpell(info, target, world))
            {
                teachFromPetSpell(s.spell, world);
                return true;
            }
        }
        return false;
    }

    private void teachFromPetSpell(uint id, Map world)
    {
        if (auto owner = world.unit(me.petOwner))
            if (owner.session !is null)
                owner.session.pets.castSpell(id);
    }

    /// Back to where it was told to stay.
    private void petHoldStay(Map world)
    {
        if (!pet.hasStay)
        {
            pet.hasStay = true;
            pet.stayAt = me.position;
            return;
        }
        me.refreshSwimming(world);
        bool underwater;
        const at = pet.stayAt;
        const destination = followDestination(me, world, at, at.x, at.y, underwater);
        const vertical = underwater || me.movement.has(MovementFlags.swimming);
        if (moved(me.position, Position(destination.x, destination.y, destination.z), vertical) < 1
            || !me.spline.finalized)
            return;
        launchHabitatPath(me, world, destination, underwater, false);
    }

    /// To its place beside its owner, setting off again when it moved on.
    private void petFollow(Position owner, Map world)
    {
        const angle = owner.orientation + petFollowAngle;
        const x = owner.x + petFollowDistance * cos(angle), y = owner.y + petFollowDistance * sin(angle);
        me.refreshSwimming(world);
        bool underwater;
        const destination = followDestination(me, world, owner, x, y, underwater);
        const vertical = underwater || me.movement.has(MovementFlags.swimming);
        const close = moved(me.position, Position(destination.x, destination.y, destination.z), vertical) < 1;
        if (close)
        {
            if (!me.spline.finalized && moved(followedTo, owner, vertical) > 0.5f)
                stopMoving(me, world);
            else if (me.spline.finalized && abs(me.position.orientation - owner.orientation) > 0.1f)
                me.movement.position.orientation = owner.orientation;
            return;
        }
        if (!me.spline.finalized && moved(followedTo, owner, vertical) < 1)
            return;
        followedTo = owner;
        // As fast as its owner runs, to keep up.
        launchFollowPath(me, world, destination, underwater, false, owner.orientation);
    }

    private static float abs(float v)
    {
        return v < 0 ? -v : v;
    }
}
