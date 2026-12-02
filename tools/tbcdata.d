/**
 * Loads a 2.4.3 client's DBC files (the extractor's output) with the 2.4.3 build's formats, and prints what it
 * found: every table read whole, its records the size the format says, and a few values to see (docs/VERSIONS.md).
 * check.sh builds and runs it, with `-version=ClientTbc`, when 2.4.3 data is there (`TBC_CLIENT_DATA`).
 *
 *     dmd -version=Have_dmangos -version=ClientTbc -Isource -i=dmangos tools/tbcdata.d -of=tbcdata && ./tbcdata DATA
 */
import std.stdio;
import dmangos.world.data.clientdata : ClientData;

int main(string[] args)
{
    import dmangos.clientversion : isTbc;

    static assert(isTbc, "build it with -version=ClientTbc");
    if (args.length != 2)
    {
        stderr.writeln("usage: tbcdata DATA_DIR");
        return 2;
    }
    auto c = ClientData.load(args[1]);
    writefln("races %s, classes %s, maps %s, areas %s, factions %s, faction templates %s", c.races.rows.length,
        c.classes.rows.length, c.maps.rows.length, c.areas.rows.length, c.factions.rows.length,
        c.factionTemplates.rows.length);
    // 2.4.3's own: the Blood Elves and the Draenei, and Outland.
    const bloodElf = c.races.lookup(10), draenei = c.races.lookup(11), outland = c.maps.lookup(530);
    if (bloodElf is null || draenei is null || outland is null || bloodElf.factionId != 1610 || draenei.factionId != 1629)
    {
        stderr.writeln("FAIL: the 2.4.3 races or Outland are not what 2.4.3's data says");
        return 1;
    }
    writefln("%s (faction %s), %s (faction %s), %s", bloodElf.name[0], bloodElf.factionId, draenei.name[0],
        draenei.factionId, outland.name[0]);
    return 0;
}
