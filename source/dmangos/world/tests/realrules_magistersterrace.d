/// Normal and heroic Magisters' Terrace on build 8606 and the imported world.
module dmangos.world.tests.realrules_magistersterrace;
version (ClientTbc):

import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.objects.movement : Position;
import dmangos.world.tests.encountertestparty : Party, checkBosses;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.combat.unit : Blow, dealDamage;
import dmangos.scripting.api : EncounterState, EntityRef;
import dmangos.content.magistersterrace : MagistersEncounter, MagistersQuestion;

private enum uint magistersTerrace = 585;

private Party party(WorldData d, ClientData c, Position at, bool heroic)
{
    auto p = new Party(d, c, magistersTerrace, at, heroic);
    p.keepAtFullHealth = p.lastingHealth = true;
    return p;
}

/// All three strike the boss `entry`.
private Creature pull(Party p, uint entry)
{
    auto boss = p.mobs(entry)[0];
    p.hit(boss, 100);
    foreach (s; p.players[1 .. $])
        dealDamage(p.map.unit(s.character.state.guid), p.map.unitOf(boss), 1, Blow.spell());
    return boss;
}

private EncounterState state(Party p, MagistersEncounter f)
{
    return cast(EncounterState) p.world.askDungeon(p.map.instanceId, EntityRef.init, MagistersQuestion.fight + f);
}

private size_t alive(Party p, uint entry)
{
    size_t count;
    foreach (one; p.mobs(entry))
        count += one.alive;
    return count;
}

/// Down to `percent` of its health.
private void downTo(Party p, Creature c, uint percent)
{
    const target = c.values.maxHealth * percent / 100;
    if (c.values.health > target)
        p.hit(c, c.values.health - target);
}

private void selin(WorldData d, ClientData c, bool heroic)
{
    auto p = party(d, c, Position(232, 0, 1.0), heroic);
    assert(alive(p, 24722) == 5, "his five crystals");
    auto boss = pull(p, 24723);
    p.waitUntil(() => p.heard(25423), 3, "his words at the pull");
    assert(state(p, MagistersEncounter.selin) == EncounterState.inProgress, "his fight under way");
    p.waitUntil(() => p.heard(25424) || p.heard(25426), 27, "his words as he runs to a crystal");
    p.waitUntil(() => boss.auras.find(44320) !is null, 15, "a crystal's Mana Rage into him");
    p.waitUntil(() => boss.auras.find(44320) is null, 12, "Mana Rage's end");
    p.waitUntil(() => p.heard(25425), 2, "his words, empowered");
    p.waitUntil(() => alive(p, 24722) == 4, 3, "the spent crystal dead");
    p.hit(boss, boss.values.health);
    p.waitUntil(() => !boss.alive, 3, "his death");
    p.tick();
    assert(state(p, MagistersEncounter.selin) == EncounterState.done, "his fight won");
    p.waitUntil(() => alive(p, 24722) == 0, 3, "his crystals die with him");
}

private void vexallus(WorldData d, ClientData c, bool heroic)
{
    auto p = party(d, c, Position(231, -228, -6.3), heroic);
    auto boss = pull(p, 24744);
    p.waitUntil(() => p.heard(25623), 3, "his words at the pull");
    downTo(p, boss, 84);
    p.waitUntil(() => alive(p, 24745) == (heroic ? 2 : 1), 3, "Pure Energy at 85%");
    assert(p.heard(25626), "his words with it");
    auto spark = p.mobs(24745)[0];
    p.hit(spark, spark.values.health);
    auto slayer = p.players[0].character.state;
    p.waitUntil(() => slayer.auras.find(44335) !is null, 2, "Energy Feedback on its slayer");
    p.waitUntil(() => !spark.alive || p.mobs(24745).length < (heroic ? 2 : 1), 7, "the spent energy gone");
    downTo(p, boss, 19);
    p.waitUntil(() => boss.auras.find(44352) !is null, 3, "Overload at 20%");
    p.hit(boss, boss.values.health);
    p.waitUntil(() => !boss.alive, 3, "his death");
    p.waitUntil(() => slayer.auras.find(44335) is null, 3, "his death clears the feedback");
}

private void delrissa(WorldData d, ClientData c, bool heroic)
{
    auto p = party(d, c, Position(127, 30, -19.9), heroic);
    static immutable uint[8] companions = [24557, 24558, 24554, 24561, 24559, 24555, 24553, 24556];
    size_t side()
    {
        size_t count;
        foreach (entry; companions)
            count += alive(p, entry);
        return count;
    }
    p.waitUntil(() => side() == 4, 2, "four companions at her side");
    auto boss = pull(p, 24560);
    p.waitUntil(() => p.heard(26471), 3, "her words at the pull");
    p.hit(boss, boss.values.health);
    p.tick();
    assert(boss.alive && boss.auras.find(29266) !is null, "she feigns death while her companions live");
    foreach (entry; companions)
        foreach (one; p.mobs(entry))
            if (one.alive)
            {
                p.hit(one, one.values.health);
                p.tick();
            }
    p.waitUntil(() => !boss.alive, 3, "her death with her last companion's");
    assert(p.heard(25431), "her last words");
    p.tick();
    assert(state(p, MagistersEncounter.delrissa) == EncounterState.done, "her fight won");
}

private void kaelthas(WorldData d, ClientData c, bool heroic)
{
    auto p = party(d, c, Position(148, 260, -16.6), heroic);
    p.move(0, Position(148, 222, -16.6)); // (in his sight)
    p.waitUntil(() => p.heard(25386), 8, "his first words as a player comes near");
    p.waitUntil(() => p.heard(25387), 22, "his second words");
    foreach (_; 0 .. 170) // (his words' end, 15.5 seconds on)
        p.tick();
    auto boss = pull(p, 24664);
    p.waitUntil(() => alive(p, 24674) > 0, 12, "a Phoenix");
    downTo(p, boss, 49);
    p.waitUntil(() => p.log.casts.get(44224, 0) > 0, 6, "Gravity Lapse at half");
    p.waitUntil(() => p.players[0].character.state.auras.find(44227) !is null, 3, "the players flying");
    p.waitUntil(() => alive(p, 24708) == 3, 6, "three Arcane Spheres");
    p.hit(boss, boss.values.health);
    p.waitUntil(() => p.heard(25393), 2, "his last words");
    p.waitUntil(() => !boss.alive, 12, "his death after his last words");
    p.tick();
    assert(state(p, MagistersEncounter.kaelthas) == EncounterState.done, "his fight won");
}

void checkMagistersTerrace(WorldData d, ClientData c)
{
    checkBosses(d, c, &selin, &vexallus, &delrissa, &kaelthas);
}
