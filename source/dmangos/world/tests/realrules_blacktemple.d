/// Black Temple's encounters on the 2.4.3 Spell.dbc and imported world, with in-memory characters.
module dmangos.world.tests.realrules_blacktemple;

version (ClientTbc):

import dmangos.world.tests.encountertestparty : Party;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.objects.gameobject : GameObject;
import dmangos.scripting.api : EncounterState, EntityRef;
import dmangos.world.objects.movement : Position;

private enum uint blackTemple = 564;

/// Each player of the party strikes `boss` for `damage`: all of them are on its threat list.
private void allHit(Party party, Creature boss, uint damage)
{
    import dmangos.world.combat.unit : Blow, dealDamage;

    foreach (p; party.players)
        dealDamage(party.map.unit(p.character.state.guid), party.map.unitOf(boss), damage, Blow.spell());
}

/// High Warlord Naj'entus: his words; Needle Spine; Impaling Spine at a player not his victim, its line, a Naj'entus
/// Spine where the player stands; the spine taken up ending the impaling; Tidal Shield holding his spines until a
/// hurled spine breaks it (Tidal Burst, its line); his death, and the fight won.
private void najentus(WorldData data, ClientData client)
{
    import std.format : format;

    auto party = new Party(data, client, blackTemple, Position(420, 740, 15.1));
    party.keepAtFullHealth = party.lastingHealth = true;
    auto boss = party.mobs(22887)[0];
    assert(boss.ai.behaviourName == "boss_najentus");
    allHit(party, boss, 1);
    party.waitUntil(() => boss.ai.hostInCombat(), 3, "the fight");
    party.tick();
    assert(boss.auras.find(19818) !is null, "Double Attack");
    party.waitUntil(() => party.heard(21085), 2, "his words");
    party.waitUntil(() => party.sawCast(39835), 13, "Needle Spine");
    party.waitUntil(() => party.sawCast(39837), 12, "Impaling Spine");
    party.waitUntil(() => party.heard(21089) || party.heard(21090), 2, "its line");
    size_t impaled = size_t.max;
    foreach (i, p; party.players)
        if (p.character.state.auras.find(39837) !is null)
            impaled = i;
    assert(impaled != size_t.max, "a player impaled");
    party.tick();
    assert(party.hasObject(185584), "a Naj'entus Spine where the player stands");
    auto spineTaker = party.players[impaled].character;
    GameObject spine;
    foreach (o; party.map.objectsNear(spineTaker.state.position, 10))
        if (auto go = cast(GameObject) o)
            if (go.spawn.entry == 185584) spine = go;
    assert(spine !is null, "the spine near the impaled");
    spineTaker.objects.scriptTakesUse(spine); // (its script; its use's spell, Create Naj'entus Spine, after)
    spineTaker.spells.castForcedOnSelf(39956);
    party.tick();
    assert(spineTaker.state.auras.find(39837) is null, "the impaling over");
    assert(spineTaker.state.inventory.count(32408) == 1, "the spine in hand");
    party.waitUntil(() => party.sawCast(39872), 50, "Tidal Shield");
    party.tick();
    assert(boss.auras.find(39872) !is null, "shielded");
    spineTaker.spells.castTriggeredAt(39948, boss.guid); // Hurl Spine
    party.waitUntil(() => party.sawCast(39878), 2, "Tidal Burst");
    assert(party.heard(21088) || party.heard(21087) || party.heard(21095), "its line");
    assert(boss.auras.find(39872) is null, "the shield broken");
    party.hit(boss, boss.values.health);
    party.waitUntil(() => !boss.alive, 3, "his death");
    party.waitUntil(() => party.heard(21093), 2, "his last words");
    party.tick();
    const state = party.world.askDungeon(party.map.instanceId, EntityRef.init, 22887);
    assert(state == EncounterState.done, format("the fight is won, not %s", state));
}

/// Supremus: Hateful Strike; Molten Punch and its stalker in molten flame; at a minute the ground cracks: Snare
/// Self, his gaze on a player (its emote, Charge, that player his victim whatever the threat), Volcanic Eruption and
/// its volcano; a minute on back (his emote, the snare gone); his death, his summons gone, and the fight won.
private void supremus(WorldData data, ClientData client)
{
    import std.format : format;

    auto party = new Party(data, client, blackTemple, Position(690, 650, 75));
    party.keepAtFullHealth = party.lastingHealth = true;
    auto boss = party.mobs(22898)[0];
    assert(boss.ai.behaviourName == "boss_supremus");
    allHit(party, boss, 1);
    party.waitUntil(() => boss.ai.hostInCombat(), 3, "the fight");
    party.waitUntil(() => party.sawCast(41926), 8, "Hateful Strike");
    party.waitUntil(() => party.sawCast(40126), 16, "Molten Punch");
    party.waitUntil(() {
        foreach (s; party.mobs(23095))
            if (s.auras.find(40980) !is null) return true;
        return false;
    }, 2, "its stalker in molten flame");
    party.waitUntil(() => party.heard(21018), 50, "the ground cracks");
    assert(boss.auras.find(41922) !is null, "Snare Self");
    party.waitUntil(() => party.heard(21959), 3, "his gaze on a player");
    party.waitUntil(() => party.sawCast(41581), 1, "Charge");
    const gazed = boss.ai.hostVictim();
    assert(gazed.isPlayer, "a player his victim");
    foreach (p; party.players)
        if (p.character.state.guid != gazed.guid)
            boss.ai.hostAddThreat(EntityRef(p.character.state.guid), 10_000_000);
    party.tick(); party.tick();
    assert(boss.ai.hostVictim() == gazed || party.heard(21959), "his victim whatever the threat");
    party.waitUntil(() => party.sawCast(40276), 8, "Volcanic Eruption");
    party.waitUntil(() => party.mobs(23085).length > 0, 2, "its volcano");
    party.waitUntil(() => party.heard(21019), 62, "back, his emote");
    party.tick();
    assert(boss.auras.find(41922) is null, "the snare gone");
    party.hit(boss, boss.values.health);
    party.waitUntil(() => !boss.alive, 3, "his death");
    party.tick();
    assert(party.mobs(23085).length == 0, "his volcanoes gone");
    const state = party.world.askDungeon(party.map.instanceId, EntityRef.init, 22898);
    assert(state == EncounterState.done, format("the fight is won, not %s", state));
}

/// Gurtogg Bloodboil: his words; +20% Hit Chance and Acidic Wound; Bloodboil on the five players farthest from him;
/// at a minute Fel Rage on a player but the two most hated (his words, the player taunts him), a Fel Geyser under
/// the player; half a minute on back (Acidic Wound again); his death, and the fight won.
private void bloodboil(WorldData data, ClientData client)
{
    import std.format : format;
    import std.algorithm.sorting : sort;

    auto party = new Party(data, client, blackTemple, Position(744, 262, 64));
    party.keepAtFullHealth = party.lastingHealth = true;
    auto boss = party.mobs(22948)[0];
    assert(boss.ai.behaviourName == "boss_gurtogg_bloodboil");
    allHit(party, boss, 1);
    party.waitUntil(() => boss.ai.hostInCombat(), 3, "the fight");
    party.waitUntil(() => party.heard(21740), 2, "his words");
    party.tick();
    assert(boss.auras.find(43689) !is null && boss.auras.find(40484) !is null, "his two auras");
    party.waitUntil(() => party.sawCast(42005), 13, "Bloodboil");
    party.tick();
    size_t boiled;
    foreach (p; party.players)
        if (p.character.state.auras.find(42005) !is null) ++boiled;
    assert(boiled >= 1 && boiled <= 5, format("Bloodboil on at most five, not %s", boiled));
    party.waitUntil(() => party.sawCast(40594), 50, "Fel Rage");
    assert(party.heard(21743) || party.heard(21744), "his words");
    party.tick();
    size_t raging = size_t.max;
    foreach (i, p; party.players)
        if (p.character.state.auras.find(40616) !is null) raging = i;
    assert(raging != size_t.max, "a player in Fel Rage");
    assert(party.mobs(23254).length > 0, "a Fel Geyser");
    assert(boss.auras.find(40484) is null, "Acidic Wound gone meanwhile");
    party.waitUntil(() => boss.auras.find(40484) !is null, 32, "back, Acidic Wound again");
    party.hit(boss, boss.values.health);
    party.waitUntil(() => !boss.alive, 3, "his death");
    party.tick();
    const state = party.world.askDungeon(party.map.instanceId, EntityRef.init, 22948);
    assert(state == EncounterState.done, format("the fight is won, not %s", state));
}

/// Mother Shahraz: her words; Saber Lash; a beam each 20 seconds (one of three lines) at a player; a Prismatic Aura;
/// Fatal Attraction binding players (not her tank), the bond gone from one left alone; Silencing Shriek; under 10%
/// Random Periodic (her words); her death, and the fight won.
private void shahraz(WorldData data, ClientData client)
{
    import std.format : format;

    auto party = new Party(data, client, blackTemple, Position(930, 149, 197.2));
    party.keepAtFullHealth = party.lastingHealth = true;
    auto boss = party.mobs(22947)[0];
    assert(boss.ai.behaviourName == "boss_mother_shahraz");
    allHit(party, boss, 1);
    party.waitUntil(() => boss.ai.hostInCombat(), 3, "the fight");
    party.waitUntil(() => party.heard(21769), 2, "her words");
    party.tick();
    assert(boss.auras.find(40816) !is null, "Saber Lash");
    party.waitUntil(() => party.heard(21770) || party.heard(21771) || party.heard(21772), 17, "a beam, its line");
    party.waitUntil(() => party.sawCast(40827) || party.sawCast(40859) || party.sawCast(40860) || party.sawCast(40861),
        10, "the beam at a player");
    party.waitUntil(() => party.sawCast(40880) || party.sawCast(40882) || party.sawCast(40883) || party.sawCast(40891)
        || party.sawCast(40896) || party.sawCast(40897), 4, "a Prismatic Aura");
    party.waitUntil(() => party.sawCast(40869), 30, "Fatal Attraction");
    party.waitUntil(() => party.sawCast(40823), 20, "Silencing Shriek");
    party.hit(boss, boss.values.health - boss.values.maxHealth / 12);
    party.waitUntil(() => party.heard(21357), 2, "under a tenth, her words");
    party.tick();
    assert(boss.auras.find(40867) !is null, "Random Periodic");
    party.hit(boss, boss.values.health);
    party.waitUntil(() => !boss.alive, 3, "her death");
    party.waitUntil(() => party.heard(21777), 2, "her last words");
    party.tick();
    const state = party.world.askDungeon(party.map.instanceId, EntityRef.init, 22947);
    assert(state == EncounterState.done, format("the fight is won, not %s", state));
}

/// Teron Gorefiend: his words; Doom Blossoms bolting players; Crushing Shadows; Incinerate; Shadow of Death on a
/// player but his victim, and when it runs out the player's spirit with four Shadowy Constructs, the player immune and
/// in the spirit; his death (his words, the summons gone), and the fight won.
private void teron(WorldData data, ClientData client)
{
    import std.format : format;

    auto party = new Party(data, client, blackTemple, Position(590, 402, 187.2));
    party.keepAtFullHealth = party.lastingHealth = true;
    auto boss = party.mobs(22871)[0];
    assert(boss.ai.behaviourName == "boss_teron_gorefiend");
    allHit(party, boss, 1);
    party.waitUntil(() => boss.ai.hostInCombat(), 3, "the fight");
    party.waitUntil(() => party.heard(21097), 2, "his words");
    party.waitUntil(() => party.mobs(23123).length > 0, 11, "a Doom Blossom");
    party.waitUntil(() => party.sawCast(40185), 6, "its Shadow Bolt");
    party.waitUntil(() => party.sawCast(40251), 2, "Shadow of Death");
    party.tick();
    size_t marked = size_t.max;
    foreach (i, p; party.players)
        if (p.character.state.auras.find(40251) !is null) marked = i;
    assert(marked != size_t.max, "a player marked");
    assert(party.players[marked].character.state.guid != boss.ai.hostVictim().guid, "not his victim");
    party.waitUntil(() => party.mobs(23109).length > 0, 57, "the spirit risen");
    party.tick();
    assert(party.mobs(23111).length == 4, format("four Shadowy Constructs, not %s", party.mobs(23111).length));
    assert(party.players[marked].character.state.auras.find(40282) !is null, "the player immune");
    assert(party.mobs(23109)[0].auras.find(40268) !is null, "the player in the spirit");
    party.waitUntil(() => party.sawCast(40243), 20, "Crushing Shadows");
    party.hit(boss, boss.values.health);
    party.waitUntil(() => !boss.alive, 3, "his death");
    party.waitUntil(() => party.heard(21106), 2, "his last words");
    party.tick(); party.tick();
    assert(party.mobs(23111).length == 0 && party.mobs(23123).length == 0, "his summons gone");
    const state = party.world.askDungeon(party.map.instanceId, EntityRef.init, 22871);
    assert(state == EncounterState.done, format("the fight is won, not %s", state));
}

/// The Reliquary of Souls: players near wake it; the Essence of Suffering (its words, Aura of Suffering), at 1 health
/// back to the Reliquary and gone; souls; the Essence of Desire (its words, half of a blow back on its striker), the
/// same; the Essence of Anger (its words), its death, the Reliquary lying dead, and the fight won.
private void reliquary(WorldData data, ClientData client)
{
    import std.format : format;

    auto party = new Party(data, client, blackTemple, Position(498, 170, 94.6));
    party.keepAtFullHealth = party.lastingHealth = true;
    auto relic = party.mobs(22856)[0];
    assert(relic.ai.behaviourName == "boss_reliquary_of_souls");
    party.waitUntil(() => party.mobs(23418).length > 0, 7, "the Essence of Suffering");
    auto suffering = party.mobs(23418)[0];
    party.waitUntil(() => suffering.ai.hostInCombat(), 6, "it fights");
    party.waitUntil(() => party.heard(21759), 2, "its words");
    party.tick();
    assert(suffering.auras.find(41292) !is null || suffering.auras.find(41296) !is null, "its auras");
    party.hit(suffering, suffering.values.health + 10);
    party.waitUntil(() => party.heard(21764), 2, "at 1 health, its words");
    assert(suffering.alive, "not dead: going home");
    party.waitUntil(() => party.heard(21765), 15, "home, its words");
    party.waitUntil(() => party.mobs(23469).length > 0, 3, "the souls");
    foreach (soul; party.mobs(23469))
        party.hit(soul, soul.values.health);
    party.waitUntil(() => party.mobs(23419).length > 0, 45, "the Essence of Desire");
    auto desire = party.mobs(23419)[0];
    party.waitUntil(() => party.heard(21752), 6, "its words");
    party.hit(desire, 1000);
    party.waitUntil(() => party.sawCast(41352), 2, "half of the blow back");
    party.hit(desire, desire.values.health + 10);
    party.waitUntil(() => party.heard(21758), 15, "home, its words");
    foreach (k; 0 .. 30)
    {
        foreach (soul; party.mobs(23469))
            if (soul.alive) party.hit(soul, soul.values.health);
        party.tick();
    }
    party.waitUntil(() => party.mobs(23420).length > 0, 45, "the Essence of Anger");
    auto anger = party.mobs(23420)[0];
    party.waitUntil(() => party.heard(21746), 6, "its words");
    party.hit(anger, anger.values.health);
    party.waitUntil(() => !anger.alive, 3, "its death");
    party.waitUntil(() => party.heard(21750), 2, "its last words");
    party.tick();
    const state = party.world.askDungeon(party.map.instanceId, EntityRef.init, 23420);
    assert(state == EncounterState.done, format("the fight is won, not %s", state));
}

/// The Shade of Akama: its channelers hold it; Akama asked walks to his place and channels at it; sorcerers,
/// defenders and waves come; its channelers and sorcerers dead, the Shade goes to Akama and fights him; he fights
/// back; its death wins the fight; Akama frees his people (his lines, fourteen Broken hailing him), and the temple's
/// Ashtongue are friendly.
private void shade(WorldData data, ClientData client)
{
    import std.format : format;
    import dmangos.bytes : ByteWriter;
    import dmangos.world.session.opcodes : Opcode;
    import std.algorithm.searching : canFind;

    auto party = new Party(data, client, blackTemple, Position(535, 395, 112.8));
    party.keepAtFullHealth = party.lastingHealth = true;
    auto akama = party.mobs(23191)[0];
    assert(akama.ai.behaviourName == "npc_akama_shade");
    auto boss = party.mobs(22841)[0];
    assert(boss.ai.behaviourName == "boss_shade_of_akama");
    foreach (c; party.map.creaturesNear(Position(500, 400, 112.8), 90)) // (the hall's trash first)
        if (c.alive && ![23191u, 22841, 23421, 23210, 23288, 23351, 23496].canFind(c.spawn.entry))
            party.hit(c, c.values.health);
    party.tick();
    party.waitUntil(() => party.sawCast(40401), 8, "its channelers hold it");
    void talk(int option = -1)
    {
        ByteWriter b;
        b.put(akama.guid);
        if (option >= 0)
        {
            b.put(uint(0));
            b.put(uint(option));
        }
        party.players[0].fromHome(option < 0 ? Opcode.CMSG_GOSSIP_HELLO : Opcode.CMSG_GOSSIP_SELECT_OPTION, b.data.dup);
        party.tick();
    }
    party.move(0, Position(akama.position.x - 2, akama.position.y, akama.position.z));
    talk();
    talk(0); // "I'm ready, Akama."
    party.waitUntil(() => party.sawCast(40447), 25, "Akama at his place, his channel");
    // (the party keeps him alive: each comer dies at once)
    void clearAdds()
    {
        foreach (entry; [23216u, 23523, 23318, 23524])
            foreach (add; party.mobs(entry))
                party.hit(add, add.values.health);
    }
    party.waitUntil(() { clearAdds(); return party.mobs(23215).length > 0; }, 6, "a sorcerer");
    foreach (channeler; party.mobs(23421))
        party.hit(channeler, channeler.values.health);
    party.waitUntil(() {
        clearAdds();
        foreach (sorcerer; party.mobs(23215))
            party.hit(sorcerer, sorcerer.values.health);
        return boss.ai.hostInCombat() && boss.ai.hostVictim().guid == akama.guid;
    }, 60, "the Shade free, at Akama");
    party.waitUntil(() => party.sawCast(39945) || party.sawCast(40874), 16, "Akama fights it");
    assert(party.mobs(23215).length == 0, "the sorcerers gone");
    party.hit(boss, boss.values.health);
    party.waitUntil(() => !boss.alive, 3, "its death");
    party.tick();
    const state = party.world.askDungeon(party.map.instanceId, EntityRef.init, 22841);
    assert(state == EncounterState.done, format("the fight is won, not %s", state));
    party.waitUntil(() => party.heard(21342), 60, "Akama to his people");
    party.tick();
    assert(party.mobs(23319).length == 14, format("fourteen Broken, not %s", party.mobs(23319).length));
    party.waitUntil(() => party.heard(21350), 40, "a Broken hails him");
    party.waitUntil(() => party.heard(21348), 7, "all hail him");
    foreach (ashtongue; party.mobs(22844))
        assert(ashtongue.values.factionTemplate == 1820, "the temple's Ashtongue friendly");
}

/// The Illidari Council: one member struck, all four fight; one of their words; Empyreal Balance giving each a
/// quarter of the council's most health; each blow at a member the council's too (Shared Rule), and Empyreal
/// Equivalency evening them; Gathios's seal and Judgement; Zerevor's Arcane Bolt; Malande's Empowered Smite; Veras's
/// Vanish (his words) and Deadly Strike; the council's death all four's (their words), and the fight won.
private void council(WorldData data, ClientData client)
{
    import std.format : format;

    auto party = new Party(data, client, blackTemple, Position(680, 305, 277.6));
    party.keepAtFullHealth = party.lastingHealth = true;
    auto controller = party.mobs(23426)[0];
    assert(controller.ai.behaviourName == "mob_illidari_council");
    Creature[4] members;
    foreach (i, entry; [22949u, 22952, 22951, 22950])
    {
        members[i] = party.mobs(entry)[0];
        assert(members[i].ai.behaviourName.length, format("%s has its script", entry));
    }
    allHit(party, members[0], 1);
    party.waitUntil(() => members[1].ai.hostInCombat() && members[2].ai.hostInCombat()
        && members[3].ai.hostInCombat(), 3, "all four fight");
    party.waitUntil(() => party.heard(21734) || party.heard(21698) || party.heard(21711) || party.heard(21724), 2,
        "one of their words");
    party.tick();
    assert(members[0].values.maxHealth == controller.values.maxHealth / 4, format("a quarter of the council's most, not %s of %s",
        members[0].values.maxHealth, controller.values.maxHealth));
    const before = controller.values.health;
    party.hit(members[0], 100_000);
    party.tick();
    assert(controller.values.health < before, "the blow the council's too");
    party.waitUntil(() => members[1].values.health == controller.values.health / 4, 4, "Empyreal Equivalency");
    party.waitUntil(() => party.sawCast(41483), 5, "Zerevor's Arcane Bolt");
    party.waitUntil(() => party.sawCast(41471), 5, "Malande's Empowered Smite");
    party.waitUntil(() => party.sawCast(41469) || party.sawCast(41459), 3, "Gathios's seal");
    party.waitUntil(() => party.sawCast(41476), 12, "Veras's Vanish");
    assert(party.heard(21707), "his words");
    party.waitUntil(() => party.sawCast(41485), 8, "Deadly Poison at a player");
    party.waitUntil(() => party.sawCast(41470) || party.sawCast(41461), 15, "Gathios's Judgement");
    party.hit(controller, controller.values.health);
    party.waitUntil(() => !members[0].alive && !members[1].alive && !members[2].alive && !members[3].alive, 3,
        "the council's death all four's");
    party.waitUntil(() => party.heard(21737) && party.heard(21729), 2, "their last words");
    party.tick();
    const state = party.world.askDungeon(party.map.instanceId, EntityRef.init, 23426);
    assert(state == EncounterState.done, format("the fight is won, not %s", state));
}

/// Illidan Stormrage: Akama asked walks to him; their words, the fight; Shear; at 90% his minions called and Akama
/// gone to the Illidari Elites; at 65% his takeoff, his glaives thrown, two Flames of Azzinoth; Fireball and Eye Blast;
/// both flames dead, he lands; a demon (his words, Shadow Blast); at 30% Shadow Prison and Maiev (their words), her
/// cage trap; brought down, Maiev's last words with his, his death, Akama's farewell, and the fight won.
private void illidan(WorldData data, ClientData client)
{
    import std.format : format;
    import dmangos.bytes : ByteWriter;
    import dmangos.world.session.opcodes : Opcode;

    auto party = new Party(data, client, blackTemple, Position(735, 300, 353.2));
    party.keepAtFullHealth = party.lastingHealth = true;
    auto akama = party.mobs(23089)[0];
    assert(akama.ai.behaviourName == "npc_akama_illidan");
    auto boss = party.mobs(22917)[0];
    assert(boss.ai.behaviourName == "boss_illidan_stormrage");
    party.tick();
    party.waitUntil(() => boss.auras.find(39656) !is null, 2, "he kneels");
    void talk(int option = -1)
    {
        ByteWriter b;
        b.put(akama.guid);
        if (option >= 0)
        {
            b.put(uint(0));
            b.put(uint(option));
        }
        party.players[0].fromHome(option < 0 ? Opcode.CMSG_GOSSIP_HELLO : Opcode.CMSG_GOSSIP_SELECT_OPTION, b.data.dup);
        party.tick();
    }
    // (each wait clears the fight's comers: Parasitic Shadowfiends, Illidari Elites)
    void until(bool delegate() done, int seconds, string what)
    {
        party.waitUntil(() {
            foreach (entry; [23498u, 23226])
                foreach (add; party.mobs(entry))
                    if (add.alive)
                        party.hit(add, add.values.health);
            return done();
        }, seconds, what);
    }
    party.move(0, Position(akama.position.x - 2, akama.position.y, akama.position.z));
    talk();
    talk(0); // "We're ready to face Illidan."
    party.move(0, Position(735, 300, 353.2));
    until(() => party.heard(20867), 60, "Akama before him, his words");
    until(() => party.heard(20884), 50, "You are not prepared!");
    until(() => boss.ai.hostInCombat(), 8, "the fight");
    until(() => party.sawCast(41032), 14, "Shear");
    const most = boss.values.maxHealth;
    party.hit(boss, boss.values.health - most * 89 / 100);
    until(() => party.heard(21251), 3, "his minions called");
    until(() => party.heard(21250), 10, "Akama to them");
    party.waitUntil(() => party.mobs(23226).length > 0, 60, "Illidari Elites at Akama");
    party.hit(boss, boss.values.health - most * 64 / 100);
    until(() => party.heard(21252), 8, "his takeoff");
    until(() => party.heard(21275), 25, "the Flames of Azzinoth");
    until(() => party.mobs(22997).length == 2, 6, format("two flames, not %s", party.mobs(22997).length));
    until(() => party.sawCast(40598), 15, "Fireball");
    until(() => party.sawCast(39908), 15, "Eye Blast");
    assert(party.heard(21497), "his words");
    foreach (flame; party.mobs(22997))
        party.hit(flame, flame.values.health);
    until(() => boss.ai.hostVictim().guid != 0 && boss.position.z < 360, 20, "down again, fighting");
    until(() => party.heard(21066), 80, "a demon, his words");
    until(() => party.sawCast(41078), 20, "Shadow Blast");
    party.hit(boss, boss.values.health - most * 29 / 100);
    until(() => party.heard(21068), 25, "Shadow Prison, his words");
    until(() => party.mobs(23197).length > 0, 12, "Maiev");
    auto maiev = party.mobs(23197)[0];
    until(() => party.heard(21071), 30, "her words");
    until(() => maiev.ai.hostInCombat(), 15, "she fights him");
    until(() => party.sawCast(40693), 35, "her cage trap");
    until(() => party.sawCast(40694), 5, "the trap set");
    party.hit(boss, boss.values.health);
    until(() => party.heard(21507), 4, "brought down, her words");
    until(() => party.heard(21506), 8, "his last words");
    until(() => !boss.alive, 22, "his death");
    party.tick();
    const state = party.world.askDungeon(party.map.instanceId, EntityRef.init, 22917);
    assert(state == EncounterState.done, format("the fight is won, not %s", state));
    until(() => party.heard(21514), 60, "Akama's farewell");
}

/// Black Temple's checks.
void checkBlackTemple(WorldData data, ClientData client)
{
    import core.exception : AssertError;
    import std.stdio : stderr;

    bool passed = true;
    foreach (check; [&najentus, &supremus, &shade, &bloodboil, &shahraz, &teron, &reliquary, &council, &illidan])
        try
            check(data, client);
        catch (AssertError e)
        {
            stderr.writeln(e);
            passed = false;
        }
    assert(passed, "Black Temple's checks");
}
