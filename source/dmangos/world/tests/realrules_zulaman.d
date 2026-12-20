/// Zul'Aman's encounters on the 2.4.3 Spell.dbc and imported world, with in-memory characters.
module dmangos.world.tests.realrules_zulaman;

version (ClientTbc):

import dmangos.world.tests.encountertestparty : Party;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.objects.gameobject : GameObject;
import dmangos.world.objects.movement : Position;
import dmangos.scripting.api : EncounterState, EntityRef;
import dmangos.content.zulaman : runState;
import std.format : format;

private enum uint zulAman = 568;

/// A party in the copy at `at`, its helpers.
private struct Run
{
    Party party;
    alias party this;

    this(WorldData data, ClientData client, Position at, uint memberCount = 3, ubyte thirdClass = 1)
    {
        party = new Party(data, client, zulAman, at, thirdClass: thirdClass, memberCount: memberCount);
        party.keepAtFullHealth = party.lastingHealth = true;
    }

    EncounterState state(uint id)
    {
        return cast(EncounterState) party.world.askDungeon(party.map.instanceId, EntityRef.init, id);
    }

    GameObject object(uint entry)
    {
        foreach (one; party.map.objectsNear(party.players[0].character.state.position, 1500))
            if (auto go = cast(GameObject) one)
                if (go.spawn.entry == entry)
                    return go;
        assert(false, format("no object %s", entry));
    }

    Creature mob(uint entry)
    {
        auto found = party.mobs(entry);
        assert(found.length, format("no creature %s", entry));
        return found[0];
    }

    /// Player `who` speaks to `npc` (`option` < 0) or chooses its option.
    void talk(Creature npc, int option = -1, size_t who = 0)
    {
        import dmangos.bytes : ByteWriter;
        import dmangos.protocol.opcodes : Opcode;

        party.move(who, Position(npc.position.x - 2, npc.position.y, npc.position.z));
        ByteWriter b;
        b.put(npc.guid);
        if (option >= 0)
        {
            b.put(uint(0));
            b.put(uint(option));
        }
        party.players[who].fromHome(option < 0 ? Opcode.CMSG_GOSSIP_HELLO : Opcode.CMSG_GOSSIP_SELECT_OPTION,
            b.data.dup);
        party.tick();
    }

    /// Player `who` uses `go`, beside it.
    void use(GameObject go, size_t who)
    {
        import dmangos.bytes : ByteWriter;
        import dmangos.protocol.opcodes : Opcode;

        party.move(who, Position(go.position.x - 1.5f, go.position.y + 0.35f * who, go.position.z));
        ByteWriter b;
        b.put(go.guid);
        party.players[who].fromHome(Opcode.CMSG_GAMEOBJ_USE, b.data.dup);
        party.tick();
    }

    /// Every living creature of these entries within `range` of the first player killed.
    void killNear(const(uint)[] entries, float range)
    {
        foreach (entry; entries)
            foreach (one; party.mobs(entry))
                if (one.position.distanceSq(party.players[0].character.state.position) <= range * range)
                    party.hit(one, one.values.health);
    }

    /// Nalorakk's four packs, each set on and killed, and he at the last place.
    void clearPacks()
    {
        static immutable Position[4] places = [Position(-5, 1414, 11.9), Position(-30, 1419, 20),
            Position(-80, 1395, 40.8), Position(-79.6, 1325, 46)];
        static immutable uint[4] words = [22144, 22146, 22151, 22155];
        party.move(0, places[0]);
        party.tick();
        auto nalorakk = mob(23576);
        foreach (i; 0 .. 4)
        {
            party.move(0, places[i]);
            party.waitUntil(() => party.heard(words[i]), 25, format("Nalorakk's words for pack %s", i));
            party.tick();
            killNear([23581, 23582, 23580, 23542], 40);
            if (i < 3)
                party.waitUntil(() => nalorakk.position.distanceSq(Position(places[i + 1].x, places[i + 1].y,
                    places[i + 1].z)) < 30 * 30, 25, format("Nalorakk on to pack %s", i + 1));
        }
        party.tick();
    }

    /// Halazzi brought down through his three splits.
    void killHalazzi()
    {
        auto halazzi = mob(23577);
        party.hit(halazzi, 1);
        foreach (split; 0 .. 3)
        {
            const at = halazzi.values.maxHealth * (74 - 25 * split) / 100;
            party.hit(halazzi, halazzi.values.health - at);
            party.waitUntil(() => party.mobs(24143).length > 0, 5, format("his lynx, split %s", split));
            assert(halazzi.template_.entry == 24144, "Halazzi a troll");
            auto lynx = party.mobs(24143)[0];
            party.hit(lynx, lynx.values.health - lynx.values.maxHealth / 20);
            party.waitUntil(() => party.mobs(24143).length == 0, 5, format("his lynx back in him, split %s", split));
        }
        party.hit(halazzi, halazzi.values.health);
        party.waitUntil(() => !halazzi.alive, 3, "Halazzi's death");
    }

}

/// The gate: Harrison asked, the gong banged by five, the run begun (the Hex Lord's words), his fall, the guardians'
/// alarm; Nalorakk's packs, Nalorakk, fifteen minutes more; Tanzar calling, freed, his trunk opened.
private void gateAndTanzar(WorldData data, ClientData client)
{
    import dmangos.bytes : ByteWriter;
    import dmangos.protocol.opcodes : Opcode;

    auto run = Run(data, client, Position(120.7, 1668, 42.02), 5);
    auto harrison = run.mob(24358);
    assert(harrison.ai.behaviourName == "npc_harrison_jones_za");
    run.talk(harrison);
    run.talk(harrison, 0); // "Thanks for the concern, but we intend to explore Zul'Aman."
    run.waitUntil(() => harrison.auras.find(45225) !is null, 30, "Harrison banging the gong");
    auto gong = run.object(187359);
    assert(!(gong.values.objectFlags & 0x10), "the gong usable");
    assert(!run.world.dungeons.instanceResetAt(run.map.instanceId), "talking to Harrison does not save the raid");
    foreach (who; 0 .. 4)
        run.use(gong, who);
    assert(run.state(runState) == EncounterState.notStarted, "four channels cannot break the seal");
    assert(run.players[0].character.rituals.channelsRitualAt(gong.guid), "the gong channels its native animation");
    ByteWriter cancel;
    cancel.put(45_222u);
    run.players[0].fromHome(Opcode.CMSG_CANCEL_CHANNELLING, cancel.data);
    run.use(gong, 4);
    assert(run.state(runState) == EncounterState.notStarted, "a cancelled channel cannot break the seal");
    run.use(gong, 0);
    assert(run.state(runState) == EncounterState.special, format("the seal broken, not %s", run.state(runState)));
    assert(run.world.dungeons.instanceResetAt(run.map.instanceId) > 0, "breaking the seal saves the raid");
    run.waitUntil(() => run.state(runState) == EncounterState.inProgress, 60, "the run begun");
    assert(run.heard(23253), "the Hex Lord's words");
    run.waitUntil(() => run.heard(23252), 40, "the gate guardians' alarm");
    assert(!(run.object(186728).values.objectFlags & 0x10), "the Massive Gate");
    run.killNear([23597], 60);
    run.clearPacks();
    auto nalorakk = run.mob(23576);
    assert(nalorakk.ai.behaviourName == "boss_nalorakk");
    run.hit(nalorakk, 1);
    run.waitUntil(() => run.heard(23166), 3, "Nalorakk's words");
    run.hit(nalorakk, nalorakk.values.health);
    run.waitUntil(() => run.heard(23173), 3, "his last words");
    run.tick();
    assert(run.state(23576) == EncounterState.done, "Nalorakk's fight won");
    run.waitUntil(() => run.heard(23316), 2, "the Hex Lord on the first freed");
    auto tanzar = run.mob(23790);
    run.waitUntil(() => run.heard(23011), 20, "Tanzar calling");
    run.talk(tanzar);
    run.talk(tanzar, 0); // "Nalorakk is dead, you're free to go."
    run.waitUntil(() => run.heard(23027), 20, "Tanzar free");
    run.waitUntil(() => run.heard(23032), 60, "his trunk opened");
    run.tick();
    assert(!(run.object(186648).values.objectFlags & 0x12), "Tanzar's Trunk to be looted");
}

/// Akil'zon: his words, his storm (its eye on a player), his eagles, his death.
private void akilzon(WorldData data, ClientData client)
{
    auto run = Run(data, client, Position(360, 1407, 75.5));
    auto akilzon = run.mob(23574);
    assert(akilzon.ai.behaviourName == "boss_akilzon");
    run.hit(akilzon, 1);
    run.waitUntil(() => run.heard(23235), 3, "his words");
    run.waitUntil(() => run.heard(23603), 55, "the electrical storm");
    bool lifted;
    foreach (p; run.players)
        lifted |= p.character.state.auras.find(43648) !is null;
    assert(lifted, "a player in the storm");
    run.waitUntil(() => run.log.damageEvents.get(43657, 0) >= 2, 4, "the storm striking those out of its eye");
    run.waitUntil(() => run.mobs(24858).length == 8, 15, "his eagles");
    run.hit(akilzon, akilzon.values.health);
    run.waitUntil(() => run.heard(23232), 3, "his last words");
    run.tick();
    assert(run.state(23574) == EncounterState.done, "Akil'zon's fight won");
}

/// Jan'alai: his words, his hatchers and their hatchlings, his fire bombs, all eggs hatched at 35%, his death.
private void janalai(WorldData data, ClientData client)
{
    auto run = Run(data, client, Position(-30, 1150, 18.8));
    auto janalai = run.mob(23578);
    assert(janalai.ai.behaviourName == "boss_janalai");
    run.hit(janalai, 1);
    run.waitUntil(() => run.heard(23590), 3, "his words");
    run.waitUntil(() => run.mobs(23818).length + run.mobs(24504).length == 2, 12, "his hatchers");
    run.waitUntil(() => run.mobs(23598).length > 0, 40, "hatchlings");
    run.waitUntil(() => run.mobs(23920).length > 10, 60, "his fire bombs");
    assert(run.heard(23589), "his words for them");
    run.waitUntil(() => janalai.auras.find(42621) is null, 6, "his bombs set");
    run.hit(janalai, janalai.values.health - janalai.values.maxHealth * 34 / 100);
    run.waitUntil(() => run.heard(22838), 3, "all eggs hatched");
    run.waitUntil(() => run.mobs(23817).length == 0, 3, "the eggs gone");
    run.hit(janalai, janalai.values.health);
    run.waitUntil(() => run.heard(23587), 3, "his last words");
    run.tick();
    assert(run.state(23578) == EncounterState.done, "Jan'alai's fight won");
}

/// Halazzi: his words, his three splits with the lynx, his death.
private void halazzi(WorldData data, ClientData client)
{
    auto run = Run(data, client, Position(370, 1120, 6.5));
    assert(run.mob(23577).ai.behaviourName == "boss_halazzi");
    run.killHalazzi();
    assert(run.heard(23612) && run.heard(22963) && run.heard(22964) && run.heard(23611), "his words");
    run.tick();
    assert(run.state(23577) == EncounterState.done, "Halazzi's fight won");
}

/// The four dead, the Hex Lord comes with four; his bolts and Siphon Soul; his death unlocks the Wooden Door; it
/// opened, Zul'jin's words and savages; Zul'jin through his four shapes; his death, the spirits fading.
private void hexLordAndZuljin(WorldData data, ClientData client)
{
    auto run = Run(data, client, Position(120, 1000, 34), thirdClass: 5); // priest
    foreach (i, entry; [23574u, 23578u]) // Akil'zon, Jan'alai
    {
        run.move(0, [Position(360, 1407, 75.5), Position(-30, 1150, 18.8)][i]);
        run.tick();
        auto boss = run.mob(entry);
        run.hit(boss, 1);
        run.hit(boss, boss.values.health);
    }
    run.clearPacks();
    auto nalorakk = run.mob(23576);
    run.hit(nalorakk, 1);
    run.hit(nalorakk, nalorakk.values.health);
    run.move(0, Position(370, 1120, 6.5));
    run.tick();
    run.killHalazzi();
    run.move(0, Position(118, 960, 34));
    run.waitUntil(() => run.mobs(24239).length > 0, 3, "the Hex Lord come");
    auto malacrass = run.mob(24239);
    assert(malacrass.ai.behaviourName == "boss_malacrass");
    uint adds;
    foreach (entry; 24240u .. 24248u)
        adds += run.mobs(entry).length;
    assert(adds == 4, format("his four, not %s", adds));
    run.killNear([24240, 24241, 24242, 24243, 24244, 24245, 24246, 24247], 100);
    run.waitUntil(() => run.heard(23598) || run.heard(23599) || run.heard(23600), 2, "his words as one died");
    run.hit(malacrass, 1);
    run.waitUntil(() => run.heard(23591), 3, "his words");
    run.waitUntil(() => run.heard(23597), 32, "Spirit Bolts");
    run.waitUntil(() => run.heard(23595), 12, "Siphon Soul");
    run.hit(malacrass, malacrass.values.health);
    run.waitUntil(() => run.heard(23601), 3, "his last words");
    run.tick();
    assert(run.state(24239) == EncounterState.done, "the Hex Lord's fight won");
    auto door = run.object(186306);
    assert(!(door.values.objectFlags & 0x2), "the Wooden Door unlocked");
    run.use(door, 0);
    run.waitUntil(() => run.heardWords("Everybody always wanna take from us. Now we gonna start takin' back. "
        ~ "Anybody who get in our way...gonna drown in dey own blood! Da Amani empire be back now...seekin' vengeance. "
        ~ "And we gonna start wit' you."), 2, "Zul'jin's words");
    run.killNear([23889], 300);
    run.move(0, Position(120, 700, 45.2));
    run.tick();
    run.killNear([23889], 300);
    auto zuljin = run.mob(23863);
    assert(zuljin.ai.behaviourName == "boss_zuljin");
    run.hit(zuljin, 1);
    run.waitUntil(() => run.heardWords("Nobody badduh dan me!"), 3, "his words");
    static immutable uint[4] shapes = [42594, 42606, 42607, 42608];
    foreach (i, shape; shapes)
    {
        run.hit(zuljin, zuljin.values.health - zuljin.values.maxHealth * (79 - 20 * cast(uint) i) / 100);
        run.waitUntil(() => zuljin.auras.find(shape) !is null, 20, format("his shape %s", i + 1));
        if (i == 1)
        {
            assert(run.mobs(24136).length == 4, "the Feather Vortices");
            checkEnergyStorm(run, zuljin);
        }
        if (i == 2)
            assert(run.players[2].character.state.auras.find(43_983) is null, "Energy Storm ended with Eagle Form");
    }
    run.move(0, Position(132, 718, 45.2)); // beside the bear's spirit, to see it fade
    run.hit(zuljin, zuljin.values.health);
    run.waitUntil(() => run.heard(23183), 3, "his last words");
    run.waitUntil(() => run.heard(23604), 3, "the spirits fading");
    run.tick();
    assert(run.state(23863) == EncounterState.done, "Zul'jin's fight won");
}

private void checkEnergyStorm(ref Run run, Creature zuljin)
{
    import std.algorithm.searching : any, count;
    import dmangos.bytes : ByteWriter;
    import dmangos.protocol.opcodes : Opcode;
    import dmangos.protocol.spell : SpellMissInfo;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;

    enum uint lesserHeal = 2050, smite = 585, bloodrage = 2687, energyStorm = 43_983, zap = 43_137;
    auto warrior = run.players[0].character;
    auto priest = run.players[2].character;
    warrior.spellbook.learnInWorld(bloodrage);
    priest.spellbook.learnInWorld(lesserHeal);
    priest.spellbook.learnInWorld(smite);
    const caster = priest.state.guid;
    auto vortices = run.mobs(24_136);
    // Keep the priest clear of the Cyclone knockback while checking completed and cancelled casts.
    foreach (vortex; vortices)
        vortex.ai.scriptImmobilized(on: true, combatOnly: false);
    scope (exit)
        foreach (vortex; vortices)
            vortex.ai.scriptImmobilized(on: false, combatOnly: false);
    run.log.watchedSpell = zap;
    const incoming = run.log.damageEvents.get(zap, 0);

    void startCast(size_t player, uint spell, ulong target)
    {
        ByteWriter b;
        b.put(spell);
        b.put(ubyte(0));
        SpellTargets(TargetFlags.unit, target).write(b);
        run.players[player].fromHome(Opcode.CMSG_CAST_SPELL, b.data);
    }

    run.move(2, Position(zuljin.position.x + 103, zuljin.position.y, zuljin.position.z));
    run.waitUntil(() => warrior.state.auras.find(energyStorm, zuljin.guid) !is null, 2, "Energy Storm on the raid");
    assert(priest.state.auras.find(energyStorm) is null, "the priest is outside the 99-yard aura");
    startCast(0, bloodrage, warrior.state.guid);
    run.tick();
    assert(run.sawCast(bloodrage) && !run.log.watchedCasts.length, "Bloodrage does not draw a zap");

    run.move(2, Position(122, 688, 45.2, 1.68f)); // face Zul'jin in the middle of the terrace
    run.waitUntil(() => priest.state.auras.find(energyStorm, zuljin.guid) !is null, 2, "the priest re-enters Energy Storm");
    startCast(2, smite, zuljin.guid);
    ByteWriter cancel;
    cancel.put(smite);
    run.players[2].fromHome(Opcode.CMSG_CANCEL_CAST, cancel.data);
    assert(!run.log.watchedCasts.length, "cancelling the cast does not draw a zap");
    foreach (_; 0 .. 16)
        run.tick(); // the interrupted cast's global cooldown
    startCast(2, lesserHeal, warrior.state.guid);
    assert(!run.log.watchedCasts.length, "no zap before the heal finishes");
    run.waitUntil(() => run.sawCast(lesserHeal), 4, "the heal completes away from the vortices");
    run.waitUntil(() => run.log.watchedCasts.length == 1, 4, "a completed heal draws a zap");
    foreach (_; 0 .. 6)
        run.tick(); // the native proc's 500ms cooldown
    startCast(2, smite, zuljin.guid);
    run.waitUntil(() => run.sawCast(smite), 4, "Smite reaches its cast-finished event");
    run.waitUntil(() => run.log.watchedCasts.length == 2, 4, "a completed attack spell draws a zap");
    foreach (completed; run.log.watchedCasts)
        assert(completed.targets.length == 1 && completed.targets[0].guid == caster
            && vortices.any!(vortex => vortex.guid == completed.caster), "a vortex zaps only the casting priest");
    const landed = run.log.watchedCasts.count!(completed => completed.targets[0].miss == SpellMissInfo.none);
    assert(run.log.damageEvents.get(zap, 0) - incoming == landed, "each Zap that lands deals damage");
    foreach (hit; run.log.spellDamage.get(zap, null)[incoming .. $])
    {
        const expected = hit.critical ? 1_875 : 1_250;
        assert(hit.beforeMitigation == expected,
            format!"Zap deals %s instead of %s damage before mitigation"(hit.beforeMitigation, expected));
    }
}

private void warbringerImmunities(WorldData d, ClientData c)
{
    import dmangos.bytes : ByteReader, ByteWriter;
    import dmangos.world.core.defines : UnitFlags;
    import dmangos.world.objects : HighGuid, makeGuid;

    auto p = new Party(d, c, zulAman, Position(-84, 1379, 41));
    auto warbringer = p.map.creatureAt(makeGuid(HighGuid.unit, 23_580, 5_680_046));
    assert(warbringer !is null && !warbringer.ai.scripted);
    enum uint fear = 5, root = 7, stun = 12;
    p.keepAtFullHealth = true;
    p.tick();
    // Let this pack fight without running Nalorakk's other waves in this fixture.
    warbringer.ai.scriptUnitFlags(warbringer.guid, UnitFlags.immuneToPlayer | UnitFlags.immuneToNpc, set: false);
    assert(warbringer.values.mountDisplayId);
    assert(warbringer.fighter.immune.toMechanic(fear) && warbringer.fighter.immune.toMechanic(stun));
    const max = warbringer.values.maxHealth;
    p.hit(warbringer, warbringer.values.health - max * 26 / 100);
    p.tick();
    assert(warbringer.ai.inCombat && warbringer.values.health == max * 26 / 100);
    assert(warbringer.fighter.immune.toMechanic(fear) && warbringer.fighter.immune.toMechanic(stun));
    p.hit(warbringer, warbringer.values.health - max * 24 / 100);
    p.waitUntil(() => !warbringer.fighter.immune.toMechanic(fear), 2, "a dismounted Warbringer can be feared");
    assert(!warbringer.values.mountDisplayId && !warbringer.fighter.immune.toMechanic(stun)
        && warbringer.fighter.immune.toMechanic(root));

    ByteWriter handoff;
    warbringer.saveState(handoff, 1000);
    auto restored = p.world.creatureFactory.make(&warbringer.spawn);
    auto reader = ByteReader(handoff.data);
    restored.loadState(reader, 1000, &p.world.spellInfo, d.waypoints);
    assert(reader.empty && !restored.fighter.immune.toMechanic(fear) && restored.fighter.immune.toMechanic(root));
}

/// Zul'Aman's checks.
void checkZulAman(WorldData data, ClientData client)
{
    warbringerImmunities(data, client);
    gateAndTanzar(data, client);
    akilzon(data, client);
    janalai(data, client);
    halazzi(data, client);
    hexLordAndZuljin(data, client);
}
