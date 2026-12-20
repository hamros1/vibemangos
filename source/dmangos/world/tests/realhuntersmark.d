/// Classic Hunter's Mark across caster handoff, death, and victim recovery.
module dmangos.world.tests.realhuntersmark;

import dmangos.clientversion : byVersion;

static if (byVersion!(1, 0, 0))
unittest
{
    import core.time : msecs, seconds;
    import std.typecons : No;
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.bytes : ByteReader, ByteWriter;
    import dmangos.world.core.context : WorldContext;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.realspelltests : RealWorld, haveRealData;
    import dmangos.world.tests.testclient : loggedIn, TestPlayerRelay;
    import dmangos.world.tests.testdata : raceHuman, raceOrc;
    import dmangos.world.character.playercreate : NewSpell;
    import dmangos.world.creatures.creature : TempSpawnType;
    import dmangos.world.creatures.pethandlers : classHunter;
    import dmangos.world.spells.auras : Aura;

    if (!haveRealData())
        return;

    enum uint mark = 1130, hunterId = 211, victimId = 212, otherId = 213;
    auto source = RealWorld.make(), successor = RealWorld.make();
    successor.context.database = source.db;
    successor.context.accounts = source.context.accounts;
    successor.context.clock = source.context.clock = () => source.now;
    auto handoff = new TestPlayerRelay(source.context, successor.context);
    const origin = Position(130, 100, 40), at = Position(134, 100, 40);
    auto hunter = loggedIn(source.context, source.db, hunterId, "Markhunter", origin, AccountLevel.player, raceOrc, 0, 60);
    auto other = loggedIn(source.context, source.db, otherId, "Otherhunter", origin, AccountLevel.player, raceOrc, 0, 60);
    auto victim = loggedIn(source.context, source.db, victimId, "Markedone", at, AccountLevel.player, raceHuman, 0, 60);
    foreach (h; [hunter.session.character.state, other.session.character.state])
    {
        h.spells ~= mark;
        h.values.setMana(h.values.maxMana);
    }
    source.db.loadable[hunterId].spells ~= NewSpell(mark, true, false);
    hunter.session.character.pvp.setPvP(true);
    victim.session.character.pvp.setPvP(true);

    auto from = source.context.map(0);
    auto beast = source.context.summonCreature(from, 6, Position(origin.x + 2, origin.y - 3, origin.z),
        TempSpawnType.manual, 0, 0);
    auto bystander = source.context.summonCreature(from, 6, Position(origin.x + 2, origin.y + 3, origin.z),
        TempSpawnType.manual, 0, 0);
    hunter.castSpell(1, mark, beast.guid);
    other.castSpell(1, mark, bystander.guid);
    assert(beast.auras.find(mark, hunterId) !is null && bystander.auras.find(mark, otherId) !is null);
    source.now += 2.seconds;
    hunter.session.update(2.seconds);
    hunter.castSpell(2, mark, victimId);
    auto marked = victim.session.character;
    assert(marked.state.auras.find(mark, hunterId) !is null);
    marked.auras.saveAuras();

    assert(hunter.session.character.migrateTo(successor.context.nodeId));
    auto arrived = handoff.remote.character;
    assert(arrived.state.alive && arrived.state.classId == classHunter && arrived.state.knowsSpell(mark));
    marked.auras.update(100.msecs);
    assert(marked.state.auras.find(mark, hunterId) !is null, "moving the hunter preserves the mark");
    arrived.death.playerDied(No.byCreature);
    assert(!arrived.state.alive && source.db.loadHunterMarkLife(hunterId) == 1);
    source.now += 2.seconds;
    marked.auras.update(2.seconds);
    beast.updateAuras(2_000);
    bystander.updateAuras(2_000);
    assert(marked.state.auras.find(mark, hunterId) is null && beast.auras.find(mark, hunterId) is null);
    assert(bystander.auras.find(mark, otherId) !is null, "another hunter's mark stays");

    // Restart the worker that held the victim before its periodic save removed the old row.
    assert(source.db.loadAuras(victimId).length == 1);
    auto recovered = new WorldContext(source.context.config, source.db, source.context.worldData,
        source.context.editClientData, source.context.accounts);
    recovered.nodeId = 3;
    recovered.clock = () => source.now;
    victim = loggedIn(recovered, source.db, victimId, "Markedone", at, AccountLevel.player, raceHuman, 0, 60);
    assert(victim.session.character.state.auras.find(mark, hunterId) is null,
        "the saved aura belonged to the hunter before death");
    victim.session.clientGone();

    // The resurrected hunter and the player meet on the new worker.
    arrived.death.bringBack(1);
    arrived.pvp.setPvP(true);
    auto rejoined = loggedIn(successor.context, source.db, victimId, "Markedone", at, AccountLevel.player, raceHuman, 0, 60);
    marked = rejoined.session.character;
    marked.pvp.setPvP(true);
    hunter.castSpell(3, mark, victimId);
    auto fresh = marked.state.auras.find(mark, hunterId);
    assert(fresh !is null && fresh.casterLife == 1);
    ByteWriter stored;
    fresh.saveState(stored);
    auto bytes = ByteReader(stored.data);
    assert(Aura.loadState(bytes, &successor.context.spellInfo).casterLife == 1 && !bytes.remaining);
    marked.auras.saveAuras();
    source.now += 2.seconds;
    marked.auras.update(2.seconds);
    assert(marked.state.auras.find(mark, hunterId) is fresh, "late checks preserve the new mark");
    assert(source.db.loadAuras(victimId)[0].casterLife == 1);
}
