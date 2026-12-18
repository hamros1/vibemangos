/// 3.3.5a's class rules, marks and procs of `dmangos.world.spells.wotlkmarks`, `wotlkclassprocs` and the passives of its
/// forms, on the installed client data and world.
module dmangos.world.tests.wrathclassrules;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk):

import std.conv : text;

import dmangos.scripting : msecs, seconds;
import dmangos.world.character : Character;
import dmangos.world.core.defines : Power, runicPower;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.objects.movement : Position;
import dmangos.world.spells.aurahandlers : ProcFlag;
import dmangos.world.spells.casting : SpellTargets, TargetFlags;
import dmangos.world.spells.procs : ProcEx, ProcHit;
import dmangos.world.tests.realscriptkit_raids : Race, Scene;
import dmangos.world.tests.realspelltests : haveRealData;

private enum uint northrend = 571, koboldVermin = 6;
private immutable Position arena = Position(5792.4, -3015.4, 286.4);
private enum ubyte warrior = 1, paladin = 2, hunter = 3, priest = 5, deathKnight = 6, shaman = 7, mage = 8, warlock = 9,
    druid = 11;

private Scene sceneOf(ubyte classId, ubyte race = 0)
{
    if (!race)
        race = classId == druid ? 6 : classId == shaman || classId == hunter ? 2 : 1;
    return new Scene(northrend, arena, Race(race), classId, 80);
}

private Creature preyOf(Scene scene)
{
    auto prey = scene.summon(koboldVermin, Position(arena.x + 3, arena.y, arena.z));
    prey.values.setMaxHealth(10_000_000);
    prey.values.setHealth(10_000_000);
    scene.run(1.seconds);
    return prey;
}

private Character me(Scene scene) { return scene.heroUnit().session; }

private void putOn(Scene scene, uint[] auras...)
{
    foreach (aura; auras)
    {
        scene.castTriggered(0, aura, scene.hero.guid);
        assert(scene.has(aura), text("no aura ", aura));
    }
}

private bool has(Scene scene, uint aura) { return scene.hero.auras.find(aura) !is null; }
private void takeOff(Scene scene, uint aura) { scene.heroUnit().auraRemovedBy(aura); }

/// The hero knows `spells` (as learned), their passives on.
private void knows(Scene scene, uint[] spells...)
{
    foreach (spell; spells)
        if (!scene.hero.knowsSpell(spell))
        {
            scene.me.spellbook.learn(spell);
            const info = scene.w.context.worldData.spells.spell(spell);
            if (info.isPassive)
                scene.me.talents.applyPassive(info);
        }
    scene.me.talents.refreshEquipBoundPassives();
    scene.me.talents.refreshFormBoundPassives();
}

/// The hero's `spell` did `amount` to `other` (or to itself), by `flags`.
private void proc(Scene scene, uint flags, Creature other, uint spell, uint amount = 1000, uint how = ProcEx.normalHit)
{
    ProcHit hit;
    hit.spell = spell ? scene.w.context.worldData.spells.spell(spell) : null;
    hit.damage = amount;
    hit.procEx = how;
    scene.me.auras.procAuras(flags, scene.map.unit(other is null ? scene.hero.guid : other.guid), hit);
    scene.listen();
}

/// Runs `it` often enough for a chance of one in seven to have come.
private bool comes(Scene scene, uint aura, scope void delegate() it)
{
    foreach (_; 0 .. 400)
    {
        it();
        if (scene.has(aura))
            return true;
    }
    return false;
}

/// Bloodlust and Heroism leave Sated and Exhaustion, which keep the next one off.
unittest
{
    if (!haveRealData())
        return;
    static immutable uint[2][2] pairs = [[2825, 57_724], [32_182, 57_723]];
    foreach (pair; pairs)
    {
        auto scene = sceneOf(shaman);
        scene.putOn(pair[0]);
        assert(scene.has(pair[1]), scene.seen());
        scene.takeOff(pair[0]);
        scene.castTriggered(0, pair[0], scene.hero.guid);
        assert(!scene.has(pair[0]), "a second one while tired");
        scene.takeOff(pair[1]);
        scene.putOn(pair[0]);
    }
}

/// Avenging Wrath keeps Divine Shield off for half a minute and Divine Shield it; Avenging Wrath brings no Forbearance.
unittest
{
    if (!haveRealData())
        return;
    enum uint wrath = 31_884, shield = 642, noWrath = 61_987, noShield = 61_988, forbearance = 25_771;
    auto scene = sceneOf(paladin);
    scene.putOn(wrath);
    assert(scene.has(noShield) && !scene.has(forbearance) && !scene.has(noWrath), scene.seen());
    scene.run(31.seconds);
    assert(!scene.has(noShield), "30 seconds");
    scene.takeOff(wrath);
    scene.putOn(shield);
    assert(scene.has(noWrath) && scene.has(forbearance) && !scene.has(noShield), scene.seen());
}

/// Shadowform's, Ghost Wolf's and Moonkin Form's passives, on and off with the form.
unittest
{
    if (!haveRealData())
        return;
    static void form(ubyte classId, uint shift, uint[] passives...)
    {
        auto scene = sceneOf(classId);
        scene.knows(shift);
        foreach (passive; passives)
            assert(!scene.has(passive), text(passive, " out of the form"));
        scene.putOn(shift);
        foreach (passive; passives)
            assert(scene.has(passive), text(passive, " not in the form"));
        scene.takeOff(shift);
        foreach (passive; passives)
            assert(!scene.has(passive), text(passive, " after the form"));
    }

    form(priest, 15_473, 49_868, 71_167);
    form(shaman, 2645, 67_116);
    form(druid, 24_858, 69_366);
}

/// Improved Barkskin's armor out of a form, not in a bear's.
unittest
{
    if (!haveRealData())
        return;
    enum uint talent = 63_411, armor = 66_530, bear = 9634;
    auto scene = sceneOf(druid);
    scene.knows(bear, talent);
    assert(scene.has(armor), scene.seen());
    assert(scene.hero.auras.find(armor).amount[0] == 160, text(scene.hero.auras.find(armor).amount[0]));
    scene.putOn(bear);
    assert(!scene.has(armor), "in Dire Bear Form");
}

/// Vampiric Blood gives 15% of the most health as health, and takes it again; Owlkin Frenzy 2% of the base mana a tick.
unittest
{
    if (!haveRealData())
        return;
    enum uint vampiricBlood = 55_233, owlkin = 48_391;
    auto scene = sceneOf(deathKnight);
    scene.putOn(vampiricBlood); // (and off: the scene's own health goes with the first count)
    scene.takeOff(vampiricBlood);
    const most = scene.hero.values.maxHealth;
    scene.hero.values.setHealth(most);
    scene.putOn(vampiricBlood);
    assert(scene.hero.values.maxHealth == most + most * 15 / 100, text(most, " to ", scene.hero.values.maxHealth));
    assert(scene.hero.values.health == scene.hero.values.maxHealth, text(scene.hero.values.health));
    scene.takeOff(vampiricBlood);
    assert(scene.hero.values.maxHealth == most && scene.hero.values.health == most);

    scene = sceneOf(druid);
    scene.putOn(owlkin);
    assert(scene.hero.auras.find(owlkin).amount[2] == cast(int)(scene.hero.stats.baseMana * 2 / 100));
}

/// Runic Power Mastery: 15 and 30 more runic power.
unittest
{
    if (!haveRealData())
        return;
    auto scene = sceneOf(deathKnight);
    assert(scene.hero.values.maxPower(runicPower) == 1000);
    scene.putOn(50_147);
    assert(scene.hero.values.maxPower(runicPower) == 1300, text(scene.hero.values.maxPower(runicPower)));
}

/// Savage Defense: a critical strike in a bear's form, a quarter of the attack power.
unittest
{
    if (!haveRealData())
        return;
    enum uint savageDefense = 62_600, ward = 62_606, bear = 9634;
    auto scene = sceneOf(druid);
    auto prey = preyOf(scene);
    scene.putOn(savageDefense);
    scene.proc(ProcFlag.dealMeleeSwing, prey, 0, 500, ProcEx.criticalHit);
    assert(!scene.has(ward), "out of the form");
    scene.putOn(bear);
    scene.proc(ProcFlag.dealMeleeSwing, prey, 0, 500, ProcEx.normalHit);
    assert(!scene.has(ward), "no critical strike");
    scene.proc(ProcFlag.dealMeleeSwing, prey, 0, 500, ProcEx.criticalHit);
    assert(scene.has(ward), scene.seen());
    const amount = scene.hero.auras.find(ward).amount[0];
    assert(amount == cast(int)(scene.hero.stats.attackPower * 25 / 100) && amount > 0, text(amount));
}

/// Sword and Board and Rime: the strike ready again, and free.
unittest
{
    if (!haveRealData())
        return;
    static void readies(ubyte classId, uint talent, uint buff, uint cools, uint striker)
    {
        auto scene = sceneOf(classId);
        auto prey = preyOf(scene);
        scene.knows(cools);
        scene.putOn(talent);
        scene.me.spells.cooldowns.start(scene.w.context.worldData.spells.spell(cools));
        assert(!scene.me.spells.cooldowns.ready(cools));
        assert(scene.comes(buff, { scene.proc(ProcFlag.dealMeleeAbility, prey, striker); }), scene.seen());
        assert(scene.me.spells.cooldowns.ready(cools), text(cools, " still cools"));
    }

    readies(warrior, 46_953, 50_227, 47_488, 47_498);
    readies(deathKnight, 59_057, 59_052, 51_411, 51_425);
}

/// Scent of Blood: three stacks at its third rank, one spent by each melee hit for ten runic power.
unittest
{
    if (!haveRealData())
        return;
    enum uint talent = 49_509, scent = 50_421;
    auto scene = sceneOf(deathKnight);
    auto prey = preyOf(scene);
    scene.putOn(talent);
    assert(scene.comes(scent, { scene.proc(ProcFlag.takeMeleeSwing, prey, 0); }), scene.seen());
    assert(scene.hero.auras.find(scent).stacks == 3, text(scene.hero.auras.find(scent).stacks));
    scene.hero.values.setPower(runicPower, 0);
    foreach (left; [2, 1])
    {
        scene.proc(ProcFlag.dealMeleeSwing, prey, 0);
        assert(scene.hero.auras.find(scent).stacks == left, scene.seen());
    }
    scene.proc(ProcFlag.dealMeleeSwing, prey, 0);
    assert(!scene.has(scent));
    assert(scene.hero.values.power(runicPower) == 300, text(scene.hero.values.power(runicPower)));
}

/// Acclimation: the resistance of the school that struck.
unittest
{
    if (!haveRealData())
        return;
    enum uint acclimation = 50_152, fire = 50_362, shadow = 50_489, fireball = 42_833, shadowBolt = 47_809;
    auto scene = sceneOf(deathKnight);
    auto prey = preyOf(scene);
    scene.putOn(acclimation);
    assert(scene.comes(fire, { scene.proc(ProcFlag.takeHarmfulSpell, prey, fireball); }), scene.seen());
    assert(!scene.has(shadow));
    assert(scene.comes(shadow, { scene.proc(ProcFlag.takeHarmfulSpell, prey, shadowBolt); }), scene.seen());
}

/// Rune Strike's leave: on after a dodge, spent by the strike.
unittest
{
    if (!haveRealData())
        return;
    enum uint passive = 56_816, leave = 56_817, runeStrike = 56_815;
    auto scene = sceneOf(deathKnight);
    auto prey = preyOf(scene);
    scene.putOn(passive);
    scene.proc(ProcFlag.takeMeleeSwing, prey, 0, 0, ProcEx.normalHit);
    assert(!scene.has(leave), "struck");
    scene.proc(ProcFlag.takeMeleeSwing, prey, 0, 0, ProcEx.dodge);
    assert(scene.has(leave), scene.seen());
    scene.proc(ProcFlag.dealMeleeAbility, prey, 49_930);
    assert(scene.has(leave), "a Blood Strike spends it");
    scene.proc(ProcFlag.dealMeleeAbility, prey, runeStrike);
    assert(!scene.has(leave), "Rune Strike does not spend it");
}

/// Sniper Training after six seconds of standing still.
unittest
{
    if (!haveRealData())
        return;
    enum uint talent = 53_304, trained = 64_420;
    auto scene = sceneOf(hunter);
    scene.putOn(talent);
    scene.run(4.seconds);
    assert(!scene.has(trained), "after four seconds");
    scene.run(5.seconds);
    assert(scene.has(trained), scene.seen());
}

/// The paladin's talents that go with any aura of his, Aura Mastery with Concentration Aura.
unittest
{
    if (!haveRealData())
        return;
    enum uint devotion = 48_942, concentration = 19_746, retribution = 54_043, mastery = 31_821, immune = 64_364;
    enum uint sanctified = 31_869, swift = 53_648, improvedDevotion = 20_140, improvedConcentration = 20_256;
    enum uint more = 63_531, healed = 63_514, quiet = 63_510;
    auto scene = sceneOf(paladin);
    scene.knows(devotion, concentration, retribution, sanctified, swift, improvedDevotion, improvedConcentration);
    scene.run(2.seconds);
    assert(!scene.has(more) && !scene.has(healed) && !scene.has(quiet), "with no aura on");
    scene.putOn(devotion);
    scene.run(2.seconds);
    assert(scene.has(more) && scene.has(healed) && scene.has(quiet), scene.seen());
    assert(scene.has(devotion), "they took the aura off");
    assert(scene.hero.auras.find(more).amount == [0, 3, 3], text(scene.hero.auras.find(more).amount));
    assert(scene.hero.auras.find(healed).amount[1] == 6, text(scene.hero.auras.find(healed).amount));
    assert(scene.hero.auras.find(quiet).amount[1 .. 3] == [-30, -30], text(scene.hero.auras.find(quiet).amount));
    scene.putOn(retribution);
    scene.run(2.seconds);
    assert(!scene.has(more) && scene.has(healed), "Retribution Aura has Sanctified Retribution's itself");
    scene.putOn(mastery);
    scene.run(2.seconds);
    assert(!scene.has(immune), "not with Retribution Aura");
    scene.putOn(concentration);
    scene.run(2.seconds);
    assert(scene.has(immune), scene.seen());
    scene.run(6.seconds);
    assert(!scene.has(immune), "Aura Mastery over");
}

/// Hammer of the Righteous strikes for four times the weapon's damage a second, Shield of Righteousness for its block.
unittest
{
    if (!haveRealData())
        return;
    import dmangos.world.spells.wotlkclassprocs : strikeBonus;

    auto scene = sceneOf(paladin);
    const spells = scene.w.context.worldData.spells;
    const stats = &scene.hero.stats;
    const each = (stats.damage[0].min + stats.damage[0].max) / 2 / (stats.attackTime[0] / 1000.0f);
    const hammer = strikeBonus(scene.me, spells.spell(53_595), 1);
    assert(hammer == cast(int)(each * 4) && hammer > 0, text(hammer));
    assert(strikeBonus(scene.me, spells.spell(61_411), 520) == 520 + scene.hero.fighter.shieldBlock);
    assert(strikeBonus(scene.me, spells.spell(48_806), 520) == 520, "another strike");
}

/// Flash of Light on a target under Sacred Shield heals on, by Infusion of Light.
unittest
{
    if (!haveRealData())
        return;
    import dmangos.world.spells.wotlkclassprocs : infusedFlash;

    enum uint infusion = 53_576, flash = 48_785, shield = 53_601, after = 66_922;
    auto scene = sceneOf(paladin);
    scene.putOn(infusion);
    const spell = scene.w.context.worldData.spells.spell(flash);
    infusedFlash(scene.me, spell, scene.heroUnit(), 1200);
    assert(!scene.has(after), "with no Sacred Shield");
    scene.putOn(shield);
    infusedFlash(scene.me, spell, scene.heroUnit(), 1200);
    assert(scene.has(after), scene.seen());
    assert(scene.hero.auras.find(after).amount[0] == 100, text(scene.hero.auras.find(after).amount[0]));
}

/// Cobra Strikes: two stacks, one for each special attack of the pet.
unittest
{
    if (!haveRealData())
        return;
    import dmangos.world.spells.wotlkclassprocs : spendCobraStrike;

    enum uint cobra = 53_257;
    auto scene = sceneOf(hunter);
    scene.putOn(cobra);
    assert(scene.hero.auras.find(cobra).stacks == 2);
    spendCobraStrike(scene.me);
    assert(scene.hero.auras.find(cobra).stacks == 1);
    spendCobraStrike(scene.me);
    assert(!scene.has(cobra));
}

/// The Dark and the Light of the Twin Val'kyr: an essence's damage by whom it strikes; the Tauren's Endurance.
unittest
{
    if (!haveRealData())
        return;
    import dmangos.world.combat : versusTrait;

    enum uint lightEssence = 65_811, eydis = 34_496, fjola = 34_497;
    auto scene = sceneOf(warrior);
    auto dark = scene.summon(eydis, Position(arena.x + 5, arena.y, arena.z));
    auto light = scene.summon(fjola, Position(arena.x - 5, arena.y, arena.z));
    scene.putOn(lightEssence);
    const mine = scene.hero.fighter, onDark = dark.fighter, onLight = light.fighter;
    assert(versusTrait(mine, onDark) == 1.5f && versusTrait(mine, onLight) == 0.5f,
        text(versusTrait(mine, onDark), " ", versusTrait(mine, onLight)));

    auto tauren = sceneOf(warrior, 6);
    tauren.hero.refreshEquipmentStats(tauren.w.context.worldData); // (not the scene's own health)
    const before = tauren.hero.values.maxHealth;
    tauren.takeOff(20_550);
    const base = tauren.hero.stats.baseHealth;
    const gone = before - tauren.hero.values.maxHealth;
    assert(gone >= base * 5 / 100 && gone <= base * 5 / 100 + 1, text(before, " to ", tauren.hero.values.maxHealth));
}

/// Shadow Sight sees all stealth; Sunwell Radiance lowers its foes' dodge; Shadow Embrace a tick's healing.
unittest
{
    if (!haveRealData())
        return;
    auto scene = sceneOf(druid);
    scene.putOn(34_709);
    assert(scene.hero.fighter.stealthDetect > 1000);
    auto prey = preyOf(scene);
    scene.castTriggered(0, 45_769, scene.hero.guid);
    assert(scene.hero.fighter.dodgedLess == 20, text(scene.hero.fighter.dodgedLess));
    scene.putOn(60_468);
    assert(scene.hero.auras.tickHealingTaken(1000, 3) == 900, text(scene.hero.auras.tickHealingTaken(1000, 3)));
    assert(scene.hero.auras.healingTaken(1000, 3) == 1000, "a direct heal is whole");
}

/// Haste shortens a Rejuvenation's and a Corruption's ticks by their glyphs; a Ghost Wolf is never slower than on foot.
unittest
{
    if (!haveRealData())
        return;
    import dmangos.world.objects.movement : MoveType;
    import dmangos.world.character.moveorders : speedRate;

    enum uint icyVeins = 12_472, corruption = 172, rejuvenation = 774, snare = 45_524; // (Chains of Ice: 95%)
    auto scene = sceneOf(druid);
    const spells = scene.w.context.worldData.spells;
    scene.putOn(icyVeins);
    assert(scene.me.spells.hasteOnDuration(spells.spell(rejuvenation)) == 1);
    scene.putOn(71_013);
    assert(scene.me.spells.hasteOnDuration(spells.spell(rejuvenation)) < 0.9f);
    assert(scene.me.spells.hasteOnDuration(spells.spell(corruption)) == 1);
    scene.putOn(70_947);
    assert(scene.me.spells.hasteOnDuration(spells.spell(corruption)) < 0.9f);

    auto wolf = sceneOf(shaman);
    wolf.me.spells.castForcedOnSelf(snare);
    assert(wolf.has(snare));
    assert(speedRate(MoveType.run, wolf.hero.auras, false) < 0.5f);
    wolf.putOn(67_116);
    assert(speedRate(MoveType.run, wolf.hero.auras, false) == 1);
}

/// Procs of dummy talents done by their scripts (`dmangos.content.classprocs_wrath`), on the hero itself: what each
/// casts, its amount, and what does not set it off.
unittest
{
    if (!haveRealData())
        return;
    enum uint flashHeal = 48_071, aegis = 47_753, judgement = 54_158, crusaderAura = 32_223, replenished = 57_669,
        regrowth = 48_443, seed = 48_504, corruption = 47_813, trance = 17_941, steadyShot = 49_052;
    {
        auto scene = sceneOf(priest);
        scene.putOn(47_509); // Divine Aegis: 10%
        scene.proc(ProcFlag.dealHelpfulSpell, null, flashHeal, 1000);
        assert(!scene.has(aegis), "no critical heal");
        scene.proc(ProcFlag.dealHelpfulSpell, null, flashHeal, 1000, ProcEx.criticalHit);
        assert(scene.has(aegis) && scene.hero.auras.find(aegis).amount[0] == 100, scene.seen());
    }
    {
        auto scene = sceneOf(paladin);
        auto prey = preyOf(scene);
        scene.putOn(31_878); // Judgements of the Wise
        scene.proc(ProcFlag.dealMeleeAbility, prey, crusaderAura);
        assert(!scene.has(replenished));
        scene.hero.values.setPower(Power.mana, 0);
        assert(scene.comes(replenished, { scene.proc(ProcFlag.dealMeleeAbility, prey, judgement); }), scene.seen());
        assert(scene.hero.values.power(Power.mana) >= scene.hero.stats.baseMana / 4, "a quarter of the base mana");
    }
    {
        auto scene = sceneOf(hunter);
        auto prey = preyOf(scene);
        scene.putOn(53_292); // Hunting Party
        scene.proc(ProcFlag.dealRangedAbility, prey, steadyShot);
        assert(!scene.has(replenished), "no critical strike");
        assert(scene.comes(replenished, { scene.proc(ProcFlag.dealRangedAbility, prey, steadyShot, 1000,
            ProcEx.criticalHit); }), scene.seen());
    }
    {
        auto scene = sceneOf(druid);
        auto prey = preyOf(scene);
        scene.putOn(48_500); // Living Seed: 30%
        scene.proc(ProcFlag.dealHelpfulSpell, null, regrowth, 1000);
        assert(!scene.has(seed));
        scene.proc(ProcFlag.dealHelpfulSpell, null, regrowth, 1000, ProcEx.criticalHit);
        assert(scene.has(seed) && scene.hero.auras.find(seed).amount[0] == 300, scene.seen());
        scene.hero.values.setHealth(1000);
        scene.proc(ProcFlag.takeMeleeSwing, prey, 0, 10);
        assert(!scene.has(seed) && scene.hero.values.health >= 1300, text(scene.hero.values.health));
    }
    {
        auto scene = sceneOf(warlock);
        auto prey = preyOf(scene);
        scene.putOn(56_218); // Glyph of Corruption
        assert(scene.comes(trance, { scene.proc(ProcFlag.dealHarmfulPeriodic, prey, corruption); }), scene.seen());
    }
}

/// ditto, at a kill, at a blow avoided, and on the target.
unittest
{
    if (!haveRealData())
        return;
    enum uint divineStorm = 53_385, vengeance = 61_840, shieldBash = 72, silenced = 18_498, instantPoison = 57_965,
        crippling = 3409, sanctuary = 20_911;
    {
        auto scene = sceneOf(deathKnight);
        auto prey = preyOf(scene);
        scene.putOn(55_136, 49_483); // Vendetta: 6%; Butchery: 20 runic power
        scene.hero.values.setHealth(100);
        scene.hero.values.setPower(runicPower, 0);
        scene.proc(ProcFlag.kill, prey, 0, 0);
        assert(scene.hero.values.health >= 100 + scene.hero.values.maxHealth * 6 / 100, text(scene.hero.values.health));
        assert(scene.hero.values.power(runicPower) == 200, text(scene.hero.values.power(runicPower)));
    }
    {
        auto scene = sceneOf(paladin);
        auto prey = preyOf(scene);
        scene.putOn(sanctuary, 53_382); // Righteous Vengeance: 30% over four ticks
        scene.hero.values.setPower(Power.mana, 0);
        scene.proc(ProcFlag.takeMeleeSwing, prey, 0, 10);
        assert(scene.hero.values.power(Power.mana) == 0, "struck");
        scene.proc(ProcFlag.takeMeleeSwing, prey, 0, 0, ProcEx.dodge);
        assert(scene.hero.values.power(Power.mana) == scene.hero.values.maxPower(Power.mana) * 2 / 100,
            text(scene.hero.values.power(Power.mana)));
        scene.proc(ProcFlag.dealMeleeAbility, prey, divineStorm);
        assert(prey.auras.find(vengeance) is null);
        scene.proc(ProcFlag.dealMeleeAbility, prey, divineStorm, 1000, ProcEx.criticalHit);
        assert(prey.auras.find(vengeance) !is null && prey.auras.find(vengeance).amount[0] == 75, scene.seen());
    }
    bool strikes(ubyte classId, uint talent, uint flag, uint with_, uint leaves)
    {
        auto scene = sceneOf(classId);
        auto prey = preyOf(scene);
        scene.putOn(talent);
        foreach (_; 0 .. 100)
        {
            scene.proc(flag, prey, with_);
            if (prey.auras.find(leaves) !is null)
                return true;
        }
        return false;
    }
    enum ubyte rogue = 4;
    enum uint heroicStrike = 47_450, eviscerate = 48_668;
    assert(strikes(warrior, 12_958, ProcFlag.dealMeleeAbility, shieldBash, silenced));
    assert(!strikes(warrior, 12_958, ProcFlag.dealMeleeAbility, heroicStrike, silenced));
    assert(strikes(rogue, 51_626, ProcFlag.dealHarmfulSpell, instantPoison, crippling));
    assert(!strikes(rogue, 51_626, ProcFlag.dealMeleeAbility, eviscerate, crippling));
}

/// Infusion of Light at a critical Holy Shock only; Hot Streak at the second critical strike in a row; a Damage Shield
/// strikes back for its share of the block value (the strength's, without a shield).
unittest
{
    if (!haveRealData())
        return;
    enum uint holyShock = 48_820, infused = 54_149, fireball = 42_833, hotStreak = 48_108;
    {
        auto scene = sceneOf(paladin);
        scene.putOn(53_576);
        scene.proc(ProcFlag.dealHelpfulSpell, null, holyShock);
        assert(!scene.has(infused), "no critical heal");
        scene.proc(ProcFlag.dealHelpfulSpell, null, holyShock, 1000, ProcEx.criticalHit);
        assert(scene.has(infused), scene.seen());
    }
    {
        auto scene = sceneOf(mage);
        auto prey = preyOf(scene);
        scene.putOn(44_448);
        void hit(uint how) { scene.proc(ProcFlag.dealHarmfulSpell, prey, fireball, 1000, how); }
        hit(ProcEx.criticalHit);
        hit(ProcEx.normalHit);
        hit(ProcEx.criticalHit);
        assert(!scene.has(hotStreak), "not in a row");
        hit(ProcEx.criticalHit);
        assert(scene.has(hotStreak), scene.seen());
    }
    {
        auto scene = sceneOf(warrior);
        auto prey = preyOf(scene);
        scene.putOn(58_874);
        const before = prey.values.health, block = scene.hero.chances.shieldBlock;
        scene.proc(ProcFlag.takeMeleeSwing, prey, 0, 10);
        assert(block && prey.values.health < before, text(block, " ", before, " ", prey.values.health));
    }
}
