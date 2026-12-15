/**
 * The spell scripts of items, quests and the world in the world (`dmangos.content.worldspells` and the zones'):
 * food's chewing at the heartbeat, an opening that calls the enemies near, a capture refused at the wrong
 * creature, a statue's stone skin, a hex that ends in its curses, the Wondervolt's shapes, hate halved and the Kodo
 * Kombobulator's target.
 */
module dmangos.world.tests.worldspelltests;

import std.typecons : Flag, No, Yes;
import dmangos.world.core.context : WorldContext;

version (unittest):

import core.time : msecs;

import dmangos.auth.accounts : AccountLevel;
import dmangos.bytes : ByteReader, ByteWriter;
import dmangos.world.creatures.creature : Creature, CreatureSpawn;
import dmangos.world.objects.movement : Position;
import dmangos.world.session.opcodes : Opcode;
import dmangos.world.spells.casting : SpellCastResult, SpellTargets, TargetFlags;
import dmangos.world.spells.ids;
import dmangos.world.spells : SpellInfo;
import dmangos.world.tests.testclient;
import dmangos.world.tests.testdata;
import dmangos.world.objects.updatefields;

private enum Position here = Position(-8949.95f, -132.49f, 83.53f);

/// A spell of one effect for the tests, named for its script.
private const(SpellInfo)* scripted(WorldContext context, uint id, SpellEffect effect,
    string script, AuraType aura = AuraType.none, ImplicitTarget target = ImplicitTarget.caster, int amplitude = 0, int misc = 0)
{
    auto spell = SpellInfo(id);
    spell.effect[0] = effect;
    spell.implicitTargetA[0] = target;
    spell.casting.applyAuraName[0] = aura;
    spell.casting.amplitude[0] = amplitude;
    spell.miscValue[0] = misc;
    context.worldData.spells.byId[id] = spell;
    if (script.length)
        context.worldData.spellScriptNames[id] = script;
    return id in context.worldData.spells.byId;
}

/// A creature of `entry` (the test world's innkeeper, renamed) beside the player.
private Creature creatureBeside(WorldContext context, uint entry, uint guid,
    uint faction = 0)
{
    auto t = cast() context.worldData.creatureTemplates[creatureInnkeeper];
    t.entry = entry;
    if (faction)
        t.faction = faction;
    context.worldData.creatureTemplates[entry] = t;
    CreatureSpawn spawn = {guid: guid, entry: entry, map: mapEasternKingdoms, x: here.x + 3, y: here.y, z: here.z};
    auto creature = context.creatureFactory.make(&spawn);
    context.map(mapEasternKingdoms).addObject(creature);
    return creature;
}

/// The visual kits of the `SMSG_PLAY_SPELL_VISUAL`s among `packets`.
private uint[] visuals(ServerPacketRead[] packets)
{
    uint[] kits;
    foreach (p; packets)
        if (p.opcode == Opcode.SMSG_PLAY_SPELL_VISUAL)
        {
            auto r = ByteReader(p.body_);
            r.read!ulong;
            kits ~= r.read!uint;
        }
    return kits;
}

/// Food (`spell_food_animation`): the eater chews at its heartbeat, every five seconds, while it eats.
unittest
{
    import core.time : Duration, MonoTime;
    import dmangos.world.spells.auras : makeAura;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    auto food = scripted(context, 433, SpellEffect.applyAura, "spell_food_animation", AuraType.modRegen);
    auto eater = loggedIn(context, db, 7, "Varian", here, AccountLevel.player, raceHuman, mapEasternKingdoms, 10);
    eater.read();
    uint[] chews(uint seconds)
    {
        uint[] kits;
        foreach (_; 0 .. seconds)
        {
            now += 1000.msecs;
            context.update(now);
            kits ~= visuals(eater.read());
        }
        return kits;
    }

    assert(chews(10) == [], "not eating");
    auto session = eater.session.character;
    session.auras.add(makeAura(food, session.state.guid, 10, 60_000, Yes.positive, [10, 0, 0]));
    assert(chews(5) == [406], "it chews at the heartbeat");
    assert(chews(10) == [406, 406], "every five seconds");
}

/**
 * An opening (`spell_gameobject_call_for_help_on_usage`): as it begins, the enemies within twelve yards of the
 * player come for it.
 */
unittest
{
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : factionTemplateFormat;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto opening = scripted(context, 6477, SpellEffect.dummy, "spell_gameobject_call_for_help_on_usage");
    auto miner = loggedIn(context, db, 7, "Varian", here, AccountLevel.player, raceHuman, mapEasternKingdoms, 10);
    miner.read();
    enum uint players = 1, monsters = 8;
    const own = miner.session.state.values.factionTemplate;
    context.editClientData.factionTemplates = typeof(context.editClientData.factionTemplates).parse(buildDbc(factionTemplateFormat,
        [[own, 1, 0, players | 2, 2, monsters, 0, 0, 0, 0, 0, 0, 0, 0], [14u, 14, 0, monsters, 0, players, 0, 0, 0,
        0, 0, 0, 0, 0]]), "FactionTemplate.dbc");
    auto guard = creatureBeside(context, 1501, 90101, 14);
    assert(!guard.ai.inCombat);
    auto session = miner.session.character;
    session.spells.castSpell(opening, SpellTargets(TargetFlags.self, 0), Yes.triggered, 0);
    assert(guard.ai.inCombat && guard.ai.threatOf(session.state.guid) >= 0, "the enemy near comes");
}

/// A Muisek vessel (`spell_capture_treant`): only at a treant; at another creature, an invalid target.
unittest
{
    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto vessel = scripted(context, 11885, SpellEffect.dummy, "spell_capture_treant", AuraType.none, ImplicitTarget.unit);
    auto druid = loggedIn(context, db, 7, "Varian", here, AccountLevel.player, raceHuman, mapEasternKingdoms, 40);
    druid.read();
    auto session = druid.session.character;
    auto wrong = creatureBeside(context, 7808, 90102); // a wildkin
    auto treant = creatureBeside(context, 7584, 90103);
    assert(session.spells.castSpell(vessel, SpellTargets(TargetFlags.unit, wrong.guid), Yes.triggered, 0) == SpellCastResult.badTargets);
    assert(session.spells.castSpell(vessel, SpellTargets(TargetFlags.unit, treant.guid), Yes.triggered, 0) == SpellCastResult.ok);
}

/// Stoned (`spell_stoned`): under its stone skin a statue can be neither fought nor spoken to and stands still;
/// without it, it can again.
unittest
{
    import dmangos.world.core.defines : UnitFlags;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    scripted(context, 10255, SpellEffect.applyAura, "spell_stoned", AuraType.dummy);
    scripted(context, 10254, SpellEffect.dummy, "");
    auto map = context.map(mapEasternKingdoms);
    auto statue = creatureBeside(context, 4857, 90104);
    enum uint stone = UnitFlags.immuneToPlayer | UnitFlags.immuneToNpc | UnitFlags.uninteractible;
    assert(!statue.values.hasAnyFlag!UNIT_FIELD_FLAGS(stone));
    statue.ai.castFor(10255, statue.guid, Yes.triggered);
    assert(statue.auras.find(10255) !is null);
    assert((statue.values.unitFlags & stone) == stone && statue.scriptRooted, "stone");
    map.unit(statue.guid).auraRemovedBy(10255);
    assert(!statue.values.hasAnyFlag!UNIT_FIELD_FLAGS(stone) && !statue.scriptRooted, "awake");
}

/// Submerged and Stand (`spell_submerged`, `spell_stand`): a burster worm under the ground stands its custom way and
/// cannot be touched; out of it, it stands and can.
unittest
{
    import dmangos.world.core.defines : UnitFlags;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    scripted(context, 37751, SpellEffect.scriptEffect, "spell_submerged");
    scripted(context, 37752, SpellEffect.scriptEffect, "spell_stand");
    auto worm = creatureBeside(context, 16844, 90110);
    worm.ai.castFor(37751, worm.guid, Yes.triggered);
    assert(worm.values.getByte!UNIT_FIELD_BYTES_1(0) == 9 && worm.values.hasAnyFlag!UNIT_FIELD_FLAGS(UnitFlags.uninteractible),
        "under the ground");
    worm.ai.castFor(37752, worm.guid, Yes.triggered);
    assert(worm.values.getByte!UNIT_FIELD_BYTES_1(0) == 0 && !worm.values.hasAnyFlag!UNIT_FIELD_FLAGS(UnitFlags.uninteractible),
        "out of it");
}

/// Hex of Jammal'an (`spell_hex_of_jammalan`): held to its end, its caster's two curses follow; taken off, nothing.
unittest
{
    import core.time : MonoTime;
    import dmangos.world.spells.auras : makeAura;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    auto hex = scripted(context, 12479, SpellEffect.applyAura, "spell_hex_of_jammalan", AuraType.dummy);
    foreach (curse; [12480u, 12483])
        scripted(context, curse, SpellEffect.applyAura, "", AuraType.dummy, ImplicitTarget.enemy);
    auto hero = loggedIn(context, db, 7, "Varian", here, AccountLevel.player, raceHuman, mapEasternKingdoms, 45);
    hero.read();
    auto session = hero.session.character;
    auto jammalan = creatureBeside(context, 5710, 90105);
    session.auras.add(makeAura(hex, jammalan.guid, 54, 10_000, No.positive, [0, 0, 0]));
    session.auras.removeAura(session.state.auras.find(12479));
    assert(!session.hasAuraOf(12480), "taken off: no curse");
    session.auras.add(makeAura(hex, jammalan.guid, 54, 10_000, No.positive, [0, 0, 0]));
    foreach (_; 0 .. 11)
    {
        now += 1000.msecs;
        context.update(now);
    }
    assert(!session.hasAuraOf(12479) && session.hasAuraOf(12480) && session.hasAuraOf(12483), "its end: both curses");
}

/// The Wondervolt's trap (`spell_wondervolt_trap`): who it is cast at takes one of its four shapes.
unittest
{
    import dmangos.content.worldobjects : Wondervolt;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto trap = scripted(context, 26275, SpellEffect.scriptEffect, "spell_wondervolt_trap", AuraType.none,
        ImplicitTarget.unit);
    foreach (shape; Wondervolt.transformations) // each a creature's shape (one the test world lacks)
        scripted(context, shape, SpellEffect.applyAura, "", AuraType.transform, ImplicitTarget.caster, 0, 15838);
    auto hero = loggedIn(context, db, 7, "Varian", here, AccountLevel.player, raceHuman, mapEasternKingdoms, 20);
    hero.read();
    auto session = hero.session.character;
    ref v = session.state.values;
    const own = v.get!UNIT_FIELD_NATIVEDISPLAYID;
    session.spells.castSpell(trap, SpellTargets(TargetFlags.self, 0), Yes.triggered, 0);
    uint taken;
    foreach (shape; Wondervolt.transformations)
        if (session.hasAuraOf(shape))
            taken = shape;
    size_t shapes;
    foreach (shape; Wondervolt.transformations)
        shapes += session.hasAuraOf(shape);
    assert(shapes == 1);
    assert(v.get!UNIT_FIELD_DISPLAYID == 16358, "a creature the world lacks: the pink pig, as CMaNGOS shows");
    session.auras.removeAura(session.state.auras.find(taken));
    assert(v.get!UNIT_FIELD_DISPLAYID == own, "itself again");
}

/// The Orb of Deception (`spell_orb_of_deception`): a human man looks like an orc man of the other side.
unittest
{
    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto orb = scripted(context, 16739, SpellEffect.applyAura, "spell_orb_of_deception", AuraType.transform);
    auto hero = loggedIn(context, db, 7, "Varian", here, AccountLevel.player, raceHuman, mapEasternKingdoms, 20);
    hero.read();
    auto session = hero.session.character;
    ref v = session.state.values;
    v.set!UNIT_FIELD_NATIVEDISPLAYID(49u); // a human man
    v.set!UNIT_FIELD_DISPLAYID(49u);
    session.spells.castSpell(orb, SpellTargets(TargetFlags.self, 0), Yes.triggered, 0);
    assert(v.get!UNIT_FIELD_DISPLAYID == 10137);
    session.auras.removeAura(session.state.auras.find(16739));
    assert(v.get!UNIT_FIELD_DISPLAYID == 49);
}

/// Mark of Kazzak (`spell_mark_of_lord_kazzak`): it drains mana each second; drained dry, the marked one bursts.
unittest
{
    import core.time : MonoTime;
    import dmangos.world.spells.auras : makeAura;
    import dmangos.world.core.defines : Power;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    auto mark = scripted(context, 21056, SpellEffect.applyAura, "spell_mark_of_lord_kazzak", AuraType.periodicManaLeech,
        ImplicitTarget.enemy, 1000);
    scripted(context, 21058, SpellEffect.dummy, "");
    auto hunter = loggedIn(context, db, 7, "Thrall", here, AccountLevel.player, raceOrc, mapEasternKingdoms, 60);
    hunter.read();
    auto session = hunter.session.character;
    ref v = session.state.values;
    const top = v.maxPower(Power.mana);
    assert(top > 0, "a hunter has mana");
    v.setPower(Power.mana, top);
    auto kazzak = creatureBeside(context, 12397, 90107);
    void second()
    {
        now += 1000.msecs;
        context.update(now);
    }

    second(); // the session's clock starts
    v.setPower(Power.mana, top);
    session.auras.add(makeAura(mark, kazzak.guid, 63, 60_000, No.positive, [40, 0, 0]));

    second();
    assert(v.power(Power.mana) < top, "drained");
    foreach (_; 0 .. 60)
        if (session.hasAuraOf(21056))
            second();
    assert(!session.hasAuraOf(21056), "dry: it burst, the mark gone");
}

/// Hate to 50% (`spell_hate_to_half`), a creature's spell: half of its target's threat on it is gone.
unittest
{
    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto hate = scripted(context, 19707, SpellEffect.scriptEffect, "spell_hate_to_half");
    auto hero = loggedIn(context, db, 7, "Varian", here, AccountLevel.player, raceHuman, mapEasternKingdoms, 60);
    hero.read();
    auto map = context.map(mapEasternKingdoms);
    auto boss = creatureBeside(context, 11583, 90106);
    boss.ai.attackedBy(hero.session.character.unit);
    boss.ai.damageTaken(hero.session.character.unit, 100);
    const guid = hero.session.state.guid;
    const before = boss.ai.threatOf(guid);
    assert(before > 0);
    boss.ai.spellEffectScript(hate, 0, guid, 0);
    assert(boss.ai.threatOf(guid) == before / 2, "half its hate gone");
}

/// A Blackrock Outrunner's Net roots its target and halves only that target's threat.
unittest
{
    import dmangos.scripting.api : ActionResult;
    import dmangos.world.tests.realspelltests : classWarriorId, haveRealData, RealWorld;

    if (!haveRealData())
        return;
    auto w = RealWorld.make();
    auto tank = w.character(114, "Tank", classWarriorId, 20, []);
    auto raider = w.character(115, "Raider", classWarriorId, 20, []);
    auto map = w.context.map(0);
    auto outrunner = map.creatureAt(w.enemy(tank, 485));
    auto netted = tank.session.character.unit;
    auto other = raider.session.character.unit;
    outrunner.ai.attackedBy(netted);
    outrunner.ai.damageTaken(netted, 200);
    outrunner.ai.damageTaken(other, 150);

    assert(outrunner.ai.castFor(6533, netted.combatGuid, Yes.triggered) == ActionResult.ok);
    assert(netted.hasAuraOf(6533), "Net still roots its target");
    assert(netted.hasAuraOf(11920), "Net triggers Net Guard");
    assert(outrunner.ai.threatOf(netted.combatGuid) == 100, "Net halves the victim's threat");
    assert(outrunner.ai.threatOf(other.combatGuid) == 150, "Net leaves everyone else's threat unchanged");
}

/// Scourge Strike (`spell_scourge_strike`), a creature's spell: it passes a player over (`TargetChecked`).
unittest
{
    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto strike = SpellInfo(28265);
    strike.effect[0] = SpellEffect.schoolDamage;
    strike.implicitTargetA[0] = ImplicitTarget.enemy;
    strike.basePoints[0] = 99;
    context.worldData.spells.byId[28265] = strike;
    auto hero = loggedIn(context, db, 7, "Varian", here, AccountLevel.player, raceHuman, mapEasternKingdoms, 60);
    hero.read();
    auto map = context.map(mapEasternKingdoms);
    auto guardian = creatureBeside(context, 16384, 90108);
    ref v = hero.session.character.state.values;
    const health = v.health;
    guardian.ai.castFor(28265, hero.session.state.guid, Yes.triggered);
    assert(v.health < health, "without its script it strikes");
    v.setHealth(health);
    context.worldData.spellScriptNames[28265] = "spell_scourge_strike";
    guardian.ai.castFor(28265, hero.session.state.guid, Yes.triggered);
    assert(v.health == health, "a player passed over");
}

/// The spells CMaNGOS's core scripts by id (`@spellIds`), with no `spell_scripts` row: the Deviate Fish's surprise,
/// a costume of the target's sex, a tribute of the user's race, Hourglass Sand taking the bronze affliction.
unittest
{
    import dmangos.content.itemeffects : DeviateFish;
    import dmangos.world.spells.auras : makeAura;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto fish = scripted(context, 8063, SpellEffect.dummy, "");
    foreach (surprise; DeviateFish.surprises)
        scripted(context, surprise, SpellEffect.applyAura, "", AuraType.dummy);
    auto costume = scripted(context, 24717, SpellEffect.scriptEffect, "", AuraType.none, ImplicitTarget.unitRaid);
    foreach (pirate; [24708u, 24709])
        scripted(context, pirate, SpellEffect.applyAura, "", AuraType.dummy);
    auto tribute = scripted(context, 24194, SpellEffect.scriptEffect, "");
    scripted(context, 24105, SpellEffect.applyAura, "", AuraType.dummy); // the human's
    auto sand = scripted(context, 23645, SpellEffect.dummy, "");
    auto bronze = scripted(context, 23170, SpellEffect.applyAura, "", AuraType.dummy);
    assert(8063 !in context.worldData.spellScriptNames);

    auto hero = loggedIn(context, db, 7, "Varian", here, AccountLevel.player, raceHuman, mapEasternKingdoms, 20);
    hero.read();
    auto session = hero.session.character;
    session.spells.castSpell(fish, SpellTargets(TargetFlags.self, 0), Yes.triggered, 0);
    size_t surprises;
    foreach (surprise; DeviateFish.surprises)
        surprises += session.hasAuraOf(surprise);
    assert(surprises == 1, "one surprise");

    const man = session.state.values.getByte!UNIT_FIELD_BYTES_0(2) == 0;
    session.spells.castSpell(costume, SpellTargets(TargetFlags.self, 0), Yes.triggered, 0);
    assert(session.hasAuraOf(man ? 24708 : 24709) && !session.hasAuraOf(man ? 24709 : 24708), "its own sex's pirate");

    session.spells.castSpell(tribute, SpellTargets(TargetFlags.self, 0), Yes.triggered, 0);
    assert(session.hasAuraOf(24105), "a human's blessing");

    session.auras.add(makeAura(bronze, session.state.guid, 63, 60_000, No.positive, [0, 0, 0]));
    session.spells.castSpell(sand, SpellTargets(TargetFlags.self, 0), Yes.triggered, 0);
    assert(!session.hasAuraOf(23170), "the affliction gone");
}

private bool tribalDeathBuffsItsClan()
{
    import dmangos.bytes : floatBits;
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : spellRadiusFormat;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto player = loggedIn(context, db, 7, "Varian", here);
    uint[spellRadiusFormat.length] radiusRow = [1, floatBits(20), 0, 0];
    context.editClientData.spellRadii = typeof(context.editClientData.spellRadii).parse(buildDbc(spellRadiusFormat, [radiusRow[]]),
        "SpellRadius.dbc");
    auto death = cast(SpellInfo*) scripted(context, 8603, SpellEffect.dummy, "spell_tribal_death",
        AuraType.none, ImplicitTarget.casterSource);
    death.casting.implicitTargetB[0] = ImplicitTarget.enumUnitsScriptAoeAtSrcLoc;
    death.casting.radiusIndex[0] = 1;
    scripted(context, 8602, SpellEffect.applyAura, "", AuraType.modDamageDone);
    auto dying = creatureBeside(context, 3921, 90901);
    auto avenger = creatureBeside(context, 3925, 90902);
    auto unrelated = creatureBeside(context, 3923, 90903);
    dying.takeDamage(uint.max);
    dying.ai.castFor(death.id, dying.guid, Yes.triggered);
    return avenger.auras.find(8602) !is null && unrelated.auras.find(8602) is null;
}

private bool silithidEggRollsItsSummons()
{

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto player = loggedIn(context, db, 7, "Varian", here);
    auto map = context.map(mapEasternKingdoms);
    map.random.seed(42);
    enum uint common = 3503, rare = 99003;
    creatureBeside(context, common, 90901);
    creatureBeside(context, rare, 90902);
    auto egg = SpellInfo(5166);
    foreach (i; 1 .. 3)
    {
        egg.effect[i] = SpellEffect.summonWild;
        egg.implicitTargetA[i] = ImplicitTarget.locationCasterDest;
        egg.miscValue[i] = i == 1 ? common : rare;
    }
    context.worldData.spells.byId[egg.id] = egg;
    auto session = player.session.character;
    foreach (_; 0 .. 24)
        session.spells.castSpell(egg.id in context.worldData.spells.byId, SpellTargets(TargetFlags.self, 0), Yes.triggered, 0);

    uint commonCount, rareCount;
    foreach (creature; map.creaturesNear(here, 20))
    {
        commonCount += creature.spawn.entry == common;
        rareCount += creature.spawn.entry == rare;
    }
    return commonCount > 10 && commonCount < 25 && rareCount < 5;
}

private bool fireworkStartsAtItsLauncher()
{
    import dmangos.world.data.worlddata : SpellScriptObject;
    import dmangos.world.objects.gameobject : GameObjectSpawn, GameObjectTemplate, GameObjectType;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto map = context.map(mapEasternKingdoms);
    auto player = loggedIn(context, db, 7, "Varian", here);
    enum uint launcher = 180771, rocket = 15882;
    auto template_ = cast() context.worldData.creatureTemplates[creatureInnkeeper];
    template_.entry = rocket;
    context.worldData.creatureTemplates[rocket] = template_;
    context.worldData.gameObjectTemplates[launcher] = GameObjectTemplate(entry: launcher, type: GameObjectType.spellFocus);
    const row = GameObjectSpawn(guid: 90902, entry: launcher, x: here.x + 5, y: here.y, z: here.z);
    auto object = context.objectFactory.make(row);
    map.addObject(object);
    auto spell = SpellInfo(26286); // Small Red Rocket
    spell.effect = [SpellEffect.activateObject, SpellEffect.summonWild, SpellEffect.none];
    spell.implicitTargetA = [ImplicitTarget.gameobjectScriptNearCaster, ImplicitTarget.locationScriptNearCaster,
        ImplicitTarget.none];
    spell.miscValue = [1, rocket, 0];
    context.worldData.spells.byId[spell.id] = spell;
    context.worldData.spellScriptObjects[spell.id] = [SpellScriptObject(launcher, 0)];
    player.session.character.spells.castSpell(spell.id in context.worldData.spells.byId, SpellTargets(TargetFlags.self, 0), Yes.triggered, 0);
    foreach (creature; map.creaturesNear(object.position, 1))
        if (creature.spawn.entry == rocket)
            return true;
    return false;
}

unittest
{
    import std.format : format;

    const tribal = tribalDeathBuffsItsClan();
    const egg = silithidEggRollsItsSummons();
    const firework = fireworkStartsAtItsLauncher();
    assert(tribal && egg && firework, format!"tribal death buff: %s, silithid egg rolls: %s, firework launcher: %s"(
        tribal, egg, firework));
}

/// The script calls of 2026-12-13: a creature's swing at a share of its own attack time, a unit's power and most
/// power, a creature's power and health set, a value kept on an aura and given back as it ends, another creature
/// mounted and turned, a player thrown, the auras of a spell counted by caster, a cast stopped, a creature's swings'
/// school and its school immunities, turned to an angle, its facing held.
unittest
{
    import std.math : isClose, PI;
    import dmangos.scripting.api : ActionResult, EntityRef;
    import dmangos.world.spells.auras : makeAura;
    static import dmangos.world.spells.scriptactions;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto hero = loggedIn(context, db, 7, "Varian", here);
    hero.read();
    auto map = context.map(mapEasternKingdoms);
    auto prince = creatureBeside(context, 15690, 90911);
    const own = prince.values.get!UNIT_FIELD_BASEATTACKTIME;
    prince.ai.hostAttackTimePercent(67);
    prince.refreshAuraMovement(map);
    assert(prince.values.get!UNIT_FIELD_BASEATTACKTIME == cast(uint)(own * 67 / 100), "two thirds of its swing");
    prince.ai.hostAttackTimePercent(100);
    prince.refreshAuraMovement(map);
    assert(prince.values.get!UNIT_FIELD_BASEATTACKTIME == own, "its own again");

    prince.values.setMaxPower(0, 1000u);
    prince.values.setPower(0, 1000u);
    const self = EntityRef(prince.guid);
    assert(prince.ai.hostMaxPowerOf(self, 0) == 1000 && prince.ai.hostPowerOf(EntityRef.init, 0) == 1000);
    assert(prince.ai.hostSetPowerOf(self, 0, 900) == ActionResult.ok && prince.values.power(0) == 900, "a tenth spent");
    prince.ai.hostSetPowerOf(self, 0, 5000);
    assert(prince.values.power(0) == 1000, "never above its most");
    prince.values.setMaxPower(1, 0u);
    assert(prince.ai.hostPowerOf(self, 1) == -1, "none of a power it has no pool of");

    assert(dmangos.world.spells.scriptactions.setCreatureHealth(map, self, 0) == ActionResult.ok);
    assert(prince.values.health == 1, "at least one health");
    dmangos.world.spells.scriptactions.setCreatureHealth(map, self, uint.max);
    assert(prince.values.health == prince.values.maxHealth, "at most its most");

    auto marker = scripted(context, 30843, SpellEffect.applyAura, "", AuraType.dummy);
    auto session = hero.session.character;
    const player = EntityRef(session.state.guid);
    assert(dmangos.world.spells.scriptactions.setAuraValue(map, player, 30843, 1234) == ActionResult.notHere);
    session.auras.add(makeAura(marker, prince.guid, 70, 7000, No.positive, [0, 0, 0]));
    assert(dmangos.world.spells.scriptactions.setAuraValue(map, player, 30843, 1234) == ActionResult.ok);
    assert(map.unit(session.state.guid).auraSet.find(30843).scriptValue == 1234, "kept on the aura");
    assert(dmangos.world.spells.scriptactions.auraCount(map, player, 30843) == 1);
    session.auras.add(makeAura(marker, session.state.guid, 70, 7000, No.positive, [0, 0, 0]));
    assert(dmangos.world.spells.scriptactions.auraCount(map, player, 30843) == 2, "one from each caster");
    assert(dmangos.world.spells.scriptactions.interruptCast(map, self) == ActionResult.ok);
    assert(dmangos.world.spells.scriptactions.interruptCast(map, EntityRef(0xdead)) == ActionResult.notHere);

    prince.ai.hostMeleeSchool(4);
    prince.ai.hostSchoolImmunity(1 << 4, on: true);
    assert(prince.fighter.damageSchool[0] == 4 && (prince.fighter.immune.schools & (1 << 4)), "frost swings, no frost");
    prince.ai.hostSchoolImmunity(1 << 4, on: false);
    assert(!(prince.fighter.immune.schools & (1 << 4)), "frost again");

    prince.ai.hostMount(14576);
    assert(prince.values.get!UNIT_FIELD_MOUNTDISPLAYID == 14576, "mounted");
    prince.ai.scriptFaceTo(1.5f);
    prince.tick(map, 1000);
    assert(isClose(prince.position.orientation, 1.5f, 1e-3), "turned");
    prince.ai.hostFaceAngle(-0.5f);
    prince.tick(map, 1000);
    assert(isClose(prince.position.orientation, 2 * PI - 0.5f, 1e-3), "turned to an angle, kept in a circle");
    prince.ai.hostHoldFacing(on: true);
    assert(prince.ai.facingHeld && prince.values.get!UNIT_FIELD_TARGET == 0, "its facing held, no target shown");
    prince.ai.hostHoldFacing(on: false);
    assert(!prince.ai.facingHeld, "let go");

    import std.algorithm.searching : canFind;

    hero.read();
    assert(dmangos.world.spells.scriptactions.knockBack(map, self, 1, 15, 15) == ActionResult.notAllowed, "players only");
    assert(dmangos.world.spells.scriptactions.knockBack(map, player, 1, 15, 15) == ActionResult.ok);
    assert(opcodesOf(hero.read()).canFind(Opcode.SMSG_MOVE_KNOCK_BACK), "thrown");
}

/// The Kodo Kombobulator (`spell_kodo_kombobulator`): only at an aged, dying or ancient kodo; at another creature, an
/// invalid target.
unittest
{
    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto kombobulator = scripted(context, 18153, SpellEffect.dummy, "spell_kodo_kombobulator", AuraType.none,
        ImplicitTarget.unit);
    auto tamer = loggedIn(context, db, 7, "Varian", here, AccountLevel.player, raceHuman, mapEasternKingdoms, 30);
    tamer.read();
    auto session = tamer.session.character;
    auto wrong = creatureBeside(context, 4703, 90120);
    auto kodo = creatureBeside(context, 4700, 90121); // an Aged Kodo
    assert(session.spells.castSpell(kombobulator, SpellTargets(TargetFlags.unit, wrong.guid), Yes.triggered, 0)
        == SpellCastResult.badTargets);
    assert(session.spells.castSpell(kombobulator, SpellTargets(TargetFlags.unit, kodo.guid), Yes.triggered, 0)
        == SpellCastResult.ok);
}

/**
 * The Sentry Totem's scripts (`spell_sentry_totem`, `npc_sentry_totem`, content/spells.d) on the hooks they use: the
 * shaman sees from its air totem (`totemOf`, `seeFrom`); the buff clicked off is kept, the sight switched
 * (`AuraCancelling` refused, `sightOf`); the totem taken away by another put down in its slot (`Unsummoned`): the
 * buff and the sight go.
 */
unittest
{
    auto db = newDatabase();
    auto context = newCreationContext(db);
    enum uint sentry = 6495, totemEntry = 3968;
    auto t = cast() context.worldData.creatureTemplates[creatureInnkeeper];
    t.entry = totemEntry;
    context.worldData.creatureTemplates[totemEntry] = t;
    context.worldData.creatureScriptNames[totemEntry] = "npc_sentry_totem";
    auto spell = SpellInfo(sentry);
    spell.effect[0] = SpellEffect.summonTotemSlot4;
    spell.miscValue[0] = totemEntry;
    spell.effect[1] = SpellEffect.applyAura;
    spell.implicitTargetA[1] = ImplicitTarget.caster;
    spell.casting.applyAuraName[1] = AuraType.dummy;
    context.worldData.spells.byId[sentry] = spell;
    context.worldData.spellScriptNames[sentry] = "spell_sentry_totem";
    auto shaman = loggedIn(context, db, 7, "Varian", here);
    shaman.read();
    auto me = shaman.session.character;
    void put()
    {
        me.spells.castSpell(sentry in context.worldData.spells.byId, SpellTargets(TargetFlags.self, 0), Yes.triggered,
            0);
    }
    void click()
    {
        ByteWriter b;
        b.put(sentry);
        shaman.write(Opcode.CMSG_CANCEL_AURA, b.data);
    }
    ulong sight() { return me.state.values.farSight; }

    put();
    const first = me.pets.totems[3];
    assert(first && me.state.auras.find(sentry) !is null, "the totem in the air slot, the buff on the shaman");
    assert(sight() == first, "seeing from the totem");
    click();
    assert(me.state.auras.find(sentry) !is null && sight() == 0, "clicked: the buff kept, the shaman's own sight");
    click();
    assert(sight() == first, "clicked again: the totem's");
    put();
    assert(me.pets.totems[3] != first && context.map(mapEasternKingdoms).creatureAt(first) is null, "the first gone");
    assert(me.state.auras.find(sentry) !is null && sight() == me.pets.totems[3], "the new one's buff and sight");
    me.pets.unsummonTotems();
    assert(me.state.auras.find(sentry) is null && sight() == 0, "taken away: the buff and the sight gone");
}
