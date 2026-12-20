/**
 * Who casts a spell: a player, or a creature (a pet and a totem are creatures), as one value the spell pipeline is
 * written over (docs/SPELLS.md).
 *
 * A `Caster` is to a spell what a `UnitRef` is to a blow: a small value naming the caster, its map and the world,
 * made where a cast needs it and never kept. What every caster has (its guid, level, place, fields, auras, how the
 * relations see it) is read the same way whatever its kind; what differs by kind is a method with a `final switch`,
 * so a kind added does not compile until each says what it does. There are no virtual interfaces.
 */
module dmangos.world.spells.caster;

import std.typecons : Flag, No, Yes;

import dmangos.world.spells.auras : AuraSet;
import dmangos.world.creatures.petrules : feedingFrenzy;
import dmangos.world.character : Character;
import dmangos.world.combat : Fighter, traitStates;
import dmangos.world.core.context : WorldContext;
import dmangos.world.creatures.lore : CreatureLore;
import dmangos.world.creatures.creature : Creature;
import dmangos.world.creatures.ai : CreatureAI;
import dmangos.world.core.map : Map;
import dmangos.world.objects.movement : Position;
import dmangos.world.objects : UpdateValues;
import dmangos.protocol.opcodes : Opcode;
import dmangos.world.combat.relations : Relating;
import dmangos.world.spells.classspells : CustomValues;
import dmangos.world.spells.ids : DamageClass;
import dmangos.world.spells : SpellInfo;
import dmangos.world.combat.unit : UnitKind, UnitRef;
import dmangos.clientversion : isTbc, isWotlk;
import dmangos.protocol.packet : Packet;

/// See the module documentation.
struct Caster
{
    /// The unit casting: a player, or a creature (with its map).
    UnitRef unit;
    CreatureLore lore; // what it reaches of the world (client data, the groups ...)
    package(dmangos.world) ubyte vehicleComboPoints;
    /// The amounts a script gave this creature's cast, its auras' too (`castCustom`).
    package(dmangos.world) CustomValues custom;

    /// The player of `character`, on its map; none if it is not in the world.
    static Caster of(Character character)
    {
        if (character is null || character.state is null)
            return Caster.init;
        return Caster(UnitRef.of(character), character.context);
    }

    /// `creature`, its AI casting, on `map`, in `context`.
    static Caster of(Creature creature, Map map, CreatureLore context)
    {
        if (creature is null || creature.ai is null || map is null)
            return Caster.init;
        return Caster(UnitRef.of(creature, map), context);
    }

    /// What kind of unit it is, and that unit as a player, a creature or its AI (null for the other kind); its map.
    @property UnitKind kind() const { return unit.kind; }
    @property inout(Character) character() inout { return unit.session; } /// ditto
    @property inout(Creature) creature() inout { return unit.creature; } /// ditto
    @property CreatureAI ai() { return unit.creature is null ? null : unit.creature.ai; } /// ditto
    @property inout(Map) map() inout { return unit.map; } /// ditto

    /// Whether it is a caster at all.
    bool opCast(B : bool)() const
    {
        return kind != UnitKind.none;
    }

    /// Its guid.
    @property ulong guid() const
    {
        final switch (kind)
        {
        case UnitKind.none: return 0;
        case UnitKind.player: return character.state.guid;
        case UnitKind.creature: return creature.guid;
        }
    }

    /// Its level.
    @property uint level() const
    {
        import dmangos.protocol.updatefields : UNIT_FIELD_LEVEL;

        final switch (kind)
        {
        case UnitKind.none: return 0;
        case UnitKind.player: return character.state.level;
        case UnitKind.creature: return creature.values.level;
        }
    }

    /// Where it is.
    @property Position position() const
    {
        final switch (kind)
        {
        case UnitKind.none: return Position.init;
        case UnitKind.player: return character.state.position;
        case UnitKind.creature: return creature.position;
        }
    }

    /// Its fields.
    @property UpdateValues* fields()
    {
        final switch (kind)
        {
        case UnitKind.none: return null;
        case UnitKind.player: return &character.state.values;
        case UnitKind.creature: return &creature.values;
        }
    }

    /// Its auras.
    @property AuraSet* auras()
    {
        final switch (kind)
        {
        case UnitKind.none: return null;
        case UnitKind.player: return &character.state.auras;
        case UnitKind.creature: return &creature.auras;
        }
    }

    /// Alive.
    @property bool alive() const
    {
        final switch (kind)
        {
        case UnitKind.none: return false;
        case UnitKind.player: return character.state.alive;
        case UnitKind.creature: return creature.alive;
        }
    }

    /// What the formulas need of it now.
    Fighter fighter()
    {
        final switch (kind)
        {
        case UnitKind.none: return Fighter.init;
        case UnitKind.player: return character.state.fighter;
        case UnitKind.creature: return creature.fighter;
        }
    }

    /// How the relations see it now.
    Relating relating()
    {
        final switch (kind)
        {
        case UnitKind.none: return Relating.init;
        case UnitKind.player: return character.melee.relatingNow();
        case UnitKind.creature: return ai.relatingOf();
        }
    }

    /**
     * Whether it may attack `other` (a spell at it is hostile, rolls to hit, is a debuff): as the target checks
     * ask it, a group member being no enemy in a free-for-all either (design audit A7).
     */
    bool hostileTo(UnitRef other)
    {
        import dmangos.world.combat.relations : canAttack;

        return other && other.combatGuid != guid && canAttack(relating, other.relating, lore.clientData,
            lore.groups.sameGroup(guid, other.combatGuid));
    }

    /// A packet for those who see it (a player's own client too).
    void sendAround(const Packet packet)
    {
        sendAround(packet.opcode, packet.body_);
    }

    /// ditto
    void sendAround(Opcode opcode, const(ubyte)[] body_)
    {
        final switch (kind)
        {
        case UnitKind.none: return;
        case UnitKind.player: return map.sendToWatchers(character, opcode, body_, Yes.includeSelf);
        case UnitKind.creature: return map.sendToObservers(creature.guid, opcode, body_);
        }
    }

    /// What changed in its fields, to those who see it.
    void flush()
    {
        final switch (kind)
        {
        case UnitKind.none: return;
        case UnitKind.player: return character.flushPlayerChanges();
        case UnitKind.creature: return map.flushCreature(creature);
        }
    }

    /// It casts `spell` at the spot `at` as a triggered spell: where its missile lands (3.3.5a's
    /// `SPELL_EFFECT_TRIGGER_MISSILE`: a siege vehicle's boulder, its spell's areas about that spot).
    void castTriggeredAt(const(SpellInfo)* spell, Position at)
    {
        import dmangos.world.spells.casting : SpellTargets, TargetFlags;

        final switch (kind)
        {
        case UnitKind.none: return;
        case UnitKind.player:
            SpellTargets targets;
            targets.mask = TargetFlags.destLocation;
            targets.dest = [at.x, at.y, at.z];
            character.spells.castSpell(spell, targets, Yes.triggered, 0);
            return;
        case UnitKind.creature:
            ai.castAimed(spell, at, triggered: true);
            return;
        }
    }

    /// It casts `spell` at `target` as a triggered spell (no cost, no cast time): a trigger effect's, a proc's.
    void castTriggered(const(SpellInfo)* spell, ulong target)
    {
        import dmangos.world.creatures.eventai : castTriggered;
        import dmangos.world.spells.casting : SpellTargets, TargetFlags;

        if (spell !is null && lore !is null && lore.scripts.rule(spell.id).triggerFromRandomEffect)
        {
            import std.random : uniform;

            const effect = uniform(0u, cast(uint) spell.effect.length, map.random);
            spell = lore.spellInfo(cast(uint) spell.simpleValue(effect));
            if (spell is null)
                return;
        }
        final switch (kind)
        {
        case UnitKind.none: return;
        case UnitKind.player:
            character.spells.castSpell(spell, SpellTargets(target ? TargetFlags.unit : TargetFlags.self,
                target ? target : character.state.guid), Yes.triggered, 0);
            return;
        case UnitKind.creature:
            ai.castSpell(spell, target, castTriggered);
            return;
        }
    }

    // -----------------------------------------------------------------------
    // The numbers its spells get
    // -----------------------------------------------------------------------

    /// Its modifier `op` of `spell` on `value` (`SPELLMOD_*`): a player's talents, a pet's or a totem's owner's
    /// (Improved Imp, Call of Flame); none for any other creature.
    T spellMod(T)(imported!"dmangos.world.spells.modifiers".SpellModOp op, const(SpellInfo)* spell, T value)
    {
        final switch (kind)
        {
        case UnitKind.none:
            return value;
        case UnitKind.player:
            return character.spells.spellMod(op, spell, value);
        case UnitKind.creature:
            auto owner = modOwner();
            if (owner is null)
                return value;
            return creature.petOwner ? owner.petAuras.spellMod(op, spell, value, creature) : owner.spells.spellMod(op, spell, value);
        }
    }

    /**
     * The share of its spell power effect `i` of `spell` adds (`bonusCoefficient`), with its modifiers of it
     * (`SPELLMOD_SPELL_BONUS_DAMAGE`, 2.x: Empowered Fireball's 15 is "an additional 15% of your bonus spell damage
     * effects": points added to the coefficient taken as a percent).
     */
    float coefficient(const(SpellInfo)* spell, size_t i)
    {
        import dmangos.world.spells.casting : bonusCoefficient;
        import dmangos.world.spells.modifiers : SpellModOp;

        const c = bonusCoefficient(*spell, i, lore.clientData, level);
        if (c <= 0)
            return c;
        return spellMod(SpellModOp.bonusDamage, spell, c * 100.0f) / 100.0f;
    }

    /// What `spell`'s threat (its damage's, its heal's) is times: its threat modifiers (`SPELLMOD_THREAT`: Shadow
    /// Affinity) and its `spell_threat` multiplier (Mind Blast's double: CMaNGOS's `GetSpellThreatMultiplier`).
    float threatFactor(const(SpellInfo)* spell)
    {
        import dmangos.world.spells.modifiers : SpellModOp;

        import dmangos.world.creatures.ai : spellAttrExNoThreat;

        // A spell that angers no one (`SPELL_ATTR_EX_NO_THREAT`: Twin Empathy, Elune's Candle): its damage none either
        // (CMaNGOS's `HandleDamageDealt`).
        if (spell.attributesEx & spellAttrExNoThreat)
            return 0;
        return spellMod(SpellModOp.threat, spell, 1.0f) * spell.casting.threatMultiplier;
    }

    /// Its spell power for spells of the schools in `schoolMask` (`SpellBaseDamageBonusDone`): its `MOD_DAMAGE_DONE`
    /// auras (a player's spirit's share too).
    int spellPower(uint schoolMask)
    {
        import dmangos.world.spells.auras : AuraType;

        final switch (kind)
        {
        case UnitKind.none: return 0;
        case UnitKind.player: return character.spells.spellPower(schoolMask);
        case UnitKind.creature:
            const own = creature.auras.totalByMiscMask(AuraType.modDamageDone, cast(int) schoolMask);
            static if (isTbc)
            {
                import dmangos.world.creatures.summonstats : ownerSpellPower;

                if (creature.petOwner || creature.guardianOwner)
                    return own + ownerSpellPower(creature, summoner(), schoolMask);
            }
            return own;
        }
    }

    /// Its healing power: its `MOD_HEALING_DONE` auras (a player's spirit's share too).
    int healingPower()
    {
        import dmangos.world.spells.auras : AuraType;

        final switch (kind)
        {
        case UnitKind.none: return 0;
        case UnitKind.player: return character.spells.healingPower();
        case UnitKind.creature: return creature.auras.total(AuraType.modHealingDone);
        }
    }

    /**
     * `damage` of `school` with what auras make of it: its own for the school and the victim's creature type
     * (`MOD_DAMAGE_PERCENT_DONE`, `MOD_DAMAGE_DONE_VERSUS`), the victim's for the school (`MOD_DAMAGE_TAKEN`,
     * `MOD_DAMAGE_PERCENT_TAKEN`).
     */
    uint damageFactors(uint damage, uint school, const ref Fighter victim)
    {
        import dmangos.world.spells.auras : AuraType;

        if (school >= 7)
            return damage;
        // Its flat bonus against the victim's creature type first (`MOD_FLAT_SPELL_DAMAGE_VERSUS`: the Holy
        // Mightstone's, `MOD_DAMAGE_DONE_CREATURE`), as CMaNGOS's `SpellDamageBonusDone` adds it before the percents.
        if (const all = auras)
            if (victim.creatureType > 0 && victim.creatureType <= 31)
            {
                const typeMask = 1 << (victim.creatureType - 1);
                const versus = all.totalByMiscMask(AuraType.modFlatSpellDamageVersus, typeMask)
                    + all.totalByMiscMask(AuraType.modDamageDoneCreature, typeMask);
                damage = versus < 0 && -versus >= damage ? 0 : cast(uint)(damage + versus);
            }
        static if (isWotlk)
            if (victim.trait) // (Dark and Light Essence, the Ooze Variable: `traitStates`)
                if (const all = auras)
                    damage = cast(uint)(damage * all.multiplier(AuraType.modDamageDoneVersusAuraState,
                        (int state) => state == traitStates[victim.trait - 1]));
        final switch (kind)
        {
        case UnitKind.none:
            return damage;
        case UnitKind.player:
            import dmangos.world.combat : takenAfterIgnored;

            float[7] taken = victim.damageTaken; // (less its reductions this player bypasses: Sanctified Wrath)
            foreach (ref t; taken)
                t = takenAfterIgnored(t, character.state.fighter.reductionIgnored);
            return character.spells.spellDamageFactors(damage, school, victim.creatureType, taken,
                victim.damageTakenFlat);
        case UnitKind.creature:
            const done = creature.auras.list.length
                ? creature.auras.multiplier(AuraType.modDamagePercentDone, (int mask) => (mask & (1 << school)) != 0, -1) : 1;
            const frenzy = creature.petData is null ? 1 : feedingFrenzy(creature, map.unit(victim.guid));
            const total = (damage * done * frenzy + victim.damageTakenFlat[school]) * victim.damageTaken[school];
            return total > 0 ? cast(uint) total : 0;
        }
    }

    /**
     * The crit chance of its spell `spell` (no victim's part): a player's from its intellect, class and level; a
     * creature's 5% (CMaNGOS's `Unit::GetCritChance`: "base crit chance, needed for units only"); and what their
     * auras add, to every spell and to its school's, and the spell's modifiers.
     */
    float spellCritChance(const(SpellInfo)* spell)
    {
        import dmangos.world.spells.auras : AuraType;
        import dmangos.world.spells.modifiers : SpellModOp;

        final switch (kind)
        {
        case UnitKind.none:
            return 0;
        case UnitKind.player:
            return character.spells.spellCritOf(spell);
        case UnitKind.creature:
            // A totem's strikes as its shaman's (upstream only: TrinityCore issue 3470)
            if (creature.totemOwner && creature.map !is null)
                if (auto owner = cast(Character) creature.map.find(creature.totemOwner))
                    if (owner.state !is null)
                        return owner.spells.spellCritOf(spell);
            enum float creatureBase = 5;
            return creatureBase + spellMod(SpellModOp.critChance, spell, 0) + creature.auras.total(AuraType.modSpellCritChance)
                + creature.auras.totalByMiscMask(AuraType.modSpellCritChanceSchool, 1 << spell.casting.school)
                + (creature.petData is null ? 0 : creature.petData.ownerShare.crit);
        }
    }

    /// The crit chance of `spell` at `victim`: a melee or ranged ability's is its weapon's, a spell's the spell crit
    /// (`spellCritChance`); a player's class rules add theirs (Shatter).
    float critChance(const(SpellInfo)* spell, UnitRef victim)
    {
        import dmangos.world.combat : AttackType, meleeCritChance = critChance;
        import dmangos.world.spells.modifiers : SpellModOp;

        final switch (kind)
        {
        case UnitKind.none:
            return 0;
        case UnitKind.player:
            return character.spells.critChanceOf(spell, victim);
        case UnitKind.creature:
            if (victim && weaponCrit(spell))
                return meleeCritChance(creature.fighter, victim.fighter, spell.casting.dmgClass == DamageClass.ranged
                    ? AttackType.ranged : AttackType.mainHand) + spellMod(SpellModOp.critChance, spell, 0);
            return spellCritChance(spell);
        }
    }

    /// Whether `spell` is a melee or ranged ability: it crits as its weapon does, for double.
    static bool weaponCrit(const(SpellInfo)* spell) pure nothrow @nogc @safe
    {
        return spell.casting.dmgClass == DamageClass.melee || spell.casting.dmgClass == DamageClass.ranged;
    }

    /**
     * A crit's damage (CMaNGOS's `GetCritMultiplier`): double for a melee or ranged ability, half again for a spell,
     * times what `MOD_CRIT_PERCENT_VERSUS` adds against `victimType` (the Slaying talents); the bonus over the damage
     * more by the spell's modifiers (`SPELLMOD_CRIT_DAMAGE_BONUS`: Ice Shards, Ruin double a spell's half). The
     * multiplier is more by `MOD_CRIT_DAMAGE_BONUS` of the spell's school (a meta gem's "3% increased critical
     * damage": a spell's 150% to 154.5%, then Ice Shards' 209%; TrinityCore issue 15099: it was a swing's alone).
     */
    uint critDamage(const(SpellInfo)* spell, uint damage, uint victimType = 0)
    {
        import dmangos.world.combat : creatureTypes;
        import dmangos.world.spells.auras : AuraType;
        import dmangos.world.spells.modifiers : SpellModOp;

        const versus = victimType && victimType < creatureTypes ? fighter.critVersus[victimType] : 0;
        const set = auras;
        const school = spell.casting.school;
        const gem = set is null || !set.list.length ? 1.0f
            : set.multiplier(AuraType.modCritDamageBonus, (int mask) => (mask & (1 << school)) != 0);
        const multiplier = (weaponCrit(spell) ? 2.0f : 1.5f) * (1 + versus / 100) * gem;
        const bonus = versus || gem != 1 ? cast(uint)(damage * (multiplier - 1) + 0.5f) // (rounded)
            : weaponCrit(spell) ? damage : damage / 2;
        return damage + spellMod(SpellModOp.critDamageBonus, spell, bonus);
    }

    /**
     * What its spells of `school` change of a target's resistance (negative: less): its `MOD_TARGET_RESISTANCE`
     * (Arcane Subtlety) and, a 3.3.5a player's magic, its gear's spell penetration (TrinityCore 3.3.5
     * `GetSpellPenetrationItemMod`).
     */
    int resistanceModifier(uint school)
    {
        import dmangos.world.spells.auras : AuraType;

        if (school >= 7)
            return 0;
        int modifier = auras.totalByMiscMask(AuraType.modTargetResistance, 1 << school);
        static if (isWotlk)
            if (kind == UnitKind.player && school != 0)
                modifier -= character.state.stats.spellPenetration;
        return modifier;
    }

    /// A target's resistance to `school` as its spells meet it: less by `resistanceModifier`, never below none.
    int targetResistance(int resistance, uint school)
    {
        const reduced = resistance + resistanceModifier(school);
        return reduced > 0 ? reduced : 0;
    }

    /// Percent less often its spells miss: its `MOD_SPELL_HIT_CHANCE` auras and the spell's modifiers
    /// (`SPELLMOD_RESIST_MISS_CHANCE`: Arcane Focus).
    float hitBonus(const(SpellInfo)* spell)
    {
        import dmangos.world.spells.auras : AuraType;
        import dmangos.world.spells.modifiers : SpellModOp;

        final switch (kind)
        {
        case UnitKind.none: return 0;
        case UnitKind.player: return character.spells.spellHitBonusOf(spell);
        case UnitKind.creature: return creature.auras.total(AuraType.modSpellHitChance) + spellMod(SpellModOp.resistMissChance, spell, 0);
        }
    }

    /// It dealt `damage` with a spell: it is in combat (a player for a while; a creature's pursuit restarts).
    void enteredCombat(uint damage)
    {
        final switch (kind)
        {
        case UnitKind.none:
            return;
        case UnitKind.player:
            return character.melee.enterCombatFor(character.melee.combatLinger);
        case UnitKind.creature:
            if (damage)
                ai.triggerCombatTimer();
            return;
        }
    }

    /**
     * Its spell `spell` hurt `victim` for `damage` (`periodic`: a tick): its procs and the victim's (a player's proc
     * engine; a pet's, `dmangos.world.creatures.procs`); a creature's script hears of a kill.
     */
    void damageDealt(const(SpellInfo)* spell, UnitRef victim, Flag!"crit" crit, uint damage, Flag!"periodic" periodic)
    {
        final switch (kind)
        {
        case UnitKind.none:
            return;
        case UnitKind.player:
            import dmangos.world.spells.damage : foreverDamageDone;

            // (a Forever realm's talents: Dark Inspiration, Demonic Energies, Bane of Havoc)
            foreverDamageDone(this, spell, victim, damage, periodic);
            if (!victim.alive)
                return;
            if (periodic)
                character.procs.tickProcs(victim, spell, damage);
            else
            {
                character.spells.spellHitProcs(spell, victim, crit, damage);
                character.classRules.survivedSpellDamage(spell, damage); // (Shadow Word: Death's backlash)
            }
            return;
        case UnitKind.creature:
            if (!periodic)
                ai.tellDirectSpellDamage(victim.combatGuid, spell.id, damage);
            return ai.spellDamageDealt(spell, victim, crit, damage);
        }
    }

    /**
     * The amount of effect `i` of `spell` as it casts it (`SpellCast` its cast's): a player's rolled (or its cast's
     * own) with its combo points and modifiers; a creature's rolled at its level and scaled by it, a pet's or a
     * totem's with its owner's talents.
     */
    int effectAmount(const(SpellInfo)* spell, size_t i)
    {
        final switch (kind)
        {
        case UnitKind.none: return 0;
        case UnitKind.player: return character.spells.effectAmount(spell, i);
        case UnitKind.creature:
            if (custom.has(i))
                return custom.values[i];
            int amount = ai.effectAmount(spell, i);
            if (vehicleComboPoints)
            {
                const rule = lore.scriptRuntime.rule(spell.id);
                amount += cast(int)(spell.casting.pointsPerComboPoint[i] * vehicleComboPoints)
                    + rule.vehicleComboBonusBeyondFirst[i] * (vehicleComboPoints - 1);
            }
            return amount;
        }
    }

    /// `ms` of `spell`'s duration as its modifiers make it (`SPELLMOD_DURATION`: a player's talents, a finisher's
    /// combo points; a pet's or a totem's owner's: Improved Succubus).
    int modDuration(const(SpellInfo)* spell, int ms)
    {
        import dmangos.world.spells.casting : comboDuration;
        import dmangos.world.spells.modifiers : SpellModOp;

        final switch (kind)
        {
        case UnitKind.none: return ms;
        case UnitKind.player: return character.spells.modDuration(spell, ms);
        case UnitKind.creature:
            if (vehicleComboPoints)
                if (const entry = lore.clientData.spellDurations.lookup(spell.casting.durationIndex))
                    ms = comboDuration(ms, entry.maximum, vehicleComboPoints);
            return ms > 0 ? spellMod(SpellModOp.duration, spell, ms) : ms;
        }
    }

    package(dmangos.world) void addComboPointEffect(const(SpellInfo)* spell, ulong to, int amount, bool triggered)
    {
        if (auto player = character)
        {
            if (to != guid)
                player.spells.combo.add(to, amount);
        }
        else if (ai !is null && !triggered)
            ai.addVehicleCombo(spell, to, amount);
    }

    /// A log about `target` (it or another unit) for everyone who sees `target`, and for a player caster itself.
    void tellAround(ulong target, const Packet packet)
    {
        tellAround(target, packet.opcode, packet.body_);
    }

    /// ditto
    void tellAround(ulong target, Opcode opcode, const(ubyte)[] body_)
    {
        final switch (kind)
        {
        case UnitKind.none: return;
        case UnitKind.player: return character.auras.tellAround(target, opcode, body_);
        case UnitKind.creature: return map.sendToObservers(target, opcode, body_);
        }
    }

    /// Its power type (`UNIT_FIELD_BYTES_0`'s fourth byte: mana, rage, focus, energy).
    @property ubyte powerType()
    {
        import dmangos.protocol.updatefields : UNIT_FIELD_BYTES_0;

        return kind == UnitKind.none ? 0 : fields.getByte!UNIT_FIELD_BYTES_0(3);
    }

    /**
     * The player whose talents change its spells (CMaNGOS's `GetSpellModOwner`): a player itself, a pet's or a
     * totem's owner in the world here; null for any other creature.
     */
    Character modOwner()
    {
        return kind == UnitKind.creature ? playerOf(creature.petOwner ? creature.petOwner : creature.totemOwner) : character;
    }

    /// Whose pet, totem or guardian it is, if that player is here.
    private Character summoner()
    {
        return playerOf(creature.petOwner ? creature.petOwner : creature.guardianOwner);
    }

    private Character playerOf(ulong owner)
    {
        if (!owner)
            return null;
        auto unit = map.unit(owner);
        return unit.kind == UnitKind.player && unit.session.state !is null ? unit.session : null;
    }
}
