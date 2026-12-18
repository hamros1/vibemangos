/**
 * Every client packet the session takes, with random and edge-case bodies, sent by a player in the world beside
 * NPCs and with items: none may take the process down. A client's packet may end its own session (an Exception,
 * as a malformed one does: the server disconnects that client), never the process (an Error: a bounds check, a
 * missing table key, an assertion), which ends every player's.
 */
module dmangos.world.tests.fuzztests;

version (unittest):

import std.array : join;
import std.format : format;
import std.random : uniform, Xorshift32;
import core.time : msecs;

import dmangos.world.character.inventory : ItemRecord;
import dmangos.world.character.player : CharacterData;
import dmangos.world.core.defines : equipmentSlotMainhand;
import dmangos.world.tests.testclient;

/// Fuzzes every opcode as a player, then with fewer bodies as a game master (whose commands reach more code).
unittest
{
    auto fuzz = new PacketFuzzer(AccountLevel.player, 32);
    fuzz.run();
    auto gm = new PacketFuzzer(AccountLevel.gameMaster, 12, withGuids: false);
    gm.run();
    const found = fuzz.findings.values ~ gm.findings.values;
    assert(fuzz.packets > 50_000 && fuzz.sessions > 1000 && fuzz.guids.length > 10, "the fuzzing reached too little");
    assert(found.length == 0, format!"%s places take the process down:\n%s"(found.length, found.join("\n")));
}

private final class PacketFuzzer
{
    enum uint guid = 7;
    enum string name = "Fuzzer";

    AccountLevel level;
    size_t randomBodies; /// random bodies an opcode gets, beside the edge cases
    bool withGuids;      /// bodies with the guids of the objects the client knows
    Xorshift32 random;
    MemoryWorldDatabase db;
    WorldContext context;
    CharacterData character; /// as it entered the world: each new session starts from it
    TestClient client;
    ulong[] guids;           /// the objects the client saw: itself, its items, the NPCs beside it
    string[string] findings; /// where an Error was thrown -> the first packet that did it
    size_t packets, sessions;

    this(AccountLevel level, size_t randomBodies, bool withGuids = true)
    {
        this.level = level;
        this.randomBodies = randomBodies;
        this.withGuids = withGuids;
        random = Xorshift32(20_261_218 + level);
    }

    void run()
    {
        import std.traits : EnumMembers;

        start();
        bool[uint] seen;
        foreach (op; EnumMembers!Opcode)
        {
            if (op >= numMessageTypes || op in seen)
                continue;
            seen[op] = true;
            foreach (body_; bodiesFor())
                send(op, body_);
        }
    }

private:
    /// A new world with the character in it.
    void start()
    {
        db = newDatabase();
        context = newCreationContext(db);
        client = loggedIn(context, db, guid, name, Position(-8949.95f, -132.49f, 83.53f), level, raceHuman, 0, 10,
            (ref CharacterData c) {
                enum ubyte backpack = 23;
                c.money = 100_000;
                c.items = [ItemRecord(0, equipmentSlotMainhand, 501, itemSword, 0, 0, 1),
                    ItemRecord(0, 3, 502, itemShirt, 0, 0, 1),
                    ItemRecord(0, 19, 503, itemQuiver, 0, 0, 1),
                    ItemRecord(0, backpack, 504, itemJerky, 0, 0, 5),
                    ItemRecord(0, backpack + 1, 505, itemHearthstone, 0, 0, 1),
                    ItemRecord(0, backpack + 2, 506, itemArrow, 0, 0, 200),
                    ItemRecord(0, backpack + 3, 507, itemStaff, 0, 0, 1)];
            });
        character = db.loadable[guid];
        guids = client.view.fields.keys;
        import std.algorithm.sorting : sort;
        guids.sort();
        ++sessions;
    }

    /// A new session for the character, as the client reconnects after being disconnected.
    void reenter()
    {
        if (client.session !is null)
            client.session.disconnected();
        db.loadable[guid] = character;
        client = TestClient(new WorldSession(context, "127.0.0.1"), testKey);
        authenticate(client, name.toUpperAscii);
        client.write(Opcode.CMSG_PLAYER_LOGIN, ClientPlayerLogin(guid));
        client.session.takeOutput();
        assert(client.session.state !is null, "the fuzzed character could not enter the world again");
        ++sessions;
    }

    void send(Opcode op, const(ubyte)[] body_)
    {
        if (client.session.worldState != WorldState.inWorld)
            reenter();
        ++packets;
        try
        {
            client.write(op, body_);
            client.session.takeOutput(); // (not read: the crypt goes out of step, and no reply is looked at)
            if (packets % 32 == 0)
            {
                client.session.update(50.msecs);
                context.map(0).update(50.msecs);
            }
        }
        catch (Exception e) // the server disconnects the client (`NetServer`)
        {
            client.session.disconnected();
        }
        catch (Throwable broken) // (an Error is the finding: recorded, and the world started again)
        {
            const where = format!"%s:%s"(broken.file, broken.line);
            if (where !in findings)
                findings[where] = format!"%s: %s, %s %s (%(%02x%))"(where, broken.msg, level, op, body_);
            start();
        }
    }

    /// The bodies an opcode gets: empty, zeros, all ones, the known guids with tails, random bytes, small values.
    ubyte[][] bodiesFor()
    {
        import std.bitmanip : nativeToLittleEndian;

        ubyte[][] all = [[]];
        foreach (n; [1, 2, 4, 5, 8, 9, 12, 16, 24, 40])
        {
            all ~= new ubyte[n];
            auto ones = new ubyte[n];
            ones[] = 0xFF;
            all ~= ones;
        }
        foreach (g; withGuids ? guids : null)
        {
            foreach (lead; [1, 2, 4, 8]) // a guid after slots or counts (a bag and slot, then the guid)
            {
                auto before = new ubyte[lead], after = new ubyte[uniform(0, 9, random)];
                foreach (ref b; before)
                    b = cast(ubyte) uniform(0, 30, random);
                foreach (ref b; after)
                    b = cast(ubyte) uniform(0, 30, random);
                all ~= before ~ nativeToLittleEndian(g) ~ after;
            }
            foreach (tail; [0, 1, 4, 12])
            {
                const ubyte[] head = nativeToLittleEndian(g);
                auto ones = new ubyte[tail], low = new ubyte[tail];
                ones[] = 0xFF;
                foreach (ref b; low)
                    b = cast(ubyte) uniform(0, 30, random);
                all ~= head ~ ones;
                all ~= head ~ low;
            }
        }
        foreach (i; 0 .. randomBodies)
        {
            auto bytes = new ubyte[uniform(1, 64, random)];
            const small = i % 2 == 0; // half of them low numbers: slots, indexes and counts near their limits
            foreach (ref b; bytes)
                b = cast(ubyte)(small ? uniform(0, 30, random) : uniform(0, 256, random));
            all ~= bytes;
        }
        return all;
    }
}

private string toUpperAscii(string s)
{
    import std.ascii : toUpper;
    import std.algorithm.iteration : map;
    import std.conv : to;

    return s.map!toUpper.to!string;
}
