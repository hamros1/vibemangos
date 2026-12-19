/**
 * `MemoryWorldDatabase`, the tests' `WorldDatabase`: friends, groups, the calendar, and pets. Mixed into that class,
 * these use its tables and its module's imports (`dmangos.world.data.database.memory`).
 */
module dmangos.world.data.database.memorysocial;

/// `SocialStore` in memory.
package mixin template MemorySocialStore()
{
    CalendarEventRecord calendarEvent(uint id)
    {
        auto e = calendarRows.get(id, CalendarEventRecord.init);
        e.invites = e.invites.map!(delegate CalendarInviteRecord(i) { // what a join reads of the character
            if (auto c = i.invitee in loadable)
                i.level = cast(ubyte) c.level;
            foreach (guild, ref g; guildRows)
                foreach (ref m; g.members)
                    if (m.guid == i.invitee)
                        i.guild = guild;
            return i;
        }).array;
        return e;
    }
    CalendarEventRecord[] calendarEvents(uint player, uint guild)
    {
        CalendarEventRecord[] found;
        foreach (id; calendarRows.keys)
        {
            auto e = calendarEvent(id);
            e.invites = e.invites.filter!(i => i.invitee == player).array;
            if (e.creator == player || (e.guild && e.guild == guild) || e.invites.length)
                found ~= e;
        }
        return found;
    }
    uint addCalendarEvent(const ref CalendarEventRecord event)
    {
        CalendarEventRecord e = event.copy;
        e.id = cast(uint) calendarRows.length + 1;
        calendarRows[e.id] = e;
        return e.id;
    }
    void saveCalendarEvent(const ref CalendarEventRecord event)
    {
        if (auto e = event.id in calendarRows)
        {
            auto invites = e.invites;
            *e = event.copy;
            e.invites = invites;
        }
    }
    void deleteCalendarEvent(uint id) { calendarRows.remove(id); }
    void saveCalendarInvite(uint event, const ref CalendarInviteRecord invite)
    {
        deleteCalendarInvite(event, invite.invitee);
        if (auto e = event in calendarRows)
            e.invites ~= invite;
    }
    void deleteCalendarInvite(uint event, uint invitee)
    {
        if (auto e = event in calendarRows)
            e.invites = e.invites.filter!(i => i.invitee != invitee).array;
    }
    void purgeCalendar(long before)
    {
        foreach (id; calendarRows.keys)
            if (calendarRows[id].date < before)
                calendarRows.remove(id);
    }

    GroupRecord[] loadGroups()
    {
        return groups.values;
    }

    void createGroup(const ref GroupRecord group)
    {
        groupLootTurns.remove(group.id);
        GroupRecord row = cast(GroupRecord) group;
        row.members = null;
        groups[group.id] = row;
    }

    void updateGroup(const ref GroupRecord group)
    {
        auto row = &groups[group.id];
        auto members = row.members;
        *row = cast(GroupRecord) group;
        row.members = members;
    }

    void deleteGroup(uint groupId)
    {
        groupLootTurns.remove(groupId);
        groups.remove(groupId);
    }

    void addGroupMember(uint groupId, const GroupMemberRecord member)
    {
        groups[groupId].members ~= member;
    }

    void updateGroupMember(const GroupMemberRecord member)
    {
        foreach (ref group; groups)
            foreach (ref m; group.members)
                if (m.guid == member.guid)
                    m = member;
    }

    void removeGroupMember(uint guid)
    {
        import std.algorithm.mutation : remove;

        foreach (ref group; groups)
            group.members = group.members.remove!(m => m.guid == guid);
    }
    SocialRow[] loadSocial(uint player)
    {
        SocialRow[] rows;
        foreach (other, flags; socialRows.get(player, null))
            rows ~= SocialRow(other, flags, socialNotes.get(player, null).get(other, ""));
        return rows;
    }
    void saveSocial(uint player, uint other, ubyte flags)
    {
        if (flags)
            socialRows.require(player, null)[other] = flags;
        else
        {
            if (auto rows = player in socialRows)
                (*rows).remove(other);
            if (auto notes = player in socialNotes)
                (*notes).remove(other);
        }
    }
    void saveSocialNote(uint player, uint other, string note)
    {
        if (other in socialRows.get(player, null))
            socialNotes.require(player, null)[other] = note;
    }
    bool isIgnoring(uint player, uint other)
    {
        return (socialRows.get(player, null).get(other, 0) & 2) != 0;
    }
}

/// `PetStore` in memory.
package mixin template MemoryPetStore()
{
    void savePetAuras(uint pet, const(AuraRecord)[] auras) { petAuraRows[pet] = auras.dup; }
    AuraRecord[] loadPetAuras(uint pet) { return petAuraRows.get(pet, null).dup; }
    void savePetCooldowns(uint pet, const(ulong[2])[] cooldowns) { petCooldownRows[pet] = cooldowns.dup; }
    ulong[2][] loadPetCooldowns(uint pet) { return petCooldownRows.get(pet, null).dup; }
    PetRecord[] loadPets(uint owner)
    {
        import std.algorithm.sorting : sort;

        PetRecord[] found;
        foreach (ref p; petRows)
            if (p.owner == owner)
            {
                found ~= p;
                found[$ - 1].spells = p.spells.dup;
            }
        found.sort!((a, b) => a.id < b.id);
        return found;
    }
    void savePet(const ref PetRecord pet)
    {
        auto copy = cast(PetRecord) pet;
        copy.spells = pet.spells.dup;
        petRows[pet.id] = copy;
    }
    void saveTaxiPetDismissal(uint owner, uint money, uint playerBytes2, const(ItemChange)[] changes, const PetRecord pet)
    {
        if (const saved = pet.id in petRows)
            if (saved.owner == owner && saved.slot == pet.slot)
                return;
        saveInventory(owner, money, playerBytes2, changes);
        savePet(pet);
    }
    void setPetSlot(uint owner, uint pet, uint slot)
    {
        if (auto p = pet in petRows)
            if (p.owner == owner)
                p.slot = slot;
    }
    void deletePet(uint owner, uint pet)
    {
        if (auto p = pet in petRows)
            if (p.owner == owner)
                petRows.remove(pet);
    }
    uint loadStableSlots(uint player) { return stableSlotRows.get(player, 0); }
    void saveStableSlots(uint player, uint slots) { stableSlotRows[player] = slots; }
}
