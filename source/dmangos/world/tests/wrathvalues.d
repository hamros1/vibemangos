/// What 3.3.5a's world data give the engine: closing times in milliseconds, markers that stay unseen, ore veins of one
/// load, who attacks on sight, who gives experience, who cannot be held, and how far off a creature notices.
module dmangos.world.tests.wrathvalues;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk):

import std.format : format;
import std.math : abs;

import dmangos.scripting : seconds;
import dmangos.world.objects.movement : Position;
import dmangos.world.objects.updatefields : UNIT_FIELD_DISPLAYID;
import dmangos.world.tests.realscriptkit_raids : classPaladin, Scene;
import dmangos.world.tests.realspelltests : haveRealData;

private enum uint northrend = 571;
private enum plain = Position(5792.4, -3015.4, 286.4);

/// A cage stands open ten minutes, not nine seconds, and the old world's doors close by the same measure.
unittest
{
    if (!haveRealData())
        return;
    enum uint jotunheimCage = 192_135;
    auto party = new Scene(northrend, plain, [classPaladin], 80);
    const world = party.w.context.worldData;
    const cage = jotunheimCage in world.gameObjectTemplates;
    assert(cage !is null && cage.goober.autoClose == 600_000, format!"%s"(cage.goober.autoClose));
    foreach (entry, ref t; world.gameObjectTemplates)
        if (t.type == 0 && t.door.autoClose > 0) // no door in the old format: seconds times 0x10000
            assert(t.door.autoClose < 0x10000 || t.door.autoClose % 0x10000, format!"door %s: %s"(entry, t.door.autoClose));
}

/// The world's triggers wear their invisible model, whichever beside it comes first; a soldier wears his own.
unittest
{
    if (!haveRealData())
        return;
    auto party = new Scene(northrend, plain, [classPaladin], 80);
    static immutable uint[2] markers = [15_384, 23_837];
    foreach (entry; markers)
        foreach (n; 0 .. 4)
        {
            const shown = party.summon(entry, plain).values.get!UNIT_FIELD_DISPLAYID;
            assert(shown == 11_686, format!"%s shows %s"(entry, shown));
        }
    assert(party.summon(24_938, plain).values.get!UNIT_FIELD_DISPLAYID == 22_911, "the Shattered Sun Marksman is unseen");
}

/// Copper, iron and cobalt give one load; creatures out of play give no experience and leave players alone.
unittest
{
    import dmangos.world.creatures.creature : CreatureExtraFlag;

    if (!haveRealData())
        return;
    auto party = new Scene(northrend, plain, [classPaladin], 80);
    const world = party.w.context.worldData;
    static immutable uint[3] veins = [1731, 1735, 189_978];
    foreach (vein; veins)
        assert(world.gameObjectTemplates[vein].data[4 .. 6] == [1, 1], format!"%s"(vein));
    size_t peaceful, worthless;
    foreach (entry, ref t; world.creatureTemplates)
    {
        peaceful += (t.extraFlags & CreatureExtraFlag.noAggroOnSight) != 0;
        worthless += (t.staticFlags1 & 2) != 0;
    }
    assert(peaceful > 1400 && worthless > 6000, format!"%s leave players alone, %s give nothing"(peaceful, worthless));
}

/// What hides or shows a player to creatures changes how near it may come, but never under melee range.
unittest
{
    if (!haveRealData())
        return;
    enum uint cologne = 41_233; // "Creatures of all kinds will be certain to notice you from afar"
    enum uint general = 10_363; // Drakkisath: what he deals a blow is checked too
    auto party = new Scene(northrend, plain, [classPaladin], 60);
    auto boss = party.summon(general, plain);
    const usual = boss.ai.attackDistanceTo(party.heroUnit.fighter);
    party.castTriggered(0, cologne, party.hero.guid);
    auto target = party.heroUnit.fighter;
    assert(target.noticedFrom >= 10 && target.noticedFrom <= 11, format!"%s"(target.noticedFrom));
    assert(abs(boss.ai.attackDistanceTo(target) - usual - target.noticedFrom) < 0.01f);
    target.noticedFrom = -100;
    assert(boss.ai.attackDistanceTo(target) == 5);
    assert(boss.template_.minMeleeDmg > 1000, format!"%s"(boss.template_.minMeleeDmg));
}

/// A foe ten levels above crushes; Illidan never does.
unittest
{
    import dmangos.world.combat : AttackType, MeleeHitOutcome, rollMeleeOutcome;

    if (!haveRealData())
        return;
    enum uint illidan = 22_917;
    auto party = new Scene(northrend, plain, [classPaladin], 60);
    auto boss = party.summon(illidan, plain).fighter;
    assert(boss.neverCrushes, "Illidan's row lets him crush");
    boss.worldBoss = false;
    boss.level = 70;
    foreach (never; [true, false])
    {
        boss.neverCrushes = never;
        size_t crushes;
        foreach (uint roll; 1 .. 10_001)
            crushes += rollMeleeOutcome(boss, party.heroUnit.fighter, AttackType.mainHand, roll) == MeleeHitOutcome.crushing;
        assert((crushes == 0) == never, format!"%s: %s"(never, crushes));
    }
}
