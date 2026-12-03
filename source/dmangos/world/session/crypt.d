/**
 * The header cipher of the world protocol.
 *
 * After authentication, every packet header is obfuscated: the 4-byte server header and the 6-byte client header.
 * 1.12's key is the 40-byte SRP6 session key; 2.4.3's is the HMAC-SHA1 of it under a fixed seed (`tbcHeaderKey`, 20
 * bytes), the cipher otherwise the same (as CMaNGOS-tbc's `AuthCrypt` reads the client).
 * Bodies are never encrypted. Each direction keeps its own key position `i`
 * and previous cipher byte `j`. This is a scrambler, not real cryptography:
 * the 1.12 client cannot use anything else.
 */
module dmangos.world.session.crypt;

import dmangos.crypto.srp6 : sessionKeyLength;

/// 2.4.3's header key: the HMAC-SHA1 of the session key under this seed (CMaNGOS-tbc `AuthCrypt::Init`).
immutable ubyte[16] tbcHeaderSeed = [0x38, 0xA7, 0x83, 0x15, 0xF8, 0x92, 0x25, 0x30, 0x71, 0x98, 0x67, 0xB1, 0x8C,
    0x04, 0xE2, 0xAA];

/// 2.4.3's header key from the session key `K`.
ubyte[20] tbcHeaderKey(in ubyte[sessionKeyLength] sessionKey) @safe
{
    import std.digest.hmac : hmac;
    import std.digest.sha : SHA1;

    return sessionKey[].hmac!SHA1(tbcHeaderSeed[]);
}

/// The header key of this build's client: the session key (1.12), or `tbcHeaderKey` of it (2.4.3).
const(ubyte)[] headerKey(in ubyte[sessionKeyLength] sessionKey) @safe
{
    import dmangos.clientversion : isTbc;

    static if (isTbc)
        return tbcHeaderKey(sessionKey).dup;
    else
        return sessionKey.dup;
}

/// Length of a server -> client header (`uint16` size, `uint16` opcode).
enum serverHeaderLength = 4;

/// 3.3.5a: a server header's longest, for a packet over 0x7FFF bytes (its size three bytes, the first's high bit set:
/// the 3.3.5a client's `WowConnection` reads it so, baaronz/decomp; TrinityCore's `ServerPktHeader` agrees).
enum maxServerHeaderLength = imported!"dmangos.clientversion".isWotlk ? 5 : 4;

/// 3.3.5a's header keys: the server's stream is RC4 keyed by the HMAC-SHA1 of the session key under the first, the
/// client's under the second, each with its first 1024 bytes dropped (the 3.3.5a client's
/// `WowConnection::SetEncryptionKey` and its `s_defaultSeed` at 0x009E8A9C, baaronz/decomp; TrinityCore agrees).
immutable ubyte[16] wotlkServerSeed = [0xCC, 0x98, 0xAE, 0x04, 0xE8, 0x97, 0xEA, 0xCA, 0x12, 0xDD, 0xC0, 0x93, 0x42,
    0x91, 0x53, 0x57];
/// ditto
immutable ubyte[16] wotlkClientSeed = [0xC2, 0xB3, 0x72, 0x3C, 0xC6, 0xAE, 0xD9, 0xB5, 0x34, 0x3C, 0x53, 0xEE, 0x2F,
    0x43, 0x67, 0xCE];

/// RC4 (3.3.5a's header cipher): a stream set up from a key, XORed over the bytes in turn.
struct Arc4
{
    private ubyte[256] s;
    private ubyte i, j;

    /// Set up from `key`, the first `drop` bytes of the stream thrown away.
    this(in ubyte[] key, size_t drop) pure nothrow @nogc @safe
    {
        foreach (k, ref b; s)
            b = cast(ubyte) k;
        ubyte m;
        foreach (k; 0 .. 256)
        {
            m = cast(ubyte)(m + s[k] + key[k % key.length]);
            const t = s[k];
            s[k] = s[m];
            s[m] = t;
        }
        foreach (_; 0 .. drop)
            next();
    }

    private ubyte next() pure nothrow @nogc @safe
    {
        i = cast(ubyte)(i + 1);
        j = cast(ubyte)(j + s[i]);
        const t = s[i];
        s[i] = s[j];
        s[j] = t;
        return s[cast(ubyte)(s[i] + s[j])];
    }

    /// `data` encrypted (or decrypted: the same) in place, the stream going on.
    void apply(scope ubyte[] data) pure nothrow @nogc @safe
    {
        foreach (ref b; data)
            b ^= next();
    }
}

/// RC4 against the cipher's known answer (RFC 6229's key 0x0102030405, its stream's first bytes, and at 1024).
/**
 * The client's half (the load generator's bots, the tests): encrypts its headers and decrypts the server's, byte by
 * byte, as they come (a 3.3.5a server header is 4 or 5 bytes, its first byte saying which: `serverHeaderSize`).
 */
struct ClientHeaderCrypt
{
    private const(ubyte)[] key_;
    private CipherState sending, receiving;
    private bool enabled;
    static if (imported!"dmangos.clientversion".isWotlk)
        private Arc4 sendStream, receiveStream;

    /// Starts with the session key `K`, as `HeaderCrypt.initialize` does on the server's side.
    void initialize(in ubyte[sessionKeyLength] sessionKey) @safe
    {
        static if (imported!"dmangos.clientversion".isWotlk)
        {
            import std.digest.hmac : hmac;
            import std.digest.sha : SHA1;

            const ubyte[20] serverKey = sessionKey[].hmac!SHA1(wotlkServerSeed[]);
            const ubyte[20] clientKey = sessionKey[].hmac!SHA1(wotlkClientSeed[]);
            sendStream = Arc4(clientKey[], 1024);
            receiveStream = Arc4(serverKey[], 1024);
        }
        else
            key_ = headerKey(sessionKey).idup;
        enabled = true;
    }

    /// Encrypts a client header in place; a no-op before `initialize`.
    void encryptHeader(scope ubyte[] header) @safe
    {
        if (!enabled)
            return;
        static if (imported!"dmangos.clientversion".isWotlk)
            sendStream.apply(header);
        else
            sending.encrypt(header, key_);
    }

    /// Decrypts the next bytes of the server's headers in place; a no-op before `initialize`.
    void decryptHeader(scope ubyte[] bytes) @safe
    {
        if (!enabled)
            return;
        static if (imported!"dmangos.clientversion".isWotlk)
            receiveStream.apply(bytes);
        else
            receiving.decrypt(bytes, key_);
    }
}

/// A server header's length, from its first (decrypted) byte: 3.3.5a's is 5 bytes when that byte's high bit is set.
size_t serverHeaderSize(ubyte first) pure nothrow @nogc @safe
{
    static if (imported!"dmangos.clientversion".isWotlk)
        return first & 0x80 ? maxServerHeaderLength : serverHeaderLength;
    else
        return serverHeaderLength;
}

/// A server header's body length and opcode (`serverHeaderSize` bytes, decrypted).
void readServerHeader(const(ubyte)[] header, out size_t bodyLength, out ushort opcode) pure nothrow @nogc @safe
{
    if (header.length == 5)
    {
        bodyLength = ((header[0] & 0x7F) << 16 | header[1] << 8 | header[2]) - 2;
        opcode = cast(ushort)(header[3] | header[4] << 8);
    }
    else
    {
        bodyLength = (header[0] << 8 | header[1]) - 2;
        opcode = cast(ushort)(header[2] | header[3] << 8);
    }
}

// The two halves agree: what one encrypts, the other decrypts, in both directions.
@safe unittest
{
    ubyte[sessionKeyLength] k;
    foreach (i, ref b; k)
        b = cast(ubyte)(i * 7 + 1);
    HeaderCrypt server;
    ClientHeaderCrypt client;
    server.initialize(k);
    client.initialize(k);
    foreach (round; 0 .. 3)
    {
        ubyte[clientHeaderLength] sent = [0, 8, cast(ubyte) round, 0x01, 0, 0];
        auto wire = sent;
        client.encryptHeader(wire[]);
        server.decryptHeader(wire[]);
        assert(wire == sent);
        ubyte[serverHeaderLength] back = [0, 6, 0xDD, cast(ubyte) round];
        auto wireBack = back;
        server.encryptHeader(wireBack[]);
        client.decryptHeader(wireBack[0 .. 1]); // byte by byte, as a reader sees them
        client.decryptHeader(wireBack[1 .. $]);
        assert(wireBack == back);
    }
}

@safe unittest
{
    const ubyte[5] key = [1, 2, 3, 4, 5];
    auto rc4 = Arc4(key[], 0);
    ubyte[8] zeros;
    rc4.apply(zeros[]);
    assert(zeros == [0xb2, 0x39, 0x63, 0x05, 0xf0, 0x3d, 0xc0, 0x27]);
    auto dropped = Arc4(key[], 1024);
    ubyte[4] after;
    dropped.apply(after[]);
    assert(after == [0x30, 0xab, 0xbc, 0xc7]);
}

/// Length of a client -> server header (`uint16` size, `uint32` opcode).
enum clientHeaderLength = 6;

/// Key-stream position for one direction.
struct CipherState
{
    private size_t i;
    private ubyte j;

    /// Encrypts `data` in place, continuing the stream.
    void encrypt(scope ubyte[] data, in ubyte[] key) pure nothrow @nogc @safe
    {
        foreach (ref b; data)
        {
            i %= key.length;
            const x = cast(ubyte)((b ^ key[i]) + j);
            ++i;
            b = j = x;
        }
    }

    /// Decrypts `data` in place, continuing the stream.
    void decrypt(scope ubyte[] data, in ubyte[] key) pure nothrow @nogc @safe
    {
        foreach (ref b; data)
        {
            i %= key.length;
            const x = cast(ubyte)((b - j) ^ key[i]);
            ++i;
            j = b;
            b = x;
        }
    }
}

/// The server's half: encrypts outgoing headers and decrypts incoming ones once a key is set.
struct HeaderCrypt
{
    private ubyte[sessionKeyLength] keyBytes;
    private size_t keyLength;
    private CipherState sending, receiving;
    private bool enabled;
    static if (imported!"dmangos.clientversion".isWotlk)
        private Arc4 sendStream, receiveStream; // 3.3.5a's

    /// Whether headers are being encrypted (from the auth response onwards).
    @property bool active() const pure nothrow @nogc @safe
    {
        return enabled;
    }

    /// Starts encrypting with the session key `K`: with this build's header key of it (`headerKey`).
    void initialize(in ubyte[sessionKeyLength] sessionKey) @safe
    {
        static if (imported!"dmangos.clientversion".isWotlk)
        {
            import std.digest.hmac : hmac;
            import std.digest.sha : SHA1;

            const ubyte[20] serverKey = sessionKey[].hmac!SHA1(wotlkServerSeed[]);
            const ubyte[20] clientKey = sessionKey[].hmac!SHA1(wotlkClientSeed[]);
            sendStream = Arc4(serverKey[], 1024);
            receiveStream = Arc4(clientKey[], 1024);
            enabled = true;
        }
        else
            initializeWithKey(headerKey(sessionKey));
    }

    /// Starts encrypting with `headerKey` itself (at most the session key's length).
    void initializeWithKey(in ubyte[] headerKey) pure nothrow @nogc @safe
    in (headerKey.length > 0 && headerKey.length <= sessionKeyLength)
    {
        keyBytes[0 .. headerKey.length] = headerKey[];
        keyLength = headerKey.length;
        sending = CipherState.init;
        receiving = CipherState.init;
        enabled = true;
    }

    /// Encrypts a server header in place; a no-op before `initialize`.
    void encryptHeader(scope ubyte[] header) pure nothrow @nogc @safe
    in (header.length == serverHeaderLength || header.length == maxServerHeaderLength)
    {
        static if (imported!"dmangos.clientversion".isWotlk)
        {
            if (enabled)
                sendStream.apply(header);
        }
        else if (enabled)
            sending.encrypt(header, keyBytes[0 .. keyLength]);
    }

    /// Decrypts a client header in place; a no-op before `initialize`.
    void decryptHeader(scope ubyte[] header) pure nothrow @nogc @safe
    in (header.length == clientHeaderLength)
    {
        static if (imported!"dmangos.clientversion".isWotlk)
        {
            if (enabled)
                receiveStream.apply(header);
        }
        else if (enabled)
            receiving.decrypt(header, keyBytes[0 .. keyLength]);
    }
}

@safe unittest
{
    ubyte[sessionKeyLength] key;
    foreach (i, ref b; key)
        b = cast(ubyte)(i * 7 + 3);

    // What a client encrypts, the server's receiving state decrypts, packet after packet.
    CipherState client;
    HeaderCrypt server;
    server.initialize(key);
    foreach (packet; 0 .. 20)
    {
        ubyte[clientHeaderLength] header = [0, 8, cast(ubyte) packet, 0x01, 0, 0];
        const original = header;
        client.encrypt(header, key);
        assert(header != original);
        server.decryptHeader(header);
        assert(header == original);
    }

    // And the reverse direction.
    CipherState clientReceive;
    foreach (packet; 0 .. 20)
    {
        ubyte[serverHeaderLength] header = [0, 6, 0xDD, cast(ubyte) packet];
        const original = header;
        server.encryptHeader(header);
        clientReceive.decrypt(header, key);
        assert(header == original);
    }
}

@safe unittest
{
    // Before initialize headers pass through untouched.
    HeaderCrypt crypt;
    ubyte[serverHeaderLength] header = [1, 2, 3, 4];
    crypt.encryptHeader(header);
    const ubyte[serverHeaderLength] same = [1, 2, 3, 4];
    assert(header == same && !crypt.active);
}

/// 2.4.3's header key: the HMAC-SHA1 of the session key under its seed (checked against Python's `hmac`), and the
/// cipher with its 20 bytes.
@safe unittest
{
    ubyte[sessionKeyLength] key;
    foreach (i, ref b; key)
        b = cast(ubyte)(i * 7 + 3);
    const ubyte[20] expected = [0x51, 0x75, 0x1a, 0xc2, 0x08, 0x9c, 0x74, 0xad, 0x90, 0x9b, 0xa1, 0x55, 0x8c, 0xa0, 0x41,
        0xba, 0x82, 0x2b, 0x9d, 0x9e];
    assert(tbcHeaderKey(key) == expected);
    CipherState client;
    HeaderCrypt server;
    server.initializeWithKey(expected[]);
    foreach (packet; 0 .. 30)
    {
        ubyte[clientHeaderLength] header = [0, 8, cast(ubyte) packet, 0x01, 0, 0];
        const original = header;
        client.encrypt(header, expected[]);
        server.decryptHeader(header);
        assert(header == original);
    }
}
