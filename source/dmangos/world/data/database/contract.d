/**
 * The contract of `WorldDatabase`: the same tests on the tests' fake (`MemoryWorldDatabase`) and on MariaDB
 * (`MySqlWorldDatabase`), so the fake cannot drift from what the database does (its order, its keys, what a REPLACE
 * or a retry does) unseen. The riskiest stores first: a character saved and loaded, its inventory, the mail, the
 * auction house, 2.4.3's guild bank, instance binds, and what a cluster's nodes fence (the write ledger, the services'
 * checkpoints, the counters they reserve).
 *
 * The MariaDB run needs a server: `DMANGOS_STORE_TEST` (`mysqlLibrary|connection`), or else the real-data run's
 * `DMANGOS_REAL_DATA` (`dataDir|mysqlLibrary|connection`). On that server it makes two scratch databases from sql/
 * (the login and characters schemas, then the server's migrations) and drops them after; without one, only the fake
 * is tested.
 */
module dmangos.world.data.database.contract;

version (unittest):

import std.algorithm.sorting : sort;
import std.array : array, split;
import std.exception : assertThrown;
import std.format : format;
import std.meta : AliasSeq;
import std.algorithm.iteration : map;
import std.algorithm.searching : startsWith;

import dmangos.clientversion : byVersion, isTbc, isWotlk;
import dmangos.cluster.services : ServiceKind;
import dmangos.mysql : ConnectionInfo, DatabaseException, MySqlConnection;
import dmangos.world.character.inventory : ItemChange, ItemRecord, ItemState;
import dmangos.world.character.player : CharacterData, CharacterProgress, HomeBind, tutorialFields;
import dmangos.world.character.playercreate : NewCharacter, NewItem, NewSkill, NewSpell;
import dmangos.world.character.quests : QuestState, QuestStatus;
import dmangos.world.character.reputation : ReputationRecord;
import dmangos.world.character.store : EquipmentSetRecord, ItemRefundRecord;
import dmangos.world.data.database;
import dmangos.world.data.database.schema : migrateRealmDatabases;
import dmangos.world.data.worlddata : CreateAction;
import dmangos.world.objects.movement : Position;
import dmangos.world.social.auctionhouse : AuctionRecord;

/// The tests, each run on a database of its own.
private alias contracts = AliasSeq!(characterRoundTrip, characterExtras, inventory, taxiDismissal, mail, auctions, guildRosters,
    instanceBinds, tickets, clusterFences);

unittest
{
    static foreach (test; contracts)
        test(new MemoryWorldDatabase, "memory");
    auto scratch = Scratch.open();
    if (scratch is null)
        return;
    scope (exit)
        scratch.drop();
    static foreach (test; contracts)
        test(scratch.database, "MariaDB");
}

/// `createNamedCharacter`, its writes allowed.
private NameChangeResult create(WorldDatabase db, const ref NewCharacter character, bool tutorials)
{
    return db.createNamedCharacter(character, insertTutorialData: tutorials, canWrite: () => true);
}

/// Scratch login and characters databases on the server the environment names (see the module's documentation).
private final class Scratch
{
    MySqlConnection admin, login, characters;
    MySqlWorldDatabase database;
    string prefix;

    /// Null where no server is named, or the schema files are not here (the tests run from the repository).
    static Scratch open()
    {
        import std.file : exists;
        import std.process : environment, thisProcessID;

        string library, connection;
        const own = environment.get("DMANGOS_STORE_TEST"), realData = environment.get("DMANGOS_REAL_DATA");
        const parts = own !is null ? own.split("|") : realData.length ? realData.split("|")[1 .. $] : null;
        if (parts.length == 2)
        {
            library = parts[0];
            connection = parts[1];
        }
        if (connection is null || !exists("sql/classiccharacters.sql"))
            return null;
        auto s = new Scratch;
        s.prefix = format!"dmangos_contract_%s"(thisProcessID);
        auto info = ConnectionInfo.parse(connection);
        s.admin = new MySqlConnection(info, library);
        foreach (part; ["_login", "_characters"])
        {
            s.admin.executeText("DROP DATABASE IF EXISTS " ~ s.prefix ~ part);
            s.admin.executeText("CREATE DATABASE " ~ s.prefix ~ part);
        }
        info.database = s.prefix ~ "_login";
        s.login = new MySqlConnection(info, library);
        info.database = s.prefix ~ "_characters";
        s.characters = new MySqlConnection(info, library);
        load(s.login, "sql/classicrealmd.sql");
        load(s.characters, "sql/classiccharacters.sql");
        static if (isTbc)
            load(s.characters, "sql/tbc-characters.sql");
        load(s.characters, "sql/character-innodb.sql");
        migrateRealmDatabases(s.login, s.characters);
        // (no world database: none of these tests reaches it)
        s.database = new MySqlWorldDatabase(s.login, s.characters, s.characters);
        s.database.prepareLedger();
        return s;
    }

    /// Runs a schema file's statements, one at a time: each ends its line with `;`.
    private static void load(MySqlConnection db, string path)
    {
        import std.file : readText;
        import std.string : lineSplitter, strip;

        string statement;
        foreach (line; readText(path).lineSplitter)
        {
            if (statement.length == 0 && (line.strip.length == 0 || line.strip.startsWith("--")))
                continue;
            statement ~= line ~ "\n";
            if (line.strip.length && line.strip[$ - 1] == ';')
            {
                db.executeText(statement);
                statement = null;
            }
        }
    }

    void drop()
    {
        login.close();
        characters.close();
        foreach (part; ["_login", "_characters"])
            admin.executeText("DROP DATABASE IF EXISTS " ~ prefix ~ part);
        admin.close();
    }
}

// --- the tests ---

/// A new character with a little of everything creation writes.
private NewCharacter newCharacter(uint guid, uint account, string name)
{
    NewCharacter c;
    c.guid = guid;
    c.account = account;
    c.name = name;
    c.race = 1;
    c.classId = 1;
    c.level = 1;
    c.money = 5;
    c.playerBytes = 0x0102_0304;
    c.playerBytes2 = 0x0200_0005;
    c.map = 0;
    c.x = -8949.95f;
    c.y = -132.493f;
    c.z = 83.5312f;
    c.orientation = 0.5f;
    c.taxiMask[0] = 2;
    c.zone = 12;
    c.health = 60;
    c.power[1] = 100;
    c.items = [NewItem(guid * 10 + 2, 2070, 4, 0, [-1, 0, 0, 0, 0], 0, 0, 0, 23),
        NewItem(guid * 10 + 1, 25, 1, 0, [0, 0, 0, 0, 0], 0, 30, 0, 15)];
    c.spells = [NewSpell(78, active: true), NewSpell(2457, active: true)];
    c.skills = [NewSkill(26, 1, 5)];
    c.actions = [CreateAction(1, 78, 0), CreateAction(0, 6603, 0)];
    return c;
}

/// `loadCharacter`, its lists in one order (the database gives skills, spells and quests in none).
private CharacterData loaded(WorldDatabase db, uint guid, string where)
{
    auto found = db.loadCharacter(guid);
    assert(!found.isNull, where ~ ": the character is not there");
    auto c = found.get;
    c.skills.sort!((a, b) => a.skill < b.skill);
    c.spells.sort!((a, b) => a.spell < b.spell);
    c.quests.sort!((a, b) => a.quest < b.quest);
    return c;
}

/// An item's row as the inventory saves it.
private ItemRecord item(uint bag, ubyte slot, uint guid, uint entry, uint count)
{
    return ItemRecord(bag, slot, guid, entry, 7, 0, count, 0, "0 0 0 0 0 ", 1, "0 0 0 ", 0, 20, 0);
}

private void characterRoundTrip(WorldDatabase db, string name)
{
    import std.datetime.systime : Clock;
    import std.math : abs;

    const where = name ~ ", a character saved and loaded";
    auto created = newCharacter(9001, 77, "Contracta");
    assert(create(db, created, tutorials: true) == NameChangeResult.saved, where);
    // a retry of the same creation is the same creation; another character can't take the name
    assert(create(db, created, tutorials: true) == NameChangeResult.saved, where ~ ": the retry");
    auto other = newCharacter(9002, 78, "Contracta");
    assert(create(db, other, tutorials: true) == NameChangeResult.taken, where ~ ": the name");
    assert(db.nameTaken("Contracta") && !db.nameTaken("Nobody"), where);

    auto c = loaded(db, 9001, where);
    assert(c.name == "Contracta" && c.account == 77 && c.race == 1 && c.classId == 1 && c.level == 1, where);
    assert(c.money == 5 && c.playerBytes == 0x0102_0304 && c.playerBytes2 == 0x0200_0005 && c.zone == 12, where);
    assert(c.position == Position(-8949.95f, -132.493f, 83.5312f, 0.5f), format!"%s: %s"(where, c.position));
    assert(c.health == 60 && c.power == [0, 100, 0, 0, 0] && c.taxiMask[0] == 2, where);
    assert(c.watchedFaction == uint.max && c.exploredZones == NewCharacter.exploredZonesText, where);
    assert(abs(c.logoutTime - Clock.currTime.toUnixTime) < 60, where ~ ": logout time");
    assert(c.items == [item(0, 15, 90_011, 25, 1), item(0, 23, 90_012, 2070, 4)].fixCreated, format!"%s: %s"(where,
        c.items));
    assert(c.spells == [NewSpell(78, active: true), NewSpell(2457, active: true)], where);
    assert(c.skills == [NewSkill(26, 1, 5)], where);
    assert(c.actions == [CreateAction(0, 6603, 0), CreateAction(1, 78, 0)], where);
    assert(!c.hasHomeBind && c.tutorials == (uint[tutorialFields]).init && c.quests.length == 0, where);

    CharacterProgress p;
    p.guid = 9001;
    p.position = Position(1.5f, -2.25f, 3.125f, 6.0f);
    p.map = 1;
    p.zone = 14;
    p.totalTime = 100;
    p.levelTime = 50;
    p.health = 70;
    p.power = [0, 90, 0, 0, 0];
    p.actionBars = 3;
    p.cinematic = 1;
    p.level = 2;
    p.xp = 30;
    p.money = 77;
    p.exploredZones = "1 " ~ NewCharacter.exploredZonesText[2 .. $];
    p.restBonus = 1.5f;
    p.resting = true;
    p.playerFlags = 0x20;
    p.deathExpireTime = 5;
    p.taxiMask = isTbc ? "3 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 " : "3 0 0 0 0 0 0 0 ";
    p.drunk = 200;
    p.extraFlags = 0x1_0000;
    db.saveProgress(p);
    c = loaded(db, 9001, where ~ ", its progress");
    assert(c.position == p.position && c.map == 1 && c.zone == 14 && c.totalTime == 100 && c.levelTime == 50, where);
    assert(c.health == 70 && c.power == p.power && c.actionBars == 3 && c.cinematic == 1 && c.level == 2, where);
    assert(c.xp == 30 && c.money == 77 && c.exploredZones == p.exploredZones && c.restBonus == 1.5f, where);
    assert(c.logoutResting && c.playerFlags == 0x20 && c.deathExpireTime == 5 && c.taxiMask[0] == 3, where);
    assert(c.drunk == 200 && c.extraFlags == 0x1_0000, where);

    db.saveSpell(9001, 100, active: false, disabled: true);
    db.deleteSpell(9001, 2457);
    db.saveSkill(9001, 95, 1, 5);
    db.saveSkill(9001, 26, 3, 5);
    db.saveSkill(9001, 95, 0, 0);
    QuestStatus started = {quest: 783, status: QuestState.incomplete, mobCount: [2, 0, 0, 0], changed: true};
    QuestStatus rewarded = {quest: 7, status: QuestState.none, rewarded: true};
    QuestStatus dropped = {quest: 9, status: QuestState.incomplete};
    db.saveQuestStatus(9001, [started, rewarded, dropped]);
    dropped.status = QuestState.none; // abandoned, never rewarded: the row goes
    db.saveQuestStatus(9001, [dropped]);
    db.setActionButton(9001, 1, 0, 0);
    db.setActionButton(9001, 2, 117, 128);
    db.insertHomeBind(9001, HomeBind(0, 12, 1, 2, 3));
    db.updateHomeBind(9001, HomeBind(1, 14, 4, 5, 6));
    db.saveTutorials(77, [1, 2, 3, 4, 5, 6, 7, 8]);
    c = loaded(db, 9001, where ~ ", its rows of other tables");
    assert(c.spells == [NewSpell(78, active: true), NewSpell(100, active: false, disabled: true)], where);
    assert(c.skills == [NewSkill(26, 3, 5)], where);
    started.changed = false; // (what loading reads is not to be saved again)
    assert(c.quests == [rewarded, started], format!"%s: %s"(where, c.quests));
    assert(c.rewardedQuests.keys == [7], where);
    assert(c.actions == [CreateAction(0, 6603, 0), CreateAction(2, 117, 128)], where);
    assert(c.hasHomeBind && c.homeBind == HomeBind(1, 14, 4, 5, 6), where);
    assert(c.tutorials == [1, 2, 3, 4, 5, 6, 7, 8], where);
    assert(db.loadCharacter(9003).isNull, where);
}

/// `ItemRecord`s as creation writes them: no creator, charges and enchantments in their text.
private ItemRecord[] fixCreated(ItemRecord[] items)
{
    import dmangos.world.character.store : CharacterStatements;

    foreach (ref i; items)
    {
        i.creator = 0;
        i.charges = CharacterStatements.chargesText(i.entry == 2070 ? [-1, 0, 0, 0, 0] : [0, 0, 0, 0, 0]);
        i.flags = 0;
        i.enchantments = CharacterStatements.emptyEnchantments;
        i.durability = i.entry == 25 ? 30 : 0;
    }
    return items;
}

/// What a character keeps beside its row: auras, cooldowns, reputation, its corpse, friends, pets, honor, the
/// battleground it left from, and 3.3.5a's achievements, glyphs, equipment sets and refunds.
private void characterExtras(WorldDatabase db, string name)
{
    const where = name ~ ", a character's other rows";
    auto created = newCharacter(9201, 92, "Contractx"), friend = newCharacter(9202, 92, "Contracty");
    assert(create(db, created, tutorials: false) == NameChangeResult.saved, where);
    assert(create(db, friend, tutorials: false) == NameChangeResult.saved, where);

    assert(db.loadHunterMarkLife(9201) == 0 && db.loadHunterMarkLife(9202) == 0, where);
    db.advanceHunterMarkLife(9201);
    db.advanceHunterMarkLife(9201);
    assert(db.loadHunterMarkLife(9201) == 2 && db.loadHunterMarkLife(9202) == 0, where);
    const aura = AuraRecord(9201, 1130, 2, [3, 0, -4], [0, 1500, 0], 1_800_000, 90_000, 5, 1, 2);
    db.saveAuras(9201, [aura]);
    assert(db.loadAuras(9201) == [aura], format!"%s: %s"(where, db.loadAuras(9201)));
    db.savePetAuras(77_001, [aura]);
    assert(db.loadPetAuras(77_001) == [aura], where ~ ": a pet's");
    const cooldown = CooldownRecord(1953, 2_000_000_000, 0, 0, 0);
    db.saveCooldowns(9201, [cooldown]);
    assert(db.loadCooldowns(9201) == [cooldown], where);
    db.saveReputation(9201, [ReputationRecord(72, 3100, 17)]);
    assert(db.loadReputation(9201) == [ReputationRecord(72, 3100, 17)], where);
    const corpse = CorpseRecord(9201, 1.5, -2.25, 3, 0.5, 1, 1000, 1);
    db.saveCorpse(corpse);
    assert(!db.loadCorpse(9201).isNull && db.loadCorpse(9201).get == corpse, where);
    db.saveSocial(9201, 9202, 1);
    db.saveSocialNote(9201, 9202, "note");
    assert(db.loadSocial(9201) == [SocialRow(9202, 1, "note")], format!"%s: %s"(where, db.loadSocial(9201)));

    PetRecord pet = {id: 77_001, entry: 416, owner: 9201, modelId: 4449, createdBySpell: 688, type: 0, level: 10,
        exp: 5, reactState: 1, loyaltyPoints: 3, loyalty: 1, xpForNextLoyalty: 4, trainingPoints: 6, name: "Imp",
        renamed: true, slot: 0, health: 100, mana: 50, happiness: 700, saveTime: 1000, actionBar: "7 2 ",
        teachSpells: "", resetCost: 0, resetTime: 0};
    pet.spells = [PetSpellRecord(3110, 1)];
    db.savePet(pet);
    const pets = db.loadPets(9201);
    assert(pets.length == 1 && pets[0].name == "Imp" && pets[0].renamed && pets[0].modelId == 4449
        && pets[0].happiness == 700 && pets[0].spells == pet.spells, format!"%s: %s"(where, pets));

    HonorColumns honor = {highestRank: 7, standing: 12, storedRating: 1234.5, storedDishonorableKills: 1,
        storedHonorableKills: 30};
    static if (isTbc)
    {
        honor.honorCurrency = 500;
        honor.knownTitles = 6;
        honor.chosenTitle = 2;
    }
    static if (isWotlk)
    {
        honor.moreTitles = [1, 2];
        honor.bonusWinDay = 9;
    }
    db.saveHonor(9201, honor, [HonorPointRecord(4, 9202, 10.5, 77, 1)]);
    const read = db.loadHonor(9201);
    assert(read.columns == honor && read.points == [HonorPointRecord(4, 9202, 10.5, 77, 1)],
        format!"%s: %s"(where, read));
    static if (byVersion!(0, 0, 1))
        arenaHonorRollover(db, 9201, where);
    BattlegroundData left = {instance: 3, team: 1, joinMap: 1, joinX: 1, joinY: 2, joinZ: 3, joinO: 0.25};
    db.saveBattlegroundData(9201, left);
    const back = db.loadBattlegroundData(9201);
    assert(back.instance == 3 && back.team == 1 && back.joinMap == 1 && back.joinY == 2 && back.joinO == 0.25,
        format!"%s: %s"(where, back));

    static if (isWotlk)
    {
        db.saveAchievement(9201, 6, 1000);
        assert(db.loadAchievements(9201).earned == [6u: 1000u], where);
        db.saveGlyph(9201, 2, 161);
        assert(db.loadGlyphs(9201) == [0, 0, 161, 0, 0, 0], where);
        EquipmentSetRecord set = {index: 1, name: "Tank", icon: "INV_Shield_06"};
        set.items[0] = 0x4000_0000_0001;
        db.saveEquipmentSet(9201, set);
        assert(db.loadEquipmentSets(9201) == [set], format!"%s: %s"(where, db.loadEquipmentSets(9201)));
        db.saveItemRefund(9201, 92_001, 100, 2, 3600);
        assert(db.loadItemRefund(92_001) == ItemRefundRecord(9201, 100, 2, 3600), where);
    }
}

private void arenaHonorRollover(WorldDatabase db, uint player, string where)
{
    const previousState = db.worldState(arenaSeasonSaveId);
    scope (exit) db.saveWorldState(arenaSeasonSaveId, previousState);
    db.saveWorldState(arenaSeasonSaveId, "before payout");
    auto old = db.loadHonor(player);
    old.columns.arenaCurrency = 700;
    db.saveHonor(player, old.columns, null);
    db.commitGuildChange((WorldDatabase current, ulong revision) {
        assert(arenaSeasonStamp(current.lockedWorldState(arenaSeasonSaveId)) == old.arenaSeason, where);
        auto awarded = current.loadHonor(player).columns;
        awarded.knownTitles |= 1UL << 29;
        awarded.moreTitles[1] |= 1UL << (134 - 128);
        current.saveHonor(player, awarded, null);
        current.saveWorldState(arenaSeasonSaveId, "after payout");
        return true;
    });
    old.columns.arenaCurrency -= 100;
    old.columns.honorCurrency += 25;
    db.saveWrathHonor(player, old.columns, null, old.arenaSeason);
    const paid = db.loadHonor(player);
    assert(paid.arenaSeason.events == "after payout" && paid.columns.arenaCurrency == 600
        && paid.columns.knownTitles & (1UL << 29), where ~ ", spending during payout");
    db.commitGuildChange((WorldDatabase current, ulong revision) {
        assert(current.lockedWorldState(arenaSeasonSaveId) == "after payout", where);
        current.resetArenaPoints();
        current.saveWorldState(arenaSeasonSaveId, "new season|1");
        return true;
    });
    db.saveWrathHonor(player, old.columns, null, old.arenaSeason);
    const result = db.loadHonor(player);
    assert(result.arenaSeason == arenaSeasonStamp("new season|1") && result.columns.arenaCurrency == 0
        && result.columns.honorCurrency == old.columns.honorCurrency && result.columns.knownTitles & (1UL << 29)
        && result.columns.moreTitles[1] & (1UL << (134 - 128)), where);
}

private void inventory(WorldDatabase db, string name)
{
    const where = name ~ ", an inventory saved";
    auto created = newCharacter(9101, 91, "Contractb");
    assert(create(db, created, tutorials: false) == NameChangeResult.saved, where);
    auto sword = loaded(db, 9101, where).items[0];
    sword.count = 1;
    sword.slot = 16;
    auto bread = loaded(db, 9101, where).items[1];
    db.saveInventory(9101, 99, 0x0300_0005, [ItemChange(ItemState.new_, item(0, 24, 91_013, 159, 5)),
        ItemChange(ItemState.changed, sword), ItemChange(ItemState.removed, bread),
        ItemChange(ItemState.unchanged, item(0, 30, 91_099, 1, 1))]);
    auto c = loaded(db, 9101, where);
    assert(c.items == [sword, item(0, 24, 91_013, 159, 5)], format!"%s: %s"(where, c.items));
    assert(c.money == 99 && c.playerBytes2 == 0x0300_0005, where);
    assert(db.looseItem(bread.guid).isNull, where ~ ": the removed item's row");

    // an item out of every inventory (the mail's), and its text
    auto letter = item(0, 0, 91_020, 8383, 1);
    letter.textId = 17;
    db.saveLooseItem(letter, 9101);
    db.saveItemText(17, "Dear Contractb,");
    auto back = db.looseItem(91_020);
    assert(!back.isNull && back.get == item(0, 0, 91_020, 8383, 1).withText(17), format!"%s: %s"(where, back));
    assert(loaded(db, 9101, where).items.length == 2, where ~ ": a loose item is no inventory's");
    assert(db.itemText(17) == "Dear Contractb," && db.itemText(18) is null, where);
    db.deleteLooseItem(91_020);
    assert(db.looseItem(91_020).isNull, where);
}

private void taxiDismissal(WorldDatabase db, string name)
{
    import std.algorithm.searching : canFind;
    import dmangos.world.creatures.pet : PetSlot;

    const where = name ~ ", a taxi dismisses a pet and returns its reagent";
    enum uint owner = 91_040, petId = 77_040, shardId = 91_041;
    auto created = newCharacter(owner, 94, "Contracttaxi");
    assert(create(db, created, tutorials: false) == NameChangeResult.saved, where);
    PetRecord pet = {id: petId, owner: owner, entry: 1860, slot: PetSlot.current, name: "Voidwalker"};
    db.savePet(pet);
    pet.slot = PetSlot.notInSlot;
    const shard = item(0, 25, shardId, 6265, 1);
    foreach (_; 0 .. 2) // the same queued write can be replayed
        db.saveTaxiPetDismissal(owner, 390, 0, [ItemChange(ItemState.new_, shard)], pet);
    auto character = loaded(db, owner, where);
    assert(db.loadPets(owner)[0].slot == PetSlot.notInSlot && character.items.canFind(shard), where);
    assert(character.money == 390, where);

    if (cast(MySqlWorldDatabase) db !is null)
    {
        // A conflicting pet id refuses the second write inside the transaction, after the inventory write.
        pet.id = 77_001; // owned by the earlier character in this fixture
        const duplicate = item(0, 26, 91_042, 6265, 1);
        assertThrown!DatabaseException(db.saveTaxiPetDismissal(owner, 280, 0, [ItemChange(ItemState.new_, duplicate)], pet));
        character = loaded(db, owner, where);
        assert(!character.items.canFind(duplicate) && character.money == 390, where ~ ": rollback");
    }
}

/// The record with its item text, and no place (a loose item has none).
private ItemRecord withText(ItemRecord i, uint text)
{
    i.textId = text;
    return i;
}

private void mail(WorldDatabase db, string name)
{
    const where = name ~ ", the mail";
    MailRecord first = {id: 3001, sender: 1, receiver: 9201, subject: "first", expireTime: 500, deliverTime: 10,
        money: 7, items: [MailItem(92_003, 30), MailItem(92_001, 10), MailItem(92_002, 20)]};
    MailRecord second = {id: 3000, messageType: 2, sender: 2, receiver: 9201, subject: "", expireTime: 500, cod: 3};
    MailRecord elsewhere = {id: 3002, sender: 1, receiver: 9202, subject: "other", expireTime: 100};
    foreach (ref m; [first, second, elsewhere])
        db.sendMail(m);
    assertThrown!DatabaseException(db.sendMail(first), where ~ ": a mail id used twice");

    auto box = db.loadMail(9201);
    assert(box.length == 2 && box[0].id == 3000 && box[1].id == 3001, format!"%s: %s"(where, box));
    assert(box[1].items == [MailItem(92_001, 10), MailItem(92_002, 20), MailItem(92_003, 30)], where ~ ": items");
    assert(box[1].subject == "first" && box[1].money == 7 && box[1].stationery == 41 && box[0].cod == 3, where);
    assert(db.mailById(3002).get.receiver == 9202 && db.mailById(4000).isNull, where);

    auto changed = first.dup;
    changed.subject = "not saved";
    changed.money = 0;
    changed.checked = 1;
    changed.expireTime = 50;
    changed.items = [MailItem(92_002, 20)];
    db.updateMail(changed);
    auto read = db.mailById(3001).get;
    assert(read.subject == "first" && read.money == 0 && read.checked == 1 && read.items == changed.items, where);

    assert(db.expiredMail(500).map!(m => m.id).array == [3001, 3002], where ~ ": expired, the oldest first");
    assert(db.expiredMail(50).length == 0, where ~ ": expired is before, not at");
    db.deleteMail(3001);
    assert(db.mailById(3001).isNull && db.loadMail(9201).length == 1, where);
}

private void auctions(WorldDatabase db, string name)
{
    const where = name ~ ", the auction house";
    auto sword = item(0, 0, 93_001, 25, 1);
    sword.enchantments = "1 2 3 ";
    db.saveLooseItem(sword, 9301);
    AuctionRecord later = {id: 4002, houseId: 1, itemGuid: 93_001, itemEntry: 25, itemCount: 1, owner: 9301,
        buyout: 100, expireTime: 1000, startBid: 10, deposit: 1, enchantments: "ignored"};
    AuctionRecord earlier = {id: 4001, houseId: 1, itemGuid: 93_002, itemEntry: 159, itemCount: 5, owner: 9301,
        expireTime: 500, startBid: 5};
    AuctionRecord elsewhere = {id: 4003, houseId: 2, itemGuid: 93_003, itemEntry: 159, owner: 9302, expireTime: 2000};
    foreach (ref a; [later, earlier, elsewhere])
        db.insertAuction(a);
    assertThrown!DatabaseException(db.insertAuction(later), where ~ ": an auction id used twice");

    auto house = db.loadAuctions(1);
    assert(house.map!(a => a.id).array == [4001, 4002], where ~ ": by id");
    assert(house[1].enchantments == "1 2 3 " && house[0].enchantments == "", where ~ ": its item's enchantments");
    assert(db.loadAuctions(0).length == 3, where);
    auto one = db.auctionById(4002);
    assert(!one.isNull && one.get.buyout == 100 && one.get.enchantments == "", where);
    auto over = db.expiredAuctions(1000).map!(a => a.id).array;
    over.sort();
    assert(over == [4001, 4002], where ~ ": over at its time");
    assert(db.maxAuctionId() == 4003, where);

    // a listing posted again (a retry) is the same listing; another item under its id is not
    AuctionRecord posted = {id: 4004, houseId: 1, itemGuid: 93_004, itemEntry: 159, owner: 9301, expireTime: 900};
    const lot = item(0, 0, 93_004, 159, 1), other = item(0, 0, 93_005, 159, 1);
    assert(db.postAuctionLot(posted, lot), where);
    assert(db.postAuctionLot(posted, lot), where ~ ": the retry");
    assert(!db.postAuctionLot(posted, other), where ~ ": another item");
    assert(!db.looseItem(93_004).isNull && db.looseItem(93_005).isNull, where);
}

private void guildRosters(WorldDatabase db, string name)
{
    const where = name ~ ", a guild roster";
    auto leader = newCharacter(9401, 94, "Contractc");
    assert(create(db, leader, tutorials: false) == NameChangeResult.saved, where);
    GuildRecord g = {id: db.nextGuildId(), name: "Contract Keepers", leader: 9401, emblem: [1, 2, 3, 4, 5],
        info: "info", motd: "motd", created: 1000};
    db.saveGuild(g);
    GuildRankRecord master = {id: 0, name: "Master", rights: 0xFFFF};
    db.saveGuildRanks(g.id, [master]);
    db.saveGuildMember(g.id, leader.guid, master.id, "pub", "off");
    const events = [GuildEventRecord(5, 1, leader.guid, 0, 3, 1100), GuildEventRecord(6, 2, leader.guid, 0, 4, 1200)];
    foreach (ref event; events)
        db.saveGuildEvent(g.id, event);

    const rosters = db.loadGuilds();
    assert(rosters.length == 1 && db.loadGuild(g.id + 1).isNull, where);
    const read = rosters[0];
    assert(read.id == g.id && read.name == g.name && read.leader == g.leader && read.emblem == g.emblem
        && read.info == g.info && read.motd == g.motd && read.created == g.created, where);
    assert(read.ranks == [master] && read.events == events, where);
    assert(read.members.length == 1, where);
    const member = read.members[0];
    assert(member.guid == leader.guid && member.rank == master.id && member.publicNote == "pub"
        && member.officerNote == "off" && member.name == leader.name && member.classId == leader.classId
        && member.level == leader.level && member.zone == leader.zone && member.account == leader.account,
        format!"%s: %s"(where, member));

    static if (isTbc)
    {
        guildBank(db, name, g.id, master, leader.guid);
        arenaRoster(db, name, leader.guid, leader.name, leader.classId);
    }
}

private void guildBank(WorldDatabase db, string name, uint guild, GuildRankRecord master, uint leader)
{
    const where = name ~ ", a guild bank";
    master.bankMoneyPerDay = 1000;
    master.tabRights[0] = 3;
    master.tabSlotsPerDay[0] = 10;
    db.saveGuildRanks(guild, [master]);
    db.saveGuildBankMoney(guild, 123_456);
    const tab = GuildBankTabRecord(0, "Tab", "icon", "text");
    db.saveGuildBankTab(guild, tab);
    const bankItems = [GuildBankItemRecord(0, 2, item(0, 0, 94_002, 25, 1)),
        GuildBankItemRecord(0, 5, item(0, 0, 94_001, 159, 20))];
    foreach (ref stored; bankItems)
        db.saveGuildBankItem(guild, stored);
    const takenOut = GuildBankItemRecord(0, 7, item(0, 0, 94_003, 25, 1));
    db.saveGuildBankItem(guild, takenOut);
    db.deleteGuildBankItem(guild, takenOut.tab, takenOut.slot);
    const taken = GuildMemberBank(60, 400, [10, 20, 30, 40, 50, 60], [9, 8, 7, 6, 5, 4]);
    db.saveGuildMemberBank(guild, leader, taken);
    const event = GuildBankEventRecord(1, 0, 3, leader, 159, 20, 1, 1300);
    db.saveGuildBankEvent(guild, event);

    auto found = db.loadGuild(guild);
    assert(!found.isNull, where);
    auto read = found.get;
    assert(read.bankMoney == 123_456 && read.ranks == [master], where);
    assert(read.members.length == 1 && read.members[0].bank == taken, where);
    assert(read.bankTabs == [tab] && read.bankEvents == [event], where);
    read.bankItems.sort!((a, b) => a.slot < b.slot);
    assert(read.bankItems == bankItems, format!"%s: %s"(where, read.bankItems));
    assert(!db.looseItem(takenOut.item.guid).isNull, where ~ ": an item taken out keeps its row");
}

private void arenaRoster(WorldDatabase db, string name, uint captain, string captainName, ubyte classId)
{
    const where = name ~ ", an arena roster";
    ArenaTeamRecord team = {id: db.nextArenaTeamId(), name: "Contract Players", captain: captain, type: 2,
        emblem: [11, 12, 13, 14, 15], rating: 1301, gamesWeek: 6, winsWeek: 4, gamesSeason: 9, winsSeason: 7, rank: 2};
    db.saveArenaTeam(team);
    auto member = ArenaTeamMemberRecord(captain, 5, 3, 8, 6, 1350);
    db.saveArenaTeamMember(team.id, member);
    member.name = captainName;
    member.classId = classId;
    team.members = [member];
    assert(db.loadArenaTeams() == [team] && db.loadArenaTeam(team.id + 1).isNull, where);
}

private void instanceBinds(WorldDatabase db, string name)
{
    import std.datetime.systime : Clock;

    const where = name ~ ", instance binds";
    db.saveInstance(5001, 33, 0, 0);
    db.saveInstance(5001, 33, 500, 0); // made again: replaced
    db.saveInstanceData(5001, "before reward");
    db.saveInstance(5002, 34, 0, 1);
    db.saveInstanceBind(group: false, owner: 9501, instance: 5001, permanent: false);
    db.saveInstanceBind(group: false, owner: 9501, instance: 5001, permanent: true); // bound again: replaced
    db.saveInstanceBind(group: false, owner: 9501, instance: 5002, permanent: false);
    db.saveInstanceBind(group: true, owner: 9502, instance: 5001, permanent: true);
    db.saveInstanceRespawn(gameObject: false, spawnGuid: 77, instance: 5001, until: 900);
    db.saveInstanceRespawn(gameObject: true, spawnGuid: 78, instance: 5001, until: 901);
    const expires = Clock.currTime.toUnixTime() + 3600;
    const chest = InstanceChestRecord(5001, 88, expires, "loot");
    const corpse = InstanceCorpseRecord(5001, 89, expires + 1, "corpse");
    db.saveInstanceRewards(5001, "state", [chest]);
    db.saveInstanceCorpse(corpse, respawnAt: 0);
    db.saveRaidReset(33, expires + 2);

    assert(db.instanceMapOf(5001) == 33 && db.instanceMapOf(5009) == uint.max, where);
    assert(db.instanceBindsOf(9501) == [33u: 5001u, 34u: 5002u], where);
    assert(db.loadRaidResets().get(33, 0) == expires + 2, where);
    auto all = db.loadInstances();
    auto copies = all.instances.dup;
    copies.sort!((a, b) => a.id < b.id);
    assert(copies == [InstanceRecord(5001, 33, 500, "state", 0), InstanceRecord(5002, 34, 0, "", isTbc ? 1 : 0)],
        format!"%s: %s"(where, copies));
    auto binds = all.binds.dup;
    binds.sort!((a, b) => a.group != b.group ? a.group < b.group : a.instance < b.instance);
    assert(binds == [InstanceBindRecord(group: false, owner: 9501, instance: 5001, permanent: true),
        InstanceBindRecord(group: false, owner: 9501, instance: 5002, permanent: false),
        InstanceBindRecord(group: true, owner: 9502, instance: 5001, permanent: true)], format!"%s: %s"(where, binds));
    assert(all.respawns == [InstanceRespawnRecord(gameObject: false, 77, 5001, 900),
        InstanceRespawnRecord(gameObject: true, 78, 5001, 901)], where);
    assert(all.chests == [chest] && all.corpses == [corpse], where);

    static if (isWotlk)
    {
        db.saveBindExtension(9501, 5002, 1);
        const rune = TitanRuneRecord(5001, 2, 75, 30);
        db.saveTitanRune(rune);
        const saved = db.loadInstances();
        assert(saved.extensions == [BindExtensionRecord(9501, 5002, 1)] && saved.titanRunes == [rune], where);
    }
    db.deleteInstanceBind(9501, 5002);
    assert(db.instanceBindsOf(9501) == [33u: 5001u], where);
    assert(db.loadInstances().extensions.length == 0, where ~ ": an extension goes with its bind");
    db.deleteInstance(5001);
    all = db.loadInstances();
    assert(all.instances.length == 1 && all.binds.length == 0 && all.respawns.length == 0, where);
    assert(all.chests.length == 0 && all.corpses.length == 0 && all.titanRunes.length == 0, where);
}

private void tickets(WorldDatabase db, string name)
{
    const where = name ~ ", help requests";
    TicketRecord first = {player: 9801, name: "Contractd", level: 23, map: 1, x: -2.25f, y: 15.5f, z: 42,
        text: "First request", created: 1100};
    TicketRecord second = {player: 9802, name: "Contracte", level: 37, map: 0, x: 25.75f, y: -3.5f, z: 18,
        text: "Second request", created: 1200};
    first.id = db.addTicket(first);
    second.id = db.addTicket(second);
    assert(first.id != 0 && second.id > first.id, where);
    assert(db.tickets(all: false) == [first, second], where);

    db.closeTicket(first.id);
    first.closed = true;
    assert(db.tickets(all: false) == [second] && db.tickets(all: true) == [first, second], where);
    db.updateTicketText(second.id, "Changed request", 1300);
    second.text = "Changed request";
    db.deleteTicket(first.id);
    assert(db.tickets(all: true) == [second], where);
}

private void clusterFences(WorldDatabase db, string name)
{
    const where = name ~ ", the cluster's fences";
    auto ledger = cast(WriteLedger) db;
    assert(ledger !is null, where);
    assert(ledger.appliedUpTo(7) == 0, where);
    db.claimCharacter(9601, 7);
    bool mine;
    ledger.applying(7, 1, {
        mine = ledger.writesFor(7, 9601) && !ledger.writesFor(8, 9601) && ledger.writesFor(8, 9699);
    }, {});
    assert(mine && ledger.appliedUpTo(7) == 1, where ~ ": a write carried out, and who writes a character");
    bool again;
    ledger.applying(7, 1, { again = true; }, {});
    assert(!again, where ~ ": a write carried out already is not carried out again");
    assertThrown(ledger.applying(7, 2, { db.saveItemText(96_001, "fenced"); }, {
        throw new Exception("the lease lapsed");
    }));
    assert(ledger.appliedUpTo(7) == 1 && db.itemText(96_001) is null, where ~ ": a write refused at its commit");

    auto none = db.loadServiceCheckpoint(ServiceKind.weather, 3);
    assert(none.revision == 0 && none.state is null, where);
    auto saved = ServiceCheckpoint(0, 100, 2, "rain");
    assert(db.saveServiceCheckpoint(ServiceKind.weather, 3, saved), where);
    assert(db.loadServiceCheckpoint(ServiceKind.weather, 3) == ServiceCheckpoint(1, 100, 2, "rain"), where);
    assert(!db.saveServiceCheckpoint(ServiceKind.weather, 3, saved), where ~ ": a stale revision");
    auto next = ServiceCheckpoint(1, 200, 4, "snow");
    assert(db.saveServiceCheckpoint(ServiceKind.weather, 3, next), where);
    assert(db.loadServiceCheckpoint(ServiceKind.weather, 3) == ServiceCheckpoint(2, 200, 4, "snow"), where);
    assert(db.loadServiceCheckpoint(ServiceKind.weather, 4).revision == 0, where ~ ": another realm's");

    assert(db.reserveTemporaryCounters(5, 10).get == 0 && db.reserveTemporaryCounters(5, 10).get == 10, where);
    assert(db.reserveTemporaryCounters(6, 3).get == 0, where);
    assert(db.reserveGameplaySequences(5, 1, 0, 10) == 1, where);
    assert(db.reserveGameplaySequences(5, 1, 100, 5) == 101, where ~ ": above the floor");
    assert(db.reserveGameplaySequences(5, 1, 0, 5) == 106, where ~ ": above the last range");
    assert(db.reserveGameplaySequences(5, 2, 0, 5) == 1, where ~ ": another node's");
}
