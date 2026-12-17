/// 3.3.5a: pets and guardians at level 80 have its stats and their share of their owner's.
module dmangos.world.tests.wrathsummons;

version (unittest):

import dmangos.clientversion : isWotlk;

static if (isWotlk):

import std.format : format;

import dmangos.world.character.inventory : InventoryResult, ItemPosCount;
import dmangos.world.core.defines : nullBag, nullSlot;
import dmangos.world.creatures.creature : Creature, TempSpawnType;
import dmangos.world.spells.casting : SpellCastResult;
import dmangos.world.tests.realspelltests : haveRealData, RealWorld;

unittest
{
    import core.time : msecs;

    if (!haveRealData())
        return;
    enum ubyte warlock = 9, deathKnight = 6, shaman = 7;
    auto w = RealWorld.make(20_261_217, true);
    void run(int seconds)
    {
        foreach (_; 0 .. seconds * 4)
        {
            w.now += 250.msecs;
            w.context.update(w.now);
        }
    }

    // a warlock's imp
    enum uint summonImp = 688, imp = 416;
    auto warlockClient = w.character(801, "Wilfred", warlock, 80, [summonImp]);
    auto master = warlockClient.session.character;
    assert(w.cast_(warlockClient, summonImp) == SpellCastResult.ok);
    run(12);
    auto demon = master.pets.ownPet;
    assert(demon !is null && demon.template_.entry == imp && demon.values.level == 80);
    assert(demon.values.maxHealth > 2129, format!"the imp has %s health"(demon.values.maxHealth));
    assert(demon.values.mainHandBlows[0] > 305, format!"it strikes for %s"(demon.values.mainHandBlows));

    // a Death Knight's ghoul, at a Corpse Dust
    enum uint raiseDead = 46_584, corpseDust = 37_201, ghoul = 26_125;
    auto knightClient = w.character(802, "Koltira", deathKnight, 80, [raiseDead]);
    auto knight = knightClient.session.character;
    ItemPosCount[] places;
    assert(knight.state.inventory.canStoreNew(nullBag, nullSlot, places, corpseDust, 1) == InventoryResult.ok);
    assert(knight.state.inventory.storeNew(places, corpseDust) !is null);
    assert(w.cast_(knightClient, raiseDead) == SpellCastResult.ok);
    run(1);
    Creature raised = knight.pets.ownPet;
    foreach (g; knight.guardians.ownGuardians)
        if (g.template_.entry == ghoul)
            raised = g;
    assert(raised !is null, format!"no ghoul; guardians %s"(knight.guardians.ownGuardians.length));
    assert(raised.values.level == 80, format!"its level %s"(raised.values.level));
    const share = knight.state.stats.stats[2] * 3;
    assert(raised.values.maxHealth >= 5338 + share - 5, format!"the ghoul has %s health"(raised.values.maxHealth));
    assert(raised.values.attackPower > 2 * 331, format!"and %s attack power"(raised.values.attackPower));

    // a shaman's wolves
    enum uint feralSpirit = 51_533, wolf = 29_264;
    auto shamanClient = w.character(803, "Drek", shaman, 80, [feralSpirit], 2);
    auto caller = shamanClient.session.character;
    assert(w.cast_(shamanClient, feralSpirit) == SpellCastResult.ok);
    run(1);
    assert(caller.pets.ownPet is null);
    auto pack = caller.guardians.ownGuardians;
    assert(pack.length == 2, format!"%s wolves"(pack.length));
    foreach (g; pack)
    {
        assert(g.template_.entry == wolf && g.values.level == 80);
        assert(g.values.maxHealth > 2400, format!"a wolf has %s health"(g.values.maxHealth));
        assert(g.values.mainHandBlows[0] > 240, format!"it strikes for %s"(g.values.mainHandBlows));
    }
}

/// A hunter's beast knows its family's abilities of its level, and its points buy it talents of its own tree.
unittest
{
    import core.time : msecs;
    import dmangos.protocol.pet : ClientPetLearnTalent;
    import dmangos.protocol.spell : ClientLearnTalent;
    import dmangos.world.objects.updatefields : UNIT_FIELD_BYTES_1;

    if (!haveRealData())
        return;
    enum ubyte hunter = 3;
    enum uint wolf = 299, biteEighty = 52_474, growlEighty = 61_676, wolverineBite = 53_508;
    auto w = RealWorld.make(20_261_218, true);
    auto client = w.character(811, "Rexxar", hunter, 80, [], 2);
    auto master = client.session.character;
    assert(master.pets.createStaffPet(wolf));
    auto beast = master.pets.ownPet;
    assert(beast !is null && beast.values.level == 80);
    auto state = beast.petData;
    assert(state.knows(biteEighty) && state.knows(growlEighty), format!"it knows %s"(state.spells));
    int bites;
    foreach (s; state.spells)
        foreach (rank; [17_253u, 17_255, 17_256, 17_257, 17_258, 17_259, 17_260, 17_261, 27_050, 52_473, 52_474])
            bites += s.spell == rank;
    assert(bites == 1, "one rank of each");
    uint points() { return beast.values.getByte!UNIT_FIELD_BYTES_1(1); }
    assert(points == 16, format!"%s points"(points));

    const data = w.context.clientData;
    uint first, deeper, foreign;
    const tree = data.creatureFamilies.lookup(beast.template_.family).petTalentType;
    foreach (ref t; data.talents.rows)
        if (const tab = data.talentTabs.lookup(t.talentTab))
            if (tab.petTalentMask)
            {
                const own = (tab.petTalentMask & 1 << tree) != 0;
                if (own && t.row == 0 && t.rankId[1] && !first)
                    first = t.talentId;
                if (own && t.row == 1 && !t.dependsOn && !deeper)
                    deeper = t.talentId;
                if (!own && t.row == 0 && !foreign)
                    foreign = t.talentId;
            }
    assert(first && deeper && foreign);
    void learn(uint talent, uint rank)
    {
        master.pets.handlePetLearnTalent(ClientPetLearnTalent(beast.guid, ClientLearnTalent(talent, rank)));
    }
    learn(deeper, 0);
    learn(foreign, 0);
    assert(points == 16, "neither the second row yet nor another kind's tree");
    learn(first, 0);
    assert(points == 15);
    learn(first, 1);
    assert(points == 14 && state.knows(data.talents.lookup(first).rankId[1])
        && !state.knows(data.talents.lookup(first).rankId[0]), "the higher rank takes the lower's place");
    assert(master.pets.mayUntrain());
    master.pets.offerUntrain();
    assert(points == 16 && !master.pets.mayUntrain(), "all back");
}

/// A druid's three treants, a priest's Shadowfiend with its bar, a Death Knight's gargoyle beside its ghoul.
unittest
{
    if (!haveRealData())
        return;
    enum ubyte druid = 11, priest = 5, deathKnight = 6, tauren = 6;
    enum uint forceOfNature = 33_831, treant = 1964, shadowfiend = 34_433, gargoyle = 27_829, summonGargoyle = 49_206,
        petGhoul = 52_150, hostileWolf = 299;
    auto w = RealWorld.make(20_261_220, true);
    auto hamuul = w.character(821, "Hamuul", druid, 80, [forceOfNature], tauren).session.character;
    hamuul.spells.castTriggeredAt(forceOfNature, hamuul.state.guid);
    auto grove = hamuul.guardians.ownGuardians;
    assert(grove.length == 3 && grove[0].template_.entry == treant, format!"%s treants"(grove.length));
    foreach (g; grove)
        assert(g.values.level == 80 && g.values.maxHealth >= 2430 && g.values.mainHandBlows[0] > 160,
            format!"health %s, blows %s"(g.values.maxHealth, g.values.mainHandBlows));

    auto moira = w.character(822, "Moira", priest, 80, [shadowfiend]).session.character;
    moira.spells.castTriggeredAt(shadowfiend, moira.state.guid);
    auto fiend = moira.pets.ownPet;
    assert(fiend !is null && fiend.values.maxHealth > 1000 && fiend.values.mainHandBlows[0] > 240);

    auto thassarian = w.character(823, "Thassarian", deathKnight, 80, [summonGargoyle]).session.character;
    thassarian.spells.castTriggeredAt(petGhoul, thassarian.state.guid);
    assert(thassarian.pets.ownPet !is null);
    auto near = thassarian.state.position;
    near.x += 8;
    auto enemy = w.context.summonCreature(thassarian.map, hostileWolf, near, TempSpawnType.dead, 0, 0);
    assert(enemy !is null);
    thassarian.spells.castTriggeredAt(summonGargoyle, enemy.guid);
    auto flying = thassarian.guardians.ownGuardians;
    assert(flying.length == 1 && flying[0].template_.entry == gargoyle, format!"%s beside the ghoul"(flying.length));
}
