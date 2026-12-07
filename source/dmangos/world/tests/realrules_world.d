/**
 * The rules of docs/FORMULAS.md for creatures, instances and professions, tested on the real data (the client's DBC
 * files, Blizzard's tables beside them, the world database): real recipes, creatures and dungeons, asserting the
 * sourced numbers. Run only where `DMANGOS_REAL_DATA` names the data (`dmangos.world.tests.realspelltests`). Skinning's
 * and fishing's, which reach into a character's own state, are in `dmangos.world.character`.
 */
module dmangos.world.tests.realrules_world;

import std.typecons : Flag, No, Yes;

import dmangos.world.objects.movement : Position;
import dmangos.world.spells.casting : SpellCastResult;

version (unittest):

import core.time : minutes;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.session.opcodes : Opcode;
import dmangos.world.tests.realspelltests : haveRealData, RealWorld;
import dmangos.world.objects.updatefields;

enum ubyte classWarriorId = 1;

/// Crafting: Linen Bandage (3275) is yellow at 30 and grey at 60 in SkillLineAbility.dbc, its chance falling evenly
/// between them (half at its green 45).
unittest
{
    import dmangos.world.character.enchanting : craftSkillChance;

    if (!haveRealData())
        return;
    auto w = RealWorld.make();
    bool found;
    foreach (ability; w.context.clientData.abilitiesForSpell(3275))
    {
        found = true;
        assert(ability.minValue == 30 && ability.maxValue == 60, "Linen Bandage: yellow 30, grey 60");
        const at = (uint skill) => craftSkillChance(skill, ability.maxValue, ability.minValue);
        assert(at(1) == 1000 && at(29) == 1000, "orange: always");
        assert(at(30) == 1000 && at(45) == 500 && at(54) == 200, "yellow to green: (60 - skill) / 30");
        assert(at(59) == 33 && at(60) == 0, "grey: never");
    }
    assert(found);
}

/// The aggro radius: 45 yards at most, reached 25 levels below the creature; a yard a level; 5 yards at least.
unittest
{
    if (!haveRealData())
        return;
    auto w = RealWorld.make();
    auto low = w.character(1, "Peasant", classWarriorId, 1, []);
    enum uint mountainBoar = 1190;
    auto boar = cast(Creature) w.context.map(0).findObject(w.enemy(low, mountainBoar));
    assert(boar.template_.detection == 18);
    auto who = low.session.character.unit;
    boar.values.setLevel(1u);
    assert(boar.ai.aggroRangeFor(who) == 18, "the same level: its detection range");
    boar.values.setLevel(11u);
    assert(boar.ai.aggroRangeFor(who) == 28, "ten levels above: ten yards more");
    boar.values.setLevel(60u);
    assert(boar.ai.aggroRangeFor(who) == 45, "59 levels above: the 45 yard cap");
    auto high = w.character(2, "Hero", classWarriorId, 60, []);
    boar.values.setLevel(10u);
    assert(boar.ai.aggroRangeFor(high.session.character.unit) == 5, "50 levels below: melee range");
}

/// The leash: a creature chases 11 s up to level 29, 12 s from 30, 13 s from 40, 14 s from 45 and 15 s from 50.
unittest
{
    import dmangos.world.creatures.ai : pursuitTime;

    if (!haveRealData())
        return;
    auto w = RealWorld.make();
    const boar = 1190 in w.context.worldData.creatureTemplates;     // Mountain Boar, 10-11
    const ogre = 2287 in w.context.worldData.creatureTemplates;     // Crushridge Warmonger, 34-35 (Alterac Mountains)
    assert(boar !is null && ogre !is null);
    assert(pursuitTime(boar.minLevel) == 11_000 && pursuitTime(ogre.minLevel) == 12_000);
}

/// Raid resets: MapDifficulty's intervals, as patch 1.9.0 set them: Molten Core 7 days, Zul'Gurub 3, Onyxia 5; a
/// dungeon none.
unittest
{
    if (!haveRealData())
        return;
    auto w = RealWorld.make();
    bool known;
    if (w.context.clientData.resetIntervalDays(409, known) == 0 && !known)
        return; // no data/instance-resets.csv: instance_template's (tools/fetch-instance-resets.py)
    assert(w.context.dungeons.raidResetDays(409) == 7 && w.context.dungeons.raidResetDays(469) == 7 && w.context.dungeons.raidResetDays(533) == 7);
    assert(w.context.dungeons.raidResetDays(309) == 3 && w.context.dungeons.raidResetDays(509) == 3);
    assert(w.context.dungeons.raidResetDays(249) == 5);
    assert(w.context.clientData.resetIntervalDays(36, known) == 0 && known, "the Deadmines: no lockout");
}

/// Five new dungeon copies an hour: the sixth is refused (`TRANSFER_ABORT_TOO_MANY_INSTANCES`), going back into one
/// of the five is not, and an hour on there is room again.
unittest
{
    if (!haveRealData())
        return;
    auto w = RealWorld.make();
    auto c = w.character(1, "Delver", classWarriorId, 60, []);
    auto me = c.session.character;
    // The Deadmines, Wailing Caverns, Shadowfang Keep, Ragefire Chasm, Blackfathom Deeps, the Stockade.
    static immutable uint[6] dungeons = [36, 43, 33, 389, 48, 34];
    bool enter(uint mapId)
    {
        const trigger = w.context.worldData.mapEntranceTrigger(mapId, w.context.clientData);
        assert(trigger !is null);
        c.read();
        const went = me.travel.teleportTo(mapId, Position(trigger.x, trigger.y, trigger.z,
            trigger.orientation));
        bool aborted;
        foreach (p; c.read())
            aborted = aborted || (p.opcode == Opcode.SMSG_TRANSFER_ABORTED && p.body_.length && p.body_[0] == 0x03);
        if (went)
            c.write(Opcode.MSG_MOVE_WORLDPORT_ACK, null);
        c.read();
        assert(went != aborted);
        return went;
    }
    foreach (d; dungeons[0 .. 5])
        assert(enter(d), "five copies");
    assert(!enter(dungeons[5]), "a sixth within the hour");
    assert(enter(dungeons[0]), "back into the first copy");
    w.now += 61.minutes;
    assert(enter(dungeons[5]), "an hour on");
}

/**
 * A creature's own auras: its addon's (`creature_template_addon`), put on it at its first tick, and those that proc as
 * it is struck. Surena Caledon (881) has Frost Armor (12544) from her addon; a player's swing that lands on her
 * chills them (Chill, 6136), as Frost Armor's proc says.
 */
unittest
{
    if (!haveRealData())
        return;
    import dmangos.world.combat : MeleeDamage, MeleeHitOutcome;
    import dmangos.world.combat.unit : Blow, dealDamage;

    enum uint surena = 881, frostArmor = 12_544, chill = 6136;
    auto w = RealWorld.make();
    auto hero = w.character(1, "Hero", classWarriorId, 9, []); // her level: far above her, her spells miss
    auto map = w.context.map(0);
    auto her = cast(Creature) map.findObject(w.enemy(hero, surena));
    her.tick(map, 100);
    assert(her.auras.find(frostArmor) !is null, "no Frost Armor from her addon");
    auto player = hero.session.character;
    assert(player.state.auras.find(chill) is null);
    MeleeDamage d;
    d.attacker = player.state.guid;
    d.target = her.guid;
    d.outcome = MeleeHitOutcome.normal;
    d.damage = 20;
    // (Her Chill is a spell at them, which may miss: a few swings.)
    foreach (_; 0 .. 10)
    {
        dealDamage(player.unit, map.unit(her.guid), d.damage, Blow.swing(d));
        hero.read();
        if (player.state.auras.find(chill) !is null)
            break;
    }
    assert(player.state.auras.find(chill) !is null, "her Frost Armor did not chill the one who struck her");
}

/**
 * Invisibility hides a player from enemies who cannot see through it, as stealth does from those who do not detect
 * it: a human under Lesser Invisibility (3680, its potion's) leaves an orc's sight, and Detect Lesser Invisibility
 * (132) on the orc brings it back. Its own side still sees it.
 */
unittest
{
    if (!haveRealData())
        return;
    import core.time : msecs;
    import std.algorithm.searching : canFind;
    import dmangos.world.tests.testdata : raceOrc;

    enum uint lesserInvisibility = 3680, detectLesser = 132;
    auto w = RealWorld.make();
    auto human = w.character(1, "Hider", classWarriorId, 30, []);
    auto friend = w.character(2, "Friend", classWarriorId, 30, []);
    auto orc = w.character(3, "Seeker", classWarriorId, 30, [], raceOrc);
    auto map = w.context.map(0);
    void settle()
    {
        foreach (_; 0 .. 4)
        {
            w.now += 600.msecs;
            w.context.update(w.now);
        }
        foreach (c; [&human, &friend, &orc])
            c.read();
    }
    const hider = human.session.character.state.guid;
    settle();
    assert(map.knownTo(orc.session.character.state.guid).canFind(hider), "the orc does not see the human at all");
    assert(w.cast_(human, lesserInvisibility) == SpellCastResult.ok);
    settle();
    assert(human.session.character.state.auras.find(lesserInvisibility) !is null, "not invisible");
    assert(!map.knownTo(orc.session.character.state.guid).canFind(hider), "the orc sees the invisible human");
    assert(map.knownTo(friend.session.character.state.guid).canFind(hider), "its own side lost the invisible human");
    {
        import dmangos.world.spells.casting : SpellTargets, TargetFlags;

        auto seeker = orc.session.character;
        seeker.spells.castSpell(w.context.worldData.spells.spell(detectLesser), SpellTargets(TargetFlags.self,
            seeker.state.guid), Yes.triggered, 0); // a warlock's, given to the orc
    }
    settle();
    assert(orc.session.character.state.auras.find(detectLesser) !is null, "no Detect Lesser Invisibility");
    assert(map.knownTo(orc.session.character.state.guid).canFind(hider), "Detect Lesser Invisibility does not see it");
}

/**
 * A stealthed rogue edging up to a Venture Co. Lookout (7307) from in front is first near enough to put it on its
 * guard, not to be seen: its script calls out (-1010007 or -1010008, `StealthAlert`). Nearer still it sees the rogue.
 */
unittest
{
    if (!haveRealData())
        return;
    import std.math : cos, sin;
    import dmangos.world.session.packets : ClientTeleportAck;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;

    enum uint lookout = 7307, stealth = 1784;
    enum ubyte classRogue = 4;
    auto w = RealWorld.make();
    auto rogue = w.character(1, "Sneak", classRogue, 23, []);
    auto map = w.context.map(0);
    auto it = cast(Creature) map.findObject(w.enemy(rogue, lookout));
    it.tick(map, 100);
    auto me = rogue.session.character;
    me.spells.castSpell(w.context.worldData.spells.spell(stealth), SpellTargets(TargetFlags.self, me.state.guid), Yes.triggered, 0);
    assert(me.state.auras.find(stealth) !is null, "not stealthed");
    rogue.read();
    const facing = it.position.orientation;
    bool alerted, seen;
    foreach_reverse (yards; 2 .. 30)
    {
        auto at = it.position;
        at.x += yards * cos(facing);
        at.y += yards * sin(facing);
        me.travel.teleportTo(0, at, null, 0, Yes.checked);
        rogue.write(Opcode.MSG_MOVE_TELEPORT_ACK, ClientTeleportAck(me.state.guid, 0, 0));
        it.ai.moveInLineOfSight(map.unit(me.state.guid), map);
        foreach (p; rogue.read())
            if (p.opcode == Opcode.SMSG_MESSAGECHAT && !it.ai.inCombat) // its alert, not an aggro line
                alerted = true;
        if (it.ai.inCombat)
        {
            seen = true;
            break;
        }
    }
    assert(alerted, "the lookout never called out at the rogue it almost saw");
    assert(seen, "the lookout never saw the rogue in front of it");
}

/**
 * Phases (3.3.5a's rule, set here by hand): a hostile creature of another phase does not notice a player walking up
 * to it; once the player shares its phase, it does.
 */
unittest
{
    if (!haveRealData())
        return;
    import std.math : cos, sin;
    import dmangos.world.objects : counterOf, highGuidOf, makeGuid;
    import dmangos.world.session.packets : ClientTeleportAck;

    enum uint lookout = 7307;
    auto w = RealWorld.make();
    auto walker = w.character(1, "Walker", 1, 23, []);
    auto map = w.context.map(0);
    auto it = cast(Creature) map.findObject(w.enemy(walker, lookout));
    it.tick(map, 100);
    map.spawnPhaseMasks = [makeGuid(highGuidOf(it.guid), counterOf(it.guid)): 2u];
    auto me = walker.session.character;
    auto at = it.position;
    at.x += 3 * cos(at.orientation);
    at.y += 3 * sin(at.orientation);
    me.travel.teleportTo(0, at, null, 0, Yes.checked);
    walker.write(Opcode.MSG_MOVE_TELEPORT_ACK, ClientTeleportAck(me.state.guid, 0, 0));
    it.ai.moveInLineOfSight(map.unit(me.state.guid), map);
    assert(!it.ai.inCombat, "a creature of another phase noticed the player");
    me.state.phaseMask = 1 | 2;
    it.ai.moveInLineOfSight(map.unit(me.state.guid), map);
    assert(it.ai.inCombat, "the player shares its phase now, three yards in front of it");
}
