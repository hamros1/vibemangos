/// Normal and heroic Mechanar and Arcatraz bosses (Capacitus, Sepethrea, Dalliah, Soccothrates) on build 8606 and the
/// imported world.
module dmangos.world.tests.realrules_dungeons1;
version (ClientTbc):

import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.objects.movement : Position;
import dmangos.world.tests.encountertestparty : Party, checkBosses;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.combat.unit : Blow, dealDamage;

private enum uint mechanar = 554, arcatraz = 552, shatteredHalls = 540;

/// The boss `entry`, which all three strike.
private Creature pull(Party p, uint entry)
{
    p.keepAtFullHealth = p.lastingHealth = true;
    auto boss = p.mobs(entry)[0];
    p.hit(boss, 100);
    foreach (s; p.players[1 .. $])
        dealDamage(p.map.unit(s.character.state.guid), p.map.unitOf(boss), 1, Blow.spell());
    return boss;
}

private size_t casts(Party p, const(uint)[] spells...)
{
    size_t n;
    foreach (spell; spells)
        n += p.log.casts.get(spell, 0);
    return n;
}

private void capacitus(WorldData d, ClientData c, bool heroic)
{
    auto p = new Party(d, c, mechanar, Position(200, 15, -2.2), heroic);
    pull(p, 19219);
    p.waitUntil(() => p.heard(19952), 3, "his words at the pull");
    p.waitUntil(() => p.mobs(20405).length > 0, heroic ? 13 : 7, "a Nether Charge");
    p.waitUntil(() => casts(p, 35151) > 0, 12, "a charge's pulse ten seconds on");
    p.waitUntil(() => casts(p, 35152) > 0, 8, "a charge's Nether Detonation");
    if (heroic) // (his heroic spell list has Polarity Shift in place of the shields)
        p.waitUntil(() => casts(p, 39096) > 0, 25, "Polarity Shift");
    else
    {
        p.waitUntil(() => casts(p, 35158, 35159) > 0, 25, "a reflective shield");
        p.waitUntil(() => p.heard(19955) || p.heard(19956), 2, "his words with a shield");
    }
}

private void sepethrea(WorldData d, ClientData c, bool heroic)
{
    auto p = new Party(d, c, mechanar, Position(315, 12, 27.8), heroic);
    pull(p, 19221);
    p.waitUntil(() => p.heard(19959), 3, "her words at the pull");
    p.waitUntil(() => p.mobs(20481).length > 0, 5, "her Raging Flames");
    p.waitUntil(() => casts(p, 35250) > 0, 30, "Dragon's Breath");
}

private void dalliah(WorldData d, ClientData c, bool heroic)
{
    auto p = new Party(d, c, arcatraz, Position(137, 120, 22.5), heroic);
    auto boss = pull(p, 20885);
    p.waitUntil(() => p.heard(19978), 3, "her words at the pull");
    p.waitUntil(() => casts(p, 36142) > 0, 30, "Whirlwind");
    assert(p.heard(19983) || p.heard(19982), "her words with Whirlwind");
    p.waitUntil(() => casts(p, 36144, 39013) > 0, 15, "her Heal after Whirlwind");
    p.hit(boss, boss.values.health - boss.values.maxHealth * 30 / 100);
    p.hit(boss, boss.values.maxHealth * 6 / 100);
    p.waitUntil(() => p.heard(19975) || p.heard(19974) || p.heard(19976), 2, "Soccothrates's taunt below 25%");
}

private void soccothrates(WorldData d, ClientData c, bool heroic)
{
    auto p = new Party(d, c, arcatraz, Position(110, 60, 22.5), heroic);
    p.move(0, Position(110, 140, 22.5));
    p.waitUntil(() => p.heard(20051), 3, "his greeting as a player comes within 75 yards");
    p.waitUntil(() => p.heard(20055), 5, "Dalliah's answer");
    p.waitUntil(() => p.heard(20054), 20, "the quarrel's end");
    auto boss = pull(p, 20886);
    p.waitUntil(() => p.heard(19967), 3, "his words at the pull");
    p.waitUntil(() => casts(p, 36512) > 0, 40, "Knock Away");
    p.waitUntil(() => casts(p, 36038) > 0, 4, "Charge Targeting two seconds on");
    assert(p.heard(19971) || p.heard(19972), "his words with the mark");
    p.waitUntil(() => casts(p, 35754) > 0, 4, "his Charge");
    p.waitUntil(() => casts(p, 35769) > 0, 4, "the felfires lit");
    assert(boss.alive);
}

/// The Shattered Halls' gauntlet: the scout's alarm and run, Porung's words, the zealots running in.
private void gauntlet(WorldData d, ClientData c, bool heroic)
{
    auto p = new Party(d, c, shatteredHalls, Position(300, 315, 2.0), heroic);
    p.keepAtFullHealth = p.lastingHealth = true;
    p.waitUntil(() => p.heard(14309), 3, "the scout's alarm as players come within 50 yards");
    p.waitUntil(() => p.mobs(17693).length == 0, 40, "the scout gone at the hall's end");
    p.move(0, Position(470, 315, 2.0)); // (Porung's yells heard where he is seen)
    p.waitUntil(() => p.heard(14310), 3, "Porung's archers form ranks");
    const before = p.mobs(17462).length;
    p.waitUntil(() => p.mobs(17462).length >= before + 2, 25, "a pair of zealots ten seconds after the words");
}

void checkDungeons1(WorldData d, ClientData c)
{
    checkBosses(d, c, &capacitus, &sepethrea, &dalliah, &soccothrates, &gauntlet);
}
