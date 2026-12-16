/**
 * The Midsummer Fire Festival (2.4.3, 3.3.5a): the bonfires of every zone and the capitals' flames, the torch tossing
 * targets ("Torch Tossing", "More Torch Tossing"), and the ribbon poles.
 *
 * Facts from CMaNGOS-tbc's `midsummer_festival.cpp` (its art kit, its timer), the world DB (the bonfires' and flames'
 * script, the quests they finish: only "Desecrate this Fire!") and 2.4.3's Spell.dbc (each spell cast below is
 * there).
 * - A bonfire put in the world shows its fire (art kit 121).
 * - A player rewarded for desecrating it stamps it out (Stamp Out Bonfire, and its art kit's spell).
 * - The torch tossing target controller picks a new target every three seconds (Torch Target Picker).
 * Not done: the bonfire's bunnies (Summon Midsummer Bonfire Bunnies, a game object's own cast this engine has not);
 * the bonfires' state for their zones (CMaNGOS-tbc's world state, which no line of its scripts reads back); the art
 * kits' own scripts (`spell_bonfire_artkit`). The torch spells are 3.3.5a's `dmangos.content.holidays_torches`.
 */
module dmangos.content.midsummer;

import dmangos.clientversion : isWotlk;
import dmangos.scripting;

/// A Midsummer bonfire (or a capital's flame): lit when it comes into the world, stamped out by those who
/// desecrate it.
@gameObject("go_midsummer_bonfire")
struct MidsummerBonfire
{
    void on(ref GameObjectContext it, const ref Spawned e) { it.artKit(121); }

    void on(ref GameObjectContext it, const ref QuestRewarded e)
    {
        it.castSpell(e.player, 45_437, e.player, triggered: false); // Stamp Out Bonfire
        it.castSpell(e.player, 46_903, e.player, triggered: false); // Stamp Out Bonfire (Art Kit)
    }
}

/// The torch tossing target controller: a new target every three seconds.
@creature("npc_torch_tossing_bunny_controller")
struct TorchTossingController
{
    // own timers: out of any fight, all the time it is here.
    enum Step : ubyte { pick }
    Schedule!Step steps;

    void on(ref CreatureContext me, const ref Spawned e) { steps.every(Step.pick, 3.seconds); }

    void on(ref CreatureContext me, Step step) { me.castSelf(45_907); } // Torch Target Picker
}

// ---------------------------------------------------------------------------
// The Midsummer Fire Festival's ribbon poles
// ---------------------------------------------------------------------------

/// The channels of a ribbon pole's dancers (Test Ribbon Pole Channel, three alike).
private immutable uint[3] ribbonChannels = [29_705, 29_726, 29_727];

/**
 * Test Ribbon Pole Channel (29705, 29726, 29727): a dancer at the pole dances (its periodic visual, 45406, while it
 * lasts), and each tick of it gives the Ribbon Dance (29175) if the dancer has it not.
 */
@spell("spell_test_ribbon_pole_channel") @spellIds(29_705, 29_726, 29_727)
struct TestRibbonPoleChannel
{
    enum uint periodicVisual = 45_406, ribbonDance = 29_175;

    void on(ref SpellContext it, const ref AuraApplied e)
    {
        if (e.effect == 1)
            it.castSpell(e.target, periodicVisual, e.target);
    }

    void on(ref SpellContext it, const ref AuraEnded e)
    {
        if (e.effect == 1)
            it.removeAura(e.target, periodicVisual);
    }

    void on(ref SpellContext it, const ref AuraTickEnded e)
    {
        if (e.effect == 1 && !it.hasAura(e.target, ribbonDance))
            it.castSpell(e.target, ribbonDance, e.target);
    }
}

/**
 * Ribbon Pole Dancer Check Aura (45390, the pole's own): each tick the pole looks for its dancers (Ribbon Pole Dancer
 * Check, 45405); with one dancing within its 50 yards, a show of one of four at random: a ring of flowers (46971), a
 * big flame dancer (46827), a fire spiral (45422), fireworks (46830).
 */
@spell("spell_ribbon_pole_dancer_check_aura") @spellIds(45_390)
struct RibbonPoleDancerCheckAura
{
    enum uint dancerCheck = 45_405;
    static immutable uint[4] shows = [46_971, 46_827, 45_422, 46_830];

    void on(ref SpellContext it, const ref AuraTicked e)
    {
        it.castSpell(e.target, dancerCheck, EntityRef.init);
        EntityRef[40] near;
        foreach (who; near[0 .. it.playersNear(e.target, 50, near[])])
            foreach (channel; ribbonChannels)
                if (it.hasAura(who, channel))
                    return cast(void) it.castSpell(e.target, shows[it.random(shows.length)], EntityRef.init);
    }
}

/// Ribbon Pole Dancer Check (45405): it reaches only those dancing at the pole.
@spell("spell_ribbon_pole_dancer_check") @spellIds(45_405)
struct RibbonPoleDancerCheck
{
    void on(ref SpellContext it, const ref TargetChecked e)
    {
        foreach (channel; ribbonChannels)
            if (it.hasAura(e.target, channel))
                return;
        it.exclude();
    }
}

static if (isWotlk)
{
    /// A ribbon pole (3.3.5a, whose Spell.dbc has not the spell its template casts, 29710): who uses it dances there.
    @gameObject("go_wrath_ribbon_pole")
    struct RibbonPole
    {
        private enum uint poleBunny = 17_066;

        void on(ref GameObjectContext it, const ref ObjectUsed e)
        {
            it.consume();
            if (it.creatureNearby(poleBunny, 10))
                it.castSpell(e.player, ribbonChannels[it.random(ribbonChannels.length)], e.player);
        }
    }
}

unittest
{
    import dmangos.content.testhost : Driven;

    auto m = Driven!(dmangos.content.midsummer).make("npc_torch_tossing_bunny_controller");
    m.raise(Spawned());
    m.tick(3000);
    assert(m.host.did("cast 45907"), "a target picked");
}
