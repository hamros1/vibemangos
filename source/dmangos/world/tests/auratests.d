/// Tests of a player's and a creature's auras (`dmangos.world.spells.aurahandlers`) that go through the world.
module dmangos.world.tests.auratests;

import std.typecons : Yes;

version (unittest):

import dmangos.world.objects.movement : Position;

/// A root with `SPELL_ATTR_HEARTBEAT_RESIST` on a creature keeps its chance to break, and breaks at a heartbeat.
unittest
{
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.spells.casting : spellAttrHeartbeatResist, SpellTargets, TargetFlags;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.spells.ids : AuraType, SpellEffect;
    import dmangos.world.tests.testclient;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    enum uint roots = 91_701;
    context.editClientData.spellDurations = typeof(context.editClientData.spellDurations).parse(imported!"dmangos.dbc".buildDbc(
        imported!"dmangos.world.data.clientdata".spellDurationFormat, [[6u, 8000, 0, 8000]]), "SpellDuration.dbc");
    context.worldData.spells.byId[roots] = testSpell(roots, SpellEffect.applyAura, 6, 0); // at the target
    with (context.worldData.spells.edit(roots))
    {
        casting.durationIndex = 6;
        casting.applyAuraName[0] = AuraType.modRoot;
        attributes = spellAttrHeartbeatResist;
        casting.attributesEx3 = 0x00040000; // SPELL_ATTR_EX3_ALWAYS_HIT: the hit roll left out of the test
        casting.school = 3;
    }
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
    auto me = anduin.session.character;
    const innkeeper = makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn);
    auto keeper = cast(Creature) context.map(0).findObject(innkeeper);
    me.spells.castSpell(context.worldData.spells.spell(roots), SpellTargets(TargetFlags.unit, innkeeper), Yes.triggered, 0);
    auto aura = keeper.auras.find(roots);
    assert(aura !is null && aura.heartbeatChance > 0, "the chance to miss it, kept");
    aura.duration = 8000;
    aura.setHeartbeatResist(100, 8000); // certain, to see it break
    keeper.updateAuras(3000);
    assert(keeper.auras.find(roots) !is null);
    keeper.updateAuras(1500);
    assert(keeper.auras.find(roots) is null, "broken at the heartbeat");
}

// A saved aura of the player's own channel comes back only with its channel: after a crash and a fresh login the
// channel is gone, and so is its aura. Its other auras come back.
unittest
{
    import dmangos.world.data.database : AuraRecord;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.spells : SpellEffect, SpellInfo;
    import dmangos.world.tests.testclient;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    enum uint evocation = 91_511, blessing = 91_512;
    SpellInfo channel;
    channel.id = evocation;
    channel.attributesEx = 0x04; // channeled
    channel.effect[0] = SpellEffect.applyAura;
    context.worldData.spells.byId[evocation] = channel;
    SpellInfo buff;
    buff.id = blessing;
    buff.effect[0] = SpellEffect.applyAura;
    context.worldData.spells.byId[blessing] = buff;
    enum ulong anduin = 7;
    AuraRecord channelled, kept;
    channelled.caster = kept.caster = anduin;
    channelled.spell = evocation;
    kept.spell = blessing;
    channelled.maxDuration = channelled.remaining = 8_000;
    kept.maxDuration = kept.remaining = 60_000;
    channelled.effectMask = kept.effectMask = 1;
    db.auraRows[7] = [channelled, kept];
    auto client = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
    auto me = client.session.character;
    assert(me.state.auras.find(evocation) is null, "no channel, no channel aura");
    assert(me.state.auras.find(blessing) !is null);
}

