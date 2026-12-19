/// Shadowmoon Valley's scripts on build 8606 and the imported world: the Battle of the Crimson Watch, the Totem of
/// Spirits' souls, Shadowlord Deathwail, Oronok Torn-heart's fight with Cyrukh, Commander Hobb's stand.
module dmangos.world.tests.realrules_smv;
version (ClientTbc):

import std.format : format;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.objects.movement : Position;
import dmangos.world.tests.encountertestparty : Party;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.character.quests : QuestState, QuestStatus;
import dmangos.protocol.opcodes : Opcode;
import dmangos.bytes : ByteWriter;
import dmangos.scripting.api : EntityRef, QuestAccepted;

private enum uint outland = 530;

private Party party(WorldData d, ClientData c, Position at)
{
    auto p = new Party(d, c, outland, at);
    p.keepAtFullHealth = p.lastingHealth = true;
    return p;
}

/// The first player takes quest `quest` (as if from its giver).
private void giveQuest(Party p, uint quest)
{
    auto me = p.players[0].character;
    const q = p.world.worldData.quests.quest(quest);
    assert(q !is null, format!"no quest %s"(quest));
    me.quests.add(*q);
}

/// The first player has done quest `quest` before.
private void questDone(Party p, uint quest)
{
    p.players[0].character.state.questStatus[quest] = QuestStatus(quest, QuestState.complete, rewarded: true);
}

private QuestState questState(Party p, uint quest)
{
    if (auto s = quest in p.players[0].character.state.questStatus)
        return s.status;
    return QuestState.none;
}

/// The first player takes quest `quest` from `giver` (a creature's or an object's guid), by its packet.
private void acceptQuest(Party p, ulong giver, uint quest)
{
    ByteWriter b;
    b.put(giver);
    b.put(quest);
    p.players[0].fromHome(Opcode.CMSG_QUESTGIVER_ACCEPT_QUEST, b.data.dup);
    p.tick();
}

/// The first player talks to `npc`: its menu, or its option `option`.
private void talk(Party p, Creature npc, int option = -1)
{
    ByteWriter b;
    b.put(npc.guid);
    if (option >= 0)
    {
        b.put(uint(0));
        b.put(uint(option));
    }
    p.players[0].fromHome(option < 0 ? Opcode.CMSG_GOSSIP_HELLO : Opcode.CMSG_GOSSIP_SELECT_OPTION, b.data.dup);
    p.tick();
}

/// The living creatures of `entry` slain by the party, each second for `seconds` or until `done`.
private void slayAll(Party p, uint entry, int seconds, bool delegate() done)
{
    foreach (_; 0 .. seconds)
    {
        foreach (m; p.mobs(entry))
            p.hit(m, m.values.health);
        foreach (t; 0 .. 10)
            p.tick();
        if (done())
            return;
    }
}

private void crimsonWatch(WorldData d, ClientData c)
{
    import dmangos.world.objects.gameobject : GameObject;

    auto p = party(d, c, Position(-4615, 1395, 144));
    questDone(p, 10_793);
    ulong prison;
    foreach (o; p.map.objectsNear(Position(-4617, 1399, 144), 30))
        if (auto go = cast(GameObject) o)
            if (go.spawn.entry == 185_126)
                prison = go.guid;
    assert(prison, "the Crystal Prison");
    acceptQuest(p, prison, 10_781);
    assert(questState(p, 10_781) == QuestState.incomplete, "the quest taken");
    p.waitUntil(() => p.heard(19_796), 2, "Marcus's warning");
    p.waitUntil(() => p.heard(19_797), 10, "Illidan calls his soldiers");
    p.waitUntil(() => p.mobs(22_075).length == 9, 5, "nine soldiers");
    slayAll(p, 22_075, 30, () => p.mobs(22_075).length == 0);
    p.waitUntil(() => p.mobs(22_074).length == 2, 15, "two mind breakers");
    assert(p.heard(19_798), "Illidan calls his mind breakers");
    slayAll(p, 22_074, 30, () => p.mobs(22_074).length == 0);
    p.waitUntil(() => p.mobs(19_797).length == 4, 15, "four highlords");
    slayAll(p, 19_797, 30, () => p.mobs(19_797).length == 0);
    p.waitUntil(() => p.mobs(22_076).length == 1, 15, "Torloth");
    assert(p.heard(19_800), "Torloth called");
    auto torloth = p.mobs(22_076)[0];
    p.waitUntil(() => p.heardWords("At your command, my liege..."), 6, "Torloth kneels"); // (19774 ends in a newline)
    p.waitUntil(() => p.heard(19_779), 4, "Illidan's command");
    p.waitUntil(() => torloth.ai.inCombat, 25, "Torloth fights");
    assert(p.heard(19_788), "Torloth's boast");
    p.hit(torloth, torloth.values.health);
    p.tick();
    p.tick();
    assert(questState(p, 10_781) == QuestState.complete, "the battle's credit");
    assert(p.heard(19_801), "Illidan's words at the end");
}

private void totemOfSpirits(WorldData d, ClientData c)
{
    auto p = party(d, c, Position(-3812, 1260, 81));
    giveQuest(p, 10_458);
    Creature spirit;
    foreach (m; p.map.creaturesNear(Position(-3812, 1254, 81), 40))
        if (m.alive && m.spawn.entry == 21_050)
            spirit = m;
    assert(spirit !is null, "an Earth Spirit");
    p.move(0, Position(spirit.position.x + 3, spirit.position.y, spirit.position.z));
    p.tick();
    p.players[0].character.spells.castTriggeredAt(36_107, p.players[0].character.state.guid); // Call Totem of Spirits
    p.waitUntil(() => p.mobs(21_071).length == 1, 3, "the totem");
    p.waitUntil(() => spirit.auras.find(36_035) !is null, 10, "the spirit in its sieve");
    p.hit(spirit, spirit.values.health);
    p.waitUntil(() => p.mobs(21_073).length > 0, 3, "its soul");
    p.waitUntil(() => p.players[0].character.state.questStatus[10_458].mobCount[0] > 0, 15,
        "the earthen soul's credit");
}

private void deathwail(WorldData d, ClientData c)
{
    auto p = party(d, c, Position(-3245, 280, 138));
    auto lord = p.mobs(22_006)[0];
    auto stealers = p.mobs(22_061);
    assert(stealers.length >= 3, format!"his soulstealers (%s)"(stealers.length));
    p.hit(stealers[0], 10);
    p.waitUntil(() => p.mobs(22_102).length >= 3, 5, "his retainers");
    foreach (s; stealers)
        p.waitUntil(() => s.ai.inCombat, 5, "each soulstealer joins");
    slayAll(p, 22_061, 10, () => p.mobs(22_061).length == 0);
    p.waitUntil(() => p.heard(19_744), 3, "his descent");
    p.waitUntil(() => p.heard(19_830), 60, "the heart retrieved");
    p.waitUntil(() => p.hasObject(185_125), 2, "the Heart of Fury");
    p.hit(lord, lord.values.health);
    p.tick();
    assert(!lord.alive, "Deathwail slain");
    assert(p.heard(19_820), "his last words");
}

private void oronok(WorldData d, ClientData c)
{
    auto p = party(d, c, Position(-3605, 1892, 47.3));
    const me = p.players[0].character.state.guid;
    p.world.scriptedEvent(13_961, p.map, me, 0); // (the Cipher of Damnation's: Oronok comes)
    p.tick();
    p.waitUntil(() => p.mobs(21_685).length == 1, 2, "Oronok");
    auto o = p.mobs(21_685)[0];
    p.waitUntil(() => p.heard(19_310), 240, format!"Oronok landed and ready (at %s)"(o.position));
    assert(p.mobs(21_686).length == 1 && p.mobs(21_687).length == 1, "his sons");
    giveQuest(p, 10_588);
    p.move(0, Position(o.position.x + 2, o.position.y, o.position.z));
    p.tick();
    talk(p, o);
    talk(p, o, 0); // "I am ready, Oronok. Let us destroy Cyrukh and free the elements!"
    p.waitUntil(() => p.heard(19_309), 2, "his words as he sets off");
    p.waitUntil(() => p.mobs(21_181).length == 1 && p.mobs(21_181)[0].ai.inCombat, 90, "Cyrukh fights");
    auto cyrukh = p.mobs(21_181)[0];
    p.hit(cyrukh, cyrukh.values.health);
    assert(!cyrukh.alive, "Cyrukh slain");
    p.move(0, Position(-3601, 1893, 47.3)); // (beside Torlok, to hear the end)
    p.waitUntil(() => p.heard(19_334), 90, "Oronok back with Torlok");
    p.waitUntil(() => p.heard(19_336), 10, "Torlok's answer");
    p.waitUntil(() => p.mobs(21_740).length == 1, 10, "the redeemed spirits");
    p.waitUntil(() => p.heard(19_339), 20, "the spirit of fire's words");
    p.waitUntil(() => p.hasObject(185_170), 2, "the Mark of Kael'thas");
    p.waitUntil(() => p.heard(19_343), 30, "the weapons given");
    p.waitUntil(() => p.mobs(21_686).length == 0, 15, "his sons gone");
}

private void deadliestTrap(WorldData d, ClientData c)
{
    auto p = party(d, c, Position(-4096, 1118, 42.7));
    questDone(p, 11_095);
    auto hobb = p.mobs(23_434)[0];
    const home = hobb.position;
    giveQuest(p, 11_097); // (as from Hobb: it asks a standing with the Scryers the party has not)
    hobb.ai.raiseFrom(QuestAccepted(EntityRef(p.players[0].character.state.guid), 11_097));
    assert(questState(p, 11_097) == QuestState.incomplete, "the quest taken");
    p.waitUntil(() => p.mobs(23_435).length == 10, 2, "ten defenders");
    p.waitUntil(() => p.heard(21_632), 3, "Hobb's call");
    p.move(0, Position(-4068, 1072, 31)); // (by his post)
    p.waitUntil(() => p.heard(21_633), 30, "Hobb at his post");
    p.waitUntil(() => p.mobs(23_440).length == 9, 5, "nine skybreakers");
    slayAll(p, 23_440, 120, () => questState(p, 11_097) == QuestState.complete);
    assert(questState(p, 11_097) == QuestState.complete, "the stand's credit");
    assert(p.heard(21_663), "his victory");
    p.waitUntil(() => p.mobs(23_435).length == 0, 3, "the defenders gone");
    p.waitUntil(() => (hobb.position.x - home.x) ^^ 2 + (hobb.position.y - home.y) ^^ 2 < 4, 40, "Hobb home");
}

private void dragonmawRace(WorldData d, ClientData c)
{
    enum uint muckjaw = 23340, quest = 11064;
    auto p = party(d, c, Position(-5089, 641, 86.6));
    auto racer = p.mobs(muckjaw)[0];
    assert(racer.ai.behaviourName == "npc_dragonmaw_racer_muckjaw");
    auto rider = p.players[0].character;
    giveQuest(p, quest);
    racer.ai.raiseFrom(QuestAccepted(EntityRef(rider.state.guid), quest));
    p.waitUntil(() {
        if (rider.state.position.distanceSq(racer.position) > 25 * 25)
            p.move(0, racer.position);
        return questState(p, quest) == QuestState.complete;
    }, 240, "Muckjaw completes his imported race route and credits the rider");
}

private void focusedBursts(WorldData d, ClientData c)
{
    import std.typecons : No;
    import dmangos.scripting.api : ActionResult;
    import dmangos.world.creatures.creature : TempSpawnType;

    static immutable uint[6][] variants = [
        [22_074, 38_985, 38_986, 38_988, 38_989, 38_990], // Illidari Mind Breaker
        [20_394, 36_414, 36_448, 36_415, 36_416, 36_417], // Eye of Culuthas
    ];
    foreach (variant; variants)
    {
        auto p = party(d, c, Position(-4615, 1395, 144));
        auto npc = p.world.summonCreature(p.map, variant[0], Position(-4610, 1395, 144, 3.14f), TempSpawnType.manual, 0, 0);
        auto target = p.players[0].character, decoy = p.players[1].character;
        npc.ai.setScript(null, d.eventAi);
        npc.ai.scriptMelee(on: false);
        npc.ai.scriptCombatMovement(on: false);
        assert(d.spells.spell(variant[1]).triggerSpell[0] == variant[2]);
        assert(npc.ai.castFor(variant[1], target.state.guid, No.triggered) == ActionResult.ok);
        assert(target.state.auras.find(variant[1], npc.guid) !is null && decoy.state.auras.find(variant[1]) is null);

        uint bursts()
        {
            uint count;
            foreach (spell; variant[3 .. $])
                foreach (hit; p.log.damageTargets.get(spell, null))
                {
                    assert(hit == [npc.guid, target.state.guid], "Focused Bursts credits the NPC and hits its original target");
                    ++count;
                }
            return count;
        }

        uint casts()
        {
            uint count;
            foreach (spell; variant[3 .. $])
                count += p.log.casts.get(spell, 0);
            return count;
        }

        assert(casts() == 1, "Focused Bursts opens with one glare");
        foreach (_; 0 .. 11)
            p.tick();
        assert(casts() == 2, "the first periodic tick casts one more glare");
        npc.ai.taunt(p.map.unit(decoy.state.guid));
        foreach (_; 0 .. 10)
            p.tick();
        assert(casts() == 3 && bursts() >= 2, "the second tick still hits the original target after a taunt");
        assert(npc.values.channelSpell == variant[1] && npc.values.channelObject == target.state.guid);
        const before = bursts();
        assert(npc.ai.interruptedBySpell(3000) == variant[1]);
        foreach (_; 0 .. 30)
            p.tick();
        assert(!npc.values.channelSpell && target.state.auras.find(variant[1], npc.guid) is null);
        assert(casts() == 3 && bursts() == before, "interrupting Focused Bursts stops its damage");
    }
}

private void arcaneMissilesControl(WorldData d, ClientData c)
{
    import std.typecons : No;
    import dmangos.world.creatures.creature : TempSpawnType;
    import dmangos.world.spells.casting : SpellCastResult, SpellTargets, TargetFlags;

    enum uint arcaneMissiles = 5143, missile = 7268;
    auto p = new Party(d, c, outland, Position(-4615, 1395, 144), thirdClass: 8);
    auto target = p.world.summonCreature(p.map, 22_074, Position(-4610, 1397, 144, 3.14f), TempSpawnType.manual, 0, 0);
    auto mage = p.players[2].character;
    target.ai.setScript(null, d.eventAi);
    target.ai.scriptMelee(on: false);
    target.ai.scriptCombatMovement(on: false);
    if (!mage.state.knowsSpell(arcaneMissiles))
        mage.state.spells ~= arcaneMissiles;
    mage.state.values.setPower(0, mage.state.values.maxPower(0));
    assert(mage.spells.castSpell(d.spells.spell(arcaneMissiles), SpellTargets(TargetFlags.unit, target.guid), No.triggered, 0)
        == SpellCastResult.ok);
    p.waitUntil(() => p.log.damageEvents.get(missile, 0) > 0, 3, "the player's Arcane Missiles launches a tick");
    assert(p.log.damageTargets.get(missile, null) == [[mage.state.guid, target.guid]]);
    mage.castInterruptedBy(target.guid, 3000);
    foreach (_; 0 .. 40)
        p.tick();
    assert(!mage.state.values.channelSpell && p.log.damageEvents.get(missile, 0) == 1);
}

void checkShadowmoon(WorldData d, ClientData c)
{
    focusedBursts(d, c);
    arcaneMissilesControl(d, c);
    crimsonWatch(d, c);
    totemOfSpirits(d, c);
    deathwail(d, c);
    oronok(d, c);
    deadliestTrap(d, c);
    dragonmawRace(d, c);
}
