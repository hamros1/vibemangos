/// 3.3.5a's gadgets and toys (`content/wrathgadgets.d`), on the installed client data and world.
module dmangos.world.tests.wrathgadgets;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk):

import std.algorithm : any;
import std.range : iota;

import dmangos.scripting : seconds;
import dmangos.world.core.defines : Power;
import dmangos.world.objects.movement : Position;
import dmangos.world.tests.realscriptkit_raids : classPaladin, Scene;
import dmangos.world.tests.realspelltests : haveRealData;

private enum uint northrend = 571;
private immutable Position arena = Position(5792.4, -3015.4, 286.4);

/// A Scroll of Recall II is sure up to level 70, and loses its reader above it: a paladin on the Alliance's side.
unittest
{
    if (!haveRealData())
        return;
    enum uint scroll = 60_320, lost = 60_444, allianceSpots = 60_323;
    foreach (level; [70, 80])
    {
        auto scene = new Scene(northrend, arena, [classPaladin], level, withTerrain: true);
        scene.castTriggered(0, scroll, scene.hero.guid);
        scene.run(1.seconds);
        assert((scene.hero.auras.find(lost) !is null) == (level == 80), scene.seen());
        assert(iota(allianceSpots, allianceSpots + 8).any!(spot => scene.cast_(spot)) == (level == 80), scene.seen());
    }
}

/// Mingo's Fortune Generator makes one of its fortunes.
unittest
{
    if (!haveRealData())
        return;
    auto scene = new Scene(northrend, arena, [classPaladin], 80, withTerrain: true);
    scene.castTriggered(0, 40_802, scene.hero.guid);
    scene.run(1.seconds);
    assert(scene.hero.inventory.all().any!(item => item.entry >= 32_688 && item.entry < 32_714), scene.seen());
}

/// The battlegrounds' Restoration: a tenth of one's health and mana each second.
unittest
{
    if (!haveRealData())
        return;
    auto scene = new Scene(northrend, arena, [classPaladin], 80, withTerrain: true);
    auto me = scene.hero;
    me.values.setHealth(1);
    me.modifyPower(Power.mana, -cast(int) me.values.maxPower(Power.mana));
    scene.castTriggered(0, 23_493, me.guid);
    scene.run(4.seconds);
    assert(me.values.health > me.values.maxHealth / 4, scene.seen());
    assert(me.values.power(Power.mana) > me.values.maxPower(Power.mana) / 4, scene.seen());
}
