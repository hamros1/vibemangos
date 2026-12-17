/// 3.3.5a's glyphs (`world/spells/glyphs.d`) and the shields that take a share or save a life, on the installed client
/// data and world.
module dmangos.world.tests.wrathglyphs;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk):

import std.format : format;

import dmangos.scripting : msecs, seconds;
import dmangos.world.core.defines : inventorySlotBag0, inventorySlotItemStart, Power, UnitFlags;
import dmangos.world.objects.movement : Position;
import dmangos.world.objects.updatefields : UNIT_FIELD_FLAGS;
import dmangos.world.session.opcodes : Opcode;
import dmangos.world.session.packets : ClientItemPos;
import dmangos.world.tests.realscriptkit_raids : classPaladin, Race, Scene;
import dmangos.world.tests.realspelltests : haveRealData;

private enum uint northrend = 571, jormungar = 26_359;
private enum uint koboldVermin = 6; // of a level that the untrained can hit
private immutable Position arena = Position(5792.4, -3015.4, 286.4);
private enum ubyte rogue = 4, priest = 5, shaman = 7, mage = 8, druid = 11;

private Scene sceneOf(ubyte classId)
{
    // (a race that may be one: a tauren druid, an orc shaman, a human of the others)
    return new Scene(northrend, arena, Race(classId == druid ? 6 : classId == shaman ? 2 : 1), classId, 80);
}

/// The first of `scene`'s heroes wears `items`.
private void wear(Scene scene, const uint[] items...)
{
    import std.typecons : No;

    auto character = scene.heroes[0].session.character;
    foreach (entry; items)
    {
        assert(character.storeLoot(entry, 1, 0, No.sendError) == 0, format!"no room for %s"(entry));
        scene.heroes[0].write(Opcode.CMSG_AUTOEQUIP_ITEM, ClientItemPos(inventorySlotBag0, inventorySlotItemStart));
    }
}

/// Starfire keeps Moonfire on for three seconds more, three times at most, with its glyph.
unittest
{
    if (!haveRealData())
        return;
    enum uint starfire = 48_465, moonfire = 48_463, glyphOfStarfire = 54_845;
    auto scene = sceneOf(druid);
    auto prey = scene.summon(jormungar, scene.hero.position);
    prey.values.setMaxHealth(10_000_000);
    prey.values.setHealth(10_000_000);
    scene.run(1.seconds);
    scene.castTriggered(0, moonfire, prey.guid);
    auto burn = prey.auras.find(moonfire);
    assert(burn !is null, scene.seen());
    const lasts = burn.maxDuration;
    scene.castTriggered(0, starfire, prey.guid);
    scene.run(200.msecs);
    assert(burn.maxDuration == lasts, "longer without the glyph");
    scene.castTriggered(0, glyphOfStarfire, scene.hero.guid);
    foreach (n; 1 .. 5)
    {
        scene.castTriggered(0, starfire, prey.guid);
        scene.run(200.msecs);
        assert(burn.maxDuration >= lasts && burn.maxDuration <= lasts + 9_000, format!"%s"(burn.maxDuration));
    }
    assert(burn.maxDuration > lasts, "not longer with it");
}

/// Power Word: Shield heals by a fifth of what it absorbs.
unittest
{
    if (!haveRealData())
        return;
    enum uint glyph = 55_672, shield = 48_066, heals = 56_160;
    auto scene = sceneOf(priest);
    scene.hero.values.setHealth(100);
    scene.castTriggered(0, glyph, scene.hero.guid);
    scene.castTriggered(0, shield, scene.hero.guid);
    scene.run(200.msecs);
    assert(scene.cast_(heals), scene.seen());
    assert(scene.hero.values.health > 400, format!"%s"(scene.hero.values.health));
}

/// Icy Veins rids its mage of a slow.
unittest
{
    if (!haveRealData())
        return;
    enum uint glyphOfIcyVeins = 56_374, icyVeins = 12_472, chill = 50_435; // (Icy Clutch)
    auto scene = sceneOf(mage);
    scene.castTriggered(0, glyphOfIcyVeins, scene.hero.guid);
    scene.castTriggered(0, chill, scene.hero.guid);
    scene.castTriggered(0, icyVeins, scene.hero.guid);
    scene.run(200.msecs);
    assert(scene.hero.auras.find(chill) is null, "still slowed");
    assert(scene.hero.auras.find(icyVeins) !is null);
}

/// Guardian Spirit takes a killing blow and heals for half; nothing of a lesser one.
unittest
{
    if (!haveRealData())
        return;
    enum uint spirit = 47_788;
    auto scene = sceneOf(priest);
    scene.castTriggered(0, spirit, scene.hero.guid);
    auto me = scene.heroUnit().session;
    uint blow = 100;
    assert(me.auras.absorbIncoming(0, blow) == 0 && blow == 100, "a lesser blow is taken");
    scene.hero.values.setHealth(500);
    blow = 20_000;
    me.auras.absorbIncoming(0, blow);
    assert(blow == 0 && scene.hero.auras.find(spirit) is null, format!"%s left"(blow));
    assert(scene.hero.values.health > scene.hero.values.maxHealth / 2 - 10, scene.seen());
}

/// Cheat Death leaves a rogue a tenth of its health, once a minute, and is there for the next time.
unittest
{
    if (!haveRealData())
        return;
    enum uint cheatDeath = 31_230, cheating = 45_182;
    auto scene = sceneOf(rogue);
    scene.castTriggered(0, cheatDeath, scene.hero.guid);
    auto me = scene.heroUnit().session;
    uint blow = 10_000_000;
    me.auras.absorbIncoming(0, blow);
    const health = scene.hero.values.health, most = scene.hero.values.maxHealth;
    assert(blow == health - most / 10, format!"%s of %s"(blow, health));
    assert(scene.hero.auras.find(cheating) !is null && scene.hero.auras.find(cheatDeath) !is null, scene.seen());
}

/// Astral Shift: 30% less while stunned, nothing else of it.
unittest
{
    if (!haveRealData())
        return;
    enum uint astralShift = 51_479, stun = 10_308; // Hammer of Justice
    auto scene = sceneOf(shaman);
    scene.castTriggered(0, astralShift, scene.hero.guid);
    auto me = scene.heroUnit().session;
    uint blow = 1_000;
    me.auras.absorbIncoming(0, blow);
    assert(blow == 1_000, format!"%s"(blow));
    scene.hero.values.set!UNIT_FIELD_FLAGS(scene.hero.values.unitFlags | UnitFlags.stunned);
    me.auras.absorbIncoming(0, blow);
    assert(blow == 700, format!"%s"(blow));
}

/// Holy Light's glyph heals those near whom it heals.
unittest
{
    if (!haveRealData())
        return;
    enum uint glyph = 54_937, holyLight = 48_782, splash = 54_968;
    auto scene = new Scene(northrend, arena, [classPaladin, priest], 80, withTerrain: true);
    scene.hero(1).values.setHealth(100);
    scene.castTriggered(0, glyph, scene.hero.guid);
    scene.castTriggered(0, holyLight, scene.hero.guid);
    scene.run(500.msecs);
    assert(scene.cast_(splash), scene.seen());
    assert(scene.hero(1).values.health > 300, format!"%s"(scene.hero(1).values.health));
}

/// Devastate's last rank sunders its target's armor; Arcane Potency comes with Clearcasting.
unittest
{
    if (!haveRealData())
        return;
    enum ubyte warrior = 1;
    enum uint devastate = 47_498, sunder = 58_567;
    enum uint wornMace = 36, wornShield = 2362;
    auto scene = sceneOf(warrior);
    scene.wear(wornMace, wornShield);
    auto prey = scene.summon(koboldVermin, Position(arena.x + 3, arena.y, arena.z));
    prey.values.setMaxHealth(10_000_000);
    prey.values.setHealth(10_000_000);
    scene.run(1.seconds);
    foreach (_; 0 .. 20) // (it may be dodged)
        scene.castTriggered(0, devastate, prey.guid);
    scene.run(200.msecs);
    string worn;
    foreach (aura; prey.auras.list)
        worn ~= format!" %s"(aura.spell.id);
    assert(prey.auras.find(sunder) !is null, format!"on it:%s, health %s"(worn, prey.values.health));

    enum uint potency = 31_572, clearcasting = 12_536, potent = 57_531;
    auto other = sceneOf(mage);
    other.castTriggered(0, potency, other.hero.guid);
    other.castTriggered(0, clearcasting, other.hero.guid);
    other.run(200.msecs);
    assert(other.hero.auras.find(potent) !is null, other.seen());
}

/// Mana Tide Totem's pulse restores its shaman 6% of its mana.
unittest
{
    if (!haveRealData())
        return;
    enum uint manaTide = 16_190;
    enum mana = Power.mana;
    auto scene = sceneOf(shaman);
    scene.run(1.seconds);
    scene.hero.values.setPower(mana, 0);
    scene.castTriggered(0, manaTide, scene.hero.guid);
    scene.run(4.seconds);
    const share = scene.hero.values.maxPower(mana) * 5 / 100;
    assert(scene.hero.values.power(mana) >= share, scene.seen());
}

/// Hemorrhage gives its rogue a combo point.
unittest
{
    if (!haveRealData())
        return;
    enum uint hemorrhage = 48_660;
    enum uint wornDagger = 2092;
    auto scene = sceneOf(rogue);
    scene.wear(wornDagger);
    auto prey = scene.summon(koboldVermin, Position(arena.x + 3, arena.y, arena.z));
    prey.values.setMaxHealth(10_000_000);
    prey.values.setHealth(10_000_000);
    scene.run(1.seconds);
    foreach (_; 0 .. 20) // (it may be dodged)
        scene.castTriggered(0, hemorrhage, prey.guid);
    assert(scene.heroes[0].session.character.spells.combo.points > 0, scene.seen());
}

/// The Shadowfiend's blows give its priest mana: 5% of all its mana each.
unittest
{
    if (!haveRealData())
        return;
    enum uint shadowfiend = 34_433;
    enum mana = Power.mana;
    auto scene = sceneOf(priest);
    scene.run(1.seconds);
    auto character = scene.heroes[0].session.character;
    scene.castTriggered(0, shadowfiend, scene.hero.guid);
    auto fiend = character.pets.ownPet;
    assert(fiend !is null, scene.seen());
    scene.hero.values.setPower(mana, 0);
    character.classRules.petStruck(fiend, 100, false);
    assert(scene.hero.values.power(mana) >= scene.hero.values.maxPower(mana) * 4 / 100,
        format!"%s mana"(scene.hero.values.power(mana)));
}

/// Blizzard's hits chill with Improved Blizzard.
unittest
{
    if (!haveRealData())
        return;
    import std.typecons : Yes;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;

    enum uint improved = 12_488, blizzard = 42_940, chilled = 12_486;
    auto scene = sceneOf(mage);
    const spot = Position(arena.x + 10, arena.y, arena.z);
    auto prey = scene.summon(jormungar, spot);
    prey.values.setMaxHealth(10_000_000);
    prey.values.setHealth(10_000_000);
    scene.castTriggered(0, improved, scene.hero.guid);
    scene.run(1.seconds);
    SpellTargets targets;
    targets.mask = TargetFlags.destLocation;
    targets.dest = [spot.x, spot.y, spot.z];
    auto spells = scene.heroes[0].session.character.spells;
    spells.castSpell(scene.w.context.worldData.spells.spell(blizzard), targets, Yes.triggered, 0);
    bool chills;
    foreach (_; 0 .. 8) // (a wave may be resisted)
    {
        scene.run(1.seconds);
        chills |= prey.auras.find(chilled) !is null;
    }
    assert(chills, scene.seen());
}
