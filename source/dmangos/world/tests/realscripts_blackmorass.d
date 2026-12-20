/// Black Morass on the expansions' imported worlds and native client spells.
module dmangos.world.tests.realscripts_blackmorass;

import dmangos.clientversion : byVersion;

version (unittest):

version (ClientWotlk)
{
    import core.time : msecs, seconds;
    import std.math : sqrt;
    import dmangos.protocol.opcodes : Opcode;
    import dmangos.world.character.quests : QuestState;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classWarrior, spawnOf;

    private enum uint morass = 269, medivh = 15_608, enforcer = 17_023, aeonus = 17_881, timeRift = 17_838,
        portalCrystal = 18_553, portalDummy = 18_625, portalGate = 185_103, eventShown = 2541, shieldState = 2540, riftState = 2784,
        opening = 10_297, mastersTouch = 9836, trigger = 4288;

    private uint worldState(Scene raid, uint id)
    {
        foreach (state; raid.w.context.dungeons.worldStatesOfCopy(raid.instance))
            if (state[0] == id)
                return state[1];
        return 0;
    }

    private void startWrathRifts(Scene raid, Position at)
    {
        raid.clear(at, 95, [medivh, portalDummy]);
        const updates = raid.opcodes.get(Opcode.SMSG_UPDATE_WORLD_STATE, 0);
        raid.enterTrigger(trigger);
        assert(worldState(raid, eventShown) == 1 && worldState(raid, shieldState) == 100);
        assert(raid.opcodes.get(Opcode.SMSG_UPDATE_WORLD_STATE, 0) > updates);
    }

    private Creature currentKeeper(Scene raid)
    {
        foreach (entry; [17_839, 21_140, 21_104, 21_148, 17_879, 17_880, aeonus, 21_697, 21_698])
            if (auto keeper = raid.find(entry))
                return keeper;
        return null;
    }

    private Creature openWrathRift(Scene raid, uint wave, uint entry = 0)
    {
        assert(raid.runUntil(() => currentKeeper(raid) !is null, 130.seconds, 500.msecs), raid.seen());
        assert(worldState(raid, riftState) == wave, "the client must see each of the eighteen rifts");
        auto keeper = currentKeeper(raid);
        assert(entry == 0 || keeper.spawn.entry == entry, raid.seen());
        return keeper;
    }

    /// Keep the group in sight without standing between the corrupting creatures and Medivh.
    private void watchFromBehindMedivh(Scene raid, Position at, Position from)
    {
        const dx = at.x - from.x, dy = at.y - from.y;
        const away = 45 / sqrt(dx * dx + dy * dy);
        foreach (i; 0 .. raid.heroes.length)
            raid.placeHero(i, Position(at.x + dx * away, at.y + dy * away + i, at.z));
    }

    private void checkWrathMorass(bool heroic)
    {
        const at = spawnOf(morass, medivh);
        auto raid = new Scene(morass, at, [classWarrior, classWarrior], 70, seed: 1, withTerrain: true,
            cluster: true, dungeonDifficulty: cast(ubyte) heroic);
        assert(raid.map.heroic == heroic);
        startWrathRifts(raid, at);
        if (heroic)
        {
            foreach (wave; 1u .. 13)
                raid.kill(openWrathRift(raid, wave, wave == 6 ? 17_879 : wave == 12 ? 17_880 : 0));
            raid.run(200.msecs);
            assert(raid.completedEncounters == 3);
        }
        else
        {
            auto first = openWrathRift(raid, 1);
            watchFromBehindMedivh(raid, at, first.position);
            assert(raid.runUntil(() => worldState(raid, shieldState) < 100, 80.seconds), "a rift's adds drain the shield");
            assert(raid.runUntil(() => !worldState(raid, eventShown), 380.seconds, 500.msecs), "the depleted shield ends the attempt");
            assert(worldState(raid, shieldState) == 0 && !raid.find(medivh));
            assert(raid.runUntil(() => raid.find(medivh) !is null && !raid.find(timeRift), 35.seconds), "Medivh returns after the loss");
        }
        raid.restartAfterCrash();
        assert(!worldState(raid, eventShown) && !raid.find(timeRift) && !currentKeeper(raid));
        assert(raid.completedEncounters == (heroic ? 3 : 0));
        startWrathRifts(raid, at);

        auto group = raid.w.context.groups.newGroup();
        group.addLeaderInvite(raid.hero().guid, raid.hero().data.name);
        group.create();
        group.addMember(raid.hero(1).guid, raid.hero(1).data.name);
        const dungeon = heroic ? 182 : 171;
        group.formedForDungeon(raid.w.context.clientData.lfgDungeons.lookup(dungeon).slot, null, null);
        raid.giveQuest(opening);
        raid.giveQuest(mastersTouch);
        foreach (wave; 1u .. 18)
        {
            const entry = wave == 6 ? (heroic ? 21_697 : 17_879) : wave == 12 ? (heroic ? 21_698 : 17_880) : 0;
            raid.kill(openWrathRift(raid, wave, entry));
        }
        auto last = openWrathRift(raid, 18, aeonus);
        assert(raid.completedEncounters == 3 && !(group.dungeonFlags & 2));
        if (!heroic)
        {
            assert(raid.all(portalCrystal).length == 3, raid.seen());
            watchFromBehindMedivh(raid, at, last.position);
            assert(raid.runUntil(() => raid.cast_(37_853) && raid.cast_(32_589), 65.seconds), raid.seen());
        }
        raid.kill(last);
        assert(raid.runUntil(() => raid.questState(opening) == QuestState.complete && (group.dungeonFlags & 2), 3.seconds));
        assert(raid.questState(mastersTouch) == QuestState.complete && raid.completedEncounters == 7);
        assert(raid.runUntil(() => !worldState(raid, eventShown) && !raid.find(timeRift), 3.seconds), "the event ends and closes its rifts");

        if (!heroic)
        {
            assert(raid.runUntil(() => raid.objects(portalGate).length != 0, 12.seconds));
            assert(raid.runUntil(() => raid.all(enforcer).length == 24, 28.seconds));
        }
        raid.restartAfterCrash();
        assert(raid.completedEncounters == 7 && raid.objects(portalGate).length == 1);
        assert(raid.the(medivh).values.npcFlags & 2);
        // Scene creates fresh characters when reconnecting. Check the rows used by a real login.
        const saved = raid.hero().lowGuid in raid.w.db.questRows;
        assert(saved !is null && opening in *saved && mastersTouch in *saved
            && (*saved)[opening].status == QuestState.complete && (*saved)[mastersTouch].status == QuestState.complete,
            "both quests save their credit at the encounter checkpoint");
        raid.enterTrigger(trigger);
        raid.run(30.seconds, 500.msecs);
        assert(!worldState(raid, eventShown) && !raid.find(timeRift) && !raid.find(enforcer));
    }

    unittest
    {
        if (haveRealData())
            foreach (heroic; [false, true])
                checkWrathMorass(heroic);
    }
}

static if (byVersion!(0, 1, 1)) unittest
{
    import core.time : seconds;
    import std.format : format;
    import std.typecons : No;
    import dmangos.protocol.spell : SpellTargets, TargetFlags;
    import dmangos.scripting.api : Reaction;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classWarrior;

    if (!haveRealData())
        return;

    enum uint beacon = 24_289, timeKeeper = 17_918, banish = 31_550;
    const at = Position(-1961.734f, 7029.528f, 21.8114f);
    foreach (bossEntry, line; [17_879u: 16_817u, 17_880u: 16_824u, 17_881u: 16_829u])
    {
        auto s = new Scene(269, at, [classWarrior], 70, withTerrain: true);
        s.clear(at, 60, []);
        auto player = s.heroes[0].session.character;
        player.storeLoot(beacon, 1, 0, No.sendError);
        auto targets = SpellTargets(TargetFlags.destLocation);
        targets.dest = [at.x + 3, at.y, at.z];
        assert(s.useCarriedItem(beacon, targets) == 0, "the Chrono-beacon is usable in the Black Morass");
        assert(s.runUntil(() => s.find(timeKeeper) !is null, 3.seconds), s.seen());
        auto helper = s.the(timeKeeper);
        const keeper = helper.guid;
        assert(!player.state.inventory.count(beacon), "the single use consumes the beacon");

        helper.ai.hostReactState(Reaction.passive);
        const far = helper.position;
        auto boss = s.summon(bossEntry, Position(far.x + 30, far.y, far.z));
        boss.ai.hostReactState(Reaction.passive);
        const bossGuid = boss.guid;
        s.run(2.seconds);
        assert(s.map.creatureAt(keeper) !is null && !s.cast_(banish, bossGuid), "outside the 20-yard banish range");
        s.map.removeObject(bossGuid);

        const near = helper.position;
        s.placeHero(0, near);
        auto nearby = s.summon(bossEntry, Position(near.x + 6, near.y, near.z));
        assert(nearby.ai.scripted, format!"boss %s must have its Black Morass script"(bossEntry));
        assert(nearby.ai.hostCreatureNearby(timeKeeper, 20), "the keeper is within the boss's banish range");
        assert(s.runUntil(() => s.cast_(banish, nearby.guid) && s.said(cast(int) line), 4.seconds),
            format!"boss %s (%s), keeper alive %s, distance squared %s: %s"(bossEntry, nearby.ai.inspectScript(), helper.alive,
                nearby.position.distanceSq(helper.position), s.seen()));
        assert(s.runUntil(() => s.map.creatureAt(keeper) is null, 4.seconds), "Banish Helper takes away the Time Keeper");
        assert(nearby.alive && player.state.alive, "the spell leaves boss and player in the fight");
    }
}

version (ClientTbc) unittest
{
    import core.time : msecs, seconds;
    import std.format : format;
    import std.math : sqrt;
    import dmangos.world.character.quests : QuestState;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classWarrior, spawnOf;

    if (!haveRealData())
        return;

    enum uint mapId = 269, medivh = 15_608, enforcer = 17_023, gate = 185_103, opening = 10_297, mastersTouch = 9836,
        portalCrystal = 18_553, crystalShatter = 32_589;
    const at = spawnOf(mapId, medivh);
    auto raid = new Scene(mapId, at, [classWarrior], 70, seed: 1, withTerrain: true);
    raid.clear(at, 95, [medivh]);
    raid.giveQuest(opening);
    raid.giveQuest(mastersTouch);
    raid.enterTrigger(4288);
    auto guardian = raid.the(medivh);
    assert(raid.runUntil(() => raid.all(portalCrystal).length == 3, 15.seconds), "the three portal crystals did not appear");

    Creature keeper()
    {
        foreach (entry; [17_839, 21_140, 21_104, 21_148, 17_879, 17_880, 17_881])
            foreach (actor; raid.all(entry))
                if (actor.alive)
                    return actor;
        return null;
    }
    foreach (wave; 1 .. 19)
    {
        assert(raid.runUntil(() => keeper() !is null, 130.seconds, 500.msecs), "the next rift failed to open");
        assert(guardian.alive && !raid.find(enforcer));
        auto current = keeper();
        if (wave == 18)
        {
            assert(current.template_.entry == 17_881,
                format!"rift eighteen had %s instead of Aeonus"(current.template_.entry));
            // Watch from Medivh's far side so the raider does not pull Aeonus away from the shield.
            const dx = at.x - current.position.x, dy = at.y - current.position.y;
            const away = 40 / sqrt(dx * dx + dy * dy);
            raid.placeHero(0, Position(at.x + dx * away, at.y + dy * away, at.z));
            if (!raid.runUntil(() => raid.cast_(crystalShatter) && raid.all(portalCrystal).length < 3, 65.seconds))
                assert(false, format!("no crystal shatter: Aeonus at %s, Medivh at %s, victim %x, moving %s, "
                    ~ "Corrupt Medivh cast %s, first warning %s, shatter cast %s, crystals left %s")(
                    current.position, guardian.position, current.ai.currentVictim, current.ai.hostMoving,
                    raid.cast_(37_853, current.guid), raid.said(-1_269_022), raid.cast_(crystalShatter),
                    raid.all(portalCrystal).length));
        }
        raid.kill(current);
        assert(!current.alive, format!"rift %s keeper %s survived the test's killing blow"(wave, current.template_.entry));
    }
    assert(raid.runUntil(() => raid.questState(opening) == QuestState.complete, 500.msecs),
        format!"Aeonus's death should give quest credit before the portal scene. %s %s"(
            raid.heroes[0].session.character.state.questStatus[opening], raid.savedData()));
    assert(raid.questState(mastersTouch) == QuestState.complete, "The Master's Touch should also be complete");
    assert(!(guardian.values.npcFlags & 2) && !raid.objects(gate).length);
    assert(raid.runUntil(() => raid.objects(gate).length != 0, 12.seconds), "the portal remained closed");
    assert(!raid.find(portalCrystal));
    assert(raid.runUntil(() => (guardian.values.npcFlags & 2) && raid.all(enforcer).length == 24, 28.seconds),
        "some of the procession did not emerge from the portal");
    assert(raid.runUntil(() => raid.all(enforcer).length == 0, 45.seconds), "the procession did not retreat");
    raid.reload();
    assert(raid.objects(gate).length, "the restored instance should still have its completed portal");
    assert(raid.the(medivh).values.npcFlags & 2, "Medivh should still accept quest turn-ins");
    raid.run(30.seconds, 500.msecs);
    assert(!raid.find(enforcer), "the completed instance replayed its procession on re-entry");
}
