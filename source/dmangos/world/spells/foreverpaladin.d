/**
 * WoW Forever's paladin talents that its data leaves to the server (`dmangos.world.spells.foreverpriest` has the
 * priest's). A talent is named by Forever's id of its first rank; its amounts are its rank's. Nothing off a Forever
 * realm.
 * $(UL
 * $(LI Holy Shock (1311606, Holy; a dummy the talent teaches, 1.12's ranks its ranks 2 to 4): "Blasts the target
 *   with Holy energy, causing $1311604s1 Holy damage to an enemy, or $1311605s1 healing to an ally"
 *   (`foreverHolyShock`), as 1.12's ranks are (`ClassRules.paladinDummy`).)
 * $(LI Sanctified Judgement (1311074, Holy): "Gives your Judgement ability a $m1% chance to return $m2% of the Mana
 *   cost of the judged seal" (`sanctifiedMana`).)
 * $(LI Consecrated Ground (1310905, Holy): "Gives your Holy spells $m1% increased damage against the first
 *   $20924s3 enemies that enter your Consecration" (`consecratedGroundFactor`): against each enemy in it (its
 *   aura on them); how many is not counted.)
 * Oath of Light and Boundless Light are not built (tools/forever/validate-known.txt): Oath's "up to" amounts grow by level and with
 * its periodic dummy in a way its data does not say, and Boundless Light's amount is 0 in it.)
 */
module dmangos.world.spells.foreverpaladin;

import dmangos.world.data.clientdata : ClientData;
import dmangos.world.spells.foreverpriest : talentAmount;
import dmangos.world.spells.foreverrules : isForever;

/// Forever's paladin talents (their first ranks), and Holy Shock's blast and heal.
enum uint holyShock = 1_311_606, holyShockBlast = 1_311_604, holyShockHeal = 1_311_605,
    sanctifiedJudgementTalent = 1_311_074, consecratedGround = 1_310_905;

/// Consecration's family flag (family 10).
enum ulong consecrationFlag = 0x20;

private enum uint paladinFamily = 10, holySchool = 1;

/// The spell Forever's Holy Shock (`spell`, an id) casts at a target, `hostile` or not; 0 for another spell.
uint foreverHolyShock(const ClientData client, uint spell, bool hostile)
{
    if (!isForever(client) || spell != client.foreverSpell(holyShock))
        return 0;
    return client.foreverSpell(hostile ? holyShockBlast : holyShockHeal);
}

/// Sanctified Judgement's mana back of a seal that cost `cost`, at a roll of `roll` (0 to 99); 0 none.
int sanctifiedMana(A)(const ClientData client, const A[] auras, int cost, int roll)
{
    const chance = talentAmount(client, auras, sanctifiedJudgementTalent, 0);
    if (chance <= roll || cost <= 0)
        return 0;
    return cost * talentAmount(client, auras, sanctifiedJudgementTalent, 1) / 100;
}

/// Consecrated Ground's factor on `spell` (Holy) by `caster` (of `casterAuras`) at a target of `victimAuras`.
float consecratedGroundFactor(A, S)(const ClientData client, const A[] casterAuras, const A[] victimAuras,
    ulong caster, const ref S spell)
{
    if (spell.casting.school != holySchool)
        return 1;
    const percent = talentAmount(client, casterAuras, consecratedGround, 0);
    if (percent <= 0)
        return 1;
    foreach (aura; victimAuras)
        if (aura.caster == caster && aura.spell.casting.spellFamilyName == paladinFamily
            && (aura.spell.casting.spellFamilyFlags & consecrationFlag))
            return 1 + percent / 100.0f;
    return 1;
}

version (unittest)
{
    private struct Casting { uint school; uint spellFamilyName; ulong spellFamilyFlags; }
    private struct FakeSpell { uint id; Casting casting; }
    private struct FakeAura { const(FakeSpell)* spell; int[3] amount; ulong caster; }
}

// Holy Shock's rank 1: its blast at an enemy, its heal on a friend; 1.12's ranks are not Forever's; off a Forever
// realm, nothing.
unittest
{
    auto client = new ClientData;
    assert(foreverHolyShock(client, holyShock, true) == 0);
    client.foreverIds[holyShock] = 34_478;
    client.foreverIds[holyShockBlast] = 34_476;
    client.foreverIds[holyShockHeal] = 34_477;
    assert(foreverHolyShock(client, 34_478, true) == 34_476 && foreverHolyShock(client, 34_478, false) == 34_477);
    assert(foreverHolyShock(client, 20_473, true) == 0);
}

// Sanctified Judgement (100%, 60%): a seal of 100 mana gives 60 back; without the talent, none.
unittest
{
    const talent = FakeSpell(34_467);
    auto client = new ClientData;
    client.foreverIds[sanctifiedJudgementTalent] = 34_467;
    client.addTalentSpell(34_467, 2001, 0);
    const mine = [FakeAura(&talent, [100, 60, 0])];
    assert(sanctifiedMana(client, mine, 100, 99) == 60 && sanctifiedMana(client, mine[0 .. 0], 100, 0) == 0);
    const half = [FakeAura(&talent, [50, 60, 0])];
    assert(sanctifiedMana(client, half, 100, 49) == 60 && sanctifiedMana(client, half, 100, 50) == 0);
}

// Consecrated Ground (10%): a Holy spell at an enemy in the caster's Consecration; another's, or a Fire spell, not.
unittest
{
    const talent = FakeSpell(34_457), consecration = FakeSpell(20_924, Casting(1, 10, consecrationFlag));
    const exorcism = FakeSpell(10_314, Casting(1, 10, 0x2)), fire = FakeSpell(133, Casting(2, 3, 0x1));
    auto client = new ClientData;
    client.foreverIds[consecratedGround] = 34_457;
    client.addTalentSpell(34_457, 2002, 0);
    const mine = [FakeAura(&talent, [10, 0, 0])], inside = [FakeAura(&consecration, [0, 0, 0], 7)];
    assert(consecratedGroundFactor(client, mine, inside, 7, exorcism) == 1.1f);
    assert(consecratedGroundFactor(client, mine, inside, 8, exorcism) == 1);
    assert(consecratedGroundFactor(client, mine, inside, 7, fire) == 1);
}
