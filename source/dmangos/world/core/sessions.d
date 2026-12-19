/**
 * The sessions authenticated on this node, one per account: registered, replaced by a later login of the account,
 * forgotten, and in a cluster claimed from the coordinator, granted or evicted (`SessionHandler`, docs/CLUSTER.md).
 * An account another node may load next is released only once its saves are written.
 */
module dmangos.world.core.sessions;

import core.time : MonoTime, msecs;
import dmangos.cluster.node : SessionHandler;
import dmangos.world.cluster.hooks : ClusterHooks;
import dmangos.world.session : WorldSession;
import dmangos.world.core.writebehind : Writer;
import dmangos.log : info;

/// See the module documentation.
final class Sessions : SessionHandler
{
    private ClusterHooks cluster;
    private Writer delegate() writer; // the world's write-behind, once there is one (null in some tests)

    /// Authenticated sessions by account id; one per account.
    private WorldSession[uint] byAccount;
    private ulong[WorldSession] serials;   // each session's number on this node
    private ulong nextSerial = 1;
    private bool[ulong] grantedSerials; // the sessions a coordinator let into the world
    private ulong[WorldSession] logoutsAfterWrites;

    /// The most sessions that were online at once, for the `uptime` table.
    size_t peakSessions;

    /// Sessions authenticated since start-up.
    size_t acceptedSessions;

    ///
    this(ClusterHooks cluster, Writer delegate() writer)
    {
        this.cluster = cluster;
        this.writer = writer;
    }

    /// The session of an account on this node, if any.
    WorldSession sessionOf(uint account)
    {
        return byAccount.get(account, null);
    }

    /// Every session on this node.
    WorldSession[] allSessions()
    {
        return byAccount.values;
    }

    /// The sessions connected from the address (`.kick`).
    WorldSession[] sessionsFrom(string address)
    {
        import std.algorithm.iteration : filter;
        import std.array : array;

        return byAccount.byValue.filter!(session => session.address == address).array;
    }

    /// Number of authenticated sessions.
    @property size_t sessionCount() const
    {
        return byAccount.length;
    }

    /// The coordinator's serial for this particular login, even if a replacement is waiting.
    ulong sessionSerial(WorldSession session)
    {
        return serials.get(session, 0);
    }

    /// Registers an authenticated session, kicking any earlier one of the same account.
    void addSession(uint accountId, WorldSession session)
    {
        if (auto previous = accountId in byAccount)
            if (*previous !is session)
                previous.kick("logged in again from elsewhere");
        byAccount[accountId] = session;
        ++acceptedSessions;
        if (byAccount.length > peakSessions)
            peakSessions = byAccount.length;
        const serial = serials[session] = nextSerial++;
        if (cluster.claimSession is null)
            session.admit();
        else
            cluster.claimSession(accountId, serial, held: false);
    }

    /// Captures the writer's position after the last local logout save was queued.
    package(dmangos.world) void completeLogoutAfterWrites(WorldSession session)
    {
        auto writes = writer();
        const mark = writes is null ? 0 : writes.mark;
        if (writes is null || writes.writtenThrough(mark))
            session.logoutSaved();
        else
            logoutsAfterWrites[session] = mark;
    }

    private void finishSettledLogouts()
    {
        if (!logoutsAfterWrites.length)
            return;
        const through = writer().writtenUpTo;
        foreach (session; logoutsAfterWrites.keys)
            if (session.wantsClose || logoutsAfterWrites[session] <= through)
            {
                logoutsAfterWrites.remove(session);
                session.logoutSaved();
            }
    }

    /**
     * Forgets a session, unless a newer one for the account has replaced it. In a cluster its
     * account is released, whether or not a newer one replaced it: the newer one waits for that.
     */
    void removeSession(uint accountId, WorldSession session)
    {
        if (auto current = accountId in byAccount)
            if (*current is session)
                byAccount.remove(accountId);
        if (auto serial = session in serials)
        {
            if (cluster.releaseSession !is null)
            {
                // Another node may load the account's characters next: they are saved first. The release waits
                // for the writes queued until now (`releaseSettled`), not the game loop, and not for
                // writes queued after it.
                auto writes = writer();
                if (writes is null || writes.writtenThrough(writes.mark))
                    cluster.releaseSession(accountId, *serial);
                else
                    releasesAfterWrites ~= PendingRelease(accountId, *serial, writes.mark, MonoTime.currTime);
            }
            grantedSerials.remove(*serial);
            serials.remove(session);
        }
    }

    private static struct PendingRelease
    {
        uint account;
        ulong serial;
        ulong mark;    // the newest write queued as it left (`Writer.mark`): its saves among them
        MonoTime left; // when it left
    }
    private PendingRelease[] releasesAfterWrites;

    /// Releases each account `removeSession` kept once the writes queued as it left are written (each tick).
    void releaseSettled()
    {
        finishSettledLogouts();
        if (!releasesAfterWrites.length)
            return;
        auto writes = writer();
        PendingRelease[] waiting;
        foreach (release; releasesAfterWrites)
            if (writes is null || writes.writtenThrough(release.mark))
            {
                // A release waits a tick or two for its saves: only a longer wait is told.
                if (MonoTime.currTime - release.left >= 500.msecs)
                    info!"account %s released now that its saves are written"(release.account);
                cluster.releaseSession(release.account, release.serial);
            }
            else
                waiting ~= release;
        releasesAfterWrites = waiting;
    }

    /// See `SessionHandler.sessionGranted`.
    void sessionGranted(uint account, ulong serial)
    {
        if (auto session = account in byAccount)
            if (serials.get(*session, 0) == serial)
            {
                grantedSerials[serial] = true;
                session.admit();
            }
    }

    /// See `SessionHandler.sessionEvicted`.
    void sessionEvicted(uint account, ulong serial)
    {
        foreach (session, s; serials)
            if (s == serial)
                return session.kick("logged in on another node of the realm");
    }

    /// Ends every session.
    void kickAll(string reason)
    {
        foreach (session; byAccount.values)
            session.kick(reason);
    }

    /// See `SessionHandler.claimAll`: every session of this node, again.
    void claimAll()
    {
        if (cluster.claimSession is null)
            return;
        foreach (account, session; byAccount)
            if (auto serial = session in serials)
                cluster.claimSession(account, *serial, (*serial in grantedSerials) !is null);
    }
}
