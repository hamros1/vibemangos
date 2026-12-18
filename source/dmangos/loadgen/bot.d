/**
 * One headless client of the load generator (1.12's; 2.4.3's built with `-version=ClientTbc`, 3.3.5a's with
 * `-version=ClientWotlk`): it authenticates with a session key the
 * generator put in the login database, creates or picks its character, enters the world, and then
 * plays the part of a player: running between points, stopping, saying something now and then and
 * pinging every 30 seconds (the fastest the server allows), as the real client does. Everything the
 * server sends is read, decrypted and counted, but not otherwise looked at.
 *
 * Bots never block: `Bot.receive` takes whatever arrived and `Bot.update` whatever is due, and
 * `output` collects what to send; `dmangos.loadgen.main` moves the bytes.
 */
module dmangos.loadgen.bot;

import core.time : Duration, MonoTime, msecs, seconds;
import std.math : atan2, cos, sin, sqrt;
import std.random : Random, uniform, uniform01;

import dmangos.bytes : ByteReader, ByteWriter;
import dmangos.crypto.hash : sha1;
import dmangos.crypto.srp6 : sessionKeyLength;
import dmangos.loadgen.session : ScriptedSession;
import wire = dmangos.loadgen.wire;
import dmangos.serialization : serialize;
import dmangos.world.session.addons : ClientAddon, makeAddonBlock, standardAddonCrc;
import dmangos.protocol.crypt : ClientHeaderCrypt, readServerHeader, serverHeaderSize;
import dmangos.world.objects.movement : MovementFlags, MovementInfo, Position;
import dmangos.protocol.opcodes : AuthResponse, CharacterResponse, Opcode;
import dmangos.world.session.packets : ClientAuthSession, ClientCharCreate, ClientPlayerLogin;
import dmangos.clientversion : clientBuild, isTbc, isWotlk;

/// How bots move once in the world.
enum Behaviour
{
    wander, /// run between random points within `radius` of where they entered
    travel, /// run `radius` yards out and back along a line, crossing cells and sight
    idle,   /// stand still
}

/// What every bot does; the generator's options.
struct BotPlan
{
    bool createOnly;          /// create the character and leave
    Behaviour behaviour = Behaviour.wander;
    float radius = 30;
    float speed = 6.5f;       /// yards a second: under running speed, so the speed check passes
    Duration chatEvery;       /// mean time between says; zero for none
    string[] commands;        /// said one after another (GM commands), `commandEvery` apart
    Duration commandEvery = 3.seconds; /// ditto
    bool trace;               /// print every packet received
}

/// What a bot measured.
struct BotStats
{
    ulong packetsIn, bytesIn, packetsOut, bytesOut;
    Duration loginTime;       /// from connecting to `SMSG_LOGIN_VERIFY_WORLD`
    Duration[] pings;         /// round trips of `CMSG_PING`
    string failure;           /// why it stopped, if it did
}

/// See the module documentation.
final class Bot
{
    enum State
    {
        challenge,
        authResponse,
        enumerated,
        created,
        loggingIn,
        inWorld,
        done,
    }

    immutable uint index;
    string account;
    string characterName;
    ubyte[sessionKeyLength] key;
    BotStats stats;

    private
    {
        BotPlan plan;
        ScriptedSession script;
        Random rng;
        State state_ = State.challenge;
        ClientHeaderCrypt crypt;  // the headers' encryption, once the session packet is sent
        ulong self;               // its character's guid, once chosen
        ubyte[] inbox;
        ubyte[5] pendingHeader;   // a decrypted header whose body has not all arrived
        size_t headerDecrypted;   // its bytes decrypted so far; its length once known (`serverHeaderSize`)
        size_t headerLength;
        ByteWriter outbox;

        MonoTime connectedAt, lastUpdate;
        uint clockMs;             // the bot's own client clock
        Position at, anchor, target;
        uint map;
        bool moving;
        MonoTime nextMove, nextHeartbeat, nextChat, nextPing;
        uint pingSequence;
        MonoTime pingSentAt;
        bool travellingOut = true;
        size_t commandsSaid;
        MonoTime nextCommand;
    }

    ///
    this(uint index, string account, string characterName, const ubyte[sessionKeyLength] key, BotPlan plan, uint seed,
        ScriptedSession script = null)
    {
        this.index = index;
        this.account = account;
        this.characterName = characterName;
        this.key = key;
        this.plan = plan;
        this.script = script;
        rng = Random(seed);
    }

    ///
    @property State state() const
    {
        return state_;
    }

    /// The connection is open (the clock for the login time starts).
    void connected(MonoTime now)
    {
        connectedAt = lastUpdate = now;
    }

    /// Bytes to send; the bot forgets them.
    const(ubyte)[] output()
    {
        auto bytes = outbox.data.dup;
        outbox.clear();
        stats.bytesOut += bytes.length;
        return bytes;
    }

    /// The bot gives up.
    void fail(string why)
    {
        if (state_ != State.done)
            stats.failure = why;
        state_ = State.done;
    }

    /// Bytes from the server.
    void receive(const(ubyte)[] data, MonoTime now)
    {
        stats.bytesIn += data.length;
        inbox ~= data;
        size_t used;
        while (state_ != State.done)
        {
            // The header, decrypted byte by byte as it comes: its first byte says how long it is (3.3.5a: 4 or 5).
            if (headerDecrypted == 0)
            {
                if (inbox.length - used < 1)
                    break;
                pendingHeader[0] = inbox[used];
                crypt.decryptHeader(pendingHeader[0 .. 1]);
                headerDecrypted = 1;
                headerLength = serverHeaderSize(pendingHeader[0]);
            }
            if (headerDecrypted < headerLength)
            {
                if (inbox.length - used < headerLength)
                    break;
                pendingHeader[headerDecrypted .. headerLength] = inbox[used + headerDecrypted .. used + headerLength];
                crypt.decryptHeader(pendingHeader[headerDecrypted .. headerLength]);
                headerDecrypted = headerLength;
            }
            size_t size;
            ushort opcode;
            readServerHeader(pendingHeader[0 .. headerLength], size, opcode);
            if (inbox.length - used < headerLength + size)
                break;
            const body_ = inbox[used + headerLength .. used + headerLength + size];
            used += headerLength + size;
            headerDecrypted = 0;
            ++stats.packetsIn;
            if (script is null)
                handle(opcode, body_, now);
            else
                handleScript(opcode, body_, now);
        }
        inbox = inbox[used .. $].dup;
    }

    /// Movement, chat and pings that are due.
    void update(MonoTime now)
    {
        const elapsed = now - lastUpdate;
        lastUpdate = now;
        clockMs += cast(uint) elapsed.total!"msecs";
        if (script !is null)
        {
            try
                script.tick(now, clockMs, &send);
            catch (Exception e)
                fail(script.stage ~ ": " ~ e.msg);
            return;
        }
        if (state_ != State.inWorld)
            return;

        if (moving)
        {
            const step = plan.speed * elapsed.total!"usecs" / 1e6f;
            const dx = target.x - at.x, dy = target.y - at.y;
            const left = sqrt(dx * dx + dy * dy);
            if (left <= step)
            {
                at.x = target.x;
                at.y = target.y;
                moving = false;
                sendMove(Opcode.MSG_MOVE_STOP, MovementFlags.none);
                nextMove = now + uniform(0, 3000, rng).msecs;
            }
            else
            {
                at.x += dx / left * step;
                at.y += dy / left * step;
                if (now >= nextHeartbeat)
                {
                    sendMove(Opcode.MSG_MOVE_HEARTBEAT, MovementFlags.forward);
                    nextHeartbeat = now + 500.msecs;
                }
            }
        }
        else if (plan.behaviour != Behaviour.idle && now >= nextMove)
        {
            chooseTarget();
            at.orientation = atan2(target.y - at.y, target.x - at.x);
            moving = true;
            sendMove(Opcode.MSG_MOVE_START_FORWARD, MovementFlags.forward);
            nextHeartbeat = now + 500.msecs;
        }

        if (commandsSaid < plan.commands.length && now >= nextCommand)
        {
            import std.stdio : writefln;

            const text = plan.commands[commandsSaid++];
            if (plan.trace)
                writefln!"%s > %s"(account, text);
            ByteWriter say;
            say.put(uint(0)); // CHAT_MSG_SAY
            say.put(uint(7)); // LANG_COMMON
            say.putCString(text);
            send(Opcode.CMSG_MESSAGECHAT, say.data);
            nextCommand = now + plan.commandEvery;
        }
        if (plan.chatEvery > Duration.zero && now >= nextChat)
        {
            ByteWriter say;
            say.put(uint(0)); // CHAT_MSG_SAY
            say.put(uint(7)); // LANG_COMMON
            say.putCString("load test");
            send(Opcode.CMSG_MESSAGECHAT, say.data);
            nextChat = now + randomInterval(plan.chatEvery);
        }
        if (now >= nextPing)
        {
            ByteWriter ping;
            ping.put(++pingSequence);
            ping.put(uint(0)); // latency
            send(Opcode.CMSG_PING, ping.data);
            pingSentAt = now;
            nextPing = now + 30.seconds;
        }
    }

private:
    /// `--trace`: a packet received in the world, printed.
    void trace(ushort opcode, const(ubyte)[] body_)
    {
        import std.conv : to;
        import std.stdio : writefln;

        const name = () { try return (cast(Opcode) opcode).to!string; catch (Exception) return opcode.to!string; }();
        writefln!"%s < %s (%s bytes) %(%02x%)"(account, name, body_.length, body_);
    }

    void handle(ushort opcode, const(ubyte)[] body_, MonoTime now)
    {
        if (plan.trace && state_ == State.inWorld)
            trace(opcode, body_);
        switch (opcode)
        {
        case Opcode.SMSG_AUTH_CHALLENGE:
            if (state_ != State.challenge)
                return;
            {
                auto challenge = ByteReader(body_);
                static if (isWotlk)
                    challenge.read!uint; // 3.3.5a: the proof of work's zero bits, before the seed
                authenticate(challenge.read!uint);
            }
            state_ = State.authResponse;
            break;
        case Opcode.SMSG_AUTH_RESPONSE:
            if (body_.length == 0 || body_[0] != AuthResponse.AUTH_OK)
                return fail(body_.length && body_[0] == AuthResponse.AUTH_WAIT_QUEUE ? "queued" : "authentication refused");
            static if (isTbc) // as the 2.4.3 client does, first
                send(Opcode.CMSG_REALM_SPLIT, [ubyte(0xFF), 0xFF, 0xFF, 0xFF]);
            send(Opcode.CMSG_CHAR_ENUM, null);
            state_ = State.enumerated;
            break;
        case Opcode.SMSG_CHAR_ENUM:
            if (body_.length == 0)
                return fail("bad character list");
            if (body_[0] == 0)
            {
                ByteWriter create;
                serialize(create, ClientCharCreate(characterName, 1, 1, 0, 0, 0, 1, 0, 0, 0)); // human warrior
                send(Opcode.CMSG_CHAR_CREATE, create.data);
                state_ = State.created;
            }
            else if (plan.createOnly)
                state_ = State.done;
            else
            {
                ByteWriter login;
                self = ByteReader(body_[1 .. 9]).read!ulong;
                serialize(login, ClientPlayerLogin(self));
                send(Opcode.CMSG_PLAYER_LOGIN, login.data);
                state_ = State.loggingIn;
            }
            break;
        case Opcode.SMSG_CHAR_CREATE:
            if (body_.length == 0 || body_[0] != CharacterResponse.CHAR_CREATE_SUCCESS)
                return fail("character not created");
            if (plan.createOnly)
                state_ = State.done;
            else
            {
                send(Opcode.CMSG_CHAR_ENUM, null);
                state_ = State.enumerated;
            }
            break;
        case Opcode.SMSG_CHARACTER_LOGIN_FAILED:
            fail("login failed");
            break;
        case Opcode.SMSG_LOGIN_VERIFY_WORLD:
            auto r = ByteReader(body_);
            map = r.read!uint;
            at = Position(r.read!float, r.read!float, r.read!float, r.read!float);
            anchor = at;
            stats.loginTime = now - connectedAt;
            state_ = State.inWorld;
            nextMove = now + uniform(0, 2000, rng).msecs;
            nextChat = now + (plan.chatEvery > Duration.zero ? randomInterval(plan.chatEvery) : Duration.zero);
            nextPing = now + uniform(0, 30_000, rng).msecs;
            // As a 2.4.3 client does, it asks about an item it sees (by its entry alone: the Worn Shortsword).
            static if (isTbc)
            {
                send(Opcode.CMSG_ITEM_QUERY_SINGLE, [ubyte(25), 0, 0, 0]);
                // And casts Battle Stance (2457), as its first cast (1), at itself (a 32-bit mask, 0): 3.3.5a's cast
                // number first, then the spell and the cast flags (0).
                static if (isWotlk)
                    send(Opcode.CMSG_CAST_SPELL, [ubyte(1), 0x99, 0x09, 0, 0, 0, 0, 0, 0, 0]);
                else
                    send(Opcode.CMSG_CAST_SPELL, [ubyte(0x99), 0x09, 0, 0, 1, 0, 0, 0, 0]);
            }
            break;
        case Opcode.SMSG_CAST_RESULT:
            // 2.4.3 is told only of a failure: its own cast refused is a cast misread.
            static if (isTbc)
                return fail(imported!"std.format".format!"cast refused (%(%02x %))"(body_));
            else
                break;
        case Opcode.SMSG_NEW_WORLD:
            // A teleport to another map: acknowledged as the client does once it has loaded it.
            auto r = ByteReader(body_);
            map = r.read!uint;
            at = Position(r.read!float, r.read!float, r.read!float, r.read!float);
            moving = false;
            send(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
            break;
        case Opcode.SMSG_UPDATE_OBJECT, Opcode.SMSG_COMPRESSED_UPDATE_OBJECT:
            return readUpdate(opcode == Opcode.SMSG_COMPRESSED_UPDATE_OBJECT, body_);
        case Opcode.SMSG_PONG:
            if (pingSentAt != MonoTime.init)
                stats.pings ~= now - pingSentAt;
            break;
        case Opcode.MSG_MOVE_TELEPORT_ACK:
            // Put back by the speed check (or a GM): acknowledge as the client does, and go on from there.
            auto r = ByteReader(body_);
            const guid = r.readPackedGuid();
            const counter = r.read!uint;
            const info = MovementInfo.read(r);
            ByteWriter ack;
            static if (isWotlk)
                ack.putPackedGuid(guid); // 3.3.5a: every mover's guid packed
            else
                ack.put(guid);
            ack.put(counter);
            ack.put(clockMs);
            send(Opcode.MSG_MOVE_TELEPORT_ACK, ack.data);
            at = info.position;
            moving = false;
            break;
        default:
            break;
        }
    }

    /// An update packet: 3.3.5a's read as its client reads it (a block it cannot read, or bytes left, is the server's
    /// mistake); the others' not looked at.
    void readUpdate(bool compressed, const(ubyte)[] body_)
    {
        static if (isWotlk)
            if (const why = misreadUpdate(compressed, body_))
                fail("update object misread: " ~ why);
    }

    static if (isWotlk)
    /**
     * Why the 3.3.5a client would misread update packet `body_` (null if it reads it to the end), by its readers in
     * the decompilation (baaronz/decomp): `Packet_SMSG_UPDATE_OBJECT` and `ObjectUpdateFirstPass`, `CreateObject`,
     * `CClientObjCreate::Get`, `CClientMoveUpdate` and `CMoveSpline`'s readers; and a values mask no longer than the
     * client's fields of the object's type.
     */
    static string misreadUpdate(bool compressed, const(ubyte)[] body_)
    {
        import std.format : format;
        import std.zlib : uncompress;
        import core.bitop : popcnt;
        import dmangos.protocol.updatefields : clientFieldCount, TypeId;

        try
        {
            auto r = ByteReader(body_);
            if (compressed)
            {
                const size = r.read!uint;
                const unpacked = cast(const(ubyte)[]) uncompress(r.readBytes(r.remaining), size);
                r = ByteReader(unpacked);
            }
            ushort clientFields(ubyte typeId)
            {
                switch (typeId)
                {
                static foreach (t; __traits(allMembers, TypeId))
                {
                case __traits(getMember, TypeId, t):
                    return clientFieldCount!(__traits(getMember, TypeId, t));
                }
                default:
                    return 0;
                }
            }
            string values(ubyte typeId)
            {
                const words = r.read!ubyte;
                if (typeId != 0xFF && words > (clientFields(typeId) + 31) / 32)
                    return format!"a mask of %s words for type %s"(words, typeId);
                uint set;
                foreach (_; 0 .. words)
                    set += popcnt(r.read!uint);
                r.readBytes(set * 4);
                return null;
            }
            const count = r.read!uint;
            foreach (block; 0 .. count)
            {
                const type = r.read!ubyte;
                switch (type)
                {
                case 0:
                    r.readPackedGuid();
                    if (const why = values(0xFF))
                        return why;
                    break;
                case 2, 3:
                    r.readPackedGuid();
                    const typeId = r.read!ubyte;
                    const flags = r.read!ushort;
                    if (flags & 0x20)
                    {
                        const status = MovementInfo.read(r);
                        r.readBytes(9 * 4);
                        if (status.flags & MovementFlags.splineEnabled)
                        {
                            const splineFlags = r.read!uint;
                            if (splineFlags & 0x20000)
                                r.readBytes(4);
                            else if (splineFlags & 0x10000)
                                r.readBytes(8);
                            else if (splineFlags & 0x8000)
                                r.readBytes(12);
                            r.readBytes(3 * 4 + 3 * 4 + 4);
                            r.readBytes(r.read!uint * 12);
                            r.readBytes(1 + 12);
                        }
                    }
                    else if (flags & 0x100)
                    {
                        r.readPackedGuid();
                        r.readBytes(8 * 4);
                    }
                    else if (flags & 0x40)
                        r.readBytes(4 * 4);
                    if (flags & 0x8)
                        r.readBytes(4);
                    if (flags & 0x10)
                        r.readBytes(4);
                    if (flags & 0x4)
                        r.readPackedGuid();
                    if (flags & 0x2)
                        r.readBytes(4);
                    if (flags & 0x80)
                        r.readBytes(8);
                    if (flags & 0x200)
                        r.readBytes(8);
                    if (const why = values(typeId))
                        return why;
                    break;
                case 4, 5:
                    foreach (_; 0 .. r.read!uint)
                        r.readPackedGuid();
                    break;
                default:
                    return format!"block %s of %s: unknown type %s"(block, count, type);
                }
            }
            return r.empty ? null : format!"%s bytes left after %s blocks"(r.remaining, count);
        }
        catch (Exception e)
            return "ran past the end: " ~ e.msg;
    }

    void handleScript(ushort opcode, const(ubyte)[] body_, MonoTime now)
    {
        import std.format : format;

        if (plan.trace)
            trace(opcode, body_);
        try
        {
            if (state_ == State.challenge && opcode == wire.Op.authChallenge)
            {
                authenticate(wire.authChallenge(body_, wire.clientLayout));
                state_ = State.authResponse;
                return;
            }
            script.receive(cast(wire.Op) opcode, body_, clockMs, &send);
            if (script.finished)
                state_ = State.done;
            else if (script.entered && state_ != State.inWorld)
            {
                stats.loginTime = now - connectedAt;
                state_ = State.inWorld;
            }
        }
        catch (Exception e)
            fail(format!"%s, opcode 0x%X: %s"(script.stage, opcode, e.msg));
    }

    void authenticate(uint serverSeed)
    {
        import std.bitmanip : nativeToLittleEndian;

        ClientAuthSession request;
        request.build = clientBuild; // the build's client
        request.account = account;
        request.clientSeed = uniform!uint(rng);
        const uint zero = 0;
        request.digest = sha1(account, nativeToLittleEndian(zero), nativeToLittleEndian(request.clientSeed),
            nativeToLittleEndian(serverSeed), key);
        request.addonData = makeAddonBlock([ClientAddon("Blizzard_RaidUI", 1, standardAddonCrc, 0)]);
        if (script is null)
        {
            ByteWriter w;
            serialize(w, request);
            send(Opcode.CMSG_AUTH_SESSION, w.data);
        }
        else
            send(wire.Op.authSession, wire.authSession(wire.clientLayout, request.build, request.account,
                request.clientSeed, request.digest, request.addonData));
        crypt.initialize(key); // everything after the session packet is encrypted, both ways
    }

    void chooseTarget()
    {
        final switch (plan.behaviour)
        {
        case Behaviour.wander:
            const angle = uniform01(rng) * 2 * 3.14159265f;
            const range = uniform01(rng) * plan.radius;
            target = Position(anchor.x + range * cos(angle), anchor.y + range * sin(angle), anchor.z, 0);
            break;
        case Behaviour.travel:
            target = Position(anchor.x + (travellingOut ? plan.radius : 0), anchor.y, anchor.z, 0);
            travellingOut = !travellingOut;
            break;
        case Behaviour.idle:
            break;
        }
    }

    void sendMove(Opcode opcode, uint flags)
    {
        MovementInfo info;
        info.flags = flags;
        info.time = clockMs;
        info.position = at;
        ByteWriter w;
        static if (isWotlk)
            w.putPackedGuid(self); // 3.3.5a: the mover first (`ClientMove`)
        info.write(w);
        send(opcode, w.data);
    }

    Duration randomInterval(Duration mean)
    {
        import std.math : log;

        // Exponential: says come as from independent players, not in lockstep.
        const u = uniform01(rng);
        return (cast(long)(-log(1 - u) * mean.total!"msecs")).msecs;
    }

    void send(uint opcode, const(ubyte)[] body_)
    {
        ubyte[6] header;
        const size = body_.length + 4;
        header[0] = cast(ubyte)(size >> 8);
        header[1] = cast(ubyte) size;
        header[2] = cast(ubyte) opcode;
        header[3] = cast(ubyte)(opcode >> 8);
        header[4] = header[5] = 0;
        crypt.encryptHeader(header[]);
        outbox.putBytes(header[]);
        outbox.putBytes(body_);
        ++stats.packetsOut;
    }
}

/**
 * A character name of letters only, as the name rules want: up to five letters of the prefix
 * ("Loadb"), then the index in base 26 ("Loadbbaf").
 */
string characterName(string prefix, uint index)
{
    import std.ascii : isAlpha, toLower, toUpper;

    char[] name;
    foreach (c; prefix)
        if (isAlpha(c) && name.length < 5)
            name ~= name.length ? toLower(c) : toUpper(c);
    if (name.length == 0)
        name = "Lb".dup;
    char[] letters;
    do
    {
        letters = cast(char)('a' + index % 26) ~ letters;
        index /= 26;
    }
    while (index);
    return cast(string)(name ~ letters);
}

unittest
{
    assert(characterName("LOADBOT", 0) == "Loadba" && characterName("LOADBOT", 27) == "Loadbbb");
    assert(characterName("x1", 25) == "Xz" && characterName("12", 1) == "Lbb");
}
