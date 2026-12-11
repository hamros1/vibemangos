/**
 * WoW Forever's shaman talents that its data leaves to the server (`dmangos.world.spells.foreverpriest` has the
 * priest's). A talent is named by Forever's id of its first rank; its amounts are its rank's. Nothing off a Forever
 * realm.
 * $(UL
 * $(LI Earthbound (1222988, Elemental): "Your Earthbind Totem Immobilizes nearby targets for $1238289d when cast"
 *   (`earthbound`): its root (1238289, enemies within 10 yards of the shaman, where the totem stands) as the totem
 *   comes.)
 * $(LI Improved Stormstrike (1223031, Enhancement): "When you Stormstrike, you have a $m1% chance to gain
 *   $1238931s1% mana regeneration while casting spells for $1238931d, and Stormstrike's cooldown has a $m2% chance
 *   to reset each time you Dodge or Parry" (`stormstrikeBuffs`, `stormstrikeResets`). Stormstrike is 1.12's, of no
 *   family: its id.)
 * )
 */
module dmangos.world.spells.forevershaman;

import dmangos.world.data.clientdata : ClientData;
import dmangos.world.spells.foreverpriest : talentAmount;

/// Forever's shaman talents (their first ranks) and their spells.
enum uint earthboundTalent = 1_222_988, earthboundRoot = 1_238_289, improvedStormstrike = 1_223_031,
    improvedStormstrikeBuff = 1_238_931, stormstrike = 17_364;

/// Earthbind Totem's family flag (family 11).
enum ulong earthbindTotemFlag = 0x2000_0000;

private enum uint shamanFamily = 11;

/// Whether `spell`, a totem a shaman of `auras` put down, roots the enemies near (Earthbound).
bool earthbound(A, S)(const ClientData client, const A[] auras, const ref S spell)
{
    return spell.casting.spellFamilyName == shamanFamily && (spell.casting.spellFamilyFlags & earthbindTotemFlag)
        && talentAmount(client, auras, earthboundTalent, 0) > 0;
}

/// Whether a shaman of `auras` gains Improved Stormstrike's buff as `spell` (an id) lands, at `roll` (0 to 99).
bool stormstrikeBuffs(A)(const ClientData client, const A[] auras, uint spell, int roll)
{
    return spell == stormstrike && roll < talentAmount(client, auras, improvedStormstrike, 0);
}

/// Whether a shaman of `auras` who dodged or parried has Stormstrike's cooldown reset, at `roll` (0 to 99).
bool stormstrikeResets(A)(const ClientData client, const A[] auras, int roll)
{
    return roll < talentAmount(client, auras, improvedStormstrike, 1);
}

version (unittest)
{
    private struct Casting { uint spellFamilyName; ulong spellFamilyFlags; }
    private struct FakeSpell { uint id; Casting casting; }
    private struct FakeAura { const(FakeSpell)* spell; int[3] amount; }
}

// Earthbound: Earthbind Totem roots with the talent; Searing Totem, or no talent, not.
unittest
{
    const talent = FakeSpell(34_071), earthbind = FakeSpell(2484, Casting(11, earthbindTotemFlag));
    const searing = FakeSpell(3599, Casting(11, 0x4000_0000));
    auto client = new ClientData;
    client.foreverIds[earthboundTalent] = 34_071;
    client.addTalentSpell(34_071, 2201, 0);
    const mine = [FakeAura(&talent, [100, 0, 0])];
    assert(earthbound(client, mine, earthbind) && !earthbound(client, mine, searing));
    assert(!earthbound(client, mine[0 .. 0], earthbind));
}

// Improved Stormstrike (50%, 50%): the buff below the chance, not at it; another spell, none; the reset alike.
unittest
{
    const talent = FakeSpell(34_073);
    auto client = new ClientData;
    client.foreverIds[improvedStormstrike] = 34_073;
    client.addTalentSpell(34_073, 2202, 0);
    const mine = [FakeAura(&talent, [50, 50, 20])];
    assert(stormstrikeBuffs(client, mine, stormstrike, 49) && !stormstrikeBuffs(client, mine, stormstrike, 50));
    assert(!stormstrikeBuffs(client, mine, 17_348, 0));
    assert(stormstrikeResets(client, mine, 49) && !stormstrikeResets(client, mine, 50));
}
