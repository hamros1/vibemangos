/// Outland's timed events on build 8606 and the imported world: Bash'ir Landing's raid (the Skyguard's gathering at
/// the apprentice, their flight, the first wave at the crystalforge) and Shartuul's Transporter (the Degrader
/// possessed, the shield broken, the Punisher brought down and taking the possession over, its waves).
module dmangos.world.tests.realrules_events;
version (ClientTbc):

import std.format : format;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.objects.movement : Position;
import dmangos.world.tests.encountertestparty : Party;
import dmangos.world.creatures.creature : Creature;

private enum uint outland = 530;

private Party party(WorldData d, ClientData c, Position at)
{
    auto p = new Party(d, c, outland, at);
    p.keepAtFullHealth = p.lastingHealth = true;
    return p;
}

/// `c` casts `spell` at `target` as its own (triggered).
private void creatureCasts(Party p, Creature c, uint spell, ulong target)
{
    import dmangos.world.creatures.eventai : castTriggered, castForceCast;

    const ok = c.ai.castSpell(p.world.worldData.spells.spell(spell), target, castTriggered | castForceCast);
    assert(ok, format!"%s cast %s: %s"(c.spawn.entry, spell, c.ai.castRefusal));
    p.tick();
}

private void bashirRaid(WorldData d, ClientData c)
{
    import dmangos.content.bashirlanding : bashirStart;
    import dmangos.scripting.api : EntityRef;

    auto p = party(d, c, Position(2518, 7326, 374));
    p.tick();
    p.world.signalWorldMap(p.map, EntityRef.init, bashirStart, 0); // (as at its hour)
    p.waitUntil(() => p.mobs(23_242).length == 3 && p.mobs(23_241).length == 1, 2, "the Skyguard gathered");
    p.waitUntil(() => p.heard(21_619), 10, "the lieutenant's first words");
    p.waitUntil(() => p.mobs(23_241).length == 1 && p.mobs(23_241)[0].values.mountDisplayId != 0,
        120, "the aether-tech mounted");
    foreach (i; 0 .. 3)
        p.move(i, Position(4012 + i, 5890, 267.5));
    p.waitUntil(() => p.mobs(23_246).length >= 5, 500, "the first wave's slaves at the crystalforge"); // (a long flight)
    auto tech = p.mobs(23_241);
    assert(tech.length == 1 && tech[0].alive, "the aether-tech at work");
}

private void shartuul(WorldData d, ClientData c)
{
    auto p = party(d, c, Position(2712, 7112, 365.5));
    p.tick();
    auto degraders = p.mobs(23_055), shields = p.mobs(23_116);
    assert(degraders.length == 1 && shields.length == 1, "the Degrader and the warp-gate's shield");
    auto degrader = degraders[0], shield = shields[0];
    auto me = p.players[0].character;
    me.spells.castTriggeredAt(40_309, degrader.guid); // Possess Demon (the Crystalforged Darkrune)
    p.waitUntil(() => degrader.auras.find(39_985) !is null, 2, "the Degrader possessed");
    import dmangos.world.creatures.pet : buttonAction;

    assert(degrader.petData !is null && buttonAction(degrader.petData.bar.buttons[6]) == 40_222,
        "Smash Shield at its own button (the seventh control spell)");
    foreach (blow; 0 .. 8)
    {
        if (!shield.alive) // (broken early by a blow's crit: as the eighth)
            break;
        creatureCasts(p, degrader, 40_222, shield.guid); // Smash Shield
        foreach (t; 0 .. 10)
            p.tick();
        if (blow == 0)
            assert(p.heard(21_140), "the Overseer's first whisper");
    }
    p.waitUntil(() => p.heard(21_329), 2, "the last blow's whisper");
    auto punisher = p.mobs(23_113);
    assert(punisher.length == 1, "the Punisher");
    p.waitUntil(() => punisher[0].ai.inCombat, 10, "the Punisher at the Degrader");
    p.hit(punisher[0], punisher[0].values.health); // (brought down: it does not die)
    assert(punisher[0].alive, "the Punisher's death prevented");
    p.waitUntil(() => punisher[0].auras.find(40_382) !is null, 10, "the Punisher possessed in turn");
    p.waitUntil(() => p.mobs(23_055).length == 0, 2, "the Degrader gone");
    p.waitUntil(() => p.heard(21_337), 20, "the Punisher's waves begin");
}

private void brewfestAttack(WorldData d, ClientData c)
{
    auto p = new Party(d, c, 0, Position(-5152, -605, 398.5));
    p.world.calendar.gameEvents.start(26, on: true);
    p.world.calendar.gameEvents.start(86, on: true);
    p.waitUntil(() => p.mobs(23709).length != 0, 20, "Dark Iron Guzzlers arrive at Brewfest");
    auto guzzler = p.mobs(23709)[0];
    p.waitUntil(() => p.sawCast(42393), 20, "a guzzler attacks a keg");
    const at = guzzler.position;
    p.move(0, Position(at.x - 20, at.y, at.z));
    auto defender = p.players[0].character;
    defender.spells.castTriggeredAt(42300, defender.state.guid);
    p.waitUntil(() => defender.state.inventory.count(33096) != 0, 3, "a mug knocks out a guzzler and returns a sampler");
}

private void halaaCapture(WorldData d, ClientData c)
{
    import dmangos.world.events.halaa : areaHalaa, halaaPoint, zoneNagrand;
    import dmangos.world.events.worldpvp : Holder;
    import std.typecons : Yes;

    auto p = party(d, c, Position(halaaPoint.x, halaaPoint.y, halaaPoint.z));
    foreach (session; p.players)
    {
        // The encounter party is created without terrain. Supply its zone as the terrain normally would.
        session.character.explorer.updateZone(zoneNagrand, areaHalaa);
        session.character.pvp.updatePvP(Yes.state);
    }
    p.waitUntil(() => p.world.worldPvp.state.halaa.owner == Holder.alliance, 340, "the Alliance captures neutral Halaa");
    p.waitUntil(() => p.mobs(18256).length == 15, 5, "the Alliance garrison spawns");
    auto guard = p.mobs(18256)[0];
    p.hit(guard, guard.values.health);
    p.waitUntil(() => p.world.worldPvp.state.halaa.guards() == 14, 3, "a guard death reduces the siege counter");
}

private void arenaSeason(WorldData d, ClientData c)
{
    import dmangos.world.data.database : ArenaTeamRecord, ArenaTeamMemberRecord;

    auto p = new Party(d, c, 0, Position(-8835, 615, 93));
    auto db = p.world.database;
    const ranked = ArenaTeamRecord(id: 1, type: 2, captain: 1, name: "Qualifiers", rating: 2100, gamesSeason: 25);
    db.saveArenaTeam(ranked);
    const eligible = ArenaTeamMemberRecord(guid: 1, gamesSeason: 25, personalRating: 2100);
    const reserve = ArenaTeamMemberRecord(guid: 2, gamesSeason: 4, personalRating: 2100);
    db.saveArenaTeamMember(1, eligible);
    db.saveArenaTeamMember(1, reserve);
    auto events = p.world.calendar.gameEvents;
    events.start(56, on: true);
    p.waitUntil(() => db.worldState(22).length != 0, 15, "the arena season opens");
    events.events[56].end = 0;
    events.start(56, on: false);
    p.waitUntil(() => (db.loadHonor(1).columns.knownTitles & (1UL << 29)) != 0, 20, "the eligible Gladiator is paid");
    assert(!db.loadHonor(2).columns.knownTitles, "a member who played too few games receives no title");
    const team = db.loadArenaTeam(1).get;
    assert(team.rating == 1500 && team.gamesSeason == 0, "payout resets the season's standings");
}

void checkEvents(WorldData d, ClientData c)
{
    bashirRaid(d, c);
    shartuul(d, c);
    brewfestAttack(d, c);
    halaaCapture(d, c);
    arenaSeason(d, c);
}
