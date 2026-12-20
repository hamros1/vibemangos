/// Razorfang Hatchling’s stock EventAI retreat in the expansion clients.
module dmangos.world.tests.realeventairetreat;

import dmangos.clientversion : byVersion;

static if (byVersion!(0, 1, 1))
unittest
{
    import core.time : msecs, seconds;
    import dmangos.protocol.pet : ReactState;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.realspelltests : classWarriorId, haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, spawnOf;
    import std.format : format;

    if (!haveRealData())
        return;

    enum uint outland = 530, hatchling = 16_932, ravager = 16_933;
    const at = spawnOf(outland, hatchling);
    enum Attempt { noAlly, clear, rooted }
    foreach (attempt; [Attempt.noAlly, Attempt.clear, Attempt.rooted])
    {
        auto visit = new Scene(outland, at, 1, classWarriorId, 70);
        visit.clear(at, 52, []);
        const start = Position(at.x + 2, at.y, at.z);
        auto npc = visit.summon(hatchling, start);
        auto passive = visit.summon(hatchling, Position(at.x + 3, at.y - 7, at.z));
        passive.ai.react = ReactState.passive;
        auto ally = attempt == Attempt.noAlly ? null : visit.summon(ravager, Position(at.x + 20, at.y, at.z));
        auto distant = attempt == Attempt.noAlly ? null : visit.summon(ravager, Position(at.x, at.y + 27, at.z));
        visit.engage(npc);
        if (attempt == Attempt.rooted)
            npc.ai.scriptImmobilized(on: true, combatOnly: true);
        visit.hurtTo(npc, 21);
        visit.run(400.msecs);
        assert(Scene.distance(npc.position, start) < 2);
        visit.hurtTo(npc, 19);
        if (attempt == Attempt.noAlly)
        {
            visit.run(3.seconds);
            assert(Scene.distance(npc.position, start) < 4 && npc.ai.currentVictim == visit.hero().guid);
            continue;
        }
        if (attempt == Attempt.rooted)
        {
            visit.run(2.seconds);
            assert(npc.immobilized && Scene.distance(npc.position, start) < 2 && !ally.ai.inCombat);
            npc.ai.scriptImmobilized(on: false, combatOnly: true);
        }
        assert(visit.runUntil(() => Scene.distance(npc.position, ally.position) < 4, 5.seconds),
            format!"%s: hatchling %s, closest ally %s (in combat %s), hp %s, seen %s"(
                attempt, npc.position, ally.position, ally.ai.inCombat, npc.values.health, visit.seen()));
        assert(!ally.ai.inCombat, "the ally waits at the retreat point");
        assert(visit.runUntil(() => ally.ai.currentVictim == visit.hero().guid, 4.seconds),
            "the retreat brings the ally into the fight");
        assert(npc.ai.currentVictim == visit.hero().guid && !distant.ai.inCombat && !passive.ai.inCombat);
        assert(visit.runUntil(() => Scene.distance(npc.position, visit.hero().position) < 5, 6.seconds),
            "the hatchling returns to the fight");
    }
}
