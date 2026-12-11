/**
 * WoW Forever's class rules (a realm's `forever` setting, docs/forever/client-patch.md) that are not in its spell
 * data: Blizzard's server runs them in code, and the data has a dummy for them. Each follows its tooltip in the
 * client patch's Spell.dbc. A spell is named by Forever's own id, as Blizzard's data and wowhead have it
 * (`ClientData.foreverSpell` gives the client's).
 * $(UL
 * $(LI Weaponmaster (1290261, the warrior's Arms tree): "Gives your melee weapon attacks a benefit depending on the
 *   weapon. Axe/Polearm: Increases your critical strike chance by $s1%. Mace/Staff: Your attacks ignore $s2% of your
 *   target's armor. Sword: Your successful melee attacks have a $s3% chance to trigger an extra attack on the
 *   target." The crit and the armor are by the main hand's weapon, as the server's crit for a weapon is (its
 *   `MOD_CRIT_PERCENT` of a weapon class); the sword's extra attack by the hand that struck. The extra attack is
 *   1.12's Sword Specialization's (16459).)
 * $(LI Spearing Strike (1310222, Arms): "A brutal attack that deals $s2% weapon damage. Deals an additional
 *   ${$s2*$s3}% weapon damage against Giants, Dragonkin, and mounted targets. Mounted targets are dismounted."
 *   Its third effect is the dummy of $s3.)
 * $(LI Bloodthrill (1289682, Arms): "Grants your Main Hand melee attacks against enemies afflicted by your Rend a
 *   $s1% chance to allow an activation of Overpower": its chance is the patch's (each rank's `ProcChance`); the
 *   proc opens Overpower as a dodge does (`ClassRules.swingDodgedBy`), and casts nothing: its spell is the modern
 *   engine's (aura 560).)
 * $(LI Furious Precision (1323963, Fury): "Increases your chance to hit with off-hand attacks by $m1%": its
 *   `MOD_HIT_CHANCE` is both hands' in 1.12, so the off hand's alone (`Fighter.offHandHitBonus`).))
 */
module dmangos.world.spells.foreverrules;

import dmangos.world.data.clientdata : ClientData;

/// Forever's Weaponmaster (its first rank, by Forever's id).
enum uint weaponmaster = 1_290_261;
/// 1.12's Sword Specialization extra attack (`ADD_EXTRA_ATTACKS`, `Spell.dbc`).
enum uint swordExtraAttack = 16_459;

/// Forever's Spearing Strike (one rank).
enum uint spearingStrike = 1_310_222;

/// Forever's Bloodthrill (its first rank).
enum uint bloodthrill = 1_289_682;
/// Rend's family flag (the warrior's family, 4; both builds').
private enum ulong rendFlag = 0x20, warriorFamily = 4;

/// Forever's Furious Precision (its first rank).
enum uint furiousPrecision = 1_323_963;

/// The weapon subclasses (`ItemSubclassWeapon`).
private enum : int
{
    axe = 0,
    twoHandedAxe = 1,
    mace = 4,
    twoHandedMace = 5,
    polearm = 6,
    sword = 7,
    twoHandedSword = 8,
    staff = 10,
}

/// Whether `spell` is a rank of the Forever talent whose first rank is Forever's `talent`.
bool isForeverTalent(const ClientData client, uint spell, uint talent)
{
    const pos = client.talentSpellPos(spell);
    if (pos is null)
        return false;
    const want = client.talentSpellPos(client.foreverSpell(talent));
    return want !is null && pos.talentId == want.talentId;
}

/// What Weaponmaster gives with a weapon in hand.
struct WeaponBenefit
{
    float crit = 0;         /// percent more crit chance (an axe or a polearm)
    float armorIgnored = 0; /// percent of the victim's armor ignored (a mace or a staff)
    float extraAttack = 0;  /// percent chance a melee attack that hits strikes again (a sword)
}

/// Weaponmaster's benefit, of the auras `list` (`AuraSet.list`), with a weapon of `subClass` in hand (-1 none).
WeaponBenefit weaponBenefit(A)(const A[] list, const ClientData client, int subClass)
{
    WeaponBenefit benefit;
    foreach (aura; list)
        if (isForeverTalent(client, aura.spell.id, weaponmaster))
        {
            if (subClass == axe || subClass == twoHandedAxe || subClass == polearm)
                benefit.crit += aura.amount[0];
            else if (subClass == mace || subClass == twoHandedMace || subClass == staff)
                benefit.armorIgnored += aura.amount[1];
            else if (subClass == sword || subClass == twoHandedSword)
                benefit.extraAttack += aura.amount[2];
        }
    return benefit;
}

/**
 * What a Forever talent's dummy effect `i` of `spell` with `amount` does when its aura procs, the hand that struck
 * holding a weapon of `subClass` (-1 none), `roll` a uniform number in [0, 100): the spell to cast at the attacker
 * itself, 0 none.
 */
uint foreverProc(const ClientData client, uint spell, size_t i, int amount, int subClass, float roll)
{
    if (i == 2 && (subClass == sword || subClass == twoHandedSword) && roll < amount
        && isForeverTalent(client, spell, weaponmaster))
        return swordExtraAttack;
    return 0;
}

/// The creature types Spearing Strike strikes harder (`CreatureType`).
private enum uint dragonkin = 2, giant = 5;

/**
 * Spearing Strike's weapon damage percent: `percent` ($s2) and as much again times `third` ($s3) against a giant,
 * a dragonkin or a mounted victim; any other spell's `percent` as it is.
 */
float spearingStrikePercent(const ClientData client, uint spell, float percent, int third, uint creatureType,
    bool mounted)
{
    const harder = creatureType == dragonkin || creatureType == giant || mounted;
    return spell == client.foreverSpell(spearingStrike) && harder ? percent * (1 + third) : percent;
}

/// Spearing Strike on `victim`: the percent of its weapon damage (`spearingStrikePercent`); a mounted victim is
/// dismounted, a player off its mount's auras, a creature off its mount's model.
float spearingStrikeOn(U)(const ClientData client, uint spell, float percent, int third, U victim)
{
    import dmangos.world.combat.unit : UnitKind;
    import dmangos.world.spells.auras : AuraType;

    if (spell != client.foreverSpell(spearingStrike))
        return percent;
    const set = victim.auraSet;
    const mounted = (set !is null && set.has(AuraType.mounted)) || victim.fields.mountDisplayId != 0;
    const result = spearingStrikePercent(client, spell, percent, third, victim.fighter.creatureType, mounted);
    if (mounted && victim.kind == UnitKind.player)
        victim.session.mounting.dismount();
    else if (mounted)
        victim.fields.setMountDisplayId(0);
    return result;
}

/**
 * What Bloodthrill's proc does: -1 if `spell` is not a rank of it; else 1 if Overpower opens, a main hand blow
 * (`hand` 0) at a victim with a Rend of `caster`'s among its auras `victimAuras` (`AuraSet.list`), 0 if not.
 */
int bloodthrillProc(A)(const ClientData client, uint spell, uint hand, const A[] victimAuras, ulong caster)
{
    if (!isForeverTalent(client, spell, bloodthrill))
        return -1;
    if (hand != 0)
        return 0;
    foreach (aura; victimAuras)
        if (aura.caster == caster && aura.spell.casting.spellFamilyName == warriorFamily
            && (aura.spell.casting.spellFamilyFlags & rendFlag))
            return 1;
    return 0;
}

/// Furious Precision's hit, of the auras `list` (`AuraSet.list`): the off hand's alone.
float offHandHit(A)(const A[] list, const ClientData client)
{
    float hit = 0;
    foreach (aura; list)
        if (isForeverTalent(client, aura.spell.id, furiousPrecision))
            hit += aura.amount[0];
    return hit;
}

// Weaponmaster at rank 5 (5% crit, 15% armor, 5% extra attack): an axe's crit, a mace's armor, a sword's attack.
unittest
{
    static struct FakeSpell { uint id; }
    static struct FakeAura { const(FakeSpell)* spell; int[3] amount; }

    auto client = new ClientData;
    client.addTalentSpell(34_335, 2001, 0);
    client.addTalentSpell(34_339, 2001, 4);
    client.foreverIds[weaponmaster] = 34_335;
    const rank5 = FakeSpell(34_339), other = FakeSpell(12_294);
    const auras = [FakeAura(&rank5, [5, 15, 5]), FakeAura(&other, [9, 9, 9])];
    assert(weaponBenefit(auras, client, axe).crit == 5 && weaponBenefit(auras, client, axe).armorIgnored == 0);
    assert(weaponBenefit(auras, client, twoHandedMace).armorIgnored == 15);
    assert(weaponBenefit(auras, client, sword).extraAttack == 5);
    assert(weaponBenefit(auras, client, -1) == WeaponBenefit.init, "no weapon");
    assert(foreverProc(client, 34_339, 2, 5, sword, 4.9f) == swordExtraAttack);
    assert(foreverProc(client, 34_339, 2, 5, sword, 5) == 0 && foreverProc(client, 34_339, 2, 5, mace, 0) == 0);
    assert(foreverProc(client, 12_294, 2, 5, sword, 0) == 0, "no other talent's");
}

// Bloodthrill: a main hand blow at the warrior's own Rend's victim opens Overpower; another's Rend, an off hand
// blow, no Rend: not; any other spell is not its.
unittest
{
    static struct Casting { uint spellFamilyName; ulong spellFamilyFlags; }
    static struct FakeSpell { uint id; Casting casting; }
    static struct FakeAura { const(FakeSpell)* spell; ulong caster; }

    auto client = new ClientData;
    client.addTalentSpell(34_333, 2002, 0);
    client.addTalentSpell(34_819, 2002, 1);
    client.foreverIds[bloodthrill] = 34_333;
    const rend = FakeSpell(772, Casting(4, 0x20)), sunder = FakeSpell(7386, Casting(4, 0x4000));
    const mine = [FakeAura(&rend, 1)], theirs = [FakeAura(&rend, 2)], other = [FakeAura(&sunder, 1)];
    assert(bloodthrillProc(client, 34_819, 0, mine, 1) == 1);
    assert(bloodthrillProc(client, 34_819, 1, mine, 1) == 0, "the off hand");
    assert(bloodthrillProc(client, 34_819, 0, theirs, 1) == 0 && bloodthrillProc(client, 34_819, 0, other, 1) == 0);
    assert(bloodthrillProc(client, 12_294, 0, mine, 1) == -1);
}

// Furious Precision's ranks: their hit is the off hand's; another aura's is not.
unittest
{
    static struct FakeSpell { uint id; }
    static struct FakeAura { const(FakeSpell)* spell; int[3] amount; }

    auto client = new ClientData;
    client.addTalentSpell(34_528, 2003, 0);
    client.addTalentSpell(34_900, 2003, 2);
    client.foreverIds[furiousPrecision] = 34_528;
    const rank3 = FakeSpell(34_900), other = FakeSpell(5_000);
    assert(offHandHit([FakeAura(&rank3, [3, 0, 0]), FakeAura(&other, [2, 0, 0])], client) == 3);
}

// Spearing Strike's 75% weapon damage, $s3 1: 150% against a giant, a dragonkin or a mounted victim, else 75%.
unittest
{
    auto client = new ClientData;
    client.foreverIds[spearingStrike] = 34_427;
    assert(spearingStrikePercent(client, 34_427, 75, 1, giant, false) == 150);
    assert(spearingStrikePercent(client, 34_427, 75, 1, dragonkin, false) == 150);
    assert(spearingStrikePercent(client, 34_427, 75, 1, 7, true) == 150, "a mounted humanoid");
    assert(spearingStrikePercent(client, 34_427, 75, 1, 7, false) == 75);
    assert(spearingStrikePercent(client, 12_294, 75, 1, giant, false) == 75, "no other spell's");
}
