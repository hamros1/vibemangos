/**
 * What a player's summons take of its stats beside a pet's own share (`dmangos.world.creatures.pet.ownerShare`): the
 * spell power of pets, and 3.3.5a's guardians, which come at their owner's level (a shaman's wolves, a priest's
 * Shadowfiend, a Death Knight's ghoul, worms and gargoyle).
 *
 * The client holds none of these numbers. They are TrinityCore 3.3.5's (`Guardian::InitStatsForLevel`,
 * `Guardian::UpdateAttackPowerAndDamage`); those of 2.4.3's pets are OregonCore's, the same.
 */
module dmangos.world.creatures.summonstats;

import dmangos.clientversion : isTbc, isWotlk;

import dmangos.world.character : Character; // (outside the `static if`: the compiler then reads them before it)
import dmangos.world.creatures.creature : Creature;

static if (isTbc):

private enum uint npcWaterElemental = 510, npcLastingElemental = 37_994, npcTreant = 1964, npcEarthElemental = 15_352,
    npcFireElemental = 15_438, npcVenomousSnake = 19_833, npcViper = 19_921,
    npcBloodworm = 28_017, npcSpiritWolf = 29_264, npcMirrorImage = 31_216, npcGargoyle = 27_829;
/// A priest's Shadowfiend.
enum uint npcShadowfiend = 19_668;
/// A Death Knight's ghoul, and the one Raise Ally makes of a dead ally.
enum uint npcGhoul = 26_125, npcRisenAlly = 30_230;

/// The spell power summon `c` has of `owner`'s for spells of the schools in `schoolMask`.
int ownerSpellPower(const Creature c, Character owner, uint schoolMask)
{
    import std.algorithm.comparison : max;
    import dmangos.world.creatures.pet : PetType;

    enum uint physical = 1, fire = 1 << 2, nature = 1 << 3, frost = 1 << 4, shadow = 1 << 5;
    if (owner is null || owner.state is null || !(schoolMask & ~physical))
        return 0;
    float power(uint school) { return owner.spells.spellPower(school); }
    const stats = owner.state.stats;
    if (c.petData !is null && c.petOwner)
    {
        if (c.petData.type == PetType.hunter)
            return cast(int)(stats.rangedAttackPower * 0.1287f);
        if (c.template_.entry == npcWaterElemental || c.template_.entry == npcLastingElemental)
            return cast(int)(power(frost) * 0.4f);
        if (c.template_.entry == npcGhoul)
            return cast(int)(stats.attackPower * 0.1287f);
        return c.petData.type == PetType.summon ? cast(int)(max(0, power(fire), power(shadow)) * 0.15f) : 0;
    }
    static if (isWotlk)
        switch (c.template_.entry)
        {
        case npcWaterElemental: return cast(int)(power(frost) * 0.4f);
        case npcMirrorImage: return cast(int)(power(frost) * 0.33f);
        case npcFireElemental: return cast(int)(power(fire) * 0.5f);
        case npcGargoyle: return cast(int)(stats.attackPower * 0.5f);
        case npcGhoul, npcRisenAlly: return cast(int)(stats.attackPower * 0.1287f);
        default: break;
        }
    return 0;
}

static if (isWotlk):

/// How much more of its Strength and Stamina Death Knight `owner`'s ghoul takes, in percent of each share (Ravenous
/// Dead's second effect), and of the whole stat (Glyph of the Ghoul).
int[2] ghoulBonus(Character owner)
{
    enum uint glyph = 58_686;
    static immutable uint[] ravenousDead = [48_965, 49_571, 49_572];
    int[2] bonus;
    foreach (rank; ravenousDead)
        if (auto talent = owner.state.auras.find(rank))
            bonus[0] = talent.spell.basePoints[1] + 1;
    if (auto aura = owner.state.auras.find(glyph))
        bonus[1] = aura.amount[0];
    return bonus;
}

/// The blows of `owner`'s Shadowfiend at `level`, without its attack power: with 30% of its shadow spell power.
float[2] shadowfiendBlows(Character owner, uint level)
{
    enum uint shadow = 1 << 5;
    const more = owner.spells.spellPower(shadow) * 0.3f;
    return [3 * level + more, 5 * level + more];
}

/// Guardian `g` of `owner`, at `level`: its health, armor, attack power and blows, by what it is.
void scaleGuardian(Creature g, Character owner, uint level)
{
    enum uint nature = 1 << 3, glyphOfFeralSpirit = 63_271;
    enum float fakeStrength = 22, fakeStamina = 25; // (one with no stats of its own)
    const entry = g.template_.entry;
    const own = owner.env.worldData.pets.statsFor(entry, level);
    const stats = owner.state.stats;
    auto v = &g.values;
    float health = own !is null ? own.health : v.maxHealth, strength = own !is null ? own.stats[0] : fakeStrength;
    float low = 0, high = 0, ofOwner = 0; // its blow, and its owner's attack power it has
    const L = cast(float) level;
    switch (entry)
    {
    case npcBloodworm:
        health = 4 * L;
        low = L * 0.75f - 30;
        high = L * 1.25f - 30;
        break;
    case npcTreant:
        if (own is null)
            health = 30 + 30 * L;
        const more = owner.spells.spellPower(nature) * 0.15f;
        low = 2 * L + more;
        high = 3 * L + more;
        break;
    case npcEarthElemental:
        low = L * 0.75f;
        high = L * 1.25f;
        break;
    case npcFireElemental:
        low = 3 * L;
        high = 5 * L;
        break;
    case npcShadowfiend:
        const blows = shadowfiendBlows(owner, level);
        low = blows[0];
        high = blows[1];
        break;
    case npcVenomousSnake:
        low = L / 2 - 25;
        high = L / 2 - 18;
        break;
    case npcViper:
        low = L / 2 - 10;
        high = L / 2;
        break;
    case npcSpiritWolf:
        health = 30 * L + stats.stats[2] * 0.3f * 10;
        low = 3 * L;
        high = 5 * L;
        ofOwner = owner.state.auras.find(glyphOfFeralSpirit) !is null ? 0.61f : 0.31f;
        v.setArmor(cast(uint)(v.armor + stats.resistances[0] * 0.35f));
        break;
    case npcGhoul, npcRisenAlly:
        const bonus = ghoulBonus(owner);
        health += stats.stats[2] * (0.3f * (1 + bonus[0] / 100.0f) + bonus[1] / 100.0f) * 10;
        strength += stats.stats[0] * (0.7f * (1 + bonus[0] / 100.0f) + bonus[1] / 100.0f);
        ofOwner = 0.22f;
        break;
    default:
        if (own is null)
            return; // (its template's, at its level: `CreatureFactory.setLevel`)
        break;
    }
    v.setMaxHealth(cast(uint) health);
    v.setHealth(cast(uint) health);
    if (own !is null && own.mana)
    {
        v.setMaxPower(0, own.mana);
        v.setPower(0, own.mana);
    }
    if (own !is null && own.armor)
        v.setArmor(own.armor);
    const swing = v.mainHandSeconds;
    if (high <= 0) // the blow its class has, without its attack power
    {
        const before = v.attackPower / 14.0f * swing;
        low = v.mainHandBlows[0] - before;
        high = v.mainHandBlows[1] - before;
    }
    const power = 2 * strength - 20 + stats.attackPower * ofOwner, more = power / 14 * swing;
    v.setMainHand(cast(int) power, [(low > 0 ? low : 0) + more, (high > 0 ? high : 0) + more]);
}
