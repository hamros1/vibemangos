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
    import std.math : abs, cos, sin, PI;
    import dmangos.world.creatures.motion : followDestination, launchFollowPath, launchHabitatPath, stopMoving;
    import dmangos.world.objects.movement : MovementFlags, Position;
    import dmangos.world.creatures.pet : ActiveState, CommandState, PetState, PetType;
    import dmangos.world.creatures.petai : isAutocastable, petFollowAngle, petFollowDistance, PetSpellOrder;
    import dmangos.world.combat : canReachWithMelee;
    import dmangos.world.combat.relations : canAttack;
    import dmangos.world.spells : castNeedsOf, ImplicitTarget, SpellEffect, SpellInfo;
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
    void petAttack(UnitRef who)
    {
        auto map = me.map;
        if (!me.alive || !who || who.combatGuid == me.guid)
            return;
        if (victim == who.combatGuid)
            return;
        cancelPetOpener();
        if (victim)
            meleeStop();
        victim = who.combatGuid;
        missingVictim = 0;
        me.values.set!UNIT_FIELD_TARGET(victim);
        if (!inCombat_)
        {
            inCombat_ = true;
            me.values.addFlags!UNIT_FIELD_FLAGS(UnitFlags.inCombat);
        }
        if (meleeEnabled && !meleeAttacking)
        {
            meleeAttacking = true;
            map.sendToObservers(me.guid, attackStartPacket(me.guid, victim));
        }
        chasedTo = Position.init;
        map.flushCreature(me);
        map.wake(me.guid);
    }

    /// It stops fighting and goes back to its owner (or its place).
    void petStopAttack()
    {
        interruptCast();
        cancelPetOpener();
        meleeStop();
        victim = 0;
        missingVictim = 0;
        inCombat_ = false;
        me.values.set!UNIT_FIELD_TARGET(0UL);
        me.values.removeFlags!UNIT_FIELD_FLAGS(UnitFlags.inCombat);
        followedTo = Position.init;
        me.map.flushCreature(me);
    }

    /// Its owner was attacked, its owner attacked, or it was attacked: unless passive, staying out of
    /// it, or already fighting, it attacks.
    void petAssist(UnitRef enemy)
    {
        auto map = me.map;
        if (react == ReactState.passive || scriptedCharm || victim || !me.alive || !enemy || ownerRides())
            return;
        if (!enemy.alive || !canAttack(relating, enemy.combatRelations(me.client), me.client))
            return;
        petAttack(enemy);
    }

    private const(SpellInfo)* strike; // what its owner ordered to do at `strikeAt` as soon as it may
    private ulong strikeAt;

    /// Its owner orders `info` at `enemy` outside of its spells and their costs (2.4.3's Kill Command's): at once in
    /// reach and in sight of it, else when it gets there.
    void orderStrike(const(SpellInfo)* info, ulong enemy)
    {
        auto target = combatTarget(enemy);
        if (info is null || !me.alive || !target || !target.alive
                || !canAttack(relating, target.combatRelations(me.client), me.client))
            return;
        if (victim != enemy)
            petAttack(target);
        strike = info;
        strikeAt = enemy;
        strikeIfNear(target);
    }

    private void strikeIfNear(UnitRef target)
    {
        import dmangos.world.creatures.eventai : castTriggered;

        if (strike is null)
            return;
        if (target.combatGuid != strikeAt) // sent at another: the order is gone
            return cast(void)(strike = null);
        if (me.auras.has(AuraType.modStun) || me.auras.feared || me.auras.has(AuraType.modConfuse)
                || !creatureSwingInReach(me.fighter, target.fighter)
                || !me.map.inLineOfSight(me.position, target.position))
            return;
        const ordered = strike;
        strike = null;
        castSpell(ordered, strikeAt, castTriggered);
    }

    /// The pet's tick: its fight, its spells, following or staying.
    void petUpdate(int diff)
    {
        import dmangos.scripting.creatureevents : Spawned;

        attackTimer = attackTimer > diff ? attackTimer - diff : 0;
        foreach (spell; petCooldowns.keys)
            if ((petCooldowns[spell] -= diff) <= 0)
                petCooldowns.remove(spell);
        foreach (category; petCategoryCooldowns.keys)
            if ((petCategoryCooldowns[category] -= diff) <= 0)
                petCategoryCooldowns.remove(category);
        updateCasting(diff);
        regenerateFocus(diff); // (in combat too: the rest of `regenerate` is out of it)
        // Finishing a cast can release possession (the last Black Dragon Egg).
        if (!me.alive || me.petData is null)
            return;
        // A newly summoned creature can already be possessed when it gets its first tick.
        if (behaviour && !spawnRaised)
            raiseScript(Spawned());
        // A creature its script moves while a player charms it (Karazhan's chess pieces): it neither fights nor
        // follows as a pet, and its script goes on (CMaNGOS's `CanHandleCharm`).
        if (scriptedCharm)
            return tickBehaviour(diff);
        // The client's active mover is under direct possession. Only an ordered melee swing
        // and an already-started cast continue while the client drives the creature.
        if (petDirectlyControlled())
        {
            orderedOpener = 0;
            if (victim && casting_ is null)
                if (auto target = combatTarget(victim))
                    if (target.alive && canAttack(relating, target.combatRelations(me.client), me.client))
                        meleeAttackIfReady(target);
            return;
        }
        if (victim)
        {
            auto target = combatTarget(victim);
            if (!target && remoteMeleeMap() !is null && (missingVictim += diff) < 2000)
                return;
            if (!target || !target.alive || target.untouchable
                || !canAttack(relating, target.combatRelations(me.client), me.client))
                petStopAttack();
            else
            {
                return petFight(target);
            }
        }
        if (petCharging())
            return;
        regenerate(diff);
        if (react == ReactState.aggressive && pet.command != CommandState.stay && (lookTimer -= diff) <= 0 && !ownerRides())
        {
            lookTimer = 1000;
            if (petLookAround())
                return;
        }
        Position owner;
        if (!me.map.positionOf(me.petOwner, owner))
            return;
        if (pet.command == CommandState.stay)
            return petHoldStay();
        petFollow(owner);
    }

    /// Whether its owner is mounted: it keeps out of every fight so long (patch 1.6).
    private bool ownerRides()
    {
        if (auto owner = me.map.unit(me.petOwner))
            return owner.session !is null && owner.session.mounting.mounted;
        return false;
    }

    private bool petDirectlyControlled()
    {
        if (auto controller = me.map.unit(me.petOwner))
            return controller.session !is null && controller.session.pets.activeMover == me.guid;
        return false;
    }

    private void petFight(UnitRef target)
    {
        auto map = me.map;
        missingVictim = 0;
        strikeIfNear(target);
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
                castOrderedOpener(target);
            else if (!petMobilityOpener(target))
                petAutocast();
        }
        else
            orderedOpener = 0;
        if (casting_ !is null || petCharging())
            return;
        chase(target);
        if (!orderedOpener)
            meleeAttackIfReady(target);
    }

    private bool petCharging() const
    {
        return chargePath && !me.spline.finalized && me.spline.id == chargePath;
    }

    private void cancelPetOpener()
    {
        orderedOpener = 0;
        if (petCharging())
            stopMoving(me, me.map);
        chargePath = 0;
    }

    /**
     * An aggressive pet looks around: the nearest enemy (not a civilian) within its
     * attack distance and in sight. Whether it found one.
     */
    private bool petLookAround()
    {
        auto map = me.map;
        import dmangos.world.combat.relations : isEnemy;

        Creature best;
        float bestDistance = float.max;
        foreach (other; map.creaturesNear(me.position, 45))
        {
            if (other is me || !other.alive || other.petOwner || other.template_.civilian || other.ai is null)
                continue;
            const otherRelating = other.ai.relatingOf;
            if (!canAttack(relating, otherRelating, me.client) || !isEnemy(relating, otherRelating, me.client))
                continue;
            const distance = moved(me.position, other.position);
            if (distance > other.ai.attackDistanceTo(me.fighter) || distance >= bestDistance)
                continue;
            if (!map.inLineOfSight(me.position, other.position))
                continue;
            best = other;
            bestDistance = distance;
        }
        if (best is null)
            return false;
        petAttack(map.unitOf(best));
        return victim != 0;
    }

    /**
     * A spell its owner tells it to cast (`CMSG_PET_ACTION`, `CMSG_PET_CAST_SPELL`) at `target` (0: its
     * victim, or itself). An offensive opener can send the pet into range to cast it.
     */
    PetSpellOrder petCastByCommand(const(SpellInfo)* info, ulong target)
    {
        auto map = me.map;
        if (info is null || !petSpellReady(info) || !me.alive)
            return PetSpellOrder.refused;
        if (const refusal = castCheckScript(info, target)) // its spell's script (`CastChecked`)
        {
            castRefusal = cast(SpellCastResult) refusal;
            return PetSpellOrder.refused;
        }
        static if (!imported!"dmangos.clientversion".isTbc)
            if (!target && isOrderedOpener(*info))
                target = victim;
        UnitRef enemy;
        if (target && target != me.guid)
        {
            enemy = map.unit(target);
            if (!enemy)
                if (auto creature = map.creatureAt(target))
                    if (creature.petOwner != me.petOwner)
                        enemy = map.unitOf(creature);
            if (cast(bool) enemy && !canAttack(relating, enemy.relating, me.client))
                enemy = UnitRef.init;
        }
        static if (!imported!"dmangos.clientversion".isTbc)
        {
            if (petMobility(*info) == PetMobility.speed)
                target = me.guid;
            else if (enemy && enemy.alive && enemy.replica is null && isOrderedOpener(*info)
                && !petDirectlyControlled())
                return orderOpener(info, enemy);
        }
        if (!usePetSpell(info, target))
            return PetSpellOrder.refused;
        if (enemy && target != me.guid && victim != enemy.combatGuid && react != ReactState.passive)
            petAttack(enemy);
        orderedOpener = 0;
        return PetSpellOrder.started;
    }

    /// Its controller orders `info` at the spot `at` (3.3.5a: a vehicle's driver aiming its shot, the client's
    /// destination); whether it began.
    PetSpellOrder petCastAimed(const(SpellInfo)* info, Position at)
    {
        if (info is null || !petSpellReady(info) || !me.alive)
            return PetSpellOrder.refused;
        if (const refusal = castCheckScript(info, me.guid))
        {
            castRefusal = cast(SpellCastResult) refusal;
            return PetSpellOrder.refused;
        }
        if (!castAimed(info, at, triggered: false))
            return PetSpellOrder.refused;
        startPetCooldown(info);
        return PetSpellOrder.started;
    }

    private static bool isOrderedOpener(const ref SpellInfo info)
    {
        import std.algorithm.searching : canFind;

        return info.implicitTargetA[].canFind(ImplicitTarget.enemy)
            || info.casting.implicitTargetB[].canFind(ImplicitTarget.enemy);
    }

    private PetSpellOrder orderOpener(const(SpellInfo)* info, UnitRef enemy)
    {
        auto map = me.map;
        orderedOpener = 0;
        if (tryOrderedOpener(info, enemy))
        {
            if (victim != enemy.combatGuid && react != ReactState.passive)
                petAttack(enemy);
            return PetSpellOrder.started;
        }
        if (react == ReactState.passive || !canApproachForOpener())
            return PetSpellOrder.refused;
        petAttack(enemy);
        orderedOpener = info.id;
        return PetSpellOrder.approaching;
    }

    private void castOrderedOpener(UnitRef target)
    {
        const info = lore is null ? null : lore.spellInfo(orderedOpener);
        if (info is null || !pet.knows(orderedOpener) || !petSpellReady(info))
        {
            orderedOpener = 0;
            return;
        }
        const started = tryOrderedOpener(info, target);
        if (!started && canApproachForOpener())
            return;
        orderedOpener = 0;
        if (started)
            teachFromPetSpell(info.id);
        else if (auto owner = me.map.unit(me.petOwner))
            owner.tell(imported!"dmangos.protocol.spell".petCastFailed(info.id, castRefusal, castNeedsOf(info)));
    }

    private bool tryOrderedOpener(const(SpellInfo)* info, UnitRef target)
    {
        if (!me.map.inLineOfSight(me.position, target.position))
        {
            castRefusal = SpellCastResult.lineOfSight;
            return false;
        }
        if (usePetSpell(info, target.combatGuid))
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

    private bool usePetSpell(const(SpellInfo)* info, ulong target)
    {
        auto map = me.map;
        const before = me.spline.id;
        if (!castSpell(info, target, 0))
            return false;
        static if (!imported!"dmangos.clientversion".isTbc)
            if (info.hasEffect(SpellEffect.charge) && me.spline.showable && me.spline.id != before)
                chargePath = me.spline.id;
        startPetCooldown(info);
        return true;
    }

    /// The shortest pause its creature's spell list gives `spell`, in milliseconds (0: none, or a true pet).
    private int listedPause(uint spell)
    {
        if (lore is null || me.petData !is null)
            return 0;
        foreach (const ref entry; lore.spellList(spellListChosen ? spellListChosen : me.template_.spellList))
            if (entry.spell == spell)
                return cast(int) entry.repeatMin;
        return 0;
    }

    /**
     * Its cooldown for `info` begins; its owner's bar shows it (`Creature::AddCooldown`: `SMSG_SPELL_COOLDOWN` with
     * the pet, the spell and its recovery time).
     */
    package void startPetCooldown(const(SpellInfo)* info)
    {


        int recovery = info.recoveryTime, categoryRecovery = info.categoryRecoveryTime;
        if (auto modOwner = petModOwner()) // its owner's talents (Improved Lash of Pain)
        {
            import dmangos.world.spells.modifiers : SpellModOp;

            recovery = modOwner.petAuras.spellMod(SpellModOp.cooldown, info, recovery, me);
            categoryRecovery = modOwner.petAuras.spellMod(SpellModOp.cooldown, info, categoryRecovery, me);
        }
        // A charmed creature's spell has often no cooldown of its own, only the pause of its spell list.
        if (recovery <= 0 && categoryRecovery <= 0)
            recovery = listedPause(info.id);
        const cooldown = recovery > categoryRecovery ? recovery : categoryRecovery;
        if (cooldown <= 0)
            return;
        petCooldowns[info.id] = cooldown;
        if (info.category && categoryRecovery > 0)
            petCategoryCooldowns[info.category] = categoryRecovery;
        if (auto owner = me.map.unit(me.petOwner))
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

    private bool petMobilityOpener(UnitRef target)
    {
        static if (imported!"dmangos.clientversion".isTbc)
            return false;
        else
        {
            // Blizzard 1.7.0 notes: smarter Dash/Dive usage. A speed boost is useful while closing to melee.
            if (pet.type != PetType.hunter || !combatMovement_ || me.immobilized
                || canReachWithMelee(me.fighter, target.fighter) || !me.map.inLineOfSight(me.position, target.position))
                return false;
            return petAutocast(PetMobility.charge) || petAutocast(PetMobility.speed);
        }
    }

    /// The spells it casts by itself, when ready.
    private bool petAutocast(PetMobility use = PetMobility.none)
    {
        auto map = me.map;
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
            if (usePetSpell(info, target))
            {
                teachFromPetSpell(s.spell);
                return true;
            }
        }
        return false;
    }

    private void teachFromPetSpell(uint id)
    {
        if (auto owner = me.map.unit(me.petOwner))
            if (owner.session !is null)
                owner.session.pets.castSpell(id);
    }

    /// Back to where it was told to stay.
    private void petHoldStay()
    {
        auto map = me.map;
        if (!pet.hasStay)
        {
            pet.hasStay = true;
            pet.stayAt = me.position;
            return;
        }
        me.refreshSwimming(map);
        bool underwater;
        const at = pet.stayAt;
        const destination = followDestination(me, map, at, at.x, at.y, underwater);
        const vertical = underwater || me.movement.has(MovementFlags.swimming);
        if (moved(me.position, Position(destination.x, destination.y, destination.z), vertical) < 1
            || !me.spline.finalized)
            return;
        launchHabitatPath(me, map, destination, underwater, walk: false);
    }

    /// To its place beside its owner, setting off again when it moved on.
    private void petFollow(Position owner)
    {
        auto map = me.map;
        const angle = owner.orientation + petFollowAngle;
        const x = owner.x + petFollowDistance * cos(angle), y = owner.y + petFollowDistance * sin(angle);
        me.refreshSwimming(map);
        bool underwater;
        const destination = followDestination(me, map, owner, x, y, underwater);
        const vertical = underwater || me.movement.has(MovementFlags.swimming);
        const close = moved(me.position, Position(destination.x, destination.y, destination.z), vertical) < 1;
        if (close)
        {
            if (!me.spline.finalized && moved(followedTo, owner, vertical) > 0.5f)
                stopMoving(me, map);
            else if (me.spline.finalized && abs(me.position.orientation - owner.orientation) > 0.1f)
                me.movement.position.orientation = owner.orientation;
            return;
        }
        if (!me.spline.finalized && moved(followedTo, owner, vertical) < 1)
            return;
        followedTo = owner;
        // As fast as its owner runs, to keep up; a creature's walks beside it when it walks (TrinityCore issue 12817).
        auto leader = cast(const(Creature)) map.findObject(me.petOwner);
        const strolls = leader !is null && leader.movement.has(MovementFlags.walkMode) && moved(me.position, owner, vertical) < 15;
        launchFollowPath(me, map, destination, underwater, walk: strolls, owner.orientation);
    }
}
