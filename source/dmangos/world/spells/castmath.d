/**
 * A player's weapon abilities' damage and its casts' haste, mixed into `dmangos.world.spells.spellhandlers.Spells`:
 * a weapon damage effect's blow (its weapon's damage, normalized for an instant attack, its bonus, Devastate's per
 * Sunder Armor, Mutilate's against the poisoned; the crit, the block), what a cast takes of its time (casting speed,
 * 2.4.3's ranged speed for a shot), the global cooldown and the spell hit and crit. Its names resolve where it is mixed in.
 */
module dmangos.world.spells.castmath;

/// ditto
mixin template CastMath()
{
    import dmangos.rules : rules;
    import dmangos.world.combat : resilientAgainst;
    import dmangos.world.spells.foreverdruid : rendAndTearFactor;
    import dmangos.world.spells.foreverrules : spearingStrikeOn;
    import dmangos.world.spells.relics : relicBonus;
    import dmangos.world.spells.tooltipformula : Binding;

    private enum uint standardRecoveryCategory = 133;
    static if (isWotlk)
        private MonoTime[uint] otherGlobalCooldowns;

    package(dmangos.world) bool onGlobalCooldown(uint category, MonoTime now)
    {
        if (category == standardRecoveryCategory)
            return gcdReadyAt > now;
        static if (isWotlk)
            return otherGlobalCooldowns.get(category, MonoTime.init) > now;
        else
            return false;
    }

    private void startGlobalCooldown(const(SpellInfo)* spell)
    {
        const category = spell.casting.startRecoveryCategory;
        if (!category || (!rules.globalCooldownByCategory && category != standardRecoveryCategory))
            return;
        const duration = globalCooldownMs(spell);
        if (duration <= 0)
            return;
        const readyAt = env.now() + duration.msecs;
        if (category == standardRecoveryCategory)
            gcdReadyAt = readyAt;
        else static if (isWotlk)
            otherGlobalCooldowns[category] = readyAt;
    }

    static if (isWotlk)
    {
        private void cancelGlobalCooldown(const(SpellInfo)* spell)
        {
            if (!spell.casting.startRecoveryTime)
                return;
            const category = spell.casting.startRecoveryCategory;
            if (category == standardRecoveryCategory)
                gcdReadyAt = MonoTime.init;
            else
                otherGlobalCooldowns.remove(category);
        }

        private GlobalCooldownHandoff[] snapshotOtherGlobalCooldowns(MonoTime now)
        {
            import std.algorithm.sorting : sort;

            GlobalCooldownHandoff[] live;
            foreach (category; otherGlobalCooldowns.keys.sort)
            {
                const ms = (otherGlobalCooldowns[category] - now).total!"msecs";
                if (ms > 0)
                    live ~= GlobalCooldownHandoff(category, cast(int) ms);
            }
            return live;
        }
    }

    /**
     * The global cooldown `spell` starts. Patch 2.4.0: "Spell haste now reduces the global cooldown on spells, down to
     * a minimum of 1 second": a spell's (not a weapon's or an ability's) by the player's casting speed.
     */
    private int globalCooldownMs(const(SpellInfo)* spell)
    {
        static if (isWotlk)
        {
            import std.algorithm.comparison : clamp;

            // Spell_C_StartSpellCooldown applies spell modifiers before haste, then caps hasted 1.5 s GCDs.
            const base = cast(int) spell.casting.startRecoveryTime;
            const duration = spellMod(SpellModOp.globalCooldown, spell, base);
            const defense = spell.casting.dmgClass;
            enum uint abilities = 0x10, ranged = 0x2;
            if (spell.casting.startRecoveryCategory == standardRecoveryCategory && base == 1500
                && defense != DamageClass.melee && defense != DamageClass.ranged
                && !(spell.attributes & (abilities | ranged)))
                return clamp(cast(int) (duration * me.state.castSpeedFactor()), 1000, 1500);
            return duration;
        }
        else
        {
            const base = cast(int) spell.casting.startRecoveryTime;
            // In TBC, haste affects magic and unclassified mana spells, including buffs.
            enum uint mana = 0;
            static if (isTbc)
                if (spell.casting.dmgClass == DamageClass.magic
                    || (spell.casting.dmgClass == DamageClass.none && spell.casting.powerType == mana))
                {
                    const hasted = cast(int) (base * me.state.castSpeedFactor());
                    return hasted < 1000 ? (base < 1000 ? base : 1000) : hasted;
                }
            return base;
        }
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
    /**
     * A Forever realm's Improved Whirlwind ("increases the damage it deals to the closest enemy by $s2%"): its percent
     * (`foreverrules.improvedWhirlwindPercent`) if `victim` is the closest enemy within Whirlwind's 8 yards; else 0.
     */
    private int improvedWhirlwindBonus(const(SpellInfo)* spell, UnitRef victim)
    {
        import dmangos.world.spells.foreverrules : improvedWhirlwindPercent;

        const percent = improvedWhirlwindPercent(env.clientData, *spell, me.state.auras.list);
        if (!percent || !victim)
            return 0;
        const at = me.state.position, distance = at.distanceSq(victim.position);
        foreach (creature; me.map.creaturesNear(at, 8))
            if (creature.guid != victim.combatGuid && creature.alive && spellEnemy(creature)
                    && at.distanceSq(creature.position) < distance)
                return 0;
        foreach (other; me.map.playersNear(at, 8))
            if (other.combatGuid != victim.combatGuid && other.alive && enemyPlayer(other.combatGuid) !is null
                    && at.distanceSq(other.position) < distance)
                return 0;
        return percent;
    }

    /**
     * 2.4.3's Heroic Strike (its ranks 10 and 11, whose tooltip says so): "Causes ${0.35*$m1} additional damage
     * against Dazed targets". Dazed: a slow of icon 15 that no dispel takes (as Steady Shot's: `tbcclassrules`).
     */
    private static float heroicStrikeDazedShare(const(SpellInfo)* spell, UnitRef victim)
    {
        import std.algorithm.searching : any;

        enum uint dazedIcon = 15, rank10 = 29_707, rank11 = 30_324;
        if (!isTbc || isWotlk || (spell.id != rank10 && spell.id != rank11) || victim.auraSet is null)
            return 0;
        return victim.auraSet.list.any!(a => a.has(AuraType.modDecreaseSpeed)
            && a.spell.casting.spellIconId == dazedIcon && a.spell.casting.dispel == 0) ? 0.35f : 0;
    }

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
            damage += effects.rangedAttackerBonus(victim) / 14.0f * me.state.stats.attackTime[AttackType.ranged] / 1000;
            classRules.markStruck(victim.combatGuid); // (Hunter's Mark's growth)
        }
        else // (its melee part: `MELEE_ATTACK_POWER_ATTACKER_BONUS`, Expose Weakness's, 2.4.3's Hunter's Mark's)
            damage += attackPowerAgainst(mine, it, type);
        float percent = 100, fixed = 0;
        int dummy; // (its dummy's value: a Forever realm's Spearing Strike's $s3)
        foreach (j; i .. 3)
        {
            const v = j == i ? value : effectMod(spell, j, effectValue(*spell, j, me.state.level, uniform01(me.map.random)));
            if (spell.effect[j] == SpellEffect.weaponPercentDamage)
                percent = v;
            else if (spell.effect[j] == SpellEffect.dummy)
                dummy = v;
            else if (isWeaponDamage(spell.effect[j]))
                fixed += (isDevastate(spell) ? v * classRules.sundersOn(victim) : v)
                    * (1 + heroicStrikeDazedShare(spell, victim));
        }
        if (env.settings.forever) // (Spearing Strike's; Improved Whirlwind's at the closest enemy; Rend and Tear's)
            percent = spearingStrikeOn(env.clientData, spell.id, percent, dummy, victim)
                * (1 + improvedWhirlwindBonus(spell, victim) / 100.0f) * (victim.auraSet is null ? 1
                : rendAndTearFactor(env.clientData, me.state.auras.list, victim.auraSet.list, *spell));
        // The fixed bonus is by the weapon percentage too, but Ambush's by its own (`EffectWeaponDmg`).
        const bonusFactor = classRules.weaponBonusFactor(spell);
        damage = damage * percent / 100 + fixed * (bonusFactor ? bonusFactor : percent / 100);
        // 2.4.3's Mutilate (its blows 0x200000000, 0x400000000): "Damage is increased by 50% against Poisoned targets";
        // a Forever realm's has the same blows and the same 50% ($m4: its fourth effect, which a 1.12 record lacks)
        static if (!isWotlk)
            if ((isTbc || env.settings.forever) && spell.casting.spellFamilyName == 8
                && (spell.casting.spellFamilyFlags & 0x6_0000_0000))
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
        damage *= classRules.dirtyDeedsFactor(victim) * classRules.diseaseStrikeFactor(spell, victim);
        // The ability's damage modifiers (Aggression, Opportunity: "increases the damage of your Sinister Strike"),
        // then what the auras of both make of a blow of its school, as of a swing (Enrage's more, Hemorrhage's).
        // A wand's shot is of the wand's school (`SPELL_ATTR_EX3_REQ_WAND`; Shoot's says physical: TrinityCore 16058).
        enum uint requiresWand = 0x0040_0000;
        const wand = spell.casting.attributesEx3 & requiresWand ? me.state.inventory.equipped(equipmentSlotRanged) : null;
        const school = wand !is null && wand.proto !is null ? wand.proto.details.damage[0].school : spell.casting.school;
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
        total = resilientAgainst(total, mine, it, spell.casting.dmgClass); // (3.3.5a's resilience)
        const absorbed = victim.absorb(school, total);
        me.map.sendToWatchers(character, nonMeleeDamageLog(target: victim.combatGuid, attacker: me.state.guid,
            spell.id, total, school, absorbed, 0, No.periodic, blocked, crit ? Yes.crit : No.crit), Yes.includeSelf);
        melee.enterCombatFor(melee.combatLinger);
        final switch (victim.kind)
        {
        case UnitKind.none:
            break;
        case UnitKind.creature:
            spellAttacked(victim.creature, total, tick: false, school);
            static if (isTbc) // (a crit lets it use what needs one, as at a player: Rampage, Kill Command)
                if (crit)
                    classRules.landedCrit();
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
        classRules.diseaseStrikeLanded(spell, victim, total); // (3.3.5a: by the Death Knight's diseases there)
        // A weapon's chance on hit and its enchantments (poisons, Crusader, Flametongue) on an ability's hit, as on a
        // swing's (Instant Poison: "Each strike has a 20% chance of poisoning the enemy")
        melee.castItemCombatSpells(victim, type);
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
        auto self = Caster.of(character);
        return groundedAt(self, spell, targets.unit, castTime(*spell, env.clientData, me.state.level) + 1000);
    }

    /// `miss`, or a reflect where `target` is an enemy player whose Spell Reflection (or ward) sends `spell` back; an
    /// absorb where its ward negates it (a Forever realm's Frost Warding).
    private SpellMissInfo playerReflect(const(SpellInfo)* spell, ulong target, SpellMissInfo miss)
    {
        if (miss == SpellMissInfo.none && target != me.state.guid)
            if (auto other = enemyPlayer(target))
                return other.classRules.wardedMiss(spell, sendingBack: false);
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
        imported!"dmangos.world.spells.effects".countLanded(me.map, spell, results, character);
    }

    /// A cast of `spell` done (not a triggered one's: `triggered`): what it gives back if it failed (`refundOnMiss`);
    /// 3.3.5a's aura state freedom and Fingers of Frost charge it used (a missile's charge as it lands).
    private void castSpent(const(SpellInfo)* spell, const(TargetResult)[] results, int paid, bool triggered)
    {
        import std.algorithm.searching : any;

        refundOnMiss(spell, results, paid);
        if (!pendingHits.any!(h => h.spell is spell))
            fingersOfFrostCharge(spell, triggered);
        static if (isWotlk)
            if (!triggered)
                classRules.auraStateFreeSpent(spell);
    }

    /// A cast whose missiles have all landed: the charged modifiers it `had` at its start (`spendChargedMods`), its
    /// Fingers of Frost charge.
    private void missileSpent(const(SpellInfo)* spell, Aura[] had, bool triggered)
    {
        spendChargedMods(spell, had, triggered);
        fingersOfFrostCharge(spell, triggered);
    }

    /// Fingers of Frost's charge `spell` used, not a triggered one (3.3.5a's; a Forever realm's: foreverrules): as
    /// its cast ends, a missile's as it lands (after its damage, which the charge made the Frozen target's).
    private void fingersOfFrostCharge(const(SpellInfo)* spell, bool triggered)
    {
        if (triggered)
            return;
        static if (isWotlk)
            classRules.fingersOfFrostSpent(spell);
        else static if (!isTbc)
            if (env.settings.forever)
                classRules.fingersOfFrostSpent(spell);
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
        static if (isTbc) // (3.3.5a's: "refund $s1% of their Energy cost when they fail to hit", the same ranks)
            if (ComboPoints.usedBy(*spell))
                foreach (aura; me.state.auras.list)
                    if (aura.spell.id == 31_244 || aura.spell.id == 31_245)
                        back = back > aura.amount[0] / 100.0f ? back : aura.amount[0] / 100.0f;
        if (back > 0)
            me.state.modifyPower(cast(Power) spell.casting.powerType, cast(int)(paid * back));
    }

    /**
     * Effect `i` of `spell`'s amount (`rolled`) by its tooltip and a finishing move's combo points:
     * $(UL
     * $(LI 3.3.5a: by its tooltip's formula, where it has one with the attack power in it
     *   (`dmangos.world.spells.tooltipformula`), not for a cast's own value (`custom`); a finishing move's line by its
     *   combo points has their amount in it.)
     * $(LI Else more for each combo point (`EffectPointsPerComboPoint`); 2.4.3's Eviscerate 3% of the attack power a
     *   point too (CMaNGOS's `EffectSchoolDMG`).))
     */
    private int amountByTooltip(const(SpellInfo)* spell, size_t i, int rolled, bool custom)
    {
        import dmangos.world.spells.setbonuses : perComboPoint;

        const amount = amountOfTooltip(spell, i, rolled, custom);
        // (a strike's own is added by the class rules: `ClassRules.schoolDamage`)
        return spell.effect[i] == SpellEffect.applyAura ? amount + perComboPoint(character, spell, i, combo.spending) : amount;
    }

    /// ditto, without the sets' and relics' more
    private int amountOfTooltip(const(SpellInfo)* spell, size_t i, int rolled, bool custom)
    {
        import std.math : isNaN, lround;

        static if (isWotlk)
            if (!custom)
                if (auto b = env.worldData.spells.formula(spell.id, i))
                {
                    const v = byFormula(*b, spell, i, rolled);
                    if (!isNaN(v))
                    {
                        import std.algorithm.searching : any;

                        rolled = cast(int) lround(v);
                        if (combo.spending && b.comboLine.any)
                            return rolled;
                    }
                }
        static if (isWotlk)
        {
            import dmangos.world.spells.apshares : attackPowerShare;
            import dmangos.world.spells.wotlktalents : impurity;

            if (const share = custom || env.worldData.spells.formula(spell.id, i) ? 0 : attackPowerShare(spell, i))
                rolled += cast(int)(me.state.stats.attackPower * impurity(character, spell) * share);
        }
        if (!combo.spending)
            return rolled;
        rolled += cast(int)(spell.casting.pointsPerComboPoint[i] * combo.spending);
        static if (!isWotlk)
        {
            enum ulong eviscerate = 0x00020000;
            enum uint familyRogue = 8;
            if (spell.effect[i] == SpellEffect.schoolDamage && spell.casting.spellFamilyName == familyRogue
                    && (spell.casting.spellFamilyFlags & eviscerate))
                rolled += cast(int)(me.state.stats.attackPower * combo.spending * 0.03f);
        }
        return rolled;
    }

    /**
     * 3.3.5a: effect `i` of `spell`'s amount by its tooltip's formula (`b`), with this player's numbers: its spell
     * power only where the effect has no spell power coefficient of its own (the cast adds it by that), and a weapon
     * blow's without the weapon's damage (the blow has it). NaN: the formula reads what it cannot.
     */
    private double byFormula(const ref Binding b, const(SpellInfo)* spell, size_t i, int rolled)
    {
        import dmangos.world.spells.casting : duration, effectValue;
        import dmangos.world.spells.ids : isWeaponDamage;
        import dmangos.world.spells.tooltipformula : formulaAmount, Stat;
        import dmangos.world.spells.wotlktalents : impurity;

        const client = env.clientData;
        const level = me.state.level;
        double values(uint id, char letter, size_t e)
        {
            const s = env.worldData.spells.spell(id);
            if (s is null || e > 2)
                return 0;
            const ms = duration(*s, client, level);
            switch (letter)
            {
            case 'm', 's': return effectValue(*s, e, level, 0);
            case 'M': return effectValue(*s, e, level, 0.9999f);
            case 'o': return s.casting.amplitude[e] ? effectValue(*s, e, level, 0) * (ms / s.casting.amplitude[e]) : 0;
            case 'b': return s.casting.pointsPerComboPoint[e];
            case 'f': return s.casting.dmgMultiplier[e];
            case 'd': return ms / 1000.0;
            case 't': return s.casting.amplitude[e] / 1000.0;
            case 'u': return s.casting.stackAmount;
            case 'h': return s.casting.procChance;
            case 'n': return s.casting.procCharges;
            default: return 0;
            }
        }
        const weapon = isWeaponDamage(spell.effect[i]);
        const type = spell.casting.applyAuraName[i];
        const heal = spell.effect[i] == SpellEffect.heal || type == AuraType.periodicHeal;
        const periodic = type == AuraType.periodicDamage || type == AuraType.periodicHeal || type == AuraType.periodicLeech;
        const held = me.state.inventory.equipped(equipmentSlotMainhand);
        const proto = held is null ? null : held.proto;
        const speed = proto is null ? 0 : proto.details.delay / 1000.0;
        double stats(Stat s)
        {
            const ap = me.state.stats.attackPower * impurity(character, spell);
            final switch (s)
            {
            case Stat.attackPower: return ap;
            case Stat.rangedAttackPower: return me.state.stats.rangedAttackPower;
            case Stat.spellPower:
                return !weapon && spell.casting.bonusMultiplier[i] > 0 ? 0
                    : (heal ? healingPower() : spellPower(1 << spell.casting.school))
                        + relicBonus(me.state.auras, spell, heal: heal, periodic: periodic);
            case Stat.weaponSpeed: return speed;
            case Stat.weaponBaseMax: return weapon || proto is null ? 0 : proto.details.damage[0].max;
            case Stat.weaponBaseMin: return weapon || proto is null ? 0 : proto.details.damage[0].min;
            case Stat.weaponMax: return weapon || proto is null ? 0 : proto.details.damage[0].max + ap / 14.0 * speed;
            case Stat.weaponMin: return weapon || proto is null ? 0 : proto.details.damage[0].min + ap / 14.0 * speed;
            case Stat.hands: return proto !is null && proto.inventoryType == InventoryType.twoHandWeapon ? 2 : 1;
            case Stat.level: return level;
            case Stat.comboPoints: return 0;
            }
        }
        const amplitude = spell.casting.amplitude[i];
        const ticks = periodic && amplitude ? duration(*spell, client, level) / cast(int) amplitude : 0;
        double percent = 0;
        foreach (j; 0 .. 3)
            if (weapon && spell.effect[j] == SpellEffect.weaponPercentDamage)
                percent = effectValue(*spell, j, level, 0) / 100.0;
        return formulaAmount(b, spell.id, i, rolled, combo.spending, uniform01(me.map.random), ticks > 0 ? ticks : 0,
            percent, &values, &stats);
    }

    /// Percent less often its spells miss (`MOD_SPELL_HIT_CHANCE` auras).
    @property float spellHitBonus()
    {
        import dmangos.world.spells.auras : AuraType;

        // (2.4.3's rating, and `MOD_INCREASES_SPELL_PCT_TO_HIT`, 199: Elemental Precision, Arcane Focus's kin)
        return me.state.auras.total(AuraType.modSpellHitChance) + me.state.auras.total(AuraType.modIncreasesSpellPctToHit)
            + me.state.ratingBonus(CombatRating.hitSpell);
    }

    /// ditto, for `spell`: and its modifiers' (`SPELLMOD_RESIST_MISS_CHANCE`: Arcane Focus, Suppression, Shadow Focus).
    package(dmangos.world) float spellHitBonusOf(const(SpellInfo)* spell)
    {
        return spellHitBonus + spellMod(SpellModOp.resistMissChance, spell, 0);
    }

    /**
     * The crit chance of `spell` at `victim` (`Unit::RollSpellCritOutcome`): a melee or ranged ability's is its
     * weapon's, a spell's the spell crit; and what the class rules add (Shatter).
     */
    package(dmangos.world) float critChanceOf(const(SpellInfo)* spell, UnitRef victim)
    {
        float chance = spellCritOf(spell);
        if (victim && (spell.casting.dmgClass == DamageClass.melee || spell.casting.dmgClass == DamageClass.ranged))
            chance = critChance(me.state.fighter, victim.fighter, spell.casting.dmgClass == DamageClass.ranged
                ? AttackType.ranged : AttackType.mainHand) + spellMod(SpellModOp.critChance, spell, 0);
        return chance + classRules.critBonus(spell, victim);
    }

    /// Whether `spell` is a melee or ranged ability: it crits as its weapon does.
    static bool weaponCrit(const(SpellInfo)* spell)
    {
        return spell.casting.dmgClass == DamageClass.melee || spell.casting.dmgClass == DamageClass.ranged;
    }

    /// A crit's damage (`Caster.critDamage`).
    package(dmangos.world) uint critDamage(const(SpellInfo)* spell, uint damage, uint victimType = 0)
    {
        import dmangos.world.spells.caster : Caster;

        return Caster.of(character).critDamage(spell, damage, victimType);
    }

    /// The spell crit chance of `spell`: this player's (`spellCrit`), the spell's modifiers and the auras'.
    package(dmangos.world) float spellCritOf(const(SpellInfo)* spell)
    {
        import dmangos.world.spells.auras : AuraType;

        // And what auras add: to every spell's crit, and to its school's.
        return spellCrit() + spellMod(SpellModOp.critChance, spell, 0) + me.state.auras.total(AuraType.modSpellCritChance)
            + me.state.auras.total(AuraType.modCritChanceAll) + me.state.auras.totalByMiscMask(AuraType.modSpellCritChanceSchool, 1 << spell.casting.school);
    }

    /// The crit chance of this player's spells, from its intellect by class and level (`PlayerState.spellCritFromIntellect`).
    float spellCrit()
    {
        return me.state.spellCritFromIntellect();
    }
}
