/// 3.3.5a's blows and fights: parry haste, crushing blows, and the creatures that neither move, fight nor die.
module dmangos.world.tests.wrathcombat;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk):

import dmangos.scripting : msecs, seconds;
import dmangos.world.combat : AttackType, Fighter, MeleeDamage, MeleeHitOutcome, VictimState;
import dmangos.world.combat.unit : Blow, dealDamage, UnitRef;
import dmangos.world.objects.movement : Position;
import dmangos.world.tests.realscriptkit_raids : classPaladin, classWarrior, Scene;
import dmangos.world.tests.realspelltests : haveRealData;

private enum uint northrend = 571;
private enum Position plain = Position(5792.4, -3015.4, 286.4);

/// Taunt, Death Grip and Hand of Reckoning share one Wrath encounter's diminishing returns.
unittest
{
    import dmangos.bytes : ByteReader, ByteWriter;
    import dmangos.protocol.opcodes : Opcode;
    import dmangos.world.spells.casting : SpellMissInfo;
    import dmangos.world.spells.classspells : CustomValues;
    import dmangos.world.spells.ids : AuraType;
    import dmangos.world.tests.testclient : bodyOf;

    if (!haveRealData())
        return;
    enum uint marrowgar = 36612, taunt = 355, deathGripTaunt = 51399, reckoning = 62124;
    enum ubyte deathKnight = 6;
    auto party = new Scene(northrend, plain, [classWarrior, deathKnight, classPaladin], 80);
    auto boss = party.summon(marrowgar, Position(plain.x + 3, plain.y, plain.z));
    assert(boss.diminishesTaunts(), "the served Marrowgar template needs the encounter flag");
    const reliable = CustomValues(alwaysHits: true);
    foreach (i, duration; [3000, 1950, 1267, 823, 535])
    {
        const tank = i % 2, spell = tank ? deathGripTaunt : taunt;
        const guid = party.hero(tank).guid;
        party.heroes[tank].session.character.classRules.castCustom(spell, boss.guid, reliable);
        auto aura = boss.auras.find(spell, guid);
        assert(aura !is null && aura.duration == duration, "five taunts have successively shorter durations");
        assert(boss.ai.currentVictim == guid, "each of the five taunts, including Death Grip, moves threat");
        assert(boss.ai.tauntedBy() == guid, "the most recent taunt holds the target");
    }

    // Both the active auras and the number of taunts transfer with the creature.
    ByteWriter saved;
    boss.saveState(saved, party.w.context.serverTime());
    boss.resetTauntReturns();
    auto input = ByteReader(saved.data);
    boss.loadState(input, party.w.context.serverTime(), (uint id) => party.w.context.worldData.spells.spell(id));
    assert(input.empty && boss.resistsRepeatedTaunts());
    auto next = party.heroes[2].session.character;
    const threat = boss.ai.threatOf(next.state.guid);
    const previousVictim = boss.ai.currentVictim;
    next.spells.castTriggeredAt(reckoning, boss.guid);
    auto miss = bodyOf(party.heroes[2].read(), Opcode.SMSG_SPELLLOGMISS);
    assert(miss.length && miss[$ - 1] == SpellMissInfo.immune, "the sixth cast is shown as immune");
    assert(boss.auras.find(reckoning, next.state.guid) is null && boss.ai.threatOf(next.state.guid) == threat
        && boss.ai.currentVictim == previousVictim, "an immune taunt must not take over the target");
    next.classRules.castCustom(reckoning, boss.guid, reliable);
    miss = bodyOf(party.heroes[2].read(), Opcode.SMSG_SPELLLOGMISS);
    assert(miss.length && miss[$ - 1] == SpellMissInfo.immune && boss.ai.currentVictim == previousVictim);

    foreach (_; 0 .. 16)
        if (boss.auras.has(AuraType.modTaunt))
            party.run(200.msecs);
    assert(!boss.auras.has(AuraType.modTaunt));
    party.w.now += 14_999.msecs;
    assert(boss.resistsRepeatedTaunts(), "the reset starts when the last aura ends");
    party.w.now += 1.msecs;
    assert(!boss.resistsRepeatedTaunts());
    next.classRules.castCustom(reckoning, boss.guid, reliable);
    const recovered = boss.auras.find(reckoning, next.state.guid);
    assert(recovered !is null && recovered.duration == 3000 && boss.ai.currentVictim == next.state.guid,
        "reset restores a full-duration taunt and the threat effect");

    auto ordinary = party.summon(6, Position(plain.x - 3, plain.y, plain.z));
    assert(!ordinary.diminishesTaunts());
    foreach (i; 0 .. 7)
    {
        const tank = i % 2;
        const spell = tank ? deathGripTaunt : taunt;
        party.heroes[tank].session.character.classRules.castCustom(spell, ordinary.guid, reliable);
        const aura = ordinary.auras.find(spell, party.hero(tank).guid);
        assert(aura !is null && aura.duration == 3000, "an unflagged creature never diminishes taunts");
    }
}

/// Only a blow it parried hastens a player's next swing.
unittest
{
    if (!haveRealData())
        return;
    auto party = new Scene(northrend, plain, 1, classPaladin, 80);
    auto melee = party.heroes[0].session.character.melee;
    const full = party.hero.stats.attackTime[AttackType.mainHand];
    melee.attackTimer[AttackType.mainHand] = full;
    MeleeDamage hit;
    hit.outcome = MeleeHitOutcome.normal;
    hit.targetState = VictimState.normal;
    dealDamage(UnitRef.init, party.heroUnit, 1, Blow.swing(hit));
    dealDamage(UnitRef.init, party.heroUnit, 1, Blow.spell());
    assert(melee.attackTimer[AttackType.mainHand] == full, "a blow not parried hastened the next swing");
    hit.outcome = MeleeHitOutcome.parry;
    hit.targetState = VictimState.parry;
    dealDamage(UnitRef.init, party.heroUnit, 0, Blow.swing(hit));
    assert(melee.attackTimer[AttackType.mainHand] < full, "a parry did not");
}

/// A creature three levels above does not crush; four above does.
unittest
{
    import dmangos.world.combat : crushChance;

    Fighter tank, boss;
    tank.player = true;
    tank.level = 80;
    tank.defenseSkill = tank.defenseSkillMax = 400;
    boss.level = 83;
    assert(crushChance(boss, tank, AttackType.mainHand) == 0);
    boss.level = 84;
    assert(crushChance(boss, tank, AttackType.mainHand) == 25);
}

/// A training dummy stands, never dies, never fights, and lets its attacker go a few seconds after the last blow.
unittest
{
    if (!haveRealData())
        return;
    enum uint dummy = 31_146;
    auto party = new Scene(northrend, plain, 1, classPaladin, 80);
    auto target = party.summon(dummy, Position(plain.x + 2, plain.y, plain.z));
    auto me = party.heroes[0].session.character;
    dealDamage(party.heroUnit, party.map.unitOf(target), 100_000_000, Blow.spell());
    assert(target.alive, "killed");
    assert(me.melee.inCombat);
    party.run(4.seconds);
    assert(me.melee.inCombat, "let go at once");
    party.run(4.seconds);
    assert(!me.melee.inCombat, "still in combat with a dummy");
    assert(target.immobilized && !target.ai.inCombat);
}
