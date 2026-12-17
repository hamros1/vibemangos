/// Toys, gadgets and quest items whose spells say in their tooltips what their data does not do (Spell.dbc; the older
/// ones are of 1.12 and 2.4.3 too).
module dmangos.content.itemtoys;

import dmangos.clientversion : isTbc, isWotlk;
import dmangos.scripting;

/// The Electromagnetic Gigaflux Reactivator: charged to its end, its lightning goes.
@spell("spell_item_gigaflux_reactivator") @spellIds(11_826)
struct GigafluxReactivator
{
    enum uint forkedLightning = 11_828;

    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (e.expired && e.effect == 0 && e.target.isPlayer)
            it.castSpell(e.target, forkedLightning, e.target);
    }
}

static if (isTbc)
{
    /// The Expedition Flare: "calling for a Cenarion Expedition unit to come to your aid": a preserver or a scout.
    @spell("spell_item_expedition_flare") @spellIds(32_027)
    struct ExpeditionFlare
    {
        enum uint preserver = 32_029, scout = 32_030;

        void on(ref SpellContext it, const ref EffectHit e)
        {
            if (e.effect == 0)
                it.castSpell(e.caster, it.random(2) ? preserver : scout, e.caster);
        }
    }

    /// The Wrangling Rope: "Capture an aether ray once it is ready to be wrangled": the ray gives itself up (40917 has the
    /// hunter call the wrangled one) and goes.
    @spell("spell_item_wrangling_rope") @spellIds(40_856)
    struct WranglingRope
    {
        enum uint aetherRay = 22_181, wrangled = 40_917;

        void on(ref SpellContext it, const ref CastChecked e)
        {
            if (e.target.entry != aetherRay)
                it.refuse();
        }

        void on(ref SpellContext it, const ref AuraApplied e)
        {
            if (e.target.isPlayer || e.effect != 0)
                return;
            it.castSpell(e.target, wrangled, e.caster);
            it.despawn(e.target);
        }
    }

    /// The Converting Sentry Device: the remains of an Erratic Sentry go, its conversion counts (45009; 44999 makes the new one).
    @spell("spell_item_converting_sentry") @spellIds(44_997)
    struct ConvertingSentry
    {
        enum uint credit = 45_009;

        void on(ref SpellContext it, const ref EffectHit e) { captured(it, e, credit); }
    }

    /// The Raptor Capture: the raptor caught goes, and counts (42337).
    @spell("spell_item_raptor_capture") @spellIds(44_875)
    struct RaptorCapture
    {
        enum uint credit = 42_337;

        void on(ref SpellContext it, const ref EffectHit e) { captured(it, e, credit); }
    }

    private void captured(ref SpellContext it, const ref EffectHit e, uint credit)
    {
        if (e.effect != 0 || !e.target || e.target.isPlayer)
            return;
        it.consume();
        it.castSpell(e.caster, credit, e.caster);
        it.despawn(e.target);
    }

    /// The Horseman's laugh: "Let the Horseman laugh through you": those about hear it.
    @spell("spell_item_horseman_laugh") @spellIds(43_873)
    struct HorsemanLaugh
    {
        enum uint laugh = 11_965;
        enum float heard = 50;

        void on(ref SpellContext it, const ref AuraApplied e)
        {
            EntityRef[40] near;
            it.playSound(e.target, laugh);
            foreach (who; near[0 .. it.playersNear(e.target, heard, near[])])
                if (who != e.target)
                    it.playSound(who, laugh);
        }
    }
}

static if (isWotlk)
{
    /// The Rocket-Propelled Goblin Grenade: its missile (49769) at the one it tracks.
    @spell("spell_wrath_item_goblin_grenade") @spellIds(49_761)
    struct GoblinGrenade
    {
        void on(ref SpellContext it, const ref EffectHit e)
        {
            it.consume();
            if (e.effect == 0 && e.target)
                it.castSpell(e.caster, e.value, e.target);
        }
    }

    /// The Unusual Compass: "Point the compass!": its bearer turns, anywhere.
    @spell("spell_wrath_item_unusual_compass") @spellIds(64_385)
    struct UnusualCompass
    {
        enum uint degrees = 360;

        void on(ref SpellContext it, const ref EffectHit e)
        {
            it.consume();
            it.turn(e.caster, it.random(degrees) * 3.14159f / 180);
        }
    }

    /// Preserved Holly: "Your mount will be more festive": a reindeer, if he rides.
    @spell("spell_wrath_item_preserved_holly") @spellIds(62_061)
    struct PreservedHolly
    {
        enum uint reindeer = 25_860;

        void on(ref SpellContext it, const ref AuraApplied e)
        {
            if (it.mounted(e.target))
                it.castSpell(e.target, reindeer, e.target);
        }
    }

    /// The Pet Grooming Kit: "Groom your Non-Combat Pet to a glossy shine": a sparkle of three, every five seconds.
    @spell("spell_wrath_item_grooming_kit") @spellIds(55_592)
    struct GroomingKit
    {
        static immutable uint[3] sparkles = [55_731, 55_738, 55_739];

        void on(ref SpellContext it, const ref AuraTicked e)
        {
            it.castSpell(e.target, sparkles[it.random(cast(uint) sparkles.length)], e.target);
        }
    }

    /// The Monster Slayer's Kit: "Throw one of the many weapons in the Monster Slayer's Kit at the target."
    @spell("spell_wrath_item_monster_slayers_kit") @spellIds(54_092)
    struct MonsterSlayersKit
    {
        static immutable uint[4] weapons = [51_853, 54_063, 54_071, 54_086];

        void on(ref SpellContext it, const ref EffectHit e)
        {
            it.consume();
            if (e.target)
                it.castSpell(e.caster, weapons[it.random(cast(uint) weapons.length)], e.target);
        }
    }

    /// The Blood Oath of Drakuru's: its time over, the pact's own spell.
    @spell("spell_wrath_item_blood_oath") @spellIds(50_141)
    struct BloodOath
    {
        enum uint pact = 50_001;

        void on(ref SpellContext it, const ref AuraEnded e)
        {
            if (e.expired)
                it.castSpell(e.target, pact, e.target);
        }
    }

    /// The Oracle Ablutions: "Mana, Energy, Rage, or Runic Power Restored", a twentieth of the mana.
    @spell("spell_wrath_item_oracle_ablutions") @spellIds(59_789)
    struct OracleAblutions
    {
        enum uint runic = 59_812, mana = 59_813, rage = 59_814, energy = 59_815;
        enum uint bear = 5487, direBear = 9634, cat = 768;
        enum ubyte warrior = 1, rogue = 4, deathKnight = 6;
        enum share = 20;

        void on(ref SpellContext it, const ref EffectHit e)
        {
            it.consume();
            const who = it.classOf(e.target);
            if (who == deathKnight)
                it.castSpell(e.target, runic, e.target);
            else if (who == warrior || it.hasAura(e.target, bear) || it.hasAura(e.target, direBear))
                it.castSpell(e.target, rage, e.target);
            else if (who == rogue || it.hasAura(e.target, cat))
                it.castSpell(e.target, energy, e.target);
            else
                it.castCustom(e.target, mana, e.target, [it.maxPower(e.target, Power.mana) / share, 0, 0]);
        }
    }
}
