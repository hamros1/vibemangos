/**
 * What a part of the world runs on and does not own: the world's data and the client's, its settings, its time,
 * its node and its database. `WorldContext` implements it; a part (a `Character`'s `Mailbox`, ...) takes it in its
 * constructor, with the few services it uses beside it, instead of the whole context (docs/ARCHITECTURE.md,
 * "Dependencies"). Each accessor reads the context's current one: a test's clock, a reloaded configuration and
 * a fenced database are seen at once.
 */
module dmangos.world.core.worldenvironment;

import core.time : MonoTime;
import std.random : Random;

import dmangos.world.data.clientdata : ClientData;
import dmangos.world.core.config : WorldConfig;
import dmangos.world.data.database : WorldDatabase;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.spells : SpellInfo;

/// See the module documentation.
interface WorldEnvironment
{
    /// The client's data (the DBC files).
    const(ClientData) clientData() const;

    /// The world database's content, as loaded.
    WorldData worldData();
    const(WorldData) worldData() const; /// ditto

    /// The configuration.
    ref const(WorldConfig) settings() const;

    /// The time now (a test's own clock when it sets one).
    MonoTime now() const;

    /// The time now, in Unix seconds.
    long unixTime();

    /// Milliseconds on the server's clock, as movement packets carry them.
    uint serverTime();

    /// This node's id in the cluster (1 standalone).
    ushort node() const;

    /// Whether this node may write now (its lease holds: docs/CLUSTER.md).
    bool canWrite();

    /// Waits for this node's writes to reach its database; false if one was refused or they do not get through soon.
    bool settleWrites();

    /// A spell of the world's data, or null.
    const(SpellInfo)* spellInfo(uint id);

    /// The world and character database (the fenced one once a lease is lost).
    WorldDatabase worldDatabase();

    /// The world's random generator, for what happens off a map (on one: `Map.random`); a test may seed it.
    ref Random random();
}
