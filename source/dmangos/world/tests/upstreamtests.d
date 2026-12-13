/**
 * Tests of the fixes from the 2026-12-13 audit of upstream issues (CMaNGOS TBC, TrinityCore 3.3.5a) that dmangos
 * shared: each names its issue.
 */
module dmangos.world.tests.upstreamtests;

version (unittest):

import dmangos.world.objects.movement : Position;
import dmangos.world.tests.testclient;
import dmangos.world.tests.testdata;
import dmangos.world.spells.spellhandlers : testSpell;

/// TrinityCore issue 27229: an area spell hits only what its centre sees (a wall between: not), unless its
/// `AttributesEx2` has 0x4 (it needs no line of sight).
unittest
{
    import std.file : rmdirRecurse, tempDir;
    import std.path : buildPath;
    import dmangos.bytes : ByteWriter, bits = floatBits;
    import dmangos.dbc : buildDbc;
    import dmangos.vmap.maptree : toInternal;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.core.config : WorldConfig;
    import dmangos.world.core.terrain : writeTestHouseVmaps;
    import dmangos.world.creatures.creature : Creature, TempSpawnType;
    import dmangos.world.data.clientdata : factionTemplateFormat, spellCastTimesFormat, spellRadiusFormat,
        spellRangeFormat;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.spells.casting : ImplicitTarget, SpellTargets, TargetFlags;
    import dmangos.world.spells.ids : DamageClass;
    import dmangos.world.spells : spellAttrEx2IgnoreLineOfSight;

    const directory = buildPath(tempDir, imported!"std.format".format!"dmangos-upstream-los-%s"(
        imported!"std.process".thisProcessID));
    writeTestHouseVmaps(directory);
    scope (exit)
        rmdirRecurse(directory);
    Position insideHouse(float x, float y)
    {
        const point = toInternal(x, y, 50);
        return Position(point.x, point.y, point.z);
    }

    auto db = newDatabase();
    void configure(ref WorldConfig config)
    {
        config.dataDir = directory;
    }
    auto context = newCreationContext(db, &configure);
    context.editClientData.spellCastTimes = typeof(context.editClientData.spellCastTimes).parse(buildDbc(
        spellCastTimesFormat, [[1u, 0, 0, 0]]), "SpellCastTimes.dbc");
    context.editClientData.spellRanges = typeof(context.editClientData.spellRanges).parse(buildDbc(spellRangeFormat,
        [[1u, bits(0), bits(30), 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]]), "SpellRange.dbc");
    context.editClientData.spellRadii = typeof(context.editClientData.spellRadii).parse(buildDbc(spellRadiusFormat,
        [[1u, bits(10), 0, 0]]), "SpellRadius.dbc");
    auto anduin = loggedIn(context, db, 7, "Anduin", insideHouse(16002, 16105));
    auto me = cast(PlayerState) anduin.session.state;
    const humans = me.values.factionTemplate;
    enum uint players = 1, monsters = 8;
    context.editClientData.factionTemplates = typeof(context.editClientData.factionTemplates).parse(buildDbc(
        factionTemplateFormat, [[humans, 1, 0, players | 2, 2, monsters, 0, 0, 0, 0, 0, 0, 0, 0], [14u, 14, 0,
        monsters, 0, players, 0, 0, 0, 0, 0, 0, 0, 0]]), "FactionTemplate.dbc");
    auto map = context.map(0);
    Creature foe(Position at)
    {
        auto c = context.summonCreature(map, creatureInnkeeper, at, TempSpawnType.manual, 0, 0);
        c.factionTemplate = context.clientData.factionTemplates.lookup(14);
        c.values.setFactionTemplate(14u);
        c.values.setMaxHealth(500u);
        c.values.setHealth(500u);
        return c;
    }
    auto seen = foe(insideHouse(16002, 16108)), hidden = foe(insideHouse(16008, 16105));
    assert(map.inLineOfSight(me.position, seen.position) && !map.inLineOfSight(me.position, hidden.position));

    enum uint blast = 95700, through = 95701;
    foreach (id; [blast, through])
    {
        context.worldData.spells.byId[id] = testSpell(id, 2, ImplicitTarget.casterSource, 20);
        with (context.worldData.spells.edit(id).casting)
        {
            implicitTargetB[0] = ImplicitTarget.enemiesAroundSource;
            radiusIndex[0] = 1;
            dmgClass = DamageClass.none;
        }
    }
    context.worldData.spells.edit(through).attributesEx2 |= spellAttrEx2IgnoreLineOfSight;
    me.spells ~= [blast, through];
    anduin.read();

    void castSpell(uint id)
    {
        ByteWriter w;
        w.put(id);
        SpellTargets(TargetFlags.self, 0).write(w);
        anduin.write(Opcode.CMSG_CAST_SPELL, w.data);
    }
    castSpell(blast);
    assert(seen.values.health < 500, "in sight");
    assert(hidden.values.health == 500, "behind the wall");
    anduin.session.character.spells.castTriggeredAt(through, me.guid);
    assert(hidden.values.health < 500, "Ex2 0x4: through the wall");
}

/// TrinityCore issue 29565: while rooted, a client that walks on anyway is put back where the root found it (a little
/// ahead, the order on its way, is let be).
unittest
{
    import dmangos.bytes : ByteWriter;
    import dmangos.world.core.config : WorldConfig;
    import dmangos.world.objects.movement : MovementInfo;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.spells.auras : makeAura;
    import dmangos.world.spells.casting : ImplicitTarget;
    import dmangos.world.spells.ids : AuraType;
    import std.typecons : No;

    auto db = newDatabase();
    auto context = newCreationContext(db, (ref WorldConfig c) { c.movementSpeedCheck = false; });
    const at = Position(-8949.95f, -132.49f, 83.53f);
    auto anduin = loggedIn(context, db, 7, "Anduin", at);
    auto me = anduin.session.character;
    void move(float dx)
    {
        MovementInfo m;
        m.position = Position(at.x + dx, at.y, at.z);
        ByteWriter body;
        m.write(body);
        anduin.write(Opcode.MSG_MOVE_HEARTBEAT, body.data);
    }
    move(1);
    assert(me.state.position.x == at.x + 1, "free: it moves");

    enum uint root = 95710;
    context.worldData.spells.byId[root] = testSpell(root, 6, ImplicitTarget.caster, 0);
    context.worldData.spells.edit(root).casting.applyAuraName[0] = AuraType.modRoot;
    auto aura = makeAura((root in context.worldData.spells.byId), me.state.guid, 1, -1, No.positive, [0, 0, 0]);
    me.auras.add(aura);
    assert(me.state.auras.has(AuraType.modRoot));
    move(2);
    assert(me.state.position.x == at.x + 2, "a yard on: the root was on its way");
    move(10);
    assert(me.state.position.x == at.x + 1, "put back where the root found it");
}
