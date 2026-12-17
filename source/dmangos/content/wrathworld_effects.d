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

    /// Outland's herbs, as they are picked: their pollen, one time in so many.
    private struct Herb { uint spell; uint oneIn; uint first, last; }

    private immutable Herb[] herbs = [
        { 28_698, 1, 28_694, 28_694 }, // Dreaming Glory
        { 28_702, 4, 28_703, 28_707 }, // Netherbloom: one of the five attributes
        { 28_720, 4, 28_721, 28_721 }, // Nightmare Vine
    ];

    @spell("spell_wrath_herb_pollen") @spellIds(28_698, 28_702, 28_720)
    struct HerbPollen
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            spell.consume();
            foreach (ref herb; herbs)
                if (herb.spell == spell.spellId && spell.random(herb.oneIn) == 0)
                    give(spell, e.target, herb);
        }

        private void give(ref SpellContext spell, EntityRef who, const ref Herb herb)
        {
            if (herb.first != herb.last)
                foreach (pollen; herb.first .. herb.last + 1)
                    if (spell.hasAura(who, pollen))
                        return;
            spell.castSpell(who, herb.first + spell.random(herb.last - herb.first + 1), who);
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

    /// Auras that answer a spell's school (as Spell.dbc has the answers, by school: holy to arcane; none to holy from
    /// Adaptive Warding, which only a Mage Armor gives).
    private struct Warding { uint aura; uint[6] answers; bool needsMageArmor; }

    private immutable Warding[] wardings = [
        { 27_539, [27_536, 27_533, 27_538, 27_534, 27_535, 27_540] },            // Obsidian Armor
        { 28_764, [0, 28_765, 28_768, 28_766, 28_769, 28_770], needsMageArmor: true }, // Adaptive Warding
    ];

    @spell("spell_wrath_school_warding") @spellIds(27_539, 28_764)
    struct SchoolWarding
    {
        private static immutable uint[6] mageArmor = [6117, 22_782, 22_783, 27_125, 43_023, 43_024];

        void on(ref SpellContext spell, const ref AuraProcced e)
        {
            spell.refuse();
            foreach (ref ward; wardings)
                if (ward.aura == spell.spellId && (!ward.needsMageArmor || wearsMageArmor(spell, e.target)))
                    foreach (i, answer; ward.answers)
                        if (answer && (e.schoolMask & (2 << i)))
                        {
                            spell.consume();
                            spell.castSpell(e.target, answer, e.target);
                            return;
                        }
        }

        private bool wearsMageArmor(ref SpellContext spell, EntityRef who)
        {
            foreach (rank; mageArmor)
                if (spell.hasAura(who, rank))
                    return true;
            return false;
        }
    }

    /// Enchanted Illidari Tabard: a blood elf of Illidan's, as long as it is worn.
    @spell("spell_wrath_illidari_illusion") @spellIds(38_224)
    struct IllidariIllusion
    {
        private enum uint asMale = 38_225, asFemale = 38_227;
        private enum ubyte female = 1;

        void on(ref SpellContext spell, const ref AuraApplied e)
        {
            spell.castSpell(e.target, spell.genderOf(e.target) == female ? asFemale : asMale, e.target);
        }

        void on(ref SpellContext spell, const ref AuraEnded e)
        {
            spell.removeAura(e.target, asMale);
            spell.removeAura(e.target, asFemale);
        }
    }

    /// Chaos Breath and Cataclysm Breath: each breath three or four of their eight ills.
    private struct Breath { uint spell; uint first; uint ills; }

    private immutable Breath[] breaths = [
        { 36_677, 36_693, 3 }, // an Entropic Eye's
        { 46_292, 46_293, 4 }, // a Cataclysm Hound's
    ];

    @spell("spell_wrath_breath_of_ills") @spellIds(36_677, 46_292)
    struct BreathOfIlls
    {
        private enum kinds = 8; // ids in a row

        void on(ref SpellContext spell, const ref SpellFinished e)
        {
            foreach (ref breath; breaths)
                if (breath.spell == spell.spellId)
                {
                    uint[kinds] ills;
                    foreach (i, ref ill; ills)
                        ill = breath.first + cast(uint) i;
                    foreach (i; 0 .. breath.ills)
                    {
                        const pick = i + spell.random(kinds - i);
                        const ill = ills[pick];
                        ills[pick] = ills[i];
                        spell.castSpell(e.caster, ill, e.target);
                    }
                }
        }
    }

    /// Creatures' spells that are several summons, or one of several.
    private struct Calls { uint spell; uint[2][2] either; }

    private immutable Calls[] calls = [
        { 27_695, [[27_696, 27_697], [27_698, 27_699]] }, // Kormok's bone mages, before and behind or at his sides
        { 32_348, [[32_349, 32_353], [32_349, 32_353]] }, // an Ethereal Sorcerer's two arcane fiends
        { 49_960, [[49_958, 0], [49_959, 0]] },           // the Drakkari in a Darkweb Victim's cocoon
    ];

    @spell("spell_wrath_creature_calls") @spellIds(27_695, 32_348, 49_960)
    struct CreatureCalls
    {
        void on(ref SpellContext spell, const ref EffectHit e)
        {
            spell.consume();
            foreach (ref row; calls)
                if (row.spell == spell.spellId)
                    foreach (call; row.either[spell.random(2)])
                        if (call)
                            spell.castSpell(e.caster, call, e.caster);
        }
    }

    /// Kormok's bone minions: the four spells that call them are not in the client's data.
    @spell("spell_wrath_bone_minions") @spellIds(27_687)
    struct BoneMinions
    {
        private enum uint minion = 16_119, count = 4, stayMs = 600_000; // as a bone mage's

        void on(ref SpellContext spell, const ref EffectHit e)
        {
            spell.consume();
            foreach (_; 0 .. count)
                spell.summon(minion, Location.init, stayMs, spell.victimOf(e.caster));
        }
    }

    /// Auras that become another when their time is up; `byCaster`: cast by whoever put the first one on.
    private struct Becomes { uint aura, next; bool byCaster; }

    private immutable Becomes[] becoming = [
        { 35_201, 35_202 },                 // Paralytic Poison: Paralysis
        { 69_131, 69_133 },                 // Soul Sickness: Lethargy
        { 25_185, 25_187, byCaster: true }, // a Hive'Zara Wasp's Itch
        { 26_077, 26_078, byCaster: true }, // a Vekniss Wasp's
    ];

    @spell("spell_wrath_aura_becomes") @spellIds(35_201, 69_131, 25_185, 26_077)
    struct AuraBecomes
    {
        void on(ref SpellContext spell, const ref AuraEnded e)
        {
            if (!e.expired || e.effect != 0)
                return;
            foreach (ref row; becoming)
                if (row.aura == spell.spellId)
                    spell.castSpell(row.byCaster ? e.caster : e.target, row.next, e.target);
        }
    }

    /// Auras that turn into another at their most stacks.
    private struct Overgrown { uint aura, stacks, into; bool stays; }

    private immutable Overgrown[] overgrown = [
        { 35_244, 5, 35_247 },              // Choking Vines: the Choking Wound
        { 53_094, 3, 53_095, stays: true }, // Infected Worgen Bite: a worgen
    ];

    @spell("spell_wrath_aura_overgrows") @spellIds(35_244, 53_094)
    struct AuraOvergrows
    {
        void on(ref SpellContext spell, const ref AuraStacked e)
        {
            foreach (ref row; overgrown)
                if (row.aura == spell.spellId && e.stacks >= row.stacks)
                {
                    if (!row.stays)
                        spell.removeAura(e.target, row.aura);
                    spell.castSpell(e.target, row.into, e.target);
                }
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

    /// A Haunted Servitor's curse: a ghost "periodically", each half a minute or minute and a half.
    @spell("spell_wrath_haunting_spirits") @spellIds(7057)
    struct HauntingSpirits
    {
        private enum uint summonSpirit = 7067, oneIn = 12; // of its bearer's heartbeats, five seconds apart

        void on(ref SpellContext spell, const ref AuraHeartbeat e)
        {
            if (e.effect == 0 && spell.random(oneIn) == 0)
                spell.castSpell(e.target, summonSpirit, e.target);
        }
    }

    /// An Illidari Nightlord's inferno: each second hotter than the last.
    @spell("spell_wrath_shadow_inferno") @spellIds(39_645)
    struct ShadowInferno
    {
        private enum uint burns = 39_646;

        void on(ref SpellContext spell, const ref AuraTicked e)
        {
            if (e.effect == 0)
                spell.castCustom(e.caster, burns, e.caster, [e.amount * cast(int) e.tick, 0, 0]);
        }
    }

    /// A Frenzied Geist's Fixate: whom it fixates on holds it, for as long.
    @spell("spell_wrath_geist_fixate") @spellIds(40_414)
    struct GeistFixate
    {
        private enum uint fixated = 40_415;

        void on(ref SpellContext spell, const ref EffectHit e)
        {
            if (e.effect != 2)
                return;
            spell.consume();
            spell.castSpell(e.target, fixated, e.caster);
        }
    }

    /// Auras that bring another with them, and take it along as they go.
    private struct Companion { uint aura; ubyte effect; uint brings, takes; }

    private immutable Companion[] companions = [
        { 40_623, 0, 0, 40_624 },      // Apexis Vibrations, Emanations, Enlightenment: each a Swiftness
        { 40_625, 0, 0, 40_627 },      // (which each casts itself)
        { 40_626, 0, 0, 40_628 },
        { 49_078, 1, 0, 47_963 },      // Steam Tank Control, Wyrmrest Commander: Siege Tank Control (ditto)
        { 50_343, 1, 0, 47_963 },
        { 48_750, 0, 48_770, 48_770 }, // the Burning Depths necrolyte's image: Serinar's Vision
    ];

    @spell("spell_wrath_aura_companion") @spellIds(40_623, 40_625, 40_626, 49_078, 50_343, 48_750)
    struct AuraCompanion
    {
        void on(ref SpellContext spell, const ref AuraApplied e)
        {
            foreach (ref row; companions)
                if (row.aura == spell.spellId && row.effect == e.effect && row.brings)
                    spell.castSpell(e.target, row.brings, e.target);
        }

        void on(ref SpellContext spell, const ref AuraEnded e)
        {
            foreach (ref row; companions)
                if (row.aura == spell.spellId && row.effect == e.effect)
                    spell.removeAura(e.target, row.takes);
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

    /// Moss Covered Feet: "likely to fall down when hit".
    @spell("spell_wrath_moss_covered_feet") @spellIds(6870, 31_399)
    struct MossCoveredFeet
    {
        private enum uint fallDown = 6869;

        void on(ref SpellContext spell, const ref AuraProcced e)
        {
            spell.consume();
            spell.castSpell(e.target, fallDown, e.target);
        }
    }

    /// A steam tonk's Nitrous Boost: "10 mana per second", as long as it has them.
    @spell("spell_wrath_nitrous_boost") @spellIds(27_746)
    struct NitrousBoost
    {
        private enum int burns = 10;

        void on(ref SpellContext spell, const ref AuraTicked e)
        {
            const mana = spell.power(e.target, Power.mana);
            if (mana < burns)
                spell.removeAura(e.target, spell.spellId);
            else
                spell.setPower(e.target, Power.mana, mana - burns);
        }
    }

    /// Mark of Malice: the weapon's blow that takes the last of its five charges strikes with shadow too.
    @spell("spell_wrath_mark_of_malice") @spellIds(33_493)
    struct MarkOfMalice
    {
        private enum uint malice = 33_494;

        void on(ref SpellContext spell, const ref AuraProcced e)
        {
            spell.consume();
            if (e.charges == 1)
                spell.castSpell(e.target, malice, e.target);
        }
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

    /// What Witch Doctor Bom'bay's voodoo does: a brew, a ghost's look, growing, a launch, or one of three hexes.
    @spell("spell_wrath_voodoo") @spellIds(17_009)
    struct Voodoo
    {
        private static immutable uint[5] turns = [16_712, 16_713, 16_711, 16_716, 0];
        private static immutable uint[3] hexes = [16_707, 16_708, 16_709];

        void on(ref SpellContext spell, const ref EffectHit e)
        {
            spell.consume();
            const turn = turns[spell.random(turns.length)];
            spell.castSpell(e.caster, turn ? turn : hexes[spell.random(hexes.length)], e.target);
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

    /// Commander Sarannis's reinforcements: a mender behind her and three reservists, whose summons the client lacks.
    @spell("spell_wrath_sarannis_reinforcements") @spellIds(34_803)
    struct SarannisReinforcements
    {
        private enum uint mender = 20_083, reservist = 20_078, stayMs = 600_000;
        private enum float yards = 5;

        void on(ref SpellContext spell, const ref EffectHit e)
        {
            import std.math : cos, PI, PI_4, sin;

            static struct Place { uint entry; float angle; }
            static immutable Place[4] places = [{ mender, PI }, { reservist, 0 }, { reservist, PI_4 },
                { reservist, -PI_4 }];
            spell.consume();
            const here = spell.location(e.caster);
            const foe = spell.victimOf(e.caster);
            foreach (ref place; places)
            {
                const towards = here.orientation + place.angle;
                spell.summon(place.entry, Location(here.x + yards * cos(towards), here.y + yards * sin(towards), here.z,
                    here.orientation), stayMs, foe);
            }
        }
    }

    /// A fire bomb on Halaa: the blaze it leaves, and its flames.
    @spell("spell_wrath_halaa_fire_bomb") @spellIds(31_961)
    struct HalaaFireBomb
    {
        private static immutable uint[2] fires = [31_963, 34_658];

        void on(ref SpellContext spell, const ref EffectHit e)
        {
            spell.consume();
            foreach (fire; fires)
                spell.castSpell(e.target, fire, e.target);
        }
    }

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
