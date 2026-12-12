/**
 * WoW Forever's world rules beside its classes'.
 *
 * World buffs fall off on entering a raid: "They will still fall off when entering raid instances" (Blizzard's WoW
 * Forever hotfixes, 2026-11-23). Which: the buffs whose Forever tooltip says "No effect while in a raid instance"
 * (Forever's client data, build 1.60.1.70862, as read by Kami Labs, 2026-11-10; Blizzard lists none): Rallying Cry
 * of the Dragonslayer, Warchief's Blessing, Songflower Serenade, Dire Maul's three tribute buffs and Sayge's eight
 * fortunes. Spirit of Zandalar's tooltip has no such line, so it stays. The tooltip says suppressed; the hotfix says
 * they fall off, and nothing gives them back on leaving: the hotfix's is built.
 *
 * Dwarves may no longer declare war on the Wildhammer Clan (Blizzard's WoW Forever hotfixes, 2026-11-25: "Dwarves can
 * no longer go to war with the Wildhammer Clan"): 1.12's `Faction.dbc` forces peace with it for the other Alliance
 * races and the Horde, not for dwarves. (The same note's Kirin Tor is not in 1.12.)
 *
 * A paladin's or warlock's class mount comes with the riding skill (the hotfixes, 2026-11-09: "completing Summon
 * Felsteed grants the riding skill"; 2026-11-25: Journeyman Riding with the epic mounts' quests; 2026-12-08:
 * Apprentice with the level 40 mount, and "mounting the class mount" gives it to one who lacks it): here, a class
 * mount's aura landing teaches it, which covers characters who had their mount before.
 */
module dmangos.world.spells.foreverworld;

import dmangos.world.data.clientdata : ClientData;
import dmangos.world.spells.foreverrules : isForever;

/// The world buffs a raid takes (1.12's ids, each checked in its `Spell.dbc`).
immutable uint[] raidTakenWorldBuffs = [
    22_888, // Rallying Cry of the Dragonslayer
    16_609, // Warchief's Blessing
    15_366, // Songflower Serenade
    22_817, // Fengus' Ferocity
    22_818, // Mol'dar's Moxie
    22_820, // Slip'kik's Savvy
    23_735, 23_736, 23_737, 23_738, // Sayge's Dark Fortunes of Strength, Agility, Stamina, Spirit
    23_766, 23_767, 23_768, 23_769, // ... of Intelligence, Armor, Damage, Resistance
];

/// The world buffs entering map `mapId` takes on `client`'s realm: on a Forever realm, a raid's; else none.
const(uint)[] worldBuffsTakenEntering(const ClientData client, uint mapId)
{
    if (!isForever(client))
        return null;
    const map = client.maps.lookup(mapId);
    return map !is null && map.isRaid ? raidTakenWorldBuffs : null;
}

/// Into Molten Core on a Forever realm: Rallying Cry falls off, another buff stays; on 1.12's own realm, none does.
/// The riding a Forever realm teaches with class mount `spell` (1.12's Riding, skill 762): Apprentice (33388) with
/// Felsteed and Warhorse, Journeyman (33391) too with Dreadsteed and Charger.
const(uint)[] ridingWithMount(const ClientData client, uint spell)
{
    enum uint apprentice = 33_388, journeyman = 33_391;
    static immutable uint[] first = [apprentice], both = [apprentice, journeyman];
    if (!isForever(client))
        return null;
    switch (spell)
    {
    case 5784, 13_819: // Summon Felsteed, Summon Warhorse
        return first;
    case 23_161, 23_214: // Summon Dreadsteed, Summon Charger
        return both;
    default:
        return null;
    }
}

/// Whether a Forever realm forces peace with `faction` on a character of `raceMask` (beside `Faction.dbc`'s).
bool foreverForcesPeace(const ClientData client, uint faction, uint raceMask)
{
    enum uint wildhammerClan = 471, dwarves = 1 << 2;
    return isForever(client) && faction == wildhammerClan && (raceMask & dwarves) != 0;
}

unittest
{
    import std.typecons : No, Yes;
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.spells.auras : makeAura;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    static assert(raidTakenWorldBuffs.length == 14);
    bool keptInto(bool forever, uint buff)
    {
        auto db = newDatabase();
        auto context = newCreationContext(db);
        context.config.instanceIgnoreRaid = true; // (no raid group needed)
        if (forever)
            context.editClientData.foreverIds[1] = 1; // a Forever realm's data
        context.worldData.spells.byId[buff] = testSpell(buff, 6, 1, 1);
        auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.player,
            raceHuman, mapEasternKingdoms, 60);
        anduin.read();
        auto me = cast(PlayerState) anduin.session.state;
        bool isNew;
        me.auras.apply(makeAura(context.worldData.spells.spell(buff), me.guid, 60, 7_200_000, Yes.positive, [1, 0, 0]),
            me.values, isNew);
        assert(me.auras.find(buff) !is null);
        assert(anduin.session.character.travel.commandTeleport(mapMoltenCore, Position(1, 1, 1)));
        anduin.write(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
        assert(anduin.session.character.map.id == mapMoltenCore);
        return me.auras.find(buff) !is null;
    }

    enum uint rallyingCry = 22_888, spiritOfZandalar = 24_425;
    assert(!keptInto(forever: true, rallyingCry), "it falls off");
    assert(keptInto(forever: true, spiritOfZandalar), "not one of them");
    assert(keptInto(forever: false, rallyingCry), "1.12's own realm keeps it");
}

/// A dwarf may not declare war on the Wildhammer Clan on a Forever realm; on 1.12's own realm, it may.
unittest
{
    import dmangos.dbc : buildDbc;
    import dmangos.world.character.reputation : Reputation;
    import dmangos.world.data.clientdata : factionFormat;

    bool mayDeclareWar(bool forever)
    {
        auto row = new uint[factionFormat.length];
        row[0] = 471; // the Wildhammer Clan
        row[1] = 0;   // its list id
        row[2] = 1 << 2; // dwarves: no flags of 1.12's
        auto client = new ClientData;
        client.factions = typeof(client.factions).parse(buildDbc(factionFormat, [row]), "Faction.dbc");
        if (forever)
            client.foreverIds[1] = 1;
        return new Reputation(client, 1 << 2, 1).mayToggleAtWar(0, on: true, inCombat: false);
    }

    assert(!mayDeclareWar(forever: true), "peace forced");
    assert(mayDeclareWar(forever: false), "1.12's own");
}

/// A paladin's Warhorse on a Forever realm teaches Apprentice Riding; on 1.12's own realm, nothing.
unittest
{
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.spells.auras : AuraType;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    enum uint warhorse = 13_819, apprentice = 33_388;
    bool ridingAfterMount(bool forever)
    {
        auto db = newDatabase();
        auto context = newCreationContext(db);
        if (forever)
            context.editClientData.foreverIds[1] = 1;
        auto mount = testSpell(warhorse, 6, 1, 1); // an aura on the caster
        mount.casting.applyAuraName[0] = AuraType.mounted;
        mount.miscValue[0] = 14_565;
        context.worldData.spells.byId[warhorse] = mount;
        context.worldData.spells.byId[apprentice] = testSpell(apprentice, 0, 1, 1);
        auto uther = loggedIn(context, db, 7, "Uther", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.player,
            raceHuman, mapEasternKingdoms, 40);
        uther.read();
        auto me = uther.session.character;
        me.classRules.castCustom(warhorse, me.state.guid);
        assert((cast(PlayerState) me.state).auras.find(warhorse) !is null, "mounted");
        return me.state.knowsSpell(apprentice);
    }

    assert(ridingAfterMount(forever: true), "taught with the mount");
    assert(!ridingAfterMount(forever: false), "1.12's own");
    assert(ridingWithMount(null, 23_214) is null);
}
