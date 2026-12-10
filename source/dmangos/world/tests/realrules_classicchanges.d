/// The Classic realms' rules (`dmangos.world.core.classicchanges`) on the 2.4.3 Spell.dbc and imported world, in
/// Hellfire Ramparts with in-memory characters.
module dmangos.world.tests.realrules_classicchanges;

version (ClientTbc):

import std.typecons : Yes;

import dmangos.world.core.classicchanges : bloodlust;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.objects.movement : Position;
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

void checkClassicChanges(WorldData data, ClientData client)
{
    partyBloodlust(data, client);
    raidWideBloodlust(data, client);
}
