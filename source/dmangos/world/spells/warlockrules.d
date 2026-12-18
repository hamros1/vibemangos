/**
 * A warlock's rules of its own, mixed into `dmangos.world.spells.classspells.ClassRules`: its healthstones, Drain
 * Soul's and Improved Drain Soul's procs at a death, Soul Siphon, Improved Drain Mana, Inferno's meteor and
 * Infernal, Curse of Doom's Doomguard and Seed of Corruption's burst at a death, the Eye of Kilrogg's possession.
 * Its names resolve where it is mixed in.
 */
module dmangos.world.spells.warlockrules;

/// ditto
mixin template WarlockRules()
{
    /// 3.3.5a: the whole damage of the burn the last Conflagrate took (its damage over time a share of it).
    private int conflagrated;

    /// This warlock's Immolate on a unit (the family's 0x4), or 3.3.5a's Shadowflame's burn (its third word's 0x2):
    /// what Conflagrate needs and consumes.
    private Aura immolationOn(UnitRef unit)
    {
        if (auto set = aurasOf(unit))
            foreach (aura; set.list)
                if (aura.caster == me.state.guid && aura.has(AuraType.periodicDamage) && (ofFamily(aura.spell,
                        SpellFamily.warlock, 0x4) || (isWotlk && ofFamily(aura.spell, SpellFamily.warlock)
                        && (aura.spell.casting.spellFamilyFlags3 & 0x2))))
                    return aura;
        return null;
    }

    /**
     * Conflagrate's `damage` at `targetGuid`, as it takes the burn. 3.3.5a: "Consumes an Immolate or Shadowflame
     * effect on the enemy target to instantly deal damage equal to $s2% of your Immolate or Shadowflame, and causes an
     * additional $s3% damage over $d"; Glyph of Conflagrate (56235): "Causes" it, not consumed (its tooltip): of the
     * burn's whole damage over its duration.
     */
    private int conflagrate(const(SpellInfo)* spell, ulong targetGuid, int damage)
    {
        enum uint glyphOfConflagrate = 56_235;
        auto target = me.map.unit(targetGuid);
        if (auto burn = immolationOn(target))
        {
            static if (isWotlk)
            {
                size_t k;
                while (k < 2 && burn.type(k) != AuraType.periodicDamage)
                    ++k;
                conflagrated = burn.period[k] > 0
                    ? burn.amount[k] * cast(int) burn.stacks * (burn.maxDuration / burn.period[k]) : 0;
                damage = conflagrated * spell.simpleValue(1) / 100;
                if (me.state.auras.find(glyphOfConflagrate) !is null)
                    return damage;
            }
            takeAuraFrom(target, burn);
        }
        return damage;
    }

    /// 3.3.5a's Conflagrate's aura: "causes an additional $s3% damage over $d" (of the burn it took, a tick at a time).
    private void conflagrateValues(const(SpellInfo)* spell, ref int[3] values)
    {
        import dmangos.world.spells.casting : duration;

        if (isWotlk && isConflagrate(spell) && spell.casting.amplitude[1] > 0)
        {
            const ticks = duration(*spell, env.clientData, me.state.level) / cast(int) spell.casting.amplitude[1];
            values[1] = ticks > 0 ? conflagrated * spell.simpleValue(2) / 100 / ticks : 0;
        }
    }

    /**
     * This player's aura (`aura`, on a creature now dead) procs on its death: Drain Soul's Soul Siphon (18371), its
     * chance its spell's (none) and Improved Drain Soul's (`SPELLMOD_CHANCE_OF_SUCCESS`: 50%, 100%).
     */
    package(dmangos.world) void deathAuraProc(Aura aura)
    {
        import dmangos.world.spells.modifiers : SpellModOp;

        foreach (i; 0 .. 3)
            if ((aura.effects & (1 << i)) && aura.type(i) == AuraType.procTriggerSpell && aura.spell.triggerSpell[i])
            {
                const chance = me.spells.spellMod(SpellModOp.chanceOfSuccess, aura.spell, cast(float) aura.spell.casting.procChance);
                if (chance > 0 && uniform01(me.map.random) * 100 < chance)
                    castCustom(aura.spell.triggerSpell[i], me.state.guid);
            }
        // 2.4.3's Improved Drain Soul: "Returns $s3% of your maximum mana if the target is killed by you while you
        // drain its soul" (its tooltip; Drain Soul's own trigger none there): 18371's energize of that share
        // (3.3.5a's the same: its ranks, Drain Soul's flag and the tooltip)
        static if (isTbc)
            if (ofFamily(aura.spell, SpellFamily.warlock, 0x4000) && aura.caster == me.state.guid)
                foreach (rank; [18372u, 18213])
                    if (me.state.knowsSpell(rank))
                        if (const talent = env.worldData.spells.spell(rank))
                        {
                            const mana = cast(int)(me.state.values.maxPower(Power.mana) * talent.simpleValue(2) / 100);
                            castCustom(18_371, me.state.guid, CustomValues.first(mana));
                            break;
                        }
    }

    /**
     * Soul Siphon (scripts 4992, 4993): "Increases the amount drained by your Drain Life spell by an additional $s1%
     * for each Affliction effect on the target, up to a maximum of $s2% additional effect" (its tooltip): its factor
     * on Drain Life's tick at `victim`, by this warlock's harmful spells there (1: none, or not Drain Life).
     */
    package(dmangos.world) float soulSiphonFactor(const(SpellInfo)* spell, UnitRef victim)
    {
        enum ulong drainLife = 0x8, drainSoul = 0x4000; // (3.3.5a's: "your Drain Life and Drain Soul spells")
        if (!ofFamily(spell, SpellFamily.warlock, isWotlk ? drainLife | drainSoul : drainLife))
            return 1;
        int each, most;
        foreach (aura; me.state.auras.list)
            foreach (k; 0 .. 3)
                if ((aura.effects & (1 << k)) && aura.type(k) == AuraType.overrideClassScripts
                        && (aura.misc(k) == 4992 || aura.misc(k) == 4993))
                {
                    each = aura.spell.simpleValue(0);
                    most = aura.amount[k];
                }
        const embraced = drainedMore(me, spell); // (Death's Embrace, 3.3.5a's)
        if (!each)
            return embraced;
        int afflictions;
        if (auto set = aurasOf(victim))
            foreach (aura; set.list)
                if (aura.caster == me.state.guid && !aura.positive
                        && aura.spell.casting.spellFamilyName == SpellFamily.warlock)
                    ++afflictions;
        const percent = afflictions * each < most ? afflictions * each : most;
        return embraced * (1 + percent / 100.0f);
    }

    /**
     * 3.3.5a's Life Tap (its eight ranks: the warlock family's 0x40000, its dummy): "Converts ${$m1+$SPI*1.5} health
     * into ${$m1*$<mult>+$SPS*.5*$<mult>} mana", `mult` Improved Life Tap's (18182, 18183: "Increases the amount of
     * Mana awarded by your Life Tap spell by $s1%") (its tooltip and variables). The health is a cost (less by its
     * cost modifiers: no damage taken); a tap that would leave none does nothing. The mana by its own spell (31818).
     */
    package(dmangos.world) bool lifeTap(const(SpellInfo)* spell, size_t i, int value)
    {
        import dmangos.world.character.stats : Stat;
        import dmangos.world.spells.modifiers : SpellModOp;

        enum uint lifeTapMana = 31818;
        static immutable uint[] improvedLifeTap = [18182, 18183];
        if (!ofFamily(spell, SpellFamily.warlock, 0x40000) || spell.effect[i] != SpellEffect.dummy)
            return false;
        const health = me.spells.spellMod(SpellModOp.cost, spell,
            cast(int)(value + me.state.stats.stats[Stat.spirit] * 1.5f));
        if (health >= me.state.values.health)
            return true;
        me.state.values.setHealth(me.state.values.health - health);
        float mult = 1;
        foreach (id; improvedLifeTap)
            if (auto talent = me.state.auras.find(id))
                mult += talent.amount[0] / 100.0f;
        const mana = cast(int)((value + me.spells.spellPower(1 << spell.casting.school) * 0.5f) * mult);
        castCustom(lifeTapMana, me.state.guid, CustomValues.first(mana));
        return true;
    }

    /**
     * Create Healthstone's script effect (its five sizes): the stone, or Improved Healthstone's (10%, 20%: "Increases
     * the amount of Health restored by your Healthstone") of the same size, whose own spell heals that much more.
     */
    package(dmangos.world) bool createHealthstone(const(SpellInfo)* spell)
    {
        // The create spell, its stone, and the stones of Improved Healthstone's two ranks (the items heal 100, 110,
        // 120; 250, 275, 300; 500, 550, 600; 800, 880, 960; 1200, 1320, 1440).
        // (2.4.3's Master Healthstone, 22103, and its improved two last)
        static immutable uint[4][] all = [[6201, 5512, 19004, 19005], [6202, 5511, 19006, 19007],
            [5699, 5509, 19008, 19009], [11729, 5510, 19010, 19011], [11730, 9421, 19012, 19013],
            [27230, 22103, 22104, 22105], [47871, 36889, 36890, 36891], [47878, 36892, 36893, 36894]];
        // (3.3.5a's Demonic and Fel Healthstones last: 3500, 3850, 4200; 4280, 4708, 5136)
        const stones = isWotlk ? all : isTbc ? all[0 .. $ - 2] : all[0 .. $ - 3];
        enum uint improvedRank1 = 18692, improvedRank2 = 18693;
        foreach (ref row; stones)
            if (row[0] == spell.id)
            {
                const rank = me.state.auras.find(improvedRank2) !is null ? 2 : me.state.auras.find(improvedRank1) !is null
                    ? 1 : 0;
                me.storeLoot(row[1 + rank], 1, 0, No.sendError);
                return true;
            }
        return false;
    }

    /**
     * Improved Drain Mana (override scripts 2028, 2029: 15%, 30%): a share of the mana Drain Mana drained from
     * `victim` damages it.
     */
    package void manaDrained(UnitRef victim, Aura aura, uint drained)
    {
        if (!ofFamily(aura.spell, SpellFamily.warlock, 0x10) || !victim || !victim.alive || !drained)
            return;
        int share;
        foreach (a; me.state.auras.list)
            foreach (i; 0 .. 3)
                if ((a.effects & (1 << i)) && a.type(i) == AuraType.overrideClassScripts)
                    share = a.misc(i) == 2028 ? 15 : a.misc(i) == 2029 ? 30 : share;
        if (!share)
            return;
        const damage = drained * share / 100;
        if (victim.kind == UnitKind.creature)
            me.spells.spellDamage(aura.spell, victim.creature, damage, aura.spell.casting.school, false, -1, true); // (a tick's)
        else if (auto other = me.spells.enemyPlayer(victim.combatGuid))
            me.spells.spellDamageToPlayer(aura.spell, other, damage, withBonus: false);
    }

    /**
     * Inferno: "Summons a meteor from the Twisting Nether, causing $22699s1 Fire damage and stunning all enemy targets
     * in the area for $20310d. An Infernal rises from the crater, under the command of the caster for $20882d. Once
     * control is lost, the Infernal must be Enslaved to maintain control" (its tooltip): the demon of `spell`'s
     * summon effect `i` at the destination, the warlock's hold on it (20882, Enslave Demon's charm for its time; its
     * own faction's after), and its landing (22703: the fire and the stun around it, at the warlock's enemies).
     */
    package(dmangos.world) void inferno(const(SpellInfo)* spell, size_t i, const ref SpellTargets targets)
    {
        import dmangos.world.creatures.creature : TempSpawnType;
        import dmangos.world.creatures.eventai : castTriggered;

        enum uint landing = 22_703, control = 20_882;
        const entry = cast(uint) spell.miscValue[i];
        if (!entry || !(targets.mask & TargetFlags.destLocation) || me.state is null)
            return;
        const at = Position(targets.dest[0], targets.dest[1], targets.dest[2], me.state.position.orientation);
        auto demon = context.summonCreature(me.map, entry, at, TempSpawnType.dead, 0, me.state.guid);
        if (demon is null)
            return;
        castCustom(control, demon.guid);
        if (const fall = env.worldData.spells.spell(landing))
            if (demon.ai !is null)
                demon.ai.castSpell(fall, demon.guid, castTriggered);
    }

    /**
     * `target` died under this player's aura: under its Curse of Doom, one time in twenty the warlock's spell (18662,
     * `spell_curse_of_doom`: "`urand(0, 100) > 95`") calls a Doomguard (11859) beside it, a demon of its own, at the
     * warlock's level, for an hour or until slain (CMaNGOS's `EffectSummonDemon`).
     */
    package(dmangos.world) void creatureDiedWith(Creature target, Aura aura)
    {
        import std.random : uniform;
        import dmangos.world.creatures.creature : TempSpawnType;

        import dmangos.world.spells.namedspells : CurseOfDoom;

        enum uint doomEffect = 18662;
        static if (isTbc)
            if (seedBurstOf(aura.spell.id))
                return seedBurst(UnitRef.of(target, me.map), aura.spell.id, died: true);
        const doom = aura.spell.id == CurseOfDoom.rank1 || (isTbc && aura.spell.id == CurseOfDoom.rank2);
        if (!doom || me.state is null || !me.state.alive || uniform!"[]"(0, 100, me.map.random) <= 95)
            return;
        const effect = env.worldData.spells.spell(doomEffect);
        if (effect is null || (effect.effect[0] != SpellEffect.summonDemon && effect.effect[0] != SpellEffect.summon)
                || !effect.miscValue[0])
            return;
        auto at = target.position;
        if (auto demon = context.summonCreature(me.map, cast(uint) effect.miscValue[0], at, TempSpawnType.timedOrDead,
                3_600_000, me.state.guid))
        {
            import dmangos.world.objects.updatefields : UNIT_FIELD_LEVEL;

            demon.values.setLevel(me.state.level);
            me.map.flushCreature(demon);
        }
    }

    /**
     * `SPELL_EFFECT_SUMMON_POSSESSED` (Eye of Kilrogg: "Summons an Eye of Kilrogg and binds your vision to it"): the
     * creature of its misc value, in front of the caster, for the spell's time, possessed (`takeCharm`: the player
     * moves it and sees as it). The caster's aura of the spell (its dummy: "Controlling Eye of Kilrogg") lasts as
     * long; as either ends, the other does and the creature goes (`possessedSummonEnded`).
     */
    package void summonPossessedEffect(const(SpellInfo)* spell, size_t i)
    {
        import std.math : cos, sin;
        import dmangos.world.creatures.creature : TempSpawnType;
        import dmangos.world.spells.casting : duration;
        import dmangos.world.spells.ids : ImplicitTarget;

        const entry = cast(uint) spell.miscValue[i];
        const ms = me.spells.modDuration(spell, duration(*spell, env.clientData, me.state.level));
        if (!entry || !ms || (possessedSummon && me.map.creatureAt(possessedSummon) !is null))
            return;
        auto at = me.state.position;
        at.x += 2 * cos(at.orientation);
        at.y += 2 * sin(at.orientation);
        if (spell.implicitTargetA[i] == ImplicitTarget.database)
            if (const destination = spell.id in env.worldData.spellTargets)
                if (destination.map == me.map.id)
                    at = destination.at;
        const lifetime = ms > 0 ? TempSpawnType.timedOrCorpse : TempSpawnType.corpse;
        auto creature = context.summonCreature(me.map, entry, at, lifetime, ms > 0 ? ms : 0, me.state.guid);
        if (creature is null)
            return;
        possessedSummon = creature.guid;
        me.pets.takeCharm(creature, spell, possess: true);
    }

    private ulong possessedSummon; // the creature of a `summonPossessedEffect`, while possessed

    /// The possession of a summoned creature ends (its spell's aura went, or it died): the creature goes.
    private void possessedSummonEnded(Aura aura)
    {
        if (!possessedSummon || !aura.spell.hasEffect(SpellEffect.summonPossessed))
            return;
        auto creature = cast(Creature) me.map.findObject(possessedSummon);
        possessedSummon = 0;
        if (creature !is null && me.pets.charmed is creature)
            me.pets.endCharm();
        if (creature !is null)
            me.map.removeObject(creature.guid);
    }
}
