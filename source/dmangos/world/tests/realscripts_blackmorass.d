/// The 2.4.3 Chrono-beacon and boss reactions on the imported Black Morass world.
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
