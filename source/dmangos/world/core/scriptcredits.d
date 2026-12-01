/**
 * Quest credit a script gave a player another node simulates (a kill, an exploration, a failure): the realm's
 * character database keeps it until the player's node applies it, and a message from the giving node only speeds that
 * up. Applied once: the quest log is saved and the credit consumed in the database before the player sees it.
 */
module dmangos.world.core.scriptcredits;

import core.time : MonoTime, seconds;
import dmangos.cluster.protocol : ScriptQuestCredit;
import dmangos.world.character : Character, PlayerDirectory;
import dmangos.world.core.worldenvironment : WorldEnvironment;

/// See the module documentation.
final class ScriptCredits
{
    private WorldEnvironment env;
    private PlayerDirectory players;
    private bool delegate() settleWrites; // the world's writes in the database (`WorldContext.settleWrites`)
    private MonoTime nextPoll;

    ///
    this(WorldEnvironment env, PlayerDirectory players, bool delegate() settleWrites)
    {
        this.env = env;
        this.players = players;
        this.settleWrites = settleWrites;
    }

    /// The message speeds up delivery. The realm's character database keeps the credit until its owner applies it.
    void arrived(const ref ScriptQuestCredit credit)
    {
        auto player = players.onlinePlayer(credit.player);
        if (player is null || player.player is null || player.transferring || !env.canWrite())
            return;
        apply(player, credit);
    }

    /// Once a second, the credits the database holds for this realm's players here (each tick).
    void poll(MonoTime now)
    {
        import dmangos.log : warning;
        import dmangos.mysql : DatabaseException;

        if (now < nextPoll || !env.canWrite() || !players.onlinePlayers().length)
            return;
        nextPoll = now + 1.seconds;
        try
        {
            foreach (ref credit; env.worldDatabase.pendingScriptQuestCredits(env.settings.realmId))
                arrived(credit);
        }
        catch (DatabaseException error)
            warning!"could not deliver a script quest credit: %s"(error.msg);
    }

    private void apply(Character player, const ref ScriptQuestCredit credit)
    {
        import dmangos.mysql : DatabaseException;
        import dmangos.world.creatures.dbscripts : ScriptQuestEffect;
        import dmangos.world.character.quests : QuestStatus;

        if (player.savedUnread)
            return;
        alias Kind = ScriptQuestEffect.Kind;
        const kind = credit.kind == ScriptQuestCredit.Kind.explored ? Kind.explored
            : credit.kind == ScriptQuestCredit.Kind.failed ? Kind.failed : Kind.kill;
        auto effect = ScriptQuestEffect(player, kind, credit.quest, credit.rewarder);
        QuestStatus[uint] proposed;
        effect.apply(&proposed);
        player.quests.save();
        if (!settleWrites())
            return;
        try
        {
            if (!env.worldDatabase.consumeScriptQuestCredit(env.settings.realmId, credit, proposed.values))
                return;
        }
        catch (DatabaseException error)
        {
            // A lost reply may hide a successful payment. Re-read the durable quest log on login.
            player.connection.kick("lost the connection while saving quest credit");
            throw error;
        }
        effect.apply();
        player.flushPlayerChanges();
    }
}
