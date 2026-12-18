/// Seasonal titles and mounts from the realm's rated arena ladder. The four season windows are game events 53–56.
module dmangos.world.social.arenaseasons;

import std.algorithm.sorting : sort;
import dmangos.clientversion : isTbc, isWotlk;
import dmangos.plaindata : decode, encode;
import dmangos.world.character.inventory : Item;
import dmangos.world.core.context : IdsExhausted, WorldContext;
import dmangos.world.data.database : ArenaTeamMemberRecord, ArenaTeamRecord, MailItem, MailRecord, WorldDatabase, WorldStateStore;
import dmangos.world.instances.bgqueue : ArenaSeasonQueue, BattlegroundQueueHost;
import dmangos.world.instances.scripthost : fromHex, toHex;
import dmangos.world.social.arenateam : arenaStartRating;

private enum uint saveRow = 22, firstEvent = 53, lastEvent = 56;
private enum uint gladiator = 29, duelist = 30, rival = 31, challenger = 32;
private enum ulong ladderTitleMask = 15UL << gladiator;
private immutable uint[4] seasonalTitle = [0, 37, 40, 0];
private immutable uint[4] seasonalMount = [30609, 34092, 37676, 43516];

private struct SeasonState
{
    uint openEvent, lastPaidEvent;
    uint[] lastWinners; // Only the ladder titles granted by the previous automated payout expire here.

    static SeasonState load(WorldStateStore db)
    {
        const(ubyte)[] bytes = fromHex(db.worldState(saveRow));
        SeasonState result;
        if (bytes.length)
            decode(bytes, result);
        return result;
    }

    void save(WorldStateStore db) const
    {
        ubyte[] bytes;
        encode(bytes, this);
        db.saveWorldState(saveRow, toHex(bytes));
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

private Award[uint] awards(ArenaTeamRecord[] teams)
{
    Award[uint] result;
    foreach (bracket; [2, 3, 5])
    {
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
                if (qualifies(*team, member))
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
    private uint noticedPayout;
    private bool seen, pending;

    void poll(WorldContext world)
    {
        static if (isTbc && !isWotlk)
        {
            auto current = SeasonState.load(world.database);
            if (seen && current.lastPaidEvent != noticedPayout)
                world.honorMaintained();
            noticedPayout = current.lastPaidEvent;
            seen = true;
            if (!world.keepsHonorWeek || pending)
                return;
            uint event;
            foreach (candidate; firstEvent .. lastEvent + 1)
                if (world.calendar.gameEvents.isActive(cast(ushort) candidate))
                    event = candidate;
            const closing = current.openEvent && current.openEvent != event;
            if (!closing && event && !current.openEvent && event != current.lastPaidEvent)
            {
                current.openEvent = event;
                current.save(world.database);
            }
            if (!current.openEvent && !current.lastPaidEvent && !event)
                return; // Realms without a scheduled season still use their existing rated ladder.
            requestQueue(world, !closing && event && event != current.lastPaidEvent, closing ? current.openEvent : 0);
        }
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
        import dmangos.mysql : DatabaseException;

        if (!world.canWrite() || !world.settleWrites())
            return;
        uint[] changedTeams;
        try
        {
            world.database.commitGuildChange((WorldDatabase db, ulong revision) {
                auto state = SeasonState.load(db);
                if (state.openEvent != event || db.pendingArenaResults().length || db.pendingArenaForfeits().length)
                    return false;
                auto teams = db.loadArenaTeams();
                pay(world, db, state, awards(teams), event - firstEvent);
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
                    changedTeams ~= team.id;
                }
                state.openEvent = 0;
                state.lastPaidEvent = event;
                state.save(db);
                if (!world.canWrite())
                    throw new DatabaseException("the arena season coordinator lost its write lease");
                return true;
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
        // At once: an online winner's next honor save would write the titles it knew over the new ones.
        world.honorMaintained();
        noticedPayout = event;
        foreach (id; changedTeams)
            world.guildReloaded(id, arenaTeam: true);
    }

    private void pay(WorldContext world, WorldDatabase db, ref SeasonState state, Award[uint] winners, uint season)
    {
        enum mailLifetime = 30 * 86_400;
        foreach (guid; state.lastWinners)
            if (guid !in winners)
            {
                auto honor = db.loadHonor(guid).columns;
                honor.knownTitles &= ~ladderTitleMask;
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
            honor.knownTitles = (honor.knownTitles & ~ladderTitleMask) | (1UL << award.title);
            if (honor.chosenTitle >= gladiator && honor.chosenTitle <= challenger)
                honor.chosenTitle = award.title;
            if (award.first && seasonalTitle[season])
                honor.knownTitles |= 1UL << seasonalTitle[season];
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
    const won = awards([a, b, inactive]);
    assert(won.length == 1 && won[1] == Award(gladiator, true));
}
