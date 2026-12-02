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

    /// Whether headers are being encrypted (from the auth response onwards).
    @property bool active() const pure nothrow @nogc @safe
    {
        return enabled;
    }

    /// Starts encrypting with the session key `K`: with this build's header key of it (`headerKey`).
    void initialize(in ubyte[sessionKeyLength] sessionKey) @safe
    {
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
    in (header.length == serverHeaderLength)
    {
        if (enabled)
            sending.encrypt(header, keyBytes[0 .. keyLength]);
    }

    /// Decrypts a client header in place; a no-op before `initialize`.
    void decryptHeader(scope ubyte[] header) pure nothrow @nogc @safe
    in (header.length == clientHeaderLength)
    {
        if (enabled)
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
