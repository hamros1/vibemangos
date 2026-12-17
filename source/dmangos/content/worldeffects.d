/**
 * Herbs, proc auras and creatures' blows whose spells only name what they do (`Spell.dbc`: a dummy, a script effect, an
 * aura with nothing in it), on every version that has them (`wrathworld_effects`: 3.3.5a's own).
 */
module dmangos.content.worldeffects;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

/// Outland's herbs, as they are picked: their pollen, one time in so many.
private struct Herb { uint spell; uint oneIn; uint first, last; }

private immutable Herb[] herbs = [
    { 28_698, 1, 28_694, 28_694 }, // Dreaming Glory
    { 28_702, 4, 28_703, 28_707 }, // Netherbloom: one of the five attributes
    { 28_720, 4, 28_721, 28_721 }, // Nightmare Vine
];

@spell("spell_shared_herb_pollen") @tbcSpellIds(28_698, 28_702, 28_720)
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

/// Auras that answer a spell's school (as Spell.dbc has the answers, by school: holy to arcane; none to holy from
/// Adaptive Warding, which only a Mage Armor gives).
private struct Warding { uint aura; uint[6] answers; bool needsMageArmor; }

private immutable Warding[] wardings = [
    { 27_539, [27_536, 27_533, 27_538, 27_534, 27_535, 27_540] },            // Obsidian Armor
    { 28_764, [0, 28_765, 28_768, 28_766, 28_769, 28_770], needsMageArmor: true }, // Adaptive Warding
];

@spell("spell_shared_school_warding") @spellIds(27_539, 28_764)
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
@spell("spell_shared_illidari_illusion") @tbcSpellIds(38_224)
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

@spell("spell_shared_breath_of_ills") @tbcSpellIds(36_677, 46_292)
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

@spell("spell_shared_creature_calls") @spellIds(27_695) @tbcSpellIds(32_348) @wrathSpellIds(49_960)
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
@spell("spell_shared_bone_minions") @spellIds(27_687)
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

@spell("spell_shared_aura_becomes") @spellIds(25_185, 26_077) @tbcSpellIds(35_201) @wrathSpellIds(69_131)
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

@spell("spell_shared_aura_overgrows") @tbcSpellIds(35_244) @wrathSpellIds(53_094)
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

/// A Haunted Servitor's curse: a ghost "periodically", each half a minute or minute and a half.
@spell("spell_shared_haunting_spirits") @spellIds(7057)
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
@spell("spell_shared_shadow_inferno") @tbcSpellIds(39_645)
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
@spell("spell_shared_geist_fixate") @tbcSpellIds(40_414)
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

@spell("spell_shared_aura_companion") @tbcSpellIds(40_623, 40_625, 40_626) @wrathSpellIds(49_078, 50_343, 48_750)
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

/// Moss Covered Feet: "likely to fall down when hit".
@spell("spell_shared_moss_covered_feet") @spellIds(6870) @tbcSpellIds(31_399)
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
@spell("spell_shared_nitrous_boost") @spellIds(27_746)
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
@spell("spell_shared_mark_of_malice") @tbcSpellIds(33_493)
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

/// What Witch Doctor Bom'bay's voodoo does: a brew, a ghost's look, growing, a launch, or one of three hexes.
@spell("spell_shared_voodoo") @spellIds(17_009)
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

/// Commander Sarannis's reinforcements: a mender behind her and three reservists, whose summons the client lacks.
@spell("spell_shared_sarannis_reinforcements") @tbcSpellIds(34_803)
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
@spell("spell_shared_halaa_fire_bomb") @tbcSpellIds(31_961)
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

/// The Tormented Officer's curse: "periodically reducing one of its skills by $7038s1", each for a minute. 3.3.5a's
/// data has its half minute between them; before that its aura is a dummy, heard at its bearer's heartbeats.
@spell("spell_forsaken_skill") @spellIds(7054)
struct ForsakenSkills
{
    private static immutable uint[] skills = [7038, 7039, 7040, 7041, 7042, 7043, 7044, 7045, 7046, 7047, 7048, 7049,
        7050, 7051, 7053];
    private enum uint oneIn = 6; // heartbeats, five seconds apart

    private static void forsake(ref SpellContext spell, EntityRef who)
    {
        spell.castSpell(who, skills[spell.random(cast(uint) skills.length)], who);
    }

    void on(ref SpellContext spell, const ref AuraTicked e) { forsake(spell, e.target); }

    void on(ref SpellContext spell, const ref AuraHeartbeat e)
    {
        if (!isWotlk && e.effect == 0 && spell.random(oneIn) == 0)
            forsake(spell, e.target);
    }
}

/// Curse of the Eye, Menethil's cursed sailors': the curse itself is another spell, a man's or a woman's by the
/// creature it turns its victim into ("Curse of the Eye (Male)", 7503, and "(Female)", 7504).
@spell("spell_shared_curse_of_the_eye") @spellIds(3360)
struct CurseOfTheEye
{
    private enum uint asMale = 10_651, asFemale = 10_653;
    private enum ubyte female = 1;

    void on(ref SpellContext spell, const ref EffectHit e)
    {
        spell.consume();
        if (e.target)
            spell.castSpell(e.caster, spell.genderOf(e.target) == female ? asFemale : asMale, e.target);
    }
}

/// A blow that knocks its victim down its attacker's threat list, by `percent`. `byScript`: its third effect, a script
/// effect, is what does it (Spell.dbc); the others' data does not say it. How much: CMaNGOS's and TrinityCore's, in no
/// data of the client.
private struct ThreatBlow { uint spell; ubyte percent; bool byScript; }

private immutable ThreatBlow[] threatBlows = [
    { 10_101, 100, byScript: true }, // Knock Away: Onyxia's and others'
    { 11_902, 100 },                 // Gahz'rilla Slam
    { 18_103, 100 },                 // Backhand
    { 22_920, 100 },                 // Arcane Blast
    { 30_013, 100 },                 // Disarm
    { 37_317, 100 },                 // Knockback
    { 19_633, 25, byScript: true },
    { 18_813, 25, byScript: true },
    { 25_778, 25, byScript: true },  // Void Reaver's
    { 31_389, 25, byScript: true },
    { 37_102, 25 },
    { 40_486, 25, byScript: true },  // Eject, Gurtogg Bloodboil's
    { 18_670, 50, byScript: true },  // Broodlord Lashlayer's, Vem's
    { 18_945, 50, byScript: true },
    { 20_686, 50, byScript: true },
    { 23_382, 50, byScript: true },
    { 30_121, 50, byScript: true },  // Forceful Howl
    { 32_077, 50, byScript: true },  // Boglord Bash
    { 32_959, 50, byScript: true },
    { 37_597, 50, byScript: true },  // Meat Slap
];

@spell("spell_shared_threat_blow")
@spellIds(10_101, 11_902, 18_103, 22_920, 19_633, 18_813, 25_778, 18_670, 18_945, 20_686, 23_382, 30_121)
@tbcSpellIds(30_013, 37_317, 31_389, 37_102, 40_486, 32_077, 32_959, 37_597)
struct ThreatBlows
{
    void on(ref SpellContext spell, const ref EffectHit e) { strike(spell, e.caster, e.target, byScript: true); }

    void on(ref SpellContext spell, const ref TargetChecked e)
    {
        if (e.effect == 0)
            strike(spell, e.caster, e.target, byScript: false);
    }

    private void strike(ref SpellContext spell, EntityRef by, EntityRef victim, bool byScript)
    {
        foreach (ref blow; threatBlows)
            if (blow.spell == spell.spellId && blow.byScript == byScript && by.isCreature && victim)
                spell.modifyThreat(by, victim, -cast(int) blow.percent);
    }
}

/// Warrior's Wrath (Battlegear of Wrath): "your next offensive ability to cost 5 less rage", by a spell of its own.
@spell("spell_shared_warriors_wrath") @spellIds(21_977)
struct WarriorsWrath
{
    private enum uint cheaper = 21_887;

    void on(ref SpellContext spell, const ref EffectHit e)
    {
        spell.consume();
        spell.castSpell(e.caster, cheaper, e.caster);
    }
}
