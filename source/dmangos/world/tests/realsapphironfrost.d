/// Classic Sapphiron's Frost Aura rolls partial resists and reports what Frost Resistance prevented.
module dmangos.world.tests.realsapphironfrost;

version (unittest):

import dmangos.clientversion : byVersion;
import dmangos.world.objects.movement : Position;

private immutable Position frostwyrmLair = Position(3521.48f, -5225.87f, 137.626f);

static if (byVersion!(1, 0, 0))
unittest
{
    import core.time : msecs, seconds;
    import dmangos.scripting.api : Reaction;
    import dmangos.world.spells.auras : AuraType;
    import dmangos.world.tests.realspelltests : haveRealData;
    import dmangos.world.tests.realscriptkit_raids : Scene, classWarrior;

    if (!haveRealData())
        return;

    enum uint naxxramas = 533, blizzardEntry = 16_474, patch = 28_547;
    const at = frostwyrmLair;
    const outside = Position(at.x + 8, at.y, at.z);
    auto raid = new Scene(naxxramas, outside, [classWarrior, classWarrior], 60);
    raid.clear(at, 50, []);
    raid.godlike = false;
    auto cloud = raid.summon(blizzardEntry, at);
    cloud.ai.hostReactState(Reaction.passive);
    assert(raid.runUntil(() => raid.cast_(patch, cloud.guid), 5.seconds), "the native Blizzard casts Chill");
    const before = raid.hero().values.health, outsideHealth = raid.hero(1).values.health;

    raid.run(1_500.msecs, 100.msecs);
    raid.placeHero(0, at);
    raid.run(200.msecs, 100.msecs);
    auto slow = raid.hero().auras.find(patch, cloud.guid);
    assert(slow !is null && slow.has(AuraType.modDecreaseSpeed), "entering Chill applies Slow at once");
    raid.run(500.msecs, 100.msecs);
    assert(raid.hero().values.health == before, "a brief dip spanning the shared ground tick takes no damage");
    raid.placeHero(0, outside);
    raid.run(100.msecs, 100.msecs);
    assert(!raid.hero().auras.find(patch, cloud.guid), "stepping beyond the native radius clears Slow");

    raid.placeHero(0, at);
    raid.run(1_800.msecs, 100.msecs);
    assert(raid.hero().values.health == before, "re-entering starts a full new damage interval");
    assert(raid.runUntil(() => raid.hero().values.health < before, 600.msecs, 100.msecs),
        "staying inside long enough takes Frost damage");
    assert(!raid.hero(1).auras.find(patch, cloud.guid) && raid.hero(1).values.health == outsideHealth,
        "the other raider stays outside the area");
}

static if (byVersion!(1, 0, 0))
unittest
{
    import core.time : msecs, seconds;
    import dmangos.bytes : ByteReader;
    import dmangos.protocol.opcodes : Opcode;
    import dmangos.protocol.updatefields : UNIT_FIELD_RESISTANCES;
    import dmangos.content.naxxramas_shared : npcSapphiron;
    import dmangos.world.core.defines : equipmentSlotBack, equipmentSlotFinger1, equipmentSlotFinger2, equipmentSlotNeck;
    import dmangos.world.tests.realscriptkit_raids : Scene, classMage, classWarrior;
    import dmangos.world.tests.realspelltests : haveRealData;

    if (!haveRealData())
        return;
    enum uint frost = 4, frostAura = 28_531, amplify = 10_170, dampen = 10_174, fullDamage = 600;
    auto raid = new Scene(533, frostwyrmLair, [classWarrior, classWarrior, classMage]);
    enum size_t geared = 1, mage = 2;
    raid.equipLoot(geared, 22_658, equipmentSlotBack); // Glacial Cloak
    raid.equipLoot(geared, 22_935, equipmentSlotNeck); // Touch of Frost
    raid.equipLoot(geared, 22_707, equipmentSlotFinger1); // Ramaladni's Icy Grasp
    raid.equipLoot(geared, 23_028, equipmentSlotFinger2); // Hailstone Band
    assert(raid.hero(geared).values.get!UNIT_FIELD_RESISTANCES(frost) == 93);
    assert(raid.hero().values.get!UNIT_FIELD_RESISTANCES(frost) == 0);

    auto mageSession = raid.heroes[mage].session.character;
    mageSession.classRules.castCustom(amplify, raid.hero().guid);
    mageSession.classRules.castCustom(dampen, raid.hero(mage).guid);
    assert(raid.hero().auras.find(amplify) && raid.hero(mage).auras.find(dampen));

    raid.run(400.msecs);
    raid.moveHeroes(frostwyrmLair);
    assert(raid.runUntil(() => raid.find(npcSapphiron) !is null, 23.seconds), "Sapphiron rises in the lair");
    const boss = raid.the(npcSapphiron).guid;
    uint[3] samples;
    uint prevented;
    foreach (_; 0 .. 90)
    {
        raid.w.now += 200.msecs;
        raid.w.context.update(raid.w.now);
        foreach (p; raid.heroes[0].read())
        {
            if (p.opcode != Opcode.SMSG_PERIODICAURALOG)
                continue;
            auto r = ByteReader(p.body_);
            const target = r.readPackedGuid(), caster = r.readPackedGuid();
            if (caster != boss || r.read!uint != frostAura)
                continue;
            r.read!uint(); // aura count
            r.read!uint(); // period type
            const damage = r.read!uint();
            r.read!uint(); // Frost school
            const absorb = r.read!uint(), resist = r.read!uint();
            assert(!absorb && damage + resist == fullDamage, "each Frost Aura tick accounts for 600 damage");
            foreach (i; 0 .. samples.length)
                if (target == raid.hero(i).guid)
                {
                    ++samples[i];
                    if (i == geared)
                        prevented += resist;
                    else
                        assert(!resist && damage == fullDamage, "Amplify and Dampen Magic leave Frost Aura unchanged");
                }
        }
    }
    foreach (sample; samples)
        assert(sample >= 3, "the native aura reached each raider repeatedly");
    assert(prevented > 0, "the geared player partially resists Frost Aura");
}
