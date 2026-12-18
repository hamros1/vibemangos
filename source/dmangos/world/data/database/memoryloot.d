/**
 * `MemoryWorldDatabase`, the tests' `WorldDatabase`: loot paid out once. Mixed into that class, these use its tables
 * and its module's imports (`dmangos.world.data.database.memory`).
 */
module dmangos.world.data.database.memoryloot;

/// `LootStore` in memory.
package mixin template MemoryLootStore()
{
    void saveChestAward(uint owner, uint money, uint playerBytes2, const(ItemChange)[] changes,
        const InstanceChestRecord chest)
    {
        saveInventory(owner, money, playerBytes2, changes);
        saveInstanceChest(chest);
    }

    void saveCorpseAward(uint owner, uint money, uint playerBytes2, const(ItemChange)[] changes,
        const InstanceCorpseRecord corpse)
    {
        saveInventory(owner, money, playerBytes2, changes);
        saveInstanceCorpse(corpse, 0);
    }

    void savePickpocketAward(uint owner, uint money, uint playerBytes2, const(ItemChange)[] changes,
        const PickpocketRecord pocket)
    {
        saveInventory(owner, money, playerBytes2, changes);
        savePickpocket(pocket);
    }

    LootAwardResult loadLootAward(const ref LootAwardKey key)
    {
        return lootAwards.get(key, LootAwardResult.init);
    }

    bool claimLootAward(const ref LootAwardKey key, long now)
    {
        if (key in lootAwards)
            return false;
        lootAwards[key] = LootAwardResult(recorded: true, error: lootAwardClaimed);
        lootAwardTimes[key] = now;
        return true;
    }

    void expireLootAward(const ref LootAwardKey key, long now)
    {
        import dmangos.world.character.inventory : InventoryResult;

        if (auto recorded = key in lootAwards)
        {
            if (recorded.claimed && lootAwardTimes.get(key, 0) <= now - lootAwardClaimSeconds)
                *recorded = LootAwardResult(recorded: true, error: InventoryResult.itemNotFound);
        }
        else
            lootAwards[key] = LootAwardResult(recorded: true, error: InventoryResult.itemNotFound);
    }

    void saveLootAward(const ref LootAwardKey key, ubyte error, long now, uint money, uint playerBytes2,
        const(ItemChange)[] changes)
    {
        auto recorded = key in lootAwards;
        if (error)
        {
            if (recorded is null)
                lootAwards[key] = LootAwardResult(recorded: true, error: error);
            else if (recorded.claimed)
                *recorded = LootAwardResult(recorded: true, error: error);
        }
        else if (recorded !is null && recorded.claimed)
        {
            *recorded = LootAwardResult(recorded: true, error: 0);
            saveInventory(key.player, money, playerBytes2, changes);
        }
    }

    GroupLootRotation loadGroupLootRotation(uint group, ushort node, ulong drop)
    {
        auto turns = groupLootTurns.get(group, null);
        foreach (ref turn; turns)
            if (turn.node == node && turn.drop == drop)
                return turn.rotation;
        if (!turns.length)
            return GroupLootRotation.init;
        const last = turns[$ - 1].rotation;
        return GroupLootRotation(last.nextLooter, 0, last.order);
    }

    bool recordGroupLootRotation(uint group, ushort node, ulong drop, const ref GroupLootRotation turn, long now)
    {
        import std.algorithm.mutation : remove;

        if (group !in groups || loadGroupLootRotation(group, node, drop).assigned)
            return false;
        auto turns = groupLootTurns.get(group, null).remove!(turn => turn.at < now - 120);
        groupLootTurns[group] = turns ~ SavedLootTurn(node, drop, GroupLootRotation(turn.nextLooter, turn.assigned, turn.order.dup), now);
        return true;
    }

    bool saveLootCoinSplit(ushort issuer, ulong token, const(LootCoinCredit)[] shares)
    {
        foreach (ref share; shares)
        {
            const key = LootCoinKey(issuer, token, share.player);
            if (share.copper && key !in lootCredits)
                lootCredits[key] = SavedLootCoin(share.copper);
        }
        return true;
    }

    uint[] pendingLootCoinPlayers()
    {
        bool[uint] players;
        foreach (key, ref credit; lootCredits)
            if (!credit.paidAt)
                players[key.player] = true;
        return players.keys;
    }

    LootCoinRedemption redeemLootCoins(uint player, uint wallet, long now)
    {
        import dmangos.world.core.money : Copper;

        auto character = player in loadable;
        if (character is null)
            return LootCoinRedemption.init;
        Copper credited;
        foreach (key, ref credit; lootCredits)
            if (key.player == player && !credit.paidAt)
            {
                credited = credited + Copper(credit.copper);
                credit.paidAt = now;
            }
        const saved = moneySaves.get(player, [character.money, character.playerBytes2]);
        const money = (Copper(wallet) + credited).amount;
        if (credited)
            saveInventory(player, money, saved[1], null);
        return LootCoinRedemption(valid: true, wallet: money, credited.amount);
    }
}
