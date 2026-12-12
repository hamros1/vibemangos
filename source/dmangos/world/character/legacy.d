/**
 * WoW Forever's Legacy Challenges (Blizzard, "Get to Know the World of Warcraft: Forever Legacy System",
 * news.blizzard.com/en-us/article/24307383): 65 account-wide challenges, a Legacy Point each, "available to all your
 * non-Hardcore characters"; one earned on Hardcore counts on the others too, none earned elsewhere on Hardcore, and
 * the PvP ones none there. On a Forever realm; `.legacy` lists them.
 *
 * Built: the 59 that 1.12's world has.
 * $(UL
 * $(LI Classes (27): each class at level 25, 45 and 60.)
 * $(LI Tradeskills (18): 150, 225 and 300 in each crafting profession: Alchemy, Blacksmithing, Enchanting,
 *   Engineering, Leatherworking, Tailoring.)
 * $(LI PvP (8 of 12): ranks 3, 7, 10, 13 and 14 (the highest reached); Exalted with "each Battleground reputation":
 *   1.12's three, the player's side's (Warsong Gulch's, Arathi Basin's, Alterac Valley's).)
 * $(LI Adventure (2): the whole world map explored by one character (every piece of Kalimdor's and the Eastern
 *   Kingdoms' maps, `WorldMapOverlay.dbc`, shown: an area of it explored); the Lord Valthalak questline (its last
 *   quest, Return to Bodley, 8996).)
 * $(LI Dungeons (3): the final boss of every dungeon of each bracket killed (`brackets`).)
 * $(LI Raids (1 of 3): Onyxia.)
 * )
 * Not built: a fourth battleground's Exalted, the Field of Honor quests of weeks 4, 7 and 10, Hyjal Summit's and the
 * Barrow Deeps' bosses (none in 1.12); the perks, whose numbers Blizzard has not published.
 *
 * Ours, where the post says nothing: the dungeons in each bracket and their final bosses (a wing of Scarlet Monastery
 * or Dire Maul a dungeon of its own; Stratholme either side's); a boss killed counts for the account, by any of its
 * characters; a character made before is credited at its login.
 */
module dmangos.world.character.legacy;

import std.format : format;
import dmangos.world.character : Character;

/// A boss kill's record, beside the challenges' ids: this plus the creature's entry.
enum uint bossRecord = 1_000_000;

/// A challenge's id (saved: never moved), from 1: Classes (1-27), Tradeskills (28-45), PvP (46-57), Adventure (58,
/// 59), Dungeons (60-62), Raids (63-65).
struct Challenge
{
    uint id;
    string text;
    Kind kind;
    uint a, b; /// what it asks: a class and a level; a skill and its value; a rank; two factions; a quest; a bracket; a boss
}

/// ditto
enum Kind { classLevel, skill, honorRank, exalted, worldMap, quest, dungeons, boss }

/// The dungeons of each bracket (levels 15 to 25, 26 to 45, 46 to 60), each by its final bosses (any one).
immutable uint[][][3] brackets = [
    [[11520], [639], [3654], [4275], [4829], [1716]], // Ragefire Chasm, the Deadmines, Wailing Caverns,
        // Shadowfang Keep, Blackfathom Deeps, the Stockade
    [[7800], [4421], [4543], [6487], [3975], [3977], [7358], [2748], [7267], [12201]], // Gnomeregan, Razorfen Kraul,
        // Scarlet Monastery's Graveyard, Library, Armory and Cathedral, Razorfen Downs, Uldaman, Zul'Farrak, Maraudon
    [[5709], [9019], [9568], [10363], [11492], [11486], [11501], [1853], [10440, 10813]], // the Sunken Temple,
        // Blackrock Depths, Lower and Upper Blackrock Spire, Dire Maul East, West and North, Scholomance, Stratholme
];

/// The challenges built (see the module's documentation).
immutable Challenge[] challenges = () {
    Challenge[] all;
    static immutable string[9] classNames = ["Warrior", "Paladin", "Hunter", "Rogue", "Priest", "Shaman", "Mage",
        "Warlock", "Druid"];
    static immutable ubyte[9] classIds = [1, 2, 3, 4, 5, 7, 8, 9, 11];
    static immutable uint[3] levels = [25, 45, 60];
    foreach (c, name; classNames)
        foreach (t, level; levels)
            all ~= Challenge(cast(uint)(1 + c * 3 + t), format!"Reach level %s as a %s"(level, name), Kind.classLevel,
                classIds[c], level);
    static immutable string[6] skillNames = ["Alchemy", "Blacksmithing", "Enchanting", "Engineering",
        "Leatherworking", "Tailoring"];
    static immutable uint[6] skillIds = [171, 164, 333, 202, 165, 197];
    static immutable uint[3] values = [150, 225, 300];
    foreach (s, name; skillNames)
        foreach (t, value; values)
            all ~= Challenge(cast(uint)(28 + s * 3 + t), format!"Reach %s skill in %s"(value, name), Kind.skill,
                skillIds[s], value);
    static immutable uint[5] ranks = [3, 7, 10, 13, 14];
    foreach (r, rank; ranks)
        all ~= Challenge(cast(uint)(46 + r), format!"Reach PvP rank %s"(rank), Kind.honorRank, rank);
    all ~= Challenge(51, "Reach Exalted with the Silverwing Sentinels or the Warsong Outriders", Kind.exalted, 890, 889);
    all ~= Challenge(52, "Reach Exalted with the League of Arathor or the Defilers", Kind.exalted, 509, 510);
    all ~= Challenge(53, "Reach Exalted with the Stormpike Guard or the Frostwolf Clan", Kind.exalted, 730, 729);
    all ~= Challenge(58, "Explore the entire world map on the same character", Kind.worldMap);
    all ~= Challenge(59, "Complete the Lord Valthalak dungeon set questline", Kind.quest, 8996);
    all ~= Challenge(60, "Defeat the final boss in all level 15 to 25 dungeons", Kind.dungeons, 0);
    all ~= Challenge(61, "Defeat the final boss in all level 26 to 45 dungeons", Kind.dungeons, 1);
    all ~= Challenge(62, "Defeat the final boss in all level 46 to 60 dungeons", Kind.dungeons, 2);
    all ~= Challenge(63, "Defeat Onyxia", Kind.boss, 10_184);
    return all;
}();

/// Whether `p`'s realm has the Legacy System: a Forever realm.
bool legacyRealm(Character p)
{
    import dmangos.world.spells.foreverrules : isForever;

    return isForever(p.env.clientData);
}

/// The account's challenges and boss kills, read at login (again after a handoff): on a Hardcore realm the ones earned
/// on Hardcore alone. Then the character's own are checked (one made before is credited).
void loadLegacy(Character p)
{
    if (!legacyRealm(p))
        return;
    p.state.legacy = null;
    foreach (id; p.env.worldDatabase.loadLegacy(p.account.id, p.env.settings.hardcore))
        p.state.legacy[id] = true;
    checkLegacy(p);
}

/// A creature of `entry` killed with `p`'s credit: a final boss's kill recorded, and its challenges checked.
void legacyKill(Character p, uint entry)
{
    if (!legacyRealm(p) || bossRecord + entry in p.state.legacy || !isFinalBoss(entry))
        return;
    record(p, bossRecord + entry);
    checkLegacy(p);
}

/// Each challenge not yet the account's that `p` meets now: earned, saved and told.
void checkLegacy(Character p)
{
    if (!legacyRealm(p))
        return;
    foreach (ref c; challenges)
        if (c.id !in p.state.legacy && meets(p, c))
        {
            record(p, c.id);
            p.systemMessage(format!"Legacy Challenge complete: %s. Legacy Points: %s."(c.text, points(p)));
        }
}

/// A second of the zone checks': one in ten checks the challenges.
void legacySecond(Character p)
{
    if (++p.state.legacyTicks % 10 == 0)
        checkLegacy(p);
}

/// The account's Legacy Points.
size_t points(Character p)
{
    size_t n;
    foreach (ref c; challenges)
        n += (c.id in p.state.legacy) !is null;
    return n;
}

/// `.legacy`'s lines: the points, then each challenge, done or not.
string[] legacyLines(Character p)
{
    string[] lines = [format!"Legacy Points: %s of %s."(points(p), challenges.length)];
    foreach (ref c; challenges)
        lines ~= format!"%s %s"(c.id in p.state.legacy ? "[done]" : "[    ]", c.text);
    return lines;
}

private void record(Character p, uint id)
{
    p.state.legacy[id] = true;
    p.env.worldDatabase.saveLegacy(p.state.lowGuid, p.account.id, id, p.env.settings.hardcore);
}

private bool isFinalBoss(uint entry)
{
    if (entry == 10_184)
        return true;
    foreach (bracket; brackets)
        foreach (dungeon; bracket)
            foreach (boss; dungeon)
                if (boss == entry)
                    return true;
    return false;
}

private bool meets(Character p, ref const Challenge c)
{
    import dmangos.world.combat.honor : rankInfo;

    enum int exalted = 42_000;
    auto s = p.state;
    final switch (c.kind)
    {
    case Kind.classLevel:
        return s.classId == c.a && s.level >= c.b;
    case Kind.skill:
        return s.skillValue(c.a)[0] >= c.b;
    case Kind.honorRank:
        return !p.env.settings.hardcore && rankInfo(cast(ubyte) p.honor.honorStored.highestRank).visualRank >= c.a;
    case Kind.exalted:
        return !p.env.settings.hardcore && s.reputation !is null
            && (s.reputation.standingWith(c.a) >= exalted || s.reputation.standingWith(c.b) >= exalted);
    case Kind.worldMap:
        return exploredWorldMap(p);
    case Kind.quest:
        return s.questRewarded(c.a);
    case Kind.dungeons:
        foreach (dungeon; brackets[c.a])
        {
            bool killed;
            foreach (boss; dungeon)
                killed |= (bossRecord + boss in s.legacy) !is null;
            if (!killed)
                return false;
        }
        return true;
    case Kind.boss:
        return (bossRecord + c.a in s.legacy) !is null;
    }
}

/// Whether `p` explored an area of every piece of Kalimdor's and the Eastern Kingdoms' world maps.
private bool exploredWorldMap(Character p)
{
    bool any;
    foreach (ref piece; p.env.clientData.worldMapOverlays.rows)
    {
        bool onContinent, explored;
        foreach (id; piece.areas)
            if (id)
                if (const area = p.env.clientData.areas.lookup(id))
                {
                    onContinent |= area.mapId <= 1;
                    explored |= p.state.values.explored(area.exploreFlag);
                }
        if (onContinent && !explored)
            return false;
        any |= onContinent;
    }
    return any;
}

/**
 * A level 25 warrior on a Forever realm earns its class's first challenge at login, saved for the account; a
 * bracket's final bosses killed earn its dungeons' challenge, Onyxia hers; other realms have none; a Hardcore
 * realm reads only what was earned on Hardcore.
 */
unittest
{
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.world.core.config : WorldConfig;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    enum warrior25 = 1, warrior45 = 2, lowDungeons = 60, onyxia = 63;
    const here = Position(-8949.95f, -132.49f, 83.53f);

    auto plain = newDatabase();
    auto elsewhere = loggedIn(newCreationContext(plain), plain, 7, "Varian", here, AccountLevel.player, raceHuman,
        0, 25);
    elsewhere.read();
    assert(elsewhere.session.character.state.legacy.length == 0 && plain.legacyRows[0].length == 0, "not Forever");

    auto db = newDatabase();
    auto context = newCreationContext(db);
    context.editClientData.foreverIds[1] = 1;
    auto anduin = loggedIn(context, db, 8, "Anduin", here, AccountLevel.player, raceHuman, 0, 25);
    anduin.read();
    auto me = anduin.session.character;
    const account = me.account.id;
    assert(warrior25 in me.state.legacy && warrior45 !in me.state.legacy, "level 25, at login");
    assert(warrior25 in db.legacyRows[0][account], "saved for the account");

    foreach (dungeon; brackets[0][0 .. $ - 1])
        legacyKill(me, dungeon[0]);
    assert(lowDungeons !in me.state.legacy, "a dungeon still to do");
    legacyKill(me, brackets[0][$ - 1][0]);
    assert(lowDungeons in me.state.legacy, "every final boss of the bracket");
    legacyKill(me, 10_184);
    assert(onyxia in me.state.legacy);
    legacyKill(me, 6); // (a kobold: no record)
    assert(bossRecord + 6 !in me.state.legacy);
    assert(legacyLines(me)[0] == format!"Legacy Points: 3 of %s."(challenges.length));

    // A Hardcore realm with the same account's rows: the ones earned elsewhere do not count.
    auto hardcore = newCreationContext(db, (ref WorldConfig settings) { settings.hardcore = true; });
    hardcore.editClientData.foreverIds[1] = 1;
    auto again = loggedIn(hardcore, db, 9, "Anduin", here, AccountLevel.player, raceHuman, 0, 1);
    again.read();
    assert(again.session.character.account.id == account);
    assert(again.session.character.state.legacy.length == 0, "nothing earned on Hardcore yet");
}
