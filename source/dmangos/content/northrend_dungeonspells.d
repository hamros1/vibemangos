/// Spells of Northrend's dungeons and of Naxxramas that the client's data leaves to the server: the drakes of the
/// Oculus, and what trash and bosses do by their victims' health, marks, or time.
module dmangos.content.northrend_dungeonspells;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    private enum uint shockLance = 49_840, shockCharge = 49_836, stopTime = 49_838, temporalRift = 49_592;
    private enum uint touchTheNightmare = 50_341, dreamFunnel = 50_344;
    private enum uint evasiveManeuvers = 50_240, evasiveCharge = 50_241;
    private enum uint shadowBlast = 56_698, shadowBlastHeroic = 59_102;
    private enum uint woeStrike = 42_730, woeStrikeHeroic = 59_735, woe = 42_739, woeHeroic = 59_736;
    private enum uint shadowMark = 27_825, riderVolley = 27_831, riderVolley25 = 55_638;
    private enum uint cloud = 28_158, cloud25 = 54_362, cloudTick = 28_241, cloudTick25 = 54_363;
    private enum uint craze = 48_146, crazedAt = 48_147, fixate = 52_536, fixatedOn = 52_537;
    private enum uint cyanigosaPull = 58_694, spherePull = 54_164, drakosPull = 51_336;
    private enum uint summonPlayer = 21_150;
    private enum uint timeBomb = 51_121, timeBombHeroic = 59_376, detonation = 51_132;

    immutable SpellRule[] spellRules = [
        SpellRule(temporalRift, pulsesOnCreature: true), SpellRule(dreamFunnel, pulsesOnCreature: true),
        SpellRule(detonation, harmsFriendsAround: true),
        SpellRule(cloud, pulsesOnCreature: true), SpellRule(cloud25, pulsesOnCreature: true),
    ];

    /// The Amber Drake's Shock Lance "detonates all Shock Charges": each adds its amount, and they are gone. Stop Time
    /// "applies 5 Shock Charges" to each it freezes.
    @spell("spell_wrath_oculus_amber_drake") @spellIds(shockLance, stopTime)
    struct AmberDrake
    {
        enum uint chargeDamage = 6526; // 49836's first effect

        void on(ref SpellContext s, const ref EffectDamage e)
        {
            if (s.spellId != shockLance)
                return;
            const charges = s.auraStacks(e.target, shockCharge);
            s.setAmount(e.value + cast(int) (charges * chargeDamage));
            if (charges)
                s.removeAura(e.target, shockCharge);
        }

        void on(ref SpellContext s, const ref AuraApplied e)
        {
            if (s.spellId != stopTime || e.effect != 0)
                return;
            foreach (i; 0 .. 5)
                s.castSpell(e.caster, shockCharge, e.target);
        }
    }

    /// Temporal Rift: a Shock Charge for each 15,000 damage its victim takes while it is channelled. What the victim
    /// had a second ago, and the damage since the last charge, are kept on the aura.
    @spell("spell_wrath_oculus_temporal_rift") @spellIds(temporalRift)
    struct TemporalRift
    {
        enum float damagePerCharge = 15_000;

        void on(ref SpellContext s, const ref AuraApplied e)
        {
            if (e.effect == 0)
                s.setAuraLocation(e.target, temporalRift, Location(s.health(e.target), 0, 0, 0));
        }

        void on(ref SpellContext s, const ref AuraTicked e)
        {
            Location kept;
            if (!s.auraLocation(e.target, temporalRift, kept))
                return;
            const now = s.health(e.target);
            if (now < kept.x)
                kept.y += kept.x - now;
            for (; kept.y >= damagePerCharge; kept.y -= damagePerCharge)
                s.castSpell(e.caster, shockCharge, e.target);
            s.setAuraLocation(e.target, temporalRift, Location(now, kept.y, 0, 0));
        }
    }

    /// The Emerald Drake pays with its own health: 30% of all it has for Touch the Nightmare, and 5% each second for
    /// Dream Funnel, which heals its target by as much.
    @spell("spell_wrath_oculus_emerald_drake") @spellIds(touchTheNightmare, dreamFunnel)
    struct EmeraldDrake
    {
        void on(ref SpellContext s, const ref EffectDamage e)
        {
            if (s.spellId == touchTheNightmare && e.target == e.caster)
                s.setAmount(cast(int) (ulong(s.maxHealth(e.caster)) * 30 / 100));
        }

        void on(ref SpellContext s, const ref AuraTicked e)
        {
            if (s.spellId == dreamFunnel)
                s.setAmount(cast(int) (s.maxHealth(e.caster) / 20));
        }
    }

    /// The Ruby Drake's Evasive Maneuvers "requires Evasive Charges": each blow that comes takes one.
    @spell("spell_wrath_oculus_ruby_drake") @spellIds(evasiveManeuvers)
    struct RubyDrake
    {
        void on(ref SpellContext s, const ref AuraApplied e)
        {
            if (!s.auraStacks(e.target, evasiveCharge))
                s.removeAura(e.target, evasiveManeuvers);
        }

        void on(ref SpellContext s, const ref AuraProcced e)
        {
            if (e.effect != 2) // (its other two effects hear of the same blow)
                return;
            const charges = s.auraStacks(e.target, evasiveCharge);
            if (charges)
                s.setAuraStacks(e.target, evasiveCharge, charges - 1);
            if (charges <= 1)
                s.removeAura(e.target, evasiveManeuvers);
        }
    }

    /// The spell flingers of Ahn'kahet: "Shadow damage equal to $s1% of the target's maximum health".
    @spell("spell_wrath_ahnkahet_shadow_blast") @spellIds(shadowBlast, shadowBlastHeroic)
    struct ShadowBlast
    {
        void on(ref SpellContext s, const ref EffectDamage e)
        {
            const percent = s.spellId == shadowBlastHeroic ? 80 : 50;
            s.setAmount(cast(int) (ulong(s.maxHealth(e.target)) * percent / 100));
        }
    }

    /// Ingvar's Woe Strike: whoever heals its bearer is hurt for it.
    @spell("spell_wrath_ingvar_woe_strike") @spellIds(woeStrike, woeStrikeHeroic)
    struct WoeStrike
    {
        void on(ref SpellContext s, const ref AuraProcced e)
        {
            s.consume();
            if (e.by)
                s.castSpell(e.caster, s.spellId == woeStrikeHeroic ? woeHeroic : woe, e.by);
        }
    }

    /// Gothik's riders throw their volley only at those their deathknights' Shadow Mark is on.
    @spell("spell_wrath_gothik_rider_volley") @spellIds(riderVolley, riderVolley25)
    struct RiderVolley
    {
        void on(ref SpellContext s, const ref TargetChecked e)
        {
            if (!s.hasAura(e.target, shadowMark))
                s.exclude();
        }
    }

    /// Grobbulus's clouds "grow in area over $d": from two yards to twenty.
    @spell("spell_wrath_grobbulus_cloud") @spellIds(cloud, cloud25, cloudTick, cloudTick25)
    struct PoisonCloud
    {
        enum float widest = 20, share = 0.1f;

        /// The cloud's reach at this tick is kept on its aura, for the poison it casts.
        void on(ref SpellContext s, const ref AuraTicked e)
        {
            if (s.spellId != cloud && s.spellId != cloud25)
                return;
            const age = e.ticks ? cast(float) e.tick / e.ticks : 0;
            s.setAuraLocation(e.target, s.spellId, Location(widest * (share + (1 - share) * age), 0, 0, 0));
        }

        void on(ref SpellContext s, const ref TargetChecked e)
        {
            if (s.spellId != cloudTick && s.spellId != cloudTick25)
                return;
            Location reach;
            if (!s.auraLocation(e.caster, cloud, reach) && !s.auraLocation(e.caster, cloud25, reach))
                return;
            if (s.location(e.caster).distanceSq2d(s.location(e.target)) > reach.x * reach.x)
                s.exclude();
        }
    }

    /// The crazed furbolg of Utgarde Pinnacle goes for another of its enemies every five seconds; an Anub'ar
    /// Skirmisher keeps to the one it charged: the one struck taunts them.
    @spell("spell_wrath_forced_attention") @spellIds(craze, fixate)
    struct ForcedAttention
    {
        void on(ref SpellContext s, const ref TargetChecked e) { s.keepAtMost(1); }

        void on(ref SpellContext s, const ref EffectHit e)
        {
            s.consume();
            s.castSpell(e.target, s.spellId == craze ? crazedAt : fixatedOn, e.caster);
        }
    }

    /// "Summons all nearby enemy targets to the location of the caster": Cyanigosa, Xevozz' spheres and Drakos.
    @spell("spell_wrath_dungeon_pull") @spellIds(cyanigosaPull, spherePull, drakosPull)
    struct DungeonPull
    {
        void on(ref SpellContext s, const ref EffectHit e)
        {
            if (e.effect != 0 || !e.target.isPlayer)
                return;
            s.consume();
            s.castSpell(e.caster, summonPlayer, e.target);
        }
    }

    /// Urom's Time Bomb goes off after six seconds, for "the amount of health missing from the target" to those near.
    @spell("spell_wrath_urom_time_bomb") @spellIds(timeBomb, timeBombHeroic)
    struct TimeBomb
    {
        void on(ref SpellContext s, const ref AuraEnded e)
        {
            if (e.effect != 1 || !e.expired)
                return;
            const health = s.health(e.target), whole = s.maxHealth(e.target);
            if (health && health < whole)
                s.castCustom(e.target, detonation, e.target, [cast(int) (whole - health), 0, 0]);
        }
    }
}
