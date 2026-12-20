/**
 * `MemoryWorldDatabase`, the tests' `WorldDatabase`: characters as rows: the list, creation, names, deletion, who
 * plays one. Mixed into that class, these use its tables and its module's imports
 * (`dmangos.world.data.database.memory`).
 */
module dmangos.world.data.database.memorycharacters;

/// `CharacterStore` in memory.
package mixin template MemoryCharacterStore()
{
    void claimCharacter(uint guid, uint stream) { characterOwners[guid] = stream; }
    uint characterWriteStream(uint guid) { return characterOwners.get(guid, 0); }

    uint characterGuid(string name)
    {
        foreach (list; characterLists)
            foreach (record; list)
                if (sicmp(record.name, name) == 0)
                    return record.guid;
        foreach (guid, c; loadable)
            if (sicmp(c.name, name) == 0)
                return guid;
        return 0;
    }
    uint[] charactersFor(uint raceMask, uint quest)
    {
        uint[] found;
        foreach (guid, ref c; loadable)
            if (c.race && (raceMask & (1u << (c.race - 1))))
                if (quest == 0 || (guid in questRows && quest in questRows[guid] && questRows[guid][quest].rewarded))
                    found ~= guid;
        return found;
    }
    ubyte characterLevel(uint guid)
    {
        return cast(ubyte) loadable.get(guid, CharacterData.init).level;
    }

    void moveOfflineCharacter(uint guid, uint map, float x, float y, float z, uint zone)
    {
        if (auto c = guid in loadable)
        {
            c.map = map;
            c.zone = zone;
            c.position = Position(x, y, z, c.position.orientation);
        }
    }

    void addAtLoginFlags(uint guid, uint flags)
    {
        foreach (ref list; characterLists)
            foreach (ref record; list)
                if (record.guid == guid)
                    record.atLogin |= flags;
        if (auto c = guid in loadable)
            c.atLogin |= flags;
    }

    GmNameReview[] gmNamesToReview()
    {
        GmNameReview[] names;
        foreach (guid, ref row; loadable)
            if (row.account && !(row.atLogin & 1))
                names ~= GmNameReview(guid, row.name);
        return names;
    }

    bool gmMarkNameForChange(uint guid, string name)
    {
        if (auto row = guid in loadable)
            if (row.name == name && !(row.atLogin & 1))
            {
                addAtLoginFlags(guid, 1);
                return true;
            }
        return false;
    }

    void renameCharacter(uint guid, string newName)
    {
        foreach (n, owner; nameClaims.dup)
            if (owner == guid && n != newName.toLower)
                nameClaims.remove(n);
        foreach (ref list; characterLists)
            foreach (ref record; list)
                if (record.guid == guid)
                {
                    record.name = newName;
                    record.atLogin &= ~1u;
                }
        if (auto c = guid in loadable)
            c.name = newName;
    }

    void setOnline(uint guid, uint accountId, bool isOnline, uint realmId)
    {
        if (isOnline)
            online[guid] = true;
        else
            online.remove(guid);
    }

    void markAllOffline(uint realmId)
    {
        online = null;
    }
    uint[2] characterRaceAccount(uint guid)
    {
        if (auto c = guid in loadable)
            return [c.race, c.account];
        return [0, 0];
    }

    Nullable!NameInfo nameInfo(uint guid)
    {
        if (auto c = guid in loadable)
            return nullable(NameInfo(c.name, c.race, c.gender, c.classId));
        return Nullable!NameInfo.init;
    }

    GuidCounters highestGuids()
    {
        uint highest;
        foreach (list; characterLists)
            foreach (record; list)
                if (record.guid > highest)
                    highest = record.guid;
        uint instance;
        foreach (r; instanceRows.instances)
            if (r.id > instance)
                instance = r.id;
        foreach (realm; battlegroundCheckpoints)
            foreach (map; realm)
                foreach (id, _; map)
                    if ((id & 0x7FFF_FFFF) > instance)
                        instance = id & 0x7FFF_FFFF;
        uint pet;
        foreach (id, _; petRows)
            if (id > pet)
                pet = id;
        uint item, mail;
        foreach (id, _; itemRows)
            if (id > item)
                item = id;
        foreach (id, _; mails)
            if (id > mail)
                mail = id;
        return GuidCounters(highest + 1, item + 1, mail + 1, 1, instance + 1, pet + 1);
    }

    bool claimName(string name, uint guid)
    {
        import std.uni : toLower;

        if (const owner = name.toLower in nameClaims)
            return *owner == guid;
        if (const owner = characterGuid(name))
            if (owner != guid)
                return false;
        nameClaims[name.toLower] = guid;
        return true;
    }

    bool nameTaken(string name) { return characterGuid(name) != 0; }

    uint realmCharacterCount(uint accountId)
    {
        return cast(uint) characterLists.get(accountId, null).length;
    }

    ubyte[2][] characterClassLevels(uint accountId)
    {
        ubyte[2][] all;
        foreach (record; characterLists.get(accountId, null))
            all ~= [record.classId, record.level];
        return all;
    }

    uint[] accountSpells(uint accountId)
    {
        bool[uint] all;
        foreach (record; characterLists.get(accountId, null))
            foreach (spell, _; spellRows.get(record.guid, null))
                all[spell] = true;
        return all.keys;
    }

    uint[] accountRewardedQuests(uint accountId)
    {
        bool[uint] all;
        foreach (record; characterLists.get(accountId, null))
            foreach (quest, ref status; questRows.get(record.guid, null))
                if (status.rewarded)
                    all[quest] = true;
        return all.keys;
    }

    uint[] accountItems(uint accountId)
    {
        bool[uint] owners, all;
        foreach (record; characterLists.get(accountId, null))
            owners[record.guid] = true;
        foreach (guid, owner; itemOwners)
            if (owner in owners)
                if (const item = guid in itemRows)
                    all[item.entry] = true;
        return all.keys;
    }

    uint[ubyte] raceCounts(ubyte level)
    {
        uint[ubyte] counts;
        foreach (list; characterLists)
            foreach (record; list)
                if (record.level >= level)
                    counts[record.race]++;
        return counts;
    }

    ubyte[] characterRaces(uint accountId)
    {
        import std.algorithm.iteration : map;
        import std.array : array;

        return characterLists.get(accountId, null).map!(record => record.race).array;
    }

    void saveNewCharacter(const ref NewCharacter character, bool insertTutorialData)
    {
        saved[character.guid] = cast(NewCharacter) character;
        characterRows[character.guid] = createdRow(character);
        foreach (ref item; character.items)
        {
            itemRows[item.guid] = ItemRecord(item.containerGuid, item.slot, item.guid, item.entry, 0, 0, item.count,
                item.duration, CharacterStatements.chargesText(item.charges), item.flags,
                CharacterStatements.emptyEnchantments, 0, item.durability, 0);
            itemOwners[item.guid] = character.guid;
        }
        foreach (ref spell; character.spells)
            spellSaves.require(character.guid, null)[spell.spell] = spell;
        foreach (ref skill; character.skills)
            skillRows.require(character.guid, null)[skill.skill] = [skill.value, skill.max];
        foreach (ref action; character.actions)
            actionRows.require(character.guid, null)[action.button] = action;
        if (insertTutorialData && (character.account in tutorialSaves) is null)
            tutorialSaves[character.account] = (uint[tutorialFields]).init;
        with (character)
            characterLists[account] ~= CharacterRecord(guid: guid, name: name, race: race, classId: classId,
                gender: gender, playerBytes: playerBytes, playerBytes2: playerBytes2, level: cast(ubyte) level,
                map: map, x: x, y: y, z: z, atLogin: atLogin, equipmentCache: equipmentCacheText);
        if (insertTutorialData)
            tutorialRows[character.account] = true;
    }

    /// The `characters` row creation writes (`CharacterStatements.saveNew`'s columns).
    private static CharacterData createdRow(const ref NewCharacter n)
    {
        import std.datetime.systime : Clock;

        CharacterData c;
        static foreach (field; ["guid", "account", "name", "race", "classId", "gender", "level", "money", "playerBytes",
                "playerBytes2", "playerFlags", "map", "cinematic", "atLogin", "zone", "health", "ammoId", "taxiMask"])
            __traits(getMember, c, field) = __traits(getMember, n, field);
        c.position = Position(n.x, n.y, n.z, n.orientation);
        c.power = n.power[0 .. 5];
        c.exploredZones = NewCharacter.exploredZonesText;
        c.watchedFaction = uint.max;
        c.logoutTime = Clock.currTime.toUnixTime;
        return c;
    }

    NameChangeResult createNamedCharacter(const ref NewCharacter character, bool insertTutorialData,
        scope bool delegate() canWrite)
    {
        if (!canWrite())
            return NameChangeResult.unavailable;
        const existing = characterOwner(character.guid);
        if (!existing.isNull) // as the database does: a retry of the same creation
            return existing.get.account == character.account && existing.get.name == character.name
                ? NameChangeResult.saved : NameChangeResult.unavailable;
        if (!claimName(character.name, character.guid))
            return NameChangeResult.taken;
        saveNewCharacter(character, insertTutorialData);
        return NameChangeResult.saved;
    }

    NameChangeResult renameNamedCharacter(uint guid, string oldName, string newName, scope bool delegate() canWrite)
    {
        auto owner = characterOwner(guid);
        if (!canWrite() || owner.isNull)
            return NameChangeResult.unavailable;
        if (owner.get.name == newName) // as the database does: a retry of the same rename
            return NameChangeResult.saved;
        if (oldName.length && owner.get.name != oldName)
            return NameChangeResult.unavailable;
        if (!claimName(newName, guid))
            return NameChangeResult.taken;
        renameCharacter(guid, newName);
        return NameChangeResult.saved;
    }

    Nullable!CharacterOwner characterOwner(uint guid)
    {
        foreach (account, list; characterLists)
            foreach (record; list)
                if (record.guid == guid)
                    return nullable(CharacterOwner(account, record.name, record.level));
        if (auto c = guid in loadable)
            return nullable(CharacterOwner(c.account, c.name, cast(ubyte) c.level));
        return Nullable!CharacterOwner.init;
    }

    void deleteCharacter(uint guid, uint accountId, DeleteOptions options, uint delegate() nextMailId)
    {
        foreach (n, owner; nameClaims.dup)
            if (owner == guid)
                nameClaims.remove(n);

        if (options.method != 1) // as the database does: an unpaid battleground reward goes with its character
        {
            foreach (key; scriptCredits.keys)
                if (scriptCredits[key].credit.player == guid)
                    scriptCredits.remove(key);
            foreach (key; battlegroundRewards.keys)
                if (key[2] == guid)
                    battlegroundRewards.remove(key);
            foreach (key; battlegroundEventRewards.keys)
                if (key[3] == guid)
                    battlegroundEventRewards.remove(key);
        }
        auto list = accountId in characterLists;
        if (list is null)
            return;
        *list = (*list).filter!(record => record.guid != guid).array;
        deleted ~= guid;
    }

    CharacterRecord[] characters(uint accountId)
    {
        return characterLists.get(accountId, null);
    }
}
