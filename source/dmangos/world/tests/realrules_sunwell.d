/// Sunwell Plateau's encounters on the 2.4.3 Spell.dbc and imported world, with in-memory characters.
module dmangos.world.tests.realrules_sunwell;

version (ClientTbc):

import dmangos.world.tests.encountertestparty : Party;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.objects.gameobject : GameObject;
import dmangos.world.objects.movement : Position;
import dmangos.scripting.api : EncounterState, EntityRef;
import dmangos.content.sunwell : SunwellEncounter, SunwellQuestion;
import std.format : format;

private enum uint sunwellPlateau = 580;

/// A party in the copy at `at`, its helpers.
private struct Run
{
    Party party;
    alias party this;

    this(WorldData data, ClientData client, Position at)
    {
        party = new Party(data, client, sunwellPlateau, at);
        party.keepAtFullHealth = party.lastingHealth = true;
    }

    EncounterState state(SunwellEncounter f)
    {
        return cast(EncounterState) party.world.askDungeon(party.map.instanceId, EntityRef.init,
            SunwellQuestion.fight + f);
    }

    GameObject object(uint entry)
    {
        foreach (one; party.map.objectsNear(party.players[0].character.state.position, 1500))
            if (auto go = cast(GameObject) one)
                if (go.spawn.entry == entry)
                    return go;
        assert(false, format("no object %s", entry));
    }

    Creature mob(uint entry)
    {
        auto found = party.mobs(entry);
        assert(found.length, format("no creature %s", entry));
        return found[0];
    }

    /// Player `who` at `at` steps into area trigger `id`.
    void trigger(uint id, Position at, size_t who = 0)
    {
        import dmangos.bytes : ByteWriter;
        import dmangos.protocol.opcodes : Opcode;

        party.move(who, at);
        party.tick();
        ByteWriter b;
        b.put(id);
        party.players[who].fromHome(Opcode.CMSG_AREATRIGGER, b.data.dup);
        party.tick();
    }

    /// Each player's client takes the teleports the server sent it (its acknowledgement).
    void ackTeleports()
    {
        import dmangos.bytes : ByteWriter;
        import dmangos.serialization : serialize;
        import dmangos.protocol.opcodes : Opcode;
        import dmangos.world.session.packets : ClientTeleportAck;

        foreach (session; party.players)
        {
            ByteWriter ack;
            serialize(ack, ClientTeleportAck(session.character.state.guid, 0, 0));
            session.fromHome(Opcode.MSG_MOVE_TELEPORT_ACK, ack.data);
        }
        party.tick();
    }

    /// `c` struck down to `percent` of its health.
    void downTo(Creature c, uint percent)
    {
        const at = cast(uint)(cast(ulong) c.values.maxHealth * percent / 100);
        if (c.values.health > at)
            party.hit(c, c.values.health - at);
    }

    /// Whether any player has an aura of `spell`.
    bool anyPlayerHas(uint spell)
    {
        foreach (p; party.players)
            if (p.character.state.auras.find(spell) !is null)
                return true;
        return false;
    }
}

/// Kalecgos: his words, Spectral Blast sending a player to the realm (Sathrovarr's words there), Sathrovarr banished,
/// Kalecgos brought down: Sathrovarr's death, the fight won, all out of the realm, Kalecgos's thanks.
private void kalecgos(WorldData data, ClientData client)
{
    auto run = Run(data, client, Position(1704, 900, 53.1));
    auto dragon = run.mob(24850);
    assert(dragon.ai.behaviourName == "boss_kalecgos");
    run.hit(dragon, 1);
    run.waitUntil(() => run.heard(25496), 3, "his words");
    run.waitUntil(() => run.anyPlayerHas(46021), 25, "a player sent to the spectral realm");
    run.ackTeleports();
    bool below;
    foreach (p; run.players)
        below |= p.character.state.position.z < -50;
    assert(below, "the player in the realm below");
    run.waitUntil(() => run.heard(25504), 3, "Sathrovarr's words");
    auto sath = run.mob(24892);
    run.hit(sath, sath.values.health);
    run.waitUntil(() => sath.auras.find(44836) !is null, 3, "Sathrovarr banished");
    run.hit(dragon, dragon.values.health);
    run.tick();
    run.waitUntil(() => !sath.alive, 3, "Sathrovarr's death");
    run.tick();
    assert(run.state(SunwellEncounter.kalecgos) == EncounterState.done, "Kalecgos's fight won");
    run.waitUntil(() => !run.anyPlayerHas(46021), 3, "all out of the realm");
    run.ackTeleports();
    foreach (p; run.players)
        assert(p.character.state.position.z > 40, "all back above");
    run.waitUntil(() => run.heard(25263), 20, "his thanks");
}

/// Brutallus: his intro with Madrigosa at the ice, his fight (his words, Burn), his death; Felmyst rising from
/// Madrigosa's body; her fight (her words, her takeoff, the vapors, a deep breath), her death; Kalecgos's words.
private void brutallusAndFelmyst(WorldData data, ClientData client)
{
    auto run = Run(data, client, Position(1520, 640, 23));
    run.trigger(4853, Position(1595.6, 679.53, 52.63));
    run.waitUntil(() => run.heard(25221), 10, "Madrigosa's words");
    run.waitUntil(() => run.heard(25222), 25, "Brutallus at her");
    run.waitUntil(() => run.heard(25229), 60, "Madrigosa's end");
    run.waitUntil(() => run.heard(25220), 30, "Brutallus's taunt");
    run.move(0, Position(1463, 620, 21.6));
    run.tick();
    auto brutallus = run.mob(24882);
    assert(brutallus.ai.behaviourName == "boss_brutallus");
    run.hit(brutallus, 1);
    run.waitUntil(() => run.heard(25628), 3, "his words");
    // (Burn each 20 s, and one in a hundred misses: time for three)
    run.waitUntil(() => run.anyPlayerHas(46394), 65, "a player burning");
    run.hit(brutallus, brutallus.values.health);
    run.waitUntil(() => run.heard(25636), 3, "his last words");
    run.tick();
    assert(run.state(SunwellEncounter.brutallus) == EncounterState.done, "Brutallus's fight won");
    run.waitUntil(() => run.mobs(25038).length > 0, 80, "Felmyst");
    run.waitUntil(() => run.heard(25637), 15, "her words");
    auto felmyst = run.mob(25038);
    assert(felmyst.ai.behaviourName == "boss_felmyst");
    run.waitUntil(() => !(felmyst.values.unitFlags & 0x100), 20, "her circling begun");
    run.hit(felmyst, 1);
    run.waitUntil(() => run.heard(25639), 75, "her takeoff");
    run.waitUntil(() => run.mobs(25265).length > 0, 15, "a Demonic Vapor");
    run.waitUntil(() => run.heard(20021), 50, "her deep breath");
    run.waitUntil(() { // (on the ground again she may die)
        run.hit(felmyst, felmyst.values.health);
        return !felmyst.alive;
    }, 90, "her death once landed");
    run.waitUntil(() => run.heard(25643), 3, "her last words");
    run.tick();
    assert(run.state(SunwellEncounter.felmyst) == EncounterState.done, "Felmyst's fight won");
    run.waitUntil(() => run.heard(25261), 25, "Kalecgos's words");
}

/// The twins: their words, Conflagration, the Shadow Images, Sacrolash's death empowering Alythess (her words), her
/// death; then M'uru: his humanoids, his fiends, Entropius, his death.
private void twinsAndMuru(WorldData data, ClientData client)
{
    auto run = Run(data, client, Position(1800, 610, 33.4));
    run.trigger(4937, Position(1807.27, 597.65, 45));
    run.waitUntil(() => run.heard(25511), 5, "the twins' words");
    auto sacrolash = run.mob(25165);
    auto alythess = run.mob(25166);
    assert(sacrolash.ai.behaviourName == "boss_sacrolash" && alythess.ai.behaviourName == "boss_alythess");
    run.hit(sacrolash, 1);
    run.hit(alythess, 1);
    run.waitUntil(() => run.mobs(25214).length > 0, 15, "her Shadow Images");
    run.waitUntil(() => run.heard(24426), 25, "Conflagration");
    run.hit(sacrolash, sacrolash.values.health);
    run.waitUntil(() => !sacrolash.alive, 3, "Sacrolash's death");
    run.waitUntil(() => alythess.auras.find(45366) !is null, 3, "Alythess empowered");
    assert(run.heard(24452) || run.heard(25516), "her words");
    run.hit(alythess, alythess.values.health);
    run.waitUntil(() => !alythess.alive, 3, "Alythess's death");
    run.tick();
    assert(run.state(SunwellEncounter.twins) == EncounterState.done, "the twins' fight won");

    run.move(0, Position(1800, 610, 70));
    run.tick();
    auto muru = run.mob(25741);
    assert(muru.ai.behaviourName == "boss_muru");
    run.waitUntil(() => !(muru.values.unitFlags & 0x2), 3, "M'uru to be fought");
    run.hit(muru, 1);
    run.waitUntil(() => run.mobs(25798).length > 0, 20, "his humanoids");
    run.waitUntil(() => run.mobs(25744).length > 0, 55, "his Dark Fiends");
    run.hit(muru, muru.values.health);
    run.waitUntil(() => run.mobs(25840).length > 0, 10, "Entropius");
    auto entropius = run.mob(25840);
    run.waitUntil(() => entropius.ai.inCombat, 6, "Entropius fighting");
    run.hit(entropius, entropius.values.health);
    run.waitUntil(() => !entropius.alive, 3, "Entropius's death");
    run.tick();
    assert(run.state(SunwellEncounter.muru) == EncounterState.done, "M'uru's fight won");
}

/// Kil'jaeden: his Hands slain, he rises (his words); at 85%, 55% and 25% his reflections and the words of
/// Kalecgos and Anveena, an orb ready, at the last Anveena's sacrifice; his death; the end (Velen's words).
private void kiljaeden(WorldData data, ClientData client)
{
    auto run = Run(data, client, Position(1690, 625, 28));
    foreach (hand; run.mobs(25588))
    {
        run.hit(hand, 1);
        run.hit(hand, hand.values.health);
    }
    run.waitUntil(() => run.mobs(25315).length > 0, 5, "Kil'jaeden");
    auto kj = run.mob(25315);
    assert(kj.ai.behaviourName == "boss_kiljaeden");
    run.waitUntil(() => run.heard(24808), 15, "his words");
    run.downTo(kj, 84);
    run.waitUntil(() => run.mobs(25708).length == 4, 5, "his reflections");
    run.waitUntil(() => run.heard(25190), 30, "Kalecgos's words");
    run.waitUntil(() => run.heard(24754), 15, "his words at 85%");
    run.waitUntil(() => run.heard(24822), 3, "Kalecgos's orbs");
    bool orbReady;
    foreach (orb; [188115u, 188116, 187869, 188114])
        orbReady |= !(run.object(orb).values.objectFlags & 0x10);
    assert(orbReady, "an orb ready");
    run.downTo(kj, 54);
    run.waitUntil(() => run.heard(24825), 40, "his words at 55%");
    run.downTo(kj, 24);
    run.waitUntil(() => run.heard(25199), 45, "his words at 25%");
    run.waitUntil(() => kj.auras.find(46474) !is null, 10, "Anveena's sacrifice");
    run.waitUntil(() => run.heard(25822), 15, "Kalecgos's encouragement");
    run.hit(kj, kj.values.health);
    run.waitUntil(() => !kj.alive, 3, "his death");
    run.tick();
    assert(run.state(SunwellEncounter.kiljaeden) == EncounterState.done, "Kil'jaeden's fight won");
    run.waitUntil(() => run.heard(25194), 55, "Kalecgos's farewell");
    foreach (i; 0 .. 3) // (by the portal, in hearing of Velen)
        run.move(i, Position(1712, 640, 28.1));
    run.waitUntil(() => run.heard(25403), 90, "Velen's words");
}

/// Sunwell Plateau's checks.
void checkSunwell(WorldData data, ClientData client)
{
    kalecgos(data, client);
    brutallusAndFelmyst(data, client);
    twinsAndMuru(data, client);
    kiljaeden(data, client);
}
