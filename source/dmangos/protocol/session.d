/**
 * The world packets of the 1.12 client for the session: the auth handshake and the keep-alive (docs/PROTOCOL.md). Moved as they were from
 * `dmangos.world.session.packets`, which imports them publicly while the game modules still name them there.
 */
module dmangos.protocol.session;

import std.bitmanip : nativeToBigEndian, nativeToLittleEndian;
import std.exception : enforce;

import dmangos.bytes;
import dmangos.protocol.packet : ServerPacket;
import dmangos.serialization;
import dmangos.world.session.crypt : HeaderCrypt, serverHeaderLength;
import dmangos.world.session.opcodes;
import dmangos.world.session.packets; // the other groups' types, while they move

// ---------------------------------------------------------------------------
// Authentication
// ---------------------------------------------------------------------------

/// First packet on a new connection, sent in the clear.
struct ServerAuthChallenge
{
    mixin ServerPacket!(Opcode.SMSG_AUTH_CHALLENGE);
    static if (imported!"dmangos.clientversion".isWotlk)
        uint dosZeroBits = 1; /// 3.3.5a: a proof of work's zero bits, the seed, 8 words (the client's
                              /// `NetClient::HandleAuthChallenge`, baaronz/decomp; TrinityCore sends 1)
    uint serverSeed;
    static if (imported!"dmangos.clientversion".isWotlk)
        ubyte[32] dosChallenge; /// ditto: unused by the server
}

/// `CMSG_AUTH_SESSION`: the client proves it holds the session key from the login server.
struct ClientAuthSession
{
    uint build;
    uint serverId;                /// Unused by the client logic.
    @CString string account;
    static if (imported!"dmangos.clientversion".isWotlk)
        uint loginServerType;     /// 3.3.5a (the client's `RealmConnection::HandleAuthChallenge`): these four and
                                  /// the proof of work's answer
    uint clientSeed;
    static if (imported!"dmangos.clientversion".isWotlk)
    {
        uint regionId, battlegroupId, realmId;
        ulong dosResponse;
    }
    ubyte[20] digest;             /// SHA1(account, uint32 0, clientSeed, serverSeed, K)
    @Remainder ubyte[] addonData; /// uint32 uncompressed size, then zlib data; see `dmangos.world.session.addons`
}

/// `SMSG_AUTH_RESPONSE` for anything but success.
struct ServerAuthFailure
{
    mixin ServerPacket!(Opcode.SMSG_AUTH_RESPONSE);
    AuthResponse result;
}

/// `SMSG_AUTH_RESPONSE` on success, with the (unused) billing fields.
struct ServerAuthSuccess
{
    mixin ServerPacket!(Opcode.SMSG_AUTH_RESPONSE);
    AuthResponse result = AuthResponse.AUTH_OK;
    uint billingTimeRemaining;
    ubyte billingPlanFlags;
    uint billingTimeRested;
    static if (imported!"dmangos.clientversion".isTbc)
        ubyte expansion = imported!"dmangos.clientversion".expansionLevel; /// 2.4.3: the account's expansion
}

static assert(wireSize!ServerAuthSuccess == (imported!"dmangos.clientversion".isTbc ? 11 : 10));

/// `SMSG_ADDON_INFO`; the body is built by `dmangos.world.session.addons`.
struct ServerAddonInfo
{
    mixin ServerPacket!(Opcode.SMSG_ADDON_INFO);
    @Remainder ubyte[] body_;
}

// ---------------------------------------------------------------------------
// Keep-alive
// ---------------------------------------------------------------------------

/// `CMSG_PING`
struct ClientPing
{
    uint sequence;
    uint latency; /// The client's measured round trip, in milliseconds.
}

/// `SMSG_PONG`
struct ServerPong
{
    mixin ServerPacket!(Opcode.SMSG_PONG);
    uint sequence;
}

/// `SMSG_LOGOUT_RESPONSE`
struct ServerLogoutResponse
{
    mixin ServerPacket!(Opcode.SMSG_LOGOUT_RESPONSE);
    uint reason;   /// 0 = can log out
    ubyte instant; /// 1 = no 20-second countdown
}

/// `SMSG_LOGOUT_COMPLETE`: back to the character screen.
struct ServerLogoutComplete
{
    mixin ServerPacket!(Opcode.SMSG_LOGOUT_COMPLETE);
}

/// `SMSG_LOGOUT_CANCEL_ACK`
struct ServerLogoutCancelAck
{
    mixin ServerPacket!(Opcode.SMSG_LOGOUT_CANCEL_ACK);
}

/// `CMSG_REQUEST_ACCOUNT_DATA`
struct ClientRequestAccountData
{
    uint type;
}

/// `CMSG_UPDATE_ACCOUNT_DATA`: a block of the client's settings, zlib-compressed, `size` its size uncompressed.
struct ClientUpdateAccountData
{
    uint type;
    static if (imported!"dmangos.clientversion".isWotlk)
        uint time; /// 3.3.5a: when the client saved them
    uint size;
    @Remainder ubyte[] data;
}
