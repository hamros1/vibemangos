/// Outland's world bosses on both expansion clients, and 2.4.3's Shattrath City scripts.
module dmangos.world.tests.realrules_outlandrest;

import dmangos.clientversion : byVersion;

static if (byVersion!(0, 1, 1)):

import std.format : format;
import std.typecons : Yes;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.objects.movement : Position;
import dmangos.world.tests.encountertestparty : Party;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.combat.unit : Blow, dealDamage;
import dmangos.world.character.quests : QuestState;
import dmangos.protocol.opcodes : Opcode;
import dmangos.bytes : ByteWriter;

private enum uint outland = 530;

private Party party(WorldData d, ClientData c, Position at)
{
    auto p = new Party(d, c, outland, at);
    p.keepAtFullHealth = p.lastingHealth = true;
    return p;
}

/// All three strike `boss`.
private void pull(Party p, Creature boss)
{
    p.hit(boss, 100);
    foreach (s; p.players[1 .. $])
        dealDamage(p.map.unit(s.character.state.guid), p.map.unitOf(boss), 1, Blow.spell());
}

/// Down to `percent` of its health.
private void downTo(Party p, Creature c, uint percent)
{
    const target = c.values.maxHealth * percent / 100;
    if (c.values.health > target)
        p.hit(c, c.values.health - target);
}

private void giveQuest(Party p, uint quest)
{
    const q = p.world.worldData.quests.quest(quest);
    assert(q !is null, format!"no quest %s"(quest));
    p.players[0].character.quests.add(*q);
}

private QuestState questState(Party p, uint quest)
{
    if (auto s = quest in p.players[0].character.state.questStatus)
        return s.status;
    return QuestState.none;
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

private void kazzak(WorldData d, ClientData c)
{
    import dmangos.scripting : ActionResult, EntityRef;
    import dmangos.world.combat : MeleeDamage, MeleeHitOutcome;

    enum uint reflection = 21_063, reflectionHeal = 21_064, captureSoul = 32_966, voidBolt = 21_066;
    auto p = party(d, c, Position(935, 2265, 306));
    auto boss = p.mobs(18_728)[0];
    assert(boss.ai.behaviourName == "boss_doomlord_kazzak", "Kazzak has his database script");
    pull(p, boss);
    p.waitUntil(() => p.heard(20_077) || p.heard(20_078), 3, "his words at the pull");
    p.waitUntil(() => p.sawCast(16_044), 12, "Cleave (his spell list)");
    auto marked = p.players[0].character.unit;
    auto unmarked = marked;
    bool findReflection()
    {
        bool found;
        foreach (session; p.players)
        {
            auto player = session.character.unit;
            if (player.auraSet.find(reflection, boss.guid))
            {
                marked = player;
                found = true;
            }
            else
                unmarked = player;
        }
        return found;
    }
    p.waitUntil(&findReflection, 45, "Twisted Reflection (his spell list)");
    assert(marked != unmarked && !unmarked.auraSet.find(reflection), "an unmarked player is needed as a control");

    downTo(p, boss, 50);
    auto attacker = p.map.unitOf(boss);
    const bolt = d.spells.spell(voidBolt);
    const spellHit = Blow.spell(bolt.casting.school, by: bolt);
    const before = boss.values.health;
    const priorHeals = p.log.healTargets.get(reflectionHeal, null).length;
    dealDamage(attacker, unmarked, 100, spellHit);
    assert(boss.values.health == before, "damaging the unmarked player does not heal Kazzak");
    dealDamage(marked, attacker, 100, Blow.spell());
    assert(boss.values.health == before - 100, "the marked player's outgoing damage does not heal Kazzak");
    assert(p.log.healTargets.get(reflectionHeal, null).length == priorHeals, "neither control procs Reflection");

    assert(boss.ai.hostCast(voidBolt, EntityRef(unmarked.combatGuid), triggered: false) == ActionResult.ok
        && boss.ai.castingNow, "Kazzak starts casting Void Bolt");
    MeleeDamage swing;
    swing.outcome = MeleeHitOutcome.normal;
    foreach (blow; [spellHit, Blow.swing(swing)])
    {
        const health = boss.values.health;
        const count = p.log.healTargets.get(reflectionHeal, null).length;
        dealDamage(attacker, marked, 100, blow);
        assert(boss.values.health == health + 25_000,
            format!"Twisted Reflection healed for %s instead of 25000"(cast(long) boss.values.health - health));
        const heals = p.log.healTargets[reflectionHeal];
        assert(heals.length == count + 1 && heals[$ - 1] == [boss.guid, boss.guid],
            "Reflection credits the heal to the aura's caster and targets the attacker");
    }
    assert(boss.ai.castingNow, "Reflection does not interrupt Void Bolt");

    const beforeKill = boss.values.health;
    const beforeKillReflections = p.log.healTargets[reflectionHeal].length;
    const bolts = p.log.casts.get(voidBolt, 0);
    p.keepAtFullHealth = false;
    unmarked.fields.setHealth(1);
    p.waitUntil(() => !unmarked.alive, 3, "the Void Bolt kills the unmarked player");
    assert(p.log.casts.get(voidBolt, 0) == bolts + 1, "Void Bolt finished");
    assert(boss.values.health == beforeKill + 150_000, "a player kill triggers Capture Soul");
    assert(p.log.healTargets[captureSoul] == [[boss.guid, boss.guid]], "Kazzak casts Capture Soul on himself");
    assert(p.log.healTargets[reflectionHeal].length == beforeKillReflections, "Capture Soul is a separate heal");

    p.hit(boss, boss.values.health);
    p.waitUntil(() => !boss.alive, 3, "his death");
    assert(p.heard(20_084) || p.heard(16_432), "his last words");
}

private void doomwalker(WorldData d, ClientData c)
{
    auto p = party(d, c, Position(-3570, 233, 44));
    auto boss = p.mobs(17_711)[0];
    assert(boss.ai.behaviourName == "boss_doomwalker", "Doomwalker has his database script");
    pull(p, boss);
    p.waitUntil(() => p.heard(20_941), 3, "his words at the pull");
    p.waitUntil(() => p.sawCast(32_636), 50, "Overrun (his spell list)");
    p.waitUntil(() => p.heard(20_944) || p.heard(20_945), 2, "his words as he charges");
    p.waitUntil(() => p.sawCast(32_637), 3, "his trampling");
    p.waitUntil(() => boss.ai.hostVictim().guid != 0 && boss.ai.inCombat, 20, "back to the fight");
    p.hit(boss, boss.values.health);
    p.waitUntil(() => !boss.alive, 3, "his death");
    assert(p.heard(20_949), "his last words");
}

private void terokk(WorldData d, ClientData c)
{
    import std.algorithm.iteration : filter;
    import std.array : array;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;

    auto p = party(d, c, Position(-3795, 3505, 287));
    auto me = p.players[0].character;
    me.spells.castSpell(p.world.worldData.spells.spell(41_004), SpellTargets(TargetFlags.self, 0), Yes.triggered, 0);
    p.waitUntil(() => p.mobs(21_838).length == 1, 2, "Terokk called");
    auto boss = p.mobs(21_838)[0];
    assert(boss.ai.behaviourName == "boss_terokk", "Terokk has his database script");
    p.waitUntil(() => p.heard(21_639), 4, "his words as he comes");
    p.waitUntil(() => boss.ai.inCombat, 10, "he fights in nine seconds");
    auto calledAces() { return p.mobs(23_377).filter!(ace => ace.summon.summoner == boss.guid).array; }
    assert(!calledAces().length, "Terokk calls his own Aces only after losing half his health");
    downTo(p, boss, 49);
    p.waitUntil(() => calledAces().length == 3, 2, "three Skyguard Aces at half");
    // (their leader's words, a zone yell from 460 yards off, are heard by range in the open world)
    p.waitUntil(() => p.sawCast(40_721), 15, "Shadow Bolt Volley");
    auto leader = calledAces()[0];
    p.waitUntil(() => leader.position.distanceSq(boss.position) < 120 * 120, 40,
        format!"the Aces above the shrine (at %s)"(leader.position));
    downTo(p, boss, 24);
    p.waitUntil(() => p.heard(24_020), 2, "his words at a quarter");
    assert(p.heard(24_021), "the Aces' leader's call to the flames");
    p.waitUntil(() => boss.auras.find(40_733) !is null, 3, "Divine Shield");
    p.waitUntil(() => p.mobs(23_277).length == 1, 2, "the flare's target");
    auto mark = p.mobs(23_277)[0];
    foreach (i; 0 .. p.players.length) // (the party draws him to the mark)
        p.move(i, Position(mark.position.x + i, mark.position.y, mark.position.z));
    p.waitUntil(() => p.sawCast(40_657), 17, "an Ace's Ancient Flames");
    p.waitUntil(() => boss.auras.find(40_733) is null, 12, "the flames take his shield away");
    p.waitUntil(() => p.heard(21_328), 2, "his rage");
    p.hit(boss, boss.values.health);
    p.waitUntil(() => !boss.alive, 3, "his death");
    assert(p.heard(21_437), "the Aces' words at his death");
}

private void dirtyLarry(WorldData d, ClientData c)
{
    auto p = party(d, c, Position(-1730, 5566, -39.8));
    giveQuest(p, 10_231);
    auto larry = p.mobs(19_720)[0];
    talk(p, larry);
    talk(p, larry, 0); // "Ezekiel said that you might have a certain book..."
    p.waitUntil(() => p.heard(17_353), 3, "his lesson in manners");
    p.waitUntil(() => p.heardWords(" cracks his knuckles."), 3, "the thugs' knuckles");
    p.waitUntil(() => p.heard(17_357), 12, "his count to three");
    p.waitUntil(() => larry.ai.inCombat, 3, "he fights");
    p.hit(larry, larry.values.health);
    p.tick();
    assert(larry.alive, "he gives up, alive");
    p.waitUntil(() => p.heard(17_361), 2, "his surrender");
    assert(questState(p, 10_231) == QuestState.complete, "the book's credit");
}

private void salsalabim(WorldData d, ClientData c)
{
    auto p = party(d, c, Position(-1775, 5126, -35.8));
    giveQuest(p, 10_004);
    auto sal = p.mobs(18_584)[0];
    talk(p, sal);
    talk(p, sal, 0); // "Altruis sent me. He said that you could help me."
    p.waitUntil(() => p.heard(15_551), 2, "his words");
    p.waitUntil(() => sal.ai.inCombat, 2, "he fights");
    downTo(p, sal, 30);
    p.tick();
    p.hit(sal, sal.values.maxHealth / 5);
    p.tick();
    assert(sal.alive, "he yields, alive");
    p.waitUntil(() => questState(p, 10_004) == QuestState.complete, 2, "the Lexicon's credit");
}

private void khadgarsServant(WorldData d, ClientData c)
{
    import dmangos.world.creatures.creature : TempSpawnType;

    auto p = party(d, c, Position(-1857, 5418, -10.4));
    giveQuest(p, 10_211);
    auto servant = p.world.summonCreature(p.map, 19_685, Position(-1858, 5416, -10.4, 0), TempSpawnType.manual, 0,
        p.players[0].character.state.guid);
    assert(servant !is null, "the servant");
    p.waitUntil(() => p.heard(17_266), 3, "Khadgar's words");
    p.waitUntil(() => p.heard(17_239), 4, "its own");
    foreach (second; 0 .. 900)
    {
        foreach (i; 0 .. p.players.length)
            p.move(i, Position(servant.position.x + 1, servant.position.y + i, servant.position.z));
        foreach (t; 0 .. 10)
            p.tick();
        if (questState(p, 10_211) == QuestState.complete)
            break;
    }
    assert(p.heard(17_240), "the first stop's tale");
    assert(p.heard(17_242), "the Lower City's");
    assert(p.heard(17_281), "its welcome at A'dal");
    assert(questState(p, 10_211) == QuestState.complete, "the tour's credit");
}

void checkOutlandRest(WorldData d, ClientData c)
{
    kazzak(d, c);
    doomwalker(d, c);
    terokk(d, c);
    dirtyLarry(d, c);
    salsalabim(d, c);
    khadgarsServant(d, c);
}

version (ClientWotlk) version (unittest) unittest
{
    import dmangos.world.tests.realspelltests : RealWorld, haveRealData;

    if (!haveRealData())
        return;
    auto visit = RealWorld.make();
    auto data = visit.context.worldData;
    auto client = visit.context.editClientData;
    kazzak(data, client);
    doomwalker(data, client);
    terokk(data, client);
}
