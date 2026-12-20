/// The Coliseum's round order, fight mechanics, reward chests, and persisted heroic attempts on 3.3.5a data.
module dmangos.world.tests.wrathtrial;

version (unittest):

import dmangos.log : info;
import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.protocol.spell : ClientCastSpell;
    import dmangos.scripting : EncounterState, msecs, seconds, tag;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.buildings : BuildingState;
    import dmangos.world.objects.gameobject : GameObject;
    import dmangos.world.objects.movement : Position;
    import dmangos.protocol.opcodes : Opcode;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classMage, classPaladin, classPriest, classWarrior, spawnOf;
    import std.format : format;

    private enum uint coliseum = 649, barrett = 34_816, heroicBarrett = 35_909;
    private enum uint gormok = 34_796, acidmaw = 35_144, dreadscale = 34_799, icehowl = 34_797;
    private enum uint jaraxxus = 34_780, portal = 34_825, mistress = 34_826;
    private enum uint fjola = 34_497, eydis = 34_496, lightSource = 34_568, lightEssence = 65_686;
    private enum uint darkSource = 34_567, darkEssence = 65_684;
    private enum uint anubarak = 34_564, sphere = 34_606, burrower = 34_607, floor = 195_527, gate = 195_647;
    private enum uint pursuer = 34_660, scarab = 34_605, submerged = 65_981, emerged = 65_982;
    private enum uint activeRound = tag!"trial.round", roundState = tag!"trial.state", tries = tag!"trial.attempts";
    private enum uint[4] cache = [195_631, 195_632, 195_633, 195_635];
    private enum uint[4] impale = [66_331, 67_477, 67_478, 67_479];
    private enum uint[4] incinerate = [66_237, 67_049, 67_050, 67_051];
    private enum uint[4] inferno = [66_242, 67_059, 67_060, 67_061];
    private enum uint[4] cold = [66_013, 67_700, 68_509, 68_510];
    private enum uint[4] swarm = [66_118, 67_630, 68_646, 68_647];
    private immutable Position arena = Position(563.67f, 138.5f, 395.08f, 1.57f);
    private immutable Position chest = Position(805.63f, 134.88f, 142.16f, 3.27f);
    private enum DedicatedCase { ordinary, eligible, usedHigherGear }

    unittest
    {
        if (!haveRealData())
            return;
        foreach (mode; 0 .. 4)
            clearTrial(cast(ubyte)mode);
        clearTrial(2, DedicatedCase.eligible);
        clearTrial(2, DedicatedCase.usedHigherGear);
    }

    private void clearTrial(ubyte mode, DedicatedCase dedicated = DedicatedCase.ordinary)
    {
        const announcer = mode & 2 ? heroicBarrett : barrett;
        auto raid = new Scene(coliseum, spawnOf(coliseum, announcer), [classWarrior, classPaladin, classPriest, classMage],
            80, raidDifficulty: mode);
        const attemptedDedicated = dedicated != DedicatedCase.ordinary;
        assert(raid.ask(activeRound) == 0 && raid.ask(tries) == 50, "the Coliseum did not initialize");
        if (attemptedDedicated)
            wearDedicatedGear(raid);
        else if (mode & 2)
            abandonOpening(raid, announcer);
        defeatBeasts(raid, announcer, mode, dedicated);
        if (attemptedDedicated)
        {
            raid.restartAfterCrash();
            assert(raid.ask(activeRound) == 1 && raid.ask(tries) == 50, raid.savedData());
        }
        defeatJaraxxus(raid, announcer, mode);
        defeatChampions(raid, announcer, mode);
        defeatTwins(raid, announcer, mode);
        defeatAnubarak(raid, announcer, mode);
        assert(raid.earned(4080) == (dedicated == DedicatedCase.eligible), "the raid's Dedicated Insanity award was wrong");
        assert(raid.completedEncounters() == 31, raid.savedData());
        raid.reload();
        assert(raid.ask(roundState) == EncounterState.done && raid.completedEncounters() == 31, raid.savedData());
        assert(raid.ask(tries) == ((mode & 2) && !attemptedDedicated ? 49 : 50), "the saved tribute count changed");
    }

    private void wearDedicatedGear(Scene raid)
    {
        import dmangos.world.core.defines : equipmentSlotBack, equipmentSlotMainhand, equipmentSlotTrinket1;

        raid.equipLoot(0, 47_967, equipmentSlotMainhand); // Crusader's Glory from 10-player heroic Jaraxxus
        raid.equipLoot(1, 48_722, equipmentSlotTrinket1); // Shard of the Crystal Heart, Emblems of Triumph
        raid.equipLoot(2, 47_089, equipmentSlotBack); // Cloak of Displacement, binds on equip
        raid.equipLoot(3, 48_671, equipmentSlotBack); // Drape of Bitter Incantation, the 10-player tribute cloak
    }

    private void startRound(Scene raid, uint announcer)
    {
        raid.moveHeroes(spawnOf(coliseum, announcer));
        raid.run(400.msecs);
        auto master = raid.the(announcer);
        raid.placeHero(0, master.position);
        raid.gossip(master, [0]);
        raid.moveHeroes(arena);
    }

    private void abandonOpening(Scene raid, uint announcer)
    {
        startRound(raid, announcer);
        assert(raid.runUntil(() => raid.find(gormok) !is null, 45.seconds), raid.seen());
        raid.moveHeroes(Position(563.62f, 56, 395.2f));
        assert(raid.runUntil(() => raid.ask(tries) == 49, 4.seconds), "leaving the heroic arena spent no attempt");
        assert(raid.runUntil(() => raid.find(gormok) is null && raid.doorOpen(gate), 2.seconds));
        raid.reload();
        assert(raid.ask(activeRound) == 0 && raid.ask(tries) == 49, raid.savedData());
    }

    private void awaitRound(Scene raid, uint round, uint mask)
    {
        assert(raid.runUntil(() => raid.ask(activeRound) == round && raid.completedEncounters() == mask, 2.seconds),
            format!"round %s (wanted %s) and encounter mask %s (wanted %s). %s"(
                raid.ask(activeRound), round, raid.completedEncounters(), mask, raid.savedData()));
    }

    private void defeatBeasts(Scene raid, uint announcer, ubyte mode, DedicatedCase dedicated)
    {
        startRound(raid, announcer);
        assert(raid.runUntil(() => raid.find(gormok) !is null, 45.seconds), "Barrett did not release Gormok");
        assert(!raid.doorOpen(gate));
        auto boss = raid.the(gormok);
        assert(raid.runUntil(() => raid.cast_(impale[mode], boss.guid) && raid.find(34_800), 28.seconds), raid.seen());
        if (dedicated == DedicatedCase.usedHigherGear)
        {
            import dmangos.world.core.defines : equipmentSlotMainhand;

            raid.equipLoot(0, 47_506, equipmentSlotMainhand); // Silverwing Defender from 25-player heroic Twins
            raid.equipLoot(0, 47_967, equipmentSlotMainhand);
        }
        raid.kill(boss);
        assert(raid.runUntil(() => raid.find(acidmaw) && raid.find(dreadscale), 11.seconds));
        auto acid = raid.the(acidmaw);
        auto fire = raid.the(dreadscale);
        assert(raid.runUntil(() => raid.cast_(66_845, acid.guid) && raid.cast_(66_845, fire.guid), 62.seconds), raid.seen());
        assert(raid.runUntil(() => raid.cast_(66_947, acid.guid) && raid.cast_(66_947, fire.guid), 7.seconds));
        raid.kill(fire);
        assert(raid.cast_(68_335, acid.guid), "the other worm did not enrage");
        sufferToxin(raid, mode);
        raid.kill(acid);
        assert(raid.runUntil(() => raid.find(icehowl) !is null, 11.seconds));
        boss = raid.the(icehowl);
        meetCharge(raid, boss, mode);
        raid.kill(boss);
        awaitRound(raid, 1, 1);
    }

    /// Acidmaw's Paralytic Toxin takes a tenth more of its victim's speed with each tick, till there is none left.
    private void sufferToxin(Scene raid, ubyte mode)
    {
        import std.math : abs;

        enum uint paralysis = 66_830, bile = 66_869;
        const toxin = [66_823u, 67_618, 67_619, 67_620][mode];
        foreach (k; 0 .. raid.heroes.length) // (an older one gone, and what is left of Dreadscale's bile: it cures)
            foreach (old; [toxin, bile])
                if (auto coat = raid.hero(k).auras.find(old))
                    raid.heroes[k].session.character.auras.removeAura(coat);
        size_t sick = size_t.max;
        assert(raid.runUntil(() {
            foreach (k; 0 .. raid.heroes.length)
                if (raid.hero(k).auras.find(toxin) !is null)
                    sick = k;
            return sick != size_t.max;
        }, 50.seconds), "Acidmaw poisoned nobody. " ~ raid.seen());
        auto slow = raid.hero(sick).auras.find(toxin);
        const first = abs(slow.amount[0]);
        assert(first < 30, "the toxin began with too much of its slow");
        assert(raid.hero(sick).auras.find(paralysis) is null, "the toxin paralysed at once");
        raid.run(4200.msecs);
        assert(abs(slow.amount[0]) == first + 20, format!"two ticks took the slow from %s to %s"(first, slow.amount[0]));
        assert(raid.runUntil(() => raid.hero(sick).auras.find(paralysis) !is null, 17.seconds),
            "the toxin never paralysed its victim");
        assert(abs(slow.amount[0]) == 100);
    }

    /// Icehowl charges the way he glared, to the wall: those in his way are trampled and he rages (10-man here: all of
    /// them step aside, and the wall dazes him).
    private void meetCharge(Scene raid, Creature boss, ubyte mode)
    {
        const rage = [66_759u, 67_657, 67_658, 67_659][mode];
        const crash = [66_683u, 67_660, 67_661, 67_662][mode];
        assert(raid.runUntil(() => raid.cast_(crash, boss.guid), 58.seconds), "Icehowl never leapt. " ~ raid.seen());
        Position way = arena;
        way.x += 18; // (in earshot of his glare)
        raid.moveHeroes(way);
        assert(raid.runUntil(() => raid.said(35_675), 5.seconds), "Icehowl never glared. " ~ raid.seen());
        way.x -= 38;
        if (mode == 0)
            raid.moveHeroes(way);
        const daze = 66_758;
        assert(raid.runUntil(() => raid.cast_(mode ? rage : daze, boss.guid), 14.seconds), raid.seen());
        assert(raid.cast_(66_734, boss.guid) == (mode != 0) && !raid.cast_(mode ? daze : rage, boss.guid), raid.seen());
        assert(Scene.distance(boss.position, arena) > 38, "the charge stopped short of the wall");
    }

    private void defeatJaraxxus(Scene raid, uint announcer, ubyte mode)
    {
        startRound(raid, announcer);
        assert(raid.runUntil(() => raid.find(jaraxxus) !is null, 75.seconds), raid.seen());
        auto demon = raid.the(jaraxxus);
        size_t afflicted = size_t.max;
        assert(raid.runUntil(() {
            foreach (k; 0 .. raid.heroes.length)
                if (raid.hero(k).auras.find(incinerate[mode]) !is null)
                {
                    afflicted = k;
                    return true;
                }
            return false;
        }, 55.seconds), "Incinerate Flesh failed to land. " ~ raid.seen());
        auto hero = raid.hero(afflicted);
        auto debuff = hero.auras.find(incinerate[mode]);
        const budget = debuff.amount[0];
        assert(budget > 0);
        raid.castTriggered(1, 48_782, hero.guid);
        assert(debuff.amount[0] < budget, "Holy Light did not count toward Incinerate Flesh");
        raid.castTriggered(2, 48_068, hero.guid);
        const afterDirect = debuff.amount[0];
        assert(raid.runUntil(() => debuff.amount[0] < afterDirect, 5.seconds), "Renew did not count toward Incinerate Flesh");
        foreach (_; 0 .. 60)
        {
            if (hero.auras.find(incinerate[mode]) is null)
                break;
            raid.castTriggered(1, 48_782, hero.guid);
        }
        assert(hero.auras.find(incinerate[mode]) is null && !raid.cast_(inferno[mode], demon.guid));
        assert(raid.runUntil(() => raid.find(portal) && raid.find(mistress), 10.seconds), raid.seen());
        if (mode & 2)
        {
            auto gateway = raid.the(portal);
            raid.kill(gateway);
            assert(!gateway.alive, "heroic Nether Portal was unattackable");
            const kiss = [66_334u, 67_905, 67_906, 67_907][mode]; // (three of the four have mana)
            uint kissed()
            {
                uint count;
                foreach (k; 0 .. raid.heroes.length)
                    count += raid.hero(k).auras.find(kiss) !is null;
                return count;
            }
            assert(raid.runUntil(() => kissed() != 0, 20.seconds), "the Mistress kissed nobody");
            assert(kissed() == (mode & 1 ? 3 : 2), format!"%s were kissed at once"(kissed()));
            assert(raid.hero(0).auras.find(kiss) is null, "the Mistress kissed a warrior");
        }
        assert(raid.runUntil(() => raid.cast_(inferno[mode], demon.guid), 57.seconds),
            "an uncleared Incinerate Flesh did not trigger Burning Inferno");
        raid.kill(demon);
        awaitRound(raid, 2, 3);
    }

    private void defeatChampions(Scene raid, uint announcer, ubyte mode)
    {
        startRound(raid, announcer);
        Creature[] champions;
        assert(raid.runUntil(() {
            champions.length = 0;
            foreach (entry; 34_441 .. 34_476)
                if (auto champion = raid.find(entry))
                    champions ~= champion;
            return champions.length == (mode & 1 ? 10 : 6);
        }, 50.seconds), "the opposing faction's roster was incomplete");
        foreach (champion; champions)
            assert(champion.ai.inCombat, "a champion never entered combat");
        raid.run(8.seconds);
        foreach (champion; champions)
            raid.kill(champion);
        assert(raid.runUntil(() => raid.ask(activeRound) == 3 && raid.objects(cache[mode]).length == 1, 3.seconds),
            "the champions did not release their cache. " ~ raid.savedData());
        assert(raid.completedEncounters() == 7);
        assert(raid.earned(mode & 1 ? 3814 : 3798), "the champions fell within a minute: Resilience Will Fix It");
        openChest(raid, raid.objects(cache[mode])[0]);
        raid.reload();
        assert(raid.ask(activeRound) == 3 && raid.completedEncounters() == 7, raid.savedData());
    }

    private void defeatTwins(Scene raid, uint announcer, ubyte mode)
    {
        startRound(raid, announcer);
        assert(raid.runUntil(() => raid.find(fjola) && raid.find(eydis) && raid.find(lightSource), 35.seconds), raid.seen());
        auto light = raid.the(fjola);
        auto dark = raid.the(eydis);
        auto shadow = raid.the(darkSource);
        raid.placeHero(0, shadow.position);
        raid.gossip(shadow, [0]);
        assert(raid.hero(0).auras.find(darkEssence) !is null, "dark essence could not be taken");
        auto source = raid.the(lightSource);
        raid.placeHero(0, source.position);
        raid.gossip(source, [0]);
        assert(raid.hero(0).auras.find(lightEssence) !is null && raid.hero(0).auras.find(darkEssence) is null,
            "attuning to light did not clear dark essence");
        raid.moveHeroes(arena);
        raid.hurtTo(light, 70);
        assert(raid.healthOf(dark) < 75, "the twins did not share damage");
        raid.kill(light);
        assert(raid.runUntil(() => raid.ask(activeRound) == 4 && raid.find(eydis) is null, 2.seconds), raid.savedData());
        assert(raid.earned(mode & 1 ? 3815 : 3799), "both twins fell within three minutes: Salt and Pepper");
        assert(light.loot is null || dark.loot is null, "both twins can be looted");
        assert(raid.completedEncounters() == 15 && raid.hero(0).auras.find(lightEssence) is null);
    }

    private void defeatAnubarak(Scene raid, uint announcer, ubyte mode)
    {
        startRound(raid, announcer);
        auto ground = raid.objects(floor)[0];
        assert(raid.runUntil(() => ground.buildingState == BuildingState.damaged, 65.seconds), "the arena floor stayed intact");
        raid.moveHeroes(spawnOf(coliseum, anubarak));
        raid.run(400.msecs);
        auto boss = raid.the(anubarak);
        raid.engage(boss);
        raid.fallTo(boss, 3);
        assert(raid.runUntil(() => raid.all(sphere).length == 6, 3.seconds), "Anub'arak did not create its six frost spheres");
        foreach (one; raid.all(sphere))
            foreach (other; raid.all(sphere))
                assert(one is other || Scene.distance(one.position, other.position) > 20, "the spheres hang together");
        auto ice = raid.the(sphere);
        raid.kill(ice);
        assert(raid.runUntil(() => raid.cast_(65_882, ice.guid), 3.seconds), "a shot-down sphere left no permafrost");
        assert(raid.runUntil(() => raid.cast_(cold[mode], boss.guid) && raid.find(burrower), 25.seconds), raid.seen());
        if (mode == 3)
            fendOffPursuit(raid, boss, ice);
        raid.hurtTo(boss, 29);
        assert(raid.runUntil(() => raid.cast_(swarm[mode], boss.guid) && raid.cast_(66_240, boss.guid), 8.seconds), raid.seen());
        raid.kill(boss);
        assert(raid.runUntil(() => raid.ask(roundState) == EncounterState.done, 4.seconds), raid.savedData());
        raid.moveHeroes(chest);
        raid.run(400.msecs);
        if (mode & 2)
        {
            const full = raid.ask(tries) == 50;
            assert(raid.earned(mode & 1 ? 3818 : 3809) && raid.earned(mode & 1 ? 3819 : 3810) == full,
                "the attempts remaining should determine the ordinary Tribute achievements");
            const trophy = mode & 1 ? (full ? 195_669 : 195_670) : (full ? 195_665 : 195_666);
            auto trophies = raid.objects(trophy);
            assert(trophies.length == 1, "the raid earned the wrong tribute chest");
            openChest(raid, trophies[0]);
        }
    }

    /// What might keep the first hero from opening `chest`.
    private string opener(Scene raid, GameObject chest)
    {
        import std.math : sqrt;

        auto me = raid.hero(0);
        string told = format!"The hero (%s, %s yards away) has auras"(me.alive ? "alive" : "dead",
            sqrt(me.position.distanceSq(chest.position)));
        foreach (aura; me.auras.list)
            told ~= format!" %s"(aura.spell.id);
        return told ~ ". ";
    }

    private void openChest(Scene raid, GameObject chest)
    {
        raid.placeHero(0, chest.position);
        const responses = raid.opcodes.get(Opcode.SMSG_LOOT_RESPONSE, 0);
        const targets = SpellTargets(mask: TargetFlags.gameObject, gameObject: chest.guid);
        const opening = ClientCastSpell(1, 6_247, 0, targets).encode();
        bool opened()
        {
            return chest.loot !is null && raid.opcodes.get(Opcode.SMSG_LOOT_RESPONSE, 0) > responses;
        }
        uint tries;
        // What is left of the fight can keep the player from opening it (a champion's last Repentance lasts ten seconds): it
        // clicks again.
        while (!opened && tries++ < 5)
        {
            raid.heroes[0].write(opening.opcode, opening.body_);
            raid.runUntil(() => opened, 4.seconds);
        }
        if (tries > 1)
            info!"the reward chest opened at try %s"(tries);
        assert(opened, "the reward chest did not open. " ~ opener(raid, chest) ~ raid.seen());
        assert(chest.loot.items.length, "the reward chest contained no items");
    }

    private void fendOffPursuit(Scene raid, Creature boss, Creature ice)
    {
        raid.moveHeroes(ice.position);
        assert(raid.runUntil(() => raid.cast_(submerged, boss.guid) && raid.find(pursuer), 85.seconds),
            "Anub'arak did not submerge and send a pursuing spike");
        raid.forget();
        assert(raid.runUntil(() => raid.cast_(cold[3], boss.guid), 24.seconds) && !raid.cast_(emerged, boss.guid),
            "Penetrating Cold stopped while he was under the ground");
        assert(raid.runUntil(() => raid.map.findObject(ice.guid) is null && raid.find(scarab), 18.seconds),
            "the pursuing spike did not break on permafrost or the scarabs did not arrive");
        assert(raid.runUntil(() => raid.cast_(emerged, boss.guid), 70.seconds), "Anub'arak did not resurface");
    }
}
