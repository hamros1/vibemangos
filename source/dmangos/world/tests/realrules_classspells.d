/// TBC class spells on build 8606 and the imported world.
module dmangos.world.tests.realrules_classspells;
version (ClientTbc):

import dmangos.world.character.stats : CombatRating;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.data.worlddata : WorldData;
import dmangos.world.objects.movement : Position;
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
}
