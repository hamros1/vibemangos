/// The Classic realms' rules (`dmangos.world.core.classicchanges`) on the 2.4.3 Spell.dbc and imported world, in
/// Hellfire Ramparts with in-memory characters.
module dmangos.world.tests.realrules_classicchanges;

version (ClientTbc):

import std.typecons : Flag, No, Yes;

import dmangos.world.core.classicchanges : bloodlust;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.objects.movement : Position;
import dmangos.world.objects.updatefields : PLAYER_XP;
import dmangos.world.spells.casting : SpellTargets, TargetFlags;
import dmangos.world.tests.encountertestparty : Party;

/**
 * Anniversary's Bloodlust (`raid_wide_bloodlust`): it reaches a raid member of another subgroup and leaves everyone
 * Sated; a second, from another shaman, finds none to take it; a wipe on Watchkeeper Gargolmar ends Sated and
 * readies Bloodlust, and so does his death.
 */
private void raidWideBloodlust(WorldData data, ClientData client)
{
    enum ubyte shaman = 7, draenei = 11;
    auto party = new Party(data, client, 543, Position(-1181, 1453, 68), heroic: false, level: 70, thirdClass: shaman,
        thirdRace: draenei);
    party.world.config.classicChanges.raidWideBloodlust = true;
    auto group = party.world.groups.of(party.players[0].character.state.guid);
    group.convertToRaid();
    group.changeSubGroup(party.players[1].character.state.guid, 1);

    auto caster = party.players[2].character;
    void lust()
    {
        caster.spells.castSpell(party.world.worldData.spells.spell(bloodlust), SpellTargets(TargetFlags.self, 0),
            Yes.triggered, 0);
        party.tick();
    }

    lust();
    foreach (p; party.players)
    {
        assert(p.character.state.auras.find(bloodlust) !is null, p.character.state.name ~ " has Bloodlust");
        assert(p.character.spells.cooldowns.isSated(), p.character.state.name ~ " is Sated");
    }
    foreach (p; party.players)
        p.character.auras.removeAura(p.character.state.auras.find(bloodlust));
    lust();
    foreach (p; party.players)
        assert(p.character.state.auras.find(bloodlust) is null, "Sated: no second Bloodlust");

    auto boss = party.mobs(17306)[0];
    caster.spells.cooldowns.start(party.world.worldData.spells.spell(bloodlust));
    party.hit(boss, 1);
    party.tick();
    boss.ai.evadeWithLinked();
    foreach (p; party.players)
        assert(!p.character.spells.cooldowns.isSated(), "the wipe ends Sated");
    assert(caster.spells.cooldowns.ready(bloodlust), "and readies Bloodlust");

    lust();
    assert(party.players[0].character.spells.cooldowns.isSated());
    party.hit(boss, boss.values.health);
    party.tick();
    assert(!party.players[0].character.spells.cooldowns.isSated(), "his death ends Sated");
}

/**
 * An effect's first target 56 (`TARGET_UNIT_CASTER_AREA_RAID`: 3.3.5a's and Forever's Battle Shout, Gift of the
 * Wild): the raid around the caster, a member of another subgroup too. 2.4.3's Battle Shout is its party's (20): here
 * it is given 56.
 */
private void raidAroundCaster(WorldData data, ClientData client)
{
    import dmangos.world.spells.ids : ImplicitTarget;

    enum uint battleShout = 6673;
    auto shout = data.spells.edit(battleShout);
    const was = shout.implicitTargetA[0];
    shout.implicitTargetA[0] = ImplicitTarget.enumUnitsRaidWithinCasterRange;
    scope (exit)
        shout.implicitTargetA[0] = was;
    auto party = new Party(data, client, 543, Position(-1181, 1453, 68), heroic: false, level: 70);
    auto group = party.world.groups.of(party.players[0].character.state.guid);
    group.convertToRaid();
    group.changeSubGroup(party.players[1].character.state.guid, 1);
    party.players[2].character.spells.castSpell(data.spells.spell(battleShout), SpellTargets(TargetFlags.self, 0),
        Yes.triggered, 0);
    party.tick();
    foreach (p; party.players)
        assert(p.character.state.auras.find(battleShout) !is null, p.character.state.name ~ " has Battle Shout");
}

/// Without the rule, Bloodlust is the caster's subgroup's, and leaves no Sated.
private void partyBloodlust(WorldData data, ClientData client)
{
    enum ubyte shaman = 7, draenei = 11;
    auto party = new Party(data, client, 543, Position(-1181, 1453, 68), heroic: false, level: 70, thirdClass: shaman,
        thirdRace: draenei);
    auto group = party.world.groups.of(party.players[0].character.state.guid);
    group.convertToRaid();
    group.changeSubGroup(party.players[1].character.state.guid, 1);
    auto caster = party.players[2].character;
    caster.spells.castSpell(party.world.worldData.spells.spell(bloodlust), SpellTargets(TargetFlags.self, 0),
        Yes.triggered, 0);
    party.tick();
    assert(party.players[1].character.state.auras.find(bloodlust) is null, "another subgroup's");
    assert(party.players[0].character.state.auras.find(bloodlust) !is null);
    assert(!party.players[0].character.spells.cooldowns.isSated());
}

/**
 * Burning Crusade Classic's dungeon entry (`dungeon_entry_rules`): the Shattered Halls at level 65, the Mechanar with
 * Expert Riding; without the rule, as 2.4.3 had them.
 */
private void dungeonEntry(WorldData data, ClientData client)
{
    import dmangos.world.character.teleport : AreaLockStatus;
    import dmangos.world.data.worlddata : AreaTriggerTeleport;

    auto party = new Party(data, client, 543, Position(-1181, 1453, 68), heroic: false, level: 64);
    auto me = party.players[0].character;
    AreaTriggerTeleport halls, mechanar;
    halls.targetMap = 540;
    mechanar.targetMap = 554;
    uint requirement;
    AreaLockStatus status(ref AreaTriggerTeleport trigger)
    {
        return me.travel.lockStatus(trigger, party.world.clientData.maps.lookup(trigger.targetMap), requirement);
    }

    assert(status(halls) == AreaLockStatus.ok && status(mechanar) == AreaLockStatus.ok, "2.4.3's own");
    party.world.config.classicChanges.dungeonEntryRules = true;
    assert(status(halls) == AreaLockStatus.tooLowLevel && requirement == 65);
    assert(status(mechanar) == AreaLockStatus.missingRiding);

    // The content phase: Serpentshrine Cavern from phase 2.
    AreaTriggerTeleport serpentshrine;
    serpentshrine.targetMap = 548;
    party.world.config.classicChanges.contentPhase = 1;
    assert(status(serpentshrine) == AreaLockStatus.notOpenYet, "phase 1");
    party.world.config.classicChanges.contentPhase = 2;
    assert(status(serpentshrine) != AreaLockStatus.notOpenYet, "phase 2 (a raid: the party is no raid group)");
}

/**
 * Dungeon boosting (`boost_xp_level_gap`): a level 50 member of two level 62s' group gets a tenth of its share of a
 * Ramparts kill; without the rule, all of it.
 */
private void boostedExperience(WorldData data, ClientData client)
{
    uint gained(Flag!"rule" rule)
    {
        auto party = new Party(data, client, 543, Position(-1181, 1453, 68), heroic: false, level: 62, thirdLevel: 50);
        party.world.config.classicChanges.boostXpLevelGap = rule ? 10 : 0;
        auto low = party.players[2].character;
        const before = low.state.values[PLAYER_XP];
        foreach (c; party.map.creaturesNear(low.state.position, 200))
            if (c.alive && c.ai !is null && c.ai.behaviourName == "" && c.values.level >= 58)
            {
                party.hit(c, c.values.health);
                party.tick();
                break;
            }
        return low.state.values[PLAYER_XP] - before;
    }

    const alone = gained(No.rule), boosted = gained(Yes.rule);
    import std.format : format;

    assert(alone > 0, "a share of the kill");
    assert(boosted * 10 >= alone * 8 / 10 && boosted * 10 <= alone * 12 / 10, // (two kills: the levels may differ)
        format!"about a tenth of it: %s of %s"(boosted, alone));
}

/**
 * The character boost (`character_boost`): a level 10 human warrior in Stormwind to 58, in green plate of 48 and
 * up (its plate taught), with four Huge Brown Sacks, Apprentice Riding, the Brown Horse Bridle, weapon skills at
 * 290 and twenty gold. Draenei and those at 58 are refused.
 */
private void characterBoost(WorldData data, ClientData client)
{
    import dmangos.world.gm.boost : boost, boostGear, boostRefusal;

    enum uint warrior = 1, human = 1, draenei = 11, plate = 4, riding = 762, swords = 43;
    assert(boostRefusal(draenei, warrior, 10) !is null && boostRefusal(human, warrior, 58) !is null
        && boostRefusal(human, warrior, 57) is null);
    auto party = new Party(data, client, 0, Position(-8913, 554, 94), level: 10);
    auto me = party.players[0].character;
    const gear = boostGear(data, warrior, human, alliance: true, level: 58);
    assert(gear.length >= 12, "a set");
    boost(me, data);
    assert(me.state.level == 58 && me.state.skillValue(riding)[0] == 75 && me.state.skillValue(swords)[0] == 290);
    assert(me.state.knowsSpell(33_388) && me.state.money.amount == 200_000);
    uint worn, sacks, bridles;
    foreach (pick; gear)
        if (auto item = me.state.inventory[255, pick.slot])
            worn += item.proto.entry == pick.item;
    foreach (ubyte slot; 19 .. 23)
        if (auto bag = me.state.inventory[255, slot])
            sacks += bag.proto.entry == 4499;
    foreach (ubyte slot; 23 .. 39)
        if (auto item = me.state.inventory[255, slot])
            bridles += item.proto.entry == 5656;
    assert(worn == gear.length && sacks == 4 && bridles == 1, "worn, the bags, the mount");
    assert(me.state.inventory[255, 4].proto.itemClass == plate && me.state.inventory[255, 4].proto.subClass == plate);
}

/// `.learn all` for a level 70 human warrior: plate, the weapons warriors may use (no wands), the trainers' highest
/// ranks, and Mortal Strike's only with the talent.
private void learnAll(WorldData data, ClientData client)
{
    import std.format : format;
    import dmangos.world.gm.learn : learnAllSpells;

    enum uint polearms = 200, plateMail = 750, wands = 5009, heroicStrike = 29_707, mortalStrike = 12_294,
        mortalStrike6 = 30_330, swords = 43;
    auto party = new Party(data, client, 543, Position(-1181, 1453, 68));
    auto me = party.players[0].character;
    learnAllSpells(me, data);
    foreach (spell; [polearms, plateMail, heroicStrike])
        assert(me.state.knowsSpell(spell), format!"knows %s"(spell));
    assert(!me.state.knowsSpell(wands) && !me.state.knowsSpell(mortalStrike6), "no wands; no talent, no ranks of it");
    assert(me.state.skillValue(swords)[0] == me.state.level * 5);
    me.spellbook.learn(mortalStrike);
    learnAllSpells(me, data);
    assert(me.state.knowsSpell(mortalStrike6), "with the talent, its ranks");
}

/// An enchanter's ring enchant (`profession_ring_enchants`): +4 Stats (2931) works for a non-enchanter only
/// without the rule, and for an enchanter with it.
private void ringEnchants(WorldData data, ClientData client)
{
    enum uint stats = 2931, enchanting = 333;
    auto party = new Party(data, client, 543, Position(-1181, 1453, 68));
    auto me = party.players[0].character.state;
    assert(me.enchantmentRequirementsMet(stats, data), "2.4.3's own");
    me.professionRingEnchants = true;
    assert(!me.enchantmentRequirementsMet(stats, data), "not an enchanter");
    me.setSkill(enchanting, 1, 375);
    assert(me.enchantmentRequirementsMet(stats, data), "an enchanter");
}

/**
 * Boosting (`boost_crowd_control_immunity`): a Ramparts creature tapped by a group of level 70s with a level 50
 * ignores stuns; one tapped by a group without the gap, or without the rule, does not. And the pickpocket cap.
 */
private void boostedCreature(WorldData data, ClientData client)
{
    enum uint stun = 12;
    bool stunImmune(Flag!"rule" rule, ubyte lowLevel)
    {
        auto party = new Party(data, client, 543, Position(-1181, 1453, 68), heroic: false, thirdLevel: lowLevel);
        party.world.config.classicChanges.boostXpLevelGap = 10;
        party.world.config.classicChanges.boostCrowdControlImmunity = rule;
        auto me = party.players[0].character;
        foreach (c; party.map.creaturesNear(me.state.position, 200))
            if (c.alive && !(c.template_.mechanicImmuneMask & 1u << (stun - 1)))
            {
                me.looting.tapCreature(c);
                return (c.fighter().immune.mechanics & 1u << (stun - 1)) != 0;
            }
        assert(false, "no creature to tap");
    }

    assert(!stunImmune(No.rule, 50), "2.4.3's own");
    assert(stunImmune(Yes.rule, 50), "a boosting group's");
    assert(!stunImmune(Yes.rule, 65), "a group within the gap");

    auto party = new Party(data, client, 543, Position(-1181, 1453, 68));
    party.world.config.classicChanges.pickpocketsPerHour = 2;
    uint picked;
    foreach (i; 0 .. 3)
        party.players[0].character.looting.pickPocket(1, (ulong) { ++picked; });
    assert(picked == 2, "the hourly cap");
}

/// Badge catch-up (`badge_catch_up`) on the real data: Kazzak's badges.
/// It changes the data: last.
private void badgeCatchUp(WorldData data)
{
    import std.algorithm.searching : canFind;
    import dmangos.world.core.classicchanges : ClassicChanges;
    import dmangos.world.data.classicdata : applyClassicData, badgeOfJustice, kazzak;

    const kazzakLoot = data.creatureTemplates[kazzak].lootId;
    assert(!data.loot.creature[kazzakLoot].entries.canFind!(e => e.item == badgeOfJustice), "2.4.3's own: no badges");
    ClassicChanges rules;
    rules.badgeCatchUp = 2;
    applyClassicData(data, rules);
    assert(data.loot.creature[kazzakLoot].entries.canFind!(e => e.item == badgeOfJustice && e.mincountOrRef == 2));
}

/// Unlimited vendor recipes (`unlimited_vendor_recipes`): Transmute: Primal Might (23574), limited and unbound in
/// 2.4.3's data, is neither with the rule. It changes the data: last.
private void unlimitedRecipes(WorldData data)
{
    import dmangos.world.core.classicchanges : ClassicChanges;
    import dmangos.world.data.classicdata : applyClassicData;

    enum uint primalMight = 23_574;
    uint limitedWares()
    {
        uint n;
        foreach (_, wares; data.npcs.vendors)
            foreach (ware; wares)
                n += ware.item == primalMight && ware.maxCount > 0;
        return n;
    }

    assert(limitedWares() > 0 && data.items[primalMight].bonding == 0, "2.4.3's own");
    ClassicChanges rules;
    rules.unlimitedVendorRecipes = true;
    applyClassicData(data, rules);
    assert(limitedWares() == 0 && data.items[primalMight].bonding == 1, "unlimited, bound when bought");
}

/// Heroic epic gems (`heroic_epic_gem_percent`): heroic Watchkeeper Gargolmar (18436) has none in 2.4.3's data, and
/// a group of the six at 5% with the rule; his normal self (17306) none. It changes the data: last.
private void heroicEpicGems(WorldData data)
{
    import std.algorithm.searching : canFind;
    import dmangos.world.core.classicchanges : ClassicChanges;
    import dmangos.world.data.classicdata : applyClassicData, epicGems;

    bool hasGems(uint creature)
    {
        const loot = data.loot.creature[data.creatureTemplates[creature].lootId];
        foreach (ref g; loot.groups)
            if (g.explicitlyChanced.canFind!(e => e.item == epicGems[0]))
                return true;
        return false;
    }

    assert(!hasGems(18_436), "2.4.3's own");
    ClassicChanges rules;
    rules.heroicEpicGemPercent = 5;
    applyClassicData(data, rules);
    assert(hasGems(18_436) && !hasGems(17_306), "heroic only");
}

/// The arena bans (`arena_item_bans`): Nagrand Arena is an arena in 2.4.3's Map.dbc, Shattrath is not; the Mind
/// Quickening Gem is barred there only with the rule.
private void arenaBans(ClientData client)
{
    import dmangos.world.core.classicchanges : ClassicChanges;
    import dmangos.world.data.clientdata : isArenaMap;

    enum uint nagrandArena = 559, outland = 530, mindQuickeningGem = 19_339;
    assert(isArenaMap(client, nagrandArena) && !isArenaMap(client, outland));
    ClassicChanges rules;
    assert(!rules.bannedInArena(mindQuickeningGem), "2.4.3's own");
    rules.arenaItemBans = true;
    assert(rules.bannedInArena(mindQuickeningGem) && !rules.bannedInArena(29_434));
}

void checkClassicChanges(WorldData data, ClientData client)
{
    arenaBans(client);
    characterBoost(data, client);
    learnAll(data, client);
    boostedCreature(data, client);
    ringEnchants(data, client);
    boostedExperience(data, client);
    partyBloodlust(data, client);
    raidWideBloodlust(data, client);
    raidAroundCaster(data, client);
    dungeonEntry(data, client);
    badgeCatchUp(data);
    unlimitedRecipes(data);
    heroicEpicGems(data);
}
