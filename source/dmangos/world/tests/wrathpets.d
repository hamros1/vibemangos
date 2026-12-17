/// 3.3.5a's pet talents and the owner's glyphs on pets (`world/creatures/petrules.d`), the Death Knight's Dancing Rune
/// Weapon, and the holds that take some damage before they break, on the installed client data and world.
module dmangos.world.tests.wrathpets;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk):

import std.format : format;

import dmangos.scripting : msecs, seconds;
import dmangos.world.core.defines : Power;
import dmangos.world.objects.movement : Position;
import dmangos.world.tests.realscriptkit_raids : Race, Scene;
import dmangos.world.tests.realspelltests : haveRealData;

private enum uint northrend = 571, koboldVermin = 6;
private immutable Position arena = Position(5792.4, -3015.4, 286.4);
private enum ubyte hunter = 3, deathKnight = 6, shaman = 7, warlock = 9, druid = 11;

private Scene sceneOf(ubyte classId)
{
    return new Scene(northrend, arena, Race(classId == druid ? 6 : classId == shaman || classId == hunter ? 2 : 1), classId, 80);
}

/// An enemy of `scene`'s that takes much.
private auto preyOf(Scene scene)
{
    auto prey = scene.summon(koboldVermin, Position(arena.x + 3, arena.y, arena.z));
    prey.values.setMaxHealth(1_000_000);
    prey.values.setHealth(1_000_000);
    scene.run(1.seconds);
    return prey;
}

/// Fear holds through a tenth of its target's health, a fifth more of it with its glyph.
unittest
{
    if (!haveRealData())
        return;
    import dmangos.world.combat.unit : Blow, dealDamage;

    enum uint fear = 6215, glyph = 56_244;
    foreach (glyphed; [false, true])
    {
        auto scene = sceneOf(warlock);
        if (glyphed)
            scene.castTriggered(0, glyph, scene.hero.guid);
        auto prey = preyOf(scene);
        scene.castTriggered(0, fear, prey.guid);
        assert(prey.auras.find(fear) !is null, scene.seen());
        auto map = prey.map;
        dealDamage(scene.heroUnit(), map.unitOf(prey), 90_000, Blow.spell());
        assert(prey.auras.find(fear) !is null, "broken by less than a tenth");
        dealDamage(scene.heroUnit(), map.unitOf(prey), 20_000, Blow.spell());
        assert((prey.auras.find(fear) !is null) == glyphed, format!"glyph %s: %s"(glyphed, scene.seen()));
        dealDamage(scene.heroUnit(), map.unitOf(prey), 20_000, Blow.spell());
        assert(prey.auras.find(fear) is null, "never broken");
    }
}

/// Aspect of the Viper: a shot gives its hunter mana.
unittest
{
    if (!haveRealData())
        return;
    import dmangos.world.spells.aurahandlers : ProcFlag;
    import dmangos.world.spells.procs : ProcEx, ProcHit;

    enum uint viper = 34_074;
    enum mana = Power.mana;
    auto scene = sceneOf(hunter);
    auto prey = preyOf(scene);
    scene.castTriggered(0, viper, scene.hero.guid);
    scene.hero.values.setPower(mana, 0);
    scene.heroUnit().session.auras.procAuras(ProcFlag.dealRangedAttack, prey.map.unitOf(prey),
        ProcHit(null, ProcEx.normalHit, 100, 2, true));
    assert(scene.hero.values.power(mana) >= scene.hero.values.maxPower(mana) / 100, format!"%s"(scene.hero.values.power(mana)));
}

/// Stoneclaw Totem shields the totems beside it, and its shaman with the glyph.
unittest
{
    if (!haveRealData())
        return;
    enum uint stoneclaw = 58_582, searing = 58_704, shield = 55_277, glyph = 63_298;
    auto scene = sceneOf(shaman);
    scene.run(1.seconds);
    scene.castTriggered(0, glyph, scene.hero.guid);
    scene.castTriggered(0, searing, scene.hero.guid);
    scene.castTriggered(0, stoneclaw, scene.hero.guid);
    const totems = scene.heroes[0].session.character.pets.ownTotems();
    assert(totems.length == 2, format!"%s totems"(totems.length));
    foreach (totem; scene.heroes[0].session.character.pets.ownTotems())
        assert(totem.auras.find(shield) !is null && totem.auras.find(shield).amount[0] == 1085, scene.seen());
    auto mine = scene.hero.auras.find(shield);
    assert(mine !is null && mine.amount[0] == 4 * 1085, scene.seen());
}

/// A felhunter that devours heals itself and, with its glyph, its warlock; a pet of Guard Dog and Silverback growls.
unittest
{
    if (!haveRealData())
        return;
    import dmangos.world.creatures.eventai : castTriggered;
    import dmangos.world.creatures.petrules : petThreat;

    enum uint felhunter = 691, devour = 48_011, glyph = 56_249;
    enum uint growl = 61_676, silverback = 62_765, guardDog = 53_179;
    auto scene = sceneOf(warlock);
    scene.run(1.seconds);
    auto character = scene.heroes[0].session.character;
    scene.castTriggered(0, glyph, scene.hero.guid);
    scene.castTriggered(0, felhunter, scene.hero.guid);
    auto pet = character.pets.ownPet;
    assert(pet !is null, scene.seen());
    auto spells = character.env.worldData.spells;
    auto prey = preyOf(scene);
    enum uint arcaneIntellect = 42_995;
    prey.ai.castSpell(spells.spell(arcaneIntellect), prey.guid, castTriggered);
    assert(prey.auras.find(arcaneIntellect) !is null, "no buff to devour");
    pet.values.setHealth(1);
    scene.hero.values.setHealth(100);
    pet.ai.castSpell(spells.spell(devour), prey.guid, castTriggered);
    scene.run(200.msecs);
    assert(prey.auras.find(arcaneIntellect) is null, "not devoured");
    assert(pet.values.health > 1_000 && scene.hero.values.health > 1_100,
        format!"%s, %s"(pet.values.health, scene.hero.values.health));

    pet.petData.learn(silverback, true, false);
    pet.petData.learn(guardDog, true, false);
    assert(petThreat(pet, spells.spell(growl), 100) > 119);
    pet.values.setHealth(1);
    pet.ai.castSpell(spells.spell(growl), prey.guid, castTriggered);
    scene.run(200.msecs);
    assert(pet.values.health >= pet.values.maxHealth / 100, format!"%s"(pet.values.health));
}

/// Dancing Rune Weapon comes with its Death Knight's weapon and does as it does; the threat is the Death Knight's.
unittest
{
    if (!haveRealData())
        return;
    import std.typecons : No;
    import dmangos.world.character.inventory : itemPos;
    import dmangos.world.core.defines : equipmentSlotMainhand, inventorySlotBag0, inventorySlotItemStart;
    import dmangos.world.creatures.petrules : npcRuneWeapon;
    import dmangos.world.spells.aurahandlers : ProcFlag;
    import dmangos.world.spells.procs : ProcEx, ProcHit;

    enum uint dance = 49_028, icyTouch = 49_909, wornSword = 25;
    auto scene = sceneOf(deathKnight);
    auto character = scene.heroes[0].session.character;
    assert(character.storeLoot(wornSword, 1, 0, No.sendError) == 0);
    auto bags = character.state.inventory; // (put in its hand: the kit's Death Knight has no weapon skills)
    auto sword = bags[inventorySlotBag0, inventorySlotItemStart];
    bags.remove(inventorySlotBag0, inventorySlotItemStart);
    bags.equip(itemPos(inventorySlotBag0, equipmentSlotMainhand), sword);
    assert(character.state.inventory.equipped(equipmentSlotMainhand) !is null, "holds nothing");
    auto prey = preyOf(scene);
    scene.castTriggered(0, dance, prey.guid);
    scene.run(500.msecs);
    auto weapons = character.guardians.ownGuardians();
    assert(weapons.length == 1 && weapons[0].template_.entry == npcRuneWeapon, format!"%s: %s"(weapons.length, scene.seen()));
    auto weapon = weapons[0];
    assert(weapon.ai.currentVictim == prey.guid, "it fights nobody");
    foreach (_; 0 .. 10) // (it may be resisted)
        scene.heroUnit().session.auras.procAuras(ProcFlag.dealHarmfulSpell, prey.map.unitOf(prey),
            ProcHit(character.env.worldData.spells.spell(icyTouch), ProcEx.normalHit, 100, 0, true));
    scene.run(1.seconds);
    assert(prey.auras.find(55_095, weapon.guid) !is null, {
        string on;
        foreach (aura; prey.auras.list)
            on ~= format!" %s by %x"(aura.spell.id, aura.caster);
        foreach (aura; scene.hero.auras.list)
            on ~= aura.spell.id == dance ? format!" | dance effects %s amounts %s"(aura.effects, aura.amount) : "";
        return format!"on it:%s; victim %x of %x, weapon %x cast it %s"(on, weapon.ai.currentVictim, prey.guid, weapon.guid,
            scene.cast_(icyTouch, weapon.guid));
    }()); // (Frost Fever)
    assert(prey.ai.currentVictim == scene.hero.guid, "it fights the weapon");
}

/// Auras that proc on the spells their tooltips name by the third word of the family's mask: Tidal Waves on Riptide, not on
/// Healing Wave; Piercing Shots' bleed on a Chimera Shot's crit; Judgements of the Just's slower swings.
unittest
{
    if (!haveRealData())
        return;
    import dmangos.world.spells.aurahandlers : ProcFlag;
    import dmangos.world.spells.procs : ProcEx, ProcHit;

    enum ubyte paladin = 2;
    auto healer = sceneOf(shaman);
    auto spells = healer.heroes[0].session.character.env.worldData.spells;
    void healed(uint spell, uint procEx)
    {
        healer.heroUnit().session.auras.procAuras(ProcFlag.dealHelpfulSpell, healer.heroUnit(),
            ProcHit(spells.spell(spell), procEx, 100, 0, true));
    }

    enum uint tidalWaves = 51_566, tide = 53_390, healingWave = 49_273, riptide = 61_301;
    healer.castTriggered(0, tidalWaves, healer.hero.guid);
    healed(healingWave, ProcEx.normalHit);
    assert(healer.hero.auras.find(tide) is null, "by Healing Wave");
    healed(riptide, ProcEx.normalHit);
    assert(healer.hero.auras.find(tide) !is null, "not by Riptide");

    enum uint piercing = 53_238, bleed = 63_468, chimera = 53_209;
    auto scene = sceneOf(hunter);
    auto prey = preyOf(scene);
    scene.castTriggered(0, piercing, scene.hero.guid);
    void shot(uint procEx)
    {
        scene.heroUnit().session.auras.procAuras(ProcFlag.dealRangedAbility, prey.map.unitOf(prey),
            ProcHit(spells.spell(chimera), procEx, 8000, 2, true));
    }

    shot(ProcEx.normalHit);
    assert(prey.auras.find(bleed) is null, "bleeds without a crit");
    shot(ProcEx.criticalHit);
    assert(prey.auras.find(bleed) !is null && prey.auras.find(bleed).amount[0] == 300, "8000 * 30% / 8");

    enum uint just = 53_696, seal = 21_084, judgement = 20_271, slower = 68_055;
    auto knight = sceneOf(paladin);
    auto foe = preyOf(knight);
    knight.castTriggered(0, just, knight.hero.guid);
    knight.castTriggered(0, seal, knight.hero.guid);
    knight.castTriggered(0, judgement, foe.guid);
    assert(foe.auras.find(slower) !is null && foe.auras.find(slower).amount[1] == -20, knight.seen());
}

/// Sentry Totem: its shaman sees from it, and from itself again once another air totem takes its place.
unittest
{
    if (!haveRealData())
        return;
    enum uint sentry = 6495, wrathOfAir = 3738;
    auto scene = sceneOf(shaman);
    scene.run(1.seconds);
    auto pets = scene.heroes[0].session.character.pets;
    scene.castTriggered(0, sentry, scene.hero.guid);
    assert(pets.totems[3] && scene.hero.values.farSight == pets.totems[3],
        format!"totems %(%x %), sight %x"(pets.totems[], scene.hero.values.farSight));
    scene.castTriggered(0, wrathOfAir, scene.hero.guid);
    scene.run(200.msecs);
    assert(scene.hero.values.farSight == 0 && scene.hero.auras.find(sentry) is null);
}

/// Brambles: "damage done by your Treants increased"; Master Poisoner: every player's swing at one its rogue has poisoned.
unittest
{
    if (!haveRealData())
        return;
    import dmangos.world.creatures.petrules : strikeFactor;

    enum ubyte rogue = 4;
    enum uint forceOfNature = 33_831, brambles = 16_840, masterPoisoner = 58_410, deadlyPoison = 57_970;
    auto grove = sceneOf(druid);
    auto prey = preyOf(grove);
    grove.castTriggered(0, brambles, grove.hero.guid);
    grove.castTriggered(0, forceOfNature, prey.guid);
    auto treants = grove.heroes[0].session.character.guardians.ownGuardians();
    assert(treants.length == 3, format!"%s treants"(treants.length));
    const factor = strikeFactor(treants[0], prey.map.unitOf(prey));
    assert(factor > 1.149 && factor < 1.151, format!"%s"(factor));

    auto scene = sceneOf(rogue);
    auto poisoned = preyOf(scene);
    scene.castTriggered(0, masterPoisoner, scene.hero.guid);
    auto rules = scene.heroes[0].session.character.classRules;
    assert(rules.masterPoisoned(poisoned.map.unitOf(poisoned)) == 0);
    scene.castTriggered(0, deadlyPoison, poisoned.guid);
    assert(rules.masterPoisoned(poisoned.map.unitOf(poisoned)) == 3, scene.seen());
}

/// A pet set aside while its owner holds another creature comes back with the charm's end; it leaves its fight when its
/// owner mounts; Death Grip does not move what cannot be gripped.
unittest
{
    if (!haveRealData())
        return;
    enum uint summonImp = 688, imp = 416, horse = 458;
    auto scene = sceneOf(warlock);
    auto me = scene.heroes[0].session.character;
    scene.castTriggered(0, summonImp, scene.hero.guid);
    scene.run(1.seconds);
    assert(me.pets.ownPet !is null && me.pets.ownPet.template_.entry == imp, scene.seen());
    auto prey = preyOf(scene);
    me.pets.ownPet.ai.petAttack(prey.map.unitOf(prey));
    scene.run(1.seconds);
    assert(me.pets.ownPet.ai.currentVictim == prey.guid, scene.seen());
    scene.castTriggered(0, horse, scene.hero.guid);
    assert(me.state.values.mountDisplayId != 0, scene.seen());
    scene.run(1.seconds);
    assert(me.pets.ownPet.ai.currentVictim == 0, "it fights on while its owner rides");
    scene.heroUnit().auraRemovedBy(horse);

    me.pets.takeCharm(prey, null, possess: false);
    assert(me.pets.ownPet is prey, "not held");
    me.pets.endCharm();
    scene.run(1.seconds);
    assert(me.pets.ownPet !is null && me.pets.ownPet.template_.entry == imp, "the imp did not come back");

    enum uint deathGrip = 49_560, roots = 53_308, trainingDummy = 31_146;
    auto knight = sceneOf(deathKnight);
    foreach (entry; [koboldVermin, trainingDummy])
    {
        const at = Position(arena.x + 20, arena.y, arena.z);
        auto pulled = knight.summon(entry, at);
        knight.run(1.seconds);
        if (entry == trainingDummy) // (taunted, it would walk up by itself)
            knight.castTriggered(0, roots, pulled.guid);
        knight.castTriggered(0, deathGrip, pulled.guid);
        knight.run(2.seconds);
        const moved = Scene.distance(pulled.position, at) > 5;
        assert(moved == (entry == koboldVermin), format!"%s: %s from where it stood"(entry,
            Scene.distance(pulled.position, at)));
    }
}
