/// Wrath client smoke tests for everyday gameplay and its packet layouts.
module dmangos.world.tests.wrathbasics;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk)
{
    import dmangos.bytes : ByteReader;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.session.opcodes : Opcode;
    import dmangos.world.tests.testclient : TestClient, loggedIn, newCreationContext, newDatabase;

    private ByteReader response(ref TestClient client, Opcode opcode)
    {
        foreach (packet; client.read())
            if (packet.opcode == opcode)
                return ByteReader(packet.body_);
        assert(false, "Missing response to the Wrath client");
    }

    unittest
    {
        import dmangos.bytes : ByteWriter;
        import dmangos.world.instances.bgqueue;

        auto db = newDatabase();
        auto world = newCreationContext(db);
        auto queue = world.battlegroundQueue;
        enum random = BattlegroundType.randomBattleground, warsong = BattlegroundType.warsongGulch;
        world.worldData.battlegroundTemplates[random] = BattlegroundTemplate(random, 0, 5, 80, 80);
        world.worldData.battlegroundTemplates[warsong].maxLevel = 80;
        foreach (type; [random, warsong])
            queue.templates[type] = world.worldData.battlegroundTemplates[type];
        auto client = loggedIn(world, db, 7, "Anduin", Position(-8949, -132, 83), characterLevel: 80);

        foreach (type; [random, warsong])
        {
            const wireId = battlegroundWireId(type);
            ByteWriter request;
            request.put(wireId);
            request.put(ubyte(1)); // PvP panel
            request.put(ubyte(0)); // XP lock
            client.write(Opcode.CMSG_BATTLEFIELD_LIST, request.data);
            auto list = response(client, Opcode.SMSG_BATTLEFIELD_LIST);
            assert(list.read!ulong == 0 && list.read!ubyte == 1 && list.read!uint == wireId);
            list.skip(15); // level bounds and holiday rewards
            assert(list.read!ubyte == (type == random));
            if (type == random)
                list.skip(13); // random rewards
            assert(list.read!uint == 0 && list.empty);

            ByteWriter join;
            join.put(0UL); // no battlemaster
            join.put(wireId);
            join.put(0u); // First Available
            join.put(ubyte(0)); // solo
            client.write(Opcode.CMSG_BATTLEMASTER_JOIN, join.data);
            auto status = response(client, Opcode.SMSG_BATTLEFIELD_STATUS);
            assert(status.read!uint == 0 && ((status.read!ulong >> 16) & 0xFFFF) == wireId);
            status.skip(7);
            assert(status.read!uint == BattlegroundStatus.waitQueue);
            assert(queue.ticketsOf(7)[0].type == type);

            ByteWriter leave;
            leave.put(0x1F90_0000_0000_0D00UL | (ulong(wireId) << 16));
            leave.put(ubyte(0));
            client.write(Opcode.CMSG_BATTLEFIELD_PORT, leave.data);
            auto cleared = response(client, Opcode.SMSG_BATTLEFIELD_STATUS);
            assert(cleared.read!uint == 0 && cleared.read!ulong == 0 && cleared.empty);
        }
    }

    unittest
    {
        import dmangos.bytes : ByteWriter;
        import dmangos.world.character.quests : Quest, QuestState, questFlagAutoAccept;
        import dmangos.world.creatures.creature : Creature;
        import dmangos.world.objects : HighGuid, makeGuid;
        import dmangos.world.objects.updatefields : UNIT_NPC_FLAGS;
        import dmangos.world.session.packets : ClientNpcGuid;
        import dmangos.world.tests.testdata : creatureTrainer, trainerSpawn;

        auto db = newDatabase();
        auto world = newCreationContext(db);
        auto client = loggedIn(world, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f));
        const giver = makeGuid(HighGuid.unit, creatureTrainer, trainerSpawn);
        auto trainer = cast(Creature) world.map(0).findObject(giver);
        trainer.values.set!UNIT_NPC_FLAGS(2u);
        trainer.movement.position = Position(-8948.5f, -132.49f, 83.53f);
        auto character = client.session.character;

        foreach (bool automatic; [true, false])
        {
            const questId = automatic ? 9300u : 9301u;
            const flags = automatic ? questFlagAutoAccept : 0u;
            world.worldData.quests.quests[questId] = Quest(id: questId, method: 2, minLevel: 1, maxLevel: 80,
                questLevel: 1, questFlags: flags, title: "A first quest");
            world.worldData.quests.creatureStarts[creatureTrainer] = [questId];
            world.worldData.quests.creatureEnds[creatureTrainer] = [questId];
            world.worldData.quests.link();

            client.write(Opcode.CMSG_QUESTGIVER_HELLO, ClientNpcGuid(giver));
            auto details = response(client, Opcode.SMSG_QUESTGIVER_QUEST_DETAILS);
            assert(details.read!ulong == giver && details.read!ulong == 0 && details.read!uint == questId);
            foreach (_; 0 .. 3)
                details.readCString();
            assert(details.read!ubyte == 1 && details.read!uint == flags);
            assert(character.quests.questState(questId) == (automatic ? QuestState.complete : QuestState.none));

            ByteWriter action;
            action.put(giver);
            action.put(questId);
            if (!automatic)
            {
                ByteWriter accept = action;
                accept.put(ubyte(0));
                client.write(Opcode.CMSG_QUESTGIVER_ACCEPT_QUEST, accept.data);
                assert(character.quests.questState(questId) == QuestState.complete);
                client.read();
            }
            client.write(Opcode.CMSG_QUESTGIVER_COMPLETE_QUEST, action.data);
            response(client, Opcode.SMSG_QUESTGIVER_OFFER_REWARD);
            action.put(0u);
            client.write(Opcode.CMSG_QUESTGIVER_CHOOSE_REWARD, action.data);
            assert(character.quests.questRewarded(questId));
            client.read();
        }
    }

    unittest
    {
        import dmangos.world.core.defines : Power;
        import dmangos.world.objects.updatefields : UNIT_FIELD_POWER_REGEN_FLAT_MODIFIER,
            UNIT_FIELD_POWER_REGEN_INTERRUPTED_FLAT_MODIFIER;

        auto db = newDatabase();
        auto world = newCreationContext(db, (ref config) { config.rateEnergy = 1.5f; });
        auto client = loggedIn(world, db, 7, "Anduin", Position(-8949, -132, 83));
        auto state = client.session.character.state;
        assert(state.values.get!UNIT_FIELD_POWER_REGEN_FLAT_MODIFIER(Power.energy) == 5);
        assert(state.values.get!UNIT_FIELD_POWER_REGEN_INTERRUPTED_FLAT_MODIFIER(Power.energy) == 5);
        assert(state.values.get!UNIT_FIELD_POWER_REGEN_FLAT_MODIFIER(Power.rage) == 0);

        state.values.setPower(Power.energy, 55u);
        client.session.character.flushPlayerChanges();
        auto power = response(client, Opcode.SMSG_POWER_UPDATE);
        assert(power.readPackedGuid() == state.guid && power.read!ubyte == Power.energy && power.read!uint == 55);
        assert(state.regeneratePowerSmoothly(1000, 1, 1.5f, true));
        assert(state.values.power(Power.energy) == 70);
    }

    unittest
    {
        import dmangos.protocol.item : ClientBuyItem;
        import dmangos.protocol.npc : ClientTrainerBuySpell;
        import dmangos.world.character.player : CharacterData;
        import dmangos.world.objects : HighGuid, makeGuid;
        import dmangos.world.session.packets : ClientNpcGuid;
        import dmangos.world.tests.testdata : creatureInnkeeper, creatureTrainer, innkeeperSpawn, itemJerky,
            spellHeroicStrike, spellTeachHeroicStrike, trainerSpawn;

        auto db = newDatabase();
        auto world = newCreationContext(db);
        auto client = loggedIn(world, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f),
            setup: (ref CharacterData c) { c.money = 100; });
        const trainer = makeGuid(HighGuid.unit, creatureTrainer, trainerSpawn);
        client.write(Opcode.CMSG_TRAINER_LIST, ClientNpcGuid(trainer));
        auto training = response(client, Opcode.SMSG_TRAINER_LIST);
        assert(training.read!ulong == trainer);
        training.skip(uint.sizeof); // trainer type
        assert(training.read!uint == 2 && training.read!uint == spellTeachHeroicStrike);
        client.write(Opcode.CMSG_TRAINER_BUY_SPELL, ClientTrainerBuySpell(trainer, spellTeachHeroicStrike));
        response(client, Opcode.SMSG_TRAINER_BUY_SUCCEEDED);
        assert(client.session.state.knowsSpell(spellHeroicStrike));

        const vendor = makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn);
        client.write(Opcode.CMSG_LIST_INVENTORY, ClientNpcGuid(vendor));
        auto stock = response(client, Opcode.SMSG_LIST_INVENTORY);
        assert(stock.read!ulong == vendor && stock.read!ubyte == 1);
        assert(stock.read!uint == 1 && stock.read!uint == itemJerky);
        client.write(Opcode.CMSG_BUY_ITEM, ClientBuyItem(vendor, itemJerky, 1, 1));
        response(client, Opcode.SMSG_BUY_ITEM);
        assert(client.session.state.inventory.count(itemJerky) == 5);
    }

    // The real Wrath starter data, checked after the world loader and character builder have processed it.
    unittest
    {
        import dmangos.auth.accounts : AccountLevel;
        import dmangos.mysql : ConnectionInfo, MySqlConnection;
        import dmangos.world.character.playercreate : CharacterBuilder, CreateRequest, CreationSettings, KnownAbilities,
            NewCharacter;
        import dmangos.world.data.clientdata : ClientData;
        import dmangos.world.data.worlddata : WorldData;
        import std.algorithm.searching : canFind;
        import std.array : split;
        import std.process : environment;
        import std.stdio : writefln;

        const settings = environment.get("DMANGOS_REAL_DATA");
        if (settings is null)
            return;
        const parts = settings.split('|');
        assert(parts.length == 3, "DMANGOS_REAL_DATA expects dataDir|mysqlLibrary|worldConnection");
        auto client = ClientData.load(parts[0]);
        auto sql = new MySqlConnection(ConnectionInfo.parse(parts[2]), parts[1]);
        scope (exit) sql.close();
        auto world = WorldData.load(sql, client);
        struct StarterRacial
        {
            ubyte race;
            uint spell;
            ubyte[] classes;
        }
        uint nextGuid = 1;
        foreach (racial; [StarterRacial(4, 58984, [1, 3, 4, 5, 6, 11]),
                          StarterRacial(8, 26297, [1, 3, 4, 5, 6, 7, 8])])
        {
            foreach (classId; racial.classes)
            {
                const request = CreateRequest("Teststarter", racial.race, classId);
                auto create = new CharacterBuilder(world, client, CreationSettings.init, () => nextGuid++);
                NewCharacter character;
                assert(create.create(nextGuid++, 1, AccountLevel.player, request, true, character));
                assert(character.actions.canFind!(action => action.type == 0 && action.action == racial.spell));
                assert(!character.actions.canFind!(action => action.type == 0 && [20554, 20580, 26296].canFind(action.action)));

                auto login = new CharacterBuilder(world, client, CreationSettings.init, () => nextGuid++);
                KnownAbilities abilities;
                assert(login.loadAbilities(racial.race, classId, character.level, AccountLevel.player,
                    character.skills, character.spells, abilities));
                assert(abilities.spellbook.canFind(racial.spell));
                assert(!abilities.spellbook.canFind(20554) && !abilities.spellbook.canFind(20580)
                    && !abilities.spellbook.canFind(26296));
                writefln("%s %s has racial %s in the spellbook and on the starter bar",
                    client.races.lookup(racial.race).name[0], client.classes.lookup(classId).name[0], racial.spell);
            }
        }
    }
}
