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
