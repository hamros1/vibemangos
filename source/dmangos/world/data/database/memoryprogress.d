/**
 * `MemoryWorldDatabase`, the tests' `WorldDatabase`: a character's own state as it plays, and what it collects.
 * Mixed into that class, these use its tables and its module's imports (`dmangos.world.data.database.memory`).
 */
module dmangos.world.data.database.memoryprogress;

/// `ProgressStore` in memory.
package mixin template MemoryProgressStore()
{
    void saveSpell(uint guid, uint spell, bool active, bool disabled)
    {
        spellRows[guid][spell] = true;
        spellSaves.require(guid, null)[spell] = NewSpell(spell, active, disabled);
    }

    void deleteSpell(uint guid, uint spell)
    {
        if (auto spells = guid in spellRows)
            (*spells).remove(spell);
        if (auto spells = guid in spellSaves)
            (*spells).remove(spell);
    }

    void saveSkill(uint guid, uint skill, uint value, uint max)
    {
        if (max)
            skillRows[guid][skill] = [value, max];
        else if (auto skills = guid in skillRows)
            (*skills).remove(skill);
    }

    Nullable!CharacterData loadCharacter(uint guid)
    {
        if (auto c = guid in loadable)
            return nullable(*c);
        if (auto c = guid in characterRows)
            return nullable(withChildRows(*c));
        return Nullable!CharacterData.init;
    }

    /// A character this database made (`characterRows`) with its rows of other tables, as the database's join reads
    /// them: items by bag and slot, actions by button.
    private CharacterData withChildRows(CharacterData c)
    {
        import std.algorithm.sorting : sort;

        c.name = characterOwner(c.guid).get.name;
        c.items = null;
        foreach (guid, owner; itemOwners)
            if (owner == c.guid && (guid in looseItems) is null)
                c.items ~= itemRows[guid];
        c.items.sort!((a, b) => a.bag != b.bag ? a.bag < b.bag : a.slot < b.slot);
        c.skills = null;
        foreach (skill, row; skillRows.get(c.guid, null))
            c.skills ~= NewSkill(skill, row[0], row[1]);
        c.spells = spellSaves.get(c.guid, null).values;
        c.quests = questRows.get(c.guid, null).values;
        c.rewardedQuests = null;
        foreach (ref q; c.quests)
            if (q.rewarded)
                c.rewardedQuests[q.quest] = true;
        c.actions = actionRows.get(c.guid, null).values;
        c.actions.sort!((a, b) => a.button < b.button);
        c.hasHomeBind = (c.guid in homeBinds) !is null;
        c.homeBind = homeBinds.get(c.guid, HomeBind.init);
        if (auto t = c.account in tutorialSaves)
            c.tutorials = *t;
        return c;
    }

    void updateHomeBind(uint guid, const HomeBind bind)
    {
        homeBinds[guid] = bind;
    }

    void insertHomeBind(uint guid, const HomeBind bind)
    {
        homeBinds[guid] = bind;
    }

    void saveProgress(const ref CharacterProgress progress)
    {
        progressSaves ~= progress;
        if (auto c = progress.guid in characterRows)
            applyProgress(*c, progress);
    }

    /// `saveProgress`'s columns of the `characters` row.
    private static void applyProgress(ref CharacterData c, const ref CharacterProgress p)
    {
        import std.array : split;
        import std.conv : to;
        import std.datetime.systime : Clock;

        static foreach (field; ["position", "map", "zone", "totalTime", "levelTime", "health", "power", "actionBars",
                "cinematic", "level", "xp", "money", "exploredZones", "ammoId", "restBonus", "playerFlags",
                "deathExpireTime", "taxiPath", "drunk", "extraFlags"])
            __traits(getMember, c, field) = __traits(getMember, p, field);
        c.atLogin = (c.atLogin & 1) | p.atLogin;
        c.logoutResting = p.resting;
        c.logoutTime = Clock.currTime.toUnixTime;
        c.taxiMask = c.taxiMask.init;
        foreach (i, word; p.taxiMask.split)
            if (i < c.taxiMask.length)
                c.taxiMask[i] = word.to!uint;
    }

    void setActionButton(uint guid, ubyte button, uint action, ubyte type)
    {
        actionButtonWrites ~= [guid, uint(button), action, uint(type)];
        if (action)
            actionRows.require(guid, null)[button] = CreateAction(button, action, type);
        else if (auto buttons = guid in actionRows)
            (*buttons).remove(button);
    }

    void saveCorpse(const ref CorpseRecord c) { corpses[c.player] = c; }
    void saveAuras(uint player, const(AuraRecord)[] auras) { auraRows[player] = auras.dup; }
    private uint[uint] hunterMarkLives;
    void advanceHunterMarkLife(uint player) { hunterMarkLives[player] = loadHunterMarkLife(player) + 1; }
    uint loadHunterMarkLife(uint player) { return hunterMarkLives.get(player, 0); }
    void saveTalentReset(uint player, uint cost, long time) { talentResets[player] = [cost, time]; }
    void saveAppearance(uint player, uint playerBytes, uint playerBytes2) { appearances[player] = [playerBytes, playerBytes2]; }
    void loadTalentReset(uint player, out uint cost, out long time)
    {
        if (auto r = player in talentResets)
        {
            cost = cast(uint)(*r)[0];
            time = (*r)[1];
        }
    }
    void saveCooldowns(uint player, const(CooldownRecord)[] cooldowns) { cooldownRows[player] = cooldowns.dup; }
    CooldownRecord[] loadCooldowns(uint player) { return cooldownRows.get(player, null).dup; }
    AuraRecord[] loadAuras(uint player) { return auraRows.get(player, null).dup; }
    void saveReputation(uint player, const(ReputationRecord)[] rows)
    {
        foreach (ref r; rows)
            reputationRows.require(player, null)[r.faction] = r;
    }
    ReputationRecord[] loadReputation(uint player) { return reputationRows.get(player, null).values; }
    void saveQuestStatus(uint player, const(QuestStatus)[] quests)
    {
        foreach (ref q; quests)
            if (q.status == QuestState.none && !q.rewarded) // as the database does: the row goes
            {
                if (auto rows = player in questRows)
                    (*rows).remove(q.quest);
            }
            else
            {
                QuestStatus row = q;
                row.changed = false; // (not a column)
                questRows.require(player, null)[q.quest] = row;
            }
    }
    void deleteCorpse(uint player) { corpses.remove(player); }
    Nullable!CorpseRecord loadCorpse(uint player)
    {
        if (auto c = player in corpses)
            return Nullable!CorpseRecord(*c);
        return Nullable!CorpseRecord.init;
    }
    ubyte loadDungeonDifficulty(uint player) { return dungeonDifficulties.get(player, 0); }
    void saveDungeonDifficulty(uint player, ubyte difficulty) { dungeonDifficulties[player] = difficulty; }
    ubyte loadRaidDifficulty(uint player) { return raidDifficulties.get(player, 0); }
    void saveRaidDifficulty(uint player, ubyte difficulty) { raidDifficulties[player] = difficulty; }

    string loadPlayerSummons(uint player) { return playerSummons.get(player, null); }
    string loadGmSession(uint player) { return gmSessions.get(player, null); }

    void saveGmSession(uint player, string state)
    {
        if (state.length)
            gmSessions[player] = state;
        else
            gmSessions.remove(player);
    }

    void savePlayerSummons(uint player, string state)
    {
        if (state.length)
            playerSummons[player] = state;
        else
            playerSummons.remove(player);
    }

    void savePlayerRecovery(const ref CharacterProgress progress, string state)
    {
        saveProgress(progress);
        savePlayerSummons(progress.guid, state);
    }
}

/// `CollectionStore` in memory.
package mixin template MemoryCollectionStore()
{
    uint[6] loadGlyphs(uint player) { return glyphs.get(player, (uint[6]).init); }
    uint[] loadTransmogLooks(uint owner) { return transmogAppearances.get(owner, null).keys; }
    void saveTransmogLook(uint, uint owner, uint entry) { transmogAppearances[owner][entry] = true; }
    uint[] loadLegacy(uint account, bool hardcoreOnly)
    {
        auto ids = legacyRows[1].get(account, null).keys;
        return hardcoreOnly ? ids : ids ~ legacyRows[0].get(account, null).keys;
    }
    void saveLegacy(uint, uint account, uint id, bool hardcore) { legacyRows[hardcore][account][id] = true; }

    string loadTalentGroups(uint player) { return talentGroups.get(player, null); }

    AchievementRecords loadAchievements(uint player)
    {
        auto records = achievements.get(player, AchievementRecords.init);
        return AchievementRecords(records.earned.dup, records.counters.dup, records.moved.dup);
    }

    void saveAchievement(uint player, uint achievement, uint date)
    {
        achievements.require(player).earned[achievement] = date;
    }

    void saveCriterion(uint player, uint criteria, ulong counter, uint date)
    {
        auto records = &achievements.require(player);
        records.counters[criteria] = counter;
        records.moved[criteria] = date;
    }

    void saveTalentGroups(uint player, string state)
    {
        if (state.length)
            talentGroups[player] = state;
        else
            talentGroups.remove(player);
    }

    void saveGlyph(uint player, uint slot, uint glyph)
    {
        if (player !in glyphs)
            glyphs[player] = (uint[6]).init;
        glyphs[player][slot] = glyph;
    }

    EquipmentSetRecord[] loadEquipmentSets(uint player)
    {
        import std.algorithm : sort;

        EquipmentSetRecord[] sets;
        if (auto mine = player in equipmentSets)
            sets = mine.values;
        sets.sort!((a, b) => a.index < b.index);
        return sets;
    }

    void saveEquipmentSet(uint player, const ref EquipmentSetRecord set) { equipmentSets[player][set.index] = set; }

    void deleteEquipmentSet(uint player, uint index)
    {
        if (auto mine = player in equipmentSets)
            (*mine).remove(index);
    }
}
