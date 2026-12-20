/// Karazhan's encounters on the expansion clients' spell and world data.
module dmangos.world.tests.realrules_karazhan;

import dmangos.clientversion : byVersion;

static if (byVersion!(0, 1, 1)):

import dmangos.world.tests.encountertestparty : Party;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.scripting.api : EncounterState, EntityRef;
import dmangos.world.objects.movement : Position;

private enum uint karazhan = 532;

/// The trash within `radius` of `at` dies first, as a raid clears it (Barnes, Sebastian and the crowd's helper stay).
private void clearTrash(Party party, Position at, float radius, const uint[] spare = null)
{
    import std.algorithm.searching : canFind;

    foreach (c; party.map.creaturesNear(at, radius))
        if (c.alive && ![16812u, 16811, 18654, 15687].canFind(c.spawn.entry) && !spare.canFind(c.spawn.entry))
            party.hit(c, c.values.health);
    party.tick();
}

/// Midnight calls Attumen at 95%; at 25% she mounts him, and the mounted Huntsman's death ends the fight.
private void attumen(WorldData data, ClientData client)
{
    import std.format : format;

    auto party = new Party(data, client, karazhan, Position(-11110, -1925, 49.3));
    const savedOnEntry = party.world.dungeons.instanceResetAt(party.map.instanceId) > 0;
    assert(savedOnEntry == byVersion!(false, false, true), "raid entry follows the client build's binding rules");
    party.keepAtFullHealth = true;
    auto steed = party.mobs(16151)[0];
    assert(steed.ai.behaviourName == "boss_midnight", "Midnight has her script");
    party.hit(steed, steed.values.health * 6 / 100);
    party.waitUntil(() => party.mobs(15550).length == 1, 10, "Midnight summons Attumen at 95%");
    party.waitUntil(() => party.heard(13459) || party.heard(15378) || party.heard(15379), 5, "Attumen appears, saying so");
    party.waitUntil(() => party.heard(13439), 5, "Midnight calls for her master");
    auto huntsman = party.mobs(15550)[0];
    party.hit(huntsman, huntsman.values.health * 80 / 100);
    party.waitUntil(() => party.sawCast(29770), 10, "Midnight casts Mount at him");
    party.waitUntil(() => party.mobs(16152).length == 1, 30, "at 25% Attumen mounts Midnight");
    party.waitUntil(() => party.mobs(16151).length == 0 && party.mobs(15550).length == 0, 5, "both are gone");
    auto mounted = party.mobs(16152)[0];
    assert(mounted.values.health < mounted.values.maxHealth * 95 / 100, "mounted with the higher one's health");
    party.hit(mounted, mounted.values.health);
    party.waitUntil(() => party.heard(13462), 5, "his death line");
    party.tick();
    const state = party.world.askDungeon(party.map.instanceId, EntityRef.init, 15550);
    assert(state == EncounterState.done, format("the fight is won, not %s", state));
    assert(party.world.dungeons.instanceResetAt(party.map.instanceId) > 0, "Attumen's death saves the raid");
}

/// Moroes dines with four of his six guests, who fight with him; under 30% he enrages.
private void moroes(WorldData data, ClientData client)
{
    import std.format : format;

    auto party = new Party(data, client, karazhan, Position(-10982, -1900, 81.8));
    party.keepAtFullHealth = true;
    auto host = party.mobs(15687)[0];
    assert(host.ai.behaviourName == "boss_moroes");
    party.tick();
    clearTrash(party, Position(-10982, -1900, 81.8), 60, [17007u, 19872, 19873, 19874, 19875, 19876]);
    size_t guests;
    foreach (entry; [17007u, 19872, 19873, 19874, 19875, 19876])
        guests += party.mobs(entry).length;
    import std.format : format;
    assert(guests == 4, format("four of his six guests are seated, not %s", guests));
    // (The guests die first, as a raid kills them: four of them at once outdamage the party's healing.)
    foreach (entry; [17007u, 19872, 19873, 19874, 19875, 19876])
        foreach (guest; party.mobs(entry))
            party.hit(guest, guest.values.health);
    party.waitUntil(() => host.ai.inCombat, 3, "a guest's fight brings Moroes");
    party.waitUntil(() => party.heard(15021), 5, "his aggro line");
    party.waitUntil(() => party.sawCast(29448) || !host.ai.inCombat, 45, "Vanish after 40 seconds");
    assert(host.ai.inCombat, format("Moroes left the fight before he vanished (%s health)", host.values.health));
    party.waitUntil(() => party.sawCast(37066), 15, "Garrote on the one he made taunt him");
    party.hit(host, host.values.health * 75 / 100);
    party.waitUntil(() => party.sawCast(37023), 5, "Enrage under 30%");
    party.hit(host, host.values.health);
    party.waitUntil(() => party.world.askDungeon(party.map.instanceId, EntityRef.init, 15687) == EncounterState.done, 5,
        "his death ends the encounter");
}

/// Maiden of Virtue speaks as she casts Repentance (her spell list's).
private void maiden(WorldData data, ClientData client)
{
    auto party = new Party(data, client, karazhan, Position(-10945, -2085, 92.8));
    party.keepAtFullHealth = true;
    auto boss = party.mobs(16457)[0];
    assert(boss.ai.behaviourName == "boss_maiden_of_virtue");
    party.hit(boss, 1);
    party.waitUntil(() => party.sawCast(29511), 50, "Repentance");
    party.waitUntil(() => party.heard(15080) || party.heard(13396), 3, "with one of its lines");
}

/// The Curator's flares come as he fights; Arcane Infusion below 15%.
private void curator(WorldData data, ClientData client)
{
    auto party = new Party(data, client, karazhan, Position(-11185, -1873, 153.6));
    party.keepAtFullHealth = true;
    auto boss = party.mobs(15691)[0];
    assert(boss.ai.behaviourName == "boss_curator");
    party.hit(boss, 1);
    party.waitUntil(() => party.heard(15055), 5, "his aggro line");
    size_t flares()
    {
        size_t n;
        foreach (entry; [17096u, 19781, 19782, 19783])
            n += party.mobs(entry).length;
        return n;
    }
    party.waitUntil(() => flares() > 0, 15, "an Astral Flare at 11 seconds");
    const most = boss.values.maxPower(0);
    assert(most > 0 && boss.values.power(0) <= most - most / 10 + most / 100, "the flare cost him a tenth of his mana");
    party.waitUntil(() => party.sawCast(30254) && party.heard(15059), 130, "Evocation after ten flares (about 121 seconds)");
    party.hit(boss, boss.values.health * 87 / 100);
    // (Infusion waits out an Evocation he is channelling: CMaNGOS's `DoCastSpellIfCan`, no interrupt)
    party.waitUntil(() => party.sawCast(30403) && party.heard(15060), 25, "Arcane Infusion under 15%");
    party.hit(boss, boss.values.health);
    party.waitUntil(() => party.heard(15057), 3, "his death line");
    party.tick();
    assert(party.world.askDungeon(party.map.instanceId, EntityRef.init, 15691) == EncounterState.done);
}

/// Terestian has Kil'rek beside him; Kil'rek dead, Broken Pact; his portals at 10 seconds; Sacrifice's chains.
private void terestian(WorldData data, ClientData client)
{
    auto party = new Party(data, client, karazhan, Position(-11232, -1704, 179.3));
    party.keepAtFullHealth = true;
    auto boss = party.mobs(15688)[0];
    assert(boss.ai.behaviourName == "boss_terestian_illhoof");
    party.waitUntil(() => party.mobs(17229).length == 1, 3, "Kil'rek beside him");
    party.hit(boss, 1);
    party.waitUntil(() => party.heard(15141), 5, "his aggro line");
    auto imp = party.mobs(17229)[0];
    party.hit(imp, imp.values.health);
    party.waitUntil(() => party.heard(13582) && party.sawCast(30065), 3, "Kil'rek dies, with Broken Pact");
    party.waitUntil(() => party.sawCast(30171) && party.sawCast(30179), 15, "his two portals");
    party.waitUntil(() => party.sawCast(30115), 50, "Sacrifice");
    party.waitUntil(() => party.mobs(17248).length == 1, 3, "the Demon Chains");
    auto chains = party.mobs(17248)[0];
    party.hit(chains, chains.values.health);
    party.waitUntil(() => party.mobs(17229).length == 1, 50, "Kil'rek back 45 seconds after his death");
    party.hit(boss, boss.values.health);
    party.waitUntil(() => party.heard(15137), 3, "his death line");
    party.tick();
    assert(party.world.askDungeon(party.map.instanceId, EntityRef.init, 15688) == EncounterState.done);
}

/// Aran's great spells begin with a blink; his elementals below 40%; a wipe takes them.
private void aran(WorldData data, ClientData client)
{
    auto party = new Party(data, client, karazhan, Position(-11160, -1915, 232.1));
    party.keepAtFullHealth = true;
    auto boss = party.mobs(16524)[0];
    assert(boss.ai.behaviourName == "boss_shade_of_aran");
    party.hit(boss, 1);
    party.waitUntil(() => party.heard(13529) || party.heard(15353) || party.heard(13530), 5, "his aggro line");
    party.waitUntil(() => party.sawCast(29967), 12, "a blink for his first great spell");
    // (Flame Wreath takes 5 seconds to cast, Summon Blizzard 2; the Massive Magnetic Pull is at once)
    party.waitUntil(() => party.sawCast(30004) || party.sawCast(29969) || party.sawCast(29979), 7,
        "and the great spell");
    party.hit(boss, boss.values.health * 65 / 100);
    party.waitUntil(() => party.heard(13513) && party.mobs(17167).length > 0, 3, "his elementals below 40%");
    party.hit(boss, boss.values.health);
    party.waitUntil(() => party.heard(15345), 3, "his death line");
    party.tick();
    party.tick();
    assert(party.mobs(17167).length == 0, "his elementals go with him");
    assert(party.world.askDungeon(party.map.instanceId, EntityRef.init, 16524) == EncounterState.done);
}

/// Malchezaar: Enfeeble then Shadow Nova; his axes below 60%, thrown below 30%; an infernal; a wipe takes them.
private void malchezaar(WorldData data, ClientData client)
{
    import std.format : format;

    auto party = new Party(data, client, karazhan, Position(-10916, -2011, 275.7));
    party.keepAtFullHealth = true;
    auto boss = party.mobs(15690)[0];
    assert(boss.ai.behaviourName == "boss_malchezaar");
    party.hit(boss, 1);
    party.waitUntil(() => party.heard(15127), 5, "his aggro line");
    party.waitUntil(() => party.mobs(17646).length > 0, 25, "an infernal at 20 seconds");
    party.waitUntil(() => party.sawCast(30843), 15, "Enfeeble at 30 seconds");
    {
        size_t enfeebled;
        foreach (i, p; party.players)
            if (auto weak = party.map.unit(p.character.state.guid).auraSet.find(30843))
            {
                ++enfeebled;
                assert(weak.scriptValue > 1, "the health it had, kept for its end");
                assert(boss.ai.hostVictim() != EntityRef(p.character.state.guid), "never his victim");
            }
        assert(enfeebled >= 1 && enfeebled <= 5, format("five at most (%s)", enfeebled));
    }
    party.waitUntil(() => party.sawCast(30852), 10, "Shadow Nova after it");
    const swing = boss.values.mainHandAttackTime;
    party.hit(boss, boss.values.health * 45 / 100);
    party.waitUntil(() => party.sawCast(30857) && party.heard(15341), 5, "his axes below 60%");
    party.tick();
    assert(boss.values.mainHandAttackTime == swing * 67 / 100, "swinging half again as fast");
    party.hit(boss, boss.values.health * 55 / 100);
    party.waitUntil(() => party.sawCast(30891) && party.heard(15342), 5, "thrown below 30%");
    party.waitUntil(() => party.mobs(17650).length > 0, 3, "the axes fight on their own");
    party.hit(boss, boss.values.health);
    party.waitUntil(() => party.heard(15123), 3, "his death line");
    party.tick();
    party.tick();
    assert(party.mobs(17646).length == 0 && party.mobs(17650).length == 0, "his infernals and axes go with him");
    assert(party.world.askDungeon(party.map.instanceId, EntityRef.init, 15690) == EncounterState.done);
}

/// The Opera's play is drawn when the first player enters, and kept.
private void operaPlay(WorldData data, ClientData client)
{
    import dmangos.content.karazhan : operaPlay;

    auto party = new Party(data, client, karazhan, Position(-10866, -1790, 90.6));
    const play = party.world.askDungeon(party.map.instanceId, EntityRef.init, operaPlay.id);
    assert(play >= 1 && play <= 3, "one of the three plays");
}

/// Barnes, once Moroes is dead, stages the copy's play; each play is won as it is (Oz's four then the Crone, the
/// Grandmother's Wolf, Julianne and Romulo falling together).
private void opera(WorldData data, ClientData client, int play)
{
    import std.format : format;

    import dmangos.bytes : ByteWriter;
    import dmangos.content.karazhan : operaChoose, operaPlay;
    import dmangos.content.karazhanopera : operaState;
    import dmangos.protocol.opcodes : Opcode;
    import dmangos.world.creatures.creature : Creature;

    auto party = new Party(data, client, karazhan, Position(-10862, -1781, 90.6));
    party.keepAtFullHealth = true;
    auto ask(uint id) { return party.world.askDungeon(party.map.instanceId, EntityRef.init, id); }
    auto host = party.mobs(15687)[0];
    party.hit(host, host.values.health);
    party.waitUntil(() => ask(15687) == EncounterState.done, 5, "Moroes dies first");
    clearTrash(party, Position(-10893, -1770, 90.6), 150);
    party.world.signalDungeon(party.map.instanceId, EntityRef.init, operaChoose, play);
    assert(ask(operaPlay) == play);
    auto barnes = party.mobs(16812)[0];
    assert(barnes.ai.behaviourName == "npc_barnes");
    void talk(Creature c, int option = -1)
    {
        party.move(0, Position(c.position.x + 2, c.position.y, c.position.z));
        ByteWriter b;
        b.put(c.guid);
        if (option >= 0)
        {
            b.put(uint(0));
            b.put(uint(option));
        }
        party.players[0].fromHome(option < 0 ? Opcode.CMSG_GOSSIP_HELLO : Opcode.CMSG_GOSSIP_SELECT_OPTION, b.data.dup);
        party.tick();
    }
    talk(barnes);
    talk(barnes, 0); // "I'm not an actor."
    talk(barnes, 0); // "Ok, I'll give it a try, then."
    party.waitUntil(() => party.heard(14056), 3, "Barnes is glad");
    party.waitUntil(() => ask(operaState) == EncounterState.inProgress, 150, "he walks, introduces the play, and it begins");
    final switch (ask(operaPlay))
    {
    case 1:
        foreach (entry; [17535u, 17546, 17547, 17543])
            party.waitUntil(() => party.mobs(entry).length == 1, 3, "the cast of Oz is on stage");
        party.waitUntil(() => party.mobs(17543).length == 0 || party.mobs(17543)[0].ai.inCombat, 45,
            "the Strawman, the last but one, enters");
        foreach (entry; [17535u, 17546, 17547, 17543])
            foreach (actor; party.mobs(entry))
                party.hit(actor, actor.values.health);
        party.waitUntil(() => party.mobs(18168).length == 1, 5, "the Crone comes when all four are down");
        auto hag = party.mobs(18168)[0];
        party.waitUntil(() => hag.ai.inCombat || !hag.alive, 15,
            format("she enters after her line (heard it: %s, flags %x)", party.heard(15050) || party.heard(15332),
                hag.values.unitFlags));
        party.hit(hag, hag.values.health);
        break;
    case 2:
        auto granny = party.mobs(17603)[0];
        talk(granny);
        talk(granny, 0);
        talk(granny, 0);
        talk(granny, 0);
        party.waitUntil(() => party.mobs(17521).length == 1, 3, format("the Grandmother is the Wolf (%s wolves, %s grandmothers, opera %s, heard %s, at %s)",
            party.mobs(17521).length, party.mobs(17603).length, ask(operaState), party.heard(14212),
            party.players[0].character.state.position));
        auto wolf = party.mobs(17521)[0];
        party.waitUntil(() => party.heard(14212) && wolf.ai.inCombat, 5, "he shows himself and fights");
        party.hit(wolf, wolf.values.health);
        break;
    case 3:
        auto her = party.mobs(17534)[0];
        party.waitUntil(() => her.ai.inCombat, 12, "Julianne enters");
        party.hit(her, her.values.health);
        party.waitUntil(() => party.sawCast(30907) && party.heard(15072), 3, "she drinks poison");
        party.waitUntil(() => party.mobs(17533).length == 1, 15, "Romulo comes");
        auto him = party.mobs(17533)[0];
        party.hit(him, him.values.health);
        party.waitUntil(() => party.heard(15078), 3, "he falls");
        party.waitUntil(() => party.heard(15073), 12, "she rises, and raises him");
        party.hit(her, her.values.health);
        party.hit(him, him.values.health);
        party.waitUntil(() => party.mobs(17534).length == 0 && party.mobs(17533).length == 0, 12,
            "both down at once: both die");
        break;
    }
    party.waitUntil(() => ask(operaState) == EncounterState.done, 5, "the play is won");
}

/// Nightbane: the urn wakes him, he flies in and fights; at 75% he rises, Rain of Bones calls five skeletons, and
/// when they are dead he lands; no death in the air; dead on the ground, the fight is done.
private void nightbane(WorldData data, ClientData client)
{
    auto party = new Party(data, client, karazhan, Position(-11145, -1895, 91.5));
    party.keepAtFullHealth = true;
    auto boss = party.mobs(17225)[0];
    assert(boss.ai.behaviourName == "boss_nightbane");
    party.world.scriptedEvent(10591, party.map, party.players[0].character.state.guid, 0);
    party.waitUntil(() => party.heard(13647), 2, "an ancient being awakens");
    party.waitUntil(() => boss.ai.inCombat, 120, "landed, he fights");
    party.waitUntil(() => party.heard(13649), 3, "his aggro line");
    party.hit(boss, boss.values.health * 27 / 100);
    party.waitUntil(() => party.heard(20023), 3, "up at 75%");
    party.hit(boss, boss.values.health);
    party.tick();
    assert(boss.values.health > 0, "no death in the air");
    party.waitUntil(() => party.sawCast(37098), 60, "Rain of Bones");
    party.waitUntil(() => party.heard(20021), 3, "a deep breath");
    party.waitUntil(() => party.mobs(17261).length == 5, 3, "five skeletons");
    foreach (skeleton; party.mobs(17261))
        party.hit(skeleton, skeleton.values.health);
    party.waitUntil(() => party.heard(13676) || party.heard(13677), 15, "he lands when they are dead (and his rain is over)");
    party.waitUntil(() => !boss.scriptFlying, 60, "down on the ground");
    party.tick();
    party.hit(boss, boss.values.health);
    party.tick();
    assert(boss.values.health == 0, "dead on the ground");
    assert(party.world.askDungeon(party.map.instanceId, EntityRef.init, 17225) == EncounterState.done);
}

/// Netherspite: the portals come, and ten seconds on their beams reach him; a player stepped into the green one takes
/// its buff, and its exhaustion after leaving it; another into the red its buff and his attention; a minute on,
/// banished, the portals gone; thirty seconds later back to them; dead, the fight is done.
private void netherspite(WorldData data, ClientData client)
{
    import dmangos.world.combat.unit : Blow, dealDamage;

    auto party = new Party(data, client, karazhan, Position(-11078, -1615, 279.4)); // (beyond him: on no beam)
    party.keepAtFullHealth = true;
    auto boss = party.mobs(15689)[0];
    assert(boss.ai.behaviourName == "boss_netherspite");
    party.hit(boss, 1);
    version (ClientWotlk)
        foreach (member; party.players[1 .. $])
            dealDamage(party.map.unit(member.character.state.guid), party.map.unitOf(boss), 1, Blow.spell());
    party.waitUntil(() => party.mobs(17367).length == 1 && party.mobs(17368).length == 1
        && party.mobs(17369).length == 1, 3, "his three portals");
    const self = EntityRef(boss.guid);
    party.waitUntil(() => boss.ai.hostHasAura(self, 30466) && boss.ai.hostHasAura(self, 30467)
        && boss.ai.hostHasAura(self, 30468), 13, "the beams on him ten seconds in");
    // Soak closer to the green portal in Wrath, where the beams can overlap at the midpoint.
    const green = party.mobs(17367)[0].position, now = boss.ai.hostLocation();
    enum soak = byVersion!(0.5f, 0.5f, 0.2f);
    party.move(2, Position(green.x + (now.x - green.x) * soak, green.y + (now.y - green.y) * soak, now.z));
    const third = EntityRef(party.players[2].character.state.guid);
    party.waitUntil(() => boss.ai.hostHasAura(third, 30422), 4, "the green beam's buff on the player in it");
    party.move(2, Position(now.x + 25, now.y - 20, now.z, 0)); // out of every beam
    party.waitUntil(() => boss.ai.hostHasAura(third, 38638), 14, "Nether Exhaustion as the buff ends");
    assert(!boss.ai.hostHasAura(third, 30422));
    // Into the red beam (the first time at the first place), halfway between it and him.
    const red = party.mobs(17369)[0].position, him = boss.ai.hostLocation();
    const mid = Position((red.x + him.x) / 2, (red.y + him.y) / 2, him.z, 0);
    party.move(1, mid);
    const second = EntityRef(party.players[1].character.state.guid);
    party.waitUntil(() => boss.ai.hostHasAura(second, 30421), 4, "the red beam's buff on the player in it");
    party.waitUntil(() => boss.ai.hostVictim() == second, 3, "and his attention");
    version (ClientWotlk)
        party.move(0, Position(mid.x + 4, mid.y + 12, mid.z)); // keep the observing client near the red-beam tank
    party.waitUntil(() => party.sawCast(38542) && party.heard(19877), 50, "banished after a minute");
    party.tick();
    assert(party.mobs(17369).length == 0, "the portals gone");
    // The portals are gone. Keep each possible target close for the delayed 2.5-second cast.
    const banished = boss.ai.hostLocation();
    foreach (i; 0 .. party.players.length)
        party.move(i, Position(banished.x + 8, banished.y + i * 2, banished.z));
    party.waitUntil(() => party.sawCast(38523), 15, "Netherbreath while banished");
    party.waitUntil(() => party.heard(19880) && party.mobs(17369).length == 1, 30, "back to the portals");
    party.hit(boss, boss.values.health);
    party.tick();
    assert(party.mobs(17369).length == 0, "the portals go with him");
    assert(party.world.askDungeon(party.map.instanceId, EntityRef.init, 15689) == EncounterState.done);
}

void checkKarazhan(WorldData data, ClientData client)
{
    import core.exception : AssertError;
    import std.stdio : stderr;

    bool passed = true;
    foreach (check; [&attumen, &moroes, &maiden, &operaPlay, &curator, &terestian, &aran, &netherspite, &malchezaar,
            &nightbane])
        try
            check(data, client);
        catch (AssertError e)
        {
            stderr.writeln(e);
            passed = false;
        }
    foreach (play; 1 .. 4)
        try
            opera(data, client, play);
        catch (AssertError e)
        {
            stderr.writeln("Opera play ", play, ": ", e);
            passed = false;
        }
    assert(passed, "Karazhan encounter assertions failed");
}

version (ClientWotlk) version (unittest) unittest
{
    import dmangos.world.tests.realspelltests : RealWorld, haveRealData;

    if (haveRealData())
    {
        auto lab = RealWorld.make();
        checkKarazhan(lab.context.worldData, lab.context.editClientData);
    }
}
