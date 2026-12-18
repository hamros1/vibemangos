/// A player's control of a possessed creature or vehicle and requests to cast its spells. Part of Pets.
module dmangos.world.creatures.petspellorders;

package mixin template PetSpellOrders()
{
    import dmangos.clientversion : isWotlk;
    import dmangos.protocol.combat : aiReaction;
    import dmangos.protocol.pet : ClientPetCastSpell;
    import dmangos.protocol.spell : petCastFailed;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.creatures.petai : PetSpellOrder;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session : Handles, WorldState;
    import dmangos.protocol.opcodes : Opcode;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import dmangos.world.spells : castNeedsOf;
    import dmangos.world.vehicles.data : vehicleAimRange;

    /// The unit the client moves while possessing a creature. Zero while the client moves its own player.
    package(dmangos.world) ulong activeMover;
    private bool driving; // the charm is a vehicle the player drives (`takeCharm`)

    private void possessBegins(Creature creature)
    {
        import dmangos.protocol.movement : clientControlUpdate;
        import dmangos.world.creatures.motion : stopMoving;

        stopMoving(creature, me.map);
        activeMover = creature.guid;
        me.deliver(clientControlUpdate(creature.guid, enabled: true));
        if (driving)
            me.spells.combo.setVehicle(creature.guid);
        else
            me.spells.seeFrom(creature.guid);
    }

    private void possessEnds(Creature creature)
    {
        import dmangos.protocol.movement : clientControlUpdate;

        activeMover = 0;
        me.deliver(clientControlUpdate(creature.guid, enabled: false));
        if (driving)
            me.spells.combo.setVehicle(0);
        else
            me.spells.seeFrom(0);
        driving = false;
    }

    /// The dead `pet`'s owner orders its `spell`: Heart of the Phoenix, "miraculously return to life with full health", if
    /// it has it and its cooldown is over. Whether it returned.
    private bool phoenix(Creature pet, uint spell)
    {
        import dmangos.world.creatures.petrules : heartOfThePhoenix;

        const heart = env.worldData.spells.spell(heartOfThePhoenix);
        if (!isWotlk || spell != heartOfThePhoenix || heart is null || !petState().knows(spell)
                || !pet.ai.petSpellReady(heart))
            return false;
        reviveDead(100);
        if (pet_ is null || !pet_.alive)
            return false;
        pet_.ai.startPetCooldown(heart);
        return true;
    }

    /// The player's `totem` stands in its `slot`.
    private void totemStands(size_t slot, Creature totem)
    {
        import dmangos.world.spells.wotlktotems : stoneclawShields;

        totems[slot] = totem.guid;
        stoneclawShields(me, totem);
    }

    /// A pet's target, or the spot a driver aims its vehicle at.
    private void castOrdered(Creature pet, uint spell, ulong target, Position aimed = Position(float.nan))
    {
        auto state = petState();
        if (!state.knows(spell))
            return;
        const info = env.worldData.spells.spell(spell);
        if (info is null || info.isPassive)
            return;
        if (!pet.ai.petSpellReady(info))
            return; // not ready: nothing said (`HandlePetCastSpellOpcode`)
        const result = !aimed.isFinite ? pet.ai.petCastByCommand(info, target)
            : pet.position.distanceSq(aimed) <= (vehicleAimRange(*info, env.worldData, env.clientData) + 5) ^^ 2
            ? pet.ai.petCastAimed(info, aimed) : PetSpellOrder.refused;
        if (result == PetSpellOrder.started)
            castSpell(spell);
        if (result != PetSpellOrder.refused)
            me.deliver(aiReaction(pet.guid, 2)); // AI_REACTION_HOSTILE
        else // why not, to the owner (`Spell::SendCastResult` of a pet's cast; 2.4.3 has its own opcode, no cast count)
        {
            me.deliver(petCastFailed(spell, pet.ai.castRefusal, castNeedsOf(info)));
        }
    }

    /// The client casts a spell from the pet's spellbook.
    @Handles(Opcode.CMSG_PET_CAST_SPELL, WorldState.inWorld)
    void handlePetCastSpell(const ClientPetCastSpell request)
    {
        const guid = request.guid, spell = request.spell;
        SpellTargets targets = request.targets;
        auto pet = ownNamed(guid);
        if (pet is null || !pet.alive)
            return pet is null ? cast(void) 0 : cast(void) phoenix(pet, spell);
        static if (isWotlk) // a vehicle's shot aimed at a spot (its missile's trajectory follows: not read)
            if ((targets.mask & TargetFlags.destLocation) && !targets.unit)
            {
                if (fleet.resolveSpellDestination(me.map, request.destinationTransport, targets.dest))
                    castOrdered(pet, spell, 0, Position(targets.dest[0], targets.dest[1], targets.dest[2]));
                return;
            }
        castOrdered(pet, spell, targets.unit);
    }
}
