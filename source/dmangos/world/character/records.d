/**
 * The character's saved records beside its `characters` row, in one list: when each is read as the player enters
 * the world, and how each is saved (design audit C1). Login, an arrival from another node and the saves all go
 * through it, so a record read is a record saved: each `final switch` below names every record.
 */
module dmangos.world.character.records;

/// A record of the character saved beside its row.
enum Record
{
    cooldowns,         /// spell and category cooldowns still running (`character_spell_cooldown`)
    talentReset,       /// the next talent reset's price and the last one's time
    social,            /// friends and ignored players (`character_social`)
    battleground,      /// the copy it is in and where it entered from (`character_battleground_data`)
    auras,             /// auras on it (`character_aura`)
    honor,             /// honor kills and the honor columns
    enchantmentTimers, /// temporary enchantments' time left (on its items)
    itemDurations,     /// timed items' time left (on its items)
    quests,            /// the quest log and the quests rewarded (`character_queststatus`)
    reputation,        /// standing with each faction (`character_reputation`)
}

/// When a record is read as the player enters the world. Login reads each group at its point (packets it sends
/// need them); an arrival from another node reads them all at once, in this order.
enum RecordsRead
{
    withRow,         /// with the character's row, as the player is made (`makePlayer`)
    beforeSpellbook, /// before the spellbook is sent, which shows the cooldowns
    beforeMap,       /// before the first map packets, which need the battleground copy's world states
    inWorld,         /// once the player is in the world
}

/// Why the records are saved.
enum SaveOccasion
{
    periodic, /// the session's save timer, a GM's `.save`, or a move to another node
    leaving,  /// the player leaves the world (`leaveWorld`)
}

/// When `record` is read.
RecordsRead readAt(Record record) pure nothrow @nogc @safe
{
    final switch (record)
    {
    case Record.cooldowns, Record.talentReset, Record.social:
        return RecordsRead.beforeSpellbook;
    case Record.battleground:
        return RecordsRead.beforeMap;
    case Record.auras, Record.honor, Record.enchantmentTimers, Record.itemDurations:
        return RecordsRead.inWorld;
    case Record.quests, Record.reputation:
        return RecordsRead.withRow;
    }
}

/// Reading and saving the records, mixed into `Character`.
mixin template SavedRecords()
{
    import dmangos.world.character.records : Record, RecordsRead, SaveOccasion, readAt;

    /**
     * Reads the records read at `when` (`readSaved`: a record that cannot be read is left out, and not saved over).
     * `offlineSeconds`: how long the character was logged out (timed items that run in real time lose it; 0 for an
     * arrival); `recovered`: a gateway's recovery, whose checkpoints supply some auras.
     */
    package(dmangos.world) void readRecords(RecordsRead when, long offlineSeconds = 0, bool recovered = false)
    {
        import std.traits : EnumMembers;

        static foreach (record; EnumMembers!Record)
            if (readAt(record) == when)
                readSaved(() => readRecord(record, offlineSeconds, recovered));
    }

    /// Saves every record, in their order (`SaveOccasion`); `battleground` waits on leaving (`leaveWorld`).
    package(dmangos.world) void saveRecords(SaveOccasion occasion)
    {
        import std.traits : EnumMembers;

        static foreach (record; EnumMembers!Record)
            if (!(occasion == SaveOccasion.leaving && record == Record.battleground))
                saveRecord(record, occasion);
    }

    private void readRecord(Record record, long offlineSeconds, bool recovered)
    {
        final switch (record)
        {
        case Record.cooldowns:
            return spells.cooldowns.load();
        case Record.talentReset:
            return talents.loadTalentReset();
        case Record.social:
            return contacts.loadSocial();
        case Record.battleground:
            return battlefield.load();
        case Record.auras:
            return auras.load(recovered);
        case Record.honor:
            return honor.load();
        case Record.enchantmentTimers:
            return enchanting.loadEnchantmentTimers();
        case Record.itemDurations:
            return itemUse.loadItemDurations(offlineSeconds);
        case Record.quests, Record.reputation:
            return; // read with the row (`makePlayer`: `loadQuestLog`, `loadedReputation`)
        }
    }

    /// Saves `record`. Those written as they change (the talent reset, the friends list) have nothing to save here.
    package(dmangos.world) void saveRecord(Record record, SaveOccasion occasion)
    {
        final switch (record)
        {
        case Record.cooldowns:
            return spells.cooldowns.save();
        case Record.talentReset, Record.social:
            return; // written as they change (`saveTalentReset`, the social packets)
        case Record.battleground:
            return battlefield.save();
        case Record.auras:
            // Leaving dead, its auras are not saved: the rows saved while it lived stay (as since auras were saved).
            if (occasion == SaveOccasion.leaving && state.deathState != imported!"dmangos.world.character.player".DeathState.alive)
                return;
            return auras.saveAuras();
        case Record.honor:
            return honor.save();
        case Record.enchantmentTimers:
            return enchanting.saveEnchantmentTimes();
        case Record.itemDurations:
            return itemUse.saveItemDurations();
        case Record.quests:
            return quests.save();
        case Record.reputation:
            return reputations.saveReputation();
        }
    }
}

unittest
{
    import std.traits : EnumMembers;

    // Login reads the groups in the order of `RecordsRead`; the records of a group in the order of `Record`.
    RecordsRead last;
    foreach (record; EnumMembers!Record)
        if (readAt(record) != RecordsRead.withRow)
        {
            assert(readAt(record) >= last, "the records are listed in the order they are read");
            last = readAt(record);
        }
}
