/// The Headless Horseman in the Scarlet Monastery's Graveyard on build 8606 and the imported world: called at the
/// Loosely Turned Soil (the quest's end script), his flight and landing, his head thrown and back three times (his
/// stages: Conflagration, the Pulsing Pumpkins sprouting), the head's death his, his last words and loot.
module dmangos.world.tests.realrules_horseman;
version (ClientTbc):

import std.format : format;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.objects.movement : Position;
import dmangos.world.tests.encountertestparty : Party;

private enum uint horseman = 23_682, head = 23_775;

private Creature one(Party p, uint entry)
{
    auto all = p.mobs(entry);
    assert(all.length == 1, format!"%s of %s"(all.length, entry));
    return all[0];
}

private bool has(Creature c, uint aura) { return c.auras.find(aura) !is null; }

/// His body beaten: his head thrown, the body unhorsed; the head struck to `below` percent: back on him.
private Creature throwAndStrike(Party p, Creature rider, uint below, string what)
{
    p.hit(rider, rider.values.health);
    assert(rider.alive && rider.has(42_403), what ~ ": unhorsed, alive");
    p.waitUntil(() => p.mobs(head).length == 1 && !(p.one(head).values.unitFlags & 0x0200_0000), 3,
        what ~ ": his head thrown");
    auto h = p.one(head);
    p.waitUntil(() => h.has(44_241), 3, what ~ ": the head's look");
    p.hit(h, h.values.health - h.values.maxHealth * below / 100);
    p.tick();
    return h;
}

private void horsemanFight(WorldData d, ClientData c)
{
    import dmangos.world.creatures.dbscripts : DbScriptType;
    import dmangos.world.objects.gameobject : GameObject;

    auto p = new Party(d, c, 189, Position(1770, 1352, 18.5));
    p.keepAtFullHealth = p.lastingHealth = true;
    p.world.calendar.gameEvents.start(12, on: true); // Hallow's End: the shrine and the soil
    p.waitUntil(() => p.hasObject(186_314), 15, "the Loosely Turned Soil");
    ulong soil;
    foreach (o; p.map.objectsNear(Position(1765, 1347, 17.5), 20))
        if (auto go = cast(GameObject) o)
            if (go.spawn.entry == 186_314)
                soil = go.guid;
    const caller = p.players[0].character.state.guid;
    assert(p.world.startScript(DbScriptType.questEnd, 11_405, p.map, soil, caller), "the quest's end script");
    p.waitUntil(() => p.heard(22_695) /* "Horseman rise..." */, 3, "the rhyme");
    p.waitUntil(() => p.mobs(horseman).length == 1, 12, "the Horseman called");
    auto rider = p.one(horseman);
    p.waitUntil(() => p.heard(22_261) /* "It is over, your search is done. ..." */, 5, "his entrance");
    p.waitUntil(() => rider.ai.inCombat, 60, "his landing and his attack");
    assert(!(rider.values.unitFlags & 0x100), "landed, he may be struck");
    foreach (player; p.players) // the whole party on him (Conflagration seeks one he does not fight)
        rider.ai.attackedBy(p.map.unit(player.character.state.guid));

    // His first stage: Cleave; his head thrown, struck below two thirds, back on him.
    p.waitUntil(() => p.sawCast(42_587), 8, "Horseman's Cleave");
    throwAndStrike(p, rider, 60, "first");
    assert(p.heard(22_415) /* "Get over here, you idiot!" */, "the head's words");
    p.waitUntil(() => p.heard(22_271) /* "Here's my rider, fit and pure! ..." */, 3, "first: joined");
    assert(rider.has(42_548) && !rider.has(42_403), "his second stage, horsed");
    assert(rider.values.health == rider.values.maxHealth, format!"the head heals him: %s of %s, Heal Body cast %s"(
        rider.values.health, rider.values.maxHealth, p.sawCast(43_306)));
    p.waitUntil(() => p.sawCast(45_342), 30, "Conflagration");

    // Thrown again: Horseman's Whirlwind; the head below a third: his third stage, the pumpkins.
    throwAndStrike(p, rider, 30, "second");
    assert(rider.has(43_116) || p.sawCast(43_116), "Horseman's Whirlwind");
    p.waitUntil(() => rider.has(42_549), 3, "his third stage");
    p.waitUntil(() => p.mobs(23_694).length > 0, 12, "Pulsing Pumpkins sown about him");
    assert(p.heard(23_861) /* "Soldiers arise, stand and fight! ..." */, "his call to them");
    p.waitUntil(() => p.sawCast(42_285), 20, "a pumpkin sprouting into a fiend");

    // The third time the head can die, and he with it.
    auto h = throwAndStrike(p, rider, 20, "third");
    assert(h.alive && h.has(44_241), "the head loose in its third stage");
    p.hit(h, h.values.health);
    p.waitUntil(() => !rider.alive, 3, "the head dead: his rider too");
    p.waitUntil(() => p.heard(23_455) /* "This end have I reached before. ..." */, 3, "his last words");
    assert(rider.lootRecipient != 0, "his loot the party's");
    p.waitUntil(() => p.sawCast(43_344), 3, "the head's Rain of Treats");
}

void checkHorseman(WorldData d, ClientData c)
{
    horsemanFight(d, c);
}
