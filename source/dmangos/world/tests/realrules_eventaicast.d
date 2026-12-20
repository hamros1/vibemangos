/// The Bonechewer Ravener's real spell list and the EventAI action it drives.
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
