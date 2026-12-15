/// Normal and heroic Botanica on build 8606 and the imported world.
module dmangos.world.tests.realrules_botanica;
version (ClientTbc):

import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.objects.movement : Position;
import dmangos.world.tests.encountertestparty : Party, checkBosses;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.combat.unit : Blow, dealDamage;

private enum uint botanica = 553;

/// A party of three at `at` by the boss `entry`, which all three strike.
private Creature pull(Party p, uint entry)
{
    p.keepAtFullHealth = p.lastingHealth = true;
    auto boss = p.mobs(entry)[0];
    p.hit(boss, 100);
    foreach (s; p.players[1 .. $])
        dealDamage(p.map.unit(s.character.state.guid), p.map.unitOf(boss), 1, Blow.spell());
    return boss;
}

private size_t alive(Party p, const(uint)[] entries...)
{
    size_t count;
    foreach (entry; entries)
        foreach (one; p.mobs(entry))
            count += one.alive;
    return count;
}

private void freywinn(WorldData d, ClientData c, bool heroic)
{
    auto p = new Party(d, c, botanica, Position(110, 445, -4.9), heroic);
    auto boss = pull(p, 17975);
    p.waitUntil(() => p.heard(19944), 3, "his words at the pull");
    static immutable uint[4] seedlings = [19958, 19969, 19962, 19964];
    p.waitUntil(() => alive(p, seedlings) > 0, 8, "a seedling");
    p.waitUntil(() => alive(p, seedlings) >= 3, 16, "a seedling about every five seconds");
    assert(alive(p, seedlings) <= 4, "one seedling at a time");
    p.waitUntil(() => boss.auras.find(34551) !is null, 25, "Tree Form");
    p.waitUntil(() => alive(p, 19953) == 3, 3, "three Frayer Protectors");
    p.waitUntil(() => p.log.casts.get(34550, 0) > 0, 4, "Tranquility");
    foreach (one; p.mobs(19953))
        p.hit(one, one.values.health);
    p.waitUntil(() => boss.auras.find(34551) is null, 4, "his Tree Form ends as the three die");
    const before = p.log.casts.get(34759, 0) + p.log.casts.get(34761, 0) + p.log.casts.get(34762, 0)
        + p.log.casts.get(34763, 0);
    p.waitUntil(() => p.log.casts.get(34759, 0) + p.log.casts.get(34761, 0) + p.log.casts.get(34762, 0)
        + p.log.casts.get(34763, 0) > before, 8, "his seedlings again");
}

private void thorngrin(WorldData d, ClientData c, bool heroic)
{
    auto p = new Party(d, c, botanica, Position(5, 520, -15.1), heroic);
    p.move(0, Position(5, 560, -15.1)); // (into his sight)
    p.waitUntil(() => p.heard(16961), 3, "his greeting as a player comes in sight");
    auto boss = pull(p, 17978);
    p.waitUntil(() => p.heard(20012), 3, "his words at the pull");
    p.waitUntil(() => p.log.casts.get(heroic ? 39131 : 34659, 0) > 0, 14, "Hellfire");
    p.waitUntil(() => p.log.casts.get(34661, 0) > 0, 14, "Sacrifice");
    assert(p.heard(20015), "his words with Sacrifice");
    p.hit(boss, boss.values.health - boss.values.maxHealth * 45 / 100);
    p.waitUntil(() => p.heard(20016), 2, "his words at half");
}

private void laj(WorldData d, ClientData c, bool heroic)
{
    auto p = new Party(d, c, botanica, Position(-195, 391, -11.2), heroic);
    auto boss = pull(p, 17980);
    p.waitUntil(() => p.log.casts.get(34673, 0) > 0, 28, "Teleport Self");
    p.waitUntil(() => alive(p, 19919, 19920) == 2, 6, "a thorn at each place");
    assert(p.heardWords(" emits a strange noise."), "his emote with his thorns");
    p.waitUntil(() => boss.scriptSchoolImmune != 0, 45, "a colour grants its school immunity");
}

private void warpSplinter(WorldData d, ClientData c, bool heroic)
{
    auto p = new Party(d, c, botanica, Position(55, 392, -27.9), heroic);
    pull(p, 17977);
    p.waitUntil(() => p.heard(20024), 3, "his words at the pull");
    p.waitUntil(() => alive(p, 19949) == 6, 37, "six saplings");
    assert(p.heard(18376) || p.heard(20022), "his words with the saplings");
    p.waitUntil(() => p.log.casts.get(34742, 0) > 0, 27, "Ancestral Life");
    p.waitUntil(() => alive(p, 19949) == 0, 6, "the drained saplings gone");
}

private void entrance(WorldData d, ClientData c)
{
    auto p = new Party(d, c, botanica, Position(0, 79, -5.54));
    p.tick();
    Creature guard;
    foreach (one; p.mobs(17993))
        if (one.spawn.guid == 5530006)
            guard = one;
    assert(guard !is null && guard.ai.behaviourName == "npc_botanica_bloodwarder");
    const home = guard.position;
    foreach (_; 0 .. 20)
        p.tick();
    assert(guard.position.distanceSq(home) < 1, "the Bloodwarder waits for the party");
    p.move(0, Position(0, 89, -5.54));
    p.waitUntil(() => guard.position.y <= 133, 18, "the first Bloodwarder moves to its post");
}

void checkBotanica(WorldData d, ClientData c)
{
    entrance(d, c);
    checkBosses(d, c, &freywinn, &thorngrin, &laj, &warpSplinter);
}
