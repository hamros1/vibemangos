/**
 * WoW Forever's priest talents that its data leaves to the server (a dummy aura each; docs/forever/client-patch.md),
 * as `dmangos.world.spells.foreverrules` has the other classes'. A talent is named by Forever's id of its first rank;
 * its amounts are its rank's (the aura's). Each rule is nothing off a Forever realm.
 * $(UL
 * $(LI Power in Light (1309969, Holy): "Your Smite and Penance spells deal $m1% increased damage to targets afflicted
 *   with your Holy Fire or Shadow Word: Pain" (`powerInLightFactor`).)
 * $(LI Improved Mind Flay (1225139, Shadow): "Each instance of damage of Mind Flay deals $s1% more damage than its
 *   previous instance of damage" (`mindFlayGrowth`): each tick the share more than the one before it.)
 * $(LI Early Demise (1310076, Shadow): "Increases Shadow Word: Death's critical strike chance on targets at or below
 *   $s2% health by $s1%" (`earlyDemiseCrit`).)
 * $(LI Holy Binding (1328569, Holy): "Each time you heal a target other than yourself with Flash Heal, you are healed
 *   for $s1% as much. This healing generates no threat" (`holyBindingShare`).)
 * $(LI Dark Inspiration (1326159, Shadow): "Your Mind Blast and fully channeled Mind Flay causes Dark Inspiration,
 *   increasing yours and your party's Spirit by $m1% for $1326168d" (`darkInspires`): the buff (1326168, a party
 *   area aura of Spirit) at the talent's amount, as Mind Blast hits and as Mind Flay's last tick lands.)
 * $(LI Devouring Contagion (1309950, Shadow): "Targets that die while Devouring Plague is active spreads it, jumping
 *   to $s3 nearby enemies within $s2 yds for the remaining duration" (`contagionSpread`); its mana cost is its first
 *   effect's (108), which the server reads.)
 * $(LI Penance (1240720, Discipline; ranks 1240721, 1316995): "Launches a volley of holy light at the target,
 *   causing $1240727s1 Holy damage to an enemy, or $1240723s1 healing to an ally, instantly and every $402261t2 sec
 *   for $402261d" (`foreverPenance`): its rank's channel, damage or healing, whose ticks are its bolts, and a bolt at
 *   once.)
 * $(LI Prayer of Mending (1240826, 1240827; Holy): "Places a spell on the target that heals them for $m1 the next
 *   time they take damage ... jumps to a party or raid member within $401880a1 yds. Jumps up to $s2 times and lasts
 *   $401877d after each jump. This spell can only be placed on one target at a time per caster"
 *   (`isPrayerOfMending`, `mendingLimit`): its aura (401877) holds the heal, its charges the jumps left.)
 * $(LI Contingency Plan (1277462 and its ranks; Discipline): "Place a Holy ward on an ally for $d. The next time this
 *   ally takes damage dropping their Health below $s1%, they will gain a shield absorbing $1277463s2 damage and begin
 *   healing for $1277456o2 Health over $1277456d" (`contingencyAt`): the rank's shield and heal over time, its
 *   priest's (the ally's own if the priest is away). "Only one Contingency Plan" a target is not counted.)
 * )
 */
module dmangos.world.spells.foreverpriest;

import dmangos.world.data.clientdata : ClientData;
import dmangos.world.spells.foreverrules : isForever, isForeverTalent;

/// Forever's priest talents (their first ranks) and Dark Inspiration's buff.
enum uint powerInLight = 1_309_969, improvedMindFlay = 1_225_139, earlyDemise = 1_310_076, holyBinding = 1_328_569,
    darkInspiration = 1_326_159, darkInspirationBuff = 1_326_168, devouringContagion = 1_309_950;

/// The priest's spells by their family flags (family 6; the patch's: Penance's bolt is Forever's).
enum ulong smiteFlag = 0x80, penanceBoltFlag = 0x8000_0000_0000, holyFireFlag = 0x10_0000, painFlag = 0x8000,
    mindFlayFlag = 0x80_0000, mindBlastFlag = 0x2000, deathFlag = 0x2_0000_0000, flashHealFlag = 0x800,
    devouringPlagueFlag = 0x200_0000;

private enum uint priestFamily = 6;

/// Prayer of Mending's ranks (Forever's ids; their dummies the heal and the jumps), its aura, and its jump (whose
/// radius is the jump's reach).
private static immutable uint[] mendingRanks = [1_240_826, 1_240_827];
enum uint mendingAura = 401_877, mendingJump = 401_880;

/// Whether `spell` (an id) is a rank of Prayer of Mending.
bool isPrayerOfMending(const ClientData client, uint spell)
{
    foreach (rank; mendingRanks)
        if (spell == client.foreverSpell(rank))
            return isForever(client);
    return false;
}

/// How many targets a priest's `aura` (an id) may be on at once: Prayer of Mending's one; 0 (no limit) another's.
uint mendingLimit(const ClientData client, uint aura)
{
    return isForever(client) && aura == client.foreverSpell(mendingAura) ? 1 : 0;
}

/// Contingency Plan's ranks (Forever's ids): the ward cast, its shield, its heal over time.
private static immutable uint[3][] contingencyRanks = [[1_277_462, 1_277_463, 1_277_456],
    [1_277_634, 1_277_464, 1_277_457], [1_277_638, 1_277_465, 1_277_458], [1_277_639, 1_277_467, 1_277_459],
    [1_277_640, 1_277_466, 1_277_460]];

/// Whether `aura` (an id) is a Contingency Plan's ward.
bool isContingency(const ClientData client, uint aura)
{
    foreach (rank; contingencyRanks)
        if (aura == client.foreverSpell(rank[0]))
            return isForever(client);
    return false;
}

/// What Contingency Plan's ward `aura` (an id) gives its ally at `health` of `maxHealth`, under `percent` ($s1): its
/// shield and its heal over time (the client's ids); both 0 above it, or for another aura.
uint[2] contingencyAt(const ClientData client, uint aura, uint health, uint maxHealth, int percent)
{
    if (!isContingency(client, aura) || health == 0 || cast(long) health * 100 >= cast(long) maxHealth * percent)
        return [0, 0];
    foreach (rank; contingencyRanks)
        if (aura == client.foreverSpell(rank[0]))
            return [client.foreverSpell(rank[1]), client.foreverSpell(rank[2])];
    return [0, 0];
}

/// Penance's ranks (Forever's ids): the spell cast; its damage channel, its healing channel; their bolts.
private static immutable uint[5][] penanceRanks = [[1_240_720, 1_240_734, 1_240_732, 1_240_727, 1_240_723],
    [1_240_721, 1_240_736, 1_240_733, 1_240_730, 1_240_724], [1_316_995, 1_316_994, 1_316_992, 1_316_993, 1_316_991]];

/// What Penance's rank `spell` (an id) casts at a target, `hostile` or not: its channel and its first bolt (the
/// client's ids); both 0 for another spell.
uint[2] foreverPenance(const ClientData client, uint spell, bool hostile)
{
    foreach (rank; penanceRanks)
        if (spell == client.foreverSpell(rank[0]) && isForever(client))
            return [client.foreverSpell(rank[hostile ? 1 : 2]), client.foreverSpell(rank[hostile ? 3 : 4])];
    return [0, 0];
}

/// Whether `spell` is the priest's of any of `flags`.
bool priestSpell(S)(const ref S spell, ulong flags)
{
    return spell.casting.spellFamilyName == priestFamily && (spell.casting.spellFamilyFlags & flags) != 0;
}

/// Effect `k`'s amount of the aura of `auras` that is a rank of Forever's `talent`; 0 without one.
int talentAmount(A)(const ClientData client, const A[] auras, uint talent, size_t k)
{
    if (!isForever(client))
        return 0;
    foreach (aura; auras)
        if (isForeverTalent(client, aura.spell.id, talent))
            return aura.amount[k];
    return 0;
}

/// Power in Light's factor on `spell`'s damage by `caster` (of `casterAuras`) to a target of `victimAuras`.
float powerInLightFactor(A, S)(const ClientData client, const A[] casterAuras, const A[] victimAuras, ulong caster,
    const ref S spell)
{
    if (!priestSpell(spell, smiteFlag | penanceBoltFlag))
        return 1;
    const percent = talentAmount(client, casterAuras, powerInLight, 0);
    if (percent <= 0)
        return 1;
    foreach (aura; victimAuras)
        if (aura.caster == caster && priestSpell(*aura.spell, holyFireFlag | painFlag))
            return 1 + percent / 100.0f;
    return 1;
}

/// Improved Mind Flay's factor on tick `tick` (1 the first) of `spell`, a priest's of `casterAuras`.
float mindFlayGrowth(A, S)(const ClientData client, const A[] casterAuras, const ref S spell, int tick)
{
    if (tick <= 1 || !priestSpell(spell, mindFlayFlag))
        return 1;
    const percent = talentAmount(client, casterAuras, improvedMindFlay, 0);
    return percent > 0 ? (1 + percent / 100.0f) ^^ (tick - 1) : 1;
}

/// Early Demise's crit chance (percent) more for `spell` at a target at `healthPercent`.
float earlyDemiseCrit(A, S)(const ClientData client, const A[] casterAuras, const ref S spell, float healthPercent)
{
    if (!priestSpell(spell, deathFlag) || !isForever(client))
        return 0;
    foreach (aura; casterAuras)
        if (isForeverTalent(client, aura.spell.id, earlyDemise))
            return healthPercent <= aura.amount[1] ? aura.amount[0] : 0;
    return 0;
}

/// Holy Binding's heal of its priest for `healed` by `spell` on another; 0 none.
uint holyBindingShare(A, S)(const ClientData client, const A[] casterAuras, const ref S spell, uint healed)
{
    if (!healed || !priestSpell(spell, flashHealFlag))
        return 0;
    const percent = talentAmount(client, casterAuras, holyBinding, 0);
    return percent > 0 ? cast(uint)(ulong(healed) * percent / 100) : 0;
}

/**
 * Dark Inspiration's Spirit (its percent) as `spell` hits (Mind Blast) or ticks (Mind Flay, its last tick: `tick`
 * of `ticks`); 0 none.
 */
int darkInspires(A, S)(const ClientData client, const A[] casterAuras, const ref S spell, int tick, int ticks)
{
    const flay = priestSpell(spell, mindFlayFlag);
    if (!priestSpell(spell, mindBlastFlag) && !(flay && ticks > 0 && tick == ticks))
        return 0;
    return talentAmount(client, casterAuras, darkInspiration, 0);
}

/// Devouring Contagion's spread of `plague` (an aura's spell) by its caster of `casterAuras`: (yards, targets).
int[2] contagionSpread(A, S)(const ClientData client, const A[] casterAuras, const ref S plague)
{
    if (!priestSpell(plague, devouringPlagueFlag) || !isForever(client))
        return [0, 0];
    foreach (aura; casterAuras)
        if (isForeverTalent(client, aura.spell.id, devouringContagion))
            return [aura.amount[1], aura.amount[2]];
    return [0, 0];
}

version (unittest)
{
    private struct Casting { uint spellFamilyName; ulong spellFamilyFlags; }
    private struct FakeSpell { uint id; Casting casting; }
    private struct FakeAura { const(FakeSpell)* spell; int[3] amount; ulong caster; }

    private ClientData priestClient(uint forever, uint talent, uint talentId)
    {
        auto client = new ClientData;
        client.foreverIds[forever] = talent;
        client.addTalentSpell(talent, talentId, 0);
        return client;
    }
}

// Power in Light (15%): Smite and Penance's bolt at a target with the caster's Shadow Word: Pain or Holy Fire;
// another's, none; another spell, none; off a Forever realm, none.
unittest
{
    const talent = FakeSpell(34_424), smite = FakeSpell(585, Casting(6, smiteFlag));
    const bolt = FakeSpell(33_479, Casting(6, penanceBoltFlag)), blast = FakeSpell(8092, Casting(6, mindBlastFlag));
    const pain = FakeSpell(589, Casting(6, painFlag)), fire = FakeSpell(14_914, Casting(6, holyFireFlag));
    const mine = [FakeAura(&talent, [15, 0, 0], 7)];
    assert(powerInLightFactor(new ClientData, mine, [FakeAura(&pain, [0, 0, 0], 7)], 7, smite) == 1);
    auto client = priestClient(powerInLight, 34_424, 1801);
    assert(powerInLightFactor(client, mine, [FakeAura(&pain, [0, 0, 0], 7)], 7, smite) == 1.15f);
    assert(powerInLightFactor(client, mine, [FakeAura(&fire, [0, 0, 0], 7)], 7, bolt) == 1.15f);
    assert(powerInLightFactor(client, mine, [FakeAura(&pain, [0, 0, 0], 8)], 7, smite) == 1, "another's");
    assert(powerInLightFactor(client, mine, [FakeAura(&pain, [0, 0, 0], 7)], 7, blast) == 1);
    assert(powerInLightFactor(client, mine[0 .. 0], [FakeAura(&pain, [0, 0, 0], 7)], 7, smite) == 1);
}

// Improved Mind Flay (20%): ticks of 1, 1.2, 1.44; another spell's, as they are.
unittest
{
    import std.math : isClose;

    const talent = FakeSpell(34_087), flay = FakeSpell(15_407, Casting(6, mindFlayFlag));
    const pain = FakeSpell(589, Casting(6, painFlag));
    auto client = priestClient(improvedMindFlay, 34_087, 1802);
    const mine = [FakeAura(&talent, [20, 0, 0])];
    assert(mindFlayGrowth(client, mine, flay, 1) == 1 && mindFlayGrowth(client, mine, flay, 2).isClose(1.2f));
    assert(mindFlayGrowth(client, mine, flay, 3).isClose(1.44f) && mindFlayGrowth(client, mine, pain, 3) == 1);
}

// Early Demise (30% at 20%): Shadow Word: Death at 20% health, at 21% none; another spell none.
unittest
{
    const talent = FakeSpell(34_425), death = FakeSpell(33_471, Casting(6, deathFlag));
    const blast = FakeSpell(8092, Casting(6, mindBlastFlag));
    auto client = priestClient(earlyDemise, 34_425, 1803);
    const mine = [FakeAura(&talent, [30, 20, 0])];
    assert(earlyDemiseCrit(client, mine, death, 20) == 30 && earlyDemiseCrit(client, mine, death, 21) == 0);
    assert(earlyDemiseCrit(client, mine, blast, 5) == 0);
}

// Holy Binding (50%): a Flash Heal of 1000 heals its priest for 500; Smite and nothing healed, none.
unittest
{
    const talent = FakeSpell(34_552), flash = FakeSpell(2061, Casting(6, flashHealFlag));
    const smite = FakeSpell(585, Casting(6, smiteFlag));
    auto client = priestClient(holyBinding, 34_552, 1804);
    const mine = [FakeAura(&talent, [50, 0, 0])];
    assert(holyBindingShare(client, mine, flash, 1000) == 500 && holyBindingShare(client, mine, flash, 0) == 0);
    assert(holyBindingShare(client, mine, smite, 1000) == 0);
}

// Dark Inspiration (15%): Mind Blast; Mind Flay's last tick (3 of 3), not its second; Smite, none.
unittest
{
    const talent = FakeSpell(34_542), flay = FakeSpell(15_407, Casting(6, mindFlayFlag));
    const blast = FakeSpell(8092, Casting(6, mindBlastFlag)), smite = FakeSpell(585, Casting(6, smiteFlag));
    auto client = priestClient(darkInspiration, 34_542, 1805);
    const mine = [FakeAura(&talent, [15, 0, 0])];
    assert(darkInspires(client, mine, blast, 0, 0) == 15 && darkInspires(client, mine, flay, 3, 3) == 15);
    assert(darkInspires(client, mine, flay, 2, 3) == 0 && darkInspires(client, mine, smite, 0, 0) == 0);
}

// Devouring Contagion (10 yards, 2 targets): Devouring Plague spreads; Shadow Word: Pain does not.
unittest
{
    const talent = FakeSpell(34_422), plague = FakeSpell(2944, Casting(6, devouringPlagueFlag));
    const pain = FakeSpell(589, Casting(6, painFlag));
    auto client = priestClient(devouringContagion, 34_422, 1806);
    const mine = [FakeAura(&talent, [-25, 10, 2])];
    assert(contagionSpread(client, mine, plague) == [10, 2] && contagionSpread(client, mine, pain) == [0, 0]);
}

// Penance's rank 1 (34132): its damage channel and bolt at an enemy, its healing ones at a friend; nothing for
// another spell or off a Forever realm.
unittest
{
    auto client = new ClientData;
    foreach (forever, id; [1_240_720: 34_132, 1_240_734: 34_140, 1_240_732: 34_138, 1_240_727: 34_136,
            1_240_723: 34_134])
        client.foreverIds[forever] = id;
    assert(foreverPenance(client, 34_132, true) == [34_140, 34_136]);
    assert(foreverPenance(client, 34_132, false) == [34_138, 34_134]);
    assert(foreverPenance(client, 585, true) == [0, 0]);
    assert(foreverPenance(new ClientData, 34_132, true) == [0, 0]);
}

// Prayer of Mending: its ranks are, its aura one target at a time; not off a Forever realm.
unittest
{
    auto client = new ClientData;
    client.foreverIds[1_240_826] = 34_142;
    client.foreverIds[mendingAura] = 33_468;
    assert(isPrayerOfMending(client, 34_142) && !isPrayerOfMending(client, 33_468));
    assert(mendingLimit(client, 33_468) == 1 && mendingLimit(client, 34_142) == 0);
    assert(!isPrayerOfMending(new ClientData, 34_142) && mendingLimit(new ClientData, 33_468) == 0);
}

// Contingency Plan's ward (35%): its shield and heal under 35% health, nothing at or above it, nor dead.
unittest
{
    auto client = new ClientData;
    foreach (forever, id; [1_277_462: 34_282, 1_277_463: 34_283, 1_277_456: 34_277])
        client.foreverIds[forever] = id;
    assert(contingencyAt(client, 34_282, 340, 1000, 35) == [34_283, 34_277]);
    assert(contingencyAt(client, 34_282, 350, 1000, 35) == [0, 0]);
    assert(contingencyAt(client, 34_282, 0, 1000, 35) == [0, 0]);
    assert(contingencyAt(client, 34_283, 100, 1000, 35) == [0, 0] && isContingency(client, 34_282));
}
