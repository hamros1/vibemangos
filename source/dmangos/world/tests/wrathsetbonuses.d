/// 3.3.5a's set bonuses, class trinkets and class spells that scripts do (`content/setbonuses.d`,
/// `content/setbonuses_wrath.d`, `content/classprocs_wrath.d`), on the installed client data and world.
module dmangos.world.tests.wrathsetbonuses;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk):

import std.algorithm.searching : canFind;
import std.conv : text;

import dmangos.scripting : msecs, seconds;
import dmangos.world.character.inventory : itemPos, ItemPosCount;
import dmangos.world.core.defines : inventorySlotBag0, Power, runicPower;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.objects.movement : Position;
import dmangos.world.spells.aurahandlers : ProcFlag;
import dmangos.world.spells.linktypes : LinkWhen, SpellLink;
import dmangos.world.spells.procs : ProcEx, ProcHit;
import dmangos.world.tests.realscriptkit_raids : Race, Scene;
import dmangos.world.tests.realspelltests : haveRealData;

private enum uint northrend = 571, koboldVermin = 6;
private immutable Position arena = Position(5792.4, -3015.4, 286.4);
private enum ubyte warrior = 1, paladin = 2, hunter = 3, priest = 5, deathKnight = 6, shaman = 7, mage = 8, warlock = 9,
    druid = 11;

private Scene sceneOf(ubyte classId)
{
    return new Scene(northrend, arena, Race(classId == druid ? 6 : classId == shaman || classId == hunter ? 2 : 1), classId, 80);
}

private Creature preyOf(Scene scene)
{
    auto prey = scene.summon(koboldVermin, Position(arena.x + 3, arena.y, arena.z));
    prey.values.setMaxHealth(10_000_000);
    prey.values.setHealth(10_000_000);
    scene.run(1.seconds);
    return prey;
}

private void putOn(Scene scene, uint[] auras...)
{
    foreach (aura; auras)
    {
        scene.castTriggered(0, aura, scene.hero.guid);
        assert(scene.hero.auras.find(aura) !is null, text("no aura ", aura));
    }
}

private void takeOff(Scene scene, uint aura) { scene.heroUnit().auraRemovedBy(aura); }

/// The hero's `spell` did `amount` to `other` (or to itself), by `flags`.
private void proc(Scene scene, uint flags, Creature other, uint spell, uint amount = 1000, uint how = ProcEx.normalHit)
{
    ProcHit hit;
    hit.spell = spell ? scene.w.context.worldData.spells.spell(spell) : null;
    hit.damage = amount;
    hit.procEx = how;
    scene.heroUnit().session.auras.procAuras(flags, scene.map.unit(other is null ? scene.hero.guid : other.guid), hit);
    scene.listen();
}

private int tickOf(Creature who, uint spell)
{
    auto aura = who.auras.find(spell);
    return aura is null ? 0 : aura.amount[0];
}

/// A share of each critical strike over time, what was left added to the next: the druid's Languish.
unittest
{
    if (!haveRealData())
        return;
    enum uint bonus = 70_723, languish = 71_023, starfire = 48_465;
    auto scene = sceneOf(druid);
    auto prey = preyOf(scene);
    scene.putOn(bonus);
    scene.proc(ProcFlag.dealHarmfulSpell, prey, starfire, 10_000);
    assert(prey.tickOf(languish) == 0, "without a critical strike");
    scene.proc(ProcFlag.dealHarmfulSpell, prey, starfire, 10_000, ProcEx.criticalHit);
    const first = prey.tickOf(languish);
    assert(first == 350, text(first, ": 7% of 10000 in two ticks"));
    scene.proc(ProcFlag.dealHarmfulSpell, prey, starfire, 10_000, ProcEx.criticalHit);
    assert(prey.tickOf(languish) == 700, text(prey.tickOf(languish), ": the first's rest is in it"));
}

/// The druid's other bonuses: a Rejuvenation heals at once, Clearcasting brings Omen of Doom.
unittest
{
    if (!haveRealData())
        return;
    enum uint nightsong = 64_760, rejuvenation = 48_441, atOnce = 64_801, lasherweave = 70_718, clearcasting = 16_870,
        doom = 70_721, root = 37_336, cat = 768, bear = 9634, harness = 37_315, nurture = 37_316;
    auto scene = sceneOf(druid);
    scene.putOn(nightsong, lasherweave);
    scene.castTriggered(0, rejuvenation, scene.hero.guid);
    scene.run(1.seconds);
    assert(scene.cast_(atOnce), scene.seen());
    scene.castTriggered(0, clearcasting, scene.hero.guid);
    assert(scene.hero.auras.find(doom) !is null, scene.seen());

    // the Nordrassil Harness: out of the form, the next Regrowth is quicker
    scene.putOn(harness, cat);
    assert(scene.hero.auras.find(nurture) is null);
    scene.takeOff(cat);
    assert(scene.hero.auras.find(nurture) !is null, scene.seen());
}

/// The mage's: a talent's effect spent lets it push the limit; run out, it does not. Combustion gathers with each fire
/// hit, and three critical strikes end it.
unittest
{
    if (!haveRealData())
        return;
    enum uint bloodmage = 70_752, hotStreak = 48_108, limit = 70_753, combustion = 11_129, gathered = 28_682,
        fireball = 42_833;
    auto scene = sceneOf(mage);
    auto prey = preyOf(scene);
    scene.putOn(bloodmage, hotStreak);
    scene.takeOff(hotStreak);
    assert(scene.hero.auras.find(limit) !is null, scene.seen());

    scene.putOn(combustion);
    const start = scene.hero.auras.find(gathered) is null ? 0 : scene.hero.auras.find(gathered).stacks;
    scene.proc(ProcFlag.dealHarmfulSpell, prey, fireball);
    assert(scene.hero.auras.find(gathered).stacks == start + 1, scene.seen());
    foreach (crit; 0 .. 3)
    {
        assert(scene.hero.auras.find(combustion) !is null, text("gone after ", crit));
        scene.proc(ProcFlag.dealHarmfulSpell, prey, fireball, 1000, ProcEx.criticalHit);
    }
    assert(scene.hero.auras.find(combustion) is null && scene.hero.auras.find(gathered) is null, scene.seen());
}

/// The warlock's Corruptor Raiment: a Shadow Bolt that hits makes its Corruption do a tenth more.
unittest
{
    if (!haveRealData())
        return;
    enum uint corruptor = 37_384, corruption = 47_813, shadowBolt = 47_809;
    auto scene = sceneOf(warlock);
    auto prey = preyOf(scene);
    scene.putOn(corruptor);
    scene.castTriggered(0, corruption, prey.guid);
    const before = prey.tickOf(corruption);
    assert(before > 100, scene.seen());
    scene.proc(ProcFlag.dealHarmfulSpell, prey, shadowBolt);
    assert(prey.tickOf(corruption) == before + before / 10, text(before, " then ", prey.tickOf(corruption)));
}

/// The shaman's: Lava Burst lengthens its Flame Shock; a fifth application of Maelstrom Weapon may bring its power.
unittest
{
    if (!haveRealData())
        return;
    enum uint longer = 70_817, flameShock = 49_233, lavaBurst = 60_043;
    auto scene = sceneOf(shaman);
    auto prey = preyOf(scene);
    scene.putOn(longer);
    scene.castTriggered(0, flameShock, prey.guid);
    const before = prey.auras.find(flameShock).duration;
    scene.proc(ProcFlag.dealHarmfulSpell, prey, lavaBurst);
    assert(prey.auras.find(flameShock).duration == before + 6000, text(before, " then ",
        prey.auras.find(flameShock).duration));
}

/// The hunter's: Aspect of the Viper quickens its shots while it lasts.
unittest
{
    if (!haveRealData())
        return;
    enum uint cryptstalker = 60_144, viper = 34_074, vicious = 61_609;
    auto scene = sceneOf(hunter);
    scene.putOn(cryptstalker, viper);
    assert(scene.hero.auras.find(vicious) !is null, scene.seen());
    scene.takeOff(viper);
    assert(scene.hero.auras.find(vicious) is null, scene.seen());
}

/// Dispersion's mana and freedom by `spell_link` (0135-spell-rows.sql's two rows, put in here if the world has none yet).
unittest
{
    if (!haveRealData())
        return;
    enum uint dispersion = 47_585, mana = 60_069, freedom = 63_230, slow = 116, warStomp = 20_549;
    auto scene = sceneOf(priest);
    auto spell = scene.w.context.worldData.spells.byId.edit(dispersion);
    if (!spell.links.canFind!(link => link.spell == mana))
        spell.links ~= [SpellLink(LinkWhen.aura, false, mana), SpellLink(LinkWhen.aura, false, freedom)];
    scene.castTriggered(0, slow, scene.hero.guid);
    scene.hero.values.setPower(Power.mana, 100);
    scene.putOn(dispersion);
    assert(scene.hero.auras.find(mana) !is null && scene.hero.auras.find(freedom) !is null, scene.seen());
    assert(scene.hero.auras.find(slow) is null, "still slowed");
    scene.run(3.seconds);
    assert(scene.hero.values.power(Power.mana) > 100 + scene.hero.values.maxPower(Power.mana) / 10, scene.seen());
    scene.takeOff(dispersion);
    assert(scene.hero.auras.find(mana) is null && scene.hero.auras.find(freedom) is null, scene.seen());
}

/// A Death Knight's gargoyle strikes its target from where it flies.
unittest
{
    if (!haveRealData())
        return;
    enum uint summonGargoyle = 49_206, gargoyle = 27_829, strike = 51_963;
    auto scene = sceneOf(deathKnight);
    auto prey = preyOf(scene);
    scene.castTriggered(0, summonGargoyle, prey.guid);
    assert(scene.find(gargoyle) !is null, scene.seen());
    assert(scene.runUntil(() => scene.castBy(gargoyle, strike), 10.seconds), scene.seen());
    const before = prey.values.health;
    assert(scene.runUntil(() => prey.values.health < before, 10.seconds), scene.seen());
}

/// Glyph of Hurricane: the channel slows, its storm hurts as before.
unittest
{
    if (!haveRealData())
        return;
    import dmangos.world.spells.modifiers : SpellModOp;

    enum uint glyph = 54_831, channel = 48_467, storm = 48_466;
    auto scene = sceneOf(druid);
    scene.putOn(glyph);
    auto spells = scene.heroes[0].session.character.spells;
    auto data = scene.w.context.worldData.spells;
    assert(spells.spellMod(SpellModOp.effect1, data.spell(channel), 0) == -20);
    assert(spells.spellMod(SpellModOp.effect1, data.spell(storm), 451) == 451, "the damage is cut");
}

/// The holidays' foods: ten seconds at them, and Well Fed.
unittest
{
    if (!haveRealData())
        return;
    enum uint bounty = 65_421, wellFed = 65_415, cake = 61_874, spirited = 24_870;
    auto scene = sceneOf(warrior);
    scene.godlike = false; // (the kit would fill its health)
    scene.putOn(bounty);
    scene.hero.values.setHealth(1);
    scene.run(6.seconds);
    const eaten = scene.hero.values.health, most = scene.hero.values.maxHealth;
    assert(eaten >= most / 5 && eaten < most / 3, text(eaten, " of ", most, ": 4% a second"));
    assert(scene.hero.auras.find(wellFed) is null);
    scene.run(5.seconds);
    assert(scene.hero.auras.find(wellFed) !is null, scene.seen());
    scene.takeOff(bounty);
    scene.putOn(cake);
    scene.run(11.seconds);
    assert(scene.hero.auras.find(spirited) !is null, scene.seen());
}

/// The old drums pass over those of level 80; Disarm is for those who hold a weapon.
unittest
{
    if (!haveRealData())
        return;
    import dmangos.world.spells.casting : SpellCastResult, SpellTargets, TargetFlags;
    import std.typecons : No;

    enum uint oldDrums = 35_476, disarm = 676, defensiveStance = 71;
    auto scene = sceneOf(warrior);
    scene.castTriggered(0, oldDrums, scene.hero.guid);
    assert(scene.hero.auras.find(oldDrums) is null, "the drums reached level 80");

    auto prey = preyOf(scene);
    scene.putOn(defensiveStance);
    scene.hero.values.setPower(Power.rage, 1000);
    auto me = scene.heroes[0].session.character;
    prey.heldNothing();
    const result = me.spells.castSpell(scene.w.context.worldData.spells.spell(disarm),
        SpellTargets(mask: TargetFlags.unit, unit: prey.guid), No.triggered, 0);
    assert(result == SpellCastResult.targetNoWeapons, text(result));
}

private void heldNothing(Creature who)
{
    import dmangos.world.creatures.creature : VirtualItem;

    who.setVirtualItem(0, VirtualItem.init);
}

/// Windfury Weapon strikes by its enchantment, and Glyph of Shadowfiend pays when the fiend is slain.
unittest
{
    if (!haveRealData())
        return;
    import dmangos.world.character.enchantments : EnchantmentSlot;
    import dmangos.world.combat : AttackType;
    import dmangos.world.combat.unit : Blow, dealDamage;
    import dmangos.world.core.defines : equipmentSlotMainhand;

    enum uint windfuryRank8 = 3787, attack = 25_504, glyph = 58_228, shadowfiend = 34_433, axe = 49_623;
    auto scene = sceneOf(shaman);
    auto prey = preyOf(scene);
    auto me = scene.heroes[0].session.character;
    auto weapon = me.state.inventory.storeNew([ItemPosCount(itemPos(inventorySlotBag0, equipmentSlotMainhand), 1)], axe);
    me.enchanting.setEnchantment(weapon, EnchantmentSlot.temporary, windfuryRank8, 1_800_000);
    foreach (swing; 0 .. 60)
        me.classRules.imbueStruck(weapon, AttackType.mainHand, scene.map.unit(prey.guid));
    scene.listen();
    assert(scene.castCount(attack, scene.hero.guid) == 2, text(scene.castCount(attack, scene.hero.guid),
        " extra attacks in three seconds"));

    auto cloister = sceneOf(priest);
    auto foe = preyOf(cloister);
    cloister.putOn(glyph);
    cloister.castTriggered(0, shadowfiend, foe.guid);
    auto fiend = cloister.heroes[0].session.character.pets.ownPet;
    assert(fiend !is null, cloister.seen());
    cloister.godlike = false;
    cloister.hero.values.setPower(Power.mana, 100);
    dealDamage(cloister.map.unit(foe.guid), cloister.map.unit(fiend.guid), fiend.values.maxHealth, Blow.spell());
    assert(cloister.hero.values.power(Power.mana) >= 100 + cloister.hero.values.maxPower(Power.mana) / 25,
        text(cloister.hero.values.power(Power.mana)));
}

private auto charactersOf(Scene scene) { return scene.heroes[0].session.character; }

private auto castByHand(Scene scene, uint spell, ulong target)
{
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import std.typecons : No;

    return charactersOf(scene).spells.castSpell(scene.w.context.worldData.spells.spell(spell),
        SpellTargets(mask: TargetFlags.unit, unit: target), No.triggered, 0);
}

/// Corpse Explosion needs a corpse; Death Coil takes its relic's share.
unittest
{
    if (!haveRealData())
        return;
    import dmangos.world.spells.casting : SpellCastResult;

    enum uint explosion = 51_328, blast = 50_444, relic = 64_962, coil = 49_895;
    auto scene = sceneOf(deathKnight);
    auto prey = preyOf(scene);
    scene.hero.values.setPower(cast(Power) runicPower, 1000);
    const refused = scene.castByHand(explosion, prey.guid);
    assert(refused == SpellCastResult.badTargets, text(refused));
    auto corpse = scene.summon(koboldVermin, Position(arena.x + 4, arena.y, arena.z));
    scene.map.unit(corpse.guid).creature.takeDamage(corpse.values.health);
    scene.map.creatureDeath(corpse);
    const went = scene.castByHand(explosion, prey.guid);
    assert(went == SpellCastResult.ok, text(went));
    assert(scene.runUntil(() => scene.castCount(blast, scene.hero.guid) > 0, 2.seconds), scene.seen());

    uint struck()
    {
        const before = prey.values.health;
        uint most;
        foreach (_; 0 .. 12)
        {
            const was = prey.values.health;
            scene.castTriggered(0, coil, prey.guid);
            scene.run(1.seconds);
            if (was - prey.values.health > most)
                most = was - prey.values.health;
        }
        return most;
    }
    const plain = struck();
    scene.putOn(relic);
    assert(struck() > plain + 250, text(plain));
}

/// Demonic Aegis on a Fel Armor: 2.6% of all health each tick, not 2%; Demonic Knowledge follows the demon's stats.
unittest
{
    if (!haveRealData())
        return;
    import dmangos.world.core.defines : Stat;

    enum uint aegis = 30_145, felArmor = 47_893;
    auto scene = sceneOf(warlock);
    scene.godlike = false;
    scene.putOn(aegis, felArmor);
    auto aura = scene.hero.auras.find(felArmor);
    assert(aura.amount[1] == 2, text(aura.amount));
    scene.hero.values.setHealth(1);
    scene.run(5500.msecs);
    const most = scene.hero.values.maxHealth, healed = scene.hero.values.health - 1;
    assert(healed >= most * 26 / 1000 - 1, text(healed, " of ", most));

    enum uint knowledge = 35_693, fromDemon = 35_696, imp = 688, fortitude = 48_161;
    auto me = charactersOf(scene);
    me.spellbook.learn(knowledge);
    if (scene.hero.auras.find(knowledge) is null)
        scene.castTriggered(0, knowledge, scene.hero.guid);
    scene.castTriggered(0, imp, scene.hero.guid);
    scene.run(3.seconds);
    auto pet = me.pets.ownPet;
    assert(pet !is null, scene.seen());
    assert(pet.auras.find(fromDemon) !is null, text(scene.hero.auras.find(knowledge) !is null, " ", me.state.knowsSpell(knowledge),
        scene.seen()));
    int share() { return (pet.values.stat(Stat.stamina) + pet.values.stat(Stat.intellect)) * 12 / 100; }
    assert(pet.auras.find(fromDemon).amount[0] == share(), text(pet.auras.find(fromDemon).amount[0], " ", share()));
    const before = share();
    scene.castTriggered(0, fortitude, pet.guid);
    scene.run(2.seconds);
    assert(share() > before);
    assert(pet.auras.find(fromDemon).amount[0] == share(), text(pet.auras.find(fromDemon).amount[0], " ", share()));
}

/// An alchemist's elixir: two hours and more of it, if it can make it.
unittest
{
    if (!haveRealData())
        return;
    enum uint mixology = 53_042, frostWyrm = 53_755, maker = 53_901;
    auto scene = sceneOf(mage);
    scene.putOn(mixology, frostWyrm);
    assert(scene.hero.auras.find(frostWyrm).amount[0] == 125);
    scene.takeOff(frostWyrm);
    charactersOf(scene).spellbook.learn(maker);
    scene.putOn(frostWyrm);
    const aura = scene.hero.auras.find(frostWyrm);
    assert(aura.amount[0] == 172 && aura.maxDuration == 7_200_000, text(aura.amount, " ", aura.maxDuration));
}

/// The rank a low level gets of a helpful spell.
unittest
{
    if (!haveRealData())
        return;
    import dmangos.world.spells.auraapplication : rankForLevel;

    enum uint fortitude = 25_389, firstRank = 1243, secondRank = 1244;
    auto scene = sceneOf(priest);
    auto spells = scene.w.context.worldData.spells;
    const best = spells.spell(fortitude);
    assert(rankForLevel(spells, best, 80).id == fortitude && rankForLevel(spells, best, best.spellLevel - 10).id == fortitude);
    assert(rankForLevel(spells, best, 1).id == firstRank && rankForLevel(spells, best, 2).id == secondRank);
}

/// The Argussian Compass takes 68 of each blow; a healing critical quickens the next Healing Wave; the witch doctor's charm.
unittest
{
    if (!haveRealData())
        return;
    import dmangos.world.spells.casting : castTime;

    enum uint compass = 39_228, raiment = 37_227, trance = 39_950, healingWave = 49_273, charm = 43_820,
        replenishment = 43_821;
    auto scene = sceneOf(shaman);
    scene.putOn(compass);
    uint blow = 1000;
    assert(scene.heroUnit().absorb(0, blow) == 68 && blow == 932, text(blow));
    blow = 1000;
    assert(scene.heroUnit().absorb(0, blow) == 68, "each attack");

    scene.putOn(raiment);
    scene.proc(ProcFlag.dealHelpfulSpell, null, healingWave);
    assert(scene.hero.auras.find(trance) is null, "without a critical heal");
    scene.proc(ProcFlag.dealHelpfulSpell, null, healingWave, 1000, ProcEx.criticalHit);
    assert(scene.hero.auras.find(trance) !is null, scene.seen());

    scene.putOn(charm);
    foreach (_; 0 .. 600)
        scene.proc(ProcFlag.dealHelpfulSpell, null, healingWave);
    const aura = scene.hero.auras.find(replenishment);
    assert(aura !is null && aura.amount[0] >= cast(int) scene.hero.values.baseHealth / 10, scene.seen());
}

/// Fresh hops: the mount is the holiday's, the rider's own side's.
unittest
{
    if (!haveRealData())
        return;
    enum uint hops = 66_052, goblin = 66_051, horse = 23_229, swiftRam = 43_900, greatKodo = 49_379;
    foreach (pair; [[hops, swiftRam], [goblin, greatKodo]])
    {
        auto scene = sceneOf(warrior);
        scene.putOn(pair[0]);
        scene.castTriggered(0, horse, scene.hero.guid);
        scene.run(6.seconds);
        assert(scene.hero.auras.find(pair[1]) !is null, text(pair, scene.seen()));
        assert(scene.hero.auras.find(horse) is null);
    }
}

/// A spell for a creature that is not there fails before it costs anything.
unittest
{
    if (!haveRealData())
        return;
    import dmangos.world.spells.ids : ImplicitTarget;
    import dmangos.world.spells.scripttargets : namedCreatureRange;

    auto scene = sceneOf(warrior);
    auto me = charactersOf(scene);
    auto data = scene.w.context.worldData;
    size_t asked;
    foreach (id; data.spells.byId.byKey)
    {
        const spell = data.spells.spell(id);
        if (spell.implicitTargetA[0] == ImplicitTarget.unitScriptNearCaster && me.spells.targeting.namedIsMissing(spell))
            ++asked;
    }
    assert(asked > 50, text(asked, " spells have a creature to look for"));
}
