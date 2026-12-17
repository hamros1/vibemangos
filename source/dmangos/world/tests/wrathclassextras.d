/// 3.3.5a's spells, glyphs, sets and items of `dmangos.world.spells.wotlklanded`, `apshares`, `dmangos.content`'s
/// `classscripts_wrath`, `tamingrods` and `itemtoys`, on the installed client data and world.
module dmangos.world.tests.wrathclassextras;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk):

import std.conv : text;

import dmangos.scripting : msecs, seconds;
import dmangos.world.character : Character;
import dmangos.world.core.defines : Power;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.objects.movement : Position;
import dmangos.world.spells.ids : AuraType, SpellEffect;
import dmangos.world.tests.realscriptkit_raids : Race, Scene;
import dmangos.world.tests.realspelltests : haveRealData;

private enum uint northrend = 571, koboldVermin = 6;
private immutable Position arena = Position(5792.4, -3015.4, 286.4);
private enum ubyte warrior = 1, paladin = 2, hunter = 3, rogue = 4, deathKnight = 6, shaman = 7, mage = 8, druid = 11;

private Scene sceneOf(ubyte classId)
{
    const race = classId == druid ? 6 : classId == shaman || classId == hunter ? 2 : 1;
    return new Scene(northrend, arena, Race(race), classId, 80);
}

private Creature preyOf(Scene scene, uint entry = koboldVermin, float away = 3)
{
    auto prey = scene.summon(entry, Position(arena.x + away, arena.y, arena.z));
    prey.values.setMaxHealth(10_000_000);
    prey.values.setHealth(10_000_000);
    scene.run(1.seconds);
    return prey;
}

private Character me(Scene scene) { return scene.heroUnit().session; }
private bool has(Scene scene, uint aura) { return scene.hero.auras.find(aura) !is null; }
private void takeOff(Scene scene, uint aura) { scene.heroUnit().auraRemovedBy(aura); }
private void on(Scene scene, uint spell) { scene.castTriggered(0, spell, scene.hero.guid); }

/// The auras that stand beside others for a glyph or a set, and go with them.
unittest
{
    if (!haveRealData())
        return;
    static void beside(ubyte classId, uint worn, uint spell, uint second)
    {
        auto scene = sceneOf(classId);
        scene.on(spell);
        assert(scene.has(spell) && !scene.has(second), text(second, " without ", worn));
        scene.takeOff(spell);
        scene.on(worn);
        scene.on(spell);
        assert(scene.has(second), text(second, " not beside ", spell));
        scene.takeOff(spell);
        assert(!scene.has(second), text(second, " outlasts ", spell));
    }

    beside(deathKnight, 64_745, 48_707, 64_748);
    beside(warrior, 64_936, 2565, 64_934);
    beside(rogue, 58_039, 11_305, 61_922);
    beside(druid, 70_726, 5229, 70_725);
}

/// Blessing of Sanctuary: 3% less damage and a tenth more strength and stamina; Renewed Hope leaves them to it.
unittest
{
    if (!haveRealData())
        return;
    enum uint sanctuary = 20_911, hope = 63_944, guard = 68_066, stats = 67_480;
    auto scene = sceneOf(paladin);
    scene.on(sanctuary);
    assert(scene.has(guard) && scene.has(stats), scene.seen());
    scene.on(hope);
    scene.takeOff(hope);
    assert(scene.has(guard) && scene.has(stats), "Sanctuary gives them still");
    scene.on(hope);
    scene.takeOff(sanctuary);
    assert(scene.has(guard) && !scene.has(stats), "Renewed Hope's alone");
    scene.takeOff(hope);
    assert(!scene.has(guard));
}

/// Heroic Fury: Intercept ready again; the warrior's tank set: Bloodrage's absorb, a fifth of his health.
unittest
{
    if (!haveRealData())
        return;
    enum uint fury = 60_970, intercept = 20_252, set = 70_844, bloodrage = 2687, stoicism = 70_845;
    auto scene = sceneOf(warrior);
    const spell = scene.w.context.worldData.spells.spell(intercept);
    scene.me.spells.cooldowns.start(spell);
    assert(!scene.me.spells.cooldowns.ready(intercept));
    scene.on(fury);
    assert(scene.me.spells.cooldowns.ready(intercept), "Intercept still cools");
    scene.on(set);
    scene.on(bloodrage);
    auto shield = scene.hero.auras.find(stoicism);
    assert(shield !is null && shield.amount[0] == cast(int)(scene.hero.values.maxHealth * 20 / 100), scene.seen());
}

/// Escape Artist frees of roots and snares, and of nothing else.
unittest
{
    if (!haveRealData())
        return;
    enum uint escape = 20_589, nova = 122, frostbolt = 116, corruption = 172;
    auto scene = sceneOf(mage);
    auto prey = scene.preyOf();
    import dmangos.world.spells.auraapplication : applyAura;
    import dmangos.world.spells.caster : Caster;

    auto caster = Caster.of(prey, scene.map, scene.w.context);
    foreach (id; [nova, frostbolt, corruption])
    {
        const spell = scene.w.context.worldData.spells.spell(id);
        foreach (i, effect; spell.effect)
            if (effect == SpellEffect.applyAura)
                applyAura(caster, spell, i, scene.heroUnit(), 0);
    }
    const before = scene.hero.auras.has(AuraType.modRoot) || scene.hero.auras.has(AuraType.modDecreaseSpeed);
    assert(before, scene.seen());
    scene.on(escape);
    assert(!scene.hero.auras.has(AuraType.modRoot) && !scene.hero.auras.has(AuraType.modDecreaseSpeed), "still held");
    assert(scene.has(corruption), "a curse of another kind stays");
}

/// The glyphs' other halves: no burn of Fireball, no slow of Frostbolt, the penguin.
unittest
{
    if (!haveRealData())
        return;
    enum uint fireball = 42_833, frostbolt = 42_842, sheep = 12_826;
    auto scene = sceneOf(mage);
    auto prey = scene.preyOf();
    scene.castTriggered(0, fireball, prey.guid);
    scene.castTriggered(0, frostbolt, prey.guid);
    scene.run(1.seconds); // (they fly)
    assert(prey.auras.has(AuraType.periodicDamage) && prey.auras.has(AuraType.modDecreaseSpeed));
    foreach (aura; prey.auras.list.dup)
        prey.loseAura(aura);
    foreach (glyph; [56_368u, 56_370, 52_648])
        scene.on(glyph);
    const health = prey.values.health;
    scene.castTriggered(0, fireball, prey.guid);
    scene.castTriggered(0, frostbolt, prey.guid);
    scene.run(1.seconds); // (they fly)
    assert(prey.values.health < health, "the damage itself stays");
    assert(!prey.auras.has(AuraType.periodicDamage) && !prey.auras.has(AuraType.modDecreaseSpeed), "the glyphs take them");
    scene.castTriggered(0, sheep, prey.guid);
    import dmangos.world.objects.updatefields : UNIT_FIELD_DISPLAYID;

    assert(prey.values.get!UNIT_FIELD_DISPLAYID == 26_452, text("model ", prey.values.get!UNIT_FIELD_DISPLAYID));
}

/// Thunderstorm throws a creature back about twenty yards, where it fights on; not with its glyph, nor a boss.
unittest
{
    if (!haveRealData())
        return;
    enum uint storm = 59_159, glyph = 62_132;
    auto scene = sceneOf(shaman);
    auto prey = scene.preyOf();
    const from = prey.position;
    scene.castTriggered(0, storm, scene.hero.guid);
    assert(prey.thrown, "not thrown");
    scene.run(800.msecs);
    const flown = Scene.distance(from, prey.spline.finalized ? prey.position : prey.spline.position);
    assert(flown > 3, text("flew ", flown));
    scene.run(3.seconds);
    assert(!prey.thrown, "it landed");
    scene.on(glyph);
    scene.castTriggered(0, storm, scene.hero.guid);
    assert(!prey.thrown, "the glyph");
}

/// Attack power in spells that name none: Icy Touch a tenth, Death Coil 15%, by the caster's.
unittest
{
    if (!haveRealData())
        return;
    import dmangos.world.spells.apshares : attackPowerShare;
    import dmangos.world.spells.caster : Caster;

    auto scene = sceneOf(deathKnight);
    ref spells() { return scene.w.context.worldData.spells; }
    static immutable uint[] first = [49_909, 49_941, 49_938, 49_895, 47_502, 48_562, 52_474];
    foreach (id; first)
        assert(attackPowerShare(spells.spell(id), 0) > 0, text(id));
    assert(attackPowerShare(spells.spell(51_411), 1) > 0, "Howling Blast");
    assert(attackPowerShare(spells.spell(42_833), 0) == 0 && attackPowerShare(spells.spell(49_909), 1) == 0);
    enum uint icyTouch = 49_909;
    const power = scene.me.state.stats.attackPower;
    const amount = Caster.of(scene.me).effectAmount(spells.spell(icyTouch), 0);
    assert(amount >= spells.spell(icyTouch).simpleValue(0) + power / 10 - 2, text(amount, " with ", power));
}

/// The rod's channel ended by its time tames the beast.
unittest
{
    if (!haveRealData())
        return;
    enum uint rod = 19_674, tamed = 19_677, boar = 1126;
    auto scene = sceneOf(hunter);
    auto beast = scene.preyOf(boar);
    scene.heroes[0].session.character.gmSession.godModeCheat = true;
    scene.castTriggered(0, rod, beast.guid);
    scene.run(25.seconds);
    assert(beast.auras.find(tamed) !is null || scene.me.pets.charmed_ is beast, text("not tamed: ", scene.seen()));
}

/// The death knight's set by his runes: only with all of them spent.
unittest
{
    if (!haveRealData())
        return;
    import dmangos.world.spells.aurahandlers : ProcFlag;
    import dmangos.world.spells.procs : ProcEx, ProcHit;

    enum uint set = 70_656, advantage = 70_657, bloodStrike = 49_930;
    auto scene = sceneOf(deathKnight);
    auto prey = scene.preyOf();
    scene.me.talents.applyPassive(scene.w.context.worldData.spells.spell(set));
    void strike()
    {
        ProcHit hit;
        hit.spell = scene.w.context.worldData.spells.spell(bloodStrike);
        hit.damage = 100;
        hit.procEx = ProcEx.castEnd; // (its row asks for the cast's end)
        scene.me.auras.procAuras(ProcFlag.dealMeleeAbility, scene.map.unit(prey.guid), hit);
    }

    strike();
    assert(!scene.has(advantage), "with runes ready");
    scene.me.state.runes.leftMs[] = 5000;
    strike();
    assert(scene.has(advantage), "with none");
}

/// Divine Sacrifice's most, and its end below a fifth of the paladin's health.
unittest
{
    if (!haveRealData())
        return;
    import dmangos.world.spells.wotlklanded : sacrificeTaken, sacrificeTakes;

    enum uint sacrifice = 64_205;
    auto scene = sceneOf(paladin);
    scene.on(sacrifice);
    auto aura = scene.hero.auras.find(sacrifice);
    assert(aura !is null, scene.seen());
    auto unit = scene.heroUnit();
    const most = cast(uint)(cast(ulong) scene.hero.values.maxHealth * 40 / 100);
    assert(sacrificeTakes(aura, unit, 100) == 100 && sacrificeTakes(aura, unit, most * 2) == most);
    sacrificeTaken(aura, unit, 100, false);
    assert(scene.has(sacrifice) && sacrificeTakes(aura, unit, most) == most - 100);
    scene.hero.values.setHealth(scene.hero.values.maxHealth / 10);
    sacrificeTaken(aura, unit, 1, false);
    assert(!scene.has(sacrifice));
}

/// Thori'dal needs no arrows.
unittest
{
    if (!haveRealData())
        return;
    import dmangos.world.spells.ammo : ammoless;

    auto scene = sceneOf(hunter);
    assert(!ammoless(scene.me));
    scene.on(46_699);
    assert(ammoless(scene.me));
}
