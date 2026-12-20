/**
 * The effect stage of the spell pipeline (docs/SPELLS.md): what each spell effect does to a target it reached,
 * whoever cast it, through one `final switch` over `SpellEffect`.
 *
 * Every effect is decided here: done for every caster, done only for a player's cast (what needs its inventory,
 * spellbook, client or pet: `doneByCreatures` lists the others), or not done by any yet (logged once each). Where
 * the caster's kind still matters, the case says so (`caster.character`: a player's; `caster.ai`: a creature's,
 * a pet's or a totem's).
 */
module dmangos.world.spells.effects;

import std.typecons : Flag, No, Yes;

import dmangos.world.creatures.petrules : petDummy, petThreat;
import dmangos.world.spells.glyphs : glyphOfVigilance;
import dmangos.world.spells.wotlklanded : glyphedAway, injected, stoppedByImmunity, taunted, thrownBack;
import dmangos.world.spells.wotlktotems : healingStreamTick; // (3.3.5a's Healing Stream Totem)
import dmangos.world.spells.caster : Caster;
import dmangos.world.combat : MeleeDamage;
import dmangos.world.objects.movement : Position;
import dmangos.world.spells.casting : SpellMissInfo, SpellTargets, TargetResult;
import dmangos.world.core.map : Map;
import dmangos.world.data.worlddata : SpellTarget;
import dmangos.world.spells.ids;
import dmangos.world.spells : SpellInfo;
import dmangos.rules : rules;
import dmangos.world.combat.unit : UnitKind, UnitRef;
import dmangos.clientversion : byVersion, isWotlk;
import dmangos.world.character : Character, tellDrunkenState;
import dmangos.world.social.dungeonfinder : dungeonFinderSpell;
import dmangos.world.spells.classspells : ClassRules, CustomValues;

/// A chance below 100 consumes one roll, regardless of how many targets the effect reaches.
package(dmangos.world) bool rollEffectChance(ref imported!"std.random".Random rng, ubyte percent)
{
    import std.random : uniform;
    return percent >= 100 || uniform(0u, 100u, rng) < percent;
}

/// A cast whose effects are being done: what the effects need of it beyond the spell.
struct SpellCast
{
    const(SpellInfo)* spell;
    SpellTargets targets;
    int timer;            /// milliseconds until it goes
    uint castItemEntry;   /// the item it is cast from: no power, the item's cooldown
    bool triggered;
    bool active;
    ubyte persistentDone; /// effects done once a cast, not once a target (a persistent area, a summon)
    ulong castItemGuid;   /// ... that very item, whose charges it takes (`dmangos.world.character.itemuse`)
    int castTime;         /// its whole cast time (pushback adds back at most up to it); last: built by position
    CustomValues custom; /// its own effect amounts (`castCustom`)
    /// Each target's aura effects (bits): each target's aura has only those at it (CMaNGOS's holder per
    /// target), so Arcane Missiles' trigger stays on the caster and its dummy on the enemy.
    ubyte[ulong] auraEffects;
    /// A creature's weapon spell: the melee roll against each target (its hit roll).
    MeleeDamage[ulong] weaponRolls;
    bool playerHandoff; /// the cast followed its player target across nodes
    Position gameObjectOrigin; /// where the caster completed a spell with a named game-object effect
    uint[3] areaTargets; /// each effect's targets hit (here and elsewhere): 3.3.5a's area damage cap (`areaCapFactor`)
    ubyte requestNumber; /// Wrath's client cast number, kept until the cast finishes or is interrupted.
    bool[ulong] blockedTaunts; /// one decision for both the aura and attack-me effects on each creature
    uint soulShardsSpent; /// paid by this cast, to attach to the demon it summons

    /// Marks effect `i` done for this cast, and whether this call did (the first target's): a second call is false.
    bool tryMarkEffectDone(size_t i)
    {
        if (persistentDone & (1 << i))
            return false;
        persistentDone |= cast(ubyte)(1 << i);
        return true;
    }
}

/// A player's active cast or missile state as passed to another node. Keep the serialized fields in order.
package(dmangos.world.spells) struct CastHandoff
{
    uint spell, mapId, instance;
    SpellTargets targets;
    int remaining, total;
    uint itemEntry;
    ulong itemGuid;
    int[3] values;
    ubyte which;
    bool alwaysHits, triggered, playerHandoff;
    uint triggeredBy, pushbacks;
}

package(dmangos.world.spells) struct GlobalCooldownHandoff
{
    uint category;
    int remaining;
}

package(dmangos.world.spells) struct AuraIdentity
{
    uint spell;
    ulong caster;
}

package(dmangos.world.spells) struct MissileHandoff
{
    static struct AuraMask
    {
        ulong target;
        ubyte mask;
    }

    CastHandoff cast_;
    uint deadline, bounce;
    ulong target;
    ubyte effect, persistentDone;
    Position gameObjectOrigin;
    AuraMask[] auraEffects;
}

package(dmangos.world.spells) struct FlightHandoff
{
    static struct Spend
    {
        uint spell;
        bool triggered;
        AuraIdentity[] auras;
    }

    static struct Used
    {
        uint forSpell;
        AuraIdentity aura;
    }

    uint mapId, instance;
    MissileHandoff[] hits;
    Spend[] spends;
    Used[] used;
}

/**
 * A trigger effect: its spell, cast by the caster as triggered: a player's at what its cast was at; a creature's at
 * its target, or a missile's (3.3.5a's `SPELL_EFFECT_TRIGGER_MISSILE`, a siege vehicle's shot) at the spot it was
 * aimed at. (The missile's flight is not waited for: its spell is there at once.)
 */
private void triggerEffect(ref Caster caster, Character p, const(SpellInfo)* spell, size_t i, ulong target,
    const ref SpellTargets targets)
{
    import dmangos.world.spells.casting : TargetFlags;

    const triggered = caster.lore.worldData.spells.spell(spell.triggerSpell[i]);
    if (triggered is null)
        return;
    if (p !is null)
        p.spells.castTriggeredBy(spell, triggered, targets);
    else
    {
        if (spell.effect[i] == SpellEffect.triggerMissile)
        {
            if (targets.mask & TargetFlags.destLocation)
                return caster.castTriggeredAt(triggered, Position(targets.dest[0], targets.dest[1], targets.dest[2]));
            static if (isWotlk)
                if (spell.implicitTargetA[i] == ImplicitTarget.locationUnitPosition
                    || spell.implicitTargetA[i] == ImplicitTarget.locationCasterTargetPosition)
                    if (const aimed = caster.map.unit(target))
                        return caster.castTriggeredAt(triggered, aimed.position);
        }
        caster.castTriggered(triggered, target);
    }
}

/// A player's `SPELL_EFFECT_SUMMON_PET`: its pet; or, on 3.3.5a, several guardians at once (Feral Spirit's wolves, Force
/// of Nature's treants).
private void playerPets(Character p, const(SpellInfo)* spell, size_t i, int value, ref SpellCast c)
{
    if (isWotlk && value > 1)
        p.guardians.summonGuardianEffect(spell, i, value, c.targets, triggered: true, castItemEntry: 0, summonOne: false);
    else
        p.pets.summonEffect(spell, i, c.soulShardsSpent);
}

/// A player's `SPELL_EFFECT_SUMMON_WILD`: creatures of its entry, at the destination or near the caster.
private void playerWildSummons(ref Caster caster, Character p, const(SpellInfo)* spell, size_t i, int value,
    ref SpellCast c)
{
    import dmangos.world.creatures.creature : Creature, TempSpawnType;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.spells.casting : duration, TargetFlags;
    import dmangos.world.spells.spawning : summonCount;

    const entry = cast(uint) spell.miscValue[i];
    if (!entry || mirrorImages(p, spell, i, value, c))
        return;
    const ms = p.spells.modDuration(spell, duration(*spell, caster.lore.clientData, caster.level));
    const count = summonCount(value);
    Creature[] made;
    foreach (n; 0 .. count)
    {
        Position at; // all zeros: near the caster
        if ((c.targets.mask & TargetFlags.destLocation) && n == 0)
            at = Position(c.targets.dest[0], c.targets.dest[1], c.targets.dest[2], caster.position.orientation);
        if (auto one = caster.lore.summonCreature(caster.map, entry, at, ms > 0 ? TempSpawnType.timedOrDead
                : TempSpawnType.dead, ms > 0 ? ms : 0, caster.guid))
            made ~= one;
    }
    toldOfSummons(p, spell, made, value);
}

private void summonSpellEffect(ref Caster caster, const(SpellInfo)* spell, size_t i, int value, ref SpellCast c)
{
    import dmangos.world.spells.spawning : summonWildObject;

    if (!c.tryMarkEffectDone(i))
        return;
    auto p = caster.character;
    const effect = spell.effect[i];
    if (effect == SpellEffect.summonObjectWild)
        summonWildObject(caster, spell, i, c.targets);
    else if (p is null)
        caster.creature.ai.summonBySpell(spell, i, value, c.targets);
    else if (caster.lore.scripts.rule(spell.id).summonsWildCreature)
        playerWildSummons(caster, p, spell, i, 1, c); // (its script has the rider mount)
    else if (effect == SpellEffect.summonWild)
        playerWildSummons(caster, p, spell, i, value, c);
    else
        toldOfSummons(p, spell, p.guardians.summonGuardianEffect(spell, i, value, c.targets, c.triggered,
            c.castItemEntry, effect == SpellEffect.summon), value);
}

/// Player `p`'s spell's script hears of each creature it summoned (`SummonMade`: a coaxed marmot, a land mine); `p` rides
/// the vehicle it summoned, where its `value` says how (`rideSummoned`).
private void toldOfSummons(C)(Character p, const(SpellInfo)* spell, C[] made, int value)
{
    import dmangos.scripting.api : EntityRef, SummonMade;

    foreach (one; made)
        if (one.alive)
            p.scriptHooks.spellEvent(spell, SummonMade(EntityRef(p.state.guid), EntityRef(one.guid)));
    rideSummoned(p, spell, value, made);
}

/**
 * Player `p` rides the vehicle `made` its summon brought, where the summon's `value` names the spell it is ridden with
 * (3.3.5a: a proto-drake's, King Jokkum's: TrinityCore's `SUMMON_CATEGORY_VEHICLE`); a spell with
 * a script sees to that itself.
 */
private void rideSummoned(C)(Character p, const(SpellInfo)* summoning, int value, C[] made)
{
    import dmangos.world.vehicles.vehicle : ridesVehicle;
    import std.algorithm.searching : canFind;

    if (value <= 0 || made.length == 0 || !made[0].vehicleId || p.scripting.spellScript(summoning.id))
        return;
    const ride = p.env.worldData.spells.spell(cast(uint) value);
    if (ride !is null && ride.casting.applyAuraName[].canFind(AuraType.controlVehicle)
        && made[0].alive && !ridesVehicle(p, made[0].guid))
        p.spells.castTriggeredAt(ride.id, made[0].guid);
}

/// Player `p`'s dummy or script effect: a Forever realm's (Lacerate), its class rules', its script's. Whether one did it.
private bool playerDummy(Character p, const(SpellInfo)* spell, size_t i, ulong target, int value, uint castItem,
    bool triggered)
{
    import dmangos.world.spells.foreverhooks : foreverDummy;

    return foreverDummy(p, spell, i, target, value) || p.classRules.dummyEffect(spell, i, target, value, castItem)
        || p.scriptHooks.spellEffect(spell, i, target, value, triggered);
}

/// Player `p`'s teleport, unless its spell's script has another way for it (a Scroll of Recall gone astray).
private void playerTeleport(Character p, const(SpellInfo)* spell, size_t i, ref SpellCast c)
{
    if (!p.scriptHooks.spellEffect(spell, i, p.state.guid, 0, c.triggered))
        p.spells.teleportUnits(spell, i, c);
}

/// Player `p`'s totem: and a Forever realm's Earthbound as it comes.
private void playerTotem(Character p, const(SpellInfo)* spell, size_t i, int value)
{
    import dmangos.world.spells.foreverhooks : foreverTotemDown;

    p.pets.summonTotem(spell, i, value);
    foreverTotemDown(p, spell);
}

/// The effects no caster's cast does yet (some, such as skills and proficiencies, are done when a spell is learned).
private enum SpellEffect[] notDoneByAny = [SpellEffect.portalTeleport, SpellEffect.environmentalDamage,
    SpellEffect.bind, SpellEffect.ritualBase, SpellEffect.ritualSpecialize,
    SpellEffect.ritualActivatePortal, SpellEffect.dodge, SpellEffect.evade, SpellEffect.parry, SpellEffect.block,
    SpellEffect.weapon, SpellEffect.defense, SpellEffect.summonChangeItem,
    SpellEffect.spellDefense, SpellEffect.language,
    SpellEffect.addHonor, SpellEffect.tradeSkill, SpellEffect.stealth,
    SpellEffect.forceCriticalHit, SpellEffect.guaranteeHit, SpellEffect.proficiency, SpellEffect.healthFunnel,
    SpellEffect.powerFunnel, SpellEffect.pull, SpellEffect.healMechanical, SpellEffect.createHouse,
    SpellEffect.bindSight, SpellEffect.threatAll, SpellEffect.enchantHeldItem,
    SpellEffect.summonPhantasm,
    SpellEffect.spiritHeal, SpellEffect.skill, SpellEffect.teleportGraveyard, SpellEffect.n122,
    // 2.4.3's not done yet
    SpellEffect.playSound, SpellEffect.playMusic,
    SpellEffect.callPet, SpellEffect.clearQuest,
    SpellEffect.knockbackFromPosition, SpellEffect.n148,
    SpellEffect.chargeDest, SpellEffect.n150, SpellEffect.summonRafFriend, SpellEffect.createPet,
    // 3.3.5a's not done yet
    SpellEffect.discoverTaxi,
    SpellEffect.allowRenamePet, SpellEffect.forceCast2,
    SpellEffect.n163, SpellEffect.removeAura,
    SpellEffect.untrainTalents, SpellEffect.forceDeselect];

/**
 * The hit roll of `caster`'s `spell` at `target` (`rollSpellHit`): only an enemy is rolled against, a friend (a heal,
 * a buff) never missed; the caster's hit (`MOD_SPELL_HIT_CHANCE`, its modifiers) and the target's resistance as the
 * caster's spells meet it count.
 */
SpellMissInfo rollHit(ref Caster caster, const(SpellInfo)* spell, UnitRef target)
{
    import dmangos.world.spells.casting : rollSpellHit;

    if (!target || !target.alive || !caster.hostileTo(target))
        return SpellMissInfo.none;
    static if (rules.npcTauntDiminishes)
        if (target.kind == UnitKind.creature && target.creature.resistsRepeatedTaunts() && onlyTauntEffects(*spell))
            return SpellMissInfo.immune;
    const school = spell.casting.school;
    const miss = rollSpellHit(caster.fighter, target.fighter, *spell, caster.targetResistance(target.resistance(school),
        school), caster.hitBonus(spell), caster.map.random);
    // `SPELL_AURA_IGNORE_COMBAT_RESULT` of a dodge (its misc 2: Surprise Attacks, "Your finishing moves can no longer
    // be dodged"): a finisher's dodge lands.
    import dmangos.world.spells.combopoints : ComboPoints;

    if (miss == SpellMissInfo.dodge && ComboPoints.usedBy(*spell))
        if (auto own = caster.unit.auraSet)
            foreach (aura; own.list)
                foreach (k; 0 .. 3)
                    if ((aura.effects & (1 << k)) && aura.type(k) == AuraType.ignoreCombatResult && aura.misc(k) == 2)
                        return SpellMissInfo.none;
    return miss;
}

private bool tauntAura(const ref SpellInfo spell, size_t i)
{
    return spell.effect[i] == SpellEffect.applyAura && spell.casting.applyAuraName[i] == AuraType.modTaunt;
}

private bool onlyTauntEffects(const ref SpellInfo spell)
{
    bool aura;
    foreach (i, effect; spell.effect)
        if (tauntAura(spell, i))
            aura = true;
        else if (effect != SpellEffect.none && effect != SpellEffect.attackMe)
            return false;
    return aura;
}

private bool tauntEffectBlocked(ref Caster caster, UnitRef target, const ref SpellInfo spell, size_t i, ref SpellCast c)
{
    import dmangos.protocol.spell : spellMissLog;

    if (target.kind != UnitKind.creature || !target.creature.diminishesTaunts())
        return false;
    if (!tauntAura(spell, i))
    {
        import std.algorithm.searching : any;

        if (spell.effect[i] != SpellEffect.attackMe || ![0u, 1, 2].any!(j => tauntAura(spell, j)))
            return false;
    }
    if (!caster.hostileTo(target))
        return false;
    if (const blocked = target.combatGuid in c.blockedTaunts)
        return *blocked;
    const blocked = target.creature.resistsRepeatedTaunts();
    c.blockedTaunts[target.combatGuid] = blocked;
    if (blocked)
    {
        const miss = spellMissLog(spell.id, caster.guid, target.combatGuid, SpellMissInfo.immune);
        if (auto player = caster.character)
            caster.map.sendToWatchers(player, miss, Yes.includeSelf);
        else
            caster.map.sendToObservers(caster.guid, miss);
    }
    return blocked;
}

private bool preventsEffect(ref Caster caster, const(SpellInfo)* spell, size_t i, UnitRef target, ref SpellCast c)
{
    if (!target)
        return false;
    static if (rules.npcTauntDiminishes)
        if (tauntEffectBlocked(caster, target, *spell, i, c))
            return true;
    const immune = target.fighter.immune;
    if (!immune.any || spell.ignoresImmunities
        || !immune.toEffect(spell.effect[i], spell.casting.effectMechanic[i], spell.casting.applyAuraName[i]))
        return false;
    stoppedByImmunity(caster.character, spell, i, target);
    return true;
}

/**
 * 3.3.5a: `spell` (cast by `player`, or null: creature `caster`) landed on the targets of `results` it did not miss: each
 * counts for the caster's criteria of casting it at a target and a player's of being its target (TrinityCore's
 * `CAST_SPELL2` and `BE_SPELL_TARGET`, as a spell hits a unit, the caster itself too).
 */
void countLanded(Map map, const(SpellInfo)* spell, const(TargetResult)[] results, Character player)
{
    // (no `UnitRef.init` default: that would need the unit's size while the modules that import each other are read)
    countLanded(map, spell, results, player, UnitRef.init);
}

/// ditto
void countLanded(Map map, const(SpellInfo)* spell, const(TargetResult)[] results, Character player, UnitRef caster)
{
    import dmangos.world.character.achievements : CountedOn, CriteriaType;

    static if (isWotlk)
    {
        ulong credited; // (a dungeon's last encounter credited by the spell: once a cast)
        foreach (r; results)
            if (r.miss == SpellMissInfo.none)
            {
                auto target = map.unit(r.guid);
                if (player !is null)
                    player.state.countAchievement(CriteriaType.castSpell2, spell.id, 1, CountedOn(target));
                if (target && target.kind == UnitKind.player)
                {
                    target.session.state.countAchievement(CriteriaType.beSpellTarget, spell.id, 1,
                        CountedOn(player is null ? caster : player.unit));
                    credited = credited ? credited : r.guid;
                }
            }
        if (credited && map.world !is null)
            dungeonFinderSpell(map.world, map, spell.id, credited);
    }
}

/// What a creature's cast does of what a player's does (the rest of the effects a player's does are its own yet).
private enum creatureEnemyAreas = byVersion!(false, true, true);

private enum SpellEffect[] creaturesDo = [SpellEffect.none, SpellEffect.schoolDamage,
    SpellEffect.weaponDamageNoschool, SpellEffect.weaponPercentDamage, SpellEffect.weaponDamage,
    SpellEffect.normalizedWeaponDmg, SpellEffect.applyAura, SpellEffect.applyAreaAuraParty,
    SpellEffect.applyAreaAuraPet, SpellEffect.threat, SpellEffect.heal, SpellEffect.triggerSpell, SpellEffect.dummy,
    SpellEffect.scriptEffect, SpellEffect.interruptCast, SpellEffect.sendEvent, SpellEffect.summon,
    SpellEffect.summonWild, SpellEffect.summonGuardian, SpellEffect.knockBack, SpellEffect.pullTowards, SpellEffect.healthLeech,
    SpellEffect.powerDrain, SpellEffect.powerBurn, SpellEffect.durabilityDamage, SpellEffect.durabilityDamagePct,
    SpellEffect.reputation, SpellEffect.teleportUnits, SpellEffect.teleportUnitsFaceCaster, SpellEffect.instantKill,
    SpellEffect.energize,
    SpellEffect.healMaxHealth, SpellEffect.summonObjectWild, SpellEffect.transDoor, SpellEffect.summonPet,
    SpellEffect.learnSpell, SpellEffect.createItem, SpellEffect.addComboPoints, SpellEffect.spawn, SpellEffect.detect,
    SpellEffect.attackMe, SpellEffect.attack, SpellEffect.persistentAreaAura, SpellEffect.dispel, SpellEffect.dispelMechanic,
    SpellEffect.charge, SpellEffect.leap, SpellEffect.addExtraAttacks, SpellEffect.summonTotem, SpellEffect.summonTotemSlot1,
    SpellEffect.summonTotemSlot2, SpellEffect.summonTotemSlot3, SpellEffect.summonTotemSlot4, SpellEffect.dualWield,
    // What CMaNGOS does for a creature's cast: nothing for a temporary enchantment, a lock, a skill step or Portal
    // (a player's, an item's, unused); the rest as for a player's.
    SpellEffect.enchantItemTemporary, SpellEffect.openLock, SpellEffect.openLockItem, SpellEffect.skillStep,
    SpellEffect.portal, SpellEffect.questComplete, SpellEffect.resurrect, SpellEffect.resurrectNew,
    SpellEffect.sanctuary, SpellEffect.summonObjectSlot1, SpellEffect.summonObjectSlot2, SpellEffect.summonObjectSlot3,
    SpellEffect.summonObjectSlot4, SpellEffect.inebriate, SpellEffect.sendTaxi, SpellEffect.summonDemon,
    // A missile's spell at its destination (the Headless Horseman's Summon Pumpkin Missile); 2.4.3's heal of a
    // percent of the target's health (the Head of the Horseman's Heal Body)
    SpellEffect.triggerMissile, SpellEffect.healPct,
    SpellEffect.killCreditGroup, // a quest's credit, given by the creature it was about
    SpellEffect.unlearnSpecialization,
    // 3.3.5a's
    SpellEffect.killCredit, SpellEffect.applyAreaAuraRaid, SpellEffect.createItem2, SpellEffect.applyAreaAuraOwner]
    ~ (creatureEnemyAreas ? [SpellEffect.applyAreaAuraEnemy] : [])
    ~ (isWotlk ? [SpellEffect.jump, SpellEffect.forceCast, SpellEffect.gameObjectDamage,
        SpellEffect.gameObjectRepair, SpellEffect.gameObjectSetDestructionState] : []);

/// What a player's cast does not do yet, though a creature's does (a skill step comes with the learning of a spell).
private enum SpellEffect[] notDoneByPlayers = [SpellEffect.skillStep]
    ~ (creatureEnemyAreas ? [SpellEffect.applyAreaAuraEnemy] : []);

/// Whether a cast of `kind` does `effect` (the NPC sweep names what is not done by this).
bool doneBy(UnitKind kind, const ref SpellInfo spell, size_t i) pure nothrow @nogc @safe
{
    import dmangos.world.spells.scripttargets : namedGameObjectShape;

    const effect = spell.effect[i];
    if (effect == SpellEffect.activateObject)
        return kind != UnitKind.none && namedGameObjectShape(spell, i) != ImplicitTarget.none;
    if (effect == SpellEffect.applyAreaAuraFriend)
        return isWotlk && kind != UnitKind.none && spell.implicitTargetA[i] == ImplicitTarget.caster
            && spell.casting.implicitTargetB[i] == ImplicitTarget.none;
    if (effect > SpellEffect.max || undoneByAny[effect] || (!isWotlk && effect == SpellEffect.pullTowardsDest))
        return false;
    final switch (kind)
    {
    case UnitKind.none: return false;
    case UnitKind.player: return !undoneByPlayers[effect];
    case UnitKind.creature: return doneByCreatures[effect];
    }
}

/// The two lists as tables by effect, made at compile time.
private immutable bool[SpellEffect.max + 1] undoneByAny = table(notDoneByAny), doneByCreatures = table(creaturesDo),
    undoneByPlayers = table(notDoneByPlayers);

private bool[SpellEffect.max + 1] table(const SpellEffect[] effects) pure nothrow @safe
{
    bool[SpellEffect.max + 1] t;
    foreach (e; effects)
        t[e] = true;
    return t;
}

/// An effect a cast of `caster`'s kind does not do yet: said once per effect and kind.
private void notDone(ref Caster caster, const(SpellInfo)* spell, size_t i)
{
    import dmangos.log : info;

    static bool[SpellEffect][UnitKind.max + 1] told;
    const effect = spell.effect[i];
    if (effect in told[caster.kind])
        return;
    told[caster.kind][effect] = true;
    info!"spell effect %s (%s, of spell %s) is not done by a %s's cast yet"(effect, cast(uint) effect, spell.id,
        caster.kind == UnitKind.player ? "player" : "creature");
}


/// `SPELL_EFFECT_TELEPORT_UNITS` at a creature: to the spell's own place (`spell_target_position`) on its map, at once
/// (Kil'jaeden's Kalecgos landing: Teleport and Transform); none, or another map's, leaves it.
private void teleportCreature(Map map, ulong target, const(SpellTarget)* to)
{
    import dmangos.protocol.movement : monsterStop;
    import dmangos.world.creatures.motion : stopMoving;

    auto creature = map.creatureAt(target);
    if (to is null || to.map != map.id || creature is null)
        return;
    stopMoving(creature, map);
    creature.movement.position = to.at;
    map.sendToObservers(creature.guid, monsterStop(creature.guid, creature.position, creature.spline.id));
    map.objectRelocated(creature);
}

/// `SPELL_EFFECT_REPUTATION`: the target player's standing with the misc value's faction, by `value` (a player's cast:
/// its own, or another player's; a creature's: the player it hits).
private void reputationEffect(ref Caster caster, const(SpellInfo)* spell, size_t i, ulong target, int value)
{
    auto p = caster.character;
    if (p !is null)
    {
        auto who = target == caster.guid ? p : cast(typeof(p)) caster.lore.onlinePlayer(target);
        if (who !is null && who.state !is null && spell.miscValue[i] > 0)
            who.reputations.modifyReputation(cast(uint) spell.miscValue[i], value);
    }
    else if (auto other = caster.map.unit(target)) // a player it hits gains (or loses) standing
        if (other.session !is null && spell.miscValue[i] > 0)
            other.session.spellReputation(cast(uint) spell.miscValue[i], value);
}

/// `applyEffect`'s interrupt: the target's cast (or channel) ends, its school locked out for the interrupt's time.
private void interruptEffect(ref Caster caster, const(SpellInfo)* spell, size_t i, ulong target)
{
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.spells.casting : duration, executeTarget;
    import dmangos.world.spells.damage : logExecute;

    auto p = caster.character;
    auto map = caster.map;
    const lockMs = duration(*spell, caster.lore.clientData, caster.level);
    uint stopped;
    if (p !is null)
    {
        if (auto creature = cast(Creature) map.findObject(target))
            stopped = creature.ai.interruptedBySpell(lockMs);
        else if (auto other = p.spells.enemyPlayer(target))
            stopped = other.castInterruptedBy(caster.guid, lockMs);
    }
    else if (target != caster.guid)
        if (auto other = map.unit(target))
            stopped = other.castInterruptedBy(caster.guid, lockMs);
    // The combat log's "You interrupt X's Y" (the 3.3.5a client's `HandleSpellLogExecute`, effect 68, baaronz/decomp;
    // CMaNGOS-classic logs it so): the target and the spell it stopped.
    if (stopped)
        logExecute(caster, spell, i, executeTarget(target, stopped));
}

/// The create-item effects (`applyEffect`): the item made for the caster player, or for the player a creature aims at.
private void createItemEffect(ref Caster caster, const(SpellInfo)* spell, size_t i, ulong target, int value)
{
    auto map = caster.map;
    auto p = caster.character;
    // (3.3.5a's 157 with its own loot: a research's discoveries, in place of its item: TrinityCore's
    // `EffectCreateItem2`, which takes the item back)
    if (spell.effect[i] == SpellEffect.createItem2 && p !is null && p.looting.storeSpellLoot(spell.id))
        return;
    if (!spell.itemType[i])
        return;
    if (p !is null)
        p.enchanting.craft(spell.id, spell.itemType[i], value, p.gmActions); // "You create", and a chance to learn from it
    else if (auto other = map.unit(target))
        if (other.kind == UnitKind.player)
            other.session.gmActions.giveItem(spell.itemType[i], value > 0 ? value : 1, Yes.received, Yes.created, creator: target);
}

static if (isWotlk)
/**
 * Effect 146: `value` refreshing runes of the misc value's type made ready, the client told (`SMSG_ADD_RUNE_POWER`).
 * Blood Tap names a death rune, which here is a blood rune (no rune is made a death rune yet: see
 * `dmangos.world.character.runes`); Empower Rune Weapon readies every rune ("immediately activating all your runes",
 * its tooltip: its effects name blood and unholy only).
 */
private void activateRunes(Character p, const(SpellInfo)* spell, size_t i, int value)
{
    import dmangos.protocol.spell : addRunePower;
    import dmangos.world.character.runes : Runes;

    enum uint empowerRuneWeapon = 47568;
    uint mask;
    if (spell.id == empowerRuneWeapon)
    {
        if (i == 0)
            foreach (ubyte t; Runes.blood .. Runes.death + 1)
                mask |= p.state.runes.activate(t, Runes.count);
    }
    else
    {
        const type = cast(ubyte) spell.miscValue[i], n = value > 0 ? value : 1;
        mask = p.state.runes.activate(type, n);
        if (!mask && type == Runes.death)
            mask = p.state.runes.activate(Runes.blood, n);
    }
    if (mask)
        p.deliver(addRunePower(mask));
}

/// 2.4.3's and 3.3.5a's effects of `applyEffect` (none of 1.12's spells has them): a forced cast, the group's kill
/// credit, a heal or energize by percent, a quest failed, prospecting, leaps; milling, a spell's loot, a prismatic socket.
/**
 * 2.4.3's SPELL_EFFECT_LEAP_BACK: player `who` thrown its way, the misc value a tenth of the speed along the ground,
 * `value` a tenth of the speed up (TrinityCore 3.3.5 `EffectLeapBack`). Disengage backwards (a hunter's, and the
 * creatures' of its icon 1891), the others (Rocket Jump, Super Jump) forwards: the cores' estimate.
 */
private void leapBack(Character who, const(SpellInfo)* spell, size_t i, int value)
{
    import std.math : cos, PI, sin;

    enum uint familyHunter = 9;
    const at = who.state.position;
    const back = spell.casting.spellFamilyName == familyHunter || spell.casting.spellIconId == 1891;
    const facing = at.orientation + (back ? 0 : PI);
    // (thrown away from a point on the side it does not go)
    const from = Position(at.x + cast(float) cos(facing), at.y + cast(float) sin(facing), at.z, at.orientation);
    who.knockedBack(from, spell.miscValue[i] / 10.0f, value / 10.0f);
}

private void applyTbcEffect(ref Caster caster, const(SpellInfo)* spell, size_t i, ulong target, int value,
    const ref SpellTargets targets)
{
    import dmangos.protocol.updatefields;

    const item = targets.item;
    auto map = caster.map;
    auto lore = caster.lore;
    auto p = caster.character;
    typeof(p) playerAt(ulong guid) { return cast(typeof(p)) lore.onlinePlayer(guid); }
    switch (spell.effect[i])
    {
    case SpellEffect.leapBack: // 2.4.3's SPELL_EFFECT_LEAP_BACK: a player thrown its way
        if (auto who = playerAt(target))
            leapBack(who, spell, i, value);
        break;
    case SpellEffect.redirectThreat: // 2.4.3's: Misdirection's (3.3.5a: Tricks of the Trade's) threat to the target
        if (p !is null && target != caster.guid && map.unit(target)) // (a party member, or its pet)
            p.effects.redirectThreat(spell.id, target, value ? value + glyphOfVigilance(map, spell, target) : 100);
        // (2.4.3's Misdirection gives none: all)
        break;
    case SpellEffect.activateRune: // 3.3.5a's: Blood Tap, Empower Rune Weapon
        static if (isWotlk)
            if (p !is null)
                activateRunes(p, spell, i, value);
        break;
    case SpellEffect.killCredit: // 3.3.5a's SPELL_EFFECT_KILL_CREDIT: the target player's own kill credit of the misc value
        if (spell.miscValue[i] > 0)
            if (auto who = playerAt(target))
                who.quests.scriptKillCredit(cast(uint) spell.miscValue[i], 0);
        break;
    case SpellEffect.applyGlyph: // 3.3.5a's: the glyph of the misc value in the socket the item's use named
        static if (isWotlk)
            if (p !is null && spell.miscValue[i] > 0)
                p.talents.applyGlyph(cast(uint) spell.miscValue[i], p.spells.glyphSlot);
        break;
    case SpellEffect.talentSpecCount: // 3.3.5a's: one talent group or two (`TalentGroups`)
        static if (isWotlk)
            if (p !is null)
                p.talents.setTalentGroups(value);
        break;
    case SpellEffect.talentSpecSelect: // 3.3.5a's: the first or the second talent group in use
        static if (isWotlk)
            if (p !is null && value > 0)
                p.talents.activateTalentGroup(value - 1);
        break;
    case SpellEffect.milling: // 3.3.5a's: the caster's herbs into pigments
        if (p !is null)
            p.professions.millItem(targets.item);
        break;
    case SpellEffect.createRandomItem: // 3.3.5a's: an item of the spell's own loot (Inscription's cards, a Mysterious Egg's)
        if (p !is null)
            p.looting.storeSpellLoot(spell.id);
        break;
    case SpellEffect.enchantItemPrismatic: // 3.3.5a's: a socket added (the Eternal Belt Buckle; a blacksmith's)
        if (p is null)
            break;
        p.trading.enchantTarget(targets, cast(uint) spell.miscValue[i], temporary: false, 0, prismatic: true);
        p.enchanting.updateCraftSkill(spell.id);
        break;
    case SpellEffect.prospecting: // SPELL_EFFECT_PROSPECTING: the caster's ore
        if (p !is null)
            p.professions.prospectItem(item);
        break;
    case SpellEffect.forceCast, SpellEffect.forceCastWithValue: // 2.4.3: the target casts the spell, on itself
        if (const triggered = caster.lore.worldData.spells.spell(spell.triggerSpell[i]))
        {
            // (CMaNGOS-tbc `EffectForceCast`: `unitTarget->CastSpell(unitTarget, ...)`; a player's own, or a creature's)
            if (auto who = playerAt(target))
            {
                import dmangos.world.spells.casting : SpellTargets, TargetFlags;
                who.spells.castSpell(triggered, SpellTargets(TargetFlags.self, target), Yes.triggered, 0);
            }
            else if (auto other = map.creatureAt(target))
                if (other.alive && other.ai !is null)
                    Caster.of(other, map, caster.lore).castTriggered(triggered, target);
        }
        break;
    case SpellEffect.killCreditGroup: // 2.4.3: the target player's and its group's kill credit of the misc value
        if (spell.miscValue[i] > 0)
            if (auto who = playerAt(target))
                who.quests.groupKillCredit(cast(uint) spell.miscValue[i]);
        break;
    case SpellEffect.healPct: // 2.4.3: a heal of the value percent of the target's health
    {
        import dmangos.world.spells.damage : spellHeal, SpellHeal;

        auto recipient = map.unit(target);
        if (auto fields = recipient.fields)
            spellHeal(caster, spell, recipient, cast(int)(fields.maxHealth * value / 100), SpellHeal.init);
        break;
    }
    case SpellEffect.energizePct: // 2.4.3: the value percent of the target's most of the misc value's power
    {
        import dmangos.world.spells.damage : energize;

        auto recipient = map.unit(target);
        if (auto fields = recipient.fields)
            if (spell.miscValue[i] >= 0 && spell.miscValue[i] < 5)
                energize(caster, spell, i, recipient,
                    cast(int)(fields.maxPower(spell.miscValue[i]) * value / 100));
        break;
    }
    case SpellEffect.questFail: // 2.4.3: the target player's quest of the misc value fails
        if (auto who = playerAt(target))
            if (spell.miscValue[i] > 0)
                who.quests.failQuest(cast(uint) spell.miscValue[i]);
        break;
    case SpellEffect.unlearnSpecialization: // SPELL_EFFECT_UNLEARN_SPECIALIZATION: the target player forgets the
        // specialization the effect names and what it alone let a trainer teach (a smith's Forget)
        if (auto who = playerAt(target))
            who.scriptHooks.unlearnSpecialization(spell.triggerSpell[i]);
        break;
    case SpellEffect.applyAreaAuraEnemy: // A creature's aura, renewed on enemies within its radius.
        caster.ai.enemyAreas.hold(spell);
        break;
    default: // 3.3.5a's Feral Charge - Cat's leap, Call of the Elements, Titan's Grip
        return wotlkEffect(caster, spell, i, target, targets);
    }
}

/// A scripted friendly-fire spell can burn another player selected by its trigger.
private bool triggeredFriendlyDamage(ref Caster caster, UnitRef victim, const ref SpellInfo spell, size_t i, const ref SpellCast c)
{
    import std.algorithm.comparison : among;

    if (!c.triggered || victim.kind != UnitKind.player || caster.lore is null)
        return false;
    const rule = caster.lore.scripts.rule(spell.id);
    if (victim.combatGuid == caster.guid)
        return rule.harmsCaster && spell.implicitTargetA[i] == ImplicitTarget.caster;
    return rule.harmsFriendsAround && (c.custom.has(i)
        || spell.casting.implicitTargetB[i].among(ImplicitTarget.enumUnitsRaidWithinCasterRange, ImplicitTarget.friendsAroundSource));
}

/**
 * `SPELL_EFFECT_THREAT` (Distracting Shot, Cower, Feint), `SPELL_EFFECT_MODIFY_THREAT_PERCENT` (Soulshatter's: the
 * caster's threat on each creature it reaches changes by its value, -50 half gone), `SPELL_EFFECT_DESTROY_ALL_TOTEMS`
 * (Totemic Call) and 2.4.3's `SPELL_EFFECT_STEAL_BENEFICIAL_BUFF` (Spellsteal): effect `i` of `spell`.
 */
private void threatTotemsAndSteals(ref Caster caster, const(SpellInfo)* spell, size_t i, ulong target, int value)
{
    auto map = caster.map;
    switch (spell.effect[i])
    {
    case SpellEffect.threat:
        if (auto p = caster.character)
            p.effects.threatEffect(spell, i, target, value);
        else if (target != caster.guid) // a creature's on a creature (a pet's Torment, Suffering)
            if (auto other = map.creatureAt(target))
                if (other.alive && other.ai !is null)
                {
                    other.ai.addThreat(caster.unit, petThreat(caster.creature, spell, value));
                    map.wake(other.guid);
                }
        break;
    case SpellEffect.destroyAllTotems:
        if (auto p = caster.character)
            p.pets.destroyAllTotems(value);
        break;
    case SpellEffect.n126:
        import dmangos.world.spells.auraapplication : spellsteal;

        spellsteal(caster, spell, target ? map.unit(target) : UnitRef.init, value);
        break;
    case SpellEffect.modifyThreatPercent:
        if (target != caster.guid)
            if (auto other = map.creatureAt(target))
                if (other.alive && other.ai !is null)
                    other.ai.modifyThreatPercent(caster.guid, value);
        break;
    default:
        break;
    }
}

/// SPELL_EFFECT_PULL_TOWARDS: a player pulled to the caster, until they touch.
private void pullTowards(ref Caster caster, const(SpellInfo)* spell, size_t i, ulong target)
{
    import std.algorithm.comparison : max;
    import dmangos.protocol.updatefields : UNIT_FIELD_BOUNDINGRADIUS;

    auto other = caster.map.unit(target);
    if (target != caster.guid && other.kind == UnitKind.player)
    {
        const contact = max(0, caster.fields.get!UNIT_FIELD_BOUNDINGRADIUS)
            + max(0, other.fields.get!UNIT_FIELD_BOUNDINGRADIUS);
        other.session.pulledToward(caster.position, contact, max(1, spell.miscValue[i]) * 0.1f);
    }
}

/**
 * 3.3.5a's Mirror Image (its summons wild by their `SummonProperties`): the mage's images are its guardians, following
 * and fighting for it, and it clones itself onto each ("Clone Me!", aura 247: its looks). Whether it was one.
 */
private bool mirrorImages(Character p, const(SpellInfo)* spell, size_t i, int value,
    ref SpellCast c)
{
    static if (isWotlk)
    {
        enum uint mirrorImage = 31_216, cloneMe = 45_204;
        if (spell.miscValue[i] != mirrorImage)
            return false;
        p.guardians.summonGuardianEffect(spell, i, value, c.targets, triggered: true, c.castItemEntry, summonOne: false);
        foreach (g; p.guardians.ownGuardians())
            if (g.template_.entry == mirrorImage && !g.mirrored)
                p.classRules.castCustom(cloneMe, g.guid);
        return true;
    }
    else
        return false;
}

private void pullTowardsDestination(ref Caster caster, const(SpellInfo)* spell, size_t i, ulong target,
    const ref SpellTargets targets)
{
    import dmangos.world.spells.casting : range, TargetFlags;

    if (!(targets.mask & TargetFlags.destLocation))
        return;
    auto other = caster.map.unit(target);
    if (other.kind != UnitKind.player || other.session is null)
        return;
    const to = Position(targets.dest[0], targets.dest[1], targets.dest[2]);
    const client = caster.lore.clientData;
    const limits = range(*spell, client);
    if (client.isValidMapCoord(caster.map.id, to.x, to.y, to.z) && caster.position.distanceSq(to) <= limits[1] ^^ 2
        && spell.miscValue[i] > 0)
        other.session.pulledToward(to, 0, spell.miscValue[i] * 0.1f);
}

/// How a school damage effect's damage comes: its modifiers, its bounce, the class rules' factor on the whole (a
/// Forever realm's Ice Lance's on a Frozen `victim`'s too).
private auto schoolDamageHow(P)(P p, const(SpellInfo)* spell, size_t i, UnitRef victim, uint bounce, uint hit)
{
    import dmangos.world.spells.damage : areaCapFactor, SpellBounce, SpellDamage;
    import dmangos.world.spells.foreverrules : iceLanceFactor;
    import dmangos.world.spells.modifiers : SpellModOp;

    float factor = 1;
    if (p !is null)
        factor = p.classRules.schoolDamageFactor(spell, victim.combatGuid) * iceLanceFactor(p.env.clientData,
            spell.casting.spellFamilyName, spell.casting.spellIconId, spell.simpleValue(1),
            ClassRules.frozenForSpellCrit(victim) || p.classRules.fingersOfFrost(spell));
    factor *= areaCapFactor(spell, hit);
    return SpellDamage(true, SpellModOp.damage, bounce: SpellBounce(spell.casting.dmgMultiplier[i], bounce),
        factor: factor);
}

/// 3.3.5a's own effects (`applyTbcEffect`'s): a creature's enemy area aura (`dmangos.world.spells.enemyareas`),
/// Feral Charge - Cat's leap, Call of the Elements, Titan's Grip.
private void wotlkEffect(ref Caster caster, const(SpellInfo)* spell, size_t i, ulong target,
    const ref SpellTargets targets)
{
    auto p = caster.character;
    switch (spell.effect[i])
    {
    case SpellEffect.jump: // SPELL_EFFECT_JUMP: the player jumps toward the selected unit (Icy Grip).
        if (target != caster.guid)
            if (auto destination = caster.map.unit(target))
            {
                if (p !is null)
                    p.pulledToward(destination.position, 2, 45);
                else if (auto ai = caster.ai)
                    ai.chargeAt(spell, destination);
            }
        break;
    case SpellEffect.jumpDest: // SPELL_EFFECT_JUMP_DEST: a player's leap behind its target (Feral Charge - Cat), as a charge
        enum targetBehind = 65; // TARGET_DEST_TARGET_BACK
        if (p !is null && spell.implicitTargetA[i] == targetBehind && targets.unit)
            p.effects.chargeEffect(spell, targets.unit, Yes.behind);
        break;
    case SpellEffect.castButton: // SPELL_EFFECT_CAST_BUTTON: Call of the Elements (`EffectHandlers.castButtons`)
        p.effects.castButtons(spell, i);
        break;
    case SpellEffect.pullTowardsDest:
        pullTowardsDestination(caster, spell, i, target, targets);
        break;
    case SpellEffect.titanGrip: // SPELL_EFFECT_TITAN_GRIP: Titan's Grip, as learned (`Inventory.gripsInOneHand`)
        if (p !is null && target == caster.guid)
            p.state.titanGrip = true;
        break;
    default:
        break;
    }
}

private void scriptedEffect(ref Caster caster, const(SpellInfo)* spell, size_t i, ulong target, int value,
    ref SpellCast cast_)
{
    import dmangos.world.creatures.dbscripts : DbScriptType;

    auto lore = caster.lore;
    auto map = caster.map;
    if (auto player = caster.character)
    {
        if (!playerDummy(player, spell, i, target, value, cast_.castItemEntry, cast_.triggered))
            lore.startScript(DbScriptType.spell, spell.id, map, caster.guid, target ? target : cast_.targets.gameObject);
        return;
    }
    if (!healingStreamTick(caster, spell, target, value) && !petDummy(caster.creature, spell))
        caster.ai.spellEffectScript(spell, i, target, value, cast_.triggered, &cast_.targets);
    if (lore.remoteSpells.hasLocalHitScript(map, spell, i, target))
        lore.startScript(DbScriptType.spell, spell.id, map, caster.guid, target);
}

/**
 * Effect `i` of `c`'s spell, cast by `caster`, on `target` (a guid: a unit, or the caster, or a game object the
 * cast was aimed at), which it reached: what it does.
 */
void applyEffect(ref Caster caster, const(SpellInfo)* spell, size_t i, ulong target, ref SpellCast c, uint bounce = 0)
{
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.movement : Position;
    import dmangos.protocol.updatefields;

    const effect = spell.effect[i];
    if (!doneBy(caster.kind, *spell, i) && effect != SpellEffect.none)
        return notDone(caster, spell, i);
    auto map = caster.map;
    auto lore = caster.lore;
    // An effect the target is immune to (a stun on a boss, beside the damage it still takes) does nothing.
    if (target != caster.guid && preventsEffect(caster, spell, i, map.unit(target), c))
        return;
    auto p = caster.character; // a player's cast: what is its own
    if (p !is null && glyphedAway(p, spell, i)) return;
    // An online player by its guid (here, or a session this node holds).
    typeof(p) playerAt(ulong guid) { return cast(typeof(p)) lore.onlinePlayer(guid); }
    auto ai = caster.ai;       // a creature's
    // The cast's own values (its proc's aura among them) while its effects are done; the outer cast's back after
    const outerCustom = p !is null ? p.classRules.swapCustom(c.custom) : typeof(c.custom).init;
    scope (exit)
        if (p !is null)
            p.classRules.effectCustom = outerCustom;
    const value = p !is null ? injected(p, spell, p.spells.effectAmount(spell, i))
        : c.custom.has(i) ? c.custom.values[i] : caster.effectAmount(spell, i);
    final switch (effect) // every effect decided: done, or listed as not done below
    {
    case SpellEffect.schoolDamage: // SPELL_EFFECT_SCHOOL_DAMAGE
    {
        import dmangos.world.spells.damage : mayHurt, spellDamage, SpellBounce, SpellDamage;
        import dmangos.world.spells.modifiers : SpellModOp;

        auto victim = map.unit(target);
        if (!victim)
            break;
        if (!mayHurt(caster, victim) && !triggeredFriendlyDamage(caster, victim, *spell, i, c))
            break;
        // (its modifiers, `SPELLMOD_DAMAGE`, on the damage with the spell power)
        auto damage = p !is null ? p.classRules.schoolDamage(spell, i, target, value) : value;
        const struck = c.areaTargets[i];
        damage = p is null ? ai.effectDamageScript(spell, i, target, damage, struck) // its script's (`EffectDamage`)
            : p.scriptHooks.effectDamageScript(spell, i, target, damage, struck);
        spellDamage(caster, spell, victim, damage > 0 ? damage : 0, spell.casting.school,
            schoolDamageHow(p, spell, i, victim, bounce, c.areaTargets[i]));
        break;
    }
    case SpellEffect.activateObject, SpellEffect.gameObjectDamage, SpellEffect.gameObjectRepair, SpellEffect.gameObjectSetDestructionState:
        if (lore !is null && map !is null)
            lore.remoteSpells.activateNamedGameObject(caster.unit, spell, i, target, c.gameObjectOrigin, c.triggered);
        break;
    case SpellEffect.dummy, SpellEffect.scriptEffect: // SPELL_EFFECT_DUMMY, SPELL_EFFECT_SCRIPT_EFFECT: the spell's script, then its database script
        scriptedEffect(caster, spell, i, target, value, c);
        break;
    case SpellEffect.persistentAreaAura: // SPELL_EFFECT_PERSISTENT_AREA_AURA: a spot that hurts who stands in it, made once a cast
        if (c.tryMarkEffectDone(i))
            p !is null ? p.spells.makePersistentArea(spell, i, c.targets, value)
                : ai.makePersistentArea(spell, i, c.targets, value);
        break;
    case SpellEffect.transDoor: // SPELL_EFFECT_TRANS_DOOR: an object the spell puts down (a fishing bobber, a ritual's portal)
        if (p is null) // a creature's: the object by it
        {
            import dmangos.world.spells.spawning : summonTransmittedObject;

            if (c.tryMarkEffectDone(i))
                summonTransmittedObject(caster, spell, i, c.targets);
        }
        else if (p.rituals.isRitualPortal(cast(uint) spell.miscValue[i] in lore.worldData.gameObjectTemplates))
            p.rituals.openRitualPortal(spell, i); // `dmangos.world.objects.rituals`
        else if (p.spells.fishing.isBobber(cast(uint) spell.miscValue[i] in lore.worldData.gameObjectTemplates))
            p.spells.fishing.castBobber(spell, i);
        else
            p.spells.transmitObject(spell, i, c.targets); // a mage's portal, a Lightwell
        break;
    case SpellEffect.sendEvent: // SPELL_EFFECT_SEND_EVENT: the event's script, the caster its source and a game object its target
        if (p !is null)
            if (auto copy = p.battlefield.current())
            {
                import dmangos.world.instances.alterac : AlteracRules;
                if (auto rules = cast(AlteracRules) copy.rules)
                    if (rules.plantBeacon(copy, p, spell.id))
                        break;
            }
        if (p !is null)
            lore.scriptedEvent(cast(uint) spell.miscValue[i], map, caster.guid, c.targets.gameObject);
        else if (c.tryMarkEffectDone(i))
            lore.scriptedEvent(cast(uint) spell.miscValue[i], map, caster.guid, target == caster.guid ? 0 : target);
        break;
    case SpellEffect.duel: // SPELL_EFFECT_DUEL
        p.dueling.startDuel(target);
        break;
    case SpellEffect.tamecreature: // SPELL_EFFECT_TAMECREATURE
        p.pets.tameCreature(spell, target ? target : c.targets.unit);
        break;
    case SpellEffect.summonPet: // SPELL_EFFECT_SUMMON_PET
        if (p !is null)
            playerPets(p, spell, i, value, c);
        else if (c.tryMarkEffectDone(i)) // a creature's (a cultist's imp): beside it, on its victim (`EffectSummonPet`)
            ai.summonBySpell(spell, i, 1);
        break;
    case SpellEffect.dismissPet: // SPELL_EFFECT_DISMISS_PET
        p.pets.dismissEffect();
        break;
    case SpellEffect.summonDeadPet: // SPELL_EFFECT_SUMMON_DEAD_PET
        p.pets.reviveDead(value);
        break;
    case SpellEffect.instantKill: // SPELL_EFFECT_INSTAKILL
        if (p !is null)
            p.spells.instakill(spell, target);
        else if (auto other = map.unit(target))
            if (other.alive)
            {
                other.spellHitBy(caster.guid, other.health);
                if (!other.alive)
                    ai.killedBySpell(target);
            }
        break;
    case SpellEffect.learnSpell: // SPELL_EFFECT_LEARN_SPELL: the pet (a teaching spell aimed at it), or the target player, learns
    {
        const learned = spell.triggerSpell[i];
        if (p !is null && spell.implicitTargetA[i] == ImplicitTarget.unitCasterPet)
            p.pets.teach(learned);
        else if (learned)
        {
            // A creature's teaches the player it is aimed at (CMaNGOS's `EffectLearnSpell`: `unitTarget`'s).
            auto other = map.unit(target);
            auto who = p !is null ? p : other.kind == UnitKind.player ? other.session : null;
            if (who !is null)
                who.spellbook.learn(learned);
        }
        break;
    }
    case SpellEffect.learnPetSpell: // SPELL_EFFECT_LEARN_PET_SPELL
        p.pets.teach(spell.triggerSpell[i]);
        break;
    case SpellEffect.summonTotem, SpellEffect.summonTotemSlot1, SpellEffect.summonTotemSlot2, SpellEffect.summonTotemSlot3, SpellEffect.summonTotemSlot4: // SPELL_EFFECT_SUMMON_TOTEM, _SLOT1 .. _SLOT4 (fire, earth, water, air)
        if (p !is null)
            playerTotem(p, spell, i, value);
        else if (c.tryMarkEffectDone(i))
            ai.summonTotem(spell, i, value);
        break;
    case SpellEffect.selfResurrect: // SPELL_EFFECT_SELF_RESURRECT
        p.death.selfResurrect(spell, i, value);
        break;
    case SpellEffect.resurrect, SpellEffect.resurrectNew: // SPELL_EFFECT_RESURRECT (a share of health and mana), SPELL_EFFECT_RESURRECT_NEW (amounts)
        if (p !is null)
            p.spells.resurrectEffect(spell, i, target, value, c);
        else // a creature's at a dead player (Mandokir's chained spirits): offered to come back beside the creature
            if (auto who = playerAt(target))
                who.death.resurrectedByCreature(spell, i, value, map.id, caster.position, caster.guid);
        break;
    case SpellEffect.dispel: // SPELL_EFFECT_DISPEL
    {
        import dmangos.world.spells.auraapplication : dispel;

        dispel(caster, spell, i, target == 0 || target == caster.guid ? caster.unit : map.unit(target), value);
        break;
    }
    case SpellEffect.pickpocket: // SPELL_EFFECT_PICKPOCKET
        p.looting.pickPocket(target, &p.spells.pickPocket);
        break;
    case SpellEffect.skinning: // SPELL_EFFECT_SKINNING
        p.spells.skinCreature(target);
        break;
    case SpellEffect.openLock, SpellEffect.openLockItem: // SPELL_EFFECT_OPEN_LOCK, _OPEN_LOCK_ITEM: a game object's lock, or an item's
        if (p is null) // a creature opens none (`EffectOpenLock`: "No Player Caster")
            break;
        if (c.targets.gameObject)
            p.objects.openLock(spell, i, c.targets.gameObject, c.castItemEntry);
        else if (c.targets.item)
            p.professions.openItemLock(spell, i, c.targets.item, c.castItemEntry);
        break;
    case SpellEffect.questComplete: // SPELL_EFFECT_QUEST_COMPLETE: the target player's quest of the misc value (`AreaExploredOrEventHappens`)
    {
        auto who = p !is null && target == caster.guid ? p : playerAt(target);
        if (who !is null && who.state !is null && spell.miscValue[i] > 0)
            who.quests.areaExploredOrEventHappens(cast(uint) spell.miscValue[i]);
        break;
    }
    case SpellEffect.disenchant: // SPELL_EFFECT_DISENCHANT
        p.professions.disenchantItem(spell, c.targets.item);
        break;
    case SpellEffect.interruptCast: // SPELL_EFFECT_INTERRUPT_CAST: the target's cast ends, and its school is locked out for the interrupt's time
        interruptEffect(caster, spell, i, target);
        break;
    case SpellEffect.weaponDamageNoschool: // SPELL_EFFECT_WEAPON_DAMAGE_NOSCHOOL
    case SpellEffect.weaponDamage: // SPELL_EFFECT_WEAPON_DAMAGE
    case SpellEffect.normalizedWeaponDmg: // SPELL_EFFECT_NORMALIZED_WEAPON_DMG
    case SpellEffect.weaponPercentDamage: // SPELL_EFFECT_WEAPON_PERCENT_DAMAGE
        if (p !is null)
        {
            if (auto victim = map.unit(target)) // a creature or a player (a duel, world PvP)
                p.spells.weaponSpellDamage(spell, i, victim, value);
        }
        else if (auto d = target in c.weaponRolls)
            ai.weaponSpellDamage(spell, i, target, *d, value, c.areaTargets[i]);
        break;
    case SpellEffect.heal: // SPELL_EFFECT_HEAL
    {
        import dmangos.world.spells.damage : spellHeal, SpellBounce, SpellHeal;
        import dmangos.world.spells.modifiers : SpellModOp;

        auto recipient = map.unit(target);
        const healed = spellHeal(caster, spell, recipient, caster.spellMod(SpellModOp.damage, spell, value),
            SpellHeal(bounce: SpellBounce(spell.casting.dmgMultiplier[i], bounce)));
        if (healed && p !is null && recipient.kind == UnitKind.player && target == c.targets.unit)
            recipient.session.quests.outsideQuestAid(caster.guid);
        break;
    }
    case SpellEffect.summonCritter: // SPELL_EFFECT_SUMMON_CRITTER: a companion; the same again sends it away
        p.spells.summonCompanion(spell, i);
        break;
    case SpellEffect.addComboPoints:
        caster.addComboPointEffect(spell, target, value, c.triggered);
        break;
    case SpellEffect.skinPlayerCorpse: // SPELL_EFFECT_SKIN_PLAYER_CORPSE: Remove Insignia, a dead enemy's
        p.spells.removeInsigniaEffect(c.targets);
        break;
    case SpellEffect.addFarsight: // SPELL_EFFECT_ADD_FARSIGHT: Far Sight, Eagle Eye: a spot to see from
        p.spells.makeFarSightSpot(spell, i, c.targets);
        break;
    case SpellEffect.energize: // SPELL_EFFECT_ENERGIZE
    {
        import dmangos.world.spells.damage : energize;

        energize(caster, spell, i, map.unit(target), value);
        break;
    }
    case SpellEffect.reputation: // SPELL_EFFECT_REPUTATION: the faction of the misc value, by the value
        reputationEffect(caster, spell, i, target, value);
        break;
    case SpellEffect.teleportUnits: // SPELL_EFFECT_TELEPORT_UNITS
    case SpellEffect.teleportUnitsFaceCaster:
    {
        import std.math : cos, sin, PI;
        import dmangos.world.core.defines : UnitFlags;
        import dmangos.world.spells.casting : radius;
        import dmangos.world.core.terrain : invalidHeight;
        import dmangos.protocol.updatefields : UNIT_FIELD_FLAGS;

        const facesCaster = effect == SpellEffect.teleportUnitsFaceCaster;
        if (!facesCaster && p !is null)
            return playerTeleport(p, spell, i, c);
        auto who = map.unit(target);
        if (who.kind == UnitKind.creature && !facesCaster)
            return teleportCreature(map, target, spell.id in lore.worldData.spellTargets);
        if (who.kind != UnitKind.player || (who.fields.unitFlags & UnitFlags.taxiFlight))
            break;
        const a = spell.implicitTargetA[i], b = spell.casting.implicitTargetB[i];
        if (a == ImplicitTarget.database || b == ImplicitTarget.database
            || (!facesCaster && spell.id in lore.worldData.spellTargets))
        {
            lore.teleportBySpell(target, spell.id);
            break;
        }

        auto at = caster.position;
        const front = a == ImplicitTarget.locationCasterFront || b == ImplicitTarget.locationCasterFront;
        const back = a == ImplicitTarget.locationCasterBack || b == ImplicitTarget.locationCasterBack;
        if (front || back)
        {
            const distance = (back ? -1 : 1) * radius(*spell, i, lore.clientData);
            at.x += distance * cos(at.orientation);
            at.y += distance * sin(at.orientation);
            const floor = map.groundHeight(at.x, at.y, at.z + 2, No.swim);
            if (floor > invalidHeight)
                at.z = floor;
        }
        else if (!facesCaster || (a != ImplicitTarget.locationCasterDest && b != ImplicitTarget.locationCasterDest))
            break;
        at.orientation = cast(float)((at.orientation + (back ? 0 : PI)) % (2 * PI));
        if (at.orientation < 0)
            at.orientation += 2 * PI;
        who.session.spellTeleport(map.id, at);
        break;
    }
    case SpellEffect.createItem: // SPELL_EFFECT_CREATE_ITEM: a player's for itself; a creature's for the player it is
        // aimed at (CMaNGOS's `DoCreateItem`: `unitTarget`'s)
    case SpellEffect.createItem2, SpellEffect.createManaGem: // 3.3.5a's: its item as well (its gem cuts, mana gems)
        createItemEffect(caster, spell, i, target, value);
        break;
    case SpellEffect.feedPet: // SPELL_EFFECT_FEED_PET
        p.pets.feedPet(c.targets.item);
        break;
    case SpellEffect.enchantItem: // SPELL_EFFECT_ENCHANT_ITEM (at the trade window: the other's item)
        p.trading.enchantTarget(c.targets, cast(uint) spell.miscValue[i], temporary: false, 0);
        p.enchanting.updateCraftSkill(spell.id);
        break;
    case SpellEffect.enchantItemTemporary: // SPELL_EFFECT_ENCHANT_ITEM_TEMPORARY: a player's item; a creature's poison is nothing
        if (p !is null)
            p.trading.enchantTarget(c.targets, cast(uint) spell.miscValue[i], temporary: true, value);
        break;
    case SpellEffect.portal: // SPELL_EFFECT_PORTAL: unused since 1.2 (CMaNGOS's `EffectUnused`)
    case SpellEffect.skillStep: // SPELL_EFFECT_SKILL_STEP: a creature's (Beast Tracking on itself) is nothing
        break;
    case SpellEffect.inebriate: // SPELL_EFFECT_INEBRIATE: the target player more drunk, 256 a point (`EffectInebriate`)
    {
        auto who = p !is null && target == caster.guid ? p : playerAt(target);
        if (who !is null && who.state !is null && value > 0)
            inebriate(who, value, c.castItemEntry);
        break;
    }
    case SpellEffect.sendTaxi: // SPELL_EFFECT_SEND_TAXI: the target player flies the misc value's taxi path, free
    {
        auto who = p !is null && target == caster.guid ? p : playerAt(target);
        if (who !is null && who.state !is null && spell.miscValue[i] > 0)
            who.taxi.flyTaxiPath(cast(uint) spell.miscValue[i]);
        break;
    }
    case SpellEffect.summonDemon: // SPELL_EFFECT_SUMMON_DEMON: Inferno's: its demons at the destination
        if (c.tryMarkEffectDone(i))
            p !is null ? p.classRules.inferno(spell, i, c.targets) : ai.summonBySpell(spell, i, value, c.targets);
        break;
    case SpellEffect.forceCast, SpellEffect.forceCastWithValue, SpellEffect.killCreditGroup, SpellEffect.healPct,
            SpellEffect.energizePct, SpellEffect.questFail, SpellEffect.prospecting, SpellEffect.leapBack,
            SpellEffect.milling, SpellEffect.createRandomItem, SpellEffect.enchantItemPrismatic, SpellEffect.killCredit,
            SpellEffect.redirectThreat, SpellEffect.applyGlyph, SpellEffect.talentSpecCount, SpellEffect.castButton,
            SpellEffect.talentSpecSelect, SpellEffect.activateRune, SpellEffect.applyAreaAuraEnemy, SpellEffect.jump,
            SpellEffect.jumpDest, SpellEffect.titanGrip, SpellEffect.unlearnSpecialization, SpellEffect.pullTowardsDest:
        applyTbcEffect(caster, spell, i, target, value, c.targets);
        break;
    case SpellEffect.triggerSpellWithValue, SpellEffect.triggerSpell2: // 2.4.3: as `triggerSpell`
    case SpellEffect.triggerSpell, SpellEffect.triggerMissile: // SPELL_EFFECT_TRIGGER_SPELL, _TRIGGER_MISSILE
        triggerEffect(caster, p, spell, i, target, c.targets);
        break;
    case SpellEffect.applyAura: // SPELL_EFFECT_APPLY_AURA
        if (p !is null)
            p.auras.applyAuraEffect(spell, i, target, c.auraEffects.get(target, 0));
        else
            ai.auraOn(spell, i, target, c.auraEffects.get(target, 0), c.triggered, caster.vehicleComboPoints, c.custom);
        break;
    case SpellEffect.applyAreaAuraParty: // SPELL_EFFECT_APPLY_AREA_AURA_PARTY: on the caster, and from it on its party (`updateAreaAuras`)
    case SpellEffect.applyAreaAuraRaid: // 3.3.5a's SPELL_EFFECT_APPLY_AREA_AURA_RAID: the same, on its whole raid
    case SpellEffect.applyAreaAuraPet: // SPELL_EFFECT_APPLY_AREA_AURA_PET: on the caster, and from it on its pet (`updatePetAreaAuras`)
    case SpellEffect.applyAreaAuraOwner: // 2.4.3's: a pet's, on it and from it on its owner (`updatePetAreaAuras`)
    case SpellEffect.applyAreaAuraFriend: // 3.3.5a's friendly aura on the caster (Flame Leviathan's towers).
        if (p !is null)
            p.auras.applyAuraEffect(spell, i, caster.guid, c.auraEffects.get(caster.guid, 0));
        else
            ai.auraOn(spell, i, caster.guid, c.auraEffects.get(caster.guid, 0));
        break;
    case SpellEffect.attack: // SPELL_EFFECT_ATTACK
        break;
    case SpellEffect.threat, SpellEffect.modifyThreatPercent, SpellEffect.destroyAllTotems, SpellEffect.n126:
        threatTotemsAndSteals(caster, spell, i, target, value);
        break;
    case SpellEffect.attackMe: // SPELL_EFFECT_ATTACK_ME: Growl, Taunt
    {
        import dmangos.world.spells.damage : logExecute;
        import dmangos.world.spells.casting : executeTarget;
        auto victim = map.creatureAt(target);
        if (victim !is null && victim.alive && !victim.petOwner && victim.ai !is null
            && victim.ai.currentVictim != caster.guid)
        {
            victim.ai.taunt(caster.unit);
            taunted(p, spell, target);
            logExecute(caster, spell, i, executeTarget(target));
        }
        break;
    }
    case SpellEffect.sanctuary: // SPELL_EFFECT_SANCTUARY: Vanish, Divine Intervention
        if (p !is null)
            p.effects.sanctuary(spell, i, target);
        else if (auto who = playerAt(target)) // Aspect of Arlokk's: the player forgotten
            who.effects.sanctuaryByCreature(spell, i, caster.guid);
        break;
    case SpellEffect.charge: // SPELL_EFFECT_CHARGE: Charge, Intercept, Feral Charge; a creature's rush
        if (p !is null)
            p.effects.chargeEffect(spell, target != caster.guid ? target : c.targets.unit);
        else if (target != caster.guid)
            ai.chargeAt(spell, map.unit(target));
        break;
    case SpellEffect.leap: // SPELL_EFFECT_LEAP: Blink
        if (p !is null)
            p.effects.leap(spell, i);
        else if (target == caster.guid)
        {
            import dmangos.scripting.api : Location;
            import dmangos.world.spells.casting : radius;
            import dmangos.world.spells.landing : blinkEnd;

            const from = caster.position;
            const end = blinkEnd(map, from, radius(*spell, i, lore.clientData));
            if (end != from)
                ai.hostTeleport(Location(end.x, end.y, end.z, end.orientation));
        }
        break;
    case SpellEffect.stuck: // SPELL_EFFECT_STUCK: the help menu's Stuck
        p.effects.stuck();
        break;
    case SpellEffect.powerBurn: // SPELL_EFFECT_POWER_BURN: Mana Burn
    {
        import dmangos.world.spells.damage : powerBurn;

        powerBurn(caster, spell, i, map.unit(target), value);
        break;
    }
    case SpellEffect.powerDrain: // SPELL_EFFECT_POWER_DRAIN: Dark Pact, Drain Mana's kind at once
    {
        import dmangos.world.spells.damage : powerDrain;

        powerDrain(caster, spell, i, map.unit(target), value);
        break;
    }
    case SpellEffect.healthLeech: // SPELL_EFFECT_HEALTH_LEECH: Death Coil
    {
        import dmangos.world.spells.damage : healthLeech;

        healthLeech(caster, spell, i, map.unit(target), value);
        break;
    }
    case SpellEffect.healMaxHealth: // SPELL_EFFECT_HEAL_MAX_HEALTH: Lay on Hands
    {
        import dmangos.world.spells.damage : healMaxHealth;

        healMaxHealth(caster, spell, map.unit(target));
        break;
    }
    case SpellEffect.addExtraAttacks: // SPELL_EFFECT_ADD_EXTRA_ATTACKS: Sword Specialization, Reckoning, a creature's
        // Thrash: `value` more swings at its victim, at most five owed, at its next melee (CMaNGOS's
        // `EffectAddExtraAttacks`); the combat log's "gains 1 extra attack"
        if (target == caster.guid && caster.alive && value > 0)
        {
            import dmangos.world.spells.damage : logExecute;
            import dmangos.world.spells.casting : executeTarget;

            ubyte* owed = p !is null ? &p.effects.extraAttacks : &ai.extraAttacks;
            *owed = cast(ubyte)(*owed + value > 5 ? 5 : *owed + value);
            logExecute(caster, spell, i, executeTarget(target, cast(uint) value));
        }
        break;
    case SpellEffect.dualWield: // SPELL_EFFECT_DUAL_WIELD: Dual Wield (674), learned by a player, cast by a creature
        // Its target may swing an off hand: a creature even with none in it (CMaNGOS's `EffectDualWield`,
        // `Creature.canDualWield`); a player with an off-hand weapon (as learning the spell gives it).
        if (auto u = caster.map.unit(target))
        {
            if (u.creature !is null)
                u.creature.canDualWield = true;
            else if (u.session !is null && u.session.state !is null)
                u.session.state.dualWield = true;
        }
        break;
    case SpellEffect.dispelMechanic: // SPELL_EFFECT_DISPEL_MECHANIC: Escape Artist
    {
        import dmangos.world.spells.auraapplication : dispelMechanic;

        dispelMechanic(caster, spell, i, target == caster.guid ? caster.unit : map.unit(target), value);
        break;
    }
    case SpellEffect.distract: // SPELL_EFFECT_DISTRACT: Distract
        p.effects.distract(spell, i, target, value, c.targets);
        break;
    case SpellEffect.summonObjectSlot1, SpellEffect.summonObjectSlot2, SpellEffect.summonObjectSlot3,
            SpellEffect.summonObjectSlot4: // SPELL_EFFECT_SUMMON_OBJECT_SLOT1 .. 4: the hunters' traps
        if (p is null)
        {
            import dmangos.world.spells.spawning : summonCreatureTrap;

            if (c.tryMarkEffectDone(i))
                summonCreatureTrap(caster, spell, i, c.targets);
        }
        else if (target == caster.guid)
            p.effects.summonTrap(spell, i, c.targets);
        break;
    case SpellEffect.detect: // SPELL_EFFECT_DETECT: Detect's marker; CMaNGOS does nothing with it either
        break;
    case SpellEffect.spawn: // SPELL_EFFECT_SPAWN: the caster's spawning in (its animation, the client's) is over: it
        // may be fought (CMaNGOS's `EffectSpawn`: Rookery Whelp Spawn-in Spell, Birth)
    {
        import dmangos.world.core.defines : UnitFlags;

        auto v = caster.fields;
        if (v.hasAnyFlag!UNIT_FIELD_FLAGS(UnitFlags.spawning))
        {
            v.removeFlags!UNIT_FIELD_FLAGS(UnitFlags.spawning);
            caster.flush();
        }
        break;
    }
    case SpellEffect.summonWild, SpellEffect.summonGuardian, SpellEffect.summon, SpellEffect.summonObjectWild:
        // Once for each effect, whatever its targets (`dmangos.world.creatures.guardians`).
        summonSpellEffect(caster, spell, i, value, c);
        break;
    case SpellEffect.summonPossessed: // SPELL_EFFECT_SUMMON_POSSESSED: a creature the caster becomes (Eye of Kilrogg)
        if (c.tryMarkEffectDone(i))
            p.classRules.summonPossessedEffect(spell, i);
        break;
    case SpellEffect.summonPlayer: // SPELL_EFFECT_SUMMON_PLAYER: the target asked to come (`dmangos.world.objects.rituals`)
        if (c.tryMarkEffectDone(i))
            p.rituals.summonPlayerEffect(c.targets.unit ? c.targets.unit : target);
        break;
    case SpellEffect.durabilityDamage, SpellEffect.durabilityDamagePct: // a player's gear worn (`dmangos.world.character.durability`)
    {
        auto other = target == caster.guid ? caster.unit : map.unit(target);
        if (other.kind == UnitKind.player)
            other.session.durability.damageEffect(spell, i, value,
                effect == SpellEffect.durabilityDamagePct ? Yes.percent : No.percent, caster.guid);
        break;
    }
    case SpellEffect.knockBack: // SPELL_EFFECT_KNOCK_BACK: thrown from the caster
        if (target != caster.guid)
            thrownBack(map.unit(target), map, caster.position, spell.miscValue[i] / 10.0f, value / 10.0f);
        break;
    case SpellEffect.pullTowards:
        pullTowards(caster, spell, i, target);
        break;
    case SpellEffect.none:
        break;
    // Not done by any caster's cast: `doneBy` returned before the switch.
    static foreach (notDone; notDoneByAny)
    {
    case notDone:
        assert(0, "not done by any caster: `doneBy` returned before the switch");
    }
    }
}

/// `who` drinks `points` more, 256 each (`EffectInebriate`), from `item` if one; 2.4.3 says so when it crosses a state.
private void inebriate(Character who, int points, uint item)
{
    const drunkenBefore = who.state.drunkenState;
    who.state.setDrunk(who.state.drunk + points * 256);
    tellDrunkenState(who, drunkenBefore, item);
}
