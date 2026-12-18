/**
 * 2.4.3's class rules of their own, mixed into `dmangos.world.spells.classspells.ClassRules`: what its tooltips say
 * that its data leaves to the server. The Dummy Trigger's procs (Rampage, Blazing Speed, Nature's Guardian, Leader of
 * the Pack's heal), the attack power its tooltips add (Arcane Shot, Rake, Rend, Serpent Sting...), Envenom, Steady
 * Shot, the judgements, Seal of Righteousness, Ferocious Inspiration, Hunter's Mark's growth, Devastate's Sunder
 * Armor count, the spells of one target at a time, Spiritual Attunement, Shadow Word: Death's backlash, Seed of
 * Corruption's burst, Prayer of Mending, Consume Magic, Fear Ward. Its names resolve where it is mixed in.
 */
module dmangos.world.spells.tbcclassrules;

import dmangos.world.core.map : Map;
import dmangos.world.objects.movement : Position;
import dmangos.world.spells : SpellInfo;

/// ditto
mixin template TbcClassRules()
{
    /// The priest's own helpful magic that Consume Magic takes, the first of them; null if none.
    private Aura consumableMagic()
    {
        enum uint dispelMagic = 1;
        foreach (aura; me.state.auras.list)
            if (aura.positive && !aura.passive && aura.spell.casting.dispel == dispelMagic
                    && aura.spell.casting.spellFamilyName == SpellFamily.priest)
                return aura;
        return null;
    }

    /**
     * 2.4.3: the attack power its tooltip adds to a direct hit: Arcane Shot "${$RAP*0.15+$m1}", Explosive Trap
     * "${$RAP*0.1+$13812m1}", Mongoose Bite "${$AP*0.2+$m1}", Rake "${$AP/100+$m1}".
     */
    private int attackPowerTerm(const(SpellInfo)* spell)
    {
        const ap = me.state.stats.attackPower, rap = me.state.stats.rangedAttackPower;
        if (ofFamily(spell, SpellFamily.hunter, 0x800)) // Arcane Shot
            return rap * 15 / 100;
        if (ofFamily(spell, SpellFamily.hunter, 0x4) && spell.hasEffect(SpellEffect.schoolDamage)) // Explosive Trap's
            return rap / 10;
        if (ofFamily(spell, SpellFamily.hunter, 0x2)) // Mongoose Bite
            return ap / 5;
        if (ofFamily(spell, SpellFamily.druid, 0x1000)) // Rake
            return ap / 100;
        return 0;
    }

    /**
     * 2.4.3: the attack power its tooltip adds to a tick: Rake's "${$m2*3+$AP*0.06}" over 3 ticks, Serpent Sting's
     * and Immolation Trap's "$RAP*0.1" over 5, Rend's "${0.00743*7*(($MWB+$mwb)/2+$AP/14*$MWS)}" over 7 (its
     * factor the ticks, 3 to 7, by rank).
     */
    private int tickAttackPower(const(SpellInfo)* spell)
    {
        import dmangos.world.core.defines : equipmentSlotMainhand;

        const ap = me.state.stats.attackPower, rap = me.state.stats.rangedAttackPower;
        if (ofFamily(spell, SpellFamily.druid, 0x1000)) // Rake
            return ap * 2 / 100;
        if (ofFamily(spell, SpellFamily.hunter, 0x4000) || ofFamily(spell, SpellFamily.hunter, 0x4)) // the sting, the trap
            return rap * 2 / 100;
        if (ofFamily(spell, SpellFamily.warrior, 0x20)) // Rend
        {
            const weapon = me.state.inventory.equipped(equipmentSlotMainhand);
            if (weapon is null || weapon.proto is null)
                return 0;
            const base = (weapon.proto.details.damage[0].min + weapon.proto.details.damage[0].max) / 2;
            const speed = weapon.proto.details.delay / 1000.0f;
            return cast(int)(0.00743f * (base + ap / 14.0f * speed));
        }
        return 0;
    }

    /**
     * 2.4.3's judgements its data does not name (the seals' third effect names their proc's spell, or one 2.4.3
     * lacks): Judgement of Vengeance (31804) "instantly causing $31804s1 Holy damage per application of Holy
     * Vengeance"; Judgement of Blood (31898) "at the cost of health equal to 33% of the damage caused" (32220, of its
     * damage as rolled, the cores' estimate of the cost's basis) (the seals' tooltips).
     */
    private int tbcJudgement(Aura seal, UnitRef target, int judged, ref CustomValues custom)
    {
        import std.algorithm.iteration : filter, map, sum;

        if (seal.spell.id == sealOfVengeance)
        {
            auto set = aurasOf(target);
            const stacks = set is null ? 0 : set.list.filter!(a => a.spell.id == holyVengeance
                && a.caster == me.state.guid).map!(a => a.stacks ? a.stacks : 1).sum;
            if (stacks == 0)
                return 0;
            const per = env.worldData.spells.spell(judgementOfVengeance);
            custom = CustomValues.first(per is null ? 0 : per.simpleValue(0) * cast(int) stacks);
            custom.alwaysHits = true;
            return judgementOfVengeance;
        }
        if (seal.spell.id == sealOfBlood)
        {
            if (const blood = env.worldData.spells.spell(judgementOfBlood))
                castCustom(judgementOfBloodCost, me.state.guid, CustomValues.first(blood.simpleValue(0) * 33 / 100));
            return judgementOfBlood;
        }
        return judged;
    }

    /**
     * 2.4.3's Envenom: "consumes your Deadly Poison doses on the target ... One dose is consumed for each combo point:
     * 1 dose: ${$m2*1+$AP*0.03} damage" (its tooltip), the caster's own poison (CMaNGOS-tbc's test: family flag
     * 0x10000, visual 5100). 3.3.5a's: "1 dose: ${($m1-1)*1+$AP*0.09} damage" (`apPerDose` the share).
     */
    private int envenom(ulong targetGuid, int perDose, float apPerDose)
    {
        enum uint deadlyPoisonVisual = 5100, glyphOfEnvenom = 64_199;
        auto target = me.map.unit(targetGuid);
        auto set = aurasOf(target);
        if (set is null)
            return 0;
        Aura poison;
        foreach (aura; set.list)
            if (ofFamily(aura.spell, SpellFamily.rogue, 0x10000) && aura.spell.casting.spellVisual == deadlyPoisonVisual
                    && aura.caster == me.state.guid && aura.has(AuraType.periodicDamage))
            {
                poison = aura;
                break;
            }
        if (poison is null)
            return 0;
        const combo = spells.combo.spending;
        const doses = poison.stacks < combo ? poison.stacks : combo;
        if (isWotlk && me.state.auras.find(glyphOfEnvenom) !is null) // ("no longer consumes" it)
            {}
        else if (doses >= poison.stacks)
            takeAuraFrom(target, poison);
        else
        {
            poison.stacks -= doses;
            final switch (target.kind)
            {
            case UnitKind.none:
                break;
            case UnitKind.player:
                set.showCharges(poison, target.session.state.values);
                target.session.flushPlayerChanges();
                break;
            case UnitKind.creature:
                set.showCharges(poison, target.creature.values);
                me.map.flushObjectChanges(target.creature);
                break;
            }
        }
        return cast(int)(perDose * doses + me.state.stats.attackPower * apPerDose * doses);
    }

    /**
     * 2.4.3's Steady Shot: "base weapon damage plus ${$RAP*0.2+$m1}. Causes an additional $s2 against Dazed targets"
     * (its tooltip). Dazed: a slow of icon 15 that no dispel takes (CMaNGOS-tbc's test). 3.3.5a's: "unmodified
     * weapon damage, plus ammo, plus ${$RAP*0.1+$m1}": the last its tooltip's formula already (`amountByTooltip`),
     * the ammo its damage a second over the bow's speed.
     */
    private int steadyShot(const(SpellInfo)* spell, ulong targetGuid, int damage)
    {
        import dmangos.world.core.defines : equipmentSlotRanged;
        import std.algorithm.searching : any;
        import std.random : uniform;

        if (const bow = me.state.inventory.equipped(equipmentSlotRanged))
            if (bow.proto !is null && bow.proto.details.damage[0].max > 0)
            {
                const lo = bow.proto.details.damage[0].min, hi = bow.proto.details.damage[0].max;
                damage += cast(int)(lo < hi ? uniform!"[]"(lo, hi, me.map.random) : hi);
                static if (isWotlk)
                {
                    import dmangos.world.character.stats : ammoDps;
                    import dmangos.protocol.updatefields : PLAYER_AMMO_ID;

                    if (const ammo = me.state.values[PLAYER_AMMO_ID] in env.worldData.items)
                    {
                        const dps = ammoDps(bow.proto, ammo);
                        damage += cast(int)((dps.min + dps.max) / 2 * bow.proto.details.delay / 1000.0f);
                    }
                }
            }
        static if (!isWotlk)
            damage += cast(int)(me.state.stats.rangedAttackPower * 0.2f);
        enum uint dazedIcon = 15;
        if (auto set = aurasOf(me.map.unit(targetGuid)))
            if (set.list.any!(a => a.has(AuraType.modDecreaseSpeed) && a.spell.casting.spellIconId == dazedIcon
                    && a.spell.casting.dispel == 0))
                damage += spell.simpleValue(1);
        return damage;
    }

    /**
     * A spell of one target at a time just landed on `target`: this caster's of it (any rank) on the one before ends.
     * 2.x marks them (`AttributesEx5` 0x20: Polymorph, Fear, Banish, Hibernate, Shackle Undead, Earth Shield); 1.12's
     * Sap says so ("Only 1 target may be sapped at a time"; 1.12 only), and a Forever realm's Quick Getaway allows more
     * (`foreverrules.sapTargets`).
     */
    package(dmangos.world) void singleTargetLanded(const(SpellInfo)* spell, ulong target)
    {
        import std.algorithm.iteration : filter;
        import std.array : array;
        import dmangos.world.spells.foreverrules : sapTargets;
        import dmangos.world.spells.foreverpaladin : vigilLimit;
        import dmangos.world.spells.foreverpriest : mendingLimit;
        import dmangos.world.spells.foreverwarlock : havocLimit;

        enum uint singleTargetSpell = 0x20;
        const limit = spell.casting.attributesEx5 & singleTargetSpell ? 1
            : isTbc ? 0 : sapTargets(spell, env.settings.forever, me.state.auras.list, env.clientData)
            + havocLimit(env.clientData, spell.id) // (and a Forever realm's Bane of Havoc, Light's Vigil)
            + vigilLimit(env.clientData, spell.id) + mendingLimit(env.clientData, spell.id);
        if (!limit)
            return;
        const chain = chainFirstRank(spell.id);
        bool holds(ulong guid) // (one whose aura of it ended early holds no place)
        {
            if (auto set = aurasOf(me.map.unit(guid)))
                foreach (aura; set.list)
                    if (aura.caster == me.state.guid && chainFirstRank(aura.spell.id) == chain)
                        return true;
            return false;
        }
        auto held = singleTargets.get(chain, null).filter!(t => t != target && holds(t)).array ~ target;
        for (; held.length > limit; held = held[1 .. $])
        {
            auto other = me.map.unit(held[0]);
            if (auto set = aurasOf(other))
                foreach (aura; set.list.dup)
                    if (aura.caster == me.state.guid && chainFirstRank(aura.spell.id) == chain)
                        takeAuraFrom(other, aura);
        }
        singleTargets[chain] = held;
    }

    /// The energy Ferocious Bite spends of the `energy` left: all of it, none with a Forever realm's Predatory
    /// Discipline (`foreverdruid.predatoryDiscipline`).
    package int ferociousBiteSpends(int energy)
    {
        import dmangos.world.spells.foreverdruid : predatoryDiscipline;

        return env.settings.forever && predatoryDiscipline(env.clientData, me.state.auras.list) ? 0 : energy;
    }

    /// The last target `spell` (of one target at a time: `singleTargetLanded`) landed on; 0 none.
    package(dmangos.world) ulong singleTargetOf(uint spell)
    {
        const held = singleTargets.get(chainFirstRank(spell), null);
        return held.length ? held[$ - 1] : 0;
    }

    /// 2.4.3: how many Sunder Armor (any rank, anyone's) `victim` bears (Devastate's bonus).
    package(dmangos.world) int sundersOn(UnitRef victim)
    {
        enum uint sunderFirst = 7386;
        int stacks;
        if (auto set = aurasOf(victim))
            foreach (aura; set.list)
                if (chainFirstRank(aura.spell.id) == sunderFirst)
                    stacks += aura.stacks ? aura.stacks : 1;
        return stacks;
    }

    /**
     * Sanctified Judgement: "Gives your Judgement spell a $s1% chance to return 80% of the mana cost of the judged
     * seal" (its tooltip): 31930's energize of that share.
     */
    private void sanctifiedJudgement(const(SpellInfo)* seal)
    {
        import std.random : uniform;

        const cost = cast(int)(seal.casting.manaCost + seal.casting.manaCostPercentage * me.state.stats.baseMana / 100);
        static if (isTbc && !isWotlk)
        {
            enum uint sanctified = 31876; // (its first rank)
            enum uint manaBack = 31_930;
            foreach (rank; env.clientData.talentRanks(sanctified))
                if (me.state.knowsSpell(rank))
                    if (const talent = env.worldData.spells.spell(rank))
                        if (uniform(0, 100, me.map.random) < talent.simpleValue(0))
                            castCustom(manaBack, me.state.guid, CustomValues.first(cost * 80 / 100));
        }
        else static if (!isTbc) // a Forever realm's (`foreverpaladin.sanctifiedMana`): 1.12 has no spell of it
        {
            import dmangos.world.core.defines : Power;
            import dmangos.world.spells.caster : Caster;
            import dmangos.world.spells.damage : energizeBy;
            import dmangos.world.spells.foreverpaladin : sanctifiedMana;

            if (!env.settings.forever)
                return;
            const back = sanctifiedMana(env.clientData, me.state.auras.list, cost, uniform(0, 100, me.map.random));
            auto caster = Caster.of(character);
            if (back > 0)
                energizeBy(caster, seal, me.map.unit(me.state.guid), Power.mana, back);
        }
    }

    /**
     * 2.4.3: Crusader Strike "refreshes all Judgements on the target" (its tooltip): this paladin's there begin
     * their time again.
     */
    private void refreshJudgements(ulong target)
    {
        auto unit = me.map.unit(target);
        if (auto set = aurasOf(unit))
            foreach (aura; set.list)
                if (aura.caster == me.state.guid && exclusiveKind(aura.spell) == ExclusiveKind.judgement)
                {
                    aura.duration = aura.maxDuration;
                    if (unit.kind == UnitKind.player) // its bearer's buff bar, and this paladin's target frame
                        unit.session.auras.sendDuration(aura);
                    auras.sendExtraAuraInfo(aura.spell, target);
                }
    }

    /**
     * An aura of this player's ran its time: 2.4.3's Invisibility, "Fades the caster to invisibility over 5 sec" (its
     * tooltip), is the invisibility (32612) after its fade (35009, the fade's pulse, is in no Spell.dbc).
     */
    package(dmangos.world) void ranOut(const Aura aura)
    {
        enum uint invisibility = 66, invisible = 32_612;
        static if (!isWotlk)
            if (aura.spell.id == invisibility && aura.caster == me.state.guid && me.state.alive)
                castCustom(invisible, me.state.guid);
        static if (isWotlk)
        {
            import dmangos.world.spells.glyphs : guardianSpiritRanOut;

            guardianSpiritRanOut(character, aura);
        }
    }

    /**
     * Mana Feed: "When you gain mana from Drain Mana or Life Tap spells, your pet gains $s1% of the mana you gain"
     * (its tooltip): 32553's energize of the pet by that share of `gained`.
     */
    package(dmangos.world) void manaFeed(int gained)
    {
        enum uint petMana = 32_553;
        static if (!isWotlk)
            foreach (rank; [30328u, 30327, 30326])
                if (me.state.knowsSpell(rank))
                {
                    auto pet = pets.ownPet;
                    const talent = env.worldData.spells.spell(rank);
                    if (pet !is null && pet.alive && talent !is null && gained > 0)
                        castCustom(petMana, pet.guid, CustomValues.first(gained * talent.simpleValue(0) / 100));
                    return;
                }
    }

    /**
     * This player's `spell` brought `pet`: the Shadowfiend, "Creates a shadowy fiend to attack the target" (its
     * tooltip), attacks the priest's target at once.
     */
    package(dmangos.world) void petBrought(const(SpellInfo)* spell, Creature pet)
    {
        import dmangos.world.combat.unit : combatRelations;

        enum uint shadowfiend = 34_433, avoidance = 63_623; // (3.3.5a: 90% less from creatures' areas)
        if (spell.id != shadowfiend || pet is null || pet.ai is null)
            return;
        static if (isWotlk)
        {
            import dmangos.world.creatures.eventai : castTriggered;

            if (const avoids = env.worldData.spells.spell(avoidance))
                pet.ai.castSpell(avoids, pet.guid, castTriggered);
        }
        auto target = pet.ai.combatTarget(me.state.values.target);
        if (target && target.alive && canAttack(pet.ai.relatingOf, target.combatRelations(env.clientData), env.clientData))
            pet.ai.petAttack(target);
    }

    /**
     * 2.4.3's Flametongue Weapon and Windfury Weapon on `item`, the weapon of attack `type` that hit `victim`: their
     * enchantments' equip spells (10400 .., 33757 ..) are in no Spell.dbc, so their tooltips say what a hit does.
     * Flametongue: "Each hit causes $/77;8026m1 to $/25;8026M1 additional Fire damage, based on the speed of the
     * weapon" (its rank's proc's amount, a hundredth of it a second of the swing: a 1.3 to a 4.0 second weapon), dealt
     * by Flametongue Attack (10444). Windfury: "Each hit has a 20% chance of dealing additional damage equal to two
     * extra attacks with $33757s1 extra attack power" (its rank's passive's amount, at 14 a second of the swing), its
     * attacks the main hand's (25504) or the off hand's (33750), which set off no Windfury themselves.
     */
    package(dmangos.world) void imbueStruck(const Item item, AttackType type, UnitRef victim)
    {
        import dmangos.world.character.enchantments : EnchantmentSlot;

        // The enchantment of each rank, and the spell its tooltip names.
        static immutable uint[2][] flametongues = [[5, 8026], [4, 8028], [3, 8029], [523, 10445], [1665, 16343],
            [1666, 16344], [2634, 25488]];
        static immutable uint[2][] windfuries = [[283, 33757], [284, 33756], [525, 33755], [1669, 33754], [2636, 33727]];
        enum uint flametongueAttack = 10_444;
        const enchant = item.enchantment(EnchantmentSlot.temporary);
        const speed = item.proto.details.delay / 1000.0f;
        if (!enchant || !victim || !victim.alive)
            return;
        if (isWotlk)
            return windfuryWeapon(enchant, speed, type, victim);
        foreach (ref f; flametongues)
            if (f[0] == enchant)
                if (const proc = env.worldData.spells.spell(f[1]))
                    castCustom(flametongueAttack, victim.combatGuid,
                        CustomValues.first(cast(int)(proc.simpleValue(0) * speed / 100)));
        if (windfuryAttacking)
            return;
        foreach (ref w; windfuries)
            if (w[0] == enchant && uniform01(me.map.random) * 100 < 20)
                if (const passive = env.worldData.spells.spell(w[1]))
                    windfuryAttacks(passive.simpleValue(0), speed, type, victim);
    }

    /// Windfury Weapon's two extra attacks at `victim` with a weapon of `speed` seconds, `power` (and a relic's) more
    /// attack power behind them.
    private void windfuryAttacks(int power, float speed, AttackType type, UnitRef victim)
    {
        enum uint windfuryMain = 25_504, windfuryOff = 33_750;
        windfuryAttacking = true;
        scope (exit)
            windfuryAttacking = false;
        const bonus = cast(int)((power + windfuryBonus(character)) / 14.0f * speed);
        foreach (_; 0 .. 2)
            if (victim.alive)
                castCustom(type == AttackType.offHand ? windfuryOff : windfuryMain, victim.combatGuid,
                    CustomValues.first(bonus));
    }

    /**
     * 3.3.5a's Windfury Weapon: "Each hit has a 20% chance of dealing additional damage equal to two extra attacks with
     * $s2 extra attack power": every rank's enchantment has the one passive (33757), so the rank's own spell gives the
     * amount. Once in three seconds (TrinityCore 3.3.5's; no data says it).
     */
    private void windfuryWeapon(uint enchant, float speed, AttackType type, UnitRef victim)
    {
        import core.time : seconds;

        static immutable uint[2][] ranks = [[283, 8232], [284, 8235], [525, 10_486], [1669, 16_362], [2636, 25_505],
            [3785, 58_801], [3786, 58_803], [3787, 58_804]];
        foreach (ref rank; ranks)
            if (rank[0] == enchant && !windfuryAttacking && env.now() >= windfuryReady
                    && uniform01(me.map.random) * 100 < 20)
                if (const weapon = env.worldData.spells.spell(rank[1]))
                {
                    windfuryReady = env.now() + 3.seconds;
                    windfuryAttacks(weapon.simpleValue(1), speed, type, victim);
                }
    }

    private MonoTime windfuryReady; // (3.3.5a's)

    private bool windfuryAttacking; // (its attacks set off none)

    /// This player and its party (in a raid, its subgroup) alive within `r` of `center`: a party spell of its totem.
    package(dmangos.world) ulong[] partyAround(Position center, float r)
    {
        ulong[] found;
        bool near(ulong guid)
        {
            auto who = me.map.find(guid);
            return who !is null && who.state !is null && who.state.alive && who.state.position.distanceSq(center) <= r * r;
        }
        if (near(me.state.guid))
            found ~= me.state.guid;
        if (auto group = groups.of(me.state.guid))
            foreach (ref slot; group.members)
                if (slot.guid != me.state.guid && slot.subGroup == group.subGroupOf(me.state.guid) && near(slot.guid))
                    found ~= slot.guid;
        return found;
    }

    /**
     * Shiv (5938): "Performs an instant off-hand weapon attack that automatically applies the poison from your
     * off-hand weapon to the target. ... Awards 1 combo point" (its tooltip): the attack and its point (5940), then
     * the off-hand's poisons, each sure (its enchantments' combat spells, not rolled). True if it was Shiv.
     */
    private bool shiv(const(SpellInfo)* spell, ulong target)
    {
        import dmangos.world.character.enchantments : EnchantmentType, enchantmentSlots;
        import dmangos.world.core.defines : equipmentSlotOffhand;

        enum uint shivDummy = 5938, shivAttack = 5940;
        if (spell.id != shivDummy)
            return false;
        if (!target)
            return true;
        castCustom(shivAttack, target);
        if (const item = me.state.inventory.equipped(equipmentSlotOffhand))
            foreach (e; 0 .. enchantmentSlots)
                if (const effects = item.enchantment(e) in env.worldData.enchantmentEffects)
                    foreach (ref effect; *effects)
                        if (effect.type == EnchantmentType.combatSpell && env.worldData.spells.spell(effect.arg) !is null)
                            if (auto victim = me.map.unit(target))
                                if (victim.alive)
                                    castCustom(effect.arg, target);
        return true;
    }

    /**
     * Cheat Death (31228 .. 31230): "You have a $s1% chance that an attack which would otherwise kill you will
     * instead reduce you to 10% of your maximum health. In addition, all damage taken will be reduced by up to 90%
     * for $45182d (modified by resilience). This effect cannot occur more than once per minute" (its tooltip; its
     * amount the chance): `damage` about to be taken, less if it would kill and the chance comes (Cheating Death,
     * 45182, then on this rogue).
     */
    package(dmangos.world) uint cheatDeath(uint damage)
    {
        import core.time : minutes;

        const health = me.state.values.health, most = me.state.values.maxHealth;
        if (damage < health || env.now() < cheatDeathReady)
            return damage;
        int chance;
        foreach (aura; me.state.auras.list)
            if (aura.spell.id >= 31_228 && aura.spell.id <= 31_230)
                chance = aura.amount[0];
        if (chance <= 0 || uniform01(me.map.random) * 100 >= chance)
            return damage;
        cheatDeathReady = env.now() + 1.minutes;
        castCustom(45_182, me.state.guid);
        const left = most / 10;
        return health > left ? health - left : 0;
    }

    private MonoTime cheatDeathReady; // (once a minute)

    /// Patch 2.4.3: for three seconds, four times resilience's crit damage reduction, capped at 90%.
    package(dmangos.world) uint cheatDeathProtection(uint damage)
    {
        import dmangos.world.character.stats : CombatRating;
        import std.algorithm.comparison : min;

        if (me.state.auras.find(45182) is null)
            return damage;
        const resilience = me.state.ratingBonus(CombatRating.critTakenMelee);
        return damage - cast(uint)(damage * min(0.9, resilience * 0.08));
    }

    /// What roots or slows this player goes (Vanish, Improved Sprint: "remove all Movement Impairing effects").
    package(dmangos.world) void breakMovementImpairing()
    {
        foreach (aura; me.state.auras.list.dup)
            if (aura.has(AuraType.modRoot) || (!aura.positive && aura.has(AuraType.modDecreaseSpeed)))
                auras.removeAura(aura);
    }

    /// Devastate on `target`: "Sunder the target's armor causing the Sunder Armor effect" (its tooltip; its first effect
    /// none): the warrior's best Sunder Armor, after its damage counted those on.
    private void devastated(const(SpellInfo)* spell, ulong target)
    {
        static immutable uint[] devastate = [20243, 30016, 30022], sunderArmor = [25225, 11597, 11596, 8380, 7405, 7386];
        if (!devastate.canFind(spell.id) && !(isWotlk && ofFamily(spell, SpellFamily.warrior, 0x40_0000_0000)))
            return;
        foreach (rank; sunderArmor)
            if (me.state.knowsSpell(rank) || rank == sunderArmor[$ - 1])
            {
                castCustom(rank, target);
                return;
            }
    }

    /**
     * Dirty Deeds (override scripts 6427, 6428): "your special abilities cause 10% more damage against targets below
     * 35% health" (its first rank's tooltip; 20% its second's): its factor on an ability's blow at `victim`.
     */
    package(dmangos.world) float dirtyDeedsFactor(UnitRef victim)
    {
        if (!victim)
            return 1;
        const health = healthOf(victim);
        if (ulong(health[0]) * 100 >= ulong(health[1]) * 35)
            return 1;
        foreach (aura; me.state.auras.list)
            foreach (k; 0 .. 3)
                if ((aura.effects & (1 << k)) && aura.type(k) == AuraType.overrideClassScripts)
                    if (aura.misc(k) == 6427 || aura.misc(k) == 6428)
                        return aura.misc(k) == 6427 ? 1.1f : 1.2f;
        return 1;
    }

    // Raise Dead's corpse dust (its tooltip: "you must supply Corpse Dust"), its ghouls (46585 a guardian; 52150 a pet,
    // under Master of Ghouls 52143: "the Ghoul summoned by your Raise Dead spell is considered a pet").
    private enum uint corpseDust = 37_201, guardianGhoul = 46_585, petGhoul = 52_150, masterOfGhouls = 52_143;

    /**
     * Where Raise Dead's ghoul rises (its script effect's radius about the Death Knight): "a humanoid corpse that
     * yields experience or honor" (its tooltip): a dead humanoid creature not gray to it, or a dead enemy player;
     * NaN if none.
     */
    private Position raiseDeadCorpse(const(SpellInfo)* spell)
    {
        import dmangos.world.character.experience : isGray;
        import dmangos.world.spells.casting : radius;

        enum uint humanoid = 7;
        const reach = radius(*spell, 1, env.clientData), at = me.state.position;
        foreach (creature; me.map.creaturesNear(at, reach))
            if (!creature.alive && me.map.unitOf(creature).fighter.creatureType == humanoid
                    && !isGray(me.state.level, creature.values.level))
                return creature.position;
        foreach (other; me.map.playersNear(at, reach))
            if (other && !other.alive && other.combatGuid != me.state.guid && hostileTo(other))
                return other.position;
        return Position(float.nan);
    }

    /// Raise Dead may be cast: not Raise Dead, or a corpse near, or Corpse Dust in the bags (its tooltip).
    private bool raiseDeadReady(const(SpellInfo)* spell)
    {
        import std.math : isNaN;

        enum uint raiseDead = 46_584;
        return spell.id != raiseDead || !raiseDeadCorpse(spell).x.isNaN || me.state.inventory.count(corpseDust) > 0;
    }

    /// Raise Dead's ghoul: at a corpse, or else for a Corpse Dust where the Death Knight stands.
    private bool raiseGhoul(const(SpellInfo)* spell)
    {
        import std.math : isNaN;
        import dmangos.world.spells.casting : SpellTargets, TargetFlags;

        auto at = raiseDeadCorpse(spell);
        if (at.x.isNaN)
        {
            if (me.state.inventory.destroyCount(corpseDust, 1) != 0) // (none to use: what is left to take)
                return true;
            at = me.state.position;
        }
        SpellTargets targets;
        targets.mask = TargetFlags.destLocation;
        targets.dest = [at.x, at.y, at.z];
        const ghoul = env.worldData.spells.spell(me.state.auras.find(masterOfGhouls) !is null ? petGhoul : guardianGhoul);
        if (ghoul !is null)
            castCustom(ghoul, targets, CustomValues.init);
        return true;
    }

    /**
     * 3.3.5a: a tick of this player's periodic dummy on `holder` (`dmangos.world.spells.auras.ticksAsDummy`), as its
     * tooltip says:
     * $(UL
     * $(LI Explosive Shot: "The charge will blast the target every second": its blast (53352) for the aura's amount
     *   (its formula's, `$RAP*0.14+$m1` to `$M1`).)
     * $(LI Frenzied Regeneration: "Converts up to 10 rage per second into health ... Each point of rage is converted
     *   into ${$m2/10}.1% of max health": by its heal (22845).)
     * $(LI Hysteria: "causes them to lose health equal to $s2% of their maximum health every second".)
     * $(LI Chains of Ice: "The target regains $s2% of their movement each second": its slow less by that, to none.)
     * $(LI Killing Spree: "attacking an enemy every .5 secs with both weapons until 5 assaults are made, and
     *   increasing all damage done by $61851s3%": an enemy within 10 yards each tick, at random, struck by 57841
     *   (its off hand's, 57842, follows); 61851 at the first.))
     */
    package(dmangos.world) void periodicDummyTick(Aura aura, size_t i, UnitRef holder)
    {
        import dmangos.world.combat.unit : Blow, dealDamage;
        import dmangos.world.core.defines : Power;

        enum uint explosiveShot = 53_301, explosiveBlast = 53_352, frenziedRegeneration = 22_842, frenziedHeal = 22_845,
            hysteria = 49_016, chainsOfIce = 45_524, killingSpree = 51_690, spreeStrike = 57_841, spreeDamage = 61_851;
        if (!holder || !holder.alive)
            return;
        switch (chainFirstRank(aura.spell.id))
        {
        case explosiveShot:
            castCustom(explosiveBlast, holder.combatGuid, CustomValues.first(aura.amount[i]));
            break;
        case frenziedRegeneration:
            const rage = cast(int) me.state.values.power(Power.rage); // (in tenths)
            const taken = rage < 100 ? rage : 100;
            if (taken <= 0)
                return;
            me.state.values.setPower(Power.rage, rage - taken);
            const heal = me.state.values.maxHealth * (taken / 10.0f) * aura.spell.simpleValue(1) / 1000.0f;
            castCustom(frenziedHeal, me.state.guid, CustomValues.first(cast(int) heal));
            break;
        case 51_685, 51_686, 51_687, 51_688, 51_689: // Prey on the Weak: "Your critical strike damage is increased by
        {                                            // $s1% when the target has less health than you (as a percentage
            enum uint preyBonus = 58_670;            // of total health)": its 58670 while that holds
            auto target = me.map.unit(me.state.values.target);
            const weaker = target && target.alive && target.fields.maxHealth && me.state.values.maxHealth
                && cast(long) target.fields.health * me.state.values.maxHealth
                    < cast(long) me.state.values.health * target.fields.maxHealth;
            auto bonus = me.state.auras.find(preyBonus);
            if (weaker && bonus is null)
                castCustom(preyBonus, me.state.guid, CustomValues.first(aura.amount[0]));
            else if (!weaker && bonus !is null)
                auras.removeAura(bonus);
            break;
        }
        case hysteria:
            const lost = cast(uint)(holder.fields.maxHealth * cast(long) aura.spell.simpleValue(1) / 100);
            if (lost)
                dealDamage(holder, holder, lost, Blow.periodic());
            break;
        case chainsOfIce:
            enum thawed = 0;
            const before = aura.amount[0];
            const after = before + aura.spell.simpleValue(1);
            aura.amount[0] = after < thawed ? after : thawed;
            if (aura.amount[0] != before)
                refreshSpeedOf(holder);
            break;
        case killingSpree:
            if (aura.maxDuration - aura.duration < aura.period[i]) // (its first: at once)
                castCustom(spreeDamage, me.state.guid);
            UnitRef[] near = me.map.playersNear(me.state.position, 10);
            foreach (creature; me.map.creaturesNear(me.state.position, 10))
                near ~= me.map.unitOf(creature);
            UnitRef[] enemies;
            foreach (other; near)
                if (other && other.alive && hostileTo(other))
                    enemies ~= other;
            if (enemies.length)
            {
                import std.random : uniform;

                castCustom(spreeStrike, enemies[uniform(0, enemies.length, me.map.random)].combatGuid);
            }
            break;
        default:
            break;
        }
    }

    /// A unit's speeds anew, after a slow of it changed (Chains of Ice's thaw).
    private void refreshSpeedOf(UnitRef unit)
    {
        import dmangos.world.creatures.motion : MotionWorld;

        if (unit.kind == UnitKind.creature)
        {
            if (auto motion = cast(MotionWorld) me.map)
                unit.creature.refreshAuraMovement(motion);
        }
        else if (unit.kind == UnitKind.player)
            unit.session.moveOrders.refreshSpeeds();
    }

    /**
     * Pestilence: "Spreads existing Blood Plague and Frost Fever infections from your target to all other enemies
     * within $a3 yards" (3.3.5a Spell.dbc; its third effect's radius): each of the two this Death Knight has on
     * `target` cast anew on every other enemy there.
     */
    private bool pestilence(const(SpellInfo)* spell, UnitRef target)
    {
        import dmangos.world.spells.casting : radius;

        enum uint bloodPlague = 55_078, frostFever = 55_095;
        auto auras = aurasOf(target);
        if (auras is null)
            return true;
        uint[] spread;
        foreach (aura; auras.list)
            if (aura.caster == me.state.guid && (aura.spell.id == bloodPlague || aura.spell.id == frostFever))
                spread ~= aura.spell.id;
        if (glyphed(character, 63_334)) // Glyph of Disease: "refreshes disease durations ... on your primary target"
            foreach (disease; spread)
                castCustom(disease, target.combatGuid);
        const reach = radius(*spell, 2, env.clientData);
        if (spread.length == 0 || reach <= 0)
            return true;
        UnitRef[] others = me.map.playersNear(target.position, reach);
        foreach (creature; me.map.creaturesNear(target.position, reach))
            others ~= me.map.unitOf(creature);
        foreach (other; others)
            if (other && other.alive && other.combatGuid != target.combatGuid && hostileTo(other))
                foreach (disease; spread)
                    castCustom(disease, other.combatGuid);
        return true;
    }

    /// This player was struck with its Mana Shield on: "you have a chance to gain up to $37436s1 spell damage" (37424), the
    /// chance its first effect adds to the shield's own, which is none.
    package(dmangos.world) void manaShieldStruck()
    {
        enum uint improved = 37_424, arcaneSurge = 37_436;
        const chance = bonusOf(character, improved);
        if (chance > 0 && uniform01(me.map.random) * 100 < chance)
            castCustom(arcaneSurge, me.state.guid);
    }

    /// What a judgement's `benefit` gives more than its spell's own amount; nothing if it names none.
    private CustomValues judgedMore(B)(const ref B benefit)
    {
        const judged = benefit.amount ? env.worldData.spells.spell(benefit.spell) : null;
        return judged is null ? CustomValues.init : CustomValues.first(judged.simpleValue(0) + benefit.amount);
    }

    /// Corpse Explosion's ranks.
    private static bool isCorpseExplosion(uint id) pure nothrow @nogc @safe
    {
        return id == 49_158 || (id >= 51_325 && id <= 51_328);
    }

    /// The corpse Corpse Explosion's `spell` at `target` takes: the target's, or the nearest to it; null if there is none.
    private Creature corpseToExplode(const(SpellInfo)* spell, UnitRef target)
    {
        import dmangos.world.spells.casting : radius;

        enum uint mechanical = 9, elemental = 4;
        bool usable(Creature c)
        {
            const type = me.map.unitOf(c).fighter.creatureType;
            return !c.alive && c.ai !is null && type != mechanical && type != elemental;
        }

        Creature corpse = target && target.kind == UnitKind.creature && usable(target.creature) ? target.creature : null;
        if (corpse is null)
        {
            const center = target ? target.position : me.state.position;
            float best = float.infinity;
            foreach (c; me.map.creaturesNear(center, radius(*spell, 1, env.clientData)))
                if (usable(c) && c.position.distanceSq(center) < best)
                {
                    corpse = c;
                    best = c.position.distanceSq(center);
                }
        }
        return corpse;
    }

    /**
     * Corpse Explosion (3.3.5a's talent, its five ranks): "Cause a corpse to explode for $s1 Shadow damage to all
     * enemies within $50444A1 yards. Will use a nearby corpse if the target is not a corpse. Does not affect mechanical
     * or elemental corpses": the target's, or the nearest within its second effect's radius; the explosion (50444) at
     * it for its first amount, and the corpse gone.
     */
    private bool corpseExplosion(const(SpellInfo)* spell, size_t i, UnitRef target, int value)
    {
        import dmangos.world.spells.casting : SpellTargets, TargetFlags;

        enum uint explosion = 50_444;
        enum attackPowerShare = 0.105f; // (both cores' tables)
        if (i != 0)
            return true;
        auto corpse = corpseToExplode(spell, target);
        const blast = env.worldData.spells.spell(explosion);
        if (corpse is null || blast is null)
            return true;
        SpellTargets targets;
        targets.mask = TargetFlags.destLocation;
        targets.dest = [corpse.position.x, corpse.position.y, corpse.position.z];
        castCustom(blast, targets, CustomValues([value + cast(int)(me.state.stats.attackPower * attackPowerShare), 0, 0], 0b1));
        corpse.ai.despawnFor(0);
        return true;
    }

    /**
     * Army of the Dead's guard (3.3.5a): "While channelling Army of the Dead, the Death Knight takes less damage equal
     * to its Dodge plus Parry chance" (its tooltip): its second effect's damage taken, -50 in its data, the Death
     * Knight's own dodge and parry; any other effect the same.
     */
    private int armyOfTheDeadGuard(const(SpellInfo)* spell, size_t i, int value)
    {
        enum uint armyOfTheDead = 42_650;
        if (!isWotlk || spell.id != armyOfTheDead || i != 1 || spell.casting.applyAuraName[1] != AuraType.modDamagePercentTaken)
            return value;
        const own = me.unit.fighter; // (its own chances, as its character sheet shows them)
        return -cast(int)(own.dodge + own.parry);
    }

    // Death Pact (3.3.5a): the free functions below.

    /// Death Pact's heal, its third effect's amount a percent of the Death Knight's maximum health; any other the same.
    private int deathPactHeal(const(SpellInfo)* spell, size_t i, int value)
    {
        if (!isDeathPact(spell) || spell.effect[i] != SpellEffect.heal)
            return value;
        return cast(int)(cast(long) healthOf(me.unit)[1] * value / 100);
    }

    /// Death Pact's sacrifice about this Death Knight within `r` (`dmangos.world.spells.tbcclassrules.deathPactMinion`).
    private ulong deathPactMinion(Position center, float r)
    {
        static import dmangos.world.spells.tbcclassrules;

        return dmangos.world.spells.tbcclassrules.deathPactMinion(me.map, me.state.guid, center, r);
    }

    /// How far Death Pact reaches for its minion: its instakill's radius.
    private float deathPactReach(const(SpellInfo)* spell)
    {
        import dmangos.world.spells.casting : radius;

        return radius(*spell, 1, env.clientData);
    }

    // 3.3.5a's Death Knight strikes that count its diseases (their family flags: the second word's above the first's).
    private enum ulong deathStrikeFlag = 0x10, bloodStrikeFlag = 0x40_0000, heartStrikeFlag = 0x100_0000,
        obliterateFlag = 0x2_0000_0000_0000, scourgeStrikeFlag = 0x800_0000_0000_0000;

    /// This Death Knight's diseases on `victim`: its auras there of the disease dispel type, a spell each (Blood
    /// Plague, Frost Fever, Crypt Fever or Ebon Plague).
    private Aura[] diseasesOn(UnitRef victim)
    {
        enum uint dispelDisease = 3;
        Aura[] found;
        if (auto set = aurasOf(victim))
            foreach (aura; set.list)
                if (aura.caster == me.state.guid && aura.spell.casting.dispel == dispelDisease)
                {
                    bool again;
                    foreach (other; found)
                        again = again || other.spell.id == aura.spell.id;
                    if (!again)
                        found ~= aura;
                }
        return found;
    }

    /**
     * 3.3.5a: a Death Knight's strike by its diseases on `victim` (3.3.5a Spell.dbc tooltips, their third amount):
     * Blood Strike's and Obliterate's "total damage increased by $m3/2% for each of your diseases on the target",
     * Heart Strike's "$m3% additional damage for each of your diseases active on that target".
     */
    package(dmangos.world) float diseaseStrikeFactor(const(SpellInfo)* spell, UnitRef victim)
    {
        static if (isWotlk)
        {
            import dmangos.world.spells.casting : effectValue;

            if (!victim)
                return lavaLashFactor(spell);
            const diseases = diseasesOn(victim).length;
            const talents = talentsAndGlyphs(character, spell, victim)
                * druidDamageFactor(spell, victim) * deathKnightFactor(spell, victim, diseases); // (Rend and
            if (!ofFamily(spell, SpellFamily.deathKnight, bloodStrikeFlag | obliterateFlag | heartStrikeFlag)) // Tear's)
                return lavaLashFactor(spell) * talents; // (or a shaman's Lava Lash's)
            const third = effectValue(*spell, 2, me.state.level, 0);
            const per = ofFamily(spell, SpellFamily.deathKnight, heartStrikeFlag) ? third : third / 2.0f;
            return (1 + diseases * per / 100.0f * diseaseShareFactor(character)) * talents;
        }
        else
            return 1;
    }

    /**
     * 3.3.5a: what a Death Knight's strike does once it has struck `victim` for `damage`, by its diseases there
     * (3.3.5a Spell.dbc): Death Strike heals it "$F% of its maximum health for each of its diseases on the target" (its
     * first effect's damage multiplier, 5; the heal 45470), Scourge Strike deals "an additional $s3% of the Physical
     * damage done as Shadow damage" for each (70890), Obliterate "consumes the diseases".
     */
    package(dmangos.world) void diseaseStrikeLanded(const(SpellInfo)* spell, UnitRef victim, uint damage)
    {
        static if (isWotlk)
        {
            import dmangos.world.spells.casting : effectValue;

            enum uint deathStrikeHeal = 45_470, scourgeStrikeShadow = 70_890;
            if (!victim || spell.casting.spellFamilyName != SpellFamily.deathKnight)
                return;
            auto diseases = diseasesOn(victim);
            if (diseases.length == 0)
                return;
            if (ofFamily(spell, SpellFamily.deathKnight, deathStrikeFlag))
            {
                const percent = spell.casting.dmgMultiplier[0] * diseases.length;
                const heal = cast(int)(healthOf(me.unit)[1] * percent / 100);
                if (heal > 0)
                    castCustom(deathStrikeHeal, me.state.guid, CustomValues([heal, 0, 0], 0b1));
            }
            else if (ofFamily(spell, SpellFamily.deathKnight, scourgeStrikeFlag) && damage)
            {
                const shadow = cast(int)(damage * effectValue(*spell, 2, me.state.level, 0) / 100.0f * diseases.length
                    * diseaseShareFactor(character));
                if (shadow > 0 && victim.alive)
                    castCustom(scourgeStrikeShadow, victim.combatGuid, CustomValues([shadow, 0, 0], 0b1));
            }
            else if (ofFamily(spell, SpellFamily.deathKnight, obliterateFlag) && !annihilationSpares())
                foreach (disease; diseases)
                    takeAuraFrom(victim, disease);
        }
    }

    /// 2.4.3: this player's `pet` dealt `damage` (`crit`: a crit).
    package(dmangos.world) void petStruck(Creature pet, uint damage, bool crit)
    {
        // The Shadowfiend: "Caster receives mana when the Shadowfiend deals damage" (its tooltip, which gives no
        // share): two and a half times the damage (41967, its proc, is in no Spell.dbc; the share is the cores').
        // 3.3.5a: "Caster receives $34650s1% mana when the Shadowfiend attacks", a share of all its mana
        enum uint shadowfiend = 19_668, manaLeech = 34_650;
        if (pet.spawn.entry == shadowfiend)
            castCustom(manaLeech, me.state.guid, isWotlk ? CustomValues.init : CustomValues.first(cast(int)(damage * 5 / 2)));
        if (crit && !isWotlk) // (3.3.5a's Ferocious Inspiration is an aura of the hunter's)
            ferociousInspiration(pet);
    }

    /**
     * The hunter's `pet` crit: Ferocious Inspiration's "all party members have all damage increased by $s2% for
     * $34456d" (its tooltip): 34456 on each member within its radius of the pet, the hunter too.
     */
    private void ferociousInspiration(Creature pet)
    {
        import dmangos.world.spells.auras : makeAura;
        import dmangos.world.spells.casting : duration, radius;

        enum uint ferociousInspiration = 34455; // (its first rank)
        enum uint inspired = 34_456;
        int percent;
        foreach (rank; env.clientData.talentRanks(ferociousInspiration))
            if (me.state.knowsSpell(rank))
                if (const talent = env.worldData.spells.spell(rank))
                    percent = talent.simpleValue(1);
        const spell = env.worldData.spells.spell(inspired);
        if (!percent || spell is null)
            return;
        const r = radius(*spell, 0, env.clientData), at = pet.position;
        const ms = duration(*spell, env.clientData, me.state.level);
        ulong[] members = [me.state.guid];
        if (auto group = groups.of(me.state.guid))
            foreach (ref slot; group.members)
                if (slot.guid != me.state.guid && group.subGroupOf(slot.guid) == group.subGroupOf(me.state.guid))
                    members ~= slot.guid;
        foreach (guid; members)
            if (auto who = me.map.find(guid))
                if (who.state.alive && who.state.position.distanceSq(at) <= r * r)
                    if (auto unit = me.map.unit(guid))
                        unit.session.auras.add(makeAura(spell, me.state.guid, me.state.level, ms, Yes.positive,
                            [percent, 0, 0]));
    }

    /**
     * 2.4.3's Hunter's Mark on `target` was struck by this player's ranged attack: "by an additional ${$m2/10} each
     * time they are struck by a ranged attack, up to a maximum of ${$m2*4}" (its tooltip; anyone's mark).
     */
    package(dmangos.world) void markStruck(ulong target)
    {
        static if (isTbc && !isWotlk)
            if (auto set = aurasOf(me.map.unit(target)))
                foreach (aura; set.list)
                    if (chainFirstRank(aura.spell.id) == huntersMark && aura.type(1) == AuraType.rangedAttackPowerAttackerBonus)
                    {
                        const base = aura.spell.simpleValue(1);
                        aura.amount[1] = min(aura.amount[1] + base / 10, base * 4);
                    }
    }

    /**
     * Seal of Righteousness' damage on a swing of the main hand's weapon: its amount by the weapon's speed, in hundredths
     * (the 1.12 tooltip's own expression: "$/87;s to $/25;s Holy damage", from 1.15 to 4.0 seconds a swing), and what
     * Improved Seal of Righteousness adds. The spell power is the damage spell's own (Blizzard's coefficient of it,
     * `bonusCoefficient`).
     */
    private int sealOfRighteousnessAmount(int amount, const(SpellInfo)* seal)
    {
        import dmangos.world.core.defines : equipmentSlotMainhand;

        enum uint unarmed = 2000; // a fist's swing
        const item = me.state.inventory.equipped(equipmentSlotMainhand);
        const speed = (item is null || item.proto is null || !item.proto.details.delay ? unarmed
            : item.proto.details.delay) / 1000.0f;
        static if (isTbc && !isWotlk)
        {
            // 2.4.3's tooltip: one-handed "0.85*($m1*1.2*1.03*$MWS/100)+0.03*($MW+$mw)/2-1", two-handed
            // "1.2*($m1*1.2*1.03*$MWS/100)+0.03*($MW+$mw)/2+1"
            const base = amount * 1.2f * 1.03f * speed / 100;
            const average = (me.state.stats.damage[0].min + me.state.stats.damage[0].max) / 2;
            const damage = me.state.inventory.twoHandUsed ? 1.2f * base + 0.03f * average + 1
                : 0.85f * base + 0.03f * average - 1;
            return cast(int)(damage * (100 + improvedSealOfRighteousness()) / 100);
        }
        else
            return cast(int)(amount * speed / 100 * (100 + improvedSealOfRighteousness()) / 100);
    }

    /**
     * Improved Seal of Righteousness' percent: its data names Judgement of Righteousness (family flag 0x400) for both, but
     * the seal's own swing damage (25713 and its ranks, of no family flags) is what its tooltip names first.
     */
    private int improvedSealOfRighteousness()
    {
        import dmangos.world.spells.procs : affectMaskOf;

        enum ulong judgementOfRighteousness = 0x400;
        int percent;
        foreach (aura; me.state.auras.list)
            foreach (k; 0 .. 3)
                if ((aura.effects & (1 << k)) && aura.type(k) == AuraType.addPctModifier
                        && aura.spell.casting.spellFamilyName == SpellFamily.paladin
                        && (affectMaskOf(aura.spell, k) == judgementOfRighteousness
                            || affectMaskOf(aura.spell, k) == (judgementOfRighteousness | 0x800_0000))) // (2.4.3: with the seal's)
                    percent += aura.amount[k];
        return percent;
    }

    /// 2.4.3: Nightfall, a dummy aura there (1.12's override script `scriptProc`), gives Shadow Trance on a tick
    /// (CMaNGOS-tbc `HandleDummyAuraProc`).
    private bool tbcDummyProc(Aura aura, size_t i, const ref ProcHit hit, UnitRef other, ref Procs.ProcCast[] casts)
    {
        static if (isTbc)
        {
            enum uint nightfall1 = 18094, nightfall2 = 18095, shadowTrance = 17941;
            if ((aura.spell.id == nightfall1 || aura.spell.id == nightfall2) && other && other.alive)
            {
                casts ~= Procs.ProcCast(shadowTrance, me.state.guid);
                return true;
            }
            // 2.4.3's Seal of Vengeance: "each melee attack a chance to cause $31803o1 Holy damage over $31803d"
            // (its tooltip; 20 a minute, the cores' estimate: `spell_proc`) and Seal of Blood: "All melee attacks deal
            // additional Holy damage equal to $31893s1% of normal weapon damage, but the Paladin loses health equal to
            // $s2% of the total damage inflicted" (its tooltip; the cost of 35% of the swing's damage, our estimate).
            static if (!isWotlk)
            {
                if (aura.spell.id == sealOfVengeance || aura.spell.id == sealOfBlood)
                {
                    if (i != 0 || !other || !other.alive)
                        return i != 0;
                    const blood = aura.spell.id == sealOfBlood;
                    casts ~= Procs.ProcCast(blood ? sealOfBloodDamage : holyVengeance, other.combatGuid);
                    const cost = blood ? cast(int)(hit.damage * 35 / 100 * aura.amount[1] / 100) : 0;
                    if (cost > 0)
                        casts ~= Procs.ProcCast(sealOfBloodCost, me.state.guid, CustomValues.first(cost));
                    return true;
                }
            }
            // 2.4.3's Soul Leech: "Gives your Shadow Bolt, Shadowburn, Soul Fire, Incinerate, Searing Pain and
            // Conflagrate spells a $h% chance to return health equal to $s1% of the damage caused" (its tooltip):
            // 30294's heal of it. (3.3.5a's adds Chaos Bolt and its mana: not this.)
            // 3.3.5a's: its Conflagrate's flag moved, Chaos Bolt's added; Improved Soul Leech's mana too.
            enum uint soulLeech = 30293; // (its first rank)
            enum ulong soulLeechSpells = 0x1 | 0x80 | 0x100 | 0x40_0000_0000 | 0x80_0000_0000
                | byVersion!(0x200, 0x200, 0x0082_0000_0000_0000);
            if (ofTalent(aura.spell.id, soulLeech))
            {
                if (hit.spell is null || !ofFamily(hit.spell, SpellFamily.warlock, soulLeechSpells) || hit.damage == 0)
                    return false;
                casts ~= Procs.ProcCast(30294, me.state.guid,
                    CustomValues.first(cast(int)(hit.damage * aura.amount[0] / 100)));
                static if (isWotlk)
                    improvedSoulLeech(casts); // (dmangos.world.spells.wotlkclassrules)
                return true;
            }
            // 3.3.5a's Hot Streak: "Any time you score 2 non-periodic spell criticals in a row using Fireball, Fire
            // Blast, Scorch, Living Bomb, or Frostfire Bolt, you have a $m1% chance" of 48108 (its tooltip; the
            // spells are its effect's class mask): the crits in a row counted, a hit that is not one starts again.
            static if (isWotlk)
            {
                enum uint hotStreak = 44_445; // (its first rank)
                if (ofTalent(aura.spell.id, hotStreak))
                {
                    if (i != 0 || hit.spell is null)
                        return false;
                    if (!(hit.procEx & ProcEx.criticalHit))
                    {
                        critsInARow = 0;
                        return false;
                    }
                    if (++critsInARow < 2)
                        return false;
                    critsInARow = 0;
                    if (uniform01(me.map.random) * 100 >= aura.amount[0])
                        return false;
                    casts ~= Procs.ProcCast(48_108, me.state.guid);
                    return true;
                }
            }
            // Thrill of the Hunt: "a $s1% chance to regain 40% of the mana cost of any shot when it critically hits"
            // (its tooltip; the chance is its proc's): 34720 with the mana.
            enum uint thrillOfTheHunt = 34497; // (its first rank)
            enum uint thrillMana = 34720;
            if (ofTalent(aura.spell.id, thrillOfTheHunt))
            {
                if (hit.spell is null || !(hit.procEx & ProcEx.criticalHit))
                    return false;
                const cost = spells.costOf(*hit.spell);
                if (cost <= 0)
                    return false;
                casts ~= Procs.ProcCast(thrillMana, me.state.guid, CustomValues.first(cost * 40 / 100));
                return true;
            }
            // Earth Shield: a blow taken heals its holder for the shield's first amount, a charge a time (379, "Earth
            // Shield"; its ranks 974, 32593, 32594). The heal is its holder's (the cores' cast it as the shaman's).
            static immutable uint[] earthShield = [974u, 32593, 32594] ~ since(ClientVersion.wotlk, [49_283u, 49_284]);
            enum uint earthShieldHeal = 379;
            if (earthShield.canFind(aura.spell.id))
            {
                casts ~= Procs.ProcCast(earthShieldHeal, me.state.guid, CustomValues.first(aura.amount[0]
                    * (100 + glyphOfCaster(character, aura, 63_279)) / 100));
                return true;
            }
        }
        return false;
    }

    /// 2.4.3: Shadowguard's charge, whose trigger (28376) 2.4.3 has not, deals its rank's damage at once (the ranks,
    /// with 2.4.3's seventh: `spell_shadowguard`); true if it was one (`casts`: whether it casts).
    private bool tbcProcTrigger(Aura aura, size_t i, const ref ProcHit hit, UnitRef other, ref Procs.ProcCast c, out bool casts)
    {
        import dmangos.world.spells.wotlkclassprocs : shamanSet;

        if (isTbc && shamanSet(character, aura, hit, c, casts))
            return true;
        static if (isTbc && !isWotlk)
            if (aura.spell.triggerSpell[i] == dummyTrigger)
                return dummyTriggered(aura, c, casts);
        static if (isTbc)
        {
            static immutable uint[2][] shadowguardDamage = [[18137, 28377], [19308, 28378], [19309, 28379],
                [19310, 28380], [19311, 28381], [19312, 28382], [25477, 28385]];
            // Shamanistic Rage: its blows' mana, "$s1% of your attack power" (its tooltip; 30824's own amount is none)
            enum uint shamanisticRageMana = 30824;
            if (aura.spell.triggerSpell[i] == shamanisticRageMana)
            {
                c = Procs.ProcCast(shamanisticRageMana, me.state.guid,
                    CustomValues.first(me.state.stats.attackPower * aura.amount[0] / 100));
                casts = true;
                return true;
            }
            // Expose Weakness: "increases the attack power of all attackers against that target by $34501s1% of your
            // Agility" (the talent's tooltip; 34501's own amounts are that share, not the attack power)
            enum uint exposeWeakness = 34_501;
            if (aura.spell.triggerSpell[i] == exposeWeakness)
            {
                import dmangos.world.core.defines : Stat;

                const debuff = env.worldData.spells.spell(exposeWeakness);
                const power = debuff is null ? 0
                    : cast(int)(me.state.stats.stats[Stat.agility] * debuff.simpleValue(0) / 100);
                casts = other && power > 0;
                if (casts)
                    c = Procs.ProcCast(exposeWeakness, other.combatGuid, CustomValues([power, power, 0], 0b11));
                return true;
            }
            enum uint shadowguardCharge = 28376;
            if (aura.spell.triggerSpell[i] == shadowguardCharge)
            {
                const damage = rankSpell(shadowguardDamage, aura.spell.id);
                casts = damage && other;
                if (casts)
                    c = Procs.ProcCast(damage, other.combatGuid);
                return true;
            }
        }
        return false;
    }

    /**
     * Another's heal landed on this player for `healed` (the health it gave): Spiritual Attunement, "gives the
     * Paladin mana when healed by other friendly targets' spells ... equal to $s1% of the amount healed" (31786).
     */
    package(dmangos.world) void healedByOther(uint healed)
    {
        static if (isTbc) // (3.3.5a's the same ranks and tooltip)
            foreach (rank; [31785u, 33776])
                if (auto attunement = me.state.auras.find(rank))
                {
                    enum uint attunementMana = 31786;
                    if (const mana = cast(int)(healed * attunement.amount[0] / 100))
                        castCustom(attunementMana, me.state.guid, CustomValues.first(mana));
                    return;
                }
    }

    /**
     * This player's direct spell damage (`damage`) left its victim alive: Shadow Word: Death, "If the target is not
     * killed ... the caster takes damage equal to the damage inflicted upon the target" (32409).
     */
    package(dmangos.world) void survivedSpellDamage(const(SpellInfo)* spell, uint damage)
    {
        static if (isTbc) // (3.3.5a's ranks 3 and 4 too: 48157, 48158)
        {
            import dmangos.world.spells.wotlktalents : painAndSuffering;

            enum uint backlash = 32_409;
            if (damage && (spell.id == 32_379 || spell.id == 32_996 || (isWotlk && (spell.id == 48_157
                    || spell.id == 48_158))))
                castCustom(backlash, me.state.guid, CustomValues.first(painAndSuffering(character, damage)));
        }
    }

    /**
     * Whether 2.4.3's Molten Armor burns at `hit`: a melee blow, or with Molten Shields "a 50% chance to affect ranged
     * and spell attacks" (that talent's tooltip; its proc flags take all three). Any other aura: true.
     */
    private bool moltenArmorStruck(Aura aura, const ref ProcHit hit)
    {
        import std.random : uniform01;
        import dmangos.world.spells.ids : DamageClass;

        enum uint moltenArmor = 30_482;
        static immutable uint[] moltenShields = [11094, 13043];
        if (aura.spell.id != moltenArmor)
            return true;
        const melee = hit.spell is null ? hit.hand != AttackType.ranged : hit.spell.casting.dmgClass == DamageClass.melee;
        if (melee)
            return true;
        foreach (talent; moltenShields)
            if (me.state.knowsSpell(talent))
                return uniform01(me.map.random) < 0.5;
        return false;
    }

    /**
     * A 2.4.3 proc whose trigger is the Dummy Trigger (18350, in no Spell.dbc): what each does, by its tooltip.
     * Rampage: "most successful melee attacks ... increase attack power by an additional $30029s1" (its rank's stack
     * spell, its second effect's trigger). Blazing Speed: 31643. Nature's Guardian: "a damaging attack ... that
     * reduces you below 30% health ... heal $s1% of your total health" (31616; its threat drop has no amount).
     * Improved Leader of the Pack: a holder's crit heals it "for $s1% of their total health" (34299), by the
     * druid's talent.
     */
    package(dmangos.world) bool dummyTriggered(Aura aura, ref Procs.ProcCast c, out bool casts)
    {
        enum uint rampage = 29801, blazingSpeed = 31641, naturesGuardian = 30881; // (first ranks)
        enum uint blazingSpeedBuff = 31643, naturesGuardianHeal = 31616, leaderOfThePack = 24932, packHeal = 34299;
        const id = aura.spell.id;
        const self = me.state.guid;
        if (chainFirstRank(id) == rampage) // (a trainer sells its higher ranks: Talent.dbc names the first alone)
            c = Procs.ProcCast(aura.spell.triggerSpell[1], self);
        else if (ofTalent(id, blazingSpeed))
            c = Procs.ProcCast(blazingSpeedBuff, self);
        else if (ofTalent(id, naturesGuardian))
        {
            const health = healthOf(me.map.unit(self));
            if (!health[1] || health[0] * 10 >= health[1] * 3)
                return true; // (not below 30%: nothing)
            c = Procs.ProcCast(naturesGuardianHeal, self, CustomValues.first(health[1] * aura.amount[0] / 100));
        }
        else if (id == leaderOfThePack)
        {
            auto druid = me.map.unit(aura.caster);
            int share;
            if (druid && druid.kind == UnitKind.player && druid.session.state !is null)
                foreach (rank; env.clientData.talentRanks(34297))
                    if (druid.session.state.knowsSpell(rank))
                        if (const talent = env.worldData.spells.spell(rank))
                            share = talent.simpleValue(0);
            const health = healthOf(me.map.unit(self));
            if (!share || !health[1])
                return true;
            c = Procs.ProcCast(packHeal, self, CustomValues.first(health[1] * share / 100));
        }
        else
            return false;
        casts = true;
        return true;
    }

    /**
     * This player took `damage`: a player's Seed of Corruption on it counts it, as on a creature
     * (`dmangos.world.combat.unit`), and bursts at its total.
     */
    package(dmangos.world) void seedStruck(uint damage)
    {
        foreach (aura; me.state.auras.list.dup)
            if (seedBurstOf(aura.spell.id))
                if (auto by = me.map.unit(aura.caster))
                    if (by.kind == UnitKind.player && (aura.amount[1] -= damage) <= 0)
                    {
                        auras.removeAura(aura);
                        by.session.classRules.seedBurst(UnitRef.of(character), aura.spell.id, died: false);
                    }
    }

    /**
     * Seed of Corruption: "When the target takes $s2 total damage or dies, the seed will inflict $27285s1 Shadow
     * damage to all other enemies within $27285a1 yards of the target" (its tooltip): its rank's explosion around
     * `target` (its place, if it died), the target itself spared (`excludedAreaTarget`).
     */
    package(dmangos.world) void seedBurst(UnitRef target, uint seed, bool died)
    {
        const burst = seedBurstOf(seed);
        const spell = burst ? env.worldData.spells.spell(burst) : null;
        if (spell is null || !target || me.state is null || !me.state.alive)
            return;
        const at = target.position;
        auto targets = SpellTargets(died ? TargetFlags.destLocation : TargetFlags.unit | TargetFlags.destLocation,
            died ? 0 : target.combatGuid);
        targets.dest = [at.x, at.y, at.z];
        castCustom(spell, targets, CustomValues.init);
    }

    /**
     * Prayer of Mending (2.4.3, 3.3.5a): "Places a spell on the target that heals them for $s1 the next time they
     * take damage. When the heal occurs, Prayer of Mending jumps to a raid member within $41635a1 yards. Jumps up
     * to $n times and lasts $41635d after each jump" (its tooltip): this player, struck with `aura` (41635) on it,
     * is healed its amount (33110), and the aura goes on, a charge fewer, to a random member of its group or raid
     * near it, the heal and the jump the priest's while the priest is here.
     */
    package(dmangos.world) void prayerOfMending(Aura aura)
    {
        import std.algorithm.searching : canFind;
        import std.random : uniform;

        enum uint mendingHeal = 33_110, mending = 41_635;
        const heal = aura.amount[0], left = aura.charges, by = aura.spell, priest = aura.caster;
        if (me.state.auras.list.canFind!(a => a is aura))
            auras.removeAura(aura);
        // The heal is the priest's, with the priest's healing (the struck one's own: only with the priest away)
        auto healer = priest == me.state.guid ? UnitRef.of(character) : me.map.unit(priest);
        if (healer && healer.kind == UnitKind.player && healer.session.state !is null)
            healer.session.classRules.castCustom(mendingHeal, me.state.guid, CustomValues.first(heal));
        else
            castCustom(mendingHeal, me.state.guid, CustomValues.first(heal));
        if (left <= 1)
            return;
        import dmangos.world.spells.casting : radius;

        const r = radius(*by, 0, env.clientData);
        ulong[] near;
        foreach (who; me.map.near(me.state.position, r))
        {
            const guid = who.state.guid;
            if (guid != me.state.guid && who.state.alive && groups.sameGroup(me.state.guid, guid)
                    && who.state.position.distanceSq(me.state.position) <= r * r)
                near ~= guid;
        }
        if (near.length == 0)
            return;
        const next = near[uniform(0, near.length, me.map.random)];
        // (the jump the priest's too, so that its next heal is still the priest's)
        const jumper = healer && healer.kind == UnitKind.player && healer.session.state !is null ? priest : me.state.guid;
        if (jumper == me.state.guid)
            castCustom(mending, next, CustomValues.first(heal));
        else
            healer.session.classRules.castCustom(mending, next, CustomValues.first(heal));
        if (auto unit = me.map.unit(next))
            if (unit.kind == UnitKind.player && unit.session.state !is null)
                foreach (a; unit.session.state.auras.list)
                    if (a.spell.id == mending && a.caster == jumper)
                    {
                        a.charges = cast(typeof(a.charges))(left - 1);
                        unit.session.state.auras.showCharges(a, unit.session.state.values);
                    }
    }

    /**
     * 2.4.3's Shadow Embrace: "Your Corruption, Curse of Agony, Siphon Life and Seed of Corruption spells also cause
     * the Shadow Embrace effect" (the talent's tooltip), a debuff of no time of its own (32386, 32388 to 32391: its
     * duration -1), so it lasts while one of them does: the last of this warlock's on `target` gone (`aura`), its
     * Shadow Embrace goes too (`spell_corruption`'s and its kin's `RemoveShadowEmbraceIfNecessary` in CMaNGOS-tbc).
     */
    private void shadowEmbraceLost(UnitRef target, Aura aura)
    {
        import std.algorithm.searching : canFind;

        static immutable uint[] causes = [172, 6222, 6223, 7648, 11671, 11672, 25311, 27216, // Corruption
            18265, 18879, 18880, 18881, 27264, 30911, // Siphon Life
            27243, // Seed of Corruption
            980, 1014, 6217, 11711, 11712, 11713, 27218]; // Curse of Agony
        static immutable uint[] embraces = [32386, 32388, 32389, 32390, 32391];
        if (!causes.canFind(aura.spell.id))
            return;
        auto set = aurasOf(target);
        if (set is null)
            return;
        Aura embrace;
        foreach (other; set.list)
            if (other.caster == me.state.guid)
            {
                if (causes.canFind(other.spell.id))
                    return; // another of them is still on it
                if (embraces.canFind(other.spell.id))
                    embrace = other;
            }
        if (embrace !is null)
            takeAuraFrom(target, embrace);
    }

    /// Lightning Overload's second spells: each Lightning Bolt and Chain Lightning rank's (the same rank, half its
    /// amount, of 45284-45302; 3.3.5a's new ranks' 49239, 49240, 49268, 49269: Spell.dbc's, those without a cost).
    private static immutable uint[2][] overloadSpells = cast(uint[2][]) [[403, 45_284], [529, 45_286], [548, 45_287],
        [915, 45_288], [943, 45_289], [6041, 45_290], [10_391, 45_291], [10_392, 45_292], [15_207, 45_293],
        [15_208, 45_294], [25_448, 45_295], [25_449, 45_296], [421, 45_297], [930, 45_298], [2860, 45_299],
        [10_605, 45_300], [25_439, 45_301], [25_442, 45_302]]
        ~ since(ClientVersion.wotlk, [[49_237, 49_239], [49_238, 49_240], [49_270, 49_268], [49_271, 49_269]]);

    /**
     * 2.4.3's Lightning Overload: "Gives your Lightning Bolt and Chain Lightning spells a $s1% chance to cast a
     * second, similar spell on the same target at no additional cost that causes half damage and no threat" (its
     * tooltip): a roll at each cast, the second at its first target. 3.3.5a's chance is the talent's proc chance
     * ("$h%"), 2.4.3's its amount.
     */
    private void lightningOverload(const(SpellInfo)* spell, ulong target)
    {
        import std.random : uniform01;

        const second = rankSpell(overloadSpells, spell.id);
        if (!second)
            return;
        static immutable uint[] talent = [30_675, 30_678, 30_679, 30_680, 30_681];
        foreach (rank; talent)
            if (auto aura = me.state.auras.find(rank))
            {
                if (uniform01(me.map.random) * 100 < (isWotlk ? aura.spell.casting.procChance : aura.amount[0]))
                    castCustom(second, target);
                return;
            }
    }
}

/// Whether `spell` is 3.3.5a's Death Pact: "Sacrifices an undead minion, healing the Death Knight for $s3% of its
/// maximum health" (3.3.5a Spell.dbc; the Death Knight's family flag 0x80000).
bool isDeathPact(const(SpellInfo)* spell)
{
    import dmangos.clientversion : isWotlk;

    enum uint familyDeathKnight = 15;
    enum ulong deathPactFlag = 0x8_0000;
    return isWotlk && spell.casting.spellFamilyName == familyDeathKnight
        && (spell.casting.spellFamilyFlags & deathPactFlag) != 0;
}

/// Death Pact's sacrifice: `owner`'s own undead minion (its pet ghoul, a guardian) alive nearest `center` within `r`
/// on `map`; 0 if none.
ulong deathPactMinion(Map map, ulong owner, Position center, float r)
{
    enum uint creatureTypeUndead = 6;
    ulong nearest;
    float best = float.infinity;
    foreach (creature; map.creaturesNear(center, r))
    {
        const d = creature.position.distanceSq(center);
        if (creature.alive && creature.meleeController == owner && d < best
                && map.unitOf(creature).fighter.creatureType == creatureTypeUndead)
        {
            nearest = creature.guid;
            best = d;
        }
    }
    return nearest;
}
