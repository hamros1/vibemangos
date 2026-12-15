/// Brewfest's rams and the spells that needed the engine's help, on build 8606 and the imported world: a rented ram's
/// paces by its reins (a player's periodic dummies ticking to their scripts), its fatigue and its exhaustion; a barking
/// place's call; the relay race's ram lasting longer; the festive mount; a smith's Forget
/// (`SPELL_EFFECT_UNLEARN_SPECIALIZATION`); a brewmaster's haze worn off; an illusion struck; the Nether Vapor's
/// lightning (a creature's own periodic dummy); the Stormcrow Amulet's flight.
module dmangos.world.tests.realrules_hooksA;
version (ClientTbc):

import std.format : format;
import dmangos.world.creatures.creature : Creature, TempSpawnType;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.objects.movement : Position;
import dmangos.world.tests.encountertestparty : Party;

private Party party(WorldData d, ClientData c, uint map, Position at)
{
    auto p = new Party(d, c, map, at);
    p.keepAtFullHealth = p.lastingHealth = true;
    return p;
}

private Creature summon(Party p, uint entry, Position at)
{
    auto one = p.world.summonCreature(p.map, entry, at, TempSpawnType.manual, 0, 0);
    assert(one !is null, format!"creature %s summoned"(entry));
    p.tick();
    return one;
}

/// The first player casts `spell` at itself (triggered), and a moment passes.
private void selfCast(Party p, uint spell)
{
    auto me = p.players[0].character;
    me.spells.castTriggeredAt(spell, me.state.guid);
    p.tick();
}

/// Its stacks of `spell`'s aura; 0 if none.
private uint stacks(Party p, uint spell)
{
    auto aura = p.players[0].character.state.auras.find(spell);
    return aura is null ? 0 : aura.stacks;
}

/// A rented ram: its own pace; the reins five times, a canter and fatigue each second; the stacks running out, a
/// trot and its own pace again; at its hundred and first stack of fatigue, exhausted.
private void ramRace(WorldData d, ClientData c)
{
    enum uint rental = 43_883, giddyUp = 42_924, neutral = 43_310, trot = 42_992, canter = 42_993, fatigue = 43_052,
        exhausted = 43_332;
    auto p = party(d, c, 0, Position(-8835, 615, 93));
    auto me = p.players[0].character;
    selfCast(p, rental);
    p.waitUntil(() => stacks(p, neutral) > 0, 2, "the ram at its own pace (Ram Level - Neutral)");
    foreach (use; 0 .. 5)
        selfCast(p, giddyUp);
    assert(stacks(p, giddyUp) == 5, format!"five stacks of the reins: %s"(stacks(p, giddyUp)));
    assert(stacks(p, canter) > 0 && stacks(p, neutral) == 0, "a canter at five stacks");
    p.waitUntil(() => stacks(p, fatigue) >= 2, 3, "a stack of fatigue each second at a canter");
    p.waitUntil(() => stacks(p, trot) > 0, 6, "a trot as the stacks run out (one each two seconds)");
    p.waitUntil(() => stacks(p, giddyUp) == 0 && stacks(p, neutral) > 0, 10, "its own pace with the reins slack");
    p.waitUntil(() => stacks(p, fatigue) == 0, 6, "its fatigue shed at its own pace (four stacks each two seconds)");
    selfCast(p, fatigue);
    assert(stacks(p, fatigue) == 1 && stacks(p, exhausted) == 0, "a stack of fatigue");
    me.state.auras.find(fatigue).stacks = 100;
    selfCast(p, fatigue);
    p.waitUntil(() => stacks(p, exhausted) > 0, 2, "exhausted at the hundred and first stack");
    assert(stacks(p, canter) == 0, "no canter exhausted");
}

/// On a rented ram and "Bark for the Barleybrews!", a barking place's credit: the player calls one of its lines.
private void barking(WorldData d, ClientData c)
{
    import dmangos.world.character.quests : QuestState;

    auto p = party(d, c, 0, Position(-8835, 615, 93));
    auto me = p.players[0].character;
    const q = p.world.worldData.quests.quest(11_293);
    assert(q !is null, "Bark for the Barleybrews!");
    me.quests.add(*q);
    assert(me.state.questStatus[11_293].status == QuestState.incomplete);
    selfCast(p, 43_883);
    selfCast(p, 43_259); // Brewfest - Barker Bunny 1
    p.waitUntil(() => p.heard(22_134) || p.heard(23_464) || p.heard(23_465) || p.heard(23_466), 2,
        "the player's call for the Barleybrews");
}

/// The relay race's work ram thirty seconds longer (43755); the festive mount for a mounted player (49357).
private void relayAndHops(WorldData d, ClientData c)
{
    auto p = party(d, c, 0, Position(-8835, 615, 93));
    auto me = p.players[0].character;
    selfCast(p, 43_880); // Ramstein's Swift Work Ram
    auto ram = me.state.auras.find(43_880);
    assert(ram !is null, "the work ram");
    const before = ram.duration;
    selfCast(p, 43_755);
    assert(ram.duration > before + 29_000, format!"thirty seconds more: %s, %s"(before, ram.duration));
    me = p.players[1].character; // (on no ram)
    me.spells.castTriggeredAt(23_228, me.state.guid); // Swift White Steed (a swift mount)
    assert(me.state.auras.find(23_228) !is null, "mounted");
    p.tick();
    me.spells.castTriggeredAt(49_357, me.state.guid); // Brewfest Mount Transformation
    p.tick();
    assert(me.state.auras.find(23_228) is null, "off the steed");
    assert(me.state.auras.find(43_900) !is null, "a human on a Swift Brewfest Ram");
}

/// An armorsmith's Forget (36435): the specialization gone, and the plans a trainer teaches only an armorsmith.
private void forget(WorldData d, ClientData c)
{
    auto p = party(d, c, 0, Position(-8835, 615, 93));
    auto me = p.players[0].character;
    foreach (spell; [9788u, 36_122, 34_534, 2660])
        me.spellbook.learn(spell);
    assert(me.state.knowsSpell(9788) && me.state.knowsSpell(36_122));
    selfCast(p, 36_435);
    assert(!me.state.knowsSpell(9788), "Armorsmith forgotten");
    assert(!me.state.knowsSpell(36_122) && !me.state.knowsSpell(34_534), "its plans forgotten");
    assert(me.state.knowsSpell(2660), "a plain smith's recipe kept (Rough Sharpening Stone)");
}

/// A Bloodmaul Brewmaster's Drunken Haze (37591): drunk by it, sober again as it wears off.
private void drunkenHaze(WorldData d, ClientData c)
{
    import dmangos.world.creatures.eventai : castTriggered, castForceCast;

    auto p = party(d, c, 530, Position(2860, 6000, 1.5));
    auto me = p.players[0].character;
    auto brewmaster = summon(p, 19_957, Position(2862, 6000, 1.5, 0));
    const sober = me.state.drunk;
    assert(brewmaster.ai.castSpell(p.world.worldData.spells.spell(37_591), me.state.guid,
        castTriggered | castForceCast), "the haze cast");
    p.waitUntil(() => me.state.auras.find(37_591) !is null, 2, "the haze on the player");
    assert(me.state.drunk > sober, "drunk");
    me.auras.removeAura(me.state.auras.find(37_591));
    p.tick();
    assert(me.state.drunk <= sober, format!"sober again: %s, was %s"(me.state.drunk, sober));
}

/// An Illusory Wraith (its Illusion Passive on spawn) struck: it fades.
private void illusion(WorldData d, ClientData c)
{
    auto p = party(d, c, 0, Position(-8835, 615, 93));
    auto wraith = summon(p, 11_027, Position(-8830, 615, 93, 0));
    p.waitUntil(() => wraith.auras.find(7131) !is null, 2, "its Illusion Passive");
    p.hit(wraith, 1);
    p.waitUntil(() => p.mobs(11_027).length == 0, 3, "struck, it fades");
}

/// A Nether Vapor's own Nether Vapor Lightning ticks each half second (a creature's periodic dummy).
private void netherVapor(WorldData d, ClientData c)
{
    auto p = party(d, c, 530, Position(2860, 6000, 1.5));
    auto vapor = summon(p, 21_002, Position(2862, 6000, 1.5, 0));
    p.waitUntil(() => vapor.auras.find(45_960) !is null, 2, "its lightning's aura");
    const aura = vapor.auras.find(45_960);
    p.waitUntil(() => aura.ticked[0] >= 3, 3, "its lightning's ticks");
}

/// The Stormcrow Amulet by Ysiel Windsinger: the player unseen as the flight begins, a crow after; her first whisper.
private void stormcrow(WorldData d, ClientData c)
{
    auto p = party(d, c, 530, Position(-140, 5530, 31.2));
    auto me = p.players[0].character;
    p.tick();
    me.spells.castTriggeredAt(31_606, me.state.guid);
    assert(me.state.values.displayId == 17_657, "unseen as it begins");
    p.waitUntil(() => me.state.values.displayId == 17_447, 2, "a crow after");
    p.waitUntil(() => p.heard(14_706), 30, "Ysiel's first whisper on the way");
}

void checkHooksA(WorldData d, ClientData c)
{
    import core.exception : AssertError;
    import std.stdio : stderr;

    bool passed = true;
    foreach (check; [&ramRace, &barking, &relayAndHops, &forget, &drunkenHaze, &illusion, &netherVapor, &stormcrow])
        try
            check(d, c);
        catch (AssertError e)
        {
            stderr.writeln(e);
            passed = false;
        }
    assert(passed, "2.4.3 Brewfest rams' and engine hooks' assertions failed");
}
