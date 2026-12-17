/// Who is online, as the databases say (`characters.online`, `account.active_realm_id`): a part of `CharacterStore`.
module dmangos.world.character.onlinemarks;

package mixin template OnlineMarks()
{
    /// `characters.online`, and `account.active_realm_id` on the login database.
    void setOnline(uint guid, uint accountId, bool online, uint realmId)
    {
        characters.execute!"UPDATE characters SET online = ? WHERE guid = ?"(online ? 1 : 0, guid);
        if (online)
            login.execute!"UPDATE account SET active_realm_id = ? WHERE id = ?"(realmId, accountId);
        else // handing this account off or leaving this realm must preserve a newer login to another realm
            login.execute!"UPDATE account SET active_realm_id = 0 WHERE id = ? AND active_realm_id = ?"(accountId, realmId);
    }

    /// At start-up: nobody is online on this realm (`clearOnlineAccounts`).
    void markAllOffline(uint realmId)
    {
        characters.execute!"UPDATE characters SET online = 0 WHERE online <> 0"();
        login.execute!"UPDATE account SET active_realm_id = 0 WHERE active_realm_id = ?"(realmId);
    }

    /// At a cluster node's start-up: nobody it played last is online (`WorldDatabase.markOfflineOf`).
    void markOfflineOf(uint stream, uint realmId)
    {
        const alone = realmId << 16;
        uint[2][] left; // guid, account
        foreach (row; characters.query!("SELECT c.guid, c.account FROM characters c LEFT JOIN dmangos_character_owner o "
                ~ "ON o.guid = c.guid WHERE c.online <> 0 AND COALESCE(o.stream, ?) IN (?, ?)")(alone, stream, alone))
            left ~= [row.get!uint(0), row.get!uint(1)];
        foreach (character; left)
            setOnline(character[0], character[1], online: false, realmId);
    }
}
