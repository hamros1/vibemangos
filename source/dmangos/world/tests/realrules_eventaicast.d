/// EventAI cast actions with the served creature and spell data.
module dmangos.world.tests.realrules_eventaicast;

version (unittest):
version (ClientTbc):

unittest
{
    import core.time : seconds;
    import std.math : isClose;
    import std.typecons : Yes;
    import dmangos.scripting.api : ActionResult;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classWarrior, spawnOf;

    if (!haveRealData())
        return;

    enum uint ramparts = 543, ravener = 17_264, kidneyShot = 30_621;
    const at = spawnOf(ramparts, ravener);
    auto patrol = new Scene(ramparts, at, [classWarrior, classWarrior], 70);
    patrol.clear(at, 55, []);
    auto npc = patrol.summon(ravener, Position(at.x + 3, at.y, at.z));
    patrol.engage(npc);
    auto tank = patrol.heroUnit(0), offTank = patrol.heroUnit(1);
    npc.ai.addThreat(tank, 1_000);
    npc.ai.addThreat(offTank, 700);
    const first = npc.ai.threatOf(tank.combatGuid), second = npc.ai.threatOf(offTank.combatGuid);

    assert(npc.ai.castFor(kidneyShot, tank.combatGuid, Yes.triggered) == ActionResult.ok);
    assert(npc.ai.threatOf(tank.combatGuid) == first && npc.ai.threatOf(offTank.combatGuid) == second,
        "a triggered cast outside the AI spell list does not fire the event");
    patrol.listen();
    const castCount = patrol.castCount(kidneyShot, npc.guid);
    assert(patrol.runUntil(() => patrol.castCount(kidneyShot, npc.guid) > castCount, 22.seconds), patrol.seen());
    assert(isClose(npc.ai.threatOf(tank.combatGuid), first * 0.6f) && npc.ai.threatOf(offTank.combatGuid) == second,
        "the first listed Kidney Shot removes 40 percent of the victim's threat");
    assert(patrol.runUntil(() => npc.ai.currentVictim == offTank.combatGuid, 3.seconds));
    assert(patrol.runUntil(() => patrol.castCount(kidneyShot, npc.guid) > castCount + 1, 33.seconds), patrol.seen());
    assert(isClose(npc.ai.threatOf(offTank.combatGuid), second * 0.6f), "the event repeats on the next victim");
}

unittest
{
    import core.time : seconds;
    import std.algorithm.searching : any;
    import dmangos.protocol.spell : SpellCastResult;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classMage, spawnOf;

    if (!haveRealData())
        return;

    enum uint sapper = 1222, explode = 3204, suicide = 8329, counterspell = 2139;
    const at = spawnOf(0, sapper);
    auto visit = new Scene(0, at, [classMage], 18);
    visit.clear(at, 55, []);
    auto hero = visit.heroes[0].session.character;
    hero.spellbook.learnInWorld(counterspell);
    const near = Position(at.x + 2, at.y, at.z);

    foreach (interrupted; [true, false])
    {
        auto npc = visit.summon(sapper, near);
        visit.engage(npc);
        visit.hurtTo(npc, 10);
        assert(visit.runUntil(() => visit.casts.any!(cast_ =>
            cast_.started && cast_.caster == npc.guid && cast_.spell == explode), 2.seconds), visit.seen());
        assert(npc.alive && visit.castCount(explode, npc.guid) == 0, "the windup leaves the sapper alive");
        if (interrupted)
        {
            assert(visit.w.castAt(visit.heroes[0], counterspell, npc.guid) == SpellCastResult.ok);
            visit.run(4.seconds);
            assert(npc.alive && visit.castCount(explode, npc.guid) == 0 && visit.castCount(suicide, npc.guid) == 0,
                "Counterspell stops the explosion and leaves the sapper alive");
            visit.kill(npc);
            continue;
        }
        assert(visit.runUntil(() => !npc.alive, 4.seconds), visit.seen());
        assert(visit.castCount(explode, npc.guid) == 1 && visit.castCount(suicide, npc.guid) == 1,
            "a completed explosion kills the sapper once");
        assert(visit.spellHits.any!(hit => hit.spell == explode && hit.victim == hero.state.guid),
            "the explosion damages a nearby player before the sapper dies");
    }
}
