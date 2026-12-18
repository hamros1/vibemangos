/**
 * Loads a 2.4.3 client's DBC files (the extractor's output) with the 2.4.3 build's formats, and prints what it
 * found: every table read whole, its records the size the format says, and a few values to see (docs/VERSIONS.md).
 * check.sh builds and runs it, with `-version=ClientTbc`, when 2.4.3 data is there (`TBC_CLIENT_DATA`); and with
 * `-version=ClientWotlk` on a 3.3.5a client's (`WOTLK_CLIENT_DATA`), which has the same races, factions and Outland.
 *
 *     tbcdata DATA_DIR [--rules MYSQL_LIBRARY CONNECTION]
 */
import std.stdio;
import std.typecons : Yes;
import dmangos.world.data.clientdata : ClientData;

int main(string[] args)
{
    import dmangos.clientversion : isTbc;

    static assert(isTbc, "build it with -version=ClientTbc");
    version (ClientTbc)
        if (args.length == 3 && args[2] == "--list-rules") // the dungeons `--rules` knows, a line each
        {
            import std.algorithm.sorting : sort;

            foreach (name; dungeonChecks.keys.sort)
                writeln(name);
            return 0;
        }
    version (ClientTbc) const rules = args.length >= 5 && args[2] == "--rules";
    else enum rules = false;
    if (args.length != 2 && !rules)
    {
        stderr.writeln("usage: tbcdata DATA_DIR [--list-rules | --rules MYSQL_LIBRARY CONNECTION [DUNGEON ...]]");
        version (ClientTbc) stderr.writeln("dungeons: ", dungeonChecks.keys);
        return 2;
    }
    auto client = ClientData.load(args[1]);
    version (ClientTbc)
        if (rules) // (the client data's own checks are the plain run's)
            return checkRules(client, args[3], args[4], args[5 .. $]);
    return checkClient(client);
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
    static if (!imported!"dmangos.clientversion".isWotlk)
        checkShieldCoefficients(c, spells, casts);
    return 0;
}

version (ClientTbc)
private void checkShieldCoefficients(const ClientData client,
    const imported!"dmangos.world.spells".SpellRow[uint] spells,
    const imported!"dmangos.world.spells".SpellCastRow[uint] casts)
{
    import dmangos.world.spells.casting : bonusCoefficient;
    import std.math : abs;

    foreach (id, expected; [25218u: 0.3f, 33405u: 0.3f, 27128u: 0.3f, 32796u: 0.3f, 28610u: 0.3f,
            27131u: 0.56f, 32594u: 0.286f, 974u: 0.26557f, 379u: 0.0f])
    {
        auto spell = spells[id].toInfo();
        spell.casting = casts[id].toInfo();
        assert(abs(bonusCoefficient(spell, 0, client, 70) - expected) < 0.0001f);
    }
}

/// Recompute a player's sheet through its normal stat refresh, with this client's actual talent records.
private void checkSpellBonusFields(const ClientData client, const imported!"dmangos.world.spells".SpellRow[uint] spells,
    const imported!"dmangos.world.spells".SpellCastRow[uint] casts)
{
    import dmangos.world.character.player : CharacterData, PlayerState;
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
    auto player = new PlayerState(character, abilities, world, client, () => 1u);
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
        player.auras.list ~= makeAura(spell, player.guid, character.level, -1, Yes.positive, amounts);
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
{
    import dmangos.world.data.clientdata : ClientData;
    import dmangos.world.data.worlddata : WorldData;

    /// The 2.4.3 dungeons' encounter checks on the real data, by the name `--rules` takes (each may run in a process
    /// of its own: tools/harness/check.sh runs them side by side).
    private immutable void function(WorldData, ClientData)[string] dungeonChecks;

    shared static this()
    {
        import dmangos.world.tests.realrules_ramparts : checkRamparts;
        import dmangos.world.tests.realrules_bloodfurnace : checkBloodFurnace;
        import dmangos.world.tests.realrules_shatteredhalls : checkShatteredHalls;
        import dmangos.world.tests.realrules_steamvault : checkSteamvault;
        import dmangos.world.tests.realrules_underbog : checkUnderbog;
        import dmangos.world.tests.realrules_slavepens : checkSlavePens;
        import dmangos.world.tests.realrules_manatombs : checkManaTombs;
        import dmangos.world.tests.realrules_auchenai : checkAuchenai;
        import dmangos.world.tests.realrules_sethekk : checkSethekk;
        import dmangos.world.tests.realrules_shadowlabyrinth : checkShadowLabyrinth;
        import dmangos.world.tests.realrules_classicchanges : checkClassicChanges;
        import dmangos.world.tests.realrules_classspells : checkClassSpells;
        import dmangos.world.tests.realrules_karazhan : checkKarazhan;
        import dmangos.world.tests.realrules_gruulslair : checkGruulsLair;
        import dmangos.world.tests.realrules_magtheridonslair : checkMagtheridonsLair;
        import dmangos.world.tests.realrules_serpentshrine : checkSerpentshrine;
        import dmangos.world.tests.realrules_theeye : checkTheEye;
        import dmangos.world.tests.realrules_blacktemple : checkBlackTemple;
        import dmangos.world.tests.realrules_hyjal : checkHyjal;
        import dmangos.world.tests.realrules_zulaman : checkZulAman;
        import dmangos.world.tests.realrules_sunwell : checkSunwell;
        import dmangos.world.tests.realrules_botanica : checkBotanica;
        import dmangos.world.tests.realrules_magistersterrace : checkMagistersTerrace;
        import dmangos.world.tests.realrules_outland : checkOutland;
        import dmangos.world.tests.realrules_netherstorm : checkNetherstorm;
        import dmangos.world.tests.realrules_bem : checkBem;
        import dmangos.world.tests.realrules_smv : checkShadowmoon;
        import dmangos.world.tests.realrules_outlandrest : checkOutlandRest;
        import dmangos.world.tests.realrules_dungeons1 : checkDungeons1;
        import dmangos.world.tests.realrules_dungeons2 : checkDungeons2;
        import dmangos.world.tests.realrules_worldB : checkWorldB;
        import dmangos.world.tests.realrules_worldA : checkWorldA;
        import dmangos.world.tests.realrules_chess : checkChess;
        import dmangos.world.tests.realrules_events : checkEvents;
        import dmangos.world.tests.realrules_horseman : checkHorseman;
        import dmangos.world.tests.realrules_strat5 : checkStrat5;
        import dmangos.world.tests.realrules_sunsreach : checkSunsReach;
        import dmangos.world.tests.realrules_hooksA : checkHooksA;
        import dmangos.world.tests.realrules_hooksB : checkHooksB;

        dungeonChecks = [
            "ramparts": &checkRamparts, "bloodfurnace": &checkBloodFurnace, "shatteredhalls": &checkShatteredHalls,
            "slavepens": &checkSlavePens, "underbog": &checkUnderbog, "steamvault": &checkSteamvault,
            "manatombs": &checkManaTombs, "auchenai": &checkAuchenai, "sethekk": &checkSethekk,
            "shadowlabyrinth": &checkShadowLabyrinth, "classicchanges": &checkClassicChanges,
            "classspells": &checkClassSpells,
            "karazhan": &checkKarazhan, "gruulslair": &checkGruulsLair,
            "magtheridonslair": &checkMagtheridonsLair, "serpentshrine": &checkSerpentshrine,
            "theeye": &checkTheEye, "blacktemple": &checkBlackTemple, "hyjal": &checkHyjal,
            "zulaman": &checkZulAman,
            "sunwell": &checkSunwell,
            "botanica": &checkBotanica, "magistersterrace": &checkMagistersTerrace,
            "outland": &checkOutland,
            "netherstorm": &checkNetherstorm,
            "bem": &checkBem,
            "smv": &checkShadowmoon,
            "outlandrest": &checkOutlandRest,
            "dungeons1": &checkDungeons1,
            "dungeons2": &checkDungeons2,
            "worldB": &checkWorldB,
            "worldA": &checkWorldA,
            "chess": &checkChess,
            "events": &checkEvents,
            "horseman": &checkHorseman,
            "strat5": &checkStrat5,
            "sunsreach": &checkSunsReach,
            "hooksA": &checkHooksA,
            "hooksB": &checkHooksB,
        ];
    }

    /// The encounter checks of `names` (none: every dungeon's) on the world database at `connection`; 2 for a name
    /// none has.
    private int checkRules(ClientData client, string library, string connection, string[] names)
    {
        import dmangos.mysql : ConnectionInfo, MySqlConnection;
        import dmangos.world.data.database.schema : requireWorldSchema;
        import std.algorithm.sorting : sort;
        import std.stdio : stderr, writeln;

        if (!names.length)
            names = dungeonChecks.keys.sort.release;
        foreach (name; names)
            if (name !in dungeonChecks)
            {
                stderr.writeln("no 2.4.3 encounter checks named ", name, "; there are ", dungeonChecks.keys);
                return 2;
            }
        auto sql = new MySqlConnection(ConnectionInfo.parse(connection), library);
        scope (exit) sql.close();
        requireWorldSchema(sql);
        auto data = WorldData.load(sql, client, 23819);
        foreach (name; names)
        {
            dungeonChecks[name](data, client);
            writeln(name, ": passed");
        }
        return 0;
    }
}
