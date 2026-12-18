/// TBC class spells on build 8606 and the imported world.
module dmangos.world.tests.realrules_classspells;
version (ClientTbc):

import dmangos.world.character.stats : CombatRating;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.objects.movement : Position;
import dmangos.world.spells.auras : makeAura;
import dmangos.world.spells.procs : Procs;
import dmangos.world.tests.encountertestparty : Party;

void checkClassSpells(WorldData data, ClientData client)
{
    auto party = new Party(data, client, 0, Position(-8835, 615, 93), thirdClass: 4);
    auto rogue = party.players[2].character;
    rogue.spells.castTriggeredAt(31230, rogue.state.guid);
    rogue.state.values.setMaxHealth(1000u);
    rogue.state.values.setHealth(1000u);
    uint lethal = 1500;
    rogue.auras.absorbIncoming(0, lethal);
    assert(lethal == 900 && rogue.state.auras.find(45182) !is null, "Cheat Death leaves 10% health");

    rogue.state.stats.ratings[CombatRating.critTakenMelee] = 197;
    uint followUp = 1000;
    rogue.auras.absorbIncoming(0, followUp);
    assert(followUp >= 598 && followUp <= 602, "roughly 5% resilience cuts the next hit by 40%");
    rogue.state.stats.ratings[CombatRating.critTakenMelee] = 500;
    followUp = 1000;
    rogue.auras.absorbIncoming(0, followUp);
    assert(followUp == 100, "the cut stops at 90%");

    party.waitUntil(() => rogue.state.auras.find(45182) is null, 4, "Cheat Death's protection expires");
    followUp = 1000;
    rogue.auras.absorbIncoming(0, followUp);
    assert(followUp == 1000, "the cooldown prevents a second save after protection expires");
    everyRankProcs(data, party);
}

/// The Dummy Trigger's procs answer for every rank: a talent's own, and those a trainer sells (Rampage's second and
/// third, which Talent.dbc does not name).
private void everyRankProcs(WorldData data, Party party)
{
    import std.conv : to;
    import std.typecons : Yes;

    auto me = party.players[0].character;
    me.state.values.setMaxHealth(1000u);
    me.state.values.setHealth(100u); // (below 30%, for Nature's Guardian)
    static immutable uint[2][] casts = [
        [29801, 30029], [30030, 30031], [30033, 30032], // Rampage: its rank's stack
        [31641, 31643], [31642, 31643], // Blazing Speed
        [30881, 31616], [30883, 31616], [30884, 31616], [30885, 31616], [30886, 31616], // Nature's Guardian
    ];
    foreach (pair; casts)
    {
        const spell = data.spells.spell(pair[0]);
        assert(spell !is null, "no spell " ~ pair[0].to!string);
        auto aura = makeAura(spell, me.state.guid, 70, -1, Yes.positive, [10, 10, 10]);
        Procs.ProcCast cast_;
        bool happens;
        assert(me.classRules.dummyTriggered(aura, cast_, happens) && happens && cast_.spell == pair[1],
            "the proc of " ~ pair[0].to!string);
    }
}
