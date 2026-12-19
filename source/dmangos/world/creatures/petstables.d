/// The player's pet stable and the client requests that change it. Mixed into Pets.
module dmangos.world.creatures.petstables;

package mixin template PetStables()
{
    // -----------------------------------------------------------------------
    // Stables
    // -----------------------------------------------------------------------

    /// Whether `npc` is a stable master the player can talk to (3.3.5a: itself, under Call Stabled Pet's aura).
    private bool atStableMaster(ulong npc)
    {
        return isWotlk && npc == me.state.guid ? me.state.auras.stableOpen
            : npcs.interactable(npc, NpcFlag.stableMaster) !is null;
    }

    /// `SMSG_STABLE_RESULT`
    private void sendStableResult(StableResult result)
    {
        me.deliver(stableResult(cast(ubyte) result));
    }

    /// The stable list: the pet out (or those set aside), then the stabled ones.
    package(dmangos.world) void sendStableList(ulong npc)
    {
        StableEntry[] list;
        auto state = petState();
        auto rows = savedPets();
        if (pet_ !is null && pet_.alive && state.type == PetType.hunter)
            list ~= StableEntry(state.number, pet_.template_.entry, pet_.values.level, state.name,
                state.loyalty, 1);
        else
            foreach (ref r; rows)
                if (r.slot == PetSlot.notInSlot)
                    list ~= StableEntry(r.id, r.entry, r.level, r.name, r.loyalty, 3);
        rows.sort!((a, b) => a.slot < b.slot);
        foreach (ref r; rows)
            if (r.slot >= PetSlot.firstStable && r.slot <= PetSlot.lastStable)
                list ~= StableEntry(r.id, r.entry, r.level, r.name, r.loyalty, cast(ubyte)(r.slot + 1));
        me.deliver(stableListPacket(npc, stableSlots, list));
    }

    /// The client asks for the stable list.
    @Handles(Opcode.MSG_LIST_STABLED_PETS, WorldState.inWorld)
    void handleListStabledPets(const ClientGuid request)
    {
        if (!atStableMaster(request.guid))
            return;
        sendStableList(request.guid);
    }

    /**
     * Whether the pet out (or set aside) is a living beast that can go into the stable or out of it;
     * the reasons it cannot are told (`PetTameFailure.dead`, `notOk`).
     */
    private bool stablePetUsable(PetTameFailure notOk, out PetRecord* setAside)
    {
        if (pet_ !is null)
        {
            if (!pet_.alive)
            {
                sendTameFailure(PetTameFailure.dead);
                return false;
            }
            if (petState().type != PetType.hunter)
            {
                sendTameFailure(notOk);
                return false;
            }
            return true;
        }
        setAside = unstabledPet();
        if (setAside is null)
            return true; // nothing out: nothing to put away
        if (setAside.health == 0)
        {
            sendTameFailure(PetTameFailure.dead);
            return false;
        }
        if (setAside.type != PetType.hunter)
        {
            sendTameFailure(notOk);
            return false;
        }
        return true;
    }

    /// The client stables the pet: the pet out (or set aside) into the first free stable slot bought.
    @Handles(Opcode.CMSG_STABLE_PET, WorldState.inWorld)
    void handleStablePet(const ClientGuid request)
    {
        if (me.state.deathState != DeathState.alive || !atStableMaster(request.guid))
            return sendStableResult(StableResult.failed);
        PetRecord* setAside;
        if (!stablePetUsable(PetTameFailure.invalidCreature, setAside))
            return sendStableResult(StableResult.failed);
        if (pet_ is null && setAside is null)
            return sendStableResult(StableResult.failed);
        bool[uint] taken;
        foreach (r; savedPets())
            taken[r.slot] = true;
        uint free = PetSlot.firstStable;
        while (free in taken)
            ++free;
        if (free > stableSlots)
            return sendStableResult(StableResult.failed);
        if (pet_ !is null)
            unsummon(free);
        else
            env.worldDatabase.setPetSlot(me.state.lowGuid, setAside.id, free);
        sendStableResult(StableResult.stabled);
    }

    /// Unstabling or swapping: a stabled pet comes out; the one out takes its slot.
    private void takeOutOfStable(ulong npc, uint number)
    {
        if (!atStableMaster(npc))
            return sendStableResult(StableResult.failed);
        PetRecord wanted;
        bool found;
        foreach (r; savedPets())
            if (r.id == number && r.slot >= PetSlot.firstStable && r.slot <= PetSlot.lastStable)
            {
                wanted = r;
                found = true;
            }
        if (!found)
            return sendStableResult(StableResult.failed);
        const t = wanted.entry in env.worldData.creatureTemplates;
        if (t is null || !isTameable(*t))
            return sendStableResult(StableResult.failed);
        PetRecord* setAside;
        if (!stablePetUsable(PetTameFailure.anotherSummonActive, setAside))
            return sendStableResult(StableResult.failed);
        // The one out (or set aside) into the slot; the one wanted out of it.
        env.worldDatabase.setPetSlot(me.state.lowGuid, wanted.id, PetSlot.notInSlot);
        if (pet_ !is null)
            unsummon(wanted.slot);
        else if (setAside !is null)
            env.worldDatabase.setPetSlot(me.state.lowGuid, setAside.id, wanted.slot);
        wanted.slot = PetSlot.notInSlot;
        if (!load(wanted))
            return sendStableResult(StableResult.failed);
        sendStableResult(StableResult.unstabled);
    }

    /// ditto
    @Handles(Opcode.CMSG_UNSTABLE_PET, WorldState.inWorld)
    void handleUnstablePet(const ClientUnstablePet request)
    {
        takeOutOfStable(request.npc, request.number);
    }

    /// ditto
    @Handles(Opcode.CMSG_STABLE_SWAP_PET, WorldState.inWorld)
    void handleStableSwapPet(const ClientUnstablePet request)
    {
        takeOutOfStable(request.npc, request.number);
    }

    /// The client buys another stable slot, at `StableSlotPrices.dbc`'s price.
    @Handles(Opcode.CMSG_BUY_STABLE_SLOT, WorldState.inWorld)
    void handleBuyStableSlot(const ClientGuid request)
    {
        if (!atStableMaster(request.guid))
            return sendStableResult(StableResult.failed);
        if (stableSlots >= maxStableSlots)
            return sendStableResult(StableResult.failed);
        const price = env.clientData.stableSlotPrices.lookup(stableSlots + 1);
        const cost = Copper(price is null ? 0 : price.price);
        if (!me.state.canAfford(cost))
            return sendStableResult(StableResult.notEnoughMoney);
        stableSlots_ = stableSlots + 1;
        env.worldDatabase.saveStableSlots(me.state.lowGuid, stableSlots_);
        me.state.pay(cost);
        me.flushPlayerChanges();
        sendStableResult(StableResult.slotBought);
    }

    /// The client asks to revive a stabled pet: nothing happens.
    @Handles(Opcode.CMSG_STABLE_REVIVE_PET, WorldState.inWorld)
    void handleStableRevivePet()
    {
    }
}
