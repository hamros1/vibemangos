/**
 * Whom a spell picks beyond its explicit target: the enemies or friends in an area or a cone, a chain's jumps, the
 * creature `spell_script_target` names, and whether a player or creature is one the caster may hurt or help with it.
 * Held by the player's casting part (`Spells.targeting`).
 */
module dmangos.world.spells.targeting;

import dmangos.world.spells : needsLineOfSight;
import dmangos.clientversion : isWotlk;
import dmangos.world.character : Character, PlayerDirectory;
import dmangos.world.cluster.hooks : ClusterHooks;
import dmangos.protocol.updatefields : TypeId;
import dmangos.world.spells.modifiers : SpellModOp;
import dmangos.world.cluster.replication : Replica;
import dmangos.world.combat.unit : heldTillDamaged, UnitKind, UnitRef;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.objects.movement : Position;
import dmangos.scripting.registry : ScriptRuntime;
import dmangos.world.core.worldenvironment : WorldEnvironment;
import dmangos.world.social.group : Group, Groups;
import dmangos.world.spells : SpellInfo;
import dmangos.world.spells.casting;
import dmangos.world.combat.relations : canAttack, isEnemy, isFriend;
import dmangos.world.spells.spellhandlers : Spells;
import dmangos.world.spells.wotlkmarks : tiredMark;
import dmangos.world.spells.tbcclassrules : deathPactMinion, isDeathPact;

/// One jump of a chained spell: its target, where it stands, and the node it is on (0: this one).
struct SpellJump
{
    ulong target;
    Position position;
    ushort peer;
}

/// 3.3.5a's Wandering Plague: "Ignores any target under the effect of a spell that is cancelled by taking damage."
private enum uint wanderingPlague = isWotlk ? 50_526 : uint.max;

/// See the module documentation.
final class SpellTargeting
{
    import dmangos.world.combat.duelhandlers : Dueling;
    import dmangos.world.combat.combathandlers : Melee;
    import dmangos.world.session.scripthost : ScriptHooks;
    import dmangos.world.character.roles : peer, PlayerPresence;
    private PlayerPresence me;
    private Character character; // the whole player, for what takes it
    // The player's other parts it calls (`handPeers`).
    @peer private
    {
        Dueling dueling;
        Melee melee;
        ScriptHooks scriptHooks;
    }
    private Spells spells;
    private WorldEnvironment env;
    private Groups groups;
    private ScriptRuntime scripts;
    private PlayerDirectory players;
    private ClusterHooks cluster;

    ///
    this(Character me, Spells spells, WorldEnvironment env, Groups groups, ScriptRuntime scripts,
        PlayerDirectory players, ClusterHooks cluster)
    {
        this.players = players;
        this.cluster = cluster;
        this.me = me;
        this.character = me;
        this.spells = spells;
        this.env = env;
        this.groups = groups;
        this.scripts = scripts;
    }

    /// The player `target`, if this player may attack it (a duel's opponent); null otherwise.
    package(dmangos.world) typeof(character) enemyPlayer(ulong target)
    {
        if (target == me.state.guid)
            return null;
        auto other = melee.playerOnMap(target);
        if (other is null)
            return null;
        return canAttack(melee.relatingNow(), other.melee.relatingNow(), env.clientData,
            groups.sameGroup(me.state.guid, other.state.guid)) ? other : null;
    }

    /// Whether effect `i` of the spell picks its targets in an area (around a point, in a cone, the party).
    bool isAreaTarget(const(SpellInfo)* spell, size_t i)
    {
        import std.algorithm.comparison : among;

        if (spell.casting.implicitTargetB[i] == ImplicitTarget.enumUnitsRaidWithinCasterRange && scripts.rule(spell.id).harmsFriendsAround)
            return true;
        if (tiredMark(spell.id)) // (Bloodlust: nobody at all, with all of them tired)
            return true;
        with (ImplicitTarget)
            return spell.implicitTargetA[i].among(enemiesAroundSource, enemiesAroundDest, enemiesInCone, enumUnitsEnemyInCone54,
                partyAroundSource, partyInRange, friendsAroundSource, friendsAroundDest, party) != 0
                || spell.casting.implicitTargetB[i].among(enemiesAroundSource, enemiesAroundDest, enemiesInCone,
                enumUnitsEnemyInCone54,
                partyAroundSource, partyInRange, friendsAroundSource, friendsAroundDest) != 0;
    }

    /// Whether this player may hurt the creature with an area or chained spell (alive,
    /// attackable, neutral ones too).
    package(dmangos.world) bool spellEnemy(Creature creature)
    {
        return creature.alive && creature.ai !is null && canAttack(melee.relatingNow(), melee.relatingOf(creature), env.clientData);
    }

    /**
     * `TARGET_UNIT_RAID_AND_CLASS` (61: the Greater Blessings): "all members of the raid or group that share the same
     * class with the target" (their tooltips), within the effect's radius of the caster; the target alone outside one.
     */
    package(dmangos.world) ulong[] classRaid(const(SpellInfo)* spell, size_t i, ulong target)
    {
        if (!target)
            target = me.state.guid;
        const chosen = me.map.unit(target);
        if (!chosen || chosen.kind != UnitKind.player || chosen.session.state is null)
            return [target];
        const classId = chosen.session.state.classId;
        auto group = groups.of(me.state.guid);
        if (group is null || !group.isMember(target))
            return [target];
        const reach = radius(*spell, i, env.clientData);
        const at = me.state.position;
        ulong[] found;
        foreach (ref slot; group.members)
            if (auto member = me.map.find(slot.guid))
                if (member.state.classId == classId && member.state.alive
                        && (reach <= 0 || member.state.position.distanceSq(at) <= reach * reach))
                    found ~= slot.guid;
        return found.length ? found : [target];
    }

    /// The nearest living creature within the spell's range (at least 5 yards) of an entry
    /// `spell_script_target` gives the spell; 0 if none.
    package(dmangos.world) UnitRef scriptTargetNear(const(SpellInfo)* spell, const(uint)[] entries, bool acrossNodes)
    {
        import dmangos.world.spells.scripttargets : namedCreatureRange, nearestNamedCreature;

        return nearestNamedCreature(me.map, me.state.position, namedCreatureRange(*spell, env.clientData),
            entries, 0, acrossNodes, (ulong guid) => me.map.questSpawnVisible(me.state, guid),
            env.worldData.spellScriptDeadTargets.get(spell.id, null));
    }

    /// Whether `spell` is for a creature or an object near the caster that its `spell_script_target` rows name, and none is
    /// there: it fails before it costs anything (Orwin's Shovel away from the mound, a troll's corpse out of reach).
    package(dmangos.world) bool namedIsMissing(const(SpellInfo)* spell)
    {
        import dmangos.world.spells.damage : namedCreatureShape;

        const effect = spells.remoteSpells.namedCreatureRouting(spell);
        if (effect < 3 && namedCreatureShape(*spell, effect) == ImplicitTarget.unitScriptNearCaster)
        {
            const entries = spells.remoteSpells.namedCreatureEntries(spell, effect);
            return entries.length && !scriptTargetNear(spell, entries, acrossNodes: true);
        }
        bool named;
        foreach (i; 0 .. 3)
        {
            if (spells.remoteSpells.namedGameObjectRouting(spell, i) != ImplicitTarget.gameobjectScriptNearCaster)
                continue;
            named = true;
            Position center;
            if (spells.remoteSpells.namedGameObjectTargets(me.map, spell, i, ImplicitTarget.gameobjectScriptNearCaster,
                    me.state.position, center, (ulong guid) => me.map.questSpawnVisible(me.state, guid)).length)
                return false;
        }
        return named;
    }

    /// The creature an effect names near the caster, else the caster; false if only its spell's other effects name one
    /// (`spellNames`) and none was found.
    package bool namedNear(const(SpellInfo)* spell, const(uint)[] entries, bool spellNames, out ulong[] targets)
    {
        const near = scriptTargetNear(spell, entries, acrossNodes: false).combatGuid;
        if (!near && spellNames && !entries.length)
            return false;
        targets = [near ? near : me.state.guid];
        return true;
    }

    /// The creatures of `entries` where a scripted spell falls (the Gift of the Harvester), never its caster; false if
    /// there are none.
    package bool namedAtDestination(const(SpellInfo)* spell, size_t i, const ref SpellTargets aim,
        const(uint)[] entries, out ulong[] targets)
    {
        import dmangos.world.spells.scripttargets : localScriptDestinationTargets;

        targets = scriptHooks.pickTargets(spell, i, localScriptDestinationTargets(me.map, me.state.position,
            env.clientData, env.worldData, *spell, i, aim, entries, scripted: true));
        return targets.length > 0;
    }

    /// Whether Bloodlust or Heroism (`spell`) takes `other`: not one Sated or Exhausted.
    private bool fresh(Target)(Target other, uint spell)
    {
        static if (isWotlk)
            if (const tired = tiredMark(spell))
                return other.state is null || other.state.auras.find(tired) is null;
        return !other.spells.cooldowns.isSated()
            || other.state.auras.find(spell, me.state.guid) !is null; // (this cast's other effects)
    }

    /**
     * The area targets: the enemies (creatures, and players it may fight)
     * within the effect's radius of the caster, of the destination, or in a cone in front (60 degrees
     * to either side); or the party members (and itself) within the radius. Empty for other targets.
     */
    ulong[] areaTargets(const(SpellInfo)* spell, size_t i, const ref SpellTargets targets, bool remoteEnemies = false)
    {
        import std.math : atan2, PI;
        import dmangos.world.spells.scripttargets : excludedAreaTarget;

        const a = spell.implicitTargetA[i], b = spell.casting.implicitTargetB[i];
        ImplicitTarget kind = b != ImplicitTarget.none && isAreaTargetKind(b) ? b : a;
        const raidDamage = b == ImplicitTarget.enumUnitsRaidWithinCasterRange && scripts.rule(spell.id).harmsFriendsAround;
        if (raidDamage) kind = b;
        // An effect's first target 56 (`TARGET_UNIT_CASTER_AREA_RAID`): the raid around the caster, 3.3.5a's and
        // Forever's group buffs (Battle Shout, Gift of the Wild, Bloodlust)
        const raidAround = a == ImplicitTarget.enumUnitsRaidWithinCasterRange && b == ImplicitTarget.none;
        if (kind == ImplicitTarget.enumUnitsEnemyInCone54)
            kind = ImplicitTarget.enemiesInCone; // the other cone of enemies in front (`TARGET_ENUM_UNITS_ENEMY_IN_CONE_54`)
        if (!isAreaTargetKind(kind) && !raidDamage && !raidAround)
            return null;
        const r = spells.spellMod(SpellModOp.radius, spell, radius(*spell, i, env.clientData));
        if (r <= 0)
            return null;
        if (isDeathPact(spell)) // just the Death Knight's undead minion (3.3.5a), not its party
        {
            const minion = deathPactMinion(me.map, me.state.guid, me.state.position, r);
            return minion ? [minion] : null;
        }
        Position center = me.state.position;
        if ((kind == ImplicitTarget.enemiesAroundDest || kind == ImplicitTarget.friendsAroundDest)
            && (targets.mask & TargetFlags.destLocation))
            center = Position(targets.dest[0], targets.dest[1], targets.dest[2]);
        else if (kind == ImplicitTarget.enemiesAroundSource && (targets.mask & TargetFlags.sourceLocation))
            center = Position(targets.source[0], targets.source[1], targets.source[2]); // a trap's place
        // The target and its party (Prayer of Fortitude, Arcane Brilliance, Gift of the Wild: `TARGET_UNIT_FRIEND_AND_PARTY`),
        // around it.
        ulong partyOf = me.state.guid;
        if (kind == ImplicitTarget.unitFriendAndParty && targets.unit && targets.unit != me.state.guid)
            if (auto friend = me.map.find(targets.unit))
            {
                partyOf = targets.unit;
                center = friend.state.position;
            }
        import dmangos.world.spells.scripttargets : inSpellCone, spellCone;

        const coneDegrees = spellCone(env.worldData, spell.id);
        const seen = needsLineOfSight(*spell); // only what its centre sees (Ex2 0x4: anything there)
        bool within(Position p)
        {
            if (p.distanceSq(center) > r * r || (seen && !me.map.inLineOfSight(center, p)))
                return false;
            if (kind != ImplicitTarget.enemiesInCone)
                return true;
            auto origin = center;
            origin.orientation = me.state.position.orientation;
            return inSpellCone(origin, p, coneDegrees);
        }

        ulong[] found;
        // The friends about the player and not the player itself (`SpellRule.harmsFriendsAround`).
        if (raidDamage || ((kind == ImplicitTarget.friendsAroundDest || kind == ImplicitTarget.friendsAroundSource) && scripts.rule(spell.id).harmsFriendsAround))
        {
            foreach (who; me.map.near(center, r))
            {
                const guid = who.state.guid;
                if (guid != me.state.guid && who.state.alive && within(who.state.position) && assistable(guid)
                        && (!raidDamage || groups.sameGroup(me.state.guid, guid)))
                    found ~= guid;
            }
            return found;
        }
        with (ImplicitTarget) if (kind == enemiesAroundSource || kind == enemiesAroundDest || kind == enemiesInCone)
        {
            import dmangos.world.spells.scripttargets : unitsInArea;

            const excluded = excludedAreaTarget(spell.id, i, targets.unit);
            // Its enemies there: the creatures it may hurt, and the players it may fight (a duel's, an enemy faction's).
            bool enemy(UnitRef u)
            {
                if ((seen && !me.map.inLineOfSight(center, u.position))
                        || (spell.id == wanderingPlague && heldTillDamaged(*u.auraSet)))
                    return false;
                if (u.kind == UnitKind.creature)
                    return spellEnemy(u.creature);
                auto other = enemyPlayer(u.combatGuid);
                return other !is null && other.state.alive;
            }
            auto coneFrom = center;
            coneFrom.orientation = me.state.position.orientation;
            found = unitsInArea(me.map, center, r, kind == ImplicitTarget.enemiesInCone, coneDegrees, coneFrom, excluded,
                &enemy);
            if (remoteEnemies)
                foreach (object; me.map.objectsNear(center, r))
                {
                    auto replica = cast(Replica) object;
                    if (object.guid != excluded && remoteEnemy(replica) && within(replica.position))
                        found ~= replica.guid;
                }
            import dmangos.world.spells.scripttargets : mostAffected;

            return mostAffected(me.map, found, spell.casting.maxAffectedTargets, targets.unit, center);
        }
        // The party (or every friend, here the party too) within the radius, itself included: in a raid, its own
        // subgroup's (`Spell::SetTargetMap`'s party targets). Anniversary's Bloodlust and Heroism: the whole raid's,
        // but for one Sated by another's (`classic_changes.raid_wide_bloodlust`); target 56's, the whole raid's.
        const raidWide = raidAround || env.settings.classicChanges.raidWide(spell.id) || isWildGrowth(spell);
        bool takes(ulong guid)
        {
            if (!raidWide)
                return true;
            auto other = players.onlinePlayer(guid);
            return other is null || fresh(other, spell.id);
        }
        if (takes(partyOf))
            found ~= partyOf;
        if (auto group = groups.of(partyOf))
        {
            const subGroup = group.subGroupOf(partyOf);
            foreach (ref slot; group.members)
                if (slot.guid != partyOf && (raidWide || slot.subGroup == subGroup))
                    if (auto member = me.map.find(slot.guid))
                        if (within(member.state.position) && takes(slot.guid))
                            found ~= slot.guid;
        }
        return neediest(spell, found, targets.unit, mostHelped(spell));
    }

    /// 3.3.5a's Wild Growth (the druid family's second word's 0x400_0000): "Heals up to $s3 friendly party or raid
    /// members within $a1 yards of the target" (its tooltip).
    private static bool isWildGrowth(const(SpellInfo)* spell)
    {
        enum uint druid = 7;
        enum ulong wildGrowth = 0x400_0000_0000_0000;
        return isWotlk && spell.casting.spellFamilyName == druid && (spell.casting.spellFamilyFlags & wildGrowth);
    }

    /// How many friends 3.3.5a's `spell` helps at most (its tooltip; 0: as many as it reaches): Wild Growth $s3 (and its
    /// glyph's); Circle of Healing five, six with its glyph; Divine Hymn (64844) and Hymn of Hope (64904) three.
    private uint mostHelped(const(SpellInfo)* spell)
    {
        import dmangos.world.spells.classspells : ofFamily, SpellFamily;
        import dmangos.world.spells.glyphs : glyph;

        enum uint divineHymn = 64_844, hymnOfHope = 64_904;
        if (!isWotlk)
            return 0;
        if (isWildGrowth(spell))
            return spell.simpleValue(2) + (me.state.auras.find(62_970) !is null);
        if (ofFamily(spell, SpellFamily.priest, 0x1000_0000)) // (Circle of Healing)
            return 5 + glyph(character, 55_675);
        return spell.id == divineHymn || spell.id == hymnOfHope ? 3 : 0;
    }

    /// Of `found`, the `most` (0: all) that need `spell` most: its `target`, then the lowest shares of health (of mana for Hymn
    /// of Hope's "low mana friendly party or raid targets"). (TrinityCore's scripts pick so too.)
    private ulong[] neediest(const(SpellInfo)* spell, ulong[] found, ulong target, uint most)
    {
        import std.algorithm.sorting : sort;

        import dmangos.world.core.defines : Power;

        enum uint hymnOfHope = 64_904;
        if (!most || found.length <= most)
            return found;
        float share(ulong guid)
        {
            if (guid == target)
                return -1;
            auto unit = me.map.unit(guid);
            if (spell.id == hymnOfHope)
                return unit && unit.fields.maxPower(Power.mana)
                    ? float(unit.fields.power(Power.mana)) / unit.fields.maxPower(Power.mana) : 2;
            return unit && unit.fields.maxHealth ? float(unit.fields.health) / unit.fields.maxHealth : 2;
        }
        found.sort!((a, b) => share(a) < share(b));
        return found[0 .. most];
    }

    static bool isAreaTargetKind(uint kind)
    {
        import std.algorithm.comparison : among;

        with (ImplicitTarget)
            return kind.among(enemiesAroundSource, enemiesAroundDest, enemiesInCone, enumUnitsEnemyInCone54,
                partyAroundSource, partyInRange, friendsAroundSource, friendsAroundDest, party, unitFriendAndParty) != 0;
    }

    /// Whether the caster may help `guid`, dead or not (`assistable` asks a live one); false if it is not here.
    package(dmangos.world) bool assistableBody(ulong guid)
    {
        auto unit = me.map.unit(guid);
        return unit && !canAttack(melee.relatingNow(), unit.relating(), env.clientData,
            groups.sameGroup(me.state.guid, guid));
    }

    package(dmangos.world) bool assistable(ulong guid)
    {
        auto unit = me.map.unit(guid);
        return unit && unit.alive && !canAttack(melee.relatingNow(), unit.relating(), env.clientData,
            groups.sameGroup(me.state.guid, guid));
    }

    package(dmangos.world) bool remoteEnemy(Replica target)
    {
        if (target is null || target.owner == env.node
            || (target.fields.type != TypeId.player && target.fields.type != TypeId.unit))
            return false;
        if (target.fields.type == TypeId.player && (players.onlinePlayer(target.guid) !is null || dueling.duelingWith(target.guid)))
            return false;
        const other = target.unitRelations(env.clientData);
        return other.alive && canAttack(melee.relatingNow(), other, env.clientData,
            groups.sameGroup(me.state.guid, target.guid));
    }

    /// From `first`, jump to the most injured eligible player (or pet of one) within reach of the previous target.
    SpellJump[] friendlyChainTargets(ulong first, uint count, Group group)
    {
        import dmangos.world.spells.damage : spellJumpRadius;

        const initial = me.map.unit(first);
        if (!initial)
            return null;
        SpellJump[] chain = [SpellJump(first, initial.position)];
        // A Grounding Totem takes the whole spell: "will redirect one harmful spell cast on a nearby party member to
        // itself" (8177's tooltip)
        enum uint groundingTotem = 5925;
        if (auto totem = me.map.creatureAt(first))
            if (totem.template_.entry == groundingTotem)
                return chain;
        bool[ulong] taken = [first: true];
        const caster = melee.relatingNow();
        foreach (_; 0 .. count)
        {
            const at = chain[$ - 1].position;
            SpellJump next;
            uint largestDeficit;
            void consider(SpellJump candidate, uint deficit)
            {
                if (deficit > largestDeficit)
                {
                    largestDeficit = deficit;
                    next = candidate;
                }
            }
            foreach (other; me.map.playersNear(at, spellJumpRadius))
            {
                const guid = other.combatGuid;
                if (guid in taken || (group !is null && !group.isMember(guid)) || !assistable(guid))
                    continue;
                consider(SpellJump(guid, other.position), other.session.state.missingHealth);
            }
            // The pets of those it may jump to, as they are (audit 2026-12-01, R08).
            foreach (creature; me.map.creaturesNear(at, spellJumpRadius))
            {
                const owner = creature.petOwner;
                if (!owner || !creature.alive || creature.guid in taken || (group !is null && !group.isMember(owner))
                        || !assistable(owner) || !assistable(creature.guid))
                    continue;
                const most = creature.values.maxHealth, left = creature.values.health;
                consider(SpellJump(creature.guid, creature.position), most > left ? most - left : 0);
            }
            if (group !is null && cluster.sendPartyHeal !is null)
                foreach (object; me.map.objectsNear(at, spellJumpRadius))
                {
                    auto replica = cast(Replica) object;
                    if (replica is null || replica.owner == env.node || replica.fields.type != TypeId.player)
                        continue;
                    const guid = replica.guid;
                    if (guid in taken || !group.isMember(guid) || players.onlinePlayer(guid) !is null || dueling.duelingWith(guid))
                        continue;
                    if (!canAttack(caster, replica.playerRelations(env.clientData), env.clientData, sameGroup: true))
                        consider(SpellJump(guid, replica.position, replica.owner), replica.missingHealth);
                }
            if (!next.target)
                break;
            chain ~= next;
            taken[next.target] = true;
        }
        return chain;
    }

    /// The targets effect `i` of `spell` jumps to, its first one too: its `EffectChainTarget` with the player's
    /// `SPELLMOD_JUMP_TARGETS` (Glyph of Chain Lightning's one more).
    package(dmangos.world) int jumpsOf(const(SpellInfo)* spell, size_t i)
    {
        import dmangos.world.spells.glyphs : sunderTargets;

        return spells.spellMod(SpellModOp.jumpTargets, spell, cast(int) spell.casting.chainTarget[i])
            + sunderTargets(character, spell);
    }

    /**
     * Pick the closest eligible enemy to the last target, sharing the count across nodes: creatures and players here
     * (Cleave's and Multi-Shot's second target a player too: audit 2026-12-01, R01), and with `elsewhere` (a magic
     * chain, which can go on across nodes: Chain Lightning) players other nodes simulate.
     */
    SpellJump[] chainTargets(ulong first, uint count, bool elsewhere)
    {
        import dmangos.world.spells.damage : spellJumpRadius;

        const initial = me.map.unit(first);
        if (!initial)
            return null;
        SpellJump[] chain = [SpellJump(first, initial.position)];
        bool[ulong] taken = [first: true];
        foreach (_; 0 .. count)
        {
            const at = chain[$ - 1].position;
            SpellJump next;
            float best = spellJumpRadius ^^ 2;
            void consider(ulong guid, Position p, ushort peer = 0)
            {
                const d = p.distanceSq(at);
                if (d <= best && guid !in taken)
                {
                    best = d;
                    next = SpellJump(guid, p, peer);
                }
            }
            foreach (creature; me.map.creaturesNear(at, spellJumpRadius))
                if (spellEnemy(creature))
                    consider(creature.guid, creature.position);
            foreach (other; me.map.playersNear(at, spellJumpRadius))
                if (other.alive && !other.session.transferring && enemyPlayer(other.combatGuid) !is null)
                    consider(other.combatGuid, other.position);
            if (elsewhere)
            {
                if (cluster.sendAreaDamage !is null)
                    foreach (object; me.map.objectsNear(at, spellJumpRadius))
                    {
                        auto replica = cast(Replica) object;
                        if (remoteEnemy(replica))
                            consider(replica.guid, replica.position, replica.owner);
                    }
            }
            if (!next.target)
                break;
            chain ~= next;
            taken[next.target] = true;
        }
        return chain;
    }
}
