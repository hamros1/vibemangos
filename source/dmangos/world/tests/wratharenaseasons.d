/// Rated season payout and rollover on the Wrath calendar, real reward data and the shared queue.
module dmangos.world.tests.wratharenaseasons;

version (unittest):

version (ClientWotlk):

unittest
{
    import core.time : msecs;
    import dmangos.bytes : ByteReader;
    import dmangos.protocol.opcodes : Opcode;
    import dmangos.world.core.context : WorldContext;
    import dmangos.world.data.database : ArenaTeamMemberRecord, ArenaTeamRecord, HonorColumns;
    import dmangos.world.instances.bgqueue : BattlegroundArenaJoin, BattlegroundQueue, BattlegroundQueueHost;
    import dmangos.world.social.arenaseasons : seasonWorldStates;
    import dmangos.world.tests.realspelltests : RealWorld, haveRealData;
    import dmangos.world.tests.testclient : ServerPacketRead;

    if (!haveRealData())
        return;
    auto visit = RealWorld.make();
    auto db = visit.db;
    enum ushort season6 = 2251, season7 = 2252;
    enum uint two = 10, three = 11, twoWinner = 1, threeWinner = 2, reserve = 3, offline = 4;
    enum ulong gladiator = 1UL << 29, furious = 1UL << (132 - 128), relentless = 1UL << (134 - 128);

    void advance()
    {
        foreach (_; 0 .. 64)
        {
            visit.now += 250.msecs;
            visit.context.update(visit.now);
        }
    }

    void ladder()
    {
        const doubles = ArenaTeamRecord(id: two, name: "Doubles", captain: twoWinner, type: 2,
            rating: 2300, gamesSeason: 25);
        const triples = ArenaTeamRecord(id: three, name: "Triples", captain: threeWinner, type: 3,
            rating: 2200, gamesSeason: 25);
        const first = ArenaTeamMemberRecord(guid: twoWinner, gamesSeason: 25, personalRating: 2300);
        const second = ArenaTeamMemberRecord(guid: threeWinner, gamesSeason: 25, personalRating: 2100);
        const third = ArenaTeamMemberRecord(guid: reserve, gamesSeason: 19, personalRating: 2200);
        db.saveArenaTeam(doubles);
        db.saveArenaTeamMember(two, first);
        db.saveArenaTeam(triples);
        db.saveArenaTeamMember(three, second);
        db.saveArenaTeamMember(three, third);
    }
    auto titles(uint player) { return db.loadHonor(player).columns; }
    bool closed()
    {
        auto host = visit.context.services.local!BattlegroundQueueHost();
        BattlegroundArenaJoin join;
        join.players = [visit.context.playerGuid(twoWinner), visit.context.playerGuid(offline)];
        join.nodes = [1, 1];
        join.level = 80;
        join.arenaType = 2;
        join.rated = join.asGroup = true;
        join.arenaTeam = two;
        return host.joinArena(join).error == BattlegroundQueue.JoinError.arenaSeasonClosed;
    }

    ladder();
    auto accounts = HonorColumns.init;
    accounts.arenaCurrency = 700;
    accounts.honorCurrency = 1_000;
    db.saveHonor(offline, accounts, null);
    auto events = visit.context.calendar.gameEvents;
    assert(!events.isActive(season6) && seasonWorldStates(events, db) == [[3191u, 8], [3901u, 7]]);
    auto viewer = visit.character(90, "Arenaviewer", 1, 80, []);
    viewer.read();
    events.start(season6, on: true);
    advance();
    assert(seasonWorldStates(events, db) == [[3191u, 6], [3901u, 5]]);
    uint activeSeason(const(ServerPacketRead)[] messages)
    {
        foreach (p; messages)
            if (p.opcode == Opcode.SMSG_UPDATE_WORLD_STATE)
            {
                auto input = ByteReader(p.body_);
                if (input.read!uint() == 3191)
                    return input.read!uint();
            }
        return uint.max;
    }
    assert(activeSeason(viewer.read()) == 6, "the active season is sent to a player already online");
    assert(db.loadArenaTeam(two).get.rating == 2300, "activating the first scheduled season keeps its ladder");
    const oldWinner = db.loadHonor(twoWinner);
    auto oldPoints = db.loadHonor(offline);
    events.start(season6, on: false);
    advance();
    assert(closed(), "rated queue intake closes between seasons");
    assert(seasonWorldStates(events, db) == [[3191u, 0], [3901u, 0]]);
    assert(activeSeason(viewer.read()) == 0, "an online player sees the end of the season");
    assert(titles(twoWinner).knownTitles & gladiator && titles(twoWinner).moreTitles[1] & furious);
    db.saveWrathHonor(twoWinner, oldWinner.columns, null, oldWinner.arenaSeason);
    assert(titles(twoWinner).moreTitles[1] & furious, "a queued character save keeps the new season title");
    assert(db.loadMail(twoWinner).length == 1 && db.loadMail(twoWinner)[0].items[0].entry == 46_171);
    assert(db.loadMail(reserve).length == 1, "the earlier season pays the reserve who played 20 percent of the games");
    assert(titles(offline).arenaCurrency == 700 && db.loadArenaTeam(three).get.rating == 2200,
        "players may still spend the previous season's points between seasons");

    auto old = visit.context;
    visit.context = new WorldContext(old.config, db, old.worldData, old.editClientData);
    advance();
    assert(closed() && db.loadMail(twoWinner).length == 1, "a restart keeps the break and does not pay it twice");
    events = visit.context.calendar.gameEvents;
    events.start(season7, on: true);
    advance();
    assert(!closed() && seasonWorldStates(events, db) == [[3191u, 7], [3901u, 6]]);
    assert(titles(offline).arenaCurrency == 0 && titles(offline).honorCurrency == 1_000);
    oldPoints.columns.honorCurrency += 25; // a worker wrote the player's honor after the season rollover
    db.saveWrathHonor(offline, oldPoints.columns, null, oldPoints.arenaSeason);
    assert(titles(offline).arenaCurrency == 0 && titles(offline).honorCurrency == 1_025);
    const reset = db.loadArenaTeam(two).get;
    assert(reset.rating == 0 && reset.gamesSeason == 0 && reset.members[0].personalRating == 0);

    ladder();
    events.start(season7, on: false);
    advance();
    assert(closed());
    assert(!(titles(twoWinner).knownTitles & gladiator) && titles(twoWinner).moreTitles[1] & furious);
    assert(titles(threeWinner).knownTitles & gladiator && titles(threeWinner).moreTitles[1] & relentless);
    assert(!titles(reserve).knownTitles && db.loadMail(reserve).length == 1, "19 games never qualify in season 7");
    const mail = db.loadMail(threeWinner);
    bool earned;
    foreach (ref letter; mail)
        earned |= letter.items[0].entry == 47_840;
    assert(earned && mail.length == 2 && db.loadMail(twoWinner).length == 1);
}
