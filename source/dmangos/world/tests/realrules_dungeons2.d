/// The 2.4.3 dungeon leftovers on the real data: Southshore's passers-by (Old Hillsbrad), Teron Gorefiend's words and
/// the Bonechewers' bouts (Black Temple), Medivh's vision (Karazhan), Coren Direbrew insulted (Blackrock Depths).
module dmangos.world.tests.realrules_dungeons2;

version (ClientTbc):

import dmangos.world.tests.encountertestparty : Party;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.objects.movement : Position;
import std.format : format;

private Party party(WorldData d, ClientData c, uint map, Position at)
{
    auto p = new Party(d, c, map, at);
    p.keepAtFullHealth = p.lastingHealth = true;
    return p;
}

private Creature mob(Party p, uint entry)
{
    auto found = p.mobs(entry);
    assert(found.length, format("no creature %s", entry));
    return found[0];
}

/// Player `who` at `at` steps into area trigger `id`.
private void trigger(Party p, uint id, Position at, size_t who = 0)
{
    import dmangos.bytes : ByteWriter;
    import dmangos.world.session.opcodes : Opcode;

    p.move(who, at);
    p.tick();
    ByteWriter b;
    b.put(id);
    p.players[who].fromHome(Opcode.CMSG_AREATRIGGER, b.data.dup);
    p.tick();
}

/// Old Hillsbrad's Southshore: Bartolo Ginsetti's boasts, a beggar's begging.
private void southshore(WorldData d, ClientData c)
{
    auto p = party(d, c, 560, Position(1868, 1075, 17.6));
    trigger(p, 4501, Position(1872.1, 1078.67, 17.62));
    p.waitUntil(() => p.heard(18_137), 2, "Bartolo's boast at the passer-by");
    p.waitUntil(() => p.heard(18_138), 10, "his second boast");
    trigger(p, 4503, Position(1794.72, 1018.69, 11.3));
    bool begged()
    {
        foreach (id; 18_148 .. 18_155)
            if (p.heard(id))
                return true;
        return false;
    }
    p.waitUntil(&begged, 2, "a beggar begs of the passer-by");
}

/// Black Temple: Teron Gorefiend's words as a player comes into his hall; a Bonechewer bout, ended by a player.
private void blackTemple(WorldData d, ClientData c)
{
    auto p = party(d, c, 564, Position(905, 240, 86));
    auto combatant = mob(p, 23_239), brawler = mob(p, 23_222);
    p.waitUntil(() => combatant.ai.inCombat && brawler.ai.inCombat, 30, "a Combatant and a Brawler sparring");
    assert(combatant.ai.behaviourName == "npc_bonechewer_combatant");
    Creature partner;
    foreach (one; p.mobs(23_222))
        if (one.ai.inCombat)
            partner = one;
    p.hit(combatant, 10);
    p.waitUntil(() => partner.ai.hostVictim().guid != combatant.guid, 5, "the bout over at a player's blow");

    trigger(p, 4665, Position(517.28, 403.16, 193.2));
    p.waitUntil(() => p.heard(21_098), 3, "Teron Gorefiend's words");
}

/// Karazhan's Master's Terrace: Medivh's Journal read, his image and Arcanagos's, their words and duel.
private void medivhsVision(WorldData d, ClientData c)
{
    auto p = party(d, c, 532, Position(-11_150, -1885, 91.5));
    p.world.scriptedEvent(10_951, p.map, p.players[0].character.state.guid, 0);
    p.tick();
    p.waitUntil(() => p.mobs(17_651).length && p.mobs(17_652).length, 2, "the images of Medivh and Arcanagos");
    p.waitUntil(() => p.heard(14_295), 40, "Medivh's first words, Arcanagos come");
    p.waitUntil(() => p.heard(14_300), 40, "Arcanagos's last threat");
    p.waitUntil(() => p.heardWords(" begins to cast a spell of great power, weaving his own essence into the magic."),
        16, "Medivh's spell of great power");
    p.waitUntil(() => p.heard(14_294), 8, "Arcanagos burning");
    p.waitUntil(() => p.heard(14_316), 12, "Medivh's last words");
}

/// Blackrock Depths: Coren Direbrew rewarded for the insult, his words; he turns on the player.
private void corenDirebrew(WorldData d, ClientData c)
{
    import dmangos.bytes : ByteWriter;
    import dmangos.world.character.quests : QuestState, QuestStatus;
    import dmangos.world.session.opcodes : Opcode;

    auto p = party(d, c, 230, Position(888, -127, -49.66));
    p.world.calendar.gameEvents.start(26, on: true); // Brewfest
    p.waitUntil(() => p.mobs(23_872).length > 0, 15, "Coren Direbrew come for Brewfest");
    auto coren = mob(p, 23_872);
    auto me = p.players[0].character.state;
    me.questStatus[12_062] = QuestStatus(12_062, QuestState.complete);
    ByteWriter b;
    b.put(coren.guid);
    b.put(12_062u);
    b.put(0u);
    p.players[0].fromHome(Opcode.CMSG_QUESTGIVER_CHOOSE_REWARD, b.data.dup);
    p.tick();
    assert(me.questStatus[12_062].rewarded, "the insult rewarded");
    p.waitUntil(() => p.heard(25_921), 2, "Coren's words");
    p.waitUntil(() => coren.ai.inCombat, 4, "he turns on the player");
    p.hit(coren, coren.values.health - coren.values.maxHealth * 60 / 100);
    p.waitUntil(() => p.mobs(26_764).length > 0, 2, "Ilsa below 66%");
    p.waitUntil(() => p.mobs(26_776).length > 0, 16, "a Direbrew Minion from a mole machine");
}

void checkDungeons2(WorldData d, ClientData c)
{
    import core.exception : AssertError;
    import std.stdio : stderr;

    bool passed = true;
    foreach (check; [&southshore, &blackTemple, &medivhsVision, &corenDirebrew])
        try
            check(d, c);
        catch (AssertError e)
        {
            stderr.writeln(e);
            passed = false;
        }
    assert(passed, "2.4.3 dungeon leftovers' assertions failed");
}
