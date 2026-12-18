/**
 * A connection between two nodes (docs/CLUSTER.md), as a `NetSession` on the server's
 * event loop: no thread, no lock.
 *
 * The dialer speaks first with its `Hello`; the other side checks it, through its `LinkOwner`, and
 * answers with its own or with a `Reject`. With a `cluster.key` both first prove that they know it
 * (`cluster/linkkey.d`). Once open, every message carries a sequence number from the
 * sender's `PeerSequences`, which outlive the link: after a reconnect to the same incarnation of a
 * peer the numbers continue, so a message received twice is recognized and dropped.
 *
 * Delivery is reliable across reconnects. Each side keeps the messages it sent until the peer
 * acknowledges them: every heartbeat says the highest sequence number its sender has received (all
 * below it too). When a link to the same peer incarnation opens again, new messages wait until the
 * peer's first heartbeat says what it has; then everything after that is sent again, in order, before
 * them. A peer that restarted (a new incarnation) starts afresh. If more than `retainLimit` bytes wait
 * for an acknowledgement the oldest are given up and the gap is logged where it shows; a receiver that
 * sees a sequence number skip logs it too (`gaps`).
 *
 * Heartbeats themselves carry no sequence number (0): they go out every `heartbeat`, measure the round
 * trip and acknowledge; a link that hears nothing for `failureTimeout` closes.
 *
 * Messages are written straight into the output buffer, which the server takes over (one
 * allocation per batch of messages, not per message), and input is parsed in place.
 *
 * One read can bring thousands of messages (a crowd logging out on the peer), each of which may wait on the
 * database. They are dealt with for `inputBudget` at a time, in order; the rest wait for the next turn of the loop
 * (`QueuedInput`), so that the ticks, with their heartbeats and lease renewals, go on meanwhile. Heartbeats and
 * quorum lease replies are dealt with as they arrive, ahead of the messages waiting: they only measure time and
 * acknowledge, and what this side acknowledges is what it has dealt with, so the peer still sends the waiting ones
 * again after a reconnect.
 */
module dmangos.cluster.link;

import core.time : Duration, MonoTime, msecs, usecs;

import dmangos.bytes : ByteReader, ByteWriter;
import dmangos.cluster.linkkey : LinkSide, linkProof;
import dmangos.cluster.protocol;
import dmangos.net.server : BulkInput, NetSession, QueuedInput;

/// How many bytes of unacknowledged messages a node keeps for one peer before giving the oldest up.
enum size_t retainLimit = 64 * 1024 * 1024;

/// How long one turn of the loop deals with a link's messages before the rest wait for the next (`Link.workOffInput`).
enum Duration inputBudget = 50.msecs;

/// Messages kept to deal with later beyond which the server reads no more from the link for now.
enum size_t heldLimit = 16 * 1024 * 1024;

/**
 * Sequence numbers between this node and one peer node, kept across that peer's links, and the
 * messages sent to it that it has not acknowledged yet.
 */
final class PeerSequences
{
    ulong incarnation;   /// the peer incarnation `lastReceived` counts from
    ulong nextSend = 1;
    ulong lastReceived;
    ulong duplicates;    /// frames dropped because they had been received already
    ulong gaps;          /// times a sequence number skipped (messages lost for good)
    ulong resent;        /// messages sent again after a reconnect

    private
    {
        ubyte[] log;           // the unacknowledged frames, back to back, from `head`
        size_t head;
        ulong[] seqs;          // each frame's sequence number ...
        size_t[] ends;         // ... and where it ends in `log`, from `first`
        size_t first;
    }

    /**
     * A new incarnation of the peer numbers its frames from 1 again, and has none of what was sent
     * to the one before.
     */
    void meet(ulong peerIncarnation) pure nothrow @safe
    {
        if (peerIncarnation != incarnation)
        {
            incarnation = peerIncarnation;
            lastReceived = 0;
            forgetAll();
        }
    }

    /// Bytes waiting for an acknowledgement.
    @property size_t retained() const pure nothrow @nogc @safe
    {
        return log.length - head;
    }

    /// Messages waiting for an acknowledgement.
    @property size_t retainedCount() const pure nothrow @nogc @safe
    {
        return seqs.length - first;
    }

    /// A frame just sent, kept until acknowledged; past `retainLimit` the oldest are given up.
    void retain(ulong sequence, const(ubyte)[] frame) pure nothrow @safe
    {
        log ~= frame;
        seqs ~= sequence;
        ends ~= log.length;
        while (retained > retainLimit && first < seqs.length)
            dropFirst();
    }

    /// The peer has received everything up to `sequence`.
    void acknowledged(ulong sequence) pure nothrow @safe
    {
        while (first < seqs.length && seqs[first] <= sequence)
            dropFirst();
        if (first == seqs.length)
            forgetAll();
        else if (head > log.length / 2) // keep the memory in use about what is retained
        {
            const shift = head;
            log = log[head .. $].dup;
            head = 0;
            seqs = seqs[first .. $].dup;
            ends = ends[first .. $].dup;
            first = 0;
            foreach (ref e; ends)
                e -= shift;
        }
    }

    /**
     * The frames retained after `sequence`, back to back, and how many; `complete` is false if some sent
     * after it were given up (`retainLimit`).
     */
    const(ubyte)[] after(ulong sequence, out size_t count, out bool complete) const pure nothrow @nogc @safe
    {
        size_t i = first;
        while (i < seqs.length && seqs[i] <= sequence)
            ++i;
        count = seqs.length - i;
        if (i == seqs.length)
        {
            complete = nextSend <= sequence + 1;
            return null;
        }
        complete = seqs[i] == sequence + 1;
        const start = i == first ? head : ends[i - 1];
        return log[start .. $];
    }

    private void dropFirst() pure nothrow @nogc @safe
    {
        head = ends[first];
        ++first;
    }

    private void forgetAll() pure nothrow @safe
    {
        log.length = 0;
        head = 0;
        seqs.length = 0;
        ends.length = 0;
        first = 0;
        () @trusted { log.assumeSafeAppend(); seqs.assumeSafeAppend(); ends.assumeSafeAppend(); }();
    }
}

/// How many bytes may wait unread before the peer has said who it is.
private enum size_t handshakeLimit = 64 * 1024;

/// The load a node reports in its heartbeats.
struct LoadReport
{
    uint tickAverageUs;
    uint players;
    uint objects;
    /// How long the node's database has taken none of its writes (`Writer.databaseSilentFor`); 0: it takes them.
    uint databaseStalledMs;
}

/// What a link needs from the node it belongs to.
interface LinkOwner
{
    /**
     * The peer's hello (protocol, realm and cluster already checked): `RejectReason.none` and the
     * sequences to use with that peer, or why it is refused.
     */
    RejectReason admit(Link link, const ref Hello hello, out PeerSequences sequences);

    /// The handshake is done.
    void opened(Link link);

    /// A message other than the handshake and heartbeats.
    void received(Link link, MessageType type, ulong term, const(ubyte)[] payload);

    /// Elected term for newly written frames, or zero for the original cluster mode.
    ulong messageTerm();

    /// The link is closed, whatever the reason; called once.
    void closed(Link link);
}

/// See the module documentation.
final class Link : NetSession, BulkInput, QueuedInput
{
    enum State
    {
        handshaking,
        open,
        closed,
    }

    private
    {
        LinkOwner owner;
        MonoTime delegate() clock;
        const Hello own;
        immutable bool dialed_;
        string address_;
        Duration heartbeat, failureTimeout;
        string key;              // the cluster's; empty: nobody proves anything

        ubyte[32] nonce, peerNonce; // the two sides' random numbers, with a key
        ubyte[32] peerMac;       // the dialed side's proof, which its hello must bear out
        const(ubyte)[] pendingHello; // the dialer's hello, until it has proved the key

        State state_;
        Hello peer_;
        PeerSequences sequences;

        ubyte[] inbox;          // received bytes not yet a whole frame
        ubyte[] held;           // whole frames received on the open link, not yet dealt with (`workOffInput`)
        size_t heldFrom;        // where the first of them starts
        ByteWriter outbox;
        bool closing;
        string closeReason_;

        MonoTime lastReceived, lastHeartbeat;
        bool resyncing;          // reopened: new messages wait for the peer's first acknowledgement
        MonoTime confirmedAt_;   // the latest heartbeat of ours the peer echoed, on our clock
        LoadReport peerLoad_;    // what the peer's last heartbeat said of its load
        bool heardLoad_;         // a heartbeat has come: `peerLoad_` is the peer's
        ulong peerSentAt;        // the last heartbeat's `sentAt`, to echo
        MonoTime peerSentSeenAt; // when it arrived
        Duration roundTrip_ = Duration.max;
    }

    /**
     * A link that dialed `address` (it sends `own` at once), or that was accepted from it (it waits
     * for the peer's hello). With a `key`, both prove that they know it before either counts as the other's peer.
     */
    this(LinkOwner owner, MonoTime delegate() clock, const Hello own, bool dialed, string address,
        Duration heartbeat, Duration failureTimeout, string key = null)
    {
        this.owner = owner;
        this.clock = clock;
        this.own = own;
        this.dialed_ = dialed;
        this.address_ = address;
        this.heartbeat = heartbeat;
        this.failureTimeout = failureTimeout;
        this.key = key;
        lastReceived = lastHeartbeat = clock();
        if (dialed)
            write(own, 0);
    }

    /// Where the link goes or comes from.
    @property string address() const
    {
        return address_;
    }

    /// Whether this side dialed.
    @property bool dialed() const pure nothrow @nogc @safe
    {
        return dialed_;
    }

    ///
    @property State state() const pure nothrow @nogc @safe
    {
        return state_;
    }

    /// The peer's hello, once open.
    /// The peer has become the coordinator (the standby took over).
    void markCoordinator(bool present = true) pure nothrow @nogc @safe
    {
        peer_.coordinator = present;
    }

    @property ref const(Hello) peer() const pure nothrow @nogc @safe
    {
        return peer_;
    }

    /// The last measured round trip; `Duration.max` before the first.
    @property Duration roundTrip() const pure nothrow @nogc @safe
    {
        return roundTrip_;
    }

    /**
     * When this side sent the latest heartbeat the peer has echoed: the peer was alive and linked
     * to this node after then (what a region lease runs from). `MonoTime.init` before the first.
     */
    @property MonoTime confirmedAt() const pure nothrow @nogc @safe
    {
        return confirmedAt_;
    }

    /// The peer's load, as its last heartbeat reported it.
    @property LoadReport peerLoad() const pure nothrow @nogc @safe
    {
        return peerLoad_;
    }

    /// Whether a heartbeat has come on this link, so that `peerLoad` is what the peer said.
    @property bool heardLoad() const pure nothrow @nogc @safe
    {
        return heardLoad_;
    }

    /// When the last message arrived.
    @property MonoTime lastHeard() const pure nothrow @nogc @safe
    {
        return lastReceived;
    }

    /// Why the link closed (or is closing); empty if it is not.
    @property string closeReason() const pure nothrow @nogc @safe
    {
        return closeReason_;
    }

    /// Frames from this peer dropped as already received.
    @property ulong duplicates() const pure nothrow @nogc @safe
    {
        return sequences is null ? 0 : sequences.duplicates;
    }

    /// Sends a message on the open link (kept until the peer acknowledges it).
    void send(M)(auto ref const M message)
    in (state_ == State.open, "messages wait for the handshake")
    {
        if (closing)
            return;
        const sequence = sequences.nextSend++;
        const start = outbox.length;
        putMessage(outbox, sequence, message, owner.messageTerm());
        sequences.retain(sequence, outbox.data[start .. $]);
        if (resyncing) // not yet: it goes out, in order, once the peer says what it has
            outbox.truncate(start);
    }

    /// Elections and lease challenges measure fresh replies, without replay across a new link.
    void sendQuorum(M)(auto ref const M message)
    {
        static assert(M.type == MessageType.quorumVote || M.type == MessageType.quorumWorkerLease);
        if (!closing && state_ == State.open)
            write(message, 0);
    }

    /// Closes the link once what was written has gone out.
    void close(string reason)
    {
        if (closing)
            return;
        closing = true;
        closeReason_ = reason;
    }

    /// Heartbeats and the failure timeout; called every tick.
    void tick(MonoTime now, LoadReport load)
    {
        if (closing || state_ == State.closed)
            return;
        if (now - lastReceived > failureTimeout)
        {
            close(state_ == State.handshaking ? "handshake timed out" : "heartbeats stopped");
            return;
        }
        if (state_ == State.open && now - lastHeartbeat >= heartbeat)
        {
            lastHeartbeat = now;
            sendHeartbeat(now, load);
        }
    }

    // NetSession

    void receive(scope const(ubyte)[] data)
    {
        if (closing || state_ == State.closed)
            return;
        inbox ~= data;
        const(ubyte)[] input = inbox;
        FrameHeader header;
        const(ubyte)[] payload;
        const deadline = clock() + inputBudget;
        try
        {
            while (!closing)
            {
                const frame = input;
                if (!takeFrame(input, header, payload))
                    break;
                // The handshake in order; once open, what came before waits, and so does all after the budget.
                if (state_ != State.open || urgent(header) || (!inputQueued && clock() < deadline))
                    handle(header, payload);
                else
                    held ~= frame[0 .. frame.length - input.length];
            }
        }
        catch (Exception e)
            close("protocol error: " ~ e.msg);
        if (state_ == State.handshaking && input.length > handshakeLimit) // nobody has said who this is yet
            close("handshake too large");
        // Keep the incomplete frame at the front of the same memory.
        const rest = input.length;
        if (rest && input.ptr !is inbox.ptr)
            foreach (i; 0 .. rest)
                inbox[i] = input[i];
        inbox.length = rest;
        () @trusted { inbox.assumeSafeAppend(); }();
    }

    // QueuedInput

    /// Whether messages received wait to be dealt with.
    @property bool inputQueued() const pure nothrow @nogc @safe
    {
        return heldFrom < held.length;
    }

    /// Whether so many wait that the server should read no more for now.
    @property bool inputFull() const pure nothrow @nogc @safe
    {
        return held.length - heldFrom >= heldLimit;
    }

    /// Deals with the messages waiting, in order, for `inputBudget` (at least one).
    void workOffInput()
    {
        const deadline = clock() + inputBudget;
        const(ubyte)[] input = held[heldFrom .. $];
        FrameHeader header;
        const(ubyte)[] payload;
        try
        {
            do
            {
                if (closing || !takeFrame(input, header, payload))
                    break;
                handle(header, payload);
            }
            while (input.length && clock() < deadline);
        }
        catch (Exception e)
            close("protocol error: " ~ e.msg);
        heldFrom = held.length - input.length;
        if (closing || heldFrom == held.length)
        {
            held.length = 0;
            heldFrom = 0;
        }
        else if (heldFrom >= held.length / 2) // keep the rest at the front of the same memory
        {
            foreach (i; heldFrom .. held.length)
                held[i - heldFrom] = held[i];
            held.length -= heldFrom;
            heldFrom = 0;
        }
        else
            return;
        () @trusted { held.assumeSafeAppend(); }();
    }

    ubyte[] takeOutput()
    {
        // Handed over (the server may keep the array); the next message starts a new buffer.
        return outbox.release();
    }

    @property bool wantsClose() const
    {
        return closing || state_ == State.closed;
    }

    void disconnected()
    {
        if (state_ == State.closed)
            return;
        state_ = State.closed;
        held = null; // not acknowledged: the peer sends them again on the next link
        heldFrom = 0;
        if (closeReason_.length == 0)
            closeReason_ = "connection lost";
        owner.closed(this);
    }

private:
    void write(M)(auto ref const M message, ulong sequence)
    {
        putMessage(outbox, sequence, message);
    }

    /**
     * Whether a frame on the open link is dealt with as it arrives, ahead of those waiting: a heartbeat or a quorum
     * lease message (no sequence number, never resent), which only measure time and acknowledge.
     */
    static bool urgent(const ref FrameHeader header) pure nothrow @nogc @safe
    {
        return header.sequence == 0
            && (header.type == MessageType.heartbeat || header.type == MessageType.quorumWorkerLease);
    }

    /// A heartbeat: no sequence number, never resent; it acknowledges what has been received.
    void sendHeartbeat(MonoTime now, LoadReport load)
    {
        const held = peerSentAt ? (now - peerSentSeenAt).total!"usecs" : 0;
        write(Heartbeat(micros(now), peerSentAt, cast(uint) held, load.tickAverageUs, load.players, load.objects,
            load.databaseStalledMs, sequences.lastReceived), 0);
    }

    /// The peer's acknowledgement: what it has is let go; reopened, the rest goes out again first.
    void acknowledge(ulong received)
    {
        import dmangos.log : error, info;

        if (resyncing)
        {
            resyncing = false;
            bool complete;
            size_t count;
            const again = sequences.after(received, count, complete);
            if (!complete)
                error!"cluster: link to %s: messages after %s were given up (over %s MiB unacknowledged); some are lost"(
                    address_, received, retainLimit / (1024 * 1024));
            if (again.length)
            {
                outbox.putBytes(again);
                sequences.resent += count;
                info!"cluster: link to %s reopened: %s message(s) the peer had not received sent (again)"(address_,
                    count);
            }
        }
        sequences.acknowledged(received);
    }

    void handle(const ref FrameHeader header, const(ubyte)[] payload)
    {
        lastReceived = clock();
        if (state_ == State.handshaking)
            return handshake(header, payload);

        if (header.sequence == 0)
        {
            if (header.type == MessageType.reject) // the dialing side refused this side's hello
            {
                import std.conv : to;

                return close("refused: " ~ decode!Reject(payload).reason.to!string);
            }
            if (header.type == MessageType.heartbeat)
                return heartbeatReceived(decode!Heartbeat(payload));
            if (header.type == MessageType.quorumVote || header.type == MessageType.quorumWorkerLease)
                return owner.received(this, header.type, 0, payload);
        }
        if (header.sequence <= sequences.lastReceived)
        {
            ++sequences.duplicates;
            return;
        }
        if (header.sequence != sequences.lastReceived + 1)
        {
            import dmangos.log : error;

            ++sequences.gaps;
            error!"cluster: link to %s: messages %s to %s never arrived"(address_, sequences.lastReceived + 1,
                header.sequence - 1);
        }
        sequences.lastReceived = header.sequence;
        switch (header.type)
        {
        case MessageType.heartbeat: // an older peer's sequenced heartbeat
            heartbeatReceived(decode!Heartbeat(payload));
            break;
        case MessageType.hello, MessageType.reject:
            close("handshake message on an open link");
            break;
        default:
            ulong term;
            auto body_ = payload;
            if (header.flags & termFrame)
            {
                import dmangos.bytes : ByteReader;

                auto reader = ByteReader(payload);
                term = reader.read!ulong;
                body_ = reader.readBytes(reader.remaining);
            }
            owner.received(this, header.type, term, body_);
        }
    }

    void heartbeatReceived(const Heartbeat beat)
    {
        {
            const now = clock();
            peerSentAt = beat.sentAt;
            peerSentSeenAt = now;
            peerLoad_ = LoadReport(beat.tickAverageUs, beat.players, beat.objects, beat.databaseStalledMs);
            heardLoad_ = true;
            if (beat.echo)
            {
                const sent = MonoTime.init + usecs(cast(long) beat.echo);
                if (sent > confirmedAt_)
                    confirmedAt_ = sent;
                const rtt = cast(long)(micros(now) - beat.echo) - beat.echoHeld;
                roundTrip_ = usecs(rtt > 0 ? rtt : 0);
            }
            acknowledge(beat.received);
        }
    }

    void handshake(const ref FrameHeader header, const(ubyte)[] payload)
    {
        import std.conv : to;

        if (header.type == MessageType.reject)
            return close("refused: " ~ decode!Reject(payload).reason.to!string);
        if (header.type == MessageType.linkChallenge && dialed_)
            return answerChallenge(decode!LinkChallenge(payload));
        if (header.type == MessageType.linkProof && key.length)
            return proofReceived(decode!LinkProof(payload));
        if (header.type != MessageType.hello)
            return close("expected a hello");
        // The version comes first in every Hello layout, including older builds.
        auto versionReader = ByteReader(payload);
        if (versionReader.read!ushort != protocolVersion)
            return refuseHello(RejectReason.wrongProtocol, address_);
        if (key.length && !dialed_)
            return challenge(payload);
        if (key.length && !proven(LinkSide.dialed, peerMac, payload))
            return refuseHello(RejectReason.wrongKey, address_);
        meetPeer(payload);
    }

    /// The dialed side, with a key: the hello waits until the dialer has proved it.
    void challenge(const(ubyte)[] hello)
    {
        import dmangos.crypto.random : secureRandom;

        if (pendingHello.length)
            return close("a second hello");
        pendingHello = hello.dup;
        nonce = secureRandom!32;
        write(LinkChallenge(nonce), 0);
    }

    /// The dialer's answer.
    void answerChallenge(const LinkChallenge asked)
    {
        import dmangos.crypto.random : secureRandom;

        if (!key.length)
            return close("refused: the other node asks for a cluster.key and this one has none");
        if (peerNonce != ubyte[32].init)
            return close("a second challenge");
        peerNonce = asked.nonce;
        nonce = secureRandom!32;
        write(LinkProof(nonce, linkProof(key, LinkSide.dialer, nonce, peerNonce, ownHello)), 0);
    }

    /// The peer's proof: the dialer's lets its hello through, the dialed side's comes just before its own hello.
    void proofReceived(const LinkProof proof)
    {
        if (dialed_)
        {
            peerMac = proof.mac;
            return;
        }
        if (!pendingHello.length)
            return close("a proof before the hello");
        peerNonce = proof.nonce;
        if (!proven(LinkSide.dialer, proof.mac, pendingHello))
            return refuseHello(RejectReason.wrongKey, address_);
        meetPeer(pendingHello);
    }

    /// Whether `mac` is what the peer, the link's `side`, makes of `hello` with this cluster's key.
    bool proven(LinkSide side, ref const ubyte[32] mac, const(ubyte)[] hello)
    {
        import dmangos.crypto.hash : constantTimeEqual;

        if (peerNonce == ubyte[32].init) // it never asked, or sent no number of its own
            return false;
        const expected = dialed_ ? linkProof(key, side, nonce, peerNonce, hello)
            : linkProof(key, side, peerNonce, nonce, hello);
        return constantTimeEqual(expected[], mac[]);
    }

    /// This side's hello as it goes over the wire.
    const(ubyte)[] ownHello()
    {
        ByteWriter written;
        putMessage(written, 0, own);
        return written.data[frameHeaderSize .. $].dup;
    }

    /// The peer has said who it is (and, with a key, proved that it belongs here).
    void meetPeer(const(ubyte)[] payload)
    {
        const hello = decode!Hello(payload);

        RejectReason reason;
        if (hello.realmId != own.realmId)
            reason = RejectReason.wrongRealm;
        else if (hello.cluster != own.cluster || hello.quorum != own.quorum)
            reason = RejectReason.wrongCluster;
        else if (dialed_ && (own.expected ? hello.nodeId != own.expected : !hello.coordinator))
            reason = RejectReason.unexpectedNode;
        else
            reason = owner.admit(this, hello, sequences);
        if (reason != RejectReason.none)
            return refuseHello(reason, hello.address);
        peer_ = hello;
        sequences.meet(hello.incarnation);
        if (!dialed_)
        {
            if (key.length)
                write(LinkProof(ubyte[32].init, linkProof(key, LinkSide.dialed, peerNonce, nonce, ownHello)), 0);
            write(own, 0);
        }
        state_ = State.open;
        // What the peer has of ours is not known yet: new messages wait for its acknowledgement, which
        // a heartbeat right away asks for (it answers with its own).
        resyncing = sequences.retainedCount > 0;
        sendHeartbeat(clock(), LoadReport.init);
        owner.opened(this);
    }

    void refuseHello(RejectReason reason, string address)
    {
        import std.conv : to;

        write(Reject(reason), 0); // a dialed peer has already taken the link as open: it learns why it closes
        close("refused " ~ address ~ ": " ~ reason.to!string);
    }

    static ulong micros(MonoTime t) pure nothrow @nogc @safe
    {
        return cast(ulong)(t - MonoTime.init).total!"usecs";
    }
}

// Messages lost with a connection arrive after the reconnect, once each and in order, before newer ones.
unittest
{
    import core.time : seconds;

    static final class Owner : LinkOwner
    {
        PeerSequences sequences;
        ulong[] got; // the `sequence` field of each ServiceCall received
        RejectReason refusal;

        this() { sequences = new PeerSequences; }
        RejectReason admit(Link, const ref Hello, out PeerSequences s) { s = sequences; return refusal; }
        void opened(Link) {}
        ulong messageTerm() { return 0; }

        void received(Link, MessageType type, ulong, const(ubyte)[] payload)
        {
            if (type == MessageType.serviceCall)
                got ~= decode!ServiceCall(payload).sequence;
        }
        void closed(Link) {}
    }

    auto now = MonoTime.currTime;
    auto clock = () => now;
    auto a = new Owner, b = new Owner;
    const helloA = Hello(protocolVersion, "test", 1, 11, "a:1", "", true, 0);
    const helloB = Hello(protocolVersion, "test", 2, 22, "b:2", "", false, 0);
    Link[2] connect(uint realmId = 1)
    {
        auto theirHello = cast(Hello) helloB;
        theirHello.realmId = realmId;
        auto dialer = new Link(b, clock, theirHello, true, "a:1", 1.seconds, 10.seconds); // B dials the coordinator A
        auto accepted = new Link(a, clock, helloA, false, "b:2", 1.seconds, 10.seconds);
        return [accepted, dialer];
    }
    void pump(Link from, Link to)
    {
        to.receive(from.takeOutput());
    }
    void exchange(Link x, Link y)
    {
        foreach (_; 0 .. 3)
        {
            pump(y, x);
            pump(x, y);
        }
    }
    ServiceCall call(ulong n) { return ServiceCall(1, 1, 1, n, null); }

    auto foreign = connect(2);
    exchange(foreign[0], foreign[1]);
    assert(foreign[0].wantsClose && foreign[1].wantsClose);
    assert(foreign[1].closeReason == "refused: wrongRealm", "equal cluster names do not join separate realms");

    // The dialing side refuses the hello: the side it dialed, already open, learns why the link closes.
    b.refusal = RejectReason.retiredIncarnation;
    auto refused = connect();
    exchange(refused[0], refused[1]);
    assert(refused[0].wantsClose && refused[1].wantsClose);
    assert(refused[0].closeReason == "refused: retiredIncarnation" && refused[1].closeReason == "refused a:1: retiredIncarnation");
    b.refusal = RejectReason.none;

    struct OlderHello
    {
        enum type = MessageType.hello;
        ushort protocol = protocolVersion - 1;
    }
    ByteWriter legacy;
    putMessage(legacy, 0, OlderHello.init);
    auto reader = new Link(a, clock, helloA, false, "b:2", 1.seconds, 10.seconds);
    reader.receive(legacy.data);
    assert(reader.closeReason == "refused b:2: wrongProtocol", "version checked before decoding the fields");

    auto first = connect();
    exchange(first[0], first[1]);
    assert(first[0].state == Link.State.open && first[1].state == Link.State.open);
    foreach (n; 1 .. 4)
        first[0].send(call(n));
    pump(first[0], first[1]);
    assert(b.got == [1, 2, 3]);
    // 4 and 5 are written, then the connection breaks before they go out.
    first[0].send(call(4));
    first[0].send(call(5));
    first[0].takeOutput(); // lost
    first[0].disconnected();
    first[1].disconnected();

    // Reconnected: 6 is sent before the peer has said what it has; it waits behind 4 and 5.
    auto second = connect();
    pump(second[1], second[0]); // B's hello
    second[0].send(call(6));
    exchange(second[0], second[1]);
    assert(b.got == [1, 2, 3, 4, 5, 6], "the lost ones again, in order, then the new");
    assert(a.sequences.resent == 3 && b.sequences.gaps == 0 && b.sequences.duplicates == 0,
        "4 and 5 again, and 6 that waited behind them");
    // B's heartbeats acknowledge everything: A keeps nothing.
    now += 2.seconds;
    second[1].tick(now, LoadReport.init);
    pump(second[1], second[0]);
    assert(a.sequences.retainedCount == 0);
}

// A large batch is dealt with a share at a time, in order; heartbeats behind it are not kept waiting, and
// what is acknowledged is what has been dealt with, so a link lost meanwhile brings the rest again.
unittest
{
    import core.time : seconds;

    static final class Owner : LinkOwner
    {
        PeerSequences sequences;
        ulong[] got;
        void delegate() slow; // each message takes this long to deal with

        this() { sequences = new PeerSequences; }
        RejectReason admit(Link, const ref Hello, out PeerSequences s) { s = sequences; return RejectReason.none; }
        void opened(Link) {}
        ulong messageTerm() { return 0; }
        void received(Link, MessageType type, ulong, const(ubyte)[] payload)
        {
            if (type != MessageType.serviceCall)
                return;
            got ~= decode!ServiceCall(payload).sequence;
            if (slow !is null)
                slow();
        }
        void closed(Link) {}
    }

    auto now = MonoTime.currTime;
    auto clock = () => now;
    auto a = new Owner, b = new Owner;
    auto sender = new Link(a, clock, Hello(protocolVersion, "test", 1, 11, "a:1", "", true, 0), false, "b:2",
        1.seconds, 3.seconds);
    auto busy = new Link(b, clock, Hello(protocolVersion, "test", 2, 22, "b:2", "", false, 0), true, "a:1",
        1.seconds, 3.seconds);
    foreach (_; 0 .. 3)
    {
        sender.receive(busy.takeOutput());
        busy.receive(sender.takeOutput());
    }
    assert(sender.state == Link.State.open && busy.state == Link.State.open);
    b.slow = () { now += 30.msecs; };

    // A hundred messages that take 30 ms each, then a heartbeat, all in one read.
    foreach (n; 1 .. 101)
        sender.send(ServiceCall(1, 1, 1, n, null));
    now += 2.seconds;
    sender.tick(now, LoadReport.init);
    assert(busy.confirmedAt == MonoTime.init);
    busy.receive(sender.takeOutput());
    assert(b.got.length == 2, "a share: 50 ms, the message under way finished");
    assert(busy.inputQueued && !busy.inputFull);
    assert(busy.confirmedAt != MonoTime.init, "the heartbeat behind them, echoing this side's, was dealt with at once");
    busy.workOffInput();
    assert(b.got.length == 4);

    // Its own heartbeat acknowledges what it has dealt with, not what it keeps; the link breaks.
    busy.tick(now + 1.seconds, LoadReport.init);
    sender.receive(busy.takeOutput());
    assert(a.sequences.retainedCount == 96);
    busy.disconnected();
    sender.disconnected();
    assert(!busy.inputQueued);

    // Linked again, the rest come in order, after the four already dealt with.
    b.slow = null;
    auto again = new Link(a, clock, Hello(protocolVersion, "test", 1, 11, "a:1", "", true, 0), false, "b:2",
        1.seconds, 3.seconds);
    auto back = new Link(b, clock, Hello(protocolVersion, "test", 2, 22, "b:2", "", false, 0), true, "a:1",
        1.seconds, 3.seconds);
    foreach (_; 0 .. 4)
    {
        again.receive(back.takeOutput());
        back.receive(again.takeOutput());
    }
    import std.range : iota;
    import std.array : array;

    assert(b.got == iota(1UL, 101UL).array, "each once, in order");
}

// With a key, a link opens only between two nodes that both have it, and nobody is admitted before.
unittest
{
    import core.time : seconds;

    static final class Owner : LinkOwner
    {
        uint admitted, openedLinks;
        PeerSequences sequences;

        this() { sequences = new PeerSequences; }
        RejectReason admit(Link, const ref Hello, out PeerSequences s)
        {
            ++admitted;
            s = sequences;
            return RejectReason.none;
        }
        void opened(Link) { ++openedLinks; }
        ulong messageTerm() { return 0; }
        void received(Link, MessageType, ulong, const(ubyte)[]) {}
        void closed(Link) {}
    }

    auto now = MonoTime.currTime;
    auto clock = () => now;
    const coordinator = Hello(protocolVersion, "test", 1, 11, "a:1", "", true, 0);
    const member = Hello(protocolVersion, "test", 2, 22, "b:2", "", false, 0);
    enum right = "the key of this cluster";
    ubyte[][] dialerSaid;

    /// Dials with one key a node that has the other: the dialer, the dialed, and their links.
    auto meeting(string dialerKey, string dialedKey)
    {
        static struct Met { Owner dialerOwner, dialedOwner; Link dialer, dialed; }
        auto m = Met(new Owner, new Owner);
        m.dialer = new Link(m.dialerOwner, clock, member, true, "a:1", 1.seconds, 10.seconds, dialerKey);
        m.dialed = new Link(m.dialedOwner, clock, coordinator, false, "b:2", 1.seconds, 10.seconds, dialedKey);
        dialerSaid = null;
        foreach (_; 0 .. 4)
        {
            dialerSaid ~= m.dialer.takeOutput().dup;
            m.dialed.receive(dialerSaid[$ - 1]);
            m.dialer.receive(m.dialed.takeOutput());
        }
        return m;
    }

    auto same = meeting(right, right);
    assert(same.dialer.state == Link.State.open && same.dialed.state == Link.State.open);
    assert(same.dialerOwner.openedLinks == 1 && same.dialedOwner.openedLinks == 1);

    // What the dialer said, said again by somebody else: the new link has another random number.
    auto tricked = new Owner;
    auto replayed = new Link(tricked, clock, coordinator, false, "c:3", 1.seconds, 10.seconds, right);
    foreach (said; dialerSaid)
        replayed.receive(said);
    assert(replayed.wantsClose && replayed.closeReason == "refused c:3: wrongKey" && tricked.admitted == 0);

    auto wrong = meeting("the key of another one", right);
    assert(wrong.dialer.closeReason == "refused: wrongKey" && wrong.dialed.closeReason == "refused b:2: wrongKey");
    assert(wrong.dialedOwner.admitted == 0 && wrong.dialerOwner.admitted == 0);

    auto none = meeting(null, right);
    assert(none.dialer.wantsClose && none.dialedOwner.admitted == 0 && none.dialerOwner.admitted == 0);

    // A node without the key that answers at the coordinator's address is no coordinator.
    auto impostor = meeting(right, null);
    assert(impostor.dialer.closeReason == "refused a:1: wrongKey" && impostor.dialerOwner.admitted == 0);

    // Neither a message nor a flood gets in ahead of the proof.
    auto eager = new Link(tricked, clock, coordinator, false, "c:3", 1.seconds, 10.seconds, right);
    ByteWriter early;
    putMessage(early, 1, ServiceCall(1, 1, 1, 1, null));
    eager.receive(early.data);
    assert(eager.wantsClose && tricked.admitted == 0);
}
