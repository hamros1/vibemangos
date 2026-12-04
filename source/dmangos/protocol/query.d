/**
 * The 1.12 client's queries and their answers: names, items, creatures, game objects, the time, the time played (docs/PROTOCOL.md).
 */
module dmangos.protocol.query;

import std.bitmanip : nativeToBigEndian, nativeToLittleEndian;
import std.exception : enforce;

import dmangos.bytes;
import dmangos.protocol.packet : Packet, ServerPacket;
import dmangos.serialization;
import dmangos.world.session.opcodes;
import dmangos.world.session.packets; // the other groups' types

/// `CMSG_NAME_QUERY`
struct ClientNameQuery
{
    ulong guid;
}

/// `SMSG_NAME_QUERY_RESPONSE`
struct ServerNameQueryResponse
{
    mixin ServerPacket!(Opcode.SMSG_NAME_QUERY_RESPONSE);
    static if (imported!"dmangos.clientversion".isWotlk)
    {
        // 3.3.5a: the guid packed, then whether it was found (0), then the rest with race, gender and class a byte
        // each (TrinityCore 3.3.5's `QueryPlayerNameResponse`; the client named the player unknown otherwise)
        @PackedGuid ulong guid;
        ubyte unknown;
        @CString string name;
        @CString string realm;
        ubyte race;
        ubyte gender;
        ubyte classId;
    }
    else
    {
        ulong guid;
        @CString string name;
        @CString string realm; /// empty: this realm
        uint race;
        uint gender;
        uint classId;
    }
    static if (imported!"dmangos.clientversion".isTbc)
        ubyte declined; /// 2.4.3: whether five declined forms of the name follow (none here)

    /// The player `guid`, its name, realm (empty: this realm), race, gender and class.
    this(ulong guid, string name, string realm, uint race, uint gender, uint classId)
    {
        this.guid = guid;
        this.name = name;
        this.realm = realm;
        this.race = cast(typeof(this.race)) race;
        this.gender = cast(typeof(this.gender)) gender;
        this.classId = cast(typeof(this.classId)) classId;
    }
}

/// `CMSG_ITEM_QUERY_SINGLE`
struct ClientItemQuerySingle
{
    uint entry;
    static if (!imported!"dmangos.clientversion".isTbc)
        ulong guid; /// (1.12's: 2.4.3 asks by the entry alone)
}

/// `SMSG_ITEM_QUERY_SINGLE_RESPONSE`; the body is built by `dmangos.world.session.queries`.
struct ServerItemQueryResponse
{
    mixin ServerPacket!(Opcode.SMSG_ITEM_QUERY_SINGLE_RESPONSE);
    @Remainder ubyte[] body_;
}

/// `CMSG_CREATURE_QUERY`, `CMSG_GAMEOBJECT_QUERY`
struct ClientObjectQuery
{
    uint entry;
    ulong guid;
}

/// `SMSG_CREATURE_QUERY_RESPONSE`, built by `queries.creatureQueryResponse`.
struct ServerCreatureQueryResponse
{
    mixin ServerPacket!(Opcode.SMSG_CREATURE_QUERY_RESPONSE);
    @Remainder ubyte[] body_;
}

/// `SMSG_GAMEOBJECT_QUERY_RESPONSE`, built by `queries.gameObjectQueryResponse`.
struct ServerGameObjectQueryResponse
{
    mixin ServerPacket!(Opcode.SMSG_GAMEOBJECT_QUERY_RESPONSE);
    @Remainder ubyte[] body_;
}

/// `SMSG_QUERY_TIME_RESPONSE`
struct ServerQueryTimeResponse
{
    mixin ServerPacket!(Opcode.SMSG_QUERY_TIME_RESPONSE);
    uint unixTime;
    static if (imported!"dmangos.clientversion".isWotlk)
        uint secondsToDailyReset; /// (the client's `Packet_SMSG_QUERY_TIME_RESPONSE`)
}

/// `SMSG_PLAYED_TIME`
struct ServerPlayedTime
{
    mixin ServerPacket!(Opcode.SMSG_PLAYED_TIME);
    uint total;
    uint level;
    static if (imported!"dmangos.clientversion".isWotlk)
        ubyte show; /// the request's: whether the client prints it (`Packet_SMSG_PLAYED_TIME`)
}

/// 3.3.5a's `CMSG_PLAYED_TIME`
struct ClientPlayedTime
{
    ubyte show;
}

/// `SMSG_PAGE_TEXT_QUERY_RESPONSE`: page `page`'s text and the page after it (0: the last).
Packet pageTextQueryResponse(uint page, string text, uint next)
{
    ByteWriter w;
    w.put(page);
    w.putCString(text);
    w.put(next);
    return Packet(Opcode.SMSG_PAGE_TEXT_QUERY_RESPONSE, w.data);
}

/// `SMSG_ITEM_NAME_QUERY_RESPONSE`: item `entry`'s name and inventory type.
Packet itemNameQueryResponse(uint entry, string name, uint inventoryType)
{
    ByteWriter w;
    w.put(entry);
    w.putCString(name);
    w.put(inventoryType);
    return Packet(Opcode.SMSG_ITEM_NAME_QUERY_RESPONSE, w.data);
}

/// `CMSG_ITEM_NAME_QUERY`
struct ClientItemNameQuery
{
    uint entry;
}

/// `CMSG_PAGE_TEXT_QUERY`: a page of a book or a plaque, and those after it.
struct ClientPageTextQuery
{
    uint page;
}
