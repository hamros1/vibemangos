/**
 * Loads a 2.4.3 client's DBC files (the extractor's output) with the 2.4.3 build's formats, and prints what it
 * found: every table read whole, its records the size the format says, and a few values to see (docs/VERSIONS.md).
 * check.sh builds and runs it, with `-version=ClientTbc`, when 2.4.3 data is there (`TBC_CLIENT_DATA`); and with
 * `-version=ClientWotlk` on a 3.3.5a client's (`WOTLK_CLIENT_DATA`), which has the same races, factions and Outland.
 *
 *     tbcdata DATA_DIR [--rules MYSQL_LIBRARY CONNECTION]
 */
import std.stdio;
import dmangos.world.data.clientdata : ClientData;

int main(string[] args)
{
    import dmangos.clientversion : isTbc;

    static assert(isTbc, "build it with -version=ClientTbc");
    version (ClientTbc) const rules = args.length == 5 && args[2] == "--rules";
    else enum rules = false;
    if (args.length != 2 && !rules)
    {
        stderr.writeln("usage: tbcdata DATA_DIR [--rules MYSQL_LIBRARY CONNECTION]");
        return 2;
    }
    auto client = ClientData.load(args[1]);
    const result = checkClient(client);
    if (result != 0) return result;
    version (ClientTbc)
        if (rules) checkRules(client, args[3], args[4]);
    return 0;
}

private int checkClient(ClientData c)
{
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
    checkSpellBonusFields(c, spells, casts);
    return 0;
}

/// Recompute a player's sheet through its normal stat refresh, with this client's actual talent records.
private void checkSpellBonusFields(const ClientData client, const imported!"dmangos.world.spells".SpellRow[uint] spells,
    const imported!"dmangos.world.spells".SpellCastRow[uint] casts)
{
    import dmangos.world.character.player : CharacterData, Player;
    import dmangos.world.character.playercreate : KnownAbilities;
    import dmangos.world.core.defines : PlayerClass;
    import dmangos.world.data.worlddata : LevelStats, PlayerInfo, WorldData;
    import dmangos.world.objects.updatefields;
    import dmangos.world.spells : SpellInfo;
    import dmangos.world.spells.auras : makeAura;

    auto world = new WorldData;
    CharacterData character;
    character.guid = 1;
    character.race = 1;
    character.classId = PlayerClass.priest;
    character.level = 70;
    const key = WorldData.raceClassKey(character.race, character.classId);
    PlayerInfo info;
    info.levelStats = [LevelStats([210, 10, 10, 100, 200])];
    world.playerInfo[key] = info;
    KnownAbilities abilities;
    auto player = new Player(character, abilities, world, client, () => 1u);
    uint[] talents = [14901, 33589, 30812, 7844]; // Spiritual Guidance, Lunar Guidance, Mental Quickness, Fire Power
    static if (imported!"dmangos.clientversion".isWotlk)
        talents ~= 47262; // Kindling Soul: 10% of spirit for fire and shadow
    foreach (id; talents)
    {
        auto spell = new SpellInfo;
        *spell = spells[id].toInfo();
        spell.casting = casts[id].toInfo();
        int[3] amounts;
        foreach (i; 0 .. 3)
            amounts[i] = spell.basePoints[i] + 1; // these effects have one-sided dice
        player.auras.list ~= makeAura(spell, player.guid, character.level, -1, true, amounts);
    }
    const intellectPercent = spells[33589].toInfo().basePoints[0] + 1;
    void check(int total, int spirit)
    {
        foreach (school; 1 .. 7)
        {
            int damage = total + (school == 2 ? 10 : 0); // Fire Power
            static if (imported!"dmangos.clientversion".isWotlk)
                if (school == 2 || school == 5)
                    damage += spirit / 10;
            assert(player.values.get!PLAYER_FIELD_MOD_DAMAGE_DONE_POS(school) == damage, "spell damage on the sheet");
        }
        assert(player.values.get!PLAYER_FIELD_MOD_HEALING_DONE_POS == total, "healing on the sheet");
    }

    player.refreshEquipmentStats(world);
    check(10 + intellectPercent + 20, 200); // 5% of 200 spirit, 8% (Wrath 4%) of 100 intellect, 10% of 200 AP
    world.playerInfo[key].levelStats[0] = LevelStats([110, 10, 10, 200, 100]);
    player.refreshEquipmentStats(world);
    check(5 + 2 * intellectPercent + 10, 100);
}

version (ClientTbc)
private void checkRules(ClientData client, string library, string connection)
{
    import dmangos.mysql : ConnectionInfo, MySqlConnection;
    import dmangos.world.data.worlddata : WorldData;
    import dmangos.world.tests.realrules_ramparts : checkRamparts;
    import dmangos.world.tests.realrules_bloodfurnace : checkBloodFurnace;
    import dmangos.world.tests.realrules_shatteredhalls : checkShatteredHalls;
    import dmangos.world.tests.realrules_steamvault : checkSteamvault;
    import dmangos.world.tests.realrules_underbog : checkUnderbog;
    import dmangos.world.tests.realrules_slavepens : checkSlavePens;

    auto sql = new MySqlConnection(ConnectionInfo.parse(connection), library);
    scope (exit) sql.close();
    auto data = WorldData.load(sql, client, 23819);
    checkSlavePens(data, client);
    checkUnderbog(data, client);
    checkSteamvault(data, client);
    checkShatteredHalls(data, client);
    checkBloodFurnace(data, client);
    checkRamparts(data, client);
}
