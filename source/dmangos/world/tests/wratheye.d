/// The two Eyes of Eternity, from the client's Focusing Iris to the last vehicle and chest.
module dmangos.world.tests.wratheye;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.protocol.pet : ClientPetCastSpell;
    import dmangos.protocol.spell : ClientCastSpell;
    import dmangos.scripting : EncounterState, msecs, seconds, tag;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.gameobject : GameObject;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classMage, classPaladin, classPriest, classWarrior;
    import std.algorithm.searching : count;
    import std.format : format;

    private enum uint eye = 616, malygos = 28_859, vortex = 30_090, drake = 30_161;
    private enum uint lord = 30_245, scion = 30_249, spark = 30_084, platform = 193_070;
    private enum uint state = tag!"eye.stage";
    private immutable Position center = Position(754.39f, 1301.52f, 266.28f, 3.14f);
    private immutable Position gift = Position(754.54f, 1301.71f, 220.08f, 0);

    unittest
    {
        if (!haveRealData())
            return;
        clearEye(0);
        clearEye(1);
    }

    private void clearEye(ubyte mode)
    {
        auto raid = new Scene(eye, center, [classWarrior, classPaladin, classPriest, classMage],
            80, raidDifficulty: mode);
        auto iris = raid.objects(mode ? 193_960 : 193_958)[0];
        raid.use(iris);
        assert(raid.ask(state) == EncounterState.notStarted, "the Iris opened without its key");
        give(raid, mode ? 44_581 : 44_582);
        raid.use(iris);
        assert(raid.runUntil(() => raid.ask(state) == EncounterState.inProgress && raid.find(malygos), 8.seconds),
            "the keyed Iris failed to call Malygos");
        auto boss = raid.the(malygos);
        assert(raid.runUntil(() => raid.cast_(56_272, boss.guid) && raid.find(spark), 30.seconds), raid.seen());
        auto driver = raid.heroes[0].session.character;
        assert(raid.runUntil(() => driver.state.movement.transportGuid && raid.cast_(55_853), 25.seconds), raid.seen());
        const whirlwind = raid.map.creatureAt(driver.state.movement.transportGuid);
        assert(whirlwind !is null && whirlwind.spawn.entry == vortex);
        assert(raid.runUntil(() => !driver.state.movement.transportGuid, 13.seconds), "Vortex kept its passengers");
        raid.moveHeroes(boss.position); // (he speaks to those in earshot)
        raid.fallTo(boss, 3, [31_767, 31_768, 31_769]);
        raid.moveHeroes(center);
        raid.hurtTo(boss, 49);
        const lords = mode ? 4 : 2, scions = mode ? 8 : 4;
        assert(raid.runUntil(() => raid.all(lord).length == lords && raid.all(scion).length == scions, 12.seconds),
            format!"expected %s Lords and %s Scions, found %s and %s. Boss health %.1f%%, disks %s and %s. %s"(
                lords, scions, raid.all(lord).length, raid.all(scion).length, raid.healthOf(boss),
                raid.all(30_234).length, raid.all(30_248).length, raid.seen()));
        assert(raid.runUntil(() => raid.find(30_282) && raid.cast_(56_432), 14.seconds));
        foreach (kind; [lord, scion])
            foreach (rider; raid.all(kind))
                raid.kill(rider);
        assert(raid.runUntil(() => raid.all(drake).length == raid.heroes.length && driver.pets.charmed !is null,
            10.seconds), format!"wyrmrest skytalons %s, driver %s. %s"(raid.all(drake).length,
                driver.state.movement.transportGuid, raid.seen()));
        auto dragon = driver.pets.charmed;
        testDrake(raid, boss, dragon);
        if (mode)
            assert(raid.runUntil(() {
                foreach (mount; raid.all(drake)) // (the dragon's pulse would fell those that hover beside it)
                    mount.values.setHealth(mount.values.maxHealth);
                return raid.all(drake).count!(d => d.auras.find(60_936) !is null) == 3;
            }, 35.seconds), "the larger raid's surge did not take three drakes. " ~ raid.seen());
        raid.kill(boss);
        assert(raid.runUntil(() => raid.ask(state) == EncounterState.done && raid.completedEncounters() == 1,
            4.seconds), raid.savedData());
        openChest(raid, dragon, raid.objects(mode ? 193_967 : 193_905)[0]);
        raid.reload();
        assert(raid.ask(state) == EncounterState.done && raid.completedEncounters() == 1, raid.savedData());
    }

    private void testDrake(Scene raid, Creature boss, Creature dragon)
    {
        auto driver = raid.heroes[0].session.character;
        const target = SpellTargets(mask: TargetFlags.unit, unit: boss.guid);
        sendVehicleCast(raid, dragon, 1, 56_092, target);
        assert(!boss.auras.find(56_092, dragon.guid), "Engulf in Flames accepted zero combo points");
        sendVehicleCast(raid, dragon, 2, 56_091, target);
        assert(raid.runUntil(() => driver.spells.combo.forVehicle(dragon.guid, boss.guid) == 1,
            2.seconds), raid.seen());
        raid.run(1.seconds);
        sendVehicleCast(raid, dragon, 3, 56_091, target);
        assert(raid.runUntil(() => driver.spells.combo.forVehicle(dragon.guid, boss.guid) == 2,
            2.seconds), raid.seen());
        raid.run(1.seconds);
        sendVehicleCast(raid, dragon, 4, 56_092, target);
        assert(raid.runUntil(() => boss.auras.find(56_092, dragon.guid) !is null, 2.seconds), raid.seen());
        assert(boss.auras.find(56_092, dragon.guid).maxDuration == 10_000 && dragon.values.power(3) < 100,
            format!"the two-point finisher lasted %s ms with %s energy left"(
                boss.auras.find(56_092, dragon.guid).maxDuration, dragon.values.power(3)));
        assert(driver.spells.combo.forVehicle(dragon.guid, boss.guid) == 0, "the finisher did not spend the points");
        const remaining = dragon.values.power(3);
        assert(raid.runUntil(() => dragon.values.power(3) > remaining, 2.seconds), "the Skytalon ran out of energy forever");
        raid.run(1.seconds);
        sendVehicleCast(raid, dragon, 5, 56_091, target);
        assert(raid.runUntil(() => driver.spells.combo.forVehicle(dragon.guid, boss.guid) == 1, 2.seconds), raid.seen());
        sendVehicleCast(raid, dragon, 6, 57_108, SpellTargets(mask: TargetFlags.self, unit: dragon.guid));
        assert(raid.runUntil(() => dragon.auras.find(57_108) !is null, 2.seconds), raid.seen());
        assert(dragon.auras.find(57_108).maxDuration == 2_000
            && driver.spells.combo.forVehicle(dragon.guid, boss.guid) == 0, "Flame Shield did not spend its point");
    }

    private void sendVehicleCast(Scene raid, Creature dragon, ubyte castId, uint spell, SpellTargets aim)
    {
        const request = ClientPetCastSpell(dragon.guid, castId, spell, 0, aim).encode();
        raid.heroes[0].write(request.opcode, request.body_);
        raid.listen();
    }

    private void give(Scene raid, uint item)
    {
        import dmangos.world.character.inventory : InventoryResult, ItemPosCount;
        import dmangos.world.core.defines : nullBag, nullSlot;

        auto inventory = raid.heroes[0].session.character.inventory;
        ItemPosCount[] destinations;
        assert(inventory.canStoreNew(nullBag, nullSlot, destinations, item, 1) == InventoryResult.ok);
        assert(inventory.storeNew(destinations, item) !is null);
    }

    private void openChest(Scene raid, Creature dragon, GameObject chest)
    {
        import dmangos.world.vehicles.vehicle : carryPassengers;

        assert(raid.opcodes.get(Opcode.SMSG_LEARNED_SPELL, 0), "the client was not told about vehicle opening");
        dragon.movement.position = gift;
        raid.map.objectRelocated(dragon);
        carryPassengers(dragon);
        const responses = raid.opcodes.get(Opcode.SMSG_LOOT_RESPONSE, 0);
        const targets = SpellTargets(mask: TargetFlags.gameObject, gameObject: chest.guid);
        const request = ClientCastSpell(1, 61_437, 0, targets).encode();
        raid.heroes[0].write(request.opcode, request.body_);
        assert(raid.runUntil(() => chest.loot !is null && raid.opcodes.get(Opcode.SMSG_LOOT_RESPONSE, 0) > responses,
            4.seconds), "Alexstrasza's Gift did not open. " ~ raid.seen());
        assert(chest.loot.items.length, "Alexstrasza's Gift contained no items");
    }
}
