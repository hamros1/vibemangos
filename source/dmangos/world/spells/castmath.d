/**
 * A player's weapon abilities' damage and its casts' haste, mixed into `dmangos.world.spells.spellhandlers.Spells`:
 * a weapon damage effect's blow (its weapon's damage, normalized for an instant attack, its bonus, Devastate's per
 * Sunder Armor, Mutilate's against the poisoned; the crit, the block), what a cast takes of its time (casting speed,
 * 2.4.3's ranged speed for a shot) and the global cooldown. Its names resolve where it is mixed in.
 */
module dmangos.world.spells.castmath;

/// ditto
mixin template CastMath()
{
    /**
     * The global cooldown `spell` starts. Patch 2.4.0: "Spell haste now reduces the global cooldown on spells, down to
     * a minimum of 1 second": a spell's (not a weapon's or an ability's) by the player's casting speed.
     */
    private int globalCooldownMs(const(SpellInfo)* spell)
    {
        // (3.3.5a's `SPELLMOD_GLOBAL_COOLDOWN`, 21: Cat Form's Feline Grace, 1.12's old casting time op)
        static if (isWotlk)
            const base = spellMod(SpellModOp.globalCooldown, spell, cast(int) spell.casting.startRecoveryTime);
        else
            const base = cast(int) spell.casting.startRecoveryTime;
        // (a spell: of the magic class, or of none paid in mana, Arcane Missiles, Evocation, a buff; not a rogue's or
        // warrior's ability)
        enum uint mana = 0;
        static if (isTbc)
            if (spell.casting.dmgClass == DamageClass.magic
                    || (spell.casting.dmgClass == DamageClass.none && spell.casting.powerType == mana))
            {
                const hasted = cast(int)(base * me.state.castSpeedFactor());
                return hasted < 1000 ? (base < 1000 ? base : 1000) : hasted;
            }
        return base;
    }

    /**
     * 2.x: a normalized weapon ability's (`NORMALIZED_WEAPON_DMG`, 121: Mortal Strike, Mangle, Steady Shot...) attack
     * power at the weapon kind's normalized speed, not its own (1.7 seconds a dagger, 2.4 another one-handed weapon,
     * 3.3 a two-handed one, 2.8 a ranged weapon: the figures the cores and the game's guides share; no tooltip gives
     * them), as the change to the swing's attack power.
     */
    private float normalizedSpeedTerm(const(SpellInfo)* spell, AttackType type)
    {
        static if (isTbc)
        {
            if (!spell.hasEffect(SpellEffect.normalizedWeaponDmg))
                return 0;
            enum uint dagger = 15;
            const slot = type == AttackType.ranged ? equipmentSlotRanged
                : type == AttackType.offHand ? equipmentSlotOffhand : equipmentSlotMainhand;
            const weapon = me.state.inventory.equipped(slot);
            if (weapon is null || weapon.proto is null || !weapon.proto.details.delay)
                return 0;
            const normal = type == AttackType.ranged ? 2.8f : weapon.proto.subClass == dagger ? 1.7f
                : weapon.proto.inventoryType == InventoryType.twoHandWeapon ? 3.3f : 2.4f;
            const power = type == AttackType.ranged ? me.state.stats.rangedAttackPower : me.state.stats.attackPower;
            return power / 14.0f * (normal - weapon.proto.details.delay / 1000.0f);
        }
        else
            return 0;
    }

    /// 2.4.3's Devastate (the warrior's family flag 0x4000 with a weapon percent): its bonus a Sunder Armor.
    private static bool isDevastate(const(SpellInfo)* spell) pure nothrow @nogc @safe
    {
        return isTbc && !isWotlk && spell.casting.spellFamilyName == 4 && (spell.casting.spellFamilyFlags & 0x4000)
            && spell.hasEffect(SpellEffect.weaponPercentDamage);
    }

    /**
     * What a cast of `spell` takes of its time: a spell the player's casting speed; 2.4.3's ranged ability (Steady
     * Shot, Aimed Shot, Multi-Shot) the ranged attack's speed, its weapon's swing as hasted; a melee one (Slam) none.
     */
    private float castHaste(const(SpellInfo)* spell)
    {
        static if (isTbc && !isWotlk)
        {
            if (spell.casting.dmgClass == DamageClass.melee)
                return 1;
            if (spell.casting.dmgClass == DamageClass.ranged)
            {
                const weapon = me.state.inventory.equipped(equipmentSlotRanged);
                const delay = weapon is null || weapon.proto is null ? 0 : weapon.proto.details.delay;
                const now = me.state.stats.attackTime[2];
                return delay && now ? float(now) / delay : 1;
            }
        }
        return me.state.castSpeedFactor();
    }

    /**
     * Weapon damage: the weapon's damage, plus the effect's bonus (or times its percentage),
     * less armor; a crit is double (the melee crit chance); a block takes off what the shield stops.
     */
    package(dmangos.world) void weaponSpellDamage(const(SpellInfo)* spell, size_t i, UnitRef victim, int value)
    {
        // Only the first weapon damage effect deals the damage; the others add to it.
        foreach (j; 0 .. i)
            if (isWeaponDamage(spell.effect[j]))
                return;
        const mine = me.state.fighter, it = victim.fighter;
        enum uint requiresOffHand = 0x0100_0000; // SPELL_ATTR_EX3_REQ_OFFHAND: Whirlwind's off-hand blow
        const type = spell.casting.dmgClass == DamageClass.ranged || spell.usesRangedSlot ? AttackType.ranged
            : spell.casting.attributesEx3 & requiresOffHand ? AttackType.offHand : AttackType.mainHand;
        float damage = weaponDamage(mine, type, me.map.random) + normalizedSpeedTerm(spell, type);
        // A ranged attack's attack power against a marked victim (Hunter's Mark: `RANGED_ATTACK_POWER_ATTACKER_BONUS`),
        // at the weapon's speed as attack power counts (CMaNGOS's `MeleeDamageBonusDone`).
        if (type == AttackType.ranged)
        {
            damage += me.effects.rangedAttackerBonus(victim) / 14.0f * me.state.stats.attackTime[AttackType.ranged] / 1000;
            me.classRules.markStruck(victim.combatGuid); // (Hunter's Mark's growth)
        }
        else // (its melee part: `MELEE_ATTACK_POWER_ATTACKER_BONUS`, Expose Weakness's, 2.4.3's Hunter's Mark's)
            damage += attackPowerAgainst(mine, it, type);
        float percent = 100, fixed = 0;
        foreach (j; i .. 3)
        {
            const v = j == i ? value : effectMod(spell, j, effectValue(*spell, j, me.state.level, uniform01(me.map.random)));
            if (spell.effect[j] == SpellEffect.weaponPercentDamage)
                percent = v;
            else if (isWeaponDamage(spell.effect[j]))
                fixed += isDevastate(spell) ? v * me.classRules.sundersOn(victim) : v;
        }
        // The fixed bonus is by the weapon percentage too, but Ambush's by its own (`EffectWeaponDmg`).
        const bonusFactor = me.classRules.weaponBonusFactor(spell);
        damage = damage * percent / 100 + fixed * (bonusFactor ? bonusFactor : percent / 100);
        // 2.4.3's Mutilate (its blows 0x200000000, 0x400000000): "Damage is increased by 50% against Poisoned targets"
        static if (isTbc && !isWotlk)
            if (spell.casting.spellFamilyName == 8 && (spell.casting.spellFamilyFlags & 0x6_0000_0000))
                if (auto set = victim.auraSet)
                {
                    enum uint dispelPoison = 4;
                    foreach (aura; set.list)
                        if (aura.spell.casting.dispel == dispelPoison)
                        {
                            damage *= 1.5f;
                            break;
                        }
                }
        damage *= me.classRules.dirtyDeedsFactor(victim) * me.classRules.diseaseStrikeFactor(spell, victim);
        // The ability's damage modifiers (Aggression, Opportunity: "increases the damage of your Sinister Strike"),
        // then what the auras of both make of a blow of its school, as of a swing (Enrage's more, Hemorrhage's).
        const school = spell.casting.school;
        damage = spellMod(SpellModOp.damage, spell, damage);
        {
            import dmangos.world.combat : damageFactor;

            damage *= damageFactor(mine, it, type, school);
            static if (isTbc && !isWotlk) // Mangle; Blessed Life's half
            {
                damage *= victim.auraSet is null ? 1 : victim.auraSet.mangleFactor(*spell);
                if (it.halvedChance > 0 && uniform01(me.map.random) * 100 < it.halvedChance)
                    damage /= 2;
            }
            if (school < 7 && it.damageTakenFlat[school])
                damage = max(0.0f, damage + it.damageTakenFlat[school] * it.damageTaken[school]);
        }
        // Armor takes off a physical strike's, not a holy one's (Seal of Command's: its spell's school).
        if (school == 0)
            damage = armorReducedDamage(mine.level, armorAgainst(mine, it), damage);
        // Its crit chance with the ability's modifiers (Improved Backstab, Cold Blood), its bonus with theirs (Impale).
        bool crit;
        if (uniform01(me.map.random) * 100 < critChanceOf(spell, victim))
        {
            crit = true;
            damage = critDamage(spell, cast(uint) damage, it.creatureType);
        }
        uint blocked;
        if (uniform01(me.map.random) * 100 < blockChance(it, mine, type))
            blocked = 0; // creatures carry no shield values yet
        uint total = damage > 0 ? cast(uint) damage : 0;
        const absorbed = victim.absorb(school, total);
        me.map.sendToWatchers(me, nonMeleeDamageLog(target: victim.combatGuid, attacker: me.state.guid,
            spell.id, total, school, absorbed, 0, No.periodic, blocked, crit ? Yes.crit : No.crit), Yes.includeSelf);
        me.melee.enterCombatFor(me.melee.combatLinger);
        final switch (victim.kind)
        {
        case UnitKind.none:
            break;
        case UnitKind.creature:
            spellAttacked(victim.creature, total, tick: false, school);
            static if (isTbc) // (a crit lets it use what needs one, as at a player: Rampage, Kill Command)
                if (crit)
                    me.classRules.landedCrit();
            break;
        case UnitKind.player:
            import dmangos.world.combat.unit : Blow, dealDamage;

            if (victim.alive)
            {
                auto blow = Blow.spell(school, crit);
                blow.by = spell;
                dealDamage(me.unit, victim, total, blow);
            }
            break;
        }
        spellHitProcs(spell, victim, crit, total, cast(ubyte) type);
        me.classRules.diseaseStrikeLanded(spell, victim, total); // (3.3.5a: by the Death Knight's diseases there)
        // A weapon's chance on hit and its enchantments (poisons, Crusader, Flametongue) on an ability's hit, as on a
        // swing's (Instant Poison: "Each strike has a 20% chance of poisoning the enemy")
        me.melee.castItemCombatSpells(victim, type);
    }

    /**
     * The unit this player's `spell` at `targets` goes to: a Grounding Totem's, for a cast not `triggered`
     * (`dmangos.world.spells.spawning.groundedAt`); else its target's.
     */
    private ulong grounded(const(SpellInfo)* spell, const ref SpellTargets targets, bool triggered)
    {
        import dmangos.world.spells.caster : Caster;
        import dmangos.world.spells.spawning : groundedAt;

        if (triggered || !(targets.mask & TargetFlags.unit))
            return targets.unit;
        auto self = Caster.of(me);
        return groundedAt(self, spell, targets.unit, castTime(*spell, env.clientData, me.state.level) + 1000);
    }

    /// `miss`, or a reflect where `target` is an enemy player whose Spell Reflection (or ward) sends `spell` back.
    private SpellMissInfo playerReflect(const(SpellInfo)* spell, ulong target, SpellMissInfo miss)
    {
        if (miss == SpellMissInfo.none && target != me.state.guid)
            if (auto other = enemyPlayer(target))
                return other.classRules.reflectsSpell(spell) ? SpellMissInfo.reflect : miss;
        return miss;
    }

    /**
     * `spell`'s targets were rolled (`results`): the enemy players that reflected it (`playerReflect`) cast it back
     * at this player; on 3.3.5a, each target it landed on counts for this player's criteria of casting it, and a
     * player's of being its target (TrinityCore's `CAST_SPELL2` and `BE_SPELL_TARGET`, as a spell hits a unit).
     */
    private void resultsRolled(const(SpellInfo)* spell, const(TargetResult)[] results)
    {
        foreach (r; results)
            if (r.miss == SpellMissInfo.reflect)
                if (auto other = enemyPlayer(r.guid))
                    other.classRules.reflectBack(spell, me.state.guid);
        imported!"dmangos.world.spells.effects".countLanded(me.map, spell, results, me);
    }

    /**
     * What an ability that failed to hit (missed, dodged, parried) gives back of the power it `paid`: a rage or
     * energy ability (`SPELL_ATTR_EX_DISCOUNT_POWER_ON_MISS`) four fifths (CMaNGOS's `Spell::finish`); 2.4.3's Quick
     * Recovery (31244, 31245), "your finishing moves cost $s1% less Energy when they fail to hit" (its tooltip),
     * that share of a finisher's.
     */
    private void refundOnMiss(const(SpellInfo)* spell, const(TargetResult)[] results, int paid)
    {
        import dmangos.world.spells.combopoints : ComboPoints;

        enum uint discountPowerOnMiss = 0x08000000; // SPELL_ATTR_EX_DISCOUNT_POWER_ON_MISS
        if (paid <= 0)
            return;
        bool failed;
        foreach (r; results)
            failed |= r.miss == SpellMissInfo.miss || r.miss == SpellMissInfo.dodge || r.miss == SpellMissInfo.parry
                || r.miss == SpellMissInfo.deflect;
        if (!failed)
            return;
        float back = spell.attributesEx & discountPowerOnMiss ? 0.8f : 0;
        static if (isTbc && !isWotlk)
            if (ComboPoints.usedBy(*spell))
                foreach (aura; me.state.auras.list)
                    if (aura.spell.id == 31_244 || aura.spell.id == 31_245)
                        back = back > aura.amount[0] / 100.0f ? back : aura.amount[0] / 100.0f;
        if (back > 0)
            me.state.modifyPower(cast(Power) spell.casting.powerType, cast(int)(paid * back));
    }
}
