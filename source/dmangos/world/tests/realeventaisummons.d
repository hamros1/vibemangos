/// The Ethereum weapons summoned by stock EventAI in the expansion worlds.
module dmangos.world.tests.realeventaisummons;

import dmangos.clientversion : byVersion, isWotlk;

static if (byVersion!(0, 1, 1))
unittest
{
    import core.time : seconds;
    import std.algorithm.searching : any, find;
    import std.format : format;
    import dmangos.scripting.api : ActionResult, EntityRef, Location, Reaction;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classWarrior, spawnOf;

    if (!haveRealData())
        return;

    enum uint outland = 530, overlord = 20_459, avenger = 22_821;
    foreach (owner, weapon; [overlord: 21_286u, avenger: 22_824u])
    {
        const at = spawnOf(outland, owner);
        const spell = owner == overlord ? 36_510u : 39_489u;
        auto visit = new Scene(outland, at, 1, classWarrior, 70);
        visit.clear(at, 95, []);
        auto ethereum = visit.summon(owner, Position(at.x + 3, at.y, at.z));
        auto neighbor = visit.summon(owner, Position(at.x + 8, at.y + 8, at.z));
        neighbor.ai.hostReactState(Reaction.passive);
        visit.run(1.seconds);
        visit.engage(ethereum);
        bool hasWeapon(ulong summoner)
        {
            return visit.all(weapon).any!(c => c.summon.summoner == summoner);
        }
        void summonWeapon(Creature by)
        {
            static if (isWotlk)
            {
                // Wrath's Enchanted Weapons currently leaves no weapon. Exercise its stock cleanup row with a summon.
                const p = by.position;
                assert(by.ai.hostSummon(weapon, Location(p.x, p.y, p.z, p.orientation), 30_000, EntityRef.init));
            }
            else
                assert(by.ai.hostCast(spell, EntityRef(by.guid), triggered: true) == ActionResult.ok);
        }
        static if (isWotlk)
            summonWeapon(ethereum);
        else
            assert(visit.runUntil(() => visit.cast_(spell, ethereum.guid) && hasWeapon(ethereum.guid), 24.seconds),
                format!"Ethereum %s summons its native weapon in combat. %s"(owner, visit.seen()));
        const first = visit.all(weapon).find!(c => c.summon.summoner == ethereum.guid)[0].guid;
        summonWeapon(neighbor);
        assert(visit.runUntil(() => hasWeapon(neighbor.guid), 1.seconds));
        const other = visit.all(weapon).find!(c => c.summon.summoner == neighbor.guid)[0].guid;

        ethereum.ai.scriptEvade();
        assert(visit.runUntil(() => visit.map.creatureAt(first) is null, 2.seconds),
            format!"Ethereum %s must despawn its own weapon on evade"(owner));
        assert(visit.map.creatureAt(other) !is null, "evade leaves the other owner's weapon alone");
        assert(visit.runUntil(() => !ethereum.ai.runningHome, 5.seconds));

        summonWeapon(ethereum);
        assert(visit.runUntil(() => hasWeapon(ethereum.guid), 1.seconds));
        const second = visit.all(weapon).find!(c => c.summon.summoner == ethereum.guid)[0].guid;
        visit.kill(ethereum);
        assert(visit.runUntil(() => visit.map.creatureAt(second) is null, 2.seconds),
            format!"Ethereum %s must despawn its own weapon on death"(owner));
        assert(visit.map.creatureAt(other) !is null, "death leaves the other owner's weapon alone");
    }
}
