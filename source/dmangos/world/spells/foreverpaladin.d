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
 * $(LI Seal of Fury (1311649, 1311656; a seal the trainers teach): "causing melee attacks to deal an additional
 *   $1311647s1 Holy damage. While a shield is equipped, each attack also grants an absorb shield equal to $m2% of the
 *   Holy damage dealt" (`sealOfFuryHit`, `sealOfFuryShield`): the shield is Light's Fury (1310927, "Absorbs $s1
 *   damage"), each hit's anew. Its judgement's taunt is not built.)
 * $(LI Light's Vigil (1310911, Holy; ranks 1311590, 1311595): "Applies Light's Vigil to a friendly target ... The
 *   caster's next Holy Shock on the target incurs no cooldown and heals the target and their party for $1310912s1.
 *   Only one Vigil per Paladin may be active in each party" (`vigilAura`, `vigilHeal`, `vigilLimit`): one Vigil a
 *   paladin at a time, wherever; its party heal reaches the members this node simulates.)
 * Oath of Light and Boundless Light are not built (tools/forever/validate-known.txt): Oath's "up to" amounts grow
 * by level and with its periodic dummy in a way its data does not say, and Boundless Light's amount is 0 in it.)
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

/// Seal of Fury's ranks (Forever's ids), and its shield, Light's Fury.
private static immutable uint[] sealsOfFury = [1_311_649, 1_311_656];
enum uint lightsFury = 1_310_927;

/// Light's Vigil's ranks (Forever's ids): the spell cast, its aura on the friend, the heal a Holy Shock brings.
private static immutable uint[3][] lightsVigil = [[1_310_911, 1_310_909, 1_310_912], [1_311_590, 1_311_593,
    1_311_591], [1_311_595, 1_311_597, 1_311_596]];

/// The aura Light's Vigil's rank `spell` (an id) puts on its friend; 0 for another spell.
uint vigilAura(const ClientData client, uint spell)
{
    foreach (rank; lightsVigil)
        if (spell == client.foreverSpell(rank[0]) && isForever(client))
            return client.foreverSpell(rank[1]);
    return 0;
}

/// The heal a Vigil `aura` (an id) brings at its caster's Holy Shock; 0 for another aura.
uint vigilHeal(const ClientData client, uint aura)
{
    foreach (rank; lightsVigil)
        if (aura == client.foreverSpell(rank[1]) && isForever(client))
            return client.foreverSpell(rank[2]);
    return 0;
}

/// How many targets a paladin's `aura` (an id) may be on at once: a Vigil's one; 0 (no limit) for another.
uint vigilLimit(const ClientData client, uint aura)
{
    return vigilHeal(client, aura) ? 1 : 0;
}

/// Whether `spell` is a Holy Shock (any rank: the paladin's, icon 156).
bool isHolyShock(S)(const ref S spell)
{
    return spell.casting.spellFamilyName == paladinFamily && spell.casting.spellIconId == 156;
}

/// Whether `spell` (an id) is a rank of Seal of Fury.
bool isSealOfFury(const ClientData client, uint spell)
{
    foreach (seal; sealsOfFury)
        if (spell == client.foreverSpell(seal))
            return isForever(client);
    return false;
}

/// The hit effect `i` of `seal` (an id; `trigger` the effect's) casts at a melee hit that landed: Seal of Fury's
/// first effect's (its third's names its judgement); 0 for another effect or spell.
uint sealOfFuryHit(const ClientData client, uint seal, size_t i, uint trigger)
{
    return i == 0 && isSealOfFury(client, seal) ? trigger : 0;
}

/// Seal of Fury's shield (Light's Fury's amount) at a hit `spell` (an id) of `damage` by `caster` (of `auras`),
/// a shield equipped or not: its seal's $m2% of the damage; 0 for none.
int sealOfFuryShield(A)(const ClientData client, const A[] auras, ulong caster, uint spell, uint damage,
    lazy bool shield)
{
    if (!damage)
        return 0;
    foreach (aura; auras) // (`shield` asked last: a player's whole fighter)
        if (aura.caster == caster && isSealOfFury(client, aura.spell.id) && aura.spell.triggerSpell[0] == spell)
            return shield ? cast(int)(cast(long) damage * aura.spell.simpleValue(1) / 100) : 0;
    return 0;
}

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
    private struct Casting { uint school; uint spellFamilyName; ulong spellFamilyFlags; uint spellIconId; }
    private struct FakeSpell
    {
        uint id;
        Casting casting;
        uint[3] triggerSpell;
        int[3] values;
        int simpleValue(size_t i) const { return values[i]; }
    }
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

// Seal of Fury (rank 1, 34480, its hit 34479, $m2 100%): its first effect's hit at a swing, not its third's; the
// shield the whole hit's with a shield on, none without, none at another spell's damage or under another's seal.
unittest
{
    auto client = new ClientData;
    assert(sealOfFuryHit(client, 34_480, 0, 34_479) == 0);
    client.foreverIds[1_311_649] = 34_480;
    client.foreverIds[lightsFury] = 64_696;
    assert(sealOfFuryHit(client, 34_480, 0, 34_479) == 34_479);
    assert(sealOfFuryHit(client, 34_480, 2, 34_479) == 0 && sealOfFuryHit(client, 20_154, 0, 25_742) == 0);
    const seal = FakeSpell(34_480, Casting(holySchool, paladinFamily, 0x800_0000), [34_479, 0, 34_479],
        [194, 100, 34_481]);
    const auras = [FakeAura(&seal, [194, 0, 0], 7)];
    assert(sealOfFuryShield(client, auras, 7, 34_479, 30, true) == 30);
    assert(sealOfFuryShield(client, auras, 7, 34_479, 30, false) == 0);
    assert(sealOfFuryShield(client, auras, 7, 25_742, 30, true) == 0);
    assert(sealOfFuryShield(client, auras, 8, 34_479, 30, true) == 0);
}

// Light's Vigil (rank 1: 34459 casts the aura 34458, whose heal is 34460): one at a time; not off a Forever realm.
unittest
{
    auto client = new ClientData;
    client.foreverIds[1_310_911] = 34_459;
    client.foreverIds[1_310_909] = 34_458;
    client.foreverIds[1_310_912] = 34_460;
    assert(vigilAura(client, 34_459) == 34_458 && vigilHeal(client, 34_458) == 34_460);
    assert(vigilLimit(client, 34_458) == 1 && vigilLimit(client, 34_459) == 0 && vigilAura(client, 34_458) == 0);
    const shock = FakeSpell(34_478, Casting(holySchool, paladinFamily, 0, 156));
    const light = FakeSpell(635, Casting(holySchool, paladinFamily, 0x8000_0000, 70));
    assert(isHolyShock(shock) && !isHolyShock(light));
    assert(vigilAura(new ClientData, 34_459) == 0);
}
