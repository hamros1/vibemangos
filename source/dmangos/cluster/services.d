/**
 * Cluster services (docs/SERVICES.md): logical responsibilities with an identity, placed on nodes and
 * called by what they are, wherever they run.
 *
 * A service is a struct marked `@Service(kind)`. Its methods marked `@Call` are what it can be asked:
 * each takes one plain-data request (`dmangos.plaindata`) and returns a plain-data reply, or nothing.
 * It may also have `tick(Duration)` (its host's world tick), `start` and `stop`.
 *
 * ---
 * @Service(ServiceKind.example)
 * struct Counter
 * {
 *     uint total;
 *     @Call uint add(const ref Add request) { return total += request.amount; }
 * }
 * host.host(Counter);
 * host.call!(Counter.add)(Add(5), (uint total) { ... });
 * ---
 *
 * Everything about a service's calls is worked out at compile time (`static foreach` over its
 * `@Call` methods): each call's id, a fingerprint of its name and its request's and reply's layout
 * (`callId`), and the dispatcher that runs a call from bytes (`Hosted.dispatch`). A call to a service
 * on this node is a direct method call with the request struct: nothing is encoded. A call to one on
 * another node goes as bytes over the cluster's links; its reply comes back the same way.
 * Either way the caller's continuation gets the reply, so callers do not care where the service is.
 */
module dmangos.cluster.services;

import core.time : Duration;
import std.meta : AliasSeq;
import std.traits : getUDAs, hasUDA, Parameters, ReturnType, Unqual;

import core.time : MonoTime, seconds;
import std.array : join;

import dmangos.cluster.protocol : ServiceCall, ServiceNews, ServiceReply, ServiceStatus;
import dmangos.cluster.regions : CellRect, Region;
import dmangos.rules : rules;
import dmangos.plaindata : decode, encode, isPlainData, layout;

/// The kinds of service there are.
enum ServiceKind : ushort
{
    none = 0,
    channels = 1,           /// chat channels (`dmangos.world.social.channelservice`)
    battlegroundQueue = 2,  /// the battleground queues
    warEffort = 3,          /// the Ahn'Qiraj war effort (`dmangos.world.events.wareffort`)
    worldPvp = 4,           /// the Eastern Plaguelands' towers and Silithus's Silithyst (`dmangos.world.events.worldpvp`)
    lootTurns = 5,          /// the coordinator's group loot rotation
    scourge = 6,            /// the original Scourge Invasion on this realm
    weather = 7,            /// zone weather across the realm
    groupQueue = 8,         /// saved coordinator invitations and meeting stone queues
    sunsReach = 9,          /// the Sun's Reach reclamation (`dmangos.world.events.sunsreach`)
    elemental = 10,        /// the Classic elemental invasions
    example = 0xFFFF,       /// for tests
}

// ---------------------------------------------------------------------------------------------------
// Placement: a service is a region (docs/SERVICES.md)
// ---------------------------------------------------------------------------------------------------

/**
 * Services are placed as regions of maps of their own, one cell each: the coordinator deals them out,
 * grants them under leases with epochs, moves them off a lost node after its lease, and the standby
 * adopts them, as it does every region. A node that gains a service's region hosts the service; the
 * region table says every node where each runs. No second cluster manager.
 */
enum uint serviceMapBase = 0xFFFF_0000;

/// The services a cluster places (not `example`, which is for tests).
immutable ServiceKind[] clusterServiceKinds = [ServiceKind.channels, ServiceKind.battlegroundQueue,
    ServiceKind.warEffort, ServiceKind.worldPvp, ServiceKind.scourge, ServiceKind.weather, ServiceKind.sunsReach]
    ~ (rules.elementalInvasionStages ? [ServiceKind.elemental] : []);

/// The map a service's region is on.
uint serviceMap(ServiceKind kind) pure nothrow @nogc @safe
{
    return serviceMapBase | kind;
}

/// Whether `map` is a service's, not the world's.
bool isServiceMap(uint map) pure nothrow @nogc @safe
{
    return (map & 0xFFFF_0000) == serviceMapBase;
}

/// The service a service map is for.
ServiceKind serviceOfMap(uint map) pure nothrow @nogc @safe
{
    return cast(ServiceKind)(map & 0xFFFF);
}

/// A region for each of `kinds`, with ids from `firstId` on: for the coordinator's partition.
Region[] serviceRegions(const(ServiceKind)[] kinds, uint firstId) pure @safe
{
    Region[] regions;
    foreach (i, kind; kinds)
    {
        Region r;
        r.id = firstId + cast(uint) i;
        r.map = serviceMap(kind);
        r.rect = CellRect(0, 0, 1, 1);
        regions ~= r;
    }
    return regions;
}

/// Marks a struct as a service of `kind`.
struct Service
{
    ServiceKind kind;
}

/// Marks a service's method as a call it answers.
struct Call
{
}

/// The kind of service `S` is.
template kindOf(S)
{
    static assert(hasUDA!(S, Service), S.stringof ~ " is not marked @Service");
    enum kindOf = getUDAs!(S, Service)[0].kind;
}

/// The names of `S`'s `@Call` methods.
template callNames(S)
{
    alias callNames = AliasSeq!();
    static foreach (name; __traits(allMembers, S))
        static if (__traits(compiles, __traits(getMember, S, name)))
            static foreach (overload; __traits(getOverloads, S, name))
                static if (hasUDA!(overload, Call))
                    callNames = AliasSeq!(callNames, name);
}

/// Checks a call's shape: one plain-data request, a plain-data reply or none.
private template checkCall(alias method)
{
    alias P = Parameters!method;
    static assert(P.length == 1, __traits(identifier, method) ~ ": a call takes one request");
    static assert(isPlainData!(P[0]), __traits(identifier, method) ~ ": its request must be plain data");
    static assert(is(ReturnType!method == void) || isPlainData!(ReturnType!method),
        __traits(identifier, method) ~ ": its reply must be plain data or nothing");
    enum checkCall = true;
}

/**
 * A call's id: the FNV-1a hash of its service kind, its name and the layouts of its request and reply.
 * Two builds that disagree on any of them disagree on the id, and a call between them is refused
 * rather than misread.
 */
template callId(alias method)
{
    static assert(checkCall!method);
    enum callId = () {
        alias S = __traits(parent, method);
        string text = kindOf!S.stringof ~ "." ~ __traits(identifier, method) ~ "(" ~ layout!(Parameters!method[0]) ~ ")";
        static if (!is(ReturnType!method == void))
            text ~= layout!(ReturnType!method);
        ulong hash = 0xcbf29ce484222325;
        foreach (c; text)
        {
            hash ^= c;
            hash *= 0x100000001b3;
        }
        return hash;
    }();
}

/**
 * The id of news of type `News` from the service `S` (`ServiceHost.announce`): the FNV-1a hash of its
 * kind and `News`'s layout, so builds that disagree on either do not misread each other's news.
 */
template newsId(S, News)
{
    static assert(isPlainData!News, News.stringof ~ ": news must be plain data");
    enum newsId = () {
        string text = kindOf!S.stringof ~ ".news(" ~ layout!News ~ ")";
        ulong hash = 0xcbf29ce484222325;
        foreach (c; text)
        {
            hash ^= c;
            hash *= 0x100000001b3;
        }
        return hash;
    }();
}

/// A service as its host runs it.
interface HostedService
{
    /// Its kind.
    @property ServiceKind kind() const;

    /// Its host's world tick.
    void tick(Duration elapsed);

    /// It is released (moved, or the node stops).
    void stop();

    /**
     * Runs the call `id` from its request's bytes, and writes its reply's (none for a call without
     * one). False if the service has no such call (another build's).
     */
    bool dispatch(ulong id, const(ubyte)[] request, ref ubyte[] reply);

    /// Its state as bytes, to go along when it moves (`S.saveState`); none if it rebuilds its own.
    ubyte[] save();
}

/// The host's box around a service of type `S`.
final class Hosted(S) : HostedService
{
    /// The service.
    S service;

    ///
    this(S service)
    {
        this.service = service;
        static if (__traits(hasMember, S, "start"))
            this.service.start();
    }

    @property ServiceKind kind() const
    {
        return kindOf!S;
    }

    void tick(Duration elapsed)
    {
        static if (__traits(hasMember, S, "tick"))
            service.tick(elapsed);
    }

    void stop()
    {
        static if (__traits(hasMember, S, "stop"))
            service.stop();
    }

    ubyte[] save()
    {
        static if (__traits(hasMember, S, "saveState"))
            return service.saveState();
        else
            return null;
    }

    bool dispatch(ulong id, const(ubyte)[] request, ref ubyte[] reply)
    {
        static foreach (name; callNames!S)
        {{
            alias method = __traits(getMember, S, name);
            if (id == callId!method)
            {
                Unqual!(Parameters!method[0]) req;
                decode(request, req);
                static if (is(ReturnType!method == void))
                    __traits(getMember, service, name)(req);
                else
                {
                    auto result = __traits(getMember, service, name)(req);
                    encode(reply, result);
                }
                return true;
            }
        }}
        return false;
    }
}

/**
 * The services of a node: those it hosts, and where the others are (`docs/SERVICES.md`). A
 * standalone server hosts every service; in a cluster the coordinator's service table places them.
 */
final class ServiceHost
{
    private HostedService[ServiceKind] hosted;
    private HostedService delegate(const(ubyte)[] state)[ServiceKind] starters;

    /**
     * How to start a service of type `S` on this node: `make` builds it, from the state its last
     * host saved (`saveState`) if it moved here, or from none.
     */
    void provide(S)(S delegate(const(ubyte)[] state) make)
    {
        starters[kindOf!S] = (const(ubyte)[] state) => cast(HostedService) new Hosted!S(make(state));
    }

    /// The kinds this node knows how to start.
    @property ServiceKind[] provided() const
    {
        return starters.keys;
    }

    /// Starts the service of `kind` here (granted to this node, under the grant `epoch` of its region), from
    /// `state`; false if it cannot.
    bool start(ServiceKind kind, const(ubyte)[] state = null, ulong epoch = 0)
    {
        auto starter = kind in starters;
        if (starter is null)
            return false;
        ServiceHandoff handoff;
        if (!state.length && recover !is null)
            state = recover(kind); // a cold start: what it last saved, its answers with it, if it saves any
        if (state.length)
            decode(state, handoff);
        if (auto old = kind in hosted)
            old.stop();
        newsFrom[kind] = NewsMark(epoch, 0);
        auto started = (*starter)(handoff.state); // (made first: one that saves as it starts is not yet hosted)
        hosted[kind] = started;
        foreach (ref answer; handoff.answers)
            if (answer.key.kind == kind)
                rememberAnswer(answer.key, answer.reply);
        return true;
    }

    /// Stops the service of `kind` here (it moves on, or the node stops): its state, to go along.
    ubyte[] stop(ServiceKind kind)
    {
        auto h = kind in hosted;
        if (h is null)
            return null;
        auto bytes = snapshot(kind);
        h.stop();
        hosted.remove(kind);
        return bytes;
    }

    /// The service of `kind` here as `start` takes it up: its state and the answers it gave; null if not here.
    ubyte[] snapshot(ServiceKind kind)
    {
        auto h = kind in hosted;
        if (h is null || *h is null)
            return null;
        ServiceHandoff handoff;
        handoff.state = h.save();
        foreach (ref key; answeredOrder)
            if (key.kind == kind)
                handoff.answers ~= SavedAnswer(key, answered[key]);
        ubyte[] bytes;
        encode(bytes, handoff);
        return bytes;
    }

    /**
     * Saves the service of `kind` here with its answers (`snapshot`), where `checkpoint` keeps it: done by the
     * service as its state changes, and here as it answers a call from another node, before the answer goes. A
     * host that starts cold (`recover`) then answers a call sent again from memory, not by running it twice (audit
     * 2026-12-01, cluster finding 3).
     */
    void checkpointNow(ServiceKind kind)
    {
        if (checkpoint !is null)
            if (const bytes = snapshot(kind))
                checkpoint(kind, bytes);
    }

    /// Where `checkpointNow` saves a service (a service it does not save is left alone); null: nowhere.
    void delegate(ServiceKind kind, const(ubyte)[] saved) checkpoint;
    /// What `checkpointNow` saved of a service, for a cold `start`; null (or empty) if none.
    const(ubyte)[] delegate(ServiceKind kind) recover;

    /// Hosts `service` here, from now on; calls to its kind run here.
    void host(S)(S service)
    {
        enum kind = kindOf!S;
        if (auto old = kind in hosted)
            old.stop();
        hosted[kind] = new Hosted!S(service);
    }

    /// Stops hosting the service of `kind` (it moved, or the node stops).
    void release(ServiceKind kind)
    {
        if (auto old = kind in hosted)
        {
            old.stop();
            hosted.remove(kind);
        }
    }

    /// Whether the service of `kind` runs on this node.
    bool hosts(ServiceKind kind) const
    {
        return (kind in hosted) !is null;
    }

    /// The service of type `S` if it runs on this node; null otherwise.
    S* local(S)()
    {
        if (auto h = kindOf!S in hosted)
            return &(cast(Hosted!S) *h).service;
        return null;
    }

    // -----------------------------------------------------------------------
    // Calls: here directly, elsewhere as bytes
    // -----------------------------------------------------------------------

    /// This node's id (0 standalone).
    ushort self;

    /// Where the service of a kind runs now (`regions.ownerAt(serviceMap(kind), 0)`); 0 if nowhere.
    ushort delegate(ServiceKind kind) placement;

    /// Sends a call or a reply to a node; false if there is no link to it now.
    bool delegate(ushort node, const ref ServiceCall call) sendCall;

    /// ditto
    bool delegate(ushort node, const ref ServiceReply reply) sendReply;

    /// Sends a service's news to every other node (each that is linked now).
    void delegate(const ref ServiceNews news) sendNews;

    /// Calls still unanswered after this are given up (and logged).
    enum giveUpAfter = 30.seconds;

    private struct Pending
    {
        ServiceKind kind;
        ulong call;
        ubyte[] request;
        ushort sentTo;          // 0: parked, waiting for the service to be somewhere
        MonoTime since;
        void delegate(const(ubyte)[] reply) then;
    }

    /// What this node's services and callers did (the metrics line).
    struct Counts
    {
        ulong local;      /// calls answered here directly
        ulong sent;       /// calls sent to another node (resends included)
        ulong served;     /// other nodes' calls run here
        ulong repeated;   /// resent calls answered from memory
        ulong givenUp;    /// calls unanswered for `giveUpAfter`
        ulong announced;  /// news this node's services gave
        ulong heard;      /// other nodes' news heard here
    }

    /// ditto
    Counts counts;

    private Pending[ulong] pending;   // by sequence
    private ulong nextSequence = 1;
    private struct AnswerKey
    {
        ServiceKind kind;
        ushort origin;
        ulong incarnation;
        ulong sequence;
    }

    private struct SavedAnswer
    {
        AnswerKey key;
        ubyte[] reply;
    }

    private struct ServiceHandoff
    {
        ubyte[] state;
        SavedAnswer[] answers;
    }

    /// An incarnation distinguishes a reconnect from a new caller numbering its calls from one.
    ulong delegate(ushort) peerIncarnation;
    private ubyte[][AnswerKey] answered;
    private AnswerKey[] answeredOrder; // the oldest first, to forget them
    enum size_t answersKept = 4096;

    /**
     * Calls `method` of its service with `request`; `then` gets the reply. Here, at once and directly;
     * elsewhere, as bytes to the node that hosts it, `then` called when its reply comes. A call while
     * the service is nowhere (moving, or its node lost) waits until it is somewhere.
     */
    void call(alias method, Request, Reply)(auto ref Request request, void delegate(Reply) then)
        if (!is(ReturnType!method == void))
    {
        static assert(checkCall!method && is(Reply == ReturnType!method));
        alias S = __traits(parent, method);
        if (auto service = local!S())
        {
            ++counts.local;
            auto reply = __traits(getMember, *service, __traits(identifier, method))(request);
            if (then !is null)
                then(reply);
            return;
        }
        ubyte[] bytes;
        encode(bytes, request);
        callRemote(kindOf!S, callId!method, bytes, (const(ubyte)[] r) {
            if (then is null)
                return;
            Reply reply;
            decode(r, reply);
            then(reply);
        });
    }

    /// ditto, for a call without a reply.
    void call(alias method, Request)(auto ref Request request)
        if (is(ReturnType!method == void))
    {
        static assert(checkCall!method);
        alias S = __traits(parent, method);
        if (auto service = local!S())
        {
            ++counts.local;
            __traits(getMember, *service, __traits(identifier, method))(request);
            return;
        }
        ubyte[] bytes;
        encode(bytes, request);
        callRemote(kindOf!S, callId!method, bytes, null);
    }

    private void callRemote(ServiceKind kind, ulong id, ubyte[] request,
        void delegate(const(ubyte)[] reply) then)
    {
        const sequence = nextSequence++;
        pending[sequence] = Pending(kind, id, request, 0, MonoTime.currTime, then);
        send(sequence);
    }

    // Sends a pending call where its service is; leaves it parked if it is nowhere or unreachable.
    private void send(ulong sequence)
    {
        auto p = sequence in pending;
        if (p is null)
            return;
        // Parked while it was nowhere, and it came here: run from its bytes now.
        if (hosts(p.kind))
        {
            ubyte[] reply;
            auto then = p.then;
            const key = AnswerKey(p.kind, self, peerIncarnation is null ? 0 : peerIncarnation(self), sequence);
            const status = answerCall(key, p.call, p.request, reply, remote: false);
            pending.remove(sequence);
            ++counts.local;
            if (status == ServiceStatus.ok && then !is null)
                then(reply);
            return;
        }
        const node = placement is null ? 0 : placement(p.kind);
        if (node == 0 || node == self || sendCall is null)
        {
            p.sentTo = 0;
            return;
        }
        auto call = ServiceCall(p.kind, p.call, self, sequence, p.request);
        p.sentTo = sendCall(node, call) ? node : 0;
        if (p.sentTo)
            ++counts.sent;
    }

    /// A call from another node: run here if the service is, answered from memory if it was before.
    void receiveCall(ushort from, const ref ServiceCall call)
    {
        auto reply = ServiceReply(call.kind, call.sequence, ServiceStatus.ok, null);
        const key = AnswerKey(cast(ServiceKind) call.kind, call.origin,
            peerIncarnation is null ? 0 : peerIncarnation(from), call.sequence);
        reply.status = answerCall(key, call.call, call.request, reply.reply, remote: true);
        if (sendReply !is null)
            sendReply(from, reply);
    }

    private ServiceStatus answerCall(AnswerKey key, ulong call, const(ubyte)[] request, ref ubyte[] reply, bool remote)
    {
        if (auto earlier = key in answered)
        {
            reply = *earlier;
            ++counts.repeated;
            return ServiceStatus.ok;
        }
        if (!hosts(key.kind))
            return ServiceStatus.notHere;
        if (!dispatch(key.kind, call, request, reply))
            return ServiceStatus.unknownCall;
        if (remote)
            ++counts.served;
        rememberAnswer(key, reply);
        if (remote)
            checkpointNow(key.kind); // the answer with the state it made, before it goes
        return ServiceStatus.ok;
    }

    private void rememberAnswer(AnswerKey key, ubyte[] reply)
    {
        if (key in answered)
            return;
        answered[key] = reply;
        answeredOrder ~= key;
        if (answeredOrder.length > answersKept)
        {
            answered.remove(answeredOrder[0]);
            answeredOrder = answeredOrder[1 .. $];
        }
    }

    /// The answer to one of this node's calls.
    void receiveReply(ushort from, const ref ServiceReply reply)
    {
        import dmangos.log : error;

        auto p = reply.sequence in pending;
        if (p is null)
            return; // answered before (a resend's second answer)
        final switch (reply.status) // an unknown value never gets here: the deserializer refuses it
        {
        case ServiceStatus.ok:
            auto then = p.then;
            pending.remove(reply.sequence);
            if (then !is null)
                then(reply.reply);
            break;
        case ServiceStatus.notHere:
            p.sentTo = 0; // moved: sent again once the table says where (`tick`)
            break;
        case ServiceStatus.unknownCall:
            error!"services: node %s does not know a call of %s (another build): given up"(from, p.kind);
            pending.remove(reply.sequence);
            break;
        }
    }

    /// A node was lost: what was sent to it and not answered waits for its service to be somewhere else.
    void peerLost(ushort node)
    {
        foreach (ref p; pending)
            if (p.sentTo == node)
                p.sentTo = 0;
    }

    // -----------------------------------------------------------------------
    // News: from a service to every node
    // -----------------------------------------------------------------------

    private struct Listener
    {
        void delegate(const(void)* news) direct;     // this node's own news, as it is
        void delegate(const(ubyte)[] bytes) decoded; // another node's, from its bytes
    }

    private Listener[][ulong] listeners; // by `newsId`

    private static struct NewsMark
    {
        ulong epoch, sequence;
    }

    private NewsMark[ServiceKind] newsFrom;  // the news this node's services gave: their grant, and how many
    private NewsMark[ServiceKind] newsHeard; // the newest news heard of each service from elsewhere

    /**
     * `hear` gets every `News` the service `S` announces, wherever it runs: what each node must follow
     * of a service's state (the war effort's phase, say). A node listens from its start, before it knows
     * where the service is.
     */
    void listen(S, News)(void delegate(const ref News news) hear)
    {
        listeners[newsId!(S, News)] ~= Listener(
            (const(void)* news) { hear(*cast(const(News)*) news); },
            (const(ubyte)[] bytes) {
                News news;
                decode(bytes, news);
                hear(news);
            });
    }

    /**
     * News from the service `S` for every node: this node's listeners hear it at once, as it is; every
     * other linked node gets it as bytes (`ServiceNews`). Links deliver in order, so a node hears one
     * host's news in the order it was given; a node not linked now misses it, so news is best repeated
     * (or asked for with a call) by a service whose state the nodes follow.
     */
    void announce(S, News)(auto ref const News news)
    {
        enum id = newsId!(S, News);
        ++counts.announced;
        foreach (ref l; listeners.get(id, null))
            l.direct(&news);
        if (sendNews is null)
            return;
        ubyte[] bytes;
        encode(bytes, news);
        auto mark = &newsFrom.require(kindOf!S, NewsMark.init);
        const message = ServiceNews(kindOf!S, id, bytes, mark.epoch, ++mark.sequence);
        sendNews(message);
    }

    /// Another node's service's news: this node's listeners hear it. News nobody here listens for is dropped.
    void receiveNews(ushort from, const ref ServiceNews news)
    {
        ++counts.heard;
        // Older than what was heard of the service: an earlier host's, late (audit 2026-12-01, cluster finding 10).
        // News of no known grant (a coordinator's own service, a test) is taken as it comes.
        if (news.epoch)
        {
            auto newest = &newsHeard.require(cast(ServiceKind) news.kind, NewsMark.init);
            if (news.epoch < newest.epoch || (news.epoch == newest.epoch && news.sequence <= newest.sequence))
                return;
            *newest = NewsMark(news.epoch, news.sequence);
        }
        foreach (ref l; listeners.get(news.news, null))
            l.decoded(news.body_);
    }

    /// The metrics line's part: the services here, and the calls so far.
    string describe() const
    {
        import std.algorithm.sorting : sort;
        import std.conv : to;
        import std.format : format;

        string[] here;
        foreach (kind, _; hosted)
            here ~= kind.to!string;
        here.sort();
        return format!("services: %s here; calls %s local, %s sent, %s served, %s repeated, %s given up, %s waiting; "
            ~ "news %s announced, %s heard")(here.length ? here.join(", ") : "none", counts.local, counts.sent,
            counts.served, counts.repeated, counts.givenUp, pending.length, counts.announced, counts.heard);
    }

    /// Calls in flight or waiting.
    @property size_t pendingCalls() const
    {
        return pending.length;
    }

    // Parked calls go out once their service is somewhere; calls unanswered for too long are given up.
    private void sendParked()
    {
        import dmangos.log : warning;

        if (pending.length == 0)
            return;
        const now = MonoTime.currTime;
        ulong[] expired;
        foreach (sequence, ref p; pending)
        {
            if (now - p.since > giveUpAfter)
                expired ~= sequence;
            else if (p.sentTo == 0)
                send(sequence);
        }
        foreach (sequence; expired)
        {
            warning!"services: a call of %s unanswered for %s: given up"(pending[sequence].kind, giveUpAfter);
            ++counts.givenUp;
            pending.remove(sequence);
        }
    }

    /// Runs the call `id` of the service of `kind` from bytes (a remote caller's); see `HostedService.dispatch`.
    bool dispatch(ServiceKind kind, ulong id, const(ubyte)[] request, ref ubyte[] reply)
    {
        if (auto h = kind in hosted)
            return h.dispatch(id, request, reply);
        return false;
    }

    /// Each hosted service's tick, and the calls waiting to go out.
    void tick(Duration elapsed)
    {
        foreach (service; hosted)
            service.tick(elapsed);
        sendParked();
    }

    /// Stops every service (the node stops).
    void stopAll()
    {
        foreach (service; hosted)
            service.stop();
        hosted = null;
    }
}

version (unittest)
{
    private struct Add
    {
        uint amount;
        string note;
    }

    private struct Total
    {
        uint total;
        string[] notes;
    }

    @Service(ServiceKind.example)
    private struct Counter
    {
        uint total;
        string[] notes;
        uint ticks;
        bool stopped;

        @Call Total add(const ref Add request)
        {
            total += request.amount;
            notes ~= request.note;
            return Total(total, notes.dup);
        }

        @Call void reset(const ref Add)
        {
            total = 0;
        }

        void tick(Duration)
        {
            ++ticks;
        }

        void stop()
        {
            stopped = true;
        }
    }
}

// Local calls: direct, the reply to the continuation; nowhere hosted, refused.
unittest
{
    import core.time : msecs;

    auto host = new ServiceHost;
    host.call!(Counter.add)(Add(1, "a"), (Total t) {});
    assert(host.pendingCalls == 1, "nowhere hosted yet: it waits");
    host.host(Counter());
    Total seen;
    host.call!(Counter.add)(Add(5, "five"), (Total t) { seen = t; });
    assert(seen.total == 5 && seen.notes == ["five"], "here: at once");
    host.call!(Counter.reset)(Add.init);
    assert(host.local!Counter().total == 0);
    host.tick(50.msecs);
    assert(host.local!Counter().ticks == 1);
    assert(host.pendingCalls == 0 && host.local!Counter().notes == ["five", "a"], "the parked call ran here once it was");
    auto counter = host.local!Counter();
    host.release(ServiceKind.example);
    assert(counter.stopped && !host.hosts(ServiceKind.example));
}

// A call as bytes (what a remote caller sends): the same call, its reply as bytes.
unittest
{
    auto host = new ServiceHost;
    host.host(Counter(10));
    ubyte[] request, reply;
    const add = Add(7, "seven");
    encode(request, add);
    assert(host.dispatch(ServiceKind.example, callId!(Counter.add), request, reply));
    const(ubyte)[] r = reply;
    Total t;
    decode(r, t);
    assert(t.total == 17 && t.notes == ["seven"]);
    assert(!host.dispatch(ServiceKind.example, 12345, request, reply), "an unknown call (another build's)");
    static assert(callId!(Counter.add) != callId!(Counter.reset));
}

// Services as regions: a region per kind on maps of their own, one cell each.
unittest
{
    const regions = serviceRegions([ServiceKind.channels, ServiceKind.battlegroundQueue], 100);
    assert(regions.length == 2 && regions[0].id == 100 && regions[1].id == 101);
    assert(isServiceMap(regions[0].map) && serviceOfMap(regions[1].map) == ServiceKind.battlegroundQueue);
    assert(!isServiceMap(0) && !isServiceMap(1) && !isServiceMap(530));
}

// Started from a provider, stopped with its state, started elsewhere from it.
unittest
{
    import core.time : msecs;

    @Service(ServiceKind.example)
    static struct Tally
    {
        uint count;
        @Call uint bump(const ref Add request) { return count += request.amount; }
        ubyte[] saveState() { ubyte[] b; encode(b, count); return b; }
    }

    Tally make(const(ubyte)[] state)
    {
        Tally t;
        if (state.length)
            decode(state, t.count);
        return t;
    }

    foreach (callerBecomesHost; [false, true])
    {
        auto a = new ServiceHost, b = new ServiceHost;
        auto caller = callerBecomesHost ? b : new ServiceHost;
        a.self = 1;
        b.self = 2;
        if (!callerBecomesHost)
            caller.self = 3;
        a.peerIncarnation = b.peerIncarnation = (ushort id) => cast(ulong) id + 10;
        a.provide!Tally(&make);
        b.provide!Tally(&make);
        assert(a.start(ServiceKind.example));

        ushort placement = 1;
        caller.placement = (ServiceKind) => placement;
        caller.sendCall = (ushort node, const ref ServiceCall call) {
            (node == 1 ? a : b).receiveCall(caller.self, call);
            return true;
        };
        uint seen;
        caller.call!(Tally.bump)(Add(3), (uint n) { seen = n; });
        assert(a.local!Tally().count == 3 && caller.pendingCalls == 1, "the first reply was lost");
        const state = a.stop(ServiceKind.example);
        assert(!a.hosts(ServiceKind.example) && b.start(ServiceKind.example, state));
        placement = 2;
        b.sendReply = (ushort peer, const ref ServiceReply reply) {
            assert(peer == caller.self);
            caller.receiveReply(2, reply);
            return true;
        };
        caller.peerLost(1);
        caller.tick(50.msecs);
        assert(caller.pendingCalls == 0 && seen == 3 && b.local!Tally().count == 3,
            "a reply lost during handoff must not cause a second mutation");
        b.call!(Tally.bump)(Add(4), (uint n) { seen = n; });
        assert(seen == 7, "moved with its state");
        assert(!b.start(ServiceKind.channels), "not provided here");
    }
}

// Two nodes: a call goes as bytes to the node the service is on, its reply back to the continuation;
// one sent while the service is nowhere waits; one to a node it left is sent again where it went; a
// resent call is answered again, not run again.
unittest
{
    import core.time : msecs;

    auto a = new ServiceHost, b = new ServiceHost;
    a.self = 1;
    b.self = 2;
    ushort placed;
    a.placement = b.placement = (ServiceKind) => placed;
    ServiceCall[] lastCalls;
    a.sendCall = (ushort node, const ref ServiceCall c) {
        lastCalls ~= ServiceCall(c.kind, c.call, c.origin, c.sequence, c.request.dup);
        (node == 2 ? b : a).receiveCall(1, c);
        return true;
    };
    b.sendReply = (ushort node, const ref ServiceReply r) { a.receiveReply(2, r); return true; };
    b.sendCall = (ushort node, const ref ServiceCall c) { a.receiveCall(2, c); return true; };
    a.sendReply = (ushort node, const ref ServiceReply r) { b.receiveReply(1, r); return true; };

    Total seen;
    a.call!(Counter.add)(Add(2, "early"), (Total t) { seen = t; });
    assert(a.pendingCalls == 1 && lastCalls.length == 0, "nowhere: parked");

    b.host(Counter());
    placed = 2;
    a.tick(50.msecs);
    assert(seen.total == 2 && seen.notes == ["early"] && a.pendingCalls == 0, "sent once it was somewhere");

    a.call!(Counter.add)(Add(3, "next"), (Total t) { seen = t; });
    assert(seen.total == 5, "a remote call and its reply");

    // A resend of the last call (its reply lost, say) is answered from memory: the counter stays at 5.
    ServiceReply again;
    b.sendReply = (ushort node, const ref ServiceReply r) { again = ServiceReply(r.kind, r.sequence, r.status, r.reply.dup); return true; };
    b.receiveCall(1, lastCalls[$ - 1]);
    assert(again.status == ServiceStatus.ok && b.local!Counter().total == 5, "not run twice");
    b.sendReply = (ushort node, const ref ServiceReply r) { a.receiveReply(2, r); return true; };

    // The service moves to a: a call still sent to b is told it is not there, and goes to a.
    auto state = b.stop(ServiceKind.example);
    a.host(Counter(5));
    a.call!(Counter.add)(Add(1, "moved"), (Total t) { seen = t; });
    assert(seen.total == 6, "here now: direct");
    placed = 2; // b's table not yet updated
    b.call!(Counter.add)(Add(1, "from b"), (Total t) { seen = t; });
    assert(b.pendingCalls == 1, "b thinks it is itself: parked until the table moves");
    placed = 1;
    b.tick(50.msecs);
    assert(b.pendingCalls == 0 && seen.total == 7, "sent where it went");
}

// News: the announcing node's listeners hear it as it is, the others' from its bytes; news of another
// layout (another build's) is not misread.
unittest
{
    static struct Weather
    {
        uint zone;
        string sky;
    }

    auto a = new ServiceHost, b = new ServiceHost;
    a.self = 1;
    b.self = 2;
    a.host(Counter());
    Weather[] heardA, heardB;
    a.listen!(Counter, Weather)((const ref Weather w) { heardA ~= w; });
    b.listen!(Counter, Weather)((const ref Weather w) { heardB ~= w; });
    a.sendNews = (const ref ServiceNews n) { b.receiveNews(1, n); };
    a.announce!Counter(Weather(12, "rain"));
    assert(heardA == [Weather(12, "rain")] && heardB == [Weather(12, "rain")]);
    assert(a.counts.announced == 1 && b.counts.heard == 1);

    static struct Other
    {
        uint zone;
    }

    a.announce!Counter(Other(5));
    assert(heardA.length == 1 && heardB.length == 1, "nobody listens for that");
    static assert(newsId!(Counter, Weather) != newsId!(Counter, Other));
}

// News of a service from its earlier host, come late, does not roll back what its later host said (audit
// 2026-12-01, cluster finding 10); repeated news is heard once.
unittest
{
    static struct Weather
    {
        uint zone;
        string sky;
    }

    ServiceNews news(ulong epoch, ulong sequence, string sky)
    {
        ubyte[] bytes;
        const weather = Weather(1, sky);
        encode(bytes, weather);
        return ServiceNews(kindOf!Counter, newsId!(Counter, Weather), bytes, epoch, sequence);
    }

    auto b = new ServiceHost;
    b.self = 2;
    string[] heard;
    b.listen!(Counter, Weather)((const ref Weather w) { heard ~= w.sky; });
    { const n = news(8, 1, "later host"); b.receiveNews(3, n); }
    { const n = news(7, 5, "earlier host"); b.receiveNews(1, n); } // late
    { const n = news(8, 1, "later host"); b.receiveNews(3, n); } // again
    { const n = news(8, 2, "later still"); b.receiveNews(3, n); }
    assert(heard == ["later host", "later still"]);
}

// A host that answered a call and fell before its reply came back starts cold from what it saved with the answer:
// the call sent again is answered from memory, not run twice (audit 2026-12-01, cluster finding 3).
unittest
{
    import core.time : msecs;

    @Service(ServiceKind.example)
    static struct Tally
    {
        uint count;
        @Call uint bump(const ref Add request) { return count += request.amount; }
        ubyte[] saveState() { ubyte[] b; encode(b, count); return b; }
    }

    Tally make(const(ubyte)[] state)
    {
        Tally t;
        if (state.length)
            decode(state, t.count);
        return t;
    }

    const(ubyte)[] saved;
    auto host = new ServiceHost, caller = new ServiceHost;
    host.self = 1;
    caller.self = 3;
    host.peerIncarnation = (ushort id) => 30;
    host.provide!Tally(&make);
    host.checkpoint = (ServiceKind, const(ubyte)[] bytes) { saved = bytes.dup; };
    assert(host.start(ServiceKind.example));
    caller.placement = (ServiceKind) => ushort(1);
    ServiceCall sent;
    caller.sendCall = (ushort, const ref ServiceCall call) {
        sent = ServiceCall(call.kind, call.call, call.origin, call.sequence, call.request.dup);
        host.receiveCall(3, call); // run there; its reply is lost as the host falls
        return true;
    };
    uint seen;
    caller.call!(Tally.bump)(Add(3), (uint n) { seen = n; });
    assert(host.local!Tally().count == 3 && saved.length && seen == 0);

    // The same node starts again, cold: from what it saved.
    auto again = new ServiceHost;
    again.self = 1;
    again.peerIncarnation = (ushort id) => 30;
    again.provide!Tally(&make);
    again.recover = (ServiceKind) => saved;
    assert(again.start(ServiceKind.example) && again.local!Tally().count == 3);
    again.sendReply = (ushort, const ref ServiceReply reply) {
        caller.receiveReply(1, reply);
        return true;
    };
    again.receiveCall(3, sent); // sent again
    assert(again.local!Tally().count == 3 && seen == 3, "answered from memory: 3, not 6");
}
