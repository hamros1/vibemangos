/**
 * `MemoryWorldDatabase`, the tests' `WorldDatabase`: honor and battlegrounds. Mixed into that class, these use its
 * tables and its module's imports (`dmangos.world.data.database.memory`).
 */
module dmangos.world.data.database.memorypvp;

/// `PvpStore` in memory.
package mixin template MemoryPvpStore()
{
    BattlegroundCheckpoint[] loadBattlegroundCheckpoints(uint realm, uint map, long since)
    {
        import std.algorithm.searching : startsWith;

        BattlegroundCheckpoint[] rows;
        foreach (row; battlegroundCheckpoints.get(realm, null).get(map, null))
            if (row.state.length && (row.at >= since || row.state.startsWith("F:")))
                rows ~= row;
        return rows;
    }
    bool saveBattlegroundCheckpoint(uint realm, uint map, const ref BattlegroundCheckpoint checkpoint)
    {
        return saveBattlegroundCheckpoint(realm, map, checkpoint, null);
    }

    bool saveBattlegroundCheckpoint(uint realm, uint map, const ref BattlegroundCheckpoint checkpoint,
        const(BattlegroundEventReward)[] rewards)
    {
        auto refRows = &battlegroundCheckpoints.require(realm, null).require(map, null);
        if (refRows.get(checkpoint.instance, BattlegroundCheckpoint.init).revision != checkpoint.revision)
            return false;
        (*refRows)[checkpoint.instance] = checkpoint;
        ++(*refRows)[checkpoint.instance].revision;
        foreach (ref reward; rewards)
            battlegroundEventRewards.require([reward.reward.realm, reward.reward.match, reward.event,
                reward.reward.player], cast(BattlegroundEventReward) reward);
        return true;
    }

    BattlegroundEventReward[] pendingBattlegroundEventRewards()
    {
        BattlegroundEventReward[] pending;
        foreach (key, ref reward; battlegroundEventRewards)
            if (key !in paidBattlegroundEvents)
                pending ~= reward;
        return pending;
    }

    bool payBattlegroundEventReward(const ref BattlegroundEventReward reward, const ref BattlegroundPayment payment)
    {
        const ulong[4] key = [reward.reward.realm, reward.reward.match, reward.event, reward.reward.player];
        if (key !in battlegroundEventRewards || key in paidBattlegroundEvents)
            return false;
        paidBattlegroundEvents[key] = true;
        if (payment.quests.length)
            saveQuestStatus(reward.reward.player, payment.quests);
        saveReputation(reward.reward.player, payment.reputation);
        if (reward.reward.honor)
            saveHonor(reward.reward.player, loadHonor(reward.reward.player).columns,
                [HonorPointRecord(0, reward.reward.player, reward.reward.honor, reward.reward.honorDay, 1)]);
        return true;
    }

    bool publishBattlegroundResult(uint realm, uint match, const PvpStatsBattleground result,
        const(PvpStatsPlayer)[] scores, const(BattlegroundReward)[] rewards, bool keepStatistics)
    {
        const uint[2] key = [realm, match];
        if (key in publishedBattlegroundResults)
            return true;
        publishedBattlegroundResults[key] = true;
        foreach (ref reward; rewards)
            battlegroundRewards[[realm, match, reward.player]] = cast(BattlegroundReward) reward;
        if (keepStatistics)
            savePvpStats(result, scores);
        return true;
    }

    BattlegroundReward[] pendingBattlegroundRewards() { return battlegroundRewards.values; }

    bool payBattlegroundReward(const ref BattlegroundReward reward, const ref BattlegroundPayment payment)
    {
        if (!battlegroundRewards.remove([reward.realm, reward.match, reward.player]))
            return false;
        if (payment.inventory.length)
            saveInventory(reward.player, payment.money, payment.playerBytes, payment.inventory);
        if (payment.mail.id)
        {
            saveLooseItem(payment.mailedItem, reward.player);
            sendMail(payment.mail);
        }
        saveReputation(reward.player, payment.reputation);
        if (reward.honor)
            saveHonor(reward.player, loadHonor(reward.player).columns,
                [HonorPointRecord(0, reward.player, reward.honor, reward.honorDay, 1)]);
        return true;
    }
    void savePvpStats(const PvpStatsBattleground battle, const(PvpStatsPlayer)[] players)
    {
        pvpStatsRows ~= battle;
        pvpStatsPlayerRows ~= players.dup;
    }
    HonorRecord loadHonor(uint player)
    {
        auto found = honorRows.get(player, HonorRecord.init);
        found.arenaSeason = arenaSeasonStamp(worldState(arenaSeasonSaveId));
        return found;
    }
    BattlegroundData loadBattlegroundData(uint player) { return battlegroundRows.get(player, BattlegroundData.init); }
    void saveBattlegroundData(uint player, const BattlegroundData data)
    {
        if (data == BattlegroundData.init)
            battlegroundRows.remove(player);
        else
            battlegroundRows[player] = data;
    }
    void saveHonor(uint player, const HonorColumns columns, const(HonorPointRecord)[] added)
    {
        auto record = &honorRows.require(player, HonorRecord.init);
        record.columns = columns;
        record.points ~= added;
    }

    void saveWrathHonor(uint player, const HonorColumns columns, const(HonorPointRecord)[] added,
        ArenaSeasonStamp arenaSeason)
    {
        HonorColumns saved = columns;
        const season = arenaSeasonStamp(worldState(arenaSeasonSaveId));
        if (arenaSeason != season)
            keepArenaRollover(saved, loadHonor(player).columns, arenaSeason, season);
        saveHonor(player, saved, added);
    }
    void resetArenaPoints()
    {
        foreach (ref record; honorRows)
            record.columns.arenaCurrency = 0;
    }

    uint nextHonorMaintenance() { return nextMaintenance; }
    void setNextHonorMaintenance(uint day) { nextMaintenance = day; }
    uint oldestHonorDay()
    {
        import dmangos.world.combat.honor : dateOfHonorDay;

        uint oldest;
        foreach (ref r; honorRows)
            foreach (ref p; r.points)
                if (p.type == 1 && (oldest == 0 || dateOfHonorDay(p.date) < dateOfHonorDay(oldest)))
                    oldest = p.date;
        return oldest;
    }
    HonorWeekEntry[] honorWeek(uint from, uint until)
    {
        import dmangos.world.combat.honor : dateOfHonorDay;

        HonorWeekEntry[] found;
        foreach (guid, ref r; honorRows)
        {
            HonorWeekEntry e;
            e.guid = guid;
            e.storedRating = r.columns.storedRating;
            foreach (ref c; characterLists)
                foreach (ref ch; c)
                    if (ch.guid == guid)
                        e.race = ch.race;
            bool any;
            foreach (ref p; r.points)
                if (p.type == 1 && dateOfHonorDay(p.date) >= dateOfHonorDay(from) && dateOfHonorDay(p.date) < dateOfHonorDay(until))
                {
                    any = true;
                    e.honor += p.honor;
                    e.kills += p.victimType == 3 || p.victimType == 4;
                }
            if (any)
                found ~= e;
        }
        return found;
    }
    void setHonorRating(uint player, float rating, uint standing, bool setStanding)
    {
        auto r = &honorRows.require(player, HonorRecord.init);
        r.columns.storedRating = rating;
        if (setStanding)
            r.columns.standing = standing;
    }
    void clearHonorStandings()
    {
        foreach (ref r; honorRows)
            r.columns.standing = 0;
    }
    void foldHonorPoints(uint day)
    {
        import dmangos.world.combat.honor : dateOfHonorDay;

        foreach (ref r; honorRows)
        {
            typeof(r.points) kept;
            foreach (ref p; r.points)
            {
                if (dateOfHonorDay(p.date) >= dateOfHonorDay(day))
                {
                    kept ~= p;
                    continue;
                }
                if (p.victimType == 3 || p.victimType == 4)
                {
                    if (p.type == 1)
                        ++r.columns.storedHonorableKills;
                    else
                        ++r.columns.storedDishonorableKills;
                }
            }
            r.points = kept;
        }
    }
}
