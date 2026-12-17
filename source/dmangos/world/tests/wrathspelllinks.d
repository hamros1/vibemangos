/// 3.3.5a's spells that come with another (`spell_link`), on the installed client data and world.
module dmangos.world.tests.wrathspelllinks;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk):

import std.format : format;

import dmangos.scripting : seconds;
import dmangos.world.objects.movement : Position;
import dmangos.world.tests.realscriptkit_raids : classPaladin, Race, Scene;
import dmangos.world.tests.realspelltests : haveRealData;

private enum uint northrend = 571, jormungar = 26_359;
private immutable Position arena = Position(5792.4, -3015.4, 286.4);

/// Righteous Fury has the tanks' passive threat with it, and takes it along.
unittest
{
    if (!haveRealData())
        return;
    enum uint fury = 25_780, passiveThreat = 57_340;
    auto scene = new Scene(northrend, arena, [classPaladin], 80, withTerrain: true);
    const before = scene.hero.damageMods.threat[1];
    scene.castTriggered(0, fury, scene.hero.guid);
    assert(scene.hero.auras.find(passiveThreat) !is null, scene.seen());
    const with_ = scene.hero.damageMods.threat[1]; // holy: 80% and 43% more
    assert(with_ > before * 2.5 && with_ < before * 2.65, format!"%s, then %s"(before, with_));
    scene.heroUnit().auraRemovedBy(fury);
    assert(scene.hero.auras.find(passiveThreat) is null, "the threat stays without its Fury");
}

/// A warlock's Shadowflame leaves its burn on whom it hits, the warlock's own.
unittest
{
    if (!haveRealData())
        return;
    enum ubyte warlock = 9;
    enum uint shadowflame = 61_290, burn = 61_291;
    auto scene = new Scene(northrend, arena, [warlock], 80, withTerrain: true);
    auto at = scene.hero.position;
    at.x += 4;
    auto prey = scene.summon(jormungar, at);
    scene.run(1.seconds);
    scene.hero.position.orientation = 0;
    scene.castTriggered(0, shadowflame, prey.guid);
    scene.run(1.seconds);
    auto aura = prey.auras.find(burn);
    assert(aura !is null || !prey.alive, "it does not burn\n" ~ scene.seen());
    assert(aura is null || aura.caster == scene.hero.guid, "it burns by its own hand");
}

/// Faerie Fire (Feral) strikes only from a bear's form.
unittest
{
    if (!haveRealData())
        return;
    enum ubyte druid = 11;
    enum uint faerieFire = 16_857, blow = 60_089, bearForm = 9634;
    auto scene = new Scene(northrend, arena, Race(6), druid, 80);
    auto prey = scene.summon(jormungar, scene.hero.position);
    scene.run(1.seconds);
    scene.castTriggered(0, faerieFire, prey.guid);
    scene.run(1.seconds);
    assert(!scene.cast_(blow), "it struck without the form");
    scene.castTriggered(0, bearForm, scene.hero.guid);
    scene.run(1.seconds);
    scene.castTriggered(0, faerieFire, prey.guid);
    scene.run(1.seconds);
    assert(scene.cast_(blow), scene.seen());
}
