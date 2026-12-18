/**
 * What a player's spells summon beside pets and totems (CMaNGOS's `Spell::EffectSummon`, `EffectSummonGuardian`,
 * `EffectSummonObjectWild`): guardians, and objects nobody owns.
 *
 * A guardian (`SPELL_EFFECT_SUMMON_GUARDIAN`: the engineers' dragonlings, target dummies, the Explosive Sheep, the
 * Battle Chicken; `SPELL_EFFECT_SUMMON`, one, and not while a pet is out) is a creature of the effect's entry with
 * its owner's faction, player-controlled and created by it (`UNIT_FIELD_SUMMONEDBY`, `UNIT_FIELD_CREATEDBY`,
 * `UNIT_CREATED_BY_SPELL`), for the spell's duration; as many as the effect's value, the first at the spell's
 * destination (others around it within the effect's radius) or two yards from the caster. It keeps its own AI (its
 * EventAI or script: a dummy's taunt, a sheep running at the enemy), follows its owner (`GuardianAI`: a yard and a
 * half to its left), and joins its owner's fight when it is not fighting (`getAttackerForHelper`). Its kills are
 * its owner's. Its level is its template's range clamped to the owner's level, or an engineering trinket's skill
 * divided by five; `SPELL_EFFECT_SUMMON`'s is the owner's own. Casting the spell again sends the guardians of its
 * entry away and summons none, unless the spell has a duration and a category (`FindGuardianWithEntry`). They go
 * with their owner off the map or out of the game; at its death those not fighting (`RemoveGuardians`).
 *
 * A wild object (`SPELL_EFFECT_SUMMON_OBJECT_WILD`: picnic blankets, firework launchers, quest objects) stands at the
 * destination or beside the caster, facing as it does, for the spell's duration (for good without one); it has no
 * owner, so anyone may use it.
 */
module dmangos.world.creatures.guardians;

import std.typecons : Flag, No, Yes;

import dmangos.world.creatures.creature : Creature, TempSpawnType;
import dmangos.world.core.map : Map;
import dmangos.world.objects.movement : Position;
import dmangos.clientversion : isTbc, isWotlk;
import dmangos.world.combat.duelhandlers : Dueling;
import dmangos.world.combat.relations : mirrorPvpByte;
import dmangos.world.core.map : MapObject;
import dmangos.world.creatures.petrules : npcRuneWeapon, runeWeaponComes;
/// `UNIT_BYTE2_FLAG_SUPPORTABLE | UNIT_BYTE2_FLAG_UNK5`: a guardian's misc flags (healable, its debuffs as a pet's).
enum ubyte guardianMiscFlags = 0x08 | 0x20;

/// Where a guardian follows: a yard and a half, a quarter turn left of its owner (`GuardianAI`).
enum float guardianFollowDistance = 1.5f, guardianFollowAngle = 1.5707964f;

/**
 * A guardian's level (`EffectSummonGuardian`): its template's `minLevel` .. `maxLevel` clamped to the owner's level,
 * or for an engineering trinket the owner's engineering skill divided by five.
 */
uint guardianLevel(uint ownerLevel, uint minLevel, uint maxLevel, bool engineeringTrinket, uint engineering)
    pure nothrow @nogc @safe
{
    if (engineeringTrinket && engineering)
        return engineering / 5;
    const capped = ownerLevel < maxLevel ? ownerLevel : maxLevel;
    return capped > minLevel ? capped : minLevel;
}

unittest
{
    assert(guardianLevel(30, 47, 47, false, 0) == 47, "a dragonling: its template's");
    assert(guardianLevel(60, 1, 1, false, 0) == 1, "the chicken");
    assert(guardianLevel(35, 30, 40, false, 0) == 35 && guardianLevel(50, 30, 40, false, 0) == 40);
    assert(guardianLevel(60, 47, 47, true, 225) == 45, "an engineering trinket: by the skill");
    assert(guardianLevel(60, 47, 47, true, 0) == 47);
}

/**
 * Whether casting a guardian's spell again, with guardians of its entry out, summons new ones after sending those away:
 * only a spell with both a duration and a category (one whose cooldown is shorter than its guardians' time).
 */
bool resummonsGuardians(uint durationIndex, uint category) pure nothrow @nogc @safe
{
    return durationIndex != 0 && category != 0;
}

unittest
{
    assert(!resummonsGuardians(0, 0) && !resummonsGuardians(3, 0) && resummonsGuardians(3, 4));
}

/// See the module documentation.
/// A creature summoned for its summoner (`WorldContext.summonCreature`), and one's level set (`setCreatureLevel`).
private alias Summoner = Creature delegate(Map, uint, Position, TempSpawnType, uint, ulong);
private alias LevelSetter = void delegate(Creature, uint); /// ditto

final class Guardians
{
    import dmangos.world.creatures.pethandlers : Pets;
    import dmangos.world.spells.spellhandlers : Spells;
    import dmangos.world.character.roles : peer, PlayerPresence;
    import dmangos.world.character : Character;
    import dmangos.world.session : Handles, WorldState;

    import dmangos.world.core.worldenvironment : WorldEnvironment;

    private PlayerPresence me;
    private Character character; // the whole player, for what takes it
    // The player's other parts it calls (`handPeers`).
    @peer private
    {
        Pets pets;
        Spells spells;
    }

    private WorldEnvironment env;

    private Summoner summonCreature;

    private LevelSetter setCreatureLevel;

    ///
    this(Character me, WorldEnvironment env, Summoner summonCreature, LevelSetter setCreatureLevel)
    {
        this.me = me;
        this.character = me;
        this.env = env;
        this.summonCreature = summonCreature;
        this.setCreatureLevel = setCreatureLevel;
    }

    import std.math : cos, sin, sqrt;
    import std.random : uniform01;
    import dmangos.world.creatures.creature : Creature, TempSpawnType;
    import dmangos.world.core.defines : UnitFlags;
    import dmangos.world.creatures.guardians : guardianFollowAngle, guardianFollowDistance, guardianLevel, guardianMiscFlags,
        resummonsGuardians;
    import dmangos.world.creatures.motion : FollowMovement;
    import dmangos.world.spells.foreverrules : hawkCreature;
    import dmangos.world.objects.movement : Position;
    import dmangos.world.spells.casting : duration, radius, SpellTargets, TargetFlags;
    import dmangos.world.spells : SpellInfo;
    import dmangos.protocol.updatefields;

    package ulong[] guardians_; /// the guardians out (`m_guardianPets`)

    /// The guardians out and alive here.
    package(dmangos.world) Creature[] ownGuardians()
    {
        Creature[] found;
        foreach (guid; guardians_)
            if (auto c = cast(Creature) me.map.findObject(guid))
                if (c.alive)
                    found ~= c;
        return found;
    }

    /**
     * `SPELL_EFFECT_SUMMON_GUARDIAN` (`summonOne`: `SPELL_EFFECT_SUMMON`, one at the owner's level, none while a pet
     * is out): effect `i` of `spell`, `value` of them. Those that came.
     */
    package(dmangos.world) Creature[] summonGuardianEffect(const(SpellInfo)* spell, size_t i, int value, const ref SpellTargets targets,
        bool triggered, uint castItemEntry, bool summonOne)
    {
        import dmangos.world.core.defines : InventoryType;
        import dmangos.world.spells.spawning : summonCount;

        const entry = cast(uint) spell.miscValue[i];
        const t = entry in env.worldData.creatureTemplates;
        // (one summoned as a pet is, while none is out; not a vehicle: 3.3.5a's are summoned as vehicles,
        // `SummonProperties.dbc` title 9, a siege engine built beside a hunter's pet; nor any other there: a Death
        // Knight's gargoyle and rune weapon come beside its ghoul)
        const vehicle = isWotlk || env.worldData.npcs !is null && env.worldData.npcs.vehicles.vehicleOf.get(entry, 0);
        if (t is null || (summonOne && !vehicle && pets.ownPet !is null))
            return null;
        // Cast again: the ones of its entry go, and unless it may summon anew, that is all.
        if (!summonOne && !triggered)
        {
            bool found;
            foreach (g; ownGuardians())
                if (g.template_.entry == entry)
                {
                    unsummonGuardian(g.guid);
                    found = true;
                }
            if (found && !resummonsGuardians(spell.casting.durationIndex, spell.category))
                return null;
        }
        uint level = me.state.level;
        if (!summonOne)
        {
            enum uint skillEngineering = 202;
            const item = castItemEntry ? castItemEntry in env.worldData.items : null;
            const trinket = item !is null && item.requiredSkill == skillEngineering
                && item.inventoryType == InventoryType.trinket;
            // (3.3.5a: every guardian at its owner's level: TrinityCore 3.3.5 `Spell::SummonGuardian`)
            level = guardianLevel(me.state.level, isWotlk ? 1 : t.minLevel, isWotlk ? uint.max : t.maxLevel, trinket,
                trinket ? me.state.skillRank(skillEngineering) : 0);
        }
        const ms = spells.modDuration(spell, duration(*spell, env.clientData, me.state.level));
        const count = summonOne ? 1 : summonCount(value);
        const spread = radius(*spell, i, env.clientData);
        const hawk = entry == hawkCreature; // (a Forever realm's Summon Hawk: tools/forever/worlddb.py)
        SpellTargets at = targets; // (a hawk dives at its enemy: 53, the caster's target's spot)
        if (hawk)
        {
            sendHawksAway();
            if (auto enemy = me.map.unit(targets.unit))
            {
                at.dest = [enemy.position.x, enemy.position.y, enemy.position.z];
                at.mask |= TargetFlags.destLocation;
            }
        }
        // Snake Trap's snakes go for the one who sprang it ("release several venomous snakes to attack the first enemy
        // to approach": TrinityCore issue 21847); its effect is 45145 on 2.4.3, 57879 on 3.3.5a. A Death Knight's
        // gargoyle "bombards the target" (49206's tooltip).
        enum uint gargoyle = 27_829;
        enum uint snakeTrapEffect = isWotlk ? 57_879 : 45_145;
        const snakes = isTbc && spell.id == snakeTrapEffect;
        Creature[] made;
        foreach (n; 0 .. count)
            if (auto g = makeGuardian(spell, entry, guardianSpot(at, n, spread), level, ms))
            {
                made ~= g;
                if (isWotlk && entry == npcRuneWeapon)
                    runeWeaponComes(g, character, targets.unit);
                if (hawk)
                    hawkDives(g, targets.unit);
                if ((snakes || entry == gargoyle) && targets.unit && g.ai !is null && g.ai.combatTarget(targets.unit).alive)
                    g.ai.attackedBy(g.ai.combatTarget(targets.unit));
            }
        pets.checkpointSummons(Yes.immediate);
        return made;
    }

    /// A hawk comes: of its hunter's hawks, the oldest go so that two are out with it (`hawksKept`).
    private void sendHawksAway()
    {
        import dmangos.world.spells.foreverrules : hawksKept;

        ulong[] hawks;
        foreach (g; ownGuardians())
            if (g.template_.entry == hawkCreature)
                hawks ~= g.guid;
        foreach (guid; hawks[0 .. $ - hawksKept(hawks.length)])
            unsummonGuardian(guid);
    }

    /**
     * Our hawk `g` (Summon Hawk's: "continuing its assault"): its blows by its hunter's ranged attack power
     * (`hawkBlows`), and it fights the dive's `enemy` at once.
     */
    private void hawkDives(Creature g, ulong enemy)
    {
        import dmangos.world.spells.foreverrules : hawkBlows;

        const rap = me.state.stats.rangedAttackPower;
        g.values.addMainHandBlows((uint swingMs) => hawkBlows(rap, swingMs));
        me.map.flushObjectChanges(g);
        if (enemy && g.ai !is null)
        {
            auto foe = g.ai.combatTarget(enemy);
            if (foe.alive)
                g.ai.attackedBy(foe);
        }
    }

    /// Where guardian `n` stands: the first at the destination, the others around it within `spread`; without one,
    /// two yards from the caster.
    private Position guardianSpot(const ref SpellTargets targets, int n, float spread)
    {
        const here = me.state.position;
        if (!(targets.mask & TargetFlags.destLocation))
        {
            auto at = Position(here.x + 2 * cos(here.orientation), here.y + 2 * sin(here.orientation), here.z, here.orientation);
            const ground = me.map.groundHeight(at.x, at.y, here.z + 2, No.swim);
            if (ground > -100_000 && (ground - at.z) ^^ 2 < 25)
                at.z = ground;
            return at;
        }
        auto at = Position(targets.dest[0], targets.dest[1], targets.dest[2], here.orientation);
        if (n > 0 && spread > 0)
        {
            import std.math : PI;

            const angle = uniform01(me.map.random) * 2 * PI, d = sqrt(uniform01(me.map.random)) * spread;
            at.x += d * cos(angle);
            at.y += d * sin(angle);
            const ground = me.map.groundHeight(at.x, at.y, at.z + 2, No.swim);
            if (ground > -100_000)
                at.z = ground;
        }
        return at;
    }

    package(dmangos.world) bool summonStaffHelper(uint entry, uint seconds)
    {
        if (!me.state.alive || !seconds || seconds > int.max / 1000)
            return false;
        const targets = SpellTargets.init;
        if (!makeGuardian(null, entry, guardianSpot(targets, 0, 0), me.state.level,
            cast(int) seconds * 1000))
            return false;
        pets.checkpointSummons(Yes.immediate);
        return true;
    }

    /// One guardian of `entry` at `at`, for `ms` (0: until it dies).
    private Creature makeGuardian(const(SpellInfo)* spell, uint entry, Position at, uint level, int ms)
    {
        auto g = summonCreature(me.map, entry, at, ms > 0 ? TempSpawnType.timedOrCorpse : TempSpawnType.corpse,
            ms > 0 ? ms : 0, me.state.guid);
        if (g is null)
            return null;
        if (level != g.values.level)
            setCreatureLevel(g, level);
        static if (isWotlk)
        {
            import dmangos.world.creatures.summonstats : scaleGuardian;

            scaleGuardian(g, character, level);
        }
        ref v = g.values;
        const faction = me.state.values.factionTemplate;
        v.setFactionTemplate(faction);
        g.factionTemplate = env.clientData.factionTemplates.lookup(faction);
        enum uint copied = UnitFlags.playerControlled | UnitFlags.pvp | UnitFlags.immuneToPlayer | UnitFlags.immuneToNpc;
        v.set!UNIT_FIELD_FLAGS(g.template_.unitFlags | (me.state.values.unitFlags & copied));
        v.set!UNIT_NPC_FLAGS(g.template_.npcFlags);
        v.set!UNIT_CREATED_BY_SPELL(spell is null ? 0 : spell.id);
        v.set!UNIT_FIELD_SUMMONEDBY(me.state.guid);
        v.set!UNIT_FIELD_CREATEDBY(me.state.guid);
        v.setByte!UNIT_FIELD_BYTES_2(1, isWotlk ? 0 : guardianMiscFlags);
        mirrorPvpByte(v, me.state.values.get!PLAYER_FLAGS);
        g.guardianOwner = me.state.guid;
        g.controllerPlayerFlags = me.state.values.get!PLAYER_FLAGS;
        g.generator = new FollowMovement(me.state.guid, guardianFollowDistance, guardianFollowAngle);
        me.map.flushObjectChanges(g);
        guardians_ ~= g.guid;
        Dueling.duelToCreatures(character); // its owner's duel, if one is on
        return g;
    }

    /// The totem (its guid) that called forth the elemental `entry`, if it stands: it stays by it, not by the shaman.
    package(dmangos.world) ulong elementalsTotem(uint entry)
    {
        enum uint earthElemental = 15_352, fireElemental = 15_438, earthTotem = 15_430, fireTotem = 15_439;
        if (entry != earthElemental && entry != fireElemental)
            return 0;
        foreach (totem; pets.ownTotems())
            if (totem.template_.entry == (entry == earthElemental ? earthTotem : fireTotem))
                return totem.guid;
        return 0;
    }

    /// 2.4.3: "This pet will now leash back to its totem when pulled beyond 50 yards away" (patch 2.4.3's Earth and Fire
    /// Elemental Totem).
    package void leashElementals()
    {
        enum float leash = 50;
        static if (isTbc)
            foreach (g; ownGuardians())
                if (g.ai !is null && g.ai.inCombat)
                    if (auto totem = cast(Creature) me.map.findObject(elementalsTotem(g.template_.entry)))
                        if (totem.position.distanceSq(g.position) > leash ^^ 2)
                            g.ai.evadeWithLinked();
    }

    /// The ghoul that Raise Ally's `spell` makes of a dead ally at `at`, at this Death Knight's level; null if none.
    package Creature risenAlly(const(SpellInfo)* spell, Position at)
    {
        import dmangos.world.core.defines : Power;

        auto ghoul = makeGuardian(spell, cast(uint) spell.miscValue[0], at, me.state.level,
            duration(*spell, env.clientData, me.state.level));
        if (ghoul !is null)
            ghoul.values.setByte!UNIT_FIELD_BYTES_0(3, Power.energy); // its claws cost energy
        return ghoul;
    }

    /// The guardian `guid` goes.
    private void unsummonGuardian(ulong guid)
    {
        import std.algorithm.mutation : remove;

        me.map.removeObject(guid);
        guardians_ = guardians_.remove!(g => g == guid);
    }

    /**
     * The guardians go: all of them (`force`: the owner leaves the map or the game), or those not fighting (it died,
     * `Unit::RemoveGuardians`).
     */
    package(dmangos.world) void removeGuardians(bool force)
    {
        if (me.map is null)
            return;
        foreach (guid; guardians_.dup)
        {
            auto g = cast(Creature) me.map.findObject(guid);
            if (g is null || force || g.ai is null || !g.ai.inCombat)
                unsummonGuardian(guid);
        }
        if (force)
            guardians_ = null;
    }

    /// The owner fights `enemy`: each guardian not fighting yet joins in (`GuardianAI::UpdateAI`).
    package void guardiansAssist(ulong enemy)
    {
        import dmangos.world.combat.relations : canAttack;
        import dmangos.world.combat.unit : combatRelations;

        foreach (g; ownGuardians())
        {
            if (g.ai is null || g.ai.inCombat)
                continue;
            auto foe = g.ai.combatTarget(enemy);
            if (foe.alive && (foe.replica is null
                || canAttack(g.ai.relatingOf, foe.combatRelations(env.clientData), env.clientData)))
                g.ai.attackedBy(foe); // out of a fight: it starts one (`AttackStart`)
        }
    }
}

/**
 * A guardian summoned: the owner's faction and its own level range clamped, following; cast again it goes; it joins
 * its owner's fight; it goes with its owner off the map. A wild object stands by the caster.
 */
unittest
{
    import dmangos.world.creatures.creature : Creature;
    import dmangos.world.objects.gameobject : GameObject, GameObjectTemplate, GameObjectType;
    import dmangos.world.core.defines : UnitFlags;
    import dmangos.world.creatures.motion : FollowMovement;
    import dmangos.world.objects : HighGuid, makeGuid;
    import dmangos.world.spells.casting : SpellTargets, TargetFlags;
    import dmangos.world.spells.spellhandlers : testSpell;
    import dmangos.world.spells.ids : SpellEffect;
    import dmangos.world.tests.testclient;
    import dmangos.protocol.updatefields;

    auto db = newDatabase();
    auto context = newCreationContext(db);
    enum uint dragonling = 91_501, summon = 91_502, blanket = 91_503, picnic = 91_504;
    context.worldData.creatureTemplates[dragonling] = context.worldData.creatureTemplates[creatureInnkeeper];
    with (context.worldData.creatureTemplates.edit(dragonling))
    {
        entry = dragonling;
        minLevel = 30;
        maxLevel = 40;
    }
    GameObjectTemplate rug = {entry: blanket, type: GameObjectType.generic, displayId: 1, name: "Picnic Blanket"};
    context.worldData.gameObjectTemplates[blanket] = rug;
    with (context.worldData.spells)
    {
        byId[summon] = testSpell(summon, SpellEffect.summonGuardian, 1, 1);
        byId.edit(summon).miscValue[0] = dragonling;
        byId[picnic] = testSpell(picnic, SpellEffect.summonObjectWild, 1, 1);
        byId.edit(picnic).miscValue[0] = blanket;
    }
    auto anduin = loggedIn(context, db, 7, "Anduin", Position(-8949.95f, -132.49f, 83.53f, 1.97f));
    auto me = anduin.session.character;
    me.state.spells ~= [summon, picnic];
    auto map = context.map(0);
    anduin.read();
    Creature cast_(bool triggered = false)
    {
        me.spells.castSpell(context.worldData.spells.spell(summon), SpellTargets(TargetFlags.self, 0), triggered ? Yes.triggered : No.triggered, 0);
        auto out_ = me.guardians.ownGuardians();
        return out_.length ? out_[0] : null;
    }

    auto g = cast_();
    assert(g !is null && g.guardianOwner == me.state.guid);
    with (g.values)
    {
        assert(get!UNIT_FIELD_FACTIONTEMPLATE == me.state.values.factionTemplate);
        assert(get!UNIT_FIELD_SUMMONEDBY == me.state.guid && get!UNIT_FIELD_CREATEDBY == me.state.guid);
        assert(get!UNIT_CREATED_BY_SPELL == summon && get!UNIT_FIELD_LEVEL == 30, "its lowest level: the owner is 1");
        assert((get!UNIT_FIELD_FLAGS & UnitFlags.playerControlled) && getByte!UNIT_FIELD_BYTES_2(1) == guardianMiscFlags);
    }
    assert(cast(FollowMovement) g.generator !is null, "it follows its owner");
    assert(g.ai.relatingOf().playerOwned && g.ai.relatingOf().controller == me.state.guid);

    // Cast again: it goes, and (no duration and category) none comes.
    assert(cast_() is null && map.findObject(g.guid) is null);
    g = cast_();
    assert(g !is null);

    // The owner attacks: the guardian joins in.
    const innkeeper = makeGuid(HighGuid.unit, creatureInnkeeper, innkeeperSpawn);
    anduin.write(Opcode.CMSG_ATTACKSWING, ClientGuid(innkeeper));
    assert(g.ai.inCombat && g.ai.currentVictim == innkeeper, "at its owner's enemy");

    // Off the map with its owner.
    me.guardians.removeGuardians(force: true);
    assert(me.guardians.ownGuardians().length == 0 && map.findObject(g.guid) is null);

    // A wild object: beside the caster, no one's.
    me.spells.castSpell(context.worldData.spells.spell(picnic), SpellTargets(TargetFlags.self, 0), No.triggered, 0);
    GameObject found;
    map.forEachObject((MapObject o) {
        if (auto go = cast(GameObject) o)
            if (go.template_.entry == blanket)
                found = go;
    });
    assert(found !is null && found.owner == 0);
    const p = found.position, at = me.state.position;
    assert(p.distanceSq2d(at) < 4);
}
