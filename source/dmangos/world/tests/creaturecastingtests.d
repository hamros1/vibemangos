/**
 * A creature's casting (`dmangos.world.creatures.casting`): its script's spells at a player, its spell list, its
 * auras on enemies and itself, its melee-class spells rolled like blows, and a timed spell's values.
 */
module dmangos.world.tests.creaturecastingtests;

version (unittest):

import dmangos.world.creatures.casting;
import std.typecons : Flag, No, Yes;
import dmangos.world.spells.ids;
import dmangos.world.combat : MeleeDamage, MeleeHitOutcome, VictimState;
import dmangos.world.spells.casting : isNextMeleeSwingSpell, SpellMissInfo;
import dmangos.world.spells : SpellInfo;


/**
 * A scripted creature (`creature_ai_scripts`): attacked, it yells and starts casting a bolt (1.5 s,
 * standing still), which hits the player; it puts damage over time on it that ticks; below half
 * health it heals itself once; out of mana it does not cast; evading, its script starts over.
 */
unittest
{
    import core.time : MonoTime, msecs;
    import std.algorithm.searching : canFind, count;
    import dmangos.dbc : buildDbc;
    import dmangos.world.spells.auras : AuraType;
    import dmangos.world.data.clientdata : factionTemplateFormat, spellCastTimesFormat, spellDurationFormat,
        spellRangeFormat;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.creatures.eventai;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.creatures.npcdata : BroadcastText;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.session.opcodes;
    import dmangos.world.session.packets : ClientGuid;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    context.editClientData.spellCastTimes = typeof(context.editClientData.spellCastTimes).parse(buildDbc(spellCastTimesFormat,
        [[1u, 0, 0, 0], [2u, 1500, 0, 1500]]), "SpellCastTimes.dbc");
    context.editClientData.spellRanges = typeof(context.editClientData.spellRanges).parse(buildDbc(spellRangeFormat,
        [spellRangeRow(1, 0, 30)]), "SpellRange.dbc");
    context.editClientData.spellDurations = typeof(context.editClientData.spellDurations).parse(buildDbc(spellDurationFormat,
        [[1u, 6000, 0, 6000]]), "SpellDuration.dbc");
    enum uint bolt = 95001, mend = 95002, rot = 95003, yell = 95004;
    with (context.worldData.spells)
    {
        byId[bolt] = testSpell(bolt, 2, 6, 7, 2);         // 7 fire damage, 1.5 s
        byId.edit(bolt).casting.school = 2;
        byId.edit(bolt).casting.interruptFlags = 15; // as Fireball's (133): one an interrupt stops
        byId.edit(bolt).casting.preventionType = 1;
        byId.edit(bolt).casting.dmgClass = DamageClass.none;                  // never resisted, for the test
        byId.edit(bolt).casting.manaCost = 50;
        byId[mend] = testSpell(mend, 10, 1, 200);         // heals itself 200
        byId[rot] = testSpell(rot, 6, 6, 3);              // 3 shadow damage every second for 6 s
        byId.edit(rot).casting.applyAuraName[0] = AuraType.periodicDamage;
        byId.edit(rot).casting.amplitude[0] = 1000;
        byId.edit(rot).casting.durationIndex = 1;
        byId.edit(rot).casting.school = 5;
        byId.edit(rot).casting.dmgClass = DamageClass.none;
    }
    context.worldData.npcs.broadcastTexts[yell] = BroadcastText("You will die!", "", 0, 1);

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
    keeper.values.setLevel(1u);
    keeper.values.set!UNIT_FIELD_MINDAMAGE(1.0f);
    keeper.values.set!UNIT_FIELD_MAXDAMAGE(1.0f);
    keeper.values.setMaxHealth(500u);
    keeper.values.setHealth(500u);
    keeper.values.setMaxMana(120u);
    keeper.values.setMana(120u);

    // On aggro: the yell and the bolt; every 5 s in combat the rot; below 50% the mend, once.
    EventAiEvent aggro = {id: 1, type: EventType.aggro, chance: 100};
    aggro.actions[0] = EventAiAction(ActionType.text, [yell, 0, 0]);
    aggro.actions[1] = EventAiAction(ActionType.castSpell, [bolt, EventTarget.hostile, 0]);
    EventAiEvent rotting = {id: 2, type: EventType.timerInCombat, chance: 100, flags: eventRepeatable,
        params: [2000, 2000, 5000, 5000, 0, 0]};
    rotting.actions[0] = EventAiAction(ActionType.castSpell, [rot, EventTarget.hostile, castAuraNotPresent]);
    EventAiEvent mending = {id: 3, type: EventType.hp, chance: 100, params: [50, 0, 0, 0, 0, 0]};
    mending.actions[0] = EventAiAction(ActionType.castSpell, [mend, EventTarget.self, 0]);
    auto events = [aggro, rotting, mending];
    keeper.ai.setScript(events, context.worldData.eventAi);

    const me = anduin.session.state;
    void tick(int ms)
    {
        now += ms.msecs;
        anduin.session.update(ms.msecs);
        map.update(ms.msecs);
    }

    anduin.write(Opcode.CMSG_ATTACKSWING, ClientGuid(keeper.guid));
    auto got = anduin.read();
    tick(50);
    got ~= anduin.read();
    assert(opcodesOf(got).canFind(Opcode.SMSG_MESSAGECHAT), "the yell");
    assert(opcodesOf(got).canFind(Opcode.SMSG_SPELL_START) && keeper.ai.castingNow, "the bolt begins");
    const health = me.values.health;
    tick(1000);
    assert(keeper.ai.castingNow && me.values.health == health, "not yet");
    tick(600);
    got = anduin.read();
    assert(opcodesOf(got).canFind(Opcode.SMSG_SPELL_GO) && opcodesOf(got).canFind(Opcode.SMSG_SPELLNONMELEEDAMAGELOG));
    assert(!keeper.ai.castingNow);
    assert(keeper.values.mana == 70, "its mana spent");
    assert(me.values.health < health, "the bolt hurt");

    // The rot after two seconds, ticking on the player.
    foreach (_; 0 .. 4)
        tick(500);
    assert(anduin.session.character.hasAuraOf(rot), "the rot on the player");
    anduin.read();
    foreach (_; 0 .. 6)
        tick(500);
    assert(opcodesOf(anduin.read()).count(Opcode.SMSG_PERIODICAURALOG) >= 2, "it ticks");

    // Below half: it heals itself, once.
    keeper.values.setHealth(200u);
    tick(500);
    tick(500);
    assert(keeper.values.health >= 400 - 50, "the mend");
    keeper.values.setHealth(200u);
    foreach (_; 0 .. 4)
        tick(500);
    assert(keeper.values.health < 300, "not again");

    // Out of mana, no bolt: 70 left, 50 a bolt.
    keeper.values.setMana(10u);
    assert(!keeper.ai.castSpell(context.worldData.spells.spell(bolt), me.guid, 0), "out of mana");

    // A bolt begun, and the player's interrupt (Pummel's effect): it stops.
    import dmangos.bytes : ByteWriter;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;

    keeper.values.setMana(120u);
    assert(keeper.ai.castSpell(context.worldData.spells.spell(bolt), me.guid, 0) && keeper.ai.castingNow);
    enum uint pummel = 95011;
    context.worldData.spells.byId[pummel] = testSpell(pummel, 68, 6, 0);
    context.worldData.spells.edit(pummel).casting.dmgClass = DamageClass.none;
    context.worldData.spells.edit(pummel).casting.durationIndex = 1; // locks out for 6 s
    (cast(PlayerState) me).spells ~= pummel;
    ByteWriter w;
    w.put(pummel);
    SpellTargets(TargetFlags.unit, keeper.guid).write(w);
    anduin.read();
    anduin.write(Opcode.CMSG_CAST_SPELL, w.data);
    assert(!keeper.ai.castingNow && opcodesOf(anduin.read()).canFind(Opcode.SMSG_SPELL_FAILURE), "interrupted");
    // Its school locked for the interrupt's 6 seconds; another school's spell it may cast.
    assert(!keeper.ai.castSpell(context.worldData.spells.spell(bolt), me.guid, 0), "fire locked out");
    assert(keeper.ai.castSpell(context.worldData.spells.spell(mend), keeper.guid, 0), "not its other spells");
    foreach (_; 0 .. 13)
        tick(500);
    assert(keeper.ai.castSpell(context.worldData.spells.spell(bolt), me.guid, 0), "fire again after the lockout");
    keeper.ai.interruptCast();

    // A friend in the fight, badly hurt: healed (`EVENT_T_FRIENDLY_HP`, cast at the event's own target).
    auto trainer = cast(Creature) map.findObject(makeGuid(HighGuid.unit, creatureTrainer, trainerSpawn));
    trainer.factionTemplate = keeper.factionTemplate;
    trainer.values.setMaxHealth(500u);
    trainer.values.setHealth(100u);
    trainer.ai.attackedBy(anduin.session.character.unit);
    enum uint mendOther = 95012;
    context.worldData.spells.byId[mendOther] = testSpell(mendOther, 10, 21, 200);
    context.worldData.spells.edit(mendOther).attributesEx2 = 0x20000000; // SPELL_ATTR_EX2_CANT_CRIT: exactly 200
    EventAiEvent friendly = {id: 4, type: EventType.friendlyHp, chance: 100, flags: eventRepeatable,
        params: [100, 30, 3000, 3000, 0, 0]};
    friendly.actions[0] = EventAiAction(ActionType.castSpell, [mendOther, EventTarget.eventSpecific, 0]);
    auto healing = [friendly];
    keeper.ai.setScript(healing, context.worldData.eventAi);
    keeper.values.setHealth(keeper.values.maxHealth); // only the friend hurt
    assert(keeper.ai.inCombat && trainer.ai.inCombat);
    tick(600);
    assert(trainer.values.health == 300, "the friend healed");
}

/// A spell list: in a fight the creature casts its list's spell at its victim, and again after its repeat time.
unittest
{
    import core.time : MonoTime, msecs;
    import std.algorithm.searching : canFind, count;
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : factionTemplateFormat, spellCastTimesFormat, spellRangeFormat;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.session.opcodes;
    import dmangos.world.session.packets : ClientGuid;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;
    import dmangos.world.data.worlddata : SpellListEntry;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    context.editClientData.spellCastTimes = typeof(context.editClientData.spellCastTimes).parse(buildDbc(spellCastTimesFormat,
        [[1u, 0, 0, 0]]), "SpellCastTimes.dbc");
    context.editClientData.spellRanges = typeof(context.editClientData.spellRanges).parse(buildDbc(spellRangeFormat,
        [spellRangeRow(1, 0, 30)]), "SpellRange.dbc");
    enum uint shout = 95201;
    context.worldData.spells.byId[shout] = testSpell(shout, 2, 6, 4); // 4 damage, instant
    context.worldData.spells.edit(shout).casting.school = 2;
    context.worldData.spells.edit(shout).casting.dmgClass = DamageClass.none;
    context.worldData.creatureTemplates.edit(creatureInnkeeper).spellList = 77;
    context.worldData.creatureSpellLists[77] = [SpellListEntry(shout, 0, 1, 100, 0, 1000, 1000, 3000, 3000)];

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
    keeper.values.set!UNIT_FIELD_MINDAMAGE(0.0f);
    keeper.values.set!UNIT_FIELD_MAXDAMAGE(0.0f);
    keeper.values.setMaxHealth(5000u);
    keeper.values.setHealth(5000u);
    void tick(int ms)
    {
        now += ms.msecs;
        anduin.session.update(ms.msecs);
        map.update(ms.msecs);
    }

    anduin.write(Opcode.CMSG_ATTACKSWING, ClientGuid(keeper.guid));
    anduin.read();
    import std.bitmanip : nativeToLittleEndian;

    uint casts;
    foreach (_; 0 .. 50) // five seconds: at one second, then at four
    {
        tick(100);
        foreach (p; anduin.read())
            if (p.opcode == Opcode.SMSG_SPELL_GO && p.body_.canFind(nativeToLittleEndian(shout)[]))
                ++casts;
    }
    assert(casts == 2, "its list's spell, twice");
}

// A creature's aura on an enemy creature (a hunter's pet, say) is a debuff; on itself, a buff.
unittest
{
    import core.time : MonoTime;
    import dmangos.dbc : buildDbc;
    import dmangos.world.spells.auras : AuraType;
    import dmangos.world.data.clientdata : factionTemplateFormat, spellDurationFormat;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    context.editClientData.spellDurations = typeof(context.editClientData.spellDurations).parse(buildDbc(spellDurationFormat,
        [[1u, 6000, 0, 6000]]), "SpellDuration.dbc");
    enum uint rot = 95101, ward = 95102;
    with (context.worldData.spells)
    {
        byId[rot] = testSpell(rot, 6, 6, 3); // a periodic shadow aura
        byId.edit(rot).casting.applyAuraName[0] = AuraType.periodicDamage;
        byId.edit(rot).casting.amplitude[0] = 1000;
        byId.edit(rot).casting.durationIndex = 1;
        byId[ward] = testSpell(ward, 6, 6, 0);
        byId.edit(ward).casting.applyAuraName[0] = AuraType.modResistance;
        byId.edit(ward).casting.durationIndex = 1;
    }
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
    anduin.read();
    auto map = context.map(0);
    auto keeper = cast(Creature) map.findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
    auto banker = cast(Creature) map.findObject(makeGuid(HighGuid.unit, creatureBanker, bankerSpawn));
    assert(keeper !is null && banker !is null);
    enum uint players = 1, monsters = 8, playerSide = 1, monsterSide = 14;
    context.editClientData.factionTemplates = typeof(context.editClientData.factionTemplates).parse(buildDbc(factionTemplateFormat,
        [[playerSide, 1, 0, players, 0, monsters, 0, 0, 0, 0, 0, 0, 0, 0],
         [monsterSide, 14, 0, monsters, 0, players, 0, 0, 0, 0, 0, 0, 0, 0]]), "FactionTemplate.dbc");
    keeper.factionTemplate = context.clientData.factionTemplates.lookup(monsterSide);
    banker.factionTemplate = context.clientData.factionTemplates.lookup(playerSide); // as a pet would be

    keeper.ai.moveInLineOfSight(map.unit(banker.guid)); // as the map does: the AI learns its world
    keeper.ai.auraOn(rot in context.worldData.spells.byId, 0, banker.guid);
    auto debuff = banker.auras.find(rot);
    assert(debuff !is null && !debuff.positive, "on an enemy creature: a debuff, in a negative slot");
    keeper.ai.auraOn(ward in context.worldData.spells.byId, 0, keeper.guid);
    auto buff = keeper.auras.find(ward);
    assert(buff !is null && buff.positive, "on itself: a buff");
}

// A creature's melee-class spell that deals no weapon damage (Pierce Armor) is rolled like a blow: some of
// many casts at a player are missed, dodged or parried, and each such is told (SMSG_SPELLLOGMISS).
unittest
{
    import core.time : MonoTime;
    import std.algorithm.searching : count;
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : factionTemplateFormat, spellRangeFormat;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.creatures.eventai : castTriggered;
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
    context.editClientData.spellRanges = typeof(context.editClientData.spellRanges).parse(buildDbc(spellRangeFormat,
        [spellRangeRow(1, 0, 30)]), "SpellRange.dbc");
    enum uint pierce = 95301;
    with (context.worldData.spells)
    {
        byId[pierce] = testSpell(pierce, 6, 6, 0); // an aura, no damage
        byId.edit(pierce).casting.dmgClass = DamageClass.melee;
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
    keeper.values.setLevel(1u); // the player's level: the usual chances to miss and dodge
    keeper.ai.moveInLineOfSight(map.unit(anduin.session.state.guid));

    enum tries = 400;
    size_t told, went;
    foreach (i; 0 .. tries)
    {
        keeper.ai.castSpell(pierce in context.worldData.spells.byId, anduin.session.state.guid, castTriggered);
        const got = opcodesOf(anduin.read());
        told += got.count(Opcode.SMSG_SPELLLOGMISS);
        went += got.count(Opcode.SMSG_SPELL_GO);
    }
    assert(went == tries, "every cast went");
    assert(told > 0, "some casts missed, dodged or parried");
    assert(told < tries / 2, "most land");
}

// A creature's spell with a cast time goes off with the values it was cast with (design audit A1).
unittest
{
    import core.time : MonoTime;
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : factionTemplateFormat, spellCastTimesFormat, spellRangeFormat;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.spells.classspells : CustomValues;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    context.editClientData.spellRanges = typeof(context.editClientData.spellRanges).parse(buildDbc(spellRangeFormat,
        [spellRangeRow(1, 0, 30)]), "SpellRange.dbc");
    context.editClientData.spellCastTimes = typeof(context.editClientData.spellCastTimes).parse(buildDbc(spellCastTimesFormat,
        [[2u, 1500, 0, 1500]]), "SpellCastTimes.dbc"); // a second and a half
    enum uint bolt = 95302;
    context.worldData.spells.byId[bolt] = testSpell(bolt, 2, 6, 10, 2); // 10 damage at an enemy, cast in 1.5 s
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
    anduin.read();
    auto map = context.map(0);
    auto keeper = cast(Creature) map.findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
    enum uint players = 1, monsters = 8;
    auto me = anduin.session.character.state;
    const humans = me.values.factionTemplate;
    context.editClientData.factionTemplates = typeof(context.editClientData.factionTemplates).parse(buildDbc(factionTemplateFormat,
        [[humans, 1, 0, players | 2, 2, monsters, 0, 0, 0, 0, 0, 0, 0, 0], [14u, 14, 0, monsters, 0, players, 0, 0, 0,
        0, 0, 0, 0, 0]]), "FactionTemplate.dbc");
    keeper.factionTemplate = context.clientData.factionTemplates.lookup(14);
    me.values.setMaxHealth(5000u);
    me.values.setHealth(5000u);

    keeper.ai.moveInLineOfSight(map.unit(me.guid));
    auto custom = CustomValues.first(321);
    custom.alwaysHits = true;
    assert(keeper.ai.castSpell(bolt in context.worldData.spells.byId, me.guid, 0, custom));
    const before = me.values.health;
    keeper.ai.update(1600);
    const taken = before - me.values.health;
    assert(taken >= 100, "the custom 321 (less what is resisted), not the spell's 10 (and a swing)");
}
