/**
 * Quests, holidays and toys of the old world and Outland whose spells only name what they do (`Spell.dbc`: a dummy, a
 * script effect, an aura with nothing in it). Every version compiles them. The native data supplies the effects,
 * and `tbcSpellIds` and `wrathSpellIds` mark the first version with each spell.
 */
module dmangos.content.worldquestspells;

import dmangos.clientversion : byVersion;
import dmangos.scripting;

/// The player behind `who`: itself, the driver of the vehicle it is, or its owner; nobody if it is no player's.
EntityRef playerBehind(ref SpellContext spell, EntityRef who)
{
    if (!who || who.isPlayer)
        return who;
    const driver = spell.passengerIn(who, 0);
    const master = driver.isPlayer ? driver : spell.ownerOf(who);
    return master.isPlayer ? master : EntityRef.init;
}

/// Testing the Antidote: the targeted Hulking Helboar becomes Dreadtusk, whose death gives quest credit.
@spell("spell_administer_antidote") @tbcSpellIds(34_665)
struct AdministerAntidote
{
    private enum uint helboar = 16_880, dreadtusk = 16_992;

    void on(ref SpellContext spell, const ref EffectHit e)
    {
        if (e.effect == 0 && e.target.entry == helboar)
            spell.changeEntry(e.target, dreadtusk);
    }
}

/**
 * Inoculate Nestlewood Owlkin (29528, the Inoculating Crystal): only at a Nestlewood Owlkin (16518); its three seconds
 * run out, it is an Inoculated Nestlewood Owlkin (16534), the player's credit for one, and it goes 15 seconds on.
 */
@spell("spell_inoculate_nestlewood_owlkin") @tbcSpellIds(29_528)
struct InoculateNestlewoodOwlkin
{
    enum uint owlkin = 16_518, inoculated = 16_534;

    void on(ref SpellContext it, const ref CastChecked e)
    {
        if (!e.target.isCreature || e.target.entry != owlkin)
            it.refuse();
    }

    void on(ref SpellContext it, const ref AuraTicked e)
    {
        if (e.effect != 0 || e.target.entry != owlkin || !it.changeEntry(e.target, inoculated))
            return;
        it.consume();
        if (e.caster.isPlayer)
            it.killCredit(e.caster, inoculated);
        it.despawn(e.target, 15_000);
    }
}

/**
 * Tag Murloc (30877, the Murloc Tagger's, Bloodmyst Isle): on a Blacksilt Scout (17326) its
 * tagger tags it (the dummy, 30875), and it is a Tagged Blacksilt Scout (17654); the tag run out, the tagged scout is
 * gone. "Catch and Release" (9629) counts the cast at a Blacksilt Scout in 2.4.3, at a tagged one in 3.3.5a: so it
 * turns after that credit in the one, before it in the other.
 */
@spell("spell_tag_murloc") @tbcSpellIds(30_877)
struct TagMurloc
{
    enum uint blacksiltScout = 17_326, taggedScout = 17_654, tagDummy = 30_875;

    void on(ref SpellContext it, const ref CastChecked e)
    {
        if (e.target.entry != blacksiltScout || it.hasAura(e.target, it.spellId))
            it.refuse();
    }

    void on(ref SpellContext it, const ref AuraApplied e)
    {
        if (e.effect == 0 && e.target.entry == blacksiltScout && e.caster)
            it.castSpell(e.caster, tagDummy, e.target);
    }

    /// Told once the cast has given its quest credit.
    void on(ref SpellContext it, const ref SpellLanded e)
    {
        if (byVersion!(0, 0, 1) == 0 && !e.missed && e.target.entry == blacksiltScout)
            it.changeEntry(e.target, taggedScout);
    }

    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (e.effect == 0 && e.target.entry == blacksiltScout) // (its guid's entry: the scout it was, tagged since)
            it.despawn(e.target);
    }
}

/// Tag Murloc's dummy (30875): the Blacksilt Scout it strikes is a Tagged Blacksilt Scout (17654) at once (3.3.5a).
@spell("spell_tag_murloc_dummy") @tbcSpellIds(30_875)
struct TagMurlocDummy
{
    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (byVersion!(0, 0, 1) != 0 && e.target.entry == TagMurloc.blacksiltScout)
            it.changeEntry(e.target, TagMurloc.taggedScout);
    }
}

/// The Cove Cannon in Theramore's harbour: its blast burns the gunner's mark.
@spell("spell_wrath_cove_cannon") @tbcSpellIds(42_578)
struct CoveCannon
{
    private enum uint cannonBlast = 42_576;

    void on(ref SpellContext spell, const ref EffectHit e)
    {
        spell.consume();
        spell.castCustom(e.target, cannonBlast, e.target, [e.value, 0, 0]);
    }
}

/// Spells that make their target cast another on itself: the amount is that spell. (The Emblazoned Runeblade's
/// sword takes the plain one with it, so the cast is no free one.)
@spell("spell_wrath_casts_amount_on_itself") @tbcSpellIds(44_876) @wrathSpellIds(51_770)
struct CastsAmountOnItself
{
    void on(ref SpellContext spell, const ref EffectHit e)
    {
        const who = e.target ? e.target : e.caster;
        if (e.effect != 0 || e.value <= 0)
            return;
        spell.consume();
        spell.castSpell(who, e.value, who, triggered: false);
    }
}

/// Survey Alcaz Island: the flight's aura stays on as long as the flight does.
@spell("spell_wrath_alcaz_survey") @tbcSpellIds(42_385)
struct AlcazSurvey
{
    private enum uint credit = 42_316;

    void on(ref SpellContext spell, const ref AuraEnded e) { spell.castSpell(e.target, credit, e.target); }
}

/// Recover the Cargo!: the wreckage holds a strongbox, or a murloc.
@spell("spell_wrath_salvage_wreckage") @tbcSpellIds(42_287)
struct SalvageWreckage
{
    private enum uint lockbox = 42_288, mirefin = 42_289;

    void on(ref SpellContext spell, const ref SpellCast e)
    {
        spell.castSpell(e.caster, spell.random(2) == 0 ? lockbox : mirefin, e.caster);
    }
}

/// The Eyes of Grillok: the eye goes into the player who holds it for three seconds.
@spell("spell_wrath_absorb_eye_of_grillok") @tbcSpellIds(38_554)
struct AbsorbEyeOfGrillok
{
    private enum uint eyeOfGrillok = 38_495;

    void on(ref SpellContext spell, const ref AuraTicked e)
    {
        if (!e.target.isCreature || spell.hasAura(e.caster, eyeOfGrillok))
            return;
        spell.castSpell(e.caster, eyeOfGrillok, e.caster); // (the eye, gone, could not have it tick)
        spell.despawn(e.target);
    }
}

/// The eye held: every five seconds it looks for the place it must be brought to.
@spell("spell_wrath_eye_of_grillok") @tbcSpellIds(38_495)
struct EyeOfGrillok
{
    private enum uint creditMarker = 22_177, credit = 38_530, eyesOfGrillok = 10_813;
    private enum float reach = 10;

    void on(ref SpellContext spell, const ref AuraTicked e)
    {
        spell.consume();
        EntityRef[1] marker;
        if (spell.questStatus(e.target, eyesOfGrillok) != QuestProgress.incomplete
            || spell.creaturesNearby(e.target, creditMarker, reach, marker[]) == 0)
            return;
        spell.castSpell(e.target, credit, marker[0]); // (the quest counts the cast)
        spell.removeAura(e.target, spell.spellId);
    }
}

/// The Sunfury's three control units: each has an Arcano-Scorp of its own to drive.
@spell("spell_wrath_arcano_scorp_control") @tbcSpellIds(37_867, 37_892, 37_894)
struct ArcanoScorpControl
{
    void on(ref SpellContext spell, const ref EffectHit e)
    {
        spell.consume();
        spell.castSpell(e.target, spell.spellId + 1, e.target); // (37868, 37893, 37895)
    }
}

/// What a fumper may bring up.
private enum : uint { sandGnome = 22_483, matureBoneSifter = 22_482, haiShulud = 22_038 }
private enum uint fumpedStayMs = 120_000; // as Summon Hai'Shulud's (39248)

private void surfaces(ref SpellContext spell, EntityRef player, uint entry)
{
    spell.summon(entry, spell.location(player), fumpedStayMs, player);
}

/// Fumping: the thumping done, a sand gnome or a bone sifter comes up.
@spell("spell_wrath_fumping") @tbcSpellIds(39_238)
struct Fumping
{
    void on(ref SpellContext spell, const ref AuraEnded e)
    {
        if (e.expired)
            surfaces(spell, e.target, spell.random(2) == 0 ? sandGnome : matureBoneSifter);
    }
}

/// The Big Bone Worm: ditto at a dead clefthoof, which may bring up Hai'shulud; the carcass is gone.
@spell("spell_wrath_fumping_for_hai_shulud") @tbcSpellIds(39_246)
struct FumpingForHaiShulud
{
    private static immutable uint[3] comes = [sandGnome, matureBoneSifter, haiShulud];
    private enum uint clefthoof = 22_105;

    void on(ref SpellContext spell, const ref EffectHit e)
    {
        if (e.target.entry == clefthoof)
            spell.despawn(e.target);
    }

    void on(ref SpellContext spell, const ref AuraEnded e)
    {
        if (e.expired)
            surfaces(spell, e.target, comes[spell.random(comes.length)]);
    }
}

/// Socrethar's Stone: from the Invasion Point to Socrethar's Seat, and back.
@spell("spell_wrath_socrethars_stone") @tbcSpellIds(35_745)
struct SocretharsStone
{
    private enum uint invasionPoint = 3900, socretharsSeat = 3742; // AreaTable.dbc
    private enum uint portalToSeat = 35_743, portalBack = 35_744;

    void on(ref SpellContext spell, const ref EffectHit e)
    {
        spell.consume();
        const area = spell.zoneAndAreaOf(e.caster)[1];
        if (area == invasionPoint)
            spell.castSpell(e.caster, portalToSeat, e.caster);
        else if (area == socretharsSeat)
            spell.castSpell(e.caster, portalBack, e.caster);
    }
}

/// Teleport This!: the forgelord's charge goes off at a teleporter; its driver's work.
@spell("spell_wrath_detonate_teleporter") @tbcSpellIds(38_920)
struct DetonateTeleporter
{
    private static immutable uint[3] teleporters = [22_348, 22_350, 22_351]; // west, central, east

    void on(ref SpellContext spell, const ref EffectHit e)
    {
        if (e.effect != 2)
            return;
        spell.consume();
        foreach (entry; teleporters)
            if (e.target.entry == entry)
                if (const player = playerBehind(spell, e.caster))
                    spell.killCredit(player, entry);
    }
}

/// Badlands Reagent Run II: the guardian's power drawn off, the empty vessel is a full one.
@spell("spell_wrath_thaumaturgy_channel") @spellIds(9712)
struct ThaumaturgyChannel
{
    private enum uint fillsVessel = 21_029;

    void on(ref SpellContext spell, const ref AuraTicked e)
    {
        spell.interrupt(e.caster); // (its last tick: the channel is over)
        spell.castSpell(e.caster, fillsVessel, e.caster, triggered: false);
    }
}

/// Gordunni Cobalt: what the shovel uncovers, the ore or an old pile of rubbish.
@spell("spell_wrath_gordunni_trap") @spellIds(19_395)
struct GordunniTrap
{
    private enum uint cobaltMound = 144_064, cobaltShimmer = 177_683, junkMound = 177_681, staySeconds = 120;

    void on(ref SpellContext spell, const ref EffectHit e)
    {
        spell.consume();
        const at = spell.location(e.target);
        if (spell.random(2) != 0)
            return cast(void) spell.placeTrap(junkMound, at, staySeconds);
        spell.placeTrap(cobaltMound, at, staySeconds);
        spell.placeTrap(cobaltShimmer, at, staySeconds);
    }
}

/// Vision Guide: in flight the player is the guide, a spirit of fire.
@spell("spell_wrath_vision_guide") @tbcSpellIds(36_587)
struct VisionGuide
{
    private enum uint asGuide = 36_573;

    void on(ref SpellContext spell, const ref AuraApplied e) { spell.castSpell(e.target, asGuide, e.target); }
}

/// Cleansing Flames: the flame of the city whose bonfire it is ("A Thief's Reward" asks for all of them).
@spell("spell_wrath_cleansing_flames")
@spellIds(29_126, 29_135, 29_136, 29_137, 29_138, 29_139) @tbcSpellIds(46_671, 46_672)
struct CleansingFlames
{
    // Darnassus, Ironforge, Orgrimmar, Stormwind, Thunder Bluff, the Undercity, the Exodar, Silvermoon
    private static immutable uint[2][8] flames = [[29_126, 29_099], [29_135, 29_102], [29_136, 29_130],
        [29_137, 29_101], [29_138, 29_132], [29_139, 29_133], [46_671, 46_690], [46_672, 46_689]];

    void on(ref SpellContext it, const ref EffectHit e)
    {
        if (e.effect != 0)
            return;
        it.consume();
        if (e.target.isPlayer)
            foreach (ref flame; flames)
                if (flame[0] == it.spellId)
                    it.castSpell(e.target, flame[1], e.target);
    }
}

/// Romantic Picnic: those at the basket eat and drink until they move; two of them together, hearts.
@spell("spell_wrath_romantic_picnic") @tbcSpellIds(45_102)
struct RomanticPicnic
{
    enum uint meal = 45_103, basketCheck = 45_119, eats = 45_120, drinks = 45_121, together = 45_123;
    enum float beside = 11; // (twice TrinityCore's interaction distance)

    void on(ref SpellContext it, const ref AuraApplied e)
    {
        if (e.effect != 0 || !e.target.isPlayer)
            return;
        it.castSpell(e.target, meal, e.target);
    }

    void on(ref SpellContext it, const ref AuraTicked e)
    {
        it.castSpell(e.target, basketCheck, e.target);
        it.castSpell(e.target, it.random(2) ? eats : drinks, e.target);
        EntityRef[20] guests;
        foreach (guest; guests[0 .. it.playersNear(e.target, beside, guests[])])
            if (guest != e.target && it.hasAura(guest, it.spellId))
            {
                it.castSpell(guest, together, guest);
                it.castSpell(e.target, together, e.target);
                return;
            }
        it.removeAura(e.target, together);
    }

    void on(ref SpellContext it, const ref AuraEnded e) { it.removeAura(e.target, together); }
}

unittest
{
    import dmangos.clientversion : isTbc, isWotlk;
    import dmangos.scripting.registry : ScriptRuntime;

    auto scripts = ScriptRuntime.of!(dmangos.content.worldquestspells)();
    assert(scripts.spellScriptById(9712) == "spell_wrath_thaumaturgy_channel", "every version's");
    assert((scripts.spellScriptById(42_385) == "spell_wrath_alcaz_survey") == isTbc, "from 2.4.3 on");
    assert((scripts.spellScriptById(51_770) !is null) == isWotlk, "3.3.5a's alone");
}
