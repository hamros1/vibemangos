/**
 * The client version a build serves (docs/VERSIONS.md, "How a version is chosen"): one build per version. The
 * `worldserver-tbc` build configuration defines the version identifier `ClientTbc`, and serves the 2.4.3 client;
 * every other build serves 1.12. Where the two differ, the code asks `isTbc` at compile time (`static if`), so each
 * build's packets and fields stay constants.
 */
module dmangos.clientversion;

/// The client versions there are.
enum ClientVersion
{
    classic, /// 1.12.1, build 5875
    tbc,     /// 2.4.3, build 8606
}

version (ClientTbc)
    enum ClientVersion clientVersion = ClientVersion.tbc; /// this build's
else
    enum ClientVersion clientVersion = ClientVersion.classic; /// ditto

/// Whether this build serves 2.4.3.
enum bool isTbc = clientVersion == ClientVersion.tbc;

/// The expansion this build's accounts play (`SMSG_AUTH_RESPONSE` in 2.4.3): 0 none, 1 The Burning Crusade.
enum ubyte expansionLevel = isTbc ? 1 : 0;
