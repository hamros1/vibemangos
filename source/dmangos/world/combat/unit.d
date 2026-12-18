/**
 * Units: players and creatures under the same rules (docs/DESIGN.md, "Players and creatures: one
 * unit core", step 2).
 *
 * A `UnitRef` is a unit on a map, whichever kind it is: a player (its session) or a creature. It is a
 * small value, made where it is needed (`Map.unit`), never kept as an object of its own. What happens
 * to a unit is written once here and branches on its kind with `final switch`, so every rule handles
 * both kinds and the compiler says so when a kind is added. A creature fights a player, a player a
 * creature, a player a player and a pet a creature through the same code.
 *
 * `dealDamage` is the one way damage reaches a unit, from a swing, a
 * spell or an aura's tick, with what follows from it on each side (fighting back, threat, tapping,
 * rage, the combat state, death and who it is credited to).
 */
module dmangos.world.combat.unit;

import std.typecons : Flag, No, Yes;

import dmangos.world.spells.auras : Aura, AuraSet, makeAura;
import dmangos.world.combat : Fighter, MeleeDamage, MeleeHitOutcome, VictimState;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.core.map : Map;
import dmangos.protocol.opcodes : Opcode;
import dmangos.world.combat.relations : Relating;
import dmangos.world.character : Character;
import dmangos.world.spells : SpellInfo;
import dmangos.scripting.api : MenuOption, QuestProgress;
import dmangos.clientversion : isTbc, isWotlk;
import dmangos.protocol.packet : Packet;
import dmangos.world.data.clientdata : ClientData;
import dmangos.world.objects : UpdateValues;
import dmangos.world.objects.movement : Position;
import dmangos.world.spells.auraapplication : periodicTick;
import dmangos.world.spells.wotlkclassrules : markOfBlood, shieldGone;
import dmangos.world.spells.classspells : seedBurstOf;
import dmangos.world.spells.glyphs : moreSoulShards;

/// What a unit is.
enum UnitKind : ubyte
{
    none,     /// no unit (not here, or not a unit)
    player,   /// a player simulated here
    creature, /// a creature here (a pet is one)
}

/// How damage came.
enum BlowKind : ubyte
{
    melee,    /// a swing
    spell,    /// a spell's direct damage
    periodic, /// an aura's tick (damage over time)
}

/// Returns a defensive proc to the attacker's node. Spell zero selects a damage shield such as Thorns.
alias SwingRetaliationReply = void delegate(uint damage, uint school, uint spell, float threatFactor);

/// The circumstances of damage: its kind, and for a swing its roll.
struct Blow
{
    BlowKind kind;
    MeleeDamage melee; /// a swing's outcome, hit flags and damage before blocks
    uint school;       /// a spell's or a tick's school index (a swing's is its own)
    float threat = 1;  /// its threat's factor by its spell's modifiers (`SPELLMOD_THREAT`; Holy Shield's 20% more)
    bool crit;         /// a spell's crit (Eye for an Eye's)
    bool convertedCrit; /// a spell's crit the victim's resilience made a hit (patch 2.0.7: its crit procs still go)
    ulong remotePlayer; /// a spell's caster, when simulated by another node
    bool remotePlayerPvP;
    SwingRetaliationReply retaliate; /// sends defensive damage back to a remote attacker
    bool threatIncludesCaster; /// a prepared strike already includes the caster's school modifier
    bool suppressCombat; /// the blow alone does not put the recipient into combat
    const(SpellInfo)* by; /// a spell's: its spell, for what procs on it (a school's Nether Protection)
    bool redirected;   /// damage was redirected or should bypass share-damage auras

    ///
    static Blow swing(const ref MeleeDamage d)
    {
        return Blow(BlowKind.melee, d, d.school);
    }

    ///
    static Blow spell(uint school = 0, bool crit = false, const(SpellInfo)* by = null)
    {
        auto blow = Blow(BlowKind.spell, MeleeDamage.init, school, 1, crit);
        blow.by = by;
        return blow;
    }

    ///
    static Blow periodic(uint school = 0)
    {
        return Blow(BlowKind.periodic, MeleeDamage.init, school);
    }
}

/// See the module documentation.
struct UnitRef
{
    UnitKind kind;
    Character session; /// a player's
    Creature creature;    /// a creature's
    Map map;              /// where it is
    imported!"dmangos.world.cluster.replication".Replica replica; /// observed across a node boundary, for proc targets

    /// The player of `session`, on its map.
    static UnitRef of(Character session)
    {
        if (session is null || session.state is null)
            return UnitRef.init;
        return UnitRef(UnitKind.player, session, null, session.currentMap);
    }

    /// `creature`, on `map`.
    static UnitRef of(Creature creature, Map map)
    {
        return creature is null ? UnitRef.init : UnitRef(UnitKind.creature, null, creature, map);
    }

    /// A read-only proc target. The replica supplies identity, position and health.
    static UnitRef observed(typeof(replica) replica, Map map)
    {
        return UnitRef(UnitKind.none, null, null, map, replica);
    }

    /// Whether it is a unit at all.
    bool opCast(B : bool)() const
    {
        return kind != UnitKind.none || replica !is null;
    }

    // Read the same way for a unit here and another node's (docs/CLUSTER.md): what its fields show.

    /// The node that simulates it: 0 for a unit here, else the node another node's unit (a replica) is on.
    @property ushort node() const { return replica is null ? 0 : replica.owner; }

    /// Its fields as the clients see them: a unit's here, or what another node last sent of its unit; null if none.
    const(UpdateValues)* seenFields() const
    {
        final switch (kind)
        {
        case UnitKind.none: return replica is null ? null : &replica.fieldsOf();
        case UnitKind.player: return session.state is null ? null : &session.state.values;
        case UnitKind.creature: return &creature.values;
        }
    }

    /// Whether it is a player, here or on another node.
    @property bool isPlayer() const
    {
        import dmangos.protocol.updatefields : TypeId;

        return kind == UnitKind.player || (replica !is null && replica.fieldsOf.type == TypeId.player);
    }

    /// Whether it is a creature, here or on another node.
    @property bool isCreature() const
    {
        import dmangos.protocol.updatefields : TypeId;

        return kind == UnitKind.creature || (replica !is null && replica.fieldsOf.type == TypeId.unit);
    }

    /// A creature's entry (its template); 0 for a player.
    @property uint entry() const
    {
        auto v = seenFields;
        return v is null || isPlayer ? 0 : v.entry;
    }

    /// Who controls it in a fight (a pet's or a charmed unit's master); 0 if none or not known here.
    package(dmangos.world) @property ulong meleeController() const
    {
        final switch (kind)
        {
        case UnitKind.none: return replica is null ? 0 : replica.meleeController;
        case UnitKind.player: return 0;
        case UnitKind.creature: return creature.meleeController;
        }
    }

    /// Its guid.
    @property ulong combatGuid() const
    {
        final switch (kind)
        {
        case UnitKind.none: return replica is null ? 0 : replica.guid;
        case UnitKind.player: return session.combatGuid;
        case UnitKind.creature: return creature.guid;
        }
    }

    /// Where it is: what `fighter.position` says, without building a `Fighter`.
    @property Position position() const
    {
        final switch (kind)
        {
        case UnitKind.none: return replica is null ? typeof(return).init : replica.position;
        case UnitKind.player: return session.state is null ? typeof(return).init : session.state.position;
        case UnitKind.creature: return creature.position;
        }
    }

    /// Alive: what `fighter.alive` says, without building a `Fighter` (a player's whole stats, its immunities).
    @property bool alive() const
    {
        final switch (kind)
        {
        case UnitKind.none: return replica !is null && health != 0;
        case UnitKind.player: return session.state !is null && session.state.alive;
        case UnitKind.creature: return creature.alive;
        }
    }

    /// What the formulas need of it now.
    Fighter fighter() const
    {
        final switch (kind)
        {
        case UnitKind.none: return replica is null ? Fighter.init : replica.meleeGeometry();
        case UnitKind.player: return session.fighter;
        case UnitKind.creature: return creature.fighter;
        }
    }

    /// How the relations see it.
    Relating relating()
    {
        final switch (kind)
        {
        case UnitKind.none: return Relating.init;
        case UnitKind.player: return session.relating;
        case UnitKind.creature: return creature.ai.relatingOf;
        }
    }

    /// Whether nothing may attack it (a GM, a player arriving): left alone.
    @property bool untouchable()
    {
        return kind == UnitKind.player && session.untouchable;
    }

    /// Whether `creature` leaves it alone: as `untouchable`, but one with `IGNORE_FEIGN_DEATH` sees through a feigned
    /// death and may take it on again (CMaNGOS's `CanAggro`, `IsOfflineTarget`: guards, some dungeon creatures).
    bool untouchableTo(const Creature creature)
    {
        if (kind != UnitKind.player)
            return false;
        return session.untouchable(seesThroughFeigning: creature.ignoresFeignDeath);
    }

    /// Its health in percent.
    uint healthPercent()
    {
        final switch (kind)
        {
        case UnitKind.none: return 0;
        case UnitKind.player: return session.healthPercent;
        case UnitKind.creature: return creature.ai.healthPercent;
        }
    }

    /// Whether it has an aura of `spell`.
    bool hasAuraOf(uint spell)
    {
        import dmangos.world.spells.auras : maxAuras;
        static if (!isWotlk)
            import dmangos.protocol.updatefields : UNIT_FIELD_AURA;

        final switch (kind)
        {
        case UnitKind.none:
            // Another node's unit: its fields name its auras (3.3.5a: its list).
            static if (!isWotlk)
                if (replica !is null)
                    foreach (slot; 0 .. maxAuras)
                        if (replica.fieldsOf.auraSpell(slot) == spell)
                            return true;
            static if (isWotlk)
                if (replica !is null)
                    foreach (slot; 0 .. maxAuras)
                        if (replica.fieldsOf.shownAuras[slot].spell == spell)
                            return true;
            return false;
        case UnitKind.player: return session.hasAuraOf(spell);
        case UnitKind.creature: return creature.auras.find(spell) !is null;
        }
    }

    /// Its auras and its fields; null if it is not a unit here (a player not in the world).
    @property imported!"dmangos.world.spells.auras".AuraSet* auraSet()
    {
        final switch (kind)
        {
        case UnitKind.none: return null;
        case UnitKind.player: return session.state is null ? null : &session.state.auras;
        case UnitKind.creature: return &creature.auras;
        }
    }

    /// ditto
    @property UpdateValues* fields()
    {
        final switch (kind)
        {
        case UnitKind.none: return null;
        case UnitKind.player: return session.state is null ? null : &session.state.values;
        case UnitKind.creature: return &creature.values;
        }
    }

    /// The stacks of its aura of `spell`; 0 if it has none.
    uint auraStacks(uint spell)
    {
        auto set = auraSet;
        auto aura = set is null ? null : set.find(spell);
        return aura is null ? 0 : aura.stacks;
    }

    /// Its mana in percent; uint.max if it has no mana (another power, or none at all).
    uint manaPercent()
    {
        import dmangos.protocol.updatefields : UNIT_FIELD_BYTES_0, UNIT_FIELD_MAXPOWER1, UNIT_FIELD_POWER1;

        auto v = fields;
        if (v is null || v.getByte!UNIT_FIELD_BYTES_0(3) != 0 || v.maxMana == 0)
            return uint.max;
        return cast(uint)(ulong(v.mana) * 100 / v.maxMana);
    }

    /// Whether it is casting.
    @property bool castingSpell()
    {
        final switch (kind)
        {
        case UnitKind.none: return false;
        case UnitKind.player: return session.castingSpell;
        case UnitKind.creature: return creature.ai.castingNow;
        }
    }

    /// The creature `creature` put it in its threat list (a player is in combat while any has it).
    void threatAdded(ulong creature)
    {
        if (kind == UnitKind.player)
            session.threatAdded(creature);
    }

    /// ditto: took it out.
    void threatRemoved(ulong creature)
    {
        if (kind == UnitKind.player)
            session.melee.threatRemoved(creature);
    }

    /// An aura this unit cast on `target` ticked: its effect, done by its caster (`dmangos.world.spells.auraapplication.periodicTick`).
    void auraTick(Creature target, Aura aura, size_t effect)
    {
        final switch (kind)
        {
        case UnitKind.none:
            return;
        case UnitKind.player:
            return session.auras.auraTick(target, aura, effect);
        case UnitKind.creature:
            if (creature.ai is null)
                return;
            auto caster = creature.ai.spellCaster();
            periodicTick(caster, target, aura, effect);
            return;
        }
    }

    /// `target` died with an aura this unit cast on it.
    void auraDiedWith(Creature target, Aura aura)
    {
        if (kind == UnitKind.player)
            session.classRules.creatureDiedWith(target, aura);
    }

    /// An aura this unit cast on `target` (a creature or a player) ended.
    void auraEndedOn(UnitRef target, Aura aura)
    {
        if (kind == UnitKind.player)
        {
            session.classRules.auraLostOn(target, aura);
            session.pets.castAuraEnded(target.combatGuid, aura.spell.id); // a possession it held
        }
    }


    /// Its aura of `spell` goes (its caster stopped channelling it, or a script took it away).
    void auraRemovedBy(uint spell, ulong caster = 0)
    {
        final switch (kind)
        {
        case UnitKind.none:
            return;
        case UnitKind.player:
            return session.auraRemovedBy(spell, caster);
        case UnitKind.creature:
            if (auto aura = creature.auras.find(spell, caster))
            {
                creature.loseAura(aura);
                map.flushObjectChanges(creature);
            }
            return;
        }
    }

    /**
     * `caster`'s `spell` struck it, raised by `caster`'s auras of `SPELL_AURA_MOD_DAMAGE_FROM_CASTER` (271) here:
     * each with charges spends one, and goes with its last (Stormstrike: "the next $n sources of Nature damage").
     */
    void spendFromCasterCharges(ulong caster, const ref SpellInfo spell)
    {
        import dmangos.world.spells.auras : AuraType;
        import dmangos.world.spells.modifiers : affects;

        auto auras = auraSet;
        if (auras is null)
            return;
        Aura[] spent;
        foreach (aura; auras.list)
            if (aura.caster == caster && aura.charges && aura.has(AuraType.modDamageFromCaster))
                foreach (i; 0 .. 3)
                    if ((aura.effects & (1 << i)) && aura.type(i) == AuraType.modDamageFromCaster
                            && affects(aura, i, spell))
                    {
                        if (--aura.charges == 0)
                            spent ~= aura;
                        else if (kind == UnitKind.player)
                            session.state.auras.showCharges(aura, session.state.values);
                        break;
                    }
        foreach (aura; spent)
            if (kind == UnitKind.player)
                session.auras.removeAura(aura);
            else
                creature.loseAura(aura);
        if (spent.length && kind == UnitKind.creature)
            map.flushObjectChanges(creature);
    }

    /// An interrupt (`SPELL_EFFECT_INTERRUPT_CAST`) by `by`: its cast or channel stops if interruptible, its school
    /// locked for `lockMs`.
    uint castInterruptedBy(ulong by, int lockMs = 0)
    {
        final switch (kind)
        {
        case UnitKind.none: return 0;
        case UnitKind.player: return session.castInterruptedBy(by, lockMs);
        case UnitKind.creature: return creature.ai.interruptedBySpell(lockMs);
        }
    }

    /// A swing from `attacker` landed (or not): `dealDamage`.
    void meleeHitBy(ulong attacker, const ref MeleeDamage damage)
    {
        dealDamage(map.unit(attacker), this, damage.damage, Blow.swing(damage));
    }

    /// Damage of `school` (an index) about to hit it from `attacker` (0: none known): what its shields absorb
    /// comes off `damage`.
    uint absorb(uint school, ref uint damage, ulong attacker = 0)
    {
        const passing = absorbPassedBy(attacker, school, damage); // (3.3.5a's 194: Sanctified Wrath)
        damage -= passing;
        const absorbed = kind == UnitKind.player ? session.auras.absorbIncoming(school, damage, attacker)
            : absorbShields(school, damage, attacker);
        damage += passing;
        return absorbed;
    }

    /// Costs the spell's recipient whatever its healing absorbs can still take.
    package(dmangos.world) uint absorbHealing(uint school, ref uint healing)
    {
        static if (!isWotlk)
            return 0;
        else
        {
            import std.algorithm.comparison : min;
            import dmangos.world.spells.auras : AuraType;

            const before = healing;
            Aura[] spent;
            foreach (aura; auraSet.list)
            {
                foreach (i; 0 .. 3)
                {
                    if (!(aura.effects & (1u << i)) || aura.type(i) != AuraType.modHealAbsorb
                        || !(aura.misc(i) & (1u << school)) || aura.amount[i] <= 0)
                        continue;
                    const used = min(healing, cast(uint)aura.amount[i]);
                    healing -= used;
                    aura.amount[i] -= cast(int)used;
                    if (aura.amount[i] == 0)
                    {
                        spent ~= aura;
                        break;
                    }
                }
                if (!healing)
                    break;
            }
            foreach (aura; spent)
                auraRemovedBy(aura.spell.id, aura.caster);
            return before - healing;
        }
    }

    /// 3.3.5a's `SPELL_AURA_MOD_TARGET_ABSORB_SCHOOL` (194: Sanctified Wrath's "bypasses damage reduction effects")
    /// of `attacker`: the part of its `damage` of `school` no shield takes.
    private uint absorbPassedBy(ulong attacker, uint school, uint damage)
    {
        import dmangos.world.spells.auras : AuraType;

        if (!isWotlk || !attacker || damage == 0)
            return 0;
        auto by = map.unit(attacker);
        auto set = by ? by.auraSet : null;
        if (set is null)
            return 0;
        const percent = set.totalByMiscMask(AuraType.modTargetAbsorbSchool, 1 << school);
        return percent <= 0 ? 0 : cast(uint)(damage * (percent > 100 ? 100 : percent) / 100L);
    }

    /// A school shield or mana shield takes damage up to its capacity, then the aura expires.
    package(dmangos.world) uint absorbShields(uint school, ref uint damage, ulong attacker = 0)
    {
        import std.algorithm.comparison : min;
        import dmangos.world.spells.auras : AuraType;
        import dmangos.world.spells.modifiers : SpellModOp;
        import dmangos.protocol.updatefields : UNIT_FIELD_POWER1;

        auto auras = auraSet;
        if (auras is null || damage == 0)
            return 0;
        uint absorbed, wardsAbsorbed; // (3.3.5a's Incanter's Absorption: what a mage's own took)
        Aura[] spent;
        foreach (aura; auras.list)
        {
            if (isWotlk && damage && map.world !is null && map.world.scripts.rule(aura.spell.id).absorbsDamageWithMana)
            {
                auto values = fields;
                const mana = values.power(0);
                const take = min(damage, mana);
                values.setPower(0, mana - take);
                damage -= take;
                absorbed += take;
                if (take == mana)
                    spent ~= aura;
                continue;
            }
            foreach (i; 0 .. 3)
            {
                if (damage == 0 || !(aura.effects & (1 << i)) || aura.amount[i] <= 0
                        || !(aura.misc(i) & (1 << school)))
                    continue;
                const type = aura.type(i);
                if ((type != AuraType.schoolAbsorb && type != AuraType.manaShield)
                        || (isTbc && aura.spell.id >= 31_228 && aura.spell.id <= 31_230)) // (Cheat Death's: a chance)
                    continue;
                static if (isWotlk)
                    if (type == AuraType.schoolAbsorb)
                    {
                        import dmangos.world.spells.percentshields : PercentShield, percentShieldOf, percentShieldTake;

                        const percent = percentShieldOf(aura.spell);
                        if (percent != PercentShield.none)
                        {
                            bool used;
                            const share = percentShieldTake(percent, this, aura, i, damage, used);
                            damage -= share;
                            absorbed += share;
                            if (used)
                                spent ~= aura;
                            continue;
                        }
                    }
                enum uint argussianCompass = 39_228; // "Reduces damage from each attack by $s2, up to a total of $s1"
                // Essence of Gossamer's and The General's Heart's likewise ("by $s2, up to a total of $s1")
                const capped = aura.spell.id == argussianCompass
                    || (isWotlk && (aura.spell.id == 60_218 || aura.spell.id == 64_765));
                uint take = min(damage, cast(uint) aura.amount[i], capped ? aura.spell.simpleValue(1) : uint.max);
                if (type == AuraType.manaShield)
                {
                    if (isTbc && kind == UnitKind.player)
                        session.classRules.manaShieldStruck();
                    auto values = fields;
                    const perPoint = kind == UnitKind.player && aura.caster == combatGuid
                        ? session.spells.spellMod(SpellModOp.multipleValue, aura.spell, aura.spell.casting.multipleValue[i])
                        : aura.spell.casting.multipleValue[i];
                    const mana = values.power(0);
                    if (perPoint > 0 && take * perPoint > mana)
                        take = cast(uint)(mana / perPoint);
                    values.setPower(0, mana - cast(uint)(take * perPoint));
                }
                aura.amount[i] -= take;
                damage -= take;
                absorbed += take;
                if (isWotlk && aura.spell.casting.spellFamilyName == 3 && aura.caster == combatGuid)
                    wardsAbsorbed += take;
                static if (isTbc)
                    if (attacker && kind == UnitKind.player && type == AuraType.schoolAbsorb)
                        reflectiveShield(aura, take, attacker);
                if (aura.amount[i] <= 0)
                    spent ~= aura;
            }
        }
        foreach (aura; spent)
        {
            if (kind == UnitKind.player)
                session.auras.removeAura(aura);
            else
                creature.loseAura(aura);
            static if (isWotlk) // (Rapture: dmangos.world.spells.wotlkclassrules)
                shieldGone(map, this, aura);
        }
        if (absorbed && kind == UnitKind.creature)
            map.flushObjectChanges(creature);
        if (isWotlk && wardsAbsorbed && kind == UnitKind.player)
            session.classRules.incantersAbsorption(wardsAbsorbed);
        return absorbed;
    }

    /**
     * Reflective Shield (2.4.3, 3.3.5a): "Causes $s1% of the damage absorbed by your Power Word: Shield to reflect
     * back at the attacker" (its tooltip): this player, shielded by a priest with the talent, casts 33619 at
     * `attacker` for that share of `taken`.
     */
    private void reflectiveShield(Aura shield, uint taken, ulong attacker)
    {
        import dmangos.world.spells.classspells : CustomValues, ofFamily, SpellFamily;

        enum uint reflection = 33_619;
        static immutable uint[] talent = [33_201, 33_202, 33_203, 33_204, 33_205];
        if (!ofFamily(shield.spell, SpellFamily.priest, 0x1) || attacker == combatGuid)
            return;
        auto priest = map.unit(shield.caster);
        if (!priest || priest.kind != UnitKind.player || priest.session.state is null)
            return;
        foreach (rank; talent)
            if (auto aura = priest.session.state.auras.find(rank))
            {
                if (const share = cast(int)(taken * aura.amount[0] / 100))
                    session.classRules.castCustom(reflection, attacker, CustomValues.first(share));
                return;
            }
    }

    /// Its resistance to school `school` (an index; 0 is armor).
    int resistance(uint school) const
    {
        import dmangos.protocol.updatefields : UNIT_FIELD_RESISTANCES;

        final switch (kind)
        {
        case UnitKind.none: return 0;
        case UnitKind.player: return cast(int) session.state.values.get!UNIT_FIELD_RESISTANCES(school);
        case UnitKind.creature: return cast(int) creature.values.get!UNIT_FIELD_RESISTANCES(school);
        }
    }

    /// Its health now.
    @property uint health() const
    {
        import dmangos.protocol.updatefields : UNIT_FIELD_HEALTH;

        final switch (kind)
        {
        case UnitKind.none: return replica is null ? 0 : replica.fieldsOf.health;
        case UnitKind.player: return session.state.values.health;
        case UnitKind.creature: return creature.values.health;
        }
    }

    /// A hostile spell landed on it: a player's auras that end with that go (Sap, Polymorph, Stealth...).
    void hostileSpellLanded()
    {
        import dmangos.world.spells.auras : AuraInterrupt;

        if (kind == UnitKind.player)
            session.auras.interrupt(AuraInterrupt.hostileAction);
    }

    /// Its `UNIT_FIELD_FLAGS` (in combat, stunned, ...).
    @property uint unitFlags() const
    {
        import dmangos.protocol.updatefields : UNIT_FIELD_FLAGS;

        final switch (kind)
        {
        case UnitKind.none: return 0;
        case UnitKind.player: return session.state.values.unitFlags;
        case UnitKind.creature: return creature.values.unitFlags;
        }
    }

    /// A spell from `caster` hit it for `damage`: `dealDamage`.
    void spellHitBy(ulong caster, uint damage)
    {
        dealDamage(map.unit(caster), this, damage, Blow.spell());
    }

    // What only a player has: its client, its quests, its gossip window. Nothing for a creature.

    /// A packet for its client.
    void tell(Opcode opcode, const(ubyte)[] body_)
    {
        if (kind == UnitKind.player)
            session.tell(opcode, body_);
    }

    /// ditto, a packet of `dmangos.protocol`
    void tell(const Packet packet)
    {
        tell(packet.opcode, packet.body_);
    }

    /// A quest's event happened for it (or its place was explored).
    void questEventHappened(uint quest)
    {
        if (kind == UnitKind.player)
            session.questEventHappened(quest);
    }

    /// Its quest failed.
    void questFailedBy(uint quest)
    {
        if (kind == UnitKind.player)
            session.questFailedBy(quest);
    }

    /// Kill credit for `entry` from `creature`.
    void killCreditFrom(uint entry, ulong creature)
    {
        if (kind == UnitKind.player)
            session.killCreditFrom(entry, creature);
    }

    /// Where it stands with `quest`.
    QuestProgress questStatusOf(uint quest)
    {
        return kind == UnitKind.player ? session.scriptHooks.questStatusOf(quest) : QuestProgress.none;
    }

    /// The gossip menu `menu` of `npc`.
    void showGossip(ulong npc, uint menu)
    {
        if (kind == UnitKind.player)
            session.showGossip(npc, menu);
    }

    /// A menu a script built.
    void showScriptGossip(ulong npc, uint textId, const(MenuOption)[] options, bool withQuests)
    {
        if (kind == UnitKind.player)
            session.showScriptGossip(npc, textId, options, withQuests);
    }

    /// Its gossip window closes.
    void closeGossip()
    {
        if (kind == UnitKind.player)
            session.npcs.closeGossip();
    }
}

/// Use observed fields for a remote unit, including its melee controller's player flags when visible.
package(dmangos.world) Relating combatRelations(UnitRef unit, const ClientData client)
{
    if (unit.replica is null)
        return unit.relating();
    auto relation = unit.replica.unitRelations(client);
    if (unit.replica.meleeController)
    {
        auto controller = unit.map.unit(relation.controller);
        if (controller.kind == UnitKind.player)
            relation.playerFlags = controller.relating().playerFlags;
        else if (auto owner = unit.map.observedUnit(relation.controller))
            if (owner.isPlayer)
                relation.playerFlags = combatRelations(owner, client).playerFlags;
    }
    return relation;
}

/// The player who owns `unit`'s kills and taps: itself, or a pet's owner (if on the map); null otherwise.
Character creditedPlayer(UnitRef unit)
{
    final switch (unit.kind)
    {
    case UnitKind.none:
        return null;
    case UnitKind.player:
        return unit.session;
    case UnitKind.creature:
        const c = unit.creature;
        const owner = c.petOwner ? c.petOwner : c.totemOwner ? c.totemOwner : c.guardianOwner;
        if (!owner)
            return null;
        return cast(Character) unit.map.find(owner);
    }
}

/**
 * Deals `damage` from `attacker` (none: from nowhere, a GM's kill) to `victim`, as
 * `blow` says it came. A player suffers it (`Character.sufferDamage`: standing up, rage, the
 * combat state, a duel's last blow, death). A creature fights back and takes it as
 * threat, is tapped for the player the blow is credited to, and may die: its death is that player's
 * kill (experience, loot, quests), a pet's dies for its owner, and any other just dies.
 */
void dealDamage(UnitRef attacker, UnitRef victim, uint damage, const Blow blow)
{
    if (victim.map !is null && victim.map.world !is null && victim.map.world.battlegroundPaused(victim.map))
        return;
    // A player's worn items wear a little with the damage it deals and takes (`Unit::DealDamage`).
    if (damage)
    {
        if (attacker.kind == UnitKind.player && attacker != victim)
            attacker.session.durability.wearOnHit(blow.kind == BlowKind.melee ? Yes.meleeDealt : No.meleeDealt);
        if (victim.kind == UnitKind.player)
            victim.session.durability.wearOnHit();
    }
    // What a dodge, a parry or a block lets its victim and its striker do (Revenge, Overpower).
    if (blow.kind == BlowKind.melee)
    {
        import dmangos.world.spells.classspells : swingReactions;
        import dmangos.world.spells.foreverhooks : foreverDefended;

        swingReactions(attacker, victim, blow.melee);
        if (victim.kind == UnitKind.player) // (a Forever realm's Improved Stormstrike's reset)
            foreverDefended(victim.session, blow.melee.outcome);
    }
    // 2.4.3: a crit lets its striker use what needs one (Rampage, Kill Command)
    static if (isTbc)
        if (attacker.kind == UnitKind.player && attacker != victim
                && ((blow.kind == BlowKind.melee && blow.melee.outcome == MeleeHitOutcome.crit)
                    || (blow.kind == BlowKind.spell && blow.crit)))
            attacker.session.classRules.landedCrit();
    // A pet's blow, for its owner's class rules (2.4.3's Ferocious Inspiration's crit, the Shadowfiend's mana)
    static if (isTbc)
        if (attacker.kind == UnitKind.creature && attacker != victim && attacker.creature.petOwner && damage)
            if (auto owner = attacker.map.unit(attacker.creature.petOwner))
                if (owner.kind == UnitKind.player)
                    owner.session.classRules.petStruck(attacker.creature, damage, (blow.kind == BlowKind.melee
                        && blow.melee.outcome == MeleeHitOutcome.crit) || (blow.kind == BlowKind.spell && blow.crit));
    if (blow.kind == BlowKind.melee && blow.melee.targetState == VictimState.parry) // (it alone hastens its victim's swing)
        final switch (victim.kind)
        {
        case UnitKind.none:
            break;
        case UnitKind.player:
            victim.session.melee.parried();
            break;
        case UnitKind.creature:
            if (victim.creature.ai !is null)
                victim.creature.ai.parried();
            break;
        }
    static if (isWotlk)
    {
        shareAuraDamage(attacker, victim, damage, blow);
        markOfBlood(attacker, victim, damage);
        if (!blow.redirected && attacker != victim)
            reportAuraCombatOutput(attacker, victim, damage, healing: false);
    }
    static if (!isTbc) // a Forever realm's Death Mark stores a share (`foreverrules`; a tick's at `periodicTick`)
        if (blow.kind != BlowKind.periodic)
        {
            import dmangos.world.spells.foreverrules : deathMarkStores;

            deathMarkStores(attacker, victim, damage, blow.by);
        }
    countKillingBlow(attacker, victim, damage);
    final switch (victim.kind)
    {
    case UnitKind.none:
        return;
    case UnitKind.player:
        return victim.session.sufferDamage(attacker, damage, blow);
    case UnitKind.creature:
        return creatureDamaged(attacker, victim, damage, blow);
    }
}

/// Tell a player's scripted auras how much damage or healing that player produced.
package(dmangos.world) void reportAuraCombatOutput(UnitRef actor, UnitRef recipient, uint amount, bool healing)
{
    import dmangos.world.spells.ids : AuraType;

    if (!amount || !recipient || actor.kind != UnitKind.player || !actor.alive)
        return;
    static if (isWotlk)
        if (actor.session.state !is null && actor.session.state.achievementProduced !is null)
            actor.session.state.achievementProduced(healing ? 0 : amount, healing ? amount : 0);
    if (auto auras = actor.auraSet)
        if (auras.has(AuraType.dummy))
            actor.session.scriptHooks.auraCombatOutput(auras.list, recipient.combatGuid, amount, healing);
}

/// Wrath's share-damage aura copies part of the damage to its caster (Blood Mirror and Invocation of Blood).
private void shareAuraDamage(UnitRef attacker, UnitRef victim, uint damage, const ref Blow blow)
{
    import dmangos.world.spells.ids : AuraType;
    import std.algorithm.comparison : min;

    if (!damage || blow.redirected || blow.school >= 7 || !victim.alive || victim.map is null)
        return;
    auto auras = victim.auraSet;
    if (auras is null || !auras.has(AuraType.shareDamagePercent))
        return;
    foreach (aura; auras.list.dup)
    {
        auto recipient = victim.map.unit(aura.caster);
        if (!recipient.alive || recipient == victim)
            continue;
        foreach (effect; 0 .. 3)
        {
            if (!(aura.effects & (1u << effect)) || aura.type(effect) != AuraType.shareDamagePercent
                || !(aura.misc(effect) & (1u << blow.school)) || aura.amount[effect] < 1)
                continue;
            auto copy = Blow.spell(blow.school, by: aura.spell);
            copy.redirected = true;
            copy.remotePlayer = blow.remotePlayer;
            copy.remotePlayerPvP = blow.remotePlayerPvP;
            const amount = min(cast(ulong) damage * aura.amount[effect] * aura.stacks / 100, uint.max);
            dealDamage(attacker, recipient, cast(uint) amount, copy);
        }
    }
}

/**
 * 3.3.5a: `damage` kills `victim`: a killing blow for the player behind `attacker` (itself, or its pet's owner), counted
 * before the death so that the victim's auras still count (TrinityCore's `GET_KILLING_BLOWS`, in `Unit::Kill`); not
 * a duel's last blow, which leaves its loser standing.
 */
private void countKillingBlow(UnitRef attacker, UnitRef victim, uint damage)
{
    static if (isWotlk)
    {
        import dmangos.world.character.achievements : CountedOn, CriteriaType;

        auto fields = victim.fields;
        if (!damage || !attacker || !victim.alive || fields is null || damage < fields.health)
            return;
        auto by = attacker.kind == UnitKind.creature && attacker.creature.petOwner
            ? attacker.map.unit(attacker.creature.petOwner) : attacker;
        if (!by || by.kind != UnitKind.player || by.session.state is null)
            return;
        if (victim.kind == UnitKind.player && by.session.dueling.duelingWith(victim.combatGuid))
            return;
        by.session.state.countAchievement(CriteriaType.killingBlows, 0, 1, CountedOn(victim));
        if (victim.kind == UnitKind.player)
            countSpecialKill(by, victim);
    }
}

/// 3.3.5a: player `victim` falls to player `by`: a special kill for it and those of its group near enough to share the
/// kill, while the victim's flag and its other auras are still on.
static if (isWotlk)
    private void countSpecialKill(UnitRef by, UnitRef victim)
    {
        import dmangos.world.character.achievements : CountedOn, CriteriaType;
        import dmangos.world.character.experience : groupXpDistance;

        auto map = victim.map;
        auto client = map is null || map.world is null ? null : by.session.env.clientData;
        if (client is null
            || client.teamForRace(by.session.state.race) == client.teamForRace(victim.session.state.race))
            return;
        const group = map.world.groupIdOf(by.combatGuid);
        const at = victim.session.state.position;
        foreach (who; map.playersNow())
        {
            const guid = who.state.guid;
            if (guid != by.combatGuid && (!group || map.world.groupIdOf(guid) != group
                    || who.state.position.distanceSq(at) > groupXpDistance ^^ 2))
                continue;
            auto unit = map.unit(guid);
            if (unit && unit.kind == UnitKind.player && unit.alive)
                unit.session.state.countAchievement(CriteriaType.specialKill, 0, 1, CountedOn(victim));
        }
    }

/**
 * A flagged player's pet attacked (its PvP unit flag, its owner's): the player behind `attacker` (itself, or a pet's
 * owner), unless the pet's own or its owner's duellist, is flagged for fighting it, as for fighting its owner
 * (CMaNGOS's `SetInCombatWithVictim`: a victim `IsPvP` and player-controlled).
 */
private void flaggedCreatureAttacked(UnitRef attacker, Creature pet, Map map)
{
    import dmangos.world.core.defines : UnitFlags;
    import dmangos.protocol.updatefields : UNIT_FIELD_FLAGS;
    import dmangos.world.events.halaa : HalaaState;
    import dmangos.clientversion : isTbc;

    const owner = pet.petOwner;
    const halaaGarrison = isTbc && HalaaState.followsCreature(pet.spawn.guid);
    if (!halaaGarrison && (!owner || !(pet.values.unitFlags & UnitFlags.pvp)))
        return;
    auto by = attacker.kind == UnitKind.player ? attacker.session
        : attacker.kind == UnitKind.creature && attacker.creature.petOwner
            ? map.unit(attacker.creature.petOwner).session : null;
    if (by !is null && by.state !is null && (!owner || (by.state.guid != owner && !by.dueling.duelingWith(owner))))
        by.pvp.attackedFlaggedPlayer();
}

/// The proc flags of being struck by `blow` (`ProcFlag`'s taken ones): a swing, an ability, a spell, a tick.
private uint takenProcFlags(const Blow blow)
{
    import dmangos.world.spells.aurahandlers : ProcFlag;
    import dmangos.world.spells.procs : spellProcFlags;

    final switch (blow.kind)
    {
    case BlowKind.melee:
        return blow.by is null ? ProcFlag.takeMeleeSwing : spellProcFlags(*blow.by, No.positive, Yes.victim);
    case BlowKind.spell:
        return blow.by is null ? ProcFlag.takeHarmfulSpell : spellProcFlags(*blow.by, No.positive, Yes.victim);
    case BlowKind.periodic:
        return ProcFlag.takeHarmfulPeriodic;
    }
}

/// Whom the threat of `attacker`'s damage is for: the Death Knight of a Dancing Rune Weapon (nobody can strike the weapon).
private UnitRef threatens(UnitRef attacker)
{
    import dmangos.world.creatures.petrules : npcRuneWeapon;

    if (isWotlk && attacker.kind == UnitKind.creature && attacker.creature.template_.entry == npcRuneWeapon)
        if (auto owner = attacker.map.unit(attacker.creature.guardianOwner))
            return owner;
    return attacker;
}

private void creatureDamaged(UnitRef attacker, UnitRef victim, uint damage, const Blow blow)
{
    import std.algorithm.comparison : min;
    import dmangos.world.character.loothandlers : rewardCreatureKillFor;

    auto creature = victim.creature;
    auto map = victim.map;
    if (!creature.alive || (blow.kind == BlowKind.melee && blow.melee.targetState == VictimState.evades))
        return;
    if (attacker)
    {
        attacker = threatens(attacker);
        creature.ai.attackedBy(attacker);
        flaggedCreatureAttacked(attacker, creature, map);
        // A player's threat by its auras for the school (`MOD_THREAT`: Defiance, Subtlety).
        float threat = 1;
        if (!blow.threatIncludesCaster && attacker.kind == UnitKind.player && blow.school < 7)
            if (const p = attacker.session.state)
                threat = p.damageMods.threat[blow.school];
        // A crit's threat by its attacker's auras for the school (`MOD_CRITICAL_THREAT`: Plagueheart's "your
        // critical strikes cause 25% less threat"), as CMaNGOS's `ThreatManager::addThreat`.
        const crit = blow.kind == BlowKind.melee ? blow.melee.outcome == MeleeHitOutcome.crit : blow.crit;
        if (crit && attacker.kind == UnitKind.player && blow.school < 7)
            if (const p = attacker.session.state)
            {
                import dmangos.world.spells.ids : AuraType;

                const school = blow.school;
                threat *= p.auras.multiplier(AuraType.modCriticalThreat, (int mask) => (mask & (1 << school)) != 0);
            }
        creature.ai.damageTaken(attacker, damage, threat * blow.threat, direct: blow.kind != BlowKind.periodic);
    }
    else if (blow.remotePlayer && creature.ai !is null)
        creature.ai.remoteDamageTaken(blow.remotePlayer, damage, blow.threat, direct: blow.kind != BlowKind.periodic);
    map.wake(creature.guid);
    if (creature.ai !is null) // (its scripted auras that proc on being struck: an illusion's Illusion Passive)
        creature.ai.struckProcs(attacker, takenProcFlags(blow));
    if (damage == 0)
        return;
    foreach (aura; brokenByDamage(creature.auras, blow, map.random, damage, victim))
    {
        tellBroken(victim, attacker, aura, blow);
        creature.loseAura(aura);
    }
    // A blow of its school uses a charge of what adds to the damage it takes (Hemorrhage: "30 charges"); what any
    // damage ends ends (`AuraInterruptFlags` damage: Wyvern Sting's "Any damage will cancel the effect", Sap).
    {
        import std.algorithm.searching : canFind;
        import dmangos.world.spells.auras : AuraInterrupt, AuraType;

        foreach (aura; creature.auras.interruptedBy(AuraInterrupt.damage))
            if (creature.auras.list.canFind!(a => a is aura))
            {
                tellBroken(victim, attacker, aura, blow);
                creature.loseAura(aura);
            }
        static if (isTbc) // a player's Seed of Corruption, its damage counted
            foreach (aura; creature.auras.list.dup)
                if (seedBurstOf(aura.spell.id))
                    if (auto by = map.unit(aura.caster))
                        if (by.kind == UnitKind.player && (aura.amount[1] -= damage) <= 0)
                        {
                            creature.loseAura(aura);
                            by.session.classRules.seedBurst(UnitRef.of(creature, map), aura.spell.id, died: false);
                        }
        foreach (aura; creature.auras.list.dup)
        {
            if (!aura.charges || blow.school >= 7)
                continue;
            bool counts;
            foreach (i; 0 .. 3)
                counts |= (aura.effects & (1 << i)) && aura.type(i) == AuraType.modDamageTaken
                    && (aura.misc(i) & (1 << blow.school));
            if (counts && --aura.charges == 0)
                creature.loseAura(aura);
        }
    }
    auto credited = creditedPlayer(attacker);
    if (credited !is null && !creature.petOwner)
        credited.looting.tapCreature(creature);
    else if (attacker && attacker != victim && !blow.remotePlayer)
        creature.othersDamage += min(damage, creature.values.health);
    const killed = creature.takeDamage(damage);
    // Its auras that proc as it is struck (Frost Armor's chill on the one who strikes it), as a player's do
    // (`Character.sufferDamage`); one from another node's blow procs there (`WorldContext`'s remote spell damage).
    if (!killed && attacker && creature.ai !is null && blow.kind != BlowKind.periodic)
    {
        import dmangos.world.spells.aurahandlers : ProcFlag;
        import dmangos.world.spells.procs : ProcEx, ProcHit, procExOfSwing;

        if (blow.kind == BlowKind.melee)
            creature.ai.procAuras(ProcFlag.takeMeleeSwing, attacker, ProcHit(null, procExOfSwing(blow.melee.outcome),
                damage, cast(ubyte) blow.melee.type, true));
        else
            creature.ai.procAuras(ProcFlag.takeHarmfulSpell, attacker, ProcHit(null, blow.crit ? ProcEx.criticalHit
                : ProcEx.normalHit, damage));
    }
    if (!killed && map.world !is null)
        map.world.checkpointCreatureFight(map, creature);
    map.flushObjectChanges(creature);
    if (!killed)
        return;
    creature.deathKiller = attacker ? attacker.combatGuid : blow.remotePlayer;
    scope (exit) creature.deathKiller = 0;
    deathItems(creature, map);
    deathProcs(creature, map);
    if (creature.petOwner)
    {
        // A pet: dead for its owner to revive (or to summon again).
        map.creatureDeath(creature);
        if (auto owner = cast(Character) map.find(creature.petOwner))
            owner.pets.ownDied();
        return;
    }
    if (credited !is null)
        return credited.melee.killedCreature(creature); // the player's kill: its rewards
    map.creatureDeath(creature);
    // Nobody's blow, but the kill of whoever tapped it. (A remote player's blow is paid by `dealRemoteDamage`.)
    if (!blow.remotePlayer && map.world !is null && creature.paysTapper)
        rewardCreatureKillFor(map.world, map, creature, creature.lootRecipient);
}

/// Whether a hold is on it that damage ends (Polymorph, Sap, Freezing Trap, Fear, Entangling Roots).
bool heldTillDamaged(const AuraSet auras)
{
    import dmangos.world.spells.aurahandlers : ProcFlag;
    import dmangos.world.spells.auras : AuraType;

    enum uint endsWithDamage = 0x2; // AURA_INTERRUPT_FLAG_DAMAGE
    enum uint taken = ProcFlag.takeHarmfulSpell | ProcFlag.takeHarmfulAbility;
    foreach (aura; auras.list)
        if (((aura.spell.casting.auraInterruptFlags & endsWithDamage) || (aura.spell.casting.procFlags & taken))
                && (aura.has(AuraType.modRoot) || aura.has(AuraType.modFear) || aura.has(AuraType.modStun)
                    || aura.has(AuraType.modConfuse)))
            return true;
    return false;
}

/**
 * The auras that `blow`'s damage breaks: a hold whose spell's proc flags take such a blow ("Damage caused may
 * interrupt the effect": Frost Nova, Fear, Psychic Scream, Howl of Terror; their `ProcFlags` the blows taken, their
 * `ProcChance` the chance, with no proc effect of their own), a root, a fear, a stun or a confusion; and a more
 * damage taken that lasts its charges ("until 4 non-periodic damage sources are applied": Improved Shadow Bolt's
 * Shadow Vulnerability), its last spent. 3.3.5a's holds take an amount of damage first (`holdBroken`: `damage` here, on
 * `holder`).
 */
Aura[] brokenByDamage(R)(ref AuraSet auras, const Blow blow, ref R random, uint damage = 0,
    UnitRef holder = UnitRef.init)
{
    import std.random : uniform01;
    import dmangos.world.spells.aurahandlers : ProcFlag;
    import dmangos.world.spells.auras : AuraType;
    import dmangos.world.spells.classspells : SpellFamily;

    enum uint lightwellRenew = 0x4000; // (the third word)
    const uint taken = blow.kind == BlowKind.melee ? ProcFlag.takeMeleeSwing | ProcFlag.takeMeleeAbility
        : blow.kind == BlowKind.periodic ? ProcFlag.takeHarmfulPeriodic
        : ProcFlag.takeHarmfulSpell | ProcFlag.takeHarmfulAbility | ProcFlag.takeRangedAbility | ProcFlag.takeRangedAttack;
    Aura[] broken;
    foreach (aura; auras.list)
    {
        const spell = aura.spell;
        if (!(spell.casting.procFlags & taken) || aura.has(AuraType.procTriggerSpell) || aura.has(AuraType.dummy))
            continue;
        if (aura.charges && aura.has(AuraType.modDamagePercentTaken))
        {
            // (a blow of a school it adds to: Stormstrike's "next 2 sources of Nature damage")
            bool ofItsSchool;
            foreach (i; 0 .. 3)
                ofItsSchool |= (aura.effects & (1 << i)) && aura.type(i) == AuraType.modDamagePercentTaken
                    && blow.school < 7 && (aura.misc(i) & (1 << blow.school));
            if (ofItsSchool && --aura.charges == 0)
                broken ~= aura;
            continue;
        }
        const lightwell = isWotlk && spell.casting.spellFamilyName == SpellFamily.priest
            && (spell.casting.spellFamilyFlags3 & lightwellRenew) && aura.has(AuraType.periodicHeal);
        if (!aura.has(AuraType.modRoot) && !aura.has(AuraType.modFear) && !aura.has(AuraType.modStun)
                && !aura.has(AuraType.modConfuse) && !(isWotlk && aura.has(AuraType.transform)) && !lightwell) // (Hex)
            continue;
        if (uniform01(random) * 100 < spell.casting.procChance
                && (!isWotlk || !holder || holdBroken(aura, damage, holder, lightwell ? 30 : 10)))
            broken ~= aura;
    }
    return broken;
}

/// 3.3.5a: the combat log tells that `attacker`'s `blow` broke the hold `aura` on `victim` (`SMSG_SPELLBREAKLOG`).
void tellBroken(UnitRef victim, UnitRef attacker, const Aura aura, const Blow blow)
{
    static if (isWotlk)
    {
        import dmangos.protocol.combat : breakLog;
        import dmangos.world.spells.auras : AuraType;
        import dmangos.world.spells.caster : Caster;

        if (!attacker || aura.positive || !(aura.has(AuraType.modStun) || aura.has(AuraType.modRoot)
                || aura.has(AuraType.modFear) || aura.has(AuraType.modConfuse)))
            return;
        Caster(victim).sendAround(breakLog(victim.combatGuid, attacker.combatGuid, [aura.spell.id],
            blow.by is null ? 0 : blow.by.id));
    }
}

/**
 * 3.3.5a's holds (their proc chance 100 there, where 1.12's and 2.4.3's is a chance a blow): whether `damage` breaks
 * `aura` on `holder`. It takes `percent` of the holder's health first (a tenth: TrinityCore 3.3.5's, as no client data
 * says; Lightwell's Renew: "Attacks done to you equal to 30% of your total health will cancel the effect"), and as much
 * more as its caster's glyph says ("Increases the damage your Fear target can take before the Fear effect is removed by
 * $56244s1%": the class script 7801 of Fear's, Frost Nova's, Entangling Roots' and Hex's).
 */
private bool holdBroken(Aura aura, uint damage, UnitRef holder, uint percent)
{
    import dmangos.world.spells.auras : AuraType;
    import dmangos.world.spells.modifiers : affects;

    enum int takesMore = 7801;
    if (!damage)
        return false;
    if (aura.holdsThrough <= 0)
    {
        int more;
        if (auto caster = cast(Character) holder.map.find(aura.caster))
            if (caster.state !is null)
                foreach (worn; caster.state.auras.list)
                    foreach (i; 0 .. 3)
                        if ((worn.effects & (1 << i)) && worn.type(i) == AuraType.overrideClassScripts
                                && worn.misc(i) == takesMore && affects(worn, i, *aura.spell))
                            more += worn.amount[i];
        aura.holdsThrough = cast(long) holder.fields.maxHealth * percent * (100 + more) / 10_000;
    }
    aura.holdsThrough -= damage;
    return aura.holdsThrough <= 0;
}

/**
 * A player dies under its auras: as a creature's do, the warlock's Drain Soul gives its Soul Shard (on a death that
 * yields honor: the victim not grey to the warlock) and Improved Drain Soul its proc (audit 2026-12-01, R09). Before
 * the death takes the auras away.
 */
package(dmangos.world) void playerDeathAuras(Character victim, Map map)
{
    import dmangos.world.spells.aurahandlers : ProcFlag;
    import dmangos.world.spells.auras : AuraType;
    import dmangos.world.character.experience : grayLevel;

    enum uint soulShard = 6265;
    if (victim is null || victim.state is null)
        return;
    bool[ulong] shardGiven;
    foreach (aura; victim.state.auras.list.dup)
    {
        auto caster = cast(Character) map.find(aura.caster);
        if (caster is null || caster is victim || caster.state is null)
            continue;
        foreach (i; 0 .. 3)
        {
            if (!(aura.effects & (1 << i)) || aura.type(i) != AuraType.channelDeathItem || aura.amount[i] <= 0)
                continue;
            const item = aura.spell.itemType[i];
            if (item == 0)
                continue;
            if (item == soulShard)
            {
                if (victim.state.level <= grayLevel(caster.state.level) || aura.caster in shardGiven)
                    continue;
                shardGiven[aura.caster] = true;
            }
            caster.gmActions.giveItem(item, aura.amount[i] + (item == soulShard ? moreSoulShards(caster, aura) : 0),
                Yes.received, Yes.created);
        }
        if ((aura.spell.casting.procFlags & ProcFlag.kill) && aura.has(AuraType.procTriggerSpell)
                && caster.state.alive)
            caster.classRules.deathAuraProc(aura);
    }
}

/**
 * A creature dies under an aura of a player's that procs on the kill (its proc flags: Drain Soul's Soul Siphon,
 * 18371): the caster's to roll (`Character.deathAuraProc`).
 */
private void deathProcs(Creature creature, Map map)
{
    import dmangos.world.spells.aurahandlers : ProcFlag;
    import dmangos.world.spells.auras : AuraType;

    foreach (aura; creature.auras.list.dup)
    {
        auto caster = cast(Character) map.find(aura.caster);
        if (caster is null || caster.state is null || !caster.state.alive)
            continue;
        if ((aura.spell.casting.procFlags & ProcFlag.kill) && aura.has(AuraType.procTriggerSpell))
            caster.classRules.deathAuraProc(aura);
        caster.procs.diedUnder(aura, creature); // (a Forever realm's Rapid Killing, Devouring Contagion)
    }
}

/**
 * A creature dies under a `SPELL_AURA_CHANNEL_DEATH_ITEM` (Drain Soul, Shadowburn): the caster gets the item
 * (CMaNGOS's `Aura::HandleChannelDeathItem`). A Soul Shard only from a creature that is not grey to the warlock and
 * tapped by it or its group, and one only for several such auras of the warlock on it.
 */
private void deathItems(Creature creature, Map map)
{
    import dmangos.world.spells.auras : AuraType;
    import dmangos.world.character.experience : grayLevel;
    import dmangos.protocol.updatefields : UNIT_FIELD_LEVEL;

    enum uint soulShard = 6265;
    bool[ulong] shardGiven;
    foreach (aura; creature.auras.list)
        foreach (i; 0 .. 3)
        {
            if (!(aura.effects & (1 << i)) || aura.type(i) != AuraType.channelDeathItem || aura.amount[i] <= 0)
                continue;
            const item = aura.spell.itemType[i];
            auto caster = cast(Character) map.find(aura.caster);
            if (item == 0 || caster is null || caster.state is null)
                continue;
            if (item == soulShard)
            {
                const level = creature.values.level;
                auto group = caster.groups.of(caster.state.guid);
                if (level <= grayLevel(caster.state.level)
                        || !creature.tappedBy(caster.state.guid, group is null ? 0 : group.id)
                        || aura.caster in shardGiven)
                    continue;
                shardGiven[aura.caster] = true;
            }
            caster.gmActions.giveItem(item, aura.amount[i] + (item == soulShard ? moreSoulShards(caster, aura) : 0),
                Yes.received, Yes.created);
        }
}

/**
 * Who a melee or ranged attack at `target` strikes: Intervene (2.4.3's and 3.3.5a's: "intercepting the next melee or
 * ranged attack made against them", its tooltip; its aura 111 on the one it guards) gives it to the warrior who
 * intervened, alive on the map, and goes; else `target`. (3.3.5a's had been left out: MaNGOS R2 issue 547's triage.)
 */
UnitRef intercepted(Map map, UnitRef target)
{
    import dmangos.world.spells.auras : AuraType;

    static if (isTbc)
        if (target && target.auraSet !is null)
            foreach (aura; target.auraSet.list)
                if (aura.has(AuraType.addCasterHitTrigger) && aura.caster != target.combatGuid)
                    if (auto warrior = map.unit(aura.caster))
                        if (warrior.alive)
                        {
                            if (target.kind == UnitKind.player)
                                target.session.auras.removeAura(aura);
                            else
                                target.creature.loseAura(aura);
                            return warrior;
                        }
    return target;
}
