/// Children's Week's Northrend orphans at their first three places, and Wintergrasp's people: the ranks their deaths
/// bring, the registrars' texts and armor, the engineers' texts and the workshop's arms.
module dmangos.world.tests.wrathchildrenweek;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.scripting : seconds;
    import dmangos.world.character.quests : QuestState;
    import dmangos.world.events.worldpvp : PvpTeam, WorldPvpHost;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classPaladin;
    import std.algorithm.searching : canFind;
    import std.format : format;

    private enum uint wolvar = 33_532, oracle = 33_533, callWolvar = 65_353, callOracle = 65_352;

    private bool heard(Scene scene, uint text)
    {
        const line = scene.w.context.worldData.npcs.broadcastTexts[text].text(female: false);
        return scene.texts.canFind!(t => t.text == line);
    }

    /// `quest` is done at `host` (the event's, so summoned here where it stands: `home`) with `orphan` along and all of
    /// `lines` said, and not before the orphan is called.
    private void visit(uint quest, uint host, Position home, Position place, uint orphan, const(uint)[] lines,
        const(uint)[] spells = null)
    {
        auto trip = new Scene(571, place, [classPaladin], 80, withTerrain: true);
        trip.summon(host, home);
        trip.giveQuest(quest);
        trip.run(4.seconds);
        assert(trip.questState(quest) == QuestState.incomplete && !heard(trip, lines[0]),
            format!"%s went on without the orphan"(quest));
        trip.castTriggered(0, orphan == wolvar ? callWolvar : callOracle, trip.hero.guid);
        assert(trip.runUntil(() => trip.questState(quest) == QuestState.complete, 40.seconds),
            format!"%s not done: %s"(quest, trip.seen()));
        foreach (line; lines)
            assert(heard(trip, line), format!"%s: line %s not said: %s"(quest, line, trip.seen()));
        foreach (spell; spells)
            assert(trip.cast_(spell, trip.the(host).guid) && trip.cast_(spell, trip.the(orphan).guid), trip.seen());

        // Done with: the orphan follows its owner again.
        trip.moveHeroes(Position(place.x + 12, place.y, place.z + 1));
        assert(trip.runUntil(() => Scene.distance(trip.the(orphan).position, trip.hero.position) < 6, 10.seconds),
            format!"%s: the orphan stayed behind"(quest));
        const said = trip.texts.length;
        trip.run(5.seconds);
        assert(trip.texts.length == said, format!"%s began again"(quest));
    }

    unittest
    {
        if (!haveRealData())
            return;
        visit(13_950, 34_489, Position(4382.5, 6066.2, 0.72, 3.57),
            Position(4379, 6064.5, 0.9), oracle, [34_620, 34_617, 34_618, 34_619, 34_615]);
    }

    unittest
    {
        if (!haveRealData())
            return;
        visit(13_951, 34_490, Position(3325.19, 1026.45, 138.17, 2.06),
            Position(3323, 1030, 138.2), wolvar, [34_620, 34_624, 34_621, 34_622, 34_623],
            [21_343]);
    }

    unittest
    {
        if (!haveRealData())
            return;
        visit(13_929, 34_381, Position(4022.67, -3777.68, 115.44, 4.86),
            Position(4023, -3781, 115.5), oracle, [34_576]);
    }

    unittest
    {
        if (!haveRealData())
            return;
        visit(13_930, 36_209, Position(4068.82, -3811, 223.4, 0),
            Position(4068.8, -3811, 223.5), wolvar, [34_603]);
    }

    unittest
    {
        if (!haveRealData())
            return;
        visit(13_933, 34_386, Position(4121, -329.49, 121.44, 0.3),
            Position(4125, -328, 121.5), oracle, [34_606, 35_492, 34_607]);
    }

    unittest
    {
        if (!haveRealData())
            return;
        visit(13_934, 34_387, Position(4181.48, -461.45, 120.73, 1.4),
            Position(4182, -457.5, 120.8), wolvar, [34_610, 35_493, 34_636]);
    }

    /// Two Recruits of the Alliance in a battle for its keep, at `place`.
    private Scene battle(Position place)
    {
        auto crew = new Scene(571, place, [classPaladin, classPaladin], 80, withTerrain: true);
        auto host = crew.w.context.services.local!WorldPvpHost();
        host.state.wintergrasp.battling = true;
        host.state.wintergrasp.queueing = true;
        host.state.wintergrasp.until = crew.w.context.unixTime + 1200;
        host.state.wintergrasp.defender = PvpTeam.alliance;
        foreach (k; 0 .. 2)
            host.state.wintergrasp.join(crew.hero(k).guid, PvpTeam.alliance);
        host.start();
        crew.run(3.seconds);
        foreach (k; 0 .. 2)
            crew.castTriggered(k, recruit, crew.hero(k).guid);
        return crew;
    }

    private enum uint recruit = 37_795, corporal = 33_280;

    unittest
    {
        if (!haveRealData())
            return;
        enum uint champion = 30_739;
        const place = Position(5160, 2841, 409.3);
        auto crew = battle(place);
        uint kills(size_t k) { return crew.hero(k).auras.find(recruit).stacks; }
        assert(crew.hero(0).auras.find(recruit) && crew.hero(1).auras.find(recruit), "no Recruits in the battle");
        const before = kills(0), others = kills(1);
        crew.kill(crew.summon(champion, Position(place.x + 5, place.y, place.z)));
        crew.run(1.seconds);
        assert(kills(0) == before + 1 && kills(1) == others + 1, "a soldier's death did not count for both");
        foreach (_; 0 .. 5)
        {
            crew.kill(crew.summon(champion, Position(place.x + 5, place.y, place.z)), 1);
            crew.run(1.seconds);
        }
        assert(crew.hero(0).auras.find(corporal) && crew.hero(1).auras.find(corporal), "nobody was promoted");
        assert(heard(crew, 30_650), crew.seen());
    }

    unittest
    {
        if (!haveRealData())
            return;
        enum uint engineer = 30_499, activateArms = 49_899, armsAtWork = 406;
        enum uint greeting = 13_798, officersOnly = 14_172, noParts = 13_786;
        auto crew = battle(Position(5391, 2971, 415.5));
        auto host = crew.w.context.services.local!WorldPvpHost();
        auto mechanic = crew.the(engineer);
        auto npcs = crew.heroes[0].session.character.npcs;
        uint text() { return npcs.gossipTextId(mechanic.template_.gossipMenuId, mechanic); }
        assert(text() == officersOnly, format!"a Recruit was shown %s"(text()));
        crew.castTriggered(0, corporal, crew.hero.guid);
        assert(text() == greeting, format!"a Corporal was shown %s"(text()));
        crew.gossip(mechanic, []);
        assert(npcs.gossipItems.length == 1, "a Corporal may order a catapult, and no more");
        crew.gossip(mechanic, [0]);
        assert(crew.runUntil(() => crew.cast_(activateArms, mechanic.guid), 3.seconds), crew.seen());
        assert(crew.runUntil(() => crew.emotes.canFind(armsAtWork), 3.seconds), "the arms did not move");
        host.state.wintergrasp.vehicles[PvpTeam.alliance] = host.state.wintergrasp.vehicleCap(PvpTeam.alliance);
        host.start();
        assert(text() == noParts, format!"at the side's cap a Corporal was shown %s"(text()));
    }

    unittest
    {
        if (!haveRealData())
            return;
        enum uint frostArmor = 12_544, nextBattle = 4354;
        auto visitor = new Scene(571, Position(5688.5, 776.9, 647.84), [classPaladin], 80, withTerrain: true);
        auto registrar = visitor.the(32_169);
        assert(visitor.runUntil(() => registrar.auras.find(frostArmor) !is null, 5.seconds), "no Frost Armor");
        auto host = visitor.w.context.services.local!WorldPvpHost();
        auto me = visitor.heroes[0].session.character;
        host.state.wintergrasp.until = visitor.w.context.unixTime + 600;
        void check(PvpTeam keeper, bool queueing, bool battling, uint expected)
        {
            host.state.wintergrasp.defender = keeper;
            host.state.wintergrasp.queueing = queueing;
            host.state.wintergrasp.battling = battling;
            host.start();
            const shown = me.npcs.gossipTextId(registrar.template_.gossipMenuId, registrar);
            assert(shown == expected, format!"text %s for %s"(shown, expected));
        }
        check(PvpTeam.alliance, queueing: false, battling: false, 14_782);
        check(PvpTeam.horde, queueing: false, battling: false, 14_775);
        check(PvpTeam.alliance, queueing: true, battling: false, 14_791);
        check(PvpTeam.horde, queueing: true, battling: false, 14_790);
        const until = cast(uint) host.state.wintergrasp.until;
        assert(me.zonePvp.states(4395).canFind([nextBattle, until]), "Dalaran does not know when the battle begins");
        check(PvpTeam.alliance, queueing: true, battling: true, 14_781);
        check(PvpTeam.horde, queueing: true, battling: true, 14_777);
    }
}
