/// 3.3.5a's scripted item effects on the installed client data and world: quest items, equip auras, use effects.
module dmangos.world.tests.wrathitemspells;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.scripting : Location, seconds;
    import dmangos.world.character.inventory : itemPos;
    import dmangos.world.character.quests : QuestState;
    import dmangos.world.core.defines : equipmentSlotMainhand, equipmentSlotOffhand, inventorySlotBag0, UnitFlags;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.spells.aurahandlers : ProcFlag;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import dmangos.world.spells.procs : ProcEx, ProcHit;
    import dmangos.world.tests.realscriptkit_raids : Scene;
    import dmangos.world.tests.realspelltests : haveRealData;
    import std.algorithm.searching : any, canFind;
    import std.conv : text;

    private enum ubyte warrior = 1, paladin = 2, rogue = 4, priest = 5, deathKnight = 6, druid = 11;
    private enum uint ebonHold = 609, northrend = 571, outland = 530, citadel = 631;
    private immutable Position tundra = Position(3791.78, 4811.03, -13.05);

    private uint stacksOf(Scene scene, uint spell)
    {
        const aura = scene.hero.auras.find(spell);
        return aura is null ? 0 : aura.stacks;
    }

    private int amountOf(Scene scene, uint spell, size_t effect = 0)
    {
        const aura = scene.hero.auras.find(spell);
        return aura is null ? 0 : aura.amount[effect];
    }

    /// The first character's auras proc at `flags` with `other` (as the blow or the heal would have them), after a
    /// time longer than any of their cooldowns.
    private void proc(Scene scene, uint flags, Creature other, uint damage = 1000, uint spell = 0,
        uint how = ProcEx.normalHit, ubyte hand = 0)
    {
        ProcHit hit;
        hit.spell = spell ? scene.w.context.worldData.spells.spell(spell) : null;
        hit.damage = damage;
        hit.procEx = how;
        hit.hand = hand;
        scene.heroes[0].session.character.auras.procAuras(flags,
            other is null ? typeof(scene.heroUnit()).init : scene.map.unit(other.guid), hit);
        scene.listen();
    }

    /// The Emissary: Leviroth impaled under Riplash may be fought and killed.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint quest = 11_626, trident = 35_850, impale = 47_170, leviroth = 26_452;
        auto party = new Scene(northrend, Position(1494.11, 5583.75, -62), [paladin], 72, withTerrain: true);
        party.giveQuest(quest);
        party.run(6.seconds); // (the Mist of the Kvaldir's phase)
        auto sleeper = party.the(leviroth);
        assert(sleeper.values.unitFlags & UnitFlags.immuneToPlayer, "Leviroth may be fought without the trident");
        party.useCarriedItem(trident, SpellTargets(TargetFlags.self), impale);
        assert(party.runUntil(() => sleeper.ai.inCombat, 4.seconds), party.seen());
        assert(sleeper.values.health * 100UL < sleeper.values.maxHealth * 8UL, text(sleeper.values.health));
        assert(!(sleeper.values.unitFlags & UnitFlags.immuneToPlayer));
        party.kill(sleeper);
        assert(party.runUntil(() => party.questState(quest) == QuestState.complete, 4.seconds), party.seen());
    }

    /// Souls of the Decursed: a dead mechagnome's soul is freed, once.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint quest = 11_899, soulcatcher = 35_401, spell = 46_485, mechagnome = 25_814;
        auto party = new Scene(northrend, tundra, [paladin], 72, withTerrain: true);
        party.giveQuest(quest);
        auto gnome = party.the(mechagnome);
        party.moveHeroes(gnome.position);
        party.kill(gnome);
        party.run(1.seconds);
        const failed = party.useCarriedItem(soulcatcher, SpellTargets(mask: TargetFlags.unit, unit: gnome.guid), spell);
        assert(!failed, text("the soulcatcher: cast result ", failed));
        assert(party.runUntil(() => party.hero.questStatus[quest].mobCount[0] == 1, 5.seconds), party.seen());
    }

    /// The Gift That Keeps On Giving: a miner rises as a ghoul or a ghost; a ghoul brought to Gothik counts.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint quest = 12_698, item = 39_253, spell = 52_481, miner = 28_819, ghoul = 28_845;
        auto knight = new Scene(ebonHold, Position(2543, -5960, 116), [deathKnight], 55, withTerrain: true);
        knight.giveQuest(quest);
        Creature risen;
        foreach (attempt; 0 .. 12)
        {
            auto prey = knight.the(miner);
            knight.moveHeroes(prey.position);
            const at = prey.position;
            knight.useCarriedItem(item, SpellTargets(mask: TargetFlags.destLocation, dest: [at.x, at.y, at.z]), spell);
            assert(knight.runUntil(() => !prey.alive, 8.seconds), "the gift spared the miner" ~ knight.seen());
            knight.run(1.seconds);
            risen = knight.find(ghoul);
            if (risen !is null)
                break;
            knight.run(8.seconds); // (the item's cooldown)
        }
        assert(risen !is null, "no miner rose as a ghoul\n" ~ knight.seen());
        auto harvester = Position(2348.77, -5758.28, 154.06);
        knight.moveHeroes(harvester);
        risen.ai.hostTeleport(Location(harvester.x, harvester.y, harvester.z, 0)); // (it walked behind)
        assert(knight.runUntil(() => knight.hero.questStatus[quest].mobCount[0] > 0, 6.seconds), knight.seen());
        assert(knight.runUntil(() => !risen.alive || knight.map.creatureAt(risen.guid) is null, 6.seconds));
    }

    /// A Feast of Souls: what dies marked by Shadow's Edge in the Citadel counts; its mark is for creatures only.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint quest = 24_547, craving = 71_168, fate = 71_169, servant = 36_807;
        auto raid = new Scene(citadel, Position(-582, 2211, 49.5), [paladin], 80);
        raid.giveQuest(quest);
        raid.castTriggered(0, craving, raid.hero.guid);
        assert(raid.hero.auras.find(craving) !is null);
        auto prey = raid.the(servant);
        raid.engage(prey);
        raid.proc(ProcFlag.dealMeleeSwing, prey);
        assert(prey.auras.find(fate) !is null, raid.seen());
        raid.kill(prey);
        assert(raid.runUntil(() => raid.hero.questStatus[quest].mobCount[0] == 1, 4.seconds), raid.seen());
    }

    /// The equip auras, each on the paladin in turn.
    unittest
    {
        if (!haveRealData())
            return;
        auto party = new Scene(northrend, tundra, [paladin], 80, withTerrain: true);
        party.godlike = false;
        auto foe = party.the(25_814);
        party.moveHeroes(foe.position);
        foe.values.setMaxHealth(50_000_000);
        foe.values.setHealth(50_000_000);
        party.moveHeroes(foe.position);
        lowHealth(party, foe);
        capacitors(party, foe);
        waning(party, foe);
        stats(party, foe);
        shares(party, foe);
        shadowmourne(party, foe);
        pendant(party, foe);
        useEffects(party);

        // The Gnomish Death Ray burns the opponent selected, not its user (but for a mishap)
        enum uint deathRay = 13_280, burst = 13_279;
        party.heroes[0].session.character.state.setTarget(foe.guid);
        const whole = foe.values.health;
        foreach (shot; 0 .. 20)
            party.castTriggered(0, deathRay, party.hero.guid);
        assert(party.cast_(burst) && foe.values.health < whole, party.seen());
    }

    private void wear(Scene party, uint aura)
    {
        party.castTriggered(0, aura, party.hero.guid);
        assert(party.hero.auras.find(aura) !is null, text(aura));
    }

    private void takeOff(Scene party, uint aura)
    {
        auto me = party.heroes[0].session.character;
        if (auto worn = me.state.auras.find(aura)) // (the foe's blows may have used a shield up)
            me.auras.removeAura(worn);
        party.run(1.seconds);
    }

    private void setHealth(Scene party, uint percent)
    {
        party.hero.values.setHealth(cast(uint)(party.hero.values.maxHealth * cast(ulong) percent / 100));
    }

    /// The Corpse Tongue Coin, only below 35% health, once in thirty seconds.
    private void lowHealth(Scene party, Creature foe)
    {
        enum uint coin = 71_634, thickSkin = 71_633;
        wear(party, coin);
        setHealth(party, 60);
        party.proc(ProcFlag.takeMeleeSwing, foe);
        assert(!party.hero.auras.find(thickSkin), "the coin procced at 60% health");
        setHealth(party, 30);
        party.proc(ProcFlag.takeMeleeSwing, foe);
        assert(party.hero.auras.find(thickSkin) !is null, party.seen());
        takeOff(party, thickSkin);
        party.proc(ProcFlag.takeMeleeSwing, foe);
        assert(!party.hero.auras.find(thickSkin), "the coin procced twice in thirty seconds");
        takeOff(party, coin);
        setHealth(party, 100);
    }

    /// Reign of the Unliving's third mote; the Tiny Abomination's eighth, by the hand that struck; both emptied with
    /// the trinket.
    private void capacitors(Scene party, Creature foe)
    {
        enum uint reign = 67_712, flame = 67_713, pillar = 67_714, holyShock = 25_912;
        wear(party, reign);
        party.proc(ProcFlag.dealHarmfulSpell, foe, 1000, holyShock);
        assert(party.stacksOf(flame) == 0, "a mote without a critical strike");
        foreach (mote; 1 .. 3)
        {
            party.proc(ProcFlag.dealHarmfulSpell, foe, 1000, holyShock, ProcEx.criticalHit);
            assert(party.stacksOf(flame) == mote, text(party.stacksOf(flame)));
            party.run(3.seconds);
        }
        assert(!party.cast_(pillar));
        party.proc(ProcFlag.dealHarmfulSpell, foe, 1000, holyShock, ProcEx.criticalHit);
        assert(party.cast_(pillar) && party.stacksOf(flame) == 0, party.seen());
        party.run(3.seconds);
        party.proc(ProcFlag.dealHarmfulSpell, foe, 1000, holyShock, ProcEx.criticalHit);
        assert(party.stacksOf(flame) == 1);
        takeOff(party, reign);
        assert(party.stacksOf(flame) == 0, "the motes outlasted the trinket");

        enum uint abomination = 71_406, anger = 71_432, offHand = 71_434, shortsword = 25;
        foreach (hand; [equipmentSlotMainhand, equipmentSlotOffhand]) // (its blows need a weapon in the hand)
            party.hero.inventory.equipNew(itemPos(inventorySlotBag0, hand), shortsword);
        wear(party, abomination);
        foreach (swing; 0 .. 100)
        {
            if (party.cast_(offHand))
                break;
            assert(party.stacksOf(anger) < 8);
            party.proc(ProcFlag.dealMeleeSwing, foe, hand: 1);
        }
        assert(party.cast_(offHand) && party.stacksOf(anger) == 0, party.seen());
        takeOff(party, abomination);
    }

    /// Brittle Armor wanes by a tenth at each blow taken; Deadly Precision by a fifth at each critical strike.
    private void waning(Scene party, Creature foe)
    {
        enum uint badge = 24_574, armor = 24_575, crystal = 71_563, precision = 71_564;
        const before = party.hero.values.armor;
        wear(party, badge);
        assert(party.stacksOf(armor) == 10, text(party.stacksOf(armor)));
        const worn = party.hero.values.armor;
        party.proc(ProcFlag.takeMeleeSwing, foe);
        assert(party.stacksOf(armor) == 9);
        assert(before < party.hero.values.armor && party.hero.values.armor < worn, "the armor did not follow");
        takeOff(party, badge);
        assert(party.stacksOf(armor) == 0);

        wear(party, crystal);
        foreach_reverse (left; 0 .. 5)
        {
            assert(party.stacksOf(precision) == left + 1, text(party.stacksOf(precision)));
            party.proc(ProcFlag.dealMeleeSwing, foe, how: ProcEx.criticalHit);
        }
        assert(party.stacksOf(precision) == 0);
    }

    /// Greatness raises a paladin's strength, his highest; Deathbringer's Will gives one of his class's forms.
    private void stats(Scene party, Creature foe)
    {
        enum uint greatness = 57_345, strong = 60_229, will = 71_519;
        static immutable uint[3] forms = [71_484, 71_491, 71_492];
        wear(party, greatness);
        wear(party, will);
        foreach (swing; 0 .. 60)
            party.proc(ProcFlag.dealMeleeSwing, foe);
        assert(party.hero.auras.find(strong) !is null, party.seen());
        assert(forms[].any!(form => party.hero.auras.find(form) !is null), party.seen());
        takeOff(party, greatness);
        takeOff(party, will);
    }

    /// Val'anyr's shield adds up to 15% of each heal; Frozen Shadoweave's heal is 2% of the damage.
    private void shares(Scene party, Creature foe)
    {
        enum uint blessing = 64_411, shield = 64_413, flash = 48_785;
        wear(party, blessing);
        auto me = party.heroes[0].session.character;
        foreach (heals; 1 .. 3)
        {
            me.auras.procAuras(ProcFlag.dealHelpfulSpell, party.heroUnit,
                ProcHit(party.w.context.worldData.spells.spell(flash), ProcEx.normalHit, 2000));
            assert(party.amountOf(shield) == 300 * heals, text(party.amountOf(shield)));
        }
        takeOff(party, blessing);
        takeOff(party, shield);

        enum uint shadoweave = 39_372, shadowBolt = 47_809;
        wear(party, shadoweave);
        setHealth(party, 50);
        const before = party.hero.values.health;
        party.proc(ProcFlag.dealHarmfulSpell, foe, 10_000, shadowBolt);
        assert(party.hero.values.health >= before + 200, text(party.hero.values.health - before));
        takeOff(party, shadoweave);
    }

    /// Ten Soul Fragments: Chaos Bane at the foe, its strength on the bearer, and none gathered meanwhile.
    private void shadowmourne(Scene party, Creature foe)
    {
        enum uint axe = 71_903, fragment = 71_905, bane = 71_904, strength = 73_422, glow = 72_521, bright = 72_523;
        wear(party, axe);
        foreach (swing; 0 .. 300)
        {
            if (party.cast_(bane))
                break;
            party.proc(ProcFlag.dealMeleeSwing, foe);
            const stacks = party.stacksOf(fragment);
            assert((stacks > 0 && stacks < 6) == (party.hero.auras.find(glow) !is null), text(stacks));
            assert((stacks >= 6) == (party.hero.auras.find(bright) !is null), text(stacks));
        }
        assert(party.cast_(bane) && party.hero.auras.find(strength) !is null, party.seen());
        foreach (swing; 0 .. 60)
            party.proc(ProcFlag.dealMeleeSwing, foe);
        assert(party.stacksOf(fragment) == 0, "fragments gathered while Chaos Bane's strength lasts");
        takeOff(party, axe);
    }

    /// The Pendant of Might does nothing for one exalted with neither side, the Light's for one with the Aldor.
    private void pendant(Scene party, Creature foe)
    {
        enum uint might = 45_482, lightsStrength = 45_480, aldor = 932;
        wear(party, might);
        foreach (swing; 0 .. 60)
            party.proc(ProcFlag.dealMeleeSwing, foe);
        assert(!party.hero.auras.find(lightsStrength));
        party.heroes[0].session.character.reputations.modifyReputation(aldor, 60_000);
        foreach (swing; 0 .. 60)
            party.proc(ProcFlag.dealMeleeSwing, foe);
        assert(party.hero.auras.find(lightsStrength) !is null, party.seen());
        takeOff(party, might);
    }

    private void useEffects(Scene party)
    {
        const me = party.hero.guid;
        enum uint north = 67_019, boosts = 55_004, gem = 23_725, dice = 47_770, hat = 29_830, oil = 53_808,
            brew = 51_010, crazy = 53_750, book = 64_323, drums = 69_378, feast = 57_426, illusion = 57_350;
        party.castTriggered(0, north, me);
        assert(party.hero.auras.find(67_016) || party.hero.auras.find(67_018), "the flask gave a paladin nothing");
        party.castTriggered(0, boosts, me);
        assert(party.hero.auras.find(54_861) !is null);
        party.castTriggered(0, gem, me);
        assert(party.hero.auras.find(23_782) !is null);
        party.castTriggered(0, drums, me);
        assert(party.hero.auras.find(72_586) !is null);

        party.castTriggered(0, dice, me);
        assert(party.texts.canFind!(line => line.text.canFind("Decahedral Dwarven Dice")), party.seen());
        party.castTriggered(0, feast, me);
        assert(party.texts.canFind!(line => line.text.canFind("prepares a Fish Feast")), party.seen());

        party.castTriggered(0, hat, me);
        assert([23_584u, 23_585, 23_586].any!(beer => party.hero.inventory.count(beer) == 1));

        foreach (drink; 0 .. 40)
        {
            if (party.hero.auras.find(53_806))
                break;
            party.castTriggered(0, oil, me);
        }
        assert(party.hero.auras.find(53_806) !is null && party.hero.values.displayId == 22_512);
        takeOff(party, 53_806);
        party.castTriggered(0, brew, me);
        assert([25_232u, 25_236].canFind(party.hero.values.displayId), text(party.hero.values.displayId));

        const casts = party.casts.length;
        party.castTriggered(0, crazy, me);
        assert(party.casts[casts .. $].any!(c => c.spell != crazy), party.seen());

        const known = party.hero.spells.length;
        party.castTriggered(0, book, me);
        assert(party.hero.spells.length == known + 1, "the book taught no glyph");

        party.castTriggered(0, illusion, me);
        takeOff(party, illusion);
        assert(party.cast_(60_242), party.seen());
    }

    /// Extract Gas: the cloud's motes in the engineer's bags, the cloud gone.
    unittest
    {
        if (!haveRealData())
            return;
        enum uint cloud = 17_378, extract = 30_427, moteOfWater = 22_578;
        auto party = new Scene(outland, Position(843.68, 7888.29, 17.95), [paladin], 70, withTerrain: true);
        auto gas = party.the(cloud);
        party.moveHeroes(gas.position);
        const before = party.hero.inventory.count(moteOfWater);
        party.heroes[0].session.character.spells.castSpell(party.w.context.worldData.spells.spell(extract),
            SpellTargets(mask: TargetFlags.self), imported!"std.typecons".No.triggered, 0);
        party.listen();
        assert(party.runUntil(() => party.hero.inventory.count(moteOfWater) > before, 8.seconds), party.seen());
        assert(party.runUntil(() => party.map.creatureAt(gas.guid) is null || !gas.alive, 5.seconds), party.seen());
    }
}
