/**
 * Procs of a creature's auras: what a player's proc engine (`dmangos.world.spells.procs`) does for its auras, for a
 * creature's, mixed into `dmangos.world.creatures.ai.CreatureAI`. A creature's swing or spell that hit (or
 * missed) is a set of `ProcFlag`s and a `ProcHit`; each of its Proc Trigger Spell auras that the flags (its
 * `spell_proc_event` row's, else its spell's) and the
 * hit kinds allow rolls its chance, changed by its owner's talents (`SPELLMOD_CHANCE_OF_SUCCESS`: Frenzy on the
 * hunter pet's "Chance to proc frenzy"), and casts its spell at the unit it struck (or at itself, as that spell's
 * targets say: Frenzy Effect). A proc uses a charge (Intimidation's one), and an aura out of them goes. What a proc
 * casts sets off no procs.
 *
 * Every creature's auras proc so: a pet's, and the world's creatures' (a mob's Thrash, whose extra swings a creature's
 * cast does now: `dmangos.world.spells.effects`). A player's proc engine (`dmangos.world.spells.procs`) keeps its class rules,
 * cooldowns and weapon checks of its own: one engine for both is still to come (docs/SPELLS.md, step 6).
 */
module dmangos.world.creatures.procs;

/// See the module documentation.
mixin template CreatureProcs()
{
    import dmangos.world.creatures.lore : CreatureLore;
    import dmangos.clientversion : isWotlk;
    import dmangos.world.spells.procs : effectProcsOn, procEventMatches, ProcEx, ProcHit;

    private bool inCreatureProc; // casting what its procs cast

    /// `flags` happened with `other` (the unit it struck), as `hit` says: its auras that proc on it do.
    package(dmangos.world) void procAuras(uint flags, UnitRef other, const ProcHit hit)
    {
        import std.algorithm.searching : canFind;
        import std.random : uniform01;
        import dmangos.world.spells.auras : Aura;
        import dmangos.world.core.context : WorldContext;
        import dmangos.world.spells.ids : ImplicitTarget;
        import dmangos.world.spells.modifiers : SpellModOp;

        if (inCreatureProc || !me.alive || world_ is null)
            return;
        static if (isWotlk)
            if (hit.damage || hit.spell !is null)
                masterGains(flags, hit);
        if (me.auras.list.length == 0)
            return;
        auto context = lore;
        if (context is null)
            return;
        inCreatureProc = true;
        scope (exit)
            inCreatureProc = false;
        auto owner = petModOwner();
        static struct ProcCast
        {
            const(SpellInfo)* spell;
            ulong target;
        }

        ProcCast[] casts;
        Aura[] spent;
        foreach (aura; me.auras.list)
        {
            if (!aura.has(AuraType.procTriggerSpell))
                continue;
            const event = context.worldData.spells.procEvent(aura.spell.id);
            const auraFlags = event !is null && event.procFlags ? event.procFlags : aura.spell.casting.procFlags;
            if (!procEventMatches(auraFlags, event, flags, hit))
                continue;
            if (hit.spell !is null && hit.spell.id == aura.spell.id)
                continue;
            ubyte effects;
            foreach (i; 0 .. 3)
                if ((aura.effects & (1 << i)) && aura.type(i) == AuraType.procTriggerSpell
                        && effectProcsOn(aura.spell, i, event, hit))
                    effects |= 1 << i;
            if (!effects || (isWotlk && owner !is null // (Demonic Pact, ...: dmangos.world.spells.wotlkclassrules)
                    && owner.classRules.petAuraProc(aura, hit)))
                continue;
            float chance = event !is null && event.customChance ? event.customChance : aura.spell.casting.procChance;
            if (owner !is null)
                chance = owner.petAuras.spellMod(SpellModOp.chanceOfSuccess, aura.spell, chance, me);
            // (no roll for none or a certainty: a hunter pet without Frenzy rolls nothing at its crits)
            if (chance <= 0 || (chance < 100 && uniform01(world_.random) * 100 >= chance))
                continue;
            foreach (i; 0 .. 3)
                if (effects & (1 << i))
                    if (const trigger = lore.spellInfo(aura.spell.triggerSpell[i]))
                        casts ~= ProcCast(trigger, other ? other.combatGuid : me.guid);
            if (aura.charges && --aura.charges == 0)
                spent ~= aura;
            me.auras.showCharges(aura, me.values);
        }
        foreach (aura; spent)
            if (me.auras.list.canFind!(a => a is aura))
                me.loseAura(aura);
        foreach (c; casts)
            if (me.alive)
            {
                import std.range : iota;
                import std.algorithm.searching : all;

                const self = iota(c.spell.effect.length).all!(i => !c.spell.effect[i]
                    || (c.spell.implicitTargetA[i] == ImplicitTarget.caster
                        && c.spell.casting.implicitTargetB[i] == ImplicitTarget.none));
                castSpell(c.spell, self ? me.guid : c.target, castTriggered);
            }
        if (spent.length || casts.length)
            world_.flushCreature(me);
    }

    static if (isWotlk)
    /**
     * What a player's creature's blow gives beside its damage: the Spirit Wolves' "attacks heal them and their master for
     * $58877s1% of damage done" (Spirit Hunt, 58879), the Bloodworms' "siphon blood from the target, converting it into
     * health for its master" (Health Leech, 50454; how much no data says: one and a half times the damage, as the
     * cores have it). A pet's special attack spends one of its hunter's Cobra Strikes.
     */
    private void masterGains(uint flags, const ref ProcHit hit)
    {
        import dmangos.world.spells.aurahandlers : ProcFlag;
        import dmangos.world.spells.classspells : CustomValues, ofFamily, SpellFamily;
        import dmangos.world.spells.wotlkclassprocs : spendCobraStrike;

        enum uint spiritWolf = 29_264, bloodworm = 28_017, spiritHunt = 58_877, huntHeal = 58_879, leechHeal = 50_454;
        enum ulong petSpecial = 0x1000_0000_0000_0000;
        if (hit.spell !is null)
        {
            if (me.petOwner && ofFamily(hit.spell, SpellFamily.hunter, petSpecial))
                if (auto hunter = petModOwner())
                    spendCobraStrike(hunter);
            return;
        }
        const entry = me.template_.entry;
        if (!(flags & ProcFlag.dealMeleeSwing) || !hit.damage || (entry != spiritWolf && entry != bloodworm)
                || !me.meleeController || lore is null)
            return;
        inCreatureProc = true;
        scope (exit)
            inCreatureProc = false;
        const hunt = lore.spellInfo(spiritHunt), heal = lore.spellInfo(entry == spiritWolf ? huntHeal : leechHeal);
        if (heal is null)
            return;
        const percent = entry == spiritWolf && hunt !is null ? hunt.simpleValue(0) : 150;
        const amount = CustomValues.first(cast(int)(cast(long) hit.damage * percent / 100));
        castSpell(heal, me.meleeController, castTriggered, amount);
        if (entry == spiritWolf)
            castSpell(heal, me.guid, castTriggered, amount);
    }

    /**
     * A blow of `by` struck it, `flags` the ways it was struck (`ProcFlag`'s taken ones): each of its auras whose spell
     * has a script and procs so (its `spell_proc_event` row's flags, else its spell's) rolls its chance, and its script
     * hears `AuraProcced` (an illusion's Illusion Passive: struck, it fades).
     */
    package(dmangos.world) void struckProcs(UnitRef by, uint flags)
    {
        import std.random : uniform01;
        import dmangos.scripting.api : AuraProcced, EntityRef;
        import dmangos.world.spells.auras : Aura;

        if (!flags || lore is null || world_ is null || !me.alive || me.auras.list.length == 0)
            return;
        Aura[] procced;
        foreach (aura; me.auras.list)
        {
            if (!lore.spellScript(aura.spell.id))
                continue;
            const event = lore.worldData.spells.procEvent(aura.spell.id);
            const auraFlags = event !is null && event.procFlags ? event.procFlags : aura.spell.casting.procFlags;
            const chance = event !is null && event.customChance ? event.customChance : aura.spell.casting.procChance;
            if ((auraFlags & flags) && chance > 0 && (chance >= 100 || uniform01(world_.random) * 100 < chance))
                procced ~= aura;
        }
        foreach (aura; procced)
            spellScriptEvent(aura.spell, AuraProcced(EntityRef(aura.caster), EntityRef(me.guid),
                EntityRef(by ? by.combatGuid : 0), charges: aura.charges));
    }

    /// Whether effect `i` of its cast of `spell` fails its chance `percent` (`SpellRule.effectChances`): if so, the
    /// spell's script hears `EffectFailed` (Goblin Jumper Cables).
    private bool effectFails(const(SpellInfo)* spell, size_t i, ubyte percent)
    {
        import dmangos.scripting.api : EffectFailed, EntityRef;
        import dmangos.world.spells.effects : rollEffectChance;

        if (world_ is null || rollEffectChance(world_.random, percent))
            return false;
        spellScriptEvent(spell, EffectFailed(EntityRef(me.guid), cast(ubyte) i));
        return true;
    }

    private bool sendCreatureTargetSpell(CreatureLore context,
        const(SpellInfo)* spell, UnitRef other, bool triggered, bool auraAbsent, int areaEffect = -1,
        imported!"dmangos.world.objects.movement".Position center = imported!"dmangos.world.objects.movement".Position.init,
        float areaRadius = 0, bool namedCreature = false, ulong channelSequence = 0)
    {
        import std.algorithm.comparison : max;
        import dmangos.cluster.protocol : AreaDamage;
        import dmangos.world.spells.caster : Caster;
        import dmangos.world.combat : Fighter;
        import dmangos.world.spells.auraapplication : auraCast;
        import dmangos.world.spells.casting : range;
        import dmangos.world.spells.damage : crystalPrison, isCreatureTargetEffect, isTargetedProcEffect, remoteTargetAuraEffects,
            namedVisualLifetimeMs, permanentNamedCreatureVisual, rollHealing, spellDamageBonus;
        import dmangos.world.spells.ids : AuraType, SpellEffect;
        import dmangos.world.spells.modifiers : SpellModOp;

        if (context.cluster.sendAreaDamage is null)
            return false;
        auto source = Caster.of(me, other.map, context);
        const at = me.position;
        bool sent;
        foreach (i, effect; spell.effect)
        {
            if (areaEffect >= 0 ? i != areaEffect
                : triggered ? !isTargetedProcEffect(*spell, i) : !isCreatureTargetEffect(*spell, i))
                continue;
            const within = range(*spell, context.clientData)[1];
            const origin = areaEffect >= 0 ? center : at;
            auto hit = AreaDamage(channelToken: channelSequence, caster: me.guid, target: other.combatGuid,
                spell: spell.id, effect: cast(ubyte) i, map: other.map.id, instance: other.map.instanceId,
                x: origin.x, y: origin.y, z: origin.z, facing: at.orientation,
                radius: areaEffect >= 0 ? areaRadius : within > 0 ? within : context.settings.visibilityDistance,
                casterLevel: source.level, hitBonus: source.hitBonus(spell), triggered: triggered,
                creatureCast: !triggered, auraAbsent: auraAbsent, creatureArea: areaEffect >= 0 && !namedCreature,
                namedCreature: namedCreature, channelled: channelSequence != 0);
            const mask = effect == SpellEffect.applyAura || (namedCreature && effect == SpellEffect.schoolDamage)
                ? remoteTargetAuraEffects(*spell, i) : 0;
            if (mask)
            {
                const aura = auraCast(source, spell, mask);
                hit.auraMs = channelSequence && permanentNamedCreatureVisual(spell.id) ? namedVisualLifetimeMs : aura.ms;
                hit.auraValues = aura.values;
            }
            if (channelSequence && spell.id == crystalPrison)
                hit.amount = source.effectAmount(spell, 0);
            if (effect == SpellEffect.heal)
            {
                const value = source.spellMod(SpellModOp.damage, spell, source.effectAmount(spell, i));
                if (value > 0)
                    hit.amount = rollHealing(source, spell, value, hit.critical);
            }
            else if (effect == SpellEffect.schoolDamage)
            {
                const school = spell.casting.school;
                const value = max(0, source.effectAmount(spell, i)) + spellDamageBonus(source, spell, school);
                const neutral = Fighter.init;
                hit.amount = source.damageFactors(source.spellMod(SpellModOp.damage, spell, value), school, neutral);
                hit.critChance = source.spellCritChance(spell);
                hit.critBonusFactor = source.spellMod(SpellModOp.critDamageBonus, spell, 1.0f);
                hit.resistanceModifier = source.auras.totalByMiscMask(AuraType.modTargetResistance, 1 << school);
            }
            sent |= context.remoteSpells.sendReplicaSpell(other.map, other.replica.owner, spell, hit);
        }
        return sent;
    }
}
