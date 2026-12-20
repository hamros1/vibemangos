/// Seasonal titles and mounts from the realm's rated arena ladder: TBC events 53–56, Wrath events 2250–2253.
module dmangos.world.social.arenaseasons;

import std.algorithm.sorting : sort;
import std.conv : to;
import std.string : indexOf;
import std.typecons : Flag, No, Yes;
import dmangos.clientversion : byVersion;
import dmangos.mysql : DatabaseException;
import dmangos.plaindata : decode, encode;
import dmangos.world.character.inventory : Item;
import dmangos.world.core.context : IdsExhausted, WorldContext;
import dmangos.world.data.database : ArenaTeamMemberRecord, ArenaTeamRecord, HonorColumns, MailItem, MailRecord,
    WorldDatabase, WorldStateStore, arenaLadderTitleMask, arenaSeasonSaveId;
import dmangos.world.events.gameevents : GameEvents;
import dmangos.world.instances.bgqueue : ArenaSeasonQueue, BattlegroundQueueHost;
import dmangos.world.instances.scripthost : fromHex, toHex;
import dmangos.world.social.arenateam : arenaStartRating;

private enum uint firstEvent = byVersion!(53, 53, 2250), lastEvent = firstEvent + 3;
private enum uint firstSeason = byVersion!(1, 1, 5);
private enum resetAtSeasonStart = byVersion!(0, 0, 1);
private enum uint gladiator = 29, duelist = 30, rival = 31, challenger = 32;
private enum uint activeSeasonWorldState = 3191, previousSeasonWorldState = 3901;
private enum uint deadlyFrostWyrm = 46_708, furiousFrostWyrm = 46_171, relentlessFrostWyrm = 47_840,
    wrathfulFrostWyrm = 50_435;
private immutable uint[4] tbcTitle = [0, 37, 40, 0], wrathTitle = [56, 132, 134, 142];
private immutable uint[4] tbcMount = [30_609, 34_092, 37_676, 43_516];
private immutable uint[4] wrathMount = [deadlyFrostWyrm, furiousFrostWyrm, relentlessFrostWyrm, wrathfulFrostWyrm];
private alias seasonalTitle = byVersion!(tbcTitle, tbcTitle, wrathTitle);
private alias seasonalMount = byVersion!(tbcMount, tbcMount, wrathMount);

/// The configured season now active, or 0 if no window has started.
private uint activeEvent(const GameEvents events)
{
    foreach_reverse (candidate; firstEvent .. lastEvent + 1)
        if (events.isActive(candidate))
            return candidate;
    return 0;
}

/// The Wrath PvP frame's active and previous season. Unscheduled realms use build 12340's season.
uint[2][] seasonWorldStates(const GameEvents events, WorldStateStore database)
{
    static if (byVersion!(0, 0, 1))
    {
        const event = activeEvent(events);
        const state = SeasonState.load(database);
        if ((event || state.openEvent || state.lastPaidEvent) && (!event || event != state.openEvent))
            return [[activeSeasonWorldState, 0], [previousSeasonWorldState, 0]];
        const season = event ? event - firstEvent + firstSeason : firstSeason + 3;
        return [[activeSeasonWorldState, season], [previousSeasonWorldState, season - 1]];
    }
    return null;
}

private struct SeasonState
{
    // Both event IDs precede the winner list in the durable state read by arenaSeasonStamp.
    uint openEvent, lastPaidEvent;
    uint[] lastWinners; // Only the ladder titles granted by the previous automated payout expire here.
    uint pointsReset;

    static SeasonState load(WorldStateStore db, Flag!"lock" lock = No.lock)
    {
        const row = lock ? db.lockedWorldState(arenaSeasonSaveId) : db.worldState(arenaSeasonSaveId);
        const split = row.indexOf('|');
        const(ubyte)[] bytes = fromHex(split < 0 ? row : row[0 .. split]);
        SeasonState result;
        if (bytes.length)
        {
            decode(bytes, result.openEvent);
            decode(bytes, result.lastPaidEvent);
            decode(bytes, result.lastWinners);
        }
        if (split >= 0)
            result.pointsReset = row[split + 1 .. $].to!uint;
        return result;
    }

    void save(WorldStateStore db) const
    {
        ubyte[] bytes;
        encode(bytes, openEvent);
        encode(bytes, lastPaidEvent);
        encode(bytes, lastWinners);
        auto row = toHex(bytes);
        if (pointsReset)
            row ~= "|" ~ pointsReset.to!string;
        db.saveWorldState(arenaSeasonSaveId, row);
    }
}

private struct Award
{
    uint title = uint.max;
    bool first;
}

private bool qualifies(const ref ArenaTeamRecord team, const ref ArenaTeamMemberRecord member)
{
    return member.personalRating + 100 >= team.rating && ulong(member.gamesSeason) * 5 >= team.gamesSeason;
}

private Award[uint] awards(ArenaTeamRecord[] teams, uint season)
{
    Award[uint] result;
    foreach (bracket; [2, 3, 5])
    {
        // Blizzard restricted all end-of-season titles to 3v3 and 5v5 starting with season 7.
        const lateWrath = season >= 7;
        if (lateWrath && bracket == 2)
            continue;
        ArenaTeamRecord*[] ladder;
        foreach (ref team; teams)
            if (team.type == bracket && team.gamesSeason >= 20)
                foreach (ref member; team.members)
                    if (qualifies(team, member))
                    {
                        ladder ~= &team;
                        break;
                    }
        ladder.sort!((a, b) => a.rating > b.rating);
        size_t ahead;
        foreach (i, team; ladder)
        {
            if (i && team.rating < ladder[i - 1].rating)
                ahead = i;
            const scaled = 1000UL * ahead;
            const title = scaled < 5UL * ladder.length ? gladiator : scaled < 30UL * ladder.length ? duelist
                : scaled < 100UL * ladder.length ? rival : scaled < 350UL * ladder.length ? challenger : uint.max;
            if (title == uint.max)
                break;
            foreach (ref member; team.members)
                if (qualifies(*team, member) && (!lateWrath || member.gamesSeason >= 20))
                {
                    if (auto award = member.guid in result)
                    {
                        if (title < award.title) award.title = title;
                        award.first |= ahead == 0;
                    }
                    else
                        result[member.guid] = Award(title, ahead == 0);
                }
        }
    }
    return result;
}

struct ArenaSeasons
{
    private uint noticedPayout, noticedOpen;
    private bool seen, pending;

    void poll(WorldContext world)
    {
        static if (byVersion!(1, 0, 0))
            return;
        auto current = SeasonState.load(world.database);
        if (seen && (current.lastPaidEvent != noticedPayout
            || (resetAtSeasonStart && current.openEvent && current.openEvent != noticedOpen)))
            publishChanges(world, null);
        noticedPayout = current.lastPaidEvent;
        noticedOpen = current.openEvent;
        seen = true;
        if (!world.keepsHonorWeek || pending)
            return;
        const event = activeEvent(world.calendar.gameEvents);
        const closing = current.openEvent && current.openEvent != event;
        if (!closing && event && !current.openEvent && event != current.lastPaidEvent)
        {
            if (!begin(world, event, current.lastPaidEvent))
                return;
            current.openEvent = noticedOpen = event;
        }
        if (!current.openEvent && !current.lastPaidEvent && !event)
            return; // Realms without a scheduled season still use their existing rated ladder.
        requestQueue(world, !closing && event && event != current.lastPaidEvent, closing ? current.openEvent : 0);
    }

    private bool begin(WorldContext world, uint event, uint lastPaid)
    {
        static if (resetAtSeasonStart)
            return startWrathSeason(world, event, lastPaid);
        else
        {
            auto current = SeasonState.load(world.database);
            current.openEvent = event;
            current.save(world.database);
            return true;
        }
    }

    private bool startWrathSeason(WorldContext world, uint event, uint lastPaid)
    {
        import dmangos.log : warning;

        if (!world.canWrite() || !world.settleWrites())
            return false;
        uint[] changedTeams;
        bool started;
        try
        {
            world.database.commitGuildChange((WorldDatabase db, ulong revision) {
                auto state = SeasonState.load(db, Yes.lock);
                if (state.openEvent || state.lastPaidEvent != lastPaid
                    || db.pendingArenaResults().length || db.pendingArenaForfeits().length)
                    return false;
                if (lastPaid)
                {
                    changedTeams = resetStandings(db, db.loadArenaTeams());
                    db.resetArenaPoints();
                    ++state.pointsReset;
                }
                state.openEvent = event;
                state.save(db);
                requireLease(world);
                return started = true;
            });
        }
        catch (DatabaseException error)
        {
            warning!"Arena season start will retry: %s"(error.msg);
            return false;
        }
        if (started)
            publishChanges(world, changedTeams);
        return started;
    }

    private void requestQueue(WorldContext world, bool open, uint closeEvent)
    {
        const realm = cast(uint)(world.playerGuid(1) >> 32);
        pending = true;
        world.services.call!(BattlegroundQueueHost.arenaSeasonQueue)(ArenaSeasonQueue(realm, open), (bool ready) {
            pending = false;
            if (ready && !open && closeEvent && world.keepsHonorWeek
                    && !world.calendar.gameEvents.isActive(cast(ushort) closeEvent))
                finish(world, closeEvent);
        });
    }

    private void finish(WorldContext world, uint event)
    {
        import dmangos.log : warning;

        if (!world.canWrite() || !world.settleWrites())
            return;
        uint[] changedTeams;
        bool paid;
        try
        {
            world.database.commitGuildChange((WorldDatabase db, ulong revision) {
                auto state = SeasonState.load(db, resetAtSeasonStart ? Yes.lock : No.lock);
                if (state.openEvent != event || db.pendingArenaResults().length || db.pendingArenaForfeits().length)
                    return false;
                auto teams = db.loadArenaTeams();
                const index = event - firstEvent;
                pay(world, db, state, awards(teams, firstSeason + index), index);
                static if (!resetAtSeasonStart)
                    changedTeams = resetStandings(db, teams);
                state.openEvent = 0;
                state.lastPaidEvent = event;
                state.save(db);
                requireLease(world);
                return paid = true;
            });
        }
        catch (DatabaseException error)
        {
            warning!"Arena season payout will retry: %s"(error.msg);
            return;
        }
        catch (IdsExhausted error)
        {
            warning!"Arena season payout will retry: %s"(error.msg);
            return;
        }
        if (paid)
        {
            noticedPayout = event;
            publishChanges(world, changedTeams);
        }
    }

    private void publishChanges(WorldContext world, const uint[] changedTeams)
    {
        // Reload online players before their next honor save can write old titles or Arena Points.
        const states = resetAtSeasonStart ? seasonWorldStates(world.calendar.gameEvents, world.database) : null;
        world.honorMaintained(resetAtSeasonStart ? Yes.arenaOnly : No.arenaOnly, states);
        foreach (id; changedTeams)
            world.guildReloaded(id, arenaTeam: true);
    }

    private static void requireLease(WorldContext world)
    {
        if (!world.canWrite())
            throw new DatabaseException("the arena season coordinator lost its write lease");
    }

    private static uint[] resetStandings(WorldDatabase db, ArenaTeamRecord[] teams)
    {
        uint[] changed;
        foreach (ref team; teams)
        {
            team.rating = arenaStartRating;
            team.rank = 1;
            team.gamesWeek = team.winsWeek = team.gamesSeason = team.winsSeason = 0;
            db.saveArenaTeam(team);
            foreach (ref member; team.members)
            {
                member.personalRating = arenaStartRating;
                member.gamesWeek = member.winsWeek = member.gamesSeason = member.winsSeason = 0;
                db.saveArenaTeamMember(team.id, member);
            }
            changed ~= team.id;
        }
        return changed;
    }

    private void pay(WorldContext world, WorldDatabase db, ref SeasonState state, Award[uint] winners, uint season)
    {
        enum mailLifetime = 30 * 86_400;
        foreach (guid; state.lastWinners)
            if (guid !in winners)
            {
                auto honor = db.loadHonor(guid).columns;
                honor.knownTitles &= ~arenaLadderTitleMask;
                if (honor.chosenTitle >= gladiator && honor.chosenTitle <= challenger)
                    honor.chosenTitle = 0;
                db.saveHonor(guid, honor, null);
            }
        const mount = seasonalMount[season];
        const mountTemplate = mount in world.worldData.items;
        state.lastWinners = null;
        foreach (guid, ref award; winners)
        {
            auto honor = db.loadHonor(guid).columns;
            honor.knownTitles = (honor.knownTitles & ~arenaLadderTitleMask) | (1UL << award.title);
            if (honor.chosenTitle >= gladiator && honor.chosenTitle <= challenger)
                honor.chosenTitle = award.title;
            if (award.first && seasonalTitle[season])
                grantSeasonTitle(honor, seasonalTitle[season]);
            db.saveHonor(guid, honor, null);
            state.lastWinners ~= guid;
            if (award.title != gladiator || mountTemplate is null)
                continue;
            auto item = new Item(world.nextItemGuid(), mountTemplate, world.playerGuid(guid));
            const record = item.record;
            db.saveLooseItem(record, guid);
            MailRecord mail;
            mail.id = world.nextMailId();
            mail.messageType = 3; // MAIL_CREATURE
            mail.sender = 26012;  // Arena Organizer
            mail.receiver = guid;
            mail.subject = "Arena season reward";
            mail.deliverTime = world.unixTime;
            mail.expireTime = mail.deliverTime + mailLifetime;
            mail.items = [MailItem(record.guid, record.entry)];
            db.sendMail(mail);
        }
    }
}

private void grantSeasonTitle(ref HonorColumns honor, uint bit)
{
    if (bit < 64)
        honor.knownTitles |= 1UL << bit;
    else
        honor.moreTitles[bit / 64 - 1] |= 1UL << (bit % 64);
}

unittest
{
    ArenaTeamRecord a, b, inactive;
    a.type = b.type = inactive.type = 2;
    a.rating = 2100;
    b.rating = 2000;
    inactive.rating = 2200;
    a.gamesSeason = b.gamesSeason = 25;
    inactive.gamesSeason = 19;
    a.members = [ArenaTeamMemberRecord(guid: 1, gamesSeason: 5, personalRating: 2000),
        ArenaTeamMemberRecord(guid: 2, gamesSeason: 4, personalRating: 2200)];
    b.members = [ArenaTeamMemberRecord(guid: 3, gamesSeason: 25, personalRating: 2000)];
    inactive.members = [ArenaTeamMemberRecord(guid: 4, gamesSeason: 19, personalRating: 2200)];
    const won = awards([a, b, inactive], 5);
    assert(won.length == 1 && won[1] == Award(gladiator, true));
}
