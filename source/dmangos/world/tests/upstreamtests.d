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

/// TrinityCore issue 16058: a wand's shot (a spell needing a wand: `AttributesEx3` 0x400000) is of the wand's damage
/// school, though its record says physical.
unittest
{
    import std.typecons : No;
    import core.time : MonoTime;
    import dmangos.bytes : ByteReader, bits = floatBits;
    import dmangos.dbc : buildDbc;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.core.defines : equipmentSlotRanged, inventorySlotBag0;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.data.clientdata : spellCastTimesFormat, spellRangeFormat;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.objects.updatefields;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.session.packets : ClientItemPos;
    import dmangos.world.spells.casting : ImplicitTarget, SpellTargets, TargetFlags;
    import dmangos.world.spells.ids : DamageClass;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    context.editClientData.spellCastTimes = typeof(context.editClientData.spellCastTimes).parse(buildDbc(
        spellCastTimesFormat, [[1u, 0, 0, 0]]), "SpellCastTimes.dbc");
    context.editClientData.spellRanges = typeof(context.editClientData.spellRanges).parse(buildDbc(spellRangeFormat,
        [[1u, bits(0), bits(35), 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]]), "SpellRange.dbc");
    enum ubyte shadow = 5;
    context.worldData.items.edit(itemBow).details.damage[0].school = shadow; // (as a shadow wand)
    enum uint shot = 95720;
    context.worldData.spells.byId[shot] = testSpell(shot, 17, ImplicitTarget.enemy, 0); // (Shoot's: weapon damage)
    with (*context.worldData.spells.edit(shot))
    {
        attributes |= 0x2;                   // the ranged slot
        attributesEx2 |= 0x20000000;         // no crit
        casting.attributesEx3 |= 0x400000;  // a wand's
        casting.school = 0;
        casting.dmgClass = DamageClass.none;
    }
    auto rexxar = loggedIn(context, db, 7, "Rexxar", Position(-8949.95f, -132.49f, 83.53f, 1.97f), AccountLevel.player,
        raceOrc);
    auto me = cast(PlayerState) rexxar.session.state;
    me.spells ~= shot;
    rexxar.session.character.storeLoot(itemBow, 1, 0, No.sendError);
    rexxar.read();
    foreach (s; ubyte(23) .. ubyte(39))
        if (const item = me.inventory[inventorySlotBag0, s])
            if (item.entry == itemBow)
                rexxar.write(Opcode.CMSG_AUTOEQUIP_ITEM, ClientItemPos(inventorySlotBag0, s));
    assert(me.inventory.equipped(equipmentSlotRanged) !is null);
    auto keeper = cast(Creature) context.map(0).findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
    keeper.values.setMaxHealth(50_000u);
    keeper.values.setHealth(50_000u);
    rexxar.read();
    foreach (attempt; 0 .. 30) // (until one hits)
    {
        rexxar.session.character.spells.castTriggeredAt(shot, keeper.guid);
        foreach (p; rexxar.read())
            if (p.opcode == Opcode.SMSG_SPELLNONMELEEDAMAGELOG)
            {
                auto r = ByteReader(p.body_);
                r.readPackedGuid();
                r.readPackedGuid();
                assert(r.read!uint == shot);
                r.read!uint; // the damage
                assert(r.read!ubyte == shadow, "the wand's school");
                return;
            }
    }
    assert(false, "no shot hit");
}

/// TrinityCore issue 15099: a meta gem's critical damage (`MOD_CRIT_DAMAGE_BONUS`, "3% increased critical damage")
/// makes a spell's and an ability's crit more, not a swing's alone: a spell's 150% is 154.5%, a blow's 200% 206%.
unittest
{
    import std.typecons : Yes;
    import dmangos.world.spells.auras : AuraType, makeAura;
    import dmangos.world.spells.casting : ImplicitTarget;
    import dmangos.world.spells.ids : DamageClass;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto who = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    auto me = who.session.character;
    enum uint gem = 95730, bolt = 95731, blow = 95732;
    context.worldData.spells.byId[bolt] = testSpell(bolt, 2, ImplicitTarget.enemy, 1);
    context.worldData.spells.edit(bolt).casting.school = 2; // fire
    context.worldData.spells.byId[blow] = testSpell(blow, 2, ImplicitTarget.enemy, 1);
    context.worldData.spells.edit(blow).casting.dmgClass = DamageClass.melee;
    context.worldData.spells.edit(blow).casting.school = 0;
    assert(me.spells.critDamage(bolt in context.worldData.spells.byId, 1000) == 1500);
    context.worldData.spells.byId[gem] = testSpell(gem, 6, ImplicitTarget.caster, 3);
    context.worldData.spells.edit(gem).casting.applyAuraName[0] = AuraType.modCritDamageBonus;
    context.worldData.spells.edit(gem).miscValue[0] = 127; // every school
    auto aura = makeAura((gem in context.worldData.spells.byId), me.state.guid, 1, -1, Yes.positive, [3, 0, 0]);
    aura.passive = true;
    me.auras.add(aura);
    assert(me.spells.critDamage(bolt in context.worldData.spells.byId, 1000) == 1545, "a spell's");
    assert(me.spells.critDamage(blow in context.worldData.spells.byId, 1000) == 2060, "a blow's");
}

/// TrinityCore issue 19518: a friend's spell (a heal, Devour Magic's) is refused on a player dueling someone else
/// ("Target is dueling"); on one not dueling it goes.
unittest
{
    import std.typecons : No;
    import dmangos.world.combat.duelhandlers : DuelState;
    import dmangos.world.spells.casting : ImplicitTarget, SpellCastResult, SpellTargets, TargetFlags;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    auto varian = loggedIn(context, db, 8, "Varian", Position(-8948.0f, -132.49f, 83.53f));
    auto jaina = loggedIn(context, db, 9, "Jaina", Position(-8947.0f, -132.49f, 83.53f));
    enum uint heal = 95740;
    context.worldData.spells.byId[heal] = testSpell(heal, 10, ImplicitTarget.friend, 100);
    const spell = heal in context.worldData.spells.byId;
    auto me = varian.session.character;
    auto targets = SpellTargets(TargetFlags.unit, anduin.session.state.guid);
    assert(me.spells.checks.checkCast(spell, targets, No.triggered, 0, No.starting) == SpellCastResult.ok);
    auto duel = new DuelState;
    duel.opponent = jaina.session.state.guid;
    duel.startTime = 1;
    anduin.session.character.dueling.duel = duel;
    assert(me.spells.checks.checkCast(spell, targets, No.triggered, 0, No.starting) == SpellCastResult.targetDueling);
}

/// AzerothCore issue 20895: a rogue's Stealth hides it from its duel's other side, its group or side though it be,
/// unless that one detects it.
unittest
{
    import dmangos.world.core.map : PlayerView, playerSees, VisibilityFacts;

    const viewer = PlayerView(1, alive: true), rogue = PlayerView(2, alive: true, stealthed: true);
    VisibilityFacts f = {sameGroup: true, cooperate: true, detected: false};
    assert(playerSees(viewer, rogue, () => f), "its group sees it");
    f.dueling = true;
    assert(!playerSees(viewer, rogue, () => f), "not in a duel");
    f.detected = true;
    assert(playerSees(viewer, rogue, () => f), "unless detected");
}
