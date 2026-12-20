/// Serpentshrine Cavern's encounters on the 2.4.3 Spell.dbc and imported world, with in-memory characters.
module dmangos.world.tests.realrules_serpentshrine;

version (ClientTbc):

import dmangos.world.tests.encountertestparty : Party;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.scripting.api : EncounterState, EntityRef;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.objects.gameobject : GameObject;
import dmangos.world.objects.movement : Position;

private enum uint serpentshrine = 548;

/// Each of the party strikes `boss` for `damage`, so all three are on its threat list.
private void allHit(Party party, Creature boss, uint damage)
{
    import dmangos.world.combat.unit : Blow, dealDamage;

    foreach (p; party.players)
        dealDamage(party.map.unit(p.character.state.guid), party.map.unitOf(boss), damage, Blow.spell());
}

/// Out of combat, Hydross summons an elemental that walks through purification and despawns at the end of its route.
private void hydrossElementals(WorldData data, ClientData client)
{
    enum uint tainted = 21_253, purified = 21_260, summon = 36_459, purify = 36_461;
    auto party = new Party(data, client, serpentshrine, Position(-270, -380, -0.75f));
    party.keepAtFullHealth = party.lastingHealth = true;
    auto boss = party.mobs(21_216)[0];
    party.waitUntil(() => party.mobs(tainted).length == 1, 23, "Hydross summons his first out-of-combat elemental");
    const first = party.mobs(tainted)[0].guid;
    party.waitUntil(() {
        const elemental = party.map.creatureAt(first);
        return elemental !is null && elemental.template_.entry == purified;
    }, 120, "the first elemental reaches Hydross and is purified");
    assert(party.sawCast(purify) && !boss.ai.inCombat);
    party.waitUntil(() => party.map.creatureAt(first) is null, 120, "the purified elemental leaves at the route's end");

    allHit(party, boss, 1);
    const summoned = party.log.casts.get(summon, 0);
    foreach (_; 0 .. 220)
        party.tick();
    assert(boss.ai.inCombat && party.log.casts.get(summon, 0) == summoned,
        "no pre-pull elemental summons in combat");
}

/// Hydross: his helpers' beams out of a fight; pure, Water Tomb and the first Mark of Hydross; drawn out of the
/// Cleansing Field he is corrupted (the beams stop, four tainted spawns); back in it pure again (four pure spawns);
/// his death ends the fight.
private void hydross(WorldData data, ClientData client)
{
    import std.format : format;

    auto party = new Party(data, client, serpentshrine, Position(-232, -366, -0.7));
    party.keepAtFullHealth = party.lastingHealth = true;
    auto boss = party.mobs(21216)[0];
    assert(boss.ai.behaviourName == "boss_hydross_the_unstable");
    party.waitUntil(() => party.sawCast(38015), 7, "his helpers' Blue Beams out of a fight");
    party.waitUntil(() => party.map.unitOf(boss).hasAuraOf(37_935), 2,
        "Hydross receives Cleansing Field from the helper before the pull");
    allHit(party, boss, 1);
    party.waitUntil(() => party.heard(20231), 3, "his aggro line");
    party.waitUntil(() => party.sawCast(38235), 9, "Water Tomb");
    party.waitUntil(() => party.sawCast(38215), 9, "the first Mark of Hydross at fifteen seconds");
    assert(!party.sawCast(37961), "pure while in the field");
    // Drawn out of the field (his victim, the first, walks away; he follows).
    const home = boss.ai.hostLocation();
    foreach (i; 0 .. 3)
        party.move(i, Position(home.x + 40, home.y + 5 * i, home.z, 0));
    party.waitUntil(() => party.sawCast(37961) && party.heard(19606), 15, "out of the field, corrupted");
    party.waitUntil(() => party.mobs(22036).length == 4, 2, "four tainted spawns");
    party.waitUntil(() => party.sawCast(38246), 9, "Vile Sludge");
    foreach (spawn; party.mobs(22036))
        party.hit(spawn, spawn.values.health);
    foreach (i; 0 .. 3)
        party.move(i, Position(home.x + 2, home.y + i, home.z, 0));
    party.waitUntil(() => party.heard(19607), 15, "back in the field, pure again");
    party.waitUntil(() => party.mobs(22035).length == 4, 2, "four pure spawns");
    foreach (spawn; party.mobs(22035))
        party.hit(spawn, spawn.values.health);
    party.hit(boss, boss.values.health);
    party.waitUntil(() => party.heard(20238) || party.heard(20239), 3, "his death line");
    party.tick();
    const state = party.world.askDungeon(party.map.instanceId, EntityRef.init, 21216);
    assert(state == EncounterState.done, format("the fight is won, not %s", state));
}

/// A cast already under way delays either form change. Returning to the original side cancels a pending change.
private void hydrossFieldTiming(WorldData data, ClientData client)
{
    import dmangos.scripting.api : ActionResult, Location;

    enum uint field = 37_935, corruption = 37_961, longCast = 31_263, frost = 4, nature = 3;
    auto party = new Party(data, client, serpentshrine, Position(-232, -366, -0.7));
    party.keepAtFullHealth = party.lastingHealth = true;
    auto boss = party.mobs(21_216)[0];
    auto helper = party.mobs(21_934)[0];
    const center = helper.position;
    const inside = Location(center.x + 19, center.y, center.z, boss.position.orientation);
    const outside = Location(center.x + 21, center.y, center.z, boss.position.orientation);
    const tank = party.players[0].character.state.guid;
    bool inField() { return boss.auras.find(field, helper.guid) !is null; }
    bool corrupted() { return boss.auras.find(corruption) !is null; }
    void startCast()
    {
        assert(boss.ai.hostCast(longCast, EntityRef(tank), triggered: false) == ActionResult.ok);
        assert(boss.ai.hostCasting());
    }

    party.waitUntil(() => inField() && boss.fighter.damageSchool[0] == frost, 2,
        "Hydross begins in frost form with the helper's aura");
    boss.ai.hostCombatMovement(on: false);
    boss.ai.hostTeleport(inside);
    party.waitUntil(() => inField(), 2, "the native aura reaches nineteen yards");
    assert(helper.auras.find(field, helper.guid) !is null);
    foreach (p; party.players)
        assert(p.character.state.auras.find(field) is null, "the field does not affect the party");
    allHit(party, boss, 50);
    assert(boss.fighter.immune.toDamage(frost) && !boss.fighter.immune.toDamage(nature));

    startCast();
    boss.ai.hostTeleport(outside);
    party.waitUntil(() => !inField(), 1, "the native aura ends at twenty-one yards");
    assert(boss.ai.hostCasting() && !corrupted() && boss.ai.threatOf(tank) > 0);
    boss.ai.hostTeleport(inside);
    party.waitUntil(() => inField(), 1, "the native aura returns during the same cast");
    party.waitUntil(() => !boss.ai.hostCasting(), 6, "the first controlled cast finishes");
    party.tick();
    assert(!corrupted() && party.mobs(22_036).length == 0 && boss.ai.threatOf(tank) > 0);

    startCast();
    boss.ai.hostTeleport(outside);
    party.waitUntil(() => !inField(), 1, "the field leaves while Hydross is casting");
    assert(boss.ai.hostCasting() && !corrupted() && party.mobs(22_036).length == 0);
    party.waitUntil(() => corrupted(), 6, "Corruption follows the completed cast");
    assert(boss.ai.threatOf(tank) == 0 && party.mobs(22_036).length == 4);
    assert(boss.fighter.damageSchool[0] == nature && boss.fighter.immune.toDamage(nature)
        && !boss.fighter.immune.toDamage(frost));

    allHit(party, boss, 50);
    startCast();
    boss.ai.hostTeleport(inside);
    party.waitUntil(() => inField(), 1, "the field returns while Hydross is casting");
    assert(boss.ai.hostCasting() && corrupted() && boss.ai.threatOf(tank) > 0 && party.mobs(22_035).length == 0);
    party.waitUntil(() => !corrupted(), 6, "purification follows the completed cast");
    assert(boss.ai.threatOf(tank) == 0 && party.mobs(22_035).length == 4);
    assert(boss.fighter.damageSchool[0] == frost && boss.fighter.immune.toDamage(frost)
        && !boss.fighter.immune.toDamage(nature));
}

/// Morogrim Tidewalker: Tidal Wave; his Watery Graves (not his victim: two players sent, the emote); the Earthquake
/// and its twelve murlocs; under a quarter his globules, which burst on a player near; his death ends the fight.
private void morogrim(WorldData data, ClientData client)
{
    import std.format : format;

    auto party = new Party(data, client, serpentshrine, Position(362, -723, -14));
    party.keepAtFullHealth = party.lastingHealth = true;
    auto boss = party.mobs(21213)[0];
    assert(boss.ai.behaviourName == "boss_morogrim_tidewalker");
    allHit(party, boss, 1);
    party.waitUntil(() => party.heard(20931), 3, "his aggro line");
    party.waitUntil(() => party.sawCast(37730), 20, "Tidal Wave");
    party.waitUntil(() => party.heard(20701), 22, "the Watery Graves at thirty seconds");
    party.waitUntil(() => party.sawCast(37850) || party.sawCast(38023), 2, "two players sent to graves");
    party.waitUntil(() => party.sawCast(37764), 12, "the Earthquake at forty seconds");
    party.waitUntil(() => party.mobs(21920).length == 12, 3, "twelve murlocs");
    foreach (m; party.mobs(21920))
        party.hit(m, m.values.health);
    party.hit(boss, boss.values.health * 4 / 5);
    party.waitUntil(() => party.heard(20703), 3, "under a quarter, the globules");
    party.waitUntil(() => party.mobs(21913).length == 4, 2, "four globules");
    party.waitUntil(() => party.sawCast(37871), 30, "a globule bursts on a player");
    party.hit(boss, boss.values.health);
    party.waitUntil(() => party.heard(20940), 3, "his death line");
    party.tick();
    const state = party.world.askDungeon(party.map.instanceId, EntityRef.init, 21213);
    assert(state == EncounterState.done, format("the fight is won, not %s", state));
}

/// Karathress and his guards: Cataclysmic Bolt, Hurl Trident, a totem, Tidal Surge; under three quarters the
/// guards' Blessing of the Tides and his line; a guard's death his power on Karathress and its line; his death ends
/// the fight.
private void karathress(WorldData data, ClientData client)
{
    import std.format : format;

    auto party = new Party(data, client, serpentshrine, Position(445, -540, -7.5), heroic: false, level: 70,
        thirdClass: 8); // (a mage third)
    party.keepAtFullHealth = party.lastingHealth = true;
    party.move(1, Position(425, -556, -7.5)); // (apart: whomever he fights, two beyond Hurl Trident's five yards)
    party.move(2, Position(425, -524, -7.5));
    auto boss = party.mobs(21214)[0];
    assert(boss.ai.behaviourName == "boss_fathomlord_karathress");
    foreach (entry; [21214u, 21964, 21965, 21966])
        allHit(party, party.mobs(entry)[0], 1);
    party.waitUntil(() => party.heard(20000), 3, "his aggro line");
    party.waitUntil(() => party.sawCast(38374), 4, "Sharkkis's Hurl Trident");
    party.waitUntil(() => party.sawCast(38441), 9, "Cataclysmic Bolt");
    party.waitUntil(() => party.sawCast(38358), 21, "Caribdis's Tidal Surge");
    party.waitUntil(() => party.sawCast(38236) || party.sawCast(38304) || party.sawCast(38306), 12, "a totem");
    party.hit(boss, boss.values.health / 3);
    party.waitUntil(() => party.sawCast(38449) && party.heard(19854), 3, "the Blessing of the Tides");
    auto sharkkis = party.mobs(21966)[0];
    party.hit(sharkkis, sharkkis.values.health);
    party.waitUntil(() => party.sawCast(38455) && party.heard(19643), 3, "the Power of Sharkkis");
    foreach (entry; [21964u, 21965])
        party.hit(party.mobs(entry)[0], party.mobs(entry)[0].values.health);
    party.hit(boss, boss.values.health);
    party.waitUntil(() => party.heard(20004), 3, "his death line");
    party.tick();
    const state = party.world.askDungeon(party.map.instanceId, EntityRef.init, 21214);
    assert(state == EncounterState.done, format("the fight is won, not %s", state));
}

/// The Lurker Below: fished up from the Strange Pool (through a catch's script hook), the pool gone; his rising and
/// the fight; Whirl; Spout (the emote, his turning, the spouts); Geyser; submerged with his nine naga, and up again;
/// his death ends the fight.
private void lurkerBelow(WorldData data, ClientData client)
{
    import std.format : format;
    import std.math : abs;

    auto party = new Party(data, client, serpentshrine, Position(28, -418, -19.9));
    party.keepAtFullHealth = party.lastingHealth = true;
    party.move(1, Position(13, -425, -19.9)); // (two beyond Whirl's twenty yards, its throws)
    party.move(2, Position(13, -410, -19.9));
    GameObject pool;
    foreach (object; party.map.objectsNear(party.players[0].character.state.position, 100))
        if (auto go = cast(GameObject) object)
            if (go.spawn.entry == 184956)
                pool = go;
    assert(pool !is null, "the Strange Pool");
    auto angler = party.players[0].character.objects;
    int casts;
    bool tookCatch;
    while (party.mobs(21217).length == 0 && casts < 200)
    {
        tookCatch = angler.scriptTakesUse(pool);
        ++casts;
        party.tick();
    }
    assert(party.mobs(21217).length == 1 && tookCatch, format("the Lurker fished up in %s casts", casts));
    assert(!party.hasObject(184956), "the pool gone");
    auto boss = party.mobs(21217)[0];
    assert(boss.ai.behaviourName == "boss_the_lurker_below");
    party.waitUntil(() => boss.ai.hostInCombat(), 4, "he rises and fights");
    party.waitUntil(() => party.sawCast(37660), 20, "Whirl");
    party.waitUntil(() => party.sawCast(37431) && party.heard(20774), 30, "Spout and its emote");
    const facing = boss.position.orientation;
    party.waitUntil(() => party.sawCast(37433), 2, "the spouts before him");
    foreach (t; 0 .. 20)
        party.tick();
    assert(abs(boss.position.orientation - facing) > 0.3, format("he turns as he spouts (%s, %s)", facing,
        boss.position.orientation));
    party.waitUntil(() => party.sawCast(37478), 30, "Geyser");
    party.waitUntil(() => party.sawCast(28819), 65, "submerged at ninety seconds (or after a Spout then)");
    party.waitUntil(() => party.mobs(21865).length == 6 && party.mobs(21873).length == 3, 2, "his nine naga");
    party.waitUntil(() => !boss.auras.find(28819), 62, "up again after a minute");
    party.hit(boss, boss.values.health);
    party.tick();
    const state = party.world.askDungeon(party.map.instanceId, EntityRef.init, 21217);
    assert(state == EncounterState.done, format("the fight is won, not %s", state));
}

/// Leotheras the Blind: banished until his three Spellbinders die; freed, his line and the fight; Whirlwind; at a
/// minute his demon form (Chaos Blast, and Insidious Whisper: an inner demon for each player but his victim, set
/// against it alone); under 15% he kneels, then his shadow; his death clears the whispers and ends the fight.
private void leotheras(WorldData data, ClientData client)
{
    import core.time : msecs;
    import std.format : format;
    import std.typecons : No;
    import dmangos.scripting.api : ActionResult;

    auto party = new Party(data, client, serpentshrine, Position(360, -438, 29.6));
    party.keepAtFullHealth = party.lastingHealth = true;
    auto boss = party.mobs(21215)[0];
    assert(boss.ai.behaviourName == "boss_leotheras_the_blind");
    party.waitUntil(() => boss.auras.find(37546) !is null, 3, "banished out of a fight");
    foreach (binder; party.mobs(21806))
        party.hit(binder, binder.values.health);
    party.waitUntil(() => party.heard(19596) && boss.ai.hostInCombat(), 3, "freed, he fights");
    party.waitUntil(() => party.sawCast(37640), 20, "Whirlwind");
    party.waitUntil(() => party.sawCast(37673) && party.heard(19595), 45, "his demon form at a minute");
    const changedAt = party.now;
    party.waitUntil(() => party.sawCast(37674), 4, "Chaos Blast");
    while (party.now < changedAt + 19_500.msecs)
        party.tick();
    boss.ai.hostInterrupt();
    assert(boss.ai.castFor(37674, boss.ai.hostVictim().guid, No.triggered) == ActionResult.ok,
        "a Chaos Blast is casting when Insidious Whisper becomes due");
    const completedBlasts = party.log.casts.get(37674, 0);
    party.waitUntil(() => party.heard(19597), 1, "Insidious Whisper at twenty seconds, during Chaos Blast");
    assert(party.log.casts.get(37674, 0) == completedBlasts, "the interrupted Chaos Blast never finished");
    party.waitUntil(() => party.mobs(21857).length == 2, 4, "inner demons for two at the cast's end");
    foreach (demon; party.mobs(21857))
    {
        const on = demon.ai.hostVictim();
        assert(on.isPlayer && on != boss.ai.hostVictim(), "each demon after a whispered player, not his victim");
        assert(party.map.unit(on.guid).hasAuraOf(37676), "its player whispered");
    }
    party.hit(boss, boss.values.health * 9 / 10);
    party.waitUntil(() => party.heard(19501), 3, "under 15%, his demon torn away");
    party.waitUntil(() => party.mobs(21875).length == 1, 13, "his shadow");
    party.hit(boss, boss.values.health);
    party.waitUntil(() => party.heard(19999), 3, "his death line");
    party.tick();
    assert(party.mobs(21857).length == 0, "the demons gone");
    const state = party.world.askDungeon(party.map.instanceId, EntityRef.init, 21215);
    assert(state == EncounterState.done, format("the fight is won, not %s", state));
}

/// Lady Vashj: the bridge console raises the bridge and brings her words; she shoots and fights; at 70% to her
/// platform's middle, shielded by the four generators' triggers, the waves coming (Enchanted Elementals from the
/// sides, giving her Surge if they reach her); each generator used ends a barrier and takes a twentieth of her health;
/// the four down, her third phase and the Toxic Spore Bats; her death ends the fight.
private void ladyVashj(WorldData data, ClientData client)
{
    import std.format : format;

    auto party = new Party(data, client, serpentshrine, Position(30, -895, 42.9));
    party.keepAtFullHealth = party.lastingHealth = true;
    auto lady = party.mobs(21212)[0];
    assert(lady.ai.behaviourName == "boss_lady_vashj");
    GameObject console;
    GameObject[4] generators;
    party.move(1, Position(45, -585, 4.7)); // (to the console, far off)
    party.tick();
    foreach (object; party.map.objectsNear(Position(48, -582, 5), 20))
        if (auto go = cast(GameObject) object)
            if (go.spawn.entry == 184568)
                console = go;
    assert(console !is null, "the bridge console");
    party.players[1].character.objects.scriptTakesUse(console);
    party.move(1, Position(25, -895, 42.9));
    foreach (object; party.map.objectsNear(Position(30, -922, 43), 80))
        if (auto go = cast(GameObject) object)
            if (go.spawn.entry >= 185051 && go.spawn.entry <= 185054)
                generators[go.spawn.entry - 185051] = go;
    foreach (g; generators)
        assert(g !is null, "the generators");
    auto user = party.players[0].character.objects;
    party.waitUntil(() => party.heard(20085), 13, "her words once the bridge rises");
    auto holder = party.players[2].character;
    holder.gmActions.giveItem(31088, 1); // a Tainted Core, as if looted
    assert(holder.state.auras.find(38132) !is null, "its holder paralyzed (its on-pickup spell)");
    holder.gmActions.takeItem(31088, 1); // (thrown on)
    assert(holder.state.auras.find(38132) is null, "the core gone, its paralysis too");
    allHit(party, lady, 1);
    party.waitUntil(() => lady.ai.hostInCombat(), 3, "the fight");
    party.waitUntil(() => party.sawCast(38295) || party.sawCast(38509) || party.sawCast(38280), 25, "her bow or blast");
    party.hit(lady, lady.values.health * 32 / 100);
    party.waitUntil(() => party.heard(20092), 20, "in the middle, her shield");
    party.waitUntil(() => lady.auras.find(38112) !is null, 4, "the generators' Magic Barrier");
    party.waitUntil(() => party.mobs(21958).length >= 4, 12, "Enchanted Elementals from each side");
    party.waitUntil(() => party.sawCast(38145), 8, "Forked Lightning");
    const before = lady.values.health;
    foreach (generator; generators)
    {
        user.scriptTakesUse(generator);
        party.tick();
    }
    assert(lady.values.health < before, "each generator a twentieth of her health");
    party.waitUntil(() => party.heard(20210), 3, "the four down, her third phase");
    party.waitUntil(() => party.mobs(22140).length >= 1, 14, "a Toxic Spore Bat");
    auto bat = party.mobs(22140)[0];
    assert(bat.ai.behaviourName == "npc_toxic_sporebat");
    party.hit(lady, lady.values.health);
    party.waitUntil(() => party.heard(20096), 3, "her death line");
    party.tick();
    assert(party.mobs(21958).length == 0, "her waves gone with her");
    const state = party.world.askDungeon(party.map.instanceId, EntityRef.init, 21212);
    assert(state == EncounterState.done, format("the fight is won, not %s", state));
}

void checkSerpentshrine(WorldData data, ClientData client)
{
    import core.exception : AssertError;
    import std.stdio : stderr;

    bool passed = true;
    foreach (check; [&hydrossElementals, &hydross, &hydrossFieldTiming, &lurkerBelow, &leotheras, &morogrim,
        &karathress, &ladyVashj])
        try
            check(data, client);
        catch (AssertError e)
        {
            stderr.writeln(e);
            passed = false;
        }
    assert(passed, "Serpentshrine Cavern's checks");
}
