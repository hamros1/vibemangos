/**
 * 3.3.5a's class procs and amounts that the client's data leaves to the server: an aura whose trigger is a placeholder or
 * whose proc does more than cast it (Spell.dbc's tooltips are quoted where they are done). Those that were here before
 * are `dmangos.world.spells.wotlkclassrules`'s; the spells' marks `dmangos.world.spells.wotlkmarks`'s.
 */
module dmangos.world.spells.wotlkclassprocs;

import dmangos.clientversion : isWotlk;
import dmangos.scripting : EntityRef;
import dmangos.world.character : Character;
import dmangos.world.combat.unit : UnitRef;
import dmangos.world.objects.updatefields : shapeshiftFormByte, shapeshiftFormField;
import dmangos.world.spells : SpellInfo;
import dmangos.world.spells.auras : Aura;
import dmangos.world.spells.classspells : CustomValues, ofFamily, SpellFamily;
import dmangos.world.spells.procs : ProcEx;

private enum ulong word2 = 1UL << 32;

/// The spells of `family` with a flag of `mask` are ready again.
private void ready(Character me, SpellFamily family, ulong mask)
{
    me.classRules.hostResetCooldownsOf(EntityRef(me.state.guid), family, mask, 0);
}

/// Acclimation's resistance to each school: "you have a $h% chance to boost your resistance to that type of magic".
private immutable uint[7] acclimations = [0, 50_490, 50_362, 50_488, 50_485, 50_489, 50_486];

/**
 * A proc that casts (`ClassRules.procTrigger`) other than its data says: what it casts into `c`, and whether it does
 * (`casts`). True if `aura` was one of these.
 */
package bool classProc(H, C)(Character me, Aura aura, const ref H hit, ref C c, ref bool casts)
{
    const critical = (hit.procEx & ProcEx.criticalHit) != 0;
    switch (aura.spell.id)
    {
    case 46_951, 46_952, 46_953: // Sword and Board: "refreshing the cooldown of your Shield Slam ability and reducing its
        ready(me, SpellFamily.warrior, 0x200 * word2); // cost" (its buff's, 50227)
        return casts = true;
    case 49_188, 56_822, 59_057: // Rime: "to reset the cooldown on Howling Blast and cause your next ... no runes" (59052)
        ready(me, SpellFamily.deathKnight, 0x2 * word2);
        return casts = true;
    case 53_569, 53_576: // Infusion of Light: "Your Holy Shock critical hits"
        casts = critical;
        return true;
    case 53_583, 53_585: // Guarded by the Light: "to refresh the duration of your Divine Plea when you hit an enemy"
        enum uint divinePlea = 54_428;
        casts = false;
        if (auto plea = me.state.auras.find(divinePlea))
        {
            plea.duration = plea.maxDuration;
            me.state.auras.writeSlot(plea, me.state.values);
        }
        return true;
    case 50_421: // Scent of Blood: "The next successful melee attack will generate 10 runic power", a stack each
        enum uint scentPower = 50_422;
        casts = true;
        c = C(scentPower, me.state.guid);
        spendStack(me, aura);
        return true;
    case 49_200, 50_151, 50_152: // Acclimation
        const school = hit.spell is null ? 0 : hit.spell.casting.school;
        casts = school > 0 && school < acclimations.length;
        if (casts)
            c = C(acclimations[school], me.state.guid);
        return true;
    case 62_600: // Savage Defense: "reducing the damage taken from the next physical attack ... by $62600s1% of your
        enum ubyte bear = 5, direBear = 8; // attack power", in the bear forms
        const form = me.state.values.getByte!(shapeshiftFormField)(shapeshiftFormByte);
        casts = critical && (form == bear || form == direBear);
        if (casts)
            c = C(aura.spell.triggerSpell[0], me.state.guid,
                CustomValues.first(cast(int)(me.state.stats.attackPower * aura.amount[0] / 100)));
        return true;
    case 70_656: // the death knight's set: "Whenever all your runes are on cooldown"
        static if (isWotlk)
            casts = me.state.runes.readyMask() == 0;
        return true;
    case 67_392: // a relic: "Each time you use your Lava Lash ability"
        enum uint lavaLash = 60_103;
        casts = hit.spell !is null && hit.spell.id == lavaLash;
        return true;
    default:
        return false;
    }
}

/// The shaman's two bonuses of Earthfury's tier that 2.4.3's client too gives the Dummy Trigger; true if `aura` was one.
package bool shamanSet(H, C)(Character me, Aura aura, const ref H hit, ref C c, ref bool casts)
{
    enum uint freeShield = 23_551, manaBack = 23_572, lightningShield = 23_552, manaSurge = 23_571, share = 35;
    if (aura.spell.id == freeShield) // "there is a 25% chance the target also receives a free Lightning Shield"
    {
        c.spell = lightningShield;
        casts = true;
    }
    else if (aura.spell.id == manaBack) // "gain Mana equal to 35% of the base cost of the spell"
    {
        casts = hit.spell !is null;
        if (casts)
            c = C(manaSurge, me.state.guid, CustomValues.first(baseCost(me, hit.spell) * share / 100));
    }
    else
        return false;
    return true;
}

/// `spell`'s cost in mana for `me` before anything changes it.
private int baseCost(Character me, const(SpellInfo)* spell)
{
    import dmangos.world.core.defines : Power;
    import dmangos.world.spells.casting : powerCost;

    return powerCost(*spell, me.state.level, me.state.stats.baseMana, me.state.stats.baseHealth,
        me.state.values.maxPower(Power.mana));
}

/// A proc of a dummy aura of these rules (`ClassRules.dummyProc`): true if it was one, and then its charge goes.
package bool classDummyProc(const Aura aura)
{
    enum uint runeStrikeReady = 56_817; // (Rune Strike "can only be used after the Death Knight dodges or parries": once)
    return aura.spell.id == runeStrikeReady;
}

/// Empowered Fire: "each time your Ignite talent causes damage, you have a $h% chance to regain $67545s1% of your base
/// mana": effect `i` of `aura` (its modifier) procced; true if it was that.
package bool empoweredFire(C)(Character me, const Aura aura, size_t i, ref C[] casts)
{
    enum uint regains = 67_545;
    if (!isWotlk || i != 0 || aura.spell.id < 31_656 || aura.spell.id > 31_658)
        return false;
    const spell = me.env.worldData.spells.spell(regains);
    if (spell is null)
        return false;
    casts ~= C(regains, me.state.guid, CustomValues.first(cast(int)(me.state.stats.baseMana * spell.simpleValue(0) / 100)));
    return true;
}

/// Whether `spell` silences or interrupts (Burning Determination: "When Interrupted or Silenced").
package bool silencesOrInterrupts(const(SpellInfo)* spell) pure nothrow @nogc @safe
{
    import dmangos.world.spells.ids : SpellEffect;

    enum uint silenced = 9, interrupted = 26; // (mechanics)
    static bool is_(uint mechanic) { return mechanic == silenced || mechanic == interrupted; }
    if (is_(spell.casting.mechanic))
        return true;
    foreach (i; 0 .. 3)
        if (is_(spell.casting.effectMechanic[i]) || spell.effect[i] == SpellEffect.interruptCast)
            return true;
    return false;
}

/**
 * The amounts of an aura of `spell` about to go on that are of its player's: Vampiric Blood's health ("Temporarily
 * grants the Death Knight $s2% of maximum health"), Owlkin Frenzy's mana ("restore $s3% base mana every $T3 sec").
 */
package void classAmounts(Character me, const(SpellInfo)* spell, ref int[3] values)
{
    enum uint vampiricBlood = 55_233, owlkinFrenzy = 48_391;
    if (spell.id == vampiricBlood)
        values[1] = cast(int)(cast(long) me.state.values.maxHealth * values[1] / 100);
    else if (spell.id == owlkinFrenzy)
        values[2] = cast(int)(cast(long) me.state.stats.baseMana * values[2] / 100);
}

/**
 * The damage of `me`'s strike of no formula in its tooltip, `damage` by its data: Hammer of the Righteous: "causing 4
 * times your main hand damage per second as Holy damage"; Shield of Righteousness: "Holy damage based on your block
 * value plus an additional ...".
 */
package(dmangos.world) int strikeBonus(Character me, const(SpellInfo)* spell, int damage)
{
    enum ulong hammer = 0x4_0000 * word2, shield = 0x10_0000 * word2;
    if (!isWotlk || !ofFamily(spell, SpellFamily.paladin, hammer | shield))
        return damage;
    if (spell.casting.spellFamilyFlags & shield)
        return damage + cast(int) me.state.fighter.shieldBlock;
    const stats = &me.state.stats;
    if (!stats.attackTime[0])
        return damage;
    enum times = 4;
    return cast(int)(times * (stats.damage[0].min + stats.damage[0].max) / 2 / (stats.attackTime[0] / 1000.0f));
}

/**
 * Infusion of Light: "causes your Flash of Light to heal targets with Sacred Shield for an additional $s3% over
 * $66922d": `me`'s `spell` healed `target` for `amount`.
 */
package(dmangos.world) void infusedFlash(Character me, const(SpellInfo)* spell, UnitRef target, uint amount)
{
    import dmangos.world.spells.glyphs : glyph;

    enum uint flashIcon = 242, sacredShield = 53_601, overTime = 66_922, seconds = 12, flashSet = 67_191;
    if (!ofFamily(spell, SpellFamily.paladin, 0x4000_0000) || spell.casting.spellIconId != flashIcon)
        return;
    auto set = target.auraSet;
    if (set is null || set.find(sacredShield) is null)
        return;
    foreach (rank; [53_576u, 53_569])
        if (me.state.auras.find(rank) !is null)
        {
            const talent = me.env.worldData.spells.spell(rank);
            long each = cast(long) amount * talent.simpleValue(2) / 100 / seconds;
            each += each * glyph(me, flashSet) / 100; // (its set's: "increases the healing over time effect ... by $s1%")
            me.classRules.castCustom(overTime, target.combatGuid, CustomValues.first(cast(int) each));
            return;
        }
}

/// Cobra Strikes' buff (53257, "your pet's next 2 special attacks"): a special of `hunter`'s pet spent one.
package(dmangos.world) void spendCobraStrike(Character hunter)
{
    enum uint cobraStrikes = 53_257;
    if (auto buff = hunter.state.auras.find(cobraStrikes))
        spendStack(hunter, buff);
}

/// One stack of `me`'s `aura` goes, the aura with its last.
private void spendStack(Character me, Aura aura)
{
    if (aura.stacks <= 1)
        return me.auras.removeAura(aura);
    --aura.stacks;
    me.state.auras.writeSlot(aura, me.state.values);
}

/// Where a hunter has stood, and for how many of Sniper Training's seconds.
struct Standing
{
    float x = 0, y = 0, z = 0;
    uint seconds;
}

/**
 * Sniper Training's each second: "while standing still for $53302s1 sec, you gain Sniper Training increasing the damage
 * done ... for $64418d". True if `aura` was it.
 */
package bool sniperTraining(Character me, const Aura aura, size_t i, ref Standing standing)
{
    const id = aura.spell.id;
    if (!isWotlk || id < 53_302 || id > 53_304)
        return false;
    const at = me.state.position;
    if (at.x != standing.x || at.y != standing.y || at.z != standing.z)
        standing = Standing(at.x, at.y, at.z, 0);
    else if (++standing.seconds >= aura.amount[i])
        me.classRules.castCustom(64_418 + id - 53_302, me.state.guid);
    return true;
}

/// Burning Determination's spells: a silence, an interrupt, not a fireball.
unittest
{
    import dmangos.world.spells.ids : SpellEffect;

    SpellInfo spell;
    assert(!silencesOrInterrupts(&spell));
    spell.effect[1] = SpellEffect.interruptCast;
    assert(silencesOrInterrupts(&spell));
    spell.effect[1] = SpellEffect.none;
    spell.casting.effectMechanic[0] = 9;
    assert(silencesOrInterrupts(&spell));
}
