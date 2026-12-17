/**
 * Pets end to end (`dmangos.world.creatures.pethandlers`, `dmangos.world.creatures.petai`, `dmangos.world.creaturecombat`):
 * a demon summoned, followed, named, dismissed and summoned again as it was; a beast tamed, sent
 * against an enemy and killing it for its owner, gaining levels, stabled and taken out again,
 * saved at logout and back at login, killed and revived.
 */
module dmangos.world.tests.pettests;

import std.typecons : Flag, No, Yes;

import dmangos.world.core.money : Copper;
import dmangos.protocol.pet : noPetSpellsPacket;
import dmangos.world.character : Character;
import dmangos.world.core.context : WorldContext;
import dmangos.world.objects : makeGuid;

version (unittest)
{
    import core.time : MonoTime, msecs;
    import std.algorithm.searching : canFind;
    import dmangos.bytes : ByteReader, ByteWriter;
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : factionTemplateFormat;
    import dmangos.world.creatures.creature : Creature, CreatureTemplate, TempSpawnType;
    import dmangos.world.creatures.ai : ReactState;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, highGuidOf;
    import dmangos.world.session.opcodes;
    import dmangos.world.creatures.pet;
    import dmangos.world.creatures.pethandlers;
    import dmangos.world.spells : SpellInfo;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    enum uint imp = 416, wolf = 299, boar = 113;

    /// A creature template for the tests: a demon, or a tameable beast of the wolf family.
    CreatureTemplate petTemplate(uint entry, string name, bool beast, uint faction = 14)
    {
        CreatureTemplate t;
        t.entry = entry;
        t.name = name;
        t.minLevel = t.maxLevel = 1;
        t.modelId1 = 1906;
        t.faction = faction;
        t.unitClass = 1;
        t.minLevelHealth = t.maxLevelHealth = 60;
        t.meleeBaseAttackTime = 2000;
        t.minMeleeDmg = 2;
        t.maxMeleeDmg = 3;
        t.speedRun = 1;
        t.speedWalk = 1;
        t.detection = 0;
        if (beast)
        {
            t.creatureType = creatureTypeBeast;
            t.family = 1;
            t.typeFlags = typeFlagTameable;
        }
        return t;
    }

    /// The pet tables and creatures the tests need, and factions: players' and monsters' (14), enemies.
    void addPetData(TestClient* client, WorldContext context)
    {
        auto data = context.worldData;
        data.creatureTemplates[imp] = petTemplate(imp, "Imp", false);
        data.creatureTemplates[wolf] = petTemplate(wolf, "Young Wolf", true);
        data.creatureTemplates[boar] = petTemplate(boar, "Stonetusk Boar", true);
        foreach (uint level; 1 .. 6)
        {
            data.pets.levelStats.require(1, null)[level] = PetLevelStats(40 + 20 * level, 0, 20 * level, [22, 20, 22, 20, 20]);
            data.pets.levelStats.require(imp, null)[level] = PetLevelStats(140, 48, 20, [20, 5, 20, 24, 23]);
        }
        data.pets.nameParts[imp] = [["Aba"], ["zim"]];
        data.xpForNextLevel = [0, 400, 900, 1400, 2100, 2800];
        enum uint players = 1, monsters = 8;
        const own = client.session.state.values.factionTemplate;
        context.editClientData.factionTemplates = typeof(context.editClientData.factionTemplates).parse(buildDbc(factionTemplateFormat,
            [[own, 1, 0, players | 2, 2, monsters, 0, 0, 0, 0, 0, 0, 0, 0], [14u, 14, 0, monsters, 0, players, 0, 0, 0,
            0, 0, 0, 0, 0]]), "FactionTemplate.dbc");
    }

    /// A spell with one effect, for the effects to be run by hand.
    SpellInfo effectSpell(uint id, uint effect, int misc = 0)
    {
        SpellInfo s;
        s.id = id;
        s.effect[0] = cast(imported!"dmangos.world.spells.ids".SpellEffect) effect;
        s.miscValue[0] = misc;
        return s;
    }
}

/// A replacement worker restores the active pet from the last periodic player save.
unittest
{
    auto db = newDatabase();
    auto first = newCreationContext(db, (ref config) {
        config.cluster.nodeId = 1;
        config.playerSaveInterval = 1;
    });
    const at = Position(-8949.95f, -132.49f, 83.53f, 0);
    auto client = loggedIn(first, db, 7, "Guldan", at, AccountLevel.player, raceHuman, 0, 1,
        (ref c) { c.classId = classMage; });
    addPetData(&client, first);
    auto summon = effectSpell(spellSummonImp, 56, imp);
    auto session = client.session.character;
    session.pets.summonEffect(&summon, 0);
    auto pet = session.pets.ownPet;
    assert(pet !is null);
    pet.values.setHealth(57u);
    pet.values.setPower(0, 0u);
    pet.ai.petCooldowns[spellSummonImp] = 120_000;
    const number = pet.petData.number;
    session.update(1_001.msecs);

    auto next = newCreationContext(db, (ref config) { config.cluster.nodeId = 2; });
    addPetData(&client, next);
    auto recovered = loggedIn(next, db, 7, "Guldan", at, AccountLevel.player, raceHuman, 0, 1,
        (ref c) { c.classId = classMage; });
    auto restored = recovered.session.character.pets.ownPet;
    assert(restored !is null && restored.petData.number == number);
    assert(restored.values.health == 57 && restored.values.power(0) == 0);
    assert(restored.ai.petCooldowns.get(spellSummonImp, 0) > 110_000);
}

/// A flagged player's pet attacked: its attacker is flagged, as for attacking its owner (CMaNGOS's
/// `SetInCombatWithVictim`); an unflagged one's pet flags no one.
unittest
{
    import dmangos.world.combat.unit : Blow, dealDamage;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    const at = Position(-8949.95f, -132.49f, 83.53f, 0);
    auto client = loggedIn(context, db, 7, "Guldan", at, AccountLevel.player, raceHuman, 0, 1,
        (ref c) { c.classId = classMage; });
    auto thrall = loggedIn(context, db, 9, "Thrall", Position(at.x + 3, at.y, at.z), AccountLevel.player, raceOrc);
    addPetData(&client, context);
    auto summon = effectSpell(spellSummonImp, 56, imp);
    auto session = client.session.character;
    session.pets.summonEffect(&summon, 0);
    auto pet = session.pets.ownPet;
    auto orc = thrall.session.character;
    auto map = context.map(0);
    dealDamage(map.unit(orc.state.guid), map.unitOf(pet), 1, Blow.spell());
    assert(!orc.pvp.isPvP, "an unflagged owner's pet: no flag");
    client.write(Opcode.CMSG_TOGGLE_PVP, null);
    assert(session.pvp.isPvP && (pet.values.unitFlags & imported!"dmangos.world.core.defines".UnitFlags.pvp));
    dealDamage(map.unit(orc.state.guid), map.unitOf(pet), 1, Blow.spell());
    assert(orc.pvp.isPvP && orc.pvp.isPvPContested, "a flagged owner's pet: its attacker flagged and contested");
}

/// A demon: summoned with its name and spells, following, named on query, sent back and summoned again.
unittest
{
    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    auto gul = loggedIn(context, db, 7, "Guldan", Position(-8949.95f, -132.49f, 83.53f, 0), AccountLevel.player,
        raceHuman, 0, 1, (ref c) { c.classId = classMage; });
    gul.read();
    addPetData(&gul, context);
    auto session = gul.session.character;
    auto map = context.map(0);

    void tick(int ms)
    {
        now += ms.msecs;
        session.update(ms.msecs);
        map.update(ms.msecs);
    }

    auto summonImp = effectSpell(spellSummonImp, 56, imp);
    session.pets.summonEffect(&summonImp, 0);
    auto pet = session.pets.ownPet;
    assert(pet !is null && pet.petOwner == session.state.guid && highGuidOf(pet.guid) == HighGuid.pet);
    auto state = pet.petData;
    assert(state.type == PetType.summon && state.name == "Abazim", "a name from pet_name_generation");
    assert(pet.values.maxHealth == 140 && pet.values.maxMana == 48);
    assert(pet.values.get!UNIT_FIELD_SUMMONEDBY == session.state.guid);
    assert(pet.values.get!UNIT_FIELD_CREATEDBY == session.state.guid, "made by its owner");
    assert(session.state.values.get!UNIT_FIELD_SUMMON == pet.guid);
    const sent = gul.read();
    const spells = bodyOf(sent, Opcode.SMSG_PET_SPELLS);
    assert(spells.length > 8 && ByteReader(spells).read!ulong == pet.guid, "its bar");
    auto rows = db.loadPets(7);
    assert(rows.length == 1 && rows[0].slot == PetSlot.current && rows[0].entry == imp && rows[0].type == PetType.summon);

    // Its name, asked for.
    {
        ByteWriter w;
        w.put(state.number);
        w.put(pet.guid);
        gul.write(Opcode.CMSG_PET_NAME_QUERY, w.data);
        const name = bodyOf(gul.read(), Opcode.SMSG_PET_NAME_QUERY_RESPONSE);
        assert(name.length > 4 && name[4 .. 11] == cast(const(ubyte)[]) "Abazim\0");
    }

    // It follows: its owner runs off, and it comes after it.
    import dmangos.world.character.teleport : moveTo;

    gul.write(Opcode.MSG_MOVE_HEARTBEAT, moveTo(Position(-8940, -132.49f, 83.53f, 0)));
    foreach (_; 0 .. 20)
        tick(200);
    const p = pet.position, o = session.state.position;
    assert(p.distanceSq2d(o) < 9, "beside its owner");

    // Dismissed from its bar: set aside, its bar gone.
    {
        ByteWriter w;
        w.put(pet.guid);
        w.put(actionButton(CommandState.dismiss, ActiveState.command));
        w.put(0UL);
        gul.write(Opcode.CMSG_PET_ACTION, w.data);
    }
    assert(session.pets.ownPet is null && map.findObject(pet.guid) is null);
    assert(bodyOf(gul.read(), Opcode.SMSG_PET_SPELLS) == noPetSpellsPacket().body_);
    rows = db.loadPets(7);
    assert(rows.length == 1 && rows[0].slot == PetSlot.notInSlot);

    // Summoned again: the same imp, at full health.
    session.pets.summonEffect(&summonImp, 0);
    assert(session.pets.ownPet !is null && session.pets.ownPet.petData.number == state.number);
    assert(session.pets.ownPet.values.health == 140);
    assert(db.loadPets(7).length == 1);

    // It goes with its master at logout, and comes back at login.
    gul.write(Opcode.CMSG_LOGOUT_REQUEST, null);
    gul.read();
    tick(100);
    rows = db.loadPets(7);
    assert(rows.length == 1 && rows[0].slot == PetSlot.current, "saved as out");
}

/**
 * A beast: tamed, sent against an enemy that it kills for its owner, gaining levels, stabled and
 * taken out again, back after a login, killed and revived.
 */
unittest
{
    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    const start = Position(-8949.95f, -132.49f, 83.53f, 0);
    auto rexxar = loggedIn(context, db, 7, "Rexxar", start, AccountLevel.player, raceOrc);
    rexxar.read();
    addPetData(&rexxar, context);
    auto session = rexxar.session.character;
    auto map = context.map(0);

    void tick(int ms)
    {
        now += ms.msecs;
        session.update(ms.msecs);
        map.update(ms.msecs);
    }

    // Tamed: the beast goes, and a pet of it comes out, at its level and its share of health.
    auto beast = context.summonCreature(map, wolf, Position(-8947, -132.49f, 83.53f, 0), TempSpawnType.dead, 0, 0);
    beast.values.setHealth(beast.values.maxHealth / 2);
    auto tame = effectSpell(spellTameBeastDone, 55);
    beast.ai.addThreat(map.unit(session.state.guid), 10); // it fought the hunter through the channel
    session.pets.tameCreature(&tame, beast.guid);
    assert(map.findObject(beast.guid) is null, "the beast went");
    auto pet = session.pets.ownPet;
    assert(pet !is null && pet.template_.entry == wolf);
    auto state = pet.petData;
    assert(state.type == PetType.hunter && state.name == "Young Wolf" && pet.ai.react == ReactState.defensive);
    // Rebellious and unhappy at first, but with loyalty to lose (some ten minutes of it), not none.
    assert(state.loyalty == 1 && state.loyaltyPoints == tamedLoyaltyPoints);
    assert(pet.values.maxHealth == 60 && pet.values.health == 30);
    assert(pet.values.unitFlags & unitFlagPetRename, "it may be named");
    assert(pet.values.getByte!UNIT_FIELD_BYTES_0(3) == 2 && pet.values.maxPower(2) == maxFocus);
    // The beast fought the hunter through the channel; gone, it holds the hunter in combat no more.
    tick(6000);
    assert(!session.melee.inCombat, "out of combat once the tamed beast is gone");
    rexxar.read();
    // Its owner cannot attack it: the swing is refused (found in a real-client test: it was allowed).
    {
        import std.algorithm.searching : canFind;
        import dmangos.world.session.packets : ClientGuid;

        rexxar.write(Opcode.CMSG_ATTACKSWING, ClientGuid(pet.guid));
        assert(opcodesOf(rexxar.read()).canFind(Opcode.SMSG_ATTACKSTOP), "its owner may not attack it");
        tick(3000);
        assert(pet.values.health == pet.values.maxHealth
            || pet.values.health >= 30, "and it was not hit");
    }

    // Another beast cannot be tamed while it is out.
    auto second = context.summonCreature(map, boar, Position(-8947, -130, 83.53f, 0), TempSpawnType.dead, 0, 0);
    session.pets.tameCreature(&tame, second.guid);
    assert(bodyOf(rexxar.read(), Opcode.SMSG_PET_TAME_FAILURE) == [ubyte(PetTameFailure.anotherSummonActive)]);

    // Named, once.
    {
        ByteWriter w;
        w.put(pet.guid);
        w.putCString("Misha");
        rexxar.write(Opcode.CMSG_PET_RENAME, w.data);
        assert(state.name == "Misha" && !(pet.values.unitFlags & unitFlagPetRename));
        ByteWriter again;
        again.put(pet.guid);
        again.putCString("Huffer");
        rexxar.write(Opcode.CMSG_PET_RENAME, again.data);
        assert(state.name == "Misha");
        assert(validPetName("Ab") && !validPetName("A") && !validPetName("Wolf1") && !validPetName("Abcdefghijklm"));
    }

    // Sent against the boar: it fights it, the boar fights back, and the boar dies the owner's kill.
    second.values.setMaxHealth(20u);
    second.values.setHealth(20u);
    pet.values.set!UNIT_FIELD_MINDAMAGE(8.0f);
    pet.values.set!UNIT_FIELD_MAXDAMAGE(8.0f);
    pet.values.setPower(4, 500_000u); // content: its damage as it is
    {
        ByteWriter w;
        w.put(pet.guid);
        w.put(actionButton(CommandState.attack, ActiveState.command));
        w.put(second.guid);
        rexxar.write(Opcode.CMSG_PET_ACTION, w.data);
    }
    assert(pet.ai.currentVictim == second.guid);
    foreach (_; 0 .. 60)
    {
        tick(250);
        if (!second.alive)
            break;
    }
    assert(!second.alive, "killed by the pet");
    assert(second.lootRecipient == session.state.guid, "tapped for its owner");
    foreach (_; 0 .. 4)
        tick(250);
    assert(pet.ai.currentVictim == 0, "back to its owner");

    // A hunter pet learns as its owner does, up to its owner's level.
    (cast() session.state).data.level = 3;
    session.pets.gainsXp(1000);
    assert(pet.values.level == 3 && pet.values.get!UNIT_FIELD_PETEXPERIENCE == 0);
    assert(pet.values.maxHealth == 100 && pet.values.health == 100);
    {
        // At its owner's level it learns no more, but its kills still earn it loyalty (CMaNGOS `GivePetXP`).
        auto st = pet.petData;
        const points = st.loyaltyPoints;
        session.pets.gainsXp(10);
        assert(pet.values.level == 3 && pet.values.get!UNIT_FIELD_PETEXPERIENCE == 0);
        assert(st.loyaltyPoints == points + (100 - 3) / 10 + (6 - st.loyalty), "a kill's loyalty");
        // A kill's experience is of the pet's level, not its owner's: a level 3 pet on a level 3 creature.
        import dmangos.world.character.experience : killGain, KillValue;
        (cast() session.state).data.level = 10;
        const before = pet.values.get!UNIT_FIELD_PETEXPERIENCE;
        session.pets.gainsKillXp(KillValue(3));
        assert(pet.values.get!UNIT_FIELD_PETEXPERIENCE == before + killGain(3, KillValue(3)));
        assert(killGain(3, KillValue(3)) != killGain(10, KillValue(3)));
        // A kill shared from another node: the pet's part by the member's share (half of it here).
        import dmangos.cluster.protocol : KillShare;
        import dmangos.world.character.experience : withPetValue;
        KillShare share = {target: session.state.guid, victim: 1, entry: 0, level: 3};
        share.withPetValue(KillValue(3), 0.5f, false);
        const had = pet.values.get!UNIT_FIELD_PETEXPERIENCE;
        session.looting.killShared(share);
        assert(pet.values.get!UNIT_FIELD_PETEXPERIENCE == had + cast(uint) imported!"std.math".round(killGain(3, KillValue(3)) * 0.5f));
    }
    (cast() session.state).data.level = 1;

    // At a stable master: a slot bought, the pet stabled, then taken out again.
    auto keeper = cast(Creature) map.findObject(makeGuid(HighGuid.unit,
        creatureInnkeeper, innkeeperSpawn));
    keeper.values.addFlags!UNIT_NPC_FLAGS(0x2000);
    (cast() session.state).receive(Copper(10_000));
    {
        ByteWriter w;
        w.put(keeper.guid);
        rexxar.write(Opcode.CMSG_STABLE_PET, w.data);
        assert(bodyOf(rexxar.read(), Opcode.SMSG_STABLE_RESULT) == [ubyte(StableResult.failed)], "no slot yet");
        rexxar.write(Opcode.CMSG_BUY_STABLE_SLOT, w.data);
        assert(bodyOf(rexxar.read(), Opcode.SMSG_STABLE_RESULT) == [ubyte(StableResult.slotBought)]);
        assert(db.loadStableSlots(7) == 1);
        rexxar.write(Opcode.CMSG_STABLE_PET, w.data);
        assert(bodyOf(rexxar.read(), Opcode.SMSG_STABLE_RESULT) == [ubyte(StableResult.stabled)]);
        assert(session.pets.ownPet is null && db.loadPets(7)[0].slot == 1);
        rexxar.write(Opcode.MSG_LIST_STABLED_PETS, w.data);
        auto list = ByteReader(bodyOf(rexxar.read(), Opcode.MSG_LIST_STABLED_PETS));
        assert(list.read!ulong == keeper.guid && list.read!ubyte == 1 && list.read!ubyte == 1);
        assert(list.read!uint == state.number);
        ByteWriter out_;
        out_.put(keeper.guid);
        out_.put(state.number);
        rexxar.write(Opcode.CMSG_UNSTABLE_PET, out_.data);
        assert(bodyOf(rexxar.read(), Opcode.SMSG_STABLE_RESULT) == [ubyte(StableResult.unstabled)]);
        assert(session.pets.ownPet !is null && session.pets.ownPet.petData.name == "Misha");
        assert(db.loadPets(7)[0].slot == PetSlot.current);
    }
    pet = session.pets.ownPet;
    state = pet.petData;

    // Killed: a corpse a while, then set aside dead; Call Pet cannot bring it, Revive Pet does.
    import dmangos.world.spells.casting : SpellCastResult, SpellTargets;

    pet.ai.petStopAttack();
    {
        import dmangos.world.combat.unit : Blow, dealDamage, UnitRef;

        dealDamage(UnitRef.init, map.unitOf(pet), 10_000, Blow.spell());
    }
    assert(!pet.alive && session.pets.ownPet is pet);
    foreach (_; 0 .. petCorpseMs / 1000 + 10)
        tick(1000);
    assert(session.pets.ownPet is null && db.loadPets(7)[0].slot == PetSlot.notInSlot && db.loadPets(7)[0].health == 0);
    rexxar.read();
    auto callPet = effectSpell(883, 56);
    SpellTargets none;
    assert(session.pets.castCheck(&callPet, none) == SpellCastResult.dontReport);
    assert(bodyOf(rexxar.read(), Opcode.SMSG_PET_TAME_FAILURE) == [ubyte(PetTameFailure.dead)]);
    auto revive = effectSpell(982, 109);
    assert(session.pets.castCheck(&revive, none) == SpellCastResult.ok);
    session.pets.reviveDead(15);
    pet = session.pets.ownPet;
    assert(pet !is null && pet.alive && pet.values.health == pet.values.maxHealth * 15 / 100);
    assert(session.pets.castCheck(&callPet, none) == SpellCastResult.alreadyHaveSummon);

    // Out at logout, out again at login: with its aura's time left and its cooldown.
    {
        import dmangos.world.spells.auras : AuraType, makeAura;
        import dmangos.world.spells.spellhandlers : testSpell;

        enum uint mark = 97301, bite = 97302;
        context.worldData.spells.byId[mark] = testSpell(mark, 6, 1, 0);
        context.worldData.spells.edit(mark).casting.applyAuraName[0] = AuraType.modResistance;
        bool isNew;
        pet.auras.apply(makeAura(mark in context.worldData.spells.byId, pet.guid, 1, 300_000, Yes.positive, [10, 0, 0]),
            pet.values, isNew);
        pet.ai.petCooldowns[bite] = 30_000;
    }
    const petId = pet.petData.number;
    rexxar.write(Opcode.CMSG_LOGOUT_REQUEST, null);
    rexxar.read();
    tick(100);
    assert(db.loadPets(7)[0].slot == PetSlot.current && map.findObject(pet.guid) is null);
    assert(db.loadPetAuras(petId).length == 1 && db.loadPetAuras(petId)[0].remaining > 290_000, "its aura saved");
    assert(db.loadPetCooldowns(petId).length == 1 && db.loadPetCooldowns(petId)[0][0] == 97302, "its cooldown saved");
    rexxar = loggedIn(context, db, 7, "Rexxar", start, AccountLevel.player, raceOrc);
    assert(rexxar.session.character.pets.ownPet !is null && rexxar.session.character.pets.ownPet.petData.name == "Misha");
    assert(rexxar.session.character.pets.ownPet.auras.find(97301) !is null, "its aura back");
    assert(97302 in rexxar.session.character.pets.ownPet.ai.petCooldowns, "its cooldown back");

    // Abandoned: gone for good.
    {
        ByteWriter w;
        w.put(rexxar.session.character.pets.ownPet.guid);
        rexxar.write(Opcode.CMSG_PET_ABANDON, w.data);
    }
    assert(rexxar.session.character.pets.ownPet is null && db.loadPets(7).length == 0);
}

/**
 * A hunter pet's mood: its happiness falls with time, its loyalty rises while it is content or happy, food
 * makes it happier, and its mood sets how hard it hits.
 */
unittest
{
    import dmangos.world.creatures.pethandlers : happinessLevel, moodDamageFactor;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    auto rexxar = loggedIn(context, db, 7, "Rexxar", Position(-8949.95f, -132.49f, 83.53f, 0), AccountLevel.player,
        raceOrc);
    rexxar.read();
    addPetData(&rexxar, context);
    auto session = rexxar.session.character;
    auto map = context.map(0);
    auto beast = context.summonCreature(map, wolf, Position(-8947, -132.49f, 83.53f, 0), TempSpawnType.dead, 0, 0);
    auto tame = effectSpell(spellTameBeastDone, 55);
    session.pets.tameCreature(&tame, beast.guid);
    auto pet = session.pets.ownPet;
    auto state = pet.petData;
    rexxar.read();

    // Content: every 7.5 s a pet of loyalty level 1 loses (140 >> 1) x 125 = 8750 happiness.
    pet.values.setPower(4, 2 * happinessLevel - 1);
    const before = pet.values.power(4);
    session.pets.updateMood(7500.msecs);
    assert(pet.values.power(4) == before - 8750, "happiness falls");
    const points = state.loyaltyPoints;
    session.pets.updateMood(4500.msecs); // 12 s in all: a loyalty tick
    assert(state.loyaltyPoints == points + 10, "content: ten loyalty points");

    // Past its level's points, and no experience owed: its loyalty rises, with training points.
    state.xpForNextLoyalty = 0;
    state.loyaltyPoints = 5495;
    const trainingBefore = state.trainingPoints;
    session.pets.modifyLoyalty(10);
    assert(state.loyalty == 2 && state.loyaltyPoints == 4500 && state.trainingPoints > trainingBefore, "level 2");

    // Unhappy, it hits a quarter softer; happy, a quarter harder.
    assert(moodDamageFactor(0) == 0.75f && moodDamageFactor(2 * happinessLevel) == 1.25f);
}

/// The owner's death sends the pet away; it comes back when its owner comes back to life.
unittest
{
    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    auto rexxar = loggedIn(context, db, 7, "Rexxar", Position(-8949.95f, -132.49f, 83.53f, 0), AccountLevel.player,
        raceOrc);
    rexxar.read();
    addPetData(&rexxar, context);
    auto session = rexxar.session.character;
    auto map = context.map(0);
    auto beast = context.summonCreature(map, wolf, Position(-8947, -132.49f, 83.53f, 0), TempSpawnType.dead, 0, 0);
    auto tame = effectSpell(spellTameBeastDone, 55);
    session.pets.tameCreature(&tame, beast.guid);
    assert(session.pets.ownPet !is null);
    rexxar.read();

    import dmangos.world.combat.unit : Blow, UnitRef;

    session.sufferDamage(UnitRef.init, 1_000_000, Blow.spell());
    assert(session.pets.ownPet is null, "gone with its owner");
    session.death.bringBack(1.0f);
    assert(session.pets.ownPet !is null && session.pets.ownPet.template_.entry == wolf, "back with its owner");
}

/**
 * Pet training: a teaching spell cast at the pet teaches it (and costs it its training points); the hunter learns a
 * noted teaching spell as the pet uses its ability, one time in ten; the training points field as the client reads it.
 */
unittest
{
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.spells.casting : SpellCastResult;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.clientversion : isWotlk;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    auto rexxar = loggedIn(context, db, 7, "Rexxar", Position(-8949.95f, -132.49f, 83.53f, 0), AccountLevel.player,
        raceOrc);
    rexxar.read();
    addPetData(&rexxar, context);
    auto session = rexxar.session.character;
    auto map = context.map(0);
    auto beast = context.summonCreature(map, wolf, Position(-8947, -132.49f, 83.53f, 0), TempSpawnType.dead, 0, 0);
    auto tame = effectSpell(spellTameBeastDone, 55);
    session.pets.tameCreature(&tame, beast.guid);
    auto pet = session.pets.ownPet;
    auto state = pet.petData;
    rexxar.read();

    // Taught a spell (no training points asked for it here): it knows it.
    enum uint bite = 97001, teachBite = 97002;
    context.worldData.spells.byId[bite] = testSpell(bite, 2, 6, 10);
    assert(session.pets.canTeach(bite) == SpellCastResult.ok);
    session.pets.teach(bite);
    assert(state.knows(bite));

    // Noted as taught by `teachBite`: the hunter learns it as the pet bites, sooner or later.
    context.worldData.spells.byId[teachBite] = testSpell(teachBite, 36, 5, 0);
    state.teachSpells = "97001 97002 0 0 0 0 0 0 ";
    auto me = cast(PlayerState) rexxar.session.state;
    foreach (_; 0 .. 300)
    {
        session.pets.castSpell(bite);
        if (me.knowsSpell(teachBite))
            break;
    }
    assert(me.knowsSpell(teachBite) && state.teachSpells == "0 0 0 0 0 0 0 0 ", "learned, and no longer noted");

    static if (!isWotlk) // Wrath has no training points field.
    {
        import dmangos.world.objects.updatefields : UNIT_TRAINING_POINTS;

        // The field: points to spend as their complement less one, a debt as it is.
        context.worldData.spells.byId[97003] = testSpell(97003, 2, 6, 10);
        context.worldData.spells.byId[97004] = testSpell(97004, 2, 6, 10);
        state.trainingPoints = 5;
        session.pets.teach(97003);
        assert(pet.values.get!UNIT_TRAINING_POINTS == cast(uint)-6);
        state.trainingPoints = -10;
        session.pets.teach(97004);
        assert(pet.values.get!UNIT_TRAINING_POINTS == 10);
    }

    // Four distinct active abilities. Replacing a rank and learning a passive use no additional slot.
    import dmangos.world.spells : SpellChainNode, spellAttrPassive;
    state.spells = null;
    state.bar = ActionBar.initial();
    foreach (uint id; 97101 .. 97108)
        context.worldData.spells.byId[id] = testSpell(id, 2, 6, 10);
    foreach (uint id; 97101 .. 97105)
        session.pets.teach(id);
    const balance = state.trainingPoints;
    assert(session.pets.canTeach(97105) == SpellCastResult.tooManySkills);
    session.pets.teach(97105);
    assert(!state.knows(97105) && state.trainingPoints == balance);
    context.worldData.spells.chains[97106] = SpellChainNode(97101, 97101, 2, 0);
    session.pets.teach(97106);
    context.worldData.spells.edit(97107).attributes |= spellAttrPassive;
    session.pets.teach(97107);
    assert(state.knows(97106) && state.knows(97107) && !state.knows(97101));
    assert(buttonAction(state.bar.buttons[barSpellStart]) == 97106);
    assert(session.pets.canTeach(97101) == SpellCastResult.lowCastLevel);

    // Charge belongs to the boar skill line. Growl belongs to the shared pet skill line.
    import dmangos.world.data.clientdata : creatureFamilyFormat, skillLineAbilityFormat;
    import dmangos.dbc : buildDbc;
    uint[] wolfFamily = new uint[creatureFamilyFormat.length], boarFamily = wolfFamily.dup;
    wolfFamily[0] = 1; wolfFamily[5] = 208; wolfFamily[6] = 270;
    boarFamily[0] = 5; boarFamily[5] = 211; boarFamily[6] = 270;
    context.editClientData.creatureFamilies = typeof(context.editClientData.creatureFamilies).parse(
        buildDbc(creatureFamilyFormat, [wolfFamily, boarFamily]), "CreatureFamily.dbc");
    uint[] charge = new uint[skillLineAbilityFormat.length], growl = charge.dup;
    charge[0] = 1; charge[1] = 211; charge[2] = 7371;
    growl[0] = 2; growl[1] = 270; growl[2] = 2649;
    context.editClientData.skillLineAbilities = typeof(context.editClientData.skillLineAbilities).parse(
        buildDbc(skillLineAbilityFormat, [charge, growl]), "SkillLineAbility.dbc");
    context.editClientData.buildIndexes();
    state.spells = null;
    state.bar = ActionBar.initial();
    foreach (uint id; [7371, 2649])
        context.worldData.spells.byId[id] = testSpell(id, 2, 6, 10);
    assert(session.pets.canTeach(7371) == SpellCastResult.badTargets);
    session.pets.teach(7371);
    assert(!state.knows(7371));
    assert(session.pets.canTeach(2649) == SpellCastResult.ok);
}

/// A hostile creature notices a pet that comes within its aggro radius, and attacks it.
unittest
{
    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    auto rexxar = loggedIn(context, db, 7, "Rexxar", Position(-8949.95f, -132.49f, 83.53f, 0), AccountLevel.player,
        raceOrc);
    rexxar.read();
    addPetData(&rexxar, context);
    auto session = rexxar.session.character;
    auto map = context.map(0);
    auto beast = context.summonCreature(map, wolf, Position(-8947, -132.49f, 83.53f, 0), TempSpawnType.dead, 0, 0);
    auto tame = effectSpell(spellTameBeastDone, 55);
    session.pets.tameCreature(&tame, beast.guid);
    auto pet = session.pets.ownPet;
    rexxar.read();

    context.worldData.creatureTemplates.edit(boar).detection = 20; // its aggro radius
    auto boar = context.summonCreature(map, boar, Position(-8940, -132.49f, 83.53f, 0), TempSpawnType.dead, 0, 0);
    assert(boar.ai.currentVictim == 0);
    map.objectRelocated(pet);
    assert(boar.ai.currentVictim == pet.guid, "the boar goes for the pet");
}

/// A pet keeps its victim across a region handoff. Damage and threat belong to the pet, rewards to its owner.
unittest
{
    import dmangos.cluster.protocol : CreatureSwing, KillShare, decode;
    import dmangos.serialization : serialize;
    import dmangos.world.creatures.creature : CreatureSpawn;
    import dmangos.world.core.defines : UnitFlags;
    import dmangos.world.core.grid : cellKeyAt;
    import dmangos.world.cluster.replication : encodePlayerState, encodeState;

    auto db = newDatabase();
    auto home = newCreationContext(db), first = newCreationContext(db), second = newCreationContext(db);
    home.nodeId = 1;
    first.nodeId = 2;
    second.nodeId = 3;
    CreatureSwing[] swings, replies;
    home.cluster.sendCreatureSwing = (ushort peer, const ref CreatureSwing swing) {
        assert(peer == swing.destination && !swing.reply);
        ByteWriter payload;
        serialize(payload, swing);
        swings ~= decode!CreatureSwing(payload.data);
        return true;
    };
    foreach (context; [first, second])
        context.cluster.sendCreatureSwing = (ushort peer, const ref CreatureSwing swing) {
            assert(peer == home.nodeId && swing.reply);
            replies ~= cast(CreatureSwing) swing;
            return true;
        };
    KillShare[] rewards;
    second.cluster.killShareElsewhere = (ushort peer, const ref KillShare share) {
        assert(peer == home.nodeId);
        rewards ~= share;
    };

    const start = Position(-8949.95f, -132.49f, 83.53f, 0);
    auto rexxar = loggedIn(home, db, 7, "Rexxar", start, AccountLevel.player, raceOrc);
    foreach (context; [home, first, second])
        addPetData(&rexxar, context);
    auto hunter = rexxar.session.character;
    auto here = home.map(0), oldRegion = first.map(0), newRegion = second.map(0);
    auto beast = home.summonCreature(here, wolf, start, TempSpawnType.dead, 0, 0);
    auto tame = effectSpell(spellTameBeastDone, 55);
    hunter.pets.tameCreature(&tame, beast.guid);
    auto pet = hunter.pets.ownPet;
    assert(pet !is null);
    pet.values.set!UNIT_FIELD_MINDAMAGE(8.0f);
    pet.values.set!UNIT_FIELD_MAXDAMAGE(8.0f);
    pet.values.setPower(4, 500_000u);

    auto at = pet.position;
    at.x += 2;
    const cell = cellKeyAt(at.x, at.y);
    const spawn = CreatureSpawn(91_090, boar, 0, at.x, at.y, at.z, 0);
    second.worldData.creatureSpawns ~= spawn;
    auto target = first.creatureFactory.make(&spawn);
    target.values.setHealth(16u);
    target.values.set!UNIT_FIELD_RESISTANCES(0, 0u);
    oldRegion.addObject(target);
    const guid = target.guid;
    const petCell = cellKeyAt(pet.position.x, pet.position.y);
    foreach (map; [oldRegion, newRegion])
        map.replicaCreated(home.nodeId, petCell, pet.guid, encodeState(pet, 0));
    const playerGuid = hunter.state.guid;
    newRegion.replicaCreated(home.nodeId, cellKeyAt(start.x, start.y), playerGuid, encodePlayerState(hunter.state, 0));
    here.replicaCreated(first.nodeId, cell, guid, encodeState(target, 0));

    ByteWriter command;
    command.put(pet.guid);
    command.put(actionButton(CommandState.attack, ActiveState.command));
    command.put(guid);
    rexxar.write(Opcode.CMSG_PET_ACTION, command.data);
    assert(pet.ai.currentVictim == guid);
    pet.ai.update(50);
    assert(swings.length == 1 && swings[0].destination == first.nodeId);
    oldRegion.random.seed(20_261_121);
    first.remoteSpells.creatureSwingArrived(home.nodeId, swings[0]);
    first.remoteSpells.creatureSwingArrived(home.nodeId, swings[0]);
    assert(target.values.health == 8 && replies.length == 1);
    assert(target.ai.threatOf(pet.guid) == 8 && target.ai.threatOf(playerGuid) == 0
        && target.ai.currentVictim == pet.guid && target.lootRecipient == playerGuid);

    pet.ai.update(2000);
    assert(swings.length == 2 && swings[1].destination == first.nodeId);
    const bundle = oldRegion.releaseCreatureLoan(guid, second.nodeId, &first.migrants.saveMigrant);
    assert(bundle.length && oldRegion.isReplica(guid));
    newRegion.migrateIn(bundle, &second.migrants.restoreMigrant);
    auto arrived = newRegion.creatureAt(guid);
    assert(arrived !is null && arrived.values.health == 8);
    assert(arrived.ai.threatOf(pet.guid) == 8 && arrived.ai.currentVictim == pet.guid
        && arrived.lootRecipient == playerGuid);
    first.remoteSpells.creatureSwingArrived(home.nodeId, swings[1]);
    second.remoteSpells.creatureSwingArrived(home.nodeId, swings[0]);
    second.remoteSpells.creatureSwingArrived(home.nodeId, swings[1]);
    assert(arrived.values.health == 8 && replies.length == 1);

    here.replicaRemoved(first.nodeId, guid);
    pet.ai.update(100);
    assert(pet.ai.currentVictim == guid && swings.length == 2);
    here.replicaCreated(second.nodeId, cell, guid, encodeState(arrived, 0));
    home.remoteSpells.creatureSwingArrived(first.nodeId, replies[0]); // the already accepted first swing can still reply
    pet.ai.update(2000);
    assert(swings.length == 3 && swings[2].destination == second.nodeId);
    newRegion.random.seed(20_261_121);
    second.remoteSpells.creatureSwingArrived(home.nodeId, swings[2]);
    second.remoteSpells.creatureSwingArrived(home.nodeId, swings[2]);
    assert(!arrived.alive && replies.length == 2 && rewards.length == 1);
    assert(rewards[0].target == playerGuid && rewards[0].victim == guid && rewards[0].xp > 0);

    auto opponent = loggedIn(second, db, 9, "Anduin", at);
    auto defender = opponent.session.character;
    const enemy = defender.state.guid;
    apart(home, hunter, pet, defender);
    const flags = defender.state.values.unitFlags;
    defender.state.values.set!UNIT_FIELD_FLAGS(flags | UnitFlags.pvp);
    here.replicaCreated(second.nodeId, cell, enemy, encodePlayerState(defender.state, 0));
    defender.state.values.set!UNIT_FIELD_FLAGS(flags & ~UnitFlags.pvp); // the pet's node still sees the flag
    defender.state.values.setMaxHealth(100u);
    defender.state.values.setHealth(100u);
    defender.state.stats.resistances[0] = 0;
    command.clear();
    command.put(pet.guid);
    command.put(actionButton(CommandState.attack, ActiveState.command));
    command.put(enemy);
    rexxar.write(Opcode.CMSG_PET_ACTION, command.data);
    pet.ai.update(2000);
    assert(swings.length == 4 && swings[3].target == enemy);
    second.remoteSpells.creatureSwingArrived(home.nodeId, swings[3]);
    assert(defender.state.values.health == 100 && replies.length == 2);

    defender.state.values.set!UNIT_FIELD_FLAGS(flags | UnitFlags.pvp);
    defender.state.values.setByte!UNIT_FIELD_BYTES_1(0, 1);
    pet.ai.update(2000);
    assert(swings.length == 5);
    newRegion.random.seed(20_261_121);
    second.remoteSpells.creatureSwingArrived(home.nodeId, swings[4]);
    second.remoteSpells.creatureSwingArrived(home.nodeId, swings[4]);
    assert(defender.state.values.health == 84 && replies.length == 3 && replies[2].targetPvP);
    home.remoteSpells.creatureSwingArrived(second.nodeId, replies[2]);
    assert(hunter.pvp.isPvP && hunter.pvp.isPvPContested, "the pet's owner receives the PvP flag and contested status");
}

/// Controlled creatures fight across a handoff, and swings from an expired control or summon are rejected.
unittest
{
    import dmangos.cluster.protocol : CreatureSwing, KillShare, SwingRetaliation, decode;
    import dmangos.serialization : serialize;
    import dmangos.world.creatures.creature : CreatureSpawn;
    import dmangos.world.core.defines : UnitFlags;
    import dmangos.world.core.grid : cellKeyAt;
    import dmangos.world.cluster.replication : encodePlayerState, encodeState;
    import dmangos.world.spells.casting : SpellTargets;
    import dmangos.world.spells.ids : SpellEffect;

    foreach (charm; [true, false])
    {
        auto db = newDatabase();
        auto home = newCreationContext(db), first = newCreationContext(db), second = newCreationContext(db);
        home.nodeId = 1;
        first.nodeId = 2;
        second.nodeId = 3;
        CreatureSwing[] swings, replies, counters, counterReplies;
        home.cluster.sendCreatureSwing = (ushort peer, const ref CreatureSwing swing) {
            if (swing.reply)
            {
                counterReplies ~= cast(CreatureSwing) swing;
                return true;
            }
            assert(peer == swing.destination);
            ByteWriter payload;
            serialize(payload, swing);
            swings ~= decode!CreatureSwing(payload.data);
            return true;
        };
        foreach (context; [first, second])
            context.cluster.sendCreatureSwing = (ushort peer, const ref CreatureSwing swing) {
                assert(peer == home.nodeId);
                if (swing.reply)
                    replies ~= cast(CreatureSwing) swing;
                else
                    counters ~= cast(CreatureSwing) swing;
                return true;
            };
        KillShare[] rewards;
        second.cluster.killShareElsewhere = (ushort peer, const ref KillShare share) {
            assert(peer == home.nodeId);
            rewards ~= share;
        };

        const start = Position(-8949.95f, -132.49f, 83.53f, 0);
        auto client = loggedIn(home, db, 7, "Rexxar", start, AccountLevel.player, raceOrc);
        foreach (context; [home, first, second])
            addPetData(&client, context);
        auto player = client.session.character;
        auto here = home.map(0), oldRegion = first.map(0), newRegion = second.map(0);
        auto control = effectSpell(91_095, cast(uint) SpellEffect.summonGuardian, wolf);
        Creature attacker;
        if (charm)
        {
            attacker = home.summonCreature(here, wolf, start, TempSpawnType.dead, 0, 0);
            player.pets.takeCharm(attacker, &control, false);
            assert(player.pets.charmed is attacker);
        }
        else
        {
            const targets = SpellTargets.init;
            player.guardians.summonGuardianEffect(&control, 0, 1, targets, false, 0, false);
            attacker = player.guardians.ownGuardians()[0];
            client.write(Opcode.CMSG_TOGGLE_PVP, cast(const(ubyte)[]) [1]);
            assert(attacker.values.unitFlags & UnitFlags.pvp);
        }
        const controller = player.state.guid;
        assert(attacker.meleeController == controller && highGuidOf(attacker.guid) == HighGuid.unit);
        attacker.values.set!UNIT_FIELD_MINDAMAGE(8.0f);
        attacker.values.set!UNIT_FIELD_MAXDAMAGE(8.0f);
        attacker.values.setPower(4, 500_000u);
        auto at = attacker.position;
        at.x += 2;
        const cell = cellKeyAt(at.x, at.y);
        const spawn = CreatureSpawn(91_096, boar, 0, at.x, at.y, at.z, 0);
        second.worldData.creatureSpawns ~= spawn;
        auto target = first.creatureFactory.make(&spawn);
        target.values.setHealth(24u);
        target.values.set!UNIT_FIELD_RESISTANCES(0, 0u);
        oldRegion.addObject(target);
        const guid = target.guid;
        const attackCell = cellKeyAt(attacker.position.x, attacker.position.y);
        foreach (remote; [oldRegion, newRegion])
            remote.replicaCreated(home.nodeId, attackCell, attacker.guid, encodeState(attacker, 0));
        newRegion.replicaCreated(home.nodeId, cellKeyAt(start.x, start.y), controller, encodePlayerState(player.state, 0));
        here.replicaCreated(first.nodeId, cell, guid, encodeState(target, 0));

        void commandAttack(ulong enemy)
        {
            ByteWriter command;
            command.put(attacker.guid);
            command.put(actionButton(CommandState.attack, ActiveState.command));
            command.put(enemy);
            client.write(Opcode.CMSG_PET_ACTION, command.data);
        }
        if (charm)
            commandAttack(guid);
        else
            player.pets.assistAgainst(guid);
        assert(attacker.ai.currentVictim == guid);
        attacker.ai.update(50);
        assert(swings.length == 1 && swings[0].controller == controller && swings[0].destination == first.nodeId);
        oldRegion.random.seed(20_261_121);
        first.remoteSpells.creatureSwingArrived(home.nodeId, swings[0]);
        first.remoteSpells.creatureSwingArrived(home.nodeId, swings[0]);
        assert(target.values.health == 16 && replies.length == 1);
        assert(target.ai.currentVictim == attacker.guid && target.ai.threatOf(attacker.guid) == 8
            && target.ai.threatOf(controller) == 0 && target.lootRecipient == controller);
        target.ai.update(50);
        assert(counters.length == 1 && counters[0].controller == 0 && counters[0].target == attacker.guid);
        here.random.seed(20_261_121);
        const beforeCounter = attacker.values.health;
        home.remoteSpells.creatureSwingArrived(first.nodeId, counters[0]);
        home.remoteSpells.creatureSwingArrived(first.nodeId, counters[0]);
        assert(counterReplies.length == 1 && attacker.values.health < beforeCounter);

        attacker.ai.update(2000);
        assert(swings.length == 2);
        const bundle = oldRegion.migrateOut((ulong key) => key == cell, second.nodeId, &first.migrants.saveMigrant);
        assert(oldRegion.isReplica(guid));
        newRegion.migrateIn(bundle, &second.migrants.restoreMigrant);
        auto arrived = newRegion.creatureAt(guid);
        assert(arrived !is null && arrived.ai.currentVictim == attacker.guid
            && arrived.ai.threatOf(attacker.guid) == 8 && arrived.lootRecipient == controller);
        first.remoteSpells.creatureSwingArrived(home.nodeId, swings[1]);
        second.remoteSpells.creatureSwingArrived(home.nodeId, swings[1]);
        assert(arrived.values.health == 16 && replies.length == 1);

        here.replicaRemoved(first.nodeId, guid);
        attacker.ai.update(100);
        assert(attacker.ai.currentVictim == guid && swings.length == 2);
        here.replicaCreated(second.nodeId, cell, guid, encodeState(arrived, 0));
        attacker.ai.update(2000);
        assert(swings.length == 3 && swings[2].destination == second.nodeId);
        newRegion.random.seed(20_261_121);
        second.remoteSpells.creatureSwingArrived(home.nodeId, swings[2]);
        second.remoteSpells.creatureSwingArrived(home.nodeId, swings[2]);
        assert(arrived.values.health == 8 && replies.length == 2);
        attacker.ai.update(2000);
        assert(swings.length == 4);
        newRegion.random.seed(20_261_121);
        second.remoteSpells.creatureSwingArrived(home.nodeId, swings[3]);
        assert(!arrived.alive && rewards.length == 1 && rewards[0].target == controller && rewards[0].victim == guid);

        auto opponent = loggedIn(second, db, 9, "Anduin", at);
        opponent.write(Opcode.CMSG_TOGGLE_PVP, cast(const(ubyte)[]) [1]);
        auto enemy = opponent.session.character;
        const enemyGuid = enemy.state.guid;
        apart(home, player, attacker, enemy);
        here.replicaCreated(second.nodeId, cell, enemyGuid, encodePlayerState(enemy.state, 0));
        if (charm)
            commandAttack(enemyGuid);
        else
        {
            // The replica of the last target is still alive on the attacker's node.
            here.replicaRemoved(second.nodeId, guid);
            attacker.ai.update(2100);
            player.pets.assistAgainst(enemyGuid);
        }
        attacker.ai.update(2000);
        assert(swings.length == 5 && swings[4].target == enemyGuid);
        if (charm)
        {
            player.pets.endCharm();
            assert(!attacker.meleeController && attacker.ai.currentVictim != enemyGuid);
            newRegion.replicaCreated(home.nodeId, attackCell, attacker.guid, encodeState(attacker, 0));
            // An old accepted reply must also stay invalid if the same player starts a new charm.
            player.pets.takeCharm(attacker, &control, false);
            auto late = replies[$ - 1];
            late.retaliation = [SwingRetaliation(5, 0)];
            const health = attacker.values.health;
            home.remoteSpells.creatureSwingArrived(second.nodeId, late);
            assert(attacker.values.health == health);
        }
        else
        {
            player.guardians.removeGuardians(true);
            assert(here.findObject(attacker.guid) is null);
            newRegion.replicaRemoved(home.nodeId, attacker.guid);
        }
        const health = enemy.state.values.health;
        second.remoteSpells.creatureSwingArrived(home.nodeId, swings[4]);
        assert(enemy.state.values.health == health && replies.length == 3);
    }
}

/**
 * Totems: one summoned stands beside its owner with the owner's level and its health; a passive one's aura reaches
 * its owner; a second of the same element replaces the first; they go when their owner dies.
 */
unittest
{
    import core.time : msecs;
    import dmangos.dbc : buildDbc;
    import dmangos.world.spells.auras : AuraType;
    import dmangos.world.data.clientdata : spellDurationFormat, spellRadiusFormat;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.spells.casting : ImplicitTarget;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.combat.unit : Blow, UnitRef;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    import dmangos.bytes : bits = floatBits;
    context.editClientData.spellRadii = typeof(context.editClientData.spellRadii).parse(buildDbc(spellRadiusFormat,
        [[1u, bits(30), 0, 0]]), "SpellRadius.dbc");
    context.editClientData.spellDurations = typeof(context.editClientData.spellDurations).parse(buildDbc(spellDurationFormat,
        [[1u, 120_000, 0, 120_000]]), "SpellDuration.dbc");
    auto thrall = loggedIn(context, db, 7, "Thrall", Position(-8949.95f, -132.49f, 83.53f, 0), AccountLevel.player,
        raceOrc);
    thrall.read();
    addPetData(&thrall, context);
    auto session = thrall.session.character;
    auto me = cast(PlayerState) thrall.session.state;
    enum uint totemEntry = 5873, totemAura = 97400, summon = 97401;
    auto t = petTemplate(totemEntry, "Stoneskin Totem", false);
    context.worldData.creatureTemplates[totemEntry] = t;
    context.worldData.pets.controlSpells[totemEntry] = [totemAura, 0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u, 0u];
    context.worldData.spells.byId[totemAura] = testSpell(totemAura, 35, ImplicitTarget.caster, 10);
    context.worldData.spells.edit(totemAura).casting.applyAuraName[0] = AuraType.modResistance;
    context.worldData.spells.edit(totemAura).casting.radiusIndex[0] = 1;
    context.worldData.spells.byId[summon] = testSpell(summon, 88, ImplicitTarget.caster, 5); // the earth slot
    context.worldData.spells.edit(summon).miscValue[0] = totemEntry;
    context.worldData.spells.edit(summon).casting.durationIndex = 1;

    session.spells.castTriggeredAt(summon, 0);
    auto totem = cast(Creature) context.map(0).findObject(session.pets.totems[1]);
    assert(totem !is null && totem.totemOwner == me.guid && totem.values.health == 5);
    assert(totem.values.level == me.data.level && totem.auras.find(totemAura) !is null);
    session.auras.updateArea(1000.msecs);
    auto given = me.auras.find(totemAura);
    assert(given !is null && given.caster == totem.guid, "its aura on its owner");

    session.spells.castTriggeredAt(summon, 0);
    assert(context.map(0).findObject(totem.guid) is null && session.pets.totems[1] != totem.guid, "replaced");
    session.auras.updateArea(1000.msecs);
    const second = session.pets.totems[1];
    assert(me.auras.find(totemAura) !is null && me.auras.find(totemAura).caster == second, "the new one's");

    session.sufferDamage(UnitRef.init, 1_000_000, Blow.spell());
    assert(context.map(0).findObject(second) is null, "gone with its owner");
}

/// Untraining a pet: its taught spells go for 10 silver; done again the same day, 50.
unittest
{
    import dmangos.bytes : ByteWriter;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.spells.spellhandlers : testSpell;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto rexxar = loggedIn(context, db, 7, "Rexxar", Position(-8949.95f, -132.49f, 83.53f, 0), AccountLevel.player,
        raceOrc);
    rexxar.read();
    addPetData(&rexxar, context);
    auto session = rexxar.session.character;
    auto map = context.map(0);
    auto beast = context.summonCreature(map, wolf, Position(-8947, -132.49f, 83.53f, 0), TempSpawnType.dead, 0, 0);
    auto tame = effectSpell(spellTameBeastDone, 55);
    session.pets.tameCreature(&tame, beast.guid);
    auto pet = session.pets.ownPet;
    auto state = pet.petData;
    foreach (uint id; [97501, 97502])
    {
        context.worldData.spells.byId[id] = testSpell(id, 2, 6, 10);
        session.pets.teach(id);
    }
    auto me = cast(PlayerState) rexxar.session.state;
    me.receive(Copper(10_000));
    const money = me.money;
    rexxar.read();
    ByteWriter w;
    w.put(pet.guid);
    rexxar.write(Opcode.CMSG_PET_UNLEARN, w.data);
    assert(!state.knows(97501) && !state.knows(97502) && me.money == money - Copper(1000), "for 10 silver");
    foreach (uint id; [97501, 97502])
        session.pets.teach(id);
    rexxar.write(Opcode.CMSG_PET_UNLEARN, w.data);
    assert(me.money == money - Copper(1000) - Copper(5000), "then 50");
}

/**
 * The owner's view of its pet's casts: a refused one says why (`SMSG_CAST_RESULT`), one cast shows its cooldown on
 * the bar (`SMSG_SPELL_COOLDOWN`) and is not cast again till then; mounting greys the bar out (`SMSG_PET_MODE`).
 */
unittest
{
    import dmangos.world.spells.auras : AuraType, makeAura;
    import dmangos.world.data.database : PetSpellRecord;
    import dmangos.world.character.mounting : petModeDisableActions;
    import dmangos.world.spells.casting : SpellCastResult, SpellTargets, TargetFlags;
    import dmangos.protocol.spell : castResultPacket;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.spells.ids : SpellEffect;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto gul = loggedIn(context, db, 7, "Guldan", Position(-8949.95f, -132.49f, 83.53f, 0), AccountLevel.player,
        raceHuman, 0, 1, (ref c) { c.classId = classMage; });
    gul.read();
    addPetData(&gul, context);
    auto session = gul.session.character;
    enum uint firebolt = 97_801, horse = 97_802;
    context.worldData.spells.byId[firebolt] = testSpell(firebolt, SpellEffect.dummy, 1, 0);
    context.worldData.spells.edit(firebolt).recoveryTime = 1600;
    context.worldData.spells.byId[horse] = testSpell(horse, 6, 1, 0);
    context.worldData.spells.edit(horse).casting.applyAuraName[0] = AuraType.mounted;
    context.worldData.spells.edit(horse).miscValue[0] = creatureInnkeeper;
    auto summonImp = effectSpell(spellSummonImp, 56, imp);
    session.pets.summonEffect(&summonImp, 0);
    auto pet = session.pets.ownPet;
    pet.petData.spells ~= PetSpellRecord(firebolt, ActiveState.passive);
    gul.read();
    ubyte[] castAt(ulong target)
    {
        ByteWriter w;
        w.put(pet.guid);
        w.put(firebolt);
        SpellTargets(TargetFlags.unit, target).write(w);
        return w.data.dup;
    }

    gul.write(Opcode.CMSG_PET_CAST_SPELL, castAt(0xF130_0000_0000_9999UL)); // nobody there
    assert(bodyOf(gul.read(), Opcode.SMSG_CAST_RESULT) == castResultPacket(firebolt, SpellCastResult.badTargets).body_);
    gul.write(Opcode.CMSG_PET_CAST_SPELL, castAt(pet.guid));
    auto cooldown = ByteReader(bodyOf(gul.read(), Opcode.SMSG_SPELL_COOLDOWN));
    assert(cooldown.read!ulong == pet.guid && cooldown.read!uint == firebolt && cooldown.read!uint == 1600);
    gul.write(Opcode.CMSG_PET_CAST_SPELL, castAt(pet.guid));
    assert(gul.read().length == 0, "not ready: nothing said");

    // Mounted: the pet's bar greyed out; off the mount, its own mode again.
    session.auras.add(makeAura(context.worldData.spells.spell(horse), session.state.guid, 1, -1, Yes.positive, [0, 0, 0]));
    auto mode = ByteReader(bodyOf(gul.read(), Opcode.SMSG_PET_MODE));
    assert(mode.read!ulong == pet.guid && mode.read!uint == petModeDisableActions);
    session.mounting.dismount();
    mode = ByteReader(bodyOf(gul.read(), Opcode.SMSG_PET_MODE));
    assert(mode.read!ulong == pet.guid && mode.read!uint != petModeDisableActions);
}

/**
 * A pet's category cooldowns (`Creature::AddCooldown` with the spell's category): Growl and Cower as
 * spell_template has them (2649 and 1742: RecoveryTime 0, Category 82, CategoryRecoveryTime 5000) wait together,
 * and Growl again is not ready though it has no cooldown of its own.
 */
unittest
{
    import dmangos.world.data.database : PetSpellRecord;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.spells.ids : SpellEffect;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto gul = loggedIn(context, db, 7, "Guldan", Position(-8949.95f, -132.49f, 83.53f, 0), AccountLevel.player,
        raceHuman, 0, 1, (ref c) { c.classId = classMage; });
    gul.read();
    addPetData(&gul, context);
    auto session = gul.session.character;
    enum uint growl = 2649, cower = 1742;
    foreach (id; [growl, cower])
    {
        context.worldData.spells.byId[id] = testSpell(id, SpellEffect.dummy, 1, 0); // on itself, as a stand-in
        with (*context.worldData.spells.edit(id))
        {
            recoveryTime = 0;
            category = 82;
            categoryRecoveryTime = 5000;
        }
    }
    auto summonImp = effectSpell(spellSummonImp, 56, imp);
    session.pets.summonEffect(&summonImp, 0);
    auto pet = session.pets.ownPet;
    pet.petData.spells ~= [PetSpellRecord(growl, ActiveState.passive), PetSpellRecord(cower, ActiveState.passive)];
    gul.read();
    ubyte[] castAt(uint spell)
    {
        ByteWriter w;
        w.put(pet.guid);
        w.put(spell);
        SpellTargets(TargetFlags.unit, pet.guid).write(w);
        return w.data.dup;
    }

    gul.write(Opcode.CMSG_PET_CAST_SPELL, castAt(growl));
    assert(bodyOf(gul.read(), Opcode.SMSG_SPELL_COOLDOWN) !is null, "Growl cast");
    gul.write(Opcode.CMSG_PET_CAST_SPELL, castAt(cower));
    assert(gul.read().length == 0, "Cower waits on Growl's category");
    assert(!pet.ai.petSpellReady(context.worldData.spells.spell(cower)));
    gul.write(Opcode.CMSG_PET_CAST_SPELL, castAt(growl));
    assert(gul.read().length == 0, "Growl too");
}

/// A creature's area strikes a player's pet in it, as it strikes the player (CMaNGOS: any unit it may attack), and
/// spares a creature of its own faction beside it.
unittest
{
    import dmangos.bytes : floatBits;
    import dmangos.scripting.api : ActionResult;
    import dmangos.world.data.clientdata : spellRadiusFormat;
    import dmangos.world.spells.casting : spellAttrEx3AlwaysHit;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.spells.ids : ImplicitTarget, SpellEffect;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    uint[spellRadiusFormat.length] radiusRow;
    radiusRow[0] = 1;
    radiusRow[1] = floatBits(20);
    context.editClientData.spellRadii = typeof(context.editClientData.spellRadii).parse(buildDbc(spellRadiusFormat, [radiusRow[]]),
        "SpellRadius.dbc");
    auto rexxar = loggedIn(context, db, 7, "Rexxar", Position(-8949.95f, -132.49f, 83.53f, 0), AccountLevel.player,
        raceOrc);
    rexxar.read();
    addPetData(&rexxar, context);
    auto session = rexxar.session.character;
    auto map = context.map(0);
    auto beast = context.summonCreature(map, wolf, Position(-8947, -132.49f, 83.53f, 0), TempSpawnType.dead, 0, 0);
    auto tame = effectSpell(spellTameBeastDone, 55);
    session.pets.tameCreature(&tame, beast.guid);
    auto pet = session.pets.ownPet;
    assert(pet !is null && pet.ai.relatingOf.playerControlled);

    enum uint nova = 97901;
    auto spell = testSpell(nova, SpellEffect.schoolDamage, ImplicitTarget.casterSource, 30);
    spell.casting.implicitTargetB[0] = ImplicitTarget.enemiesAroundSource;
    spell.casting.radiusIndex[0] = 1;
    spell.casting.attributesEx3 |= spellAttrEx3AlwaysHit; // no miss to make the test a roll
    context.worldData.spells.byId[nova] = spell;
    auto caster = context.summonCreature(map, boar, Position(-8945, -132.49f, 83.53f, 0), TempSpawnType.dead, 0, 0);
    auto neighbour = context.summonCreature(map, boar, Position(-8944, -130, 83.53f, 0), TempSpawnType.dead, 0, 0);
    const petHealth = pet.values.health, neighbourHealth = neighbour.values.health;
    assert(caster.ai.castFor(nova, caster.guid, Yes.triggered) == ActionResult.ok);
    assert(pet.values.health < petHealth, "the pet struck");
    assert(neighbour.values.health == neighbourHealth, "its friend not");
}

/**
 * A creature's area at its own place (`TARGET_LOCATION_CASTER_DEST`, then the enemies there: a Torch, a Starfall) is
 * around itself even when it is cast at a player away from it, as CMaNGOS's: the cast's unit gives no destination.
 */
unittest
{
    import dmangos.bytes : floatBits;
    import dmangos.scripting.api : ActionResult;
    import dmangos.world.data.clientdata : spellRadiusFormat;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.spells.ids : ImplicitTarget, SpellEffect;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    uint[spellRadiusFormat.length] radiusRow;
    radiusRow[0] = 1;
    radiusRow[1] = floatBits(3);
    context.editClientData.spellRadii = typeof(context.editClientData.spellRadii).parse(buildDbc(spellRadiusFormat, [radiusRow[]]),
        "SpellRadius.dbc");
    auto rexxar = loggedIn(context, db, 7, "Rexxar", Position(-8949.95f, -132.49f, 83.53f, 0), AccountLevel.player,
        raceOrc);
    rexxar.read();
    addPetData(&rexxar, context);
    auto session = rexxar.session.character;
    auto map = context.map(0);
    auto beast = context.summonCreature(map, wolf, Position(-8943, -132.49f, 83.53f, 0), TempSpawnType.dead, 0, 0);
    auto tame = effectSpell(spellTameBeastDone, 55);
    session.pets.tameCreature(&tame, beast.guid);
    auto pet = session.pets.ownPet;

    enum uint torch = 97903;
    auto spell = testSpell(torch, SpellEffect.schoolDamage, ImplicitTarget.locationCasterDest, 30);
    spell.casting.implicitTargetB[0] = ImplicitTarget.enemiesAroundDest;
    spell.casting.radiusIndex[0] = 1;
    spell.casting.attributesEx3 |= imported!"dmangos.world.spells.casting".spellAttrEx3AlwaysHit;
    context.worldData.spells.byId[torch] = spell;
    // Beyond the pet, away from Rexxar: the pet in its area (3 yards), Rexxar out of it.
    import std.math : sqrt;

    const by = pet.position, me = session.state.position;
    float dx = by.x - me.x, dy = by.y - me.y;
    const apart = sqrt(dx * dx + dy * dy);
    if (apart < 0.5f)
        dx = 1, dy = 0;
    else
        dx /= apart, dy /= apart;
    auto caster = context.summonCreature(map, boar, Position(by.x + 2.5f * dx, by.y + 2.5f * dy, by.z, 0), TempSpawnType.dead,
        0, 0);
    const cx = caster.position.x - me.x, cy = caster.position.y - me.y;
    assert(cx * cx + cy * cy > 3.2f * 3.2f, "Rexxar out of its area");
    const petHealth = pet.values.health, playerHealth = session.state.values.health;
    assert(caster.ai.castFor(torch, session.state.guid, Yes.triggered) == ActionResult.ok);
    assert(pet.values.health < petHealth, "the pet beside it struck");
    assert(session.state.values.health == playerHealth, "the player it was cast at, five yards off, not");
}

/**
 * A creature's spell at the enemies around itself (`TARGET_ENUM_UNITS_ENEMY_WITHIN_CASTER_RANGE`: Walking Bomb's
 * explosion) strikes those there, not only the one it is cast at (CMaNGOS's `PUSH_SELF_CENTER`).
 */
unittest
{
    import dmangos.bytes : floatBits;
    import dmangos.scripting.api : ActionResult;
    import dmangos.world.data.clientdata : spellRadiusFormat;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.spells.ids : ImplicitTarget, SpellEffect;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    uint[spellRadiusFormat.length] radiusRow;
    radiusRow[0] = 1;
    radiusRow[1] = floatBits(3);
    context.editClientData.spellRadii = typeof(context.editClientData.spellRadii).parse(buildDbc(spellRadiusFormat, [radiusRow[]]),
        "SpellRadius.dbc");
    auto rexxar = loggedIn(context, db, 7, "Rexxar", Position(-8949.95f, -132.49f, 83.53f, 0), AccountLevel.player,
        raceOrc);
    rexxar.read();
    addPetData(&rexxar, context);
    auto session = rexxar.session.character;
    auto map = context.map(0);
    auto beast = context.summonCreature(map, wolf, Position(-8943, -132.49f, 83.53f, 0), TempSpawnType.dead, 0, 0);
    auto tame = effectSpell(spellTameBeastDone, 55);
    session.pets.tameCreature(&tame, beast.guid);
    auto pet = session.pets.ownPet;

    enum uint torch = 97904;
    auto spell = testSpell(torch, SpellEffect.schoolDamage, ImplicitTarget.enumUnitsEnemyWithinCasterRange, 30);
    spell.casting.radiusIndex[0] = 1;
    spell.casting.attributesEx3 |= imported!"dmangos.world.spells.casting".spellAttrEx3AlwaysHit;
    context.worldData.spells.byId[torch] = spell;
    // Beyond the pet, away from Rexxar: the pet in its area (3 yards), Rexxar out of it.
    import std.math : sqrt;

    const by = pet.position, me = session.state.position;
    float dx = by.x - me.x, dy = by.y - me.y;
    const apart = sqrt(dx * dx + dy * dy);
    if (apart < 0.5f)
        dx = 1, dy = 0;
    else
        dx /= apart, dy /= apart;
    auto caster = context.summonCreature(map, boar, Position(by.x + 2.5f * dx, by.y + 2.5f * dy, by.z, 0), TempSpawnType.dead,
        0, 0);
    const cx = caster.position.x - me.x, cy = caster.position.y - me.y;
    assert(cx * cx + cy * cy > 3.2f * 3.2f, "Rexxar out of its area");
    const petHealth = pet.values.health, playerHealth = session.state.values.health;
    assert(caster.ai.castFor(torch, session.state.guid, Yes.triggered) == ActionResult.ok);
    assert(pet.values.health < petHealth, "the pet beside it struck");
    assert(session.state.values.health == playerHealth, "the player it was cast at, five yards off, not");
}

/**
 * What a creature's spell summons at the creature it names nearest it (`TARGET_LOCATION_SCRIPT_NEAR_CASTER`: a
 * firework at its launcher) comes there, as CMaNGOS's `CheckScriptTargeting` sets the destination; not before it.
 */
unittest
{
    import dmangos.scripting.api : ActionResult;
    import dmangos.world.objects.gameobject : GameObject, GameObjectTemplate, GameObjectType;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.spells.ids : ImplicitTarget, SpellEffect;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    auto rexxar = loggedIn(context, db, 7, "Rexxar", Position(-8949.95f, -132.49f, 83.53f, 0), AccountLevel.player,
        raceOrc); // a player there: the map's cells loaded
    rexxar.read();
    addPetData(&rexxar, context); // the wolf and boar templates
    auto map = context.map(0);
    enum uint rocketEntry = 91_507, launch = 97905;
    GameObjectTemplate rocket = {entry: rocketEntry, type: GameObjectType.generic, displayId: 1, name: "Firework Rocket"};
    context.worldData.gameObjectTemplates[rocketEntry] = rocket;
    auto spell = testSpell(launch, SpellEffect.summonObjectWild, ImplicitTarget.locationScriptNearCaster, 30);
    spell.miscValue[0] = rocketEntry;
    context.worldData.spells.byId[launch] = spell;
    context.worldData.spellScriptTargets[launch] = [boar];
    auto caster = context.summonCreature(map, wolf, Position(-8945, -132.49f, 83.53f, 0), TempSpawnType.dead, 0, 0);
    auto launcher = context.summonCreature(map, boar, Position(-8941, -132.49f, 83.53f, 0), TempSpawnType.dead, 0, 0);
    assert(caster !is null && launcher !is null);
    assert(caster.ai.castFor(launch, caster.guid, Yes.triggered) == ActionResult.ok);
    bool atLauncher, beforeCaster;
    foreach (o; map.objectsNear(caster.position, 30))
        if (auto go = cast(GameObject) o)
            if (go.template_.entry == rocketEntry)
            {
                const dl = go.position.distanceSq2d(launcher.position);
                const dc = go.position.distanceSq2d(caster.position);
                atLauncher |= dl < 1;
                beforeCaster |= dc < 4;
            }
    assert(atLauncher && !beforeCaster, "the rocket at its launcher, not before the caster");
}

/// What a creature summons ahead and to its left (`TARGET_LOCATION_CASTER_FRONT_LEFT`) comes there, as CMaNGOS's.
unittest
{
    import std.math : abs, atan2, PI;
    import dmangos.scripting.api : ActionResult;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.spells.ids : ImplicitTarget, SpellEffect;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    auto rexxar = loggedIn(context, db, 7, "Rexxar", Position(-8949.95f, -132.49f, 83.53f, 0), AccountLevel.player,
        raceOrc);
    rexxar.read();
    addPetData(&rexxar, context);
    auto map = context.map(0);
    enum uint call = 97906;
    auto spell = testSpell(call, SpellEffect.summonWild, ImplicitTarget.locationCasterFrontLeft, 1); // one
    spell.miscValue[0] = boar;
    context.worldData.spells.byId[call] = spell;
    auto caster = context.summonCreature(map, wolf, Position(-8945, -132.49f, 83.53f, 0), TempSpawnType.dead, 0, 0);
    assert(caster !is null);
    assert(caster.ai.castFor(call, caster.guid, Yes.triggered) == ActionResult.ok);
    Creature summoned;
    foreach (o; map.objectsNear(caster.position, 10))
        if (auto c = cast(Creature) o)
            if (c !is caster && c.template_.entry == boar)
                summoned = c;
    assert(summoned !is null, "summoned");
    const bearing = atan2(summoned.position.y - caster.position.y, summoned.position.x - caster.position.x)
        - caster.position.orientation;
    import std.format : format;

    assert(abs(bearing - PI / 4) < 0.05f, format!"ahead and to its left, not to its side: %s at %s from %s"(bearing,
        summoned.position, caster.position));
}

/// A creature with a reflect (`REFLECT_SPELLS`: Ward of the Eye, Spell Reflection) sends a player's spell back at the
/// player, as CMaNGOS's `GetReflectChance` does; the creature is not struck.
unittest
{
    import dmangos.world.spells.auras : AuraType, makeAura;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags, spellAttrEx3AlwaysHit;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.spells.ids : ImplicitTarget, SpellEffect;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    auto rexxar = loggedIn(context, db, 7, "Rexxar", Position(-8949.95f, -132.49f, 83.53f, 0), AccountLevel.player,
        raceOrc);
    rexxar.read();
    addPetData(&rexxar, context);
    auto me = rexxar.session.character;
    auto map = context.map(0);
    enum uint bolt = 97907, ward = 97908;
    auto spell = testSpell(bolt, SpellEffect.schoolDamage, ImplicitTarget.enemy, 30);
    spell.casting.school = 4; // frost
    spell.casting.attributesEx3 |= spellAttrEx3AlwaysHit;
    context.worldData.spells.byId[bolt] = spell;
    auto reflect = testSpell(ward, SpellEffect.applyAura, ImplicitTarget.caster, 100);
    reflect.casting.applyAuraName[0] = AuraType.reflectSpells;
    context.worldData.spells.byId[ward] = reflect;
    auto boar_ = context.summonCreature(map, boar, Position(-8945, -132.49f, 83.53f, 0), TempSpawnType.dead, 0, 0);
    assert(boar_ !is null);
    bool added;
    boar_.receiveAura(makeAura(context.worldData.spells.spell(ward), boar_.guid, 10, -1, Yes.positive, [100, 0, 0]), added);
    const myHealth = me.state.values.health, itsHealth = boar_.values.health;
    me.spells.castSpell(context.worldData.spells.spell(bolt), SpellTargets(TargetFlags.unit, boar_.guid), Yes.triggered, 0);
    assert(boar_.values.health == itsHealth, "the boar not struck");
    assert(me.state.values.health < myHealth, "the bolt back at Rexxar");
}

/// A player's crit with Plagueheart's set bonus (`MOD_CRITICAL_THREAT`: "your critical strikes cause 25% less threat")
/// adds a quarter less threat than the same damage not critical, as CMaNGOS's `ThreatManager::addThreat`.
unittest
{
    import dmangos.world.spells.auras : AuraType, makeAura;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.spells.ids : ImplicitTarget, SpellEffect;
    import std.format : format;
    import dmangos.world.combat.unit : Blow, dealDamage;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    auto rexxar = loggedIn(context, db, 7, "Rexxar", Position(-8949.95f, -132.49f, 83.53f, 0), AccountLevel.player,
        raceOrc);
    rexxar.read();
    addPetData(&rexxar, context);
    auto me = rexxar.session.character;
    auto map = context.map(0);
    enum uint plagueheart = 97909;
    auto bonus = testSpell(plagueheart, SpellEffect.applyAura, ImplicitTarget.caster, -25);
    bonus.casting.applyAuraName[0] = AuraType.modCriticalThreat;
    bonus.miscValue[0] = 0x7F; // every school
    context.worldData.spells.byId[plagueheart] = bonus;
    me.auras.add(makeAura(context.worldData.spells.spell(plagueheart), me.state.guid, 60, -1, Yes.positive, [-25, 0, 0]));
    uint threatOf(bool crit)
    {
        auto boar_ = context.summonCreature(map, boar, Position(-8945, -132.49f, 83.53f, 0), TempSpawnType.dead, 0, 0);
        boar_.values.setMaxHealth(100_000u);
        boar_.values.setHealth(100_000u);
        dealDamage(me.unit, map.unitOf(boar_), 400, Blow.spell(4, crit));
        return cast(uint) boar_.ai.threatOf(me.state.guid);
    }
    const plain = threatOf(false), critical = threatOf(true);
    assert(plain == 400 && critical == 300, format!"a crit's threat a quarter less: %s, %s"(plain, critical));
}

/// A player's spell damage against a creature type (`MOD_FLAT_SPELL_DAMAGE_VERSUS`: the Holy Mightstone's against
/// undead) is added to its spells at a creature of that type, before the percents (CMaNGOS's `SpellDamageBonusDone`).
unittest
{
    import std.format : format;
    import dmangos.world.spells.auras : AuraType, makeAura;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags, spellAttrEx3AlwaysHit;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.spells.ids : ImplicitTarget, SpellEffect;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    auto rexxar = loggedIn(context, db, 7, "Rexxar", Position(-8949.95f, -132.49f, 83.53f, 0), AccountLevel.player,
        raceOrc);
    rexxar.read();
    addPetData(&rexxar, context);
    auto me = rexxar.session.character;
    auto map = context.map(0);
    enum uint bolt = 97910, mightstone = 97911;
    auto spell = testSpell(bolt, SpellEffect.schoolDamage, ImplicitTarget.enemy, 30);
    spell.casting.school = 2; // fire
    spell.casting.attributesEx3 |= spellAttrEx3AlwaysHit;
    context.worldData.spells.byId[bolt] = spell;
    auto versus = testSpell(mightstone, SpellEffect.applyAura, ImplicitTarget.caster, 100);
    versus.casting.applyAuraName[0] = AuraType.modFlatSpellDamageVersus;
    versus.miscValue[0] = 1 << (context.worldData.creatureTemplates[boar].creatureType - 1); // the boar's type
    context.worldData.spells.byId[mightstone] = versus;
    uint struck()
    {
        auto boar_ = context.summonCreature(map, boar, Position(-8945, -132.49f, 83.53f, 0), TempSpawnType.dead, 0, 0);
        boar_.values.setMaxHealth(100_000u);
        boar_.values.setHealth(100_000u);
        me.spells.castSpell(context.worldData.spells.spell(bolt), SpellTargets(TargetFlags.unit, boar_.guid), Yes.triggered, 0);
        return 100_000 - boar_.values.health;
    }
    const plain = struck();
    me.auras.add(makeAura(context.worldData.spells.spell(mightstone), me.state.guid, 60, -1, Yes.positive, [100, 0, 0]));
    const against = struck();
    assert(plain >= 30 && plain <= 45, format!"the bolt alone: %s"(plain));
    assert(against >= 130, format!"its bonus against the boar's type added: %s"(against));
}

/// A creature's armor and attack power go down by its debuffs (Sunder Armor's `MOD_RESISTANCE`, Demoralizing Shout's
/// `MOD_ATTACK_POWER`, its blows by that) as they land, and come back as they go.
unittest
{
    import dmangos.world.spells.auras : AuraType, makeAura;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.spells.ids : ImplicitTarget, SpellEffect;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto rexxar = loggedIn(context, db, 7, "Rexxar", Position(-8949.95f, -132.49f, 83.53f, 0), AccountLevel.player,
        raceOrc);
    rexxar.read();
    addPetData(&rexxar, context);
    auto map = context.map(0);
    enum uint sunder = 97912, shout = 97913;
    auto armor = testSpell(sunder, SpellEffect.applyAura, ImplicitTarget.enemy, -100);
    armor.casting.applyAuraName[0] = AuraType.modResistance;
    armor.miscValue[0] = 1; // armor
    context.worldData.spells.byId[sunder] = armor;
    auto power = testSpell(shout, SpellEffect.applyAura, ImplicitTarget.enemy, -140);
    power.casting.applyAuraName[0] = AuraType.modAttackPower;
    context.worldData.spells.byId[shout] = power;
    auto boarTemplate = context.worldData.creatureTemplates.edit(boar); // armor to lose and blows to weaken
    boarTemplate.armor = 300;
    boarTemplate.minMeleeDmg = 20;
    boarTemplate.maxMeleeDmg = 30;
    auto boar_ = context.summonCreature(map, boar, Position(-8945, -132.49f, 83.53f, 0), TempSpawnType.dead, 0, 0);
    const armorBefore = boar_.values.get!UNIT_FIELD_RESISTANCES(0), damageBefore = boar_.values.get!UNIT_FIELD_MAXDAMAGE;
    assert(armorBefore > 100 && damageBefore > 0, "a boar with armor to lose and blows to weaken");
    bool added;
    auto a = boar_.receiveAura(makeAura(context.worldData.spells.spell(sunder), 0, 60, -1, No.positive, [-100, 0, 0]), added);
    auto b = boar_.receiveAura(makeAura(context.worldData.spells.spell(shout), 0, 60, -1, No.positive, [-140, 0, 0]), added);
    assert(boar_.values.get!UNIT_FIELD_RESISTANCES(0) == armorBefore - 100, "less armor");
    assert(boar_.values.get!UNIT_FIELD_MAXDAMAGE < damageBefore, "weaker blows");
    // Saved sundered and made again (a crash, a migration), its Sunder back with it: sundered once, not twice.
    {
        import dmangos.bytes : ByteReader, ByteWriter;

        ByteWriter w;
        boar_.saveState(w, 0);
        auto again = context.summonCreature(map, boar, Position(-8946, -132.49f, 83.53f, 0), TempSpawnType.dead, 0, 0);
        auto r = ByteReader(w.data);
        again.loadState(r, 0);
        again.receiveAura(makeAura(context.worldData.spells.spell(sunder), 0, 60, -1, No.positive, [-100, 0, 0]), added);
        assert(again.values.get!UNIT_FIELD_RESISTANCES(0) == armorBefore - 100, "sundered once after a restore");
    }
    boar_.loseAura(a);
    boar_.loseAura(b);
    assert(boar_.values.get!UNIT_FIELD_RESISTANCES(0) == armorBefore && boar_.values.get!UNIT_FIELD_MAXDAMAGE == damageBefore,
        "both back as they go");
    // A field set by other means (a GM's `.modify`, a script) stays under an aura that comes and goes.
    boar_.values.set!UNIT_FIELD_MAXDAMAGE(5.0f);
    auto c = boar_.receiveAura(makeAura(context.worldData.spells.spell(shout), 0, 60, -1, No.positive, [-140, 0, 0]), added);
    boar_.loseAura(c);
    assert(boar_.values.get!UNIT_FIELD_MAXDAMAGE == 5.0f, "its set damage kept");
}

/// A creature's spell at its friends around it (`TARGET_ENUM_UNITS_FRIEND_AOE_AT_SRC_LOC`: a Battle Command)
/// reaches itself and the friend beside it, and not the player's pet there.
unittest
{
    import dmangos.bytes : floatBits;
    import dmangos.scripting.api : ActionResult;
    import dmangos.world.spells.auras : AuraType;
    import dmangos.world.data.clientdata : spellRadiusFormat;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.spells.ids : ImplicitTarget, SpellEffect;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    uint[spellRadiusFormat.length] radiusRow;
    radiusRow[0] = 1;
    radiusRow[1] = floatBits(20);
    context.editClientData.spellRadii = typeof(context.editClientData.spellRadii).parse(buildDbc(spellRadiusFormat, [radiusRow[]]),
        "SpellRadius.dbc");
    auto rexxar = loggedIn(context, db, 7, "Rexxar", Position(-8949.95f, -132.49f, 83.53f, 0), AccountLevel.player,
        raceOrc);
    rexxar.read();
    addPetData(&rexxar, context);
    auto session = rexxar.session.character;
    auto map = context.map(0);
    auto beast = context.summonCreature(map, wolf, Position(-8947, -132.49f, 83.53f, 0), TempSpawnType.dead, 0, 0);
    auto tame = effectSpell(spellTameBeastDone, 55);
    session.pets.tameCreature(&tame, beast.guid);
    auto pet = session.pets.ownPet;

    enum uint command = 97902;
    auto spell = testSpell(command, SpellEffect.applyAura, ImplicitTarget.casterSource, 10);
    spell.casting.implicitTargetB[0] = ImplicitTarget.friendsAroundSource;
    spell.casting.radiusIndex[0] = 1;
    spell.casting.applyAuraName[0] = AuraType.modAttackPower;
    context.worldData.spells.byId[command] = spell;
    auto caster = context.summonCreature(map, boar, Position(-8945, -132.49f, 83.53f, 0), TempSpawnType.dead, 0, 0);
    auto friend = context.summonCreature(map, boar, Position(-8944, -130, 83.53f, 0), TempSpawnType.dead, 0, 0);
    assert(caster.ai.castFor(command, caster.guid, Yes.triggered) == ActionResult.ok);
    assert(caster.auras.find(command) !is null && friend.auras.find(command) !is null, "itself and its friend");
    assert(pet.auras.find(command) is null, "not its enemy's pet");
}

/// A creature's chained spell (Chain Lightning) jumps from the player it struck to the player's pet beside it.
unittest
{
    import dmangos.scripting.api : ActionResult;
    import dmangos.world.spells.casting : spellAttrEx3AlwaysHit;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.spells.ids : ImplicitTarget, SpellEffect;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    auto rexxar = loggedIn(context, db, 7, "Rexxar", Position(-8949.95f, -132.49f, 83.53f, 0), AccountLevel.player,
        raceOrc);
    rexxar.read();
    addPetData(&rexxar, context);
    auto session = rexxar.session.character;
    auto map = context.map(0);
    auto beast = context.summonCreature(map, wolf, Position(-8947, -132.49f, 83.53f, 0), TempSpawnType.dead, 0, 0);
    auto tame = effectSpell(spellTameBeastDone, 55);
    session.pets.tameCreature(&tame, beast.guid);
    auto pet = session.pets.ownPet;

    enum uint lightning = 97903;
    auto spell = testSpell(lightning, SpellEffect.schoolDamage, ImplicitTarget.enemy, 30);
    spell.casting.chainTarget[0] = 3;
    spell.casting.attributesEx3 |= spellAttrEx3AlwaysHit; // no miss to make the test a roll
    context.worldData.spells.byId[lightning] = spell;
    auto caster = context.summonCreature(map, boar, Position(-8945, -132.49f, 83.53f, 0), TempSpawnType.dead, 0, 0);
    const heroHealth = session.state.values.health, petHealth = pet.values.health;
    assert(caster.ai.castFor(lightning, session.state.guid, Yes.triggered) == ActionResult.ok);
    assert(session.state.values.health < heroHealth, "the player struck");
    assert(pet.values.health < petHealth, "and the pet the chain jumped to");
}

/**
 * `owner` (and `controlled`) Horde, `enemy` Alliance, enemies of each other: the test data gives every race one
 * faction template, and a flagged ally is no target for a pet (audit 2026-12-01, R12).
 */
private void apart(WorldContext context,
    Character owner, imported!"dmangos.world.creatures.creature".Creature controlled,
    Character enemy)
{
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : factionTemplateFormat;
    import dmangos.world.objects.updatefields : UNIT_FIELD_FACTIONTEMPLATE;

    enum uint players = 1, alliance = 2, horde = 4, monsters = 8, allianceTemplate = 901;
    const own = owner.state.values.factionTemplate;
    context.editClientData.factionTemplates = typeof(context.clientData.factionTemplates).parse(buildDbc(factionTemplateFormat,
        [[own, 2, 0, players | horde, horde, alliance | monsters, 0, 0, 0, 0, 0, 0, 0, 0],
        [allianceTemplate, 1, 0, players | alliance, alliance, horde | monsters, 0, 0, 0, 0, 0, 0, 0, 0]]),
        "FactionTemplate.dbc");
    controlled.factionTemplate = context.clientData.factionTemplates.lookup(own);
    enemy.state.values.setFactionTemplate(allianceTemplate);
}

/**
 * Mind Control on a player (the owner's choice: full possession): the caster's client moves the victim, which is of
 * the caster's faction and refused its own moves; the possession ended, it is its own again where it was led.
 */
unittest
{
    import dmangos.world.character.teleport : moveTo;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects.updatefields : UNIT_FIELD_CHARM, UNIT_FIELD_CHARMEDBY, UNIT_FIELD_FACTIONTEMPLATE;
    import dmangos.world.session.opcodes : Opcode;
    import std.algorithm.searching : canFind;
    import dmangos.world.tests.testclient;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    const at = Position(-8949.95f, -132.49f, 83.53f);
    auto priest = loggedIn(context, db, 7, "Anduin", at);
    auto victim = loggedIn(context, db, 8, "Garrosh", at);
    priest.read();
    victim.read();
    auto caster = priest.session.character, held = victim.session.character;
    held.state.values.setFactionTemplate(85u); // (an orc's)
    caster.pets.takePlayerPossession(held, null);
    assert(caster.pets.possessedPlayer is held && caster.pets.activeMover == held.state.guid);
    assert(held.crowdControl.playerPossessor == caster.state.guid && held.crowdControl.charmed);
    assert(held.state.values.get!UNIT_FIELD_CHARMEDBY == caster.state.guid
        && caster.state.values.get!UNIT_FIELD_CHARM == held.state.guid);
    assert(held.state.values.factionTemplate == caster.state.values.factionTemplate);
    assert(opcodesOf(priest.read()).canFind(Opcode.SMSG_CLIENT_CONTROL_UPDATE), "the caster's client takes it");
    assert(opcodesOf(victim.read()).canFind(Opcode.SMSG_CLIENT_CONTROL_UPDATE), "the victim's loses it");

    // Its own client's move is refused; the caster's moves it.
    const before = held.state.position;
    victim.write(Opcode.MSG_MOVE_HEARTBEAT, moveTo(Position(before.x + 5, before.y, before.z)));
    assert(held.state.position.x == before.x, "its own client moves nothing");
    priest.write(Opcode.MSG_MOVE_HEARTBEAT, moveTo(Position(before.x + 8, before.y, before.z)));
    assert(held.state.position.x == before.x + 8 && caster.state.position.x == at.x, "the caster's client moves it");

    caster.pets.endCharm();
    assert(caster.pets.possessedPlayer is null && caster.pets.activeMover == 0 && !held.crowdControl.charmed);
    assert(held.state.values.factionTemplate == 85 && held.state.values.get!UNIT_FIELD_CHARMEDBY == 0);
    victim.write(Opcode.MSG_MOVE_HEARTBEAT, moveTo(Position(before.x + 10, before.y, before.z)));
    assert(held.state.position.x == before.x + 10, "its own again");
}
