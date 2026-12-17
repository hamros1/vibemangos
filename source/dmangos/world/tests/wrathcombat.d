/// 3.3.5a's blows and fights: parry haste, crushing blows, and the creatures that neither move, fight nor die.
module dmangos.world.tests.wrathcombat;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk):

import dmangos.scripting : seconds;
import dmangos.world.combat : AttackType, Fighter, MeleeDamage, MeleeHitOutcome, VictimState;
import dmangos.world.combat.unit : Blow, dealDamage, UnitRef;
import dmangos.world.objects.movement : Position;
import dmangos.world.tests.realscriptkit_raids : classPaladin, Scene;
import dmangos.world.tests.realspelltests : haveRealData;

private enum uint northrend = 571;
private enum Position plain = Position(5792.4, -3015.4, 286.4);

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
