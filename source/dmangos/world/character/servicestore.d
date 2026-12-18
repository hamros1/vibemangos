/**
 * The checkpoints of the cluster's services and of battlegrounds, and the rewards battlegrounds still owe.
 * Mixed into `CharacterStatements` (`dmangos.world.character.store`), whose imports it uses.
 */
module dmangos.world.character.servicestore;

package mixin template ServiceStore()
{
    private template checkpointTable(ServiceKind kind)
    {
        static if (kind == ServiceKind.channels)
            enum checkpointTable = "dmangos_channel_checkpoint";
        else static if (kind == ServiceKind.battlegroundQueue)
            enum checkpointTable = "dmangos_bg_queue_checkpoint";
        else static if (kind == ServiceKind.weather)
            enum checkpointTable = "dmangos_weather_checkpoint";
        else static if (kind == ServiceKind.groupQueue)
            enum checkpointTable = "dmangos_group_checkpoint";
        else static if (kind == ServiceKind.warEffort)
            enum checkpointTable = "dmangos_war_effort_checkpoint"; // with its answers (cluster finding 3)
        else
            static assert(false, "unexpected checkpoint service");
    }

    private alias checkpointed = checkpointedServices;

    ServiceCheckpoint loadServiceCheckpoint(ServiceKind kind, uint realm)
    {
        static foreach (candidate; checkpointed)
            if (kind == candidate)
            {
                foreach (row; characters.query!("SELECT revision, saved_at, node, state FROM "
                    ~ checkpointTable!candidate ~ " WHERE realm = ?")(realm))
                    return ServiceCheckpoint(row.get!ulong(0), row.get!long(1), cast(ushort) row.get!uint(2),
                        row.get!string(3));
                return ServiceCheckpoint.init;
            }
        assert(0, "unexpected checkpoint service");
    }

    bool saveServiceCheckpoint(ServiceKind kind, uint realm, const ref ServiceCheckpoint checkpoint)
    {
        static foreach (candidate; checkpointed)
            if (kind == candidate)
            {
                if (!checkpoint.revision)
                    return characters.execute!("INSERT IGNORE INTO " ~ checkpointTable!candidate
                        ~ " (realm, revision, saved_at, node, state) VALUES (?, 1, ?, ?, ?)")(
                            realm, checkpoint.at, checkpoint.node, checkpoint.state) == 1;
                return characters.execute!("UPDATE " ~ checkpointTable!candidate
                    ~ " SET revision = revision + 1, saved_at = ?, node = ?, state = ? WHERE realm = ? AND revision = ?")(
                        checkpoint.at, checkpoint.node, checkpoint.state, realm, checkpoint.revision) == 1;
            }
        assert(0, "unexpected checkpoint service");
    }

    BattlegroundCheckpoint[] loadBattlegroundCheckpoints(uint realm, uint map, long since)
    {
        BattlegroundCheckpoint[] matches;
        foreach (row; characters.query!"SELECT instance, revision, saved_at, state FROM dmangos_bg_match_checkpoint
            WHERE realm = ? AND map = ? AND state <> '' AND (saved_at >= ? OR state LIKE 'F:%')"(realm, map, since))
            matches ~= BattlegroundCheckpoint(row.get!uint(0), row.get!ulong(1), row.get!long(2), row.get!string(3));
        return matches;
    }

    bool saveBattlegroundCheckpoint(uint realm, uint map, const ref BattlegroundCheckpoint checkpoint,
        const(BattlegroundEventReward)[] rewards)
    {
        if (!rewards.length)
            return saveBattlegroundCheckpoint(realm, map, checkpoint);
        bool saved;
        characters.transaction({
            // The rewards only with the checkpoint that records their objectives: a superseded owner writes neither.
            saved = saveBattlegroundCheckpoint(realm, map, checkpoint);
            if (!saved)
                return;
            foreach (ref reward; rewards)
                characters.execute!"INSERT IGNORE INTO dmangos_bg_event_reward (realm, instance, event, player, reward)
                    VALUES (?, ?, ?, ?, ?)"(reward.reward.realm, reward.reward.match, reward.event, reward.reward.player,
                        encodeBattleResult(cast(BattlegroundEventReward) reward));
        });
        return saved;
    }

    bool saveBattlegroundCheckpoint(uint realm, uint map, const ref BattlegroundCheckpoint checkpoint)
    {
        if (!checkpoint.revision)
            return characters.execute!"INSERT IGNORE INTO dmangos_bg_match_checkpoint
                (realm, map, instance, revision, saved_at, state) VALUES (?, ?, ?, 1, ?, ?)"(
                    realm, map, checkpoint.instance, checkpoint.at, checkpoint.state) == 1;
        return characters.execute!"UPDATE dmangos_bg_match_checkpoint
            SET revision = revision + 1, saved_at = ?, state = ?
            WHERE realm = ? AND map = ? AND instance = ? AND revision = ?"(
                checkpoint.at, checkpoint.state, realm, map, checkpoint.instance, checkpoint.revision) == 1;
    }

    private static string encodeBattleResult(T)(T value)
    {
        import dmangos.bytes : ByteWriter;
        import dmangos.world.instances.battlegroundstate : BattlegroundState;
        import std.base64 : Base64;

        ByteWriter bytes;
        auto writer = BattlegroundState(writer: &bytes);
        writer.transfer(value);
        return Base64.encode(bytes.data).idup;
    }

    bool publishBattlegroundResult(uint realm, uint match, const PvpStatsBattleground result,
        const(PvpStatsPlayer)[] scores, const(BattlegroundReward)[] rewards, bool keepStatistics)
    {
        const encodedScores = encodeBattleResult(scores.dup);
        characters.transaction({
            if (!characters.execute!"INSERT IGNORE INTO dmangos_bg_result
                (realm, instance, winner, bracket, type, scores) VALUES (?, ?, ?, ?, ?, ?)"(
                    realm, match, result.winner, result.bracket, result.type, encodedScores))
                return;
            foreach (ref reward; rewards)
                characters.execute!"INSERT INTO dmangos_bg_reward (realm, instance, player, reward)
                    VALUES (?, ?, ?, ?)"(realm, match, reward.player, encodeBattleResult(cast(BattlegroundReward) reward));
            if (keepStatistics)
                savePvpStats(result, scores);
        });
        return true;
    }

    BattlegroundReward[] pendingBattlegroundRewards()
    {
        import dmangos.bytes : ByteReader;
        import dmangos.world.instances.battlegroundstate : BattlegroundState;
        import std.base64 : Base64;

        BattlegroundReward[] pending;
        foreach (row; characters.query!"SELECT reward FROM dmangos_bg_reward WHERE paid = FALSE ORDER BY realm, instance"())
        {
            auto bytes = ByteReader(Base64.decode(row.get!string(0)));
            auto reader = BattlegroundState(reader: &bytes);
            BattlegroundReward reward;
            reader.transfer(reward);
            pending ~= reward;
        }
        return pending;
    }

    BattlegroundEventReward[] pendingBattlegroundEventRewards()
    {
        import dmangos.bytes : ByteReader;
        import dmangos.world.instances.battlegroundstate : BattlegroundState;
        import std.base64 : Base64;

        BattlegroundEventReward[] pending;
        foreach (row; characters.query!"SELECT reward FROM dmangos_bg_event_reward WHERE paid = FALSE
            ORDER BY realm, instance, event"())
        {
            auto bytes = ByteReader(Base64.decode(row.get!string(0)));
            auto reader = BattlegroundState(reader: &bytes);
            BattlegroundEventReward reward;
            reader.transfer(reward);
            pending ~= reward;
        }
        return pending;
    }

    bool payBattlegroundEventReward(const ref BattlegroundEventReward reward, const ref BattlegroundPayment payment)
    {
        bool applied;
        characters.transaction({
            applied = false;
            if (!characters.execute!"UPDATE dmangos_bg_event_reward SET paid = TRUE
                WHERE realm = ? AND instance = ? AND event = ? AND player = ? AND paid = FALSE"(
                    reward.reward.realm, reward.reward.match, reward.event, reward.reward.player))
                return;
            applied = true;
            writeBattlegroundPayment(reward.reward, payment);
        });
        return applied;
    }

    bool payBattlegroundReward(const ref BattlegroundReward reward, const ref BattlegroundPayment payment)
    {
        bool applied;
        characters.transaction({
            if (!characters.execute!"UPDATE dmangos_bg_reward SET paid = TRUE
                WHERE realm = ? AND instance = ? AND player = ? AND paid = FALSE"(
                    reward.realm, reward.match, reward.player))
                return;
            applied = true; // also true if a retry finds that the first COMMIT took effect
            writeBattlegroundPayment(reward, payment);
        });
        return applied;
    }

    /// A reward's writes, in its receipt's transaction.
    private void writeBattlegroundPayment(const ref BattlegroundReward reward, const ref BattlegroundPayment payment)
    {
        {
            if (payment.quests.length)
                saveQuestStatus(reward.player, payment.quests);
            if (payment.inventory.length)
                saveInventory(reward.player, payment.money, payment.playerBytes, payment.inventory);
            if (payment.mail.id)
            {
                saveLooseItem(payment.mailedItem, reward.player);
                sendMailRecord(payment.mail);
            }
            saveReputation(reward.player, payment.reputation);
            if (reward.honor)
                characters.execute!"INSERT INTO character_honor_cp (guid, victim_type, victim, honor, date, type)
                    VALUES (?, 0, ?, ?, ?, 1)"(reward.player, reward.player, float(reward.honor), reward.honorDay);
        }
    }
}
