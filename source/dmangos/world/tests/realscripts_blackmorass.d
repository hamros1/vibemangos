/// The 2.4.3 Black Morass on its imported world and native client spells.
module dmangos.world.tests.realscripts_blackmorass;

version (unittest):
version (ClientTbc):

unittest
{
    import core.time : seconds;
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
        const keeper = s.the(timeKeeper).guid;
        assert(!player.state.inventory.count(beacon), "the single use consumes the beacon");

        auto boss = s.summon(bossEntry, Position(at.x + 33, at.y, at.z));
        boss.ai.hostReactState(Reaction.passive);
        const bossGuid = boss.guid;
        s.run(2.seconds);
        assert(s.map.creatureAt(keeper) !is null && !s.cast_(banish, bossGuid), "outside the 20-yard banish range");
        s.map.removeObject(bossGuid);

        auto nearby = s.summon(bossEntry, Position(at.x + 9, at.y, at.z));
        assert(s.runUntil(() => s.cast_(banish, nearby.guid) && s.said(cast(int) line), 4.seconds), s.seen());
        assert(s.runUntil(() => s.map.creatureAt(keeper) is null, 4.seconds), "Banish Helper takes away the Time Keeper");
        assert(nearby.alive && player.state.alive, "the spell leaves boss and player in the fight");
    }
}

unittest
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
