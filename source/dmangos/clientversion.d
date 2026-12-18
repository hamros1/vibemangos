/**
 * The client version a build serves (docs/VERSIONS.md, "How a version is chosen"): one build per version. The
 * `worldserver-tbc` build configuration defines the version identifier `ClientTbc` and serves the 2.4.3 client; the
 * `worldserver-wotlk` configuration defines `ClientWotlk` and serves 3.3.5a (begun: groundwork only); every other
 * build serves 1.12. Where the versions differ, the code asks at compile time (`static if`), so each build's packets
 * and fields stay constants.
 *
 * `isTbc` is true for 2.4.3 and for every later client: what 2.x brought (honor points, sockets, arenas, flying, the
 * 2.x packet layouts) 3.3.5 keeps, unless the code asks `isWotlk` for what 3.3.5 changed. For 3.3.5a TrinityCore's
 * `3.3.5` branch is the reference (the owner's choice), the client's own data first.
 */
module dmangos.clientversion;

/// The client versions there are, in their order.
enum ClientVersion
{
    classic, /// 1.12.1, build 5875
    tbc,     /// 2.4.3, build 8606
    wotlk,   /// 3.3.5a, build 12340
}

version (ClientWotlk)
    enum ClientVersion clientVersion = ClientVersion.wotlk; /// this build's
else version (ClientTbc)
    enum ClientVersion clientVersion = ClientVersion.tbc; /// ditto
else
    enum ClientVersion clientVersion = ClientVersion.classic; /// ditto

/// Whether this build serves 2.4.3 or a later client (see the module documentation).
enum bool isTbc = clientVersion >= ClientVersion.tbc;

/// Whether this build serves 3.3.5a.
enum bool isWotlk = clientVersion == ClientVersion.wotlk;

/// The expansion this build's accounts play (`SMSG_AUTH_RESPONSE` from 2.4.3 on): 0 none, 1 The Burning Crusade,
/// 2 Wrath of the Lich King.
enum ubyte expansionLevel = cast(ubyte) clientVersion;

/// The client build each version is (what its client sends at login).
enum ushort[3] clientBuilds = [5875, 8606, 12340];

/// This build's client.
enum ushort clientBuild = clientBuilds[clientVersion];

/**
 * This build's of three values, 1.12's, 2.4.3's and 3.3.5a's: a value that is not a game rule (a wire constant, a
 * client file's layout) but differs by version, read side by side (`byVersion!(0x46, 0x49, 0x4E)`). A rule is
 * `dmangos.rules`'s.
 */
enum byVersion(alias classic, alias tbc, alias wotlk) = isWotlk ? wotlk : isTbc ? tbc : classic;

/// `ids` (or pairs of ids) that client version `from` added: none before it. For a list that grew with the versions:
/// `[20_467u, 20_963] ~ since(ClientVersion.tbc, [27_171u])`.
uint[] since(ClientVersion from, uint[] ids) pure nothrow @nogc @safe
{
    return clientVersion >= from ? ids : null;
}

/// ditto
uint[2][] since(ClientVersion from, uint[2][] ids) pure nothrow @nogc @safe
{
    return sinceRows!2(from, ids);
}

/// The same for a row of `width` values.
uint[width][] sinceRows(size_t width)(ClientVersion from, uint[width][] ids) pure nothrow @nogc @safe
{
    return clientVersion >= from ? ids : null;
}

unittest
{
    static assert(byVersion!(1, 2, 3) == clientVersion + 1);
    static assert(byVersion!("a", "b", "b").length == 1);
    static assert(([1u] ~ since(ClientVersion.tbc, [2u]) ~ since(ClientVersion.wotlk, [3u])).length == clientVersion + 1);
    static assert(since(ClientVersion.wotlk, [[1, 2]]).length == isWotlk);
}
