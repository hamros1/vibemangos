/**
 * 3.3.5a's Dungeon Finder: what a player may join, and what a random dungeon gives.
 *
 * The client lists the dungeons of `LFGDungeons.dbc` flagged `lfgListed`, and filters them by its own level and
 * expansion (FrameXML LFDFrame.lua `LFDList_DefaultFilterFunction`); the server tells it which are closed to the
 * player, and why (`SMSG_LFG_PLAYER_INFO`'s lock list), and what each random dungeon gives today. Its own rules here:
 * a dungeon is closed outside its levels (`LFGDungeons.dbc`), below its average equipped item level, without what
 * its entrance asks (the level, item or quest of its `area_trigger_teleport`), and in
 * heroic difficulty while the player is saved to a heroic copy of it. A random dungeon's reward is its
 * `dungeon_finder_reward` row's quest's for the player's level: the first quest's until one is done today, then the
 * other's. A seasonal dungeon (`lfgSeasonal`: a holiday's boss) is closed outside its holiday, and rewarded as a
 * random one, but once a day: the client offers it once the server lists its reward (`IsRandomDungeonUnlocked`).
 *
 * Not yet: an expansion lock (every account has Wrath of the Lich King).
 */
module dmangos.world.social.dungeonfinder;

import dmangos.protocol.dungeonfinder : DungeonLock, DungeonReward, DungeonRewardItem, LockReason, lfgPlayerReward;
import dmangos.clientversion : isWotlk;
import dmangos.world.character.achievements : CriteriaType;
import dmangos.world.character.quests : moneyAddedAtCap, Quest, questXp;
import dmangos.world.data.clientdata : ClientData, LfgDungeonEntry, lfgListed, lfgSeasonal, Team;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.character : Character;
import dmangos.world.social.group : Group;
import dmangos.cluster.protocol : DungeonFinderOrder, DungeonOrder;
import dmangos.world.social.dungeonqueue : dungeonDone, spellDungeonCooldown, spellDungeonDeserter;

/// The `LFGDungeons.dbc` type of a random dungeon.
enum uint lfgRandomType = 6;

/// A holiday's dungeon: its `LFGDungeons.dbc` id, its holiday (`Holidays.dbc`), and where its party arrives
/// (TrinityCore's `lfg_dungeon_template`): beside the boss, not at the instance's door.
private struct HolidayDungeon
{
    uint dungeon;
    uint holiday;
    float x, y, z, orientation;
}

private immutable HolidayDungeon[] holidayDungeons = [
    HolidayDungeon(285, 324, 1797.52, 1347.38, 18.8876, 3.142),     // the Headless Horseman
    HolidayDungeon(286, 341, -100.396, -95.9996, -4.28423, 4.71239), // the Frost Lord Ahune
    HolidayDungeon(287, 372, 897.495, -141.976, -49.7563, 2.1255),  // Coren Direbrew
    HolidayDungeon(288, 335, -238.075, 2166.43, 88.853, 1.13446),   // the Crown Chemical Co.
];

private immutable(HolidayDungeon)* holidayDungeon(uint dungeon) pure nothrow @nogc @trusted
{
    foreach (ref row; holidayDungeons)
        if (row.dungeon == dungeon)
            return &row;
    return null;
}

/// Whether the dungeon of LFG slot `slot` is rewarded by itself when asked for: a random dungeon, or a holiday's.
bool rewardsSeeker(uint slot) pure nothrow @nogc @safe
{
    return slot >> 24 == lfgRandomType || holidayDungeon(slot & 0xFF_FFFF) !is null;
}

/// A random dungeon's reward quests up to a level (a `dungeon_finder_reward` row).
struct DungeonRewardQuests
{
    uint maxLevel;
    uint firstQuest; /// the first finished one of the day's
    uint otherQuest; /// each further one's (0: none, once a day)
}

private struct DungeonGearRow
{
    uint mapId, difficulty, itemLevel;
}

private struct DungeonFinaleRow
{
    uint id, creditType, creditEntry, lastOfDungeon;
}

/// Random dungeon rewards, what finishes each dungeon, and equipment requirements by map and difficulty.
struct DungeonFinderData
{
    DungeonRewardQuests[][uint] rewards;
    uint[uint[2]] requiredItemLevels;
    /// The dungeons (ids) whose last encounter a creature's death is, by its kind (`instance_encounter`'s
    /// `last_of_dungeon`, credited by a kill).
    uint[][uint] finishedByKill;
    /// ... and those whose last encounter is credited by a spell landing on the players (a script's, at its end).
    uint[][uint] finishedBySpell;
    /// Multi-actor finales credited by the instance script, keyed by DungeonEncounter.dbc ID.
    uint[uint] finishedByEncounter;

    /// Loads them from `world` (none before 3.3.5a).
    static DungeonFinderData load(C)(C world)
    {
        import dmangos.clientversion : isWotlk;

        DungeonFinderData data;
        static if (isWotlk)
            foreach (row; world.query!("SELECT dungeon_id, max_level, first_quest_id, other_quest_id "
                    ~ "FROM dungeon_finder_reward ORDER BY dungeon_id, max_level")())
                data.rewards.require(row.get!uint(0), null) ~= DungeonRewardQuests(row.get!uint(1), row.get!uint(2),
                    row.get!uint(3));
        static if (isWotlk)
        {
            foreach (row; world.queryAs!(DungeonFinaleRow,
                "SELECT id, credit_type, credit_entry, last_of_dungeon FROM instance_encounter "
                ~ "WHERE credit_type IN (0, 1, 2) AND last_of_dungeon <> 0")())
            {
                if (row.creditType == 2)
                    data.finishedByEncounter[row.id] = row.lastOfDungeon;
                else
                    (row.creditType ? data.finishedBySpell : data.finishedByKill).require(row.creditEntry, null)
                        ~= row.lastOfDungeon;
            }
            foreach (row; world.queryAs!(DungeonGearRow, "SELECT map_id, difficulty, item_level FROM dungeon_finder_gear")())
                data.requiredItemLevels[[row.mapId, row.difficulty]] = row.itemLevel;
        }
        return data;
    }

    /// The reward quests of random dungeon `dungeon` at `level`; null if none.
    const(DungeonRewardQuests)* questsFor(uint dungeon, uint level) const
    {
        if (auto rows = dungeon in rewards)
            foreach (ref row; *rows)
                if (level <= row.maxLevel)
                    return &row;
        return null;
    }
}

/// What the Dungeon Finder asks of the player looking: its level and side, and what it has done and holds.
struct Seeker
{
    uint level;
    Team team;
    uint maxLevel;                                    /// the server's highest level (there, a reward's XP is money)
    float itemLevel;
    bool delegate(uint item) hasItem;
    bool delegate(uint quest) questRewarded;
    bool delegate(uint quest) doneToday;         /// a reward quest handed in today
    bool delegate(uint mapId) savedToHeroic;     /// saved to a heroic copy of the map
    bool delegate(uint holiday) holidayActive;   /// the holiday is on (null: none is)
}

/// Whether `dungeon` is one the Dungeon Finder offers this player's side.
private bool offered(const ref LfgDungeonEntry dungeon, Team team) pure nothrow @nogc @safe
{
    if (!(dungeon.flags & lfgListed) || ((dungeon.flags & lfgSeasonal) && holidayDungeon(dungeon.id) is null))
        return false;
    return dungeon.faction < 0 || dungeon.faction == (team == Team.alliance ? 1 : 0);
}

/**
 * 3.3.5a: what the Dungeon Finder decided for `player` (`DungeonFinderOrder`): into the dungeon its group was made
 * for, with Dungeon Cooldown if it queued for a random dungeon (the spell's own text: "You recently queued for a
 * random dungeon"); or, having left its group, out of the dungeon, with Dungeon Deserter if it left before the
 * dungeon was done ("You abandoned a dungeon").
 */
void carryOutDungeonOrder(Character player, const ref DungeonFinderOrder order, const ClientData client,
    const WorldData world)
{
    final switch (order.order)
    {
    case DungeonOrder.enter:
        const asked = order.random ? client.lfgDungeons.lookup(order.random) : null;
        if (asked !is null && asked.type == lfgRandomType)
            castOnSelf(player, spellDungeonCooldown, world);
        enterDungeonFinderDungeon(player, order.dungeon, client, world);
        return;
    case DungeonOrder.deserted:
    case DungeonOrder.removed:
        if (order.order == DungeonOrder.deserted)
            castOnSelf(player, spellDungeonDeserter, world);
        const row = client.lfgDungeons.lookup(order.dungeon);
        if (row !is null && player.state.mapId == row.mapId)
            player.travel.leaveInstance();
        return;
    case DungeonOrder.locks:
        return; // the group service handles the read
    }
}

/**
 * 3.3.5a: a creature of kind `entry` died on `map`, `tapper`'s side's kill; or spell `spell` landed on player
 * `target` there. If that ends the last encounter of the dungeon the Dungeon Finder made their group for, the
 * dungeon is done (`dungeonFinished`). (`MapWorld` and `Map` are the core's, not imported here: importing them makes
 * a cycle through the Character.)
 */
void dungeonFinderKill(MapWorld, Map)(MapWorld world, Map map, uint entry, ulong tapper)
{
    if (const finishes = entry in world.worldData.quests.dungeonFinder.finishedByKill)
        dungeonFinished(world, map, *finishes, tapper);
}

/// ditto
void dungeonFinderSpell(MapWorld, Map)(MapWorld world, Map map, uint spell, ulong target)
{
    if (const finishes = spell in world.worldData.quests.dungeonFinder.finishedBySpell)
        dungeonFinished(world, map, *finishes, target);
}

/// Finish a formed Dungeon Finder group's scripted encounter once its final bit has been recorded by the instance.
uint dungeonFinderEncounter(MapWorld, Map)(MapWorld world, Map map, uint bits)
{
    const finishes = world.worldData.quests.dungeonFinder.finishedByEncounter;
    uint waiting;
    foreach (ref row; world.clientData.dungeonEncounters.rows)
    {
        if (row.mapId != map.id || row.difficulty != map.difficulty || row.bit >= 32 || !(bits & (1u << row.bit)))
            continue;
        if (const dungeon = row.id in finishes)
        {
            if (const who = memberOfDungeonGroup(world, map, *dungeon))
                dungeonFinished(world, map, [*dungeon], who);
            else
                waiting |= 1u << row.bit;
        }
    }
    return bits & ~waiting;
}

private ulong memberOfDungeonGroup(MapWorld, Map)(MapWorld world, Map map, uint dungeon)
{
    foreach (player; map.playersNow())
        if (player.state !is null)
            if (auto group = world.groups.of(player.state.guid))
                if ((group.dungeonSlot & 0xFF_FFFF) == dungeon)
                    return player.state.guid;
    return 0;
}

/**
 * The last encounter of dungeons `finishes` ended, for `member`'s group: if it is the dungeon the Dungeon Finder
 * made the group for, each member here who queued for a random dungeon is given that dungeon's reward, and the
 * coordinator marks the group done.
 */
private void dungeonFinished(MapWorld, Map)(MapWorld world, Map map, const(uint)[] finishes, ulong member)
{
    import dmangos.cluster.protocol : GroupOp;
    import std.algorithm.searching : canFind;

    auto group = world.groups.of(member);
    if (group is null || !group.dungeonSlot || (group.dungeonFlags & dungeonDone))
        return;
    const dungeon = group.dungeonSlot & 0xFF_FFFF;
    if (!finishes.canFind(dungeon))
        return;
    ulong here;
    foreach (ref m; group.members)
        if (auto player = world.onlinePlayer(m.guid))
            if (player.map is map)
            {
                here = m.guid;
                static if (isWotlk) // "finish random heroic dungeons until you have grouped with 10 random players"
                    if (m.dungeonRandom && map.difficulty)
                        if (const strangers = group.strangersTo(m.guid))
                            player.state.countAchievement(
                                CriteriaType.dungeonStrangers, 0, strangers);
                if (m.dungeonRandom)
                    rewardDungeonDone(player, m.dungeonRandom, group.dungeonSlot, world.settings.maxPlayerLevel,
                        world.clientData, world.worldData);
            }
    if (auto player = here ? world.onlinePlayer(here) : null)
        player.grouping.groupCommand(GroupOp.dungeonDone, 0, null, null, dungeon);
}

/**
 * 3.3.5a: `player` finished dungeon `actualSlot`, having queued for random dungeon `random` (its id): the random
 * dungeon's reward quest for its level is handed in (the first of the day's, then the further one's), and the
 * reward told (`maxLevel`: the server's highest level, where experience is paid as money).
 */
void rewardDungeonDone(Character player, uint random, uint actualSlot, uint maxLevel, const ClientData client,
    const WorldData world)
{
    import std.typecons : Yes;

    const row = client.lfgDungeons.lookup(random);
    const quests = world.quests.dungeonFinder.questsFor(random, player.state.level);
    if (row is null || quests is null)
        return;
    const done = player.quests.doneToday(quests.firstQuest);
    if (done && !quests.otherQuest)
        return; // a holiday's boss, once a day
    const quest = (done && quests.otherQuest ? quests.otherQuest : quests.firstQuest) in world.quests.quests;
    if (quest is null)
        return;
    Seeker seeker;
    seeker.level = player.state.level;
    seeker.maxLevel = maxLevel;
    const reward = rewardOf(row.slot, done, *quest, seeker, world);
    player.quests.rewardQuest(*quest, 0, Yes.dungeonFinder);
    player.deliver(lfgPlayerReward(row.slot, actualSlot, reward));
}

/// "Luck of the Draw" (patch 3.3.0): 5% more health, damage and healing in a random dungeon.
enum uint spellLuckOfTheDraw = 72_221;

/**
 * 3.3.5a: `player` came to a map, in `group` (null: none): in the dungeon the Dungeon Finder made the group for, if it
 * queued for a random one, it has Luck of the Draw; anywhere else it has not.
 */
void luckOfTheDraw(Character player, const Group group, const ClientData client, const WorldData world)
{
    bool lucky;
    if (group !is null && group.dungeonSlot)
        if (const row = client.lfgDungeons.lookup(group.dungeonSlot & 0xFF_FFFF))
            if (row.mapId == player.state.mapId)
                foreach (ref m; group.members)
                    lucky |= m.guid == player.state.guid && m.dungeonRandom != 0;
    auto aura = player.state.auras.find(spellLuckOfTheDraw);
    if (lucky && aura is null)
        castOnSelf(player, spellLuckOfTheDraw, world);
    else if (!lucky && aura !is null)
        player.auras.removeAura(aura);
}

/// 3.3.5a: `player` out of the Dungeon Finder's dungeon (as it went in, or else home).
void leaveDungeonFinderDungeon(Character player)
{
    player.travel.leaveInstance();
}

private void castOnSelf(Character player, uint spellId, const WorldData world)
{
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import std.typecons : Yes;

    if (const spell = world.spells.spell(spellId))
        player.spells.castSpell(spell, SpellTargets(TargetFlags.self, player.state.guid), Yes.triggered, 0);
}

/**
 * 3.3.5a: the Dungeon Finder made `player`'s group for dungeon `dungeon` (its id): the player is taken to where the
 * way in from outside leads (the dungeon's entrance trigger), unless it is dead. Its requirements were its locks,
 * checked when it joined. False if it was not taken.
 */
bool enterDungeonFinderDungeon(Character player, uint dungeon, const ClientData client, const WorldData world)
{
    import dmangos.world.objects.movement : Position;
    import std.typecons : Yes;

    const row = client.lfgDungeons.lookup(dungeon);
    if (row is null || row.mapId < 0 || !player.state.alive)
        return false;
    if (const holiday = holidayDungeon(dungeon))
        return player.travel.teleportTo(row.mapId, Position(holiday.x, holiday.y, holiday.z, holiday.orientation),
            null, uint.max, Yes.checked);
    const trigger = world.mapEntranceTrigger(row.mapId, client);
    if (trigger is null)
        return false;
    return player.travel.teleportTo(row.mapId, Position(trigger.x, trigger.y, trigger.z, trigger.orientation), null,
        uint.max, Yes.checked);
}

/// Why `dungeon` is closed to `seeker`; 0 if it is open.
uint lockOf(const ref LfgDungeonEntry dungeon, const ref Seeker seeker, const ClientData client,
    const WorldData world)
{
    if (seeker.level < dungeon.minLevel)
        return LockReason.levelTooLow;
    if (seeker.level > dungeon.maxLevel)
        return LockReason.levelTooHigh;
    if (dungeon.type == lfgRandomType || dungeon.mapId < 0)
        return 0;
    const holiday = holidayDungeon(dungeon.id);
    if (holiday && (seeker.holidayActive is null || !seeker.holidayActive(holiday.holiday)))
        return LockReason.notInSeason;
    const heroic = dungeon.difficulty != 0;
    if (!holiday && heroic && seeker.savedToHeroic(dungeon.mapId))
        return LockReason.raidLocked;
    const trigger = holiday ? null : world.mapEntranceTrigger(dungeon.mapId, client);
    if (trigger && seeker.level < trigger.requiredLevel)
        return LockReason.levelTooLow;
    const uint[2] gearKey = [cast(uint) dungeon.mapId, dungeon.difficulty];
    if (seeker.itemLevel < world.quests.dungeonFinder.requiredItemLevels.get(gearKey, 0))
        return LockReason.gearTooLow;
    if (trigger is null)
        return 0;
    // either of two items will do, as at the entrance
    const items = heroic ? [trigger.heroicKey, trigger.heroicKey2] : [trigger.requiredItem, trigger.requiredItem2];
    if ((items[0] || items[1]) && !(items[0] && seeker.hasItem(items[0])) && !(items[1] && seeker.hasItem(items[1])))
        return LockReason.missingItem;
    const quest = heroic ? trigger.requiredQuestHeroic : trigger.requiredQuest;
    if (quest && !seeker.questRewarded(quest))
        return LockReason.questNotCompleted;
    return 0;
}

/// The dungeons the Dungeon Finder offers that are closed to `seeker`, and why.
DungeonLock[] locksOf(const ref Seeker seeker, const ClientData client, const WorldData world)
{
    DungeonLock[] locks;
    foreach (ref dungeon; client.lfgDungeons.rows)
        if (offered(dungeon, seeker.team))
            if (const reason = lockOf(dungeon, seeker, client, world))
                locks ~= DungeonLock(dungeon.slot, reason);
    return locks;
}

/// What each random dungeon, and each holiday's, open to `seeker` gives it now.
DungeonReward[] rewardsOf(const ref Seeker seeker, const ClientData client, const WorldData world)
{
    DungeonReward[] rewards;
    foreach (ref dungeon; client.lfgDungeons.rows)
    {
        if (!rewardsSeeker(dungeon.slot) || !offered(dungeon, seeker.team) || lockOf(dungeon, seeker, client, world))
            continue;
        const quests = world.quests.dungeonFinder.questsFor(dungeon.id, seeker.level);
        if (quests is null)
            continue;
        const done = seeker.doneToday(quests.firstQuest);
        if (done && !quests.otherQuest)
        {
            rewards ~= DungeonReward(slot: dungeon.slot, done: true); // a holiday's boss, once a day
            continue;
        }
        const questId = done ? quests.otherQuest : quests.firstQuest;
        const quest = questId in world.quests.quests;
        if (quest is null)
            continue;
        rewards ~= rewardOf(dungeon.slot, done, *quest, seeker, world);
    }
    return rewards;
}

/// The reward of quest `quest` for random dungeon `slot`, as the frame shows it.
private DungeonReward rewardOf(uint slot, bool done, const ref Quest quest, const ref Seeker seeker,
    const WorldData world)
{
    DungeonReward reward;
    reward.slot = slot;
    reward.done = done;
    // As handing the quest in pays: its money, and at the highest level its experience as money.
    const atCap = seeker.level >= seeker.maxLevel;
    reward.money = (quest.rewOrReqMoney > 0 ? quest.rewOrReqMoney : 0) + (atCap ? moneyAddedAtCap(quest) : 0);
    reward.xp = atCap ? 0 : questXp(quest, seeker.level, world.questXpTable);
    DungeonRewardItem[] items;
    foreach (i, item; quest.rewItemId)
        if (item)
            if (const template_ = item in world.items)
                items ~= DungeonRewardItem(item, template_.displayId, quest.rewItemCount[i]);
    reward.items = items;
    return reward;
}

unittest
{
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : areaTriggerFormat, lfgDungeonFormat;
    import dmangos.world.data.worlddata : AreaTriggerTeleport, ItemTemplate;

    // LFGDungeons.dbc: a random dungeon, a dungeon and its heroic, a seasonal one, and a zone.
    static uint[] dungeon(uint id, uint min, uint max, int map, uint difficulty, uint flags, uint type)
    {
        auto record = new uint[lfgDungeonFormat.length];
        record[0] = id;
        record[18] = min;
        record[19] = max;
        record[23] = map;
        record[24] = difficulty;
        record[25] = flags;
        record[26] = type;
        record[27] = uint.max; // (-1) both sides
        return record;
    }
    auto client = new ClientData;
    client.lfgDungeons = typeof(client.lfgDungeons).parse(buildDbc(lfgDungeonFormat, [
        dungeon(261, 69, 80, 0, 0, 3, lfgRandomType), dungeon(242, 68, 80, 574, 0, 3, 1),
        dungeon(205, 80, 83, 574, 1, 3, 5), dungeon(285, 78, 83, 189, 0, 0xF, 1), dungeon(228, 68, 72, 571, 0, 0, 4)]),
        "LFGDungeons.dbc");
    // Its entrance (outside its map), whose heroic difficulty asks for a key.
    client.areaTriggers = typeof(client.areaTriggers).parse(buildDbc(areaTriggerFormat, [[4, 571, 0, 0, 0, 0, 0, 0, 0,
        0]]), "AreaTrigger.dbc");
    auto world = new WorldData;
    AreaTriggerTeleport trigger;
    trigger.id = 4;
    trigger.targetMap = 574;
    trigger.heroicKey = 30637;
    world.areaTriggers[4] = trigger;

    bool hasKey, saved, firstDone;
    Seeker seeker;
    seeker.level = 75;
    seeker.team = Team.horde;
    seeker.maxLevel = 80;
    seeker.hasItem = (uint item) => hasKey && item == 30637;
    seeker.questRewarded = (uint quest) => false;
    seeker.doneToday = (uint quest) => firstDone && quest == 24790;
    seeker.savedToHeroic = (uint mapId) => saved && mapId == 574;

    // At 75 the heroic and the holiday's boss are too high; the zone is not the server's to say. At 80 the holiday's
    // is closed outside its holiday.
    assert(locksOf(seeker, client, world) == [DungeonLock(205 | 5 << 24, LockReason.levelTooLow),
        DungeonLock(285 | 1 << 24, LockReason.levelTooLow)]);
    seeker.level = 80;
    assert(locksOf(seeker, client, world)[1] == DungeonLock(285 | 1 << 24, LockReason.notInSeason));
    bool hallowsEnd = true;
    seeker.holidayActive = (uint holiday) => hallowsEnd && holiday == 324;
    assert(locksOf(seeker, client, world) == [DungeonLock(205 | 5 << 24, LockReason.missingItem)]);
    hasKey = true;
    assert(locksOf(seeker, client, world) == []);
    saved = true;
    assert(locksOf(seeker, client, world) == [DungeonLock(205 | 5 << 24, LockReason.raidLocked)]);

    // The random dungeon's reward: the first quest's, then, once done today, the other's.
    world.quests.dungeonFinder.rewards[261] = [DungeonRewardQuests(80, 24790, 24791)];
    Quest first, other;
    first.id = 24790;
    first.rewOrReqMoney = 148000;
    first.rewMoneyMaxLevel = 198600;
    first.rewItemId[0] = 47241;
    first.rewItemCount[0] = 2;
    other.id = 24791;
    other.rewOrReqMoney = 74000;
    world.quests.quests[24790] = first;
    world.quests.quests[24791] = other;
    ItemTemplate emblem;
    emblem.entry = 47241;
    emblem.displayId = 62992;
    world.items[47241] = emblem;
    auto rewards = rewardsOf(seeker, client, world);
    assert(rewards.length == 1 && rewards[0].slot == (261 | 6 << 24) && !rewards[0].done);
    assert(rewards[0].money == (isWotlk ? 198600 : 148000 + 198600) && rewards[0].xp == 0); // at the highest level, experience as money
    assert(rewards[0].items == [DungeonRewardItem(47241, 62992, 2)]);
    firstDone = true;
    rewards = rewardsOf(seeker, client, world);
    assert(rewards[0].done && rewards[0].money == 74000 && rewards[0].items.length == 0);

    // The holiday's boss: its quest's once a day, then nothing; and not out of its season.
    world.quests.dungeonFinder.rewards[285] = [DungeonRewardQuests(80, 24790, 0)];
    firstDone = false;
    rewards = rewardsOf(seeker, client, world);
    assert(rewards.length == 2 && rewards[1].slot == (285 | 1 << 24) && rewards[1].items.length == 1);
    firstDone = true;
    rewards = rewardsOf(seeker, client, world);
    assert(rewards.length == 2 && rewards[1] == DungeonReward(slot: 285 | 1 << 24, done: true));
    hallowsEnd = false;
    assert(rewardsOf(seeker, client, world).length == 1);
}
