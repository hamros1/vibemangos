/// The Death Knight's prison duel and the Chapter II prisoner scene on their native map.
module dmangos.world.tests.wrathacherus;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.scripting : seconds;
    import dmangos.protocol.movement : ClientMove;
    import dmangos.protocol.pet : ClientPetCastSpell;
    import dmangos.protocol.spell : ClientCastSpell;
    import dmangos.world.character.quests : QuestState;
    import dmangos.world.core.defines : UnitFlags;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene;
    import std.algorithm.searching : find;
    import std.algorithm.iteration : filter;
    import std.array : array;

    enum ubyte deathKnight = 6;
    enum uint ebonHold = 609;

    unittest
    {
        if (!haveRealData())
            return;
        enum uint quest = 12_848, door = 191_586, initiate = 29_519, icyTouch = 52_372;
        auto pupil = new Scene(ebonHold, Position(2450.92, -5615.87, 417.27), [deathKnight], 55, withTerrain: true);
        auto cell = pupil.objects(door);
        assert(cell.length == 1);
        pupil.use(cell[0]);
        assert(!pupil.doorOpen(door), "the Soul Prison opened without its quest");
        pupil.giveQuest(quest);
        pupil.use(cell[0]);
        assert(pupil.doorOpen(door), "the Soul Prison stayed closed");
        const cellExit = Position(2453.18, -5611.39, 415.21);
        auto inmates = pupil.all(initiate).find!(c => Scene.distance(c.position, cellExit) < 1);
        assert(inmates.length);
        auto captive = inmates[0];
        pupil.moveHero(0, captive.position);
        assert(pupil.runUntil(() => captive.ai.inCombat && pupil.cast_(icyTouch, captive.guid), 18.seconds),
            pupil.seen());
        pupil.kill(captive);
        assert(pupil.runUntil(() => pupil.questState(quest) == QuestState.complete, 2.seconds), pupil.seen());
        assert(pupil.runUntil(() => !pupil.doorOpen(door), 20.seconds), "the cell did not close again");
    }

    unittest
    {
        if (!haveRealData())
            return;
        enum uint quest = 12_742, ellen = 29_061, chapterTwo = 52_597;
        auto pupil = new Scene(ebonHold, Position(1324.04, -5740.96, 137.55), [deathKnight], 55, withTerrain: true);
        pupil.castTriggered(0, chapterTwo, pupil.hero.guid);
        assert(pupil.hero.phaseMask & 4);
        pupil.run(2.seconds);
        auto prisoner = pupil.the(ellen);
        assert(prisoner.values.unitFlags & UnitFlags.immuneToPlayer, "the prisoner is attackable before the scene");
        pupil.giveQuest(quest);
        pupil.moveHero(0, prisoner.position);
        assert(pupil.runUntil(() => !(prisoner.values.unitFlags & UnitFlags.immuneToPlayer), 27.seconds), pupil.seen());
        pupil.kill(prisoner);
        assert(pupil.runUntil(() => pupil.questState(quest) == QuestState.complete, 2.seconds), pupil.seen());
    }

    unittest
    {
        if (!haveRealData())
            return;
        enum uint quest = 12_733, initiate = 28_406, victory = 52_994;
        auto pupil = new Scene(ebonHold, Position(2435.57, -5752.25, 153.68), [deathKnight], 55, withTerrain: true);
        auto duelist = pupil.the(initiate);
        pupil.moveHero(0, duelist.position);
        pupil.gossip(duelist, [0]);
        pupil.run(6.seconds);
        assert(!duelist.ai.inCombat, "the initiate accepted a duel before its quest");
        pupil.giveQuest(quest);
        foreach (wins; 1 .. 6)
        {
            pupil.gossip(duelist, [0]);
            assert(pupil.runUntil(() => duelist.ai.inCombat, 7.seconds), pupil.seen());
            pupil.kill(duelist);
            assert(duelist.alive && pupil.runUntil(() => pupil.hero.questStatus[quest].mobCount[0] == wins, 2.seconds),
                pupil.seen());
            assert(pupil.runUntil(() => !duelist.ai.inCombat, 8.seconds),
                "the initiate remained in combat after yielding");
            pupil.run(2.seconds);
        }
        assert(pupil.cast_(victory, pupil.hero.guid) && pupil.questState(quest) == QuestState.complete, pupil.seen());
    }

    unittest
    {
        if (!haveRealData())
            return;
        enum uint quest = 12_641, control = 191_609, eyeEntry = 28_511;
        enum uint flight = 51_890, siphon = 51_859, recall = 52_694;
        auto pupil = new Scene(ebonHold, Position(2344.52, -5698.26, 426.03), [deathKnight], 55, withTerrain: true);
        auto pedestal = pupil.objects(control).find!(go => Scene.distance(go.position, pupil.hero.position) < 3);
        assert(pedestal.length);
        pupil.giveQuest(quest);
        pupil.use(pedestal[0]);
        auto me = pupil.heroes[0].session.character;
        assert(pupil.runUntil(() => me.pets.charmed !is null && me.pets.charmed.spawn.entry == eyeEntry, 5.seconds),
            pupil.seen());
        auto eye = me.pets.charmed;
        assert(eye.petData.knows(siphon) && eye.petData.knows(recall));
        assert(pupil.runUntil(() => eye.auras.find(flight) !is null, 170.seconds), "the Eye never reached New Avalon");

        const surveyPoints = [Position(1814.59, -5988.65, 125.50), Position(1590.81, -5731.66, 143.87),
            Position(1651.21, -5994.67, 133.58), Position(1385.93, -5702.06, 146.30)];
        enum uint[4] markers = [28_525, 28_543, 28_542, 28_544];
        foreach (step, point; surveyPoints)
        {
            auto movement = eye.movement;
            movement.position = Position(point.x - 3, point.y, point.z + 4, 0);
            pupil.heroes[0].write(Opcode.MSG_MOVE_HEARTBEAT, ClientMove(eye.guid, movement));
            pupil.run(1.seconds);
            const request = ClientPetCastSpell(eye.guid, cast(ubyte)(step + 1), siphon, 0,
                SpellTargets(mask: TargetFlags.unit, unit: pupil.the(markers[step]).guid)).encode();
            pupil.heroes[0].write(request.opcode, request.body_);
            assert(pupil.runUntil(() => pupil.hero.questStatus[quest].mobCount[step] == 1, 12.seconds), pupil.seen());
        }
        assert(pupil.questState(quest) == QuestState.complete);
        const returning = ClientPetCastSpell(eye.guid, 5, recall, 0, SpellTargets.init).encode();
        pupil.heroes[0].write(returning.opcode, returning.body_);
        assert(pupil.runUntil(() => me.pets.charmed is null && pupil.map.creatureAt(eye.guid) is null, 4.seconds),
            "Recall did not restore the player or remove the Eye");
    }

    unittest
    {
        if (!haveRealData())
            return;
        enum uint quest = 12_727, koltira = 28_912, guard = 29_007, valroth = 29_001, remains = 191_092;
        auto pupil = new Scene(ebonHold, Position(1655.97, -6038.76, 128.758), [deathKnight], 55, withTerrain: true);
        pupil.castTriggered(0, 52_597, pupil.hero.guid);
        pupil.run(2.seconds);
        auto prisoner = pupil.the(koltira);
        assert(pupil.takeQuest(prisoner, quest, seedQuestItems: false), "Koltira did not offer Bloody Breakout");
        assert(pupil.runUntil(() => pupil.cast_(52_894, prisoner.guid), 15.seconds), pupil.seen());

        auto wave() { return pupil.all(guard).filter!(mob => mob.summon.summoner == prisoner.guid).array; }
        foreach (count; [3, 3, 4])
        {
            assert(pupil.runUntil(() => wave().length == count, 16.seconds), pupil.seen());
            foreach (foe; wave())
            {
                assert(!(foe.values.unitFlags & UnitFlags.immuneToPlayer));
                pupil.kill(foe);
            }
        }
        assert(pupil.runUntil(() => pupil.find(valroth) !is null, 12.seconds), pupil.seen());
        pupil.kill(pupil.the(valroth));
        assert(pupil.runUntil(() => pupil.objects(remains).length == 1, 5.seconds), pupil.seen());
        auto corpse = pupil.objects(remains)[0];
        pupil.placeHero(0, corpse.position);
        assert(pupil.hero.knowsSpell(6247), "Death Knights did not learn the generic Opening action at login");
        const opening = ClientCastSpell(1, 6247, 0,
            SpellTargets(mask: TargetFlags.gameObject, gameObject: corpse.guid)).encode();
        pupil.heroes[0].write(opening.opcode, opening.body_);
        foreach (p; pupil.heroes[0].read())
            if (p.opcode == Opcode.SMSG_CAST_RESULT)
            {
                import dmangos.bytes : ByteReader;
                import dmangos.world.spells.casting : SpellCastResult;
                import std.format : format;

                auto result = ByteReader(p.body_);
                result.read!ubyte();
                const id = result.read!uint();
                const code = cast(SpellCastResult) result.read!ubyte();
                assert(code == SpellCastResult.ok, format!"opening Valroth's remains cast %s: %s"(id, code));
            }
        assert(pupil.runUntil(() => corpse.loot !is null && corpse.loot.items.length, 7.seconds), pupil.seen());
        pupil.heroes[0].write(Opcode.CMSG_AUTOSTORE_LOOT_ITEM, [cast(ubyte) 0]);
        assert(pupil.runUntil(() => pupil.questState(quest) == QuestState.complete, 4.seconds), pupil.seen());
    }
}
