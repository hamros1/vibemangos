/**
 * The scenario tests of casting (`dmangos.world.spells.spellhandlers`): a session casts, channels, fishes, procs and
 * is interrupted, and the tests read what its client is sent. Moved out of the module, which keeps the code.
 */
module dmangos.world.tests.spellhandlertests;

version (unittest):

import std.typecons : Flag, No, Yes;
import dmangos.world.spells.ids;
import dmangos.clientversion : isTbc, isWotlk;
import dmangos.cluster.protocol : QuestLootCheck;
import dmangos.protocol.gameobject : fishEscaped, fishNotHooked;
import dmangos.protocol.loot : lootError;
import dmangos.protocol.spell : ClientCancelCast, cancelAutoRepeat, channelStart, clearCooldown, instakillLog, spellDelayed, updateComboPoints;
import dmangos.world.character.loot : LootError;
import dmangos.world.character.stats : CombatRating;
import dmangos.world.character.talenthandlers : glyphRefusal;
import dmangos.world.core.defines : runicPower;
import dmangos.world.creatures.pethandlers : spellEyesOfTheBeast, spellTameBeast;
import dmangos.world.data.clientdata : isContinentMap;
import dmangos.world.objects.updatefields : shapeshiftFormByte, shapeshiftFormField;
import dmangos.world.spells.auras : noSlot;
import dmangos.world.spells.casting : rangeFlags;
import dmangos.world.spells.effects : SpellCast;
import dmangos.world.spells.spellhandlers;

// Instant area damage shares its target cap across nodes and validates each remote hit at delivery.
unittest
{
    import core.time : MonoTime;
    import std.algorithm.searching : count;
    import dmangos.bytes : ByteWriter, floatBits;
    import dmangos.cluster.protocol : AreaDamage;
    import dmangos.dbc : buildDbc;
    import dmangos.world.spells.auras : makeAura;
    import dmangos.world.data.clientdata : chrRacesFormat, factionTemplateFormat, spellRadiusFormat;
    import dmangos.world.core.defines : Power;
    import dmangos.world.core.grid : cellKeyAt;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.character.playercreate : NewSpell;
    import dmangos.world.combat.pvp : pvpFlagMs;
    import dmangos.world.cluster.replication : encodePlayerState;
    import dmangos.world.spells.casting;
    import dmangos.protocol.spell;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto origin = newCreationContext(db), owner = newCreationContext(db);
    origin.nodeId = 1;
    owner.nodeId = 2;
    auto now = MonoTime.currTime;
    origin.clock = owner.clock = () => now;
    enum uint blast = 55008, protection = 55009, shield = 55010, school = 6, cost = 12;
    uint[chrRacesFormat.length] human, orc;
    human[0] = raceHuman;
    human[2] = human[8] = 7; // faction template and team
    orc[0] = raceOrc;
    orc[2] = orc[8] = 1;
    foreach (node; [origin, owner])
    {
        node.editClientData.races = typeof(node.editClientData.races).parse(buildDbc(chrRacesFormat, [human[], orc[]]), "ChrRaces.dbc");
        node.editClientData.factionTemplates = typeof(node.editClientData.factionTemplates).parse(buildDbc(factionTemplateFormat,
            [[7u, 1, 0, 2, 2, 4, 0, 0, 0, 0, 0, 0, 0, 0], [1u, 2, 0, 4, 4, 2, 0, 0, 0, 0, 0, 0, 0, 0]]),
            "FactionTemplate.dbc");
        const float radius = 20;
        uint[spellRadiusFormat.length] radiusRow;
        radiusRow[0] = 1;
        radiusRow[1] = floatBits(radius);
        node.editClientData.spellRadii = typeof(node.editClientData.spellRadii).parse(buildDbc(spellRadiusFormat, [radiusRow[]]),
            "SpellRadius.dbc");
        auto attack = testSpell(blast, SpellEffect.schoolDamage, ImplicitTarget.casterSource, 30);
        attack.casting.implicitTargetB[0] = ImplicitTarget.enemiesAroundSource;
        attack.casting.radiusIndex[0] = 1;
        attack.casting.maxAffectedTargets = 6;
        attack.casting.powerType = Power.mana;
        attack.casting.manaCost = cost;
        attack.casting.school = school;
        attack.casting.attributesEx3 |= spellAttrEx3AlwaysHit;
        attack.attributesEx2 |= spellAttrEx2CantCrit;
        attack.recoveryTime = 5_000;
        node.worldData.spells.byId[blast] = attack;
        auto penalty = testSpell(protection, SpellEffect.applyAura, ImplicitTarget.caster, -50);
        penalty.casting.applyAuraName[0] = AuraType.modDamagePercentTaken;
        penalty.miscValue[0] = 1 << school;
        node.worldData.spells.byId[protection] = penalty;
        auto immunity = testSpell(shield, SpellEffect.applyAura, ImplicitTarget.caster, 0);
        immunity.casting.applyAuraName[0] = AuraType.schoolImmunity;
        immunity.miscValue[0] = 1 << school;
        node.worldData.spells.byId[shield] = immunity;
    }
    const center = Position(100, 100, 40);
    auto caster = loggedIn(origin, db, 7, "Anduin", center, characterLevel: 20, setup: (ref c) {
        c.classId = classMage;
        c.power[Power.mana] = 80;
        c.spells = [NewSpell(blast, true)];
    });
    auto mage = cast(PlayerState) caster.session.state;
    owner.map(0).replicaCreated(1, cellKeyAt(center.x, center.y), mage.guid, encodePlayerState(mage, 0));
    auto local_ = loggedIn(origin, db, 8, "Thrall", Position(center.x + 8, center.y, center.z),
        race: raceOrc, characterLevel: 20);
    auto localPlayer = cast(PlayerState) local_.session.state;
    localPlayer.values.setMaxHealth(100u);
    localPlayer.values.setHealth(80u);
    local_.write(Opcode.CMSG_TOGGLE_PVP, [ubyte(1)]);

    TestClient[ulong] targets;
    const string[] names = ["Durotan", "Orgrim", "Garrosh", "Eitrigg", "Nazgrel", "Rexxar", "Grom", "Jaina", "Saurfang"];
    foreach (i, float distance; [2, 3, 4, 5, 6, 12, 30, 1, 1])
    {
        const guid = cast(uint)(i + 9);
        const p = Position(center.x + distance, center.y, center.z);
        auto target = loggedIn(owner, db, guid, names[i], p, race: guid == 16 ? raceHuman : raceOrc,
            characterLevel: 20);
        auto player = cast(PlayerState) target.session.state;
        player.values.setMaxHealth(100u);
        player.values.setHealth(guid == 10 ? 20u : 80u);
        if (guid != 17)
            target.write(Opcode.CMSG_TOGGLE_PVP, [ubyte(1)]);
        origin.map(0).replicaCreated(2, cellKeyAt(p.x, p.y), guid, encodePlayerState(player, 0));
        targets[guid] = target;
    }
    auto protectedTarget = targets[9].session.character;
    protectedTarget.auras.add(makeAura(protection in owner.worldData.spells.byId, 9, 20, -1, Yes.positive, [-50, 0, 0]));
    caster.read();

    AreaDamage[] requests, replies;
    origin.cluster.sendAreaDamage = (ushort peer, const ref AreaDamage hit) {
        assert(peer == 2 && !hit.reply);
        requests ~= cast(AreaDamage) hit;
        return true;
    };
    owner.cluster.sendAreaDamage = (ushort peer, const ref AreaDamage result) {
        assert(peer == 1 && result.reply);
        replies ~= cast(AreaDamage) result;
        return true;
    };
    ByteWriter request;
    request.put(blast);
    request.put(cast(ushort) TargetFlags.self);
    const mana = mage.values.power(Power.mana);
    caster.write(Opcode.CMSG_CAST_SPELL, request.data);
    assert(origin.onlinePlayer(7) is caster.session.character);
    assert(mage.values.power(Power.mana) == mana - cost);
    assert(localPlayer.values.health == 50u);
    assert(requests.length == 5);
    foreach (i, ref hit; requests)
        assert(hit.target == i + 9, "near eligible targets win the shared cap");
    assert(opcodesOf(caster.read()).count(Opcode.SMSG_SPELL_GO) == 1);

    targets[11].write(Opcode.CMSG_TOGGLE_PVP, [ubyte(0)]);
    targets[11].session.character.pvp.update(pvpFlagMs);
    targets[12].session.character.auras.add(makeAura(shield in owner.worldData.spells.byId, 12, 20, -1, Yes.positive, [0, 0, 0]));
    auto moving = cast(PlayerState) targets[13].session.state;
    moving.movement.position = Position(center.x + 40, center.y, center.z);
    owner.map(0).relocated(targets[13].session.character);
    foreach (ref hit; requests)
    {
        owner.remoteSpells.areaDamageArrived(1, hit);
        owner.remoteSpells.areaDamageArrived(1, hit);
    }
    assert(targets[9].session.state.values.health == 65u, "the remote modifier is applied once");
    assert(targets[10].session.state.values.health == 0u, "a remote hit can kill");
    foreach (guid; 11 .. 18)
        assert(targets[guid].session.state.values.health == 80u);
    assert(replies.length == 3 && replies[0].damage == 15 && replies[1].killed
        && replies[2].miss == SpellMissInfo.immune);
    targets[11].write(Opcode.CMSG_TOGGLE_PVP, [ubyte(1)]);
    owner.remoteSpells.areaDamageArrived(1, requests[2]);
    moving.movement.position = Position(center.x + 6, center.y, center.z);
    owner.map(0).relocated(targets[13].session.character);
    owner.remoteSpells.areaDamageArrived(1, requests[4]);
    assert(targets[11].session.state.values.health == 80u
        && moving.values.health == 80u && replies.length == 3);

    foreach (ref result; replies)
    {
        origin.remoteSpells.areaDamageArrived(2, result);
        origin.remoteSpells.areaDamageArrived(2, result);
    }
    const packets = opcodesOf(caster.read());
    assert(packets.count(Opcode.SMSG_SPELLNONMELEEDAMAGELOG) == 2 && packets.count(Opcode.SMSG_SPELLLOGMISS) == 1);
    assert(packets.count(Opcode.SMSG_PVP_CREDIT) == 1, "remote kill attribution is credited once");
    assert(caster.session.character.spells.cooldowns.running().length == 1);
    caster.write(Opcode.CMSG_CAST_SPELL, request.data);
    assert(bodyOf(caster.read(), Opcode.SMSG_CAST_RESULT) == castResultPacket(blast, SpellCastResult.notReady).body_);
    assert(mage.values.power(Power.mana) == mana - cost && requests.length == 5);
}

// Chain Lightning shares its path, damage falloff and target cap between local and remote players.
unittest
{
    import core.time : MonoTime, msecs;
    import std.algorithm.searching : count;
    import dmangos.bytes : ByteReader, ByteWriter, floatBits;
    import dmangos.cluster.protocol : AreaDamage, decode, FrameHeader, MessageType, putMessage, takeFrame;
    import dmangos.dbc : buildDbc;
    import dmangos.world.spells.auras : makeAura;
    import dmangos.world.data.clientdata : chrRacesFormat, factionTemplateFormat, spellCastTimesFormat, spellRangeFormat;
    import dmangos.world.core.defines : Power;
    import dmangos.world.core.grid : cellKeyAt;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.character.playercreate : NewSpell;
    import dmangos.world.combat.pvp : pvpFlagMs;
    import dmangos.world.cluster.replication : encodePlayerState;
    import dmangos.world.spells.casting;
    import dmangos.protocol.spell;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    AreaDamage roundTrip(const ref AreaDamage hit)
    {
        ByteWriter w;
        putMessage(w, 1, hit);
        const(ubyte)[] bytes = w.data, payload;
        FrameHeader header;
        assert(takeFrame(bytes, header, payload) && header.type == MessageType.areaDamage && !bytes.length);
        return decode!AreaDamage(payload);
    }

    enum Scenario { bothRemote, lastLocal, movedAndUnflagged, immune }
    foreach (scenario; [Scenario.bothRemote, Scenario.lastLocal, Scenario.movedAndUnflagged, Scenario.immune])
    {
        auto db = newDatabase();
        auto origin = newCreationContext(db), owner = newCreationContext(db);
        origin.nodeId = 1;
        owner.nodeId = 2;
        auto now = MonoTime.currTime;
        origin.clock = owner.clock = () => now;
        enum uint chain = 421, shield = 55012, school = 3, cost = 12, castMs = 2_500;
        uint[chrRacesFormat.length] human, orc;
        human[0] = raceHuman;
        human[2] = human[8] = 7;
        orc[0] = raceOrc;
        orc[2] = orc[8] = 1;
        foreach (node; [origin, owner])
        {
            node.editClientData.races = typeof(node.editClientData.races).parse(buildDbc(chrRacesFormat, [human[], orc[]]), "ChrRaces.dbc");
            node.editClientData.factionTemplates = typeof(node.editClientData.factionTemplates).parse(buildDbc(factionTemplateFormat,
                [[7u, 1, 0, 2, 2, 4, 0, 0, 0, 0, 0, 0, 0, 0], [1u, 2, 0, 4, 4, 2, 0, 0, 0, 0, 0, 0, 0, 0]]),
                "FactionTemplate.dbc");
            node.editClientData.spellCastTimes = typeof(node.editClientData.spellCastTimes).parse(buildDbc(spellCastTimesFormat,
                [[1u, castMs, 0, castMs]]), "SpellCastTimes.dbc");
            uint[spellRangeFormat.length] rangeRow;
            rangeRow[0] = 1;
            const float range = 30;
            rangeRow[2] = floatBits(range);
            node.editClientData.spellRanges = typeof(node.editClientData.spellRanges).parse(buildDbc(spellRangeFormat, [rangeRow[]]),
                "SpellRange.dbc");
            auto attack = testSpell(chain, SpellEffect.schoolDamage, ImplicitTarget.enemy, 100, 1);
            attack.casting.rangeIndex = 1;
            attack.casting.chainTarget[0] = 3;
            attack.casting.dmgMultiplier[0] = 0.7f;
            attack.casting.school = school;
            attack.casting.powerType = Power.mana;
            attack.casting.manaCost = cost;
            attack.casting.attributesEx3 |= spellAttrEx3AlwaysHit;
            attack.attributesEx2 |= spellAttrEx2CantCrit;
            attack.recoveryTime = 5_000;
            node.worldData.spells.byId[chain] = attack;
            auto immunity = testSpell(shield, SpellEffect.applyAura, ImplicitTarget.caster, 0);
            immunity.casting.applyAuraName[0] = AuraType.schoolImmunity;
            immunity.miscValue[0] = 1 << school;
            node.worldData.spells.byId[shield] = immunity;
        }

        const start = Position(100, 100, 40);
        auto caster = loggedIn(origin, db, 7, "Jaina", start, characterLevel: 40, setup: (ref c) {
            c.classId = classMage;
            c.power[Power.mana] = 80;
            c.spells = [NewSpell(chain, true)];
        });
        auto mage = cast(PlayerState) caster.session.state;
        mage.values.setPower(Power.mana, mage.values.maxPower(Power.mana));
        owner.map(0).replicaCreated(1, cellKeyAt(start.x, start.y), 7, encodePlayerState(mage, 0));
        TestClient target(uint guid, string name, float x, uint health, bool remote,
            ubyte race = raceOrc, bool flagged = true)
        {
            const p = Position(start.x + x, start.y, start.z);
            auto client = loggedIn(remote ? owner : origin, db, guid, name, p, race: race, characterLevel: 40);
            auto player = cast(PlayerState) client.session.state;
            player.values.setMaxHealth(300u);
            player.values.setHealth(health);
            if (flagged)
                client.write(Opcode.CMSG_TOGGLE_PVP, [ubyte(1)]);
            if (remote)
                origin.map(0).replicaCreated(2, cellKeyAt(p.x, p.y), guid, encodePlayerState(player, 0));
            return client;
        }
        auto first = target(8, "Thrall", 20, 260, false);
        auto second = target(9, "Durotan", 28, 60, true);
        auto third = target(10, "Orgrim", 36, 200, scenario != Scenario.lastLocal);
        auto fourth = target(11, "Garrosh", 44, 200, true);
        auto alternate = target(12, "Rexxar", 11, 200, false);
        auto friend = target(13, "Varian", 21, 200, true, raceHuman);
        auto unflagged = target(14, "Nazgrel", 22, 200, true, raceOrc, false);
        caster.read();

        AreaDamage[] requests, replies;
        origin.cluster.sendAreaDamage = (ushort peer, const ref AreaDamage hit) {
            assert(peer == 2 && !hit.reply);
            requests ~= roundTrip(hit);
            return true;
        };
        owner.cluster.sendAreaDamage = (ushort peer, const ref AreaDamage hit) {
            assert(peer == 1 && hit.reply);
            replies ~= roundTrip(hit);
            return true;
        };
        ByteWriter request;
        request.put(chain);
        request.put(cast(ushort) TargetFlags.unitEnemy);
        request.putPackedGuid(8);
        const mana = mage.values.power(Power.mana);
        caster.write(Opcode.CMSG_CAST_SPELL, request.data);
        assert(opcodesOf(caster.read()).count(Opcode.SMSG_SPELL_START) == 1);
        now += (castMs - 1).msecs;
        caster.session.update((castMs - 1).msecs);
        assert(!requests.length && mage.values.power(Power.mana) == mana);
        now += 1.msecs;
        caster.session.update(1.msecs);
        assert(mage.values.power(Power.mana) == mana - cost && origin.onlinePlayer(7) is caster.session.character);
        assert(first.session.state.values.health == 160u);
        assert(requests.length == (scenario == Scenario.lastLocal ? 1 : 2));
        assert(requests[0].target == 9 && requests[0].previous == 8 && requests[0].x == start.x + 20 && requests[0].amount == 70);
        if (requests.length > 1)
            assert(requests[1].target == 10 && requests[1].previous == 9 && requests[1].x == start.x + 28
                && requests[1].amount == 49 && requests[1].sequence > requests[0].sequence);
        auto go = ByteReader(bodyOf(caster.read(), Opcode.SMSG_SPELL_GO));
        assert(go.readPackedGuid() == 7 && go.readPackedGuid() == 7 && go.read!uint == chain);
        go.read!ushort;
        assert(go.read!ubyte == 3 && go.read!ulong == 8 && go.read!ulong == 9 && go.read!ulong == 10);

        auto moving = cast(PlayerState) second.session.state;
        const before = moving.position;
        if (scenario == Scenario.movedAndUnflagged)
        {
            third.write(Opcode.CMSG_TOGGLE_PVP, [ubyte(0)]);
            third.session.character.pvp.update(pvpFlagMs);
            moving.movement.position.x += 50;
            owner.map(0).relocated(second.session.character);
        }
        if (scenario == Scenario.immune)
            third.session.character.auras.add(makeAura(shield in owner.worldData.spells.byId, 10, 40, -1, Yes.positive, [0, 0, 0]));
        foreach (ref hit; requests)
        {
            owner.remoteSpells.areaDamageArrived(1, hit);
            owner.remoteSpells.areaDamageArrived(1, hit);
        }
        if (scenario == Scenario.movedAndUnflagged)
        {
            moving.movement.position = before;
            owner.map(0).relocated(second.session.character);
            third.write(Opcode.CMSG_TOGGLE_PVP, [ubyte(1)]);
            foreach (ref hit; requests)
                owner.remoteSpells.areaDamageArrived(1, hit);
            assert(!replies.length && moving.values.health == 60u
                && third.session.state.values.health == 200u);
            continue;
        }

        assert(replies.length == requests.length && replies[0].damage == 70 && replies[0].killed);
        if (scenario == Scenario.immune)
            assert(replies[1].miss == SpellMissInfo.immune);
        foreach (ref hit; replies)
        {
            origin.remoteSpells.areaDamageArrived(2, hit);
            origin.remoteSpells.areaDamageArrived(2, hit);
        }
        const packets = opcodesOf(caster.read());
        assert(packets.count(Opcode.SMSG_PVP_CREDIT) == 1);
        assert(packets.count(Opcode.SMSG_SPELLNONMELEEDAMAGELOG) == (scenario == Scenario.bothRemote ? 2 : 1));
        assert(packets.count(Opcode.SMSG_SPELLLOGMISS) == (scenario == Scenario.immune ? 1 : 0));
        assert(moving.values.health == 0u);
        assert(third.session.state.values.health == (scenario == Scenario.immune ? 200u : 151u));
        foreach (untouched; [fourth, alternate, friend, unflagged])
            assert(untouched.session.state.values.health == 200u);
        caster.write(Opcode.CMSG_CAST_SPELL, request.data);
        assert(bodyOf(caster.read(), Opcode.SMSG_CAST_RESULT) == castResultPacket(chain, SpellCastResult.notReady).body_);
    }
}

// Chain Heal follows one ordered path even when a bounce changes nodes.
unittest
{
    import core.time : MonoTime, msecs;
    import std.algorithm.searching : count;
    import dmangos.bytes : ByteReader, ByteWriter, floatBits;
    import dmangos.cluster.protocol : decode, FrameHeader, MessageType, PartyHeal, putMessage, takeFrame;
    import dmangos.dbc : buildDbc;
    import dmangos.world.spells.auras : makeAura;
    import dmangos.world.character.store : GroupRecord, GroupMemberRecord;
    import dmangos.world.data.clientdata : spellCastTimesFormat, spellRangeFormat;
    import dmangos.world.core.defines : Power;
    import dmangos.world.core.grid : cellKeyAt;
    import dmangos.world.social.group : RemoveMethod;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.character.playercreate : NewSpell;
    import dmangos.world.cluster.replication : encodePlayerState;
    import dmangos.world.spells.casting;
    import dmangos.protocol.spell;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    PartyHeal roundTrip(const ref PartyHeal heal)
    {
        ByteWriter w;
        putMessage(w, 1, heal);
        const(ubyte)[] bytes = w.data, payload;
        FrameHeader header;
        assert(takeFrame(bytes, header, payload) && header.type == MessageType.partyHeal && !bytes.length);
        return decode!PartyHeal(payload);
    }

    foreach (lastIsLocal; [false, true])
    {
        auto db = newDatabase();
        GroupRecord party;
        party.id = 1;
        party.leader = 7;
        party.leaderName = "Thrall";
        party.members = [GroupMemberRecord(7, "Thrall"), GroupMemberRecord(8, "Durotan"),
            GroupMemberRecord(9, "Orgrim"), GroupMemberRecord(10, "Garrosh"), GroupMemberRecord(11, "Eitrigg")];
        db.groups[party.id] = party;
        auto origin = newCreationContext(db), owner = newCreationContext(db);
        origin.nodeId = 1;
        owner.nodeId = 2;
        auto now = MonoTime.currTime;
        origin.clock = owner.clock = () => now;
        enum uint chain = 1064, reduced = 55011, cost = 12, castMs = 2_500, cooldownMs = 5_000;
        foreach (node; [origin, owner])
        {
            node.editClientData.spellCastTimes = typeof(node.editClientData.spellCastTimes).parse(buildDbc(spellCastTimesFormat,
                [[1u, castMs, 0, castMs]]), "SpellCastTimes.dbc");
            uint[spellRangeFormat.length] rangeRow;
            rangeRow[0] = 1;
            const float range = 40;
            rangeRow[2] = floatBits(range);
            node.editClientData.spellRanges = typeof(node.editClientData.spellRanges).parse(buildDbc(spellRangeFormat, [rangeRow[]]),
                "SpellRange.dbc");
            auto heal = testSpell(chain, SpellEffect.heal, ImplicitTarget.unitFriendChainHeal, 80, 1);
            heal.casting.rangeIndex = 1;
            heal.casting.chainTarget[0] = 3;
            heal.casting.dmgMultiplier[0] = 0.5f;
            heal.casting.manaCost = cost;
            heal.casting.powerType = Power.mana;
            heal.recoveryTime = cooldownMs;
            heal.attributesEx2 |= spellAttrEx2CantCrit;
            node.worldData.spells.byId[chain] = heal;
            auto penalty = testSpell(reduced, SpellEffect.applyAura, ImplicitTarget.caster, -50);
            penalty.casting.applyAuraName[0] = AuraType.modHealingPct;
            node.worldData.spells.byId[reduced] = penalty;
        }

        const start = Position(100, 100, 40);
        auto caster = loggedIn(origin, db, 7, "Thrall", start, characterLevel: 40, setup: (ref c) {
            c.classId = classMage;
            c.power[Power.mana] = 80;
            c.spells = [NewSpell(chain, true)];
        });
        auto healer = cast(PlayerState) caster.session.state;
        healer.values.setMaxHealth(200u);
        healer.values.setHealth(150u);
        healer.values.setPower(Power.mana, healer.values.maxPower(Power.mana));
        TestClient recipient(uint guid, string name, float x, uint health, bool remote)
        {
            const p = Position(start.x + x, start.y, start.z);
            auto client = loggedIn(remote ? owner : origin, db, guid, name, p, characterLevel: 40);
            auto player = cast(PlayerState) client.session.state;
            player.values.setMaxHealth(200u);
            player.values.setHealth(health);
            if (remote)
                origin.map(0).replicaCreated(2, cellKeyAt(p.x, p.y), guid, encodePlayerState(player, 0));
            return client;
        }
        auto first = recipient(8, "Durotan", 8, 20, false);
        auto second = recipient(9, "Orgrim", 16, 35, true);
        auto third = recipient(10, "Garrosh", 24, 45, !lastIsLocal);
        auto alternate = recipient(11, "Eitrigg", 15, 5, false);
        // Lower health percentage than either bounce recipient, but fewer missing hit points.
        (cast(PlayerState) alternate.session.state).values.setMaxHealth(100u);
        auto stranger = recipient(12, "Nazgrel", 9, 2, false);
        auto remoteStranger = recipient(13, "Rexxar", 17, 1, true);
        second.session.character.auras.add(makeAura(reduced in owner.worldData.spells.byId, 9, 40, -1, No.positive, [-50, 0, 0]));
        caster.read();

        PartyHeal[] requests, replies;
        origin.cluster.sendPartyHeal = (ushort peer, const ref PartyHeal heal) {
            assert(peer == 2 && !heal.landed);
            requests ~= roundTrip(heal);
            return true;
        };
        owner.cluster.sendPartyHeal = (ushort peer, const ref PartyHeal heal) {
            assert(peer == 1 && heal.landed);
            replies ~= roundTrip(heal);
            return true;
        };
        ByteWriter request;
        request.put(chain);
        request.put(cast(ushort) TargetFlags.unit);
        request.putPackedGuid(8);
        const mana = healer.values.power(Power.mana);
        caster.write(Opcode.CMSG_CAST_SPELL, request.data);
        assert(opcodesOf(caster.read()).count(Opcode.SMSG_SPELL_START) == 1);
        now += (castMs - 1).msecs;
        caster.session.update((castMs - 1).msecs);
        assert(!requests.length && healer.values.power(Power.mana) == mana);
        now += 1.msecs;
        caster.session.update(1.msecs);
        assert(healer.values.power(Power.mana) == mana - cost && origin.onlinePlayer(7) is caster.session.character);
        assert(first.session.state.values.health == 100u);
        assert(requests.length == (lastIsLocal ? 1 : 2));
        assert(requests[0].target == 9 && requests[0].previous == 8 && requests[0].x == start.x + 8 && requests[0].amount == 40);
        if (!lastIsLocal)
            assert(requests[1].target == 10 && requests[1].previous == 9 && requests[1].x == start.x + 16
                && requests[1].amount == 20 && requests[1].sequence > requests[0].sequence);
        const packets = caster.read();
        auto go = ByteReader(bodyOf(packets, Opcode.SMSG_SPELL_GO));
        assert(go.readPackedGuid() == 7 && go.readPackedGuid() == 7 && go.read!uint == chain);
        go.read!ushort;
        assert(go.read!ubyte == 3 && go.read!ulong == 8 && go.read!ulong == 9 && go.read!ulong == 10);

        foreach (ref heal; requests)
        {
            owner.remoteSpells.partyHealArrived(1, heal);
            owner.remoteSpells.partyHealArrived(1, heal);
        }
        foreach (ref heal; replies)
        {
            origin.remoteSpells.partyHealArrived(2, heal);
            origin.remoteSpells.partyHealArrived(2, heal);
        }
        assert(replies.length == requests.length && opcodesOf(caster.read()).count(Opcode.SMSG_SPELLHEALLOG) == replies.length);
        assert(second.session.state.values.health == 55u, "the remote recipient applies its own modifier once");
        assert(third.session.state.values.health == 65u, "the second bounce uses a quarter heal on either node");
        assert(alternate.session.state.values.health == 5u
            && stranger.session.state.values.health == 2u
            && remoteStranger.session.state.values.health == 1u);
        caster.write(Opcode.CMSG_CAST_SPELL, request.data);
        assert(bodyOf(caster.read(), Opcode.SMSG_CAST_RESULT) == castResultPacket(chain, SpellCastResult.notReady).body_);
        if (lastIsLocal)
            continue;

        now += cooldownMs.msecs;
        caster.write(Opcode.CMSG_CAST_SPELL, request.data);
        now += castMs.msecs;
        caster.session.update(castMs.msecs);
        assert(requests.length == 4 && requests[2].target == 9 && requests[3].target == 10);
        auto moving = cast(PlayerState) second.session.state;
        const before = moving.position;
        moving.movement.position.x += 50;
        owner.map(0).relocated(second.session.character);
        owner.remoteSpells.partyHealArrived(1, requests[2]);
        moving.movement.position = before;
        owner.map(0).relocated(second.session.character);
        owner.remoteSpells.partyHealArrived(1, requests[2]);
        owner.groups.of(7).removeMember(10, RemoveMethod.leave);
        owner.remoteSpells.partyHealArrived(1, requests[3]);
        assert(replies.length == 2 && moving.values.health == 55u
            && third.session.state.values.health == 65u);
    }
}

// A cast-time heal, hostile area damage and resulting procs use the target node's combat state.
unittest
{
    import core.time : MonoTime, msecs;
    import std.format : format;
    import dmangos.bytes : ByteWriter, floatBits;
    import dmangos.cluster.protocol : AreaDamage, KillShare, PartyHeal;
    import dmangos.dbc : buildDbc;
    import dmangos.world.spells.aurahandlers : ProcFlag;
    import dmangos.world.spells.auras : makeAura;
    import dmangos.world.character.store : GroupRecord, GroupMemberRecord;
    import dmangos.world.data.clientdata : spellCastTimesFormat, spellRadiusFormat;
    import dmangos.world.creatures.creature : CreatureSpawn;
    import dmangos.world.core.defines : Power;
    import dmangos.world.core.grid : cellKeyAt;
    import dmangos.world.social.group : RemoveMethod;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.character.playercreate : NewSpell;
    import dmangos.world.cluster.replication : encodePlayerState, encodeState;
    import dmangos.world.spells.casting;
    import dmangos.protocol.spell;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    GroupRecord party;
    party.id = 1;
    party.leader = 7;
    party.leaderName = "Anduin";
    party.members = [GroupMemberRecord(7, "Anduin"), GroupMemberRecord(8, "Jaina")];
    db.groups[party.id] = party;
    auto origin = newCreationContext(db), owner = newCreationContext(db);
    auto relay = new TestPlayerRelay(origin, owner);
    auto now = MonoTime.currTime;
    origin.clock = owner.clock = () => now;
    enum uint prayer = 596, blast = 55013, echo = 55014, bolt = 55015, healProc = 55016, buff = 55017,
        retaliation = 55018;
    enum uint cost = 12, school = 3, castMs = 1_500;
    foreach (node; [origin, owner])
    {
        node.editClientData.spellCastTimes = typeof(node.editClientData.spellCastTimes).parse(buildDbc(spellCastTimesFormat,
            [[1u, castMs, 0, castMs]]), "SpellCastTimes.dbc");
        uint[spellRadiusFormat.length] radiusRow;
        radiusRow[0] = 1;
        const float radius = 20;
        radiusRow[1] = floatBits(radius);
        node.editClientData.spellRadii = typeof(node.editClientData.spellRadii).parse(buildDbc(spellRadiusFormat, [radiusRow[]]),
            "SpellRadius.dbc");
        auto heal = testSpell(prayer, SpellEffect.heal, ImplicitTarget.partyInRange, 60, 1);
        heal.casting.radiusIndex[0] = 1;
        heal.casting.manaCost = cost;
        heal.casting.powerType = Power.mana;
        heal.attributesEx2 |= spellAttrEx2CantCrit;
        node.worldData.spells.byId[prayer] = heal;
        auto attack = testSpell(blast, SpellEffect.schoolDamage, ImplicitTarget.casterSource, 30);
        attack.casting.radiusIndex[0] = 1;
        attack.casting.implicitTargetB[0] = ImplicitTarget.enemiesAroundSource;
        attack.casting.school = school;
        attack.attributesEx2 |= spellAttrEx2CantCrit;
        attack.casting.attributesEx3 |= spellAttrEx3AlwaysHit;
        node.worldData.spells.byId[blast] = attack;
        auto trigger = testSpell(bolt, SpellEffect.schoolDamage, ImplicitTarget.enemy, 25);
        trigger.casting.school = school;
        trigger.attributesEx2 |= spellAttrEx2CantCrit;
        trigger.casting.attributesEx3 |= spellAttrEx3AlwaysHit;
        node.worldData.spells.byId[bolt] = trigger;
        auto sign = testSpell(buff, SpellEffect.applyAura, ImplicitTarget.caster, 1);
        sign.casting.applyAuraName[0] = AuraType.modStat;
        node.worldData.spells.byId[buff] = sign;
        foreach (id, event; [echo: ProcFlag.dealHarmfulSpell, healProc: ProcFlag.dealHelpfulSpell,
            retaliation: ProcFlag.takeHarmfulSpell])
        {
            auto aura = testSpell(id, SpellEffect.applyAura, ImplicitTarget.caster, 0);
            aura.casting.applyAuraName[0] = AuraType.procTriggerSpell;
            aura.casting.procFlags = event;
            aura.casting.procChance = 100;
            aura.casting.procCharges = 1;
            aura.triggerSpell[0] = id == healProc ? buff : bolt;
            node.worldData.spells.byId[id] = aura;
        }
    }

    const at = Position(100, 100, 40);
    auto caster = loggedIn(origin, db, 7, "Anduin", at, characterLevel: 20, setup: (ref c) {
        c.classId = classMage;
        c.power[Power.mana] = 80;
        c.spells = [NewSpell(prayer, true), NewSpell(blast, true)];
    });
    const near = Position(at.x + 6, at.y, at.z);
    auto target = loggedIn(owner, db, 8, "Jaina", near, characterLevel: 20);
    auto healer = cast(PlayerState) caster.session.state;
    auto healed = cast(PlayerState) target.session.state;
    healer.values.setPower(Power.mana, healer.values.maxPower(Power.mana));
    healer.values.setMaxHealth(200u);
    healer.values.setHealth(200u);
    healed.values.setMaxHealth(100u);
    healed.values.setHealth(80u);
    owner.map(0).replicaCreated(1, cellKeyAt(at.x, at.y), 7, encodePlayerState(healer, 0));
    healed.movement.position.x += 40;
    origin.map(0).replicaCreated(2, cellKeyAt(healed.position.x, near.y), 8, encodePlayerState(healed, 0));
    healed.movement.position = near;
    auto proto = owner.worldData.creatureTemplates.edit(creatureInnkeeper);
    proto.minLootGold = proto.maxLootGold = 1;
    auto spawn = CreatureSpawn(91_000, creatureInnkeeper, 0, near.x + 2, near.y, near.z);
    auto mob = owner.creatureFactory.make(&spawn);
    owner.map(0).addObject(mob);
    mob.values.setLevel(20u);
    mob.values.set!UNIT_FIELD_RESISTANCES(school, 0u);
    mob.values.setMaxHealth(100u);
    mob.values.setHealth(50u);
    mob.ai.attackedBy(target.session.character.unit);
    origin.map(0).replicaCreated(2, cellKeyAt(mob.position.x, mob.position.y), mob.guid, encodeState(mob, 0));

    PartyHeal[] heals, receipts;
    origin.cluster.sendPartyHeal = (ushort peer, const ref PartyHeal value) { heals ~= value; return peer == 2; };
    owner.cluster.sendPartyHeal = (ushort peer, const ref PartyHeal value) { receipts ~= value; return peer == 1; };
    ByteWriter castPrayer;
    castPrayer.put(prayer);
    castPrayer.put(cast(ushort) TargetFlags.unit);
    castPrayer.putPackedGuid(healed.guid); // the client's selected unit is on the other node
    ByteWriter cancel;
    cancel.put(prayer);
    const mana = healer.values.power(Power.mana);
    caster.write(Opcode.CMSG_CAST_SPELL, castPrayer.data);
    assert(relay.remote is null, "a caster-centered party heal stays here even with a remote unit selected");
    caster.write(Opcode.CMSG_CANCEL_CAST, cancel.data);
    caster.session.update(castMs.msecs);
    assert(!heals.length && healer.values.power(Power.mana) == mana);
    caster.write(Opcode.CMSG_CAST_SPELL, castPrayer.data);
    assert(!heals.length);
    origin.map(0).replicaCreated(2, cellKeyAt(near.x, near.y), 8, encodePlayerState(healed, 0));
    now += castMs.msecs;
    caster.session.update(castMs.msecs);
    assert(heals.length == 1 && healer.values.power(Power.mana) == mana - cost);
    caster.session.character.auras.add(makeAura(healProc in origin.worldData.spells.byId, 7, 20, -1, Yes.positive, [0, 0, 0]));
    owner.remoteSpells.partyHealArrived(1, heals[0]);
    owner.remoteSpells.partyHealArrived(1, heals[0]);
    assert(receipts.length == 1 && healed.values.health == 100u);
    assert(mob.ai.threatOf(7) == 10, "threat uses restored health rather than overhealing");
    origin.remoteSpells.partyHealArrived(2, receipts[0]);
    origin.remoteSpells.partyHealArrived(2, receipts[0]);
    assert(caster.session.character.hasAuraOf(buff) && !caster.session.character.hasAuraOf(healProc));

    origin.groups.of(7).removeMember(8, RemoveMethod.leave);
    owner.groups.of(7).removeMember(8, RemoveMethod.leave);
    owner.cluster.sendQuestLootCheck = (ushort peer, const ref QuestLootCheck check) => peer == 1;
    AreaDamage[] hits, replies, counterattacks;
    KillShare[] shares;
    origin.cluster.sendAreaDamage = (ushort peer, const ref AreaDamage value) {
        if (!value.reply)
            hits ~= cast(AreaDamage) value;
        return peer == 2;
    };
    owner.cluster.sendAreaDamage = (ushort peer, const ref AreaDamage value) {
        if (value.reply)
            replies ~= cast(AreaDamage) value;
        else
            counterattacks ~= cast(AreaDamage) value;
        return peer == 1;
    };
    owner.cluster.killShareElsewhere = (ushort node, const ref KillShare share) { assert(node == 1); shares ~= share; };
    caster.session.character.auras.add(makeAura(echo in origin.worldData.spells.byId, 7, 20, -1, Yes.positive, [0, 0, 0]));
    bool added;
    mob.receiveAura(makeAura(retaliation in owner.worldData.spells.byId, mob.guid, 20, -1, Yes.positive, [0, 0, 0]), added);
    ByteWriter attack;
    attack.put(blast);
    attack.put(cast(ushort) TargetFlags.unit);
    attack.putPackedGuid(mob.guid);
    caster.write(Opcode.CMSG_CAST_SPELL, attack.data);
    assert(relay.remote is null, "a caster-centered attack stays here even with a remote unit selected");
    assert(hits.length == 1 && hits[0].target == mob.guid);
    owner.remoteSpells.areaDamageArrived(1, hits[0]);
    owner.remoteSpells.areaDamageArrived(1, hits[0]);
    assert(mob.values.health == 20u && mob.lootRecipient == 7 && mob.ai.threatOf(7) == 40,
        format!"health %s, tapper %s, threat %s, hit %s, replies %s"(mob.values.health,
            mob.lootRecipient, mob.ai.threatOf(7), hits[0].amount, replies));
    assert(replies.length == 1);
    assert(counterattacks.length == 1 && counterattacks[0].triggered && counterattacks[0].caster == mob.guid);
    origin.remoteSpells.areaDamageArrived(2, counterattacks[0]);
    const after = healer.values.health;
    assert(after < 200, "the creature's proc struck a player on another node");
    origin.remoteSpells.areaDamageArrived(2, counterattacks[0]);
    assert(healer.values.health == after);
    origin.remoteSpells.areaDamageArrived(2, replies[0]);
    origin.remoteSpells.areaDamageArrived(2, replies[0]);
    assert(hits.length == 2 && hits[1].triggered && hits[1].spell == bolt);
    owner.remoteSpells.areaDamageArrived(1, hits[1]);
    owner.remoteSpells.areaDamageArrived(1, hits[1]);
    assert(!mob.alive && mob.loot !is null && 7UL in mob.loot.owners);
    assert(mob.loot.canLoot(7) && mob.loot.replicaLooters() == [7UL]);
    assert(mob.loot.remoteMembers.get(7, 0) == 1, "the solo tapper can also receive quest-loot eligibility checks");
    assert(shares.length == 1 && shares[0].target == 7 && shares[0].victim == mob.guid);
}

// An instant party heal uses one cast and reaches each eligible local or remote member once.
unittest
{
    import core.time : MonoTime;
    import std.algorithm.searching : count;
    import dmangos.bytes : ByteReader, ByteWriter, floatBits;
    import dmangos.cluster.protocol : PartyHeal;
    import dmangos.dbc : buildDbc;
    import dmangos.world.spells.auras : makeAura;
    import dmangos.world.character.store : GroupRecord, GroupMemberRecord;
    import dmangos.world.data.clientdata : spellRadiusFormat;
    import dmangos.world.core.defines : Power;
    import dmangos.world.core.grid : cellKeyAt;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.character.playercreate : NewSpell;
    import dmangos.world.cluster.replication : encodePlayerState;
    import dmangos.world.spells.casting;
    import dmangos.protocol.spell;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    GroupRecord party;
    party.id = 1;
    party.leader = 7;
    party.leaderName = "Anduin";
    party.isRaid = true;
    party.members = [GroupMemberRecord(7, "Anduin"), GroupMemberRecord(8, "Jaina"),
        GroupMemberRecord(9, "Varian"), GroupMemberRecord(10, "Khadgar"), GroupMemberRecord(11, "Uther"),
        GroupMemberRecord(12, "Medivh", false, 1)];
    db.groups[party.id] = party;
    auto origin = newCreationContext(db), owner = newCreationContext(db);
    origin.nodeId = 1;
    owner.nodeId = 2;
    owner.cluster.ownsCell = (uint, ulong) => false;
    auto now = MonoTime.currTime;
    origin.clock = owner.clock = () => now;
    enum uint heal = 55005, healerAura = 55006, reduced = 55007, cost = 12;
    const float area = 20;
    const areaBits = floatBits(area);
    foreach (node; [origin, owner])
    {
        uint[spellRadiusFormat.length] radiusRow;
        radiusRow[0] = 1;
        radiusRow[1] = areaBits;
        node.editClientData.spellRadii = typeof(node.editClientData.spellRadii).parse(buildDbc(spellRadiusFormat, [radiusRow[]]),
            "SpellRadius.dbc");
        auto partyHeal = testSpell(heal, SpellEffect.heal, ImplicitTarget.partyInRange, 20);
        partyHeal.casting.radiusIndex[0] = 1;
        partyHeal.casting.powerType = Power.mana;
        partyHeal.casting.manaCost = cost;
        partyHeal.recoveryTime = 5_000;
        partyHeal.attributesEx2 |= spellAttrEx2CantCrit;
        node.worldData.spells.byId[heal] = partyHeal;
        auto bonus = testSpell(healerAura, SpellEffect.applyAura, ImplicitTarget.caster, 50);
        bonus.casting.applyAuraName[0] = AuraType.modHealingDonePercent;
        node.worldData.spells.byId[healerAura] = bonus;
        auto penalty = testSpell(reduced, SpellEffect.applyAura, ImplicitTarget.caster, -50);
        penalty.casting.applyAuraName[0] = AuraType.modHealingPct;
        node.worldData.spells.byId[reduced] = penalty;
    }

    const start = Position(-8949.95f, -132.49f, 83.53f);
    const near = Position(start.x + 5, start.y, start.z), far = Position(start.x + 35, start.y, start.z);
    auto caster = loggedIn(origin, db, 7, "Anduin", start, setup: (ref c) {
        c.classId = classMage;
        c.power[Power.mana] = 80;
        c.spells = [NewSpell(heal, true)];
    });
    auto local_ = loggedIn(origin, db, 8, "Jaina", near);
    auto remote = loggedIn(owner, db, 9, "Varian", near);
    auto distant = loggedIn(owner, db, 10, "Khadgar", far);
    auto moving = loggedIn(owner, db, 11, "Uther", near);
    auto otherSubgroup = loggedIn(owner, db, 12, "Medivh", near);
    auto healer = cast(PlayerState) caster.session.state;
    auto other = cast(PlayerState) remote.session.state;
    foreach (session; [caster.session, local_.session, remote.session, distant.session, moving.session,
        otherSubgroup.session])
    {
        auto player = cast(PlayerState) session.state;
        player.values.setMaxHealth(100u);
        player.values.setHealth(20u);
        if (player.guid >= 9)
        {
            const p = player.position;
            origin.map(0).replicaCreated(2, cellKeyAt(p.x, p.y), player.guid, encodePlayerState(player, 0));
        }
    }
    caster.session.character.auras.add(makeAura(healerAura in origin.worldData.spells.byId, healer.guid, 1, -1, Yes.positive, [50, 0, 0]));
    remote.session.character.auras.add(makeAura(reduced in owner.worldData.spells.byId, other.guid, 1, -1, No.positive, [-50, 0, 0]));
    remote.write(Opcode.CMSG_TOGGLE_PVP, [ubyte(1)]);
    caster.read();

    PartyHeal[] requests, replies;
    origin.cluster.sendPartyHeal = (ushort peer, const ref PartyHeal message) {
        assert(peer == 2 && !message.landed);
        requests ~= message;
        return true;
    };
    owner.cluster.sendPartyHeal = (ushort peer, const ref PartyHeal message) {
        assert(peer == 1 && message.landed);
        replies ~= message;
        return true;
    };
    const mana = healer.values.power(Power.mana);
    ByteWriter request;
    request.put(heal);
    request.put(cast(ushort) TargetFlags.self);
    caster.write(Opcode.CMSG_CAST_SPELL, request.data);
    assert(healer.values.power(Power.mana) == mana - cost);
    assert(healer.values.health == 50u && local_.session.state.values.health == 50u);
    assert(other.values.health == 20u && requests.length == 2);
    assert(requests[0].target == 9 && requests[1].target == 11, "distance and raid subgroup filter the remote targets");
    assert(requests[0].amount == 30 && requests[1].sequence > requests[0].sequence);
    auto castResult = ByteReader(bodyOf(caster.read(), Opcode.SMSG_SPELL_GO));
    assert(castResult.readPackedGuid() == 7 && castResult.readPackedGuid() == 7 && castResult.read!uint == heal);
    castResult.read!ushort;
    assert(castResult.read!ubyte == 4, "the cast packet lists both the local and remote targets");
    assert(castResult.read!ulong == 7 && castResult.read!ulong == 8
        && castResult.read!ulong == 9 && castResult.read!ulong == 11);

    auto movingPlayer = cast(PlayerState) moving.session.state;
    movingPlayer.movement.position = far;
    owner.map(0).relocated(moving.session.character);
    owner.remoteSpells.partyHealArrived(1, requests[0]);
    owner.remoteSpells.partyHealArrived(1, requests[0]);
    owner.remoteSpells.partyHealArrived(1, requests[1]);
    movingPlayer.movement.position = near;
    owner.map(0).relocated(moving.session.character);
    owner.remoteSpells.partyHealArrived(1, requests[1]);

    assert(other.values.health == 35u, "only the target node applies its healing penalty, once");
    assert(distant.session.state.values.health == 20u
        && otherSubgroup.session.state.values.health == 20u
        && movingPlayer.values.health == 20u);
    assert(replies.length == 1 && replies[0].amount == 15);
    assert(!caster.session.character.pvp.isPvP);
    origin.remoteSpells.partyHealArrived(2, replies[0]);
    origin.remoteSpells.partyHealArrived(2, replies[0]);
    const logged = caster.read();
    assert(opcodesOf(logged).count(Opcode.SMSG_SPELLHEALLOG) == 1);
    assert(bodyOf(logged, Opcode.SMSG_SPELLHEALLOG) == healLog(9, 7, heal, 15, false).body_);
    assert(caster.session.character.pvp.isPvP, "helping a flagged member flags the caster only after the heal lands");
    const cooldowns = caster.session.character.spells.cooldowns.running();
    assert(cooldowns.length == 1 && cooldowns[0].spell == heal);
    caster.write(Opcode.CMSG_CAST_SPELL, request.data);
    assert(bodyOf(caster.read(), Opcode.SMSG_CAST_RESULT) == castResultPacket(heal, SpellCastResult.notReady).body_);
    assert(healer.values.power(Power.mana) == mana - cost && requests.length == 2);
}

// Cross-node player spells validate on both nodes and use the normal cast, cost and cooldown once.
unittest
{
    import core.time : MonoTime, msecs;
    import std.algorithm.comparison : among;
    import std.algorithm.searching : count;
    import std.file : rmdirRecurse, tempDir;
    import std.format : format;
    import std.path : buildPath;
    import dmangos.bytes : ByteWriter;
    import dmangos.dbc : buildDbc;
    import dmangos.vmap.maptree : toInternal;
    import dmangos.world.data.clientdata : chrRacesFormat, factionTemplateFormat, spellCastTimesFormat, spellDurationFormat,
        spellRangeFormat;
    import dmangos.world.core.config : WorldConfig;
    import dmangos.world.core.defines : Power, UnitFlags;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.character.playercreate : NewSpell;
    import dmangos.world.combat.pvp : pvpFlagMs;
    import dmangos.world.combat.relations : PlayerFlagsPvP;
    import dmangos.world.cluster.replication : encodePlayerState;
    import dmangos.world.spells.casting;
    import dmangos.protocol.spell;
    import dmangos.world.core.terrain : writeTestHouseVmaps;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;
    import dmangos.world.core.grid : cellKeyAt;

    const directory = buildPath(tempDir, imported!"std.format".format!"dmangos-spell-handoff-test-%s"(imported!"std.process".thisProcessID));
    writeTestHouseVmaps(directory);
    scope (exit)
        rmdirRecurse(directory);
    Position insideHouse(float x, float y)
    {
        const point = toInternal(x, y, 50);
        return Position(point.x, point.y, point.z);
    }
    import dmangos.bytes : bits = floatBits;
    enum Scenario
    {
        heal, buff, farBefore, wallBefore, enemy, combat, farOnArrival, wallOnArrival, wallDuringCast, cancel,
        damage, debuff, unflagged, friendly, flagExpiresOnArrival, immuneDuringCast, hostileWallOnArrival, freeForAll,
        hostileCancel
    }
    import std.traits : EnumMembers;

    foreach (scenario; [EnumMembers!Scenario])
    {
        auto db = newDatabase();
        void configure(ref WorldConfig config)
        {
            config.dataDir = directory;
            config.rateHealth = config.rateMana = 0;
            if (scenario == Scenario.freeForAll)
                config.gameType = 16;
        }
        auto origin = newCreationContext(db, &configure), owner = newCreationContext(db, &configure);
        auto relay = new TestPlayerRelay(origin, owner);
        auto now = MonoTime.currTime;
        origin.clock = owner.clock = () => now;
        enum uint heal = 55001, buff = 55002, damage = 55003, debuff = 55004, cost = 12, recovery = 4_000;
        const hostile = scenario.among(Scenario.damage, Scenario.debuff, Scenario.unflagged, Scenario.friendly,
            Scenario.flagExpiresOnArrival, Scenario.immuneDuringCast, Scenario.hostileWallOnArrival, Scenario.freeForAll,
            Scenario.hostileCancel) != 0;
        const otherFaction = scenario == Scenario.enemy
            || (hostile && scenario != Scenario.friendly && scenario != Scenario.freeForAll);
        uint[chrRacesFormat.length] human, orc;
        human[0] = raceHuman;
        human[2] = human[8] = 7; // faction template and team
        orc[0] = raceOrc;
        orc[2] = orc[8] = 1;
        foreach (node; [origin, owner])
        {
            node.editClientData.races = typeof(node.editClientData.races).parse(buildDbc(chrRacesFormat, [human[], orc[]]),
                "ChrRaces.dbc");
            node.editClientData.factionTemplates = typeof(node.editClientData.factionTemplates).parse(buildDbc(factionTemplateFormat,
                [[7u, 1, 0, 2, 2, 4, 0, 0, 0, 0, 0, 0, 0, 0], [1u, 2, 0, 4, 4, 2, 0, 0, 0, 0, 0, 0, 0, 0]]),
                "FactionTemplate.dbc");
            node.editClientData.spellCastTimes = typeof(node.editClientData.spellCastTimes).parse(buildDbc(spellCastTimesFormat,
                [[1u, 1_500, 0, 1_500]]), "SpellCastTimes.dbc");
            uint[spellRangeFormat.length] rangeRow;
            rangeRow[0] = 1;
            rangeRow[2] = bits(30);
            node.editClientData.spellRanges = typeof(node.editClientData.spellRanges).parse(buildDbc(spellRangeFormat,
                [rangeRow[]]), "SpellRange.dbc");
            node.editClientData.spellDurations = typeof(node.editClientData.spellDurations).parse(buildDbc(spellDurationFormat,
                [[1u, 60_000, 0, 60_000]]), "SpellDuration.dbc");
            auto directHeal = testSpell(heal, SpellEffect.heal, ImplicitTarget.friend, 20, 1);
            directHeal.attributesEx2 |= spellAttrEx2CantCrit;
            auto statBuff = testSpell(buff, SpellEffect.applyAura, ImplicitTarget.unitRaid, 5);
            statBuff.casting.applyAuraName[0] = AuraType.modStat;
            statBuff.casting.durationIndex = 1;
            auto firebolt = testSpell(damage, SpellEffect.schoolDamage, ImplicitTarget.enemy, 20, 1);
            firebolt.attributesEx2 |= spellAttrEx2CantCrit;
            firebolt.casting.attributesEx3 |= spellAttrEx3AlwaysHit;
            firebolt.casting.school = 2;
            auto slow = testSpell(debuff, SpellEffect.applyAura, ImplicitTarget.enemy, -30);
            slow.casting.attributesEx3 |= spellAttrEx3AlwaysHit;
            slow.casting.applyAuraName[0] = AuraType.modDecreaseSpeed;
            slow.casting.durationIndex = 1;
            foreach (spell; [directHeal, statBuff, firebolt, slow])
            {
                spell.casting.manaCost = cost;
                spell.casting.powerType = Power.mana;
                spell.casting.startRecoveryTime = 1_500;
                spell.casting.startRecoveryCategory = 133;
                spell.recoveryTime = recovery;
                node.worldData.spells.byId[spell.id] = spell;
            }
        }

        const casterAt = insideHouse(16002, 16105);
        const near = insideHouse(16002, 16108), behindWall = insideHouse(16008, 16105);
        const far = insideHouse(16002, 16165);
        const targetAt = scenario == Scenario.farBefore ? far : scenario == Scenario.wallBefore ? behindWall : near;
        auto caster = loggedIn(origin, db, 7, "Anduin", casterAt, setup: (ref c) {
            c.classId = classMage;
            c.power[Power.mana] = 80;
            c.spells = [NewSpell(heal, true), NewSpell(buff, true), NewSpell(damage, true), NewSpell(debuff, true)];
        });
        if (scenario == Scenario.heal)
        {
            caster.write(Opcode.CMSG_TOGGLE_PVP, [ubyte(1)]);
            caster.write(Opcode.CMSG_TOGGLE_PVP, [ubyte(0)]);
            caster.session.character.pvp.update(pvpFlagMs - 500);
        }
        auto target = loggedIn(owner, db, 8, "Jaina", targetAt, race: otherFaction ? raceOrc : raceHuman);
        if (scenario == Scenario.combat)
        {
            auto me = cast(PlayerState) caster.session.state;
            me.values.addFlags!UNIT_FIELD_FLAGS(UnitFlags.inCombat);
        }
        auto recipient = cast(PlayerState) target.session.state;
        const startingHealth = hostile ? 40u : 10u;
        recipient.values.setHealth(startingHealth);
        if (scenario == Scenario.freeForAll)
        {
            auto me = cast(PlayerState) caster.session.state;
            me.values.addFlags!PLAYER_FLAGS(PlayerFlagsPvP.freeForAll);
            recipient.values.addFlags!PLAYER_FLAGS(PlayerFlagsPvP.freeForAll);
        }
        else if (hostile && scenario != Scenario.unflagged)
            target.write(Opcode.CMSG_TOGGLE_PVP, [ubyte(1)]);
        const mana = caster.session.state.values.power(Power.mana);
        assert(mana >= cost);
        const targetCell = cellKeyAt(targetAt.x, targetAt.y);
        origin.map(0).replicaCreated(2, targetCell, recipient.guid, encodePlayerState(recipient, 0));
        assert(origin.map(0).inLineOfSight(casterAt, targetAt) == (scenario != Scenario.wallBefore));

        const id = hostile ? (scenario == Scenario.debuff ? debuff : damage) : (scenario == Scenario.buff ? buff : heal);
        ByteWriter request;
        request.put(id);
        request.put(cast(ushort)(hostile ? TargetFlags.unitEnemy : TargetFlags.unit));
        request.putPackedGuid(recipient.guid);
        caster.write(Opcode.CMSG_CAST_SPELL, request.data);
        const initialPackets = caster.read();
        const refusedAtSource = scenario == Scenario.farBefore || scenario == Scenario.wallBefore
            || scenario == Scenario.enemy || scenario == Scenario.combat || scenario == Scenario.friendly
            || scenario == Scenario.unflagged;
        if (refusedAtSource)
        {
            const result = scenario == Scenario.farBefore ? SpellCastResult.outOfRange
                : scenario == Scenario.wallBefore ? SpellCastResult.lineOfSight
                : scenario == Scenario.enemy ? SpellCastResult.targetEnemy
                : scenario == Scenario.combat ? SpellCastResult.affectingCombat : SpellCastResult.targetFriendly;
            assert(relay.remote is null && caster.session.character !is null);
            assert(bodyOf(initialPackets, Opcode.SMSG_CAST_RESULT) == castResultPacket(id, result).body_);
            assert(caster.session.state.values.power(Power.mana) == mana);
            assert(recipient.values.health == startingHealth);
            continue;
        }

        assert(relay.remote !is null && caster.session.character is null,
            format!"%s did not hand off: %s"(scenario, bodyOf(initialPackets, Opcode.SMSG_CAST_RESULT)));
        assert(relay.remote.state.values.power(Power.mana) == mana);
        if (scenario == Scenario.heal)
            assert(relay.remote.state.values.unitFlags & UnitFlags.pvp,
                "the caster keeps their timed PvP flag during handoff");
        if (scenario == Scenario.freeForAll)
            assert(relay.remote.state.values.get!PLAYER_FLAGS & PlayerFlagsPvP.freeForAll,
                "the caster keeps their free-for-all eligibility");
        if (scenario == Scenario.farOnArrival || scenario == Scenario.wallOnArrival || scenario == Scenario.hostileWallOnArrival)
        {
            recipient.movement.position = scenario == Scenario.farOnArrival ? far : behindWall;
            owner.map(0).relocated(target.session.character);
        }
        if (scenario == Scenario.flagExpiresOnArrival)
        {
            target.write(Opcode.CMSG_TOGGLE_PVP, [ubyte(0)]);
            target.session.character.pvp.update(pvpFlagMs);
            assert(!(recipient.values.unitFlags & UnitFlags.pvp));
        }
        if (scenario == Scenario.cancel || scenario == Scenario.hostileCancel)
        {
            ByteWriter cancel;
            cancel.put(id);
            caster.write(Opcode.CMSG_CANCEL_CAST, cancel.data);
            assert(bodyOf(caster.read(), Opcode.SMSG_CAST_RESULT) == castResultPacket(id, SpellCastResult.interrupted).body_);
        }
        if (scenario == Scenario.heal || scenario == Scenario.damage)
        {
            caster.write(Opcode.CMSG_CAST_SPELL, request.data);
            assert(bodyOf(caster.read(), Opcode.SMSG_CAST_RESULT) == castResultPacket(id, SpellCastResult.spellInProgress).body_);
        }
        relay.remote.update(50.msecs);
        if (scenario == Scenario.wallDuringCast)
        {
            assert(opcodesOf(caster.read()).count(Opcode.SMSG_SPELL_START) == 1);
            recipient.movement.position = behindWall;
            owner.map(0).relocated(target.session.character);
        }
        if (scenario == Scenario.immuneDuringCast)
        {
            assert(opcodesOf(caster.read()).count(Opcode.SMSG_SPELL_START) == 1);
            recipient.values.addFlags!UNIT_FIELD_FLAGS(UnitFlags.immuneToPlayer);
        }
        now += 1_500.msecs;
        relay.remote.update(1_500.msecs);
        const packets = caster.read();
        const damaged = scenario == Scenario.damage || scenario == Scenario.freeForAll;
        const succeeded = scenario == Scenario.heal || scenario == Scenario.buff || damaged || scenario == Scenario.debuff;
        assert(opcodesOf(packets).count(Opcode.SMSG_SPELL_GO) == (succeeded ? 1 : 0));
        if (!succeeded && scenario != Scenario.cancel && scenario != Scenario.hostileCancel)
        {
            const result = scenario == Scenario.farOnArrival ? SpellCastResult.outOfRange
                : scenario == Scenario.flagExpiresOnArrival || scenario == Scenario.immuneDuringCast
                    ? SpellCastResult.targetFriendly : SpellCastResult.lineOfSight;
            assert(bodyOf(packets, Opcode.SMSG_CAST_RESULT) == castResultPacket(id, result).body_);
        }
        const expectedHealth = scenario == Scenario.heal ? startingHealth + 20 : damaged ? startingHealth - 20 : startingHealth;
        assert(recipient.values.health == expectedHealth);
        if (scenario == Scenario.heal)
            assert(!(relay.remote.state.values.unitFlags & UnitFlags.pvp),
                "the flag expires when its remaining time runs out");
        assert((recipient.auras.find(buff) !is null) == (scenario == Scenario.buff));
        auto slow = recipient.auras.find(debuff);
        assert((slow !is null) == (scenario == Scenario.debuff));
        if (slow !is null)
            assert(!slow.positive && slow.amount[0] == -30);
        assert(relay.remote.state.values.power(Power.mana) == (succeeded ? mana - cost : mana));
        const cooldowns = relay.remote.character.spells.cooldowns.running();
        assert(cooldowns.length == (succeeded ? 1 : 0));
        if (succeeded)
        {
            assert(cooldowns[0].spell == id);
            caster.write(Opcode.CMSG_CAST_SPELL, request.data);
            assert(bodyOf(caster.read(), Opcode.SMSG_CAST_RESULT) == castResultPacket(id, SpellCastResult.notReady).body_);
            relay.remote.update(50.msecs);
            assert(relay.remote.state.values.power(Power.mana) == mana - cost);
            assert(opcodesOf(caster.read()).count(Opcode.SMSG_SPELL_GO) == 0);
        }
    }
}

/**
 * A cast with a cast time: started, gone after it, the damage dealt; moving interrupts the next.
 * A heal on oneself. A spell on the next swing replaces it. An item's spell takes its user home.
 */
unittest
{
    import core.time : MonoTime, msecs, seconds;
    import std.algorithm.searching : canFind;
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : factionTemplateFormat, spellCastTimesFormat, spellRangeFormat;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.session.opcodes;
    import dmangos.world.session.packets : ClientGuid, ClientTeleportAck;
    import dmangos.world.character.player : HomeBind, PlayerState;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import dmangos.world.character.teleport : moveTo;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;
    import dmangos.bytes : ByteWriter;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    import dmangos.bytes : bits = floatBits;
    context.editClientData.spellCastTimes = typeof(context.editClientData.spellCastTimes).parse(buildDbc(spellCastTimesFormat,
        [[1u, 0, 0, 0], [2u, 1500, 0, 1500]]), "SpellCastTimes.dbc");
    context.editClientData.spellRanges = typeof(context.editClientData.spellRanges).parse(buildDbc(spellRangeFormat,
        [[1u, bits(0), bits(30), 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]]), "SpellRange.dbc");
    enum uint bolt = 90001, mend = 90002, strike = 90003, home = 90004;
    with (context.worldData.spells)
    {
        byId[bolt] = testSpell(bolt, 2, 6, 10, 2);           // 10 damage at an enemy, 1.5 s
        byId.edit(bolt).casting.interruptFlags = 0x01;
        byId[mend] = testSpell(mend, 10, 1, 20);              // heals oneself 20
        byId[strike] = testSpell(strike, 17, 6, 11);          // next swing: weapon + 11
        byId.edit(strike).attributes = 0x4;
        byId.edit(strike).casting.dmgClass = DamageClass.melee;
        byId[home] = testSpell(home, 5, 1, 0);                // home
        byId.edit(home).casting.implicitTargetB[0] = ImplicitTarget.homeBind;
    }
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
    anduin.read();
    auto me = cast(PlayerState) anduin.session.state;
    me.spells ~= [bolt, mend, strike];
    auto keeper = cast(Creature) context.map(0).findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
    // The innkeeper an enemy of 500 health.
    enum uint players = 1, monsters = 8;
    const humans = me.values.factionTemplate;
    context.editClientData.factionTemplates = typeof(context.editClientData.factionTemplates).parse(buildDbc(factionTemplateFormat,
        [[humans, 1, 0, players | 2, 2, monsters, 0, 0, 0, 0, 0, 0, 0, 0], [14u, 14, 0, monsters, monsters, players, 0,
        0, 0, 0, 0, 0, 0, 0]]), "FactionTemplate.dbc");
    keeper.factionTemplate = context.clientData.factionTemplates.lookup(14);
    keeper.values.setMaxHealth(500u);
    keeper.values.setHealth(500u);
    keeper.values.setLevel(1u);

    ubyte[] castAt(uint spell, ulong target)
    {
        ByteWriter w;
        w.put(spell);
        auto t = SpellTargets(target ? TargetFlags.unit : TargetFlags.self, target);
        t.write(w);
        return w.data.dup;
    }

    // Combo points: a builder puts them on its target (at most five); a finishing move uses them (more damage
    // a point) and spends them, unless it missed.
    {
        import dmangos.world.spells.casting : SpellCastResult;

        enum uint builder = 90011, finisher = 90012;
        with (context.worldData.spells)
        {
            byId[builder] = testSpell(builder, 80, 6, 1);    // SPELL_EFFECT_ADD_COMBO_POINTS, 1 point
            byId[finisher] = testSpell(finisher, 2, 6, 10);  // 10 damage
            byId.edit(finisher).attributesEx = 0x00100000;   // a finishing move
            byId.edit(finisher).casting.pointsPerComboPoint[0] = 50;
        }
        auto session = anduin.session.character;
        assert(session.spells.castSpell((finisher in context.worldData.spells.byId), SpellTargets(TargetFlags.unit, keeper.guid),
            No.triggered, 0) == SpellCastResult.casterAuraState, "none yet (a warrior is told of Overpower's state)");
        foreach (_; 0 .. 40)
        {
            if (session.spells.combo.points >= 2)
                break;
            now += 2.seconds;
            session.spells.castSpell((builder in context.worldData.spells.byId), SpellTargets(TargetFlags.unit, keeper.guid), No.triggered, 0);
        }
        assert(session.spells.combo.points == 2 && session.spells.combo.target == keeper.guid);
        static if (!isTbc) // (2.4.3 sends them in their own packet)
            assert(me.values.getByte!PLAYER_FIELD_BYTES(1) == 2 && me.values.get!PLAYER__FIELD_COMBO_TARGET == keeper.guid,
                "the client sees them");
        foreach (_; 0 .. 10)
            session.spells.castSpell((builder in context.worldData.spells.byId), SpellTargets(TargetFlags.unit, keeper.guid), No.triggered, 0);
        assert(session.spells.combo.points <= 5);
        const pointsBefore = session.spells.combo.points;
        const before = keeper.values.health;
        now += 2.seconds;
        assert(session.spells.castSpell((finisher in context.worldData.spells.byId), SpellTargets(TargetFlags.unit, keeper.guid),
            No.triggered, 0) == SpellCastResult.ok);
        const dealt = before - keeper.values.health;
        if (session.spells.combo.points == 0)
            assert(dealt > 10 && dealt >= (10 + 50 * pointsBefore) / 4, "a hit: more a point (a partial resist at most 75%), and they are spent");
        else
            assert(dealt == 0 && session.spells.combo.points == pointsBefore, "a miss: they stay");
        keeper.values.setHealth(500u);
        now += 2.seconds; // past the global cooldown
        anduin.read();
    }

    // The bolt: started, then gone 1.5 s later, its damage dealt unless resisted.
    anduin.write(Opcode.CMSG_CAST_SPELL, castAt(bolt, keeper.guid));
    assert(opcodesOf(anduin.read()) == [Opcode.SMSG_SPELL_START]);
    anduin.session.update(1000.msecs);
    assert(!opcodesOf(anduin.read()).canFind(Opcode.SMSG_SPELL_GO), "not before its time");
    anduin.session.update(600.msecs);
    const gone = opcodesOf(anduin.read());
    assert(gone.canFind(Opcode.SMSG_CAST_RESULT) && gone.canFind(Opcode.SMSG_SPELL_GO));
    assert(gone.canFind(Opcode.SMSG_SPELLNONMELEEDAMAGELOG) || gone.canFind(Opcode.SMSG_SPELLLOGMISS));
    assert(keeper.ai.inCombat, "attacked by a spell, it fights");
    if (gone.canFind(Opcode.SMSG_SPELLNONMELEEDAMAGELOG))
        assert(keeper.values.health <= 490);

    // Again, but moving interrupts it.
    anduin.write(Opcode.CMSG_CAST_SPELL, castAt(bolt, keeper.guid));
    anduin.read();
    anduin.write(Opcode.MSG_MOVE_START_FORWARD, moveTo(Position(-8949.9f, -132.4f, 83.53f, 1.97f), 1));
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_SPELL_FAILURE));
    anduin.write(Opcode.MSG_MOVE_STOP, moveTo(Position(-8949.9f, -132.4f, 83.53f, 1.97f)));
    anduin.read();

    // A heal on oneself.
    me.values.setHealth(10u);
    anduin.write(Opcode.CMSG_CAST_SPELL, castAt(mend, 0));
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_SPELLHEALLOG));
    assert(me.values.health >= 30);

    // The strike waits for the next swing and replaces it.
    anduin.write(Opcode.CMSG_CAST_SPELL, castAt(strike, keeper.guid));
    assert(opcodesOf(anduin.read()) == [Opcode.SMSG_SPELL_START]);
    anduin.write(Opcode.CMSG_ATTACKSWING, ClientGuid(keeper.guid));
    anduin.read();
    now += 3.seconds;
    anduin.session.update(3000.msecs);
    const swung = opcodesOf(anduin.read());
    assert(swung.canFind(Opcode.SMSG_SPELL_GO) && !swung.canFind(Opcode.SMSG_ATTACKERSTATEUPDATE));

    // An item whose spell goes home.
    anduin.write(Opcode.CMSG_ATTACKSTOP, null);
    me.data.homeBind = HomeBind(0, 12, -9000, -100, 80);
    auto stone = context.worldData.items.edit(itemHearthstone);
    stone.details.spells[0].id = home;
    stone.details.spells[0].trigger = 0;
    import dmangos.world.core.defines : nullBag, nullSlot;
    import dmangos.world.character.inventory : InventoryResult, ItemPosCount;

    ItemPosCount[] dest;
    assert(me.inventory.canStoreNew(nullBag, nullSlot, dest, itemHearthstone, 1) == InventoryResult.ok);
    const carried = me.inventory.storeNew(dest, itemHearthstone);
    assert(carried !is null);
    ByteWriter use;
    use.put(carried.bagSlot);
    use.put(carried.slot);
    use.put(ubyte(1));
    SpellTargets(TargetFlags.self).write(use);
    now += 2.seconds; // the global cooldown is over
    anduin.write(Opcode.CMSG_USE_ITEM, use.data);
    assert(opcodesOf(anduin.read()).canFind(Opcode.MSG_MOVE_TELEPORT_ACK), "home");

    // A teleport to the spell's own place (`spell_target_position`): a mage's Teleport: Stormwind.
    {
        import dmangos.world.session.packets : ClientTeleportAck;
        import dmangos.world.data.worlddata : SpellTarget;

        anduin.write(Opcode.MSG_MOVE_TELEPORT_ACK, ClientTeleportAck(me.guid, 0, 0));
        anduin.read();
        enum uint teleport = 90005;
        context.worldData.spells.byId[teleport] = testSpell(teleport, 5, 1, 0);
        context.worldData.spells.edit(teleport).casting.implicitTargetB[0] = ImplicitTarget.database;
        context.worldData.spellTargets[teleport] = SpellTarget(0, Position(-8900, -120, 85, 1));
        me.spells ~= teleport;
        now += 2.seconds;
        anduin.write(Opcode.CMSG_CAST_SPELL, castAt(teleport, 0));
        assert(opcodesOf(anduin.read()).canFind(Opcode.MSG_MOVE_TELEPORT_ACK));
        anduin.write(Opcode.MSG_MOVE_TELEPORT_ACK, ClientTeleportAck(me.guid, 0, 0));
        anduin.read();
        assert(me.position.x == -8900 && me.position.y == -120);
    }
}

/**
 * A channelled spell: `MSG_CHANNEL_START` and the caster's channel fields, `MSG_CHANNEL_UPDATE` when
 * its time is up; moving cuts it short, and its aura on the target goes with it.
 */
unittest
{
    import core.time : MonoTime, msecs, seconds;
    import std.algorithm.searching : canFind;
    import dmangos.bytes : ByteWriter;
    import dmangos.dbc : buildDbc;
    import dmangos.world.spells.auras : AuraType;
    import dmangos.world.data.clientdata : spellCastTimesFormat, spellDurationFormat, spellRangeFormat;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : MovementInfo, Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.session.opcodes;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    import dmangos.bytes : bits = floatBits;
    context.editClientData.spellCastTimes = typeof(context.editClientData.spellCastTimes).parse(buildDbc(spellCastTimesFormat,
        [[1u, 0, 0, 0]]), "SpellCastTimes.dbc");
    context.editClientData.spellRanges = typeof(context.editClientData.spellRanges).parse(buildDbc(spellRangeFormat,
        [[1u, bits(0), bits(30), 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]]), "SpellRange.dbc");
    context.editClientData.spellDurations = typeof(context.editClientData.spellDurations).parse(buildDbc(spellDurationFormat,
        [[1u, 3000, 0, 3000]]), "SpellDuration.dbc");
    enum uint drain = 95400;
    context.worldData.spells.byId[drain] = testSpell(drain, 6, 6, 2); // 2 damage a second, channelled for 3 s
    with (*context.worldData.spells.edit(drain))
    {
        casting.applyAuraName[0] = AuraType.periodicDamage;
        casting.amplitude[0] = 1000;
        casting.durationIndex = 1;
        casting.dmgClass = DamageClass.none;
        casting.channelInterruptFlags = 0x08; // moving ends it
        attributesEx = 0x04;
    }
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    auto me = cast(PlayerState) anduin.session.state;
    me.spells ~= drain;
    anduin.read();
    auto keeper = cast(Creature) context.map(0).findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
    keeper.values.setMaxHealth(500u);
    keeper.values.setHealth(500u);
    void cast_()
    {
        ByteWriter w;
        w.put(drain);
        SpellTargets(TargetFlags.unit, keeper.guid).write(w);
        anduin.write(Opcode.CMSG_CAST_SPELL, w.data);
    }
    void tick(int ms)
    {
        now += ms.msecs;
        anduin.session.update(ms.msecs);
        context.map(0).update(ms.msecs);
    }

    cast_();
    assert(opcodesOf(anduin.read()).canFind(Opcode.MSG_CHANNEL_START));
    assert(me.values.get!UNIT_CHANNEL_SPELL == drain && me.values.get!UNIT_FIELD_CHANNEL_OBJECT == keeper.guid);
    tick(1500);
    tick(1600);
    assert(opcodesOf(anduin.read()).canFind(Opcode.MSG_CHANNEL_UPDATE), "its time is up");
    assert(me.values.get!UNIT_CHANNEL_SPELL == 0);

    // Again, and the player walks away: cut short, its aura gone from the innkeeper.
    now += 3.seconds;
    cast_();
    assert(keeper.auras.find(drain) !is null);
    anduin.read();
    MovementInfo step = me.movement;
    step.flags = 0x1; // forward
    ByteWriter w;
    step.write(w);
    anduin.write(Opcode.MSG_MOVE_START_FORWARD, w.data);
    const cut = opcodesOf(anduin.read());
    assert(cut.canFind(Opcode.MSG_CHANNEL_UPDATE) && keeper.auras.find(drain) is null && me.values.get!UNIT_CHANNEL_SPELL == 0);
}

/**
 * Fishing: the bobber on the water, the channel at it; used before the bite nothing is hooked; after
 * the bite (its splash) a skilled angler's catch is looted from the zone's `fishing_loot_template`.
 */
unittest
{
    import core.time : MonoTime, msecs;
    import std.algorithm.searching : canFind;
    import dmangos.bytes : ByteWriter;
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : spellCastTimesFormat, spellDurationFormat, spellRangeFormat;
    import dmangos.world.objects.gameobject : GameObject, GameObjectTemplate, GameObjectType;
    import dmangos.world.character.loot : lootRow, LootStore;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes;
    import dmangos.world.session.packets : ClientGuid;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    import dmangos.bytes : bits = floatBits;
    context.editClientData.spellCastTimes = typeof(context.editClientData.spellCastTimes).parse(buildDbc(spellCastTimesFormat,
        [[1u, 0, 0, 0]]), "SpellCastTimes.dbc");
    context.editClientData.spellRanges = typeof(context.editClientData.spellRanges).parse(buildDbc(spellRangeFormat,
        [[1u, bits(10), bits(20), 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]]), "SpellRange.dbc");
    context.editClientData.spellDurations = typeof(context.editClientData.spellDurations).parse(buildDbc(spellDurationFormat,
        [[1u, 20_000, 0, 20_000]]), "SpellDuration.dbc");
    enum uint fishing = 95500, bobberEntry = 9030;
    context.worldData.spells.byId[fishing] = testSpell(fishing, 50, 1, 0);
    with (*context.worldData.spells.edit(fishing))
    {
        miscValue[0] = bobberEntry;
        casting.durationIndex = 1;
        casting.dmgClass = DamageClass.none;
        attributesEx = 0x04; // channelled
    }
    GameObjectTemplate bobberTemplate = {entry: bobberEntry, type: GameObjectType.fishingNode, displayId: 668,
        name: "Fishing Bobber"};
    context.worldData.gameObjectTemplates[bobberEntry] = bobberTemplate;
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    auto me = cast(PlayerState) anduin.session.state;
    me.spells ~= fishing;
    me.setSkill(356, 100, 150);
    context.worldData.fishingBaseSkill[me.data.zone] = 1;
    context.worldData.loot.fishing = new LootStore("fishing_loot_template");
    context.worldData.loot.fishing.add(me.data.zone, lootRow(itemJerky, 100, 0, 1, 1, 0));
    anduin.read();
    auto map = context.map(0);
    map.waterForTests = 80; // a lake all round
    GameObject bobberNow()
    {
        foreach (o; map.objectsNear(me.position, 30))
            if (auto go = cast(GameObject) o)
                if (go.type == GameObjectType.fishingNode)
                    return go;
        return null;
    }
    void cast_()
    {
        ByteWriter w;
        w.put(fishing);
        SpellTargets(TargetFlags.self, 0).write(w);
        anduin.write(Opcode.CMSG_CAST_SPELL, w.data);
    }
    void tick(int ms)
    {
        now += ms.msecs;
        anduin.session.update(ms.msecs);
    }

    // No fishing pole worn: refused (`SPELL_FAILED_EQUIPPED_ITEM_CLASS`, with the class and subclasses wanted).
    context.worldData.spells.edit(fishing).equippedItemClass = 2;           // a weapon
    context.worldData.spells.edit(fishing).equippedItemSubClassMask = 1 << 20; // a fishing pole
    cast_();
    assert(bobberNow() is null && opcodesOf(anduin.read()).canFind(Opcode.SMSG_CAST_RESULT), "no pole");
    context.worldData.spells.edit(fishing).equippedItemClass = -1;

    cast_();
    auto bob = bobberNow();
    assert(bob !is null && bob.owner == me.guid && me.values.get!UNIT_FIELD_CHANNEL_OBJECT == bob.guid, "cast out");
    anduin.read();
    anduin.write(Opcode.CMSG_GAMEOBJ_USE, ClientGuid(bob.guid));
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_FISH_NOT_HOOKED) && bobberNow() is null, "too soon");

    now += 2000.msecs;
    cast_();
    bob = bobberNow();
    anduin.read();
    bool splashed;
    foreach (_; 0 .. 18) // the bite comes 3 to 17 seconds before the 20 end
    {
        tick(1000);
        if (opcodesOf(anduin.read()).canFind(Opcode.SMSG_GAMEOBJECT_CUSTOM_ANIM))
        {
            splashed = true;
            break;
        }
    }
    assert(splashed, "the splash");
    anduin.write(Opcode.CMSG_GAMEOBJ_USE, ClientGuid(bob.guid));
    const caught = anduin.read();
    assert(opcodesOf(caught).canFind(Opcode.SMSG_LOOT_RESPONSE), "a catch");

    // A school of fish where the bobber lands: the catch is its own, and it is counted.
    import dmangos.world.objects.gameobject : GameObjectSpawn;

    GameObjectTemplate school = {entry: 9031, type: GameObjectType.fishingHole, displayId: 1, name: "School"};
    school.data[1] = 777; // its loot
    school.data[2] = 2;
    school.data[3] = 2;   // two catches
    context.worldData.gameObjectTemplates[9031] = school;
    context.worldData.loot.gameObject.add(777, lootRow(itemSword, 100, 0, 1, 1, 0));
    const at = me.position;
    context.worldData.gameObjectSpawns ~= GameObjectSpawn(90031, 9031, 0, at.x + 15, at.y, 80, 0, [0, 0, 0, 0], 60);
    auto hole = context.objectFactory.make(context.worldData.gameObjectSpawns[$ - 1]);
    map.addObject(hole);
    now += 2000.msecs;
    cast_();
    bob = bobberNow();
    anduin.read();
    foreach (_; 0 .. 18)
    {
        tick(1000);
        if (opcodesOf(anduin.read()).canFind(Opcode.SMSG_GAMEOBJECT_CUSTOM_ANIM))
            break;
    }
    anduin.write(Opcode.CMSG_GAMEOBJ_USE, ClientGuid(bob.guid));
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_LOOT_RESPONSE) && hole.loot !is null && hole.holeMaxCatches == 2,
        "the school's catch");

    // Waters too hard for the angler: the fish escapes; or, if the server gives it, junk (entry 0).
    context.worldData.fishingBaseSkill[me.data.zone] = 500;
    context.worldData.loot.fishing.add(0, lootRow(itemShirt, 100, 0, 1, 1, 0));
    auto reelIn()
    {
        now += 2000.msecs;
        cast_();
        bob = bobberNow();
        anduin.read();
        foreach (_; 0 .. 18)
        {
            tick(1000);
            if (opcodesOf(anduin.read()).canFind(Opcode.SMSG_GAMEOBJECT_CUSTOM_ANIM))
                break;
        }
        anduin.write(Opcode.CMSG_GAMEOBJ_USE, ClientGuid(bob.guid));
        return anduin.read();
    }
    assert(opcodesOf(reelIn()).canFind(Opcode.SMSG_FISH_ESCAPED), "it got away");
    context.config.skillFailLootFishing = true;
    assert(opcodesOf(reelIn()).canFind(Opcode.SMSG_LOOT_RESPONSE), "junk");

    import dmangos.world.core.context : WorldContext;
    import dmangos.world.core.grid : cellKeyAt;
    import dmangos.world.session.inworld : ArrivalAction;
    import dmangos.world.cluster.replication : encodeState;

    now += 2000.msecs;
    cast_();
    bob = bobberNow();
    assert(bob !is null);
    const originalBobber = bob.guid;
    tick(1500);
    auto destination = new WorldContext(context.config, db, context.worldData, context.editClientData);
    destination.clock = () => now;
    auto relay = new TestPlayerRelay(context, destination);
    auto nextMap = destination.map(0);
    auto anchor = destination.spawnEditor.spawnGameObjectAt(nextMap, school.entry, at, false);
    map.replicaCreated(2, cellKeyAt(at.x, at.y), anchor.guid, encodeState(anchor, 0));
    assert(anduin.session.character.actAtReplica(anchor.guid, ArrivalAction.init));
    assert(relay.remote !is null && map.gameObjectAt(originalBobber) is null);
    auto moved = nextMap.gameObjectAt(originalBobber);
    assert(moved !is null && moved.owner == me.guid && moved.position == bob.position);
    assert(relay.remote.state.values.get!UNIT_FIELD_CHANNEL_OBJECT == originalBobber);
    anduin.read();
    bool movedSplash;
    foreach (_; 0 .. 16)
    {
        now += 1000.msecs;
        relay.remote.update(1000.msecs);
        if (opcodesOf(anduin.read()).canFind(Opcode.SMSG_GAMEOBJECT_CUSTOM_ANIM))
        {
            movedSplash = true;
            break;
        }
    }
    assert(movedSplash, "the original bobber splashes on the new owner");
    anduin.write(Opcode.CMSG_GAMEOBJ_USE, ClientGuid(originalBobber));
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_LOOT_RESPONSE));
}

/**
 * Area and chain targets: a spell around the caster (`TARGET_CASTER_COORDINATES` with
 * `TARGET_ALL_ENEMY_IN_AREA`) hits every enemy within its radius, and a chained one jumps from its
 * target to the next enemy within 10 yards.
 */
unittest
{
    import std.algorithm.searching : canFind;
    import dmangos.bytes : ByteWriter;
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : factionTemplateFormat, spellCastTimesFormat, spellRadiusFormat,
        spellRangeFormat;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.session.opcodes;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.spells.casting : ImplicitTarget, SpellTargets, TargetFlags;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    import dmangos.bytes : bits = floatBits;
    context.editClientData.spellCastTimes = typeof(context.editClientData.spellCastTimes).parse(buildDbc(spellCastTimesFormat,
        [[1u, 0, 0, 0]]), "SpellCastTimes.dbc");
    context.editClientData.spellRanges = typeof(context.editClientData.spellRanges).parse(buildDbc(spellRangeFormat,
        [[1u, bits(0), bits(30), 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]]), "SpellRange.dbc");
    context.editClientData.spellRadii = typeof(context.editClientData.spellRadii).parse(buildDbc(spellRadiusFormat,
        [[1u, bits(10), 0, 0]]), "SpellRadius.dbc");
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    auto me = cast(PlayerState) anduin.session.state;
    const humans = me.values.factionTemplate;
    enum uint players = 1, monsters = 8;
    context.editClientData.factionTemplates = typeof(context.editClientData.factionTemplates).parse(buildDbc(factionTemplateFormat,
        [[humans, 1, 0, players | 2, 2, monsters, 0, 0, 0, 0, 0, 0, 0, 0], [14u, 14, 0, monsters, 0, players, 0, 0, 0,
        0, 0, 0, 0, 0]]), "FactionTemplate.dbc");
    auto map = context.map(0);
    auto keeper = cast(Creature) map.findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
    auto trainer = cast(Creature) map.findObject(makeGuid(HighGuid.unit, creatureTrainer, trainerSpawn));
    foreach (c; [keeper, trainer])
    {
        c.factionTemplate = context.clientData.factionTemplates.lookup(14);
        c.values.setFactionTemplate(14u);
        c.values.setMaxHealth(500u);
        c.values.setHealth(500u);
    }
    enum uint blast = 95600, bolt = 95601;
    context.worldData.spells.byId[blast] = testSpell(blast, 2, ImplicitTarget.casterSource, 20);
    with (context.worldData.spells.edit(blast).casting)
    {
        implicitTargetB[0] = ImplicitTarget.enemiesAroundSource;
        radiusIndex[0] = 1;
        dmgClass = DamageClass.none;
    }
    context.worldData.spells.byId[bolt] = testSpell(bolt, 2, ImplicitTarget.enemy, 20);
    with (context.worldData.spells.edit(bolt).casting)
    {
        chainTarget[0] = 2;
        dmgClass = DamageClass.none;
    }
    me.spells ~= [blast, bolt];
    anduin.read();

    ByteWriter w;
    w.put(blast);
    SpellTargets(TargetFlags.self, 0).write(w);
    anduin.write(Opcode.CMSG_CAST_SPELL, w.data);
    assert(keeper.values.health < 500 && trainer.values.health < 500, "both within 10 yards");

    const keeperBefore = keeper.values.health, trainerBefore = trainer.values.health;
    anduin.session.character.spells.castTriggeredAt(bolt, keeper.guid); // past the global cooldown
    assert(keeper.values.health < keeperBefore && trainer.values.health < trainerBefore,
        "the bolt jumped to the trainer");

    // Spell power: +35 fire damage done (an aura), on an instant fire spell: 35 * 1.5 / 3.5 = 15 more.
    {
        import dmangos.world.spells.auras : AuraType, makeAura;

        enum uint power = 95603, fire = 95604;
        context.worldData.spells.byId[power] = testSpell(power, 6, ImplicitTarget.caster, 35);
        context.worldData.spells.edit(power).casting.applyAuraName[0] = AuraType.modDamageDone;
        context.worldData.spells.edit(power).miscValue[0] = 1 << 2; // fire
        context.worldData.spells.byId[fire] = testSpell(fire, 2, ImplicitTarget.enemy, 20);
        context.worldData.spells.edit(fire).casting.school = 2;
        context.worldData.spells.edit(fire).casting.dmgClass = DamageClass.none;
        context.worldData.spells.edit(fire).attributesEx2 |= 0x20000000; // no crit
        auto aura = makeAura((power in context.worldData.spells.byId), me.guid, 1, -1, Yes.positive, [35, 0, 0]);
        aura.passive = true;
        anduin.session.character.auras.add(aura);
        keeper.values.setLevel(me.values.level); // no resist from levels
        const before = keeper.values.health;
        anduin.session.character.spells.castTriggeredAt(fire, keeper.guid);
        assert(keeper.values.health == before - 35, "20 and 15 of spell power");

        // Healing power: +35 healing done on an instant heal of 20: 35 more.
        enum uint healing = 95605, mend = 95606;
        context.worldData.spells.byId[healing] = testSpell(healing, 6, ImplicitTarget.caster, 35);
        context.worldData.spells.edit(healing).casting.applyAuraName[0] = AuraType.modHealingDone;
        context.worldData.spells.byId[mend] = testSpell(mend, 10, ImplicitTarget.caster, 20);
        context.worldData.spells.edit(mend).attributesEx2 |= 0x20000000; // no crit
        auto healAura = makeAura((healing in context.worldData.spells.byId), me.guid, 1, -1, Yes.positive, [35, 0, 0]);
        healAura.passive = true;
        anduin.session.character.auras.add(healAura);
        me.values.setMaxHealth(500u);
        me.values.setHealth(100u);
        anduin.session.character.spells.castTriggeredAt(mend, me.guid);
        assert(me.values.health == 100 + 20 + 15, "20 and 15 of healing power");
    }

    // A missile at 10 yards a second: nothing on release, its damage when it arrives (about 2.7 yards off).
    import core.time : msecs;

    enum uint missile = 95602;
    context.worldData.spells.byId[missile] = testSpell(missile, 2, ImplicitTarget.enemy, 20);
    context.worldData.spells.edit(missile).casting.speed = 10;
    context.worldData.spells.edit(missile).casting.dmgClass = DamageClass.none;
    const flying = keeper.values.health;
    anduin.session.character.spells.castTriggeredAt(missile, keeper.guid);
    assert(keeper.values.health == flying, "still in flight");
    anduin.session.update(400.msecs);
    assert(keeper.values.health < flying, "arrived");

    // A sword's chance on hit (100%): a hit with it casts its spell at the victim.
    {
        import dmangos.world.combat : AttackType;
        import dmangos.world.core.defines : equipmentSlotMainhand, inventorySlotBag0;
        import dmangos.world.session.packets : ClientItemPos;

        enum uint smite = 95607;
        context.worldData.spells.byId[smite] = testSpell(smite, 2, ImplicitTarget.enemy, 25);
        context.worldData.spells.edit(smite).casting.school = 1; // holy: not resisted
        context.worldData.spells.edit(smite).casting.dmgClass = DamageClass.none;
        context.worldData.spells.edit(smite).casting.procChance = 100;
        context.worldData.spells.edit(smite).attributesEx2 |= 0x20000000; // no crit
        context.worldData.items.edit(itemSword).details.spells[0].id = smite;
        context.worldData.items.edit(itemSword).details.spells[0].trigger = 2; // chance on hit
        anduin.session.character.storeLoot(itemSword, 1, 0, No.sendError);
        anduin.read();
        ubyte slot;
        foreach (s; ubyte(23) .. ubyte(39))
            if (const item = me.inventory[inventorySlotBag0, s])
                if (item.entry == itemSword)
                    slot = s;
        anduin.write(Opcode.CMSG_AUTOEQUIP_ITEM, ClientItemPos(inventorySlotBag0, slot));
        anduin.read();
        assert(me.inventory.equipped(equipmentSlotMainhand) !is null);
        const struck = keeper.values.health;
        anduin.session.character.melee.castItemCombatSpells(anduin.session.character.map.unitOf(keeper), AttackType.mainHand);
        assert(keeper.values.health == struck - 25, "the proc");
        anduin.session.character.melee.castItemCombatSpells(anduin.session.character.map.unitOf(keeper), AttackType.offHand);
        assert(keeper.values.health == struck - 25, "not for the other hand");

        // An enchantment instead (a poison: its spell 100% of the time, by its amount): it procs too.
        import dmangos.world.character.enchantments : EnchantmentEffect, EnchantmentType;

        context.worldData.items.edit(itemSword).details.spells[0].id = 0;
        enum uint poison = 9001;
        context.worldData.enchantmentEffects[poison] = [EnchantmentEffect(EnchantmentType.combatSpell, 100, smite),
            EnchantmentEffect.init, EnchantmentEffect.init];
        auto sword = me.inventory.equipped(equipmentSlotMainhand);
        anduin.session.character.enchanting.enchantItem(sword.fullGuid, poison, true, 1800);
        anduin.read();
        const poisoned = keeper.values.health;
        anduin.session.character.melee.castItemCombatSpells(anduin.session.character.map.unitOf(keeper), AttackType.mainHand);
        assert(keeper.values.health == poisoned - 25, "the enchantment's proc");

        // A higher rank's proc (no amount, no rate of its own) takes its first rank's rate: Frostbrand Weapon
        // ranks 2 to 5, whose rate is listed for rank 1 only. At 1,000,000 a minute it always procs; the
        // weapon's own chance (its speed times 1.8) would land only a few in a hundred.
        import dmangos.world.spells : SpellChainNode;

        enum uint brand = 95608, frostbrand = 9002; // `smite` as its rank 2
        context.worldData.spells.chains[brand] = SpellChainNode(0, brand, 1, 0);
        context.worldData.spells.chains[smite] = SpellChainNode(brand, brand, 2, 0);
        context.worldData.enchantProcRates[brand] = 1_000_000;
        context.worldData.items.edit(itemSword).details.delay = 2600; // the rate is a minute's, at its speed
        context.worldData.enchantmentEffects[frostbrand] = [EnchantmentEffect(EnchantmentType.combatSpell, 0, smite),
            EnchantmentEffect.init, EnchantmentEffect.init];
        anduin.session.character.enchanting.enchantItem(sword.fullGuid, frostbrand, true, 1800);
        anduin.read();
        foreach (swing; 0 .. 5)
        {
            const before = keeper.values.health;
            if (before <= 25)
                break;
            anduin.session.character.melee.castItemCombatSpells(anduin.session.character.map.unitOf(keeper),
                AttackType.mainHand);
            assert(keeper.values.health == before - 25, "the first rank's rate");
        }
    }
}

/// A persistent area aura: a spot on the ground that hurts the creatures in it every tick, for its duration.
unittest
{
    import core.time : MonoTime, msecs;
    import dmangos.bytes : ByteWriter;
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : factionTemplateFormat, spellCastTimesFormat, spellDurationFormat,
        spellRadiusFormat, spellRangeFormat;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.dynobject : DynamicObject;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.session.opcodes;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.spells.casting : ImplicitTarget, SpellTargets, TargetFlags;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    import dmangos.bytes : bits = floatBits;
    context.editClientData.spellCastTimes = typeof(context.editClientData.spellCastTimes).parse(buildDbc(spellCastTimesFormat,
        [[1u, 0, 0, 0]]), "SpellCastTimes.dbc");
    context.editClientData.spellRanges = typeof(context.editClientData.spellRanges).parse(buildDbc(spellRangeFormat,
        [[1u, bits(0), bits(30), 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]]), "SpellRange.dbc");
    context.editClientData.spellRadii = typeof(context.editClientData.spellRadii).parse(buildDbc(spellRadiusFormat,
        [[1u, bits(8), 0, 0]]), "SpellRadius.dbc");
    context.editClientData.spellDurations = typeof(context.editClientData.spellDurations).parse(buildDbc(spellDurationFormat,
        [[1u, 3000, 0, 3000]]), "SpellDuration.dbc");
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    auto me = cast(PlayerState) anduin.session.state;
    const humans = me.values.factionTemplate;
    context.editClientData.factionTemplates = typeof(context.editClientData.factionTemplates).parse(buildDbc(factionTemplateFormat,
        [[humans, 1, 0, 1 | 2, 2, 8, 0, 0, 0, 0, 0, 0, 0, 0], [14u, 14, 0, 8, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0]]),
        "FactionTemplate.dbc");
    auto map = context.map(0);
    auto keeper = cast(Creature) map.findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
    keeper.factionTemplate = context.clientData.factionTemplates.lookup(14);
    keeper.values.setMaxHealth(500u);
    keeper.values.setHealth(500u);
    enum uint consecrate = 95700;
    context.worldData.spells.byId[consecrate] = testSpell(consecrate, 27, ImplicitTarget.caster, 10);
    context.worldData.spells.edit(consecrate).attributesEx2 |= 0x20000000; // SPELL_ATTR_EX2_CANT_CRIT: even ticks
    with (context.worldData.spells.edit(consecrate).casting)
    {
        radiusIndex[0] = 1;
        durationIndex = 1;
        amplitude[0] = 1000;
        dmgClass = DamageClass.none;
    }
    me.spells ~= consecrate;
    anduin.read();
    ByteWriter w;
    w.put(consecrate);
    SpellTargets(TargetFlags.self, 0).write(w);
    anduin.write(Opcode.CMSG_CAST_SPELL, w.data);
    DynamicObject spot;
    foreach (o; map.objectsNear(me.position, 5))
        if (auto d = cast(DynamicObject) o)
            spot = d;
    assert(spot !is null, "the spot on the ground");
    foreach (_; 0 .. 4)
    {
        now += 1000.msecs;
        anduin.session.update(1000.msecs);
    }
    assert(keeper.values.health == 500 - 3 * 10, "three ticks of 10");
    assert(map.findObject(spot.guid) is null, "gone after its 3 seconds");

    // A ground effect that slows (a frost trap's): those inside are held slowed, not hurt.
    import dmangos.world.spells.auras : AuraType;

    enum uint frostTrap = 95701;
    context.worldData.spells.byId[frostTrap] = testSpell(frostTrap, 27, ImplicitTarget.caster, -60);
    with (context.worldData.spells.edit(frostTrap).casting)
    {
        applyAuraName[0] = AuraType.modDecreaseSpeed;
        radiusIndex[0] = 1;
        durationIndex = 1;
        dmgClass = DamageClass.none;
    }
    me.spells ~= frostTrap;
    ByteWriter w2;
    w2.put(frostTrap);
    SpellTargets(TargetFlags.self, 0).write(w2);
    anduin.write(Opcode.CMSG_CAST_SPELL, w2.data);
    now += 1000.msecs;
    anduin.session.update(1000.msecs);
    assert(keeper.auras.find(frostTrap) !is null, "slowed while inside");
    assert(keeper.values.health == 500 - 3 * 10, "and not hurt");
}

/// Cooldowns last through a logout: saved, read back at login, and shown in `SMSG_INITIAL_SPELLS`.
unittest
{
    import core.time : MonoTime, seconds;
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.bytes : ByteReader;
    import dmangos.serialization : deserialize;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.session.packets : ClientPlayerLogin, InitialCooldown, ServerInitialSpells;
    import dmangos.world.spells.casting : SpellCastResult, SpellTargets, TargetFlags;
    import dmangos.world.spells : SpellInfo;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    auto shout = SpellInfo(29100);
    shout.effect[0] = SpellEffect.dummy; // dummy
    shout.implicitTargetA[0] = ImplicitTarget.caster;
    shout.recoveryTime = 60_000;
    context.worldData.spells.byId[29100] = shout;
    const spell = (29100 in context.worldData.spells.byId);

    auto hero = loggedIn(context, db, 7, "Varian", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.administrator);
    hero.read();
    assert(hero.session.character.spells.castSpell(spell, SpellTargets(TargetFlags.self, 0), No.triggered, 0) == SpellCastResult.ok);
    now += 2.seconds; // past the global cooldown
    assert(hero.session.character.spells.castSpell(spell, SpellTargets(TargetFlags.self, 0), No.triggered, 0) == SpellCastResult.notReady);
    hero.write(Opcode.CMSG_LOGOUT_REQUEST, null);
    hero.read();
    assert(db.loadCooldowns(7).length == 1, "saved");

    now += 10.seconds;
    hero.write(Opcode.CMSG_PLAYER_LOGIN, ClientPlayerLogin(7));
    InitialCooldown[] shown;
    foreach (p; hero.read())
        if (p.opcode == Opcode.SMSG_INITIAL_SPELLS)
        {
            auto r = ByteReader(p.body_);
            shown = deserialize!ServerInitialSpells(r).cooldowns;
        }
    assert(shown.length == 1 && shown[0].spell == 29100 && shown[0].spellMs > 40_000 && shown[0].spellMs <= 50_000,
        "the client is told: about 48 s left");
    assert(hero.session.character.spells.castSpell(spell, SpellTargets(TargetFlags.self, 0), No.triggered, 0) == SpellCastResult.notReady);
    now += 50.seconds;
    assert(hero.session.character.spells.castSpell(spell, SpellTargets(TargetFlags.self, 0), No.triggered, 0) == SpellCastResult.ok, "over");
}

/// Talents' spell modifiers in a cast: a percent off the cost of the spells of its mask, not others'.
unittest
{
    import core.time : MonoTime, seconds;
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.world.spells.auras : makeAura;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.spells.casting : SpellCastResult, SpellTargets, TargetFlags;
    import dmangos.world.spells.modifiers : SpellModOp;
    import dmangos.world.spells : SpellInfo;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields : UNIT_FIELD_POWER1;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    SpellInfo blast(uint id, ulong flags)
    {
        auto s = SpellInfo(id);
        s.effect[0] = SpellEffect.dummy; // dummy
        s.implicitTargetA[0] = ImplicitTarget.caster;
        s.casting.manaCost = 100;
        s.casting.spellFamilyName = 3;
        s.casting.spellFamilyFlags = flags;
        return s;
    }
    context.worldData.spells.byId[29101] = blast(29101, 0x1);
    context.worldData.spells.byId[29102] = blast(29102, 0x2);
    auto talent = SpellInfo(29103);
    talent.effect[0] = SpellEffect.applyAura;
    talent.casting.applyAuraName[0] = AuraType.addPctModifier;
    talent.miscValue[0] = SpellModOp.cost;
    talent.itemType[0] = 0x1;
    talent.casting.spellFamilyName = 3;
    context.worldData.spells.byId[29103] = talent;

    auto mage = loggedIn(context, db, 7, "Jaina", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.player, raceOrc);
    mage.read();
    auto me = cast(PlayerState) mage.session.state;
    bool isNew;
    me.auras.apply(makeAura((29103 in context.worldData.spells.byId), me.guid, 10, -1, Yes.positive, [-50, 0, 0]), me.values, isNew);
    me.values.setMana(1000u);
    assert(mage.session.character.spells.castSpell((29101 in context.worldData.spells.byId), SpellTargets(TargetFlags.self, 0), No.triggered, 0)
        == SpellCastResult.ok);
    assert(me.values.mana == 950, "half the cost");
    now += 2.seconds;
    assert(mage.session.character.spells.castSpell((29102 in context.worldData.spells.byId), SpellTargets(TargetFlags.self, 0), No.triggered, 0)
        == SpellCastResult.ok);
    assert(me.values.mana == 850, "not of its mask: the whole cost");

    // With a charge (Clearcasting): spent by the first spell it changes, not by one it does not; then gone.
    me.auras.remove(me.auras.find(29103), me.values);
    auto charged = makeAura((29103 in context.worldData.spells.byId), me.guid, 10, -1, Yes.positive, [-50, 0, 0]);
    charged.charges = 1;
    me.auras.apply(charged, me.values, isNew);
    now += 2.seconds;
    assert(mage.session.character.spells.castSpell((29102 in context.worldData.spells.byId), SpellTargets(TargetFlags.self, 0), No.triggered, 0)
        == SpellCastResult.ok);
    assert(me.auras.find(29103) !is null, "not spent by a spell it did not change");
    now += 2.seconds;
    assert(mage.session.character.spells.castSpell((29101 in context.worldData.spells.byId), SpellTargets(TargetFlags.self, 0), No.triggered, 0)
        == SpellCastResult.ok);
    assert(me.values.mana == 700, "half the cost, once");
    assert(me.auras.find(29103) is null, "its charge spent: gone");
    now += 2.seconds;
    assert(mage.session.character.spells.castSpell((29101 in context.worldData.spells.byId), SpellTargets(TargetFlags.self, 0), No.triggered, 0)
        == SpellCastResult.ok);
    assert(me.values.mana == 600, "the whole cost again");
}

/// Struck in melee: a damage shield hurts the attacker; an aura that procs on being struck casts its spell, until out of charges.
unittest
{
    import core.time : MonoTime;
    import dmangos.dbc : buildDbc;
    import dmangos.world.spells.auras : AuraType, makeAura;
    import dmangos.world.data.clientdata : spellCastTimesFormat, spellRangeFormat;
    import dmangos.world.combat : MeleeDamage, MeleeHitOutcome;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.spells.casting : ImplicitTarget;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.combat.unit : Blow;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    import dmangos.bytes : bits = floatBits;
    context.editClientData.spellCastTimes = typeof(context.editClientData.spellCastTimes).parse(buildDbc(spellCastTimesFormat,
        [[1u, 0, 0, 0]]), "SpellCastTimes.dbc");
    context.editClientData.spellRanges = typeof(context.editClientData.spellRanges).parse(buildDbc(spellRangeFormat,
        [[1u, bits(0), bits(30), 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]]), "SpellRange.dbc");
    enum uint thorns = 95700, shield = 95701, bolt = 95702;
    with (context.worldData.spells)
    {
        byId[thorns] = testSpell(thorns, 6, ImplicitTarget.caster, 3);
        byId.edit(thorns).casting.applyAuraName[0] = AuraType.damageShield;
        byId.edit(thorns).casting.school = 3; // nature
        byId[bolt] = testSpell(bolt, 2, ImplicitTarget.enemy, 10);
        byId.edit(bolt).casting.school = 1; // holy: not resisted
        byId.edit(bolt).casting.dmgClass = DamageClass.none;
        byId.edit(bolt).attributesEx2 |= 0x20000000; // no crit
        byId[shield] = testSpell(shield, 6, ImplicitTarget.caster, 0);
        byId.edit(shield).casting.applyAuraName[0] = AuraType.procTriggerSpell;
        byId.edit(shield).triggerSpell[0] = bolt;
        byId.edit(shield).casting.procFlags = 0x8; // struck in melee
        byId.edit(shield).casting.procChance = 100;
        byId.edit(shield).casting.procCharges = 2;
    }
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    auto me = cast(PlayerState) anduin.session.state;
    anduin.read();
    auto session = anduin.session.character;
    auto keeper = cast(Creature) context.map(0).findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
    keeper.values.setMaxHealth(500u);
    keeper.values.setHealth(500u);
    me.values.setMaxHealth(1000u);
    me.values.setHealth(1000u);
    auto attacker = context.map(0).unitOf(keeper);
    MeleeDamage d;
    d.attacker = keeper.guid;
    d.target = me.guid;
    d.damage = 5;
    d.outcome = MeleeHitOutcome.normal;

    session.auras.add(makeAura(thorns in context.worldData.spells.byId, me.guid, 1, -1, Yes.positive, [3, 0, 0]));
    session.sufferDamage(attacker, 5, Blow.swing(d));
    assert(keeper.values.health == 497, "thorns");
    d.outcome = MeleeHitOutcome.miss;
    session.sufferDamage(attacker, 0, Blow.swing(d));
    assert(keeper.values.health == 497, "a miss: nothing");

    session.auras.add(makeAura(shield in context.worldData.spells.byId, me.guid, 1, -1, Yes.positive, [0, 0, 0]));
    d.outcome = MeleeHitOutcome.normal;
    session.sufferDamage(attacker, 5, Blow.swing(d));
    assert(keeper.values.health == 497 - 3 - 10, "thorns and the shield's bolt");
    session.sufferDamage(attacker, 5, Blow.swing(d));
    assert(keeper.values.health == 497 - 26, "its second charge");
    assert(!me.auras.has(AuraType.procTriggerSpell), "out of charges: gone");
    session.sufferDamage(attacker, 5, Blow.swing(d));
    assert(keeper.values.health == 497 - 29, "thorns alone");

    // An aura that procs on a damaging spell: the bolt brings a second bolt, and that one nothing more.
    enum uint echo = 95703;
    context.worldData.spells.byId[echo] = testSpell(echo, 6, ImplicitTarget.caster, 0);
    with (*context.worldData.spells.edit(echo))
    {
        casting.applyAuraName[0] = AuraType.procTriggerSpell;
        triggerSpell[0] = bolt;
        casting.procFlags = 0x10000;
        casting.procChance = 100;
    }
    session.auras.add(makeAura(echo in context.worldData.spells.byId, me.guid, 1, -1, Yes.positive, [0, 0, 0]));
    const before = keeper.values.health;
    session.spells.castTriggeredAt(bolt, keeper.guid);
    assert(keeper.values.health == before - 20, "two bolts, not more");
}

/// Dispelling: magic only where it hurts, by dispel type, a friend's harmful magic too.
unittest
{
    import std.algorithm.searching : canFind;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.spells : SpellInfo;
    import dmangos.world.spells.auras : AuraType, makeAura;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.spells.casting : ImplicitTarget;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    auto me = cast(PlayerState) anduin.session.state;
    anduin.read();
    auto session = anduin.session.character;
    enum uint hex = 95800, blessing = 95801, curse = 95802, dispelMagic = 95803, removeCurse = 95804;
    with (context.worldData.spells)
    {
        foreach (id; [hex, blessing, curse])
        {
            byId[id] = testSpell(id, 6, ImplicitTarget.caster, 1);
            byId.edit(id).casting.applyAuraName[0] = AuraType.modStat;
            byId.edit(id).casting.dispel = id == curse ? 2 : 1;
        }
        byId[dispelMagic] = testSpell(dispelMagic, 38, ImplicitTarget.caster, 2);
        byId.edit(dispelMagic).miscValue[0] = 1;
        byId[removeCurse] = testSpell(removeCurse, 38, ImplicitTarget.caster, 1);
        byId.edit(removeCurse).miscValue[0] = 2;
    }
    const(SpellInfo)* s(uint id) { return id in context.worldData.spells.byId; }
    session.auras.add(makeAura(s(hex), 1, 1, -1, No.positive, [1, 0, 0]));
    session.auras.add(makeAura(s(blessing), me.guid, 1, -1, Yes.positive, [1, 0, 0]));
    session.auras.add(makeAura(s(curse), 1, 1, -1, No.positive, [1, 0, 0]));
    anduin.read();
    session.spells.dispelEffect(s(dispelMagic), 0, me.guid, 2);
    assert(me.auras.find(hex) is null && me.auras.find(blessing) !is null && me.auras.find(curse) !is null,
        "harmful magic only");
    assert(opcodesOf(anduin.read()).canFind(Opcode.SMSG_SPELLDISPELLOG));
    session.spells.dispelEffect(s(removeCurse), 0, me.guid, 1);
    assert(me.auras.find(curse) is null && me.auras.find(blessing) !is null, "the curse");

    // A creature it may attack: its harmful magic stays, its helpful magic is purged.
    auto keeper = cast(Creature) context.map(0).findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
    keeper.auras.list ~= makeAura(s(hex), 1, 1, -1, No.positive, [1, 0, 0]);
    keeper.auras.list ~= makeAura(s(blessing), keeper.guid, 1, -1, Yes.positive, [1, 0, 0]);
    session.spells.dispelEffect(s(dispelMagic), 0, keeper.guid, 2);
    assert(keeper.auras.find(hex) !is null && keeper.auras.find(blessing) is null);
}

/// A player's resistance takes its share of a spell's damage, as a creature's does (with no level bonus).
unittest
{
    import dmangos.world.objects.movement : Position;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
    anduin.read();
    auto session = anduin.session.character;
    ulong taken, resisted;
    foreach (_; 0 .. 1000)
    {
        uint damage = 1000;
        resisted += session.spells.partialResist(damage, 300, 60);
        taken += damage;
    }
    assert(taken + resisted == 1_000_000 && resisted > 300_000, "most of it resisted at the most");
    uint none = 1000;
    assert(session.spells.partialResist(none, 0, 60) == 0 && none == 1000, "no resistance: nothing resisted");
}

/// Auto Shot: the first shot half a second after starting, then one each ranged attack time, until cancelled.
unittest
{
    import core.time : MonoTime, msecs;
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : spellCastTimesFormat, spellRangeFormat;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.spells.casting : ImplicitTarget, SpellTargets, TargetFlags;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    import dmangos.bytes : bits = floatBits;
    context.editClientData.spellCastTimes = typeof(context.editClientData.spellCastTimes).parse(buildDbc(spellCastTimesFormat,
        [[1u, 0, 0, 0]]), "SpellCastTimes.dbc");
    context.editClientData.spellRanges = typeof(context.editClientData.spellRanges).parse(buildDbc(spellRangeFormat,
        [[1u, bits(0), bits(35), 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]]), "SpellRange.dbc");
    enum uint shot = 97200;
    context.worldData.spells.byId[shot] = testSpell(shot, 2, ImplicitTarget.enemy, 10);
    with (*context.worldData.spells.edit(shot))
    {
        attributesEx2 |= 0x20 | 0x20000000; // auto-repeat; no crit
        casting.school = 1;                  // holy: not resisted
        casting.dmgClass = DamageClass.none;
    }
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
    auto me = cast(PlayerState) anduin.session.state;
    me.spells ~= shot;
    anduin.read();
    auto session = anduin.session.character;
    auto keeper = cast(Creature) context.map(0).findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
    keeper.values.setMaxHealth(500u);
    keeper.values.setHealth(500u);
    me.values.set!UNIT_FIELD_TARGET(keeper.guid);
    me.values.set!UNIT_FIELD_RANGEDATTACKTIME(2000u);

    session.spells.castSpell(shot in context.worldData.spells.byId, SpellTargets(TargetFlags.unit, keeper.guid), No.triggered, 0);
    assert(keeper.values.health == 500, "not at once");
    session.spells.autoRepeat.update(100.msecs); // the wind-up starts
    session.spells.autoRepeat.update(600.msecs);
    assert(keeper.values.health == 490, "the first shot");
    session.spells.autoRepeat.update(1000.msecs);
    assert(keeper.values.health == 490, "not yet");
    session.spells.autoRepeat.update(1100.msecs);
    assert(keeper.values.health == 480, "the second, a weapon's time later");
    anduin.write(Opcode.CMSG_CANCEL_AUTO_REPEAT_SPELL, null);
    session.spells.autoRepeat.update(5000.msecs);
    assert(keeper.values.health == 480, "stopped");

    // An aura that procs on a ranged attack: each shot brings its bolt.
    import dmangos.world.spells.auras : AuraType, makeAura;

    enum uint bolt = 97210, hawk = 97211;
    context.worldData.spells.byId[bolt] = testSpell(bolt, 2, ImplicitTarget.enemy, 5);
    context.worldData.spells.edit(bolt).casting.school = 1;
    context.worldData.spells.edit(bolt).casting.dmgClass = DamageClass.none;
    context.worldData.spells.edit(bolt).attributesEx2 |= 0x20000000;
    context.worldData.spells.byId[hawk] = testSpell(hawk, 6, ImplicitTarget.caster, 0);
    with (*context.worldData.spells.edit(hawk))
    {
        casting.applyAuraName[0] = AuraType.procTriggerSpell;
        triggerSpell[0] = bolt;
        casting.procFlags = 0x40;
        casting.procChance = 100;
    }
    session.auras.add(makeAura(hawk in context.worldData.spells.byId, me.guid, 1, -1, Yes.positive, [0, 0, 0]));
    session.spells.castSpell(shot in context.worldData.spells.byId, SpellTargets(TargetFlags.unit, keeper.guid), No.triggered, 0);
    session.spells.autoRepeat.update(100.msecs);
    session.spells.autoRepeat.update(2100.msecs); // the weapon's time, which a restart does not cut short
    assert(keeper.values.health == 480 - 10 - 5, "the shot and its proc");
}

/// Each shot of a bow uses an arrow; out of arrows, the shooting stops ("no ammo").
unittest
{
    import core.time : MonoTime, msecs;
    import std.algorithm.searching : canFind;
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : spellCastTimesFormat, spellRangeFormat;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.spells.casting : ImplicitTarget, SpellTargets, TargetFlags;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    import dmangos.bytes : bits = floatBits;
    context.editClientData.spellCastTimes = typeof(context.editClientData.spellCastTimes).parse(buildDbc(spellCastTimesFormat,
        [[1u, 0, 0, 0]]), "SpellCastTimes.dbc");
    context.editClientData.spellRanges = typeof(context.editClientData.spellRanges).parse(buildDbc(spellRangeFormat,
        [[1u, bits(0), bits(35), 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]]), "SpellRange.dbc");
    enum uint shot = 97201;
    context.worldData.spells.byId[shot] = testSpell(shot, 2, ImplicitTarget.enemy, 1);
    with (*context.worldData.spells.edit(shot))
    {
        attributes |= 0x2;                   // the ranged slot
        attributesEx2 |= 0x20 | 0x20000000; // auto-repeat; no crit
        casting.school = 1;
        casting.dmgClass = DamageClass.none;
    }
    auto rexxar = loggedIn(context, db, 7, "Rexxar", Position(-8949.95f, -132.49f, 83.53f, 1.97f), AccountLevel.player,
        raceOrc);
    auto me = cast(PlayerState) rexxar.session.state;
    me.spells ~= shot;
    rexxar.read();
    import dmangos.world.core.defines : equipmentSlotRanged;

    import dmangos.world.core.defines : inventorySlotBag0;
    import dmangos.world.session.packets : ClientItemPos;

    rexxar.session.character.storeLoot(itemBow, 1, 0, No.sendError);
    rexxar.session.character.storeLoot(itemArrow, 20, 0, No.sendError);
    rexxar.read();
    ubyte slot;
    foreach (s; ubyte(23) .. ubyte(39))
        if (const item = me.inventory[inventorySlotBag0, s])
            if (item.entry == itemBow)
                slot = s;
    rexxar.write(Opcode.CMSG_AUTOEQUIP_ITEM, ClientItemPos(inventorySlotBag0, slot));
    rexxar.read();
    me.values.set!PLAYER_AMMO_ID(itemArrow); // the arrows as the ammunition
    assert(me.inventory.equipped(equipmentSlotRanged) !is null && me.inventory.count(itemArrow) > 1, "a bow, arrows");
    auto session = rexxar.session.character;
    auto keeper = cast(Creature) context.map(0).findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
    keeper.values.setMaxHealth(5000u);
    keeper.values.setHealth(5000u);
    me.values.set!UNIT_FIELD_TARGET(keeper.guid);
    me.values.set!UNIT_FIELD_RANGEDATTACKTIME(2000u);
    const arrows = me.inventory.count(itemArrow);
    session.spells.castSpell(shot in context.worldData.spells.byId, SpellTargets(TargetFlags.unit, keeper.guid), No.triggered, 0);
    session.spells.autoRepeat.update(100.msecs);
    session.spells.autoRepeat.update(600.msecs);
    assert(me.inventory.count(itemArrow) == arrows - 1, "an arrow a shot");

    me.inventory.destroyCount(itemArrow, arrows - 1);
    rexxar.read();
    session.spells.autoRepeat.update(2100.msecs);
    assert(opcodesOf(rexxar.read()).canFind(Opcode.SMSG_CAST_RESULT), "no ammo");
    const health = keeper.values.health;
    session.spells.autoRepeat.update(5000.msecs);
    assert(keeper.values.health == health, "stopped");
}

/// A player's school locked out by an interrupt: its spells of the school are not ready (shown cooling down), others are.
unittest
{
    import core.time : MonoTime, msecs;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.spells.casting : ImplicitTarget, SpellCastResult, SpellTargets, TargetFlags;
    import dmangos.world.tests.testclient;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    // As spell_template has them (instant, at the caster here): a fire spell and a frost one that silence stops
    // (Fireball 133, Frostbolt 116: PreventionType 1), and Arcane Shot (3044), arcane but pacify's (PreventionType 2):
    // an interrupt's lockout does not reach it.
    enum uint fire = 133, frost = 116, arcaneShot = 3044;
    foreach (row; [[fire, 2, 1], [frost, 4, 1], [arcaneShot, 6, 2]])
    {
        context.worldData.spells.byId[row[0]] = testSpell(row[0], 6, ImplicitTarget.caster, 0);
        context.worldData.spells.edit(row[0]).casting.school = row[1];
        context.worldData.spells.edit(row[0]).casting.preventionType = row[2];
    }
    auto jaina = loggedIn(context, db, 7, "Jaina", Position(-8949.95f, -132.49f, 83.53f));
    jaina.read();
    auto session = jaina.session.character;
    (cast(PlayerState) session.state).spells ~= [fire, frost, arcaneShot];
    const self = SpellTargets(TargetFlags.self, 0);

    // What the client hears of casting `spell` at itself: its failure's reason, or 0.
    ubyte castReason(uint spell)
    {
        import dmangos.bytes : ByteWriter;

        ByteWriter w;
        w.put(spell);
        self.write(w);
        jaina.write(Opcode.CMSG_CAST_SPELL, w.data);
        const r = bodyOf(jaina.read(), Opcode.SMSG_CAST_RESULT);
        return r.length >= 6 && r[4] == 2 ? r[5] : 0;
    }

    session.spells.cooldowns.lockOutSchool(2, 4000);
    const shown = bodyOf(jaina.read(), Opcode.SMSG_SPELL_COOLDOWN);
    assert(shown.length == 8 + 8, "its fire spell, cooling down");
    assert(castReason(fire) == SpellCastResult.notReady, "fire locked out");
    assert(castReason(frost) != SpellCastResult.notReady, "frost not");
    now += 4001.msecs;
    assert(castReason(fire) != SpellCastResult.notReady, "the lockout over");
    session.spells.cooldowns.lockOutSchool(6, 4000);
    jaina.read();
    now += 2000.msecs; // past the global cooldown
    assert(castReason(arcaneShot) != SpellCastResult.notReady, "Arcane Shot is not a spell an interrupt locks out");
}

/**
 * An interrupt (Kick, Pummel, Counterspell: `castInterruptedBy`) stops a channel as it does a cast, and locks out its
 * school; but not a cast that may not be interrupted (`Spell::IsInterruptible`): Aimed Shot is pacify's.
 */
unittest
{
    import core.time : MonoTime, msecs;
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : spellCastTimesFormat, spellDurationFormat;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.spells.casting : ImplicitTarget, SpellCastResult, SpellTargets, TargetFlags;
    import dmangos.world.tests.testclient;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    context.editClientData.spellCastTimes = typeof(context.editClientData.spellCastTimes).parse(buildDbc(spellCastTimesFormat,
        [[1u, 0, 0, 0], [14u, 3000, 0, 3000], [16u, 1500, 0, 1500]]), "SpellCastTimes.dbc");
    context.editClientData.spellDurations = typeof(context.editClientData.spellDurations).parse(buildDbc(spellDurationFormat,
        [[27u, 3000, 0, 3000]]), "SpellDuration.dbc");
    // As spell_template has them: Arcane Missiles (5143) channelled, arcane, InterruptFlags 15, PreventionType 1,
    // DurationIndex 27; Aimed Shot (19434) physical, a 3 s cast (CastingTimeIndex 14), InterruptFlags 15,
    // PreventionType 2; Frostbolt (116) frost, 1.5 s here, InterruptFlags 15, PreventionType 1.
    enum uint missiles = 5143, aimed = 19434, frostbolt = 116;
    with (context.worldData.spells)
    {
        byId[missiles] = testSpell(missiles, 6, ImplicitTarget.caster, 0);
        byId.edit(missiles).attributesEx = 268453004;
        byId.edit(missiles).casting.school = 6;
        byId.edit(missiles).casting.interruptFlags = 15;
        byId.edit(missiles).casting.preventionType = 1;
        byId.edit(missiles).casting.durationIndex = 27;
        byId[aimed] = testSpell(aimed, 2, ImplicitTarget.caster, 0, 14);
        byId.edit(aimed).casting.interruptFlags = 15;
        byId.edit(aimed).casting.preventionType = 2;
        byId[frostbolt] = testSpell(frostbolt, 2, ImplicitTarget.caster, 0, 16);
        byId.edit(frostbolt).casting.school = 4;
        byId.edit(frostbolt).casting.interruptFlags = 15;
        byId.edit(frostbolt).casting.preventionType = 1;
    }
    auto jaina = loggedIn(context, db, 7, "Jaina", Position(-8949.95f, -132.49f, 83.53f));
    jaina.read();
    auto session = jaina.session.character;
    auto me = cast(PlayerState) session.state;
    me.spells ~= [missiles, aimed, frostbolt];

    const self = SpellTargets(TargetFlags.self, me.guid);
    assert(session.spells.castSpell(missiles in context.worldData.spells.byId, self, No.triggered, 0) == SpellCastResult.ok);
    assert(me.values.get!UNIT_CHANNEL_SPELL == missiles, "channelling");
    session.castInterruptedBy(0, 4000);
    assert(me.values.get!UNIT_CHANNEL_SPELL == 0, "the channel interrupted");
    assert(session.spells.castSpell(missiles in context.worldData.spells.byId, self, No.triggered, 0) == SpellCastResult.notReady,
        "arcane locked out");
    now += 4001.msecs;
    assert(session.spells.castSpell(aimed in context.worldData.spells.byId, self, No.triggered, 0) == SpellCastResult.ok);
    session.castInterruptedBy(0, 4000);
    assert(session.castingSpell, "Aimed Shot goes on");
    {
        import dmangos.bytes : ByteWriter;

        ByteWriter w;
        w.put(aimed);
        jaina.write(Opcode.CMSG_CANCEL_CAST, w.data);
    }
    assert(!session.castingSpell);
    assert(session.spells.castSpell(frostbolt in context.worldData.spells.byId, self, No.triggered, 0) == SpellCastResult.ok);
    session.castInterruptedBy(0, 4000);
    assert(!session.castingSpell, "Frostbolt interrupted");
}

/**
 * Reincarnation used: its hour starts, which is its category's (it has no cooldown of its own), less Improved
 * Reincarnation's ten minutes; it is not offered again until then.
 */
unittest
{
    import core.time : MonoTime, minutes;
    import dmangos.world.spells.auras : AuraType, makeAura;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.character.player : DeathState, PlayerState;
    import dmangos.world.spells.casting : ImplicitTarget;
    import dmangos.world.spells.modifiers : SpellModOp;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.combat.unit : Blow, UnitRef;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    enum uint passive = 20608, reincarnation = 21169, improved = 16184, ankh = 17030;
    with (context.worldData.spells)
    {
        // As spell_template has them: Reincarnation (21169) SPELL_EFFECT_SELF_RESURRECT 20%, an Ankh, RecoveryTime 0,
        // Category 1161, CategoryRecoveryTime 3600000, shaman family flags 0x200; Improved Reincarnation (16184) a
        // flat cooldown modifier of -600000 on that mask (`spell_affect`).
        byId[passive] = testSpell(passive, 6, ImplicitTarget.caster, 0);
        byId[reincarnation] = testSpell(reincarnation, 94, 0, 20);
        byId.edit(reincarnation).reagents[0] = ankh;
        byId.edit(reincarnation).casting.reagentCount[0] = 1;
        byId.edit(reincarnation).category = 1161;
        byId.edit(reincarnation).categoryRecoveryTime = 3_600_000;
        byId.edit(reincarnation).casting.spellFamilyName = 11;
        byId.edit(reincarnation).casting.spellFamilyFlags = 0x200;
        byId[improved] = testSpell(improved, 6, ImplicitTarget.caster, 0);
        byId.edit(improved).attributes = 464; // passive: it stays through death
        byId.edit(improved).casting.applyAuraName[0] = AuraType.addFlatModifier;
        byId.edit(improved).miscValue[0] = SpellModOp.cooldown;
        byId.edit(improved).casting.spellFamilyName = 11;
        byId.edit(improved).casting.affectMask[0] = 0x200;
    }
    context.worldData.items[ankh] = context.worldData.items[itemJerky];
    context.worldData.items.edit(ankh).entry = ankh;
    auto thrall = loggedIn(context, db, 7, "Thrall", Position(-8949.95f, -132.49f, 83.53f));
    auto session = thrall.session.character;
    auto me = cast(PlayerState) session.state;
    me.spells ~= passive;
    session.auras.add(makeAura(improved in context.worldData.spells.byId, me.guid, 1, -1, Yes.positive, [-600_000, 0, 0]));
    session.storeLoot(ankh, 2, 0, No.sendError);
    thrall.read();

    session.sufferDamage(UnitRef.init, 1_000_000, Blow.spell());
    assert(me.values.get!PLAYER_SELF_RES_SPELL == reincarnation, "offered");
    thrall.write(Opcode.CMSG_SELF_RES, null);
    assert(me.deathState == DeathState.alive && me.inventory.count(ankh) == 1);
    assert(!session.spells.cooldowns.ready(reincarnation), "its category's cooldown");
    now += 49.minutes;
    assert(!session.spells.cooldowns.ready(reincarnation), "fifty minutes with the talent");
    now += 2.minutes;
    assert(session.spells.cooldowns.ready(reincarnation));
}

/**
 * A spell that costs health (`PowerType` -2): Bloodrage takes a fifth of the base health, as health, not some
 * power; with no more health than that it is refused (`CASTER_AURASTATE`).
 */
unittest
{
    import dmangos.world.objects.movement : Position;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.spells.casting : ImplicitTarget, powerHealth, SpellCastResult, SpellTargets, TargetFlags;
    import dmangos.world.tests.testclient;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    // Bloodrage (2687) as spell_template has it: PowerType -2, ManaCost 0, ManaCostPercentage 20 (here a dummy).
    enum uint bloodrage = 2687;
    context.worldData.spells.byId[bloodrage] = testSpell(bloodrage, 3, ImplicitTarget.caster, 0);
    context.worldData.spells.edit(bloodrage).casting.powerType = powerHealth;
    context.worldData.spells.edit(bloodrage).casting.manaCostPercentage = 20;
    auto varian = loggedIn(context, db, 7, "Varian", Position(-8949.95f, -132.49f, 83.53f));
    varian.read();
    auto session = varian.session.character;
    auto me = cast(PlayerState) session.state;
    me.spells ~= bloodrage;
    const cost = me.stats.baseHealth / 5, health = me.values.health;
    assert(cost > 0 && health > cost);
    const self = SpellTargets(TargetFlags.self, me.guid);
    assert(session.spells.castSpell(bloodrage in context.worldData.spells.byId, self, No.triggered, 0) == SpellCastResult.ok);
    assert(me.values.health == health - cost, "a fifth of the base health");
    me.values.setHealth(cost);
    assert(session.spells.castSpell(bloodrage in context.worldData.spells.byId, self, No.triggered, 0)
        == SpellCastResult.casterAuraState);
}

/**
 * A channel that costs every second (`ManaPerSecond`): Health Funnel takes its caster's health as it goes, and
 * ends when there is no more to take.
 */
unittest
{
    import core.time : MonoTime, msecs;
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : spellDurationFormat;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.spells.casting : ImplicitTarget, powerHealth, SpellCastResult, SpellTargets, TargetFlags;
    import dmangos.world.tests.testclient;
    import dmangos.world.objects.updatefields;

    import dmangos.world.core.config : WorldConfig;

    auto db = newDatabase();
    auto context = newCreationContext(db, (ref WorldConfig c) { c.rateHealth = 0; }); // no regeneration to blur it
    auto now = MonoTime.currTime;
    context.clock = () => now;
    context.editClientData.spellDurations = typeof(context.editClientData.spellDurations).parse(buildDbc(spellDurationFormat,
        [[1u, 10_000, 0, 10_000]]), "SpellDuration.dbc");
    // Health Funnel rank 1 (755) as spell_template has it: channelled (AttributesEx 16388), PowerType -2, ManaCost 11,
    // ManaPerSecond 5, DurationIndex 1 (10 s); at the caster here, not at a pet.
    enum uint funnel = 755;
    context.worldData.spells.byId[funnel] = testSpell(funnel, 6, ImplicitTarget.caster, 0);
    with (context.worldData.spells.byId)
    {
        edit(funnel).attributesEx = 16388;
        edit(funnel).casting.powerType = powerHealth;
        edit(funnel).casting.manaCost = 11;
        edit(funnel).casting.manaPerSecond = 5;
        edit(funnel).casting.durationIndex = 1;
    }
    auto gul = loggedIn(context, db, 7, "Guldan", Position(-8949.95f, -132.49f, 83.53f));
    gul.read();
    auto session = gul.session.character;
    auto me = cast(PlayerState) session.state;
    me.spells ~= funnel;
    const health = me.values.health;
    assert(health > 30);
    assert(session.spells.castSpell(funnel in context.worldData.spells.byId, SpellTargets(TargetFlags.self, me.guid), No.triggered, 0)
        == SpellCastResult.ok);
    assert(me.values.health == health - 11 && me.values.get!UNIT_CHANNEL_SPELL == funnel);
    foreach (_; 0 .. 3)
    {
        now += 1000.msecs;
        gul.session.update(1000.msecs);
    }
    assert(me.values.health == health - 11 - 3 * 5, "5 a second");
    me.values.setHealth(5u);
    now += 1000.msecs;
    gul.session.update(1000.msecs);
    assert(me.values.get!UNIT_CHANNEL_SPELL == 0 && me.values.health == 5, "no more to take: it ends");
}

// Spell power counts against players too: +35 fire damage done on an instant 20-damage fire spell, 35 in all.
unittest
{
    import core.time : MonoTime;
    import dmangos.world.spells.auras : AuraType, makeAura;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.spells.casting : ImplicitTarget;
    import dmangos.world.tests.testclient;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 0));
    auto jaina = loggedIn(context, db, 8, "Jaina", Position(-8948.0f, -132.49f, 83.53f, 3.14159f));
    anduin.read();
    jaina.read();
    auto j = cast(PlayerState) jaina.session.state;
    enum uint power = 95701, fire = 95702;
    with (context.worldData.spells)
    {
        byId[power] = testSpell(power, 6, ImplicitTarget.caster, 35);
        byId.edit(power).casting.applyAuraName[0] = AuraType.modDamageDone;
        byId.edit(power).miscValue[0] = 1 << 2; // fire
        byId[fire] = testSpell(fire, 2, ImplicitTarget.enemy, 20);
        byId.edit(fire).casting.school = 2;
        byId.edit(fire).casting.dmgClass = DamageClass.none;
        byId.edit(fire).attributesEx2 |= 0x20000000; // no crit
    }
    auto aura = makeAura((power in context.worldData.spells.byId), anduin.session.state.guid, 1, -1, Yes.positive, [35, 0, 0]);
    aura.passive = true;
    anduin.session.character.auras.add(aura);
    j.values.setMaxHealth(500u);
    j.values.setHealth(500u);
    anduin.session.character.spells.spellDamageToPlayer(fire in context.worldData.spells.byId, jaina.session.character, 20);
    assert(j.values.health == 500 - 35, "20 and 15 of spell power");
}

// A weapon strike (Sinister Strike, Mortal Strike: effect 58) hurts a player as it hurts a creature.
unittest
{
    import core.time : MonoTime;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.spells.casting : ImplicitTarget;
    import dmangos.world.tests.testclient;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 0));
    auto jaina = loggedIn(context, db, 8, "Jaina", Position(-8948.0f, -132.49f, 83.53f, 3.14159f));
    anduin.read();
    jaina.read();
    auto a = cast(PlayerState) anduin.session.state, j = cast(PlayerState) jaina.session.state;
    enum uint strike = 95703;
    context.worldData.spells.byId[strike] = testSpell(strike, 58, ImplicitTarget.enemy, 10);
    a.values.set!UNIT_FIELD_MINDAMAGE(20.0f);
    a.values.set!UNIT_FIELD_MAXDAMAGE(20.0f);
    j.values.setMaxHealth(500u);
    j.values.setHealth(500u);
    auto victim = context.map(0).unit(j.guid);
    assert(victim, "she is a unit on his map");
    anduin.session.character.spells.weaponSpellDamage(strike in context.worldData.spells.byId, 0, victim, 10);
    assert(j.values.health < 500, "the strike landed on a player");
}

// A companion (SUMMON_CRITTER): out beside its owner, of its faction and following it; the same spell again sends it
// away; it does not outlast its owner's leaving the world.
unittest
{
    import dmangos.bytes : ByteWriter;
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : spellRangeFormat;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    import dmangos.bytes : bits = floatBits;
    context.editClientData.spellRanges = typeof(context.editClientData.spellRanges).parse(buildDbc(spellRangeFormat,
        [[1u, bits(0), bits(30), 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]]), "SpellRange.dbc");
    enum uint whistle = 90801;
    context.worldData.spells.byId[whistle] = testSpell(whistle, SpellEffect.summonCritter, ImplicitTarget.caster, 0);
    context.worldData.spells.edit(whistle).miscValue[0] = creatureTrainer; // the companion
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.gameMaster);
    anduin.read();
    auto me = cast(PlayerState) anduin.session.state;
    me.spells ~= whistle;
    void cast_()
    {
        ByteWriter w;
        w.put(whistle);
        SpellTargets(TargetFlags.self).write(w);
        anduin.write(Opcode.CMSG_CAST_SPELL, w.data);
        anduin.read();
    }
    cast_();
    const pet = anduin.session.character.spells.companion;
    auto critter = cast(Creature) context.map(0).findObject(pet);
    assert(pet && critter !is null && critter.values.get!UNIT_FIELD_SUMMONEDBY == me.guid);
    assert(critter.values.factionTemplate == me.values.factionTemplate);
    cast_();
    assert(anduin.session.character.spells.companion == 0 && context.map(0).findObject(pet) is null, "sent away");
    cast_();
    const again = anduin.session.character.spells.companion;
    anduin.write(Opcode.CMSG_LOGOUT_REQUEST, null); // a game master's account: at once
    assert(context.map(0).findObject(again) is null, "gone with its owner");
}

/// Casting ends what ends with an action (Stealth), but not for a spell allowed while stealthed (Pick Pocket).
unittest
{
    import core.time : MonoTime, seconds;
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.world.spells.auras : AuraInterrupt, makeAura;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.spells.casting : SpellCastResult, SpellTargets, TargetFlags;
    import dmangos.world.spells : SpellInfo;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    auto stealth = SpellInfo(1784);
    stealth.effect[0] = SpellEffect.applyAura;
    stealth.casting.applyAuraName[0] = AuraType.modStealth;
    stealth.casting.dispel = 5; // DISPEL_STEALTH
    stealth.casting.auraInterruptFlags = AuraInterrupt.action | AuraInterrupt.damage;
    context.worldData.spells.byId[1784] = stealth;
    foreach (id, attributesEx; [921u: 0x20u, 29104u: 0u]) // Pick Pocket (allowed while stealthed), another
    {
        auto s = SpellInfo(id);
        s.effect[0] = SpellEffect.dummy;
        s.implicitTargetA[0] = ImplicitTarget.caster;
        s.attributesEx = attributesEx;
        context.worldData.spells.byId[id] = s;
    }

    auto rogue = loggedIn(context, db, 7, "Valeera", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.player);
    rogue.read();
    auto me = cast(PlayerState) rogue.session.state;
    bool isNew;
    me.auras.apply(makeAura((1784 in context.worldData.spells.byId), me.guid, 10, -1, Yes.positive, [0, 0, 0]), me.values, isNew);
    assert(rogue.session.character.spells.castSpell((921 in context.worldData.spells.byId), SpellTargets(TargetFlags.self, 0), No.triggered, 0)
        == SpellCastResult.ok);
    assert(me.auras.find(1784) !is null, "still stealthed");
    now += 2.seconds;
    assert(rogue.session.character.spells.castSpell((29104 in context.worldData.spells.byId), SpellTargets(TargetFlags.self, 0), No.triggered, 0)
        == SpellCastResult.ok);
    assert(me.auras.find(1784) is null, "another cast ends it");
}

/// A cooldown that starts on an event (Presence of Mind): held while its aura lasts, started as it ends.
unittest
{
    import core.time : MonoTime, seconds;
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.world.spells.auras : makeAura;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.character.player : PlayerState;
    import dmangos.world.spells.casting : SpellCastResult, SpellTargets, TargetFlags;
    import dmangos.world.spells : SpellInfo;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto now = MonoTime.currTime;
    context.clock = () => now;
    auto presence = SpellInfo(12043);
    presence.effect[0] = SpellEffect.dummy;
    presence.implicitTargetA[0] = ImplicitTarget.caster;
    presence.attributes = 0x02000000; // SPELL_ATTR_COOLDOWN_ON_EVENT
    presence.recoveryTime = 180_000;
    context.worldData.spells.byId[12043] = presence;
    const spell = 12043 in context.worldData.spells.byId;

    auto mage = loggedIn(context, db, 7, "Jaina", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.player);
    mage.read();
    auto me = cast(PlayerState) mage.session.state;
    assert(mage.session.character.spells.castSpell(spell, SpellTargets(TargetFlags.self, 0), No.triggered, 0) == SpellCastResult.ok);
    bool isNew;
    auto aura = me.auras.apply(makeAura(spell, me.guid, 10, -1, Yes.positive, [0, 0, 0]), me.values, isNew);
    now += 600.seconds;
    assert(!mage.session.character.spells.cooldowns.ready(12043), "held while its aura lasts");
    mage.read();
    mage.session.character.auras.removeAura(aura);
    bool told;
    foreach (p; mage.read())
        told |= p.opcode == Opcode.SMSG_COOLDOWN_EVENT;
    assert(told, "the client's cooldown starts");
    now += 170.seconds;
    assert(!mage.session.character.spells.cooldowns.ready(12043), "three minutes from the aura's end");
    now += 11.seconds;
    assert(mage.session.character.spells.cooldowns.ready(12043));
}

/// A talent's modifier tells the client its new total for each bit of its mask (`SMSG_SET_PCT_SPELL_MODIFIER`).
unittest
{
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.world.spells.auras : makeAura;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.spells : SpellInfo;
    import dmangos.world.spells.modifiers : SpellModOp;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import std.bitmanip : littleEndianToNative;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto talent = SpellInfo(29103);
    talent.effect[0] = SpellEffect.applyAura;
    talent.casting.applyAuraName[0] = AuraType.addPctModifier;
    talent.miscValue[0] = SpellModOp.cost;
    talent.itemType[0] = 0x5; // bits 0 and 2
    context.worldData.spells.byId[29103] = talent;

    auto mage = loggedIn(context, db, 7, "Jaina", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.player);
    mage.read();
    auto session = mage.session.character;
    session.auras.add(makeAura((29103 in context.worldData.spells.byId), 7, 10, -1, Yes.positive, [-10, 0, 0]));
    ubyte[][] mods;
    foreach (p; mage.read())
        if (p.opcode == Opcode.SMSG_SET_PCT_SPELL_MODIFIER)
            mods ~= p.body_.dup;
    assert(mods.length == 2, "one for each bit of its mask");
    assert(mods[0][0] == 0 && mods[0][1] == SpellModOp.cost && littleEndianToNative!int(mods[0][2 .. 6][0 .. 4]) == -10);
    assert(mods[1][0] == 2);
}

/// Pushback: a cast with SPELL_INTERRUPT_FLAG_DAMAGE_PUSHBACK goes back 1000 ms, then 800, as damage lands.
unittest
{
    import core.time : msecs;
    import std.algorithm.searching : canFind;
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : spellCastTimesFormat;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.spells.casting : SpellCastResult, SpellTargets, TargetFlags;
    import dmangos.world.spells : SpellInfo;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    context.editClientData.spellCastTimes = typeof(context.editClientData.spellCastTimes).parse(buildDbc(spellCastTimesFormat,
        [[1u, 0, 0, 0], [3u, 3000, 0, 3000]]), "SpellCastTimes.dbc");
    auto heal = SpellInfo(2050);
    heal.effect[0] = SpellEffect.dummy;
    heal.implicitTargetA[0] = ImplicitTarget.caster;
    heal.casting.castingTimeIndex = 3;
    heal.casting.interruptFlags = 0x02; // pushback
    context.worldData.spells.byId[2050] = heal;

    auto priest = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.player);
    priest.read();
    auto session = priest.session.character;
    assert(session.spells.castSpell((2050 in context.worldData.spells.byId), SpellTargets(TargetFlags.self, 0), No.triggered, 0)
        == SpellCastResult.ok);
    priest.session.update(1500.msecs); // half way
    priest.read();
    session.unit.spellHitBy(0, 10);
    session.unit.spellHitBy(0, 10);
    const got = priest.read();
    assert(opcodesOf(got).canFind(Opcode.SMSG_SPELL_DELAYED), "the client's cast bar goes back");
    priest.session.update(1600.msecs); // 1500 left, plus 1000 and 800 pushed back: not yet
    assert(!opcodesOf(priest.read()).canFind(Opcode.SMSG_SPELL_GO), "pushed back");
    priest.session.update(1800.msecs);
    assert(opcodesOf(priest.read()).canFind(Opcode.SMSG_SPELL_GO), "then it goes");
}

/// An invisible creature is not seen until the player sees through its invisibility (Detect Invisibility).
unittest
{
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.world.spells.auras : makeAura;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.spells : SpellInfo;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto unseen = SpellInfo(90071);
    unseen.effect[0] = SpellEffect.applyAura;
    unseen.casting.applyAuraName[0] = AuraType.modInvisibility;
    unseen.miscValue[0] = 0;
    auto detect = SpellInfo(90072);
    detect.effect[0] = SpellEffect.applyAura;
    detect.casting.applyAuraName[0] = AuraType.modInvisibilityDetection;
    detect.miscValue[0] = 0;
    context.worldData.spells.byId[90071] = unseen;
    context.worldData.spells.byId[90072] = detect;

    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.player);
    anduin.read();
    auto session = anduin.session.character;
    auto map = context.map(0);
    auto keeper = cast(Creature) map.findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
    assert(map.seesObject(7, keeper.guid));
    bool isNew;
    keeper.auras.apply(makeAura((90071 in context.worldData.spells.byId), 0, 60, -1, Yes.positive, [300, 0, 0]), keeper.values, isNew);
    map.refreshVisibility(session);
    assert(!map.seesObject(7, keeper.guid), "invisible: gone from the player's sight");
    session.auras.add(makeAura((90072 in context.worldData.spells.byId), 7, 60, 60_000, Yes.positive, [300, 0, 0]));
    assert(map.seesObject(7, keeper.guid), "seen through it");
}

/// A charm (Enslave Demon): the creature is the player's pet while the aura lasts, then its own again.
unittest
{
    import std.algorithm.searching : canFind;
    import dmangos.auth.accounts : AccountLevel;
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.spells.casting : SpellCastResult, SpellTargets, TargetFlags;
    import dmangos.world.spells : SpellInfo;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields : UNIT_FIELD_CHARMEDBY, UNIT_FIELD_FACTIONTEMPLATE;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    auto enslave = SpellInfo(1098);
    enslave.effect[0] = SpellEffect.applyAura;
    enslave.implicitTargetA[0] = ImplicitTarget.enemy;
    enslave.casting.applyAuraName[0] = AuraType.modCharm;
    enslave.casting.durationIndex = 0; // until cancelled
    enslave.casting.rangeIndex = 0;
    context.worldData.spells.byId[1098] = enslave;

    auto warlock = loggedIn(context, db, 7, "Gul", Position(-8949.95f, -132.49f, 83.53f), AccountLevel.player);
    warlock.read();
    auto session = warlock.session.character;
    auto map = context.map(0);
    auto keeper = cast(Creature) map.findObject(makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn));
    const ownFaction = keeper.values.factionTemplate;
    session.auras.applyAuraEffect((1098 in context.worldData.spells.byId), 0, keeper.guid);
    assert(session.pets.charmed is keeper && keeper.petOwner == 7, "the player's");
    assert(keeper.values.get!UNIT_FIELD_CHARMEDBY == 7);
    assert(keeper.values.factionTemplate == session.state.values.factionTemplate);
    assert(opcodesOf(warlock.read()).canFind(Opcode.SMSG_PET_SPELLS), "its pet bar");

    keeper.loseAura(keeper.auras.find(1098));
    assert(session.pets.charmed is null && keeper.petOwner == 0 && keeper.petData is null, "its own again");
    assert(keeper.values.factionTemplate == ownFaction);
}

// An object-only spell whose saved placement fails costs nothing: no cooldown, no mana.
unittest
{
    import dmangos.dbc : buildDbc;
    import dmangos.world.data.clientdata : spellDurationFormat;
    import dmangos.world.core.defines : Power;
    import dmangos.world.cluster.fencing : FencedDatabase;
    import dmangos.world.objects.gameobject : GameObjectTemplate, GameObjectType;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.character.playercreate : NewSpell;
    import dmangos.world.spells.casting : SpellCastResult, SpellTargets, TargetFlags;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;
    import dmangos.world.objects.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db, (ref WorldConfig c) { c.cluster.nodeId = 1; });
    context.cluster.ownsCell = (uint, ulong) => true;
    context.editClientData.spellDurations = typeof(context.editClientData.spellDurations).parse(buildDbc(spellDurationFormat,
        [[1u, 60_000, 0, 60_000]]), "SpellDuration.dbc");
    enum uint blanket = 91_505, picnic = 91_506;
    GameObjectTemplate rug = {entry: blanket, type: GameObjectType.generic, displayId: 1, name: "Picnic Blanket"};
    context.worldData.gameObjectTemplates[blanket] = rug;
    auto spell = testSpell(picnic, SpellEffect.summonObjectWild, ImplicitTarget.caster, 1);
    spell.miscValue[0] = blanket;
    spell.casting.durationIndex = 1;
    spell.casting.powerType = Power.mana;
    spell.casting.manaCost = 10;
    spell.recoveryTime = 60_000;
    context.worldData.spells.byId[picnic] = spell;
    auto client = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f),
        characterLevel: 20, setup: (ref c) {
            c.classId = classMage;
            c.power[Power.mana] = 80;
            c.spells = [NewSpell(picnic, true)];
        });
    auto me = client.session.character;
    bool leased;
    context.database = new FencedDatabase(db, () => leased);
    const mana = me.state.values.power(Power.mana);
    assert(me.spells.castSpell(context.worldData.spells.spell(picnic), SpellTargets(TargetFlags.self, 0), No.triggered, 0)
        == SpellCastResult.error, "the placement could not be saved");
    assert(me.state.values.power(Power.mana) == mana, "its mana kept");
    leased = true;
    assert(me.spells.castSpell(context.worldData.spells.spell(picnic), SpellTargets(TargetFlags.self, 0), No.triggered, 0)
        == SpellCastResult.ok, "and no cooldown started");
    assert(me.state.values.power(Power.mana) == mana - 10, "paid once saved");
}

// A long cooldown is saved as it starts for a player connected straight to its worker too: a crash before the
// periodic save does not give back a transmute's day while its bar stays. A short one waits for that save.
unittest
{
    import dmangos.world.objects.movement : Position;
    import dmangos.world.spells : SpellEffect, SpellInfo;
    import dmangos.world.tests.testclient;
    import dmangos.world.tests.testdata;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    enum uint transmute = 91_507, quick = 91_508;
    auto day = testSpell(transmute, SpellEffect.dummy, ImplicitTarget.caster, 1);
    day.recoveryTime = 86_400_000;
    context.worldData.spells.byId[transmute] = day;
    auto brief = testSpell(quick, SpellEffect.dummy, ImplicitTarget.caster, 1);
    brief.recoveryTime = 6_000;
    context.worldData.spells.byId[quick] = brief;
    auto client = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
    auto me = client.session.character;
    assert(!me.connection.gatewayHome.node, "connected straight to this worker");

    me.spells.cooldowns.start(context.worldData.spells.spell(quick));
    assert(!db.loadCooldowns(7).length, "a short cooldown waits for the periodic save");
    me.spells.cooldowns.start(context.worldData.spells.spell(transmute));
    const saved = db.loadCooldowns(7);
    assert(saved.length == 2, "the long one is saved at once, with what else runs");
    foreach (row; saved)
        assert(row.spell == transmute || row.spell == quick);
}
