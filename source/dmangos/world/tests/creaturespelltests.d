/**
 * A creature's spells in the world: its summons (a wild summon's two beside it), its knockback on a player, its drain
 * of a player's power.
 */
module dmangos.world.tests.creaturespelltests;

version (unittest):

import dmangos.world.spells.ids;

/// A creature's summons (a wild summon's two beside it), its knockback on a player, its drain of a player's power.
unittest
{
    import core.time : MonoTime, msecs;
    import std.algorithm.searching : canFind;
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : factionTemplateFormat, spellRangeFormat;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.core.map : MapObject;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.session.opcodes;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    import dmangos.bytes : bits = floatBits;
    context.editClientData.spellRanges = typeof(context.editClientData.spellRanges).parse(buildDbc(spellRangeFormat,
        [[1u, bits(0), bits(30), 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]]), "SpellRange.dbc");
    enum uint call = 95301, shove = 95302, drain = 95303;
    with (context.worldData.spells)
    {
        byId[call] = testSpell(call, SpellEffect.summonWild, ImplicitTarget.caster, 2);
        byId.edit(call).miscValue[0] = creatureTrainer;
        byId.edit(call).casting.dmgClass = DamageClass.none;
        byId[shove] = testSpell(shove, SpellEffect.knockBack, ImplicitTarget.enemy, 50);
        byId.edit(shove).miscValue[0] = 100;
        byId.edit(shove).casting.dmgClass = DamageClass.none;
        byId[drain] = testSpell(drain, SpellEffect.powerDrain, ImplicitTarget.enemy, 50);
        byId.edit(drain).miscValue[0] = 1; // rage
        byId.edit(drain).casting.dmgClass = DamageClass.none;
    }
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
    anduin.read();
    auto map = context.map(0);
    auto keeper = cast(Creature) map.findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
    enum uint players = 1, monsters = 8;
    const humans = anduin.session.state.values.factionTemplate;
    context.editClientData.factionTemplates = typeof(context.editClientData.factionTemplates).parse(buildDbc(factionTemplateFormat,
        [[humans, 1, 0, players | 2, 2, monsters, 0, 0, 0, 0, 0, 0, 0, 0], [14u, 14, 0, monsters, 0, players, 0, 0, 0,
        0, 0, 0, 0, 0]]), "FactionTemplate.dbc");
    keeper.factionTemplate = context.clientData.factionTemplates.lookup(14);
    const me = anduin.session.state;

    size_t trainers()
    {
        size_t n;
        map.forEachObject((MapObject o) {
            if (auto c = cast(Creature) o)
                if (c.template_.entry == creatureTrainer)
                    ++n;
        });
        return n;
    }

    import dmangos.world.session.packets : ClientGuid;

    anduin.write(Opcode.CMSG_ATTACKSWING, ClientGuid(keeper.guid)); // it fights, and knows its map
    now += 50.msecs;
    anduin.session.update(50.msecs);
    map.update(50.msecs);
    anduin.read();
    const before = trainers();
    assert(keeper.ai.castSpell(context.worldData.spells.spell(call), keeper.guid, 0));
    assert(trainers() == before + 2, "two summoned beside it");

    assert(keeper.ai.castSpell(context.worldData.spells.spell(shove), me.guid, 0));
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_MOVE_KNOCK_BACK), "thrown");

    alias Power = imported!"dmangos.world.core.defines".Power;
    anduin.session.character.state.modifyPower(Power.rage, 200);
    const rage = me.values.power(Power.rage);
    assert(rage >= 50);
    assert(keeper.ai.castSpell(context.worldData.spells.spell(drain), me.guid, 0));
    assert(me.values.power(Power.rage) == rage - 50, "50 of its rage drained");
}
