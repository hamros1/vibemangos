/// The Frostwing Halls on the 3.3.5a raid data.
module dmangos.world.tests.wrathfrostwing;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.protocol.spell : ClientUseItem;
    import dmangos.scripting : EncounterState, UnitFlag, msecs, seconds, tag;
    import dmangos.world.character.inventory : Item;
    import dmangos.world.combat.unit : Blow, dealDamage;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.session.packets : ClientGuid;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import dmangos.world.tests.realscriptkit_raids : Scene, classPaladin, classWarrior, spawnOf;
    import dmangos.world.tests.realspelltests : haveRealData;

    private enum uint citadel = 631, saurfang = 37_813, crok = 37_129, svalna = 37_126, spear = 38_248, dreamwalker = 36_789;
    private enum uint dreamGate = 201_375, dreamExit = 201_374, wyrmGate = 201_373, frostSigil = 202_181;
    private enum uint frostPad = 202_246, archmage = 37_868, rimefang = 37_533, spinestalker = 37_534;
    private enum uint sindragosa = 36_853, tomb = 36_980;
    private enum uint svalnaState = tag!"icecrown.svalna", dreamState = tag!"icecrown.dreamwalker";
    private enum uint sindragosaState = tag!"icecrown.sindragosa";
    private enum uint holyLight = 48_782, dreamAura = 70_766, aetherShield = 71_463, impale = 71_443;

    unittest
    {
        if (!haveRealData())
            return;

        foreach (mode; [cast(ubyte) 0, cast(ubyte) 3])
        {
            auto start = spawnOf(citadel, saurfang);
            auto raid = new Scene(citadel, start, [classPaladin, classWarrior, classPaladin, classWarrior,
                classWarrior, classPaladin], 80, raidDifficulty: mode);
            raid.run(400.msecs);
            raid.clear(start, 50, [saurfang]);
            raid.kill(raid.the(saurfang));
            raid.run(6.seconds);
            raid.moveHeroes(spawnOf(citadel, crok));
            raid.run(400.msecs);
            runGauntlet(raid);
            rescueDragon(raid, mode);
            killFrostwyrms(raid);
            faceSindragosa(raid, mode);
        }
    }

    package void runGauntlet(Scene raid)
    {
        auto at = spawnOf(citadel, svalna);
        raid.enterTrigger(5616);
        raid.run(36.seconds); // (what the party and Svalna have to say comes first)
        assert(raid.said(36_945) && raid.said(36_946), raid.seen());
        assert(raid.ask(svalnaState) == EncounterState.special);
        static immutable float[4] edges = [2655, 2615, 2550, 2470];
        foreach (pack, y; [2636.39f, 2576.20f, 2524.27f])
        {
            raid.moveHeroes(Position(4356.8f, y, 351.10f, 4.712389f));
            foreach (entry; [37_127, 37_132, 37_133, 37_134, 38_125])
                foreach (foe; raid.all(entry))
                    if (foe.position.y >= edges[pack + 1]) // (some come up the hall to meet the party)
                        raid.kill(foe);
            raid.run(15.seconds);
        }

        raid.moveHeroes(at);
        auto sister = raid.the(svalna);
        assert(raid.runUntil(() => !(sister.values.unitFlags & UnitFlag.immuneToPlayer), 50.seconds), raid.seen());
        uint risen;
        foreach (entry; [37_491, 37_493, 37_494, 37_495])
            if (raid.find(entry))
                ++risen;
        assert(risen == 2, "Svalna did not raise both fallen captains");
        raid.engage(sister);
        assert(raid.runUntil(() => raid.find(spear) !is null && sister.auras.find(aetherShield) !is null, 25.seconds),
            raid.seen());
        auto projectile = raid.the(spear);
        foreach (i; 0 .. raid.heroes.length)
            if (!raid.hero(i).auras.find(impale))
            {
                raid.placeHero(i, projectile.position);
                raid.heroes[i].write(Opcode.CMSG_SPELLCLICK, ClientGuid(projectile.guid));
                assert(raid.runUntil(() => !raid.find(spear), 3.seconds), raid.seen());
                // (again, should the fight have kept the rescuer from throwing: a captain's stun)
                foreach (attempt; 0 .. 5)
                {
                    returnSpear(raid, i, sister.guid);
                    if (raid.runUntil(() => !sister.auras.find(aetherShield), 1500.msecs))
                        break;
                }
                break;
            }
        foreach (i; 0 .. raid.heroes.length)
            assert(!raid.hero(i).auras.find(impale));
        assert(raid.runUntil(() => !sister.auras.find(aetherShield), 5.seconds), "the hurl failed to break Aether Shield");
        raid.kill(sister);
        assert(raid.ask(svalnaState) == EncounterState.done && raid.doorOpen(dreamGate));
    }

    private void returnSpear(Scene raid, size_t rescuer, ulong target)
    {
        Item carried;
        foreach (item; raid.hero(rescuer).inventory.all())
            if (item.entry == 50_307)
            {
                carried = item;
                break;
            }
        assert(carried !is null, "clicking the spear did not put it in the rescuer's bag");
        auto sister = raid.the(svalna);
        raid.placeHero(rescuer, sister.position);
        const request = ClientUseItem(carried.bagSlot, carried.slot, 1, 71_466, carried.fullGuid, 0, 0,
            SpellTargets(TargetFlags.unit, target)).encode();
        raid.heroes[rescuer].write(request.opcode, request.body_);
    }

    package void rescueDragon(Scene raid, ubyte mode)
    {
        auto at = spawnOf(citadel, dreamwalker);
        at.x += 12;
        raid.moveHeroes(at);
        raid.run(300.msecs);
        auto dragon = raid.the(dreamwalker);
        assert(raid.all(archmage).length == (mode & 1 ? 6 : 4));
        assert(dragon.values.health == dragon.values.maxHealth / 2);
        raid.castTriggered(0, holyLight, dragon.guid);
        assert(raid.ask(dreamState) == EncounterState.inProgress && !raid.doorOpen(dreamGate));
        raid.listen();
        assert(raid.opcodes.get(Opcode.SMSG_UPDATE_INSTANCE_ENCOUNTER_UNIT, 0), "no frame for Valithria");
        if (!mode)
        {
            dealDamage(raid.map.unitOf(raid.the(archmage)), raid.map.unitOf(dragon), dragon.values.health, Blow.spell());
            assert(raid.runUntil(() => raid.ask(dreamState) == EncounterState.failed, 2.seconds), raid.seen());
            assert(dragon.alive && dragon.values.health == dragon.values.maxHealth / 2 && raid.doorOpen(dreamGate));
            raid.run(6.seconds);
            raid.castTriggered(0, holyLight, dragon.guid);
            assert(raid.ask(dreamState) == EncounterState.inProgress, "Valithria's rescue could not be attempted again");
        }
        const portal = mode & 2 ? 38_430 : 37_945;
        assert(raid.runUntil(() => raid.find(portal) !is null, 48.seconds), raid.seen());
        auto door = raid.the(portal);
        raid.placeHero(0, door.position);
        raid.heroes[0].write(Opcode.CMSG_SPELLCLICK, ClientGuid(door.guid));
        assert(raid.runUntil(() => raid.hero().auras.find(dreamAura) !is null, 3.seconds), raid.seen());
        assert(raid.hero().phaseMask & 16, "the portal did not phase its player into the dream");
        const cloudEntry = mode & 2 ? 38_421 : 37_985, gift = mode & 2 ? 71_941 : 70_873;
        auto cloud = raid.the(cloudEntry);
        raid.placeHero(0, cloud.position);
        assert(raid.runUntil(() => raid.hero().auras.find(gift) !is null, 3.seconds), raid.seen());
        foreach (i; 1 .. raid.heroes.length)
            assert(!raid.hero(i).auras.find(gift), "a cloud reached a player outside the dream");
        assert(raid.runUntil(() => raid.hero().auras.find(dreamAura) is null, 23.seconds), raid.seen());

        raid.placeHero(0, dragon.position);
        dragon.values.setHealth(dragon.values.maxHealth - 1);
        raid.castTriggered(0, holyLight, dragon.guid);
        assert(raid.ask(dreamState) == EncounterState.done && raid.doorOpen(dreamExit));
        enum uint[4] cache = [201_959, 202_338, 202_339, 202_340];
        assert(raid.objects(cache[mode]).length == 1, "the completion cache is missing");
        raid.run(6.seconds);
        raid.reload();
        assert(raid.ask(dreamState) == EncounterState.done && raid.doorOpen(dreamExit));
        assert(raid.completedEncounters() & (1u << 9), "the saved heal did not credit Valithria");
        assert(!raid.find(dreamwalker), "the rescued dragon respawned on reload");
        assert(raid.objects(cache[mode]).length == 1, "the completion cache did not survive reload");
    }

    package void killFrostwyrms(Scene raid)
    {
        raid.enterTrigger(5604);
        auto handler = raid.the(37_531);
        auto guardPost = handler.position;
        raid.moveHeroes(guardPost);
        raid.engage(handler);
        assert(raid.runUntil(() => raid.cast_(71_350, handler.guid), 7.seconds), raid.seen());
        raid.clear(guardPost, 90, [rimefang, spinestalker]);
        auto at = spawnOf(citadel, rimefang);
        raid.moveHeroes(at);
        raid.run(300.msecs);
        auto first = raid.the(rimefang), second = raid.the(spinestalker);
        raid.engage(first);
        raid.engage(second);
        assert(raid.runUntil(() => raid.cast_(71_386, first.guid) && raid.cast_(36_922, second.guid), 19.seconds),
            raid.seen());
        raid.kill(first);
        assert(!raid.find(sindragosa), "Sindragosa landed before the second sentry died");
        raid.kill(second);
        assert(raid.runUntil(() => raid.find(sindragosa) !is null, 5.seconds), raid.seen());
    }

    private void faceSindragosa(Scene raid, ubyte mode)
    {
        import dmangos.protocol.movement : ServerKnockBack;

        auto boss = raid.the(sindragosa);
        raid.moveHeroes(boss.position);
        raid.run(400.msecs);
        raid.engage(boss);
        auto distant = boss.position;
        distant.y += 24;
        raid.placeHero(0, distant);
        const knockBack = cast(ushort) ServerKnockBack.opcode;
        const pulls = raid.opcodes.get(knockBack, 0);
        assert(raid.ask(sindragosaState) == EncounterState.inProgress && !raid.doorOpen(wyrmGate));
        assert(raid.runUntil(() => raid.cast_(70_117, boss.guid) && raid.find(tomb) !is null, 100.seconds),
            raid.seen());
        assert(raid.opcodes.get(knockBack, 0) > pulls, "Icy Grip did not pull a distant player toward Sindragosa");
        const blocks = raid.objects(201_722).length;
        assert(blocks > 0, "the rooted player has no Ice Block");
        raid.kill(raid.the(tomb));
        assert(raid.objects(201_722).length + 1 == blocks, "the dead Ice Tomb left its block behind");
        raid.hurtTo(boss, 32);
        assert(raid.runUntil(() => raid.cast_(mode == 3 ? 72_530 : 70_127), 75.seconds), raid.seen());
        raid.kill(boss);
        assert(raid.ask(sindragosaState) == EncounterState.done && raid.doorOpen(wyrmGate));
        assert(boss.loot !is null && boss.tappedBy(raid.hero().guid, 0), "Sindragosa did not award her raid loot");
        raid.moveHeroes(Position(4357.07f, 2714.72f, 347.406f));
        raid.run(300.msecs);
        assert(!raid.doorOpen(frostSigil), "Sindragosa's death left the Frostwing sigil up");
        raid.reload();
        assert(raid.ask(sindragosaState) == EncounterState.done && !raid.doorOpen(frostSigil));
        assert(raid.completedEncounters() & (1u << 10), "the saved kill did not credit Sindragosa");
    }
}
