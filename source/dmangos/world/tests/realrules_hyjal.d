/// Battle for Mount Hyjal's event on the 2.4.3 Spell.dbc and imported world, with in-memory characters.
module dmangos.world.tests.realrules_hyjal;

version (ClientTbc):

import dmangos.world.tests.encountertestparty : Party;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.scripting.api : EncounterState, EntityRef;
import dmangos.world.objects.movement : Position;
import dmangos.world.creatures.creature : TempSpawnType;

private enum uint hyjalSummit = 534;

/// The waves' creatures and their bosses' kin, all killed as they come.
private static immutable uint[] waveEntries = [17895, 17897, 17898, 17899, 17905, 17906, 17907, 17908, 17916, 17818,
    17864];

/// The event: Jaina asked, eight waves (each cleared, the next at once) and Rage Winterchill (his words), his death;
/// eight more and Anetheron (his Vampiric Aura), whose death opens the way on; Jaina's retreat (her words, the base
/// overrun: its buildings, its ghouls), the Alliance gone; Thrall's waves, Kaz'rogal, Azgalor (the infernal rain);
/// Thrall's retreat, Archimonde at Nordrassil; his pull (the village overrun), Doomfire Strike, at 10% his words,
/// Protection of Elune, his death, and the event won.
private void event(WorldData data, ClientData client)
{
    import std.format : format;
    import dmangos.bytes : ByteWriter;
    import dmangos.world.session.opcodes : Opcode;

    auto party = new Party(data, client, hyjalSummit, Position(5080, -1789, 1322.8));
    party.keepAtFullHealth = party.lastingHealth = true;
    auto jaina = party.mobs(17772)[0];
    assert(jaina.ai.behaviourName == "npc_jaina_proudmoore");
    EncounterState state(uint entry)
    {
        return cast(EncounterState) party.world.askDungeon(party.map.instanceId, EntityRef.init, entry);
    }
    void talk(Creature leader, int option = -1)
    {
        party.move(0, Position(leader.position.x - 2, leader.position.y, leader.position.z));
        ByteWriter b;
        b.put(leader.guid);
        if (option >= 0)
        {
            b.put(uint(0));
            b.put(uint(option));
        }
        party.players[0].fromHome(option < 0 ? Opcode.CMSG_GOSSIP_HELLO : Opcode.CMSG_GOSSIP_SELECT_OPTION, b.data.dup);
        party.tick();
    }
    // Each wave killed as it comes, until `boss` is here.
    bool rained; // a Giant Infernal seen
    Creature waves(uint boss, int seconds, string what)
    {
        Creature found;
        party.waitUntil(() {
            rained |= party.mobs(17908).length > 0;
            foreach (entry; waveEntries)
                foreach (mob; party.mobs(entry))
                    if (mob.summon.type != TempSpawnType.none)
                        party.hit(mob, mob.values.health);
            auto bosses = party.mobs(boss);
            if (bosses.length)
                found = bosses[0];
            return found !is null;
        }, seconds, what);
        return found;
    }
    talk(jaina);
    talk(jaina, 0); // "My companions and I are with you, Lady Proudmoore."
    party.waitUntil(() => party.mobs(17895).length >= 10, 3, "the first wave");
    assert(state(17895) == 1, "the waves under way");
    auto winterchill = waves(17767, 60, "Rage Winterchill after eight waves");
    party.waitUntil(() => party.heard(18221), 2, "his words");
    party.hit(winterchill, winterchill.values.health);
    party.waitUntil(() => party.heard(18220), 3, "his last words");
    party.tick();
    assert(state(17767) == EncounterState.done, format("Rage Winterchill's fight won, not %s", state(17767)));
    talk(jaina);
    talk(jaina, 0); // "We are ready for whatever Archimonde might send our way, Lady Proudmoore."
    auto anetheron = waves(17808, 60, "Anetheron after eight waves");
    party.waitUntil(() => party.heard(18230), 2, "his words");
    party.hit(anetheron, 1);
    party.waitUntil(() => anetheron.auras.find(31317) !is null, 6, "Vampiric Aura");
    party.hit(anetheron, anetheron.values.health);
    party.waitUntil(() => party.heard(18229), 3, "his last words");
    party.tick();
    assert(state(17808) == EncounterState.done, "Anetheron's fight won");
    talk(jaina);
    talk(jaina, 0); // "Until we meet again, Lady Proudmoore."
    party.waitUntil(() => party.heard(15309), 2, "Jaina's words");
    party.waitUntil(() => party.mobs(18304).length > 0, 3, "the base's buildings overrun");
    party.waitUntil(() => party.mobs(17772).length == 0, 120, "the Alliance gone");
    party.move(0, Position(5440, -2720, 1485.6));
    party.tick();
    auto thrall = party.mobs(17852)[0];
    assert(thrall.ai.behaviourName == "npc_thrall");
    talk(thrall);
    talk(thrall, 0); // "I am with you, Thrall."
    auto kazrogal = waves(17888, 60, "Kaz'rogal after eight waves");
    party.waitUntil(() => party.heard(18240), 2, "his words");
    party.hit(kazrogal, kazrogal.values.health);
    party.waitUntil(() => !kazrogal.alive, 3, "his death");
    party.tick();
    assert(state(17888) == EncounterState.done, "Kaz'rogal's fight won");
    talk(thrall);
    talk(thrall, 0); // "We have nothing to fear."
    auto azgalor = waves(17842, 90, "Azgalor after eight waves");
    party.waitUntil(() => party.heard(18247), 2, "his words");
    assert(rained, "the infernal rain");
    party.hit(azgalor, azgalor.values.health);
    party.waitUntil(() => party.heard(18248), 3, "his last words");
    party.tick();
    assert(state(17842) == EncounterState.done, "Azgalor's fight won");
    talk(thrall);
    talk(thrall, 0); // "Until we meet again, Thrall."
    party.waitUntil(() => party.heard(15312), 2, "Thrall's words");
    party.move(0, Position(5560, -3420, 1580));
    party.waitUntil(() => party.mobs(17968).length > 0, 3, "Archimonde at Nordrassil");
    auto archimonde = party.mobs(17968)[0];
    assert(archimonde.ai.behaviourName == "boss_archimonde");
    party.waitUntil(() => party.heard(20432), 8, "the tree drained, his words");
    party.hit(archimonde, 1);
    party.waitUntil(() => party.heard(18257), 3, "his words");
    party.waitUntil(() => party.sawCast(31903), 17, "Doomfire Strike");
    party.waitUntil(() => party.mobs(18095).length > 0, 3, "a Doomfire");
    party.hit(archimonde, archimonde.values.health - archimonde.values.maxHealth * 9 / 100);
    party.waitUntil(() => party.heard(14991), 3, "at 10%, his words");
    party.waitUntil(() => party.sawCast(38528), 20, "Protection of Elune");
    party.waitUntil(() => party.mobs(17946).length > 0, 5, "the Ancient Wisps");
    party.waitUntil(() => !archimonde.alive, 45, "his death");
    party.tick();
    assert(state(17968) == EncounterState.done, format("the event won, not %s", state(17968)));
}

/// Battle for Mount Hyjal's checks.
void checkHyjal(WorldData data, ClientData client)
{
    event(data, client);
}
