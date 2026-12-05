/**
 * Loads a 2.4.3 client's DBC files (the extractor's output) with the 2.4.3 build's formats, and prints what it
 * found: every table read whole, its records the size the format says, and a few values to see (docs/VERSIONS.md).
 * check.sh builds and runs it, with `-version=ClientTbc`, when 2.4.3 data is there (`TBC_CLIENT_DATA`); and with
 * `-version=ClientWotlk` on a 3.3.5a client's (`WOTLK_CLIENT_DATA`), which has the same races, factions and Outland.
 *
 *     dmd -version=Have_dmangos -version=ClientTbc -Isource -i=dmangos tools/tbcdata.d thirdparty/build/libdmnav.a -L-lstdc++ -of=tbcdata && ./tbcdata DATA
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

    // The spells, as the 2.4.3 build reads them: every record of Spell.dbc through the same rows.
    import std.file : read;
    import std.path : buildPath;
    import dmangos.world.spells : SpellCastRow, SpellRow, spellCastQuery, spellQuery;
    import dmangos.world.spells.tbcspells : spellDbcRows;

    const dbc = cast(const(ubyte)[]) read(buildPath(c.directory, "Spell.dbc"));
    SpellRow[uint] spells;
    foreach (row; spellDbcRows(dbc, spellQuery))
    {
        const s = row.as!SpellRow;
        spells[s.id] = s;
    }
    SpellCastRow[uint] casts;
    foreach (row; spellDbcRows(dbc, spellCastQuery))
    {
        const s = row.as!SpellCastRow;
        casts[s.id] = s;
    }
    // Fireball (133): fire (school 2), a missile; Blood Elf's Arcane Torrent (28730), 2.4.3's own.
    const fireball = 133 in casts, torrent = 28730 in casts;
    if (fireball is null || torrent is null || fireball.school != 2)
    {
        stderr.writeln("FAIL: Spell.dbc's spells are not what 2.4.3's data says");
        return 1;
    }
    writefln("%s spells; %s: school %s, speed %s; %s", spells.length, fireball.name, fireball.school, fireball.speed,
        torrent.name);
    static if (!imported!"dmangos.clientversion".isWotlk)
    {
        import dmangos.world.character.stats : ChanceInputs, meleeChances;
        import dmangos.world.spells.auras : AuraType;

        // Block Value 23 and rank 3 Shield Specialization in the 2.4.3 Spell.dbc.
        assert(casts[22852].toInfo().applyAuraName[0] == AuraType.modShieldBlockvalue);
        assert(casts[20150].toInfo().applyAuraName[0] == AuraType.modShieldBlockvaluePct);
        ChanceInputs input;
        input.classId = 2;
        input.level = 70;
        input.strength = 400;
        input.shieldBlock = 40;
        input.flatBlock = spells[22852].toInfo().simpleValue(0);
        input.shieldBlockPercent = 1 + spells[20150].toInfo().simpleValue(0) / 100.0f;
        assert(meleeChances(input).shieldBlock == 107, "(40 shield + 23 flat + 20 from strength) at 130%");
    }
    return 0;
}
