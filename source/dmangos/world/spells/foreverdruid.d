/**
 * WoW Forever's druid talents that its data leaves to the server (`dmangos.world.spells.foreverpriest` has the
 * priest's). A talent is named by Forever's id of its first rank; its amounts are its rank's. Nothing off a Forever
 * realm.
 * $(UL
 * $(LI Rend and Tear (1223246, Feral): "Increases damage done by your melee abilities on Bleeding targets by $m1%"
 *   (`rendAndTearFactor`): a melee ability's weapon damage at a target with any bleed.)
 * $(LI Predatory Discipline (1328613, Feral): "Your Ferocious Bite ability no longer converts extra Energy into
 *   damage, but still deals extra damage based on your excess Energy" (`predatoryDiscipline`): the energy stays.)
 * $(LI Lacerate (1328617, Feral; a bleed the talent teaches): "making them bleed for $o1 damage over $d plus $s2%
 *   weapon damage per existing application of Lacerate on the target" (`lacerateBlow`): its dummy's blow, the
 *   applications there before this one.)
 * $(LI Bloom (1328621, Restoration): "When your Rejuvenation or Regrowth spell expires due to its duration, the target
 *   is instantly healed for an amount equal to $s1% of your Spirit. If either spell expires due to being dispelled,
 *   the target is healed for $s2% of your Spirit instead" (`bloomPercent`).)
 * $(LI Wild Growth (1238214, a spell the trainers teach): "The amount healed is applied quickly at first, and slows
 *   down as Wild Growth reaches its full duration" (`wildGrowthFactor`): no data says by how much; TrinityCore's
 *   script's: the first tick 6% more, 2% less each tick after (its seven ticks; the whole heal the same).)
 * )
 */
module dmangos.world.spells.foreverdruid;

import dmangos.world.data.clientdata : ClientData;
import dmangos.world.spells.foreverpriest : talentAmount;
import dmangos.world.spells.foreverrules : isForever;

/// Forever's druid talents (their first ranks).
enum uint rendAndTear = 1_223_246, predatoryDisciplineTalent = 1_328_613, bloom = 1_328_621;

/// The druid's spells by their family flags (family 7; the patch's: Lacerate's is 2.4.3's).
enum ulong rejuvenationFlag = 0x10, regrowthFlag = 0x40, lacerateFlag = 0x100_0000_0000;

private enum uint druidFamily = 7, meleeClass = 2;

/// Rend and Tear's factor on `spell` (a melee ability) by a druid of `casterAuras` at a target of `victimAuras`.
float rendAndTearFactor(A, S)(const ClientData client, const A[] casterAuras, const A[] victimAuras, const ref S spell)
{
    if (spell.casting.dmgClass != meleeClass)
        return 1;
    const percent = talentAmount(client, casterAuras, rendAndTear, 0);
    if (percent <= 0)
        return 1;
    foreach (aura; victimAuras)
        if (aura.spell.isBleed)
            return 1 + percent / 100.0f;
    return 1;
}

/// Whether a druid of `auras` keeps the energy Ferocious Bite spends (Predatory Discipline).
bool predatoryDiscipline(A)(const ClientData client, const A[] auras)
{
    return talentAmount(client, auras, predatoryDisciplineTalent, 0) > 0;
}

/// Whether `spell` is the druid's Lacerate.
bool isLacerate(S)(const ref S spell)
{
    return spell.casting.spellFamilyName == druidFamily && (spell.casting.spellFamilyFlags & lacerateFlag) != 0;
}

/**
 * Lacerate's blow (`spell`, its dummy's `percent` of `weapon`, a weapon's blow) for the `stacks` of it on the target
 * with this one; 0 for another spell.
 */
uint lacerateBlow(S)(const ClientData client, const ref S spell, int percent, uint stacks, float weapon)
{
    if (!isForever(client) || !isLacerate(spell) || stacks < 2 || percent <= 0 || weapon <= 0)
        return 0;
    return cast(uint)(weapon * percent / 100 * (stacks - 1));
}

/// Bloom's share of Spirit as `spell` (an aura's) of a druid of `auras` ends, `dispelled` or run out; 0 none.
int bloomPercent(A, S)(const ClientData client, const A[] auras, const ref S spell, bool dispelled)
{
    if (spell.casting.spellFamilyName != druidFamily
        || !(spell.casting.spellFamilyFlags & (rejuvenationFlag | regrowthFlag)))
        return 0;
    return talentAmount(client, auras, bloom, dispelled ? 1 : 0);
}

/// Wild Growth's ranks (Forever's ids).
enum uint[2] wildGrowthRanks = [1_238_214, 1_238_215];

/**
 * Wild Growth's factor on its heal's `tick` (from 1) of `ticks` as `spell` (an aura's id): the first `ticks - 1`
 * percent more, each next 2 percent less (Wild Growth's seven: 6% to -6%); 1 for another spell.
 */
float wildGrowthFactor(const ClientData client, uint spell, int tick, int ticks)
{
    if (!isForever(client))
        return 1;
    foreach (rank; wildGrowthRanks)
        if (client.foreverSpell(rank) == spell)
            return declineFactor(tick, ticks);
    return 1;
}

/// The decline of Wild Growth's `tick` (from 1) of `ticks`: a Forever realm's and 3.3.5a's (whose ranks are
/// `wotlkWildGrowthRanks`; its tooltip: "The amount healed is applied quickly at first, and slows down").
float declineFactor(int tick, int ticks) pure nothrow @nogc @safe
{
    if (ticks < 2 || tick < 1 || tick > ticks)
        return 1;
    return 1 + ((ticks - 1) - 2 * (tick - 1)) / 100.0f;
}

/// 3.3.5a's Wild Growth ranks (Spell.dbc).
immutable uint[] wotlkWildGrowthRanks = [48_438, 53_248, 53_249, 53_251];

version (unittest)
{
    private struct Casting { uint spellFamilyName; ulong spellFamilyFlags; uint dmgClass; }
    private struct FakeSpell { uint id; Casting casting; bool isBleed; }
    private struct FakeAura { const(FakeSpell)* spell; int[3] amount; ulong caster; }

    private ClientData druidClient(uint forever, uint talent, uint talentId)
    {
        auto client = new ClientData;
        client.foreverIds[forever] = talent;
        client.addTalentSpell(talent, talentId, 0);
        return client;
    }
}

// Rend and Tear (20%): Shred at a bleeding target, 20% more; at another, or a spell, none.
unittest
{
    const talent = FakeSpell(34_079), shred = FakeSpell(5221, Casting(7, 0x8000, 2));
    const wrath = FakeSpell(5176, Casting(7, 0x1, 1)), rip = FakeSpell(1079, Casting(7, 0x80_0000, 2), true);
    const sunder = FakeSpell(7386, Casting(4, 0x4000, 2));
    auto client = druidClient(rendAndTear, 34_079, 2101);
    const mine = [FakeAura(&talent, [20, 0, 0])];
    assert(rendAndTearFactor(client, mine, [FakeAura(&rip)], shred) == 1.2f);
    assert(rendAndTearFactor(client, mine, [FakeAura(&sunder)], shred) == 1);
    assert(rendAndTearFactor(client, mine, [FakeAura(&rip)], wrath) == 1);
}

// Predatory Discipline: with the talent, the energy stays; without it, not.
unittest
{
    const talent = FakeSpell(34_553);
    auto client = druidClient(predatoryDisciplineTalent, 34_553, 2102);
    assert(predatoryDiscipline(client, [FakeAura(&talent, [20, 0, 0])]));
    assert(!predatoryDiscipline(client, cast(FakeAura[]) null));
}

// Lacerate (20%): a third application with a 100 blow, 40; the first, none; another spell, none.
unittest
{
    const lacerate = FakeSpell(34_555, Casting(7, lacerateFlag, 2)), shred = FakeSpell(5221, Casting(7, 0x8000, 2));
    auto client = new ClientData;
    assert(lacerateBlow(client, lacerate, 20, 3, 100) == 0, "not a Forever realm's");
    client.foreverIds[1_328_617] = 34_555;
    assert(lacerateBlow(client, lacerate, 20, 3, 100) == 40 && lacerateBlow(client, lacerate, 20, 1, 100) == 0);
    assert(lacerateBlow(client, shred, 20, 3, 100) == 0);
}

// Wild Growth: its seven ticks 6% more to 6% less, the whole heal the same; another spell's, none.
unittest
{
    import std.math : isClose;

    auto client = new ClientData;
    assert(wildGrowthFactor(client, 34_112, 1, 7) == 1, "not a Forever realm's");
    client.foreverIds[1_238_214] = 34_112;
    assert(isClose(wildGrowthFactor(client, 34_112, 1, 7), 1.06f) && wildGrowthFactor(client, 34_112, 4, 7) == 1);
    assert(isClose(wildGrowthFactor(client, 34_112, 7, 7), 0.94f) && wildGrowthFactor(client, 774, 1, 7) == 1);
    float sum = 0;
    foreach (tick; 1 .. 8)
        sum += wildGrowthFactor(client, 34_112, tick, 7);
    assert(isClose(sum, 7));
}

// Bloom (100%, 50%): Rejuvenation or Regrowth run out, 100% of Spirit; dispelled, 50%; Lifebloom-like others, none.
unittest
{
    const talent = FakeSpell(34_557), rejuvenation = FakeSpell(774, Casting(7, rejuvenationFlag, 0));
    const regrowth = FakeSpell(8936, Casting(7, regrowthFlag, 0)), mark = FakeSpell(1126, Casting(7, 0x40000, 0));
    auto client = druidClient(bloom, 34_557, 2103);
    const mine = [FakeAura(&talent, [100, 50, 0])];
    assert(bloomPercent(client, mine, rejuvenation, false) == 100 && bloomPercent(client, mine, regrowth, true) == 50);
    assert(bloomPercent(client, mine, mark, false) == 0);
}
