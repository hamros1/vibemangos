/**
 * More of what a spell script's calls do to the units of a map (beside `dmangos.world.spells.scriptactions`), the same
 * whichever host runs the script: a player's charm, a unit's level, a summon's following, a player's equipment and a
 * creature's hands, a place kept on an aura, a creature sent home, a corpse marked used, `UNIT_FIELD_FLAGS_2`, aura
 * states, an unseen creature's watch, a creature's threat list.
 */
module dmangos.world.spells.scripthooks;

import dmangos.clientversion : isTbc;
import dmangos.scripting.api : ActionResult, EntityRef, Location, SpellTrait;
import dmangos.world.character : Character;
import dmangos.world.combat.unit : UnitKind;
import dmangos.world.core.defines : equipmentSlotEnd;
import dmangos.world.core.map : Map;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.creatures.guardians : guardianFollowAngle, guardianFollowDistance;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.objects.movement : Position;
import dmangos.world.spells : SpellInfo;
import dmangos.world.spells.aurastate : AuraState, withAuraState;
import dmangos.world.spells.casting : radius;
import dmangos.world.spells.auras : Aura;
import dmangos.world.spells.difficulty : auraIds;
import dmangos.world.spells.scriptactions : auraOf;
import dmangos.world.spells.ids : ImplicitTarget, SpellEffect;
import std.algorithm.searching : canFind;
import std.math : cos, PI, sin, sqrt;
import std.random : uniform01;

/// The creature `player` possesses or charms; nothing if none.
EntityRef charmOf(Map map, EntityRef player)
{
    if (map is null)
        return EntityRef.init;
    auto unit = map.unit(player.guid);
    if (unit.kind != UnitKind.player)
        return EntityRef.init;
    auto c = unit.session.pets.charmed;
    return c is null ? EntityRef.init : EntityRef(c.guid);
}

/// A unit's level; 0 if it is not here.
uint levelOf(Map map, EntityRef who)
{
    auto v = map is null ? null : map.unit(who.guid).fields;
    return v is null ? 0 : v.level;
}

private Creature creatureOf(Map map, EntityRef who)
{
    return map is null || !who.isCreature ? null : map.creatureAt(who.guid);
}

/// A creature's level becomes `level`.
ActionResult setLevel(Map map, EntityRef creature, uint level)
{
    auto c = creatureOf(map, creature);
    if (c is null)
        return ActionResult.notHere;
    if (level == 0 || level > 255)
        return ActionResult.notAllowed;
    c.values.setLevel(level);
    map.flushCreature(c);
    return ActionResult.ok;
}

/// A summoned creature follows its summoner (as a guardian does, at its distance and angle), or stays where it is.
ActionResult followsOwner(Map map, EntityRef creature, bool on)
{
    auto c = creatureOf(map, creature);
    if (c is null || c.ai is null)
        return ActionResult.notHere;
    auto h = c.ai.hostIn();
    const owner = h.hostOwner();
    if (on && !owner)
        return ActionResult.notAllowed;
    h.hostFollow(on ? owner : EntityRef.init, guardianFollowDistance, guardianFollowAngle);
    return ActionResult.ok;
}

/// The item a player wears in equipment slot `slot`; 0 if none, or not a player here.
uint equippedItem(Map map, EntityRef player, ubyte slot)
{
    if (map is null || slot >= equipmentSlotEnd)
        return 0;
    auto unit = map.unit(player.guid);
    if (unit.kind != UnitKind.player || unit.session.state is null)
        return 0;
    auto item = unit.session.state.inventory.equipped(slot);
    return item is null ? 0 : item.entry;
}

private Character playerOf(Map map, EntityRef who)
{
    if (map is null)
        return null;
    auto unit = map.unit(who.guid);
    return unit.kind != UnitKind.player || unit.session.state is null ? null : unit.session;
}

/// A player's stat `which` as it is now (`UNIT_FIELD_STAT0`); 0 if it is not here.
int statOf(Map map, EntityRef player, uint which)
{
    auto p = playerOf(map, player);
    return p is null ? 0 : p.state.values.stat(which);
}

/// A player's rank with `faction` (`ReputationRank`); 0 if it is not here.
ubyte reputationRankOf(Map map, EntityRef player, uint faction)
{
    auto p = playerOf(map, player);
    return p is null ? 0 : p.state.reputationRank(faction);
}

/// A player's standing with `faction` becomes `standing` (counted from zero, neutral's start), unless it is higher.
ActionResult raiseReputation(Map map, EntityRef player, uint faction, int standing)
{
    auto p = playerOf(map, player);
    return p is null ? ActionResult.notHere : p.reputations.raiseTo(faction, standing) ? ActionResult.ok
        : ActionResult.notAllowed;
}

/// A player's `/roll` from `low` to `high`; 0 if it is not here.
uint randomRoll(Map map, EntityRef player, uint low, uint high)
{
    auto p = playerOf(map, player);
    return p is null || low > high ? 0 : p.grouping.roll(low, high);
}

/// What is left of effect `effect` of `who`'s aura of `spell`; 0 if it has none.
int auraAmount(Map map, EntityRef who, uint spell, ubyte effect)
{
    auto aura = auraOf(map, who, spell);
    return aura is null || effect > 2 || !(aura.effects & (1 << effect)) ? 0 : aura.amount[effect];
}

/// A player's block value; 0 if it is not here.
uint blockValue(Map map, EntityRef player)
{
    auto p = playerOf(map, player);
    return p is null ? 0 : p.state.chances.shieldBlock;
}

/// A player's base mana; 0 if it is not here.
uint baseMana(Map map, EntityRef player)
{
    auto p = playerOf(map, player);
    return p is null ? 0 : p.state.stats.baseMana;
}

/// 3.3.5a's Replenishment by a player (`ClassRules.replenish`).
void replenish(Map map, EntityRef player)
{
    if (auto p = playerOf(map, player))
        p.classRules.replenish();
}

/// What `spell` costs a player; 0 if either is not here.
int costOf(Map map, EntityRef player, uint spell)
{
    auto p = playerOf(map, player);
    const known = p is null ? null : p.env.worldData.spells.spell(spell);
    return known is null ? 0 : p.spells.costOf(*known);
}

/// Whether a unit is here and alive.
bool alive(Map map, EntityRef who) { return map !is null && map.unit(who.guid).alive; }

/// A player's melee attack power, its main hand's swing time in milliseconds and average damage; 0 if it is not here.
int attackPower(Map map, EntityRef player)
{
    auto p = playerOf(map, player);
    return p is null ? 0 : p.state.stats.attackPower;
}

/// ditto
uint swingTime(Map map, EntityRef player)
{
    auto p = playerOf(map, player);
    return p is null ? 0 : p.state.stats.attackTime[0];
}

/// ditto
float swingDamage(Map map, EntityRef player)
{
    auto p = playerOf(map, player);
    return p is null ? 0 : (p.state.stats.damage[0].min + p.state.stats.damage[0].max) / 2;
}

/// A player's spell power for `schoolMask`; 0 if it is not here.
int schoolPower(Map map, EntityRef player, uint schoolMask)
{
    auto p = playerOf(map, player);
    return p is null ? 0 : cast(int) p.spells.spellPower(schoolMask);
}

/// A death knight's ready runes, a bit each; 0 if it is not here, or not on 3.3.5a.
uint readyRunes(Map map, EntityRef player)
{
    auto p = playerOf(map, player);
    return p is null ? 0 : p.state.readyRuneMask();
}

/// `player` casts `spell` at `target`, triggered.
ActionResult castBy(Map map, EntityRef player, uint spell, EntityRef target)
{
    import dmangos.world.spells.casting : SpellCastResult;

    auto p = playerOf(map, player);
    return p is null ? ActionResult.notHere : p.classRules.castCustom(spell, target.guid) == SpellCastResult.ok
        ? ActionResult.ok : ActionResult.notAllowed;
}

/// Whether `spell` is of kind `trait` (`SpellContext.spellIs`).
bool hasTrait(const(SpellInfo)* spell, SpellTrait trait) pure nothrow @nogc @safe
{
    import dmangos.world.spells.ids : AuraType;

    enum uint manaPower = 0, silenced = 9, interrupted = 26; // (the last two mechanics)
    if (spell is null)
        return false;
    bool applies(AuraType type) { return spell.casting.applyAuraName[].canFind(type); }
    final switch (trait)
    {
    case SpellTrait.direct:
        return spell.hasEffect(SpellEffect.schoolDamage) || spell.hasEffect(SpellEffect.heal);
    case SpellTrait.atOneEnemy:
        return spell.implicitTargetA[].canFind(ImplicitTarget.enemy);
    case SpellTrait.costs:
        return spell.casting.manaCost || spell.casting.manaCostPercentage;
    case SpellTrait.costsMana:
        return spell.casting.powerType == manaPower;
    case SpellTrait.silences:
        static bool stops(uint mechanic) { return mechanic == silenced || mechanic == interrupted; }
        return stops(spell.casting.mechanic) || spell.casting.effectMechanic[].canFind!stops
            || spell.hasEffect(SpellEffect.interruptCast);
    case SpellTrait.slows:
        return applies(AuraType.modDecreaseSpeed);
    case SpellTrait.roots:
        return applies(AuraType.modRoot);
    case SpellTrait.seal:
        import dmangos.world.spells.classspells : isSeal;
        return isSeal(spell);
    }
}

/// Burning Determination recognizes both interrupt effects and silence mechanics.
unittest
{
    SpellInfo spell;
    assert(!hasTrait(&spell, SpellTrait.silences));
    spell.effect[1] = SpellEffect.interruptCast;
    assert(hasTrait(&spell, SpellTrait.silences));
    spell.effect[1] = SpellEffect.none;
    spell.casting.effectMechanic[0] = 9;
    assert(hasTrait(&spell, SpellTrait.silences));
}

/// Whether `spell` in the world's data is of kind `trait`.
bool spellIs(Map map, uint spell, SpellTrait trait)
{
    return map !is null && map.world !is null && hasTrait(map.world.spellInfo(spell), trait);
}

/// A player's aura of `spell` does not proc for `ms`, and `waiting` says so (`SpellContext.startWait`).
void startWait(Map map, EntityRef player, uint spell, uint ms)
{
    if (auto p = playerOf(map, player))
        p.procs.startWait(spell, ms);
}

/// ditto
bool waiting(Map map, EntityRef player, uint spell)
{
    auto p = playerOf(map, player);
    return p !is null && p.procs.waiting(spell);
}

/// The spell of the last matching aura a player cast on itself.
uint ownAuraOfKind(Map map, EntityRef player, SpellTrait trait)
{
    auto p = playerOf(map, player);
    if (p !is null)
        foreach_reverse (aura; p.state.auras.list)
            if (aura.caster == player.guid && hasTrait(aura.spell, trait))
                return aura.spell.id;
    return 0;
}

private Aura auraBy(Map map, EntityRef who, uint spell, EntityRef by)
{
    auto auras = map is null ? null : map.unit(who.guid).auraSet;
    return auras is null ? null : auras.find(spell, by.guid);
}

/// `by`'s aura of `spell` goes from `who`.
ActionResult removeAuraBy(Map map, EntityRef who, uint spell, EntityRef by)
{
    import dmangos.world.spells.auraapplication : loseAuraOf;

    auto aura = by ? auraBy(map, who, spell, by) : null;
    if (aura is null)
        return ActionResult.notHere;
    loseAuraOf(map, map.unit(who.guid), aura);
    return ActionResult.ok;
}

/// The stacks of `by`'s aura of `spell` on `who`.
uint stacksBy(Map map, EntityRef who, uint spell, EntityRef by)
{
    const aura = by ? auraBy(map, who, spell, by) : null;
    return aura is null ? 0 : aura.stacks;
}

/// `player`'s aura of `spell` lasts its whole time again.
ActionResult refreshAura(Map map, EntityRef player, uint spell)
{
    auto p = playerOf(map, player);
    auto aura = p is null ? null : p.state.auras.find(spell);
    if (aura is null)
        return ActionResult.notHere;
    aura.duration = aura.maxDuration;
    p.state.auras.writeSlot(aura, p.state.values);
    return ActionResult.ok;
}

/// `player`'s own aura of `family` and `familyMask` lasts its spell's longest time.
ActionResult refreshLongest(Map map, EntityRef player, uint family, ulong familyMask)
{
    import dmangos.world.spells.modifiers : SpellModOp;

    auto p = playerOf(map, player);
    if (p is null)
        return ActionResult.notHere;
    foreach (aura; p.state.auras.list)
        if (aura.caster == player.guid && aura.spell.casting.spellFamilyName == family
                && (aura.spell.casting.spellFamilyFlags & familyMask))
            if (const entry = p.env.clientData.spellDurations.lookup(aura.spell.casting.durationIndex))
            {
                aura.duration = aura.maxDuration = p.spells.spellMod(SpellModOp.duration, aura.spell, entry.maximum);
                p.state.auras.writeSlot(aura, p.state.values);
                return ActionResult.ok;
            }
    return ActionResult.failed;
}

/// The highest rank `player` knows of the chain of `firstRank`; 0 if none.
uint highestKnown(Map map, EntityRef player, uint firstRank)
{
    auto p = playerOf(map, player);
    return p is null ? 0 : p.classRules.highestKnown(firstRank);
}

/// Effect `effect`'s amount of `spell`, if `player` knows it.
int knownAmount(Map map, EntityRef player, uint spell, ubyte effect)
{
    auto p = playerOf(map, player);
    const known = p is null || effect > 2 || !p.state.knowsSpell(spell) ? null : p.env.worldData.spells.spell(spell);
    return known is null ? 0 : known.simpleValue(effect);
}

/// Whom `player`'s threat goes to (`SpellEffects.threatRedirect`); nothing: itself.
EntityRef threatAlly(Map map, EntityRef player)
{
    float share;
    auto p = playerOf(map, player);
    return p is null ? EntityRef.init : EntityRef(p.effects.threatRedirect(share));
}

/// What the aura of `spell` by `by` on `who` has still to do over its ticks left.
int periodicLeft(Map map, EntityRef who, uint spell, EntityRef by)
{
    auto auras = map is null ? null : map.unit(who.guid).auraSet;
    if (auras is null)
        return 0;
    foreach (aura; auras.list)
        if (aura.spell.id == spell && aura.caster == by.guid)
            foreach (i; 0 .. 3)
                if ((aura.effects & (1 << i)) && aura.period[i] > 0 && aura.duration > 0)
                    return aura.amount[i] * ((aura.duration + aura.period[i] - 1) / aura.period[i]);
    return 0;
}

/// The ticks of `by`'s auras of `family` and `familyMask` on `who` do `percent` more.
ActionResult strengthenTicks(Map map, EntityRef who, EntityRef by, uint family, ulong familyMask, int percent)
{
    auto auras = map is null ? null : map.unit(who.guid).auraSet;
    if (auras is null)
        return ActionResult.notHere;
    auto done = ActionResult.failed;
    foreach (aura; auras.list)
        if (aura.caster == by.guid && aura.spell.casting.spellFamilyName == family
                && (aura.spell.casting.spellFamilyFlags & familyMask))
            foreach (i; 0 .. 3)
                if ((aura.effects & (1 << i)) && aura.period[i] > 0)
                {
                    aura.amount[i] += cast(int)(cast(long) aura.amount[i] * percent / 100);
                    done = ActionResult.ok;
                }
    return done;
}

/// A player's cooldown of `spell` ends `ms` sooner.
ActionResult shortenCooldown(Map map, EntityRef player, uint spell, uint ms)
{
    auto p = playerOf(map, player);
    if (p is null)
        return ActionResult.notHere;
    const left = p.spells.cooldowns.left(spell);
    if (left <= 0)
        return ActionResult.failed;
    if (left <= ms)
        p.spells.cooldowns.clear(spell);
    else
        p.spells.cooldowns.set(spell, cast(int)(left - ms));
    return ActionResult.ok;
}

/// A creature's skin goes into a player's bags.
ActionResult harvest(Map map, EntityRef player, EntityRef creature)
{
    auto p = playerOf(map, player);
    auto c = creatureOf(map, creature);
    if (p is null || c is null)
        return ActionResult.notHere;
    return p.looting.storeSkin(c.npcTemplate.skinningLootId) ? ActionResult.ok : ActionResult.failed;
}

/// Whether a player may discover a recipe from `spell`; it learns one, if `learn`.
bool discovers(Map map, EntityRef player, uint spell, bool learn)
{
    auto p = playerOf(map, player);
    return p !is null && (learn ? p.enchanting.discover(spell) : p.enchanting.discoverable(spell).length > 0);
}

/// A creature shows `item` in `hand` (0 main, 1 off, 2 ranged).
ActionResult wield(Map map, EntityRef creature, ubyte hand, uint item)
{
    auto c = creatureOf(map, creature);
    if (c is null || c.ai is null)
        return ActionResult.notHere;
    if (hand > 2)
        return ActionResult.notAllowed;
    c.ai.wieldIn(hand, item);
    return ActionResult.ok;
}

/// The aura of `spell` on `who` keeps `at` for its script; `notHere` if there is none.
ActionResult setAuraLocation(Map map, EntityRef who, uint spell, Location at)
{
    auto aura = auraOf(map, who, spell);
    if (aura is null)
        return ActionResult.notHere;
    aura.scriptSpot = [at.x, at.y, at.z];
    aura.hasScriptSpot = true;
    return ActionResult.ok;
}

/// ditto: the place it keeps; false if none.
bool auraLocation(Map map, EntityRef who, uint spell, out Location at)
{
    auto aura = auraOf(map, who, spell);
    if (aura is null || !aura.hasScriptSpot)
        return false;
    at = Location(aura.scriptSpot[0], aura.scriptSpot[1], aura.scriptSpot[2]);
    return true;
}

/// The stacks of `who`'s aura of `spell`, the most of any caster's; 0 if none.
uint auraStacks(Map map, EntityRef who, uint spell)
{
    auto auras = map is null ? null : map.unit(who.guid).auraSet;
    const ids = auraIds(map, spell);
    uint most;
    if (auras !is null)
        foreach (aura; auras.list)
            if ((aura.spell.id == ids[0] || aura.spell.id == ids[1]) && aura.stacks > most)
                most = aura.stacks;
    return most;
}

/// A creature goes home, as its own script sends it (`notAllowed` while it fights).
ActionResult sendHome(Map map, EntityRef creature)
{
    auto c = creatureOf(map, creature);
    if (c is null || c.ai is null)
        return ActionResult.notHere;
    return c.ai.hostIn().hostSendHome(creature);
}

/// A creature, alive or a corpse, is marked used by `spell`, while it is on the map.
ActionResult markUsed(Map map, EntityRef creature, uint spell)
{
    auto c = creatureOf(map, creature);
    if (c is null)
        return ActionResult.notHere;
    if (!c.usedBySpells.canFind(spell))
        c.usedBySpells ~= spell;
    return ActionResult.ok;
}

/// ditto: whether it is.
bool usedBy(Map map, EntityRef creature, uint spell)
{
    auto c = creatureOf(map, creature);
    return c !is null && c.usedBySpells.canFind(spell);
}

/// Sends a unit's changed fields to those who see it (and a player itself).
private void flushUnit(Map map, EntityRef who)
{
    auto unit = map.unit(who.guid);
    if (unit.kind == UnitKind.player)
        unit.session.flushPlayerChanges();
    else if (unit.kind == UnitKind.creature)
        map.flushCreature(unit.creature);
}

/// Sets or clears a unit's `UNIT_FIELD_FLAGS_2` flags; `notAllowed` where the field is not (1.12).
ActionResult unitFlags2(Map map, EntityRef who, uint flags, bool set)
{
    static if (isTbc)
    {
        auto v = map is null ? null : map.unit(who.guid).fields;
        if (v is null)
            return ActionResult.notHere;
        v.setUnitFlags2(flags, set);
        flushUnit(map, who);
        return ActionResult.ok;
    }
    else
        return ActionResult.notAllowed;
}

/// A unit's aura state `state` set or cleared in its field (`UNIT_FIELD_AURASTATE`), as its rules read it.
ActionResult auraState(Map map, EntityRef who, ubyte state, bool on)
{
    if (state == 0 || state > 32)
        return ActionResult.notAllowed;
    auto v = map is null ? null : map.unit(who.guid).fields;
    if (v is null)
        return ActionResult.notHere;
    const before = v.auraStates, after = withAuraState(before, cast(AuraState) state, on);
    if (after != before)
    {
        v.setAuraStates(after);
        flushUnit(map, who);
    }
    return ActionResult.ok;
}

/// An unseen creature looks about it for those it would fight, or no longer.
ActionResult watchUnseen(Map map, EntityRef creature, bool on)
{
    auto c = creatureOf(map, creature);
    if (c is null || c.ai is null)
        return ActionResult.notHere;
    c.ai.watchUnseen = on;
    return ActionResult.ok;
}

/// Those on a creature's threat list, most hated first, as many as `into` holds.
size_t threatListOf(Map map, EntityRef creature, EntityRef[] into)
{
    auto c = creatureOf(map, creature);
    return c is null || c.ai is null ? 0 : c.ai.hostIn().hostThreatList(into);
}

/// `TARGET_LOCATION_CASTER_RANDOM_SIDE`: a spot within the effect's radius of the caster (no member of
/// `ImplicitTarget`, whose members end at 63; the spell's record keeps the number).
enum uint locationCasterRandomSide = 72;

/**
 * Where a cast of `spell` from `from` aimed at a place about its caster falls before its script has a say
 * (`DestinationChosen`): at the caster, in front of it, or a spot within its effect's radius.
 * False if no effect is aimed so.
 */
bool casterDestination(R)(const(SpellInfo)* spell, Position from, const ClientData client, ref R random, out Location at)
{
    foreach (i; 0 .. 3)
    {
        if (spell.effect[i] == SpellEffect.none)
            continue;
        const a = spell.implicitTargetA[i];
        if (a == ImplicitTarget.locationCasterDest)
        {
            at = Location(from.x, from.y, from.z, from.orientation);
            return true;
        }
        if (a == ImplicitTarget.locationCasterFront)
        {
            const r = radius(*spell, i, client);
            at = Location(from.x + r * cos(from.orientation), from.y + r * sin(from.orientation),
                from.z, from.orientation);
            return true;
        }
        if (a == locationCasterRandomSide)
        {
            const r = radius(*spell, i, client) * sqrt(uniform01(random)), angle = uniform01(random) * 2 * PI;
            at = Location(from.x + r * cos(angle), from.y + r * sin(angle), from.z, from.orientation);
            return true;
        }
    }
    return false;
}

/**
 * Where a cast aimed at a place falls, as `spell`'s script has it (`DestinationChosen`): `at`, its destination if it
 * `has` one, else one about its caster at `from` (`casterDestination`), moved by `host`'s `destinationScript`.
 * Whether the script moved it.
 */
bool scriptDestination(R, H)(const(SpellInfo)* spell, ref Position at, bool has, Position from, const ClientData client,
    ref R random, H host)
{
    Location there = Location(at.x, at.y, at.z);
    if (!has && !casterDestination(spell, from, client, random, there))
        return false;
    if (!host.destinationScript(spell, there))
        return false;
    at = Position(there.x, there.y, there.z, from.orientation);
    return true;
}

/// The `SpellHost` calls of this module, for a host with `scriptWorld()`.
mixin template SpellScriptHooks()
{
    static import dmangos.world.spells.scripthooks;

    EntityRef hostCharmOf(EntityRef player) { return dmangos.world.spells.scripthooks.charmOf(scriptWorld(), player); }
    uint hostLevelOfUnit(EntityRef who) { return dmangos.world.spells.scripthooks.levelOf(scriptWorld(), who); }
    ActionResult hostSetLevelOf(EntityRef creature, uint level)
    {
        return dmangos.world.spells.scripthooks.setLevel(scriptWorld(), creature, level);
    }
    ActionResult hostFollowsOwner(EntityRef creature, bool on)
    {
        return dmangos.world.spells.scripthooks.followsOwner(scriptWorld(), creature, on);
    }
    uint hostEquippedItem(EntityRef player, ubyte slot)
    {
        return dmangos.world.spells.scripthooks.equippedItem(scriptWorld(), player, slot);
    }
    ActionResult hostWield(EntityRef creature, ubyte hand, uint item)
    {
        return dmangos.world.spells.scripthooks.wield(scriptWorld(), creature, hand, item);
    }
    ActionResult hostSetAuraLocation(EntityRef who, uint spell, Location at)
    {
        return dmangos.world.spells.scripthooks.setAuraLocation(scriptWorld(), who, spell, at);
    }
    bool hostAuraLocation(EntityRef who, uint spell, out Location at)
    {
        return dmangos.world.spells.scripthooks.auraLocation(scriptWorld(), who, spell, at);
    }
    uint hostAuraStacks(EntityRef who, uint spell)
    {
        return dmangos.world.spells.scripthooks.auraStacks(scriptWorld(), who, spell);
    }
    ActionResult hostSendHomeOf(EntityRef creature) { return dmangos.world.spells.scripthooks.sendHome(scriptWorld(), creature); }
    ActionResult hostMarkUsed(EntityRef creature, uint spell)
    {
        return dmangos.world.spells.scripthooks.markUsed(scriptWorld(), creature, spell);
    }
    bool hostUsedBy(EntityRef creature, uint spell) { return dmangos.world.spells.scripthooks.usedBy(scriptWorld(), creature, spell); }
    ActionResult hostUnitFlags2Of(EntityRef who, uint flags, bool set)
    {
        return dmangos.world.spells.scripthooks.unitFlags2(scriptWorld(), who, flags, set);
    }
    ActionResult hostAuraStateOf(EntityRef who, ubyte state, bool on)
    {
        return dmangos.world.spells.scripthooks.auraState(scriptWorld(), who, state, on);
    }
    ActionResult hostWatchUnseen(EntityRef creature, bool on)
    {
        return dmangos.world.spells.scripthooks.watchUnseen(scriptWorld(), creature, on);
    }
    bool hostHeroicMap()
    {
        auto map = scriptWorld();
        return map !is null && map.heroic;
    }
    import dmangos.scripting.api : Stat;

    int hostStat(EntityRef player, Stat stat)
    {
        return dmangos.world.spells.scripthooks.statOf(scriptWorld(), player, stat);
    }
    ubyte hostReputationRank(EntityRef player, uint faction)
    {
        return dmangos.world.spells.scripthooks.reputationRankOf(scriptWorld(), player, faction);
    }
    ActionResult hostRaiseReputation(EntityRef player, uint faction, int standing)
    {
        return dmangos.world.spells.scripthooks.raiseReputation(scriptWorld(), player, faction, standing);
    }
    uint hostRandomRoll(EntityRef player, uint low, uint high)
    {
        return dmangos.world.spells.scripthooks.randomRoll(scriptWorld(), player, low, high);
    }
    int hostAuraAmount(EntityRef who, uint spell, ubyte effect)
    {
        return dmangos.world.spells.scripthooks.auraAmount(scriptWorld(), who, spell, effect);
    }
    int hostCostOf(EntityRef player, uint spell)
    {
        return dmangos.world.spells.scripthooks.costOf(scriptWorld(), player, spell);
    }
    uint hostBlockValue(EntityRef player)
    {
        return dmangos.world.spells.scripthooks.blockValue(scriptWorld(), player);
    }
    uint hostBaseMana(EntityRef player) { return dmangos.world.spells.scripthooks.baseMana(scriptWorld(), player); }
    void hostReplenish(EntityRef player) { dmangos.world.spells.scripthooks.replenish(scriptWorld(), player); }
    int hostPeriodicLeft(EntityRef who, uint spell, EntityRef by)
    {
        return dmangos.world.spells.scripthooks.periodicLeft(scriptWorld(), who, spell, by);
    }
    ActionResult hostStrengthenTicks(EntityRef who, EntityRef by, uint family, ulong familyMask, int percent)
    {
        return dmangos.world.spells.scripthooks.strengthenTicks(scriptWorld(), who, by, family, familyMask, percent);
    }
    ActionResult hostShortenCooldown(EntityRef player, uint spell, uint ms)
    {
        return dmangos.world.spells.scripthooks.shortenCooldown(scriptWorld(), player, spell, ms);
    }
    ActionResult hostHarvest(EntityRef player, EntityRef creature)
    {
        return dmangos.world.spells.scripthooks.harvest(scriptWorld(), player, creature);
    }
    bool hostDiscovers(EntityRef player, bool learn)
    {
        return dmangos.world.spells.scripthooks.discovers(scriptWorld(), player, hostSpellId(), learn);
    }
    size_t hostThreatListOf(EntityRef creature, EntityRef[] into)
    {
        return dmangos.world.spells.scripthooks.threatListOf(scriptWorld(), creature, into);
    }
    import dmangos.scripting.api : SpellTrait;

    ActionResult hostCastBy(EntityRef player, uint spell, EntityRef target)
    {
        return dmangos.world.spells.scripthooks.castBy(scriptWorld(), player, spell, target);
    }
    bool hostSpellIs(uint spell, SpellTrait trait)
    {
        return dmangos.world.spells.scripthooks.spellIs(scriptWorld(), spell, trait);
    }
    void hostStartWait(EntityRef player, uint spell, uint ms)
    {
        dmangos.world.spells.scripthooks.startWait(scriptWorld(), player, spell, ms);
    }
    bool hostWaiting(EntityRef player, uint spell)
    {
        return dmangos.world.spells.scripthooks.waiting(scriptWorld(), player, spell);
    }
    bool hostAlive(EntityRef who) { return dmangos.world.spells.scripthooks.alive(scriptWorld(), who); }
    int hostAttackPower(EntityRef player)
    {
        return dmangos.world.spells.scripthooks.attackPower(scriptWorld(), player);
    }
    uint hostSwingTime(EntityRef player) { return dmangos.world.spells.scripthooks.swingTime(scriptWorld(), player); }
    float hostSwingDamage(EntityRef player)
    {
        return dmangos.world.spells.scripthooks.swingDamage(scriptWorld(), player);
    }
    int hostSchoolPower(EntityRef player, uint schoolMask)
    {
        return dmangos.world.spells.scripthooks.schoolPower(scriptWorld(), player, schoolMask);
    }
    uint hostReadyRunes(EntityRef player) { return dmangos.world.spells.scripthooks.readyRunes(scriptWorld(), player); }
    uint hostOwnAuraOfKind(EntityRef player, SpellTrait trait)
    {
        return dmangos.world.spells.scripthooks.ownAuraOfKind(scriptWorld(), player, trait);
    }
    ActionResult hostRemoveAuraBy(EntityRef who, uint spell, EntityRef by)
    {
        return dmangos.world.spells.scripthooks.removeAuraBy(scriptWorld(), who, spell, by);
    }
    uint hostStacksBy(EntityRef who, uint spell, EntityRef by)
    {
        return dmangos.world.spells.scripthooks.stacksBy(scriptWorld(), who, spell, by);
    }
    ActionResult hostRefreshAura(EntityRef player, uint spell)
    {
        return dmangos.world.spells.scripthooks.refreshAura(scriptWorld(), player, spell);
    }
    ActionResult hostRefreshLongest(EntityRef player, uint family, ulong familyMask)
    {
        return dmangos.world.spells.scripthooks.refreshLongest(scriptWorld(), player, family, familyMask);
    }
    uint hostHighestKnown(EntityRef player, uint firstRank)
    {
        return dmangos.world.spells.scripthooks.highestKnown(scriptWorld(), player, firstRank);
    }
    int hostKnownAmount(EntityRef player, uint spell, ubyte effect)
    {
        return dmangos.world.spells.scripthooks.knownAmount(scriptWorld(), player, spell, effect);
    }
    EntityRef hostThreatAlly(EntityRef player)
    {
        return dmangos.world.spells.scripthooks.threatAlly(scriptWorld(), player);
    }
}
