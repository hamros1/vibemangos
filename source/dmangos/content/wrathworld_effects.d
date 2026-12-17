/// 3.3.5a's feasts, herbs, racks of lances and swords, proc auras and creatures' blows whose spells only name what they
/// do (`Spell.dbc`: a dummy, a script effect, an aura with nothing in it); the Ethereal Soul-Trader.
module dmangos.content.wrathworld_effects;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

static if (isWotlk)
{
    import core.time : seconds;
    import dmangos.content.northrend_questcasts : playerBehind;

    /// A feast, and what a helping of it is: food, drink, and what ten seconds of it leave (Well Fed).
    private struct Feast { uint spell; uint[3] helping; }

    private immutable Feast[] feasts = [
        { 57_337, [45_548, 57_073, 57_338] }, // Great Feast
        { 57_397, [45_548, 57_073, 57_398] }, // Fish Feast
        { 58_466, [45_548, 57_073, 58_467] }, // Gigantic Feast
        { 58_475, [45_548, 57_073, 58_477] }, // Small Feast
        { 66_477, [66_478, 66_041, 66_622] }, // Bountiful Feast
    ];

    @spell("spell_wrath_feast") @spellIds(57_337, 57_397, 58_466, 58_475, 66_477)
    struct FeastHelping
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            spell.consume();
            if (e.effect != 0 || !e.target.isPlayer)
                return;
            foreach (ref feast; feasts)
                if (feast.spell == spell.spellId)
                    foreach (part; feast.helping)
                        spell.castSpell(e.target, part, e.target);
        }
    }

    /// The Magic Eater's food: "If you spend at least 10 seconds eating you aren't real sure what will happen."
    @spell("spell_wrath_magic_eater_food") @spellIds(58_886)
    struct MagicEaterFood
    {
        private static immutable uint[6] outcomes = [
            58_891,                                // Wild Magic
            57_288, 57_139, 57_111, 57_286, 57_291 // Well Fed, five ways
        ];

        void on(ref SpellContext spell, const ref AuraTicked e)
        {
            if (e.effect != 1 || e.tick != 1)
                return;
            spell.consume();
            spell.castSpell(e.target, outcomes[spell.random(outcomes.length)], e.target);
        }
    }

    /// The Schools of Arcane Magic - Mastery: up to Archmage Vargoth's Retreat, and down again.
    @spell("spell_wrath_vargoths_retreat") @spellIds(59_317)
    struct VargothsRetreat
    {
        private enum uint retreat = 4637; // AreaTable.dbc
        private enum uint up = 59_314, down = 59_316;

        void on(ref SpellContext spell, const ref EffectHit e)
        {
            spell.consume();
            spell.castSpell(e.caster, spell.zoneAndAreaOf(e.caster)[1] == retreat ? down : up, e.caster);
        }
    }

    /// The Argent Tournament's lance racks: the Alliance's lance or the Horde's.
    @spell("spell_wrath_create_lance") @spellIds(63_845)
    struct CreateLance
    {
        private enum uint allianceLance = 63_914, hordeLance = 63_919;
        private enum uint allianceRaces = (1 << 1) | (1 << 3) | (1 << 4) | (1 << 7) | (1 << 11); // ChrRaces.dbc

        void on(ref SpellContext spell, const ref EffectHit e)
        {
            spell.consume();
            const alliance = (allianceRaces >> spell.raceOf(e.target)) & 1;
            spell.castSpell(e.target, alliance ? allianceLance : hordeLance, e.target);
        }
    }

    /// The foam sword rack: one of five swords, to one who has none.
    @spell("spell_wrath_foam_sword_rack") @spellIds(64_142)
    struct FoamSwordRack
    {
        private static immutable uint[5] swords = [45_061, 45_176, 45_177, 45_178, 45_179];

        void on(ref SpellContext spell, const ref EffectHit e)
        {
            spell.consume();
            foreach (sword; swords)
                if (spell.itemCount(e.target, sword))
                    return;
            spell.giveItem(e.target, swords[spell.random(swords.length)]);
        }
    }

    /// Blood Reserve (Enchant Weapon - Blood Draining): "Heals you if you are taken below 35% health", for each stack.
    @spell("spell_wrath_blood_reserve") @spellIds(64_568)
    struct BloodReserve
    {
        private enum uint heal = 64_569, percent = 35;

        void on(ref SpellContext spell, const ref AuraProcced e)
        {
            spell.refuse();
            if (e.effect != 0 || spell.health(e.target) * 100UL >= spell.maxHealth(e.target) * cast(ulong) percent)
                return;
            const amount = e.amount * cast(int) spell.auraStacks(e.target, spell.spellId);
            spell.removeAura(e.target, spell.spellId);
            spell.castCustom(e.target, heal, e.target, [amount, 0, 0]);
        }
    }

    /// Blade Warding: "deals $64442s1 damage the next time you successfully parry", for each stack, which all go.
    @spell("spell_wrath_blade_warding") @spellIds(64_440)
    struct BladeWarding
    {
        private enum uint strike = 64_442;
        private enum int struck = 600; // Spell.dbc, 64442's

        void on(ref SpellContext spell, const ref AuraProcced e)
        {
            if (e.effect != 1 || !e.by)
                return;
            spell.refuse();
            const stacks = cast(int) spell.auraStacks(e.target, spell.spellId);
            if (stacks == 0)
                return;
            spell.removeAura(e.target, spell.spellId);
            spell.castCustom(e.target, strike, e.by, [struck * stacks, 0, 0]);
        }
    }

    /// The Lightsworn Battlegear: "Divine Storm cooldown reset."
    @spell("spell_wrath_divine_storm_reset") @spellIds(70_769)
    struct DivineStormReset
    {
        private enum uint paladinFamily = 10;
        private enum ulong divineStorm = 0x2_0000UL << 32; // Spell.dbc, 53385's family flags

        void on(ref SpellContext spell, const ref EffectHit e)
        {
            spell.consume();
            spell.resetCooldownsOf(e.caster, paladinFamily, divineStorm);
        }
    }

    /// Wounds that bleed "until healed past" so much of one's health (by their tooltips).
    private struct Wound { uint aura, percent; }

    private immutable Wound[] wounds = [
        { 43_937, 90 }, { 58_517, 100 }, { 59_262, 100 }, // Grievous Wound
        { 62_331, 90 }, { 62_418, 90 },                  // Impale
        { 70_292, 100 }, { 71_316, 100 }, { 71_317, 100 } // Glacial Strike: "until fully healed"
    ];

    @spell("spell_wrath_bleeds_until_healed")
    @spellIds(43_937, 58_517, 59_262, 62_331, 62_418, 70_292, 71_316, 71_317)
    struct BleedsUntilHealed
    {
        void on(ref SpellContext spell, const ref AuraHeartbeat e)
        {
            foreach (ref wound; wounds)
                if (wound.aura == spell.spellId
                    && spell.health(e.target) * 100UL >= spell.maxHealth(e.target) * cast(ulong) wound.percent)
                    spell.removeAura(e.target, wound.aura);
        }
    }

    /// Creatures' Lifeblooms: "and more when effect finishes or is dispelled".
    private struct Bloom { uint aura, heal; }

    private immutable Bloom[] blooms = [
        { 52_551, 52_552 }, // Tur Ragepaw's
        { 53_608, 53_692 }, // a Cenarion Scout's
        { 57_762, 57_763 }, // a Twisted Visage's
        { 59_990, 61_489 }, // ditto, heroic
    ];

    @spell("spell_wrath_creature_lifebloom") @spellIds(52_551, 53_608, 57_762, 59_990)
    struct CreatureLifebloom
    {
        void on(ref SpellContext spell, const ref AuraEnded e)
        {
            foreach (ref bloom; blooms)
                if (bloom.aura == spell.spellId && spell.health(e.target) > 0)
                    spell.castSpell(e.target, bloom.heal, e.target);
        }
    }

    /// Blood on one's boots, from the animals of the Borean Tundra: what has run off lies there as a pool.
    @spell("spell_wrath_animal_blood") @spellIds(46_221)
    struct AnimalBlood
    {
        private enum uint bloodPool = 63_471;

        void on(ref SpellContext spell, const ref AuraEnded e)
        {
            if (e.effect == 0)
                spell.castSpell(e.target, bloodPool, e.target);
        }
    }

    /// Foam swords: "Three Bonks and they lose!"
    @spell("spell_wrath_bonked") @spellIds(62_991)
    struct Bonked
    {
        private enum uint defeat = 62_994, onGuard = 62_972, bonks = 3;

        void on(ref SpellContext spell, const ref EffectHit e)
        {
            spell.consume();
            if (spell.auraStacks(e.target, spell.spellId) < bonks)
                return;
            spell.castSpell(e.target, defeat, e.target);
            spell.removeAura(e.target, spell.spellId);
            spell.removeAura(e.target, onGuard);
        }
    }

    /// Mine Sweeper: ten of Wintergrasp's land mines in one go.
    @spell("spell_wrath_mine_sweeper") @spellIds(57_099)
    struct MineSweeper
    {
        private enum uint counts = 57_064, mines = 10;

        void on(ref SpellContext spell, const ref AuraStacked e)
        {
            if (e.stacks >= mines)
                spell.castSpell(e.target, counts, e.target);
        }
    }

    /// Lifeblood's last rank: flowers about the herbalist's feet.
    @spell("spell_wrath_lifeblood_flowers") @spellIds(55_428)
    struct LifebloodFlowers
    {
        private enum uint flowerPatch = 55_475;

        void on(ref SpellContext spell, const ref SpellCast e) { spell.castSpell(e.caster, flowerPatch, e.caster); }
    }

    /// The Argent Tournament's mounts: a challenge to another rider, the rider's own to make.
    @spell("spell_wrath_tournament_duel") @spellIds(62_863)
    struct TournamentDuel
    {
        private enum uint mountedDuel = 62_875, onTournamentMount = 63_034;

        void on(ref SpellContext spell, const ref EffectHit e)
        {
            spell.consume();
            const rider = playerBehind(spell, e.caster);
            const foe = e.target.isPlayer ? e.target : spell.passengerIn(e.target, 0);
            if (rider && foe.isPlayer && foe != rider && spell.hasAura(foe, onTournamentMount) && spell.vehicleOf(foe))
                spell.castSpell(rider, mountedDuel, foe);
        }
    }

    /// The trinkets that end a loss of control and Every Man for Himself hold back Will of the Forsaken for 45 seconds,
    /// and it them: each way a spell of its own.
    @spell("spell_wrath_shared_escape") @spellIds(willOfTheForsaken, 42_292, 59_752)
    struct SharedEscape
    {
        private enum uint holdsWill = 72_752, holdsTrinkets = 72_757;

        void on(ref SpellContext spell, const ref SpellCast e)
        {
            const holds = spell.spellId == willOfTheForsaken ? holdsTrinkets : holdsWill;
            spell.castSpell(e.caster, holds, e.caster, triggered: false);
        }
    }

    private enum uint willOfTheForsaken = 7744;

    /// The Ethereal Soul-Trader: from each of its owner's kills it draws the essence, and shares it as a credit.
    @creature("npc_wrath_ethereal_soul_trader")
    struct EtherealSoulTrader
    {
        private enum uint stealEssence = 50_101, etherealCredit = 38_186;
        private enum uint arrived = 27_295, moreEssence = 27_336, yourShare = 27_341;

        enum Step : ubyte { share }
        Schedule!Step steps;
        private uint shares;

        void on(ref CreatureContext me, const ref Spawned e) { me.sayText(arrived); }

        void on(ref CreatureContext me, const ref OwnerKilledUnit e)
        {
            ++shares;
            me.castSpell(stealEssence, e.victim, triggered: true);
            if (shares > 1)
                return;
            me.sayText(moreEssence);
            steps.after(Step.share, 3.seconds); // as Steal Essence lasts
        }

        void on(ref CreatureContext me, Step step)
        {
            const owner = me.ownerOf(me.self);
            me.sayText(yourShare);
            me.giveItem(owner, etherealCredit, shares);
            shares = 0;
        }
    }
}
