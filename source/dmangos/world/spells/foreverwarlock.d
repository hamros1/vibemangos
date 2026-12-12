/**
 * WoW Forever's warlock talents that its data leaves to the server (`dmangos.world.spells.foreverpriest` has the
 * priest's). A talent is named by Forever's id of its first rank; its amounts are its rank's. Nothing off a Forever
 * realm.
 * $(UL
 * $(LI Demonic Energies (1225214, Demonology): "You heal your pet for $s1% of all spell damage you deal. When you
 *   gain Mana from Life Tap, your summoned demon gains $m2% of the Mana you gain" (`demonicEnergiesShare`).)
 * $(LI Bane of Havoc (1225228, Destruction; a curse the talent teaches): "Afflicts the target for $d, causing $s1% of
 *   all damage done by the Warlock to other targets to also be dealt to the cursed target. Bane of Havoc is limited
 *   to 1 target" (`havocLimit`, `havocShare`): the warlock's spell damage to another, its share again to the cursed
 *   one, as a tick of the curse (no crit, no bonus).)
 * $(LI Wrack (1316697, Affliction; a channel the talent teaches): "While channeling, your Siphon Life, Corruption,
 *   and Bane of Agony effects on the target deal their periodic damage $s2% faster" (`wrackHaste`): each of their
 *   ticks while the warlock's Wrack is on the target counts that much more, and spends that much more of its time,
 *   so it deals the same, sooner.)
 * $(LI Incinerate (1293812, the trainers'): "Deals $s1 Fire damage to your target and an additional $m2% damage if
 *   the target is afflicted by Immolate" (`incinerateFactor`): anyone's Immolate, as 2.4.3's rule has it.)
 * Fire and Brimstone's crit is its second effect (107: data); its first, a dummy no text names, is not built.)
 */
module dmangos.world.spells.foreverwarlock;

import dmangos.world.data.clientdata : ClientData;
import dmangos.world.spells.foreverpriest : talentAmount;
import dmangos.world.spells.foreverrules : isForever;

/// Forever's warlock talents (their first ranks).
enum uint demonicEnergies = 1_225_214, baneOfHavoc = 1_225_228, wrack = 1_316_697;

/// The warlock's spells by their family flags (family 5).
enum ulong corruptionFlag = 0x2, agonyFlag = 0x400, siphonLifeFlag = 0x1_0000_0000, wrackFlag = 0x4_0000_0000_0000;

private enum uint warlockFamily = 5;

/// Incinerate's and Immolate's family flags.
private enum ulong incinerateFlag = 0x40_0000_0000, immolateFlag = 0x4;

/// Incinerate's factor (`spell`, its dummy's percent $m2 the second effect's) at a target of `victimAuras`: its
/// percent more under an Immolate; 1 for another spell, or off a Forever realm.
float incinerateFactor(A, S)(const ClientData client, const A[] victimAuras, const ref S spell)
{
    if (!isForever(client) || spell.casting.spellFamilyName != warlockFamily
        || !(spell.casting.spellFamilyFlags & incinerateFlag))
        return 1;
    foreach (aura; victimAuras)
        if (aura.spell.casting.spellFamilyName == warlockFamily && (aura.spell.casting.spellFamilyFlags & immolateFlag))
            return 1 + spell.simpleValue(1) / 100.0f;
    return 1;
}

/// Demonic Energies' share (effect `k`: 0 the heal, 1 the mana) of `amount`, for a warlock of `auras`.
int demonicEnergiesShare(A)(const ClientData client, const A[] auras, size_t k, uint amount)
{
    const percent = talentAmount(client, auras, demonicEnergies, k);
    return percent > 0 ? cast(int)(ulong(amount) * percent / 100) : 0;
}

/// Whether `spell` (an id) is Bane of Havoc.
bool isHavoc(const ClientData client, uint spell)
{
    return isForever(client) && spell == client.foreverSpell(baneOfHavoc);
}

/// How many targets `spell` may hold at once by Forever's rules: Bane of Havoc 1; 0 no limit.
uint havocLimit(const ClientData client, uint spell)
{
    return isHavoc(client, spell) ? 1 : 0;
}

/// The cursed target's share of `damage` by `spell` (not the curse's own) under a Bane of Havoc of `percent`.
uint havocShare(const ClientData client, uint spell, int percent, uint damage)
{
    return isHavoc(client, spell) || percent <= 0 ? 0 : cast(uint)(ulong(damage) * percent / 100);
}

/// Wrack's haste (a fraction: 1 twice as fast) for `dot`, a tick of `caster`'s, on a target of `victimAuras`; 0 none.
float wrackHaste(A, S)(const ClientData client, const A[] victimAuras, ulong caster, const ref S dot)
{
    if (!isForever(client) || dot.casting.spellFamilyName != warlockFamily
        || !(dot.casting.spellFamilyFlags & (corruptionFlag | agonyFlag | siphonLifeFlag)))
        return 0;
    foreach (aura; victimAuras)
        if (aura.caster == caster && aura.spell.casting.spellFamilyName == warlockFamily
            && (aura.spell.casting.spellFamilyFlags & wrackFlag))
            return aura.amount[1] / 100.0f;
    return 0;
}

version (unittest)
{
    private struct Casting { uint spellFamilyName; ulong spellFamilyFlags; }
    private struct FakeSpell
    {
        uint id;
        Casting casting;
        int[3] values;
        int simpleValue(size_t i) const { return values[i]; }
    }
    private struct FakeAura { const(FakeSpell)* spell; int[3] amount; ulong caster; }
}

// Demonic Energies (15%, 100%): 1000 damage heals the pet 150; 300 mana gives it 300; off a Forever realm, none.
unittest
{
    const talent = FakeSpell(34_088);
    const mine = [FakeAura(&talent, [15, 100, 0])];
    auto client = new ClientData;
    assert(demonicEnergiesShare(client, mine, 0, 1000) == 0);
    client.foreverIds[demonicEnergies] = 34_088;
    client.addTalentSpell(34_088, 1901, 0);
    assert(demonicEnergiesShare(client, mine, 0, 1000) == 150 && demonicEnergiesShare(client, mine, 1, 300) == 300);
    assert(demonicEnergiesShare(client, mine[0 .. 0], 0, 1000) == 0);
}

// Bane of Havoc (15%): one target; 1000 elsewhere, 150 to it; the curse's own damage, none.
unittest
{
    auto client = new ClientData;
    assert(havocLimit(client, 34_091) == 0);
    client.foreverIds[baneOfHavoc] = 34_091;
    assert(havocLimit(client, 34_091) == 1 && havocLimit(client, 686) == 0);
    assert(havocShare(client, 686, 15, 1000) == 150 && havocShare(client, 34_091, 15, 1000) == 0);
}

// Wrack (100%): Corruption, Siphon Life and Bane of Agony twice as fast under the caster's Wrack; another's Wrack,
// or Immolate, not.
unittest
{
    const wrackSpell = FakeSpell(34_508, Casting(5, wrackFlag)), corruption = FakeSpell(172, Casting(5, corruptionFlag));
    const agony = FakeSpell(980, Casting(5, agonyFlag)), immolate = FakeSpell(348, Casting(5, 0x4));
    auto client = new ClientData;
    client.foreverIds[wrack] = 34_508;
    const on = [FakeAura(&wrackSpell, [25, 100, 0], 7)];
    assert(wrackHaste(client, on, 7, corruption) == 1 && wrackHaste(client, on, 7, agony) == 1);
    assert(wrackHaste(client, on, 8, corruption) == 0 && wrackHaste(client, on, 7, immolate) == 0);
}

// Incinerate (its $m2 25%): 25% more at a target with an Immolate, anyone's; none without; another spell none.
unittest
{
    auto client = new ClientData;
    client.foreverIds[baneOfHavoc] = 34_091; // (a Forever realm)
    const incinerate = FakeSpell(34_344, Casting(warlockFamily, incinerateFlag), [145, 25, 0]);
    const immolate = FakeSpell(348, Casting(warlockFamily, immolateFlag));
    const bolt = FakeSpell(686, Casting(warlockFamily, 0x1), [0, 25, 0]);
    const burning = [FakeAura(&immolate, [0, 0, 0], 9)];
    assert(incinerateFactor(client, burning, incinerate) == 1.25f);
    assert(incinerateFactor(client, cast(FakeAura[]) null, incinerate) == 1);
    assert(incinerateFactor(client, burning, bolt) == 1);
    assert(incinerateFactor(new ClientData, burning, incinerate) == 1);
}
